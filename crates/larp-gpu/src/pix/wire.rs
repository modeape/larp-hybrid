use super::format::format_pix_string;

/// D3D12 / PIX metadata versions.
pub(crate) const METADATA_UNICODE: u32 = 0; // PIX_EVENT_UNICODE_VERSION / D3D12_EVENT_METADATA
pub(crate) const METADATA_ANSI: u32 = 1; // PIX_EVENT_ANSI_VERSION
pub(crate) const METADATA_PIX3BLOB: u32 = 2; // WINPIX_EVENT_PIX3BLOB_VERSION
pub(crate) const METADATA_PIX3BLOB_V2: u32 = 6_345_127; // WINPIX_EVENT_PIX3BLOB_V2

/// `PIXEventType` wire opcodes.
pub(crate) const EVENT_END: u8 = 0x00;
pub(crate) const EVENT_BEGIN: u8 = 0x01;
pub(crate) const EVENT_MARKER: u8 = 0x02;

/// `PIXEncodeEventInfo` bitfields.
const EVENT_SIZE_MASK: u64 = 0x7F; // bits 00..06 (size in QWORDs)
const EVENT_TYPE_SHIFT: u32 = 7;
const EVENT_TYPE_MASK: u64 = 0x1F; // bits 07..11
const EVENT_META_SHIFT: u32 = 12;
const EVENT_META_MASK: u64 = 0xFF; // bits 12..19
const EVENT_TIMESTAMP_SHIFT: u32 = 20;
const EVENT_TIMESTAMP_MASK: u64 = 0x0000_0FFF_FFFF_FFFF; // bits 20..63

/// `PIX_EVENT_METADATA_*` flags.
const META_ON_CONTEXT: u8 = 0x01;
const META_STRING_IS_ANSI: u8 = 0x02;
const META_HAS_COLOR: u8 = 0xF0;

/// `PIXEncodeStringInfo` bitfields.
pub(super) const STRING_ALIGNMENT_SHIFT: u32 = 60;
pub(super) const STRING_ALIGNMENT_MASK: u64 = 0x0F; // bits 60..63
pub(super) const STRING_CHUNK_SIZE_SHIFT: u32 = 55;
pub(super) const STRING_CHUNK_SIZE_MASK: u64 = 0x1F; // bits 55..59
pub(super) const STRING_IS_ANSI_BIT: u64 = 1 << 54; // bit 54
pub(super) const STRING_IS_SHORTCUT_BIT: u64 = 1 << 53; // bit 53

/// Upper bounds for fuzz-safe decoding and formatting.
pub(crate) const MAX_WIRE_BYTES: usize = 16 * 1024;
pub(super) const MAX_OUTPUT_CHARS: usize = 1024;

/// Kind of decoded PIX marker event.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub(crate) enum EventKind {
    EndEvent,
    BeginEvent,
    SetMarker,
}

/// Color encoded inside a PIX3 blob.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub(crate) enum MarkerColor {
    None,
    Indexed(u8),
    Argb(u64),
}

/// Decoded PIX event/marker payload.
#[derive(Clone, Debug, PartialEq, Eq)]
pub(crate) struct DecodedMarker {
    pub(crate) kind: EventKind,
    pub(crate) name: String,
    pub(crate) color: MarkerColor,
    pub(crate) timestamp: u64,
}

impl DecodedMarker {
    /// Constructs an `EndEvent` marker with empty metadata.
    pub(crate) fn end_event() -> Self {
        Self {
            kind: EventKind::EndEvent,
            name: String::new(),
            color: MarkerColor::None,
            timestamp: 0,
        }
    }
}

/// Returns a bounded slice from a D3D12/PIX `(pData, Size)` payload.
///
/// # Safety
/// If `data` is non-null and `size > 0`, `data` must point to at least
/// `min(size as usize, MAX_WIRE_BYTES)` readable bytes.
pub(crate) unsafe fn wire_bytes<'a>(data: *const std::ffi::c_void, size: u32) -> &'a [u8] {
    let len = (size as usize).min(MAX_WIRE_BYTES);
    if data.is_null() || len == 0 {
        return &[];
    }
    // SAFETY: caller guarantees `data` is readable for `len` bytes.
    unsafe { std::slice::from_raw_parts(data.cast(), len) }
}

/// Decodes a `SetMarker` or `BeginEvent` payload (`Metadata, pData, Size`).
///
/// The API entry point (`SetMarker` vs `BeginEvent`) always decides the
/// resulting [`DecodedMarker::kind`], even if a PIX3 blob's internal event
/// type header differs.
pub(crate) fn decode_marker(
    default_kind: EventKind,
    metadata: u32,
    data: &[u8],
) -> Option<DecodedMarker> {
    if data.is_empty() {
        return (default_kind != EventKind::SetMarker).then(|| DecodedMarker {
            kind: default_kind,
            name: String::new(),
            color: MarkerColor::None,
            timestamp: 0,
        });
    }
    match metadata {
        METADATA_PIX3BLOB | METADATA_PIX3BLOB_V2 => decode_pix3_blob(data)
            .map(|m| DecodedMarker {
                kind: default_kind,
                ..m
            })
            .or_else(|| {
                (default_kind == EventKind::BeginEvent).then(|| DecodedMarker {
                    kind: EventKind::BeginEvent,
                    name: String::new(),
                    color: MarkerColor::None,
                    timestamp: 0,
                })
            }),
        METADATA_ANSI => Some(DecodedMarker {
            kind: default_kind,
            name: decode_plain_ansi(data),
            color: MarkerColor::None,
            timestamp: 0,
        }),
        // METADATA_UNICODE (0 / D3D12_EVENT_METADATA) and custom metadata values.
        _ => {
            if looks_like_pix3_gpu_blob(data)
                && let Some(decoded) = decode_pix3_blob(data).map(|m| DecodedMarker {
                    kind: default_kind,
                    ..m
                })
            {
                return Some(decoded);
            }
            Some(DecodedMarker {
                kind: default_kind,
                name: decode_plain_unicode_or_ascii(data),
                color: MarkerColor::None,
                timestamp: 0,
            })
        }
    }
}

/// Decodes an Xbox `InsertGpuMarker(opcode, pData, Size)` payload.
///
/// The `opcode` (`PIXEventType`) determines [`DecodedMarker::kind`]; unknown
/// opcodes return `None`.
pub(crate) fn decode_gpu_marker(opcode: u8, data: &[u8]) -> Option<DecodedMarker> {
    let default_kind = match opcode {
        EVENT_END => {
            let timestamp = decode_pix3_blob(data).map_or(0, |m| m.timestamp);
            return Some(DecodedMarker {
                kind: EventKind::EndEvent,
                name: String::new(),
                color: MarkerColor::None,
                timestamp,
            });
        }
        EVENT_BEGIN => EventKind::BeginEvent,
        EVENT_MARKER => EventKind::SetMarker,
        _ => return None,
    };
    if let Some(decoded) = decode_pix3_blob(data).map(|m| DecodedMarker {
        kind: default_kind,
        ..m
    }) {
        return Some(decoded);
    }
    if !data.is_empty() {
        return Some(DecodedMarker {
            kind: default_kind,
            name: decode_plain_unicode_or_ascii(data),
            color: MarkerColor::None,
            timestamp: 0,
        });
    }
    (default_kind == EventKind::BeginEvent).then(|| DecodedMarker {
        kind: EventKind::BeginEvent,
        name: String::new(),
        color: MarkerColor::None,
        timestamp: 0,
    })
}

/// Heuristic to recognize a PIX3 GPU blob passed with `D3D12_EVENT_METADATA (0)`,
/// without misidentifying plain UTF-16LE strings.
fn looks_like_pix3_gpu_blob(data: &[u8]) -> bool {
    if data.len() < 8 || !data.len().is_multiple_of(8) {
        return false;
    }
    let Some(header) = read_le_u64(data, 0) else {
        return false;
    };
    let event_size = (header & EVENT_SIZE_MASK) as usize;
    let event_type = ((header >> EVENT_TYPE_SHIFT) & EVENT_TYPE_MASK) as u8;
    let event_meta = ((header >> EVENT_META_SHIFT) & EVENT_META_MASK) as u8;
    let timestamp = (header >> EVENT_TIMESTAMP_SHIFT) & EVENT_TIMESTAMP_MASK;

    let qwords = data.len() / 8;
    event_size == qwords
        && event_size >= 1
        && event_type <= EVENT_MARKER
        && (event_meta & 0x0C) == 0
        && ((event_meta & META_HAS_COLOR) == META_HAS_COLOR || (event_meta & 0x80) == 0)
        && timestamp == 0
}

pub(super) fn read_le_u64(data: &[u8], qword_index: usize) -> Option<u64> {
    let offset = qword_index.checked_mul(8)?;
    let bytes = data.get(offset..offset.checked_add(8)?)?;
    Some(u64::from_le_bytes([
        bytes[0], bytes[1], bytes[2], bytes[3], bytes[4], bytes[5], bytes[6], bytes[7],
    ]))
}

fn decode_plain_ansi(data: &[u8]) -> String {
    let end = data.iter().position(|&b| b == 0).unwrap_or(data.len());
    let capped = &data[..end.min(MAX_OUTPUT_CHARS * 4)];
    let mut out = String::new();
    let mut out_chars = 0usize;
    for ch in String::from_utf8_lossy(capped).chars() {
        if out_chars >= MAX_OUTPUT_CHARS {
            break;
        }
        if ch != '\0' {
            out.push(ch);
            out_chars += 1;
        }
    }
    out
}

fn decode_plain_utf16le(data: &[u8]) -> String {
    let mut units = Vec::with_capacity((data.len() / 2).min(MAX_OUTPUT_CHARS));
    for chunk in data.chunks_exact(2) {
        let unit = u16::from_le_bytes([chunk[0], chunk[1]]);
        if unit == 0 {
            break;
        }
        units.push(unit);
        if units.len() >= MAX_OUTPUT_CHARS {
            break;
        }
    }
    String::from_utf16_lossy(&units)
}

fn decode_plain_unicode_or_ascii(data: &[u8]) -> String {
    if data.len() >= 2 && data.len().is_multiple_of(2) {
        // UTF-16LE strings of ASCII text have 0x00 in odd bytes, and any
        // NUL-terminated UTF-16LE string ends with a 0x0000 code unit.
        let has_zero_high_byte = data.chunks_exact(2).any(|c| c[1] == 0);
        let looks_ascii_bytes = data
            .iter()
            .all(|&b| b == 0 || (0x20..=0x7E).contains(&b) || b == b'\t');
        if has_zero_high_byte || !looks_ascii_bytes {
            return decode_plain_utf16le(data);
        }
    }
    decode_plain_ansi(data)
}

/// Decodes a PIX3 binary event blob.
pub(crate) fn decode_pix3_blob(data: &[u8]) -> Option<DecodedMarker> {
    let header = read_le_u64(data, 0)?;
    let event_size = (header & EVENT_SIZE_MASK) as usize;
    let raw_type = ((header >> EVENT_TYPE_SHIFT) & EVENT_TYPE_MASK) as u8;
    let event_meta = ((header >> EVENT_META_SHIFT) & EVENT_META_MASK) as u8;
    let timestamp = (header >> EVENT_TIMESTAMP_SHIFT) & EVENT_TIMESTAMP_MASK;

    let kind = match raw_type {
        EVENT_END => EventKind::EndEvent,
        EVENT_BEGIN => EventKind::BeginEvent,
        EVENT_MARKER => EventKind::SetMarker,
        _ => return None,
    };

    if event_size == 0 {
        return None;
    }

    if kind == EventKind::EndEvent {
        return Some(DecodedMarker {
            kind,
            name: String::new(),
            color: MarkerColor::None,
            timestamp,
        });
    }

    let max_bytes = event_size.saturating_mul(8).min(data.len());
    let qword_limit = max_bytes / 8;
    if qword_limit == 0 {
        return None;
    }

    let mut cursor = 1usize;
    let color = if (event_meta & META_HAS_COLOR) == META_HAS_COLOR {
        if cursor >= qword_limit {
            return None;
        }
        let argb = read_le_u64(data, cursor)?;
        cursor += 1;
        MarkerColor::Argb(argb)
    } else {
        let index = (event_meta >> 4) & 0x07;
        if index == 0 {
            MarkerColor::None
        } else {
            MarkerColor::Indexed(index)
        }
    };

    // Note: on Xbox targets, `PIX_EVENT_METADATA_ON_CONTEXT`
    // is set in `event_meta` while no context pointer precedes the format string.
    let _on_context = (event_meta & META_ON_CONTEXT) != 0;
    let fmt_is_ansi = (event_meta & META_STRING_IS_ANSI) != 0;

    if cursor.saturating_mul(8) >= max_bytes {
        return None;
    }

    let fmt = read_blob_string(data, &mut cursor, qword_limit, max_bytes, fmt_is_ansi, 0, 8);
    let name = format_pix_string(&fmt, data, cursor, qword_limit, max_bytes);

    Some(DecodedMarker {
        kind,
        name,
        color,
        timestamp,
    })
}

/// Reads a NUL-terminated ANSI or UTF-16LE string from a PIX3 blob and advances
/// `qword_cursor` past the chunks it occupied.
pub(super) fn read_blob_string(
    data: &[u8],
    qword_cursor: &mut usize,
    qword_limit: usize,
    max_bytes: usize,
    is_ansi: bool,
    alignment: usize,
    chunk_size: usize,
) -> String {
    let byte_start = (*qword_cursor).saturating_mul(8);
    let byte_end = max_bytes.min(data.len());
    if byte_start >= byte_end {
        *qword_cursor = (*qword_cursor).min(qword_limit);
        return String::new();
    }
    let slice = &data[byte_start..byte_end];
    if alignment >= slice.len() {
        *qword_cursor = qword_limit;
        return String::new();
    }
    let str_slice = &slice[alignment..];

    let (text, consumed_str_bytes) = if is_ansi {
        let nul = str_slice.iter().position(|&b| b == 0);
        let text_len = nul.unwrap_or(str_slice.len());
        let consumed = nul.map_or(str_slice.len(), |n| n + 1);
        let s = decode_plain_ansi(&str_slice[..text_len]);
        (s, consumed)
    } else {
        let mut units = Vec::with_capacity((str_slice.len() / 2).min(MAX_OUTPUT_CHARS));
        let mut consumed = str_slice.len();
        for (idx, pair) in str_slice.chunks_exact(2).enumerate() {
            let unit = u16::from_le_bytes([pair[0], pair[1]]);
            if unit == 0 {
                consumed = (idx + 1) * 2;
                break;
            }
            if units.len() < MAX_OUTPUT_CHARS {
                units.push(unit);
            }
        }
        (String::from_utf16_lossy(&units), consumed)
    };

    let total_bytes = alignment.saturating_add(consumed_str_bytes);
    let chunk = chunk_size.max(8);
    let aligned_bytes = total_bytes.div_ceil(chunk).saturating_mul(chunk);
    let qwords_used = aligned_bytes.div_ceil(8).max(1);
    *qword_cursor = (*qword_cursor).saturating_add(qwords_used).min(qword_limit);
    text
}

#[cfg(test)]
mod tests {
    use super::*;

    /// Literal golden PIX3 V2 byte vectors verifying the documented wire bit
    /// layouts (`WINPIX_EVENT_PIX3BLOB_VERSION = 2`,
    /// `WINPIX_EVENT_PIX3BLOB_V2 = 6345127`, `D3D12_EVENT_METADATA = 0`,
    /// `PIXEventType`, `PIXEncodeEventInfo`, `PIXEncodeStringInfo`) without
    /// calling any test encoder helper.
    #[rustfmt::skip]
    const GOLDEN_PIX3_BEGIN_ANSI_V2: [u8; 72] = [
        // QWORD 0: PIXEncodeEventInfo(ts=0x0123_4567_89AB, PIXEvent_BeginEvent=1, size=9, meta=0xF3)
        //   (0x0123_4567_89AB << 20) | (0xF3 << 12) | (0x01 << 7) | 0x09 = 0x1234_5678_9ABF_3089
        0x89, 0x30, 0xBF, 0x9A, 0x78, 0x56, 0x34, 0x12,
        // QWORD 1: 64-bit ARGB color = 0x0000_0000_FF11_2233
        0x33, 0x22, 0x11, 0xFF, 0x00, 0x00, 0x00, 0x00,
        // QWORDs 2..=4: ANSI format string "Pass %s #%d %.1f\0" (17 bytes -> 3 QWORDs)
        b'P', b'a', b's', b's', b' ', b'%', b's', b' ',
        b'#', b'%', b'd', b' ', b'%', b'.', b'1', b'f',
        0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00,
        // QWORD 5: PIXEncodeStringInfo(isANSI=TRUE): (8 << 55) | (1 << 54) = 0x0440_0000_0000_0000
        0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x40, 0x04,
        // QWORD 6: ANSI string argument "Sky\0"
        b'S', b'k', b'y', 0x00, 0x00, 0x00, 0x00, 0x00,
        // QWORD 7: PIXCopyEventArgument<INT32>(-7) sign-extended to INT64 = 0xFFFF_FFFF_FFFF_FFF9
        0xF9, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF,
        // QWORD 8: PIXCopyEventArgument<float>(2.5f) promoted to IEEE-754 double = 0x4004_0000_0000_0000
        0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x04, 0x40,
    ];

    /// Literal golden UTF-16LE GPU-context `PIXEvent_SetMarker` V2 image:
    /// `timestamp = 0`, `PIXEvent_SetMarker = 2`, `size = 5` QWORDs,
    /// `metadata = PIX_EVENT_METADATA_ON_CONTEXT (0x01) | IndexedColor(3) (0x30) = 0x31`.
    #[rustfmt::skip]
    const GOLDEN_PIX3_MARKER_UTF16_INDEXED: [u8; 40] = [
        // QWORD 0: (0 << 20) | (0x31 << 12) | (0x02 << 7) | 0x05 = 0x0000_0000_0003_1105
        0x05, 0x11, 0x03, 0x00, 0x00, 0x00, 0x00, 0x00,
        // QWORDs 1..=2: UTF-16LE format string L"Cue:%ls\0" (8 u16 units = 16 bytes)
        b'C', 0x00, b'u', 0x00, b'e', 0x00, b':', 0x00,
        b'%', 0x00, b'l', 0x00, b's', 0x00, 0x00, 0x00,
        // QWORD 3: PIXEncodeStringInfo(isANSI=FALSE): (8 << 55) = 0x0400_0000_0000_0000
        0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x04,
        // QWORD 4: UTF-16LE string argument L"Sun\0"
        b'S', 0x00, b'u', 0x00, b'n', 0x00, 0x00, 0x00,
    ];

    /// Literal golden `PIXEvent_EndEvent` V2 image:
    /// `timestamp = 0x42`, `PIXEvent_EndEvent = 0`, `size = 1` QWORD, `metadata = 0`.
    #[rustfmt::skip]
    const GOLDEN_PIX3_END_V2: [u8; 8] = [
        // (0x42 << 20) | 0x01 = 0x0000_0000_0420_0001
        0x01, 0x00, 0x20, 0x04, 0x00, 0x00, 0x00, 0x00,
    ];

    /// Literal golden GPU-context `PIXEvent_EndEvent` (`timestamp = 0`, `size = 1`, `type = 0`).
    #[rustfmt::skip]
    const GOLDEN_PIX3_GPU_END_V2: [u8; 8] = [
        0x01, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00,
    ];

    /// Encodes a `PIXEncodeEventInfo` header.
    fn encode_event_info(timestamp: u64, event_type: u8, event_size: u8, event_meta: u8) -> u64 {
        ((timestamp & EVENT_TIMESTAMP_MASK) << EVENT_TIMESTAMP_SHIFT)
            | ((u64::from(event_type) & EVENT_TYPE_MASK) << EVENT_TYPE_SHIFT)
            | ((u64::from(event_meta) & EVENT_META_MASK) << EVENT_META_SHIFT)
            | (u64::from(event_size) & EVENT_SIZE_MASK)
    }

    /// Encodes `PIXEncodeStringInfo`.
    fn encode_string_info(is_ansi: bool, chunk_size: u8, alignment: u8) -> u64 {
        ((u64::from(alignment) & STRING_ALIGNMENT_MASK) << STRING_ALIGNMENT_SHIFT)
            | ((u64::from(chunk_size) & STRING_CHUNK_SIZE_MASK) << STRING_CHUNK_SIZE_SHIFT)
            | if is_ansi { STRING_IS_ANSI_BIT } else { 0 }
    }

    fn push_ansi_qwords(qwords: &mut Vec<u64>, s: &str) {
        let mut bytes = s.as_bytes().to_vec();
        bytes.push(0);
        while !bytes.len().is_multiple_of(8) {
            bytes.push(0);
        }
        for chunk in bytes.chunks_exact(8) {
            qwords.push(u64::from_le_bytes(chunk.try_into().unwrap()));
        }
    }

    fn push_utf16_qwords(qwords: &mut Vec<u64>, s: &str) {
        let mut bytes = Vec::new();
        for u in s.encode_utf16().chain(Some(0)) {
            bytes.extend_from_slice(&u.to_le_bytes());
        }
        while !bytes.len().is_multiple_of(8) {
            bytes.push(0);
        }
        for chunk in bytes.chunks_exact(8) {
            qwords.push(u64::from_le_bytes(chunk.try_into().unwrap()));
        }
    }

    fn to_wire_bytes(qwords: &[u64]) -> Vec<u8> {
        let mut out = Vec::with_capacity(qwords.len() * 8);
        for &q in qwords {
            out.extend_from_slice(&q.to_le_bytes());
        }
        out
    }

    #[test]
    fn golden_pix3_v2_vectors_and_trailing_bytes_positive_control() {
        assert_eq!(METADATA_PIX3BLOB, 2);
        assert_eq!(METADATA_PIX3BLOB_V2, 6_345_127);

        let begin = decode_marker(
            EventKind::BeginEvent,
            METADATA_PIX3BLOB_V2,
            &GOLDEN_PIX3_BEGIN_ANSI_V2,
        )
        .unwrap();
        assert_eq!(begin.kind, EventKind::BeginEvent);
        assert_eq!(begin.name, "Pass Sky #-7 2.5");
        assert_eq!(begin.color, MarkerColor::Argb(0xFF11_2233));
        assert_eq!(begin.timestamp, 0x0123_4567_89AB);

        let marker_v1 = decode_marker(
            EventKind::SetMarker,
            METADATA_PIX3BLOB,
            &GOLDEN_PIX3_MARKER_UTF16_INDEXED,
        )
        .unwrap();
        assert_eq!(marker_v1.kind, EventKind::SetMarker);
        assert_eq!(marker_v1.name, "Cue:Sun");
        assert_eq!(marker_v1.color, MarkerColor::Indexed(3));
        assert_eq!(marker_v1.timestamp, 0);

        // Same GPU-context V2 blob passed via D3D12_EVENT_METADATA (0).
        let marker_d3d12_meta0 = decode_marker(
            EventKind::SetMarker,
            METADATA_UNICODE,
            &GOLDEN_PIX3_MARKER_UTF16_INDEXED,
        )
        .unwrap();
        assert_eq!(marker_d3d12_meta0, marker_v1);

        let end = decode_gpu_marker(EVENT_END, &GOLDEN_PIX3_END_V2).unwrap();
        assert_eq!(end.kind, EventKind::EndEvent);
        assert!(end.name.is_empty());
        assert_eq!(end.timestamp, 0x42);

        // Positive control: valid PIX3 V2 blob followed by `PIXEventsBlockEndMarker`
        // (`0x0000_0000_000F_FF80`) and arbitrary trailing bytes stops strictly at
        // `eventSize` QWORDs and still decodes cleanly.
        let mut with_trailing = GOLDEN_PIX3_BEGIN_ANSI_V2.to_vec();
        with_trailing.extend_from_slice(&[0x80, 0xFF, 0x0F, 0x00, 0x00, 0x00, 0x00, 0x00]);
        with_trailing.extend_from_slice(&[0xFF, 0xDE, 0xAD, 0xBE, 0xEF, 0x13, 0x37]);
        assert_eq!(
            decode_marker(EventKind::BeginEvent, METADATA_PIX3BLOB_V2, &with_trailing).unwrap(),
            begin
        );
        assert_eq!(
            decode_gpu_marker(EVENT_BEGIN, &with_trailing).unwrap(),
            begin
        );
    }

    #[test]
    fn call_decides_kind_overriding_mismatched_blob_type_and_rejecting_unknown_gpu_opcodes() {
        // SetMarker with an END blob -> SetMarker (never emits a host EndEvent!).
        for meta in [
            METADATA_PIX3BLOB,
            METADATA_PIX3BLOB_V2,
            METADATA_UNICODE,
            999,
        ] {
            let m = decode_marker(EventKind::SetMarker, meta, &GOLDEN_PIX3_GPU_END_V2).unwrap();
            assert_eq!(m.kind, EventKind::SetMarker, "meta={meta}");
        }
        let gpu_set_with_end = decode_gpu_marker(EVENT_MARKER, &GOLDEN_PIX3_END_V2).unwrap();
        assert_eq!(gpu_set_with_end.kind, EventKind::SetMarker);
        assert_eq!(gpu_set_with_end.timestamp, 0x42);

        // BeginEvent with a MARKER blob -> BeginEvent (never skips opening a scope!).
        for meta in [
            METADATA_PIX3BLOB,
            METADATA_PIX3BLOB_V2,
            METADATA_UNICODE,
            999,
        ] {
            let m = decode_marker(
                EventKind::BeginEvent,
                meta,
                &GOLDEN_PIX3_MARKER_UTF16_INDEXED,
            )
            .unwrap();
            assert_eq!(m.kind, EventKind::BeginEvent, "meta={meta}");
            assert_eq!(m.name, "Cue:Sun", "meta={meta}");
            assert_eq!(m.color, MarkerColor::Indexed(3), "meta={meta}");
        }
        let gpu_begin_with_marker =
            decode_gpu_marker(EVENT_BEGIN, &GOLDEN_PIX3_MARKER_UTF16_INDEXED).unwrap();
        assert_eq!(gpu_begin_with_marker.kind, EventKind::BeginEvent);
        assert_eq!(gpu_begin_with_marker.name, "Cue:Sun");

        // Unknown GPU-marker opcodes -> None (even when payload is a valid PIX3 blob or text).
        for bad_opcode in [3u8, 4, 7, 0x7F, 0xFF] {
            assert_eq!(
                decode_gpu_marker(bad_opcode, &GOLDEN_PIX3_BEGIN_ANSI_V2),
                None
            );
            assert_eq!(
                decode_gpu_marker(bad_opcode, &GOLDEN_PIX3_MARKER_UTF16_INDEXED),
                None
            );
            assert_eq!(decode_gpu_marker(bad_opcode, &GOLDEN_PIX3_END_V2), None);
            assert_eq!(decode_gpu_marker(bad_opcode, b"PlainLabel\0"), None);
            assert_eq!(decode_gpu_marker(bad_opcode, &[]), None);
        }
    }

    #[test]
    fn plain_unicode_and_ansi_metadata_decode_cleanly() {
        let wide: Vec<u8> = "ShadowPass\0"
            .encode_utf16()
            .flat_map(u16::to_le_bytes)
            .collect();
        let m = decode_marker(EventKind::BeginEvent, METADATA_UNICODE, &wide).unwrap();
        assert_eq!(m.kind, EventKind::BeginEvent);
        assert_eq!(m.name, "ShadowPass");
        assert_eq!(m.color, MarkerColor::None);

        let ansi = b"GBufferResolve\0garbage";
        let m = decode_marker(EventKind::SetMarker, METADATA_ANSI, ansi).unwrap();
        assert_eq!(m.kind, EventKind::SetMarker);
        assert_eq!(m.name, "GBufferResolve");
    }

    #[test]
    fn pix3_ansi_and_utf16_with_explicit_and_indexed_colors() {
        // Explicit ARGB color + ANSI format string (PIX3BLOB).
        let mut q = vec![0u64, 0xFF11_2233];
        push_ansi_qwords(&mut q, "OpaquePass");
        q[0] = encode_event_info(
            0x1234,
            EVENT_BEGIN,
            q.len() as u8,
            META_ON_CONTEXT | META_STRING_IS_ANSI | META_HAS_COLOR,
        );
        let wire = to_wire_bytes(&q);
        let decoded = decode_marker(EventKind::BeginEvent, METADATA_PIX3BLOB, &wire).unwrap();
        assert_eq!(decoded.kind, EventKind::BeginEvent);
        assert_eq!(decoded.name, "OpaquePass");
        assert_eq!(decoded.color, MarkerColor::Argb(0xFF11_2233));
        assert_eq!(decoded.timestamp, 0x1234);

        // Indexed color 5 + UTF-16LE format string + V2 metadata (6345127).
        let mut q2 = vec![0u64];
        push_utf16_qwords(&mut q2, "LightingPass");
        q2[0] = encode_event_info(0, EVENT_MARKER, q2.len() as u8, META_ON_CONTEXT | (5 << 4));
        let wire2 = to_wire_bytes(&q2);
        let decoded2 = decode_marker(EventKind::SetMarker, METADATA_PIX3BLOB_V2, &wire2).unwrap();
        assert_eq!(decoded2.kind, EventKind::SetMarker);
        assert_eq!(decoded2.name, "LightingPass");
        assert_eq!(decoded2.color, MarkerColor::Indexed(5));

        // Same V2 GPU blob passed under D3D12_EVENT_METADATA (0) via Xbox PIXSetGPUMarkerOnContext.
        let decoded0 = decode_marker(EventKind::SetMarker, METADATA_UNICODE, &wire2).unwrap();
        assert_eq!(decoded0.name, "LightingPass");
        assert_eq!(decoded0.color, MarkerColor::Indexed(5));
    }

    #[test]
    fn pix3_fast_copy_ignores_garbage_after_nul_terminator() {
        // Simulate PIXCopyEventStringArgumentFast reading past NUL in the same QWORD.
        let mut q = vec![0u64];
        let mut raw = *b"Hi\0XXXXX";
        raw[3..8].copy_from_slice(b"TRASH");
        q.push(u64::from_le_bytes(raw));
        q[0] = encode_event_info(0, EVENT_MARKER, q.len() as u8, META_STRING_IS_ANSI);
        let wire = to_wire_bytes(&q);
        let decoded = decode_marker(EventKind::SetMarker, METADATA_PIX3BLOB, &wire).unwrap();
        assert_eq!(decoded.name, "Hi");

        // Same for UTF-16LE: garbage u16s after 0x0000 in the same QWORD.
        let mut q2 = vec![0u64];
        let units: [u16; 4] = [u16::from(b'A'), 0, 0xBEEF, 0xCAFE];
        let mut bytes = [0u8; 8];
        for (i, u) in units.iter().enumerate() {
            bytes[i * 2..i * 2 + 2].copy_from_slice(&u.to_le_bytes());
        }
        q2.push(u64::from_le_bytes(bytes));
        q2[0] = encode_event_info(0, EVENT_BEGIN, q2.len() as u8, 0);
        let wire2 = to_wire_bytes(&q2);
        let decoded2 = decode_marker(EventKind::BeginEvent, METADATA_PIX3BLOB, &wire2).unwrap();
        assert_eq!(decoded2.name, "A");
    }

    #[test]
    fn pix3_formatted_varargs_ints_floats_strings_pointers_chars() {
        let mut q = vec![0u64, 0xFFAA_BBCC];
        push_ansi_qwords(
            &mut q,
            "Draw %s %S %ls d=%d i=%i u=%u hex=%#06x HEX=%X ptr=%p f=%.2f c=%c %%",
        );
        // %s -> ANSI string arg
        q.push(encode_string_info(true, 8, 0));
        push_ansi_qwords(&mut q, "Mesh");
        // %S -> UTF-16LE string arg
        q.push(encode_string_info(false, 8, 0));
        push_utf16_qwords(&mut q, "LOD0");
        // %ls -> NULL pointer (0ull)
        q.push(0);
        // %d -> INT32(-42) sign-extended to INT64
        q.push((-42_i64) as u64);
        // %i -> INT64(17)
        q.push(17_u64);
        // %u -> UINT32(99)
        q.push(99_u64);
        // %#06x -> 0x002a
        q.push(0x2a_u64);
        // %X -> DEADBEEF
        q.push(0xDEAD_BEEF_u64);
        // %p -> 0x0000000140001000
        q.push(0x0000_0001_4000_1000_u64);
        // %f -> f64 (3.5f32 as f64)
        q.push((3.5_f64).to_bits());
        // %c -> 'Z'
        q.push(u64::from(b'Z'));

        q[0] = encode_event_info(
            0,
            EVENT_BEGIN,
            q.len() as u8,
            META_ON_CONTEXT | META_STRING_IS_ANSI | META_HAS_COLOR,
        );
        let wire = to_wire_bytes(&q);
        let decoded = decode_gpu_marker(EVENT_BEGIN, &wire).unwrap();
        assert_eq!(decoded.kind, EventKind::BeginEvent);
        assert_eq!(
            decoded.name,
            "Draw Mesh LOD0 (null) d=-42 i=17 u=99 hex=0x002a HEX=DEADBEEF ptr=0x0000000140001000 f=3.50 c=Z %"
        );
    }

    #[test]
    fn pix3_positional_width_precision_and_string_alignment() {
        let mut q = vec![0u64];
        push_utf16_qwords(&mut q, "Pass %2$04d: %1$.4s (%3$lld)");
        // Arg 1: string with alignment = 3 bytes and chunk_size = 16.
        q.push(encode_string_info(true, 16, 3));
        let mut aligned_chunk = [0xEEu8; 16];
        aligned_chunk[3..10].copy_from_slice(b"Shadows");
        aligned_chunk[10] = 0;
        q.push(u64::from_le_bytes(aligned_chunk[0..8].try_into().unwrap()));
        q.push(u64::from_le_bytes(aligned_chunk[8..16].try_into().unwrap()));
        // Arg 2: 7
        q.push(7);
        // Arg 3: 5_000_000_000
        q.push(5_000_000_000);

        q[0] = encode_event_info(0, EVENT_MARKER, q.len() as u8, META_ON_CONTEXT);
        let wire = to_wire_bytes(&q);
        let decoded = decode_marker(EventKind::SetMarker, METADATA_PIX3BLOB_V2, &wire).unwrap();
        assert_eq!(decoded.name, "Pass 0007: Shad (5000000000)");
    }

    #[test]
    fn insert_gpu_marker_end_event_and_unaligned_buffers() {
        let end_q = [encode_event_info(0, EVENT_END, 1, 0)];
        let end_wire = to_wire_bytes(&end_q);
        let end = decode_gpu_marker(EVENT_END, &end_wire).unwrap();
        assert_eq!(end.kind, EventKind::EndEvent);

        // Unaligned byte slice offset by +1 byte.
        let mut unaligned = vec![0xAAu8];
        let mut q = vec![0u64];
        push_ansi_qwords(&mut q, "Unaligned");
        q[0] = encode_event_info(0, EVENT_MARKER, q.len() as u8, META_STRING_IS_ANSI);
        unaligned.extend_from_slice(&to_wire_bytes(&q));
        let m = decode_gpu_marker(EVENT_MARKER, &unaligned[1..]).unwrap();
        assert_eq!(m.name, "Unaligned");
    }

    #[test]
    fn fuzz_and_adversarial_inputs_never_panic_and_stay_bounded() {
        // Empty and tiny truncated buffers.
        assert!(decode_marker(EventKind::SetMarker, METADATA_UNICODE, &[]).is_none());
        assert_eq!(
            decode_marker(EventKind::BeginEvent, METADATA_UNICODE, &[])
                .unwrap()
                .kind,
            EventKind::BeginEvent
        );
        assert_eq!(
            decode_gpu_marker(EVENT_END, &[]).unwrap().kind,
            EventKind::EndEvent
        );
        for len in 0..16 {
            let buf = vec![0xFFu8; len];
            let _ = decode_marker(EventKind::SetMarker, METADATA_PIX3BLOB, &buf);
            let _ = decode_marker(EventKind::BeginEvent, METADATA_PIX3BLOB_V2, &buf);
            let _ = decode_marker(EventKind::SetMarker, METADATA_UNICODE, &buf);
            let _ = decode_marker(EventKind::SetMarker, METADATA_ANSI, &buf);
            let _ = decode_gpu_marker(EVENT_BEGIN, &buf);
        }

        // Format string missing varargs, invalid specifiers, huge widths, %n safety.
        let mut q = vec![0u64];
        push_ansi_qwords(&mut q, "%99999999d %n %s %d %q %");
        q[0] = encode_event_info(0, EVENT_MARKER, q.len() as u8, META_STRING_IS_ANSI);
        let wire = to_wire_bytes(&q);
        let d = decode_marker(EventKind::SetMarker, METADATA_PIX3BLOB, &wire).unwrap();
        assert!(d.name.chars().count() <= MAX_OUTPUT_CHARS);
        assert!(d.name.contains("<missing>"));

        // Deterministic pseudo-random fuzz over arbitrary bytes and metadata versions,
        // paired with a positive control appending each fuzz payload as trailing bytes
        // behind a valid golden PIX3 V2 blob.
        let mut seed: u64 = 0xDEAD_BEEF_CAFE_BABE;
        let mut next_u64 = || -> u64 {
            seed ^= seed << 13;
            seed ^= seed >> 7;
            seed ^= seed << 17;
            seed
        };
        for iter in 0..2000 {
            let len = (next_u64() % 160) as usize;
            let mut bytes = Vec::with_capacity(len);
            while bytes.len() < len {
                bytes.extend_from_slice(&next_u64().to_le_bytes());
            }
            bytes.truncate(len);
            for meta in [
                METADATA_UNICODE,
                METADATA_ANSI,
                METADATA_PIX3BLOB,
                METADATA_PIX3BLOB_V2,
                999,
            ] {
                if let Some(m) = decode_marker(EventKind::SetMarker, meta, &bytes) {
                    assert_eq!(m.kind, EventKind::SetMarker);
                    assert!(m.name.chars().count() <= MAX_OUTPUT_CHARS);
                }
            }
            for op in [EVENT_END, EVENT_BEGIN, EVENT_MARKER] {
                if let Some(m) = decode_gpu_marker(op, &bytes) {
                    assert!(m.name.chars().count() <= MAX_OUTPUT_CHARS);
                }
            }
            assert!(decode_gpu_marker(7, &bytes).is_none());

            // Positive control every 32 iterations: arbitrary fuzzed trailing bytes
            // appended after GOLDEN_PIX3_MARKER_UTF16_INDEXED never corrupt decoding.
            if iter % 32 == 0 {
                let mut valid_plus_tail = GOLDEN_PIX3_MARKER_UTF16_INDEXED.to_vec();
                valid_plus_tail.extend_from_slice(&bytes);
                let ok =
                    decode_marker(EventKind::SetMarker, METADATA_PIX3BLOB_V2, &valid_plus_tail)
                        .unwrap();
                assert_eq!(ok.kind, EventKind::SetMarker);
                assert_eq!(ok.name, "Cue:Sun");
                assert_eq!(ok.color, MarkerColor::Indexed(3));
            }
        }
    }
}
