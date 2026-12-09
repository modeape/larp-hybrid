#[path = "../build_support/dxc_path.rs"]
mod dxc_path;

use std::ffi::{OsStr, OsString};
use std::path::{Path, PathBuf};

use dxc_path::{DEFAULT_PATHEXT, is_bare, on_path};

/// `PATH` with these folders, in the host's own syntax.
fn path_of(folders: &[&Path]) -> OsString {
    std::env::join_paths(folders).expect("folders without the path separator")
}

/// `on_path` over a file system holding only `files`.
fn find(name: &str, folders: &[&Path], pathext: Option<&str>, files: &[PathBuf]) -> Option<PathBuf> {
    on_path(OsStr::new(name), &path_of(folders), pathext, |candidate| files.iter().any(|f| f == candidate))
}

#[test]
fn a_bare_name_is_looked_for_and_a_path_is_not() {
    assert!(is_bare(OsStr::new("dxc")));
    assert!(is_bare(OsStr::new("dxc.exe")));
    assert!(!is_bare(OsStr::new("")));
    assert!(!is_bare(OsStr::new("tools/dxc")));
    assert!(!is_bare(OsStr::new("./dxc")));
    assert!(!is_bare(Path::new("tools").join("dxc.exe").as_os_str()));
    #[cfg(windows)]
    {
        assert!(!is_bare(OsStr::new(r"C:\sdk\dxc.exe")));
        assert!(!is_bare(OsStr::new(r"C:dxc.exe")));
        assert!(!is_bare(OsStr::new(r"tools\dxc.exe")));
    }
}

#[test]
fn the_path_fallback_names_a_concrete_file_with_pathext() {
    let (first, second) = (Path::new("first"), Path::new("second"));
    let files = [second.join("dxc.EXE")];
    assert_eq!(
        find("dxc", &[first, second], Some(".COM;.EXE;.BAT;.CMD"), &files),
        Some(second.join("dxc.EXE")),
    );
    // Without an extension the bare name itself is no program on Windows.
    let files = [first.join("dxc"), second.join("dxc.EXE")];
    assert_eq!(
        find("dxc", &[first, second], Some(".COM;.EXE;.BAT;.CMD"), &files),
        Some(second.join("dxc.EXE")),
    );
}

#[test]
fn the_first_folder_wins_and_then_the_first_extension() {
    let (first, second) = (Path::new("first"), Path::new("second"));
    let files = [first.join("dxc.CMD"), second.join("dxc.EXE")];
    assert_eq!(find("dxc", &[first, second], Some(".EXE;.CMD"), &files), Some(first.join("dxc.CMD")));
    let files = [first.join("dxc.CMD"), first.join("dxc.EXE")];
    assert_eq!(find("dxc", &[first], Some(".EXE;.CMD"), &files), Some(first.join("dxc.EXE")));
    assert_eq!(find("dxc", &[first], Some(".CMD;.EXE"), &files), Some(first.join("dxc.CMD")));
}

#[test]
fn a_name_with_an_extension_is_tried_as_it_is_first() {
    let dir = Path::new("tools");
    let files = [dir.join("dxc.exe"), dir.join("dxc.exe.CMD")];
    assert_eq!(find("dxc.exe", &[dir], Some(".CMD"), &files), Some(dir.join("dxc.exe")));
    let files = [dir.join("dxc.exe.CMD")];
    assert_eq!(find("dxc.exe", &[dir], Some(".CMD"), &files), Some(dir.join("dxc.exe.CMD")));
}

#[test]
fn an_unset_or_empty_pathext_is_the_default() {
    let dir = Path::new("tools");
    let files = [dir.join("dxc.EXE")];
    assert!(DEFAULT_PATHEXT.split(';').any(|e| e == ".EXE"));
    assert_eq!(find("dxc", &[dir], Some(""), &files), Some(dir.join("dxc.EXE")));
    assert_eq!(find("dxc", &[dir], Some(" ; "), &files), Some(dir.join("dxc.EXE")));
    // Empty entries and blanks between extensions are passed over.
    assert_eq!(find("dxc", &[dir], Some(";.BAT; .EXE ;"), &files), Some(dir.join("dxc.EXE")));
}

#[test]
fn off_windows_only_the_name_itself_is_tried() {
    let dir = Path::new("bin");
    assert_eq!(find("dxc", &[dir], None, &[dir.join("dxc")]), Some(dir.join("dxc")));
    assert_eq!(find("dxc", &[dir], None, &[dir.join("dxc.EXE")]), None);
}

#[test]
fn a_compiler_on_no_folder_is_not_found() {
    let dir = Path::new("tools");
    assert_eq!(find("dxc", &[dir], Some(DEFAULT_PATHEXT), &[]), None);
    assert_eq!(find("dxc", &[], Some(DEFAULT_PATHEXT), &[PathBuf::from("dxc.EXE")]), None);
    assert_eq!(find("", &[dir], Some(DEFAULT_PATHEXT), &[dir.join(".EXE")]), None);
    // An empty entry of the path is not the current folder.
    let path = std::env::join_paths([Path::new(""), dir]).expect("joined");
    let found = on_path(OsStr::new("dxc"), &path, Some(".EXE"), |c| c == Path::new("dxc.EXE"));
    assert_eq!(found, None);
}

#[test]
fn the_file_system_answers_for_a_real_folder() {
    let root = std::env::temp_dir().join(format!(
        "larp-dxc-path-test-{}-{}",
        std::process::id(),
        std::time::SystemTime::now()
            .duration_since(std::time::UNIX_EPOCH)
            .expect("system clock after Unix epoch")
            .as_nanos()
    ));
    let (empty, tools) = (root.join("empty"), root.join("tools"));
    std::fs::create_dir_all(&empty).expect("temporary test directory");
    std::fs::create_dir_all(&tools).expect("temporary test directory");
    // A folder of that name is not the compiler.
    std::fs::create_dir_all(empty.join("dxc.exe")).expect("temporary test directory");
    std::fs::write(tools.join("dxc.exe"), b"").expect("temporary test file");
    let path = path_of(&[&empty, &tools]);
    let found = on_path(OsStr::new("dxc"), &path, Some(".exe"), Path::is_file);
    let missing = on_path(OsStr::new("fxc"), &path, Some(".exe"), Path::is_file);
    let _ = std::fs::remove_dir_all(&root);
    assert_eq!(found, Some(tools.join("dxc.exe")));
    assert_eq!(missing, None);
}
