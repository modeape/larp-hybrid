//! Entries of `by_hash::IDLE_LDS_READS` that were added for captured LDS faults. The list file
//! is data only (not part of the translator's identity), so checking it here keeps the cache
//! entries of every other program as they are.

const IDLE_LDS_READS: &[u64] = include!("../src/emit/by_hash/idle_lds_reads.rs");

#[test]
fn cull_water_patches_calming_info_uses_idle_lds_guard() {
    assert!(IDLE_LDS_READS.contains(&0xcbf9b65f2249ba96));
}

#[test]
fn plane_shot_uses_idle_lds_guard() {
    assert!(IDLE_LDS_READS.contains(&0xbad01f53f53248e5));
}
