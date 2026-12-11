//! The switch registry: every `LARP_*` name `docs/environment-variables.md`
//! promises must be mentioned somewhere in the code. This is a drift check on
//! source mentions, not a proof that a switch is consumed (see below).
//!
//! The docs file is the registry of the layer's environment switches: what a
//! person may set, what values it takes and what it does. A row for a switch
//! nobody reads is worse than no row, because it tells someone to set something
//! that changes nothing, and it survives a refactor of the code that removed the
//! reading. This test checks that direction: each name written in the registry
//! appears, as a whole name, in the code of a Rust source of this workspace.
//!
//! What counts as "in the code": a name outside a `//` comment (doc comments
//! included), with no identifier character directly before or after it, so a
//! row for `LARP_FOO` is not kept green by `LARP_FOO_BAR` or by a comment left
//! behind when the reading was removed. It is still a textual check, not proof
//! of an environment read: a name in a string that is never passed to
//! `std::env::var` passes, as does one in a `/* */` block. This file is not
//! scanned, so its own fixtures cannot satisfy a row.
//!
//! The other direction - switches the code reads that the registry does not
//! name - is a known debt, roughly ninety names today (the record and capture
//! switches, the panel's, the diagnostics' and the dump folders). Making it a
//! failure would mean writing ninety rows at once, so it is not asserted here;
//! a new switch should still be documented, as the contribution rules ask.
//!
//! Only Rust sources are scanned (`crates/`, `apps/`), including `build.rs`: a
//! name set by a `.cmd` or `.ps1` launcher for a switch read in Rust is found
//! through the Rust side. A switch read through a name built at runtime
//! (`format!("LARP_{..}")`) is not found, and a row for one must name the full
//! name in a source, as the other switches do.

use std::collections::BTreeSet;
use std::path::{Path, PathBuf};

/// The workspace root: crates/larp-core -> the repository.
fn root() -> PathBuf {
    Path::new(env!("CARGO_MANIFEST_DIR"))
        .join("..")
        .join("..")
        .canonicalize()
        .expect("the workspace root resolves")
}

fn ident(b: u8) -> bool {
    b.is_ascii_alphanumeric() || b == b'_'
}

/// `LARP_` plus upper-case letters, digits and underscores, as a whole word:
/// the names a switch reads. `LARP_*` in prose is not a name and is not
/// matched, nor is a name inside a longer identifier (`MYLARP_X`).
fn names(text: &str) -> BTreeSet<String> {
    let mut out = BTreeSet::new();
    for line in text.lines() {
        let bytes = line.as_bytes();
        let mut at = 0usize;
        while let Some(i) = line[at..].find("LARP_") {
            let start = at + i;
            let mut end = start + "LARP_".len();
            while end < bytes.len() && (bytes[end].is_ascii_uppercase() || bytes[end].is_ascii_digit() || bytes[end] == b'_') {
                end += 1;
            }
            let whole = (start == 0 || !ident(bytes[start - 1])) && (end == bytes.len() || !ident(bytes[end]));
            // `LARP_KEEP_*` names a family, not a switch.
            let pattern = bytes[end - 1] == b'_' || bytes.get(end) == Some(&b'*');
            if whole && !pattern && end > start + "LARP_".len() {
                out.insert(line[start..end].to_owned());
            }
            at = end;
        }
    }
    out
}

/// A Rust source's lines with everything from `//` on dropped: the names its
/// code holds, not the ones its comments mention.
fn code(source: &str) -> String {
    source.lines().map(|line| line.split("//").next().unwrap_or_default()).collect::<Vec<_>>().join("\n")
}

/// The names in the code of every `.rs` under `dirs`, but `skip`, in one pass.
fn read_names(dirs: &[PathBuf], skip: &Path) -> BTreeSet<String> {
    let mut found = BTreeSet::new();
    let mut stack: Vec<PathBuf> = dirs.to_vec();
    while let Some(dir) = stack.pop() {
        let Ok(entries) = std::fs::read_dir(&dir) else {
            continue;
        };
        for entry in entries.flatten() {
            let path = entry.path();
            if path.is_dir() {
                stack.push(path);
            } else if path.extension().is_some_and(|ext| ext == "rs")
                && path.canonicalize().ok().as_deref() != Some(skip)
                && let Ok(one) = std::fs::read_to_string(&path)
            {
                found.extend(names(&code(&one)));
            }
        }
    }
    found
}

/// This file, which is not scanned.
fn this_file() -> PathBuf {
    Path::new(env!("CARGO_MANIFEST_DIR"))
        .join("tests")
        .join("switch_registry.rs")
        .canonicalize()
        .expect("this test's own file resolves")
}

/// Every name the registry promises is mentioned in the code: a drift check on
/// source text, not proof of an environment read.
#[test]
fn every_documented_switch_is_mentioned_in_the_code() {
    let workspace = root();
    let registry = workspace.join("docs/environment-variables.md");
    let documented = names(&std::fs::read_to_string(&registry).expect("the switch registry is readable"));
    assert!(!documented.is_empty(), "the registry names no switch at all: something is wrong here");

    let mentioned = read_names(&[workspace.join("crates"), workspace.join("apps")], &this_file());
    let missing: Vec<&str> = documented.difference(&mentioned).map(String::as_str).collect();
    assert!(
        missing.is_empty(),
        "{} documented switch(es) are mentioned nowhere in the code of the Rust sources: {}\nA row that no code reads tells someone \
         to set something that changes nothing. Document the switch's reading, or drop the row.",
        missing.len(),
        missing.join(", ")
    );
}

fn set(of: &[&str]) -> BTreeSet<String> {
    of.iter().map(|s| (*s).to_owned()).collect()
}

/// The names a row promises are the names a switch reads, not a sentence that
/// merely looks like one: `LARP_*` is prose, and a name cut short is not a switch.
#[test]
fn prose_is_not_read_as_a_switch_name() {
    assert_eq!(names("Set these in `Larp\\bin\\launch.ps1` (`LARP_*`):"), set(&[]));
    assert_eq!(names("`LARP_DLC` and `larp_dlc`"), set(&["LARP_DLC"]));
    assert_eq!(names("LARP"), set(&[]), "LARP_ alone is not a name");
    assert_eq!(names("`LARP_RECORD_CHUNK_MB`"), set(&["LARP_RECORD_CHUNK_MB"]));
    assert_eq!(names("two on one line: LARP_A LARP_B"), set(&["LARP_A", "LARP_B"]));
    assert_eq!(names("LARP_A twice: LARP_A"), set(&["LARP_A"]), "a repeated name is counted once");
    assert_eq!(names("the `LARP_KEEP_*` switches and LARP_DUMP_"), set(&[]), "a family is not a switch");
}

/// The stale rows the reviews of #1829 named: a longer name, a name inside an
/// identifier and a comment left behind do not keep a row green.
#[test]
fn only_a_whole_name_in_code_counts_as_read() {
    let read = names(&code(
        "let x = std::env::var(\"LARP_FOO_BAR\");\nconst MYLARP_BAZ: u8 = 0;\n// LARP_GONE was read here\n/// LARP_DOC too\nlet y = var(\"LARP_KEPT\"); // LARP_TAIL",
    ));
    assert_eq!(read, set(&["LARP_FOO_BAR", "LARP_KEPT"]));
    assert!(!read.contains("LARP_FOO"), "a prefix of a longer name is not that name");
}

/// This file is left out of the scan, so its fixtures cannot satisfy a row.
#[test]
fn the_scan_leaves_this_file_out() {
    let here = this_file();
    let dir = here.parent().expect("tests/").to_path_buf();
    let with = read_names(std::slice::from_ref(&dir), Path::new("/nonexistent"));
    let without = read_names(&[dir], &here);
    assert!(with.contains("LARP_FOO_BAR"), "the fixtures are in this file's code");
    assert!(!without.contains("LARP_FOO_BAR"), "and not read once the file is skipped");
}
