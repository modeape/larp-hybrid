//! Names of the title's input source parameters (build 1.0.2.1): the
//! values its input mapper reads a source by (`KEY_*` = the Windows virtual
//! key, `MOUSE_*`, `CURSOR_*`, `PAD_*`...), as its own parameter table names
//! them (`.rdata 0x65efe60`). A key table written with these names
//! (`KEY_W`, `MOUSE_LEFT`) is parsed with [`param_by_name`]; logs print
//! [`param_label`].

use std::collections::HashMap;
use std::sync::LazyLock;

/// `(parameter, name)` of the sources (`KEY_*` = the virtual key, `MOUSE_*`,
/// `CURSOR_*`, `PAD_*`...).
const PARAMS: [(u32, &str); 199] = [
    (0x8, "KEY_BACK"),
    (0x9, "KEY_TAB"),
    (0xd, "KEY_RETURN"),
    (0x13, "KEY_PAUSE"),
    (0x14, "KEY_CAPITAL"),
    (0x1b, "KEY_ESCAPE"),
    (0x20, "KEY_SPACE"),
    (0x21, "KEY_PAGEUP"),
    (0x21, "KEY_PRIOR"),
    (0x22, "KEY_PAGEDOWN"),
    (0x22, "KEY_NEXT"),
    (0x23, "KEY_END"),
    (0x24, "KEY_HOME"),
    (0x25, "KEY_LEFT"),
    (0x26, "KEY_UP"),
    (0x27, "KEY_RIGHT"),
    (0x28, "KEY_DOWN"),
    (0x2c, "KEY_SNAPSHOT"),
    (0x2c, "KEY_SYSRQ"),
    (0x2d, "KEY_INSERT"),
    (0x2e, "KEY_DELETE"),
    (0x30, "KEY_0"),
    (0x31, "KEY_1"),
    (0x32, "KEY_2"),
    (0x33, "KEY_3"),
    (0x34, "KEY_4"),
    (0x35, "KEY_5"),
    (0x36, "KEY_6"),
    (0x37, "KEY_7"),
    (0x38, "KEY_8"),
    (0x39, "KEY_9"),
    (0x41, "KEY_A"),
    (0x42, "KEY_B"),
    (0x43, "KEY_C"),
    (0x44, "KEY_D"),
    (0x45, "KEY_E"),
    (0x46, "KEY_F"),
    (0x47, "KEY_G"),
    (0x48, "KEY_H"),
    (0x49, "KEY_I"),
    (0x4a, "KEY_J"),
    (0x4b, "KEY_K"),
    (0x4c, "KEY_L"),
    (0x4d, "KEY_M"),
    (0x4e, "KEY_N"),
    (0x4f, "KEY_O"),
    (0x50, "KEY_P"),
    (0x51, "KEY_Q"),
    (0x52, "KEY_R"),
    (0x53, "KEY_S"),
    (0x54, "KEY_T"),
    (0x55, "KEY_U"),
    (0x56, "KEY_V"),
    (0x57, "KEY_W"),
    (0x58, "KEY_X"),
    (0x59, "KEY_Y"),
    (0x5a, "KEY_Z"),
    (0x5b, "KEY_LWIN"),
    (0x5c, "KEY_RWIN"),
    (0x5d, "KEY_APPS"),
    (0x60, "KEY_NUMPAD0"),
    (0x61, "KEY_NUMPAD1"),
    (0x62, "KEY_NUMPAD2"),
    (0x63, "KEY_NUMPAD3"),
    (0x64, "KEY_NUMPAD4"),
    (0x65, "KEY_NUMPAD5"),
    (0x66, "KEY_NUMPAD6"),
    (0x67, "KEY_NUMPAD7"),
    (0x68, "KEY_NUMPAD8"),
    (0x69, "KEY_NUMPAD9"),
    (0x6a, "KEY_MULTIPLY"),
    (0x6b, "KEY_ADD"),
    (0x6d, "KEY_SUBTRACT"),
    (0x6e, "KEY_DECIMAL"),
    (0x6f, "KEY_DIVIDE"),
    (0x70, "KEY_F1"),
    (0x71, "KEY_F2"),
    (0x72, "KEY_F3"),
    (0x73, "KEY_F4"),
    (0x74, "KEY_F5"),
    (0x75, "KEY_F6"),
    (0x76, "KEY_F7"),
    (0x77, "KEY_F8"),
    (0x78, "KEY_F9"),
    (0x79, "KEY_F10"),
    (0x7a, "KEY_F11"),
    (0x7b, "KEY_F12"),
    (0x7c, "KEY_F13"),
    (0x7d, "KEY_F14"),
    (0x7e, "KEY_F15"),
    (0x7f, "KEY_F16"),
    (0x80, "KEY_F17"),
    (0x81, "KEY_F18"),
    (0x82, "KEY_F19"),
    (0x83, "KEY_F20"),
    (0x84, "KEY_F21"),
    (0x85, "KEY_F22"),
    (0x86, "KEY_F23"),
    (0x87, "KEY_F24"),
    (0x90, "KEY_NUMLOCK"),
    (0x91, "KEY_SCROLL"),
    (0x92, "KEY_NUMPADEQUALS"),
    (0xa0, "KEY_LSHIFT"),
    (0xa1, "KEY_RSHIFT"),
    (0xa2, "KEY_LCONTROL"),
    (0xa3, "KEY_RCONTROL"),
    (0xa4, "KEY_LMENU"),
    (0xa5, "KEY_RMENU"),
    (0xba, "KEY_SEMICOLON"),
    (0xba, "KEY_OEM_1"),
    (0xbb, "KEY_PLUS"),
    (0xbb, "KEY_EQUALS"),
    (0xbc, "KEY_COMMA"),
    (0xbd, "KEY_MINUS"),
    (0xbe, "KEY_PERIOD"),
    (0xbf, "KEY_SLASH"),
    (0xbf, "KEY_OEM_2"),
    (0xc0, "KEY_GRAVE"),
    (0xc0, "KEY_OEM_3"),
    (0xdb, "KEY_LBRACKET"),
    (0xdb, "KEY_OEM_4"),
    (0xdc, "KEY_BACKSLASH"),
    (0xdc, "KEY_OEM_5"),
    (0xdd, "KEY_RBRACKET"),
    (0xdd, "KEY_OEM_6"),
    (0xde, "KEY_APOSTROPHE"),
    (0xde, "KEY_OEM_7"),
    (0xe2, "KEY_OEM_102"),
    (0xf0, "KEY_RAGE_EXTRA1"),
    (0xf1, "KEY_RAGE_EXTRA2"),
    (0xf2, "KEY_RAGE_EXTRA3"),
    (0xf4, "KEY_RAGE_EXTRA4"),
    (0xfd, "KEY_NUMPADENTER"),
    (0xfe, "KEY_CHATPAD_GREEN_SHIFT"),
    (0xff, "KEY_CHATPAD_ORANGE_SHIFT"),
    (0x1000, "MOUSE_LEFT"),
    (0x1001, "MOUSE_RIGHT"),
    (0x1002, "MOUSE_MIDDLE"),
    (0x1003, "MOUSE_EXTRABTN1"),
    (0x1004, "MOUSE_EXTRABTN2"),
    (0x1005, "MOUSE_EXTRABTN3"),
    (0x1006, "MOUSE_EXTRABTN4"),
    (0x1007, "MOUSE_EXTRABTN5"),
    (0x1008, "MOUSE_WHEEL_UP"),
    (0x1009, "MOUSE_WHEEL_DOWN"),
    (0x100a, "MOUSE_X"),
    (0x100b, "MOUSE_Y"),
    (0x2000, "CURSOR_X"),
    (0x2001, "CURSOR_Y"),
    (0x2002, "CURSOR_ACCEPT"),
    (0x2003, "CURSOR_VALID"),
    (0x3000, "PAD_LUP"),
    (0x3001, "PAD_LRIGHT"),
    (0x3002, "PAD_LDOWN"),
    (0x3003, "PAD_LLEFT"),
    (0x3004, "PAD_RUP"),
    (0x3005, "PAD_RRIGHT"),
    (0x3006, "PAD_RDOWN"),
    (0x3007, "PAD_RLEFT"),
    (0x3008, "PAD_L1"),
    (0x3009, "PAD_L2"),
    (0x300a, "PAD_L3"),
    (0x300b, "PAD_R1"),
    (0x300c, "PAD_R2"),
    (0x300d, "PAD_R3"),
    (0x300e, "PAD_SELECT"),
    (0x300f, "PAD_START"),
    (0x3010, "PAD_LX"),
    (0x3011, "PAD_LY"),
    (0x3012, "PAD_RX"),
    (0x3013, "PAD_RY"),
    (0x4000, "MOTION_ACCEL_VX"),
    (0x4001, "MOTION_ACCEL_VY"),
    (0x4002, "MOTION_ACCEL_VZ"),
    (0x4006, "MOTION_GYRO_VX"),
    (0x4007, "MOTION_GYRO_VY"),
    (0x4008, "MOTION_GYRO_VZ"),
    (0x6000, "TOUCH_P1_X"),
    (0x6001, "TOUCH_P1_Y"),
    (0x6002, "TOUCH_P2_X"),
    (0x6003, "TOUCH_P2_Y"),
    (0x6004, "TOUCH_P3_X"),
    (0x6005, "TOUCH_P3_Y"),
    (0x6006, "TOUCH_P4_X"),
    (0x6007, "TOUCH_P4_Y"),
    (0x6008, "TOUCH_P5_X"),
    (0x6009, "TOUCH_P5_Y"),
    (0x600a, "TOUCH_P6_X"),
    (0x600b, "TOUCH_P6_Y"),
    (0x600c, "TOUCH_P7_X"),
    (0x600d, "TOUCH_P7_Y"),
    (0x600e, "TOUCH_P8_X"),
    (0x600f, "TOUCH_P8_Y"),
    (0x6010, "TOUCH_P9_X"),
    (0x6011, "TOUCH_P9_Y"),
    (0x6012, "TOUCH_P10_X"),
    (0x6013, "TOUCH_P10_Y"),
    (0xe000, "SYSTEM_UNKOWN"),
    (0xf000, "INVALID_SOURCE"),
];

/// Each parameter's first name in the title's table (an alias later in the
/// table does not replace it).
static PARAM_NAMES: LazyLock<HashMap<u32, &'static str>> = LazyLock::new(|| {
    let mut names = HashMap::with_capacity(PARAMS.len());
    for &(param, name) in &PARAMS {
        names.entry(param).or_insert(name);
    }
    names
});

/// The source parameter's name (`KEY_W`, `MOUSE_LEFT`, `PAD_RDOWN`...): the
/// first the title's table gives it, as [`first_name`].
pub fn param_name(param: u32) -> Option<&'static str> {
    PARAM_NAMES.get(&param).copied()
}

/// The parameter's name, else its value in hex.
pub fn param_label(param: u32) -> String {
    param_name(param).map_or_else(|| format!("{param:#x}"), str::to_owned)
}

/// The parameter named `name` (`KEY_W`, `MOUSE_LEFT`, `PAD_LY`...; any of a
/// parameter's names: `KEY_PAGEUP` and `KEY_PRIOR` are both 0x21).
pub fn param_by_name(name: &str) -> Option<u32> {
    PARAMS
        .iter()
        .find(|&&(_, n)| n.eq_ignore_ascii_case(name))
        .map(|&(param, _)| param)
}

/// The first name the title's table gives a parameter (`KEY_PAGEUP`, not
/// `KEY_PRIOR`): the one the key mappings file uses.
pub fn first_name(param: u32) -> Option<&'static str> {
    param_name(param)
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn names_parse_to_the_virtual_keys_and_sources() {
        assert_eq!(param_by_name("KEY_W"), Some(0x57));
        assert_eq!(param_by_name("key_escape"), Some(0x1b));
        assert_eq!(param_by_name("MOUSE_LEFT"), Some(0x1000));
        assert_eq!(param_by_name("MOUSE_X"), Some(0x100a));
        assert_eq!(param_by_name("CURSOR_X"), Some(0x2000));
        assert_eq!(param_by_name("PAD_RDOWN"), Some(0x3006));
        assert_eq!(param_by_name("PAD_LY"), Some(0x3011));
        assert_eq!(param_by_name("KEY_NOT_A_KEY"), None);
    }

    /// A parameter may have two names; the key mappings file writes the first.
    #[test]
    fn a_parameter_with_two_names_writes_the_first() {
        assert_eq!(param_by_name("KEY_PAGEUP"), Some(0x21));
        assert_eq!(param_by_name("KEY_PRIOR"), Some(0x21));
        assert_eq!(first_name(0x21), Some("KEY_PAGEUP"));
        assert_eq!(param_name(0x21), Some("KEY_PAGEUP"), "logs use the same spelling");
        assert_eq!(Some(param_label(0x22).as_str()), first_name(0x22));
    }

    #[test]
    fn a_parameter_without_a_name_is_shown_in_hex() {
        assert_eq!(param_label(0x57), "KEY_W");
        assert_eq!(param_label(0x0e), "0xe");
        assert_eq!(first_name(0x0e), None);
    }

    /// Every name parses back to its parameter.
    #[test]
    fn the_table_round_trips() {
        for &(param, name) in &PARAMS {
            assert_eq!(param_by_name(name), Some(param), "{name}");
            assert_eq!(param_by_name(first_name(param).unwrap()), Some(param), "{name}");
            let first = PARAMS.iter().find(|&&(p, _)| p == param).map(|&(_, n)| n);
            assert_eq!(param_name(param), first, "{name}: the label is the table's first spelling");
        }
    }
}
