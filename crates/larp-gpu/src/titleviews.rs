//! The title's views of its physical pages, as the runtime maps them
//! (`larp_hle` xmem: each allocation of physical pages a section, each
//! mapping a view of consecutive pages of it): which title memory views
//! show now ([`shown`], what makes it readable in place), and which other
//! addresses show the same bytes ([`aliases_of_block`], for the write
//! guards).

use std::collections::{BTreeMap, BTreeSet};
use std::sync::Mutex;

struct Views {
    /// By address: bytes, the section's handle, the offset in it.
    views: BTreeMap<usize, (usize, usize, u64)>,
    /// By section bytes, one 64 KiB block at a time (section, offset): the
    /// addresses of the views' blocks that show them. The title maps the
    /// same physical pages at more than one address (Bink's video planes:
    /// once for the GPU, once 0x600000000 lower for its decoder), and the
    /// write guards must guard every address a block shows at
    /// ([`aliases_of_block`]).
    by_bytes: BTreeMap<(usize, u64), BTreeSet<usize>>,
}

static VIEWS: Mutex<Views> = Mutex::new(Views { views: BTreeMap::new(), by_bytes: BTreeMap::new() });

/// The unit of [`Views::by_bytes`]: the write guards' block.
const ALIAS_BLOCK: usize = 64 << 10;

impl Views {
    /// Adds (or, with `add` false, removes) the blocks of the view at `at`
    /// to [`Views::by_bytes`]. Views not aligned to blocks are left out.
    fn index(&mut self, at: usize, (len, section, offset): (usize, usize, u64), add: bool) {
        if at % ALIAS_BLOCK != 0 || offset % ALIAS_BLOCK as u64 != 0 {
            return;
        }
        for i in 0..len / ALIAS_BLOCK {
            let key = (section, offset + (i * ALIAS_BLOCK) as u64);
            let address = at + i * ALIAS_BLOCK;
            if add {
                self.by_bytes.entry(key).or_default().insert(address);
            } else if let Some(set) = self.by_bytes.get_mut(&key) {
                set.remove(&address);
                if set.is_empty() {
                    self.by_bytes.remove(&key);
                }
            }
        }
    }
}

/// The other addresses (block starts) whose views show the same section
/// bytes as the block at `block` (a block start), if a view holds it.
pub(crate) fn aliases_of_block(block: usize) -> Vec<usize> {
    let v = views();
    let Some((&base, &(_, section, offset))) = v.views.range(..=block).next_back().filter(|(b, w)| **b + w.0 > block)
    else {
        return Vec::new();
    };
    let key = (section, offset + (block - base) as u64);
    v.by_bytes
        .get(&key)
        .map(|set| set.iter().copied().filter(|&a| a != block).collect())
        .unwrap_or_default()
}

/// For each block of `[at, at + len)` (block starts, from the one `at`
/// lies in): the other addresses that show its bytes, as
/// [`aliases_of_block`] gives them, where they are fewer than `fewer_than`
/// (else none). One look at the views for the whole range: a view's blocks
/// follow one another, so the view a block lies in is looked up again only
/// past the end of the last one.
pub(crate) fn aliases_of_range(
    at: usize,
    len: usize,
    fewer_than: usize,
    mut each: impl FnMut(usize),
) {
    let v = views();
    let first = at / ALIAS_BLOCK;
    let end = at.saturating_add(len).div_ceil(ALIAS_BLOCK);
    // The view the last block lay in: its base and (bytes, section, offset).
    let mut view: Option<(usize, (usize, usize, u64))> = None;
    for block in (first..end).map(|b| b * ALIAS_BLOCK) {
        if !view.is_some_and(|(base, w)| base <= block && base + w.0 > block) {
            view = v
                .views
                .range(..=block)
                .next_back()
                .filter(|(b, w)| **b + w.0 > block)
                .map(|(&b, &w)| (b, w));
        }
        let Some((base, (_, section, offset))) = view else {
            continue;
        };
        let Some(set) = v.by_bytes.get(&(section, offset + (block - base) as u64)) else {
            continue;
        };
        if set.len() - usize::from(set.contains(&block)) < fewer_than {
            set.iter()
                .copied()
                .filter(|&a| a != block)
                .for_each(&mut each);
        }
    }
}

fn views() -> std::sync::MutexGuard<'static, Views> {
    VIEWS.lock().unwrap_or_else(|e| e.into_inner())
}

/// The runtime mapped `[at, at + len)` as a view of `section` from
/// `offset` on. Call after [`crate::title_memory_remapped`] of the range.
pub fn title_memory_view(at: usize, len: usize, section: usize, offset: u64) {
    {
        let mut v = views();
        if let Some(old) = v.views.insert(at, (len, section, offset)) {
            v.index(at, old, false);
        }
        v.index(at, (len, section, offset), true);
    }
    // Writable from now on: guarded blocks at other addresses of these
    // bytes are noted written (`crate::watch`; not under our lock, which
    // the guards take after their own).
    crate::watch::views_mapped(at, len);
}

/// What `[at, at + len)` showed is gone ([`crate::title_memory_remapped`]):
/// the views that touch it are forgotten (the runtime tells again those it
/// maps anew).
pub(crate) fn views_gone(at: usize, len: usize) {
    let mut v = views();
    if v.views.is_empty() {
        return;
    }
    let end = at.saturating_add(len);
    let first = v.views.range(..=at).next_back().filter(|(base, view)| *base + view.0 > at).map(|(base, _)| *base);
    let gone: Vec<usize> = first.into_iter().chain(v.views.range(at.saturating_add(1)..end).map(|(base, _)| *base)).collect();
    for base in gone {
        if let Some(view) = v.views.remove(&base) {
            v.index(base, view, false);
        }
    }
}

/// Whether views the runtime mapped show every byte of `[at, at + len)`
/// now (`crate::safecopy::read`: what makes a step's source readable
/// in place). Holds only while the caller excludes changes of the mapping
/// over the range (`crate::watch::title_memory_reading_now`).
pub(crate) fn shown(at: usize, len: usize) -> bool {
    let v = views();
    let end = at + len.max(1);
    let Some((&base, &(bytes, ..))) = v.views.range(..=at).next_back().filter(|(base, view)| *base + view.0 > at) else {
        return false;
    };
    let mut reached = base + bytes;
    while reached < end {
        let Some(&(bytes, ..)) = v.views.get(&reached) else {
            return false;
        };
        reached += bytes;
    }
    true
}

#[cfg(test)]
mod tests {
    use super::*;

    /// Maps `[at, at + len)` as a view of `section` from `offset`, as
    /// [`title_memory_view`] does, without telling the write guards.
    fn map(at: usize, len: usize, section: usize, offset: u64) {
        let mut v = views();
        if let Some(old) = v.views.insert(at, (len, section, offset)) {
            v.index(at, old, false);
        }
        v.index(at, (len, section, offset), true);
    }

    /// What [`aliases_of_range`] gives, as the blocks' own answers would.
    fn by_block(at: usize, len: usize, fewer_than: usize) -> Vec<usize> {
        (at / ALIAS_BLOCK..(at + len).div_ceil(ALIAS_BLOCK))
            .flat_map(|b| {
                let aliases = aliases_of_block(b * ALIAS_BLOCK);
                if aliases.len() < fewer_than {
                    aliases
                } else {
                    Vec::new()
                }
            })
            .collect()
    }

    fn by_range(at: usize, len: usize, fewer_than: usize) -> Vec<usize> {
        let mut out = Vec::new();
        aliases_of_range(at, len, fewer_than, |a| out.push(a));
        out
    }

    #[test]
    fn a_range_gives_what_its_blocks_give() {
        let (section, base) = (0x5ec7_1001, 0x7400_0000_0000);
        let b = ALIAS_BLOCK;
        // Two views of 8 blocks, the second an alias of the first's last 4
        // and 4 blocks of their own; a third view at an unaligned address;
        // and a hole between the views.
        map(base, 8 * b, section, 0);
        map(base + 16 * b, 8 * b, section, 4 * b as u64);
        map(base + 30 * b + 0x1000, 2 * b, section, 0);
        // A block shown at 5 other addresses: listed under 6, not under 5.
        for i in 0..5 {
            map(base + (40 + i) * b, b, section, 2 * b as u64);
        }
        for (at, len) in [
            (base, 8 * b),
            (base + 16 * b, 8 * b),
            (base + 4 * b + 0x10, 20 * b),
            (base, 46 * b),
            (base + 29 * b, 3 * b),
        ] {
            for fewer_than in [5, 6, 64] {
                assert_eq!(
                    by_range(at, len, fewer_than),
                    by_block(at, len, fewer_than),
                    "at {at:#x} len {len:#x} under {fewer_than}"
                );
            }
        }
        // The second view's first 4 blocks show the first view's last 4.
        assert_eq!(
            by_range(base + 16 * b, 4 * b, 64),
            (4..8).map(|i| base + i * b).collect::<Vec<_>>()
        );
    }

    #[test]
    fn a_range_no_view_holds_has_no_aliases() {
        assert!(by_range(0x7500_0000_0000, 8 * ALIAS_BLOCK, 64).is_empty());
    }

    /// Not a check: how long the views of a frame reset take to look up, by
    /// block and by range (`cargo test --release -p larp-gpu -- --ignored
    /// --nocapture titleviews`). The shape measured in game: about 28,000
    /// views, most of 5 to 33 or more blocks, most blocks shown at a few
    /// other addresses.
    #[test]
    #[ignore]
    fn time_a_frame_reset_of_views() {
        let (section, base) = (0x5ec7_1002, 0x7600_0000_0000);
        let b = ALIAS_BLOCK;
        let (views_n, blocks, shown_at) = (28_000usize, 24usize, 4usize);
        let mut ranges = Vec::new();
        for i in 0..views_n {
            let at = base + i * (blocks + 1) * b;
            // Every `shown_at` views show the same bytes.
            map(
                at,
                blocks * b,
                section,
                ((i / shown_at) * blocks * b) as u64,
            );
            ranges.push(at);
        }
        let t = std::time::Instant::now();
        let mut n = 0;
        for &at in &ranges {
            n += by_block(at, blocks * b, 64).len();
        }
        let old = t.elapsed();
        let t = std::time::Instant::now();
        let mut m = 0;
        for &at in &ranges {
            aliases_of_range(at, blocks * b, 64, |_| m += 1);
        }
        let new = t.elapsed();
        assert_eq!(n, m);
        println!(
            "{views_n} views of {blocks} blocks, each shown at {shown_at} addresses: by block {old:?}, by range {new:?} ({n} aliases)"
        );
    }
}
