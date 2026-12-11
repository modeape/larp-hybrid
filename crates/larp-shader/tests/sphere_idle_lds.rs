const IDLE_LDS_READS: &[u64] = include!("../src/emit/by_hash/idle_lds_reads.rs");

#[test]
fn static_sphere_guards_lds_reads_in_inactive_lanes() {
    assert!(IDLE_LDS_READS.contains(&0x06cf47dbd76827cd));
}
