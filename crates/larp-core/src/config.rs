//! Where the user's files live: each from its environment variable, else
//! the default.

use std::ffi::OsStr;
use std::path::{Path, PathBuf};

use anyhow::{Context, Result};

use crate::policy::ensure_outside_repo;

#[derive(Debug, Default, Clone)]
pub struct Config {
    /// The user's dump of the title (`LARP_GAME_DIR`).
    pub game_dir: Option<PathBuf>,
    /// Root for all derived data (`LARP_CACHE_DIR`). Always outside the
    /// repository.
    pub cache_dir: PathBuf,
    /// What titles write and must keep, persistent local storage
    /// (`LARP_DATA_DIR`). Never inside the cache, which may be deleted at
    /// any time.
    pub data_dir: PathBuf,
}

impl Config {
    /// Loads configuration from the environment.
    pub fn load() -> Result<Self> {
        let cache_dir = env_path("LARP_CACHE_DIR").map_or_else(|| default_dir("cache"), Ok)?;
        let data_dir = env_path("LARP_DATA_DIR").map_or_else(default_data_dir, Ok)?;
        Ok(Config { game_dir: env_path("LARP_GAME_DIR"), cache_dir, data_dir })
    }

    /// Returns `<cache>/<sub>`, creating it, after checking that it is outside the source tree.
    pub fn cache_subdir(&self, sub: &str) -> Result<PathBuf> {
        subdir(&self.cache_dir, sub)
    }

    /// Returns `<data>/<sub>`, creating it, after checking that it is outside the source tree.
    pub fn data_subdir(&self, sub: &str) -> Result<PathBuf> {
        subdir(&self.data_dir, sub)
    }
}

fn subdir(root: &Path, sub: &str) -> Result<PathBuf> {
    let dir = root.join(sub);
    ensure_outside_repo(&dir)?;
    std::fs::create_dir_all(&dir).with_context(|| format!("creating {}", dir.display()))?;
    Ok(dir)
}

/// What asked for a pipelines folder other than `<cache>/pipelines`.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum PipelinesFrom {
    /// `LARP_PIPELINE_CACHE_DIR`.
    Env,
    /// `pipeline_cache_dir` in the title's settings file.
    Settings,
}

/// The pipelines folder asked for and what asked: the environment's
/// (`LARP_PIPELINE_CACHE_DIR`) before the settings file's
/// (`pipeline_cache_dir`). An empty value, or `default` in the file, asks
/// for none: `<cache>/pipelines` is then the folder.
pub fn pipelines_override(env: Option<&OsStr>, setting: Option<&str>) -> Option<(PathBuf, PipelinesFrom)> {
    // Surrounding spaces and quotes go, as cmd keeps them (`set X="D:\a b"`);
    // a value that is no Unicode is taken as it is.
    let env = env.map(|v| v.to_str().map_or(v, |s| OsStr::new(unquoted(s))));
    if let Some(dir) = env.filter(|v| !v.is_empty()) {
        return Some((PathBuf::from(dir), PipelinesFrom::Env));
    }
    let dir = setting
        .map(unquoted)
        .filter(|v| !v.is_empty() && !v.eq_ignore_ascii_case("default"))?;
    Some((PathBuf::from(dir), PipelinesFrom::Settings))
}

fn unquoted(value: &str) -> &str {
    value.trim().trim_matches('"').trim()
}

/// The path variable `name` as [`Config::load`] reads it ([`env_path_value`]):
/// `None` when unset, or empty once its spaces and quotes are gone.
pub fn env_path(name: &str) -> Option<PathBuf> {
    std::env::var_os(name).and_then(|v| env_path_value(&v))
}

/// An environment value as a path: surrounding spaces and quotes go, as cmd
/// keeps them (`set LARP_CACHE_DIR="D:\my cache"`); a value that is no
/// Unicode is taken as it is. Empty after that, as unset.
pub fn env_path_value(v: &OsStr) -> Option<PathBuf> {
    let v = v.to_str().map_or(v, |s| OsStr::new(unquoted(s)));
    if v.is_empty() { None } else { Some(PathBuf::from(v)) }
}

/// Returns `dir` as an absolute path, creating it, after checking that it is
/// outside the source tree: a cache folder kept elsewhere than under the
/// cache's root.
pub fn cache_dir_at(dir: &Path) -> Result<PathBuf> {
    let dir = std::path::absolute(dir).with_context(|| format!("resolving {}", dir.display()))?;
    ensure_outside_repo(&dir)?;
    std::fs::create_dir_all(&dir).with_context(|| format!("creating {}", dir.display()))?;
    Ok(dir)
}

/// `%LOCALAPPDATA%/larp/<name>` (elsewhere the XDG or home cache).
fn default_dir(name: &str) -> Result<PathBuf> {
    let base = default_base(
        std::env::var_os("LOCALAPPDATA").as_deref(),
        std::env::var_os("XDG_CACHE_HOME").as_deref(),
        std::env::var_os("HOME").as_deref(),
    )
    .context("cannot determine a user directory; set LARP_CACHE_DIR and LARP_DATA_DIR")?;
    Ok(base.join("larp").join(name))
}

/// The folder [`default_dir`] is under: `LOCALAPPDATA`, else
/// `XDG_CACHE_HOME`, else `.cache` in `HOME`. A value that is empty or not
/// absolute is as unset (the XDG base directory rule), so the folders are
/// never made relative to whatever folder larp was started in.
fn default_base(
    local: Option<&OsStr>,
    xdg: Option<&OsStr>,
    home: Option<&OsStr>,
) -> Option<PathBuf> {
    base_under(local, xdg, home, ".cache")
}

/// [`default_base`] for any XDG folder: `LOCALAPPDATA`, else `xdg` (the
/// variable of that folder), else `home_suffix` in `HOME`. `LOCALAPPDATA`
/// wins on every OS, as it always did for the cache (a Wine or Proton prefix
/// that exports it keeps both folders together under it).
fn base_under(
    local: Option<&OsStr>,
    xdg: Option<&OsStr>,
    home: Option<&OsStr>,
    home_suffix: &str,
) -> Option<PathBuf> {
    let absolute = |v: Option<&OsStr>| v.map(PathBuf::from).filter(|p| p.is_absolute());
    absolute(local)
        .or_else(|| absolute(xdg))
        .or_else(|| absolute(home).map(|h| h.join(home_suffix)))
}

/// `%LOCALAPPDATA%/larp/data`, else the XDG data home (`XDG_DATA_HOME`, or
/// `.local/share` in `HOME`) and `larp/data`: persistent data is not kept in
/// the cache folder, which may be deleted at any time.
fn default_data_dir() -> Result<PathBuf> {
    default_data_dir_from(
        std::env::var_os("LOCALAPPDATA").as_deref(),
        std::env::var_os("XDG_DATA_HOME").as_deref(),
        std::env::var_os("XDG_CACHE_HOME").as_deref(),
        std::env::var_os("HOME").as_deref(),
    )
}

/// [`default_data_dir`] over the given values, each read as [`default_base`]
/// reads its own. Data an earlier larp left in the cache folder
/// (`<cache base>/larp/data`) is still used while the new folder does not
/// exist yet, or when no data base can be found at all, so existing saves
/// and settings are kept; once the new folder exists it wins. With
/// `LOCALAPPDATA` both are the same folder.
fn default_data_dir_from(
    local: Option<&OsStr>,
    xdg_data: Option<&OsStr>,
    xdg_cache: Option<&OsStr>,
    home: Option<&OsStr>,
) -> Result<PathBuf> {
    let under = |base: PathBuf| base.join("larp").join("data");
    let legacy = || default_base(local, xdg_cache, home).map(under).filter(|p| p.exists());
    match base_under(local, xdg_data, home, ".local/share").map(under) {
        Some(preferred) if preferred.exists() => Ok(preferred),
        Some(preferred) => Ok(legacy().unwrap_or(preferred)),
        None => legacy().context("cannot determine a user directory; set LARP_DATA_DIR"),
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn env(v: &str) -> Option<&OsStr> {
        Some(OsStr::new(v))
    }

    #[test]
    fn neither_asks_for_no_pipelines_folder() {
        assert_eq!(pipelines_override(None, None), None);
    }

    #[test]
    fn the_environment_names_the_pipelines_folder() {
        assert_eq!(
            pipelines_override(env(r"D:\pso"), None),
            Some((PathBuf::from(r"D:\pso"), PipelinesFrom::Env))
        );
    }

    #[test]
    fn the_settings_file_names_the_pipelines_folder() {
        assert_eq!(
            pipelines_override(None, Some(r"E:\larp\pipelines")),
            Some((PathBuf::from(r"E:\larp\pipelines"), PipelinesFrom::Settings))
        );
    }

    #[test]
    fn the_environment_wins_over_the_settings_file() {
        assert_eq!(
            pipelines_override(env(r"D:\pso"), Some(r"E:\larp\pipelines")),
            Some((PathBuf::from(r"D:\pso"), PipelinesFrom::Env))
        );
    }

    #[test]
    fn an_empty_environment_value_is_as_unset() {
        assert_eq!(pipelines_override(env(""), None), None);
        assert_eq!(
            pipelines_override(env(""), Some(r"E:\larp\pipelines")),
            Some((PathBuf::from(r"E:\larp\pipelines"), PipelinesFrom::Settings))
        );
    }

    #[test]
    fn default_or_nothing_in_the_settings_file_is_as_unset() {
        for nothing in ["", "   ", "default", "Default", " default ", "\"\""] {
            assert_eq!(pipelines_override(None, Some(nothing)), None, "{nothing:?}");
        }
        assert_eq!(
            pipelines_override(env(r"D:\pso"), Some("default")),
            Some((PathBuf::from(r"D:\pso"), PipelinesFrom::Env))
        );
    }

    #[test]
    fn the_settings_file_value_is_trimmed_and_unquoted() {
        assert_eq!(
            pipelines_override(None, Some("  \"E:\\my cache\\pipelines\" ")),
            Some((PathBuf::from(r"E:\my cache\pipelines"), PipelinesFrom::Settings))
        );
    }

    /// cmd keeps the quotes of `set LARP_PIPELINE_CACHE_DIR="D:\my pso"` and
    /// the space before `&&`; the variable is read as the file's value is.
    #[test]
    fn the_environment_value_is_trimmed_and_unquoted() {
        for value in ["\"D:\\my pso\"", "D:\\my pso ", " \"D:\\my pso\" "] {
            assert_eq!(
                pipelines_override(env(value), None),
                Some((PathBuf::from(r"D:\my pso"), PipelinesFrom::Env)),
                "{value:?}"
            );
        }
        // Quotes alone are as unset.
        assert_eq!(pipelines_override(env("\"\""), None), None);
    }

    /// A plain, unquoted value passes through byte-identical.
    #[test]
    fn a_plain_environment_value_is_taken_as_it_is() {
        assert_eq!(env_path_value(OsStr::new(r"D:\pso")), Some(PathBuf::from(r"D:\pso")));
    }

    /// cmd keeps the quotes of `set LARP_CACHE_DIR="D:\my pso"`; the value is
    /// read as `pipelines_override` reads it, and quotes alone are as unset.
    #[test]
    fn an_environment_path_value_is_trimmed_and_unquoted() {
        assert_eq!(
            env_path_value(OsStr::new("\"D:\\my pso\"")),
            Some(PathBuf::from(r"D:\my pso"))
        );
        assert_eq!(env_path_value(OsStr::new("\"\"")), None);
    }

    /// A folder of this test's own under the system's temporary folder.
    fn scratch(name: &str) -> PathBuf {
        let dir = std::env::temp_dir().join(format!("larp-core-config-{name}-{}", std::process::id()));
        let _ = std::fs::remove_dir_all(&dir);
        dir
    }

    #[test]
    fn a_cache_folder_elsewhere_is_created_and_absolute() {
        let root = scratch("made");
        let made = cache_dir_at(&root.join("a").join("pipelines")).expect("a folder under the temporary folder");
        assert!(made.is_absolute());
        assert!(made.is_dir());
        let _ = std::fs::remove_dir_all(&root);
    }

    #[test]
    fn a_cache_folder_that_cannot_be_made_is_refused() {
        let root = scratch("refused");
        std::fs::create_dir_all(&root).expect("the scratch folder");
        let file = root.join("a-file");
        std::fs::write(&file, b"").expect("the scratch file");
        assert!(cache_dir_at(&file.join("pipelines")).is_err());
        let _ = std::fs::remove_dir_all(&root);
    }

    /// An empty `XDG_CACHE_HOME` (exported blank by some session scripts)
    /// or `LOCALAPPDATA` is as unset, and a relative one is ignored, as the
    /// XDG base directory rule asks: the folders must not land relative to
    /// the current folder.
    #[cfg(unix)]
    #[test]
    fn an_empty_or_relative_base_folder_is_as_unset() {
        let home = env("/home/u");
        let cache = Some(PathBuf::from("/home/u/.cache"));
        assert_eq!(default_base(None, env(""), home), cache);
        assert_eq!(default_base(env(""), None, home), cache);
        assert_eq!(default_base(env(""), env(""), home), cache);
        assert_eq!(default_base(None, env("cache"), home), cache);
        assert_eq!(default_base(None, None, env("")), None);
        assert_eq!(
            default_base(None, env("/xdg"), home),
            Some(PathBuf::from("/xdg"))
        );
        assert_eq!(
            default_base(env("/local"), env("/xdg"), home),
            Some(PathBuf::from("/local"))
        );
    }

    /// Relative and drive-relative Windows paths are as unset, so defaults
    /// never depend on the current folder.
    #[cfg(windows)]
    #[test]
    fn windows_default_base_ignores_relative_paths_and_uses_priority_order() {
        let home = env(r"C:\Users\u");
        let home_cache = Some(PathBuf::from(r"C:\Users\u\.cache"));
        assert_eq!(default_base(None, env("cache"), home), home_cache);
        assert_eq!(default_base(None, env(r"E:xdg"), home), home_cache);
        assert_eq!(
            default_base(env("cache"), env(r"E:\xdg"), home),
            Some(PathBuf::from(r"E:\xdg"))
        );
        assert_eq!(
            default_base(None, env(r"E:\xdg"), home),
            Some(PathBuf::from(r"E:\xdg"))
        );
        assert_eq!(
            default_base(env(r"D:\local"), env(r"E:\xdg"), home),
            Some(PathBuf::from(r"D:\local"))
        );
    }

    /// The data folder reads each base as the cache does: an empty or
    /// relative `XDG_DATA_HOME`, `LOCALAPPDATA` or `HOME` is as unset.
    #[cfg(unix)]
    #[test]
    fn an_empty_or_relative_data_base_is_as_unset() {
        let home = env("/home/u");
        let share = PathBuf::from("/home/u/.local/share/larp/data");
        let data = |local, xdg, home| default_data_dir_from(local, xdg, None, home).ok();
        assert_eq!(data(None, env(""), home), Some(share.clone()));
        assert_eq!(data(None, env("share"), home), Some(share.clone()));
        assert_eq!(data(env(""), None, home), Some(share.clone()));
        assert_eq!(data(env("local"), None, home), Some(share.clone()));
        assert_eq!(data(env(""), env(""), home), Some(share));
        assert_eq!(data(None, None, env("")), None);
        assert_eq!(data(None, None, env("home")), None);
        assert_eq!(
            data(None, env("/xdg"), env("home")),
            Some(PathBuf::from("/xdg/larp/data"))
        );
    }

    /// `LOCALAPPDATA` (when absolute) wins on every OS for the data folder as
    /// for the cache, so a Wine or Proton prefix that exports it keeps both
    /// under it; XDG values are not consulted then.
    #[cfg(unix)]
    #[test]
    fn an_absolute_local_appdata_wins_for_data_as_for_cache() {
        let local = env("/prefix/AppData/Local");
        assert_eq!(
            default_data_dir_from(local, env("/xdg/share"), env("/xdg/cache"), env("/home/u")).ok(),
            Some(PathBuf::from("/prefix/AppData/Local/larp/data"))
        );
        assert_eq!(
            default_base(local, env("/xdg/cache"), env("/home/u")),
            Some(PathBuf::from("/prefix/AppData/Local"))
        );
    }

    /// Cache and data resolve on their own, so a one-sided override (the
    /// other `LARP_*_DIR` set) needs only its own base.
    #[cfg(unix)]
    #[test]
    fn the_data_default_needs_only_its_own_base() {
        assert_eq!(
            default_data_dir_from(None, env("/xdg/share"), None, None).ok(),
            Some(PathBuf::from("/xdg/share/larp/data"))
        );
        assert_eq!(
            default_base(None, env("/xdg/cache"), None),
            Some(PathBuf::from("/xdg/cache"))
        );
        assert!(default_data_dir_from(None, None, env("/xdg/cache"), None).is_err());
    }

    #[test]
    fn data_an_earlier_larp_left_in_the_cache_folder_is_kept() {
        let root = scratch("legacy-data");
        let home = root.join("home");
        let legacy = home.join(".cache").join("larp").join("data");
        std::fs::create_dir_all(&legacy).expect("create legacy data dir");
        let got = default_data_dir_from(None, None, None, Some(home.as_os_str()));
        assert_eq!(got.ok(), Some(legacy));
        let _ = std::fs::remove_dir_all(&root);
    }

    /// With no data base at all (only `XDG_CACHE_HOME` set), data an earlier
    /// larp left under the cache base is still found; with none there, the
    /// missing base stays an error.
    #[test]
    fn cache_folder_data_is_kept_when_no_data_base_resolves() {
        let root = scratch("legacy-cache-only");
        let cache = root.join("xdg-cache");
        let legacy = cache.join("larp").join("data");
        let data = || default_data_dir_from(None, None, Some(cache.as_os_str()), None);
        assert!(data().is_err(), "no data base and no data in the cache folder");
        std::fs::create_dir_all(&legacy).expect("create legacy data dir");
        assert_eq!(data().ok(), Some(legacy));
        let _ = std::fs::remove_dir_all(&root);
    }

    #[test]
    fn the_new_data_folder_wins_once_it_exists() {
        let root = scratch("both-data");
        let home = root.join("home");
        let legacy = home.join(".cache").join("larp").join("data");
        let preferred = home.join(".local").join("share").join("larp").join("data");
        std::fs::create_dir_all(&legacy).expect("create legacy data dir");
        std::fs::create_dir_all(&preferred).expect("create preferred data dir");
        let got = default_data_dir_from(None, None, None, Some(home.as_os_str()));
        assert_eq!(got.ok(), Some(preferred));
        let _ = std::fs::remove_dir_all(&root);
    }

    #[test]
    fn a_cache_folder_inside_the_source_tree_is_refused() {
        let inside = Path::new(env!("CARGO_MANIFEST_DIR")).join("pipelines-never-made");
        assert!(cache_dir_at(&inside).is_err());
        assert!(!inside.exists());
    }
}
