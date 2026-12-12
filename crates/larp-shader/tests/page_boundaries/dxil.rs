use std::collections::{HashMap, HashSet};
#[path = "../support/dxc.rs"]
mod dxc;
use dxc::disassemble;

use super::dispatch::{Operation, boundary_shader};
use larp_shader::emit::translate;

fn call_arguments<'a>(line: &'a str, operation: &str) -> Option<Vec<&'a str>> {
    let (_, call) = line
        .split_once(" call ")
        .or_else(|| line.strip_prefix("call ").map(|call| ("", call)))?;
    let (_, intrinsic) = call.split_once("@dx.op.")?;
    let (name, arguments) = intrinsic.split_once('(')?;
    if name != operation
        && !name
            .strip_prefix(operation)
            .is_some_and(|suffix| suffix.starts_with('.'))
    {
        return None;
    }
    Some(arguments.split_once(')')?.0.split(", ").collect())
}

fn handle(argument: &str) -> &str {
    argument
        .strip_prefix("%dx.types.Handle ")
        .expect("DXIL handle operand")
}

fn mask(argument: &str) -> u8 {
    argument
        .strip_prefix("i8 ")
        .expect("DXIL component mask")
        .parse()
        .expect("constant component mask")
}

#[derive(Clone, Default)]
struct Counts {
    directory_reads: usize,
    data_masks: Vec<u8>,
}

fn assert_same_page_path(dump: &str, check_load: bool) {
    let (_, function) = dump
        .split_once("define void @main() {")
        .expect("DXIL entry point");
    let (function, _) = function.split_once("\n}").expect("end of DXIL entry point");
    let mut blocks: HashMap<_, Vec<_>> = HashMap::new();
    let mut block = "0";
    let mut heap_handles = HashSet::new();
    let mut page_fits = HashSet::new();
    for line in function
        .lines()
        .map(str::trim)
        .filter(|line| !line.is_empty())
    {
        if let Some(label) = line.strip_prefix("; <label>:") {
            block = label.split_whitespace().next().expect("block label");
            continue;
        }
        let line = line.split(';').next().unwrap().trim();
        if let Some((result, expression)) = line.split_once(" = ") {
            if call_arguments(line, "createHandleFromHeap").is_some()
                || call_arguments(line, "annotateHandle")
                    .is_some_and(|args| heap_handles.contains(handle(args[1])))
            {
                heap_handles.insert(result);
            }
            // At byte 0x100, all four dwords fit. Follow only the true edge
            // of the page-fit predicate and explore the other shader branches.
            if expression.starts_with("icmp ule i32 ") && expression.ends_with(", 65520")
                || expression.starts_with("icmp ult i32 ") && expression.ends_with(", 65521")
            {
                page_fits.insert(result);
            }
        }
        blocks.entry(block).or_default().push(line);
    }
    assert_eq!(
        page_fits.len(),
        1,
        "expected one x4 page-fit branch\n{dump}"
    );

    let mut pending = vec![("0", false, Counts::default(), 0)];
    let mut observed = false;
    while let Some((label, mut in_page, mut counts, depth)) = pending.pop() {
        assert!(depth < blocks.len(), "expected an acyclic synthetic shader");
        let (terminator, body) = blocks[label].split_last().expect("nonempty block");
        for line in body {
            if let Some(args) = call_arguments(line, "rawBufferLoad") {
                if heap_handles.contains(handle(args[1])) {
                    if check_load {
                        counts.data_masks.push(mask(args[4]));
                    }
                } else if counts.data_masks.is_empty() {
                    // The load fixture writes results through separate DWORD
                    // stores after the operation under test.
                    counts.directory_reads += 1;
                }
            }
            if !check_load
                && let Some(args) = call_arguments(line, "rawBufferStore")
                && heap_handles.contains(handle(args[1]))
            {
                counts.data_masks.push(mask(args[8]));
            }
        }
        if let Some(target) = terminator.strip_prefix("br label %") {
            pending.push((target, in_page, counts, depth + 1));
        } else if let Some(branch) = terminator.strip_prefix("br i1 ") {
            let (condition, targets) = branch.split_once(", label %").expect("conditional branch");
            let (yes, no) = targets.split_once(", label %").expect("false edge");
            if page_fits.contains(condition) {
                in_page = true;
            } else {
                pending.push((no, in_page, counts.clone(), depth + 1));
            }
            pending.push((yes, in_page, counts, depth + 1));
        } else {
            assert_eq!(*terminator, "ret void");
            if in_page {
                observed = true;
                assert_eq!(
                    counts.directory_reads, 1,
                    "same-page x4 page lookups\n{dump}"
                );
                assert_eq!(
                    counts.data_masks,
                    [0xf],
                    "same-page x4 data operations\n{dump}"
                );
            }
        }
    }
    assert!(
        observed,
        "no path from the x4 page-fit branch to return\n{dump}"
    );
}

#[test]
#[ignore = "requires dxc.exe on PATH to disassemble emitted DXIL"]
fn same_page_x4_dxil() {
    for op in [
        Operation::GlobalLoad,
        Operation::GlobalStore,
        Operation::ScalarLoad,
    ] {
        let translated = translate(&boundary_shader(op, 4, true)).expect("translate x4 shader");
        assert_same_page_path(&disassemble(&translated.dxil), op != Operation::GlobalStore);
    }
}
