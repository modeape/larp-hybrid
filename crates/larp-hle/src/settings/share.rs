//! Export and import of the F10 menu's settings, to share them as one `.ini`.
//!
//! The file names every setting the menu has by its stable key, in three
//! sections: `[settings]` (the options of `settings.ini`), `[menu]` (the
//! menu's own file and the start options) and `[controls]` (the Controls tab:
//! `controls.ini`). It is self-describing: `[larp-settings]` has a `format`
//! and a `version`.
//!
//! Nothing machine-specific goes in: no folder (the pipeline cache), no
//! path, no DLL, nothing that names a device, and no memory budget (its
//! sensible size is the card's). On import an unknown key is ignored, a value
//! the option does not take is skipped, and so is an excluded key or a value
//! that is a path, even if a hand-made file has them. Every value goes through
//! the same save path the menu's own changes use.
//!
//! The pure part (`render`, `parse`, `plan`) knows nothing of the running
//! game; `snapshot` reads the menu's state and `apply` puts a plan into it.

use std::path::{Path, PathBuf};
use std::sync::Mutex;

use larp_game::settings::{SETTINGS, When};

use crate::modules::gameinput::mouse::{self, AutoCenterMode, ControlsImport, Profile};

use super::extra::{self, STARTS, Store};
use super::{LAYER_KEYS, Pick, State, look, menu, parse as parse_choice, save};

/// The columns a note has in the classic panel's one line.
const NOTE_COLUMNS: usize = 74;

/// The file the export writes, beside `settings.ini`.
pub(super) const FILE_NAME: &str = "larp-settings-export.ini";
/// The format's name and version, in `[larp-settings]`.
const FORMAT: &str = "larp-settings";
const VERSION: u32 = 1;
/// A file larger than this is not a settings file.
const MAX_BYTES: u64 = 1 << 20;

const HEADER: &str = "larp-settings";
const SETTINGS_SECTION: &str = "settings";
const MENU_SECTION: &str = "menu";
const CONTROLS_SECTION: &str = "controls";

/// Keys that are never exported and never imported besides the layer's own
/// (`LAYER_KEYS`: folders): the memory budgets, which depend on the machine's
/// card and memory.
const EXCLUDED: &[&str] = &["stream_budget", "card_budget"];

/// Whether `key` is machine-specific: by name, or by looking like a folder,
/// a path, a library or a device.
pub(super) fn excluded(key: &str) -> bool {
    let k = key.to_ascii_lowercase();
    LAYER_KEYS.contains(&k.as_str())
        || EXCLUDED.contains(&k.as_str())
        || k.ends_with("_dir")
        || k.ends_with("_id")
        || ["path", "folder", "dll", "device", "guid", "serial"].iter().any(|w| k.contains(w))
}

/// Whether `value` is a path (a drive, a UNC path or a slash).
fn looks_like_path(value: &str) -> bool {
    value.contains(":\\") || value.contains(":/") || value.starts_with("\\\\") || value.starts_with('/') || value.contains('\\')
}

/// One `key = value` of the export.
#[derive(Clone, Debug, PartialEq, Eq)]
pub(super) struct Entry {
    pub(super) section: &'static str,
    pub(super) key: String,
    pub(super) value: String,
}

fn entry(section: &'static str, key: &str, value: impl Into<String>) -> Entry {
    Entry { section, key: key.to_owned(), value: value.into() }
}

/// Start options of the menu that are an action or what shows right now, not
/// a value the file keeps (the preset's two options are exported themselves).
fn not_kept(key: &str) -> bool {
    matches!(key, "graphics_preset" | "panel_shown")
}

/// What the F10 menu has now, as entries, every excluded key left out.
pub(super) fn snapshot(s: &State) -> Vec<Entry> {
    let mut out = Vec::new();
    for o in &s.opts {
        let text = o.wanted.map_or("default", |i| o.def.choices[i].text);
        out.push(entry(SETTINGS_SECTION, o.def.key, text));
    }
    out.push(entry(MENU_SECTION, "style", if menu::classic(s) { "classic" } else { "new" }));
    out.push(entry(MENU_SECTION, "see", menu::see(s).to_string()));
    out.push(entry(MENU_SECTION, "text", look::text_name(s)));
    // The console only when it was chosen in the menu: else it follows the host.
    if menu::value(s, "console").is_some() {
        out.push(entry(MENU_SECTION, "console", if menu::series_s(s) { "series-s" } else { "series-x" }));
    }
    for (i, start) in STARTS.iter().enumerate() {
        if start.store == Store::Menu && !not_kept(start.key) {
            out.push(entry(MENU_SECTION, start.key, start.values[extra::current(s, i)].0));
        }
    }
    let profile = mouse::profile();
    out.push(entry(CONTROLS_SECTION, "profile", profile.as_str()));
    out.push(entry(CONTROLS_SECTION, "enabled", if mouse::live_enabled() { "1" } else { "0" }));
    out.push(entry(CONTROLS_SECTION, "sensitivity", format!("{:.2}", mouse::look_sensitivity())));
    out.push(entry(CONTROLS_SECTION, "invert_y", if mouse::look_invert_y() { "1" } else { "0" }));
    out.push(entry(CONTROLS_SECTION, "wheel_invert", if mouse::wheel_invert() { "1" } else { "0" }));
    out.push(entry(CONTROLS_SECTION, "vehicle_auto_center", mouse::vehicle_auto_center_mode().ini_value()));
    out.push(entry(CONTROLS_SECTION, "keyboard_driving", if mouse::keyboard_driving_wanted() { "1" } else { "0" }));
    // A preset profile is its name; only a custom layout lists its keys.
    if profile == Profile::Custom {
        for key in mouse::CONTROLS
            .iter()
            .map(|m| m.key)
            .chain(mouse::INI_ONLY_BINDINGS.iter().copied())
        {
            if let Some(text) = mouse::binding_text(key) {
                out.push(entry(CONTROLS_SECTION, key, text));
            }
        }
    }
    out.retain(|e| !excluded(&e.key));
    out
}

/// The export's text.
pub(super) fn render(entries: &[Entry]) -> String {
    let mut out = String::from(
        "; LarpCity settings export (F10 menu). Share this file and import it with\n\
         ; F10 > Import settings (Picture tab; Display tab in the new look).\n\
         ; Never in it: folders (pipeline cache), paths, DLLs, device names,\n\
         ; memory budgets. Unknown keys are ignored and invalid values skipped.\n\n",
    );
    out.push_str(&format!("[{HEADER}]\nformat = {FORMAT}\nversion = {VERSION}\n"));
    for section in [SETTINGS_SECTION, MENU_SECTION, CONTROLS_SECTION] {
        let mut any = false;
        for e in entries.iter().filter(|e| e.section == section) {
            if !any {
                out.push_str(&format!("\n[{section}]\n"));
                any = true;
            }
            out.push_str(&format!("{} = {}\n", e.key, e.value));
        }
    }
    out
}

/// A line of an import file: its number, section, key and value.
#[derive(Debug, PartialEq, Eq)]
pub(super) struct Line {
    pub(super) number: usize,
    pub(super) section: String,
    pub(super) key: String,
    pub(super) value: String,
}

/// The lines of an import file, or why it is not a settings file.
pub(super) fn parse(text: &str) -> Result<Vec<Line>, String> {
    let text = text.trim_start_matches('\u{feff}');
    let mut section = String::new();
    let mut lines = Vec::new();
    for (i, raw) in text.lines().enumerate() {
        let t = raw.split([';', '#']).next().unwrap_or("").trim();
        if t.is_empty() {
            continue;
        }
        if let Some(name) = t.strip_prefix('[').and_then(|r| r.strip_suffix(']')) {
            section = name.trim().to_ascii_lowercase();
            continue;
        }
        if let Some((k, v)) = t.split_once('=') {
            lines.push(Line { number: i + 1, section: section.clone(), key: k.trim().to_ascii_lowercase(), value: v.trim().to_owned() });
        }
    }
    let header = |key: &str| lines.iter().rev().find(|l| l.section == HEADER && l.key == key).map(|l| l.value.as_str());
    let version = header("version")
        .and_then(|v| v.parse::<u32>().ok())
        .filter(|_| header("format").is_none_or(|f| f.eq_ignore_ascii_case(FORMAT)))
        .ok_or_else(|| "not a settings file made by the export (no [larp-settings] version)".to_owned())?;
    if version == 0 || version > VERSION {
        return Err(format!("version {version} is not one this build reads (it reads up to {VERSION})"));
    }
    Ok(lines)
}

/// A value of the menu's own file to set.
#[derive(Debug, PartialEq)]
pub(super) enum MenuSet {
    Style { classic: bool },
    See(u8),
    Text(&'static str),
    Console { series_s: bool },
}

/// What an import will do, checked: nothing here is applied yet.
#[derive(Default)]
pub(super) struct Plan {
    /// An option of `SETTINGS` (its index) and the pick.
    pub(super) settings: Vec<(usize, Pick)>,
    pub(super) menu: Vec<MenuSet>,
    /// A start option of `STARTS` (its index) and the index of its value.
    pub(super) starts: Vec<(usize, usize)>,
    pub(super) controls: ControlsImport,
    /// Keys skipped and why.
    pub(super) skipped: Vec<(String, String)>,
    /// Keys the layer does not know (not a failure: a newer file's, say).
    pub(super) ignored: Vec<String>,
}

impl Plan {
    /// How many values the plan sets.
    #[cfg(test)]
    pub(super) fn count(&self) -> usize {
        self.settings.len() + self.menu.len() + self.starts.len() + self.controls.count()
    }
}

fn flag(value: &str) -> Option<bool> {
    match value.to_ascii_lowercase().as_str() {
        "1" | "on" | "true" | "yes" => Some(true),
        "0" | "off" | "false" | "no" => Some(false),
        _ => None,
    }
}

fn not_a_value(plan: &mut Plan, name: &str, value: &str) {
    plan.skipped.push((name.to_owned(), format!("`{value}` is not a value it takes")));
}

/// The lines with a key that comes again later left out: of a key written
/// twice (a hand-edited file) the last line counts, whatever the section's
/// kind, so a value is applied and counted once.
fn last_line_wins(lines: &[Line]) -> Vec<&Line> {
    let mut seen = std::collections::HashSet::new();
    let mut kept: Vec<&Line> = lines.iter().rev().filter(|l| seen.insert((l.section.as_str(), l.key.as_str()))).collect();
    kept.reverse();
    kept
}

/// Checks every line of an import file against what the menu has.
pub(super) fn plan(lines: &[Line]) -> Plan {
    let mut plan = Plan::default();
    for l in last_line_wins(lines) {
        if l.section == HEADER {
            continue;
        }
        let name = format!("{}.{}", l.section, l.key);
        if excluded(&l.key) {
            plan.skipped.push((name, "machine-specific, never imported".to_owned()));
            continue;
        }
        if looks_like_path(&l.value) {
            plan.skipped.push((name, "a path, never imported".to_owned()));
            continue;
        }
        let bad = |plan: &mut Plan| not_a_value(plan, &name, &l.value);
        match l.section.as_str() {
            SETTINGS_SECTION => match SETTINGS.iter().position(|d| d.key == larp_game::settings::renamed_key(&l.key).unwrap_or(&l.key)) {
                None => plan.ignored.push(name),
                Some(i) => match parse_choice(&SETTINGS[i], &l.value) {
                    Some(pick) => plan.settings.push((i, pick)),
                    None => bad(&mut plan),
                },
            },
            MENU_SECTION => match l.key.as_str() {
                "style" => match l.value.to_ascii_lowercase().as_str() {
                    "classic" => plan.menu.push(MenuSet::Style { classic: true }),
                    "new" => plan.menu.push(MenuSet::Style { classic: false }),
                    _ => bad(&mut plan),
                },
                "see" => match l.value.parse::<u8>().ok().filter(|v| menu::SEES.contains(v)) {
                    Some(v) => plan.menu.push(MenuSet::See(v)),
                    None => bad(&mut plan),
                },
                "text" => match look::text_names().iter().find(|t| t.eq_ignore_ascii_case(&l.value)) {
                    Some(t) => plan.menu.push(MenuSet::Text(t)),
                    None => bad(&mut plan),
                },
                "console" => match l.value.to_ascii_lowercase().as_str() {
                    "series-s" => plan.menu.push(MenuSet::Console { series_s: true }),
                    "series-x" => plan.menu.push(MenuSet::Console { series_s: false }),
                    _ => bad(&mut plan),
                },
                key => match STARTS.iter().position(|st| st.key == key && st.store == Store::Menu && !not_kept(key)) {
                    None => plan.ignored.push(name),
                    Some(i) => match STARTS[i].values.iter().position(|v| v.0.eq_ignore_ascii_case(&l.value)) {
                        Some(v) => plan.starts.push((i, v)),
                        None => bad(&mut plan),
                    },
                },
            },
            CONTROLS_SECTION => match l.key.as_str() {
                "profile" => match Profile::parse(&l.value) {
                    Some(p) => plan.controls.profile = Some(p),
                    None => bad(&mut plan),
                },
                "enabled" => match flag(&l.value) {
                    Some(v) => plan.controls.enabled = Some(v),
                    None => bad(&mut plan),
                },
                "invert_y" => match flag(&l.value) {
                    Some(v) => plan.controls.invert_y = Some(v),
                    None => bad(&mut plan),
                },
                "wheel_invert" => match flag(&l.value) {
                    Some(v) => plan.controls.wheel_invert = Some(v),
                    None => bad(&mut plan),
                },
                "sensitivity" => match l.value.parse::<f32>().ok().filter(|v| (mouse::MIN_SENS..=mouse::MAX_SENS).contains(v)) {
                    Some(v) => plan.controls.sensitivity = Some(v),
                    None => bad(&mut plan),
                },
                "keyboard_driving" => match flag(&l.value) {
                    Some(v) => plan.controls.keyboard_driving = Some(v),
                    None => bad(&mut plan),
                },
                "vehicle_auto_center" => match AutoCenterMode::parse(&l.value) {
                    Some(m) => plan.controls.vehicle_auto_center = Some(m),
                    None => bad(&mut plan),
                },
                key => match mouse::binding_spec(key) {
                    None => plan.ignored.push(name),
                    Some((key, _)) if mouse::INI_ONLY_BINDINGS.contains(&key)
                        && l.value.eq_ignore_ascii_case("default") => {
                        plan.controls.binds.push((key, None));
                    }
                    Some((key, _)) => match mouse::clean_binding(&l.value) {
                        Some(text) => plan.controls.binds.push((key, Some(text))),
                        None => bad(&mut plan),
                    },
                },
            },
            _ => plan.ignored.push(name),
        }
    }
    plan
}

/// The result of an import, for the menu's note and the log.
pub(super) struct Outcome {
    pub(super) applied: usize,
    pub(super) skipped: Vec<(String, String)>,
    pub(super) ignored: usize,
    /// Something waits for the next start.
    pub(super) restart: bool,
}

impl Outcome {
    pub(super) fn note(&self) -> String {
        let mut note = larp_core::i18n::format("share.imported", &[&self.applied, &self.skipped.len(), &self.ignored]);
        if self.restart {
            note.push(' ');
            note.push_str(larp_core::i18n::text("share.restart"));
        }
        note
    }
}

/// Whether a start option's change waits for the next start: not the display
/// mode (set at once, as Alt+Enter does), not the panels' (read at their next
/// painting), and not live DualSense controls (`ds_trigger_strength`,
/// `ds_lightbar`, `haptics_gain`, or `ds_haptics` while the mixer hook is active).
fn start_needs_restart(key: &str) -> bool {
    start_needs_restart_with_haptics(key, crate::modules::gameinput::dualsense_haptics_live())
}

fn start_needs_restart_with_haptics(key: &str, haptics_live: bool) -> bool {
    !matches!(key, "display_mode" | "ds_trigger_strength" | "ds_lightbar" | "haptics_gain")
        && !key.starts_with("panel_")
        && !(key == "ds_haptics" && haptics_live)
}

/// Whether the Controls values to import wait for the next start: only the vehicle camera's
/// auto-center, without its hook (keyboard driving applies at once).
fn controls_need_restart(c: &ControlsImport, auto_center_now: AutoCenterMode, hook_active: bool) -> bool {
    !hook_active && c.vehicle_auto_center.is_some_and(|m| m != auto_center_now)
}

/// Puts a checked plan into the menu: every value through the menu's own
/// way of changing it (so it is saved where the menu saves it).
pub(super) fn apply(s: &mut State, mut plan: Plan) -> Outcome {
    let mut applied = 0;
    let mut restart = false;
    for (i, pick) in std::mem::take(&mut plan.settings) {
        let key = SETTINGS[i].key;
        if let Some(var) = s.opts[i].def.env.filter(|_| s.opts[i].env.is_some()) {
            plan.skipped.push((format!("{SETTINGS_SECTION}.{key}"), format!("fixed by {var} in the environment")));
            continue;
        }
        if s.opts[i].wanted != pick && matches!(s.opts[i].when(s.live), When::Start(_)) {
            restart = true;
        }
        menu::change(s, i, pick);
        applied += 1;
    }
    for set in std::mem::take(&mut plan.menu) {
        match set {
            MenuSet::Style { classic } => {
                if menu::classic(s) != classic {
                    menu::switch_style(s);
                }
            }
            MenuSet::See(v) => menu::set_see(s, v),
            MenuSet::Text(name) => menu::set_value(s, "text", (name != look::text_names()[0]).then_some(name)),
            MenuSet::Console { series_s } => {
                if menu::console_fixed() {
                    plan.skipped.push((format!("{MENU_SECTION}.console"), "fixed on the command line".to_owned()));
                    continue;
                }
                if menu::series_s(s) != series_s {
                    menu::switch_console(s);
                    restart = true;
                }
            }
        }
        applied += 1;
    }
    for (i, v) in std::mem::take(&mut plan.starts) {
        let key = STARTS[i].key;
        if extra::fixed(i) {
            plan.skipped.push((format!("{MENU_SECTION}.{key}"), "fixed by the environment or command line".to_owned()));
            continue;
        }
        if extra::current(s, i) != v {
            extra::set(s, i, v);
            restart |= start_needs_restart(key);
        }
        applied += 1;
    }
    let mut controls = std::mem::take(&mut plan.controls);
    if controls.enabled.is_some() && mouse::controls_mode() == mouse::ControlsMode::Pad {
        controls.enabled = None;
        plan.skipped.push((format!("{CONTROLS_SECTION}.enabled"), "fixed by LARP_CONTROLS=pad".to_owned()));
    }
    let controls_count = controls.count();
    // Read before the import changes them: what runs now against what is asked.
    let controls_restart = controls_need_restart(
        &controls,
        mouse::vehicle_auto_center_mode(),
        crate::vehicle::auto_center_hook_active(),
    );
    if controls_count > 0 {
        match mouse::import_controls(&controls) {
            Ok(path) => {
                applied += controls_count;
                restart |= controls_restart;
                println!("settings       import: controls saved to {}", path.display());
            }
            Err(e) => plan.skipped.push((format!("{CONTROLS_SECTION}.*"), format!("controls.ini not saved ({e})"))),
        }
    }
    for (key, why) in &plan.skipped {
        println!("settings       import: skipped {key}: {why}");
    }
    for key in &plan.ignored {
        println!("settings       import: ignored unknown key {key}");
    }
    Outcome { applied, skipped: plan.skipped, ignored: plan.ignored.len(), restart }
}

/// Reads `path` as an export and applies it; the note says what happened.
pub(super) fn import_file(s: &mut State, path: &Path) -> String {
    let result = (|| -> Result<Outcome, String> {
        let meta = std::fs::metadata(path).map_err(|e| e.to_string())?;
        if meta.len() > MAX_BYTES {
            return Err("the file is too large to be a settings file".to_owned());
        }
        let bytes = std::fs::read(path).map_err(|e| e.to_string())?;
        let lines = parse(&mouse::decode_controls(&bytes))?;
        Ok(apply(s, plan(&lines)))
    })();
    match result {
        Ok(outcome) => {
            println!(
                "settings       import: {}: {} applied, {} skipped, {} ignored{}",
                path.display(),
                outcome.applied,
                outcome.skipped.len(),
                outcome.ignored,
                if outcome.restart { ", some at the next start" } else { "" }
            );
            outcome.note()
        }
        Err(e) => {
            println!("settings       import: {} not imported ({e})", path.display());
            larp_core::i18n::format("share.import_failed", &[&e])
        }
    }
}

/// `path` as an absolute path Explorer and the Shell take: made absolute
/// against the working folder (an empty one is the working folder itself),
/// slashes and `..` as the OS normalises them, and without the `\\?\` prefix.
pub(super) fn absolute_clean(path: &Path) -> PathBuf {
    let path = if path.as_os_str().is_empty() { Path::new(".") } else { path };
    let abs = std::path::absolute(path).unwrap_or_else(|_| path.to_path_buf());
    PathBuf::from(strip_verbatim(&abs.to_string_lossy()))
}

/// `text` without a verbatim prefix: `\\?\C:\x` is `C:\x`, `\\?\UNC\h\s` is `\\h\s`.
fn strip_verbatim(text: &str) -> String {
    if let Some(rest) = text.strip_prefix(r"\\?\UNC\") {
        format!(r"\\{rest}")
    } else if let Some(rest) = text.strip_prefix(r"\\?\") {
        rest.to_owned()
    } else {
        text.to_owned()
    }
}

/// `text` in at most `width` columns, its end kept (`...` before it).
/// Columns as the panel counts them: a CJK character takes two, so a path
/// under a Chinese or Japanese user name still fits its line.
fn shorten_tail(text: &str, width: usize) -> String {
    use larp_core::i18n::{char_width, display_width};
    if display_width(text) <= width {
        return text.to_owned();
    }
    let room = width.saturating_sub(3);
    let (mut used, mut start) = (0, text.len());
    for (at, c) in text.char_indices().rev() {
        used += char_width(c);
        if used > room {
            break;
        }
        start = at;
    }
    format!("...{}", &text[start..])
}

/// Where the export is written: beside `settings.ini`.
pub(super) fn export_path(s: &State) -> PathBuf {
    s.path.with_file_name(FILE_NAME)
}

/// Writes the export and shows it in Explorer; the note says where.
pub(super) fn export(s: &State) -> String {
    let entries = snapshot(s);
    let path = export_path(s);
    match save(&path, &render(&entries)) {
        Ok(()) => {
            let full = absolute_clean(&path);
            println!("settings       export: {} values written to {}", entries.len(), full.display());
            show_in_explorer(&full);
            // One line of the classic panel (74 columns): the path's end if it does not fit.
            let room = NOTE_COLUMNS.saturating_sub(larp_core::i18n::display_width(&larp_core::i18n::format("share.exported", &[&entries.len(), &""])));
            larp_core::i18n::format("share.exported", &[&entries.len(), &shorten_tail(&full.to_string_lossy(), room)])
        }
        Err(e) => {
            println!("settings       export: {} not written ({e})", path.display());
            larp_core::i18n::format("share.export_failed", &[&e])
        }
    }
}

/// Selects `file` in Explorer, from a thread of its own (nothing waits).
#[cfg(windows)]
fn show_in_explorer(file: &Path) {
    use std::os::windows::process::CommandExt;
    let arg = format!("/select,\"{}\"", file.display());
    let _ = std::thread::Builder::new().name("larp-show-export".into()).spawn(move || {
        // Explorer's exit code is 1 on success: only a failure to start counts.
        if let Err(e) = std::process::Command::new("explorer.exe").raw_arg(arg).spawn() {
            tracing::warn!("settings: explorer.exe did not open the export ({e})");
        }
    });
}

#[cfg(not(windows))]
fn show_in_explorer(_file: &Path) {}

// ------------------------------------------------------------------ dialog

/// The open-file dialog's state: it runs on a thread of its own, so that the
/// title's and the renderer's threads never wait for it.
#[derive(Default)]
enum Dialog {
    #[default]
    Idle,
    Running,
    /// The file chosen, none if cancelled, or why not.
    Done(Result<Option<PathBuf>, String>),
}

static DIALOG: Mutex<Dialog> = Mutex::new(Dialog::Idle);

fn dialog() -> std::sync::MutexGuard<'static, Dialog> {
    DIALOG.lock().unwrap_or_else(|e| e.into_inner())
}

/// Whether the dialog is open. The menu takes all input meanwhile.
pub(super) fn picking() -> bool {
    matches!(*dialog(), Dialog::Running)
}

/// The dialog's result, once, if it has ended.
pub(super) fn take_picked() -> Option<Result<Option<PathBuf>, String>> {
    let mut state = dialog();
    if matches!(*state, Dialog::Done(_)) {
        match std::mem::take(&mut *state) {
            Dialog::Done(result) => Some(result),
            _ => None,
        }
    } else {
        None
    }
}

/// Opens the dialog (in `start`'s folder) on its own thread. False if a
/// dialog is open already or the thread cannot start.
pub(super) fn start_picker(start: Option<PathBuf>) -> bool {
    {
        let mut state = dialog();
        if !matches!(*state, Dialog::Idle) {
            return false;
        }
        *state = Dialog::Running;
    }
    let owner = game_window();
    let spawned = std::thread::Builder::new().name("larp-import-dialog".into()).spawn(move || {
        let result = std::panic::catch_unwind(|| pick_file(owner, start.as_deref()))
            .unwrap_or_else(|_| Err("the file dialog failed".to_owned()));
        *dialog() = Dialog::Done(result);
    });
    if spawned.is_err() {
        *dialog() = Dialog::Idle;
        return false;
    }
    true
}

/// The window the dialog belongs to: the foreground window if it is ours (the
/// menu was just used in it), else none.
#[cfg(windows)]
fn game_window() -> isize {
    use windows_sys::Win32::System::Threading::GetCurrentProcessId;
    use windows_sys::Win32::UI::WindowsAndMessaging::{GetForegroundWindow, GetWindowThreadProcessId};
    // SAFETY: plain queries; the handle is only passed on.
    unsafe {
        let hwnd = GetForegroundWindow();
        if hwnd.is_null() {
            return 0;
        }
        let mut pid = 0u32;
        GetWindowThreadProcessId(hwnd, &mut pid);
        if pid == GetCurrentProcessId() { hwnd as isize } else { 0 }
    }
}

#[cfg(not(windows))]
fn game_window() -> isize {
    0
}

/// The native open-file dialog (`IFileOpenDialog`): the `.ini` chosen, none
/// if cancelled.
#[cfg(windows)]
fn pick_file(owner: isize, start: Option<&Path>) -> Result<Option<PathBuf>, String> {
    use std::ffi::OsString;
    use std::os::windows::ffi::{OsStrExt, OsStringExt};
    use windows::Win32::Foundation::HWND;
    use windows::Win32::System::Com::{
        CLSCTX_INPROC_SERVER, COINIT_APARTMENTTHREADED, CoCreateInstance, CoInitializeEx, CoTaskMemFree, CoUninitialize,
    };
    use windows::Win32::UI::Shell::Common::COMDLG_FILTERSPEC;
    use windows::Win32::UI::Shell::{
        FOS_FILEMUSTEXIST, FOS_FORCEFILESYSTEM, FOS_NOCHANGEDIR, FOS_PATHMUSTEXIST, FileOpenDialog, IFileOpenDialog, IShellItem,
        SHCreateItemFromParsingName, SIGDN_FILESYSPATH,
    };
    use windows::core::{HRESULT, PCWSTR, w};

    const ERROR_CANCELLED: u32 = 1223;
    // SAFETY: COM on a thread of its own, initialised and uninitialised here;
    // every interface is released before `CoUninitialize`.
    unsafe {
        let init = CoInitializeEx(None, COINIT_APARTMENTTHREADED);
        if init.is_err() {
            return Err(format!("COM did not start ({init:?})"));
        }
        let result = (|| -> windows::core::Result<Option<PathBuf>> {
            let dialog: IFileOpenDialog = CoCreateInstance(&FileOpenDialog, None, CLSCTX_INPROC_SERVER)?;
            let options = dialog.GetOptions()?;
            dialog.SetOptions(options | FOS_FORCEFILESYSTEM | FOS_PATHMUSTEXIST | FOS_FILEMUSTEXIST | FOS_NOCHANGEDIR)?;
            dialog.SetTitle(w!("Import F10 settings (.ini)"))?;
            let types = [
                COMDLG_FILTERSPEC { pszName: w!("Settings (*.ini)"), pszSpec: w!("*.ini") },
                COMDLG_FILTERSPEC { pszName: w!("All files"), pszSpec: w!("*.*") },
            ];
            dialog.SetFileTypes(&types)?;
            if let Some(start) = start {
                let wide: Vec<u16> = start.as_os_str().encode_wide().chain(std::iter::once(0)).collect();
                if let Ok(item) = SHCreateItemFromParsingName::<_, _, IShellItem>(PCWSTR(wide.as_ptr()), None) {
                    let _ = dialog.SetFolder(&item);
                }
            }
            let parent = (owner != 0).then(|| HWND(owner as *mut core::ffi::c_void));
            if let Err(e) = dialog.Show(parent) {
                if e.code() == HRESULT::from_win32(ERROR_CANCELLED) {
                    return Ok(None);
                }
                return Err(e);
            }
            let item = dialog.GetResult()?;
            let name = item.GetDisplayName(SIGDN_FILESYSPATH)?;
            let path = PathBuf::from(OsString::from_wide(name.as_wide()));
            CoTaskMemFree(Some(name.0 as *const core::ffi::c_void));
            Ok(Some(path))
        })();
        CoUninitialize();
        result.map_err(|e| e.to_string())
    }
}

#[cfg(not(windows))]
fn pick_file(_owner: isize, _start: Option<&Path>) -> Result<Option<PathBuf>, String> {
    Err("no file dialog on this host".to_owned())
}

/// What the file dialog gave: imported, or why not.
pub(super) fn finish_pick(s: &mut State, result: Result<Option<PathBuf>, String>) -> String {
    match result {
        Ok(None) => larp_core::i18n::text("share.cancelled").to_owned(),
        Err(e) => larp_core::i18n::format("share.dialog_failed", &[&e]),
        Ok(Some(path)) => import_file(s, &path),
    }
}

/// Starts the import's dialog; the note says what to do or why not.
pub(super) fn start_import(s: &State) -> String {
    // The dialog's start folder must be absolute (`SHCreateItemFromParsingName`);
    // a bare `settings.ini` has the working folder.
    let start = Some(absolute_clean(s.path.parent().unwrap_or(Path::new(""))));
    if start_picker(start) {
        larp_core::i18n::text("share.choose").to_owned()
    } else {
        larp_core::i18n::text("share.dialog_busy").to_owned()
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn entries() -> Vec<Entry> {
        vec![
            entry(SETTINGS_SECTION, "gamma", "default"),
            entry(SETTINGS_SECTION, "upscaler", "default"),
            entry(MENU_SECTION, "style", "new"),
            entry(MENU_SECTION, "see", "30"),
            entry(MENU_SECTION, "text", "large"),
            entry(MENU_SECTION, "advisor", "0"),
            entry(CONTROLS_SECTION, "profile", "custom"),
            entry(CONTROLS_SECTION, "sensitivity", "1.50"),
            entry(CONTROLS_SECTION, "invert_y", "1"),
            entry(CONTROLS_SECTION, "vehicle_auto_center", "auto"),
            entry(CONTROLS_SECTION, "keyboard_driving", "1"),
            entry(CONTROLS_SECTION, "move_up", "Up"),
            entry(CONTROLS_SECTION, "enter_vehicle", "F, E"),
            entry(CONTROLS_SECTION, "jump", "none"),
        ]
    }

    #[test]
    fn what_is_exported_is_imported_as_it_was() {
        let text = render(&entries());
        assert!(text.contains("[larp-settings]\nformat = larp-settings\nversion = 1"), "{text}");
        let plan = plan(&parse(&text).expect("our own export parses"));
        assert!(plan.skipped.is_empty(), "{:?}", plan.skipped);
        assert!(plan.ignored.is_empty(), "{:?}", plan.ignored);
        let keys: Vec<&str> = plan.settings.iter().map(|&(i, _)| SETTINGS[i].key).collect();
        assert_eq!(keys, ["gamma", "upscaler"]);
        assert!(plan.settings.iter().all(|&(_, pick)| pick.is_none()), "default stays default");
        assert_eq!(plan.menu, [MenuSet::Style { classic: false }, MenuSet::See(30), MenuSet::Text("large")]);
        assert_eq!(plan.starts.len(), 1);
        let (i, v) = plan.starts[0];
        assert_eq!((STARTS[i].key, STARTS[i].values[v].0), ("advisor", "0"));
        let c = &plan.controls;
        assert_eq!(c.profile, Some(Profile::Custom));
        assert_eq!(c.sensitivity, Some(1.5));
        assert_eq!(c.invert_y, Some(true));
        assert_eq!(c.vehicle_auto_center, Some(AutoCenterMode::Auto));
        assert_eq!(
            c.binds,
            [("move_up", Some("Up".to_owned())), ("enter_vehicle", Some("F, E".to_owned())), ("jump", Some("none".to_owned()))]
        );
        assert_eq!(c.keyboard_driving, Some(true));
        assert_eq!(plan.count(), 2 + 3 + 1 + 5 + 3);
    }

    #[test]
    fn auxiliary_bindings_restore_custom_keys_and_defaults() {
        let text = render(&[
            entry(CONTROLS_SECTION, "profile", "custom"),
            entry(CONTROLS_SECTION, "map", "none"),
            entry(CONTROLS_SECTION, "confirm", "F8"),
            entry(CONTROLS_SECTION, "cancel", "default"),
        ]);
        let planned = plan(&parse(&text).unwrap());
        assert!(planned.skipped.is_empty() && planned.ignored.is_empty());
        assert_eq!(
            planned.controls.binds,
            [("map", Some("none".to_owned())), ("confirm", Some("F8".to_owned())), ("cancel", None)]
        );
    }

    #[test]
    fn custom_and_classic_backups_restore_their_controls_on_disk() {
        let ini = b"profile = custom\nmelee = Mouse3, B, Mouse3\nconfirm = F8\npause = F7\nmap = none\nextra_key = keep\n";
        super::super::look::tests::with_controls(ini, |state, path| {
            let backup = || plan(&parse(&render(&snapshot(state))).unwrap()).controls;
            let custom = backup();
            assert_eq!(custom.profile, Some(Profile::Custom));

            mouse::set_profile(Profile::Classic).unwrap();
            let classic = backup();
            assert_eq!(classic.profile, Some(Profile::Classic));
            assert!(classic.binds.is_empty());

            mouse::import_controls(&custom).unwrap();
            assert_eq!(mouse::profile(), Profile::Custom);
            let saved = std::fs::read_to_string(path).unwrap();
            for expected in ["melee = Mouse3, B", "confirm = F8", "pause = F7", "map = none", "extra_key = keep"] {
                assert!(saved.lines().any(|line| line == expected), "{expected}");
            }
            assert!(!saved.lines().any(|line| line.starts_with("cancel =")));

            mouse::import_controls(&classic).unwrap();
            assert_eq!(mouse::profile(), Profile::Classic);
            let saved = std::fs::read_to_string(path).unwrap();
            for expected in ["confirm = ENTER", "cancel = BACKSPACE", "pause = P", "map = none", "extra_key = keep"] {
                assert!(saved.lines().any(|line| line == expected), "{expected}");
            }
            assert!(!saved.lines().any(|line| line.starts_with("melee =")));
        });
    }

    #[test]
    fn custom_backup_uses_effective_legacy_binding_precedence() {
        let ini = b"profile = custom\nmove_up = W\nmoveup = Up, Mouse4\nright_stick_up = I\nrightstickup = F8, Mouse5\n";
        super::super::look::tests::with_controls(ini, |state, path| {
            // The runtime resolves legacy spellings first. The backup must export
            // those effective keys rather than the conflicting canonical values.
            let text = render(&snapshot(state));
            let planned = plan(&parse(&text).expect("our own export parses"));
            assert!(planned.skipped.is_empty(), "{:?}", planned.skipped);
            assert!(planned.ignored.is_empty(), "{:?}", planned.ignored);
            assert!(
                planned
                    .controls
                    .binds
                    .contains(&("move_up", Some("Up, Mouse4".to_owned()))),
                "{:?}",
                planned.controls.binds
            );
            assert!(
                planned
                    .controls
                    .binds
                    .contains(&("right_stick_up", Some("F8, Mouse5".to_owned()))),
                "{:?}",
                planned.controls.binds
            );

            mouse::import_controls(&planned.controls).unwrap();
            let saved = std::fs::read_to_string(path).unwrap();
            for expected in ["move_up = Up, Mouse4", "right_stick_up = F8, Mouse5"] {
                assert!(saved.lines().any(|line| line == expected), "{expected}\n{saved}");
            }
            assert!(!saved.lines().any(|line| line.starts_with("moveup =")));
            assert!(!saved.lines().any(|line| line.starts_with("rightstickup =")));
            assert_eq!(mouse::format_binding("move_up"), "Up, Mouse4");
            assert_eq!(mouse::format_binding("right_stick_up"), "F8, Mouse5");
        });
    }

    fn assert_canonical_binding_backup(ini: &[u8], expected: [&str; 3]) {
        super::super::look::tests::with_controls(ini, |state, path| {
            let text = render(&snapshot(state));
            let planned = plan(&parse(&text).expect("our own export parses"));
            assert!(planned.skipped.is_empty(), "{:?}", planned.skipped);
            assert!(planned.ignored.is_empty(), "{:?}", planned.ignored);
            let keys = ["menu", "view", "flight_throttle_up"];
            for (key, name) in keys.into_iter().zip(expected) {
                assert!(
                    planned
                        .controls
                        .binds
                        .contains(&(key, Some(name.to_owned()))),
                    "{key} = {name} in {text}"
                );
            }

            mouse::import_controls(&planned.controls).unwrap();
            let saved = mouse::parse_ini_text(&std::fs::read_to_string(path).unwrap());
            for (key, name) in keys.into_iter().zip(expected) {
                assert_eq!(saved.get(key).map(String::as_str), Some(name), "{key}");
            }
            for alias in ["start", "back", "select", "flightthrottleup"] {
                assert!(!saved.contains_key(alias), "{alias}");
            }
        });
    }

    #[test]
    fn custom_backup_prefers_canonical_bindings() {
        assert_canonical_binding_backup(
            b"profile = custom\nmenu = F6\nstart = F7, F7\nview = F8\nback = F9\nselect = F10, F10\nflight_throttle_up = F2\nflightthrottleup = F3, F3\n",
            ["F6", "F8", "F2"],
        );
    }

    #[test]
    fn custom_backup_falls_back_to_legacy_aliases_when_canonical_is_invalid() {
        assert_canonical_binding_backup(
            b"profile = custom\nmenu = NotAKey\nstart = F7, F7\nview = NotAKey\nback = NotAKey\nselect = F10, F10\nflight_throttle_up = NotAKey\nflightthrottleup = F3, F3\n",
            ["F7", "F10", "F3"],
        );
    }

    #[test]
    fn custom_backup_preserves_explicitly_unbound_canonical_bindings() {
        assert_canonical_binding_backup(
            b"profile = custom\nmenu = none\nstart = F7\nview = unbound\nback = F9\nselect = F10\nflight_throttle_up = none\nflightthrottleup = F3\n",
            ["none", "none", "none"],
        );
    }

    #[test]
    fn a_choice_of_every_option_round_trips() {
        // Each option's every value, as the export would write it.
        for def in SETTINGS.iter() {
            let mut texts = vec!["default"];
            texts.extend(def.choices.iter().map(|c| c.text));
            for (n, text) in texts.iter().enumerate() {
                let file = render(&[entry(SETTINGS_SECTION, def.key, *text)]);
                let plan = plan(&parse(&file).unwrap());
                assert!(plan.skipped.is_empty(), "{} = {text}: {:?}", def.key, plan.skipped);
                let (i, pick) = plan.settings[0];
                assert_eq!(SETTINGS[i].key, def.key);
                assert_eq!(pick, n.checked_sub(1), "{} = {text}", def.key);
            }
        }
    }

    #[test]
    fn an_export_with_an_old_key_still_imports() {
        let text = "[larp-settings]\nversion = 1\n[settings]\ntex_lod_scale_global = 0.75\n";
        let plan = plan(&parse(text).unwrap());
        assert_eq!(plan.settings.len(), 1);
        assert_eq!(SETTINGS[plan.settings[0].0].key, "texture_distance_all");
        assert!(plan.ignored.is_empty());
    }

    #[test]
    fn unknown_keys_are_ignored_and_invalid_values_are_skipped() {
        let text = "[larp-settings]\nversion = 1\n[settings]\nno_such_option = 3\ngamma = banana\nupscaler = default\n\
                    [menu]\nsee = 33\nstyle = sideways\nfuture_thing = 1\n[controls]\nsensitivity = 99\nmove_up = NotAKey\n\
                    invert_y = maybe\n[extras]\nx = 1\n";
        let plan = plan(&parse(text).unwrap());
        assert_eq!(plan.settings.len(), 1);
        assert_eq!(SETTINGS[plan.settings[0].0].key, "upscaler");
        assert!(plan.menu.is_empty());
        let skipped: Vec<&str> = plan.skipped.iter().map(|(k, _)| k.as_str()).collect();
        assert_eq!(
            skipped,
            ["settings.gamma", "menu.see", "menu.style", "controls.sensitivity", "controls.move_up", "controls.invert_y"]
        );
        assert_eq!(plan.ignored, ["settings.no_such_option", "menu.future_thing", "extras.x"]);
        assert_eq!(plan.count(), 1);
    }

    #[test]
    fn machine_specific_keys_and_paths_are_never_imported() {
        let text = "[larp-settings]\nversion = 1\n[layer]\nkeep_graphics_pipelines = 1\npipeline_cache_dir = E:\\pso\n\
                    [settings]\npipeline_cache_dir = default\ngamma = D:\\x\n[menu]\nstream_budget = 4000\ncard_budget = 8192\n\
                    dlss_dll_path = C:\\a.dll\nstyle = /etc/passwd\n";
        let plan = plan(&parse(text).unwrap());
        assert_eq!(plan.count(), 0);
        assert_eq!(plan.skipped.len(), 8, "{:?}", plan.skipped);
        assert!(plan.ignored.is_empty());
    }

    #[test]
    fn the_export_never_has_a_machine_specific_key() {
        for key in LAYER_KEYS.iter().chain(EXCLUDED) {
            assert!(excluded(key), "{key}");
        }
        for def in SETTINGS.iter() {
            assert!(!excluded(def.key), "{} would never be exported", def.key);
        }
        for st in STARTS {
            assert_eq!(excluded(st.key), matches!(st.key, "stream_budget" | "card_budget"), "{}", st.key);
        }
        for m in mouse::CONTROLS {
            assert!(!excluded(m.key), "{} would never be exported", m.key);
        }
        // The text of a render has no path or excluded key whatever goes in:
        // `snapshot` filters, and a path never passes `plan` either.
        let mut e = entries();
        e.push(entry(SETTINGS_SECTION, "pipeline_cache_dir", "default"));
        e.retain(|x| !excluded(&x.key));
        // The header's comment names what is left out; only the values count.
        let text: String = render(&e).lines().filter(|l| !l.starts_with(';')).collect::<Vec<_>>().join("\n");
        for bad in ["pipeline_cache_dir", "keep_graphics_pipelines", "stream_budget", "card_budget", ":\\", "dll"] {
            assert!(!text.to_ascii_lowercase().contains(bad), "{bad} in {text}");
        }
    }

    #[test]
    fn a_file_that_is_not_an_export_is_refused() {
        assert!(parse("gamma = default\n").is_err());
        assert!(parse("[larp-settings]\nversion = 0\n").is_err());
        assert!(parse("[larp-settings]\nversion = 2\n").is_err());
        assert!(parse("[larp-settings]\nformat = something-else\nversion = 1\n").is_err());
        assert!(parse("[larp-settings]\nversion = x\n").is_err());
        assert!(parse("\u{feff}[LARP-SETTINGS]\nVersion = 1\n").is_ok());
        assert!(parse("[larp-settings]\nversion = 1 ; ours\n").is_ok());
    }

    /// Import into a state in a scratch folder: the settings file is the
    /// menu's own file, written the way a change in the menu writes it.
    #[test]
    fn an_import_changes_options_through_the_menus_own_save() {
        let dir = std::env::temp_dir().join(format!("larp-share-{}", std::process::id()));
        std::fs::create_dir_all(&dir).expect("a scratch folder");
        let path = dir.join("settings.ini");
        let mut s = State {
            path: path.clone(),
            file: super::super::file::File::parse(&super::super::file::default_text()),
            opts: SETTINGS
                .iter()
                .map(|def| super::super::Opt { def, wanted: None, running: None, queued: None, title: None, env: None })
                .collect(),
            menu: Default::default(),
            manager: None,
            live: false,
            applied: false,
        };
        let gamma = SETTINGS.iter().position(|d| d.key == "gamma").unwrap();
        let choice = SETTINGS[gamma].choices[0].text;
        let text = format!(
            "[larp-settings]\nversion = 1\n[settings]\ngamma = {choice}\nbogus = 1\nresolution = D:\\x\n[menu]\nsee = 50\n"
        );
        let outcome = apply(&mut s, plan(&parse(&text).unwrap()));
        let saved = std::fs::read_to_string(&path).unwrap_or_default();
        let menu_file = std::fs::read_to_string(dir.join("menu_style.ini")).unwrap_or_default();
        let _ = std::fs::remove_dir_all(&dir);
        assert_eq!((outcome.applied, outcome.skipped.len(), outcome.ignored), (2, 1, 1));
        assert_eq!(s.opts[gamma].wanted, Some(0));
        assert!(saved.contains(&format!("gamma = {choice}")), "{saved}");
        assert_eq!(menu_file, "see = 50\n");
    }

    #[test]
    fn a_key_written_twice_counts_once_and_the_last_line_wins() {
        let def = &SETTINGS[0];
        let first = def.choices[0].text;
        let adv = STARTS.iter().position(|d| d.key == "advisor").expect("advisor start option");
        let (v0, v1) = (STARTS[adv].values[0].0, STARTS[adv].values[1].0);
        let text = format!(
            "[larp-settings]\nversion = 1\n[settings]\n{k} = default\n{k} = {first}\n\
             [menu]\nsee = 10\nsee = 40\nadvisor = {v0}\nadvisor = {v1}\n\
             [controls]\nsensitivity = 1\nsensitivity = 2\nmove_up = Up\nmove_up = Down\n",
            k = def.key
        );
        let planned = plan(&parse(&text).unwrap());
        assert!(planned.skipped.is_empty() && planned.ignored.is_empty(), "{:?}", planned.skipped);
        assert_eq!(planned.settings.len(), 1);
        assert_eq!(planned.settings[0].1, Some(0), "the second line's choice");
        assert_eq!(planned.menu, [MenuSet::See(40)]);
        assert_eq!(planned.starts.len(), 1);
        assert_eq!(STARTS[planned.starts[0].0].values[planned.starts[0].1].0, v1);
        assert_eq!(planned.controls.sensitivity, Some(2.0));
        assert_eq!(planned.controls.binds, [("move_up", Some("Down".to_owned()))]);
        assert_eq!(planned.count(), 1 + 1 + 1 + 2);
        // A later bad line is the one that counts: the earlier good value is not applied.
        let text = "[larp-settings]\nversion = 1\n[menu]\nsee = 40\nsee = banana\n";
        let later = plan(&parse(text).unwrap());
        assert!(later.menu.is_empty());
        assert_eq!(later.skipped.len(), 1);
    }

    #[test]
    fn panels_and_the_display_mode_do_not_ask_for_a_restart() {
        assert!(!start_needs_restart("display_mode"));
        assert!(!start_needs_restart("ds_trigger_strength"));
        assert!(!start_needs_restart("panel_shown"));
        assert!(!start_needs_restart("panel_anything"));
        assert!(!start_needs_restart("ds_lightbar"));
        assert!(!start_needs_restart("haptics_gain"));
        assert!(!start_needs_restart_with_haptics("ds_haptics", true));
        assert!(start_needs_restart_with_haptics("ds_haptics", false));
        assert!(start_needs_restart("advisor"));
    }

    #[test]
    fn only_the_auto_center_without_its_hook_asks_for_a_restart() {
        let none = ControlsImport::default();
        let drive = |on| ControlsImport { keyboard_driving: Some(on), ..Default::default() };
        let center = |m| ControlsImport { vehicle_auto_center: Some(m), ..Default::default() };
        assert!(!controls_need_restart(&none, AutoCenterMode::Auto, false));
        // Keyboard driving applies at once.
        assert!(!controls_need_restart(&drive(true), AutoCenterMode::Auto, true));
        assert!(!controls_need_restart(&drive(false), AutoCenterMode::Auto, false));
        // The auto-center is live with its hook, a restart without it.
        assert!(!controls_need_restart(&center(AutoCenterMode::Off), AutoCenterMode::Auto, true));
        assert!(controls_need_restart(&center(AutoCenterMode::Off), AutoCenterMode::Auto, false));
        assert!(!controls_need_restart(&center(AutoCenterMode::Auto), AutoCenterMode::Auto, false));
    }

    #[test]
    fn paths_are_made_absolute_and_clean() {
        assert_eq!(strip_verbatim(r"\\?\C:\Games\larp\settings.ini"), r"C:\Games\larp\settings.ini");
        assert_eq!(strip_verbatim(r"\\?\UNC\host\share\x.ini"), r"\\host\share\x.ini");
        assert_eq!(strip_verbatim(r"D:\plain.ini"), r"D:\plain.ini");
        // `settings.ini` has no folder: its parent is empty, which is the working folder.
        let cwd = std::env::current_dir().unwrap();
        let bare = Path::new("settings.ini");
        assert_eq!(bare.parent(), Some(Path::new("")));
        assert_eq!(absolute_clean(bare.parent().unwrap()), absolute_clean(&cwd));
        let rel = absolute_clean(Path::new(r"sub\..\larp-settings-export.ini"));
        assert!(rel.is_absolute(), "{rel:?}");
        assert_eq!(rel, absolute_clean(&cwd).join("larp-settings-export.ini"));
        assert!(!rel.to_string_lossy().starts_with(r"\\?\"));
        #[cfg(windows)]
        {
            let slashes = absolute_clean(Path::new("C:/Games/larp/settings.ini"));
            assert_eq!(slashes, Path::new(r"C:\Games\larp\settings.ini"));
        }
    }

    #[test]
    fn a_long_path_keeps_its_end_in_the_note() {
        assert_eq!(shorten_tail("short", 10), "short");
        let s = shorten_tail(r"C:\Users\someone\AppData\Local\Game\larp-settings-export.ini", 30);
        assert_eq!(s.chars().count(), 30);
        assert!(s.starts_with("...") && s.ends_with("larp-settings-export.ini"), "{s}");
    }

    #[test]
    fn a_path_with_cjk_names_fits_its_columns() {
        use larp_core::i18n::display_width;
        let path = r"C:\Users\张伟\文档\我的游戏\存档\larp-settings-export.ini";
        for width in [28, 30, 31, 34, 40] {
            let s = shorten_tail(path, width);
            assert!(
                display_width(&s) <= width,
                "{s} is {} columns, not {width}",
                display_width(&s)
            );
            assert!(
                display_width(&s) >= width - 1,
                "{s} wastes room in {width} columns"
            );
            assert!(
                s.starts_with("...") && s.ends_with("larp-settings-export.ini"),
                "{s}"
            );
        }
        // A path that fits in columns is left whole.
        assert_eq!(shorten_tail(r"C:\张伟\a.ini", 13), r"C:\张伟\a.ini");
    }
}
