//! `ir::build` on scalar register codes past the machine's (128 and up).
//!
//! An 8-bit VALU field that names a scalar destination (`v_readlane_b32`,
//! `v_readfirstlane_b32`, a VOP3 compare) can encode codes 128-255, which
//! are not registers; the IR uses those codes for scalars the compiler
//! parked in VGPR lanes. A program that encodes one is refused, and the
//! parked codes still work. The disassembler names every code from 127 up
//! `exec_hi`, so the listings below do not tell those codes apart.

use larp_shader::ShaderError;
use larp_shader::gfx10;
use larp_shader::ir::{self, PARKED, Reg};

const S_ENDPGM: u32 = 0xBF81_0000;
const S_MOV_B64: u32 = 4;
const V_READFIRSTLANE_B32: u32 = 0x02;
/// VOP3 opcodes 0x180-0x1FF are the VOP1 ones.
const VOP3_READFIRSTLANE_B32: u32 = 0x180 + V_READFIRSTLANE_B32;
const V_CMP_EQ_U32: u32 = 0xC2;
const V_READLANE_B32: u32 = 0x360;
const V_WRITELANE_B32: u32 = 0x361;
const S_LOAD_DWORDX4: u32 = 2;
const S_LOAD_DWORDX8: u32 = 3;
const S_LOAD_DWORDX16: u32 = 4;
/// Operand code of `null`.
const NULL: u32 = 125;
/// Operand code of the inline constant 0 (1-64 follow it).
const ZERO: u32 = 128;

/// Operand code of VGPR `n`.
const fn v(n: u32) -> u32 {
    256 + n
}

/// VOP3: opcode at bit 16, `vdst` in bits 7:0; `src1` at bit 9 and `src0`
/// in bits 8:0 of the second word.
fn vop3(opcode: u32, vdst: u32, src0: u32, src1: u32) -> [u32; 2] {
    [0xD400_0000 | opcode << 16 | vdst, src1 << 9 | src0]
}

/// `v_readlane_b32 s<vdst>, <src0>, <lane>`.
fn readlane(vdst: u32, src0: u32, lane: u32) -> [u32; 2] {
    vop3(V_READLANE_B32, vdst, src0, ZERO + lane)
}

/// `v_writelane_b32 v<vdst>, s<src0>, <lane>`.
fn writelane(vdst: u32, src0: u32, lane: u32) -> [u32; 2] {
    vop3(V_WRITELANE_B32, vdst, src0, ZERO + lane)
}

/// VOP3 `v_cmp_eq_u32 s[<vdst>:...], v0, v2`.
fn cmp_eq(vdst: u32) -> [u32; 2] {
    vop3(V_CMP_EQ_U32, vdst, v(0), v(2))
}

/// VOP1 `v_readfirstlane_b32 s<vdst>, v0`: `vdst` at bit 17, opcode at bit
/// 9, `src0` in bits 8:0.
fn readfirstlane(vdst: u32) -> u32 {
    0x7E00_0000 | vdst << 17 | V_READFIRSTLANE_B32 << 9 | v(0)
}

/// SOP1 `s_mov_b64 s[<sdst>:...], s[0:1]`: `sdst` at bit 16, opcode at bit 8,
/// `ssrc0` in bits 7:0.
fn s_mov_b64(sdst: u32) -> u32 {
    0xBE80_0000 | sdst << 16 | S_MOV_B64 << 8
}

/// SMEM `s_load_dword<x n> s[sdata:...], s[0:1], null`: opcode at bit 18,
/// `sdata` at bit 6, `sbase` (s0) in bits 5:0; `soffset` at bit 25 of the
/// second word.
fn s_load(opcode: u32, sdata: u32) -> [u32; 2] {
    [0xF400_0000 | opcode << 18 | sdata << 6, NULL << 25]
}

/// `words` then `s_endpgm`, checked to decode as `listing`, through `ir::build`.
fn build(
    words: &[u32],
    listing: &[impl AsRef<str>],
    wave64: bool,
) -> Result<ir::Program, ShaderError> {
    let code: Vec<u8> = words
        .iter()
        .chain(&[S_ENDPGM])
        .flat_map(|w| w.to_le_bytes())
        .collect();
    let text: Vec<String> = gfx10::decode(&code)
        .unwrap()
        .iter()
        .map(|i| i.text(wave64))
        .collect();
    let mut want: Vec<&str> = listing.iter().map(AsRef::as_ref).collect();
    want.push("s_endpgm");
    assert_eq!(text, want);
    ir::build(&code, wave64, 8)
}

/// Refused at the instruction at byte `at`.
fn refused_at(at: usize, result: Result<ir::Program, ShaderError>) {
    match result {
        Err(ShaderError::Isa { offset, reason }) if offset == at => {
            assert_eq!(reason, "register range out of bounds");
        }
        other => panic!("expected the instruction at {at} refused, got {other:?}"),
    }
}

fn refused(result: Result<ir::Program, ShaderError>) {
    refused_at(0, result);
}

/// Every scalar register the built program reads or writes, in order.
fn scalars(p: &ir::Program) -> Vec<u8> {
    let mut codes: Vec<u8> = p
        .blocks
        .iter()
        .flat_map(|b| &b.insts)
        .flat_map(|i| i.reads.iter().chain(&i.writes))
        .filter_map(|r| match r.0 {
            Reg::S(c) => Some(c),
            _ => None,
        })
        .collect();
    codes.sort_unstable();
    codes.dedup();
    codes
}

#[test]
fn readlane_into_a_code_past_the_machines_is_refused() {
    refused(build(
        &readlane(200, v(0), 0),
        &["v_readlane_b32 exec_hi, v0, 0"],
        true,
    ));
}

#[test]
fn compare_into_codes_past_the_machines_is_refused_beside_a_lane_move() {
    // The lane move makes the IR look for parked scalars before it reads the
    // compare.
    let words = [writelane(1, 0, 0), cmp_eq(254)].concat();
    let listing = ["v_writelane_b32 v1, s0, 0", "v_cmp_eq_u32 exec_hi, v0, v2"];
    refused_at(8, build(&words, &listing, true));
}

#[test]
fn readlane_into_the_last_code_is_refused() {
    refused(build(
        &readlane(255, v(0), 0),
        &["v_readlane_b32 exec_hi, v0, 0"],
        true,
    ));
}

#[test]
fn vop3_readfirstlane_into_a_code_past_the_machines_is_refused() {
    refused(build(
        &vop3(VOP3_READFIRSTLANE_B32, 200, v(0), 0),
        &["v_readfirstlane_b32 exec_hi, v0"],
        true,
    ));
}

#[test]
fn compare_into_codes_past_the_machines_is_refused_alone() {
    refused(build(&cmp_eq(200), &["v_cmp_eq_u32 exec_hi, v0, v2"], true));
}

#[test]
fn readfirstlane_into_a_code_past_the_machines_is_refused() {
    refused(build(
        &[readfirstlane(200)],
        &["v_readfirstlane_b32 exec_hi, v0"],
        true,
    ));
}

#[test]
fn readlane_keeps_the_last_machine_code_and_refuses_the_next() {
    let listing = ["v_readlane_b32 exec_hi, v0, 0"];
    let p = build(&readlane(127, v(0), 0), &listing, true).unwrap();
    assert!(scalars(&p).contains(&127));
    refused(build(&readlane(128, v(0), 0), &listing, true));
}

#[test]
fn readfirstlane_keeps_the_last_machine_code_and_refuses_the_next() {
    let listing = ["v_readfirstlane_b32 exec_hi, v0"];
    let p = build(&[readfirstlane(127)], &listing, false).unwrap();
    assert!(scalars(&p).contains(&127));
    refused(build(&[readfirstlane(128)], &listing, false));
}

#[test]
fn wave32_compare_keeps_the_last_machine_code_and_refuses_the_next() {
    // A wave32 mask is one code.
    let listing = ["v_cmp_eq_u32 exec_hi, v0, v2"];
    let p = build(&cmp_eq(127), &listing, false).unwrap();
    assert!(scalars(&p).contains(&127));
    refused(build(&cmp_eq(128), &listing, false));
}

#[test]
fn wave64_compare_keeps_the_last_machine_codes_and_refuses_the_next() {
    // A wave64 mask is two codes: from 126 it ends at 127.
    let p = build(&cmp_eq(126), &["v_cmp_eq_u32 exec, v0, v2"], true).unwrap();
    assert!(scalars(&p).contains(&127));
    refused(build(&cmp_eq(127), &["v_cmp_eq_u32 exec_hi, v0, v2"], true));
}

#[test]
fn scalar_alu_keeps_the_last_machine_codes_and_refuses_a_range_past_them() {
    // Parked codes are allowed in scalar ALU instructions, but a machine
    // operand there still ends within the machine's codes.
    let listing = ["s_mov_b64 exec, s[0:1]"];
    let p = build(&[s_mov_b64(126)], &listing, false).unwrap();
    assert!(scalars(&p).contains(&127));
    refused(build(
        &[s_mov_b64(127)],
        &["s_mov_b64 exec_hi, s[0:1]"],
        false,
    ));
}

#[test]
fn scalar_alu_range_past_the_machines_codes_is_refused_beside_a_lane_move() {
    let words = [&[s_mov_b64(127)][..], &writelane(1, 0, 0)].concat();
    let listing = ["s_mov_b64 exec_hi, s[0:1]", "v_writelane_b32 v1, s0, 0"];
    refused(build(&words, &listing, false));
}

/// Loads that name every SGPR, VCC and trap temporary (s0-s111 holds VCC and
/// ttmp0-3, then ttmp4-11 and ttmp12-15), so that scalars parked after them
/// get the codes from `PARKED` up; with their listing.
fn every_machine_code() -> (Vec<u32>, Vec<String>) {
    let mut words = Vec::new();
    let mut listing = Vec::new();
    for sdata in (0..112).step_by(16) {
        words.extend(s_load(S_LOAD_DWORDX16, sdata));
        listing.push(format!(
            "s_load_dwordx16 s[{sdata}:{}], s[0:1], null",
            sdata + 15
        ));
    }
    words.extend(s_load(S_LOAD_DWORDX8, 112));
    words.extend(s_load(S_LOAD_DWORDX4, 120));
    listing.push("s_load_dwordx8 ttmp[4:11], s[0:1], null".into());
    listing.push("s_load_dwordx4 ttmp[12:15], s[0:1], null".into());
    (words, listing)
}

#[test]
fn a_scalar_parked_past_the_machines_codes_is_kept() {
    let (mut words, mut listing) = every_machine_code();
    words.extend(writelane(1, 0, 0));
    words.extend(readlane(0, v(1), 0));
    listing.push("v_writelane_b32 v1, s0, 0".into());
    listing.push("v_readlane_b32 s0, v1, 0".into());
    let p = build(&words, &listing, false).unwrap();
    assert_eq!(scalars(&p).last(), Some(&PARKED));
}

#[test]
fn a_scalar_pair_parked_past_the_machines_codes_is_kept() {
    // Two neighbouring lanes saved and restored together are one wave64
    // pair, moved by one instruction into two codes.
    let (mut words, mut listing) = every_machine_code();
    words.extend(writelane(1, 0, 0));
    words.extend(writelane(1, 1, 1));
    words.extend(readlane(0, v(1), 0));
    words.extend(readlane(1, v(1), 1));
    listing.push("v_writelane_b32 v1, s0, 0".into());
    listing.push("v_writelane_b32 v1, s1, 1".into());
    listing.push("v_readlane_b32 s0, v1, 0".into());
    listing.push("v_readlane_b32 s1, v1, 1".into());
    let p = build(&words, &listing, true).unwrap();
    let pair = [Reg::S(PARKED), Reg::S(PARKED + 1)];
    let moves = p
        .blocks
        .iter()
        .flat_map(|b| &b.insts)
        .filter(|i| {
            let regs: Vec<Reg> = i.writes.iter().chain(&i.reads).map(|r| r.0).collect();
            pair.iter().all(|r| regs.contains(r))
        })
        .count();
    assert_eq!(moves, 2, "the save and the restore each move the pair");
}

#[test]
fn scalars_parked_up_to_the_last_code_are_kept() {
    // 64 lanes of v1 and 63 of v2 (a wave64 program) take every code from
    // `PARKED` to 254, the last one the IR parks in; saves of one register
    // make no pairs.
    let (mut words, mut listing) = every_machine_code();
    let slots: Vec<(u32, u32)> = (0..64)
        .map(|lane| (1, lane))
        .chain((0..63).map(|lane| (2, lane)))
        .collect();
    for &(n, lane) in &slots {
        words.extend(writelane(n, 0, lane));
        listing.push(format!("v_writelane_b32 v{n}, s0, {lane}"));
    }
    for &(n, lane) in &slots {
        words.extend(readlane(0, v(n), lane));
        listing.push(format!("v_readlane_b32 s0, v{n}, {lane}"));
    }
    let p = build(&words, &listing, true).unwrap();
    let parked: Vec<u8> = scalars(&p).into_iter().filter(|&c| c >= PARKED).collect();
    assert_eq!(parked, (PARKED..=254).collect::<Vec<u8>>());
}
