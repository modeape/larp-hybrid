// 08e50a381bf0a55d, compute: RaytraceVBuffer_RayBinning_ShaderBinning_Shared, the V-buffer of traced
// hits (32-bit node-test form, no far structure).
//
// The layer's translation of the console program, turned into HLSL with its walks of the console's
// ray-tracing structure left in (dxil-spirv, then SPIRV-Cross),
// with its bindings restored as the translation makes them (README "Bindings": heap views through
// ResourceDescriptorHeap typed as the translation's handles, at the slots the translation reads from the
// table lists, t252 space1; user data b0 space0 20 dwords; [WaveSize(32)] [numthreads(32, 1, 1)]), and
// these changes, each marked where it is (after its binned-ray prologue the program is
// 0fa0a1fcb90a8d21's, converted the same way):
// - the three walks (sites 1-3) are host ray
//   queries of structure views 0 and 1, t248 and t249 space1 (08e50a381bf0a55d.compute.views). Each takes
//   the ray the code holds at the walk's entry: origin o + 0 d (sites 1, 2) or o (site 3), direction d
//   (_830, _826, _834), t min 0, t max 10000. The roots before them (header +48) are the constant 1; the
//   walks' group-shared stack is not declared.
//   - site 1 (path A, _189 == 2): view 0 (table at root parameter 1, dword 32; console +0x80).
//     RAY_FLAG_CULL_BACK_FACING_TRIANGLES (the console's cull multiplier 1), mask _800, 0xC5 on this path
//     (the console tests instance +48 & mask << 24). A non-opaque candidate in [0, the committed t) runs
//     the console's body (family A: the record R & 0x1000 / 0x800 / bit 9 / 0x3C000, the alpha test through
//     the record's UV buffer and texture) inside the Proceed() loop and commits where its decision _10671
//     is -1; the records it keeps (_8218, _8226, _8234, _8236, _8242, _8244, _8246 and the alpha counter
//     _8248) are carried from candidate to candidate. Opaque candidates commit as the walk's opaque path
//     does. After X the code reads: _10951 the committed t (10000 on a miss), _10950 the kind (0xFE front,
//     0xFF back; 0 on a miss), _10957/_10954 the barycentrics I/J, _10952/_10958 the triangle and instance
//     pointers (1 on a hit, 0 on a miss), the records (_10949, _10953, _10955, _10956, _10959-_10961) and the
//     iteration count _10948 (rq1_n); _10962 is walk state no code reads;
//   - site 2 (path B): the same view, flags, ray and t range; mask _800, 0xD5 on this path; the body is
//     family B (R & 0x200 / 0x800 / 0x3C000), decision _5074, records _2785, _2797, _2803, _2805, _2809,
//     _2811 and the counter _2813. After X: _5343 t, _5342 kind, _5344/_5347 I/J, _5346/_5350 the pointers,
//     the records (_5341, _5345, _5348, _5349, _5351, _5352), the count _5340 (rq2_n); _5353 is walk state;
//   - site 3: view 1 (dword 56; console +0xE0). RAY_FLAG_FORCE_NON_OPAQUE (the console's opacity is the
//     constant 2; its cull multiplier 0: no culling), mask 0xFF (the console tests instance +48 >
//     0xFFFFFF). Its inline body, for a candidate in [0, the committed t): a front face (kind 0xFE) is not
//     taken and lowers the nearest front t _14406; a back face commits. After X the code reads _17079 the
//     committed t, _17080 the front t, _17081 the count (rq3_n) and _17082 the triangle pointer (1 on a hit;
//     _17083 is walk state);
//     nothing reads structure memory after it;
// - in the bodies of sites 1 and 2 the wave's candidate instance (console s73, s79: the 32-bit form walks
//   the top level with the whole wave) is each lane's own candidate: its pointer (_6724, _1271) and the
//   candidate triangle pointer (_8229, _2794) are 1, and every read through the instance's address is the
//   candidate's field: instance +48 InstanceID, +52 contribution, +60 base 0, triangle +48
//   GeometryIndex << 8, +52/+56 PrimitiveIndex. The candidate's t, barycentrics and kind are the query's
//   (kind 0xFE for a front face);
// - in those bodies the UV buffer is read through the lane's own record +16 (_10204, _4376) and, in site 1,
//   the vertex stride from the lane's own UV buffer header +12 (_10230), not the first active lane's: on the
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
// - the title's stop: each walk counts its passes per lane (console v21 at sites 1 and 2, v31 at site 3: 0 at
//   E, one more at each top-level pass of the wave and at each of the lane's bottom-level node tests) and,
//   after each bottom-level node test, leaves the walk with its committed hit as it stands where the cap is
//   <= the count (`v_cmp_le_u32 s67, count`: site 1 0x1E4C, site 2 0x35B4, site 3 0x61B4; s67 = cb +0x1AC,
//   _1005, which the title sets to 0xFFFF). Each candidate loop counts per lane, one per candidate from 0
//   (rq1_n, rq2_n, rq3_n), and before a candidate's body ends the query (Abort()) and leaves where _1005 <=
//   the count, so a capped lane has run as many bodies as the cap, as on the console. The count is the walk's
//   count at X (_10948, _5340, _17081), which the code after tests against _1005 as the title does (0x3714,
//   0x3DD0, 0x6294: a capped lane takes the hit path); the all-ones flag the walk sets at the compare is read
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

static uint _591;
static bool _19957;

static const uint _138[1194] = { 1065353216u, 0u, 0u, 0u, 1065353216u, 0u, 0u, 0u, 1065353216u, 1065353216u, 0u, 0u, 0u, 1064076126u, 1053028117u, 0u, 3200511765u, 1064076126u, 1065353216u, 0u, 0u, 0u, 1060439283u, 1060439283u, 0u, 3207922931u, 1060439283u, 1065353216u, 0u, 0u, 0u, 1053028117u, 1064076126u, 0u, 3211559774u, 1053028117u, 1064076126u, 0u, 3200511765u, 0u, 1065353216u, 0u, 1053028117u, 0u, 1064076126u, 1064076126u, 1041626649u, 3199534323u, 0u, 1064076126u, 1053028117u, 1053028117u, 3199534323u, 1062896249u, 1064076126u, 1049267156u, 3196750804u, 0u, 1060439283u, 1060439283u, 1053028117u, 3207019892u, 1059536244u, 1064076126u, 1052050675u, 3189110297u, 0u, 1053028117u, 1064076126u, 1053028117u, 3210379897u, 1052050675u, 1060439283u, 0u, 3207922931u, 0u, 1065353216u, 0u, 1060439283u, 0u, 1060439283u, 1060439283u, 1049267156u, 3207019892u, 0u, 1064076126u, 1053028117u, 1060439283u, 3196750804u, 1059536244u, 1060439283u, 1056964607u, 3204448255u, 0u, 1060439283u, 1060439283u, 1060439283u, 3204448255u, 1056964607u, 1060439283u, 1059536244u, 3196750804u, 0u, 1053028117u, 1064076126u, 1060439283u, 3207019892u, 1049267156u, 1053028117u, 0u, 3211559774u, 0u, 1065353216u, 0u, 1064076126u, 0u, 1053028117u, 1053028117u, 1052050675u, 3210379897u, 0u, 1064076126u, 1053028117u, 1064076126u, 3189110297u, 1052050675u, 1053028117u, 1059536244u, 3207019892u, 0u, 1060439283u, 1060439283u, 1064076126u, 3196750804u, 1049267156u, 1053028117u, 1062896249u, 3199534323u, 0u, 1053028117u, 1064076126u, 1064076126u, 3199534323u, 1041626649u, 1064076126u, 1053028117u, 0u, 3200511765u, 1064076126u, 0u, 0u, 0u, 1065353216u, 1064076126u, 1052050675u, 1041626649u, 3200511765u, 1062896249u, 1052050675u, 0u, 3200511765u, 1064076126u, 1064076126u, 1049267156u, 1049267156u, 3200511765u, 1059536244u, 1059536244u, 0u, 3207922931u, 1060439283u, 1064076126u, 1041626649u, 1052050675u, 3200511765u, 1052050675u, 1062896249u, 0u, 3211559774u, 1053028117u, 1062896249u, 1053028117u, 3199534323u, 3199534323u, 1064076126u, 1041626649u, 1053028117u, 0u, 1064076126u, 1062896249u, 1056590556u, 3191375055u, 3199534323u, 1061956009u, 1056590557u, 1053028117u, 3199534323u, 1062896249u, 1062896249u, 1057310186u, 1017691456u, 3199534323u, 1057798906u, 1061273582u, 1053028117u, 3207019892u, 1059536244u, 1062896249u, 1056061568u, 1046445587u, 3199534323u, 1046445586u, 1063836489u, 1053028117u, 3210379897u, 1052050675u, 1059536244u, 1053028117u, 3207019892u, 3196750804u, 1064076126u, 1049267156u, 1060439283u, 0u, 1060439283u, 1059536244u, 1058701946u, 3203008998u, 3196750804u, 1061158911u, 1058701945u, 1060439283u, 3196750804u, 1059536244u, 1059536244u, 1060865944u, 3192123154u, 3196750804u, 1055687518u, 1062746425u, 1060439283u, 3204448255u, 1056964607u, 1059536244u, 1061158911u, 1037308876u, 3196750804u, 1037308878u, 1064633587u, 1060439283u, 3207019892u, 1049267156u, 1052050675u, 1053028117u, 3210379897u, 3189110297u, 1064076126u, 1052050675u, 1064076126u, 0u, 1053028117u, 1052050675u, 1059987764u, 3206832867u, 3189110297u, 1060626308u, 1059987764u, 1064076126u, 3189110297u, 1052050675u, 1052050675u, 1063241827u, 3198843166u, 3189110297u, 1053719272u, 1063730548u, 1064076126u, 3196750804u, 1049267156u, 1052050675u, 1064263151u, 1021081584u, 3189110297u, 1021081584u, 1065166190u, 1064076126u, 3199534323u, 1041626649u, 1060439283u, 1060439283u, 0u, 3207922931u, 1060439283u, 0u, 0u, 0u, 1065353216u, 1060439283u, 1059536244u, 1049267156u, 3207922931u, 1059536244u, 1049267156u, 0u, 3200511765u, 1064076126u, 1060439283u, 1056964607u, 1056964607u, 3207922931u, 1056964607u, 1056964607u, 0u, 3207922931u, 1060439283u, 1060439283u, 1049267156u, 1059536244u, 3207922931u, 1049267156u, 1059536244u, 0u, 3211559774u, 1053028117u, 1059536244u, 1060439283u, 3196750804u, 3207019892u, 1060439283u, 1049267156u, 1053028117u, 0u, 1064076126u, 1059536244u, 1061273582u, 1017691464u, 3207019892u, 1057798906u, 1057310186u, 1053028117u, 3199534323u, 1062896249u, 1059536244u, 1060174789u, 1050544244u, 3207019892u, 1050544244u, 1060174789u, 1053028117u, 3207019892u, 1059536244u, 1059536244u, 1057310186u, 1057798906u, 3207019892u, 1017691464u, 1061273582u, 1053028117u, 3210379897u, 1052050675u, 1056964607u, 1060439283u, 3204448255u, 3204448255u, 1060439283u, 1056964607u, 1060439283u, 0u, 1060439283u, 1056964607u, 1062746425u, 3192123154u, 3204448255u, 1055687518u, 1060865944u, 1060439283u, 3196750804u, 1059536244u, 1056964607u, 1062896248u, 1041626650u, 3204448255u, 1041626650u, 1062896248u, 1060439283u, 3204448255u, 1056964607u, 1056964607u, 1060865944u, 1055687518u, 3204448255u, 3192123154u, 1062746425u, 1060439283u, 3207019892u, 1049267156u, 1049267156u, 1060439283u, 3207019892u, 3196750804u, 1060439283u, 1059536244u, 1064076126u, 0u, 1053028117u, 1049267156u, 1063730548u, 3198843166u, 3196750804u, 1053719272u, 1063241827u, 1064076126u, 3189110297u, 1052050675u, 1049267156u, 1064714670u, 1025238288u, 3196750804u, 1025238288u, 1064714670u, 1064076126u, 3196750804u, 1049267156u, 1049267156u, 1063241827u, 1053719272u, 3196750804u, 3198843166u, 1063730548u, 1064076126u, 3199534323u, 1041626649u, 1053028117u, 1064076126u, 0u, 3211559774u, 1053028117u, 0u, 0u, 0u, 1065353216u, 1053028117u, 1062896249u, 1052050675u, 3211559774u, 1052050675u, 1041626649u, 0u, 3200511765u, 1064076126u, 1053028117u, 1059536244u, 1059536244u, 3211559774u, 1049267156u, 1049267156u, 0u, 3207922931u, 1060439283u, 1053028117u, 1052050675u, 1062896249u, 3211559774u, 1041626649u, 1052050675u, 0u, 3211559774u, 1053028117u, 1052050675u, 1064076126u, 3189110297u, 3210379897u, 1053028117u, 1052050675u, 1053028117u, 0u, 1064076126u, 1052050675u, 1063836489u, 1046445586u, 3210379897u, 1046445587u, 1056061568u, 1053028117u, 3199534323u, 1062896249u, 1052050675u, 1061273582u, 1057798906u, 3210379897u, 1017691456u, 1057310186u, 1053028117u, 3207019892u, 1059536244u, 1052050675u, 1056590557u, 1061956009u, 3210379897u, 3191375055u, 1056590556u, 1053028117u, 3210379897u, 1052050675u, 1049267156u, 1064076126u, 3196750804u, 3207019892u, 1053028117u, 1059536244u, 1060439283u, 0u, 1060439283u, 1049267156u, 1064633587u, 1037308878u, 3207019892u, 1037308876u, 1061158911u, 1060439283u, 3196750804u, 1059536244u, 1049267156u, 1062746425u, 1055687518u, 3207019892u, 3192123154u, 1060865944u, 1060439283u, 3204448255u, 1056964607u, 1049267156u, 1058701945u, 1061158911u, 3207019892u, 3203008998u, 1058701946u, 1060439283u, 3207019892u, 1049267156u, 1041626649u, 1064076126u, 3199534323u, 3199534323u, 1053028117u, 1062896249u, 1064076126u, 0u, 1053028117u, 1041626649u, 1065166190u, 1021081584u, 3199534323u, 1021081584u, 1064263151u, 1064076126u, 3189110297u, 1052050675u, 1041626649u, 1063730548u, 1053719272u, 3199534323u, 3198843166u, 1063241827u, 1064076126u, 3196750804u, 1049267156u, 1041626649u, 1059987764u, 1060626308u, 3199534323u, 3206832867u, 1059987764u, 1064076126u, 3199534323u, 1041626649u, 1065353216u, 0u, 0u, 0u, 1065353216u, 0u, 0u, 0u, 1065353216u, 1065353216u, 0u, 0u, 0u, 1064076126u, 1053028117u, 0u, 3200511765u, 1064076126u, 1065353216u, 0u, 0u, 0u, 1060439283u, 1060439283u, 0u, 3207922931u, 1060439283u, 1065353216u, 0u, 0u, 0u, 1053028117u, 1064076126u, 0u, 3211559774u, 1053028117u, 1064076126u, 0u, 3200511765u, 0u, 1065353216u, 0u, 1053028117u, 0u, 1064076126u, 1064076126u, 1041626649u, 3199534323u, 0u, 1064076126u, 1053028117u, 1053028117u, 3199534323u, 1062896249u, 1064076126u, 1049267156u, 3196750804u, 0u, 1060439283u, 1060439283u, 1053028117u, 3207019892u, 1059536244u, 1064076126u, 1052050675u, 3189110297u, 0u, 1053028117u, 1064076126u, 1053028117u, 3210379897u, 1052050675u, 1060439283u, 0u, 3207922931u, 0u, 1065353216u, 0u, 1060439283u, 0u, 1060439283u, 1060439283u, 1049267156u, 3207019892u, 0u, 1064076126u, 1053028117u, 1060439283u, 3196750804u, 1059536244u, 1060439283u, 1056964607u, 3204448255u, 0u, 1060439283u, 1060439283u, 1060439283u, 3204448255u, 1056964607u, 1060439283u, 1059536244u, 3196750804u, 0u, 1053028117u, 1064076126u, 1060439283u, 3207019892u, 1049267156u, 1053028117u, 0u, 3211559774u, 0u, 1065353216u, 0u, 1064076126u, 0u, 1053028117u, 1053028117u, 1052050675u, 3210379897u, 0u, 1064076126u, 1053028117u, 1064076126u, 3189110297u, 1052050675u, 1053028117u, 1059536244u, 3207019892u, 0u, 1060439283u, 1060439283u, 1064076126u, 3196750804u, 1049267156u, 1053028117u, 1062896249u, 3199534323u, 0u, 1053028117u, 1064076126u, 1064076126u, 3199534323u, 1041626649u, 1064076126u, 1053028117u, 0u, 3200511765u, 1064076126u, 0u, 0u, 0u, 1065353216u, 1064076126u, 1052050675u, 1041626649u, 3200511765u, 1062896249u, 1052050675u, 0u, 3200511765u, 1064076126u, 1064076126u, 1049267156u, 1049267156u, 3200511765u, 1059536244u, 1059536244u, 0u, 3207922931u, 1060439283u, 1064076126u, 1041626649u, 1052050675u, 3200511765u, 1052050675u, 1062896249u, 0u, 3211559774u, 1053028117u, 1062896249u, 1053028117u, 3199534323u, 3199534323u, 1064076126u, 1041626649u, 1053028117u, 0u, 1064076126u, 1062896249u, 1056590556u, 3191375055u, 3199534323u, 1061956009u, 1056590557u, 1053028117u, 3199534323u, 1062896249u, 1062896249u, 1057310186u, 1017691456u, 3199534323u, 1057798906u, 1061273582u, 1053028117u, 3207019892u, 1059536244u, 1062896249u, 1056061568u, 1046445587u, 3199534323u, 1046445586u, 1063836489u, 1053028117u, 3210379897u, 1052050675u, 1059536244u, 1053028117u, 3207019892u, 3196750804u, 1064076126u, 1049267156u, 1060439283u, 0u, 1060439283u, 1059536244u, 1058701946u, 3203008998u, 3196750804u, 1061158911u, 1058701945u, 1060439283u, 3196750804u, 1059536244u, 1059536244u, 1060865944u, 3192123154u, 3196750804u, 1055687518u, 1062746425u, 1060439283u, 3204448255u, 1056964607u, 1059536244u, 1061158911u, 1037308876u, 3196750804u, 1037308878u, 1064633587u, 1060439283u, 3207019892u, 1049267156u, 1052050675u, 1053028117u, 3210379897u, 3189110297u, 1064076126u, 1052050675u, 1064076126u, 0u, 1053028117u, 1052050675u, 1059987764u, 3206832867u, 3189110297u, 1060626308u, 1059987764u, 1064076126u, 3189110297u, 1052050675u, 1052050675u, 1063241827u, 3198843166u, 3189110297u, 1053719272u, 1063730548u, 1064076126u, 3196750804u, 1049267156u, 1052050675u, 1064263151u, 1021081584u, 3189110297u, 1021081584u, 1065166190u, 1064076126u, 3199534323u, 1041626649u, 1060439283u, 1060439283u, 0u, 3207922931u, 1060439283u, 0u, 0u, 0u, 1065353216u, 1060439283u, 1059536244u, 1049267156u, 3207922931u, 1059536244u, 1049267156u, 0u, 3200511765u, 1064076126u, 1060439283u, 1056964607u, 1056964607u, 3207922931u, 1056964607u, 1056964607u, 0u, 3207922931u, 1060439283u, 1060439283u, 1049267156u, 1059536244u, 3207922931u, 1049267156u, 1059536244u, 0u, 3211559774u, 1053028117u, 1059536244u, 1060439283u, 3196750804u, 3207019892u, 1060439283u, 1049267156u, 1053028117u, 0u, 1064076126u, 1059536244u, 1061273582u, 1017691464u, 3207019892u, 1057798906u, 1057310186u, 1053028117u, 3199534323u, 1062896249u, 1059536244u, 1060174789u, 1050544244u, 3207019892u, 1050544244u, 1060174789u, 1053028117u, 3207019892u, 1059536244u, 1059536244u, 1057310186u, 1057798906u, 3207019892u, 1017691464u, 1061273582u, 1053028117u, 3210379897u, 1052050675u, 1056964607u, 1060439283u, 3204448255u, 3204448255u, 1060439283u, 1056964607u, 1060439283u, 0u, 1060439283u, 1056964607u, 1062746425u, 3192123154u, 3204448255u, 1055687518u, 1060865944u, 1060439283u, 3196750804u, 1059536244u, 1056964607u, 1062896248u, 1041626650u, 3204448255u, 1041626650u, 1062896248u, 1060439283u, 3204448255u, 1056964607u, 1056964607u, 1060865944u, 1055687518u, 3204448255u, 3192123154u, 1062746425u, 1060439283u, 3207019892u, 1049267156u, 1049267156u, 1060439283u, 3207019892u, 3196750804u, 1060439283u, 1059536244u, 1064076126u, 0u, 1053028117u, 1049267156u, 1063730548u, 3198843166u, 3196750804u, 1053719272u, 1063241827u, 1064076126u, 3189110297u, 1052050675u, 1049267156u, 1064714670u, 1025238288u, 3196750804u, 1025238288u, 1064714670u, 1064076126u, 3196750804u, 1049267156u, 1049267156u, 1063241827u, 1053719272u, 3196750804u, 3198843166u, 1063730548u, 1064076126u, 3199534323u, 1041626649u, 1053028117u, 1064076126u, 0u, 3211559774u, 1053028117u, 0u, 0u, 0u, 1065353216u, 1053028117u, 1062896249u, 1052050675u, 3211559774u, 1052050675u, 1041626649u, 0u, 3200511765u, 1064076126u, 1053028117u, 1059536244u, 1059536244u, 3211559774u, 1049267156u, 1049267156u, 0u, 3207922931u, 1060439283u, 1053028117u, 1052050675u, 1062896249u, 3211559774u, 1041626649u, 1052050675u, 0u, 3211559774u, 1053028117u, 1052050675u, 1064076126u, 3189110297u, 3210379897u, 1053028117u, 1052050675u, 1053028117u, 0u, 1064076126u, 1052050675u, 1063836489u, 1046445586u, 3210379897u, 1046445587u, 1056061568u, 1053028117u, 3199534323u, 1062896249u, 1052050675u, 1061273582u, 1057798906u, 3210379897u, 1017691456u, 1057310186u, 1053028117u, 3207019892u, 1059536244u, 1052050675u, 1056590557u, 1061956009u, 3210379897u, 3191375055u, 1056590556u, 1053028117u, 3210379897u, 1052050675u, 1049267156u, 1064076126u, 3196750804u, 3207019892u, 1053028117u, 1059536244u, 1060439283u, 0u, 1060439283u, 1049267156u, 1064633587u, 1037308878u, 3207019892u, 1037308876u, 1061158911u, 1060439283u, 3196750804u, 1059536244u, 1049267156u, 1062746425u, 1055687518u, 3207019892u, 3192123154u, 1060865944u, 1060439283u, 3204448255u, 1056964607u, 1049267156u, 1058701945u, 1061158911u, 3207019892u, 3203008998u, 1058701946u, 1060439283u, 3207019892u, 1049267156u, 1041626649u, 1064076126u, 3199534323u, 3199534323u, 1053028117u, 1062896249u, 1064076126u, 0u, 1053028117u, 1041626649u, 1065166190u, 1021081584u, 3199534323u, 1021081584u, 1064263151u, 1064076126u, 3189110297u, 1052050675u, 1041626649u, 1063730548u, 1053719272u, 3199534323u, 3198843166u, 1063241827u, 1064076126u, 3196750804u, 1049267156u, 1041626649u, 1059987764u, 1060626308u, 3199534323u, 3206832867u, 1059987764u, 1064076126u, 3199534323u, 1041626649u, 3212902400u, 3214868480u, 3214868480u, 3214868480u, 3214868480u, 3214868480u, 3214868480u, 3214868480u, 3214868480u, 3214868480u, 3214868480u, 3214868480u, 3214868480u, 3214868480u, 3214868480u, 3214868480u, 3214868480u, 3214868480u, 3214868480u, 3214868480u, 3214868480u, 3214868480u, 3214868480u, 3214868480u, 3214868480u, 3214868480u, 3214868480u, 3214868480u, 3214868480u, 3214868480u, 3214868480u, 3214868480u, 3214868480u, 3214868480u, 3214868480u, 3214868480u, 3214868480u, 3214868480u, 3214868480u, 3214868480u, 3214868480u, 3214868480u };

ByteAddressBuffer table_lists : register(t252, space1);
ByteAddressBuffer view_shifts : register(t253, space1);
// The host top level of structure view 0 (table at root parameter 1, dword 32, console +0x80: sites 1, 2).
RaytracingAccelerationStructure scene0 : register(t248, space1);
// The host top level of structure view 1 (table at root parameter 1, dword 56, console +0xE0: site 3).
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
    uint _157 = WaveReadLaneFirst(gl_LocalInvocationIndex);
    uint _163 = ((_157 & 4294967264u) + WaveGetLaneIndex()) % 32u;
    uint4 _168 = asuint(_65_m0[1u]);
    uint _169 = _168.y;
    uint _189 = _168.z;
    uint _195 = WaveReadLaneFirst(asuint(heap_Buffer_float4(min(asuint(asfloat(table_lists.Load<uint>((min((((_169 + 64u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0))), NULL_SLOT)).Load(min((gl_WorkGroupID.x + _152.x), 134217727u)).x));
    bool _201 = ((_195 >> 27u) + 4294967295u) >= _163;
    uint _202 = _168.x;
    uint _203 = _152.y;
    uint _204 = _152.z;
    uint _205 = _152.w;
    uint4 _208 = asuint(_65_m0[2u]);
    uint4 _214 = asuint(_65_m0[4u]);
    uint _240;
    uint _241;
    if (_201)
    {
        uint _235 = asuint(heap_Buffer_float4(min(asuint(asfloat(table_lists.Load<uint>((min((((_169 + 96u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0))), NULL_SLOT)).Load(min(((_195 & 134217727u) + _163), 134217727u)).x);
        _240 = 65535u & _235;
        _241 = _235 >> 16u;
    }
    else
    {
        _240 = 0u;
        _241 = 0u;
    }
    uint _18489;
    uint _18490;
    if (_201)
    {
        bool _256 = _189 == 0u;
        bool _257 = _189 != 0u;
        float4 _258 = heap_RWTexture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((min((((_169 + 640u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0))), NULL_SLOT))[uint2(_240, _241)].xxxx;
        uint _262 = asuint(_258.x);
        uint _336;
        if (_257)
        {
            uint _20602;
            if (_189 != 1u)
            {
                uint _321 = asuint(asfloat(table_lists.Load<uint>((min((((_202 + 4128u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                bool _323 = (_321 >> 31u) != 0u;
                uint _327 = min((_323 ? HEAP_VIEW_SLOT : _321), NULL_SLOT);
                _20602 = asuint(asfloat(heap_ByteAddressBuffer(_327).Load<uint>((min(((_323 ? (_321 << 4u) : 0u) + 32u), 2147483584u) >> 2u) * 4 + 0)));
            }
            else
            {
                uint _298 = asuint(asfloat(table_lists.Load<uint>((min((((_202 + 4128u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                bool _300 = (_298 >> 31u) != 0u;
                uint _304 = min((_300 ? HEAP_VIEW_SLOT : _298), NULL_SLOT);
                _20602 = asuint(asfloat(heap_ByteAddressBuffer(_304).Load<uint>((min(((_300 ? (_298 << 4u) : 0u) + 16u), 2147483584u) >> 2u) * 4 + 0)));
            }
            _336 = _20602;
        }
        else
        {
            uint _272 = asuint(asfloat(table_lists.Load<uint>((min((((_202 + 4128u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
            bool _275 = (_272 >> 31u) != 0u;
            uint _280 = min((_275 ? HEAP_VIEW_SLOT : _272), NULL_SLOT);
            _336 = asuint(asfloat(heap_ByteAddressBuffer(_280).Load<uint>((min((_275 ? (_272 << 4u) : 0u), 2147483584u) >> 2u) * 4 + 0)));
        }
        uint _409;
        if (_256)
        {
            uint _393 = asuint(asfloat(table_lists.Load<uint>((min((((_202 + 4128u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
            bool _395 = (_393 >> 31u) != 0u;
            uint _399 = min((_395 ? HEAP_VIEW_SLOT : _393), NULL_SLOT);
            _409 = asuint(asfloat(heap_ByteAddressBuffer(_399).Load<uint>((min(((_395 ? (_393 << 4u) : 0u) + 48u), 2147483584u) >> 2u) * 4 + 0)));
        }
        else
        {
            uint _20601;
            if (_189 != 1u)
            {
                uint _369 = asuint(asfloat(table_lists.Load<uint>((min((((_202 + 4128u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                bool _371 = (_369 >> 31u) != 0u;
                uint _375 = min((_371 ? HEAP_VIEW_SLOT : _369), NULL_SLOT);
                _20601 = asuint(asfloat(heap_ByteAddressBuffer(_375).Load<uint>((min(((_371 ? (_369 << 4u) : 0u) + 80u), 2147483584u) >> 2u) * 4 + 0)));
            }
            else
            {
                uint _346 = asuint(asfloat(table_lists.Load<uint>((min((((_202 + 4128u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                bool _348 = (_346 >> 31u) != 0u;
                uint _352 = min((_348 ? HEAP_VIEW_SLOT : _346), NULL_SLOT);
                _20601 = asuint(asfloat(heap_ByteAddressBuffer(_352).Load<uint>((min(((_348 ? (_346 << 4u) : 0u) + 64u), 2147483584u) >> 2u) * 4 + 0)));
            }
            _409 = _20601;
        }
        uint _519;
        uint _520;
        if (asfloat(_336) == asfloat(_409))
        {
            _519 = _241;
            _520 = _240;
        }
        else
        {
            uint _415 = (_189 << 4u) | 8u;
            uint _417 = (_189 + 3u) << 4u;
            uint _426 = asuint(asfloat(table_lists.Load<uint>((min((((_202 + 4128u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
            bool _428 = (_426 >> 31u) != 0u;
            uint _431 = _428 ? (_426 << 4u) : 0u;
            uint _432 = min((_428 ? HEAP_VIEW_SLOT : _426), NULL_SLOT);
            precise float _465 = asfloat(heap_ByteAddressBuffer(_432).Load<uint>((min((_431 + ((_415 + 4u) & 4294967292u)), 2147483584u) >> 2u) * 4 + 0)) * asfloat(heap_ByteAddressBuffer(_432).Load<uint>((min((_431 + ((_417 + 4u) & 4294967292u)), 2147483584u) >> 2u) * 4 + 0));
            precise float _466 = asfloat(heap_ByteAddressBuffer(_432).Load<uint>((min((_431 + (_415 & 4294967292u)), 2147483584u) >> 2u) * 4 + 0)) * asfloat(heap_ByteAddressBuffer(_432).Load<uint>((min((_431 + (_417 & 4294967292u)), 2147483584u) >> 2u) * 4 + 0));
            uint _470 = (_189 + 32u) << 4u;
            uint _490 = uint(round(_465)) * _241;
            uint _491 = uint(round(_466)) * _240;
            uint _494 = 1013904223u + (_490 * 1664525u);
            uint _498 = 1013904223u + ((_494 + _491) * 1664525u);
            uint _501 = (_498 * 1664525u) + _494;
            uint _503 = (_501 >> 16u) ^ _501;
            uint _506 = ((_498 >> 16u) ^ _498) + (_503 * 1664525u);
            uint _508 = (_506 * 1664525u) + _503;
            _519 = (1u & (((_508 >> 16u) ^ _508) + asuint(asfloat(heap_ByteAddressBuffer(_432).Load<uint>((min((_431 + ((_470 + 4u) & 4294967292u)), 2147483584u) >> 2u) * 4 + 0))))) + _490;
            _520 = (1u & (((_506 >> 16u) ^ _506) + asuint(asfloat(heap_ByteAddressBuffer(_432).Load<uint>((min((_431 + (_470 & 4294967292u)), 2147483584u) >> 2u) * 4 + 0))))) + _491;
        }
        uint _19871;
        uint _19877;
        if (4294967295u != _262)
        {
            uint _524 = _262 >> 30u;
            uint _19870;
            uint _19876;
            if ((1u == (1u & (_262 >> 29u))) || (0u == (2u & _524)))
            {
                _19870 = 65535u;
                _19876 = 65535u;
            }
            else
            {
                uint _535 = min((((_169 + 192u) >> 5u) << 2u), 2147483584u);
                uint _540 = asuint(asfloat(table_lists.Load<uint>((_535 >> 2u) * 4 + 0)));
                uint _541 = min(_540, NULL_SLOT);
                uint _551 = asuint(asfloat(view_shifts.Load<uint>((min((min(_540, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                uint _574 = min((((_202 + 4128u) >> 5u) << 2u), 2147483584u);
                uint _579 = asuint(asfloat(table_lists.Load<uint>((_574 >> 2u) * 4 + 0)));
                bool _581 = (_579 >> 31u) != 0u;
                uint _585 = min((_581 ? HEAP_VIEW_SLOT : _579), NULL_SLOT);
                uint _590 = min(((_581 ? (_579 << 4u) : 0u) + 704u), 2147483584u) >> 2u;
                float4 _602 = asfloat(uint4(_591, heap_ByteAddressBuffer(_585).Load<uint>((_590 + 1u) * 4 + 0), heap_ByteAddressBuffer(_585).Load<uint>((_590 + 2u) * 4 + 0), heap_ByteAddressBuffer(_585).Load<uint>((_590 + 3u) * 4 + 0)));
                bool _610 = _189 == 2u;
                precise float _614 = 0.5f + float(_519);
                precise float _618 = 0.00024420025874860584735870361328125f * float(4095u & _262);
                precise float _620 = 0.00024420025874860584735870361328125f * float((_262 >> 12u) & 4095u);
                bool _621 = _189 == 1u;
                bool _622 = 3u == _524;
                precise float _623 = _618 * 2.0f;
                precise float _625 = _623 + (-1.0f);
                precise float _627 = _620 * 2.0f;
                precise float _628 = _627 + (-1.0f);
                uint _629 = 40u + _551;
                uint _638 = 44u + _551;
                uint _647 = 48u + _551;
                float4 _655 = heap_Texture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((min((((_169 + 320u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0))), NULL_SLOT)).Load(int3(uint2(_240, _241), 0u));
                float _657 = _655.x;
                uint _658 = asuint(_657);
                uint _659 = 76u + _551;
                uint _668 = 80u + _551;
                precise float _677 = 1.0f - abs(_625);
                uint _679 = 16u + _551;
                uint _687 = 20u + _551;
                uint _696 = 24u + _551;
                uint _705 = 28u + _551;
                uint _714 = 32u + _551;
                uint _722 = 36u + _551;
                precise float _731 = 0.5f + float(_520);
                precise float _733 = _677 - abs(_628);
                precise float _739 = (-0.0f) - _733;
                float _747 = clamp(((asuint(_739) & 2147483647u) == 0u) ? _739 : max(_739, _739), 0.0f, 1.0f);
                precise float _751 = (-0.0f) - _747;
                uint _754 = 134217728u & _262;
                precise float _756 = asfloat(heap_ByteAddressBuffer(_541).Load<uint>((min(((_668 < _551) ? 80u : _668), 2147483584u) >> 2u) * 4 + 0)) * _614;
                precise float _757 = asfloat(heap_ByteAddressBuffer(_541).Load<uint>((min(((_659 < _551) ? 76u : _659), 2147483584u) >> 2u) * 4 + 0)) * _731;
                precise float _758 = _625 + ((0.0f <= _625) ? _751 : _747);
                precise float _759 = _628 + ((0.0f <= _628) ? _751 : _747);
                uint _760 = _610 ? asuint(_602.w) : WaveReadLaneFirst(_621 ? asuint(_602.z) : asuint(_602.y));
                precise float _761 = _756 * (-2.0f);
                precise float _763 = _761 + 1.0f;
                precise float _764 = _757 * 2.0f;
                precise float _765 = _764 + (-1.0f);
                precise float _768 = _759 * _759;
                uint _769 = _760 & 255u;
                precise float _771 = asfloat(heap_ByteAddressBuffer(_541).Load<uint>((min(((_714 < _551) ? 32u : _714), 2147483584u) >> 2u) * 4 + 0)) * _763;
                precise float _772 = asfloat(heap_ByteAddressBuffer(_541).Load<uint>((min(((_687 < _551) ? 20u : _687), 2147483584u) >> 2u) * 4 + 0)) * _763;
                precise float _773 = asfloat(heap_ByteAddressBuffer(_541).Load<uint>((min(((_638 < _551) ? 44u : _638), 2147483584u) >> 2u) * 4 + 0)) * _763;
                precise float _774 = _758 * _758;
                precise float _775 = _774 + _768;
                uint _777 = (_760 >> 8u) & 255u;
                precise float _778 = asfloat(heap_ByteAddressBuffer(_541).Load<uint>((min(((_705 < _551) ? 28u : _705), 2147483584u) >> 2u) * 4 + 0)) * _765;
                precise float _779 = _778 + _771;
                precise float _780 = asfloat(heap_ByteAddressBuffer(_541).Load<uint>((min(((_679 < _551) ? 16u : _679), 2147483584u) >> 2u) * 4 + 0)) * _765;
                precise float _781 = _780 + _772;
                precise float _782 = asfloat(heap_ByteAddressBuffer(_541).Load<uint>((min(((_629 < _551) ? 40u : _629), 2147483584u) >> 2u) * 4 + 0)) * _765;
                precise float _783 = _782 + _773;
                precise float _784 = _733 * _733;
                precise float _785 = _784 + _775;
                precise float _786 = asfloat(heap_ByteAddressBuffer(_541).Load<uint>((min(((_722 < _551) ? 36u : _722), 2147483584u) >> 2u) * 4 + 0)) + _779;
                precise float _787 = asfloat(heap_ByteAddressBuffer(_541).Load<uint>((min(((_696 < _551) ? 24u : _696), 2147483584u) >> 2u) * 4 + 0)) + _781;
                precise float _788 = asfloat(heap_ByteAddressBuffer(_541).Load<uint>((min(((_647 < _551) ? 48u : _647), 2147483584u) >> 2u) * 4 + 0)) + _783;
                float _792 = rsqrt(_785);
                precise float _793 = _786 * _786;
                bool _794 = 0u == (268435456u & _262);
                precise float _796 = _787 * _787;
                precise float _797 = _796 + _793;
                uint _800 = WaveReadLaneFirst(_610 ? 197u : 213u);
                precise float _801 = _759 * _792;
                precise float _802 = _788 * _788;
                precise float _803 = _802 + _797;
                precise float _804 = _733 * _792;
                precise float _805 = _758 * _792;
                precise float _807 = (-0.0f) - rsqrt(_803);
                precise float _808 = _786 * _807;
                precise float _810 = _787 * _807;
                precise float _812 = _788 * _807;
                precise float _814 = _808 * _801;
                precise float _815 = (-0.0f) - _810;
                precise float _816 = (-0.0f) - _814;
                precise float _817 = _815 * _805;
                precise float _818 = _817 + _816;
                precise float _819 = (-0.0f) - _812;
                precise float _820 = _819 * _804;
                precise float _821 = _820 + _818;
                precise float _822 = _821 + _821;
                precise float _823 = (-0.0f) - _801;
                precise float _824 = (-0.0f) - _808;
                precise float _825 = _823 * _822;
                precise float _826 = _825 + _824;
                uint _827 = asuint(_826);
                precise float _828 = (-0.0f) - _805;
                precise float _829 = _828 * _822;
                precise float _830 = _829 + _815;
                uint _831 = asuint(_830);
                precise float _832 = (-0.0f) - _804;
                precise float _833 = _832 * _822;
                precise float _834 = _833 + _819;
                uint _835 = asuint(_834);
                precise float _836 = 0.0f * _826;
                precise float _837 = 0.0f * _830;
                precise float _838 = 0.0f * _834;
                precise float _839 = _787 * _657;
                precise float _840 = _786 * _657;
                precise float _841 = _788 * _657;
                precise float _842 = _837 + _839;
                precise float _843 = _836 + _840;
                precise float _844 = _838 + _841;
                precise float _845 = (-0.0f) - _839;
                precise float _846 = 0.0005000000237487256526947021484375f * _845;
                precise float _848 = _846 + _842;
                precise float _849 = (-0.0f) - _840;
                precise float _850 = 0.0005000000237487256526947021484375f * _849;
                precise float _851 = _850 + _843;
                precise float _852 = (-0.0f) - _841;
                precise float _853 = 0.0005000000237487256526947021484375f * _852;
                precise float _854 = _853 + _844;
                bool _862 = _622 ? false : (_257 ? false : (!(0u == _754)));
                float _871 = float(_862 ? ((_777 < 1u) ? _777 : 1u) : _777);
                precise float _872 = 1.0f / spvUnpackHalf2x16((_760 >> 16u) & 65535u).x;
                precise float _873 = float(_862 ? ((_769 < 1u) ? _769 : 1u) : _769) - _871;
                precise float _874 = _657 * _872;
                precise float _876 = _873 * clamp(_874, 0.0f, 1.0f);
                precise float _877 = _876 + _871;
                uint _879 = uint(ceil(_877));
                uint _915;
                if ((1u == (1u & (_262 >> 27u))) ? (!(0u != _879)) : true)
                {
                    _915 = 0u;
                }
                else
                {
                    uint _888 = asuint(asfloat(table_lists.Load<uint>((_574 >> 2u) * 4 + 0)));
                    bool _890 = (_888 >> 31u) != 0u;
                    uint _894 = min((_890 ? HEAP_VIEW_SLOT : _888), NULL_SLOT);
                    _915 = ((((1u << ((_189 & 31u) & 31u)) & asuint(asfloat(uint3(_591, _591, heap_ByteAddressBuffer(_894).Load<uint>(((min(((_890 ? (_888 << 4u) : 0u) + 608u), 2147483584u) >> 2u) + 2u) * 4 + 0))).z)) & 2147483647u) != 0u) ? 4294967295u : 0u;
                }
                uint _982;
                if (_256)
                {
                    uint _963 = asuint(asfloat(table_lists.Load<uint>((_574 >> 2u) * 4 + 0)));
                    bool _965 = (_963 >> 31u) != 0u;
                    uint _969 = min((_965 ? HEAP_VIEW_SLOT : _963), NULL_SLOT);
                    _982 = asuint(asfloat(uint4(_591, _591, _591, heap_ByteAddressBuffer(_969).Load<uint>(((min(((_965 ? (_963 << 4u) : 0u) + 160u), 2147483584u) >> 2u) + 3u) * 4 + 0))).w);
                }
                else
                {
                    uint _20600;
                    if (_621)
                    {
                        uint _943 = asuint(asfloat(table_lists.Load<uint>((_574 >> 2u) * 4 + 0)));
                        bool _945 = (_943 >> 31u) != 0u;
                        uint _949 = min((_945 ? HEAP_VIEW_SLOT : _943), NULL_SLOT);
                        _20600 = asuint(asfloat(heap_ByteAddressBuffer(_949).Load<uint>((min(((_945 ? (_943 << 4u) : 0u) + 368u), 2147483584u) >> 2u) * 4 + 0)));
                    }
                    else
                    {
                        uint _920 = asuint(asfloat(table_lists.Load<uint>((_574 >> 2u) * 4 + 0)));
                        bool _922 = (_920 >> 31u) != 0u;
                        uint _926 = min((_922 ? HEAP_VIEW_SLOT : _920), NULL_SLOT);
                        _20600 = asuint(asfloat(uint3(_591, _591, heap_ByteAddressBuffer(_926).Load<uint>(((min(((_922 ? (_920 << 4u) : 0u) + 624u), 2147483584u) >> 2u) + 2u) * 4 + 0))).z);
                    }
                    _982 = _20600;
                }
                uint _987 = asuint(asfloat(table_lists.Load<uint>((_574 >> 2u) * 4 + 0)));
                bool _989 = (_987 >> 31u) != 0u;
                uint _993 = min((_989 ? HEAP_VIEW_SLOT : _987), NULL_SLOT);
                uint _1005 = asuint(asfloat(uint4(_591, _591, _591, heap_ByteAddressBuffer(_993).Load<uint>(((min(((_989 ? (_987 << 4u) : 0u) + 416u), 2147483584u) >> 2u) + 3u) * 4 + 0))).w);
                uint _1010 = min((((_202 + 576u) >> 5u) << 2u), 2147483584u);
                precise float _1011 = 0.0f + _851;
                uint _1012 = asuint(_1011);
                precise float _1013 = 0.0f + _848;
                uint _1014 = asuint(_1013);
                precise float _1015 = 0.0f + _854;
                uint _1016 = asuint(_1015);
                uint _1019 = (_1012 >> 23u) & 255u;
                bool _1024 = _1019 == 255u;
                bool _1025 = (_1012 & 8388607u) == 0u;
                uint _1033 = _1024 ? 9u : ((_1019 == 0u) ? (_1025 ? 6u : 7u) : 8u);
                uint _1042 = ((!_1025) && _1024) ? uint((_1012 & 4194304u) != 0u) : (((_1012 >> 31u) != 0u) ? (11u - _1033) : _1033);
                bool _1045 = ((3u >> _1042) & 1u) != 0u;
                uint _1047 = (_1014 >> 23u) & 255u;
                bool _1051 = _1047 == 255u;
                bool _1052 = (_1014 & 8388607u) == 0u;
                uint _1057 = _1051 ? 9u : ((_1047 == 0u) ? (_1052 ? 6u : 7u) : 8u);
                uint _1064 = ((!_1052) && _1051) ? uint((_1014 & 4194304u) != 0u) : (((_1014 >> 31u) != 0u) ? (11u - _1057) : _1057);
                bool _1067 = ((3u >> _1064) & 1u) != 0u;
                uint _1069 = (_1016 >> 23u) & 255u;
                bool _1073 = _1069 == 255u;
                bool _1074 = (_1016 & 8388607u) == 0u;
                uint _1079 = _1073 ? 9u : ((_1069 == 0u) ? (_1074 ? 6u : 7u) : 8u);
                uint _1086 = ((!_1074) && _1073) ? uint((_1016 & 4194304u) != 0u) : (((_1016 >> 31u) != 0u) ? (11u - _1079) : _1079);
                bool _1089 = ((3u >> _1086) & 1u) != 0u;
                uint _12166;
                uint _12167;
                uint _12168;
                uint _12169;
                uint _12170;
                uint _12171;
                uint _12172;
                uint _12173;
                uint _12174;
                uint _12175;
                uint _12176;
                uint _12177;
                uint _12178;
                uint _12179;
                uint _12180;
                uint _12181;
                uint _12182;
                bool _19689;
                bool _20617;
                if (_610)
                {
                    uint _20058;
                    uint _20070;
                    uint _20082;
                    uint _20094;
                    uint _20106;
                    uint _20118;
                    uint _20130;
                    uint _20142;
                    uint _20154;
                    uint _20166;
                    uint _20178;
                    uint _20190;
                    uint _20202;
                    uint _20214;
                    uint _20226;
                    uint _20238;
                    uint _20250;
                    bool _20616;
                    bool _20640;
                    if (_1045 || (_1067 || _1089))
                    {
                        _20058 = 0u;
                        _20070 = 31u;
                        _20082 = 4294967295u;
                        _20094 = _879;
                        _20106 = 0u;
                        _20118 = 4294967295u;
                        _20130 = 0u;
                        _20142 = 4294967295u;
                        _20154 = 0u;
                        _20166 = 4294967295u;
                        _20178 = 3212836864u;
                        _20190 = 0u;
                        _20202 = 0u;
                        _20214 = 0u;
                        _20226 = 0u;
                        _20238 = 0u;
                        _20250 = 0u;
                        _20616 = false;
                        _20640 = true;
                    }
                    else
                    {
                        uint _20057;
                        uint _20069;
                        uint _20081;
                        uint _20093;
                        uint _20105;
                        uint _20117;
                        uint _20129;
                        uint _20141;
                        uint _20153;
                        uint _20165;
                        uint _20177;
                        uint _20189;
                        uint _20201;
                        uint _20213;
                        uint _20225;
                        uint _20237;
                        uint _20249;
                        bool _20615;
                        bool _20639;
                        if ((((516u >> _1042) & 1u) != 0u) || ((((516u >> _1064) & 1u) != 0u) || (((516u >> _1086) & 1u) != 0u)))
                        {
                            _20057 = 0u;
                            _20069 = 31u;
                            _20081 = 4294967295u;
                            _20093 = _879;
                            _20105 = 0u;
                            _20117 = 4294967295u;
                            _20129 = 0u;
                            _20141 = 4294967295u;
                            _20153 = 0u;
                            _20165 = 4294967295u;
                            _20177 = 3212836864u;
                            _20189 = 0u;
                            _20201 = 0u;
                            _20213 = 0u;
                            _20225 = 0u;
                            _20237 = 0u;
                            _20249 = 0u;
                            _20615 = false;
                            _20639 = true;
                        }
                        else
                        {
                            uint _6565 = (_827 >> 23u) & 255u;
                            bool _6569 = _6565 == 255u;
                            bool _6570 = (_827 & 8388607u) == 0u;
                            uint _6575 = _6569 ? 9u : ((_6565 == 0u) ? (_6570 ? 6u : 7u) : 8u);
                            uint _6582 = ((!_6570) && _6569) ? uint((_827 & 4194304u) != 0u) : (((_827 >> 31u) != 0u) ? (11u - _6575) : _6575);
                            uint _6587 = (_831 >> 23u) & 255u;
                            bool _6591 = _6587 == 255u;
                            bool _6592 = (_831 & 8388607u) == 0u;
                            uint _6597 = _6591 ? 9u : ((_6587 == 0u) ? (_6592 ? 6u : 7u) : 8u);
                            uint _6604 = ((!_6592) && _6591) ? uint((_831 & 4194304u) != 0u) : (((_831 >> 31u) != 0u) ? (11u - _6597) : _6597);
                            uint _6609 = (_835 >> 23u) & 255u;
                            bool _6613 = _6609 == 255u;
                            bool _6614 = (_835 & 8388607u) == 0u;
                            uint _6619 = _6613 ? 9u : ((_6609 == 0u) ? (_6614 ? 6u : 7u) : 8u);
                            uint _6626 = ((!_6614) && _6613) ? uint((_835 & 4194304u) != 0u) : (((_835 >> 31u) != 0u) ? (11u - _6619) : _6619);
                            uint _20056;
                            uint _20068;
                            uint _20080;
                            uint _20092;
                            uint _20104;
                            uint _20116;
                            uint _20128;
                            uint _20140;
                            uint _20152;
                            uint _20164;
                            uint _20176;
                            uint _20188;
                            uint _20200;
                            uint _20212;
                            uint _20224;
                            uint _20236;
                            uint _20248;
                            bool _20614;
                            bool _20638;
                            if ((((3u >> _6582) & 1u) != 0u) || ((((3u >> _6604) & 1u) != 0u) || (((3u >> _6626) & 1u) != 0u)))
                            {
                                _20056 = 0u;
                                _20068 = 31u;
                                _20080 = 4294967295u;
                                _20092 = _879;
                                _20104 = 0u;
                                _20116 = 4294967295u;
                                _20128 = 0u;
                                _20140 = 4294967295u;
                                _20152 = 0u;
                                _20164 = 4294967295u;
                                _20176 = 3212836864u;
                                _20188 = 0u;
                                _20200 = 0u;
                                _20212 = 0u;
                                _20224 = 0u;
                                _20236 = 0u;
                                _20248 = 0u;
                                _20614 = false;
                                _20638 = true;
                            }
                            else
                            {
                                uint _20055;
                                uint _20067;
                                uint _20079;
                                uint _20091;
                                uint _20103;
                                uint _20115;
                                uint _20127;
                                uint _20139;
                                uint _20151;
                                uint _20163;
                                uint _20175;
                                uint _20187;
                                uint _20199;
                                uint _20211;
                                uint _20223;
                                uint _20235;
                                uint _20247;
                                bool _20613;
                                bool _20637;
                                if ((((516u >> _6582) & 1u) != 0u) || ((((516u >> _6604) & 1u) != 0u) || (((516u >> _6626) & 1u) != 0u)))
                                {
                                    _20055 = 0u;
                                    _20067 = 31u;
                                    _20079 = 4294967295u;
                                    _20091 = _879;
                                    _20103 = 0u;
                                    _20115 = 4294967295u;
                                    _20127 = 0u;
                                    _20139 = 4294967295u;
                                    _20151 = 0u;
                                    _20163 = 4294967295u;
                                    _20175 = 3212836864u;
                                    _20187 = 0u;
                                    _20199 = 0u;
                                    _20211 = 0u;
                                    _20223 = 0u;
                                    _20235 = 0u;
                                    _20247 = 0u;
                                    _20613 = false;
                                    _20637 = true;
                                }
                                else
                                {
                                    uint _6643 = _204 & 65535u;
                                    uint _6649 = uint((uint64_t(_203) | (uint64_t(_6643) << 32ull)) >> 8ull);
                                    // site 1 (console E 0x8D8, X 0x36B0; path A): the walk as a host ray query of structure view 0 (t248).
                                    // Ray: origin (_6698, _6699, _6700) = o + 0 d, direction (_830, _826, _834), t min 0, t max 10000,
                                    // mask _800 (0xC5 on this path), back faces culled. Each non-opaque candidate runs the console's body
                                    // (family A records, the alpha test) and commits where its decision _10671 is -1.
                                    uint _10948;
                                    uint _10949;
                                    uint _10950;
                                    uint _10951;
                                    uint _10952;
                                    uint _10953;
                                    uint _10954;
                                    uint _10955;
                                    uint _10956;
                                    uint _10957;
                                    uint _10958;
                                    uint _10959;
                                    uint _10960;
                                    uint _10961;
                                    uint _10962;
                                    bool _19691;
                                    bool _20612;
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
                                        precise float _6698 = _837 + _1013;
                                        precise float _6699 = _836 + _1011;
                                        precise float _6700 = _838 + _1015;
                                        // The wave's candidate instance (console s73) and its address: on the host each lane's own
                                        // candidate, an instance (pointer 1); the address only addresses the reads that are its fields.
                                        uint _6724 = 1u;
                                        uint _7534 = 0u;
                                        uint _7536 = 0u;
                                        // The records the body carries from candidate to candidate, as at E.
                                        uint _8218 = 1176256512u;
                                        uint _8226 = 31u;
                                        uint _8234 = 0u;
                                        uint _8236 = 1176256512u;
                                        uint _8242 = 1176256512u;
                                        uint _8244 = 1176256512u;
                                        uint _8246 = 0u;
                                        uint _8248 = 0u;
                                        float3 rq_o = float3(_6698, _6699, _6700);
                                        float3 rq_d = float3(_830, _826, _834);
                                        float rq_tmax = asfloat(1176256512u);
                                        if ((0.0f < rq_tmax) && !any(isnan(rq_o)) && !any(isnan(rq_d)))
                                        {
                                            RayDesc rq_ray = { rq_o, 0.0f, rq_d, rq_tmax };
                                            RayQuery<RAY_FLAG_CULL_BACK_FACING_TRIANGLES | RAY_FLAG_SKIP_PROCEDURAL_PRIMITIVES> rq;
                                            rq.TraceRayInline(scene0, RAY_FLAG_CULL_BACK_FACING_TRIANGLES | RAY_FLAG_SKIP_PROCEDURAL_PRIMITIVES, _800, rq_ray);
                                            while (rq.Proceed())
                                            {
                                                // The title's stop (console 0x1E4C, v_cmp_le_u32 s67, v21; s67 = cb +0x1AC, _1005): a lane whose count has
                                                // reached the cap leaves the walk with its committed state.
                                                if (_1005 <= rq1_n)
                                                {
                                                    rq.Abort();
                                                    break;
                                                }
                                                rq1_n += 1u;
                                                // The candidate: t, its range test against the committed t, barycentrics, kind; culling is the flag's.
                                                float _9223 = rq.CandidateTriangleRayT();
                                                uint _9224 = asuint(_9223);
                                                float _8268 = (rq.CommittedStatus() == COMMITTED_TRIANGLE_HIT) ? rq.CommittedRayT() : rq_tmax;
                                                bool _9226 = 0.0f <= _9223;
                                                bool _9227 = _9223 < _8268;
                                                bool _9229 = true;
                                                // The walk runs the body only for a candidate in [0, the committed t); the query may offer one at it.
                                                if (!(_9226 && _9227))
                                                {
                                                    continue;
                                                }
                                                float _9246 = rq.CandidateTriangleBarycentrics().x;
                                                uint _9247 = asuint(_9246);
                                                float _9249 = rq.CandidateTriangleBarycentrics().y;
                                                uint _9250 = asuint(_9249);
                                                uint _9251 = rq.CandidateTriangleFrontFace() ? 254u : 255u;
                                                uint _8229 = 1u;  // the candidate triangle pointer: a triangle
                                                uint _9084 = 0u;  // walk state, not read (dead in the compiled program)
                                                uint _9121 = 0u;  // walk state, not read (dead in the compiled program)
                                                uint rqc_id = rq.CandidateInstanceID();
                                                uint rqc_contrib = rq.CandidateInstanceContributionToHitGroupIndex();
                                                uint rqc_geom = rq.CandidateGeometryIndex();
                                                uint rqc_prim = rq.CandidatePrimitiveIndex();
                                                uint _10683;
                                                uint _10684;
                                                uint _10685;
                                                uint _10686;
                                                uint _10687;
                                                uint _10688;
                                                uint _10689;
                                                uint _10690;
                                                uint _9255 = _7534 + (_203 & 4294967040u);
                                                uint _9260 = _9255 | 52u;
                                                bool _9261 = 0u != _8229;
                                                bool _9262 = _6724 != 0u;
                                                uint _9265 = (((_7536 + (_6643 & 255u)) + uint(_9255 < _7534)) & 255u) << 16u;
                                                uint _9267 = min(((_9260 >> 16u) | _9265), 2097151u);
                                                uint _9270 = min((_9267 << 3u), 2147483584u) >> 2u;
                                                float2 _9277 = float2(0.0f, 0.0f);
                                                uint _9280 = asuint(_9277.x);
                                                uint _9290 = min((_205 + _9280), NULL_SLOT);
                                                uint _9297 = (rqc_contrib);
                                                uint _9299 = asuint(asfloat(_9297));
                                                bool _9302 = _9261 ? (!_9262) : true;
                                                uint _9399;
                                                uint _9400;
                                                uint _9401;
                                                if (_9302)
                                                {
                                                    _9399 = 0u;
                                                    _9400 = _9084;
                                                    _9401 = _9121;
                                                }
                                                else
                                                {
                                                    uint _9303 = _9255 | 60u;
                                                    uint _9307 = min(((_9303 >> 16u) | _9265), 2097151u);
                                                    uint _9310 = min((_9307 << 3u), 2147483584u) >> 2u;
                                                    float2 _9317 = float2(0.0f, 0.0f);
                                                    uint _9320 = asuint(_9317.x);
                                                    uint _9330 = min((_205 + _9320), NULL_SLOT);
                                                    uint _9337 = (0u);
                                                    uint64_t _9341 = uint64_t(_8229 >> 3u) << 6ull;
                                                    uint _9342 = uint(_9341);
                                                    uint _9344 = uint(_9341 >> 32ull);
                                                    uint64_t _9346 = uint64_t(asuint(asfloat(_9337))) << 8ull;
                                                    uint _9347 = uint(_9346);
                                                    uint _9350 = _9347 + _9342;
                                                    uint _9360 = 48u | _9350;
                                                    uint _9365 = min(((_9360 >> 16u) | ((((uint(_9346 >> 32ull) + _9344) + uint(_9226 && (_9227 && (_9229 && (_9261 && (_9262 && (_9350 < _9347))))))) & 255u) << 16u)), 2097151u);
                                                    uint _9368 = min((_9365 << 3u), 2147483584u) >> 2u;
                                                    float2 _9375 = float2(0.0f, 0.0f);
                                                    uint _9378 = asuint(_9375.x);
                                                    uint _9388 = min((_205 + _9378), NULL_SLOT);
                                                    _9399 = asuint(asfloat(((rqc_geom << 8u)))) >> 8u;
                                                    _9400 = _9342;
                                                    _9401 = _9344;
                                                }
                                                uint _9402 = _9399 + (16777215u & _9299);
                                                uint _9403 = _9402 * 116u;
                                                uint _9408 = asuint(asfloat(table_lists.Load<uint>((_1010 >> 2u) * 4 + 0)));
                                                uint _9416 = asuint(asfloat(view_shifts.Load<uint>((min((min(_9408, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                                                uint _9417 = _9403 + _9416;
                                                uint _9420 = min(_9408, NULL_SLOT);
                                                uint _9427 = asuint(asfloat(heap_ByteAddressBuffer(_9420).Load<uint>((min(((_9417 < _9416) ? _9403 : _9417), 2147483584u) >> 2u) * 4 + 0)));
                                                bool _9429 = 0u == (4096u & _9427);
                                                uint _9677;
                                                uint _9678;
                                                uint _9679;
                                                uint _9680;
                                                uint _9681;
                                                uint _9682;
                                                uint _9683;
                                                uint _9684;
                                                if (_9429)
                                                {
                                                    uint _9430 = 2048u & _9427;
                                                    bool _9431 = 0u == _9430;
                                                    uint _9623;
                                                    uint _9624;
                                                    uint _9625;
                                                    uint _9626;
                                                    uint _9627;
                                                    if (_9431)
                                                    {
                                                        uint _9432 = 245760u & _9427;
                                                        bool _9433 = 0u == _9432;
                                                        uint _9484;
                                                        uint _9485;
                                                        uint _9486;
                                                        uint _9487;
                                                        uint _9488;
                                                        if (_9433)
                                                        {
                                                            bool _9439 = !(1u == (1u & (_9427 >> 9u)));
                                                            uint _9478;
                                                            uint _9479;
                                                            if ((_9223 < asfloat(_8242)) ? _9439 : true)
                                                            {
                                                                _9478 = _8226;
                                                                _9479 = _8242;
                                                            }
                                                            else
                                                            {
                                                                uint _9441 = _9255 | 48u;
                                                                uint _9444 = min(((_9441 >> 16u) | _9265), 2097151u);
                                                                uint _9447 = min((_9444 << 3u), 2147483584u) >> 2u;
                                                                float2 _9454 = float2(0.0f, 0.0f);
                                                                uint _9457 = asuint(_9454.x);
                                                                uint _9467 = min((_205 + _9457), NULL_SLOT);
                                                                _9478 = 1023u & asuint(asfloat((rqc_id)));
                                                                _9479 = _9224;
                                                            }
                                                            _9484 = _8246;
                                                            _9485 = (_9226 ? (_9227 ? (_9229 ? _9439 : true) : true) : true) ? 4294967295u : 0u;
                                                            _9486 = _8244;
                                                            _9487 = _9478;
                                                            _9488 = _9479;
                                                        }
                                                        else
                                                        {
                                                            _9484 = _9427;
                                                            _9485 = _9402;
                                                            _9486 = _9432;
                                                            _9487 = _9400;
                                                            _9488 = _9401;
                                                        }
                                                        uint _20411;
                                                        uint _20412;
                                                        uint _20413;
                                                        uint _20414;
                                                        uint _20415;
                                                        if (_9433)
                                                        {
                                                            _20411 = _9484;
                                                            _20412 = _9485;
                                                            _20413 = _9486;
                                                            _20414 = _9487;
                                                            _20415 = _9488;
                                                        }
                                                        else
                                                        {
                                                            uint _9489 = 131072u & _9484;
                                                            uint _9491 = (_9489 << 14u) | _8246;
                                                            uint _9616;
                                                            uint _9617;
                                                            if (_9223 < asfloat(_8244))
                                                            {
                                                                uint _20416;
                                                                uint _20417;
                                                                if (0u == _9489)
                                                                {
                                                                    uint _9608;
                                                                    if (_9302)
                                                                    {
                                                                        _9608 = 4294967295u;
                                                                    }
                                                                    else
                                                                    {
                                                                        uint _9495 = _9255 | 60u;
                                                                        uint _9496 = 7u & _8229;
                                                                        uint _9500 = min(((_9495 >> 16u) | _9265), 2097151u);
                                                                        uint _9503 = min((_9500 << 3u), 2147483584u) >> 2u;
                                                                        float2 _9510 = float2(0.0f, 0.0f);
                                                                        uint _9513 = asuint(_9510.x);
                                                                        uint _9523 = min((_205 + _9513), NULL_SLOT);
                                                                        uint _9530 = (0u);
                                                                        uint64_t _9537 = uint64_t(_8229 >> 3u) << 6ull;
                                                                        uint _9546 = (_9226 && (_9227 && (_9229 && (_9261 && (_9262 && (2u > _9496)))))) ? ((_9496 << 2u) + 52u) : 52u;
                                                                        uint _9547 = _9546 + uint(_9537);
                                                                        uint64_t _9557 = uint64_t(asuint(asfloat(_9530))) << 8ull;
                                                                        uint _9561 = _9547 + uint(_9557);
                                                                        uint _9575 = min(((_9561 >> 16u) | (((((uint(_9537 >> 32ull) + uint(_9226 && (_9227 && (_9229 && (_9261 && (_9262 && (_9547 < _9546))))))) + uint(_9557 >> 32ull)) + uint(_9226 && (_9227 && (_9229 && (_9261 && (_9262 && (_9561 < _9547))))))) & 255u) << 16u)), 2097151u);
                                                                        uint _9578 = min((_9575 << 3u), 2147483584u) >> 2u;
                                                                        float2 _9585 = float2(0.0f, 0.0f);
                                                                        uint _9588 = asuint(_9585.x);
                                                                        uint _9598 = min((_205 + _9588), NULL_SLOT);
                                                                        _9608 = asuint(asfloat((rqc_prim)));
                                                                    }
                                                                    _20416 = (((_9491 & 2147483648u) | _9485) | (2147450880u & (_9608 << 15u))) | 16384u;
                                                                    _20417 = _9224;
                                                                }
                                                                else
                                                                {
                                                                    _20416 = _9491;
                                                                    _20417 = _9224;
                                                                }
                                                                _9616 = _20416;
                                                                _9617 = _20417;
                                                            }
                                                            else
                                                            {
                                                                _9616 = _9491;
                                                                _9617 = _8244;
                                                            }
                                                            _20411 = _9616;
                                                            _20412 = 0u;
                                                            _20413 = _9617;
                                                            _20414 = _8226;
                                                            _20415 = _8242;
                                                        }
                                                        _9623 = _20411;
                                                        _9624 = _20412;
                                                        _9625 = _20413;
                                                        _9626 = _20414;
                                                        _9627 = _20415;
                                                    }
                                                    else
                                                    {
                                                        _9623 = _9427;
                                                        _9624 = _9402;
                                                        _9625 = _9430;
                                                        _9626 = _9400;
                                                        _9627 = _9401;
                                                    }
                                                    uint _20403;
                                                    uint _20404;
                                                    uint _20405;
                                                    uint _20406;
                                                    uint _20407;
                                                    uint _20408;
                                                    uint _20409;
                                                    uint _20410;
                                                    if (_9431)
                                                    {
                                                        _20403 = _9626;
                                                        _20404 = _8234;
                                                        _20405 = _8236;
                                                        _20406 = _9627;
                                                        _20407 = _9625;
                                                        _20408 = _9623;
                                                        _20409 = _9624;
                                                        _20410 = _9627;
                                                    }
                                                    else
                                                    {
                                                        uint _9668;
                                                        uint _9669;
                                                        if (_9223 < asfloat(_8236))
                                                        {
                                                            uint _9630 = _9255 | 48u;
                                                            uint _9633 = min(((_9630 >> 16u) | _9265), 2097151u);
                                                            uint _9636 = min((_9633 << 3u), 2147483584u) >> 2u;
                                                            float2 _9643 = float2(0.0f, 0.0f);
                                                            uint _9646 = asuint(_9643.x);
                                                            uint _9656 = min((_205 + _9646), NULL_SLOT);
                                                            _9668 = 1u + (1023u & asuint(asfloat((rqc_id))));
                                                            _9669 = _9224;
                                                        }
                                                        else
                                                        {
                                                            _9668 = _8234;
                                                            _9669 = _8236;
                                                        }
                                                        _20403 = _8226;
                                                        _20404 = _9668;
                                                        _20405 = _9669;
                                                        _20406 = _8242;
                                                        _20407 = _8244;
                                                        _20408 = _8246;
                                                        _20409 = 0u;
                                                        _20410 = _8242;
                                                    }
                                                    _9677 = _20403;
                                                    _9678 = _20404;
                                                    _9679 = _20405;
                                                    _9680 = _20406;
                                                    _9681 = _20407;
                                                    _9682 = _20408;
                                                    _9683 = _20409;
                                                    _9684 = _20410;
                                                }
                                                else
                                                {
                                                    _9677 = _8226;
                                                    _9678 = _8234;
                                                    _9679 = _8236;
                                                    _9680 = _8242;
                                                    _9681 = _8244;
                                                    _9682 = _8246;
                                                    _9683 = _9402;
                                                    _9684 = _9401;
                                                }
                                                bool _9685 = !_9429;
                                                uint _9688 = _8218 | _9224;
                                                uint _9695 = _9685 ? 0u : _9683;
                                                bool _9696 = 4294967295u == _915;
                                                bool _9697 = 4294967295u == _9695;
                                                uint _10670;
                                                uint _10671;
                                                uint _10672;
                                                if (_9696 ? (!_9697) : true)
                                                {
                                                    _10670 = _8248;
                                                    _10671 = _9695;
                                                    _10672 = _9684;
                                                }
                                                else
                                                {
                                                    uint _20400;
                                                    uint _20401;
                                                    uint _20402;
                                                    if (_8248 < _879)
                                                    {
                                                        uint _9701 = _9255 | 48u;
                                                        uint _9709 = min(((_9701 >> 16u) | _9265), 2097151u);
                                                        uint _9712 = min((_9709 << 3u), 2147483584u) >> 2u;
                                                        float2 _9719 = float2(0.0f, 0.0f);
                                                        uint _9722 = asuint(_9719.x);
                                                        uint _9732 = min((_205 + _9722), NULL_SLOT);
                                                        uint _10657;
                                                        uint _10658;
                                                        uint _10659;
                                                        if (0u == (8388608u & asuint(asfloat((rqc_id)))))
                                                        {
                                                            _10657 = _8248;
                                                            _10658 = uint(_9226 && (_9227 && (_9229 && (_9696 && _9697))));
                                                            _10659 = _9684;
                                                        }
                                                        else
                                                        {
                                                            uint _9844;
                                                            if (_9302)
                                                            {
                                                                _9844 = 0u;
                                                            }
                                                            else
                                                            {
                                                                uint _9746 = _9255 | 60u;
                                                                uint _9750 = min(((_9746 >> 16u) | _9265), 2097151u);
                                                                uint _9753 = min((_9750 << 3u), 2147483584u) >> 2u;
                                                                float2 _9760 = float2(0.0f, 0.0f);
                                                                uint _9763 = asuint(_9760.x);
                                                                uint _9773 = min((_205 + _9763), NULL_SLOT);
                                                                uint _9780 = (0u);
                                                                uint64_t _9784 = uint64_t(_8229 >> 3u) << 6ull;
                                                                uint64_t _9789 = uint64_t(asuint(asfloat(_9780))) << 8ull;
                                                                uint _9790 = uint(_9789);
                                                                uint _9793 = _9790 + uint(_9784);
                                                                uint _9805 = 48u | _9793;
                                                                uint _9810 = min(((_9805 >> 16u) | ((((uint(_9789 >> 32ull) + uint(_9784 >> 32ull)) + uint(_9226 && (_9227 && (_9229 && (_9261 && (_9262 && (_9696 && (_9697 && (_9793 < _9790))))))))) & 255u) << 16u)), 2097151u);
                                                                uint _9813 = min((_9810 << 3u), 2147483584u) >> 2u;
                                                                float2 _9820 = float2(0.0f, 0.0f);
                                                                uint _9823 = asuint(_9820.x);
                                                                uint _9833 = min((_205 + _9823), NULL_SLOT);
                                                                _9844 = asuint(asfloat(((rqc_geom << 8u)))) >> 8u;
                                                            }
                                                            uint _9846 = (_9844 + (16383u & _9299)) * 116u;
                                                            uint _9851 = asuint(asfloat(table_lists.Load<uint>((_1010 >> 2u) * 4 + 0)));
                                                            uint _9859 = asuint(asfloat(view_shifts.Load<uint>((min((min(_9851, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                                                            uint _9860 = _9846 + _9859;
                                                            uint _9863 = min(_9851, NULL_SLOT);
                                                            uint _9871 = _9846 + 4u;
                                                            uint _9872 = _9871 + _9859;
                                                            uint _9881 = _9846 + 12u;
                                                            uint _9882 = _9881 + _9859;
                                                            uint _9891 = _9846 + 16u;
                                                            uint _9892 = _9891 + _9859;
                                                            uint _9901 = _9846 + 68u;
                                                            uint _9902 = _9901 + _9859;
                                                            uint _9906 = min(((_9902 < _9859) ? _9901 : _9902), 2147483584u) >> 2u;
                                                            float4 _9919 = asfloat(uint4(heap_ByteAddressBuffer(_9863).Load<uint>(_9906 * 4 + 0), heap_ByteAddressBuffer(_9863).Load<uint>((_9906 + 1u) * 4 + 0), heap_ByteAddressBuffer(_9863).Load<uint>((_9906 + 2u) * 4 + 0), heap_ByteAddressBuffer(_9863).Load<uint>((_9906 + 3u) * 4 + 0)));
                                                            float _9923 = _9919.w;
                                                            uint _9924 = asuint(_9923);
                                                            uint _10044;
                                                            if (_9302)
                                                            {
                                                                _10044 = 4294967295u;
                                                            }
                                                            else
                                                            {
                                                                uint _9925 = _9255 | 60u;
                                                                uint _9926 = 7u & _8229;
                                                                uint _9930 = min(((_9925 >> 16u) | _9265), 2097151u);
                                                                uint _9933 = min((_9930 << 3u), 2147483584u) >> 2u;
                                                                float2 _9940 = float2(0.0f, 0.0f);
                                                                uint _9943 = asuint(_9940.x);
                                                                uint _9953 = min((_205 + _9943), NULL_SLOT);
                                                                uint _9960 = (0u);
                                                                uint64_t _9967 = uint64_t(_8229 >> 3u) << 6ull;
                                                                uint _9978 = (_9226 && (_9227 && (_9229 && (_9261 && (_9262 && (_9696 && (_9697 && (2u > _9926)))))))) ? ((_9926 << 2u) + 52u) : 52u;
                                                                uint _9979 = _9978 + uint(_9967);
                                                                uint64_t _9991 = uint64_t(asuint(asfloat(_9960))) << 8ull;
                                                                uint _9995 = _9979 + uint(_9991);
                                                                uint _10011 = min(((_9995 >> 16u) | (((((uint(_9967 >> 32ull) + uint(_9226 && (_9227 && (_9229 && (_9261 && (_9262 && (_9696 && (_9697 && (_9979 < _9978))))))))) + uint(_9991 >> 32ull)) + uint(_9226 && (_9227 && (_9229 && (_9261 && (_9262 && (_9696 && (_9697 && (_9995 < _9979))))))))) & 255u) << 16u)), 2097151u);
                                                                uint _10014 = min((_10011 << 3u), 2147483584u) >> 2u;
                                                                float2 _10021 = float2(0.0f, 0.0f);
                                                                uint _10024 = asuint(_10021.x);
                                                                uint _10034 = min((_205 + _10024), NULL_SLOT);
                                                                _10044 = asuint(asfloat((rqc_prim)));
                                                            }
                                                            precise float _10045 = 1.0f - _9246;
                                                            precise float _10047 = _10045 - _9249;
                                                            uint _10049 = min(((asuint(asfloat(heap_ByteAddressBuffer(_9863).Load<uint>((min(((_9882 < _9859) ? _9881 : _9882), 2147483584u) >> 2u) * 4 + 0))) << 5u) >> 5u), TITLE_LIMIT);
                                                            uint _10050 = min(_10049, NULL_SLOT);
                                                            uint _10054 = min((min(_10049, 2097151u) << 2u), 2147483584u);
                                                            uint _10061 = min(asuint(asfloat(view_shifts.Load<uint>((_10054 >> 2u) * 4 + 0))), 2147483584u) >> 2u;
                                                            float2 _10068 = asfloat(uint2(heap_ByteAddressBuffer(NonUniformResourceIndex(_10050)).Load<uint>(_10061 * 4 + 0), heap_ByteAddressBuffer(NonUniformResourceIndex(_10050)).Load<uint>((_10061 + 1u) * 4 + 0)));
                                                            uint _10075 = ((asuint(_10068.x) << 4u) & 2097136u) | 12u;
                                                            uint _10077 = (_10044 << 2u) + _10075;
                                                            uint _10082 = asuint(asfloat(view_shifts.Load<uint>((_10054 >> 2u) * 4 + 0)));
                                                            uint _10083 = _10077 + _10082;
                                                            uint _10091 = asuint(asfloat(heap_ByteAddressBuffer(NonUniformResourceIndex(_10050)).Load<uint>((min(((_10083 < _10082) ? _10077 : _10083), 2147483584u) >> 2u) * 4 + 0)));
                                                            uint _10098 = asuint(asfloat(view_shifts.Load<uint>((_10054 >> 2u) * 4 + 0)));
                                                            uint _10099 = 12u + (32752u & (_10091 >> 17u));
                                                            uint _10100 = _10099 + _10098;
                                                            uint _10104 = min(((_10100 < _10098) ? _10099 : _10100), 2147483584u) >> 2u;
                                                            float2 _10111 = asfloat(uint2(heap_ByteAddressBuffer(NonUniformResourceIndex(_10050)).Load<uint>(_10104 * 4 + 0), heap_ByteAddressBuffer(NonUniformResourceIndex(_10050)).Load<uint>((_10104 + 1u) * 4 + 0)));
                                                            uint _10124 = (_10075 + (asuint(_10068.y) << 2u)) + ((((asuint(_10111.x) << 2u) & 65536u) | (65535u & asuint(_10111.y))) << 1u);
                                                            uint _10126 = _10124 + (254u & (_10091 << 1u));
                                                            uint _10127 = 2147483644u & _10126;
                                                            uint _10132 = asuint(asfloat(view_shifts.Load<uint>((_10054 >> 2u) * 4 + 0)));
                                                            uint _10133 = _10127 + _10132;
                                                            uint _10141 = asuint(asfloat(heap_ByteAddressBuffer(NonUniformResourceIndex(_10050)).Load<uint>((min(((_10133 < _10132) ? _10127 : _10133), 2147483584u) >> 2u) * 4 + 0)));
                                                            uint _10148 = _10124 + (254u & (_10091 >> 6u));
                                                            uint _10155 = (_9226 && (_9227 && (_9229 && (_9696 && (_9697 && (1u == (1u & (_10126 >> 1u)))))))) ? (_10141 >> 16u) : (65535u & _10141);
                                                            uint _10156 = 2147483644u & _10148;
                                                            uint _10161 = asuint(asfloat(view_shifts.Load<uint>((_10054 >> 2u) * 4 + 0)));
                                                            uint _10162 = _10156 + _10161;
                                                            uint _10170 = asuint(asfloat(heap_ByteAddressBuffer(NonUniformResourceIndex(_10050)).Load<uint>((min(((_10162 < _10161) ? _10156 : _10162), 2147483584u) >> 2u) * 4 + 0)));
                                                            uint _10177 = _10124 + (254u & (_10091 >> 13u));
                                                            uint _10185 = 2147483644u & _10177;
                                                            uint _10190 = asuint(asfloat(view_shifts.Load<uint>((_10054 >> 2u) * 4 + 0)));
                                                            uint _10191 = _10185 + _10190;
                                                            uint _10199 = asuint(asfloat(heap_ByteAddressBuffer(NonUniformResourceIndex(_10050)).Load<uint>((min(((_10191 < _10190) ? _10185 : _10191), 2147483584u) >> 2u) * 4 + 0)));
                                                            uint _10204 = (asuint(asfloat(heap_ByteAddressBuffer(_9863).Load<uint>((min(((_9892 < _9859) ? _9891 : _9892), 2147483584u) >> 2u) * 4 + 0))) << 5u);
                                                            uint _10207 = min((_10204 >> 5u), TITLE_LIMIT);
                                                            uint _10208 = min(_10207, NULL_SLOT);
                                                            uint _10212 = min((min(_10207, 2097151u) << 2u), 2147483584u);
                                                            uint _10217 = asuint(asfloat(view_shifts.Load<uint>((_10212 >> 2u) * 4 + 0)));
                                                            uint _10218 = 12u + _10217;
                                                            uint _10226 = asuint(asfloat(heap_ByteAddressBuffer(_10208).Load<uint>((min(((_10218 < _10217) ? 12u : _10218), 2147483584u) >> 2u) * 4 + 0)));
                                                            uint _10229 = 33554428u & (_10226 >> 7u);
                                                            uint _10230 = (_10226 >> 3u);
                                                            uint _10232 = 65535u & _10199;
                                                            uint _10239 = (_9226 && (_9227 && (_9229 && (_9696 && (_9697 && (1u == (1u & (_10177 >> 1u)))))))) ? (_10199 >> 16u) : _10232;
                                                            bool _10247 = _9226 && (_9227 && (_9229 && (_9696 && (_9697 && (1u == (1u & (asuint(asfloat(heap_ByteAddressBuffer(_9863).Load<uint>((min(((_9872 < _9859) ? _9871 : _9872), 2147483584u) >> 2u) * 4 + 0))) >> 6u)))))));
                                                            uint _10248 = _10247 ? _10239 : _10155;
                                                            bool _10250 = 2u == (15u & _10226);
                                                            uint _10254 = ((60u & _10230) << 8u) >> 8u;
                                                            uint _10256 = (((_10248 << 8u) >> 8u) * _10254) + _10229;
                                                            uint _10278;
                                                            uint _10279;
                                                            if (_10250)
                                                            {
                                                                uint _10261 = asuint(asfloat(view_shifts.Load<uint>((_10212 >> 2u) * 4 + 0)));
                                                                uint _10262 = _10256 + _10261;
                                                                uint _10266 = min(((_10262 < _10261) ? _10256 : _10262), 2147483584u) >> 2u;
                                                                float2 _10273 = asfloat(uint2(heap_ByteAddressBuffer(_10208).Load<uint>(_10266 * 4 + 0), heap_ByteAddressBuffer(_10208).Load<uint>((_10266 + 1u) * 4 + 0)));
                                                                _10278 = asuint(_10273.x);
                                                                _10279 = asuint(_10273.y);
                                                            }
                                                            else
                                                            {
                                                                _10278 = _10256;
                                                                _10279 = _10226;
                                                            }
                                                            uint _10320;
                                                            uint _10321;
                                                            uint _10322;
                                                            if (_10250)
                                                            {
                                                                _10320 = _10278;
                                                                _10321 = _10279;
                                                                _10322 = _10155;
                                                            }
                                                            else
                                                            {
                                                                uint _10284 = asuint(asfloat(view_shifts.Load<uint>((_10212 >> 2u) * 4 + 0)));
                                                                uint _10285 = _10278 + _10284;
                                                                uint _10293 = asuint(asfloat(heap_ByteAddressBuffer(_10208).Load<uint>((min(((_10285 < _10284) ? _10278 : _10285), 2147483584u) >> 2u) * 4 + 0)));
                                                                precise float _10298 = float(int(uint(int((_10293 & 65535u) << 16u) >> int(16u)))) / 32767.0f;
                                                                precise float _10305 = float(int(uint(int(((_10293 >> 16u) & 65535u) << 16u) >> int(16u)))) / 32767.0f;
                                                                uint _10307 = 124u + _10284;
                                                                float _10314 = asfloat(heap_ByteAddressBuffer(_10208).Load<uint>((min(((_10307 < _10284) ? 124u : _10307), 2147483584u) >> 2u) * 4 + 0));
                                                                precise float _10316 = _10314 * max(_10298, -1.0f);
                                                                precise float _10318 = _10314 * max(_10305, -1.0f);
                                                                _10320 = asuint(_10316);
                                                                _10321 = asuint(_10318);
                                                                _10322 = asuint(_10314);
                                                            }
                                                            uint _10326 = (_10254 * ((((_9226 && (_9227 && (_9229 && (_9696 && (_9697 && (1u == (1u & (_10148 >> 1u)))))))) ? (_10170 >> 16u) : (65535u & _10170)) << 8u) >> 8u)) + _10229;
                                                            uint _10348;
                                                            uint _10349;
                                                            if (_10250)
                                                            {
                                                                uint _10331 = asuint(asfloat(view_shifts.Load<uint>((_10212 >> 2u) * 4 + 0)));
                                                                uint _10332 = _10326 + _10331;
                                                                uint _10336 = min(((_10332 < _10331) ? _10326 : _10332), 2147483584u) >> 2u;
                                                                float2 _10343 = asfloat(uint2(heap_ByteAddressBuffer(_10208).Load<uint>(_10336 * 4 + 0), heap_ByteAddressBuffer(_10208).Load<uint>((_10336 + 1u) * 4 + 0)));
                                                                _10348 = asuint(_10343.x);
                                                                _10349 = asuint(_10343.y);
                                                            }
                                                            else
                                                            {
                                                                _10348 = _10326;
                                                                _10349 = _10322;
                                                            }
                                                            uint _10390;
                                                            uint _10391;
                                                            uint _10392;
                                                            if (_10250)
                                                            {
                                                                _10390 = _10348;
                                                                _10391 = _10349;
                                                                _10392 = _10232;
                                                            }
                                                            else
                                                            {
                                                                uint _10354 = asuint(asfloat(view_shifts.Load<uint>((_10212 >> 2u) * 4 + 0)));
                                                                uint _10355 = _10348 + _10354;
                                                                uint _10363 = asuint(asfloat(heap_ByteAddressBuffer(_10208).Load<uint>((min(((_10355 < _10354) ? _10348 : _10355), 2147483584u) >> 2u) * 4 + 0)));
                                                                precise float _10368 = float(int(uint(int((_10363 & 65535u) << 16u) >> int(16u)))) / 32767.0f;
                                                                precise float _10375 = float(int(uint(int(((_10363 >> 16u) & 65535u) << 16u) >> int(16u)))) / 32767.0f;
                                                                uint _10377 = 124u + _10354;
                                                                float _10384 = asfloat(heap_ByteAddressBuffer(_10208).Load<uint>((min(((_10377 < _10354) ? 124u : _10377), 2147483584u) >> 2u) * 4 + 0));
                                                                precise float _10386 = _10384 * max(_10368, -1.0f);
                                                                precise float _10388 = _10384 * max(_10375, -1.0f);
                                                                _10390 = asuint(_10386);
                                                                _10391 = asuint(_10388);
                                                                _10392 = asuint(_10384);
                                                            }
                                                            uint _10396 = (_10254 * (((_10247 ? _10155 : _10239) << 8u) >> 8u)) + _10229;
                                                            uint _10418;
                                                            uint _10419;
                                                            if (_10250)
                                                            {
                                                                uint _10401 = asuint(asfloat(view_shifts.Load<uint>((_10212 >> 2u) * 4 + 0)));
                                                                uint _10402 = _10396 + _10401;
                                                                uint _10406 = min(((_10402 < _10401) ? _10396 : _10402), 2147483584u) >> 2u;
                                                                float2 _10413 = asfloat(uint2(heap_ByteAddressBuffer(_10208).Load<uint>(_10406 * 4 + 0), heap_ByteAddressBuffer(_10208).Load<uint>((_10406 + 1u) * 4 + 0)));
                                                                _10418 = asuint(_10413.x);
                                                                _10419 = asuint(_10413.y);
                                                            }
                                                            else
                                                            {
                                                                _10418 = _10392;
                                                                _10419 = _10248;
                                                            }
                                                            uint _10459;
                                                            uint _10460;
                                                            if (_10250)
                                                            {
                                                                _10459 = _10418;
                                                                _10460 = _10419;
                                                            }
                                                            else
                                                            {
                                                                uint _10424 = asuint(asfloat(view_shifts.Load<uint>((_10212 >> 2u) * 4 + 0)));
                                                                uint _10425 = 124u + _10424;
                                                                float _10432 = asfloat(heap_ByteAddressBuffer(_10208).Load<uint>((min(((_10425 < _10424) ? 124u : _10425), 2147483584u) >> 2u) * 4 + 0));
                                                                uint _10433 = _10396 + _10424;
                                                                uint _10441 = asuint(asfloat(heap_ByteAddressBuffer(_10208).Load<uint>((min(((_10433 < _10424) ? _10396 : _10433), 2147483584u) >> 2u) * 4 + 0)));
                                                                precise float _10446 = float(int(uint(int((_10441 & 65535u) << 16u) >> int(16u)))) / 32767.0f;
                                                                precise float _10453 = float(int(uint(int(((_10441 >> 16u) & 65535u) << 16u) >> int(16u)))) / 32767.0f;
                                                                precise float _10455 = _10432 * max(_10446, -1.0f);
                                                                precise float _10457 = _10432 * max(_10453, -1.0f);
                                                                _10459 = asuint(_10455);
                                                                _10460 = asuint(_10457);
                                                            }
                                                            uint _10461 = _9846 + 52u;
                                                            uint _10466 = asuint(asfloat(table_lists.Load<uint>((_1010 >> 2u) * 4 + 0)));
                                                            uint _10474 = asuint(asfloat(view_shifts.Load<uint>((min((min(_10466, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                                                            uint _10475 = _10461 + _10474;
                                                            uint _10478 = min(_10466, NULL_SLOT);
                                                            precise float _10486 = _6699 * _6699;
                                                            precise float _10488 = _9246 * asfloat(_10390);
                                                            precise float _10490 = _9246 * asfloat(_10391);
                                                            precise float _10491 = _6698 * _6698;
                                                            precise float _10492 = _10491 + _10486;
                                                            precise float _10494 = _10047 * asfloat(_10320);
                                                            precise float _10495 = _10494 + _10488;
                                                            precise float _10497 = _10047 * asfloat(_10321);
                                                            precise float _10498 = _10497 + _10490;
                                                            precise float _10500 = 0.0f + asfloat(_982);
                                                            precise float _10501 = _6700 * _6700;
                                                            precise float _10502 = _10501 + _10492;
                                                            precise float _10504 = _9249 * asfloat(_10459);
                                                            precise float _10505 = _10504 + _10495;
                                                            precise float _10507 = _9249 * asfloat(_10460);
                                                            precise float _10508 = _10507 + _10498;
                                                            precise float _10510 = _9919.x * _10505;
                                                            precise float _10511 = _10510 + _9919.z;
                                                            precise float _10512 = _9919.y * _10508;
                                                            precise float _10513 = _10512 + _9923;
                                                            precise float _10514 = sqrt(_10502) * 0.0f;
                                                            precise float _10515 = _10514 + 0.0f;
                                                            precise float _10516 = _10500 * _9223;
                                                            precise float _10517 = _10516 + _10515;
                                                            uint _10518 = asuint(asfloat(heap_ByteAddressBuffer(_10478).Load<uint>((min(((_10475 < _10474) ? _10461 : _10475), 2147483584u) >> 2u) * 4 + 0))) << 5u;
                                                            uint _10522;
                                                            // The lane's own texture (on the console a waterfall loop over the wave's textures).
                                                            {
                                                                uint _10523 = _10518;
                                                                uint _10530_dummy_parameter;
                                                                uint2 _10530 = spvTextureSize(heap_Texture2D_float4(NonUniformResourceIndex(min(min((_10523 >> 5u), TITLE_LIMIT), NULL_SLOT))), 0u, _10530_dummy_parameter);
                                                                uint _10533 = _10530.x - 1u;
                                                                _10522 = ((_10533 << 30u) >> 30u) | ((((_10533 >> 2u) & 16383u) | ((_10530.y - 1u) << 14u)) << 2u);
                                                            }
                                                            uint _10567;
                                                            // The lane's own texture (on the console a waterfall loop over the wave's textures).
                                                            {
                                                                uint _10550 = _10518;
                                                                uint _10557_dummy_parameter;
                                                                uint2 _10557 = spvTextureSize(heap_Texture2D_float4(NonUniformResourceIndex(min(min((_10550 >> 5u), TITLE_LIMIT), NULL_SLOT))), 0u, _10557_dummy_parameter);
                                                                _10567 = (((((_10557.x - 1u) >> 2u) & 16383u) | ((_10557.y - 1u) << 14u)) >> 14u) & 65535u;
                                                            }
                                                            uint _10585;
                                                            // The lane's own texture (on the console a waterfall loop over the wave's textures).
                                                            {
                                                                uint _10573 = _10518;
                                                                uint _10580;
                                                                spvTextureSize(heap_Texture2D_float4(NonUniformResourceIndex(min(min((_10573 >> 5u), TITLE_LIMIT), NULL_SLOT))), 0u, _10580);
                                                                _10585 = ((2415923116u | ((_10580 - 1u) << 16u)) >> 12u) & 15u;
                                                            }
                                                            uint _10588 = _10585 & 31u;
                                                            precise float _10591 = _10517 + _10517;
                                                            float _10593 = float(int((_10567 + 1u) >> _10588));
                                                            float _10595 = float(int((((_10522 << 16u) >> 16u) + 1u) >> _10588));
                                                            uint _10600 = asuint(_10595) | asuint(_10593);
                                                            precise float _10606 = 7.0f + log2(_10591);
                                                            float _10611 = ((asuint(_10606) & 2147483647u) == 0u) ? 0.0f : max(0.0f, _10606);
                                                            uint _10612 = asuint(_10611);
                                                            precise float _10613 = (-1.0f) + log2(((_10600 & 2147483647u) == 0u) ? asfloat(_10600) : min(_10595, _10593));
                                                            precise float _10614 = (-5.0f) + _10613;
                                                            float _10619 = ((asuint(_10614) & 2147483647u) == 0u) ? 0.0f : max(0.0f, _10614);
                                                            uint _10622 = _10612 | asuint(_10619);
                                                            bool _10632 = _9226 && (_9227 && (_9229 && (_9696 && (_9697 && (3u == (7u & asuint(asfloat(heap_ByteAddressBuffer(_9863).Load<uint>((min(((_9860 < _9859) ? _9846 : _9860), 2147483584u) >> 2u) * 4 + 0)))))))));
                                                            bool _10654 = _9226 && (_9227 && (_9229 && (_9696 && (_9697 && (0.100000001490116119384765625f <= heap_Texture2D_float4(NonUniformResourceIndex(min(min((_10518 >> 5u), TITLE_LIMIT), NULL_SLOT))).SampleLevel(_68, float2(_10511, _10513), asfloat(_10632 ? 1077936128u : asuint(((_10622 & 2147483647u) == 0u) ? asfloat(_10622) : min(_10611, _10619)))).w)))));
                                                            _10657 = _10654 ? _8248 : ((_10632 ? _879 : 1u) + _8248);
                                                            _10658 = uint(_10654);
                                                            _10659 = _10612;
                                                        }
                                                        _20400 = _10657;
                                                        _20401 = (_9226 && (_9227 && (_9229 && (_9696 && (_9697 && (0u != _10658)))))) ? 4294967295u : 0u;
                                                        _20402 = _10659;
                                                    }
                                                    else
                                                    {
                                                        _20400 = _8248;
                                                        _20401 = 4294967295u;
                                                        _20402 = _9684;
                                                    }
                                                    _10670 = _20400;
                                                    _10671 = _20401;
                                                    _10672 = _20402;
                                                }
                                                bool _10676 = _9226 && (_9227 && (_9229 && (4294967295u == _10671)));
                                                _10683 = _9685 ? asuint(((_9688 & 2147483647u) == 0u) ? asfloat(_9688) : min(asfloat(_8218), _9223)) : _8218;
                                                _10684 = _9677;
                                                _10685 = _9678;
                                                _10686 = _9679;
                                                _10687 = _9680;
                                                _10688 = _9681;
                                                _10689 = _9682;
                                                _10690 = _10670;
                                                _8218 = _10683;
                                                _8226 = _10684;
                                                _8234 = _10685;
                                                _8236 = _10686;
                                                _8242 = _10687;
                                                _8244 = _10688;
                                                _8246 = _10689;
                                                _8248 = _10690;
                                                if (_10676)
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
                                        _10948 = rq1_n;
                                        _10949 = _8218;
                                        _10950 = rq1_hit ? (rq1_front ? 254u : 255u) : 0u;
                                        _10951 = rq1_hit ? asuint(rq1_t) : 1176256512u;
                                        _10952 = rq1_hit ? 1u : 0u;
                                        _10953 = _8226;
                                        _10954 = rq1_hit ? asuint(rq1_bary.y) : 0u;
                                        _10955 = _8234;
                                        _10956 = _8236;
                                        _10957 = rq1_hit ? asuint(rq1_bary.x) : 0u;
                                        _10958 = rq1_hit ? 1u : 0u;
                                        _10959 = _8242;
                                        _10960 = _8244;
                                        _10961 = _8246;
                                        _10962 = 0u;  // walk state, not read (dead in the compiled program)
                                        _20612 = false;
                                        _19691 = true;
                                    }
                                    uint _20054;
                                    uint _20066;
                                    uint _20078;
                                    uint _20090;
                                    uint _20102;
                                    uint _20114;
                                    uint _20126;
                                    uint _20138;
                                    uint _20150;
                                    uint _20162;
                                    uint _20174;
                                    uint _20186;
                                    uint _20198;
                                    uint _20210;
                                    uint _20222;
                                    uint _20234;
                                    uint _20246;
                                    bool _20636;
                                    if (_19691)
                                    {
                                        float _10964 = asfloat(_10951);
                                        uint _10967 = (asfloat(_10959) <= _10964) ? _10953 : 31u;
                                        uint _10972 = uint(asfloat(_10949) <= _10964);
                                        uint _10975 = (asfloat(_10960) < _10964) ? _10961 : 0u;
                                        bool _10976 = 0u != _10952;
                                        uint _10977 = _10976 ? ((4u > (4u & _10952)) ? 1u : 2u) : 0u;
                                        bool _10978 = _1005 <= _10948;
                                        bool _10979 = 0u != _10977;
                                        bool _10980 = !_10979;
                                        uint _20053;
                                        uint _20065;
                                        uint _20077;
                                        uint _20089;
                                        uint _20101;
                                        uint _20113;
                                        uint _20125;
                                        uint _20137;
                                        uint _20149;
                                        uint _20161;
                                        uint _20173;
                                        uint _20185;
                                        uint _20197;
                                        uint _20209;
                                        uint _20221;
                                        uint _20233;
                                        uint _20245;
                                        if (_10978 ? false : _10980)
                                        {
                                            _20053 = _10975;
                                            _20065 = _10967;
                                            _20077 = 4294967295u;
                                            _20089 = _10977;
                                            _20101 = 0u;
                                            _20113 = 4294967295u;
                                            _20125 = 0u;
                                            _20137 = 4294967295u;
                                            _20149 = 0u;
                                            _20161 = 4294967295u;
                                            _20173 = 3212836864u;
                                            _20185 = 0u;
                                            _20197 = 0u;
                                            _20209 = _10972;
                                            _20221 = 0u;
                                            _20233 = 0u;
                                            _20245 = 0u;
                                        }
                                        else
                                        {
                                            uint _10983 = _203 & 4294967040u;
                                            uint64_t _10986 = uint64_t(_10958 >> 3u) << 6ull;
                                            uint _10987 = uint(_10986);
                                            uint _10990 = _10987 + _10983;
                                            bool _10991 = _10990 < _10987;
                                            uint _10994 = (_6643 & 255u) + uint(_10986 >> 32ull);
                                            uint _10996 = _10994 + uint(_10978 ? _10991 : (_10979 && _10991));
                                            bool _10997 = 0u != _10958;
                                            uint _10998 = 52u | _10990;
                                            uint _11001 = (_10996 & 255u) << 16u;
                                            uint _11003 = min(((_10998 >> 16u) | _11001), 2097151u);
                                            uint _11006 = min((_11003 << 3u), 2147483584u) >> 2u;
                                            float2 _11013 = float2(0.0f, 0.0f);
                                            uint _11016 = asuint(_11013.x);
                                            uint _11026 = min((_205 + _11016), NULL_SLOT);
                                            uint _11033 = (rq1_contrib);
                                            bool _11038 = _10976 ? (!_10997) : true;
                                            bool _11039 = _10979 ? _11038 : true;
                                            bool _11040 = _10978 ? _11038 : _11039;
                                            uint _11136;
                                            uint _11137;
                                            if (_11040)
                                            {
                                                _11136 = 0u;
                                                _11137 = _10996;
                                            }
                                            else
                                            {
                                                uint _11041 = 60u | _10990;
                                                uint _11045 = min(((_11041 >> 16u) | _11001), 2097151u);
                                                uint _11048 = min((_11045 << 3u), 2147483584u) >> 2u;
                                                float2 _11055 = float2(0.0f, 0.0f);
                                                uint _11058 = asuint(_11055.x);
                                                uint _11068 = min((_205 + _11058), NULL_SLOT);
                                                uint _11075 = (0u);
                                                uint64_t _11079 = uint64_t(_10952 >> 3u) << 6ull;
                                                uint _11080 = uint(_11079);
                                                uint64_t _11084 = uint64_t(asuint(asfloat(_11075))) << 8ull;
                                                uint _11085 = uint(_11084);
                                                uint _11088 = _11085 + _11080;
                                                bool _11091 = _10976 && (_10997 && (_11088 < _11085));
                                                uint _11097 = 48u | _11088;
                                                uint _11102 = min(((_11097 >> 16u) | ((((uint(_11084 >> 32ull) + uint(_11079 >> 32ull)) + uint(_10978 ? _11091 : (_10979 && _11091))) & 255u) << 16u)), 2097151u);
                                                uint _11105 = min((_11102 << 3u), 2147483584u) >> 2u;
                                                float2 _11112 = float2(0.0f, 0.0f);
                                                uint _11115 = asuint(_11112.x);
                                                uint _11125 = min((_205 + _11115), NULL_SLOT);
                                                _11136 = asuint(asfloat(((rq1_geom << 8u)))) >> 8u;
                                                _11137 = _11080;
                                            }
                                            uint _11235;
                                            uint _11236;
                                            uint _11237;
                                            if (_10978 || _11039)
                                            {
                                                _11235 = _10978 ? 1023u : 0u;
                                                _11236 = _11136;
                                                _11237 = 0u;
                                            }
                                            else
                                            {
                                                uint _11141 = 60u | _10990;
                                                uint _11142 = _10952 >> 3u;
                                                uint _11145 = min(((_11141 >> 16u) | _11001), 2097151u);
                                                uint _11148 = min((_11145 << 3u), 2147483584u) >> 2u;
                                                float2 _11155 = float2(0.0f, 0.0f);
                                                uint _11158 = asuint(_11155.x);
                                                uint _11168 = min((_205 + _11158), NULL_SLOT);
                                                uint _11175 = (0u);
                                                uint64_t _11179 = uint64_t(_11142) << 6ull;
                                                uint64_t _11184 = uint64_t(asuint(asfloat(_11175))) << 8ull;
                                                uint _11185 = uint(_11184);
                                                uint _11188 = _11185 + uint(_11179);
                                                uint _11196 = 48u | _11188;
                                                uint _11201 = min(((_11196 >> 16u) | ((((uint(_11184 >> 32ull) + uint(_11179 >> 32ull)) + uint(_10979 && (_10976 && (_10997 && (_11188 < _11185))))) & 255u) << 16u)), 2097151u);
                                                uint _11204 = min((_11201 << 3u), 2147483584u) >> 2u;
                                                float2 _11211 = float2(0.0f, 0.0f);
                                                uint _11214 = asuint(_11211.x);
                                                uint _11224 = min((_205 + _11214), NULL_SLOT);
                                                _11235 = asuint(asfloat(((rq1_geom << 8u)))) >> 8u;
                                                _11236 = _11196;
                                                _11237 = _11142;
                                            }
                                            uint _11812;
                                            uint _11813;
                                            uint _11814;
                                            uint _11815;
                                            if (_11040)
                                            {
                                                _11812 = _11236;
                                                _11813 = 0u;
                                                _11814 = _11137;
                                                _11815 = _11237;
                                            }
                                            else
                                            {
                                                uint _11238 = 7u & _10952;
                                                // The position reads: the committed hit's triangle in its bottom level's copy
                                                // (rq1_tri), when its instance has one.
                                                bool _11239 = rq1_tri != RT_NONE;
                                                rt_count(0u, true);
                                                rt_count(1u, _11239);
                                                bool _11240 = !_11239;
                                                uint _20253;
                                                uint _20256;
                                                uint _20259;
                                                uint _20262;
                                                if (_10978 ? _11240 : (_10979 ? _11240 : true))
                                                {
                                                    _20253 = _11236;
                                                    _20256 = 0u;
                                                    _20259 = _11137;
                                                    _20262 = _11237;
                                                }
                                                else
                                                {
                                                    uint _11243 = 60u | _10990;
                                                    uint _11246 = _11238 << 2u;
                                                    uint _11249 = min(((_11243 >> 16u) | _11001), 2097151u);
                                                    uint _11252 = min((_11249 << 3u), 2147483584u) >> 2u;
                                                    float2 _11259 = float2(0.0f, 0.0f);
                                                    uint _11262 = asuint(_11259.x);
                                                    uint _11272 = min((_205 + _11262), NULL_SLOT);
                                                    uint _11279 = (0u);
                                                    uint64_t _11283 = uint64_t(_10952 >> 3u) << 6ull;
                                                    uint64_t _11289 = uint64_t(asuint(asfloat(_11279))) << 8ull;
                                                    uint _11290 = uint(_11289);
                                                    uint _11292 = uint(_11289 >> 32ull);
                                                    uint _11293 = _11290 + uint(_11283);
                                                    uint _11295 = 60u | _11290;
                                                    bool _11298 = _10976 && (_10997 && (_11239 && (_11293 < _11290)));
                                                    uint _11303 = (_11292 + uint(_11283 >> 32ull)) + uint(_10978 ? _11298 : (_10979 && _11298));
                                                    uint _11304 = 60u | _11293;
                                                    uint _11309 = min(((_11295 >> 16u) | ((_11292 & 255u) << 16u)), 2097151u);
                                                    uint _11312 = min((_11309 << 3u), 2147483584u) >> 2u;
                                                    float2 _11319 = float2(0.0f, 0.0f);
                                                    uint _11322 = asuint(_11319.x);
                                                    uint _11332 = min((_205 + _11322), NULL_SLOT);
                                                    uint _11339 = (8355711u);
                                                    uint _11341 = asuint(asfloat(_11339));
                                                    uint _11346 = min(((_11304 >> 16u) | ((_11303 & 255u) << 16u)), 2097151u);
                                                    uint _11349 = min((_11346 << 3u), 2147483584u) >> 2u;
                                                    float2 _11356 = float2(0.0f, 0.0f);
                                                    uint _11359 = asuint(_11356.x);
                                                    uint _11369 = min((_205 + _11359), NULL_SLOT);
                                                    uint _11376 = (9u);
                                                    uint _11381 = asuint(asfloat(_11376)) >> ((24u & (_11238 << 3u)) & 31u);
                                                    uint _11383 = _11246 & 31u;
                                                    uint _11401 = ((1792u & ((1058u >> _11383) << 8u)) | ((1127293456u >> _11383) & 7u)) | (112u & ((1127293456u >> ((28u & (16u + _11246)) & 31u)) << 4u));
                                                    uint _11415 = 12u * ((((_11401 >> ((12u & _11381) & 31u)) & 7u) << 8u) >> 8u);
                                                    uint _11418 = 12u * ((((_11401 >> ((12u & (_11381 << 2u)) & 31u)) & 7u) << 8u) >> 8u);
                                                    uint _11421 = 12u * ((((_11401 >> ((12u & ((66072u >> ((30u & (_11381 << 1u)) & 31u)) << 2u)) & 31u)) & 7u) << 8u) >> 8u);
                                                    uint _11422 = _11418 + _11293;
                                                    bool _11426 = _10976 && (_10997 && (_11239 && (_11422 < _11418)));
                                                    uint _11431 = _11421 + _11293;
                                                    bool _11435 = _10976 && (_10997 && (_11239 && (_11431 < _11421)));
                                                    uint _11440 = _11415 + _11293;
                                                    bool _11444 = _10976 && (_10997 && (_11239 && (_11440 < _11415)));
                                                    uint _11453 = min(((_11422 >> 16u) | (((_11303 + uint(_10978 ? _11426 : (_10979 && _11426))) & 255u) << 16u)), 2097151u);
                                                    uint _11456 = min((_11453 << 3u), 2147483584u) >> 2u;
                                                    float2 _11463 = float2(0.0f, 0.0f);
                                                    uint _11466 = asuint(_11463.x);
                                                    uint _11476 = min((_205 + _11466), NULL_SLOT);
                                                    uint _11481 = min((asuint(_11463.y) + (_11422 & 65535u)), 2147483584u) >> 2u;
                                                    uint _11483 = rt_pool.Load(rq1_tri + 12u);
                                                    uint _11486 = rt_pool.Load(rq1_tri + 12u + 4u);
                                                    uint _11489 = rt_pool.Load(rq1_tri + 12u + 8u);
                                                    float3 _11491 = asfloat(uint3(_11483, _11486, _11489));
                                                    float _11492 = _11491.x;
                                                    float _11494 = _11491.y;
                                                    float _11496 = _11491.z;
                                                    uint _11502 = min(((_11431 >> 16u) | (((_11303 + uint(_10978 ? _11435 : (_10979 && _11435))) & 255u) << 16u)), 2097151u);
                                                    uint _11505 = min((_11502 << 3u), 2147483584u) >> 2u;
                                                    float2 _11512 = float2(0.0f, 0.0f);
                                                    uint _11515 = asuint(_11512.x);
                                                    uint _11525 = min((_205 + _11515), NULL_SLOT);
                                                    uint _11530 = min((asuint(_11512.y) + (_11431 & 65535u)), 2147483584u) >> 2u;
                                                    uint _11532 = rt_pool.Load(rq1_tri + 0u);
                                                    uint _11535 = rt_pool.Load(rq1_tri + 0u + 4u);
                                                    uint _11538 = rt_pool.Load(rq1_tri + 0u + 8u);
                                                    float3 _11540 = asfloat(uint3(_11532, _11535, _11538));
                                                    float _11541 = _11540.x;
                                                    float _11543 = _11540.y;
                                                    float _11545 = _11540.z;
                                                    uint _11552 = min(((_11440 >> 16u) | (((_11303 + uint(_10978 ? _11444 : (_10979 && _11444))) & 255u) << 16u)), 2097151u);
                                                    uint _11555 = min((_11552 << 3u), 2147483584u) >> 2u;
                                                    float2 _11562 = float2(0.0f, 0.0f);
                                                    uint _11565 = asuint(_11562.x);
                                                    uint _11575 = min((_205 + _11565), NULL_SLOT);
                                                    uint _11580 = min((asuint(_11562.y) + (_11440 & 65535u)), 2147483584u) >> 2u;
                                                    float3 _11590 = asfloat(rt_pool.Load3(rq1_tri + 24u));
                                                    rt_count(2u, !(dot(cross(_11491 - _11540, _11590 - _11540), cross(_11491 - _11540, _11590 - _11540)) > 0.0f));
                                                    float _11591 = _11590.x;
                                                    float _11593 = _11590.y;
                                                    float _11595 = _11590.z;
                                                    bool _11597 = !(16777215u < _11341);
                                                    bool _11599 = _10978 ? _11597 : (_10979 ? _11597 : true);
                                                    uint _11640;
                                                    uint _11641;
                                                    uint _11642;
                                                    uint _11643;
                                                    uint _11644;
                                                    uint _11645;
                                                    uint _11646;
                                                    uint _11647;
                                                    uint _11648;
                                                    if (_11599)
                                                    {
                                                        _11640 = asuint(_11541);
                                                        _11641 = asuint(_11543);
                                                        _11642 = asuint(_11545);
                                                        _11643 = asuint(_11492);
                                                        _11644 = asuint(_11494);
                                                        _11645 = asuint(_11496);
                                                        _11646 = asuint(_11591);
                                                        _11647 = asuint(_11593);
                                                        _11648 = asuint(_11595);
                                                    }
                                                    else
                                                    {
                                                        bool _11600 = int(0u) > int(_11341);
                                                        bool _11602 = _10978 ? _11600 : (_10979 && _11600);
                                                        uint _11606 = _11602 ? (16711422u - (_11602 ? (16777215u & _11341) : 1065353216u)) : 1065353216u;
                                                        float _11619 = asfloat(_11602 ? (2139095040u & (_11602 ? (_11606 << 23u) : 1065353216u)) : 1065353216u);
                                                        precise float _11620 = _11541 * _11619;
                                                        float _11622 = asfloat(_11602 ? (2139095040u & (_11602 ? (_11606 << 15u) : _10962)) : 1065353216u);
                                                        precise float _11623 = _11543 * _11622;
                                                        float _11625 = asfloat(_11602 ? (2139095040u & (_11602 ? (_11606 << 7u) : 1065353216u)) : 1065353216u);
                                                        precise float _11626 = _11545 * _11625;
                                                        precise float _11628 = _11492 * _11619;
                                                        precise float _11630 = _11494 * _11622;
                                                        precise float _11632 = _11496 * _11625;
                                                        precise float _11634 = _11591 * _11619;
                                                        precise float _11636 = _11593 * _11622;
                                                        precise float _11638 = _11595 * _11625;
                                                        _11640 = asuint(_11620);
                                                        _11641 = asuint(_11623);
                                                        _11642 = asuint(_11626);
                                                        _11643 = asuint(_11628);
                                                        _11644 = asuint(_11630);
                                                        _11645 = asuint(_11632);
                                                        _11646 = asuint(_11634);
                                                        _11647 = asuint(_11636);
                                                        _11648 = asuint(_11638);
                                                    }
                                                    float _11650 = asfloat(_11641);
                                                    precise float _11651 = asfloat(_11647) - _11650;
                                                    precise float _11653 = asfloat(_11644) - _11650;
                                                    float _11655 = asfloat(_11640);
                                                    precise float _11656 = asfloat(_11643) - _11655;
                                                    precise float _11658 = asfloat(_11646) - _11655;
                                                    float _11660 = asfloat(_11642);
                                                    precise float _11661 = asfloat(_11645) - _11660;
                                                    precise float _11662 = _11651 * _11651;
                                                    precise float _11663 = _11653 * _11653;
                                                    precise float _11665 = asfloat(_11648) - _11660;
                                                    precise float _11666 = _11658 * _11658;
                                                    precise float _11667 = _11666 + _11662;
                                                    precise float _11668 = _11656 * _11656;
                                                    precise float _11669 = _11668 + _11663;
                                                    precise float _11670 = _11665 * _11665;
                                                    precise float _11671 = _11670 + _11667;
                                                    precise float _11672 = _11661 * _11661;
                                                    precise float _11673 = _11672 + _11669;
                                                    float _11674 = rsqrt(_11671);
                                                    float _11675 = rsqrt(_11673);
                                                    precise float _11676 = _11665 * _11674;
                                                    precise float _11677 = _11658 * _11674;
                                                    precise float _11678 = _11651 * _11674;
                                                    precise float _11679 = _11656 * _11675;
                                                    precise float _11680 = _11661 * _11675;
                                                    precise float _11681 = _11653 * _11675;
                                                    precise float _11682 = _11679 * _11676;
                                                    precise float _11683 = _11680 * _11678;
                                                    precise float _11684 = (-0.0f) - _11682;
                                                    precise float _11685 = _11680 * _11677;
                                                    precise float _11686 = _11685 + _11684;
                                                    precise float _11687 = _11681 * _11677;
                                                    precise float _11688 = (-0.0f) - _11683;
                                                    precise float _11689 = _11681 * _11676;
                                                    precise float _11690 = _11689 + _11688;
                                                    precise float _11691 = _11686 * _11686;
                                                    precise float _11692 = (-0.0f) - _11687;
                                                    precise float _11693 = _11679 * _11678;
                                                    precise float _11694 = _11693 + _11692;
                                                    precise float _11695 = _11690 * _11690;
                                                    precise float _11696 = _11695 + _11691;
                                                    precise float _11697 = _11694 * _11694;
                                                    precise float _11698 = _11697 + _11696;
                                                    float _11699 = rsqrt(_11698);
                                                    precise float _11700 = _11699 * _11690;
                                                    uint _11701 = asuint(_11700);
                                                    precise float _11702 = _11699 * _11686;
                                                    uint _11703 = asuint(_11702);
                                                    precise float _11704 = _11699 * _11694;
                                                    uint _11705 = asuint(_11704);
                                                    uint _20252;
                                                    uint _20258;
                                                    uint _20261;
                                                    if (_11599)
                                                    {
                                                        _20252 = _11705;
                                                        _20258 = _11703;
                                                        _20261 = _11701;
                                                    }
                                                    else
                                                    {
                                                        uint _11707 = (_11341 >> 24u) & 63u;
                                                        bool _11709 = !(0u != _11707);
                                                        uint _20251;
                                                        uint _20257;
                                                        uint _20260;
                                                        if (_10978 ? _11709 : (_10979 ? _11709 : true))
                                                        {
                                                            _20251 = _11705;
                                                            _20257 = _11703;
                                                            _20260 = _11701;
                                                        }
                                                        else
                                                        {
                                                            uint _11715 = (9u * ((_11707 << 8u) >> 8u)) << 2u;
                                                            uint _11716 = _11715 + 31576u;
                                                            uint _11721 = (_11716 - 29272u) >> 2u;
                                                            uint _11728 = ((_11716 + 4u) - 29272u) >> 2u;
                                                            uint _11735 = ((_11716 + 8u) - 29272u) >> 2u;
                                                            uint _11742 = ((_11716 + 12u) - 29272u) >> 2u;
                                                            uint _11747 = 31592u + _11715;
                                                            uint _11750 = (_11747 - 29272u) >> 2u;
                                                            uint _11757 = ((_11747 + 4u) - 29272u) >> 2u;
                                                            uint _11764 = ((_11747 + 8u) - 29272u) >> 2u;
                                                            uint _11771 = ((_11747 + 12u) - 29272u) >> 2u;
                                                            uint _11777 = ((_11715 + 31608u) - 29272u) >> 2u;
                                                            precise float _11783 = _11700 * asfloat(_138[(_11735 > 1193u) ? 1193u : _11735]);
                                                            precise float _11785 = _11700 * asfloat(_138[(_11728 > 1193u) ? 1193u : _11728]);
                                                            precise float _11787 = _11700 * asfloat(_138[(_11721 > 1193u) ? 1193u : _11721]);
                                                            precise float _11789 = asfloat(_138[(_11757 > 1193u) ? 1193u : _11757]) * _11702;
                                                            precise float _11790 = _11789 + _11783;
                                                            precise float _11792 = asfloat(_138[(_11750 > 1193u) ? 1193u : _11750]) * _11702;
                                                            precise float _11793 = _11792 + _11785;
                                                            precise float _11795 = asfloat(_138[(_11742 > 1193u) ? 1193u : _11742]) * _11702;
                                                            precise float _11796 = _11795 + _11787;
                                                            precise float _11798 = asfloat(_138[(_11777 > 1193u) ? 1193u : _11777]) * _11704;
                                                            precise float _11799 = _11798 + _11790;
                                                            precise float _11802 = asfloat(_138[(_11771 > 1193u) ? 1193u : _11771]) * _11704;
                                                            precise float _11803 = _11802 + _11793;
                                                            precise float _11806 = asfloat(_138[(_11764 > 1193u) ? 1193u : _11764]) * _11704;
                                                            precise float _11807 = _11806 + _11796;
                                                            _20251 = asuint(_11799);
                                                            _20257 = asuint(_11803);
                                                            _20260 = asuint(_11807);
                                                        }
                                                        _20252 = _20251;
                                                        _20258 = _20257;
                                                        _20261 = _20260;
                                                    }
                                                    _20253 = _20252;
                                                    _20256 = 4294967295u;
                                                    _20259 = _20258;
                                                    _20262 = _20261;
                                                }
                                                _11812 = _20253;
                                                _11813 = _20256;
                                                _11814 = _20259;
                                                _11815 = _20262;
                                            }
                                            bool _11816 = 4294967295u == _11813;
                                            bool _11817 = !_11816;
                                            uint _11984;
                                            uint _11985;
                                            uint _11986;
                                            if (_10978 ? _11817 : (_10979 ? _11817 : true))
                                            {
                                                _11984 = 0u;
                                                _11985 = 0u;
                                                _11986 = 0u;
                                            }
                                            else
                                            {
                                                uint _11820 = 16u | _10990;
                                                uint _11821 = 32u | _10990;
                                                uint _11824 = min(((_10990 >> 16u) | _11001), 2097151u);
                                                uint _11827 = min((_11824 << 3u), 2147483584u) >> 2u;
                                                float2 _11834 = float2(0.0f, 0.0f);
                                                uint _11837 = asuint(_11834.x);
                                                uint _11847 = min((_205 + _11837), NULL_SLOT);
                                                uint _11852 = min((asuint(_11834.y) + (_10990 & 65535u)), 2147483584u) >> 2u;
                                                uint _11854 = (asuint(rq1_o2w[0][0]));
                                                uint _11857 = (asuint(rq1_o2w[0][1]));
                                                uint _11860 = (asuint(rq1_o2w[0][2]));
                                                float3 _11862 = asfloat(uint3(_11854, _11857, _11860));
                                                uint _11869 = min(((_11820 >> 16u) | _11001), 2097151u);
                                                uint _11872 = min((_11869 << 3u), 2147483584u) >> 2u;
                                                float2 _11879 = float2(0.0f, 0.0f);
                                                uint _11882 = asuint(_11879.x);
                                                uint _11892 = min((_205 + _11882), NULL_SLOT);
                                                uint _11897 = min((asuint(_11879.y) + (_11820 & 65535u)), 2147483584u) >> 2u;
                                                uint _11899 = (asuint(rq1_o2w[1][0]));
                                                uint _11902 = (asuint(rq1_o2w[1][1]));
                                                uint _11905 = (asuint(rq1_o2w[1][2]));
                                                float3 _11907 = asfloat(uint3(_11899, _11902, _11905));
                                                uint _11913 = min(((_11821 >> 16u) | _11001), 2097151u);
                                                uint _11916 = min((_11913 << 3u), 2147483584u) >> 2u;
                                                float2 _11923 = float2(0.0f, 0.0f);
                                                uint _11926 = asuint(_11923.x);
                                                uint _11936 = min((_205 + _11926), NULL_SLOT);
                                                uint _11941 = min((asuint(_11923.y) + (_11821 & 65535u)), 2147483584u) >> 2u;
                                                float3 _11951 = asfloat(uint3((asuint(rq1_o2w[2][0])), (asuint(rq1_o2w[2][1])), (asuint(rq1_o2w[2][2]))));
                                                float _11955 = asfloat(_11815);
                                                precise float _11956 = _11955 * _11862.x;
                                                precise float _11957 = _11955 * _11907.x;
                                                precise float _11958 = _11955 * _11951.x;
                                                float _11959 = asfloat(_11814);
                                                precise float _11960 = _11862.y * _11959;
                                                precise float _11961 = _11960 + _11956;
                                                precise float _11962 = _11907.y * _11959;
                                                precise float _11963 = _11962 + _11957;
                                                precise float _11964 = _11951.y * _11959;
                                                precise float _11965 = _11964 + _11958;
                                                bool _11966 = _11816 && (254u == _10950);
                                                float _11970 = asfloat(_11812);
                                                precise float _11971 = _11862.z * _11970;
                                                precise float _11972 = _11971 + _11961;
                                                precise float _11973 = _11907.z * _11970;
                                                precise float _11974 = _11973 + _11963;
                                                precise float _11975 = _11951.z * _11970;
                                                precise float _11976 = _11975 + _11965;
                                                float _11977 = asfloat((_10978 ? _11966 : (_10979 && _11966)) ? 1065353216u : 3212836864u);
                                                precise float _11978 = _11977 * _11972;
                                                precise float _11980 = _11977 * _11974;
                                                precise float _11982 = _11977 * _11976;
                                                _11984 = asuint(_11980);
                                                _11985 = asuint(_11978);
                                                _11986 = asuint(_11982);
                                            }
                                            uint _12144;
                                            uint _12145;
                                            uint _12146;
                                            uint _12147;
                                            uint _12148;
                                            uint _12149;
                                            if (_10978 || _10980)
                                            {
                                                _12144 = _10990;
                                                _12145 = 0u;
                                                _12146 = 4294967295u;
                                                _12147 = 0u;
                                                _12148 = 4294967295u;
                                                _12149 = 3212836864u;
                                            }
                                            else
                                            {
                                                uint _11988 = _10983 | 112u;
                                                uint _11989 = _11988 + _10987;
                                                uint _11997 = min(((_11989 >> 16u) | (((_10994 + uint(_11989 < _11988)) & 255u) << 16u)), 2097151u);
                                                uint _12000 = min((_11997 << 3u), 2147483584u) >> 2u;
                                                float2 _12007 = float2(0.0f, 0.0f);
                                                uint _12010 = asuint(_12007.x);
                                                uint _12020 = min((_205 + _12010), NULL_SLOT);
                                                uint _12027 = (rq1_index);
                                                uint _12135;
                                                uint _12136;
                                                if (_11038)
                                                {
                                                    _12135 = _10990;
                                                    _12136 = 4294967295u;
                                                }
                                                else
                                                {
                                                    uint _12031 = 60u | _10990;
                                                    uint _12032 = 7u & _10952;
                                                    uint _12036 = min(((_12031 >> 16u) | _11001), 2097151u);
                                                    uint _12039 = min((_12036 << 3u), 2147483584u) >> 2u;
                                                    float2 _12046 = float2(0.0f, 0.0f);
                                                    uint _12049 = asuint(_12046.x);
                                                    uint _12059 = min((_205 + _12049), NULL_SLOT);
                                                    uint _12066 = (0u);
                                                    uint64_t _12073 = uint64_t(_10952 >> 3u) << 6ull;
                                                    uint _12079 = (_10976 && (_10997 && (2u > _12032))) ? ((_12032 << 2u) + 52u) : 52u;
                                                    uint _12080 = _12079 + uint(_12073);
                                                    uint64_t _12087 = uint64_t(asuint(asfloat(_12066))) << 8ull;
                                                    uint _12091 = _12080 + uint(_12087);
                                                    uint _12102 = min(((_12091 >> 16u) | (((((uint(_12073 >> 32ull) + uint(_10976 && (_10997 && (_12080 < _12079)))) + uint(_12087 >> 32ull)) + uint(_10976 && (_10997 && (_12091 < _12080)))) & 255u) << 16u)), 2097151u);
                                                    uint _12105 = min((_12102 << 3u), 2147483584u) >> 2u;
                                                    float2 _12112 = float2(0.0f, 0.0f);
                                                    uint _12115 = asuint(_12112.x);
                                                    uint _12125 = min((_205 + _12115), NULL_SLOT);
                                                    _12135 = _12091;
                                                    _12136 = asuint(asfloat((rq1_prim)));
                                                }
                                                precise float _12139 = 0.0f + _10964;
                                                _12144 = _12135;
                                                _12145 = (asfloat(_10956) <= _10964) ? _10955 : 0u;
                                                _12146 = 65535u & asuint(asfloat(_12027));
                                                _12147 = uint(254u == _10950);
                                                _12148 = _12136;
                                                _12149 = asuint(_12139);
                                            }
                                            _20053 = _10975;
                                            _20065 = _10967;
                                            _20077 = _11235;
                                            _20089 = _12144;
                                            _20101 = _12145;
                                            _20113 = _12146;
                                            _20125 = _10954;
                                            _20137 = _11136 + (16777215u & asuint(asfloat(_11033)));
                                            _20149 = _12147;
                                            _20161 = _12148;
                                            _20173 = _12149;
                                            _20185 = 1u;
                                            _20197 = _10957;
                                            _20209 = _10972;
                                            _20221 = _11984;
                                            _20233 = _11985;
                                            _20245 = _11986;
                                        }
                                        _20054 = _20053;
                                        _20066 = _20065;
                                        _20078 = _20077;
                                        _20090 = _20089;
                                        _20102 = _20101;
                                        _20114 = _20113;
                                        _20126 = _20125;
                                        _20138 = _20137;
                                        _20150 = _20149;
                                        _20162 = _20161;
                                        _20174 = _20173;
                                        _20186 = _20185;
                                        _20198 = _20197;
                                        _20210 = _20209;
                                        _20222 = _20221;
                                        _20234 = _20233;
                                        _20246 = _20245;
                                        _20636 = true;
                                    }
                                    else
                                    {
                                        _20054 = _591;
                                        _20066 = _591;
                                        _20078 = _591;
                                        _20090 = _591;
                                        _20102 = _591;
                                        _20114 = _591;
                                        _20126 = _591;
                                        _20138 = _591;
                                        _20150 = _591;
                                        _20162 = _591;
                                        _20174 = _591;
                                        _20186 = _591;
                                        _20198 = _591;
                                        _20210 = _591;
                                        _20222 = _591;
                                        _20234 = _591;
                                        _20246 = _591;
                                        _20636 = false;
                                    }
                                    _20055 = _20054;
                                    _20067 = _20066;
                                    _20079 = _20078;
                                    _20091 = _20090;
                                    _20103 = _20102;
                                    _20115 = _20114;
                                    _20127 = _20126;
                                    _20139 = _20138;
                                    _20151 = _20150;
                                    _20163 = _20162;
                                    _20175 = _20174;
                                    _20187 = _20186;
                                    _20199 = _20198;
                                    _20211 = _20210;
                                    _20223 = _20222;
                                    _20235 = _20234;
                                    _20247 = _20246;
                                    _20613 = _20612;
                                    _20637 = _20636;
                                }
                                _20056 = _20055;
                                _20068 = _20067;
                                _20080 = _20079;
                                _20092 = _20091;
                                _20104 = _20103;
                                _20116 = _20115;
                                _20128 = _20127;
                                _20140 = _20139;
                                _20152 = _20151;
                                _20164 = _20163;
                                _20176 = _20175;
                                _20188 = _20187;
                                _20200 = _20199;
                                _20212 = _20211;
                                _20224 = _20223;
                                _20236 = _20235;
                                _20248 = _20247;
                                _20614 = _20613;
                                _20638 = _20637;
                            }
                            _20057 = _20056;
                            _20069 = _20068;
                            _20081 = _20080;
                            _20093 = _20092;
                            _20105 = _20104;
                            _20117 = _20116;
                            _20129 = _20128;
                            _20141 = _20140;
                            _20153 = _20152;
                            _20165 = _20164;
                            _20177 = _20176;
                            _20189 = _20188;
                            _20201 = _20200;
                            _20213 = _20212;
                            _20225 = _20224;
                            _20237 = _20236;
                            _20249 = _20248;
                            _20615 = _20614;
                            _20639 = _20638;
                        }
                        _20058 = _20057;
                        _20070 = _20069;
                        _20082 = _20081;
                        _20094 = _20093;
                        _20106 = _20105;
                        _20118 = _20117;
                        _20130 = _20129;
                        _20142 = _20141;
                        _20154 = _20153;
                        _20166 = _20165;
                        _20178 = _20177;
                        _20190 = _20189;
                        _20202 = _20201;
                        _20214 = _20213;
                        _20226 = _20225;
                        _20238 = _20237;
                        _20250 = _20249;
                        _20616 = _20615;
                        _20640 = _20639;
                    }
                    _12166 = _20058;
                    _12167 = _20070;
                    _12168 = _20082;
                    _12169 = _20094;
                    _12170 = _20106;
                    _12171 = _20118;
                    _12172 = _20130;
                    _12173 = _20142;
                    _12174 = _20154;
                    _12175 = _20166;
                    _12176 = _20178;
                    _12177 = _20190;
                    _12178 = _20202;
                    _12179 = _20214;
                    _12180 = _20226;
                    _12181 = _20238;
                    _12182 = _20250;
                    _20617 = _20616;
                    _19689 = _20640;
                }
                else
                {
                    uint _20052;
                    uint _20064;
                    uint _20076;
                    uint _20088;
                    uint _20100;
                    uint _20112;
                    uint _20124;
                    uint _20136;
                    uint _20148;
                    uint _20160;
                    uint _20172;
                    uint _20184;
                    uint _20196;
                    uint _20208;
                    uint _20220;
                    uint _20232;
                    uint _20244;
                    bool _20609;
                    bool _20634;
                    if (_1045 || (_1067 || _1089))
                    {
                        _20052 = 0u;
                        _20064 = 31u;
                        _20076 = 4294967295u;
                        _20088 = _879;
                        _20100 = 0u;
                        _20112 = 4294967295u;
                        _20124 = 0u;
                        _20136 = 4294967295u;
                        _20148 = 0u;
                        _20160 = 4294967295u;
                        _20172 = 3212836864u;
                        _20184 = 0u;
                        _20196 = 0u;
                        _20208 = 0u;
                        _20220 = 0u;
                        _20232 = 0u;
                        _20244 = 0u;
                        _20609 = false;
                        _20634 = true;
                    }
                    else
                    {
                        uint _20051;
                        uint _20063;
                        uint _20075;
                        uint _20087;
                        uint _20099;
                        uint _20111;
                        uint _20123;
                        uint _20135;
                        uint _20147;
                        uint _20159;
                        uint _20171;
                        uint _20183;
                        uint _20195;
                        uint _20207;
                        uint _20219;
                        uint _20231;
                        uint _20243;
                        bool _20608;
                        bool _20633;
                        if ((((516u >> _1042) & 1u) != 0u) || ((((516u >> _1064) & 1u) != 0u) || (((516u >> _1086) & 1u) != 0u)))
                        {
                            _20051 = 0u;
                            _20063 = 31u;
                            _20075 = 4294967295u;
                            _20087 = _879;
                            _20099 = 0u;
                            _20111 = 4294967295u;
                            _20123 = 0u;
                            _20135 = 4294967295u;
                            _20147 = 0u;
                            _20159 = 4294967295u;
                            _20171 = 3212836864u;
                            _20183 = 0u;
                            _20195 = 0u;
                            _20207 = 0u;
                            _20219 = 0u;
                            _20231 = 0u;
                            _20243 = 0u;
                            _20608 = false;
                            _20633 = true;
                        }
                        else
                        {
                            uint _1105 = (_827 >> 23u) & 255u;
                            bool _1109 = _1105 == 255u;
                            bool _1110 = (_827 & 8388607u) == 0u;
                            uint _1115 = _1109 ? 9u : ((_1105 == 0u) ? (_1110 ? 6u : 7u) : 8u);
                            uint _1122 = ((!_1110) && _1109) ? uint((_827 & 4194304u) != 0u) : (((_827 >> 31u) != 0u) ? (11u - _1115) : _1115);
                            uint _1127 = (_831 >> 23u) & 255u;
                            bool _1131 = _1127 == 255u;
                            bool _1132 = (_831 & 8388607u) == 0u;
                            uint _1137 = _1131 ? 9u : ((_1127 == 0u) ? (_1132 ? 6u : 7u) : 8u);
                            uint _1144 = ((!_1132) && _1131) ? uint((_831 & 4194304u) != 0u) : (((_831 >> 31u) != 0u) ? (11u - _1137) : _1137);
                            uint _1149 = (_835 >> 23u) & 255u;
                            bool _1153 = _1149 == 255u;
                            bool _1154 = (_835 & 8388607u) == 0u;
                            uint _1159 = _1153 ? 9u : ((_1149 == 0u) ? (_1154 ? 6u : 7u) : 8u);
                            uint _1166 = ((!_1154) && _1153) ? uint((_835 & 4194304u) != 0u) : (((_835 >> 31u) != 0u) ? (11u - _1159) : _1159);
                            uint _20050;
                            uint _20062;
                            uint _20074;
                            uint _20086;
                            uint _20098;
                            uint _20110;
                            uint _20122;
                            uint _20134;
                            uint _20146;
                            uint _20158;
                            uint _20170;
                            uint _20182;
                            uint _20194;
                            uint _20206;
                            uint _20218;
                            uint _20230;
                            uint _20242;
                            bool _20607;
                            bool _20632;
                            if ((((3u >> _1122) & 1u) != 0u) || ((((3u >> _1144) & 1u) != 0u) || (((3u >> _1166) & 1u) != 0u)))
                            {
                                _20050 = 0u;
                                _20062 = 31u;
                                _20074 = 4294967295u;
                                _20086 = _879;
                                _20098 = 0u;
                                _20110 = 4294967295u;
                                _20122 = 0u;
                                _20134 = 4294967295u;
                                _20146 = 0u;
                                _20158 = 4294967295u;
                                _20170 = 3212836864u;
                                _20182 = 0u;
                                _20194 = 0u;
                                _20206 = 0u;
                                _20218 = 0u;
                                _20230 = 0u;
                                _20242 = 0u;
                                _20607 = false;
                                _20632 = true;
                            }
                            else
                            {
                                uint _20049;
                                uint _20061;
                                uint _20073;
                                uint _20085;
                                uint _20097;
                                uint _20109;
                                uint _20121;
                                uint _20133;
                                uint _20145;
                                uint _20157;
                                uint _20169;
                                uint _20181;
                                uint _20193;
                                uint _20205;
                                uint _20217;
                                uint _20229;
                                uint _20241;
                                bool _20606;
                                bool _20631;
                                if ((((516u >> _1122) & 1u) != 0u) || ((((516u >> _1144) & 1u) != 0u) || (((516u >> _1166) & 1u) != 0u)))
                                {
                                    _20049 = 0u;
                                    _20061 = 31u;
                                    _20073 = 4294967295u;
                                    _20085 = _879;
                                    _20097 = 0u;
                                    _20109 = 4294967295u;
                                    _20121 = 0u;
                                    _20133 = 4294967295u;
                                    _20145 = 0u;
                                    _20157 = 4294967295u;
                                    _20169 = 3212836864u;
                                    _20181 = 0u;
                                    _20193 = 0u;
                                    _20205 = 0u;
                                    _20217 = 0u;
                                    _20229 = 0u;
                                    _20241 = 0u;
                                    _20606 = false;
                                    _20631 = true;
                                }
                                else
                                {
                                    uint _1183 = _204 & 65535u;
                                    // site 2 (console E 0x2170, X 0x3D68; path B): the walk as a host ray query of structure view 0 (t248).
                                    // Ray: origin (_1243, _1244, _1245) = o + 0 d, direction (_830, _826, _834), t min 0, t max 10000,
                                    // mask _800 (0xD5 on this path), back faces culled. Each non-opaque candidate runs the console's body
                                    // (family B records, the alpha test) and commits where its decision _5074 is -1.
                                    uint _5340;
                                    uint _5341;
                                    uint _5342;
                                    uint _5343;
                                    uint _5344;
                                    uint _5345;
                                    uint _5346;
                                    uint _5347;
                                    uint _5348;
                                    uint _5349;
                                    uint _5350;
                                    uint _5351;
                                    uint _5352;
                                    uint _5353;
                                    bool _19707;
                                    bool _20605;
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
                                        bool _1242 = 4294967295u == _915;
                                        precise float _1243 = _837 + _1013;
                                        precise float _1244 = _836 + _1011;
                                        precise float _1245 = _838 + _1015;
                                        // The wave's candidate instance (console s79) and its address: on the host each lane's own
                                        // candidate, an instance (pointer 1); the address only addresses the reads that are its fields.
                                        uint _1271 = 1u;
                                        uint _2088 = 0u;
                                        uint _2090 = 0u;
                                        // The records the body carries from candidate to candidate, as at E.
                                        uint _2785 = 31u;
                                        uint _2797 = 1176256512u;
                                        uint _2803 = 0u;
                                        uint _2805 = 1176256512u;
                                        uint _2809 = 0u;
                                        uint _2811 = 1176256512u;
                                        uint _2813 = 0u;
                                        float3 rq_o = float3(_1243, _1244, _1245);
                                        float3 rq_d = float3(_830, _826, _834);
                                        float rq_tmax = asfloat(1176256512u);
                                        if ((0.0f < rq_tmax) && !any(isnan(rq_o)) && !any(isnan(rq_d)))
                                        {
                                            RayDesc rq_ray = { rq_o, 0.0f, rq_d, rq_tmax };
                                            RayQuery<RAY_FLAG_CULL_BACK_FACING_TRIANGLES | RAY_FLAG_SKIP_PROCEDURAL_PRIMITIVES> rq;
                                            rq.TraceRayInline(scene0, RAY_FLAG_CULL_BACK_FACING_TRIANGLES | RAY_FLAG_SKIP_PROCEDURAL_PRIMITIVES, _800, rq_ray);
                                            while (rq.Proceed())
                                            {
                                                // The title's stop (console 0x35B4, v_cmp_le_u32 s67, v21; s67 = cb +0x1AC, _1005): a lane whose count has
                                                // reached the cap leaves the walk with its committed state.
                                                if (_1005 <= rq2_n)
                                                {
                                                    rq.Abort();
                                                    break;
                                                }
                                                rq2_n += 1u;
                                                // The candidate: t, its range test against the committed t, barycentrics, kind; culling is the flag's.
                                                float _3791 = rq.CandidateTriangleRayT();
                                                uint _3792 = asuint(_3791);
                                                float _2831 = (rq.CommittedStatus() == COMMITTED_TRIANGLE_HIT) ? rq.CommittedRayT() : rq_tmax;
                                                bool _3794 = 0.0f <= _3791;
                                                bool _3795 = _3791 < _2831;
                                                bool _3797 = true;
                                                // The walk runs the body only for a candidate in [0, the committed t); the query may offer one at it.
                                                if (!(_3794 && _3795))
                                                {
                                                    continue;
                                                }
                                                float _3815 = rq.CandidateTriangleBarycentrics().x;
                                                uint _3816 = asuint(_3815);
                                                float _3818 = rq.CandidateTriangleBarycentrics().y;
                                                uint _3819 = asuint(_3818);
                                                uint _3820 = rq.CandidateTriangleFrontFace() ? 254u : 255u;
                                                uint _2794 = 1u;  // the candidate triangle pointer: a triangle
                                                uint _3647 = 0u;  // walk state, not read (dead in the compiled program)
                                                uint rqc_id = rq.CandidateInstanceID();
                                                uint rqc_contrib = rq.CandidateInstanceContributionToHitGroupIndex();
                                                uint rqc_geom = rq.CandidateGeometryIndex();
                                                uint rqc_prim = rq.CandidatePrimitiveIndex();
                                                uint _5085;
                                                uint _5086;
                                                uint _5087;
                                                uint _5088;
                                                uint _5089;
                                                uint _5090;
                                                uint _5091;
                                                uint _3825 = _2088 + (_203 & 4294967040u);
                                                uint _3829 = (_2090 + (_1183 & 255u)) + uint(_3825 < _2088);
                                                uint _3830 = _3825 | 52u;
                                                bool _3831 = 0u != _2794;
                                                bool _3832 = _1271 != 0u;
                                                uint _3835 = (_3829 & 255u) << 16u;
                                                uint _3837 = min(((_3830 >> 16u) | _3835), 2097151u);
                                                uint _3840 = min((_3837 << 3u), 2147483584u) >> 2u;
                                                float2 _3847 = float2(0.0f, 0.0f);
                                                uint _3850 = asuint(_3847.x);
                                                uint _3860 = min((_205 + _3850), NULL_SLOT);
                                                uint _3867 = (rqc_contrib);
                                                bool _3873 = _3831 ? (!_3832) : true;
                                                uint _3970;
                                                uint _3971;
                                                uint _3972;
                                                if (_3873)
                                                {
                                                    _3970 = 0u;
                                                    _3971 = _3829;
                                                    _3972 = _3647;
                                                }
                                                else
                                                {
                                                    uint _3874 = _3825 | 60u;
                                                    uint _3878 = min(((_3874 >> 16u) | _3835), 2097151u);
                                                    uint _3881 = min((_3878 << 3u), 2147483584u) >> 2u;
                                                    float2 _3888 = float2(0.0f, 0.0f);
                                                    uint _3891 = asuint(_3888.x);
                                                    uint _3901 = min((_205 + _3891), NULL_SLOT);
                                                    uint _3908 = (0u);
                                                    uint64_t _3912 = uint64_t(_2794 >> 3u) << 6ull;
                                                    uint _3913 = uint(_3912);
                                                    uint _3915 = uint(_3912 >> 32ull);
                                                    uint64_t _3917 = uint64_t(asuint(asfloat(_3908))) << 8ull;
                                                    uint _3918 = uint(_3917);
                                                    uint _3921 = _3918 + _3913;
                                                    uint _3931 = 48u | _3921;
                                                    uint _3936 = min(((_3931 >> 16u) | ((((uint(_3917 >> 32ull) + _3915) + uint(_3794 && (_3795 && (_3797 && (_3831 && (_3832 && (_3921 < _3918))))))) & 255u) << 16u)), 2097151u);
                                                    uint _3939 = min((_3936 << 3u), 2147483584u) >> 2u;
                                                    float2 _3946 = float2(0.0f, 0.0f);
                                                    uint _3949 = asuint(_3946.x);
                                                    uint _3959 = min((_205 + _3949), NULL_SLOT);
                                                    _3970 = asuint(asfloat(((rqc_geom << 8u)))) >> 8u;
                                                    _3971 = _3913;
                                                    _3972 = _3915;
                                                }
                                                uint _3973 = _3970 + (16383u & asuint(asfloat(_3867)));
                                                uint _3974 = _3973 * 116u;
                                                uint _3980 = asuint(asfloat(table_lists.Load<uint>((_1010 >> 2u) * 4 + 0)));
                                                uint _3988 = asuint(asfloat(view_shifts.Load<uint>((min((min(_3980, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                                                uint _3989 = _3974 + _3988;
                                                uint _3992 = min(_3980, NULL_SLOT);
                                                uint _3999 = asuint(asfloat(heap_ByteAddressBuffer(_3992).Load<uint>((min(((_3989 < _3988) ? _3974 : _3989), 2147483584u) >> 2u) * 4 + 0)));
                                                uint _4000 = 512u & _3999;
                                                bool _4001 = 0u == _4000;
                                                uint _5025;
                                                uint _5026;
                                                uint _5027;
                                                uint _5028;
                                                uint _5029;
                                                uint _5030;
                                                if (_4001)
                                                {
                                                    uint _4002 = 2048u & _3999;
                                                    bool _4004 = 0u == _4002;
                                                    uint _4972;
                                                    uint _4973;
                                                    uint _4974;
                                                    uint _4975;
                                                    if (_4004)
                                                    {
                                                        uint _4005 = 245760u & _3999;
                                                        bool _4007 = 0u == _4005;
                                                        uint _4831;
                                                        uint _4832;
                                                        uint _4833;
                                                        uint _4834;
                                                        uint _4835;
                                                        if (_4007)
                                                        {
                                                            bool _4008 = _2813 >= _879;
                                                            uint _20583;
                                                            uint _20584;
                                                            uint _20585;
                                                            uint _20586;
                                                            uint _20587;
                                                            if (_1242 ? _4008 : true)
                                                            {
                                                                _20583 = _2809;
                                                                _20584 = _3973;
                                                                _20585 = 4294967295u;
                                                                _20586 = _2811;
                                                                _20587 = _2813;
                                                            }
                                                            else
                                                            {
                                                                uint _4010 = _3974 + 4u;
                                                                uint _4015 = asuint(asfloat(table_lists.Load<uint>((_1010 >> 2u) * 4 + 0)));
                                                                uint _4023 = asuint(asfloat(view_shifts.Load<uint>((min((min(_4015, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                                                                uint _4024 = _4010 + _4023;
                                                                uint _4027 = min(_4015, NULL_SLOT);
                                                                uint _4035 = _3974 + 12u;
                                                                uint _4036 = _4035 + _4023;
                                                                uint _4045 = _3974 + 16u;
                                                                uint _4046 = _4045 + _4023;
                                                                uint _4055 = _3974 + 68u;
                                                                uint _4057 = _4055 + _4023;
                                                                uint _4061 = min(((_4057 < _4023) ? _4055 : _4057), 2147483584u) >> 2u;
                                                                float4 _4074 = asfloat(uint4(heap_ByteAddressBuffer(_4027).Load<uint>(_4061 * 4 + 0), heap_ByteAddressBuffer(_4027).Load<uint>((_4061 + 1u) * 4 + 0), heap_ByteAddressBuffer(_4027).Load<uint>((_4061 + 2u) * 4 + 0), heap_ByteAddressBuffer(_4027).Load<uint>((_4061 + 3u) * 4 + 0)));
                                                                float _4077 = _4074.z;
                                                                uint _4078 = asuint(_4077);
                                                                uint _4080 = _3974 + 84u;
                                                                uint _4082 = _4080 + _4023;
                                                                float _4089 = asfloat(heap_ByteAddressBuffer(_4027).Load<uint>((min(((_4082 < _4023) ? _4080 : _4082), 2147483584u) >> 2u) * 4 + 0));
                                                                uint _4209;
                                                                if (_3873)
                                                                {
                                                                    _4209 = 4294967295u;
                                                                }
                                                                else
                                                                {
                                                                    uint _4090 = _3825 | 60u;
                                                                    uint _4091 = 7u & _2794;
                                                                    uint _4095 = min(((_4090 >> 16u) | _3835), 2097151u);
                                                                    uint _4098 = min((_4095 << 3u), 2147483584u) >> 2u;
                                                                    float2 _4105 = float2(0.0f, 0.0f);
                                                                    uint _4108 = asuint(_4105.x);
                                                                    uint _4118 = min((_205 + _4108), NULL_SLOT);
                                                                    uint _4125 = (0u);
                                                                    uint64_t _4132 = uint64_t(_2794 >> 3u) << 6ull;
                                                                    uint _4143 = (_1242 && (_3794 && (_3795 && (_3797 && (_3831 && (_3832 && (_4008 ? false : (2u > _4091)))))))) ? ((_4091 << 2u) + 52u) : 52u;
                                                                    uint _4144 = _4143 + uint(_4132);
                                                                    uint64_t _4156 = uint64_t(asuint(asfloat(_4125))) << 8ull;
                                                                    uint _4160 = _4144 + uint(_4156);
                                                                    uint _4176 = min(((_4160 >> 16u) | (((((uint(_4132 >> 32ull) + uint(_1242 && (_3794 && (_3795 && (_3797 && (_3831 && (_3832 && (_4008 ? false : (_4144 < _4143))))))))) + uint(_4156 >> 32ull)) + uint(_1242 && (_3794 && (_3795 && (_3797 && (_3831 && (_3832 && (_4008 ? false : (_4160 < _4144))))))))) & 255u) << 16u)), 2097151u);
                                                                    uint _4179 = min((_4176 << 3u), 2147483584u) >> 2u;
                                                                    float2 _4186 = float2(0.0f, 0.0f);
                                                                    uint _4189 = asuint(_4186.x);
                                                                    uint _4199 = min((_205 + _4189), NULL_SLOT);
                                                                    _4209 = asuint(asfloat((rqc_prim)));
                                                                }
                                                                precise float _4210 = 1.0f - _3815;
                                                                precise float _4212 = _4210 - _3818;
                                                                uint _4214 = min(((asuint(asfloat(heap_ByteAddressBuffer(_4027).Load<uint>((min(((_4036 < _4023) ? _4035 : _4036), 2147483584u) >> 2u) * 4 + 0))) << 5u) >> 5u), TITLE_LIMIT);
                                                                uint _4216 = min(_4214, NULL_SLOT);
                                                                uint _4220 = min((min(_4214, 2097151u) << 2u), 2147483584u);
                                                                uint _4227 = min(asuint(asfloat(view_shifts.Load<uint>((_4220 >> 2u) * 4 + 0))), 2147483584u) >> 2u;
                                                                float2 _4234 = asfloat(uint2(heap_ByteAddressBuffer(NonUniformResourceIndex(_4216)).Load<uint>(_4227 * 4 + 0), heap_ByteAddressBuffer(NonUniformResourceIndex(_4216)).Load<uint>((_4227 + 1u) * 4 + 0)));
                                                                uint _4242 = ((asuint(_4234.x) << 4u) & 2097136u) | 12u;
                                                                uint _4244 = (_4209 << 2u) + _4242;
                                                                uint _4249 = asuint(asfloat(view_shifts.Load<uint>((_4220 >> 2u) * 4 + 0)));
                                                                uint _4250 = _4244 + _4249;
                                                                uint _4258 = asuint(asfloat(heap_ByteAddressBuffer(NonUniformResourceIndex(_4216)).Load<uint>((min(((_4250 < _4249) ? _4244 : _4250), 2147483584u) >> 2u) * 4 + 0)));
                                                                uint _4267 = asuint(asfloat(view_shifts.Load<uint>((_4220 >> 2u) * 4 + 0)));
                                                                uint _4268 = 12u + (32752u & (_4258 >> 17u));
                                                                uint _4269 = _4268 + _4267;
                                                                uint _4273 = min(((_4269 < _4267) ? _4268 : _4269), 2147483584u) >> 2u;
                                                                float2 _4280 = asfloat(uint2(heap_ByteAddressBuffer(NonUniformResourceIndex(_4216)).Load<uint>(_4273 * 4 + 0), heap_ByteAddressBuffer(NonUniformResourceIndex(_4216)).Load<uint>((_4273 + 1u) * 4 + 0)));
                                                                uint _4294 = (_4242 + (asuint(_4234.y) << 2u)) + ((((asuint(_4280.x) << 2u) & 65536u) | (65535u & asuint(_4280.y))) << 1u);
                                                                uint _4296 = _4294 + (254u & (_4258 << 1u));
                                                                uint _4297 = 2147483644u & _4296;
                                                                uint _4303 = asuint(asfloat(view_shifts.Load<uint>((_4220 >> 2u) * 4 + 0)));
                                                                uint _4304 = _4297 + _4303;
                                                                uint _4312 = asuint(asfloat(heap_ByteAddressBuffer(NonUniformResourceIndex(_4216)).Load<uint>((min(((_4304 < _4303) ? _4297 : _4304), 2147483584u) >> 2u) * 4 + 0)));
                                                                uint _4319 = _4294 + (254u & (_4258 >> 6u));
                                                                uint _4326 = (_1242 && (_3794 && (_3795 && (_3797 && (_4008 ? false : (1u == (1u & (_4296 >> 1u)))))))) ? (_4312 >> 16u) : (65535u & _4312);
                                                                uint _4327 = 2147483644u & _4319;
                                                                uint _4332 = asuint(asfloat(view_shifts.Load<uint>((_4220 >> 2u) * 4 + 0)));
                                                                uint _4333 = _4327 + _4332;
                                                                uint _4341 = asuint(asfloat(heap_ByteAddressBuffer(NonUniformResourceIndex(_4216)).Load<uint>((min(((_4333 < _4332) ? _4327 : _4333), 2147483584u) >> 2u) * 4 + 0)));
                                                                uint _4348 = _4294 + (254u & (_4258 >> 13u));
                                                                uint _4350 = 2147483644u & _4348;
                                                                uint _4361 = asuint(asfloat(view_shifts.Load<uint>((_4220 >> 2u) * 4 + 0)));
                                                                uint _4362 = _4350 + _4361;
                                                                uint _4370 = asuint(asfloat(heap_ByteAddressBuffer(NonUniformResourceIndex(_4216)).Load<uint>((min(((_4362 < _4361) ? _4350 : _4362), 2147483584u) >> 2u) * 4 + 0)));
                                                                uint _4374 = _4370 >> 16u;
                                                                uint _4376 = (asuint(asfloat(heap_ByteAddressBuffer(_4027).Load<uint>((min(((_4046 < _4023) ? _4045 : _4046), 2147483584u) >> 2u) * 4 + 0))) << 5u);
                                                                uint _4380 = min((_4376 >> 5u), TITLE_LIMIT);
                                                                uint _4381 = min(_4380, NULL_SLOT);
                                                                uint _4385 = min((min(_4380, 2097151u) << 2u), 2147483584u);
                                                                uint _4390 = asuint(asfloat(view_shifts.Load<uint>((_4385 >> 2u) * 4 + 0)));
                                                                uint _4397 = (_1242 && (_3794 && (_3795 && (_3797 && (_4008 ? false : (1u == (1u & (_4348 >> 1u)))))))) ? _4374 : (65535u & _4370);
                                                                bool _4403 = _1242 && (_3794 && (_3795 && (_3797 && (_4008 ? false : (1u == (1u & (asuint(asfloat(heap_ByteAddressBuffer(_4027).Load<uint>((min(((_4024 < _4023) ? _4010 : _4024), 2147483584u) >> 2u) * 4 + 0))) >> 6u)))))));
                                                                uint _4404 = _4403 ? _4397 : _4326;
                                                                uint _4406 = 12u + _4390;
                                                                uint _4414 = asuint(asfloat(heap_ByteAddressBuffer(_4381).Load<uint>((min(((_4406 < _4390) ? 12u : _4406), 2147483584u) >> 2u) * 4 + 0)));
                                                                bool _4418 = 2u == (15u & _4414);
                                                                uint _4420 = 33554428u & (_4414 >> 7u);
                                                                uint _4425 = ((60u & (_4414 >> 3u)) << 8u) >> 8u;
                                                                uint _4427 = (((_4404 << 8u) >> 8u) * _4425) + _4420;
                                                                uint _4449;
                                                                uint _4450;
                                                                if (_4418)
                                                                {
                                                                    uint _4432 = asuint(asfloat(view_shifts.Load<uint>((_4385 >> 2u) * 4 + 0)));
                                                                    uint _4433 = _4427 + _4432;
                                                                    uint _4437 = min(((_4433 < _4432) ? _4427 : _4433), 2147483584u) >> 2u;
                                                                    float2 _4444 = asfloat(uint2(heap_ByteAddressBuffer(_4381).Load<uint>(_4437 * 4 + 0), heap_ByteAddressBuffer(_4381).Load<uint>((_4437 + 1u) * 4 + 0)));
                                                                    _4449 = asuint(_4444.x);
                                                                    _4450 = asuint(_4444.y);
                                                                }
                                                                else
                                                                {
                                                                    _4449 = _4427;
                                                                    _4450 = _4414;
                                                                }
                                                                uint _4493;
                                                                uint _4494;
                                                                uint _4495;
                                                                if (_4418)
                                                                {
                                                                    _4493 = _4449;
                                                                    _4494 = _4450;
                                                                    _4495 = _4326;
                                                                }
                                                                else
                                                                {
                                                                    uint _4455 = asuint(asfloat(view_shifts.Load<uint>((_4385 >> 2u) * 4 + 0)));
                                                                    uint _4456 = _4449 + _4455;
                                                                    uint _4464 = asuint(asfloat(heap_ByteAddressBuffer(_4381).Load<uint>((min(((_4456 < _4455) ? _4449 : _4456), 2147483584u) >> 2u) * 4 + 0)));
                                                                    precise float _4469 = float(int(uint(int((_4464 & 65535u) << 16u) >> int(16u)))) / 32767.0f;
                                                                    precise float _4477 = float(int(uint(int(((_4464 >> 16u) & 65535u) << 16u) >> int(16u)))) / 32767.0f;
                                                                    uint _4479 = 124u + _4455;
                                                                    float _4487 = asfloat(heap_ByteAddressBuffer(_4381).Load<uint>((min(((_4479 < _4455) ? 124u : _4479), 2147483584u) >> 2u) * 4 + 0));
                                                                    precise float _4489 = _4487 * max(_4469, -1.0f);
                                                                    precise float _4491 = _4487 * max(_4477, -1.0f);
                                                                    _4493 = asuint(_4489);
                                                                    _4494 = asuint(_4491);
                                                                    _4495 = asuint(_4487);
                                                                }
                                                                uint _4499 = (_4425 * ((((_1242 && (_3794 && (_3795 && (_3797 && (_4008 ? false : (1u == (1u & (_4319 >> 1u)))))))) ? (_4341 >> 16u) : (65535u & _4341)) << 8u) >> 8u)) + _4420;
                                                                uint _4521;
                                                                uint _4522;
                                                                if (_4418)
                                                                {
                                                                    uint _4504 = asuint(asfloat(view_shifts.Load<uint>((_4385 >> 2u) * 4 + 0)));
                                                                    uint _4505 = _4499 + _4504;
                                                                    uint _4509 = min(((_4505 < _4504) ? _4499 : _4505), 2147483584u) >> 2u;
                                                                    float2 _4516 = asfloat(uint2(heap_ByteAddressBuffer(_4381).Load<uint>(_4509 * 4 + 0), heap_ByteAddressBuffer(_4381).Load<uint>((_4509 + 1u) * 4 + 0)));
                                                                    _4521 = asuint(_4516.x);
                                                                    _4522 = asuint(_4516.y);
                                                                }
                                                                else
                                                                {
                                                                    _4521 = _4499;
                                                                    _4522 = _4495;
                                                                }
                                                                uint _4563;
                                                                uint _4564;
                                                                uint _4565;
                                                                if (_4418)
                                                                {
                                                                    _4563 = _4521;
                                                                    _4564 = _4522;
                                                                    _4565 = _4374;
                                                                }
                                                                else
                                                                {
                                                                    uint _4527 = asuint(asfloat(view_shifts.Load<uint>((_4385 >> 2u) * 4 + 0)));
                                                                    uint _4528 = _4521 + _4527;
                                                                    uint _4536 = asuint(asfloat(heap_ByteAddressBuffer(_4381).Load<uint>((min(((_4528 < _4527) ? _4521 : _4528), 2147483584u) >> 2u) * 4 + 0)));
                                                                    precise float _4541 = float(int(uint(int((_4536 & 65535u) << 16u) >> int(16u)))) / 32767.0f;
                                                                    precise float _4548 = float(int(uint(int(((_4536 >> 16u) & 65535u) << 16u) >> int(16u)))) / 32767.0f;
                                                                    uint _4550 = 124u + _4527;
                                                                    float _4557 = asfloat(heap_ByteAddressBuffer(_4381).Load<uint>((min(((_4550 < _4527) ? 124u : _4550), 2147483584u) >> 2u) * 4 + 0));
                                                                    precise float _4559 = _4557 * max(_4541, -1.0f);
                                                                    precise float _4561 = _4557 * max(_4548, -1.0f);
                                                                    _4563 = asuint(_4559);
                                                                    _4564 = asuint(_4561);
                                                                    _4565 = asuint(_4557);
                                                                }
                                                                uint _4569 = (_4425 * (((_4403 ? _4326 : _4397) << 8u) >> 8u)) + _4420;
                                                                uint _4591;
                                                                uint _4592;
                                                                if (_4418)
                                                                {
                                                                    uint _4574 = asuint(asfloat(view_shifts.Load<uint>((_4385 >> 2u) * 4 + 0)));
                                                                    uint _4575 = _4569 + _4574;
                                                                    uint _4579 = min(((_4575 < _4574) ? _4569 : _4575), 2147483584u) >> 2u;
                                                                    float2 _4586 = asfloat(uint2(heap_ByteAddressBuffer(_4381).Load<uint>(_4579 * 4 + 0), heap_ByteAddressBuffer(_4381).Load<uint>((_4579 + 1u) * 4 + 0)));
                                                                    _4591 = asuint(_4586.x);
                                                                    _4592 = asuint(_4586.y);
                                                                }
                                                                else
                                                                {
                                                                    _4591 = _4565;
                                                                    _4592 = _4404;
                                                                }
                                                                uint _4632;
                                                                uint _4633;
                                                                if (_4418)
                                                                {
                                                                    _4632 = _4591;
                                                                    _4633 = _4592;
                                                                }
                                                                else
                                                                {
                                                                    uint _4597 = asuint(asfloat(view_shifts.Load<uint>((_4385 >> 2u) * 4 + 0)));
                                                                    uint _4598 = 124u + _4597;
                                                                    float _4605 = asfloat(heap_ByteAddressBuffer(_4381).Load<uint>((min(((_4598 < _4597) ? 124u : _4598), 2147483584u) >> 2u) * 4 + 0));
                                                                    uint _4606 = _4569 + _4597;
                                                                    uint _4614 = asuint(asfloat(heap_ByteAddressBuffer(_4381).Load<uint>((min(((_4606 < _4597) ? _4569 : _4606), 2147483584u) >> 2u) * 4 + 0)));
                                                                    precise float _4619 = float(int(uint(int((_4614 & 65535u) << 16u) >> int(16u)))) / 32767.0f;
                                                                    precise float _4626 = float(int(uint(int(((_4614 >> 16u) & 65535u) << 16u) >> int(16u)))) / 32767.0f;
                                                                    precise float _4628 = _4605 * max(_4619, -1.0f);
                                                                    precise float _4630 = _4605 * max(_4626, -1.0f);
                                                                    _4632 = asuint(_4628);
                                                                    _4633 = asuint(_4630);
                                                                }
                                                                uint _4634 = _3974 + 52u;
                                                                uint _4639 = asuint(asfloat(table_lists.Load<uint>((_1010 >> 2u) * 4 + 0)));
                                                                uint _4647 = asuint(asfloat(view_shifts.Load<uint>((min((min(_4639, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                                                                uint _4648 = _4634 + _4647;
                                                                uint _4651 = min(_4639, NULL_SLOT);
                                                                precise float _4659 = _1244 * _1244;
                                                                precise float _4661 = _3815 * asfloat(_4563);
                                                                precise float _4663 = _3815 * asfloat(_4564);
                                                                precise float _4664 = _1243 * _1243;
                                                                precise float _4665 = _4664 + _4659;
                                                                precise float _4667 = _4212 * asfloat(_4493);
                                                                precise float _4668 = _4667 + _4661;
                                                                precise float _4670 = _4212 * asfloat(_4494);
                                                                precise float _4671 = _4670 + _4663;
                                                                precise float _4673 = 0.0f + asfloat(_982);
                                                                precise float _4674 = _1245 * _1245;
                                                                precise float _4675 = _4674 + _4665;
                                                                precise float _4677 = _3818 * asfloat(_4632);
                                                                precise float _4678 = _4677 + _4668;
                                                                precise float _4680 = _3818 * asfloat(_4633);
                                                                precise float _4681 = _4680 + _4671;
                                                                precise float _4683 = sqrt(_4675) * 0.0f;
                                                                precise float _4684 = _4683 + 0.0f;
                                                                precise float _4685 = _4074.x * _4678;
                                                                precise float _4686 = _4685 + _4077;
                                                                precise float _4688 = _4074.y * _4681;
                                                                precise float _4689 = _4688 + _4074.w;
                                                                precise float _4690 = _4673 * _3791;
                                                                precise float _4691 = _4690 + _4684;
                                                                uint _4692 = asuint(asfloat(heap_ByteAddressBuffer(_4651).Load<uint>((min(((_4648 < _4647) ? _4634 : _4648), 2147483584u) >> 2u) * 4 + 0))) << 5u;
                                                                uint _4696;
                                                                // The lane's own texture (on the console a waterfall loop over the wave's textures).
                                                                {
                                                                    uint _4697 = _4692;
                                                                    uint _4704_dummy_parameter;
                                                                    uint2 _4704 = spvTextureSize(heap_Texture2D_float4(NonUniformResourceIndex(min(min((_4697 >> 5u), TITLE_LIMIT), NULL_SLOT))), 0u, _4704_dummy_parameter);
                                                                    uint _4707 = _4704.x - 1u;
                                                                    _4696 = ((_4707 << 30u) >> 30u) | ((((_4707 >> 2u) & 16383u) | ((_4704.y - 1u) << 14u)) << 2u);
                                                                }
                                                                uint _4741;
                                                                // The lane's own texture (on the console a waterfall loop over the wave's textures).
                                                                {
                                                                    uint _4724 = _4692;
                                                                    uint _4731_dummy_parameter;
                                                                    uint2 _4731 = spvTextureSize(heap_Texture2D_float4(NonUniformResourceIndex(min(min((_4724 >> 5u), TITLE_LIMIT), NULL_SLOT))), 0u, _4731_dummy_parameter);
                                                                    _4741 = (((((_4731.x - 1u) >> 2u) & 16383u) | ((_4731.y - 1u) << 14u)) >> 14u) & 65535u;
                                                                }
                                                                uint _4760;
                                                                // The lane's own texture (on the console a waterfall loop over the wave's textures).
                                                                {
                                                                    uint _4747 = _4692;
                                                                    uint _4754;
                                                                    spvTextureSize(heap_Texture2D_float4(NonUniformResourceIndex(min(min((_4747 >> 5u), TITLE_LIMIT), NULL_SLOT))), 0u, _4754);
                                                                    _4760 = ((2415923116u | ((_4754 - 1u) << 16u)) >> 12u) & 15u;
                                                                }
                                                                uint _4763 = _4760 & 31u;
                                                                float _4766 = float(int((_4741 + 1u) >> _4763));
                                                                float _4768 = float(int((((_4696 << 16u) >> 16u) + 1u) >> _4763));
                                                                uint _4771 = asuint(_4768) | asuint(_4766);
                                                                precise float _4776 = _4691 + _4691;
                                                                precise float _4779 = (-1.0f) + log2(((_4771 & 2147483647u) == 0u) ? asfloat(_4771) : min(_4768, _4766));
                                                                precise float _4780 = (-5.0f) + _4779;
                                                                precise float _4783 = 7.0f + log2(_4776);
                                                                float _4789 = ((asuint(_4780) & 2147483647u) == 0u) ? 0.0f : max(0.0f, _4780);
                                                                float _4794 = ((asuint(_4783) & 2147483647u) == 0u) ? 0.0f : max(0.0f, _4783);
                                                                uint _4797 = asuint(_4794) | asuint(_4789);
                                                                float4 _4810 = heap_Texture2D_float4(NonUniformResourceIndex(min(min((_4692 >> 5u), TITLE_LIMIT), NULL_SLOT))).SampleLevel(_68, float2(_4686, _4689), ((_4797 & 2147483647u) == 0u) ? asfloat(_4797) : min(_4794, _4789));
                                                                float _4812 = _4810.w;
                                                                _20583 = _2809;
                                                                _20584 = asuint(_4686);
                                                                _20585 = (_1242 && (_3794 && (_3795 && (_3797 && (_4008 ? false : (_4812 >= _4089)))))) ? 4294967295u : 0u;
                                                                _20586 = _2811;
                                                                _20587 = _2813 + uint(_1242 && (_3794 && (_3795 && (_3797 && (_4008 ? false : (!(_4812 >= _4089)))))));
                                                            }
                                                            _4831 = _20583;
                                                            _4832 = _20584;
                                                            _4833 = _20585;
                                                            _4834 = _20586;
                                                            _4835 = _20587;
                                                        }
                                                        else
                                                        {
                                                            _4831 = _3999;
                                                            _4832 = _3973;
                                                            _4833 = _4005;
                                                            _4834 = _3971;
                                                            _4835 = _3972;
                                                        }
                                                        uint _20577;
                                                        uint _20578;
                                                        uint _20579;
                                                        uint _20580;
                                                        if (_4007)
                                                        {
                                                            _20577 = _4831;
                                                            _20578 = _4833;
                                                            _20579 = _4834;
                                                            _20580 = _4835;
                                                        }
                                                        else
                                                        {
                                                            uint _4836 = 131072u & _4831;
                                                            uint _4839 = (_4836 << 14u) | _2809;
                                                            uint _4966;
                                                            uint _4967;
                                                            if (_3791 < asfloat(_2811))
                                                            {
                                                                uint _20581;
                                                                uint _20582;
                                                                if (0u == _4836)
                                                                {
                                                                    uint _4956;
                                                                    if (_3873)
                                                                    {
                                                                        _4956 = 4294967295u;
                                                                    }
                                                                    else
                                                                    {
                                                                        uint _4843 = _3825 | 60u;
                                                                        uint _4844 = 7u & _2794;
                                                                        uint _4848 = min(((_4843 >> 16u) | _3835), 2097151u);
                                                                        uint _4851 = min((_4848 << 3u), 2147483584u) >> 2u;
                                                                        float2 _4858 = float2(0.0f, 0.0f);
                                                                        uint _4861 = asuint(_4858.x);
                                                                        uint _4871 = min((_205 + _4861), NULL_SLOT);
                                                                        uint _4878 = (0u);
                                                                        uint64_t _4885 = uint64_t(_2794 >> 3u) << 6ull;
                                                                        uint _4894 = (_3794 && (_3795 && (_3797 && (_3831 && (_3832 && (2u > _4844)))))) ? ((_4844 << 2u) + 52u) : 52u;
                                                                        uint _4895 = _4894 + uint(_4885);
                                                                        uint64_t _4905 = uint64_t(asuint(asfloat(_4878))) << 8ull;
                                                                        uint _4909 = _4895 + uint(_4905);
                                                                        uint _4923 = min(((_4909 >> 16u) | (((((uint(_4885 >> 32ull) + uint(_3794 && (_3795 && (_3797 && (_3831 && (_3832 && (_4895 < _4894))))))) + uint(_4905 >> 32ull)) + uint(_3794 && (_3795 && (_3797 && (_3831 && (_3832 && (_4909 < _4895))))))) & 255u) << 16u)), 2097151u);
                                                                        uint _4926 = min((_4923 << 3u), 2147483584u) >> 2u;
                                                                        float2 _4933 = float2(0.0f, 0.0f);
                                                                        uint _4936 = asuint(_4933.x);
                                                                        uint _4946 = min((_205 + _4936), NULL_SLOT);
                                                                        _4956 = asuint(asfloat((rqc_prim)));
                                                                    }
                                                                    _20581 = (((_4839 & 2147483648u) | _4832) | (2147450880u & (_4956 << 15u))) | 16384u;
                                                                    _20582 = _3792;
                                                                }
                                                                else
                                                                {
                                                                    _20581 = _4839;
                                                                    _20582 = _3792;
                                                                }
                                                                _4966 = _20581;
                                                                _4967 = _20582;
                                                            }
                                                            else
                                                            {
                                                                _4966 = _4839;
                                                                _4967 = _2811;
                                                            }
                                                            _20577 = _4966;
                                                            _20578 = 0u;
                                                            _20579 = _4967;
                                                            _20580 = _2813;
                                                        }
                                                        _4972 = _20577;
                                                        _4973 = _20578;
                                                        _4974 = _20579;
                                                        _4975 = _20580;
                                                    }
                                                    else
                                                    {
                                                        _4972 = _3999;
                                                        _4973 = _4002;
                                                        _4974 = _3971;
                                                        _4975 = _3972;
                                                    }
                                                    uint _20571;
                                                    uint _20572;
                                                    uint _20573;
                                                    uint _20574;
                                                    uint _20575;
                                                    uint _20576;
                                                    if (_4004)
                                                    {
                                                        _20571 = _2803;
                                                        _20572 = _2805;
                                                        _20573 = _4972;
                                                        _20574 = _4974;
                                                        _20575 = _4975;
                                                        _20576 = _4973;
                                                    }
                                                    else
                                                    {
                                                        uint _5017;
                                                        uint _5018;
                                                        if (_3791 < asfloat(_2805))
                                                        {
                                                            uint _4978 = _3825 | 48u;
                                                            uint _4981 = min(((_4978 >> 16u) | _3835), 2097151u);
                                                            uint _4984 = min((_4981 << 3u), 2147483584u) >> 2u;
                                                            float2 _4991 = float2(0.0f, 0.0f);
                                                            uint _4994 = asuint(_4991.x);
                                                            uint _5004 = min((_205 + _4994), NULL_SLOT);
                                                            _5017 = 1u + (1023u & asuint(asfloat((rqc_id))));
                                                            _5018 = _3792;
                                                        }
                                                        else
                                                        {
                                                            _5017 = _2803;
                                                            _5018 = _2805;
                                                        }
                                                        _20571 = _5017;
                                                        _20572 = _5018;
                                                        _20573 = _2809;
                                                        _20574 = _2811;
                                                        _20575 = _2813;
                                                        _20576 = 0u;
                                                    }
                                                    _5025 = _20571;
                                                    _5026 = _20572;
                                                    _5027 = _20573;
                                                    _5028 = _20574;
                                                    _5029 = _20575;
                                                    _5030 = _20576;
                                                }
                                                else
                                                {
                                                    _5025 = _2803;
                                                    _5026 = _2805;
                                                    _5027 = _2809;
                                                    _5028 = _2811;
                                                    _5029 = _2813;
                                                    _5030 = _4000;
                                                }
                                                uint _5072;
                                                uint _5073;
                                                uint _5074;
                                                if (_4001)
                                                {
                                                    _5072 = _2785;
                                                    _5073 = _2797;
                                                    _5074 = _5030;
                                                }
                                                else
                                                {
                                                    uint _20568;
                                                    uint _20569;
                                                    if (_3791 < asfloat(_2797))
                                                    {
                                                        uint _5033 = _3825 | 48u;
                                                        uint _5036 = min(((_5033 >> 16u) | _3835), 2097151u);
                                                        uint _5039 = min((_5036 << 3u), 2147483584u) >> 2u;
                                                        float2 _5046 = float2(0.0f, 0.0f);
                                                        uint _5049 = asuint(_5046.x);
                                                        uint _5059 = min((_205 + _5049), NULL_SLOT);
                                                        _20568 = 1023u & asuint(asfloat((rqc_id)));
                                                        _20569 = _3792;
                                                    }
                                                    else
                                                    {
                                                        _20568 = _2785;
                                                        _20569 = _2797;
                                                    }
                                                    _5072 = _20568;
                                                    _5073 = _20569;
                                                    _5074 = 0u;
                                                }
                                                bool _5078 = _3794 && (_3795 && (_3797 && (4294967295u == _5074)));
                                                _5085 = _5072;
                                                _5086 = _5073;
                                                _5087 = _5025;
                                                _5088 = _5026;
                                                _5089 = _5027;
                                                _5090 = _5028;
                                                _5091 = _5029;
                                                _2785 = _5085;
                                                _2797 = _5086;
                                                _2803 = _5087;
                                                _2805 = _5088;
                                                _2809 = _5089;
                                                _2811 = _5090;
                                                _2813 = _5091;
                                                if (_5078)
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
                                        _5340 = rq2_n;
                                        _5341 = _2785;
                                        _5342 = rq2_hit ? (rq2_front ? 254u : 255u) : 0u;
                                        _5343 = rq2_hit ? asuint(rq2_t) : 1176256512u;
                                        _5344 = rq2_hit ? asuint(rq2_bary.x) : 0u;
                                        _5345 = _2797;
                                        _5346 = rq2_hit ? 1u : 0u;
                                        _5347 = rq2_hit ? asuint(rq2_bary.y) : 0u;
                                        _5348 = _2803;
                                        _5349 = _2805;
                                        _5350 = rq2_hit ? 1u : 0u;
                                        _5351 = _2809;
                                        _5352 = _2811;
                                        _5353 = 0u;  // walk state, not read (dead in the compiled program)
                                        _20605 = false;
                                        _19707 = true;
                                    }
                                    uint _20048;
                                    uint _20060;
                                    uint _20072;
                                    uint _20084;
                                    uint _20096;
                                    uint _20108;
                                    uint _20120;
                                    uint _20132;
                                    uint _20144;
                                    uint _20156;
                                    uint _20168;
                                    uint _20180;
                                    uint _20192;
                                    uint _20204;
                                    uint _20216;
                                    uint _20228;
                                    uint _20240;
                                    bool _20630;
                                    if (_19707)
                                    {
                                        float _5355 = asfloat(_5343);
                                        uint _5358 = (asfloat(_5345) <= _5355) ? _5341 : 31u;
                                        uint _5363 = uint(10000.0f <= _5355);
                                        uint _5366 = (asfloat(_5352) < _5355) ? _5351 : 0u;
                                        bool _5367 = 0u != _5346;
                                        uint _5368 = _5367 ? ((4u > (4u & _5346)) ? 1u : 2u) : 0u;
                                        bool _5369 = _1005 <= _5340;
                                        bool _5370 = 0u != _5368;
                                        bool _5371 = !_5370;
                                        uint _20047;
                                        uint _20059;
                                        uint _20071;
                                        uint _20083;
                                        uint _20095;
                                        uint _20107;
                                        uint _20119;
                                        uint _20131;
                                        uint _20143;
                                        uint _20155;
                                        uint _20167;
                                        uint _20179;
                                        uint _20191;
                                        uint _20203;
                                        uint _20215;
                                        uint _20227;
                                        uint _20239;
                                        if (_5369 ? false : _5371)
                                        {
                                            _20047 = _5366;
                                            _20059 = _5358;
                                            _20071 = 4294967295u;
                                            _20083 = _5368;
                                            _20095 = 0u;
                                            _20107 = 4294967295u;
                                            _20119 = 0u;
                                            _20131 = 4294967295u;
                                            _20143 = 0u;
                                            _20155 = 4294967295u;
                                            _20167 = 3212836864u;
                                            _20179 = 0u;
                                            _20191 = 0u;
                                            _20203 = _5363;
                                            _20215 = 0u;
                                            _20227 = 0u;
                                            _20239 = 0u;
                                        }
                                        else
                                        {
                                            uint _5374 = _203 & 4294967040u;
                                            uint64_t _5377 = uint64_t(_5350 >> 3u) << 6ull;
                                            uint _5378 = uint(_5377);
                                            uint _5381 = _5378 + _5374;
                                            bool _5382 = _5381 < _5378;
                                            uint _5385 = (_1183 & 255u) + uint(_5377 >> 32ull);
                                            uint _5387 = _5385 + uint(_5369 ? _5382 : (_5370 && _5382));
                                            bool _5388 = 0u != _5350;
                                            uint _5389 = 52u | _5381;
                                            uint _5392 = (_5387 & 255u) << 16u;
                                            uint _5394 = min(((_5389 >> 16u) | _5392), 2097151u);
                                            uint _5397 = min((_5394 << 3u), 2147483584u) >> 2u;
                                            float2 _5404 = float2(0.0f, 0.0f);
                                            uint _5407 = asuint(_5404.x);
                                            uint _5417 = min((_205 + _5407), NULL_SLOT);
                                            uint _5424 = (rq2_contrib);
                                            bool _5429 = _5367 ? (!_5388) : true;
                                            bool _5430 = _5370 ? _5429 : true;
                                            bool _5431 = _5369 ? _5429 : _5430;
                                            uint _5527;
                                            uint _5528;
                                            if (_5431)
                                            {
                                                _5527 = 0u;
                                                _5528 = _5387;
                                            }
                                            else
                                            {
                                                uint _5432 = 60u | _5381;
                                                uint _5436 = min(((_5432 >> 16u) | _5392), 2097151u);
                                                uint _5439 = min((_5436 << 3u), 2147483584u) >> 2u;
                                                float2 _5446 = float2(0.0f, 0.0f);
                                                uint _5449 = asuint(_5446.x);
                                                uint _5459 = min((_205 + _5449), NULL_SLOT);
                                                uint _5466 = (0u);
                                                uint64_t _5470 = uint64_t(_5346 >> 3u) << 6ull;
                                                uint _5471 = uint(_5470);
                                                uint64_t _5475 = uint64_t(asuint(asfloat(_5466))) << 8ull;
                                                uint _5476 = uint(_5475);
                                                uint _5479 = _5476 + _5471;
                                                bool _5482 = _5367 && (_5388 && (_5479 < _5476));
                                                uint _5488 = 48u | _5479;
                                                uint _5493 = min(((_5488 >> 16u) | ((((uint(_5475 >> 32ull) + uint(_5470 >> 32ull)) + uint(_5369 ? _5482 : (_5370 && _5482))) & 255u) << 16u)), 2097151u);
                                                uint _5496 = min((_5493 << 3u), 2147483584u) >> 2u;
                                                float2 _5503 = float2(0.0f, 0.0f);
                                                uint _5506 = asuint(_5503.x);
                                                uint _5516 = min((_205 + _5506), NULL_SLOT);
                                                _5527 = asuint(asfloat(((rq2_geom << 8u)))) >> 8u;
                                                _5528 = _5471;
                                            }
                                            uint _5626;
                                            uint _5627;
                                            uint _5628;
                                            if (_5369 || _5430)
                                            {
                                                _5626 = _5369 ? 1023u : 0u;
                                                _5627 = _5527;
                                                _5628 = 0u;
                                            }
                                            else
                                            {
                                                uint _5532 = 60u | _5381;
                                                uint _5533 = _5346 >> 3u;
                                                uint _5536 = min(((_5532 >> 16u) | _5392), 2097151u);
                                                uint _5539 = min((_5536 << 3u), 2147483584u) >> 2u;
                                                float2 _5546 = float2(0.0f, 0.0f);
                                                uint _5549 = asuint(_5546.x);
                                                uint _5559 = min((_205 + _5549), NULL_SLOT);
                                                uint _5566 = (0u);
                                                uint64_t _5570 = uint64_t(_5533) << 6ull;
                                                uint64_t _5575 = uint64_t(asuint(asfloat(_5566))) << 8ull;
                                                uint _5576 = uint(_5575);
                                                uint _5579 = _5576 + uint(_5570);
                                                uint _5587 = 48u | _5579;
                                                uint _5592 = min(((_5587 >> 16u) | ((((uint(_5575 >> 32ull) + uint(_5570 >> 32ull)) + uint(_5370 && (_5367 && (_5388 && (_5579 < _5576))))) & 255u) << 16u)), 2097151u);
                                                uint _5595 = min((_5592 << 3u), 2147483584u) >> 2u;
                                                float2 _5602 = float2(0.0f, 0.0f);
                                                uint _5605 = asuint(_5602.x);
                                                uint _5615 = min((_205 + _5605), NULL_SLOT);
                                                _5626 = asuint(asfloat(((rq2_geom << 8u)))) >> 8u;
                                                _5627 = _5587;
                                                _5628 = _5533;
                                            }
                                            uint _6212;
                                            uint _6213;
                                            uint _6214;
                                            uint _6215;
                                            if (_5431)
                                            {
                                                _6212 = _5627;
                                                _6213 = 0u;
                                                _6214 = _5528;
                                                _6215 = _5628;
                                            }
                                            else
                                            {
                                                uint _5629 = 7u & _5346;
                                                // The position reads: the committed hit's triangle in its bottom level's copy
                                                // (rq2_tri), when its instance has one.
                                                bool _5630 = rq2_tri != RT_NONE;
                                                rt_count(3u, true);
                                                rt_count(4u, _5630);
                                                bool _5631 = !_5630;
                                                uint _20432;
                                                uint _20435;
                                                uint _20438;
                                                uint _20441;
                                                if (_5369 ? _5631 : (_5370 ? _5631 : true))
                                                {
                                                    _20432 = _5627;
                                                    _20435 = 0u;
                                                    _20438 = _5528;
                                                    _20441 = _5628;
                                                }
                                                else
                                                {
                                                    uint _5634 = 60u | _5381;
                                                    uint _5637 = _5629 << 2u;
                                                    uint _5640 = min(((_5634 >> 16u) | _5392), 2097151u);
                                                    uint _5643 = min((_5640 << 3u), 2147483584u) >> 2u;
                                                    float2 _5650 = float2(0.0f, 0.0f);
                                                    uint _5653 = asuint(_5650.x);
                                                    uint _5663 = min((_205 + _5653), NULL_SLOT);
                                                    uint _5670 = (0u);
                                                    uint64_t _5674 = uint64_t(_5346 >> 3u) << 6ull;
                                                    uint64_t _5680 = uint64_t(asuint(asfloat(_5670))) << 8ull;
                                                    uint _5681 = uint(_5680);
                                                    uint _5683 = uint(_5680 >> 32ull);
                                                    uint _5684 = _5681 + uint(_5674);
                                                    uint _5686 = 60u | _5681;
                                                    bool _5689 = _5367 && (_5388 && (_5630 && (_5684 < _5681)));
                                                    uint _5694 = (_5683 + uint(_5674 >> 32ull)) + uint(_5369 ? _5689 : (_5370 && _5689));
                                                    uint _5695 = 60u | _5684;
                                                    uint _5700 = min(((_5686 >> 16u) | ((_5683 & 255u) << 16u)), 2097151u);
                                                    uint _5703 = min((_5700 << 3u), 2147483584u) >> 2u;
                                                    float2 _5710 = float2(0.0f, 0.0f);
                                                    uint _5713 = asuint(_5710.x);
                                                    uint _5723 = min((_205 + _5713), NULL_SLOT);
                                                    uint _5730 = (8355711u);
                                                    uint _5732 = asuint(asfloat(_5730));
                                                    uint _5737 = min(((_5695 >> 16u) | ((_5694 & 255u) << 16u)), 2097151u);
                                                    uint _5740 = min((_5737 << 3u), 2147483584u) >> 2u;
                                                    float2 _5747 = float2(0.0f, 0.0f);
                                                    uint _5750 = asuint(_5747.x);
                                                    uint _5760 = min((_205 + _5750), NULL_SLOT);
                                                    uint _5767 = (9u);
                                                    uint _5772 = asuint(asfloat(_5767)) >> ((24u & (_5629 << 3u)) & 31u);
                                                    uint _5774 = _5637 & 31u;
                                                    uint _5797 = ((1792u & ((1058u >> _5774) << 8u)) | ((1127293456u >> _5774) & 7u)) | (112u & ((1127293456u >> ((28u & (16u + _5637)) & 31u)) << 4u));
                                                    uint _5811 = 12u * ((((_5797 >> ((12u & _5772) & 31u)) & 7u) << 8u) >> 8u);
                                                    uint _5814 = 12u * ((((_5797 >> ((12u & (_5772 << 2u)) & 31u)) & 7u) << 8u) >> 8u);
                                                    uint _5817 = 12u * ((((_5797 >> ((12u & ((66072u >> ((30u & (_5772 << 1u)) & 31u)) << 2u)) & 31u)) & 7u) << 8u) >> 8u);
                                                    uint _5818 = _5814 + _5684;
                                                    bool _5822 = _5367 && (_5388 && (_5630 && (_5818 < _5814)));
                                                    uint _5827 = _5817 + _5684;
                                                    bool _5831 = _5367 && (_5388 && (_5630 && (_5827 < _5817)));
                                                    uint _5836 = _5811 + _5684;
                                                    bool _5840 = _5367 && (_5388 && (_5630 && (_5836 < _5811)));
                                                    uint _5849 = min(((_5818 >> 16u) | (((_5694 + uint(_5369 ? _5822 : (_5370 && _5822))) & 255u) << 16u)), 2097151u);
                                                    uint _5852 = min((_5849 << 3u), 2147483584u) >> 2u;
                                                    float2 _5859 = float2(0.0f, 0.0f);
                                                    uint _5862 = asuint(_5859.x);
                                                    uint _5872 = min((_205 + _5862), NULL_SLOT);
                                                    uint _5877 = min((asuint(_5859.y) + (_5818 & 65535u)), 2147483584u) >> 2u;
                                                    uint _5879 = rt_pool.Load(rq2_tri + 12u);
                                                    uint _5882 = rt_pool.Load(rq2_tri + 12u + 4u);
                                                    uint _5885 = rt_pool.Load(rq2_tri + 12u + 8u);
                                                    float3 _5887 = asfloat(uint3(_5879, _5882, _5885));
                                                    float _5888 = _5887.x;
                                                    float _5890 = _5887.y;
                                                    float _5892 = _5887.z;
                                                    uint _5898 = min(((_5827 >> 16u) | (((_5694 + uint(_5369 ? _5831 : (_5370 && _5831))) & 255u) << 16u)), 2097151u);
                                                    uint _5901 = min((_5898 << 3u), 2147483584u) >> 2u;
                                                    float2 _5908 = float2(0.0f, 0.0f);
                                                    uint _5911 = asuint(_5908.x);
                                                    uint _5921 = min((_205 + _5911), NULL_SLOT);
                                                    uint _5926 = min((asuint(_5908.y) + (_5827 & 65535u)), 2147483584u) >> 2u;
                                                    uint _5928 = rt_pool.Load(rq2_tri + 0u);
                                                    uint _5931 = rt_pool.Load(rq2_tri + 0u + 4u);
                                                    uint _5934 = rt_pool.Load(rq2_tri + 0u + 8u);
                                                    float3 _5936 = asfloat(uint3(_5928, _5931, _5934));
                                                    float _5937 = _5936.x;
                                                    float _5939 = _5936.y;
                                                    float _5941 = _5936.z;
                                                    uint _5948 = min(((_5836 >> 16u) | (((_5694 + uint(_5369 ? _5840 : (_5370 && _5840))) & 255u) << 16u)), 2097151u);
                                                    uint _5951 = min((_5948 << 3u), 2147483584u) >> 2u;
                                                    float2 _5958 = float2(0.0f, 0.0f);
                                                    uint _5961 = asuint(_5958.x);
                                                    uint _5971 = min((_205 + _5961), NULL_SLOT);
                                                    uint _5976 = min((asuint(_5958.y) + (_5836 & 65535u)), 2147483584u) >> 2u;
                                                    float3 _5986 = asfloat(rt_pool.Load3(rq2_tri + 24u));
                                                    rt_count(5u, !(dot(cross(_5887 - _5936, _5986 - _5936), cross(_5887 - _5936, _5986 - _5936)) > 0.0f));
                                                    float _5987 = _5986.x;
                                                    float _5989 = _5986.y;
                                                    float _5991 = _5986.z;
                                                    bool _5993 = !(16777215u < _5732);
                                                    bool _5995 = _5369 ? _5993 : (_5370 ? _5993 : true);
                                                    uint _6037;
                                                    uint _6038;
                                                    uint _6039;
                                                    uint _6040;
                                                    uint _6041;
                                                    uint _6042;
                                                    uint _6043;
                                                    uint _6044;
                                                    uint _6045;
                                                    if (_5995)
                                                    {
                                                        _6037 = asuint(_5937);
                                                        _6038 = asuint(_5939);
                                                        _6039 = asuint(_5941);
                                                        _6040 = asuint(_5888);
                                                        _6041 = asuint(_5890);
                                                        _6042 = asuint(_5892);
                                                        _6043 = asuint(_5987);
                                                        _6044 = asuint(_5989);
                                                        _6045 = asuint(_5991);
                                                    }
                                                    else
                                                    {
                                                        bool _5996 = int(0u) > int(_5732);
                                                        bool _5998 = _5369 ? _5996 : (_5370 && _5996);
                                                        uint _6003 = _5998 ? (16711422u - (_5998 ? (16777215u & _5732) : 1065353216u)) : 1065353216u;
                                                        float _6016 = asfloat(_5998 ? (2139095040u & (_5998 ? (_6003 << 23u) : 1065353216u)) : 1065353216u);
                                                        precise float _6017 = _5937 * _6016;
                                                        float _6019 = asfloat(_5998 ? (2139095040u & (_5998 ? (_6003 << 15u) : _5353)) : 1065353216u);
                                                        precise float _6020 = _5939 * _6019;
                                                        float _6022 = asfloat(_5998 ? (2139095040u & (_5998 ? (_6003 << 7u) : 1065353216u)) : 1065353216u);
                                                        precise float _6023 = _5941 * _6022;
                                                        precise float _6025 = _5888 * _6016;
                                                        precise float _6027 = _5890 * _6019;
                                                        precise float _6029 = _5892 * _6022;
                                                        precise float _6031 = _5987 * _6016;
                                                        precise float _6033 = _5989 * _6019;
                                                        precise float _6035 = _5991 * _6022;
                                                        _6037 = asuint(_6017);
                                                        _6038 = asuint(_6020);
                                                        _6039 = asuint(_6023);
                                                        _6040 = asuint(_6025);
                                                        _6041 = asuint(_6027);
                                                        _6042 = asuint(_6029);
                                                        _6043 = asuint(_6031);
                                                        _6044 = asuint(_6033);
                                                        _6045 = asuint(_6035);
                                                    }
                                                    float _6047 = asfloat(_6038);
                                                    precise float _6048 = asfloat(_6044) - _6047;
                                                    precise float _6050 = asfloat(_6041) - _6047;
                                                    float _6052 = asfloat(_6037);
                                                    precise float _6053 = asfloat(_6040) - _6052;
                                                    precise float _6055 = asfloat(_6043) - _6052;
                                                    float _6057 = asfloat(_6039);
                                                    precise float _6058 = asfloat(_6042) - _6057;
                                                    precise float _6059 = _6048 * _6048;
                                                    precise float _6060 = _6050 * _6050;
                                                    precise float _6062 = asfloat(_6045) - _6057;
                                                    precise float _6063 = _6055 * _6055;
                                                    precise float _6064 = _6063 + _6059;
                                                    precise float _6065 = _6053 * _6053;
                                                    precise float _6066 = _6065 + _6060;
                                                    precise float _6067 = _6062 * _6062;
                                                    precise float _6068 = _6067 + _6064;
                                                    precise float _6069 = _6058 * _6058;
                                                    precise float _6070 = _6069 + _6066;
                                                    float _6071 = rsqrt(_6068);
                                                    float _6072 = rsqrt(_6070);
                                                    precise float _6073 = _6062 * _6071;
                                                    precise float _6074 = _6055 * _6071;
                                                    precise float _6075 = _6048 * _6071;
                                                    precise float _6076 = _6053 * _6072;
                                                    precise float _6077 = _6058 * _6072;
                                                    precise float _6078 = _6050 * _6072;
                                                    precise float _6079 = _6076 * _6073;
                                                    precise float _6080 = _6077 * _6075;
                                                    precise float _6081 = (-0.0f) - _6079;
                                                    precise float _6082 = _6077 * _6074;
                                                    precise float _6083 = _6082 + _6081;
                                                    precise float _6084 = _6078 * _6074;
                                                    precise float _6085 = (-0.0f) - _6080;
                                                    precise float _6086 = _6078 * _6073;
                                                    precise float _6087 = _6086 + _6085;
                                                    precise float _6088 = _6083 * _6083;
                                                    precise float _6089 = (-0.0f) - _6084;
                                                    precise float _6090 = _6076 * _6075;
                                                    precise float _6091 = _6090 + _6089;
                                                    precise float _6092 = _6087 * _6087;
                                                    precise float _6093 = _6092 + _6088;
                                                    precise float _6094 = _6091 * _6091;
                                                    precise float _6095 = _6094 + _6093;
                                                    float _6096 = rsqrt(_6095);
                                                    precise float _6097 = _6096 * _6087;
                                                    uint _6098 = asuint(_6097);
                                                    precise float _6099 = _6096 * _6083;
                                                    uint _6100 = asuint(_6099);
                                                    precise float _6101 = _6096 * _6091;
                                                    uint _6102 = asuint(_6101);
                                                    uint _20431;
                                                    uint _20437;
                                                    uint _20440;
                                                    if (_5995)
                                                    {
                                                        _20431 = _6102;
                                                        _20437 = _6100;
                                                        _20440 = _6098;
                                                    }
                                                    else
                                                    {
                                                        uint _6104 = (_5732 >> 24u) & 63u;
                                                        bool _6107 = !(0u != _6104);
                                                        uint _20430;
                                                        uint _20436;
                                                        uint _20439;
                                                        if (_5369 ? _6107 : (_5370 ? _6107 : true))
                                                        {
                                                            _20430 = _6102;
                                                            _20436 = _6100;
                                                            _20439 = _6098;
                                                        }
                                                        else
                                                        {
                                                            uint _6113 = (9u * ((_6104 << 8u) >> 8u)) << 2u;
                                                            uint _6114 = _6113 + 29272u;
                                                            uint _6119 = (_6114 - 29272u) >> 2u;
                                                            uint _6128 = ((_6114 + 4u) - 29272u) >> 2u;
                                                            uint _6135 = ((_6114 + 8u) - 29272u) >> 2u;
                                                            uint _6142 = ((_6114 + 12u) - 29272u) >> 2u;
                                                            uint _6147 = 29288u + _6113;
                                                            uint _6150 = (_6147 - 29272u) >> 2u;
                                                            uint _6157 = ((_6147 + 4u) - 29272u) >> 2u;
                                                            uint _6164 = ((_6147 + 8u) - 29272u) >> 2u;
                                                            uint _6171 = ((_6147 + 12u) - 29272u) >> 2u;
                                                            uint _6177 = ((_6113 + 29304u) - 29272u) >> 2u;
                                                            precise float _6183 = _6097 * asfloat(_138[(_6135 > 1193u) ? 1193u : _6135]);
                                                            precise float _6185 = _6097 * asfloat(_138[(_6128 > 1193u) ? 1193u : _6128]);
                                                            precise float _6187 = _6097 * asfloat(_138[(_6119 > 1193u) ? 1193u : _6119]);
                                                            precise float _6189 = asfloat(_138[(_6157 > 1193u) ? 1193u : _6157]) * _6099;
                                                            precise float _6190 = _6189 + _6183;
                                                            precise float _6192 = asfloat(_138[(_6150 > 1193u) ? 1193u : _6150]) * _6099;
                                                            precise float _6193 = _6192 + _6185;
                                                            precise float _6195 = asfloat(_138[(_6142 > 1193u) ? 1193u : _6142]) * _6099;
                                                            precise float _6196 = _6195 + _6187;
                                                            precise float _6198 = asfloat(_138[(_6177 > 1193u) ? 1193u : _6177]) * _6101;
                                                            precise float _6199 = _6198 + _6190;
                                                            precise float _6202 = asfloat(_138[(_6171 > 1193u) ? 1193u : _6171]) * _6101;
                                                            precise float _6203 = _6202 + _6193;
                                                            precise float _6206 = asfloat(_138[(_6164 > 1193u) ? 1193u : _6164]) * _6101;
                                                            precise float _6207 = _6206 + _6196;
                                                            _20430 = asuint(_6199);
                                                            _20436 = asuint(_6203);
                                                            _20439 = asuint(_6207);
                                                        }
                                                        _20431 = _20430;
                                                        _20437 = _20436;
                                                        _20440 = _20439;
                                                    }
                                                    _20432 = _20431;
                                                    _20435 = 4294967295u;
                                                    _20438 = _20437;
                                                    _20441 = _20440;
                                                }
                                                _6212 = _20432;
                                                _6213 = _20435;
                                                _6214 = _20438;
                                                _6215 = _20441;
                                            }
                                            bool _6216 = 4294967295u == _6213;
                                            bool _6217 = !_6216;
                                            uint _6385;
                                            uint _6386;
                                            uint _6387;
                                            if (_5369 ? _6217 : (_5370 ? _6217 : true))
                                            {
                                                _6385 = 0u;
                                                _6386 = 0u;
                                                _6387 = 0u;
                                            }
                                            else
                                            {
                                                uint _6220 = 16u | _5381;
                                                uint _6221 = 32u | _5381;
                                                uint _6224 = min(((_5381 >> 16u) | _5392), 2097151u);
                                                uint _6227 = min((_6224 << 3u), 2147483584u) >> 2u;
                                                float2 _6234 = float2(0.0f, 0.0f);
                                                uint _6237 = asuint(_6234.x);
                                                uint _6247 = min((_205 + _6237), NULL_SLOT);
                                                uint _6252 = min((asuint(_6234.y) + (_5381 & 65535u)), 2147483584u) >> 2u;
                                                uint _6254 = (asuint(rq2_o2w[0][0]));
                                                uint _6257 = (asuint(rq2_o2w[0][1]));
                                                uint _6260 = (asuint(rq2_o2w[0][2]));
                                                float3 _6262 = asfloat(uint3(_6254, _6257, _6260));
                                                uint _6269 = min(((_6220 >> 16u) | _5392), 2097151u);
                                                uint _6272 = min((_6269 << 3u), 2147483584u) >> 2u;
                                                float2 _6279 = float2(0.0f, 0.0f);
                                                uint _6282 = asuint(_6279.x);
                                                uint _6292 = min((_205 + _6282), NULL_SLOT);
                                                uint _6297 = min((asuint(_6279.y) + (_6220 & 65535u)), 2147483584u) >> 2u;
                                                uint _6299 = (asuint(rq2_o2w[1][0]));
                                                uint _6302 = (asuint(rq2_o2w[1][1]));
                                                uint _6305 = (asuint(rq2_o2w[1][2]));
                                                float3 _6307 = asfloat(uint3(_6299, _6302, _6305));
                                                uint _6313 = min(((_6221 >> 16u) | _5392), 2097151u);
                                                uint _6316 = min((_6313 << 3u), 2147483584u) >> 2u;
                                                float2 _6323 = float2(0.0f, 0.0f);
                                                uint _6326 = asuint(_6323.x);
                                                uint _6336 = min((_205 + _6326), NULL_SLOT);
                                                uint _6341 = min((asuint(_6323.y) + (_6221 & 65535u)), 2147483584u) >> 2u;
                                                float3 _6351 = asfloat(uint3((asuint(rq2_o2w[2][0])), (asuint(rq2_o2w[2][1])), (asuint(rq2_o2w[2][2]))));
                                                float _6355 = asfloat(_6215);
                                                precise float _6356 = _6355 * _6262.x;
                                                precise float _6357 = _6355 * _6307.x;
                                                precise float _6358 = _6355 * _6351.x;
                                                float _6359 = asfloat(_6214);
                                                precise float _6360 = _6262.y * _6359;
                                                precise float _6361 = _6360 + _6356;
                                                precise float _6362 = _6307.y * _6359;
                                                precise float _6363 = _6362 + _6357;
                                                precise float _6364 = _6351.y * _6359;
                                                precise float _6365 = _6364 + _6358;
                                                bool _6366 = _6216 && (254u == _5342);
                                                float _6371 = asfloat(_6212);
                                                precise float _6372 = _6262.z * _6371;
                                                precise float _6373 = _6372 + _6361;
                                                precise float _6374 = _6307.z * _6371;
                                                precise float _6375 = _6374 + _6363;
                                                precise float _6376 = _6351.z * _6371;
                                                precise float _6377 = _6376 + _6365;
                                                float _6378 = asfloat((_5369 ? _6366 : (_5370 && _6366)) ? 1065353216u : 3212836864u);
                                                precise float _6379 = _6378 * _6373;
                                                precise float _6381 = _6378 * _6375;
                                                precise float _6383 = _6378 * _6377;
                                                _6385 = asuint(_6381);
                                                _6386 = asuint(_6379);
                                                _6387 = asuint(_6383);
                                            }
                                            uint _6545;
                                            uint _6546;
                                            uint _6547;
                                            uint _6548;
                                            uint _6549;
                                            uint _6550;
                                            if (_5369 || _5371)
                                            {
                                                _6545 = _5381;
                                                _6546 = 0u;
                                                _6547 = 4294967295u;
                                                _6548 = 0u;
                                                _6549 = 4294967295u;
                                                _6550 = 3212836864u;
                                            }
                                            else
                                            {
                                                uint _6389 = _5374 | 112u;
                                                uint _6390 = _6389 + _5378;
                                                uint _6398 = min(((_6390 >> 16u) | (((_5385 + uint(_6390 < _6389)) & 255u) << 16u)), 2097151u);
                                                uint _6401 = min((_6398 << 3u), 2147483584u) >> 2u;
                                                float2 _6408 = float2(0.0f, 0.0f);
                                                uint _6411 = asuint(_6408.x);
                                                uint _6421 = min((_205 + _6411), NULL_SLOT);
                                                uint _6428 = (rq2_index);
                                                uint _6536;
                                                uint _6537;
                                                if (_5429)
                                                {
                                                    _6536 = _5381;
                                                    _6537 = 4294967295u;
                                                }
                                                else
                                                {
                                                    uint _6432 = 60u | _5381;
                                                    uint _6433 = 7u & _5346;
                                                    uint _6437 = min(((_6432 >> 16u) | _5392), 2097151u);
                                                    uint _6440 = min((_6437 << 3u), 2147483584u) >> 2u;
                                                    float2 _6447 = float2(0.0f, 0.0f);
                                                    uint _6450 = asuint(_6447.x);
                                                    uint _6460 = min((_205 + _6450), NULL_SLOT);
                                                    uint _6467 = (0u);
                                                    uint64_t _6474 = uint64_t(_5346 >> 3u) << 6ull;
                                                    uint _6480 = (_5367 && (_5388 && (2u > _6433))) ? ((_6433 << 2u) + 52u) : 52u;
                                                    uint _6481 = _6480 + uint(_6474);
                                                    uint64_t _6488 = uint64_t(asuint(asfloat(_6467))) << 8ull;
                                                    uint _6492 = _6481 + uint(_6488);
                                                    uint _6503 = min(((_6492 >> 16u) | (((((uint(_6474 >> 32ull) + uint(_5367 && (_5388 && (_6481 < _6480)))) + uint(_6488 >> 32ull)) + uint(_5367 && (_5388 && (_6492 < _6481)))) & 255u) << 16u)), 2097151u);
                                                    uint _6506 = min((_6503 << 3u), 2147483584u) >> 2u;
                                                    float2 _6513 = float2(0.0f, 0.0f);
                                                    uint _6516 = asuint(_6513.x);
                                                    uint _6526 = min((_205 + _6516), NULL_SLOT);
                                                    _6536 = _6492;
                                                    _6537 = asuint(asfloat((rq2_prim)));
                                                }
                                                precise float _6540 = 0.0f + _5355;
                                                _6545 = _6536;
                                                _6546 = (asfloat(_5349) <= _5355) ? _5348 : 0u;
                                                _6547 = 65535u & asuint(asfloat(_6428));
                                                _6548 = uint(254u == _5342);
                                                _6549 = _6537;
                                                _6550 = asuint(_6540);
                                            }
                                            _20047 = _5366;
                                            _20059 = _5358;
                                            _20071 = _5626;
                                            _20083 = _6545;
                                            _20095 = _6546;
                                            _20107 = _6547;
                                            _20119 = _5347;
                                            _20131 = _5527 + (16777215u & asuint(asfloat(_5424)));
                                            _20143 = _6548;
                                            _20155 = _6549;
                                            _20167 = _6550;
                                            _20179 = 1u;
                                            _20191 = _5344;
                                            _20203 = _5363;
                                            _20215 = _6385;
                                            _20227 = _6386;
                                            _20239 = _6387;
                                        }
                                        _20048 = _20047;
                                        _20060 = _20059;
                                        _20072 = _20071;
                                        _20084 = _20083;
                                        _20096 = _20095;
                                        _20108 = _20107;
                                        _20120 = _20119;
                                        _20132 = _20131;
                                        _20144 = _20143;
                                        _20156 = _20155;
                                        _20168 = _20167;
                                        _20180 = _20179;
                                        _20192 = _20191;
                                        _20204 = _20203;
                                        _20216 = _20215;
                                        _20228 = _20227;
                                        _20240 = _20239;
                                        _20630 = true;
                                    }
                                    else
                                    {
                                        _20048 = _591;
                                        _20060 = _591;
                                        _20072 = _591;
                                        _20084 = _591;
                                        _20096 = _591;
                                        _20108 = _591;
                                        _20120 = _591;
                                        _20132 = _591;
                                        _20144 = _591;
                                        _20156 = _591;
                                        _20168 = _591;
                                        _20180 = _591;
                                        _20192 = _591;
                                        _20204 = _591;
                                        _20216 = _591;
                                        _20228 = _591;
                                        _20240 = _591;
                                        _20630 = false;
                                    }
                                    _20049 = _20048;
                                    _20061 = _20060;
                                    _20073 = _20072;
                                    _20085 = _20084;
                                    _20097 = _20096;
                                    _20109 = _20108;
                                    _20121 = _20120;
                                    _20133 = _20132;
                                    _20145 = _20144;
                                    _20157 = _20156;
                                    _20169 = _20168;
                                    _20181 = _20180;
                                    _20193 = _20192;
                                    _20205 = _20204;
                                    _20217 = _20216;
                                    _20229 = _20228;
                                    _20241 = _20240;
                                    _20606 = _20605;
                                    _20631 = _20630;
                                }
                                _20050 = _20049;
                                _20062 = _20061;
                                _20074 = _20073;
                                _20086 = _20085;
                                _20098 = _20097;
                                _20110 = _20109;
                                _20122 = _20121;
                                _20134 = _20133;
                                _20146 = _20145;
                                _20158 = _20157;
                                _20170 = _20169;
                                _20182 = _20181;
                                _20194 = _20193;
                                _20206 = _20205;
                                _20218 = _20217;
                                _20230 = _20229;
                                _20242 = _20241;
                                _20607 = _20606;
                                _20632 = _20631;
                            }
                            _20051 = _20050;
                            _20063 = _20062;
                            _20075 = _20074;
                            _20087 = _20086;
                            _20099 = _20098;
                            _20111 = _20110;
                            _20123 = _20122;
                            _20135 = _20134;
                            _20147 = _20146;
                            _20159 = _20158;
                            _20171 = _20170;
                            _20183 = _20182;
                            _20195 = _20194;
                            _20207 = _20206;
                            _20219 = _20218;
                            _20231 = _20230;
                            _20243 = _20242;
                            _20608 = _20607;
                            _20633 = _20632;
                        }
                        _20052 = _20051;
                        _20064 = _20063;
                        _20076 = _20075;
                        _20088 = _20087;
                        _20100 = _20099;
                        _20112 = _20111;
                        _20124 = _20123;
                        _20136 = _20135;
                        _20148 = _20147;
                        _20160 = _20159;
                        _20172 = _20171;
                        _20184 = _20183;
                        _20196 = _20195;
                        _20208 = _20207;
                        _20220 = _20219;
                        _20232 = _20231;
                        _20244 = _20243;
                        _20609 = _20608;
                        _20634 = _20633;
                    }
                    _12166 = _20052;
                    _12167 = _20064;
                    _12168 = _20076;
                    _12169 = _20088;
                    _12170 = _20100;
                    _12171 = _20112;
                    _12172 = _20124;
                    _12173 = _20136;
                    _12174 = _20148;
                    _12175 = _20160;
                    _12176 = _20172;
                    _12177 = _20184;
                    _12178 = _20196;
                    _12179 = _20208;
                    _12180 = _20220;
                    _12181 = _20232;
                    _12182 = _20244;
                    _20617 = _20609;
                    _19689 = _20634;
                }
                bool _19687;
                uint _19869;
                uint _19875;
                if (_19689)
                {
                    uint _12186 = min((((_202 + 640u) >> 5u) << 2u), 2147483584u);
                    uint _12191 = min((((_202 + 800u) >> 5u) << 2u), 2147483584u);
                    uint _12196 = min((((_169 + 384u) >> 5u) << 2u), 2147483584u);
                    bool _12197 = 31u != _12167;
                    bool _12198 = _189 != 2u;
                    uint _12762;
                    bool _19717;
                    bool _20619;
                    if (_12197 ? (!_12198) : true)
                    {
                        _12762 = _12169;
                        _20619 = _20617;
                        _19717 = true;
                    }
                    else
                    {
                        uint _12201 = _12167 * 4u;
                        uint _12206 = asuint(asfloat(table_lists.Load<uint>((_12186 >> 2u) * 4 + 0)));
                        uint _12214 = asuint(asfloat(view_shifts.Load<uint>((min((min(_12206, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                        uint _12215 = _12201 + _12214;
                        uint _12218 = min(_12206, NULL_SLOT);
                        uint _12235 = asuint(asfloat(table_lists.Load<uint>((min((((_169 + 672u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                        bool _12237 = (_12235 >> 31u) != 0u;
                        uint _12241 = min((_12237 ? HEAP_VIEW_SLOT : _12235), NULL_SLOT);
                        precise float _12252 = 1.0f / _834;
                        uint _12261 = asuint(asfloat(table_lists.Load<uint>((_12191 >> 2u) * 4 + 0)));
                        uint _12262 = min(_12261, NULL_SLOT);
                        uint _12271 = asuint(asfloat(view_shifts.Load<uint>((min((min(_12261, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                        uint _12272 = 1588u + _12271;
                        uint _12281 = 1592u + _12271;
                        uint _12290 = 1596u + _12271;
                        uint _12299 = 1600u + _12271;
                        float _12307 = asfloat(heap_ByteAddressBuffer(_12262).Load<uint>((min(((_12299 < _12271) ? 1600u : _12299), 2147483584u) >> 2u) * 4 + 0));
                        uint _12308 = 1680u + _12271;
                        precise float _12322 = (-0.0f) - _854;
                        precise float _12324 = asfloat(uint3(_591, _591, heap_ByteAddressBuffer(_12241).Load<uint>(((min(((_12237 ? (_12235 << 4u) : 0u) + 192u), 2147483584u) >> 2u) + 2u) * 4 + 0))).z + mad(spvUnpackHalf2x16(asuint(asfloat(heap_ByteAddressBuffer(_12218).Load<uint>((min(((_12215 < _12214) ? _12201 : _12215), 2147483584u) >> 2u) * 4 + 0)))).x, 1.0f, _12322);
                        float _12325 = asfloat((_12197 && (_12198 && ((0.0f < _834) || (0.0f > _834)))) ? asuint(_12252) : 0u);
                        precise float _12326 = _12324 * _12325;
                        float _12330 = ((_12324 == 0.0f) || (_12325 == 0.0f)) ? 0.0f : _12326;
                        uint _12331 = asuint(_12330);
                        float _12340 = (((953267991u | _12331) & 2147483647u) == 0u) ? asfloat(953267991u & _12331) : max(9.9999997473787516355514526367188e-05f, _12330);
                        float _12341 = mad(_12340, _830, _848);
                        float _12342 = mad(_12340, _826, _851);
                        float _12343 = mad(_12340, _834, _854);
                        uint _12345 = asuint(mad(_12307, _12341, asfloat(heap_ByteAddressBuffer(_12262).Load<uint>((min(((_12272 < _12271) ? 1588u : _12272), 2147483584u) >> 2u) * 4 + 0))));
                        uint _12347 = asuint(mad(_12307, _12342, asfloat(heap_ByteAddressBuffer(_12262).Load<uint>((min(((_12281 < _12271) ? 1592u : _12281), 2147483584u) >> 2u) * 4 + 0))));
                        uint _12349 = asuint(mad(asfloat(heap_ByteAddressBuffer(_12262).Load<uint>((min(((_12308 < _12271) ? 1680u : _12308), 2147483584u) >> 2u) * 4 + 0)), _12343, asfloat(heap_ByteAddressBuffer(_12262).Load<uint>((min(((_12290 < _12271) ? 1596u : _12290), 2147483584u) >> 2u) * 4 + 0))));
                        uint _12352;
                        _12352 = 0u;
                        bool _19719;
                        bool _20618;
                        uint _12350 = 0u;
                        uint _12354 = _12349;
                        uint _12356 = _12347;
                        uint _12358 = _12345;
                        float _12360;
                        float _12363;
                        float _12366;
                        uint _12369;
                        uint _12370;
                        uint _12371;
                        bool _12374;
                        for (;;)
                        {
                            _12360 = asfloat(_12358);
                            _12363 = asfloat(_12356);
                            _12366 = asfloat(_12354);
                            _12369 = 2147483647u & _12358;
                            _12370 = 2147483647u & _12356;
                            _12371 = 2147483647u & _12354;
                            _12374 = (abs(_12360) >= 1.0f) ? false : ((abs(_12363) >= 1.0f) ? false : (!(abs(_12366) >= 1.0f)));
                            uint _12403;
                            if (_12374)
                            {
                                _12403 = 0u;
                            }
                            else
                            {
                                uint _12379 = asuint(asfloat(table_lists.Load<uint>((_12191 >> 2u) * 4 + 0)));
                                uint _12380 = min(_12379, NULL_SLOT);
                                uint _12389 = asuint(asfloat(view_shifts.Load<uint>((min((min(_12379, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                                uint _12390 = 1840u + _12389;
                                _12403 = ((asuint(asfloat(heap_ByteAddressBuffer(_12380).Load<uint>((min(((_12390 < _12389) ? 1840u : _12390), 2147483584u) >> 2u) * 4 + 0))) + 4294967295u) > _12352) ? 4294967295u : 0u;
                            }
                            if (4294967295u == _12403)
                            {
                                uint _12353 = _12352 + 1u;
                                uint _12697 = _12353 << 4u;
                                uint _12698 = _12697 + 1588u;
                                uint _12699 = _12697 + 1680u;
                                uint _12704 = asuint(asfloat(table_lists.Load<uint>((_12191 >> 2u) * 4 + 0)));
                                uint _12705 = min(_12704, NULL_SLOT);
                                uint _12714 = asuint(asfloat(view_shifts.Load<uint>((min((min(_12704, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                                uint _12715 = _12698 + _12714;
                                uint _12723 = _12698 + 4u;
                                uint _12724 = _12723 + _12714;
                                uint _12732 = _12698 + 8u;
                                uint _12733 = _12732 + _12714;
                                uint _12741 = _12698 + 12u;
                                uint _12742 = _12741 + _12714;
                                float _12749 = asfloat(heap_ByteAddressBuffer(_12705).Load<uint>((min(((_12742 < _12714) ? _12741 : _12742), 2147483584u) >> 2u) * 4 + 0));
                                uint _12750 = _12699 + _12714;
                                uint _12351 = _12350 + 1u;
                                if (_12351 < 4096u)
                                {
                                    _12350 = _12351;
                                    _12352 = _12353;
                                    _12354 = asuint(mad(asfloat(heap_ByteAddressBuffer(_12705).Load<uint>((min(((_12750 < _12714) ? _12699 : _12750), 2147483584u) >> 2u) * 4 + 0)), _12343, asfloat(heap_ByteAddressBuffer(_12705).Load<uint>((min(((_12733 < _12714) ? _12732 : _12733), 2147483584u) >> 2u) * 4 + 0))));
                                    _12356 = asuint(mad(_12749, _12342, asfloat(heap_ByteAddressBuffer(_12705).Load<uint>((min(((_12724 < _12714) ? _12723 : _12724), 2147483584u) >> 2u) * 4 + 0))));
                                    _12358 = asuint(mad(_12749, _12341, asfloat(heap_ByteAddressBuffer(_12705).Load<uint>((min(((_12715 < _12714) ? _12698 : _12715), 2147483584u) >> 2u) * 4 + 0))));
                                    continue;
                                }
                                else
                                {
                                    _20618 = true;
                                    _19719 = false;
                                    break;
                                }
                            }
                            else
                            {
                                _20618 = false;
                                _19719 = true;
                                break;
                            }
                        }
                        uint _20030;
                        bool _20649;
                        if (_19719)
                        {
                            uint _20029;
                            if ((1.0f < asfloat(_12369)) || ((1.0f < asfloat(_12370)) || (1.0f < asfloat(_12371))))
                            {
                                _20029 = _12352;
                            }
                            else
                            {
                                uint _12417 = asuint(asfloat(table_lists.Load<uint>((_12191 >> 2u) * 4 + 0)));
                                uint _12418 = min(_12417, NULL_SLOT);
                                uint _12427 = asuint(asfloat(view_shifts.Load<uint>((min((min(_12417, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                                uint _12428 = 1420u + _12427;
                                uint _12437 = asuint(asfloat(heap_ByteAddressBuffer(_12418).Load<uint>((min(((_12428 < _12427) ? 1420u : _12428), 2147483584u) >> 2u) * 4 + 0)));
                                uint _12438 = 1424u + _12427;
                                uint _12447 = asuint(asfloat(heap_ByteAddressBuffer(_12418).Load<uint>((min(((_12438 < _12427) ? 1424u : _12438), 2147483584u) >> 2u) * 4 + 0)));
                                float _12448 = mad(_12366, 0.5f, 0.5f);
                                float _12449 = mad(_12360, 0.5f, 0.5f);
                                float _12450 = float(_12447);
                                float _12451 = float(_12437);
                                precise float _12454 = _12450 * _12448;
                                float _12458 = ((_12450 == 0.0f) || (_12448 == 0.0f)) ? 0.0f : _12454;
                                float _12459 = mad(_12363, 0.5f, 0.5f);
                                uint _12461 = uint(int(mad(_12450, _12448, -0.5f)));
                                precise float _12463 = _12451 * _12459;
                                bool _12464 = _12451 == 0.0f;
                                float _12467 = (_12464 || (_12459 == 0.0f)) ? 0.0f : _12463;
                                uint _12468 = uint(int(mad(_12451, _12449, -0.5f)));
                                precise float _12469 = _12451 * _12449;
                                float _12472 = (_12464 || (_12449 == 0.0f)) ? 0.0f : _12469;
                                uint _12473 = uint(int(mad(_12451, _12459, -0.5f)));
                                uint _12628;
                                uint _12479;
                                uint _12481;
                                uint _12483;
                                uint _12485;
                                uint _12474 = 0u;
                                uint _12476 = 0u;
                                uint _12478 = 4294967295u;
                                uint _12480 = 4294967295u;
                                uint _12482 = 4294967295u;
                                uint _12484 = 0u;
                                bool _12487;
                                uint _12488;
                                bool _12489;
                                bool _12490;
                                bool _12492;
                                for (;;)
                                {
                                    _12487 = _12437 <= _12473;
                                    _12488 = (_12476 >> 2u) + _12468;
                                    _12489 = _12447 <= _12461;
                                    _12490 = _12437 <= _12488;
                                    _12492 = _12487 || (_12489 || _12490);
                                    uint _12531;
                                    uint _12532;
                                    uint _12533;
                                    uint _12534;
                                    if (_12492)
                                    {
                                        _12531 = _12478;
                                        _12532 = _12480;
                                        _12533 = _12482;
                                        _12534 = _12484;
                                    }
                                    else
                                    {
                                        uint _20043;
                                        uint _20044;
                                        uint _20045;
                                        uint _20046;
                                        if (int(4294967295u) < int((_12461 | _12488) | _12473))
                                        {
                                            precise float _12497 = 0.5f - _12467;
                                            precise float _12499 = 0.5f - _12472;
                                            precise float _12500 = 0.5f - _12458;
                                            precise float _12501 = _12497 + float(int(_12473));
                                            precise float _12503 = _12499 + float(int(_12488));
                                            precise float _12504 = _12501 * _12501;
                                            precise float _12507 = _12500 + float(int(_12461));
                                            float _12510 = rsqrt(mad(_12507, _12507, mad(_12503, _12503, (_12501 == 0.0f) ? 0.0f : _12504)));
                                            precise float _12511 = _12510 * _12507;
                                            float _12516 = clamp(((_12510 == 0.0f) || (_12507 == 0.0f)) ? 0.0f : _12511, 0.0f, 1.0f);
                                            uint _12517 = asuint(_12516);
                                            float _12518 = asfloat(_12484);
                                            bool _12519 = _12516 > _12518;
                                            _20043 = _12519 ? _12461 : _12478;
                                            _20044 = _12519 ? _12473 : _12480;
                                            _20045 = _12519 ? _12488 : _12482;
                                            _20046 = asuint((((_12517 | _12484) & 2147483647u) == 0u) ? asfloat(_12517 & _12484) : max(_12516, _12518));
                                        }
                                        else
                                        {
                                            _20043 = _12478;
                                            _20044 = _12480;
                                            _20045 = _12482;
                                            _20046 = _12484;
                                        }
                                        _12531 = _20043;
                                        _12532 = _20044;
                                        _12533 = _20045;
                                        _12534 = _20046;
                                    }
                                    uint _12535 = 1u + _12461;
                                    bool _12536 = _12447 <= _12535;
                                    uint _12577;
                                    uint _12578;
                                    uint _12579;
                                    uint _12580;
                                    if (_12487 || (_12490 || _12536))
                                    {
                                        _12577 = _12531;
                                        _12578 = _12532;
                                        _12579 = _12533;
                                        _12580 = _12534;
                                    }
                                    else
                                    {
                                        uint _20039;
                                        uint _20040;
                                        uint _20041;
                                        uint _20042;
                                        if (int(4294967295u) < int((_12535 | _12488) | _12473))
                                        {
                                            precise float _12543 = 0.5f - _12467;
                                            precise float _12545 = 0.5f - _12472;
                                            precise float _12546 = 0.5f - _12458;
                                            precise float _12547 = _12543 + float(int(_12473));
                                            precise float _12549 = _12545 + float(int(_12488));
                                            precise float _12550 = _12547 * _12547;
                                            precise float _12553 = _12546 + float(int(_12535));
                                            float _12556 = rsqrt(mad(_12553, _12553, mad(_12549, _12549, (_12547 == 0.0f) ? 0.0f : _12550)));
                                            precise float _12557 = _12556 * _12553;
                                            float _12562 = clamp(((_12556 == 0.0f) || (_12553 == 0.0f)) ? 0.0f : _12557, 0.0f, 1.0f);
                                            uint _12563 = asuint(_12562);
                                            float _12564 = asfloat(_12534);
                                            bool _12565 = _12562 > _12564;
                                            _20039 = _12565 ? _12535 : _12531;
                                            _20040 = _12565 ? _12473 : _12532;
                                            _20041 = _12565 ? _12488 : _12533;
                                            _20042 = asuint((((_12563 | _12534) & 2147483647u) == 0u) ? asfloat(_12563 & _12534) : max(_12562, _12564));
                                        }
                                        else
                                        {
                                            _20039 = _12531;
                                            _20040 = _12532;
                                            _20041 = _12533;
                                            _20042 = _12534;
                                        }
                                        _12577 = _20039;
                                        _12578 = _20040;
                                        _12579 = _20041;
                                        _12580 = _20042;
                                    }
                                    uint _12581 = 1u + _12473;
                                    bool _12583 = _12437 <= _12581;
                                    uint _12624;
                                    uint _12625;
                                    uint _12626;
                                    uint _12627;
                                    if (_12489 || (_12490 || _12583))
                                    {
                                        _12624 = _12577;
                                        _12625 = _12578;
                                        _12626 = _12579;
                                        _12627 = _12580;
                                    }
                                    else
                                    {
                                        uint _20035;
                                        uint _20036;
                                        uint _20037;
                                        uint _20038;
                                        if (int(4294967295u) < int((_12461 | _12488) | _12581))
                                        {
                                            precise float _12590 = 0.5f - _12467;
                                            precise float _12592 = 0.5f - _12472;
                                            precise float _12593 = 0.5f - _12458;
                                            precise float _12594 = _12590 + float(int(_12581));
                                            precise float _12596 = _12592 + float(int(_12488));
                                            precise float _12597 = _12594 * _12594;
                                            precise float _12600 = _12593 + float(int(_12461));
                                            float _12603 = rsqrt(mad(_12600, _12600, mad(_12596, _12596, (_12594 == 0.0f) ? 0.0f : _12597)));
                                            precise float _12604 = _12603 * _12600;
                                            float _12609 = clamp(((_12603 == 0.0f) || (_12600 == 0.0f)) ? 0.0f : _12604, 0.0f, 1.0f);
                                            uint _12610 = asuint(_12609);
                                            float _12611 = asfloat(_12580);
                                            bool _12612 = _12609 > _12611;
                                            _20035 = _12612 ? _12461 : _12577;
                                            _20036 = _12612 ? _12581 : _12578;
                                            _20037 = _12612 ? _12488 : _12579;
                                            _20038 = asuint((((_12610 | _12580) & 2147483647u) == 0u) ? asfloat(_12610 & _12580) : max(_12609, _12611));
                                        }
                                        else
                                        {
                                            _20035 = _12577;
                                            _20036 = _12578;
                                            _20037 = _12579;
                                            _20038 = _12580;
                                        }
                                        _12624 = _20035;
                                        _12625 = _20036;
                                        _12626 = _20037;
                                        _12627 = _20038;
                                    }
                                    _12628 = (_12476 + 1u) + 1u;
                                    if (_12490 || (_12536 || _12583))
                                    {
                                        _12479 = _12624;
                                        _12481 = _12625;
                                        _12483 = _12626;
                                        _12485 = _12627;
                                    }
                                    else
                                    {
                                        uint _20031;
                                        uint _20032;
                                        uint _20033;
                                        uint _20034;
                                        if (int(4294967295u) < int((_12535 | _12488) | _12581))
                                        {
                                            precise float _12635 = 0.5f - _12467;
                                            precise float _12637 = 0.5f - _12472;
                                            precise float _12638 = 0.5f - _12458;
                                            precise float _12639 = _12635 + float(int(_12581));
                                            precise float _12641 = _12637 + float(int(_12488));
                                            precise float _12642 = _12639 * _12639;
                                            precise float _12645 = _12638 + float(int(_12535));
                                            float _12648 = rsqrt(mad(_12645, _12645, mad(_12641, _12641, (_12639 == 0.0f) ? 0.0f : _12642)));
                                            precise float _12649 = _12648 * _12645;
                                            float _12654 = clamp(((_12648 == 0.0f) || (_12645 == 0.0f)) ? 0.0f : _12649, 0.0f, 1.0f);
                                            uint _12655 = asuint(_12654);
                                            float _12656 = asfloat(_12627);
                                            bool _12657 = _12654 > _12656;
                                            _20031 = _12657 ? _12535 : _12624;
                                            _20032 = _12657 ? _12581 : _12625;
                                            _20033 = _12657 ? _12488 : _12626;
                                            _20034 = asuint((((_12655 | _12627) & 2147483647u) == 0u) ? asfloat(_12655 & _12627) : max(_12654, _12656));
                                        }
                                        else
                                        {
                                            _20031 = _12624;
                                            _20032 = _12625;
                                            _20033 = _12626;
                                            _20034 = _12627;
                                        }
                                        _12479 = _20031;
                                        _12481 = _20032;
                                        _12483 = _20033;
                                        _12485 = _20034;
                                    }
                                    uint _12477 = (_12628 + 1u) + 1u;
                                    uint _12475 = _12474 + 1u;
                                    if ((_12477 == 8u) || (_12475 >= 4096u))
                                    {
                                        break;
                                    }
                                    else
                                    {
                                        _12474 = _12475;
                                        _12476 = _12477;
                                        _12478 = _12479;
                                        _12480 = _12481;
                                        _12482 = _12483;
                                        _12484 = _12485;
                                        continue;
                                    }
                                }
                                uint _20028;
                                if (4294967295u != _12483)
                                {
                                    uint _12684 = ((_12479 + (((_12437 * uint(float(_12352))) * _12437) * _12447)) + (_12447 * _12481)) + ((_12447 * _12483) * _12437);
                                    heap_RWBuffer_float4(min(asuint(asfloat(table_lists.Load<uint>((_12196 >> 2u) * 4 + 0))), NULL_SLOT))[min(_12684, 134217727u)] = 8.9683101716788292539118693330555e-44f.xxxx;
                                    _20028 = _12684;
                                }
                                else
                                {
                                    _20028 = _12352;
                                }
                                _20029 = _20028;
                            }
                            _20030 = _20029;
                            _20649 = true;
                        }
                        else
                        {
                            _20030 = _591;
                            _20649 = false;
                        }
                        _12762 = _20030;
                        _20619 = _20618;
                        _19717 = _20649;
                    }
                    uint _19868;
                    uint _19874;
                    bool _20628;
                    if (_19717)
                    {
                        bool _12763 = 0u == _12177;
                        bool _12764 = 1023u == _12168;
                        uint _12786;
                        uint _12787;
                        uint _12788;
                        uint _12789;
                        uint _12790;
                        uint _12791;
                        uint _12792;
                        if (_12763 ? false : (!_12764))
                        {
                            _12786 = asuint(_810);
                            _12787 = asuint(_808);
                            _12788 = asuint(_812);
                            _12789 = _519;
                            _12790 = _520;
                            _12791 = _12762;
                            _12792 = _12176;
                        }
                        else
                        {
                            uint _12771 = asuint(asfloat(table_lists.Load<uint>((_574 >> 2u) * 4 + 0)));
                            bool _12773 = (_12771 >> 31u) != 0u;
                            uint _12777 = min((_12773 ? HEAP_VIEW_SLOT : _12771), NULL_SLOT);
                            _12786 = asuint(asfloat(heap_ByteAddressBuffer(_12777).Load<uint>((min(((_12773 ? (_12771 << 4u) : 0u) + 624u), 2147483584u) >> 2u) * 4 + 0)));
                            _12787 = 65535u;
                            _12788 = 0u;
                            _12789 = 3212836864u;
                            _12790 = 3212836864u;
                            _12791 = 0u;
                            _12792 = 3212836864u;
                        }
                        uint _17900;
                        uint _17901;
                        uint _17902;
                        uint _17903;
                        uint _17904;
                        uint _17905;
                        uint _17906;
                        uint _17907;
                        bool _19721;
                        bool _20627;
                        if (_12763 || _12764)
                        {
                            _17900 = _658;
                            _17901 = _12786;
                            _17902 = _12787;
                            _17903 = _12788;
                            _17904 = _12789;
                            _17905 = _12790;
                            _17906 = _12791;
                            _17907 = _12179;
                            _20627 = _20619;
                            _19721 = true;
                        }
                        else
                        {
                            uint _12798 = asuint(asfloat(table_lists.Load<uint>((_574 >> 2u) * 4 + 0)));
                            bool _12800 = (_12798 >> 31u) != 0u;
                            uint _12804 = min((_12800 ? HEAP_VIEW_SLOT : _12798), NULL_SLOT);
                            uint _12812 = asuint(asfloat(heap_ByteAddressBuffer(_12804).Load<uint>((min(((_12800 ? (_12798 << 4u) : 0u) + 384u), 2147483584u) >> 2u) * 4 + 0)));
                            uint _12821 = asuint(asfloat(table_lists.Load<uint>((min((((_169 + 672u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                            bool _12823 = (_12821 >> 31u) != 0u;
                            uint _12826 = _12823 ? (_12821 << 4u) : 0u;
                            uint _12827 = min((_12823 ? HEAP_VIEW_SLOT : _12821), NULL_SLOT);
                            uint _12832 = min((_12826 + 352u), 2147483584u) >> 2u;
                            float4 _12845 = asfloat(uint4(heap_ByteAddressBuffer(_12827).Load<uint>(_12832 * 4 + 0), heap_ByteAddressBuffer(_12827).Load<uint>((_12832 + 1u) * 4 + 0), heap_ByteAddressBuffer(_12827).Load<uint>((_12832 + 2u) * 4 + 0), heap_ByteAddressBuffer(_12827).Load<uint>((_12832 + 3u) * 4 + 0)));
                            uint _12852 = min((_12826 + 368u), 2147483584u) >> 2u;
                            float4 _12865 = asfloat(uint4(heap_ByteAddressBuffer(_12827).Load<uint>(_12852 * 4 + 0), heap_ByteAddressBuffer(_12827).Load<uint>((_12852 + 1u) * 4 + 0), heap_ByteAddressBuffer(_12827).Load<uint>((_12852 + 2u) * 4 + 0), heap_ByteAddressBuffer(_12827).Load<uint>((_12852 + 3u) * 4 + 0)));
                            uint _12872 = min((_12826 + 384u), 2147483584u) >> 2u;
                            float4 _12885 = asfloat(uint4(heap_ByteAddressBuffer(_12827).Load<uint>(_12872 * 4 + 0), heap_ByteAddressBuffer(_12827).Load<uint>((_12872 + 1u) * 4 + 0), heap_ByteAddressBuffer(_12827).Load<uint>((_12872 + 2u) * 4 + 0), heap_ByteAddressBuffer(_12827).Load<uint>((_12872 + 3u) * 4 + 0)));
                            uint _12893 = min((_12826 + 400u), 2147483584u) >> 2u;
                            float4 _12906 = asfloat(uint4(heap_ByteAddressBuffer(_12827).Load<uint>(_12893 * 4 + 0), heap_ByteAddressBuffer(_12827).Load<uint>((_12893 + 1u) * 4 + 0), heap_ByteAddressBuffer(_12827).Load<uint>((_12893 + 2u) * 4 + 0), heap_ByteAddressBuffer(_12827).Load<uint>((_12893 + 3u) * 4 + 0)));
                            float _12911 = asfloat(_12792);
                            precise float _12912 = _830 * _12911;
                            precise float _12913 = _12912 + _848;
                            precise float _12914 = _834 * _12911;
                            precise float _12915 = _12914 + _854;
                            uint _12920 = (12616645u * ((_12790 << 8u) >> 8u)) + 1013904223u;
                            uint _12924 = (12616645u * ((_12789 << 8u) >> 8u)) + 1013904223u;
                            precise float _12925 = _826 * _12911;
                            precise float _12926 = _12925 + _851;
                            precise float _12928 = _12845.w * _12913;
                            precise float _12930 = _12845.x * _12913;
                            precise float _12932 = _12845.y * _12913;
                            uint _12933 = 1013904223u + (((_12812 & 8u) & 16777215u) * 12616645u);
                            precise float _12934 = _12865.w * _12926;
                            precise float _12935 = _12934 + _12928;
                            uint _12937 = (_12924 << 8u) >> 8u;
                            uint _12939 = (_12933 << 8u) >> 8u;
                            uint _12941 = (_12937 * _12939) + _12920;
                            precise float _12942 = _12865.x * _12926;
                            precise float _12943 = _12942 + _12930;
                            precise float _12944 = _12865.y * _12926;
                            precise float _12945 = _12944 + _12932;
                            precise float _12946 = _12845.z * _12913;
                            precise float _12947 = _12885.w * _12915;
                            precise float _12948 = _12947 + _12935;
                            uint _12950 = (_12941 << 8u) >> 8u;
                            uint _12952 = (_12950 * _12939) + _12924;
                            precise float _12954 = _12885.x * _12915;
                            precise float _12955 = _12954 + _12943;
                            precise float _12956 = _12865.z * _12926;
                            precise float _12957 = _12956 + _12946;
                            precise float _12958 = _12885.y * _12915;
                            precise float _12959 = _12958 + _12945;
                            uint _12963 = (_12950 * ((_12952 << 8u) >> 8u)) + _12933;
                            precise float _12966 = _12906.w + _12948;
                            precise float _12968 = _12885.z * _12915;
                            precise float _12969 = _12968 + _12957;
                            precise float _12972 = _12906.y + _12959;
                            precise float _12973 = 0.25f * _830;
                            precise float _12977 = _12906.z + _12969;
                            precise float _12979 = 1.0f / _12966;
                            precise float _12980 = _12906.x + _12955;
                            precise float _12981 = 0.25f * _826;
                            precise float _12991 = _12972 * _12979;
                            precise float _12992 = _12980 * _12979;
                            precise float _12993 = 0.25f * _834;
                            precise float _12997 = _12977 * _12979;
                            precise float _12998 = (-0.0f) - _12991;
                            precise float _12999 = _12998 * 0.5f;
                            precise float _13000 = _12999 + 0.5f;
                            uint _13001 = asuint(_13000);
                            precise float _13002 = _12992 * 0.5f;
                            precise float _13003 = _13002 + 0.5f;
                            uint _13004 = asuint(_13003);
                            precise float _13005 = 5.9604644775390625e-08f * float(16777215u & ((((((_12952 >> 12u) ^ _12952) << 8u) >> 8u) * ((((_12963 >> 12u) ^ _12963) << 8u) >> 8u)) + ((_12941 >> 12u) ^ _12941)));
                            uint _13031;
                            if (_256)
                            {
                                uint _13011 = asuint(asfloat(table_lists.Load<uint>((_574 >> 2u) * 4 + 0)));
                                bool _13013 = (_13011 >> 31u) != 0u;
                                uint _13017 = min((_13013 ? HEAP_VIEW_SLOT : _13011), NULL_SLOT);
                                _13031 = (asfloat(uint4(_591, _591, _591, heap_ByteAddressBuffer(_13017).Load<uint>(((min(((_13013 ? (_13011 << 4u) : 0u) + 752u), 2147483584u) >> 2u) + 3u) * 4 + 0))).w > _13005) ? 4294967295u : 0u;
                            }
                            else
                            {
                                _13031 = 4294967295u;
                            }
                            bool _13032 = 4294967295u == _13031;
                            uint _13052;
                            if (_208.y == 0u)
                            {
                                _13052 = 0u;
                            }
                            else
                            {
                                _13052 = (_13032 && ((0.0f < _12997) && ((clamp(((_13004 & 2147483647u) == 0u) ? _13003 : max(_13003, _13003), 0.0f, 1.0f) == _13003) && (clamp(((_13001 & 2147483647u) == 0u) ? _13000 : max(_13000, _13000), 0.0f, 1.0f) == _13000)))) ? 4294967295u : 0u;
                            }
                            uint _13611;
                            uint _13612;
                            uint _13613;
                            if (4294967295u == _13052)
                            {
                                uint _13071 = asuint(asfloat(table_lists.Load<uint>((_535 >> 2u) * 4 + 0)));
                                uint _13072 = min(_13071, NULL_SLOT);
                                uint _13081 = asuint(asfloat(view_shifts.Load<uint>((min((min(_13071, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                                uint _13082 = 8u + _13081;
                                float _13089 = asfloat(heap_ByteAddressBuffer(_13072).Load<uint>((min(((_13082 < _13081) ? 8u : _13082), 2147483584u) >> 2u) * 4 + 0));
                                uint _13090 = 12u + _13081;
                                float4 _13101 = heap_Texture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((min((((_202 + 3008u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0))), NULL_SLOT)).GatherRed(_69, float2(_13003, _13000));
                                float _13102 = _13101.x;
                                float _13104 = _13101.y;
                                float _13106 = _13101.z;
                                float _13108 = _13101.w;
                                precise float _13110 = asfloat(heap_ByteAddressBuffer(_13072).Load<uint>((min(((_13090 < _13081) ? 12u : _13090), 2147483584u) >> 2u) * 4 + 0)) + 1.0f;
                                uint _13112 = asuint(_13102) | asuint(_13104);
                                float _13116 = ((_13112 & 2147483647u) == 0u) ? asfloat(_13112) : min(_13102, _13104);
                                uint _13119 = asuint(_13116) | asuint(_13106);
                                float _13123 = ((_13119 & 2147483647u) == 0u) ? asfloat(_13119) : min(_13116, _13106);
                                float _13125 = asfloat(_12787);
                                precise float _13126 = _826 * _13125;
                                uint _13128 = asuint(_13123) | asuint(_13108);
                                float _13133 = asfloat(_12786);
                                precise float _13134 = _830 * _13133;
                                precise float _13135 = _13134 + _13126;
                                precise float _13136 = _13110 - (((_13128 & 2147483647u) == 0u) ? asfloat(_13128) : min(_13123, _13108));
                                float _13137 = asfloat(_12788);
                                precise float _13138 = _834 * _13137;
                                precise float _13139 = _13138 + _13135;
                                precise float _13140 = 1.0f / _13136;
                                precise float _13141 = _13089 * _13140;
                                precise float _13142 = (-0.0f) - _13089;
                                precise float _13143 = _13142 * _13140;
                                precise float _13144 = _13143 + _12966;
                                precise float _13145 = 0.100000001490116119384765625f * _13141;
                                precise float _13148 = 0.00999999977648258209228515625f * _13005;
                                precise float _13153 = asfloat(_13032 ? 1065353216u : 0u) * asfloat((abs(_13144) < _13145) ? 1065353216u : 0u);
                                uint _13272;
                                if (_13139 > _13148)
                                {
                                    uint _13160 = asuint(asfloat(table_lists.Load<uint>((_535 >> 2u) * 4 + 0)));
                                    uint _13161 = min(_13160, NULL_SLOT);
                                    uint _13170 = asuint(asfloat(view_shifts.Load<uint>((min((min(_13160, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                                    uint _13171 = 68u + _13170;
                                    uint _13179 = 72u + _13170;
                                    precise float _13201 = asfloat(heap_ByteAddressBuffer(_13161).Load<uint>((min(((_13171 < _13170) ? 68u : _13171), 2147483584u) >> 2u) * 4 + 0)) * _13003;
                                    precise float _13202 = asfloat(heap_ByteAddressBuffer(_13161).Load<uint>((min(((_13179 < _13170) ? 72u : _13179), 2147483584u) >> 2u) * 4 + 0)) * _13000;
                                    float4 _13205 = heap_Texture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((min((((_169 + 288u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0))), NULL_SLOT)).Load(int3(uint2(uint(int(_13201)), uint(int(_13202))), 0u));
                                    precise float _13210 = 255.0f * _13205.x;
                                    precise float _13212 = 255.0f * _13205.y;
                                    precise float _13213 = 255.0f * _13205.z;
                                    uint _13218 = (uint(_13212) << 8u) | uint(_13210);
                                    precise float _13226 = 0.00024420025874860584735870361328125f * float(4095u & _13218);
                                    precise float _13227 = 0.00024420025874860584735870361328125f * float((((uint(_13213) << 16u) | _13218) >> 12u) & 4095u);
                                    precise float _13228 = _13226 * 2.0f;
                                    precise float _13229 = _13228 + (-1.0f);
                                    precise float _13230 = _13227 * 2.0f;
                                    precise float _13231 = _13230 + (-1.0f);
                                    precise float _13233 = 1.0f - abs(_13229);
                                    precise float _13236 = _13233 - abs(_13231);
                                    precise float _13237 = (-0.0f) - _13236;
                                    float _13243 = clamp(((asuint(_13237) & 2147483647u) == 0u) ? _13237 : max(_13237, _13237), 0.0f, 1.0f);
                                    precise float _13244 = (-0.0f) - _13243;
                                    precise float _13247 = _13231 + ((0.0f <= _13231) ? _13244 : _13243);
                                    precise float _13249 = _13229 + ((0.0f <= _13229) ? _13244 : _13243);
                                    precise float _13250 = _13247 * _13247;
                                    precise float _13251 = _13249 * _13249;
                                    precise float _13252 = _13251 + _13250;
                                    precise float _13253 = _13236 * _13236;
                                    precise float _13254 = _13253 + _13252;
                                    float _13255 = rsqrt(_13254);
                                    precise float _13256 = _13247 * _13255;
                                    precise float _13257 = _13249 * _13255;
                                    precise float _13258 = _13236 * _13255;
                                    precise float _13259 = _13256 * _826;
                                    precise float _13260 = (-0.0f) - _830;
                                    precise float _13261 = (-0.0f) - _13259;
                                    precise float _13262 = _13257 * _13260;
                                    precise float _13263 = _13262 + _13261;
                                    precise float _13264 = (-0.0f) - _13258;
                                    precise float _13265 = _834 * _13264;
                                    precise float _13266 = _13265 + _13263;
                                    precise float _13270 = _13153 * asfloat((0.0f < _13266) ? 1065353216u : 0u);
                                    _13272 = asuint(_13270);
                                }
                                else
                                {
                                    _13272 = asuint(_13153);
                                }
                                uint _13276 = 1013904223u + (((_12812 & 7u) & 16777215u) * 12616645u);
                                uint _13278 = (_13276 << 8u) >> 8u;
                                uint _13280 = (_12937 * _13278) + _12920;
                                uint _13282 = (_13280 << 8u) >> 8u;
                                uint _13284 = (_13282 * _13278) + _12924;
                                uint _13289 = (_13282 * ((_13284 << 8u) >> 8u)) + _13276;
                                uint _13301 = asuint(asfloat(table_lists.Load<uint>((_574 >> 2u) * 4 + 0)));
                                bool _13303 = (_13301 >> 31u) != 0u;
                                uint _13307 = min((_13303 ? HEAP_VIEW_SLOT : _13301), NULL_SLOT);
                                precise float _13323 = _13003 * 2.0f;
                                precise float _13324 = _13323 + (-1.0f);
                                precise float _13325 = _13000 * 2.0f;
                                precise float _13326 = _13325 + (-1.0f);
                                uint _13327 = asuint(_13326);
                                float _13329 = abs(_13324);
                                float _13330 = abs(_13326);
                                uint _13332 = asuint(_13329);
                                uint _13333 = asuint(_13330);
                                precise float _13341 = asfloat(heap_ByteAddressBuffer(_13307).Load<uint>((min(((_13303 ? (_13301 << 4u) : 0u) + ((((_189 + 3u) << 4u) | 8u) & 4294967292u)), 2147483584u) >> 2u) * 4 + 0)) * (-2.0f);
                                precise float _13342 = _13341 + 1.0f;
                                precise float _13343 = (-5.9604644775390625e-08f) * float(16777215u & ((((((_13284 >> 12u) ^ _13284) << 8u) >> 8u) * ((((_13289 >> 12u) ^ _13289) << 8u) >> 8u)) + ((_13280 >> 12u) ^ _13280)));
                                precise float _13345 = 0.100000001490116119384765625f * _13343;
                                precise float _13346 = _13345 + _13342;
                                precise float _13351 = asfloat(_13272) * asfloat((((((_13332 | _13333) & 2147483647u) == 0u) ? asfloat(_13332 & _13333) : max(_13329, _13330)) < _13346) ? 1065353216u : 0u);
                                uint _20023;
                                uint _20024;
                                uint _20025;
                                if (0.0f < _13351)
                                {
                                    uint _13585;
                                    uint _13586;
                                    if (_256)
                                    {
                                        uint _13358 = asuint(asfloat(table_lists.Load<uint>((_574 >> 2u) * 4 + 0)));
                                        bool _13360 = (_13358 >> 31u) != 0u;
                                        uint _13364 = min((_13360 ? HEAP_VIEW_SLOT : _13358), NULL_SLOT);
                                        uint _20026;
                                        uint _20027;
                                        if (asuint(asfloat(uint3(_591, _591, heap_ByteAddressBuffer(_13364).Load<uint>(((min(((_13360 ? (_13358 << 4u) : 0u) + 672u), 2147483584u) >> 2u) + 2u) * 4 + 0))).z) != 0u)
                                        {
                                            _20026 = 1u;
                                            _20027 = _13327;
                                        }
                                        else
                                        {
                                            uint _13394 = asuint(asfloat(table_lists.Load<uint>((_535 >> 2u) * 4 + 0)));
                                            uint _13395 = min(_13394, NULL_SLOT);
                                            uint _13404 = asuint(asfloat(view_shifts.Load<uint>((min((min(_13394, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                                            uint _13405 = 76u + _13404;
                                            uint _13413 = 80u + _13404;
                                            float4 _13422 = heap_Texture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((min((((_202 + 2112u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0))), NULL_SLOT)).SampleLevel(_69, float2(_13003, _13000), 0.0f);
                                            precise float _13426 = asfloat(heap_ByteAddressBuffer(_13395).Load<uint>((min(((_13413 < _13404) ? 80u : _13413), 2147483584u) >> 2u) * 4 + 0)) * _13422.y;
                                            precise float _13427 = _13426 + _13000;
                                            precise float _13429 = asfloat(heap_ByteAddressBuffer(_13395).Load<uint>((min(((_13405 < _13404) ? 76u : _13405), 2147483584u) >> 2u) * 4 + 0)) * _13422.x;
                                            precise float _13430 = _13429 + _13003;
                                            float _13436 = clamp(((asuint(_13427) & 2147483647u) == 0u) ? _13427 : max(_13427, _13427), 0.0f, 1.0f);
                                            bool _13443 = _13436 == _13427;
                                            bool _13444 = clamp(((asuint(_13430) & 2147483647u) == 0u) ? _13430 : max(_13430, _13430), 0.0f, 1.0f) == _13430;
                                            uint _13581;
                                            uint _13582;
                                            if (_13443 ? (!_13444) : true)
                                            {
                                                _13581 = 0u;
                                                _13582 = asuint(_13436);
                                            }
                                            else
                                            {
                                                uint _13463 = asuint(asfloat(table_lists.Load<uint>((_574 >> 2u) * 4 + 0)));
                                                bool _13465 = (_13463 >> 31u) != 0u;
                                                uint _13469 = min((_13465 ? HEAP_VIEW_SLOT : _13463), NULL_SLOT);
                                                float2 _13479 = asfloat(uint2(_591, heap_ByteAddressBuffer(_13469).Load<uint>(((min(((_13465 ? (_13463 << 4u) : 0u) + 768u), 2147483584u) >> 2u) + 1u) * 4 + 0)));
                                                float _13480 = _13479.y;
                                                float4 _13483 = heap_Texture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((min((((_169 + 256u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0))), NULL_SLOT)).GatherRed(_69, float2(_13430, _13427));
                                                precise float _13489 = abs(_13483.x) + _13480;
                                                uint _13490 = asuint(_13489);
                                                precise float _13492 = abs(_13483.y) + _13480;
                                                uint _13493 = asuint(_13492);
                                                precise float _13495 = abs(_13483.z) + _13480;
                                                uint _13496 = asuint(_13495);
                                                precise float _13498 = abs(_13483.w) + _13480;
                                                uint _13499 = asuint(_13498);
                                                precise float _13530 = _13489 - _13141;
                                                precise float _13531 = 1.0f / ((((925353388u | _13490) & 2147483647u) == 0u) ? asfloat(925353388u & _13490) : max(9.9999997473787516355514526367188e-06f, _13489));
                                                precise float _13532 = _13492 - _13141;
                                                precise float _13533 = _13495 - _13141;
                                                precise float _13534 = _13498 - _13141;
                                                precise float _13536 = 1.0f / ((((925353388u | _13493) & 2147483647u) == 0u) ? asfloat(925353388u & _13493) : max(9.9999997473787516355514526367188e-06f, _13492));
                                                precise float _13537 = 1.0f / ((((925353388u | _13496) & 2147483647u) == 0u) ? asfloat(925353388u & _13496) : max(9.9999997473787516355514526367188e-06f, _13495));
                                                precise float _13539 = abs(_13530) * _13531;
                                                precise float _13541 = 1.0f / ((((925353388u | _13499) & 2147483647u) == 0u) ? asfloat(925353388u & _13499) : max(9.9999997473787516355514526367188e-06f, _13498));
                                                precise float _13543 = abs(_13532) * _13536;
                                                precise float _13546 = abs(_13533) * _13537;
                                                precise float _13549 = abs(_13534) * _13541;
                                                uint _13552 = asuint(_13539) | asuint(_13543);
                                                float _13556 = ((_13552 & 2147483647u) == 0u) ? asfloat(_13552) : min(_13539, _13543);
                                                uint _13559 = asuint(_13556) | asuint(_13546);
                                                float _13563 = ((_13559 & 2147483647u) == 0u) ? asfloat(_13559) : min(_13556, _13546);
                                                uint _13566 = asuint(_13563) | asuint(_13549);
                                                _13581 = (_13443 && (_13444 && (0.5f > asfloat((_13443 && (_13444 && (0.125f < (((_13566 & 2147483647u) == 0u) ? asfloat(_13566) : min(_13563, _13549))))) ? 1065353216u : 0u)))) ? 4294967295u : 0u;
                                                _13582 = asuint(_13534);
                                            }
                                            _20026 = uint(4294967295u == _13581);
                                            _20027 = _13582;
                                        }
                                        _13585 = _20026;
                                        _13586 = _20027;
                                    }
                                    else
                                    {
                                        _13585 = 1u;
                                        _13586 = _13327;
                                    }
                                    bool _13587 = 0u != _13585;
                                    precise float _13589 = asfloat(_12180) * _13125;
                                    precise float _13594 = asfloat(_12181) * _13133;
                                    precise float _13595 = _13594 + asfloat(_13587 ? asuint(_13589) : _12787);
                                    precise float _13600 = asfloat(_12182) * _13137;
                                    precise float _13601 = _13600 + asfloat(_13587 ? asuint(_13595) : _12787);
                                    rt_count(12u, _13587);
                                    rt_count(13u, _13587 && (0.100000001490116119384765625f <= _13601));
                                    uint _13608 = _13587 ? ((_13587 && (0.100000001490116119384765625f <= asfloat(_13587 ? asuint(_13601) : _12787))) ? 4294967295u : 0u) : 0u;
                                    _20023 = uint(4294967295u == _13608);
                                    _20024 = _13608;
                                    _20025 = _13586;
                                }
                                else
                                {
                                    _20023 = 0u;
                                    _20024 = asuint(_13351);
                                    _20025 = _13327;
                                }
                                _13611 = _20023;
                                _13612 = _20024;
                                _13613 = _20025;
                            }
                            else
                            {
                                _13611 = 0u;
                                _13612 = _12924;
                                _13613 = asuint(_12966);
                            }
                            uint _17148;
                            uint _17149;
                            uint _17150;
                            uint _17151;
                            uint _17152;
                            uint _17153;
                            bool _19723;
                            bool _20626;
                            if (0u == _13611)
                            {
                                uint _13615 = 16383u & _12173;
                                uint _13616 = _13615 * 116u;
                                uint _13621 = asuint(asfloat(table_lists.Load<uint>((_1010 >> 2u) * 4 + 0)));
                                uint _13629 = asuint(asfloat(view_shifts.Load<uint>((min((min(_13621, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                                uint _13630 = _13616 + _13629;
                                uint _13633 = min(_13621, NULL_SLOT);
                                uint _13640 = asuint(asfloat(heap_ByteAddressBuffer(_13633).Load<uint>((min(((_13630 < _13629) ? _13616 : _13630), 2147483584u) >> 2u) * 4 + 0)));
                                uint _13833;
                                uint _13834;
                                if (4290772992u > _13640)
                                {
                                    uint _13643 = _13616 + 4u;
                                    uint _13648 = asuint(asfloat(table_lists.Load<uint>((_1010 >> 2u) * 4 + 0)));
                                    uint _13656 = asuint(asfloat(view_shifts.Load<uint>((min((min(_13648, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                                    uint _13657 = _13643 + _13656;
                                    uint _13660 = min(_13648, NULL_SLOT);
                                    uint _13667 = asuint(asfloat(heap_ByteAddressBuffer(_13660).Load<uint>((min(((_13657 < _13656) ? _13643 : _13657), 2147483584u) >> 2u) * 4 + 0)));
                                    uint _13697;
                                    uint _13698;
                                    if (_208.x == 0u)
                                    {
                                        _13697 = 65535u;
                                        _13698 = _13615;
                                    }
                                    else
                                    {
                                        uint _13693;
                                        uint _13694;
                                        if (_622)
                                        {
                                            uint _13673 = asuint(asfloat(table_lists.Load<uint>((_574 >> 2u) * 4 + 0)));
                                            bool _13675 = (_13673 >> 31u) != 0u;
                                            uint _13679 = min((_13675 ? HEAP_VIEW_SLOT : _13673), NULL_SLOT);
                                            uint _20021;
                                            uint _20022;
                                            if ((asuint(asfloat(heap_ByteAddressBuffer(_13679).Load<uint>((min(((_13675 ? (_13673 << 4u) : 0u) + 704u), 2147483584u) >> 2u) * 4 + 0))) & (1u << ((_189 & 31u) & 31u))) != 0u)
                                            {
                                                _20021 = 65535u;
                                                _20022 = _13615;
                                            }
                                            else
                                            {
                                                _20021 = _13615;
                                                _20022 = 65535u;
                                            }
                                            _13693 = _20021;
                                            _13694 = _20022;
                                        }
                                        else
                                        {
                                            _13693 = _13615;
                                            _13694 = _13612;
                                        }
                                        _13697 = _13693;
                                        _13698 = (!_622) ? 65535u : _13694;
                                    }
                                    if (!((0u != ((_13667 & 512u) | _754)) ? (!(0u == (272u & _13667))) : true))
                                    {
                                        uint _13715 = asuint(asfloat(table_lists.Load<uint>((min((((_169 + 160u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                                        uint _13716 = min(_13715, NULL_SLOT);
                                        uint _13725 = asuint(asfloat(view_shifts.Load<uint>((min((min(_13715, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                                        uint _13730 = ((32767u & _12171) * 64u) + 48u;
                                        uint _13731 = _13730 + _13725;
                                        uint _13739 = asuint(asfloat(heap_ByteAddressBuffer(_13716).Load<uint>((min(((_13731 < _13725) ? _13730 : _13731), 2147483584u) >> 2u) * 4 + 0)));
                                        if (0u != ((_13739 & 1073741824u) | (1u & _13640)))
                                        {
                                            uint _13752 = asuint(asfloat(table_lists.Load<uint>((min((((_202 + 32u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                                            uint _13753 = min(_13752, NULL_SLOT);
                                            uint _13762 = asuint(asfloat(view_shifts.Load<uint>((min((min(_13752, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                                            uint _13765 = (_13739 >> 10u) & 8191u;
                                            uint _13771 = asuint(asfloat(table_lists.Load<uint>((_574 >> 2u) * 4 + 0)));
                                            bool _13773 = (_13771 >> 31u) != 0u;
                                            uint _13777 = min((_13773 ? HEAP_VIEW_SLOT : _13771), NULL_SLOT);
                                            uint _13797 = asuint(asfloat(table_lists.Load<uint>((min((((_169 + 416u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                                            uint _13798 = min(_13797, NULL_SLOT);
                                            uint _13807 = asuint(asfloat(view_shifts.Load<uint>((min((min(_13797, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                                            uint _13809 = (_13765 * 68u) + 24u;
                                            uint _13810 = _13809 + _13762;
                                            uint _13819 = _13765 * 8u;
                                            uint _13820 = _13819 + _13807;
                                            heap_RWByteAddressBuffer(_13798).Store<uint>((min(((_13820 < _13807) ? _13819 : _13820), 2147483584u) >> 2u) * 4 + 0, asuint(asfloat(heap_ByteAddressBuffer(_13753).Load<uint>((min(((_13810 < _13762) ? _13809 : _13810), 2147483584u) >> 2u) * 4 + 0))));
                                            uint _13826 = _13819 + 4u;
                                            uint _13827 = _13826 + _13807;
                                            heap_RWByteAddressBuffer(_13798).Store<uint>((min(((_13827 < _13807) ? _13826 : _13827), 2147483584u) >> 2u) * 4 + 0, asuint(asfloat(uint3(_591, _591, heap_ByteAddressBuffer(_13777).Load<uint>(((min(((_13773 ? (_13771 << 4u) : 0u) + 768u), 2147483584u) >> 2u) + 2u) * 4 + 0))).z));
                                        }
                                    }
                                    _13833 = _13698;
                                    _13834 = _13697;
                                }
                                else
                                {
                                    _13833 = 65535u;
                                    _13834 = 65535u;
                                }
                                uint _13839 = asuint(asfloat(table_lists.Load<uint>((_12191 >> 2u) * 4 + 0)));
                                uint _13840 = min(_13839, NULL_SLOT);
                                uint _13849 = asuint(asfloat(view_shifts.Load<uint>((min((min(_13839, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                                uint _13850 = 1588u + _13849;
                                uint _13858 = 1592u + _13849;
                                uint _13866 = 1596u + _13849;
                                uint _13874 = 1600u + _13849;
                                float _13881 = asfloat(heap_ByteAddressBuffer(_13840).Load<uint>((min(((_13874 < _13849) ? 1600u : _13874), 2147483584u) >> 2u) * 4 + 0));
                                uint _13882 = 1680u + _13849;
                                precise float _13890 = _12913 - ((_830 == 0.0f) ? 0.0f : _12973);
                                precise float _13891 = _12926 - ((_826 == 0.0f) ? 0.0f : _12981);
                                precise float _13892 = _12915 - ((_834 == 0.0f) ? 0.0f : _12993);
                                uint _13894 = asuint(mad(_13881, _13890, asfloat(heap_ByteAddressBuffer(_13840).Load<uint>((min(((_13850 < _13849) ? 1588u : _13850), 2147483584u) >> 2u) * 4 + 0))));
                                uint _13896 = asuint(mad(asfloat(heap_ByteAddressBuffer(_13840).Load<uint>((min(((_13882 < _13849) ? 1680u : _13882), 2147483584u) >> 2u) * 4 + 0)), _13892, asfloat(heap_ByteAddressBuffer(_13840).Load<uint>((min(((_13866 < _13849) ? 1596u : _13866), 2147483584u) >> 2u) * 4 + 0))));
                                uint _13898 = asuint(mad(_13881, _13891, asfloat(heap_ByteAddressBuffer(_13840).Load<uint>((min(((_13858 < _13849) ? 1592u : _13858), 2147483584u) >> 2u) * 4 + 0))));
                                uint _13901;
                                _13901 = 0u;
                                bool _19725;
                                bool _20620;
                                uint _13899 = 0u;
                                uint _13903 = _13896;
                                uint _13905 = _13898;
                                uint _13907 = _13894;
                                float _13909;
                                float _13912;
                                float _13915;
                                uint _13918;
                                uint _13919;
                                uint _13920;
                                bool _13923;
                                for (;;)
                                {
                                    _13909 = asfloat(_13907);
                                    _13912 = asfloat(_13905);
                                    _13915 = asfloat(_13903);
                                    _13918 = 2147483647u & _13907;
                                    _13919 = 2147483647u & _13905;
                                    _13920 = 2147483647u & _13903;
                                    _13923 = (abs(_13909) >= 1.0f) ? false : ((abs(_13912) >= 1.0f) ? false : (!(abs(_13915) >= 1.0f)));
                                    uint _13951;
                                    if (_13923)
                                    {
                                        _13951 = 0u;
                                    }
                                    else
                                    {
                                        uint _13928 = asuint(asfloat(table_lists.Load<uint>((_12191 >> 2u) * 4 + 0)));
                                        uint _13929 = min(_13928, NULL_SLOT);
                                        uint _13938 = asuint(asfloat(view_shifts.Load<uint>((min((min(_13928, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                                        uint _13939 = 1840u + _13938;
                                        _13951 = ((asuint(asfloat(heap_ByteAddressBuffer(_13929).Load<uint>((min(((_13939 < _13938) ? 1840u : _13939), 2147483584u) >> 2u) * 4 + 0))) + 4294967295u) > _13901) ? 4294967295u : 0u;
                                    }
                                    if (4294967295u == _13951)
                                    {
                                        uint _13902 = _13901 + 1u;
                                        uint _17835 = _13902 << 4u;
                                        uint _17836 = _17835 + 1588u;
                                        uint _17837 = _17835 + 1680u;
                                        uint _17842 = asuint(asfloat(table_lists.Load<uint>((_12191 >> 2u) * 4 + 0)));
                                        uint _17843 = min(_17842, NULL_SLOT);
                                        uint _17852 = asuint(asfloat(view_shifts.Load<uint>((min((min(_17842, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                                        uint _17853 = _17836 + _17852;
                                        uint _17861 = _17836 + 4u;
                                        uint _17862 = _17861 + _17852;
                                        uint _17870 = _17836 + 8u;
                                        uint _17871 = _17870 + _17852;
                                        uint _17879 = _17836 + 12u;
                                        uint _17880 = _17879 + _17852;
                                        float _17887 = asfloat(heap_ByteAddressBuffer(_17843).Load<uint>((min(((_17880 < _17852) ? _17879 : _17880), 2147483584u) >> 2u) * 4 + 0));
                                        uint _17888 = _17837 + _17852;
                                        uint _13900 = _13899 + 1u;
                                        if (_13900 < 4096u)
                                        {
                                            _13899 = _13900;
                                            _13901 = _13902;
                                            _13903 = asuint(mad(asfloat(heap_ByteAddressBuffer(_17843).Load<uint>((min(((_17888 < _17852) ? _17837 : _17888), 2147483584u) >> 2u) * 4 + 0)), _13892, asfloat(heap_ByteAddressBuffer(_17843).Load<uint>((min(((_17871 < _17852) ? _17870 : _17871), 2147483584u) >> 2u) * 4 + 0))));
                                            _13905 = asuint(mad(_17887, _13891, asfloat(heap_ByteAddressBuffer(_17843).Load<uint>((min(((_17862 < _17852) ? _17861 : _17862), 2147483584u) >> 2u) * 4 + 0))));
                                            _13907 = asuint(mad(_17887, _13890, asfloat(heap_ByteAddressBuffer(_17843).Load<uint>((min(((_17853 < _17852) ? _17836 : _17853), 2147483584u) >> 2u) * 4 + 0))));
                                            continue;
                                        }
                                        else
                                        {
                                            _20620 = true;
                                            _19725 = false;
                                            break;
                                        }
                                    }
                                    else
                                    {
                                        _20620 = false;
                                        _19725 = true;
                                        break;
                                    }
                                }
                                uint _19907;
                                uint _19910;
                                uint _19913;
                                uint _19916;
                                uint _19919;
                                uint _19922;
                                bool _20625;
                                bool _20654;
                                if (_19725)
                                {
                                    uint _14309;
                                    uint _14310;
                                    if ((1.0f < asfloat(_13918)) || ((1.0f < asfloat(_13919)) || (1.0f < asfloat(_13920))))
                                    {
                                        _14309 = _13920;
                                        _14310 = _13613;
                                    }
                                    else
                                    {
                                        uint _13965 = asuint(asfloat(table_lists.Load<uint>((_12191 >> 2u) * 4 + 0)));
                                        uint _13966 = min(_13965, NULL_SLOT);
                                        uint _13975 = asuint(asfloat(view_shifts.Load<uint>((min((min(_13965, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                                        uint _13976 = 1420u + _13975;
                                        uint _13984 = asuint(asfloat(heap_ByteAddressBuffer(_13966).Load<uint>((min(((_13976 < _13975) ? 1420u : _13976), 2147483584u) >> 2u) * 4 + 0)));
                                        uint _13985 = 1424u + _13975;
                                        uint _13993 = asuint(asfloat(heap_ByteAddressBuffer(_13966).Load<uint>((min(((_13985 < _13975) ? 1424u : _13985), 2147483584u) >> 2u) * 4 + 0)));
                                        float _13994 = mad(_13915, 0.5f, 0.5f);
                                        float _13995 = mad(_13909, 0.5f, 0.5f);
                                        float _13996 = float(_13993);
                                        float _13997 = float(_13984);
                                        precise float _13999 = _13996 * _13994;
                                        float _14003 = ((_13996 == 0.0f) || (_13994 == 0.0f)) ? 0.0f : _13999;
                                        float _14004 = mad(_13912, 0.5f, 0.5f);
                                        uint _14006 = uint(int(mad(_13996, _13994, -0.5f)));
                                        precise float _14008 = _13997 * _14004;
                                        bool _14009 = _13997 == 0.0f;
                                        float _14012 = (_14009 || (_14004 == 0.0f)) ? 0.0f : _14008;
                                        uint _14014 = uint(int(mad(_13997, _13995, -0.5f)));
                                        precise float _14015 = _13997 * _13995;
                                        float _14018 = (_14009 || (_13995 == 0.0f)) ? 0.0f : _14015;
                                        uint _14019 = uint(int(mad(_13997, _14004, -0.5f)));
                                        uint _14098;
                                        uint _14225;
                                        uint _14025;
                                        uint _14027;
                                        uint _14029;
                                        uint _14031;
                                        uint _14020 = 0u;
                                        uint _14022 = 0u;
                                        uint _14024 = 4294967295u;
                                        uint _14026 = 4294967295u;
                                        uint _14028 = 4294967295u;
                                        uint _14030 = 0u;
                                        bool _14033;
                                        uint _14034;
                                        bool _14035;
                                        bool _14036;
                                        bool _14038;
                                        for (;;)
                                        {
                                            _14033 = _13984 <= _14019;
                                            _14034 = (_14022 >> 2u) + _14014;
                                            _14035 = _13993 <= _14006;
                                            _14036 = _13984 <= _14034;
                                            _14038 = _14033 || (_14035 || _14036);
                                            uint _14094;
                                            uint _14095;
                                            uint _14096;
                                            uint _14097;
                                            if (_14038)
                                            {
                                                _14094 = _14024;
                                                _14095 = _14026;
                                                _14096 = _14028;
                                                _14097 = _14030;
                                            }
                                            else
                                            {
                                                uint _20017;
                                                uint _20018;
                                                uint _20019;
                                                uint _20020;
                                                if (int(4294967295u) < int((_14006 | _14034) | _14019))
                                                {
                                                    precise float _14043 = 0.5f - _14012;
                                                    precise float _14045 = 0.5f - _14018;
                                                    precise float _14046 = 0.5f - _14003;
                                                    precise float _14047 = _14043 + float(int(_14019));
                                                    precise float _14049 = _14045 + float(int(_14034));
                                                    precise float _14050 = _14047 * _14047;
                                                    bool _14051 = _14047 == 0.0f;
                                                    precise float _14053 = _14046 + float(int(_14006));
                                                    float _14056 = rsqrt(mad(_14053, _14053, mad(_14049, _14049, _14051 ? 0.0f : _14050)));
                                                    precise float _14057 = _14056 * _14047;
                                                    bool _14058 = _14056 == 0.0f;
                                                    float _14060 = (_14058 || _14051) ? 0.0f : _14057;
                                                    precise float _14061 = _14056 * _14049;
                                                    precise float _14065 = _14056 * _14053;
                                                    precise float _14069 = (-0.0f) - _826;
                                                    precise float _14070 = _14069 * _14060;
                                                    precise float _14075 = (-0.0f) - _830;
                                                    precise float _14077 = (-0.0f) - _834;
                                                    float _14079 = clamp(mad((_14058 || (_14053 == 0.0f)) ? 0.0f : _14065, _14077, mad(_14075, (_14058 || (_14049 == 0.0f)) ? 0.0f : _14061, ((_14069 == 0.0f) || (_14060 == 0.0f)) ? 0.0f : _14070)), 0.0f, 1.0f);
                                                    uint _14080 = asuint(_14079);
                                                    float _14081 = asfloat(_14030);
                                                    bool _14082 = _14079 > _14081;
                                                    _20017 = _14082 ? _14006 : _14024;
                                                    _20018 = _14082 ? _14019 : _14026;
                                                    _20019 = _14082 ? _14034 : _14028;
                                                    _20020 = asuint((((_14080 | _14030) & 2147483647u) == 0u) ? asfloat(_14080 & _14030) : max(_14079, _14081));
                                                }
                                                else
                                                {
                                                    _20017 = _14024;
                                                    _20018 = _14026;
                                                    _20019 = _14028;
                                                    _20020 = _14030;
                                                }
                                                _14094 = _20017;
                                                _14095 = _20018;
                                                _14096 = _20019;
                                                _14097 = _20020;
                                            }
                                            _14098 = 1u + _14006;
                                            bool _14099 = _13993 <= _14098;
                                            uint _14157;
                                            uint _14158;
                                            uint _14159;
                                            uint _14160;
                                            if (_14033 || (_14036 || _14099))
                                            {
                                                _14157 = _14094;
                                                _14158 = _14095;
                                                _14159 = _14096;
                                                _14160 = _14097;
                                            }
                                            else
                                            {
                                                uint _20013;
                                                uint _20014;
                                                uint _20015;
                                                uint _20016;
                                                if (int(4294967295u) < int((_14098 | _14034) | _14019))
                                                {
                                                    precise float _14106 = 0.5f - _14012;
                                                    precise float _14108 = 0.5f - _14018;
                                                    precise float _14109 = 0.5f - _14003;
                                                    precise float _14110 = _14106 + float(int(_14019));
                                                    precise float _14112 = _14108 + float(int(_14034));
                                                    precise float _14113 = _14110 * _14110;
                                                    bool _14114 = _14110 == 0.0f;
                                                    precise float _14116 = _14109 + float(int(_14098));
                                                    float _14119 = rsqrt(mad(_14116, _14116, mad(_14112, _14112, _14114 ? 0.0f : _14113)));
                                                    precise float _14120 = _14119 * _14110;
                                                    bool _14121 = _14119 == 0.0f;
                                                    float _14123 = (_14121 || _14114) ? 0.0f : _14120;
                                                    precise float _14124 = _14119 * _14112;
                                                    precise float _14128 = _14119 * _14116;
                                                    precise float _14132 = (-0.0f) - _826;
                                                    precise float _14133 = _14132 * _14123;
                                                    precise float _14138 = (-0.0f) - _830;
                                                    precise float _14140 = (-0.0f) - _834;
                                                    float _14142 = clamp(mad((_14121 || (_14116 == 0.0f)) ? 0.0f : _14128, _14140, mad(_14138, (_14121 || (_14112 == 0.0f)) ? 0.0f : _14124, ((_14132 == 0.0f) || (_14123 == 0.0f)) ? 0.0f : _14133)), 0.0f, 1.0f);
                                                    uint _14143 = asuint(_14142);
                                                    float _14144 = asfloat(_14097);
                                                    bool _14145 = _14142 > _14144;
                                                    _20013 = _14145 ? _14098 : _14094;
                                                    _20014 = _14145 ? _14019 : _14095;
                                                    _20015 = _14145 ? _14034 : _14096;
                                                    _20016 = asuint((((_14143 | _14097) & 2147483647u) == 0u) ? asfloat(_14143 & _14097) : max(_14142, _14144));
                                                }
                                                else
                                                {
                                                    _20013 = _14094;
                                                    _20014 = _14095;
                                                    _20015 = _14096;
                                                    _20016 = _14097;
                                                }
                                                _14157 = _20013;
                                                _14158 = _20014;
                                                _14159 = _20015;
                                                _14160 = _20016;
                                            }
                                            uint _14161 = 1u + _14019;
                                            bool _14163 = _13984 <= _14161;
                                            uint _14221;
                                            uint _14222;
                                            uint _14223;
                                            uint _14224;
                                            if (_14035 || (_14036 || _14163))
                                            {
                                                _14221 = _14157;
                                                _14222 = _14158;
                                                _14223 = _14159;
                                                _14224 = _14160;
                                            }
                                            else
                                            {
                                                uint _20009;
                                                uint _20010;
                                                uint _20011;
                                                uint _20012;
                                                if (int(4294967295u) < int((_14006 | _14034) | _14161))
                                                {
                                                    precise float _14170 = 0.5f - _14012;
                                                    precise float _14172 = 0.5f - _14018;
                                                    precise float _14173 = 0.5f - _14003;
                                                    precise float _14174 = _14170 + float(int(_14161));
                                                    precise float _14176 = _14172 + float(int(_14034));
                                                    precise float _14177 = _14174 * _14174;
                                                    bool _14178 = _14174 == 0.0f;
                                                    precise float _14180 = _14173 + float(int(_14006));
                                                    float _14183 = rsqrt(mad(_14180, _14180, mad(_14176, _14176, _14178 ? 0.0f : _14177)));
                                                    precise float _14184 = _14183 * _14174;
                                                    bool _14185 = _14183 == 0.0f;
                                                    float _14187 = (_14185 || _14178) ? 0.0f : _14184;
                                                    precise float _14188 = _14183 * _14176;
                                                    precise float _14192 = _14183 * _14180;
                                                    precise float _14196 = (-0.0f) - _826;
                                                    precise float _14197 = _14196 * _14187;
                                                    precise float _14202 = (-0.0f) - _830;
                                                    precise float _14204 = (-0.0f) - _834;
                                                    float _14206 = clamp(mad((_14185 || (_14180 == 0.0f)) ? 0.0f : _14192, _14204, mad(_14202, (_14185 || (_14176 == 0.0f)) ? 0.0f : _14188, ((_14196 == 0.0f) || (_14187 == 0.0f)) ? 0.0f : _14197)), 0.0f, 1.0f);
                                                    uint _14207 = asuint(_14206);
                                                    float _14208 = asfloat(_14160);
                                                    bool _14209 = _14206 > _14208;
                                                    _20009 = _14209 ? _14006 : _14157;
                                                    _20010 = _14209 ? _14161 : _14158;
                                                    _20011 = _14209 ? _14034 : _14159;
                                                    _20012 = asuint((((_14207 | _14160) & 2147483647u) == 0u) ? asfloat(_14207 & _14160) : max(_14206, _14208));
                                                }
                                                else
                                                {
                                                    _20009 = _14157;
                                                    _20010 = _14158;
                                                    _20011 = _14159;
                                                    _20012 = _14160;
                                                }
                                                _14221 = _20009;
                                                _14222 = _20010;
                                                _14223 = _20011;
                                                _14224 = _20012;
                                            }
                                            _14225 = (_14022 + 1u) + 1u;
                                            if (_14036 || (_14099 || _14163))
                                            {
                                                _14025 = _14221;
                                                _14027 = _14222;
                                                _14029 = _14223;
                                                _14031 = _14224;
                                            }
                                            else
                                            {
                                                uint _20005;
                                                uint _20006;
                                                uint _20007;
                                                uint _20008;
                                                if (int(4294967295u) < int((_14098 | _14034) | _14161))
                                                {
                                                    precise float _14232 = 0.5f - _14012;
                                                    precise float _14234 = 0.5f - _14018;
                                                    precise float _14235 = 0.5f - _14003;
                                                    precise float _14236 = _14232 + float(int(_14161));
                                                    precise float _14238 = _14234 + float(int(_14034));
                                                    precise float _14239 = _14236 * _14236;
                                                    bool _14240 = _14236 == 0.0f;
                                                    precise float _14242 = _14235 + float(int(_14098));
                                                    float _14245 = rsqrt(mad(_14242, _14242, mad(_14238, _14238, _14240 ? 0.0f : _14239)));
                                                    precise float _14246 = _14245 * _14236;
                                                    bool _14247 = _14245 == 0.0f;
                                                    float _14249 = (_14247 || _14240) ? 0.0f : _14246;
                                                    precise float _14250 = _14245 * _14238;
                                                    precise float _14254 = _14245 * _14242;
                                                    precise float _14258 = (-0.0f) - _826;
                                                    precise float _14259 = _14258 * _14249;
                                                    precise float _14264 = (-0.0f) - _830;
                                                    precise float _14266 = (-0.0f) - _834;
                                                    float _14268 = clamp(mad((_14247 || (_14242 == 0.0f)) ? 0.0f : _14254, _14266, mad(_14264, (_14247 || (_14238 == 0.0f)) ? 0.0f : _14250, ((_14258 == 0.0f) || (_14249 == 0.0f)) ? 0.0f : _14259)), 0.0f, 1.0f);
                                                    uint _14269 = asuint(_14268);
                                                    float _14270 = asfloat(_14224);
                                                    bool _14271 = _14268 > _14270;
                                                    _20005 = _14271 ? _14098 : _14221;
                                                    _20006 = _14271 ? _14161 : _14222;
                                                    _20007 = _14271 ? _14034 : _14223;
                                                    _20008 = asuint((((_14269 | _14224) & 2147483647u) == 0u) ? asfloat(_14269 & _14224) : max(_14268, _14270));
                                                }
                                                else
                                                {
                                                    _20005 = _14221;
                                                    _20006 = _14222;
                                                    _20007 = _14223;
                                                    _20008 = _14224;
                                                }
                                                _14025 = _20005;
                                                _14027 = _20006;
                                                _14029 = _20007;
                                                _14031 = _20008;
                                            }
                                            uint _14023 = (_14225 + 1u) + 1u;
                                            uint _14021 = _14020 + 1u;
                                            if ((_14023 == 8u) || (_14021 >= 4096u))
                                            {
                                                break;
                                            }
                                            else
                                            {
                                                _14020 = _14021;
                                                _14022 = _14023;
                                                _14024 = _14025;
                                                _14026 = _14027;
                                                _14028 = _14029;
                                                _14030 = _14031;
                                                continue;
                                            }
                                        }
                                        uint _20003;
                                        uint _20004;
                                        if (4294967295u != _14029)
                                        {
                                            uint _14290 = _13993 * _14027;
                                            heap_RWBuffer_float4(min(asuint(asfloat(table_lists.Load<uint>((_12196 >> 2u) * 4 + 0))), NULL_SLOT))[min((((_14025 + (((_13984 * uint(float(_13901))) * _13984) * _13993)) + _14290) + ((_13993 * _14029) * _13984)), 134217727u)] = 8.9683101716788292539118693330555e-44f.xxxx;
                                            _20003 = 64u;
                                            _20004 = _14290;
                                        }
                                        else
                                        {
                                            _20003 = asuint(_14012);
                                            _20004 = _14098;
                                        }
                                        _14309 = _20003;
                                        _14310 = _20004;
                                    }
                                    bool _14311 = 500.0f > _657;
                                    uint _19906;
                                    uint _19909;
                                    uint _19912;
                                    uint _19915;
                                    uint _19918;
                                    uint _19921;
                                    bool _20624;
                                    bool _20653;
                                    if (_794 ? (_12198 ? false : (!_14311)) : true)
                                    {
                                        _19906 = _658;
                                        _19909 = _13833;
                                        _19912 = _13834;
                                        _19915 = 0u;
                                        _19918 = 0u;
                                        _19921 = _14310;
                                        _20624 = _20620;
                                        _20653 = true;
                                    }
                                    else
                                    {
                                        // site 3 (console E 0x56C0, X 0x6290): the walk as a host ray query of structure view 1 (t249).
                                        // The root (header +48) is the constant 1, so the walk's skip of a root <= 0 is not taken. Ray: origin
                                        // (_848, _851, _854), direction (_830, _826, _834), t min 0, t max 10000, mask 0xFF, no culling,
                                        // every triangle non-opaque (state bits 4-5 = 2). Its inline body: a front face (kind 0xFE) is not
                                        // taken and keeps the nearest front t in _14406; a back face commits.
                                        uint _17079;
                                        uint _17080;
                                        uint _17081;
                                        uint _17082;
                                        uint _17083;
                                        bool _19727;
                                        bool _20623;
                                        bool rq3_hit = false;
                                        uint rq3_n = 0u;  // the walk's iteration count (console v31): the candidates the loop ran
                                        float rq3_t = 0.0f;
                                        {
                                            uint _14404 = 1176256512u;
                                            uint _14406 = 1176256512u;
                                            float3 rq_o = float3(_848, _851, _854);
                                            float3 rq_d = float3(_830, _826, _834);
                                            float rq_tmax = asfloat(_14404);
                                            if ((0.0f < rq_tmax) && !any(isnan(rq_o)) && !any(isnan(rq_d)))
                                            {
                                                RayDesc rq_ray = { rq_o, 0.0f, rq_d, rq_tmax };
                                                RayQuery<RAY_FLAG_FORCE_NON_OPAQUE | RAY_FLAG_SKIP_PROCEDURAL_PRIMITIVES> rq;
                                                rq.TraceRayInline(scene1, RAY_FLAG_FORCE_NON_OPAQUE | RAY_FLAG_SKIP_PROCEDURAL_PRIMITIVES, 255u, rq_ray);
                                                while (rq.Proceed())
                                                {
                                                    // The title's stop (console 0x61B4, v_cmp_le_u32 s67, v31; s67 = cb +0x1AC, _1005): a lane whose count has
                                                    // reached the cap leaves the walk with its committed state.
                                                    if (_1005 <= rq3_n)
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
                                                        uint rq_or = _14406 | asuint(rq_ct);
                                                        _14406 = asuint(((rq_or & 2147483647u) == 0u) ? asfloat(rq_or) : min(asfloat(_14406), rq_ct));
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
                                            _17079 = rq3_hit ? asuint(rq3_t) : _14404;
                                            _17080 = _14406;
                                            _17081 = rq3_n;
                                            _17082 = rq3_hit ? 1u : 0u;
                                            _17083 = _14310;  // walk state, not read (dead in the compiled program)
                                            _20623 = _20620;
                                            _19727 = true;
                                        }
                                        uint _19905;
                                        uint _19908;
                                        uint _19911;
                                        uint _19914;
                                        uint _19917;
                                        uint _19920;
                                        bool _20652;
                                        if (_19727)
                                        {
                                            bool _17085 = _1005 <= _17081;
                                            bool _17090 = 0u != ((0u != _17082) ? ((4u > (4u & _17082)) ? 1u : 2u) : 0u);
                                            uint _17142;
                                            if (_17085 ? false : (!_17090))
                                            {
                                                _17142 = 0u;
                                            }
                                            else
                                            {
                                                uint _17097 = asuint(asfloat(table_lists.Load<uint>((_574 >> 2u) * 4 + 0)));
                                                bool _17099 = (_17097 >> 31u) != 0u;
                                                uint _17103 = min((_17099 ? HEAP_VIEW_SLOT : _17097), NULL_SLOT);
                                                uint _17108 = min(((_17099 ? (_17097 << 4u) : 0u) + 720u), 2147483584u) >> 2u;
                                                float2 _17115 = asfloat(uint2(heap_ByteAddressBuffer(_17103).Load<uint>(_17108 * 4 + 0), heap_ByteAddressBuffer(_17103).Load<uint>((_17108 + 1u) * 4 + 0)));
                                                float _17116 = _17115.x;
                                                precise float _17118 = _17116 + _12911;
                                                precise float _17119 = _12911 - _17116;
                                                float _17121 = asfloat(_17080);
                                                bool _17122 = _17118 > _17121;
                                                float _17123 = asfloat(_17079);
                                                bool _17124 = _17119 < _17123;
                                                bool _17126 = _17122 ? (!_17124) : true;
                                                bool _17128 = _17085 ? _17126 : (_17090 && _17126);
                                                precise float _17129 = _12911 - _17115.y;
                                                bool _17135 = (_17123 < _17121) && (_17123 >= asfloat(_17128 ? asuint(_17129) : asuint(_17119)));
                                                bool _17137 = _17122 ? (_17124 ? false : _17135) : _17135;
                                                _17142 = _17128 ? ((_17085 ? _17137 : (_17090 && _17137)) ? 4294967295u : 0u) : 4294967295u;
                                            }
                                            _19905 = _17079;
                                            _19908 = _13833;
                                            _19911 = _13834;
                                            _19914 = uint(4294967295u == _17142);
                                            _19917 = 0u;
                                            _19920 = _17083;
                                            _20652 = true;
                                        }
                                        else
                                        {
                                            _19905 = _591;
                                            _19908 = _591;
                                            _19911 = _591;
                                            _19914 = _591;
                                            _19917 = _591;
                                            _19920 = _591;
                                            _20652 = false;
                                        }
                                        _19906 = _19905;
                                        _19909 = _19908;
                                        _19912 = _19911;
                                        _19915 = _19914;
                                        _19918 = _19917;
                                        _19921 = _19920;
                                        _20624 = _20623;
                                        _20653 = _20652;
                                    }
                                    _19907 = _19906;
                                    _19910 = _19909;
                                    _19913 = _19912;
                                    _19916 = _19915;
                                    _19919 = _19918;
                                    _19922 = _19921;
                                    _20625 = _20624;
                                    _20654 = _20653;
                                }
                                else
                                {
                                    _19907 = _591;
                                    _19910 = _591;
                                    _19913 = _591;
                                    _19916 = _591;
                                    _19919 = _591;
                                    _19922 = _591;
                                    _20625 = _20620;
                                    _20654 = false;
                                }
                                _17148 = _19907;
                                _17149 = _19910;
                                _17150 = _19913;
                                _17151 = _19916;
                                _17152 = _19919;
                                _17153 = _19922;
                                _20626 = _20625;
                                _19723 = _20654;
                            }
                            else
                            {
                                _17148 = _658;
                                _17149 = 65535u;
                                _17150 = 65535u;
                                _17151 = 0u;
                                _17152 = _12179;
                                _17153 = _13613;
                                _20626 = _20619;
                                _19723 = true;
                            }
                            uint _19887;
                            uint _19889;
                            uint _19891;
                            uint _19893;
                            uint _19895;
                            uint _19897;
                            uint _19899;
                            uint _19901;
                            bool _20651;
                            if (_19723)
                            {
                                uint _19886;
                                uint _19888;
                                uint _19890;
                                uint _19892;
                                uint _19894;
                                uint _19896;
                                uint _19898;
                                uint _19900;
                                if (_256)
                                {
                                    uint _17155 = (16383u & _12173) * 116u;
                                    uint _17156 = _17155 + 4u;
                                    uint _17161 = asuint(asfloat(table_lists.Load<uint>((_1010 >> 2u) * 4 + 0)));
                                    uint _17169 = asuint(asfloat(view_shifts.Load<uint>((min((min(_17161, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                                    uint _17170 = _17156 + _17169;
                                    uint _17173 = min(_17161, NULL_SLOT);
                                    uint _17180 = asuint(asfloat(heap_ByteAddressBuffer(_17173).Load<uint>((min(((_17170 < _17169) ? _17156 : _17170), 2147483584u) >> 2u) * 4 + 0)));
                                    uint _17722;
                                    uint _17723;
                                    uint _17724;
                                    if (0u == (304u & _17180))
                                    {
                                        uint _17184 = _17155 + 20u;
                                        uint _17189 = asuint(asfloat(table_lists.Load<uint>((_1010 >> 2u) * 4 + 0)));
                                        uint _17197 = asuint(asfloat(view_shifts.Load<uint>((min((min(_17189, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                                        uint _17198 = _17184 + _17197;
                                        uint _17201 = min(_17189, NULL_SLOT);
                                        uint _17208 = asuint(asfloat(heap_ByteAddressBuffer(_17201).Load<uint>((min(((_17198 < _17197) ? _17184 : _17198), 2147483584u) >> 2u) * 4 + 0)));
                                        uint _17209 = _17155 + 88u;
                                        uint _17211 = _17209 + _17197;
                                        uint _17219 = asuint(asfloat(heap_ByteAddressBuffer(_17201).Load<uint>((min(((_17211 < _17197) ? _17209 : _17211), 2147483584u) >> 2u) * 4 + 0)));
                                        bool _17221 = 0u != _17208;
                                        uint _17225 = _17219 >> 9u;
                                        uint _17226 = _17219 >> 18u;
                                        float _17229 = float(510u & _17219);
                                        float _17237 = float(510u & _17225);
                                        float _17240 = float(510u & _17226);
                                        float _17241 = exp2(float(int((_17219 >> 27u) - 24u)));
                                        float _17243 = asfloat((1u == (1u & _17219)) ? 3212836864u : 1065353216u);
                                        precise float _17244 = _17243 * _17229;
                                        float _17248 = ((_17243 == 0.0f) || (_17229 == 0.0f)) ? 0.0f : _17244;
                                        float _17251 = asfloat((1u == (1u & _17225)) ? 3212836864u : 1065353216u);
                                        precise float _17252 = _17251 * _17237;
                                        float _17256 = ((_17251 == 0.0f) || (_17237 == 0.0f)) ? 0.0f : _17252;
                                        bool _17258 = 0u == (8u & _17180);
                                        precise float _17259 = _17248 * _17241;
                                        bool _17261 = _17241 == 0.0f;
                                        precise float _17265 = _17256 * _17241;
                                        float _17270 = asfloat((1u == (1u & _17226)) ? 3212836864u : 1065353216u);
                                        precise float _17271 = _17270 * _17240;
                                        float _17275 = ((_17270 == 0.0f) || (_17240 == 0.0f)) ? 0.0f : _17271;
                                        precise float _17277 = _17275 * _17241;
                                        uint _19902;
                                        uint _19903;
                                        uint _19904;
                                        if (_17221 ? (!_17258) : true)
                                        {
                                            _19902 = asuint(((_17275 == 0.0f) || _17261) ? 0.0f : _17277);
                                            _19903 = asuint(((_17256 == 0.0f) || _17261) ? 0.0f : _17265);
                                            _19904 = asuint(((_17248 == 0.0f) || _17261) ? 0.0f : _17259);
                                        }
                                        else
                                        {
                                            uint _17284 = _17155 + 12u;
                                            uint _17289 = asuint(asfloat(table_lists.Load<uint>((_1010 >> 2u) * 4 + 0)));
                                            uint _17297 = asuint(asfloat(view_shifts.Load<uint>((min((min(_17289, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                                            uint _17298 = _17284 + _17297;
                                            uint _17301 = min(_17289, NULL_SLOT);
                                            uint _17309 = _17155 + 24u;
                                            uint _17310 = _17309 + _17297;
                                            uint _17318 = asuint(asfloat(heap_ByteAddressBuffer(_17301).Load<uint>((min(((_17310 < _17297) ? _17309 : _17310), 2147483584u) >> 2u) * 4 + 0)));
                                            uint _17319 = _17155 + 28u;
                                            uint _17320 = _17319 + _17297;
                                            uint _17324 = min(((_17320 < _17297) ? _17319 : _17320), 2147483584u) >> 2u;
                                            float2 _17331 = asfloat(uint2(heap_ByteAddressBuffer(_17301).Load<uint>(_17324 * 4 + 0), heap_ByteAddressBuffer(_17301).Load<uint>((_17324 + 1u) * 4 + 0)));
                                            uint _17333 = asuint(_17331.x);
                                            uint _17335 = asuint(_17331.y);
                                            float _17336 = asfloat(_12178);
                                            precise float _17337 = 1.0f - _17336;
                                            float _17338 = asfloat(_12172);
                                            precise float _17339 = _17337 - _17338;
                                            uint _17340 = asuint(asfloat(heap_ByteAddressBuffer(_17301).Load<uint>((min(((_17298 < _17297) ? _17284 : _17298), 2147483584u) >> 2u) * 4 + 0))) << 5u;
                                            bool _17341 = int(0u) > int(_17318);
                                            uint _17496;
                                            uint _17497;
                                            uint _17498;
                                            uint _17499;
                                            uint _17500;
                                            if (_17341)
                                            {
                                                uint _17343 = min((_17340 >> 5u), TITLE_LIMIT);
                                                uint _17344 = min(_17343, NULL_SLOT);
                                                uint _17348 = min((min(_17343, 2097151u) << 2u), 2147483584u);
                                                uint _17355 = min(asuint(asfloat(view_shifts.Load<uint>((_17348 >> 2u) * 4 + 0))), 2147483584u) >> 2u;
                                                float2 _17362 = asfloat(uint2(heap_ByteAddressBuffer(NonUniformResourceIndex(_17344)).Load<uint>(_17355 * 4 + 0), heap_ByteAddressBuffer(NonUniformResourceIndex(_17344)).Load<uint>((_17355 + 1u) * 4 + 0)));
                                                uint _17369 = ((asuint(_17362.x) << 4u) & 2097136u) | 12u;
                                                uint _17371 = (_12175 << 2u) + _17369;
                                                uint _17376 = asuint(asfloat(view_shifts.Load<uint>((_17348 >> 2u) * 4 + 0)));
                                                uint _17377 = _17371 + _17376;
                                                uint _17385 = asuint(asfloat(heap_ByteAddressBuffer(NonUniformResourceIndex(_17344)).Load<uint>((min(((_17377 < _17376) ? _17371 : _17377), 2147483584u) >> 2u) * 4 + 0)));
                                                uint _17392 = asuint(asfloat(view_shifts.Load<uint>((_17348 >> 2u) * 4 + 0)));
                                                uint _17393 = 12u + (32752u & (_17385 >> 17u));
                                                uint _17394 = _17393 + _17392;
                                                uint _17398 = min(((_17394 < _17392) ? _17393 : _17394), 2147483584u) >> 2u;
                                                float2 _17405 = asfloat(uint2(heap_ByteAddressBuffer(NonUniformResourceIndex(_17344)).Load<uint>(_17398 * 4 + 0), heap_ByteAddressBuffer(NonUniformResourceIndex(_17344)).Load<uint>((_17398 + 1u) * 4 + 0)));
                                                uint _17419 = (_17369 + (asuint(_17362.y) << 2u)) + ((((asuint(_17405.x) << 2u) & 65536u) | (65535u & asuint(_17405.y))) << 1u);
                                                uint _17420 = _17419 + (254u & (_17385 << 1u));
                                                uint _17421 = 2147483644u & _17420;
                                                uint _17426 = asuint(asfloat(view_shifts.Load<uint>((_17348 >> 2u) * 4 + 0)));
                                                uint _17427 = _17421 + _17426;
                                                uint _17435 = asuint(asfloat(heap_ByteAddressBuffer(NonUniformResourceIndex(_17344)).Load<uint>((min(((_17427 < _17426) ? _17421 : _17427), 2147483584u) >> 2u) * 4 + 0)));
                                                uint _17441 = 1u & (_17420 >> 1u);
                                                uint _17442 = _17419 + (254u & (_17385 >> 6u));
                                                uint _17444 = 2147483644u & _17442;
                                                uint _17452 = asuint(asfloat(view_shifts.Load<uint>((_17348 >> 2u) * 4 + 0)));
                                                uint _17453 = _17444 + _17452;
                                                uint _17461 = asuint(asfloat(heap_ByteAddressBuffer(NonUniformResourceIndex(_17344)).Load<uint>((min(((_17453 < _17452) ? _17444 : _17453), 2147483584u) >> 2u) * 4 + 0)));
                                                uint _17468 = _17419 + (254u & (_17385 >> 13u));
                                                uint _17470 = 2147483644u & _17468;
                                                uint _17478 = asuint(asfloat(view_shifts.Load<uint>((_17348 >> 2u) * 4 + 0)));
                                                uint _17479 = _17470 + _17478;
                                                uint _17487 = asuint(asfloat(heap_ByteAddressBuffer(NonUniformResourceIndex(_17344)).Load<uint>((min(((_17479 < _17478) ? _17470 : _17479), 2147483584u) >> 2u) * 4 + 0)));
                                                uint _17491 = 1u & (_17468 >> 1u);
                                                _17496 = _17491;
                                                _17497 = _17441;
                                                _17498 = (_17221 && (_17258 && (1u == _17491))) ? (_17487 >> 16u) : (65535u & _17487);
                                                _17499 = (_17221 && (_17258 && (1u == (1u & (_17442 >> 1u))))) ? (_17461 >> 16u) : (65535u & _17461);
                                                _17500 = (_17221 && (_17258 && (1u == _17441))) ? (_17435 >> 16u) : (65535u & _17435);
                                            }
                                            else
                                            {
                                                _17496 = _17340;
                                                _17497 = _17318;
                                                _17498 = asuint(_17275);
                                                _17499 = asuint(_17241);
                                                _17500 = _17153;
                                            }
                                            uint _17524;
                                            uint _17525;
                                            uint _17526;
                                            if (_17341)
                                            {
                                                _17524 = _17498;
                                                _17525 = _17499;
                                                _17526 = _17500;
                                            }
                                            else
                                            {
                                                uint _17504 = (2147483647u & _17497) + ((_12175 << 1u) + _12175);
                                                uint _17507 = min(min((_17496 >> 5u), TITLE_LIMIT), NULL_SLOT);
                                                _17524 = asuint(heap_Buffer_float4(NonUniformResourceIndex(_17507)).Load(min((2u + _17504), 134217727u)).x);
                                                _17525 = asuint(heap_Buffer_float4(NonUniformResourceIndex(_17507)).Load(min((1u + _17504), 134217727u)).x);
                                                _17526 = asuint(heap_Buffer_float4(NonUniformResourceIndex(_17507)).Load(min(_17504, 134217727u)).x);
                                            }
                                            uint _17533 = min(min(((_17208 << 5u) >> 5u), TITLE_LIMIT), NULL_SLOT);
                                            uint _17539 = asuint(heap_Buffer_float4(NonUniformResourceIndex(_17533)).Load(min((1u + ((_17526 + _17333) * _17335)), 134217727u)).x);
                                            uint _17542 = _17539 >> 9u;
                                            uint _17543 = _17539 >> 18u;
                                            float _17553 = float(510u & _17539);
                                            float _17557 = exp2(float(int((_17539 >> 27u) - 24u)));
                                            float _17559 = float(510u & _17542);
                                            float _17560 = float(510u & _17543);
                                            precise float _17562 = _17557 * _17339;
                                            float _17566 = ((_17557 == 0.0f) || (_17339 == 0.0f)) ? 0.0f : _17562;
                                            precise float _17572 = _17566 * _17553;
                                            bool _17573 = _17566 == 0.0f;
                                            float _17576 = (_17573 || (_17553 == 0.0f)) ? 0.0f : _17572;
                                            precise float _17577 = _17566 * _17559;
                                            float _17580 = (_17573 || (_17559 == 0.0f)) ? 0.0f : _17577;
                                            precise float _17584 = _17566 * _17560;
                                            float _17587 = (_17573 || (_17560 == 0.0f)) ? 0.0f : _17584;
                                            float _17588 = asfloat((_17221 && (_17258 && (1u == (1u & _17539)))) ? 3212836864u : 1065353216u);
                                            precise float _17589 = _17576 * _17588;
                                            float _17594 = asfloat((_17221 && (_17258 && (1u == (1u & _17542)))) ? 3212836864u : 1065353216u);
                                            precise float _17595 = _17580 * _17594;
                                            float _17600 = asfloat((_17221 && (_17258 && (1u == (1u & _17543)))) ? 3212836864u : 1065353216u);
                                            precise float _17601 = _17587 * _17600;
                                            uint _17609 = asuint(heap_Buffer_float4(NonUniformResourceIndex(_17533)).Load(min((1u + ((_17525 + _17333) * _17335)), 134217727u)).x);
                                            uint _17612 = _17609 >> 18u;
                                            uint _17613 = _17609 >> 9u;
                                            float _17627 = exp2(float(int((_17609 >> 27u) - 24u)));
                                            float _17629 = float(510u & _17613);
                                            float _17630 = float(510u & _17609);
                                            float _17631 = float(510u & _17612);
                                            precise float _17637 = _17627 * _17336;
                                            float _17641 = ((_17627 == 0.0f) || (_17336 == 0.0f)) ? 0.0f : _17637;
                                            precise float _17645 = _17641 * _17630;
                                            bool _17646 = _17641 == 0.0f;
                                            precise float _17650 = _17641 * _17629;
                                            precise float _17654 = _17641 * _17631;
                                            uint _17667 = asuint(heap_Buffer_float4(NonUniformResourceIndex(_17533)).Load(min((1u + ((_17524 + _17333) * _17335)), 134217727u)).x);
                                            uint _17670 = _17667 >> 9u;
                                            uint _17671 = _17667 >> 18u;
                                            float _17674 = float(510u & _17667);
                                            float _17681 = float(510u & _17670);
                                            float _17685 = exp2(float(int((_17667 >> 27u) - 24u)));
                                            float _17687 = float(510u & _17671);
                                            precise float _17692 = _17685 * _17338;
                                            float _17696 = ((_17685 == 0.0f) || (_17338 == 0.0f)) ? 0.0f : _17692;
                                            precise float _17700 = _17696 * _17674;
                                            bool _17701 = _17696 == 0.0f;
                                            precise float _17705 = _17696 * _17681;
                                            precise float _17709 = _17696 * _17687;
                                            _19902 = asuint(mad((_17701 || (_17687 == 0.0f)) ? 0.0f : _17709, asfloat((_17221 && (_17258 && (1u == (1u & _17671)))) ? 3212836864u : 1065353216u), mad((_17646 || (_17631 == 0.0f)) ? 0.0f : _17654, asfloat((_17221 && (_17258 && (1u == (1u & _17612)))) ? 3212836864u : 1065353216u), ((_17587 == 0.0f) || (_17600 == 0.0f)) ? 0.0f : _17601)));
                                            _19903 = asuint(mad((_17701 || (_17681 == 0.0f)) ? 0.0f : _17705, asfloat((_17221 && (_17258 && (1u == (1u & _17670)))) ? 3212836864u : 1065353216u), mad((_17646 || (_17629 == 0.0f)) ? 0.0f : _17650, asfloat((_17221 && (_17258 && (1u == (1u & _17613)))) ? 3212836864u : 1065353216u), ((_17580 == 0.0f) || (_17594 == 0.0f)) ? 0.0f : _17595)));
                                            _19904 = asuint(mad((_17701 || (_17674 == 0.0f)) ? 0.0f : _17700, asfloat((_17221 && (_17258 && (1u == (1u & _17667)))) ? 3212836864u : 1065353216u), mad((_17646 || (_17630 == 0.0f)) ? 0.0f : _17645, asfloat((_17221 && (_17258 && (1u == (1u & _17609)))) ? 3212836864u : 1065353216u), ((_17576 == 0.0f) || (_17588 == 0.0f)) ? 0.0f : _17589)));
                                        }
                                        _17722 = _19902;
                                        _17723 = _19903;
                                        _17724 = _19904;
                                    }
                                    else
                                    {
                                        _17722 = 0u;
                                        _17723 = 0u;
                                        _17724 = 0u;
                                    }
                                    uint _17725 = 2147483647u & _17724;
                                    uint _17726 = 2147483647u & _17723;
                                    uint _17727 = 2147483647u & _17722;
                                    float _17744 = asfloat(_17725);
                                    float _17745 = min(_17744, 0.0f);
                                    float _17753 = ((_17725 & 2147483647u) > 2139095040u) ? min(_17745, 65408.0f) : max(_17745, min(max(_17744, 0.0f), 65408.0f));
                                    uint _17754 = asuint(_17753);
                                    float _17755 = asfloat(_17726);
                                    float _17756 = min(_17755, 0.0f);
                                    float _17763 = ((_17726 & 2147483647u) > 2139095040u) ? min(_17756, 65408.0f) : max(_17756, min(max(_17755, 0.0f), 65408.0f));
                                    uint _17764 = asuint(_17763);
                                    float _17765 = asfloat(_17727);
                                    float _17766 = min(_17765, 0.0f);
                                    float _17773 = ((_17727 & 2147483647u) > 2139095040u) ? min(_17766, 65408.0f) : max(_17766, min(max(_17765, 0.0f), 65408.0f));
                                    uint _17774 = asuint(_17773);
                                    float _17786 = (((931135488u | _17754) & 2147483647u) == 0u) ? asfloat(931135488u & _17754) : max(1.52587890625e-05f, _17753);
                                    uint _17788 = asuint(_17786);
                                    float _17794 = (((_17788 | _17764) & 2147483647u) == 0u) ? asfloat(_17788 & _17764) : max(_17786, _17763);
                                    uint _17795 = asuint(_17794);
                                    uint _17809 = 125845504u + asuint((((_17795 | _17774) & 2147483647u) == 0u) ? asfloat(_17795 & _17774) : max(_17794, _17773));
                                    uint _17813 = 2139095040u & _17809;
                                    float _17814 = asfloat(_17813);
                                    precise float _17815 = _17814 + _17763;
                                    precise float _17817 = _17814 + _17773;
                                    precise float _17821 = _17814 + _17753;
                                    heap_RWTexture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((min((((_169 + 544u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0))), NULL_SLOT))[uint2(_240, _241)] = asfloat((((((0.0f <= asfloat(_17723)) ? 0u : 512u) | uint(!(0.0f <= asfloat(_17724)))) | ((0.0f <= asfloat(_17722)) ? 0u : 262144u)) | (510u & asuint(_17821))) | (4294704128u & (((asuint(_17817) << 18u) | ((_17813 << 4u) + 268435456u)) | (asuint(_17815) << 9u)))).xxxx;
                                    _19886 = _17809;
                                    _19888 = _17149;
                                    _19890 = _17150;
                                    _19892 = _17151;
                                    _19894 = _13004;
                                    _19896 = _13001;
                                    _19898 = _13611;
                                    _19900 = _17152;
                                }
                                else
                                {
                                    _19886 = _17148;
                                    _19888 = _17149;
                                    _19890 = _17150;
                                    _19892 = _17151;
                                    _19894 = _13004;
                                    _19896 = _13001;
                                    _19898 = _13611;
                                    _19900 = _17152;
                                }
                                _19887 = _19886;
                                _19889 = _19888;
                                _19891 = _19890;
                                _19893 = _19892;
                                _19895 = _19894;
                                _19897 = _19896;
                                _19899 = _19898;
                                _19901 = _19900;
                                _20651 = true;
                            }
                            else
                            {
                                _19887 = _591;
                                _19889 = _591;
                                _19891 = _591;
                                _19893 = _591;
                                _19895 = _591;
                                _19897 = _591;
                                _19899 = _591;
                                _19901 = _591;
                                _20651 = false;
                            }
                            _17900 = _19887;
                            _17901 = _19889;
                            _17902 = _19891;
                            _17903 = _19893;
                            _17904 = _19895;
                            _17905 = _19897;
                            _17906 = _19899;
                            _17907 = _19901;
                            _20627 = _20626;
                            _19721 = _20651;
                        }
                        uint _19867;
                        uint _19873;
                        if (_19721)
                        {
                            uint _17917 = min(asuint(asfloat(table_lists.Load<uint>((min((((_169 + 576u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0))), NULL_SLOT);
                            heap_RWTexture2D_float4(_17917)[uint2(_240, _241)] = float4(asfloat(_12792), heap_RWTexture2D_float4(_17917)[uint2(_240, _241)].xxxx.yzw).x;
                            uint _17984;
                            if (_256)
                            {
                                uint _17970 = asuint(asfloat(table_lists.Load<uint>((_574 >> 2u) * 4 + 0)));
                                bool _17972 = (_17970 >> 31u) != 0u;
                                uint _17976 = min((_17972 ? HEAP_VIEW_SLOT : _17970), NULL_SLOT);
                                _17984 = asuint(asfloat(heap_ByteAddressBuffer(_17976).Load<uint>((min((_17972 ? (_17970 << 4u) : 0u), 2147483584u) >> 2u) * 4 + 0)));
                            }
                            else
                            {
                                uint _19885;
                                if (_621)
                                {
                                    uint _17951 = asuint(asfloat(table_lists.Load<uint>((_574 >> 2u) * 4 + 0)));
                                    bool _17953 = (_17951 >> 31u) != 0u;
                                    uint _17957 = min((_17953 ? HEAP_VIEW_SLOT : _17951), NULL_SLOT);
                                    _19885 = asuint(asfloat(heap_ByteAddressBuffer(_17957).Load<uint>((min(((_17953 ? (_17951 << 4u) : 0u) + 16u), 2147483584u) >> 2u) * 4 + 0)));
                                }
                                else
                                {
                                    uint _17932 = asuint(asfloat(table_lists.Load<uint>((_574 >> 2u) * 4 + 0)));
                                    bool _17934 = (_17932 >> 31u) != 0u;
                                    uint _17938 = min((_17934 ? HEAP_VIEW_SLOT : _17932), NULL_SLOT);
                                    _19885 = asuint(asfloat(heap_ByteAddressBuffer(_17938).Load<uint>((min(((_17934 ? (_17932 << 4u) : 0u) + 32u), 2147483584u) >> 2u) * 4 + 0)));
                                }
                                _17984 = _19885;
                            }
                            uint _17988 = min((((_169 + 512u) >> 5u) << 2u), 2147483584u);
                            float _17992 = mad(asfloat(_17984), float(_241), float(_240));
                            precise float _17993 = 3.0f * _17992;
                            uint _17997 = uint((_17992 == 0.0f) ? 0.0f : _17993);
                            bool _17998 = 0u == _17906;
                            uint _18126;
                            uint _18127;
                            uint _18128;
                            if (_17998)
                            {
                                float _17999 = asfloat(_12178);
                                precise float _18000 = 2047.0f * _17999;
                                float _18004 = asfloat(_12172);
                                precise float _18005 = 2047.0f * _18004;
                                uint _18011 = _12170 << 10u;
                                uint _18090 = 268433408u & (_12175 << 11u);
                                uint _18111 = min(asuint(asfloat(table_lists.Load<uint>((_17988 >> 2u) * 4 + 0))), NULL_SLOT);
                                heap_RWBuffer_float4(_18111)[min(_17997, 134217727u)] = asfloat((((uint((_18004 == 0.0f) ? 0.0f : _18005) << 16u) | (_12167 << 27u)) | ((0u != _17907) ? 32768u : 0u)) | (32767u & ((_17900 & 4294901760u) | (uint(asuint16(float16_t(asfloat(_12792)))) & 65535u)))).xxxx;
                                heap_RWBuffer_float4(_18111)[min((1u + _17997), 134217727u)] = asfloat(((130048u & _18011) | (_12171 << 17u)) | (1023u & _12168)).xxxx;
                                heap_RWBuffer_float4(_18111)[min((2u + _17997), 134217727u)] = asfloat((((((0u != _12177) ? 2147483648u : 0u) | ((0u != _12174) ? 1073741824u : 0u)) | uint((_17999 == 0.0f) ? 0.0f : _18000)) | _18090) | ((0u != _17903) ? 268435456u : 0u)).xxxx;
                                heap_RWBuffer_float4(min(asuint(asfloat(table_lists.Load<uint>((min((((_169 + 448u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0))), NULL_SLOT))[min(uint(_17992), 134217727u)] = asfloat(_12166).xxxx;
                                _18126 = _18011;
                                _18127 = _18090;
                                _18128 = _12166;
                            }
                            else
                            {
                                _18126 = _17904;
                                _18127 = _17905;
                                _18128 = _12167;
                            }
                            uint _18455;
                            uint _18456;
                            if (_17998)
                            {
                                _18455 = _17901;
                                _18456 = _17902;
                            }
                            else
                            {
                                uint _18421;
                                if (int(4294967295u) < int(_12166))
                                {
                                    bool _18130 = 31u == _18128;
                                    uint _18391;
                                    if (_18130)
                                    {
                                        uint _19884;
                                        if (1u == (1u & (_262 >> 26u)))
                                        {
                                            float _18131 = asfloat(_18126);
                                            float _18133 = asfloat(_18127);
                                            uint _19883;
                                            if (((-1.0f) != _18131) ? (!((-1.0f) != _18133)) : true)
                                            {
                                                _19883 = 3296329728u;
                                            }
                                            else
                                            {
                                                uint _18141 = asuint(asfloat(table_lists.Load<uint>((_535 >> 2u) * 4 + 0)));
                                                uint _18142 = min(_18141, NULL_SLOT);
                                                uint _18151 = asuint(asfloat(view_shifts.Load<uint>((min((min(_18141, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                                                uint _18152 = 68u + _18151;
                                                uint _18160 = 72u + _18151;
                                                uint _18172 = min((((_202 + 4224u) >> 5u) << 2u), 2147483584u);
                                                uint _18177 = asuint(asfloat(table_lists.Load<uint>((_18172 >> 2u) * 4 + 0)));
                                                bool _18179 = (_18177 >> 31u) != 0u;
                                                uint _18183 = min((_18179 ? HEAP_VIEW_SLOT : _18177), NULL_SLOT);
                                                precise float _18195 = asfloat(heap_ByteAddressBuffer(_18142).Load<uint>((min(((_18152 < _18151) ? 68u : _18152), 2147483584u) >> 2u) * 4 + 0)) * _18131;
                                                precise float _18196 = asfloat(heap_ByteAddressBuffer(_18142).Load<uint>((min(((_18160 < _18151) ? 72u : _18160), 2147483584u) >> 2u) * 4 + 0)) * _18133;
                                                uint _18197 = uint(_18195);
                                                uint _18198 = uint(_18196);
                                                uint _18220;
                                                if (asfloat(uint2(_591, heap_ByteAddressBuffer(_18183).Load<uint>(((min(((_18179 ? (_18177 << 4u) : 0u) + 2832u), 2147483584u) >> 2u) + 1u) * 4 + 0))).y == (-1.0f))
                                                {
                                                    _18220 = 3296329728u;
                                                }
                                                else
                                                {
                                                    uint _18204 = asuint(asfloat(table_lists.Load<uint>((_18172 >> 2u) * 4 + 0)));
                                                    bool _18206 = (_18204 >> 31u) != 0u;
                                                    uint _18210 = min((_18206 ? HEAP_VIEW_SLOT : _18204), NULL_SLOT);
                                                    _18220 = asuint(asfloat(heap_ByteAddressBuffer(_18210).Load<uint>((min(((_18206 ? (_18204 << 4u) : 0u) + 2352u), 2147483584u) >> 2u) * 4 + 0)));
                                                }
                                                float4 _18248 = heap_Texture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((min((((_202 + 4000u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0))), NULL_SLOT)).Load(int3(uint2(_18197, _18198), 0u));
                                                float _18250 = _18248.x;
                                                float4 _18251 = heap_Texture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((min((((_202 + 2432u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0))), NULL_SLOT)).Load(int3(uint2(_18197, _18198), 0u));
                                                float _18253 = _18251.x;
                                                bool _18254 = 0.0f < _18250;
                                                bool _18255 = 0.0f < _18253;
                                                uint _19882;
                                                if (_18254 ? false : (!_18255))
                                                {
                                                    _19882 = _18220;
                                                }
                                                else
                                                {
                                                    bool _18258 = _18253 > _18250;
                                                    bool _18259 = !_18258;
                                                    uint _18292;
                                                    if (_18254 ? _18259 : (_18255 ? _18259 : true))
                                                    {
                                                        _18292 = _18220;
                                                    }
                                                    else
                                                    {
                                                        uint _18271 = asuint(asfloat(table_lists.Load<uint>((min((((_202 + 896u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                                                        uint _18272 = min(_18271, NULL_SLOT);
                                                        uint _18281 = asuint(asfloat(view_shifts.Load<uint>((min((min(_18271, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                                                        uint _18282 = 880u + _18281;
                                                        _18292 = asuint(asfloat(heap_ByteAddressBuffer(_18272).Load<uint>((min(((_18282 < _18281) ? 880u : _18282), 2147483584u) >> 2u) * 4 + 0)));
                                                    }
                                                    uint _19881;
                                                    if (_18254 ? _18258 : (_18255 ? _18258 : true))
                                                    {
                                                        _19881 = _18292;
                                                    }
                                                    else
                                                    {
                                                        uint _18299 = asuint(asfloat(table_lists.Load<uint>((_535 >> 2u) * 4 + 0)));
                                                        uint _18300 = min(_18299, NULL_SLOT);
                                                        uint _18309 = asuint(asfloat(view_shifts.Load<uint>((min((min(_18299, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                                                        uint _18310 = 8u + _18309;
                                                        float _18317 = asfloat(heap_ByteAddressBuffer(_18300).Load<uint>((min(((_18310 < _18309) ? 8u : _18310), 2147483584u) >> 2u) * 4 + 0));
                                                        uint _18318 = 12u + _18309;
                                                        uint _18326 = 40u + _18309;
                                                        uint _18334 = 44u + _18309;
                                                        uint _18342 = 48u + _18309;
                                                        uint _18358 = asuint(asfloat(table_lists.Load<uint>((min((((_169 + 672u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                                                        bool _18360 = (_18358 >> 31u) != 0u;
                                                        uint _18364 = min((_18360 ? HEAP_VIEW_SLOT : _18358), NULL_SLOT);
                                                        precise float _18376 = asfloat(heap_ByteAddressBuffer(_18300).Load<uint>((min(((_18318 < _18309) ? 12u : _18318), 2147483584u) >> 2u) * 4 + 0)) + 1.0f;
                                                        precise float _18377 = _18376 - _18250;
                                                        precise float _18379 = 1.0f / _18377;
                                                        precise float _18382 = _18317 * _18379;
                                                        precise float _18387 = (-0.0f) - asfloat(uint3(_591, _591, heap_ByteAddressBuffer(_18364).Load<uint>(((min(((_18360 ? (_18358 << 4u) : 0u) + 192u), 2147483584u) >> 2u) + 2u) * 4 + 0))).z;
                                                        _19881 = asuint(mad(((_18317 == 0.0f) || (_18379 == 0.0f)) ? 0.0f : _18382, mad(asfloat(heap_ByteAddressBuffer(_18300).Load<uint>((min(((_18326 < _18309) ? 40u : _18326), 2147483584u) >> 2u) * 4 + 0)), mad(_18131, 2.0f, -1.0f), mad(mad(_18133, -2.0f, 1.0f), asfloat(heap_ByteAddressBuffer(_18300).Load<uint>((min(((_18334 < _18309) ? 44u : _18334), 2147483584u) >> 2u) * 4 + 0)), asfloat(heap_ByteAddressBuffer(_18300).Load<uint>((min(((_18342 < _18309) ? 48u : _18342), 2147483584u) >> 2u) * 4 + 0)))), _18387));
                                                    }
                                                    _19882 = _19881;
                                                }
                                                _19883 = _19882;
                                            }
                                            _19884 = _19883;
                                        }
                                        else
                                        {
                                            _19884 = 3296329728u;
                                        }
                                        _18391 = _19884;
                                    }
                                    else
                                    {
                                        _18391 = 3296329728u;
                                    }
                                    uint _19880;
                                    if (_18130)
                                    {
                                        _19880 = _18391;
                                    }
                                    else
                                    {
                                        uint _18392 = _18128 * 4u;
                                        uint _18397 = asuint(asfloat(table_lists.Load<uint>((_12186 >> 2u) * 4 + 0)));
                                        uint _18405 = asuint(asfloat(view_shifts.Load<uint>((min((min(_18397, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                                        uint _18406 = _18392 + _18405;
                                        uint _18409 = min(_18397, NULL_SLOT);
                                        _19880 = asuint(spvUnpackHalf2x16(asuint(asfloat(heap_ByteAddressBuffer(_18409).Load<uint>((min(((_18406 < _18405) ? _18392 : _18406), 2147483584u) >> 2u) * 4 + 0))) & 65535u).x);
                                    }
                                    _18421 = _19880;
                                }
                                else
                                {
                                    _18421 = 3296329728u;
                                }
                                uint _18426 = asuint(asfloat(table_lists.Load<uint>((_574 >> 2u) * 4 + 0)));
                                bool _18428 = (_18426 >> 31u) != 0u;
                                uint _18432 = min((_18428 ? HEAP_VIEW_SLOT : _18426), NULL_SLOT);
                                uint _18447 = min(asuint(asfloat(table_lists.Load<uint>((_17988 >> 2u) * 4 + 0))), NULL_SLOT);
                                heap_RWBuffer_float4(_18447)[min(_17997, 134217727u)] = asfloat(_18421).xxxx;
                                heap_RWBuffer_float4(_18447)[min((1u + _17997), 134217727u)] = 0.0f.xxxx;
                                _18455 = asuint(asfloat(heap_ByteAddressBuffer(_18432).Load<uint>((min(((_18428 ? (_18426 << 4u) : 0u) + 752u), 2147483584u) >> 2u) * 4 + 0)));
                                _18456 = 65535u;
                            }
                            uint _18460 = min((((_169 + 608u) >> 5u) << 2u), 2147483584u);
                            bool _18461 = 65535u == _18456;
                            uint _18475;
                            uint _18476;
                            if (_18461)
                            {
                                uint _19878;
                                if (65535u != _18455)
                                {
                                    heap_RWTexture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((_18460 >> 2u) * 4 + 0))), NULL_SLOT))[uint2(_240, _241)] = asfloat(_18455).xxxx;
                                    _19878 = _18455;
                                }
                                else
                                {
                                    _19878 = 65535u;
                                }
                                _18475 = _19878;
                                _18476 = 65535u;
                            }
                            else
                            {
                                _18475 = _18455;
                                _18476 = _18456;
                            }
                            uint _19866;
                            uint _19872;
                            if (_18461)
                            {
                                _19866 = _18475;
                                _19872 = _18476;
                            }
                            else
                            {
                                heap_RWTexture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((_18460 >> 2u) * 4 + 0))), NULL_SLOT))[uint2(_240, _241)] = asfloat(32768u | _18476).xxxx;
                                _19866 = _18475;
                                _19872 = _18476;
                            }
                            _19867 = _19866;
                            _19873 = _19872;
                        }
                        else
                        {
                            _19867 = _591;
                            _19873 = _591;
                        }
                        _19868 = _19867;
                        _19874 = _19873;
                        _20628 = _20627;
                    }
                    else
                    {
                        _19868 = _591;
                        _19874 = _591;
                        _20628 = _20619;
                    }
                    _19869 = _19868;
                    _19875 = _19874;
                    _19687 = _20628;
                }
                else
                {
                    _19869 = _591;
                    _19875 = _591;
                    _19687 = _20617;
                }
                if (_19687)
                {
                    return;
                }
                _19870 = _19869;
                _19876 = _19875;
            }
            _19871 = _19870;
            _19877 = _19876;
        }
        else
        {
            _19871 = 65535u;
            _19877 = 65535u;
        }
        _18489 = _19871;
        _18490 = _19877;
    }
    else
    {
        _18489 = 65535u;
        _18490 = 65535u;
    }
    uint _18494 = min((((_169 + 352u) >> 5u) << 2u), 2147483584u);
    uint _18498;
    uint _18495 = 0u;
    uint _18497 = 1u;
    bool _18499;
    for (;;)
    {
        _18499 = 0u != _18497;
        if (_18499)
        {
            uint _18500 = WaveReadLaneFirst(_18490);
            bool _18501 = 65535u != _18490;
            bool _18502 = _18500 == _18490;
            if (!(_18501 ? (!_18502) : true))
            {
                bool _18505 = _18501 && _18502;
                uint _18507 = WaveActiveSum(uint(_18505));
                if (firstbitlow(WaveActiveBallot(_18505).x) == countbits((WaveGetLaneIndex() >= 32u) ? 4294967295u : ((1u << (WaveGetLaneIndex() & 31u)) - 1u)))
                {
                    uint _18519 = _18500 * 4u;
                    uint _18524 = asuint(asfloat(table_lists.Load<uint>((_18494 >> 2u) * 4 + 0)));
                    uint _18532 = asuint(asfloat(view_shifts.Load<uint>((min((min(_18524, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                    uint _18533 = _18519 + _18532;
                    uint _18541;
                    heap_RWByteAddressBuffer(min(_18524, NULL_SLOT)).InterlockedAdd((min(((_18533 < _18532) ? _18519 : _18533), 2147483584u) >> 2u) * 4 + 0, _18507, _18541);
                }
            }
            _18498 = 1u ^ uint(_18502);
        }
        else
        {
            _18498 = 0u;
        }
        uint _18496 = _18495 + 1u;
        if ((countbits(WaveActiveBallot(0u != _18498).x) != 0u) && (_18496 < 4096u))
        {
            _18495 = _18496;
            _18497 = _18498;
            continue;
        }
        else
        {
            break;
        }
    }
    uint _18555 = min((((_169 + 480u) >> 5u) << 2u), 2147483584u);
    uint _18559;
    uint _18556 = 0u;
    uint _18558 = 1u;
    bool _18560;
    for (;;)
    {
        _18560 = 0u != _18558;
        if (_18560)
        {
            uint _18561 = WaveReadLaneFirst(_18489);
            bool _18562 = 65535u != _18489;
            bool _18563 = _18561 == _18489;
            if (!(_18562 ? (!_18563) : true))
            {
                bool _18566 = _18562 && _18563;
                uint _18568 = WaveActiveSum(uint(_18566));
                if (firstbitlow(WaveActiveBallot(_18566).x) == countbits((WaveGetLaneIndex() >= 32u) ? 4294967295u : ((1u << (WaveGetLaneIndex() & 31u)) - 1u)))
                {
                    uint _18580 = _18561 * 4u;
                    uint _18585 = asuint(asfloat(table_lists.Load<uint>((_18555 >> 2u) * 4 + 0)));
                    uint _18593 = asuint(asfloat(view_shifts.Load<uint>((min((min(_18585, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                    uint _18594 = _18580 + _18593;
                    uint _18602;
                    heap_RWByteAddressBuffer(min(_18585, NULL_SLOT)).InterlockedAdd((min(((_18594 < _18593) ? _18580 : _18594), 2147483584u) >> 2u) * 4 + 0, _18568, _18602);
                }
            }
            _18559 = 1u ^ uint(_18563);
        }
        else
        {
            _18559 = 0u;
        }
        uint _18557 = _18556 + 1u;
        if ((countbits(WaveActiveBallot(0u != _18559).x) != 0u) && (_18557 < 4096u))
        {
            _18556 = _18557;
            _18558 = _18559;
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
