//! LARP_DESCRIPTOR_STRIPES selects the mapping once per heap. The default keeps the
//! original 64 low-bit locks. Modes 1 and 2 hash the slot into at most 1024 and
//! 16384 cache-line-sized locks respectively (64 KiB and 1 MiB per large heap).

// Adapted from Darner 710852a (descriptor/host.rs), based on ReVIctory
// 74ff043. The mapping is fixed for each heap's entire lifetime. Every
// reader, writer, eviction check and try-lock must choose the same stripe.
/// The mode `LARP_DESCRIPTOR_STRIPES`'s value `value` asks for: the number
/// it parses to, once its surrounding spaces are gone (cmd keeps the one
/// after `set LARP_DESCRIPTOR_STRIPES=1 && ...`, which would otherwise fail
/// to parse and read as mode 0), or 0 when unset or not a number.
pub(super) fn mode_from(value: Option<&str>) -> u8 {
    value.and_then(|v| v.trim().parse().ok()).unwrap_or(0)
}

pub(super) struct Stripes {
    bits: u32,
    hash: bool,
}
impl Stripes {
    pub(super) fn new(count: usize, mode: u8) -> Self {
        let cap = match mode {
            1 => 10,
            2 => 14,
            _ => 6,
        };
        let bits = count
            .min(1 << cap)
            .next_power_of_two()
            .trailing_zeros()
            .clamp(6, cap);
        Self {
            bits,
            hash: cap != 6,
        }
    }
    pub(super) fn len(&self) -> usize {
        1usize << self.bits
    }
    #[inline]
    pub(super) fn at(&self, index: u32) -> usize {
        if self.hash {
            (index.wrapping_mul(0x9e37_79b1) >> (32 - self.bits)) as usize
        } else {
            index as usize & 63
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    #[test]
    fn descriptor_stripes_are_bounded_and_spread_regular_strides() {
        for size in [0, 1, 63, 128, 4096, 1000000, u32::MAX as usize] {
            for mode in [0, 1, 2] {
                let map = Stripes::new(size, mode);
                assert!((64..=16384).contains(&map.len()));
                for i in 0..10000 {
                    assert!(map.at(i) < map.len());
                }
                if mode == 0 {
                    assert_eq!(map.at(128), 0);
                }
            }
        }
        let m = Stripes::new(1 << 20, 2);
        assert!(
            (0..256)
                .map(|i| m.at(i * 64))
                .collect::<std::collections::HashSet<_>>()
                .len()
                > 200
        );
    }

    #[test]
    fn default_and_unknown_modes_keep_the_original_mapping() {
        for mode in [0, 3, 255] {
            let m = Stripes::new(1_000_000, mode);
            assert_eq!(m.len(), 64);
            for i in [0, 1, 63, 64, 999_999, u32::MAX] {
                assert_eq!(m.at(i), i as usize & 63);
            }
        }
        assert_eq!(Stripes::new(1_000_000, 1).len(), 1024);
        assert_eq!(Stripes::new(1_000_000, 2).len(), 16384);
    }

    #[test]
    fn descriptor_stripes_mode_is_the_trimmed_number_or_zero() {
        // The trailing space cmd keeps after `set LARP_DESCRIPTOR_STRIPES=1 && ...`
        // must not fail the parse and fall back to mode 0.
        assert_eq!(mode_from(Some("1 ")), 1);
        assert_eq!(mode_from(Some(" 1")), 1);
        assert_eq!(mode_from(Some(" 2 ")), 2);
        assert_eq!(mode_from(Some("0 ")), 0);
        assert_eq!(mode_from(None), 0);
        assert_eq!(mode_from(Some("")), 0);
        assert_eq!(mode_from(Some("soon")), 0);
        assert_eq!(mode_from(Some("1 2")), 0);
    }
}
