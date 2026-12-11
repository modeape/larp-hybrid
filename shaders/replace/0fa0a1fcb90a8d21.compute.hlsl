// 0fa0a1fcb90a8d21, compute: RaytraceVBuffer_ShaderBinning, the V-buffer of traced hits (32-bit node-test
// form, no far structure).
//
// The layer's translation of the console program, turned into HLSL with its walks of the console's
// ray-tracing structure left in (dxil-spirv, then SPIRV-Cross),
// with its bindings restored as the translation makes them (README "Bindings": heap views through
// ResourceDescriptorHeap typed as the translation's handles, at the slots the translation reads from the
// table lists, t252 space1; user data b0 space0 20 dwords; [WaveSize(32)] [numthreads(32, 1, 1)]), and
// these changes, each marked where it is:
// - the three walks (sites 1-3) are host ray
//   queries of structure views 0 and 1, t248 and t249 space1 (0fa0a1fcb90a8d21.compute.views). Each takes
//   the ray the code holds at the walk's entry: origin o + 0 d (sites 1, 2) or o (site 3), direction d
//   (_999, _1008, _1003), t min 0, t max 10000. The roots before them (header +48) are the constant 1; the
//   walks' group-shared stack is not declared.
//   - site 1 (path A, _173 == 2): view 0 (table at root parameter 1, dword 24; console +0x60).
//     RAY_FLAG_CULL_BACK_FACING_TRIANGLES (the console's cull multiplier 1), mask _973, 0xC5 on this path
//     (the console tests instance +48 & mask << 24). A non-opaque candidate in [0, the committed t) runs
//     the console's body (family A: the record R & 0x1000 / 0x800 / bit 9 / 0x3C000, the alpha test through
//     the record's UV buffer and texture) inside the Proceed() loop and commits where its decision _10857
//     is -1; the records it keeps (_8404, _8412, _8416, _8418, _8430, _8432, _8434 and the alpha counter
//     _8428) are carried from candidate to candidate. Opaque candidates commit as the walk's opaque path
//     does. After X the code reads: _11133 the committed t (10000 on a miss), _11134 the kind (0xFE front,
//     0xFF back; 0 on a miss), _11139/_11140 the barycentrics I/J, _11138/_11141 the triangle and instance
//     pointers (1 on a hit, 0 on a miss), the records (_11132, _11135-_11137, _11142-_11144) and the
//     iteration count _11131 (rq1_n);
//   - site 2 (path B): the same view, flags, ray and t range; mask _973, 0xD5 on this path; the body is
//     family B (R & 0x200 / 0x800 / 0x3C000), decision _5259, records _2958, _2966, _2970, _2972, _2984,
//     _2986 and the counter _2982. After X: _5530 t, _5531 kind, _5535/_5537 I/J, _5536/_5538 the pointers,
//     the records (_5529, _5532-_5534, _5539, _5540), the count _5528 (rq2_n);
//   - site 3: view 1 (dword 48; console +0xC0). RAY_FLAG_FORCE_NON_OPAQUE (the console's opacity is the
//     constant 2; its cull multiplier 0: no culling), mask 0xFF (the console tests instance +48 >
//     0xFFFFFF). Its inline body, for a candidate in [0, the committed t): a front face (kind 0xFE) is not
//     taken and lowers the nearest front t _14581; a back face commits. After X the code reads _17251 the
//     committed t, _17252 the front t, _17253 the count (rq3_n) and _17254 the triangle pointer (1 on a hit);
//     nothing reads structure memory after it;
// - in the bodies of sites 1 and 2 the wave's candidate instance (console s72, s78: the 32-bit form walks
//   the top level with the whole wave) is each lane's own candidate: its pointer (_6910, _1441) and the
//   candidate triangle pointer (_8407, _2961) are 1, and every read through the instance's address is the
//   candidate's field: instance +48 InstanceID, +52 contribution, +60 base 0, triangle +48
//   GeometryIndex << 8, +52/+56 PrimitiveIndex. The candidate's t, barycentrics and kind are the query's
//   (kind 0xFE for a front face);
// - in those bodies the UV buffer is read through the lane's own record +16 (_10390, _4552) and, in site 1,
//   the vertex stride from the lane's own UV buffer header +12 (_10416), not the first active lane's: on the
//   console a wave's lanes are in one instance, on the host they are not; the console's waterfall loops over
//   the wave's textures (the texture size reads) are one read of the lane's own texture;
// - the structure reads after sites 1 and 2 are the committed hit's fields: instance +52 contribution, +60
//   base 0, +112 InstanceIndex, +0/+16/+32 the rows of ObjectToWorld3x4 (the three dwords of each the code
//   reads), triangle +48 GeometryIndex << 8, +52/+56 PrimitiveIndex; the header +60 word is 8355711 and the
//   triangle +60 order byte 0x09, as 6d7fe7745ab9c6d8 gives them (the vertices used as read, slot s holding
//   vertex s);
// - the hit triangle's vertex reads after sites 1 and 2 are the layer's copy of the committed hit's triangle
//   (.views "positions"): the branch (the position test, console `4 > (7 & pointer)`) is taken when the
//   committed hit's instance has a copy that holds its (geometry, primitive), and the console's three loads,
//   at 12 x slot with the order byte 0x09, are the copy's vertices: the load through the order byte's bits
//   1:0 vertex 1 (+12), the 66072 term vertex 0 (+0), bits 3:2 vertex 2 (+24). The normal, the instance
//   transform and the facing test are the title's code. It also counts lanes (u252, from byte 34000; README
//   "Ray tracing"): blocks 0 (site 1) and 1 (site 2), 12 and 13 the facing test;
// - the title's stop: each walk counts its passes per lane (console v21 at sites 1 and 2, v32 at site 3: 0 at
//   E, one more at each top-level pass of the wave and at each of the lane's bottom-level node tests) and,
//   after each bottom-level node test, leaves the walk with its committed hit as it stands where the cap is
//   <= the count (`v_cmp_le_u32 s66, count`: site 1 0x1F24, site 2 0x368C, site 3 0x6294; s66 = cb +0x1AC,
//   _1177, which the title sets to 0xFFFF). Each candidate loop counts per lane, one per candidate from 0
//   (rq1_n, rq2_n, rq3_n), and before a candidate's body ends the query (Abort()) and leaves where _1177 <=
//   the count, so a capped lane has run as many bodies as the cap, as on the console. The count is the walk's
//   count at X (_11131, _5528, _17253), which the code after tests against _1177 as the title does (0x37EC,
//   0x3EA8, 0x6374: a capped lane takes the hit path); the all-ones flag the walk sets at the compare is read
//   only inside the walk. A pass of the console's walk is a node visit and a pass of the loop a candidate,
//   and a ray has at most as many candidates as node visits (unless the host offers a triangle twice, which
//   D3D allows), so this stop never ends a ray the console would not have ended; it may let one go on that
//   the console would have ended. The translator's cap flags (false at sites 1 and 2, site 3's the one it
//   came in with) are its guard on the walks' loops, which the queries do not have;
// - the title memory by address (t254, t255, u253), which only the walks and the reads above used, is not
//   declared: no memory_copy_* call is left.
// The rest is the translation as it came: every name is a number of the decompile; the program's stores,
// their targets and their count are the translation's.
//
// Not established:
// - that the host's facing (CandidateTriangleFrontFace, with the instance's flags) and back-face culling
//   are the console's kind and cull test for every instance state word (its bits 1 and 2-3): the same
//   identification as 6d7fe7745ab9c6d8's;
// - the candidates come in another order than the console's walk visits them: the records the bodies keep
//   and site 3's nearest front t depend on that order as the console's own do.

#include "view_heap_layout.hlsli"

static uint _766;
static bool _20098;

static const uint _138[1186] = { 1065353216u, 0u, 0u, 0u, 1065353216u, 0u, 0u, 0u, 1065353216u, 1065353216u, 0u, 0u, 0u, 1064076126u, 1053028117u, 0u, 3200511765u, 1064076126u, 1065353216u, 0u, 0u, 0u, 1060439283u, 1060439283u, 0u, 3207922931u, 1060439283u, 1065353216u, 0u, 0u, 0u, 1053028117u, 1064076126u, 0u, 3211559774u, 1053028117u, 1064076126u, 0u, 3200511765u, 0u, 1065353216u, 0u, 1053028117u, 0u, 1064076126u, 1064076126u, 1041626649u, 3199534323u, 0u, 1064076126u, 1053028117u, 1053028117u, 3199534323u, 1062896249u, 1064076126u, 1049267156u, 3196750804u, 0u, 1060439283u, 1060439283u, 1053028117u, 3207019892u, 1059536244u, 1064076126u, 1052050675u, 3189110297u, 0u, 1053028117u, 1064076126u, 1053028117u, 3210379897u, 1052050675u, 1060439283u, 0u, 3207922931u, 0u, 1065353216u, 0u, 1060439283u, 0u, 1060439283u, 1060439283u, 1049267156u, 3207019892u, 0u, 1064076126u, 1053028117u, 1060439283u, 3196750804u, 1059536244u, 1060439283u, 1056964607u, 3204448255u, 0u, 1060439283u, 1060439283u, 1060439283u, 3204448255u, 1056964607u, 1060439283u, 1059536244u, 3196750804u, 0u, 1053028117u, 1064076126u, 1060439283u, 3207019892u, 1049267156u, 1053028117u, 0u, 3211559774u, 0u, 1065353216u, 0u, 1064076126u, 0u, 1053028117u, 1053028117u, 1052050675u, 3210379897u, 0u, 1064076126u, 1053028117u, 1064076126u, 3189110297u, 1052050675u, 1053028117u, 1059536244u, 3207019892u, 0u, 1060439283u, 1060439283u, 1064076126u, 3196750804u, 1049267156u, 1053028117u, 1062896249u, 3199534323u, 0u, 1053028117u, 1064076126u, 1064076126u, 3199534323u, 1041626649u, 1064076126u, 1053028117u, 0u, 3200511765u, 1064076126u, 0u, 0u, 0u, 1065353216u, 1064076126u, 1052050675u, 1041626649u, 3200511765u, 1062896249u, 1052050675u, 0u, 3200511765u, 1064076126u, 1064076126u, 1049267156u, 1049267156u, 3200511765u, 1059536244u, 1059536244u, 0u, 3207922931u, 1060439283u, 1064076126u, 1041626649u, 1052050675u, 3200511765u, 1052050675u, 1062896249u, 0u, 3211559774u, 1053028117u, 1062896249u, 1053028117u, 3199534323u, 3199534323u, 1064076126u, 1041626649u, 1053028117u, 0u, 1064076126u, 1062896249u, 1056590556u, 3191375055u, 3199534323u, 1061956009u, 1056590557u, 1053028117u, 3199534323u, 1062896249u, 1062896249u, 1057310186u, 1017691456u, 3199534323u, 1057798906u, 1061273582u, 1053028117u, 3207019892u, 1059536244u, 1062896249u, 1056061568u, 1046445587u, 3199534323u, 1046445586u, 1063836489u, 1053028117u, 3210379897u, 1052050675u, 1059536244u, 1053028117u, 3207019892u, 3196750804u, 1064076126u, 1049267156u, 1060439283u, 0u, 1060439283u, 1059536244u, 1058701946u, 3203008998u, 3196750804u, 1061158911u, 1058701945u, 1060439283u, 3196750804u, 1059536244u, 1059536244u, 1060865944u, 3192123154u, 3196750804u, 1055687518u, 1062746425u, 1060439283u, 3204448255u, 1056964607u, 1059536244u, 1061158911u, 1037308876u, 3196750804u, 1037308878u, 1064633587u, 1060439283u, 3207019892u, 1049267156u, 1052050675u, 1053028117u, 3210379897u, 3189110297u, 1064076126u, 1052050675u, 1064076126u, 0u, 1053028117u, 1052050675u, 1059987764u, 3206832867u, 3189110297u, 1060626308u, 1059987764u, 1064076126u, 3189110297u, 1052050675u, 1052050675u, 1063241827u, 3198843166u, 3189110297u, 1053719272u, 1063730548u, 1064076126u, 3196750804u, 1049267156u, 1052050675u, 1064263151u, 1021081584u, 3189110297u, 1021081584u, 1065166190u, 1064076126u, 3199534323u, 1041626649u, 1060439283u, 1060439283u, 0u, 3207922931u, 1060439283u, 0u, 0u, 0u, 1065353216u, 1060439283u, 1059536244u, 1049267156u, 3207922931u, 1059536244u, 1049267156u, 0u, 3200511765u, 1064076126u, 1060439283u, 1056964607u, 1056964607u, 3207922931u, 1056964607u, 1056964607u, 0u, 3207922931u, 1060439283u, 1060439283u, 1049267156u, 1059536244u, 3207922931u, 1049267156u, 1059536244u, 0u, 3211559774u, 1053028117u, 1059536244u, 1060439283u, 3196750804u, 3207019892u, 1060439283u, 1049267156u, 1053028117u, 0u, 1064076126u, 1059536244u, 1061273582u, 1017691464u, 3207019892u, 1057798906u, 1057310186u, 1053028117u, 3199534323u, 1062896249u, 1059536244u, 1060174789u, 1050544244u, 3207019892u, 1050544244u, 1060174789u, 1053028117u, 3207019892u, 1059536244u, 1059536244u, 1057310186u, 1057798906u, 3207019892u, 1017691464u, 1061273582u, 1053028117u, 3210379897u, 1052050675u, 1056964607u, 1060439283u, 3204448255u, 3204448255u, 1060439283u, 1056964607u, 1060439283u, 0u, 1060439283u, 1056964607u, 1062746425u, 3192123154u, 3204448255u, 1055687518u, 1060865944u, 1060439283u, 3196750804u, 1059536244u, 1056964607u, 1062896248u, 1041626650u, 3204448255u, 1041626650u, 1062896248u, 1060439283u, 3204448255u, 1056964607u, 1056964607u, 1060865944u, 1055687518u, 3204448255u, 3192123154u, 1062746425u, 1060439283u, 3207019892u, 1049267156u, 1049267156u, 1060439283u, 3207019892u, 3196750804u, 1060439283u, 1059536244u, 1064076126u, 0u, 1053028117u, 1049267156u, 1063730548u, 3198843166u, 3196750804u, 1053719272u, 1063241827u, 1064076126u, 3189110297u, 1052050675u, 1049267156u, 1064714670u, 1025238288u, 3196750804u, 1025238288u, 1064714670u, 1064076126u, 3196750804u, 1049267156u, 1049267156u, 1063241827u, 1053719272u, 3196750804u, 3198843166u, 1063730548u, 1064076126u, 3199534323u, 1041626649u, 1053028117u, 1064076126u, 0u, 3211559774u, 1053028117u, 0u, 0u, 0u, 1065353216u, 1053028117u, 1062896249u, 1052050675u, 3211559774u, 1052050675u, 1041626649u, 0u, 3200511765u, 1064076126u, 1053028117u, 1059536244u, 1059536244u, 3211559774u, 1049267156u, 1049267156u, 0u, 3207922931u, 1060439283u, 1053028117u, 1052050675u, 1062896249u, 3211559774u, 1041626649u, 1052050675u, 0u, 3211559774u, 1053028117u, 1052050675u, 1064076126u, 3189110297u, 3210379897u, 1053028117u, 1052050675u, 1053028117u, 0u, 1064076126u, 1052050675u, 1063836489u, 1046445586u, 3210379897u, 1046445587u, 1056061568u, 1053028117u, 3199534323u, 1062896249u, 1052050675u, 1061273582u, 1057798906u, 3210379897u, 1017691456u, 1057310186u, 1053028117u, 3207019892u, 1059536244u, 1052050675u, 1056590557u, 1061956009u, 3210379897u, 3191375055u, 1056590556u, 1053028117u, 3210379897u, 1052050675u, 1049267156u, 1064076126u, 3196750804u, 3207019892u, 1053028117u, 1059536244u, 1060439283u, 0u, 1060439283u, 1049267156u, 1064633587u, 1037308878u, 3207019892u, 1037308876u, 1061158911u, 1060439283u, 3196750804u, 1059536244u, 1049267156u, 1062746425u, 1055687518u, 3207019892u, 3192123154u, 1060865944u, 1060439283u, 3204448255u, 1056964607u, 1049267156u, 1058701945u, 1061158911u, 3207019892u, 3203008998u, 1058701946u, 1060439283u, 3207019892u, 1049267156u, 1041626649u, 1064076126u, 3199534323u, 3199534323u, 1053028117u, 1062896249u, 1064076126u, 0u, 1053028117u, 1041626649u, 1065166190u, 1021081584u, 3199534323u, 1021081584u, 1064263151u, 1064076126u, 3189110297u, 1052050675u, 1041626649u, 1063730548u, 1053719272u, 3199534323u, 3198843166u, 1063241827u, 1064076126u, 3196750804u, 1049267156u, 1041626649u, 1059987764u, 1060626308u, 3199534323u, 3206832867u, 1059987764u, 1064076126u, 3199534323u, 1041626649u, 1065353216u, 0u, 0u, 0u, 1065353216u, 0u, 0u, 0u, 1065353216u, 1065353216u, 0u, 0u, 0u, 1064076126u, 1053028117u, 0u, 3200511765u, 1064076126u, 1065353216u, 0u, 0u, 0u, 1060439283u, 1060439283u, 0u, 3207922931u, 1060439283u, 1065353216u, 0u, 0u, 0u, 1053028117u, 1064076126u, 0u, 3211559774u, 1053028117u, 1064076126u, 0u, 3200511765u, 0u, 1065353216u, 0u, 1053028117u, 0u, 1064076126u, 1064076126u, 1041626649u, 3199534323u, 0u, 1064076126u, 1053028117u, 1053028117u, 3199534323u, 1062896249u, 1064076126u, 1049267156u, 3196750804u, 0u, 1060439283u, 1060439283u, 1053028117u, 3207019892u, 1059536244u, 1064076126u, 1052050675u, 3189110297u, 0u, 1053028117u, 1064076126u, 1053028117u, 3210379897u, 1052050675u, 1060439283u, 0u, 3207922931u, 0u, 1065353216u, 0u, 1060439283u, 0u, 1060439283u, 1060439283u, 1049267156u, 3207019892u, 0u, 1064076126u, 1053028117u, 1060439283u, 3196750804u, 1059536244u, 1060439283u, 1056964607u, 3204448255u, 0u, 1060439283u, 1060439283u, 1060439283u, 3204448255u, 1056964607u, 1060439283u, 1059536244u, 3196750804u, 0u, 1053028117u, 1064076126u, 1060439283u, 3207019892u, 1049267156u, 1053028117u, 0u, 3211559774u, 0u, 1065353216u, 0u, 1064076126u, 0u, 1053028117u, 1053028117u, 1052050675u, 3210379897u, 0u, 1064076126u, 1053028117u, 1064076126u, 3189110297u, 1052050675u, 1053028117u, 1059536244u, 3207019892u, 0u, 1060439283u, 1060439283u, 1064076126u, 3196750804u, 1049267156u, 1053028117u, 1062896249u, 3199534323u, 0u, 1053028117u, 1064076126u, 1064076126u, 3199534323u, 1041626649u, 1064076126u, 1053028117u, 0u, 3200511765u, 1064076126u, 0u, 0u, 0u, 1065353216u, 1064076126u, 1052050675u, 1041626649u, 3200511765u, 1062896249u, 1052050675u, 0u, 3200511765u, 1064076126u, 1064076126u, 1049267156u, 1049267156u, 3200511765u, 1059536244u, 1059536244u, 0u, 3207922931u, 1060439283u, 1064076126u, 1041626649u, 1052050675u, 3200511765u, 1052050675u, 1062896249u, 0u, 3211559774u, 1053028117u, 1062896249u, 1053028117u, 3199534323u, 3199534323u, 1064076126u, 1041626649u, 1053028117u, 0u, 1064076126u, 1062896249u, 1056590556u, 3191375055u, 3199534323u, 1061956009u, 1056590557u, 1053028117u, 3199534323u, 1062896249u, 1062896249u, 1057310186u, 1017691456u, 3199534323u, 1057798906u, 1061273582u, 1053028117u, 3207019892u, 1059536244u, 1062896249u, 1056061568u, 1046445587u, 3199534323u, 1046445586u, 1063836489u, 1053028117u, 3210379897u, 1052050675u, 1059536244u, 1053028117u, 3207019892u, 3196750804u, 1064076126u, 1049267156u, 1060439283u, 0u, 1060439283u, 1059536244u, 1058701946u, 3203008998u, 3196750804u, 1061158911u, 1058701945u, 1060439283u, 3196750804u, 1059536244u, 1059536244u, 1060865944u, 3192123154u, 3196750804u, 1055687518u, 1062746425u, 1060439283u, 3204448255u, 1056964607u, 1059536244u, 1061158911u, 1037308876u, 3196750804u, 1037308878u, 1064633587u, 1060439283u, 3207019892u, 1049267156u, 1052050675u, 1053028117u, 3210379897u, 3189110297u, 1064076126u, 1052050675u, 1064076126u, 0u, 1053028117u, 1052050675u, 1059987764u, 3206832867u, 3189110297u, 1060626308u, 1059987764u, 1064076126u, 3189110297u, 1052050675u, 1052050675u, 1063241827u, 3198843166u, 3189110297u, 1053719272u, 1063730548u, 1064076126u, 3196750804u, 1049267156u, 1052050675u, 1064263151u, 1021081584u, 3189110297u, 1021081584u, 1065166190u, 1064076126u, 3199534323u, 1041626649u, 1060439283u, 1060439283u, 0u, 3207922931u, 1060439283u, 0u, 0u, 0u, 1065353216u, 1060439283u, 1059536244u, 1049267156u, 3207922931u, 1059536244u, 1049267156u, 0u, 3200511765u, 1064076126u, 1060439283u, 1056964607u, 1056964607u, 3207922931u, 1056964607u, 1056964607u, 0u, 3207922931u, 1060439283u, 1060439283u, 1049267156u, 1059536244u, 3207922931u, 1049267156u, 1059536244u, 0u, 3211559774u, 1053028117u, 1059536244u, 1060439283u, 3196750804u, 3207019892u, 1060439283u, 1049267156u, 1053028117u, 0u, 1064076126u, 1059536244u, 1061273582u, 1017691464u, 3207019892u, 1057798906u, 1057310186u, 1053028117u, 3199534323u, 1062896249u, 1059536244u, 1060174789u, 1050544244u, 3207019892u, 1050544244u, 1060174789u, 1053028117u, 3207019892u, 1059536244u, 1059536244u, 1057310186u, 1057798906u, 3207019892u, 1017691464u, 1061273582u, 1053028117u, 3210379897u, 1052050675u, 1056964607u, 1060439283u, 3204448255u, 3204448255u, 1060439283u, 1056964607u, 1060439283u, 0u, 1060439283u, 1056964607u, 1062746425u, 3192123154u, 3204448255u, 1055687518u, 1060865944u, 1060439283u, 3196750804u, 1059536244u, 1056964607u, 1062896248u, 1041626650u, 3204448255u, 1041626650u, 1062896248u, 1060439283u, 3204448255u, 1056964607u, 1056964607u, 1060865944u, 1055687518u, 3204448255u, 3192123154u, 1062746425u, 1060439283u, 3207019892u, 1049267156u, 1049267156u, 1060439283u, 3207019892u, 3196750804u, 1060439283u, 1059536244u, 1064076126u, 0u, 1053028117u, 1049267156u, 1063730548u, 3198843166u, 3196750804u, 1053719272u, 1063241827u, 1064076126u, 3189110297u, 1052050675u, 1049267156u, 1064714670u, 1025238288u, 3196750804u, 1025238288u, 1064714670u, 1064076126u, 3196750804u, 1049267156u, 1049267156u, 1063241827u, 1053719272u, 3196750804u, 3198843166u, 1063730548u, 1064076126u, 3199534323u, 1041626649u, 1053028117u, 1064076126u, 0u, 3211559774u, 1053028117u, 0u, 0u, 0u, 1065353216u, 1053028117u, 1062896249u, 1052050675u, 3211559774u, 1052050675u, 1041626649u, 0u, 3200511765u, 1064076126u, 1053028117u, 1059536244u, 1059536244u, 3211559774u, 1049267156u, 1049267156u, 0u, 3207922931u, 1060439283u, 1053028117u, 1052050675u, 1062896249u, 3211559774u, 1041626649u, 1052050675u, 0u, 3211559774u, 1053028117u, 1052050675u, 1064076126u, 3189110297u, 3210379897u, 1053028117u, 1052050675u, 1053028117u, 0u, 1064076126u, 1052050675u, 1063836489u, 1046445586u, 3210379897u, 1046445587u, 1056061568u, 1053028117u, 3199534323u, 1062896249u, 1052050675u, 1061273582u, 1057798906u, 3210379897u, 1017691456u, 1057310186u, 1053028117u, 3207019892u, 1059536244u, 1052050675u, 1056590557u, 1061956009u, 3210379897u, 3191375055u, 1056590556u, 1053028117u, 3210379897u, 1052050675u, 1049267156u, 1064076126u, 3196750804u, 3207019892u, 1053028117u, 1059536244u, 1060439283u, 0u, 1060439283u, 1049267156u, 1064633587u, 1037308878u, 3207019892u, 1037308876u, 1061158911u, 1060439283u, 3196750804u, 1059536244u, 1049267156u, 1062746425u, 1055687518u, 3207019892u, 3192123154u, 1060865944u, 1060439283u, 3204448255u, 1056964607u, 1049267156u, 1058701945u, 1061158911u, 3207019892u, 3203008998u, 1058701946u, 1060439283u, 3207019892u, 1049267156u, 1041626649u, 1064076126u, 3199534323u, 3199534323u, 1053028117u, 1062896249u, 1064076126u, 0u, 1053028117u, 1041626649u, 1065166190u, 1021081584u, 3199534323u, 1021081584u, 1064263151u, 1064076126u, 3189110297u, 1052050675u, 1041626649u, 1063730548u, 1053719272u, 3199534323u, 3198843166u, 1063241827u, 1064076126u, 3196750804u, 1049267156u, 1041626649u, 1059987764u, 1060626308u, 3199534323u, 3206832867u, 1059987764u, 1064076126u, 3199534323u, 1041626649u, 3212902400u, 3214868480u, 3214868480u, 3214868480u, 3214868480u, 3214868480u, 3214868480u, 3214868480u, 3214868480u, 3214868480u, 3214868480u, 3214868480u, 3214868480u, 3214868480u, 3214868480u, 3214868480u, 3214868480u, 3214868480u, 3214868480u, 3214868480u, 3214868480u, 3214868480u, 3214868480u, 3214868480u, 3214868480u, 3214868480u, 3214868480u, 3214868480u, 3214868480u, 3214868480u, 3214868480u, 3214868480u, 3214868480u, 3214868480u };

ByteAddressBuffer table_lists : register(t252, space1);
ByteAddressBuffer view_shifts : register(t253, space1);
// The host top level of structure view 0 (table at root parameter 1, dword 24, console +0x60: sites 1, 2).
RaytracingAccelerationStructure scene0 : register(t248, space1);
// The host top level of structure view 1 (table at root parameter 1, dword 48, console +0xC0: site 3).
RaytracingAccelerationStructure scene1 : register(t249, space1);
// The layer's copies of its bottom levels' triangle positions (crates/larp-gpu/src/rt.rs, Range):
// a copy is dword 0 the geometries G, dwords 1..G each geometry's first triangle, dword G + 1 the
// triangles, then from byte 4 (G + 2) 36 bytes a triangle: its vertices' float3 in index order,
// in the bottom level's space. Read only.
RWByteAddressBuffer rt_pool : register(u254, space1);
// The instance array of the top level at t248: per instance index, the pool offset of the copy of
// its bottom level, or all ones. Read only.
RWByteAddressBuffer rt_instances0 : register(u248, space1);
// The counters: from byte RT_COUNTS_AT, block b (0 site 1, 1 site 2) at dword 3b lanes at its
// position test, 3b + 1 lanes with positions, 3b + 2 normals of length 0; dword 12 lanes at the
// facing test, 13 lanes passing it.
#define RT_NONE 4294967295u
// The pool address of triangle `primitive` of geometry `geometry` in the copy at `copy`, or
// RT_NONE (no copy, or no such triangle in it).
uint rt_triangle(uint copy, uint geometry, uint primitive)
{
    if (copy == RT_NONE)
        return RT_NONE;
    uint geometries = rt_pool.Load(copy);
    if (geometry >= geometries)
        return RT_NONE;
    uint2 first = rt_pool.Load2(copy + 4u + 4u * geometry);
    if (primitive >= first.y - first.x)
        return RT_NONE;
    return copy + 4u * (geometries + 2u) + 36u * (first.x + primitive);
}
#ifdef LARP_RT_COUNTS
RWByteAddressBuffer rt_counts : register(u252, space1);
#define RT_COUNTS_AT 34000u
// Adds the active lanes where `lanes` holds to counter `i`, once a wave.
void rt_count(uint i, bool lanes)
{
    uint n = WaveActiveCountBits(lanes);
    if (WaveIsFirstLane() && n != 0u)
    {
        uint was;
        rt_counts.InterlockedAdd(RT_COUNTS_AT + 4u * i, n, was);
    }
}
#else
#define rt_count(i, lanes)
#endif
cbuffer _63_65 : register(b0, space0)
{
    float4 _65_m0[5] : packoffset(c0);
};

SamplerState _68 : register(s0, space0);
SamplerState _69 : register(s1, space0);

// The views the code takes from the view heap by index, typed as the translation's handles.
Buffer<float4> heap_Buffer_float4(uint i) { Buffer<float4> r = ResourceDescriptorHeap[i]; return r; }
ByteAddressBuffer heap_ByteAddressBuffer(uint i) { ByteAddressBuffer r = ResourceDescriptorHeap[i]; return r; }
RWBuffer<float4> heap_RWBuffer_float4(uint i) { RWBuffer<float4> r = ResourceDescriptorHeap[i]; return r; }
RWByteAddressBuffer heap_RWByteAddressBuffer(uint i) { RWByteAddressBuffer r = ResourceDescriptorHeap[i]; return r; }
RWTexture2D<float4> heap_RWTexture2D_float4(uint i) { RWTexture2D<float4> r = ResourceDescriptorHeap[i]; return r; }
Texture2D<float4> heap_Texture2D_float4(uint i) { Texture2D<float4> r = ResourceDescriptorHeap[i]; return r; }

static uint3 gl_WorkGroupID;
static uint gl_LocalInvocationIndex;
struct SPIRV_Cross_Input
{
    uint3 gl_WorkGroupID : SV_GroupID;
    uint gl_LocalInvocationIndex : SV_GroupIndex;
};


uint2 spvTextureSize(Texture2D<float4> Tex, uint Level, out uint Param)
{
    uint2 ret;
    Tex.GetDimensions(Level, ret.x, ret.y, Param);
    return ret;
}

uint spvPackHalf2x16(float2 value)
{
    uint2 Packed = f32tof16(value);
    return Packed.x | (Packed.y << 16);
}

float2 spvUnpackHalf2x16(uint value)
{
    return f16tof32(uint2(value & 0xffff, value >> 16));
}

void comp_main()
{
    uint4 _152 = asuint(_65_m0[3u]);
    uint _154 = gl_WorkGroupID.x + _152.x;
    uint _157 = WaveReadLaneFirst(gl_LocalInvocationIndex);
    uint _162 = (_157 & 4294967264u) + WaveGetLaneIndex();
    uint4 _171 = asuint(_65_m0[1u]);
    uint _172 = _171.y;
    uint _173 = _171.z;
    bool _175 = _173 == 0u;
    bool _189 = _173 != 0u;
    uint _190 = _171.x;
    uint _191 = _152.y;
    uint _192 = _152.z;
    uint _193 = _152.w;
    uint4 _196 = asuint(_65_m0[2u]);
    uint4 _201 = asuint(_65_m0[4u]);
    uint _280;
    if (_189)
    {
        uint _20746;
        if (_173 != 1u)
        {
            uint _265 = asuint(asfloat(table_lists.Load<uint>((min((((_190 + 4128u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
            bool _267 = (_265 >> 31u) != 0u;
            uint _271 = min((_267 ? HEAP_VIEW_SLOT : _265), NULL_SLOT);
            _20746 = asuint(asfloat(heap_ByteAddressBuffer(_271).Load<uint>((min(((_267 ? (_265 << 4u) : 0u) + 32u), 2147483584u) >> 2u) * 4 + 0)));
        }
        else
        {
            uint _241 = asuint(asfloat(table_lists.Load<uint>((min((((_190 + 4128u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
            bool _243 = (_241 >> 31u) != 0u;
            uint _247 = min((_243 ? HEAP_VIEW_SLOT : _241), NULL_SLOT);
            _20746 = asuint(asfloat(heap_ByteAddressBuffer(_247).Load<uint>((min(((_243 ? (_241 << 4u) : 0u) + 16u), 2147483584u) >> 2u) * 4 + 0)));
        }
        _280 = _20746;
    }
    else
    {
        uint _214 = asuint(asfloat(table_lists.Load<uint>((min((((_190 + 4128u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
        bool _217 = (_214 >> 31u) != 0u;
        uint _222 = min((_217 ? HEAP_VIEW_SLOT : _214), NULL_SLOT);
        _280 = asuint(asfloat(heap_ByteAddressBuffer(_222).Load<uint>((min((_217 ? (_214 << 4u) : 0u), 2147483584u) >> 2u) * 4 + 0)));
    }
    uint _354;
    if (_175)
    {
        uint _338 = asuint(asfloat(table_lists.Load<uint>((min((((_190 + 4128u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
        bool _340 = (_338 >> 31u) != 0u;
        uint _344 = min((_340 ? HEAP_VIEW_SLOT : _338), NULL_SLOT);
        _354 = asuint(asfloat(heap_ByteAddressBuffer(_344).Load<uint>((min(((_340 ? (_338 << 4u) : 0u) + 48u), 2147483584u) >> 2u) * 4 + 0)));
    }
    else
    {
        uint _20745;
        if (_173 != 1u)
        {
            uint _314 = asuint(asfloat(table_lists.Load<uint>((min((((_190 + 4128u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
            bool _316 = (_314 >> 31u) != 0u;
            uint _320 = min((_316 ? HEAP_VIEW_SLOT : _314), NULL_SLOT);
            _20745 = asuint(asfloat(heap_ByteAddressBuffer(_320).Load<uint>((min(((_316 ? (_314 << 4u) : 0u) + 80u), 2147483584u) >> 2u) * 4 + 0)));
        }
        else
        {
            uint _290 = asuint(asfloat(table_lists.Load<uint>((min((((_190 + 4128u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
            bool _292 = (_290 >> 31u) != 0u;
            uint _296 = min((_292 ? HEAP_VIEW_SLOT : _290), NULL_SLOT);
            _20745 = asuint(asfloat(heap_ByteAddressBuffer(_296).Load<uint>((min(((_292 ? (_290 << 4u) : 0u) + 64u), 2147483584u) >> 2u) * 4 + 0)));
        }
        _354 = _20745;
    }
    float _355 = asfloat(_280);
    float _356 = asfloat(_354);
    bool _357 = _355 < _356;
    uint _361 = WaveReadLaneFirst(_357 ? 1u : 2u);
    uint _363 = WaveReadLaneFirst(_357 ? 2u : 4u);
    uint _364 = _361 * _363;
    precise float _367 = 1.0f / float(_364);
    precise float _369 = 4294966784.0f * _367;
    uint _375 = WaveReadLaneFirst(uint((_367 == 0.0f) ? 0.0f : _369));
    uint _389 = uint((uint64_t(_154) * uint64_t(_375 + uint((uint64_t(_375) * uint64_t((-_364) * _375)) >> 32ull))) >> 32ull);
    uint _392 = _154 - (_389 * _364);
    bool _393 = _364 <= _392;
    uint _394 = _393 ? (_389 + 1u) : _389;
    uint _396 = _393 ? (_392 - _364) : _392;
    bool _398 = _364 <= _396;
    uint _415 = WaveReadLaneFirst(asuint(heap_Buffer_float4(min(asuint(asfloat(table_lists.Load<uint>((min((((_172 + 32u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0))), NULL_SLOT)).Load(min((_398 ? (_394 + 1u) : _394), 134217727u)).x));
    uint _419 = _398 ? (_396 - _364) : _396;
    uint _428 = (((_419 & (_361 + 4294967295u)) << 3u) + (_415 & 65535u)) + (_162 % 8u);
    uint _430 = ((_415 >> 16u) + ((_419 >> (uint(!(_355 < _356)) & 31u)) << 2u)) + ((_162 / 8u) % 4u);
    float4 _440 = heap_RWTexture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((min((((_172 + 608u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0))), NULL_SLOT))[uint2(_428, _430)].xxxx;
    uint _444 = asuint(_440.x);
    uint _514;
    if (_175)
    {
        uint _500 = asuint(asfloat(table_lists.Load<uint>((min((((_190 + 4128u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
        bool _502 = (_500 >> 31u) != 0u;
        uint _506 = min((_502 ? HEAP_VIEW_SLOT : _500), NULL_SLOT);
        _514 = asuint(asfloat(heap_ByteAddressBuffer(_506).Load<uint>((min((_502 ? (_500 << 4u) : 0u), 2147483584u) >> 2u) * 4 + 0)));
    }
    else
    {
        uint _20744;
        if (_173 != 1u)
        {
            uint _477 = asuint(asfloat(table_lists.Load<uint>((min((((_190 + 4128u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
            bool _479 = (_477 >> 31u) != 0u;
            uint _483 = min((_479 ? HEAP_VIEW_SLOT : _477), NULL_SLOT);
            _20744 = asuint(asfloat(heap_ByteAddressBuffer(_483).Load<uint>((min(((_479 ? (_477 << 4u) : 0u) + 32u), 2147483584u) >> 2u) * 4 + 0)));
        }
        else
        {
            uint _454 = asuint(asfloat(table_lists.Load<uint>((min((((_190 + 4128u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
            bool _456 = (_454 >> 31u) != 0u;
            uint _460 = min((_456 ? HEAP_VIEW_SLOT : _454), NULL_SLOT);
            _20744 = asuint(asfloat(heap_ByteAddressBuffer(_460).Load<uint>((min(((_456 ? (_454 << 4u) : 0u) + 16u), 2147483584u) >> 2u) * 4 + 0)));
        }
        _514 = _20744;
    }
    uint _585;
    if (_175)
    {
        uint _570 = asuint(asfloat(table_lists.Load<uint>((min((((_190 + 4128u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
        bool _572 = (_570 >> 31u) != 0u;
        uint _576 = min((_572 ? HEAP_VIEW_SLOT : _570), NULL_SLOT);
        _585 = asuint(asfloat(heap_ByteAddressBuffer(_576).Load<uint>((min(((_572 ? (_570 << 4u) : 0u) + 48u), 2147483584u) >> 2u) * 4 + 0)));
    }
    else
    {
        uint _20743;
        if (_173 != 1u)
        {
            uint _547 = asuint(asfloat(table_lists.Load<uint>((min((((_190 + 4128u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
            bool _549 = (_547 >> 31u) != 0u;
            uint _553 = min((_549 ? HEAP_VIEW_SLOT : _547), NULL_SLOT);
            _20743 = asuint(asfloat(heap_ByteAddressBuffer(_553).Load<uint>((min(((_549 ? (_547 << 4u) : 0u) + 80u), 2147483584u) >> 2u) * 4 + 0)));
        }
        else
        {
            uint _524 = asuint(asfloat(table_lists.Load<uint>((min((((_190 + 4128u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
            bool _526 = (_524 >> 31u) != 0u;
            uint _530 = min((_526 ? HEAP_VIEW_SLOT : _524), NULL_SLOT);
            _20743 = asuint(asfloat(heap_ByteAddressBuffer(_530).Load<uint>((min(((_526 ? (_524 << 4u) : 0u) + 64u), 2147483584u) >> 2u) * 4 + 0)));
        }
        _585 = _20743;
    }
    uint _694;
    uint _695;
    if (asfloat(_514) == asfloat(_585))
    {
        _694 = _428;
        _695 = _430;
    }
    else
    {
        uint _591 = (_173 << 4u) | 8u;
        uint _592 = (_173 + 3u) << 4u;
        uint _601 = asuint(asfloat(table_lists.Load<uint>((min((((_190 + 4128u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
        bool _603 = (_601 >> 31u) != 0u;
        uint _606 = _603 ? (_601 << 4u) : 0u;
        uint _607 = min((_603 ? HEAP_VIEW_SLOT : _601), NULL_SLOT);
        precise float _640 = asfloat(heap_ByteAddressBuffer(_607).Load<uint>((min((_606 + ((_591 + 4u) & 4294967292u)), 2147483584u) >> 2u) * 4 + 0)) * asfloat(heap_ByteAddressBuffer(_607).Load<uint>((min((_606 + ((_592 + 4u) & 4294967292u)), 2147483584u) >> 2u) * 4 + 0));
        precise float _641 = asfloat(heap_ByteAddressBuffer(_607).Load<uint>((min((_606 + (_591 & 4294967292u)), 2147483584u) >> 2u) * 4 + 0)) * asfloat(heap_ByteAddressBuffer(_607).Load<uint>((min((_606 + (_592 & 4294967292u)), 2147483584u) >> 2u) * 4 + 0));
        uint _645 = (_173 + 32u) << 4u;
        uint _665 = uint(round(_640)) * _430;
        uint _666 = uint(round(_641)) * _428;
        uint _669 = 1013904223u + (_665 * 1664525u);
        uint _673 = 1013904223u + ((_669 + _666) * 1664525u);
        uint _676 = (_673 * 1664525u) + _669;
        uint _678 = (_676 >> 16u) ^ _676;
        uint _681 = ((_673 >> 16u) ^ _673) + (_678 * 1664525u);
        uint _683 = (_681 * 1664525u) + _678;
        _694 = (1u & (((_681 >> 16u) ^ _681) + asuint(asfloat(heap_ByteAddressBuffer(_607).Load<uint>((min((_606 + (_645 & 4294967292u)), 2147483584u) >> 2u) * 4 + 0))))) + _666;
        _695 = (1u & (((_683 >> 16u) ^ _683) + asuint(asfloat(heap_ByteAddressBuffer(_607).Load<uint>((min((_606 + ((_645 + 4u) & 4294967292u)), 2147483584u) >> 2u) * 4 + 0))))) + _665;
    }
    uint _18656;
    uint _18657;
    if (4294967295u != _444)
    {
        uint _699 = _444 >> 30u;
        uint _20017;
        uint _20022;
        if ((1u == (1u & (_444 >> 29u))) || (0u == (2u & _699)))
        {
            _20017 = 65535u;
            _20022 = 65535u;
        }
        else
        {
            uint _710 = min((((_172 + 160u) >> 5u) << 2u), 2147483584u);
            uint _715 = asuint(asfloat(table_lists.Load<uint>((_710 >> 2u) * 4 + 0)));
            uint _716 = min(_715, NULL_SLOT);
            uint _726 = asuint(asfloat(view_shifts.Load<uint>((min((min(_715, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
            uint _749 = min((((_190 + 4128u) >> 5u) << 2u), 2147483584u);
            uint _754 = asuint(asfloat(table_lists.Load<uint>((_749 >> 2u) * 4 + 0)));
            bool _756 = (_754 >> 31u) != 0u;
            uint _760 = min((_756 ? HEAP_VIEW_SLOT : _754), NULL_SLOT);
            uint _765 = min(((_756 ? (_754 << 4u) : 0u) + 704u), 2147483584u) >> 2u;
            float4 _777 = asfloat(uint4(_766, heap_ByteAddressBuffer(_760).Load<uint>((_765 + 1u) * 4 + 0), heap_ByteAddressBuffer(_760).Load<uint>((_765 + 2u) * 4 + 0), heap_ByteAddressBuffer(_760).Load<uint>((_765 + 3u) * 4 + 0)));
            bool _785 = _173 == 2u;
            precise float _789 = 0.5f + float(_695);
            precise float _793 = 0.00024420025874860584735870361328125f * float(4095u & _444);
            precise float _795 = 0.00024420025874860584735870361328125f * float((_444 >> 12u) & 4095u);
            bool _796 = _173 == 1u;
            bool _797 = 3u == _699;
            precise float _798 = _793 * 2.0f;
            precise float _800 = _798 + (-1.0f);
            precise float _802 = _795 * 2.0f;
            precise float _803 = _802 + (-1.0f);
            uint _804 = 40u + _726;
            uint _813 = 44u + _726;
            uint _822 = 48u + _726;
            float4 _830 = heap_Texture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((min((((_172 + 288u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0))), NULL_SLOT)).Load(int3(uint2(_428, _430), 0u));
            float _832 = _830.x;
            uint _833 = asuint(_832);
            uint _834 = 76u + _726;
            uint _843 = 80u + _726;
            precise float _852 = 1.0f - abs(_800);
            uint _853 = 16u + _726;
            uint _861 = 20u + _726;
            uint _870 = 24u + _726;
            uint _879 = 28u + _726;
            uint _888 = 32u + _726;
            uint _896 = 36u + _726;
            precise float _905 = 0.5f + float(_694);
            precise float _907 = _852 - abs(_803);
            precise float _913 = (-0.0f) - _907;
            float _921 = clamp(((asuint(_913) & 2147483647u) == 0u) ? _913 : max(_913, _913), 0.0f, 1.0f);
            precise float _925 = (-0.0f) - _921;
            uint _928 = 134217728u & _444;
            precise float _930 = asfloat(heap_ByteAddressBuffer(_716).Load<uint>((min(((_843 < _726) ? 80u : _843), 2147483584u) >> 2u) * 4 + 0)) * _789;
            precise float _931 = asfloat(heap_ByteAddressBuffer(_716).Load<uint>((min(((_834 < _726) ? 76u : _834), 2147483584u) >> 2u) * 4 + 0)) * _905;
            precise float _932 = _800 + ((0.0f <= _800) ? _925 : _921);
            precise float _933 = _803 + ((0.0f <= _803) ? _925 : _921);
            uint _934 = _785 ? asuint(_777.w) : WaveReadLaneFirst(_796 ? asuint(_777.z) : asuint(_777.y));
            precise float _935 = _930 * (-2.0f);
            precise float _937 = _935 + 1.0f;
            precise float _938 = _931 * 2.0f;
            precise float _939 = _938 + (-1.0f);
            uint _940 = _934 & 255u;
            precise float _942 = _933 * _933;
            uint _944 = (_934 >> 8u) & 255u;
            precise float _945 = asfloat(heap_ByteAddressBuffer(_716).Load<uint>((min(((_888 < _726) ? 32u : _888), 2147483584u) >> 2u) * 4 + 0)) * _937;
            precise float _946 = asfloat(heap_ByteAddressBuffer(_716).Load<uint>((min(((_861 < _726) ? 20u : _861), 2147483584u) >> 2u) * 4 + 0)) * _937;
            precise float _947 = asfloat(heap_ByteAddressBuffer(_716).Load<uint>((min(((_813 < _726) ? 44u : _813), 2147483584u) >> 2u) * 4 + 0)) * _937;
            precise float _948 = _932 * _932;
            precise float _949 = _948 + _942;
            precise float _950 = asfloat(heap_ByteAddressBuffer(_716).Load<uint>((min(((_879 < _726) ? 28u : _879), 2147483584u) >> 2u) * 4 + 0)) * _939;
            precise float _951 = _950 + _945;
            precise float _952 = asfloat(heap_ByteAddressBuffer(_716).Load<uint>((min(((_853 < _726) ? 16u : _853), 2147483584u) >> 2u) * 4 + 0)) * _939;
            precise float _953 = _952 + _946;
            precise float _954 = asfloat(heap_ByteAddressBuffer(_716).Load<uint>((min(((_804 < _726) ? 40u : _804), 2147483584u) >> 2u) * 4 + 0)) * _939;
            precise float _955 = _954 + _947;
            precise float _956 = _907 * _907;
            precise float _957 = _956 + _949;
            precise float _958 = asfloat(heap_ByteAddressBuffer(_716).Load<uint>((min(((_896 < _726) ? 36u : _896), 2147483584u) >> 2u) * 4 + 0)) + _951;
            precise float _959 = asfloat(heap_ByteAddressBuffer(_716).Load<uint>((min(((_870 < _726) ? 24u : _870), 2147483584u) >> 2u) * 4 + 0)) + _953;
            precise float _960 = asfloat(heap_ByteAddressBuffer(_716).Load<uint>((min(((_822 < _726) ? 48u : _822), 2147483584u) >> 2u) * 4 + 0)) + _955;
            float _964 = rsqrt(_957);
            precise float _965 = _958 * _958;
            precise float _970 = _959 * _959;
            precise float _971 = _970 + _965;
            uint _973 = WaveReadLaneFirst(_785 ? 197u : 213u);
            precise float _974 = _933 * _964;
            precise float _975 = _960 * _960;
            precise float _976 = _975 + _971;
            precise float _977 = _932 * _964;
            precise float _978 = _907 * _964;
            bool _979 = 0u == (268435456u & _444);
            precise float _981 = (-0.0f) - rsqrt(_976);
            precise float _982 = _958 * _981;
            precise float _984 = _959 * _981;
            precise float _986 = _960 * _981;
            precise float _988 = _982 * _974;
            precise float _989 = (-0.0f) - _984;
            precise float _990 = (-0.0f) - _988;
            precise float _991 = _989 * _977;
            precise float _992 = _991 + _990;
            precise float _993 = (-0.0f) - _986;
            precise float _994 = _978 * _993;
            precise float _995 = _994 + _992;
            precise float _996 = _995 + _995;
            precise float _997 = (-0.0f) - _977;
            precise float _998 = _997 * _996;
            precise float _999 = _998 + _989;
            uint _1000 = asuint(_999);
            precise float _1001 = (-0.0f) - _978;
            precise float _1002 = _1001 * _996;
            precise float _1003 = _1002 + _993;
            uint _1004 = asuint(_1003);
            precise float _1005 = (-0.0f) - _974;
            precise float _1006 = (-0.0f) - _982;
            precise float _1007 = _1005 * _996;
            precise float _1008 = _1007 + _1006;
            uint _1009 = asuint(_1008);
            precise float _1010 = 0.0f * _999;
            precise float _1011 = 0.0f * _1003;
            precise float _1012 = 0.0f * _1008;
            precise float _1013 = _958 * _832;
            precise float _1014 = _959 * _832;
            precise float _1015 = _960 * _832;
            precise float _1016 = _1012 + _1013;
            precise float _1017 = _1010 + _1014;
            precise float _1018 = _1011 + _1015;
            precise float _1019 = (-0.0f) - _1014;
            precise float _1020 = 0.0005000000237487256526947021484375f * _1019;
            precise float _1022 = _1020 + _1017;
            precise float _1023 = (-0.0f) - _1013;
            precise float _1024 = 0.0005000000237487256526947021484375f * _1023;
            precise float _1025 = _1024 + _1016;
            precise float _1026 = (-0.0f) - _1015;
            precise float _1027 = 0.0005000000237487256526947021484375f * _1026;
            precise float _1028 = _1027 + _1018;
            bool _1036 = _797 ? false : (_189 ? false : (!(0u == _928)));
            float _1045 = float(_1036 ? ((_944 < 1u) ? _944 : 1u) : _944);
            precise float _1046 = 1.0f / spvUnpackHalf2x16((_934 >> 16u) & 65535u).x;
            precise float _1047 = float(_1036 ? ((_940 < 1u) ? _940 : 1u) : _940) - _1045;
            precise float _1048 = _832 * _1046;
            precise float _1050 = _1047 * clamp(_1048, 0.0f, 1.0f);
            precise float _1051 = _1050 + _1045;
            uint _1053 = uint(ceil(_1051));
            uint _1088;
            if ((1u == (1u & (_444 >> 27u))) ? (!(0u != _1053)) : true)
            {
                _1088 = 0u;
            }
            else
            {
                uint _1062 = asuint(asfloat(table_lists.Load<uint>((_749 >> 2u) * 4 + 0)));
                bool _1064 = (_1062 >> 31u) != 0u;
                uint _1068 = min((_1064 ? HEAP_VIEW_SLOT : _1062), NULL_SLOT);
                _1088 = ((((1u << ((_173 & 31u) & 31u)) & asuint(asfloat(uint3(_766, _766, heap_ByteAddressBuffer(_1068).Load<uint>(((min(((_1064 ? (_1062 << 4u) : 0u) + 608u), 2147483584u) >> 2u) + 2u) * 4 + 0))).z)) & 2147483647u) != 0u) ? 4294967295u : 0u;
            }
            uint _1154;
            if (_175)
            {
                uint _1136 = asuint(asfloat(table_lists.Load<uint>((_749 >> 2u) * 4 + 0)));
                bool _1138 = (_1136 >> 31u) != 0u;
                uint _1142 = min((_1138 ? HEAP_VIEW_SLOT : _1136), NULL_SLOT);
                _1154 = asuint(asfloat(uint4(_766, _766, _766, heap_ByteAddressBuffer(_1142).Load<uint>(((min(((_1138 ? (_1136 << 4u) : 0u) + 160u), 2147483584u) >> 2u) + 3u) * 4 + 0))).w);
            }
            else
            {
                uint _20742;
                if (_796)
                {
                    uint _1116 = asuint(asfloat(table_lists.Load<uint>((_749 >> 2u) * 4 + 0)));
                    bool _1118 = (_1116 >> 31u) != 0u;
                    uint _1122 = min((_1118 ? HEAP_VIEW_SLOT : _1116), NULL_SLOT);
                    _20742 = asuint(asfloat(heap_ByteAddressBuffer(_1122).Load<uint>((min(((_1118 ? (_1116 << 4u) : 0u) + 368u), 2147483584u) >> 2u) * 4 + 0)));
                }
                else
                {
                    uint _1093 = asuint(asfloat(table_lists.Load<uint>((_749 >> 2u) * 4 + 0)));
                    bool _1095 = (_1093 >> 31u) != 0u;
                    uint _1099 = min((_1095 ? HEAP_VIEW_SLOT : _1093), NULL_SLOT);
                    _20742 = asuint(asfloat(uint3(_766, _766, heap_ByteAddressBuffer(_1099).Load<uint>(((min(((_1095 ? (_1093 << 4u) : 0u) + 624u), 2147483584u) >> 2u) + 2u) * 4 + 0))).z);
                }
                _1154 = _20742;
            }
            uint _1159 = asuint(asfloat(table_lists.Load<uint>((_749 >> 2u) * 4 + 0)));
            bool _1161 = (_1159 >> 31u) != 0u;
            uint _1165 = min((_1161 ? HEAP_VIEW_SLOT : _1159), NULL_SLOT);
            uint _1177 = asuint(asfloat(uint4(_766, _766, _766, heap_ByteAddressBuffer(_1165).Load<uint>(((min(((_1161 ? (_1159 << 4u) : 0u) + 416u), 2147483584u) >> 2u) + 3u) * 4 + 0))).w);
            uint _1182 = min((((_190 + 576u) >> 5u) << 2u), 2147483584u);
            precise float _1183 = 0.0f + _1025;
            uint _1184 = asuint(_1183);
            precise float _1185 = 0.0f + _1022;
            uint _1186 = asuint(_1185);
            precise float _1187 = 0.0f + _1028;
            uint _1188 = asuint(_1187);
            uint _1191 = (_1184 >> 23u) & 255u;
            bool _1196 = _1191 == 255u;
            bool _1197 = (_1184 & 8388607u) == 0u;
            uint _1205 = _1196 ? 9u : ((_1191 == 0u) ? (_1197 ? 6u : 7u) : 8u);
            uint _1214 = ((!_1197) && _1196) ? uint((_1184 & 4194304u) != 0u) : (((_1184 >> 31u) != 0u) ? (11u - _1205) : _1205);
            bool _1217 = ((3u >> _1214) & 1u) != 0u;
            uint _1219 = (_1186 >> 23u) & 255u;
            bool _1223 = _1219 == 255u;
            bool _1224 = (_1186 & 8388607u) == 0u;
            uint _1229 = _1223 ? 9u : ((_1219 == 0u) ? (_1224 ? 6u : 7u) : 8u);
            uint _1236 = ((!_1224) && _1223) ? uint((_1186 & 4194304u) != 0u) : (((_1186 >> 31u) != 0u) ? (11u - _1229) : _1229);
            bool _1239 = ((3u >> _1236) & 1u) != 0u;
            uint _1241 = (_1188 >> 23u) & 255u;
            bool _1245 = _1241 == 255u;
            bool _1246 = (_1188 & 8388607u) == 0u;
            uint _1251 = _1245 ? 9u : ((_1241 == 0u) ? (_1246 ? 6u : 7u) : 8u);
            uint _1258 = ((!_1246) && _1245) ? uint((_1188 & 4194304u) != 0u) : (((_1188 >> 31u) != 0u) ? (11u - _1251) : _1251);
            bool _1261 = ((3u >> _1258) & 1u) != 0u;
            uint _12347;
            uint _12348;
            uint _12349;
            uint _12350;
            uint _12351;
            uint _12352;
            uint _12353;
            uint _12354;
            uint _12355;
            uint _12356;
            uint _12357;
            uint _12358;
            uint _12359;
            uint _12360;
            uint _12361;
            uint _12362;
            uint _12363;
            bool _19852;
            bool _20761;
            if (_785)
            {
                uint _20195;
                uint _20207;
                uint _20219;
                uint _20231;
                uint _20243;
                uint _20255;
                uint _20267;
                uint _20279;
                uint _20291;
                uint _20303;
                uint _20315;
                uint _20327;
                uint _20339;
                uint _20351;
                uint _20363;
                uint _20375;
                uint _20387;
                bool _20760;
                bool _20784;
                if (_1217 || (_1239 || _1261))
                {
                    _20195 = 0u;
                    _20207 = 31u;
                    _20219 = 4294967295u;
                    _20231 = _1053;
                    _20243 = 0u;
                    _20255 = 4294967295u;
                    _20267 = 0u;
                    _20279 = 4294967295u;
                    _20291 = 4294967295u;
                    _20303 = 0u;
                    _20315 = 0u;
                    _20327 = 3212836864u;
                    _20339 = 0u;
                    _20351 = 0u;
                    _20363 = 0u;
                    _20375 = 0u;
                    _20387 = 0u;
                    _20760 = false;
                    _20784 = true;
                }
                else
                {
                    uint _20194;
                    uint _20206;
                    uint _20218;
                    uint _20230;
                    uint _20242;
                    uint _20254;
                    uint _20266;
                    uint _20278;
                    uint _20290;
                    uint _20302;
                    uint _20314;
                    uint _20326;
                    uint _20338;
                    uint _20350;
                    uint _20362;
                    uint _20374;
                    uint _20386;
                    bool _20759;
                    bool _20783;
                    if ((((516u >> _1214) & 1u) != 0u) || ((((516u >> _1236) & 1u) != 0u) || (((516u >> _1258) & 1u) != 0u)))
                    {
                        _20194 = 0u;
                        _20206 = 31u;
                        _20218 = 4294967295u;
                        _20230 = _1053;
                        _20242 = 0u;
                        _20254 = 4294967295u;
                        _20266 = 0u;
                        _20278 = 4294967295u;
                        _20290 = 4294967295u;
                        _20302 = 0u;
                        _20314 = 0u;
                        _20326 = 3212836864u;
                        _20338 = 0u;
                        _20350 = 0u;
                        _20362 = 0u;
                        _20374 = 0u;
                        _20386 = 0u;
                        _20759 = false;
                        _20783 = true;
                    }
                    else
                    {
                        uint _6751 = (_1009 >> 23u) & 255u;
                        bool _6755 = _6751 == 255u;
                        bool _6756 = (_1009 & 8388607u) == 0u;
                        uint _6761 = _6755 ? 9u : ((_6751 == 0u) ? (_6756 ? 6u : 7u) : 8u);
                        uint _6768 = ((!_6756) && _6755) ? uint((_1009 & 4194304u) != 0u) : (((_1009 >> 31u) != 0u) ? (11u - _6761) : _6761);
                        uint _6773 = (_1000 >> 23u) & 255u;
                        bool _6777 = _6773 == 255u;
                        bool _6778 = (_1000 & 8388607u) == 0u;
                        uint _6783 = _6777 ? 9u : ((_6773 == 0u) ? (_6778 ? 6u : 7u) : 8u);
                        uint _6790 = ((!_6778) && _6777) ? uint((_1000 & 4194304u) != 0u) : (((_1000 >> 31u) != 0u) ? (11u - _6783) : _6783);
                        uint _6795 = (_1004 >> 23u) & 255u;
                        bool _6799 = _6795 == 255u;
                        bool _6800 = (_1004 & 8388607u) == 0u;
                        uint _6805 = _6799 ? 9u : ((_6795 == 0u) ? (_6800 ? 6u : 7u) : 8u);
                        uint _6812 = ((!_6800) && _6799) ? uint((_1004 & 4194304u) != 0u) : (((_1004 >> 31u) != 0u) ? (11u - _6805) : _6805);
                        uint _20193;
                        uint _20205;
                        uint _20217;
                        uint _20229;
                        uint _20241;
                        uint _20253;
                        uint _20265;
                        uint _20277;
                        uint _20289;
                        uint _20301;
                        uint _20313;
                        uint _20325;
                        uint _20337;
                        uint _20349;
                        uint _20361;
                        uint _20373;
                        uint _20385;
                        bool _20758;
                        bool _20782;
                        if ((((3u >> _6768) & 1u) != 0u) || ((((3u >> _6790) & 1u) != 0u) || (((3u >> _6812) & 1u) != 0u)))
                        {
                            _20193 = 0u;
                            _20205 = 31u;
                            _20217 = 4294967295u;
                            _20229 = _1053;
                            _20241 = 0u;
                            _20253 = 4294967295u;
                            _20265 = 0u;
                            _20277 = 4294967295u;
                            _20289 = 4294967295u;
                            _20301 = 0u;
                            _20313 = 0u;
                            _20325 = 3212836864u;
                            _20337 = 0u;
                            _20349 = 0u;
                            _20361 = 0u;
                            _20373 = 0u;
                            _20385 = 0u;
                            _20758 = false;
                            _20782 = true;
                        }
                        else
                        {
                            uint _20192;
                            uint _20204;
                            uint _20216;
                            uint _20228;
                            uint _20240;
                            uint _20252;
                            uint _20264;
                            uint _20276;
                            uint _20288;
                            uint _20300;
                            uint _20312;
                            uint _20324;
                            uint _20336;
                            uint _20348;
                            uint _20360;
                            uint _20372;
                            uint _20384;
                            bool _20757;
                            bool _20781;
                            if ((((516u >> _6768) & 1u) != 0u) || ((((516u >> _6790) & 1u) != 0u) || (((516u >> _6812) & 1u) != 0u)))
                            {
                                _20192 = 0u;
                                _20204 = 31u;
                                _20216 = 4294967295u;
                                _20228 = _1053;
                                _20240 = 0u;
                                _20252 = 4294967295u;
                                _20264 = 0u;
                                _20276 = 4294967295u;
                                _20288 = 4294967295u;
                                _20300 = 0u;
                                _20312 = 0u;
                                _20324 = 3212836864u;
                                _20336 = 0u;
                                _20348 = 0u;
                                _20360 = 0u;
                                _20372 = 0u;
                                _20384 = 0u;
                                _20757 = false;
                                _20781 = true;
                            }
                            else
                            {
                                uint _6829 = _192 & 65535u;
                                uint _6835 = uint((uint64_t(_191) | (uint64_t(_6829) << 32ull)) >> 8ull);
                                // site 1 (console E 0x9B0, X 0x3788; path A): the walk as a host ray query of structure view 0 (t248).
                                // Ray: origin (_6886, _6884, _6885) = o + 0 d, direction (_999, _1008, _1003), t min 0, t max 10000,
                                // mask _973 (0xC5 on this path), back faces culled. Each non-opaque candidate runs the console's body
                                // (family A records, the alpha test) and commits where its decision _10857 is -1.
                                uint _11131;
                                uint _11132;
                                uint _11133;
                                uint _11134;
                                uint _11135;
                                uint _11136;
                                uint _11137;
                                uint _11138;
                                uint _11139;
                                uint _11140;
                                uint _11141;
                                uint _11142;
                                uint _11143;
                                uint _11144;
                                bool _19854;
                                bool _20756;
                                uint rq1_id = 0u;
                                uint rq1_contrib = 0u;
                                uint rq1_index = 0u;
                                uint rq1_geom = 0u;
                                uint rq1_prim = 0u;
                                uint rq1_tri = RT_NONE;
                                float3x4 rq1_o2w = (float3x4)0;
                                float2 rq1_bary = float2(0.0f, 0.0f);
                                bool rq1_front = false;
                                bool rq1_hit = false;
                                uint rq1_n = 0u;  // the walk's iteration count (console v21): the candidates the loop ran
                                float rq1_t = 0.0f;
                                {
                                    precise float _6884 = _1012 + _1183;
                                    precise float _6885 = _1011 + _1187;
                                    precise float _6886 = _1010 + _1185;
                                    // The wave's candidate instance (console s72) and its address (s26:s27): on the host each lane's
                                    // own candidate, an instance (pointer 1); the address only addresses the reads that are its fields.
                                    uint _6910 = 1u;
                                    uint _7720 = 0u;
                                    uint _7722 = 0u;
                                    // The records the body carries from candidate to candidate, as at E.
                                    uint _8404 = 1176256512u;
                                    uint _8412 = 1176256512u;
                                    uint _8416 = 31u;
                                    uint _8418 = 0u;
                                    uint _8428 = 0u;
                                    uint _8430 = 1176256512u;
                                    uint _8432 = 1176256512u;
                                    uint _8434 = 0u;
                                    float3 rq_o = float3(_6886, _6884, _6885);
                                    float3 rq_d = float3(_999, _1008, _1003);
                                    float rq_tmax = asfloat(1176256512u);
                                    if ((0.0f < rq_tmax) && !any(isnan(rq_o)) && !any(isnan(rq_d)))
                                    {
                                        RayDesc rq_ray = { rq_o, 0.0f, rq_d, rq_tmax };
                                        RayQuery<RAY_FLAG_CULL_BACK_FACING_TRIANGLES | RAY_FLAG_SKIP_PROCEDURAL_PRIMITIVES> rq;
                                        rq.TraceRayInline(scene0, RAY_FLAG_CULL_BACK_FACING_TRIANGLES | RAY_FLAG_SKIP_PROCEDURAL_PRIMITIVES, _973, rq_ray);
                                        while (rq.Proceed())
                                        {
                                            // The title's stop (console 0x1F24, v_cmp_le_u32 s66, v21; s66 = cb +0x1AC, _1177): a lane whose count has
                                            // reached the cap leaves the walk with its committed state.
                                            if (_1177 <= rq1_n)
                                            {
                                                rq.Abort();
                                                break;
                                            }
                                            rq1_n += 1u;
                                            // The candidate: t, its range test against the committed t, barycentrics, kind; culling is the flag's.
                                            float _9409 = rq.CandidateTriangleRayT();
                                            uint _9410 = asuint(_9409);
                                            float _8454 = (rq.CommittedStatus() == COMMITTED_TRIANGLE_HIT) ? rq.CommittedRayT() : rq_tmax;
                                            bool _9412 = 0.0f <= _9409;
                                            bool _9413 = _9409 < _8454;
                                            bool _9415 = true;
                                            // The walk runs the body only for a candidate in [0, the committed t); the query may offer one at it.
                                            if (!(_9412 && _9413))
                                            {
                                                continue;
                                            }
                                            float _9432 = rq.CandidateTriangleBarycentrics().x;
                                            uint _9433 = asuint(_9432);
                                            float _9435 = rq.CandidateTriangleBarycentrics().y;
                                            uint _9436 = asuint(_9435);
                                            uint _9437 = rq.CandidateTriangleFrontFace() ? 254u : 255u;
                                            uint _8407 = 1u;  // the candidate triangle pointer: a triangle
                                            uint _9270 = 0u;  // walk state, not read (dead in the compiled program)
                                            uint _9307 = 0u;  // walk state, not read (dead in the compiled program)
                                            uint rqc_id = rq.CandidateInstanceID();
                                            uint rqc_contrib = rq.CandidateInstanceContributionToHitGroupIndex();
                                            uint rqc_geom = rq.CandidateGeometryIndex();
                                            uint rqc_prim = rq.CandidatePrimitiveIndex();
                                            uint _10869;
                                            uint _10870;
                                            uint _10871;
                                            uint _10872;
                                            uint _10873;
                                            uint _10874;
                                            uint _10875;
                                            uint _10876;
                                            uint _9441 = _7720 + (_191 & 4294967040u);
                                            uint _9446 = _9441 | 52u;
                                            bool _9447 = 0u != _8407;
                                            bool _9448 = _6910 != 0u;
                                            uint _9451 = (((_7722 + (_6829 & 255u)) + uint(_9441 < _7720)) & 255u) << 16u;
                                            uint _9453 = min(((_9446 >> 16u) | _9451), 2097151u);
                                            uint _9456 = min((_9453 << 3u), 2147483584u) >> 2u;
                                            float2 _9463 = float2(0.0f, 0.0f);
                                            uint _9466 = asuint(_9463.x);
                                            uint _9476 = min((_193 + _9466), NULL_SLOT);
                                            uint _9483 = (rqc_contrib);
                                            uint _9485 = asuint(asfloat(_9483));
                                            bool _9488 = _9447 ? (!_9448) : true;
                                            uint _9585;
                                            uint _9586;
                                            uint _9587;
                                            if (_9488)
                                            {
                                                _9585 = 0u;
                                                _9586 = _9270;
                                                _9587 = _9307;
                                            }
                                            else
                                            {
                                                uint _9489 = _9441 | 60u;
                                                uint _9493 = min(((_9489 >> 16u) | _9451), 2097151u);
                                                uint _9496 = min((_9493 << 3u), 2147483584u) >> 2u;
                                                float2 _9503 = float2(0.0f, 0.0f);
                                                uint _9506 = asuint(_9503.x);
                                                uint _9516 = min((_193 + _9506), NULL_SLOT);
                                                uint _9523 = (0u);
                                                uint64_t _9527 = uint64_t(_8407 >> 3u) << 6ull;
                                                uint _9528 = uint(_9527);
                                                uint _9530 = uint(_9527 >> 32ull);
                                                uint64_t _9532 = uint64_t(asuint(asfloat(_9523))) << 8ull;
                                                uint _9533 = uint(_9532);
                                                uint _9536 = _9533 + _9528;
                                                uint _9546 = 48u | _9536;
                                                uint _9551 = min(((_9546 >> 16u) | ((((uint(_9532 >> 32ull) + _9530) + uint(_9412 && (_9413 && (_9415 && (_9447 && (_9448 && (_9536 < _9533))))))) & 255u) << 16u)), 2097151u);
                                                uint _9554 = min((_9551 << 3u), 2147483584u) >> 2u;
                                                float2 _9561 = float2(0.0f, 0.0f);
                                                uint _9564 = asuint(_9561.x);
                                                uint _9574 = min((_193 + _9564), NULL_SLOT);
                                                _9585 = asuint(asfloat(((rqc_geom << 8u)))) >> 8u;
                                                _9586 = _9528;
                                                _9587 = _9530;
                                            }
                                            uint _9588 = _9585 + (16777215u & _9485);
                                            uint _9589 = _9588 * 116u;
                                            uint _9594 = asuint(asfloat(table_lists.Load<uint>((_1182 >> 2u) * 4 + 0)));
                                            uint _9602 = asuint(asfloat(view_shifts.Load<uint>((min((min(_9594, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                                            uint _9603 = _9589 + _9602;
                                            uint _9606 = min(_9594, NULL_SLOT);
                                            uint _9613 = asuint(asfloat(heap_ByteAddressBuffer(_9606).Load<uint>((min(((_9603 < _9602) ? _9589 : _9603), 2147483584u) >> 2u) * 4 + 0)));
                                            bool _9615 = 0u == (4096u & _9613);
                                            uint _9863;
                                            uint _9864;
                                            uint _9865;
                                            uint _9866;
                                            uint _9867;
                                            uint _9868;
                                            uint _9869;
                                            uint _9870;
                                            if (_9615)
                                            {
                                                uint _9616 = 2048u & _9613;
                                                bool _9617 = 0u == _9616;
                                                uint _9809;
                                                uint _9810;
                                                uint _9811;
                                                uint _9812;
                                                uint _9813;
                                                if (_9617)
                                                {
                                                    uint _9618 = 245760u & _9613;
                                                    bool _9619 = 0u == _9618;
                                                    uint _9670;
                                                    uint _9671;
                                                    uint _9672;
                                                    uint _9673;
                                                    uint _9674;
                                                    if (_9619)
                                                    {
                                                        bool _9625 = !(1u == (1u & (_9613 >> 9u)));
                                                        uint _9664;
                                                        uint _9665;
                                                        if ((_9409 < asfloat(_8430)) ? _9625 : true)
                                                        {
                                                            _9664 = _8416;
                                                            _9665 = _8430;
                                                        }
                                                        else
                                                        {
                                                            uint _9627 = _9441 | 48u;
                                                            uint _9630 = min(((_9627 >> 16u) | _9451), 2097151u);
                                                            uint _9633 = min((_9630 << 3u), 2147483584u) >> 2u;
                                                            float2 _9640 = float2(0.0f, 0.0f);
                                                            uint _9643 = asuint(_9640.x);
                                                            uint _9653 = min((_193 + _9643), NULL_SLOT);
                                                            _9664 = 1023u & asuint(asfloat((rqc_id)));
                                                            _9665 = _9410;
                                                        }
                                                        _9670 = _8434;
                                                        _9671 = (_9412 ? (_9413 ? (_9415 ? _9625 : true) : true) : true) ? 4294967295u : 0u;
                                                        _9672 = _8432;
                                                        _9673 = _9664;
                                                        _9674 = _9665;
                                                    }
                                                    else
                                                    {
                                                        _9670 = _9613;
                                                        _9671 = _9588;
                                                        _9672 = _9618;
                                                        _9673 = _9586;
                                                        _9674 = _9587;
                                                    }
                                                    uint _20546;
                                                    uint _20547;
                                                    uint _20548;
                                                    uint _20549;
                                                    uint _20550;
                                                    if (_9619)
                                                    {
                                                        _20546 = _9670;
                                                        _20547 = _9671;
                                                        _20548 = _9672;
                                                        _20549 = _9673;
                                                        _20550 = _9674;
                                                    }
                                                    else
                                                    {
                                                        uint _9675 = 131072u & _9670;
                                                        uint _9677 = (_9675 << 14u) | _8434;
                                                        uint _9802;
                                                        uint _9803;
                                                        if (_9409 < asfloat(_8432))
                                                        {
                                                            uint _20551;
                                                            uint _20552;
                                                            if (0u == _9675)
                                                            {
                                                                uint _9794;
                                                                if (_9488)
                                                                {
                                                                    _9794 = 4294967295u;
                                                                }
                                                                else
                                                                {
                                                                    uint _9681 = _9441 | 60u;
                                                                    uint _9682 = 7u & _8407;
                                                                    uint _9686 = min(((_9681 >> 16u) | _9451), 2097151u);
                                                                    uint _9689 = min((_9686 << 3u), 2147483584u) >> 2u;
                                                                    float2 _9696 = float2(0.0f, 0.0f);
                                                                    uint _9699 = asuint(_9696.x);
                                                                    uint _9709 = min((_193 + _9699), NULL_SLOT);
                                                                    uint _9716 = (0u);
                                                                    uint64_t _9723 = uint64_t(_8407 >> 3u) << 6ull;
                                                                    uint _9732 = (_9412 && (_9413 && (_9415 && (_9447 && (_9448 && (2u > _9682)))))) ? ((_9682 << 2u) + 52u) : 52u;
                                                                    uint _9733 = _9732 + uint(_9723);
                                                                    uint64_t _9743 = uint64_t(asuint(asfloat(_9716))) << 8ull;
                                                                    uint _9747 = _9733 + uint(_9743);
                                                                    uint _9761 = min(((_9747 >> 16u) | (((((uint(_9723 >> 32ull) + uint(_9412 && (_9413 && (_9415 && (_9447 && (_9448 && (_9733 < _9732))))))) + uint(_9743 >> 32ull)) + uint(_9412 && (_9413 && (_9415 && (_9447 && (_9448 && (_9747 < _9733))))))) & 255u) << 16u)), 2097151u);
                                                                    uint _9764 = min((_9761 << 3u), 2147483584u) >> 2u;
                                                                    float2 _9771 = float2(0.0f, 0.0f);
                                                                    uint _9774 = asuint(_9771.x);
                                                                    uint _9784 = min((_193 + _9774), NULL_SLOT);
                                                                    _9794 = asuint(asfloat((rqc_prim)));
                                                                }
                                                                _20551 = (((_9677 & 2147483648u) | _9671) | (2147450880u & (_9794 << 15u))) | 16384u;
                                                                _20552 = _9410;
                                                            }
                                                            else
                                                            {
                                                                _20551 = _9677;
                                                                _20552 = _9410;
                                                            }
                                                            _9802 = _20551;
                                                            _9803 = _20552;
                                                        }
                                                        else
                                                        {
                                                            _9802 = _9677;
                                                            _9803 = _8432;
                                                        }
                                                        _20546 = _9802;
                                                        _20547 = 0u;
                                                        _20548 = _9803;
                                                        _20549 = _8416;
                                                        _20550 = _8430;
                                                    }
                                                    _9809 = _20546;
                                                    _9810 = _20547;
                                                    _9811 = _20548;
                                                    _9812 = _20549;
                                                    _9813 = _20550;
                                                }
                                                else
                                                {
                                                    _9809 = _9613;
                                                    _9810 = _9588;
                                                    _9811 = _9616;
                                                    _9812 = _9586;
                                                    _9813 = _9587;
                                                }
                                                uint _20538;
                                                uint _20539;
                                                uint _20540;
                                                uint _20541;
                                                uint _20542;
                                                uint _20543;
                                                uint _20544;
                                                uint _20545;
                                                if (_9617)
                                                {
                                                    _20538 = _8412;
                                                    _20539 = _9812;
                                                    _20540 = _8418;
                                                    _20541 = _9813;
                                                    _20542 = _9811;
                                                    _20543 = _9809;
                                                    _20544 = _9810;
                                                    _20545 = _9813;
                                                }
                                                else
                                                {
                                                    uint _9854;
                                                    uint _9855;
                                                    if (_9409 < asfloat(_8412))
                                                    {
                                                        uint _9816 = _9441 | 48u;
                                                        uint _9819 = min(((_9816 >> 16u) | _9451), 2097151u);
                                                        uint _9822 = min((_9819 << 3u), 2147483584u) >> 2u;
                                                        float2 _9829 = float2(0.0f, 0.0f);
                                                        uint _9832 = asuint(_9829.x);
                                                        uint _9842 = min((_193 + _9832), NULL_SLOT);
                                                        _9854 = _9410;
                                                        _9855 = 1u + (1023u & asuint(asfloat((rqc_id))));
                                                    }
                                                    else
                                                    {
                                                        _9854 = _8412;
                                                        _9855 = _8418;
                                                    }
                                                    _20538 = _9854;
                                                    _20539 = _8416;
                                                    _20540 = _9855;
                                                    _20541 = _8430;
                                                    _20542 = _8432;
                                                    _20543 = _8434;
                                                    _20544 = 0u;
                                                    _20545 = _8430;
                                                }
                                                _9863 = _20538;
                                                _9864 = _20539;
                                                _9865 = _20540;
                                                _9866 = _20541;
                                                _9867 = _20542;
                                                _9868 = _20543;
                                                _9869 = _20544;
                                                _9870 = _20545;
                                            }
                                            else
                                            {
                                                _9863 = _8412;
                                                _9864 = _8416;
                                                _9865 = _8418;
                                                _9866 = _8430;
                                                _9867 = _8432;
                                                _9868 = _8434;
                                                _9869 = _9588;
                                                _9870 = _9587;
                                            }
                                            bool _9871 = !_9615;
                                            uint _9874 = _8404 | _9410;
                                            uint _9881 = _9871 ? 0u : _9869;
                                            bool _9882 = 4294967295u == _1088;
                                            bool _9883 = 4294967295u == _9881;
                                            uint _10856;
                                            uint _10857;
                                            uint _10858;
                                            if (_9882 ? (!_9883) : true)
                                            {
                                                _10856 = _8428;
                                                _10857 = _9881;
                                                _10858 = _9870;
                                            }
                                            else
                                            {
                                                uint _20535;
                                                uint _20536;
                                                uint _20537;
                                                if (_8428 < _1053)
                                                {
                                                    uint _9887 = _9441 | 48u;
                                                    uint _9895 = min(((_9887 >> 16u) | _9451), 2097151u);
                                                    uint _9898 = min((_9895 << 3u), 2147483584u) >> 2u;
                                                    float2 _9905 = float2(0.0f, 0.0f);
                                                    uint _9908 = asuint(_9905.x);
                                                    uint _9918 = min((_193 + _9908), NULL_SLOT);
                                                    uint _10843;
                                                    uint _10844;
                                                    uint _10845;
                                                    if (0u == (8388608u & asuint(asfloat((rqc_id)))))
                                                    {
                                                        _10843 = _8428;
                                                        _10844 = uint(_9412 && (_9413 && (_9415 && (_9882 && _9883))));
                                                        _10845 = _9870;
                                                    }
                                                    else
                                                    {
                                                        uint _10030;
                                                        if (_9488)
                                                        {
                                                            _10030 = 0u;
                                                        }
                                                        else
                                                        {
                                                            uint _9932 = _9441 | 60u;
                                                            uint _9936 = min(((_9932 >> 16u) | _9451), 2097151u);
                                                            uint _9939 = min((_9936 << 3u), 2147483584u) >> 2u;
                                                            float2 _9946 = float2(0.0f, 0.0f);
                                                            uint _9949 = asuint(_9946.x);
                                                            uint _9959 = min((_193 + _9949), NULL_SLOT);
                                                            uint _9966 = (0u);
                                                            uint64_t _9970 = uint64_t(_8407 >> 3u) << 6ull;
                                                            uint64_t _9975 = uint64_t(asuint(asfloat(_9966))) << 8ull;
                                                            uint _9976 = uint(_9975);
                                                            uint _9979 = _9976 + uint(_9970);
                                                            uint _9991 = 48u | _9979;
                                                            uint _9996 = min(((_9991 >> 16u) | ((((uint(_9975 >> 32ull) + uint(_9970 >> 32ull)) + uint(_9412 && (_9413 && (_9415 && (_9447 && (_9448 && (_9882 && (_9883 && (_9979 < _9976))))))))) & 255u) << 16u)), 2097151u);
                                                            uint _9999 = min((_9996 << 3u), 2147483584u) >> 2u;
                                                            float2 _10006 = float2(0.0f, 0.0f);
                                                            uint _10009 = asuint(_10006.x);
                                                            uint _10019 = min((_193 + _10009), NULL_SLOT);
                                                            _10030 = asuint(asfloat(((rqc_geom << 8u)))) >> 8u;
                                                        }
                                                        uint _10032 = (_10030 + (16383u & _9485)) * 116u;
                                                        uint _10037 = asuint(asfloat(table_lists.Load<uint>((_1182 >> 2u) * 4 + 0)));
                                                        uint _10045 = asuint(asfloat(view_shifts.Load<uint>((min((min(_10037, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                                                        uint _10046 = _10032 + _10045;
                                                        uint _10049 = min(_10037, NULL_SLOT);
                                                        uint _10057 = _10032 + 4u;
                                                        uint _10058 = _10057 + _10045;
                                                        uint _10067 = _10032 + 12u;
                                                        uint _10068 = _10067 + _10045;
                                                        uint _10077 = _10032 + 16u;
                                                        uint _10078 = _10077 + _10045;
                                                        uint _10087 = _10032 + 68u;
                                                        uint _10088 = _10087 + _10045;
                                                        uint _10092 = min(((_10088 < _10045) ? _10087 : _10088), 2147483584u) >> 2u;
                                                        float4 _10105 = asfloat(uint4(heap_ByteAddressBuffer(_10049).Load<uint>(_10092 * 4 + 0), heap_ByteAddressBuffer(_10049).Load<uint>((_10092 + 1u) * 4 + 0), heap_ByteAddressBuffer(_10049).Load<uint>((_10092 + 2u) * 4 + 0), heap_ByteAddressBuffer(_10049).Load<uint>((_10092 + 3u) * 4 + 0)));
                                                        float _10109 = _10105.w;
                                                        uint _10110 = asuint(_10109);
                                                        uint _10230;
                                                        if (_9488)
                                                        {
                                                            _10230 = 4294967295u;
                                                        }
                                                        else
                                                        {
                                                            uint _10111 = _9441 | 60u;
                                                            uint _10112 = 7u & _8407;
                                                            uint _10116 = min(((_10111 >> 16u) | _9451), 2097151u);
                                                            uint _10119 = min((_10116 << 3u), 2147483584u) >> 2u;
                                                            float2 _10126 = float2(0.0f, 0.0f);
                                                            uint _10129 = asuint(_10126.x);
                                                            uint _10139 = min((_193 + _10129), NULL_SLOT);
                                                            uint _10146 = (0u);
                                                            uint64_t _10153 = uint64_t(_8407 >> 3u) << 6ull;
                                                            uint _10164 = (_9412 && (_9413 && (_9415 && (_9447 && (_9448 && (_9882 && (_9883 && (2u > _10112)))))))) ? ((_10112 << 2u) + 52u) : 52u;
                                                            uint _10165 = _10164 + uint(_10153);
                                                            uint64_t _10177 = uint64_t(asuint(asfloat(_10146))) << 8ull;
                                                            uint _10181 = _10165 + uint(_10177);
                                                            uint _10197 = min(((_10181 >> 16u) | (((((uint(_10153 >> 32ull) + uint(_9412 && (_9413 && (_9415 && (_9447 && (_9448 && (_9882 && (_9883 && (_10165 < _10164))))))))) + uint(_10177 >> 32ull)) + uint(_9412 && (_9413 && (_9415 && (_9447 && (_9448 && (_9882 && (_9883 && (_10181 < _10165))))))))) & 255u) << 16u)), 2097151u);
                                                            uint _10200 = min((_10197 << 3u), 2147483584u) >> 2u;
                                                            float2 _10207 = float2(0.0f, 0.0f);
                                                            uint _10210 = asuint(_10207.x);
                                                            uint _10220 = min((_193 + _10210), NULL_SLOT);
                                                            _10230 = asuint(asfloat((rqc_prim)));
                                                        }
                                                        precise float _10231 = 1.0f - _9432;
                                                        precise float _10233 = _10231 - _9435;
                                                        uint _10235 = min(((asuint(asfloat(heap_ByteAddressBuffer(_10049).Load<uint>((min(((_10068 < _10045) ? _10067 : _10068), 2147483584u) >> 2u) * 4 + 0))) << 5u) >> 5u), TITLE_LIMIT);
                                                        uint _10236 = min(_10235, NULL_SLOT);
                                                        uint _10240 = min((min(_10235, 2097151u) << 2u), 2147483584u);
                                                        uint _10247 = min(asuint(asfloat(view_shifts.Load<uint>((_10240 >> 2u) * 4 + 0))), 2147483584u) >> 2u;
                                                        float2 _10254 = asfloat(uint2(heap_ByteAddressBuffer(NonUniformResourceIndex(_10236)).Load<uint>(_10247 * 4 + 0), heap_ByteAddressBuffer(NonUniformResourceIndex(_10236)).Load<uint>((_10247 + 1u) * 4 + 0)));
                                                        uint _10261 = ((asuint(_10254.x) << 4u) & 2097136u) | 12u;
                                                        uint _10263 = (_10230 << 2u) + _10261;
                                                        uint _10268 = asuint(asfloat(view_shifts.Load<uint>((_10240 >> 2u) * 4 + 0)));
                                                        uint _10269 = _10263 + _10268;
                                                        uint _10277 = asuint(asfloat(heap_ByteAddressBuffer(NonUniformResourceIndex(_10236)).Load<uint>((min(((_10269 < _10268) ? _10263 : _10269), 2147483584u) >> 2u) * 4 + 0)));
                                                        uint _10284 = asuint(asfloat(view_shifts.Load<uint>((_10240 >> 2u) * 4 + 0)));
                                                        uint _10285 = 12u + (32752u & (_10277 >> 17u));
                                                        uint _10286 = _10285 + _10284;
                                                        uint _10290 = min(((_10286 < _10284) ? _10285 : _10286), 2147483584u) >> 2u;
                                                        float2 _10297 = asfloat(uint2(heap_ByteAddressBuffer(NonUniformResourceIndex(_10236)).Load<uint>(_10290 * 4 + 0), heap_ByteAddressBuffer(NonUniformResourceIndex(_10236)).Load<uint>((_10290 + 1u) * 4 + 0)));
                                                        uint _10310 = (_10261 + (asuint(_10254.y) << 2u)) + ((((asuint(_10297.x) << 2u) & 65536u) | (65535u & asuint(_10297.y))) << 1u);
                                                        uint _10312 = _10310 + (254u & (_10277 << 1u));
                                                        uint _10313 = 2147483644u & _10312;
                                                        uint _10318 = asuint(asfloat(view_shifts.Load<uint>((_10240 >> 2u) * 4 + 0)));
                                                        uint _10319 = _10313 + _10318;
                                                        uint _10327 = asuint(asfloat(heap_ByteAddressBuffer(NonUniformResourceIndex(_10236)).Load<uint>((min(((_10319 < _10318) ? _10313 : _10319), 2147483584u) >> 2u) * 4 + 0)));
                                                        uint _10334 = _10310 + (254u & (_10277 >> 6u));
                                                        uint _10341 = (_9412 && (_9413 && (_9415 && (_9882 && (_9883 && (1u == (1u & (_10312 >> 1u)))))))) ? (_10327 >> 16u) : (65535u & _10327);
                                                        uint _10342 = 2147483644u & _10334;
                                                        uint _10347 = asuint(asfloat(view_shifts.Load<uint>((_10240 >> 2u) * 4 + 0)));
                                                        uint _10348 = _10342 + _10347;
                                                        uint _10356 = asuint(asfloat(heap_ByteAddressBuffer(NonUniformResourceIndex(_10236)).Load<uint>((min(((_10348 < _10347) ? _10342 : _10348), 2147483584u) >> 2u) * 4 + 0)));
                                                        uint _10363 = _10310 + (254u & (_10277 >> 13u));
                                                        uint _10371 = 2147483644u & _10363;
                                                        uint _10376 = asuint(asfloat(view_shifts.Load<uint>((_10240 >> 2u) * 4 + 0)));
                                                        uint _10377 = _10371 + _10376;
                                                        uint _10385 = asuint(asfloat(heap_ByteAddressBuffer(NonUniformResourceIndex(_10236)).Load<uint>((min(((_10377 < _10376) ? _10371 : _10377), 2147483584u) >> 2u) * 4 + 0)));
                                                        uint _10390 = (asuint(asfloat(heap_ByteAddressBuffer(_10049).Load<uint>((min(((_10078 < _10045) ? _10077 : _10078), 2147483584u) >> 2u) * 4 + 0))) << 5u);
                                                        uint _10393 = min((_10390 >> 5u), TITLE_LIMIT);
                                                        uint _10394 = min(_10393, NULL_SLOT);
                                                        uint _10398 = min((min(_10393, 2097151u) << 2u), 2147483584u);
                                                        uint _10403 = asuint(asfloat(view_shifts.Load<uint>((_10398 >> 2u) * 4 + 0)));
                                                        uint _10404 = 12u + _10403;
                                                        uint _10412 = asuint(asfloat(heap_ByteAddressBuffer(_10394).Load<uint>((min(((_10404 < _10403) ? 12u : _10404), 2147483584u) >> 2u) * 4 + 0)));
                                                        uint _10415 = 33554428u & (_10412 >> 7u);
                                                        uint _10416 = (_10412 >> 3u);
                                                        uint _10418 = 65535u & _10385;
                                                        uint _10425 = (_9412 && (_9413 && (_9415 && (_9882 && (_9883 && (1u == (1u & (_10363 >> 1u)))))))) ? (_10385 >> 16u) : _10418;
                                                        bool _10433 = _9412 && (_9413 && (_9415 && (_9882 && (_9883 && (1u == (1u & (asuint(asfloat(heap_ByteAddressBuffer(_10049).Load<uint>((min(((_10058 < _10045) ? _10057 : _10058), 2147483584u) >> 2u) * 4 + 0))) >> 6u)))))));
                                                        uint _10434 = _10433 ? _10425 : _10341;
                                                        bool _10436 = 2u == (15u & _10412);
                                                        uint _10440 = ((60u & _10416) << 8u) >> 8u;
                                                        uint _10442 = (((_10434 << 8u) >> 8u) * _10440) + _10415;
                                                        uint _10464;
                                                        uint _10465;
                                                        if (_10436)
                                                        {
                                                            uint _10447 = asuint(asfloat(view_shifts.Load<uint>((_10398 >> 2u) * 4 + 0)));
                                                            uint _10448 = _10442 + _10447;
                                                            uint _10452 = min(((_10448 < _10447) ? _10442 : _10448), 2147483584u) >> 2u;
                                                            float2 _10459 = asfloat(uint2(heap_ByteAddressBuffer(_10394).Load<uint>(_10452 * 4 + 0), heap_ByteAddressBuffer(_10394).Load<uint>((_10452 + 1u) * 4 + 0)));
                                                            _10464 = asuint(_10459.x);
                                                            _10465 = asuint(_10459.y);
                                                        }
                                                        else
                                                        {
                                                            _10464 = _10442;
                                                            _10465 = _10412;
                                                        }
                                                        uint _10506;
                                                        uint _10507;
                                                        uint _10508;
                                                        if (_10436)
                                                        {
                                                            _10506 = _10464;
                                                            _10507 = _10465;
                                                            _10508 = _10341;
                                                        }
                                                        else
                                                        {
                                                            uint _10470 = asuint(asfloat(view_shifts.Load<uint>((_10398 >> 2u) * 4 + 0)));
                                                            uint _10471 = _10464 + _10470;
                                                            uint _10479 = asuint(asfloat(heap_ByteAddressBuffer(_10394).Load<uint>((min(((_10471 < _10470) ? _10464 : _10471), 2147483584u) >> 2u) * 4 + 0)));
                                                            precise float _10484 = float(int(uint(int((_10479 & 65535u) << 16u) >> int(16u)))) / 32767.0f;
                                                            precise float _10491 = float(int(uint(int(((_10479 >> 16u) & 65535u) << 16u) >> int(16u)))) / 32767.0f;
                                                            uint _10493 = 124u + _10470;
                                                            float _10500 = asfloat(heap_ByteAddressBuffer(_10394).Load<uint>((min(((_10493 < _10470) ? 124u : _10493), 2147483584u) >> 2u) * 4 + 0));
                                                            precise float _10502 = _10500 * max(_10484, -1.0f);
                                                            precise float _10504 = _10500 * max(_10491, -1.0f);
                                                            _10506 = asuint(_10502);
                                                            _10507 = asuint(_10504);
                                                            _10508 = asuint(_10500);
                                                        }
                                                        uint _10512 = (_10440 * ((((_9412 && (_9413 && (_9415 && (_9882 && (_9883 && (1u == (1u & (_10334 >> 1u)))))))) ? (_10356 >> 16u) : (65535u & _10356)) << 8u) >> 8u)) + _10415;
                                                        uint _10534;
                                                        uint _10535;
                                                        if (_10436)
                                                        {
                                                            uint _10517 = asuint(asfloat(view_shifts.Load<uint>((_10398 >> 2u) * 4 + 0)));
                                                            uint _10518 = _10512 + _10517;
                                                            uint _10522 = min(((_10518 < _10517) ? _10512 : _10518), 2147483584u) >> 2u;
                                                            float2 _10529 = asfloat(uint2(heap_ByteAddressBuffer(_10394).Load<uint>(_10522 * 4 + 0), heap_ByteAddressBuffer(_10394).Load<uint>((_10522 + 1u) * 4 + 0)));
                                                            _10534 = asuint(_10529.x);
                                                            _10535 = asuint(_10529.y);
                                                        }
                                                        else
                                                        {
                                                            _10534 = _10512;
                                                            _10535 = _10508;
                                                        }
                                                        uint _10576;
                                                        uint _10577;
                                                        uint _10578;
                                                        if (_10436)
                                                        {
                                                            _10576 = _10534;
                                                            _10577 = _10535;
                                                            _10578 = _10418;
                                                        }
                                                        else
                                                        {
                                                            uint _10540 = asuint(asfloat(view_shifts.Load<uint>((_10398 >> 2u) * 4 + 0)));
                                                            uint _10541 = _10534 + _10540;
                                                            uint _10549 = asuint(asfloat(heap_ByteAddressBuffer(_10394).Load<uint>((min(((_10541 < _10540) ? _10534 : _10541), 2147483584u) >> 2u) * 4 + 0)));
                                                            precise float _10554 = float(int(uint(int((_10549 & 65535u) << 16u) >> int(16u)))) / 32767.0f;
                                                            precise float _10561 = float(int(uint(int(((_10549 >> 16u) & 65535u) << 16u) >> int(16u)))) / 32767.0f;
                                                            uint _10563 = 124u + _10540;
                                                            float _10570 = asfloat(heap_ByteAddressBuffer(_10394).Load<uint>((min(((_10563 < _10540) ? 124u : _10563), 2147483584u) >> 2u) * 4 + 0));
                                                            precise float _10572 = _10570 * max(_10554, -1.0f);
                                                            precise float _10574 = _10570 * max(_10561, -1.0f);
                                                            _10576 = asuint(_10572);
                                                            _10577 = asuint(_10574);
                                                            _10578 = asuint(_10570);
                                                        }
                                                        uint _10582 = (_10440 * (((_10433 ? _10341 : _10425) << 8u) >> 8u)) + _10415;
                                                        uint _10604;
                                                        uint _10605;
                                                        if (_10436)
                                                        {
                                                            uint _10587 = asuint(asfloat(view_shifts.Load<uint>((_10398 >> 2u) * 4 + 0)));
                                                            uint _10588 = _10582 + _10587;
                                                            uint _10592 = min(((_10588 < _10587) ? _10582 : _10588), 2147483584u) >> 2u;
                                                            float2 _10599 = asfloat(uint2(heap_ByteAddressBuffer(_10394).Load<uint>(_10592 * 4 + 0), heap_ByteAddressBuffer(_10394).Load<uint>((_10592 + 1u) * 4 + 0)));
                                                            _10604 = asuint(_10599.x);
                                                            _10605 = asuint(_10599.y);
                                                        }
                                                        else
                                                        {
                                                            _10604 = _10578;
                                                            _10605 = _10434;
                                                        }
                                                        uint _10645;
                                                        uint _10646;
                                                        if (_10436)
                                                        {
                                                            _10645 = _10604;
                                                            _10646 = _10605;
                                                        }
                                                        else
                                                        {
                                                            uint _10610 = asuint(asfloat(view_shifts.Load<uint>((_10398 >> 2u) * 4 + 0)));
                                                            uint _10611 = 124u + _10610;
                                                            float _10618 = asfloat(heap_ByteAddressBuffer(_10394).Load<uint>((min(((_10611 < _10610) ? 124u : _10611), 2147483584u) >> 2u) * 4 + 0));
                                                            uint _10619 = _10582 + _10610;
                                                            uint _10627 = asuint(asfloat(heap_ByteAddressBuffer(_10394).Load<uint>((min(((_10619 < _10610) ? _10582 : _10619), 2147483584u) >> 2u) * 4 + 0)));
                                                            precise float _10632 = float(int(uint(int((_10627 & 65535u) << 16u) >> int(16u)))) / 32767.0f;
                                                            precise float _10639 = float(int(uint(int(((_10627 >> 16u) & 65535u) << 16u) >> int(16u)))) / 32767.0f;
                                                            precise float _10641 = _10618 * max(_10632, -1.0f);
                                                            precise float _10643 = _10618 * max(_10639, -1.0f);
                                                            _10645 = asuint(_10641);
                                                            _10646 = asuint(_10643);
                                                        }
                                                        uint _10647 = _10032 + 52u;
                                                        uint _10652 = asuint(asfloat(table_lists.Load<uint>((_1182 >> 2u) * 4 + 0)));
                                                        uint _10660 = asuint(asfloat(view_shifts.Load<uint>((min((min(_10652, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                                                        uint _10661 = _10647 + _10660;
                                                        uint _10664 = min(_10652, NULL_SLOT);
                                                        precise float _10672 = _6884 * _6884;
                                                        precise float _10674 = _9432 * asfloat(_10576);
                                                        precise float _10676 = _9432 * asfloat(_10577);
                                                        precise float _10677 = _6886 * _6886;
                                                        precise float _10678 = _10677 + _10672;
                                                        precise float _10680 = _10233 * asfloat(_10506);
                                                        precise float _10681 = _10680 + _10674;
                                                        precise float _10683 = _10233 * asfloat(_10507);
                                                        precise float _10684 = _10683 + _10676;
                                                        precise float _10686 = 0.0f + asfloat(_1154);
                                                        precise float _10687 = _6885 * _6885;
                                                        precise float _10688 = _10687 + _10678;
                                                        precise float _10690 = _9435 * asfloat(_10645);
                                                        precise float _10691 = _10690 + _10681;
                                                        precise float _10693 = _9435 * asfloat(_10646);
                                                        precise float _10694 = _10693 + _10684;
                                                        precise float _10696 = _10105.x * _10691;
                                                        precise float _10697 = _10696 + _10105.z;
                                                        precise float _10698 = _10105.y * _10694;
                                                        precise float _10699 = _10698 + _10109;
                                                        precise float _10700 = sqrt(_10688) * 0.0f;
                                                        precise float _10701 = _10700 + 0.0f;
                                                        precise float _10702 = _10686 * _9409;
                                                        precise float _10703 = _10702 + _10701;
                                                        uint _10704 = asuint(asfloat(heap_ByteAddressBuffer(_10664).Load<uint>((min(((_10661 < _10660) ? _10647 : _10661), 2147483584u) >> 2u) * 4 + 0))) << 5u;
                                                        uint _10708;
                                                        // The lane's own texture (on the console a waterfall loop over the wave's textures).
                                                        {
                                                            uint _10709 = _10704;
                                                            uint _10716_dummy_parameter;
                                                            uint2 _10716 = spvTextureSize(heap_Texture2D_float4(NonUniformResourceIndex(min(min((_10709 >> 5u), TITLE_LIMIT), NULL_SLOT))), 0u, _10716_dummy_parameter);
                                                            uint _10719 = _10716.x - 1u;
                                                            _10708 = ((_10719 << 30u) >> 30u) | ((((_10719 >> 2u) & 16383u) | ((_10716.y - 1u) << 14u)) << 2u);
                                                        }
                                                        uint _10753;
                                                        // The lane's own texture (on the console a waterfall loop over the wave's textures).
                                                        {
                                                            uint _10736 = _10704;
                                                            uint _10743_dummy_parameter;
                                                            uint2 _10743 = spvTextureSize(heap_Texture2D_float4(NonUniformResourceIndex(min(min((_10736 >> 5u), TITLE_LIMIT), NULL_SLOT))), 0u, _10743_dummy_parameter);
                                                            _10753 = (((((_10743.x - 1u) >> 2u) & 16383u) | ((_10743.y - 1u) << 14u)) >> 14u) & 65535u;
                                                        }
                                                        uint _10771;
                                                        // The lane's own texture (on the console a waterfall loop over the wave's textures).
                                                        {
                                                            uint _10759 = _10704;
                                                            uint _10766;
                                                            spvTextureSize(heap_Texture2D_float4(NonUniformResourceIndex(min(min((_10759 >> 5u), TITLE_LIMIT), NULL_SLOT))), 0u, _10766);
                                                            _10771 = ((2415923116u | ((_10766 - 1u) << 16u)) >> 12u) & 15u;
                                                        }
                                                        uint _10774 = _10771 & 31u;
                                                        precise float _10777 = _10703 + _10703;
                                                        float _10779 = float(int((_10753 + 1u) >> _10774));
                                                        float _10781 = float(int((((_10708 << 16u) >> 16u) + 1u) >> _10774));
                                                        uint _10786 = asuint(_10781) | asuint(_10779);
                                                        precise float _10792 = 7.0f + log2(_10777);
                                                        float _10797 = ((asuint(_10792) & 2147483647u) == 0u) ? 0.0f : max(0.0f, _10792);
                                                        uint _10798 = asuint(_10797);
                                                        precise float _10799 = (-1.0f) + log2(((_10786 & 2147483647u) == 0u) ? asfloat(_10786) : min(_10781, _10779));
                                                        precise float _10800 = (-5.0f) + _10799;
                                                        float _10805 = ((asuint(_10800) & 2147483647u) == 0u) ? 0.0f : max(0.0f, _10800);
                                                        uint _10808 = _10798 | asuint(_10805);
                                                        bool _10818 = _9412 && (_9413 && (_9415 && (_9882 && (_9883 && (3u == (7u & asuint(asfloat(heap_ByteAddressBuffer(_10049).Load<uint>((min(((_10046 < _10045) ? _10032 : _10046), 2147483584u) >> 2u) * 4 + 0)))))))));
                                                        bool _10840 = _9412 && (_9413 && (_9415 && (_9882 && (_9883 && (0.100000001490116119384765625f <= heap_Texture2D_float4(NonUniformResourceIndex(min(min((_10704 >> 5u), TITLE_LIMIT), NULL_SLOT))).SampleLevel(_68, float2(_10697, _10699), asfloat(_10818 ? 1077936128u : asuint(((_10808 & 2147483647u) == 0u) ? asfloat(_10808) : min(_10797, _10805)))).w)))));
                                                        _10843 = _10840 ? _8428 : ((_10818 ? _1053 : 1u) + _8428);
                                                        _10844 = uint(_10840);
                                                        _10845 = _10798;
                                                    }
                                                    _20535 = _10843;
                                                    _20536 = (_9412 && (_9413 && (_9415 && (_9882 && (_9883 && (0u != _10844)))))) ? 4294967295u : 0u;
                                                    _20537 = _10845;
                                                }
                                                else
                                                {
                                                    _20535 = _8428;
                                                    _20536 = 4294967295u;
                                                    _20537 = _9870;
                                                }
                                                _10856 = _20535;
                                                _10857 = _20536;
                                                _10858 = _20537;
                                            }
                                            bool _10862 = _9412 && (_9413 && (_9415 && (4294967295u == _10857)));
                                            _10869 = _9871 ? asuint(((_9874 & 2147483647u) == 0u) ? asfloat(_9874) : min(asfloat(_8404), _9409)) : _8404;
                                            _10870 = _9863;
                                            _10871 = _9864;
                                            _10872 = _9865;
                                            _10873 = _10856;
                                            _10874 = _9866;
                                            _10875 = _9867;
                                            _10876 = _9868;
                                            _8404 = _10869;
                                            _8412 = _10870;
                                            _8416 = _10871;
                                            _8418 = _10872;
                                            _8428 = _10873;
                                            _8430 = _10874;
                                            _8432 = _10875;
                                            _8434 = _10876;
                                            if (_10862)
                                            {
                                                rq.CommitNonOpaqueTriangleHit();
                                            }
                                        }
                                        if (rq.CommittedStatus() == COMMITTED_TRIANGLE_HIT)
                                        {
                                            rq1_hit = true;
                                            rq1_t = rq.CommittedRayT();
                                            rq1_bary = rq.CommittedTriangleBarycentrics();
                                            rq1_front = rq.CommittedTriangleFrontFace();
                                            rq1_id = rq.CommittedInstanceID();
                                            rq1_contrib = rq.CommittedInstanceContributionToHitGroupIndex();
                                            rq1_index = rq.CommittedInstanceIndex();
                                            rq1_geom = rq.CommittedGeometryIndex();
                                            rq1_prim = rq.CommittedPrimitiveIndex();
                                            rq1_tri = rt_triangle(rt_instances0.Load(4u * rq.CommittedInstanceIndex()), rq.CommittedGeometryIndex(), rq.CommittedPrimitiveIndex());
                                            rq1_o2w = rq.CommittedObjectToWorld3x4();
                                        }
                                    }
                                    // At X: the committed hit (t, kind, barycentrics, the pointers as status 1) or the values at E; the
                                    // records as the body left them; the iteration count (the loop's); the translator's cap flag false.
                                    _11131 = rq1_n;
                                    _11132 = _8404;
                                    _11133 = rq1_hit ? asuint(rq1_t) : 1176256512u;
                                    _11134 = rq1_hit ? (rq1_front ? 254u : 255u) : 0u;
                                    _11135 = _8412;
                                    _11136 = _8416;
                                    _11137 = _8418;
                                    _11138 = rq1_hit ? 1u : 0u;
                                    _11139 = rq1_hit ? asuint(rq1_bary.x) : 0u;
                                    _11140 = rq1_hit ? asuint(rq1_bary.y) : 0u;
                                    _11141 = rq1_hit ? 1u : 0u;
                                    _11142 = _8430;
                                    _11143 = _8432;
                                    _11144 = _8434;
                                    _20756 = false;
                                    _19854 = true;
                                }
                                uint _20191;
                                uint _20203;
                                uint _20215;
                                uint _20227;
                                uint _20239;
                                uint _20251;
                                uint _20263;
                                uint _20275;
                                uint _20287;
                                uint _20299;
                                uint _20311;
                                uint _20323;
                                uint _20335;
                                uint _20347;
                                uint _20359;
                                uint _20371;
                                uint _20383;
                                bool _20780;
                                if (_19854)
                                {
                                    float _11146 = asfloat(_11133);
                                    uint _11149 = (asfloat(_11142) <= _11146) ? _11136 : 31u;
                                    uint _11154 = uint(asfloat(_11132) <= _11146);
                                    uint _11157 = (asfloat(_11143) < _11146) ? _11144 : 0u;
                                    bool _11158 = 0u != _11138;
                                    uint _11159 = _11158 ? ((4u > (4u & _11138)) ? 1u : 2u) : 0u;
                                    bool _11160 = _1177 <= _11131;
                                    bool _11161 = 0u != _11159;
                                    bool _11162 = !_11161;
                                    uint _20190;
                                    uint _20202;
                                    uint _20214;
                                    uint _20226;
                                    uint _20238;
                                    uint _20250;
                                    uint _20262;
                                    uint _20274;
                                    uint _20286;
                                    uint _20298;
                                    uint _20310;
                                    uint _20322;
                                    uint _20334;
                                    uint _20346;
                                    uint _20358;
                                    uint _20370;
                                    uint _20382;
                                    if (_11160 ? false : _11162)
                                    {
                                        _20190 = _11157;
                                        _20202 = _11149;
                                        _20214 = 4294967295u;
                                        _20226 = _11159;
                                        _20238 = 0u;
                                        _20250 = 4294967295u;
                                        _20262 = 0u;
                                        _20274 = 4294967295u;
                                        _20286 = 4294967295u;
                                        _20298 = 0u;
                                        _20310 = 0u;
                                        _20322 = 3212836864u;
                                        _20334 = 0u;
                                        _20346 = _11154;
                                        _20358 = 0u;
                                        _20370 = 0u;
                                        _20382 = 0u;
                                    }
                                    else
                                    {
                                        uint _11165 = _191 & 4294967040u;
                                        uint64_t _11168 = uint64_t(_11141 >> 3u) << 6ull;
                                        uint _11169 = uint(_11168);
                                        uint _11172 = _11169 + _11165;
                                        bool _11173 = _11172 < _11169;
                                        uint _11176 = (_6829 & 255u) + uint(_11168 >> 32ull);
                                        bool _11179 = 0u != _11141;
                                        uint _11180 = 52u | _11172;
                                        uint _11183 = ((_11176 + uint(_11160 ? _11173 : (_11161 && _11173))) & 255u) << 16u;
                                        uint _11185 = min(((_11180 >> 16u) | _11183), 2097151u);
                                        uint _11188 = min((_11185 << 3u), 2147483584u) >> 2u;
                                        float2 _11195 = float2(0.0f, 0.0f);
                                        uint _11198 = asuint(_11195.x);
                                        uint _11208 = min((_193 + _11198), NULL_SLOT);
                                        uint _11215 = (rq1_contrib);
                                        bool _11220 = _11158 ? (!_11179) : true;
                                        bool _11221 = _11161 ? _11220 : true;
                                        bool _11222 = _11160 ? _11220 : _11221;
                                        uint _11318;
                                        if (_11222)
                                        {
                                            _11318 = 0u;
                                        }
                                        else
                                        {
                                            uint _11223 = 60u | _11172;
                                            uint _11227 = min(((_11223 >> 16u) | _11183), 2097151u);
                                            uint _11230 = min((_11227 << 3u), 2147483584u) >> 2u;
                                            float2 _11237 = float2(0.0f, 0.0f);
                                            uint _11240 = asuint(_11237.x);
                                            uint _11250 = min((_193 + _11240), NULL_SLOT);
                                            uint _11257 = (0u);
                                            uint64_t _11261 = uint64_t(_11138 >> 3u) << 6ull;
                                            uint64_t _11266 = uint64_t(asuint(asfloat(_11257))) << 8ull;
                                            uint _11267 = uint(_11266);
                                            uint _11270 = _11267 + uint(_11261);
                                            bool _11273 = _11158 && (_11179 && (_11270 < _11267));
                                            uint _11279 = 48u | _11270;
                                            uint _11284 = min(((_11279 >> 16u) | ((((uint(_11266 >> 32ull) + uint(_11261 >> 32ull)) + uint(_11160 ? _11273 : (_11161 && _11273))) & 255u) << 16u)), 2097151u);
                                            uint _11287 = min((_11284 << 3u), 2147483584u) >> 2u;
                                            float2 _11294 = float2(0.0f, 0.0f);
                                            uint _11297 = asuint(_11294.x);
                                            uint _11307 = min((_193 + _11297), NULL_SLOT);
                                            _11318 = asuint(asfloat(((rq1_geom << 8u)))) >> 8u;
                                        }
                                        uint _11416;
                                        uint _11417;
                                        uint _11418;
                                        if (_11160 || _11221)
                                        {
                                            _11416 = _11160 ? 1023u : 0u;
                                            _11417 = _11318;
                                            _11418 = 4294967295u;
                                        }
                                        else
                                        {
                                            uint _11322 = 60u | _11172;
                                            uint _11323 = _11138 >> 3u;
                                            uint _11326 = min(((_11322 >> 16u) | _11183), 2097151u);
                                            uint _11329 = min((_11326 << 3u), 2147483584u) >> 2u;
                                            float2 _11336 = float2(0.0f, 0.0f);
                                            uint _11339 = asuint(_11336.x);
                                            uint _11349 = min((_193 + _11339), NULL_SLOT);
                                            uint _11356 = (0u);
                                            uint64_t _11360 = uint64_t(_11323) << 6ull;
                                            uint64_t _11365 = uint64_t(asuint(asfloat(_11356))) << 8ull;
                                            uint _11366 = uint(_11365);
                                            uint _11369 = _11366 + uint(_11360);
                                            uint _11377 = 48u | _11369;
                                            uint _11382 = min(((_11377 >> 16u) | ((((uint(_11365 >> 32ull) + uint(_11360 >> 32ull)) + uint(_11161 && (_11158 && (_11179 && (_11369 < _11366))))) & 255u) << 16u)), 2097151u);
                                            uint _11385 = min((_11382 << 3u), 2147483584u) >> 2u;
                                            float2 _11392 = float2(0.0f, 0.0f);
                                            uint _11395 = asuint(_11392.x);
                                            uint _11405 = min((_193 + _11395), NULL_SLOT);
                                            _11416 = asuint(asfloat(((rq1_geom << 8u)))) >> 8u;
                                            _11417 = _11377;
                                            _11418 = _11323;
                                        }
                                        uint _11993;
                                        uint _11994;
                                        uint _11995;
                                        uint _11996;
                                        if (_11222)
                                        {
                                            _11993 = _11417;
                                            _11994 = 0u;
                                            _11995 = _11418;
                                            _11996 = 0u;
                                        }
                                        else
                                        {
                                            uint _11419 = 7u & _11138;
                                            // The position reads: the committed hit's triangle in its bottom level's copy
                                            // (rq1_tri), when its instance has one.
                                            bool _11420 = rq1_tri != RT_NONE;
                                            rt_count(0u, true);
                                            rt_count(1u, _11420);
                                            bool _11421 = !_11420;
                                            uint _20390;
                                            uint _20393;
                                            uint _20396;
                                            uint _20399;
                                            if (_11160 ? _11421 : (_11161 ? _11421 : true))
                                            {
                                                _20390 = _11417;
                                                _20393 = 0u;
                                                _20396 = _11418;
                                                _20399 = 0u;
                                            }
                                            else
                                            {
                                                uint _11424 = 60u | _11172;
                                                uint _11428 = min(((_11424 >> 16u) | _11183), 2097151u);
                                                uint _11431 = min((_11428 << 3u), 2147483584u) >> 2u;
                                                float2 _11438 = float2(0.0f, 0.0f);
                                                uint _11441 = asuint(_11438.x);
                                                uint _11451 = min((_193 + _11441), NULL_SLOT);
                                                uint _11458 = (0u);
                                                uint64_t _11462 = uint64_t(_11138 >> 3u) << 6ull;
                                                uint64_t _11467 = uint64_t(asuint(asfloat(_11458))) << 8ull;
                                                uint _11468 = uint(_11467);
                                                uint _11470 = uint(_11467 >> 32ull);
                                                uint _11471 = _11468 + uint(_11462);
                                                uint _11473 = 60u | _11468;
                                                bool _11476 = _11158 && (_11179 && (_11420 && (_11471 < _11468)));
                                                uint _11481 = (_11470 + uint(_11462 >> 32ull)) + uint(_11160 ? _11476 : (_11161 && _11476));
                                                uint _11482 = 60u | _11471;
                                                uint _11487 = min(((_11473 >> 16u) | ((_11470 & 255u) << 16u)), 2097151u);
                                                uint _11490 = min((_11487 << 3u), 2147483584u) >> 2u;
                                                float2 _11497 = float2(0.0f, 0.0f);
                                                uint _11500 = asuint(_11497.x);
                                                uint _11510 = min((_193 + _11500), NULL_SLOT);
                                                uint _11517 = (8355711u);
                                                uint _11519 = asuint(asfloat(_11517));
                                                uint _11524 = min(((_11482 >> 16u) | ((_11481 & 255u) << 16u)), 2097151u);
                                                uint _11527 = min((_11524 << 3u), 2147483584u) >> 2u;
                                                float2 _11534 = float2(0.0f, 0.0f);
                                                uint _11537 = asuint(_11534.x);
                                                uint _11547 = min((_193 + _11537), NULL_SLOT);
                                                uint _11554 = (9u);
                                                uint _11558 = _11419 << 2u;
                                                uint _11562 = asuint(asfloat(_11554)) >> ((24u & (_11419 << 3u)) & 31u);
                                                uint _11564 = _11558 & 31u;
                                                uint _11582 = ((1792u & ((1058u >> _11564) << 8u)) | ((1127293456u >> _11564) & 7u)) | (112u & ((1127293456u >> ((28u & (16u + _11558)) & 31u)) << 4u));
                                                uint _11596 = 12u * ((((_11582 >> ((12u & _11562) & 31u)) & 7u) << 8u) >> 8u);
                                                uint _11599 = 12u * ((((_11582 >> ((12u & (_11562 << 2u)) & 31u)) & 7u) << 8u) >> 8u);
                                                uint _11602 = 12u * ((((_11582 >> ((12u & ((66072u >> ((30u & (_11562 << 1u)) & 31u)) << 2u)) & 31u)) & 7u) << 8u) >> 8u);
                                                uint _11603 = _11599 + _11471;
                                                bool _11607 = _11158 && (_11179 && (_11420 && (_11603 < _11599)));
                                                uint _11612 = _11602 + _11471;
                                                bool _11616 = _11158 && (_11179 && (_11420 && (_11612 < _11602)));
                                                uint _11621 = _11596 + _11471;
                                                uint _11627 = min(((_11603 >> 16u) | (((_11481 + uint(_11160 ? _11607 : (_11161 && _11607))) & 255u) << 16u)), 2097151u);
                                                uint _11630 = min((_11627 << 3u), 2147483584u) >> 2u;
                                                float2 _11637 = float2(0.0f, 0.0f);
                                                uint _11640 = asuint(_11637.x);
                                                uint _11650 = min((_193 + _11640), NULL_SLOT);
                                                uint _11655 = min((asuint(_11637.y) + (_11603 & 65535u)), 2147483584u) >> 2u;
                                                uint _11657 = rt_pool.Load(rq1_tri + 12u);
                                                uint _11660 = rt_pool.Load(rq1_tri + 12u + 4u);
                                                uint _11663 = rt_pool.Load(rq1_tri + 12u + 8u);
                                                float3 _11665 = asfloat(uint3(_11657, _11660, _11663));
                                                float _11666 = _11665.x;
                                                float _11668 = _11665.y;
                                                float _11670 = _11665.z;
                                                bool _11674 = _11158 && (_11179 && (_11420 && (_11621 < _11596)));
                                                uint _11684 = min(((_11612 >> 16u) | (((_11481 + uint(_11160 ? _11616 : (_11161 && _11616))) & 255u) << 16u)), 2097151u);
                                                uint _11687 = min((_11684 << 3u), 2147483584u) >> 2u;
                                                float2 _11694 = float2(0.0f, 0.0f);
                                                uint _11697 = asuint(_11694.x);
                                                uint _11707 = min((_193 + _11697), NULL_SLOT);
                                                uint _11712 = min((asuint(_11694.y) + (_11612 & 65535u)), 2147483584u) >> 2u;
                                                uint _11714 = rt_pool.Load(rq1_tri + 0u);
                                                uint _11717 = rt_pool.Load(rq1_tri + 0u + 4u);
                                                uint _11720 = rt_pool.Load(rq1_tri + 0u + 8u);
                                                float3 _11722 = asfloat(uint3(_11714, _11717, _11720));
                                                float _11723 = _11722.x;
                                                float _11725 = _11722.y;
                                                float _11727 = _11722.z;
                                                uint _11733 = min(((_11621 >> 16u) | (((_11481 + uint(_11160 ? _11674 : (_11161 && _11674))) & 255u) << 16u)), 2097151u);
                                                uint _11736 = min((_11733 << 3u), 2147483584u) >> 2u;
                                                float2 _11743 = float2(0.0f, 0.0f);
                                                uint _11746 = asuint(_11743.x);
                                                uint _11756 = min((_193 + _11746), NULL_SLOT);
                                                uint _11761 = min((asuint(_11743.y) + (_11621 & 65535u)), 2147483584u) >> 2u;
                                                float3 _11771 = asfloat(rt_pool.Load3(rq1_tri + 24u));
                                                rt_count(2u, !(dot(cross(_11665 - _11722, _11771 - _11722), cross(_11665 - _11722, _11771 - _11722)) > 0.0f));
                                                float _11772 = _11771.x;
                                                float _11774 = _11771.y;
                                                float _11776 = _11771.z;
                                                bool _11778 = !(16777215u < _11519);
                                                bool _11780 = _11160 ? _11778 : (_11161 ? _11778 : true);
                                                uint _11821;
                                                uint _11822;
                                                uint _11823;
                                                uint _11824;
                                                uint _11825;
                                                uint _11826;
                                                uint _11827;
                                                uint _11828;
                                                uint _11829;
                                                if (_11780)
                                                {
                                                    _11821 = asuint(_11723);
                                                    _11822 = asuint(_11725);
                                                    _11823 = asuint(_11727);
                                                    _11824 = asuint(_11666);
                                                    _11825 = asuint(_11668);
                                                    _11826 = asuint(_11670);
                                                    _11827 = asuint(_11772);
                                                    _11828 = asuint(_11774);
                                                    _11829 = asuint(_11776);
                                                }
                                                else
                                                {
                                                    bool _11781 = int(0u) > int(_11519);
                                                    bool _11783 = _11160 ? _11781 : (_11161 && _11781);
                                                    uint _11787 = _11783 ? (16711422u - (_11783 ? (16777215u & _11519) : 1065353216u)) : 1065353216u;
                                                    float _11800 = asfloat(_11783 ? (2139095040u & (_11783 ? (_11787 << 23u) : _11471)) : 1065353216u);
                                                    precise float _11801 = _11723 * _11800;
                                                    float _11803 = asfloat(_11783 ? (2139095040u & (_11783 ? (_11787 << 15u) : 1065353216u)) : 1065353216u);
                                                    precise float _11804 = _11725 * _11803;
                                                    float _11806 = asfloat(_11783 ? (2139095040u & (_11783 ? (_11787 << 7u) : 1065353216u)) : 1065353216u);
                                                    precise float _11807 = _11727 * _11806;
                                                    precise float _11809 = _11666 * _11800;
                                                    precise float _11811 = _11668 * _11803;
                                                    precise float _11813 = _11670 * _11806;
                                                    precise float _11815 = _11772 * _11800;
                                                    precise float _11817 = _11774 * _11803;
                                                    precise float _11819 = _11776 * _11806;
                                                    _11821 = asuint(_11801);
                                                    _11822 = asuint(_11804);
                                                    _11823 = asuint(_11807);
                                                    _11824 = asuint(_11809);
                                                    _11825 = asuint(_11811);
                                                    _11826 = asuint(_11813);
                                                    _11827 = asuint(_11815);
                                                    _11828 = asuint(_11817);
                                                    _11829 = asuint(_11819);
                                                }
                                                float _11831 = asfloat(_11822);
                                                precise float _11832 = asfloat(_11825) - _11831;
                                                precise float _11834 = asfloat(_11828) - _11831;
                                                float _11836 = asfloat(_11821);
                                                precise float _11837 = asfloat(_11824) - _11836;
                                                precise float _11839 = asfloat(_11827) - _11836;
                                                float _11841 = asfloat(_11823);
                                                precise float _11842 = asfloat(_11826) - _11841;
                                                precise float _11843 = _11832 * _11832;
                                                precise float _11844 = _11834 * _11834;
                                                precise float _11846 = asfloat(_11829) - _11841;
                                                precise float _11847 = _11837 * _11837;
                                                precise float _11848 = _11847 + _11843;
                                                precise float _11849 = _11839 * _11839;
                                                precise float _11850 = _11849 + _11844;
                                                precise float _11851 = _11842 * _11842;
                                                precise float _11852 = _11851 + _11848;
                                                precise float _11853 = _11846 * _11846;
                                                precise float _11854 = _11853 + _11850;
                                                float _11855 = rsqrt(_11852);
                                                float _11856 = rsqrt(_11854);
                                                precise float _11857 = _11837 * _11855;
                                                precise float _11858 = _11842 * _11855;
                                                precise float _11859 = _11832 * _11855;
                                                precise float _11860 = _11846 * _11856;
                                                precise float _11861 = _11834 * _11856;
                                                precise float _11862 = _11839 * _11856;
                                                precise float _11863 = _11857 * _11860;
                                                precise float _11864 = _11858 * _11861;
                                                precise float _11865 = (-0.0f) - _11863;
                                                precise float _11866 = _11858 * _11862;
                                                precise float _11867 = _11866 + _11865;
                                                precise float _11868 = _11859 * _11862;
                                                precise float _11869 = (-0.0f) - _11864;
                                                precise float _11870 = _11859 * _11860;
                                                precise float _11871 = _11870 + _11869;
                                                precise float _11872 = _11867 * _11867;
                                                precise float _11873 = (-0.0f) - _11868;
                                                precise float _11874 = _11857 * _11861;
                                                precise float _11875 = _11874 + _11873;
                                                precise float _11876 = _11871 * _11871;
                                                precise float _11877 = _11876 + _11872;
                                                precise float _11878 = _11875 * _11875;
                                                precise float _11879 = _11878 + _11877;
                                                float _11880 = rsqrt(_11879);
                                                precise float _11881 = _11880 * _11871;
                                                uint _11882 = asuint(_11881);
                                                precise float _11883 = _11880 * _11867;
                                                uint _11884 = asuint(_11883);
                                                precise float _11885 = _11880 * _11875;
                                                uint _11886 = asuint(_11885);
                                                uint _20389;
                                                uint _20395;
                                                uint _20398;
                                                if (_11780)
                                                {
                                                    _20389 = _11886;
                                                    _20395 = _11882;
                                                    _20398 = _11884;
                                                }
                                                else
                                                {
                                                    uint _11888 = (_11519 >> 24u) & 63u;
                                                    bool _11890 = !(0u != _11888);
                                                    uint _20388;
                                                    uint _20394;
                                                    uint _20397;
                                                    if (_11160 ? _11890 : (_11161 ? _11890 : true))
                                                    {
                                                        _20388 = _11886;
                                                        _20394 = _11882;
                                                        _20397 = _11884;
                                                    }
                                                    else
                                                    {
                                                        uint _11896 = (9u * ((_11888 << 8u) >> 8u)) << 2u;
                                                        uint _11897 = _11896 + 31800u;
                                                        uint _11902 = (_11897 - 29496u) >> 2u;
                                                        uint _11909 = ((_11897 + 4u) - 29496u) >> 2u;
                                                        uint _11916 = ((_11897 + 8u) - 29496u) >> 2u;
                                                        uint _11923 = ((_11897 + 12u) - 29496u) >> 2u;
                                                        uint _11928 = 31816u + _11896;
                                                        uint _11931 = (_11928 - 29496u) >> 2u;
                                                        uint _11938 = ((_11928 + 4u) - 29496u) >> 2u;
                                                        uint _11945 = ((_11928 + 8u) - 29496u) >> 2u;
                                                        uint _11952 = ((_11928 + 12u) - 29496u) >> 2u;
                                                        uint _11958 = ((_11896 + 31832u) - 29496u) >> 2u;
                                                        precise float _11964 = _11881 * asfloat(_138[(_11916 > 1185u) ? 1185u : _11916]);
                                                        precise float _11966 = _11881 * asfloat(_138[(_11909 > 1185u) ? 1185u : _11909]);
                                                        precise float _11968 = _11881 * asfloat(_138[(_11902 > 1185u) ? 1185u : _11902]);
                                                        precise float _11970 = asfloat(_138[(_11938 > 1185u) ? 1185u : _11938]) * _11883;
                                                        precise float _11971 = _11970 + _11964;
                                                        precise float _11973 = asfloat(_138[(_11931 > 1185u) ? 1185u : _11931]) * _11883;
                                                        precise float _11974 = _11973 + _11966;
                                                        precise float _11976 = asfloat(_138[(_11923 > 1185u) ? 1185u : _11923]) * _11883;
                                                        precise float _11977 = _11976 + _11968;
                                                        precise float _11979 = asfloat(_138[(_11958 > 1185u) ? 1185u : _11958]) * _11885;
                                                        precise float _11980 = _11979 + _11971;
                                                        precise float _11983 = asfloat(_138[(_11952 > 1185u) ? 1185u : _11952]) * _11885;
                                                        precise float _11984 = _11983 + _11974;
                                                        precise float _11987 = asfloat(_138[(_11945 > 1185u) ? 1185u : _11945]) * _11885;
                                                        precise float _11988 = _11987 + _11977;
                                                        _20388 = asuint(_11980);
                                                        _20394 = asuint(_11988);
                                                        _20397 = asuint(_11984);
                                                    }
                                                    _20389 = _20388;
                                                    _20395 = _20394;
                                                    _20398 = _20397;
                                                }
                                                _20390 = _20389;
                                                _20393 = 4294967295u;
                                                _20396 = _20395;
                                                _20399 = _20398;
                                            }
                                            _11993 = _20390;
                                            _11994 = _20393;
                                            _11995 = _20396;
                                            _11996 = _20399;
                                        }
                                        bool _11997 = 4294967295u == _11994;
                                        bool _11998 = !_11997;
                                        uint _12165;
                                        uint _12166;
                                        uint _12167;
                                        if (_11160 ? _11998 : (_11161 ? _11998 : true))
                                        {
                                            _12165 = 0u;
                                            _12166 = 0u;
                                            _12167 = 0u;
                                        }
                                        else
                                        {
                                            uint _12001 = 16u | _11172;
                                            uint _12002 = 32u | _11172;
                                            uint _12005 = min(((_11172 >> 16u) | _11183), 2097151u);
                                            uint _12008 = min((_12005 << 3u), 2147483584u) >> 2u;
                                            float2 _12015 = float2(0.0f, 0.0f);
                                            uint _12018 = asuint(_12015.x);
                                            uint _12028 = min((_193 + _12018), NULL_SLOT);
                                            uint _12033 = min((asuint(_12015.y) + (_11172 & 65535u)), 2147483584u) >> 2u;
                                            uint _12035 = (asuint(rq1_o2w[0][0]));
                                            uint _12038 = (asuint(rq1_o2w[0][1]));
                                            uint _12041 = (asuint(rq1_o2w[0][2]));
                                            float3 _12043 = asfloat(uint3(_12035, _12038, _12041));
                                            uint _12050 = min(((_12001 >> 16u) | _11183), 2097151u);
                                            uint _12053 = min((_12050 << 3u), 2147483584u) >> 2u;
                                            float2 _12060 = float2(0.0f, 0.0f);
                                            uint _12063 = asuint(_12060.x);
                                            uint _12073 = min((_193 + _12063), NULL_SLOT);
                                            uint _12078 = min((asuint(_12060.y) + (_12001 & 65535u)), 2147483584u) >> 2u;
                                            uint _12080 = (asuint(rq1_o2w[1][0]));
                                            uint _12083 = (asuint(rq1_o2w[1][1]));
                                            uint _12086 = (asuint(rq1_o2w[1][2]));
                                            float3 _12088 = asfloat(uint3(_12080, _12083, _12086));
                                            uint _12094 = min(((_12002 >> 16u) | _11183), 2097151u);
                                            uint _12097 = min((_12094 << 3u), 2147483584u) >> 2u;
                                            float2 _12104 = float2(0.0f, 0.0f);
                                            uint _12107 = asuint(_12104.x);
                                            uint _12117 = min((_193 + _12107), NULL_SLOT);
                                            uint _12122 = min((asuint(_12104.y) + (_12002 & 65535u)), 2147483584u) >> 2u;
                                            float3 _12132 = asfloat(uint3((asuint(rq1_o2w[2][0])), (asuint(rq1_o2w[2][1])), (asuint(rq1_o2w[2][2]))));
                                            bool _12136 = _11997 && (254u == _11134);
                                            float _12140 = asfloat(_11995);
                                            precise float _12141 = _12140 * _12043.x;
                                            precise float _12142 = _12140 * _12088.x;
                                            precise float _12143 = _12140 * _12132.x;
                                            float _12144 = asfloat(_11996);
                                            precise float _12145 = _12043.y * _12144;
                                            precise float _12146 = _12145 + _12141;
                                            precise float _12147 = _12088.y * _12144;
                                            precise float _12148 = _12147 + _12142;
                                            precise float _12149 = _12132.y * _12144;
                                            precise float _12150 = _12149 + _12143;
                                            float _12151 = asfloat(_11993);
                                            precise float _12152 = _12043.z * _12151;
                                            precise float _12153 = _12152 + _12146;
                                            precise float _12154 = _12088.z * _12151;
                                            precise float _12155 = _12154 + _12148;
                                            precise float _12156 = _12132.z * _12151;
                                            precise float _12157 = _12156 + _12150;
                                            float _12158 = asfloat((_11160 ? _12136 : (_11161 && _12136)) ? 1065353216u : 3212836864u);
                                            precise float _12159 = _12158 * _12153;
                                            precise float _12161 = _12158 * _12155;
                                            precise float _12163 = _12158 * _12157;
                                            _12165 = asuint(_12163);
                                            _12166 = asuint(_12161);
                                            _12167 = asuint(_12159);
                                        }
                                        uint _12325;
                                        uint _12326;
                                        uint _12327;
                                        uint _12328;
                                        uint _12329;
                                        uint _12330;
                                        if (_11160 || _11162)
                                        {
                                            _12325 = _11172;
                                            _12326 = 0u;
                                            _12327 = 4294967295u;
                                            _12328 = 4294967295u;
                                            _12329 = 0u;
                                            _12330 = 3212836864u;
                                        }
                                        else
                                        {
                                            uint _12169 = _11165 | 112u;
                                            uint _12170 = _12169 + _11169;
                                            uint _12178 = min(((_12170 >> 16u) | (((_11176 + uint(_12170 < _12169)) & 255u) << 16u)), 2097151u);
                                            uint _12181 = min((_12178 << 3u), 2147483584u) >> 2u;
                                            float2 _12188 = float2(0.0f, 0.0f);
                                            uint _12191 = asuint(_12188.x);
                                            uint _12201 = min((_193 + _12191), NULL_SLOT);
                                            uint _12208 = (rq1_index);
                                            uint _12316;
                                            uint _12317;
                                            if (_11220)
                                            {
                                                _12316 = _11172;
                                                _12317 = 4294967295u;
                                            }
                                            else
                                            {
                                                uint _12212 = 60u | _11172;
                                                uint _12213 = 7u & _11138;
                                                uint _12217 = min(((_12212 >> 16u) | _11183), 2097151u);
                                                uint _12220 = min((_12217 << 3u), 2147483584u) >> 2u;
                                                float2 _12227 = float2(0.0f, 0.0f);
                                                uint _12230 = asuint(_12227.x);
                                                uint _12240 = min((_193 + _12230), NULL_SLOT);
                                                uint _12247 = (0u);
                                                uint64_t _12254 = uint64_t(_11138 >> 3u) << 6ull;
                                                uint _12260 = (_11158 && (_11179 && (2u > _12213))) ? ((_12213 << 2u) + 52u) : 52u;
                                                uint _12261 = _12260 + uint(_12254);
                                                uint64_t _12268 = uint64_t(asuint(asfloat(_12247))) << 8ull;
                                                uint _12272 = _12261 + uint(_12268);
                                                uint _12283 = min(((_12272 >> 16u) | (((((uint(_12254 >> 32ull) + uint(_11158 && (_11179 && (_12261 < _12260)))) + uint(_12268 >> 32ull)) + uint(_11158 && (_11179 && (_12272 < _12261)))) & 255u) << 16u)), 2097151u);
                                                uint _12286 = min((_12283 << 3u), 2147483584u) >> 2u;
                                                float2 _12293 = float2(0.0f, 0.0f);
                                                uint _12296 = asuint(_12293.x);
                                                uint _12306 = min((_193 + _12296), NULL_SLOT);
                                                _12316 = _12272;
                                                _12317 = asuint(asfloat((rq1_prim)));
                                            }
                                            precise float _12320 = 0.0f + _11146;
                                            _12325 = _12316;
                                            _12326 = (asfloat(_11135) <= _11146) ? _11137 : 0u;
                                            _12327 = 65535u & asuint(asfloat(_12208));
                                            _12328 = _12317;
                                            _12329 = uint(254u == _11134);
                                            _12330 = asuint(_12320);
                                        }
                                        _20190 = _11157;
                                        _20202 = _11149;
                                        _20214 = _11416;
                                        _20226 = _12325;
                                        _20238 = _12326;
                                        _20250 = _12327;
                                        _20262 = _11140;
                                        _20274 = _11318 + (16777215u & asuint(asfloat(_11215)));
                                        _20286 = _12328;
                                        _20298 = _12329;
                                        _20310 = 1u;
                                        _20322 = _12330;
                                        _20334 = _11139;
                                        _20346 = _11154;
                                        _20358 = _12165;
                                        _20370 = _12166;
                                        _20382 = _12167;
                                    }
                                    _20191 = _20190;
                                    _20203 = _20202;
                                    _20215 = _20214;
                                    _20227 = _20226;
                                    _20239 = _20238;
                                    _20251 = _20250;
                                    _20263 = _20262;
                                    _20275 = _20274;
                                    _20287 = _20286;
                                    _20299 = _20298;
                                    _20311 = _20310;
                                    _20323 = _20322;
                                    _20335 = _20334;
                                    _20347 = _20346;
                                    _20359 = _20358;
                                    _20371 = _20370;
                                    _20383 = _20382;
                                    _20780 = true;
                                }
                                else
                                {
                                    _20191 = _766;
                                    _20203 = _766;
                                    _20215 = _766;
                                    _20227 = _766;
                                    _20239 = _766;
                                    _20251 = _766;
                                    _20263 = _766;
                                    _20275 = _766;
                                    _20287 = _766;
                                    _20299 = _766;
                                    _20311 = _766;
                                    _20323 = _766;
                                    _20335 = _766;
                                    _20347 = _766;
                                    _20359 = _766;
                                    _20371 = _766;
                                    _20383 = _766;
                                    _20780 = false;
                                }
                                _20192 = _20191;
                                _20204 = _20203;
                                _20216 = _20215;
                                _20228 = _20227;
                                _20240 = _20239;
                                _20252 = _20251;
                                _20264 = _20263;
                                _20276 = _20275;
                                _20288 = _20287;
                                _20300 = _20299;
                                _20312 = _20311;
                                _20324 = _20323;
                                _20336 = _20335;
                                _20348 = _20347;
                                _20360 = _20359;
                                _20372 = _20371;
                                _20384 = _20383;
                                _20757 = _20756;
                                _20781 = _20780;
                            }
                            _20193 = _20192;
                            _20205 = _20204;
                            _20217 = _20216;
                            _20229 = _20228;
                            _20241 = _20240;
                            _20253 = _20252;
                            _20265 = _20264;
                            _20277 = _20276;
                            _20289 = _20288;
                            _20301 = _20300;
                            _20313 = _20312;
                            _20325 = _20324;
                            _20337 = _20336;
                            _20349 = _20348;
                            _20361 = _20360;
                            _20373 = _20372;
                            _20385 = _20384;
                            _20758 = _20757;
                            _20782 = _20781;
                        }
                        _20194 = _20193;
                        _20206 = _20205;
                        _20218 = _20217;
                        _20230 = _20229;
                        _20242 = _20241;
                        _20254 = _20253;
                        _20266 = _20265;
                        _20278 = _20277;
                        _20290 = _20289;
                        _20302 = _20301;
                        _20314 = _20313;
                        _20326 = _20325;
                        _20338 = _20337;
                        _20350 = _20349;
                        _20362 = _20361;
                        _20374 = _20373;
                        _20386 = _20385;
                        _20759 = _20758;
                        _20783 = _20782;
                    }
                    _20195 = _20194;
                    _20207 = _20206;
                    _20219 = _20218;
                    _20231 = _20230;
                    _20243 = _20242;
                    _20255 = _20254;
                    _20267 = _20266;
                    _20279 = _20278;
                    _20291 = _20290;
                    _20303 = _20302;
                    _20315 = _20314;
                    _20327 = _20326;
                    _20339 = _20338;
                    _20351 = _20350;
                    _20363 = _20362;
                    _20375 = _20374;
                    _20387 = _20386;
                    _20760 = _20759;
                    _20784 = _20783;
                }
                _12347 = _20195;
                _12348 = _20207;
                _12349 = _20219;
                _12350 = _20231;
                _12351 = _20243;
                _12352 = _20255;
                _12353 = _20267;
                _12354 = _20279;
                _12355 = _20291;
                _12356 = _20303;
                _12357 = _20315;
                _12358 = _20327;
                _12359 = _20339;
                _12360 = _20351;
                _12361 = _20363;
                _12362 = _20375;
                _12363 = _20387;
                _20761 = _20760;
                _19852 = _20784;
            }
            else
            {
                uint _20189;
                uint _20201;
                uint _20213;
                uint _20225;
                uint _20237;
                uint _20249;
                uint _20261;
                uint _20273;
                uint _20285;
                uint _20297;
                uint _20309;
                uint _20321;
                uint _20333;
                uint _20345;
                uint _20357;
                uint _20369;
                uint _20381;
                bool _20753;
                bool _20778;
                if (_1217 || (_1239 || _1261))
                {
                    _20189 = 0u;
                    _20201 = 31u;
                    _20213 = 4294967295u;
                    _20225 = _1053;
                    _20237 = 0u;
                    _20249 = 4294967295u;
                    _20261 = 0u;
                    _20273 = 4294967295u;
                    _20285 = 4294967295u;
                    _20297 = 0u;
                    _20309 = 0u;
                    _20321 = 3212836864u;
                    _20333 = 0u;
                    _20345 = 0u;
                    _20357 = 0u;
                    _20369 = 0u;
                    _20381 = 0u;
                    _20753 = false;
                    _20778 = true;
                }
                else
                {
                    uint _20188;
                    uint _20200;
                    uint _20212;
                    uint _20224;
                    uint _20236;
                    uint _20248;
                    uint _20260;
                    uint _20272;
                    uint _20284;
                    uint _20296;
                    uint _20308;
                    uint _20320;
                    uint _20332;
                    uint _20344;
                    uint _20356;
                    uint _20368;
                    uint _20380;
                    bool _20752;
                    bool _20777;
                    if ((((516u >> _1214) & 1u) != 0u) || ((((516u >> _1236) & 1u) != 0u) || (((516u >> _1258) & 1u) != 0u)))
                    {
                        _20188 = 0u;
                        _20200 = 31u;
                        _20212 = 4294967295u;
                        _20224 = _1053;
                        _20236 = 0u;
                        _20248 = 4294967295u;
                        _20260 = 0u;
                        _20272 = 4294967295u;
                        _20284 = 4294967295u;
                        _20296 = 0u;
                        _20308 = 0u;
                        _20320 = 3212836864u;
                        _20332 = 0u;
                        _20344 = 0u;
                        _20356 = 0u;
                        _20368 = 0u;
                        _20380 = 0u;
                        _20752 = false;
                        _20777 = true;
                    }
                    else
                    {
                        uint _1277 = (_1009 >> 23u) & 255u;
                        bool _1281 = _1277 == 255u;
                        bool _1282 = (_1009 & 8388607u) == 0u;
                        uint _1287 = _1281 ? 9u : ((_1277 == 0u) ? (_1282 ? 6u : 7u) : 8u);
                        uint _1294 = ((!_1282) && _1281) ? uint((_1009 & 4194304u) != 0u) : (((_1009 >> 31u) != 0u) ? (11u - _1287) : _1287);
                        uint _1299 = (_1000 >> 23u) & 255u;
                        bool _1303 = _1299 == 255u;
                        bool _1304 = (_1000 & 8388607u) == 0u;
                        uint _1309 = _1303 ? 9u : ((_1299 == 0u) ? (_1304 ? 6u : 7u) : 8u);
                        uint _1316 = ((!_1304) && _1303) ? uint((_1000 & 4194304u) != 0u) : (((_1000 >> 31u) != 0u) ? (11u - _1309) : _1309);
                        uint _1321 = (_1004 >> 23u) & 255u;
                        bool _1325 = _1321 == 255u;
                        bool _1326 = (_1004 & 8388607u) == 0u;
                        uint _1331 = _1325 ? 9u : ((_1321 == 0u) ? (_1326 ? 6u : 7u) : 8u);
                        uint _1338 = ((!_1326) && _1325) ? uint((_1004 & 4194304u) != 0u) : (((_1004 >> 31u) != 0u) ? (11u - _1331) : _1331);
                        uint _20187;
                        uint _20199;
                        uint _20211;
                        uint _20223;
                        uint _20235;
                        uint _20247;
                        uint _20259;
                        uint _20271;
                        uint _20283;
                        uint _20295;
                        uint _20307;
                        uint _20319;
                        uint _20331;
                        uint _20343;
                        uint _20355;
                        uint _20367;
                        uint _20379;
                        bool _20751;
                        bool _20776;
                        if ((((3u >> _1294) & 1u) != 0u) || ((((3u >> _1316) & 1u) != 0u) || (((3u >> _1338) & 1u) != 0u)))
                        {
                            _20187 = 0u;
                            _20199 = 31u;
                            _20211 = 4294967295u;
                            _20223 = _1053;
                            _20235 = 0u;
                            _20247 = 4294967295u;
                            _20259 = 0u;
                            _20271 = 4294967295u;
                            _20283 = 4294967295u;
                            _20295 = 0u;
                            _20307 = 0u;
                            _20319 = 3212836864u;
                            _20331 = 0u;
                            _20343 = 0u;
                            _20355 = 0u;
                            _20367 = 0u;
                            _20379 = 0u;
                            _20751 = false;
                            _20776 = true;
                        }
                        else
                        {
                            uint _20186;
                            uint _20198;
                            uint _20210;
                            uint _20222;
                            uint _20234;
                            uint _20246;
                            uint _20258;
                            uint _20270;
                            uint _20282;
                            uint _20294;
                            uint _20306;
                            uint _20318;
                            uint _20330;
                            uint _20342;
                            uint _20354;
                            uint _20366;
                            uint _20378;
                            bool _20750;
                            bool _20775;
                            if ((((516u >> _1294) & 1u) != 0u) || ((((516u >> _1316) & 1u) != 0u) || (((516u >> _1338) & 1u) != 0u)))
                            {
                                _20186 = 0u;
                                _20198 = 31u;
                                _20210 = 4294967295u;
                                _20222 = _1053;
                                _20234 = 0u;
                                _20246 = 4294967295u;
                                _20258 = 0u;
                                _20270 = 4294967295u;
                                _20282 = 4294967295u;
                                _20294 = 0u;
                                _20306 = 0u;
                                _20318 = 3212836864u;
                                _20330 = 0u;
                                _20342 = 0u;
                                _20354 = 0u;
                                _20366 = 0u;
                                _20378 = 0u;
                                _20750 = false;
                                _20775 = true;
                            }
                            else
                            {
                                uint _1355 = _192 & 65535u;
                                // site 2 (console E 0x2248, X 0x3E40; path B): the walk as a host ray query of structure view 0 (t248).
                                // Ray: origin (_1415, _1413, _1414) = o + 0 d, direction (_999, _1008, _1003), t min 0, t max 10000,
                                // mask _973 (0xD5 on this path), back faces culled. Each non-opaque candidate runs the console's body
                                // (family B records, the alpha test) and commits where its decision _5259 is -1.
                                uint _5528;
                                uint _5529;
                                uint _5530;
                                uint _5531;
                                uint _5532;
                                uint _5533;
                                uint _5534;
                                uint _5535;
                                uint _5536;
                                uint _5537;
                                uint _5538;
                                uint _5539;
                                uint _5540;
                                bool _19870;
                                bool _20749;
                                uint rq2_id = 0u;
                                uint rq2_contrib = 0u;
                                uint rq2_index = 0u;
                                uint rq2_geom = 0u;
                                uint rq2_prim = 0u;
                                uint rq2_tri = RT_NONE;
                                float3x4 rq2_o2w = (float3x4)0;
                                float2 rq2_bary = float2(0.0f, 0.0f);
                                bool rq2_front = false;
                                bool rq2_hit = false;
                                uint rq2_n = 0u;  // the walk's iteration count (console v21): the candidates the loop ran
                                float rq2_t = 0.0f;
                                {
                                    bool _1412 = 4294967295u == _1088;
                                    precise float _1413 = _1012 + _1183;
                                    precise float _1414 = _1011 + _1187;
                                    precise float _1415 = _1010 + _1185;
                                    // The wave's candidate instance (console s78) and its address: on the host each lane's own
                                    // candidate, an instance (pointer 1); the address only addresses the reads that are its fields.
                                    uint _1441 = 1u;
                                    uint _2261 = 0u;
                                    uint _2263 = 0u;
                                    // The records the body carries from candidate to candidate, as at E.
                                    uint _2958 = 31u;
                                    uint _2966 = 0u;
                                    uint _2970 = 1176256512u;
                                    uint _2972 = 1176256512u;
                                    uint _2982 = 0u;
                                    uint _2984 = 1176256512u;
                                    uint _2986 = 0u;
                                    float3 rq_o = float3(_1415, _1413, _1414);
                                    float3 rq_d = float3(_999, _1008, _1003);
                                    float rq_tmax = asfloat(1176256512u);
                                    if ((0.0f < rq_tmax) && !any(isnan(rq_o)) && !any(isnan(rq_d)))
                                    {
                                        RayDesc rq_ray = { rq_o, 0.0f, rq_d, rq_tmax };
                                        RayQuery<RAY_FLAG_CULL_BACK_FACING_TRIANGLES | RAY_FLAG_SKIP_PROCEDURAL_PRIMITIVES> rq;
                                        rq.TraceRayInline(scene0, RAY_FLAG_CULL_BACK_FACING_TRIANGLES | RAY_FLAG_SKIP_PROCEDURAL_PRIMITIVES, _973, rq_ray);
                                        while (rq.Proceed())
                                        {
                                            // The title's stop (console 0x368C, v_cmp_le_u32 s66, v21; s66 = cb +0x1AC, _1177): a lane whose count has
                                            // reached the cap leaves the walk with its committed state.
                                            if (_1177 <= rq2_n)
                                            {
                                                rq.Abort();
                                                break;
                                            }
                                            rq2_n += 1u;
                                            // The candidate: t, its range test against the committed t, barycentrics, kind; culling is the flag's.
                                            float _3967 = rq.CandidateTriangleRayT();
                                            uint _3968 = asuint(_3967);
                                            float _3006 = (rq.CommittedStatus() == COMMITTED_TRIANGLE_HIT) ? rq.CommittedRayT() : rq_tmax;
                                            bool _3970 = 0.0f <= _3967;
                                            bool _3971 = _3967 < _3006;
                                            bool _3973 = true;
                                            // The walk runs the body only for a candidate in [0, the committed t); the query may offer one at it.
                                            if (!(_3970 && _3971))
                                            {
                                                continue;
                                            }
                                            float _3991 = rq.CandidateTriangleBarycentrics().x;
                                            uint _3992 = asuint(_3991);
                                            float _3994 = rq.CandidateTriangleBarycentrics().y;
                                            uint _3995 = asuint(_3994);
                                            uint _3996 = rq.CandidateTriangleFrontFace() ? 254u : 255u;
                                            uint _2961 = 1u;  // the candidate triangle pointer: a triangle
                                            uint _3822 = 0u;  // walk state, not read (dead in the compiled program)
                                            uint _3863 = 0u;  // walk state, not read (dead in the compiled program)
                                            uint rqc_id = rq.CandidateInstanceID();
                                            uint rqc_contrib = rq.CandidateInstanceContributionToHitGroupIndex();
                                            uint rqc_geom = rq.CandidateGeometryIndex();
                                            uint rqc_prim = rq.CandidatePrimitiveIndex();
                                            uint _5270;
                                            uint _5271;
                                            uint _5272;
                                            uint _5273;
                                            uint _5274;
                                            uint _5275;
                                            uint _5276;
                                            uint _4001 = _2261 + (_191 & 4294967040u);
                                            uint _4005 = (_2263 + (_1355 & 255u)) + uint(_4001 < _2261);
                                            uint _4006 = _4001 | 52u;
                                            bool _4007 = 0u != _2961;
                                            bool _4008 = _1441 != 0u;
                                            uint _4011 = (_4005 & 255u) << 16u;
                                            uint _4013 = min(((_4006 >> 16u) | _4011), 2097151u);
                                            uint _4016 = min((_4013 << 3u), 2147483584u) >> 2u;
                                            float2 _4023 = float2(0.0f, 0.0f);
                                            uint _4026 = asuint(_4023.x);
                                            uint _4036 = min((_193 + _4026), NULL_SLOT);
                                            uint _4043 = (rqc_contrib);
                                            bool _4049 = _4007 ? (!_4008) : true;
                                            uint _4146;
                                            uint _4147;
                                            uint _4148;
                                            if (_4049)
                                            {
                                                _4146 = 0u;
                                                _4147 = _4005;
                                                _4148 = _3822;
                                            }
                                            else
                                            {
                                                uint _4050 = _4001 | 60u;
                                                uint _4054 = min(((_4050 >> 16u) | _4011), 2097151u);
                                                uint _4057 = min((_4054 << 3u), 2147483584u) >> 2u;
                                                float2 _4064 = float2(0.0f, 0.0f);
                                                uint _4067 = asuint(_4064.x);
                                                uint _4077 = min((_193 + _4067), NULL_SLOT);
                                                uint _4084 = (0u);
                                                uint64_t _4088 = uint64_t(_2961 >> 3u) << 6ull;
                                                uint _4089 = uint(_4088);
                                                uint _4091 = uint(_4088 >> 32ull);
                                                uint64_t _4093 = uint64_t(asuint(asfloat(_4084))) << 8ull;
                                                uint _4094 = uint(_4093);
                                                uint _4097 = _4094 + _4089;
                                                uint _4107 = 48u | _4097;
                                                uint _4112 = min(((_4107 >> 16u) | ((((uint(_4093 >> 32ull) + _4091) + uint(_3970 && (_3971 && (_3973 && (_4007 && (_4008 && (_4097 < _4094))))))) & 255u) << 16u)), 2097151u);
                                                uint _4115 = min((_4112 << 3u), 2147483584u) >> 2u;
                                                float2 _4122 = float2(0.0f, 0.0f);
                                                uint _4125 = asuint(_4122.x);
                                                uint _4135 = min((_193 + _4125), NULL_SLOT);
                                                _4146 = asuint(asfloat(((rqc_geom << 8u)))) >> 8u;
                                                _4147 = _4089;
                                                _4148 = _4091;
                                            }
                                            uint _4149 = _4146 + (16383u & asuint(asfloat(_4043)));
                                            uint _4150 = _4149 * 116u;
                                            uint _4156 = asuint(asfloat(table_lists.Load<uint>((_1182 >> 2u) * 4 + 0)));
                                            uint _4164 = asuint(asfloat(view_shifts.Load<uint>((min((min(_4156, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                                            uint _4165 = _4150 + _4164;
                                            uint _4168 = min(_4156, NULL_SLOT);
                                            uint _4175 = asuint(asfloat(heap_ByteAddressBuffer(_4168).Load<uint>((min(((_4165 < _4164) ? _4150 : _4165), 2147483584u) >> 2u) * 4 + 0)));
                                            uint _4176 = 512u & _4175;
                                            bool _4177 = 0u == _4176;
                                            uint _5209;
                                            uint _5210;
                                            uint _5211;
                                            uint _5212;
                                            uint _5213;
                                            uint _5214;
                                            uint _5215;
                                            if (_4177)
                                            {
                                                uint _4178 = 2048u & _4175;
                                                bool _4180 = 0u == _4178;
                                                uint _5155;
                                                uint _5156;
                                                uint _5157;
                                                uint _5158;
                                                uint _5159;
                                                if (_4180)
                                                {
                                                    uint _4181 = 245760u & _4175;
                                                    bool _4183 = 0u == _4181;
                                                    uint _5009;
                                                    uint _5010;
                                                    uint _5011;
                                                    uint _5012;
                                                    uint _5013;
                                                    uint _5014;
                                                    if (_4183)
                                                    {
                                                        bool _4184 = _2982 >= _1053;
                                                        uint _20724;
                                                        uint _20725;
                                                        uint _20726;
                                                        uint _20727;
                                                        uint _20728;
                                                        uint _20729;
                                                        if (_1412 ? _4184 : true)
                                                        {
                                                            _20724 = _2986;
                                                            _20725 = _4149;
                                                            _20726 = 4294967295u;
                                                            _20727 = _2984;
                                                            _20728 = _2982;
                                                            _20729 = _3863;
                                                        }
                                                        else
                                                        {
                                                            uint _4186 = _4150 + 4u;
                                                            uint _4191 = asuint(asfloat(table_lists.Load<uint>((_1182 >> 2u) * 4 + 0)));
                                                            uint _4199 = asuint(asfloat(view_shifts.Load<uint>((min((min(_4191, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                                                            uint _4200 = _4186 + _4199;
                                                            uint _4203 = min(_4191, NULL_SLOT);
                                                            uint _4211 = _4150 + 12u;
                                                            uint _4212 = _4211 + _4199;
                                                            uint _4221 = _4150 + 16u;
                                                            uint _4222 = _4221 + _4199;
                                                            uint _4231 = _4150 + 68u;
                                                            uint _4233 = _4231 + _4199;
                                                            uint _4237 = min(((_4233 < _4199) ? _4231 : _4233), 2147483584u) >> 2u;
                                                            float4 _4250 = asfloat(uint4(heap_ByteAddressBuffer(_4203).Load<uint>(_4237 * 4 + 0), heap_ByteAddressBuffer(_4203).Load<uint>((_4237 + 1u) * 4 + 0), heap_ByteAddressBuffer(_4203).Load<uint>((_4237 + 2u) * 4 + 0), heap_ByteAddressBuffer(_4203).Load<uint>((_4237 + 3u) * 4 + 0)));
                                                            float _4253 = _4250.z;
                                                            uint _4254 = asuint(_4253);
                                                            uint _4256 = _4150 + 84u;
                                                            uint _4258 = _4256 + _4199;
                                                            float _4265 = asfloat(heap_ByteAddressBuffer(_4203).Load<uint>((min(((_4258 < _4199) ? _4256 : _4258), 2147483584u) >> 2u) * 4 + 0));
                                                            uint _4385;
                                                            if (_4049)
                                                            {
                                                                _4385 = 4294967295u;
                                                            }
                                                            else
                                                            {
                                                                uint _4266 = _4001 | 60u;
                                                                uint _4267 = 7u & _2961;
                                                                uint _4271 = min(((_4266 >> 16u) | _4011), 2097151u);
                                                                uint _4274 = min((_4271 << 3u), 2147483584u) >> 2u;
                                                                float2 _4281 = float2(0.0f, 0.0f);
                                                                uint _4284 = asuint(_4281.x);
                                                                uint _4294 = min((_193 + _4284), NULL_SLOT);
                                                                uint _4301 = (0u);
                                                                uint64_t _4308 = uint64_t(_2961 >> 3u) << 6ull;
                                                                uint _4319 = (_1412 && (_3970 && (_3971 && (_3973 && (_4007 && (_4008 && (_4184 ? false : (2u > _4267)))))))) ? ((_4267 << 2u) + 52u) : 52u;
                                                                uint _4320 = _4319 + uint(_4308);
                                                                uint64_t _4332 = uint64_t(asuint(asfloat(_4301))) << 8ull;
                                                                uint _4336 = _4320 + uint(_4332);
                                                                uint _4352 = min(((_4336 >> 16u) | (((((uint(_4308 >> 32ull) + uint(_1412 && (_3970 && (_3971 && (_3973 && (_4007 && (_4008 && (_4184 ? false : (_4320 < _4319))))))))) + uint(_4332 >> 32ull)) + uint(_1412 && (_3970 && (_3971 && (_3973 && (_4007 && (_4008 && (_4184 ? false : (_4336 < _4320))))))))) & 255u) << 16u)), 2097151u);
                                                                uint _4355 = min((_4352 << 3u), 2147483584u) >> 2u;
                                                                float2 _4362 = float2(0.0f, 0.0f);
                                                                uint _4365 = asuint(_4362.x);
                                                                uint _4375 = min((_193 + _4365), NULL_SLOT);
                                                                _4385 = asuint(asfloat((rqc_prim)));
                                                            }
                                                            precise float _4386 = 1.0f - _3991;
                                                            precise float _4388 = _4386 - _3994;
                                                            uint _4390 = min(((asuint(asfloat(heap_ByteAddressBuffer(_4203).Load<uint>((min(((_4212 < _4199) ? _4211 : _4212), 2147483584u) >> 2u) * 4 + 0))) << 5u) >> 5u), TITLE_LIMIT);
                                                            uint _4392 = min(_4390, NULL_SLOT);
                                                            uint _4396 = min((min(_4390, 2097151u) << 2u), 2147483584u);
                                                            uint _4403 = min(asuint(asfloat(view_shifts.Load<uint>((_4396 >> 2u) * 4 + 0))), 2147483584u) >> 2u;
                                                            float2 _4410 = asfloat(uint2(heap_ByteAddressBuffer(NonUniformResourceIndex(_4392)).Load<uint>(_4403 * 4 + 0), heap_ByteAddressBuffer(NonUniformResourceIndex(_4392)).Load<uint>((_4403 + 1u) * 4 + 0)));
                                                            uint _4418 = ((asuint(_4410.x) << 4u) & 2097136u) | 12u;
                                                            uint _4420 = (_4385 << 2u) + _4418;
                                                            uint _4425 = asuint(asfloat(view_shifts.Load<uint>((_4396 >> 2u) * 4 + 0)));
                                                            uint _4426 = _4420 + _4425;
                                                            uint _4434 = asuint(asfloat(heap_ByteAddressBuffer(NonUniformResourceIndex(_4392)).Load<uint>((min(((_4426 < _4425) ? _4420 : _4426), 2147483584u) >> 2u) * 4 + 0)));
                                                            uint _4443 = asuint(asfloat(view_shifts.Load<uint>((_4396 >> 2u) * 4 + 0)));
                                                            uint _4444 = 12u + (32752u & (_4434 >> 17u));
                                                            uint _4445 = _4444 + _4443;
                                                            uint _4449 = min(((_4445 < _4443) ? _4444 : _4445), 2147483584u) >> 2u;
                                                            float2 _4456 = asfloat(uint2(heap_ByteAddressBuffer(NonUniformResourceIndex(_4392)).Load<uint>(_4449 * 4 + 0), heap_ByteAddressBuffer(NonUniformResourceIndex(_4392)).Load<uint>((_4449 + 1u) * 4 + 0)));
                                                            uint _4470 = (_4418 + (asuint(_4410.y) << 2u)) + ((((asuint(_4456.x) << 2u) & 65536u) | (65535u & asuint(_4456.y))) << 1u);
                                                            uint _4472 = _4470 + (254u & (_4434 << 1u));
                                                            uint _4473 = 2147483644u & _4472;
                                                            uint _4479 = asuint(asfloat(view_shifts.Load<uint>((_4396 >> 2u) * 4 + 0)));
                                                            uint _4480 = _4473 + _4479;
                                                            uint _4488 = asuint(asfloat(heap_ByteAddressBuffer(NonUniformResourceIndex(_4392)).Load<uint>((min(((_4480 < _4479) ? _4473 : _4480), 2147483584u) >> 2u) * 4 + 0)));
                                                            uint _4495 = _4470 + (254u & (_4434 >> 6u));
                                                            uint _4502 = (_1412 && (_3970 && (_3971 && (_3973 && (_4184 ? false : (1u == (1u & (_4472 >> 1u)))))))) ? (_4488 >> 16u) : (65535u & _4488);
                                                            uint _4503 = 2147483644u & _4495;
                                                            uint _4508 = asuint(asfloat(view_shifts.Load<uint>((_4396 >> 2u) * 4 + 0)));
                                                            uint _4509 = _4503 + _4508;
                                                            uint _4517 = asuint(asfloat(heap_ByteAddressBuffer(NonUniformResourceIndex(_4392)).Load<uint>((min(((_4509 < _4508) ? _4503 : _4509), 2147483584u) >> 2u) * 4 + 0)));
                                                            uint _4524 = _4470 + (254u & (_4434 >> 13u));
                                                            uint _4526 = 2147483644u & _4524;
                                                            uint _4537 = asuint(asfloat(view_shifts.Load<uint>((_4396 >> 2u) * 4 + 0)));
                                                            uint _4538 = _4526 + _4537;
                                                            uint _4546 = asuint(asfloat(heap_ByteAddressBuffer(NonUniformResourceIndex(_4392)).Load<uint>((min(((_4538 < _4537) ? _4526 : _4538), 2147483584u) >> 2u) * 4 + 0)));
                                                            uint _4550 = _4546 >> 16u;
                                                            uint _4552 = (asuint(asfloat(heap_ByteAddressBuffer(_4203).Load<uint>((min(((_4222 < _4199) ? _4221 : _4222), 2147483584u) >> 2u) * 4 + 0))) << 5u);
                                                            uint _4556 = min((_4552 >> 5u), TITLE_LIMIT);
                                                            uint _4557 = min(_4556, NULL_SLOT);
                                                            uint _4561 = min((min(_4556, 2097151u) << 2u), 2147483584u);
                                                            uint _4566 = asuint(asfloat(view_shifts.Load<uint>((_4561 >> 2u) * 4 + 0)));
                                                            uint _4573 = (_1412 && (_3970 && (_3971 && (_3973 && (_4184 ? false : (1u == (1u & (_4524 >> 1u)))))))) ? _4550 : (65535u & _4546);
                                                            bool _4579 = _1412 && (_3970 && (_3971 && (_3973 && (_4184 ? false : (1u == (1u & (asuint(asfloat(heap_ByteAddressBuffer(_4203).Load<uint>((min(((_4200 < _4199) ? _4186 : _4200), 2147483584u) >> 2u) * 4 + 0))) >> 6u)))))));
                                                            uint _4580 = _4579 ? _4573 : _4502;
                                                            uint _4582 = 12u + _4566;
                                                            uint _4590 = asuint(asfloat(heap_ByteAddressBuffer(_4557).Load<uint>((min(((_4582 < _4566) ? 12u : _4582), 2147483584u) >> 2u) * 4 + 0)));
                                                            bool _4594 = 2u == (15u & _4590);
                                                            uint _4596 = 33554428u & (_4590 >> 7u);
                                                            uint _4601 = ((60u & (_4590 >> 3u)) << 8u) >> 8u;
                                                            uint _4603 = (((_4580 << 8u) >> 8u) * _4601) + _4596;
                                                            uint _4625;
                                                            uint _4626;
                                                            if (_4594)
                                                            {
                                                                uint _4608 = asuint(asfloat(view_shifts.Load<uint>((_4561 >> 2u) * 4 + 0)));
                                                                uint _4609 = _4603 + _4608;
                                                                uint _4613 = min(((_4609 < _4608) ? _4603 : _4609), 2147483584u) >> 2u;
                                                                float2 _4620 = asfloat(uint2(heap_ByteAddressBuffer(_4557).Load<uint>(_4613 * 4 + 0), heap_ByteAddressBuffer(_4557).Load<uint>((_4613 + 1u) * 4 + 0)));
                                                                _4625 = asuint(_4620.x);
                                                                _4626 = asuint(_4620.y);
                                                            }
                                                            else
                                                            {
                                                                _4625 = _4603;
                                                                _4626 = _4590;
                                                            }
                                                            uint _4669;
                                                            uint _4670;
                                                            uint _4671;
                                                            if (_4594)
                                                            {
                                                                _4669 = _4625;
                                                                _4670 = _4626;
                                                                _4671 = _4502;
                                                            }
                                                            else
                                                            {
                                                                uint _4631 = asuint(asfloat(view_shifts.Load<uint>((_4561 >> 2u) * 4 + 0)));
                                                                uint _4632 = _4625 + _4631;
                                                                uint _4640 = asuint(asfloat(heap_ByteAddressBuffer(_4557).Load<uint>((min(((_4632 < _4631) ? _4625 : _4632), 2147483584u) >> 2u) * 4 + 0)));
                                                                precise float _4645 = float(int(uint(int((_4640 & 65535u) << 16u) >> int(16u)))) / 32767.0f;
                                                                precise float _4653 = float(int(uint(int(((_4640 >> 16u) & 65535u) << 16u) >> int(16u)))) / 32767.0f;
                                                                uint _4655 = 124u + _4631;
                                                                float _4663 = asfloat(heap_ByteAddressBuffer(_4557).Load<uint>((min(((_4655 < _4631) ? 124u : _4655), 2147483584u) >> 2u) * 4 + 0));
                                                                precise float _4665 = _4663 * max(_4645, -1.0f);
                                                                precise float _4667 = _4663 * max(_4653, -1.0f);
                                                                _4669 = asuint(_4665);
                                                                _4670 = asuint(_4667);
                                                                _4671 = asuint(_4663);
                                                            }
                                                            uint _4675 = (_4601 * ((((_1412 && (_3970 && (_3971 && (_3973 && (_4184 ? false : (1u == (1u & (_4495 >> 1u)))))))) ? (_4517 >> 16u) : (65535u & _4517)) << 8u) >> 8u)) + _4596;
                                                            uint _4697;
                                                            uint _4698;
                                                            if (_4594)
                                                            {
                                                                uint _4680 = asuint(asfloat(view_shifts.Load<uint>((_4561 >> 2u) * 4 + 0)));
                                                                uint _4681 = _4675 + _4680;
                                                                uint _4685 = min(((_4681 < _4680) ? _4675 : _4681), 2147483584u) >> 2u;
                                                                float2 _4692 = asfloat(uint2(heap_ByteAddressBuffer(_4557).Load<uint>(_4685 * 4 + 0), heap_ByteAddressBuffer(_4557).Load<uint>((_4685 + 1u) * 4 + 0)));
                                                                _4697 = asuint(_4692.x);
                                                                _4698 = asuint(_4692.y);
                                                            }
                                                            else
                                                            {
                                                                _4697 = _4675;
                                                                _4698 = _4671;
                                                            }
                                                            uint _4739;
                                                            uint _4740;
                                                            uint _4741;
                                                            if (_4594)
                                                            {
                                                                _4739 = _4697;
                                                                _4740 = _4698;
                                                                _4741 = _4550;
                                                            }
                                                            else
                                                            {
                                                                uint _4703 = asuint(asfloat(view_shifts.Load<uint>((_4561 >> 2u) * 4 + 0)));
                                                                uint _4704 = _4697 + _4703;
                                                                uint _4712 = asuint(asfloat(heap_ByteAddressBuffer(_4557).Load<uint>((min(((_4704 < _4703) ? _4697 : _4704), 2147483584u) >> 2u) * 4 + 0)));
                                                                precise float _4717 = float(int(uint(int((_4712 & 65535u) << 16u) >> int(16u)))) / 32767.0f;
                                                                precise float _4724 = float(int(uint(int(((_4712 >> 16u) & 65535u) << 16u) >> int(16u)))) / 32767.0f;
                                                                uint _4726 = 124u + _4703;
                                                                float _4733 = asfloat(heap_ByteAddressBuffer(_4557).Load<uint>((min(((_4726 < _4703) ? 124u : _4726), 2147483584u) >> 2u) * 4 + 0));
                                                                precise float _4735 = _4733 * max(_4717, -1.0f);
                                                                precise float _4737 = _4733 * max(_4724, -1.0f);
                                                                _4739 = asuint(_4735);
                                                                _4740 = asuint(_4737);
                                                                _4741 = asuint(_4733);
                                                            }
                                                            uint _4745 = (_4601 * (((_4579 ? _4502 : _4573) << 8u) >> 8u)) + _4596;
                                                            uint _4767;
                                                            uint _4768;
                                                            if (_4594)
                                                            {
                                                                uint _4750 = asuint(asfloat(view_shifts.Load<uint>((_4561 >> 2u) * 4 + 0)));
                                                                uint _4751 = _4745 + _4750;
                                                                uint _4755 = min(((_4751 < _4750) ? _4745 : _4751), 2147483584u) >> 2u;
                                                                float2 _4762 = asfloat(uint2(heap_ByteAddressBuffer(_4557).Load<uint>(_4755 * 4 + 0), heap_ByteAddressBuffer(_4557).Load<uint>((_4755 + 1u) * 4 + 0)));
                                                                _4767 = asuint(_4762.x);
                                                                _4768 = asuint(_4762.y);
                                                            }
                                                            else
                                                            {
                                                                _4767 = _4741;
                                                                _4768 = _4580;
                                                            }
                                                            uint _4808;
                                                            uint _4809;
                                                            if (_4594)
                                                            {
                                                                _4808 = _4767;
                                                                _4809 = _4768;
                                                            }
                                                            else
                                                            {
                                                                uint _4773 = asuint(asfloat(view_shifts.Load<uint>((_4561 >> 2u) * 4 + 0)));
                                                                uint _4774 = 124u + _4773;
                                                                float _4781 = asfloat(heap_ByteAddressBuffer(_4557).Load<uint>((min(((_4774 < _4773) ? 124u : _4774), 2147483584u) >> 2u) * 4 + 0));
                                                                uint _4782 = _4745 + _4773;
                                                                uint _4790 = asuint(asfloat(heap_ByteAddressBuffer(_4557).Load<uint>((min(((_4782 < _4773) ? _4745 : _4782), 2147483584u) >> 2u) * 4 + 0)));
                                                                precise float _4795 = float(int(uint(int((_4790 & 65535u) << 16u) >> int(16u)))) / 32767.0f;
                                                                precise float _4802 = float(int(uint(int(((_4790 >> 16u) & 65535u) << 16u) >> int(16u)))) / 32767.0f;
                                                                precise float _4804 = _4781 * max(_4795, -1.0f);
                                                                precise float _4806 = _4781 * max(_4802, -1.0f);
                                                                _4808 = asuint(_4804);
                                                                _4809 = asuint(_4806);
                                                            }
                                                            uint _4810 = _4150 + 52u;
                                                            uint _4815 = asuint(asfloat(table_lists.Load<uint>((_1182 >> 2u) * 4 + 0)));
                                                            uint _4823 = asuint(asfloat(view_shifts.Load<uint>((min((min(_4815, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                                                            uint _4824 = _4810 + _4823;
                                                            uint _4827 = min(_4815, NULL_SLOT);
                                                            precise float _4835 = _1413 * _1413;
                                                            precise float _4837 = _3991 * asfloat(_4739);
                                                            precise float _4839 = _3991 * asfloat(_4740);
                                                            precise float _4840 = _1415 * _1415;
                                                            precise float _4841 = _4840 + _4835;
                                                            precise float _4843 = _4388 * asfloat(_4669);
                                                            precise float _4844 = _4843 + _4837;
                                                            precise float _4846 = _4388 * asfloat(_4670);
                                                            precise float _4847 = _4846 + _4839;
                                                            precise float _4849 = 0.0f + asfloat(_1154);
                                                            precise float _4850 = _1414 * _1414;
                                                            precise float _4851 = _4850 + _4841;
                                                            precise float _4853 = _3994 * asfloat(_4808);
                                                            precise float _4854 = _4853 + _4844;
                                                            precise float _4856 = _3994 * asfloat(_4809);
                                                            precise float _4857 = _4856 + _4847;
                                                            precise float _4859 = sqrt(_4851) * 0.0f;
                                                            precise float _4860 = _4859 + 0.0f;
                                                            precise float _4861 = _4250.x * _4854;
                                                            precise float _4862 = _4861 + _4253;
                                                            precise float _4864 = _4250.y * _4857;
                                                            precise float _4865 = _4864 + _4250.w;
                                                            precise float _4866 = _4849 * _3967;
                                                            precise float _4867 = _4866 + _4860;
                                                            uint _4868 = asuint(asfloat(heap_ByteAddressBuffer(_4827).Load<uint>((min(((_4824 < _4823) ? _4810 : _4824), 2147483584u) >> 2u) * 4 + 0))) << 5u;
                                                            uint _4872;
                                                            // The lane's own texture (on the console a waterfall loop over the wave's textures).
                                                            {
                                                                uint _4873 = _4868;
                                                                uint _4880_dummy_parameter;
                                                                uint2 _4880 = spvTextureSize(heap_Texture2D_float4(NonUniformResourceIndex(min(min((_4873 >> 5u), TITLE_LIMIT), NULL_SLOT))), 0u, _4880_dummy_parameter);
                                                                uint _4883 = _4880.x - 1u;
                                                                _4872 = ((_4883 << 30u) >> 30u) | ((((_4883 >> 2u) & 16383u) | ((_4880.y - 1u) << 14u)) << 2u);
                                                            }
                                                            uint _4917;
                                                            // The lane's own texture (on the console a waterfall loop over the wave's textures).
                                                            {
                                                                uint _4900 = _4868;
                                                                uint _4907_dummy_parameter;
                                                                uint2 _4907 = spvTextureSize(heap_Texture2D_float4(NonUniformResourceIndex(min(min((_4900 >> 5u), TITLE_LIMIT), NULL_SLOT))), 0u, _4907_dummy_parameter);
                                                                _4917 = (((((_4907.x - 1u) >> 2u) & 16383u) | ((_4907.y - 1u) << 14u)) >> 14u) & 65535u;
                                                            }
                                                            uint _4936;
                                                            // The lane's own texture (on the console a waterfall loop over the wave's textures).
                                                            {
                                                                uint _4923 = _4868;
                                                                uint _4930;
                                                                spvTextureSize(heap_Texture2D_float4(NonUniformResourceIndex(min(min((_4923 >> 5u), TITLE_LIMIT), NULL_SLOT))), 0u, _4930);
                                                                _4936 = ((2415923116u | ((_4930 - 1u) << 16u)) >> 12u) & 15u;
                                                            }
                                                            uint _4939 = _4936 & 31u;
                                                            float _4942 = float(int((_4917 + 1u) >> _4939));
                                                            float _4944 = float(int((((_4872 << 16u) >> 16u) + 1u) >> _4939));
                                                            uint _4947 = asuint(_4944) | asuint(_4942);
                                                            precise float _4952 = _4867 + _4867;
                                                            precise float _4955 = (-1.0f) + log2(((_4947 & 2147483647u) == 0u) ? asfloat(_4947) : min(_4944, _4942));
                                                            precise float _4956 = (-5.0f) + _4955;
                                                            precise float _4959 = 7.0f + log2(_4952);
                                                            float _4965 = ((asuint(_4956) & 2147483647u) == 0u) ? 0.0f : max(0.0f, _4956);
                                                            float _4970 = ((asuint(_4959) & 2147483647u) == 0u) ? 0.0f : max(0.0f, _4959);
                                                            uint _4973 = asuint(_4970) | asuint(_4965);
                                                            float4 _4986 = heap_Texture2D_float4(NonUniformResourceIndex(min(min((_4868 >> 5u), TITLE_LIMIT), NULL_SLOT))).SampleLevel(_68, float2(_4862, _4865), ((_4973 & 2147483647u) == 0u) ? asfloat(_4973) : min(_4970, _4965));
                                                            float _4988 = _4986.w;
                                                            _20724 = _2986;
                                                            _20725 = asuint(_4862);
                                                            _20726 = (_1412 && (_3970 && (_3971 && (_3973 && (_4184 ? false : (_4988 >= _4265)))))) ? 4294967295u : 0u;
                                                            _20727 = _2984;
                                                            _20728 = _2982 + uint(_1412 && (_3970 && (_3971 && (_3973 && (_4184 ? false : (!(_4988 >= _4265)))))));
                                                            _20729 = asuint(_4988);
                                                        }
                                                        _5009 = _20724;
                                                        _5010 = _20725;
                                                        _5011 = _20726;
                                                        _5012 = _20727;
                                                        _5013 = _20728;
                                                        _5014 = _20729;
                                                    }
                                                    else
                                                    {
                                                        _5009 = _4175;
                                                        _5010 = _4149;
                                                        _5011 = _4181;
                                                        _5012 = _4147;
                                                        _5013 = _4148;
                                                        _5014 = _3863;
                                                    }
                                                    uint _20716;
                                                    uint _20717;
                                                    uint _20718;
                                                    uint _20719;
                                                    uint _20720;
                                                    if (_4183)
                                                    {
                                                        _20716 = _5009;
                                                        _20717 = _5011;
                                                        _20718 = _5012;
                                                        _20719 = _5013;
                                                        _20720 = _5014;
                                                    }
                                                    else
                                                    {
                                                        uint _5015 = 131072u & _5009;
                                                        uint _5018 = (_5015 << 14u) | _2986;
                                                        uint _5147;
                                                        uint _5148;
                                                        uint _5149;
                                                        if (_3967 < asfloat(_2984))
                                                        {
                                                            uint _20721;
                                                            uint _20722;
                                                            uint _20723;
                                                            if (0u == _5015)
                                                            {
                                                                uint _5135;
                                                                uint _5136;
                                                                if (_4049)
                                                                {
                                                                    _5135 = 4294967295u;
                                                                    _5136 = _5014;
                                                                }
                                                                else
                                                                {
                                                                    uint _5022 = _4001 | 60u;
                                                                    uint _5023 = 7u & _2961;
                                                                    uint _5027 = min(((_5022 >> 16u) | _4011), 2097151u);
                                                                    uint _5030 = min((_5027 << 3u), 2147483584u) >> 2u;
                                                                    float2 _5037 = float2(0.0f, 0.0f);
                                                                    uint _5040 = asuint(_5037.x);
                                                                    uint _5050 = min((_193 + _5040), NULL_SLOT);
                                                                    uint _5057 = (0u);
                                                                    uint64_t _5064 = uint64_t(_2961 >> 3u) << 6ull;
                                                                    uint _5073 = (_3970 && (_3971 && (_3973 && (_4007 && (_4008 && (2u > _5023)))))) ? ((_5023 << 2u) + 52u) : 52u;
                                                                    uint _5074 = _5073 + uint(_5064);
                                                                    uint _5082 = uint(_5064 >> 32ull) + uint(_3970 && (_3971 && (_3973 && (_4007 && (_4008 && (_5074 < _5073))))));
                                                                    uint64_t _5084 = uint64_t(asuint(asfloat(_5057))) << 8ull;
                                                                    uint _5088 = _5074 + uint(_5084);
                                                                    uint _5102 = min(((_5088 >> 16u) | ((((_5082 + uint(_5084 >> 32ull)) + uint(_3970 && (_3971 && (_3973 && (_4007 && (_4008 && (_5088 < _5074))))))) & 255u) << 16u)), 2097151u);
                                                                    uint _5105 = min((_5102 << 3u), 2147483584u) >> 2u;
                                                                    float2 _5112 = float2(0.0f, 0.0f);
                                                                    uint _5115 = asuint(_5112.x);
                                                                    uint _5125 = min((_193 + _5115), NULL_SLOT);
                                                                    _5135 = asuint(asfloat((rqc_prim)));
                                                                    _5136 = _5082;
                                                                }
                                                                _20721 = (((_5018 & 2147483648u) | _5010) | (2147450880u & (_5135 << 15u))) | 16384u;
                                                                _20722 = _3968;
                                                                _20723 = _5136;
                                                            }
                                                            else
                                                            {
                                                                _20721 = _5018;
                                                                _20722 = _3968;
                                                                _20723 = _5014;
                                                            }
                                                            _5147 = _20721;
                                                            _5148 = _20722;
                                                            _5149 = _20723;
                                                        }
                                                        else
                                                        {
                                                            _5147 = _5018;
                                                            _5148 = _2984;
                                                            _5149 = _5014;
                                                        }
                                                        _20716 = _5147;
                                                        _20717 = 0u;
                                                        _20718 = _5148;
                                                        _20719 = _2982;
                                                        _20720 = _5149;
                                                    }
                                                    _5155 = _20716;
                                                    _5156 = _20717;
                                                    _5157 = _20718;
                                                    _5158 = _20719;
                                                    _5159 = _20720;
                                                }
                                                else
                                                {
                                                    _5155 = _4175;
                                                    _5156 = _4178;
                                                    _5157 = _4147;
                                                    _5158 = _4148;
                                                    _5159 = _3863;
                                                }
                                                uint _20709;
                                                uint _20710;
                                                uint _20711;
                                                uint _20712;
                                                uint _20713;
                                                uint _20714;
                                                uint _20715;
                                                if (_4180)
                                                {
                                                    _20709 = _2966;
                                                    _20710 = _2972;
                                                    _20711 = _5158;
                                                    _20712 = _5157;
                                                    _20713 = _5155;
                                                    _20714 = _5156;
                                                    _20715 = _5159;
                                                }
                                                else
                                                {
                                                    uint _5201;
                                                    uint _5202;
                                                    if (_3967 < asfloat(_2972))
                                                    {
                                                        uint _5162 = _4001 | 48u;
                                                        uint _5165 = min(((_5162 >> 16u) | _4011), 2097151u);
                                                        uint _5168 = min((_5165 << 3u), 2147483584u) >> 2u;
                                                        float2 _5175 = float2(0.0f, 0.0f);
                                                        uint _5178 = asuint(_5175.x);
                                                        uint _5188 = min((_193 + _5178), NULL_SLOT);
                                                        _5201 = 1u + (1023u & asuint(asfloat((rqc_id))));
                                                        _5202 = _3968;
                                                    }
                                                    else
                                                    {
                                                        _5201 = _2966;
                                                        _5202 = _2972;
                                                    }
                                                    _20709 = _5201;
                                                    _20710 = _5202;
                                                    _20711 = _2982;
                                                    _20712 = _2984;
                                                    _20713 = _2986;
                                                    _20714 = 0u;
                                                    _20715 = _5159;
                                                }
                                                _5209 = _20709;
                                                _5210 = _20710;
                                                _5211 = _20711;
                                                _5212 = _20712;
                                                _5213 = _20713;
                                                _5214 = _20714;
                                                _5215 = _20715;
                                            }
                                            else
                                            {
                                                _5209 = _2966;
                                                _5210 = _2972;
                                                _5211 = _2982;
                                                _5212 = _2984;
                                                _5213 = _2986;
                                                _5214 = _4176;
                                                _5215 = _3863;
                                            }
                                            uint _5257;
                                            uint _5258;
                                            uint _5259;
                                            if (_4177)
                                            {
                                                _5257 = _2958;
                                                _5258 = _2970;
                                                _5259 = _5214;
                                            }
                                            else
                                            {
                                                uint _20706;
                                                uint _20707;
                                                if (_3967 < asfloat(_2970))
                                                {
                                                    uint _5218 = _4001 | 48u;
                                                    uint _5221 = min(((_5218 >> 16u) | _4011), 2097151u);
                                                    uint _5224 = min((_5221 << 3u), 2147483584u) >> 2u;
                                                    float2 _5231 = float2(0.0f, 0.0f);
                                                    uint _5234 = asuint(_5231.x);
                                                    uint _5244 = min((_193 + _5234), NULL_SLOT);
                                                    _20706 = 1023u & asuint(asfloat((rqc_id)));
                                                    _20707 = _3968;
                                                }
                                                else
                                                {
                                                    _20706 = _2958;
                                                    _20707 = _2970;
                                                }
                                                _5257 = _20706;
                                                _5258 = _20707;
                                                _5259 = 0u;
                                            }
                                            bool _5263 = _3970 && (_3971 && (_3973 && (4294967295u == _5259)));
                                            _5270 = _5257;
                                            _5271 = _5209;
                                            _5272 = _5258;
                                            _5273 = _5210;
                                            _5274 = _5211;
                                            _5275 = _5212;
                                            _5276 = _5213;
                                            _2958 = _5270;
                                            _2966 = _5271;
                                            _2970 = _5272;
                                            _2972 = _5273;
                                            _2982 = _5274;
                                            _2984 = _5275;
                                            _2986 = _5276;
                                            if (_5263)
                                            {
                                                rq.CommitNonOpaqueTriangleHit();
                                            }
                                        }
                                        if (rq.CommittedStatus() == COMMITTED_TRIANGLE_HIT)
                                        {
                                            rq2_hit = true;
                                            rq2_t = rq.CommittedRayT();
                                            rq2_bary = rq.CommittedTriangleBarycentrics();
                                            rq2_front = rq.CommittedTriangleFrontFace();
                                            rq2_id = rq.CommittedInstanceID();
                                            rq2_contrib = rq.CommittedInstanceContributionToHitGroupIndex();
                                            rq2_index = rq.CommittedInstanceIndex();
                                            rq2_geom = rq.CommittedGeometryIndex();
                                            rq2_prim = rq.CommittedPrimitiveIndex();
                                            rq2_tri = rt_triangle(rt_instances0.Load(4u * rq.CommittedInstanceIndex()), rq.CommittedGeometryIndex(), rq.CommittedPrimitiveIndex());
                                            rq2_o2w = rq.CommittedObjectToWorld3x4();
                                        }
                                    }
                                    // At X: the committed hit (t, kind, barycentrics, the pointers as status 1) or the values at E; the
                                    // records as the body left them; the iteration count (the loop's); the translator's cap flag false.
                                    _5528 = rq2_n;
                                    _5529 = _2958;
                                    _5530 = rq2_hit ? asuint(rq2_t) : 1176256512u;
                                    _5531 = rq2_hit ? (rq2_front ? 254u : 255u) : 0u;
                                    _5532 = _2966;
                                    _5533 = _2970;
                                    _5534 = _2972;
                                    _5535 = rq2_hit ? asuint(rq2_bary.x) : 0u;
                                    _5536 = rq2_hit ? 1u : 0u;
                                    _5537 = rq2_hit ? asuint(rq2_bary.y) : 0u;
                                    _5538 = rq2_hit ? 1u : 0u;
                                    _5539 = _2984;
                                    _5540 = _2986;
                                    _20749 = false;
                                    _19870 = true;
                                }
                                uint _20185;
                                uint _20197;
                                uint _20209;
                                uint _20221;
                                uint _20233;
                                uint _20245;
                                uint _20257;
                                uint _20269;
                                uint _20281;
                                uint _20293;
                                uint _20305;
                                uint _20317;
                                uint _20329;
                                uint _20341;
                                uint _20353;
                                uint _20365;
                                uint _20377;
                                bool _20774;
                                if (_19870)
                                {
                                    float _5542 = asfloat(_5530);
                                    uint _5545 = (asfloat(_5533) <= _5542) ? _5529 : 31u;
                                    uint _5550 = uint(10000.0f <= _5542);
                                    uint _5553 = (asfloat(_5539) < _5542) ? _5540 : 0u;
                                    bool _5554 = 0u != _5536;
                                    uint _5555 = _5554 ? ((4u > (4u & _5536)) ? 1u : 2u) : 0u;
                                    bool _5556 = _1177 <= _5528;
                                    bool _5557 = 0u != _5555;
                                    bool _5558 = !_5557;
                                    uint _20184;
                                    uint _20196;
                                    uint _20208;
                                    uint _20220;
                                    uint _20232;
                                    uint _20244;
                                    uint _20256;
                                    uint _20268;
                                    uint _20280;
                                    uint _20292;
                                    uint _20304;
                                    uint _20316;
                                    uint _20328;
                                    uint _20340;
                                    uint _20352;
                                    uint _20364;
                                    uint _20376;
                                    if (_5556 ? false : _5558)
                                    {
                                        _20184 = _5553;
                                        _20196 = _5545;
                                        _20208 = 4294967295u;
                                        _20220 = _5555;
                                        _20232 = 0u;
                                        _20244 = 4294967295u;
                                        _20256 = 0u;
                                        _20268 = 4294967295u;
                                        _20280 = 4294967295u;
                                        _20292 = 0u;
                                        _20304 = 0u;
                                        _20316 = 3212836864u;
                                        _20328 = 0u;
                                        _20340 = _5550;
                                        _20352 = 0u;
                                        _20364 = 0u;
                                        _20376 = 0u;
                                    }
                                    else
                                    {
                                        uint _5561 = _191 & 4294967040u;
                                        uint64_t _5564 = uint64_t(_5538 >> 3u) << 6ull;
                                        uint _5565 = uint(_5564);
                                        uint _5568 = _5565 + _5561;
                                        bool _5569 = _5568 < _5565;
                                        uint _5572 = (_1355 & 255u) + uint(_5564 >> 32ull);
                                        bool _5575 = 0u != _5538;
                                        uint _5576 = 52u | _5568;
                                        uint _5579 = ((_5572 + uint(_5556 ? _5569 : (_5557 && _5569))) & 255u) << 16u;
                                        uint _5581 = min(((_5576 >> 16u) | _5579), 2097151u);
                                        uint _5584 = min((_5581 << 3u), 2147483584u) >> 2u;
                                        float2 _5591 = float2(0.0f, 0.0f);
                                        uint _5594 = asuint(_5591.x);
                                        uint _5604 = min((_193 + _5594), NULL_SLOT);
                                        uint _5611 = (rq2_contrib);
                                        bool _5616 = _5554 ? (!_5575) : true;
                                        bool _5617 = _5557 ? _5616 : true;
                                        bool _5618 = _5556 ? _5616 : _5617;
                                        uint _5714;
                                        if (_5618)
                                        {
                                            _5714 = 0u;
                                        }
                                        else
                                        {
                                            uint _5619 = 60u | _5568;
                                            uint _5623 = min(((_5619 >> 16u) | _5579), 2097151u);
                                            uint _5626 = min((_5623 << 3u), 2147483584u) >> 2u;
                                            float2 _5633 = float2(0.0f, 0.0f);
                                            uint _5636 = asuint(_5633.x);
                                            uint _5646 = min((_193 + _5636), NULL_SLOT);
                                            uint _5653 = (0u);
                                            uint64_t _5657 = uint64_t(_5536 >> 3u) << 6ull;
                                            uint64_t _5662 = uint64_t(asuint(asfloat(_5653))) << 8ull;
                                            uint _5663 = uint(_5662);
                                            uint _5666 = _5663 + uint(_5657);
                                            bool _5669 = _5554 && (_5575 && (_5666 < _5663));
                                            uint _5675 = 48u | _5666;
                                            uint _5680 = min(((_5675 >> 16u) | ((((uint(_5662 >> 32ull) + uint(_5657 >> 32ull)) + uint(_5556 ? _5669 : (_5557 && _5669))) & 255u) << 16u)), 2097151u);
                                            uint _5683 = min((_5680 << 3u), 2147483584u) >> 2u;
                                            float2 _5690 = float2(0.0f, 0.0f);
                                            uint _5693 = asuint(_5690.x);
                                            uint _5703 = min((_193 + _5693), NULL_SLOT);
                                            _5714 = asuint(asfloat(((rq2_geom << 8u)))) >> 8u;
                                        }
                                        uint _5812;
                                        uint _5813;
                                        uint _5814;
                                        if (_5556 || _5617)
                                        {
                                            _5812 = _5556 ? 1023u : 0u;
                                            _5813 = _5714;
                                            _5814 = 4294967295u;
                                        }
                                        else
                                        {
                                            uint _5718 = 60u | _5568;
                                            uint _5719 = _5536 >> 3u;
                                            uint _5722 = min(((_5718 >> 16u) | _5579), 2097151u);
                                            uint _5725 = min((_5722 << 3u), 2147483584u) >> 2u;
                                            float2 _5732 = float2(0.0f, 0.0f);
                                            uint _5735 = asuint(_5732.x);
                                            uint _5745 = min((_193 + _5735), NULL_SLOT);
                                            uint _5752 = (0u);
                                            uint64_t _5756 = uint64_t(_5719) << 6ull;
                                            uint64_t _5761 = uint64_t(asuint(asfloat(_5752))) << 8ull;
                                            uint _5762 = uint(_5761);
                                            uint _5765 = _5762 + uint(_5756);
                                            uint _5773 = 48u | _5765;
                                            uint _5778 = min(((_5773 >> 16u) | ((((uint(_5761 >> 32ull) + uint(_5756 >> 32ull)) + uint(_5557 && (_5554 && (_5575 && (_5765 < _5762))))) & 255u) << 16u)), 2097151u);
                                            uint _5781 = min((_5778 << 3u), 2147483584u) >> 2u;
                                            float2 _5788 = float2(0.0f, 0.0f);
                                            uint _5791 = asuint(_5788.x);
                                            uint _5801 = min((_193 + _5791), NULL_SLOT);
                                            _5812 = asuint(asfloat(((rq2_geom << 8u)))) >> 8u;
                                            _5813 = _5773;
                                            _5814 = _5719;
                                        }
                                        uint _6398;
                                        uint _6399;
                                        uint _6400;
                                        uint _6401;
                                        if (_5618)
                                        {
                                            _6398 = _5813;
                                            _6399 = 0u;
                                            _6400 = _5814;
                                            _6401 = 0u;
                                        }
                                        else
                                        {
                                            uint _5815 = 7u & _5536;
                                            // The position reads: the committed hit's triangle in its bottom level's copy
                                            // (rq2_tri), when its instance has one.
                                            bool _5816 = rq2_tri != RT_NONE;
                                            rt_count(3u, true);
                                            rt_count(4u, _5816);
                                            bool _5817 = !_5816;
                                            uint _20567;
                                            uint _20570;
                                            uint _20573;
                                            uint _20576;
                                            if (_5556 ? _5817 : (_5557 ? _5817 : true))
                                            {
                                                _20567 = _5813;
                                                _20570 = 0u;
                                                _20573 = _5814;
                                                _20576 = 0u;
                                            }
                                            else
                                            {
                                                uint _5820 = 60u | _5568;
                                                uint _5824 = min(((_5820 >> 16u) | _5579), 2097151u);
                                                uint _5827 = min((_5824 << 3u), 2147483584u) >> 2u;
                                                float2 _5834 = float2(0.0f, 0.0f);
                                                uint _5837 = asuint(_5834.x);
                                                uint _5847 = min((_193 + _5837), NULL_SLOT);
                                                uint _5854 = (0u);
                                                uint64_t _5858 = uint64_t(_5536 >> 3u) << 6ull;
                                                uint64_t _5863 = uint64_t(asuint(asfloat(_5854))) << 8ull;
                                                uint _5864 = uint(_5863);
                                                uint _5866 = uint(_5863 >> 32ull);
                                                uint _5867 = _5864 + uint(_5858);
                                                uint _5869 = 60u | _5864;
                                                bool _5872 = _5554 && (_5575 && (_5816 && (_5867 < _5864)));
                                                uint _5877 = (_5866 + uint(_5858 >> 32ull)) + uint(_5556 ? _5872 : (_5557 && _5872));
                                                uint _5878 = 60u | _5867;
                                                uint _5883 = min(((_5869 >> 16u) | ((_5866 & 255u) << 16u)), 2097151u);
                                                uint _5886 = min((_5883 << 3u), 2147483584u) >> 2u;
                                                float2 _5893 = float2(0.0f, 0.0f);
                                                uint _5896 = asuint(_5893.x);
                                                uint _5906 = min((_193 + _5896), NULL_SLOT);
                                                uint _5913 = (8355711u);
                                                uint _5915 = asuint(asfloat(_5913));
                                                uint _5920 = min(((_5878 >> 16u) | ((_5877 & 255u) << 16u)), 2097151u);
                                                uint _5923 = min((_5920 << 3u), 2147483584u) >> 2u;
                                                float2 _5930 = float2(0.0f, 0.0f);
                                                uint _5933 = asuint(_5930.x);
                                                uint _5943 = min((_193 + _5933), NULL_SLOT);
                                                uint _5950 = (9u);
                                                uint _5954 = _5815 << 2u;
                                                uint _5958 = asuint(asfloat(_5950)) >> ((24u & (_5815 << 3u)) & 31u);
                                                uint _5960 = _5954 & 31u;
                                                uint _5983 = ((1792u & ((1058u >> _5960) << 8u)) | ((1127293456u >> _5960) & 7u)) | (112u & ((1127293456u >> ((28u & (16u + _5954)) & 31u)) << 4u));
                                                uint _5997 = 12u * ((((_5983 >> ((12u & _5958) & 31u)) & 7u) << 8u) >> 8u);
                                                uint _6000 = 12u * ((((_5983 >> ((12u & (_5958 << 2u)) & 31u)) & 7u) << 8u) >> 8u);
                                                uint _6003 = 12u * ((((_5983 >> ((12u & ((66072u >> ((30u & (_5958 << 1u)) & 31u)) << 2u)) & 31u)) & 7u) << 8u) >> 8u);
                                                uint _6004 = _6000 + _5867;
                                                bool _6008 = _5554 && (_5575 && (_5816 && (_6004 < _6000)));
                                                uint _6013 = _6003 + _5867;
                                                bool _6017 = _5554 && (_5575 && (_5816 && (_6013 < _6003)));
                                                uint _6022 = _5997 + _5867;
                                                uint _6028 = min(((_6004 >> 16u) | (((_5877 + uint(_5556 ? _6008 : (_5557 && _6008))) & 255u) << 16u)), 2097151u);
                                                uint _6031 = min((_6028 << 3u), 2147483584u) >> 2u;
                                                float2 _6038 = float2(0.0f, 0.0f);
                                                uint _6041 = asuint(_6038.x);
                                                uint _6051 = min((_193 + _6041), NULL_SLOT);
                                                uint _6056 = min((asuint(_6038.y) + (_6004 & 65535u)), 2147483584u) >> 2u;
                                                uint _6058 = rt_pool.Load(rq2_tri + 12u);
                                                uint _6061 = rt_pool.Load(rq2_tri + 12u + 4u);
                                                uint _6064 = rt_pool.Load(rq2_tri + 12u + 8u);
                                                float3 _6066 = asfloat(uint3(_6058, _6061, _6064));
                                                float _6067 = _6066.x;
                                                float _6069 = _6066.y;
                                                float _6071 = _6066.z;
                                                bool _6075 = _5554 && (_5575 && (_5816 && (_6022 < _5997)));
                                                uint _6085 = min(((_6013 >> 16u) | (((_5877 + uint(_5556 ? _6017 : (_5557 && _6017))) & 255u) << 16u)), 2097151u);
                                                uint _6088 = min((_6085 << 3u), 2147483584u) >> 2u;
                                                float2 _6095 = float2(0.0f, 0.0f);
                                                uint _6098 = asuint(_6095.x);
                                                uint _6108 = min((_193 + _6098), NULL_SLOT);
                                                uint _6113 = min((asuint(_6095.y) + (_6013 & 65535u)), 2147483584u) >> 2u;
                                                uint _6115 = rt_pool.Load(rq2_tri + 0u);
                                                uint _6118 = rt_pool.Load(rq2_tri + 0u + 4u);
                                                uint _6121 = rt_pool.Load(rq2_tri + 0u + 8u);
                                                float3 _6123 = asfloat(uint3(_6115, _6118, _6121));
                                                float _6124 = _6123.x;
                                                float _6126 = _6123.y;
                                                float _6128 = _6123.z;
                                                uint _6134 = min(((_6022 >> 16u) | (((_5877 + uint(_5556 ? _6075 : (_5557 && _6075))) & 255u) << 16u)), 2097151u);
                                                uint _6137 = min((_6134 << 3u), 2147483584u) >> 2u;
                                                float2 _6144 = float2(0.0f, 0.0f);
                                                uint _6147 = asuint(_6144.x);
                                                uint _6157 = min((_193 + _6147), NULL_SLOT);
                                                uint _6162 = min((asuint(_6144.y) + (_6022 & 65535u)), 2147483584u) >> 2u;
                                                float3 _6172 = asfloat(rt_pool.Load3(rq2_tri + 24u));
                                                rt_count(5u, !(dot(cross(_6066 - _6123, _6172 - _6123), cross(_6066 - _6123, _6172 - _6123)) > 0.0f));
                                                float _6173 = _6172.x;
                                                float _6175 = _6172.y;
                                                float _6177 = _6172.z;
                                                bool _6179 = !(16777215u < _5915);
                                                bool _6181 = _5556 ? _6179 : (_5557 ? _6179 : true);
                                                uint _6223;
                                                uint _6224;
                                                uint _6225;
                                                uint _6226;
                                                uint _6227;
                                                uint _6228;
                                                uint _6229;
                                                uint _6230;
                                                uint _6231;
                                                if (_6181)
                                                {
                                                    _6223 = asuint(_6124);
                                                    _6224 = asuint(_6126);
                                                    _6225 = asuint(_6128);
                                                    _6226 = asuint(_6067);
                                                    _6227 = asuint(_6069);
                                                    _6228 = asuint(_6071);
                                                    _6229 = asuint(_6173);
                                                    _6230 = asuint(_6175);
                                                    _6231 = asuint(_6177);
                                                }
                                                else
                                                {
                                                    bool _6182 = int(0u) > int(_5915);
                                                    bool _6184 = _5556 ? _6182 : (_5557 && _6182);
                                                    uint _6189 = _6184 ? (16711422u - (_6184 ? (16777215u & _5915) : 1065353216u)) : 1065353216u;
                                                    float _6202 = asfloat(_6184 ? (2139095040u & (_6184 ? (_6189 << 23u) : _5867)) : 1065353216u);
                                                    precise float _6203 = _6124 * _6202;
                                                    float _6205 = asfloat(_6184 ? (2139095040u & (_6184 ? (_6189 << 15u) : 1065353216u)) : 1065353216u);
                                                    precise float _6206 = _6126 * _6205;
                                                    float _6208 = asfloat(_6184 ? (2139095040u & (_6184 ? (_6189 << 7u) : 1065353216u)) : 1065353216u);
                                                    precise float _6209 = _6128 * _6208;
                                                    precise float _6211 = _6067 * _6202;
                                                    precise float _6213 = _6069 * _6205;
                                                    precise float _6215 = _6071 * _6208;
                                                    precise float _6217 = _6173 * _6202;
                                                    precise float _6219 = _6175 * _6205;
                                                    precise float _6221 = _6177 * _6208;
                                                    _6223 = asuint(_6203);
                                                    _6224 = asuint(_6206);
                                                    _6225 = asuint(_6209);
                                                    _6226 = asuint(_6211);
                                                    _6227 = asuint(_6213);
                                                    _6228 = asuint(_6215);
                                                    _6229 = asuint(_6217);
                                                    _6230 = asuint(_6219);
                                                    _6231 = asuint(_6221);
                                                }
                                                float _6233 = asfloat(_6224);
                                                precise float _6234 = asfloat(_6227) - _6233;
                                                precise float _6236 = asfloat(_6230) - _6233;
                                                float _6238 = asfloat(_6223);
                                                precise float _6239 = asfloat(_6226) - _6238;
                                                precise float _6241 = asfloat(_6229) - _6238;
                                                float _6243 = asfloat(_6225);
                                                precise float _6244 = asfloat(_6228) - _6243;
                                                precise float _6245 = _6234 * _6234;
                                                precise float _6246 = _6236 * _6236;
                                                precise float _6248 = asfloat(_6231) - _6243;
                                                precise float _6249 = _6239 * _6239;
                                                precise float _6250 = _6249 + _6245;
                                                precise float _6251 = _6241 * _6241;
                                                precise float _6252 = _6251 + _6246;
                                                precise float _6253 = _6244 * _6244;
                                                precise float _6254 = _6253 + _6250;
                                                precise float _6255 = _6248 * _6248;
                                                precise float _6256 = _6255 + _6252;
                                                float _6257 = rsqrt(_6254);
                                                float _6258 = rsqrt(_6256);
                                                precise float _6259 = _6239 * _6257;
                                                precise float _6260 = _6244 * _6257;
                                                precise float _6261 = _6234 * _6257;
                                                precise float _6262 = _6248 * _6258;
                                                precise float _6263 = _6236 * _6258;
                                                precise float _6264 = _6241 * _6258;
                                                precise float _6265 = _6259 * _6262;
                                                precise float _6266 = _6260 * _6263;
                                                precise float _6267 = (-0.0f) - _6265;
                                                precise float _6268 = _6260 * _6264;
                                                precise float _6269 = _6268 + _6267;
                                                precise float _6270 = _6261 * _6264;
                                                precise float _6271 = (-0.0f) - _6266;
                                                precise float _6272 = _6261 * _6262;
                                                precise float _6273 = _6272 + _6271;
                                                precise float _6274 = _6269 * _6269;
                                                precise float _6275 = (-0.0f) - _6270;
                                                precise float _6276 = _6259 * _6263;
                                                precise float _6277 = _6276 + _6275;
                                                precise float _6278 = _6273 * _6273;
                                                precise float _6279 = _6278 + _6274;
                                                precise float _6280 = _6277 * _6277;
                                                precise float _6281 = _6280 + _6279;
                                                float _6282 = rsqrt(_6281);
                                                precise float _6283 = _6282 * _6273;
                                                uint _6284 = asuint(_6283);
                                                precise float _6285 = _6282 * _6269;
                                                uint _6286 = asuint(_6285);
                                                precise float _6287 = _6282 * _6277;
                                                uint _6288 = asuint(_6287);
                                                uint _20566;
                                                uint _20572;
                                                uint _20575;
                                                if (_6181)
                                                {
                                                    _20566 = _6288;
                                                    _20572 = _6284;
                                                    _20575 = _6286;
                                                }
                                                else
                                                {
                                                    uint _6290 = (_5915 >> 24u) & 63u;
                                                    bool _6293 = !(0u != _6290);
                                                    uint _20565;
                                                    uint _20571;
                                                    uint _20574;
                                                    if (_5556 ? _6293 : (_5557 ? _6293 : true))
                                                    {
                                                        _20565 = _6288;
                                                        _20571 = _6284;
                                                        _20574 = _6286;
                                                    }
                                                    else
                                                    {
                                                        uint _6299 = (9u * ((_6290 << 8u) >> 8u)) << 2u;
                                                        uint _6300 = _6299 + 29496u;
                                                        uint _6305 = (_6300 - 29496u) >> 2u;
                                                        uint _6314 = ((_6300 + 4u) - 29496u) >> 2u;
                                                        uint _6321 = ((_6300 + 8u) - 29496u) >> 2u;
                                                        uint _6328 = ((_6300 + 12u) - 29496u) >> 2u;
                                                        uint _6333 = 29512u + _6299;
                                                        uint _6336 = (_6333 - 29496u) >> 2u;
                                                        uint _6343 = ((_6333 + 4u) - 29496u) >> 2u;
                                                        uint _6350 = ((_6333 + 8u) - 29496u) >> 2u;
                                                        uint _6357 = ((_6333 + 12u) - 29496u) >> 2u;
                                                        uint _6363 = ((_6299 + 29528u) - 29496u) >> 2u;
                                                        precise float _6369 = _6283 * asfloat(_138[(_6321 > 1185u) ? 1185u : _6321]);
                                                        precise float _6371 = _6283 * asfloat(_138[(_6314 > 1185u) ? 1185u : _6314]);
                                                        precise float _6373 = _6283 * asfloat(_138[(_6305 > 1185u) ? 1185u : _6305]);
                                                        precise float _6375 = asfloat(_138[(_6343 > 1185u) ? 1185u : _6343]) * _6285;
                                                        precise float _6376 = _6375 + _6369;
                                                        precise float _6378 = asfloat(_138[(_6336 > 1185u) ? 1185u : _6336]) * _6285;
                                                        precise float _6379 = _6378 + _6371;
                                                        precise float _6381 = asfloat(_138[(_6328 > 1185u) ? 1185u : _6328]) * _6285;
                                                        precise float _6382 = _6381 + _6373;
                                                        precise float _6384 = asfloat(_138[(_6363 > 1185u) ? 1185u : _6363]) * _6287;
                                                        precise float _6385 = _6384 + _6376;
                                                        precise float _6388 = asfloat(_138[(_6357 > 1185u) ? 1185u : _6357]) * _6287;
                                                        precise float _6389 = _6388 + _6379;
                                                        precise float _6392 = asfloat(_138[(_6350 > 1185u) ? 1185u : _6350]) * _6287;
                                                        precise float _6393 = _6392 + _6382;
                                                        _20565 = asuint(_6385);
                                                        _20571 = asuint(_6393);
                                                        _20574 = asuint(_6389);
                                                    }
                                                    _20566 = _20565;
                                                    _20572 = _20571;
                                                    _20575 = _20574;
                                                }
                                                _20567 = _20566;
                                                _20570 = 4294967295u;
                                                _20573 = _20572;
                                                _20576 = _20575;
                                            }
                                            _6398 = _20567;
                                            _6399 = _20570;
                                            _6400 = _20573;
                                            _6401 = _20576;
                                        }
                                        bool _6402 = 4294967295u == _6399;
                                        bool _6403 = !_6402;
                                        uint _6571;
                                        uint _6572;
                                        uint _6573;
                                        if (_5556 ? _6403 : (_5557 ? _6403 : true))
                                        {
                                            _6571 = 0u;
                                            _6572 = 0u;
                                            _6573 = 0u;
                                        }
                                        else
                                        {
                                            uint _6406 = 16u | _5568;
                                            uint _6407 = 32u | _5568;
                                            uint _6410 = min(((_5568 >> 16u) | _5579), 2097151u);
                                            uint _6413 = min((_6410 << 3u), 2147483584u) >> 2u;
                                            float2 _6420 = float2(0.0f, 0.0f);
                                            uint _6423 = asuint(_6420.x);
                                            uint _6433 = min((_193 + _6423), NULL_SLOT);
                                            uint _6438 = min((asuint(_6420.y) + (_5568 & 65535u)), 2147483584u) >> 2u;
                                            uint _6440 = (asuint(rq2_o2w[0][0]));
                                            uint _6443 = (asuint(rq2_o2w[0][1]));
                                            uint _6446 = (asuint(rq2_o2w[0][2]));
                                            float3 _6448 = asfloat(uint3(_6440, _6443, _6446));
                                            uint _6455 = min(((_6406 >> 16u) | _5579), 2097151u);
                                            uint _6458 = min((_6455 << 3u), 2147483584u) >> 2u;
                                            float2 _6465 = float2(0.0f, 0.0f);
                                            uint _6468 = asuint(_6465.x);
                                            uint _6478 = min((_193 + _6468), NULL_SLOT);
                                            uint _6483 = min((asuint(_6465.y) + (_6406 & 65535u)), 2147483584u) >> 2u;
                                            uint _6485 = (asuint(rq2_o2w[1][0]));
                                            uint _6488 = (asuint(rq2_o2w[1][1]));
                                            uint _6491 = (asuint(rq2_o2w[1][2]));
                                            float3 _6493 = asfloat(uint3(_6485, _6488, _6491));
                                            uint _6499 = min(((_6407 >> 16u) | _5579), 2097151u);
                                            uint _6502 = min((_6499 << 3u), 2147483584u) >> 2u;
                                            float2 _6509 = float2(0.0f, 0.0f);
                                            uint _6512 = asuint(_6509.x);
                                            uint _6522 = min((_193 + _6512), NULL_SLOT);
                                            uint _6527 = min((asuint(_6509.y) + (_6407 & 65535u)), 2147483584u) >> 2u;
                                            float3 _6537 = asfloat(uint3((asuint(rq2_o2w[2][0])), (asuint(rq2_o2w[2][1])), (asuint(rq2_o2w[2][2]))));
                                            bool _6541 = _6402 && (254u == _5531);
                                            float _6546 = asfloat(_6400);
                                            precise float _6547 = _6546 * _6448.x;
                                            precise float _6548 = _6546 * _6493.x;
                                            precise float _6549 = _6546 * _6537.x;
                                            float _6550 = asfloat(_6401);
                                            precise float _6551 = _6448.y * _6550;
                                            precise float _6552 = _6551 + _6547;
                                            precise float _6553 = _6493.y * _6550;
                                            precise float _6554 = _6553 + _6548;
                                            precise float _6555 = _6537.y * _6550;
                                            precise float _6556 = _6555 + _6549;
                                            float _6557 = asfloat(_6398);
                                            precise float _6558 = _6448.z * _6557;
                                            precise float _6559 = _6558 + _6552;
                                            precise float _6560 = _6493.z * _6557;
                                            precise float _6561 = _6560 + _6554;
                                            precise float _6562 = _6537.z * _6557;
                                            precise float _6563 = _6562 + _6556;
                                            float _6564 = asfloat((_5556 ? _6541 : (_5557 && _6541)) ? 1065353216u : 3212836864u);
                                            precise float _6565 = _6564 * _6559;
                                            precise float _6567 = _6564 * _6561;
                                            precise float _6569 = _6564 * _6563;
                                            _6571 = asuint(_6569);
                                            _6572 = asuint(_6567);
                                            _6573 = asuint(_6565);
                                        }
                                        uint _6731;
                                        uint _6732;
                                        uint _6733;
                                        uint _6734;
                                        uint _6735;
                                        uint _6736;
                                        if (_5556 || _5558)
                                        {
                                            _6731 = _5568;
                                            _6732 = 0u;
                                            _6733 = 4294967295u;
                                            _6734 = 4294967295u;
                                            _6735 = 0u;
                                            _6736 = 3212836864u;
                                        }
                                        else
                                        {
                                            uint _6575 = _5561 | 112u;
                                            uint _6576 = _6575 + _5565;
                                            uint _6584 = min(((_6576 >> 16u) | (((_5572 + uint(_6576 < _6575)) & 255u) << 16u)), 2097151u);
                                            uint _6587 = min((_6584 << 3u), 2147483584u) >> 2u;
                                            float2 _6594 = float2(0.0f, 0.0f);
                                            uint _6597 = asuint(_6594.x);
                                            uint _6607 = min((_193 + _6597), NULL_SLOT);
                                            uint _6614 = (rq2_index);
                                            uint _6722;
                                            uint _6723;
                                            if (_5616)
                                            {
                                                _6722 = _5568;
                                                _6723 = 4294967295u;
                                            }
                                            else
                                            {
                                                uint _6618 = 60u | _5568;
                                                uint _6619 = 7u & _5536;
                                                uint _6623 = min(((_6618 >> 16u) | _5579), 2097151u);
                                                uint _6626 = min((_6623 << 3u), 2147483584u) >> 2u;
                                                float2 _6633 = float2(0.0f, 0.0f);
                                                uint _6636 = asuint(_6633.x);
                                                uint _6646 = min((_193 + _6636), NULL_SLOT);
                                                uint _6653 = (0u);
                                                uint64_t _6660 = uint64_t(_5536 >> 3u) << 6ull;
                                                uint _6666 = (_5554 && (_5575 && (2u > _6619))) ? ((_6619 << 2u) + 52u) : 52u;
                                                uint _6667 = _6666 + uint(_6660);
                                                uint64_t _6674 = uint64_t(asuint(asfloat(_6653))) << 8ull;
                                                uint _6678 = _6667 + uint(_6674);
                                                uint _6689 = min(((_6678 >> 16u) | (((((uint(_6660 >> 32ull) + uint(_5554 && (_5575 && (_6667 < _6666)))) + uint(_6674 >> 32ull)) + uint(_5554 && (_5575 && (_6678 < _6667)))) & 255u) << 16u)), 2097151u);
                                                uint _6692 = min((_6689 << 3u), 2147483584u) >> 2u;
                                                float2 _6699 = float2(0.0f, 0.0f);
                                                uint _6702 = asuint(_6699.x);
                                                uint _6712 = min((_193 + _6702), NULL_SLOT);
                                                _6722 = _6678;
                                                _6723 = asuint(asfloat((rq2_prim)));
                                            }
                                            precise float _6726 = 0.0f + _5542;
                                            _6731 = _6722;
                                            _6732 = (asfloat(_5534) <= _5542) ? _5532 : 0u;
                                            _6733 = 65535u & asuint(asfloat(_6614));
                                            _6734 = _6723;
                                            _6735 = uint(254u == _5531);
                                            _6736 = asuint(_6726);
                                        }
                                        _20184 = _5553;
                                        _20196 = _5545;
                                        _20208 = _5812;
                                        _20220 = _6731;
                                        _20232 = _6732;
                                        _20244 = _6733;
                                        _20256 = _5537;
                                        _20268 = _5714 + (16777215u & asuint(asfloat(_5611)));
                                        _20280 = _6734;
                                        _20292 = _6735;
                                        _20304 = 1u;
                                        _20316 = _6736;
                                        _20328 = _5535;
                                        _20340 = _5550;
                                        _20352 = _6571;
                                        _20364 = _6572;
                                        _20376 = _6573;
                                    }
                                    _20185 = _20184;
                                    _20197 = _20196;
                                    _20209 = _20208;
                                    _20221 = _20220;
                                    _20233 = _20232;
                                    _20245 = _20244;
                                    _20257 = _20256;
                                    _20269 = _20268;
                                    _20281 = _20280;
                                    _20293 = _20292;
                                    _20305 = _20304;
                                    _20317 = _20316;
                                    _20329 = _20328;
                                    _20341 = _20340;
                                    _20353 = _20352;
                                    _20365 = _20364;
                                    _20377 = _20376;
                                    _20774 = true;
                                }
                                else
                                {
                                    _20185 = _766;
                                    _20197 = _766;
                                    _20209 = _766;
                                    _20221 = _766;
                                    _20233 = _766;
                                    _20245 = _766;
                                    _20257 = _766;
                                    _20269 = _766;
                                    _20281 = _766;
                                    _20293 = _766;
                                    _20305 = _766;
                                    _20317 = _766;
                                    _20329 = _766;
                                    _20341 = _766;
                                    _20353 = _766;
                                    _20365 = _766;
                                    _20377 = _766;
                                    _20774 = false;
                                }
                                _20186 = _20185;
                                _20198 = _20197;
                                _20210 = _20209;
                                _20222 = _20221;
                                _20234 = _20233;
                                _20246 = _20245;
                                _20258 = _20257;
                                _20270 = _20269;
                                _20282 = _20281;
                                _20294 = _20293;
                                _20306 = _20305;
                                _20318 = _20317;
                                _20330 = _20329;
                                _20342 = _20341;
                                _20354 = _20353;
                                _20366 = _20365;
                                _20378 = _20377;
                                _20750 = _20749;
                                _20775 = _20774;
                            }
                            _20187 = _20186;
                            _20199 = _20198;
                            _20211 = _20210;
                            _20223 = _20222;
                            _20235 = _20234;
                            _20247 = _20246;
                            _20259 = _20258;
                            _20271 = _20270;
                            _20283 = _20282;
                            _20295 = _20294;
                            _20307 = _20306;
                            _20319 = _20318;
                            _20331 = _20330;
                            _20343 = _20342;
                            _20355 = _20354;
                            _20367 = _20366;
                            _20379 = _20378;
                            _20751 = _20750;
                            _20776 = _20775;
                        }
                        _20188 = _20187;
                        _20200 = _20199;
                        _20212 = _20211;
                        _20224 = _20223;
                        _20236 = _20235;
                        _20248 = _20247;
                        _20260 = _20259;
                        _20272 = _20271;
                        _20284 = _20283;
                        _20296 = _20295;
                        _20308 = _20307;
                        _20320 = _20319;
                        _20332 = _20331;
                        _20344 = _20343;
                        _20356 = _20355;
                        _20368 = _20367;
                        _20380 = _20379;
                        _20752 = _20751;
                        _20777 = _20776;
                    }
                    _20189 = _20188;
                    _20201 = _20200;
                    _20213 = _20212;
                    _20225 = _20224;
                    _20237 = _20236;
                    _20249 = _20248;
                    _20261 = _20260;
                    _20273 = _20272;
                    _20285 = _20284;
                    _20297 = _20296;
                    _20309 = _20308;
                    _20321 = _20320;
                    _20333 = _20332;
                    _20345 = _20344;
                    _20357 = _20356;
                    _20369 = _20368;
                    _20381 = _20380;
                    _20753 = _20752;
                    _20778 = _20777;
                }
                _12347 = _20189;
                _12348 = _20201;
                _12349 = _20213;
                _12350 = _20225;
                _12351 = _20237;
                _12352 = _20249;
                _12353 = _20261;
                _12354 = _20273;
                _12355 = _20285;
                _12356 = _20297;
                _12357 = _20309;
                _12358 = _20321;
                _12359 = _20333;
                _12360 = _20345;
                _12361 = _20357;
                _12362 = _20369;
                _12363 = _20381;
                _20761 = _20753;
                _19852 = _20778;
            }
            bool _19850;
            uint _20016;
            uint _20021;
            if (_19852)
            {
                uint _12368 = min((((_190 + 640u) >> 5u) << 2u), 2147483584u);
                uint _12373 = min((((_190 + 800u) >> 5u) << 2u), 2147483584u);
                uint _12378 = min((((_172 + 352u) >> 5u) << 2u), 2147483584u);
                bool _12379 = 31u != _12348;
                bool _12380 = _173 != 2u;
                uint _12944;
                bool _19880;
                bool _20763;
                if (_12379 ? (!_12380) : true)
                {
                    _12944 = _12350;
                    _20763 = _20761;
                    _19880 = true;
                }
                else
                {
                    uint _12383 = _12348 * 4u;
                    uint _12388 = asuint(asfloat(table_lists.Load<uint>((_12368 >> 2u) * 4 + 0)));
                    uint _12396 = asuint(asfloat(view_shifts.Load<uint>((min((min(_12388, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                    uint _12397 = _12383 + _12396;
                    uint _12400 = min(_12388, NULL_SLOT);
                    uint _12416 = asuint(asfloat(table_lists.Load<uint>((min((((_172 + 640u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                    bool _12418 = (_12416 >> 31u) != 0u;
                    uint _12422 = min((_12418 ? HEAP_VIEW_SLOT : _12416), NULL_SLOT);
                    precise float _12434 = 1.0f / _1003;
                    uint _12443 = asuint(asfloat(table_lists.Load<uint>((_12373 >> 2u) * 4 + 0)));
                    uint _12444 = min(_12443, NULL_SLOT);
                    uint _12453 = asuint(asfloat(view_shifts.Load<uint>((min((min(_12443, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                    uint _12454 = 1588u + _12453;
                    uint _12463 = 1592u + _12453;
                    uint _12472 = 1596u + _12453;
                    uint _12481 = 1600u + _12453;
                    float _12489 = asfloat(heap_ByteAddressBuffer(_12444).Load<uint>((min(((_12481 < _12453) ? 1600u : _12481), 2147483584u) >> 2u) * 4 + 0));
                    uint _12490 = 1680u + _12453;
                    precise float _12504 = (-0.0f) - _1028;
                    precise float _12506 = asfloat(uint3(_766, _766, heap_ByteAddressBuffer(_12422).Load<uint>(((min(((_12418 ? (_12416 << 4u) : 0u) + 192u), 2147483584u) >> 2u) + 2u) * 4 + 0))).z + mad(spvUnpackHalf2x16(asuint(asfloat(heap_ByteAddressBuffer(_12400).Load<uint>((min(((_12397 < _12396) ? _12383 : _12397), 2147483584u) >> 2u) * 4 + 0)))).x, 1.0f, _12504);
                    float _12507 = asfloat((_12379 && (_12380 && ((0.0f < _1003) || (0.0f > _1003)))) ? asuint(_12434) : 0u);
                    precise float _12508 = _12506 * _12507;
                    float _12512 = ((_12506 == 0.0f) || (_12507 == 0.0f)) ? 0.0f : _12508;
                    uint _12513 = asuint(_12512);
                    float _12522 = (((953267991u | _12513) & 2147483647u) == 0u) ? asfloat(953267991u & _12513) : max(9.9999997473787516355514526367188e-05f, _12512);
                    float _12523 = mad(_12522, _999, _1022);
                    float _12524 = mad(_12522, _1008, _1025);
                    float _12525 = mad(_12522, _1003, _1028);
                    uint _12527 = asuint(mad(_12489, _12523, asfloat(heap_ByteAddressBuffer(_12444).Load<uint>((min(((_12454 < _12453) ? 1588u : _12454), 2147483584u) >> 2u) * 4 + 0))));
                    uint _12529 = asuint(mad(_12489, _12524, asfloat(heap_ByteAddressBuffer(_12444).Load<uint>((min(((_12463 < _12453) ? 1592u : _12463), 2147483584u) >> 2u) * 4 + 0))));
                    uint _12531 = asuint(mad(asfloat(heap_ByteAddressBuffer(_12444).Load<uint>((min(((_12490 < _12453) ? 1680u : _12490), 2147483584u) >> 2u) * 4 + 0)), _12525, asfloat(heap_ByteAddressBuffer(_12444).Load<uint>((min(((_12472 < _12453) ? 1596u : _12472), 2147483584u) >> 2u) * 4 + 0))));
                    uint _12534;
                    _12534 = 0u;
                    bool _19882;
                    bool _20762;
                    uint _12532 = 0u;
                    uint _12536 = _12531;
                    uint _12538 = _12529;
                    uint _12540 = _12527;
                    float _12542;
                    float _12545;
                    float _12548;
                    uint _12551;
                    uint _12552;
                    uint _12553;
                    bool _12556;
                    for (;;)
                    {
                        _12542 = asfloat(_12540);
                        _12545 = asfloat(_12538);
                        _12548 = asfloat(_12536);
                        _12551 = 2147483647u & _12540;
                        _12552 = 2147483647u & _12538;
                        _12553 = 2147483647u & _12536;
                        _12556 = (abs(_12542) >= 1.0f) ? false : ((abs(_12545) >= 1.0f) ? false : (!(abs(_12548) >= 1.0f)));
                        uint _12585;
                        if (_12556)
                        {
                            _12585 = 0u;
                        }
                        else
                        {
                            uint _12561 = asuint(asfloat(table_lists.Load<uint>((_12373 >> 2u) * 4 + 0)));
                            uint _12562 = min(_12561, NULL_SLOT);
                            uint _12571 = asuint(asfloat(view_shifts.Load<uint>((min((min(_12561, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                            uint _12572 = 1840u + _12571;
                            _12585 = ((asuint(asfloat(heap_ByteAddressBuffer(_12562).Load<uint>((min(((_12572 < _12571) ? 1840u : _12572), 2147483584u) >> 2u) * 4 + 0))) + 4294967295u) > _12534) ? 4294967295u : 0u;
                        }
                        if (4294967295u == _12585)
                        {
                            uint _12535 = _12534 + 1u;
                            uint _12879 = _12535 << 4u;
                            uint _12880 = _12879 + 1588u;
                            uint _12881 = _12879 + 1680u;
                            uint _12886 = asuint(asfloat(table_lists.Load<uint>((_12373 >> 2u) * 4 + 0)));
                            uint _12887 = min(_12886, NULL_SLOT);
                            uint _12896 = asuint(asfloat(view_shifts.Load<uint>((min((min(_12886, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                            uint _12897 = _12880 + _12896;
                            uint _12905 = _12880 + 4u;
                            uint _12906 = _12905 + _12896;
                            uint _12914 = _12880 + 8u;
                            uint _12915 = _12914 + _12896;
                            uint _12923 = _12880 + 12u;
                            uint _12924 = _12923 + _12896;
                            float _12931 = asfloat(heap_ByteAddressBuffer(_12887).Load<uint>((min(((_12924 < _12896) ? _12923 : _12924), 2147483584u) >> 2u) * 4 + 0));
                            uint _12932 = _12881 + _12896;
                            uint _12533 = _12532 + 1u;
                            if (_12533 < 4096u)
                            {
                                _12532 = _12533;
                                _12534 = _12535;
                                _12536 = asuint(mad(asfloat(heap_ByteAddressBuffer(_12887).Load<uint>((min(((_12932 < _12896) ? _12881 : _12932), 2147483584u) >> 2u) * 4 + 0)), _12525, asfloat(heap_ByteAddressBuffer(_12887).Load<uint>((min(((_12915 < _12896) ? _12914 : _12915), 2147483584u) >> 2u) * 4 + 0))));
                                _12538 = asuint(mad(_12931, _12524, asfloat(heap_ByteAddressBuffer(_12887).Load<uint>((min(((_12906 < _12896) ? _12905 : _12906), 2147483584u) >> 2u) * 4 + 0))));
                                _12540 = asuint(mad(_12931, _12523, asfloat(heap_ByteAddressBuffer(_12887).Load<uint>((min(((_12897 < _12896) ? _12880 : _12897), 2147483584u) >> 2u) * 4 + 0))));
                                continue;
                            }
                            else
                            {
                                _20762 = true;
                                _19882 = false;
                                break;
                            }
                        }
                        else
                        {
                            _20762 = false;
                            _19882 = true;
                            break;
                        }
                    }
                    uint _20167;
                    bool _20793;
                    if (_19882)
                    {
                        uint _20166;
                        if ((1.0f < asfloat(_12551)) || ((1.0f < asfloat(_12552)) || (1.0f < asfloat(_12553))))
                        {
                            _20166 = _12534;
                        }
                        else
                        {
                            uint _12599 = asuint(asfloat(table_lists.Load<uint>((_12373 >> 2u) * 4 + 0)));
                            uint _12600 = min(_12599, NULL_SLOT);
                            uint _12609 = asuint(asfloat(view_shifts.Load<uint>((min((min(_12599, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                            uint _12610 = 1420u + _12609;
                            uint _12619 = asuint(asfloat(heap_ByteAddressBuffer(_12600).Load<uint>((min(((_12610 < _12609) ? 1420u : _12610), 2147483584u) >> 2u) * 4 + 0)));
                            uint _12620 = 1424u + _12609;
                            uint _12629 = asuint(asfloat(heap_ByteAddressBuffer(_12600).Load<uint>((min(((_12620 < _12609) ? 1424u : _12620), 2147483584u) >> 2u) * 4 + 0)));
                            float _12630 = mad(_12548, 0.5f, 0.5f);
                            float _12631 = mad(_12542, 0.5f, 0.5f);
                            float _12632 = float(_12629);
                            float _12633 = float(_12619);
                            precise float _12636 = _12632 * _12630;
                            float _12640 = ((_12632 == 0.0f) || (_12630 == 0.0f)) ? 0.0f : _12636;
                            float _12641 = mad(_12545, 0.5f, 0.5f);
                            uint _12643 = uint(int(mad(_12632, _12630, -0.5f)));
                            precise float _12645 = _12633 * _12641;
                            bool _12646 = _12633 == 0.0f;
                            float _12649 = (_12646 || (_12641 == 0.0f)) ? 0.0f : _12645;
                            uint _12650 = uint(int(mad(_12633, _12631, -0.5f)));
                            precise float _12651 = _12633 * _12631;
                            float _12654 = (_12646 || (_12631 == 0.0f)) ? 0.0f : _12651;
                            uint _12655 = uint(int(mad(_12633, _12641, -0.5f)));
                            uint _12810;
                            uint _12661;
                            uint _12663;
                            uint _12665;
                            uint _12667;
                            uint _12656 = 0u;
                            uint _12658 = 0u;
                            uint _12660 = 4294967295u;
                            uint _12662 = 4294967295u;
                            uint _12664 = 4294967295u;
                            uint _12666 = 0u;
                            bool _12669;
                            uint _12670;
                            bool _12671;
                            bool _12672;
                            bool _12674;
                            for (;;)
                            {
                                _12669 = _12619 <= _12655;
                                _12670 = (_12658 >> 2u) + _12650;
                                _12671 = _12629 <= _12643;
                                _12672 = _12619 <= _12670;
                                _12674 = _12669 || (_12671 || _12672);
                                uint _12713;
                                uint _12714;
                                uint _12715;
                                uint _12716;
                                if (_12674)
                                {
                                    _12713 = _12660;
                                    _12714 = _12662;
                                    _12715 = _12664;
                                    _12716 = _12666;
                                }
                                else
                                {
                                    uint _20180;
                                    uint _20181;
                                    uint _20182;
                                    uint _20183;
                                    if (int(4294967295u) < int((_12643 | _12670) | _12655))
                                    {
                                        precise float _12679 = 0.5f - _12649;
                                        precise float _12681 = 0.5f - _12654;
                                        precise float _12682 = 0.5f - _12640;
                                        precise float _12683 = _12679 + float(int(_12655));
                                        precise float _12685 = _12681 + float(int(_12670));
                                        precise float _12686 = _12683 * _12683;
                                        precise float _12689 = _12682 + float(int(_12643));
                                        float _12692 = rsqrt(mad(_12689, _12689, mad(_12685, _12685, (_12683 == 0.0f) ? 0.0f : _12686)));
                                        precise float _12693 = _12692 * _12689;
                                        float _12698 = clamp(((_12692 == 0.0f) || (_12689 == 0.0f)) ? 0.0f : _12693, 0.0f, 1.0f);
                                        uint _12699 = asuint(_12698);
                                        float _12700 = asfloat(_12666);
                                        bool _12701 = _12698 > _12700;
                                        _20180 = _12701 ? _12643 : _12660;
                                        _20181 = _12701 ? _12655 : _12662;
                                        _20182 = _12701 ? _12670 : _12664;
                                        _20183 = asuint((((_12699 | _12666) & 2147483647u) == 0u) ? asfloat(_12699 & _12666) : max(_12698, _12700));
                                    }
                                    else
                                    {
                                        _20180 = _12660;
                                        _20181 = _12662;
                                        _20182 = _12664;
                                        _20183 = _12666;
                                    }
                                    _12713 = _20180;
                                    _12714 = _20181;
                                    _12715 = _20182;
                                    _12716 = _20183;
                                }
                                uint _12717 = 1u + _12643;
                                bool _12718 = _12629 <= _12717;
                                uint _12759;
                                uint _12760;
                                uint _12761;
                                uint _12762;
                                if (_12669 || (_12672 || _12718))
                                {
                                    _12759 = _12713;
                                    _12760 = _12714;
                                    _12761 = _12715;
                                    _12762 = _12716;
                                }
                                else
                                {
                                    uint _20176;
                                    uint _20177;
                                    uint _20178;
                                    uint _20179;
                                    if (int(4294967295u) < int((_12717 | _12670) | _12655))
                                    {
                                        precise float _12725 = 0.5f - _12649;
                                        precise float _12727 = 0.5f - _12654;
                                        precise float _12728 = 0.5f - _12640;
                                        precise float _12729 = _12725 + float(int(_12655));
                                        precise float _12731 = _12727 + float(int(_12670));
                                        precise float _12732 = _12729 * _12729;
                                        precise float _12735 = _12728 + float(int(_12717));
                                        float _12738 = rsqrt(mad(_12735, _12735, mad(_12731, _12731, (_12729 == 0.0f) ? 0.0f : _12732)));
                                        precise float _12739 = _12738 * _12735;
                                        float _12744 = clamp(((_12738 == 0.0f) || (_12735 == 0.0f)) ? 0.0f : _12739, 0.0f, 1.0f);
                                        uint _12745 = asuint(_12744);
                                        float _12746 = asfloat(_12716);
                                        bool _12747 = _12744 > _12746;
                                        _20176 = _12747 ? _12717 : _12713;
                                        _20177 = _12747 ? _12655 : _12714;
                                        _20178 = _12747 ? _12670 : _12715;
                                        _20179 = asuint((((_12745 | _12716) & 2147483647u) == 0u) ? asfloat(_12745 & _12716) : max(_12744, _12746));
                                    }
                                    else
                                    {
                                        _20176 = _12713;
                                        _20177 = _12714;
                                        _20178 = _12715;
                                        _20179 = _12716;
                                    }
                                    _12759 = _20176;
                                    _12760 = _20177;
                                    _12761 = _20178;
                                    _12762 = _20179;
                                }
                                uint _12763 = 1u + _12655;
                                bool _12765 = _12619 <= _12763;
                                uint _12806;
                                uint _12807;
                                uint _12808;
                                uint _12809;
                                if (_12671 || (_12672 || _12765))
                                {
                                    _12806 = _12759;
                                    _12807 = _12760;
                                    _12808 = _12761;
                                    _12809 = _12762;
                                }
                                else
                                {
                                    uint _20172;
                                    uint _20173;
                                    uint _20174;
                                    uint _20175;
                                    if (int(4294967295u) < int((_12643 | _12670) | _12763))
                                    {
                                        precise float _12772 = 0.5f - _12649;
                                        precise float _12774 = 0.5f - _12654;
                                        precise float _12775 = 0.5f - _12640;
                                        precise float _12776 = _12772 + float(int(_12763));
                                        precise float _12778 = _12774 + float(int(_12670));
                                        precise float _12779 = _12776 * _12776;
                                        precise float _12782 = _12775 + float(int(_12643));
                                        float _12785 = rsqrt(mad(_12782, _12782, mad(_12778, _12778, (_12776 == 0.0f) ? 0.0f : _12779)));
                                        precise float _12786 = _12785 * _12782;
                                        float _12791 = clamp(((_12785 == 0.0f) || (_12782 == 0.0f)) ? 0.0f : _12786, 0.0f, 1.0f);
                                        uint _12792 = asuint(_12791);
                                        float _12793 = asfloat(_12762);
                                        bool _12794 = _12791 > _12793;
                                        _20172 = _12794 ? _12643 : _12759;
                                        _20173 = _12794 ? _12763 : _12760;
                                        _20174 = _12794 ? _12670 : _12761;
                                        _20175 = asuint((((_12792 | _12762) & 2147483647u) == 0u) ? asfloat(_12792 & _12762) : max(_12791, _12793));
                                    }
                                    else
                                    {
                                        _20172 = _12759;
                                        _20173 = _12760;
                                        _20174 = _12761;
                                        _20175 = _12762;
                                    }
                                    _12806 = _20172;
                                    _12807 = _20173;
                                    _12808 = _20174;
                                    _12809 = _20175;
                                }
                                _12810 = (_12658 + 1u) + 1u;
                                if (_12672 || (_12718 || _12765))
                                {
                                    _12661 = _12806;
                                    _12663 = _12807;
                                    _12665 = _12808;
                                    _12667 = _12809;
                                }
                                else
                                {
                                    uint _20168;
                                    uint _20169;
                                    uint _20170;
                                    uint _20171;
                                    if (int(4294967295u) < int((_12717 | _12670) | _12763))
                                    {
                                        precise float _12817 = 0.5f - _12649;
                                        precise float _12819 = 0.5f - _12654;
                                        precise float _12820 = 0.5f - _12640;
                                        precise float _12821 = _12817 + float(int(_12763));
                                        precise float _12823 = _12819 + float(int(_12670));
                                        precise float _12824 = _12821 * _12821;
                                        precise float _12827 = _12820 + float(int(_12717));
                                        float _12830 = rsqrt(mad(_12827, _12827, mad(_12823, _12823, (_12821 == 0.0f) ? 0.0f : _12824)));
                                        precise float _12831 = _12830 * _12827;
                                        float _12836 = clamp(((_12830 == 0.0f) || (_12827 == 0.0f)) ? 0.0f : _12831, 0.0f, 1.0f);
                                        uint _12837 = asuint(_12836);
                                        float _12838 = asfloat(_12809);
                                        bool _12839 = _12836 > _12838;
                                        _20168 = _12839 ? _12717 : _12806;
                                        _20169 = _12839 ? _12763 : _12807;
                                        _20170 = _12839 ? _12670 : _12808;
                                        _20171 = asuint((((_12837 | _12809) & 2147483647u) == 0u) ? asfloat(_12837 & _12809) : max(_12836, _12838));
                                    }
                                    else
                                    {
                                        _20168 = _12806;
                                        _20169 = _12807;
                                        _20170 = _12808;
                                        _20171 = _12809;
                                    }
                                    _12661 = _20168;
                                    _12663 = _20169;
                                    _12665 = _20170;
                                    _12667 = _20171;
                                }
                                uint _12659 = (_12810 + 1u) + 1u;
                                uint _12657 = _12656 + 1u;
                                if ((_12659 == 8u) || (_12657 >= 4096u))
                                {
                                    break;
                                }
                                else
                                {
                                    _12656 = _12657;
                                    _12658 = _12659;
                                    _12660 = _12661;
                                    _12662 = _12663;
                                    _12664 = _12665;
                                    _12666 = _12667;
                                    continue;
                                }
                            }
                            uint _20165;
                            if (4294967295u != _12665)
                            {
                                uint _12866 = ((_12661 + (((_12619 * uint(float(_12534))) * _12619) * _12629)) + (_12629 * _12663)) + ((_12629 * _12665) * _12619);
                                heap_RWBuffer_float4(min(asuint(asfloat(table_lists.Load<uint>((_12378 >> 2u) * 4 + 0))), NULL_SLOT))[min(_12866, 134217727u)] = 8.9683101716788292539118693330555e-44f.xxxx;
                                _20165 = _12866;
                            }
                            else
                            {
                                _20165 = _12534;
                            }
                            _20166 = _20165;
                        }
                        _20167 = _20166;
                        _20793 = true;
                    }
                    else
                    {
                        _20167 = _766;
                        _20793 = false;
                    }
                    _12944 = _20167;
                    _20763 = _20762;
                    _19880 = _20793;
                }
                uint _20015;
                uint _20020;
                bool _20772;
                if (_19880)
                {
                    bool _12945 = 0u == _12357;
                    bool _12946 = 1023u == _12349;
                    uint _12968;
                    uint _12969;
                    uint _12970;
                    uint _12971;
                    uint _12972;
                    uint _12973;
                    uint _12974;
                    if (_12945 ? false : (!_12946))
                    {
                        _12968 = asuint(_982);
                        _12969 = asuint(_986);
                        _12970 = asuint(_984);
                        _12971 = _694;
                        _12972 = _695;
                        _12973 = _12944;
                        _12974 = _12358;
                    }
                    else
                    {
                        uint _12953 = asuint(asfloat(table_lists.Load<uint>((_749 >> 2u) * 4 + 0)));
                        bool _12955 = (_12953 >> 31u) != 0u;
                        uint _12959 = min((_12955 ? HEAP_VIEW_SLOT : _12953), NULL_SLOT);
                        _12968 = asuint(asfloat(heap_ByteAddressBuffer(_12959).Load<uint>((min(((_12955 ? (_12953 << 4u) : 0u) + 624u), 2147483584u) >> 2u) * 4 + 0)));
                        _12969 = 65535u;
                        _12970 = 0u;
                        _12971 = 3212836864u;
                        _12972 = 3212836864u;
                        _12973 = 0u;
                        _12974 = 3212836864u;
                    }
                    uint _18066;
                    uint _18067;
                    uint _18068;
                    uint _18069;
                    uint _18070;
                    uint _18071;
                    uint _18072;
                    uint _18073;
                    bool _19884;
                    bool _20771;
                    if (_12945 || _12946)
                    {
                        _18066 = _833;
                        _18067 = _12968;
                        _18068 = _12969;
                        _18069 = _12970;
                        _18070 = _12971;
                        _18071 = _12972;
                        _18072 = _12973;
                        _18073 = _12360;
                        _20771 = _20763;
                        _19884 = true;
                    }
                    else
                    {
                        uint _12980 = asuint(asfloat(table_lists.Load<uint>((_749 >> 2u) * 4 + 0)));
                        bool _12982 = (_12980 >> 31u) != 0u;
                        uint _12986 = min((_12982 ? HEAP_VIEW_SLOT : _12980), NULL_SLOT);
                        uint _12995 = asuint(asfloat(heap_ByteAddressBuffer(_12986).Load<uint>((min(((_12982 ? (_12980 << 4u) : 0u) + 384u), 2147483584u) >> 2u) * 4 + 0)));
                        uint _13004 = asuint(asfloat(table_lists.Load<uint>((min((((_172 + 640u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                        bool _13006 = (_13004 >> 31u) != 0u;
                        uint _13009 = _13006 ? (_13004 << 4u) : 0u;
                        uint _13010 = min((_13006 ? HEAP_VIEW_SLOT : _13004), NULL_SLOT);
                        uint _13014 = min((_13009 + 352u), 2147483584u) >> 2u;
                        float4 _13027 = asfloat(uint4(heap_ByteAddressBuffer(_13010).Load<uint>(_13014 * 4 + 0), heap_ByteAddressBuffer(_13010).Load<uint>((_13014 + 1u) * 4 + 0), heap_ByteAddressBuffer(_13010).Load<uint>((_13014 + 2u) * 4 + 0), heap_ByteAddressBuffer(_13010).Load<uint>((_13014 + 3u) * 4 + 0)));
                        uint _13034 = min((_13009 + 368u), 2147483584u) >> 2u;
                        float4 _13047 = asfloat(uint4(heap_ByteAddressBuffer(_13010).Load<uint>(_13034 * 4 + 0), heap_ByteAddressBuffer(_13010).Load<uint>((_13034 + 1u) * 4 + 0), heap_ByteAddressBuffer(_13010).Load<uint>((_13034 + 2u) * 4 + 0), heap_ByteAddressBuffer(_13010).Load<uint>((_13034 + 3u) * 4 + 0)));
                        uint _13054 = min((_13009 + 384u), 2147483584u) >> 2u;
                        float4 _13067 = asfloat(uint4(heap_ByteAddressBuffer(_13010).Load<uint>(_13054 * 4 + 0), heap_ByteAddressBuffer(_13010).Load<uint>((_13054 + 1u) * 4 + 0), heap_ByteAddressBuffer(_13010).Load<uint>((_13054 + 2u) * 4 + 0), heap_ByteAddressBuffer(_13010).Load<uint>((_13054 + 3u) * 4 + 0)));
                        uint _13075 = min((_13009 + 400u), 2147483584u) >> 2u;
                        float4 _13088 = asfloat(uint4(heap_ByteAddressBuffer(_13010).Load<uint>(_13075 * 4 + 0), heap_ByteAddressBuffer(_13010).Load<uint>((_13075 + 1u) * 4 + 0), heap_ByteAddressBuffer(_13010).Load<uint>((_13075 + 2u) * 4 + 0), heap_ByteAddressBuffer(_13010).Load<uint>((_13075 + 3u) * 4 + 0)));
                        float _13093 = asfloat(_12974);
                        precise float _13094 = _999 * _13093;
                        precise float _13095 = _13094 + _1022;
                        precise float _13096 = _1003 * _13093;
                        precise float _13097 = _13096 + _1028;
                        uint _13102 = (12616645u * ((_12972 << 8u) >> 8u)) + 1013904223u;
                        uint _13106 = (12616645u * ((_12971 << 8u) >> 8u)) + 1013904223u;
                        precise float _13107 = _1008 * _13093;
                        precise float _13108 = _13107 + _1025;
                        precise float _13110 = _13027.w * _13095;
                        precise float _13112 = _13027.x * _13095;
                        precise float _13114 = _13027.y * _13095;
                        uint _13115 = 1013904223u + (((_12995 & 8u) & 16777215u) * 12616645u);
                        precise float _13116 = _13047.w * _13108;
                        precise float _13117 = _13116 + _13110;
                        uint _13119 = (_13102 << 8u) >> 8u;
                        uint _13121 = (_13115 << 8u) >> 8u;
                        uint _13123 = (_13119 * _13121) + _13106;
                        precise float _13124 = _13047.x * _13108;
                        precise float _13125 = _13124 + _13112;
                        precise float _13126 = _13047.y * _13108;
                        precise float _13127 = _13126 + _13114;
                        precise float _13128 = _13027.z * _13095;
                        precise float _13129 = _13067.w * _13097;
                        precise float _13130 = _13129 + _13117;
                        uint _13132 = (_13123 << 8u) >> 8u;
                        uint _13134 = (_13132 * _13121) + _13102;
                        precise float _13136 = _13067.x * _13097;
                        precise float _13137 = _13136 + _13125;
                        precise float _13138 = _13047.z * _13108;
                        precise float _13139 = _13138 + _13128;
                        precise float _13140 = _13067.y * _13097;
                        precise float _13141 = _13140 + _13127;
                        uint _13145 = (_13132 * ((_13134 << 8u) >> 8u)) + _13115;
                        precise float _13148 = _13088.w + _13130;
                        precise float _13149 = _13067.z * _13097;
                        precise float _13150 = _13149 + _13139;
                        precise float _13153 = _13088.y + _13141;
                        precise float _13154 = _13088.x + _13137;
                        precise float _13155 = _13088.z + _13150;
                        precise float _13157 = 1.0f / _13148;
                        precise float _13158 = 0.25f * _1003;
                        precise float _13162 = 0.25f * _999;
                        precise float _13172 = _13153 * _13157;
                        precise float _13173 = _13154 * _13157;
                        precise float _13174 = 0.25f * _1008;
                        precise float _13178 = _13155 * _13157;
                        precise float _13179 = (-0.0f) - _13172;
                        precise float _13180 = _13179 * 0.5f;
                        precise float _13181 = _13180 + 0.5f;
                        uint _13182 = asuint(_13181);
                        precise float _13183 = _13173 * 0.5f;
                        precise float _13184 = _13183 + 0.5f;
                        uint _13185 = asuint(_13184);
                        precise float _13186 = 5.9604644775390625e-08f * float(16777215u & ((((((_13134 >> 12u) ^ _13134) << 8u) >> 8u) * ((((_13145 >> 12u) ^ _13145) << 8u) >> 8u)) + ((_13123 >> 12u) ^ _13123)));
                        uint _13212;
                        if (_175)
                        {
                            uint _13192 = asuint(asfloat(table_lists.Load<uint>((_749 >> 2u) * 4 + 0)));
                            bool _13194 = (_13192 >> 31u) != 0u;
                            uint _13198 = min((_13194 ? HEAP_VIEW_SLOT : _13192), NULL_SLOT);
                            _13212 = (asfloat(uint4(_766, _766, _766, heap_ByteAddressBuffer(_13198).Load<uint>(((min(((_13194 ? (_13192 << 4u) : 0u) + 752u), 2147483584u) >> 2u) + 3u) * 4 + 0))).w > _13186) ? 4294967295u : 0u;
                        }
                        else
                        {
                            _13212 = 4294967295u;
                        }
                        bool _13213 = 4294967295u == _13212;
                        uint _13233;
                        if (_196.y == 0u)
                        {
                            _13233 = 0u;
                        }
                        else
                        {
                            _13233 = (_13213 && ((0.0f < _13178) && ((clamp(((_13185 & 2147483647u) == 0u) ? _13184 : max(_13184, _13184), 0.0f, 1.0f) == _13184) && (clamp(((_13182 & 2147483647u) == 0u) ? _13181 : max(_13181, _13181), 0.0f, 1.0f) == _13181)))) ? 4294967295u : 0u;
                        }
                        uint _13788;
                        uint _13789;
                        if (4294967295u == _13233)
                        {
                            uint _13252 = asuint(asfloat(table_lists.Load<uint>((_710 >> 2u) * 4 + 0)));
                            uint _13253 = min(_13252, NULL_SLOT);
                            uint _13262 = asuint(asfloat(view_shifts.Load<uint>((min((min(_13252, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                            uint _13263 = 8u + _13262;
                            float _13270 = asfloat(heap_ByteAddressBuffer(_13253).Load<uint>((min(((_13263 < _13262) ? 8u : _13263), 2147483584u) >> 2u) * 4 + 0));
                            uint _13271 = 12u + _13262;
                            float4 _13282 = heap_Texture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((min((((_190 + 3008u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0))), NULL_SLOT)).GatherRed(_69, float2(_13184, _13181));
                            float _13283 = _13282.x;
                            float _13285 = _13282.y;
                            float _13287 = _13282.z;
                            float _13289 = _13282.w;
                            precise float _13291 = asfloat(heap_ByteAddressBuffer(_13253).Load<uint>((min(((_13271 < _13262) ? 12u : _13271), 2147483584u) >> 2u) * 4 + 0)) + 1.0f;
                            uint _13293 = asuint(_13283) | asuint(_13285);
                            float _13297 = ((_13293 & 2147483647u) == 0u) ? asfloat(_13293) : min(_13283, _13285);
                            uint _13300 = asuint(_13297) | asuint(_13287);
                            float _13304 = ((_13300 & 2147483647u) == 0u) ? asfloat(_13300) : min(_13297, _13287);
                            float _13306 = asfloat(_12968);
                            precise float _13307 = _1008 * _13306;
                            uint _13309 = asuint(_13304) | asuint(_13289);
                            float _13314 = asfloat(_12970);
                            precise float _13315 = _999 * _13314;
                            precise float _13316 = _13315 + _13307;
                            precise float _13317 = _13291 - (((_13309 & 2147483647u) == 0u) ? asfloat(_13309) : min(_13304, _13289));
                            float _13318 = asfloat(_12969);
                            precise float _13319 = _1003 * _13318;
                            precise float _13320 = _13319 + _13316;
                            precise float _13321 = 1.0f / _13317;
                            precise float _13322 = _13270 * _13321;
                            precise float _13323 = (-0.0f) - _13270;
                            precise float _13324 = _13323 * _13321;
                            precise float _13325 = _13324 + _13148;
                            precise float _13326 = 0.100000001490116119384765625f * _13322;
                            precise float _13329 = 0.00999999977648258209228515625f * _13186;
                            precise float _13334 = asfloat(_13213 ? 1065353216u : 0u) * asfloat((abs(_13325) < _13326) ? 1065353216u : 0u);
                            uint _13452;
                            if (_13320 > _13329)
                            {
                                uint _13341 = asuint(asfloat(table_lists.Load<uint>((_710 >> 2u) * 4 + 0)));
                                uint _13342 = min(_13341, NULL_SLOT);
                                uint _13351 = asuint(asfloat(view_shifts.Load<uint>((min((min(_13341, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                                uint _13352 = 68u + _13351;
                                uint _13360 = 72u + _13351;
                                precise float _13381 = asfloat(heap_ByteAddressBuffer(_13342).Load<uint>((min(((_13352 < _13351) ? 68u : _13352), 2147483584u) >> 2u) * 4 + 0)) * _13184;
                                precise float _13382 = asfloat(heap_ByteAddressBuffer(_13342).Load<uint>((min(((_13360 < _13351) ? 72u : _13360), 2147483584u) >> 2u) * 4 + 0)) * _13181;
                                float4 _13385 = heap_Texture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((min((((_172 + 256u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0))), NULL_SLOT)).Load(int3(uint2(uint(int(_13381)), uint(int(_13382))), 0u));
                                precise float _13390 = 255.0f * _13385.x;
                                precise float _13392 = 255.0f * _13385.y;
                                precise float _13393 = 255.0f * _13385.z;
                                uint _13398 = (uint(_13392) << 8u) | uint(_13390);
                                precise float _13406 = 0.00024420025874860584735870361328125f * float(4095u & _13398);
                                precise float _13407 = 0.00024420025874860584735870361328125f * float((((uint(_13393) << 16u) | _13398) >> 12u) & 4095u);
                                precise float _13408 = _13406 * 2.0f;
                                precise float _13409 = _13408 + (-1.0f);
                                precise float _13410 = _13407 * 2.0f;
                                precise float _13411 = _13410 + (-1.0f);
                                precise float _13413 = 1.0f - abs(_13409);
                                precise float _13416 = _13413 - abs(_13411);
                                precise float _13417 = (-0.0f) - _13416;
                                float _13423 = clamp(((asuint(_13417) & 2147483647u) == 0u) ? _13417 : max(_13417, _13417), 0.0f, 1.0f);
                                precise float _13424 = (-0.0f) - _13423;
                                precise float _13427 = _13411 + ((0.0f <= _13411) ? _13424 : _13423);
                                precise float _13429 = _13409 + ((0.0f <= _13409) ? _13424 : _13423);
                                precise float _13430 = _13427 * _13427;
                                precise float _13431 = _13429 * _13429;
                                precise float _13432 = _13431 + _13430;
                                precise float _13433 = _13416 * _13416;
                                precise float _13434 = _13433 + _13432;
                                float _13435 = rsqrt(_13434);
                                precise float _13436 = _13427 * _13435;
                                precise float _13437 = _13429 * _13435;
                                precise float _13438 = _13416 * _13435;
                                precise float _13439 = _13436 * _1008;
                                precise float _13440 = (-0.0f) - _999;
                                precise float _13441 = (-0.0f) - _13439;
                                precise float _13442 = _13437 * _13440;
                                precise float _13443 = _13442 + _13441;
                                precise float _13444 = (-0.0f) - _13438;
                                precise float _13445 = _1003 * _13444;
                                precise float _13446 = _13445 + _13443;
                                precise float _13450 = _13334 * asfloat((0.0f < _13446) ? 1065353216u : 0u);
                                _13452 = asuint(_13450);
                            }
                            else
                            {
                                _13452 = asuint(_13334);
                            }
                            uint _13456 = 1013904223u + (((_12995 & 7u) & 16777215u) * 12616645u);
                            uint _13458 = (_13456 << 8u) >> 8u;
                            uint _13460 = (_13119 * _13458) + _13106;
                            uint _13462 = (_13460 << 8u) >> 8u;
                            uint _13464 = (_13462 * _13458) + _13102;
                            uint _13469 = (_13462 * ((_13464 << 8u) >> 8u)) + _13456;
                            uint _13481 = asuint(asfloat(table_lists.Load<uint>((_749 >> 2u) * 4 + 0)));
                            bool _13483 = (_13481 >> 31u) != 0u;
                            uint _13487 = min((_13483 ? HEAP_VIEW_SLOT : _13481), NULL_SLOT);
                            precise float _13503 = _13184 * 2.0f;
                            precise float _13504 = _13503 + (-1.0f);
                            precise float _13505 = _13181 * 2.0f;
                            precise float _13506 = _13505 + (-1.0f);
                            float _13508 = abs(_13504);
                            float _13509 = abs(_13506);
                            uint _13511 = asuint(_13508);
                            uint _13512 = asuint(_13509);
                            precise float _13520 = asfloat(heap_ByteAddressBuffer(_13487).Load<uint>((min(((_13483 ? (_13481 << 4u) : 0u) + ((((_173 + 3u) << 4u) | 8u) & 4294967292u)), 2147483584u) >> 2u) * 4 + 0)) * (-2.0f);
                            precise float _13521 = _13520 + 1.0f;
                            precise float _13522 = (-5.9604644775390625e-08f) * float(16777215u & ((((((_13464 >> 12u) ^ _13464) << 8u) >> 8u) * ((((_13469 >> 12u) ^ _13469) << 8u) >> 8u)) + ((_13460 >> 12u) ^ _13460)));
                            precise float _13524 = 0.100000001490116119384765625f * _13522;
                            precise float _13525 = _13524 + _13521;
                            precise float _13530 = asfloat(_13452) * asfloat((((((_13511 | _13512) & 2147483647u) == 0u) ? asfloat(_13511 & _13512) : max(_13508, _13509)) < _13525) ? 1065353216u : 0u);
                            uint _20162;
                            uint _20163;
                            if (0.0f < _13530)
                            {
                                uint _13763;
                                if (_175)
                                {
                                    uint _13537 = asuint(asfloat(table_lists.Load<uint>((_749 >> 2u) * 4 + 0)));
                                    bool _13539 = (_13537 >> 31u) != 0u;
                                    uint _13543 = min((_13539 ? HEAP_VIEW_SLOT : _13537), NULL_SLOT);
                                    uint _20164;
                                    if (asuint(asfloat(uint3(_766, _766, heap_ByteAddressBuffer(_13543).Load<uint>(((min(((_13539 ? (_13537 << 4u) : 0u) + 672u), 2147483584u) >> 2u) + 2u) * 4 + 0))).z) != 0u)
                                    {
                                        _20164 = 1u;
                                    }
                                    else
                                    {
                                        uint _13574 = asuint(asfloat(table_lists.Load<uint>((_710 >> 2u) * 4 + 0)));
                                        uint _13575 = min(_13574, NULL_SLOT);
                                        uint _13584 = asuint(asfloat(view_shifts.Load<uint>((min((min(_13574, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                                        uint _13585 = 76u + _13584;
                                        uint _13593 = 80u + _13584;
                                        float4 _13602 = heap_Texture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((min((((_190 + 2112u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0))), NULL_SLOT)).SampleLevel(_69, float2(_13184, _13181), 0.0f);
                                        precise float _13606 = asfloat(heap_ByteAddressBuffer(_13575).Load<uint>((min(((_13593 < _13584) ? 80u : _13593), 2147483584u) >> 2u) * 4 + 0)) * _13602.y;
                                        precise float _13607 = _13606 + _13181;
                                        precise float _13609 = asfloat(heap_ByteAddressBuffer(_13575).Load<uint>((min(((_13585 < _13584) ? 76u : _13585), 2147483584u) >> 2u) * 4 + 0)) * _13602.x;
                                        precise float _13610 = _13609 + _13184;
                                        bool _13622 = clamp(((asuint(_13607) & 2147483647u) == 0u) ? _13607 : max(_13607, _13607), 0.0f, 1.0f) == _13607;
                                        bool _13623 = clamp(((asuint(_13610) & 2147483647u) == 0u) ? _13610 : max(_13610, _13610), 0.0f, 1.0f) == _13610;
                                        uint _13760;
                                        if (_13622 ? (!_13623) : true)
                                        {
                                            _13760 = 0u;
                                        }
                                        else
                                        {
                                            uint _13643 = asuint(asfloat(table_lists.Load<uint>((_749 >> 2u) * 4 + 0)));
                                            bool _13645 = (_13643 >> 31u) != 0u;
                                            uint _13649 = min((_13645 ? HEAP_VIEW_SLOT : _13643), NULL_SLOT);
                                            float2 _13659 = asfloat(uint2(_766, heap_ByteAddressBuffer(_13649).Load<uint>(((min(((_13645 ? (_13643 << 4u) : 0u) + 768u), 2147483584u) >> 2u) + 1u) * 4 + 0)));
                                            float _13660 = _13659.y;
                                            float4 _13663 = heap_Texture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((min((((_172 + 224u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0))), NULL_SLOT)).GatherRed(_69, float2(_13610, _13607));
                                            precise float _13669 = abs(_13663.x) + _13660;
                                            uint _13670 = asuint(_13669);
                                            precise float _13672 = abs(_13663.y) + _13660;
                                            uint _13673 = asuint(_13672);
                                            precise float _13675 = abs(_13663.z) + _13660;
                                            uint _13676 = asuint(_13675);
                                            precise float _13678 = abs(_13663.w) + _13660;
                                            uint _13679 = asuint(_13678);
                                            precise float _13710 = _13669 - _13322;
                                            precise float _13711 = 1.0f / ((((925353388u | _13670) & 2147483647u) == 0u) ? asfloat(925353388u & _13670) : max(9.9999997473787516355514526367188e-06f, _13669));
                                            precise float _13712 = _13672 - _13322;
                                            precise float _13713 = _13675 - _13322;
                                            precise float _13714 = _13678 - _13322;
                                            precise float _13715 = 1.0f / ((((925353388u | _13673) & 2147483647u) == 0u) ? asfloat(925353388u & _13673) : max(9.9999997473787516355514526367188e-06f, _13672));
                                            precise float _13716 = 1.0f / ((((925353388u | _13676) & 2147483647u) == 0u) ? asfloat(925353388u & _13676) : max(9.9999997473787516355514526367188e-06f, _13675));
                                            precise float _13718 = abs(_13710) * _13711;
                                            precise float _13720 = 1.0f / ((((925353388u | _13679) & 2147483647u) == 0u) ? asfloat(925353388u & _13679) : max(9.9999997473787516355514526367188e-06f, _13678));
                                            precise float _13722 = abs(_13712) * _13715;
                                            precise float _13725 = abs(_13713) * _13716;
                                            precise float _13728 = abs(_13714) * _13720;
                                            uint _13731 = asuint(_13718) | asuint(_13722);
                                            float _13735 = ((_13731 & 2147483647u) == 0u) ? asfloat(_13731) : min(_13718, _13722);
                                            uint _13738 = asuint(_13735) | asuint(_13725);
                                            float _13742 = ((_13738 & 2147483647u) == 0u) ? asfloat(_13738) : min(_13735, _13725);
                                            uint _13745 = asuint(_13742) | asuint(_13728);
                                            _13760 = (_13622 && (_13623 && (0.5f > asfloat((_13622 && (_13623 && (0.125f < (((_13745 & 2147483647u) == 0u) ? asfloat(_13745) : min(_13742, _13728))))) ? 1065353216u : 0u)))) ? 4294967295u : 0u;
                                        }
                                        _20164 = uint(4294967295u == _13760);
                                    }
                                    _13763 = _20164;
                                }
                                else
                                {
                                    _13763 = 1u;
                                }
                                bool _13764 = 0u != _13763;
                                precise float _13766 = asfloat(_12362) * _13306;
                                precise float _13771 = asfloat(_12363) * _13314;
                                precise float _13772 = _13771 + asfloat(_13764 ? asuint(_13766) : _12968);
                                precise float _13777 = asfloat(_12361) * _13318;
                                precise float _13778 = _13777 + asfloat(_13764 ? asuint(_13772) : _12968);
                                rt_count(12u, _13764);
                                rt_count(13u, _13764 && (0.100000001490116119384765625f <= _13778));
                                uint _13785 = _13764 ? ((_13764 && (0.100000001490116119384765625f <= asfloat(_13764 ? asuint(_13778) : _12968))) ? 4294967295u : 0u) : 0u;
                                _20162 = uint(4294967295u == _13785);
                                _20163 = _13785;
                            }
                            else
                            {
                                _20162 = 0u;
                                _20163 = asuint(_13530);
                            }
                            _13788 = _20162;
                            _13789 = _20163;
                        }
                        else
                        {
                            _13788 = 0u;
                            _13789 = _13102;
                        }
                        uint _17317;
                        uint _17318;
                        uint _17319;
                        uint _17320;
                        uint _17321;
                        bool _19886;
                        bool _20770;
                        if (0u == _13788)
                        {
                            uint _13791 = 16383u & _12354;
                            uint _13792 = _13791 * 116u;
                            uint _13797 = asuint(asfloat(table_lists.Load<uint>((_1182 >> 2u) * 4 + 0)));
                            uint _13805 = asuint(asfloat(view_shifts.Load<uint>((min((min(_13797, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                            uint _13806 = _13792 + _13805;
                            uint _13809 = min(_13797, NULL_SLOT);
                            uint _13816 = asuint(asfloat(heap_ByteAddressBuffer(_13809).Load<uint>((min(((_13806 < _13805) ? _13792 : _13806), 2147483584u) >> 2u) * 4 + 0)));
                            uint _14009;
                            uint _14010;
                            if (4290772992u > _13816)
                            {
                                uint _13819 = _13792 + 4u;
                                uint _13824 = asuint(asfloat(table_lists.Load<uint>((_1182 >> 2u) * 4 + 0)));
                                uint _13832 = asuint(asfloat(view_shifts.Load<uint>((min((min(_13824, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                                uint _13833 = _13819 + _13832;
                                uint _13836 = min(_13824, NULL_SLOT);
                                uint _13843 = asuint(asfloat(heap_ByteAddressBuffer(_13836).Load<uint>((min(((_13833 < _13832) ? _13819 : _13833), 2147483584u) >> 2u) * 4 + 0)));
                                uint _13873;
                                uint _13874;
                                if (_196.x == 0u)
                                {
                                    _13873 = 65535u;
                                    _13874 = _13791;
                                }
                                else
                                {
                                    uint _13869;
                                    uint _13870;
                                    if (_797)
                                    {
                                        uint _13849 = asuint(asfloat(table_lists.Load<uint>((_749 >> 2u) * 4 + 0)));
                                        bool _13851 = (_13849 >> 31u) != 0u;
                                        uint _13855 = min((_13851 ? HEAP_VIEW_SLOT : _13849), NULL_SLOT);
                                        uint _20160;
                                        uint _20161;
                                        if ((asuint(asfloat(heap_ByteAddressBuffer(_13855).Load<uint>((min(((_13851 ? (_13849 << 4u) : 0u) + 704u), 2147483584u) >> 2u) * 4 + 0))) & (1u << ((_173 & 31u) & 31u))) != 0u)
                                        {
                                            _20160 = 65535u;
                                            _20161 = _13791;
                                        }
                                        else
                                        {
                                            _20160 = _13791;
                                            _20161 = 65535u;
                                        }
                                        _13869 = _20160;
                                        _13870 = _20161;
                                    }
                                    else
                                    {
                                        _13869 = _13791;
                                        _13870 = _13789;
                                    }
                                    _13873 = _13869;
                                    _13874 = (!_797) ? 65535u : _13870;
                                }
                                if (!((0u != ((_13843 & 512u) | _928)) ? (!(0u == (272u & _13843))) : true))
                                {
                                    uint _13891 = asuint(asfloat(table_lists.Load<uint>((min((((_172 + 128u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                                    uint _13892 = min(_13891, NULL_SLOT);
                                    uint _13901 = asuint(asfloat(view_shifts.Load<uint>((min((min(_13891, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                                    uint _13906 = ((32767u & _12352) * 64u) + 48u;
                                    uint _13907 = _13906 + _13901;
                                    uint _13915 = asuint(asfloat(heap_ByteAddressBuffer(_13892).Load<uint>((min(((_13907 < _13901) ? _13906 : _13907), 2147483584u) >> 2u) * 4 + 0)));
                                    if (0u != ((_13915 & 1073741824u) | (1u & _13816)))
                                    {
                                        uint _13928 = asuint(asfloat(table_lists.Load<uint>((min((((_190 + 32u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                                        uint _13929 = min(_13928, NULL_SLOT);
                                        uint _13938 = asuint(asfloat(view_shifts.Load<uint>((min((min(_13928, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                                        uint _13941 = (_13915 >> 10u) & 8191u;
                                        uint _13947 = asuint(asfloat(table_lists.Load<uint>((_749 >> 2u) * 4 + 0)));
                                        bool _13949 = (_13947 >> 31u) != 0u;
                                        uint _13953 = min((_13949 ? HEAP_VIEW_SLOT : _13947), NULL_SLOT);
                                        uint _13973 = asuint(asfloat(table_lists.Load<uint>((min((((_172 + 384u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                                        uint _13974 = min(_13973, NULL_SLOT);
                                        uint _13983 = asuint(asfloat(view_shifts.Load<uint>((min((min(_13973, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                                        uint _13985 = (_13941 * 68u) + 24u;
                                        uint _13986 = _13985 + _13938;
                                        uint _13995 = _13941 * 8u;
                                        uint _13996 = _13995 + _13983;
                                        heap_RWByteAddressBuffer(_13974).Store<uint>((min(((_13996 < _13983) ? _13995 : _13996), 2147483584u) >> 2u) * 4 + 0, asuint(asfloat(heap_ByteAddressBuffer(_13929).Load<uint>((min(((_13986 < _13938) ? _13985 : _13986), 2147483584u) >> 2u) * 4 + 0))));
                                        uint _14002 = _13995 + 4u;
                                        uint _14003 = _14002 + _13983;
                                        heap_RWByteAddressBuffer(_13974).Store<uint>((min(((_14003 < _13983) ? _14002 : _14003), 2147483584u) >> 2u) * 4 + 0, asuint(asfloat(uint3(_766, _766, heap_ByteAddressBuffer(_13953).Load<uint>(((min(((_13949 ? (_13947 << 4u) : 0u) + 768u), 2147483584u) >> 2u) + 2u) * 4 + 0))).z));
                                    }
                                }
                                _14009 = _13874;
                                _14010 = _13873;
                            }
                            else
                            {
                                _14009 = 65535u;
                                _14010 = 65535u;
                            }
                            uint _14015 = asuint(asfloat(table_lists.Load<uint>((_12373 >> 2u) * 4 + 0)));
                            uint _14016 = min(_14015, NULL_SLOT);
                            uint _14025 = asuint(asfloat(view_shifts.Load<uint>((min((min(_14015, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                            uint _14026 = 1588u + _14025;
                            uint _14034 = 1592u + _14025;
                            uint _14042 = 1596u + _14025;
                            uint _14050 = 1600u + _14025;
                            float _14057 = asfloat(heap_ByteAddressBuffer(_14016).Load<uint>((min(((_14050 < _14025) ? 1600u : _14050), 2147483584u) >> 2u) * 4 + 0));
                            uint _14058 = 1680u + _14025;
                            precise float _14066 = _13095 - ((_999 == 0.0f) ? 0.0f : _13162);
                            precise float _14067 = _13108 - ((_1008 == 0.0f) ? 0.0f : _13174);
                            precise float _14068 = _13097 - ((_1003 == 0.0f) ? 0.0f : _13158);
                            uint _14070 = asuint(mad(_14057, _14066, asfloat(heap_ByteAddressBuffer(_14016).Load<uint>((min(((_14026 < _14025) ? 1588u : _14026), 2147483584u) >> 2u) * 4 + 0))));
                            uint _14072 = asuint(mad(asfloat(heap_ByteAddressBuffer(_14016).Load<uint>((min(((_14058 < _14025) ? 1680u : _14058), 2147483584u) >> 2u) * 4 + 0)), _14068, asfloat(heap_ByteAddressBuffer(_14016).Load<uint>((min(((_14042 < _14025) ? 1596u : _14042), 2147483584u) >> 2u) * 4 + 0))));
                            uint _14074 = asuint(mad(_14057, _14067, asfloat(heap_ByteAddressBuffer(_14016).Load<uint>((min(((_14034 < _14025) ? 1592u : _14034), 2147483584u) >> 2u) * 4 + 0))));
                            uint _14077;
                            _14077 = 0u;
                            bool _19888;
                            bool _20764;
                            uint _14075 = 0u;
                            uint _14079 = _14072;
                            uint _14081 = _14074;
                            uint _14083 = _14070;
                            float _14085;
                            float _14088;
                            float _14091;
                            uint _14094;
                            uint _14095;
                            uint _14096;
                            bool _14099;
                            for (;;)
                            {
                                _14085 = asfloat(_14083);
                                _14088 = asfloat(_14081);
                                _14091 = asfloat(_14079);
                                _14094 = 2147483647u & _14083;
                                _14095 = 2147483647u & _14081;
                                _14096 = 2147483647u & _14079;
                                _14099 = (abs(_14085) >= 1.0f) ? false : ((abs(_14088) >= 1.0f) ? false : (!(abs(_14091) >= 1.0f)));
                                uint _14127;
                                if (_14099)
                                {
                                    _14127 = 0u;
                                }
                                else
                                {
                                    uint _14104 = asuint(asfloat(table_lists.Load<uint>((_12373 >> 2u) * 4 + 0)));
                                    uint _14105 = min(_14104, NULL_SLOT);
                                    uint _14114 = asuint(asfloat(view_shifts.Load<uint>((min((min(_14104, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                                    uint _14115 = 1840u + _14114;
                                    _14127 = ((asuint(asfloat(heap_ByteAddressBuffer(_14105).Load<uint>((min(((_14115 < _14114) ? 1840u : _14115), 2147483584u) >> 2u) * 4 + 0))) + 4294967295u) > _14077) ? 4294967295u : 0u;
                                }
                                if (4294967295u == _14127)
                                {
                                    uint _14078 = _14077 + 1u;
                                    uint _18001 = _14078 << 4u;
                                    uint _18002 = _18001 + 1588u;
                                    uint _18003 = _18001 + 1680u;
                                    uint _18008 = asuint(asfloat(table_lists.Load<uint>((_12373 >> 2u) * 4 + 0)));
                                    uint _18009 = min(_18008, NULL_SLOT);
                                    uint _18018 = asuint(asfloat(view_shifts.Load<uint>((min((min(_18008, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                                    uint _18019 = _18002 + _18018;
                                    uint _18027 = _18002 + 4u;
                                    uint _18028 = _18027 + _18018;
                                    uint _18036 = _18002 + 8u;
                                    uint _18037 = _18036 + _18018;
                                    uint _18045 = _18002 + 12u;
                                    uint _18046 = _18045 + _18018;
                                    float _18053 = asfloat(heap_ByteAddressBuffer(_18009).Load<uint>((min(((_18046 < _18018) ? _18045 : _18046), 2147483584u) >> 2u) * 4 + 0));
                                    uint _18054 = _18003 + _18018;
                                    uint _14076 = _14075 + 1u;
                                    if (_14076 < 4096u)
                                    {
                                        _14075 = _14076;
                                        _14077 = _14078;
                                        _14079 = asuint(mad(asfloat(heap_ByteAddressBuffer(_18009).Load<uint>((min(((_18054 < _18018) ? _18003 : _18054), 2147483584u) >> 2u) * 4 + 0)), _14068, asfloat(heap_ByteAddressBuffer(_18009).Load<uint>((min(((_18037 < _18018) ? _18036 : _18037), 2147483584u) >> 2u) * 4 + 0))));
                                        _14081 = asuint(mad(_18053, _14067, asfloat(heap_ByteAddressBuffer(_18009).Load<uint>((min(((_18028 < _18018) ? _18027 : _18028), 2147483584u) >> 2u) * 4 + 0))));
                                        _14083 = asuint(mad(_18053, _14066, asfloat(heap_ByteAddressBuffer(_18009).Load<uint>((min(((_18019 < _18018) ? _18002 : _18019), 2147483584u) >> 2u) * 4 + 0))));
                                        continue;
                                    }
                                    else
                                    {
                                        _20764 = true;
                                        _19888 = false;
                                        break;
                                    }
                                }
                                else
                                {
                                    _20764 = false;
                                    _19888 = true;
                                    break;
                                }
                            }
                            uint _20052;
                            uint _20055;
                            uint _20058;
                            uint _20061;
                            uint _20064;
                            bool _20769;
                            bool _20798;
                            if (_19888)
                            {
                                uint _14485;
                                if ((1.0f < asfloat(_14094)) || ((1.0f < asfloat(_14095)) || (1.0f < asfloat(_14096))))
                                {
                                    _14485 = _14096;
                                }
                                else
                                {
                                    uint _14141 = asuint(asfloat(table_lists.Load<uint>((_12373 >> 2u) * 4 + 0)));
                                    uint _14142 = min(_14141, NULL_SLOT);
                                    uint _14151 = asuint(asfloat(view_shifts.Load<uint>((min((min(_14141, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                                    uint _14152 = 1420u + _14151;
                                    uint _14160 = asuint(asfloat(heap_ByteAddressBuffer(_14142).Load<uint>((min(((_14152 < _14151) ? 1420u : _14152), 2147483584u) >> 2u) * 4 + 0)));
                                    uint _14161 = 1424u + _14151;
                                    uint _14169 = asuint(asfloat(heap_ByteAddressBuffer(_14142).Load<uint>((min(((_14161 < _14151) ? 1424u : _14161), 2147483584u) >> 2u) * 4 + 0)));
                                    float _14170 = mad(_14091, 0.5f, 0.5f);
                                    float _14171 = mad(_14085, 0.5f, 0.5f);
                                    float _14172 = float(_14169);
                                    float _14173 = float(_14160);
                                    precise float _14175 = _14172 * _14170;
                                    float _14179 = ((_14172 == 0.0f) || (_14170 == 0.0f)) ? 0.0f : _14175;
                                    float _14180 = mad(_14088, 0.5f, 0.5f);
                                    uint _14182 = uint(int(mad(_14172, _14170, -0.5f)));
                                    precise float _14184 = _14173 * _14180;
                                    bool _14185 = _14173 == 0.0f;
                                    float _14188 = (_14185 || (_14180 == 0.0f)) ? 0.0f : _14184;
                                    uint _14190 = uint(int(mad(_14173, _14171, -0.5f)));
                                    precise float _14191 = _14173 * _14171;
                                    float _14194 = (_14185 || (_14171 == 0.0f)) ? 0.0f : _14191;
                                    uint _14195 = uint(int(mad(_14173, _14180, -0.5f)));
                                    uint _14401;
                                    uint _14201;
                                    uint _14203;
                                    uint _14205;
                                    uint _14207;
                                    uint _14196 = 0u;
                                    uint _14198 = 0u;
                                    uint _14200 = 4294967295u;
                                    uint _14202 = 4294967295u;
                                    uint _14204 = 4294967295u;
                                    uint _14206 = 0u;
                                    bool _14209;
                                    uint _14210;
                                    bool _14211;
                                    bool _14212;
                                    bool _14214;
                                    for (;;)
                                    {
                                        _14209 = _14160 <= _14195;
                                        _14210 = (_14198 >> 2u) + _14190;
                                        _14211 = _14169 <= _14182;
                                        _14212 = _14160 <= _14210;
                                        _14214 = _14209 || (_14211 || _14212);
                                        uint _14270;
                                        uint _14271;
                                        uint _14272;
                                        uint _14273;
                                        if (_14214)
                                        {
                                            _14270 = _14200;
                                            _14271 = _14202;
                                            _14272 = _14204;
                                            _14273 = _14206;
                                        }
                                        else
                                        {
                                            uint _20156;
                                            uint _20157;
                                            uint _20158;
                                            uint _20159;
                                            if (int(4294967295u) < int((_14182 | _14210) | _14195))
                                            {
                                                precise float _14219 = 0.5f - _14188;
                                                precise float _14221 = 0.5f - _14194;
                                                precise float _14222 = 0.5f - _14179;
                                                precise float _14223 = _14219 + float(int(_14195));
                                                precise float _14225 = _14221 + float(int(_14210));
                                                precise float _14226 = _14223 * _14223;
                                                bool _14227 = _14223 == 0.0f;
                                                precise float _14229 = _14222 + float(int(_14182));
                                                float _14232 = rsqrt(mad(_14229, _14229, mad(_14225, _14225, _14227 ? 0.0f : _14226)));
                                                precise float _14233 = _14232 * _14223;
                                                bool _14234 = _14232 == 0.0f;
                                                float _14236 = (_14234 || _14227) ? 0.0f : _14233;
                                                precise float _14237 = _14232 * _14225;
                                                precise float _14241 = _14232 * _14229;
                                                precise float _14245 = (-0.0f) - _1008;
                                                precise float _14246 = _14245 * _14236;
                                                precise float _14251 = (-0.0f) - _999;
                                                precise float _14253 = (-0.0f) - _1003;
                                                float _14255 = clamp(mad((_14234 || (_14229 == 0.0f)) ? 0.0f : _14241, _14253, mad(_14251, (_14234 || (_14225 == 0.0f)) ? 0.0f : _14237, ((_14245 == 0.0f) || (_14236 == 0.0f)) ? 0.0f : _14246)), 0.0f, 1.0f);
                                                uint _14256 = asuint(_14255);
                                                float _14257 = asfloat(_14206);
                                                bool _14258 = _14255 > _14257;
                                                _20156 = _14258 ? _14182 : _14200;
                                                _20157 = _14258 ? _14195 : _14202;
                                                _20158 = _14258 ? _14210 : _14204;
                                                _20159 = asuint((((_14256 | _14206) & 2147483647u) == 0u) ? asfloat(_14256 & _14206) : max(_14255, _14257));
                                            }
                                            else
                                            {
                                                _20156 = _14200;
                                                _20157 = _14202;
                                                _20158 = _14204;
                                                _20159 = _14206;
                                            }
                                            _14270 = _20156;
                                            _14271 = _20157;
                                            _14272 = _20158;
                                            _14273 = _20159;
                                        }
                                        uint _14274 = 1u + _14182;
                                        bool _14275 = _14169 <= _14274;
                                        uint _14333;
                                        uint _14334;
                                        uint _14335;
                                        uint _14336;
                                        if (_14209 || (_14212 || _14275))
                                        {
                                            _14333 = _14270;
                                            _14334 = _14271;
                                            _14335 = _14272;
                                            _14336 = _14273;
                                        }
                                        else
                                        {
                                            uint _20152;
                                            uint _20153;
                                            uint _20154;
                                            uint _20155;
                                            if (int(4294967295u) < int((_14274 | _14210) | _14195))
                                            {
                                                precise float _14282 = 0.5f - _14188;
                                                precise float _14284 = 0.5f - _14194;
                                                precise float _14285 = 0.5f - _14179;
                                                precise float _14286 = _14282 + float(int(_14195));
                                                precise float _14288 = _14284 + float(int(_14210));
                                                precise float _14289 = _14286 * _14286;
                                                bool _14290 = _14286 == 0.0f;
                                                precise float _14292 = _14285 + float(int(_14274));
                                                float _14295 = rsqrt(mad(_14292, _14292, mad(_14288, _14288, _14290 ? 0.0f : _14289)));
                                                precise float _14296 = _14295 * _14286;
                                                bool _14297 = _14295 == 0.0f;
                                                float _14299 = (_14297 || _14290) ? 0.0f : _14296;
                                                precise float _14300 = _14295 * _14288;
                                                precise float _14304 = _14295 * _14292;
                                                precise float _14308 = (-0.0f) - _1008;
                                                precise float _14309 = _14308 * _14299;
                                                precise float _14314 = (-0.0f) - _999;
                                                precise float _14316 = (-0.0f) - _1003;
                                                float _14318 = clamp(mad((_14297 || (_14292 == 0.0f)) ? 0.0f : _14304, _14316, mad(_14314, (_14297 || (_14288 == 0.0f)) ? 0.0f : _14300, ((_14308 == 0.0f) || (_14299 == 0.0f)) ? 0.0f : _14309)), 0.0f, 1.0f);
                                                uint _14319 = asuint(_14318);
                                                float _14320 = asfloat(_14273);
                                                bool _14321 = _14318 > _14320;
                                                _20152 = _14321 ? _14274 : _14270;
                                                _20153 = _14321 ? _14195 : _14271;
                                                _20154 = _14321 ? _14210 : _14272;
                                                _20155 = asuint((((_14319 | _14273) & 2147483647u) == 0u) ? asfloat(_14319 & _14273) : max(_14318, _14320));
                                            }
                                            else
                                            {
                                                _20152 = _14270;
                                                _20153 = _14271;
                                                _20154 = _14272;
                                                _20155 = _14273;
                                            }
                                            _14333 = _20152;
                                            _14334 = _20153;
                                            _14335 = _20154;
                                            _14336 = _20155;
                                        }
                                        uint _14337 = 1u + _14195;
                                        bool _14339 = _14160 <= _14337;
                                        uint _14397;
                                        uint _14398;
                                        uint _14399;
                                        uint _14400;
                                        if (_14211 || (_14212 || _14339))
                                        {
                                            _14397 = _14333;
                                            _14398 = _14334;
                                            _14399 = _14335;
                                            _14400 = _14336;
                                        }
                                        else
                                        {
                                            uint _20148;
                                            uint _20149;
                                            uint _20150;
                                            uint _20151;
                                            if (int(4294967295u) < int((_14182 | _14210) | _14337))
                                            {
                                                precise float _14346 = 0.5f - _14188;
                                                precise float _14348 = 0.5f - _14194;
                                                precise float _14349 = 0.5f - _14179;
                                                precise float _14350 = _14346 + float(int(_14337));
                                                precise float _14352 = _14348 + float(int(_14210));
                                                precise float _14353 = _14350 * _14350;
                                                bool _14354 = _14350 == 0.0f;
                                                precise float _14356 = _14349 + float(int(_14182));
                                                float _14359 = rsqrt(mad(_14356, _14356, mad(_14352, _14352, _14354 ? 0.0f : _14353)));
                                                precise float _14360 = _14359 * _14350;
                                                bool _14361 = _14359 == 0.0f;
                                                float _14363 = (_14361 || _14354) ? 0.0f : _14360;
                                                precise float _14364 = _14359 * _14352;
                                                precise float _14368 = _14359 * _14356;
                                                precise float _14372 = (-0.0f) - _1008;
                                                precise float _14373 = _14372 * _14363;
                                                precise float _14378 = (-0.0f) - _999;
                                                precise float _14380 = (-0.0f) - _1003;
                                                float _14382 = clamp(mad((_14361 || (_14356 == 0.0f)) ? 0.0f : _14368, _14380, mad(_14378, (_14361 || (_14352 == 0.0f)) ? 0.0f : _14364, ((_14372 == 0.0f) || (_14363 == 0.0f)) ? 0.0f : _14373)), 0.0f, 1.0f);
                                                uint _14383 = asuint(_14382);
                                                float _14384 = asfloat(_14336);
                                                bool _14385 = _14382 > _14384;
                                                _20148 = _14385 ? _14182 : _14333;
                                                _20149 = _14385 ? _14337 : _14334;
                                                _20150 = _14385 ? _14210 : _14335;
                                                _20151 = asuint((((_14383 | _14336) & 2147483647u) == 0u) ? asfloat(_14383 & _14336) : max(_14382, _14384));
                                            }
                                            else
                                            {
                                                _20148 = _14333;
                                                _20149 = _14334;
                                                _20150 = _14335;
                                                _20151 = _14336;
                                            }
                                            _14397 = _20148;
                                            _14398 = _20149;
                                            _14399 = _20150;
                                            _14400 = _20151;
                                        }
                                        _14401 = (_14198 + 1u) + 1u;
                                        if (_14212 || (_14275 || _14339))
                                        {
                                            _14201 = _14397;
                                            _14203 = _14398;
                                            _14205 = _14399;
                                            _14207 = _14400;
                                        }
                                        else
                                        {
                                            uint _20144;
                                            uint _20145;
                                            uint _20146;
                                            uint _20147;
                                            if (int(4294967295u) < int((_14274 | _14210) | _14337))
                                            {
                                                precise float _14408 = 0.5f - _14188;
                                                precise float _14410 = 0.5f - _14194;
                                                precise float _14411 = 0.5f - _14179;
                                                precise float _14412 = _14408 + float(int(_14337));
                                                precise float _14414 = _14410 + float(int(_14210));
                                                precise float _14415 = _14412 * _14412;
                                                bool _14416 = _14412 == 0.0f;
                                                precise float _14418 = _14411 + float(int(_14274));
                                                float _14421 = rsqrt(mad(_14418, _14418, mad(_14414, _14414, _14416 ? 0.0f : _14415)));
                                                precise float _14422 = _14421 * _14412;
                                                bool _14423 = _14421 == 0.0f;
                                                float _14425 = (_14423 || _14416) ? 0.0f : _14422;
                                                precise float _14426 = _14421 * _14414;
                                                precise float _14430 = _14421 * _14418;
                                                precise float _14434 = (-0.0f) - _1008;
                                                precise float _14435 = _14434 * _14425;
                                                precise float _14440 = (-0.0f) - _999;
                                                precise float _14442 = (-0.0f) - _1003;
                                                float _14444 = clamp(mad((_14423 || (_14418 == 0.0f)) ? 0.0f : _14430, _14442, mad(_14440, (_14423 || (_14414 == 0.0f)) ? 0.0f : _14426, ((_14434 == 0.0f) || (_14425 == 0.0f)) ? 0.0f : _14435)), 0.0f, 1.0f);
                                                uint _14445 = asuint(_14444);
                                                float _14446 = asfloat(_14400);
                                                bool _14447 = _14444 > _14446;
                                                _20144 = _14447 ? _14274 : _14397;
                                                _20145 = _14447 ? _14337 : _14398;
                                                _20146 = _14447 ? _14210 : _14399;
                                                _20147 = asuint((((_14445 | _14400) & 2147483647u) == 0u) ? asfloat(_14445 & _14400) : max(_14444, _14446));
                                            }
                                            else
                                            {
                                                _20144 = _14397;
                                                _20145 = _14398;
                                                _20146 = _14399;
                                                _20147 = _14400;
                                            }
                                            _14201 = _20144;
                                            _14203 = _20145;
                                            _14205 = _20146;
                                            _14207 = _20147;
                                        }
                                        uint _14199 = (_14401 + 1u) + 1u;
                                        uint _14197 = _14196 + 1u;
                                        if ((_14199 == 8u) || (_14197 >= 4096u))
                                        {
                                            break;
                                        }
                                        else
                                        {
                                            _14196 = _14197;
                                            _14198 = _14199;
                                            _14200 = _14201;
                                            _14202 = _14203;
                                            _14204 = _14205;
                                            _14206 = _14207;
                                            continue;
                                        }
                                    }
                                    uint _20143;
                                    if (4294967295u != _14205)
                                    {
                                        heap_RWBuffer_float4(min(asuint(asfloat(table_lists.Load<uint>((_12378 >> 2u) * 4 + 0))), NULL_SLOT))[min((((_14201 + (((_14160 * uint(float(_14077))) * _14160) * _14169)) + (_14169 * _14203)) + ((_14169 * _14205) * _14160)), 134217727u)] = 8.9683101716788292539118693330555e-44f.xxxx;
                                        _20143 = 64u;
                                    }
                                    else
                                    {
                                        _20143 = asuint(_14188);
                                    }
                                    _14485 = _20143;
                                }
                                bool _14486 = 500.0f > _832;
                                uint _20051;
                                uint _20054;
                                uint _20057;
                                uint _20060;
                                uint _20063;
                                bool _20768;
                                bool _20797;
                                if (_979 ? (_12380 ? false : (!_14486)) : true)
                                {
                                    _20051 = _833;
                                    _20054 = _14009;
                                    _20057 = _14010;
                                    _20060 = 0u;
                                    _20063 = 0u;
                                    _20768 = _20764;
                                    _20797 = true;
                                }
                                else
                                {
                                    // site 3 (console E 0x57A0, X 0x6370): the walk as a host ray query of structure view 1 (t249).
                                    // The root (header +48) is the constant 1, so the walk's skip of a root <= 0 is not taken. Ray: origin
                                    // (_1022, _1025, _1028), direction (_999, _1008, _1003), t min 0, t max 10000, mask 0xFF, no culling,
                                    // every triangle non-opaque (state bits 4-5 = 2). Its inline body: a front face (kind 0xFE) is not
                                    // taken and keeps the nearest front t in _14581; a back face commits.
                                    uint _17251;
                                    uint _17252;
                                    uint _17253;
                                    uint _17254;
                                    bool _19890;
                                    bool _20767;
                                    bool rq3_hit = false;
                                    uint rq3_n = 0u;  // the walk's iteration count (console v32): the candidates the loop ran
                                    float rq3_t = 0.0f;
                                    {
                                        uint _14579 = 1176256512u;
                                        uint _14581 = 1176256512u;
                                        float3 rq_o = float3(_1022, _1025, _1028);
                                        float3 rq_d = float3(_999, _1008, _1003);
                                        float rq_tmax = asfloat(_14579);
                                        if ((0.0f < rq_tmax) && !any(isnan(rq_o)) && !any(isnan(rq_d)))
                                        {
                                            RayDesc rq_ray = { rq_o, 0.0f, rq_d, rq_tmax };
                                            RayQuery<RAY_FLAG_FORCE_NON_OPAQUE | RAY_FLAG_SKIP_PROCEDURAL_PRIMITIVES> rq;
                                            rq.TraceRayInline(scene1, RAY_FLAG_FORCE_NON_OPAQUE | RAY_FLAG_SKIP_PROCEDURAL_PRIMITIVES, 255u, rq_ray);
                                            while (rq.Proceed())
                                            {
                                                // The title's stop (console 0x6294, v_cmp_le_u32 s66, v32; s66 = cb +0x1AC, _1177): a lane whose count has
                                                // reached the cap leaves the walk with its committed state.
                                                if (_1177 <= rq3_n)
                                                {
                                                    rq.Abort();
                                                    break;
                                                }
                                                rq3_n += 1u;
                                                float rq_ct = rq.CandidateTriangleRayT();
                                                // The walk takes a candidate only in [0, the committed t); the query may offer one at it.
                                                float rq_ctmax = (rq.CommittedStatus() == COMMITTED_TRIANGLE_HIT) ? rq.CommittedRayT() : rq_tmax;
                                                if (!((0.0f <= rq_ct) && (rq_ct < rq_ctmax)))
                                                {
                                                    continue;
                                                }
                                                if (rq.CandidateTriangleFrontFace())
                                                {
                                                    // The walk's min, as the translation computes it.
                                                    uint rq_or = _14581 | asuint(rq_ct);
                                                    _14581 = asuint(((rq_or & 2147483647u) == 0u) ? asfloat(rq_or) : min(asfloat(_14581), rq_ct));
                                                }
                                                else
                                                {
                                                    rq.CommitNonOpaqueTriangleHit();
                                                }
                                            }
                                            if (rq.CommittedStatus() == COMMITTED_TRIANGLE_HIT)
                                            {
                                                rq3_hit = true;
                                                rq3_t = rq.CommittedRayT();
                                            }
                                        }
                                        // At X: the committed t or t max, the nearest front t, the iteration count (the loop's), the triangle pointer
                                        // (1 on a hit); the translator's cap flag as it came in.
                                        _17251 = rq3_hit ? asuint(rq3_t) : _14579;
                                        _17252 = _14581;
                                        _17253 = rq3_n;
                                        _17254 = rq3_hit ? 1u : 0u;
                                        _20767 = _20764;
                                        _19890 = true;
                                    }
                                    uint _20050;
                                    uint _20053;
                                    uint _20056;
                                    uint _20059;
                                    uint _20062;
                                    bool _20796;
                                    if (_19890)
                                    {
                                        bool _17256 = _1177 <= _17253;
                                        bool _17261 = 0u != ((0u != _17254) ? ((4u > (4u & _17254)) ? 1u : 2u) : 0u);
                                        uint _17312;
                                        if (_17256 ? false : (!_17261))
                                        {
                                            _17312 = 0u;
                                        }
                                        else
                                        {
                                            uint _17268 = asuint(asfloat(table_lists.Load<uint>((_749 >> 2u) * 4 + 0)));
                                            bool _17270 = (_17268 >> 31u) != 0u;
                                            uint _17274 = min((_17270 ? HEAP_VIEW_SLOT : _17268), NULL_SLOT);
                                            uint _17279 = min(((_17270 ? (_17268 << 4u) : 0u) + 720u), 2147483584u) >> 2u;
                                            float2 _17286 = asfloat(uint2(heap_ByteAddressBuffer(_17274).Load<uint>(_17279 * 4 + 0), heap_ByteAddressBuffer(_17274).Load<uint>((_17279 + 1u) * 4 + 0)));
                                            float _17287 = _17286.x;
                                            precise float _17289 = _17287 + _13093;
                                            precise float _17290 = _13093 - _17287;
                                            float _17291 = asfloat(_17252);
                                            bool _17292 = _17289 > _17291;
                                            float _17293 = asfloat(_17251);
                                            bool _17294 = _17290 < _17293;
                                            bool _17296 = _17292 ? (!_17294) : true;
                                            bool _17298 = _17256 ? _17296 : (_17261 && _17296);
                                            precise float _17299 = _13093 - _17286.y;
                                            bool _17305 = (_17293 < _17291) && (_17293 >= asfloat(_17298 ? asuint(_17299) : 4294967295u));
                                            bool _17307 = _17292 ? (_17294 ? false : _17305) : _17305;
                                            _17312 = _17298 ? ((_17256 ? _17307 : (_17261 && _17307)) ? 4294967295u : 0u) : 4294967295u;
                                        }
                                        _20050 = _17251;
                                        _20053 = _14009;
                                        _20056 = _14010;
                                        _20059 = uint(4294967295u == _17312);
                                        _20062 = 0u;
                                        _20796 = true;
                                    }
                                    else
                                    {
                                        _20050 = _766;
                                        _20053 = _766;
                                        _20056 = _766;
                                        _20059 = _766;
                                        _20062 = _766;
                                        _20796 = false;
                                    }
                                    _20051 = _20050;
                                    _20054 = _20053;
                                    _20057 = _20056;
                                    _20060 = _20059;
                                    _20063 = _20062;
                                    _20768 = _20767;
                                    _20797 = _20796;
                                }
                                _20052 = _20051;
                                _20055 = _20054;
                                _20058 = _20057;
                                _20061 = _20060;
                                _20064 = _20063;
                                _20769 = _20768;
                                _20798 = _20797;
                            }
                            else
                            {
                                _20052 = _766;
                                _20055 = _766;
                                _20058 = _766;
                                _20061 = _766;
                                _20064 = _766;
                                _20769 = _20764;
                                _20798 = false;
                            }
                            _17317 = _20052;
                            _17318 = _20055;
                            _17319 = _20058;
                            _17320 = _20061;
                            _17321 = _20064;
                            _20770 = _20769;
                            _19886 = _20798;
                        }
                        else
                        {
                            _17317 = _833;
                            _17318 = 65535u;
                            _17319 = 65535u;
                            _17320 = 0u;
                            _17321 = _12360;
                            _20770 = _20763;
                            _19886 = true;
                        }
                        uint _20032;
                        uint _20034;
                        uint _20036;
                        uint _20038;
                        uint _20040;
                        uint _20042;
                        uint _20044;
                        uint _20046;
                        bool _20795;
                        if (_19886)
                        {
                            uint _20031;
                            uint _20033;
                            uint _20035;
                            uint _20037;
                            uint _20039;
                            uint _20041;
                            uint _20043;
                            uint _20045;
                            if (_175)
                            {
                                uint _17323 = (16383u & _12354) * 116u;
                                uint _17324 = _17323 + 4u;
                                uint _17329 = asuint(asfloat(table_lists.Load<uint>((_1182 >> 2u) * 4 + 0)));
                                uint _17337 = asuint(asfloat(view_shifts.Load<uint>((min((min(_17329, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                                uint _17338 = _17324 + _17337;
                                uint _17341 = min(_17329, NULL_SLOT);
                                uint _17348 = asuint(asfloat(heap_ByteAddressBuffer(_17341).Load<uint>((min(((_17338 < _17337) ? _17324 : _17338), 2147483584u) >> 2u) * 4 + 0)));
                                uint _17889;
                                uint _17890;
                                uint _17891;
                                if (0u == (304u & _17348))
                                {
                                    uint _17352 = _17323 + 20u;
                                    uint _17357 = asuint(asfloat(table_lists.Load<uint>((_1182 >> 2u) * 4 + 0)));
                                    uint _17365 = asuint(asfloat(view_shifts.Load<uint>((min((min(_17357, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                                    uint _17366 = _17352 + _17365;
                                    uint _17369 = min(_17357, NULL_SLOT);
                                    uint _17376 = asuint(asfloat(heap_ByteAddressBuffer(_17369).Load<uint>((min(((_17366 < _17365) ? _17352 : _17366), 2147483584u) >> 2u) * 4 + 0)));
                                    uint _17377 = _17323 + 88u;
                                    uint _17379 = _17377 + _17365;
                                    uint _17387 = asuint(asfloat(heap_ByteAddressBuffer(_17369).Load<uint>((min(((_17379 < _17365) ? _17377 : _17379), 2147483584u) >> 2u) * 4 + 0)));
                                    bool _17389 = 0u != _17376;
                                    uint _17393 = _17387 >> 9u;
                                    uint _17394 = _17387 >> 18u;
                                    float _17397 = float(510u & _17387);
                                    float _17405 = float(510u & _17393);
                                    float _17408 = float(510u & _17394);
                                    float _17409 = exp2(float(int((_17387 >> 27u) - 24u)));
                                    float _17411 = asfloat((1u == (1u & _17387)) ? 3212836864u : 1065353216u);
                                    precise float _17412 = _17411 * _17397;
                                    float _17416 = ((_17411 == 0.0f) || (_17397 == 0.0f)) ? 0.0f : _17412;
                                    float _17419 = asfloat((1u == (1u & _17393)) ? 3212836864u : 1065353216u);
                                    precise float _17420 = _17419 * _17405;
                                    float _17424 = ((_17419 == 0.0f) || (_17405 == 0.0f)) ? 0.0f : _17420;
                                    bool _17426 = 0u == (8u & _17348);
                                    precise float _17427 = _17416 * _17409;
                                    bool _17429 = _17409 == 0.0f;
                                    precise float _17433 = _17424 * _17409;
                                    float _17438 = asfloat((1u == (1u & _17394)) ? 3212836864u : 1065353216u);
                                    precise float _17439 = _17438 * _17408;
                                    float _17443 = ((_17438 == 0.0f) || (_17408 == 0.0f)) ? 0.0f : _17439;
                                    precise float _17445 = _17443 * _17409;
                                    uint _20047;
                                    uint _20048;
                                    uint _20049;
                                    if (_17389 ? (!_17426) : true)
                                    {
                                        _20047 = asuint(((_17443 == 0.0f) || _17429) ? 0.0f : _17445);
                                        _20048 = asuint(((_17424 == 0.0f) || _17429) ? 0.0f : _17433);
                                        _20049 = asuint(((_17416 == 0.0f) || _17429) ? 0.0f : _17427);
                                    }
                                    else
                                    {
                                        uint _17452 = _17323 + 12u;
                                        uint _17457 = asuint(asfloat(table_lists.Load<uint>((_1182 >> 2u) * 4 + 0)));
                                        uint _17465 = asuint(asfloat(view_shifts.Load<uint>((min((min(_17457, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                                        uint _17466 = _17452 + _17465;
                                        uint _17469 = min(_17457, NULL_SLOT);
                                        uint _17477 = _17323 + 24u;
                                        uint _17478 = _17477 + _17465;
                                        uint _17486 = asuint(asfloat(heap_ByteAddressBuffer(_17469).Load<uint>((min(((_17478 < _17465) ? _17477 : _17478), 2147483584u) >> 2u) * 4 + 0)));
                                        uint _17487 = _17323 + 28u;
                                        uint _17488 = _17487 + _17465;
                                        uint _17492 = min(((_17488 < _17465) ? _17487 : _17488), 2147483584u) >> 2u;
                                        float2 _17499 = asfloat(uint2(heap_ByteAddressBuffer(_17469).Load<uint>(_17492 * 4 + 0), heap_ByteAddressBuffer(_17469).Load<uint>((_17492 + 1u) * 4 + 0)));
                                        uint _17501 = asuint(_17499.x);
                                        uint _17503 = asuint(_17499.y);
                                        float _17504 = asfloat(_12359);
                                        precise float _17505 = 1.0f - _17504;
                                        float _17506 = asfloat(_12353);
                                        precise float _17507 = _17505 - _17506;
                                        uint _17508 = asuint(asfloat(heap_ByteAddressBuffer(_17469).Load<uint>((min(((_17466 < _17465) ? _17452 : _17466), 2147483584u) >> 2u) * 4 + 0))) << 5u;
                                        bool _17509 = int(0u) > int(_17486);
                                        uint _17664;
                                        uint _17665;
                                        uint _17666;
                                        uint _17667;
                                        if (_17509)
                                        {
                                            uint _17511 = min((_17508 >> 5u), TITLE_LIMIT);
                                            uint _17512 = min(_17511, NULL_SLOT);
                                            uint _17516 = min((min(_17511, 2097151u) << 2u), 2147483584u);
                                            uint _17523 = min(asuint(asfloat(view_shifts.Load<uint>((_17516 >> 2u) * 4 + 0))), 2147483584u) >> 2u;
                                            float2 _17530 = asfloat(uint2(heap_ByteAddressBuffer(NonUniformResourceIndex(_17512)).Load<uint>(_17523 * 4 + 0), heap_ByteAddressBuffer(NonUniformResourceIndex(_17512)).Load<uint>((_17523 + 1u) * 4 + 0)));
                                            uint _17537 = ((asuint(_17530.x) << 4u) & 2097136u) | 12u;
                                            uint _17539 = (_12355 << 2u) + _17537;
                                            uint _17544 = asuint(asfloat(view_shifts.Load<uint>((_17516 >> 2u) * 4 + 0)));
                                            uint _17545 = _17539 + _17544;
                                            uint _17553 = asuint(asfloat(heap_ByteAddressBuffer(NonUniformResourceIndex(_17512)).Load<uint>((min(((_17545 < _17544) ? _17539 : _17545), 2147483584u) >> 2u) * 4 + 0)));
                                            uint _17560 = asuint(asfloat(view_shifts.Load<uint>((_17516 >> 2u) * 4 + 0)));
                                            uint _17561 = 12u + (32752u & (_17553 >> 17u));
                                            uint _17562 = _17561 + _17560;
                                            uint _17566 = min(((_17562 < _17560) ? _17561 : _17562), 2147483584u) >> 2u;
                                            float2 _17573 = asfloat(uint2(heap_ByteAddressBuffer(NonUniformResourceIndex(_17512)).Load<uint>(_17566 * 4 + 0), heap_ByteAddressBuffer(NonUniformResourceIndex(_17512)).Load<uint>((_17566 + 1u) * 4 + 0)));
                                            uint _17587 = (_17537 + (asuint(_17530.y) << 2u)) + ((((asuint(_17573.x) << 2u) & 65536u) | (65535u & asuint(_17573.y))) << 1u);
                                            uint _17588 = _17587 + (254u & (_17553 << 1u));
                                            uint _17589 = 2147483644u & _17588;
                                            uint _17594 = asuint(asfloat(view_shifts.Load<uint>((_17516 >> 2u) * 4 + 0)));
                                            uint _17595 = _17589 + _17594;
                                            uint _17603 = asuint(asfloat(heap_ByteAddressBuffer(NonUniformResourceIndex(_17512)).Load<uint>((min(((_17595 < _17594) ? _17589 : _17595), 2147483584u) >> 2u) * 4 + 0)));
                                            uint _17610 = _17587 + (254u & (_17553 >> 6u));
                                            uint _17615 = 2147483644u & _17610;
                                            uint _17620 = asuint(asfloat(view_shifts.Load<uint>((_17516 >> 2u) * 4 + 0)));
                                            uint _17621 = _17615 + _17620;
                                            uint _17629 = asuint(asfloat(heap_ByteAddressBuffer(NonUniformResourceIndex(_17512)).Load<uint>((min(((_17621 < _17620) ? _17615 : _17621), 2147483584u) >> 2u) * 4 + 0)));
                                            uint _17636 = _17587 + (254u & (_17553 >> 13u));
                                            uint _17638 = 2147483644u & _17636;
                                            uint _17646 = asuint(asfloat(view_shifts.Load<uint>((_17516 >> 2u) * 4 + 0)));
                                            uint _17647 = _17638 + _17646;
                                            uint _17655 = asuint(asfloat(heap_ByteAddressBuffer(NonUniformResourceIndex(_17512)).Load<uint>((min(((_17647 < _17646) ? _17638 : _17647), 2147483584u) >> 2u) * 4 + 0)));
                                            uint _17659 = 1u & (_17636 >> 1u);
                                            _17664 = _17659;
                                            _17665 = (_17389 && (_17426 && (1u == (1u & (_17588 >> 1u))))) ? (_17603 >> 16u) : (65535u & _17603);
                                            _17666 = (_17389 && (_17426 && (1u == _17659))) ? (_17655 >> 16u) : (65535u & _17655);
                                            _17667 = (_17389 && (_17426 && (1u == (1u & (_17610 >> 1u))))) ? (_17629 >> 16u) : (65535u & _17629);
                                        }
                                        else
                                        {
                                            _17664 = _17508;
                                            _17665 = _17486;
                                            _17666 = asuint(_17443);
                                            _17667 = asuint(_17409);
                                        }
                                        uint _17691;
                                        uint _17692;
                                        uint _17693;
                                        if (_17509)
                                        {
                                            _17691 = _17665;
                                            _17692 = _17666;
                                            _17693 = _17667;
                                        }
                                        else
                                        {
                                            uint _17671 = (2147483647u & _17665) + ((_12355 << 1u) + _12355);
                                            uint _17674 = min(min((_17664 >> 5u), TITLE_LIMIT), NULL_SLOT);
                                            _17691 = asuint(heap_Buffer_float4(NonUniformResourceIndex(_17674)).Load(min(_17671, 134217727u)).x);
                                            _17692 = asuint(heap_Buffer_float4(NonUniformResourceIndex(_17674)).Load(min((2u + _17671), 134217727u)).x);
                                            _17693 = asuint(heap_Buffer_float4(NonUniformResourceIndex(_17674)).Load(min((1u + _17671), 134217727u)).x);
                                        }
                                        uint _17700 = min(min(((_17376 << 5u) >> 5u), TITLE_LIMIT), NULL_SLOT);
                                        uint _17706 = asuint(heap_Buffer_float4(NonUniformResourceIndex(_17700)).Load(min((1u + ((_17691 + _17501) * _17503)), 134217727u)).x);
                                        uint _17709 = _17706 >> 9u;
                                        uint _17710 = _17706 >> 18u;
                                        float _17720 = float(510u & _17706);
                                        float _17724 = exp2(float(int((_17706 >> 27u) - 24u)));
                                        float _17726 = float(510u & _17709);
                                        float _17727 = float(510u & _17710);
                                        precise float _17729 = _17724 * _17507;
                                        float _17733 = ((_17724 == 0.0f) || (_17507 == 0.0f)) ? 0.0f : _17729;
                                        precise float _17739 = _17733 * _17720;
                                        bool _17740 = _17733 == 0.0f;
                                        float _17743 = (_17740 || (_17720 == 0.0f)) ? 0.0f : _17739;
                                        precise float _17744 = _17733 * _17726;
                                        float _17747 = (_17740 || (_17726 == 0.0f)) ? 0.0f : _17744;
                                        precise float _17751 = _17733 * _17727;
                                        float _17754 = (_17740 || (_17727 == 0.0f)) ? 0.0f : _17751;
                                        float _17755 = asfloat((_17389 && (_17426 && (1u == (1u & _17706)))) ? 3212836864u : 1065353216u);
                                        precise float _17756 = _17743 * _17755;
                                        float _17761 = asfloat((_17389 && (_17426 && (1u == (1u & _17709)))) ? 3212836864u : 1065353216u);
                                        precise float _17762 = _17747 * _17761;
                                        float _17767 = asfloat((_17389 && (_17426 && (1u == (1u & _17710)))) ? 3212836864u : 1065353216u);
                                        precise float _17768 = _17754 * _17767;
                                        uint _17776 = asuint(heap_Buffer_float4(NonUniformResourceIndex(_17700)).Load(min((1u + ((_17693 + _17501) * _17503)), 134217727u)).x);
                                        uint _17779 = _17776 >> 18u;
                                        uint _17780 = _17776 >> 9u;
                                        float _17794 = exp2(float(int((_17776 >> 27u) - 24u)));
                                        float _17796 = float(510u & _17780);
                                        float _17797 = float(510u & _17779);
                                        float _17798 = float(510u & _17776);
                                        precise float _17804 = _17794 * _17504;
                                        float _17808 = ((_17794 == 0.0f) || (_17504 == 0.0f)) ? 0.0f : _17804;
                                        precise float _17812 = _17808 * _17796;
                                        bool _17813 = _17808 == 0.0f;
                                        precise float _17817 = _17808 * _17798;
                                        precise float _17821 = _17808 * _17797;
                                        uint _17834 = asuint(heap_Buffer_float4(NonUniformResourceIndex(_17700)).Load(min((1u + ((_17692 + _17501) * _17503)), 134217727u)).x);
                                        uint _17837 = _17834 >> 9u;
                                        uint _17838 = _17834 >> 18u;
                                        float _17841 = float(510u & _17834);
                                        float _17848 = float(510u & _17837);
                                        float _17852 = exp2(float(int((_17834 >> 27u) - 24u)));
                                        float _17854 = float(510u & _17838);
                                        precise float _17859 = _17852 * _17506;
                                        float _17863 = ((_17852 == 0.0f) || (_17506 == 0.0f)) ? 0.0f : _17859;
                                        precise float _17867 = _17863 * _17841;
                                        bool _17868 = _17863 == 0.0f;
                                        precise float _17872 = _17863 * _17848;
                                        precise float _17876 = _17863 * _17854;
                                        _20047 = asuint(mad((_17868 || (_17854 == 0.0f)) ? 0.0f : _17876, asfloat((_17389 && (_17426 && (1u == (1u & _17838)))) ? 3212836864u : 1065353216u), mad((_17813 || (_17797 == 0.0f)) ? 0.0f : _17821, asfloat((_17389 && (_17426 && (1u == (1u & _17779)))) ? 3212836864u : 1065353216u), ((_17754 == 0.0f) || (_17767 == 0.0f)) ? 0.0f : _17768)));
                                        _20048 = asuint(mad((_17868 || (_17848 == 0.0f)) ? 0.0f : _17872, asfloat((_17389 && (_17426 && (1u == (1u & _17837)))) ? 3212836864u : 1065353216u), mad((_17813 || (_17796 == 0.0f)) ? 0.0f : _17812, asfloat((_17389 && (_17426 && (1u == (1u & _17780)))) ? 3212836864u : 1065353216u), ((_17747 == 0.0f) || (_17761 == 0.0f)) ? 0.0f : _17762)));
                                        _20049 = asuint(mad((_17868 || (_17841 == 0.0f)) ? 0.0f : _17867, asfloat((_17389 && (_17426 && (1u == (1u & _17834)))) ? 3212836864u : 1065353216u), mad((_17813 || (_17798 == 0.0f)) ? 0.0f : _17817, asfloat((_17389 && (_17426 && (1u == (1u & _17776)))) ? 3212836864u : 1065353216u), ((_17743 == 0.0f) || (_17755 == 0.0f)) ? 0.0f : _17756)));
                                    }
                                    _17889 = _20047;
                                    _17890 = _20048;
                                    _17891 = _20049;
                                }
                                else
                                {
                                    _17889 = 0u;
                                    _17890 = 0u;
                                    _17891 = 0u;
                                }
                                uint _17892 = 2147483647u & _17891;
                                uint _17893 = 2147483647u & _17890;
                                uint _17894 = 2147483647u & _17889;
                                float _17910 = asfloat(_17892);
                                float _17911 = min(_17910, 0.0f);
                                float _17919 = ((_17892 & 2147483647u) > 2139095040u) ? min(_17911, 65408.0f) : max(_17911, min(max(_17910, 0.0f), 65408.0f));
                                uint _17920 = asuint(_17919);
                                float _17921 = asfloat(_17893);
                                float _17922 = min(_17921, 0.0f);
                                float _17929 = ((_17893 & 2147483647u) > 2139095040u) ? min(_17922, 65408.0f) : max(_17922, min(max(_17921, 0.0f), 65408.0f));
                                uint _17930 = asuint(_17929);
                                float _17931 = asfloat(_17894);
                                float _17932 = min(_17931, 0.0f);
                                float _17939 = ((_17894 & 2147483647u) > 2139095040u) ? min(_17932, 65408.0f) : max(_17932, min(max(_17931, 0.0f), 65408.0f));
                                uint _17940 = asuint(_17939);
                                float _17952 = (((931135488u | _17920) & 2147483647u) == 0u) ? asfloat(931135488u & _17920) : max(1.52587890625e-05f, _17919);
                                uint _17954 = asuint(_17952);
                                float _17960 = (((_17954 | _17930) & 2147483647u) == 0u) ? asfloat(_17954 & _17930) : max(_17952, _17929);
                                uint _17961 = asuint(_17960);
                                uint _17979 = 2139095040u & (125845504u + asuint((((_17961 | _17940) & 2147483647u) == 0u) ? asfloat(_17961 & _17940) : max(_17960, _17939)));
                                float _17980 = asfloat(_17979);
                                precise float _17981 = _17980 + _17929;
                                precise float _17983 = _17980 + _17939;
                                precise float _17987 = _17980 + _17919;
                                heap_RWTexture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((min((((_172 + 512u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0))), NULL_SLOT))[uint2(_428, _430)] = asfloat((((((0.0f <= asfloat(_17890)) ? 0u : 512u) | uint(!(0.0f <= asfloat(_17891)))) | ((0.0f <= asfloat(_17889)) ? 0u : 262144u)) | (510u & asuint(_17987))) | (4294704128u & (((asuint(_17983) << 18u) | ((_17979 << 4u) + 268435456u)) | (asuint(_17981) << 9u)))).xxxx;
                                _20031 = _17979;
                                _20033 = _17318;
                                _20035 = _17319;
                                _20037 = _17320;
                                _20039 = _13185;
                                _20041 = _13182;
                                _20043 = _13788;
                                _20045 = _17321;
                            }
                            else
                            {
                                _20031 = _17317;
                                _20033 = _17318;
                                _20035 = _17319;
                                _20037 = _17320;
                                _20039 = _13185;
                                _20041 = _13182;
                                _20043 = _13788;
                                _20045 = _17321;
                            }
                            _20032 = _20031;
                            _20034 = _20033;
                            _20036 = _20035;
                            _20038 = _20037;
                            _20040 = _20039;
                            _20042 = _20041;
                            _20044 = _20043;
                            _20046 = _20045;
                            _20795 = true;
                        }
                        else
                        {
                            _20032 = _766;
                            _20034 = _766;
                            _20036 = _766;
                            _20038 = _766;
                            _20040 = _766;
                            _20042 = _766;
                            _20044 = _766;
                            _20046 = _766;
                            _20795 = false;
                        }
                        _18066 = _20032;
                        _18067 = _20034;
                        _18068 = _20036;
                        _18069 = _20038;
                        _18070 = _20040;
                        _18071 = _20042;
                        _18072 = _20044;
                        _18073 = _20046;
                        _20771 = _20770;
                        _19884 = _20795;
                    }
                    uint _20014;
                    uint _20019;
                    if (_19884)
                    {
                        uint _18084 = min(asuint(asfloat(table_lists.Load<uint>((min((((_172 + 544u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0))), NULL_SLOT);
                        heap_RWTexture2D_float4(_18084)[uint2(_428, _430)] = float4(asfloat(_12974), heap_RWTexture2D_float4(_18084)[uint2(_428, _430)].xxxx.yzw).x;
                        uint _18151;
                        if (_175)
                        {
                            uint _18137 = asuint(asfloat(table_lists.Load<uint>((_749 >> 2u) * 4 + 0)));
                            bool _18139 = (_18137 >> 31u) != 0u;
                            uint _18143 = min((_18139 ? HEAP_VIEW_SLOT : _18137), NULL_SLOT);
                            _18151 = asuint(asfloat(heap_ByteAddressBuffer(_18143).Load<uint>((min((_18139 ? (_18137 << 4u) : 0u), 2147483584u) >> 2u) * 4 + 0)));
                        }
                        else
                        {
                            uint _20030;
                            if (_796)
                            {
                                uint _18118 = asuint(asfloat(table_lists.Load<uint>((_749 >> 2u) * 4 + 0)));
                                bool _18120 = (_18118 >> 31u) != 0u;
                                uint _18124 = min((_18120 ? HEAP_VIEW_SLOT : _18118), NULL_SLOT);
                                _20030 = asuint(asfloat(heap_ByteAddressBuffer(_18124).Load<uint>((min(((_18120 ? (_18118 << 4u) : 0u) + 16u), 2147483584u) >> 2u) * 4 + 0)));
                            }
                            else
                            {
                                uint _18099 = asuint(asfloat(table_lists.Load<uint>((_749 >> 2u) * 4 + 0)));
                                bool _18101 = (_18099 >> 31u) != 0u;
                                uint _18105 = min((_18101 ? HEAP_VIEW_SLOT : _18099), NULL_SLOT);
                                _20030 = asuint(asfloat(heap_ByteAddressBuffer(_18105).Load<uint>((min(((_18101 ? (_18099 << 4u) : 0u) + 32u), 2147483584u) >> 2u) * 4 + 0)));
                            }
                            _18151 = _20030;
                        }
                        uint _18156 = min((((_172 + 480u) >> 5u) << 2u), 2147483584u);
                        float _18160 = mad(asfloat(_18151), float(_430), float(_428));
                        precise float _18161 = 3.0f * _18160;
                        uint _18165 = uint((_18160 == 0.0f) ? 0.0f : _18161);
                        bool _18166 = 0u == _18072;
                        uint _18293;
                        uint _18294;
                        uint _18295;
                        if (_18166)
                        {
                            float _18167 = asfloat(_12359);
                            precise float _18168 = 2047.0f * _18167;
                            float _18172 = asfloat(_12353);
                            precise float _18173 = 2047.0f * _18172;
                            uint _18179 = _12351 << 10u;
                            uint _18258 = 268433408u & (_12355 << 11u);
                            uint _18278 = min(asuint(asfloat(table_lists.Load<uint>((_18156 >> 2u) * 4 + 0))), NULL_SLOT);
                            heap_RWBuffer_float4(_18278)[min(_18165, 134217727u)] = asfloat((((uint((_18172 == 0.0f) ? 0.0f : _18173) << 16u) | (_12348 << 27u)) | ((0u != _18073) ? 32768u : 0u)) | (32767u & ((_18066 & 4294901760u) | (uint(asuint16(float16_t(asfloat(_12974)))) & 65535u)))).xxxx;
                            heap_RWBuffer_float4(_18278)[min((1u + _18165), 134217727u)] = asfloat(((130048u & _18179) | (_12352 << 17u)) | (1023u & _12349)).xxxx;
                            heap_RWBuffer_float4(_18278)[min((2u + _18165), 134217727u)] = asfloat((((((0u != _12357) ? 2147483648u : 0u) | ((0u != _12356) ? 1073741824u : 0u)) | uint((_18167 == 0.0f) ? 0.0f : _18168)) | _18258) | ((0u != _18069) ? 268435456u : 0u)).xxxx;
                            heap_RWBuffer_float4(min(asuint(asfloat(table_lists.Load<uint>((min((((_172 + 416u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0))), NULL_SLOT))[min(uint(_18160), 134217727u)] = asfloat(_12347).xxxx;
                            _18293 = _18179;
                            _18294 = _18258;
                            _18295 = _12347;
                        }
                        else
                        {
                            _18293 = _18070;
                            _18294 = _18071;
                            _18295 = _12348;
                        }
                        uint _18622;
                        uint _18623;
                        if (_18166)
                        {
                            _18622 = _18067;
                            _18623 = _18068;
                        }
                        else
                        {
                            uint _18588;
                            if (int(4294967295u) < int(_12347))
                            {
                                bool _18297 = 31u == _18295;
                                uint _18558;
                                if (_18297)
                                {
                                    uint _20029;
                                    if (1u == (1u & (_444 >> 26u)))
                                    {
                                        float _18298 = asfloat(_18293);
                                        float _18300 = asfloat(_18294);
                                        uint _20028;
                                        if (((-1.0f) != _18298) ? (!((-1.0f) != _18300)) : true)
                                        {
                                            _20028 = 3296329728u;
                                        }
                                        else
                                        {
                                            uint _18308 = asuint(asfloat(table_lists.Load<uint>((_710 >> 2u) * 4 + 0)));
                                            uint _18309 = min(_18308, NULL_SLOT);
                                            uint _18318 = asuint(asfloat(view_shifts.Load<uint>((min((min(_18308, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                                            uint _18319 = 68u + _18318;
                                            uint _18327 = 72u + _18318;
                                            uint _18339 = min((((_190 + 4224u) >> 5u) << 2u), 2147483584u);
                                            uint _18344 = asuint(asfloat(table_lists.Load<uint>((_18339 >> 2u) * 4 + 0)));
                                            bool _18346 = (_18344 >> 31u) != 0u;
                                            uint _18350 = min((_18346 ? HEAP_VIEW_SLOT : _18344), NULL_SLOT);
                                            precise float _18362 = asfloat(heap_ByteAddressBuffer(_18309).Load<uint>((min(((_18319 < _18318) ? 68u : _18319), 2147483584u) >> 2u) * 4 + 0)) * _18298;
                                            precise float _18363 = asfloat(heap_ByteAddressBuffer(_18309).Load<uint>((min(((_18327 < _18318) ? 72u : _18327), 2147483584u) >> 2u) * 4 + 0)) * _18300;
                                            uint _18364 = uint(_18362);
                                            uint _18365 = uint(_18363);
                                            uint _18387;
                                            if (asfloat(uint2(_766, heap_ByteAddressBuffer(_18350).Load<uint>(((min(((_18346 ? (_18344 << 4u) : 0u) + 2832u), 2147483584u) >> 2u) + 1u) * 4 + 0))).y == (-1.0f))
                                            {
                                                _18387 = 3296329728u;
                                            }
                                            else
                                            {
                                                uint _18371 = asuint(asfloat(table_lists.Load<uint>((_18339 >> 2u) * 4 + 0)));
                                                bool _18373 = (_18371 >> 31u) != 0u;
                                                uint _18377 = min((_18373 ? HEAP_VIEW_SLOT : _18371), NULL_SLOT);
                                                _18387 = asuint(asfloat(heap_ByteAddressBuffer(_18377).Load<uint>((min(((_18373 ? (_18371 << 4u) : 0u) + 2352u), 2147483584u) >> 2u) * 4 + 0)));
                                            }
                                            float4 _18415 = heap_Texture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((min((((_190 + 4000u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0))), NULL_SLOT)).Load(int3(uint2(_18364, _18365), 0u));
                                            float _18417 = _18415.x;
                                            float4 _18418 = heap_Texture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((min((((_190 + 2432u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0))), NULL_SLOT)).Load(int3(uint2(_18364, _18365), 0u));
                                            float _18420 = _18418.x;
                                            bool _18421 = 0.0f < _18417;
                                            bool _18422 = 0.0f < _18420;
                                            uint _20027;
                                            if (_18421 ? false : (!_18422))
                                            {
                                                _20027 = _18387;
                                            }
                                            else
                                            {
                                                bool _18425 = _18420 > _18417;
                                                bool _18426 = !_18425;
                                                uint _18459;
                                                if (_18421 ? _18426 : (_18422 ? _18426 : true))
                                                {
                                                    _18459 = _18387;
                                                }
                                                else
                                                {
                                                    uint _18438 = asuint(asfloat(table_lists.Load<uint>((min((((_190 + 896u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                                                    uint _18439 = min(_18438, NULL_SLOT);
                                                    uint _18448 = asuint(asfloat(view_shifts.Load<uint>((min((min(_18438, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                                                    uint _18449 = 880u + _18448;
                                                    _18459 = asuint(asfloat(heap_ByteAddressBuffer(_18439).Load<uint>((min(((_18449 < _18448) ? 880u : _18449), 2147483584u) >> 2u) * 4 + 0)));
                                                }
                                                uint _20026;
                                                if (_18421 ? _18425 : (_18422 ? _18425 : true))
                                                {
                                                    _20026 = _18459;
                                                }
                                                else
                                                {
                                                    uint _18466 = asuint(asfloat(table_lists.Load<uint>((_710 >> 2u) * 4 + 0)));
                                                    uint _18467 = min(_18466, NULL_SLOT);
                                                    uint _18476 = asuint(asfloat(view_shifts.Load<uint>((min((min(_18466, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                                                    uint _18477 = 8u + _18476;
                                                    float _18484 = asfloat(heap_ByteAddressBuffer(_18467).Load<uint>((min(((_18477 < _18476) ? 8u : _18477), 2147483584u) >> 2u) * 4 + 0));
                                                    uint _18485 = 12u + _18476;
                                                    uint _18493 = 40u + _18476;
                                                    uint _18501 = 44u + _18476;
                                                    uint _18509 = 48u + _18476;
                                                    uint _18525 = asuint(asfloat(table_lists.Load<uint>((min((((_172 + 640u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                                                    bool _18527 = (_18525 >> 31u) != 0u;
                                                    uint _18531 = min((_18527 ? HEAP_VIEW_SLOT : _18525), NULL_SLOT);
                                                    precise float _18543 = asfloat(heap_ByteAddressBuffer(_18467).Load<uint>((min(((_18485 < _18476) ? 12u : _18485), 2147483584u) >> 2u) * 4 + 0)) + 1.0f;
                                                    precise float _18544 = _18543 - _18417;
                                                    precise float _18546 = 1.0f / _18544;
                                                    precise float _18549 = _18484 * _18546;
                                                    precise float _18554 = (-0.0f) - asfloat(uint3(_766, _766, heap_ByteAddressBuffer(_18531).Load<uint>(((min(((_18527 ? (_18525 << 4u) : 0u) + 192u), 2147483584u) >> 2u) + 2u) * 4 + 0))).z;
                                                    _20026 = asuint(mad(((_18484 == 0.0f) || (_18546 == 0.0f)) ? 0.0f : _18549, mad(asfloat(heap_ByteAddressBuffer(_18467).Load<uint>((min(((_18493 < _18476) ? 40u : _18493), 2147483584u) >> 2u) * 4 + 0)), mad(_18298, 2.0f, -1.0f), mad(mad(_18300, -2.0f, 1.0f), asfloat(heap_ByteAddressBuffer(_18467).Load<uint>((min(((_18501 < _18476) ? 44u : _18501), 2147483584u) >> 2u) * 4 + 0)), asfloat(heap_ByteAddressBuffer(_18467).Load<uint>((min(((_18509 < _18476) ? 48u : _18509), 2147483584u) >> 2u) * 4 + 0)))), _18554));
                                                }
                                                _20027 = _20026;
                                            }
                                            _20028 = _20027;
                                        }
                                        _20029 = _20028;
                                    }
                                    else
                                    {
                                        _20029 = 3296329728u;
                                    }
                                    _18558 = _20029;
                                }
                                else
                                {
                                    _18558 = 3296329728u;
                                }
                                uint _20025;
                                if (_18297)
                                {
                                    _20025 = _18558;
                                }
                                else
                                {
                                    uint _18559 = _18295 * 4u;
                                    uint _18564 = asuint(asfloat(table_lists.Load<uint>((_12368 >> 2u) * 4 + 0)));
                                    uint _18572 = asuint(asfloat(view_shifts.Load<uint>((min((min(_18564, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                                    uint _18573 = _18559 + _18572;
                                    uint _18576 = min(_18564, NULL_SLOT);
                                    _20025 = asuint(spvUnpackHalf2x16(asuint(asfloat(heap_ByteAddressBuffer(_18576).Load<uint>((min(((_18573 < _18572) ? _18559 : _18573), 2147483584u) >> 2u) * 4 + 0))) & 65535u).x);
                                }
                                _18588 = _20025;
                            }
                            else
                            {
                                _18588 = 3296329728u;
                            }
                            uint _18593 = asuint(asfloat(table_lists.Load<uint>((_749 >> 2u) * 4 + 0)));
                            bool _18595 = (_18593 >> 31u) != 0u;
                            uint _18599 = min((_18595 ? HEAP_VIEW_SLOT : _18593), NULL_SLOT);
                            uint _18614 = min(asuint(asfloat(table_lists.Load<uint>((_18156 >> 2u) * 4 + 0))), NULL_SLOT);
                            heap_RWBuffer_float4(_18614)[min(_18165, 134217727u)] = asfloat(_18588).xxxx;
                            heap_RWBuffer_float4(_18614)[min((1u + _18165), 134217727u)] = 0.0f.xxxx;
                            _18622 = asuint(asfloat(heap_ByteAddressBuffer(_18599).Load<uint>((min(((_18595 ? (_18593 << 4u) : 0u) + 752u), 2147483584u) >> 2u) * 4 + 0)));
                            _18623 = 65535u;
                        }
                        uint _18627 = min((((_172 + 576u) >> 5u) << 2u), 2147483584u);
                        bool _18628 = 65535u == _18623;
                        uint _18642;
                        uint _18643;
                        if (_18628)
                        {
                            uint _20023;
                            if (65535u != _18622)
                            {
                                heap_RWTexture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((_18627 >> 2u) * 4 + 0))), NULL_SLOT))[uint2(_428, _430)] = asfloat(_18622).xxxx;
                                _20023 = _18622;
                            }
                            else
                            {
                                _20023 = 65535u;
                            }
                            _18642 = _20023;
                            _18643 = 65535u;
                        }
                        else
                        {
                            _18642 = _18622;
                            _18643 = _18623;
                        }
                        uint _20013;
                        uint _20018;
                        if (_18628)
                        {
                            _20013 = _18642;
                            _20018 = _18643;
                        }
                        else
                        {
                            heap_RWTexture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((_18627 >> 2u) * 4 + 0))), NULL_SLOT))[uint2(_428, _430)] = asfloat(32768u | _18643).xxxx;
                            _20013 = _18642;
                            _20018 = _18643;
                        }
                        _20014 = _20013;
                        _20019 = _20018;
                    }
                    else
                    {
                        _20014 = _766;
                        _20019 = _766;
                    }
                    _20015 = _20014;
                    _20020 = _20019;
                    _20772 = _20771;
                }
                else
                {
                    _20015 = _766;
                    _20020 = _766;
                    _20772 = _20763;
                }
                _20016 = _20015;
                _20021 = _20020;
                _19850 = _20772;
            }
            else
            {
                _20016 = _766;
                _20021 = _766;
                _19850 = _20761;
            }
            if (_19850)
            {
                return;
            }
            _20017 = _20016;
            _20022 = _20021;
        }
        _18656 = _20017;
        _18657 = _20022;
    }
    else
    {
        _18656 = 65535u;
        _18657 = 65535u;
    }
    uint _18662 = min((((_172 + 320u) >> 5u) << 2u), 2147483584u);
    uint _18666;
    uint _18663 = 0u;
    uint _18665 = 1u;
    bool _18667;
    for (;;)
    {
        _18667 = 0u != _18665;
        if (_18667)
        {
            uint _18668 = WaveReadLaneFirst(_18657);
            bool _18669 = 65535u != _18657;
            bool _18670 = _18668 == _18657;
            if (!(_18669 ? (!_18670) : true))
            {
                bool _18673 = _18669 && _18670;
                uint _18675 = WaveActiveSum(uint(_18673));
                if (firstbitlow(WaveActiveBallot(_18673).x) == countbits((WaveGetLaneIndex() >= 32u) ? 4294967295u : ((1u << (WaveGetLaneIndex() & 31u)) - 1u)))
                {
                    uint _18687 = _18668 * 4u;
                    uint _18692 = asuint(asfloat(table_lists.Load<uint>((_18662 >> 2u) * 4 + 0)));
                    uint _18700 = asuint(asfloat(view_shifts.Load<uint>((min((min(_18692, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                    uint _18701 = _18687 + _18700;
                    uint _18709;
                    heap_RWByteAddressBuffer(min(_18692, NULL_SLOT)).InterlockedAdd((min(((_18701 < _18700) ? _18687 : _18701), 2147483584u) >> 2u) * 4 + 0, _18675, _18709);
                }
            }
            _18666 = 1u ^ uint(_18670);
        }
        else
        {
            _18666 = 0u;
        }
        uint _18664 = _18663 + 1u;
        if ((countbits(WaveActiveBallot(0u != _18666).x) != 0u) && (_18664 < 4096u))
        {
            _18663 = _18664;
            _18665 = _18666;
            continue;
        }
        else
        {
            break;
        }
    }
    uint _18723 = min((((_172 + 448u) >> 5u) << 2u), 2147483584u);
    uint _18727;
    uint _18724 = 0u;
    uint _18726 = 1u;
    bool _18728;
    for (;;)
    {
        _18728 = 0u != _18726;
        if (_18728)
        {
            uint _18729 = WaveReadLaneFirst(_18656);
            bool _18730 = 65535u != _18656;
            bool _18731 = _18729 == _18656;
            if (!(_18730 ? (!_18731) : true))
            {
                bool _18734 = _18730 && _18731;
                uint _18736 = WaveActiveSum(uint(_18734));
                if (firstbitlow(WaveActiveBallot(_18734).x) == countbits((WaveGetLaneIndex() >= 32u) ? 4294967295u : ((1u << (WaveGetLaneIndex() & 31u)) - 1u)))
                {
                    uint _18748 = _18729 * 4u;
                    uint _18753 = asuint(asfloat(table_lists.Load<uint>((_18723 >> 2u) * 4 + 0)));
                    uint _18761 = asuint(asfloat(view_shifts.Load<uint>((min((min(_18753, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                    uint _18762 = _18748 + _18761;
                    uint _18770;
                    heap_RWByteAddressBuffer(min(_18753, NULL_SLOT)).InterlockedAdd((min(((_18762 < _18761) ? _18748 : _18762), 2147483584u) >> 2u) * 4 + 0, _18736, _18770);
                }
            }
            _18727 = 1u ^ uint(_18731);
        }
        else
        {
            _18727 = 0u;
        }
        uint _18725 = _18724 + 1u;
        if ((countbits(WaveActiveBallot(0u != _18727).x) != 0u) && (_18725 < 4096u))
        {
            _18724 = _18725;
            _18726 = _18727;
            continue;
        }
        else
        {
            break;
        }
    }
}

[WaveSize(32)]
[numthreads(32, 1, 1)]
void main(SPIRV_Cross_Input stage_input)
{
    gl_WorkGroupID = stage_input.gl_WorkGroupID;
    gl_LocalInvocationIndex = stage_input.gl_LocalInvocationIndex;
    comp_main();
}
