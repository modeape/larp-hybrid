//! Structural auto-discovery for uncatalogued RDNA2 RT traversal walks (D3D12 inline ray
//! tracing without an any-hit candidate body).
//!
//! When a wave32 program is not in `sites::TABLE` and contains `image_bvh64_intersect_ray`
//! or `image_bvh_intersect_ray`, [`discover`] structurally extracts each query walk and
//! feeds it through `sites.rs`'s full verification pipeline (`check_site`, `meanings_check`,
//! `exec_kept`, `lane_checks`, `memory_check`, `pointer_uses`, `loops_kept`). Any dynamic,
//! ambiguous, cross-lane, side-effecting, or candidate-body walk is rejected cleanly so
//! `sites::substituted` falls back to software BVH.

use std::collections::{BTreeMap, BTreeSet, HashMap, HashSet};

use crate::gfx10::{Fields, Operand};
use crate::ir::{EXEC, Inst, Program, Reg, Value};
use crate::native::RootType;

use super::{
    ACCEPT_FIRST_HIT_AND_END_SEARCH, CULL_BACK_FACING_TRIANGLES, CULL_FRONT_FACING_TRIANGLES,
    CULL_NON_OPAQUE, FORCE_OPAQUE, Meaning, SiteData, Tmin, constant, data_sources, exec_kept,
    follow, old_reads, regs_of, view_words,
};

/// Whether `p` contains any hardware BVH intersection instruction worth scanning.
pub(super) fn should_scan(p: &Program) -> bool {
    p.blocks
        .iter()
        .flat_map(|b| b.insts.iter())
        .any(|i| is_bvh_test(i.name()))
}

fn is_bvh_test(name: &str) -> bool {
    matches!(
        name,
        "image_bvh64_intersect_ray" | "image_bvh_intersect_ray"
    )
}

/// Discovers all non-overlapping committed-hit RT traversal walks in `p`.
pub(super) fn discover(
    native: &crate::NativeProgram,
    p: &Program,
) -> Result<Vec<SiteData>, String> {
    let cfg = CfgInfo::build(p);
    let mut bvh_sites: Vec<(usize, usize, usize)> = Vec::new();
    for &b in &cfg.rpo {
        for (i, inst) in p.blocks[b].insts.iter().enumerate() {
            if is_bvh_test(inst.name()) {
                bvh_sites.push((b, i, inst.machine.offset));
            }
        }
    }
    if bvh_sites.is_empty() {
        return Err("no BVH node test found".into());
    }

    let mut scalar_views: Option<HashSet<usize>> = None;
    let mut walks: Vec<DiscoveredWalk> = Vec::new();
    let mut covered_tests: HashSet<usize> = HashSet::new();

    for &(b_test, _, off_test) in &bvh_sites {
        if covered_tests.contains(&off_test) {
            continue;
        }
        let walk = find_walk_for_test(native, p, &cfg, &mut scalar_views, &walks, b_test)?;
        for t in &walk.test_offsets {
            covered_tests.insert(*t);
        }
        walks.push(walk);
    }

    // Ensure every BVH instruction in reachable blocks belongs to one discovered walk.
    let inside_any: Vec<bool> = (0..p.blocks.len())
        .map(|b| walks.iter().any(|w| w.w[b]))
        .collect();
    for &(b, _, off) in &bvh_sites {
        if !inside_any[b] {
            return Err(format!(
                "BVH test at {off:#x} lies outside discovered walks"
            ));
        }
    }

    let roots_by_site = assign_roots(p, &cfg, &walks, &inside_any)?;

    let sites = walks
        .into_iter()
        .enumerate()
        .map(|(k, w)| SiteData {
            entry: w.entry,
            exit: w.exit,
            test: w.test,
            bottom: w.bottom,
            ray: w.ray,
            view: w.view,
            roots: roots_by_site[k].clone(),
            flags: w.flags,
            mask: w.mask,
            tmin: w.tmin,
            outputs: w.outputs,
            loads: Vec::new(),
            body: None,
            pair: None,
        })
        .collect();
    Ok(sites)
}

struct DiscoveredWalk {
    e: usize,
    w: Vec<bool>,
    entry: usize,
    exit: usize,
    test: usize,
    bottom: Option<usize>,
    test_offsets: Vec<usize>,
    ray: [u8; 7],
    view: usize,
    flags: u32,
    mask: u32,
    tmin: Tmin,
    outputs: Vec<(u8, Meaning)>,
}

/// Reachability, dominators, and natural loops of `p`.
struct CfgInfo {
    rpo: Vec<usize>,
    rpo_idx: Vec<usize>,
    reachable: Vec<bool>,
    idom: Vec<usize>,
    /// Natural loops keyed by header block index: `(header, body_mask, size)`.
    loops: Vec<(usize, Vec<bool>, usize)>,
}

impl CfgInfo {
    fn build(p: &Program) -> Self {
        let n = p.blocks.len();
        let rpo = crate::ir::reverse_postorder(&p.blocks);
        let mut rpo_idx = vec![usize::MAX; n];
        let mut reachable = vec![false; n];
        for (pos, &b) in rpo.iter().enumerate() {
            rpo_idx[b] = pos;
            reachable[b] = true;
        }
        let mut idom = vec![usize::MAX; n];
        if let Some(&entry) = rpo.first() {
            idom[entry] = entry;
            let intersect = |mut a: usize, mut b: usize, idom: &[usize]| -> usize {
                while a != b {
                    while rpo_idx[a] > rpo_idx[b] {
                        a = idom[a];
                    }
                    while rpo_idx[b] > rpo_idx[a] {
                        b = idom[b];
                    }
                }
                a
            };
            let mut changed = true;
            while changed {
                changed = false;
                for &b in rpo.iter().skip(1) {
                    let mut new_idom = usize::MAX;
                    for &pred in &p.blocks[b].preds {
                        if reachable[pred] && idom[pred] != usize::MAX {
                            new_idom = if new_idom == usize::MAX {
                                pred
                            } else {
                                intersect(pred, new_idom, &idom)
                            };
                        }
                    }
                    if new_idom != usize::MAX && idom[b] != new_idom {
                        idom[b] = new_idom;
                        changed = true;
                    }
                }
            }
        }

        let mut by_header: BTreeMap<usize, Vec<bool>> = BTreeMap::new();
        for &u in &rpo {
            for h in p.blocks[u].exit.successors() {
                if !reachable[h] || !Self::dominates_raw(&idom, &rpo_idx, h, u) {
                    continue;
                }
                let body = by_header.entry(h).or_insert_with(|| vec![false; n]);
                body[h] = true;
                let mut stack = Vec::new();
                if !body[u] {
                    body[u] = true;
                    stack.push(u);
                }
                while let Some(cur) = stack.pop() {
                    for &pred in &p.blocks[cur].preds {
                        if reachable[pred] && !body[pred] {
                            body[pred] = true;
                            stack.push(pred);
                        }
                    }
                }
            }
        }
        let mut loops: Vec<(usize, Vec<bool>, usize)> = by_header
            .into_iter()
            .map(|(h, mask)| {
                let sz = mask.iter().filter(|&&x| x).count();
                (h, mask, sz)
            })
            .collect();
        loops.sort_by_key(|&(h, _, sz)| (sz, p.blocks[h].offset));
        Self {
            rpo,
            rpo_idx,
            reachable,
            idom,
            loops,
        }
    }

    fn dominates_raw(idom: &[usize], rpo_idx: &[usize], a: usize, mut b: usize) -> bool {
        if a == b {
            return true;
        }
        let target = rpo_idx[a];
        while b != usize::MAX && rpo_idx[b] > target {
            let next = idom[b];
            if next == b {
                break;
            }
            b = next;
        }
        b == a
    }

    fn dominates(&self, a: usize, b: usize) -> bool {
        self.reachable[a]
            && self.reachable[b]
            && Self::dominates_raw(&self.idom, &self.rpo_idx, a, b)
    }
}

/// Candidate `s_load_dwordx4` offsets that match fixed descriptor-table SRVs (when tracked).
fn collect_table_views(
    native: &crate::NativeProgram,
    p: &Program,
    res: Option<&crate::resource::Resources>,
) -> HashSet<usize> {
    let mut ok = HashSet::new();
    for (b, block) in p.blocks.iter().enumerate() {
        for (i, inst) in block.insts.iter().enumerate() {
            if inst.name() != "s_load_dwordx4" {
                continue;
            }
            if let Some(r) = res {
                if let Some(&(_, a)) = r.scalar.iter().find(|&&(site, _)| site == (b, i)) {
                    let valid = native.layout.get(a.param).is_some_and(|rp| {
                        rp.root == RootType::Table && a.dynamic.is_none() && a.offset % 32 == 0
                    });
                    if !valid {
                        continue;
                    }
                } else {
                    continue;
                }
            }
            ok.insert(inst.machine.offset);
        }
    }
    ok
}

fn find_walk_for_test(
    native: &crate::NativeProgram,
    p: &Program,
    cfg: &CfgInfo,
    table_views: &mut Option<HashSet<usize>>,
    existing: &[DiscoveredWalk],
    b_test: usize,
) -> Result<DiscoveredWalk, String> {
    let mut last_err = "no enclosing single-entry single-exit traversal loop".to_string();
    // Iterate from innermost loop to outermost so we pick the minimal complete Proceed walk
    // and never absorb an enclosing user ray-marching / bounce loop.
    for &(e, ref loop_mask, _) in cfg.loops.iter().filter(|(_, mask, _)| mask[b_test]) {
        if existing.iter().any(|w| w.w[e]) {
            continue;
        }
        // Exits of the natural loop body.
        let mut exits: Vec<usize> = Vec::new();
        for (u, _) in loop_mask.iter().enumerate().filter(|(_, in_l)| **in_l) {
            for s in p.blocks[u].exit.successors() {
                if !loop_mask[s] && !exits.contains(&s) {
                    exits.push(s);
                }
            }
        }
        if exits.len() != 1 {
            last_err = format!(
                "loop at {:#x}: {} exits (expected 1)",
                p.blocks[e].offset,
                exits.len()
            );
            continue;
        }
        let x = exits[0];
        let Some(w) = walk_mask_if_sese(p, cfg, e, x) else {
            last_err = format!(
                "loop at {:#x}: not single-entry/single-exit",
                p.blocks[e].offset
            );
            continue;
        };
        if existing
            .iter()
            .any(|prev| prev.w.iter().zip(&w).any(|(a, b)| *a && *b))
        {
            last_err = format!("loop at {:#x}: overlaps prior walk", p.blocks[e].offset);
            continue;
        }
        if !exec_kept(p, &w, e, x) {
            last_err = format!("loop at {:#x}: EXEC not kept at X", p.blocks[e].offset);
            continue;
        }
        if let Err(why) = check_walk_side_effects(p, &w) {
            last_err = format!("loop at {:#x}: {why}", p.blocks[e].offset);
            continue;
        }
        match analyze_walk(native, p, cfg, table_views, &w, e, x) {
            Ok(walk) => return Ok(walk),
            Err(why) => {
                last_err = format!("loop at {:#x}: {why}", p.blocks[e].offset);
            }
        }
    }
    Err(last_err)
}

/// Computes `W` (reachable from `e` without `x`) iff it is entered only at `e` and exited only to `x`.
fn walk_mask_if_sese(p: &Program, cfg: &CfgInfo, e: usize, x: usize) -> Option<Vec<bool>> {
    if !cfg.reachable[e] {
        return None;
    }
    let mut w = vec![false; p.blocks.len()];
    let mut work = vec![e];
    w[e] = true;
    let mut reaches_x = false;
    while let Some(b) = work.pop() {
        for s in p.blocks[b].exit.successors() {
            if s == x {
                reaches_x = true;
            } else if !w[s] {
                w[s] = true;
                work.push(s);
            }
        }
    }
    if !reaches_x {
        return None;
    }
    for (b, block) in p.blocks.iter().enumerate().filter(|(b, _)| w[*b]) {
        if b != e && block.preds.iter().any(|&q| !w[q] && cfg.reachable[q]) {
            return None;
        }
        if block.exit.successors().iter().any(|&s| !w[s] && s != x) {
            return None;
        }
    }
    if !p.blocks[e].preds.iter().any(|&q| !w[q] && cfg.reachable[q]) {
        return None;
    }
    Some(w)
}

fn check_walk_side_effects(p: &Program, w: &[bool]) -> Result<(), String> {
    for (_b, block) in p.blocks.iter().enumerate().filter(|(b, _)| w[*b]) {
        for inst in &block.insts {
            let name = inst.name();
            let memory = matches!(
                inst.fields,
                Fields::Smem { .. }
                    | Fields::Flat { .. }
                    | Fields::Buffer { .. }
                    | Fields::Image { .. }
            );
            if matches!(inst.fields, Fields::Exp { .. })
                || (memory && (name.contains("store") || name.contains("atomic")))
                || name == "s_sendmsg"
            {
                return Err(format!(
                    "disallowed side effect {name} at {:#x}",
                    inst.machine.offset
                ));
            }
            if let Fields::Ds { gds, .. } = inst.fields {
                let plain = [
                    "ds_read",
                    "ds_write",
                    "ds_swizzle",
                    "ds_permute",
                    "ds_bpermute",
                ]
                .iter()
                .any(|pfx| name.starts_with(pfx));
                if gds || !(plain || name == "ds_wrxchg_rtn_b32") {
                    return Err(format!(
                        "disallowed LDS operation {name} at {:#x}",
                        inst.machine.offset
                    ));
                }
            }
        }
    }
    Ok(())
}

fn leaf_has_rcp(p: &Program, w: &[bool], leaf: &Inst) -> bool {
    let Fields::Image { data, .. } = &leaf.fields else {
        return false;
    };
    let dregs = regs_of(data);
    let Some(&r_den) = dregs.get(1) else {
        return false;
    };
    let Some(val_den) = leaf.write(r_den) else {
        return false;
    };
    p.blocks
        .iter()
        .enumerate()
        .filter(|(b, _)| w[*b])
        .flat_map(|(_, blk)| blk.insts.iter())
        .any(|inst| inst.name() == "v_rcp_f32" && inst.reads.iter().any(|(_, v)| *v == val_den))
}

fn analyze_walk(
    native: &crate::NativeProgram,
    p: &Program,
    cfg: &CfgInfo,
    table_views: &mut Option<HashSet<usize>>,
    w: &[bool],
    e: usize,
    x: usize,
) -> Result<DiscoveredWalk, String> {
    let mut bvh_insts: Vec<(usize, usize, &Inst)> = Vec::new();
    for (b, block) in p.blocks.iter().enumerate().filter(|(b, _)| w[*b]) {
        for (i, inst) in block.insts.iter().enumerate() {
            if is_bvh_test(inst.name()) {
                bvh_insts.push((b, i, inst));
            }
        }
    }

    let (test_idx, bottom_idx, test_inst, leaf_inst, ray, is_32bit, test_offsets) =
        match bvh_insts.as_slice() {
            [(b, i, inst)] if inst.name() == "image_bvh64_intersect_ray" => {
                let ray = bvh_ray_vgprs(inst, 2)?;
                (
                    (*b, *i),
                    None,
                    *inst,
                    *inst,
                    ray,
                    false,
                    vec![inst.machine.offset],
                )
            }
            [a, b]
                if a.2.name() == "image_bvh_intersect_ray"
                    && b.2.name() == "image_bvh_intersect_ray" =>
            {
                let (top, bot) = match (leaf_has_rcp(p, w, a.2), leaf_has_rcp(p, w, b.2)) {
                    (false, true) => (*a, *b),
                    (true, false) => (*b, *a),
                    _ => return Err("ambiguous top vs bottom 32-bit BVH tests".into()),
                };
                let ray = bvh_ray_vgprs(top.2, 1)?;
                let _ = bvh_ray_vgprs(bot.2, 1)?;
                let offsets = vec![top.2.machine.offset, bot.2.machine.offset];
                (
                    (top.0, top.1),
                    Some((bot.0, bot.1)),
                    top.2,
                    bot.2,
                    ray,
                    true,
                    offsets,
                )
            }
            _ => return Err("walk does not match 1x image_bvh64 or 2x image_bvh".into()),
        };

    verify_ray_inputs_live_on_entry(p, cfg, w, e, test_idx, &ray)?;

    let (b_tri, tri_ctx) = analyze_triangle_leaf(p, cfg, w, leaf_inst, &ray)?;

    let inner_loop = find_inner_loop_and_cond(p, cfg, w, e, leaf_inst, b_tri)?;
    verify_no_ahs_wrapper(p, w, e, &inner_loop, b_tri, tri_ctx.opaque_cmp_offset)?;
    verify_inner_cond_transitions(p, cfg, w, &inner_loop, leaf_inst, b_tri)?;

    let (flags_tri, v_hit, has_t_commit) =
        extract_commit_and_flags(p, w, b_tri, &tri_ctx, &ray, &inner_loop)?;

    // Compute live-in after X once using fixed bitsets after wrapper and commit checks succeed.
    let live_x = live_in_after_x(p, cfg, x);
    for cond_r in [inner_loop.v_cond_outer, inner_loop.v_cond_inner] {
        if live_x.contains(Reg::V(cond_r)) {
            return Err(format!("internal loop state v{cond_r} is live after X"));
        }
    }

    // If `ray[0]` wasn't committed conditionally on hit and is live after X, we cannot
    // prove CommittedTOrEntry matches entry vs hit.
    let need_t = live_x.contains(Reg::V(ray[0]));
    if need_t && !has_t_commit {
        return Err("tmax is live after X without a triangle commit update".into());
    }

    // Defer `resource::track` until at least one candidate walk passes wrapper + commit checks.
    let views = table_views.get_or_insert_with(|| {
        let res = crate::resource::track(p, &native.layout, native.stage, None).ok();
        collect_table_views(native, p, res.as_ref())
    });
    let view = find_unique_view(p, cfg, views, w, test_inst, is_32bit)?;
    if let Some((bb, bi)) = bottom_idx
        && find_unique_view(p, cfg, views, w, &p.blocks[bb].insts[bi], true).is_ok()
    {
        return Err("ambiguous top vs bottom 32-bit BVH tests".into());
    }

    let cull_flags = extract_cull_flags(p, w, tri_ctx.val_den)?;
    let mask = extract_instance_mask(p, cfg, w)?;

    // Verify v_hit is written nowhere else inside W, and initialized to 0 before E.
    verify_hit_init_and_single_write(p, cfg, w, e, b_tri, v_hit)?;
    // Verify ray[0] (when used as CommittedTOrEntry or updated) isn't clobbered elsewhere in W.
    verify_tmax_only_written_at_commit(p, w, b_tri, ray[0])?;

    let mut outputs = vec![(v_hit, Meaning::Hit)];
    if need_t {
        outputs.push((ray[0], Meaning::CommittedTOrEntry));
    }

    Ok(DiscoveredWalk {
        e,
        w: w.to_vec(),
        entry: p.blocks[e].offset,
        exit: p.blocks[x].offset,
        test: test_inst.machine.offset,
        bottom: bottom_idx.map(|(bb, bi)| p.blocks[bb].insts[bi].machine.offset),
        test_offsets,
        ray,
        view,
        flags: flags_tri | cull_flags,
        mask,
        tmin: tri_ctx.tmin,
        outputs,
    })
}

fn bvh_ray_vgprs(inst: &Inst, node_dwords: usize) -> Result<[u8; 7], String> {
    let Fields::Image { addr, .. } = &inst.fields else {
        return Err("BVH test is not an image instruction".into());
    };
    let regs: Vec<u8> = addr
        .iter()
        .flat_map(regs_of)
        .filter_map(|r| match r {
            Reg::V(v) => Some(v),
            _ => None,
        })
        .collect();
    if regs.len() != node_dwords + 10 {
        return Err(format!("unexpected BVH address VGPR count {}", regs.len()));
    }
    let slice = &regs[node_dwords..node_dwords + 7];
    let mut ray = [0u8; 7];
    ray.copy_from_slice(slice);
    // `tmax` (`ray[0]`) is shortened on hit commit so it must not alias origin or direction.
    if ray[1..].contains(&ray[0]) {
        return Err("tmax aliases ray origin/direction".into());
    }
    Ok(ray)
}

fn find_unique_view(
    p: &Program,
    cfg: &CfgInfo,
    table_views: &HashSet<usize>,
    w: &[bool],
    test: &Inst,
    is_32bit: bool,
) -> Result<usize, String> {
    // Trace `test`'s node/descriptor inputs backwards inside `W` (through phis and ALU data
    // sources) once to collect all SSA values entering `W` from outside `W`, so forward `follow`
    // runs strictly on blocks outside `W`.
    let mut w_phi: HashMap<Value, &[Value]> = HashMap::new();
    let mut w_inst: HashMap<Value, &Inst> = HashMap::new();
    for (_b, block) in p.blocks.iter().enumerate().filter(|(b, _)| w[*b]) {
        for ph in &block.phis {
            w_phi.insert(ph.value, &ph.args);
        }
        for inst in &block.insts {
            for &(_, wv) in &inst.writes {
                w_inst.insert(wv, inst);
            }
        }
    }
    let mut work: Vec<Value> = match &test.fields {
        Fields::Image { addr, .. } if !is_32bit => addr
            .iter()
            .flat_map(regs_of)
            .take(2)
            .filter_map(|r| test.read(r))
            .collect(),
        Fields::Image { rsrc, .. } if is_32bit => regs_of(rsrc)
            .first()
            .and_then(|&r| test.read(r))
            .into_iter()
            .collect(),
        _ => Vec::new(),
    };
    let mut visited: HashSet<Value> = HashSet::new();
    let mut entry_seeds_outside_w: HashSet<Value> = HashSet::new();
    while let Some(v) = work.pop() {
        if !visited.insert(v) {
            continue;
        }
        if let Some(args) = w_phi.get(&v) {
            work.extend(args.iter().copied());
        } else if let Some(&inst) = w_inst.get(&v) {
            if let Some(data) = data_sources(inst) {
                for &(r, rv) in &inst.reads {
                    if data.contains(&r) {
                        work.push(rv);
                    }
                }
            }
        } else {
            entry_seeds_outside_w.insert(v);
        }
    }

    let mut matches = Vec::new();
    for &b in &cfg.rpo {
        if w[b] {
            continue;
        }
        for inst in &p.blocks[b].insts {
            if inst.name() != "s_load_dwordx4" || !table_views.contains(&inst.machine.offset) {
                continue;
            }
            let Ok(words) = view_words(p, inst.machine.offset) else {
                continue;
            };
            let mut from = words;
            while cfg
                .rpo
                .iter()
                .filter(|&&blk| !w[blk])
                .fold(false, |c, &blk| follow(&p.blocks[blk], &mut from) | c)
            {}
            if entry_seeds_outside_w.iter().any(|v| from.contains(v)) {
                matches.push(inst.machine.offset);
            }
        }
    }
    match matches.as_slice() {
        [v] => Ok(*v),
        [] => Err("no descriptor-table view load feeds node test".into()),
        _ => Err("multiple view loads feed node test".into()),
    }
}

fn cndmask_cond_reg(v: &crate::gfx10::Valu) -> Reg {
    match v.src.get(2) {
        Some(&Operand::Scalar { code, .. }) => Reg::S(code),
        _ => Reg::S(crate::ir::VCC),
    }
}

/// Checks whether `inst` (`v_cndmask_b32`) preserves `Reg::V(r)` whenever `loopCond != 4`
/// (`ResetRayData` on `TRAVERSE_STEP_RESULT_ITERATE_BACK_TO_TLAS`).
fn is_reset_cndmask_preserving_reg(
    w_sdef: &HashMap<Value, &Inst>,
    inst: &Inst,
    v: &crate::gfx10::Valu,
    r: u8,
) -> bool {
    if !plain_valu(v) || v.src.len() < 2 {
        return false;
    }
    let Some(mut mask_val) = inst.read(cndmask_cond_reg(v)) else {
        return false;
    };
    let mut neg = false;
    for _ in 0..4 {
        let Some(&def) = w_sdef.get(&mask_val) else {
            return false;
        };
        match def.name() {
            "s_mov_b32" => {
                let Fields::Sop { src, .. } = &def.fields else {
                    return false;
                };
                let Some(&Operand::Scalar { code, dwords: 1 }) = src.first() else {
                    return false;
                };
                let Some(prev) = def.read(Reg::S(code)) else {
                    return false;
                };
                mask_val = prev;
            }
            "s_not_b32" => {
                let Fields::Sop { src, .. } = &def.fields else {
                    return false;
                };
                let Some(&Operand::Scalar { code, dwords: 1 }) = src.first() else {
                    return false;
                };
                let Some(prev) = def.read(Reg::S(code)) else {
                    return false;
                };
                neg = !neg;
                mask_val = prev;
            }
            "s_xor_b32" => {
                let Fields::Sop { src, .. } = &def.fields else {
                    return false;
                };
                if src.len() != 2 {
                    return false;
                }
                let other = if constant(&src[0]) == Some(u32::MAX) {
                    &src[1]
                } else if constant(&src[1]) == Some(u32::MAX) {
                    &src[0]
                } else {
                    return false;
                };
                let Operand::Scalar { code, dwords: 1 } = *other else {
                    return false;
                };
                let Some(prev) = def.read(Reg::S(code)) else {
                    return false;
                };
                neg = !neg;
                mask_val = prev;
            }
            "v_cmp_eq_u32" | "v_cmp_ne_u32" => {
                let Fields::Valu(cv) = &def.fields else {
                    return false;
                };
                if !plain_valu(cv) || cv.src.len() != 2 {
                    return false;
                }
                let cmp_four = match (&cv.src[0], &cv.src[1]) {
                    (c, Operand::Vector { dwords: 1, .. })
                    | (Operand::Vector { dwords: 1, .. }, c) => constant(c) == Some(4),
                    _ => false,
                };
                if !cmp_four {
                    return false;
                }
                let is_eq_4 = (def.name() == "v_cmp_eq_u32") ^ neg;
                let this = Operand::Vector { reg: r, dwords: 1 };
                return if is_eq_4 {
                    v.src[0] == this
                } else {
                    v.src[1] == this
                };
            }
            _ => return false,
        }
    }
    false
}

/// Checks that on entry into `E` from outside `W`, each ray register read by `test_inst` traces
/// back along acyclic forward paths `E -> b_test` to `E`'s pre-entry incoming value (and is not
/// overwritten on any block dominating `b_test` before `test`).
fn verify_ray_inputs_live_on_entry(
    p: &Program,
    cfg: &CfgInfo,
    w: &[bool],
    e: usize,
    test_idx: (usize, usize),
    ray: &[u8; 7],
) -> Result<(), String> {
    let (b_test, i_test) = test_idx;
    let test_inst = &p.blocks[b_test].insts[i_test];

    let mut def_block: HashMap<Value, usize> = HashMap::new();
    let mut w_phi: HashMap<Value, (usize, &crate::ir::Phi)> = HashMap::new();
    let mut w_inst: HashMap<Value, (usize, &Inst)> = HashMap::new();
    let mut w_sdef: HashMap<Value, &Inst> = HashMap::new();

    for (b, block) in p.blocks.iter().enumerate() {
        for ph in &block.phis {
            def_block.insert(ph.value, b);
            if w[b] {
                w_phi.insert(ph.value, (b, ph));
            }
        }
        for inst in &block.insts {
            for &(wr, wv) in &inst.writes {
                def_block.insert(wv, b);
                if w[b] {
                    w_inst.insert(wv, (b, inst));
                    if matches!(wr, Reg::S(_)) {
                        w_sdef.insert(wv, inst);
                    }
                }
            }
        }
    }

    let has_outside_pred = p.blocks[e].preds.iter().any(|&q| !w[q] && cfg.reachable[q]);
    if !has_outside_pred {
        return Err("entry block E has no reachable predecessor outside W".into());
    }

    for &r in ray {
        let reg = Reg::V(r);
        let this_op = Operand::Vector { reg: r, dwords: 1 };

        // 1. No block in W dominating `b_test` may overwrite `v_r` before `test_inst` except via
        // an identity `v_mov_b32` or a `ResetRayData` `v_cndmask_b32` preserving `v_r` on `!= 4`.
        for (d, block) in p.blocks.iter().enumerate().filter(|(b, _)| w[*b]) {
            if !cfg.dominates(d, b_test) {
                continue;
            }
            let end = if d == b_test {
                i_test
            } else {
                block.insts.len()
            };
            for inst in &block.insts[..end] {
                if inst.write(reg).is_none() {
                    continue;
                }
                let ok = match (inst.name(), &inst.fields) {
                    ("v_mov_b32", Fields::Valu(vu)) => {
                        plain_valu(vu) && vu.src.first() == Some(&this_op)
                    }
                    ("v_cndmask_b32", Fields::Valu(vu)) => {
                        is_reset_cndmask_preserving_reg(&w_sdef, inst, vu, r)
                    }
                    _ => false,
                };
                if !ok {
                    return Err(format!(
                        "ray input v{r} overwritten before test at {:#x}",
                        inst.machine.offset
                    ));
                }
            }
        }

        // 2. Trace `test_inst`'s read of `v_r` backwards along acyclic entry paths `E -> b_test`
        // to `E`'s phi for `v_r` or a value dominating `E` from outside `W` / `p.inputs`.
        let start_val = test_inst
            .read(reg)
            .ok_or_else(|| format!("ray input v{r} not read at test"))?;
        let e_phi = p.blocks[e].phis.iter().find(|ph| ph.reg == reg);

        let mut stack = vec![start_val];
        let mut visited = HashSet::new();
        let mut reached_entry = false;
        while let Some(v) = stack.pop() {
            if !visited.insert(v) {
                continue;
            }
            if let Some(ph_e) = e_phi {
                if ph_e.value == v {
                    reached_entry = true;
                    break;
                }
            } else {
                let from_prog_input = p.inputs.iter().any(|&(ir_r, iv)| ir_r == reg && iv == v);
                let from_dom_outside = def_block
                    .get(&v)
                    .is_some_and(|&b_def| !w[b_def] && cfg.dominates(b_def, e));
                if from_prog_input || from_dom_outside {
                    reached_entry = true;
                    break;
                }
            }

            if let Some(&(b_ph, ph)) = w_phi.get(&v) {
                if b_ph == e {
                    continue;
                }
                for (&pred, &arg) in p.blocks[b_ph].preds.iter().zip(&ph.args) {
                    if w[pred] && cfg.reachable[pred] && !cfg.dominates(b_ph, pred) {
                        stack.push(arg);
                    }
                }
            } else if let Some(&(_b_i, inst)) = w_inst.get(&v) {
                match (inst.name(), &inst.fields) {
                    ("v_mov_b32", Fields::Valu(vu))
                        if plain_valu(vu) && vu.src.first() == Some(&this_op) =>
                    {
                        if let Some(prev) = inst.read(reg) {
                            stack.push(prev);
                        }
                    }
                    ("v_cndmask_b32", Fields::Valu(vu))
                        if is_reset_cndmask_preserving_reg(&w_sdef, inst, vu, r) =>
                    {
                        if let Some(prev) = inst.read(reg) {
                            stack.push(prev);
                        }
                    }
                    _ => {}
                }
            }
        }

        if !reached_entry {
            return Err(format!(
                "ray input v{r} at test does not trace back to entry E"
            ));
        }
    }
    Ok(())
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
enum OpaqueMode {
    ForceOpaque,
    CullNonOpaque,
    DynamicNonOpaqueCandidate,
}

struct TriangleCtx {
    val_den: Value,
    val_hit_t: Value,
    tmin: Tmin,
    tmin_cmp_val: Value,
    tmin_polarity: i8,
    opaque: OpaqueMode,
    opaque_cmp_offset: Option<usize>,
}

fn inline_f32(c: u8) -> Option<f32> {
    match c {
        128 => Some(0.0),
        240..=248 => Some(
            [
                0.5_f32,
                -0.5,
                1.0,
                -1.0,
                2.0,
                -2.0,
                4.0,
                -4.0,
                1.0 / std::f32::consts::TAU,
            ][usize::from(c - 240)],
        ),
        _ => None,
    }
}

fn plain_valu(v: &crate::gfx10::Valu) -> bool {
    v.abs == 0
        && v.neg == 0
        && v.opsel == 0
        && !v.clamp
        && v.omod == 0
        && v.sdwa.is_none()
        && v.dpp.is_none()
}

fn analyze_triangle_leaf(
    p: &Program,
    cfg: &CfgInfo,
    w: &[bool],
    leaf: &Inst,
    ray: &[u8; 7],
) -> Result<(usize, TriangleCtx), String> {
    let Fields::Image { data, .. } = &leaf.fields else {
        return Err("leaf test is not an image instruction".into());
    };
    let dregs: Vec<Reg> = regs_of(data);
    if dregs.len() != 4 {
        return Err("leaf test does not write 4 dwords".into());
    }
    let val_num = leaf.write(dregs[0]).ok_or("missing leaf t_num write")?;
    let val_den = leaf.write(dregs[1]).ok_or("missing leaf t_den write")?;

    // Find unique v_rcp_f32 on val_den in W.
    let mut rcps = Vec::new();
    for (b, block) in p.blocks.iter().enumerate().filter(|(b, _)| w[*b]) {
        for (i, inst) in block.insts.iter().enumerate() {
            if inst.name() == "v_rcp_f32"
                && inst.reads.iter().any(|(_, v)| *v == val_den)
                && let [(_, wv)] = inst.writes[..]
            {
                rcps.push((b, i, wv));
            }
        }
    }
    let [(b_rcp, i_rcp, val_rcp)] = rcps.as_slice() else {
        return Err("ambiguous or missing v_rcp_f32 for hitT".into());
    };

    // Find unique v_mul_legacy_f32 / v_mul_f32 combining val_rcp and val_num in W.
    let mut muls = Vec::new();
    for (b, block) in p.blocks.iter().enumerate().filter(|(b, _)| w[*b]) {
        for inst in &block.insts {
            if matches!(inst.name(), "v_mul_legacy_f32" | "v_mul_f32")
                && let Fields::Valu(v) = &inst.fields
                && plain_valu(v)
                && inst.reads.iter().any(|(_, val)| *val == *val_rcp)
                && inst.reads.iter().any(|(_, val)| *val == val_num)
                && let [(_, wv)] = inst.writes[..]
            {
                muls.push((b, wv));
            }
        }
    }
    let [(b_tri, val_hit_t)] = muls.as_slice() else {
        return Err("ambiguous or missing hitT multiply".into());
    };

    let insts = &p.blocks[*b_tri].insts;

    // Inspect all f32 compares on val_hit_t in b_tri.
    let mut saw_tmax = false;
    let mut tmin_cmp: Option<(usize, Operand, i8, Value)> = None;
    let walk_writes = |r: Reg| {
        p.blocks
            .iter()
            .enumerate()
            .filter(|(b, _)| w[*b])
            .flat_map(|(_, blk)| blk.insts.iter())
            .any(|i| i.write(r).is_some())
    };

    for inst in insts {
        let name = inst.name();
        if !name.starts_with("v_cmp_") || !name.ends_with("_f32") {
            continue;
        }
        if !inst.reads.iter().any(|(_, v)| *v == *val_hit_t) {
            continue;
        }
        let Fields::Valu(v) = &inst.fields else {
            continue;
        };
        if !plain_valu(v) || v.src.len() != 2 {
            return Err(format!(
                "modified or non-binary f32 compare {name} at {:#x}",
                inst.machine.offset
            ));
        }
        let op0_is_t = match v.src[0] {
            Operand::Vector { reg, dwords: 1 } => inst.read(Reg::V(reg)) == Some(*val_hit_t),
            _ => false,
        };
        let op1_is_t = match v.src[1] {
            Operand::Vector { reg, dwords: 1 } => inst.read(Reg::V(reg)) == Some(*val_hit_t),
            _ => false,
        };
        let other = match (op0_is_t, op1_is_t) {
            (true, false) => v.src[1],
            (false, true) => v.src[0],
            _ => continue,
        };
        // +1 if compare output == 1 means `hitT >= bound`, -1 if `hitT < bound`.
        let polarity = match (name, op0_is_t) {
            ("v_cmp_ge_f32" | "v_cmp_gt_f32" | "v_cmp_nlt_f32" | "v_cmp_nle_f32", true)
            | ("v_cmp_le_f32" | "v_cmp_lt_f32" | "v_cmp_ngt_f32" | "v_cmp_nge_f32", false) => 1,
            ("v_cmp_lt_f32" | "v_cmp_le_f32" | "v_cmp_nge_f32" | "v_cmp_ngt_f32", true)
            | ("v_cmp_gt_f32" | "v_cmp_ge_f32" | "v_cmp_nle_f32" | "v_cmp_nlt_f32", false) => -1,
            _ => return Err(format!("unexpected f32 compare {name} on hitT")),
        };
        if matches!(other, Operand::Vector { reg, dwords: 1 } if reg == ray[0]) {
            saw_tmax = true;
            continue;
        }
        if tmin_cmp.is_some() {
            return Err("multiple tmin comparisons on hitT".into());
        }
        let [(_, cmp_val)] = inst.writes[..] else {
            return Err("unexpected tmin compare write arity".into());
        };
        tmin_cmp = Some((inst.machine.offset, other, polarity, cmp_val));
    }

    if !saw_tmax {
        return Err("missing tmax comparison on hitT".into());
    }
    let Some((cmp_off, tmin_op, tmin_polarity, tmin_cmp_val)) = tmin_cmp else {
        return Err("missing tmin comparison on hitT".into());
    };
    let tmin = match tmin_op {
        Operand::Const(c) => {
            let f = inline_f32(c).ok_or("unsupported inline float constant for tmin")?;
            if !f.is_finite() || f < 0.0 {
                return Err("negative or non-finite inline tmin".into());
            }
            Tmin::Const(f)
        }
        Operand::Literal(bits) => {
            let f = f32::from_bits(bits);
            if !f.is_finite() || f < 0.0 {
                return Err("negative or non-finite literal tmin".into());
            }
            Tmin::Const(f)
        }
        Operand::Vector { reg, dwords: 1 } => {
            if walk_writes(Reg::V(reg)) {
                return Err("tmin VGPR is written in walk".into());
            }
            Tmin::Reg { reg, test: cmp_off }
        }
        Operand::Scalar { code, dwords: 1 } if code < 106 => {
            if walk_writes(Reg::S(code)) {
                return Err("tmin SGPR is written in walk".into());
            }
            Tmin::SReg {
                reg: code,
                test: cmp_off,
            }
        }
        _ => return Err("unsupported tmin operand".into()),
    };

    let rcp_in_btri = (*b_rcp == *b_tri).then_some(*i_rcp);
    let (opaque, opaque_cmp_offset) = detect_opaque_mode(p, cfg, w, *b_tri, rcp_in_btri)?;

    Ok((
        *b_tri,
        TriangleCtx {
            val_den,
            val_hit_t: *val_hit_t,
            tmin,
            tmin_cmp_val,
            tmin_polarity,
            opaque,
            opaque_cmp_offset,
        },
    ))
}

/// Scans `W` (including dominating leaf-dispatch predecessor blocks before `b_tri` as well as
/// `b_tri` itself) for XDXR's `IsOpaque` test (`v_bfe_u32(_, _, 4, 2)` + `v_and_or_b32(_, _, 1, _)`).
fn detect_opaque_mode(
    p: &Program,
    cfg: &CfgInfo,
    w: &[bool],
    b_tri: usize,
    rcp_in_btri: Option<usize>,
) -> Result<(OpaqueMode, Option<usize>), String> {
    // Reject dynamic rayFlags CULL_OPAQUE / CULL_NON_OPAQUE selects anywhere in W.
    for (_b, block) in p.blocks.iter().enumerate().filter(|(b, _)| w[*b]) {
        for inst in &block.insts {
            if inst.name() == "v_cndmask_b32"
                && let Fields::Valu(v) = &inst.fields
                && v.src.len() >= 2
                && matches!(
                    (constant(&v.src[0]), constant(&v.src[1])),
                    (Some(0x80), Some(0x40)) | (Some(0x40), Some(0x80))
                )
            {
                return Err("dynamic cull-opaque / cull-non-opaque rayFlags".into());
            }
        }
    }

    let mut bfe_4_2 = HashSet::new();
    for (_b, block) in p.blocks.iter().enumerate().filter(|(b, _)| w[*b]) {
        for inst in &block.insts {
            if inst.name() == "v_bfe_u32"
                && let Fields::Valu(v) = &inst.fields
                && v.src.len() == 3
                && constant(&v.src[1]) == Some(4)
                && constant(&v.src[2]) == Some(2)
                && let [(_, wv)] = inst.writes[..]
            {
                bfe_4_2.insert(wv);
            }
        }
    }

    let mut opaque_or = HashSet::new();
    for (_b, block) in p.blocks.iter().enumerate().filter(|(b, _)| w[*b]) {
        for inst in &block.insts {
            if inst.name() == "v_and_or_b32"
                && let Fields::Valu(v) = &inst.fields
                && v.src.len() == 3
                && (constant(&v.src[0]) == Some(1) || constant(&v.src[1]) == Some(1))
                && inst.reads.iter().any(|(_, val)| bfe_4_2.contains(val))
                && let [(_, wv)] = inst.writes[..]
            {
                opaque_or.insert(wv);
            }
        }
    }

    if opaque_or.is_empty() {
        return Ok((OpaqueMode::ForceOpaque, None));
    }

    // Collect every instruction in W that reads an `opaque_or` value (excluding masked self-reads
    // when the destination VGPR is overwritten).
    let mut cmps: Vec<(usize, usize, &Inst, bool)> = Vec::new();
    for (b, block) in p.blocks.iter().enumerate().filter(|(b, _)| w[*b]) {
        for (i, inst) in block.insts.iter().enumerate() {
            let op_reads = crate::ir::operand_reads(p, inst);
            let reads_opaque = inst
                .reads
                .iter()
                .any(|(r, val)| op_reads.contains(r) && opaque_or.contains(val));
            if !reads_opaque {
                continue;
            }
            let eq_one = match inst.name() {
                "v_cmp_eq_u32" | "v_cmpx_eq_u32" => true,
                "v_cmp_ne_u32" | "v_cmpx_ne_u32" => false,
                other => {
                    return Err(format!(
                        "unrecognized IsOpaque consumer {other} at {:#x}",
                        inst.machine.offset
                    ));
                }
            };
            let Fields::Valu(v) = &inst.fields else {
                return Err("non-VALU IsOpaque compare".into());
            };
            if !plain_valu(v)
                || v.src.len() != 2
                || (constant(&v.src[0]) != Some(1) && constant(&v.src[1]) != Some(1))
            {
                return Err(format!(
                    "unexpected IsOpaque compare operands at {:#x}",
                    inst.machine.offset
                ));
            }
            cmps.push((b, i, inst, eq_one));
        }
    }

    let [(b_cmp, i_cmp, cmp_inst, eq_one)] = cmps.as_slice() else {
        return Err(format!(
            "ambiguous or missing IsOpaque compare ({} sites)",
            cmps.len()
        ));
    };

    // Helper: check whether EXEC is only monotonically narrowed (never restored via s_mov/s_or)
    // across a slice of instructions.
    let only_narrows_exec = |slice: &[Inst]| -> bool {
        slice.iter().all(|inst| {
            inst.write(Reg::S(EXEC)).is_none()
                || inst.name().starts_with("v_cmpx_")
                || matches!(
                    inst.name(),
                    "s_and_saveexec_b32" | "s_and_b32" | "s_andn2_b32"
                )
        })
    };

    let exec_gated = if *b_cmp == b_tri {
        // Inside `b_tri`: check if `cmp_inst` narrows EXEC before `v_rcp_f32` without subsequent
        // EXEC restore in `b_tri`.
        if let Some(rcp_i) = rcp_in_btri
            && *i_cmp < rcp_i
        {
            let insts = &p.blocks[b_tri].insts;
            if cmp_inst.name().starts_with("v_cmpx_") {
                only_narrows_exec(&insts[i_cmp + 1..])
            } else if let [(_, s_val)] = cmp_inst.writes[..] {
                insts[i_cmp + 1..rcp_i]
                    .iter()
                    .enumerate()
                    .find(|(_, si)| {
                        si.name() == "s_and_saveexec_b32"
                            && si.reads.iter().any(|(_, rv)| *rv == s_val)
                    })
                    .is_some_and(|(rel, _)| only_narrows_exec(&insts[i_cmp + 1 + rel + 1..]))
            } else {
                false
            }
        } else {
            false
        }
    } else {
        // Dominating leaf-dispatch predecessor block before `b_tri`: must narrow EXEC and branch
        // around `b_tri` via `s_cbranch_execz` (`not_taken` dominating `b_tri`), with no EXEC
        // restore along blocks between `not_taken` and `b_tri`.
        if !cfg.dominates(*b_cmp, b_tri) {
            return Err("IsOpaque compare outside b_tri does not dominate b_tri".into());
        }
        let block = &p.blocks[*b_cmp];
        let crate::ir::Exit::Branch { taken, not_taken } = block.exit else {
            return Err("IsOpaque predecessor block does not end in conditional branch".into());
        };
        let ends_execz = block
            .insts
            .last()
            .is_some_and(|last| last.name() == "s_cbranch_execz");
        if !ends_execz || taken == not_taken || !cfg.dominates(not_taken, b_tri) {
            return Err(
                "IsOpaque predecessor branch does not guard b_tri via s_cbranch_execz".into(),
            );
        }
        let narrowed_in_block = if cmp_inst.name().starts_with("v_cmpx_") {
            only_narrows_exec(&block.insts[i_cmp + 1..])
        } else if let [(_, s_val)] = cmp_inst.writes[..] {
            block.insts[i_cmp + 1..]
                .iter()
                .enumerate()
                .find(|(_, si)| {
                    si.name() == "s_and_saveexec_b32" && si.reads.iter().any(|(_, rv)| *rv == s_val)
                })
                .is_some_and(|(rel, _)| only_narrows_exec(&block.insts[i_cmp + 1 + rel + 1..]))
        } else {
            false
        };
        if !narrowed_in_block {
            return Err("IsOpaque predecessor compare does not narrow EXEC".into());
        }
        // Check all blocks on paths from `not_taken` to `b_tri` (excluding `b_tri` itself) only
        // further narrow EXEC.
        let mut can_reach_btri = vec![false; p.blocks.len()];
        let mut rev_stack = vec![b_tri];
        can_reach_btri[b_tri] = true;
        while let Some(cur) = rev_stack.pop() {
            if cur == not_taken {
                continue;
            }
            for &pred in &p.blocks[cur].preds {
                if w[pred] && cfg.dominates(not_taken, pred) && !can_reach_btri[pred] {
                    can_reach_btri[pred] = true;
                    rev_stack.push(pred);
                }
            }
        }
        let between_ok = (0..p.blocks.len())
            .filter(|&b| b != b_tri && can_reach_btri[b])
            .all(|b| only_narrows_exec(&p.blocks[b].insts));
        if !between_ok {
            return Err("EXEC restored between IsOpaque guard and b_tri".into());
        }
        true
    };

    if exec_gated {
        if *eq_one {
            Ok((OpaqueMode::CullNonOpaque, Some(cmp_inst.machine.offset)))
        } else {
            // `TraceRayInlineNoAHS` + `RAY_FLAG_CULL_OPAQUE`: D3D12 forbids combining
            // `CULL_OPAQUE | FORCE_OPAQUE`, and `CULL_OPAQUE` without a candidate `Proceed`
            // commit loop leaves non-opaque hits uncommitted. Reject conservatively to fall back
            // to software BVH.
            Err("cull-opaque traversal cannot be lowered without a candidate commit loop".into())
        }
    } else if *b_cmp == b_tri && cmp_inst.name() == "v_cmp_eq_u32" && *eq_one {
        Ok((
            OpaqueMode::DynamicNonOpaqueCandidate,
            Some(cmp_inst.machine.offset),
        ))
    } else {
        Err("unrecognized IsOpaque guard pattern".into())
    }
}

struct InnerLoop {
    v_cond_outer: u8,
    v_cond_inner: u8,
    has_cmpx_latch: bool,
    b_c3_not_taken: Option<usize>,
    mask: Vec<bool>,
}

fn find_inner_loop_and_cond(
    p: &Program,
    cfg: &CfgInfo,
    w: &[bool],
    e: usize,
    leaf: &Inst,
    b_tri: usize,
) -> Result<InnerLoop, String> {
    let (leaf_b, _) = p
        .blocks
        .iter()
        .enumerate()
        .find(|(_, blk)| {
            blk.insts
                .iter()
                .any(|i| i.machine.offset == leaf.machine.offset)
        })
        .ok_or("leaf block missing")?;

    // Find the outer `loopCond` VGPR tested against 0 at `E`.
    let mut outer_conds = Vec::new();
    for inst in &p.blocks[e].insts {
        if matches!(inst.name(), "v_cmp_ne_u32" | "v_cmp_eq_u32")
            && let Fields::Valu(v) = &inst.fields
            && plain_valu(v)
            && v.src.len() == 2
        {
            if constant(&v.src[0]) == Some(0)
                && let Operand::Vector { reg, dwords: 1 } = v.src[1]
            {
                outer_conds.push(reg);
            } else if constant(&v.src[1]) == Some(0)
                && let Operand::Vector { reg, dwords: 1 } = v.src[0]
            {
                outer_conds.push(reg);
            }
        }
    }
    outer_conds.sort_unstable();
    outer_conds.dedup();
    let [v_cond_outer] = outer_conds.as_slice() else {
        return Err("outer loop header does not uniquely check traversal loopCond".into());
    };

    // Locate the strictly-nested inner `Traverse_Step` loop within W containing `leaf_b` and `b_tri`.
    let mut inner: Option<Vec<bool>> = None;
    for &(h, ref mask, _) in &cfg.loops {
        if h != e
            && w[h]
            && mask[b_tri]
            && mask[leaf_b]
            && mask.iter().enumerate().all(|(b, &m)| !m || w[b])
        {
            inner = Some(mask.clone());
            break;
        }
    }
    let Some(inner_mask) = inner else {
        return Err("missing inner Traverse_Step loop".into());
    };

    let mut latches = Vec::new();
    for (b, block) in p.blocks.iter().enumerate().filter(|(b, _)| inner_mask[*b]) {
        for inst in &block.insts {
            if inst.name() == "v_cmpx_ne_u32"
                && let Fields::Valu(v) = &inst.fields
                && plain_valu(v)
                && v.src.len() == 2
                && constant(&v.src[0]) == Some(3)
                && let Operand::Vector { reg, dwords: 1 } = v.src[1]
            {
                latches.push((b, reg));
            }
        }
    }
    if latches.len() > 1 {
        return Err("multiple Traverse_Step loop latches".into());
    }
    if let [(_b_latch, reg)] = latches.as_slice() {
        return Ok(InnerLoop {
            v_cond_outer: *v_cond_outer,
            v_cond_inner: *reg,
            has_cmpx_latch: true,
            b_c3_not_taken: None,
            mask: inner_mask,
        });
    }

    // When `SKIP_PROCEDURAL_PRIMITIVES` + closest-hit leaves `loopCond == 3` invariant across the
    // step body, DXC CSEs `v_cmp_eq_u32 _, 3, v_cond_inner` (dominating `leaf_b` and `b_tri`) with
    // the inner loop latch.
    let mut eq3_guards = Vec::new();
    for (b, block) in p.blocks.iter().enumerate().filter(|(b, _)| inner_mask[*b]) {
        if !cfg.dominates(b, leaf_b) || !cfg.dominates(b, b_tri) {
            continue;
        }
        let crate::ir::Exit::Branch { taken, not_taken } = block.exit else {
            continue;
        };
        if taken == not_taken
            || !block
                .insts
                .last()
                .is_some_and(|i| i.name() == "s_cbranch_execz")
            || !cfg.dominates(not_taken, leaf_b)
            || !cfg.dominates(not_taken, b_tri)
        {
            continue;
        }
        for inst in &block.insts {
            if matches!(inst.name(), "v_cmp_eq_u32" | "v_cmpx_eq_u32")
                && let Fields::Valu(v) = &inst.fields
                && plain_valu(v)
                && v.src.len() == 2
                && constant(&v.src[0]) == Some(3)
                && let Operand::Vector { reg, dwords: 1 } = v.src[1]
            {
                eq3_guards.push((reg, not_taken));
            }
        }
    }
    let [(v_cond_inner, not_taken)] = eq3_guards.as_slice() else {
        return Err("missing inner Traverse_Step loop latch on loopCond == 3".into());
    };

    Ok(InnerLoop {
        v_cond_outer: *v_cond_outer,
        v_cond_inner: *v_cond_inner,
        has_cmpx_latch: false,
        b_c3_not_taken: Some(*not_taken),
        mask: inner_mask,
    })
}

fn verify_no_ahs_wrapper(
    p: &Program,
    w: &[bool],
    e: usize,
    inner_loop: &InnerLoop,
    b_tri: usize,
    opaque_cmp_offset: Option<usize>,
) -> Result<(), String> {
    let inner = &inner_loop.mask;
    let is_cond_reg = |r: u8| r == inner_loop.v_cond_outer || r == inner_loop.v_cond_inner;

    let e_preds_in_w: Vec<usize> = p.blocks[e]
        .preds
        .iter()
        .copied()
        .filter(|&q| w[q])
        .collect();
    for &b_back in &e_preds_in_w {
        if inner[b_back] || b_back == e {
            continue;
        }
        // Back-edge restore block must do nothing except restore EXEC (+ optional s_nop).
        for inst in &p.blocks[b_back].insts {
            let writes_only_exec = inst.write(Reg::S(EXEC)).is_some()
                && inst
                    .writes
                    .iter()
                    .all(|(r, _)| matches!(r, Reg::S(EXEC) | Reg::Scc));
            if !writes_only_exec || !matches!(inst.name(), "s_and_b32" | "s_mov_b32") {
                return Err(format!(
                    "non-trivial outer back-edge instruction {} at {:#x} (possible AHS body)",
                    inst.name(),
                    inst.machine.offset
                ));
            }
        }
    }

    // Outside inner loop inside W, forbid any memory load/store/LDS or testing loopCond == 1/2
    // or writing candidate/hit state.
    for (b, block) in p
        .blocks
        .iter()
        .enumerate()
        .filter(|(b, _)| w[*b] && !inner[*b])
    {
        if e_preds_in_w.contains(&b) && b != e {
            continue;
        }
        for inst in &block.insts {
            let name = inst.name();
            if matches!(
                inst.fields,
                Fields::Flat { .. }
                    | Fields::Buffer { .. }
                    | Fields::Image { .. }
                    | Fields::Ds { .. }
                    | Fields::Smem { .. }
            ) {
                return Err(format!(
                    "outer Proceed wrapper memory/LDS op {name} at {:#x} (possible AHS body)",
                    inst.machine.offset
                ));
            }
            if matches!(name, "v_cmp_eq_u32" | "v_cmp_ne_u32")
                && let Fields::Valu(v) = &inst.fields
                && v.src.len() == 2
                && matches!(v.src[1], Operand::Vector { reg, dwords: 1 } if is_cond_reg(reg))
                && matches!(constant(&v.src[0]), Some(1 | 2))
            {
                return Err(format!(
                    "outer Proceed wrapper tests candidate state at {:#x} (AHS/procedural body)",
                    inst.machine.offset
                ));
            }
            // Only allow trivial outer loop control instructions in outer header/latch blocks.
            let allowed_outer = match &inst.fields {
                Fields::Sopp { .. } => true,
                Fields::Sop { .. } => matches!(
                    name,
                    "s_mov_b32"
                        | "s_and_saveexec_b32"
                        | "s_xor_b32"
                        | "s_andn2_b32"
                        | "s_or_b32"
                        | "s_and_b32"
                ),
                Fields::Valu(v) => {
                    let is_cond_cmp = matches!(name, "v_cmp_ne_u32" | "v_cmp_eq_u32")
                        && v.src.len() == 2
                        && ((constant(&v.src[0]) == Some(0)
                            && matches!(v.src[1], Operand::Vector { reg, dwords: 1 } if is_cond_reg(reg)))
                            || constant(&v.src[0]) == Some(u32::MAX));
                    let is_const_mov = name == "v_mov_b32"
                        && v.src.len() == 1
                        && matches!(constant(&v.src[0]), Some(0 | 3 | u32::MAX));
                    let is_mask_cnd = name == "v_cndmask_b32"
                        && v.src.len() >= 2
                        && constant(&v.src[0]) == Some(0)
                        && constant(&v.src[1]) == Some(u32::MAX);
                    is_cond_cmp || is_const_mov || is_mask_cnd
                }
                _ => false,
            };
            if !allowed_outer {
                return Err(format!(
                    "outer Proceed wrapper instruction {name} at {:#x} (possible AHS body)",
                    inst.machine.offset
                ));
            }
        }
    }

    // Also verify nowhere inside inner loop (outside b_tri, where the VGPR may hold scratch temps)
    // compares v_cond against 1 or 2.
    for (_b, block) in p
        .blocks
        .iter()
        .enumerate()
        .filter(|(b, _)| inner[*b] && *b != b_tri)
    {
        for inst in &block.insts {
            if Some(inst.machine.offset) == opaque_cmp_offset {
                continue;
            }
            if matches!(inst.name(), "v_cmp_eq_u32" | "v_cmp_ne_u32")
                && let Fields::Valu(v) = &inst.fields
                && v.src.len() == 2
                && matches!(v.src[1], Operand::Vector { reg, dwords: 1 } if is_cond_reg(reg))
                && matches!(constant(&v.src[0]), Some(1 | 2))
            {
                return Err(format!(
                    "walk tests candidate state at {:#x}",
                    inst.machine.offset
                ));
            }
        }
    }
    Ok(())
}

/// Verifies every SSA write feeding `loopCond` inside `inner` (outside `b_tri`'s final commit
/// transition) is a standard XDXR state transition (`0 | 2 | 3 | 4` mov, `3`/`4` select, or
/// `== 4` -> `3` reset), rejecting `XDXR_ENABLE_ITERATION_LIMIT` / `SetMaxNumIterations(N)`
/// early-exit clamps (`v_cndmask_b32 0, v_cond, ...`).
fn verify_inner_cond_transitions(
    p: &Program,
    cfg: &CfgInfo,
    w: &[bool],
    inner_loop: &InnerLoop,
    leaf: &Inst,
    b_tri: usize,
) -> Result<(), String> {
    let inner = &inner_loop.mask;
    let is_cond_reg = |r: u8| r == inner_loop.v_cond_outer || r == inner_loop.v_cond_inner;
    let (leaf_b, _) = p
        .blocks
        .iter()
        .enumerate()
        .find(|(_, blk)| {
            blk.insts
                .iter()
                .any(|i| i.machine.offset == leaf.machine.offset)
        })
        .ok_or("leaf block missing")?;

    let mut inner_phi: HashMap<Value, &[Value]> = HashMap::new();
    let mut inner_inst: HashMap<Value, (usize, &Inst)> = HashMap::new();
    let mut w_sdef: HashMap<Value, &Inst> = HashMap::new();

    for (b, block) in p.blocks.iter().enumerate().filter(|(b, _)| w[*b]) {
        if inner[b] {
            for ph in &block.phis {
                inner_phi.insert(ph.value, &ph.args);
            }
        }
        for inst in &block.insts {
            for &(wr, wv) in &inst.writes {
                if inner[b] {
                    inner_inst.insert(wv, (b, inst));
                }
                if matches!(wr, Reg::S(_)) {
                    w_sdef.insert(wv, inst);
                }
            }
        }
    }

    let b_tri_final = p.blocks[b_tri]
        .insts
        .iter()
        .rfind(|i| i.write(Reg::V(inner_loop.v_cond_inner)).is_some())
        .and_then(|i| i.write(Reg::V(inner_loop.v_cond_inner)));

    let mut work = Vec::new();
    for (b, block) in p.blocks.iter().enumerate().filter(|(b, _)| w[*b]) {
        for inst in &block.insts {
            if matches!(
                inst.name(),
                "v_cmp_eq_u32" | "v_cmp_ne_u32" | "v_cmpx_eq_u32" | "v_cmpx_ne_u32"
            ) && let Fields::Valu(v) = &inst.fields
                && v.src.len() == 2
            {
                let pair = match (&v.src[0], &v.src[1]) {
                    (c, Operand::Vector { reg, dwords: 1 })
                    | (Operand::Vector { reg, dwords: 1 }, c) => constant(c).map(|k| (k, *reg)),
                    _ => None,
                };
                let Some((k, reg)) = pair else { continue };
                let is_outer_zero_cmp = !inner[b] && k == 0 && is_cond_reg(reg);
                let is_inner_latch = inner[b]
                    && inst.name() == "v_cmpx_ne_u32"
                    && k == 3
                    && reg == inner_loop.v_cond_inner;
                let is_step_guard = inner[b]
                    && matches!(inst.name(), "v_cmp_eq_u32" | "v_cmpx_eq_u32")
                    && k == 3
                    && reg == inner_loop.v_cond_inner
                    && cfg.dominates(b, leaf_b);
                if (is_outer_zero_cmp || is_inner_latch || is_step_guard)
                    && let Some(rv) = inst.read(Reg::V(reg))
                {
                    work.push(rv);
                }
            }
        }
    }

    let mut visited = HashSet::new();
    while let Some(val) = work.pop() {
        if !visited.insert(val) || Some(val) == b_tri_final {
            continue;
        }
        if let Some(args) = inner_phi.get(&val) {
            work.extend(args.iter().copied());
            continue;
        }
        let Some(&(_b_def, inst)) = inner_inst.get(&val) else {
            // Defined outside `inner` (outer wrapper / entry initialization).
            continue;
        };
        let allowed = match (inst.name(), &inst.fields) {
            ("v_mov_b32", Fields::Valu(v)) if plain_valu(v) && v.src.len() == 1 => match v.src[0] {
                ref op if matches!(constant(op), Some(0 | 2 | 3 | 4)) => true,
                Operand::Vector { reg, dwords: 1 } => {
                    if let Some(prev) = inst.read(Reg::V(reg)) {
                        work.push(prev);
                        true
                    } else {
                        false
                    }
                }
                _ => false,
            },
            ("v_cndmask_b32", Fields::Valu(v)) if plain_valu(v) && v.src.len() >= 2 => {
                match (constant(&v.src[0]), constant(&v.src[1])) {
                    (Some(3), Some(4)) | (Some(4), Some(3)) => true,
                    (None, Some(3)) => {
                        if let Operand::Vector {
                            reg: r_prev,
                            dwords: 1,
                        } = v.src[0]
                            && is_reset_cndmask_preserving_reg(&w_sdef, inst, v, r_prev)
                            && let Some(prev) = inst.read(Reg::V(r_prev))
                        {
                            work.push(prev);
                            true
                        } else {
                            false
                        }
                    }
                    (Some(3), None) => {
                        if let Operand::Vector {
                            reg: r_prev,
                            dwords: 1,
                        } = v.src[1]
                            && is_reset_cndmask_preserving_reg(&w_sdef, inst, v, r_prev)
                            && let Some(prev) = inst.read(Reg::V(r_prev))
                        {
                            work.push(prev);
                            true
                        } else {
                            false
                        }
                    }
                    _ => false,
                }
            }
            _ => false,
        };
        if !allowed {
            return Err(format!(
                "non-standard loopCond transition {} at {:#x} (possible iteration limit)",
                inst.name(),
                inst.machine.offset
            ));
        }
    }

    Ok(())
}

fn extract_commit_and_flags(
    p: &Program,
    w: &[bool],
    b_tri: usize,
    tri_ctx: &TriangleCtx,
    ray: &[u8; 7],
    inner_loop: &InnerLoop,
) -> Result<(u32, u8, bool), String> {
    let insts = &p.blocks[b_tri].insts;
    let v_cond = inner_loop.v_cond_inner;

    // 1. Check `v_cond` state at end of `b_tri` -> determine opacity & `ACCEPT_FIRST_HIT`.
    let mut consts = BTreeSet::new();
    if let Some(final_write) = insts.iter().rfind(|i| i.write(Reg::V(v_cond)).is_some()) {
        match final_write.name() {
            "v_mov_b32" => {
                if let Fields::Valu(v) = &final_write.fields
                    && plain_valu(v)
                    && let Some(k) = v.src.first().and_then(constant)
                {
                    consts.insert(k);
                } else {
                    return Err("non-constant v_cond mov in triangle block".into());
                }
            }
            "v_cndmask_b32" => {
                if let Fields::Valu(v) = &final_write.fields
                    && plain_valu(v)
                    && v.src.len() >= 2
                    && let (Some(a), Some(b)) = (constant(&v.src[0]), constant(&v.src[1]))
                {
                    consts.insert(a);
                    consts.insert(b);
                } else {
                    return Err("non-constant v_cond select in triangle block".into());
                }
            }
            other => return Err(format!("unexpected v_cond write {other} in triangle block")),
        }
    } else if !inner_loop.has_cmpx_latch
        && let Some(not_taken) = inner_loop.b_c3_not_taken
    {
        // `loopCond` was proven `== 3` at the dominating step guard; ensure nothing on paths from
        // `not_taken` to `b_tri` wrote `v_cond`.
        let mut seen = vec![false; p.blocks.len()];
        let mut rev = vec![b_tri];
        seen[b_tri] = true;
        while let Some(cur) = rev.pop() {
            if p.blocks[cur]
                .insts
                .iter()
                .any(|i| i.write(Reg::V(v_cond)).is_some())
            {
                return Err("v_cond modified between step guard and triangle block".into());
            }
            if cur == not_taken {
                continue;
            }
            for &pred in &p.blocks[cur].preds {
                if w[pred] && inner_loop.mask[pred] && !seen[pred] {
                    seen[pred] = true;
                    rev.push(pred);
                }
            }
        }
        consts.insert(3);
    } else {
        return Err("missing loopCond write in triangle block".into());
    }

    let has_0 = consts.contains(&0);
    let has_1 = consts.contains(&1);
    let has_3 = consts.contains(&3);
    let only_013 = consts.iter().all(|c| matches!(c, 0 | 1 | 3));
    if consts.is_empty() || !only_013 || !has_3 {
        return Err(format!(
            "unexpected loopCond values {consts:?} in triangle block"
        ));
    }

    let (force_opaque, cull_non_opaque) = match tri_ctx.opaque {
        OpaqueMode::ForceOpaque => {
            if has_1 {
                return Err("unexpected loopCond=1 without IsOpaque check".into());
            }
            (true, false)
        }
        OpaqueMode::CullNonOpaque => {
            if has_1 {
                return Err("unexpected loopCond=1 under CULL_NON_OPAQUE guard".into());
            }
            (false, true)
        }
        OpaqueMode::DynamicNonOpaqueCandidate => {
            if !has_1 {
                return Err("inconsistent IsOpaque check without loopCond=1".into());
            }
            (false, false)
        }
    };
    let accept_first_hit = has_0;

    // 2. Check for tmax (ray[0]) conditional update in b_tri.
    let mut has_t_commit = false;
    for inst in insts {
        if inst.name() == "v_cndmask_b32"
            && inst.write(Reg::V(ray[0])).is_some()
            && let Fields::Valu(v) = &inst.fields
            && plain_valu(v)
            && v.src.len() >= 2
            && (v.src[0]
                == (Operand::Vector {
                    reg: ray[0],
                    dwords: 1,
                })
                || v.src[1]
                    == (Operand::Vector {
                        reg: ray[0],
                        dwords: 1,
                    }))
        {
            has_t_commit = true;
        }
    }

    // 3. Propagate `tmin_cmp` polarity (+1: `hitT >= tmin`, -1: `hitT < tmin`) through scalar
    // boolean instructions in `b_tri` to verify lower-bound enforcement on the hit commit select.
    let mut pol: HashMap<Value, i8> = HashMap::new();
    pol.insert(tri_ctx.tmin_cmp_val, tri_ctx.tmin_polarity);
    for inst in insts {
        let Fields::Sop { src, .. } = &inst.fields else {
            continue;
        };
        let Some(&(_, wv)) = inst.writes.iter().find(|&&(r, _)| matches!(r, Reg::S(_))) else {
            continue;
        };
        let src_pol = |op: &Operand| -> Option<i8> {
            match *op {
                Operand::Scalar { code, dwords: 1 } => {
                    inst.read(Reg::S(code)).and_then(|rv| pol.get(&rv).copied())
                }
                _ => None,
            }
        };
        let op_is_exec = |op: &Operand| {
            matches!(
                *op,
                Operand::Scalar {
                    code: EXEC,
                    dwords: 1
                }
            )
        };
        let out_pol = match inst.name() {
            "s_mov_b32" => src.first().and_then(src_pol),
            "s_not_b32" => src.first().and_then(src_pol).map(|x| -x),
            "s_xor_b32" if src.len() == 2 => {
                if constant(&src[0]) == Some(u32::MAX) {
                    src_pol(&src[1]).map(|x| -x)
                } else if constant(&src[1]) == Some(u32::MAX) {
                    src_pol(&src[0]).map(|x| -x)
                } else {
                    None
                }
            }
            "s_or_b32" if src.len() == 2 => {
                let (p0, p1) = (src_pol(&src[0]), src_pol(&src[1]));
                ((p0 == Some(-1) || p1 == Some(-1)) && p0 != Some(1) && p1 != Some(1)).then_some(-1)
            }
            "s_and_b32" if src.len() == 2 => {
                let (p0, p1) = (src_pol(&src[0]), src_pol(&src[1]));
                if (p0 == Some(1) || p1 == Some(1)) && p0 != Some(-1) && p1 != Some(-1) {
                    Some(1)
                } else if op_is_exec(&src[0]) {
                    p1
                } else if op_is_exec(&src[1]) {
                    p0
                } else {
                    None
                }
            }
            "s_andn2_b32" if src.len() == 2 => {
                let (p0, p1) = (src_pol(&src[0]), src_pol(&src[1]));
                if constant(&src[0]) == Some(u32::MAX) || op_is_exec(&src[0]) {
                    p1.map(|x| -x)
                } else if p0 != Some(-1) && p1 != Some(1) && (p0 == Some(1) || p1 == Some(-1)) {
                    Some(1)
                } else {
                    None
                }
            }
            "s_orn2_b32" if src.len() == 2 => {
                let (p0, p1) = (src_pol(&src[0]), src_pol(&src[1]));
                if p0 != Some(1) && p1 != Some(-1) && (p0 == Some(-1) || p1 == Some(1)) {
                    Some(-1)
                } else {
                    None
                }
            }
            _ => None,
        };
        if let Some(p_out) = out_pol {
            pol.insert(wv, p_out);
        }
    }

    // 4. Find the committed Hit pointer register `v_hit` updated via `v_cndmask_b32`.
    let is_dyn_non_opaque = tri_ctx.opaque == OpaqueMode::DynamicNonOpaqueCandidate;
    let mut hit_candidates: Vec<(u8, bool)> = Vec::new();
    for inst in insts {
        if inst.name() != "v_cndmask_b32" {
            continue;
        }
        let Fields::Valu(v) = &inst.fields else {
            continue;
        };
        let Some(&Operand::Vector {
            reg: dst,
            dwords: 1,
        }) = v.dst.as_ref()
        else {
            continue;
        };
        if dst == ray[0]
            || dst == inner_loop.v_cond_inner
            || dst == inner_loop.v_cond_outer
            || !plain_valu(v)
            || v.src.len() < 2
        {
            continue;
        }
        let this = Operand::Vector {
            reg: dst,
            dwords: 1,
        };
        let (other, expected_pol) = if v.src[1] == this && v.src[0] != this {
            (v.src[0], -1)
        } else if v.src[0] == this && v.src[1] != this {
            (v.src[1], 1)
        } else {
            continue;
        };
        let Operand::Vector {
            reg: src_r,
            dwords: 1,
        } = other
        else {
            continue;
        };
        let Some(src_v) = inst.read(Reg::V(src_r)) else {
            continue;
        };
        if src_v == tri_ctx.val_hit_t {
            continue;
        }
        let is_opaque_preselect = insts.iter().any(|pre| {
            pre.name() == "v_cndmask_b32"
                && pre.write(Reg::V(src_r)) == Some(src_v)
                && matches!(&pre.fields, Fields::Valu(pv) if pv.src.len() >= 2 && pv.src[..2].contains(&this))
        });
        if is_dyn_non_opaque && !is_opaque_preselect {
            continue;
        }
        let polarity_ok = inst
            .read(cndmask_cond_reg(v))
            .and_then(|mv| pol.get(&mv).copied())
            == Some(expected_pol);
        hit_candidates.push((dst, polarity_ok));
    }
    hit_candidates.sort_unstable_by_key(|x| x.0);
    hit_candidates.dedup_by_key(|x| x.0);
    let [(v_hit, polarity_ok)] = hit_candidates.as_slice() else {
        let regs: Vec<u8> = hit_candidates.iter().map(|x| x.0).collect();
        return Err(format!(
            "ambiguous or missing committed Hit register ({regs:?})"
        ));
    };
    if !polarity_ok {
        return Err("tmin comparison does not enforce lower bound on Hit commit".into());
    }

    let mut flags = 0;
    if force_opaque {
        flags |= FORCE_OPAQUE;
    }
    if cull_non_opaque {
        flags |= CULL_NON_OPAQUE;
    }
    if accept_first_hit {
        flags |= ACCEPT_FIRST_HIT_AND_END_SEARCH;
    }
    Ok((flags, *v_hit, has_t_commit))
}

fn verify_hit_init_and_single_write(
    p: &Program,
    cfg: &CfgInfo,
    w: &[bool],
    e: usize,
    b_tri: usize,
    v_hit: u8,
) -> Result<(), String> {
    let hit_reg = Reg::V(v_hit);
    let mut write_count = 0usize;
    for (b, block) in p.blocks.iter().enumerate().filter(|(b, _)| w[*b]) {
        for inst in &block.insts {
            if inst.write(hit_reg).is_some() {
                if b != b_tri {
                    return Err(format!(
                        "Hit v{v_hit} written outside triangle commit block at {:#x}",
                        inst.machine.offset
                    ));
                }
                write_count += 1;
            }
        }
    }
    // Check there is only 1 commit write (the final v_cndmask_b32 to v_hit) inside b_tri.
    if write_count != 1 {
        return Err(format!(
            "Hit v{v_hit} has {write_count} writes in triangle block"
        ));
    }

    // Verify every outside incoming edge into E initializes v_hit to constant 0 in a block
    // dominating E.
    let ph = p.blocks[e]
        .phis
        .iter()
        .find(|ph| ph.reg == hit_reg)
        .ok_or_else(|| format!("Hit v{v_hit} has no phi at E"))?;
    for (&pred, &arg) in p.blocks[e].preds.iter().zip(&ph.args) {
        if w[pred] || !cfg.reachable[pred] {
            continue;
        }
        if !is_const_zero_value(p, cfg, w, e, arg, 4) {
            return Err(format!("Hit v{v_hit} is not initialized to 0 before E"));
        }
    }
    Ok(())
}

fn is_const_zero_value(
    p: &Program,
    cfg: &CfgInfo,
    w: &[bool],
    e: usize,
    val: Value,
    depth: u8,
) -> bool {
    if depth == 0 {
        return false;
    }
    for (b_def, block) in p.blocks.iter().enumerate() {
        if let Some(ph) = block.phis.iter().find(|ph| ph.value == val) {
            return !w[b_def]
                && cfg.dominates(b_def, e)
                && !ph.args.is_empty()
                && ph
                    .args
                    .iter()
                    .all(|&a| is_const_zero_value(p, cfg, w, e, a, depth - 1));
        }
        for inst in &block.insts {
            if inst.writes.iter().any(|(_, wv)| *wv == val) {
                if w[b_def] || !cfg.dominates(b_def, e) {
                    return false;
                }
                return match inst.name() {
                    "v_mov_b32" => {
                        let Fields::Valu(v) = &inst.fields else {
                            return false;
                        };
                        if !plain_valu(v) {
                            return false;
                        }
                        match v.src.first() {
                            Some(o) if constant(o) == Some(0) => true,
                            Some(Operand::Vector { reg, dwords: 1 }) => inst
                                .read(Reg::V(*reg))
                                .is_some_and(|rv| is_const_zero_value(p, cfg, w, e, rv, depth - 1)),
                            Some(Operand::Scalar { code, dwords: 1 }) => inst
                                .read(Reg::S(*code))
                                .is_some_and(|rv| is_const_zero_value(p, cfg, w, e, rv, depth - 1)),
                            _ => false,
                        }
                    }
                    "s_mov_b32" => {
                        let Fields::Sop { src, .. } = &inst.fields else {
                            return false;
                        };
                        match src.first() {
                            Some(o) if constant(o) == Some(0) => true,
                            Some(Operand::Scalar { code, dwords: 1 }) => inst
                                .read(Reg::S(*code))
                                .is_some_and(|rv| is_const_zero_value(p, cfg, w, e, rv, depth - 1)),
                            _ => false,
                        }
                    }
                    _ => false,
                };
            }
        }
    }
    false
}

fn verify_tmax_only_written_at_commit(
    p: &Program,
    w: &[bool],
    b_tri: usize,
    tmax_reg: u8,
) -> Result<(), String> {
    let reg = Reg::V(tmax_reg);
    for (b, block) in p.blocks.iter().enumerate().filter(|(b, _)| w[*b]) {
        for inst in &block.insts {
            if inst.write(reg).is_some() && (b != b_tri || inst.name() != "v_cndmask_b32") {
                return Err(format!(
                    "tmax v{tmax_reg} modified outside commit at {:#x}",
                    inst.machine.offset
                ));
            }
        }
    }
    Ok(())
}

fn extract_cull_flags(p: &Program, w: &[bool], val_den: Value) -> Result<u32, String> {
    let mut def_inst: HashMap<Value, &Inst> = HashMap::new();
    for (_b, block) in p.blocks.iter().enumerate().filter(|(b, _)| w[*b]) {
        for inst in &block.insts {
            for (_, wv) in &inst.writes {
                def_inst.insert(*wv, inst);
            }
        }
    }

    // Locate ShouldCullFace: v_mul_i32_i24 reading val_den via SDWA src0_sel:WORD_1 / sext.
    let mut should_cull = Vec::new();
    for (_b, block) in p.blocks.iter().enumerate().filter(|(b, _)| w[*b]) {
        for inst in &block.insts {
            if inst.name() == "v_mul_i32_i24"
                && let Fields::Valu(v) = &inst.fields
                && v.sdwa.is_some()
                && v.src.len() == 2
                && inst.reads.iter().any(|(_, rv)| *rv == val_den)
            {
                let other = match (v.src[0], v.src[1]) {
                    (Operand::Vector { reg: r0, .. }, Operand::Vector { reg: r1, .. }) => {
                        if inst.read(Reg::V(r0)) == Some(val_den) {
                            inst.read(Reg::V(r1))
                        } else {
                            inst.read(Reg::V(r0))
                        }
                    }
                    (_, Operand::Scalar { code, dwords: 1 }) => inst.read(Reg::S(code)),
                    (Operand::Scalar { code, dwords: 1 }, _) => inst.read(Reg::S(code)),
                    _ => None,
                };
                should_cull.push(other);
            }
        }
    }

    if should_cull.is_empty() {
        // Ensure there are no dynamic cull multipliers elsewhere in W either.
        for (_b, block) in p.blocks.iter().enumerate().filter(|(b, _)| w[*b]) {
            for inst in &block.insts {
                if inst.name() == "v_mul_i32_i24" {
                    return Err("unrecognized v_mul_i32_i24 without ShouldCullFace".into());
                }
            }
        }
        return Ok(0);
    }

    // Trace backwards from ShouldCullFace's multiplier operand through packed state bitops to
    // find `v_mul_i32_i24 dst, CONST, prev`.
    let mut work: Vec<Value> = should_cull.into_iter().flatten().collect();
    let mut visited: HashSet<Value> = HashSet::new();
    let mut found_muls: Vec<u32> = Vec::new();

    while let Some(v) = work.pop() {
        if !visited.insert(v) {
            continue;
        }
        // Also follow phis inside W.
        for (_b, block) in p.blocks.iter().enumerate().filter(|(b, _)| w[*b]) {
            if let Some(ph) = block.phis.iter().find(|ph| ph.value == v) {
                work.extend(ph.args.iter().copied());
            }
        }
        let Some(&inst) = def_inst.get(&v) else {
            continue;
        };
        match inst.name() {
            "v_mul_i32_i24" => {
                let Fields::Valu(val) = &inst.fields else {
                    continue;
                };
                if val.src.len() == 2 {
                    if let Some(c) = constant(&val.src[0]).or_else(|| constant(&val.src[1])) {
                        found_muls.push(c);
                        continue;
                    } else if matches!(val.src[0], Operand::Scalar { .. })
                        || matches!(val.src[1], Operand::Scalar { .. })
                    {
                        return Err("dynamic cull rayFlags".into());
                    }
                }
            }
            "v_bfe_i32"
            | "v_bfi_b32"
            | "v_lshlrev_b32"
            | "v_and_or_b32"
            | "v_mov_b32"
            | "s_mov_b32"
            | "v_readfirstlane_b32" => {
                for (_, rv) in &inst.reads {
                    work.push(*rv);
                }
            }
            _ => {}
        }
    }

    found_muls.sort_unstable();
    found_muls.dedup();
    match found_muls.as_slice() {
        [0] => Ok(0),
        [1] => Ok(CULL_BACK_FACING_TRIANGLES),
        [u32::MAX] => Ok(CULL_FRONT_FACING_TRIANGLES),
        _ => Err(format!(
            "dynamic or unrecognized cull multipliers {found_muls:?}"
        )),
    }
}

fn extract_instance_mask(p: &Program, cfg: &CfgInfo, w: &[bool]) -> Result<u32, String> {
    // Locate `v_cmpx_eq_u32 exec_lo, 6, vNodeType` in W.
    let mut inst_blocks = Vec::new();
    for (b, block) in p.blocks.iter().enumerate().filter(|(b, _)| w[*b]) {
        for inst in &block.insts {
            if inst.name() == "v_cmpx_eq_u32"
                && let Fields::Valu(v) = &inst.fields
                && v.src.len() == 2
                && constant(&v.src[0]) == Some(6)
            {
                inst_blocks.push(b);
            }
        }
    }
    let [b_inst_guard] = inst_blocks.as_slice() else {
        return Err("missing or ambiguous XDXR_NODE_TYPE_INSTANCE branch".into());
    };

    // Collect metadata values loaded via global_load_dwordx4/x3/x1 in blocks dominated by b_inst_guard
    // inside W, or directly inspect the mask check in blocks dominated by b_inst_guard (specifically
    // the taken / non-execz child blocks).
    let mut meta_region = Vec::new();
    for (b, _) in p.blocks.iter().enumerate().filter(|(b, _)| w[*b]) {
        if cfg.dominates(*b_inst_guard, b) {
            meta_region.push(b);
        }
    }

    // Track `global_load*` across all of W (`XDXR` loads metadata before box/instance split),
    // and ALU mask checks in `meta_region`.
    let mut and_defs: HashMap<Value, (Operand, Option<Value>)> = HashMap::new();
    let mut bfe_defs: HashMap<Value, (u32, u32)> = HashMap::new();
    let mut shr24_vals: HashSet<Value> = HashSet::new();
    let mut global_loaded: HashSet<Value> = HashSet::new();

    for (_b, block) in p.blocks.iter().enumerate().filter(|(b, _)| w[*b]) {
        for inst in &block.insts {
            if inst.name().starts_with("global_load") {
                for (_, wv) in &inst.writes {
                    global_loaded.insert(*wv);
                }
            }
        }
    }
    // Propagate loaded metadata values through phis and copies inside W (because box/non-box
    // branches join before `v_cmpx_eq_u32 exec_lo, 6, ...`).
    let mut changed = true;
    while changed {
        changed = false;
        for (_b, block) in p.blocks.iter().enumerate().filter(|(b, _)| w[*b]) {
            for ph in &block.phis {
                if ph.args.iter().any(|a| global_loaded.contains(a)) {
                    changed |= global_loaded.insert(ph.value);
                }
            }
            for inst in &block.insts {
                if inst.name() == "v_mov_b32"
                    && let [(_, wv)] = inst.writes[..]
                    && inst.reads.iter().any(|(_, rv)| global_loaded.contains(rv))
                {
                    changed |= global_loaded.insert(wv);
                }
            }
        }
    }

    for &b in &meta_region {
        for inst in &p.blocks[b].insts {
            if inst.name() == "v_and_b32"
                && let Fields::Valu(v) = &inst.fields
                && v.src.len() == 2
                && let [(_, wv)] = inst.writes[..]
            {
                let other_val = inst
                    .reads
                    .iter()
                    .find(|(r, _)| matches!(r, Reg::V(_)))
                    .map(|x| x.1);
                and_defs.insert(wv, (v.src[0], other_val));
            }
            if inst.name() == "v_bfe_u32"
                && let Fields::Valu(v) = &inst.fields
                && v.src.len() == 3
                && let (Some(bit), Some(width)) = (constant(&v.src[1]), constant(&v.src[2]))
                && inst.reads.iter().any(|(_, rv)| global_loaded.contains(rv))
                && let [(_, wv)] = inst.writes[..]
            {
                bfe_defs.insert(wv, (bit, width));
            }
            if inst.name() == "v_lshrrev_b32"
                && let Fields::Valu(v) = &inst.fields
                && v.src.len() == 2
                && constant(&v.src[0]) == Some(24)
                && inst.reads.iter().any(|(_, rv)| global_loaded.contains(rv))
                && let [(_, wv)] = inst.writes[..]
            {
                shr24_vals.insert(wv);
            }
        }
    }

    let mut masks = Vec::new();
    for &b in &meta_region {
        for inst in &p.blocks[b].insts {
            let Fields::Valu(v) = &inst.fields else {
                continue;
            };
            if v.src.len() != 2 {
                continue;
            }
            match inst.name() {
                // `0x00ffffff < meta`: top byte != 0 => mask == 0xff.
                "v_cmpx_lt_u32" | "v_cmp_lt_u32" if constant(&v.src[0]) == Some(0x00ff_ffff) => {
                    if let Operand::Vector { reg, dwords: 1 } = v.src[1]
                        && inst
                            .read(Reg::V(reg))
                            .is_some_and(|rv| global_loaded.contains(&rv))
                    {
                        masks.push(0xff);
                    }
                }
                // `0 > (i32)meta`: MSB bit 31 => mask == 0x80.
                "v_cmpx_gt_i32" | "v_cmp_gt_i32" if constant(&v.src[0]) == Some(0) => {
                    if let Operand::Vector { reg, dwords: 1 } = v.src[1]
                        && inst
                            .read(Reg::V(reg))
                            .is_some_and(|rv| global_loaded.contains(&rv))
                    {
                        masks.push(0x80);
                    }
                }
                // `v_and_b32 vTmp, op, vMeta` followed by `v_cmp[x]_ne_u32 _, 0, vTmp`.
                "v_cmpx_ne_u32" | "v_cmp_ne_u32" if constant(&v.src[0]) == Some(0) => {
                    let Operand::Vector { reg, dwords: 1 } = v.src[1] else {
                        continue;
                    };
                    let Some(rv) = inst.read(Reg::V(reg)) else {
                        continue;
                    };
                    if let Some((op, src_v)) = and_defs.get(&rv) {
                        if let Some(imm) = constant(op) {
                            if (imm & 0x00ff_ffff) == 0
                                && (imm >> 24) != 0
                                && src_v.is_some_and(|sv| global_loaded.contains(&sv))
                            {
                                masks.push(imm >> 24);
                            } else if src_v.is_some_and(|sv| shr24_vals.contains(&sv))
                                && (1..=0xff).contains(&imm)
                            {
                                masks.push(imm);
                            } else if let Some(sv) = src_v
                                && let Some(&(bit, width)) = bfe_defs.get(sv)
                                && bit >= 24
                                && bit + width <= 32
                            {
                                let field_mask = (1u32 << width) - 1;
                                let m = (imm & field_mask) << (bit - 24);
                                if (1..=0xff).contains(&m) {
                                    masks.push(m);
                                }
                            }
                        } else if matches!(op, Operand::Scalar { .. } | Operand::Vector { .. })
                            && src_v.is_some_and(|sv| {
                                global_loaded.contains(&sv) || shr24_vals.contains(&sv)
                            })
                        {
                            return Err("dynamic instance inclusion mask".into());
                        }
                    } else if let Some(&(bit, width)) = bfe_defs.get(&rv)
                        && bit >= 24
                        && bit + width <= 32
                    {
                        let m = ((1u32 << width) - 1) << (bit - 24);
                        if (1..=0xff).contains(&m) {
                            masks.push(m);
                        }
                    }
                }
                _ => {}
            }
        }
    }

    masks.sort_unstable();
    masks.dedup();
    match masks.as_slice() {
        [m] if (1..=0xff).contains(m) => Ok(*m),
        _ => Err(format!(
            "missing or ambiguous instance inclusion mask ({masks:?})"
        )),
    }
}

/// Fixed-size register bitset (`u128` SGPRs `0..128` + `[u64; 4]` VGPRs `0..256`) for zero-alloc
/// post-walk backward liveness.
#[derive(Clone, Copy, Default, PartialEq, Eq)]
struct RegSet {
    sgpr: u128,
    vgpr: [u64; 4],
}

impl RegSet {
    #[inline]
    fn insert(&mut self, r: Reg) {
        match r {
            Reg::S(c) if c < 128 => self.sgpr |= 1u128 << c,
            Reg::V(v) => self.vgpr[usize::from(v >> 6)] |= 1u64 << (v & 63),
            _ => {}
        }
    }

    #[inline]
    fn remove(&mut self, r: Reg) {
        match r {
            Reg::S(c) if c < 128 => self.sgpr &= !(1u128 << c),
            Reg::V(v) => self.vgpr[usize::from(v >> 6)] &= !(1u64 << (v & 63)),
            _ => {}
        }
    }

    #[inline]
    fn contains(&self, r: Reg) -> bool {
        match r {
            Reg::S(c) if c < 128 => (self.sgpr & (1u128 << c)) != 0,
            Reg::V(v) => (self.vgpr[usize::from(v >> 6)] & (1u64 << (v & 63))) != 0,
            _ => false,
        }
    }

    #[inline]
    fn union_with(&mut self, other: &Self) {
        self.sgpr |= other.sgpr;
        for i in 0..4 {
            self.vgpr[i] |= other.vgpr[i];
        }
    }
}

/// Operand-based backward live-in registers at block `x` over blocks reachable from `x`.
/// Uses `crate::ir::operand_reads` + `old_reads` (excluding masked-lane self-reads on full writes);
/// exact predicated liveness is subsequently proved by `sites::lane_checks`.
fn live_in_after_x(p: &Program, cfg: &CfgInfo, x: usize) -> RegSet {
    let mut after = vec![false; p.blocks.len()];
    let mut work = vec![x];
    after[x] = true;
    while let Some(b) = work.pop() {
        for s in p.blocks[b].exit.successors() {
            if cfg.reachable[s] && !after[s] {
                after[s] = true;
                work.push(s);
            }
        }
    }

    let mut live_in: Vec<RegSet> = vec![RegSet::default(); p.blocks.len()];
    let mut changed = true;
    while changed {
        changed = false;
        for &b in cfg.rpo.iter().rev() {
            if !after[b] {
                continue;
            }
            let mut cur = RegSet::default();
            for s in p.blocks[b].exit.successors() {
                if after[s] {
                    cur.union_with(&live_in[s]);
                }
            }
            for inst in p.blocks[b].insts.iter().rev() {
                for &(r, _) in &inst.writes {
                    cur.remove(r);
                }
                for r in crate::ir::operand_reads(p, inst) {
                    cur.insert(r);
                }
                for r in old_reads(inst) {
                    cur.insert(r);
                }
            }
            if cur != live_in[b] {
                live_in[b] = cur;
                changed = true;
            }
        }
    }
    live_in[x]
}

/// Assigns header-+48 root loads outside all walks to their owning sites, deduplicated across
/// walks sharing one view.
fn assign_roots(
    p: &Program,
    cfg: &CfgInfo,
    walks: &[DiscoveredWalk],
    inside_any: &[bool],
) -> Result<Vec<Vec<usize>>, String> {
    // Map each distinct view offset -> tainted values outside walks.
    let mut view_taint: HashMap<usize, HashSet<Value>> = HashMap::new();
    let mut outside_defs: HashMap<Value, &Inst> = HashMap::new();
    for &b in &cfg.rpo {
        if inside_any[b] {
            continue;
        }
        for inst in &p.blocks[b].insts {
            for (_, wv) in &inst.writes {
                outside_defs.insert(*wv, inst);
            }
        }
    }

    for walk in walks {
        if view_taint.contains_key(&walk.view) {
            continue;
        }
        let mut from = view_words(p, walk.view)?;
        while cfg
            .rpo
            .iter()
            .filter(|&&b| !inside_any[b])
            .fold(false, |c, &b| follow(&p.blocks[b], &mut from) | c)
        {}
        view_taint.insert(walk.view, from);
    }

    let mut out = vec![Vec::new(); walks.len()];
    let mut seen_offsets = HashSet::new();

    for &b in &cfg.rpo {
        if inside_any[b] {
            continue;
        }
        for inst in &p.blocks[b].insts {
            if !matches!(inst.name(), "global_load_dword" | "s_load_dword") {
                continue;
            }
            for (view_off, tainted) in &view_taint {
                let reads_view = inst.reads.iter().any(|(_, v)| tainted.contains(v));
                if !reads_view {
                    continue;
                }
                if !is_root_offset_48(p, &outside_defs, inside_any, inst, tainted) {
                    continue;
                }
                if !seen_offsets.insert(inst.machine.offset) {
                    break;
                }
                // Prefer the first walk using this view that dominates / is reached from `b`.
                let owner = walks
                    .iter()
                    .position(|w| w.view == *view_off && can_reach(p, b, w.e))
                    .or_else(|| walks.iter().position(|w| w.view == *view_off))
                    .ok_or("root load has no owning site")?;
                out[owner].push(inst.machine.offset);
                break;
            }
        }
    }
    Ok(out)
}

fn can_reach(p: &Program, from: usize, to: usize) -> bool {
    let mut vis = vec![false; p.blocks.len()];
    let mut work = vec![from];
    vis[from] = true;
    while let Some(b) = work.pop() {
        if b == to {
            return true;
        }
        for s in p.blocks[b].exit.successors() {
            if !vis[s] {
                vis[s] = true;
                work.push(s);
            }
        }
    }
    false
}

/// Checks whether a view-derived `global_load_dword` or `s_load_dword` loads BVH header +48.
fn is_root_offset_48(
    p: &Program,
    outside_defs: &HashMap<Value, &Inst>,
    inside_any: &[bool],
    load: &Inst,
    view_tainted: &HashSet<Value>,
) -> bool {
    match &load.fields {
        Fields::Flat { offset: 48, .. } => return true,
        Fields::Smem { offset: 48, .. } => return true,
        _ => {}
    }
    let addr_vals: Vec<Value> = match &load.fields {
        Fields::Flat { addr, saddr, .. } => addr
            .iter()
            .chain(saddr.iter())
            .flat_map(regs_of)
            .filter_map(|r| load.read(r))
            .collect(),
        Fields::Smem { base, soffset, .. } => regs_of(base)
            .into_iter()
            .chain(regs_of(soffset))
            .filter_map(|r| load.read(r))
            .collect(),
        _ => return false,
    };
    let mut work = addr_vals;
    let mut visited = HashSet::new();
    while let Some(v) = work.pop() {
        if !visited.insert(v) {
            continue;
        }
        for (_b, block) in p.blocks.iter().enumerate().filter(|(b, _)| !inside_any[*b]) {
            if let Some(ph) = block.phis.iter().find(|ph| ph.value == v) {
                work.extend(ph.args.iter().copied());
            }
        }
        let Some(&inst) = outside_defs.get(&v) else {
            continue;
        };
        let op = inst.name();
        if matches!(
            op,
            "s_or_b32" | "v_or_b32" | "s_add_u32" | "s_add_i32" | "v_add_nc_u32" | "v_add_co_u32"
        ) {
            let srcs: &[Operand] = match &inst.fields {
                Fields::Sop { src, .. } => src,
                Fields::Valu(val) => &val.src,
                _ => &[],
            };
            if srcs.iter().any(|s| constant(s) == Some(48))
                && inst.reads.iter().any(|(_, rv)| view_tainted.contains(rv))
            {
                return true;
            }
        }
        if matches!(op, "s_mov_b32" | "v_mov_b32" | "s_or_b32" | "v_or_b32") {
            for (_, rv) in &inst.reads {
                work.push(*rv);
            }
        }
    }
    false
}

#[cfg(test)]
mod tests {
    use crate::ResourceType;
    use crate::emit::sites;
    use crate::emit::validator::Validator;
    use crate::emit::{translate, translated_program};
    use crate::native::{
        ComputeIo, HwStage, NativeProgram, RootParam, RootType, StageIo, UsedResource,
    };

    // -- Minimal RDNA2 machine-word encoders for self-contained synthetic tests --
    const S_ENDPGM: u32 = 0xBF81_0000;
    const S_NOP: u32 = 0xBF80_0000;
    const INLINE_0: u16 = 128;
    const INLINE_1: u16 = 129;
    const INLINE_2: u16 = 130;
    const INLINE_3: u16 = 131;
    const INLINE_4: u16 = 132;
    const INLINE_6: u16 = 134;
    const INLINE_48: u16 = 176;
    const INLINE_64: u16 = 192;
    const INLINE_NEG1: u16 = 193;
    const VCC_LO: u16 = 106;
    const EXEC_LO: u16 = 126;

    const fn sgpr(n: u8) -> u16 {
        n as u16
    }
    const fn vgpr(n: u8) -> u16 {
        256 + n as u16
    }
    const fn s_mov_b32(dst: u8, src0: u16) -> u32 {
        0xBE80_0000 | (dst as u32) << 16 | (3 << 8) | src0 as u32
    }
    const fn s_mov_b32_lit(dst: u8, lit: u32) -> [u32; 2] {
        [s_mov_b32(dst, 255), lit]
    }
    const fn s_mov_mask(w64: bool, dst: u8, src0: u16) -> u32 {
        0xBE80_0000 | (dst as u32) << 16 | ((3 + w64 as u32) << 8) | src0 as u32
    }
    const fn s_and_mask(w64: bool, dst: u8, src0: u16, src1: u16) -> u32 {
        0x8000_0000
            | ((0x0Eu32 + w64 as u32) << 23)
            | ((dst as u32) << 16)
            | ((src1 as u32) << 8)
            | src0 as u32
    }
    const fn s_or_mask(w64: bool, dst: u8, src0: u16, src1: u16) -> u32 {
        0x8000_0000
            | ((0x10u32 + w64 as u32) << 23)
            | ((dst as u32) << 16)
            | ((src1 as u32) << 8)
            | src0 as u32
    }
    const fn s_and_saveexec_mask(w64: bool, dst: u8, src0: u16) -> u32 {
        let op: u32 = if w64 { 0x24 } else { 0x3C };
        0xBE80_0000 | (dst as u32) << 16 | (op << 8) | src0 as u32
    }
    const fn s_andn2_mask(w64: bool, dst: u8, src0: u16, src1: u16) -> u32 {
        0x8000_0000
            | ((0x14u32 + w64 as u32) << 23)
            | ((dst as u32) << 16)
            | ((src1 as u32) << 8)
            | src0 as u32
    }
    const fn s_branch(simm16: i16) -> u32 {
        0xBF82_0000 | (simm16 as u16 as u32)
    }
    const fn s_cbranch_scc1(simm16: i16) -> u32 {
        0xBF85_0000 | (simm16 as u16 as u32)
    }
    const fn s_cbranch_execz(simm16: i16) -> u32 {
        0xBF88_0000 | (simm16 as u16 as u32)
    }
    const fn s_cbranch_execnz(simm16: i16) -> u32 {
        0xBF89_0000 | (simm16 as u16 as u32)
    }
    const fn s_buffer_load_dword(dst: u8, base: u8, offset: i32) -> [u32; 2] {
        [
            0x3D << 26 | 0x08 << 18 | (dst as u32) << 6 | ((base >> 1) as u32),
            (0x7D << 25) | ((offset as u32) & 0x1F_FFFF),
        ]
    }
    const fn s_load_dwordx4(dst: u8, base: u8, offset: i32) -> [u32; 2] {
        [
            0x3D << 26 | 0x02 << 18 | (dst as u32) << 6 | ((base >> 1) as u32),
            (0x7D << 25) | ((offset as u32) & 0x1F_FFFF),
        ]
    }
    const fn v_mov_b32_e32(vdst: u8, src0: u16) -> u32 {
        0x7E00_0000 | ((vdst as u32) << 17) | (1 << 9) | src0 as u32
    }
    const fn v_rcp_f32(vdst: u8, src0: u16) -> u32 {
        0x7E00_0000 | ((vdst as u32) << 17) | (0x2A << 9) | src0 as u32
    }
    const fn v_mul_legacy_f32(vdst: u8, src0: u16, vsrc1: u8) -> u32 {
        (0x07u32 << 25) | ((vdst as u32) << 17) | ((vsrc1 as u32) << 9) | src0 as u32
    }
    const fn v_mul_i32_i24(vdst: u8, src0: u16, vsrc1: u8) -> u32 {
        (0x09u32 << 25) | ((vdst as u32) << 17) | ((vsrc1 as u32) << 9) | src0 as u32
    }
    const fn v_mul_i32_i24_sdwa_word1_sext(vdst: u8, vsrc0: u8, vsrc1: u8) -> [u32; 2] {
        [
            (0x09u32 << 25) | ((vdst as u32) << 17) | ((vsrc1 as u32) << 9) | 0xF9,
            (6u32 << 24) | (1u32 << 19) | (5u32 << 16) | (6u32 << 8) | vsrc0 as u32,
        ]
    }
    const fn v_cndmask_b32(vdst: u8, src0: u16, vsrc1: u8) -> u32 {
        (0x01u32 << 25) | ((vdst as u32) << 17) | ((vsrc1 as u32) << 9) | src0 as u32
    }
    const fn v_and_b32(vdst: u8, src0: u16, vsrc1: u8) -> u32 {
        (0x1Bu32 << 25) | ((vdst as u32) << 17) | ((vsrc1 as u32) << 9) | src0 as u32
    }
    const fn v_and_b32_lit(vdst: u8, vsrc1: u8, lit: u32) -> [u32; 2] {
        [v_and_b32(vdst, 255, vsrc1), lit]
    }
    const fn v_add_u32(vdst: u8, src0: u16, vsrc1: u8) -> u32 {
        (0x25u32 << 25) | ((vdst as u32) << 17) | ((vsrc1 as u32) << 9) | src0 as u32
    }
    const fn v_cmp_u32(op: u8, src0: u16, vsrc1: u8) -> u32 {
        0x7C00_0000 | ((op as u32) << 17) | ((vsrc1 as u32) << 9) | src0 as u32
    }
    const fn v_cmp_f32(op: u8, src0: u16, vsrc1: u8) -> u32 {
        0x7C00_0000 | ((op as u32) << 17) | ((vsrc1 as u32) << 9) | src0 as u32
    }
    const fn v_cmp_f32_lit(op: u8, lit: f32, vsrc1: u8) -> [u32; 2] {
        [v_cmp_f32(op, 255, vsrc1), lit.to_bits()]
    }
    const fn v_cmpx_u32_lit(op: u8, lit: u32, vsrc1: u8) -> [u32; 2] {
        [v_cmp_u32(op, 255, vsrc1), lit]
    }
    const fn vop3(op: u16, vdst: u8, src0: u16, src1: u16, src2: u16) -> [u32; 2] {
        [
            (0x35u32 << 26) | ((op as u32) << 16) | vdst as u32,
            (src0 as u32) | ((src1 as u32) << 9) | ((src2 as u32) << 18),
        ]
    }
    const fn vop3_lit0(op: u16, vdst: u8, lit: u32, src1: u16, src2: u16) -> [u32; 3] {
        let base = vop3(op, vdst, 255, src1, src2);
        [base[0], base[1], lit]
    }
    const fn global_load_dword(vdst: u8, vaddr: u8, offset: i16) -> [u32; 2] {
        [
            0xDC30_8000 | ((offset as u16 & 0xFFF) as u32),
            ((vdst as u32) << 24) | (0x7D << 16) | vaddr as u32,
        ]
    }
    const fn buffer_store_dword(vdata: u8, vaddr: u8, srsrc: u8) -> [u32; 2] {
        [
            0xE070_2000,
            0x8000_0000
                | (((srsrc >> 2) as u32 & 0x1F) << 16)
                | ((vdata as u32) << 8)
                | vaddr as u32,
        ]
    }

    // `image_bvh64_intersect_ray v[22:25], [v10..v21], s[16:19]` (NSA, 12-dword addr = v10..v21).
    const fn image_bvh64_intersect_ray_v10(vdst: u8, srsrc: u8) -> [u32; 5] {
        [
            0xF19C_9F07,
            (((srsrc >> 2) as u32) << 16) | ((vdst as u32) << 8) | 10u32,
            (14u32 << 24) | (13u32 << 16) | (12u32 << 8) | 11u32,
            (18u32 << 24) | (17u32 << 16) | (16u32 << 8) | 15u32,
            (21u32 << 16) | (20u32 << 8) | 19u32,
        ]
    }

    #[derive(Clone, Copy, PartialEq, Eq)]
    enum SyntheticOpaque {
        ForceOpaque,
        CullNonOpaque,
        DynamicNonOpaque,
        CullOpaque,
        DynamicCullOpaqueFlags,
    }

    #[derive(Clone, Copy, PartialEq, Eq)]
    enum SyntheticCull {
        None,
        BackFacing,
        FrontFacing,
        DynamicFlags,
    }

    /// Patched synthetic shader generator with configurable mutations for positive & negative tests.
    #[derive(Clone, Copy)]
    struct SyntheticOpts {
        wave64: bool,
        mask: u32,
        dynamic_mask: bool,
        opaque_mode: SyntheticOpaque,
        cull_mode: SyntheticCull,
        accept_first_hit: bool,
        cb_tmin: bool,
        tmin_reg: Option<u8>,
        tmin_sreg: Option<u8>,
        write_tmin_in_walk: bool,
        wrong_tmin_polarity: bool,
        clobber_ray_before_test: bool,
        iter_limit_clamp: bool,
        leak_cond_after_x: bool,
        bad_hit_use_after_x: bool,
        store_in_walk: bool,
        drop_exec_restore_at_x: bool,
        unlisted_view_load: bool,
        include_ahs_in_back: bool,
    }

    impl Default for SyntheticOpts {
        fn default() -> Self {
            Self {
                wave64: false,
                mask: 0xAA,
                dynamic_mask: false,
                opaque_mode: SyntheticOpaque::ForceOpaque,
                cull_mode: SyntheticCull::None,
                accept_first_hit: false,
                cb_tmin: false,
                tmin_reg: None,
                tmin_sreg: None,
                write_tmin_in_walk: false,
                wrong_tmin_polarity: false,
                clobber_ray_before_test: false,
                iter_limit_clamp: false,
                leak_cond_after_x: false,
                bad_hit_use_after_x: false,
                store_in_walk: false,
                drop_exec_restore_at_x: false,
                unlisted_view_load: false,
                include_ahs_in_back: false,
            }
        }
    }

    fn emit_single_walk(
        words: &mut Vec<u32>,
        fixups: &mut Vec<(usize, String)>,
        labels: &mut std::collections::HashMap<String, usize>,
        prefix: &str,
        opts: SyntheticOpts,
        dy_one: bool,
    ) {
        let lbl = |name: &str| format!("{prefix}_{name}");
        let mark =
            |labels: &mut std::collections::HashMap<String, usize>, name: &str, w: &[u32]| {
                labels.insert(lbl(name), w.len());
            };
        let branch = |words: &mut Vec<u32>,
                      fixups: &mut Vec<(usize, String)>,
                      op: fn(i16) -> u32,
                      target: &str| {
            fixups.push((words.len(), lbl(target)));
            words.push(op(0));
        };

        let w64 = opts.wave64;

        // Root pointer load from header +48: s0 = s8 | 48, v1 = s0, v2 = s9, global_load v5, v[1:2]
        words.push(s_or_mask(false, 0, sgpr(8), INLINE_48));
        words.push(v_mov_b32_e32(1, sgpr(0)));
        words.push(v_mov_b32_e32(2, sgpr(9)));
        words.extend_from_slice(&global_load_dword(5, 1, 0));

        // v3 = Hit (init 0), v4 = loopCond (init 3), v6 / s6 = tmin (if reg/sreg)
        words.push(v_mov_b32_e32(3, INLINE_0));
        words.push(v_mov_b32_e32(4, INLINE_3));
        if let Some(treg) = opts.tmin_reg {
            words.push(v_mov_b32_e32(treg, INLINE_0));
        }
        if let Some(sreg) = opts.tmin_sreg
            && !opts.cb_tmin
        {
            words.push(s_mov_b32(sreg, 240)); // 0.5_f32
        }
        let active_tmin_sreg = if opts.cb_tmin {
            Some(6)
        } else {
            opts.tmin_sreg
        };

        // Ray inputs v[12..21]: v12=tmax, v13..15=orig, v16..18=dir, v19..21=invdir
        words.push(v_mov_b32_e32(12, 242)); // tmax = 1.0
        for r in 13..=21u8 {
            words.push(v_mov_b32_e32(r, INLINE_0));
        }
        if dy_one {
            words.push(v_mov_b32_e32(17, 242)); // dy = 1.0
        } else {
            words.push(v_mov_b32_e32(18, 242)); // dz = 1.0
        }
        // Copy view base v10=s8, v11=s9 (taints image_bvh64 addr[0..1]).
        words.push(v_mov_b32_e32(10, sgpr(8)));
        words.push(v_mov_b32_e32(11, sgpr(9)));
        words.push(s_mov_mask(w64, 20, EXEC_LO)); // saved outer exec
        words.push(s_mov_mask(w64, 22, EXEC_LO)); // outer loop exec mask
        branch(words, fixups, s_branch, "E");

        // B_back (outer back-edge block before E):
        mark(labels, "B_back", words);
        if w64 {
            words.push(s_mov_mask(true, EXEC_LO as u8, sgpr(22)));
        } else {
            words.push(s_and_mask(false, EXEC_LO as u8, sgpr(34), sgpr(22)));
        }
        if opts.include_ahs_in_back {
            words.push(v_cmp_u32(0xC2, INLINE_1, 4)); // v_cmp_eq_u32 vcc, 1, v4
            words.push(v_cndmask_b32(3, vgpr(5), 3));
        }
        words.push(S_NOP);

        // E (outer Proceed header):
        mark(labels, "E", words);
        words.push(v_cmp_u32(0xC5, INLINE_0, 4)); // v_cmp_ne_u32 vcc, 0, v4
        words.push(v_mov_b32_e32(4, INLINE_0));
        words.push(s_and_saveexec_mask(w64, 24, VCC_LO));
        branch(words, fixups, s_cbranch_execz, "X");
        words.push(s_mov_mask(w64, 26, EXEC_LO));
        words.push(s_mov_mask(w64, 32, EXEC_LO));
        branch(words, fixups, s_branch, "H_inner");

        // B_inner_back:
        mark(labels, "B_inner_back", words);
        if w64 {
            words.push(s_mov_mask(true, EXEC_LO as u8, sgpr(32)));
        } else {
            words.push(s_and_mask(false, EXEC_LO as u8, sgpr(34), sgpr(32)));
        }
        words.push(S_NOP);

        // H_inner (inner Traverse_Step loop):
        mark(labels, "H_inner", words);
        words.push(v_mov_b32_e32(4, INLINE_3));
        if opts.iter_limit_clamp {
            words.push(v_cmp_u32(0xC4, INLINE_3, 5));
            words.push(v_cndmask_b32(4, INLINE_0, 4));
        }
        words.push(s_mov_mask(w64, 34, EXEC_LO));
        if opts.clobber_ray_before_test {
            words.push(v_mov_b32_e32(13, INLINE_0));
        }
        words.push(v_add_u32(10, vgpr(5), 10));
        words.extend_from_slice(&image_bvh64_intersect_ray_v10(22, 16));
        if opts.store_in_walk {
            words.extend_from_slice(&buffer_store_dword(3, 0, 12));
        }
        // Instance check block (`v_cmpx_eq_u32 exec, 6, v5`)
        words.push(v_cmp_u32(0xD2, INLINE_6, 5));
        words.extend_from_slice(&global_load_dword(26, 10, 0));
        if opts.dynamic_mask {
            words.push(v_and_b32(27, sgpr(7), 26));
            words.push(v_cmp_u32(0xD5, INLINE_0, 27));
        } else if opts.mask == 0xFF {
            words.extend_from_slice(&v_cmpx_u32_lit(0xD1, 0x00FF_FFFF, 26));
        } else {
            words.extend_from_slice(&v_and_b32_lit(27, 26, opts.mask << 24));
            words.push(v_cmp_u32(0xD5, INLINE_0, 27));
        }
        words.push(s_mov_mask(w64, EXEC_LO as u8, sgpr(34)));

        // Triangle hit test block `b_tri`:
        match opts.opaque_mode {
            SyntheticOpaque::ForceOpaque => {}
            SyntheticOpaque::CullNonOpaque => {
                words.extend_from_slice(&vop3(0x148, 30, vgpr(25), INLINE_4, INLINE_2));
                words.extend_from_slice(&vop3(0x371, 30, vgpr(30), INLINE_1, INLINE_0));
                words.push(v_cmp_u32(0xD2, INLINE_1, 30)); // v_cmpx_eq_u32 exec, 1, v30
            }
            SyntheticOpaque::DynamicNonOpaque => {
                words.extend_from_slice(&vop3(0x148, 30, vgpr(25), INLINE_4, INLINE_2));
                words.extend_from_slice(&vop3(0x371, 30, vgpr(30), INLINE_1, INLINE_0));
                words.push(v_cmp_u32(0xC2, INLINE_1, 30)); // v_cmp_eq_u32 vcc, 1, v30
                words.push(s_mov_mask(w64, 38, VCC_LO));
            }
            SyntheticOpaque::CullOpaque => {
                words.extend_from_slice(&vop3(0x148, 30, vgpr(25), INLINE_4, INLINE_2));
                words.extend_from_slice(&vop3(0x371, 30, vgpr(30), INLINE_1, INLINE_0));
                words.push(v_cmp_u32(0xD5, INLINE_1, 30)); // v_cmpx_ne_u32 exec, 1, v30
            }
            SyntheticOpaque::DynamicCullOpaqueFlags => {
                words.push(v_cmp_u32(0xC5, INLINE_0, 25));
                words.extend_from_slice(&vop3_lit0(0x101, 30, 0x80, INLINE_64, VCC_LO));
            }
        }

        match opts.cull_mode {
            SyntheticCull::None => {}
            SyntheticCull::BackFacing => {
                words.push(v_mul_i32_i24(30, INLINE_1, 25));
                words.extend_from_slice(&v_mul_i32_i24_sdwa_word1_sext(31, 23, 30));
            }
            SyntheticCull::FrontFacing => {
                words.push(v_mul_i32_i24(30, INLINE_NEG1, 25));
                words.extend_from_slice(&v_mul_i32_i24_sdwa_word1_sext(31, 23, 30));
            }
            SyntheticCull::DynamicFlags => {
                words.push(v_mul_i32_i24(30, sgpr(7), 25));
                words.extend_from_slice(&v_mul_i32_i24_sdwa_word1_sext(31, 23, 30));
            }
        }

        // v28 = 1.0 / v23 (den), v29 = v28 * v22 (hitT)
        words.push(v_rcp_f32(28, vgpr(23)));
        words.push(v_mul_legacy_f32(29, vgpr(28), 22));
        if opts.write_tmin_in_walk {
            if let Some(treg) = opts.tmin_reg {
                words.push(v_mov_b32_e32(treg, INLINE_0));
            }
            if let Some(sreg) = active_tmin_sreg {
                words.push(s_mov_b32(sreg, INLINE_0));
            }
        }
        let tmin_op = if opts.wrong_tmin_polarity { 0x01 } else { 0x04 };
        if let Some(treg) = opts.tmin_reg {
            words.push(v_cmp_f32(tmin_op, vgpr(treg), 29));
        } else if let Some(sreg) = active_tmin_sreg {
            words.push(v_cmp_f32(tmin_op, sgpr(sreg), 29));
        } else {
            words.extend_from_slice(&v_cmp_f32_lit(tmin_op, 0.25, 29));
        }
        words.push(s_mov_mask(w64, 36, VCC_LO));
        words.push(v_cmp_f32(0x06, vgpr(29), 12)); // v_cmp_ge_f32 vcc, v29, v12
        words.push(s_or_mask(w64, VCC_LO as u8, VCC_LO, sgpr(36)));

        if opts.opaque_mode == SyntheticOpaque::DynamicNonOpaque {
            words.push(s_or_mask(w64, 40, sgpr(38), VCC_LO));
            words.extend_from_slice(&vop3(0x101, 4, INLINE_1, INLINE_3, sgpr(40)));
            words.extend_from_slice(&vop3(0x101, 31, vgpr(3), vgpr(5), sgpr(38)));
            words.push(v_cndmask_b32(3, vgpr(31), 3));
        } else {
            if opts.accept_first_hit {
                words.extend_from_slice(&vop3(0x101, 4, INLINE_0, INLINE_3, VCC_LO));
            } else if !opts.iter_limit_clamp {
                words.push(v_mov_b32_e32(4, INLINE_3));
            }
            words.push(v_cndmask_b32(3, vgpr(5), 3));
        }
        words.push(v_cndmask_b32(12, vgpr(29), 12));

        // Inner latch (`v_cmpx_ne_u32 exec, 3, v4`):
        words.push(v_cmp_u32(0xD5, INLINE_3, 4));
        words.push(s_andn2_mask(w64, 32, sgpr(32), EXEC_LO));
        if w64 {
            words.push(s_mov_mask(true, EXEC_LO as u8, sgpr(32)));
            branch(words, fixups, s_cbranch_execnz, "B_inner_back");
        } else {
            branch(words, fixups, s_cbranch_scc1, "B_inner_back");
        }

        // Outer latch:
        words.push(s_mov_mask(w64, EXEC_LO as u8, sgpr(26)));
        words.push(v_cmp_u32(0xC5, INLINE_0, 4));
        words.extend_from_slice(&vop3(0x101, 27, INLINE_0, INLINE_NEG1, VCC_LO));
        words.push(s_mov_mask(w64, EXEC_LO as u8, sgpr(24)));
        words.push(v_cmp_u32(0xC2, INLINE_NEG1, 27));
        if w64 {
            words.push(s_andn2_mask(true, 22, sgpr(22), VCC_LO));
            words.push(s_mov_mask(true, EXEC_LO as u8, sgpr(22)));
            branch(words, fixups, s_cbranch_execnz, "B_back");
        } else {
            words.push(s_and_saveexec_mask(false, 34, VCC_LO));
            words.push(s_andn2_mask(false, 22, sgpr(22), EXEC_LO));
            branch(words, fixups, s_cbranch_scc1, "B_back");
        }

        // X (post-walk exit):
        mark(labels, "X", words);
        if !opts.drop_exec_restore_at_x {
            words.push(s_mov_mask(w64, EXEC_LO as u8, sgpr(20)));
        }
    }

    fn finish_native(
        mut words: Vec<u32>,
        fixups: Vec<(usize, String)>,
        labels: &std::collections::HashMap<String, usize>,
        wave64: bool,
        with_root_cbv: bool,
    ) -> NativeProgram {
        for (pos, label) in fixups {
            let target = labels[&label] as isize;
            let disp = (target - (pos as isize + 1)) as i16;
            words[pos] = (words[pos] & 0xFFFF_0000) | (disp as u16 as u32);
        }

        let mut layout = Vec::new();
        let mut used = Vec::new();
        if with_root_cbv {
            layout.push(RootParam {
                root: RootType::Descriptor,
                table_offset_dwords: 0,
                sgprs: 2,
                base_register: 0,
                user_data: 2,
                slot: 0,
            });
            used.push(UsedResource {
                kind: ResourceType::Cbv,
                root: RootType::Descriptor,
                table_offset_dwords: 0,
                lower_bound: 0,
                stride: 0,
                dwords: 2,
                user_data: 2,
                slot: 0,
            });
        }
        layout.push(RootParam {
            root: RootType::Table,
            table_offset_dwords: 0,
            sgprs: 1,
            base_register: 0,
            user_data: 4,
            slot: 1,
        });
        used.push(UsedResource {
            kind: ResourceType::Srv,
            root: RootType::Table,
            table_offset_dwords: 0,
            lower_bound: 0,
            stride: 4,
            dwords: 4,
            user_data: 4,
            slot: 1,
        });
        used.push(UsedResource {
            kind: ResourceType::Uav,
            root: RootType::Table,
            table_offset_dwords: 8,
            lower_bound: 0,
            stride: 4,
            dwords: 4,
            user_data: 4,
            slot: 1,
        });

        NativeProgram {
            stage: HwStage::Cs,
            wave64,
            vgprs: 32,
            layout,
            used,
            io: StageIo::Cs(ComputeIo {
                rsrc2: 6 << 1,
                threads: if wave64 { [64, 1, 1] } else { [32, 1, 1] },
            }),
            code: words.iter().flat_map(|w| w.to_le_bytes()).collect(),
        }
    }

    fn emit_preamble(words: &mut Vec<u32>, cb_tmin: bool, load_dyn_s7: bool) {
        words.push(s_mov_b32(5, INLINE_0));
        words.extend_from_slice(&s_load_dwordx4(8, 4, 0));
        words.extend_from_slice(&s_load_dwordx4(12, 4, 0x20));
        if cb_tmin || load_dyn_s7 {
            words.push(s_mov_b32(28, sgpr(2)));
            words.push(s_mov_b32(29, sgpr(3)));
            words.push(s_mov_b32(30, INLINE_NEG1));
            words.extend_from_slice(&s_mov_b32_lit(31, 0x0080_7FAC));
        }
        if cb_tmin {
            words.extend_from_slice(&s_buffer_load_dword(6, 28, 0));
        }
        if load_dyn_s7 {
            words.extend_from_slice(&s_buffer_load_dword(7, 28, 4));
        }
        words.push(0xBF8C_C07F); // s_waitcnt lgkmcnt(0)
        // Valid 4-dword BVH resource descriptor in s[16:19] (`RETURN_BARYCENTRICS` set in word 3)
        // so software-BVH fallback lowering also succeeds cleanly when discovery rejects a walk.
        words.push(s_mov_b32(16, INLINE_0));
        words.extend_from_slice(&s_mov_b32_lit(17, 0x8000_0000));
        words.push(s_mov_b32(18, INLINE_0));
        words.extend_from_slice(&s_mov_b32_lit(19, 0x8100_0000));
    }

    fn build_synthetic_rt_native(opts: SyntheticOpts) -> NativeProgram {
        let mut words: Vec<u32> = Vec::new();
        let mut fixups: Vec<(usize, String)> = Vec::new();
        let mut labels = std::collections::HashMap::<String, usize>::new();
        let load_dyn_s7 =
            opts.dynamic_mask || opts.cull_mode == SyntheticCull::DynamicFlags;
        let with_root_cbv = opts.cb_tmin || load_dyn_s7;

        emit_preamble(&mut words, opts.cb_tmin, load_dyn_s7);
        if opts.unlisted_view_load {
            words.push(s_or_mask(false, 0, sgpr(8), INLINE_0));
            words.push(v_mov_b32_e32(1, sgpr(0)));
            words.push(v_mov_b32_e32(2, sgpr(9)));
            words.extend_from_slice(&global_load_dword(30, 1, 64));
        }

        emit_single_walk(&mut words, &mut fixups, &mut labels, "s0", opts, false);

        if opts.leak_cond_after_x {
            words.extend_from_slice(&buffer_store_dword(4, 0, 12));
        } else if opts.bad_hit_use_after_x {
            words.push(v_add_u32(1, INLINE_3, 3));
            words.extend_from_slice(&buffer_store_dword(1, 0, 12));
        } else {
            words.push(v_cmp_u32(0xC5, INLINE_0, 3));
            words.push(v_cndmask_b32(1, INLINE_0, 12));
            words.extend_from_slice(&buffer_store_dword(1, 0, 12));
        }
        words.push(S_ENDPGM);

        finish_native(words, fixups, &labels, opts.wave64, with_root_cbv)
    }

    fn build_two_sequential_sites_native() -> NativeProgram {
        let mut words: Vec<u32> = Vec::new();
        let mut fixups: Vec<(usize, String)> = Vec::new();
        let mut labels = std::collections::HashMap::<String, usize>::new();

        emit_preamble(&mut words, false, false);

        // Site 1: first-hit occlusion query (`FORCE_OPAQUE | ACCEPT_FIRST_HIT_AND_END_SEARCH`, mask 0xFF).
        emit_single_walk(
            &mut words,
            &mut fixups,
            &mut labels,
            "s1",
            SyntheticOpts {
                mask: 0xFF,
                accept_first_hit: true,
                ..Default::default()
            },
            false,
        );
        words.push(v_cmp_u32(0xC5, INLINE_0, 3));
        words.extend_from_slice(&vop3(0x101, 7, INLINE_0, INLINE_1, VCC_LO));

        // Site 2: closest-hit back-face-culled query (`FORCE_OPAQUE | CULL_BACK_FACING_TRIANGLES`, mask 0x55).
        emit_single_walk(
            &mut words,
            &mut fixups,
            &mut labels,
            "s2",
            SyntheticOpts {
                mask: 0x55,
                cull_mode: SyntheticCull::BackFacing,
                ..Default::default()
            },
            true,
        );
        words.push(v_cmp_u32(0xC5, INLINE_0, 3));
        words.push(v_cndmask_b32(1, vgpr(7), 12));
        words.extend_from_slice(&buffer_store_dword(1, 0, 12));
        words.push(S_ENDPGM);

        finish_native(words, fixups, &labels, false, false)
    }

    /// Packages a synthetic compute [`NativeProgram`] into a console `DXBC`/`XDAT`/`XBCH`/`FSSM`
    /// container for full end-to-end [`translate`] verification with zero external SDK dependency.
    fn pack_native_compute(native: &NativeProgram) -> Vec<u8> {
        fn write_u32(bytes: &mut [u8], at: usize, value: u32) {
            bytes[at..at + 4].copy_from_slice(&value.to_le_bytes());
        }
        fn write_u64(bytes: &mut [u8], at: usize, value: u64) {
            bytes[at..at + 8].copy_from_slice(&value.to_le_bytes());
        }
        fn raw_root(root: RootType) -> u32 {
            match root {
                RootType::Constants => 0,
                RootType::Descriptor => 1,
                RootType::Table => 3,
                RootType::ImmediateSampler => 4,
                RootType::ResourceHeap => 5,
                RootType::SamplerHeap => 6,
                RootType::Other(n) => n,
            }
        }
        fn raw_kind(kind: ResourceType) -> u8 {
            match kind {
                ResourceType::Srv => 0,
                ResourceType::Sampler => 1,
                ResourceType::Cbv => 2,
                ResourceType::Uav => 3,
                ResourceType::Other(n) => n,
            }
        }

        let StageIo::Cs(cs) = native.io else {
            panic!("pack_native_compute expects a compute program");
        };
        const COMPUTE_RECORD: usize = 0x68;
        const STAGE_DATA: usize = COMPUTE_RECORD + 0x54;
        const ROOT_LAYOUT: usize = STAGE_DATA + 0x34;
        let used_table = ROOT_LAYOUT + 20 * native.layout.len();
        let code_at = used_table + 20 * native.used.len();

        let mut payload = vec![0u8; code_at];
        write_u64(&mut payload, 0, 6);
        for slot in [0x08, 0x10, 0x18, 0x20, 0x28, 0x30, 0x48] {
            write_u64(&mut payload, slot, 0xDEAD_BEEF_DEAD_BEEF);
        }
        write_u64(&mut payload, 0x60, COMPUTE_RECORD as u64);
        write_u64(&mut payload, COMPUTE_RECORD, code_at as u64);
        write_u64(&mut payload, COMPUTE_RECORD + 8, native.code.len() as u64);
        write_u32(
            &mut payload,
            COMPUTE_RECORD + 0x14,
            if native.wave64 { 0 } else { 1 << 5 },
        );
        write_u64(&mut payload, COMPUTE_RECORD + 0x28, ROOT_LAYOUT as u64);
        write_u64(&mut payload, COMPUTE_RECORD + 0x30, used_table as u64);
        write_u32(&mut payload, COMPUTE_RECORD + 0x38, native.layout.len() as u32);
        write_u32(&mut payload, COMPUTE_RECORD + 0x3C, native.used.len() as u32);
        write_u32(&mut payload, COMPUTE_RECORD + 0x50, u32::from(native.vgprs));
        write_u32(&mut payload, STAGE_DATA + 0x24, cs.rsrc2);
        write_u32(&mut payload, STAGE_DATA + 0x28, cs.threads[0]);
        write_u32(&mut payload, STAGE_DATA + 0x2C, cs.threads[1]);
        write_u32(&mut payload, STAGE_DATA + 0x30, cs.threads[2]);

        for (idx, p) in native.layout.iter().enumerate() {
            let at = ROOT_LAYOUT + 20 * idx;
            write_u32(&mut payload, at, raw_root(p.root));
            write_u32(&mut payload, at + 4, p.table_offset_dwords);
            write_u32(&mut payload, at + 8, p.sgprs);
            write_u32(&mut payload, at + 12, p.base_register);
            payload[at + 16] = p.user_data;
            payload[at + 17] = p.slot;
        }
        for (idx, u) in native.used.iter().enumerate() {
            let at = used_table + 20 * idx;
            payload[at] = raw_kind(u.kind);
            payload[at + 1] = raw_root(u.root) as u8;
            write_u32(&mut payload, at + 4, u.table_offset_dwords);
            write_u32(&mut payload, at + 8, u.lower_bound);
            write_u32(&mut payload, at + 12, u.stride);
            payload[at + 16] = u.dwords;
            payload[at + 17] = u.user_data;
            payload[at + 18] = u.slot;
        }
        payload.extend_from_slice(&native.code);

        let mut fssm = b"FSSM".to_vec();
        fssm.extend(0x101_u32.to_le_bytes());
        fssm.extend((payload.len() as u64).to_le_bytes());
        fssm.extend(payload);
        let mut compressed = vec![0; zlib_rs::compress_bound(fssm.len())];
        let (packed, status) =
            zlib_rs::compress_slice(&mut compressed, &fssm, Default::default());
        assert_eq!(status, zlib_rs::ReturnCode::Ok);

        const DXIL_PART: usize = 36;
        const PART_DATA: usize = DXIL_PART + 8;
        const XDAT: usize = PART_DATA + 24;
        const NATIVE_BLOB: usize = XDAT + 24;

        let mut container = vec![0u8; NATIVE_BLOB];
        container[..4].copy_from_slice(b"DXBC");
        write_u32(&mut container, 20, 1);
        write_u32(&mut container, 28, 1);
        write_u32(&mut container, 32, DXIL_PART as u32);
        container[DXIL_PART..DXIL_PART + 4].copy_from_slice(b"DXIL");
        write_u32(&mut container, PART_DATA, 0x50066);
        container[PART_DATA + 8..PART_DATA + 12].copy_from_slice(b"DXIL");
        write_u32(&mut container, PART_DATA + 12, 0x106);
        container[XDAT..XDAT + 4].copy_from_slice(b"XDAT");
        write_u32(&mut container, XDAT + 4, 1);
        write_u32(&mut container, XDAT + 8, 0x24);
        write_u32(&mut container, XDAT + 12, 0x0d);
        write_u32(&mut container, XDAT + 16, (NATIVE_BLOB - PART_DATA) as u32);
        write_u32(&mut container, XDAT + 20, (24 + packed.len()) as u32);
        container.extend(b"XBCH");
        container.extend(3_u32.to_le_bytes());
        container.extend((packed.len() as u64).to_le_bytes());
        container.extend((fssm.len() as u64).to_le_bytes());
        container.extend_from_slice(packed);

        let size = container.len().next_multiple_of(4);
        container.resize(size, 0);
        write_u32(&mut container, 24, size as u32);
        write_u32(&mut container, DXIL_PART + 4, (size - PART_DATA) as u32);
        write_u32(&mut container, PART_DATA + 4, ((size - PART_DATA) / 4) as u32);
        container
    }

    #[test]
    fn autodiscover_synthetic_valid_and_negative_controls() {
        // Baseline positive synthetic walk (`mask = 0xAA`, `Const(0.25)` tmin).
        let ok_native = build_synthetic_rt_native(SyntheticOpts::default());
        let ok_prog = crate::spill::build(&ok_native).expect("decode synthetic RT walk");
        let plan = sites::plan(0xDEAD_0001, &ok_native, &ok_prog)
            .expect("should attempt auto-discovery")
            .expect("valid synthetic walk should pass all site checks");
        assert_eq!(plan.len(), 1);
        let q = sites::apply(&plan, &ok_prog).expect("apply auto plan");
        assert!(sites::loops_kept(&ok_native, &ok_prog, &q));

        // Positive 2: `mask = 0xFF`, `accept_first_hit = true`, VGPR `tmin = v6` (`Tmin::Reg`).
        let ok2_native = build_synthetic_rt_native(SyntheticOpts {
            mask: 0xFF,
            accept_first_hit: true,
            tmin_reg: Some(6),
            write_tmin_in_walk: false,
            ..Default::default()
        });
        let ok2_prog = crate::spill::build(&ok2_native).expect("decode synthetic RT walk 2");
        let plan2 = sites::plan(0xDEAD_0010, &ok2_native, &ok2_prog)
            .expect("should attempt auto-discovery")
            .expect("valid synthetic walk with accept_first_hit + VGPR tmin should pass");
        assert_eq!(plan2.len(), 1);
        let q2 = sites::apply(&plan2, &ok2_prog).expect("apply auto plan 2");
        assert!(sites::loops_kept(&ok2_native, &ok2_prog, &q2));

        // Positive 3: Scalar `tmin = s6` (`Tmin::SReg`).
        let ok3_native = build_synthetic_rt_native(SyntheticOpts {
            mask: 0x55,
            tmin_sreg: Some(6),
            ..Default::default()
        });
        let ok3_prog = crate::spill::build(&ok3_native).expect("decode synthetic RT walk 3");
        let discovered3 = super::discover(&ok3_native, &ok3_prog).expect("discover SReg tmin");
        assert_eq!(discovered3.len(), 1);
        assert!(
            matches!(discovered3[0].tmin, sites::Tmin::SReg { reg: 6, .. }),
            "expected Tmin::SReg {{ reg: 6, .. }}, got {:?}",
            discovered3[0].tmin
        );
        let plan3 = sites::plan(0xDEAD_0011, &ok3_native, &ok3_prog)
            .expect("should attempt auto-discovery")
            .expect("valid synthetic walk with SGPR tmin should pass");
        assert_eq!(plan3.len(), 1);
        let q3 = sites::apply(&plan3, &ok3_prog).expect("apply auto plan 3");
        assert!(sites::loops_kept(&ok3_native, &ok3_prog, &q3));

        // Switch & thread-local suppression checks (`LARP_RT_DISCOVER` + `without_autodiscover`).
        assert!(crate::SWITCHES.contains(&"LARP_RT_DISCOVER"));
        assert!(sites::parse_rt_discover(None));
        assert!(sites::parse_rt_discover(Some("1")));
        assert!(!sites::parse_rt_discover(Some("0")));
        assert!(!sites::parse_rt_discover(Some("off")));
        assert!(!sites::parse_rt_discover(Some("FALSE")));
        assert!(
            sites::without_autodiscover(|| sites::plan(0xDEAD_0001, &ok_native, &ok_prog))
                .is_none()
        );
        assert!(
            sites::plan(0xDEAD_0001, &ok_native, &ok_prog)
                .unwrap()
                .is_ok()
        );

        // Negative 0: No BVH test at all -> `plan` must return `None` immediately.
        let mut no_bvh_native = build_synthetic_rt_native(SyntheticOpts::default());
        no_bvh_native.code = [
            s_load_dwordx4(8, 4, 0),
            [v_mov_b32_e32(0, INLINE_0), S_ENDPGM],
        ]
        .concat()
        .iter()
        .flat_map(|w| w.to_le_bytes())
        .collect();
        let no_bvh_prog = crate::spill::build(&no_bvh_native).unwrap();
        assert!(sites::plan(0xDEAD_0000, &no_bvh_native, &no_bvh_prog).is_none());

        // Negative 1..16: Structural / semantic violations must be rejected cleanly.
        let negatives: &[(&str, SyntheticOpts)] = &[
            (
                "wave64",
                SyntheticOpts {
                    wave64: true,
                    ..Default::default()
                },
            ),
            (
                "ahs_in_back",
                SyntheticOpts {
                    include_ahs_in_back: true,
                    ..Default::default()
                },
            ),
            (
                "leak_cond_after_x",
                SyntheticOpts {
                    leak_cond_after_x: true,
                    ..Default::default()
                },
            ),
            (
                "store_in_walk",
                SyntheticOpts {
                    store_in_walk: true,
                    ..Default::default()
                },
            ),
            (
                "bad_hit_use_after_x",
                SyntheticOpts {
                    bad_hit_use_after_x: true,
                    ..Default::default()
                },
            ),
            (
                "drop_exec_restore_at_x",
                SyntheticOpts {
                    drop_exec_restore_at_x: true,
                    ..Default::default()
                },
            ),
            (
                "unlisted_view_load",
                SyntheticOpts {
                    unlisted_view_load: true,
                    ..Default::default()
                },
            ),
            (
                "vgpr_tmin_written_in_walk",
                SyntheticOpts {
                    tmin_reg: Some(6),
                    write_tmin_in_walk: true,
                    ..Default::default()
                },
            ),
            (
                "sgpr_tmin_written_in_walk",
                SyntheticOpts {
                    tmin_sreg: Some(6),
                    write_tmin_in_walk: true,
                    ..Default::default()
                },
            ),
            (
                "clobber_ray_before_test",
                SyntheticOpts {
                    clobber_ray_before_test: true,
                    ..Default::default()
                },
            ),
            (
                "wrong_tmin_polarity",
                SyntheticOpts {
                    wrong_tmin_polarity: true,
                    ..Default::default()
                },
            ),
            (
                "iter_limit_clamp",
                SyntheticOpts {
                    iter_limit_clamp: true,
                    ..Default::default()
                },
            ),
            (
                "zero_instance_mask",
                SyntheticOpts {
                    mask: 0,
                    ..Default::default()
                },
            ),
            (
                "dynamic_instance_mask",
                SyntheticOpts {
                    dynamic_mask: true,
                    ..Default::default()
                },
            ),
            (
                "dynamic_cull_ray_flags",
                SyntheticOpts {
                    cull_mode: SyntheticCull::DynamicFlags,
                    ..Default::default()
                },
            ),
            (
                "dynamic_cull_opaque_ray_flags",
                SyntheticOpts {
                    opaque_mode: SyntheticOpaque::DynamicCullOpaqueFlags,
                    ..Default::default()
                },
            ),
            (
                "cull_opaque_without_ahs",
                SyntheticOpts {
                    opaque_mode: SyntheticOpaque::CullOpaque,
                    ..Default::default()
                },
            ),
        ];

        for (idx, &(name, opts)) in negatives.iter().enumerate() {
            let n = build_synthetic_rt_native(opts);
            let p = crate::spill::build(&n).unwrap_or_else(|e| panic!("{name}: build failed: {e}"));
            assert!(
                sites::plan(0xDEAD_0100 + idx as u64, &n, &p)
                    .unwrap_or_else(|| panic!("{name}: expected Some(Err)"))
                    .is_err(),
                "{name}: negative control must be rejected by auto-discovery"
            );
        }
    }

    #[test]
    fn autodiscover_synthetic_end_to_end_translation_and_fallbacks() {
        let mut validator = Validator::default_path().and_then(|p| Validator::load(Some(&p)).ok());

        let positive_cases: Vec<(&str, NativeProgram, usize, u32)> = vec![
            (
                "first_hit_ff",
                build_synthetic_rt_native(SyntheticOpts {
                    mask: 0xFF,
                    accept_first_hit: true,
                    ..Default::default()
                }),
                1,
                sites::FORCE_OPAQUE | sites::ACCEPT_FIRST_HIT_AND_END_SEARCH,
            ),
            (
                "cb_tmin_cull_back",
                build_synthetic_rt_native(SyntheticOpts {
                    mask: 0xAA,
                    cb_tmin: true,
                    cull_mode: SyntheticCull::BackFacing,
                    ..Default::default()
                }),
                1,
                sites::FORCE_OPAQUE | sites::CULL_BACK_FACING_TRIANGLES,
            ),
            (
                "vgpr_tmin_cull_front",
                build_synthetic_rt_native(SyntheticOpts {
                    mask: 0xFF,
                    tmin_reg: Some(6),
                    cull_mode: SyntheticCull::FrontFacing,
                    ..Default::default()
                }),
                1,
                sites::FORCE_OPAQUE | sites::CULL_FRONT_FACING_TRIANGLES,
            ),
            (
                "cull_non_opaque",
                build_synthetic_rt_native(SyntheticOpts {
                    mask: 0xFF,
                    opaque_mode: SyntheticOpaque::CullNonOpaque,
                    ..Default::default()
                }),
                1,
                sites::CULL_NON_OPAQUE,
            ),
            (
                "empty_proceed_no_opaque_flag",
                build_synthetic_rt_native(SyntheticOpts {
                    mask: 0x7F,
                    opaque_mode: SyntheticOpaque::DynamicNonOpaque,
                    ..Default::default()
                }),
                1,
                0,
            ),
            (
                "two_sequential_sites",
                build_two_sequential_sites_native(),
                2,
                sites::FORCE_OPAQUE | sites::ACCEPT_FIRST_HIT_AND_END_SEARCH,
            ),
        ];

        for (name, expected_native, expected_sites, expected_first_flags) in &positive_cases {
            let bytes = pack_native_compute(expected_native);
            let c = crate::Container::parse(&bytes).expect("parse synthetic container");
            let native = translated_program(&c).expect("parse synthetic native program");
            let p = crate::spill::build(&native).expect("build SSA IR");
            let discovered = super::discover(&native, &p)
                .unwrap_or_else(|e| panic!("{name}: discover failed: {e}"));
            assert_eq!(discovered.len(), *expected_sites, "{name}: site count");
            assert_eq!(
                discovered[0].flags, *expected_first_flags,
                "{name}: unexpected first site flags {:#x}",
                discovered[0].flags
            );
            if *name == "cb_tmin_cull_back" {
                assert!(
                    matches!(discovered[0].tmin, sites::Tmin::SReg { reg: 6, .. }),
                    "{name}: expected CBV-loaded Tmin::SReg(s6), got {:?}",
                    discovered[0].tmin
                );
            }
            if *name == "two_sequential_sites" {
                assert_eq!(
                    discovered[1].flags,
                    sites::FORCE_OPAQUE | sites::CULL_BACK_FACING_TRIANGLES
                );
                assert_eq!(discovered[1].mask, 0x55);
            }

            let plan = sites::plan(crate::emit::by_hash::hash(&c), &native, &p)
                .unwrap_or_else(|| panic!("{name}: expected auto-discovery plan"))
                .unwrap_or_else(|e| panic!("{name}: auto-discovery failed: {e}"));
            assert_eq!(plan.len(), *expected_sites, "{name}: plan site count");

            let mut shader =
                translate(&bytes).unwrap_or_else(|e| panic!("{name}: translate failed: {e}"));
            assert!(
                shader.root_srvs.iter().any(|&s| sites::is_rtas_slot(s)),
                "{name}: host RTAS slot missing after translation"
            );
            let names = crate::emit::lower::int_image_load_tests::dxil_names(&shader.dxil);
            assert!(
                names.iter().any(|n| n == "dx.op.rayQuery_TraceRayInline")
                    && names.iter().any(|n| n == "dx.op.allocateRayQuery")
                    && names.iter().any(|n| n == "dx.op.binary.f32"),
                "{name}: expected host DXIL ray query intrinsics + FMax clamp, got {names:?}"
            );
            if let Some(ref mut v) = validator {
                v.validate(&mut shader.dxil)
                    .unwrap_or_else(|e| panic!("{name}: dxil.dll validation failed: {e}"));
            }
        }

        // Negative end-to-end cases: MUST NOT auto-substitute, and MUST still translate cleanly
        // via software BVH without binding host RTAS.
        let negative_cases: &[(&str, SyntheticOpts)] = &[
            (
                "neg_ahs_body",
                SyntheticOpts {
                    include_ahs_in_back: true,
                    ..Default::default()
                },
            ),
            (
                "neg_dynamic_cull_flags_and_mask",
                SyntheticOpts {
                    dynamic_mask: true,
                    cull_mode: SyntheticCull::DynamicFlags,
                    ..Default::default()
                },
            ),
            (
                "neg_dynamic_cull_opaque_flags",
                SyntheticOpts {
                    opaque_mode: SyntheticOpaque::DynamicCullOpaqueFlags,
                    ..Default::default()
                },
            ),
            (
                "neg_dynamic_mask_only",
                SyntheticOpts {
                    dynamic_mask: true,
                    ..Default::default()
                },
            ),
            (
                "neg_zero_instance_mask",
                SyntheticOpts {
                    mask: 0,
                    ..Default::default()
                },
            ),
            (
                "neg_unsupported_hit_pointer_use",
                SyntheticOpts {
                    bad_hit_use_after_x: true,
                    ..Default::default()
                },
            ),
            (
                "neg_wave64",
                SyntheticOpts {
                    wave64: true,
                    ..Default::default()
                },
            ),
            (
                "neg_cull_opaque_no_ahs",
                SyntheticOpts {
                    opaque_mode: SyntheticOpaque::CullOpaque,
                    ..Default::default()
                },
            ),
            (
                "neg_iteration_limit",
                SyntheticOpts {
                    iter_limit_clamp: true,
                    ..Default::default()
                },
            ),
        ];

        for &(name, opts) in negative_cases {
            let bytes = pack_native_compute(&build_synthetic_rt_native(opts));
            let c = crate::Container::parse(&bytes).expect("parse negative synthetic container");
            let native = translated_program(&c).expect("parse negative synthetic native program");
            let p = crate::spill::build(&native).expect("build SSA IR");
            assert!(
                sites::substituted(&c, &native, &p).is_none(),
                "{name}: negative case MUST NOT be auto-substituted"
            );
            let mut shader = translate(&bytes)
                .unwrap_or_else(|e| panic!("{name}: software-BVH fallback translate failed: {e}"));
            assert!(
                !shader.root_srvs.iter().any(|&s| sites::is_rtas_slot(s)),
                "{name}: negative case should fall back to software BVH without host RTAS"
            );
            if let Some(ref mut v) = validator {
                v.validate(&mut shader.dxil)
                    .unwrap_or_else(|e| panic!("{name}: fallback dxil.dll validation failed: {e}"));
            }
        }
    }
}
