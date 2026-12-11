//! `LARP_HOST_NAME=<file name>`: the name the process' main module goes by
//! while mods load.
//!
//! Some proxy DLLs and mods only start in a host program they know: in
//! `DllMain` they read their host's file name (`GetModuleFileNameW(NULL)`)
//! and stay inactive in any other process. Windows takes that name from the
//! loader's entry for the main module (`PEB.Ldr`, the entry whose base is
//! `PEB.ImageBaseAddress`). While `mods::load_all` loads `winmm.dll` (a
//! proxy beside `larp.exe`), MFG Unlocker and `mods\`, that entry's
//! `FullDllName` and `BaseDllName` carry the configured file name, in the
//! same folder; afterwards they are put back, so `larp.exe`'s own later
//! uses of its path (`std::env::current_exe`, a relaunch) see the real one.
//! Unset (the default), nothing changes.

/// The configured file name, if it is a usable one.
pub fn configured() -> Option<String> {
    let value = std::env::var("LARP_HOST_NAME").ok()?;
    let name = value.trim();
    if name.is_empty() {
        return None;
    }
    if !valid(name) {
        tracing::warn!(
            value = name,
            "LARP_HOST_NAME is not a plain file name (e.g. `host.exe`): ignored"
        );
        eprintln!("LARP_HOST_NAME={name} is not a plain file name: ignored.");
        return None;
    }
    Some(name.to_owned())
}

/// A file name only: no folder, drive or stream part, at most 200 UTF-16
/// units, and not `.`/`..`.
pub fn valid(name: &str) -> bool {
    !name.is_empty()
        && name.encode_utf16().count() <= 200
        && name != "."
        && name != ".."
        && !name.chars().any(|c| {
            matches!(
                c,
                '\\' | '/' | ':' | '\0' | '<' | '>' | '"' | '|' | '?' | '*'
            )
        })
}

/// The folder part of `full` (up to and with its last separator) followed by `name`.
pub fn with_file_name(full: &[u16], name: &str) -> Vec<u16> {
    let cut = full
        .iter()
        .rposition(|&c| c == u16::from(b'\\') || c == u16::from(b'/'))
        .map_or(0, |i| i + 1);
    let mut out = full[..cut].to_vec();
    out.extend(name.encode_utf16());
    out
}

/// Byte `(length, maximum_length)` for a NUL-terminated `UNICODE_STRING`
/// holding `units` UTF-16 code units, or `None` if it exceeds `u16::MAX`.
fn unicode_string_lengths(units: usize) -> Option<(u16, u16)> {
    let length = u16::try_from(units.checked_mul(2)?).ok()?;
    let maximum_length = length.checked_add(2)?;
    Some((length, maximum_length))
}

#[cfg(windows)]
use imp::rename_main_module;

#[cfg(not(windows))]
fn rename_main_module(_name: &str) -> Option<()> {
    None
}

/// Keeps the main module under `LARP_HOST_NAME` until dropped (see `apply`).
pub struct Guard {
    /// Held for its drop, which restores the main module's name.
    #[cfg(windows)]
    _renamed: Option<imp::Renamed>,
    name: Option<String>,
}

impl Guard {
    /// The name the main module is shown under, if `LARP_HOST_NAME` took effect.
    pub fn shown_as(&self) -> Option<&str> {
        self.name.as_deref()
    }
}

/// Shows the main module as `LARP_HOST_NAME` when that is set and usable.
///
/// Call this before anything that can load a mod: a library loaded early (the
/// NVIDIA API, queried at startup, for one)
/// can pull in a `winmm.dll` proxy beside `larp.exe` as its own dependency,
/// and the proxy reads the host's name once, when it loads.
pub fn apply() -> Guard {
    let Some(name) = configured() else {
        return Guard {
            #[cfg(windows)]
            _renamed: None,
            name: None,
        };
    };
    let renamed = rename_main_module(&name);
    if renamed.is_some() {
        tracing::info!(name = %name, "main module shown under LARP_HOST_NAME until the mods are loaded");
    } else {
        tracing::warn!(name = %name, "LARP_HOST_NAME: main module entry not found, name unchanged");
    }
    Guard {
        name: renamed.is_some().then_some(name),
        #[cfg(windows)]
        _renamed: renamed,
    }
}

#[cfg(windows)]
mod imp {
    use windows_sys::Win32::System::LibraryLoader::{GetModuleHandleW, GetProcAddress};

    /// `UNICODE_STRING`.
    #[repr(C)]
    #[derive(Clone, Copy)]
    pub(super) struct UnicodeString {
        length: u16,
        maximum_length: u16,
        buffer: *mut u16,
    }

    // x64 layouts (stable since Windows XP x64, and Wine's).
    const PEB_IMAGE_BASE: usize = 0x10;
    const PEB_LDR: usize = 0x18;
    const LDR_IN_LOAD_ORDER: usize = 0x10;
    const ENTRY_DLL_BASE: usize = 0x30;
    const ENTRY_FULL_NAME: usize = 0x48;
    const ENTRY_BASE_NAME: usize = 0x58;

    type LockFn = unsafe extern "system" fn(u32, *mut u32, *mut usize) -> i32;
    type UnlockFn = unsafe extern "system" fn(u32, usize) -> i32;

    /// The loader lock, held while the entry's names are swapped, so that no
    /// other thread's loader call reads a half-written pair.
    struct LoaderLock {
        unlock: UnlockFn,
        cookie: usize,
    }

    impl LoaderLock {
        fn take() -> Option<Self> {
            let ntdll: Vec<u16> = "ntdll.dll".encode_utf16().chain(Some(0)).collect();
            // SAFETY: NUL-terminated name; ntdll is in every process.
            let module = unsafe { GetModuleHandleW(ntdll.as_ptr()) };
            if module.is_null() {
                return None;
            }
            // SAFETY: exported by ntdll with these signatures.
            let (lock, unlock) = unsafe {
                (
                    GetProcAddress(module, c"LdrLockLoaderLock".as_ptr().cast())?,
                    GetProcAddress(module, c"LdrUnlockLoaderLock".as_ptr().cast())?,
                )
            };
            // SAFETY: the two have the signatures above.
            let (lock, unlock): (LockFn, UnlockFn) =
                unsafe { (std::mem::transmute(lock), std::mem::transmute(unlock)) };
            let mut cookie = 0usize;
            // SAFETY: flags 0 (wait, return status), no state out.
            let status = unsafe { lock(0, std::ptr::null_mut(), &mut cookie) };
            (status >= 0).then_some(Self { unlock, cookie })
        }
    }

    impl Drop for LoaderLock {
        fn drop(&mut self) {
            // SAFETY: the cookie of our own lock.
            unsafe { (self.unlock)(0, self.cookie) };
        }
    }

    fn peb() -> *const u8 {
        let peb: *const u8;
        // SAFETY: on x64 Windows `gs:[0x60]` is the current PEB.
        unsafe {
            core::arch::asm!("mov {}, gs:[0x60]", out(reg) peb, options(nostack, readonly, preserves_flags))
        };
        peb
    }

    /// The loader entry of the main module. Called with the loader lock held.
    unsafe fn main_entry() -> Option<*mut u8> {
        let peb = peb();
        // SAFETY: the PEB is the process' own; its fields are pointers.
        unsafe {
            let base = *(peb.add(PEB_IMAGE_BASE) as *const usize);
            let ldr = *(peb.add(PEB_LDR) as *const *mut u8);
            if ldr.is_null() {
                return None;
            }
            let head = ldr.add(LDR_IN_LOAD_ORDER);
            let mut link = *(head as *const *mut u8);
            while !link.is_null() && link != head {
                if *(link.add(ENTRY_DLL_BASE) as *const usize) == base {
                    return Some(link);
                }
                link = *(link as *const *mut u8);
            }
        }
        None
    }

    pub(super) fn leaked(mut text: Vec<u16>) -> Option<UnicodeString> {
        let (length, maximum_length) = super::unicode_string_lengths(text.len())?;
        text.push(0);
        let buffer = Box::leak(text.into_boxed_slice()).as_mut_ptr();
        Some(UnicodeString {
            length,
            maximum_length,
            buffer,
        })
    }

    /// The main module under another file name, until this is dropped.
    pub struct Renamed {
        entry: *mut u8,
        full: UnicodeString,
        base: UnicodeString,
    }

    /// Shows the main module as `name` (same folder). `None` when its loader
    /// entry is not found.
    pub fn rename_main_module(name: &str) -> Option<Renamed> {
        let _lock = LoaderLock::take()?;
        // SAFETY: the loader lock is held; the entry's strings are its own
        // UNICODE_STRINGs. The new buffers are leaked, so a reader that kept
        // a pointer to one never sees freed memory.
        unsafe {
            let entry = main_entry()?;
            let full_at = entry.add(ENTRY_FULL_NAME) as *mut UnicodeString;
            let base_at = entry.add(ENTRY_BASE_NAME) as *mut UnicodeString;
            let full = *full_at;
            let base = *base_at;
            let old: &[u16] = if full.buffer.is_null() {
                &[]
            } else {
                std::slice::from_raw_parts(full.buffer, usize::from(full.length / 2))
            };
            let new_full = super::with_file_name(old, name);
            let new_base: Vec<u16> = name.encode_utf16().collect();
            super::unicode_string_lengths(new_full.len())?;
            super::unicode_string_lengths(new_base.len())?;
            let new_full = leaked(new_full)?;
            let new_base = leaked(new_base)?;
            full_at.write(new_full);
            base_at.write(new_base);
            Some(Renamed { entry, full, base })
        }
    }

    impl Drop for Renamed {
        fn drop(&mut self) {
            let lock = LoaderLock::take();
            if lock.is_none() {
                tracing::warn!("loader lock not taken; restoring the main module's name anyway");
            }
            // SAFETY: the entry found by `rename_main_module`; loader entries
            // of the main module live for the whole process.
            unsafe {
                (self.entry.add(ENTRY_FULL_NAME) as *mut UnicodeString).write(self.full);
                (self.entry.add(ENTRY_BASE_NAME) as *mut UnicodeString).write(self.base);
            }
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn plain_file_names_only() {
        assert!(valid("host.exe"));
        assert!(valid("my host.exe"));
        assert!(!valid(""));
        assert!(!valid(".."));
        assert!(!valid("a\\b.exe"));
        assert!(!valid("a/b.exe"));
        assert!(!valid("C:b.exe"));
        assert!(!valid("b.exe:stream"));
        assert!(!valid(&"x".repeat(201)));
    }

    #[test]
    fn keeps_the_folder() {
        let full: Vec<u16> = "C:\\games\\larp\\bin\\larp.exe".encode_utf16().collect();
        let out = String::from_utf16(&with_file_name(&full, "host.exe")).unwrap();
        assert_eq!(out, "C:\\games\\larp\\bin\\host.exe");
        let bare: Vec<u16> = "larp.exe".encode_utf16().collect();
        assert_eq!(
            String::from_utf16(&with_file_name(&bare, "host.exe")).unwrap(),
            "host.exe"
        );
    }

    #[cfg(windows)]
    fn module_file_name() -> String {
        use windows_sys::Win32::System::LibraryLoader::GetModuleFileNameW;
        let mut buf = [0u16; 1024];
        // SAFETY: our own buffer and its length.
        let n =
            unsafe { GetModuleFileNameW(std::ptr::null_mut(), buf.as_mut_ptr(), buf.len() as u32) };
        String::from_utf16_lossy(&buf[..n as usize])
    }

    /// What a mod reads in `DllMain`, while renamed and after.
    #[cfg(windows)]
    #[test]
    fn module_file_name_follows_and_comes_back() {
        let before = module_file_name();
        let profile = crate::nvprofile::own_name();
        let folder = &before[..before.rfind('\\').map_or(0, |i| i + 1)];
        {
            let _renamed = rename_main_module("larp-host-test.exe").expect("main module entry");
            assert_eq!(module_file_name(), format!("{folder}larp-host-test.exe"));
            assert_eq!(profile, &before[folder.len()..]);
            assert_ne!(profile, crate::nvprofile::own_name());
            let unmasked = crate::advisor::heap_fix_for(Some(std::path::Path::new(&before)));
            let masked = crate::advisor::heap_fix_for(None);
            assert!(unmasked.contains(&before), "{unmasked}");
            assert!(!unmasked.contains("larp-host-test.exe"), "{unmasked}");
            assert!(masked.contains("larp-host-test.exe"), "{masked}");
        }
        assert_eq!(module_file_name(), before);
    }

    #[test]
    fn unicode_string_lengths_rejects_u16_overflow() {
        assert_eq!(unicode_string_lengths(0), Some((0, 2)));
        assert_eq!(unicode_string_lengths(8), Some((16, 18)));
        assert_eq!(unicode_string_lengths(32_766), Some((65_532, 65_534)));
        assert_eq!(unicode_string_lengths(32_767), None);
        assert_eq!(unicode_string_lengths(32_768), None);
        assert_eq!(unicode_string_lengths(usize::MAX), None);
    }

    #[cfg(windows)]
    #[test]
    fn leaked_rejects_oversized_utf16_without_overflow() {
        assert!(imp::leaked(vec![b'a' as u16; 32_767]).is_none());
        assert!(imp::leaked(vec![b'a' as u16; 32_768]).is_none());
    }
}
