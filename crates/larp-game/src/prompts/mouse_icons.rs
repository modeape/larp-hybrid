//! Vector mouse prompt icons with HUD-accent magenta-pink (`#FF3EA5`)
//! active-button and directional-motion highlighting.
//!
//! Replaces text keycaps (`LMB`, `RMB`, `MMB`, `M4`, `M5`) for single-control
//! prompts bound to Windows mouse virtual keys (`0x01`, `0x02`, `0x04`,
//! `0x05`, `0x06`) and unbound Right Stick prompts in KB/M mode with crisp
//! layered GFx vector shapes drawn in the canonical `0..=1280` twip icon cell.
//!
//! Every contour is closed, non-self-intersecting, and wound clockwise in
//! screen coordinates (x right, y down), matching [`gfx::shape`]. When an icon
//! sprite provides three or more shapes (back to front), layers are stacked as:
//! - back (`shapes[0]`): solid black outer casing and internal seam backing
//! - mid (`shapes[1]`): crisp white inactive mouse shell and buttons
//! - front (`shapes[2]`): HUD-accent magenta-pink (`#FF3EA5`) active button or
//!   directional movement arrow highlight
//! - extra (`shapes[3..]`): empty shapes
//!
//! When a sprite only provides two shapes, the icon falls back cleanly to
//! disjoint white inactive panels (`shapes[0]`) and neon-pink active highlight
//! (`shapes[1]`), preserving negative-space divider seams between all panels.

use std::f64::consts::{FRAC_PI_2, PI, TAU};

use larp_formats::gfx::{self, Contour, Edge, Point, ShapeBody};

/// A point in twips, x right, y down, prior to rounding to [`Point`].
type Twips = [f64; 2];

/// HUD-accent magenta-pink (`#FF3EA5`) for the active mouse button or direction arrow.
pub(crate) const ACCENT_PINK: [u8; 4] = [0xFF, 0x3E, 0xA5, 0xFF];
/// Solid black outer border casing and internal divider seams.
pub(crate) const CASING_BLACK: [u8; 4] = [0x00, 0x00, 0x00, 0xFF];
/// Bright white inactive mouse shell and button panels.
pub(crate) const INACTIVE_WHITE: [u8; 4] = [0xFF, 0xFF, 0xFF, 0xFF];

// Canonical icon cell is 0..=1280 twips; keycap vertical footprint is 50..=1230.
// Shifted +52 twips right of cell center so the full mouse including the sleek
// left-flank thumb buttons (`x = 225..1057`) sits centered at `x = 641`.
const BODY_CX: f64 = 692.0;
const BODY_HW: f64 = 365.0;
const BODY_TOP: f64 = 50.0;
const BODY_BOT: f64 = 1230.0;
const BODY_LEFT: f64 = BODY_CX - BODY_HW;
const BODY_RIGHT: f64 = BODY_CX + BODY_HW;
/// Sleek curved dome nose at top; smooth semicircular palm heel at bottom.
/// Kept at `320.0` so `IN_LEFT + IN_TOP_R` (`647`) stays strictly left of the
/// top center seam corner (`x_seam_l - INNER_SEAM_R = 653`) with no reversal.
const OUTER_TOP_R: f64 = 320.0;
const OUTER_BOT_R: f64 = BODY_HW;

/// Outer casing stroke thickness and internal panel divider seam width, twips.
const BORDER: f64 = 50.0;
const SEAM: f64 = 46.0;
const HALF_SEAM: f64 = SEAM / 2.0;

// Inner panel bounds, inset uniformly by `BORDER` from the outer body silhouette.
const IN_LEFT: f64 = BODY_LEFT + BORDER;
const IN_RIGHT: f64 = BODY_RIGHT - BORDER;
const IN_TOP: f64 = BODY_TOP + BORDER;
const IN_BOT: f64 = BODY_BOT - BORDER;
const IN_HW: f64 = BODY_HW - BORDER;
const IN_TOP_R: f64 = OUTER_TOP_R - BORDER;
const IN_BOT_R: f64 = OUTER_BOT_R - BORDER;

// Scroll wheel (MMB) capsule and concentric dark recess carved into LMB / RMB.
const WHEEL_HW: f64 = 68.0;
const WHEEL_TOP: f64 = 192.0;
const WHEEL_BOT: f64 = 486.0;
const WHEEL_GAP: f64 = 38.0;
const RECESS_HW: f64 = WHEEL_HW + WHEEL_GAP;
const RECESS_TOP_CY: f64 = WHEEL_TOP + WHEEL_HW;
const RECESS_BOT_CY: f64 = WHEEL_BOT - WHEEL_HW;

// Ergonomic downward-curved waist seam: exact parallel parabola separating
// LMB / RMB from the palm body (center at y = 616, outer walls at y = 590).
const WAIST_Y_CENTER: f64 = 616.0;
const WAIST_BOW: f64 = 26.0;

// Inner corner radii for button and palm panels.
const INNER_SEAM_R: f64 = 16.0;
const INNER_WALL_R: f64 = 24.0;

// Left-flank thumb buttons: sleek uniform gaming-mouse pills sharing the exact
// same slim silhouette whether active or inactive so the mouse contour stays
// consistent across all 5 buttons. M5 (upper / forward) sits cleanly above the
// waist seam (`y = 590` at the left wall); M4 (lower / back) sits below it.
const SIDE_BTN_RIGHT: f64 = BODY_LEFT + 4.0;
const SIDE_BTN_INNER_R: f64 = 12.0;
const SIDE_BTN_W: f64 = 66.0;
const SIDE_BTN_R: f64 = 28.0;
const SIDE_CASING_B: f64 = 40.0;

const M5_Y: [f64; 2] = [342.0, 558.0];
const M4_Y: [f64; 2] = [646.0, 862.0];

/// A mouse button rendered as a highlighted vector mouse icon.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub(crate) enum MouseButton {
    /// Left mouse button (`0x01`, LMB).
    Left,
    /// Right mouse button (`0x02`, RMB).
    Right,
    /// Middle mouse button / scroll wheel click (`0x04`, MMB).
    Middle,
    /// Lower / back left side button (`0x05`, M4 / `VK_XBUTTON1`).
    Back,
    /// Upper / forward left side button (`0x06`, M5 / `VK_XBUTTON2`).
    Forward,
}

impl MouseButton {
    /// All five supported mouse buttons.
    #[cfg(test)]
    pub(crate) const ALL: [Self; 5] = [
        Self::Left,
        Self::Right,
        Self::Middle,
        Self::Back,
        Self::Forward,
    ];

    /// Maps a Windows virtual-key code (`0x01`, `0x02`, `0x04`, `0x05`, `0x06`)
    /// to its corresponding [`MouseButton`].
    pub(crate) const fn from_virtual_key(virtual_key: u8) -> Option<Self> {
        match virtual_key {
            0x01 => Some(Self::Left),
            0x02 => Some(Self::Right),
            0x04 => Some(Self::Middle),
            0x05 => Some(Self::Back),
            0x06 => Some(Self::Forward),
            _ => None,
        }
    }
}

/// Directional mouse movement prompt (Right Stick in KB/M mode when no explicit
/// keyboard/button override is bound for the Right Stick directions).
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub(crate) enum MouseMove {
    /// Mouse up (`RightStickUp`, icon 21).
    Up,
    /// Mouse down (`RightStickDown`, icon 22).
    Down,
    /// Mouse left (`RightStickLeft`, icon 23).
    Left,
    /// Mouse right (`RightStickRight`, icon 24).
    Right,
    /// Mouse vertical (`[RightStickUp, RightStickDown]`, icon 27).
    Vertical,
    /// Mouse horizontal (`[RightStickLeft, RightStickRight]`, icon 28).
    Horizontal,
    /// Mouse all directions (4-way `RIGHT`, icons 26, 29, 59).
    All,
}

impl MouseMove {
    /// All seven supported directional mouse-movement variants.
    #[cfg(test)]
    pub(crate) const ALL: [Self; 7] = [
        Self::Up,
        Self::Down,
        Self::Left,
        Self::Right,
        Self::Vertical,
        Self::Horizontal,
        Self::All,
    ];
}

/// The three stacked contour layers for a single mouse icon, back to front.
#[derive(Clone, Debug, PartialEq, Eq)]
pub(crate) struct MouseLayers {
    /// Outer dark casing and internal seam backing (`CASING_BLACK`).
    pub(crate) casing: Vec<Contour>,
    /// Disjoint inactive mouse shell and button panels (`INACTIVE_WHITE`).
    pub(crate) inactive: Vec<Contour>,
    /// Active highlighted button panel (`ACCENT_PINK`).
    pub(crate) active: Vec<Contour>,
}

/// Layered contours for compositing a scaled mouse icon alongside keyboard
/// keycaps inside a shared multi-control sprite (`s0 = WHITE`, `s1 = BLACK`,
/// `s2 = ACCENT_PINK`).
#[derive(Clone, Debug, PartialEq, Eq)]
pub(crate) struct MouseCompositeLayers {
    /// White underlay strictly inset inside the black outer casing yet extending
    /// underneath internal black seams so `black_frame` composites cleanly with
    /// zero anti-aliasing cracks or outer white fringe.
    pub(crate) white_underlay: Vec<Contour>,
    /// Hollow black frame: clockwise outer casing plus counter-clockwise holes
    /// for the 5 inactive panels (leaving the active button region solid black
    /// behind `active_pink`).
    pub(crate) black_frame: Vec<Contour>,
    /// Disjoint white inactive panels for 2-shape sprites without a black layer.
    pub(crate) white_inactive: Vec<Contour>,
    /// Active highlighted button contour (`ACCENT_PINK`).
    pub(crate) active_pink: Vec<Contour>,
}

/// Evaluates the ergonomic waist seam parabola `y(x)` shifted vertically by `offset`.
fn waist_y(x: f64, offset: f64) -> f64 {
    let u = (x - BODY_CX) / IN_HW;
    (WAIST_Y_CENTER + offset) - WAIST_BOW * u * u
}

/// Exact quadratic Bézier segment `(start, control, end)` for the waist parabola
/// between `x0` and `x1`, vertically shifted by `offset`.
fn waist_quad(x0: f64, x1: f64, offset: f64) -> (Twips, Twips, Twips) {
    let y0 = waist_y(x0, offset);
    let y1 = waist_y(x1, offset);
    let dy_dx_0 = -2.0 * WAIST_BOW * (x0 - BODY_CX) / (IN_HW * IN_HW);
    let xm = 0.5 * (x0 + x1);
    let ym = y0 + dy_dx_0 * (xm - x0);
    ([x0, y0], [xm, ym], [x1, y1])
}

/// Quadratic Bézier segments approximating a circular arc around `center` of
/// `radius` from `start_angle` to `end_angle` (radians, screen y-down).
fn arc_edges(
    center: Twips,
    radius: f64,
    start_angle: f64,
    end_angle: f64,
    segments: u32,
) -> Vec<Edge<Twips>> {
    let step = (end_angle - start_angle) / f64::from(segments);
    let reach = radius / (step / 2.0).cos();
    let at = |angle: f64, dist: f64| [center[0] + dist * angle.cos(), center[1] + dist * angle.sin()];
    (1..=segments)
        .map(|i| {
            let mid = start_angle + (f64::from(i) - 0.5) * step;
            let end = start_angle + f64::from(i) * step;
            Edge::Curve {
                control: at(mid, reach),
                to: at(end, radius),
            }
        })
        .collect()
}

/// Clockwise rectangle with independent corner radii `[tl, tr, br, bl]`.
fn rounded_rect(
    left: f64,
    top: f64,
    right: f64,
    bottom: f64,
    radii: [f64; 4],
) -> Contour<Twips> {
    let [r_tl, r_tr, r_br, r_bl] = radii;
    let start = [left + r_tl, top];
    let mut edges = Vec::new();
    if right - r_tr > left + r_tl + 1e-6 {
        edges.push(Edge::Line([right - r_tr, top]));
    }
    if r_tr > 0.0 {
        edges.extend(arc_edges([right - r_tr, top + r_tr], r_tr, -FRAC_PI_2, 0.0, 2));
    }
    if bottom - r_br > top + r_tr + 1e-6 {
        edges.push(Edge::Line([right, bottom - r_br]));
    }
    if r_br > 0.0 {
        edges.extend(arc_edges([right - r_br, bottom - r_br], r_br, 0.0, FRAC_PI_2, 2));
    }
    if left + r_bl < right - r_br - 1e-6 {
        edges.push(Edge::Line([left + r_bl, bottom]));
    }
    if r_bl > 0.0 {
        edges.extend(arc_edges([left + r_bl, bottom - r_bl], r_bl, FRAC_PI_2, PI, 2));
    }
    if top + r_tl < bottom - r_bl - 1e-6 {
        edges.push(Edge::Line([left, top + r_tl]));
    }
    if r_tl > 0.0 {
        edges.extend(arc_edges([left + r_tl, top + r_tl], r_tl, PI, 1.5 * PI, 2));
    }
    close_contour(start, edges)
}

/// Forces a contour's last edge endpoint to match `start` exactly.
fn close_contour(start: Twips, mut edges: Vec<Edge<Twips>>) -> Contour<Twips> {
    if let Some(last) = edges.last_mut() {
        match last {
            Edge::Line(to) => *to = start,
            Edge::Curve { to, .. } => *to = start,
        }
    }
    Contour { start, edges }
}

/// Mirrors a clockwise contour horizontally across `x = axis_x`, reversing edge
/// order so the mirrored contour remains clockwise.
fn mirror_x(contour: &Contour<Twips>, axis_x: f64) -> Contour<Twips> {
    let reflect = |[x, y]: Twips| [2.0 * axis_x - x, y];
    let mut points = Vec::with_capacity(contour.edges.len() + 1);
    points.push(reflect(contour.start));
    let mut reflected = Vec::with_capacity(contour.edges.len());
    for &edge in &contour.edges {
        match edge {
            Edge::Line(to) => {
                let p = reflect(to);
                reflected.push(Edge::Line(p));
                points.push(p);
            }
            Edge::Curve { control, to } => {
                let c = reflect(control);
                let p = reflect(to);
                reflected.push(Edge::Curve { control: c, to: p });
                points.push(p);
            }
        }
    }
    let start = *points.last().unwrap_or(&points[0]);
    let edges = reflected
        .into_iter()
        .enumerate()
        .rev()
        .map(|(idx, edge)| match edge {
            Edge::Line(_) => Edge::Line(points[idx]),
            Edge::Curve { control, .. } => Edge::Curve {
                control,
                to: points[idx],
            },
        })
        .collect();
    close_contour(start, edges)
}

/// Reverses a closed floating-point contour's winding direction (CW <-> CCW).
fn reverse_twips_contour(contour: &Contour<Twips>) -> Contour<Twips> {
    let mut points = Vec::with_capacity(contour.edges.len() + 1);
    points.push(contour.start);
    for &edge in &contour.edges {
        points.push(edge.points()[1]);
    }
    let start = *points.last().unwrap_or(&contour.start);
    let edges = contour
        .edges
        .iter()
        .enumerate()
        .rev()
        .map(|(idx, &edge)| match edge {
            Edge::Line(_) => Edge::Line(points[idx]),
            Edge::Curve { control, .. } => Edge::Curve {
                control,
                to: points[idx],
            },
        })
        .collect();
    close_contour(start, edges)
}

/// Reverses a closed integer [`Contour`]'s winding direction (CW <-> CCW),
/// e.g. to punch a glyph cutout out of a white keycap in a 2-shape fallback.
pub(crate) fn reverse_point_contour(contour: &Contour) -> Contour {
    let mut points = Vec::with_capacity(contour.edges.len() + 1);
    points.push(contour.start);
    for &edge in &contour.edges {
        points.push(edge.points()[1]);
    }
    let start = *points.last().unwrap_or(&contour.start);
    let mut edges: Vec<Edge> = contour
        .edges
        .iter()
        .enumerate()
        .rev()
        .map(|(idx, &edge)| match edge {
            Edge::Line(_) => Edge::Line(points[idx]),
            Edge::Curve { control, .. } => Edge::Curve {
                control,
                to: points[idx],
            },
        })
        .collect();
    if let Some(last) = edges.last_mut() {
        match last {
            Edge::Line(to) => *to = start,
            Edge::Curve { to, .. } => *to = start,
        }
    }
    Contour { start, edges }
}

/// Rounds floating-point twip contours into integer GFx [`Contour`] values
/// while guaranteeing exact closed endpoints.
#[expect(
    clippy::cast_possible_truncation,
    reason = "mouse icon coordinates stay within the GFx coordinate range"
)]
fn round_contours(contours: &[Contour<Twips>]) -> Vec<Contour> {
    contours
        .iter()
        .map(|contour| {
            let mut rounded = contour.map(|[x, y]| Point {
                x: x.round() as i32,
                y: y.round() as i32,
            });
            if let Some(last) = rounded.edges.last_mut() {
                match last {
                    Edge::Line(to) => *to = rounded.start,
                    Edge::Curve { to, .. } => *to = rounded.start,
                }
            }
            rounded
        })
        .collect()
}

/// Left main button (LMB) contour, clockwise.
fn lmb_contour() -> Contour<Twips> {
    let x_seam_l = BODY_CX - HALF_SEAM;
    let dy_rec = (RECESS_HW * RECESS_HW - HALF_SEAM * HALF_SEAM).sqrt();
    let alpha = (HALF_SEAM / RECESS_HW).asin();

    let y_seam_bot = waist_y(x_seam_l, -HALF_SEAM);
    let y_wall_bot = waist_y(IN_LEFT, -HALF_SEAM);
    let (p0_waist, pc_waist, p1_waist) = waist_quad(
        x_seam_l - INNER_SEAM_R,
        IN_LEFT + INNER_WALL_R,
        -HALF_SEAM,
    );

    let start = [IN_LEFT + IN_TOP_R, IN_TOP];
    let top_seam_x = x_seam_l - INNER_SEAM_R;
    debug_assert!(
        top_seam_x >= start[0],
        "LMB top edge must stay monotonic: start_x={} > top_seam_x={}",
        start[0],
        top_seam_x
    );
    let mut edges = Vec::new();
    if top_seam_x > start[0] + 1e-6 {
        edges.push(Edge::Line([top_seam_x, IN_TOP]));
    }
    edges.push(Edge::Curve {
        control: [x_seam_l, IN_TOP],
        to: [x_seam_l, IN_TOP + INNER_SEAM_R],
    });
    edges.push(Edge::Line([x_seam_l, RECESS_TOP_CY - dy_rec]));
    edges.extend(arc_edges(
        [BODY_CX, RECESS_TOP_CY],
        RECESS_HW,
        -FRAC_PI_2 - alpha,
        -PI,
        2,
    ));
    edges.push(Edge::Line([BODY_CX - RECESS_HW, RECESS_BOT_CY]));
    edges.extend(arc_edges(
        [BODY_CX, RECESS_BOT_CY],
        RECESS_HW,
        PI,
        FRAC_PI_2 + alpha,
        2,
    ));
    edges.push(Edge::Line([x_seam_l, y_seam_bot - INNER_SEAM_R]));
    edges.push(Edge::Curve {
        control: [x_seam_l, y_seam_bot],
        to: p0_waist,
    });
    edges.push(Edge::Curve {
        control: pc_waist,
        to: p1_waist,
    });
    edges.push(Edge::Curve {
        control: [IN_LEFT, y_wall_bot],
        to: [IN_LEFT, y_wall_bot - INNER_WALL_R],
    });
    edges.push(Edge::Line([IN_LEFT, IN_TOP + IN_TOP_R]));
    edges.extend(arc_edges(
        [IN_LEFT + IN_TOP_R, IN_TOP + IN_TOP_R],
        IN_TOP_R,
        PI,
        1.5 * PI,
        2,
    ));
    close_contour(start, edges)
}

/// Center scroll wheel (MMB) capsule contour, clockwise.
fn scroll_wheel_contour() -> Contour<Twips> {
    rounded_rect(
        BODY_CX - WHEEL_HW,
        WHEEL_TOP,
        BODY_CX + WHEEL_HW,
        WHEEL_BOT,
        [WHEEL_HW; 4],
    )
}

/// Lower ergonomic palm shell contour, clockwise.
fn palm_contour() -> Contour<Twips> {
    let y_wall_top = waist_y(IN_LEFT, HALF_SEAM);
    let (p0, pc, p1) = waist_quad(IN_LEFT + INNER_WALL_R, IN_RIGHT - INNER_WALL_R, HALF_SEAM);
    let mut edges = Vec::new();
    edges.push(Edge::Curve {
        control: pc,
        to: p1,
    });
    edges.push(Edge::Curve {
        control: [IN_RIGHT, y_wall_top],
        to: [IN_RIGHT, y_wall_top + INNER_WALL_R],
    });
    edges.push(Edge::Line([IN_RIGHT, IN_BOT - IN_BOT_R]));
    edges.extend(arc_edges(
        [IN_RIGHT - IN_BOT_R, IN_BOT - IN_BOT_R],
        IN_BOT_R,
        0.0,
        FRAC_PI_2,
        2,
    ));
    edges.extend(arc_edges(
        [IN_LEFT + IN_BOT_R, IN_BOT - IN_BOT_R],
        IN_BOT_R,
        FRAC_PI_2,
        PI,
        2,
    ));
    edges.push(Edge::Line([IN_LEFT, y_wall_top + INNER_WALL_R]));
    edges.push(Edge::Curve {
        control: [IN_LEFT, y_wall_top],
        to: p0,
    });
    close_contour(p0, edges)
}

/// Dimensions of one left-side thumb button and its surrounding dark casing.
struct SideButtonSpec {
    top: f64,
    bot: f64,
    width: f64,
    r_out: f64,
    casing_b: f64,
}

impl SideButtonSpec {
    fn contour(&self) -> Contour<Twips> {
        rounded_rect(
            SIDE_BTN_RIGHT - self.width,
            self.top,
            SIDE_BTN_RIGHT,
            self.bot,
            [self.r_out, SIDE_BTN_INNER_R, SIDE_BTN_INNER_R, self.r_out],
        )
    }

    fn casing_left(&self) -> f64 {
        SIDE_BTN_RIGHT - self.width - self.casing_b
    }

    fn casing_top(&self) -> f64 {
        self.top - self.casing_b
    }

    fn casing_bot(&self) -> f64 {
        self.bot + self.casing_b
    }

    fn casing_r(&self) -> f64 {
        self.r_out + self.casing_b * 0.72
    }
}

/// Single simple clockwise outer casing silhouette wrapping the mouse body and
/// both left-flank thumb buttons with no self-intersections or overlapping fills.
fn casing_contour(m5: &SideButtonSpec, m4: &SideButtonSpec) -> Contour<Twips> {
    let c5_left = m5.casing_left();
    let c5_top = m5.casing_top();
    let c4_left = m4.casing_left();
    let c4_bot = m4.casing_bot();
    let mid_y = 0.5 * (m5.bot + m4.top);

    let tl_cy = BODY_TOP + OUTER_TOP_R;
    let bl_cy = BODY_BOT - OUTER_BOT_R;

    let start = [BODY_LEFT + OUTER_TOP_R, BODY_TOP];
    let mut edges = Vec::new();
    edges.push(Edge::Line([BODY_RIGHT - OUTER_TOP_R, BODY_TOP]));
    edges.extend(arc_edges(
        [BODY_RIGHT - OUTER_TOP_R, tl_cy],
        OUTER_TOP_R,
        -FRAC_PI_2,
        0.0,
        2,
    ));
    edges.push(Edge::Line([BODY_RIGHT, bl_cy]));
    edges.extend(arc_edges(
        [BODY_RIGHT - OUTER_BOT_R, bl_cy],
        OUTER_BOT_R,
        0.0,
        FRAC_PI_2,
        2,
    ));

    // Bottom-left palm heel arc meeting the lower side-button housing.
    let dy4 = c4_bot - bl_cy;
    if dy4 > 0.0 {
        let ang4 = PI - (dy4 / OUTER_BOT_R).min(0.999).asin();
        edges.extend(arc_edges(
            [BODY_LEFT + OUTER_BOT_R, bl_cy],
            OUTER_BOT_R,
            FRAC_PI_2,
            ang4,
            2,
        ));
    } else {
        edges.extend(arc_edges(
            [BODY_LEFT + OUTER_BOT_R, bl_cy],
            OUTER_BOT_R,
            FRAC_PI_2,
            PI,
            2,
        ));
        edges.push(Edge::Line([BODY_LEFT, c4_bot]));
    }

    // Wrap smoothly around M4 outer flank.
    let r4 = m4.casing_r().min((c4_bot - mid_y) * 0.48);
    edges.push(Edge::Line([c4_left + r4, c4_bot]));
    edges.extend(arc_edges([c4_left + r4, c4_bot - r4], r4, FRAC_PI_2, PI, 2));

    // Clean C1-smooth quadratic B-spline concave waist between M4 and M5
    // side-button housings (both share identical outer flank `c_left`).
    let r5 = m5.casing_r().min((mid_y - c5_top) * 0.48);
    let notch_x = (BODY_LEFT - 6.0).min(c4_left + 24.0);
    let mid_x = 0.5 * (c4_left + notch_x);
    edges.push(Edge::Line([c4_left, mid_y + 40.0]));
    edges.push(Edge::Curve {
        control: [c4_left, mid_y + 26.0],
        to: [mid_x, mid_y + 13.0],
    });
    edges.push(Edge::Curve {
        control: [notch_x, mid_y],
        to: [mid_x, mid_y - 13.0],
    });
    edges.push(Edge::Curve {
        control: [c5_left, mid_y - 26.0],
        to: [c5_left, mid_y - 40.0],
    });

    // Wrap smoothly around M5 outer flank and rejoin the top-left dome arc.
    edges.push(Edge::Line([c5_left, c5_top + r5]));
    edges.extend(arc_edges([c5_left + r5, c5_top + r5], r5, PI, 1.5 * PI, 2));

    let dy5 = tl_cy - c5_top;
    if dy5 > 0.0 {
        let ang5 = PI + (dy5 / OUTER_TOP_R).min(0.999).asin();
        let x_meet = BODY_LEFT + OUTER_TOP_R + OUTER_TOP_R * ang5.cos();
        edges.push(Edge::Line([x_meet, c5_top]));
        edges.extend(arc_edges(
            [BODY_LEFT + OUTER_TOP_R, tl_cy],
            OUTER_TOP_R,
            ang5,
            1.5 * PI,
            2,
        ));
    } else {
        edges.push(Edge::Line([BODY_LEFT, c5_top]));
        edges.push(Edge::Line([BODY_LEFT, tl_cy]));
        edges.extend(arc_edges(
            [BODY_LEFT + OUTER_TOP_R, tl_cy],
            OUTER_TOP_R,
            PI,
            1.5 * PI,
            2,
        ));
    }
    close_contour(start, edges)
}

/// Floating-point mouse layers plus outer casing bounds before rounding.
struct RawMouse {
    casing: Contour<Twips>,
    inactive: Vec<Contour<Twips>>,
    active: Contour<Twips>,
    white_underlay: Vec<Contour<Twips>>,
    bounds: [f64; 4],
}

fn build_raw(button: MouseButton) -> RawMouse {
    let lmb = lmb_contour();
    let rmb = mirror_x(&lmb, BODY_CX);
    let wheel = scroll_wheel_contour();
    let palm = palm_contour();

    let m5_active = button == MouseButton::Forward;
    let m4_active = button == MouseButton::Back;
    let m5_spec = SideButtonSpec {
        top: M5_Y[0],
        bot: M5_Y[1],
        width: SIDE_BTN_W,
        r_out: SIDE_BTN_R,
        casing_b: SIDE_CASING_B,
    };
    let m4_spec = SideButtonSpec {
        top: M4_Y[0],
        bot: M4_Y[1],
        width: SIDE_BTN_W,
        r_out: SIDE_BTN_R,
        casing_b: SIDE_CASING_B,
    };

    let m5 = m5_spec.contour();
    let m4 = m4_spec.contour();
    let casing = casing_contour(&m5_spec, &m4_spec);

    // White underlay for 3-shape mixed sprites (s0=WHITE, s1=BLACK hollow frame, s2=PINK):
    // body inset 22 twips inside outer casing (28 twips outside all inner body panels),
    // plus disjoint underlays behind each inactive side button (20 twips inside its outer
    // casing, 8 twips left of the body underlay, >= 10 twips wider than the button hole).
    const BODY_UNDERLAY_INSET: f64 = 22.0;
    let mut white_underlay = vec![rounded_rect(
        BODY_LEFT + BODY_UNDERLAY_INSET,
        BODY_TOP + BODY_UNDERLAY_INSET,
        BODY_RIGHT - BODY_UNDERLAY_INSET,
        BODY_BOT - BODY_UNDERLAY_INSET,
        [
            OUTER_TOP_R - BODY_UNDERLAY_INSET,
            OUTER_TOP_R - BODY_UNDERLAY_INSET,
            OUTER_BOT_R - BODY_UNDERLAY_INSET,
            OUTER_BOT_R - BODY_UNDERLAY_INSET,
        ],
    )];
    for (is_active, spec) in [(m5_active, &m5_spec), (m4_active, &m4_spec)] {
        if !is_active {
            white_underlay.push(rounded_rect(
                spec.casing_left() + 20.0,
                spec.top - 16.0,
                SIDE_BTN_RIGHT + 10.0,
                spec.bot + 16.0,
                [34.0, SIDE_BTN_INNER_R, SIDE_BTN_INNER_R, 34.0],
            ));
        }
    }

    let mut inactive = vec![palm];
    let mut active = None;
    for (part_button, contour) in [
        (MouseButton::Left, lmb),
        (MouseButton::Right, rmb),
        (MouseButton::Middle, wheel),
        (MouseButton::Back, m4),
        (MouseButton::Forward, m5),
    ] {
        if part_button == button {
            active = Some(contour);
        } else {
            inactive.push(contour);
        }
    }

    let min_x = m5_spec.casing_left().min(m4_spec.casing_left());
    RawMouse {
        casing,
        inactive,
        active: active.expect("all MouseButton variants matched"),
        white_underlay,
        bounds: [min_x, BODY_TOP, BODY_RIGHT, BODY_BOT],
    }
}

/// Builds the rounded GFx vector contour layers for `button` in the canonical
/// `0..=1280` twip cell.
pub(crate) fn layers(button: MouseButton) -> MouseLayers {
    let raw = build_raw(button);
    MouseLayers {
        casing: round_contours(&[raw.casing]),
        inactive: round_contours(&raw.inactive),
        active: round_contours(&[raw.active]),
    }
}

/// Fits and centers `button` proportionally inside `box_twips = [x0, y0, x1, y1]`,
/// returning layers ready to composite into a shared multi-control sprite.
pub(crate) fn composite_in_box(button: MouseButton, box_twips: [f64; 4]) -> MouseCompositeLayers {
    let raw = build_raw(button);
    let [bx0, by0, bx1, by1] = box_twips;
    let [mx0, my0, mx1, my1] = raw.bounds;
    let scale = ((bx1 - bx0) / (mx1 - mx0)).min((by1 - by0) / (my1 - my0));
    let tx = 0.5 * (bx0 + bx1) - 0.5 * (mx0 + mx1) * scale;
    let ty = 0.5 * (by0 + by1) - 0.5 * (my0 + my1) * scale;
    let place = |contours: &[Contour<Twips>]| -> Vec<Contour> {
        let moved: Vec<Contour<Twips>> = contours
            .iter()
            .map(|c| c.map(|[x, y]| [tx + x * scale, ty + y * scale]))
            .collect();
        round_contours(&moved)
    };

    let mut frame_twips = Vec::with_capacity(1 + raw.inactive.len());
    frame_twips.push(raw.casing);
    for inactive_panel in &raw.inactive {
        frame_twips.push(reverse_twips_contour(inactive_panel));
    }

    MouseCompositeLayers {
        white_underlay: place(&raw.white_underlay),
        black_frame: place(&frame_twips),
        white_inactive: place(&raw.inactive),
        active_pink: place(&[raw.active]),
    }
}

/// Renders a vector mouse icon for `button` into the sprite's existing GFx
/// `shapes` (ordered back to front). Returns `None` if fewer than 2 shapes are
/// available or if any shape fails GFx encoding.
#[cfg_attr(
    not(any(windows, test)),
    expect(dead_code, reason = "only the Windows hook draws mouse prompt icons")
)]
pub(crate) fn render_mouse_icon(button: MouseButton, shapes: &[u16]) -> Option<Vec<ShapeBody>> {
    render_mouse_layers(&layers(button), shapes)
}

/// Encodes prebuilt `MouseLayers` into the sprite's existing GFx `shapes`
/// (back to front): 3+ shapes use `[CASING_BLACK, INACTIVE_WHITE, ACCENT_PINK, empty..]`,
/// and 2 shapes fall back to `[INACTIVE_WHITE, ACCENT_PINK]`.
#[cfg_attr(
    not(any(windows, test)),
    expect(dead_code, reason = "only the Windows hook draws mouse prompt icons")
)]
fn render_mouse_layers(icon: &MouseLayers, shapes: &[u16]) -> Option<Vec<ShapeBody>> {
    match *shapes {
        [casing, inactive, active, ref rest @ ..] => {
            let mut bodies = Vec::with_capacity(shapes.len());
            bodies.push(gfx::shape(casing, CASING_BLACK, &icon.casing)?);
            bodies.push(gfx::shape(inactive, INACTIVE_WHITE, &icon.inactive)?);
            bodies.push(gfx::shape(active, ACCENT_PINK, &icon.active)?);
            for &extra in rest {
                bodies.push(gfx::shape(extra, CASING_BLACK, &[])?);
            }
            Some(bodies)
        }
        [inactive, active] => Some(vec![
            gfx::shape(inactive, INACTIVE_WHITE, &icon.inactive)?,
            gfx::shape(active, ACCENT_PINK, &icon.active)?,
        ]),
        _ => None,
    }
}

/// Cardinal direction for one directional arrow around a mouse-movement icon.
#[derive(Clone, Copy)]
enum ArrowDir {
    Up,
    Down,
    Left,
    Right,
}

/// Convex hull of three circles of `radius` centered at `centers` (given in
/// clockwise order in y-down screen coordinates), producing a C1-smooth,
/// strictly clockwise rounded triangle with zero hairpins.
///
/// Calling this twice with the same `centers` and radii `r_inner` vs
/// `r_inner + casing_pad` yields an exact uniform-thickness outer black casing
/// around the neon-pink directional arrow.
fn rounded_triangle(centers: [Twips; 3], radius: f64) -> Contour<Twips> {
    let mut normals = [[0.0; 2]; 3];
    let mut angles = [0.0; 3];
    for i in 0..3 {
        let a = centers[i];
        let b = centers[(i + 1) % 3];
        let dx = b[0] - a[0];
        let dy = b[1] - a[1];
        let len = dx.hypot(dy);
        // For a clockwise contour in y-down coordinates, outward is [dy, -dx].
        let n = [dy / len, -dx / len];
        normals[i] = n;
        angles[i] = n[1].atan2(n[0]);
    }

    let start = [
        centers[0][0] + radius * normals[0][0],
        centers[0][1] + radius * normals[0][1],
    ];
    let mut edges = Vec::with_capacity(9);
    for i in 0..3 {
        let next = (i + 1) % 3;
        let line_end = [
            centers[next][0] + radius * normals[i][0],
            centers[next][1] + radius * normals[i][1],
        ];
        edges.push(Edge::Line(line_end));

        let a0 = angles[i];
        let mut a1 = angles[next];
        while a1 <= a0 {
            a1 += TAU;
        }
        edges.extend(arc_edges(centers[next], radius, a0, a1, 2));
    }
    close_contour(start, edges)
}

/// Builds `(casing_contour, pink_arrow_contour)` for one directional arrowhead
/// whose outer casing fills `outer_box = [x0, y0, x1, y1]` exactly.
fn directional_arrow(
    dir: ArrowDir,
    outer_box: [f64; 4],
    inner_r: f64,
    casing_pad: f64,
) -> (Contour<Twips>, Contour<Twips>) {
    let [x0, y0, x1, y1] = outer_box;
    let cx = 0.5 * (x0 + x1);
    let cy = 0.5 * (y0 + y1);
    let r_out = inner_r + casing_pad;
    // Three circle centers in clockwise order (apex, then two base corners).
    let centers = match dir {
        ArrowDir::Up => [
            [cx, y0 + r_out],
            [x1 - r_out, y1 - r_out],
            [x0 + r_out, y1 - r_out],
        ],
        ArrowDir::Down => [
            [cx, y1 - r_out],
            [x0 + r_out, y0 + r_out],
            [x1 - r_out, y0 + r_out],
        ],
        ArrowDir::Left => [
            [x0 + r_out, cy],
            [x1 - r_out, y0 + r_out],
            [x1 - r_out, y1 - r_out],
        ],
        ArrowDir::Right => [
            [x1 - r_out, cy],
            [x0 + r_out, y1 - r_out],
            [x0 + r_out, y0 + r_out],
        ],
    };
    (
        rounded_triangle(centers, r_out),
        rounded_triangle(centers, inner_r),
    )
}

/// Builds the neutral (all-white panels) mouse silhouette scaled to `height`
/// twips with its main body centerline (`BODY_CX`, scroll wheel axis) placed
/// at `body_cx` and vertical center at `cy`, returning `(casing, all_six_panels)`.
fn neutral_mouse_at(body_cx: f64, cy: f64, height: f64) -> (Contour<Twips>, Vec<Contour<Twips>>) {
    let raw = build_raw(MouseButton::Left);
    let [_, my0, _, my1] = raw.bounds;
    let scale = height / (my1 - my0);
    let tx = body_cx - BODY_CX * scale;
    let ty = cy - 0.5 * (my0 + my1) * scale;
    let map_c = |c: &Contour<Twips>| c.map(|[x, y]| [tx + x * scale, ty + y * scale]);

    let casing = map_c(&raw.casing);
    let mut panels = Vec::with_capacity(raw.inactive.len() + 1);
    for c in &raw.inactive {
        panels.push(map_c(c));
    }
    panels.push(map_c(&raw.active));
    (casing, panels)
}

/// Builds the rounded GFx vector contour layers for directional mouse movement
/// `dir` in the canonical `0..=1280` twip cell: white-on-black mouse silhouette
/// paired with bold accent-pink (`#FF3EA5`) directional arrow(s).
pub(crate) fn move_layers(dir: MouseMove) -> MouseLayers {
    const CY: f64 = 640.0;
    // Slight +16 twip shift aligns the mouse's scroll-wheel axis directly with
    // vertical arrows while keeping the full silhouette (including left thumb
    // buttons) optically centered inside 0..=1280.
    const V_AXIS: f64 = 656.0;
    let ((body_cx, mouse_cy, mouse_h), arrows, inner_r, casing_pad): (
        (f64, f64, f64),
        Vec<(ArrowDir, [f64; 4])>,
        f64,
        f64,
    ) = match dir {
        MouseMove::Up => (
            (V_AXIS, 792.0, 840.0),
            vec![(ArrowDir::Up, [V_AXIS - 192.0, 68.0, V_AXIS + 192.0, 316.0])],
            22.0,
            36.0,
        ),
        MouseMove::Down => (
            (V_AXIS, 488.0, 840.0),
            vec![(ArrowDir::Down, [V_AXIS - 192.0, 964.0, V_AXIS + 192.0, 1212.0])],
            22.0,
            36.0,
        ),
        MouseMove::Left => (
            // Visual bounds x = 460..1137 (height 960 -> body_cx = 460 + 467 * 960/1180 = 840).
            (840.0, CY, 960.0),
            vec![(ArrowDir::Left, [144.0, CY - 192.0, 400.0, CY + 192.0])],
            22.0,
            36.0,
        ),
        MouseMove::Right => (
            // Visual bounds x = 143..820 (height 960 -> body_cx = 143 + 467 * 960/1180 = 523).
            (523.0, CY, 960.0),
            vec![(ArrowDir::Right, [880.0, CY - 192.0, 1136.0, CY + 192.0])],
            22.0,
            36.0,
        ),
        MouseMove::Vertical => (
            (V_AXIS, CY, 670.0),
            vec![
                (ArrowDir::Up, [V_AXIS - 170.0, 46.0, V_AXIS + 170.0, 266.0]),
                (ArrowDir::Down, [V_AXIS - 170.0, 1014.0, V_AXIS + 170.0, 1234.0]),
            ],
            20.0,
            34.0,
        ),
        MouseMove::Horizontal => (
            // Visual bounds x = 316..964 (height 920 -> body_cx = 316 + 467 * 920/1180 = 680).
            (680.0, CY, 920.0),
            vec![
                (ArrowDir::Left, [40.0, CY - 180.0, 270.0, CY + 180.0]),
                (ArrowDir::Right, [1010.0, CY - 180.0, 1240.0, CY + 180.0]),
            ],
            20.0,
            34.0,
        ),
        MouseMove::All => (
            // At height 670 (scale 0.5678), body_cx = 656 puts thumb-casing left
            // at 391 and right wall at 863, leaving symmetric 39-twip gaps to the
            // left (136..352) and right (902..1118) arrows while keeping the scroll
            // wheel dead-aligned with the top and bottom arrow tips at x = 656.
            (V_AXIS, CY, 670.0),
            vec![
                (ArrowDir::Up, [V_AXIS - 156.0, 50.0, V_AXIS + 156.0, 266.0]),
                (ArrowDir::Down, [V_AXIS - 156.0, 1014.0, V_AXIS + 156.0, 1230.0]),
                (ArrowDir::Left, [136.0, CY - 156.0, 352.0, CY + 156.0]),
                (ArrowDir::Right, [902.0, CY - 156.0, 1118.0, CY + 156.0]),
            ],
            20.0,
            34.0,
        ),
    };

    let (mouse_casing, panels) = neutral_mouse_at(body_cx, mouse_cy, mouse_h);
    let mut casing = Vec::with_capacity(1 + arrows.len());
    casing.push(mouse_casing);
    let mut active = Vec::with_capacity(arrows.len());
    for (arrow_dir, rect) in arrows {
        let (arrow_casing, arrow_pink) = directional_arrow(arrow_dir, rect, inner_r, casing_pad);
        casing.push(arrow_casing);
        active.push(arrow_pink);
    }

    MouseLayers {
        casing: round_contours(&casing),
        inactive: round_contours(&panels),
        active: round_contours(&active),
    }
}

/// Renders a directional vector mouse-movement icon for `dir` into the
/// sprite's existing GFx `shapes` (ordered back to front).
#[cfg_attr(
    not(any(windows, test)),
    expect(dead_code, reason = "only the Windows hook draws mouse prompt icons")
)]
pub(crate) fn render_mouse_move_icon(dir: MouseMove, shapes: &[u16]) -> Option<Vec<ShapeBody>> {
    render_mouse_layers(&move_layers(dir), shapes)
}

#[cfg(test)]
mod tests {
    use larp_formats::gfx::{self, Contour, Edge, Point};

    use super::{
        CASING_BLACK, ACCENT_PINK, INACTIVE_WHITE, MouseButton, MouseMove, composite_in_box,
        layers, move_layers, render_mouse_icon, render_mouse_move_icon,
    };
    use crate::prompts::CELL_TWIPS;

    /// Twice the signed area of a contour (sampled densely along quadratic curves).
    /// Positive means clockwise in y-down screen coordinates.
    fn signed_area_2(contour: &Contour) -> f64 {
        const STEPS: usize = 16;
        let mut pts = vec![[f64::from(contour.start.x), f64::from(contour.start.y)]];
        let mut cur = pts[0];
        for &edge in &contour.edges {
            match edge {
                Edge::Line(to) => {
                    let p = [f64::from(to.x), f64::from(to.y)];
                    pts.push(p);
                    cur = p;
                }
                Edge::Curve { control, to } => {
                    let c = [f64::from(control.x), f64::from(control.y)];
                    let p = [f64::from(to.x), f64::from(to.y)];
                    for step in 1..=STEPS {
                        let t = step as f64 / STEPS as f64;
                        let mt = 1.0 - t;
                        pts.push([
                            mt * mt * cur[0] + 2.0 * mt * t * c[0] + t * t * p[0],
                            mt * mt * cur[1] + 2.0 * mt * t * c[1] + t * t * p[1],
                        ]);
                    }
                    cur = p;
                }
            }
        }
        pts.windows(2)
            .map(|pair| pair[0][0] * pair[1][1] - pair[1][0] * pair[0][1])
            .sum()
    }

    fn bounds(contours: &[Contour]) -> (Point, Point) {
        let mut min_x = i32::MAX;
        let mut min_y = i32::MAX;
        let mut max_x = i32::MIN;
        let mut max_y = i32::MIN;
        for contour in contours {
            for pt in contour.points() {
                min_x = min_x.min(pt.x);
                min_y = min_y.min(pt.y);
                max_x = max_x.max(pt.x);
                max_y = max_y.max(pt.y);
            }
        }
        (Point { x: min_x, y: min_y }, Point { x: max_x, y: max_y })
    }

    #[test]
    fn maps_all_five_mouse_virtual_keys() {
        assert_eq!(MouseButton::from_virtual_key(0x01), Some(MouseButton::Left));
        assert_eq!(MouseButton::from_virtual_key(0x02), Some(MouseButton::Right));
        assert_eq!(MouseButton::from_virtual_key(0x04), Some(MouseButton::Middle));
        assert_eq!(MouseButton::from_virtual_key(0x05), Some(MouseButton::Back));
        assert_eq!(MouseButton::from_virtual_key(0x06), Some(MouseButton::Forward));
        assert_eq!(MouseButton::from_virtual_key(0x03), None);
        assert_eq!(MouseButton::from_virtual_key(b'W'), None);
        assert_eq!(MouseButton::from_virtual_key(0x20), None);
    }

    #[test]
    fn all_mouse_icon_contours_are_closed_clockwise_and_in_cell_bounds() {
        for button in MouseButton::ALL {
            let icon = layers(button);
            assert_eq!(icon.casing.len(), 1, "{button:?} casing contour count");
            assert_eq!(icon.inactive.len(), 5, "{button:?} inactive contour count");
            assert_eq!(icon.active.len(), 1, "{button:?} active contour count");

            for (layer_name, contours) in [
                ("casing", &icon.casing),
                ("inactive", &icon.inactive),
                ("active", &icon.active),
            ] {
                for contour in contours {
                    assert!(!contour.edges.is_empty(), "{button:?} {layer_name} empty edges");
                    let end = contour.edges.last().unwrap().points()[1];
                    assert_eq!(end, contour.start, "{button:?} {layer_name} not closed");
                    let area2 = signed_area_2(contour);
                    assert!(
                        area2 > 1_000.0,
                        "{button:?} {layer_name} must be clockwise (area2={area2})"
                    );
                    for pt in contour.points() {
                        assert!(
                            (0..=CELL_TWIPS).contains(&pt.x) && (0..=CELL_TWIPS).contains(&pt.y),
                            "{button:?} {layer_name} point out of cell: {pt:?}"
                        );
                    }
                }
                assert!(
                    gfx::shape(1, ACCENT_PINK, contours).is_some(),
                    "{button:?} {layer_name} failed gfx::shape"
                );
            }
        }
    }

    #[test]
    fn active_button_regions_are_spatially_distinct() {
        let active_box = |button| bounds(&layers(button).active);
        let (l_lo, l_hi) = active_box(MouseButton::Left);
        let (r_lo, r_hi) = active_box(MouseButton::Right);
        let (m_lo, m_hi) = active_box(MouseButton::Middle);
        let (b_lo, b_hi) = active_box(MouseButton::Back);
        let (f_lo, f_hi) = active_box(MouseButton::Forward);

        // LMB is strictly left of RMB, with scroll wheel (MMB) centered between them.
        assert!(l_hi.x < r_lo.x);
        assert!(m_lo.x > l_lo.x && m_hi.x < r_hi.x);
        assert!(m_lo.y > l_lo.y && m_hi.y < l_hi.y);

        // M5 (Forward / upper) sits cleanly above M4 (Back / lower) on the left flank.
        assert!(f_lo.x < l_lo.x && b_lo.x < l_lo.x);
        assert!(f_hi.y < b_lo.y, "M5 bottom ({}) must stay above M4 top ({})", f_hi.y, b_lo.y);
        // Strong vertical separation between M5 and M4 centers (>= 300 twips).
        let f_cy = (f_lo.y + f_hi.y) / 2;
        let b_cy = (b_lo.y + b_hi.y) / 2;
        assert!(b_cy - f_cy >= 300, "M4/M5 vertical separation too small: {}", b_cy - f_cy);
    }

    #[test]
    fn renders_for_two_three_and_four_shape_sprites() {
        for button in MouseButton::ALL {
            assert!(render_mouse_icon(button, &[]).is_none());
            assert!(render_mouse_icon(button, &[10]).is_none());
            assert_eq!(render_mouse_icon(button, &[10, 11]).unwrap().len(), 2);
            assert_eq!(render_mouse_icon(button, &[10, 11, 12]).unwrap().len(), 3);
            assert_eq!(render_mouse_icon(button, &[10, 11, 12, 13]).unwrap().len(), 4);
        }
        // Colors match HUD accent pink spec.
        assert_eq!(ACCENT_PINK, [0xFF, 0x3E, 0xA5, 0xFF]);
        assert_eq!(CASING_BLACK, [0x00, 0x00, 0x00, 0xFF]);
        assert_eq!(INACTIVE_WHITE, [0xFF, 0xFF, 0xFF, 0xFF]);
    }

    /// Flattens a contour into polyline vertices (without repeating `start` at the end)
    /// and verifies no two non-adjacent segments intersect.
    fn flatten_unique(contour: &Contour) -> Vec<[f64; 2]> {
        const STEPS: usize = 8;
        let mut pts = vec![[f64::from(contour.start.x), f64::from(contour.start.y)]];
        let mut cur = pts[0];
        for &edge in &contour.edges {
            match edge {
                Edge::Line(to) => {
                    let p = [f64::from(to.x), f64::from(to.y)];
                    pts.push(p);
                    cur = p;
                }
                Edge::Curve { control, to } => {
                    let c = [f64::from(control.x), f64::from(control.y)];
                    let p = [f64::from(to.x), f64::from(to.y)];
                    for step in 1..=STEPS {
                        let t = step as f64 / STEPS as f64;
                        let mt = 1.0 - t;
                        pts.push([
                            mt * mt * cur[0] + 2.0 * mt * t * c[0] + t * t * p[0],
                            mt * mt * cur[1] + 2.0 * mt * t * c[1] + t * t * p[1],
                        ]);
                    }
                    cur = p;
                }
            }
        }
        pts.pop();
        pts
    }

    fn segments_intersect(a: [f64; 2], b: [f64; 2], c: [f64; 2], d: [f64; 2]) -> bool {
        let cross = |o: [f64; 2], p: [f64; 2], q: [f64; 2]| {
            (p[0] - o[0]) * (q[1] - o[1]) - (p[1] - o[1]) * (q[0] - o[0])
        };
        let on_seg = |p: [f64; 2], q: [f64; 2], r: [f64; 2]| {
            r[0] >= p[0].min(q[0]) - 1e-6
                && r[0] <= p[0].max(q[0]) + 1e-6
                && r[1] >= p[1].min(q[1]) - 1e-6
                && r[1] <= p[1].max(q[1]) + 1e-6
        };
        let d1 = cross(a, b, c);
        let d2 = cross(a, b, d);
        let d3 = cross(c, d, a);
        let d4 = cross(c, d, b);
        if ((d1 > 1e-6 && d2 < -1e-6) || (d1 < -1e-6 && d2 > 1e-6))
            && ((d3 > 1e-6 && d4 < -1e-6) || (d3 < -1e-6 && d4 > 1e-6))
        {
            return true;
        }
        (d1.abs() <= 1e-6 && on_seg(a, b, c))
            || (d2.abs() <= 1e-6 && on_seg(a, b, d))
            || (d3.abs() <= 1e-6 && on_seg(c, d, a))
            || (d4.abs() <= 1e-6 && on_seg(c, d, b))
    }

    fn assert_contour_clean(label: &str, contour: &Contour) {
        let unit = |from: Point, to: Point| -> [f64; 2] {
            let dx = f64::from(to.x - from.x);
            let dy = f64::from(to.y - from.y);
            let len = dx.hypot(dy);
            assert!(len > 0.0, "{label}: degenerate zero-length edge from {from:?} to {to:?}");
            [dx / len, dy / len]
        };

        assert!(!contour.edges.is_empty(), "{label}: empty contour");
        assert_eq!(
            contour.edges.last().unwrap().points()[1],
            contour.start,
            "{label}: contour not closed"
        );

        let mut tangents = Vec::with_capacity(contour.edges.len());
        let mut cur = contour.start;
        for (ei, &edge) in contour.edges.iter().enumerate() {
            match edge {
                Edge::Line(to) => {
                    let dir = unit(cur, to);
                    tangents.push((dir, dir));
                    cur = to;
                }
                Edge::Curve { control, to } => {
                    let t_start = unit(cur, control);
                    let t_end = unit(control, to);
                    let curve_dot = t_start[0] * t_end[0] + t_start[1] * t_end[1];
                    assert!(
                        curve_dot > -0.5,
                        "{label} edge {ei} curve hairpin (dot={curve_dot}): {cur:?} -> {control:?} -> {to:?}"
                    );
                    tangents.push((t_start, t_end));
                    cur = to;
                }
            }
        }

        let n = tangents.len();
        for i in 0..n {
            let (_, t_in) = tangents[i];
            let (t_out, _) = tangents[(i + 1) % n];
            let join_dot = t_in[0] * t_out[0] + t_in[1] * t_out[1];
            assert!(
                join_dot > -0.5,
                "{label} vertex {i} hairpin reversal (dot={join_dot})"
            );
        }

        let poly = flatten_unique(contour);
        let m = poly.len();
        for i in 0..m {
            let a = poly[i];
            let b = poly[(i + 1) % m];
            for j in (i + 2)..m {
                if i == 0 && j == m - 1 {
                    continue;
                }
                let c = poly[j];
                let d = poly[(j + 1) % m];
                assert!(
                    !segments_intersect(a, b, c, d),
                    "{label} self-intersection between seg {i} ({a:?}->{b:?}) and seg {j} ({c:?}->{d:?})"
                );
            }
        }
    }

    #[test]
    fn no_contour_has_hairpin_reversals_or_self_intersections() {
        for button in MouseButton::ALL {
            let icon = layers(button);
            for (layer_name, contours) in [
                ("casing", &icon.casing),
                ("inactive", &icon.inactive),
                ("active", &icon.active),
            ] {
                for (ci, contour) in contours.iter().enumerate() {
                    assert_contour_clean(&format!("{button:?} {layer_name}[{ci}]"), contour);
                }
            }
        }
    }

    #[test]
    fn composite_in_box_produces_valid_hollow_frame_and_underlay() {
        let slots = [
            ("horiz2", [690.0, 140.0, 1390.0, 1140.0]),
            ("four_way", [960.0, 670.0, 1420.0, 1274.0]),
        ];
        for (slot_name, slot) in slots {
            for button in MouseButton::ALL {
                let comp = composite_in_box(button, slot);
                // Outer casing CW + 5 CCW inactive holes.
                assert_eq!(comp.black_frame.len(), 6, "{slot_name} {button:?}");
                assert!(
                    signed_area_2(&comp.black_frame[0]) > 100.0,
                    "{slot_name} {button:?} outer casing must be CW"
                );
                for (hi, hole) in comp.black_frame[1..].iter().enumerate() {
                    assert!(
                        signed_area_2(hole) < -100.0,
                        "{slot_name} {button:?} hole {hi} must be CCW"
                    );
                }
                // White underlay stays strictly inside the black outer casing bounds
                // and all contours are CW.
                let (outer_lo, outer_hi) = bounds(&comp.black_frame[..1]);
                assert!(outer_lo.x >= slot[0].floor() as i32 - 1);
                assert!(outer_hi.x <= slot[2].ceil() as i32 + 1);
                assert!(outer_lo.y >= slot[1].floor() as i32 - 1);
                assert!(outer_hi.y <= slot[3].ceil() as i32 + 1);
                for u in &comp.white_underlay {
                    assert!(signed_area_2(u) > 100.0, "{slot_name} {button:?} underlay CW");
                    let (ulo, uhi) = bounds(std::slice::from_ref(u));
                    assert!(
                        ulo.x > outer_lo.x && uhi.x < outer_hi.x && ulo.y > outer_lo.y && uhi.y < outer_hi.y,
                        "{slot_name} {button:?} underlay ({ulo:?}..{uhi:?}) must stay strictly inside outer casing ({outer_lo:?}..{outer_hi:?})"
                    );
                }
                assert!(signed_area_2(&comp.active_pink[0]) > 100.0);
                // All three GFx shapes serialize cleanly, and every scaled contour
                // stays closed with zero hairpins or self-intersections.
                assert!(gfx::shape(1, INACTIVE_WHITE, &comp.white_underlay).is_some());
                assert!(gfx::shape(2, CASING_BLACK, &comp.black_frame).is_some());
                assert!(gfx::shape(3, ACCENT_PINK, &comp.active_pink).is_some());
                assert!(gfx::shape(4, INACTIVE_WHITE, &comp.white_inactive).is_some());

                for (lname, contours) in [
                    ("underlay", &comp.white_underlay),
                    ("black_frame", &comp.black_frame),
                    ("active_pink", &comp.active_pink),
                ] {
                    for (ci, c) in contours.iter().enumerate() {
                        assert_contour_clean(
                            &format!("{slot_name} {button:?} {lname}[{ci}]"),
                            c,
                        );
                    }
                }
            }
        }
    }

    #[test]
    fn all_mouse_move_icons_are_closed_clockwise_clean_and_in_cell_bounds() {
        for dir in MouseMove::ALL {
            let icon = move_layers(dir);
            let expected_arrows = match dir {
                MouseMove::Up | MouseMove::Down | MouseMove::Left | MouseMove::Right => 1,
                MouseMove::Vertical | MouseMove::Horizontal => 2,
                MouseMove::All => 4,
            };
            assert_eq!(
                icon.casing.len(),
                1 + expected_arrows,
                "{dir:?} casing contour count"
            );
            assert_eq!(icon.inactive.len(), 6, "{dir:?} neutral mouse panel count");
            assert_eq!(icon.active.len(), expected_arrows, "{dir:?} arrow count");

            for (layer_name, contours) in [
                ("casing", &icon.casing),
                ("inactive", &icon.inactive),
                ("active", &icon.active),
            ] {
                for (ci, contour) in contours.iter().enumerate() {
                    let label = format!("{dir:?} {layer_name}[{ci}]");
                    assert_contour_clean(&label, contour);
                    let area2 = signed_area_2(contour);
                    assert!(
                        area2 > 1_000.0,
                        "{label} must be clockwise (area2={area2})"
                    );
                    for pt in contour.points() {
                        assert!(
                            (0..=CELL_TWIPS).contains(&pt.x) && (0..=CELL_TWIPS).contains(&pt.y),
                            "{label} point out of cell: {pt:?}"
                        );
                    }
                }
                assert!(
                    gfx::shape(1, ACCENT_PINK, contours).is_some(),
                    "{dir:?} {layer_name} failed gfx::shape"
                );
            }

            // Each pink arrow stays strictly inside its matching black arrow casing.
            for (ai, (arrow_casing, arrow_pink)) in
                icon.casing[1..].iter().zip(&icon.active).enumerate()
            {
                let (clo, chi) = bounds(std::slice::from_ref(arrow_casing));
                let (plo, phi) = bounds(std::slice::from_ref(arrow_pink));
                assert!(
                    plo.x > clo.x && phi.x < chi.x && plo.y > clo.y && phi.y < chi.y,
                    "{dir:?} arrow[{ai}] pink ({plo:?}..{phi:?}) must stay inside casing ({clo:?}..{chi:?})"
                );
            }

            // Works across 2-, 3-, and 4-shape sprites.
            assert!(render_mouse_move_icon(dir, &[]).is_none());
            assert!(render_mouse_move_icon(dir, &[10]).is_none());
            assert_eq!(render_mouse_move_icon(dir, &[10, 11]).unwrap().len(), 2);
            assert_eq!(render_mouse_move_icon(dir, &[10, 11, 12]).unwrap().len(), 3);
            assert_eq!(render_mouse_move_icon(dir, &[10, 11, 12, 13]).unwrap().len(), 4);
        }

        // Spatial placement sanity checks: Up above Down, Left left of Right.
        let (u_lo, u_hi) = bounds(&move_layers(MouseMove::Up).active);
        let (d_lo, d_hi) = bounds(&move_layers(MouseMove::Down).active);
        let (l_lo, l_hi) = bounds(&move_layers(MouseMove::Left).active);
        let (r_lo, r_hi) = bounds(&move_layers(MouseMove::Right).active);
        assert!(u_hi.y < 640 && d_lo.y > 640, "Up {u_lo:?}..{u_hi:?} vs Down {d_lo:?}..{d_hi:?}");
        assert!(l_hi.x < 640 && r_lo.x > 640, "Left {l_lo:?}..{l_hi:?} vs Right {r_lo:?}..{r_hi:?}");
    }
}
