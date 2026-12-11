//! Persistent local storage: a host folder of the title's own
//! (`runtime::Title::storage`, under the data directory, never the cache)
//! with the quota its manifest declares, seen by the title as a drive
//! (`files`).
#![allow(clippy::not_unsafe_ptr_arg_deref)]

use std::io;
use std::path::{Path, PathBuf};

use super::xasync::{self, AsyncBlock, E_ABORT};
use super::xgameruntime::{
    Guid, HRESULT, Interface, Methods, NOT_SUPPORTED, Object, S_OK, add_ref, missing, put,
    put_string,
};
use crate::runtime;

pub const PROVIDER: Guid = Guid::new(
    0xf4fa_f4d4,
    0x2d04,
    0x4fce,
    [0xb3, 0xe0, 0x47, 0x4a, 0x71, 0x3a, 0x3e, 0x84],
);
pub const IID: Guid = Guid::new(
    0xd294_11df,
    0x0794,
    0x4553,
    [0x8b, 0x27, 0x95, 0xfc, 0x02, 0xd0, 0xf7, 0x5d],
);

/// As the title (2026) asks for it; it calls 0x20 (path) and 0x28
/// (space) with the same arguments.
pub const IID_2026: Guid = Guid::new(
    0x41a4_e10c,
    0x5a7e,
    0x41d9,
    [0x8c, 0x37, 0x37, 0xbd, 0xe6, 0x2a, 0x07, 0xd6],
);

pub static OBJECT: Object = Object::new("persistent local storage", &VTABLE);
pub const INTERFACES: &[Interface] = &[(PROVIDER, IID, &OBJECT), (PROVIDER, IID_2026, &OBJECT)];

const E_FAIL: HRESULT = 0x8000_4005_u32 as i32;

type This = *const Object;

/// The path titles get: the root of a virtual drive over the folder. On the
/// console storage is a drive of its own, and titles rely on it: Minecraft
/// keeps only what precedes the path's last `:\` and mounts that as a
/// drive, so a host folder such as `C:\Users\..` would make it write to the
/// root of `C:`. None (the path calls fail) before the title is set.
fn folder() -> Option<String> {
    let storage = runtime::title().storage;
    if storage.as_os_str().is_empty() {
        return None;
    }
    super::files::mount(&storage).map(|letter| format!("{letter}:\\"))
}

extern "system" fn path_size(_: This, out: *mut usize) -> HRESULT {
    match folder() {
        Some(path) => put(out, path.len() + 1),
        None => NOT_SUPPORTED,
    }
}

/// A buffer too small for the path fails with `E_FAIL`, the documented
/// Xbox result (a PC gets `ERROR_INSUFFICIENT_BUFFER`).
extern "system" fn path(_: This, size: usize, buffer: *mut u8, used: *mut usize) -> HRESULT {
    match folder() {
        Some(path) if size <= path.len() => E_FAIL,
        Some(path) => put_string(&path, size, buffer, used),
        None => NOT_SUPPORTED,
    }
}

#[repr(C)]
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub struct SpaceInfo {
    /// Writable now.
    pub available_free: u64,
    /// Left in the quota.
    pub total_free: u64,
    pub used: u64,
    /// The quota.
    pub total: u64,
}

/// Bytes under `dir`, or the first path that could not be read: an
/// unreadable entry must not shrink the usage and overstate the quota left.
///
/// An entry below `dir` that is gone by the time it is read (the title
/// removed it while the scan ran) uses no bytes any more and counts as
/// none. `dir` itself missing, and every other failure, fails the scan.
fn used_bytes(dir: &Path) -> Result<u64, (PathBuf, io::Error)> {
    used_bytes_seen(dir, &mut |_| {})
}

/// [`used_bytes`], with `before` called for each subfolder listed, before
/// it is read (the moment a title's delete can fall in).
fn used_bytes_seen(dir: &Path, before: &mut dyn FnMut(&Path)) -> Result<u64, (PathBuf, io::Error)> {
    let at_dir = |error| (dir.to_owned(), error);
    let gone = |error: &io::Error| error.kind() == io::ErrorKind::NotFound;
    let mut used = 0u64;
    for entry in std::fs::read_dir(dir).map_err(at_dir)? {
        let entry = entry.map_err(at_dir)?;
        let path = entry.path();
        let metadata = match entry.metadata() {
            Ok(metadata) => metadata,
            Err(error) if gone(&error) => continue,
            Err(error) => return Err((path, error)),
        };
        let size = if metadata.is_dir() {
            before(&path);
            match used_bytes_seen(&path, before) {
                Ok(size) => size,
                // The subfolder itself, listed a moment ago, is gone.
                Err((failed, error)) if failed == path && gone(&error) => 0,
                Err(failed) => return Err(failed),
            }
        } else {
            metadata.len()
        };
        used = used.saturating_add(size);
    }
    Ok(used)
}

/// Interprets `GetDiskFreeSpaceExW`: a failed query is unknown, not unlimited.
fn disk_free_result(ok: i32, free: u64) -> Option<u64> {
    (ok != 0).then_some(free)
}

/// What the host disk under `dir` has free, or `None` when it cannot be queried.
pub(crate) fn disk_free(dir: &Path) -> Option<u64> {
    use std::os::windows::ffi::OsStrExt;
    let wide: Vec<u16> = dir.as_os_str().encode_wide().chain([0]).collect();
    let mut free = 0;
    let null = std::ptr::null_mut();
    // SAFETY: a NUL-terminated path and a valid output.
    let ok = unsafe {
        windows_sys::Win32::Storage::FileSystem::GetDiskFreeSpaceExW(
            wide.as_ptr(),
            &mut free,
            null,
            null,
        )
    };
    disk_free_result(ok, free)
}

fn space() -> Result<SpaceInfo, HRESULT> {
    space_of(&runtime::title())
}

fn space_of(title: &runtime::Title) -> Result<SpaceInfo, HRESULT> {
    let used = used_bytes(&title.storage).map_err(|(path, error)| {
        tracing::warn!(path = %path.display(), %error, "could not read persistent storage usage");
        E_FAIL
    })?;
    let free = title.storage_bytes.saturating_sub(used);
    Ok(SpaceInfo {
        // Writable now: the quota's rest, as far as the host disk allows.
        // Unknown host free space must not be presented as writable capacity.
        available_free: free.min(disk_free(&title.storage).unwrap_or(0)),
        total_free: free,
        used,
        total: title.storage_bytes,
    })
}

extern "system" fn space_info(_: This, out: *mut SpaceInfo) -> HRESULT {
    if out.is_null() {
        return xasync::E_INVALIDARG;
    }
    match space() {
        Ok(info) => put(out, info),
        Err(hr) => hr,
    }
}

/// Tells our prompts apart from other calls on the same block.
static PROMPT: u8 = 0;

/// Without a user to free space, only bytes writable now can be granted.
extern "system" fn prompt_for_space(_: This, bytes: u64, block: *mut AsyncBlock) -> HRESULT {
    xasync::finished(block, (&raw const PROMPT).cast(), answer(bytes, space()))
}

/// A usage that could not be read fails the prompt rather than granting it.
fn answer(bytes: u64, space: Result<SpaceInfo, HRESULT>) -> HRESULT {
    match space {
        Ok(info) if bytes <= info.available_free => S_OK,
        Ok(_) => E_ABORT,
        Err(hr) => hr,
    }
}

extern "system" fn prompt_result(_: This, block: *mut AsyncBlock) -> HRESULT {
    let none = std::ptr::null_mut();
    xasync::XAsyncGetResult(block, (&raw const PROMPT).cast(), 0, none, none.cast())
}

static VTABLE: Methods<8> = Methods([
    missing::<0> as *const (),
    add_ref as *const (),
    add_ref as *const (),
    path_size as *const (),        // 0x18
    path as *const (),             // 0x20
    space_info as *const (),       // 0x28
    prompt_for_space as *const (), // 0x30
    prompt_result as *const (),    // 0x38
]);

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn failed_disk_space_query_is_not_reported_as_unlimited() {
        assert_eq!(disk_free_result(0, u64::MAX), None);
        assert_eq!(disk_free_result(1, 4096), Some(4096));
    }

    #[test]
    fn a_space_prompt_requires_writable_bytes_even_when_quota_remains() {
        let info = SpaceInfo { available_free: 10, total_free: 100, used: 20, total: 120 };
        assert_eq!(answer(10, Ok(info)), S_OK);
        assert_eq!(answer(11, Ok(info)), E_ABORT);
        assert_eq!(answer(100, Ok(info)), E_ABORT);

        let full = SpaceInfo { available_free: 0, ..info };
        assert_eq!(answer(0, Ok(full)), S_OK);
        assert_eq!(answer(1, Ok(full)), E_ABORT);
    }

    fn scratch(name: &str) -> PathBuf {
        let dir = std::env::temp_dir().join(format!("larp-storage-{name}-{}", std::process::id()));
        let _ = std::fs::remove_dir_all(&dir);
        std::fs::create_dir_all(&dir).unwrap();
        dir
    }

    #[test]
    fn sums_files_in_nested_storage_directories() {
        let dir = scratch("nested");
        assert_eq!(used_bytes(&dir).unwrap(), 0);
        let nested = dir.join("saves").join("slot");
        std::fs::create_dir_all(&nested).unwrap();
        std::fs::write(dir.join("index"), b"abc").unwrap();
        std::fs::write(nested.join("data"), b"12345").unwrap();
        assert_eq!(used_bytes(&dir).unwrap(), 8);
        std::fs::remove_dir_all(&dir).unwrap();
    }

    #[test]
    fn missing_storage_reports_the_failed_path() {
        let dir = scratch("missing");
        let missing = dir.join("missing");
        let (path, error) = used_bytes(&missing).unwrap_err();
        assert_eq!(path, missing);
        assert_eq!(error.kind(), io::ErrorKind::NotFound);
        std::fs::remove_dir_all(&dir).unwrap();
    }

    /// The title removes a subfolder after it was listed and before it is
    /// read: its bytes are not in use any more, and the scan goes on. Made
    /// to happen at exactly that moment, at either depth.
    #[test]
    fn a_subdirectory_removed_during_the_scan_counts_as_none() {
        let dir = scratch("vanished");
        let deep = dir.join("kept").join("going");
        std::fs::create_dir_all(&deep).unwrap();
        std::fs::create_dir(dir.join("slot")).unwrap();
        std::fs::write(dir.join("index"), b"abc").unwrap();
        std::fs::write(dir.join("kept").join("save"), [0u8; 10]).unwrap();
        std::fs::write(dir.join("slot").join("save"), [0u8; 100]).unwrap();
        std::fs::write(deep.join("save"), [0u8; 1000]).unwrap();
        assert_eq!(used_bytes(&dir).unwrap(), 1113);
        let mut removed = 0;
        let used = used_bytes_seen(&dir, &mut |child| {
            if child.ends_with("slot") || child.ends_with("going") {
                std::fs::remove_dir_all(child).unwrap();
                removed += 1;
            }
        });
        assert_eq!(removed, 2);
        assert_eq!(used.unwrap(), 13);
        std::fs::remove_dir_all(&dir).unwrap();
    }

    #[test]
    fn an_unreadable_subdirectory_fails_the_whole_scan() {
        use std::os::windows::fs::OpenOptionsExt;
        use windows_sys::Win32::Storage::FileSystem::FILE_FLAG_BACKUP_SEMANTICS;

        let dir = scratch("unreadable");
        let nested = dir.join("slot");
        std::fs::create_dir(&nested).unwrap();
        std::fs::write(dir.join("index"), b"abc").unwrap();
        // Deny a second open of this directory for the duration of the scan.
        let exclusive = std::fs::OpenOptions::new()
            .read(true)
            .share_mode(0)
            .custom_flags(FILE_FLAG_BACKUP_SEMANTICS)
            .open(&nested)
            .unwrap();
        let (path, _) = used_bytes(&dir).unwrap_err();
        assert_eq!(path, nested);
        drop(exclusive);
        std::fs::remove_dir_all(&dir).unwrap();
    }

    #[test]
    fn unreadable_usage_fails_queries_and_prompts() {
        let dir = scratch("quota");
        std::fs::write(dir.join("save.dat"), [0u8; 100]).unwrap();
        let mut title = runtime::Title {
            storage: dir.clone(),
            storage_bytes: 1000,
            ..Default::default()
        };
        let info = space_of(&title).unwrap();
        assert_eq!((info.used, info.total_free, info.total), (100, 900, 1000));
        assert_eq!(answer(900, Ok(info)), S_OK);
        assert_eq!(answer(901, Ok(info)), E_ABORT);

        // A regular file cannot be enumerated as a storage directory.
        title.storage = dir.join("save.dat");
        assert_eq!(space_of(&title), Err(E_FAIL));
        assert_eq!(answer(0, space_of(&title)), E_FAIL);
        assert_eq!(
            space_info(&OBJECT, std::ptr::null_mut()),
            xasync::E_INVALIDARG
        );
        std::fs::remove_dir_all(&dir).unwrap();
    }
}
