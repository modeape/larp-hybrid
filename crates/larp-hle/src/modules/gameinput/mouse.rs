//! Full Mouse & Keyboard support for `larp` (`LARP_CONTROLS=auto|mnk|pad`).
//!
//! - Raw Input (`WM_INPUT`) mouse look mapped smoothly to the right analog stick
//! - Mouse buttons: LMB = Right Trigger (Shoot/Gas), RMB = Left Trigger (Aim/Brake),
//!   MMB = Right Stick Click, XButton1 = LB, XButton2 = RB
//! - Scroll wheel (`WM_MOUSEWHEEL`) for weapon/radio cycling (`LARP_WHEEL_SENS`, `LARP_WHEEL_SCROLL_INVERT`)
//! - Natural PC action-game keybinds + customizable `controls.ini` beside `larp`
//! - Auto cursor capture on window click (when in `mnk` mode or no controller used),
//!   auto release on focus loss, `F10` menu open, or `Alt+Tab`
//! - In gamepad-only mode, hide the OS cursor only over the client area while
//!   the game window is foreground; keep title-bar and resize cursors visible
//! - While captured, the OS cursor is centre-locked (`ClipCursor` 1×1) so relative
//!   Raw Input look does not stall at the window edges (#1063)
//! - On the world map the mouse is let go and drives the map (`crate::mapmouse`:
//!   click = waypoint, drag = pan, wheel = zoom); it is taken back when the map closes.
//!   With `LARP_MAP_MOUSE=wheel` it stays captured there (no cursor): the wheel
//!   zooms and the buttons press what they press in play

use std::collections::HashMap;
use std::path::{Path, PathBuf};
use std::sync::{Arc, Mutex, OnceLock};
use std::sync::atomic::{
    AtomicBool, AtomicI32, AtomicU8, AtomicU32, AtomicU64, AtomicUsize, Ordering,
};
use std::time::Instant;

use super::{
    A, B, DOWN, LEFT, LEFT_SHOULDER, LEFT_STICK, MENU, PadState, RIGHT, RIGHT_SHOULDER, RIGHT_STICK,
    UP, VIEW, X, Y, KeyState,
};

#[cfg(windows)]
mod pad_cursor;

#[cfg(windows)]
pub(crate) use pad_cursor::{on_controller_gesture, on_settings_opened};

#[derive(Clone, Copy, PartialEq, Eq)]
pub enum ControlsMode {
    Auto,
    Mnk,
    Pad,
    /// External gamepad (e.g. GTA6-Controls ViGEmBus) owns buttons, driving/aircraft
    /// modes, and the radial weapon wheel while `larp` owns direct 1:1 mouse camera
    /// (`LARP_MOUSE_CAMERA=direct`) and native world-map mouse (`mapmouse`).
    Hybrid,
}

pub fn controls_mode() -> ControlsMode {
    static MODE: OnceLock<ControlsMode> = OnceLock::new();
    *MODE.get_or_init(|| {
        let v = std::env::var("LARP_CONTROLS")
            .or_else(|_| std::env::var("DARNER_CONTROLS"))
            .unwrap_or_default()
            .trim()
            .to_ascii_lowercase();
        match v.as_str() {
            "mnk" | "kbm" | "kb" | "mouse" | "keyboard" => ControlsMode::Mnk,
            "pad" | "controller" | "gamepad" => ControlsMode::Pad,
            "hybrid" | "pad+mouse" | "mouse+pad" => ControlsMode::Hybrid,
            _ => ControlsMode::Auto,
        }
    })
}

pub fn mnk_enabled() -> bool {
    if controls_mode() == ControlsMode::Pad {
        return false;
    }
    if !STORE_INIT.load(Ordering::Acquire) {
        let _ = store();
    }
    MNK_LIVE_ENABLED.load(Ordering::Relaxed)
}

pub fn is_hybrid() -> bool {
    controls_mode() == ControlsMode::Hybrid
}

/// `LARP_LIVE_RIGHT_STICK=1` (opt-in, off by default): keeps mouse motion live
/// on the virtual pad's right stick even while `LARP_MOUSE_CAMERA=direct` is
/// active, so minigames that read the right stick directly (e.g. car hotwiring)
/// work without holding a modifier key while `mousehook::look_returned` replaces
/// the camera's own `LookInputBlock` deltas with pure 1:1 mouse.
pub fn live_right_stick() -> bool {
    static ON: OnceLock<bool> = OnceLock::new();
    *ON.get_or_init(|| larp_core::switch::on("LARP_LIVE_RIGHT_STICK"))
}

/// `scroll_scope_zoom` in `controls.ini` (or `LARP_SCROLL_SCOPE_ZOOM=1`, off by default):
/// while aiming on foot (`LT` held, outside vehicles, radial wheels, and the world map),
/// mouse wheel up/down sends D-Pad Up/Down (scope zoom) instead of D-Pad Left/Right.
static SCROLL_SCOPE_ZOOM: AtomicBool = AtomicBool::new(false);

fn scroll_scope_zoom_from_ini(custom: &HashMap<String, String>) -> Option<bool> {
    custom
        .get("scroll_scope_zoom")
        .map(|v| v == "1" || v.eq_ignore_ascii_case("true") || v.eq_ignore_ascii_case("on"))
}

/// Returns whether mouse-wheel scrolling should drive D-Pad Up / Down (scope
/// zoom) for the current input state: opt-in enabled, on foot (`Seat::None`),
/// radial wheel and world map closed, and `LT` (aim) held past half-pull.
fn scroll_scope_zoom_active(
    enabled: bool,
    seat: crate::vehicle::Seat,
    wheel_open: bool,
    map_open: bool,
    left_trigger: f32,
) -> bool {
    enabled
        && seat == crate::vehicle::Seat::None
        && !wheel_open
        && !map_open
        && left_trigger > 0.5
}

fn wheel_button_for(wheel: i32, scope_zoom: bool) -> u32 {
    if wheel > 0 {
        if scope_zoom { UP } else { LEFT }
    } else if wheel < 0 {
        if scope_zoom { DOWN } else { RIGHT }
    } else {
        0
    }
}

/// The fewest counts one raw mouse packet moves for the mouse to count as
/// used (`super::last_input`): a nudged desk does not switch the prompts.
#[cfg(any(windows, test))]
const DELIBERATE_MOTION_COUNTS: i32 = 4;

/// Whether one raw packet of `dx`, `dy` counts as the player using the mouse.
#[cfg(any(windows, test))]
fn deliberate_motion(dx: i32, dy: i32) -> bool {
    dx.saturating_abs().saturating_add(dy.saturating_abs()) >= DELIBERATE_MOTION_COUNTS
}

/// Raw mouse motion pending one poll: dx in the low half, dy in the high
/// half, one word so a packet's axes are added and taken together -- a
/// poll between the two updates cannot split one diagonal packet across
/// two samples (#5954). Same one-word pattern as `MOUSE_BUTTONS` below.
static RAW_MOTION: AtomicU64 = AtomicU64::new(0);

/// Packs one packet's axes: dx low, dy high (two's complement each).
fn pack_motion(dx: i32, dy: i32) -> u64 {
    (u64::from(dy as u32) << 32) | u64::from(dx as u32)
}

fn unpack_motion(v: u64) -> (i32, i32) {
    (v as u32 as i32, (v >> 32) as u32 as i32)
}

/// Adds one raw packet's axes to the pending motion. The CAS loop
/// recomputes both lanes per retry, so a carry out of the low half can
/// never leak into dy, as a plain packed `fetch_add` could.
fn add_raw_motion(dx: i32, dy: i32) {
    loop {
        let cur = RAW_MOTION.load(Ordering::Relaxed);
        let (x, y) = unpack_motion(cur);
        let next = pack_motion(x.wrapping_add(dx), y.wrapping_add(dy));
        if RAW_MOTION
            .compare_exchange_weak(cur, next, Ordering::Relaxed, Ordering::Relaxed)
            .is_ok()
        {
            break;
        }
    }
}

/// Takes the pending motion, both axes in one swap.
fn take_raw_motion() -> (i32, i32) {
    unpack_motion(RAW_MOTION.swap(0, Ordering::Relaxed))
}

/// The pending motion, without taking it.
#[cfg(test)]
fn pending_motion() -> (i32, i32) {
    unpack_motion(RAW_MOTION.load(Ordering::Relaxed))
}
static WHEEL_ACCUM: AtomicI32 = AtomicI32::new(0);
/// The poll after a wheel notch's press shows none ([`wheel_press`]).
static WHEEL_GAP: AtomicBool = AtomicBool::new(false);
/// The mouse buttons from the window's messages. The bits under
/// [`PRESSED_SHIFT`] are the buttons held now; the same bits above it are the
/// buttons that went down since the last poll, so a click whose up message
/// came before the poll (the window's messages handled in a burst after a
/// stall) still shows down to it once. One word, so a down message and a
/// poll can't interleave ([`mouse_down`], [`polled_mouse_buttons`]).
static MOUSE_BUTTONS: AtomicU32 = AtomicU32::new(0);
const PRESSED_SHIFT: u32 = 16;
/// The held half of [`MOUSE_BUTTONS`].
const HELD: u32 = (1 << PRESSED_SHIFT) - 1;
static CAPTURED: AtomicBool = AtomicBool::new(false);
static RAW_INPUT_HWND: Mutex<usize> = Mutex::new(0);
static CAPTURE_HWND: AtomicUsize = AtomicUsize::new(0);
#[cfg(windows)]
static CAPTURE_STATE_LOCK: Mutex<()> = Mutex::new(());
static STORE_INIT: AtomicBool = AtomicBool::new(false);
static MNK_LIVE_ENABLED: AtomicBool = AtomicBool::new(true);
static REBIND_CAPTURING: AtomicBool = AtomicBool::new(false);
static REBIND_MOUSE_VK: AtomicU8 = AtomicU8::new(0);
static CONFIG_REV: AtomicU64 = AtomicU64::new(0);
static SENS_BITS: AtomicU32 = AtomicU32::new(0);
static INVERT_Y: AtomicBool = AtomicBool::new(false);
static WHEEL_INVERT: AtomicBool = AtomicBool::new(false);
/// `lmb_melee` / `LARP_LMB_MELEE` (off by default): on foot and unarmed, the
/// left mouse button also presses X (melee). Needs the weapon read
/// (`crate::vehicle::is_unarmed`, build 1.0.2.1).
static LMB_MELEE: AtomicBool = AtomicBool::new(false);
/// `ads_sensitivity` / `LARP_ADS_SENS` (1.0 by default: no change): the look
/// sensitivity multiplier while aiming a weapon on foot (stick and direct camera).
static ADS_SENS_BITS: AtomicU32 = AtomicU32::new(0);
/// Aiming a weapon on foot now (set by `mnk_pad`).
static ARMED_AIMING: AtomicBool = AtomicBool::new(false);
/// `walk_scale` / `LARP_WALK_SCALE`: the left stick's length while the walk key is held.
static WALK_SCALE_BITS: AtomicU32 = AtomicU32::new(0);
const DEFAULT_WALK_SCALE: f32 = 0.4;
/// `wheel_radial_panels` / `LARP_WHEEL_RADIAL_PANELS`: when enabled, scrolling
/// the mouse wheel while the radial wheel is open steps panels (LB / RB)
/// instead of sending D-pad Left / Right (#5304).
static WHEEL_RADIAL_PANELS: AtomicBool = AtomicBool::new(false);
/// `soft_trigger_scale` in `controls.ini`: trigger strength while the
/// `soft_trigger` modifier key is held (e.g. for partial-trigger minigames like #5553).
static SOFT_TRIGGER_SCALE_BITS: AtomicU32 = AtomicU32::new(0);
const DEFAULT_SOFT_TRIGGER_SCALE: f32 = 0.45;
/// Vehicle camera auto-center mode (`vehicle_auto_center` / `LARP_VEHICLE_AUTO_CENTER`).
#[derive(Clone, Copy, Debug, Default, PartialEq, Eq)]
#[repr(u8)]
pub enum AutoCenterMode {
    /// Stock title behavior: auto-center vehicle camera normally.
    #[default]
    On = 0,
    /// Hold camera free for 1.5 s after mouse motion, then auto-center smoothly.
    Auto = 1,
    /// Never auto-center vehicle camera while in a vehicle.
    Off = 2,
}

impl AutoCenterMode {
    pub fn as_str(self) -> &'static str {
        match self {
            Self::On => "on",
            Self::Auto => "auto",
            Self::Off => "off",
        }
    }

    pub fn ini_value(self) -> &'static str {
        match self {
            Self::On => "1",
            Self::Auto => "auto",
            Self::Off => "0",
        }
    }

    pub fn from_u8(v: u8) -> Self {
        match v {
            1 => Self::Auto,
            2 => Self::Off,
            _ => Self::On,
        }
    }

    pub fn parse(v: &str) -> Option<Self> {
        match v.trim().to_ascii_lowercase().as_str() {
            "auto" | "delay" | "pc" => Some(Self::Auto),
            "0" | "off" | "false" | "no" => Some(Self::Off),
            "1" | "on" | "true" | "yes" => Some(Self::On),
            _ => None,
        }
    }
}

static VEHICLE_AUTO_CENTER_MODE: AtomicU8 = AtomicU8::new(AutoCenterMode::On as u8);
/// `keyboard_driving` / `LARP_KEYBOARD_DRIVING` (on by default in Classic PC; `crate::vehicle`).
static KEYBOARD_DRIVING: AtomicBool = AtomicBool::new(false);
/// The capture was let go because the world map opened; taken back when it closes.
static MAP_RELEASED: AtomicBool = AtomicBool::new(false);
/// Remembers the last active device so a resting gamepad keeps map ownership.
static PAD_LAST_ACTIVE: AtomicBool = AtomicBool::new(false);
/// Last uncaptured client position used to ignore stationary `WM_MOUSEMOVE` messages.
static UNCAPTURED_MOUSE_XY: AtomicU32 = AtomicU32::new(0);
static UNCAPTURED_MOUSE_XY_VALID: AtomicBool = AtomicBool::new(false);

fn uncaptured_mouse_moved(lparam: isize) -> bool {
    let x = (lparam as u16) as i16;
    let y = ((lparam >> 16) as u16) as i16;
    let packed = u32::from(x as u16) | (u32::from(y as u16) << 16);
    if !UNCAPTURED_MOUSE_XY_VALID.swap(true, Ordering::Relaxed) {
        UNCAPTURED_MOUSE_XY.store(packed, Ordering::Relaxed);
        return false;
    }
    let previous = UNCAPTURED_MOUSE_XY.load(Ordering::Relaxed);
    let previous_x = (previous as u16) as i16;
    let previous_y = ((previous >> 16) as u16) as i16;
    let dx = i32::from(x) - i32::from(previous_x);
    let dy = i32::from(y) - i32::from(previous_y);
    if dx.unsigned_abs().saturating_add(dy.unsigned_abs()) >= 4 {
        UNCAPTURED_MOUSE_XY.store(packed, Ordering::Relaxed);
        true
    } else {
        false
    }
}

pub(super) fn pad_last_active() -> bool {
    controls_mode() != ControlsMode::Mnk && PAD_LAST_ACTIVE.load(Ordering::Relaxed)
}

pub(super) fn note_kbm_activity() {
    PAD_LAST_ACTIVE.store(false, Ordering::Relaxed);
}

pub(super) fn note_pad_activity() {
    if controls_mode() != ControlsMode::Mnk {
        PAD_LAST_ACTIVE.store(true, Ordering::Relaxed);
        crate::mapmouse::on_pad_activity();
    }
}
/// Capture handoff across the F10 settings menu open/close lifecycle (matching
/// `MAP_RELEASED`): 0 = idle, 1 = F10 released capture before the 8 ms poll
/// thread opened the menu, 2 = menu observed open (re-capture once it closes).
const MENU_CAP_IDLE: u8 = 0;
const MENU_CAP_F10_PENDING: u8 = 1;
const MENU_CAP_OPEN: u8 = 2;
static MENU_CAPTURE: std::sync::atomic::AtomicU8 = std::sync::atomic::AtomicU8::new(MENU_CAP_IDLE);
/// True while the player holds `right_stick_mouse` (default Alt) under
/// `LARP_MOUSE_CAMERA=direct` to steer the 360-degree Right Stick with the mouse.
static RIGHT_STICK_MOUSE_ACTIVE: AtomicBool = AtomicBool::new(false);
/// Cached map-open flag updated every 8 ms poll so high-rate `WM_INPUT` packets
/// avoid calling `mapmouse::is_map_active()` during live captured gameplay (with
/// a 50 ms staleness guard for hybrid `HOST_PAD_USED` sessions).
static MAP_OPEN_HINT: AtomicBool = AtomicBool::new(false);
static LAST_MAP_POLL_US: AtomicU64 = AtomicU64::new(0);
const MAP_HINT_MAX_AGE_US: u64 = 50_000;

pub fn right_stick_mouse_active() -> bool {
    RIGHT_STICK_MOUSE_ACTIVE.load(Ordering::Relaxed)
}

pub(crate) const MIN_SENS: f32 = 0.05;
pub(crate) const MAX_SENS: f32 = 10.0;

#[derive(Clone, Copy, Debug)]
pub(crate) struct ControlMeta {
    pub(crate) key: &'static str,
    pub(crate) aliases: &'static [&'static str],
    pub(crate) label: &'static str,
    pub(crate) about: &'static str,
    pub(crate) default_text: &'static str,
}

impl ControlMeta {
    /// Names in the order shared by input configuration and F10.
    fn binding_names(&self) -> impl Iterator<Item = &'static str> {
        let canonical_first = matches!(self.key, "menu" | "view" | "analog_trigger_toggle")
            || self.key.starts_with("flight_");
        let first = canonical_first.then_some(self.key);
        let last = (!canonical_first).then_some(self.key);
        first
            .into_iter()
            .chain(self.aliases.iter().copied())
            .chain(last)
    }
}

/// Ordered list of controls editable live in `F10 -> Controls`.
pub(crate) const CONTROLS: &[ControlMeta] = &[
    ControlMeta {
        key: "move_up",
        aliases: &["moveup"],
        label: "Move forward / Gas",
        about: "Move forward on foot. Gas in a vehicle only with Keyboard driving on (Vehicle section); otherwise LMB.",
        default_text: "W",
    },
    ControlMeta {
        key: "move_down",
        aliases: &["movedown"],
        label: "Move backward / Brake",
        about: "Move backward on foot. Brake/reverse in a vehicle only with Keyboard driving on (Vehicle section); otherwise RMB.",
        default_text: "S",
    },
    ControlMeta {
        key: "move_left",
        aliases: &["moveleft"],
        label: "Move left / Steer left",
        about: "Strafe left on foot, or steer left in a vehicle.",
        default_text: "A",
    },
    ControlMeta {
        key: "move_right",
        aliases: &["moveright"],
        label: "Move right / Steer right",
        about: "Strafe right on foot, or steer right in a vehicle.",
        default_text: "D",
    },
    ControlMeta {
        key: "sprint",
        aliases: &["a"],
        label: "Jump / Confirm (A)",
        about: "Default game layout: jump on foot, confirm in menus, handbrake in vehicles.",
        default_text: "Shift",
    },
    ControlMeta {
        key: "jump",
        aliases: &["x"],
        label: "Melee (X)",
        about: "Default game layout: melee on foot and contextual actions.",
        default_text: "Space",
    },
    ControlMeta {
        key: "reload",
        aliases: &["b"],
        label: "Reload / Crouch / Back (B)",
        about: "Default game layout: reload, crouch on foot, and go back in menus (Classic PC binds this to Ctrl; R is puzzle drag).",
        default_text: "R",
    },
    ControlMeta {
        key: "enter_vehicle",
        aliases: &["y"],
        label: "Enter / Hijack (Y)",
        about: "Xbox Y: enter, hijack, or exit vehicles.",
        default_text: "F",
    },
    ControlMeta {
        key: "interact",
        aliases: &[],
        label: "Interact (D-pad Right)",
        about: "Context interact action (also drives D-pad Right).",
        default_text: "E",
    },
    ControlMeta {
        key: "weapon_wheel",
        aliases: &["lb"],
        label: "Weapon wheel (LB)",
        about: "Left bumper: hold to open the weapon/item wheel.",
        default_text: "Tab",
    },
    ControlMeta {
        key: "cover",
        aliases: &["rb"],
        label: "Cover / Next inventory (RB)",
        about: "Take cover on foot, switch inventory panels while holding the wheel key, fire from vehicles.",
        default_text: "Q",
    },
    ControlMeta {
        key: "crouch",
        aliases: &["ls"],
        label: "Sprint / Horn (LS)",
        about: "Default game layout: sprint on foot, horn in vehicles.",
        default_text: "Ctrl",
    },
    ControlMeta {
        key: "look_behind",
        aliases: &["rs"],
        label: "Look behind (RS)",
        about: "Right stick click: look behind you. An unassigned middle click also sends this input.",
        default_text: "C",
    },
    ControlMeta {
        key: "focus",
        aliases: &[],
        label: "Focus / Special (LS+RS)",
        about: "Presses LS + RS together in one button (CapsLock, Mouse4, Mouse5, or any key).",
        default_text: "CapsLock",
    },
    ControlMeta {
        key: "menu",
        aliases: &["start"],
        label: "Pause / Menu (Start)",
        about: "Open the pause menu.",
        default_text: "Esc",
    },
    ControlMeta {
        key: "view",
        aliases: &["back", "select"],
        label: "Camera / View (Back)",
        about: "Cycle camera distance or view mode.",
        default_text: "V",
    },
    ControlMeta {
        key: "dpad_up",
        aliases: &["dpadup"],
        label: "D-pad Up (Phone)",
        about: "D-pad Up: phone / menu up.",
        default_text: "Up",
    },
    ControlMeta {
        key: "dpad_down",
        aliases: &["dpaddown"],
        label: "D-pad Down",
        about: "D-pad Down: character switch / menu down.",
        default_text: "Down",
    },
    ControlMeta {
        key: "dpad_left",
        aliases: &["dpadleft"],
        label: "D-pad Left",
        about: "D-pad Left: context action / menu left.",
        default_text: "Left",
    },
    ControlMeta {
        key: "dpad_right",
        aliases: &["dpadright"],
        label: "D-pad Right",
        about: "D-pad Right: interact / menu right.",
        default_text: "Right",
    },
    ControlMeta {
        key: "shoot_key",
        aliases: &["rt"],
        label: "Shoot fallback (RT)",
        about: "Keyboard fallback for Right Trigger (LMB always fires/accelerates).",
        default_text: "X",
    },
    ControlMeta {
        key: "aim_key",
        aliases: &["lt"],
        label: "Aim fallback (LT)",
        about: "Keyboard fallback for Left Trigger (RMB always aims/brakes).",
        default_text: "Z",
    },
    ControlMeta {
        key: "handbrake",
        aliases: &[],
        label: "Driving handbrake (A)",
        about: "Vehicle handbrake when keyboard_driving=1 (yields to X in Cinematic Camera for Auto Drive).",
        default_text: "Space",
    },
    ControlMeta {
        key: "right_stick_mouse",
        aliases: &["rightstickmouse"],
        label: "Mouse -> Right stick",
        about: "Hold under LARP_MOUSE_CAMERA=direct to steer the 360-degree Right Stick with mouse (minigames).",
        default_text: "Alt",
    },
    ControlMeta {
        key: "analog_trigger_toggle",
        aliases: &["analogtriggertoggle"],
        label: "Analog triggers toggle",
        about: "Toggles partial LT/RT mode (Wheel or Up/Down: RT, Shift+Wheel or Left/Right: LT) for RPM and drill minigames.",
        default_text: "F11",
    },
    ControlMeta {
        key: "right_stick_up",
        aliases: &["rightstickup"],
        label: "Right Stick Up",
        about: "Right stick up while the mouse is idle (camera, minigames). Mouse & keyboard mode only.",
        default_text: "I",
    },
    ControlMeta {
        key: "right_stick_down",
        aliases: &["rightstickdown"],
        label: "Right Stick Down",
        about: "Right stick down while the mouse is idle (camera, minigames). Mouse & keyboard mode only.",
        default_text: "K",
    },
    ControlMeta {
        key: "right_stick_left",
        aliases: &["rightstickleft"],
        label: "Right Stick Left",
        about: "Right stick left while the mouse is idle (camera, minigames). Mouse & keyboard mode only.",
        default_text: "J",
    },
    ControlMeta {
        key: "right_stick_right",
        aliases: &["rightstickright"],
        label: "Right Stick Right",
        about: "Right stick right while the mouse is idle (camera, minigames). Mouse & keyboard mode only.",
        default_text: "L",
    },
    ControlMeta {
        key: "walk",
        aliases: &[],
        label: "Walk (hold)",
        about: "Hold to walk slowly: the left stick is shortened to walk_scale (LARP_WALK_SCALE, 0.4). Unbound unless set here or by LARP_WALK_KEY.",
        default_text: "none",
    },
    ControlMeta {
        key: "soft_trigger",
        aliases: &["softtrigger"],
        label: "Soft Trigger (hold)",
        about: "Hold to scale LT/RT to soft_trigger_scale (0.45 by default) for partial-trigger minigames. Unbound unless set here or in controls.ini.",
        default_text: "none",
    },
    ControlMeta {
        key: "horn",
        aliases: &[],
        label: "Horn (in vehicle)",
        about: "Hold to sound the horn while driving (presses LS; needs keyboard_driving). Replaces that key's on-foot action in a vehicle. Unbound by default.",
        default_text: "none",
    },
    ControlMeta {
        key: "radio_wheel",
        aliases: &[],
        label: "Radio / vehicle menu (in vehicle)",
        about: "While driving (keyboard_driving): D-pad Left, which is radio on foot and the indicator / vehicle menu at the wheel. Replaces that key's on-foot action in a vehicle, except while the weapon wheel key is held (Tab + Q switches its panel). Unbound by default.",
        default_text: "none",
    },
    ControlMeta {
        key: "headlights",
        aliases: &[],
        label: "Headlights (in vehicle)",
        about: "While driving (keyboard_driving): toggles headlights (presses X; also duck if held). Replaces that key's on-foot action in a vehicle. Unbound by default.",
        default_text: "none",
    },
    ControlMeta {
        key: "left_stick_drag",
        aliases: &[],
        label: "Puzzle drag: left stick (hold)",
        about: "For left-stick puzzles, hold the binding and move the mouse. Releasing it centers the stick. Classic PC uses Mouse4.",
        default_text: "none",
    },
    ControlMeta {
        key: "right_stick_drag",
        aliases: &[],
        label: "Puzzle drag: right stick (R icon)",
        about: "When a puzzle shows the R stick icon, hold R or Mouse5 and move the mouse. Releasing it centers the stick. The binding can be changed here.",
        default_text: "none",
    },
    ControlMeta {
        key: "flight_throttle_up",
        aliases: &["flightthrottleup"],
        label: "Aircraft: throttle up / climb",
        about: "Pilot seat only: plane throttle, helicopter climb (Right Trigger). Replaces the key's normal action while flying. Unbound by default (Classic PC profile: W, Num+).",
        default_text: "none",
    },
    ControlMeta {
        key: "flight_throttle_down",
        aliases: &["flightthrottledown"],
        label: "Aircraft: throttle down / descend",
        about: "Pilot seat only: plane brake / reverse, helicopter descend (Left Trigger). Unbound by default (Classic PC profile: S, Num-).",
        default_text: "none",
    },
    ControlMeta {
        key: "flight_yaw_left",
        aliases: &["flightyawleft"],
        label: "Aircraft: yaw left (X)",
        about: "Pilot seat only: yaw / rudder left (sends X, the game's aircraft scheme). Unbound by default (Classic PC profile: A, Num7).",
        default_text: "none",
    },
    ControlMeta {
        key: "flight_yaw_right",
        aliases: &["flightyawright"],
        label: "Aircraft: yaw right (B)",
        about: "Pilot seat only: yaw / rudder right (sends B, the game's aircraft scheme). Unbound by default (Classic PC profile: D, Num9).",
        default_text: "none",
    },
    ControlMeta {
        key: "flight_pitch_down",
        aliases: &["flightpitchdown"],
        label: "Aircraft: pitch forward (nose down)",
        about: "Pilot seat only: left stick forward. Unbound by default (Classic PC profile: Num8, I).",
        default_text: "none",
    },
    ControlMeta {
        key: "flight_pitch_up",
        aliases: &["flightpitchup"],
        label: "Aircraft: pitch back (nose up)",
        about: "Pilot seat only: left stick back (lift off / climb). Unbound by default (Classic PC profile: Num5, K).",
        default_text: "none",
    },
    ControlMeta {
        key: "flight_roll_left",
        aliases: &["flightrollleft"],
        label: "Aircraft: roll left",
        about: "Pilot seat only: left stick left. Unbound by default (Classic PC profile: Num4, J).",
        default_text: "none",
    },
    ControlMeta {
        key: "flight_roll_right",
        aliases: &["flightrollright"],
        label: "Aircraft: roll right",
        about: "Pilot seat only: left stick right. Unbound by default (Classic PC profile: Num6, L).",
        default_text: "none",
    },
    ControlMeta {
        key: "flight_fire",
        aliases: &["flightfire"],
        label: "Aircraft: fire (RB)",
        about: "Pilot seat only: fire the aircraft's weapons (sends RB, the game's aircraft scheme). Unbound by default (Classic PC profile: Space, Num0).",
        default_text: "none",
    },
    ControlMeta {
        key: "flight_gear",
        aliases: &["flightgear"],
        label: "Aircraft: landing gear (L3)",
        about: "Pilot seat only: landing gear (sends Left Stick click). Unbound by default (Classic PC profile: G).",
        default_text: "none",
    },
];

/// The keys that fly an aircraft from the pilot's seat (`flight_*`,
/// `flight_gear` in `controls.ini`). All unbound by default (the Modern PC
/// profile): mouse & keyboard then flies as before, through the on-foot keys.
#[derive(Clone, Debug, Default, PartialEq)]
struct FlightBinds {
    throttle_up: Vec<u8>,
    throttle_down: Vec<u8>,
    yaw_left: Vec<u8>,
    yaw_right: Vec<u8>,
    pitch_down: Vec<u8>,
    pitch_up: Vec<u8>,
    roll_left: Vec<u8>,
    roll_right: Vec<u8>,
    fire: Vec<u8>,
    gear: Vec<u8>,
}

impl FlightBinds {
    fn all(&self) -> impl Iterator<Item = u8> + '_ {
        [
            &self.throttle_up,
            &self.throttle_down,
            &self.yaw_left,
            &self.yaw_right,
            &self.pitch_down,
            &self.pitch_up,
            &self.roll_left,
            &self.roll_right,
            &self.fire,
            &self.gear,
        ]
        .into_iter()
        .flatten()
        .copied()
    }

    /// Any flight key is bound: only then is the pilot's seat read and flown.
    fn any(&self) -> bool {
        self.all().next().is_some()
    }

    fn claims(&self, vk: u8) -> bool {
        self.all().any(|k| k == vk)
    }
}

const MB_LEFT: u32 = 1 << 0;
const MB_RIGHT: u32 = 1 << 1;
const MB_MIDDLE: u32 = 1 << 2;
const MB_X1: u32 = 1 << 3;
const MB_X2: u32 = 1 << 4;

#[derive(Clone, Debug, PartialEq)]
struct Bindings {
    // Map of virtual key code -> button bit
    buttons: Vec<(u8, u32)>,
    /// Keys or side mouse buttons that press LS + RS simultaneously (Focus / Special).
    focus_vks: Vec<u8>,
    left_trigger_vk: u8,
    right_trigger_vk: u8,
    move_up: Vec<u8>,
    move_down: Vec<u8>,
    move_left: Vec<u8>,
    move_right: Vec<u8>,
    /// Vehicle handbrake key when `keyboard_driving = 1` (default Space -> Xbox A,
    /// yielding back to Xbox X in Cinematic Camera so holding Space enables Auto Drive).
    handbrake_vk: u8,
    /// Modifier held under `LARP_MOUSE_CAMERA=direct` to steer the analog Right Stick
    /// with the mouse (carjacking, lockpicking, fishing; default Alt).
    right_stick_mouse_vk: u8,
    analog_toggle_vk: u8,
    /// Keyboard fallback for the right stick (default I/K/J/L).
    right_stick_up: Vec<u8>,
    right_stick_down: Vec<u8>,
    right_stick_left: Vec<u8>,
    right_stick_right: Vec<u8>,
    /// Held: walk (the left stick shortened to `walk_scale`). None unless
    /// `walk` in controls.ini or `LARP_WALK_KEY` names keys.
    walk_vks: Vec<u8>,
    /// Held: scales active LT/RT to `soft_trigger_scale` for partial-trigger
    /// minigames (#5553). None unless `soft_trigger` in `controls.ini` names keys.
    soft_trigger_vks: Vec<u8>,
    /// Held while driving (`keyboard_driving`): sounds the horn (presses LS). None by default.
    horn_vks: Vec<u8>,
    /// Held while driving: radio / vehicle menu (presses D-pad Left). None by default.
    radio_vks: Vec<u8>,
    /// Held while driving: headlights (presses X). None by default.
    headlights_vks: Vec<u8>,
    /// Held: the mouse places the left / right stick (puzzle drag). None by default.
    left_drag_vks: Vec<u8>,
    right_drag_vks: Vec<u8>,
    /// Pilot-seat keys. None by default.
    flight: FlightBinds,
}

fn parse_vk(name: &str) -> Option<u8> {
    let s = name.trim().to_ascii_uppercase();
    if s.len() == 1 {
        let b = s.as_bytes()[0];
        if b.is_ascii_alphanumeric() {
            return Some(b);
        }
    }
    if let Some(hex) = s.strip_prefix("0X") {
        if let Ok(v) = u8::from_str_radix(hex, 16) {
            return Some(v);
        }
    }
    match s.as_str() {
        "MOUSE1" | "LMB" | "LEFTMOUSE" => Some(0x01),
        "MOUSE2" | "RMB" | "RIGHTMOUSE" => Some(0x02),
        "MOUSE3" | "MMB" => Some(0x04),
        "MOUSE4" | "XBUTTON1" => Some(0x05),
        "MOUSE5" | "XBUTTON2" => Some(0x06),
        "SPACE" | "SPACEBAR" => Some(0x20),
        "SHIFT" => Some(0x10),
        "LSHIFT" | "LEFT_SHIFT" | "LEFTSHIFT" => Some(0xA0),
        "RSHIFT" | "RIGHT_SHIFT" | "RIGHTSHIFT" => Some(0xA1),
        "CTRL" | "CNTRL" | "CONTROL" => Some(0x11),
        "LCTRL" | "LCONTROL" | "LEFT_CTRL" | "LEFTCTRL" => Some(0xA2),
        "RCTRL" | "RCONTROL" | "RIGHT_CTRL" | "RIGHTCTRL" => Some(0xA3),
        "ALT" | "MENU" => Some(0x12),
        "LALT" | "LMENU" | "LEFT_ALT" | "LEFTALT" => Some(0xA4),
        "RALT" | "RMENU" | "RIGHT_ALT" | "RIGHTALT" => Some(0xA5),
        "TAB" => Some(0x09),
        "ENTER" | "RETURN" => Some(0x0D),
        "ESC" | "ESCAPE" => Some(0x1B),
        "BACKSPACE" | "BACK" => Some(0x08),
        "UP" | "ARROW_UP" => Some(0x26),
        "DOWN" | "ARROW_DOWN" => Some(0x28),
        "LEFT" | "ARROW_LEFT" => Some(0x25),
        "RIGHT" | "ARROW_RIGHT" => Some(0x27),
        "CAPSLOCK" | "CAPS" => Some(0x14),
        "INSERT" | "INS" => Some(0x2D),
        "DELETE" | "DEL" => Some(0x2E),
        "HOME" => Some(0x24),
        "END" => Some(0x23),
        "PAGEUP" | "PGUP" => Some(0x21),
        "PAGEDOWN" | "PGDN" => Some(0x22),
        "F1" => Some(0x70),
        "F2" => Some(0x71),
        "F3" => Some(0x72),
        "F4" => Some(0x73),
        "F5" => Some(0x74),
        "F6" => Some(0x75),
        "F7" => Some(0x76),
        "F8" => Some(0x77),
        "F9" => Some(0x78),
        "F10" => Some(0x79),
        "F11" => Some(0x7A),
        "F12" => Some(0x7B),
        "NUM0" | "NUMPAD0" => Some(0x60),
        "NUM1" | "NUMPAD1" => Some(0x61),
        "NUM2" | "NUMPAD2" => Some(0x62),
        "NUM3" | "NUMPAD3" => Some(0x63),
        "NUM4" | "NUMPAD4" => Some(0x64),
        "NUM5" | "NUMPAD5" => Some(0x65),
        "NUM6" | "NUMPAD6" => Some(0x66),
        "NUM7" | "NUMPAD7" => Some(0x67),
        "NUM8" | "NUMPAD8" => Some(0x68),
        "NUM9" | "NUMPAD9" => Some(0x69),
        "NUMMULTIPLY" | "NUMPADMULTIPLY" | "NUM*" => Some(0x6A),
        "NUMADD" | "NUMPADADD" | "NUMPLUS" | "NUM+" => Some(0x6B),
        "NUMSUBTRACT" | "NUMPADSUBTRACT" | "NUMMINUS" | "NUM-" => Some(0x6D),
        "NUMDECIMAL" | "NUMPADDECIMAL" | "NUM." => Some(0x6E),
        "NUMDIVIDE" | "NUMPADDIVIDE" | "NUM/" => Some(0x6F),
        "MINUS" | "-" => Some(0xBD),
        "EQUALS" | "PLUS" | "=" => Some(0xBB),
        "COMMA" | "," => Some(0xBC),
        "PERIOD" | "DOT" | "." => Some(0xBE),
        "SLASH" | "/" => Some(0xBF),
        "SEMICOLON" | ";" => Some(0xBA),
        "LBRACKET" | "[" => Some(0xDB),
        "RBRACKET" | "]" => Some(0xDD),
        "BACKSLASH" | "\\" => Some(0xDC),
        "GRAVE" | "TILDE" | "`" => Some(0xC0),
        "QUOTE" | "'" => Some(0xDE),
        _ => None,
    }
}

fn vk_name(vk: u8) -> String {
    if vk.is_ascii_uppercase() || vk.is_ascii_digit() {
        return (vk as char).to_string();
    }
    match vk {
        0x01 => "Mouse1".to_owned(),
        0x02 => "Mouse2".to_owned(),
        0x04 => "Mouse3".to_owned(),
        0x05 => "Mouse4".to_owned(),
        0x06 => "Mouse5".to_owned(),
        0x20 => "Space".to_owned(),
        0x10 => "Shift".to_owned(),
        0xA0 => "LShift".to_owned(),
        0xA1 => "RShift".to_owned(),
        0x11 => "Ctrl".to_owned(),
        0xA2 => "LCtrl".to_owned(),
        0xA3 => "RCtrl".to_owned(),
        0x12 => "Alt".to_owned(),
        0xA4 => "LAlt".to_owned(),
        0xA5 => "RAlt".to_owned(),
        0x09 => "Tab".to_owned(),
        0x0D => "Enter".to_owned(),
        0x1B => "Esc".to_owned(),
        0x08 => "Backspace".to_owned(),
        0x26 => "Up".to_owned(),
        0x28 => "Down".to_owned(),
        0x25 => "Left".to_owned(),
        0x27 => "Right".to_owned(),
        0x14 => "CapsLock".to_owned(),
        0x2D => "Insert".to_owned(),
        0x2E => "Delete".to_owned(),
        0x24 => "Home".to_owned(),
        0x23 => "End".to_owned(),
        0x21 => "PageUp".to_owned(),
        0x22 => "PageDown".to_owned(),
        0x70..=0x7B => format!("F{}", vk - 0x70 + 1),
        0x60..=0x69 => format!("Num{}", vk - 0x60),
        0x6A => "NumMultiply".to_owned(),
        0x6B => "NumAdd".to_owned(),
        0x6D => "NumSubtract".to_owned(),
        0x6E => "NumDecimal".to_owned(),
        0x6F => "NumDivide".to_owned(),
        0xBD => "Minus".to_owned(),
        0xBB => "Equals".to_owned(),
        0xBC => "Comma".to_owned(),
        0xBE => "Period".to_owned(),
        0xBF => "Slash".to_owned(),
        0xBA => "Semicolon".to_owned(),
        0xDB => "LBracket".to_owned(),
        0xDD => "RBracket".to_owned(),
        0xDC => "Backslash".to_owned(),
        0xC0 => "Grave".to_owned(),
        0xDE => "Quote".to_owned(),
        other => format!("0x{other:02X}"),
    }
}

/// The character a US layout prints on each punctuation key [`vk_name`]
/// names: its names describe these characters.
const US_KEY_CHARS: &[(u8, char)] = &[
    (0xBA, ';'),
    (0xBB, '='),
    (0xBC, ','),
    (0xBD, '-'),
    (0xBE, '.'),
    (0xBF, '/'),
    (0xC0, '`'),
    (0xDB, '['),
    (0xDC, '\\'),
    (0xDD, ']'),
    (0xDE, '\''),
];

/// The extra key beside left Shift on ISO keyboards (`<` on a German one).
const VK_OEM_102: u8 = 0xE2;

/// A key's name as the F10 menu shows it: [`vk_name`], except for a
/// punctuation key whose character on the active layout (`layout_char`) is
/// not the one the name describes (`ö` for `Grave` on a German layout).
/// The files keep [`vk_name`]'s name, whatever the layout.
fn key_label(vk: u8, layout_char: Option<char>) -> String {
    let us_char = US_KEY_CHARS
        .iter()
        .find(|&&(k, _)| k == vk)
        .map(|&(_, c)| c);
    match layout_char {
        Some(c)
            if (us_char.is_some() || vk == VK_OEM_102)
                && Some(c) != us_char
                && !c.is_whitespace()
                && !c.is_control() =>
        {
            // As key caps print letters (`Ö`); `ß` has no one-letter capital.
            let mut upper = c.to_uppercase();
            match (upper.next(), upper.next()) {
                (Some(u), None) => u.to_string(),
                _ => c.to_string(),
            }
        }
        _ => vk_name(vk),
    }
}

/// The character the foreground window's keyboard layout puts on a
/// punctuation key, if it has one. Layouts are per thread, and the one the
/// player switches is the game window's, not this thread's.
#[cfg(windows)]
fn layout_char(vk: u8) -> Option<char> {
    use windows_sys::Win32::UI::Input::KeyboardAndMouse::{
        GetKeyboardLayout, MAPVK_VK_TO_CHAR, MapVirtualKeyExW,
    };
    use windows_sys::Win32::UI::WindowsAndMessaging::{
        GetForegroundWindow, GetWindowThreadProcessId,
    };
    if vk != VK_OEM_102 && !US_KEY_CHARS.iter().any(|&(k, _)| k == vk) {
        return None;
    }
    // SAFETY: plain queries. No foreground window gives thread 0, which
    // GetKeyboardLayout reads as this thread. The top bit of the result
    // marks a dead key (`´`, `^`); the character is in the low word.
    let mapped = unsafe {
        let thread = GetWindowThreadProcessId(GetForegroundWindow(), std::ptr::null_mut());
        MapVirtualKeyExW(u32::from(vk), MAPVK_VK_TO_CHAR, GetKeyboardLayout(thread))
    };
    char::from_u32(mapped & 0xFFFF).filter(|&c| c != '\0')
}

#[cfg(not(windows))]
fn layout_char(_vk: u8) -> Option<char> {
    None
}

/// [`key_label`] on this machine's layout.
fn shown_name(vk: u8) -> String {
    #[cfg(test)]
    if let Some(layout) = TEST_LAYOUT.with(std::cell::Cell::get) {
        return key_label(vk, layout(vk));
    }
    key_label(vk, layout_char(vk))
}

#[cfg(test)]
thread_local! {
    /// A keyboard layout for tests, in place of this machine's.
    static TEST_LAYOUT: std::cell::Cell<Option<fn(u8) -> Option<char>>> =
        const { std::cell::Cell::new(None) };
}

/// A key name from `controls.ini` (`Grave`) as the F10 menu shows it on
/// this machine's layout (`Ö`).
pub(crate) fn shown_key(name: &str) -> String {
    parse_vk(name).map_or_else(|| name.to_owned(), shown_name)
}

fn normalize_rebind_vk(vk: u8) -> u8 {
    match vk {
        0xA0 | 0xA1 => 0x10, // LShift / RShift -> Shift
        0xA2 | 0xA3 => 0x11, // LCtrl / RCtrl -> Ctrl
        0xA4 | 0xA5 => 0x12, // LAlt / RAlt -> Alt
        other => other,
    }
}

pub(crate) fn parse_ini_text(text: &str) -> HashMap<String, String> {
    let mut custom = HashMap::new();
    for line in text.trim_start_matches('\u{FEFF}').lines() {
        let t = line.split([';', '#']).next().unwrap_or("").trim();
        if t.is_empty() || t.starts_with('[') {
            continue;
        }
        if let Some((k, v)) = t.split_once('=') {
            let key = k.trim().trim_start_matches('\u{FEFF}').to_ascii_lowercase();
            let val = v.trim().to_owned();
            if !key.is_empty() && !val.is_empty() {
                custom.insert(key, val);
            }
        }
    }
    custom
}

/// The text of the `controls.ini` at `path`, or none when it cannot be read:
/// UTF-16 by its byte order mark (LE or BE), else UTF-8 with any byte that
/// is not (a code page's accented letter in a comment) replaced. The keys
/// and values are ASCII, so no binding is lost to the encoding.
fn read_controls(path: &Path) -> Option<String> {
    std::fs::read(path)
        .ok()
        .map(|bytes| decode_controls(&bytes))
}

/// A `controls.ini`'s bytes as text, as [`read_controls`] decodes them.
pub(crate) fn decode_controls(bytes: &[u8]) -> String {
    let utf16 = |rest: &[u8], word: fn([u8; 2]) -> u16| {
        let words = rest.chunks_exact(2).map(|c| word([c[0], c[1]]));
        char::decode_utf16(words)
            .map(|c| c.unwrap_or('\u{FFFD}'))
            .collect()
    };
    match bytes {
        [0xFF, 0xFE, rest @ ..] => utf16(rest, u16::from_le_bytes),
        [0xFE, 0xFF, rest @ ..] => utf16(rest, u16::from_be_bytes),
        _ => String::from_utf8_lossy(bytes).into_owned(),
    }
}

fn key_held(keys: &[KeyState], vk: u8) -> bool {
    keys.iter().any(|k| key_matches(k.virtual_key, vk))
}

fn key_matches(key: u8, vk: u8) -> bool {
    // `gameinput::host::keys()` intentionally omits generic VK_SHIFT/CONTROL/MENU
    // (0x10..=0x12) and reports left/right virtual keys (0xA0..=0xA5) instead.
    match vk {
        0x10 => matches!(key, 0x10 | 0xA0 | 0xA1),
        0x11 => matches!(key, 0x11 | 0xA2 | 0xA3),
        0x12 => matches!(key, 0x12 | 0xA4 | 0xA5),
        _ => key == vk,
    }
}

struct LiveStore {
    path: PathBuf,
    loaded_from_disk: bool,
    raw_text: String,
    entries: HashMap<String, String>,
    bindings: Arc<Bindings>,
    sens: f32,
    invert_y: bool,
    wheel_invert: bool,
    vehicle_auto_center: AutoCenterMode,
    keyboard_driving: bool,
    enabled: bool,
    profile: Profile,
}

/// The places a `controls.ini` is looked for, in order: `searched` (the
/// environment's, the Larp folder's, the folder of `larp.exe`, the working
/// folder), then the folder of the title's `settings.ini` (its data folder,
/// by `LARP_DATA_DIR` or in the user's folder), each place once (the folder
/// of `larp.exe` is often the working folder).
/// The first of `candidates` that can be read, with its text (an empty
/// file counts: it is the user's, and says "no custom keys"); and the
/// places tried, in order, up to and with it.
fn first_controls(candidates: &[PathBuf]) -> (Option<(PathBuf, String)>, Vec<String>) {
    let mut tried = Vec::new();
    for path in candidates {
        tried.push(path.display().to_string());
        if let Some(text) = read_controls(path) {
            return (Some((path.clone(), text)), tried);
        }
    }
    (None, tried)
}

fn controls_candidates(mut searched: Vec<PathBuf>, settings: &std::path::Path) -> Vec<PathBuf> {
    if let Some(dir) = settings.parent().filter(|d| !d.as_os_str().is_empty()) {
        searched.push(dir.join("controls.ini"));
    }
    let mut seen = std::collections::HashSet::new();
    searched.retain(|p| seen.insert(place_key(p)));
    searched
}

/// What makes two candidate paths one place on Windows: its paths ignore
/// case and take either slash, so `C:\Games\Larp` and `c:/games/larp` name
/// the same folder.
fn place_key(path: &std::path::Path) -> String {
    path.to_string_lossy().replace('/', "\\").to_lowercase()
}

fn default_controls_save_path() -> PathBuf {
    // Spaces and cmd's quotes trimmed, as for the folder variables.
    if let Some(explicit) = larp_core::config::env_path("LARP_CONTROLS_INI") {
        return explicit;
    }
    if let Ok(exe) = std::env::current_exe() {
        if let Some(bin) = exe.parent() {
            if bin
                .file_name()
                .is_some_and(|n| n.eq_ignore_ascii_case("bin"))
                && let Some(root) = bin.parent()
            {
                return root.join("controls.ini");
            }
            return bin.join("controls.ini");
        }
    }
    PathBuf::from("controls.ini")
}

/// The walk keys: `walk` in controls.ini, else `LARP_WALK_KEY`, else none.
fn walk_keys(custom: &HashMap<String, String>) -> Vec<u8> {
    let raw = custom
        .get("walk")
        .cloned()
        .or_else(|| std::env::var("LARP_WALK_KEY").ok())
        .unwrap_or_default();
    let trimmed = raw.trim();
    if trimmed.is_empty()
        || trimmed.eq_ignore_ascii_case("none")
        || trimmed.eq_ignore_ascii_case("unbound")
    {
        return Vec::new();
    }
    let mut out = Vec::new();
    for part in trimmed.split(',') {
        if let Some(vk) = parse_vk(part.trim())
            && !out.contains(&vk)
        {
            out.push(vk);
        }
    }
    out
}

/// `Some([])` is explicitly unbound; `None` uses the built-in binding.
fn configured_keys<'a>(
    custom: &HashMap<String, String>,
    names: impl IntoIterator<Item = &'a str>,
) -> Option<Vec<u8>> {
    for name in names {
        if let Some(raw) = custom.get(name) {
            let trimmed = raw.trim();
            let analog = matches!(name, "analog_trigger_toggle" | "analogtriggertoggle");
            if trimmed.eq_ignore_ascii_case("none") || trimmed.eq_ignore_ascii_case("unbound")
                || (analog && trimmed.eq_ignore_ascii_case("off"))
            {
                return Some(Vec::new());
            }
            // A key named twice counts once.
            let mut parsed = Vec::new();
            for vk in trimmed.split(',').filter_map(|part| parse_vk(part.trim())) {
                if !parsed.contains(&vk) {
                    parsed.push(vk);
                    if analog {
                        break; // One toggle key, also for F10 display and export.
                    }
                }
            }
            if !parsed.is_empty() {
                return Some(parsed);
            }
        }
    }
    None
}

fn build_bindings(custom: &HashMap<String, String>) -> Bindings {
    let configured = |key: &str| match CONTROLS.iter().find(|meta| meta.key == key) {
        Some(meta) => configured_keys(custom, meta.binding_names()),
        None => configured_keys(custom, [key]),
    };
    let key_for = |key: &str, default: u8| configured(key).unwrap_or_else(|| vec![default]);

    // Supports both larp controls.ini names (sprint, jump, enter_vehicle, ...)
    // and Darner bindings.ini names (A, X, Y, B, LB, RB, LS, RS, Menu, View, DpadUp, MoveUp, ...),
    // including comma-separated multi-key binds (e.g. `A = Shift, Enter`).
    let mut buttons: Vec<(u8, u32)> = Vec::new();
    let mut push_bind = |key: &str, default: u8, bit: u32| {
        for vk in key_for(key, default) {
            buttons.push((vk, bit));
        }
    };
    push_bind("menu", 0x1B, MENU);
    push_bind("pause", b'P', MENU);
    push_bind("view", b'V', VIEW);
    // Keep Modern's built-in M -> Menu default. Only an explicitly bound
    // `map` key is routed to View; `none` / `unbound` emit no key.
    let map_has_explicit_keys = custom
        .get("map")
        .is_some_and(|raw| raw.split(',').any(|part| parse_vk(part.trim()).is_some()));
    let map_bit = if map_has_explicit_keys { VIEW } else { MENU };
    push_bind("map", b'M', map_bit);
    push_bind("sprint", 0x10, A);
    push_bind("confirm", 0x0D, A);
    push_bind("jump", 0x20, X);
    push_bind("reload", b'R', B);
    push_bind("cancel", 0x08, B);
    push_bind("enter_vehicle", b'F', Y);
    push_bind("interact", b'E', RIGHT);
    push_bind("weapon_wheel", 0x09, LEFT_SHOULDER);
    push_bind("cover", b'Q', RIGHT_SHOULDER);
    push_bind("crouch", 0x11, LEFT_STICK);
    push_bind("look_behind", b'C', RIGHT_STICK);
    push_bind("dpad_up", 0x26, UP);
    push_bind("dpad_down", 0x28, DOWN);
    push_bind("dpad_left", 0x25, LEFT);
    push_bind("dpad_right", 0x27, RIGHT);
    // `melee`: more keys for X beside jump's, none by default.
    for vk in key_for("melee", 0) {
        if vk != 0 {
            buttons.push((vk, X));
        }
    }
    buttons.push((b'1', UP));
    buttons.push((b'2', DOWN));
    buttons.push((b'3', LEFT));
    buttons.push((b'4', RIGHT));

    let single_key = |key: &str, default: u8| {
        configured(key).map_or(default, |keys| keys.first().copied().unwrap_or(0))
    };

    // Keys that are unbound unless the file names them.
    let optional_keys = |key: &str| -> Vec<u8> {
        configured(key)
            .unwrap_or_default()
            .into_iter()
            .filter(|&vk| vk != 0)
            .collect()
    };

    Bindings {
        buttons,
        focus_vks: key_for("focus", 0x14),
        left_trigger_vk: single_key("aim_key", b'Z'),
        right_trigger_vk: single_key("shoot_key", b'X'),
        move_up: key_for("move_up", b'W'),
        move_down: key_for("move_down", b'S'),
        move_left: key_for("move_left", b'A'),
        move_right: key_for("move_right", b'D'),
        handbrake_vk: single_key("handbrake", 0x20),
        right_stick_mouse_vk: single_key("right_stick_mouse", 0x12),
        analog_toggle_vk: single_key("analog_trigger_toggle", DEFAULT_ANALOG_TRIGGER_TOGGLE_VK),
        right_stick_up: key_for("right_stick_up", b'I'),
        right_stick_down: key_for("right_stick_down", b'K'),
        right_stick_left: key_for("right_stick_left", b'J'),
        right_stick_right: key_for("right_stick_right", b'L'),
        walk_vks: walk_keys(custom),
        soft_trigger_vks: optional_keys("soft_trigger"),
        horn_vks: optional_keys("horn"),
        radio_vks: optional_keys("radio_wheel"),
        headlights_vks: optional_keys("headlights"),
        left_drag_vks: optional_keys("left_stick_drag"),
        right_drag_vks: optional_keys("right_stick_drag"),
        flight: FlightBinds {
            throttle_up: optional_keys("flight_throttle_up"),
            throttle_down: optional_keys("flight_throttle_down"),
            yaw_left: optional_keys("flight_yaw_left"),
            yaw_right: optional_keys("flight_yaw_right"),
            pitch_down: optional_keys("flight_pitch_down"),
            pitch_up: optional_keys("flight_pitch_up"),
            roll_left: optional_keys("flight_roll_left"),
            roll_right: optional_keys("flight_roll_right"),
            fire: optional_keys("flight_fire"),
            gear: optional_keys("flight_gear"),
        },
    }
}

/// Updates `key = value` inside an INI text in place while preserving comments,
/// sections, and unrelated lines. Removes duplicate `aliases` so old alias keys
/// cannot shadow a newly edited value.
fn upsert_ini_key(text: &str, key: &str, aliases: &[&str], value: &str) -> String {
    let matches_target = |k: &str| -> bool {
        k.eq_ignore_ascii_case(key) || aliases.iter().any(|a| k.eq_ignore_ascii_case(a))
    };
    let eol = if text.contains("\r\n") { "\r\n" } else { "\n" };
    let mut out_lines: Vec<String> = Vec::new();
    let mut replaced = false;
    for raw_line in text.trim_start_matches('\u{FEFF}').lines() {
        let trimmed = raw_line.trim();
        let code = trimmed.split([';', '#']).next().unwrap_or("").trim();
        if !code.is_empty()
            && !code.starts_with('[')
            && let Some((lhs, _)) = code.split_once('=')
            && matches_target(lhs.trim())
        {
            if !replaced {
                out_lines.push(format!("{key} = {value}"));
                replaced = true;
            }
            continue;
        }
        out_lines.push(raw_line.to_owned());
    }
    if !replaced {
        if out_lines.is_empty() {
            out_lines.push("# Mouse & Keyboard controls for larp (editable live via F10 -> Controls)".to_owned());
        }
        out_lines.push(format!("{key} = {value}"));
    }
    let mut joined = out_lines.join(eol);
    joined.push_str(eol);
    if text.starts_with('\u{FEFF}') {
        joined.insert(0, '\u{FEFF}');
    }
    joined
}

/// Publish a complete first save without replacing a file the store never read.
#[cfg(windows)]
fn publish_new(tmp: &Path, path: &Path) -> std::io::Result<()> {
    use std::os::windows::ffi::OsStrExt;
    use windows_sys::Win32::Storage::FileSystem::MoveFileW;

    // canonicalize supplies the extended-length prefix for long Windows paths.
    let from = tmp.canonicalize()?;
    let to = from.with_file_name(path.file_name().ok_or(std::io::ErrorKind::InvalidInput)?);
    let wide = |p: &Path| p.as_os_str().encode_wide().chain(std::iter::once(0)).collect::<Vec<_>>();
    let (from, to) = (wide(&from), wide(&to));
    // SAFETY: both buffers are NUL-terminated and live for the duration of the call.
    if unsafe { MoveFileW(from.as_ptr(), to.as_ptr()) } == 0 {
        return Err(std::io::Error::last_os_error());
    }
    Ok(())
}

#[cfg(not(windows))]
fn publish_new(tmp: &Path, path: &Path) -> std::io::Result<()> {
    std::fs::hard_link(tmp, path)
}

fn save_atomic(path: &Path, text: &str, can_replace: bool) -> std::io::Result<()> {
    if let Some(parent) = path.parent()
        && !parent.as_os_str().is_empty()
    {
        std::fs::create_dir_all(parent)?;
    }
    let mut attempt = 0;
    let (tmp, mut file) = loop {
        let mut name = path.as_os_str().to_owned();
        name.push(format!(".{}.{attempt}.new", std::process::id()));
        let tmp = PathBuf::from(name);
        match std::fs::File::create_new(&tmp) {
            Ok(file) => break (tmp, file),
            Err(e) if e.kind() == std::io::ErrorKind::AlreadyExists => attempt += 1,
            Err(e) => return Err(e),
        }
    };
    let written = std::io::Write::write_all(&mut file, text.as_bytes());
    drop(file);
    let result = written.and_then(|()| {
        if can_replace { std::fs::rename(&tmp, path) } else { publish_new(&tmp, path) }
    });
    let _ = std::fs::remove_file(tmp);
    result
}

fn parse_soft_trigger_scale(entries: &HashMap<String, String>) -> f32 {
    entries
        .get("soft_trigger_scale")
        .and_then(|v| v.parse::<f32>().ok())
        .filter(|v| v.is_finite())
        .unwrap_or(DEFAULT_SOFT_TRIGGER_SCALE)
        .clamp(0.05, 0.95)
}

fn sync_atomics(s: &LiveStore) {
    SENS_BITS.store(s.sens.to_bits(), Ordering::Relaxed);
    INVERT_Y.store(s.invert_y, Ordering::Relaxed);
    WHEEL_INVERT.store(s.wheel_invert, Ordering::Relaxed);
    VEHICLE_AUTO_CENTER_MODE.store(s.vehicle_auto_center as u8, Ordering::Relaxed);
    crate::vehicle::set_auto_center_mode(s.vehicle_auto_center);
    KEYBOARD_DRIVING.store(s.keyboard_driving, Ordering::Relaxed);
    crate::vehicle::set_keyboard_driving(s.keyboard_driving);
    MNK_LIVE_ENABLED.store(s.enabled, Ordering::Relaxed);
    SOFT_TRIGGER_SCALE_BITS.store(parse_soft_trigger_scale(&s.entries).to_bits(), Ordering::Relaxed);
    CONFIG_REV.fetch_add(1, Ordering::Release);
    STORE_INIT.store(true, Ordering::Release);
}

fn store() -> &'static Mutex<LiveStore> {
    static STORE: OnceLock<Mutex<LiveStore>> = OnceLock::new();
    STORE.get_or_init(|| {
        let mut sens = std::env::var("LARP_MOUSE_SENS")
            .or_else(|_| std::env::var("DARNER_MOUSE_SENS"))
            .ok()
            .and_then(|s| s.trim().parse::<f32>().ok())
            .filter(|v| v.is_finite() && *v > 0.05)
            .unwrap_or(1.0);
        let mut invert_y = std::env::var("LARP_MOUSE_INVERT_Y")
            .or_else(|_| std::env::var("DARNER_MOUSE_INVERT_Y"))
            .is_ok_and(|v| v.trim() == "1");
        let mut wheel_inv = std::env::var("LARP_WHEEL_SCROLL_INVERT")
            .or_else(|_| std::env::var("DARNER_WHEEL_SCROLL_INVERT"))
            .is_ok_and(|v| v.trim() == "1");
        let mut auto_center = default_vehicle_auto_center();
        let mut enabled = controls_mode() != ControlsMode::Pad;

        let mut custom: HashMap<String, String> = HashMap::new();
        let mut raw_text = String::new();
        let mut loaded_path: Option<PathBuf> = None;
        let mut candidates: Vec<PathBuf> = Vec::new();
        if let Some(explicit) = larp_core::config::env_path("LARP_CONTROLS_INI") {
            candidates.push(explicit);
        }
        if let Ok(exe) = std::env::current_exe() {
            if let Some(root) = exe.parent().and_then(|p| p.parent()) {
                candidates.push(root.join("controls.ini"));
                candidates.push(root.join("data").join("7952987A").join("controls.ini"));
            }
            if let Some(bin) = exe.parent() {
                candidates.push(bin.join("controls.ini"));
            }
        }
        if let Ok(cwd) = std::env::current_dir() {
            candidates.push(cwd.join("controls.ini"));
        }
        let candidates = controls_candidates(candidates, &crate::runtime::title().settings_file());
        let (found, tried) = first_controls(&candidates);
        if let Some((path, text)) = found {
            custom = parse_ini_text(&text);
            raw_text = text;
            tracing::info!(
                path = %path.display(),
                entries = custom.len(),
                "loaded custom controls.ini"
            );
            loaded_path = Some(path);
        }
        if loaded_path.is_none() {
            tracing::warn!(
                searched = %tried.join("; "),
                "no controls.ini found (default keybinds in use). To customise keys, copy controls.example.ini to controls.ini in your Larp folder (next to options.ini), or set LARP_CONTROLS_INI to its full path"
            );
        }

        if let Some(v) = custom
            .get("sensitivity")
            .or_else(|| custom.get("mouse_sensitivity"))
            .and_then(|s| s.parse::<f32>().ok())
        {
            if v.is_finite() && v >= 0.01 {
                sens = v;
            }
        }
        if let Some(v) = custom.get("invert_y") {
            invert_y = v == "1" || v.eq_ignore_ascii_case("true") || v.eq_ignore_ascii_case("on");
        }
        if let Some(v) = custom.get("wheel_invert") {
            wheel_inv = v == "1" || v.eq_ignore_ascii_case("true") || v.eq_ignore_ascii_case("on");
        }
        if let Some(v) = custom.get("vehicle_auto_center")
            && let Some(mode) = AutoCenterMode::parse(v)
        {
            auto_center = mode;
        }
        if controls_mode() == ControlsMode::Auto
            && let Some(v) = custom.get("enabled")
        {
            enabled = !(v == "0" || v.eq_ignore_ascii_case("false") || v.eq_ignore_ascii_case("off"));
        }
        let profile = load_profile(&mut raw_text, &mut custom);
        let on_off = |v: &str| v == "1" || v.eq_ignore_ascii_case("true") || v.eq_ignore_ascii_case("on");
        let keyboard_driving = if let Some(v) = custom.get("keyboard_driving") {
            on_off(v)
        } else if let Ok(v) = std::env::var("LARP_KEYBOARD_DRIVING") {
            v.trim() == "1"
        } else {
            // Preserve the resolved option if the user later changes profile or rebinds a key.
            let on = profile == Profile::Classic;
            let value = if on { "1" } else { "0" };
            custom.insert("keyboard_driving".to_owned(), value.to_owned());
            raw_text = upsert_ini_key(&raw_text, "keyboard_driving", &[], value);
            on
        };
        let env_f32 = |name: &str| {
            std::env::var(name)
                .ok()
                .and_then(|v| v.trim().parse::<f32>().ok())
                .filter(|v| v.is_finite())
        };
        let lmb_melee = custom
            .get("lmb_melee")
            .map(|v| on_off(v))
            .unwrap_or_else(|| std::env::var("LARP_LMB_MELEE").is_ok_and(|v| on_off(v.trim())));
        let scroll_scope_zoom = scroll_scope_zoom_from_ini(&custom)
            .unwrap_or_else(|| larp_core::switch::on("LARP_SCROLL_SCOPE_ZOOM"));
        let ads_sens = custom
            .get("ads_sensitivity")
            .and_then(|v| v.parse::<f32>().ok())
            .filter(|v| v.is_finite())
            .or_else(|| env_f32("LARP_ADS_SENS"))
            .unwrap_or(1.0)
            .clamp(0.1, 2.0);
        let walk_scale = custom
            .get("walk_scale")
            .and_then(|v| v.parse::<f32>().ok())
            .filter(|v| v.is_finite())
            .or_else(|| env_f32("LARP_WALK_SCALE"))
            .unwrap_or(DEFAULT_WALK_SCALE)
            .clamp(0.1, 0.95);
        let flight_mouse = custom
            .get("flight_mouse")
            .map(|v| on_off(v))
            .unwrap_or_else(|| std::env::var("LARP_FLIGHT_MOUSE").is_ok_and(|v| on_off(v.trim())));
        let wheel_radial_panels = custom
            .get("wheel_radial_panels")
            .map(|v| on_off(v))
            .unwrap_or_else(|| {
                std::env::var("LARP_WHEEL_RADIAL_PANELS").is_ok_and(|v| on_off(v.trim()))
            });
        let drag_range = custom
            .get("stick_drag_range")
            .and_then(|v| v.parse::<f32>().ok())
            .filter(|v| v.is_finite())
            .or_else(|| env_f32("LARP_STICK_DRAG_RANGE"))
            .unwrap_or(DEFAULT_DRAG_RANGE)
            .clamp(50.0, 5000.0);
        let analog_ms = custom
            .get("analog_trigger_ms")
            .and_then(|v| v.trim().parse::<u32>().ok())
            .unwrap_or(DEFAULT_ANALOG_TRIGGER_MS)
            .clamp(150, 5000);
        FLIGHT_MOUSE.store(flight_mouse, Ordering::Relaxed);
        ANALOG_TRIGGER_MS.store(analog_ms, Ordering::Relaxed);
        WHEEL_RADIAL_PANELS.store(wheel_radial_panels, Ordering::Relaxed);
        DRAG_RANGE_BITS.store(drag_range.to_bits(), Ordering::Relaxed);
        LMB_MELEE.store(lmb_melee, Ordering::Relaxed);
        SCROLL_SCOPE_ZOOM.store(scroll_scope_zoom, Ordering::Relaxed);
        ADS_SENS_BITS.store(ads_sens.to_bits(), Ordering::Relaxed);
        WALK_SCALE_BITS.store(walk_scale.to_bits(), Ordering::Relaxed);

        let bindings = Arc::new(build_bindings(&custom));
        if lmb_melee || scroll_scope_zoom || ads_sens != 1.0 || !bindings.walk_vks.is_empty() {
            tracing::info!(
                lmb_melee,
                scroll_scope_zoom,
                ads_sensitivity = ads_sens,
                walk_keys = ?bindings.walk_vks.iter().map(|&vk| vk_name(vk)).collect::<Vec<_>>(),
                walk_scale,
                "mouse & keyboard extras on"
            );
        }
        if bindings.flight.any() || !bindings.left_drag_vks.is_empty() || !bindings.right_drag_vks.is_empty() {
            let names = |vks: &[u8]| vks.iter().map(|&vk| vk_name(vk)).collect::<Vec<_>>();
            tracing::info!(
                left_stick_drag = ?names(&bindings.left_drag_vks),
                right_stick_drag = ?names(&bindings.right_drag_vks),
                stick_drag_range = drag_range,
                flight_keys = bindings.flight.any(),
                flight_mouse,
                "mouse & keyboard: puzzle drag / pilot-seat flight keys"
            );
        }
        tracing::info!(
            sensitivity = sens,
            invert_y,
            wheel_invert = wheel_inv,
            binds = bindings.buttons.len(),
            profile = profile.as_str(),
            "mouse & keyboard config ready"
        );

        let live = LiveStore {
            loaded_from_disk: loaded_path.is_some(),
            path: loaded_path.unwrap_or_else(default_controls_save_path),
            raw_text,
            entries: custom,
            bindings,
            sens,
            invert_y,
            wheel_invert: wheel_inv,
            vehicle_auto_center: auto_center,
            keyboard_driving,
            enabled,
            profile,
        };
        sync_atomics(&live);
        Mutex::new(live)
    })
}

/// Returns the active bindings snapshot (cached per thread via `CONFIG_REV` so
/// the 8 ms poll never contends on `store()` unless settings were edited).
fn load_config() -> Arc<Bindings> {
    if !STORE_INIT.load(Ordering::Acquire) {
        let _ = store();
    }
    thread_local! {
        static CACHE: std::cell::RefCell<Option<(u64, Arc<Bindings>)>> = const { std::cell::RefCell::new(None) };
    }
    let rev = CONFIG_REV.load(Ordering::Acquire);
    CACHE.with(|cell| {
        if let Some((cached_rev, ref b)) = *cell.borrow()
            && cached_rev == rev
        {
            return Arc::clone(b);
        }
        let guard = store().lock().unwrap_or_else(|e| e.into_inner());
        let b = Arc::clone(&guard.bindings);
        let cur_rev = CONFIG_REV.load(Ordering::Acquire);
        drop(guard);
        *cell.borrow_mut() = Some((cur_rev, Arc::clone(&b)));
        b
    })
}

fn mutate_and_save(f: impl FnOnce(&mut LiveStore)) -> Result<PathBuf, String> {
    // Serialize writers through the rename, without making input polling wait for disk I/O.
    static SAVED: Mutex<bool> = Mutex::new(false);
    let mut saved = SAVED.lock().unwrap_or_else(|e| e.into_inner());
    let (path, text, loaded) = {
        let mut guard = store().lock().unwrap_or_else(|e| e.into_inner());
        f(&mut guard);
        guard.bindings = Arc::new(build_bindings(&guard.entries));
        sync_atomics(&guard);
        (guard.path.clone(), guard.raw_text.clone(), guard.loaded_from_disk)
    };
    save_atomic(&path, &text, loaded || *saved).map_err(|e| e.to_string())?;
    *saved = true;
    Ok(path)
}

pub(crate) fn controls_path() -> PathBuf {
    store().lock().unwrap_or_else(|e| e.into_inner()).path.clone()
}

pub(crate) fn set_capturing_rebind(capturing: bool) {
    REBIND_CAPTURING.store(capturing, Ordering::Relaxed);
    REBIND_MOUSE_VK.store(0, Ordering::Relaxed);
}

pub(crate) fn take_rebind_mouse_vk() -> Option<u8> {
    match REBIND_MOUSE_VK.swap(0, Ordering::Relaxed) {
        0 => None,
        vk => Some(vk),
    }
}

pub(crate) fn live_enabled() -> bool {
    mnk_enabled()
}

pub(crate) fn set_live_enabled(on: bool) -> Result<PathBuf, String> {
    if controls_mode() == ControlsMode::Pad {
        return Err("fixed by LARP_CONTROLS=pad".to_owned());
    }
    mutate_and_save(|s| {
        s.enabled = on;
        let val = if on { "1" } else { "0" };
        s.entries.insert("enabled".to_owned(), val.to_owned());
        s.raw_text = upsert_ini_key(&s.raw_text, "enabled", &[], val);
    })
}

pub(crate) fn set_sensitivity(sens: f32) -> Result<PathBuf, String> {
    let clamped = sens.clamp(MIN_SENS, MAX_SENS);
    mutate_and_save(|s| {
        s.sens = clamped;
        let val = format!("{clamped:.2}");
        s.entries.insert("sensitivity".to_owned(), val.clone());
        s.entries.remove("mouse_sensitivity");
        s.raw_text = upsert_ini_key(&s.raw_text, "sensitivity", &["mouse_sensitivity"], &val);
    })
}

pub(crate) fn adjust_sensitivity(factor: f32) -> f32 {
    let cur = look_sensitivity();
    let next = (cur * factor).clamp(MIN_SENS, MAX_SENS);
    let _ = set_sensitivity(next);
    next
}

pub(crate) fn set_invert_y(on: bool) -> Result<PathBuf, String> {
    mutate_and_save(|s| {
        s.invert_y = on;
        let val = if on { "1" } else { "0" };
        s.entries.insert("invert_y".to_owned(), val.to_owned());
        s.raw_text = upsert_ini_key(&s.raw_text, "invert_y", &[], val);
    })
}

pub(crate) fn wheel_invert() -> bool {
    let _ = load_config();
    WHEEL_INVERT.load(Ordering::Relaxed)
}

pub(crate) fn set_wheel_invert(on: bool) -> Result<PathBuf, String> {
    mutate_and_save(|s| {
        s.wheel_invert = on;
        let val = if on { "1" } else { "0" };
        s.entries.insert("wheel_invert".to_owned(), val.to_owned());
        s.raw_text = upsert_ini_key(&s.raw_text, "wheel_invert", &[], val);
    })
}

pub(crate) fn set_vehicle_auto_center_mode(mode: AutoCenterMode) -> Result<PathBuf, String> {
    mutate_and_save(|s| {
        s.vehicle_auto_center = mode;
        let val = mode.ini_value();
        s.entries
            .insert("vehicle_auto_center".to_owned(), val.to_owned());
        s.raw_text = upsert_ini_key(&s.raw_text, "vehicle_auto_center", &[], val);
    })
}

/// Saves whether W/S should drive the vehicle throttle and brake. It takes effect at once.
pub(crate) fn set_keyboard_driving(on: bool) -> Result<PathBuf, String> {
    mutate_and_save(|s| {
        s.keyboard_driving = on;
        let val = if on { "1" } else { "0" };
        s.entries
            .insert("keyboard_driving".to_owned(), val.to_owned());
        s.raw_text = upsert_ini_key(&s.raw_text, "keyboard_driving", &[], val);
    })
}

/// A control's keys as the F10 Controls tab shows them, on this machine's
/// keyboard layout.
pub(crate) fn format_binding(control_key: &str) -> String {
    binding_names(control_key, shown_name)
}

/// A control's keys named by `name`, joined by `, `.
fn binding_names(control_key: &str, name: fn(u8) -> String) -> String {
    let guard = store().lock().unwrap_or_else(|e| e.into_inner());
    let Some(meta) = CONTROLS.iter().find(|m| m.key == control_key) else {
        return "(unknown)".to_owned();
    };
    match configured_keys(&guard.entries, meta.binding_names()) {
        Some(keys) if keys.is_empty() => "(unbound)".to_owned(),
        Some(keys) => keys.into_iter().map(name).collect::<Vec<_>>().join(", "),
        None if meta.key == "walk" => {
            let names: Vec<String> = guard.bindings.walk_vks.iter().map(|&vk| name(vk)).collect();
            if names.is_empty() { "(unbound)".to_owned() } else { names.join(", ") }
        }
        None if meta.default_text == "none" => "(unbound)".to_owned(),
        None => meta.default_text.to_owned(),
    }
}

pub(crate) fn rebind_control(control_key: &str, raw_vk: u8) -> Result<(String, PathBuf), String> {
    let meta = CONTROLS
        .iter()
        .find(|m| m.key == control_key)
        .ok_or_else(|| format!("unknown control: {control_key}"))?;
    let vk = normalize_rebind_vk(raw_vk);
    let name = vk_name(vk);
    let path = mutate_and_save(|s| {
        for &alias in meta.aliases {
            s.entries.remove(alias);
        }
        s.entries.insert(meta.key.to_owned(), name.clone());
        s.raw_text = upsert_ini_key(&s.raw_text, meta.key, meta.aliases, &name);
        mark_custom(s);
    })?;
    Ok((name, path))
}

pub(crate) fn clear_control(control_key: &str) -> Result<PathBuf, String> {
    let meta = CONTROLS
        .iter()
        .find(|m| m.key == control_key)
        .ok_or_else(|| format!("unknown control: {control_key}"))?;
    mutate_and_save(|s| {
        for &alias in meta.aliases {
            s.entries.remove(alias);
        }
        s.entries.insert(meta.key.to_owned(), "none".to_owned());
        s.raw_text = upsert_ini_key(&s.raw_text, meta.key, meta.aliases, "none");
        mark_custom(s);
    })
}

/// Bindings that `controls.ini` supports without a row in F10.
pub(crate) const INI_ONLY_BINDINGS: &[&str] = &["melee", "confirm", "cancel", "pause", "map"];

/// The canonical name and aliases of a binding accepted by settings import.
pub(crate) fn binding_spec(key: &str) -> Option<(&'static str, &'static [&'static str])> {
    CONTROLS
        .iter()
        .find(|m| m.key == key)
        .map(|m| (m.key, m.aliases))
        .or_else(|| {
            INI_ONLY_BINDINGS
                .iter()
                .copied()
                .find(|&name| name == key)
                .map(|name| (name, &[][..]))
        })
}

/// The key text for settings export. For bindings without a menu row,
/// keep `default` distinct from an explicit binding or `none`.
pub(crate) fn binding_text(control_key: &str) -> Option<String> {
    if INI_ONLY_BINDINGS.contains(&control_key) {
        let guard = store().lock().unwrap_or_else(|e| e.into_inner());
        return Some(ini_only_binding_text(&guard.entries, control_key));
    }
    // The file's names, not the layout's: an export is read on other machines.
    let shown = binding_names(control_key, vk_name);
    match shown.as_str() {
        "(unknown)" => None,
        "(unbound)" => Some("none".to_owned()),
        _ => Some(shown),
    }
}

fn ini_only_binding_text(entries: &HashMap<String, String>, key: &str) -> String {
    match configured_keys(entries, [key]) {
        None => "default".to_owned(),
        Some(keys) if keys.is_empty() => "none".to_owned(),
        Some(keys) => keys.into_iter().map(vk_name).collect::<Vec<_>>().join(", "),
    }
}

#[cfg(test)]
#[test]
fn auxiliary_binding_export_keeps_defaults_distinct_from_unbound_keys() {
    let entries = parse_ini_text("map = none\nconfirm = F8\nmelee = Mouse3, B, Mouse3\n");
    assert_eq!(ini_only_binding_text(&entries, "map"), "none");
    assert_eq!(ini_only_binding_text(&entries, "confirm"), "F8");
    assert_eq!(ini_only_binding_text(&entries, "melee"), "Mouse3, B");
    assert_eq!(ini_only_binding_text(&entries, "cancel"), "default");
}

/// A key text from a settings file checked and written the way the file
/// keeps it: each key name known (`none` for unbound), none otherwise.
pub(crate) fn clean_binding(text: &str) -> Option<String> {
    let t = text.trim();
    if t.eq_ignore_ascii_case("none") || t.eq_ignore_ascii_case("unbound") {
        return Some("none".to_owned());
    }
    let names: Option<Vec<String>> = t.split(',').map(|p| parse_vk(p.trim()).map(vk_name)).collect();
    names.filter(|n| !n.is_empty()).map(|n| n.join(", "))
}

/// What a settings import changes in `controls.ini` (the F10 Controls tab's
/// own values, each checked by the caller); every part is optional.
#[derive(Default)]
pub(crate) struct ControlsImport {
    pub(crate) profile: Option<Profile>,
    pub(crate) enabled: Option<bool>,
    pub(crate) sensitivity: Option<f32>,
    pub(crate) invert_y: Option<bool>,
    pub(crate) wheel_invert: Option<bool>,
    pub(crate) vehicle_auto_center: Option<AutoCenterMode>,
    pub(crate) keyboard_driving: Option<bool>,
    /// Control key and its checked key text, or `None` to restore the default.
    pub(crate) binds: Vec<(&'static str, Option<String>)>,
}

impl ControlsImport {
    /// How many values it sets.
    pub(crate) fn count(&self) -> usize {
        [
            self.profile.is_some(),
            self.enabled.is_some(),
            self.sensitivity.is_some(),
            self.invert_y.is_some(),
            self.wheel_invert.is_some(),
            self.vehicle_auto_center.is_some(),
            self.keyboard_driving.is_some(),
        ]
        .into_iter()
        .filter(|&b| b)
        .count()
            + self.binds.len()
    }
}

/// Applies the import live and saves `controls.ini` once. A profile other
/// than Custom replaces every binding first; the listed bindings come after
/// and make the profile Custom.
pub(crate) fn import_controls(c: &ControlsImport) -> Result<PathBuf, String> {
    mutate_and_save(|s| {
        if let Some(p) = c.profile {
            apply_profile_to(&mut s.raw_text, &mut s.entries, p);
            s.profile = p;
        }
        if let Some(on) = c.enabled
            && controls_mode() != ControlsMode::Pad
        {
            s.enabled = on;
            let val = if on { "1" } else { "0" };
            s.entries.insert("enabled".to_owned(), val.to_owned());
            s.raw_text = upsert_ini_key(&s.raw_text, "enabled", &[], val);
        }
        if let Some(sens) = c.sensitivity {
            let clamped = sens.clamp(MIN_SENS, MAX_SENS);
            s.sens = clamped;
            let val = format!("{clamped:.2}");
            s.entries.insert("sensitivity".to_owned(), val.clone());
            s.entries.remove("mouse_sensitivity");
            s.raw_text = upsert_ini_key(&s.raw_text, "sensitivity", &["mouse_sensitivity"], &val);
        }
        if let Some(on) = c.invert_y {
            s.invert_y = on;
            let val = if on { "1" } else { "0" };
            s.entries.insert("invert_y".to_owned(), val.to_owned());
            s.raw_text = upsert_ini_key(&s.raw_text, "invert_y", &[], val);
        }
        if let Some(on) = c.wheel_invert {
            s.wheel_invert = on;
            let val = if on { "1" } else { "0" };
            s.entries.insert("wheel_invert".to_owned(), val.to_owned());
            s.raw_text = upsert_ini_key(&s.raw_text, "wheel_invert", &[], val);
        }
        if let Some(mode) = c.vehicle_auto_center {
            s.vehicle_auto_center = mode;
            let val = mode.ini_value();
            s.entries.insert("vehicle_auto_center".to_owned(), val.to_owned());
            s.raw_text = upsert_ini_key(&s.raw_text, "vehicle_auto_center", &[], val);
        }
        if let Some(on) = c.keyboard_driving {
            s.keyboard_driving = on;
            let val = if on { "1" } else { "0" };
            s.entries.insert("keyboard_driving".to_owned(), val.to_owned());
            s.raw_text = upsert_ini_key(&s.raw_text, "keyboard_driving", &[], val);
        }
        for (key, value) in &c.binds {
            let Some((key, aliases)) = binding_spec(key) else { continue };
            for &alias in aliases {
                s.entries.remove(alias);
            }
            if let Some(value) = value {
                s.entries.insert(key.to_owned(), value.clone());
                s.raw_text = upsert_ini_key(&s.raw_text, key, aliases, value);
            } else {
                s.entries.remove(key);
                let names: Vec<_> = std::iter::once(key).chain(aliases.iter().copied()).collect();
                s.raw_text = remove_ini_keys(&s.raw_text, &names);
            }
        }
        if !c.binds.is_empty() {
            mark_custom(s);
        }
    })
}

/// A set of key & mouse bindings the F10 Controls tab can switch between.
///
/// `Modern` is the built-in layout (a file without binding keys); `Classic` is the
/// classic PC action-game layout (`CLASSIC_PRESET`); `Custom` is whatever the file
/// says, and is what any single rebind, clear or hand-edit turns the profile into.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub(crate) enum Profile {
    Modern,
    Classic,
    Custom,
}

impl Profile {
    pub(crate) const ALL: [Profile; 3] = [Profile::Classic, Profile::Modern, Profile::Custom];

    pub(crate) fn as_str(self) -> &'static str {
        match self {
            Profile::Modern => "modern",
            Profile::Classic => "classic",
            Profile::Custom => "custom",
        }
    }

    pub(crate) fn label(self) -> &'static str {
        match self {
            Profile::Modern => "Modern PC",
            Profile::Classic => "Classic PC (default)",
            Profile::Custom => "Custom",
        }
    }

    pub(crate) fn parse(text: &str) -> Option<Profile> {
        match text.trim().to_ascii_lowercase().as_str() {
            "modern" | "default" => Some(Profile::Modern),
            "classic" => Some(Profile::Classic),
            "custom" => Some(Profile::Custom),
            _ => None,
        }
    }

    /// The `controls.ini` entries the profile sets (every binding key it does
    /// not list is unbound from the file, i.e. at the built-in default).
    fn preset(self) -> &'static [(&'static str, &'static str)] {
        match self {
            Profile::Classic => CLASSIC_PRESET,
            Profile::Modern | Profile::Custom => &[],
        }
    }
}

/// The key text a `Default:` hint names for `key` under `profile`: the
/// profile's own value where it sets one, else the built-in (Modern PC) one.
pub(crate) fn default_hint_text(profile: Profile, key: &str) -> Option<String> {
    let meta = CONTROLS.iter().find(|m| m.key == key)?;
    let preset = profile
        .preset()
        .iter()
        .find(|(k, _)| *k == key)
        .and_then(|&(_, v)| clean_binding(v));
    Some(preset.unwrap_or_else(|| meta.default_text.to_owned()))
}

/// The Classic PC layout, mapped onto the title's Default pad scheme.
///
/// `controls.ini` names follow the pad buttons (`sprint` is Xbox A, ...).
/// Under the title's Default pad scheme those buttons perform different actions
/// (A jumps, L3 sprints, B crouches, X is melee, Y interacts). This table binds
/// traditional PC keys to the ini names that emit the matching pad button.
const CLASSIC_PRESET: &[(&str, &str)] = &[
    ("move_up", "W"),
    ("move_down", "S"),
    ("move_left", "A"),
    ("move_right", "D"),
    ("walk", "G"),
    // Space -> A (jump / climb; handbrake in a vehicle): the ini's `sprint`.
    ("sprint", "SPACE"),
    // X is melee in the game's Default layout.
    ("jump", "B"),
    // Shift -> L3 (run). Not `sprint` (that is A).
    ("crouch", "SHIFT"),
    // Ctrl -> B (crouch / rest).
    ("reload", "CTRL"),
    // F / E -> Y (interact on foot, enter / exit vehicle).
    ("enter_vehicle", "F, E"),
    ("interact", "none"),
    ("weapon_wheel", "TAB"),
    // The middle button can press RB while the other hand holds Tab (LB).
    ("cover", "Q, MOUSE3"),
    ("look_behind", "C"),
    ("focus", "CAPSLOCK"),
    ("confirm", "ENTER"),
    ("cancel", "BACKSPACE"),
    ("view", "V, M"),
    ("menu", "ESC"),
    ("pause", "P"),
    ("map", "none"),
    ("dpad_up", "UP, T"),
    ("dpad_down", "DOWN"),
    ("dpad_left", "LEFT"),
    ("dpad_right", "RIGHT"),
    ("aim_key", "Z"),
    ("shoot_key", "X"),
    ("handbrake", "SPACE"),
    ("right_stick_mouse", "ALT"),
    ("horn", "G"),
    // Q in a vehicle -> D-pad Left (radio on foot; indicator / vehicle menu at the wheel).
    ("radio_wheel", "Q"),
    ("headlights", "H"),
    // Added after the profile shipped (see `PRESET_ADDITIONS`): vehicle radio/headlights, puzzle drag
    // on the mouse's side buttons, and classic PC flight keys (pilot seat only).
    ("left_stick_drag", "MOUSE4"),
    ("right_stick_drag", "R, MOUSE5"),
    // W/S work the throttle, A/D the rudder. IJKL mirror the numpad pitch and roll
    // so the throttle and stick can be held together on any keyboard.
    ("flight_throttle_up", "W, NUMADD"),
    ("flight_throttle_down", "S, NUMSUBTRACT"),
    ("flight_yaw_left", "A, NUM7"),
    ("flight_yaw_right", "D, NUM9"),
    ("flight_pitch_down", "NUM8, I"),
    ("flight_pitch_up", "NUM5, K"),
    ("flight_roll_left", "NUM4, J"),
    ("flight_roll_right", "NUM6, L"),
    ("flight_fire", "SPACE, NUM0"),
    ("flight_gear", "G"),
];

/// Preset keys added after `profile = classic` files were already written. A
/// file that names the profile but not these keys is still that profile:
/// the missing keys take the preset's value (filled in at load, so the
/// Classic PC profile picks up new bindings without turning Custom).
const PRESET_ADDITIONS: &[&str] = &[
    "radio_wheel",
    "headlights",
    "left_stick_drag",
    "right_stick_drag",
    "flight_throttle_up",
    "flight_throttle_down",
    "flight_yaw_left",
    "flight_yaw_right",
    "flight_pitch_down",
    "flight_pitch_up",
    "flight_roll_left",
    "flight_roll_right",
    "flight_fire",
    "flight_gear",
];

fn has_binding(entries: &HashMap<String, String>, key: &str) -> bool {
    entries.contains_key(key)
        || CONTROLS.iter().any(|meta| meta.key == key && meta.aliases.iter().any(|alias| entries.contains_key(*alias)))
}

/// `entries` with every [`PRESET_ADDITIONS`] key it lacks set to `p`'s value.
fn with_preset_additions(entries: &HashMap<String, String>, p: Profile) -> HashMap<String, String> {
    let mut filled = entries.clone();
    for &(k, v) in p.preset() {
        if PRESET_ADDITIONS.contains(&k) && !has_binding(entries, k) {
            filled.insert(k.to_owned(), v.to_owned());
        }
    }
    filled
}

/// Every `controls.ini` key (and alias) that binds a key or mouse button.
fn binding_key_names() -> Vec<&'static str> {
    let mut names: Vec<&'static str> = Vec::new();
    for m in CONTROLS {
        names.push(m.key);
        names.extend(m.aliases.iter().copied());
    }
    names.extend_from_slice(INI_ONLY_BINDINGS);
    names
}

/// `text` without the lines that set any of `names` (comments and the rest stay).
fn remove_ini_keys(text: &str, names: &[&str]) -> String {
    let eol = if text.contains("\r\n") { "\r\n" } else { "\n" };
    let kept: Vec<&str> = text
        .trim_start_matches('\u{FEFF}')
        .lines()
        .filter(|raw_line| {
            let code = raw_line.split([';', '#']).next().unwrap_or("").trim();
            if code.is_empty() || code.starts_with('[') {
                return true;
            }
            match code.split_once('=') {
                Some((lhs, _)) => !names.iter().any(|n| lhs.trim().eq_ignore_ascii_case(n)),
                None => true,
            }
        })
        .collect();
    let mut joined = kept.join(eol);
    if !joined.is_empty() {
        joined.push_str(eol);
    }
    if text.starts_with('\u{FEFF}') {
        joined.insert(0, '\u{FEFF}');
    }
    joined
}

fn preset_entries(p: Profile) -> HashMap<String, String> {
    p.preset().iter().map(|&(k, v)| (k.to_owned(), v.to_owned())).collect()
}

fn matches_preset(entries: &HashMap<String, String>, p: Profile) -> bool {
    build_bindings(&preset_entries(p)) == build_bindings(&with_preset_additions(entries, p))
}

const PREVIOUS_CLASSIC_FLIGHT: &[(&str, &str)] = &[
    ("flight_throttle_up", "NUMADD"),
    ("flight_throttle_down", "NUMSUBTRACT"),
    ("flight_yaw_left", "Q, NUM7"),
    ("flight_yaw_right", "E, NUM9"),
    ("flight_pitch_down", "W, NUM8"),
    ("flight_pitch_up", "S, NUM5"),
    ("flight_roll_left", "A, NUM4"),
    ("flight_roll_right", "D, NUM6"),
];

/// Recognize older stock layouts without treating edited layouts as presets.
fn matches_previous_classic(entries: &HashMap<String, String>) -> bool {
    let current = preset_entries(Profile::Classic);
    let filled = with_preset_additions(entries, Profile::Classic);
    let explicit_drag = entries.contains_key("right_stick_drag");
    if matches_classic_before_drag_update(filled.clone(), current.clone(), explicit_drag) {
        return true;
    }

    let mut previous = current;
    let mut actual = filled;
    for &(key, value) in PREVIOUS_CLASSIC_FLIGHT {
        previous.insert(key.into(), value.into());
        if !has_binding(entries, key) {
            actual.insert(key.into(), value.into());
        }
    }
    build_bindings(&actual) == build_bindings(&previous)
        || matches_classic_before_drag_update(actual, previous, explicit_drag)
}

fn matches_classic_before_drag_update(
    mut actual: HashMap<String, String>,
    mut previous: HashMap<String, String>,
    explicit_drag: bool,
) -> bool {
    previous.insert("right_stick_drag".into(), "MOUSE5".into());
    if !explicit_drag {
        actual.insert("right_stick_drag".into(), "MOUSE5".into());
    }
    let actual = build_bindings(&actual);
    if actual == build_bindings(&previous) {
        return true;
    }
    previous.insert("cover".into(), "Q".into());
    previous.insert("jump".into(), "MOUSE3, B".into());
    if actual == build_bindings(&previous) {
        return true;
    }
    // Some older files set the same keys in the separate melee entry.
    previous.insert("jump".into(), "none".into());
    previous.insert("melee".into(), "MOUSE3, B".into());
    actual == build_bindings(&previous)
}

/// Read presets by name or exact layout. Keep edited and explicitly custom
/// files as they are. A file with only non-binding options uses Classic PC.
fn infer_profile(entries: &HashMap<String, String>) -> Profile {
    let no_bindings = || !binding_key_names().iter().any(|key| entries.contains_key(*key));
    let classic = || {
        no_bindings()
            || matches_preset(entries, Profile::Classic)
            || matches_previous_classic(entries)
    };
    match entries.get("profile").and_then(|v| Profile::parse(v)) {
        Some(Profile::Classic) | None if classic() => Profile::Classic,
        Some(Profile::Modern) | None if matches_preset(entries, Profile::Modern) => Profile::Modern,
        _ => Profile::Custom,
    }
}

fn load_profile(raw_text: &mut String, entries: &mut HashMap<String, String>) -> Profile {
    let profile = infer_profile(entries);
    if profile == Profile::Classic {
        if matches_preset(entries, profile) {
            // Older Classic files may omit vehicle, puzzle and flight keys.
            for &(key, value) in profile.preset() {
                if PRESET_ADDITIONS.contains(&key) && !has_binding(entries, key) {
                    entries.insert(key.to_owned(), value.to_owned());
                    *raw_text = upsert_ini_key(raw_text, key, &[], value);
                }
            }
        } else {
            apply_profile_to(raw_text, entries, profile);
        }
    }
    profile
}

fn set_profile_entry(s: &mut LiveStore, p: Profile) {
    s.profile = p;
    s.entries.insert("profile".to_owned(), p.as_str().to_owned());
    s.raw_text = upsert_ini_key(&s.raw_text, "profile", &[], p.as_str());
}

/// Any edit of a single binding makes the profile Custom.
fn mark_custom(s: &mut LiveStore) {
    set_profile_entry(s, Profile::Custom);
}

/// Makes `p` the active profile in the file's text and entries: a preset
/// replaces every binding (options such as sensitivity stay), Custom only
/// names the bindings as they are.
fn apply_profile_to(raw_text: &mut String, entries: &mut HashMap<String, String>, p: Profile) {
    if p != Profile::Custom {
        let names = binding_key_names();
        *raw_text = remove_ini_keys(raw_text, &names);
        entries.retain(|k, _| !names.contains(&k.as_str()));
        for &(k, v) in p.preset() {
            entries.insert(k.to_owned(), v.to_owned());
            *raw_text = upsert_ini_key(raw_text, k, &[], v);
        }
    }
    entries.insert("profile".to_owned(), p.as_str().to_owned());
    *raw_text = upsert_ini_key(raw_text, "profile", &[], p.as_str());
}

/// The active profile.
pub(crate) fn profile() -> Profile {
    store().lock().unwrap_or_else(|e| e.into_inner()).profile
}

/// Switches to profile `p` and saves `controls.ini`.
pub(crate) fn set_profile(p: Profile) -> Result<PathBuf, String> {
    mutate_and_save(|s| {
        apply_profile_to(&mut s.raw_text, &mut s.entries, p);
        s.profile = p;
    })
}

fn default_vehicle_auto_center() -> AutoCenterMode {
    std::env::var("LARP_VEHICLE_AUTO_CENTER")
        .or_else(|_| std::env::var("DARNER_VEHICLE_AUTO_CENTER"))
        .ok()
        .and_then(|v| AutoCenterMode::parse(&v))
        .unwrap_or(AutoCenterMode::On)
}

fn default_controls_ini_text(keyboard_driving: bool) -> String {
    let mut lines = vec![
        "# Mouse & Keyboard controls for larp (editable live via F10 -> Controls)".to_owned(),
        "enabled = 1".to_owned(),
        "sensitivity = 1.00".to_owned(),
        "invert_y = 0".to_owned(),
        "wheel_invert = 0".to_owned(),
        format!(
            "keyboard_driving = {}",
            if keyboard_driving { "1" } else { "0" }
        ),
    ];
    for m in CONTROLS.iter().filter(|m| m.default_text != "none") {
        lines.push(format!("{} = {}", m.key, m.default_text));
    }
    let mut text = lines.join("\n");
    text.push('\n');
    text
}

pub(crate) fn reset_defaults() -> Result<PathBuf, String> {
    mutate_and_save(|s| {
        s.raw_text = default_controls_ini_text(s.keyboard_driving);
        s.entries = parse_ini_text(&s.raw_text);
        s.sens = 1.0;
        s.invert_y = false;
        s.wheel_invert = false;
        s.vehicle_auto_center = default_vehicle_auto_center();
        s.enabled = controls_mode() != ControlsMode::Pad;
        apply_profile_to(&mut s.raw_text, &mut s.entries, Profile::Classic);
        s.profile = Profile::Classic;
    })
}

/// The keys mouse & keyboard binds to each gamepad control (`controls.ini`,
/// or the defaults), first choice first: what the key-cap prompts show
/// (`larp_game::prompts::use_bound_keys`). Right-stick directions include the
/// keyboard fallback as well as mouse look.
pub fn bound_keys() -> Vec<(larp_core::pad::PadControl, Vec<u8>)> {
    let cfg = load_config();
    bound_keys_of(&cfg)
}

fn bound_keys_of(cfg: &Bindings) -> Vec<(larp_core::pad::PadControl, Vec<u8>)> {
    use larp_core::pad::PadControl as C;
    // Virtual keys of the mouse buttons, as `prompts::key_label` names them.
    const VK_LBUTTON: u8 = 0x01;
    const VK_RBUTTON: u8 = 0x02;
    const VK_MBUTTON: u8 = 0x04;
    const VK_XBUTTON1: u8 = 0x05;
    const VK_XBUTTON2: u8 = 0x06;

    // In the order `load_config` binds them, which puts a control's named
    // action (sprint, enter_vehicle, interact, ...) before its extra keys.
    let keys = |bit: u32| -> Vec<u8> {
        let mut found: Vec<u8> = Vec::new();
        for &(vk, bound) in &cfg.buttons {
            if bound == bit && !found.contains(&vk) {
                found.push(vk);
            }
        }
        found
    };
    let then = |mut first: Vec<u8>, more: &[u8]| -> Vec<u8> {
        for &vk in more {
            if vk != 0 && !first.contains(&vk) {
                first.push(vk);
            }
        }
        first
    };
    let mouse_claimed = |vk: u8| {
        cfg.buttons.iter().any(|&(k, _)| k == vk)
            || cfg.focus_vks.contains(&vk)
            || cfg.analog_toggle_vk == vk
            || cfg.walk_vks.contains(&vk)
            || cfg.soft_trigger_vks.contains(&vk)
            || cfg.left_drag_vks.contains(&vk)
            || cfg.right_drag_vks.contains(&vk)
            || is_move_vk(cfg, vk)
            || cfg.left_trigger_vk == vk
            || cfg.right_trigger_vk == vk
            || [
                &cfg.right_stick_up,
                &cfg.right_stick_down,
                &cfg.right_stick_left,
                &cfg.right_stick_right,
            ]
            .iter()
            .any(|vks| vks.contains(&vk))
    };
    let then_mouse = |first: Vec<u8>, vk: u8| -> Vec<u8> {
        if mouse_claimed(vk) {
            first
        } else {
            then(first, &[vk])
        }
    };
    vec![
        (C::Menu, keys(MENU)),
        (C::View, keys(VIEW)),
        (C::A, keys(A)),
        (C::B, keys(B)),
        (C::X, keys(X)),
        (C::Y, keys(Y)),
        (C::Up, keys(UP)),
        (C::Down, keys(DOWN)),
        (C::Left, keys(LEFT)),
        (C::Right, keys(RIGHT)),
        (C::LeftShoulder, then_mouse(keys(LEFT_SHOULDER), VK_XBUTTON1)),
        (C::RightShoulder, then_mouse(keys(RIGHT_SHOULDER), VK_XBUTTON2)),
        (C::LeftStick, keys(LEFT_STICK)),
        (C::RightStick, then_mouse(keys(RIGHT_STICK), VK_MBUTTON)),
        // The mouse buttons are the triggers first (`mnk_pad`): aim and shoot.
        (C::LeftTrigger, then(vec![VK_RBUTTON], &[cfg.left_trigger_vk])),
        (C::RightTrigger, then(vec![VK_LBUTTON], &[cfg.right_trigger_vk])),
        (C::LeftStickUp, cfg.move_up.clone()),
        (C::LeftStickDown, cfg.move_down.clone()),
        (C::LeftStickLeft, cfg.move_left.clone()),
        (C::LeftStickRight, cfg.move_right.clone()),
        (C::RightStickUp, cfg.right_stick_up.clone()),
        (C::RightStickDown, cfg.right_stick_down.clone()),
        (C::RightStickLeft, cfg.right_stick_left.clone()),
        (C::RightStickRight, cfg.right_stick_right.clone()),
    ]
}

pub fn mouse_captured() -> bool {
    CAPTURED.load(Ordering::Relaxed)
}

fn reset_look_filter() {
    let mut f = LOOK_FILTER.lock().unwrap_or_else(|e| e.into_inner());
    f.vx = 0.0;
    f.vy = 0.0;
    f.last = None;
    f.last_motion = None;
}

pub(super) fn discard_motion() {
    RAW_MOTION.store(0, Ordering::Relaxed);
    WHEEL_ACCUM.store(0, Ordering::Relaxed);
    WHEEL_GAP.store(false, Ordering::Relaxed);
    SCOPE_ZOOM_AIM.store(false, Ordering::Relaxed);
    MOUSE_BUTTONS.fetch_and(HELD, Ordering::Relaxed);
    // F10 / other blocked input stops calling `mnk_pad`, which is what
    // otherwise clears this. Leave it set and the F10 Controls row (and
    // `[` / `]` adjustment) would read the ADS-scaled sensitivity.
    ARMED_AIMING.store(false, Ordering::Relaxed);
    RIGHT_STICK_MOUSE_ACTIVE.store(false, Ordering::Relaxed);
    *DRAG.lock().unwrap_or_else(|e| e.into_inner()) = DragSticks::default();
    {
        let mut at = ANALOG_TRIGGERS.lock().unwrap_or_else(|e| e.into_inner());
        at.reset();
        sync_analog_trigger_hud(&mut at, 0);
    }
    crate::mousehook::clear_motion();
    reset_look_filter();
}

/// The saved look sensitivity (`controls.ini` `sensitivity`, `LARP_MOUSE_SENS`;
/// 1.0 by default). Used by F10 Controls and the `[` / `]` adjustment; this is
/// never multiplied by `ads_sensitivity`.
pub fn look_sensitivity() -> f32 {
    let _ = load_config();
    f32::from_bits(SENS_BITS.load(Ordering::Relaxed)).max(0.01)
}

/// Runtime camera look: `look_sensitivity()` times `ads_sensitivity` while
/// aiming a weapon. Used by `mnk_pad` and the direct mouse camera.
pub fn camera_look_sensitivity() -> f32 {
    effective_look_sensitivity(
        look_sensitivity(),
        ads_multiplier(),
        ARMED_AIMING.load(Ordering::Relaxed),
    )
}

/// `base`, times `ads_mult` while aiming a weapon (`ads_sensitivity`).
fn effective_look_sensitivity(base: f32, ads_mult: f32, armed_aiming: bool) -> f32 {
    if armed_aiming { (base * ads_mult).max(0.01) } else { base.max(0.01) }
}

fn ads_multiplier() -> f32 {
    match ADS_SENS_BITS.load(Ordering::Relaxed) {
        0 => 1.0,
        bits => f32::from_bits(bits).clamp(0.1, 2.0),
    }
}

/// Whether the weapon-aware extras (`lmb_melee`, `ads_sensitivity`) want the
/// equipped weapon read (`crate::vehicle::install`).
pub fn weapon_read_wanted() -> bool {
    let _ = load_config();
    LMB_MELEE.load(Ordering::Relaxed) || ads_multiplier() != 1.0
}

/// On foot and unarmed, LMB also presses X (melee) when `lmb_melee` is on.
/// Unknown weapon state: nothing, so hip fire never reloads.
fn apply_lmb_melee(on_foot: bool, wheel_open: bool, mb: u32, enabled: bool, unarmed: Option<bool>, buttons: &mut u32) {
    if enabled && on_foot && !wheel_open && mb & MB_LEFT != 0 && unarmed == Some(true) {
        *buttons |= X;
    }
}

/// The left stick shortened to `scale` (its direction kept) while walking.
fn walk_stick(x: f32, y: f32, scale: f32) -> (f32, f32) {
    let len = x.hypot(y);
    if len <= 0.001 {
        return (x, y);
    }
    (x / len * scale, y / len * scale)
}

/// Vehicle camera auto-center mode (`vehicle_auto_center`, `LARP_VEHICLE_AUTO_CENTER`).
pub fn vehicle_auto_center_mode() -> AutoCenterMode {
    let _ = load_config();
    AutoCenterMode::from_u8(VEHICLE_AUTO_CENTER_MODE.load(Ordering::Relaxed))
}

/// Whether the title's vehicle camera auto-center is enabled (`on` or `auto`).
pub fn vehicle_auto_center() -> bool {
    vehicle_auto_center_mode() != AutoCenterMode::Off
}

/// Whether keyboard driving is asked for (`keyboard_driving`,
/// `LARP_KEYBOARD_DRIVING`; on by default in Classic PC). `crate::vehicle::keyboard_driving`
/// says whether it is on.
pub fn keyboard_driving_wanted() -> bool {
    let _ = load_config();
    KEYBOARD_DRIVING.load(Ordering::Relaxed)
}

/// Whether any pilot-seat flight key is bound (`flight_*` / `flight_gear`):
/// `crate::vehicle` then reads where the player sits.
pub fn flight_keys_wanted() -> bool {
    mnk_enabled() && load_config().flight.any()
}

/// Whether the mouse's vertical look is inverted (`invert_y`).
pub fn look_invert_y() -> bool {
    let _ = load_config();
    INVERT_Y.load(Ordering::Relaxed)
}

#[cfg(any(windows, test))]
fn needs_raw_input_registration(current_target: usize, hwnd: usize, force_retarget: bool) -> bool {
    if hwnd == 0 || current_target == hwnd {
        return false;
    }
    force_retarget || current_target == 0
}

#[cfg(any(windows, test))]
fn active_capture_matches(captured: bool, capture_hwnd: usize, hwnd: usize) -> bool {
    captured && hwnd != 0 && capture_hwnd == hwnd
}

#[cfg(any(windows, test))]
fn owns_window_focus(capture_hwnd: usize, raw_input_hwnd: usize, hwnd: usize) -> bool {
    if hwnd == 0 {
        return false;
    }
    if capture_hwnd != 0 {
        return capture_hwnd == hwnd;
    }
    raw_input_hwnd == 0 || raw_input_hwnd == hwnd
}

#[cfg(windows)]
thread_local! {
    static THREAD_HIDDEN_BY_HWND: std::cell::Cell<usize> = const { std::cell::Cell::new(0) };
}

#[cfg(windows)]
fn thread_hidden_by_hwnd() -> usize {
    THREAD_HIDDEN_BY_HWND.with(std::cell::Cell::get)
}

#[cfg(all(windows, test))]
fn set_thread_hidden_by_hwnd_for_test(hwnd: usize) {
    THREAD_HIDDEN_BY_HWND.with(|cell| cell.set(hwnd));
}

#[cfg(windows)]
fn is_captured() -> bool {
    CAPTURED.load(Ordering::Acquire)
}

#[cfg(windows)]
fn capture_hwnd() -> usize {
    CAPTURE_HWND.load(Ordering::Acquire)
}

#[cfg(windows)]
fn raw_input_hwnd() -> usize {
    *RAW_INPUT_HWND.lock().unwrap_or_else(|e| e.into_inner())
}

#[cfg(windows)]
fn owns_capture(hwnd: usize) -> bool {
    active_capture_matches(is_captured(), capture_hwnd(), hwnd)
}

#[cfg(windows)]
fn hide_cursor_on_this_thread(hwnd: usize) {
    if hwnd == 0 {
        return;
    }
    let prev = THREAD_HIDDEN_BY_HWND.with(|cell| {
        let prev = cell.get();
        cell.set(hwnd);
        prev
    });
    if prev == 0 {
        os_hide_cursor();
    }
}

#[cfg(windows)]
fn show_cursor_on_this_thread() {
    if THREAD_HIDDEN_BY_HWND.with(|cell| cell.replace(0)) != 0 {
        os_show_cursor();
    }
}

#[cfg(windows)]
fn reconcile_thread_cursor() {
    let hidden_for = thread_hidden_by_hwnd();
    if hidden_for != 0 && !owns_capture(hidden_for) {
        show_cursor_on_this_thread();
    }
}

#[cfg(all(windows, test))]
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
enum MockOsOp {
    RegisterRaw(usize),
    ClipCenter(usize),
    HideCursor,
    ShowCursor,
    Unclip,
    PostCursorSync(usize),
    RestoreSettingsCursor(usize),
}

#[cfg(all(windows, test))]
type RegisterHook = Arc<dyn Fn(usize) -> bool + Send + Sync>;

#[cfg(all(windows, test))]
struct MockOsState {
    register_result: bool,
    register_hook: Option<RegisterHook>,
    raw_mouse_delta: Option<(i32, i32)>,
    ops: Vec<MockOsOp>,
    thread_cursor_counts: HashMap<std::thread::ThreadId, (usize, usize)>,
}

#[cfg(all(windows, test))]
static MOCK_OS: Mutex<Option<MockOsState>> = Mutex::new(None);

#[cfg(all(windows, test))]
fn with_mock_os<R>(f: impl FnOnce(&mut MockOsState) -> R) -> Option<R> {
    let mut guard = MOCK_OS.lock().unwrap_or_else(|e| e.into_inner());
    guard.as_mut().map(f)
}

#[cfg(windows)]
fn os_register_raw_mouse(hwnd: windows_sys::Win32::Foundation::HWND) -> bool {
    #[cfg(test)]
    if let Some((default_ok, hook)) = with_mock_os(|mock| {
        mock.ops.push(MockOsOp::RegisterRaw(hwnd as usize));
        (mock.register_result, mock.register_hook.clone())
    }) {
        return hook.map_or(default_ok, |f| f(hwnd as usize));
    }
    use windows_sys::Win32::UI::Input::{RAWINPUTDEVICE, RegisterRawInputDevices};
    let rid = RAWINPUTDEVICE {
        usUsagePage: 0x01, // HID_USAGE_PAGE_GENERIC
        usUsage: 0x02,     // HID_USAGE_GENERIC_MOUSE
        dwFlags: 0,
        hwndTarget: hwnd,
    };
    unsafe { RegisterRawInputDevices(&rid, 1, size_of::<RAWINPUTDEVICE>() as u32) != 0 }
}

#[cfg(windows)]
fn os_clip_center(hwnd: windows_sys::Win32::Foundation::HWND) {
    #[cfg(test)]
    if with_mock_os(|mock| mock.ops.push(MockOsOp::ClipCenter(hwnd as usize))).is_some() {
        return;
    }
    clip_cursor_to_client_center(hwnd);
}

#[cfg(windows)]
fn os_hide_cursor() {
    #[cfg(test)]
    if with_mock_os(|mock| {
        mock.ops.push(MockOsOp::HideCursor);
        let counts = mock
            .thread_cursor_counts
            .entry(std::thread::current().id())
            .or_insert((0, 0));
        counts.0 += 1;
    })
    .is_some()
    {
        return;
    }
    use windows_sys::Win32::UI::WindowsAndMessaging::ShowCursor;
    unsafe {
        while ShowCursor(0) >= 0 {}
    }
}

#[cfg(windows)]
fn os_show_cursor() {
    #[cfg(test)]
    if with_mock_os(|mock| {
        mock.ops.push(MockOsOp::ShowCursor);
        let counts = mock
            .thread_cursor_counts
            .entry(std::thread::current().id())
            .or_insert((0, 0));
        counts.1 += 1;
    })
    .is_some()
    {
        return;
    }
    use windows_sys::Win32::UI::WindowsAndMessaging::ShowCursor;
    unsafe {
        while ShowCursor(1) < 0 {}
    }
}

#[cfg(windows)]
fn os_unclip() {
    #[cfg(test)]
    if with_mock_os(|mock| mock.ops.push(MockOsOp::Unclip)).is_some() {
        return;
    }
    use windows_sys::Win32::UI::WindowsAndMessaging::ClipCursor;
    unsafe {
        ClipCursor(std::ptr::null());
    }
}

#[cfg(windows)]
fn os_post_cursor_sync(hwnd: usize) {
    if hwnd == 0 {
        return;
    }
    #[cfg(test)]
    if with_mock_os(|mock| mock.ops.push(MockOsOp::PostCursorSync(hwnd))).is_some() {
        return;
    }
    use windows_sys::Win32::UI::WindowsAndMessaging::{PostMessageW, WM_NULL};
    unsafe {
        let _ = PostMessageW(hwnd as windows_sys::Win32::Foundation::HWND, WM_NULL, 0, 0);
    }
}

#[cfg(windows)]
fn os_raw_mouse_delta(lparam: isize) -> Option<(i32, i32)> {
    #[cfg(test)]
    if let Some(delta) = with_mock_os(|mock| mock.raw_mouse_delta) {
        return delta;
    }
    use windows_sys::Win32::UI::Input::{
        GetRawInputData, HRAWINPUT, RAWINPUT, RAWINPUTHEADER, RID_INPUT, RIM_TYPEMOUSE,
    };
    let mut raw = std::mem::MaybeUninit::<RAWINPUT>::zeroed();
    let mut size = size_of::<RAWINPUT>() as u32;
    let got = unsafe {
        GetRawInputData(
            lparam as HRAWINPUT,
            RID_INPUT,
            raw.as_mut_ptr().cast(),
            &mut size,
            size_of::<RAWINPUTHEADER>() as u32,
        )
    };
    if got == u32::MAX {
        return None;
    }
    let raw = unsafe { raw.assume_init() };
    if raw.header.dwType != RIM_TYPEMOUSE {
        return None;
    }
    let m = unsafe { raw.data.mouse };
    if (m.usFlags & 1) != 0 {
        return None;
    }
    Some((m.lLastX, m.lLastY))
}

#[cfg(windows)]
pub fn register_raw_mouse(hwnd: windows_sys::Win32::Foundation::HWND) {
    let _ = register_raw_mouse_if_unset(hwnd as usize);
}

#[cfg(windows)]
fn register_raw_mouse_if_unset(hwnd: usize) -> bool {
    register_raw_mouse_inner(hwnd, false)
}

#[cfg(windows)]
fn register_raw_mouse_for(hwnd: usize) -> bool {
    register_raw_mouse_inner(hwnd, true)
}

#[cfg(windows)]
fn register_raw_mouse_inner(hwnd: usize, force_retarget: bool) -> bool {
    if hwnd == 0 || !mnk_enabled() {
        return false;
    }
    let _ = load_config();
    let raw_hwnd = hwnd as windows_sys::Win32::Foundation::HWND;
    let outcome = {
        let mut guard = RAW_INPUT_HWND.lock().unwrap_or_else(|e| e.into_inner());
        let current = *guard;
        if current == hwnd {
            return true;
        }
        if !needs_raw_input_registration(current, hwnd, force_retarget) {
            return false;
        }
        if os_register_raw_mouse(raw_hwnd) {
            *guard = hwnd;
            Ok(current)
        } else {
            Err(())
        }
    };
    match outcome {
        Ok(0) => {
            tracing::info!(
                hwnd = format_args!("{raw_hwnd:p}"),
                "mouse: Raw Input registered for KB+M camera control"
            );
            true
        }
        Ok(prev) => {
            tracing::info!(
                from = format_args!("{prev:#x}"),
                to = format_args!("{raw_hwnd:p}"),
                "mouse: Raw Input retargeted to foreground window"
            );
            true
        }
        Err(()) => {
            tracing::warn!(
                hwnd = format_args!("{raw_hwnd:p}"),
                "mouse: RegisterRawInputDevices failed"
            );
            false
        }
    }
}

#[cfg(windows)]
fn clear_raw_input_hwnd(hwnd: usize) -> bool {
    if hwnd == 0 {
        return false;
    }
    let mut guard = RAW_INPUT_HWND.lock().unwrap_or_else(|e| e.into_inner());
    if *guard == hwnd {
        *guard = 0;
        true
    } else {
        false
    }
}

/// Pins the OS cursor to a 1×1 clip at the client centre while captured.
/// Full-client `ClipCursor` lets the pointer ride the edges and stalls relative
/// Raw Input deltas; centre-lock matches Darner/FPS relative-mouse behaviour (#1063).
#[cfg(windows)]
fn clip_cursor_to_client_center(hwnd: windows_sys::Win32::Foundation::HWND) {
    use windows_sys::Win32::UI::WindowsAndMessaging::{ClipCursor, SetCursorPos};
    let Some(clip) = centre_clip(hwnd) else {
        return;
    };
    // SAFETY: plain calls with a local rectangle.
    unsafe {
        let _ = SetCursorPos(clip.left, clip.top);
        ClipCursor(&clip);
    }
}

/// The centre of a client rectangle (client coordinates); `None` for an
/// empty one (a minimized window).
fn client_centre(left: i32, top: i32, right: i32, bottom: i32) -> Option<(i32, i32)> {
    (right > left && bottom > top).then_some(((left + right) / 2, (top + bottom) / 2))
}

/// The 1×1 clip at the window's client centre on screen, where a captured
/// cursor is kept ([`clip_cursor_to_client_center`]).
#[cfg(windows)]
fn centre_clip(hwnd: windows_sys::Win32::Foundation::HWND) -> Option<windows_sys::Win32::Foundation::RECT> {
    use windows_sys::Win32::Foundation::{POINT, RECT};
    use windows_sys::Win32::Graphics::Gdi::ClientToScreen;
    use windows_sys::Win32::UI::WindowsAndMessaging::GetClientRect;
    let mut rc = RECT::default();
    // SAFETY: plain calls on the title's window with local out values.
    unsafe {
        if GetClientRect(hwnd, &mut rc) == 0 {
            return None;
        }
        let (x, y) = client_centre(rc.left, rc.top, rc.right, rc.bottom)?;
        let mut c = POINT { x, y };
        ClientToScreen(hwnd, &mut c);
        Some(RECT { left: c.x, top: c.y, right: c.x + 1, bottom: c.y + 1 })
    }
}

/// When the captured cursor's clip was last checked (µs, `super::now`).
static CLIP_CHECKED_AT: AtomicU64 = AtomicU64::new(0);
/// How often [`keep_clipped`] checks the clip at most, unless forced.
const CLIP_CHECK_US: u64 = 50_000;

/// Whether a check of the clip is due at `now`, the last at `last` (µs).
fn clip_check_due(now: u64, last: u64, force: bool) -> bool {
    force || now.saturating_sub(last) >= CLIP_CHECK_US
}

/// Puts the captured cursor's clip back if it is not the window's any more,
/// at most every [`CLIP_CHECK_US`] unless `force`, and only while the
/// window is in front. `set_capture` clips the cursor once, and Windows
/// drops or replaces a clip whenever another window takes the front even
/// for a moment (a notification, an overlay, a launcher) or the window
/// moves, resizes or changes display. The hidden cursor then went where
/// the mouse took it, and clicks landed on the windows behind the game
/// (whose button-up messages the game then never saw).
#[cfg(windows)]
fn keep_clipped(hwnd: windows_sys::Win32::Foundation::HWND, force: bool) {
    use windows_sys::Win32::Foundation::RECT;
    use windows_sys::Win32::UI::WindowsAndMessaging::{GetClipCursor, GetForegroundWindow};
    if !CAPTURED.load(Ordering::Relaxed) {
        return;
    }
    let now = super::now();
    if !clip_check_due(now, CLIP_CHECKED_AT.load(Ordering::Relaxed), force) {
        return;
    }
    CLIP_CHECKED_AT.store(now, Ordering::Relaxed);
    // SAFETY: plain calls with local out values.
    unsafe {
        if GetForegroundWindow() != hwnd {
            return;
        }
        let Some(want) = centre_clip(hwnd) else {
            return;
        };
        let mut clip = RECT::default();
        let same = GetClipCursor(&mut clip) != 0
            && (clip.left, clip.top, clip.right, clip.bottom) == (want.left, want.top, want.right, want.bottom);
        if !same {
            clip_cursor_to_client_center(hwnd);
        }
    }
}

/// Acquires, transfers, or releases relative mouse capture for `hwnd`.
///
/// Returns `true` when `capture` is `true` and `hwnd` holds active mouse capture
/// (with Raw Input registered to `hwnd`), or `false` when releasing capture
/// (`capture == false`) or when capture acquisition fails (`hwnd` is null,
/// KB+M is disabled, or `RegisterRawInputDevices` fails — leaving any existing
/// capture owner undisturbed).
#[cfg(windows)]
pub fn set_capture(hwnd: windows_sys::Win32::Foundation::HWND, capture: bool) -> bool {
    let target = hwnd as usize;
    if capture {
        if target == 0 {
            return false;
        }
        let _state_guard = CAPTURE_STATE_LOCK.lock().unwrap_or_else(|e| e.into_inner());
        if !register_raw_mouse_for(target) {
            return false;
        }
        let hidden_here = thread_hidden_by_hwnd();
        let prev_hwnd = CAPTURE_HWND.swap(target, Ordering::AcqRel);
        let prev = CAPTURED.swap(true, Ordering::AcqRel);
        if !prev {
            os_clip_center(hwnd);
            hide_cursor_on_this_thread(target);
            if prev_hwnd != 0 && prev_hwnd != target && hidden_here != prev_hwnd {
                os_post_cursor_sync(prev_hwnd);
            }
            tracing::debug!(
                hwnd = format_args!("{hwnd:p}"),
                "mouse: captured for camera look (centre-locked)"
            );
        } else if prev_hwnd != target {
            os_clip_center(hwnd);
            // Win32 ShowCursor maintains a per-thread display count: hide once on
            // this thread (or hand off ownership on the same thread without a second
            // hide) and post WM_NULL to prev_hwnd when it ran on another thread.
            hide_cursor_on_this_thread(target);
            if prev_hwnd != 0 && hidden_here != prev_hwnd {
                os_post_cursor_sync(prev_hwnd);
            }
            tracing::debug!(
                from = format_args!("{prev_hwnd:#x}"),
                to = format_args!("{hwnd:p}"),
                "mouse: capture transferred to foreground window"
            );
        } else {
            hide_cursor_on_this_thread(target);
        }
        true
    } else {
        let _state_guard = CAPTURE_STATE_LOCK.lock().unwrap_or_else(|e| e.into_inner());
        let current_hwnd = CAPTURE_HWND.load(Ordering::Acquire);
        if target != 0 && current_hwnd != 0 && current_hwnd != target {
            drop(_state_guard);
            reconcile_thread_cursor();
            return false;
        }
        let hidden_here = thread_hidden_by_hwnd();
        let prev_hwnd = CAPTURE_HWND.swap(0, Ordering::AcqRel);
        let prev = CAPTURED.swap(false, Ordering::AcqRel);
        if prev {
            os_unclip();
            if hidden_here != 0 {
                show_cursor_on_this_thread();
            }
            if prev_hwnd != 0 && hidden_here != prev_hwnd {
                os_post_cursor_sync(prev_hwnd);
            }
            MOUSE_BUTTONS.store(0, Ordering::Relaxed);
            RIGHT_STICK_MOUSE_ACTIVE.store(false, Ordering::Relaxed);
            discard_motion();
            tracing::debug!("mouse: released");
        } else if hidden_here != 0 {
            show_cursor_on_this_thread();
        }
        false
    }
}

/// What the open world map does with a window message: whether the mouse is
/// let go for it (and taken back once the map closes), and whether the
/// message goes to the map (`crate::mapmouse`) instead of the play handling.
#[cfg(windows)]
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
struct MapRoute {
    let_go: bool,
    to_map: bool,
}

/// [`MapRoute`] of `message` while the map is open. With
/// `LARP_MAP_MOUSE=wheel` (`wheel_only`) the mouse is never let go and the
/// map gets the wheel alone: moves, raw input and the buttons stay on the
/// captured path, as in play.
#[cfg(windows)]
fn map_route(wheel_only: bool, message: u32) -> MapRoute {
    use windows_sys::Win32::UI::WindowsAndMessaging as wm;
    if wheel_only {
        return MapRoute {
            let_go: false,
            to_map: message == wm::WM_MOUSEWHEEL,
        };
    }
    let to_map = matches!(
        message,
        wm::WM_MOUSEMOVE
            | wm::WM_LBUTTONDOWN
            | wm::WM_LBUTTONUP
            | wm::WM_RBUTTONDOWN
            | wm::WM_RBUTTONUP
            | wm::WM_MBUTTONDOWN
            | wm::WM_MBUTTONUP
            | wm::WM_XBUTTONDOWN
            | wm::WM_MOUSEWHEEL
    );
    MapRoute { let_go: true, to_map }
}

#[cfg(windows)]
fn should_hide_pad_cursor(message: u32, lparam: isize, foreground: bool) -> bool {
    use windows_sys::Win32::UI::WindowsAndMessaging as wm;
    message == wm::WM_SETCURSOR && foreground && (lparam as u16) == wm::HTCLIENT as u16
}

#[cfg(windows)]
pub fn handle_window_message(
    hwnd: windows_sys::Win32::Foundation::HWND,
    message: u32,
    wparam: usize,
    lparam: isize,
) -> bool {
    use windows_sys::Win32::UI::WindowsAndMessaging as wm;

    reconcile_thread_cursor();

    let target = hwnd as usize;
    let cleared_raw_target = if matches!(message, wm::WM_DESTROY | wm::WM_NCDESTROY) {
        clear_raw_input_hwnd(target)
    } else {
        false
    };
    if pad_cursor::handle(hwnd, message, wparam, lparam) {
        return true;
    }
    if !mnk_enabled() {
        if owns_capture(target) {
            MAP_RELEASED.store(false, Ordering::Relaxed);
            MENU_CAPTURE.store(MENU_CAP_IDLE, Ordering::Relaxed);
            set_capture(hwnd, false);
        }
        return message == pad_cursor::SETTINGS_OPENED
            || pad_cursor::hide_client_cursor(hwnd, message, lparam);
    }
    if target != 0
        && !matches!(message, wm::WM_INPUT | wm::WM_DESTROY | wm::WM_NCDESTROY)
        && raw_input_hwnd() == 0
    {
        let _ = register_raw_mouse_if_unset(target);
    }

    // Fast path for high-rate captured `WM_INPUT` packets: skip `mapmouse::is_map_active()`
    // when the 8 ms poll recently confirmed the map is closed.
    let hint_fresh = {
        let last = LAST_MAP_POLL_US.load(Ordering::Acquire);
        last != 0 && super::now().saturating_sub(last) <= MAP_HINT_MAX_AGE_US
    };
    let on_map = if message == wm::WM_INPUT
        && owns_capture(target)
        && !MAP_RELEASED.load(Ordering::Relaxed)
        && hint_fresh
        && !MAP_OPEN_HINT.load(Ordering::Relaxed)
    {
        false
    } else {
        crate::mapmouse::is_map_active()
    };
    let menu_open = crate::settings::is_open();
    if menu_open {
        if owns_capture(target) {
            set_capture(hwnd, false);
            MENU_CAPTURE.store(MENU_CAP_OPEN, Ordering::Relaxed);
        } else if MENU_CAPTURE.load(Ordering::Relaxed) == MENU_CAP_F10_PENDING
            && owns_window_focus(capture_hwnd(), raw_input_hwnd(), target)
        {
            MENU_CAPTURE.store(MENU_CAP_OPEN, Ordering::Relaxed);
        }
    }

    if message == pad_cursor::SETTINGS_OPENED {
        if menu_open && controls_mode() == ControlsMode::Auto {
            pad_cursor::restore_for_settings(hwnd);
        }
        return true;
    }

    if on_map {
        let pad_active = pad_last_active();
        let route = map_route(crate::mapmouse::wheel_only(), message);
        if route.let_go && owns_capture(target) && !pad_active {
            set_capture(hwnd, false);
            MAP_RELEASED.store(true, Ordering::Relaxed);
        }
        if pad_active && owns_capture(target) {
            if message == wm::WM_INPUT {
                if os_raw_mouse_delta(lparam).is_some_and(|(dx, dy)| {
                    dx.unsigned_abs().saturating_add(dy.unsigned_abs()) >= 4
                }) {
                    note_kbm_activity();
                    set_capture(hwnd, false);
                    MAP_RELEASED.store(true, Ordering::Relaxed);
                }
                return false;
            }
            if matches!(message, wm::WM_LBUTTONDOWN | wm::WM_RBUTTONDOWN | wm::WM_MBUTTONDOWN) {
                // Reveal the cursor before forwarding a click whose position was hidden.
                note_kbm_activity();
                set_capture(hwnd, false);
                MAP_RELEASED.store(true, Ordering::Relaxed);
                return false;
            }
            if matches!(message, wm::WM_XBUTTONDOWN | wm::WM_MOUSEWHEEL) {
                note_kbm_activity();
                set_capture(hwnd, false);
                MAP_RELEASED.store(true, Ordering::Relaxed);
                if route.to_map {
                    let _ = crate::mapmouse::on_message(hwnd, message, wparam, lparam);
                }
                return false;
            }
        }
        if route.to_map && owns_window_focus(capture_hwnd(), raw_input_hwnd(), target) {
            if crate::mapmouse::on_message(hwnd, message, wparam, lparam) {
                note_kbm_activity();
                if pad_active && owns_capture(target) {
                    set_capture(hwnd, false);
                    MAP_RELEASED.store(true, Ordering::Relaxed);
                }
            }
            return false;
        }
        // One pointer on the map: its ring, not the Windows arrow with it.
        if message == wm::WM_SETCURSOR
            && (lparam as u16) == wm::HTCLIENT as u16
            && !crate::mapmouse::wheel_only()
            && crate::mapmouse::pointer_on_map(hwnd)
        {
            // SAFETY: no cursor, on the window's own thread.
            unsafe { wm::SetCursor(std::ptr::null_mut()) };
            return true;
        }
    } else if (MAP_RELEASED.load(Ordering::Relaxed)
        || MENU_CAPTURE.load(Ordering::Relaxed) == MENU_CAP_OPEN)
        && matches!(message, wm::WM_MOUSEMOVE | wm::WM_INPUT)
        && !menu_open
        && (!pad_last_active()
            || (message == wm::WM_MOUSEMOVE && uncaptured_mouse_moved(lparam) && {
                note_kbm_activity();
                true
            }))
        && owns_window_focus(capture_hwnd(), raw_input_hwnd(), target)
        && set_capture(hwnd, true)
    {
        MAP_RELEASED.store(false, Ordering::Relaxed);
        MENU_CAPTURE.store(MENU_CAP_IDLE, Ordering::Relaxed);
    }

    if !menu_open
        && matches!(
            message,
            wm::WM_LBUTTONDOWN
                | wm::WM_RBUTTONDOWN
                | wm::WM_MBUTTONDOWN
                | wm::WM_XBUTTONDOWN
                | wm::WM_MOUSEWHEEL
        )
    {
        super::note_input(super::LastInput::KeyboardMouse);
    }

    match message {
        wm::WM_SIZE | wm::WM_MOVE | wm::WM_WINDOWPOSCHANGED | wm::WM_DISPLAYCHANGE => {
            if owns_capture(target) {
                keep_clipped(hwnd, true);
            }
            false
        }
        wm::WM_SETFOCUS => {
            if target != 0 {
                let _ = register_raw_mouse_for(target);
            }
            if owns_capture(target) {
                os_clip_center(hwnd);
            }
            false
        }
        wm::WM_KILLFOCUS => {
            if owns_window_focus(capture_hwnd(), raw_input_hwnd(), target) {
                MAP_RELEASED.store(false, Ordering::Relaxed);
                MENU_CAPTURE.store(MENU_CAP_IDLE, Ordering::Relaxed);
                crate::mapmouse::on_focus_lost();
                set_capture(hwnd, false);
            }
            false
        }
        wm::WM_ACTIVATE => {
            if (wparam & 0xFFFF) == 0 {
                if owns_window_focus(capture_hwnd(), raw_input_hwnd(), target) {
                    MAP_RELEASED.store(false, Ordering::Relaxed);
                    MENU_CAPTURE.store(MENU_CAP_IDLE, Ordering::Relaxed);
                    crate::mapmouse::on_focus_lost();
                    set_capture(hwnd, false);
                }
            } else {
                if target != 0 {
                    let _ = register_raw_mouse_for(target);
                }
                if owns_capture(target) {
                    os_clip_center(hwnd);
                }
            }
            false
        }
        wm::WM_DESTROY | wm::WM_NCDESTROY => {
            let cap = capture_hwnd();
            let owns_focus = if cap != 0 {
                cap == target
            } else {
                cleared_raw_target || owns_window_focus(0, raw_input_hwnd(), target)
            };
            if target != 0 && owns_focus {
                MAP_RELEASED.store(false, Ordering::Relaxed);
                MENU_CAPTURE.store(MENU_CAP_IDLE, Ordering::Relaxed);
                crate::mapmouse::on_focus_lost();
                set_capture(hwnd, false);
            }
            false
        }
        wm::WM_LBUTTONDOWN => {
            if menu_open || REBIND_CAPTURING.load(Ordering::Relaxed) {
                return false;
            }
            if !owns_capture(target) {
                if (super::maps_keys() || is_hybrid()) && set_capture(hwnd, true) {
                    MENU_CAPTURE.store(MENU_CAP_IDLE, Ordering::Relaxed);
                    return !is_hybrid();
                }
                return false;
            }
            mouse_down(MB_LEFT);
            false
        }
        wm::WM_LBUTTONUP => {
            if !is_captured() || owns_capture(target) {
                MOUSE_BUTTONS.fetch_and(!MB_LEFT, Ordering::Relaxed);
            }
            false
        }
        wm::WM_RBUTTONDOWN => {
            if owns_capture(target) {
                mouse_down(MB_RIGHT);
            }
            false
        }
        wm::WM_RBUTTONUP => {
            if !is_captured() || owns_capture(target) {
                MOUSE_BUTTONS.fetch_and(!MB_RIGHT, Ordering::Relaxed);
            }
            false
        }
        wm::WM_MBUTTONDOWN => {
            if REBIND_CAPTURING.load(Ordering::Relaxed) {
                REBIND_MOUSE_VK.store(0x04, Ordering::Relaxed);
                return true;
            }
            if owns_capture(target) {
                mouse_down(MB_MIDDLE);
            }
            false
        }
        wm::WM_MBUTTONUP => {
            if !is_captured() || owns_capture(target) {
                MOUSE_BUTTONS.fetch_and(!MB_MIDDLE, Ordering::Relaxed);
            }
            false
        }
        wm::WM_XBUTTONDOWN => {
            let hi = (wparam >> 16) as u16;
            if REBIND_CAPTURING.load(Ordering::Relaxed) {
                if hi == 1 {
                    REBIND_MOUSE_VK.store(0x05, Ordering::Relaxed);
                    return true;
                } else if hi == 2 {
                    REBIND_MOUSE_VK.store(0x06, Ordering::Relaxed);
                    return true;
                }
            }
            if owns_capture(target) {
                note_kbm_activity();
                if hi == 1 {
                    mouse_down(MB_X1);
                } else if hi == 2 {
                    mouse_down(MB_X2);
                }
            }
            false
        }
        wm::WM_XBUTTONUP => {
            let hi = (wparam >> 16) as u16;
            if !is_captured() || owns_capture(target) {
                if hi == 1 {
                    MOUSE_BUTTONS.fetch_and(!MB_X1, Ordering::Relaxed);
                } else if hi == 2 {
                    MOUSE_BUTTONS.fetch_and(!MB_X2, Ordering::Relaxed);
                }
            }
            false
        }
        wm::WM_MOUSEWHEEL => {
            if owns_capture(target) {
                note_kbm_activity();
                let delta = ((wparam >> 16) as u16) as i16;
                let signed = if WHEEL_INVERT.load(Ordering::Relaxed) {
                    -i32::from(delta)
                } else {
                    i32::from(delta)
                };
                WHEEL_ACCUM.fetch_add(signed, Ordering::Relaxed);
            }
            false
        }
        wm::WM_SYSKEYDOWN => {
            // On Windows, F10 delivers WM_SYSKEYDOWN rather than WM_KEYDOWN.
            // Release capture when opening the menu and mark it to re-capture on close.
            if wparam == 0x79 /* VK_F10 */ && owns_capture(target) && !menu_open {
                set_capture(hwnd, false);
                MENU_CAPTURE.store(MENU_CAP_F10_PENDING, Ordering::Relaxed);
            }
            false
        }
        wm::WM_KEYDOWN => {
            // F10 releases mouse capture cleanly (and re-captures on close); F5 toggles force on-foot mode,
            // F6 toggles cursor capture, F8 cycles vehicle camera auto-center when hooked,
            // and '[' / ']' adjust look sensitivity live.
            let is_repeat = (lparam & (1 << 30)) != 0;
            if wparam == 0x79 /* VK_F10 */ {
                if owns_capture(target) && !menu_open {
                    set_capture(hwnd, false);
                    MENU_CAPTURE.store(MENU_CAP_F10_PENDING, Ordering::Relaxed);
                }
            } else if !is_repeat
                && !menu_open
                && !REBIND_CAPTURING.load(Ordering::Relaxed)
            {
                if wparam == 0x74 /* VK_F5 */ {
                    let next = !FORCE_ON_FOOT_MODE.fetch_xor(true, Ordering::SeqCst);
                    tracing::info!(active = next, "mouse: force on-foot mode toggled (F5)");
                    return true;
                } else if wparam == 0x75 /* VK_F6 */ {
                    if is_captured() {
                        if owns_capture(target) {
                            MENU_CAPTURE.store(MENU_CAP_IDLE, Ordering::Relaxed);
                            set_capture(hwnd, false);
                            return true;
                        }
                    } else if set_capture(hwnd, true) {
                        MENU_CAPTURE.store(MENU_CAP_IDLE, Ordering::Relaxed);
                        return true;
                    }
                } else if wparam == 0x77 /* VK_F8 */
                    && crate::vehicle::auto_center_hook_active()
                {
                    let next = crate::vehicle::cycle_auto_center();
                    let _ = set_vehicle_auto_center_mode(next);
                    return true;
                } else if owns_capture(target) {
                    if wparam == 0xDB /* '[' */ {
                        let next = adjust_sensitivity(1.0 / 1.15);
                        tracing::info!(sensitivity = next, "mouse sensitivity decreased");
                        return true;
                    } else if wparam == 0xDD /* ']' */ {
                        let next = adjust_sensitivity(1.15);
                        tracing::info!(sensitivity = next, "mouse sensitivity increased");
                        return true;
                    }
                }
            }
            false
        }
        wm::WM_INPUT => {
            if !owns_capture(target) {
                return false;
            }
            keep_clipped(hwnd, false);
            if let Some((dx, dy)) = os_raw_mouse_delta(lparam) {
                // Relative motion
                if dx.unsigned_abs().saturating_add(dy.unsigned_abs()) >= 4 {
                    note_kbm_activity();
                }
                add_raw_motion(dx, dy);
                if dx != 0 || dy != 0 {
                    crate::vehicle::note_mouse_motion();
                }
                if deliberate_motion(dx, dy) {
                    super::note_input(super::LastInput::KeyboardMouse);
                }
                // The direct camera's share (LARP_MOUSE_CAMERA=direct; nothing otherwise).
                if !RIGHT_STICK_MOUSE_ACTIVE.load(Ordering::Relaxed) {
                    crate::mousehook::add_motion(dx, dy);
                }
            }
            false
        }
        _ => false,
    }
}

struct LookFilter {
    vx: f32,
    vy: f32,
    last: Option<Instant>,
    last_motion: Option<Instant>,
}

static LOOK_FILTER: Mutex<LookFilter> = Mutex::new(LookFilter {
    vx: 0.0,
    vy: 0.0,
    last: None,
    last_motion: None,
});

/// Converts raw mouse counts into a responsive right-stick vector using Darner's
/// velocity-filtered radial deadzone-clear curve (`0.24 + 0.76 * len.min(1.0)`).
/// Clearing the game's ~0.24 right-stick deadzone radially preserves exact aim
/// direction while keeping slow and fast mouse sweeps responsive (Issues #11, #30).
fn smooth_mouse_stick(dx: f32, dy: f32, sens: f32, invert_y: bool) -> (f32, f32) {
    let now = Instant::now();
    let (vx, vy) = {
        let mut f = LOOK_FILTER.lock().unwrap_or_else(|e| e.into_inner());
        let dt = f
            .last
            .replace(now)
            .map(|t| now.duration_since(t).as_secs_f32())
            .unwrap_or(0.004)
            .clamp(0.001, 0.05);
        if dx != 0.0 || dy != 0.0 {
            f.last_motion = Some(now);
        }
        if f.last_motion
            .is_none_or(|t| now.duration_since(t).as_millis() >= 40)
        {
            f.vx = 0.0;
            f.vy = 0.0;
            return (0.0, 0.0);
        }
        // Exponential smoothing (~20 ms tau, matching Darner's mnk.rs)
        let weight = 1.0 - (-dt / 0.020).exp();
        // Scale so `sensitivity = 1.0` maps ~800 counts/sec to full stick deflection
        // (responsive PC-like feel; scales linearly with `sensitivity` in controls.ini).
        let scale = sens * 0.00125 / dt;
        let y_sign = if invert_y { 1.0 } else { -1.0 };
        let target_x = dx * scale;
        let target_y = dy * y_sign * scale;
        f.vx += weight * (target_x - f.vx);
        f.vy += weight * (target_y - f.vy);
        (f.vx, f.vy)
    };

    let length = vx.hypot(vy);
    if length <= 0.001 {
        return (0.0, 0.0);
    }
    // Darner radial deadzone clear (0.24 floor, linear to 1.0) preserving exact angle.
    let gain = (0.24 + 0.76 * length.min(1.0)) / length;
    ((vx * gain).clamp(-1.0, 1.0), (vy * gain).clamp(-1.0, 1.0))
}

/// Whether a Windows Alt system chord (`Alt+Enter`, `Alt+Tab`, `Alt+F4`) is
/// currently held, so those keys do not leak into gameplay bindings or stick drags.
fn is_alt_system_chord(keys: &[KeyState]) -> bool {
    key_held(keys, 0x12) && (key_held(keys, 0x0D) || key_held(keys, 0x09) || key_held(keys, 0x73))
}

fn bound_vk_held(keys: &[KeyState], mb: u32, vk: u8) -> bool {
    if matches!(vk, 0x09 | 0x0D | 0x12 | 0x73 | 0xA4 | 0xA5) && is_alt_system_chord(keys) {
        return false;
    }
    match vk {
        0x01 => mb & MB_LEFT != 0,
        0x02 => mb & MB_RIGHT != 0,
        0x04 => mb & MB_MIDDLE != 0,
        0x05 => mb & MB_X1 != 0,
        0x06 => mb & MB_X2 != 0,
        _ => key_held(keys, vk),
    }
}

fn any_bound_vk_held(keys: &[KeyState], mb: u32, vks: &[u8]) -> bool {
    vks.iter().any(|&vk| bound_vk_held(keys, mb, vk))
}

fn held_f32(keys: &[KeyState], mb: u32, vks: &[u8]) -> f32 {
    if any_bound_vk_held(keys, mb, vks) { 1.0 } else { 0.0 }
}

/// Whether `vk` is one of the four movement keys, so a mouse button bound
/// there does only that and not its default pad button.
fn is_move_vk(cfg: &Bindings, vk: u8) -> bool {
    [&cfg.move_up, &cfg.move_down, &cfg.move_left, &cfg.move_right].iter().any(|v| v.contains(&vk))
}

/// Whether `vk` names a mouse button (Mouse1..Mouse5), not a keyboard key.
fn is_mouse_vk(vk: u8) -> bool {
    matches!(vk, 0x01 | 0x02 | 0x04 | 0x05 | 0x06)
}

/// `F5` temporarily overrides `keyboard_driving` back to on-foot bindings
/// (useful in scripted vehicle seats where the game expects normal prompts).
static FORCE_ON_FOOT_MODE: AtomicBool = AtomicBool::new(false);

fn mouse_stick_holds(
    cfg: &Bindings,
    keys: &[KeyState],
    mb: u32,
    direct_active: bool,
    captured: bool,
    map_open: bool,
) -> (bool, bool, bool) {
    let alt_chord = is_alt_system_chord(keys);
    let rs_mouse_held = direct_active
        && captured
        && !alt_chord
        && cfg.right_stick_mouse_vk != 0
        && bound_vk_held(keys, mb, cfg.right_stick_mouse_vk);
    let drag_ok = captured && !map_open && !alt_chord;
    let left_drag_held = drag_ok && any_bound_vk_held(keys, mb, &cfg.left_drag_vks);
    let right_drag_held = drag_ok && any_bound_vk_held(keys, mb, &cfg.right_drag_vks);
    (rs_mouse_held, left_drag_held, right_drag_held)
}

fn normalize_unit_circle(x: f32, y: f32) -> (f32, f32) {
    let len = x.hypot(y);
    if len > 1.0 { (x / len, y / len) } else { (x, y) }
}

/// Shift / Ctrl (either side): the lean keys at the wheel.
fn is_lean_key(vk: u8) -> bool {
    matches!(vk, 0x10 | 0x11 | 0xA0..=0xA3)
}

/// A key (or mouse button) bound to LB, the weapon / item wheel, is held.
fn lb_key_held(cfg: &Bindings, keys: &[KeyState], mb: u32) -> bool {
    cfg.buttons
        .iter()
        .any(|&(vk, bit)| bit == LEFT_SHOULDER && bound_vk_held(keys, mb, vk))
}

fn eval_buttons(
    cfg: &Bindings,
    keys: &[KeyState],
    mb: u32,
    driving: bool,
    cinematic: bool,
    direct_active: bool,
) -> u32 {
    // Horn / radio / headlights keys act only at the wheel; their on-foot action stays on foot.
    // While the weapon / item wheel key (LB, Tab) is held they keep their on-foot action
    // there too: the wheel's "next panel" prompt is RB (Q), which the radio key would
    // otherwise turn into D-pad Left, so Tab + Q could not switch panels on a bike or in a car.
    let in_vehicle = driving && !lb_key_held(cfg, keys, mb);
    // At the wheel Shift / Ctrl lean, and the configurable handbrake key (default
    // Space) acts as Xbox A handbrake instead of its on-foot binding — yielding
    // back to its on-foot binding (Xbox X) in Cinematic Camera so holding Space
    // enables/disables Auto Drive as prompted on screen.
    // In Cinematic Camera and the title's other non-gameplay vehicle cameras
    // (body / mod shop menus) Shift / Ctrl keep their on-foot bindings too, so
    // Classic PC Ctrl is B (back / exit) there (#3227, #3449; from #3247 by guhttps).
    let lean_key = is_lean_key;
    let lean_active = driving && !cinematic;
    let handbrake_active = lean_active && cfg.handbrake_vk != 0;
    let mut buttons = cfg
        .buttons
        .iter()
        .filter(|&&(vk, _)| {
            !(lean_active && lean_key(vk))
                && !(handbrake_active && vk == cfg.handbrake_vk)
                // Horn / radio keys do that, not their on-foot action, at the wheel.
                && !(in_vehicle
                    && (cfg.horn_vks.contains(&vk)
                        || cfg.radio_vks.contains(&vk)
                        || cfg.headlights_vks.contains(&vk)))
                && bound_vk_held(keys, mb, vk)
        })
        .fold(0u32, |all, &(_, bit)| all | bit);
    if in_vehicle {
        if any_bound_vk_held(keys, mb, &cfg.horn_vks) {
            buttons |= LEFT_STICK;
        }
        // D-pad Left is radio on foot and the indicator / vehicle menu at the wheel.
        if any_bound_vk_held(keys, mb, &cfg.radio_vks) {
            buttons |= LEFT;
        }
        if any_bound_vk_held(keys, mb, &cfg.headlights_vks) {
            buttons |= X;
        }
    }
    if handbrake_active && bound_vk_held(keys, mb, cfg.handbrake_vk) {
        buttons |= A;
    }

    if any_bound_vk_held(keys, mb, &cfg.focus_vks) {
        buttons |= LEFT_STICK | RIGHT_STICK;
    }

    let mouse_claimed = |vk: u8| {
        cfg.buttons.iter().any(|&(k, _)| k == vk)
            || cfg.focus_vks.contains(&vk)
            || (handbrake_active && cfg.handbrake_vk == vk)
            || (direct_active && cfg.right_stick_mouse_vk == vk)
            || cfg.analog_toggle_vk == vk
            || cfg.left_trigger_vk == vk
            || cfg.right_trigger_vk == vk
            || cfg.walk_vks.contains(&vk)
            || cfg.soft_trigger_vks.contains(&vk)
            || cfg.left_drag_vks.contains(&vk)
            || cfg.right_drag_vks.contains(&vk)
            || is_move_vk(cfg, vk)
            || [
                &cfg.right_stick_up,
                &cfg.right_stick_down,
                &cfg.right_stick_left,
                &cfg.right_stick_right,
            ]
            .iter()
            .any(|vks| vks.contains(&vk))
            || (in_vehicle
                && (cfg.horn_vks.contains(&vk)
                    || cfg.radio_vks.contains(&vk)
                    || cfg.headlights_vks.contains(&vk)))
    };
    if mb & MB_MIDDLE != 0 && !mouse_claimed(0x04) {
        buttons |= RIGHT_STICK;
    }
    if mb & MB_X1 != 0 && !mouse_claimed(0x05) {
        buttons |= LEFT_SHOULDER;
    }
    if mb & MB_X2 != 0 && !mouse_claimed(0x06) {
        buttons |= RIGHT_SHOULDER;
    }
    buttons
}

fn apply_driving_overrides(
    cfg: &Bindings,
    keys: &[KeyState],
    mb: u32,
    radial_wheel_active: bool,
    cinematic: bool,
    buttons: &mut u32,
    left_trigger: &mut f32,
    right_trigger: &mut f32,
    left_y: &mut f32,
) {
    let on = |vk: u8| -> f32 {
        if key_held(keys, vk) {
            1.0
        } else {
            0.0
        }
    };
    // Move up / down are gas / brake, Shift / Ctrl lean, and the handbrake key
    // sends A (in `eval_buttons`). In normal driving, LMB fires RB without RMB
    // strobing the LB wheel; in Cinematic Camera, RMB / LMB stay LT / RT so
    // `SPEED 1 / 2 / 3 [RMB] [LMB]` prompts work directly alongside W / S.
    // While the radial wheel is open, leave the on-foot LT / RT triggers
    // (RMB / LMB) intact for cycling items inside a slot without letting W / S
    // latch the triggers or LMB fire RB.
    if !radial_wheel_active {
        if cinematic {
            *left_trigger = (*left_trigger).max(held_f32(keys, mb, &cfg.move_down));
            *right_trigger = (*right_trigger).max(held_f32(keys, mb, &cfg.move_up));
        } else {
            *left_trigger = on(cfg.left_trigger_vk).max(held_f32(keys, mb, &cfg.move_down));
            *right_trigger = on(cfg.right_trigger_vk).max(held_f32(keys, mb, &cfg.move_up));
            if (mb & MB_LEFT) != 0 {
                *buttons |= RIGHT_SHOULDER;
            }
        }
    }
    // Lean only with the gameplay camera; in a non-gameplay one the move keys
    // keep the left stick (menu up / down) and Shift / Ctrl their bindings.
    if !cinematic {
        *left_y = on(0x10) - on(0x11);
    }
}

/// The game's stick dead zone, cleared radially for the puzzle drag (as the
/// mouse-look curve does) so a small drag already registers its direction.
const DRAG_DEAD_ZONE: f32 = 0.24;
/// Drags shorter than this (stick units) stay centered.
const DRAG_REST: f32 = 0.02;
const DEFAULT_DRAG_RANGE: f32 = 400.0;

/// `stick_drag_range` / `LARP_STICK_DRAG_RANGE`: mouse counts from the center
/// to a full stick (400 by default: about half an inch at 800 DPI).
static DRAG_RANGE_BITS: AtomicU32 = AtomicU32::new(0);
/// `flight_mouse` / `LARP_FLIGHT_MOUSE` (off by default): in the pilot's seat
/// (with flight keys bound) the mouse flies (pitch / roll on the left stick)
/// instead of turning the camera, like the classic PC "mouse control for flying".
static FLIGHT_MOUSE: AtomicBool = AtomicBool::new(false);
/// `analog_trigger_toggle` in `controls.ini` (default `F11` = `0x7A`; `none` disables).
const DEFAULT_ANALOG_TRIGGER_TOGGLE_VK: u8 = 0x7A;
/// `analog_trigger_ms` in `controls.ini`: full 0%..100% ramp time with arrow keys.
const DEFAULT_ANALOG_TRIGGER_MS: u32 = 1000;
/// Fractional trigger step per standard 120-unit mouse-wheel detent (5%).
const ANALOG_TRIGGER_WHEEL_STEP: f32 = 0.05;
static ANALOG_TRIGGER_MS: AtomicU32 = AtomicU32::new(DEFAULT_ANALOG_TRIGGER_MS);

/// On-demand analog trigger mode (toggled with `F11`, always starts off).
/// Lets keyboard/mouse players hold exact fractional `LT` and `RT` values
/// independently for RPM-hold, safe-drilling, or any other partial-trigger
/// minigame without altering normal driving or on-foot controls while off.
#[derive(Clone, Copy, Debug, Default, PartialEq)]
struct AnalogTriggerState {
    active: bool,
    lt: f32,
    rt: f32,
    prev_toggle: bool,
    last_us: u64,
    shown_hud: Option<(u8, u8, u8)>,
}

impl AnalogTriggerState {
    fn reset(&mut self) {
        self.active = false;
        self.lt = 0.0;
        self.rt = 0.0;
        self.last_us = 0;
    }

    #[allow(clippy::too_many_arguments)]
    fn step(
        &mut self,
        toggle_held: bool,
        up: bool,
        down: bool,
        left: bool,
        right: bool,
        wheel_delta: i32,
        shift_held: bool,
        now_us: u64,
        ramp_ms: u32,
    ) -> (bool, f32, f32, bool) {
        let toggled = toggle_held && !self.prev_toggle;
        self.prev_toggle = toggle_held;
        if toggled {
            self.active = !self.active;
            self.lt = 0.0;
            self.rt = 0.0;
            self.last_us = if self.active { now_us } else { 0 };
            return (self.active, 0.0, 0.0, true);
        }
        if !self.active {
            return (false, 0.0, 0.0, false);
        }
        let dt_s = if self.last_us == 0 {
            0.0
        } else {
            now_us.saturating_sub(self.last_us).min(100_000) as f32 / 1_000_000.0
        };
        self.last_us = now_us;
        let rate = 1000.0 / (ramp_ms.clamp(150, 5000) as f32);
        let rt_dir = f32::from(up) - f32::from(down);
        let lt_dir = f32::from(right) - f32::from(left);
        self.rt = (self.rt + rt_dir * rate * dt_s).clamp(0.0, 1.0);
        self.lt = (self.lt + lt_dir * rate * dt_s).clamp(0.0, 1.0);
        if wheel_delta != 0 {
            let delta = (wheel_delta as f32 / 120.0) * ANALOG_TRIGGER_WHEEL_STEP;
            if shift_held {
                self.lt = (self.lt + delta).clamp(0.0, 1.0);
            } else {
                self.rt = (self.rt + delta).clamp(0.0, 1.0);
            }
        }
        (true, self.lt, self.rt, false)
    }
}

static ANALOG_TRIGGERS: Mutex<AnalogTriggerState> = Mutex::new(AnalogTriggerState {
    active: false,
    lt: 0.0,
    rt: 0.0,
    prev_toggle: false,
    last_us: 0,
    shown_hud: None,
});

/// Compact top-center HUD panel shown only while Analog Trigger Mode (`F11`) is active.
fn analog_trigger_panel(lt_pct: u8, rt_pct: u8, toggle_vk: u8) -> larp_gpu::overlay::Panel {
    use larp_gpu::overlay::{Band, Panel, Row, Span, Tone};
    const COLUMNS: u16 = 42;
    let toggle_name = vk_name(toggle_vk);
    let title = format!("Analog Triggers ({toggle_name} off)");
    let rt_val = format!("RT {rt_pct:>3}%");
    let lt_val = format!("LT {lt_pct:>3}%");
    let rt_fill = ((u32::from(rt_pct) * u32::from(u16::MAX)) / 100) as u16;
    let lt_fill = ((u32::from(lt_pct) * u32::from(u16::MAX)) / 100) as u16;
    Panel {
        columns: COLUMNS,
        rows: vec![
            Row {
                band: Band::Plain,
                spans: vec![
                    Span { column: 0, text: title, tone: Tone::Heading },
                    Span {
                        column: COLUMNS.saturating_sub(rt_val.len() as u16),
                        text: rt_val,
                        tone: Tone::Value,
                    },
                ],
            },
            Row {
                band: Band::Meter {
                    parts: vec![(rt_fill, [120, 170, 255])],
                    mark: None,
                    thick: 4,
                },
                spans: Vec::new(),
            },
            Row {
                band: Band::Plain,
                spans: vec![
                    Span {
                        column: 0,
                        text: "RT Wheel/Up-Dn  LT Shift+Wheel/L-R".to_owned(),
                        tone: Tone::Dim,
                    },
                    Span {
                        column: COLUMNS.saturating_sub(lt_val.len() as u16),
                        text: lt_val,
                        tone: Tone::Value,
                    },
                ],
            },
            Row {
                band: Band::Meter {
                    parts: vec![(lt_fill, [120, 220, 160])],
                    mark: None,
                    thick: 4,
                },
                spans: Vec::new(),
            },
        ],
    }
    .fit(COLUMNS)
}

fn sync_analog_trigger_hud(state: &mut AnalogTriggerState, toggle_vk: u8) {
    if state.active {
        let lt_pct = (state.lt * 100.0).round().clamp(0.0, 100.0) as u8;
        let rt_pct = (state.rt * 100.0).round().clamp(0.0, 100.0) as u8;
        if state.shown_hud != Some((lt_pct, rt_pct, toggle_vk)) {
            state.shown_hud = Some((lt_pct, rt_pct, toggle_vk));
            larp_gpu::overlay::show_at_top(analog_trigger_panel(lt_pct, rt_pct, toggle_vk));
        }
    } else if state.shown_hud.take().is_some() {
        larp_gpu::overlay::hide_top();
    }
}

/// Where the puzzle drag has put each stick (raw, before the dead-zone clear),
/// and whether the right drag is the one pressed last.
#[derive(Clone, Copy, Debug, Default, PartialEq)]
struct DragSticks {
    left: Option<(f32, f32)>,
    right: Option<(f32, f32)>,
    right_newest: bool,
}

static DRAG: Mutex<DragSticks> = Mutex::new(DragSticks { left: None, right: None, right_newest: false });

/// The stick's place after `dx`, `dy` mouse counts: `range` counts make a
/// full stick, mouse up is stick up (unless `invert_y`), and it stays inside
/// the unit circle, so circling the mouse turns the stick round its rim.
fn drag_step(pos: (f32, f32), dx: f32, dy: f32, range: f32, invert_y: bool) -> (f32, f32) {
    let y_sign = if invert_y { 1.0 } else { -1.0 };
    normalize_unit_circle(pos.0 + dx / range, pos.1 + dy * y_sign / range)
}

/// The stick a drag place gives the game: centered while short, else its
/// direction kept and its length lifted past the dead zone.
fn drag_output(pos: (f32, f32)) -> (f32, f32) {
    let len = pos.0.hypot(pos.1);
    if len < DRAG_REST {
        return (0.0, 0.0);
    }
    let out = DRAG_DEAD_ZONE + (1.0 - DRAG_DEAD_ZONE) * len.min(1.0);
    (pos.0 / len * out, pos.1 / len * out)
}

/// Advances one stick's drag: held, it starts at the center and follows the
/// mouse; released, it is gone (the stick recenters).
fn advance_drag(slot: &mut Option<(f32, f32)>, held: bool, dx: f32, dy: f32, range: f32, invert_y: bool) -> Option<(f32, f32)> {
    if !held {
        *slot = None;
        return None;
    }
    let pos = drag_step(slot.unwrap_or((0.0, 0.0)), dx, dy, range, invert_y);
    *slot = Some(pos);
    Some(drag_output(pos))
}

/// Advances both drags. With both held, the mouse moves only the one pressed
/// last and the other stays where it was left, so a two-stick puzzle
/// (hotwiring: each stick held at its own spot) can be set one stick at a time.
fn advance_drags(d: &mut DragSticks, left_held: bool, right_held: bool, dx: f32, dy: f32, range: f32, invert_y: bool) -> (Option<(f32, f32)>, Option<(f32, f32)>) {
    if right_held && d.right.is_none() {
        d.right_newest = true;
    }
    if left_held && d.left.is_none() {
        d.right_newest = false;
    }
    let both = left_held && right_held;
    let (left_moves, right_moves) = (!both || !d.right_newest, !both || d.right_newest);
    let delta = |moves: bool| if moves { (dx, dy) } else { (0.0, 0.0) };
    let (ldx, ldy) = delta(left_moves);
    let (rdx, rdy) = delta(right_moves);
    (
        advance_drag(&mut d.left, left_held, ldx, ldy, range, invert_y),
        advance_drag(&mut d.right, right_held, rdx, rdy, range, invert_y),
    )
}

fn drag_range() -> f32 {
    match DRAG_RANGE_BITS.load(Ordering::Relaxed) {
        0 => DEFAULT_DRAG_RANGE,
        bits => f32::from_bits(bits),
    }
}

/// `eval_buttons` in the pilot's seat: keys bound to flying do that only.
fn eval_flight_buttons(cfg: &Bindings, keys: &[KeyState], mb: u32, direct_active: bool) -> u32 {
    let mut free = Bindings {
        buttons: cfg.buttons.iter().copied().filter(|&(vk, _)| !cfg.flight.claims(vk)).collect(),
        focus_vks: cfg.focus_vks.iter().copied().filter(|&vk| !cfg.flight.claims(vk)).collect(),
        ..cfg.clone()
    };
    // A mouse button bound to flying does not also press its stand-in pad button.
    let mut mb_free = mb;
    for (vk, bit) in [(0x04, MB_MIDDLE), (0x05, MB_X1), (0x06, MB_X2)] {
        if cfg.flight.claims(vk) {
            mb_free &= !bit;
        }
    }
    free.walk_vks.clear();
    free.soft_trigger_vks.clear();
    eval_buttons(&free, keys, mb_free, false, false, direct_active)
}

/// The pilot's-seat keys on the pad the game's aircraft read (RT / LT throttle
/// or climb / descend, X / B yaw, the left stick pitch and roll, RB fire, L3
/// the landing gear). Move keys that are not flight
/// keys still move the left stick; LMB / RMB stay RT / LT unless claimed by
/// a flight binding.
#[allow(clippy::too_many_arguments)]
fn apply_flight_overrides(
    cfg: &Bindings,
    keys: &[KeyState],
    mb: u32,
    buttons: &mut u32,
    left_trigger: &mut f32,
    right_trigger: &mut f32,
    left_x: &mut f32,
    left_y: &mut f32,
) {
    let f = &cfg.flight;
    let held = |vks: &[u8]| held_f32(keys, mb, vks);
    let free = |vks: &[u8]| -> f32 {
        if vks.iter().any(|&vk| !f.claims(vk) && bound_vk_held(keys, mb, vk)) { 1.0 } else { 0.0 }
    };
    *left_x = (held(&f.roll_right) - held(&f.roll_left) + free(&cfg.move_right) - free(&cfg.move_left)).clamp(-1.0, 1.0);
    *left_y = (held(&f.pitch_down) - held(&f.pitch_up) + free(&cfg.move_up) - free(&cfg.move_down)).clamp(-1.0, 1.0);
    *right_trigger = right_trigger.max(held(&f.throttle_up));
    *left_trigger = left_trigger.max(held(&f.throttle_down));
    // the game's aircraft scheme (as documented in upstream PRs #482 and #794):
    // yaw left / right are X / B, fire is RB, the landing gear is L3.
    if held(&f.yaw_left) > 0.0 {
        *buttons |= X;
    }
    if held(&f.yaw_right) > 0.0 {
        *buttons |= B;
    }
    if held(&f.fire) > 0.0 {
        *buttons |= RIGHT_SHOULDER;
    }
    if held(&f.gear) > 0.0 {
        *buttons |= LEFT_STICK;
    }
}

/// Of a key axis and a mouse axis, the one pushed further.
fn stronger(key: f32, mouse: f32) -> f32 {
    if mouse.abs() > key.abs() { mouse } else { key }
}

/// A mouse button went down (its window message): held, and pressed since
/// the last poll, in one step.
fn mouse_down(bit: u32) {
    MOUSE_BUTTONS.fetch_or(bit | bit << PRESSED_SHIFT, Ordering::Relaxed);
}

/// The mouse buttons a poll sees: held now, or pressed since the last poll.
/// Reading them and taking the presses is one step, so a press the poll sees
/// held is taken with it and can't show again after its up.
fn polled_mouse_buttons(captured: bool) -> u32 {
    let state = MOUSE_BUTTONS.fetch_and(HELD, Ordering::Relaxed);
    if captured {
        (state | state >> PRESSED_SHIFT) & HELD
    } else {
        0
    }
}

/// One wheel notch (`WHEEL_DELTA`, 120) a press, and a poll with none
/// between two, so quick notches stay presses of their own (`taps` keeps
/// them for the title) instead of merging into one long press. At most
/// [`WHEEL_BACKLOG`] notches wait. Up / away from the player is positive.
fn wheel_press() -> i32 {
    const NOTCH: i32 = 120;
    if WHEEL_GAP.swap(false, Ordering::Relaxed) {
        return 0;
    }
    let mut notch = 0;
    let _ = WHEEL_ACCUM.fetch_update(Ordering::Relaxed, Ordering::Relaxed, |acc| {
        notch = acc.clamp(-NOTCH, NOTCH);
        let most = WHEEL_BACKLOG * NOTCH;
        Some((acc - notch).clamp(-most, most))
    });
    WHEEL_GAP.store(notch != 0, Ordering::Relaxed);
    notch
}

/// Wheel notches kept for later presses: a quick spin's, not a long scroll's.
const WHEEL_BACKLOG: i32 = 8;

/// Whether the last poll aimed as `scroll_scope_zoom` reads it ([`note_scope_zoom_aim`]).
static SCOPE_ZOOM_AIM: AtomicBool = AtomicBool::new(false);

/// With `scroll_scope_zoom` on, each poll's aim (`LT` past half-pull, no radial wheel or
/// map open, on foot where the seat is read): when aiming starts or ends, the wheel's
/// waiting notches ([`WHEEL_BACKLOG`]) are dropped. A notch's button is picked when it
/// is handed out, so without this notches spun before aiming would zoom, and notches
/// spun to zoom would step D-Pad Left / Right once aiming ended.
fn note_scope_zoom_aim(aim: bool) {
    if SCOPE_ZOOM_AIM.swap(aim, Ordering::Relaxed) != aim {
        WHEEL_ACCUM.store(0, Ordering::Relaxed);
    }
}

/// Evaluates a trigger (`LT` or `RT`) from its configured bind and its hard
/// mouse-button fallback (`MB_RIGHT` / `MB_LEFT`). Rebinding the trigger to a
/// mouse button frees the hard mouse button; in the pilot's seat, any key or
/// mouse button claimed by `flight` (e.g. `flight_fire = Mouse1`) is suppressed
/// here so it does not bleed into throttle/brake.
fn trigger_for_seat(
    keys: &[KeyState],
    mb: u32,
    vk: u8,
    hard_bit: u32,
    hard_vk: u8,
    flying: bool,
    flight: &FlightBinds,
) -> f32 {
    if !(flying && flight.claims(vk)) && bound_vk_held(keys, mb, vk) {
        1.0
    } else if !is_mouse_vk(vk) && !(flying && flight.claims(hard_vk)) && mb & hard_bit != 0 {
        1.0
    } else {
        0.0
    }
}

/// Keyboard fallback for the right stick (default `I/J/K/L`, rebindable in
/// F10), normalized to the unit circle, used while the mouse is idle. Mouse
/// buttons count too, like every other binding. While flying, any key claimed
/// by a pilot-seat flight bind (e.g. `flight_pitch_down = I`) is excluded so
/// aircraft controls do not spin the camera.
fn keyboard_right_stick(cfg: &Bindings, keys: &[KeyState], mb: u32, flying: bool) -> (f32, f32) {
    let axis = |vks: &[u8]| -> f32 {
        if vks.iter().any(|&vk| !(flying && cfg.flight.claims(vk)) && bound_vk_held(keys, mb, vk)) {
            1.0
        } else {
            0.0
        }
    };
    normalize_unit_circle(
        axis(&cfg.right_stick_right) - axis(&cfg.right_stick_left),
        axis(&cfg.right_stick_up) - axis(&cfg.right_stick_down),
    )
}

/// Maps accumulated mouse-wheel notches to pad buttons: D-pad Left/Right by
/// default, or LB/RB (`LEFT_SHOULDER`/`RIGHT_SHOULDER`) while the radial wheel
/// is open when `wheel_radial_panels` / `LARP_WHEEL_RADIAL_PANELS` is enabled (#5304).
fn wheel_scroll_buttons(wheel: i32, wheel_open: bool, radial_panels: bool) -> u32 {
    if wheel > 0 {
        if wheel_open && radial_panels { LEFT_SHOULDER } else { LEFT }
    } else if wheel < 0 {
        if wheel_open && radial_panels { RIGHT_SHOULDER } else { RIGHT }
    } else {
        0
    }
}

/// Scales active left/right triggers while the `soft_trigger` modifier is held
/// so keyboard/mouse players can hold partial trigger deflection in precision
/// minigames such as vault cracking (#5553).
///
/// Note on ADS sensitivity: [`is_armed_aiming`] requires `left_trigger > 0.5`,
/// so holding `soft_trigger` with `soft_trigger_scale <= 0.5` (including the
/// `0.45` default) uses ordinary unscaled look sensitivity, while scales
/// `> 0.5` keep `ads_sensitivity` active.
fn apply_soft_trigger(held: bool, scale: f32, left_trigger: &mut f32, right_trigger: &mut f32) {
    if !held {
        return;
    }
    let s = scale.clamp(0.05, 0.95);
    *left_trigger *= s;
    *right_trigger *= s;
}

/// Whether the player is actively aiming an equipped weapon on foot (`LT > 0.5`).
fn is_armed_aiming(on_foot: bool, wheel_open: bool, unarmed: Option<bool>, left_trigger: f32) -> bool {
    on_foot && !wheel_open && unarmed == Some(false) && left_trigger > 0.5
}

/// Builds a `PadState` from PC Mouse & Keyboard when `LARP_CONTROLS=mnk` or mouse is captured.
pub(super) fn mnk_pad(keys: &mut Vec<KeyState>) -> (PadState, bool) {
    let cfg = load_config();

    let direct_active = crate::mousehook::active();
    let captured = CAPTURED.load(Ordering::Relaxed);
    let map_open = crate::mapmouse::is_map_active();
    MAP_OPEN_HINT.store(map_open, Ordering::Relaxed);
    LAST_MAP_POLL_US.store(super::now(), Ordering::Release);
    let wheel_open = crate::mousehook::refresh_radial_wheel_cache();

    let mb = polled_mouse_buttons(captured);

    // Where the player sits, read only when a seat feature is on.
    let force_on_foot = FORCE_ON_FOOT_MODE.load(Ordering::Relaxed);
    let seat_queried = !force_on_foot && (crate::vehicle::keyboard_driving() || cfg.flight.any());
    let seat = if seat_queried {
        crate::vehicle::seat()
    } else {
        crate::vehicle::Seat::None
    };
    let driving = crate::vehicle::keyboard_driving() && seat == crate::vehicle::Seat::Driver;
    let flying = cfg.flight.any() && seat == crate::vehicle::Seat::AircraftPilot;
    let flight_mouse = flying && captured && !map_open && FLIGHT_MOUSE.load(Ordering::Relaxed);

    // Right-Stick mouse hold (default Alt) and puzzle drag (`left_stick_drag` / `right_stick_drag`):
    // temporarily pause direct camera look and steer the analog stick directly with the mouse,
    // yielding to Windows Alt system chords (`Alt+Enter`, `Alt+Tab`, `Alt+F4`).
    let (rs_mouse_held, left_drag_held, right_drag_held) =
        mouse_stick_holds(&cfg, keys, mb, direct_active, captured, map_open);
    // The mouse is on a stick now, not the direct camera.
    let mouse_on_pad = rs_mouse_held || left_drag_held || right_drag_held || flight_mouse;
    let was_on_pad = RIGHT_STICK_MOUSE_ACTIVE.swap(mouse_on_pad, Ordering::Relaxed);
    static WAS_WHEEL_OPEN: AtomicBool = AtomicBool::new(false);
    let was_wheel = WAS_WHEEL_OPEN.swap(wheel_open, Ordering::Relaxed);
    if mouse_on_pad != was_on_pad || wheel_open != was_wheel {
        crate::mousehook::clear_motion();
        reset_look_filter();
    }

    // On-demand Analog Trigger Mode (default F11, off at launch): claims arrow keys
    // (Up/Down -> RT, Left/Right -> LT) and wheel (when outside map/radial wheel)
    // without touching normal driving or on-foot controls while off.
    let toggle_vk = cfg.analog_toggle_vk;
    let toggle_held = toggle_vk != 0 && bound_vk_held(keys, mb, toggle_vk);
    let (analog_active, analog_lt, analog_rt) = {
        let mut at = ANALOG_TRIGGERS.lock().unwrap_or_else(|e| e.into_inner());
        if toggle_vk == 0 && at.active {
            at.reset();
        }
        let wheel_delta = if at.active && !toggle_held && !map_open && !wheel_open {
            WHEEL_GAP.store(false, Ordering::Relaxed);
            WHEEL_ACCUM.swap(0, Ordering::Relaxed)
        } else {
            0
        };
        let (active, lt, rt, toggled) = at.step(
            toggle_held,
            !map_open && key_held(keys, 0x26),
            !map_open && key_held(keys, 0x28),
            !map_open && key_held(keys, 0x25),
            !map_open && key_held(keys, 0x27),
            wheel_delta,
            key_held(keys, 0x10),
            super::now(),
            ANALOG_TRIGGER_MS.load(Ordering::Relaxed),
        );
        if toggled {
            WHEEL_ACCUM.store(0, Ordering::Relaxed);
            WHEEL_GAP.store(false, Ordering::Relaxed);
        }
        sync_analog_trigger_hud(&mut at, toggle_vk);
        (active, lt, rt)
    };
    // Only a mapped keyboard owns the toggle. Leave map navigation and zoom to the map.
    let analog_active = analog_active && !map_open;
    if analog_active || toggle_held {
        keys.retain(|k| {
            !(key_matches(k.virtual_key, toggle_vk)
                || (analog_active && matches!(k.virtual_key, 0x25..=0x28)))
        });
    }

    let vehicle_ui = driving && crate::vehicle::is_ui_open();
    let cinematic = driving && (vehicle_ui || crate::vehicle::is_cinematic_camera_active());
    let mut buttons = if flying {
        eval_flight_buttons(&cfg, keys, mb, direct_active)
    } else {
        eval_buttons(&cfg, keys, mb, driving && !vehicle_ui, cinematic, direct_active)
    };

    // Triggers: a mouse-button bind (e.g. `rt = Mouse4`) is read from the
    // mouse buttons; the hard LMB/RMB claims only stand while that trigger
    // is not itself bound to a mouse button and, in the pilot's seat, while no
    // flight binding (e.g. `flight_fire = Mouse1`) claims that key or button.
    let mut left_trigger =
        trigger_for_seat(keys, mb, cfg.left_trigger_vk, MB_RIGHT, 0x02, flying, &cfg.flight);
    let mut right_trigger =
        trigger_for_seat(keys, mb, cfg.right_trigger_vk, MB_LEFT, 0x01, flying, &cfg.flight);
    if !driving && !flying && any_bound_vk_held(keys, mb, &cfg.soft_trigger_vks) {
        let scale = match SOFT_TRIGGER_SCALE_BITS.load(Ordering::Relaxed) {
            0 => DEFAULT_SOFT_TRIGGER_SCALE,
            bits => f32::from_bits(bits),
        };
        apply_soft_trigger(true, scale, &mut left_trigger, &mut right_trigger);
    }
    let scroll_zoom_on = SCROLL_SCOPE_ZOOM.load(Ordering::Relaxed);
    if scroll_zoom_on {
        // The seat only where it is read anyway: elsewhere aiming counts as on foot here.
        note_scope_zoom_aim(
            !analog_active
                && !wheel_open
                && !map_open
                && left_trigger > 0.5
                && (!seat_queried || seat == crate::vehicle::Seat::None),
        );
    }
    let wheel = if analog_active && !map_open && !wheel_open { 0 } else { wheel_press() };
    if wheel != 0 {
        let zoom_seat = if scroll_zoom_on
            && !seat_queried
            && !force_on_foot
            && !wheel_open
            && !map_open
            && left_trigger > 0.5
        {
            crate::vehicle::seat()
        } else {
            seat
        };
        let scope_zoom = scroll_scope_zoom_active(
            scroll_zoom_on,
            zoom_seat,
            wheel_open,
            map_open,
            left_trigger,
        );
        // Scope zoom never stands with the radial wheel open, so it and
        // `wheel_radial_panels` (LB / RB there) never both claim a notch.
        buttons |= if scope_zoom {
            wheel_button_for(wheel, true)
        } else {
            wheel_scroll_buttons(wheel, wheel_open, WHEEL_RADIAL_PANELS.load(Ordering::Relaxed))
        };
    }
    let mut left_y = held_f32(keys, mb, &cfg.move_up) - held_f32(keys, mb, &cfg.move_down);
    let mut left_x = held_f32(keys, mb, &cfg.move_right) - held_f32(keys, mb, &cfg.move_left);
    if driving {
        apply_driving_overrides(
            &cfg,
            keys,
            mb,
            wheel_open,
            cinematic,
            &mut buttons,
            &mut left_trigger,
            &mut right_trigger,
            &mut left_y,
        );
    } else if flying {
        apply_flight_overrides(
            &cfg,
            keys,
            mb,
            &mut buttons,
            &mut left_trigger,
            &mut right_trigger,
            &mut left_x,
            &mut left_y,
        );
    }

    // The world map's clicks (`crate::mapmouse`): short presses of A, B, X,
    // LB, RB and the triggers.
    let map = crate::mapmouse::pad();
    for (pressed, bit) in [
        (map.a, A),
        (map.b, B),
        (map.x, X),
        (map.left_shoulder, LEFT_SHOULDER),
        (map.right_shoulder, RIGHT_SHOULDER),
    ] {
        if pressed {
            buttons |= bit;
        }
    }
    if map.left_trigger {
        left_trigger = 1.0;
    }
    if map.right_trigger {
        right_trigger = 1.0;
    }
    if analog_active {
        left_trigger = left_trigger.max(analog_lt);
        right_trigger = right_trigger.max(analog_rt);
    }

    // Weapon-aware extras (off unless asked): unarmed LMB melee, and the
    // aiming sensitivity. The weapon is read only when one of them is on.
    let weapon_extras = LMB_MELEE.load(Ordering::Relaxed) || ads_multiplier() != 1.0;
    let on_foot = weapon_extras && crate::vehicle::seat() == crate::vehicle::Seat::None;
    let unarmed = if weapon_extras && on_foot { crate::vehicle::is_unarmed() } else { None };
    apply_lmb_melee(on_foot, wheel_open, mb, LMB_MELEE.load(Ordering::Relaxed), unarmed, &mut buttons);
    ARMED_AIMING.store(
        is_armed_aiming(on_foot, wheel_open, unarmed, left_trigger),
        Ordering::Relaxed,
    );

    let (pending_dx, pending_dy) = take_raw_motion();
    let dx = pending_dx as f32;
    let dy = pending_dy as f32;
    let sens = camera_look_sensitivity();
    let invert_y = INVERT_Y.load(Ordering::Relaxed);
    let (left_drag, right_drag) = {
        let mut d = DRAG.lock().unwrap_or_else(|e| e.into_inner());
        advance_drags(&mut d, left_drag_held, right_drag_held, dx, dy, drag_range(), invert_y)
    };
    // With the direct camera (LARP_MOUSE_CAMERA=direct) live, the mouse turns the camera
    // itself (`mousehook`), not the stick; in menus, the map, the weapon wheel, and while
    // holding `right_stick_mouse` (Alt) for minigames it stays here.
    let (mut rx, mut ry) = if let Some(r) = right_drag {
        r
    } else if left_drag.is_some() {
        (0.0, 0.0)
    } else if flight_mouse {
        let (mx, my) = smooth_mouse_stick(dx, dy, sens, invert_y);
        left_x = stronger(left_x, mx);
        left_y = stronger(left_y, my);
        (0.0, 0.0)
    } else if !rs_mouse_held && !live_right_stick() && crate::mousehook::camera_live() {
        (0.0, 0.0)
    } else if crate::mapmouse::wheel_only() && MAP_OPEN_HINT.load(Ordering::Relaxed) {
        // On the map with `LARP_MAP_MOUSE=wheel` the mouse moves nothing.
        (0.0, 0.0)
    } else {
        smooth_mouse_stick(dx, dy, sens, invert_y)
    };

    // Keyboard fallback for right stick (I/J/K/L by default), normalized to a
    // unit circle so diagonal minigame sweeps do not exceed full stick deflection.
    // Skip keys claimed by aircraft flight bindings while in the pilot seat.
    if rx == 0.0 && ry == 0.0 {
        (rx, ry) = keyboard_right_stick(&cfg, keys, mb, flying);
    }

    if !driving && !flying && cfg.walk_vks.iter().any(|&vk| bound_vk_held(keys, mb, vk)) {
        let scale = match WALK_SCALE_BITS.load(Ordering::Relaxed) {
            0 => DEFAULT_WALK_SCALE,
            bits => f32::from_bits(bits),
        };
        (left_x, left_y) = walk_stick(left_x, left_y, scale);
    }
    if let Some(l) = left_drag {
        (left_x, left_y) = l;
    }

    let pad = PadState { buttons, left_trigger, right_trigger, left_x, left_y, right_x: rx, right_y: ry };
    (pad, analog_active)
}

#[cfg(test)]
pub(crate) static INPUT_TEST_LOCK: Mutex<()> = Mutex::new(());

#[cfg(test)]
pub(crate) fn test_lock() -> std::sync::MutexGuard<'static, ()> {
    INPUT_TEST_LOCK.lock().unwrap_or_else(|e| e.into_inner())
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    #[cfg(windows)]
    fn gamepad_cursor_hides_only_over_foreground_client_area() {
        use windows_sys::Win32::UI::WindowsAndMessaging as wm;
        assert!(should_hide_pad_cursor(wm::WM_SETCURSOR, wm::HTCLIENT as isize, true));
        assert!(!should_hide_pad_cursor(wm::WM_SETCURSOR, wm::HTCAPTION as isize, true));
        assert!(!should_hide_pad_cursor(wm::WM_SETCURSOR, wm::HTLEFT as isize, true));
        assert!(!should_hide_pad_cursor(wm::WM_SETCURSOR, wm::HTCLIENT as isize, false));
        assert!(!should_hide_pad_cursor(wm::WM_MOUSEMOVE, wm::HTCLIENT as isize, true));
    }

    #[test]
    fn the_clip_is_checked_at_most_every_50_ms_unless_forced() {
        assert!(clip_check_due(1_000_000, 0, false));
        assert!(!clip_check_due(1_000_000 + CLIP_CHECK_US - 1, 1_000_000, false));
        assert!(clip_check_due(1_000_000 + CLIP_CHECK_US, 1_000_000, false));
        assert!(clip_check_due(1_000_001, 1_000_000, true));
    }

    #[test]
    fn a_minimized_window_has_no_centre_to_clip_to() {
        assert_eq!(client_centre(0, 0, 3440, 1440), Some((1720, 720)));
        assert_eq!(client_centre(0, 0, 0, 0), None);
        assert_eq!(client_centre(10, 10, 10, 500), None);
    }

    fn ks(vk: u8) -> KeyState {
        KeyState {
            virtual_key: vk,
            ..Default::default()
        }
    }

    #[test]
    fn modern_map_default_keeps_menu_without_an_explicit_map_entry() {
        let cfg = build_bindings(&HashMap::new());
        let pressed_m = eval_buttons(&cfg, &[ks(b'M')], 0, false, false, false);

        assert_ne!(
            pressed_m & MENU,
            0,
            "default M should press menu: {pressed_m:#x}"
        );
        assert_eq!(
            pressed_m & VIEW,
            0,
            "default M should not press view: {pressed_m:#x}"
        );
    }

    #[test]
    fn reported_keyboard_bindings_do_not_cross_wire() {
        assert_eq!(parse_vk("cntrl"), Some(0x11));
        let custom = HashMap::from([
            ("map".to_owned(), "m".to_owned()),
            ("sprint".to_owned(), "shift".to_owned()),
            ("jump".to_owned(), "space".to_owned()),
            ("crouch".to_owned(), "cntrl".to_owned()),
        ]);
        let cfg = build_bindings(&custom);
        let pressed = |vk| eval_buttons(&cfg, &[ks(vk)], 0, false, false, false);

        let map = pressed(b'M');
        assert_ne!(map & VIEW, 0, "map key should open the map, not menu: {map:#x}");
        assert_eq!(map & MENU, 0, "map key must not press menu: {map:#x}");

        let sprint = pressed(0xA0); // left Shift; right Shift uses 0xA1
        assert_ne!(sprint & A, 0, "sprint key should press A: {sprint:#x}");
        assert_eq!(sprint & X, 0, "sprint key must not press X: {sprint:#x}");

        let jump = pressed(0x20);
        assert_ne!(jump & X, 0, "jump key should press X: {jump:#x}");
        assert_eq!(jump & A, 0, "jump key must not press A: {jump:#x}");

        let crouch = pressed(0xA2); // left Ctrl; right Ctrl uses 0xA3
        assert_ne!(crouch & LEFT_STICK, 0, "crouch key should press L3: {crouch:#x}");
        assert_eq!(crouch & A, 0, "crouch key must not press A: {crouch:#x}");

        let menu = pressed(0x1B);
        assert_ne!(menu & MENU, 0, "menu key should press menu: {menu:#x}");
        assert_eq!(menu & VIEW, 0, "menu key must not press view: {menu:#x}");
    }

    #[test]
    fn ini_parses_with_utf8_bom_comments_and_sections() {
        let raw = "\u{FEFF}sensitivity = 2.5 ; fast\r\n[Controls]\r\njump = E # remap jump\r\nsprint = LSHIFT\r\n";
        let map = parse_ini_text(raw);
        assert_eq!(map.get("sensitivity").map(String::as_str), Some("2.5"));
        assert_eq!(map.get("jump").map(String::as_str), Some("E"));
        assert_eq!(map.get("sprint").map(String::as_str), Some("LSHIFT"));
    }

    /// A controls.ini in UTF-16 (PowerShell 5's `>` and `Out-File`, Notepad's
    /// "Unicode") or in a code page (an accented comment saved as ANSI) is
    /// read, not skipped as if there were none.
    #[test]
    fn a_controls_ini_that_is_not_utf8_is_read() {
        let dir = std::env::temp_dir().join(format!("larp-controls-{}", std::process::id()));
        std::fs::create_dir_all(&dir).expect("a scratch folder");
        let text = "jump = E\r\nsensitivity = 2\r\n";
        let mut le = vec![0xFF, 0xFE];
        le.extend(text.encode_utf16().flat_map(u16::to_le_bytes));
        let mut be = vec![0xFE, 0xFF];
        be.extend(text.encode_utf16().flat_map(u16::to_be_bytes));
        let ansi = b"; touche \xE9\r\njump = E\r\nsensitivity = 2\r\n".to_vec();
        for (name, bytes) in [("le.ini", le), ("be.ini", be), ("ansi.ini", ansi)] {
            let path = dir.join(name);
            std::fs::write(&path, bytes).expect("the file written");
            let map = parse_ini_text(&read_controls(&path).unwrap_or_default());
            let value = |key: &str| map.get(key).cloned();
            assert_eq!(value("jump").as_deref(), Some("E"), "{name}");
            assert_eq!(value("sensitivity").as_deref(), Some("2"), "{name}");
        }
        assert_eq!(read_controls(&dir.join("missing.ini")), None);
        let _ = std::fs::remove_dir_all(&dir);
    }

    #[test]
    fn directional_controls_accept_comma_separated_alternatives() {
        use larp_core::pad::PadControl as C;
        let custom = parse_ini_text(
            "move_up = W, Up, W\nmove_down = S, Down\nmove_left = A, Left\nmove_right = D, Right\n",
        );
        let cfg = build_bindings(&custom);
        assert_eq!(cfg.move_up, vec![b'W', 0x26]);
        assert_eq!(cfg.move_down, vec![b'S', 0x28]);
        assert_eq!(cfg.move_left, vec![b'A', 0x25]);
        assert_eq!(cfg.move_right, vec![b'D', 0x27]);

        let bound = bound_keys_of(&cfg);
        assert_eq!(keys_of(&bound, C::LeftStickUp), vec![b'W', 0x26]);
        assert_eq!(keys_of(&bound, C::LeftStickDown), vec![b'S', 0x28]);
        assert_eq!(keys_of(&bound, C::LeftStickLeft), vec![b'A', 0x25]);
        assert_eq!(keys_of(&bound, C::LeftStickRight), vec![b'D', 0x27]);
        assert!(any_bound_vk_held(&[ks(0x26)], 0, &cfg.move_up));
        assert!(any_bound_vk_held(&[ks(b'W')], 0, &cfg.move_up));
        assert!(!any_bound_vk_held(&[ks(b'X')], 0, &cfg.move_up));

        let unbound = build_bindings(&parse_ini_text("move_up = none\n"));
        assert!(unbound.move_up.is_empty());
    }

    #[test]
    fn mouse_button_on_a_move_key_skips_its_default_pad_button() {
        use larp_core::pad::PadControl as C;
        let cfg = build_bindings(&parse_ini_text("move_up = W, Mouse4\n"));
        assert_eq!(cfg.move_up, vec![b'W', 0x05]);
        assert_eq!(eval_buttons(&cfg, &[], MB_X1, false, false, false) & LEFT_SHOULDER, 0);
        assert_eq!(eval_buttons(&cfg, &[], MB_X1, true, false, false) & LEFT_SHOULDER, 0);
        assert!(any_bound_vk_held(&[], MB_X1, &cfg.move_up));
        let bound = bound_keys_of(&cfg);
        assert!(!keys_of(&bound, C::LeftShoulder).contains(&0x05));
        assert!(keys_of(&bound, C::LeftStickUp).contains(&0x05));
    }

    #[test]
    fn reset_leaves_vehicle_auto_center_to_the_launcher() {
        // The settings store and launcher environment are process-wide. Give each
        // case its own test process and a real controls.ini with an old override.
        const CASE: &str = "LARP_TEST_RESET_CAMERA_EXPECTED";
        if let Ok(expected) = std::env::var(CASE) {
            let ini = PathBuf::from(std::env::var_os("LARP_CONTROLS_INI").unwrap());
            assert!(ini.starts_with(std::env::temp_dir()));
            assert_eq!(controls_path(), ini);
            assert_eq!(vehicle_auto_center_mode(), AutoCenterMode::Auto);
            let saved = reset_defaults().unwrap();
            assert_eq!(saved, ini);
            assert_eq!(vehicle_auto_center_mode().as_str(), expected);
            let text = std::fs::read_to_string(saved).unwrap();
            assert!(!parse_ini_text(&text).contains_key("vehicle_auto_center"));
            return;
        }

        let dir = std::env::temp_dir().join(format!("larp-reset-camera-{}", std::process::id()));
        std::fs::create_dir_all(&dir).unwrap();
        let ini = dir.join("controls.ini");
        let thread = std::thread::current();
        for (value, expected) in [("0", "off"), ("1", "on")] {
            std::fs::write(&ini, "vehicle_auto_center = auto\n").unwrap();
            let output = std::process::Command::new(std::env::current_exe().unwrap())
                .args(["--exact", thread.name().unwrap(), "--nocapture"])
                .env("LARP_VEHICLE_AUTO_CENTER", value)
                .env("LARP_CONTROLS_INI", &ini)
                .env(CASE, expected)
                .output()
                .unwrap();
            let stdout = String::from_utf8_lossy(&output.stdout);
            assert!(
                output.status.success() && stdout.contains("1 passed;"),
                "{stdout}{}",
                String::from_utf8_lossy(&output.stderr)
            );
        }
        std::fs::remove_dir_all(dir).unwrap();
    }

    #[test]
    fn reset_controls_text_preserves_keyboard_driving_on_and_off() {
        for (enabled, expected) in [(false, "0"), (true, "1")] {
            let parsed = parse_ini_text(&default_controls_ini_text(enabled));
            assert_eq!(
                parsed.get("keyboard_driving").map(String::as_str),
                Some(expected)
            );
        }
    }

    #[test]
    fn walk_key_is_unbound_by_default_and_read_from_controls_ini() {
        let none = build_bindings(&parse_ini_text("sprint = SHIFT\n"));
        if std::env::var("LARP_WALK_KEY").is_err() {
            assert!(none.walk_vks.is_empty());
        }
        let cfg = build_bindings(&parse_ini_text("walk = G, Mouse4\n"));
        assert_eq!(cfg.walk_vks, vec![b'G', 0x05]);
        let off = build_bindings(&parse_ini_text("walk = none\n"));
        assert!(off.walk_vks.is_empty());
    }

    #[test]
    fn profile_of_a_file_without_the_key_keeps_existing_files_working() {
        let mut text = "sensitivity = 2.0\n".to_owned();
        let mut entries = parse_ini_text(&text);
        assert_eq!(load_profile(&mut text, &mut entries), Profile::Classic);
        assert_eq!(entries.get("sensitivity").map(String::as_str), Some("2.0"));
        assert_eq!(parse_ini_text(&text), entries);
        assert!(matches_preset(&entries, Profile::Classic));
        // Bindings from before profiles: Custom, nothing is rewritten.
        assert_eq!(infer_profile(&parse_ini_text("sprint = Ctrl\n")), Profile::Custom);
        // A file that holds exactly the Classic PC layout is recognised as it.
        assert_eq!(infer_profile(&preset_entries(Profile::Classic)), Profile::Classic);
        let modern = parse_ini_text("profile = modern\n");
        assert_eq!(infer_profile(&modern), Profile::Modern);
    }

    #[test]
    fn profile_key_is_believed_only_while_bindings_match() {
        let mut classic = preset_entries(Profile::Classic);
        classic.insert("profile".to_owned(), "classic".to_owned());
        assert_eq!(infer_profile(&classic), Profile::Classic);
        classic.insert("jump".to_owned(), "J".to_owned());
        assert_eq!(infer_profile(&classic), Profile::Custom, "one edited binding");
        let mut modern = HashMap::new();
        modern.insert("profile".to_owned(), "modern".to_owned());
        assert_eq!(infer_profile(&modern), Profile::Modern);
        modern.insert("sprint".to_owned(), "Ctrl".to_owned());
        assert_eq!(infer_profile(&modern), Profile::Custom);
        // Custom stays Custom even if the bindings equal a preset.
        let mut custom = preset_entries(Profile::Classic);
        custom.insert("profile".to_owned(), "custom".to_owned());
        assert_eq!(infer_profile(&custom), Profile::Custom);
    }

    #[test]
    fn older_classic_files_take_the_mouse_shortcut_without_overwriting_edits() {
        for (name, jump, melee) in [("classic", "MOUSE3, B", None), ("an-older-name", "none", Some("MOUSE3, B"))] {
            let mut text = "sensitivity = 2.0\n".to_owned();
            let mut entries = preset_entries(Profile::Classic);
            entries.insert("profile".into(), name.into());
            entries.insert("jump".into(), jump.into());
            entries.insert("cover".into(), "Q".into());
            entries.insert("right_stick_drag".into(), "MOUSE5".into());
            if let Some(melee) = melee {
                entries.insert("melee".into(), melee.into());
            }
            for (key, value) in &entries {
                text = upsert_ini_key(&text, key, &[], value);
            }
            entries = parse_ini_text(&text);
            assert_eq!(load_profile(&mut text, &mut entries), Profile::Classic);
            assert_eq!(entries.get("cover").map(String::as_str), Some("Q, MOUSE3"));
            assert_eq!(entries.get("jump").map(String::as_str), Some("B"));
            assert_eq!(entries.get("right_stick_drag").map(String::as_str), Some("R, MOUSE5"));
            assert_eq!(entries.get("sensitivity").map(String::as_str), Some("2.0"));
            assert_eq!(parse_ini_text(&text), entries);
        }

        let mut text = "profile = classic\ncover = E\n".to_owned();
        let mut entries = parse_ini_text(&text);
        assert_eq!(load_profile(&mut text, &mut entries), Profile::Custom);
        assert_eq!(text, "profile = classic\ncover = E\n");
    }

    #[test]
    fn an_unknown_profile_name_on_the_classic_layout_loads_as_classic_unchanged() {
        // A file written with an older name for the Classic PC profile, layout untouched.
        let mut text = "sensitivity = 1.5\n".to_owned();
        let mut entries = preset_entries(Profile::Classic);
        entries.insert("profile".into(), "an-older-name".into());
        for (key, value) in &entries {
            text = upsert_ini_key(&text, key, &[], value);
        }
        entries = parse_ini_text(&text);
        let before = entries.clone();
        assert_eq!(load_profile(&mut text, &mut entries), Profile::Classic);
        for (key, value) in &before {
            assert_eq!(entries.get(key), Some(value), "{key} kept");
        }
        assert_eq!(parse_ini_text(&text), entries);

        // The same name on a layout that is neither preset stays the user's own.
        let mut text = "profile = an-older-name\ncover = E\n".to_owned();
        let mut entries = parse_ini_text(&text);
        assert_eq!(load_profile(&mut text, &mut entries), Profile::Custom);
        assert_eq!(text, "profile = an-older-name\ncover = E\n");
    }

    #[test]
    fn switching_profile_replaces_bindings_and_keeps_options() {
        let mut text = "# my file\nsensitivity = 2.5\nsprint = Ctrl\nA = Shift\nlb = Q\nprofile = custom\n".to_owned();
        let mut entries = parse_ini_text(&text);
        apply_profile_to(&mut text, &mut entries, Profile::Classic);
        let parsed = parse_ini_text(&text);
        assert_eq!(parsed, entries, "text and entries agree");
        assert_eq!(parsed.get("sensitivity").map(String::as_str), Some("2.5"));
        assert_eq!(parsed.get("sprint").map(String::as_str), Some("SPACE"));
        assert_eq!(parsed.get("crouch").map(String::as_str), Some("SHIFT"));
        assert!(!parsed.contains_key("a") && !parsed.contains_key("lb"));
        assert_eq!(parsed.get("profile").map(String::as_str), Some("classic"));
        assert!(text.contains("# my file"));
        assert_eq!(infer_profile(&parsed), Profile::Classic);

        apply_profile_to(&mut text, &mut entries, Profile::Modern);
        let parsed = parse_ini_text(&text);
        assert_eq!(parsed.get("profile").map(String::as_str), Some("modern"));
        assert!(!parsed.contains_key("jump") && !parsed.contains_key("horn"));
        assert_eq!(parsed.get("sensitivity").map(String::as_str), Some("2.5"));
        assert_eq!(infer_profile(&parsed), Profile::Modern);
        // Modern PC is exactly the default bindings.
        assert_eq!(build_bindings(&parsed), build_bindings(&HashMap::new()));

        // Custom keeps the bindings, only names them.
        let mut text = "jump = J\n".to_owned();
        let mut entries = parse_ini_text(&text);
        apply_profile_to(&mut text, &mut entries, Profile::Custom);
        assert_eq!(parse_ini_text(&text).get("jump").map(String::as_str), Some("J"));
        assert_eq!(infer_profile(&parse_ini_text(&text)), Profile::Custom);
    }

    #[test]
    fn classic_preset_only_uses_known_binding_keys_and_valid_keys() {
        let names = binding_key_names();
        for &(k, v) in CLASSIC_PRESET {
            assert!(names.contains(&k), "{k} is not a binding key");
            if !v.eq_ignore_ascii_case("none") {
                for part in v.split(',') {
                    assert!(parse_vk(part.trim()).is_some(), "{k} = {v}: bad key {part}");
                }
            }
        }
        assert_ne!(build_bindings(&preset_entries(Profile::Classic)), build_bindings(&HashMap::new()));
    }

    #[test]
    fn horn_and_radio_keys_act_only_in_a_vehicle() {
        let mut b = default_bindings();
        b.horn_vks = vec![b'G'];
        b.radio_vks = vec![b'Q'];
        // On foot: Q is cover (RB), G does nothing.
        assert_eq!(eval_buttons(&b, &[ks(b'Q')], 0, false, false, false), RIGHT_SHOULDER);
        assert_eq!(eval_buttons(&b, &[ks(b'G')], 0, false, false, false), 0);
        // Driving: G is the horn (LS), Q is D-pad Left (radio / vehicle menu), not cover (RB).
        assert_eq!(eval_buttons(&b, &[ks(b'G')], 0, true, false, false), LEFT_STICK);
        assert_eq!(eval_buttons(&b, &[ks(b'Q')], 0, true, false, false), LEFT);
        b.headlights_vks = vec![b'H'];
        // On foot H does nothing; driving, H is headlights (X).
        assert_eq!(eval_buttons(&b, &[ks(b'H')], 0, false, false, false), 0);
        assert_eq!(eval_buttons(&b, &[ks(b'H')], 0, true, false, false), X);
    }

    /// 9soqko, 2026-12-09: on a bike, Tab opened the item wheel but Q (its
    /// "next panel" RB prompt) did nothing, because Q was the radio key there.
    #[test]
    fn vehicle_keys_keep_their_on_foot_action_while_the_wheel_key_is_held() {
        let b = build_bindings(&preset_entries(Profile::Classic));
        let tab_q = [ks(0x09), ks(b'Q')];
        // At the wheel, Tab + Q is LB + RB (switch the wheel's panel), not LB + D-pad Left.
        assert_eq!(eval_buttons(&b, &tab_q, 0, true, false, false), LEFT_SHOULDER | RIGHT_SHOULDER);
        // Q alone at the wheel is still the radio / vehicle menu.
        assert_eq!(eval_buttons(&b, &[ks(b'Q')], 0, true, false, false), LEFT);
        // On foot nothing changes.
        assert_eq!(eval_buttons(&b, &tab_q, 0, false, false, false), LEFT_SHOULDER | RIGHT_SHOULDER);
        // Tab + H at the wheel: H has no on-foot action, so no headlights (X) either.
        assert_eq!(eval_buttons(&b, &[ks(0x09), ks(b'H')], 0, true, false, false), LEFT_SHOULDER);
    }

    /// #3227 / #3449: in a non-gameplay vehicle camera (Cinematic Camera, shop
    /// menus) Classic PC Ctrl is B, Shift is L3, and the left stick is left alone.
    /// From #3247 by guhttps.
    #[test]
    fn lean_keys_keep_their_bindings_in_non_gameplay_vehicle_cameras() {
        let b = build_bindings(&preset_entries(Profile::Classic));
        for vk in [0xA2u8, 0xA3] {
            let mut buttons = eval_buttons(&b, &[ks(vk)], 0, true, true, false);
            assert_eq!(buttons, B);
            let (mut lt, mut rt, mut ly) = (0.0, 0.0, 0.25);
            apply_driving_overrides(&b, &[ks(vk)], 0, false, true, &mut buttons, &mut lt, &mut rt, &mut ly);
            assert_eq!(ly, 0.25, "no lean in a non-gameplay camera");
            // With the gameplay camera Ctrl still only leans.
            let mut buttons = eval_buttons(&b, &[ks(vk)], 0, true, false, false);
            assert_eq!(buttons, 0);
            apply_driving_overrides(&b, &[ks(vk)], 0, false, false, &mut buttons, &mut lt, &mut rt, &mut ly);
            assert_eq!(ly, -1.0);
        }
        assert_eq!(eval_buttons(&b, &[ks(0xA0)], 0, true, true, false), LEFT_STICK);
    }

    /// The radial wheel guard covers the triggers only: with the gameplay
    /// camera, Shift / Ctrl still lean while the wheel is open, and in a
    /// non-gameplay camera they do not lean with it open either.
    #[test]
    fn the_radial_wheel_leaves_the_lean_to_the_camera() {
        let b = build_bindings(&preset_entries(Profile::Classic));
        for (vk, lean) in [(0xA0u8, 1.0), (0xA2, -1.0)] {
            let (mut buttons, mut lt, mut rt, mut ly) = (0u32, 0.0, 0.0, 0.25);
            apply_driving_overrides(
                &b,
                &[ks(vk)],
                0,
                true,
                false,
                &mut buttons,
                &mut lt,
                &mut rt,
                &mut ly,
            );
            assert_eq!(
                ly, lean,
                "lean with the wheel open, gameplay camera ({vk:#x})"
            );
            let mut ly = 0.25;
            apply_driving_overrides(
                &b,
                &[ks(vk)],
                0,
                true,
                true,
                &mut buttons,
                &mut lt,
                &mut rt,
                &mut ly,
            );
            assert_eq!(
                ly, 0.25,
                "no lean with the wheel open, non-gameplay camera ({vk:#x})"
            );
        }
    }

    /// W / S drive only with keyboard_driving on (#2278); their help says so.
    #[test]
    fn the_gas_and_brake_rows_name_the_keyboard_driving_toggle() {
        for key in ["move_up", "move_down"] {
            let m = CONTROLS.iter().find(|m| m.key == key).expect("a row");
            assert!(m.about.contains("Keyboard driving"), "{key}: {}", m.about);
            assert!(!m.about.contains("restart"), "{key}: {}", m.about);
        }
    }

    #[test]
    fn the_default_hint_names_the_active_profiles_keys() {
        // #4199: the hint named the built-in (Modern PC) keys under Classic PC.
        let classic = |key: &str| default_hint_text(Profile::Classic, key).unwrap();
        assert_eq!(classic("sprint"), "Space");
        assert_eq!(classic("jump"), "B");
        assert_eq!(classic("crouch"), "Shift");
        assert_eq!(classic("walk"), "G");
        assert_eq!(classic("headlights"), "H");
        assert_eq!(classic("interact"), "none");
        assert_eq!(classic("enter_vehicle"), "F, E");
        // Modern PC and Custom set no keys of their own: the built-in text stays.
        assert_eq!(default_hint_text(Profile::Modern, "sprint"), Some("Shift".to_owned()));
        assert_eq!(default_hint_text(Profile::Modern, "jump"), Some("Space".to_owned()));
        assert_eq!(default_hint_text(Profile::Custom, "walk"), Some("none".to_owned()));
        assert_eq!(default_hint_text(Profile::Classic, "no_such_key"), None);
        // Every row the preset sets is named by it, rendered as the rows render.
        for meta in CONTROLS {
            let listed = CLASSIC_PRESET
                .iter()
                .find(|(k, _)| *k == meta.key)
                .and_then(|&(_, v)| clean_binding(v));
            assert_eq!(
                default_hint_text(Profile::Classic, meta.key),
                Some(listed.unwrap_or_else(|| meta.default_text.to_owned())),
                "{}",
                meta.key
            );
        }
    }

    #[test]
    fn classic_preset_keys_emit_the_games_default_pad_actions() {
        let b = build_bindings(&preset_entries(Profile::Classic));
        let press = |vk: u8| eval_buttons(&b, &[ks(vk)], 0, false, false, false);
        // Shift runs (L3), it does not jump (A).
        assert_eq!(press(0x10), LEFT_STICK);
        // Space jumps (A), it does not melee (X).
        assert_eq!(press(0x20), A);
        // Ctrl crouches (B).
        assert_eq!(press(0x11), B);
        // F / E interact or enter (Y), not D-pad Right.
        assert_eq!(press(b'F'), Y);
        assert_eq!(press(b'E'), Y);
        // R moves the puzzle stick without pressing a pad button.
        assert_eq!(press(b'R'), 0);
        assert!(any_bound_vk_held(&[ks(b'R')], 0, &b.right_drag_vks));
        assert!(any_bound_vk_held(&[], MB_X2, &b.right_drag_vks));
        assert_eq!(press(b'Q'), RIGHT_SHOULDER);
        assert_eq!(press(b'C'), RIGHT_STICK);
        // Tab is the loadout / holster (LB); CapsLock is focus (LS+RS).
        assert_eq!(press(0x09), LEFT_SHOULDER);
        assert_eq!(press(0x14), LEFT_STICK | RIGHT_STICK);
        // Tab can stay held while the mouse switches panels (LB + RB).
        assert_eq!(
            eval_buttons(&b, &[ks(0x09)], MB_MIDDLE, false, false, false),
            LEFT_SHOULDER | RIGHT_SHOULDER,
        );
        assert_eq!(eval_buttons(&b, &[], MB_MIDDLE, false, false, false), RIGHT_SHOULDER);
        // Keyboard B still sends melee (X).
        assert_eq!(press(b'B'), X);
        // In a vehicle: Space handbrake is A (same button), G horn, Q D-pad Left, H headlights (X).
        assert_eq!(eval_buttons(&b, &[ks(0x20)], 0, true, false, false), A);
        assert_eq!(eval_buttons(&b, &[ks(b'G')], 0, true, false, false), LEFT_STICK);
        assert_eq!(eval_buttons(&b, &[ks(b'Q')], 0, true, false, false), LEFT);
        assert_eq!(eval_buttons(&b, &[ks(b'H')], 0, true, false, false), X);
        // On foot G walks (no pad button) and H is only headlights in a vehicle.
        assert_eq!(press(b'G'), 0);
        assert_eq!(press(b'H'), 0);
    }

    #[test]
    fn walk_stick_keeps_direction_and_shortens() {
        let (x, y) = walk_stick(1.0, 1.0, 0.4);
        assert!((x.hypot(y) - 0.4).abs() < 1e-5);
        assert!((x - y).abs() < 1e-6);
        let (x, y) = walk_stick(0.0, -1.0, 0.4);
        assert!(x.abs() < 1e-6 && (y + 0.4).abs() < 1e-6);
        assert_eq!(walk_stick(0.0, 0.0, 0.4), (0.0, 0.0));
    }

    #[test]
    fn ads_sensitivity_scales_only_while_aiming_armed() {
        assert!((effective_look_sensitivity(0.8, 0.5, false) - 0.8).abs() < 1e-6);
        assert!((effective_look_sensitivity(0.8, 0.5, true) - 0.4).abs() < 1e-6);
    }

    #[cfg(windows)]
    #[test]
    fn on_the_map_the_wheel_mode_keeps_the_mouse_and_gives_the_map_the_wheel_alone() {
        use windows_sys::Win32::UI::WindowsAndMessaging as wm;
        let buttons = [
            wm::WM_LBUTTONDOWN,
            wm::WM_LBUTTONUP,
            wm::WM_RBUTTONDOWN,
            wm::WM_RBUTTONUP,
            wm::WM_MBUTTONDOWN,
            wm::WM_MBUTTONUP,
            wm::WM_XBUTTONDOWN,
            wm::WM_XBUTTONUP,
        ];
        // `LARP_MAP_MOUSE=wheel`: the wheel goes to the map and only there
        // (the play handling, which makes D-pad presses of it, never sees it).
        assert_eq!(map_route(true, wm::WM_MOUSEWHEEL), MapRoute { let_go: false, to_map: true });
        // Moves, raw input, the buttons and the focus stay on the captured
        // path, as in play. The mouse is never let go, so nothing is taken
        // back when the map closes.
        for m in [wm::WM_MOUSEMOVE, wm::WM_INPUT, wm::WM_KILLFOCUS, wm::WM_SETFOCUS, wm::WM_ACTIVATE]
            .into_iter()
            .chain(buttons)
        {
            assert_eq!(map_route(true, m), MapRoute { let_go: false, to_map: false }, "message {m:#x}");
        }
        // The full map mouse, as before: let go, and the map takes the moves,
        // the buttons (not an X button's up) and the wheel.
        for m in [wm::WM_MOUSEMOVE, wm::WM_MOUSEWHEEL].into_iter().chain(buttons) {
            let to_map = m != wm::WM_XBUTTONUP;
            assert_eq!(map_route(false, m), MapRoute { let_go: true, to_map }, "message {m:#x}");
        }
        assert_eq!(map_route(false, wm::WM_INPUT), MapRoute { let_go: true, to_map: false });
    }

    #[test]
    fn only_a_deliberate_mouse_movement_counts_as_using_the_mouse() {
        assert!(!deliberate_motion(0, 0));
        assert!(!deliberate_motion(1, -2));
        assert!(deliberate_motion(-4, 0));
        assert!(deliberate_motion(2, 2));
        assert!(deliberate_motion(i32::MIN, i32::MIN));
    }

    #[test]
    fn discard_motion_clears_armed_aiming_so_look_sensitivity_stays_at_the_base() {
        let _guard = INPUT_TEST_LOCK
            .lock()
            .unwrap_or_else(std::sync::PoisonError::into_inner);
        ARMED_AIMING.store(true, Ordering::Relaxed);
        discard_motion();
        assert!(!ARMED_AIMING.load(Ordering::Relaxed));
    }

    #[test]
    fn each_wheel_notch_is_a_press_of_its_own_and_a_long_scroll_is_cut_short() {
        let _guard = INPUT_TEST_LOCK
            .lock()
            .unwrap_or_else(std::sync::PoisonError::into_inner);
        discard_motion();
        // Three notches up between two polls, then one down.
        WHEEL_ACCUM.store(3 * 120, Ordering::Relaxed);
        let polls: Vec<i32> = (0..7).map(|_| wheel_press()).collect();
        assert_eq!(polls, [120, 0, 120, 0, 120, 0, 0]);
        WHEEL_ACCUM.fetch_add(-120, Ordering::Relaxed);
        assert_eq!(wheel_press(), -120);
        // A smooth-scrolling wheel's part notch is a press too.
        assert_eq!(wheel_press(), 0);
        WHEEL_ACCUM.store(30, Ordering::Relaxed);
        assert_eq!(wheel_press(), 30);
        // Twenty quick notches: one now and the backlog's.
        discard_motion();
        WHEEL_ACCUM.store(20 * 120, Ordering::Relaxed);
        let presses = (0..60).filter(|_| wheel_press() != 0).count();
        assert_eq!(presses, 1 + WHEEL_BACKLOG as usize);
        discard_motion();
    }

    #[test]
    fn scope_zoom_aim_edges_drop_the_waiting_wheel_notches() {
        let _guard = INPUT_TEST_LOCK
            .lock()
            .unwrap_or_else(std::sync::PoisonError::into_inner);
        discard_motion();
        // Aiming: a quick spin of four notches, one handed out as zoom.
        note_scope_zoom_aim(true);
        WHEEL_ACCUM.store(4 * 120, Ordering::Relaxed);
        assert_eq!(wheel_press(), 120);
        assert_eq!(wheel_press(), 0);
        // Still aiming: the backlog stays.
        note_scope_zoom_aim(true);
        assert_eq!(WHEEL_ACCUM.load(Ordering::Relaxed), 3 * 120);
        // Aim released: the three left are not stepped as D-Pad Left / Right.
        note_scope_zoom_aim(false);
        let after: Vec<i32> = (0..6).map(|_| wheel_press()).collect();
        assert!(after.iter().all(|&n| n == 0), "{after:?}");
        // Notches spun before aiming do not zoom either.
        WHEEL_ACCUM.store(2 * 120, Ordering::Relaxed);
        note_scope_zoom_aim(false);
        assert_eq!(WHEEL_ACCUM.load(Ordering::Relaxed), 2 * 120);
        note_scope_zoom_aim(true);
        assert_eq!(WHEEL_ACCUM.load(Ordering::Relaxed), 0);
        discard_motion();
    }

    /// A button's up message (the window thread) between two polls.
    fn mouse_up_for_test(bit: u32) {
        MOUSE_BUTTONS.fetch_and(!bit, Ordering::Relaxed);
    }

    #[test]
    fn one_click_is_one_press_to_the_polls_in_every_order() {
        let _guard = INPUT_TEST_LOCK
            .lock()
            .unwrap_or_else(std::sync::PoisonError::into_inner);
        let saved = MOUSE_BUTTONS.swap(0, Ordering::Relaxed);
        let poll = || polled_mouse_buttons(true) & MB_LEFT != 0;
        // Poll, down, poll (held), poll (held), up, poll.
        let mut polls = vec![poll()];
        mouse_down(MB_LEFT);
        polls.push(poll());
        polls.push(poll());
        mouse_up_for_test(MB_LEFT);
        polls.push(poll());
        assert_eq!(polls, [false, true, true, false]);
        // Down and up both between two polls (a burst after a stall).
        mouse_down(MB_LEFT);
        mouse_up_for_test(MB_LEFT);
        assert_eq!([poll(), poll()], [true, false]);
        // Not captured: the press is dropped, not kept for a later poll.
        mouse_down(MB_LEFT);
        mouse_up_for_test(MB_LEFT);
        assert_eq!(polled_mouse_buttons(false), 0);
        assert!(!poll());
        MOUSE_BUTTONS.store(saved, Ordering::Relaxed);
    }

    /// The window thread's down message racing the title thread's poll:
    /// whichever comes first, exactly one poll shows the click. A poll that
    /// sees it held takes its press too, so the poll after its up does not
    /// show it again.
    #[test]
    fn a_down_racing_a_poll_is_one_press() {
        use std::sync::atomic::AtomicUsize;
        use std::sync::{Arc, Barrier};
        const ROUNDS: usize = 50_000;
        // Round handshakes: a round starts when GO reaches its number and
        // the down message is done when DOWN reaches it. Spinning on these
        // starts both sides within a cache-line transfer of each other; a
        // blocking barrier wakes them microseconds apart, wider than the race.
        static GO: AtomicUsize = AtomicUsize::new(0);
        static DOWN: AtomicUsize = AtomicUsize::new(0);
        fn wait_for(flag: &AtomicUsize, round: usize) {
            let mut spins = 0u32;
            while flag.load(Ordering::Acquire) != round {
                spins = spins.wrapping_add(1);
                if spins % 4096 == 0 {
                    std::thread::yield_now();
                } else {
                    std::hint::spin_loop();
                }
            }
        }
        fn pause(n: usize) {
            for _ in 0..n {
                std::hint::spin_loop();
            }
        }
        // Round r delays one side by up to 63 pauses: the down message for
        // even r, the poll for odd r, so they meet at many points.
        fn delays(round: usize) -> (usize, usize) {
            let d = (round / 2) % 64;
            if round % 2 == 0 { (d, 0) } else { (0, d) }
        }

        let _guard = INPUT_TEST_LOCK
            .lock()
            .unwrap_or_else(std::sync::PoisonError::into_inner);
        let saved = MOUSE_BUTTONS.swap(0, Ordering::Relaxed);
        GO.store(0, Ordering::Relaxed);
        DOWN.store(0, Ordering::Relaxed);
        let start = Arc::new(Barrier::new(2));
        let window = {
            let start = Arc::clone(&start);
            std::thread::spawn(move || {
                start.wait();
                for round in 1..=ROUNDS {
                    wait_for(&GO, round);
                    pause(delays(round).0);
                    mouse_down(MB_LEFT);
                    DOWN.store(round, Ordering::Release);
                }
            })
        };
        start.wait();
        let mut wrong = Vec::new();
        for round in 1..=ROUNDS {
            MOUSE_BUTTONS.store(0, Ordering::Relaxed);
            GO.store(round, Ordering::Release);
            pause(delays(round).1);
            let raced = polled_mouse_buttons(true) & MB_LEFT != 0;
            wait_for(&DOWN, round);
            mouse_up_for_test(MB_LEFT);
            let polls = [raced, polled_mouse_buttons(true) & MB_LEFT != 0, polled_mouse_buttons(true) & MB_LEFT != 0];
            if polls != [true, false, false] && polls != [false, true, false] {
                wrong.push((round, polls));
            }
        }
        window.join().unwrap();
        MOUSE_BUTTONS.store(saved, Ordering::Relaxed);
        assert!(wrong.is_empty(), "{} of {ROUNDS} rounds, first {:?}", wrong.len(), wrong.first());
    }


    #[test]
    fn lmb_melee_only_on_foot_unarmed_and_when_on() {
        let run = |on_foot, wheel, mb, enabled, unarmed| {
            let mut b = 0;
            apply_lmb_melee(on_foot, wheel, mb, enabled, unarmed, &mut b);
            b & X != 0
        };
        assert!(run(true, false, MB_LEFT, true, Some(true)));
        assert!(!run(true, false, MB_LEFT, false, Some(true)));
        assert!(!run(true, false, MB_LEFT, true, Some(false)));
        assert!(!run(true, false, MB_LEFT, true, None));
        assert!(!run(false, false, MB_LEFT, true, Some(true)));
        assert!(!run(true, true, MB_LEFT, true, Some(true)));
        assert!(!run(true, false, MB_RIGHT, true, Some(true)));
    }

    #[test]
    fn reset_text_leaves_walk_to_the_environment() {
        assert!(!parse_ini_text(&default_controls_ini_text(false)).contains_key("walk"));
    }

    #[test]
    fn modifier_vks_match_left_and_right_host_keys() {
        // Host reports VK_LSHIFT (0xA0), VK_RCONTROL (0xA3), VK_LMENU (0xA4)
        let keys = [ks(0xA0), ks(0xA3), ks(0xA4)];
        assert!(key_held(&keys, 0x10), "generic SHIFT must match VK_LSHIFT");
        assert!(key_held(&keys, 0xA0), "explicit LSHIFT must match VK_LSHIFT");
        assert!(!key_held(&keys, 0xA1), "explicit RSHIFT must not match VK_LSHIFT");
        assert!(key_held(&keys, 0x11), "generic CTRL must match VK_RCONTROL");
        assert!(key_held(&keys, 0x12), "generic ALT must match VK_LMENU");
    }

    fn default_bindings() -> Bindings {
        Bindings {
            buttons: vec![
                (0x1B, MENU),
                (b'V', VIEW),
                (0x10, A),
                (0x0D, A),
                (0x20, X),
                (b'R', B),
                (0x08, B),
                (b'F', Y),
                (b'E', RIGHT),
                (0x27, RIGHT),
                (0x09, LEFT_SHOULDER),
                (b'Q', RIGHT_SHOULDER),
                (0x11, LEFT_STICK),
                (b'C', RIGHT_STICK),
            ],
            focus_vks: vec![0x14],
            left_trigger_vk: b'Z',
            right_trigger_vk: b'X',
            move_up: vec![b'W'],
            move_down: vec![b'S'],
            move_left: vec![b'A'],
            move_right: vec![b'D'],
            handbrake_vk: 0x20,
            right_stick_mouse_vk: 0x12,
            analog_toggle_vk: DEFAULT_ANALOG_TRIGGER_TOGGLE_VK,
            right_stick_up: vec![b'I'],
            right_stick_down: vec![b'K'],
            right_stick_left: vec![b'J'],
            right_stick_right: vec![b'L'],
            walk_vks: Vec::new(),
            soft_trigger_vks: Vec::new(),
            horn_vks: Vec::new(),
            radio_vks: Vec::new(),
            headlights_vks: Vec::new(),
            left_drag_vks: Vec::new(),
            right_drag_vks: Vec::new(),
            flight: FlightBinds::default(),
        }
    }

    fn keys_of(
        bound: &[(larp_core::pad::PadControl, Vec<u8>)],
        control: larp_core::pad::PadControl,
    ) -> Vec<u8> {
        bound
            .iter()
            .find(|(c, _)| *c == control)
            .map(|(_, keys)| keys.clone())
            .unwrap_or_default()
    }

    #[test]
    fn prompts_get_the_keys_that_drive_each_control() {
        use larp_core::pad::PadControl as C;
        let bound = bound_keys_of(&default_bindings());
        // Issue #62: the prompts named the stand-in pad's keys (Y, X, C, F, ...)
        // while mouse & keyboard reads these.
        assert_eq!(keys_of(&bound, C::Y), vec![b'F']);
        assert_eq!(keys_of(&bound, C::X), vec![0x20]);
        assert_eq!(keys_of(&bound, C::A), vec![0x10, 0x0D]);
        assert_eq!(keys_of(&bound, C::Right), vec![b'E', 0x27]);
        assert_eq!(keys_of(&bound, C::LeftStick), vec![0x11]);
        assert_eq!(keys_of(&bound, C::RightStick), vec![b'C', 0x04]);
        assert_eq!(keys_of(&bound, C::LeftShoulder), vec![0x09, 0x05]);
        assert_eq!(keys_of(&bound, C::RightTrigger), vec![0x01, b'X']);
        assert_eq!(keys_of(&bound, C::LeftTrigger), vec![0x02, b'Z']);
        assert_eq!(keys_of(&bound, C::LeftStickUp), vec![b'W']);
        assert_eq!(keys_of(&bound, C::RightStickUp), vec![b'I']);
        assert_eq!(keys_of(&bound, C::RightStickDown), vec![b'K']);
        assert_eq!(keys_of(&bound, C::RightStickLeft), vec![b'J']);
        assert_eq!(keys_of(&bound, C::RightStickRight), vec![b'L']);
    }

    #[test]
    fn a_key_bound_twice_to_one_control_is_listed_once() {
        use larp_core::pad::PadControl as C;
        let mut cfg = default_bindings();
        cfg.buttons.push((b'F', Y));
        cfg.right_trigger_vk = 0x01;
        let bound = bound_keys_of(&cfg);
        assert_eq!(keys_of(&bound, C::Y), vec![b'F']);
        assert_eq!(keys_of(&bound, C::RightTrigger), vec![0x01]);
    }

    #[test]
    fn parse_vk_supports_extended_keys() {
        assert_eq!(parse_vk("SHIFT"), Some(0x10));
        assert_eq!(parse_vk("LSHIFT"), Some(0xA0));
        assert_eq!(parse_vk("RCTRL"), Some(0xA3));
        assert_eq!(parse_vk("F5"), Some(0x74));
        assert_eq!(parse_vk("NUM0"), Some(0x60));
        assert_eq!(parse_vk("0x45"), Some(0x45));
    }

    #[test]
    fn a_punctuation_key_shows_the_character_its_layout_prints() {
        // German layout (MapVirtualKeyW's characters on Windows 11, 0x0407).
        for (vk, layout, shown) in [
            (0xC0, 'ö', "Ö"),
            (0xBA, 'ü', "Ü"),
            (0xDE, 'ä', "Ä"),
            (0xDB, 'ß', "ß"),
            (0xBF, '#', "#"),
            (0xBB, '+', "+"),
            (0xDC, '^', "^"),
            (0xDD, '´', "´"),
            (0xE2, '<', "<"),
        ] {
            assert_eq!(key_label(vk, Some(layout)), shown, "{vk:#x}");
        }
    }

    #[test]
    fn a_key_keeps_its_name_where_the_layout_agrees_or_says_nothing() {
        // US layout: the names describe these characters.
        assert_eq!(key_label(0xC0, Some('`')), "Grave");
        assert_eq!(key_label(0xBA, Some(';')), "Semicolon");
        // Same character on the German layout.
        assert_eq!(key_label(0xBC, Some(',')), "Comma");
        // No character (no layout, or not Windows).
        assert_eq!(key_label(0xC0, None), "Grave");
        assert_eq!(key_label(0xE2, None), "0xE2");
        // Not a punctuation key: letters, F keys and the mouse keep their names.
        assert_eq!(key_label(b'Z', Some('Y')), "Z");
        assert_eq!(key_label(0x70, Some('x')), "F1");
        assert_eq!(key_label(0x05, Some('x')), "Mouse4");
        // A blank or control character is no label.
        assert_eq!(key_label(0xC0, Some(' ')), "Grave");
        assert_eq!(key_label(0xC0, Some('\u{8}')), "Grave");
    }

    /// The F10 menu and the rebind note name a key by its cap, but the settings export and
    /// controls.ini keep the US name: an export is read on other machines and layouts, and its
    /// import (`clean_binding`) only knows those names. `walk` has no line in this controls.ini,
    /// so its keys come from `LARP_WALK_KEY` and must follow the same split. The store is
    /// process-wide, so the case runs in its own process with its own controls.ini.
    #[test]
    fn the_export_keeps_key_names_while_the_menu_shows_the_layout() {
        const CASE: &str = "LARP_TEST_LAYOUT_LABELS_CASE";
        if std::env::var_os(CASE).is_some() {
            fn german(vk: u8) -> Option<char> {
                match vk {
                    0xBA => Some('ü'),
                    0xC0 => Some('ö'),
                    0xBF => Some('#'),
                    _ => None,
                }
            }
            let ini = PathBuf::from(std::env::var_os("LARP_CONTROLS_INI").unwrap());
            assert!(ini.starts_with(std::env::temp_dir()));
            assert_eq!(controls_path(), ini);
            TEST_LAYOUT.with(|layout| layout.set(Some(german)));

            // The menu shows the keys' German characters; the export keeps the
            // names another machine reads as the same keys.
            assert_eq!(format_binding("move_up"), "Ö, #");
            let exported = binding_text("move_up");
            assert_eq!(exported.as_deref(), Some("Grave, Slash"));
            assert_eq!(clean_binding(exported.as_deref().unwrap()).as_deref(), Some("Grave, Slash"));

            assert_eq!(format_binding("walk"), "Ü");
            let walk = binding_text("walk");
            assert_eq!(walk.as_deref(), Some("Semicolon"));
            assert_eq!(clean_binding(walk.as_deref().unwrap()).as_deref(), Some("Semicolon"));

            let (name, saved) = rebind_control("move_up", 0xBA).unwrap();
            assert_eq!(name, "Semicolon");
            assert_eq!(shown_key(&name), "Ü");
            assert_eq!(format_binding("move_up"), "Ü");
            assert_eq!(binding_text("move_up").as_deref(), Some("Semicolon"));
            let text = std::fs::read_to_string(saved).unwrap();
            assert_eq!(parse_ini_text(&text).get("move_up").map(String::as_str), Some("Semicolon"));
            return;
        }

        let dir = std::env::temp_dir().join(format!("larp-layout-labels-{}", std::process::id()));
        std::fs::create_dir_all(&dir).unwrap();
        let ini = dir.join("controls.ini");
        std::fs::write(&ini, "move_up = Grave, Slash\n").unwrap();
        let output = std::process::Command::new(std::env::current_exe().unwrap())
            .args(["--exact", std::thread::current().name().unwrap(), "--nocapture"])
            .env("LARP_CONTROLS_INI", &ini)
            .env("LARP_WALK_KEY", "Semicolon")
            .env(CASE, "1")
            .output()
            .unwrap();
        std::fs::remove_dir_all(&dir).unwrap();
        let stdout = String::from_utf8_lossy(&output.stdout);
        assert!(
            output.status.success() && stdout.contains("1 passed;"),
            "{stdout}{}",
            String::from_utf8_lossy(&output.stderr)
        );
    }

    #[test]
    fn a_shown_key_name_falls_back_to_the_text_it_was_given() {
        assert_eq!(shown_key("F5"), "F5");
        assert_eq!(shown_key("not a key"), "not a key");
    }

    #[test]
    fn vk_name_round_trips_with_parse_vk() {
        for vk in [
            b'W', b'E', b'0', b'9', 0x20, 0x10, 0x11, 0x12, 0x09, 0x0D, 0x1B, 0x08, 0x25, 0x26,
            0x27, 0x28, 0x14, 0x2D, 0x2E, 0x24, 0x23, 0x21, 0x22, 0x70, 0x7B, 0x60, 0x69, 0x6A, 0x6B, 0x6D, 0x6E, 0x6F, 0xBD,
            0xBB, 0xBC, 0xBE, 0xBF, 0xBA, 0xDB, 0xDD, 0xDC, 0xC0, 0xDE,
        ] {
            let name = vk_name(vk);
            assert_eq!(parse_vk(&name), Some(vk), "round-trip failed for {vk:#x} ({name})");
        }
    }

    #[test]
    fn first_controls_save_creates_a_missing_file_and_preserves_an_unread_file() {
        let dir = std::env::temp_dir().join(format!("larp-controls-first-save-{}", std::process::id()));
        std::fs::create_dir_all(&dir).unwrap();
        let path = dir.join("controls.ini");
        let stale = dir.join(format!("controls.ini.{}.0.new", std::process::id()));
        std::fs::write(&stale, "interrupted save").unwrap();
        save_atomic(&path, "jump = E", false).unwrap();
        assert_eq!(std::fs::read_to_string(&stale).unwrap(), "interrupted save");
        // Another writer won after our complete first save was staged.
        let other = dir.join("other.new");
        std::fs::write(&other, "invert_y = 1").unwrap();
        assert!(publish_new(&other, &path).is_err());
        assert!(save_atomic(&path, "invert_y = 1", false).is_err());
        assert_eq!(std::fs::read_to_string(&path).unwrap(), "jump = E");
        std::fs::remove_dir_all(dir).unwrap();
    }

    #[test]
    fn editing_controls_keeps_the_utf8_bom_and_updates_the_first_key_once() {
        let raw = "\u{FEFF}invert_y = off\r\njump = E\r\ninvert_y = on\r\n";
        let edited = upsert_ini_key(raw, "invert_y", &[], "0");
        assert_eq!(edited, "\u{FEFF}invert_y = 0\r\njump = E\r\n");
        assert_eq!(remove_ini_keys(&edited, &["jump"]), "\u{FEFF}invert_y = 0\r\n");
    }

    #[test]
    fn editing_a_later_key_keeps_one_utf8_bom_on_the_first_line() {
        let raw = "\u{FEFF}jump = E\r\ninvert_y = off\r\n";
        let edited = upsert_ini_key(raw, "invert_y", &[], "1");
        assert_eq!(edited, "\u{FEFF}jump = E\r\ninvert_y = 1\r\n");
        assert_eq!(remove_ini_keys(&edited, &["invert_y"]), "\u{FEFF}jump = E\r\n");
    }

    #[test]
    fn upsert_ini_key_preserves_comments_and_deduplicates_aliases() {
        let raw = "# User comment\n[Controls]\na = Shift\nsensitivity = 1.5\njump = Space\n";
        let updated = upsert_ini_key(raw, "sprint", &["a"], "Ctrl");
        assert!(updated.contains("# User comment"));
        assert!(updated.contains("[Controls]"));
        assert!(updated.contains("sprint = Ctrl"));
        assert!(!updated.contains("a = Shift"));
        assert!(updated.contains("sensitivity = 1.5"));
        let parsed = parse_ini_text(&updated);
        assert_eq!(parsed.get("sprint").map(String::as_str), Some("Ctrl"));
        assert!(!parsed.contains_key("a"));
    }

    #[test]
    fn unbound_value_clears_control_binding() {
        let map = parse_ini_text("jump = none\nsprint = unbound\nshoot_key = none\n");
        let b = build_bindings(&map);
        assert!(!b.buttons.iter().any(|&(_, bit)| bit == X));
        assert!(!b.buttons.iter().any(|&(vk, bit)| bit == A && vk == 0x10));
        assert_eq!(b.right_trigger_vk, 0);
    }

    #[test]
    fn focus_presses_ls_and_rs_and_mouse4_override_suppresses_default_lb() {
        // Default: CapsLock presses LS + RS, while Mouse4 keeps default LB.
        let def = build_bindings(&HashMap::new());
        assert_eq!(eval_buttons(&def, &[ks(0x14)], 0, false, false, false), LEFT_STICK | RIGHT_STICK);
        assert_eq!(eval_buttons(&def, &[], MB_X1, false, false, false), LEFT_SHOULDER);

        // Rebound to Mouse4: Mouse4 presses LS + RS only (does not also trigger LB).
        let map = parse_ini_text("focus = Mouse4\n");
        let b = build_bindings(&map);
        assert_eq!(eval_buttons(&b, &[], MB_X1, false, false, false), LEFT_STICK | RIGHT_STICK);
        assert_eq!(eval_buttons(&b, &[], MB_X2, false, false, false), RIGHT_SHOULDER);
        assert_eq!(parse_vk("Mouse4"), Some(0x05));
        assert_eq!(parse_vk("Mouse5"), Some(0x06));
        assert_eq!(vk_name(0x05), "Mouse4");
        assert_eq!(vk_name(0x06), "Mouse5");
    }

    #[test]
    fn example_controls_ini_leaves_the_variables_their_options() {
        // A line in controls.ini wins over its variable (`store`), and the
        // Keyboard + Mouse launchers set LARP_KEYBOARD_DRIVING=1 and
        // LARP_VEHICLE_AUTO_CENTER=0: a copy of the example must not undo them.
        let example = parse_ini_text(include_str!("../../../../../docs/controls.example.ini"));
        for key in ["sensitivity", "mouse_sensitivity", "invert_y", "wheel_invert", "vehicle_auto_center", "keyboard_driving"] {
            assert_eq!(example.get(key), None, "{key}");
        }
    }

    #[test]
    fn melee_alias_and_mouse_button_trigger_binds() {
        assert_eq!(parse_vk("Mouse1"), Some(0x01));
        assert_eq!(parse_vk("LMB"), Some(0x01));
        assert_eq!(parse_vk("Mouse2"), Some(0x02));
        assert_eq!(vk_name(0x01), "Mouse1");
        assert_eq!(vk_name(0x02), "Mouse2");
        // `melee = Mouse4`: Mouse4 presses X (melee), not the LB fallback.
        let map = parse_ini_text("melee = Mouse4\n");
        let b = build_bindings(&map);
        assert_eq!(eval_buttons(&b, &[], MB_X1, false, false, false), X);
        // `rt = Mouse4`: Mouse4 is claimed by the trigger, no LB fallback.
        let map = parse_ini_text("rt = Mouse4\n");
        let b = build_bindings(&map);
        assert_eq!(b.right_trigger_vk, 0x05);
        assert_eq!(eval_buttons(&b, &[], MB_X1, false, false, false), 0);
        // `right_stick_left = Mouse4`: Mouse4 moves the right stick only, and
        // no longer also presses the LB fallback (the weapon wheel).
        let b = build_bindings(&parse_ini_text("right_stick_left = Mouse4\n"));
        assert_eq!(eval_buttons(&b, &[], MB_X1, false, false, false), 0);
        assert_eq!(eval_buttons(&b, &[], MB_X2, false, false, false), RIGHT_SHOULDER);
        // The prompts agree: Mouse4 shows on the right-stick row, not on LB.
        use larp_core::pad::PadControl as C;
        let bound = bound_keys_of(&b);
        assert!(!keys_of(&bound, C::LeftShoulder).contains(&0x05));
        assert_eq!(keys_of(&bound, C::RightStickLeft), vec![0x05]);
        assert!(keys_of(&bound, C::RightShoulder).contains(&0x06));
        // `rt = Mouse4`: the trigger claims Mouse4, so the LB prompt drops it too.
        let b = build_bindings(&parse_ini_text("rt = Mouse4\n"));
        assert!(!keys_of(&bound_keys_of(&b), C::LeftShoulder).contains(&0x05));
    }

    #[test]
    fn melee_adds_a_key_for_x_beside_jump() {
        let mouse4 = |b: &Bindings| eval_buttons(b, &[], MB_X1, false, false, false);
        let space = |b: &Bindings| eval_buttons(b, &[ks(0x20)], 0, false, false, false);
        // An explicit X binding and a separate melee binding both emit X.
        let b = build_bindings(&parse_ini_text("jump = SPACE\nmelee = Mouse4\n"));
        assert_eq!(mouse4(&b), X, "Mouse4 presses X, not LB");
        assert_eq!(space(&b), X, "Space still jumps");
        // Melee alone keeps jump's default key.
        let b = build_bindings(&parse_ini_text("melee = Mouse4\n"));
        assert_eq!(space(&b), X, "Space still jumps");
        // Each is cleared on its own.
        let b = build_bindings(&parse_ini_text("jump = none\nmelee = Mouse4\n"));
        assert_eq!(mouse4(&b), X);
        assert_eq!(space(&b), 0);
        let b = build_bindings(&parse_ini_text("jump = SPACE\nmelee = none\n"));
        assert_eq!(space(&b), X);
    }

    #[test]
    fn driving_space_maps_to_a_handbrake_without_on_foot_binding() {
        let cfg = default_bindings();
        let buttons = eval_buttons(&cfg, &[ks(0x20)], 0, true, false, false);
        assert_ne!(buttons & A, 0, "Space should press A handbrake while driving");
        assert_eq!(buttons & X, 0, "Space must not also trigger on-foot X binding");
    }

    #[test]
    fn driving_rmb_does_not_strobe_lb_while_lmb_fires_rb() {
        let cfg = default_bindings();
        let (mut buttons, mut lt, mut rt, mut ly) = (0u32, 1.0, 0.0, 0.0);
        apply_driving_overrides(&cfg, &[], MB_RIGHT, false, false, &mut buttons, &mut lt, &mut rt, &mut ly);
        assert_eq!(buttons & LEFT_SHOULDER, 0, "RMB must not press LB while driving");
        assert_eq!(lt, 0.0, "RMB must not apply brake trigger in keyboard driving");

        apply_driving_overrides(&cfg, &[], MB_LEFT, false, false, &mut buttons, &mut lt, &mut rt, &mut ly);
        assert_ne!(buttons & RIGHT_SHOULDER, 0, "LMB should press RB while driving");

        let mut wheel_buttons = 0u32;
        apply_driving_overrides(&cfg, &[], MB_LEFT, true, false, &mut wheel_buttons, &mut lt, &mut rt, &mut ly);
        assert_eq!(
            wheel_buttons & RIGHT_SHOULDER,
            0,
            "LMB must not press RB while the radial wheel is open"
        );

        // In Cinematic Camera, RMB / LMB stay LT / RT for Auto Drive speed controls.
        let (mut cin_buttons, mut cin_lt, mut cin_rt, mut cin_ly) = (0u32, 1.0, 1.0, 0.0);
        apply_driving_overrides(&cfg, &[], MB_LEFT | MB_RIGHT, false, true, &mut cin_buttons, &mut cin_lt, &mut cin_rt, &mut cin_ly);
        assert_eq!((cin_buttons, cin_lt, cin_rt), (0, 1.0, 1.0));
    }

    #[test]
    fn driving_radial_wheel_keeps_mouse_triggers_without_ws_latching() {
        let cfg = default_bindings();

        // While driving with the radial wheel open, on-foot mouse triggers
        // (RMB -> LT, LMB -> RT) stay intact for cycling items in a slot,
        // and LMB must not fire RB.
        let (mut buttons, mut lt, mut rt, mut ly) = (0u32, 1.0, 0.0, 0.0);
        apply_driving_overrides(
            &cfg,
            &[],
            MB_RIGHT,
            true,
            false,
            &mut buttons,
            &mut lt,
            &mut rt,
            &mut ly,
        );
        assert_eq!((buttons, lt, rt), (0, 1.0, 0.0));

        let (mut buttons, mut lt, mut rt, mut ly) = (0u32, 0.0, 1.0, 0.0);
        apply_driving_overrides(
            &cfg,
            &[],
            MB_LEFT,
            true,
            false,
            &mut buttons,
            &mut lt,
            &mut rt,
            &mut ly,
        );
        assert_eq!((buttons, lt, rt), (0, 0.0, 1.0));

        // Holding W / S while the radial wheel is open must not latch RT / LT
        // (which would otherwise block fresh LMB / RMB clicks or cycle items).
        let ws = [ks(b'W'), ks(b'S')];
        for cinematic in [false, true] {
            let (mut buttons, mut lt, mut rt, mut ly) = (0u32, 0.0, 0.0, 0.0);
            apply_driving_overrides(
                &cfg,
                &ws,
                0,
                true,
                cinematic,
                &mut buttons,
                &mut lt,
                &mut rt,
                &mut ly,
            );
            assert_eq!(
                (buttons, lt, rt),
                (0, 0.0, 0.0),
                "W/S must not drive LT/RT while radial wheel is open (cinematic={cinematic})"
            );
        }
    }

    #[test]
    fn driving_preserves_gas_brake_and_motorcycle_lean() {
        let cfg = default_bindings();
        let keys = [ks(b'W'), ks(0xA0)];
        let mut buttons = eval_buttons(&cfg, &keys, 0, true, false, false);
        let (mut lt, mut rt, mut ly) = (0.0, 0.0, 0.0);
        apply_driving_overrides(&cfg, &keys, 0, false, false, &mut buttons, &mut lt, &mut rt, &mut ly);
        assert_eq!((lt, rt, ly), (0.0, 1.0, 1.0));
        assert_eq!(buttons & A, 0, "Shift lean should suppress on-foot A binding");
    }

    #[test]
    fn driving_handbrake_sends_a_normally_and_yields_to_x_in_cinematic_mode() {
        let mut cfg = default_bindings();
        cfg.buttons.push((b'G', X));
        let space = [ks(0x20)];
        // On foot: Space remains X.
        assert_eq!(eval_buttons(&cfg, &space, 0, false, false, false), X);
        // Normal driving: Space becomes A (Handbrake) and suppresses X.
        assert_eq!(eval_buttons(&cfg, &space, 0, true, false, false), A);
        // Normal driving with secondary X key held simultaneously: keeps both A and X.
        let space_and_g = [ks(0x20), ks(b'G')];
        assert_eq!(eval_buttons(&cfg, &space_and_g, 0, true, false, false), A | X);
        // Cinematic camera in vehicle: Space yields back to X (Enable Auto Drive).
        assert_eq!(eval_buttons(&cfg, &space, 0, true, true, false), X);
        // Mouse4 bound to handbrake: stays LB on foot, pulls pure handbrake (A) while driving.
        let mut mb_cfg = default_bindings();
        mb_cfg.handbrake_vk = 0x05;
        assert_eq!(eval_buttons(&mb_cfg, &[], MB_X1, false, false, false), LEFT_SHOULDER);
        assert_eq!(eval_buttons(&mb_cfg, &[], MB_X1, true, false, false), A);
    }

    #[test]
    fn auto_center_mode_parses_all_aliases_and_normalizes_right_stick() {
        assert_eq!(AutoCenterMode::parse("auto"), Some(AutoCenterMode::Auto));
        assert_eq!(AutoCenterMode::parse("pc"), Some(AutoCenterMode::Auto));
        assert_eq!(AutoCenterMode::parse("0"), Some(AutoCenterMode::Off));
        assert_eq!(AutoCenterMode::parse("off"), Some(AutoCenterMode::Off));
        assert_eq!(AutoCenterMode::parse("1"), Some(AutoCenterMode::On));
        assert_eq!(AutoCenterMode::parse("true"), Some(AutoCenterMode::On));
        assert_eq!(AutoCenterMode::parse("invalid"), None);

        assert_eq!(normalize_unit_circle(1.0, 0.0), (1.0, 0.0));

        let defaults = build_bindings(&HashMap::new());
        assert_eq!(keyboard_right_stick(&defaults, &[ks(b'I')], 0, false), (0.0, 1.0));
        assert_eq!(keyboard_right_stick(&defaults, &[ks(b'K')], 0, false), (0.0, -1.0));
        assert_eq!(keyboard_right_stick(&defaults, &[ks(b'J')], 0, false), (-1.0, 0.0));
        assert_eq!(keyboard_right_stick(&defaults, &[ks(b'L')], 0, false), (1.0, 0.0));
        let (x, y) = keyboard_right_stick(&defaults, &[ks(b'I'), ks(b'L')], 0, false);
        assert!((x.hypot(y) - 1.0).abs() < 1e-5);

        let custom = build_bindings(&parse_ini_text(
            "right_stick_up = U\nright_stick_down = N\nright_stick_left = H\nright_stick_right = K\n",
        ));
        assert_eq!(keyboard_right_stick(&custom, &[ks(b'U')], 0, false), (0.0, 1.0));
        assert_eq!(keyboard_right_stick(&custom, &[ks(b'K')], 0, false), (1.0, 0.0));

        // A mouse button bound to a direction moves the stick like a key.
        let mouse = build_bindings(&parse_ini_text("right_stick_left = Mouse4\n"));
        assert_eq!(keyboard_right_stick(&mouse, &[], MB_X1, false), (-1.0, 0.0));
        assert_eq!(keyboard_right_stick(&mouse, &[], 0, false), (0.0, 0.0));
        let (dx, dy) = normalize_unit_circle(1.0, 1.0);
        assert!((dx.hypot(dy) - 1.0).abs() < 1e-5);
    }

    #[test]
    fn modern_default_binds_no_flight_or_drag_keys() {
        let b = build_bindings(&HashMap::new());
        assert!(!b.flight.any());
        assert!(b.left_drag_vks.is_empty() && b.right_drag_vks.is_empty());
        // An explicitly selected Modern PC profile can omit its bindings.
        assert_eq!(infer_profile(&parse_ini_text("profile = modern\n")), Profile::Modern);
        let mut modern = HashMap::new();
        modern.insert("profile".to_owned(), "modern".to_owned());
        assert_eq!(with_preset_additions(&modern, Profile::Modern), modern);
    }

    #[test]
    fn classic_preset_flies_with_letter_keys_and_the_numpad() {
        let b = build_bindings(&preset_entries(Profile::Classic));
        let f = &b.flight;
        assert_eq!(f.throttle_up, vec![b'W', 0x6B]);
        assert_eq!(f.throttle_down, vec![b'S', 0x6D]);
        assert_eq!(f.yaw_left, vec![b'A', 0x67]);
        assert_eq!(f.yaw_right, vec![b'D', 0x69]);
        assert_eq!(f.pitch_down, vec![0x68, b'I']);
        assert_eq!(f.pitch_up, vec![0x65, b'K']);
        assert_eq!(f.roll_left, vec![0x64, b'J']);
        assert_eq!(f.roll_right, vec![0x66, b'L']);
        assert_eq!(f.fire, vec![0x20, 0x60]);
        assert_eq!(f.gear, vec![b'G']);
        // No key does two flight actions.
        let all: Vec<u8> = f.all().collect();
        let mut unique = all.clone();
        unique.sort_unstable();
        unique.dedup();
        assert_eq!(all.len(), unique.len(), "a key is bound to two flight actions: {all:?}");
        assert_eq!(b.left_drag_vks, vec![0x05]);
        assert_eq!(b.right_drag_vks, vec![b'R', 0x06]);
        for k in PRESET_ADDITIONS {
            assert!(CLASSIC_PRESET.iter().any(|&(n, _)| n == *k), "{k} is not in the preset");
            assert!(CONTROLS.iter().any(|m| m.key == *k && m.default_text == "none"), "{k}: unbound by default");
        }
    }

    #[test]
    fn a_classic_file_from_before_preset_additions_stays_classic_and_takes_them() {
        // The user's file: profile = classic with the layout as it shipped.
        let mut old = preset_entries(Profile::Classic);
        for k in PRESET_ADDITIONS {
            old.remove(*k);
        }
        old.insert("profile".to_owned(), "classic".to_owned());
        assert_eq!(infer_profile(&old), Profile::Classic);
        let filled = with_preset_additions(&old, Profile::Classic);
        assert_eq!(filled.get("flight_pitch_down").map(String::as_str), Some("NUM8, I"));
        assert_eq!(filled.get("left_stick_drag").map(String::as_str), Some("MOUSE4"));
        assert_eq!(filled.get("radio_wheel").map(String::as_str), Some("Q"));
        assert_eq!(filled.get("headlights").map(String::as_str), Some("H"));
        let bindings = build_bindings(&filled);
        assert_eq!(bindings.radio_vks, vec![b'Q']);
        assert_eq!(bindings.headlights_vks, vec![b'H']);
        // Without the profile line, the old exact layout is Classic PC too.
        old.remove("profile");
        assert_eq!(infer_profile(&old), Profile::Classic);
        // An edited old binding is still Custom; additions are not forced on Custom.
        old.insert("jump".to_owned(), "J".to_owned());
        assert_eq!(infer_profile(&old), Profile::Custom);
        assert!(!build_bindings(&with_preset_additions(&old, Profile::Custom)).flight.any());
        // A flight key the user cleared is respected (not refilled): Custom.
        let mut cleared = preset_entries(Profile::Classic);
        cleared.insert("profile".to_owned(), "classic".to_owned());
        cleared.insert("flight_pitch_down".to_owned(), "none".to_owned());
        assert_eq!(infer_profile(&cleared), Profile::Custom);
    }

    #[test]
    fn stock_classic_preset_additions_upgrade_and_custom_bindings_stay() {
        let mut stock = preset_entries(Profile::Classic);
        stock.remove("radio_wheel");
        stock.remove("headlights");
        for &(key, value) in PREVIOUS_CLASSIC_FLIGHT {
            stock.insert(key.into(), value.into());
        }
        stock.insert("profile".into(), "classic".into());

        let load = |entries: &mut HashMap<String, String>| {
            let mut text = entries.iter().map(|(key, value)| format!("{key} = {value}\n")).collect();
            load_profile(&mut text, entries)
        };
        let mut custom = stock.clone();
        custom.insert("flight_pitch_up".into(), "T".into());
        assert_eq!(load(&mut custom), Profile::Custom);
        assert_eq!(build_bindings(&custom).flight.pitch_up, vec![b'T']);
        assert!(!custom.contains_key("radio_wheel"));
        assert!(!custom.contains_key("headlights"));

        let mut compact = stock.clone();
        compact.remove("flight_pitch_up");
        compact.insert("flightpitchup".into(), "T".into());
        assert_eq!(load(&mut compact), Profile::Custom);
        assert_eq!(build_bindings(&compact).flight.pitch_up, vec![b'T']);

        let mut older = stock.clone();
        older.insert("right_stick_drag".into(), "MOUSE5".into());
        assert_eq!(load(&mut older), Profile::Classic);
        assert_eq!(build_bindings(&older), build_bindings(&preset_entries(Profile::Classic)));

        assert_eq!(load(&mut stock), Profile::Classic);
        assert_eq!(stock.get("radio_wheel").map(String::as_str), Some("Q"));
        assert_eq!(stock.get("headlights").map(String::as_str), Some("H"));
        assert_eq!(build_bindings(&stock), build_bindings(&preset_entries(Profile::Classic)));
    }

    #[test]
    fn switching_to_modern_removes_flight_and_drag_keys() {
        let mut text = "sensitivity = 2.0\nflight_pitch_down = NUM8\nleft_stick_drag = MOUSE4\nprofile = classic\n".to_owned();
        let mut entries = parse_ini_text(&text);
        apply_profile_to(&mut text, &mut entries, Profile::Modern);
        let parsed = parse_ini_text(&text);
        assert!(!parsed.contains_key("flight_pitch_down"));
        assert!(!parsed.contains_key("left_stick_drag"));
        assert_eq!(parsed.get("sensitivity").map(String::as_str), Some("2.0"));
        apply_profile_to(&mut text, &mut entries, Profile::Classic);
        let parsed = parse_ini_text(&text);
        assert_eq!(parsed.get("flight_roll_right").map(String::as_str), Some("NUM6, L"));
        assert_eq!(infer_profile(&parsed), Profile::Classic);
    }

    fn fly(b: &Bindings, keys: &[KeyState], mb: u32) -> (u32, f32, f32, f32, f32) {
        let mut buttons = eval_flight_buttons(b, keys, mb, true);
        let (mut lt, mut rt) = (0.0, 0.0);
        let mut lx = 0.0;
        let mut ly = 0.0;
        apply_flight_overrides(b, keys, mb, &mut buttons, &mut lt, &mut rt, &mut lx, &mut ly);
        (buttons, lt, rt, lx, ly)
    }

    #[test]
    fn pilot_seat_keys_map_to_console_pad_flight_controls() {
        let b = build_bindings(&preset_entries(Profile::Classic));
        // Pitch and roll stay independent of throttle.
        for vk in [0x68, b'I'] {
            assert_eq!(fly(&b, &[ks(vk)], 0), (0, 0.0, 0.0, 0.0, 1.0));
        }
        for vk in [0x65, b'K'] {
            assert_eq!(fly(&b, &[ks(vk)], 0), (0, 0.0, 0.0, 0.0, -1.0));
        }
        for vk in [0x64, b'J'] {
            assert_eq!(fly(&b, &[ks(vk)], 0), (0, 0.0, 0.0, -1.0, 0.0));
        }
        for vk in [0x66, b'L'] {
            assert_eq!(fly(&b, &[ks(vk)], 0), (0, 0.0, 0.0, 1.0, 0.0));
        }
        // Yaw sends the game's rudder buttons with the left stick centered.
        for vk in [b'A', 0x67] {
            assert_eq!(fly(&b, &[ks(vk)], 0), (X, 0.0, 0.0, 0.0, 0.0));
        }
        for vk in [b'D', 0x69] {
            assert_eq!(fly(&b, &[ks(vk)], 0), (B, 0.0, 0.0, 0.0, 0.0));
        }
        for vk in [b'W', 0x6B] {
            assert_eq!(fly(&b, &[ks(vk)], 0), (0, 0.0, 1.0, 0.0, 0.0));
        }
        for vk in [b'S', 0x6D] {
            assert_eq!(fly(&b, &[ks(vk)], 0), (0, 1.0, 0.0, 0.0, 0.0));
        }
        // Takeoff: keep W held and pull up with either pitch key, no mouse buttons.
        for vk in [0x65, b'K'] {
            let held = [ks(b'W'), ks(vk)];
            assert_eq!(fly(&b, &held, 0), (0, 0.0, 1.0, 0.0, -1.0));
            assert_eq!(keyboard_right_stick(&b, &held, 0, true), (0.0, 0.0));
        }
        // Helicopter: climb and pitch forward together, without mouse input.
        assert_eq!(fly(&b, &[ks(b'W'), ks(b'I')], 0), (0, 0.0, 1.0, 0.0, 1.0));
        assert_eq!(fly(&b, &[ks(b'S'), ks(b'I')], 0), (0, 1.0, 0.0, 0.0, 1.0));
        // Space / Num0 fire (RB), it does not jump / handbrake (A).
        for vk in [0x20, 0x60] {
            assert_eq!(fly(&b, &[ks(vk)], 0).0, RIGHT_SHOULDER);
        }
        // G landing gear (L3), not walk.
        assert_eq!(fly(&b, &[ks(b'G')], 0).0, LEFT_STICK);
        // LMB / RMB keep RT / LT (the triggers mnk_pad sets are not cleared).
        let (mut buttons, mut lt, mut rt, mut lx, mut ly) = (0, 1.0, 1.0, 0.0, 0.0);
        apply_flight_overrides(&b, &[], MB_LEFT | MB_RIGHT, &mut buttons, &mut lt, &mut rt, &mut lx, &mut ly);
        assert_eq!((lt, rt), (1.0, 1.0));
        // Diagonals: nose up + roll right together.
        let (_, _, _, lx, ly) = fly(&b, &[ks(0x65), ks(0x66)], 0);
        assert_eq!((lx, ly), (1.0, -1.0));
        // The key and its numpad twin together do not double the stick.
        assert_eq!(fly(&b, &[ks(b'I'), ks(0x68)], 0).4, 1.0);
    }

    #[test]
    fn flight_keys_win_over_their_on_foot_button_and_free_move_keys_still_steer() {
        // Custom: Num8 also bound to D-pad Up, W left as a move key only.
        let b = build_bindings(&parse_ini_text(
            "dpad_up = NUM8\nflight_pitch_down = NUM8\nflight_yaw_left = Q\n",
        ));
        let (buttons, _, rt, _, ly) = fly(&b, &[ks(0x68)], 0);
        assert_eq!(buttons & UP, 0, "Num8 flies, it does not press D-pad Up");
        assert_eq!(ly, 1.0);
        assert_eq!(rt, 0.0);
        // Q is yaw (X), not cover (RB); W still pushes the left stick.
        assert_eq!(fly(&b, &[ks(b'Q')], 0).0, X);
        assert_eq!(fly(&b, &[ks(b'W')], 0).4, 1.0);
        // Off the pilot seat nothing changes: Num8 is D-pad Up, Q is cover.
        assert_eq!(eval_buttons(&b, &[ks(0x68)], 0, false, false, false), UP);
        assert_eq!(eval_buttons(&b, &[ks(b'Q')], 0, false, false, false), RIGHT_SHOULDER);
    }

    #[test]
    fn flight_keys_accept_the_compact_spelling_of_upstream_pr_794() {
        let b = build_bindings(&parse_ini_text("FlightPitchDown = Num8\nflightyawleft = Q\nFlightFire = Mouse4, Space\nflightgear = G\n"));
        assert_eq!(b.flight.pitch_down, vec![0x68]);
        assert_eq!(b.flight.yaw_left, vec![b'Q']);
        assert_eq!(parse_vk("NumAdd"), Some(0x6B));
        assert_eq!(vk_name(0x6D), "NumSubtract");
        assert_eq!(b.flight.fire, vec![0x05, 0x20]);
        assert_eq!(b.flight.gear, vec![b'G']);
        // Flying with a fire key: Space does not also jump, and Mouse4 is not LB.
        assert_eq!(fly(&b, &[ks(0x20)], 0).0, RIGHT_SHOULDER);
        assert_eq!(fly(&b, &[], MB_X1).0, RIGHT_SHOULDER);
    }

    #[test]
    fn puzzle_drag_holds_its_place_and_turns_round_the_rim() {
        let range = 400.0;
        // 200 counts right: half a stick, held while the mouse rests.
        let p = drag_step((0.0, 0.0), 200.0, 0.0, range, false);
        assert!((p.0 - 0.5).abs() < 1e-6 && p.1 == 0.0);
        assert_eq!(drag_step(p, 0.0, 0.0, range, false), p);
        // Mouse up (negative counts) is stick up; invert_y flips it.
        assert!(drag_step((0.0, 0.0), 0.0, -400.0, range, false).1 > 0.99);
        assert!(drag_step((0.0, 0.0), 0.0, -400.0, range, true).1 < -0.99);
        // Pushed past the rim it stays on the unit circle and turns with the mouse.
        let rim = drag_step((0.0, 0.0), 4000.0, 0.0, range, false);
        assert!((rim.0 - 1.0).abs() < 1e-6);
        let turned = drag_step(rim, 0.0, -400.0, range, false);
        assert!((turned.0.hypot(turned.1) - 1.0).abs() < 1e-5);
        assert!(turned.1 > 0.5, "moving up at the right rim turns it upward");
        // Output: tiny drags rest, others clear the dead zone keeping the angle.
        assert_eq!(drag_output((0.01, 0.0)), (0.0, 0.0));
        let o = drag_output((0.1, 0.1));
        assert!((o.0 - o.1).abs() < 1e-6 && o.0.hypot(o.1) > DRAG_DEAD_ZONE);
        let full = drag_output((1.0, 0.0));
        assert!((full.0 - 1.0).abs() < 1e-6);
    }

    #[test]
    fn puzzle_drag_recenters_on_release_and_starts_from_the_center() {
        let mut slot = None;
        assert!(advance_drag(&mut slot, true, 400.0, 0.0, 400.0, false).is_some());
        let held = advance_drag(&mut slot, true, 0.0, 0.0, 400.0, false).unwrap();
        assert!((held.0 - 1.0).abs() < 1e-5 && held.1 == 0.0, "held where the mouse left it");
        assert_eq!(advance_drag(&mut slot, false, 50.0, 0.0, 400.0, false), None);
        assert_eq!(slot, None);
        let again = advance_drag(&mut slot, true, 0.0, 0.0, 400.0, false);
        assert_eq!(again, Some((0.0, 0.0)), "a new hold starts centered");
    }

    #[test]
    fn with_both_drags_held_the_mouse_moves_only_the_one_pressed_last() {
        let mut d = DragSticks::default();
        let (left, right) = advance_drags(&mut d, true, false, 400.0, 0.0, 400.0, false);
        assert!(left.is_some_and(|l| (l.0 - 1.0).abs() < 1e-5) && right.is_none());
        let (left, right) = advance_drags(&mut d, true, true, -400.0, 0.0, 400.0, false);
        assert!(left.is_some_and(|l| (l.0 - 1.0).abs() < 1e-5), "the left stick stays right");
        assert!(right.is_some_and(|r| (r.0 + 1.0).abs() < 1e-5), "the right stick goes left");
        let (left, right) = advance_drags(&mut d, true, true, 0.0, -400.0, 400.0, false);
        assert!(left.is_some_and(|l| (l.0 - 1.0).abs() < 1e-5));
        assert!(right.is_some_and(|r| r.1 > 0.5), "the newest drag keeps the mouse");
        let (left, right) = advance_drags(&mut d, true, false, 0.0, 400.0, 400.0, false);
        assert!(right.is_none());
        assert!(left.is_some_and(|l| l.1 < -0.5), "alone again, the left drag takes the mouse back");
    }

    #[test]
    fn side_buttons_bound_to_a_drag_do_not_press_lb_rb_or_show_in_prompts() {
        let b = build_bindings(&preset_entries(Profile::Classic));
        assert_eq!(eval_buttons(&b, &[], MB_X1, false, false, true), 0);
        assert_eq!(eval_buttons(&b, &[], MB_X2, false, false, true), 0);
        use larp_core::pad::PadControl as C;
        let bound = bound_keys_of(&b);
        assert!(!keys_of(&bound, C::LeftShoulder).contains(&0x05));
        assert!(!keys_of(&bound, C::RightShoulder).contains(&0x06));
        // Modern PC default: the side buttons are still LB / RB.
        let d = default_bindings();
        assert_eq!(eval_buttons(&d, &[], MB_X1, false, false, true), LEFT_SHOULDER);
        assert_eq!(eval_buttons(&d, &[], MB_X2, false, false, true), RIGHT_SHOULDER);
    }

    #[test]
    fn raw_input_retarget_and_capture_ownership_policies() {
        // Null HWND never triggers registration; initial non-null HWND does.
        assert!(!needs_raw_input_registration(0, 0, false));
        assert!(!needs_raw_input_registration(0, 0, true));
        assert!(!needs_raw_input_registration(0x1000, 0, true));
        assert!(needs_raw_input_registration(0, 0x1000, false));
        assert!(needs_raw_input_registration(0, 0x1000, true));

        // Same HWND never re-registers even with `force_retarget = true`.
        assert!(!needs_raw_input_registration(0x1000, 0x1000, false));
        assert!(!needs_raw_input_registration(0x1000, 0x1000, true));

        // Distinct HWND only retargets when `force_retarget = true`.
        assert!(!needs_raw_input_registration(0x1000, 0x2000, false));
        assert!(needs_raw_input_registration(0x1000, 0x2000, true));

        // Active capture ownership requires `captured == true`, non-null HWND, and exact match.
        assert!(!active_capture_matches(false, 0, 0));
        assert!(!active_capture_matches(false, 0x2000, 0x2000));
        assert!(!active_capture_matches(true, 0, 0));
        assert!(!active_capture_matches(true, 0, 0x1000));
        assert!(!active_capture_matches(true, 0x2000, 0));
        assert!(active_capture_matches(true, 0x2000, 0x2000));
        assert!(!active_capture_matches(true, 0x2000, 0x1000));

        // Window focus ownership rejects null HWNDs and falls back to RAW_INPUT_HWND when released for F10/map.
        assert!(!owns_window_focus(0, 0, 0));
        assert!(!owns_window_focus(0x2000, 0x2000, 0));
        assert!(owns_window_focus(0x2000, 0x1000, 0x2000));
        assert!(!owns_window_focus(0x2000, 0x1000, 0x1000));
        assert!(owns_window_focus(0, 0, 0x1000));
        assert!(owns_window_focus(0, 0x2000, 0x2000));
        assert!(!owns_window_focus(0, 0x2000, 0x1000));
    }

    #[cfg(windows)]
    struct MockOsGuard;

    #[cfg(windows)]
    impl MockOsGuard {
        fn install() -> Self {
            let mut guard = MOCK_OS.lock().unwrap_or_else(|e| e.into_inner());
            *guard = Some(MockOsState {
                register_result: true,
                register_hook: None,
                raw_mouse_delta: None,
                ops: Vec::new(),
                thread_cursor_counts: HashMap::new(),
            });
            Self
        }

        fn set_register_result(ok: bool) {
            let mut guard = MOCK_OS.lock().unwrap_or_else(|e| e.into_inner());
            if let Some(mock) = guard.as_mut() {
                mock.register_result = ok;
            }
        }

        fn set_register_hook(hook: Option<RegisterHook>) {
            let mut guard = MOCK_OS.lock().unwrap_or_else(|e| e.into_inner());
            if let Some(mock) = guard.as_mut() {
                mock.register_hook = hook;
            }
        }

        fn set_raw_mouse_delta(delta: Option<(i32, i32)>) {
            let mut guard = MOCK_OS.lock().unwrap_or_else(|e| e.into_inner());
            if let Some(mock) = guard.as_mut() {
                mock.raw_mouse_delta = delta;
            }
        }

        fn take_ops() -> Vec<MockOsOp> {
            let mut guard = MOCK_OS.lock().unwrap_or_else(|e| e.into_inner());
            guard
                .as_mut()
                .map(|mock| std::mem::take(&mut mock.ops))
                .unwrap_or_default()
        }

        fn thread_cursor_counts(tid: std::thread::ThreadId) -> (usize, usize) {
            let guard = MOCK_OS.lock().unwrap_or_else(|e| e.into_inner());
            guard
                .as_ref()
                .and_then(|mock| mock.thread_cursor_counts.get(&tid).copied())
                .unwrap_or((0, 0))
        }
    }

    #[cfg(windows)]
    impl Drop for MockOsGuard {
        fn drop(&mut self) {
            let mut guard = MOCK_OS.lock().unwrap_or_else(|e| e.into_inner());
            *guard = None;
        }
    }

    #[cfg(windows)]
    struct CaptureStateReset {
        prev_presenter_handler: Option<larp_gpu::WindowMessageHandler>,
        install_presenter: bool,
        captured: bool,
        raw_input_hwnd: usize,
        capture_hwnd: usize,
        thread_hidden_by_hwnd: usize,
        mnk_live_enabled: bool,
        rebind_capturing: bool,
        map_released: bool,
        pad_last_active: bool,
        uncaptured_mouse_xy: u32,
        uncaptured_mouse_xy_valid: bool,
        menu_open: bool,
        menu_capture: u8,
        mouse_buttons: u32,
        right_stick_mouse_active: bool,
        raw_motion: u64,
        wheel_accum: i32,
    }

    #[cfg(windows)]
    impl CaptureStateReset {
        fn save_and_reset(install_presenter: bool) -> Self {
            let _ = mnk_enabled();
            let prev_presenter_handler = if install_presenter {
                larp_gpu::on_presenter_message(Some(handle_window_message))
            } else {
                None
            };
            let saved = Self {
                prev_presenter_handler,
                install_presenter,
                captured: CAPTURED.load(Ordering::Relaxed),
                raw_input_hwnd: raw_input_hwnd(),
                capture_hwnd: CAPTURE_HWND.load(Ordering::Relaxed),
                thread_hidden_by_hwnd: thread_hidden_by_hwnd(),
                mnk_live_enabled: MNK_LIVE_ENABLED.load(Ordering::Relaxed),
                rebind_capturing: REBIND_CAPTURING.load(Ordering::Relaxed),
                map_released: MAP_RELEASED.load(Ordering::Relaxed),
                pad_last_active: PAD_LAST_ACTIVE.load(Ordering::Relaxed),
                uncaptured_mouse_xy: UNCAPTURED_MOUSE_XY.load(Ordering::Relaxed),
                uncaptured_mouse_xy_valid: UNCAPTURED_MOUSE_XY_VALID.load(Ordering::Relaxed),
                menu_open: crate::settings::is_open(),
                menu_capture: MENU_CAPTURE.load(Ordering::Relaxed),
                mouse_buttons: MOUSE_BUTTONS.load(Ordering::Relaxed),
                right_stick_mouse_active: RIGHT_STICK_MOUSE_ACTIVE.load(Ordering::Relaxed),
                raw_motion: RAW_MOTION.load(Ordering::Relaxed),
                wheel_accum: WHEEL_ACCUM.load(Ordering::Relaxed),
            };
            MNK_LIVE_ENABLED.store(true, Ordering::Relaxed);
            REBIND_CAPTURING.store(false, Ordering::Relaxed);
            MAP_RELEASED.store(false, Ordering::Relaxed);
            PAD_LAST_ACTIVE.store(false, Ordering::Relaxed);
            UNCAPTURED_MOUSE_XY_VALID.store(false, Ordering::Relaxed);
            crate::settings::set_menu_open_for_test(false);
            MENU_CAPTURE.store(MENU_CAP_IDLE, Ordering::Relaxed);
            CAPTURED.store(false, Ordering::Relaxed);
            *RAW_INPUT_HWND.lock().unwrap_or_else(|e| e.into_inner()) = 0;
            CAPTURE_HWND.store(0, Ordering::Relaxed);
            set_thread_hidden_by_hwnd_for_test(0);
            MOUSE_BUTTONS.store(0, Ordering::Relaxed);
            RIGHT_STICK_MOUSE_ACTIVE.store(false, Ordering::Relaxed);
            RAW_MOTION.store(0, Ordering::Relaxed);
            WHEEL_ACCUM.store(0, Ordering::Relaxed);
            WHEEL_GAP.store(false, Ordering::Relaxed);
            saved
        }
    }

    #[cfg(windows)]
    impl Drop for CaptureStateReset {
        fn drop(&mut self) {
            if self.install_presenter {
                let _ = larp_gpu::on_presenter_message(self.prev_presenter_handler);
            }
            CAPTURED.store(self.captured, Ordering::Relaxed);
            *RAW_INPUT_HWND.lock().unwrap_or_else(|e| e.into_inner()) = self.raw_input_hwnd;
            CAPTURE_HWND.store(self.capture_hwnd, Ordering::Relaxed);
            set_thread_hidden_by_hwnd_for_test(self.thread_hidden_by_hwnd);
            MNK_LIVE_ENABLED.store(self.mnk_live_enabled, Ordering::Relaxed);
            REBIND_CAPTURING.store(self.rebind_capturing, Ordering::Relaxed);
            MAP_RELEASED.store(self.map_released, Ordering::Relaxed);
            PAD_LAST_ACTIVE.store(self.pad_last_active, Ordering::Relaxed);
            UNCAPTURED_MOUSE_XY.store(self.uncaptured_mouse_xy, Ordering::Relaxed);
            UNCAPTURED_MOUSE_XY_VALID.store(self.uncaptured_mouse_xy_valid, Ordering::Relaxed);
            crate::settings::set_menu_open_for_test(self.menu_open);
            MENU_CAPTURE.store(self.menu_capture, Ordering::Relaxed);
            MOUSE_BUTTONS.store(self.mouse_buttons, Ordering::Relaxed);
            RIGHT_STICK_MOUSE_ACTIVE.store(self.right_stick_mouse_active, Ordering::Relaxed);
            RAW_MOTION.store(self.raw_motion, Ordering::Relaxed);
            WHEEL_ACCUM.store(self.wheel_accum, Ordering::Relaxed);
        }
    }

    #[test]
    fn controls_candidates_add_the_data_folder_last_and_each_place_once() {
        let bin = PathBuf::from("/larp/bin/controls.ini");
        let got = controls_candidates(
            vec![
                PathBuf::from("/larp/controls.ini"),
                bin.clone(),
                bin.clone(),
            ],
            std::path::Path::new("/data/7952987A/settings.ini"),
        );
        assert_eq!(
            got,
            vec![
                PathBuf::from("/larp/controls.ini"),
                bin,
                PathBuf::from("/data/7952987A/controls.ini"),
            ]
        );
    }

    #[test]
    fn controls_candidates_take_a_folder_once_whatever_its_case_or_slashes() {
        let got = controls_candidates(
            vec![
                PathBuf::from(r"C:\Games\Larp\controls.ini"),
                PathBuf::from(r"c:\games\larp\CONTROLS.INI"),
                PathBuf::from("c:/Games/Larp/controls.ini"),
            ],
            std::path::Path::new(r"C:\GAMES\LARP\settings.ini"),
        );
        // The first spelling met is the one kept.
        assert_eq!(got, vec![PathBuf::from(r"C:\Games\Larp\controls.ini")]);
    }

    #[test]
    fn first_controls_takes_the_first_readable_file_even_when_empty() {
        let root = std::env::temp_dir().join(format!("larp-controls-first-{}", std::process::id()));
        let (high, data) = (root.join("larp"), root.join("data").join("7952987A"));
        std::fs::create_dir_all(&high).unwrap();
        std::fs::create_dir_all(&data).unwrap();
        let missing = root.join("bin").join("controls.ini");
        std::fs::write(data.join("controls.ini"), "sensitivity=2.5\n").unwrap();

        // Only the title's data folder has one: it is loaded, its keys read.
        let order = [
            missing.clone(),
            high.join("controls.ini"),
            data.join("controls.ini"),
        ];
        let (found, tried) = first_controls(&order);
        let (path, text) = found.unwrap();
        assert_eq!(path, data.join("controls.ini"));
        assert_eq!(
            parse_ini_text(&text).get("sensitivity").map(String::as_str),
            Some("2.5")
        );
        assert_eq!(tried.len(), 3);

        // An empty file earlier in the order wins: loaded (no warning), no keys.
        std::fs::write(high.join("controls.ini"), "").unwrap();
        let (found, tried) = first_controls(&order);
        let (path, text) = found.unwrap();
        assert_eq!(path, high.join("controls.ini"));
        assert!(parse_ini_text(&text).is_empty());
        assert_eq!(tried.len(), 2);

        // None anywhere: nothing loaded, every place tried.
        let none = [missing.clone(), root.join("nowhere").join("controls.ini")];
        assert_eq!(
            first_controls(&none),
            (None, none.iter().map(|p| p.display().to_string()).collect())
        );
        std::fs::remove_dir_all(&root).ok();
    }

    #[test]
    fn controls_candidates_skip_a_settings_file_with_no_folder() {
        let got = controls_candidates(
            vec![PathBuf::from("controls.ini")],
            std::path::Path::new("settings.ini"),
        );
        assert_eq!(got, vec![PathBuf::from("controls.ini")]);
    }

    #[cfg(windows)]
    #[test]
    fn opening_settings_restores_the_stationary_pointer_after_releasing_capture() {
        let _guard = INPUT_TEST_LOCK
            .lock()
            .unwrap_or_else(std::sync::PoisonError::into_inner);
        let _mock = MockOsGuard::install();
        let _reset = CaptureStateReset::save_and_reset(false);
        let target = 0x1001;
        let hwnd = target as windows_sys::Win32::Foundation::HWND;
        assert!(set_capture(hwnd, true));
        MockOsGuard::take_ops();

        crate::settings::set_menu_open_for_test(true);
        assert!(handle_window_message(hwnd, pad_cursor::SETTINGS_OPENED, 0, 0));
        assert!(!mouse_captured());
        assert_eq!(
            MockOsGuard::take_ops(),
            vec![
                MockOsOp::Unclip,
                MockOsOp::ShowCursor,
                MockOsOp::RestoreSettingsCursor(target),
            ],
        );

        crate::settings::set_menu_open_for_test(false);
        assert!(handle_window_message(hwnd, pad_cursor::SETTINGS_OPENED, 0, 0));
        assert!(MockOsGuard::take_ops().is_empty());
    }

    #[cfg(windows)]
    #[test]
    fn syskeydown_f10_releases_mouse_capture_without_releasing_on_other_syskeys() {
        use windows_sys::Win32::UI::WindowsAndMessaging as wm;

        let _guard = INPUT_TEST_LOCK
            .lock()
            .unwrap_or_else(std::sync::PoisonError::into_inner);
        let _mock = MockOsGuard::install();
        let _reset = CaptureStateReset::save_and_reset(false);

        const TEST_RAW: usize = 0x1001;
        let hwnd = TEST_RAW as windows_sys::Win32::Foundation::HWND;
        assert!(set_capture(hwnd, true));

        // Non-F10 system key (VK_MENU / Alt) must leave capture intact.
        assert!(!handle_window_message(hwnd, wm::WM_SYSKEYDOWN, 0x12, 0));
        assert!(mouse_captured());
        assert_eq!(MENU_CAPTURE.load(Ordering::Relaxed), MENU_CAP_IDLE);

        // Windows delivers F10 via WM_SYSKEYDOWN: releases capture and arms handoff.
        assert!(!handle_window_message(hwnd, wm::WM_SYSKEYDOWN, 0x79, 0));
        assert!(!mouse_captured());
        assert_eq!(MENU_CAPTURE.load(Ordering::Relaxed), MENU_CAP_F10_PENDING);

        // Mouse motion before the 8 ms poll thread opens the menu must not re-capture early.
        assert!(!handle_window_message(hwnd, wm::WM_MOUSEMOVE, 0, 0));
        assert!(!mouse_captured());

        // Once the menu opens, the handoff promotes to MENU_CAP_OPEN while staying released.
        crate::settings::set_menu_open_for_test(true);
        assert!(!handle_window_message(hwnd, wm::WM_MOUSEMOVE, 0, 0));
        assert!(!mouse_captured());
        assert_eq!(MENU_CAPTURE.load(Ordering::Relaxed), MENU_CAP_OPEN);

        // Closing the menu by any route restores mouse capture on the next mouse event.
        crate::settings::set_menu_open_for_test(false);
        assert!(!handle_window_message(hwnd, wm::WM_MOUSEMOVE, 0, 0));
        assert!(mouse_captured());
        assert_eq!(MENU_CAPTURE.load(Ordering::Relaxed), MENU_CAP_IDLE);

        // If capture was already off before F10 (e.g. F6), opening/closing does not hijack it.
        assert!(!set_capture(hwnd, false));
        assert!(!handle_window_message(hwnd, wm::WM_KEYDOWN, 0x79, 0));
        crate::settings::set_menu_open_for_test(true);
        assert!(!handle_window_message(hwnd, wm::WM_MOUSEMOVE, 0, 0));
        crate::settings::set_menu_open_for_test(false);
        assert!(!handle_window_message(hwnd, wm::WM_MOUSEMOVE, 0, 0));
        assert!(!mouse_captured());

        // Losing focus while the menu is open cancels pending re-capture.
        assert!(set_capture(hwnd, true));
        assert!(!handle_window_message(hwnd, wm::WM_SYSKEYDOWN, 0x79, 0));
        crate::settings::set_menu_open_for_test(true);
        assert!(!handle_window_message(hwnd, wm::WM_MOUSEMOVE, 0, 0));
        assert!(!handle_window_message(hwnd, wm::WM_KILLFOCUS, 0, 0));
        crate::settings::set_menu_open_for_test(false);
        assert!(!handle_window_message(hwnd, wm::WM_MOUSEMOVE, 0, 0));
        assert!(!mouse_captured());
    }

    #[test]
    fn wheel_scroll_switches_to_dpad_up_down_only_when_scope_zoom_active() {
        assert_eq!(wheel_button_for(1, false), LEFT);
        assert_eq!(wheel_button_for(-1, false), RIGHT);
        assert_eq!(wheel_button_for(0, false), 0);
        assert_eq!(wheel_button_for(1, true), UP);
        assert_eq!(wheel_button_for(-1, true), DOWN);
        assert_eq!(wheel_button_for(0, true), 0);

        assert_eq!(scroll_scope_zoom_from_ini(&parse_ini_text("scroll_scope_zoom = 1\n")), Some(true));
        assert_eq!(scroll_scope_zoom_from_ini(&parse_ini_text("scroll_scope_zoom = on\n")), Some(true));
        assert_eq!(scroll_scope_zoom_from_ini(&parse_ini_text("scroll_scope_zoom = true\n")), Some(true));
        assert_eq!(scroll_scope_zoom_from_ini(&parse_ini_text("scroll_scope_zoom = 0\n")), Some(false));
        assert_eq!(scroll_scope_zoom_from_ini(&parse_ini_text("")), None);
    }

    #[test]
    fn scroll_scope_zoom_gate_checks_seat_ui_and_trigger_threshold() {
        use crate::vehicle::Seat;

        assert!(scroll_scope_zoom_active(true, Seat::None, false, false, 1.0));
        assert!(scroll_scope_zoom_active(true, Seat::None, false, false, 0.51));
        assert!(!scroll_scope_zoom_active(false, Seat::None, false, false, 1.0));
        assert!(!scroll_scope_zoom_active(true, Seat::Driver, false, false, 1.0));
        assert!(!scroll_scope_zoom_active(true, Seat::AircraftPilot, false, false, 1.0));
        assert!(!scroll_scope_zoom_active(true, Seat::Passenger, false, false, 1.0));
        assert!(!scroll_scope_zoom_active(true, Seat::None, true, false, 1.0));
        assert!(!scroll_scope_zoom_active(true, Seat::None, false, true, 1.0));
        assert!(!scroll_scope_zoom_active(true, Seat::None, false, false, 0.0));
        assert!(!scroll_scope_zoom_active(true, Seat::None, false, false, 0.5));
    }

    #[cfg(windows)]
    #[test]
    fn real_uncaptured_mouse_motion_reclaims_capture_after_pad_closed_menu() {
        use windows_sys::Win32::UI::WindowsAndMessaging as wm;

        let _guard = INPUT_TEST_LOCK
            .lock()
            .unwrap_or_else(std::sync::PoisonError::into_inner);
        let _mock = MockOsGuard::install();
        let _reset = CaptureStateReset::save_and_reset(false);
        let hwnd = 0x1001usize as windows_sys::Win32::Foundation::HWND;
        assert!(set_capture(hwnd, true));
        PAD_LAST_ACTIVE.store(true, Ordering::Relaxed);
        assert!(!handle_window_message(hwnd, wm::WM_SYSKEYDOWN, 0x79, 0));
        crate::settings::set_menu_open_for_test(true);
        assert!(!handle_window_message(hwnd, wm::WM_MOUSEMOVE, 0, 0));
        crate::settings::set_menu_open_for_test(false);
        assert!(!crate::mapmouse::is_map_active());

        // Stationary notifications do not switch ownership back to the mouse.
        assert!(!handle_window_message(hwnd, wm::WM_MOUSEMOVE, 0, 0));
        assert!(!mouse_captured());
        assert!(pad_last_active());

        // Sub-threshold movement keeps pad ownership; four client-pixel counts recapture.
        assert!(!handle_window_message(hwnd, wm::WM_MOUSEMOVE, 0, 2));
        assert!(!mouse_captured());
        assert!(pad_last_active());
        assert!(!handle_window_message(hwnd, wm::WM_MOUSEMOVE, 0, 4));
        assert!(mouse_captured());
        assert!(!pad_last_active());
    }

    #[cfg(windows)]
    #[test]
    fn presenter_hwnd_captures_retargets_raw_input_and_handles_f10_focus_and_teardown() {
        use windows_sys::Win32::UI::WindowsAndMessaging as wm;

        let _guard = INPUT_TEST_LOCK
            .lock()
            .unwrap_or_else(std::sync::PoisonError::into_inner);
        let _mock = MockOsGuard::install();
        let _reset = CaptureStateReset::save_and_reset(true);

        const TITLE_RAW: usize = 0x1001;
        const PRESENTER_RAW: usize = 0x2002;
        const NEXT_PRESENTER_RAW: usize = 0x3003;
        let title_hwnd = TITLE_RAW as windows_sys::Win32::Foundation::HWND;
        let presenter_hwnd = PRESENTER_RAW as windows_sys::Win32::Foundation::HWND;
        let next_presenter_hwnd = NEXT_PRESENTER_RAW as windows_sys::Win32::Foundation::HWND;

        // (a) Initial title HWND registration (plus failed registration does not latch).
        MockOsGuard::set_register_result(false);
        assert!(!handle_window_message(title_hwnd, wm::WM_MOUSEMOVE, 0, 0));
        assert_eq!(raw_input_hwnd(), 0);
        assert_eq!(MockOsGuard::take_ops(), vec![MockOsOp::RegisterRaw(TITLE_RAW)]);

        MockOsGuard::set_register_result(true);
        assert!(!handle_window_message(title_hwnd, wm::WM_MOUSEMOVE, 0, 0));
        assert_eq!(raw_input_hwnd(), TITLE_RAW);
        assert!(!mouse_captured());
        assert_eq!(CAPTURE_HWND.load(Ordering::Acquire), 0);
        assert_eq!(MockOsGuard::take_ops(), vec![MockOsOp::RegisterRaw(TITLE_RAW)]);

        // Passive mouse move on presenter does not steal Raw Input before focus/click.
        assert!(!larp_gpu::dispatch_presenter_message(
            presenter_hwnd,
            wm::WM_MOUSEMOVE,
            0,
            0,
        ));
        assert_eq!(raw_input_hwnd(), TITLE_RAW);
        assert!(MockOsGuard::take_ops().is_empty());

        // (b) Clicking PRESENTER_HWND captures on PRESENTER_HWND and retargets Raw Input.
        assert!(larp_gpu::dispatch_presenter_message(
            presenter_hwnd,
            wm::WM_LBUTTONDOWN,
            1,
            0,
        ));
        assert!(mouse_captured());
        assert_eq!(CAPTURE_HWND.load(Ordering::Acquire), PRESENTER_RAW);
        assert_eq!(raw_input_hwnd(), PRESENTER_RAW);
        assert_eq!(MOUSE_BUTTONS.load(Ordering::Relaxed) & MB_LEFT, 0);
        assert_eq!(
            MockOsGuard::take_ops(),
            vec![
                MockOsOp::RegisterRaw(PRESENTER_RAW),
                MockOsOp::ClipCenter(PRESENTER_RAW),
                MockOsOp::HideCursor,
            ]
        );

        // Subsequent click while captured on PRESENTER_HWND records MB_LEFT without re-capturing.
        assert!(!larp_gpu::dispatch_presenter_message(
            presenter_hwnd,
            wm::WM_LBUTTONDOWN,
            1,
            0,
        ));
        assert_ne!(MOUSE_BUTTONS.load(Ordering::Relaxed) & MB_LEFT, 0);
        assert!(!larp_gpu::dispatch_presenter_message(
            presenter_hwnd,
            wm::WM_LBUTTONUP,
            0,
            0,
        ));
        assert_eq!(MOUSE_BUTTONS.load(Ordering::Relaxed) & MB_LEFT, 0);
        // Down and up both before a poll (a burst after a stall): that poll
        // still sees the click, the next one does not.
        assert_ne!(polled_mouse_buttons(true) & MB_LEFT, 0);
        assert_eq!(polled_mouse_buttons(true) & MB_LEFT, 0);
        assert!(MockOsGuard::take_ops().is_empty());

        // (c) Background TITLE_HWND focus loss, deactivation, resize, or teardown must NOT
        // release PRESENTER_HWND's capture or wipe PRESENTER_HWND's Raw Input target.
        assert!(!handle_window_message(title_hwnd, wm::WM_KILLFOCUS, 0, 0));
        assert!(!handle_window_message(title_hwnd, wm::WM_ACTIVATE, 0, 0));
        assert!(!handle_window_message(title_hwnd, wm::WM_SIZE, 0, 0));
        assert!(!handle_window_message(title_hwnd, wm::WM_DESTROY, 0, 0));
        assert!(!handle_window_message(title_hwnd, wm::WM_NCDESTROY, 0, 0));
        assert!(mouse_captured());
        assert_eq!(CAPTURE_HWND.load(Ordering::Acquire), PRESENTER_RAW);
        assert_eq!(raw_input_hwnd(), PRESENTER_RAW);
        assert!(MockOsGuard::take_ops().is_empty());

        // (d) VK_F10 (WM_SYSKEYDOWN) on PRESENTER_HWND releases and re-acquires after menu close.
        assert!(!larp_gpu::dispatch_presenter_message(
            presenter_hwnd,
            wm::WM_SYSKEYDOWN,
            0x79,
            0,
        ));
        assert!(!mouse_captured());
        assert_eq!(CAPTURE_HWND.load(Ordering::Acquire), 0);
        assert_eq!(raw_input_hwnd(), PRESENTER_RAW);
        assert_eq!(MENU_CAPTURE.load(Ordering::Relaxed), MENU_CAP_F10_PENDING);
        assert_eq!(
            MockOsGuard::take_ops(),
            vec![MockOsOp::Unclip, MockOsOp::ShowCursor]
        );

        crate::settings::set_menu_open_for_test(true);
        assert!(!larp_gpu::dispatch_presenter_message(
            presenter_hwnd,
            wm::WM_MOUSEMOVE,
            0,
            0,
        ));
        assert!(!mouse_captured());
        assert_eq!(MENU_CAPTURE.load(Ordering::Relaxed), MENU_CAP_OPEN);

        // Background TITLE_HWND focus loss while F10 menu is open on PRESENTER_HWND must
        // preserve MENU_CAPTURE, and a stray TITLE_HWND mouse move after close cannot
        // steal recapture from PRESENTER_HWND.
        assert!(!handle_window_message(title_hwnd, wm::WM_KILLFOCUS, 0, 0));
        assert!(!handle_window_message(title_hwnd, wm::WM_ACTIVATE, 0, 0));
        assert_eq!(MENU_CAPTURE.load(Ordering::Relaxed), MENU_CAP_OPEN);

        crate::settings::set_menu_open_for_test(false);
        assert!(!handle_window_message(title_hwnd, wm::WM_MOUSEMOVE, 0, 0));
        assert!(!mouse_captured());
        assert_eq!(MENU_CAPTURE.load(Ordering::Relaxed), MENU_CAP_OPEN);
        assert!(MockOsGuard::take_ops().is_empty());

        assert!(!larp_gpu::dispatch_presenter_message(
            presenter_hwnd,
            wm::WM_MOUSEMOVE,
            0,
            0,
        ));
        assert!(mouse_captured());
        assert_eq!(CAPTURE_HWND.load(Ordering::Acquire), PRESENTER_RAW);
        assert_eq!(MENU_CAPTURE.load(Ordering::Relaxed), MENU_CAP_IDLE);
        assert_eq!(
            MockOsGuard::take_ops(),
            vec![MockOsOp::ClipCenter(PRESENTER_RAW), MockOsOp::HideCursor]
        );

        // (e) WM_KILLFOCUS on PRESENTER_HWND releases capture.
        assert!(!larp_gpu::dispatch_presenter_message(
            presenter_hwnd,
            wm::WM_KILLFOCUS,
            0,
            0,
        ));
        assert!(!mouse_captured());
        assert_eq!(CAPTURE_HWND.load(Ordering::Acquire), 0);
        assert_eq!(
            MockOsGuard::take_ops(),
            vec![MockOsOp::Unclip, MockOsOp::ShowCursor]
        );

        // (f) WM_DESTROY / WM_NCDESTROY on PRESENTER_HWND releases capture AND clears
        // RAW_INPUT_HWND to 0 so a new presenter HWND re-registers cleanly.
        assert!(larp_gpu::dispatch_presenter_message(
            presenter_hwnd,
            wm::WM_LBUTTONDOWN,
            1,
            0,
        ));
        assert!(mouse_captured());
        assert_eq!(CAPTURE_HWND.load(Ordering::Acquire), PRESENTER_RAW);
        let _ = MockOsGuard::take_ops();

        assert!(!larp_gpu::dispatch_presenter_message(
            presenter_hwnd,
            wm::WM_DESTROY,
            0,
            0,
        ));
        assert!(!larp_gpu::dispatch_presenter_message(
            presenter_hwnd,
            wm::WM_NCDESTROY,
            0,
            0,
        ));
        assert!(!mouse_captured());
        assert_eq!(CAPTURE_HWND.load(Ordering::Acquire), 0);
        assert_eq!(raw_input_hwnd(), 0);
        assert_eq!(
            MockOsGuard::take_ops(),
            vec![MockOsOp::Unclip, MockOsOp::ShowCursor]
        );

        assert!(!larp_gpu::dispatch_presenter_message(
            next_presenter_hwnd,
            wm::WM_MOUSEMOVE,
            0,
            0,
        ));
        assert_eq!(raw_input_hwnd(), NEXT_PRESENTER_RAW);
        assert_eq!(
            MockOsGuard::take_ops(),
            vec![MockOsOp::RegisterRaw(NEXT_PRESENTER_RAW)]
        );

        // WM_SETFOCUS retargets Raw Input, and clicking a new foreground window on the
        // same thread hands off cursor hide ownership without double-hiding.
        assert!(handle_window_message(title_hwnd, wm::WM_LBUTTONDOWN, 1, 0));
        assert_eq!(CAPTURE_HWND.load(Ordering::Acquire), TITLE_RAW);
        assert_eq!(raw_input_hwnd(), TITLE_RAW);
        let _ = MockOsGuard::take_ops();

        assert!(!larp_gpu::dispatch_presenter_message(
            next_presenter_hwnd,
            wm::WM_SETFOCUS,
            0,
            0,
        ));
        assert_eq!(raw_input_hwnd(), NEXT_PRESENTER_RAW);
        assert_eq!(
            MockOsGuard::take_ops(),
            vec![MockOsOp::RegisterRaw(NEXT_PRESENTER_RAW)]
        );

        assert!(larp_gpu::dispatch_presenter_message(
            next_presenter_hwnd,
            wm::WM_LBUTTONDOWN,
            1,
            0,
        ));
        assert!(mouse_captured());
        assert_eq!(CAPTURE_HWND.load(Ordering::Acquire), NEXT_PRESENTER_RAW);
        assert_eq!(
            MockOsGuard::take_ops(),
            vec![MockOsOp::ClipCenter(NEXT_PRESENTER_RAW)]
        );

        // WM_DESTROY clears RAW_INPUT_HWND even when MNK is temporarily disabled.
        MNK_LIVE_ENABLED.store(false, Ordering::Relaxed);
        assert!(!larp_gpu::dispatch_presenter_message(
            next_presenter_hwnd,
            wm::WM_DESTROY,
            0,
            0,
        ));
        assert_eq!(raw_input_hwnd(), 0);
    }

    #[cfg(windows)]
    #[test]
    fn per_thread_cursor_balances_across_thread_transfer_release_and_same_thread_retarget() {
        use std::sync::mpsc::sync_channel;
        use windows_sys::Win32::UI::WindowsAndMessaging as wm;

        let _guard = INPUT_TEST_LOCK
            .lock()
            .unwrap_or_else(std::sync::PoisonError::into_inner);
        let _mock = MockOsGuard::install();
        let _reset = CaptureStateReset::save_and_reset(false);

        const HWND_A: usize = 0x1101;
        const HWND_B: usize = 0x2202;

        enum Step {
            Capture(usize),
            Message(usize, u32),
            Release(usize),
            Quit,
        }

        std::thread::scope(|scope| {
            let (cmd_a_tx, cmd_a_rx) = sync_channel::<Step>(0);
            let (ack_a_tx, ack_a_rx) = sync_channel::<usize>(0);
            let (cmd_b_tx, cmd_b_rx) = sync_channel::<Step>(0);
            let (ack_b_tx, ack_b_rx) = sync_channel::<usize>(0);

            let handle_a = scope.spawn(move || {
                while let Ok(step) = cmd_a_rx.recv() {
                    match step {
                        Step::Capture(raw) => {
                            let h = raw as windows_sys::Win32::Foundation::HWND;
                            assert!(handle_window_message(h, wm::WM_LBUTTONDOWN, 1, 0));
                        }
                        Step::Message(raw, msg) => {
                            let h = raw as windows_sys::Win32::Foundation::HWND;
                            let _ = handle_window_message(h, msg, 0, 0);
                        }
                        Step::Release(raw) => {
                            let h = raw as windows_sys::Win32::Foundation::HWND;
                            assert!(!set_capture(h, false));
                        }
                        Step::Quit => break,
                    }
                    ack_a_tx.send(thread_hidden_by_hwnd()).unwrap();
                }
            });

            let handle_b = scope.spawn(move || {
                while let Ok(step) = cmd_b_rx.recv() {
                    match step {
                        Step::Capture(raw) => {
                            let h = raw as windows_sys::Win32::Foundation::HWND;
                            assert!(handle_window_message(h, wm::WM_LBUTTONDOWN, 1, 0));
                        }
                        Step::Message(raw, msg) => {
                            let h = raw as windows_sys::Win32::Foundation::HWND;
                            let _ = handle_window_message(h, msg, 0, 0);
                        }
                        Step::Release(raw) => {
                            let h = raw as windows_sys::Win32::Foundation::HWND;
                            assert!(!set_capture(h, false));
                        }
                        Step::Quit => break,
                    }
                    ack_b_tx.send(thread_hidden_by_hwnd()).unwrap();
                }
            });

            let tid_a = handle_a.thread().id();
            let tid_b = handle_b.thread().id();

            // 1. Thread A acquires capture for hwnd_a (hides cursor once on A).
            cmd_a_tx.send(Step::Capture(HWND_A)).unwrap();
            assert_eq!(ack_a_rx.recv().unwrap(), HWND_A);
            assert!(owns_capture(HWND_A));
            assert_eq!(MockOsGuard::thread_cursor_counts(tid_a), (1, 0));
            assert_eq!(MockOsGuard::thread_cursor_counts(tid_b), (0, 0));
            let _ = MockOsGuard::take_ops();

            // 2. Thread B transfers capture to hwnd_b: hides cursor once on B and posts WM_NULL to hwnd_a.
            cmd_b_tx.send(Step::Capture(HWND_B)).unwrap();
            assert_eq!(ack_b_rx.recv().unwrap(), HWND_B);
            assert!(owns_capture(HWND_B));
            assert!(!owns_capture(HWND_A));
            assert_eq!(
                MockOsGuard::take_ops(),
                vec![
                    MockOsOp::RegisterRaw(HWND_B),
                    MockOsOp::ClipCenter(HWND_B),
                    MockOsOp::HideCursor,
                    MockOsOp::PostCursorSync(HWND_A),
                ]
            );
            assert_eq!(MockOsGuard::thread_cursor_counts(tid_a), (1, 0));
            assert_eq!(MockOsGuard::thread_cursor_counts(tid_b), (1, 0));

            // 3. Thread A processes WM_NULL and reconciles ShowCursor back to balanced (1 == 1).
            cmd_a_tx.send(Step::Message(HWND_A, wm::WM_NULL)).unwrap();
            assert_eq!(ack_a_rx.recv().unwrap(), 0);
            assert_eq!(MockOsGuard::take_ops(), vec![MockOsOp::ShowCursor]);
            assert_eq!(MockOsGuard::thread_cursor_counts(tid_a), (1, 1));
            assert!(owns_capture(HWND_B));
            assert_eq!(MockOsGuard::thread_cursor_counts(tid_b), (1, 0));

            // 4. Thread B releases capture on focus loss and balances ShowCursor back to (1 == 1).
            cmd_b_tx.send(Step::Message(HWND_B, wm::WM_KILLFOCUS)).unwrap();
            assert_eq!(ack_b_rx.recv().unwrap(), 0);
            assert!(!mouse_captured());
            assert_eq!(
                MockOsGuard::take_ops(),
                vec![MockOsOp::Unclip, MockOsOp::ShowCursor]
            );
            assert_eq!(MockOsGuard::thread_cursor_counts(tid_b), (1, 1));

            // 5. Cross-thread release: Thread A captures hwnd_a, Thread B releases hwnd_a,
            //    emitting PostCursorSync(HWND_A) without corrupting B's ShowCursor count.
            cmd_a_tx.send(Step::Capture(HWND_A)).unwrap();
            assert_eq!(ack_a_rx.recv().unwrap(), HWND_A);
            assert_eq!(MockOsGuard::thread_cursor_counts(tid_a), (2, 1));
            let _ = MockOsGuard::take_ops();

            cmd_b_tx.send(Step::Release(HWND_A)).unwrap();
            assert_eq!(ack_b_rx.recv().unwrap(), 0);
            assert!(!mouse_captured());
            assert_eq!(
                MockOsGuard::take_ops(),
                vec![MockOsOp::Unclip, MockOsOp::PostCursorSync(HWND_A)]
            );
            assert_eq!(MockOsGuard::thread_cursor_counts(tid_b), (1, 1));

            cmd_a_tx.send(Step::Message(HWND_A, wm::WM_NULL)).unwrap();
            assert_eq!(ack_a_rx.recv().unwrap(), 0);
            assert_eq!(MockOsGuard::thread_cursor_counts(tid_a), (2, 2));

            cmd_a_tx.send(Step::Quit).unwrap();
            cmd_b_tx.send(Step::Quit).unwrap();
        });

        // 6. Same-thread transfer hwnd_a -> hwnd_b does NOT double-hide and does NOT unhide
        //    on stray messages for hwnd_a while hwnd_b holds capture.
        let tid_main = std::thread::current().id();
        let hwnd_a = HWND_A as windows_sys::Win32::Foundation::HWND;
        let hwnd_b = HWND_B as windows_sys::Win32::Foundation::HWND;
        let _ = MockOsGuard::take_ops();

        assert!(handle_window_message(hwnd_a, wm::WM_LBUTTONDOWN, 1, 0));
        assert_eq!(thread_hidden_by_hwnd(), HWND_A);
        assert_eq!(MockOsGuard::thread_cursor_counts(tid_main), (1, 0));
        let _ = MockOsGuard::take_ops();

        assert!(handle_window_message(hwnd_b, wm::WM_LBUTTONDOWN, 1, 0));
        assert!(owns_capture(HWND_B));
        assert!(!owns_capture(HWND_A));
        assert_eq!(thread_hidden_by_hwnd(), HWND_B);
        assert_eq!(MockOsGuard::thread_cursor_counts(tid_main), (1, 0));
        assert_eq!(
            MockOsGuard::take_ops(),
            vec![MockOsOp::RegisterRaw(HWND_B), MockOsOp::ClipCenter(HWND_B)]
        );

        // Stray messages on hwnd_a on the same thread must not unhide hwnd_b's cursor.
        assert!(!handle_window_message(hwnd_a, wm::WM_NULL, 0, 0));
        assert!(!handle_window_message(hwnd_a, wm::WM_MOUSEMOVE, 0, 0));
        assert!(!handle_window_message(hwnd_a, wm::WM_KILLFOCUS, 0, 0));
        assert!(owns_capture(HWND_B));
        assert_eq!(thread_hidden_by_hwnd(), HWND_B);
        assert_eq!(MockOsGuard::thread_cursor_counts(tid_main), (1, 0));
        assert!(MockOsGuard::take_ops().is_empty());

        assert!(!handle_window_message(hwnd_b, wm::WM_KILLFOCUS, 0, 0));
        assert!(!mouse_captured());
        assert_eq!(thread_hidden_by_hwnd(), 0);
        assert_eq!(MockOsGuard::thread_cursor_counts(tid_main), (1, 1));
    }

    #[cfg(windows)]
    #[test]
    fn raw_input_hwnd_serializes_concurrent_registrations_and_teardowns() {
        use std::sync::Barrier;

        let _guard = INPUT_TEST_LOCK
            .lock()
            .unwrap_or_else(std::sync::PoisonError::into_inner);
        let _mock = MockOsGuard::install();
        let _reset = CaptureStateReset::save_and_reset(false);

        let in_flight = Arc::new(AtomicUsize::new(0));
        let max_in_flight = Arc::new(AtomicUsize::new(0));
        let overlap_violations = Arc::new(AtomicUsize::new(0));
        let call_seq = Arc::new(AtomicUsize::new(0));
        let os_registered = Arc::new(AtomicUsize::new(0));

        {
            let in_flight = Arc::clone(&in_flight);
            let max_in_flight = Arc::clone(&max_in_flight);
            let overlap_violations = Arc::clone(&overlap_violations);
            let call_seq = Arc::clone(&call_seq);
            let os_registered = Arc::clone(&os_registered);
            MockOsGuard::set_register_hook(Some(Arc::new(move |hwnd| {
                let active = in_flight.fetch_add(1, Ordering::SeqCst) + 1;
                max_in_flight.fetch_max(active, Ordering::SeqCst);
                if active != 1 {
                    overlap_violations.fetch_add(1, Ordering::SeqCst);
                }
                std::thread::yield_now();
                let seq = call_seq.fetch_add(1, Ordering::SeqCst);
                let ok = (seq + hwnd) % 3 != 1;
                if ok {
                    os_registered.store(hwnd, Ordering::SeqCst);
                }
                in_flight.fetch_sub(1, Ordering::SeqCst);
                ok
            })));
        }

        // Null HWND never enters OS registration or mutates tracked state.
        assert!(!register_raw_mouse_for(0));
        assert!(!clear_raw_input_hwnd(0));
        assert_eq!(call_seq.load(Ordering::SeqCst), 0);

        const HWNDS: [usize; 4] = [0x4101, 0x4202, 0x4303, 0x4404];
        let barrier = Barrier::new(HWNDS.len());

        // Phase 1: concurrent register_raw_mouse_for + clear_raw_input_hwnd across 4 threads.
        std::thread::scope(|scope| {
            for (idx, &my_hwnd) in HWNDS.iter().enumerate() {
                let barrier = &barrier;
                scope.spawn(move || {
                    barrier.wait();
                    for step in 0..96usize {
                        let candidate = HWNDS[(idx + step) % HWNDS.len()];
                        if step % 3 == 2 {
                            let _ = clear_raw_input_hwnd(candidate);
                        } else {
                            let _ = register_raw_mouse_for(my_hwnd);
                        }
                    }
                });
            }
        });

        assert_eq!(overlap_violations.load(Ordering::SeqCst), 0);
        assert_eq!(max_in_flight.load(Ordering::SeqCst), 1);
        let tracked_after_mixed = raw_input_hwnd();
        assert!(
            tracked_after_mixed == 0
                || tracked_after_mixed == os_registered.load(Ordering::SeqCst)
        );

        // Phase 2: concurrent register_raw_mouse_for without clears must converge to the
        // exact last successful OS registration target.
        std::thread::scope(|scope| {
            for &my_hwnd in &HWNDS {
                let barrier = &barrier;
                scope.spawn(move || {
                    barrier.wait();
                    for _ in 0..64 {
                        let _ = register_raw_mouse_for(my_hwnd);
                    }
                });
            }
        });

        assert_eq!(overlap_violations.load(Ordering::SeqCst), 0);
        assert_eq!(max_in_flight.load(Ordering::SeqCst), 1);
        let final_os_target = os_registered.load(Ordering::SeqCst);
        assert_ne!(final_os_target, 0);
        assert_eq!(raw_input_hwnd(), final_os_target);

        // Phase 3: clearing a non-owning HWND preserves the tracked target; clearing the
        // active target resets it to 0.
        let non_owner = HWNDS
            .into_iter()
            .find(|&h| h != final_os_target)
            .unwrap();
        assert!(!clear_raw_input_hwnd(non_owner));
        assert_eq!(raw_input_hwnd(), final_os_target);
        assert!(clear_raw_input_hwnd(final_os_target));
        assert_eq!(raw_input_hwnd(), 0);
    }

    #[cfg(windows)]
    #[test]
    fn failed_raw_input_retarget_preserves_prior_capture_and_wm_input_ignores_non_owner() {
        use windows_sys::Win32::UI::WindowsAndMessaging as wm;

        let _guard = INPUT_TEST_LOCK
            .lock()
            .unwrap_or_else(std::sync::PoisonError::into_inner);
        let _mock = MockOsGuard::install();
        let _reset = CaptureStateReset::save_and_reset(false);

        const HWND_A: usize = 0x5101;
        const HWND_B: usize = 0x5202;
        let hwnd_a = HWND_A as windows_sys::Win32::Foundation::HWND;
        let hwnd_b = HWND_B as windows_sys::Win32::Foundation::HWND;

        // hwnd_a acquires capture cleanly.
        assert!(handle_window_message(hwnd_a, wm::WM_LBUTTONDOWN, 1, 0));
        assert!(mouse_captured());
        assert!(owns_capture(HWND_A));
        assert!(!owns_capture(HWND_B));
        assert_eq!(raw_input_hwnd(), HWND_A);
        assert_eq!(thread_hidden_by_hwnd(), HWND_A);
        let _ = MockOsGuard::take_ops();

        // Simulate RegisterRawInputDevices failing when attempting to transfer to hwnd_b.
        MockOsGuard::set_register_result(false);
        assert!(!set_capture(std::ptr::null_mut(), true));
        assert!(!set_capture(hwnd_b, true));
        // WM_LBUTTONDOWN on hwnd_b must NOT swallow the click or latch MB_LEFT on failure.
        assert!(!handle_window_message(hwnd_b, wm::WM_LBUTTONDOWN, 1, 0));

        assert!(mouse_captured());
        assert!(owns_capture(HWND_A));
        assert!(!owns_capture(HWND_B));
        assert_eq!(capture_hwnd(), HWND_A);
        assert_eq!(raw_input_hwnd(), HWND_A);
        assert_eq!(thread_hidden_by_hwnd(), HWND_A);
        assert_eq!(MOUSE_BUTTONS.load(Ordering::Relaxed) & MB_LEFT, 0);
        assert_eq!(
            MockOsGuard::take_ops(),
            vec![MockOsOp::RegisterRaw(HWND_B), MockOsOp::RegisterRaw(HWND_B)]
        );

        // WM_INPUT arriving on non-owner hwnd_b (or null HWND) is ignored while hwnd_a owns capture.
        MockOsGuard::set_raw_mouse_delta(Some((18, -11)));
        RAW_MOTION.store(0, Ordering::Relaxed);

        assert!(!handle_window_message(hwnd_b, wm::WM_INPUT, 0, 0xCAFE));
        assert!(!handle_window_message(
            std::ptr::null_mut(),
            wm::WM_INPUT,
            0,
            0xCAFE,
        ));
        assert_eq!(pending_motion(), (0, 0));

        // WM_INPUT arriving on owning hwnd_a accumulates relative motion normally.
        assert!(!handle_window_message(hwnd_a, wm::WM_INPUT, 0, 0xCAFE));
        assert_eq!(pending_motion(), (18, -11));

        // Also verify uncaptured click when RegisterRawInputDevices fails falls through unhandled.
        assert!(!set_capture(hwnd_a, false));
        let _ = MockOsGuard::take_ops();
        assert!(!handle_window_message(hwnd_b, wm::WM_LBUTTONDOWN, 1, 0));
        assert!(!mouse_captured());
        assert_eq!(capture_hwnd(), 0);
        assert_eq!(thread_hidden_by_hwnd(), 0);
        assert_eq!(MockOsGuard::take_ops(), vec![MockOsOp::RegisterRaw(HWND_B)]);
    }

    #[test]
    fn a_raw_packet_is_taken_together_not_split() {
        let _guard = INPUT_TEST_LOCK
            .lock()
            .unwrap_or_else(std::sync::PoisonError::into_inner);
        // #5954: with the two old statics, a poll after the X update and
        // before the Y update delivered (18, 0) then (0, -11). One packed
        // word: a poll before the packet lands sees nothing, after it
        // sees both axes, and concurrent packets accumulate.
        RAW_MOTION.store(0, Ordering::Relaxed);
        assert_eq!(take_raw_motion(), (0, 0));
        add_raw_motion(18, -11);
        assert_eq!(take_raw_motion(), (18, -11));
        assert_eq!(take_raw_motion(), (0, 0));
        add_raw_motion(1, 2);
        add_raw_motion(3, 4);
        assert_eq!(take_raw_motion(), (4, 6));
        // Concurrent producers, taken from while they run: every packet
        // lands exactly once. The assertion is on the drained total
        // after joining, never on timing.
        const PRODUCERS: i32 = 4;
        const PACKETS: i32 = 250;
        let producers: Vec<_> = (0..PRODUCERS)
            .map(|_| {
                std::thread::spawn(|| {
                    for _ in 0..PACKETS {
                        add_raw_motion(1, -1);
                    }
                })
            })
            .collect();
        let mut taken = (0i32, 0i32);
        while producers.iter().any(|p| !p.is_finished()) {
            let (x, y) = take_raw_motion();
            taken.0 += x;
            taken.1 += y;
        }
        for p in producers {
            p.join().unwrap();
        }
        let (x, y) = take_raw_motion();
        taken.0 += x;
        taken.1 += y;
        assert_eq!(taken, (PRODUCERS * PACKETS, -PRODUCERS * PACKETS));
        assert_eq!(take_raw_motion(), (0, 0));
    }

    #[cfg(windows)]
    #[test]
    fn disabled_mnk_releases_capture_only_for_owning_hwnd() {
        use windows_sys::Win32::UI::WindowsAndMessaging as wm;

        let _guard = INPUT_TEST_LOCK
            .lock()
            .unwrap_or_else(std::sync::PoisonError::into_inner);
        let _mock = MockOsGuard::install();
        let _reset = CaptureStateReset::save_and_reset(false);

        const HWND_A: usize = 0x6101;
        const HWND_B: usize = 0x6202;
        let hwnd_a = HWND_A as windows_sys::Win32::Foundation::HWND;
        let hwnd_b = HWND_B as windows_sys::Win32::Foundation::HWND;

        assert!(handle_window_message(hwnd_a, wm::WM_LBUTTONDOWN, 1, 0));
        assert!(owns_capture(HWND_A));
        assert_eq!(thread_hidden_by_hwnd(), HWND_A);
        let _ = MockOsGuard::take_ops();

        // Disable KB+M live: messages on non-owning hwnd_b must NOT drop hwnd_a's capture.
        MNK_LIVE_ENABLED.store(false, Ordering::Relaxed);
        assert!(!mnk_enabled());

        assert!(!handle_window_message(hwnd_b, wm::WM_MOUSEMOVE, 0, 0));
        assert!(!handle_window_message(hwnd_b, wm::WM_KILLFOCUS, 0, 0));
        assert!(!handle_window_message(hwnd_b, wm::WM_ACTIVATE, 0, 0));
        assert!(mouse_captured());
        assert!(owns_capture(HWND_A));
        assert_eq!(capture_hwnd(), HWND_A);
        assert_eq!(thread_hidden_by_hwnd(), HWND_A);
        assert!(MockOsGuard::take_ops().is_empty());

        // A message on owning hwnd_a releases capture cleanly.
        assert!(!handle_window_message(hwnd_a, wm::WM_MOUSEMOVE, 0, 0));
        assert!(!mouse_captured());
        assert!(!owns_capture(HWND_A));
        assert_eq!(capture_hwnd(), 0);
        assert_eq!(thread_hidden_by_hwnd(), 0);
        assert_eq!(
            MockOsGuard::take_ops(),
            vec![MockOsOp::Unclip, MockOsOp::ShowCursor]
        );
    }

    #[test]
    fn flight_claimed_mouse_trigger_and_ijkl_do_not_bleed_into_throttle_or_camera() {
        let map = parse_ini_text(
            "flight_throttle_up = W\n\
             flight_pitch_down = I\n\
             flight_pitch_up = K\n\
             flight_roll_left = A, J\n\
             flight_roll_right = D, L\n\
             flight_yaw_left = X\n\
             flight_fire = SPACE, MOUSE1\n",
        );
        let cfg = build_bindings(&map);

        // On foot: LMB still drives RT via the hard fallback, and shoot_key (X) drives RT.
        assert_eq!(trigger_for_seat(&[], MB_LEFT, cfg.right_trigger_vk, MB_LEFT, 0x01, false, &cfg.flight), 1.0);
        assert_eq!(trigger_for_seat(&[ks(b'X')], 0, cfg.right_trigger_vk, MB_LEFT, 0x01, false, &cfg.flight), 1.0);

        // Flying: LMB claimed by flight_fire and X claimed by flight_yaw_left do not bleed into RT,
        // while unclaimed RMB still drives LT.
        assert_eq!(trigger_for_seat(&[], MB_LEFT, cfg.right_trigger_vk, MB_LEFT, 0x01, true, &cfg.flight), 0.0);
        assert_eq!(trigger_for_seat(&[ks(b'X')], 0, cfg.right_trigger_vk, MB_LEFT, 0x01, true, &cfg.flight), 0.0);
        assert_eq!(trigger_for_seat(&[], MB_RIGHT, cfg.left_trigger_vk, MB_RIGHT, 0x02, true, &cfg.flight), 1.0);

        // I/J/K/L drive the right-stick fallback on foot, but not while claimed by flight keys.
        assert_eq!(keyboard_right_stick(&cfg, &[ks(b'I')], 0, false), (0.0, 1.0));
        assert_eq!(keyboard_right_stick(&cfg, &[ks(b'I')], 0, true), (0.0, 0.0));
        assert_eq!(keyboard_right_stick(&cfg, &[ks(b'J')], 0, true), (0.0, 0.0));
        assert_eq!(keyboard_right_stick(&cfg, &[ks(b'K')], 0, true), (0.0, 0.0));
        assert_eq!(keyboard_right_stick(&cfg, &[ks(b'L')], 0, true), (0.0, 0.0));
    }

    #[test]
    fn alt_system_chords_do_not_leak_into_buttons_or_stick_drag() {
        let mut map = preset_entries(Profile::Classic);
        map.insert("dpad_up".to_owned(), "F4".to_owned());
        map.insert("right_stick_mouse".to_owned(), "ALT".to_owned());
        map.insert("left_stick_drag".to_owned(), "ALT".to_owned());
        map.insert("right_stick_drag".to_owned(), "ALT".to_owned());
        let cfg = build_bindings(&map);

        for (chord_vk, standalone_button) in [(0x0D, A), (0x09, LEFT_SHOULDER), (0x73, UP)] {
            // Left/right Alt + Enter/Tab/F4 suppress both pad buttons and stick holds/drags.
            for alt_vk in [0xA4, 0xA5] {
                let chord = [ks(alt_vk), ks(chord_vk)];
                assert_eq!(eval_buttons(&cfg, &chord, 0, false, false, true), 0);
                assert_eq!(
                    mouse_stick_holds(&cfg, &chord, 0, true, true, false),
                    (false, false, false),
                );
            }
            // Standalone Enter / Tab / F4 still emit their bound pad button.
            assert_eq!(
                eval_buttons(&cfg, &[ks(chord_vk)], 0, false, false, true),
                standalone_button,
            );
        }

        // Standalone Left/Right Alt activates right-stick mouse and stick drags normally.
        for alt_vk in [0xA4, 0xA5] {
            assert_eq!(
                mouse_stick_holds(&cfg, &[ks(alt_vk)], 0, true, true, false),
                (true, true, true),
            );
        }

        // Non-Alt drag bindings (e.g. MOUSE4 / R) also yield while an Alt system chord is held.
        let mut non_alt_drag = preset_entries(Profile::Classic);
        non_alt_drag.insert("left_stick_drag".to_owned(), "MOUSE4".to_owned());
        non_alt_drag.insert("right_stick_drag".to_owned(), "R".to_owned());
        let cfg_non_alt = build_bindings(&non_alt_drag);
        assert_eq!(
            mouse_stick_holds(&cfg_non_alt, &[ks(b'R')], MB_X1, true, true, false),
            (false, true, true),
        );
        for chord_vk in [0x0D, 0x09, 0x73] {
            assert_eq!(
                mouse_stick_holds(&cfg_non_alt, &[ks(0xA4), ks(chord_vk), ks(b'R')], MB_X1, true, true, false),
                (false, false, false),
            );
        }
    }

    #[test]
    fn discard_motion_clears_drag_state_and_right_stick_mouse_flag() {
        let _guard = INPUT_TEST_LOCK.lock().unwrap_or_else(|e| e.into_inner());
        RIGHT_STICK_MOUSE_ACTIVE.store(true, Ordering::Relaxed);
        *DRAG.lock().unwrap_or_else(|e| e.into_inner()) = DragSticks {
            left: Some((0.5, -0.5)),
            right: Some((-0.8, 0.4)),
            right_newest: false,
        };
        discard_motion();
        assert!(!RIGHT_STICK_MOUSE_ACTIVE.load(Ordering::Relaxed));
        assert_eq!(*DRAG.lock().unwrap_or_else(|e| e.into_inner()), DragSticks::default());
    }

    #[test]
    fn wheel_scroll_steps_radial_panels_when_enabled_and_wheel_open() {
        // Default off: always D-pad Left / Right regardless of wheel_open.
        assert_eq!(wheel_scroll_buttons(1, false, false), LEFT);
        assert_eq!(wheel_scroll_buttons(-1, false, false), RIGHT);
        assert_eq!(wheel_scroll_buttons(1, true, false), LEFT);
        assert_eq!(wheel_scroll_buttons(-1, true, false), RIGHT);
        assert_eq!(wheel_scroll_buttons(0, true, true), 0);

        // Enabled: D-pad outside radial wheel, LB/RB while radial wheel is open.
        assert_eq!(wheel_scroll_buttons(1, false, true), LEFT);
        assert_eq!(wheel_scroll_buttons(-1, false, true), RIGHT);
        assert_eq!(wheel_scroll_buttons(1, true, true), LEFT_SHOULDER);
        assert_eq!(wheel_scroll_buttons(-1, true, true), RIGHT_SHOULDER);
    }

    #[test]
    fn vehicle_ui_open_yields_ctrl_shift_and_vehicle_buttons_while_keeping_gas() {
        let mut custom = HashMap::new();
        custom.insert("sprint".to_owned(), "SPACE".to_owned());
        custom.insert("reload".to_owned(), "CTRL".to_owned());
        custom.insert("crouch".to_owned(), "SHIFT".to_owned());
        custom.insert("enter_vehicle".to_owned(), "F, E".to_owned());
        custom.insert("interact".to_owned(), "none".to_owned());
        custom.insert("cover".to_owned(), "Q".to_owned());
        custom.insert("horn".to_owned(), "E".to_owned());
        custom.insert("radio_wheel".to_owned(), "Q".to_owned());
        custom.insert("headlights".to_owned(), "H".to_owned());
        let cfg = build_bindings(&custom);

        // Normal driving: Ctrl is stolen for bike lean (not B), E is horn (LS), Q is radio (LEFT).
        assert_eq!(eval_buttons(&cfg, &[ks(0x11)], 0, true, false, false), 0);
        assert_eq!(eval_buttons(&cfg, &[ks(b'E')], 0, true, false, false), LEFT_STICK);
        assert_eq!(eval_buttons(&cfg, &[ks(b'Q')], 0, true, false, false), LEFT);

        // Phone / menu open in a vehicle (`driving && !vehicle_ui` == false, `cinematic` == true):
        // Ctrl presses B (back), Shift presses LS, E/Q keep Y/RB, and LMB stays RT instead of RB.
        assert_eq!(eval_buttons(&cfg, &[ks(0x11)], 0, false, true, false), B);
        assert_eq!(eval_buttons(&cfg, &[ks(0x10)], 0, false, true, false), LEFT_STICK);
        assert_eq!(eval_buttons(&cfg, &[ks(b'E')], 0, false, true, false), Y);
        assert_eq!(eval_buttons(&cfg, &[ks(b'Q')], 0, false, true, false), RIGHT_SHOULDER);

        let mut buttons = 0;
        let mut lt = 0.0;
        let mut rt = 0.0;
        let mut left_y = 0.0;
        apply_driving_overrides(
            &cfg,
            &[ks(b'W'), ks(0x11)],
            MB_LEFT,
            false,
            true,
            &mut buttons,
            &mut lt,
            &mut rt,
            &mut left_y,
        );
        assert_eq!(rt, 1.0, "W still drives gas while phone is open");
        assert_eq!(buttons & RIGHT_SHOULDER, 0, "LMB does not fire drive-by RB while phone is open");
        assert_eq!(left_y, 0.0, "Ctrl does not hijack left_y for bike lean while phone is open");
    }

    #[test]
    fn analog_trigger_mode_toggles_ramps_wheels_and_resets_cleanly() {
        let mut st = AnalogTriggerState::default();
        // Inactive by default: wheel and arrows do nothing.
        assert_eq!(
            st.step(false, true, false, false, true, 240, false, 100_000, 1000),
            (false, 0.0, 0.0, false)
        );

        // Toggle ON (rising edge).
        assert_eq!(
            st.step(true, false, false, false, false, 0, false, 200_000, 1000),
            (true, 0.0, 0.0, true)
        );
        // Holding toggle key does not re-toggle.
        let (active, lt, rt, toggled) =
            st.step(true, false, false, false, false, 120, false, 210_000, 1000);
        assert!(active && !toggled);
        assert!((lt - 0.0).abs() < 1e-6);
        assert!((rt - 0.05).abs() < 1e-6);

        // Wheel up 4 more notches -> RT 25%; Shift+wheel up 6 notches -> LT 30%.
        let (_, _, rt, _) = st.step(false, false, false, false, false, 480, false, 220_000, 1000);
        assert!((rt - 0.25).abs() < 1e-6);
        let (_, lt, rt, _) = st.step(false, false, false, false, false, 720, true, 230_000, 1000);
        assert!((lt - 0.30).abs() < 1e-6);
        assert!((rt - 0.25).abs() < 1e-6);

        // Arrow continuous ramp: 100 ms at 1000 ms full scale = +0.10 on both RT (Up) and LT (Right).
        let (_, lt, rt, _) = st.step(false, true, false, false, true, 0, false, 330_000, 1000);
        assert!((lt - 0.40).abs() < 1e-6);
        assert!((rt - 0.35).abs() < 1e-6);

        // Release arrows: both triggers hold their exact fractional levels.
        let (_, lt, rt, _) = st.step(false, false, false, false, false, 0, false, 400_000, 1000);
        assert!((lt - 0.40).abs() < 1e-6);
        assert!((rt - 0.35).abs() < 1e-6);

        // Toggle OFF resets both triggers to 0.0 immediately.
        assert_eq!(
            st.step(true, false, false, false, false, 0, false, 410_000, 1000),
            (false, 0.0, 0.0, true)
        );
    }

    #[test]
    fn analog_toggle_claims_its_mouse_button_in_prompts_and_on_the_pad() {
        use larp_core::pad::PadControl;
        let cfg = build_bindings(&parse_ini_text("analog_trigger_toggle = Mouse5\n"));
        let prompts = bound_keys_of(&cfg);
        assert!(!keys_of(&prompts, PadControl::RightShoulder).contains(&0x06));
        assert_eq!(eval_buttons(&cfg, &[], MB_X2, false, false, false) & RIGHT_SHOULDER, 0);
    }

    #[test]
    fn analog_trigger_toggle_is_in_f10_controls_and_parses_live_rebinds() {
        let meta = CONTROLS
            .iter()
            .find(|m| m.key == "analog_trigger_toggle")
            .expect("analog_trigger_toggle row in F10 Controls");
        assert_eq!(meta.default_text, "F11");

        assert_eq!(build_bindings(&HashMap::new()).analog_toggle_vk, 0x7A);
        for (text, expected) in [
            ("F6", 0x75), ("Mouse5", 0x06), ("none", 0), ("off", 0), ("", 0x7A),
            ("Equals", 0xBB), ("0", b'0'), ("F6, Mouse5", 0x75),
        ] {
            let map = parse_ini_text(&format!("{} = {text}", meta.key));
            assert_eq!(build_bindings(&map).analog_toggle_vk, expected, "{text}");
            let shown = configured_keys(&map, meta.binding_names()).unwrap_or_else(|| vec![0x7A]);
            assert_eq!(shown, if expected == 0 { vec![] } else { vec![expected] }, "{text}");
        }
        let map = parse_ini_text("analogtriggertoggle = F6\nanalog_trigger_toggle = Equals");
        assert_eq!(infer_profile(&map), Profile::Custom);
        assert_eq!(build_bindings(&map).analog_toggle_vk, 0xBB);
    }

    #[test]
    fn soft_trigger_modifier_scales_active_triggers_and_parses_config() {
        let mut lt = 1.0_f32;
        let mut rt = 1.0_f32;
        apply_soft_trigger(false, 0.45, &mut lt, &mut rt);
        assert_eq!((lt, rt), (1.0, 1.0));
        assert!(is_armed_aiming(true, false, Some(false), lt));

        apply_soft_trigger(true, 0.45, &mut lt, &mut rt);
        assert!((lt - 0.45).abs() < 1e-6);
        assert!((rt - 0.45).abs() < 1e-6);
        // Scale <= 0.5 stays below the 0.5 ADS threshold (ordinary look sensitivity).
        assert!(!is_armed_aiming(true, false, Some(false), lt));

        // Scale > 0.5 keeps ADS sensitivity active.
        let (mut lt_hi, mut rt_hi) = (1.0_f32, 0.0_f32);
        apply_soft_trigger(true, 0.60, &mut lt_hi, &mut rt_hi);
        assert!(is_armed_aiming(true, false, Some(false), lt_hi));

        let mut zero_lt = 0.0_f32;
        let mut one_rt = 1.0_f32;
        apply_soft_trigger(true, 0.01, &mut zero_lt, &mut one_rt);
        assert_eq!(zero_lt, 0.0);
        assert!((one_rt - 0.05).abs() < 1e-6);

        // Exposed in F10 -> Controls catalog, unbound by default.
        assert!(
            CONTROLS.iter().any(|m| m.key == "soft_trigger" && m.default_text == "none"),
            "soft_trigger must have a ControlMeta row"
        );

        let map = parse_ini_text("soft_trigger = V, MOUSE5\nsoft_trigger_scale = 0.65\n");
        let cfg = build_bindings(&map);
        assert_eq!(cfg.soft_trigger_vks, vec![b'V', 0x06]);
        assert!((parse_soft_trigger_scale(&map) - 0.65).abs() < 1e-6);
        // Claiming MOUSE5 prevents MB_X2 from also firing RIGHT_SHOULDER (RB).
        assert_eq!(eval_buttons(&cfg, &[], MB_X2, false, false, false) & RIGHT_SHOULDER, 0);

        let off = build_bindings(&parse_ini_text("soft_trigger = none\n"));
        assert!(off.soft_trigger_vks.is_empty());
    }
}
