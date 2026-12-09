//! Frame generation tools a user put in larp's folder: MFG Unlocker and
//! OptiScaler (docs/frame-generation.md). larp ships neither. This finds them
//! and says what larp does about them; `mods` acts on it.
//!
//! - A file is taken for one of the tools by its version resource alone
//!   ([`identify`]: `ProductName` / `OriginalFilename`), never by its name:
//!   `winmm.dll` and `dxgi.dll` beside `larp.exe` are proxy names that any mod
//!   uses.
//! - `OptiScaler.ini` beside OptiScaler says what it does with frame
//!   generation ([`parse_ini`], [`Route`]). With `FGInput=dlssg` (or
//!   `nukems`) it answers for DLSS-G behind NVIDIA Streamline, so DLSS frame
//!   generation has to go through larp's Streamline backend: on larp's own
//!   NGX path OptiScaler sees no frame generation at all.
//! - [`plan`] is everything decided from that, as plain data: whether the
//!   Streamline backend is picked, what is logged, and the sentence for the
//!   F10 menu's frame generation status.
//!
//! Nothing here loads a library, and without one of the tools in the folder
//! nothing is found and nothing changes.

use std::path::{Path, PathBuf};

use larp_hle::mfg::Arch;

/// A frame generation tool, as its version resource names it.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum Tool {
    /// MFG Unlocker (`MFGUnlocker.dll`, usually installed as `winmm.dll`).
    MfgUnlocker,
    /// OptiScaler (`OptiScaler.dll`, installed under a proxy name).
    OptiScaler,
}

/// The names OptiScaler is installed under beside a program (its own setup
/// offers them), and the two it has as a plugin.
const OPTISCALER_NAMES: [&str; 9] = [
    "dxgi.dll",
    "winmm.dll",
    "version.dll",
    "dbghelp.dll",
    "d3d12.dll",
    "wininet.dll",
    "winhttp.dll",
    "OptiScaler.dll",
    "OptiScaler.asi",
];

/// No version resource is looked for past this much of a `.rsrc` section
/// (MFG Unlocker 1.7.3's is 9 MiB: it carries its program data there).
const RSRC_LIMIT: u64 = 48 << 20;

fn u16_at(bytes: &[u8], at: usize) -> Option<u16> {
    let b = bytes.get(at..at.checked_add(2)?)?;
    Some(u16::from_le_bytes([b[0], b[1]]))
}

fn u32_at(bytes: &[u8], at: usize) -> Option<u32> {
    let b = bytes.get(at..at.checked_add(4)?)?;
    Some(u32::from_le_bytes([b[0], b[1], b[2], b[3]]))
}

/// Where the `.rsrc` section of a PE image is in its file (offset, size),
/// from the image's first bytes (`headers`).
fn rsrc_range(headers: &[u8]) -> Option<(u64, u64)> {
    if u16_at(headers, 0)? != 0x5A4D {
        return None;
    }
    let nt = u32_at(headers, 0x3C)? as usize;
    if u32_at(headers, nt)? != 0x0000_4550 {
        return None;
    }
    let sections = usize::from(u16_at(headers, nt.checked_add(6)?)?);
    let optional = usize::from(u16_at(headers, nt.checked_add(20)?)?);
    let table = nt.checked_add(24)?.checked_add(optional)?;
    (0..sections).find_map(|n| {
        let at = table.checked_add(n.checked_mul(40)?)?;
        let name = headers.get(at..at.checked_add(8)?)?;
        if name != b".rsrc\0\0\0" {
            return None;
        }
        let size = u32_at(headers, at + 16)?;
        let offset = u32_at(headers, at + 20)?;
        (size != 0 && offset != 0).then_some((u64::from(offset), u64::from(size)))
    })
}

/// The value of `key` in the version resource's string table, looked for in
/// the bytes of the `.rsrc` section: the key as UTF-16 with its NUL, the
/// padding to a 32-bit boundary, then the value up to its NUL. Only `.rsrc`
/// is given here: elsewhere in an image the same key is program data
/// (MFG Unlocker itself holds `ProductName` followed by `OptiScaler`, to
/// know OptiScaler by). The last one found stands.
fn version_string(rsrc: &[u8], key: &str) -> Option<String> {
    let needle: Vec<u8> = key
        .encode_utf16()
        .chain([0])
        .flat_map(u16::to_le_bytes)
        .collect();
    let mut found = None;
    let mut from = 0;
    while let Some(at) = rsrc
        .get(from..)
        .and_then(|rest| rest.windows(needle.len()).position(|w| w == needle))
    {
        let mut start = from + at + needle.len();
        from = start;
        // Padding: at most one NUL word.
        if u16_at(rsrc, start) == Some(0) {
            start += 2;
        }
        let value: Vec<u16> = (0..128)
            .map_while(|n| u16_at(rsrc, start + n * 2).filter(|&c| c != 0))
            .collect();
        if !value.is_empty() {
            found = Some(String::from_utf16_lossy(&value));
        }
    }
    found
}

/// The tool a version resource names, by `ProductName` and
/// `OriginalFilename`.
fn classify(product: Option<&str>, original: Option<&str>) -> Option<Tool> {
    let is = |value: Option<&str>, name: &str| {
        value.is_some_and(|v| v.trim().eq_ignore_ascii_case(name))
    };
    if is(product, "MFG Unlocker") || is(original, "MFGUnlocker.dll") {
        Some(Tool::MfgUnlocker)
    } else if is(product, "OptiScaler") || is(original, "OptiScaler.dll") {
        Some(Tool::OptiScaler)
    } else {
        None
    }
}

/// The tool the `.rsrc` section `rsrc` names.
fn identify_rsrc(rsrc: &[u8]) -> Option<Tool> {
    classify(
        version_string(rsrc, "ProductName").as_deref(),
        version_string(rsrc, "OriginalFilename").as_deref(),
    )
}

/// The tool the file at `path` is, by its version resource; `None` for any
/// other file, and for one that cannot be read. Reads the headers and the
/// `.rsrc` section only; nothing is loaded or run.
pub fn identify(path: &Path) -> Option<Tool> {
    use std::io::{Read, Seek, SeekFrom};
    let mut file = std::fs::File::open(path).ok()?;
    let mut headers = Vec::new();
    file.by_ref().take(8192).read_to_end(&mut headers).ok()?;
    let (offset, size) = rsrc_range(&headers)?;
    file.seek(SeekFrom::Start(offset)).ok()?;
    let mut rsrc = Vec::new();
    file.take(size.min(RSRC_LIMIT))
        .read_to_end(&mut rsrc)
        .ok()?;
    identify_rsrc(&rsrc)
}

/// What `OptiScaler.ini` says of frame generation; `None` where a key is
/// not there or left at `auto`.
#[derive(Debug, Clone, Default, PartialEq, Eq)]
pub struct OptiScaler {
    /// `[FrameGen] Enabled`.
    pub enabled: Option<bool>,
    /// `[FrameGen] FGInput`, lowercase (`dlssg`, `nukems`, `fsrfg`, `upscaler`, `nofg`, ...).
    pub input: Option<String>,
    /// `[FrameGen] FGOutput`, lowercase (`xefg`, `fsrfg`, `nukems`, `nofg`).
    pub output: Option<String>,
    /// `[XeFG] InterpolationCount`: the frames XeFG generates to each.
    pub interpolation: Option<u32>,
    /// `[DLSS] RenderPresetForAll` where `RenderPresetOverride=true` and the
    /// preset is not the default (0): OptiScaler then picks DLSS's preset,
    /// not larp.
    pub dlss_preset: Option<u32>,
}

/// Reads `OptiScaler.ini` ([`OptiScaler`]). Sections and keys without regard
/// to case; `;` starts a comment line; `auto` and an empty value are "not
/// set".
pub fn parse_ini(text: &str) -> OptiScaler {
    let mut found = OptiScaler::default();
    let mut section = String::new();
    let mut preset_override = false;
    let mut preset = None;
    for line in text.lines() {
        let line = line.trim().trim_start_matches('\u{feff}');
        if line.is_empty() || line.starts_with(';') || line.starts_with('#') {
            continue;
        }
        if let Some(name) = line.strip_prefix('[').and_then(|l| l.split(']').next()) {
            section = name.trim().to_ascii_lowercase();
            continue;
        }
        let Some((key, value)) = line.split_once('=') else {
            continue;
        };
        let key = key.trim().to_ascii_lowercase();
        let value = value.trim().to_ascii_lowercase();
        if value.is_empty() || value == "auto" {
            continue;
        }
        let truth = match value.as_str() {
            "true" | "1" => Some(true),
            "false" | "0" => Some(false),
            _ => None,
        };
        match (section.as_str(), key.as_str()) {
            ("framegen", "enabled") => found.enabled = truth,
            ("framegen", "fginput") => found.input = Some(value),
            ("framegen", "fgoutput") => found.output = Some(value),
            ("xefg", "interpolationcount") => {
                found.interpolation = value.parse().ok().filter(|n| (1..=8).contains(n))
            }
            ("dlss", "renderpresetoverride") => preset_override = truth == Some(true),
            ("dlss", "renderpresetforall") => {
                preset = value.parse::<u32>().ok().filter(|&n| n != 0)
            }
            _ => {}
        }
    }
    found.dlss_preset = preset.filter(|_| preset_override);
    found
}

/// What OptiScaler does with frame generation, as its file says.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum Route {
    /// None: off, or no input or output named.
    Off,
    /// It answers for DLSS-G behind Streamline (`FGInput=dlssg` or
    /// `nukems`) and makes the frames with its output: larp's DLSS frame
    /// generation through the Streamline backend is what feeds it.
    ThroughStreamline,
    /// It takes its inputs from the upscaler or from FSR frame generation
    /// and presents the frames itself: larp's own frame generation is not
    /// part of it.
    ItsOwn,
}

impl OptiScaler {
    pub fn route(&self) -> Route {
        let named = |v: &Option<String>| v.as_deref().filter(|v| *v != "nofg").map(str::to_owned);
        let (Some(input), Some(_)) = (named(&self.input), named(&self.output)) else {
            return Route::Off;
        };
        if self.enabled != Some(true) {
            return Route::Off;
        }
        match input.as_str() {
            "dlssg" | "nukems" => Route::ThroughStreamline,
            _ => Route::ItsOwn,
        }
    }

    /// The generator of `FGOutput`, as it is called.
    fn generator(&self) -> &'static str {
        match self.output.as_deref() {
            Some("xefg") => "XeSS frame generation (XeFG)",
            Some("fsrfg") => "FSR frame generation",
            Some("nukems") => "FSR 3 frame generation (dlssg-to-fsr3)",
            _ => "its own generator",
        }
    }
}

/// The tools found in larp's folder.
#[derive(Debug, Clone, Default, PartialEq, Eq)]
pub struct Found {
    /// MFG Unlocker, where it is.
    pub unlocker: Option<PathBuf>,
    /// OptiScaler, where it is, and its `OptiScaler.ini` if it has one.
    pub optiscaler: Option<(PathBuf, Option<OptiScaler>)>,
}

/// Where MFG Unlocker is looked for when nobody asked for it: larp's own
/// folders only (`<bin>\mfg`, `<root>\mfg`, then beside `larp.exe`). The
/// folders under `%LOCALAPPDATA%` are another program's or an older
/// install's: those are used only when asked for (`LARP_MFG_UNLOCKER=1`).
fn unlocker_places(bin: &Path) -> Vec<PathBuf> {
    let mut dirs = vec![bin.join("mfg")];
    if let Some(root) = bin.parent() {
        dirs.push(root.join("mfg"));
    }
    let mut places: Vec<PathBuf> = dirs
        .iter()
        .flat_map(|dir| [dir.join("winmm.dll"), dir.join("MFGUnlocker.dll")])
        .collect();
    places.push(bin.join("winmm.dll"));
    places
}

/// The tools in `bin` (the folder of `larp.exe`). `identify` is [`identify`];
/// `read` reads a text file.
pub fn find_in(
    bin: &Path,
    identify: &dyn Fn(&Path) -> Option<Tool>,
    read: &dyn Fn(&Path) -> Option<String>,
) -> Found {
    let unlocker = unlocker_places(bin)
        .into_iter()
        .find(|p| identify(p) == Some(Tool::MfgUnlocker));
    let optiscaler = OPTISCALER_NAMES
        .iter()
        .map(|name| bin.join(name))
        .find(|p| identify(p) == Some(Tool::OptiScaler))
        .map(|dll| {
            let ini = read(&bin.join("OptiScaler.ini")).map(|text| parse_ini(&text));
            (dll, ini)
        });
    Found {
        unlocker,
        optiscaler,
    }
}

/// The tools beside this `larp.exe`, looked for once.
pub fn found() -> &'static Found {
    static FOUND: std::sync::OnceLock<Found> = std::sync::OnceLock::new();
    FOUND.get_or_init(|| {
        let Some(bin) = std::env::current_exe()
            .ok()
            .and_then(|exe| exe.parent().map(Path::to_path_buf))
        else {
            return Found::default();
        };
        find_in(
            &bin,
            &|p| p.is_file().then(|| identify(p)).flatten(),
            &|p| {
                std::fs::read(p)
                    .ok()
                    .map(|bytes| String::from_utf8_lossy(&bytes).into_owned())
            },
        )
    })
}

/// How a line of [`Plan`] is logged.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum Level {
    Info,
    Warn,
}

/// What larp does about OptiScaler and an unlocker on this card.
#[derive(Debug, Clone, Default, PartialEq, Eq)]
pub struct Plan {
    /// The Streamline backend is picked (`larp_hle::slfg::prefer`).
    pub streamline: bool,
    /// What is logged, in order.
    pub lines: Vec<(Level, String)>,
    /// The sentence for the menu's frame generation status
    /// (`larp_hle::mfg::set_optiscaler`), where OptiScaler is there.
    pub note: Option<String>,
}

/// What [`plan`] is told of the run.
#[derive(Debug, Clone, Copy)]
pub struct Run<'a> {
    /// An external MFG Unlocker was loaded.
    pub unlocker: bool,
    /// The card (`larp_hle::mfg::arch`).
    pub arch: Arch,
    /// `LARP_FG_BACKEND`, where the user named a backend.
    pub backend: Option<&'a str>,
    /// Streamline's files: found, or the first one missing and where it was
    /// looked for (`larp_hle::slfg::find_runtime`).
    pub streamline: Result<(), &'a larp_hle::slfg::MissingFile>,
}

const GUIDE: &str = "docs/frame-generation.md";

/// What larp does about the tools found. `optiscaler` is `None` without
/// OptiScaler, `Some(None)` with OptiScaler and no `OptiScaler.ini`.
///
/// - OptiScaler answering for DLSS-G (`Route::ThroughStreamline`): the
///   Streamline backend is picked unless the user named a backend; a missing
///   Streamline file, or `LARP_FG_BACKEND=ngx`, is warned of, since
///   OptiScaler then never sees frame generation.
/// - OptiScaler generating by itself: said, with what to set in F10.
/// - A DLSS preset forced in `OptiScaler.ini`: said (it is OptiScaler's
///   choice then, not larp's, and the first thing to undo when the picture
///   shimmers after installing a pack).
/// - #4478: an external unlocker on an RTX 20/30 card without OptiScaler
///   answering for DLSS-G. The unlocker's own DLSS-G start on those cards
///   can fail ("DLSS frame generation could not start on this GPU"), and
///   its XeSS route needs OptiScaler: said at the start, with what to add.
pub fn plan(optiscaler: Option<Option<&OptiScaler>>, run: Run) -> Plan {
    let mut plan = Plan::default();
    let mut say = |level, text: String| plan.lines.push((level, text));
    let route = optiscaler.flatten().map_or(Route::Off, OptiScaler::route);
    let names_other_backend = run
        .backend
        .is_some_and(|b| !matches!(b.trim().to_ascii_lowercase().as_str(), "streamline" | "sl"));
    match optiscaler {
        None => {}
        Some(None) => {
            say(
                Level::Info,
                format!(
                    "OptiScaler is beside larp.exe without an OptiScaler.ini: it generates no frames until its menu (Insert) or that file says so ({GUIDE})"
                ),
            );
            plan.note = Some(
                "OptiScaler: there, no OptiScaler.ini (frame generation as its menu says; Insert)."
                    .to_owned(),
            );
        }
        Some(Some(ini)) => {
            let input = ini.input.as_deref().unwrap_or("auto");
            let output = ini.output.as_deref().unwrap_or("auto");
            let times = ini
                .interpolation
                .filter(|_| ini.output.as_deref() == Some("xefg"))
                .map(|n| n + 1);
            match route {
                Route::Off => {
                    say(
                        Level::Info,
                        format!(
                            "OptiScaler is beside larp.exe with frame generation off in OptiScaler.ini ([FrameGen] Enabled={}, FGInput={input}, FGOutput={output}): larp's frame generation is as without it",
                            ini.enabled.map_or("auto".to_owned(), |b| b.to_string())
                        ),
                    );
                    plan.note = Some(
                        "OptiScaler: there, its frame generation off in OptiScaler.ini.".to_owned(),
                    );
                }
                Route::ThroughStreamline => {
                    let generator = ini.generator();
                    let count =
                        times.map_or(String::new(), |x| format!(", {x}x set in OptiScaler.ini"));
                    say(
                        Level::Info,
                        format!(
                            "OptiScaler answers for DLSS frame generation (FGInput={input}) and makes the frames with {generator} (FGOutput={output}{count})"
                        ),
                    );
                    plan.note = Some(format!(
                        "OptiScaler: frames made by {generator} from DLSS-G's inputs{count} (Insert: its menu)."
                    ));
                    if names_other_backend {
                        say(
                            Level::Warn,
                            format!(
                                "OptiScaler: LARP_FG_BACKEND={} keeps frame generation on larp's own NGX path, where OptiScaler (FGInput={input}) sees none: unset it, or set it to streamline ({GUIDE})",
                                run.backend.unwrap_or_default().trim()
                            ),
                        );
                    } else if let Err(missing) = run.streamline {
                        let searched: Vec<String> = missing
                            .searched
                            .iter()
                            .map(|p| p.display().to_string())
                            .collect();
                        say(
                            Level::Warn,
                            format!(
                                "OptiScaler: Streamline's {} was not found (looked in: {}), so frame generation stays on larp's own NGX path, where OptiScaler (FGInput={input}) sees none\n  put sl.interposer.dll, sl.common.dll, sl.dlss_g.dll, sl.reflex.dll and sl.pcl.dll in the streamline folder beside larp.exe ({GUIDE})",
                                missing.file,
                                if searched.is_empty() {
                                    "no folder".to_owned()
                                } else {
                                    searched.join(", ")
                                }
                            ),
                        );
                    } else if run.backend.is_none() {
                        plan.streamline = true;
                        say(Level::Info, "frame generation: Streamline backend picked for OptiScaler (LARP_FG_BACKEND is not set); in F10 set the frame generator to DLSS and frame generation on".to_owned());
                    }
                }
                Route::ItsOwn => {
                    say(
                        Level::Info,
                        format!(
                            "OptiScaler generates frames by itself (FGInput={input}, FGOutput={output}) from what it hooks: keep larp's own frame generation off in F10, or both generate"
                        ),
                    );
                    plan.note = Some(format!(
                        "OptiScaler: generates by itself (FGInput={input}); keep this setting off."
                    ));
                }
            }
            if let Some(preset) = ini.dlss_preset {
                let letter = char::from_u32(u32::from(b'A') + preset - 1)
                    .filter(char::is_ascii_uppercase)
                    .unwrap_or('?');
                say(
                    Level::Warn,
                    format!(
                        "OptiScaler.ini forces DLSS render preset {preset} ({letter}) for every quality mode ([DLSS] RenderPresetOverride=true): DLSS then runs with OptiScaler's preset, not larp's. If surfaces shimmer or flicker since OptiScaler was added, set RenderPresetOverride=auto first ({GUIDE})"
                    ),
                );
            }
        }
    }
    if run.unlocker && run.arch == Arch::AmpereTuring && route != Route::ThroughStreamline {
        say(
            Level::Warn,
            format!(
                "MFG Unlocker on an RTX 20/30 card without OptiScaler answering for DLSS frame generation: the unlocker's own DLSS-G start can fail on these cards (its message: \"DLSS frame generation could not start on this GPU\", #4478), and its XeSS route needs OptiScaler\n  add OptiScaler beside larp.exe with [FrameGen] Enabled=true, FGInput=dlssg, FGOutput=xefg, or set the frame generator to FSR ({GUIDE})"
            ),
        );
    }
    plan
}

#[cfg(test)]
mod tests {
    use super::*;

    /// A `.rsrc` section's string table: each key and value as the resource
    /// compiler lays them out (UTF-16, NUL, padding to 32 bits).
    fn string_table(pairs: &[(&str, &str)]) -> Vec<u8> {
        let mut out = vec![0u8; 6];
        for (key, value) in pairs {
            while out.len() % 4 != 2 {
                out.push(0);
            }
            out.extend([0u8; 6]); // wLength, wValueLength, wType
            for text in [key, value] {
                out.extend(text.encode_utf16().chain([0]).flat_map(u16::to_le_bytes));
                while out.len() % 4 != 0 {
                    out.push(0);
                }
            }
        }
        out
    }

    /// A PE file whose only section is `.rsrc` with `rsrc` in it.
    fn pe_with_rsrc(rsrc: &[u8]) -> Vec<u8> {
        let mut pe = vec![0u8; 0x400];
        pe[0..2].copy_from_slice(&0x5A4Du16.to_le_bytes());
        pe[0x3C..0x40].copy_from_slice(&0x80u32.to_le_bytes());
        pe[0x80..0x84].copy_from_slice(&0x4550u32.to_le_bytes());
        pe[0x86..0x88].copy_from_slice(&1u16.to_le_bytes()); // sections
        pe[0x94..0x96].copy_from_slice(&0xF0u16.to_le_bytes()); // optional header size
        let table = 0x80 + 24 + 0xF0;
        pe[table..table + 8].copy_from_slice(b".rsrc\0\0\0");
        pe[table + 16..table + 20].copy_from_slice(&(rsrc.len() as u32).to_le_bytes());
        pe[table + 20..table + 24].copy_from_slice(&0x400u32.to_le_bytes());
        pe.extend_from_slice(rsrc);
        pe
    }

    #[test]
    fn a_tool_is_known_by_its_version_resource() {
        let unlocker = string_table(&[
            ("CompanyName", "dashdogy"),
            ("OriginalFilename", "MFGUnlocker.dll"),
            ("ProductName", "MFG Unlocker"),
            ("ProductVersion", "1.7.3"),
        ]);
        assert_eq!(
            version_string(&unlocker, "ProductName").as_deref(),
            Some("MFG Unlocker")
        );
        assert_eq!(
            version_string(&unlocker, "OriginalFilename").as_deref(),
            Some("MFGUnlocker.dll")
        );
        assert_eq!(identify_rsrc(&unlocker), Some(Tool::MfgUnlocker));
        let optiscaler = string_table(&[
            ("OriginalFilename", "OptiScaler.dll"),
            ("ProductName", "OptiScaler"),
        ]);
        assert_eq!(identify_rsrc(&optiscaler), Some(Tool::OptiScaler));
        // Odd-length keys and values are padded differently: both are read.
        let odd = string_table(&[
            ("ProductName", "OptiScaler"),
            ("OriginalFilename", "dxgi.dll"),
        ]);
        assert_eq!(identify_rsrc(&odd), Some(Tool::OptiScaler));
    }

    #[test]
    fn any_other_library_under_a_proxy_name_is_not_a_tool() {
        let windows = string_table(&[
            ("ProductName", "Microsoft® Windows® Operating System"),
            ("OriginalFilename", "WINMM.DLL"),
        ]);
        assert_eq!(identify_rsrc(&windows), None);
        let reshade = string_table(&[("ProductName", "ReShade"), ("OriginalFilename", "dxgi.dll")]);
        assert_eq!(identify_rsrc(&reshade), None);
        assert_eq!(identify_rsrc(&[]), None);
        assert_eq!(identify_rsrc(&string_table(&[("ProductName", "")])), None);
        // A product that only mentions the name is not it.
        assert_eq!(classify(Some("OptiScaler Helper"), None), None);
        assert_eq!(classify(Some(" optiscaler "), None), Some(Tool::OptiScaler));
        assert_eq!(
            classify(None, Some("mfgunlocker.dll")),
            Some(Tool::MfgUnlocker)
        );
    }

    #[test]
    fn the_resource_section_is_found_in_the_file_and_only_it_is_read() {
        let rsrc = string_table(&[("ProductName", "MFG Unlocker")]);
        let pe = pe_with_rsrc(&rsrc);
        assert_eq!(rsrc_range(&pe), Some((0x400, rsrc.len() as u64)));
        assert_eq!(rsrc_range(b"MZ"), None);
        assert_eq!(rsrc_range(&[0u8; 0x400]), None);
        let dir = std::env::temp_dir().join(format!("larp-fgtools-{}", std::process::id()));
        std::fs::create_dir_all(&dir).unwrap();
        let file = dir.join("winmm.dll");
        std::fs::write(&file, &pe).unwrap();
        assert_eq!(identify(&file), Some(Tool::MfgUnlocker));
        // The same words outside .rsrc are program data, as in MFG
        // Unlocker's own image, which names OptiScaler's product.
        let mut data = vec![0u8; 0x400];
        data[..2].copy_from_slice(b"MZ");
        data.extend_from_slice(&rsrc);
        std::fs::write(&file, &data).unwrap();
        assert_eq!(identify(&file), None);
        assert_eq!(identify(&dir.join("not-there.dll")), None);
        let _ = std::fs::remove_dir_all(&dir);
    }

    /// The frame generation keys of the community pack's `OptiScaler.ini`
    /// (OptiScaler 0.9.5; maraciuca and ProcyonVan's settings).
    const PACK_INI: &str = "; OptiScaler\r\n[Upscalers]\r\nDx12Upscaler = dlss\r\n\r\n[FrameGen]\r\n; Enables Frame Generation\r\nEnabled = true\r\nFGInput = DLSSG\r\nFGOutput = XeFG\r\nFTInput = auto\r\n\r\n[XeFG]\r\nInterpolationCount = 4\r\nDepthInverted = auto\r\n\r\n[DLSS]\r\nEnabled = auto\r\nRenderPresetOverride = true\r\nRenderPresetForAll = 1\r\n";

    #[test]
    fn the_packs_ini_is_dlssg_in_xefg_out_five_times_with_a_preset_forced() {
        let ini = parse_ini(PACK_INI);
        assert_eq!(
            ini,
            OptiScaler {
                enabled: Some(true),
                input: Some("dlssg".into()),
                output: Some("xefg".into()),
                interpolation: Some(4),
                dlss_preset: Some(1),
            }
        );
        assert_eq!(ini.route(), Route::ThroughStreamline);
    }

    #[test]
    fn auto_and_off_generate_nothing_and_other_inputs_are_optiscalers_own() {
        assert_eq!(parse_ini("").route(), Route::Off);
        let stock = parse_ini(
            "[FrameGen]\nEnabled = auto\nFGInput = auto\nFGOutput = auto\n[DLSS]\nRenderPresetOverride = auto\nRenderPresetForAll = 5\n",
        );
        assert_eq!(stock, OptiScaler::default());
        assert_eq!(stock.route(), Route::Off);
        let off = parse_ini("[FrameGen]\nEnabled=false\nFGInput=dlssg\nFGOutput=xefg\n");
        assert_eq!(off.route(), Route::Off);
        assert_eq!(
            parse_ini("[FrameGen]\nEnabled=true\nFGInput=dlssg\nFGOutput=nofg\n").route(),
            Route::Off
        );
        assert_eq!(
            parse_ini("[framegen]\nenabled=TRUE\nfginput=Nukems\nfgoutput=nukems\n").route(),
            Route::ThroughStreamline
        );
        assert_eq!(
            parse_ini("[FrameGen]\nEnabled=true\nFGInput=upscaler\nFGOutput=fsrfg\n").route(),
            Route::ItsOwn
        );
        // A key of another section, a comment and a preset left at default.
        let other = parse_ini(
            "[FSRFG]\nEnabled=true\n;[FrameGen]\n;FGInput=dlssg\n[DLSS]\nRenderPresetOverride=true\nRenderPresetForAll=0\n",
        );
        assert_eq!(other, OptiScaler::default());
    }

    /// `Larp/<name>`, with `name`'s parts split at `/`.
    fn at(name: &str) -> PathBuf {
        name.split('/')
            .fold(PathBuf::from("Larp"), |path, part| path.join(part))
    }

    fn tools(files: &[(&str, Tool)], ini: Option<&str>) -> Found {
        let bin = at("bin");
        let files: Vec<(PathBuf, Tool)> =
            files.iter().map(|(name, tool)| (at(name), *tool)).collect();
        find_in(
            &bin,
            &|p| {
                files
                    .iter()
                    .find(|(file, _)| file == p)
                    .map(|(_, tool)| *tool)
            },
            &|p| {
                ini.filter(|_| p.ends_with("OptiScaler.ini"))
                    .map(str::to_owned)
            },
        )
    }

    #[test]
    fn the_pack_dropped_into_bin_is_found_whole() {
        let found = tools(
            &[
                ("bin/winmm.dll", Tool::MfgUnlocker),
                ("bin/dxgi.dll", Tool::OptiScaler),
            ],
            Some(PACK_INI),
        );
        assert_eq!(found.unlocker, Some(at("bin/winmm.dll")));
        let (dll, ini) = found.optiscaler.expect("OptiScaler");
        assert_eq!(dll, at("bin/dxgi.dll"));
        assert_eq!(ini.map(|i| i.route()), Some(Route::ThroughStreamline));
    }

    #[test]
    fn nothing_is_found_in_a_stock_folder_or_under_the_wrong_product() {
        assert_eq!(tools(&[], None), Found::default());
        // OptiScaler installed as winmm.dll is not an unlocker, and the
        // unlocker's folders come before a winmm.dll beside larp.exe.
        let found = tools(
            &[
                ("bin/winmm.dll", Tool::OptiScaler),
                ("mfg/MFGUnlocker.dll", Tool::MfgUnlocker),
            ],
            None,
        );
        assert_eq!(found.unlocker, Some(at("mfg/MFGUnlocker.dll")));
        assert_eq!(found.optiscaler, Some((at("bin/winmm.dll"), None)));
        // An unlocker named dxgi.dll is not OptiScaler.
        assert_eq!(
            tools(&[("bin/dxgi.dll", Tool::MfgUnlocker)], None),
            Found::default()
        );
    }

    fn run(unlocker: bool, arch: Arch) -> Run<'static> {
        Run {
            unlocker,
            arch,
            backend: None,
            streamline: Ok(()),
        }
    }

    fn warnings(plan: &Plan) -> Vec<&str> {
        plan.lines
            .iter()
            .filter(|(level, _)| *level == Level::Warn)
            .map(|(_, text)| text.as_str())
            .collect()
    }

    #[test]
    fn without_the_tools_nothing_is_planned() {
        for arch in [Arch::Blackwell, Arch::Ada, Arch::AmpereTuring, Arch::Other] {
            assert_eq!(plan(None, run(false, arch)), Plan::default(), "{arch:?}");
        }
        // The unlocker alone on RTX 40/50 is as before: nothing said here.
        assert_eq!(plan(None, run(true, Arch::Ada)), Plan::default());
    }

    #[test]
    fn the_pack_picks_streamline_and_says_whose_frames_they_are() {
        let ini = parse_ini(PACK_INI);
        let plan = plan(Some(Some(&ini)), run(true, Arch::AmpereTuring));
        assert!(plan.streamline);
        let note = plan.note.as_deref().unwrap_or_default();
        assert!(note.contains("XeFG") && note.contains("5x"), "{note}");
        // The preset the pack forces is the one warning; #4478's is not said.
        let warned = warnings(&plan);
        assert_eq!(warned.len(), 1, "{warned:?}");
        assert!(
            warned[0].contains("render preset 1 (A)")
                && warned[0].contains("RenderPresetOverride=auto"),
            "{warned:?}"
        );
    }

    #[test]
    fn a_backend_the_user_named_stands_and_ngx_is_warned_of() {
        let ini = parse_ini(PACK_INI);
        let named = |backend| {
            plan(
                Some(Some(&ini)),
                Run {
                    backend: Some(backend),
                    ..run(false, Arch::Ada)
                },
            )
        };
        let ngx = named("ngx");
        assert!(!ngx.streamline);
        assert!(
            warnings(&ngx)
                .iter()
                .any(|w| w.contains("LARP_FG_BACKEND=ngx")),
            "{:?}",
            ngx.lines
        );
        let streamline = named(" Streamline");
        assert!(!streamline.streamline, "already asked for: nothing to pick");
        assert!(
            !warnings(&streamline)
                .iter()
                .any(|w| w.contains("LARP_FG_BACKEND")),
            "{:?}",
            streamline.lines
        );
    }

    #[test]
    fn missing_streamline_files_are_named_with_their_folders() {
        let ini = parse_ini(PACK_INI);
        let missing = larp_hle::slfg::MissingFile {
            file: "sl.dlss_g.dll",
            searched: vec![PathBuf::from(r"C:\Larp\bin\streamline")],
        };
        let plan = plan(
            Some(Some(&ini)),
            Run {
                streamline: Err(&missing),
                ..run(false, Arch::Ada)
            },
        );
        assert!(!plan.streamline);
        let warned = warnings(&plan);
        assert!(
            warned
                .iter()
                .any(|w| w.contains("Streamline's sl.dlss_g.dll was not found")
                    && w.contains(r"C:\Larp\bin\streamline")),
            "{warned:?}"
        );
    }

    /// #4478: RTX 3070, MFG Unlocker 1.7.3, no OptiScaler. The unlocker's
    /// log: `sdk_route_requires_optiscaler`, then "Ampere startup
    /// incomplete; ... MFG admission unavailable".
    #[test]
    fn an_unlocker_on_rtx_20_30_without_optiscalers_route_is_warned_of() {
        let said = |plan: &Plan| {
            warnings(plan)
                .iter()
                .any(|w| w.contains("#4478") && w.contains("FGOutput=xefg"))
        };
        assert!(said(&plan(None, run(true, Arch::AmpereTuring))));
        // OptiScaler there, its frame generation off: still the unlocker's own route.
        let off = parse_ini("[FrameGen]\nEnabled=false\nFGInput=dlssg\nFGOutput=xefg\n");
        let with_off = plan(Some(Some(&off)), run(true, Arch::AmpereTuring));
        assert!(said(&with_off) && !with_off.streamline);
        assert!(said(&plan(Some(None), run(true, Arch::AmpereTuring))));
        // Not without the unlocker, and not on the cards DLSS-G runs on.
        assert!(!said(&plan(None, run(false, Arch::AmpereTuring))));
        assert!(!said(&plan(None, run(true, Arch::Ada))));
        assert!(!said(&plan(None, run(true, Arch::Blackwell))));
    }

    #[test]
    fn optiscaler_generating_by_itself_leaves_the_backend_and_says_so() {
        let ini = parse_ini("[FrameGen]\nEnabled=true\nFGInput=upscaler\nFGOutput=fsrfg\n");
        let plan = plan(Some(Some(&ini)), run(false, Arch::Other));
        assert!(!plan.streamline);
        assert!(warnings(&plan).is_empty());
        assert!(
            plan.note
                .as_deref()
                .is_some_and(|n| n.contains("by itself")),
            "{:?}",
            plan.note
        );
    }
}
