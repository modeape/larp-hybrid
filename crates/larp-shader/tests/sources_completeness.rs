//! `sources()` completeness, checked from outside the crate: `lib.rs` is
//! itself one of the sources, and a test module in it would change the
//! translator key of every kept translation.

use std::path::{Path, PathBuf};

/// Every `.rs` under `dir`, recursively, relative to `root`.
fn walk(root: &Path, dir: &Path, out: &mut Vec<PathBuf>) {
    for entry in std::fs::read_dir(dir).unwrap() {
        let path = entry.unwrap().path();
        if path.is_dir() {
            walk(root, &path, out);
        } else if path.extension().and_then(|e| e.to_str()) == Some("rs") {
            out.push(path.strip_prefix(root).unwrap().to_path_buf());
        }
    }
}

/// `path` with `/` separators, as `sources()`'s entries are written.
fn relative(path: &Path) -> String {
    path.components()
        .map(|part| part.as_os_str().to_string_lossy())
        .collect::<Vec<_>>()
        .join("/")
}

/// Whether `sources()` leaves this file out: the data tables of the rules
/// by hash and of the sites, which the registered code beside them reads
/// (`larp_shader::emit::rules_for`).
fn exempt(relative: &str) -> bool {
    relative == "emit/sites/table.rs"
        || (relative.starts_with("emit/by_hash/") && relative.ends_with(".rs"))
}

/// The files `sources()` should list, with their bytes, sorted by path.
fn source_contents() -> Vec<(String, Vec<u8>)> {
    let root = Path::new(env!("CARGO_MANIFEST_DIR")).join("src");
    let mut paths = Vec::new();
    walk(&root, &root, &mut paths);
    let mut files: Vec<(String, Vec<u8>)> = paths
        .into_iter()
        .map(|path| relative(&path))
        .filter(|path| !exempt(path))
        .map(|path| {
            let bytes = std::fs::read(root.join(&path)).unwrap();
            (path, bytes)
        })
        .collect();
    files.sort();
    files
}

/// `files` must be exactly `registered`, as a multiset of contents: the
/// first file whose bytes no entry has is named.
fn check(files: &[(String, Vec<u8>)], registered: &[&str]) -> Result<(), String> {
    let mut remaining: Vec<&str> = registered.to_vec();
    for (path, content) in files {
        let Some(index) = remaining.iter().position(|entry| entry.as_bytes() == content) else {
            return Err(format!("{path}: not registered in sources()"));
        };
        remaining.remove(index);
    }
    if !remaining.is_empty() {
        return Err(format!(
            "{} registered sources() entries match no file",
            remaining.len()
        ));
    }
    Ok(())
}

/// Every registered source, whichever key it goes to: the core sources
/// (every translation's key), the scoped ones (the key of the programs that
/// reach them, `emit::rules_for`) and the auxiliary ones (no key: not run by
/// `emit::translate`). Since #3683/#3875 a file is in exactly one of them.
fn registered() -> Vec<&'static str> {
    let mut all = larp_shader::sources().to_vec();
    all.extend_from_slice(larp_shader::scoped_sources());
    all.extend_from_slice(larp_shader::aux_sources());
    all
}

/// Every source file of the crate but the exempt data tables is registered
/// once: a file added without an entry would silently change what a kept
/// translation is checked against.
#[test]
fn sources_lists_every_source_file() {
    let files = source_contents();
    let registered = registered();
    check(&files, &registered).unwrap();
    assert_eq!(files.len(), registered.len());
}

/// The check fails on a file `sources()` does not list: the same files
/// plus one that was never registered (nothing is written to disk).
#[test]
fn sources_check_catches_an_unregistered_file() {
    let mut files = source_contents();
    files.push((
        "emit/added_later.rs".to_string(),
        b"// a source added later\n".to_vec(),
    ));
    let error =
        check(&files, &registered()).expect_err("an unregistered source file must fail");
    eprintln!("simulated unregistered file: {error}");
    assert!(error.contains("emit/added_later.rs"), "{error}");
}
