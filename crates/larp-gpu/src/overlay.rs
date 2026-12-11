//! Panels of text the layer draws over the frame it presents: the settings
//! menu (`larp_hle::settings`) in the middle, the performance panel
//! ([`perf`]) in the top left corner, and the pipelines' progress
//! (`crate::pipeline`) in the middle of the top, each shown and hidden on
//! its own.
//! Drawn on the host side, at the output size, after the title's frame is
//! copied into the swap chain's buffer.
//!
//! A panel is opaque. It is drawn into pixels on the processor once per
//! change of its content, into an upload buffer of its own, and each
//! present while it shows copies that buffer into the back buffer
//! (`CopyTextureRegion`), on either path a picture reaches the swap chain
//! by (`Host::present`, and frame generation's own presents). With none
//! shown, the present reads one flag and nothing else is done; nothing runs
//! on the recording threads.

mod font;
pub mod perf;
mod painted;
pub mod panels;

use std::sync::Mutex;
use std::sync::atomic::{AtomicBool, AtomicU64, Ordering};

/// The colour of a span of text.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum Tone {
    Heading,
    Text,
    Dim,
    /// A value as it stands.
    Value,
    /// A value fixed elsewhere (by the environment).
    Fixed,
    /// "Takes effect at once".
    Now,
    /// "Takes effect at the next start".
    Later,
    /// A colour of its own (the performance panel's memory pools).
    Rgb([u8; 3]),
}

/// What a row is, which sets its height and its background.
#[derive(Debug, Clone, PartialEq, Eq)]
pub enum Band {
    Plain,
    /// The panel's title row.
    Title,
    /// The row the cursor is on.
    Selected,
    /// A thin row with a line across.
    Rule,
    /// A bar graph across the row, oldest bar first, the newest against
    /// the right margin: each bar's height (255 the row's) and colour.
    /// Its spans are not drawn.
    Bars(Vec<(u8, Tone)>),
    /// A row of two lines' height whose first span is drawn at twice the
    /// size (each of its characters takes two columns); the other spans
    /// stand on its baseline.
    Head,
    /// A thin bar across the row, `thick` pixels high before scaling, a
    /// pixel below the row's top: a dim track, the parts laid on it from
    /// the left (each's length in 65,535ths of the track, and its colour),
    /// and a light mark across the row's height at `mark` (the same
    /// scale). The row is three pixels higher than the bar. Its spans are
    /// not drawn.
    Meter { parts: Vec<(u16, [u8; 3])>, mark: Option<u16>, thick: u8 },
}

/// Text at a column of the panel's grid.
#[derive(Debug, Clone, PartialEq)]
pub struct Span {
    pub column: u16,
    pub text: String,
    pub tone: Tone,
}

#[derive(Debug, Clone, PartialEq)]
pub struct Row {
    pub band: Band,
    pub spans: Vec<Span>,
}

/// A panel: rows of spans on a grid `columns` characters wide (what is
/// past the edge is cut).
#[derive(Debug, Clone, PartialEq)]
pub struct Panel {
    pub columns: u16,
    pub rows: Vec<Row>,
}

/// The columns kept clear between a row's left text and a value held
/// against its right edge, by [`Panel::fit`].
const FIT_GAP: u16 = 2;

impl Panel {
    /// Widens the panel to what its rows need, at least `least` columns, and
    /// moves every span held against the right edge (its last column the
    /// edge's) out with it. A row needs a span that ends past the edge, and
    /// a value at the edge [`FIT_GAP`] columns clear of the text before it.
    /// The panels lay their values against a width their English labels fit
    /// in; translated labels run longer ("não nomeada por nenhum pool" is 27
    /// columns of a 30-column panel), and a fixed width drew them under their
    /// values. A head row's first span takes two columns a character.
    pub fn fit(mut self, least: u16) -> Self {
        let edge = self.columns;
        let width = |row: &Row, i: usize| {
            let big = if row.band == Band::Head && i == 0 { 2 } else { 1 };
            larp_core::i18n::display_width(&row.spans[i].text) as u16 * big
        };
        let mut wanted = edge.max(least);
        for row in &self.rows {
            if matches!(row.band, Band::Bars(_) | Band::Meter { .. } | Band::Rule) {
                continue;
            }
            let mut spans: Vec<(u16, u16)> =
                (0..row.spans.len()).map(|i| (row.spans[i].column, row.spans[i].column + width(row, i))).collect();
            spans.sort_unstable();
            let mut reach = 0u16;
            for (start, end) in spans {
                if end == edge && start > 0 && reach > 0 {
                    // Moved out by what it lacks, it ends that far past the edge.
                    wanted = wanted.max(edge + (reach + FIT_GAP).saturating_sub(start));
                } else {
                    wanted = wanted.max(end);
                }
                reach = reach.max(end);
            }
        }
        let moved = wanted - edge;
        if moved > 0 {
            for row in &mut self.rows {
                for i in 0..row.spans.len() {
                    if row.spans[i].column + width(row, i) == edge && row.spans[i].column > 0 {
                        row.spans[i].column += moved;
                    }
                }
            }
        }
        self.columns = wanted;
        self
    }
}

/// A place a panel is drawn at, each with a panel of its own: the middle
/// of the output (the menu's, [`show`]), its top left corner
/// ([`show_in_corner`]) and the middle of its top ([`show_at_top`]).
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
enum Place {
    Middle = 0,
    Corner = 1,
    Top = 2,
}

const PLACES: [Place; 3] = [Place::Middle, Place::Corner, Place::Top];

/// A place's panel: whether it shows, and the panel with its number (one
/// more at each show, over all places).
struct Slot {
    shown: AtomicBool,
    panel: Mutex<Option<(u64, Content)>>,
}

/// Paints a picture for an output `width` x `height`: its size and its
/// pixels (RGBA in display values, rows top to bottom; the alpha is how
/// solid each pixel is over the frame), or none if it does not fit.
pub type Painter = std::sync::Arc<dyn Fn(u32, u32) -> Option<(u32, u32, Vec<[u8; 4]>)> + Send + Sync>;

/// What a place shows: a panel of text, or a picture painted by its owner.
#[derive(Clone)]
enum Content {
    Panel(Panel),
    Painted(Painter),
}

static SLOTS: [Slot; 3] = [const { Slot { shown: AtomicBool::new(false), panel: Mutex::new(None) } }; 3];
/// Whether any panel shows: the one thing the present reads while none does.
static SHOWN: AtomicBool = AtomicBool::new(false);
/// Held while a place's flag and [`SHOWN`] change together, so that one
/// place hiding does not clear [`SHOWN`] while the other is being shown.
static CHANGING: Mutex<()> = Mutex::new(());
static NUMBER: AtomicU64 = AtomicU64::new(0);

fn put(place: Place, panel: Panel) {
    put_content(place, Content::Panel(panel));
}

fn put_content(place: Place, panel: Content) {
    let slot = &SLOTS[place as usize];
    let number = NUMBER.fetch_add(1, Ordering::Relaxed) + 1;
    *slot.panel.lock().unwrap_or_else(|e| e.into_inner()) = Some((number, panel));
    let _changing = CHANGING.lock().unwrap_or_else(|e| e.into_inner());
    slot.shown.store(true, Ordering::Release);
    SHOWN.store(true, Ordering::Release);
}

fn take_away(place: Place) {
    let _changing = CHANGING.lock().unwrap_or_else(|e| e.into_inner());
    SLOTS[place as usize].shown.store(false, Ordering::Release);
    SHOWN.store(SLOTS.iter().any(|s| s.shown.load(Ordering::Acquire)), Ordering::Release);
}

/// Shows `panel` in the middle from the next present on, in place of the
/// one shown there.
pub fn show(panel: Panel) {
    put(Place::Middle, panel);
}

/// Shows in the middle, from the next present on, the picture `painter`
/// paints for the output (called again on each show and output change).
pub fn show_painted(painter: Painter) {
    put_content(Place::Middle, Content::Painted(painter));
}

/// Shows no panel in the middle from the next present on.
pub fn hide() {
    take_away(Place::Middle);
}

/// Shows in the corner, from the next present on, the picture `painter` paints.
pub(crate) fn show_painted_in_corner(painter: Painter) {
    put_content(Place::Corner, Content::Painted(painter));
}

/// Shows `panel` in the top left corner from the next present on, in place
/// of the one shown there.
pub(crate) fn show_in_corner(panel: Panel) {
    put(Place::Corner, panel);
}

/// Shows no panel in the corner from the next present on.
pub(crate) fn hide_corner() {
    take_away(Place::Corner);
}

/// Shows `panel` in the middle of the top from the next present on, in
/// place of the one shown there.
pub(crate) fn show_at_top(panel: Panel) {
    put(Place::Top, panel);
}

/// Shows no panel at the top from the next present on.
pub(crate) fn hide_top() {
    take_away(Place::Top);
}

/// Whether a panel is to be drawn.
pub(crate) fn shown() -> bool {
    SHOWN.load(Ordering::Acquire)
}

/// A cell of the grid before scaling: the smoothed glyph (10 x 18) and a
/// pixel of space on either side and below it.
const CELL_W: u32 = 12;
const GLYPH_H: u32 = 18;
/// Rows' heights before scaling, and the panel's margin.
const ROW_H: u32 = 26;
const TITLE_H: u32 = 34;
const RULE_H: u32 = 12;
const MARGIN: u32 = 20;

/// How a panel is drawn: the scale of its pixels, and its spacing before
/// scaling.
#[derive(Debug, Clone, Copy, PartialEq)]
struct Look {
    /// Pixels of the picture for one before scaling; need not be whole.
    scale: f32,
    /// Around the rows, and between the panel's sides and its text.
    margin: u32,
    /// A plain row's height.
    row: u32,
    /// A line around the panel.
    border: bool,
}

impl Look {
    /// The settings menu's, at a whole scale.
    fn menu(scale: u32) -> Look {
        Look { scale: scale as f32, margin: MARGIN, row: ROW_H, border: true }
    }

    /// The corner panel's: closer set, with no line around it.
    fn corner(scale: f32) -> Look {
        Look { scale, margin: 12, row: 22, border: false }
    }

    /// A length before scaling, in the picture's pixels.
    fn px(&self, v: u32) -> u32 {
        (v as f32 * self.scale).round() as u32
    }
}

const BACKGROUND: [u8; 3] = [16, 18, 24];
const BORDER: [u8; 3] = [58, 74, 102];
const TITLE_BAND: [u8; 3] = [26, 32, 46];
const SELECTED_BAND: [u8; 3] = [36, 54, 86];
const RULE: [u8; 3] = [46, 54, 70];
const MARK: [u8; 3] = [238, 241, 246];

fn tone(tone: Tone) -> [u8; 3] {
    match tone {
        Tone::Heading => [238, 241, 246],
        Tone::Text => [214, 220, 230],
        Tone::Dim => [128, 138, 152],
        Tone::Value => [146, 210, 255],
        Tone::Fixed => [228, 182, 100],
        Tone::Now => [132, 204, 148],
        Tone::Later => [212, 170, 112],
        Tone::Rgb(colour) => colour,
    }
}

fn row_height(band: &Band, look: &Look) -> u32 {
    match band {
        Band::Title => TITLE_H,
        Band::Rule => RULE_H,
        Band::Bars(_) | Band::Head => 2 * look.row,
        Band::Meter { thick, .. } => u32::from(*thick) + 3,
        Band::Plain | Band::Selected => look.row,
    }
}

/// Where the first row starts before scaling: a title row against the
/// border, any other a margin below it.
fn top(panel: &Panel, look: &Look) -> u32 {
    if panel.rows.first().is_some_and(|r| r.band == Band::Title) { 1 } else { look.margin }
}

/// The panel's size in pixels before scaling.
fn size(panel: &Panel, look: &Look) -> (u32, u32) {
    let width = 2 * look.margin + u32::from(panel.columns) * CELL_W;
    let height = top(panel, look) + look.margin + panel.rows.iter().map(|r| row_height(&r.band, look)).sum::<u32>();
    (width, height)
}

/// The largest whole scale at which the menu's panel fits the output, from
/// one for each 1080 rows of it; 0 if it does not fit at 1.
fn scale(panel: &Panel, width: u32, height: u32) -> u32 {
    let (w, h) = size(panel, &Look::menu(1));
    let mut s = (height / 1080).max(1);
    while s > 0 && (w * s > width || h * s > height) {
        s -= 1;
    }
    s
}

/// A panel drawn: `width` x `height` pixels, RGB, rows top to bottom.
pub(crate) struct Picture {
    pub(crate) width: u32,
    pub(crate) height: u32,
    pub(crate) pixels: Vec<[u8; 3]>,
    /// A painted picture's own pixels with their alpha: blended over the
    /// frame where the pass for it can be made (`blend`).
    pub(crate) rgba: Option<Vec<[u8; 4]>>,
}

/// Draws `panel` as `look` has it. An edge is its place before scaling
/// times the look's scale, rounded to a pixel. A glyph's pixels are laid
/// over the picture by how much of each of the picture's they cover, so
/// text keeps its shape at a scale that is not whole; at a whole scale
/// every pixel is covered wholly or not at all.
fn raster(panel: &Panel, look: Look) -> Picture {
    let (w, h) = size(panel, &look);
    let px = |v: u32| look.px(v);
    let (width, height) = (px(w).max(1), px(h).max(1));
    let one = px(1).max(1);
    let mut pixels = vec![BACKGROUND; (width * height) as usize];
    let mut fill = |x0: u32, y0: u32, x1: u32, y1: u32, colour: [u8; 3]| {
        let (x0, x1) = (x0.min(width), x1.min(width));
        for y in y0..y1.min(height) {
            let row = (y * width) as usize;
            if x0 < x1 {
                pixels[row + x0 as usize..row + x1 as usize].fill(colour);
            }
        }
    };
    if look.border {
        fill(0, 0, width, one, BORDER);
        fill(0, height - one, width, height, BORDER);
        fill(0, 0, one, height, BORDER);
        fill(width - one, 0, width, height, BORDER);
    }
    let mut y = top(panel, &look);
    // Text, drawn once the bands are down: column, top before scaling, the
    // glyphs' size (1, or 2 for a head row's first span), text, colour.
    let mut texts: Vec<(u32, u32, u32, &str, [u8; 3])> = Vec::new();
    for row in &panel.rows {
        let rh = row_height(&row.band, &look);
        let (y0, y1) = (px(y), px(y + rh));
        match &row.band {
            Band::Title => fill(one, y0, width - one, y1, TITLE_BAND),
            Band::Selected => fill(px(look.margin / 2), y0, width - px(look.margin / 2), y1, SELECTED_BAND),
            Band::Rule => {
                let line = px(y + rh / 2);
                fill(px(look.margin), line, width - px(look.margin), line + one, RULE);
            }
            Band::Bars(bars) => {
                // A baseline, and the bars standing on it in slots of three
                // (two of bar, one of gap) before scaling.
                let (left, right) = (look.margin, w - look.margin);
                let base = y + rh - 1;
                fill(px(left), px(base), px(right), y1, RULE);
                let shown = bars.len().min(((right - left) / 3) as usize);
                let mut x = right - shown as u32 * 3;
                for &(tall, tone_of) in &bars[bars.len() - shown..] {
                    let bar = (u32::from(tall) * (rh - 2) / 255).max(u32::from(tall > 0));
                    fill(px(x), px(base - bar), px(x + 2), px(base), tone(tone_of));
                    x += 3;
                }
                y += rh;
                continue;
            }
            Band::Meter { parts, mark, thick } => {
                let (left, right) = (px(look.margin), px(w - look.margin));
                let (top, bottom) = (px(y + 1), px(y + 1 + u32::from(*thick)));
                let bottom = bottom.max(top + 1);
                fill(left, top, right, bottom, RULE);
                let along = |at: u64| left + (at * u64::from(right - left) / u64::from(u16::MAX)) as u32;
                let mut at = 0u64;
                for &(len, colour) in parts {
                    let next = (at + u64::from(len)).min(u64::from(u16::MAX));
                    fill(along(at), top, along(next), bottom, colour);
                    at = next;
                }
                if let Some(mark) = mark {
                    let x = along(u64::from(*mark)).min(right - one);
                    fill(x, y0, x + one, y1, MARK);
                }
                y += rh;
                continue;
            }
            Band::Plain | Band::Head => {}
        }
        // Glyphs sit in the middle of their row. In a head row the first
        // span's are twice the size and the others stand on its baseline (a
        // glyph's is 14 of its 18 rows down).
        let head = row.band == Band::Head;
        let first = y + rh.saturating_sub(GLYPH_H * if head { 2 } else { 1 }) / 2;
        for (n, span) in row.spans.iter().enumerate() {
            let (big, at) = match (head, n) {
                (true, 0) => (2, first),
                (true, _) => (1, first + 14),
                (false, _) => (1, first),
            };
            texts.push((u32::from(span.column), at, big, span.text.as_str(), tone(span.tone)));
        }
        y += rh;
    }
    let is_zh_tw = larp_core::i18n::language() == "zh-TW";
    for (column, top, big, text, colour) in texts {
        let mut col = column;
        for c in text.chars() {
            let cw = larp_core::i18n::char_width(c) as u32 * big;
            if col + cw > u32::from(panel.columns) {
                break;
            }
            if c == ' ' {
                col += cw;
                continue;
            }
            if c.is_ascii() {
                let glyph = font::glyph(c);
                let left = look.margin + col * CELL_W + big;
                // The picture's pixels for one of the glyph's.
                let k = look.scale * big as f32;
                let (x0, y0) = (px(left), px(top));
                let x1 = px(left + glyph[0].len() as u32 * big).min(width);
                let y1 = px(top + GLYPH_H * big).min(height);
                for y in y0..y1 {
                    let (v0, v1) = ((y - y0) as f32 / k, (y + 1 - y0) as f32 / k);
                    for x in x0..x1 {
                        let (u0, u1) = ((x - x0) as f32 / k, (x + 1 - x0) as f32 / k);
                        let mut cover = 0.0f32;
                        for gy in (v0 as usize)..glyph.len().min(v1.ceil() as usize) {
                            let tall = v1.min(gy as f32 + 1.0) - v0.max(gy as f32);
                            for gx in (u0 as usize)..glyph[gy].len().min(u1.ceil() as usize) {
                                if glyph[gy][gx] {
                                    cover += tall * (u1.min(gx as f32 + 1.0) - u0.max(gx as f32));
                                }
                            }
                        }
                        let cover = (cover / ((u1 - u0) * (v1 - v0))).clamp(0.0, 1.0);
                        if cover > 0.0 {
                            let at = (y * width + x) as usize;
                            let under = pixels[at];
                            pixels[at] = std::array::from_fn(|n| {
                                (f32::from(under[n]) + (f32::from(colour[n]) - f32::from(under[n])) * cover).round() as u8
                            });
                        }
                    }
                }
            } else {
                let left = look.margin + col * CELL_W;
                let (x0, y0) = (px(left), px(top));
                let cell_w_px = px(cw * CELL_W).max(1);
                let cell_h_px = px(GLYPH_H * big).max(1);
                if let Some(mask) = font::rasterize_unicode(c, cell_w_px, cell_h_px, is_zh_tw) {
                    let x1 = (x0 + cell_w_px).min(width);
                    let y1 = (y0 + cell_h_px).min(height);
                    for y in y0..y1 {
                        let my = (y - y0) as usize;
                        for x in x0..x1 {
                            let mx = (x - x0) as usize;
                            let alpha = mask[my * cell_w_px as usize + mx];
                            if alpha > 0 {
                                let cover = f32::from(alpha) / 255.0;
                                let at = (y * width + x) as usize;
                                let under = pixels[at];
                                pixels[at] = std::array::from_fn(|n| {
                                    (f32::from(under[n]) + (f32::from(colour[n]) - f32::from(under[n])) * cover).round()
                                        as u8
                                });
                            }
                        }
                    }
                }
            }
            col += cw;
        }
    }
    Picture {
        width,
        height,
        pixels,
        rgba: None,
    }
}

/// How a back buffer's texel is laid out.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub(crate) enum Texel {
    Rgba8,
    Bgra8,
    Rgb10a2,
    /// Four half floats; the colours are made linear.
    Rgba16f,
}

impl Texel {
    pub(crate) fn bytes(self) -> usize {
        if self == Texel::Rgba16f { 8 } else { 4 }
    }
}

/// An f32 in [0, 1] as an IEEE half (normal values and zero only).
fn half(v: f32) -> u16 {
    if v <= 0.0 {
        return 0;
    }
    let bits = v.to_bits();
    let exp = ((bits >> 23) & 0xFF) as i32 - 127 + 15;
    if exp <= 0 {
        return 0;
    }
    ((exp as u16) << 10) | ((bits >> 13) & 0x3FF) as u16
}

/// Writes `picture` into `to`, rows `pitch` bytes apart, as `texel`s.
/// The colours are display values: stored as they are in the eight- and
/// ten-bit formats (which the title's frame fills with display values),
/// made linear for the float one.
///
/// # Safety
/// `to` must be writable for `pitch * picture.height` bytes, and `pitch`
/// at least `picture.width * texel.bytes()`.
pub(crate) unsafe fn encode(picture: &Picture, texel: Texel, to: *mut u8, pitch: usize) {
    let linear = |v: u8| {
        let c = f32::from(v) / 255.0;
        if c <= 0.04045 {
            c / 12.92
        } else {
            ((c + 0.055) / 1.055).powf(2.4)
        }
    };
    for y in 0..picture.height as usize {
        let row = &picture.pixels[y * picture.width as usize..(y + 1) * picture.width as usize];
        // SAFETY: inside the caller's rows.
        let out = unsafe { to.add(y * pitch) };
        for (x, &[r, g, b]) in row.iter().enumerate() {
            // SAFETY: as above; `x` is below the width.
            unsafe {
                match texel {
                    Texel::Rgba8 => out
                        .add(4 * x)
                        .cast::<[u8; 4]>()
                        .write_unaligned([r, g, b, 255]),
                    Texel::Bgra8 => out
                        .add(4 * x)
                        .cast::<[u8; 4]>()
                        .write_unaligned([b, g, r, 255]),
                    Texel::Rgb10a2 => {
                        let ten = |v: u8| u32::from(v) * 1023 / 255;
                        let v = ten(r) | ten(g) << 10 | ten(b) << 20 | 3 << 30;
                        out.add(4 * x).cast::<u32>().write_unaligned(v);
                    }
                    Texel::Rgba16f => {
                        let v = [half(linear(r)), half(linear(g)), half(linear(b)), half(1.0)];
                        out.add(8 * x).cast::<[u16; 4]>().write_unaligned(v);
                    }
                }
            }
        }
    }
}

/// The panel to draw at `place`: its number, its picture and the look it
/// was drawn with (`look_of` gives it, or none if the panel does not fit),
/// unless it is the one numbered `drawn`. Drawn outside the place's lock,
/// which [`show`] takes.
fn picture(
    place: Place,
    drawn: u64,
    output: (u32, u32),
    squeeze_by: (f32, f32),
    need_rgb: bool,
    draw: impl FnOnce(&Panel) -> Option<(Picture, u32)>,
) -> Option<(u64, Picture, u32)> {
    let (number, panel) = {
        let panel = SLOTS[place as usize].panel.lock().unwrap_or_else(|e| e.into_inner());
        let (number, panel) = panel.as_ref()?;
        if *number == drawn {
            return None;
        }
        (*number, panel.clone())
    };
    match panel {
        Content::Panel(panel) => {
            let (picture, inset) = draw(&panel)?;
            Some((number, picture, inset))
        }
        Content::Painted(paint) => {
            let (width, height, pixels) = paint(output.0, output.1)?;
            if width == 0 || height == 0 || pixels.len() != (width * height) as usize {
                return None;
            }
            // Skip allocating/copying RGB when the blend pass consumes RGBA directly.
            let rgb = if need_rgb {
                pixels.iter().map(|&[r, g, b, _]| [r, g, b]).collect()
            } else {
                Vec::new()
            };
            let picture = Picture { width, height, pixels: rgb, rgba: Some(pixels) };
            Some((number, squeeze(picture, squeeze_by.0, squeeze_by.1), 0))
        }
    }
}

/// `picture` made `fx` as wide and `fy` as high, each pixel the mean of what it covers:
/// the window stretches the swap chain's buffer to another shape (a monitor wider than
/// 16:9), and the title's picture is drawn narrower to make up for it
/// (`planes::aspect_viewport`); so is a panel, or the window would stretch it.
fn squeeze(picture: Picture, fx: f32, fy: f32) -> Picture {
    let (w, h) = (picture.width as usize, picture.height as usize);
    let nw = ((w as f32 * fx).round() as usize).clamp(1, w.max(1));
    let nh = ((h as f32 * fy).round() as usize).clamp(1, h.max(1));
    if nw == w && nh == h {
        return picture;
    }
    /// Flat packed area-filter taps along one axis: `ranges[i] = (start, end)`
    /// into `taps`, avoiding `to` separate `Vec` heap allocations per squeeze.
    fn weights(from: usize, to: usize) -> (Vec<(u32, u32)>, Vec<(u32, f32)>) {
        let step = from as f32 / to as f32;
        let inv_step = 1.0 / step;
        let mut ranges = Vec::with_capacity(to);
        let mut taps = Vec::with_capacity(to * 3);
        for i in 0..to {
            let start = taps.len() as u32;
            let (a, b) = (i as f32 * step, (i + 1) as f32 * step);
            let j0 = a.floor() as usize;
            let j1 = (b.ceil() as usize).min(from);
            for j in j0..j1 {
                let wt = ((j + 1) as f32).min(b) - (j as f32).max(a);
                if wt > 0.0 {
                    taps.push((j as u32, wt * inv_step));
                }
            }
            ranges.push((start, taps.len() as u32));
        }
        (ranges, taps)
    }
    /// Resamples `N`-channel pixels from `w x h` to `nw x nh`, skipping any
    /// identity axis and using row-major sequential accumulation for cache locality.
    fn resample<const N: usize>(from: &[[u8; N]], (w, h): (usize, usize), (nw, nh): (usize, usize)) -> Vec<[u8; N]> {
        if nw == w {
            // Vertical-only resize: row-major sequential accumulation directly from `from`.
            let (yr, yt) = weights(h, nh);
            let mut pixels = vec![[0u8; N]; nw * nh];
            let mut row_acc = vec![[0f32; N]; nw];
            for (y, &(s, e)) in yr.iter().enumerate() {
                row_acc.fill([0f32; N]);
                for &(j, wt) in &yt[s as usize..e as usize] {
                    let src_row = &from[j as usize * nw..(j as usize + 1) * nw];
                    for (acc, p) in row_acc.iter_mut().zip(src_row.iter()) {
                        for n in 0..N {
                            acc[n] += f32::from(p[n]) * wt;
                        }
                    }
                }
                let dst_row = &mut pixels[y * nw..(y + 1) * nw];
                for (dst, acc) in dst_row.iter_mut().zip(row_acc.iter()) {
                    *dst = acc.map(|v| v.round().clamp(0.0, 255.0) as u8);
                }
            }
            return pixels;
        }
        let (xr, xt) = weights(w, nw);
        if nh == h {
            // Horizontal-only resize: write directly to output u8 pixels.
            let mut pixels = vec![[0u8; N]; nw * nh];
            for y in 0..h {
                let src_row = &from[y * w..(y + 1) * w];
                let dst_row = &mut pixels[y * nw..(y + 1) * nw];
                for (dst, &(s, e)) in dst_row.iter_mut().zip(xr.iter()) {
                    let mut sum = [0f32; N];
                    for &(j, wt) in &xt[s as usize..e as usize] {
                        let p = src_row[j as usize];
                        for n in 0..N {
                            sum[n] += f32::from(p[n]) * wt;
                        }
                    }
                    *dst = sum.map(|v| v.round().clamp(0.0, 255.0) as u8);
                }
            }
            return pixels;
        }
        // Both axes resize: horizontal into `across`, then row-major sequential vertical pass.
        let (yr, yt) = weights(h, nh);
        let mut across = vec![[0f32; N]; nw * h];
        for y in 0..h {
            let src_row = &from[y * w..(y + 1) * w];
            let mid_row = &mut across[y * nw..(y + 1) * nw];
            for (mid, &(s, e)) in mid_row.iter_mut().zip(xr.iter()) {
                let mut sum = [0f32; N];
                for &(j, wt) in &xt[s as usize..e as usize] {
                    let p = src_row[j as usize];
                    for n in 0..N {
                        sum[n] += f32::from(p[n]) * wt;
                    }
                }
                *mid = sum;
            }
        }
        let mut pixels = vec![[0u8; N]; nw * nh];
        let mut row_acc = vec![[0f32; N]; nw];
        for (y, &(s, e)) in yr.iter().enumerate() {
            row_acc.fill([0f32; N]);
            for &(j, wt) in &yt[s as usize..e as usize] {
                let mid_row = &across[j as usize * nw..(j as usize + 1) * nw];
                for (acc, p) in row_acc.iter_mut().zip(mid_row.iter()) {
                    for n in 0..N {
                        acc[n] += p[n] * wt;
                    }
                }
            }
            let dst_row = &mut pixels[y * nw..(y + 1) * nw];
            for (dst, acc) in dst_row.iter_mut().zip(row_acc.iter()) {
                *dst = acc.map(|v| v.round().clamp(0.0, 255.0) as u8);
            }
        }
        pixels
    }
    let has_rgb = !picture.pixels.is_empty();
    let rgba = picture.rgba.as_deref().map(|p| resample(p, (w, h), (nw, nh)));
    let pixels = match &rgba {
        Some(rgba) if has_rgb => rgba.iter().map(|&[r, g, b, _]| [r, g, b]).collect(),
        Some(_) => Vec::new(),
        None => resample(&picture.pixels, (w, h), (nw, nh)),
    };
    Picture { width: nw as u32, height: nh as u32, pixels, rgba }
}

/// How much narrower (or lower) a panel is drawn on an output `width` x `height`, so that
/// the window's stretch gives it back its shape, in 4096ths: `(4096, 4096)` when the
/// window has the buffer's shape.
fn squeeze_of(width: u32, height: u32) -> (u32, u32) {
    match crate::planes::aspect_viewport([width, height]) {
        Some(vp) if width > 0 && height > 0 => (
            ((vp.Width / width as f32) * 4096.0).round().clamp(256.0, 4096.0) as u32,
            ((vp.Height / height as f32) * 4096.0).round().clamp(256.0, 4096.0) as u32,
        ),
        _ => (4096, 4096),
    }
}

pub(crate) use copy::record;

/// A painted picture blended over the back buffer by each pixel's alpha:
/// one triangle whose pixel shader reads the picture from an upload
/// buffer (after Darner's see-through pass, host/overlay.rs).
mod blend {
    use std::sync::{Mutex, OnceLock};

    use windows::Win32::Foundation::RECT;
    use windows::Win32::Graphics::Direct3D12::*;
    use windows::Win32::Graphics::Dxgi::Common::*;
    use windows::core::s;

    use crate::host::{Host, transition};

    const SOURCE: &str = r#"
#define RS "RootConstants(num32BitConstants=8, b0), SRV(t0)"
cbuffer Set : register(b0) { uint left; uint top; uint pitch; uint linear_light; uint wide; uint high; uint pq; float paper_white; };
ByteAddressBuffer picture : register(t0);
static const float PQ_M1 = 0.1593017578125, PQ_M2 = 78.84375;
static const float PQ_C1 = 0.8359375, PQ_C2 = 18.8515625, PQ_C3 = 18.6875;
static const float3x3 BT709_TO_BT2020 = {
    0.6274039, 0.3292830, 0.0433131,
    0.0690973, 0.9195404, 0.0113623,
    0.0163914, 0.0880133, 0.8955953,
};
[RootSignature(RS)]
float4 corner(uint i : SV_VertexID) : SV_Position {
    return float4(float(i & 1) * 4.0 - 1.0, float(i >> 1) * 4.0 - 1.0, 0.0, 1.0);
}
[RootSignature(RS)]
float4 shade(float4 at : SV_Position) : SV_Target {
    // Kept inside the picture: helper lanes past its edge must not read
    // outside the buffer (a root view has no bounds check).
    uint2 p = uint2(clamp(int2(at.xy) - int2(left, top), int2(0, 0), int2(wide, high) - 1));
    uint word = picture.Load(p.y * pitch + p.x * 4);
    float4 c = float4(word & 255, (word >> 8) & 255, (word >> 16) & 255, word >> 24) / 255.0;
    if (linear_light != 0) {
        float3 lo = c.rgb / 12.92;
        float3 hi = pow((c.rgb + 0.055) / 1.055, 2.4);
        c.rgb = lerp(hi, lo, step(c.rgb, 0.04045));
    }
    if (pq != 0) {
        c.rgb = mul(BT709_TO_BT2020, pow(c.rgb, 2.2)) * (paper_white / 10000.0);
        float3 q = pow(saturate(c.rgb), PQ_M1);
        c.rgb = pow((PQ_C1 + PQ_C2 * q) / (1 + PQ_C3 * q), PQ_M2);
    }
    return c;
}
"#;

    struct Pass {
        root: ID3D12RootSignature,
        vs: Vec<u8>,
        ps: Vec<u8>,
        made: Mutex<Vec<(i32, Option<ID3D12PipelineState>)>>,
    }
    // SAFETY: D3D12 objects are free-threaded.
    unsafe impl Send for Pass {}
    // SAFETY: as above.
    unsafe impl Sync for Pass {}

    fn pass(host: &Host) -> Option<&'static Pass> {
        static PASS: OnceLock<Option<Pass>> = OnceLock::new();
        PASS.get_or_init(|| {
            let made = || -> windows::core::Result<Pass> {
                let vs = crate::host::compile(SOURCE, s!("corner"), s!("vs_5_1"))?;
                let ps = crate::host::compile(SOURCE, s!("shade"), s!("ps_5_1"))?;
                // SAFETY: the root signature is inside the pixel shader.
                let root: ID3D12RootSignature = unsafe { host.device.CreateRootSignature(0, &ps[..])? };
                Ok(Pass { root, vs, ps, made: Mutex::default() })
            };
            made().inspect_err(|e| tracing::warn!(error = %e, "overlay: no blend pass, the menu is drawn solid")).ok()
        })
        .as_ref()
    }

    fn pipeline(host: &Host, pass: &Pass, format: DXGI_FORMAT) -> Option<ID3D12PipelineState> {
        let mut made = pass.made.lock().unwrap_or_else(|e| e.into_inner());
        if let Some((_, p)) = made.iter().find(|m| m.0 == format.0) {
            return p.clone();
        }
        let code = |bytes: &[u8]| D3D12_SHADER_BYTECODE { pShaderBytecode: bytes.as_ptr().cast(), BytecodeLength: bytes.len() };
        let mut blend = D3D12_BLEND_DESC::default();
        blend.RenderTarget[0] = D3D12_RENDER_TARGET_BLEND_DESC {
            BlendEnable: true.into(),
            SrcBlend: D3D12_BLEND_SRC_ALPHA,
            DestBlend: D3D12_BLEND_INV_SRC_ALPHA,
            BlendOp: D3D12_BLEND_OP_ADD,
            SrcBlendAlpha: D3D12_BLEND_ZERO,
            DestBlendAlpha: D3D12_BLEND_ONE,
            BlendOpAlpha: D3D12_BLEND_OP_ADD,
            RenderTargetWriteMask: 0x7,
            ..Default::default()
        };
        let mut formats = [DXGI_FORMAT(0); 8];
        formats[0] = format;
        // SAFETY: the description points at live data and never releases its pointer.
        let p = unsafe {
            let desc = D3D12_GRAPHICS_PIPELINE_STATE_DESC {
                pRootSignature: std::mem::transmute_copy(&pass.root),
                VS: code(&pass.vs[..]),
                PS: code(&pass.ps[..]),
                BlendState: blend,
                SampleMask: u32::MAX,
                RasterizerState: D3D12_RASTERIZER_DESC {
                    FillMode: D3D12_FILL_MODE_SOLID,
                    CullMode: D3D12_CULL_MODE_NONE,
                    DepthClipEnable: true.into(),
                    ..Default::default()
                },
                PrimitiveTopologyType: D3D12_PRIMITIVE_TOPOLOGY_TYPE_TRIANGLE,
                NumRenderTargets: 1,
                RTVFormats: formats,
                SampleDesc: DXGI_SAMPLE_DESC { Count: 1, Quality: 0 },
                ..Default::default()
            };
            host.device.CreateGraphicsPipelineState::<ID3D12PipelineState>(&desc)
        }
        .inspect_err(|e| tracing::warn!(error = %e, format = format.0, "overlay: no blend pipeline for this format"))
        .ok();
        made.push((format.0, p.clone()));
        p
    }

    fn takes(format: DXGI_FORMAT) -> bool {
        [DXGI_FORMAT_R8G8B8A8_UNORM, DXGI_FORMAT_B8G8R8A8_UNORM, DXGI_FORMAT_R10G10B10A2_UNORM, DXGI_FORMAT_R16G16B16A16_FLOAT]
            .contains(&format)
    }

    /// Whether a picture can be blended over a back buffer of `format`.
    pub(super) fn ready(host: &Host, format: DXGI_FORMAT) -> bool {
        takes(format) && pass(host).is_some_and(|p| pipeline(host, p, format).is_some())
    }

    /// Records `picture` (RGBA rows `pitch` bytes apart, `size` pixels)
    /// blended over `back` (a copy destination, left so) at `at`.
    #[allow(clippy::too_many_arguments)]
    pub(super) fn draw(
        host: &Host,
        list: &ID3D12GraphicsCommandList,
        back: &ID3D12Resource,
        format: DXGI_FORMAT,
        (width, height): (u32, u32),
        picture: &ID3D12Resource,
        pitch: u32,
        at: (u32, u32),
        size: (u32, u32),
    ) -> bool {
        if !takes(format) || at.0 >= width || at.1 >= height {
            return false;
        }
        let Some(pass) = pass(host) else { return false };
        let Some(pipeline) = pipeline(host, pass, format) else { return false };
        let rtv = host.rtv(0, Some(back), None);
        let linear = u32::from(format == DXGI_FORMAT_R16G16B16A16_FLOAT);
        let pq = u32::from(format == DXGI_FORMAT_R10G10B10A2_UNORM && crate::hdr::hdr_active());
        let words = [at.0, at.1, pitch, linear, size.0.max(1), size.1.max(1), pq, crate::hdr::paper_white().to_bits()];
        let rect = RECT {
            left: at.0 as i32,
            top: at.1 as i32,
            right: (at.0 + size.0).min(width) as i32,
            bottom: (at.1 + size.1).min(height) as i32,
        };
        // SAFETY: an open list; live resources; the pass lives as long as the process.
        unsafe {
            list.ResourceBarrier(&[transition(back, D3D12_RESOURCE_STATE_COPY_DEST, D3D12_RESOURCE_STATE_RENDER_TARGET)]);
            list.SetGraphicsRootSignature(&pass.root);
            list.SetPipelineState(&pipeline);
            list.SetGraphicsRoot32BitConstants(0, words.len() as u32, words.as_ptr().cast(), 0);
            list.SetGraphicsRootShaderResourceView(1, picture.GetGPUVirtualAddress());
            list.OMSetRenderTargets(1, Some(&rtv), false, None);
            list.RSSetViewports(&[D3D12_VIEWPORT {
                TopLeftX: 0.0,
                TopLeftY: 0.0,
                Width: width as f32,
                Height: height as f32,
                MinDepth: 0.0,
                MaxDepth: 1.0,
            }]);
            list.RSSetScissorRects(&[rect]);
            list.IASetPrimitiveTopology(windows::Win32::Graphics::Direct3D::D3D_PRIMITIVE_TOPOLOGY(4));
            list.DrawInstanced(3, 1, 0, 0);
            list.ResourceBarrier(&[transition(back, D3D12_RESOURCE_STATE_RENDER_TARGET, D3D12_RESOURCE_STATE_COPY_DEST)]);
        }
        true
    }
}

/// The copy of the drawn panel into the back buffer (D3D12).
mod copy {
    use std::sync::{Arc, Mutex};

    use windows::Win32::Graphics::Direct3D12::*;
    use windows::Win32::Graphics::Dxgi::Common::*;

    use super::{Look, PLACES, Panel, Place, SLOTS, Texel, encode, picture, raster, scale, size, squeeze, squeeze_of};

    /// A reusable upload buffer with its persistent CPU mapping.
    /// Safe to overwrite only when `Arc::strong_count == 1` (no in-flight
    /// command list on either the main queue or the frame-gen queue holds it).
    struct UploadSlot {
        resource: ID3D12Resource,
        data: *mut u8,
        capacity: u64,
    }
    // SAFETY: D3D12 resources and persistent upload mappings are free-threaded;
    // writes happen exclusively under `DRAWN` lock when `strong_count == 1`.
    unsafe impl Send for UploadSlot {}
    unsafe impl Sync for UploadSlot {}

    /// Token returned to callers (`host.rs`, `dlssfg.rs`) so their retire
    /// queues keep the upload buffer alive until the GPU finishes reading it.
    #[allow(dead_code)]
    pub(crate) struct Held(Arc<UploadSlot>);

    /// A place's drawn panel: an upload buffer laid out as a texture of the
    /// back buffer's format, for one output, and the number of the panel in
    /// it. Idle buffers are recycled once all command lists referencing them
    /// have retired (`Arc::strong_count == 1`), avoiding per-refresh kernel
    /// resource creation on the Present thread.
    struct Drawn {
        output: (u32, u32, i32, (u32, u32)),
        buffer: Option<(Arc<UploadSlot>, D3D12_PLACED_SUBRESOURCE_FOOTPRINT)>,
        pool: Vec<Arc<UploadSlot>>,
        number: u64,
        /// How far the picture stands in from the output's edges (the
        /// corner's panel).
        inset: u32,
        /// The buffer holds RGBA blended over the frame, not a texture copied.
        blend: bool,
    }

    /// Pops an idle pooled slot (`Arc::strong_count == 1`) whose capacity fits
    /// `[need, max(2 * need, 64 KiB)]`, evicting idle entries outside that
    /// range so a resize cannot wedge a full pool, while leaving in-flight
    /// entries (`strong_count > 1`) intact until their GPU retirement
    /// completes. Returns `None` when a fresh upload buffer must be allocated.
    pub(super) fn pop_reusable_slot<T>(
        pool: &mut Vec<Arc<T>>,
        need: u64,
        capacity_of: impl Fn(&T) -> u64,
    ) -> Option<Arc<T>> {
        let max_fit = need.saturating_mul(2).max(64 * 1024);
        let mut picked: Option<Arc<T>> = None;
        let mut i = 0;
        while i < pool.len() {
            if Arc::strong_count(&pool[i]) == 1 {
                let cap = capacity_of(&pool[i]);
                if cap > max_fit || cap < need {
                    pool.swap_remove(i);
                    continue;
                }
                if picked.is_none() {
                    picked = Some(pool.swap_remove(i));
                    continue;
                }
            }
            i += 1;
        }
        picked
    }

    impl Drawn {
        /// Acquires an upload slot of at least `need` bytes, reusing an idle
        /// pooled slot when available instead of calling `CreateCommittedResource`.
        fn take_slot(&mut self, host: &crate::host::Host, need: u64) -> Option<Arc<UploadSlot>> {
            if let Some((old, _)) = self.buffer.take() {
                self.pool.push(old);
            }
            let reused = pop_reusable_slot(&mut self.pool, need, |s| s.capacity);
            if self.pool.len() > 4 {
                self.pool.truncate(4);
            }
            if let Some(slot) = reused {
                return Some(slot);
            }
            let (resource, data) = host.upload_buffer(crate::hostmem::Pool::Upload, need)?;
            Some(Arc::new(UploadSlot { resource, data, capacity: need }))
        }
    }

    /// Between the corner's panel and the output's edges, before scaling.
    const CORNER_INSET: u32 = 16;

    /// The scale the corner's panel is drawn at: the monitor's scale for
    /// text (its DPI over 96) times how much the picture is stretched into
    /// the window, so that the panel is as large on the screen as the
    /// system's setting asks of text. At 96 DPI it is 3/4: the font's lines
    /// are 18 pixels, a little above the system's own text. In eighths, so
    /// that the panel's edges fall the same from one drawing to the next.
    fn corner_scale(back_height: u32) -> f32 {
        const AT_96_DPI: f32 = 0.75;
        let (dpi, client_height) = crate::host::shown_dpi().unwrap_or((96, back_height));
        let stretch = if client_height > 0 { back_height as f32 / client_height as f32 } else { 1.0 };
        ((dpi as f32 / 96.0 * AT_96_DPI * stretch * 8.0).round() / 8.0).clamp(0.5, 4.0)
    }

    static DRAWN: [Mutex<Option<Drawn>>; 3] = [const { Mutex::new(None) }; 3];

    fn texel(format: DXGI_FORMAT) -> Option<Texel> {
        Some(match format {
            DXGI_FORMAT_R8G8B8A8_UNORM => Texel::Rgba8,
            DXGI_FORMAT_B8G8R8A8_UNORM => Texel::Bgra8,
            DXGI_FORMAT_R10G10B10A2_UNORM => Texel::Rgb10a2,
            DXGI_FORMAT_R16G16B16A16_FLOAT => Texel::Rgba16f,
            _ => return None,
        })
    }

    /// Records into `list` the copies of the panels shown into `back` (in
    /// the copy-destination state, `width` x `height` of `format`), drawing
    /// a panel first if it changed. Returns the buffers copied from, which
    /// the caller keeps until the list has run; `None` if nothing was
    /// recorded.
    pub(crate) fn record(
        host: &crate::host::Host,
        list: &ID3D12GraphicsCommandList,
        back: &ID3D12Resource,
        format: DXGI_FORMAT,
        width: u32,
        height: u32,
    ) -> Option<Vec<Held>> {
        let texel = texel(format)?;
        let buffers: Vec<Held> = PLACES
            .iter()
            .filter(|&&place| SLOTS[place as usize].shown.load(std::sync::atomic::Ordering::Acquire))
            .filter_map(|&place| record_one(host, list, back, format, texel, width, height, place))
            .collect();
        (!buffers.is_empty()).then_some(buffers)
    }

    /// [`record`] for the panel at `place`.
    #[allow(clippy::too_many_arguments)]
    fn record_one(
        host: &crate::host::Host,
        list: &ID3D12GraphicsCommandList,
        back: &ID3D12Resource,
        format: DXGI_FORMAT,
        texel: Texel,
        width: u32,
        height: u32,
        place: Place,
    ) -> Option<Held> {
        let mut drawn = DRAWN[place as usize].lock().unwrap_or_else(|e| e.into_inner());
        let sq = squeeze_of(width, height);
        let output = (width, height, format.0, sq);
        if drawn.as_ref().is_some_and(|d| d.output != output) {
            *drawn = None;
        }
        let d = drawn.get_or_insert_with(|| Drawn {
            output,
            buffer: None,
            pool: Vec::new(),
            number: 0,
            inset: 0,
            blend: false,
        });
        let (fx, fy) = (sq.0 as f32 / 4096.0, sq.1 as f32 / 4096.0);
        let can_blend = super::blend::ready(host, format);
        let draw = |panel: &Panel| {
            let (picture, inset) = match place {
                Place::Middle => {
                    let s = scale(panel, width, height);
                    (s > 0).then_some(())?;
                    (raster(panel, Look::menu(s)), 0)
                }
                Place::Corner | Place::Top => {
                    let look = Look::corner(corner_scale(height));
                    let (w, h) = size(panel, &look);
                    (look.px(w + 2 * CORNER_INSET) <= width && look.px(h + 2 * CORNER_INSET) <= height).then_some(())?;
                    (raster(panel, look), look.px(CORNER_INSET))
                }
            };
            Some((squeeze(picture, fx, fy), inset))
        };
        if let Some((number, picture, inset)) = picture(place, d.number, (width, height), (fx, fy), !can_blend, draw) {
            if let Some(rgba) = picture.rgba.as_ref().filter(|_| can_blend) {
                let pitch = u64::from(picture.width) * 4;
                let need = pitch * u64::from(picture.height);
                let slot = d.take_slot(host, need)?;
                // SAFETY: `slot` is exclusively owned (`strong_count == 1`) with `capacity >= need`.
                unsafe { std::ptr::copy_nonoverlapping(rgba.as_ptr().cast::<u8>(), slot.data, rgba.len() * 4) };
                let footprint = D3D12_PLACED_SUBRESOURCE_FOOTPRINT {
                    Offset: 0,
                    Footprint: D3D12_SUBRESOURCE_FOOTPRINT {
                        Format: DXGI_FORMAT_R8G8B8A8_UNORM,
                        Width: picture.width,
                        Height: picture.height,
                        Depth: 1,
                        RowPitch: pitch as u32,
                    },
                };
                d.buffer = Some((slot, footprint));
                d.number = number;
                d.inset = 0;
                d.blend = true;
                return blended(host, list, back, format, width, height, d, place);
            }
            d.blend = false;
            let pitch = (picture.width as u64 * texel.bytes() as u64)
                .next_multiple_of(u64::from(D3D12_TEXTURE_DATA_PITCH_ALIGNMENT));
            let need = pitch * u64::from(picture.height);
            let slot = d.take_slot(host, need)?;
            let footprint = D3D12_PLACED_SUBRESOURCE_FOOTPRINT {
                Offset: 0,
                Footprint: D3D12_SUBRESOURCE_FOOTPRINT {
                    Format: format,
                    Width: picture.width,
                    Height: picture.height,
                    Depth: 1,
                    RowPitch: pitch as u32,
                },
            };
            // SAFETY: `slot` is exclusively owned (`strong_count == 1`) with `capacity >= need`.
            unsafe { encode(&picture, texel, slot.data, pitch as usize) };
            d.buffer = Some((slot, footprint));
            d.number = number;
            d.inset = inset;
        }
        if d.blend {
            return blended(host, list, back, format, width, height, d, place);
        }
        let (slot, footprint) = d.buffer.as_ref()?;
        let buffer = &slot.resource;
        let f = footprint.Footprint;
        let inset = d.inset;
        if f.Width + inset > width || f.Height + inset > height {
            return None;
        }
        let (x, y) = match place {
            Place::Middle => ((width - f.Width) / 2, (height - f.Height) / 2),
            Place::Corner => super::panels::place((f.Width, f.Height), (width, height), inset),
            Place::Top => ((width - f.Width) / 2, inset),
        };
        let from = D3D12_TEXTURE_COPY_LOCATION {
            // SAFETY: a borrowed pointer the location never releases.
            pResource: unsafe { std::mem::transmute_copy(buffer) },
            Type: D3D12_TEXTURE_COPY_TYPE_PLACED_FOOTPRINT,
            Anonymous: D3D12_TEXTURE_COPY_LOCATION_0 { PlacedFootprint: *footprint },
        };
        let to = D3D12_TEXTURE_COPY_LOCATION {
            // SAFETY: as above.
            pResource: unsafe { std::mem::transmute_copy(back) },
            Type: D3D12_TEXTURE_COPY_TYPE_SUBRESOURCE_INDEX,
            Anonymous: D3D12_TEXTURE_COPY_LOCATION_0 { SubresourceIndex: 0 },
        };
        // SAFETY: an open list; the back buffer is a copy destination and
        // holds the footprint at (x, y); the caller keeps the buffer until
        // the list has run.
        unsafe { list.CopyTextureRegion(&to, x, y, 0, &from, None) };
        Some(Held(Arc::clone(slot)))
    }

    /// The painted picture in `d`, blended over the middle of the output.
    fn blended(
        host: &crate::host::Host,
        list: &ID3D12GraphicsCommandList,
        back: &ID3D12Resource,
        format: DXGI_FORMAT,
        width: u32,
        height: u32,
        d: &Drawn,
        place: Place,
    ) -> Option<Held> {
        let (slot, footprint) = d.buffer.as_ref()?;
        let f = footprint.Footprint;
        if f.Width > width || f.Height > height {
            return None;
        }
        let at = match place {
            Place::Corner => super::panels::place((f.Width, f.Height), (width, height), (14 * height).div_ceil(941)),
            _ => ((width - f.Width) / 2, (height - f.Height) / 2),
        };
        super::blend::draw(host, list, back, format, (width, height), &slot.resource, f.RowPitch, at, (f.Width, f.Height))
            .then(|| Held(Arc::clone(slot)))
    }

}

#[cfg(test)]
mod tests {
    use super::{Band, Panel, Row, Span, Tone};

    fn row(spans: &[(u16, &str)]) -> Row {
        Row {
            band: Band::Plain,
            spans: spans.iter().map(|&(column, text)| Span { column, text: text.into(), tone: Tone::Text }).collect(),
        }
    }

    fn columns(row: &Row) -> Vec<u16> {
        row.spans.iter().map(|s| s.column).collect()
    }

    #[test]
    fn a_panel_whose_labels_fit_keeps_its_width() {
        let panel = Panel { columns: 30, rows: vec![row(&[(0, "named by no pool"), (24, "504 MB")])] }.fit(0);
        assert_eq!(panel.columns, 30);
        assert_eq!(columns(&panel.rows[0]), [0, 24]);
    }

    #[test]
    fn a_long_label_widens_the_panel_and_moves_its_value_out() {
        let panel = Panel {
            columns: 30,
            rows: vec![row(&[(0, "não nomeada por nenhum pool"), (24, "504 MB")]), row(&[(0, "RAM"), (24, "6.3 GB")])],
        }
        .fit(0);
        // 27 columns of label, two clear, six of value.
        assert_eq!(panel.columns, 35);
        assert_eq!(columns(&panel.rows[0]), [0, 29]);
        assert_eq!(columns(&panel.rows[1]), [0, 29]);
    }

    #[test]
    fn a_title_past_the_edge_widens_the_panel() {
        let panel = Panel { columns: 40, rows: vec![row(&[(0, "Carregando cache de pipelines"), (27, "46016 / 84251")])] }
            .fit(0);
        assert_eq!(panel.columns, 44);
        assert_eq!(columns(&panel.rows[0]), [0, 31]);
    }

    #[test]
    fn the_width_does_not_fall_under_the_least_asked() {
        let panel = Panel { columns: 30, rows: vec![row(&[(0, "RAM"), (24, "6.3 GB")])] }.fit(33);
        assert_eq!(panel.columns, 33);
        assert_eq!(columns(&panel.rows[0]), [0, 27]);
    }

    #[test]
    fn a_head_rows_large_figure_counts_twice() {
        let head = Row {
            band: Band::Head,
            spans: vec![
                Span { column: 0, text: "144".into(), tone: Tone::Heading },
                Span { column: 7, text: "(288)".into(), tone: Tone::Text },
                Span { column: 13, text: "fps".into(), tone: Tone::Dim },
                Span { column: 23, text: "6.9 ms".into(), tone: Tone::Value },
            ],
        };
        let panel = Panel { columns: 29, rows: vec![head] }.fit(0);
        assert_eq!(panel.columns, 29);
    }

    #[test]
    fn squeeze_fast_paths_match_reference_box_filter() {
        let (w, h) = (37u32, 23u32);
        let rgba: Vec<[u8; 4]> = (0..(w * h) as usize)
            .map(|i| [(i * 13 % 256) as u8, (i * 37 % 256) as u8, (i * 71 % 256) as u8, (i * 19 % 256) as u8])
            .collect();
        for (fx, fy) in [(0.75f32, 1.0f32), (1.0, 0.75), (0.73, 0.81), (1.0, 1.0)] {
            let pic = super::Picture { width: w, height: h, pixels: Vec::new(), rgba: Some(rgba.clone()) };
            let out = super::squeeze(pic, fx, fy);
            assert!(out.pixels.is_empty(), "skipped rgb copy must stay empty");
            let nw = ((w as f32 * fx).round() as usize).clamp(1, w as usize);
            let nh = ((h as f32 * fy).round() as usize).clamp(1, h as usize);
            assert_eq!((out.width as usize, out.height as usize), (nw, nh));
            let out_rgba = out.rgba.as_ref().unwrap();
            assert_eq!(out_rgba.len(), nw * nh);
            // Reference 2D box area mean.
            let sx = w as f32 / nw as f32;
            let sy = h as f32 / nh as f32;
            for y in 0..nh {
                let (ya, yb) = (y as f32 * sy, (y + 1) as f32 * sy);
                for x in 0..nw {
                    let (xa, xb) = (x as f32 * sx, (x + 1) as f32 * sx);
                    let mut acc = [0f32; 4];
                    for iy in (ya.floor() as usize)..(yb.ceil() as usize).min(h as usize) {
                        let wy = ((iy + 1) as f32).min(yb) - (iy as f32).max(ya);
                        for ix in (xa.floor() as usize)..(xb.ceil() as usize).min(w as usize) {
                            let wx = ((ix + 1) as f32).min(xb) - (ix as f32).max(xa);
                            let p = rgba[iy * w as usize + ix];
                            for n in 0..4 {
                                acc[n] += f32::from(p[n]) * wx * wy / (sx * sy);
                            }
                        }
                    }
                    let got = out_rgba[y * nw + x];
                    for n in 0..4 {
                        let exp = acc[n].round().clamp(0.0, 255.0) as u8;
                        assert!(got[n].abs_diff(exp) <= 1, "mismatch at ({x},{y}) ch {n}: got {}, exp {exp}", got[n]);
                    }
                }
            }
        }
    }

    #[test]
    fn upload_pool_distinguishes_cold_allocations_from_steady_state_reuse() {
        use std::collections::VecDeque;
        use std::sync::Arc;

        struct MockSlot {
            capacity: u64,
        }

        let need = 512 * 1024u64;
        let mut current: Option<Arc<MockSlot>> = None;
        let mut pool: Vec<Arc<MockSlot>> = Vec::new();
        // Simulate a 2-frame in-flight GPU queue holding `Held(Arc<_>)` tokens
        // (slot retired after 2 subsequent presents, so 3 cold slots cover
        // 2 in-flight frames + 1 newly prepared frame).
        let mut in_flight: VecDeque<Arc<MockSlot>> = VecDeque::new();
        let mut cold_allocs = 0usize;
        let mut steady_allocs = 0usize;

        for refresh in 0..100usize {
            if let Some(old) = current.take()
                && pool.len() < 4
            {
                pool.push(old);
            }
            let slot = match super::copy::pop_reusable_slot(&mut pool, need, |s| s.capacity) {
                Some(reused) => reused,
                None => {
                    if refresh < 3 {
                        cold_allocs += 1;
                    } else {
                        steady_allocs += 1;
                    }
                    Arc::new(MockSlot { capacity: need })
                }
            };
            in_flight.push_back(slot.clone());
            current = Some(slot);
            if in_flight.len() > 2 {
                in_flight.pop_front();
            }
        }
        assert_eq!(cold_allocs, 3, "cold pool needs 3 slots while 2 previous frames remain in flight");
        assert_eq!(steady_allocs, 0, "steady-state refreshes must incur zero new allocations");
    }

    #[test]
    fn upload_pool_evicts_idle_oversized_and_undersized_slots_across_resizes() {
        use std::sync::Arc;
        struct MockSlot {
            capacity: u64,
        }
        let acquire = |pool: &mut Vec<Arc<MockSlot>>, current: &mut Option<Arc<MockSlot>>, need: u64| -> (Arc<MockSlot>, bool) {
            if let Some(old) = current.take() {
                pool.push(old);
            }
            let reused = super::copy::pop_reusable_slot(pool, need, |s| s.capacity);
            if pool.len() > 4 {
                pool.truncate(4);
            }
            match reused {
                Some(slot) => (slot, false),
                None => (Arc::new(MockSlot { capacity: need }), true),
            }
        };

        // Case 1: pool full of 4 idle oversized slots, then `need` shrinks.
        let large = 1024 * 1024u64;
        let small = 16 * 1024u64;
        let mut pool: Vec<Arc<MockSlot>> = (0..4).map(|_| Arc::new(MockSlot { capacity: large })).collect();
        let mut current: Option<Arc<MockSlot>> = Some(Arc::new(MockSlot { capacity: large }));
        let mut first_allocs = 0usize;
        let mut steady_allocs = 0usize;
        for refresh in 0..20usize {
            let (slot, allocated) = acquire(&mut pool, &mut current, small);
            if refresh == 0 {
                first_allocs += usize::from(allocated);
                assert!(pool.is_empty(), "all idle oversized slots must be evicted on shrink");
            } else {
                steady_allocs += usize::from(allocated);
            }
            current = Some(slot);
        }
        assert_eq!(first_allocs, 1, "shrinking below oversized pool allocates one small slot");
        assert_eq!(steady_allocs, 0, "subsequent refreshes reuse the small slot with zero allocations");

        // Case 2: mix of in-flight (strong_count > 1) and idle oversized slots on shrink.
        let in_flight_a = Arc::new(MockSlot { capacity: large });
        let in_flight_b = Arc::new(MockSlot { capacity: large });
        let mut held = vec![in_flight_a.clone(), in_flight_b.clone()];
        let mut pool = vec![
            in_flight_a,
            Arc::new(MockSlot { capacity: large }),
            in_flight_b,
            Arc::new(MockSlot { capacity: large }),
        ];
        let mut current: Option<Arc<MockSlot>> = None;
        let (slot, allocated) = acquire(&mut pool, &mut current, small);
        assert!(allocated);
        assert_eq!(pool.len(), 2, "in-flight oversized entries must remain until GPU retirement");
        assert!(pool.iter().all(|s| Arc::strong_count(s) > 1));
        current = Some(slot);

        // Once the in-flight oversized entries retire, the next refresh evicts them and reuses `small`.
        held.clear();
        let (reused, allocated) = acquire(&mut pool, &mut current, small);
        assert!(!allocated, "idle small slot must be reused");
        assert_eq!(reused.capacity, small);
        assert!(pool.is_empty(), "retired oversized slots must be evicted once strong_count == 1");

        // Case 3: pool full of 4 idle undersized slots, then `need` grows.
        let mut pool: Vec<Arc<MockSlot>> = (0..4).map(|_| Arc::new(MockSlot { capacity: small })).collect();
        let mut current: Option<Arc<MockSlot>> = Some(Arc::new(MockSlot { capacity: small }));
        let (slot, allocated) = acquire(&mut pool, &mut current, large);
        assert!(allocated);
        assert!(pool.is_empty(), "idle undersized slots must be evicted on growth");
        current = Some(slot);
        let (_, allocated_next) = acquire(&mut pool, &mut current, large);
        assert!(!allocated_next, "steady-state refresh after growth must reuse without allocating");
    }

    #[test]
    #[ignore = "microbenchmark: run in --release with -- --ignored --nocapture"]
    fn bench_squeeze_old_vs_new() {
        fn old_squeeze_rgba(from: &[[u8; 4]], (w, h): (usize, usize), (nw, nh): (usize, usize)) -> Vec<[u8; 4]> {
            fn weights(from: usize, to: usize) -> Vec<Vec<(usize, f32)>> {
                let step = from as f32 / to as f32;
                (0..to)
                    .map(|i| {
                        let (a, b) = (i as f32 * step, (i + 1) as f32 * step);
                        (a.floor() as usize..(b.ceil() as usize).min(from))
                            .filter_map(|j| {
                                let w = ((j + 1) as f32).min(b) - (j as f32).max(a);
                                (w > 0.0).then_some((j, w / step))
                            })
                            .collect()
                    })
                    .collect()
            }
            let (xs, ys) = (weights(w, nw), weights(h, nh));
            let mut across = vec![[0f32; 4]; nw * h];
            for y in 0..h {
                for (x, taps) in xs.iter().enumerate() {
                    let mut sum = [0f32; 4];
                    for &(j, wt) in taps {
                        let p = from[y * w + j];
                        for n in 0..4 {
                            sum[n] += f32::from(p[n]) * wt;
                        }
                    }
                    across[y * nw + x] = sum;
                }
            }
            let mut pixels = vec![[0u8; 4]; nw * nh];
            for (y, taps) in ys.iter().enumerate() {
                for x in 0..nw {
                    let mut sum = [0f32; 4];
                    for &(j, wt) in taps {
                        let p = across[j * nw + x];
                        for n in 0..4 {
                            sum[n] += p[n] * wt;
                        }
                    }
                    pixels[y * nw + x] = sum.map(|v| v.round().clamp(0.0, 255.0) as u8);
                }
            }
            pixels
        }

        let (w, h) = (640u32, 480u32);
        let rgba: Vec<[u8; 4]> = (0..(w * h) as usize)
            .map(|i| [(i * 13 % 256) as u8, (i * 37 % 256) as u8, (i * 71 % 256) as u8, (i * 19 % 256) as u8])
            .collect();
        let iters = 200usize;
        for (label, fx, fy) in [
            ("2D 640x480 -> 480x360", 0.75f32, 0.75f32),
            ("X-only 640x480 -> 480x480", 0.75f32, 1.0f32),
            ("Y-only 640x480 -> 640x360", 1.0f32, 0.75f32),
        ] {
            let nw = ((w as f32 * fx).round() as usize).clamp(1, w as usize);
            let nh = ((h as f32 * fy).round() as usize).clamp(1, h as usize);
            let old_inputs: Vec<Vec<[u8; 4]>> = (0..iters).map(|_| rgba.clone()).collect();
            let t0 = std::time::Instant::now();
            for buf in old_inputs {
                let out = old_squeeze_rgba(std::hint::black_box(&buf), (w as usize, h as usize), (nw, nh));
                std::hint::black_box(out[0]);
            }
            let old_us = t0.elapsed().as_secs_f64() * 1e6 / iters as f64;

            let new_inputs: Vec<super::Picture> = (0..iters)
                .map(|_| super::Picture { width: w, height: h, pixels: Vec::new(), rgba: Some(rgba.clone()) })
                .collect();
            let t1 = std::time::Instant::now();
            for pic in new_inputs {
                let out = super::squeeze(std::hint::black_box(pic), fx, fy);
                std::hint::black_box(out.rgba.as_ref().unwrap()[0]);
            }
            let new_us = t1.elapsed().as_secs_f64() * 1e6 / iters as f64;
            eprintln!("{label}: old={old_us:7.1} us, new={new_us:7.1} us ({:.2}x)", old_us / new_us);
        }
    }
}
