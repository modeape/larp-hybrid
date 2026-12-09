use std::ffi::{OsStr, OsString};
use std::path::{Component, Path, PathBuf};

/// The extensions Windows tries when `PATHEXT` is unset or empty.
pub(crate) const DEFAULT_PATHEXT: &str = ".COM;.EXE;.BAT;.CMD";

/// Whether `name` is a bare program name (`dxc`, `dxc.exe`), which is looked
/// for on the path; a name with a folder or a drive is a file's path already.
pub(crate) fn is_bare(name: &OsStr) -> bool {
    let mut parts = Path::new(name).components();
    matches!((parts.next(), parts.next()), (Some(Component::Normal(_)), None))
}

/// The file a bare program `name` names on the path: the first folder of
/// `path` (the `PATH` variable's value) that holds it, as the shell finds it.
/// `pathext` is `PATHEXT`'s value on a Windows host and `None` elsewhere:
/// with it, a name without an extension is tried with each of its extensions,
/// in their order, and a name with one as it is first. `is_file` says whether
/// a candidate exists (the file system, or a test's own). `None` when no
/// folder holds it: the compiler then cannot be watched for changes.
pub(crate) fn on_path<'a>(
    name: &OsStr,
    path: &OsStr,
    pathext: Option<&'a str>,
    is_file: impl Fn(&Path) -> bool,
) -> Option<PathBuf> {
    if name.is_empty() {
        return None;
    }
    let mut names: Vec<OsString> = Vec::new();
    if pathext.is_none() || Path::new(name).extension().is_some() {
        names.push(name.to_owned());
    }
    if let Some(pathext) = pathext {
        // A `PATHEXT` that names no extension is taken as unset.
        let listed = |list: &'a str| list.split(';').map(str::trim).filter(|e| !e.is_empty());
        let mut extensions: Vec<&str> = listed(pathext).collect();
        if extensions.is_empty() {
            extensions = listed(DEFAULT_PATHEXT).collect();
        }
        for extension in extensions {
            let mut with = name.to_owned();
            with.push(extension);
            names.push(with);
        }
    }
    std::env::split_paths(path)
        // An empty entry names the current folder, which is not the path.
        .filter(|folder| !folder.as_os_str().is_empty())
        .flat_map(|folder| names.iter().map(move |name| folder.join(name)))
        .find(|candidate| is_file(candidate))
}
