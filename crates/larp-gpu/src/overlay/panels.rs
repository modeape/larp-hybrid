//! How the performance panels look, from the settings menu (live) or the
//! start (`LARP_PANEL_*`, set by `larp run` from the menu's file): the corner
//! the small and medium panels sit in, how dark the shade behind the panels
//! is, and which of their parts show.

use std::sync::atomic::{AtomicU8, AtomicU32, Ordering};

/// A part of the panels that can be hidden.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Part {
    /// The frame time and the 1 % low after the rate (small).
    SmallDetail = 0,
}

/// Each part's start variable and key in the menu's file.
pub const PARTS: [(Part, &str); 1] = [(Part::SmallDetail, "panel_small_detail")];

const UNREAD: u32 = u32::MAX;
/// The hidden parts, a bit each ([`UNREAD`] until the start was read).
static HIDDEN: AtomicU32 = AtomicU32::new(UNREAD);
/// Corners 0–3 use bit 0 for right and bit 1 for bottom; 4 sits below the status bars.
static CORNER: AtomicU8 = AtomicU8::new(u8::MAX);
const BELOW_STATUS_BARS: u8 = 4;
/// The shade's strength in percent (`u8::MAX` unread).
static OPACITY: AtomicU8 = AtomicU8::new(u8::MAX);
/// The background's colour, an index into [`COLOURS`] (`u8::MAX` unread).
static COLOUR: AtomicU8 = AtomicU8::new(u8::MAX);

/// The background's colours by their keys in the menu's file, black first (the default); each at
/// its corners (top left, top right, bottom left, bottom right): a little lighter at the top right.
pub const COLOURS: [(&str, [[f32; 3]; 4]); 10] = [
    ("black", [[0.0, 0.0, 0.0], [22.0, 22.0, 26.0], [0.0, 0.0, 0.0], [8.0, 8.0, 10.0]]),
    ("plum", [[90.0, 46.0, 99.0], [146.0, 77.0, 138.0], [69.0, 36.0, 86.0], [91.0, 37.0, 101.0]]),
    ("graphite", [[38.0, 40.0, 44.0], [62.0, 65.0, 70.0], [30.0, 32.0, 35.0], [44.0, 46.0, 50.0]]),
    ("navy", [[14.0, 24.0, 58.0], [32.0, 52.0, 104.0], [10.0, 18.0, 44.0], [18.0, 30.0, 70.0]]),
    ("petrol", [[8.0, 50.0, 60.0], [18.0, 88.0, 100.0], [6.0, 38.0, 46.0], [10.0, 58.0, 68.0]]),
    ("forest", [[16.0, 52.0, 30.0], [34.0, 90.0, 52.0], [12.0, 40.0, 22.0], [20.0, 58.0, 34.0]]),
    ("wine", [[76.0, 14.0, 30.0], [124.0, 30.0, 52.0], [58.0, 10.0, 22.0], [86.0, 18.0, 34.0]]),
    ("violet", [[52.0, 26.0, 96.0], [90.0, 52.0, 150.0], [40.0, 18.0, 76.0], [60.0, 30.0, 106.0]]),
    ("brown", [[64.0, 40.0, 22.0], [104.0, 70.0, 42.0], [50.0, 30.0, 16.0], [72.0, 46.0, 26.0]]),
    ("midnight", [[10.0, 12.0, 30.0], [26.0, 30.0, 64.0], [6.0, 8.0, 22.0], [14.0, 16.0, 38.0]]),
];

/// The background's colour at its corners.
pub fn background() -> [[f32; 3]; 4] {
    let mut i = COLOUR.load(Ordering::Relaxed);
    if i == u8::MAX {
        let wanted = var("panel_color").unwrap_or_default();
        i = COLOURS.iter().position(|c| c.0 == wanted.trim()).unwrap_or(0) as u8;
        COLOUR.store(i, Ordering::Relaxed);
    }
    COLOURS[usize::from(i).min(COLOURS.len() - 1)].1
}


fn var(key: &str) -> Option<String> {
    std::env::var(format!("LARP_{}", key.to_ascii_uppercase())).ok().filter(|v| !v.trim().is_empty())
}

fn corner_of(value: &str) -> u8 {
    match value.trim() {
        "top-right" | "right" => 1,
        "bottom-left" => 2,
        "bottom-right" => 3,
        "below-status-bars" => BELOW_STATUS_BARS,
        _ => 0,
    }
}

fn opacity_of(value: &str) -> u8 {
    value.trim().parse::<u32>().map_or(50, |p| p.min(100) as u8)
}

fn off(value: &str) -> bool {
    matches!(value.trim(), "0" | "off" | "false")
}

fn hidden() -> u32 {
    let h = HIDDEN.load(Ordering::Acquire);
    if h != UNREAD {
        return h;
    }
    let read = PARTS.iter().fold(0, |acc, (part, key)| match var(key) {
        Some(v) if off(&v) => acc | 1 << *part as u32,
        _ => acc,
    });
    let _ = HIDDEN.compare_exchange(UNREAD, read, Ordering::AcqRel, Ordering::Acquire);
    HIDDEN.load(Ordering::Acquire)
}

/// Whether `part` shows.
pub fn shows(part: Part) -> bool {
    hidden() & 1 << part as u32 == 0
}

/// The placement selected in the menu, read from the environment on first use.
fn position() -> u8 {
    let mut c = CORNER.load(Ordering::Relaxed);
    if c == u8::MAX {
        c = corner_of(&var("panel_corner").unwrap_or_default());
        CORNER.store(c, Ordering::Relaxed);
    }
    c
}

/// Whether the panel is anchored to the right and bottom sides of the output.
pub fn sides() -> (bool, bool) {
    sides_of(position())
}

fn sides_of(position: u8) -> (bool, bool) {
    (position & 1 != 0, position & 2 != 0)
}

/// The shade's strength behind the panels, 0 to 1.
pub fn opacity() -> f32 {
    let mut p = OPACITY.load(Ordering::Relaxed);
    if p == u8::MAX {
        p = var("panel_opacity").map_or(50, |v| opacity_of(&v));
        OPACITY.store(p, Ordering::Relaxed);
    }
    f32::from(p) / 100.0
}

/// The panels' size and their letters' size, in percent (`u8::MAX` unread).
static SCALE: AtomicU8 = AtomicU8::new(u8::MAX);

fn percent(at: &AtomicU8, key: &str) -> f32 {
    let mut p = at.load(Ordering::Relaxed);
    if p == u8::MAX {
        p = var(key).and_then(|v| v.trim().parse::<u32>().ok()).map_or(100, |v| v.clamp(50, 200) as u8);
        at.store(p, Ordering::Relaxed);
    }
    f32::from(p) / 100.0
}

/// How much larger (or smaller) the panels are drawn than their own size.
pub fn scale() -> f32 {
    percent(&SCALE, "panel_scale")
}

/// Sets an option of the panels by its key in the menu's file, at once.
/// False if the key is not one of theirs.
pub fn set(key: &str, value: &str) -> bool {
    match key {
        "panel_corner" => CORNER.store(corner_of(value), Ordering::Relaxed),
        "panel_opacity" => OPACITY.store(opacity_of(value), Ordering::Relaxed),
        "panel_scale" => SCALE.store(value.trim().parse::<u32>().map_or(100, |v| v.clamp(50, 200)) as u8, Ordering::Relaxed),
        "panel_color" => COLOUR.store(COLOURS.iter().position(|c| c.0 == value.trim()).unwrap_or(0) as u8, Ordering::Relaxed),
        _ => {
            let Some(&(part, _)) = PARTS.iter().find(|(_, k)| *k == key) else { return false };
            let bit = 1 << part as u32;
            let now = hidden();
            let _ = HIDDEN.compare_exchange(now, if off(value) { now | bit } else { now & !bit }, Ordering::AcqRel, Ordering::Acquire);
        }
    }
    true
}

/// Places a panel at its saved screen position, limited to the available space.
pub(crate) fn place(panel: (u32, u32), output: (u32, u32), margin: u32) -> (u32, u32) {
    place_at(position(), panel, output, margin)
}

fn place_at(position: u8, (w, h): (u32, u32), (width, height): (u32, u32), margin: u32) -> (u32, u32) {
    let (room_x, room_y) = (width.saturating_sub(w), height.saturating_sub(h));
    if position == BELOW_STATUS_BARS {
        // Match the default HUD's left inset and leave a gap below the status bars.
        let x = width.div_ceil(60);
        let y = (u64::from(height) * 7).div_ceil(48) as u32;
        return (x.min(room_x), y.min(room_y));
    }
    let (right, bottom) = sides_of(position);
    let x = if right { room_x.saturating_sub(margin) } else { margin.min(room_x) };
    let y = if bottom { room_y.saturating_sub(margin) } else { margin.min(room_y) };
    (x, y)
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn below_status_bars_scales_and_stays_on_screen() {
        let position = corner_of("below-status-bars");
        assert_eq!(place_at(position, (350, 48), (2560, 1440), 22), (43, 210));
        assert_eq!(place_at(position, (260, 36), (1920, 1080), 16), (32, 158));
        assert_eq!(place_at(position, (399, 195), (400, 200), 3), (1, 5));
        assert_eq!(place_at(position, (400, 200), (320, 180), 3), (0, 0));
    }

    #[test]
    fn corner_presets_keep_their_margins() {
        assert_eq!(place_at(corner_of("top-left"), (350, 48), (2560, 1440), 22), (22, 22));
        assert_eq!(place_at(corner_of("top-right"), (350, 48), (2560, 1440), 22), (2188, 22));
        assert_eq!(place_at(corner_of("bottom-left"), (350, 48), (2560, 1440), 22), (22, 1370));
        assert_eq!(place_at(corner_of("bottom-right"), (350, 48), (2560, 1440), 22), (2188, 1370));
    }
}
