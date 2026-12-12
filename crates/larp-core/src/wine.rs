//! Whether this process runs under Wine, for every crate that sets a
//! default by it.

use std::sync::OnceLock;

/// Whether this process runs under Wine: ntdll exports `wine_get_version`,
/// or kernel32 exports Wine's path conversions (`HideWineExports` can hide
/// the version exports, not those). Never on a build for another system
/// than Windows.
pub fn on_wine() -> bool {
    static WINE: OnceLock<bool> = OnceLock::new();
    *WINE.get_or_init(|| {
        #[cfg(windows)]
        {
            use windows_sys::Win32::System::LibraryLoader::{GetModuleHandleA, GetProcAddress};
            // SAFETY: plain lookups in ntdll and kernel32, both always loaded.
            unsafe {
                let ntdll = GetModuleHandleA(c"ntdll.dll".as_ptr().cast());
                let kernel32 = GetModuleHandleA(c"kernel32.dll".as_ptr().cast());
                let version_export =
                    !ntdll.is_null() && GetProcAddress(ntdll, c"wine_get_version".as_ptr().cast()).is_some();
                let path_export = !kernel32.is_null()
                    && (GetProcAddress(kernel32, c"wine_get_unix_file_name".as_ptr().cast()).is_some()
                        || GetProcAddress(kernel32, c"wine_get_dos_file_name".as_ptr().cast()).is_some());
                is_wine(version_export, path_export)
            }
        }
        #[cfg(not(windows))]
        {
            false
        }
    })
}

/// Wine's version exports can be hidden by compatibility-layer settings.
/// The path-conversion exports in `kernel32` are a separate Wine-specific
/// signal and remain available when `HideWineExports` hides the `ntdll`
/// version exports.
pub const fn is_wine(ntdll_version_export: bool, kernel32_path_export: bool) -> bool {
    ntdll_version_export || kernel32_path_export
}

#[cfg(test)]
mod tests {
    use super::is_wine;

    #[test]
    fn recognizes_either_independent_wine_signal() {
        assert!(is_wine(true, false));
        assert!(is_wine(false, true));
        assert!(is_wine(true, true));
        assert!(!is_wine(false, false));
    }
}
