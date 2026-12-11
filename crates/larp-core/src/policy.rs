//! Rule #1, enforced at runtime: game-derived data never lands in the repo.
//!
//! Everything larp produces from the user's files (converted assets,
//! prepared images, shader caches, crash dumps) is as much "from the game"
//! as the files themselves. Every tool that writes such output must call
//! [`ensure_outside_repo`] on the destination first.

use std::path::{Component, Path, PathBuf};

/// Marker file at the root of the source tree.
pub const ROOT_MARKER: &str = ".larp-root";

#[derive(Debug, thiserror::Error)]
pub enum PolicyError {
    #[error(
        "refusing to use {path} for game-derived data: it is inside the larp source tree \
         ({root}). Keep game files, caches and outputs outside the repository"
    )]
    InsideRepo { path: PathBuf, root: PathBuf },
    #[error("cannot resolve {path}: {source}")]
    Io {
        path: PathBuf,
        source: std::io::Error,
    },
}

/// Returns `Ok` only if `path` is outside every larp source tree.
///
/// `path` does not have to exist yet. It is refused when one of its
/// ancestors contains the [`ROOT_MARKER`] file: the tree this binary was
/// built from, or any other clone or copy of the repository.
///
/// The tree is found by its marker at run time and not by
/// the manifest directory cargo gives at build time: that would put the build machine's
/// absolute source path in every binary, and such a path can name the
/// account of whoever built it. (A tree counted only when its marker was
/// there, so the marker alone refuses the same paths.)
///
/// Existing symlink components in the not-yet-existing tail are expanded
/// first (bounded, failing closed on loops), so a dangling link such as
/// `cache/link -> <repo>/newdir` is judged by where it points, not by
/// where it sits. The check is point-in-time: a symlink swapped in after
/// it returns is a documented residual race.
pub fn ensure_outside_repo(path: &Path) -> Result<(), PolicyError> {
    let resolved = resolve(path)?;

    for ancestor in resolved.ancestors() {
        if ancestor.join(ROOT_MARKER).is_file() {
            return Err(PolicyError::InsideRepo {
                path: path.to_path_buf(),
                root: ancestor.to_path_buf(),
            });
        }
    }
    Ok(())
}

/// Maximum symlink expansions while resolving a non-existing tail
/// (mirrors the kernel's usual `MAXSYMLINKS`).
const MAX_SYMLINK_HOPS: u32 = 40;

/// Canonicalizes the longest existing prefix of `path` and re-appends the
/// rest, expanding any symlinks among the rest, so that paths which do
/// not exist yet can still be compared.
fn resolve(path: &Path) -> Result<PathBuf, PolicyError> {
    let mut hops = MAX_SYMLINK_HOPS;
    // Errors deep in a link chain name the link target being resolved;
    // report the path the caller asked about instead.
    resolve_inner(path, &mut hops).map_err(|err| match err {
        PolicyError::Io { source, .. } => PolicyError::Io {
            path: path.to_path_buf(),
            source,
        },
        other => other,
    })
}

fn resolve_inner(path: &Path, hops: &mut u32) -> Result<PathBuf, PolicyError> {
    let absolute = if path.is_absolute() {
        path.to_path_buf()
    } else {
        std::env::current_dir()
            .map_err(|source| PolicyError::Io {
                path: path.to_path_buf(),
                source,
            })?
            .join(path)
    };

    let mut existing = absolute.as_path();
    let mut rest = Vec::new();
    loop {
        match std::fs::canonicalize(existing) {
            Ok(canon) => {
                rest.reverse();
                return expand_tail(canon, &rest, path, hops);
            }
            Err(source) => {
                let mut components = existing.components();
                match components.next_back() {
                    Some(c @ (Component::Normal(_) | Component::ParentDir | Component::CurDir)) => {
                        rest.push(c.as_os_str().to_os_string());
                        existing = components.as_path();
                    }
                    _ => {
                        return Err(PolicyError::Io {
                            path: path.to_path_buf(),
                            source,
                        });
                    }
                }
            }
        }
    }
}

/// Appends `tail` (in path order) onto the canonical `base`.
///
/// A tail component can still exist on disk as a dangling symlink (its
/// target is missing, so canonicalizing any path through it fails and
/// the component lands in the tail). Left lexical, `cache/link` with
/// `link -> <repo>/newdir` would pass the guard and a later
/// `create_dir_all`/write would follow it into the tree. Existing
/// symlink components are therefore expanded through
/// [`resolve_inner`] and the walk continues from the target. Plain
/// missing components are appended as before. Loops and chains beyond
/// `MAX_SYMLINK_HOPS` fail closed.
fn expand_tail(
    base: PathBuf,
    tail: &[std::ffi::OsString],
    path: &Path,
    hops: &mut u32,
) -> Result<PathBuf, PolicyError> {
    let mut current = base;
    for component in tail {
        match component.to_str() {
            Some(".") => continue,
            Some("..") => {
                current.pop();
                continue;
            }
            _ => {}
        }
        let candidate = current.join(component);
        let is_symlink = match std::fs::symlink_metadata(&candidate) {
            Ok(metadata) => metadata.file_type().is_symlink(),
            // Not there yet (or under a missing/file component): the
            // plain missing-tail case, appended lexically as before.
            Err(err) if is_absent(&err) => false,
            // Permission denied, I/O failure, ...: the component could not
            // be inspected, so it may be a link into the repo. Fail closed.
            Err(source) => {
                return Err(PolicyError::Io {
                    path: path.to_path_buf(),
                    source,
                });
            }
        };
        if !is_symlink {
            current = candidate;
            continue;
        }
        if *hops == 0 {
            return Err(PolicyError::Io {
                path: path.to_path_buf(),
                source: std::io::Error::new(
                    std::io::ErrorKind::InvalidInput,
                    "too many levels of symbolic links (symlink loop or over-long chain)",
                ),
            });
        }
        *hops -= 1;
        let target = std::fs::read_link(&candidate).map_err(|source| PolicyError::Io {
            path: path.to_path_buf(),
            source,
        })?;
        let target = if target.is_absolute() {
            target
        } else {
            current.join(target)
        };
        current = resolve_inner(&target, hops)?;
    }
    Ok(current)
}

/// Whether a `symlink_metadata` failure means there is no entry at the path.
///
/// `NotFound` is the plain missing component. `NotADirectory` means an
/// earlier component is a regular file, so nothing can exist below it and
/// there is no link to follow. Every other error means the entry could not
/// be inspected, which the guard must not treat as "not a symlink".
fn is_absent(err: &std::io::Error) -> bool {
    matches!(
        err.kind(),
        std::io::ErrorKind::NotFound | std::io::ErrorKind::NotADirectory
    )
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn resolves_parent_dir_in_nonexistent_outside_path() {
        let path = std::env::temp_dir()
            .join("larp-policy-nonexistent-a")
            .join("larp-policy-nonexistent-b")
            .join("..")
            .join("cache");
        assert!(
            ensure_outside_repo(&path).is_ok(),
            "expected non-existing outside path with `..` to be allowed: {path:?}"
        );
    }

    /// The tree this crate is built from is refused by its marker, as it
    /// was when its path was compiled in.
    #[test]
    fn rejects_the_tree_it_is_built_from() {
        let root = Path::new(env!("CARGO_MANIFEST_DIR")).join("..").join("..");
        assert!(root.join(ROOT_MARKER).is_file(), "the source tree has its marker");
        for inside in [root.join("target").join("cache"), root.join("crates").join("larp-core").join("out")] {
            match ensure_outside_repo(&inside) {
                Err(PolicyError::InsideRepo { root: found, .. }) => {
                    assert_eq!(found, std::fs::canonicalize(&root).expect("the source tree"));
                }
                other => panic!("expected InsideRepo for {inside:?}, got {other:?}"),
            }
        }
    }

    /// No absolute source path is compiled into the library: only tests
    /// may name `CARGO_MANIFEST_DIR`.
    #[test]
    fn no_source_path_is_compiled_in_outside_tests() {
        let needle = concat!("env!(\"CARGO_", "MANIFEST_DIR\")");
        for (name, text) in [("policy.rs", include_str!("policy.rs")), ("config.rs", include_str!("config.rs"))] {
            let code = text.split("#[cfg(test)]").next().expect("the part before the tests");
            assert!(!code.contains(needle), "{name} compiles the source path in");
        }
    }

    #[test]
    fn rejects_parent_dir_resolving_inside_repo() {
        let path = Path::new(env!("CARGO_MANIFEST_DIR"))
            .join("larp-policy-nonexistent-a")
            .join("larp-policy-nonexistent-b")
            .join("..")
            .join("inside");
        assert!(
            matches!(
                ensure_outside_repo(&path),
                Err(PolicyError::InsideRepo { .. })
            ),
            "expected non-existing path resolving inside repo to return InsideRepo: {path:?}"
        );
    }

    #[test]
    fn only_missing_entries_count_as_absent() {
        use std::io::{Error, ErrorKind};
        for kind in [ErrorKind::NotFound, ErrorKind::NotADirectory] {
            assert!(is_absent(&Error::from(kind)), "{kind:?} should be absent");
        }
        for kind in [
            ErrorKind::PermissionDenied,
            ErrorKind::InvalidInput,
            ErrorKind::InvalidData,
            ErrorKind::Interrupted,
            ErrorKind::Other,
        ] {
            assert!(!is_absent(&Error::from(kind)), "{kind:?} must fail closed");
        }
    }

    /// Symlink tests need real symlinks; gated to Unix (the host here is
    /// macOS, CI runs Windows). Std-only tempdirs: no new dev-deps.
    #[cfg(unix)]
    mod symlink_tail {
        use super::*;
        use std::os::unix::fs::symlink;
        use std::sync::atomic::{AtomicUsize, Ordering};

        struct TempDir(PathBuf);

        impl TempDir {
            fn new(label: &str) -> Self {
                static NEXT: AtomicUsize = AtomicUsize::new(0);
                let n = NEXT.fetch_add(1, Ordering::Relaxed);
                let dir = std::env::temp_dir()
                    .join(format!("larp-policy-{label}-{}-{n}", std::process::id()));
                std::fs::create_dir_all(&dir).expect("create temp dir");
                // Canonical, so paths built below need no further resolving.
                let dir = std::fs::canonicalize(&dir).expect("canonicalize temp dir");
                Self(dir)
            }

            fn path(&self) -> &Path {
                &self.0
            }
        }

        impl Drop for TempDir {
            fn drop(&mut self) {
                let _ = std::fs::remove_dir_all(&self.0);
            }
        }

        fn marked_repo(base: &Path) -> PathBuf {
            let repo = base.join("repo");
            std::fs::create_dir_all(&repo).expect("create repo dir");
            std::fs::write(repo.join(ROOT_MARKER), "").expect("write marker");
            repo
        }

        #[test]
        fn dangling_symlink_tail_into_marked_repo_is_rejected() {
            let base = TempDir::new("dangling-in");
            let repo = marked_repo(base.path());
            let cache = base.path().join("cache");
            std::fs::create_dir_all(&cache).expect("create cache dir");

            // Absolute dangling link: target does not exist yet.
            symlink(repo.join("newdir"), cache.join("link")).expect("create dangling link");
            for path in [cache.join("link"), cache.join("link").join("sub")] {
                assert!(
                    matches!(
                        ensure_outside_repo(&path),
                        Err(PolicyError::InsideRepo { ref root, .. }) if *root == repo
                    ),
                    "expected dangling link into repo to return InsideRepo at {repo:?}: {path:?}"
                );
            }

            // Relative dangling link.
            symlink("../repo/newdir2", cache.join("rellink")).expect("create relative link");
            assert!(
                matches!(
                    ensure_outside_repo(&cache.join("rellink")),
                    Err(PolicyError::InsideRepo { .. })
                ),
                "expected relative dangling link into repo to be rejected"
            );

            // Chain of dangling links ending in the repo.
            symlink(repo.join("newdir3"), cache.join("link2")).expect("create link2");
            symlink(cache.join("link2"), cache.join("link1")).expect("create link1");
            assert!(
                matches!(
                    ensure_outside_repo(&cache.join("link1")),
                    Err(PolicyError::InsideRepo { .. })
                ),
                "expected chained dangling links into repo to be rejected"
            );
        }

        #[test]
        fn dangling_symlink_tail_outside_repo_is_allowed() {
            let base = TempDir::new("dangling-out");
            let cache = base.path().join("cache");
            std::fs::create_dir_all(&cache).expect("create cache dir");

            // Dangling link to a not-yet-existing path outside any repo.
            symlink(base.path().join("outside-newdir"), cache.join("link"))
                .expect("create dangling link");
            for path in [cache.join("link"), cache.join("link").join("sub/deep")] {
                assert!(
                    ensure_outside_repo(&path).is_ok(),
                    "expected dangling link outside repo to be allowed: {path:?}"
                );
            }

            // Link to an existing outside dir, with a missing tail below it.
            let outside = base.path().join("outside");
            std::fs::create_dir_all(&outside).expect("create outside dir");
            symlink(&outside, cache.join("link2")).expect("create link to existing dir");
            assert!(
                ensure_outside_repo(&cache.join("link2").join("sub")).is_ok(),
                "expected link to existing outside dir to be allowed"
            );
        }

        #[test]
        fn uninspectable_tail_component_fails_closed() {
            use std::os::unix::fs::PermissionsExt;

            /// Gives the directory its permissions back so `TempDir` can
            /// remove it, even if an assertion below panics.
            struct Restore(PathBuf);
            impl Drop for Restore {
                fn drop(&mut self) {
                    let _ =
                        std::fs::set_permissions(&self.0, std::fs::Permissions::from_mode(0o755));
                }
            }

            let base = TempDir::new("denied");
            let locked = base.path().join("locked");
            std::fs::create_dir_all(&locked).expect("create locked dir");
            std::fs::set_permissions(&locked, std::fs::Permissions::from_mode(0o000))
                .expect("lock dir");
            let _restore = Restore(locked.clone());

            let requested = locked.join("sub").join("deep");
            // Root (and some sandboxes) ignore the mode bits; nothing to test.
            if std::fs::symlink_metadata(locked.join("sub"))
                .err()
                .is_none_or(|err| err.kind() != std::io::ErrorKind::PermissionDenied)
            {
                eprintln!("skipping: mode 000 does not deny lookups here");
                return;
            }

            match ensure_outside_repo(&requested) {
                Err(PolicyError::Io { path, source }) => {
                    assert_eq!(path, requested, "error should name the requested path");
                    assert_eq!(source.kind(), std::io::ErrorKind::PermissionDenied);
                }
                other => panic!("expected PermissionDenied Io error, got {other:?}"),
            }

            // Same through a dangling link: the denial is hit while resolving
            // the link's target, and still names the path the caller passed.
            let cache = base.path().join("cache");
            std::fs::create_dir_all(&cache).expect("create cache dir");
            symlink(locked.join("x"), cache.join("link")).expect("create link");
            let requested = cache.join("link").join("sub");
            match ensure_outside_repo(&requested) {
                Err(PolicyError::Io { path, source }) => {
                    assert_eq!(path, requested, "error should name the requested path");
                    assert_eq!(source.kind(), std::io::ErrorKind::PermissionDenied);
                }
                other => panic!("expected PermissionDenied Io error, got {other:?}"),
            }
        }

        #[test]
        fn plain_tail_behaviour_unchanged() {
            let base = TempDir::new("plain");
            let repo = marked_repo(base.path());
            let cache = base.path().join("cache");
            std::fs::create_dir_all(&cache).expect("create cache dir");
            std::fs::write(cache.join("plain-file"), b"x").expect("write plain file");

            // Existing plain file and plain missing tails stay allowed outside.
            for path in [
                cache.join("plain-file"),
                cache.join("plain-file").join("missing"),
                cache.join("missing").join("deep"),
            ] {
                assert!(
                    ensure_outside_repo(&path).is_ok(),
                    "expected plain outside path to be allowed: {path:?}"
                );
            }

            // Plain missing tail inside a marked repo is still rejected.
            assert!(
                matches!(
                    ensure_outside_repo(&repo.join("newdir").join("sub")),
                    Err(PolicyError::InsideRepo { .. })
                ),
                "expected plain missing tail inside repo to be rejected"
            );
        }

        #[test]
        fn dotdot_after_dangling_symlink_uses_expanded_path() {
            let base = TempDir::new("dotdot");
            let repo = marked_repo(base.path());
            let cache = base.path().join("cache");
            std::fs::create_dir_all(&cache).expect("create cache dir");

            // `link` dangles into the repo; kernel semantics resolve the rest
            // against the target: link/.. is the repo root, not `cache`.
            // This is Unix behavior. On Windows, Win32 collapses `link\..`
            // before the resolver sees the path, so there is no Windows twin.
            symlink(repo.join("newdir"), cache.join("link")).expect("create dangling link");
            assert!(
                matches!(
                    ensure_outside_repo(&cache.join("link").join("../evil")),
                    Err(PolicyError::InsideRepo { .. })
                ),
                "expected link/../evil to resolve inside the repo and be rejected"
            );

            // Same shape outside any repo stays allowed: link -> outside/newdir,
            // so link/../back is outside/back.
            let outside = base.path().join("outside");
            std::fs::create_dir_all(&outside).expect("create outside dir");
            symlink(outside.join("newdir"), cache.join("outlink")).expect("create outside link");
            assert!(
                ensure_outside_repo(&cache.join("outlink").join("../back")).is_ok(),
                "expected outside link/../back to be allowed"
            );
        }

        #[test]
        fn symlink_loop_tail_is_rejected_not_hang() {
            let base = TempDir::new("loop");
            let cache = base.path().join("cache");
            std::fs::create_dir_all(&cache).expect("create cache dir");

            symlink(cache.join("b"), cache.join("a")).expect("create link a");
            symlink(cache.join("a"), cache.join("b")).expect("create link b");
            symlink(cache.join("self"), cache.join("self")).expect("create self link");

            for path in [
                cache.join("a"),
                cache.join("a").join("sub"),
                cache.join("self"),
            ] {
                assert!(
                    matches!(ensure_outside_repo(&path), Err(PolicyError::Io { .. })),
                    "expected symlink loop to fail closed with Io error: {path:?}"
                );
            }
        }
    }

    /// Junctions are name-surrogate reparse points, so `FileType::is_symlink`
    /// sees them and `read_link` returns their target. `mklink /J` creates one
    /// without the symlink privilege, which is the case Windows CI can cover.
    ///
    /// Win32 collapses `link\..` before `expand_tail` sees the path, so the
    /// Unix `dotdot` case has no Windows twin here.
    #[cfg(windows)]
    mod junction_tail {
        use super::*;
        use std::process::Command;
        use std::sync::atomic::{AtomicUsize, Ordering};

        struct TempDir(PathBuf);

        impl TempDir {
            fn new(label: &str) -> Self {
                static NEXT: AtomicUsize = AtomicUsize::new(0);
                let n = NEXT.fetch_add(1, Ordering::Relaxed);
                let dir = std::env::temp_dir().join(format!(
                    "larp-policy-junction-{label}-{}-{n}",
                    std::process::id()
                ));
                std::fs::create_dir_all(&dir).expect("create temp dir");
                Self(dir)
            }

            fn path(&self) -> &Path {
                &self.0
            }
        }

        impl Drop for TempDir {
            fn drop(&mut self) {
                let _ = std::fs::remove_dir_all(&self.0);
            }
        }

        fn marked_repo(base: &Path) -> PathBuf {
            let repo = base.join("repo");
            std::fs::create_dir_all(&repo).expect("create repo dir");
            std::fs::write(repo.join(ROOT_MARKER), "").expect("write marker");
            repo
        }

        /// Creates a directory junction. Unlike `symlink_dir`, `mklink /J`
        /// needs no privilege, so this is the test every Windows account can run.
        fn junction(link: &Path, target: &Path) {
            let out = Command::new("cmd")
                .arg("/C")
                .arg("mklink")
                .arg("/J")
                .arg(link)
                .arg(target)
                .output()
                .expect("run mklink");
            assert!(
                out.status.success(),
                "mklink /J {} {} failed:\n{}\n{}",
                link.display(),
                target.display(),
                String::from_utf8_lossy(&out.stdout),
                String::from_utf8_lossy(&out.stderr)
            );
        }

        #[test]
        fn dangling_junction_tail_into_marked_repo_is_rejected() {
            let base = TempDir::new("dangling-in");
            let repo = marked_repo(base.path());
            let target = repo.join("newdir");
            std::fs::create_dir_all(&target).expect("create junction target");
            let cache = base.path().join("cache");
            std::fs::create_dir_all(&cache).expect("create cache dir");
            let link = cache.join("link");
            junction(&link, &target);
            // The guard treats junctions as links only because `is_symlink`
            // sees the name-surrogate reparse tag. Pin that premise.
            assert!(
                std::fs::symlink_metadata(&link)
                    .expect("junction metadata")
                    .file_type()
                    .is_symlink(),
                "a junction must report as a symlink"
            );
            // The review's case: the junction points at a path that no longer
            // exists, so canonicalizing through it fails and it lands in the tail.
            std::fs::remove_dir(&target).expect("remove junction target");

            for path in [link.clone(), link.join("sub")] {
                assert!(
                    matches!(
                        ensure_outside_repo(&path),
                        Err(PolicyError::InsideRepo { .. })
                    ),
                    "expected dangling junction into repo to return InsideRepo: {path:?}"
                );
            }
        }

        #[test]
        fn dangling_junction_tail_outside_repo_is_allowed() {
            let base = TempDir::new("dangling-out");
            let cache = base.path().join("cache");
            std::fs::create_dir_all(&cache).expect("create cache dir");
            let target = base.path().join("outside-newdir");
            std::fs::create_dir_all(&target).expect("create junction target");
            let link = cache.join("link");
            junction(&link, &target);
            std::fs::remove_dir(&target).expect("remove junction target");

            assert!(
                ensure_outside_repo(&link.join("sub")).is_ok(),
                "expected dangling junction outside repo to be allowed"
            );
        }
    }
}
