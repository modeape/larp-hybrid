//! The title's hash of an input context or action name: Jenkins'
//! one-at-a-time over the name's bytes, the 32-bit id its control data and
//! its action table use for a name.

/// The hash of `name`, case ignored (the lower-case bytes): the id in the
/// title's control data.
pub const fn joaat(name: &str) -> u32 {
    one_at_a_time(name, true)
}

/// The hash of `name` as written (the bytes as they are): the id the title's
/// action enum also holds.
pub const fn joaat_as_written(name: &str) -> u32 {
    one_at_a_time(name, false)
}

const fn one_at_a_time(name: &str, lower: bool) -> u32 {
    let bytes = name.as_bytes();
    let mut h: u32 = 0;
    let mut i = 0;
    while i < bytes.len() {
        let b = if lower { bytes[i].to_ascii_lowercase() } else { bytes[i] };
        h = h.wrapping_add(b as u32);
        h = h.wrapping_add(h << 10);
        h ^= h >> 6;
        i += 1;
    }
    h = h.wrapping_add(h << 3);
    h ^= h >> 11;
    h.wrapping_add(h << 15)
}
