//! SCC of the signed scalar adds (`s_add_i32`, `s_sub_i32`, `s_addk_i32`):
//! the signed overflow of the operation (GFX10 ISA), which a later
//! instruction may read like any other SCC.

#[path = "page_boundaries/page_boundary_input.rs"]
mod page_boundary_input;
use page_boundary_input::boundary_container;

const NULL: u32 = 125;

fn sop2(opcode: u32, dst: u32, src0: u32, src1: u32) -> u32 {
    0x8000_0000 | opcode << 23 | dst << 16 | src1 << 8 | src0
}

fn sopk(opcode: u32, dst: u32, imm: u16) -> u32 {
    0xB000_0000 | opcode << 23 | dst << 16 | u32::from(imm)
}

fn v_mov(dst: u32, src: u32) -> u32 {
    0x7E00_0200 | dst << 17 | src
}

/// A compute program that makes SCC with `make`, picks 1 or 0 by it
/// (`s_cselect_b32`) and stores the pick at the address in s[2:3].
fn program(make: &[u32]) -> Vec<u8> {
    const S_CSELECT_B32: u32 = 0x0a;
    let mut code = make.to_vec();
    // 129: the inline constant 1, 128: 0.
    code.push(sop2(S_CSELECT_B32, 5, 129, 128));
    code.extend([v_mov(0, 2), v_mov(1, 3), v_mov(2, 5)]);
    // global_store_dword v[0:1], v2, off
    code.extend([0xDC00_8000 | 0x1C << 18, NULL << 16 | 2 << 8]);
    code.push(0xBF81_0000); // s_endpgm
    boundary_container(&code, 3, 4 << 1, [1, 1, 1])
}

fn assert_translates(what: &str, make: &[u32]) {
    if let Err(e) = larp_shader::emit::translate(&program(make)) {
        panic!("{what} followed by a read of its SCC: {e}");
    }
}

#[test]
fn signed_scalar_add_sets_scc() {
    const S_ADD_I32: u32 = 0x02;
    assert_translates("s_add_i32", &[sop2(S_ADD_I32, 4, 0, 1)]);
}

#[test]
fn signed_scalar_sub_sets_scc() {
    const S_SUB_I32: u32 = 0x03;
    assert_translates("s_sub_i32", &[sop2(S_SUB_I32, 4, 0, 1)]);
}

#[test]
fn signed_scalar_addk_sets_scc() {
    const S_MOV_B32: u32 = 0xBE80_0300;
    const S_ADDK_I32: u32 = 0x0f;
    assert_translates(
        "s_addk_i32",
        &[S_MOV_B32 | 4 << 16, sopk(S_ADDK_I32, 4, 0x8000)],
    );
}

/// The emitted test, `((a ^ r) & (b ^ r)) < 0` for an add and
/// `((a ^ b) & (a ^ r)) < 0` for a subtraction (`r` the wrapped result),
/// against Rust's own overflow on the values around the edges.
#[test]
fn overflow_rule_matches_wrapping_arithmetic() {
    let edges = [
        0,
        1,
        2,
        -1,
        -2,
        i32::MAX,
        i32::MAX - 1,
        i32::MIN,
        i32::MIN + 1,
        0x4000_0000,
        -0x4000_0000,
        -0x8000,
        0x7FFF,
    ];
    for a in edges {
        for b in edges {
            let r = a.wrapping_add(b);
            assert_eq!(
                (a ^ r) & (b ^ r) < 0,
                a.checked_add(b).is_none(),
                "{a} + {b}"
            );
            let r = a.wrapping_sub(b);
            assert_eq!(
                (a ^ b) & (a ^ r) < 0,
                a.checked_sub(b).is_none(),
                "{a} - {b}"
            );
        }
    }
}
