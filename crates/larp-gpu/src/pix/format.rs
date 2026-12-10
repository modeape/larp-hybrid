use std::fmt::Write as _;

use super::wire::{
    MAX_OUTPUT_CHARS, STRING_ALIGNMENT_MASK, STRING_ALIGNMENT_SHIFT, STRING_CHUNK_SIZE_MASK,
    STRING_CHUNK_SIZE_SHIFT, STRING_IS_ANSI_BIT, STRING_IS_SHORTCUT_BIT, read_blob_string,
    read_le_u64,
};

const MAX_SPECIFIERS: usize = 64;
const MAX_WIDTH_PREC: usize = 256;
const MAX_POSITIONAL_ARGS: usize = 64;

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
enum LengthMod {
    None,
    Hh,
    H,
    L,
    Ll,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
enum ArgCountVal {
    Inline(usize),
    Arg(Option<usize>), // None = sequential, Some(pos) = 1-based positional
}

#[derive(Clone, Debug)]
struct FmtSpec {
    pos: Option<usize>, // 1-based positional index if `%N$`
    left_align: bool,
    plus: bool,
    space: bool,
    alt: bool,
    zero_pad: bool,
    width: Option<ArgCountVal>,
    precision: Option<ArgCountVal>,
    length: LengthMod,
    spec: char,
}

enum FmtItem<'a> {
    Literal(&'a str),
    Percent,
    Spec(FmtSpec),
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
enum ArgKind {
    Scalar,
    Str,
}

#[derive(Clone, Debug)]
enum ArgVal {
    Scalar(u64),
    Str(Option<String>), // None => (null)
}

/// Output accumulator maintaining a running character count so enforcing
/// [`MAX_OUTPUT_CHARS`] stays linear across multi-specifier format strings.
struct BoundedOut {
    buf: String,
    chars: usize,
}

impl BoundedOut {
    fn new() -> Self {
        Self {
            buf: String::new(),
            chars: 0,
        }
    }

    fn is_full(&self) -> bool {
        self.chars >= MAX_OUTPUT_CHARS
    }

    fn into_string(self) -> String {
        self.buf
    }

    fn push_bounded(&mut self, text: &str) {
        for ch in text.chars() {
            if self.chars >= MAX_OUTPUT_CHARS {
                break;
            }
            if ch != '\0' {
                self.buf.push(ch);
                self.chars += 1;
            }
        }
    }

    fn push_repeat(&mut self, ch: char, count: usize) {
        let remaining = MAX_OUTPUT_CHARS.saturating_sub(self.chars);
        let n = count.min(remaining);
        for _ in 0..n {
            self.buf.push(ch);
        }
        self.chars += n;
    }

    fn push_padded(
        &mut self,
        prefix: &str,
        body: &str,
        width: usize,
        left_align: bool,
        zero_pad: bool,
    ) {
        let total_chars = prefix.chars().count() + body.chars().count();
        let pad = width.saturating_sub(total_chars).min(MAX_WIDTH_PREC);
        if left_align {
            self.push_bounded(prefix);
            self.push_bounded(body);
            self.push_repeat(' ', pad);
        } else if zero_pad {
            self.push_bounded(prefix);
            self.push_repeat('0', pad);
            self.push_bounded(body);
        } else {
            self.push_repeat(' ', pad);
            self.push_bounded(prefix);
            self.push_bounded(body);
        }
    }
}

fn parse_uint(bytes: &[u8], i: &mut usize) -> Option<usize> {
    let start = *i;
    let mut val: usize = 0;
    while *i < bytes.len() && bytes[*i].is_ascii_digit() {
        val = val
            .saturating_mul(10)
            .saturating_add(usize::from(bytes[*i] - b'0'));
        *i += 1;
    }
    (*i > start).then_some(val)
}

fn parse_format_items(fmt: &str) -> (Vec<FmtItem<'_>>, bool) {
    let bytes = fmt.as_bytes();
    let mut items = Vec::new();
    let mut any_positional = false;
    let mut i = 0usize;
    let mut lit_start = 0usize;
    let mut spec_count = 0usize;

    while i < bytes.len() {
        if bytes[i] != b'%' {
            i += 1;
            continue;
        }
        if i > lit_start {
            items.push(FmtItem::Literal(&fmt[lit_start..i]));
        }
        let pct_at = i;
        i += 1;
        if i >= bytes.len() {
            items.push(FmtItem::Percent);
            lit_start = i;
            break;
        }
        if bytes[i] == b'%' {
            items.push(FmtItem::Percent);
            i += 1;
            lit_start = i;
            continue;
        }
        if spec_count >= MAX_SPECIFIERS {
            items.push(FmtItem::Literal(&fmt[pct_at..]));
            lit_start = bytes.len();
            break;
        }

        // Optional `<pos>$`.
        let mut pos = None;
        let saved = i;
        if let Some(n) = parse_uint(bytes, &mut i)
            && i < bytes.len()
            && bytes[i] == b'$'
        {
            if n > 0 {
                pos = Some(n);
                any_positional = true;
            }
            i += 1;
        } else {
            i = saved;
        }

        // Flags: `-`, `+`, ` `, `#`, `0`.
        let (mut left_align, mut plus, mut space, mut alt, mut zero_pad) =
            (false, false, false, false, false);
        while i < bytes.len() {
            match bytes[i] {
                b'-' => left_align = true,
                b'+' => plus = true,
                b' ' => space = true,
                b'#' => alt = true,
                b'0' => zero_pad = true,
                _ => break,
            }
            i += 1;
        }

        // Width: `*`, `*<pos>$`, or digits.
        let width = if i < bytes.len() && bytes[i] == b'*' {
            i += 1;
            let saved_w = i;
            if let Some(n) = parse_uint(bytes, &mut i)
                && i < bytes.len()
                && bytes[i] == b'$'
            {
                i += 1;
                any_positional = true;
                Some(ArgCountVal::Arg(Some(n)))
            } else {
                i = saved_w;
                Some(ArgCountVal::Arg(None))
            }
        } else {
            parse_uint(bytes, &mut i).map(|w| ArgCountVal::Inline(w.min(MAX_WIDTH_PREC)))
        };

        // Precision: `.` followed by `*`, `*<pos>$`, or optional digits.
        let precision = if i < bytes.len() && bytes[i] == b'.' {
            i += 1;
            if i < bytes.len() && bytes[i] == b'*' {
                i += 1;
                let saved_p = i;
                if let Some(n) = parse_uint(bytes, &mut i)
                    && i < bytes.len()
                    && bytes[i] == b'$'
                {
                    i += 1;
                    any_positional = true;
                    Some(ArgCountVal::Arg(Some(n)))
                } else {
                    i = saved_p;
                    Some(ArgCountVal::Arg(None))
                }
            } else {
                let p = parse_uint(bytes, &mut i).unwrap_or(0);
                Some(ArgCountVal::Inline(p.min(MAX_WIDTH_PREC)))
            }
        } else {
            None
        };

        // Length modifier.
        let length = if bytes.get(i..i + 2) == Some(b"hh") {
            i += 2;
            LengthMod::Hh
        } else if bytes.get(i..i + 2) == Some(b"ll") {
            i += 2;
            LengthMod::Ll
        } else if bytes.get(i..i + 3) == Some(b"I64") {
            i += 3;
            LengthMod::Ll
        } else if bytes.get(i..i + 3) == Some(b"I32") {
            i += 3;
            LengthMod::None
        } else if i < bytes.len() {
            match bytes[i] {
                b'h' => {
                    i += 1;
                    LengthMod::H
                }
                b'l' | b'w' => {
                    i += 1;
                    LengthMod::L
                }
                b'I' | b'z' | b't' | b'j' | b'q' => {
                    i += 1;
                    LengthMod::Ll
                }
                b'L' => {
                    i += 1;
                    LengthMod::None
                }
                _ => LengthMod::None,
            }
        } else {
            LengthMod::None
        };

        // Conversion specifier.
        let Some(&spec_byte) = bytes.get(i) else {
            items.push(FmtItem::Literal(&fmt[pct_at..]));
            lit_start = bytes.len();
            break;
        };
        let spec = spec_byte as char;
        if matches!(
            spec,
            's' | 'S'
                | 'd'
                | 'i'
                | 'u'
                | 'o'
                | 'x'
                | 'X'
                | 'p'
                | 'f'
                | 'F'
                | 'e'
                | 'E'
                | 'g'
                | 'G'
                | 'c'
                | 'C'
                | 'n'
        ) {
            i += 1;
            spec_count += 1;
            items.push(FmtItem::Spec(FmtSpec {
                pos,
                left_align,
                plus,
                space,
                alt,
                zero_pad,
                width,
                precision,
                length,
                spec,
            }));
            lit_start = i;
        } else {
            // Unknown specifier: emit literally without consuming arguments.
            let end = fmt[i..]
                .chars()
                .next()
                .map_or(bytes.len(), |ch| i + ch.len_utf8());
            items.push(FmtItem::Literal(&fmt[pct_at..end]));
            i = end;
            lit_start = i;
        }
    }

    if lit_start < bytes.len() {
        items.push(FmtItem::Literal(&fmt[lit_start..]));
    }
    (items, any_positional)
}

fn read_arg(
    kind: ArgKind,
    data: &[u8],
    cursor: &mut usize,
    qword_limit: usize,
    max_bytes: usize,
) -> Option<ArgVal> {
    if *cursor >= qword_limit {
        return None;
    }
    let word = read_le_u64(data, *cursor)?;
    *cursor += 1;
    match kind {
        ArgKind::Scalar => Some(ArgVal::Scalar(word)),
        ArgKind::Str => {
            if word == 0 {
                return Some(ArgVal::Str(None));
            }
            let alignment = ((word >> STRING_ALIGNMENT_SHIFT) & STRING_ALIGNMENT_MASK) as usize;
            let chunk_size = ((word >> STRING_CHUNK_SIZE_SHIFT) & STRING_CHUNK_SIZE_MASK) as usize;
            let is_ansi = (word & STRING_IS_ANSI_BIT) != 0;
            let is_shortcut = (word & STRING_IS_SHORTCUT_BIT) != 0;
            if is_shortcut {
                return Some(ArgVal::Str(Some("<shortcut>".to_owned())));
            }
            if chunk_size == 0 {
                // Not a valid PIXEncodeStringInfo header (corrupt or scalar passed to %s).
                return Some(ArgVal::Str(Some(format!("<0x{word:x}>"))));
            }
            let s = read_blob_string(
                data,
                cursor,
                qword_limit,
                max_bytes,
                is_ansi,
                alignment,
                chunk_size,
            );
            Some(ArgVal::Str(Some(s)))
        }
    }
}

pub(super) fn format_pix_string(
    fmt: &str,
    data: &[u8],
    mut cursor: usize,
    qword_limit: usize,
    max_bytes: usize,
) -> String {
    let (items, any_positional) = parse_format_items(fmt);
    let mut out = BoundedOut::new();

    if !any_positional {
        for item in &items {
            if out.is_full() {
                break;
            }
            match item {
                FmtItem::Literal(s) => out.push_bounded(s),
                FmtItem::Percent => out.push_bounded("%"),
                FmtItem::Spec(spec) => {
                    let width = resolve_seq_count(spec.width, &mut || {
                        read_arg(ArgKind::Scalar, data, &mut cursor, qword_limit, max_bytes)
                            .and_then(|v| match v {
                                ArgVal::Scalar(x) => Some(x),
                                ArgVal::Str(_) => None,
                            })
                    });
                    let precision = resolve_seq_count(spec.precision, &mut || {
                        read_arg(ArgKind::Scalar, data, &mut cursor, qword_limit, max_bytes)
                            .and_then(|v| match v {
                                ArgVal::Scalar(x) => Some(x),
                                ArgVal::Str(_) => None,
                            })
                    });
                    let arg_kind = if matches!(spec.spec, 's' | 'S') {
                        ArgKind::Str
                    } else {
                        ArgKind::Scalar
                    };
                    let val = read_arg(arg_kind, data, &mut cursor, qword_limit, max_bytes);
                    render_spec(&mut out, spec, width, precision, val.as_ref());
                }
            }
        }
        return out.into_string();
    }

    // Positional mode (`%N$`): assign kinds for 1-based slots 1..=max_slot,
    // decode the serialized arguments in wire order, then render.
    let mut slot_kinds: Vec<ArgKind> = Vec::new();
    let mut next_seq = 1usize;
    let mut record_slot = |idx: Option<usize>, kind: ArgKind| -> usize {
        let slot = match idx {
            Some(n) => n,
            None => {
                let n = next_seq;
                next_seq += 1;
                n
            }
        };
        if slot > 0 && slot <= MAX_POSITIONAL_ARGS {
            if slot > slot_kinds.len() {
                slot_kinds.resize(slot, ArgKind::Scalar);
            }
            slot_kinds[slot - 1] = kind;
        }
        slot
    };

    let mut resolved_indices: Vec<(Option<usize>, Option<usize>, usize)> = Vec::new();
    for item in &items {
        if let FmtItem::Spec(spec) = item {
            let w_slot = match spec.width {
                Some(ArgCountVal::Arg(pos)) => Some(record_slot(pos, ArgKind::Scalar)),
                _ => None,
            };
            let p_slot = match spec.precision {
                Some(ArgCountVal::Arg(pos)) => Some(record_slot(pos, ArgKind::Scalar)),
                _ => None,
            };
            let arg_kind = if matches!(spec.spec, 's' | 'S') {
                ArgKind::Str
            } else {
                ArgKind::Scalar
            };
            let v_slot = record_slot(spec.pos, arg_kind);
            resolved_indices.push((w_slot, p_slot, v_slot));
        }
    }

    let mut args = Vec::with_capacity(slot_kinds.len());
    for kind in slot_kinds {
        match read_arg(kind, data, &mut cursor, qword_limit, max_bytes) {
            Some(val) => args.push(Some(val)),
            None => args.push(None),
        }
    }

    let get_scalar = |slot: Option<usize>| -> Option<u64> {
        let s = slot?;
        if s == 0 || s > args.len() {
            return None;
        }
        match args[s - 1].as_ref()? {
            ArgVal::Scalar(v) => Some(*v),
            ArgVal::Str(_) => None,
        }
    };

    let mut spec_idx = 0usize;
    for item in &items {
        if out.is_full() {
            break;
        }
        match item {
            FmtItem::Literal(s) => out.push_bounded(s),
            FmtItem::Percent => out.push_bounded("%"),
            FmtItem::Spec(spec) => {
                let (w_slot, p_slot, v_slot) = resolved_indices[spec_idx];
                spec_idx += 1;
                let width = match spec.width {
                    Some(ArgCountVal::Inline(w)) => Some((w, false)),
                    Some(ArgCountVal::Arg(_)) => get_scalar(w_slot).map(dynamic_width),
                    None => None,
                };
                let precision = match spec.precision {
                    Some(ArgCountVal::Inline(p)) => Some((p, false)),
                    Some(ArgCountVal::Arg(_)) => get_scalar(p_slot)
                        .and_then(dynamic_precision)
                        .map(|p| (p, false)),
                    None => None,
                };
                let val = if v_slot > 0 && v_slot <= args.len() {
                    args[v_slot - 1].as_ref()
                } else {
                    None
                };
                render_spec(&mut out, spec, width, precision, val);
            }
        }
    }
    out.into_string()
}

fn dynamic_width(raw: u64) -> (usize, bool) {
    let signed = raw as i32;
    if signed < 0 {
        (
            signed.unsigned_abs().min(MAX_WIDTH_PREC as u32) as usize,
            true,
        )
    } else {
        ((signed as usize).min(MAX_WIDTH_PREC), false)
    }
}

fn dynamic_precision(raw: u64) -> Option<usize> {
    let signed = raw as i32;
    (signed >= 0).then(|| (signed as usize).min(MAX_WIDTH_PREC))
}

fn resolve_seq_count(
    val: Option<ArgCountVal>,
    next: &mut impl FnMut() -> Option<u64>,
) -> Option<(usize, bool)> {
    match val? {
        ArgCountVal::Inline(n) => Some((n, false)),
        ArgCountVal::Arg(_) => next().map(dynamic_width),
    }
}

fn render_spec(
    out: &mut BoundedOut,
    spec: &FmtSpec,
    width_opt: Option<(usize, bool)>,
    prec_raw: Option<(usize, bool)>,
    val: Option<&ArgVal>,
) {
    if spec.spec == 'n' {
        return;
    }
    let Some(val) = val else {
        out.push_bounded("<missing>");
        return;
    };
    let (width, dyn_left) = width_opt.unwrap_or((0, false));
    let left_align = spec.left_align || dyn_left;
    let precision = prec_raw.and_then(|(p, neg)| (!neg).then_some(p));

    match spec.spec {
        's' | 'S' => {
            let text = match val {
                ArgVal::Str(Some(s)) => s.as_str(),
                ArgVal::Str(None) => "(null)",
                ArgVal::Scalar(v) => {
                    let formatted = format!("<0x{v:x}>");
                    out.push_padded("", &formatted, width, left_align, false);
                    return;
                }
            };
            let truncated: String = match precision {
                Some(p) => text.chars().take(p).collect(),
                None => text.to_owned(),
            };
            out.push_padded("", &truncated, width, left_align, false);
        }
        'c' | 'C' => {
            let ArgVal::Scalar(word) = *val else {
                return;
            };
            let code = if spec.length == LengthMod::Hh {
                u32::from(word as u8)
            } else {
                u32::from(word as u16)
            };
            let mut ch_buf = String::new();
            if code != 0
                && let Some(ch) = char::from_u32(code)
            {
                ch_buf.push(ch);
            }
            out.push_padded("", &ch_buf, width, left_align, false);
        }
        'd' | 'i' => {
            let ArgVal::Scalar(word) = *val else {
                return;
            };
            let signed = match spec.length {
                LengthMod::Ll => word as i64,
                LengthMod::H => i64::from(word as i16),
                LengthMod::Hh => i64::from(word as i8),
                LengthMod::None | LengthMod::L => i64::from(word as i32),
            };
            let sign = if signed < 0 {
                "-"
            } else if spec.plus {
                "+"
            } else if spec.space {
                " "
            } else {
                ""
            };
            let mag = signed.unsigned_abs();
            let digits = format_uint_digits(mag, 10, false, precision);
            out.push_padded(
                sign,
                &digits,
                width,
                left_align,
                spec.zero_pad && precision.is_none(),
            );
        }
        'u' | 'o' | 'x' | 'X' => {
            let ArgVal::Scalar(word) = *val else {
                return;
            };
            let unsigned = match spec.length {
                LengthMod::Ll => word,
                LengthMod::H => u64::from(word as u16),
                LengthMod::Hh => u64::from(word as u8),
                LengthMod::None | LengthMod::L => u64::from(word as u32),
            };
            let (radix, upper) = match spec.spec {
                'o' => (8, false),
                'x' => (16, false),
                'X' => (16, true),
                _ => (10, false),
            };
            let mut digits = format_uint_digits(unsigned, radix, upper, precision);
            let prefix = if spec.alt && unsigned != 0 {
                match spec.spec {
                    'x' => "0x",
                    'X' => "0X",
                    'o' if !digits.starts_with('0') => {
                        digits.insert(0, '0');
                        ""
                    }
                    _ => "",
                }
            } else if spec.alt && spec.spec == 'o' && precision == Some(0) && unsigned == 0 {
                "0"
            } else {
                ""
            };
            out.push_padded(
                prefix,
                &digits,
                width,
                left_align,
                spec.zero_pad && precision.is_none(),
            );
        }
        'p' => {
            let ArgVal::Scalar(word) = *val else {
                return;
            };
            let body = format!("{word:016x}");
            out.push_padded("0x", &body, width, left_align, spec.zero_pad);
        }
        'f' | 'F' | 'e' | 'E' | 'g' | 'G' => {
            let ArgVal::Scalar(word) = *val else {
                return;
            };
            let f = f64::from_bits(word);
            let upper = matches!(spec.spec, 'F' | 'E' | 'G');
            let (prefix, body) = format_float(
                f, spec.spec, precision, spec.plus, spec.space, spec.alt, upper,
            );
            out.push_padded(
                prefix,
                &body,
                width,
                left_align,
                spec.zero_pad && f.is_finite(),
            );
        }
        _ => {}
    }
}

fn format_uint_digits(val: u64, radix: u32, upper: bool, precision: Option<usize>) -> String {
    if precision == Some(0) && val == 0 {
        return String::new();
    }
    let mut raw = match radix {
        8 => format!("{val:o}"),
        16 if upper => format!("{val:X}"),
        16 => format!("{val:x}"),
        _ => format!("{val}"),
    };
    if let Some(p) = precision
        && raw.len() < p
    {
        let pad = p.saturating_sub(raw.len()).min(MAX_WIDTH_PREC);
        let mut padded = String::with_capacity(pad + raw.len());
        for _ in 0..pad {
            padded.push('0');
        }
        padded.push_str(&raw);
        raw = padded;
    }
    raw
}

fn format_float(
    val: f64,
    spec: char,
    precision: Option<usize>,
    plus: bool,
    space: bool,
    alt: bool,
    upper: bool,
) -> (&'static str, String) {
    if val.is_nan() {
        let s = if upper { "NAN" } else { "nan" };
        let prefix = if val.is_sign_negative() {
            "-"
        } else if plus {
            "+"
        } else if space {
            " "
        } else {
            ""
        };
        return (prefix, s.to_owned());
    }
    let prefix = if val.is_sign_negative() {
        "-"
    } else if plus {
        "+"
    } else if space {
        " "
    } else {
        ""
    };
    let mag = val.abs();
    if mag.is_infinite() {
        return (prefix, if upper { "INF" } else { "inf" }.to_owned());
    }

    let prec = precision.unwrap_or(6).min(32);
    let mut body = match spec {
        'f' | 'F' => {
            if mag >= 1e18 {
                format_sci(mag, prec, upper, alt)
            } else {
                let mut s = format!("{mag:.prec$}");
                if alt && prec == 0 && !s.contains('.') {
                    s.push('.');
                }
                s
            }
        }
        'e' | 'E' => format_sci(mag, prec, upper, alt),
        _ => {
            // %g / %G: significant digits = prec.max(1).
            let sig = prec.max(1);
            // C takes the style from the exponent the value has once rounded
            // to `sig` digits: 999999.5 is 1e+06 and 9.9999996e-05 is 0.0001.
            let exp = if mag == 0.0 {
                0
            } else {
                let rounded = format!("{mag:.0$e}", sig - 1);
                rounded
                    .rsplit_once('e')
                    .and_then(|(_, e)| e.parse().ok())
                    .unwrap_or(0)
            };
            if exp < -4 || exp >= sig as i32 {
                let mut s = format_sci(mag, sig - 1, upper, alt);
                if !alt {
                    trim_sci_zeros(&mut s);
                }
                s
            } else {
                let frac_prec = ((sig as i32) - 1 - exp).max(0) as usize;
                let mut s = format!("{mag:.frac_prec$}");
                if !alt && s.contains('.') {
                    while s.ends_with('0') {
                        s.pop();
                    }
                    if s.ends_with('.') {
                        s.pop();
                    }
                } else if alt && !s.contains('.') {
                    s.push('.');
                }
                s
            }
        }
    };
    if body.len() > MAX_OUTPUT_CHARS {
        let end = body
            .char_indices()
            .nth(MAX_OUTPUT_CHARS)
            .map_or(body.len(), |(idx, _)| idx);
        body.truncate(end);
    }
    (prefix, body)
}

fn format_sci(mag: f64, prec: usize, upper: bool, alt: bool) -> String {
    let mut s = if upper {
        format!("{mag:.prec$E}")
    } else {
        format!("{mag:.prec$e}")
    };
    // Rust emits e.g. `1.23e4` / `1.23e-4`; normalize exponent to `e+04` / `e-04`.
    if let Some(pos) = s.rfind(['e', 'E']) {
        let exp_char = if upper { 'E' } else { 'e' };
        let exp_str = &s[pos + 1..];
        let (sign, digits) = if let Some(rest) = exp_str.strip_prefix('-') {
            ('-', rest)
        } else {
            ('+', exp_str.strip_prefix('+').unwrap_or(exp_str))
        };
        let mut mantissa = s[..pos].to_owned();
        if alt && prec == 0 && !mantissa.contains('.') {
            mantissa.push('.');
        }
        let exp_val: u32 = digits.parse().unwrap_or(0);
        s.clear();
        let _ = write!(s, "{mantissa}{exp_char}{sign}{exp_val:02}");
    }
    s
}

fn trim_sci_zeros(s: &mut String) {
    if let Some(pos) = s.rfind(['e', 'E']) {
        let tail = s[pos..].to_owned();
        let mut head = s[..pos].to_owned();
        if head.contains('.') {
            while head.ends_with('0') {
                head.pop();
            }
            if head.ends_with('.') {
                head.pop();
            }
        }
        s.clear();
        s.push_str(&head);
        s.push_str(&tail);
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn one_float(fmt: &str, value: f64) -> String {
        let data = value.to_bits().to_le_bytes();
        format_pix_string(fmt, &data, 0, 1, data.len())
    }

    /// `%g` picks fixed or exponent style by the exponent after rounding to
    /// the precision, as C's printf does.
    #[test]
    fn g_takes_its_style_from_the_rounded_exponent() {
        for (fmt, value, want) in [
            ("%g", 999_999.5, "1e+06"),
            ("%g", 0.000_099_999_996, "0.0001"),
            ("%.3g", 999.6, "1e+03"),
            ("%g", 9.999_999_6, "10"),
            ("%g", 123_456.0, "123456"),
            ("%g", 1_234_567.0, "1.23457e+06"),
            ("%g", 0.000_01, "1e-05"),
            ("%g", 0.0, "0"),
        ] {
            assert_eq!(one_float(fmt, value), want, "{fmt} of {value}");
        }
    }

    #[test]
    fn bounded_output_counts_multibyte_chars_accurately_across_items() {
        // Multi-byte UTF-8 characters (`é` = 2 bytes, `日` = 3 bytes) across
        // repeated literal and formatted segments stay capped at MAX_OUTPUT_CHARS.
        let chunk = "é日a"; // 3 chars, 6 bytes
        let mut fmt = String::new();
        let mut args = Vec::new();
        for i in 0..40 {
            let _ = write!(fmt, "{chunk}%020d");
            args.extend_from_slice(&(i as u64).to_le_bytes());
        }
        // Pad format to exceed MAX_OUTPUT_CHARS (1024 chars).
        while fmt.chars().count() < MAX_OUTPUT_CHARS + 200 {
            fmt.push('日');
        }
        let qwords = args.len() / 8;
        let rendered = format_pix_string(&fmt, &args, 0, qwords, args.len());
        assert_eq!(rendered.chars().count(), MAX_OUTPUT_CHARS);
    }
}
