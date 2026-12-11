//! Recommended settings for this PC: what the players' reports say works
//! best on a card of its kind and memory (`docs/recommended-settings.md` has
//! the table and its sources), offered and never applied unasked.
//!
//! [`propose`] is the table as a function: this PC (`larp_gpu::hwinfo`) to
//! lines of `key = value`, each with its reason, and to advice about what
//! the layer does not set itself (the driver's shader heap, tools the player
//! installs). [`changes`] keeps the lines that differ from what is set now.
//! The menu shows them (current, proposed, reason) and applies them on the
//! player's yes; `larp recommend` prints them and writes them with
//! `--apply`. A line only ever names an option of the F10 menu.

use std::path::Path;
use std::sync::OnceLock;

use larp_game::settings::SETTINGS;
use larp_gpu::hwinfo::{Hardware, Os, Vendor};
use larp_gpu::overlay::{self, Band, Panel, Row, Span, Tone};

use super::menu::{self, BACK, CONFIRM, DOWN, LEFT, RIGHT, UP};
use super::{State, extra, file};

/// The card's kind, by its name.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum Family {
    Rtx20,
    Rtx30,
    Rtx40,
    Rtx50,
    /// An NVIDIA card without ray tracing (GTX): release builds do not start on it.
    NvidiaOld,
    /// Radeon RX 6000.
    Rdna2,
    /// Radeon RX 7000.
    Rdna3,
    /// Radeon RX 9000.
    Rdna4,
    /// A Radeon before the RX 6000 (no ray tracing) or one built into a processor.
    AmdOther,
    /// Arc B-series.
    ArcB,
    /// Arc A-series: lacks a D3D12 feature the layer needs.
    ArcA,
    IntelOther,
    Unknown,
}

/// The card's own memory, as the table groups it.
#[derive(Debug, Clone, Copy, PartialEq, Eq, PartialOrd, Ord)]
pub enum Tier {
    /// Under 6 GB.
    Small,
    Gb6,
    Gb8,
    /// 10 to 12 GB.
    Gb12,
    /// 16 GB and more.
    Gb16,
}

pub fn family(hw: &Hardware) -> Family {
    let name = hw.gpu.to_ascii_uppercase();
    // The digits after `tag`, as a number ("RX 6700 XT" -> 6700).
    let number_after = |tag: &str| -> Option<u32> {
        let rest = &name[name.find(tag)? + tag.len()..];
        let digits: String = rest.trim_start().chars().take_while(char::is_ascii_digit).collect();
        digits.parse().ok()
    };
    match hw.vendor {
        Vendor::Nvidia => {
            let ada = name.split(|c: char| !c.is_ascii_alphanumeric()).any(|w| w == "ADA");
            match number_after("RTX") {
                _ if ada => Family::Rtx40,
                Some(n) if (5000..6000).contains(&n) && !name.contains("QUADRO") => Family::Rtx50,
                Some(n) if (4000..5000).contains(&n) && !name.contains("QUADRO") => Family::Rtx40,
                Some(n) if (3000..4000).contains(&n) => Family::Rtx30,
                Some(n) if (2000..3000).contains(&n) => Family::Rtx20,
                // RTX A2000 and the like, Quadro RTX, Titan RTX: as the layer's
                // own frame generation takes them (`larp_gpu::mfg`).
                _ if name.contains("RTX") => Family::Rtx30,
                _ => Family::NvidiaOld,
            }
        }
        Vendor::Amd => match number_after("RX") {
            Some(n) if n >= 9000 => Family::Rdna4,
            Some(n) if n >= 7000 => Family::Rdna3,
            Some(n) if n >= 6000 => Family::Rdna2,
            _ => Family::AmdOther,
        },
        Vendor::Intel => match name.find("ARC").map(|i| &name[i..]) {
            Some(arc) if arc.split(|c: char| !c.is_ascii_alphanumeric()).any(|w| w.len() >= 4 && w.starts_with('B') && w[1..].chars().all(|c| c.is_ascii_digit())) => Family::ArcB,
            Some(arc) if arc.split(|c: char| !c.is_ascii_alphanumeric()).any(|w| w.len() >= 4 && w.starts_with('A') && w[1..4].chars().all(|c| c.is_ascii_digit())) => Family::ArcA,
            _ => Family::IntelOther,
        },
        Vendor::Other => Family::Unknown,
    }
}

/// The tier of a card's memory in MiB. Drivers report a little under the
/// nominal size (an 8 GB card as 8031), so each bound is well under it.
pub const fn tier(vram_mb: u64) -> Tier {
    match vram_mb {
        0..5500 => Tier::Small,
        5500..7000 => Tier::Gb6,
        7000..9000 => Tier::Gb8,
        9000..13500 => Tier::Gb12,
        _ => Tier::Gb16,
    }
}

/// The stream budget the layer takes when none is set: a third of the card's
/// memory (`larp_gpu::pager`), in MiB.
pub const fn auto_stream_mb(vram_mb: u64) -> u64 {
    vram_mb / 3
}

/// Where a line's key is kept.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum Place {
    /// `settings.ini`, an option of `larp_game::settings::SETTINGS`.
    Settings,
    /// The menu's own file (`menu_style.ini`): the console and the budgets.
    Menu,
}

/// When a line applies, by what is set now.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum Guard {
    /// Whenever the value differs.
    Always,
    /// Only while a number of MiB above this is set.
    AboveMb(u64),
    /// Only while this value is set.
    Is(&'static str),
    /// Only while this value is not set.
    Not(&'static str),
}

/// One recommended `key = value`.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub struct Line {
    pub place: Place,
    pub key: &'static str,
    pub value: &'static str,
    pub guard: Guard,
    /// The message key of its reason.
    pub why: &'static str,
    /// Where it comes from and how many independent reports carry it.
    pub evidence: &'static str,
}

/// What the layer does not set itself: said, never done.
#[derive(Debug, Clone, PartialEq, Eq)]
pub enum Advice {
    /// NVIDIA's shader heap is at the driver's default: `larp nv-profile --mb`.
    Heap(u32),
    /// Multi frame generation tools are the player's to install.
    ThirdPartyFrameGeneration,
    /// OptiScaler on Radeon: known crashes.
    OptiScalerOnAmd,
    /// Radeon: menus that close by themselves.
    AmdMenus,
    ArcA,
    ArcB,
    /// No ray tracing: release builds do not start.
    NoRayTracing,
    /// A processor's own graphics picked instead of the card.
    Integrated,
    /// 16 GB of memory or less.
    LowMemory,
    /// Eight logical processors or fewer.
    FewThreads,
    /// No reports from a Steam Deck.
    SteamDeck,
    /// The launcher fixes the console: start the other launcher.
    Launcher(&'static str),
}

impl Advice {
    pub fn text(&self) -> String {
        let t = larp_core::i18n::text;
        match self {
            Advice::Heap(mb) => larp_core::i18n::format("recommend.advice.heap", &[mb]),
            Advice::ThirdPartyFrameGeneration => t("recommend.advice.fg_third_party").to_owned(),
            Advice::OptiScalerOnAmd => t("recommend.advice.optiscaler_amd").to_owned(),
            Advice::AmdMenus => t("recommend.advice.amd_menus").to_owned(),
            Advice::ArcA => t("recommend.advice.arc_a").to_owned(),
            Advice::ArcB => t("recommend.advice.arc_b").to_owned(),
            Advice::NoRayTracing => t("recommend.advice.no_rt").to_owned(),
            Advice::Integrated => t("recommend.advice.igpu").to_owned(),
            Advice::LowMemory => t("recommend.advice.ram16").to_owned(),
            Advice::FewThreads => t("recommend.advice.cpu").to_owned(),
            Advice::SteamDeck => t("recommend.advice.deck").to_owned(),
            Advice::Launcher(cmd) => larp_core::i18n::format("recommend.advice.launcher", &[cmd]),
        }
    }
}

#[derive(Debug, Clone, PartialEq, Eq)]
pub struct Proposal {
    pub family: Family,
    pub tier: Tier,
    pub lines: Vec<Line>,
    pub advice: Vec<Advice>,
}

const fn line(place: Place, key: &'static str, value: &'static str, guard: Guard, why: &'static str, evidence: &'static str) -> Line {
    Line { place, key, value, guard, why, evidence }
}

/// The table: this PC to its recommended settings. `heap` is NVIDIA's shader
/// heap as read (`None`: not read; `Some(None)`: the driver's default).
///
/// Pure: the same PC gives the same lines, and nothing is read or changed.
pub fn propose(hw: &Hardware, heap: Option<Option<u32>>) -> Proposal {
    use Guard::{AboveMb, Always, Is, Not};
    use Place::{Menu, Settings};
    let (family, tier) = (family(hw), tier(hw.vram_mb));
    let mut lines = Vec::new();
    let mut advice = Vec::new();
    // Cards the release builds do not run on get advice, and no settings.
    let unsupported = match family {
        Family::NvidiaOld | Family::AmdOther if hw.os != Os::SteamDeck => {
            advice.push(if hw.vram_mb < 3000 { Advice::Integrated } else { Advice::NoRayTracing });
            true
        }
        Family::ArcA => {
            advice.push(Advice::ArcA);
            true
        }
        Family::IntelOther | Family::Unknown => {
            advice.push(Advice::Integrated);
            true
        }
        _ => false,
    };
    if hw.os == Os::SteamDeck {
        advice.push(Advice::SteamDeck);
    }
    if !unsupported && hw.os != Os::SteamDeck {
        if family == Family::ArcB {
            advice.push(Advice::ArcB);
        }
        // The console: Series S renders to 1080p with smaller pools.
        if tier <= Tier::Gb12 {
            lines.push(line(
                Menu,
                "console",
                "series-s",
                Always,
                "recommend.why.console_s",
                match tier {
                    Tier::Gb12 => "settings-by-spec: 5 reports on 10-12 GB cards (RTX 3080, 3080 Ti, 3060, RX 6700/6700 XT); 2 run Series X at 1440p on an RTX 4070",
                    Tier::Gb8 => "settings-by-spec: 10+ reports on 8 GB cards (Series X: 2 to 12 fps); docs/setup-and-quickstart.md",
                    _ => "docs/setup-and-quickstart.md; settings-by-spec: 3 reports on 6 GB cards",
                },
            ));
        }
        // The output size: 4K down on small cards, 1440p where the card and the display carry it.
        let wide = hw.display.is_some_and(|d| d.height >= 1440 && d.width * 9 == d.height * 16);
        if tier <= Tier::Gb8 {
            lines.push(line(Settings, "resolution", "1920x1080", Is("3840x2160"), "recommend.why.resolution_1080", "settings-by-spec: Series X at 4K on 8-12 GB cards gives 2 to 12 fps (4 reports)"));
        } else if wide {
            let guard = if tier >= Tier::Gb16 && hw.display.is_some_and(|d| d.height >= 2160) {
                Not("3840x2160")
            } else {
                Always
            };
            lines.push(line(Settings, "resolution", "2560x1440", guard, "recommend.why.resolution_1440", "settings-by-spec: 7 reports (RTX 3080, 4070, 4070 Super, 4070 Ti, 4070 Ti Super, RX 6700, RX 9060 XT 16 GB)"));
        }
        // The upscaler's mode: it barely moves the frame rate (the processor
        // is the limit), so it follows the card's memory.
        match tier {
            Tier::Gb8 => lines.push(line(Settings, "upscaler_mode", "balanced", Always, "recommend.why.mode_balanced", "settings-by-spec: pinned RTX 4060 preset with 6 confirmations, 4 more reports on RTX 3060 Ti/3070")),
            Tier::Gb12 | Tier::Gb16 => lines.push(line(Settings, "upscaler_mode", "quality", Always, "recommend.why.mode_quality", "settings-by-spec: 8 reports (RTX 3080, 4070 family, 4090, RX 6700/6700 XT); 4 reports that the mode does not change the frame rate")),
            _ => {}
        }
        // Texture detail: memory on the card.
        match tier {
            Tier::Small | Tier::Gb6 => lines.push(line(Settings, "texture_detail", "2 levels down", Always, "recommend.why.tex_2", "docs/setup-and-quickstart.md; settings-by-spec: 2 reports (low confidence)")),
            Tier::Gb8 => lines.push(line(Settings, "texture_detail", "1 level down", Always, "recommend.why.tex_1", "settings-by-spec: pinned RTX 4060 preset with 6 confirmations, 3 more reports")),
            _ => {}
        }
        // Frame generation, the built-in one, where the base rate carries it.
        if tier >= Tier::Gb12 && matches!(family, Family::Rtx40 | Family::Rtx50 | Family::Rdna2 | Family::Rdna3 | Family::Rdna4) {
            lines.push(line(Settings, "frame_generation", "2x", Is("default"), "recommend.why.fg_2x", "settings-by-spec: 6 reports (RTX 4070, 4070 Super, 4070 Ti Super, 4090, RX 6700, RX 9070 XT); on 8 GB cards 2 reports of a lower base rate, so not there"));
        }
        // The budgets: never above what the card has.
        if tier <= Tier::Gb8 {
            lines.push(line(Menu, "stream_budget", "default", Always, "recommend.why.stream_default", "larp findings (stream budget above the card's share ends in eviction and a frame-rate collapse; one under the title's pool starves streaming, #4320); settings-by-spec values from 2000 to 4500 disagree"));
        } else {
            lines.push(line(Menu, "stream_budget", "default", AboveMb(hw.vram_mb / 2), "recommend.why.stream_default", "larp findings: a stream budget near the card's memory ends in eviction"));
        }
        if hw.vram_mb > 0 {
            lines.push(line(Menu, "card_budget", "default", AboveMb(hw.vram_mb), "recommend.why.card_default", "a VRAM limit above the card's memory limits nothing; v1.3.0 release notes (AMD)"));
        }
        if family == Family::Rdna4 {
            lines.push(line(Settings, "global_illumination_quality", "high", Is("ultra"), "recommend.why.gi_high", "v1.3.0 release notes: triangle artifacts on cars at ultra on the RX 9070 XT"));
        }
        // Advice: what the layer does not set.
        if hw.vendor == Vendor::Nvidia && heap.is_some_and(|h| h.is_none_or(|mb| mb < 1024)) {
            advice.push(Advice::Heap(if hw.vram_mb < 11000 { 1024 } else { 2048 }));
        }
        if matches!(family, Family::Rtx20 | Family::Rtx30) {
            advice.push(Advice::ThirdPartyFrameGeneration);
        }
        if hw.vendor == Vendor::Amd {
            advice.push(Advice::OptiScalerOnAmd);
            if tier >= Tier::Gb12 {
                advice.push(Advice::AmdMenus);
            }
        }
    }
    if (1..=16).contains(&hw.ram_gb) {
        advice.push(Advice::LowMemory);
    }
    if (1..=8).contains(&hw.threads) {
        advice.push(Advice::FewThreads);
    }
    Proposal { family, tier, lines, advice }
}

/// A line that differs from what is set now.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct Change {
    pub line: Line,
    /// What is set now, as the file has it (`default` when it has nothing).
    pub from: String,
    /// What fixes the option elsewhere (a variable, the command line), if
    /// anything: shown, not changed.
    pub fixed: Option<String>,
}

/// The lines of `p` that would change something, given each key's value now
/// (`default` when none is set).
pub fn changes(p: &Proposal, current: &dyn Fn(Place, &str) -> String) -> Vec<Change> {
    p.lines
        .iter()
        .filter_map(|&line| {
            let from = current(line.place, line.key);
            let from = if from.trim().is_empty() { "default".to_owned() } else { from.trim().to_owned() };
            let applies = match line.guard {
                Guard::Always => true,
                Guard::AboveMb(mb) => from.parse::<u64>().is_ok_and(|now| now > mb),
                Guard::Is(v) => from.eq_ignore_ascii_case(v),
                Guard::Not(v) => !from.eq_ignore_ascii_case(v),
            };
            (applies && !from.eq_ignore_ascii_case(line.value)).then_some(Change { line, from, fixed: None })
        })
        .collect()
}

/// This PC in one line: "GeForce RTX 3070, 8 GB · 32 GB RAM · 16 threads · Windows 11 · 2560x1440 144 Hz".
pub fn hardware_line(hw: &Hardware) -> String {
    let mut parts = Vec::new();
    let gpu = if hw.gpu.is_empty() { "?" } else { hw.gpu.as_str() };
    parts.push(if hw.vram_mb > 0 { format!("{gpu}, {} GB", (hw.vram_mb + 512) >> 10) } else { gpu.to_owned() });
    if hw.ram_gb > 0 {
        parts.push(format!("{} GB RAM", hw.ram_gb));
    }
    if hw.threads > 0 {
        parts.push(format!("{} threads", hw.threads));
    }
    parts.push(hw.os.name().to_owned());
    if let Some(d) = hw.display {
        let mut s = format!("{}x{}", d.width, d.height);
        if d.refresh_hz > 0 {
            s.push_str(&format!(" {} Hz", d.refresh_hz));
        }
        if d.hdr {
            s.push_str(" HDR");
        }
        parts.push(s);
    }
    parts.join(" · ")
}

/// This PC, read once.
pub fn hardware() -> &'static Hardware {
    static HW: OnceLock<Hardware> = OnceLock::new();
    HW.get_or_init(larp_gpu::hwinfo::detect)
}

// ------------------------------------------------------------- the files

/// The menu file's key that remembers the first start's question: `ask`
/// (asked at the start until answered), `done` or `never`.
pub(super) const PROMPT_KEY: &str = "recommend_prompt";

/// What `settings.ini` at `settings` and the menu's file beside it have for
/// a key now (`larp recommend`, no title running).
pub fn current_in_files(settings: &Path) -> impl Fn(Place, &str) -> String {
    let text = super::read_text(settings).unwrap_or_default();
    let file = file::File::parse(&text);
    let kept: std::collections::BTreeMap<String, String> = file.entries().map(|e| (e.key.to_owned(), e.value.to_owned())).collect();
    let menu = super::menu_values(settings);
    move |place, key| match place {
        Place::Settings => kept.get(key).cloned().unwrap_or_default(),
        // Without a choice in the menu the start takes Series X.
        Place::Menu if key == "console" => menu.get(key).cloned().unwrap_or_else(|| "series-x".to_owned()),
        Place::Menu => menu.get(key).cloned().unwrap_or_default(),
    }
}

/// Writes `changes` to `settings.ini` at `settings` and the menu's file
/// beside it (`larp recommend --apply`), the other lines kept, and notes
/// that the first start need not ask. The number written.
pub fn apply_to_files(settings: &Path, changes: &[Change]) -> std::io::Result<usize> {
    let text = match super::read_text(settings) {
        Ok(text) => text,
        Err(e) if e.kind() == std::io::ErrorKind::NotFound => file::default_text(),
        Err(e) => return Err(e),
    };
    let mut file = file::File::parse(&text);
    let mut menu = super::menu_values(settings);
    let mut n = 0;
    for c in changes.iter().filter(|c| c.fixed.is_none()) {
        match c.line.place {
            Place::Settings => {
                let Some(def) = SETTINGS.iter().find(|s| s.key == c.line.key) else { continue };
                file.set(def.key, c.line.value, def.page);
            }
            Place::Menu if c.line.value == "default" => {
                menu.remove(c.line.key);
            }
            Place::Menu => {
                menu.insert(c.line.key.to_owned(), c.line.value.to_owned());
            }
        }
        n += 1;
    }
    menu.insert(PROMPT_KEY.to_owned(), "done".to_owned());
    if let Some(dir) = settings.parent() {
        std::fs::create_dir_all(dir)?;
    }
    super::save(settings, &file.text())?;
    let text: String = menu.iter().map(|(k, v)| format!("{k} = {v}\n")).collect();
    super::save(&super::menu_path(settings), &text)?;
    Ok(n)
}

// -------------------------------------------------------------- the menu

/// The question on the screen: what would change, and the buttons.
pub(super) struct Review {
    /// The first start's question (it has "Never ask", and closes the menu).
    first: bool,
    changes: Vec<Change>,
    /// The lines between the heading and the buttons.
    body: Vec<(u16, String, Tone)>,
    top: usize,
    button: usize,
}

#[derive(Clone, Copy, PartialEq, Eq, Debug)]
enum Button {
    Apply,
    NotNow,
    Never,
    Close,
}

impl Review {
    fn buttons(&self) -> &'static [Button] {
        match (self.changes.iter().any(|c| c.fixed.is_none()), self.first) {
            (true, true) => &[Button::Apply, Button::NotNow, Button::Never],
            (true, false) => &[Button::Apply, Button::NotNow],
            (false, _) => &[Button::Close],
        }
    }
}

const COLUMNS: u16 = 76;
/// Lines of the body shown at once.
const BODY: usize = 16;

fn label(c: &Change) -> String {
    let t = larp_core::i18n::text;
    match (c.line.place, c.line.key) {
        (Place::Menu, "console") => t("look.console.label").to_owned(),
        (Place::Menu, key) => t(&format!("look.start.{key}.label")).to_owned(),
        (Place::Settings, key) => SETTINGS.iter().find(|s| s.key == key).map_or(key, menu::setting_label).to_owned(),
    }
}

/// A value as the menu's rows show it.
fn shown(place: Place, key: &str, value: &str) -> String {
    let default = || larp_core::i18n::text("menu.value.default").to_owned();
    match place {
        Place::Menu => match value {
            "series-s" => "Xbox Series S".to_owned(),
            "series-x" => "Xbox Series X".to_owned(),
            "default" => default(),
            mb => format!("{mb} MB"),
        },
        Place::Settings if value == "default" => default(),
        Place::Settings => SETTINGS.iter().find(|s| s.key == key).map_or_else(|| value.to_owned(), |def| super::display_choice(def.target, value)),
    }
}

/// What the running menu has for a key now.
fn current_in(s: &State, place: Place, key: &str) -> String {
    match place {
        Place::Settings => s
            .opts
            .iter()
            .find(|o| o.def.key == key)
            .and_then(|o| o.wanted.map(|i| o.def.choices[i].text.to_owned()))
            .unwrap_or_default(),
        Place::Menu if key == "console" => if menu::series_s(s) { "series-s" } else { "series-x" }.to_owned(),
        Place::Menu => menu::value(s, key).unwrap_or_default(),
    }
}

/// What fixes a change's option elsewhere, if anything.
fn fixed_by(s: &State, c: &Change) -> Option<String> {
    match (c.line.place, c.line.key) {
        (Place::Settings, key) => {
            let o = s.opts.iter().find(|o| o.def.key == key)?;
            o.env.as_ref().and(o.def.env).map(str::to_owned)
        }
        (Place::Menu, "console") => menu::console_fixed().then(|| "--console".to_owned()),
        (Place::Menu, key) => {
            let i = extra::start(key)?;
            extra::fixed(i).then(|| extra::STARTS[i].first.unwrap_or_default().to_owned())
        }
    }
}

/// The review of `p` against what the menu has now.
fn review(s: &State, hw: &Hardware, p: &Proposal, first: bool) -> Review {
    let mut list = changes(p, &|place: Place, key: &str| current_in(s, place, key));
    let mut advice = p.advice.clone();
    for c in &mut list {
        c.fixed = fixed_by(s, c);
        // The launchers name the console on the command line: the other launcher is the way.
        if c.fixed.is_some() && c.line.key == "console" {
            advice.push(Advice::Launcher(if c.line.value == "series-s" { "series-s.cmd" } else { "series-x.cmd" }));
        }
    }
    let width = (COLUMNS - 4) as usize;
    let mut body: Vec<(u16, String, Tone)> = Vec::new();
    for line in menu::wrap(&hardware_line(hw), width) {
        body.push((1, line, Tone::Dim));
    }
    body.push((1, String::new(), Tone::Dim));
    if list.is_empty() {
        body.push((1, larp_core::i18n::text("recommend.none").to_owned(), Tone::Text));
    }
    for c in &list {
        let (from, to) = (shown(c.line.place, c.line.key, &c.from), shown(c.line.place, c.line.key, c.line.value));
        body.push((1, format!("{}:  {from}  ->  {to}", label(c)), if c.fixed.is_some() { Tone::Fixed } else { Tone::Value }));
        if let Some(by) = &c.fixed {
            body.push((3, larp_core::i18n::format("recommend.fixed", &[by]), Tone::Fixed));
        }
        for line in menu::wrap(larp_core::i18n::text(c.line.why), width - 2) {
            body.push((3, line, Tone::Text));
        }
    }
    if !advice.is_empty() {
        body.push((1, String::new(), Tone::Dim));
        body.push((1, larp_core::i18n::text("recommend.advice").to_owned(), Tone::Later));
        for a in &advice {
            for (i, line) in menu::wrap(&a.text(), width - 2).into_iter().enumerate() {
                body.push((if i == 0 { 1 } else { 3 }, if i == 0 { format!("- {line}") } else { line }, Tone::Text));
            }
        }
    }
    let mut r = Review { first, changes: list, body, top: 0, button: 0 };
    // The cursor starts on the button that changes nothing.
    r.button = r.buttons().iter().position(|&b| b != Button::Apply).unwrap_or(0);
    r
}

/// Opens the review over the menu. For the first start's question (`first`)
/// nothing is opened, and the question is settled, when nothing would change.
pub(super) fn open(s: &mut State, first: bool) -> bool {
    let hw = hardware();
    let p = propose(hw, extra::heap());
    let r = review(s, hw, &p, first);
    println!("settings       recommended for {}:", hardware_line(hw));
    for c in &r.changes {
        println!(
            "settings         {} = {} (now {}){}",
            c.line.key,
            c.line.value,
            c.from,
            c.fixed.as_ref().map_or_else(String::new, |by| format!(", fixed by {by}"))
        );
    }
    if first && !r.changes.iter().any(|c| c.fixed.is_none()) {
        menu::set_value(s, PROMPT_KEY, Some("done"));
        return false;
    }
    s.menu.review = Some(r);
    true
}

/// Applies the review's changes, as the menu's rows would. The number applied.
fn apply(s: &mut State, list: &[Change]) -> usize {
    let mut n = 0;
    for c in list.iter().filter(|c| c.fixed.is_none()) {
        match (c.line.place, c.line.key) {
            (Place::Settings, key) => {
                let Some(o) = s.opts.iter().position(|o| o.def.key == key) else { continue };
                let Some(pick) = super::parse(s.opts[o].def, c.line.value) else { continue };
                menu::change(s, o, pick);
            }
            (Place::Menu, "console") => {
                if menu::series_s(s) != (c.line.value == "series-s") {
                    menu::switch_console(s);
                }
            }
            (Place::Menu, key) => {
                let Some(i) = extra::start(key) else { continue };
                let value = if c.line.value == "default" { "" } else { c.line.value };
                let Some(to) = extra::STARTS[i].values.iter().position(|(v, _)| *v == value) else { continue };
                extra::set(s, i, to);
            }
        }
        n += 1;
    }
    n
}

/// The review's share of a press.
pub(super) fn act_on(s: &mut State, act: u32) {
    let Some(r) = s.menu.review.as_mut() else { return };
    let buttons = r.buttons();
    let n = buttons.len();
    let chosen = if act & LEFT != 0 {
        r.button = (r.button + n - 1) % n;
        None
    } else if act & RIGHT != 0 {
        r.button = (r.button + 1) % n;
        None
    } else if act & UP != 0 {
        r.top = r.top.saturating_sub(1);
        None
    } else if act & DOWN != 0 {
        r.top = (r.top + 1).min(r.body.len().saturating_sub(BODY));
        None
    } else if act & CONFIRM != 0 {
        Some(buttons[r.button.min(n - 1)])
    } else if act & BACK != 0 {
        Some(Button::NotNow)
    } else {
        None
    };
    let Some(chosen) = chosen else { return };
    let Some(r) = s.menu.review.take() else { return };
    match chosen {
        Button::Apply => {
            let n = apply(s, &r.changes);
            menu::set_value(s, PROMPT_KEY, Some("done"));
            println!("settings       recommended settings: {n} applied on the player's yes");
            s.menu.note = Some(larp_core::i18n::format("recommend.applied", &[&n]));
            // The menu stays open on what was changed.
        }
        Button::Never => {
            menu::set_value(s, PROMPT_KEY, Some("never"));
            println!("settings       recommended settings: never ask");
            menu::close(s);
        }
        // Asked again at the next start, while the first start's question stands.
        Button::NotNow | Button::Close => {
            if r.first {
                menu::close(s);
            }
        }
    }
}

fn span(column: u16, text: impl Into<String>, tone: Tone) -> Span {
    Span { column, text: text.into(), tone }
}

/// The review as a panel, in either look of the menu.
pub(super) fn show(s: &State) {
    let Some(r) = s.menu.review.as_ref() else { return };
    let t = larp_core::i18n::text;
    let mut rows = vec![Row { band: Band::Title, spans: vec![span(1, t("recommend.title"), Tone::Heading)] }];
    if r.first {
        rows.push(Row { band: Band::Plain, spans: vec![span(1, t("recommend.ask"), Tone::Text)] });
    }
    rows.push(Row { band: Band::Rule, spans: Vec::new() });
    for i in 0..BODY.min(r.body.len().max(1)) {
        let spans = r.body.get(r.top + i).map_or_else(Vec::new, |(c, text, tone)| vec![span(*c, text.clone(), *tone)]);
        rows.push(Row { band: Band::Plain, spans });
    }
    rows.push(Row { band: Band::Rule, spans: Vec::new() });
    let mut spans = Vec::new();
    let mut column = 2;
    for (i, b) in r.buttons().iter().enumerate() {
        let name = t(match b {
            Button::Apply => "recommend.button.apply",
            Button::NotNow if r.first => "recommend.button.not_now",
            Button::NotNow => "recommend.button.cancel",
            Button::Never => "recommend.button.never",
            Button::Close => "recommend.button.close",
        });
        let text = if i == r.button { format!("[ {name} ]") } else { format!("  {name}  ") };
        let width = larp_core::i18n::display_width(&text) as u16;
        spans.push(span(column, text, if i == r.button { Tone::Heading } else { Tone::Dim }));
        column += width + 2;
    }
    rows.push(Row { band: Band::Selected, spans });
    rows.push(Row { band: Band::Plain, spans: vec![span(1, t("recommend.hints"), Tone::Dim)] });
    overlay::show(Panel { columns: COLUMNS, rows });
}

/// The first start of a new install (no `settings.ini` yet, `super::load`
/// wrote it): the question is asked once the title polls its input, and at
/// each start after until it is answered with Apply or Never ask. Call
/// after [`super::load`].
pub fn offer() {
    let fresh = super::FRESH.swap(false, std::sync::atomic::Ordering::Relaxed);
    let mut guard = super::state();
    let Some(s) = guard.as_mut() else { return };
    match menu::value(s, PROMPT_KEY).as_deref() {
        Some("ask") => {}
        None if fresh => menu::set_value(s, PROMPT_KEY, Some("ask")),
        _ => return,
    }
    s.menu.prompt_due = true;
}

#[cfg(test)]
mod tests {
    use super::*;
    use larp_game::settings::Page;
    use larp_gpu::hwinfo::Display;

    fn pc(gpu: &str, vendor: Vendor, vram_mb: u64) -> Hardware {
        Hardware {
            gpu: gpu.to_owned(),
            vendor,
            vram_mb,
            ram_gb: 32,
            threads: 16,
            os: Os::Windows11,
            display: Some(Display { width: 2560, height: 1440, refresh_hz: 144, hdr: false }),
        }
    }

    fn value<'a>(p: &'a Proposal, key: &str) -> Option<&'a str> {
        p.lines.iter().find(|l| l.key == key).map(|l| l.value)
    }

    fn nothing_set(_: Place, key: &str) -> String {
        if key == "console" { "series-x".to_owned() } else { String::new() }
    }

    #[test]
    fn cards_are_told_by_their_names() {
        let f = |name: &str, v| family(&pc(name, v, 8192));
        assert_eq!(f("NVIDIA GeForce RTX 2070 SUPER", Vendor::Nvidia), Family::Rtx20);
        assert_eq!(f("NVIDIA GeForce RTX 3060 Ti", Vendor::Nvidia), Family::Rtx30);
        assert_eq!(f("NVIDIA GeForce RTX 4060 Laptop GPU", Vendor::Nvidia), Family::Rtx40);
        assert_eq!(f("NVIDIA GeForce RTX 5070 Ti", Vendor::Nvidia), Family::Rtx50);
        assert_eq!(f("NVIDIA RTX 2000 Ada Generation", Vendor::Nvidia), Family::Rtx40);
        assert_eq!(f("NVIDIA RTX A2000", Vendor::Nvidia), Family::Rtx30);
        assert_eq!(f("NVIDIA GeForce GTX 1660 SUPER", Vendor::Nvidia), Family::NvidiaOld);
        assert_eq!(f("AMD Radeon RX 6700 XT", Vendor::Amd), Family::Rdna2);
        assert_eq!(f("AMD Radeon RX 7800 XT", Vendor::Amd), Family::Rdna3);
        assert_eq!(f("AMD Radeon RX 9070 XT", Vendor::Amd), Family::Rdna4);
        assert_eq!(f("AMD Radeon RX 5700 XT", Vendor::Amd), Family::AmdOther);
        assert_eq!(f("AMD Radeon RX 580 Series", Vendor::Amd), Family::AmdOther);
        assert_eq!(f("AMD Radeon(TM) Graphics", Vendor::Amd), Family::AmdOther);
        assert_eq!(f("Intel(R) Arc(TM) B580 Graphics", Vendor::Intel), Family::ArcB);
        assert_eq!(f("Intel(R) Arc(TM) A770 Graphics", Vendor::Intel), Family::ArcA);
        assert_eq!(f("Intel(R) UHD Graphics 770", Vendor::Intel), Family::IntelOther);
    }

    /// The memory a driver reports for a card of each nominal size.
    #[test]
    fn memory_tiers_take_what_drivers_report() {
        assert_eq!(tier(4096), Tier::Small);
        assert_eq!(tier(5980), Tier::Gb6);
        assert_eq!(tier(8031), Tier::Gb8);
        assert_eq!(tier(8192), Tier::Gb8);
        assert_eq!(tier(10053), Tier::Gb12);
        assert_eq!(tier(11264), Tier::Gb12);
        assert_eq!(tier(12282), Tier::Gb12);
        assert_eq!(tier(16200), Tier::Gb16);
        assert_eq!(tier(24576), Tier::Gb16);
    }

    /// The table's 8 GB row (docs/recommended-settings.md): Series S, DLSS or
    /// FSR balanced, textures one level down, the stream budget the layer's
    /// own, and frame generation left alone.
    #[test]
    fn an_8_gb_card_gets_the_tables_row() {
        for (name, vendor) in [("NVIDIA GeForce RTX 3070", Vendor::Nvidia), ("NVIDIA GeForce RTX 4060", Vendor::Nvidia), ("NVIDIA GeForce RTX 5060 Ti", Vendor::Nvidia), ("AMD Radeon RX 9060 XT", Vendor::Amd)] {
            let p = propose(&pc(name, vendor, 8192), None);
            assert_eq!(p.tier, Tier::Gb8, "{name}");
            assert_eq!(value(&p, "console"), Some("series-s"), "{name}");
            assert_eq!(value(&p, "upscaler_mode"), Some("balanced"), "{name}");
            assert_eq!(value(&p, "texture_detail"), Some("1 level down"), "{name}");
            assert_eq!(value(&p, "stream_budget"), Some("default"), "{name}");
            assert_eq!(value(&p, "frame_generation"), None, "{name}");
        }
    }

    #[test]
    fn a_6_gb_card_gets_series_s_and_the_coarsest_textures() {
        let p = propose(&pc("NVIDIA GeForce RTX 2060", Vendor::Nvidia, 6144), None);
        assert_eq!(value(&p, "console"), Some("series-s"));
        assert_eq!(value(&p, "texture_detail"), Some("2 levels down"));
        // The layer's default mode is performance already.
        assert_eq!(value(&p, "upscaler_mode"), None);
        assert_eq!(value(&p, "frame_generation"), None);
    }

    #[test]
    fn a_12_gb_card_gets_series_s_quality_and_1440p_on_a_1440p_display() {
        let p = propose(&pc("NVIDIA GeForce RTX 4070", Vendor::Nvidia, 12282), None);
        assert_eq!(value(&p, "console"), Some("series-s"));
        assert_eq!(value(&p, "upscaler_mode"), Some("quality"));
        assert_eq!(value(&p, "resolution"), Some("2560x1440"));
        assert_eq!(value(&p, "frame_generation"), Some("2x"));
        assert_eq!(value(&p, "texture_detail"), None);
        // A 1080p display, an ultrawide one and one not known: the size is left alone.
        for display in [Some(Display { width: 1920, height: 1080, refresh_hz: 60, hdr: false }), Some(Display { width: 3440, height: 1440, refresh_hz: 165, hdr: false }), None] {
            let mut hw = pc("NVIDIA GeForce RTX 4070", Vendor::Nvidia, 12282);
            hw.display = display;
            assert_eq!(value(&propose(&hw, None), "resolution"), None, "{display:?}");
        }
    }

    /// RTX 20 and 30 have no DLSS frame generation of their own: none is
    /// turned on, and the tools that add it are advice, never an action.
    #[test]
    fn rtx_30_gets_no_frame_generation_but_the_advice() {
        let p = propose(&pc("NVIDIA GeForce RTX 3080", Vendor::Nvidia, 10053), None);
        assert_eq!(value(&p, "frame_generation"), None);
        assert!(p.advice.contains(&Advice::ThirdPartyFrameGeneration));
        assert_eq!(value(&p, "console"), Some("series-s"));
        assert_eq!(value(&p, "upscaler_mode"), Some("quality"));
    }

    #[test]
    fn a_16_gb_card_keeps_its_console_and_gets_quality_with_frame_generation() {
        for (name, vendor) in [("NVIDIA GeForce RTX 4070 Ti SUPER", Vendor::Nvidia), ("AMD Radeon RX 7800 XT", Vendor::Amd), ("AMD Radeon RX 9070 XT", Vendor::Amd)] {
            let p = propose(&pc(name, vendor, 16200), None);
            assert_eq!(value(&p, "console"), None, "{name}");
            assert_eq!(value(&p, "upscaler_mode"), Some("quality"), "{name}");
            assert_eq!(value(&p, "frame_generation"), Some("2x"), "{name}");
            assert_eq!(value(&p, "resolution"), Some("2560x1440"), "{name}");
        }
    }

    /// Nothing known to harm is ever proposed: no stream budget or VRAM limit
    /// but the layer's own, and OptiScaler on Radeon only as a warning.
    #[test]
    fn nothing_harmful_is_proposed_for_any_card() {
        let cards = [
            ("NVIDIA GeForce RTX 2060", Vendor::Nvidia, 6144),
            ("NVIDIA GeForce RTX 3070", Vendor::Nvidia, 8192),
            ("NVIDIA GeForce RTX 3080", Vendor::Nvidia, 10053),
            ("NVIDIA GeForce RTX 4070", Vendor::Nvidia, 12282),
            ("NVIDIA GeForce RTX 5080", Vendor::Nvidia, 16200),
            ("AMD Radeon RX 6600", Vendor::Amd, 8176),
            ("AMD Radeon RX 6700 XT", Vendor::Amd, 12272),
            ("AMD Radeon RX 9070 XT", Vendor::Amd, 16300),
            ("Intel(R) Arc(TM) B580 Graphics", Vendor::Intel, 12216),
        ];
        for (name, vendor, vram) in cards {
            let p = propose(&pc(name, vendor, vram), Some(None));
            for l in &p.lines {
                if matches!(l.key, "stream_budget" | "card_budget") {
                    assert_eq!(l.value, "default", "{name}: {}", l.key);
                }
                assert_ne!((l.key, l.value), ("global_illumination_quality", "ultra"), "{name}");
            }
            assert_eq!(p.advice.contains(&Advice::OptiScalerOnAmd), vendor == Vendor::Amd, "{name}");
        }
    }

    /// Every line names an option of the F10 menu and one of its values.
    #[test]
    fn every_line_is_an_option_of_the_menu_with_one_of_its_values() {
        for (name, vendor, vram) in [
            ("NVIDIA GeForce RTX 2060", Vendor::Nvidia, 6144),
            ("NVIDIA GeForce RTX 4060", Vendor::Nvidia, 8192),
            ("NVIDIA GeForce RTX 4070", Vendor::Nvidia, 12282),
            ("NVIDIA GeForce RTX 4090", Vendor::Nvidia, 24576),
            ("AMD Radeon RX 9070 XT", Vendor::Amd, 16300),
        ] {
            for l in propose(&pc(name, vendor, vram), None).lines {
                match l.place {
                    Place::Settings => {
                        let def = SETTINGS.iter().find(|s| s.key == l.key).unwrap_or_else(|| panic!("{}: not an option", l.key));
                        assert!(crate::settings::parse(def, l.value).is_some(), "{} = {}: not a value", l.key, l.value);
                        // A line a player cannot see is a line too many.
                        assert!(matches!(def.page, Page::Picture | Page::Untested));
                    }
                    Place::Menu if l.key == "console" => assert!(matches!(l.value, "series-s" | "series-x")),
                    Place::Menu => {
                        let i = extra::start(l.key).unwrap_or_else(|| panic!("{}: not a start option", l.key));
                        let value = if l.value == "default" { "" } else { l.value };
                        assert!(extra::STARTS[i].values.iter().any(|(v, _)| *v == value), "{} = {}", l.key, l.value);
                    }
                }
                assert!(larp_core::i18n::lookup(l.why).is_some(), "{}: no text for {}", l.key, l.why);
                assert!(!l.evidence.is_empty());
            }
        }
    }

    /// Cards the release builds do not run on get advice and no settings.
    #[test]
    fn unsupported_cards_get_advice_and_no_settings() {
        for (name, vendor, vram, advice) in [
            ("NVIDIA GeForce GTX 1660 SUPER", Vendor::Nvidia, 6144, Advice::NoRayTracing),
            ("AMD Radeon RX 5700 XT", Vendor::Amd, 8176, Advice::NoRayTracing),
            ("Intel(R) Arc(TM) A770 Graphics", Vendor::Intel, 16256, Advice::ArcA),
            ("Intel(R) UHD Graphics 770", Vendor::Intel, 128, Advice::Integrated),
            ("AMD Radeon(TM) Graphics", Vendor::Amd, 512, Advice::Integrated),
            ("", Vendor::Other, 0, Advice::Integrated),
        ] {
            let p = propose(&pc(name, vendor, vram), None);
            assert!(p.lines.is_empty(), "{name}: {:?}", p.lines);
            assert!(p.advice.contains(&advice), "{name}: {:?}", p.advice);
        }
        let mut deck = pc("AMD Custom GPU 0405", Vendor::Amd, 1024);
        deck.os = Os::SteamDeck;
        let p = propose(&deck, None);
        assert!(p.lines.is_empty());
        assert_eq!(p.advice.first(), Some(&Advice::SteamDeck));
    }

    /// The shader heap is advice (it needs Administrator), by the card's
    /// memory, and only while the driver's default or less is set.
    #[test]
    fn the_shader_heap_is_advice_by_the_cards_memory() {
        let eight = pc("NVIDIA GeForce RTX 3070", Vendor::Nvidia, 8192);
        let twelve = pc("NVIDIA GeForce RTX 4070", Vendor::Nvidia, 12282);
        assert!(propose(&eight, Some(None)).advice.contains(&Advice::Heap(1024)));
        assert!(propose(&eight, Some(Some(512))).advice.contains(&Advice::Heap(1024)));
        assert!(propose(&twelve, Some(None)).advice.contains(&Advice::Heap(2048)));
        for read in [None, Some(Some(1024)), Some(Some(2048))] {
            assert!(!propose(&eight, read).advice.iter().any(|a| matches!(a, Advice::Heap(_))), "{read:?}");
        }
        let amd = pc("AMD Radeon RX 6600", Vendor::Amd, 8176);
        assert!(!propose(&amd, Some(None)).advice.iter().any(|a| matches!(a, Advice::Heap(_))));
    }

    #[test]
    fn little_memory_and_few_threads_are_advice() {
        let mut hw = pc("NVIDIA GeForce RTX 4060", Vendor::Nvidia, 8192);
        hw.ram_gb = 16;
        hw.threads = 8;
        let p = propose(&hw, None);
        assert!(p.advice.contains(&Advice::LowMemory) && p.advice.contains(&Advice::FewThreads));
        let p = propose(&pc("NVIDIA GeForce RTX 4060", Vendor::Nvidia, 8192), None);
        assert!(!p.advice.contains(&Advice::LowMemory) && !p.advice.contains(&Advice::FewThreads));
    }

    /// Only what differs is a change, and a guarded line only where its
    /// guard holds: a stream budget above the card's share, 4K on a small
    /// card, ultra global illumination on an RX 9000.
    #[test]
    fn changes_are_what_differs_and_guards_hold() {
        let p = propose(&pc("NVIDIA GeForce RTX 3070", Vendor::Nvidia, 8192), None);
        let keys = |list: &[Change]| list.iter().map(|c| c.line.key).collect::<Vec<_>>();
        assert_eq!(keys(&changes(&p, &nothing_set)), ["console", "upscaler_mode", "texture_detail"]);
        let set = |place: Place, key: &str| match (place, key) {
            (Place::Menu, "console") => "series-s".to_owned(),
            (_, "upscaler_mode") => "Balanced".to_owned(),
            (_, "texture_detail") => "1 level down".to_owned(),
            (_, "stream_budget") => "4000".to_owned(),
            (_, "resolution") => "3840x2160".to_owned(),
            _ => String::new(),
        };
        let list = changes(&p, &set);
        assert_eq!(keys(&list), ["resolution", "stream_budget"]);
        assert_eq!(list[1].from, "4000");
        // A 12 GB card keeps a budget under half its memory, loses one above.
        let p = propose(&pc("NVIDIA GeForce RTX 4070", Vendor::Nvidia, 12282), None);
        let with = |mb: &'static str| move |_: Place, key: &str| if key == "stream_budget" { mb.to_owned() } else { String::new() };
        assert!(!keys(&changes(&p, &with("4000"))).contains(&"stream_budget"));
        assert!(keys(&changes(&p, &with("7000"))).contains(&"stream_budget"));
        // Frame generation the player turned off stays off.
        let off = |_: Place, key: &str| if key == "frame_generation" { "off".to_owned() } else { String::new() };
        assert!(!keys(&changes(&p, &off)).contains(&"frame_generation"));
        assert!(keys(&changes(&p, &nothing_set)).contains(&"frame_generation"));
        let p = propose(&pc("AMD Radeon RX 9070 XT", Vendor::Amd, 16300), None);
        let ultra = |_: Place, key: &str| if key == "global_illumination_quality" { "ultra".to_owned() } else { String::new() };
        assert!(keys(&changes(&p, &ultra)).contains(&"global_illumination_quality"));
        assert!(!keys(&changes(&p, &nothing_set)).contains(&"global_illumination_quality"));
    }

    /// `larp recommend --apply`: the changes reach the two files, the other
    /// lines stay, a second run has nothing left to change, and the first
    /// start does not ask again.
    #[test]
    fn applying_to_the_files_writes_the_changes_and_keeps_the_rest() {
        let dir = std::env::temp_dir().join(format!("larp-recommend-{}", std::process::id()));
        std::fs::create_dir_all(&dir).expect("a scratch folder");
        let settings = dir.join("settings.ini");
        std::fs::write(&settings, "[picture]\nmotion_blur = off\nupscaler_mode = performance ; mine\n").expect("written");
        std::fs::write(dir.join("menu_style.ini"), "style = new\nstream_budget = 4000\n").expect("written");
        let p = propose(&pc("NVIDIA GeForce RTX 3070", Vendor::Nvidia, 8192), None);
        let list = changes(&p, &current_in_files(&settings));
        let n = apply_to_files(&settings, &list).expect("applied");
        let text = std::fs::read_to_string(&settings).unwrap_or_default();
        let menu = std::fs::read_to_string(dir.join("menu_style.ini")).unwrap_or_default();
        let again = changes(&p, &current_in_files(&settings));
        let _ = std::fs::remove_dir_all(&dir);
        assert_eq!(n, 4, "{list:?}");
        assert!(text.contains("motion_blur = off"), "{text}");
        assert!(text.contains("upscaler_mode = balanced ; mine"), "{text}");
        assert!(text.contains("texture_detail = 1 level down"), "{text}");
        assert!(menu.contains("console = series-s") && menu.contains("style = new"), "{menu}");
        assert!(!menu.contains("stream_budget"), "{menu}");
        assert!(menu.contains("recommend_prompt = done"), "{menu}");
        assert!(again.is_empty(), "{again:?}");
    }

    fn state_in(dir: &Path) -> State {
        State {
            path: dir.join("settings.ini"),
            file: file::File::parse(""),
            opts: SETTINGS
                .iter()
                .map(|def| crate::settings::Opt { def, wanted: None, running: None, queued: None, title: None, env: None })
                .collect(),
            menu: menu::Menu::default(),
            manager: None,
            live: false,
            applied: false,
        }
    }

    #[test]
    fn a_16_gb_card_on_4k_keeps_explicit_4k_resolution() {
        let mut hw = pc("NVIDIA GeForce RTX 5080", Vendor::Nvidia, 15977);
        hw.display = Some(Display {
            width: 3840,
            height: 2160,
            refresh_hz: 160,
            hdr: false,
        });
        let p = propose(&hw, Some(Some(2048)));
        let fresh = changes(&p, &nothing_set);
        assert!(
            fresh.iter().any(|c| c.line.key == "resolution" && c.line.value == "2560x1440")
        );
        let kept = changes(&p, &|place, key| match (place, key) {
            (Place::Settings, "resolution") => "3840x2160".to_owned(),
            _ => nothing_set(place, key),
        });
        assert!(
            kept.iter().all(|c| c.line.key != "resolution"),
            "{kept:?}"
        );

        let mut hw12 = pc("NVIDIA GeForce RTX 4070", Vendor::Nvidia, 12282);
        hw12.display = hw.display;
        let p12 = propose(&hw12, Some(Some(2048)));
        let down = changes(&p12, &|place, key| match (place, key) {
            (Place::Settings, "resolution") => "3840x2160".to_owned(),
            _ => nothing_set(place, key),
        });
        assert!(
            down.iter().any(|c| c.line.key == "resolution" && c.line.value == "2560x1440")
        );
    }
    /// The question changes nothing by itself: the cursor starts on "Not
    /// now", Enter there and Escape leave every setting as it was, and only
    /// Apply writes. "Never ask" is remembered.
    #[test]
    fn nothing_changes_without_the_players_yes() {
        let dir = std::env::temp_dir().join(format!("larp-recommend-ask-{}", std::process::id()));
        std::fs::create_dir_all(&dir).expect("a scratch folder");
        // (An RTX 30: no line of its reaches the layer's own state at once.)
        let hw = pc("NVIDIA GeForce RTX 3080", Vendor::Nvidia, 10053);
        let p = propose(&hw, None);
        let mode = |s: &State| s.opts.iter().find(|o| o.def.key == "upscaler_mode").and_then(|o| o.wanted);
        let mut s = state_in(&dir);
        let r = review(&s, &hw, &p, true);
        assert_eq!(r.buttons(), [Button::Apply, Button::NotNow, Button::Never]);
        assert_eq!(r.buttons()[r.button], Button::NotNow);
        // Enter on the button the cursor starts on, then Escape: nothing set.
        for press in [CONFIRM, BACK] {
            s.menu.review = Some(review(&s, &hw, &p, true));
            act_on(&mut s, press);
            assert!(s.menu.review.is_none());
            assert_eq!(mode(&s), None);
            assert_eq!(menu::value(&s, PROMPT_KEY), None);
            assert!(!dir.join("settings.ini").exists());
        }
        // Right twice: Never ask.
        s.menu.review = Some(review(&s, &hw, &p, true));
        act_on(&mut s, RIGHT);
        act_on(&mut s, CONFIRM);
        assert_eq!(menu::value(&s, PROMPT_KEY).as_deref(), Some("never"));
        assert_eq!(mode(&s), None);
        // Left to Apply, Enter: applied, and written.
        s.menu.review = Some(review(&s, &hw, &p, false));
        act_on(&mut s, LEFT);
        act_on(&mut s, CONFIRM);
        let quality = SETTINGS.iter().find(|d| d.key == "upscaler_mode").and_then(|d| d.choices.iter().position(|c| c.text == "quality"));
        assert_eq!(mode(&s), quality);
        assert_eq!(menu::value(&s, PROMPT_KEY).as_deref(), Some("done"));
        let text = std::fs::read_to_string(dir.join("settings.ini")).unwrap_or_default();
        // Applied: nothing is left to change, and the review only closes.
        let after = review(&s, &hw, &p, false);
        let _ = std::fs::remove_dir_all(&dir);
        assert!(text.contains("upscaler_mode = quality"), "{text}");
        assert!(after.changes.iter().all(|c| c.line.key == "console"), "{:?}", after.changes);
    }
}
