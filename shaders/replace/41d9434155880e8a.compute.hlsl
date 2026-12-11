// 41d9434155880e8a, compute: RaytraceVBuffer_RayBinning_ShaderBinning_Mixed, the reflections' trace: the
// V-buffer of traced hits (instance, primitive, barycentrics, record index) that the per-material shading
// reads. Wave32, the console's 64-bit walk (image_bvh64_intersect_ray), three sites.
// The same code, site for site, as
// 6d7fe7745ab9c6d8.compute.hlsl's sites 2, 4 and 7, and converted in the same form.
//
// The layer's translation of the console program turned into HLSL with its walks left in
// (bindings as the translation makes them, README "Bindings"), with these
// changes, each marked where it is (// Site N at each query):
// - the three walks of the console's ray-tracing structure are host ray queries. Each starts with the ray
//   the code holds at the walk's entry, t min 0 (the node test's 0 at 0x10e4, 0x28a4, 0x52cc), and gives
//   at its exit what the walk leaves: the committed t, barycentrics (I = x, J = y), hit kind 0xFE on a
//   front face and 0xFF on a back face, the triangle and instance pointers 1 on a hit (the code after
//   reads them only as status, through the fields below), else the entry's values. The root loads before
//   each walk (header +48) are the constant 1, the walk's start, read by the walk alone; the walks'
//   group-shared stack (_73) and its first entries are not declared or written.
//   Each query's candidate loop stops where the title's walk stops: a pass count from 0, one a candidate
//   (_5685, _1259, _12462), tested before the candidate's body against the walk's cap _1008 (cb +0x1AC,
//   the console's s63 at 0x5F0) as the walk tests it (0xCEC-0xD14, 0x24AC-0x24D4, 0x4EDC-0x4F04): at
//   _1008 <= count the query ends (Abort()) with its committed state as it stands, and the walk's cap
//   flag (_6063, _1644, _12815: v42, v41, v51) is all ones, else 0. The code after reads the flag, not
//   the count. (6d7fe7745ab9c6d8's sites 2 and 4 test the same cap the other way round, set no flag and
//   leave the count to the code after.) A pass of the console's walk is a node visit and a pass of the
//   loop a candidate, and a ray has at most as many candidates as node visits (the console's count, a
//   scalar, even counts the wave's passes). So the host's stop never ends a ray the console would not
//   have ended; it may let one go on that the console would have ended.
//   - site 1, path A (s6 == 2), console E 0xB30, X 0x1D10: structure view 0, t248 (table at root
//     parameter 1, +0x80); flags RAY_FLAG_CULL_BACK_FACING_TRIANGLES (cull multiplier 1 at 0x1050; the
//     instance's cull-disable and front-counter-clockwise flags and the instance and triangle opacity bits
//     are the walk's own, 0x1014-0x1160, which the host applies; no force flag); mask _800, 0xC5 on this
//     path (s40 << 24 against the instance's top byte, 0xED8-0xEE4); t max _5700 (10000).
//   - site 2, path B, console E 0x22F0, X 0x33C8: structure view 0, t248; flags as site 1 (0x2808-0x28F4,
//     cull multiplier 1 at 0x2810); mask _800, 0xD5 on this path (0x2698); t max _1275 (10000).
//   - sites 1 and 2: each non-opaque candidate runs the console's body (record R = R[contribution +
//     geometry], the record families' nearest-t keeping, the alpha test) as it
//     stands inside the Proceed() loop, and commits where its decision does (the body's v69 == -1: _8868,
//     _4318). The body's record registers it updates (v25, v26, v27, v28, v30, v37, v38, v46 and two
//     further words: site 1 _5688-_5760, site 2 _1262-_1333) are carried from one candidate to the next and
//     are what the code after X reads; the candidate's t, I, J, kind and pointers are the query's. The
//     walk's own opacity branch and t range test around the body are the host's. The body's structure
//     reads are the candidate's fields: instance +48 CandidateInstanceID, +52 contribution, +60 the BLAS
//     base 0; triangle +48 GeometryIndex << 8, +52/+56 PrimitiveIndex.
//   - site 3, on the lanes of 0x4C54, console E 0x4D20, X 0x54A0: structure view 1, t249 (+0xE0); flags
//     RAY_FLAG_FORCE_NON_OPAQUE (cull multiplier 0 at 0x5238, opacity bits the constant 2 at 0x523C); mask
//     0xFF (any bit of the instance's top byte, 0x50CC); t max _12463 (10000). Its inline body (0x533C-
//     0x5350): a front face is not taken and keeps the nearest front t in _12465 (the walk's v_min_f32 as
//     the translation computes it); a back face commits. The code after reads _12464 (t), _12465, _12470
//     (the triangle pointer, as status) and the cap flag _12815.
// - after sites 1 and 2 (and at the paths' join, console 0x39A8) the reads through the committed pointers
//   are the committed hit's fields: instance +52 contribution, +60 base 0, +0/+16/+32 ObjectToWorld3x4
//   rows, +112 InstanceIndex; triangle +48 GeometryIndex << 8; the header's +60 the identity frame
//   8355711; the triangle's order byte (+60) 9 (slot s holds vertex s); the join's primitive (+52/+56) the
//   committed PrimitiveIndex of the lane's site (rq12_prim).
// - the hit triangle's vertex reads after sites 1 and 2 (0x2000-0x2018, 0x36BC-0x36D4), whose geometric
//   normal the facing test takes (the hit's normal against the ray, 0.1, at _11675), are the layer's copy
//   of the committed hit's triangle (.views "positions"; u254, through the instance array u248 of
//   t248): the branch is taken when the hit's instance has a copy holding its
//   (geometry, primitive), and the three loads are the copy's vertices: the load through the order
//   byte's bits 1:0 vertex 1 (+12), the third slot term (66072) vertex 0 (+0), bits 3:2 vertex 2 (+24).
//   It also counts lanes (u252, from byte 34000; README "Ray tracing"): block 1 (dwords 3-5)
//   after site 1, block 3 (9-11) after site 2, as 6d7fe7745ab9c6d8's blocks of the same code; dwords 12
//   and 13 the facing test.
// - the bodies' values the console takes from the wave's first lane outside any waterfall loop (site 1
//   0x1620, 0x1838, 0x1870, 0x188c, 0x18ac: _8285, _8408, _8434, _8435, _8439; site 2 0x2B50, 0x2C0C,
//   0x2D70, 0x2DA4, 0x2DE4: _3504, _3553, _3632, _3657, _3658) are the lane's own: offsets from the
//   candidate's record, the UV buffer's descriptor (record +16) and the fields of its header word. The UV
//   buffer is therefore read through NonUniformResourceIndex (_8412, _3636). The host's lanes in a body
//   are not the console's (each holds its own candidate); 6d7fe7745ab9c6d8's same bodies hold these values
//   per lane. The console's waterfall loops over the wave's textures (the alpha test's texture size
//   reads) are one read of the lane's own texture, its heap index marked NonUniformResourceIndex.
// - the title memory by address (t254 memory_pages, t255 view_strides, u253 memory_faults), which only the
//   walks and the reads above used, is not bound: no memory_copy_* read is left, and the program's stores
//   are the translation's (9 typed buffer stores, 5 texture stores, 3 atomics, 3 raw stores).
// - each view table's slot is read once: the 29 dwords of the table lists (t252) the code reads, 83
//   reads before, are tl_<ud>_<b> (byte b of the table at user-data dword _<ud>), each read with what
//   the translation derived from it at every use (the clamped slot s_ and heap handle h_*, the slot's
//   shift sh_ (t253), a constant view's raw view and offset cb_, cbo_) at the first point that
//   dominates all their uses: before the statement, in the innermost scope holding them all, that
//   holds the first. The list does not change within a dispatch (draw.rs table_lists);
// - three more reads of the wave's first lane are the lane's own value, each the same in every lane:
//   the group's word _194 (buffer_load_format_x at 0x4C, its index the group id s12 (0x34),
//   its descriptor table s5 +0x40 (0x38); readfirstlane 0x58), the word _754 the path picks from
//   cb +0x2C4 (s24 or s25 by s62 = (s6 == 1), 0x2D0, 0x308-0x374; readfirstlane 0x398) and the
//   mask _800 (0xC5 or 0xD5 by s7 = (s6 == 2), 0x2DC-0x304, 0x390, 0x430; readfirstlane 0x46C).
//   Of the three left, two are the title's: the loops after the paths that add each bin's count of
//   lanes once a wave (WaveReadLaneFirst of the lane's bin, WaveActiveSum, WaveActiveBallot; console
//   0x61C0-0x62CC and 0x6320-0x642C) pass data between lanes. The third, the translation's lane id
//   _163 from the first lane's thread index (the console compares its v0 at 0x68), has a thread id
//   for its root and stays;
// - the translation's exact float forms are the host's plain form where the listing shows the two give the
//   same result (54). The select that orders -0 below +0 in min and max goes where its operands cannot be
//   zeros of opposite sign: a max with a constant of nonzero magnitude (1e-4 at 0x3AC4; 1e-5, four, at
//   0x44D8-0x44F0; 2^-16 in the max3 at 0x5CC8), and the max3's other two maxima, whose first operand is at
//   least 2^-16 (0x5CC8); in the two alpha tests (0x1AE4-0x1B10, 0x300C-0x3038) the min of the two texture
//   sizes converted from integers, the max with 0 of 7 + log2(x) and of -5 + (-1 + log2(y)) (an add of a
//   nonzero constant is never -0) and the min of those two maxima; the max of two abs (0x43A0); the minima of
//   abs(x) times 1 / max(1e-5, y) (v_min3, v_min at 0x4538, 0x4540). It goes where the sign of a zero result
//   is read nowhere: the gathered texels' minimum (0x41A8, 0x41B4), only subtracted from a load + 1.0
//   (0x41BC), which is never -0; the running maxima of the two cell searches (0x3D04, 0x3D9C, 0x3E38, 0x3EB8,
//   0x4998, 0x4A50, 0x4B0C, 0x4BAC), read only by '>' and by the next of them. From the six clamps of a max of
//   a value with itself (v_max_f32 x, x clamp at 0x380, 0x4118, 0x4120, 0x42B4, 0x4450, 0x4458) it goes too:
//   one value. The median of three of the channels before their shared exponent (v_med3_f32 x, 0, 65408 at
//   0x5C98-0x5CB0; bounds ordered, not NaN) is clamp. The legacy multiply (0 times anything +0) is * for a
//   value times itself (0x3CE0, 0x3D78, 0x3E18, 0x3E98, 0x4958, 0x4A10, 0x4AD0, 0x4B70: the two agree for
//   every input) and in the packed normal's decode (0x5604, 0x5614, 0x5628: +-1 times float(510 & w); 0x5624,
//   0x562C, 0x5634: those times exp2 of an integer in [-24, 7]), every operand finite and the products read
//   only through & 0x7FFFFFFF and comparisons. The values those selects only fed are gone. What stays: 2
//   selects in min, a record's nearest t with a candidate's (_17857 at site 1, _12465 at site 3): t min is 0,
//   so a candidate's t can be a zero of the host's sign; 49 legacy multiplies, an operand not shown finite: a
//   committed hit's barycentrics (0x5AA4-0x5C60, 0x5DF4, 0x5DFC), the ray's direction (0x4088-0x40A8), the
//   cell searches' positions (0x3AC0, 0x3C44-0x3C6C, 0x48BC-0x48E4) and their normalisations by an rsqrt that
//   is infinite at 0 (0x3CF4-0x3EAC, 0x496C-0x4B90), a value from the constant buffer or title memory (0x5DE0,
//   0x608C); the NaN and infinity branches of the conversion of _10856 to 16 bits (the store to
//   h_RWBuffer_float4_169_512); the queries' ray guards (!any(isnan(rq_o)), !any(isnan(rq_d))), every ray
//   component not shown ordered;
// - the translation's bounds on accesses are kept, made single or gone by kind. The
//   29 reads of the table lists (t252) at ((ud + K) >> 5) << 2 have none: the offset is below 2^29 by its
//   arithmetic. A handle made from a table's word keeps min(word, 999999u) (29). Each of the 15 heap indices
//   made from an address word (x >> 5: the alpha tests' textures, the buffers named by a record's words) keeps
//   one bound, min(x >> 5, 606782u); the second, 999999u, is gone. A byte offset loses its bound (2147483584u)
//   where the code bounds it below that (85): a constant offset or one bounded as below, plus the view's shift
//   from t253 (0, 4, 8 or 12), with the translation's test of its wrap kept; a record's field, at (contribution
//   & 0x3FFF (0x14A8) + triangle +48 >> 8 (0x150C), or the sum & 0x3FFF (0x5548)) times the records' stride 116 (the
//   descriptor's, 0xC80) plus a field offset of at most 88; the UV buffer's element, an index's low 24 bits
//   times the stride (word >> 3) & 60 plus (word >> 7) & 0x1FFFFFC (0x1898, 0x189C; 0x2DCC, 0x2DD0); the index
//   buffer's offset 12 + ((x >> 17) & 0x7FF0) (0x1674, 0x2BA4); and the output's offsets from masked fields
//   ((x & 0x7FFF) * 64 + 48 (0x5E88), ((x >> 10) & 8191) * 68 + 24 and its * 8). What stays: 70 byte offsets
//   (2147483584u) and 16 element indices (134217727u) built from words loaded from the title's buffers or the
//   constant buffer, from a committed hit's indices, or from a constant view's offset (the table's word << 4),
//   which the code does not bound below the limit; the indices into the root view t253 (min(slot, 2097151u))
//   and the three offsets that add a shift read from it. The address arithmetic of the walks' and the vertex
//   reads' title memory that the queries left unused (56 slots of cb +0x3C + a field, 68 byte offsets) is as
//   it came; nothing reads it.
// The rest is the translation as it came: every name is a number of the decompile.
//
// Not established:
// - whether the console's lanes agree on the values above that it takes from the first lane (if a wave's
//   lanes in a body hold different records, the console uses the first lane's and this file each lane's,
//   as the conversion made it; the reads of the wave's first lane do not change them).
//   The listing does not make them the same in every lane: site 1's record index r' (0x1514) is each
//   lane's own candidate's (contribution & 0x3FFF, 0x14A8; triangle +48 >> 8, 0x1500-0x150C), and
//   R[r'] +12 and +16 are loaded at it (0x152C, 0x1534); 0x1620 takes the first lane's offset from the
//   dword read through the lane's own R +12 descriptor (its waterfall 0x15D0-0x15FC), 0x1838 the first
//   lane's R +16 << 5. 0x186C, 0x1870, 0x188C, 0x18A8 and 0x18AC are fields of the dword at +12 of the
//   buffer 0x1838 chose (0x1854, no per-lane address): the same in every lane once that descriptor
//   is. Site 2 likewise (0x2B50, 0x2D70);
// - the vertex order: that the copy's vertex s is the console's slot s (order byte 9), as in
//   6d7fe7745ab9c6d8, so the normal's sign and the facing test match the console's.

#include "view_heap_layout.hlsli"

static uint _591;

static const uint _138[1188] = { 1065353216u, 0u, 0u, 0u, 1065353216u, 0u, 0u, 0u, 1065353216u, 1065353216u, 0u, 0u, 0u, 1064076126u, 1053028117u, 0u, 3200511765u, 1064076126u, 1065353216u, 0u, 0u, 0u, 1060439283u, 1060439283u, 0u, 3207922931u, 1060439283u, 1065353216u, 0u, 0u, 0u, 1053028117u, 1064076126u, 0u, 3211559774u, 1053028117u, 1064076126u, 0u, 3200511765u, 0u, 1065353216u, 0u, 1053028117u, 0u, 1064076126u, 1064076126u, 1041626649u, 3199534323u, 0u, 1064076126u, 1053028117u, 1053028117u, 3199534323u, 1062896249u, 1064076126u, 1049267156u, 3196750804u, 0u, 1060439283u, 1060439283u, 1053028117u, 3207019892u, 1059536244u, 1064076126u, 1052050675u, 3189110297u, 0u, 1053028117u, 1064076126u, 1053028117u, 3210379897u, 1052050675u, 1060439283u, 0u, 3207922931u, 0u, 1065353216u, 0u, 1060439283u, 0u, 1060439283u, 1060439283u, 1049267156u, 3207019892u, 0u, 1064076126u, 1053028117u, 1060439283u, 3196750804u, 1059536244u, 1060439283u, 1056964607u, 3204448255u, 0u, 1060439283u, 1060439283u, 1060439283u, 3204448255u, 1056964607u, 1060439283u, 1059536244u, 3196750804u, 0u, 1053028117u, 1064076126u, 1060439283u, 3207019892u, 1049267156u, 1053028117u, 0u, 3211559774u, 0u, 1065353216u, 0u, 1064076126u, 0u, 1053028117u, 1053028117u, 1052050675u, 3210379897u, 0u, 1064076126u, 1053028117u, 1064076126u, 3189110297u, 1052050675u, 1053028117u, 1059536244u, 3207019892u, 0u, 1060439283u, 1060439283u, 1064076126u, 3196750804u, 1049267156u, 1053028117u, 1062896249u, 3199534323u, 0u, 1053028117u, 1064076126u, 1064076126u, 3199534323u, 1041626649u, 1064076126u, 1053028117u, 0u, 3200511765u, 1064076126u, 0u, 0u, 0u, 1065353216u, 1064076126u, 1052050675u, 1041626649u, 3200511765u, 1062896249u, 1052050675u, 0u, 3200511765u, 1064076126u, 1064076126u, 1049267156u, 1049267156u, 3200511765u, 1059536244u, 1059536244u, 0u, 3207922931u, 1060439283u, 1064076126u, 1041626649u, 1052050675u, 3200511765u, 1052050675u, 1062896249u, 0u, 3211559774u, 1053028117u, 1062896249u, 1053028117u, 3199534323u, 3199534323u, 1064076126u, 1041626649u, 1053028117u, 0u, 1064076126u, 1062896249u, 1056590556u, 3191375055u, 3199534323u, 1061956009u, 1056590557u, 1053028117u, 3199534323u, 1062896249u, 1062896249u, 1057310186u, 1017691456u, 3199534323u, 1057798906u, 1061273582u, 1053028117u, 3207019892u, 1059536244u, 1062896249u, 1056061568u, 1046445587u, 3199534323u, 1046445586u, 1063836489u, 1053028117u, 3210379897u, 1052050675u, 1059536244u, 1053028117u, 3207019892u, 3196750804u, 1064076126u, 1049267156u, 1060439283u, 0u, 1060439283u, 1059536244u, 1058701946u, 3203008998u, 3196750804u, 1061158911u, 1058701945u, 1060439283u, 3196750804u, 1059536244u, 1059536244u, 1060865944u, 3192123154u, 3196750804u, 1055687518u, 1062746425u, 1060439283u, 3204448255u, 1056964607u, 1059536244u, 1061158911u, 1037308876u, 3196750804u, 1037308878u, 1064633587u, 1060439283u, 3207019892u, 1049267156u, 1052050675u, 1053028117u, 3210379897u, 3189110297u, 1064076126u, 1052050675u, 1064076126u, 0u, 1053028117u, 1052050675u, 1059987764u, 3206832867u, 3189110297u, 1060626308u, 1059987764u, 1064076126u, 3189110297u, 1052050675u, 1052050675u, 1063241827u, 3198843166u, 3189110297u, 1053719272u, 1063730548u, 1064076126u, 3196750804u, 1049267156u, 1052050675u, 1064263151u, 1021081584u, 3189110297u, 1021081584u, 1065166190u, 1064076126u, 3199534323u, 1041626649u, 1060439283u, 1060439283u, 0u, 3207922931u, 1060439283u, 0u, 0u, 0u, 1065353216u, 1060439283u, 1059536244u, 1049267156u, 3207922931u, 1059536244u, 1049267156u, 0u, 3200511765u, 1064076126u, 1060439283u, 1056964607u, 1056964607u, 3207922931u, 1056964607u, 1056964607u, 0u, 3207922931u, 1060439283u, 1060439283u, 1049267156u, 1059536244u, 3207922931u, 1049267156u, 1059536244u, 0u, 3211559774u, 1053028117u, 1059536244u, 1060439283u, 3196750804u, 3207019892u, 1060439283u, 1049267156u, 1053028117u, 0u, 1064076126u, 1059536244u, 1061273582u, 1017691464u, 3207019892u, 1057798906u, 1057310186u, 1053028117u, 3199534323u, 1062896249u, 1059536244u, 1060174789u, 1050544244u, 3207019892u, 1050544244u, 1060174789u, 1053028117u, 3207019892u, 1059536244u, 1059536244u, 1057310186u, 1057798906u, 3207019892u, 1017691464u, 1061273582u, 1053028117u, 3210379897u, 1052050675u, 1056964607u, 1060439283u, 3204448255u, 3204448255u, 1060439283u, 1056964607u, 1060439283u, 0u, 1060439283u, 1056964607u, 1062746425u, 3192123154u, 3204448255u, 1055687518u, 1060865944u, 1060439283u, 3196750804u, 1059536244u, 1056964607u, 1062896248u, 1041626650u, 3204448255u, 1041626650u, 1062896248u, 1060439283u, 3204448255u, 1056964607u, 1056964607u, 1060865944u, 1055687518u, 3204448255u, 3192123154u, 1062746425u, 1060439283u, 3207019892u, 1049267156u, 1049267156u, 1060439283u, 3207019892u, 3196750804u, 1060439283u, 1059536244u, 1064076126u, 0u, 1053028117u, 1049267156u, 1063730548u, 3198843166u, 3196750804u, 1053719272u, 1063241827u, 1064076126u, 3189110297u, 1052050675u, 1049267156u, 1064714670u, 1025238288u, 3196750804u, 1025238288u, 1064714670u, 1064076126u, 3196750804u, 1049267156u, 1049267156u, 1063241827u, 1053719272u, 3196750804u, 3198843166u, 1063730548u, 1064076126u, 3199534323u, 1041626649u, 1053028117u, 1064076126u, 0u, 3211559774u, 1053028117u, 0u, 0u, 0u, 1065353216u, 1053028117u, 1062896249u, 1052050675u, 3211559774u, 1052050675u, 1041626649u, 0u, 3200511765u, 1064076126u, 1053028117u, 1059536244u, 1059536244u, 3211559774u, 1049267156u, 1049267156u, 0u, 3207922931u, 1060439283u, 1053028117u, 1052050675u, 1062896249u, 3211559774u, 1041626649u, 1052050675u, 0u, 3211559774u, 1053028117u, 1052050675u, 1064076126u, 3189110297u, 3210379897u, 1053028117u, 1052050675u, 1053028117u, 0u, 1064076126u, 1052050675u, 1063836489u, 1046445586u, 3210379897u, 1046445587u, 1056061568u, 1053028117u, 3199534323u, 1062896249u, 1052050675u, 1061273582u, 1057798906u, 3210379897u, 1017691456u, 1057310186u, 1053028117u, 3207019892u, 1059536244u, 1052050675u, 1056590557u, 1061956009u, 3210379897u, 3191375055u, 1056590556u, 1053028117u, 3210379897u, 1052050675u, 1049267156u, 1064076126u, 3196750804u, 3207019892u, 1053028117u, 1059536244u, 1060439283u, 0u, 1060439283u, 1049267156u, 1064633587u, 1037308878u, 3207019892u, 1037308876u, 1061158911u, 1060439283u, 3196750804u, 1059536244u, 1049267156u, 1062746425u, 1055687518u, 3207019892u, 3192123154u, 1060865944u, 1060439283u, 3204448255u, 1056964607u, 1049267156u, 1058701945u, 1061158911u, 3207019892u, 3203008998u, 1058701946u, 1060439283u, 3207019892u, 1049267156u, 1041626649u, 1064076126u, 3199534323u, 3199534323u, 1053028117u, 1062896249u, 1064076126u, 0u, 1053028117u, 1041626649u, 1065166190u, 1021081584u, 3199534323u, 1021081584u, 1064263151u, 1064076126u, 3189110297u, 1052050675u, 1041626649u, 1063730548u, 1053719272u, 3199534323u, 3198843166u, 1063241827u, 1064076126u, 3196750804u, 1049267156u, 1041626649u, 1059987764u, 1060626308u, 3199534323u, 3206832867u, 1059987764u, 1064076126u, 3199534323u, 1041626649u, 1065353216u, 0u, 0u, 0u, 1065353216u, 0u, 0u, 0u, 1065353216u, 1065353216u, 0u, 0u, 0u, 1064076126u, 1053028117u, 0u, 3200511765u, 1064076126u, 1065353216u, 0u, 0u, 0u, 1060439283u, 1060439283u, 0u, 3207922931u, 1060439283u, 1065353216u, 0u, 0u, 0u, 1053028117u, 1064076126u, 0u, 3211559774u, 1053028117u, 1064076126u, 0u, 3200511765u, 0u, 1065353216u, 0u, 1053028117u, 0u, 1064076126u, 1064076126u, 1041626649u, 3199534323u, 0u, 1064076126u, 1053028117u, 1053028117u, 3199534323u, 1062896249u, 1064076126u, 1049267156u, 3196750804u, 0u, 1060439283u, 1060439283u, 1053028117u, 3207019892u, 1059536244u, 1064076126u, 1052050675u, 3189110297u, 0u, 1053028117u, 1064076126u, 1053028117u, 3210379897u, 1052050675u, 1060439283u, 0u, 3207922931u, 0u, 1065353216u, 0u, 1060439283u, 0u, 1060439283u, 1060439283u, 1049267156u, 3207019892u, 0u, 1064076126u, 1053028117u, 1060439283u, 3196750804u, 1059536244u, 1060439283u, 1056964607u, 3204448255u, 0u, 1060439283u, 1060439283u, 1060439283u, 3204448255u, 1056964607u, 1060439283u, 1059536244u, 3196750804u, 0u, 1053028117u, 1064076126u, 1060439283u, 3207019892u, 1049267156u, 1053028117u, 0u, 3211559774u, 0u, 1065353216u, 0u, 1064076126u, 0u, 1053028117u, 1053028117u, 1052050675u, 3210379897u, 0u, 1064076126u, 1053028117u, 1064076126u, 3189110297u, 1052050675u, 1053028117u, 1059536244u, 3207019892u, 0u, 1060439283u, 1060439283u, 1064076126u, 3196750804u, 1049267156u, 1053028117u, 1062896249u, 3199534323u, 0u, 1053028117u, 1064076126u, 1064076126u, 3199534323u, 1041626649u, 1064076126u, 1053028117u, 0u, 3200511765u, 1064076126u, 0u, 0u, 0u, 1065353216u, 1064076126u, 1052050675u, 1041626649u, 3200511765u, 1062896249u, 1052050675u, 0u, 3200511765u, 1064076126u, 1064076126u, 1049267156u, 1049267156u, 3200511765u, 1059536244u, 1059536244u, 0u, 3207922931u, 1060439283u, 1064076126u, 1041626649u, 1052050675u, 3200511765u, 1052050675u, 1062896249u, 0u, 3211559774u, 1053028117u, 1062896249u, 1053028117u, 3199534323u, 3199534323u, 1064076126u, 1041626649u, 1053028117u, 0u, 1064076126u, 1062896249u, 1056590556u, 3191375055u, 3199534323u, 1061956009u, 1056590557u, 1053028117u, 3199534323u, 1062896249u, 1062896249u, 1057310186u, 1017691456u, 3199534323u, 1057798906u, 1061273582u, 1053028117u, 3207019892u, 1059536244u, 1062896249u, 1056061568u, 1046445587u, 3199534323u, 1046445586u, 1063836489u, 1053028117u, 3210379897u, 1052050675u, 1059536244u, 1053028117u, 3207019892u, 3196750804u, 1064076126u, 1049267156u, 1060439283u, 0u, 1060439283u, 1059536244u, 1058701946u, 3203008998u, 3196750804u, 1061158911u, 1058701945u, 1060439283u, 3196750804u, 1059536244u, 1059536244u, 1060865944u, 3192123154u, 3196750804u, 1055687518u, 1062746425u, 1060439283u, 3204448255u, 1056964607u, 1059536244u, 1061158911u, 1037308876u, 3196750804u, 1037308878u, 1064633587u, 1060439283u, 3207019892u, 1049267156u, 1052050675u, 1053028117u, 3210379897u, 3189110297u, 1064076126u, 1052050675u, 1064076126u, 0u, 1053028117u, 1052050675u, 1059987764u, 3206832867u, 3189110297u, 1060626308u, 1059987764u, 1064076126u, 3189110297u, 1052050675u, 1052050675u, 1063241827u, 3198843166u, 3189110297u, 1053719272u, 1063730548u, 1064076126u, 3196750804u, 1049267156u, 1052050675u, 1064263151u, 1021081584u, 3189110297u, 1021081584u, 1065166190u, 1064076126u, 3199534323u, 1041626649u, 1060439283u, 1060439283u, 0u, 3207922931u, 1060439283u, 0u, 0u, 0u, 1065353216u, 1060439283u, 1059536244u, 1049267156u, 3207922931u, 1059536244u, 1049267156u, 0u, 3200511765u, 1064076126u, 1060439283u, 1056964607u, 1056964607u, 3207922931u, 1056964607u, 1056964607u, 0u, 3207922931u, 1060439283u, 1060439283u, 1049267156u, 1059536244u, 3207922931u, 1049267156u, 1059536244u, 0u, 3211559774u, 1053028117u, 1059536244u, 1060439283u, 3196750804u, 3207019892u, 1060439283u, 1049267156u, 1053028117u, 0u, 1064076126u, 1059536244u, 1061273582u, 1017691464u, 3207019892u, 1057798906u, 1057310186u, 1053028117u, 3199534323u, 1062896249u, 1059536244u, 1060174789u, 1050544244u, 3207019892u, 1050544244u, 1060174789u, 1053028117u, 3207019892u, 1059536244u, 1059536244u, 1057310186u, 1057798906u, 3207019892u, 1017691464u, 1061273582u, 1053028117u, 3210379897u, 1052050675u, 1056964607u, 1060439283u, 3204448255u, 3204448255u, 1060439283u, 1056964607u, 1060439283u, 0u, 1060439283u, 1056964607u, 1062746425u, 3192123154u, 3204448255u, 1055687518u, 1060865944u, 1060439283u, 3196750804u, 1059536244u, 1056964607u, 1062896248u, 1041626650u, 3204448255u, 1041626650u, 1062896248u, 1060439283u, 3204448255u, 1056964607u, 1056964607u, 1060865944u, 1055687518u, 3204448255u, 3192123154u, 1062746425u, 1060439283u, 3207019892u, 1049267156u, 1049267156u, 1060439283u, 3207019892u, 3196750804u, 1060439283u, 1059536244u, 1064076126u, 0u, 1053028117u, 1049267156u, 1063730548u, 3198843166u, 3196750804u, 1053719272u, 1063241827u, 1064076126u, 3189110297u, 1052050675u, 1049267156u, 1064714670u, 1025238288u, 3196750804u, 1025238288u, 1064714670u, 1064076126u, 3196750804u, 1049267156u, 1049267156u, 1063241827u, 1053719272u, 3196750804u, 3198843166u, 1063730548u, 1064076126u, 3199534323u, 1041626649u, 1053028117u, 1064076126u, 0u, 3211559774u, 1053028117u, 0u, 0u, 0u, 1065353216u, 1053028117u, 1062896249u, 1052050675u, 3211559774u, 1052050675u, 1041626649u, 0u, 3200511765u, 1064076126u, 1053028117u, 1059536244u, 1059536244u, 3211559774u, 1049267156u, 1049267156u, 0u, 3207922931u, 1060439283u, 1053028117u, 1052050675u, 1062896249u, 3211559774u, 1041626649u, 1052050675u, 0u, 3211559774u, 1053028117u, 1052050675u, 1064076126u, 3189110297u, 3210379897u, 1053028117u, 1052050675u, 1053028117u, 0u, 1064076126u, 1052050675u, 1063836489u, 1046445586u, 3210379897u, 1046445587u, 1056061568u, 1053028117u, 3199534323u, 1062896249u, 1052050675u, 1061273582u, 1057798906u, 3210379897u, 1017691456u, 1057310186u, 1053028117u, 3207019892u, 1059536244u, 1052050675u, 1056590557u, 1061956009u, 3210379897u, 3191375055u, 1056590556u, 1053028117u, 3210379897u, 1052050675u, 1049267156u, 1064076126u, 3196750804u, 3207019892u, 1053028117u, 1059536244u, 1060439283u, 0u, 1060439283u, 1049267156u, 1064633587u, 1037308878u, 3207019892u, 1037308876u, 1061158911u, 1060439283u, 3196750804u, 1059536244u, 1049267156u, 1062746425u, 1055687518u, 3207019892u, 3192123154u, 1060865944u, 1060439283u, 3204448255u, 1056964607u, 1049267156u, 1058701945u, 1061158911u, 3207019892u, 3203008998u, 1058701946u, 1060439283u, 3207019892u, 1049267156u, 1041626649u, 1064076126u, 3199534323u, 3199534323u, 1053028117u, 1062896249u, 1064076126u, 0u, 1053028117u, 1041626649u, 1065166190u, 1021081584u, 3199534323u, 1021081584u, 1064263151u, 1064076126u, 3189110297u, 1052050675u, 1041626649u, 1063730548u, 1053719272u, 3199534323u, 3198843166u, 1063241827u, 1064076126u, 3196750804u, 1049267156u, 1041626649u, 1059987764u, 1060626308u, 3199534323u, 3206832867u, 1059987764u, 1064076126u, 3199534323u, 1041626649u, 3212902400u, 3214868480u, 3214868480u, 3214868480u, 3214868480u, 3214868480u, 3214868480u, 3214868480u, 3214868480u, 3214868480u, 3214868480u, 3214868480u, 3214868480u, 3214868480u, 3214868480u, 3214868480u, 3214868480u, 3214868480u, 3214868480u, 3214868480u, 3214868480u, 3214868480u, 3214868480u, 3214868480u, 3214868480u, 3214868480u, 3214868480u, 3214868480u, 3214868480u, 3214868480u, 3214868480u, 3214868480u, 3214868480u, 3214868480u, 3214868480u, 3214868480u };

ByteAddressBuffer table_lists : register(t252, space1);
ByteAddressBuffer view_shifts : register(t253, space1);
// The host top level of structure view 0 (table at root parameter 1, +0x80: sites 1 and 2).
RaytracingAccelerationStructure scene0 : register(t248, space1);
// The host top level of structure view 1 (table at root parameter 1, +0xE0: site 3).
RaytracingAccelerationStructure scene1 : register(t249, space1);
// The layer's copies of its bottom levels' triangle positions (crates/larp-gpu/src/rt.rs, Range):
// a copy is dword 0 the geometries G, dwords 1..G each geometry's first triangle, dword G + 1 the
// triangles, then from byte 4 (G + 2) 36 bytes a triangle: its vertices' float3 in index order,
// in the bottom level's space. Read only.
RWByteAddressBuffer rt_pool : register(u254, space1);
// The instance array of the top level at t248: per instance index, the pool offset of the copy of
// its bottom level, or all ones. Read only.
RWByteAddressBuffer rt_instances0 : register(u248, space1);
// The counters: from byte RT_COUNTS_AT, block b (1 site 1, 3 site 2, as the blocks of the same code
// in 6d7fe7745ab9c6d8) at dword 3b lanes at its position test, 3b + 1 lanes with positions, 3b + 2
// normals of length 0; dword 12 lanes at the facing test, 13 lanes passing it.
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
    uint tl_169_64 = table_lists.Load<uint>(((((_169 + 64u) >> 5u) << 2u) >> 2u) * 4 + 0);
    uint s_169_64 = min(tl_169_64, NULL_SLOT);
    Buffer<float4> h_Buffer_float4_169_64 = heap_Buffer_float4(s_169_64);
    uint _194 = asuint(h_Buffer_float4_169_64.Load(min((gl_WorkGroupID.x + _152.x), 134217727u)).x);
    bool _200 = ((_194 >> 27u) + 4294967295u) >= _163;
    uint _201 = _168.z;
    uint _202 = _168.x;
    uint _203 = _152.y;
    uint _204 = _152.z;
    uint _205 = _152.w;
    uint4 _208 = asuint(_65_m0[2u]);
    uint4 _214 = asuint(_65_m0[4u]);
    uint _215 = _214.x;
    uint _216 = _214.y;
    uint _240;
    uint _241;
    if (_200)
    {
        uint tl_169_96 = table_lists.Load<uint>(((((_169 + 96u) >> 5u) << 2u) >> 2u) * 4 + 0);
        uint s_169_96 = min(tl_169_96, NULL_SLOT);
        Buffer<float4> h_Buffer_float4_169_96 = heap_Buffer_float4(s_169_96);
        uint _235 = asuint(h_Buffer_float4_169_96.Load(min(((_194 & 134217727u) + _163), 134217727u)).x);
        _240 = 65535u & _235;
        _241 = _235 >> 16u;
    }
    else
    {
        _240 = 0u;
        _241 = 0u;
    }
    uint _15777;
    uint _15778;
    if (_200)
    {
        bool _256 = _201 == 0u;
        bool _257 = _201 != 0u;
        uint tl_169_640 = table_lists.Load<uint>(((((_169 + 640u) >> 5u) << 2u) >> 2u) * 4 + 0);
        uint s_169_640 = min(tl_169_640, NULL_SLOT);
        RWTexture2D<float4> h_RWTexture2D_float4_169_640 = heap_RWTexture2D_float4(s_169_640);
        float4 _258 = h_RWTexture2D_float4_169_640[uint2(_240, _241)].xxxx;
        uint _262 = asuint(_258.x);
        uint _336;
        uint tl_202_4128 = table_lists.Load<uint>(((((_202 + 4128u) >> 5u) << 2u) >> 2u) * 4 + 0);
        bool cbp_202_4128 = (tl_202_4128 >> 31u) != 0u;
        uint cbo_202_4128 = cbp_202_4128 ? (tl_202_4128 << 4u) : 0u;
        uint cbs_202_4128 = min((cbp_202_4128 ? HEAP_VIEW_SLOT : tl_202_4128), NULL_SLOT);
        ByteAddressBuffer cb_202_4128 = heap_ByteAddressBuffer(cbs_202_4128);
        if (_257)
        {
            uint _18099;
            if (_201 != 1u)
            {
                _18099 = asuint(asfloat(cb_202_4128.Load<uint>((min((cbo_202_4128 + 32u), 2147483584u) >> 2u) * 4 + 0)));
            }
            else
            {
                _18099 = asuint(asfloat(cb_202_4128.Load<uint>((min((cbo_202_4128 + 16u), 2147483584u) >> 2u) * 4 + 0)));
            }
            _336 = _18099;
        }
        else
        {
            _336 = asuint(asfloat(cb_202_4128.Load<uint>((min(cbo_202_4128, 2147483584u) >> 2u) * 4 + 0)));
        }
        uint _409;
        if (_256)
        {
            _409 = asuint(asfloat(cb_202_4128.Load<uint>((min((cbo_202_4128 + 48u), 2147483584u) >> 2u) * 4 + 0)));
        }
        else
        {
            uint _18098;
            if (_201 != 1u)
            {
                _18098 = asuint(asfloat(cb_202_4128.Load<uint>((min((cbo_202_4128 + 80u), 2147483584u) >> 2u) * 4 + 0)));
            }
            else
            {
                _18098 = asuint(asfloat(cb_202_4128.Load<uint>((min((cbo_202_4128 + 64u), 2147483584u) >> 2u) * 4 + 0)));
            }
            _409 = _18098;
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
            uint _415 = (_201 << 4u) | 8u;
            uint _417 = (_201 + 3u) << 4u;
            precise float _465 = asfloat(cb_202_4128.Load<uint>((min((cbo_202_4128 + ((_415 + 4u) & 4294967292u)), 2147483584u) >> 2u) * 4 + 0)) * asfloat(cb_202_4128.Load<uint>((min((cbo_202_4128 + ((_417 + 4u) & 4294967292u)), 2147483584u) >> 2u) * 4 + 0));
            precise float _466 = asfloat(cb_202_4128.Load<uint>((min((cbo_202_4128 + (_415 & 4294967292u)), 2147483584u) >> 2u) * 4 + 0)) * asfloat(cb_202_4128.Load<uint>((min((cbo_202_4128 + (_417 & 4294967292u)), 2147483584u) >> 2u) * 4 + 0));
            uint _470 = (_201 + 32u) << 4u;
            uint _490 = uint(round(_465)) * _241;
            uint _491 = uint(round(_466)) * _240;
            uint _494 = 1013904223u + (_490 * 1664525u);
            uint _498 = 1013904223u + ((_494 + _491) * 1664525u);
            uint _501 = (_498 * 1664525u) + _494;
            uint _503 = (_501 >> 16u) ^ _501;
            uint _506 = ((_498 >> 16u) ^ _498) + (_503 * 1664525u);
            uint _508 = (_506 * 1664525u) + _503;
            _519 = (1u & (((_508 >> 16u) ^ _508) + asuint(asfloat(cb_202_4128.Load<uint>((min((cbo_202_4128 + ((_470 + 4u) & 4294967292u)), 2147483584u) >> 2u) * 4 + 0))))) + _490;
            _520 = (1u & (((_506 >> 16u) ^ _506) + asuint(asfloat(cb_202_4128.Load<uint>((min((cbo_202_4128 + (_470 & 4294967292u)), 2147483584u) >> 2u) * 4 + 0))))) + _491;
        }
        uint _16748;
        uint _16754;
        if (4294967295u != _262)
        {
            uint _524 = _262 >> 30u;
            uint _16747;
            uint _16753;
            if ((1u == (1u & (_262 >> 29u))) || (0u == (2u & _524)))
            {
                _16747 = 65535u;
                _16753 = 65535u;
            }
            else
            {
                uint _590 = min((cbo_202_4128 + 704u), 2147483584u) >> 2u;
                float4 _602 = asfloat(uint4(_591, cb_202_4128.Load<uint>((_590 + 1u) * 4 + 0), cb_202_4128.Load<uint>((_590 + 2u) * 4 + 0), cb_202_4128.Load<uint>((_590 + 3u) * 4 + 0)));
                bool _610 = _201 == 2u;
                precise float _614 = 0.5f + float(_519);
                precise float _618 = 0.00024420025874860584735870361328125f * float(4095u & _262);
                precise float _620 = 0.00024420025874860584735870361328125f * float((_262 >> 12u) & 4095u);
                bool _621 = _201 == 1u;
                bool _622 = 3u == _524;
                precise float _623 = _618 * 2.0f;
                precise float _625 = _623 + (-1.0f);
                precise float _627 = _620 * 2.0f;
                precise float _628 = _627 + (-1.0f);
                uint tl_169_192 = table_lists.Load<uint>(((((_169 + 192u) >> 5u) << 2u) >> 2u) * 4 + 0);
                uint s_169_192 = min(tl_169_192, NULL_SLOT);
                ByteAddressBuffer h_ByteAddressBuffer_169_192 = heap_ByteAddressBuffer(s_169_192);
                uint sh_169_192 = view_shifts.Load<uint>((min((min(tl_169_192, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0);
                uint _629 = 40u + sh_169_192;
                uint _638 = 44u + sh_169_192;
                uint _647 = 48u + sh_169_192;
                uint tl_169_320 = table_lists.Load<uint>(((((_169 + 320u) >> 5u) << 2u) >> 2u) * 4 + 0);
                uint s_169_320 = min(tl_169_320, NULL_SLOT);
                Texture2D<float4> h_Texture2D_float4_169_320 = heap_Texture2D_float4(s_169_320);
                float4 _655 = h_Texture2D_float4_169_320.Load(int3(uint2(_240, _241), 0u));
                float _657 = _655.x;
                uint _658 = asuint(_657);
                uint _659 = 76u + sh_169_192;
                uint _668 = 80u + sh_169_192;
                precise float _677 = 1.0f - abs(_625);
                uint _679 = 16u + sh_169_192;
                uint _687 = 20u + sh_169_192;
                uint _696 = 24u + sh_169_192;
                uint _705 = 28u + sh_169_192;
                uint _714 = 32u + sh_169_192;
                uint _722 = 36u + sh_169_192;
                precise float _731 = 0.5f + float(_520);
                precise float _733 = _677 - abs(_628);
                precise float _739 = (-0.0f) - _733;
                float _747 = clamp(max(_739, _739), 0.0f, 1.0f);
                precise float _751 = (-0.0f) - _747;
                uint _754 = _610 ? asuint(_602.w) : (_621 ? asuint(_602.z) : asuint(_602.y));
                precise float _755 = asfloat(h_ByteAddressBuffer_169_192.Load<uint>((((_668 < sh_169_192) ? 80u : _668) >> 2u) * 4 + 0)) * _614;
                precise float _756 = asfloat(h_ByteAddressBuffer_169_192.Load<uint>((((_659 < sh_169_192) ? 76u : _659) >> 2u) * 4 + 0)) * _731;
                precise float _757 = _625 + ((0.0f <= _625) ? _751 : _747);
                precise float _758 = _628 + ((0.0f <= _628) ? _751 : _747);
                uint _759 = 134217728u & _262;
                precise float _761 = _755 * (-2.0f);
                precise float _763 = _761 + 1.0f;
                precise float _764 = _756 * 2.0f;
                precise float _765 = _764 + (-1.0f);
                precise float _768 = _758 * _758;
                uint _769 = _754 & 255u;
                precise float _771 = asfloat(h_ByteAddressBuffer_169_192.Load<uint>((((_714 < sh_169_192) ? 32u : _714) >> 2u) * 4 + 0)) * _763;
                precise float _772 = asfloat(h_ByteAddressBuffer_169_192.Load<uint>((((_687 < sh_169_192) ? 20u : _687) >> 2u) * 4 + 0)) * _763;
                precise float _773 = asfloat(h_ByteAddressBuffer_169_192.Load<uint>((((_638 < sh_169_192) ? 44u : _638) >> 2u) * 4 + 0)) * _763;
                precise float _774 = _757 * _757;
                precise float _775 = _774 + _768;
                uint _777 = (_754 >> 8u) & 255u;
                precise float _778 = asfloat(h_ByteAddressBuffer_169_192.Load<uint>((((_705 < sh_169_192) ? 28u : _705) >> 2u) * 4 + 0)) * _765;
                precise float _779 = _778 + _771;
                precise float _780 = asfloat(h_ByteAddressBuffer_169_192.Load<uint>((((_679 < sh_169_192) ? 16u : _679) >> 2u) * 4 + 0)) * _765;
                precise float _781 = _780 + _772;
                precise float _782 = asfloat(h_ByteAddressBuffer_169_192.Load<uint>((((_629 < sh_169_192) ? 40u : _629) >> 2u) * 4 + 0)) * _765;
                precise float _783 = _782 + _773;
                precise float _784 = _733 * _733;
                precise float _785 = _784 + _775;
                precise float _786 = asfloat(h_ByteAddressBuffer_169_192.Load<uint>((((_722 < sh_169_192) ? 36u : _722) >> 2u) * 4 + 0)) + _779;
                precise float _787 = asfloat(h_ByteAddressBuffer_169_192.Load<uint>((((_696 < sh_169_192) ? 24u : _696) >> 2u) * 4 + 0)) + _781;
                precise float _788 = asfloat(h_ByteAddressBuffer_169_192.Load<uint>((((_647 < sh_169_192) ? 48u : _647) >> 2u) * 4 + 0)) + _783;
                float _792 = rsqrt(_785);
                precise float _793 = _786 * _786;
                bool _794 = 0u == (268435456u & _262);
                precise float _796 = _787 * _787;
                precise float _797 = _796 + _793;
                uint _800 = _610 ? 197u : 213u;
                precise float _801 = _758 * _792;
                precise float _802 = _788 * _788;
                precise float _803 = _802 + _797;
                precise float _804 = _733 * _792;
                precise float _805 = _757 * _792;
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
                precise float _828 = (-0.0f) - _804;
                precise float _829 = _828 * _822;
                precise float _830 = _829 + _819;
                uint _831 = asuint(_830);
                precise float _832 = (-0.0f) - _805;
                precise float _833 = _832 * _822;
                precise float _834 = _833 + _815;
                uint _835 = asuint(_834);
                precise float _836 = 0.0f * _826;
                precise float _837 = 0.0f * _830;
                precise float _838 = _788 * _657;
                precise float _839 = _787 * _657;
                precise float _840 = _786 * _657;
                precise float _841 = 0.0f * _834;
                precise float _842 = _837 + _838;
                precise float _843 = _841 + _839;
                precise float _844 = _836 + _840;
                precise float _845 = (-0.0f) - _838;
                precise float _846 = 0.0005000000237487256526947021484375f * _845;
                precise float _848 = _846 + _842;
                uint _849 = asuint(_848);
                precise float _850 = (-0.0f) - _839;
                precise float _851 = 0.0005000000237487256526947021484375f * _850;
                precise float _852 = _851 + _843;
                uint _853 = asuint(_852);
                precise float _854 = (-0.0f) - _840;
                precise float _855 = 0.0005000000237487256526947021484375f * _854;
                precise float _856 = _855 + _844;
                uint _857 = asuint(_856);
                bool _865 = _622 ? false : (_257 ? false : (!(0u == _759)));
                float _874 = float(_865 ? ((_777 < 1u) ? _777 : 1u) : _777);
                precise float _875 = 1.0f / spvUnpackHalf2x16((_754 >> 16u) & 65535u).x;
                precise float _876 = float(_865 ? ((_769 < 1u) ? _769 : 1u) : _769) - _874;
                precise float _877 = _657 * _875;
                precise float _879 = _876 * clamp(_877, 0.0f, 1.0f);
                precise float _880 = _879 + _874;
                uint _882 = uint(ceil(_880));
                uint _918;
                if ((1u == (1u & (_262 >> 27u))) ? (!(0u != _882)) : true)
                {
                    _918 = 0u;
                }
                else
                {
                    _918 = ((((1u << ((_201 & 31u) & 31u)) & asuint(asfloat(uint3(_591, _591, cb_202_4128.Load<uint>(((min((cbo_202_4128 + 608u), 2147483584u) >> 2u) + 2u) * 4 + 0))).z)) & 2147483647u) != 0u) ? 4294967295u : 0u;
                }
                uint _985;
                if (_256)
                {
                    _985 = asuint(asfloat(uint4(_591, _591, _591, cb_202_4128.Load<uint>(((min((cbo_202_4128 + 160u), 2147483584u) >> 2u) + 3u) * 4 + 0))).w);
                }
                else
                {
                    uint _18097;
                    if (_621)
                    {
                        _18097 = asuint(asfloat(cb_202_4128.Load<uint>((min((cbo_202_4128 + 368u), 2147483584u) >> 2u) * 4 + 0)));
                    }
                    else
                    {
                        _18097 = asuint(asfloat(uint3(_591, _591, cb_202_4128.Load<uint>(((min((cbo_202_4128 + 624u), 2147483584u) >> 2u) + 2u) * 4 + 0))).z);
                    }
                    _985 = _18097;
                }
                uint _1008 = asuint(asfloat(uint4(_591, _591, _591, cb_202_4128.Load<uint>(((min((cbo_202_4128 + 416u), 2147483584u) >> 2u) + 3u) * 4 + 0))).w);
                precise float _1014 = 0.0f + _856;
                uint _1015 = asuint(_1014);
                precise float _1016 = 0.0f + _852;
                uint _1017 = asuint(_1016);
                precise float _1018 = 0.0f + _848;
                uint _1019 = asuint(_1018);
                uint _1022 = (_1015 >> 23u) & 255u;
                bool _1027 = _1022 == 255u;
                bool _1028 = (_1015 & 8388607u) == 0u;
                uint _1036 = _1027 ? 9u : ((_1022 == 0u) ? (_1028 ? 6u : 7u) : 8u);
                uint _1045 = ((!_1028) && _1027) ? uint((_1015 & 4194304u) != 0u) : (((_1015 >> 31u) != 0u) ? (11u - _1036) : _1036);
                bool _1048 = ((3u >> _1045) & 1u) != 0u;
                uint _1050 = (_1017 >> 23u) & 255u;
                bool _1054 = _1050 == 255u;
                bool _1055 = (_1017 & 8388607u) == 0u;
                uint _1060 = _1054 ? 9u : ((_1050 == 0u) ? (_1055 ? 6u : 7u) : 8u);
                uint _1067 = ((!_1055) && _1054) ? uint((_1017 & 4194304u) != 0u) : (((_1017 >> 31u) != 0u) ? (11u - _1060) : _1060);
                bool _1070 = ((3u >> _1067) & 1u) != 0u;
                uint _1072 = (_1019 >> 23u) & 255u;
                bool _1076 = _1072 == 255u;
                bool _1077 = (_1019 & 8388607u) == 0u;
                uint _1082 = _1076 ? 9u : ((_1072 == 0u) ? (_1077 ? 6u : 7u) : 8u);
                uint _1089 = ((!_1077) && _1076) ? uint((_1019 & 4194304u) != 0u) : (((_1019 >> 31u) != 0u) ? (11u - _1082) : _1082);
                bool _1092 = ((3u >> _1089) & 1u) != 0u;
                uint _10067;
                uint _10068;
                uint _10069;
                uint _10070;
                uint _10071;
                uint _10072;
                uint _10073;
                uint _10074;
                uint _10075;
                uint _10076;
                uint _10077;
                uint _10078;
                uint _10079;
                uint _10080;
                uint _10081;
                uint _10082;
                uint _10083;
                uint _10084;
                uint _10085;
                bool _16726;
                uint _16940;
                uint _16955;
                uint _16970;
                uint _16985;
                uint _17000;
                uint _17015;
                uint _17030;
                uint _17045;
                uint _17060;
                uint _17075;
                uint _17090;
                uint _17105;
                uint _17120;
                uint _17135;
                uint _17150;
                uint _17165;
                uint _17180;
                uint _17195;
                uint _17212;
                uint _17229;
                uint _17246;
                uint _17263;
                uint _17280;
                uint _17297;
                uint _17314;
                uint _17331;
                uint _17348;
                uint _17365;
                uint _17382;
                uint _17399;
                uint _17416;
                uint _17433;
                uint _17450;
                uint _17467;
                uint _17484;
                uint _17501;
                bool _18110;
                bool _18134;
                bool _18151;
                // The committed primitive of the lane's site (1 on path A, 2 on path B), read at the join.
                uint rq12_prim = 0u;
                uint tl_202_576 = table_lists.Load<uint>(((((_202 + 576u) >> 5u) << 2u) >> 2u) * 4 + 0);
                uint s_202_576 = min(tl_202_576, NULL_SLOT);
                ByteAddressBuffer h_ByteAddressBuffer_202_576 = heap_ByteAddressBuffer(s_202_576);
                uint sh_202_576 = view_shifts.Load<uint>((min((min(tl_202_576, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0);
                if (_610)
                {
                    uint _16939;
                    uint _16954;
                    uint _16969;
                    uint _16984;
                    uint _16999;
                    uint _17014;
                    uint _17029;
                    uint _17044;
                    uint _17059;
                    uint _17074;
                    uint _17089;
                    uint _17104;
                    uint _17119;
                    uint _17134;
                    uint _17149;
                    uint _17164;
                    uint _17179;
                    uint _17194;
                    uint _17211;
                    uint _17228;
                    uint _17245;
                    uint _17262;
                    uint _17279;
                    uint _17296;
                    uint _17313;
                    uint _17330;
                    uint _17347;
                    uint _17364;
                    uint _17381;
                    uint _17398;
                    uint _17415;
                    uint _17432;
                    uint _17449;
                    uint _17466;
                    uint _17483;
                    uint _17500;
                    uint _17517;
                    uint _17533;
                    uint _17549;
                    uint _17565;
                    uint _17581;
                    uint _17597;
                    uint _17613;
                    uint _17629;
                    uint _17645;
                    uint _17661;
                    uint _17677;
                    uint _17693;
                    uint _17709;
                    uint _17725;
                    uint _17741;
                    uint _17757;
                    uint _17773;
                    uint _17789;
                    uint _17805;
                    bool _18109;
                    bool _18133;
                    bool _18150;
                    bool _18167;
                    if (_1048 || (_1070 || _1092))
                    {
                        _16939 = 0u;
                        _16954 = 31u;
                        _16969 = 4294967295u;
                        _16984 = _882;
                        _16999 = 0u;
                        _17014 = 4294967295u;
                        _17029 = 4294967295u;
                        _17044 = 0u;
                        _17059 = 4294967295u;
                        _17074 = 0u;
                        _17089 = 3212836864u;
                        _17104 = 0u;
                        _17119 = 0u;
                        _17134 = 0u;
                        _17149 = 0u;
                        _17164 = 0u;
                        _17179 = 0u;
                        _17194 = 0u;
                        _17211 = _591;
                        _17228 = _591;
                        _17245 = _591;
                        _17262 = _591;
                        _17279 = _591;
                        _17296 = _591;
                        _17313 = _591;
                        _17330 = _591;
                        _17347 = _591;
                        _17364 = _591;
                        _17381 = _591;
                        _17398 = _591;
                        _17415 = _591;
                        _17432 = _591;
                        _17449 = _591;
                        _17466 = _591;
                        _17483 = _591;
                        _17500 = _591;
                        _17517 = _591;
                        _17533 = _591;
                        _17549 = _591;
                        _17565 = _591;
                        _17581 = _591;
                        _17597 = _591;
                        _17613 = _591;
                        _17629 = _591;
                        _17645 = _591;
                        _17661 = _591;
                        _17677 = _591;
                        _17693 = _591;
                        _17709 = _591;
                        _17725 = _591;
                        _17741 = _591;
                        _17757 = _591;
                        _17773 = _591;
                        _17789 = _591;
                        _17805 = _591;
                        _18109 = false;
                        _18133 = true;
                        _18150 = false;
                        _18167 = false;
                    }
                    else
                    {
                        uint _16938;
                        uint _16953;
                        uint _16968;
                        uint _16983;
                        uint _16998;
                        uint _17013;
                        uint _17028;
                        uint _17043;
                        uint _17058;
                        uint _17073;
                        uint _17088;
                        uint _17103;
                        uint _17118;
                        uint _17133;
                        uint _17148;
                        uint _17163;
                        uint _17178;
                        uint _17193;
                        uint _17210;
                        uint _17227;
                        uint _17244;
                        uint _17261;
                        uint _17278;
                        uint _17295;
                        uint _17312;
                        uint _17329;
                        uint _17346;
                        uint _17363;
                        uint _17380;
                        uint _17397;
                        uint _17414;
                        uint _17431;
                        uint _17448;
                        uint _17465;
                        uint _17482;
                        uint _17499;
                        uint _17516;
                        uint _17532;
                        uint _17548;
                        uint _17564;
                        uint _17580;
                        uint _17596;
                        uint _17612;
                        uint _17628;
                        uint _17644;
                        uint _17660;
                        uint _17676;
                        uint _17692;
                        uint _17708;
                        uint _17724;
                        uint _17740;
                        uint _17756;
                        uint _17772;
                        uint _17788;
                        uint _17804;
                        bool _18108;
                        bool _18132;
                        bool _18149;
                        bool _18166;
                        if ((((516u >> _1045) & 1u) != 0u) || ((((516u >> _1067) & 1u) != 0u) || (((516u >> _1089) & 1u) != 0u)))
                        {
                            _16938 = 0u;
                            _16953 = 31u;
                            _16968 = 4294967295u;
                            _16983 = _882;
                            _16998 = 0u;
                            _17013 = 4294967295u;
                            _17028 = 4294967295u;
                            _17043 = 0u;
                            _17058 = 4294967295u;
                            _17073 = 0u;
                            _17088 = 3212836864u;
                            _17103 = 0u;
                            _17118 = 0u;
                            _17133 = 0u;
                            _17148 = 0u;
                            _17163 = 0u;
                            _17178 = 0u;
                            _17193 = 0u;
                            _17210 = _591;
                            _17227 = _591;
                            _17244 = _591;
                            _17261 = _591;
                            _17278 = _591;
                            _17295 = _591;
                            _17312 = _591;
                            _17329 = _591;
                            _17346 = _591;
                            _17363 = _591;
                            _17380 = _591;
                            _17397 = _591;
                            _17414 = _591;
                            _17431 = _591;
                            _17448 = _591;
                            _17465 = _591;
                            _17482 = _591;
                            _17499 = _591;
                            _17516 = _591;
                            _17532 = _591;
                            _17548 = _591;
                            _17564 = _591;
                            _17580 = _591;
                            _17596 = _591;
                            _17612 = _591;
                            _17628 = _591;
                            _17644 = _591;
                            _17660 = _591;
                            _17676 = _591;
                            _17692 = _591;
                            _17708 = _591;
                            _17724 = _591;
                            _17740 = _591;
                            _17756 = _591;
                            _17772 = _591;
                            _17788 = _591;
                            _17804 = _591;
                            _18108 = false;
                            _18132 = true;
                            _18149 = false;
                            _18166 = false;
                        }
                        else
                        {
                            uint _5541 = (_827 >> 23u) & 255u;
                            bool _5545 = _5541 == 255u;
                            bool _5546 = (_827 & 8388607u) == 0u;
                            uint _5551 = _5545 ? 9u : ((_5541 == 0u) ? (_5546 ? 6u : 7u) : 8u);
                            uint _5558 = ((!_5546) && _5545) ? uint((_827 & 4194304u) != 0u) : (((_827 >> 31u) != 0u) ? (11u - _5551) : _5551);
                            uint _5563 = (_835 >> 23u) & 255u;
                            bool _5567 = _5563 == 255u;
                            bool _5568 = (_835 & 8388607u) == 0u;
                            uint _5573 = _5567 ? 9u : ((_5563 == 0u) ? (_5568 ? 6u : 7u) : 8u);
                            uint _5580 = ((!_5568) && _5567) ? uint((_835 & 4194304u) != 0u) : (((_835 >> 31u) != 0u) ? (11u - _5573) : _5573);
                            uint _5585 = (_831 >> 23u) & 255u;
                            bool _5589 = _5585 == 255u;
                            bool _5590 = (_831 & 8388607u) == 0u;
                            uint _5595 = _5589 ? 9u : ((_5585 == 0u) ? (_5590 ? 6u : 7u) : 8u);
                            uint _5602 = ((!_5590) && _5589) ? uint((_831 & 4194304u) != 0u) : (((_831 >> 31u) != 0u) ? (11u - _5595) : _5595);
                            uint _16937;
                            uint _16952;
                            uint _16967;
                            uint _16982;
                            uint _16997;
                            uint _17012;
                            uint _17027;
                            uint _17042;
                            uint _17057;
                            uint _17072;
                            uint _17087;
                            uint _17102;
                            uint _17117;
                            uint _17132;
                            uint _17147;
                            uint _17162;
                            uint _17177;
                            uint _17192;
                            uint _17209;
                            uint _17226;
                            uint _17243;
                            uint _17260;
                            uint _17277;
                            uint _17294;
                            uint _17311;
                            uint _17328;
                            uint _17345;
                            uint _17362;
                            uint _17379;
                            uint _17396;
                            uint _17413;
                            uint _17430;
                            uint _17447;
                            uint _17464;
                            uint _17481;
                            uint _17498;
                            uint _17515;
                            uint _17531;
                            uint _17547;
                            uint _17563;
                            uint _17579;
                            uint _17595;
                            uint _17611;
                            uint _17627;
                            uint _17643;
                            uint _17659;
                            uint _17675;
                            uint _17691;
                            uint _17707;
                            uint _17723;
                            uint _17739;
                            uint _17755;
                            uint _17771;
                            uint _17787;
                            uint _17803;
                            bool _18107;
                            bool _18131;
                            bool _18148;
                            bool _18165;
                            if ((((3u >> _5558) & 1u) != 0u) || ((((3u >> _5580) & 1u) != 0u) || (((3u >> _5602) & 1u) != 0u)))
                            {
                                _16937 = 0u;
                                _16952 = 31u;
                                _16967 = 4294967295u;
                                _16982 = _882;
                                _16997 = 0u;
                                _17012 = 4294967295u;
                                _17027 = 4294967295u;
                                _17042 = 0u;
                                _17057 = 4294967295u;
                                _17072 = 0u;
                                _17087 = 3212836864u;
                                _17102 = 0u;
                                _17117 = 0u;
                                _17132 = 0u;
                                _17147 = 0u;
                                _17162 = 0u;
                                _17177 = 0u;
                                _17192 = 0u;
                                _17209 = _591;
                                _17226 = _591;
                                _17243 = _591;
                                _17260 = _591;
                                _17277 = _591;
                                _17294 = _591;
                                _17311 = _591;
                                _17328 = _591;
                                _17345 = _591;
                                _17362 = _591;
                                _17379 = _591;
                                _17396 = _591;
                                _17413 = _591;
                                _17430 = _591;
                                _17447 = _591;
                                _17464 = _591;
                                _17481 = _591;
                                _17498 = _591;
                                _17515 = _591;
                                _17531 = _591;
                                _17547 = _591;
                                _17563 = _591;
                                _17579 = _591;
                                _17595 = _591;
                                _17611 = _591;
                                _17627 = _591;
                                _17643 = _591;
                                _17659 = _591;
                                _17675 = _591;
                                _17691 = _591;
                                _17707 = _591;
                                _17723 = _591;
                                _17739 = _591;
                                _17755 = _591;
                                _17771 = _591;
                                _17787 = _591;
                                _17803 = _591;
                                _18107 = false;
                                _18131 = true;
                                _18148 = false;
                                _18165 = false;
                            }
                            else
                            {
                                uint _16936;
                                uint _16951;
                                uint _16966;
                                uint _16981;
                                uint _16996;
                                uint _17011;
                                uint _17026;
                                uint _17041;
                                uint _17056;
                                uint _17071;
                                uint _17086;
                                uint _17101;
                                uint _17116;
                                uint _17131;
                                uint _17146;
                                uint _17161;
                                uint _17176;
                                uint _17191;
                                uint _17208;
                                uint _17225;
                                uint _17242;
                                uint _17259;
                                uint _17276;
                                uint _17293;
                                uint _17310;
                                uint _17327;
                                uint _17344;
                                uint _17361;
                                uint _17378;
                                uint _17395;
                                uint _17412;
                                uint _17429;
                                uint _17446;
                                uint _17463;
                                uint _17480;
                                uint _17497;
                                uint _17514;
                                uint _17530;
                                uint _17546;
                                uint _17562;
                                uint _17578;
                                uint _17594;
                                uint _17610;
                                uint _17626;
                                uint _17642;
                                uint _17658;
                                uint _17674;
                                uint _17690;
                                uint _17706;
                                uint _17722;
                                uint _17738;
                                uint _17754;
                                uint _17770;
                                uint _17786;
                                uint _17802;
                                bool _18106;
                                bool _18130;
                                bool _18147;
                                bool _18164;
                                if ((((516u >> _5558) & 1u) != 0u) || ((((516u >> _5580) & 1u) != 0u) || (((516u >> _5602) & 1u) != 0u)))
                                {
                                    _16936 = 0u;
                                    _16951 = 31u;
                                    _16966 = 4294967295u;
                                    _16981 = _882;
                                    _16996 = 0u;
                                    _17011 = 4294967295u;
                                    _17026 = 4294967295u;
                                    _17041 = 0u;
                                    _17056 = 4294967295u;
                                    _17071 = 0u;
                                    _17086 = 3212836864u;
                                    _17101 = 0u;
                                    _17116 = 0u;
                                    _17131 = 0u;
                                    _17146 = 0u;
                                    _17161 = 0u;
                                    _17176 = 0u;
                                    _17191 = 0u;
                                    _17208 = _591;
                                    _17225 = _591;
                                    _17242 = _591;
                                    _17259 = _591;
                                    _17276 = _591;
                                    _17293 = _591;
                                    _17310 = _591;
                                    _17327 = _591;
                                    _17344 = _591;
                                    _17361 = _591;
                                    _17378 = _591;
                                    _17395 = _591;
                                    _17412 = _591;
                                    _17429 = _591;
                                    _17446 = _591;
                                    _17463 = _591;
                                    _17480 = _591;
                                    _17497 = _591;
                                    _17514 = _591;
                                    _17530 = _591;
                                    _17546 = _591;
                                    _17562 = _591;
                                    _17578 = _591;
                                    _17594 = _591;
                                    _17610 = _591;
                                    _17626 = _591;
                                    _17642 = _591;
                                    _17658 = _591;
                                    _17674 = _591;
                                    _17690 = _591;
                                    _17706 = _591;
                                    _17722 = _591;
                                    _17738 = _591;
                                    _17754 = _591;
                                    _17770 = _591;
                                    _17786 = _591;
                                    _17802 = _591;
                                    _18106 = false;
                                    _18130 = true;
                                    _18147 = false;
                                    _18164 = false;
                                }
                                else
                                {
                                    uint _5619 = _203 & 4294967040u;
                                    uint _5620 = _204 & 255u;
                                    uint _5621 = _5619 | 48u;
                                    precise float _5622 = _841 + _1016;
                                    uint _5623 = asuint(_5622);
                                    uint _5626 = (_5620 & 255u) << 16u;
                                    uint _5628 = min(((_5621 >> 16u) | _5626), 2097151u);
                                    uint _5631 = min((_5628 << 3u), 2147483584u) >> 2u;
                                    float2 _5638 = float2(0.0f, 0.0f);
                                    uint _5641 = asuint(_5638.x);
                                    uint _5651 = min((_205 + _5641), NULL_SLOT);
                                    uint _5660 = asuint(asfloat((1u)));
                                    precise float _5661 = _837 + _1018;
                                    uint _5662 = asuint(_5661);
                                    precise float _5663 = _836 + _1014;
                                    uint _5664 = asuint(_5663);
                                    uint _5678 = uint((uint64_t(_203) | (uint64_t(_204 & 65535u) << 32ull)) >> 8ull);
                                    uint _5679 = countbits((WaveGetLaneIndex() >= 32u) ? 4294967295u : ((1u << (WaveGetLaneIndex() & 31u)) - 1u)) << 2u;
                                    uint _5685;
                                    uint _6063;
                                    uint _5687;
                                    uint _5689;
                                    uint _5691;
                                    uint _5693;
                                    uint _5695;
                                    uint _5697;
                                    uint _5699;
                                    uint _5701;
                                    uint _5703;
                                    uint _5705;
                                    uint _5707;
                                    uint _5709;
                                    uint _5711;
                                    uint _5713;
                                    uint _5715;
                                    uint _5717;
                                    uint _5719;
                                    uint _5721;
                                    uint _5723;
                                    uint _5725;
                                    uint _5727;
                                    uint _5729;
                                    uint _5731;
                                    uint _5733;
                                    uint _5735;
                                    uint _5737;
                                    uint _5739;
                                    uint _5741;
                                    uint _5743;
                                    uint _5745;
                                    uint _5747;
                                    uint _5749;
                                    uint _5751;
                                    uint _5753;
                                    uint _5755;
                                    uint _5757;
                                    uint _5759;
                                    uint _5761;
                                    bool _16728;
                                    bool _18105;
                                    uint _5682 = 0u;
                                    uint _5684 = 0u;
                                    uint _5686 = 0u;
                                    uint _5688 = 1176256512u;
                                    uint _5690 = 0u;
                                    uint _5692 = 0u;
                                    uint _5694 = 1176256512u;
                                    uint _5696 = _5679;
                                    uint _5698 = 1176256512u;
                                    uint _5700 = 1176256512u;
                                    uint _5702 = 0u;
                                    uint _5704 = 0u;
                                    uint _5706 = 0u;
                                    uint _5708 = _5623;
                                    uint _5710 = _5664;
                                    uint _5712 = 0u;
                                    uint _5714 = 1176256512u;
                                    uint _5716 = 0u;
                                    uint _5718 = 0u;
                                    uint _5720 = 0u;
                                    uint _5722 = _5662;
                                    uint _5724 = _835;
                                    uint _5726 = 31u;
                                    uint _5728 = _827;
                                    uint _5730 = 0u;
                                    uint _5732 = 0u;
                                    uint _5734 = 0u;
                                    uint _5736 = 0u;
                                    uint _5738 = 0u;
                                    uint _5740 = _831;
                                    uint _5742 = _5660;
                                    uint _5744 = _5678;
                                    uint _5746 = 0u;
                                    uint _5748 = _5660;
                                    uint _5750 = 0u;
                                    uint _5752 = 4294967295u;
                                    uint _5754 = 4294967295u;
                                    uint _5756 = 4294967295u;
                                    uint _5758 = 0u;
                                    uint _5760 = 0u;
                                    bool _5762;
                                    // Site 1 (console E 0xB30, X 0x1D10): the walk as a host ray query of structure view 0 (t248).
                                    // Ray as the node test takes it at E: origin (_5623, _5664, _5662), direction (_835, _827, _831),
                                    // t max _5700, t min 0; mask _800 (0xC5: path A); back faces culled.
                                    // Non-opaque candidates run the console's body (from its record load to J) as it stands;
                                    // its structure reads are the candidate's fields.
                                    uint rq1_id = 0u;
                                    uint rq1_contrib = 0u;
                                    uint rq1_index = 0u;
                                    uint rq1_geom = 0u;
                                    uint rq1_prim = 0u;
                                    uint rq1_tri = RT_NONE;
                                    float3x4 rq1_o2w = (float3x4)0;
                                    bool rq1_hit = false;
                                    float rq1_t = 0.0f;
                                    float2 rq1_bary = float2(0.0f, 0.0f);
                                    bool rq1_front = false;
                                    // The pass count and the cap flag the stop in the loop below leaves (0 when the query runs no candidate).
                                    _5685 = 0u;
                                    _6063 = 0u;
                                    {
                                        float3 rq_o = float3(asfloat(_5623), asfloat(_5664), asfloat(_5662));
                                        float3 rq_d = float3(asfloat(_835), asfloat(_827), asfloat(_831));
                                        float rq_tmax = asfloat(_5700);
                                        if ((0.0f < rq_tmax) && !any(isnan(rq_o)) && !any(isnan(rq_d)))
                                        {
                                            RayDesc rq_ray = { rq_o, 0.0f, rq_d, rq_tmax };
                                            RayQuery<RAY_FLAG_CULL_BACK_FACING_TRIANGLES | RAY_FLAG_SKIP_PROCEDURAL_PRIMITIVES> rq;
                                            rq.TraceRayInline(scene0, RAY_FLAG_CULL_BACK_FACING_TRIANGLES | RAY_FLAG_SKIP_PROCEDURAL_PRIMITIVES, _800, rq_ray);
                                            while (rq.Proceed())
                                            {
                                                // The title's stop (console 0xCEC-0xD14): a pass a candidate; at the cap (cb +0x1AC, _1008 <= the
                                                // count) the cap flag is all ones and the query ends.
                                                _5685 += 1u;
                                                if (_1008 <= _5685)
                                                {
                                                    _6063 = 4294967295u;
                                                    rq.Abort();
                                                    break;
                                                }
                                                float _7461 = rq.CandidateTriangleRayT();
                                                uint _7462 = asuint(_7461);
                                                float _7482 = rq.CandidateTriangleBarycentrics().x;
                                                uint _7483 = asuint(_7482);
                                                float _7474 = rq.CandidateTriangleBarycentrics().y;
                                                uint _7475 = asuint(_7474);
                                                uint _7485 = rq.CandidateTriangleFrontFace() ? 254u : 255u;
                                                uint _6920 = 1u;
                                                uint _6921 = 1u;
                                                uint _7468 = 0u;  // walk state, not read
                                                uint rqc_id = rq.CandidateInstanceID();
                                                uint rqc_contrib = rq.CandidateInstanceContributionToHitGroupIndex();
                                                uint rqc_geom = rq.CandidateGeometryIndex();
                                                uint rqc_prim = rq.CandidatePrimitiveIndex();
                                                uint _17857;
                                                uint _17859;
                                                uint _17861;
                                                uint _17863;
                                                uint _17865;
                                                uint _17867;
                                                uint _17869;
                                                uint _17871;
                                                uint _17873;
                                                uint _17875;
                                                uint _17877;
                                                uint _17879;
                                                uint _17881;
                                                uint _17883;
                                                uint _17885;
                                                uint _17887;
                                                uint _17889;
                                                bool _7488 = 0u != _6920;
                                                uint64_t _7490 = uint64_t(_6921 >> 3u) << 6ull;
                                                uint _7491 = uint(_7490);
                                                uint _7494 = _7491 + _5619;
                                                uint _7498 = (_5620 + uint(_7490 >> 32ull)) + uint(_7494 < _7491);
                                                bool _7499 = 0u != _6921;
                                                uint _7500 = 52u | _7494;
                                                uint _7503 = (_7498 & 255u) << 16u;
                                                uint _7505 = min(((_7500 >> 16u) | _7503), 2097151u);
                                                uint _7508 = min((_7505 << 3u), 2147483584u) >> 2u;
                                                float2 _7515 = float2(0.0f, 0.0f);
                                                uint _7518 = asuint(_7515.x);
                                                uint _7528 = min((_205 + _7518), NULL_SLOT);
                                                uint _7535 = (rqc_contrib);
                                                uint _7537 = asuint(asfloat(_7535));
                                                bool _7540 = _7488 ? (!_7499) : true;
                                                uint _7634;
                                                uint _7635;
                                                uint _7636;
                                                if (_7540)
                                                {
                                                    _7634 = 0u;
                                                    _7635 = _5758;
                                                    _7636 = _5760;
                                                }
                                                else
                                                {
                                                    uint _7541 = 60u | _7494;
                                                    uint _7545 = min(((_7541 >> 16u) | _7503), 2097151u);
                                                    uint _7548 = min((_7545 << 3u), 2147483584u) >> 2u;
                                                    float2 _7555 = float2(0.0f, 0.0f);
                                                    uint _7558 = asuint(_7555.x);
                                                    uint _7568 = min((_205 + _7558), NULL_SLOT);
                                                    uint _7575 = (0u);
                                                    uint64_t _7579 = uint64_t(_6920 >> 3u) << 6ull;
                                                    uint _7580 = uint(_7579);
                                                    uint _7582 = uint(_7579 >> 32ull);
                                                    uint64_t _7584 = uint64_t(asuint(asfloat(_7575))) << 8ull;
                                                    uint _7585 = uint(_7584);
                                                    uint _7588 = _7585 + _7580;
                                                    uint _7595 = 48u | _7588;
                                                    uint _7600 = min(((_7595 >> 16u) | ((((uint(_7584 >> 32ull) + _7582) + uint(_7488 && (_7499 && (_7588 < _7585)))) & 255u) << 16u)), 2097151u);
                                                    uint _7603 = min((_7600 << 3u), 2147483584u) >> 2u;
                                                    float2 _7610 = float2(0.0f, 0.0f);
                                                    uint _7613 = asuint(_7610.x);
                                                    uint _7623 = min((_205 + _7613), NULL_SLOT);
                                                    _7634 = asuint(asfloat(((rqc_geom << 8u)))) >> 8u;
                                                    _7635 = _7580;
                                                    _7636 = _7582;
                                                }
                                                uint _7637 = _7634 + (16777215u & _7537);
                                                uint _7638 = _7637 * 116u;
                                                uint _7652 = _7638 + sh_202_576;
                                                uint _7662 = asuint(asfloat(h_ByteAddressBuffer_202_576.Load<uint>((min(((_7652 < sh_202_576) ? _7638 : _7652), 2147483584u) >> 2u) * 4 + 0)));
                                                bool _7664 = 0u == (4096u & _7662);
                                                uint _7900;
                                                uint _7901;
                                                uint _7902;
                                                uint _7903;
                                                uint _7904;
                                                uint _7905;
                                                uint _7906;
                                                uint _7907;
                                                uint _7908;
                                                if (_7664)
                                                {
                                                    uint _7665 = 2048u & _7662;
                                                    bool _7666 = 0u == _7665;
                                                    uint _7846;
                                                    uint _7847;
                                                    uint _7848;
                                                    uint _7849;
                                                    uint _7850;
                                                    if (_7666)
                                                    {
                                                        uint _7667 = 245760u & _7662;
                                                        bool _7668 = 0u == _7667;
                                                        uint _7716;
                                                        uint _7717;
                                                        uint _7718;
                                                        uint _7719;
                                                        uint _7720;
                                                        if (_7668)
                                                        {
                                                            bool _7674 = !(1u == (1u & (_7662 >> 9u)));
                                                            uint _7713;
                                                            uint _7714;
                                                            if ((_7461 < asfloat(_5698)) ? _7674 : true)
                                                            {
                                                                _7713 = _5726;
                                                                _7714 = _5698;
                                                            }
                                                            else
                                                            {
                                                                uint _7676 = 48u | _7494;
                                                                uint _7679 = min(((_7676 >> 16u) | _7503), 2097151u);
                                                                uint _7682 = min((_7679 << 3u), 2147483584u) >> 2u;
                                                                float2 _7689 = float2(0.0f, 0.0f);
                                                                uint _7692 = asuint(_7689.x);
                                                                uint _7702 = min((_205 + _7692), NULL_SLOT);
                                                                _7713 = 1023u & asuint(asfloat((rqc_id)));
                                                                _7714 = _7462;
                                                            }
                                                            _7716 = _5692;
                                                            _7717 = _7674 ? 4294967295u : 0u;
                                                            _7718 = _5694;
                                                            _7719 = _7713;
                                                            _7720 = _7714;
                                                        }
                                                        else
                                                        {
                                                            _7716 = _7662;
                                                            _7717 = _7637;
                                                            _7718 = _7667;
                                                            _7719 = _7635;
                                                            _7720 = _7636;
                                                        }
                                                        uint _17904;
                                                        uint _17905;
                                                        uint _17906;
                                                        uint _17907;
                                                        uint _17908;
                                                        if (_7668)
                                                        {
                                                            _17904 = _7716;
                                                            _17905 = _7717;
                                                            _17906 = _7718;
                                                            _17907 = _7719;
                                                            _17908 = _7720;
                                                        }
                                                        else
                                                        {
                                                            uint _7721 = 131072u & _7716;
                                                            uint _7723 = (_7721 << 14u) | _5692;
                                                            uint _7839;
                                                            uint _7840;
                                                            if (_7461 < asfloat(_5694))
                                                            {
                                                                uint _17909;
                                                                uint _17910;
                                                                if (0u == _7721)
                                                                {
                                                                    uint _7831;
                                                                    if (_7540)
                                                                    {
                                                                        _7831 = 4294967295u;
                                                                    }
                                                                    else
                                                                    {
                                                                        uint _7727 = 60u | _7494;
                                                                        uint _7728 = 7u & _6920;
                                                                        uint _7732 = min(((_7727 >> 16u) | _7503), 2097151u);
                                                                        uint _7735 = min((_7732 << 3u), 2147483584u) >> 2u;
                                                                        float2 _7742 = float2(0.0f, 0.0f);
                                                                        uint _7745 = asuint(_7742.x);
                                                                        uint _7755 = min((_205 + _7745), NULL_SLOT);
                                                                        uint _7762 = (0u);
                                                                        uint64_t _7769 = uint64_t(_6920 >> 3u) << 6ull;
                                                                        uint _7775 = (_7488 && (_7499 && (2u > _7728))) ? ((_7728 << 2u) + 52u) : 52u;
                                                                        uint _7776 = _7775 + uint(_7769);
                                                                        uint64_t _7783 = uint64_t(asuint(asfloat(_7762))) << 8ull;
                                                                        uint _7787 = _7776 + uint(_7783);
                                                                        uint _7798 = min(((_7787 >> 16u) | (((((uint(_7769 >> 32ull) + uint(_7488 && (_7499 && (_7776 < _7775)))) + uint(_7783 >> 32ull)) + uint(_7488 && (_7499 && (_7787 < _7776)))) & 255u) << 16u)), 2097151u);
                                                                        uint _7801 = min((_7798 << 3u), 2147483584u) >> 2u;
                                                                        float2 _7808 = float2(0.0f, 0.0f);
                                                                        uint _7811 = asuint(_7808.x);
                                                                        uint _7821 = min((_205 + _7811), NULL_SLOT);
                                                                        _7831 = asuint(asfloat((rqc_prim)));
                                                                    }
                                                                    _17909 = (((_7723 & 2147483648u) | _7717) | (2147450880u & (_7831 << 15u))) | 16384u;
                                                                    _17910 = _7462;
                                                                }
                                                                else
                                                                {
                                                                    _17909 = _7723;
                                                                    _17910 = _7462;
                                                                }
                                                                _7839 = _17909;
                                                                _7840 = _17910;
                                                            }
                                                            else
                                                            {
                                                                _7839 = _7723;
                                                                _7840 = _5694;
                                                            }
                                                            _17904 = _7839;
                                                            _17905 = 0u;
                                                            _17906 = _7840;
                                                            _17907 = _5726;
                                                            _17908 = _5698;
                                                        }
                                                        _7846 = _17904;
                                                        _7847 = _17905;
                                                        _7848 = _17906;
                                                        _7849 = _17907;
                                                        _7850 = _17908;
                                                    }
                                                    else
                                                    {
                                                        _7846 = _7662;
                                                        _7847 = _7637;
                                                        _7848 = _7665;
                                                        _7849 = _7635;
                                                        _7850 = _7636;
                                                    }
                                                    uint _17895;
                                                    uint _17896;
                                                    uint _17897;
                                                    uint _17898;
                                                    uint _17899;
                                                    uint _17900;
                                                    uint _17901;
                                                    uint _17902;
                                                    uint _17903;
                                                    if (_7666)
                                                    {
                                                        _17895 = _7846;
                                                        _17896 = _7848;
                                                        _17897 = _7850;
                                                        _17898 = _5712;
                                                        _17899 = _5714;
                                                        _17900 = _7849;
                                                        _17901 = _7847;
                                                        _17902 = _7849;
                                                        _17903 = _7850;
                                                    }
                                                    else
                                                    {
                                                        uint _7891;
                                                        uint _7892;
                                                        if (_7461 < asfloat(_5714))
                                                        {
                                                            uint _7853 = 48u | _7494;
                                                            uint _7856 = min(((_7853 >> 16u) | _7503), 2097151u);
                                                            uint _7859 = min((_7856 << 3u), 2147483584u) >> 2u;
                                                            float2 _7866 = float2(0.0f, 0.0f);
                                                            uint _7869 = asuint(_7866.x);
                                                            uint _7879 = min((_205 + _7869), NULL_SLOT);
                                                            _7891 = 1u + (1023u & asuint(asfloat((rqc_id))));
                                                            _7892 = _7462;
                                                        }
                                                        else
                                                        {
                                                            _7891 = _5712;
                                                            _7892 = _5714;
                                                        }
                                                        _17895 = _5692;
                                                        _17896 = _5694;
                                                        _17897 = _5698;
                                                        _17898 = _7891;
                                                        _17899 = _7892;
                                                        _17900 = _5726;
                                                        _17901 = 0u;
                                                        _17902 = _5726;
                                                        _17903 = _5698;
                                                    }
                                                    _7900 = _17895;
                                                    _7901 = _17896;
                                                    _7902 = _17897;
                                                    _7903 = _17898;
                                                    _7904 = _17899;
                                                    _7905 = _17900;
                                                    _7906 = _17901;
                                                    _7907 = _17902;
                                                    _7908 = _17903;
                                                }
                                                else
                                                {
                                                    _7900 = _5692;
                                                    _7901 = _5694;
                                                    _7902 = _5698;
                                                    _7903 = _5712;
                                                    _7904 = _5714;
                                                    _7905 = _5726;
                                                    _7906 = _7637;
                                                    _7907 = _7635;
                                                    _7908 = _7636;
                                                }
                                                bool _7909 = !_7664;
                                                uint _7912 = _5688 | _7462;
                                                uint _7919 = _7909 ? 0u : _7906;
                                                bool _7920 = 4294967295u == _918;
                                                bool _7921 = 4294967295u == _7919;
                                                uint _8864;
                                                uint _8865;
                                                uint _8866;
                                                uint _8867;
                                                if (_7920 ? (!_7921) : true)
                                                {
                                                    _8864 = _5690;
                                                    _8865 = _7919;
                                                    _8866 = _7907;
                                                    _8867 = _7908;
                                                }
                                                else
                                                {
                                                    uint _17891;
                                                    uint _17892;
                                                    uint _17893;
                                                    uint _17894;
                                                    if (_5690 < _882)
                                                    {
                                                        uint _7925 = 48u | _7494;
                                                        uint _7928 = min(((_7925 >> 16u) | _7503), 2097151u);
                                                        uint _7931 = min((_7928 << 3u), 2147483584u) >> 2u;
                                                        float2 _7938 = float2(0.0f, 0.0f);
                                                        uint _7941 = asuint(_7938.x);
                                                        uint _7951 = min((_205 + _7941), NULL_SLOT);
                                                        uint _8852;
                                                        uint _8853;
                                                        uint _8854;
                                                        uint _8855;
                                                        if (1u == (1u & (asuint(asfloat((rqc_id))) >> 23u)))
                                                        {
                                                            uint _8062;
                                                            if (_7540)
                                                            {
                                                                _8062 = 0u;
                                                            }
                                                            else
                                                            {
                                                                uint _7967 = 60u | _7494;
                                                                uint _7971 = min(((_7967 >> 16u) | _7503), 2097151u);
                                                                uint _7974 = min((_7971 << 3u), 2147483584u) >> 2u;
                                                                float2 _7981 = float2(0.0f, 0.0f);
                                                                uint _7984 = asuint(_7981.x);
                                                                uint _7994 = min((_205 + _7984), NULL_SLOT);
                                                                uint _8001 = (0u);
                                                                uint64_t _8005 = uint64_t(_6920 >> 3u) << 6ull;
                                                                uint64_t _8010 = uint64_t(asuint(asfloat(_8001))) << 8ull;
                                                                uint _8011 = uint(_8010);
                                                                uint _8014 = _8011 + uint(_8005);
                                                                uint _8023 = 48u | _8014;
                                                                uint _8028 = min(((_8023 >> 16u) | ((((uint(_8010 >> 32ull) + uint(_8005 >> 32ull)) + uint(_7488 && (_7499 && (_7920 && (_7921 && (_8014 < _8011)))))) & 255u) << 16u)), 2097151u);
                                                                uint _8031 = min((_8028 << 3u), 2147483584u) >> 2u;
                                                                float2 _8038 = float2(0.0f, 0.0f);
                                                                uint _8041 = asuint(_8038.x);
                                                                uint _8051 = min((_205 + _8041), NULL_SLOT);
                                                                _8062 = asuint(asfloat(((rqc_geom << 8u)))) >> 8u;
                                                            }
                                                            uint _8064 = (_8062 + (16383u & _7537)) * 116u;
                                                            uint _8078 = _8064 + sh_202_576;
                                                            uint _8089 = _8064 + 4u;
                                                            uint _8090 = _8089 + sh_202_576;
                                                            uint _8099 = _8064 + 12u;
                                                            uint _8100 = _8099 + sh_202_576;
                                                            uint _8109 = _8064 + 16u;
                                                            uint _8110 = _8109 + sh_202_576;
                                                            uint _8119 = _8064 + 68u;
                                                            uint _8120 = _8119 + sh_202_576;
                                                            uint _8124 = ((_8120 < sh_202_576) ? _8119 : _8120) >> 2u;
                                                            float4 _8137 = asfloat(uint4(h_ByteAddressBuffer_202_576.Load<uint>(_8124 * 4 + 0), h_ByteAddressBuffer_202_576.Load<uint>((_8124 + 1u) * 4 + 0), h_ByteAddressBuffer_202_576.Load<uint>((_8124 + 2u) * 4 + 0), h_ByteAddressBuffer_202_576.Load<uint>((_8124 + 3u) * 4 + 0)));
                                                            float _8141 = _8137.w;
                                                            uint _8142 = asuint(_8141);
                                                            uint _8253;
                                                            if (_7540)
                                                            {
                                                                _8253 = 4294967295u;
                                                            }
                                                            else
                                                            {
                                                                uint _8143 = 60u | _7494;
                                                                uint _8147 = min(((_8143 >> 16u) | _7503), 2097151u);
                                                                uint _8150 = min((_8147 << 3u), 2147483584u) >> 2u;
                                                                float2 _8157 = float2(0.0f, 0.0f);
                                                                uint _8160 = asuint(_8157.x);
                                                                uint _8170 = min((_205 + _8160), NULL_SLOT);
                                                                uint _8177 = (0u);
                                                                uint _8180 = 7u & _6920;
                                                                uint64_t _8182 = uint64_t(_6920 >> 3u) << 6ull;
                                                                uint _8193 = (_7488 && (_7499 && (_7920 && (_7921 && (2u > _8180))))) ? ((_8180 << 2u) + 52u) : 52u;
                                                                uint _8194 = _8193 + uint(_8182);
                                                                uint64_t _8203 = uint64_t(asuint(asfloat(_8177))) << 8ull;
                                                                uint _8207 = _8194 + uint(_8203);
                                                                uint _8220 = min(((_8207 >> 16u) | (((((uint(_8182 >> 32ull) + uint(_7488 && (_7499 && (_7920 && (_7921 && (_8194 < _8193)))))) + uint(_8203 >> 32ull)) + uint(_7488 && (_7499 && (_7920 && (_7921 && (_8207 < _8194)))))) & 255u) << 16u)), 2097151u);
                                                                uint _8223 = min((_8220 << 3u), 2147483584u) >> 2u;
                                                                float2 _8230 = float2(0.0f, 0.0f);
                                                                uint _8233 = asuint(_8230.x);
                                                                uint _8243 = min((_205 + _8233), NULL_SLOT);
                                                                _8253 = asuint(asfloat((rqc_prim)));
                                                            }
                                                            precise float _8254 = 1.0f - _7482;
                                                            precise float _8256 = _8254 - _7474;
                                                            uint _8258 = min(((asuint(asfloat(h_ByteAddressBuffer_202_576.Load<uint>((((_8100 < sh_202_576) ? _8099 : _8100) >> 2u) * 4 + 0))) << 5u) >> 5u), TITLE_LIMIT);
                                                            uint _8259 = _8258;
                                                            uint _8263 = min((min(_8258, 2097151u) << 2u), 2147483584u);
                                                            uint _8270 = min(asuint(asfloat(view_shifts.Load<uint>((_8263 >> 2u) * 4 + 0))), 2147483584u) >> 2u;
                                                            float2 _8277 = asfloat(uint2(heap_ByteAddressBuffer(NonUniformResourceIndex(_8259)).Load<uint>(_8270 * 4 + 0), heap_ByteAddressBuffer(NonUniformResourceIndex(_8259)).Load<uint>((_8270 + 1u) * 4 + 0)));
                                                            uint _8285 = (((asuint(_8277.x) << 4u) & 2097136u) | 12u);
                                                            uint _8287 = (_8253 << 2u) + _8285;
                                                            uint _8292 = asuint(asfloat(view_shifts.Load<uint>((_8263 >> 2u) * 4 + 0)));
                                                            uint _8293 = _8287 + _8292;
                                                            uint _8301 = asuint(asfloat(heap_ByteAddressBuffer(NonUniformResourceIndex(_8259)).Load<uint>((min(((_8293 < _8292) ? _8287 : _8293), 2147483584u) >> 2u) * 4 + 0)));
                                                            uint _8308 = asuint(asfloat(view_shifts.Load<uint>((_8263 >> 2u) * 4 + 0)));
                                                            uint _8309 = 12u + (32752u & (_8301 >> 17u));
                                                            uint _8310 = _8309 + _8308;
                                                            uint _8314 = ((_8310 < _8308) ? _8309 : _8310) >> 2u;
                                                            float2 _8321 = asfloat(uint2(heap_ByteAddressBuffer(NonUniformResourceIndex(_8259)).Load<uint>(_8314 * 4 + 0), heap_ByteAddressBuffer(NonUniformResourceIndex(_8259)).Load<uint>((_8314 + 1u) * 4 + 0)));
                                                            uint _8333 = (_8285 + (asuint(_8277.y) << 2u)) + ((((asuint(_8321.x) << 2u) & 65536u) | (65535u & asuint(_8321.y))) << 1u);
                                                            uint _8336 = _8333 + (254u & (_8301 << 1u));
                                                            uint _8337 = 2147483644u & _8336;
                                                            uint _8342 = asuint(asfloat(view_shifts.Load<uint>((_8263 >> 2u) * 4 + 0)));
                                                            uint _8343 = _8337 + _8342;
                                                            uint _8351 = asuint(asfloat(heap_ByteAddressBuffer(NonUniformResourceIndex(_8259)).Load<uint>((min(((_8343 < _8342) ? _8337 : _8343), 2147483584u) >> 2u) * 4 + 0)));
                                                            uint _8359 = _8333 + (254u & (_8301 >> 6u));
                                                            uint _8362 = (_7920 && (_7921 && (1u == (1u & (_8336 >> 1u))))) ? (_8351 >> 16u) : (65535u & _8351);
                                                            uint _8363 = 2147483644u & _8359;
                                                            uint _8368 = asuint(asfloat(view_shifts.Load<uint>((_8263 >> 2u) * 4 + 0)));
                                                            uint _8369 = _8363 + _8368;
                                                            uint _8377 = asuint(asfloat(heap_ByteAddressBuffer(NonUniformResourceIndex(_8259)).Load<uint>((min(((_8369 < _8368) ? _8363 : _8369), 2147483584u) >> 2u) * 4 + 0)));
                                                            uint _8384 = _8333 + (254u & (_8301 >> 13u));
                                                            uint _8386 = 2147483644u & _8384;
                                                            uint _8394 = asuint(asfloat(view_shifts.Load<uint>((_8263 >> 2u) * 4 + 0)));
                                                            uint _8395 = _8386 + _8394;
                                                            uint _8403 = asuint(asfloat(heap_ByteAddressBuffer(NonUniformResourceIndex(_8259)).Load<uint>((min(((_8395 < _8394) ? _8386 : _8395), 2147483584u) >> 2u) * 4 + 0)));
                                                            uint _8408 = (asuint(asfloat(h_ByteAddressBuffer_202_576.Load<uint>((((_8110 < sh_202_576) ? _8109 : _8110) >> 2u) * 4 + 0))) << 5u);
                                                            uint _8411 = min((_8408 >> 5u), TITLE_LIMIT);
                                                            uint _8412 = _8411;
                                                            uint _8416 = min((min(_8411, 2097151u) << 2u), 2147483584u);
                                                            uint _8421 = asuint(asfloat(view_shifts.Load<uint>((_8416 >> 2u) * 4 + 0)));
                                                            uint _8422 = 12u + _8421;
                                                            uint _8430 = asuint(asfloat(heap_ByteAddressBuffer(NonUniformResourceIndex(_8412)).Load<uint>((((_8422 < _8421) ? 12u : _8422) >> 2u) * 4 + 0)));
                                                            uint _8434 = (_8430 >> 3u);
                                                            uint _8435 = (_8430 >> 7u);
                                                            uint _8439 = (15u & _8430);
                                                            uint _8442 = (_7920 && (_7921 && (1u == (1u & (_8384 >> 1u))))) ? (_8403 >> 16u) : (65535u & _8403);
                                                            uint _8445 = 33554428u & _8435;
                                                            bool _8447 = _7920 && (_7921 && (1u == (1u & (asuint(asfloat(h_ByteAddressBuffer_202_576.Load<uint>((((_8090 < sh_202_576) ? _8089 : _8090) >> 2u) * 4 + 0))) >> 6u))));
                                                            bool _8450 = _8439 == 2u;
                                                            uint _8454 = ((60u & _8434) << 8u) >> 8u;
                                                            uint _8456 = ((((_8447 ? _8442 : _8362) << 8u) >> 8u) * _8454) + _8445;
                                                            uint _8478;
                                                            uint _8479;
                                                            if (_8450)
                                                            {
                                                                uint _8461 = asuint(asfloat(view_shifts.Load<uint>((_8416 >> 2u) * 4 + 0)));
                                                                uint _8462 = _8456 + _8461;
                                                                uint _8466 = ((_8462 < _8461) ? _8456 : _8462) >> 2u;
                                                                float2 _8473 = asfloat(uint2(heap_ByteAddressBuffer(NonUniformResourceIndex(_8412)).Load<uint>(_8466 * 4 + 0), heap_ByteAddressBuffer(NonUniformResourceIndex(_8412)).Load<uint>((_8466 + 1u) * 4 + 0)));
                                                                _8478 = asuint(_8473.x);
                                                                _8479 = asuint(_8473.y);
                                                            }
                                                            else
                                                            {
                                                                _8478 = _8456;
                                                                _8479 = _8442;
                                                            }
                                                            uint _8520;
                                                            uint _8521;
                                                            uint _8522;
                                                            if (_8450)
                                                            {
                                                                _8520 = _8478;
                                                                _8521 = _8479;
                                                                _8522 = _8362;
                                                            }
                                                            else
                                                            {
                                                                uint _8484 = asuint(asfloat(view_shifts.Load<uint>((_8416 >> 2u) * 4 + 0)));
                                                                uint _8485 = _8478 + _8484;
                                                                uint _8493 = asuint(asfloat(heap_ByteAddressBuffer(NonUniformResourceIndex(_8412)).Load<uint>((min(((_8485 < _8484) ? _8478 : _8485), 2147483584u) >> 2u) * 4 + 0)));
                                                                precise float _8498 = float(int(uint(int((_8493 & 65535u) << 16u) >> int(16u)))) / 32767.0f;
                                                                precise float _8505 = float(int(uint(int(((_8493 >> 16u) & 65535u) << 16u) >> int(16u)))) / 32767.0f;
                                                                uint _8507 = 124u + _8484;
                                                                float _8514 = asfloat(heap_ByteAddressBuffer(NonUniformResourceIndex(_8412)).Load<uint>((((_8507 < _8484) ? 124u : _8507) >> 2u) * 4 + 0));
                                                                precise float _8516 = _8514 * max(_8498, -1.0f);
                                                                precise float _8518 = _8514 * max(_8505, -1.0f);
                                                                _8520 = asuint(_8516);
                                                                _8521 = asuint(_8518);
                                                                _8522 = asuint(_8514);
                                                            }
                                                            uint _8526 = (_8454 * ((((_7920 && (_7921 && (1u == (1u & (_8359 >> 1u))))) ? (_8377 >> 16u) : (65535u & _8377)) << 8u) >> 8u)) + _8445;
                                                            uint _8548;
                                                            uint _8549;
                                                            if (_8450)
                                                            {
                                                                uint _8531 = asuint(asfloat(view_shifts.Load<uint>((_8416 >> 2u) * 4 + 0)));
                                                                uint _8532 = _8526 + _8531;
                                                                uint _8536 = ((_8532 < _8531) ? _8526 : _8532) >> 2u;
                                                                float2 _8543 = asfloat(uint2(heap_ByteAddressBuffer(NonUniformResourceIndex(_8412)).Load<uint>(_8536 * 4 + 0), heap_ByteAddressBuffer(NonUniformResourceIndex(_8412)).Load<uint>((_8536 + 1u) * 4 + 0)));
                                                                _8548 = asuint(_8543.x);
                                                                _8549 = asuint(_8543.y);
                                                            }
                                                            else
                                                            {
                                                                _8548 = _8522;
                                                                _8549 = _8445;
                                                            }
                                                            uint _8590;
                                                            uint _8591;
                                                            uint _8592;
                                                            if (_8450)
                                                            {
                                                                _8590 = _8526;
                                                                _8591 = _8548;
                                                                _8592 = _8549;
                                                            }
                                                            else
                                                            {
                                                                uint _8554 = asuint(asfloat(view_shifts.Load<uint>((_8416 >> 2u) * 4 + 0)));
                                                                uint _8555 = _8526 + _8554;
                                                                uint _8563 = asuint(asfloat(heap_ByteAddressBuffer(NonUniformResourceIndex(_8412)).Load<uint>((((_8555 < _8554) ? _8526 : _8555) >> 2u) * 4 + 0)));
                                                                precise float _8568 = float(int(uint(int((_8563 & 65535u) << 16u) >> int(16u)))) / 32767.0f;
                                                                precise float _8575 = float(int(uint(int(((_8563 >> 16u) & 65535u) << 16u) >> int(16u)))) / 32767.0f;
                                                                uint _8577 = 124u + _8554;
                                                                float _8584 = asfloat(heap_ByteAddressBuffer(NonUniformResourceIndex(_8412)).Load<uint>((((_8577 < _8554) ? 124u : _8577) >> 2u) * 4 + 0));
                                                                precise float _8586 = _8584 * max(_8568, -1.0f);
                                                                precise float _8588 = _8584 * max(_8575, -1.0f);
                                                                _8590 = asuint(_8584);
                                                                _8591 = asuint(_8586);
                                                                _8592 = asuint(_8588);
                                                            }
                                                            uint _8596 = (_8454 * (((_8447 ? _8362 : _8442) << 8u) >> 8u)) + _8445;
                                                            uint _8618;
                                                            uint _8619;
                                                            if (_8450)
                                                            {
                                                                uint _8601 = asuint(asfloat(view_shifts.Load<uint>((_8416 >> 2u) * 4 + 0)));
                                                                uint _8602 = _8596 + _8601;
                                                                uint _8606 = ((_8602 < _8601) ? _8596 : _8602) >> 2u;
                                                                float2 _8613 = asfloat(uint2(heap_ByteAddressBuffer(NonUniformResourceIndex(_8412)).Load<uint>(_8606 * 4 + 0), heap_ByteAddressBuffer(NonUniformResourceIndex(_8412)).Load<uint>((_8606 + 1u) * 4 + 0)));
                                                                _8618 = asuint(_8613.x);
                                                                _8619 = asuint(_8613.y);
                                                            }
                                                            else
                                                            {
                                                                _8618 = _8596;
                                                                _8619 = _8590;
                                                            }
                                                            uint _8659;
                                                            uint _8660;
                                                            if (_8450)
                                                            {
                                                                _8659 = _8618;
                                                                _8660 = _8619;
                                                            }
                                                            else
                                                            {
                                                                uint _8624 = asuint(asfloat(view_shifts.Load<uint>((_8416 >> 2u) * 4 + 0)));
                                                                uint _8625 = _8618 + _8624;
                                                                uint _8633 = asuint(asfloat(heap_ByteAddressBuffer(NonUniformResourceIndex(_8412)).Load<uint>((min(((_8625 < _8624) ? _8618 : _8625), 2147483584u) >> 2u) * 4 + 0)));
                                                                precise float _8638 = float(int(uint(int((_8633 & 65535u) << 16u) >> int(16u)))) / 32767.0f;
                                                                precise float _8645 = float(int(uint(int(((_8633 >> 16u) & 65535u) << 16u) >> int(16u)))) / 32767.0f;
                                                                uint _8647 = 124u + _8624;
                                                                float _8654 = asfloat(heap_ByteAddressBuffer(NonUniformResourceIndex(_8412)).Load<uint>((((_8647 < _8624) ? 124u : _8647) >> 2u) * 4 + 0));
                                                                precise float _8655 = _8654 * max(_8638, -1.0f);
                                                                precise float _8657 = _8654 * max(_8645, -1.0f);
                                                                _8659 = asuint(_8655);
                                                                _8660 = asuint(_8657);
                                                            }
                                                            uint _8661 = _8064 + 52u;
                                                            uint _8675 = _8661 + sh_202_576;
                                                            precise float _8686 = _5663 * _5663;
                                                            precise float _8688 = _7482 * asfloat(_8591);
                                                            precise float _8690 = _7482 * asfloat(_8592);
                                                            precise float _8691 = _5622 * _5622;
                                                            precise float _8692 = _8691 + _8686;
                                                            precise float _8694 = _8256 * asfloat(_8520);
                                                            precise float _8695 = _8694 + _8688;
                                                            precise float _8697 = _8256 * asfloat(_8521);
                                                            precise float _8698 = _8697 + _8690;
                                                            precise float _8700 = 0.0f + asfloat(_985);
                                                            precise float _8701 = _5661 * _5661;
                                                            precise float _8702 = _8701 + _8692;
                                                            precise float _8704 = _7474 * asfloat(_8659);
                                                            precise float _8705 = _8704 + _8695;
                                                            precise float _8707 = _7474 * asfloat(_8660);
                                                            precise float _8708 = _8707 + _8698;
                                                            precise float _8710 = _8137.x * _8705;
                                                            precise float _8711 = _8710 + _8137.z;
                                                            precise float _8712 = _8137.y * _8708;
                                                            precise float _8713 = _8712 + _8141;
                                                            precise float _8714 = sqrt(_8702) * 0.0f;
                                                            precise float _8715 = _8714 + 0.0f;
                                                            precise float _8716 = _8700 * _7461;
                                                            precise float _8717 = _8716 + _8715;
                                                            uint _8718 = asuint(asfloat(h_ByteAddressBuffer_202_576.Load<uint>((((_8675 < sh_202_576) ? _8661 : _8675) >> 2u) * 4 + 0))) << 5u;
                                                            uint _8722;
                                                            // The lane's own texture (on the console a waterfall loop over the wave's textures).
                                                            {
                                                                uint _8723 = _8718;
                                                                uint _8730_dummy_parameter;
                                                                uint2 _8730 = spvTextureSize(heap_Texture2D_float4(NonUniformResourceIndex((min((_8723 >> 5u), TITLE_LIMIT)))), 0u, _8730_dummy_parameter);
                                                                uint _8733 = _8730.x - 1u;
                                                                _8722 = ((_8733 << 30u) >> 30u) | ((((_8733 >> 2u) & 16383u) | ((_8730.y - 1u) << 14u)) << 2u);
                                                            }
                                                            uint _8767;
                                                            // The lane's own texture (on the console a waterfall loop over the wave's textures).
                                                            {
                                                                uint _8750 = _8718;
                                                                uint _8757_dummy_parameter;
                                                                uint2 _8757 = spvTextureSize(heap_Texture2D_float4(NonUniformResourceIndex((min((_8750 >> 5u), TITLE_LIMIT)))), 0u, _8757_dummy_parameter);
                                                                _8767 = (((((_8757.x - 1u) >> 2u) & 16383u) | ((_8757.y - 1u) << 14u)) >> 14u) & 65535u;
                                                            }
                                                            uint _8785;
                                                            // The lane's own texture (on the console a waterfall loop over the wave's textures).
                                                            {
                                                                uint _8773 = _8718;
                                                                uint _8780;
                                                                spvTextureSize(heap_Texture2D_float4(NonUniformResourceIndex((min((_8773 >> 5u), TITLE_LIMIT)))), 0u, _8780);
                                                                _8785 = ((2415923116u | ((_8780 - 1u) << 16u)) >> 12u) & 15u;
                                                            }
                                                            uint _8788 = _8785 & 31u;
                                                            precise float _8791 = _8717 + _8717;
                                                            float _8793 = float(int((_8767 + 1u) >> _8788));
                                                            float _8795 = float(int((((_8722 << 16u) >> 16u) + 1u) >> _8788));
                                                            precise float _8806 = 7.0f + log2(_8791);
                                                            float _8811 = max(0.0f, _8806);
                                                            uint _8812 = asuint(_8811);
                                                            precise float _8813 = (-1.0f) + log2(min(_8795, _8793));
                                                            precise float _8814 = (-5.0f) + _8813;
                                                            float _8819 = max(0.0f, _8814);
                                                            bool _8829 = _7920 && (_7921 && (3u == (7u & asuint(asfloat(h_ByteAddressBuffer_202_576.Load<uint>((((_8078 < sh_202_576) ? _8064 : _8078) >> 2u) * 4 + 0))))));
                                                            float4 _8840 = heap_Texture2D_float4(NonUniformResourceIndex((min((_8718 >> 5u), TITLE_LIMIT)))).SampleLevel(_68, float2(_8711, _8713), asfloat(_8829 ? 1077936128u : asuint(min(_8811, _8819))));
                                                            float _8842 = _8840.w;
                                                            bool _8849 = _7920 && (_7921 && (0.100000001490116119384765625f <= _8842));
                                                            _8852 = _8849 ? _5690 : ((_8829 ? _882 : 1u) + _5690);
                                                            _8853 = uint(_8849);
                                                            _8854 = asuint(_8842);
                                                            _8855 = _8812;
                                                        }
                                                        else
                                                        {
                                                            _8852 = _5690;
                                                            _8853 = uint(_7920 && _7921);
                                                            _8854 = _7498;
                                                            _8855 = _7908;
                                                        }
                                                        _17891 = _8852;
                                                        _17892 = (_7920 && (_7921 && (0u != _8853))) ? 4294967295u : 0u;
                                                        _17893 = _8854;
                                                        _17894 = _8855;
                                                    }
                                                    else
                                                    {
                                                        _17891 = _5690;
                                                        _17892 = 4294967295u;
                                                        _17893 = _7907;
                                                        _17894 = _7908;
                                                    }
                                                    _8864 = _17891;
                                                    _8865 = _17892;
                                                    _8866 = _17893;
                                                    _8867 = _17894;
                                                }
                                                bool _8868 = 4294967295u == _8865;
                                                _17857 = _7909 ? asuint(((_7912 & 2147483647u) == 0u) ? asfloat(_7912) : min(asfloat(_5688), _7461)) : _5688;
                                                _17859 = _8864;
                                                _17861 = _7900;
                                                _17863 = _7901;
                                                _17865 = _7902;
                                                _17867 = _8868 ? _7462 : _5700;
                                                _17869 = _8868 ? _7483 : _5702;
                                                _17871 = _8868 ? _7475 : _5704;
                                                _17873 = _7903;
                                                _17875 = _7904;
                                                _17877 = _8868 ? _7485 : _5716;
                                                _17879 = _8868 ? _6920 : _5718;
                                                _17881 = _8868 ? _6921 : _5720;
                                                _17883 = _7905;
                                                _17885 = _7468;
                                                _17887 = _8866;
                                                _17889 = _8867;
                                                _5688 = _17857;
                                                _5690 = _17859;
                                                _5692 = _17861;
                                                _5694 = _17863;
                                                _5698 = _17865;
                                                _5712 = _17873;
                                                _5714 = _17875;
                                                _5726 = _17883;
                                                _5758 = _17887;
                                                _5760 = _17889;
                                                if (_8868)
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
                                                rq12_prim = rq.CommittedPrimitiveIndex();
                                                rq1_tri = rt_triangle(rt_instances0.Load(4u * rq.CommittedInstanceIndex()), rq.CommittedGeometryIndex(), rq.CommittedPrimitiveIndex());
                                                rq1_o2w = rq.CommittedObjectToWorld3x4();
                                            }
                                        }
                                    }
                                    // At X: the committed hit (t, barycentrics, hit kind, the pointers as status 1), or the
                                    // values at E; the body's records as it left them; the cap flag _6063 as the stop left it (the pass count _5685 is not read).
                                    _5689 = _5688;
                                    _5693 = _5692;
                                    _5695 = _5694;
                                    _5699 = _5698;
                                    _5713 = _5712;
                                    _5715 = _5714;
                                    _5727 = _5726;
                                    _5701 = rq1_hit ? asuint(rq1_t) : _5700;
                                    _5703 = rq1_hit ? asuint(rq1_bary.x) : _5702;
                                    _5705 = rq1_hit ? asuint(rq1_bary.y) : _5704;
                                    _5717 = rq1_hit ? (rq1_front ? 254u : 255u) : _5716;
                                    _5719 = rq1_hit ? 1u : _5718;
                                    _5721 = rq1_hit ? 1u : _5720;
                                    _5745 = _5744;  // walk state, not read (dead in the compiled program)
                                    _16728 = true;
                                    _18105 = false;
                                    uint _16935;
                                    uint _16950;
                                    uint _16965;
                                    uint _16980;
                                    uint _16995;
                                    uint _17010;
                                    uint _17025;
                                    uint _17040;
                                    uint _17055;
                                    uint _17070;
                                    uint _17085;
                                    uint _17100;
                                    uint _17115;
                                    uint _17130;
                                    uint _17145;
                                    uint _17160;
                                    uint _17175;
                                    uint _17190;
                                    uint _17207;
                                    uint _17224;
                                    uint _17241;
                                    uint _17258;
                                    uint _17275;
                                    uint _17292;
                                    uint _17309;
                                    uint _17326;
                                    uint _17343;
                                    uint _17360;
                                    uint _17377;
                                    uint _17394;
                                    uint _17411;
                                    uint _17428;
                                    uint _17445;
                                    uint _17462;
                                    uint _17479;
                                    uint _17496;
                                    uint _17513;
                                    uint _17529;
                                    uint _17545;
                                    uint _17561;
                                    uint _17577;
                                    uint _17593;
                                    uint _17609;
                                    uint _17625;
                                    uint _17641;
                                    uint _17657;
                                    uint _17673;
                                    uint _17689;
                                    uint _17705;
                                    uint _17721;
                                    uint _17737;
                                    uint _17753;
                                    uint _17769;
                                    uint _17785;
                                    uint _17801;
                                    bool _18129;
                                    bool _18146;
                                    bool _18163;
                                    if (_16728)
                                    {
                                        float _8990 = asfloat(_5701);
                                        uint _8993 = (asfloat(_5699) <= _8990) ? _5727 : 31u;
                                        uint _8998 = uint(asfloat(_5689) <= _8990);
                                        uint _9001 = (asfloat(_5695) < _8990) ? _5693 : 0u;
                                        bool _9002 = 0u != _5719;
                                        bool _9004 = 4294967295u == _6063;
                                        bool _9005 = 0u != (_9002 ? ((4u > (4u & _5719)) ? 1u : 2u) : 0u);
                                        uint _16934;
                                        uint _16949;
                                        uint _16964;
                                        uint _16979;
                                        uint _16994;
                                        uint _17009;
                                        uint _17024;
                                        uint _17039;
                                        uint _17054;
                                        uint _17069;
                                        uint _17084;
                                        uint _17099;
                                        uint _17114;
                                        uint _17129;
                                        uint _17144;
                                        uint _17159;
                                        uint _17174;
                                        uint _17189;
                                        uint _17206;
                                        uint _17223;
                                        uint _17240;
                                        uint _17257;
                                        uint _17274;
                                        uint _17291;
                                        uint _17308;
                                        uint _17325;
                                        uint _17342;
                                        uint _17359;
                                        uint _17376;
                                        uint _17393;
                                        uint _17410;
                                        uint _17427;
                                        uint _17444;
                                        uint _17461;
                                        uint _17478;
                                        uint _17495;
                                        uint _17512;
                                        uint _17528;
                                        uint _17544;
                                        uint _17560;
                                        uint _17576;
                                        uint _17592;
                                        uint _17608;
                                        uint _17624;
                                        uint _17640;
                                        uint _17656;
                                        uint _17672;
                                        uint _17688;
                                        uint _17704;
                                        uint _17720;
                                        uint _17736;
                                        uint _17752;
                                        uint _17768;
                                        uint _17784;
                                        uint _17800;
                                        bool _18128;
                                        bool _18145;
                                        bool _18162;
                                        if (_9004 ? false : (!_9005))
                                        {
                                            _16934 = _9001;
                                            _16949 = _8993;
                                            _16964 = 4294967295u;
                                            _16979 = _882;
                                            _16994 = 0u;
                                            _17009 = 4294967295u;
                                            _17024 = 4294967295u;
                                            _17039 = 0u;
                                            _17054 = 4294967295u;
                                            _17069 = 0u;
                                            _17084 = 3212836864u;
                                            _17099 = 0u;
                                            _17114 = 0u;
                                            _17129 = _8998;
                                            _17144 = 0u;
                                            _17159 = 0u;
                                            _17174 = 0u;
                                            _17189 = _5745;
                                            _17206 = _591;
                                            _17223 = _591;
                                            _17240 = _591;
                                            _17257 = _591;
                                            _17274 = _591;
                                            _17291 = _591;
                                            _17308 = _591;
                                            _17325 = _591;
                                            _17342 = _591;
                                            _17359 = _591;
                                            _17376 = _591;
                                            _17393 = _591;
                                            _17410 = _591;
                                            _17427 = _591;
                                            _17444 = _591;
                                            _17461 = _591;
                                            _17478 = _591;
                                            _17495 = _591;
                                            _17512 = _591;
                                            _17528 = _591;
                                            _17544 = _591;
                                            _17560 = _591;
                                            _17576 = _591;
                                            _17592 = _591;
                                            _17608 = _591;
                                            _17624 = _591;
                                            _17640 = _591;
                                            _17656 = _591;
                                            _17672 = _591;
                                            _17688 = _591;
                                            _17704 = _591;
                                            _17720 = _591;
                                            _17736 = _591;
                                            _17752 = _591;
                                            _17768 = _591;
                                            _17784 = _591;
                                            _17800 = _591;
                                            _18128 = true;
                                            _18145 = false;
                                            _18162 = false;
                                        }
                                        else
                                        {
                                            uint64_t _9010 = uint64_t(_5721 >> 3u) << 6ull;
                                            uint _9011 = uint(_9010);
                                            uint _9014 = _9011 + _5619;
                                            bool _9015 = _9014 < _9011;
                                            uint _9018 = _5620 + uint(_9010 >> 32ull);
                                            uint _9020 = _9018 + uint(_9004 ? _9015 : (_9005 && _9015));
                                            bool _9021 = 0u != _5721;
                                            uint _9022 = 52u | _9014;
                                            uint _9025 = (_9020 & 255u) << 16u;
                                            uint _9027 = min(((_9022 >> 16u) | _9025), 2097151u);
                                            uint _9030 = min((_9027 << 3u), 2147483584u) >> 2u;
                                            float2 _9037 = float2(0.0f, 0.0f);
                                            uint _9040 = asuint(_9037.x);
                                            uint _9050 = min((_205 + _9040), NULL_SLOT);
                                            uint _9057 = (rq1_contrib);
                                            bool _9062 = _9002 ? (!_9021) : true;
                                            bool _9064 = _9004 ? _9062 : (_9005 ? _9062 : true);
                                            uint _9160;
                                            uint _9161;
                                            if (_9064)
                                            {
                                                _9160 = 0u;
                                                _9161 = 0u;
                                            }
                                            else
                                            {
                                                uint _9065 = 60u | _9014;
                                                uint _9069 = min(((_9065 >> 16u) | _9025), 2097151u);
                                                uint _9072 = min((_9069 << 3u), 2147483584u) >> 2u;
                                                float2 _9079 = float2(0.0f, 0.0f);
                                                uint _9082 = asuint(_9079.x);
                                                uint _9092 = min((_205 + _9082), NULL_SLOT);
                                                uint _9099 = (0u);
                                                uint64_t _9103 = uint64_t(_5719 >> 3u) << 6ull;
                                                uint _9106 = uint(_9103 >> 32ull);
                                                uint64_t _9108 = uint64_t(asuint(asfloat(_9099))) << 8ull;
                                                uint _9109 = uint(_9108);
                                                uint _9112 = _9109 + uint(_9103);
                                                bool _9115 = _9002 && (_9021 && (_9112 < _9109));
                                                uint _9121 = 48u | _9112;
                                                uint _9126 = min(((_9121 >> 16u) | ((((uint(_9108 >> 32ull) + _9106) + uint(_9004 ? _9115 : (_9005 && _9115))) & 255u) << 16u)), 2097151u);
                                                uint _9129 = min((_9126 << 3u), 2147483584u) >> 2u;
                                                float2 _9136 = float2(0.0f, 0.0f);
                                                uint _9139 = asuint(_9136.x);
                                                uint _9149 = min((_205 + _9139), NULL_SLOT);
                                                _9160 = asuint(asfloat(((rq1_geom << 8u)))) >> 8u;
                                                _9161 = _9106;
                                            }
                                            uint _9162 = _9160 + (16777215u & asuint(asfloat(_9057)));
                                            bool _9167 = _9002 ? (_9021 ? _9004 : true) : true;
                                            uint _9266;
                                            uint _9267;
                                            uint _9268;
                                            uint _9269;
                                            if (_9004 ? _9167 : (_9005 ? _9167 : true))
                                            {
                                                _9266 = (_9004 ? _9004 : (_9005 && _9004)) ? 1023u : 0u;
                                                _9267 = _9160;
                                                _9268 = _9161;
                                                _9269 = 4294967295u;
                                            }
                                            else
                                            {
                                                uint _9170 = 60u | _9014;
                                                uint _9174 = min(((_9170 >> 16u) | _9025), 2097151u);
                                                uint _9177 = min((_9174 << 3u), 2147483584u) >> 2u;
                                                float2 _9184 = float2(0.0f, 0.0f);
                                                uint _9187 = asuint(_9184.x);
                                                uint _9197 = min((_205 + _9187), NULL_SLOT);
                                                uint _9204 = (0u);
                                                uint64_t _9208 = uint64_t(_5719 >> 3u) << 6ull;
                                                uint _9209 = uint(_9208);
                                                uint _9211 = uint(_9208 >> 32ull);
                                                uint64_t _9213 = uint64_t(asuint(asfloat(_9204))) << 8ull;
                                                uint _9214 = uint(_9213);
                                                uint _9217 = _9214 + _9209;
                                                bool _9221 = _9002 && (_9021 && (_9004 ? false : (_9217 < _9214)));
                                                uint _9227 = 48u | _9217;
                                                uint _9232 = min(((_9227 >> 16u) | ((((uint(_9213 >> 32ull) + _9211) + uint(_9004 ? _9221 : (_9005 && _9221))) & 255u) << 16u)), 2097151u);
                                                uint _9235 = min((_9232 << 3u), 2147483584u) >> 2u;
                                                float2 _9242 = float2(0.0f, 0.0f);
                                                uint _9245 = asuint(_9242.x);
                                                uint _9255 = min((_205 + _9245), NULL_SLOT);
                                                _9266 = asuint(asfloat(((rq1_geom << 8u)))) >> 8u;
                                                _9267 = _9227;
                                                _9268 = _9209;
                                                _9269 = _9211;
                                            }
                                            uint _9844;
                                            uint _9845;
                                            uint _9846;
                                            uint _9847;
                                            if (_9064)
                                            {
                                                _9844 = _9267;
                                                _9845 = 0u;
                                                _9846 = _9268;
                                                _9847 = _9269;
                                            }
                                            else
                                            {
                                                uint _9270 = 7u & _5719;
                                                // The position reads: the committed hit's triangle in its bottom level's copy
                                                // (rq1_tri), when its instance has one.
                                                bool _9271 = rq1_tri != RT_NONE;
                                                rt_count(3u, true);
                                                rt_count(4u, _9271);
                                                bool _9272 = !_9271;
                                                uint _17808;
                                                uint _17811;
                                                uint _17814;
                                                uint _17817;
                                                if (_9004 ? _9272 : (_9005 ? _9272 : true))
                                                {
                                                    _17808 = _9267;
                                                    _17811 = 0u;
                                                    _17814 = _9268;
                                                    _17817 = _9269;
                                                }
                                                else
                                                {
                                                    uint _9275 = 60u | _9014;
                                                    uint _9278 = _9270 << 2u;
                                                    uint _9281 = min(((_9275 >> 16u) | _9025), 2097151u);
                                                    uint _9284 = min((_9281 << 3u), 2147483584u) >> 2u;
                                                    float2 _9291 = float2(0.0f, 0.0f);
                                                    uint _9294 = asuint(_9291.x);
                                                    uint _9304 = min((_205 + _9294), NULL_SLOT);
                                                    uint _9311 = (0u);
                                                    uint64_t _9315 = uint64_t(_5719 >> 3u) << 6ull;
                                                    uint64_t _9322 = uint64_t(asuint(asfloat(_9311))) << 8ull;
                                                    uint _9323 = uint(_9322);
                                                    uint _9325 = uint(_9322 >> 32ull);
                                                    uint _9326 = _9323 + uint(_9315);
                                                    uint _9328 = 60u | _9323;
                                                    bool _9331 = _9002 && (_9021 && (_9271 && (_9326 < _9323)));
                                                    uint _9336 = (_9325 + uint(_9315 >> 32ull)) + uint(_9004 ? _9331 : (_9005 && _9331));
                                                    uint _9337 = 60u | _9326;
                                                    uint _9342 = min(((_9328 >> 16u) | ((_9325 & 255u) << 16u)), 2097151u);
                                                    uint _9345 = min((_9342 << 3u), 2147483584u) >> 2u;
                                                    float2 _9352 = float2(0.0f, 0.0f);
                                                    uint _9355 = asuint(_9352.x);
                                                    uint _9365 = min((_205 + _9355), NULL_SLOT);
                                                    uint _9372 = (8355711u);
                                                    uint _9374 = asuint(asfloat(_9372));
                                                    uint _9379 = min(((_9337 >> 16u) | ((_9336 & 255u) << 16u)), 2097151u);
                                                    uint _9382 = min((_9379 << 3u), 2147483584u) >> 2u;
                                                    float2 _9389 = float2(0.0f, 0.0f);
                                                    uint _9392 = asuint(_9389.x);
                                                    uint _9402 = min((_205 + _9392), NULL_SLOT);
                                                    uint _9409 = (9u);
                                                    uint _9413 = asuint(asfloat(_9409)) >> ((24u & (_9270 << 3u)) & 31u);
                                                    uint _9415 = _9278 & 31u;
                                                    uint _9433 = ((1792u & ((1058u >> _9415) << 8u)) | ((1127293456u >> _9415) & 7u)) | (112u & ((1127293456u >> ((28u & (16u + _9278)) & 31u)) << 4u));
                                                    uint _9447 = 12u * ((((_9433 >> ((12u & _9413) & 31u)) & 7u) << 8u) >> 8u);
                                                    uint _9450 = 12u * ((((_9433 >> ((12u & (_9413 << 2u)) & 31u)) & 7u) << 8u) >> 8u);
                                                    uint _9453 = 12u * ((((_9433 >> ((12u & ((66072u >> ((30u & (_9413 << 1u)) & 31u)) << 2u)) & 31u)) & 7u) << 8u) >> 8u);
                                                    uint _9454 = _9450 + _9326;
                                                    bool _9458 = _9002 && (_9021 && (_9271 && (_9454 < _9450)));
                                                    uint _9463 = _9453 + _9326;
                                                    bool _9467 = _9002 && (_9021 && (_9271 && (_9463 < _9453)));
                                                    uint _9472 = _9447 + _9326;
                                                    bool _9476 = _9002 && (_9021 && (_9271 && (_9472 < _9447)));
                                                    uint _9480 = _9336 + uint(_9004 ? _9476 : (_9005 && _9476));
                                                    uint _9485 = min(((_9454 >> 16u) | (((_9336 + uint(_9004 ? _9458 : (_9005 && _9458))) & 255u) << 16u)), 2097151u);
                                                    uint _9488 = min((_9485 << 3u), 2147483584u) >> 2u;
                                                    float2 _9495 = float2(0.0f, 0.0f);
                                                    uint _9498 = asuint(_9495.x);
                                                    uint _9508 = min((_205 + _9498), NULL_SLOT);
                                                    uint _9513 = min((asuint(_9495.y) + (_9454 & 65535u)), 2147483584u) >> 2u;
                                                    uint _9515 = (rt_pool.Load(rq1_tri + 12u));
                                                    uint _9518 = (rt_pool.Load(rq1_tri + 16u));
                                                    uint _9521 = (rt_pool.Load(rq1_tri + 20u));
                                                    float3 _9523 = asfloat(uint3(_9515, _9518, _9521));
                                                    float _9524 = _9523.x;
                                                    float _9526 = _9523.y;
                                                    float _9528 = _9523.z;
                                                    uint _9534 = min(((_9463 >> 16u) | (((_9336 + uint(_9004 ? _9467 : (_9005 && _9467))) & 255u) << 16u)), 2097151u);
                                                    uint _9537 = min((_9534 << 3u), 2147483584u) >> 2u;
                                                    float2 _9544 = float2(0.0f, 0.0f);
                                                    uint _9547 = asuint(_9544.x);
                                                    uint _9557 = min((_205 + _9547), NULL_SLOT);
                                                    uint _9562 = min((asuint(_9544.y) + (_9463 & 65535u)), 2147483584u) >> 2u;
                                                    uint _9564 = (rt_pool.Load(rq1_tri + 0u));
                                                    uint _9567 = (rt_pool.Load(rq1_tri + 4u));
                                                    uint _9570 = (rt_pool.Load(rq1_tri + 8u));
                                                    float3 _9572 = asfloat(uint3(_9564, _9567, _9570));
                                                    float _9573 = _9572.x;
                                                    float _9575 = _9572.y;
                                                    float _9577 = _9572.z;
                                                    uint _9584 = min(((_9472 >> 16u) | ((_9480 & 255u) << 16u)), 2097151u);
                                                    uint _9587 = min((_9584 << 3u), 2147483584u) >> 2u;
                                                    float2 _9594 = float2(0.0f, 0.0f);
                                                    uint _9597 = asuint(_9594.x);
                                                    uint _9607 = min((_205 + _9597), NULL_SLOT);
                                                    uint _9612 = min((asuint(_9594.y) + (_9472 & 65535u)), 2147483584u) >> 2u;
                                                    float3 _9622 = asfloat(uint3((rt_pool.Load(rq1_tri + 24u)), (rt_pool.Load(rq1_tri + 28u)), (rt_pool.Load(rq1_tri + 32u))));
                                                    rt_count(5u, !(dot(cross(_9523 - _9572, _9622 - _9572), cross(_9523 - _9572, _9622 - _9572)) > 0.0f));
                                                    float _9623 = _9622.x;
                                                    float _9625 = _9622.y;
                                                    float _9627 = _9622.z;
                                                    bool _9629 = !(16777215u < _9374);
                                                    bool _9631 = _9004 ? _9629 : (_9005 ? _9629 : true);
                                                    uint _9672;
                                                    uint _9673;
                                                    uint _9674;
                                                    uint _9675;
                                                    uint _9676;
                                                    uint _9677;
                                                    uint _9678;
                                                    uint _9679;
                                                    uint _9680;
                                                    if (_9631)
                                                    {
                                                        _9672 = asuint(_9573);
                                                        _9673 = asuint(_9575);
                                                        _9674 = asuint(_9577);
                                                        _9675 = asuint(_9524);
                                                        _9676 = asuint(_9526);
                                                        _9677 = asuint(_9528);
                                                        _9678 = asuint(_9623);
                                                        _9679 = asuint(_9625);
                                                        _9680 = asuint(_9627);
                                                    }
                                                    else
                                                    {
                                                        bool _9632 = int(0u) > int(_9374);
                                                        bool _9634 = _9004 ? _9632 : (_9005 && _9632);
                                                        uint _9638 = _9634 ? (16711422u - (_9634 ? (16777215u & _9374) : 1065353216u)) : 1065353216u;
                                                        float _9651 = asfloat(_9634 ? (2139095040u & (_9634 ? (_9638 << 23u) : 1065353216u)) : 1065353216u);
                                                        precise float _9652 = _9573 * _9651;
                                                        float _9654 = asfloat(_9634 ? (2139095040u & (_9634 ? (_9638 << 15u) : _9480)) : 1065353216u);
                                                        precise float _9655 = _9575 * _9654;
                                                        float _9657 = asfloat(_9634 ? (2139095040u & (_9634 ? (_9638 << 7u) : 1065353216u)) : 1065353216u);
                                                        precise float _9658 = _9577 * _9657;
                                                        precise float _9660 = _9524 * _9651;
                                                        precise float _9662 = _9526 * _9654;
                                                        precise float _9664 = _9528 * _9657;
                                                        precise float _9666 = _9623 * _9651;
                                                        precise float _9668 = _9625 * _9654;
                                                        precise float _9670 = _9627 * _9657;
                                                        _9672 = asuint(_9652);
                                                        _9673 = asuint(_9655);
                                                        _9674 = asuint(_9658);
                                                        _9675 = asuint(_9660);
                                                        _9676 = asuint(_9662);
                                                        _9677 = asuint(_9664);
                                                        _9678 = asuint(_9666);
                                                        _9679 = asuint(_9668);
                                                        _9680 = asuint(_9670);
                                                    }
                                                    float _9682 = asfloat(_9673);
                                                    precise float _9683 = asfloat(_9676) - _9682;
                                                    precise float _9685 = asfloat(_9679) - _9682;
                                                    float _9687 = asfloat(_9672);
                                                    precise float _9688 = asfloat(_9675) - _9687;
                                                    precise float _9690 = asfloat(_9678) - _9687;
                                                    float _9692 = asfloat(_9674);
                                                    precise float _9693 = asfloat(_9677) - _9692;
                                                    precise float _9694 = _9683 * _9683;
                                                    precise float _9695 = _9685 * _9685;
                                                    precise float _9697 = asfloat(_9680) - _9692;
                                                    precise float _9698 = _9688 * _9688;
                                                    precise float _9699 = _9698 + _9694;
                                                    precise float _9700 = _9690 * _9690;
                                                    precise float _9701 = _9700 + _9695;
                                                    precise float _9702 = _9693 * _9693;
                                                    precise float _9703 = _9702 + _9699;
                                                    precise float _9704 = _9697 * _9697;
                                                    precise float _9705 = _9704 + _9701;
                                                    float _9706 = rsqrt(_9703);
                                                    float _9707 = rsqrt(_9705);
                                                    precise float _9708 = _9688 * _9706;
                                                    precise float _9709 = _9693 * _9706;
                                                    precise float _9710 = _9683 * _9706;
                                                    precise float _9711 = _9697 * _9707;
                                                    precise float _9712 = _9690 * _9707;
                                                    precise float _9713 = _9685 * _9707;
                                                    precise float _9714 = _9708 * _9711;
                                                    precise float _9715 = _9710 * _9712;
                                                    precise float _9716 = _9709 * _9713;
                                                    precise float _9717 = (-0.0f) - _9714;
                                                    precise float _9718 = _9709 * _9712;
                                                    precise float _9719 = _9718 + _9717;
                                                    precise float _9720 = (-0.0f) - _9715;
                                                    precise float _9721 = _9708 * _9713;
                                                    precise float _9722 = _9721 + _9720;
                                                    precise float _9723 = (-0.0f) - _9716;
                                                    precise float _9724 = _9710 * _9711;
                                                    precise float _9725 = _9724 + _9723;
                                                    precise float _9726 = _9719 * _9719;
                                                    precise float _9727 = _9725 * _9725;
                                                    precise float _9728 = _9727 + _9726;
                                                    precise float _9729 = _9722 * _9722;
                                                    precise float _9730 = _9729 + _9728;
                                                    float _9731 = rsqrt(_9730);
                                                    precise float _9732 = _9731 * _9725;
                                                    uint _9733 = asuint(_9732);
                                                    precise float _9734 = _9731 * _9719;
                                                    uint _9735 = asuint(_9734);
                                                    precise float _9736 = _9731 * _9722;
                                                    uint _9737 = asuint(_9736);
                                                    uint _17807;
                                                    uint _17813;
                                                    uint _17816;
                                                    if (_9631)
                                                    {
                                                        _17807 = _9737;
                                                        _17813 = _9735;
                                                        _17816 = _9733;
                                                    }
                                                    else
                                                    {
                                                        uint _9739 = (_9374 >> 24u) & 63u;
                                                        bool _9741 = !(0u != _9739);
                                                        uint _17806;
                                                        uint _17812;
                                                        uint _17815;
                                                        if (_9004 ? _9741 : (_9005 ? _9741 : true))
                                                        {
                                                            _17806 = _9737;
                                                            _17812 = _9735;
                                                            _17815 = _9733;
                                                        }
                                                        else
                                                        {
                                                            uint _9747 = (9u * ((_9739 << 8u) >> 8u)) << 2u;
                                                            uint _9748 = _9747 + 28016u;
                                                            uint _9753 = (_9748 - 25712u) >> 2u;
                                                            uint _9760 = ((_9748 + 4u) - 25712u) >> 2u;
                                                            uint _9767 = ((_9748 + 8u) - 25712u) >> 2u;
                                                            uint _9774 = ((_9748 + 12u) - 25712u) >> 2u;
                                                            uint _9779 = 28032u + _9747;
                                                            uint _9782 = (_9779 - 25712u) >> 2u;
                                                            uint _9789 = ((_9779 + 4u) - 25712u) >> 2u;
                                                            uint _9796 = ((_9779 + 8u) - 25712u) >> 2u;
                                                            uint _9803 = ((_9779 + 12u) - 25712u) >> 2u;
                                                            uint _9809 = ((_9747 + 28048u) - 25712u) >> 2u;
                                                            precise float _9815 = _9732 * asfloat(_138[(_9767 > 1187u) ? 1187u : _9767]);
                                                            precise float _9817 = _9732 * asfloat(_138[(_9760 > 1187u) ? 1187u : _9760]);
                                                            precise float _9819 = _9732 * asfloat(_138[(_9753 > 1187u) ? 1187u : _9753]);
                                                            precise float _9821 = asfloat(_138[(_9789 > 1187u) ? 1187u : _9789]) * _9734;
                                                            precise float _9822 = _9821 + _9815;
                                                            precise float _9824 = asfloat(_138[(_9782 > 1187u) ? 1187u : _9782]) * _9734;
                                                            precise float _9825 = _9824 + _9817;
                                                            precise float _9827 = asfloat(_138[(_9774 > 1187u) ? 1187u : _9774]) * _9734;
                                                            precise float _9828 = _9827 + _9819;
                                                            precise float _9830 = asfloat(_138[(_9809 > 1187u) ? 1187u : _9809]) * _9736;
                                                            precise float _9831 = _9830 + _9822;
                                                            precise float _9834 = asfloat(_138[(_9803 > 1187u) ? 1187u : _9803]) * _9736;
                                                            precise float _9835 = _9834 + _9825;
                                                            precise float _9838 = asfloat(_138[(_9796 > 1187u) ? 1187u : _9796]) * _9736;
                                                            precise float _9839 = _9838 + _9828;
                                                            _17806 = asuint(_9831);
                                                            _17812 = asuint(_9835);
                                                            _17815 = asuint(_9839);
                                                        }
                                                        _17807 = _17806;
                                                        _17813 = _17812;
                                                        _17816 = _17815;
                                                    }
                                                    _17808 = _17807;
                                                    _17811 = 4294967295u;
                                                    _17814 = _17813;
                                                    _17817 = _17816;
                                                }
                                                _9844 = _17808;
                                                _9845 = _17811;
                                                _9846 = _17814;
                                                _9847 = _17817;
                                            }
                                            bool _9848 = 4294967295u == _9845;
                                            bool _9849 = !_9848;
                                            uint _10016;
                                            uint _10017;
                                            uint _10018;
                                            if (_9004 ? _9849 : (_9005 ? _9849 : true))
                                            {
                                                _10016 = 0u;
                                                _10017 = 0u;
                                                _10018 = 0u;
                                            }
                                            else
                                            {
                                                uint _9852 = 16u | _9014;
                                                uint _9853 = 32u | _9014;
                                                uint _9856 = min(((_9014 >> 16u) | _9025), 2097151u);
                                                uint _9859 = min((_9856 << 3u), 2147483584u) >> 2u;
                                                float2 _9866 = float2(0.0f, 0.0f);
                                                uint _9869 = asuint(_9866.x);
                                                uint _9879 = min((_205 + _9869), NULL_SLOT);
                                                uint _9884 = min((asuint(_9866.y) + (_9014 & 65535u)), 2147483584u) >> 2u;
                                                uint _9886 = (asuint(rq1_o2w[0][0]));
                                                uint _9889 = (asuint(rq1_o2w[0][1]));
                                                uint _9892 = (asuint(rq1_o2w[0][2]));
                                                float3 _9894 = asfloat(uint3(_9886, _9889, _9892));
                                                uint _9901 = min(((_9852 >> 16u) | _9025), 2097151u);
                                                uint _9904 = min((_9901 << 3u), 2147483584u) >> 2u;
                                                float2 _9911 = float2(0.0f, 0.0f);
                                                uint _9914 = asuint(_9911.x);
                                                uint _9924 = min((_205 + _9914), NULL_SLOT);
                                                uint _9929 = min((asuint(_9911.y) + (_9852 & 65535u)), 2147483584u) >> 2u;
                                                uint _9931 = (asuint(rq1_o2w[1][0]));
                                                uint _9934 = (asuint(rq1_o2w[1][1]));
                                                uint _9937 = (asuint(rq1_o2w[1][2]));
                                                float3 _9939 = asfloat(uint3(_9931, _9934, _9937));
                                                uint _9945 = min(((_9853 >> 16u) | _9025), 2097151u);
                                                uint _9948 = min((_9945 << 3u), 2147483584u) >> 2u;
                                                float2 _9955 = float2(0.0f, 0.0f);
                                                uint _9958 = asuint(_9955.x);
                                                uint _9968 = min((_205 + _9958), NULL_SLOT);
                                                uint _9973 = min((asuint(_9955.y) + (_9853 & 65535u)), 2147483584u) >> 2u;
                                                float3 _9983 = asfloat(uint3((asuint(rq1_o2w[2][0])), (asuint(rq1_o2w[2][1])), (asuint(rq1_o2w[2][2]))));
                                                float _9987 = asfloat(_9847);
                                                precise float _9988 = _9987 * _9894.x;
                                                precise float _9989 = _9987 * _9939.x;
                                                precise float _9990 = _9987 * _9983.x;
                                                float _9991 = asfloat(_9846);
                                                precise float _9992 = _9894.y * _9991;
                                                precise float _9993 = _9992 + _9988;
                                                precise float _9994 = _9939.y * _9991;
                                                precise float _9995 = _9994 + _9989;
                                                precise float _9996 = _9983.y * _9991;
                                                precise float _9997 = _9996 + _9990;
                                                bool _9998 = _9848 && (254u == _5717);
                                                float _10002 = asfloat(_9844);
                                                precise float _10003 = _9894.z * _10002;
                                                precise float _10004 = _10003 + _9993;
                                                precise float _10005 = _9939.z * _10002;
                                                precise float _10006 = _10005 + _9995;
                                                precise float _10007 = _9983.z * _10002;
                                                precise float _10008 = _10007 + _9997;
                                                float _10009 = asfloat((_9004 ? _9998 : (_9005 && _9998)) ? 1065353216u : 3212836864u);
                                                precise float _10010 = _10009 * _10004;
                                                precise float _10012 = _10009 * _10006;
                                                precise float _10014 = _10009 * _10008;
                                                _10016 = asuint(_10010);
                                                _10017 = asuint(_10014);
                                                _10018 = asuint(_10012);
                                            }
                                            uint _16933;
                                            uint _16948;
                                            uint _16963;
                                            uint _16978;
                                            uint _16993;
                                            uint _17008;
                                            uint _17023;
                                            uint _17038;
                                            uint _17053;
                                            uint _17068;
                                            uint _17083;
                                            uint _17098;
                                            uint _17113;
                                            uint _17128;
                                            uint _17143;
                                            uint _17158;
                                            uint _17173;
                                            uint _17188;
                                            uint _17205;
                                            uint _17222;
                                            uint _17239;
                                            uint _17256;
                                            uint _17273;
                                            uint _17290;
                                            uint _17307;
                                            uint _17324;
                                            uint _17341;
                                            uint _17358;
                                            uint _17375;
                                            uint _17392;
                                            uint _17409;
                                            uint _17426;
                                            uint _17443;
                                            uint _17460;
                                            uint _17477;
                                            uint _17494;
                                            uint _17511;
                                            uint _17527;
                                            uint _17543;
                                            uint _17559;
                                            uint _17575;
                                            uint _17591;
                                            uint _17607;
                                            uint _17623;
                                            uint _17639;
                                            uint _17655;
                                            uint _17671;
                                            uint _17687;
                                            uint _17703;
                                            uint _17719;
                                            uint _17735;
                                            uint _17751;
                                            uint _17767;
                                            uint _17783;
                                            uint _17799;
                                            bool _18127;
                                            bool _18144;
                                            bool _18161;
                                            if (_9004 ? _9004 : (_9005 ? _9004 : true))
                                            {
                                                _16933 = _9001;
                                                _16948 = _8993;
                                                _16963 = _9266;
                                                _16978 = _9014;
                                                _16993 = 0u;
                                                _17008 = 4294967295u;
                                                _17023 = _9162;
                                                _17038 = _5705;
                                                _17053 = 4294967295u;
                                                _17068 = 0u;
                                                _17083 = 3212836864u;
                                                _17098 = 1u;
                                                _17113 = _5703;
                                                _17128 = _8998;
                                                _17143 = _10016;
                                                _17158 = _10017;
                                                _17173 = _10018;
                                                _17188 = _5745;
                                                _17205 = _591;
                                                _17222 = _591;
                                                _17239 = _591;
                                                _17256 = _591;
                                                _17273 = _591;
                                                _17290 = _591;
                                                _17307 = _591;
                                                _17324 = _591;
                                                _17341 = _591;
                                                _17358 = _591;
                                                _17375 = _591;
                                                _17392 = _591;
                                                _17409 = _591;
                                                _17426 = _591;
                                                _17443 = _591;
                                                _17460 = _591;
                                                _17477 = _591;
                                                _17494 = _591;
                                                _17511 = _591;
                                                _17527 = _591;
                                                _17543 = _591;
                                                _17559 = _591;
                                                _17575 = _591;
                                                _17591 = _591;
                                                _17607 = _591;
                                                _17623 = _591;
                                                _17639 = _591;
                                                _17655 = _591;
                                                _17671 = _591;
                                                _17687 = _591;
                                                _17703 = _591;
                                                _17719 = _591;
                                                _17735 = _591;
                                                _17751 = _591;
                                                _17767 = _591;
                                                _17783 = _591;
                                                _17799 = _591;
                                                _18127 = true;
                                                _18144 = false;
                                                _18161 = false;
                                            }
                                            else
                                            {
                                                uint _10021 = _5619 | 112u;
                                                uint _10022 = _10021 + _9011;
                                                uint _10033 = min(((_10022 >> 16u) | (((_9018 + uint(_9004 ? false : (_9005 && (_9004 ? false : (_10022 < _10021))))) & 255u) << 16u)), 2097151u);
                                                uint _10036 = min((_10033 << 3u), 2147483584u) >> 2u;
                                                float2 _10043 = float2(0.0f, 0.0f);
                                                uint _10046 = asuint(_10043.x);
                                                uint _10056 = min((_205 + _10046), NULL_SLOT);
                                                uint _10066 = 65535u & asuint(asfloat((rq1_index)));
                                                uint _17204;
                                                uint _17221;
                                                uint _17238;
                                                uint _17255;
                                                uint _17272;
                                                uint _17289;
                                                uint _17306;
                                                uint _17323;
                                                uint _17340;
                                                uint _17357;
                                                uint _17374;
                                                uint _17391;
                                                uint _17408;
                                                uint _17425;
                                                uint _17442;
                                                uint _17459;
                                                uint _17476;
                                                uint _17493;
                                                uint _17510;
                                                uint _17526;
                                                uint _17542;
                                                uint _17558;
                                                uint _17574;
                                                uint _17590;
                                                uint _17606;
                                                uint _17622;
                                                uint _17638;
                                                uint _17654;
                                                uint _17670;
                                                uint _17686;
                                                uint _17702;
                                                uint _17718;
                                                uint _17734;
                                                uint _17750;
                                                uint _17766;
                                                uint _17782;
                                                uint _17798;
                                                bool _18143;
                                                bool _18160;
                                                if (_9064)
                                                {
                                                    _17204 = _9001;
                                                    _17221 = _8993;
                                                    _17238 = _9266;
                                                    _17255 = _9014;
                                                    _17272 = _10066;
                                                    _17289 = _9162;
                                                    _17306 = 4294967295u;
                                                    _17323 = _5701;
                                                    _17340 = _5703;
                                                    _17357 = _5705;
                                                    _17374 = _8998;
                                                    _17391 = _5713;
                                                    _17408 = _5715;
                                                    _17425 = _5717;
                                                    _17442 = _10016;
                                                    _17459 = _10017;
                                                    _17476 = _10018;
                                                    _17493 = _5745;
                                                    _17510 = _591;
                                                    _17526 = _591;
                                                    _17542 = _591;
                                                    _17558 = _591;
                                                    _17574 = _591;
                                                    _17590 = _591;
                                                    _17606 = _591;
                                                    _17622 = _591;
                                                    _17638 = _591;
                                                    _17654 = _591;
                                                    _17670 = _591;
                                                    _17686 = _591;
                                                    _17702 = _591;
                                                    _17718 = _591;
                                                    _17734 = _591;
                                                    _17750 = _591;
                                                    _17766 = _591;
                                                    _17782 = _591;
                                                    _17798 = _591;
                                                    _18143 = true;
                                                    _18160 = false;
                                                }
                                                else
                                                {
                                                    _17204 = _591;
                                                    _17221 = _591;
                                                    _17238 = _591;
                                                    _17255 = _591;
                                                    _17272 = _591;
                                                    _17289 = _591;
                                                    _17306 = _591;
                                                    _17323 = _591;
                                                    _17340 = _591;
                                                    _17357 = _591;
                                                    _17374 = _591;
                                                    _17391 = _591;
                                                    _17408 = _591;
                                                    _17425 = _591;
                                                    _17442 = _591;
                                                    _17459 = _591;
                                                    _17476 = _591;
                                                    _17493 = _591;
                                                    _17510 = _9001;
                                                    _17526 = _8993;
                                                    _17542 = _9266;
                                                    _17558 = _9014;
                                                    _17574 = _9020;
                                                    _17590 = _10066;
                                                    _17606 = _9162;
                                                    _17622 = _5701;
                                                    _17638 = _5703;
                                                    _17654 = _5705;
                                                    _17670 = _8998;
                                                    _17686 = _5713;
                                                    _17702 = _5715;
                                                    _17718 = _5717;
                                                    _17734 = _5719;
                                                    _17750 = _10016;
                                                    _17766 = _10017;
                                                    _17782 = _10018;
                                                    _17798 = _5745;
                                                    _18143 = false;
                                                    _18160 = true;
                                                }
                                                _16933 = _591;
                                                _16948 = _591;
                                                _16963 = _591;
                                                _16978 = _591;
                                                _16993 = _591;
                                                _17008 = _591;
                                                _17023 = _591;
                                                _17038 = _591;
                                                _17053 = _591;
                                                _17068 = _591;
                                                _17083 = _591;
                                                _17098 = _591;
                                                _17113 = _591;
                                                _17128 = _591;
                                                _17143 = _591;
                                                _17158 = _591;
                                                _17173 = _591;
                                                _17188 = _591;
                                                _17205 = _17204;
                                                _17222 = _17221;
                                                _17239 = _17238;
                                                _17256 = _17255;
                                                _17273 = _17272;
                                                _17290 = _17289;
                                                _17307 = _17306;
                                                _17324 = _17323;
                                                _17341 = _17340;
                                                _17358 = _17357;
                                                _17375 = _17374;
                                                _17392 = _17391;
                                                _17409 = _17408;
                                                _17426 = _17425;
                                                _17443 = _17442;
                                                _17460 = _17459;
                                                _17477 = _17476;
                                                _17494 = _17493;
                                                _17511 = _17510;
                                                _17527 = _17526;
                                                _17543 = _17542;
                                                _17559 = _17558;
                                                _17575 = _17574;
                                                _17591 = _17590;
                                                _17607 = _17606;
                                                _17623 = _17622;
                                                _17639 = _17638;
                                                _17655 = _17654;
                                                _17671 = _17670;
                                                _17687 = _17686;
                                                _17703 = _17702;
                                                _17719 = _17718;
                                                _17735 = _17734;
                                                _17751 = _17750;
                                                _17767 = _17766;
                                                _17783 = _17782;
                                                _17799 = _17798;
                                                _18127 = false;
                                                _18144 = _18143;
                                                _18161 = _18160;
                                            }
                                            _16934 = _16933;
                                            _16949 = _16948;
                                            _16964 = _16963;
                                            _16979 = _16978;
                                            _16994 = _16993;
                                            _17009 = _17008;
                                            _17024 = _17023;
                                            _17039 = _17038;
                                            _17054 = _17053;
                                            _17069 = _17068;
                                            _17084 = _17083;
                                            _17099 = _17098;
                                            _17114 = _17113;
                                            _17129 = _17128;
                                            _17144 = _17143;
                                            _17159 = _17158;
                                            _17174 = _17173;
                                            _17189 = _17188;
                                            _17206 = _17205;
                                            _17223 = _17222;
                                            _17240 = _17239;
                                            _17257 = _17256;
                                            _17274 = _17273;
                                            _17291 = _17290;
                                            _17308 = _17307;
                                            _17325 = _17324;
                                            _17342 = _17341;
                                            _17359 = _17358;
                                            _17376 = _17375;
                                            _17393 = _17392;
                                            _17410 = _17409;
                                            _17427 = _17426;
                                            _17444 = _17443;
                                            _17461 = _17460;
                                            _17478 = _17477;
                                            _17495 = _17494;
                                            _17512 = _17511;
                                            _17528 = _17527;
                                            _17544 = _17543;
                                            _17560 = _17559;
                                            _17576 = _17575;
                                            _17592 = _17591;
                                            _17608 = _17607;
                                            _17624 = _17623;
                                            _17640 = _17639;
                                            _17656 = _17655;
                                            _17672 = _17671;
                                            _17688 = _17687;
                                            _17704 = _17703;
                                            _17720 = _17719;
                                            _17736 = _17735;
                                            _17752 = _17751;
                                            _17768 = _17767;
                                            _17784 = _17783;
                                            _17800 = _17799;
                                            _18128 = _18127;
                                            _18145 = _18144;
                                            _18162 = _18161;
                                        }
                                        _16935 = _16934;
                                        _16950 = _16949;
                                        _16965 = _16964;
                                        _16980 = _16979;
                                        _16995 = _16994;
                                        _17010 = _17009;
                                        _17025 = _17024;
                                        _17040 = _17039;
                                        _17055 = _17054;
                                        _17070 = _17069;
                                        _17085 = _17084;
                                        _17100 = _17099;
                                        _17115 = _17114;
                                        _17130 = _17129;
                                        _17145 = _17144;
                                        _17160 = _17159;
                                        _17175 = _17174;
                                        _17190 = _17189;
                                        _17207 = _17206;
                                        _17224 = _17223;
                                        _17241 = _17240;
                                        _17258 = _17257;
                                        _17275 = _17274;
                                        _17292 = _17291;
                                        _17309 = _17308;
                                        _17326 = _17325;
                                        _17343 = _17342;
                                        _17360 = _17359;
                                        _17377 = _17376;
                                        _17394 = _17393;
                                        _17411 = _17410;
                                        _17428 = _17427;
                                        _17445 = _17444;
                                        _17462 = _17461;
                                        _17479 = _17478;
                                        _17496 = _17495;
                                        _17513 = _17512;
                                        _17529 = _17528;
                                        _17545 = _17544;
                                        _17561 = _17560;
                                        _17577 = _17576;
                                        _17593 = _17592;
                                        _17609 = _17608;
                                        _17625 = _17624;
                                        _17641 = _17640;
                                        _17657 = _17656;
                                        _17673 = _17672;
                                        _17689 = _17688;
                                        _17705 = _17704;
                                        _17721 = _17720;
                                        _17737 = _17736;
                                        _17753 = _17752;
                                        _17769 = _17768;
                                        _17785 = _17784;
                                        _17801 = _17800;
                                        _18129 = _18128;
                                        _18146 = _18145;
                                        _18163 = _18162;
                                    }
                                    else
                                    {
                                        _16935 = _591;
                                        _16950 = _591;
                                        _16965 = _591;
                                        _16980 = _591;
                                        _16995 = _591;
                                        _17010 = _591;
                                        _17025 = _591;
                                        _17040 = _591;
                                        _17055 = _591;
                                        _17070 = _591;
                                        _17085 = _591;
                                        _17100 = _591;
                                        _17115 = _591;
                                        _17130 = _591;
                                        _17145 = _591;
                                        _17160 = _591;
                                        _17175 = _591;
                                        _17190 = _591;
                                        _17207 = _591;
                                        _17224 = _591;
                                        _17241 = _591;
                                        _17258 = _591;
                                        _17275 = _591;
                                        _17292 = _591;
                                        _17309 = _591;
                                        _17326 = _591;
                                        _17343 = _591;
                                        _17360 = _591;
                                        _17377 = _591;
                                        _17394 = _591;
                                        _17411 = _591;
                                        _17428 = _591;
                                        _17445 = _591;
                                        _17462 = _591;
                                        _17479 = _591;
                                        _17496 = _591;
                                        _17513 = _591;
                                        _17529 = _591;
                                        _17545 = _591;
                                        _17561 = _591;
                                        _17577 = _591;
                                        _17593 = _591;
                                        _17609 = _591;
                                        _17625 = _591;
                                        _17641 = _591;
                                        _17657 = _591;
                                        _17673 = _591;
                                        _17689 = _591;
                                        _17705 = _591;
                                        _17721 = _591;
                                        _17737 = _591;
                                        _17753 = _591;
                                        _17769 = _591;
                                        _17785 = _591;
                                        _17801 = _591;
                                        _18129 = false;
                                        _18146 = false;
                                        _18163 = false;
                                    }
                                    _16936 = _16935;
                                    _16951 = _16950;
                                    _16966 = _16965;
                                    _16981 = _16980;
                                    _16996 = _16995;
                                    _17011 = _17010;
                                    _17026 = _17025;
                                    _17041 = _17040;
                                    _17056 = _17055;
                                    _17071 = _17070;
                                    _17086 = _17085;
                                    _17101 = _17100;
                                    _17116 = _17115;
                                    _17131 = _17130;
                                    _17146 = _17145;
                                    _17161 = _17160;
                                    _17176 = _17175;
                                    _17191 = _17190;
                                    _17208 = _17207;
                                    _17225 = _17224;
                                    _17242 = _17241;
                                    _17259 = _17258;
                                    _17276 = _17275;
                                    _17293 = _17292;
                                    _17310 = _17309;
                                    _17327 = _17326;
                                    _17344 = _17343;
                                    _17361 = _17360;
                                    _17378 = _17377;
                                    _17395 = _17394;
                                    _17412 = _17411;
                                    _17429 = _17428;
                                    _17446 = _17445;
                                    _17463 = _17462;
                                    _17480 = _17479;
                                    _17497 = _17496;
                                    _17514 = _17513;
                                    _17530 = _17529;
                                    _17546 = _17545;
                                    _17562 = _17561;
                                    _17578 = _17577;
                                    _17594 = _17593;
                                    _17610 = _17609;
                                    _17626 = _17625;
                                    _17642 = _17641;
                                    _17658 = _17657;
                                    _17674 = _17673;
                                    _17690 = _17689;
                                    _17706 = _17705;
                                    _17722 = _17721;
                                    _17738 = _17737;
                                    _17754 = _17753;
                                    _17770 = _17769;
                                    _17786 = _17785;
                                    _17802 = _17801;
                                    _18106 = _18105;
                                    _18130 = _18129;
                                    _18147 = _18146;
                                    _18164 = _18163;
                                }
                                _16937 = _16936;
                                _16952 = _16951;
                                _16967 = _16966;
                                _16982 = _16981;
                                _16997 = _16996;
                                _17012 = _17011;
                                _17027 = _17026;
                                _17042 = _17041;
                                _17057 = _17056;
                                _17072 = _17071;
                                _17087 = _17086;
                                _17102 = _17101;
                                _17117 = _17116;
                                _17132 = _17131;
                                _17147 = _17146;
                                _17162 = _17161;
                                _17177 = _17176;
                                _17192 = _17191;
                                _17209 = _17208;
                                _17226 = _17225;
                                _17243 = _17242;
                                _17260 = _17259;
                                _17277 = _17276;
                                _17294 = _17293;
                                _17311 = _17310;
                                _17328 = _17327;
                                _17345 = _17344;
                                _17362 = _17361;
                                _17379 = _17378;
                                _17396 = _17395;
                                _17413 = _17412;
                                _17430 = _17429;
                                _17447 = _17446;
                                _17464 = _17463;
                                _17481 = _17480;
                                _17498 = _17497;
                                _17515 = _17514;
                                _17531 = _17530;
                                _17547 = _17546;
                                _17563 = _17562;
                                _17579 = _17578;
                                _17595 = _17594;
                                _17611 = _17610;
                                _17627 = _17626;
                                _17643 = _17642;
                                _17659 = _17658;
                                _17675 = _17674;
                                _17691 = _17690;
                                _17707 = _17706;
                                _17723 = _17722;
                                _17739 = _17738;
                                _17755 = _17754;
                                _17771 = _17770;
                                _17787 = _17786;
                                _17803 = _17802;
                                _18107 = _18106;
                                _18131 = _18130;
                                _18148 = _18147;
                                _18165 = _18164;
                            }
                            _16938 = _16937;
                            _16953 = _16952;
                            _16968 = _16967;
                            _16983 = _16982;
                            _16998 = _16997;
                            _17013 = _17012;
                            _17028 = _17027;
                            _17043 = _17042;
                            _17058 = _17057;
                            _17073 = _17072;
                            _17088 = _17087;
                            _17103 = _17102;
                            _17118 = _17117;
                            _17133 = _17132;
                            _17148 = _17147;
                            _17163 = _17162;
                            _17178 = _17177;
                            _17193 = _17192;
                            _17210 = _17209;
                            _17227 = _17226;
                            _17244 = _17243;
                            _17261 = _17260;
                            _17278 = _17277;
                            _17295 = _17294;
                            _17312 = _17311;
                            _17329 = _17328;
                            _17346 = _17345;
                            _17363 = _17362;
                            _17380 = _17379;
                            _17397 = _17396;
                            _17414 = _17413;
                            _17431 = _17430;
                            _17448 = _17447;
                            _17465 = _17464;
                            _17482 = _17481;
                            _17499 = _17498;
                            _17516 = _17515;
                            _17532 = _17531;
                            _17548 = _17547;
                            _17564 = _17563;
                            _17580 = _17579;
                            _17596 = _17595;
                            _17612 = _17611;
                            _17628 = _17627;
                            _17644 = _17643;
                            _17660 = _17659;
                            _17676 = _17675;
                            _17692 = _17691;
                            _17708 = _17707;
                            _17724 = _17723;
                            _17740 = _17739;
                            _17756 = _17755;
                            _17772 = _17771;
                            _17788 = _17787;
                            _17804 = _17803;
                            _18108 = _18107;
                            _18132 = _18131;
                            _18149 = _18148;
                            _18166 = _18165;
                        }
                        _16939 = _16938;
                        _16954 = _16953;
                        _16969 = _16968;
                        _16984 = _16983;
                        _16999 = _16998;
                        _17014 = _17013;
                        _17029 = _17028;
                        _17044 = _17043;
                        _17059 = _17058;
                        _17074 = _17073;
                        _17089 = _17088;
                        _17104 = _17103;
                        _17119 = _17118;
                        _17134 = _17133;
                        _17149 = _17148;
                        _17164 = _17163;
                        _17179 = _17178;
                        _17194 = _17193;
                        _17211 = _17210;
                        _17228 = _17227;
                        _17245 = _17244;
                        _17262 = _17261;
                        _17279 = _17278;
                        _17296 = _17295;
                        _17313 = _17312;
                        _17330 = _17329;
                        _17347 = _17346;
                        _17364 = _17363;
                        _17381 = _17380;
                        _17398 = _17397;
                        _17415 = _17414;
                        _17432 = _17431;
                        _17449 = _17448;
                        _17466 = _17465;
                        _17483 = _17482;
                        _17500 = _17499;
                        _17517 = _17516;
                        _17533 = _17532;
                        _17549 = _17548;
                        _17565 = _17564;
                        _17581 = _17580;
                        _17597 = _17596;
                        _17613 = _17612;
                        _17629 = _17628;
                        _17645 = _17644;
                        _17661 = _17660;
                        _17677 = _17676;
                        _17693 = _17692;
                        _17709 = _17708;
                        _17725 = _17724;
                        _17741 = _17740;
                        _17757 = _17756;
                        _17773 = _17772;
                        _17789 = _17788;
                        _17805 = _17804;
                        _18109 = _18108;
                        _18133 = _18132;
                        _18150 = _18149;
                        _18167 = _18166;
                    }
                    _16940 = _16939;
                    _16955 = _16954;
                    _16970 = _16969;
                    _16985 = _16984;
                    _17000 = _16999;
                    _17015 = _17014;
                    _17030 = _17029;
                    _17045 = _17044;
                    _17060 = _17059;
                    _17075 = _17074;
                    _17090 = _17089;
                    _17105 = _17104;
                    _17120 = _17119;
                    _17135 = _17134;
                    _17150 = _17149;
                    _17165 = _17164;
                    _17180 = _17179;
                    _17195 = _17194;
                    _17212 = _17211;
                    _17229 = _17228;
                    _17246 = _17245;
                    _17263 = _17262;
                    _17280 = _17279;
                    _17297 = _17296;
                    _17314 = _17313;
                    _17331 = _17330;
                    _17348 = _17347;
                    _17365 = _17364;
                    _17382 = _17381;
                    _17399 = _17398;
                    _17416 = _17415;
                    _17433 = _17432;
                    _17450 = _17449;
                    _17467 = _17466;
                    _17484 = _17483;
                    _17501 = _17500;
                    _10067 = _17517;
                    _10068 = _17533;
                    _10069 = _17549;
                    _10070 = _17565;
                    _10071 = _17581;
                    _10072 = _17597;
                    _10073 = _17613;
                    _10074 = _17629;
                    _10075 = _17645;
                    _10076 = _17661;
                    _10077 = _17677;
                    _10078 = _17693;
                    _10079 = _17709;
                    _10080 = _17725;
                    _10081 = _17741;
                    _10082 = _17757;
                    _10083 = _17773;
                    _10084 = _17789;
                    _10085 = _17805;
                    _18110 = _18109;
                    _18134 = _18133;
                    _18151 = _18150;
                    _16726 = _18167;
                }
                else
                {
                    uint _16932;
                    uint _16947;
                    uint _16962;
                    uint _16977;
                    uint _16992;
                    uint _17007;
                    uint _17022;
                    uint _17037;
                    uint _17052;
                    uint _17067;
                    uint _17082;
                    uint _17097;
                    uint _17112;
                    uint _17127;
                    uint _17142;
                    uint _17157;
                    uint _17172;
                    uint _17187;
                    uint _17203;
                    uint _17220;
                    uint _17237;
                    uint _17254;
                    uint _17271;
                    uint _17288;
                    uint _17305;
                    uint _17322;
                    uint _17339;
                    uint _17356;
                    uint _17373;
                    uint _17390;
                    uint _17407;
                    uint _17424;
                    uint _17441;
                    uint _17458;
                    uint _17475;
                    uint _17492;
                    uint _17509;
                    uint _17525;
                    uint _17541;
                    uint _17557;
                    uint _17573;
                    uint _17589;
                    uint _17605;
                    uint _17621;
                    uint _17637;
                    uint _17653;
                    uint _17669;
                    uint _17685;
                    uint _17701;
                    uint _17717;
                    uint _17733;
                    uint _17749;
                    uint _17765;
                    uint _17781;
                    uint _17797;
                    bool _18104;
                    bool _18126;
                    bool _18142;
                    bool _18159;
                    if (_1048 || (_1070 || _1092))
                    {
                        _16932 = 0u;
                        _16947 = 31u;
                        _16962 = 4294967295u;
                        _16977 = _882;
                        _16992 = 0u;
                        _17007 = 4294967295u;
                        _17022 = 4294967295u;
                        _17037 = 0u;
                        _17052 = 4294967295u;
                        _17067 = 0u;
                        _17082 = 3212836864u;
                        _17097 = 0u;
                        _17112 = 0u;
                        _17127 = 0u;
                        _17142 = 0u;
                        _17157 = 0u;
                        _17172 = 0u;
                        _17187 = 0u;
                        _17203 = _591;
                        _17220 = _591;
                        _17237 = _591;
                        _17254 = _591;
                        _17271 = _591;
                        _17288 = _591;
                        _17305 = _591;
                        _17322 = _591;
                        _17339 = _591;
                        _17356 = _591;
                        _17373 = _591;
                        _17390 = _591;
                        _17407 = _591;
                        _17424 = _591;
                        _17441 = _591;
                        _17458 = _591;
                        _17475 = _591;
                        _17492 = _591;
                        _17509 = _591;
                        _17525 = _591;
                        _17541 = _591;
                        _17557 = _591;
                        _17573 = _591;
                        _17589 = _591;
                        _17605 = _591;
                        _17621 = _591;
                        _17637 = _591;
                        _17653 = _591;
                        _17669 = _591;
                        _17685 = _591;
                        _17701 = _591;
                        _17717 = _591;
                        _17733 = _591;
                        _17749 = _591;
                        _17765 = _591;
                        _17781 = _591;
                        _17797 = _591;
                        _18104 = false;
                        _18126 = true;
                        _18142 = false;
                        _18159 = false;
                    }
                    else
                    {
                        uint _16931;
                        uint _16946;
                        uint _16961;
                        uint _16976;
                        uint _16991;
                        uint _17006;
                        uint _17021;
                        uint _17036;
                        uint _17051;
                        uint _17066;
                        uint _17081;
                        uint _17096;
                        uint _17111;
                        uint _17126;
                        uint _17141;
                        uint _17156;
                        uint _17171;
                        uint _17186;
                        uint _17202;
                        uint _17219;
                        uint _17236;
                        uint _17253;
                        uint _17270;
                        uint _17287;
                        uint _17304;
                        uint _17321;
                        uint _17338;
                        uint _17355;
                        uint _17372;
                        uint _17389;
                        uint _17406;
                        uint _17423;
                        uint _17440;
                        uint _17457;
                        uint _17474;
                        uint _17491;
                        uint _17508;
                        uint _17524;
                        uint _17540;
                        uint _17556;
                        uint _17572;
                        uint _17588;
                        uint _17604;
                        uint _17620;
                        uint _17636;
                        uint _17652;
                        uint _17668;
                        uint _17684;
                        uint _17700;
                        uint _17716;
                        uint _17732;
                        uint _17748;
                        uint _17764;
                        uint _17780;
                        uint _17796;
                        bool _18103;
                        bool _18125;
                        bool _18141;
                        bool _18158;
                        if ((((516u >> _1045) & 1u) != 0u) || ((((516u >> _1067) & 1u) != 0u) || (((516u >> _1089) & 1u) != 0u)))
                        {
                            _16931 = 0u;
                            _16946 = 31u;
                            _16961 = 4294967295u;
                            _16976 = _882;
                            _16991 = 0u;
                            _17006 = 4294967295u;
                            _17021 = 4294967295u;
                            _17036 = 0u;
                            _17051 = 4294967295u;
                            _17066 = 0u;
                            _17081 = 3212836864u;
                            _17096 = 0u;
                            _17111 = 0u;
                            _17126 = 0u;
                            _17141 = 0u;
                            _17156 = 0u;
                            _17171 = 0u;
                            _17186 = 0u;
                            _17202 = _591;
                            _17219 = _591;
                            _17236 = _591;
                            _17253 = _591;
                            _17270 = _591;
                            _17287 = _591;
                            _17304 = _591;
                            _17321 = _591;
                            _17338 = _591;
                            _17355 = _591;
                            _17372 = _591;
                            _17389 = _591;
                            _17406 = _591;
                            _17423 = _591;
                            _17440 = _591;
                            _17457 = _591;
                            _17474 = _591;
                            _17491 = _591;
                            _17508 = _591;
                            _17524 = _591;
                            _17540 = _591;
                            _17556 = _591;
                            _17572 = _591;
                            _17588 = _591;
                            _17604 = _591;
                            _17620 = _591;
                            _17636 = _591;
                            _17652 = _591;
                            _17668 = _591;
                            _17684 = _591;
                            _17700 = _591;
                            _17716 = _591;
                            _17732 = _591;
                            _17748 = _591;
                            _17764 = _591;
                            _17780 = _591;
                            _17796 = _591;
                            _18103 = false;
                            _18125 = true;
                            _18141 = false;
                            _18158 = false;
                        }
                        else
                        {
                            uint _1108 = (_827 >> 23u) & 255u;
                            bool _1112 = _1108 == 255u;
                            bool _1113 = (_827 & 8388607u) == 0u;
                            uint _1118 = _1112 ? 9u : ((_1108 == 0u) ? (_1113 ? 6u : 7u) : 8u);
                            uint _1125 = ((!_1113) && _1112) ? uint((_827 & 4194304u) != 0u) : (((_827 >> 31u) != 0u) ? (11u - _1118) : _1118);
                            uint _1130 = (_835 >> 23u) & 255u;
                            bool _1134 = _1130 == 255u;
                            bool _1135 = (_835 & 8388607u) == 0u;
                            uint _1140 = _1134 ? 9u : ((_1130 == 0u) ? (_1135 ? 6u : 7u) : 8u);
                            uint _1147 = ((!_1135) && _1134) ? uint((_835 & 4194304u) != 0u) : (((_835 >> 31u) != 0u) ? (11u - _1140) : _1140);
                            uint _1152 = (_831 >> 23u) & 255u;
                            bool _1156 = _1152 == 255u;
                            bool _1157 = (_831 & 8388607u) == 0u;
                            uint _1162 = _1156 ? 9u : ((_1152 == 0u) ? (_1157 ? 6u : 7u) : 8u);
                            uint _1169 = ((!_1157) && _1156) ? uint((_831 & 4194304u) != 0u) : (((_831 >> 31u) != 0u) ? (11u - _1162) : _1162);
                            uint _16930;
                            uint _16945;
                            uint _16960;
                            uint _16975;
                            uint _16990;
                            uint _17005;
                            uint _17020;
                            uint _17035;
                            uint _17050;
                            uint _17065;
                            uint _17080;
                            uint _17095;
                            uint _17110;
                            uint _17125;
                            uint _17140;
                            uint _17155;
                            uint _17170;
                            uint _17185;
                            uint _17201;
                            uint _17218;
                            uint _17235;
                            uint _17252;
                            uint _17269;
                            uint _17286;
                            uint _17303;
                            uint _17320;
                            uint _17337;
                            uint _17354;
                            uint _17371;
                            uint _17388;
                            uint _17405;
                            uint _17422;
                            uint _17439;
                            uint _17456;
                            uint _17473;
                            uint _17490;
                            uint _17507;
                            uint _17523;
                            uint _17539;
                            uint _17555;
                            uint _17571;
                            uint _17587;
                            uint _17603;
                            uint _17619;
                            uint _17635;
                            uint _17651;
                            uint _17667;
                            uint _17683;
                            uint _17699;
                            uint _17715;
                            uint _17731;
                            uint _17747;
                            uint _17763;
                            uint _17779;
                            uint _17795;
                            bool _18102;
                            bool _18124;
                            bool _18140;
                            bool _18157;
                            if ((((3u >> _1125) & 1u) != 0u) || ((((3u >> _1147) & 1u) != 0u) || (((3u >> _1169) & 1u) != 0u)))
                            {
                                _16930 = 0u;
                                _16945 = 31u;
                                _16960 = 4294967295u;
                                _16975 = _882;
                                _16990 = 0u;
                                _17005 = 4294967295u;
                                _17020 = 4294967295u;
                                _17035 = 0u;
                                _17050 = 4294967295u;
                                _17065 = 0u;
                                _17080 = 3212836864u;
                                _17095 = 0u;
                                _17110 = 0u;
                                _17125 = 0u;
                                _17140 = 0u;
                                _17155 = 0u;
                                _17170 = 0u;
                                _17185 = 0u;
                                _17201 = _591;
                                _17218 = _591;
                                _17235 = _591;
                                _17252 = _591;
                                _17269 = _591;
                                _17286 = _591;
                                _17303 = _591;
                                _17320 = _591;
                                _17337 = _591;
                                _17354 = _591;
                                _17371 = _591;
                                _17388 = _591;
                                _17405 = _591;
                                _17422 = _591;
                                _17439 = _591;
                                _17456 = _591;
                                _17473 = _591;
                                _17490 = _591;
                                _17507 = _591;
                                _17523 = _591;
                                _17539 = _591;
                                _17555 = _591;
                                _17571 = _591;
                                _17587 = _591;
                                _17603 = _591;
                                _17619 = _591;
                                _17635 = _591;
                                _17651 = _591;
                                _17667 = _591;
                                _17683 = _591;
                                _17699 = _591;
                                _17715 = _591;
                                _17731 = _591;
                                _17747 = _591;
                                _17763 = _591;
                                _17779 = _591;
                                _17795 = _591;
                                _18102 = false;
                                _18124 = true;
                                _18140 = false;
                                _18157 = false;
                            }
                            else
                            {
                                uint _16929;
                                uint _16944;
                                uint _16959;
                                uint _16974;
                                uint _16989;
                                uint _17004;
                                uint _17019;
                                uint _17034;
                                uint _17049;
                                uint _17064;
                                uint _17079;
                                uint _17094;
                                uint _17109;
                                uint _17124;
                                uint _17139;
                                uint _17154;
                                uint _17169;
                                uint _17184;
                                uint _17200;
                                uint _17217;
                                uint _17234;
                                uint _17251;
                                uint _17268;
                                uint _17285;
                                uint _17302;
                                uint _17319;
                                uint _17336;
                                uint _17353;
                                uint _17370;
                                uint _17387;
                                uint _17404;
                                uint _17421;
                                uint _17438;
                                uint _17455;
                                uint _17472;
                                uint _17489;
                                uint _17506;
                                uint _17522;
                                uint _17538;
                                uint _17554;
                                uint _17570;
                                uint _17586;
                                uint _17602;
                                uint _17618;
                                uint _17634;
                                uint _17650;
                                uint _17666;
                                uint _17682;
                                uint _17698;
                                uint _17714;
                                uint _17730;
                                uint _17746;
                                uint _17762;
                                uint _17778;
                                uint _17794;
                                bool _18101;
                                bool _18123;
                                bool _18139;
                                bool _18156;
                                if ((((516u >> _1125) & 1u) != 0u) || ((((516u >> _1147) & 1u) != 0u) || (((516u >> _1169) & 1u) != 0u)))
                                {
                                    _16929 = 0u;
                                    _16944 = 31u;
                                    _16959 = 4294967295u;
                                    _16974 = _882;
                                    _16989 = 0u;
                                    _17004 = 4294967295u;
                                    _17019 = 4294967295u;
                                    _17034 = 0u;
                                    _17049 = 4294967295u;
                                    _17064 = 0u;
                                    _17079 = 3212836864u;
                                    _17094 = 0u;
                                    _17109 = 0u;
                                    _17124 = 0u;
                                    _17139 = 0u;
                                    _17154 = 0u;
                                    _17169 = 0u;
                                    _17184 = 0u;
                                    _17200 = _591;
                                    _17217 = _591;
                                    _17234 = _591;
                                    _17251 = _591;
                                    _17268 = _591;
                                    _17285 = _591;
                                    _17302 = _591;
                                    _17319 = _591;
                                    _17336 = _591;
                                    _17353 = _591;
                                    _17370 = _591;
                                    _17387 = _591;
                                    _17404 = _591;
                                    _17421 = _591;
                                    _17438 = _591;
                                    _17455 = _591;
                                    _17472 = _591;
                                    _17489 = _591;
                                    _17506 = _591;
                                    _17522 = _591;
                                    _17538 = _591;
                                    _17554 = _591;
                                    _17570 = _591;
                                    _17586 = _591;
                                    _17602 = _591;
                                    _17618 = _591;
                                    _17634 = _591;
                                    _17650 = _591;
                                    _17666 = _591;
                                    _17682 = _591;
                                    _17698 = _591;
                                    _17714 = _591;
                                    _17730 = _591;
                                    _17746 = _591;
                                    _17762 = _591;
                                    _17778 = _591;
                                    _17794 = _591;
                                    _18101 = false;
                                    _18123 = true;
                                    _18139 = false;
                                    _18156 = false;
                                }
                                else
                                {
                                    uint _1186 = _203 & 4294967040u;
                                    uint _1188 = _204 & 255u;
                                    uint _1189 = _1186 | 48u;
                                    precise float _1190 = _841 + _1016;
                                    uint _1191 = asuint(_1190);
                                    uint _1201 = (_1188 & 255u) << 16u;
                                    uint _1203 = min(((_1189 >> 16u) | _1201), 2097151u);
                                    uint _1206 = min((_1203 << 3u), 2147483584u) >> 2u;
                                    float2 _1213 = float2(0.0f, 0.0f);
                                    uint _1216 = asuint(_1213.x);
                                    uint _1226 = min((_205 + _1216), NULL_SLOT);
                                    uint _1236 = asuint(asfloat((1u)));
                                    precise float _1237 = _837 + _1018;
                                    uint _1238 = asuint(_1237);
                                    precise float _1239 = _836 + _1014;
                                    uint _1240 = asuint(_1239);
                                    bool _1242 = 4294967295u == _918;
                                    uint _1251 = uint((uint64_t(_203) | (uint64_t(_204 & 65535u) << 32ull)) >> 8ull);
                                    uint _1252 = countbits((WaveGetLaneIndex() >= 32u) ? 4294967295u : ((1u << (WaveGetLaneIndex() & 31u)) - 1u)) << 2u;
                                    uint _1259;
                                    uint _1644;
                                    uint _1261;
                                    uint _1264;
                                    uint _1266;
                                    uint _1268;
                                    uint _1270;
                                    uint _1272;
                                    uint _1274;
                                    uint _1276;
                                    uint _1278;
                                    uint _1280;
                                    uint _1282;
                                    uint _1284;
                                    uint _1286;
                                    uint _1288;
                                    uint _1290;
                                    uint _1292;
                                    uint _1294;
                                    uint _1296;
                                    uint _1298;
                                    uint _1300;
                                    uint _1302;
                                    uint _1304;
                                    uint _1306;
                                    uint _1308;
                                    uint _1310;
                                    uint _1312;
                                    uint _1314;
                                    uint _1316;
                                    uint _1318;
                                    uint _1320;
                                    uint _1322;
                                    uint _1324;
                                    uint _1326;
                                    uint _1328;
                                    uint _1330;
                                    uint _1332;
                                    uint _1334;
                                    bool _16730;
                                    bool _18100;
                                    uint _1256 = 0u;
                                    uint _1258 = 0u;
                                    uint _1260 = 0u;
                                    uint _1262 = 1176256512u;
                                    uint _1265 = 0u;
                                    uint _1267 = _1252;
                                    uint _1269 = 1176256512u;
                                    uint _1271 = 0u;
                                    uint _1273 = 0u;
                                    uint _1275 = 1176256512u;
                                    uint _1277 = 0u;
                                    uint _1279 = 0u;
                                    uint _1281 = _1191;
                                    uint _1283 = _1240;
                                    uint _1285 = 31u;
                                    uint _1287 = 0u;
                                    uint _1289 = 1176256512u;
                                    uint _1291 = 0u;
                                    uint _1293 = 0u;
                                    uint _1295 = 0u;
                                    uint _1297 = _1238;
                                    uint _1299 = _835;
                                    uint _1301 = _827;
                                    uint _1303 = _1236;
                                    uint _1305 = 0u;
                                    uint _1307 = 0u;
                                    uint _1309 = 0u;
                                    uint _1311 = 0u;
                                    uint _1313 = 0u;
                                    uint _1315 = _831;
                                    uint _1317 = _1251;
                                    uint _1319 = 0u;
                                    uint _1321 = _1236;
                                    uint _1323 = 0u;
                                    uint _1325 = 4294967295u;
                                    uint _1327 = 4294967295u;
                                    uint _1329 = 4294967295u;
                                    uint _1331 = 0u;
                                    uint _1333 = 0u;
                                    bool _1335;
                                    // Site 2 (console E 0x22F0, X 0x33C8): the walk as a host ray query of structure view 0 (t248).
                                    // Ray as the node test takes it at E: origin (_1191, _1240, _1238), direction (_835, _827, _831),
                                    // t max _1275, t min 0; mask _800 (0xD5: path B); back faces culled.
                                    // Non-opaque candidates run the console's body (from its record load to J) as it stands;
                                    // its structure reads are the candidate's fields.
                                    uint rq2_id = 0u;
                                    uint rq2_contrib = 0u;
                                    uint rq2_index = 0u;
                                    uint rq2_geom = 0u;
                                    uint rq2_prim = 0u;
                                    uint rq2_tri = RT_NONE;
                                    float3x4 rq2_o2w = (float3x4)0;
                                    bool rq2_hit = false;
                                    float rq2_t = 0.0f;
                                    float2 rq2_bary = float2(0.0f, 0.0f);
                                    bool rq2_front = false;
                                    // The pass count and the cap flag the stop in the loop below leaves (0 when the query runs no candidate).
                                    _1259 = 0u;
                                    _1644 = 0u;
                                    {
                                        float3 rq_o = float3(asfloat(_1191), asfloat(_1240), asfloat(_1238));
                                        float3 rq_d = float3(asfloat(_835), asfloat(_827), asfloat(_831));
                                        float rq_tmax = asfloat(_1275);
                                        if ((0.0f < rq_tmax) && !any(isnan(rq_o)) && !any(isnan(rq_d)))
                                        {
                                            RayDesc rq_ray = { rq_o, 0.0f, rq_d, rq_tmax };
                                            RayQuery<RAY_FLAG_CULL_BACK_FACING_TRIANGLES | RAY_FLAG_SKIP_PROCEDURAL_PRIMITIVES> rq;
                                            rq.TraceRayInline(scene0, RAY_FLAG_CULL_BACK_FACING_TRIANGLES | RAY_FLAG_SKIP_PROCEDURAL_PRIMITIVES, _800, rq_ray);
                                            while (rq.Proceed())
                                            {
                                                // The title's stop (console 0x24AC-0x24D4): a pass a candidate; at the cap (cb +0x1AC, _1008 <= the
                                                // count) the cap flag is all ones and the query ends.
                                                _1259 += 1u;
                                                if (_1008 <= _1259)
                                                {
                                                    _1644 = 4294967295u;
                                                    rq.Abort();
                                                    break;
                                                }
                                                float _3067 = rq.CandidateTriangleRayT();
                                                uint _3068 = asuint(_3067);
                                                float _3088 = rq.CandidateTriangleBarycentrics().x;
                                                uint _3089 = asuint(_3088);
                                                float _3080 = rq.CandidateTriangleBarycentrics().y;
                                                uint _3081 = asuint(_3080);
                                                uint _3092 = rq.CandidateTriangleFrontFace() ? 254u : 255u;
                                                uint _2513 = 1u;
                                                uint _2514 = 1u;
                                                uint _3074 = 0u;  // walk state, not read
                                                uint rqc_id = rq.CandidateInstanceID();
                                                uint rqc_contrib = rq.CandidateInstanceContributionToHitGroupIndex();
                                                uint rqc_geom = rq.CandidateGeometryIndex();
                                                uint rqc_prim = rq.CandidatePrimitiveIndex();
                                                uint _18002;
                                                uint _18004;
                                                uint _18006;
                                                uint _18008;
                                                uint _18010;
                                                uint _18012;
                                                uint _18014;
                                                uint _18016;
                                                uint _18018;
                                                uint _18020;
                                                uint _18022;
                                                uint _18024;
                                                uint _18026;
                                                uint _18028;
                                                uint _18030;
                                                uint _18032;
                                                bool _3095 = 0u != _2513;
                                                uint64_t _3097 = uint64_t(_2514 >> 3u) << 6ull;
                                                uint _3098 = uint(_3097);
                                                uint _3101 = _3098 + _1186;
                                                bool _3106 = 0u != _2514;
                                                uint _3107 = 52u | _3101;
                                                uint _3110 = (((_1188 + uint(_3097 >> 32ull)) + uint(_3101 < _3098)) & 255u) << 16u;
                                                uint _3112 = min(((_3107 >> 16u) | _3110), 2097151u);
                                                uint _3115 = min((_3112 << 3u), 2147483584u) >> 2u;
                                                float2 _3122 = float2(0.0f, 0.0f);
                                                uint _3125 = asuint(_3122.x);
                                                uint _3135 = min((_205 + _3125), NULL_SLOT);
                                                uint _3142 = (rqc_contrib);
                                                bool _3148 = _3095 ? (!_3106) : true;
                                                uint _3242;
                                                uint _3243;
                                                uint _3244;
                                                if (_3148)
                                                {
                                                    _3242 = 0u;
                                                    _3243 = _1331;
                                                    _3244 = _1333;
                                                }
                                                else
                                                {
                                                    uint _3149 = 60u | _3101;
                                                    uint _3153 = min(((_3149 >> 16u) | _3110), 2097151u);
                                                    uint _3156 = min((_3153 << 3u), 2147483584u) >> 2u;
                                                    float2 _3163 = float2(0.0f, 0.0f);
                                                    uint _3166 = asuint(_3163.x);
                                                    uint _3176 = min((_205 + _3166), NULL_SLOT);
                                                    uint _3183 = (0u);
                                                    uint64_t _3187 = uint64_t(_2513 >> 3u) << 6ull;
                                                    uint _3188 = uint(_3187);
                                                    uint _3190 = uint(_3187 >> 32ull);
                                                    uint64_t _3192 = uint64_t(asuint(asfloat(_3183))) << 8ull;
                                                    uint _3193 = uint(_3192);
                                                    uint _3196 = _3193 + _3188;
                                                    uint _3203 = 48u | _3196;
                                                    uint _3208 = min(((_3203 >> 16u) | ((((uint(_3192 >> 32ull) + _3190) + uint(_3095 && (_3106 && (_3196 < _3193)))) & 255u) << 16u)), 2097151u);
                                                    uint _3211 = min((_3208 << 3u), 2147483584u) >> 2u;
                                                    float2 _3218 = float2(0.0f, 0.0f);
                                                    uint _3221 = asuint(_3218.x);
                                                    uint _3231 = min((_205 + _3221), NULL_SLOT);
                                                    _3242 = asuint(asfloat(((rqc_geom << 8u)))) >> 8u;
                                                    _3243 = _3188;
                                                    _3244 = _3190;
                                                }
                                                uint _3245 = _3242 + (16383u & asuint(asfloat(_3142)));
                                                uint _3246 = _3245 * 116u;
                                                uint _3260 = _3246 + sh_202_576;
                                                uint _3270 = asuint(asfloat(h_ByteAddressBuffer_202_576.Load<uint>((((_3260 < sh_202_576) ? _3246 : _3260) >> 2u) * 4 + 0)));
                                                uint _3271 = 512u & _3270;
                                                bool _3272 = 0u == _3271;
                                                uint _4266;
                                                uint _4267;
                                                uint _4268;
                                                uint _4269;
                                                uint _4270;
                                                uint _4271;
                                                uint _4272;
                                                uint _4273;
                                                if (_3272)
                                                {
                                                    uint _3273 = 2048u & _3270;
                                                    bool _3275 = 0u == _3273;
                                                    uint _4213;
                                                    uint _4214;
                                                    uint _4215;
                                                    uint _4216;
                                                    if (_3275)
                                                    {
                                                        uint _3276 = 245760u & _3270;
                                                        bool _3278 = 0u == _3276;
                                                        uint _4080;
                                                        uint _4081;
                                                        uint _4082;
                                                        uint _4083;
                                                        uint _4084;
                                                        if (_3278)
                                                        {
                                                            bool _3279 = _1273 >= _882;
                                                            uint _18051;
                                                            uint _18052;
                                                            uint _18053;
                                                            uint _18054;
                                                            uint _18055;
                                                            if (_1242 ? _3279 : true)
                                                            {
                                                                _18051 = _1265;
                                                                _18052 = _3245;
                                                                _18053 = 4294967295u;
                                                                _18054 = _1262;
                                                                _18055 = _1273;
                                                            }
                                                            else
                                                            {
                                                                uint _3281 = _3246 + 4u;
                                                                uint _3295 = _3281 + sh_202_576;
                                                                uint _3306 = _3246 + 12u;
                                                                uint _3307 = _3306 + sh_202_576;
                                                                uint _3316 = _3246 + 16u;
                                                                uint _3317 = _3316 + sh_202_576;
                                                                uint _3326 = _3246 + 68u;
                                                                uint _3328 = _3326 + sh_202_576;
                                                                uint _3332 = ((_3328 < sh_202_576) ? _3326 : _3328) >> 2u;
                                                                float4 _3345 = asfloat(uint4(h_ByteAddressBuffer_202_576.Load<uint>(_3332 * 4 + 0), h_ByteAddressBuffer_202_576.Load<uint>((_3332 + 1u) * 4 + 0), h_ByteAddressBuffer_202_576.Load<uint>((_3332 + 2u) * 4 + 0), h_ByteAddressBuffer_202_576.Load<uint>((_3332 + 3u) * 4 + 0)));
                                                                float _3348 = _3345.z;
                                                                uint _3349 = asuint(_3348);
                                                                uint _3351 = _3246 + 84u;
                                                                uint _3352 = _3351 + sh_202_576;
                                                                float _3359 = asfloat(h_ByteAddressBuffer_202_576.Load<uint>((((_3352 < sh_202_576) ? _3351 : _3352) >> 2u) * 4 + 0));
                                                                uint _3470;
                                                                if (_3148)
                                                                {
                                                                    _3470 = 4294967295u;
                                                                }
                                                                else
                                                                {
                                                                    uint _3360 = 60u | _3101;
                                                                    uint _3361 = 7u & _2513;
                                                                    uint _3365 = min(((_3360 >> 16u) | _3110), 2097151u);
                                                                    uint _3368 = min((_3365 << 3u), 2147483584u) >> 2u;
                                                                    float2 _3375 = float2(0.0f, 0.0f);
                                                                    uint _3378 = asuint(_3375.x);
                                                                    uint _3388 = min((_205 + _3378), NULL_SLOT);
                                                                    uint _3395 = (0u);
                                                                    uint64_t _3402 = uint64_t(_2513 >> 3u) << 6ull;
                                                                    uint _3410 = (_1242 && (_3095 && (_3106 && (_3279 ? false : (2u > _3361))))) ? ((_3361 << 2u) + 52u) : 52u;
                                                                    uint _3411 = _3410 + uint(_3402);
                                                                    uint64_t _3420 = uint64_t(asuint(asfloat(_3395))) << 8ull;
                                                                    uint _3424 = _3411 + uint(_3420);
                                                                    uint _3437 = min(((_3424 >> 16u) | (((((uint(_3402 >> 32ull) + uint(_1242 && (_3095 && (_3106 && (_3279 ? false : (_3411 < _3410)))))) + uint(_3420 >> 32ull)) + uint(_1242 && (_3095 && (_3106 && (_3279 ? false : (_3424 < _3411)))))) & 255u) << 16u)), 2097151u);
                                                                    uint _3440 = min((_3437 << 3u), 2147483584u) >> 2u;
                                                                    float2 _3447 = float2(0.0f, 0.0f);
                                                                    uint _3450 = asuint(_3447.x);
                                                                    uint _3460 = min((_205 + _3450), NULL_SLOT);
                                                                    _3470 = asuint(asfloat((rqc_prim)));
                                                                }
                                                                precise float _3471 = 1.0f - _3088;
                                                                precise float _3473 = _3471 - _3080;
                                                                uint _3475 = min(((asuint(asfloat(h_ByteAddressBuffer_202_576.Load<uint>((((_3307 < sh_202_576) ? _3306 : _3307) >> 2u) * 4 + 0))) << 5u) >> 5u), TITLE_LIMIT);
                                                                uint _3477 = _3475;
                                                                uint _3481 = min((min(_3475, 2097151u) << 2u), 2147483584u);
                                                                uint _3488 = min(asuint(asfloat(view_shifts.Load<uint>((_3481 >> 2u) * 4 + 0))), 2147483584u) >> 2u;
                                                                float2 _3495 = asfloat(uint2(heap_ByteAddressBuffer(NonUniformResourceIndex(_3477)).Load<uint>(_3488 * 4 + 0), heap_ByteAddressBuffer(NonUniformResourceIndex(_3477)).Load<uint>((_3488 + 1u) * 4 + 0)));
                                                                uint _3504 = (((asuint(_3495.x) << 4u) & 2097136u) | 12u);
                                                                uint _3506 = (_3470 << 2u) + _3504;
                                                                uint _3511 = asuint(asfloat(view_shifts.Load<uint>((_3481 >> 2u) * 4 + 0)));
                                                                uint _3512 = _3506 + _3511;
                                                                uint _3520 = asuint(asfloat(heap_ByteAddressBuffer(NonUniformResourceIndex(_3477)).Load<uint>((min(((_3512 < _3511) ? _3506 : _3512), 2147483584u) >> 2u) * 4 + 0)));
                                                                uint _3529 = asuint(asfloat(view_shifts.Load<uint>((_3481 >> 2u) * 4 + 0)));
                                                                uint _3530 = 12u + (32752u & (_3520 >> 17u));
                                                                uint _3531 = _3530 + _3529;
                                                                uint _3535 = ((_3531 < _3529) ? _3530 : _3531) >> 2u;
                                                                float2 _3542 = asfloat(uint2(heap_ByteAddressBuffer(NonUniformResourceIndex(_3477)).Load<uint>(_3535 * 4 + 0), heap_ByteAddressBuffer(NonUniformResourceIndex(_3477)).Load<uint>((_3535 + 1u) * 4 + 0)));
                                                                uint _3553 = (asuint(_3495.y) << 2u);
                                                                uint _3556 = (_3504 + _3553) + ((((asuint(_3542.x) << 2u) & 65536u) | (65535u & asuint(_3542.y))) << 1u);
                                                                uint _3559 = _3556 + (254u & (_3520 << 1u));
                                                                uint _3560 = 2147483644u & _3559;
                                                                uint _3566 = asuint(asfloat(view_shifts.Load<uint>((_3481 >> 2u) * 4 + 0)));
                                                                uint _3567 = _3560 + _3566;
                                                                uint _3575 = asuint(asfloat(heap_ByteAddressBuffer(NonUniformResourceIndex(_3477)).Load<uint>((min(((_3567 < _3566) ? _3560 : _3567), 2147483584u) >> 2u) * 4 + 0)));
                                                                uint _3583 = _3556 + (254u & (_3520 >> 6u));
                                                                uint _3586 = (_1242 && (_3279 ? false : (1u == (1u & (_3559 >> 1u))))) ? (_3575 >> 16u) : (65535u & _3575);
                                                                uint _3587 = 2147483644u & _3583;
                                                                uint _3592 = asuint(asfloat(view_shifts.Load<uint>((_3481 >> 2u) * 4 + 0)));
                                                                uint _3593 = _3587 + _3592;
                                                                uint _3601 = asuint(asfloat(heap_ByteAddressBuffer(NonUniformResourceIndex(_3477)).Load<uint>((min(((_3593 < _3592) ? _3587 : _3593), 2147483584u) >> 2u) * 4 + 0)));
                                                                uint _3608 = _3556 + (254u & (_3520 >> 13u));
                                                                uint _3610 = 2147483644u & _3608;
                                                                uint _3618 = asuint(asfloat(view_shifts.Load<uint>((_3481 >> 2u) * 4 + 0)));
                                                                uint _3619 = _3610 + _3618;
                                                                uint _3627 = asuint(asfloat(heap_ByteAddressBuffer(NonUniformResourceIndex(_3477)).Load<uint>((min(((_3619 < _3618) ? _3610 : _3619), 2147483584u) >> 2u) * 4 + 0)));
                                                                uint _3632 = (asuint(asfloat(h_ByteAddressBuffer_202_576.Load<uint>((((_3317 < sh_202_576) ? _3316 : _3317) >> 2u) * 4 + 0))) << 5u);
                                                                uint _3635 = min((_3632 >> 5u), TITLE_LIMIT);
                                                                uint _3636 = _3635;
                                                                uint _3640 = min((min(_3635, 2097151u) << 2u), 2147483584u);
                                                                uint _3645 = asuint(asfloat(view_shifts.Load<uint>((_3640 >> 2u) * 4 + 0)));
                                                                uint _3646 = 12u + _3645;
                                                                uint _3654 = asuint(asfloat(heap_ByteAddressBuffer(NonUniformResourceIndex(_3636)).Load<uint>((((_3646 < _3645) ? 12u : _3646) >> 2u) * 4 + 0)));
                                                                uint _3657 = (_3654 >> 3u);
                                                                uint _3658 = (_3654 >> 7u);
                                                                uint _3664 = (_1242 && (_3279 ? false : (1u == (1u & (_3608 >> 1u))))) ? (_3627 >> 16u) : (65535u & _3627);
                                                                uint _3667 = 60u & _3657;
                                                                uint _3668 = 33554428u & _3658;
                                                                bool _3671 = _1242 && (_3279 ? false : (1u == (1u & (asuint(asfloat(h_ByteAddressBuffer_202_576.Load<uint>((((_3295 < sh_202_576) ? _3281 : _3295) >> 2u) * 4 + 0))) >> 6u))));
                                                                bool _3674 = 2u == (15u & _3654);
                                                                uint _3678 = (_3667 << 8u) >> 8u;
                                                                uint _3680 = ((((_3671 ? _3664 : _3586) << 8u) >> 8u) * _3678) + _3668;
                                                                uint _3702;
                                                                uint _3703;
                                                                if (_3674)
                                                                {
                                                                    uint _3685 = asuint(asfloat(view_shifts.Load<uint>((_3640 >> 2u) * 4 + 0)));
                                                                    uint _3686 = _3680 + _3685;
                                                                    uint _3690 = ((_3686 < _3685) ? _3680 : _3686) >> 2u;
                                                                    float2 _3697 = asfloat(uint2(heap_ByteAddressBuffer(NonUniformResourceIndex(_3636)).Load<uint>(_3690 * 4 + 0), heap_ByteAddressBuffer(NonUniformResourceIndex(_3636)).Load<uint>((_3690 + 1u) * 4 + 0)));
                                                                    _3702 = asuint(_3697.x);
                                                                    _3703 = asuint(_3697.y);
                                                                }
                                                                else
                                                                {
                                                                    _3702 = _3680;
                                                                    _3703 = _3667;
                                                                }
                                                                uint _3746;
                                                                uint _3747;
                                                                uint _3748;
                                                                if (_3674)
                                                                {
                                                                    _3746 = _3702;
                                                                    _3747 = _3703;
                                                                    _3748 = _3586;
                                                                }
                                                                else
                                                                {
                                                                    uint _3708 = asuint(asfloat(view_shifts.Load<uint>((_3640 >> 2u) * 4 + 0)));
                                                                    uint _3709 = _3702 + _3708;
                                                                    uint _3717 = asuint(asfloat(heap_ByteAddressBuffer(NonUniformResourceIndex(_3636)).Load<uint>((min(((_3709 < _3708) ? _3702 : _3709), 2147483584u) >> 2u) * 4 + 0)));
                                                                    precise float _3722 = float(int(uint(int((_3717 & 65535u) << 16u) >> int(16u)))) / 32767.0f;
                                                                    precise float _3730 = float(int(uint(int(((_3717 >> 16u) & 65535u) << 16u) >> int(16u)))) / 32767.0f;
                                                                    uint _3732 = 124u + _3708;
                                                                    float _3740 = asfloat(heap_ByteAddressBuffer(NonUniformResourceIndex(_3636)).Load<uint>((((_3732 < _3708) ? 124u : _3732) >> 2u) * 4 + 0));
                                                                    precise float _3742 = _3740 * max(_3722, -1.0f);
                                                                    precise float _3744 = _3740 * max(_3730, -1.0f);
                                                                    _3746 = asuint(_3742);
                                                                    _3747 = asuint(_3744);
                                                                    _3748 = asuint(_3740);
                                                                }
                                                                uint _3752 = (_3678 * ((((_1242 && (_3279 ? false : (1u == (1u & (_3583 >> 1u))))) ? (_3601 >> 16u) : (65535u & _3601)) << 8u) >> 8u)) + _3668;
                                                                uint _3774;
                                                                uint _3775;
                                                                if (_3674)
                                                                {
                                                                    uint _3757 = asuint(asfloat(view_shifts.Load<uint>((_3640 >> 2u) * 4 + 0)));
                                                                    uint _3758 = _3752 + _3757;
                                                                    uint _3762 = ((_3758 < _3757) ? _3752 : _3758) >> 2u;
                                                                    float2 _3769 = asfloat(uint2(heap_ByteAddressBuffer(NonUniformResourceIndex(_3636)).Load<uint>(_3762 * 4 + 0), heap_ByteAddressBuffer(NonUniformResourceIndex(_3636)).Load<uint>((_3762 + 1u) * 4 + 0)));
                                                                    _3774 = asuint(_3769.x);
                                                                    _3775 = asuint(_3769.y);
                                                                }
                                                                else
                                                                {
                                                                    _3774 = _3752;
                                                                    _3775 = _3748;
                                                                }
                                                                uint _3816;
                                                                uint _3817;
                                                                uint _3818;
                                                                if (_3674)
                                                                {
                                                                    _3816 = _3774;
                                                                    _3817 = _3775;
                                                                    _3818 = _3668;
                                                                }
                                                                else
                                                                {
                                                                    uint _3780 = asuint(asfloat(view_shifts.Load<uint>((_3640 >> 2u) * 4 + 0)));
                                                                    uint _3781 = _3774 + _3780;
                                                                    uint _3789 = asuint(asfloat(heap_ByteAddressBuffer(NonUniformResourceIndex(_3636)).Load<uint>((min(((_3781 < _3780) ? _3774 : _3781), 2147483584u) >> 2u) * 4 + 0)));
                                                                    precise float _3794 = float(int(uint(int((_3789 & 65535u) << 16u) >> int(16u)))) / 32767.0f;
                                                                    precise float _3801 = float(int(uint(int(((_3789 >> 16u) & 65535u) << 16u) >> int(16u)))) / 32767.0f;
                                                                    uint _3803 = 124u + _3780;
                                                                    float _3810 = asfloat(heap_ByteAddressBuffer(NonUniformResourceIndex(_3636)).Load<uint>((((_3803 < _3780) ? 124u : _3803) >> 2u) * 4 + 0));
                                                                    precise float _3812 = _3810 * max(_3794, -1.0f);
                                                                    precise float _3814 = _3810 * max(_3801, -1.0f);
                                                                    _3816 = asuint(_3812);
                                                                    _3817 = asuint(_3814);
                                                                    _3818 = asuint(_3810);
                                                                }
                                                                uint _3822 = (_3678 * (((_3671 ? _3586 : _3664) << 8u) >> 8u)) + _3668;
                                                                uint _3844;
                                                                uint _3845;
                                                                if (_3674)
                                                                {
                                                                    uint _3827 = asuint(asfloat(view_shifts.Load<uint>((_3640 >> 2u) * 4 + 0)));
                                                                    uint _3828 = _3822 + _3827;
                                                                    uint _3832 = ((_3828 < _3827) ? _3822 : _3828) >> 2u;
                                                                    float2 _3839 = asfloat(uint2(heap_ByteAddressBuffer(NonUniformResourceIndex(_3636)).Load<uint>(_3832 * 4 + 0), heap_ByteAddressBuffer(NonUniformResourceIndex(_3636)).Load<uint>((_3832 + 1u) * 4 + 0)));
                                                                    _3844 = asuint(_3839.x);
                                                                    _3845 = asuint(_3839.y);
                                                                }
                                                                else
                                                                {
                                                                    _3844 = _3818;
                                                                    _3845 = _3627;
                                                                }
                                                                uint _3885;
                                                                uint _3886;
                                                                if (_3674)
                                                                {
                                                                    _3885 = _3844;
                                                                    _3886 = _3845;
                                                                }
                                                                else
                                                                {
                                                                    uint _3850 = asuint(asfloat(view_shifts.Load<uint>((_3640 >> 2u) * 4 + 0)));
                                                                    uint _3851 = _3822 + _3850;
                                                                    uint _3859 = asuint(asfloat(heap_ByteAddressBuffer(NonUniformResourceIndex(_3636)).Load<uint>((((_3851 < _3850) ? _3822 : _3851) >> 2u) * 4 + 0)));
                                                                    precise float _3864 = float(int(uint(int((_3859 & 65535u) << 16u) >> int(16u)))) / 32767.0f;
                                                                    precise float _3871 = float(int(uint(int(((_3859 >> 16u) & 65535u) << 16u) >> int(16u)))) / 32767.0f;
                                                                    uint _3873 = 124u + _3850;
                                                                    float _3880 = asfloat(heap_ByteAddressBuffer(NonUniformResourceIndex(_3636)).Load<uint>((((_3873 < _3850) ? 124u : _3873) >> 2u) * 4 + 0));
                                                                    precise float _3881 = _3880 * max(_3864, -1.0f);
                                                                    precise float _3883 = _3880 * max(_3871, -1.0f);
                                                                    _3885 = asuint(_3881);
                                                                    _3886 = asuint(_3883);
                                                                }
                                                                uint _3887 = _3246 + 52u;
                                                                uint _3901 = _3887 + sh_202_576;
                                                                precise float _3912 = _1239 * _1239;
                                                                precise float _3914 = _3088 * asfloat(_3816);
                                                                precise float _3916 = _3088 * asfloat(_3817);
                                                                precise float _3917 = _1190 * _1190;
                                                                precise float _3918 = _3917 + _3912;
                                                                precise float _3920 = _3473 * asfloat(_3746);
                                                                precise float _3921 = _3920 + _3914;
                                                                precise float _3923 = _3473 * asfloat(_3747);
                                                                precise float _3924 = _3923 + _3916;
                                                                precise float _3926 = 0.0f + asfloat(_985);
                                                                precise float _3927 = _1237 * _1237;
                                                                precise float _3928 = _3927 + _3918;
                                                                precise float _3930 = _3080 * asfloat(_3885);
                                                                precise float _3931 = _3930 + _3921;
                                                                precise float _3933 = _3080 * asfloat(_3886);
                                                                precise float _3934 = _3933 + _3924;
                                                                precise float _3936 = sqrt(_3928) * 0.0f;
                                                                precise float _3937 = _3936 + 0.0f;
                                                                precise float _3938 = _3345.x * _3931;
                                                                precise float _3939 = _3938 + _3348;
                                                                precise float _3941 = _3345.y * _3934;
                                                                precise float _3942 = _3941 + _3345.w;
                                                                precise float _3943 = _3926 * _3067;
                                                                precise float _3944 = _3943 + _3937;
                                                                uint _3945 = asuint(asfloat(h_ByteAddressBuffer_202_576.Load<uint>((((_3901 < sh_202_576) ? _3887 : _3901) >> 2u) * 4 + 0))) << 5u;
                                                                uint _3949;
                                                                // The lane's own texture (on the console a waterfall loop over the wave's textures).
                                                                {
                                                                    uint _3950 = _3945;
                                                                    uint _3957_dummy_parameter;
                                                                    uint2 _3957 = spvTextureSize(heap_Texture2D_float4(NonUniformResourceIndex((min((_3950 >> 5u), TITLE_LIMIT)))), 0u, _3957_dummy_parameter);
                                                                    uint _3960 = _3957.x - 1u;
                                                                    _3949 = ((_3960 << 30u) >> 30u) | ((((_3960 >> 2u) & 16383u) | ((_3957.y - 1u) << 14u)) << 2u);
                                                                }
                                                                uint _3996;
                                                                // The lane's own texture (on the console a waterfall loop over the wave's textures).
                                                                {
                                                                    uint _3979 = _3945;
                                                                    uint _3986_dummy_parameter;
                                                                    uint2 _3986 = spvTextureSize(heap_Texture2D_float4(NonUniformResourceIndex((min((_3979 >> 5u), TITLE_LIMIT)))), 0u, _3986_dummy_parameter);
                                                                    _3996 = (((((_3986.x - 1u) >> 2u) & 16383u) | ((_3986.y - 1u) << 14u)) >> 14u) & 65535u;
                                                                }
                                                                uint _4015;
                                                                // The lane's own texture (on the console a waterfall loop over the wave's textures).
                                                                {
                                                                    uint _4002 = _3945;
                                                                    uint _4009;
                                                                    spvTextureSize(heap_Texture2D_float4(NonUniformResourceIndex((min((_4002 >> 5u), TITLE_LIMIT)))), 0u, _4009);
                                                                    _4015 = ((2415923116u | ((_4009 - 1u) << 16u)) >> 12u) & 15u;
                                                                }
                                                                uint _4018 = _4015 & 31u;
                                                                float _4021 = float(int((_3996 + 1u) >> _4018));
                                                                float _4023 = float(int((((_3949 << 16u) >> 16u) + 1u) >> _4018));
                                                                precise float _4031 = _3944 + _3944;
                                                                precise float _4034 = (-1.0f) + log2(min(_4023, _4021));
                                                                precise float _4035 = (-5.0f) + _4034;
                                                                precise float _4038 = 7.0f + log2(_4031);
                                                                float _4044 = max(0.0f, _4035);
                                                                float _4049 = max(0.0f, _4038);
                                                                float4 _4065 = heap_Texture2D_float4(NonUniformResourceIndex((min((_3945 >> 5u), TITLE_LIMIT)))).SampleLevel(_68, float2(_3939, _3942), min(_4049, _4044));
                                                                float _4067 = _4065.w;
                                                                _18051 = _1265;
                                                                _18052 = asuint(_3939);
                                                                _18053 = (_1242 && (_3279 ? false : (_4067 >= _3359))) ? 4294967295u : 0u;
                                                                _18054 = _1262;
                                                                _18055 = _1273 + uint(_1242 && (_3279 ? false : (!(_4067 >= _3359))));
                                                            }
                                                            _4080 = _18051;
                                                            _4081 = _18052;
                                                            _4082 = _18053;
                                                            _4083 = _18054;
                                                            _4084 = _18055;
                                                        }
                                                        else
                                                        {
                                                            _4080 = _3270;
                                                            _4081 = _3245;
                                                            _4082 = _3276;
                                                            _4083 = _3243;
                                                            _4084 = _3244;
                                                        }
                                                        uint _18045;
                                                        uint _18046;
                                                        uint _18047;
                                                        uint _18048;
                                                        if (_3278)
                                                        {
                                                            _18045 = _4080;
                                                            _18046 = _4082;
                                                            _18047 = _4083;
                                                            _18048 = _4084;
                                                        }
                                                        else
                                                        {
                                                            uint _4085 = 131072u & _4080;
                                                            uint _4088 = (_4085 << 14u) | _1265;
                                                            uint _4207;
                                                            uint _4208;
                                                            if (_3067 < asfloat(_1262))
                                                            {
                                                                uint _18049;
                                                                uint _18050;
                                                                if (0u == _4085)
                                                                {
                                                                    uint _4196;
                                                                    if (_3148)
                                                                    {
                                                                        _4196 = 4294967295u;
                                                                    }
                                                                    else
                                                                    {
                                                                        uint _4092 = 60u | _3101;
                                                                        uint _4093 = 7u & _2513;
                                                                        uint _4097 = min(((_4092 >> 16u) | _3110), 2097151u);
                                                                        uint _4100 = min((_4097 << 3u), 2147483584u) >> 2u;
                                                                        float2 _4107 = float2(0.0f, 0.0f);
                                                                        uint _4110 = asuint(_4107.x);
                                                                        uint _4120 = min((_205 + _4110), NULL_SLOT);
                                                                        uint _4127 = (0u);
                                                                        uint64_t _4134 = uint64_t(_2513 >> 3u) << 6ull;
                                                                        uint _4140 = (_3095 && (_3106 && (2u > _4093))) ? ((_4093 << 2u) + 52u) : 52u;
                                                                        uint _4141 = _4140 + uint(_4134);
                                                                        uint64_t _4148 = uint64_t(asuint(asfloat(_4127))) << 8ull;
                                                                        uint _4152 = _4141 + uint(_4148);
                                                                        uint _4163 = min(((_4152 >> 16u) | (((((uint(_4134 >> 32ull) + uint(_3095 && (_3106 && (_4141 < _4140)))) + uint(_4148 >> 32ull)) + uint(_3095 && (_3106 && (_4152 < _4141)))) & 255u) << 16u)), 2097151u);
                                                                        uint _4166 = min((_4163 << 3u), 2147483584u) >> 2u;
                                                                        float2 _4173 = float2(0.0f, 0.0f);
                                                                        uint _4176 = asuint(_4173.x);
                                                                        uint _4186 = min((_205 + _4176), NULL_SLOT);
                                                                        _4196 = asuint(asfloat((rqc_prim)));
                                                                    }
                                                                    _18049 = (((_4088 & 2147483648u) | _4081) | (2147450880u & (_4196 << 15u))) | 16384u;
                                                                    _18050 = _3068;
                                                                }
                                                                else
                                                                {
                                                                    _18049 = _4088;
                                                                    _18050 = _3068;
                                                                }
                                                                _4207 = _18049;
                                                                _4208 = _18050;
                                                            }
                                                            else
                                                            {
                                                                _4207 = _4088;
                                                                _4208 = _1262;
                                                            }
                                                            _18045 = _4207;
                                                            _18046 = 0u;
                                                            _18047 = _4208;
                                                            _18048 = _1273;
                                                        }
                                                        _4213 = _18045;
                                                        _4214 = _18046;
                                                        _4215 = _18047;
                                                        _4216 = _18048;
                                                    }
                                                    else
                                                    {
                                                        _4213 = _3270;
                                                        _4214 = _3273;
                                                        _4215 = _3243;
                                                        _4216 = _3244;
                                                    }
                                                    uint _18037;
                                                    uint _18038;
                                                    uint _18039;
                                                    uint _18040;
                                                    uint _18041;
                                                    uint _18042;
                                                    uint _18043;
                                                    uint _18044;
                                                    if (_3275)
                                                    {
                                                        _18037 = _4215;
                                                        _18038 = _4213;
                                                        _18039 = _4216;
                                                        _18040 = _1287;
                                                        _18041 = _1289;
                                                        _18042 = _4214;
                                                        _18043 = _4215;
                                                        _18044 = _4216;
                                                    }
                                                    else
                                                    {
                                                        uint _4258;
                                                        uint _4259;
                                                        if (_3067 < asfloat(_1289))
                                                        {
                                                            uint _4219 = 48u | _3101;
                                                            uint _4222 = min(((_4219 >> 16u) | _3110), 2097151u);
                                                            uint _4225 = min((_4222 << 3u), 2147483584u) >> 2u;
                                                            float2 _4232 = float2(0.0f, 0.0f);
                                                            uint _4235 = asuint(_4232.x);
                                                            uint _4245 = min((_205 + _4235), NULL_SLOT);
                                                            _4258 = 1u + (1023u & asuint(asfloat((rqc_id))));
                                                            _4259 = _3068;
                                                        }
                                                        else
                                                        {
                                                            _4258 = _1287;
                                                            _4259 = _1289;
                                                        }
                                                        _18037 = _1262;
                                                        _18038 = _1265;
                                                        _18039 = _1273;
                                                        _18040 = _4258;
                                                        _18041 = _4259;
                                                        _18042 = 0u;
                                                        _18043 = _1262;
                                                        _18044 = _1273;
                                                    }
                                                    _4266 = _18037;
                                                    _4267 = _18038;
                                                    _4268 = _18039;
                                                    _4269 = _18040;
                                                    _4270 = _18041;
                                                    _4271 = _18042;
                                                    _4272 = _18043;
                                                    _4273 = _18044;
                                                }
                                                else
                                                {
                                                    _4266 = _1262;
                                                    _4267 = _1265;
                                                    _4268 = _1273;
                                                    _4269 = _1287;
                                                    _4270 = _1289;
                                                    _4271 = _3271;
                                                    _4272 = _3243;
                                                    _4273 = _3244;
                                                }
                                                uint _4315;
                                                uint _4316;
                                                uint _4317;
                                                if (_3272)
                                                {
                                                    _4315 = _1269;
                                                    _4316 = _1285;
                                                    _4317 = _4271;
                                                }
                                                else
                                                {
                                                    uint _18034;
                                                    uint _18035;
                                                    if (_3067 < asfloat(_1269))
                                                    {
                                                        uint _4276 = 48u | _3101;
                                                        uint _4279 = min(((_4276 >> 16u) | _3110), 2097151u);
                                                        uint _4282 = min((_4279 << 3u), 2147483584u) >> 2u;
                                                        float2 _4289 = float2(0.0f, 0.0f);
                                                        uint _4292 = asuint(_4289.x);
                                                        uint _4302 = min((_205 + _4292), NULL_SLOT);
                                                        _18034 = _3068;
                                                        _18035 = 1023u & asuint(asfloat((rqc_id)));
                                                    }
                                                    else
                                                    {
                                                        _18034 = _1269;
                                                        _18035 = _1285;
                                                    }
                                                    _4315 = _18034;
                                                    _4316 = _18035;
                                                    _4317 = 0u;
                                                }
                                                bool _4318 = 4294967295u == _4317;
                                                _18002 = _4266;
                                                _18004 = _4267;
                                                _18006 = _4315;
                                                _18008 = _4268;
                                                _18010 = _4318 ? _3068 : _1275;
                                                _18012 = _4318 ? _3089 : _1277;
                                                _18014 = _4318 ? _3081 : _1279;
                                                _18016 = _4316;
                                                _18018 = _4269;
                                                _18020 = _4270;
                                                _18022 = _4318 ? _3092 : _1291;
                                                _18024 = _4318 ? _2513 : _1293;
                                                _18026 = _4318 ? _2514 : _1295;
                                                _18028 = _3074;
                                                _18030 = _4272;
                                                _18032 = _4273;
                                                _1262 = _18002;
                                                _1265 = _18004;
                                                _1269 = _18006;
                                                _1273 = _18008;
                                                _1285 = _18016;
                                                _1287 = _18018;
                                                _1289 = _18020;
                                                _1331 = _18030;
                                                _1333 = _18032;
                                                if (_4318)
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
                                                rq12_prim = rq.CommittedPrimitiveIndex();
                                                rq2_tri = rt_triangle(rt_instances0.Load(4u * rq.CommittedInstanceIndex()), rq.CommittedGeometryIndex(), rq.CommittedPrimitiveIndex());
                                                rq2_o2w = rq.CommittedObjectToWorld3x4();
                                            }
                                        }
                                    }
                                    // At X: the committed hit (t, barycentrics, hit kind, the pointers as status 1), or the
                                    // values at E; the body's records as it left them; the cap flag _1644 as the stop left it (the pass count _1259 is not read).
                                    _1264 = _1262;
                                    _1266 = _1265;
                                    _1270 = _1269;
                                    _1286 = _1285;
                                    _1288 = _1287;
                                    _1290 = _1289;
                                    _1276 = rq2_hit ? asuint(rq2_t) : _1275;
                                    _1278 = rq2_hit ? asuint(rq2_bary.x) : _1277;
                                    _1280 = rq2_hit ? asuint(rq2_bary.y) : _1279;
                                    _1292 = rq2_hit ? (rq2_front ? 254u : 255u) : _1291;
                                    _1294 = rq2_hit ? 1u : _1293;
                                    _1296 = rq2_hit ? 1u : _1295;
                                    _1310 = _1309;  // walk state, not read (dead in the compiled program)
                                    _1320 = _1319;  // walk state, not read (dead in the compiled program)
                                    _16730 = true;
                                    _18100 = false;
                                    uint _16928;
                                    uint _16943;
                                    uint _16958;
                                    uint _16973;
                                    uint _16988;
                                    uint _17003;
                                    uint _17018;
                                    uint _17033;
                                    uint _17048;
                                    uint _17063;
                                    uint _17078;
                                    uint _17093;
                                    uint _17108;
                                    uint _17123;
                                    uint _17138;
                                    uint _17153;
                                    uint _17168;
                                    uint _17183;
                                    uint _17199;
                                    uint _17216;
                                    uint _17233;
                                    uint _17250;
                                    uint _17267;
                                    uint _17284;
                                    uint _17301;
                                    uint _17318;
                                    uint _17335;
                                    uint _17352;
                                    uint _17369;
                                    uint _17386;
                                    uint _17403;
                                    uint _17420;
                                    uint _17437;
                                    uint _17454;
                                    uint _17471;
                                    uint _17488;
                                    uint _17505;
                                    uint _17521;
                                    uint _17537;
                                    uint _17553;
                                    uint _17569;
                                    uint _17585;
                                    uint _17601;
                                    uint _17617;
                                    uint _17633;
                                    uint _17649;
                                    uint _17665;
                                    uint _17681;
                                    uint _17697;
                                    uint _17713;
                                    uint _17729;
                                    uint _17745;
                                    uint _17761;
                                    uint _17777;
                                    uint _17793;
                                    bool _18122;
                                    bool _18138;
                                    bool _18155;
                                    if (_16730)
                                    {
                                        float _4439 = asfloat(_1276);
                                        uint _4442 = (asfloat(_1270) <= _4439) ? _1286 : 31u;
                                        uint _4447 = uint(10000.0f <= _4439);
                                        uint _4450 = (asfloat(_1264) < _4439) ? _1266 : 0u;
                                        bool _4451 = 0u != _1294;
                                        bool _4453 = 4294967295u == _1644;
                                        bool _4454 = 0u != (_4451 ? ((4u > (4u & _1294)) ? 1u : 2u) : 0u);
                                        uint _16927;
                                        uint _16942;
                                        uint _16957;
                                        uint _16972;
                                        uint _16987;
                                        uint _17002;
                                        uint _17017;
                                        uint _17032;
                                        uint _17047;
                                        uint _17062;
                                        uint _17077;
                                        uint _17092;
                                        uint _17107;
                                        uint _17122;
                                        uint _17137;
                                        uint _17152;
                                        uint _17167;
                                        uint _17182;
                                        uint _17198;
                                        uint _17215;
                                        uint _17232;
                                        uint _17249;
                                        uint _17266;
                                        uint _17283;
                                        uint _17300;
                                        uint _17317;
                                        uint _17334;
                                        uint _17351;
                                        uint _17368;
                                        uint _17385;
                                        uint _17402;
                                        uint _17419;
                                        uint _17436;
                                        uint _17453;
                                        uint _17470;
                                        uint _17487;
                                        uint _17504;
                                        uint _17520;
                                        uint _17536;
                                        uint _17552;
                                        uint _17568;
                                        uint _17584;
                                        uint _17600;
                                        uint _17616;
                                        uint _17632;
                                        uint _17648;
                                        uint _17664;
                                        uint _17680;
                                        uint _17696;
                                        uint _17712;
                                        uint _17728;
                                        uint _17744;
                                        uint _17760;
                                        uint _17776;
                                        uint _17792;
                                        bool _18121;
                                        bool _18137;
                                        bool _18154;
                                        if (_4453 ? false : (!_4454))
                                        {
                                            _16927 = _4450;
                                            _16942 = _4442;
                                            _16957 = 4294967295u;
                                            _16972 = _882;
                                            _16987 = 0u;
                                            _17002 = 4294967295u;
                                            _17017 = 4294967295u;
                                            _17032 = 0u;
                                            _17047 = 4294967295u;
                                            _17062 = 0u;
                                            _17077 = 3212836864u;
                                            _17092 = 0u;
                                            _17107 = 0u;
                                            _17122 = _4447;
                                            _17137 = 0u;
                                            _17152 = 0u;
                                            _17167 = 0u;
                                            _17182 = _1320;
                                            _17198 = _591;
                                            _17215 = _591;
                                            _17232 = _591;
                                            _17249 = _591;
                                            _17266 = _591;
                                            _17283 = _591;
                                            _17300 = _591;
                                            _17317 = _591;
                                            _17334 = _591;
                                            _17351 = _591;
                                            _17368 = _591;
                                            _17385 = _591;
                                            _17402 = _591;
                                            _17419 = _591;
                                            _17436 = _591;
                                            _17453 = _591;
                                            _17470 = _591;
                                            _17487 = _591;
                                            _17504 = _591;
                                            _17520 = _591;
                                            _17536 = _591;
                                            _17552 = _591;
                                            _17568 = _591;
                                            _17584 = _591;
                                            _17600 = _591;
                                            _17616 = _591;
                                            _17632 = _591;
                                            _17648 = _591;
                                            _17664 = _591;
                                            _17680 = _591;
                                            _17696 = _591;
                                            _17712 = _591;
                                            _17728 = _591;
                                            _17744 = _591;
                                            _17760 = _591;
                                            _17776 = _591;
                                            _17792 = _591;
                                            _18121 = true;
                                            _18137 = false;
                                            _18154 = false;
                                        }
                                        else
                                        {
                                            uint64_t _4459 = uint64_t(_1296 >> 3u) << 6ull;
                                            uint _4460 = uint(_4459);
                                            uint _4463 = _4460 + _1186;
                                            bool _4464 = _4463 < _4460;
                                            uint _4467 = _1188 + uint(_4459 >> 32ull);
                                            uint _4469 = _4467 + uint(_4453 ? _4464 : (_4454 && _4464));
                                            bool _4470 = 0u != _1296;
                                            uint _4471 = 52u | _4463;
                                            uint _4474 = (_4469 & 255u) << 16u;
                                            uint _4476 = min(((_4471 >> 16u) | _4474), 2097151u);
                                            uint _4479 = min((_4476 << 3u), 2147483584u) >> 2u;
                                            float2 _4486 = float2(0.0f, 0.0f);
                                            uint _4489 = asuint(_4486.x);
                                            uint _4499 = min((_205 + _4489), NULL_SLOT);
                                            uint _4506 = (rq2_contrib);
                                            bool _4512 = _4451 ? (!_4470) : true;
                                            bool _4514 = _4453 ? _4512 : (_4454 ? _4512 : true);
                                            uint _4610;
                                            uint _4611;
                                            if (_4514)
                                            {
                                                _4610 = 0u;
                                                _4611 = 0u;
                                            }
                                            else
                                            {
                                                uint _4515 = 60u | _4463;
                                                uint _4519 = min(((_4515 >> 16u) | _4474), 2097151u);
                                                uint _4522 = min((_4519 << 3u), 2147483584u) >> 2u;
                                                float2 _4529 = float2(0.0f, 0.0f);
                                                uint _4532 = asuint(_4529.x);
                                                uint _4542 = min((_205 + _4532), NULL_SLOT);
                                                uint _4549 = (0u);
                                                uint64_t _4553 = uint64_t(_1294 >> 3u) << 6ull;
                                                uint _4556 = uint(_4553 >> 32ull);
                                                uint64_t _4558 = uint64_t(asuint(asfloat(_4549))) << 8ull;
                                                uint _4559 = uint(_4558);
                                                uint _4562 = _4559 + uint(_4553);
                                                bool _4565 = _4451 && (_4470 && (_4562 < _4559));
                                                uint _4571 = 48u | _4562;
                                                uint _4576 = min(((_4571 >> 16u) | ((((uint(_4558 >> 32ull) + _4556) + uint(_4453 ? _4565 : (_4454 && _4565))) & 255u) << 16u)), 2097151u);
                                                uint _4579 = min((_4576 << 3u), 2147483584u) >> 2u;
                                                float2 _4586 = float2(0.0f, 0.0f);
                                                uint _4589 = asuint(_4586.x);
                                                uint _4599 = min((_205 + _4589), NULL_SLOT);
                                                _4610 = asuint(asfloat(((rq2_geom << 8u)))) >> 8u;
                                                _4611 = _4556;
                                            }
                                            uint _4612 = _4610 + (16777215u & asuint(asfloat(_4506)));
                                            bool _4617 = _4451 ? (_4470 ? _4453 : true) : true;
                                            uint _4716;
                                            uint _4717;
                                            uint _4718;
                                            uint _4719;
                                            if (_4453 ? _4617 : (_4454 ? _4617 : true))
                                            {
                                                _4716 = (_4453 ? _4453 : (_4454 && _4453)) ? 1023u : 0u;
                                                _4717 = _4610;
                                                _4718 = _4611;
                                                _4719 = 4294967295u;
                                            }
                                            else
                                            {
                                                uint _4620 = 60u | _4463;
                                                uint _4624 = min(((_4620 >> 16u) | _4474), 2097151u);
                                                uint _4627 = min((_4624 << 3u), 2147483584u) >> 2u;
                                                float2 _4634 = float2(0.0f, 0.0f);
                                                uint _4637 = asuint(_4634.x);
                                                uint _4647 = min((_205 + _4637), NULL_SLOT);
                                                uint _4654 = (0u);
                                                uint64_t _4658 = uint64_t(_1294 >> 3u) << 6ull;
                                                uint _4659 = uint(_4658);
                                                uint _4661 = uint(_4658 >> 32ull);
                                                uint64_t _4663 = uint64_t(asuint(asfloat(_4654))) << 8ull;
                                                uint _4664 = uint(_4663);
                                                uint _4667 = _4664 + _4659;
                                                bool _4671 = _4451 && (_4470 && (_4453 ? false : (_4667 < _4664)));
                                                uint _4677 = 48u | _4667;
                                                uint _4682 = min(((_4677 >> 16u) | ((((uint(_4663 >> 32ull) + _4661) + uint(_4453 ? _4671 : (_4454 && _4671))) & 255u) << 16u)), 2097151u);
                                                uint _4685 = min((_4682 << 3u), 2147483584u) >> 2u;
                                                float2 _4692 = float2(0.0f, 0.0f);
                                                uint _4695 = asuint(_4692.x);
                                                uint _4705 = min((_205 + _4695), NULL_SLOT);
                                                _4716 = asuint(asfloat(((rq2_geom << 8u)))) >> 8u;
                                                _4717 = _4677;
                                                _4718 = _4659;
                                                _4719 = _4661;
                                            }
                                            uint _5303;
                                            uint _5304;
                                            uint _5305;
                                            uint _5306;
                                            if (_4514)
                                            {
                                                _5303 = _4717;
                                                _5304 = 0u;
                                                _5305 = _4718;
                                                _5306 = _4719;
                                            }
                                            else
                                            {
                                                uint _4720 = 7u & _1294;
                                                // The position reads: the committed hit's triangle in its bottom level's copy
                                                // (rq2_tri), when its instance has one.
                                                bool _4721 = rq2_tri != RT_NONE;
                                                rt_count(9u, true);
                                                rt_count(10u, _4721);
                                                bool _4722 = !_4721;
                                                uint _17954;
                                                uint _17957;
                                                uint _17960;
                                                uint _17963;
                                                if (_4453 ? _4722 : (_4454 ? _4722 : true))
                                                {
                                                    _17954 = _4717;
                                                    _17957 = 0u;
                                                    _17960 = _4718;
                                                    _17963 = _4719;
                                                }
                                                else
                                                {
                                                    uint _4725 = 60u | _4463;
                                                    uint _4728 = _4720 << 2u;
                                                    uint _4731 = min(((_4725 >> 16u) | _4474), 2097151u);
                                                    uint _4734 = min((_4731 << 3u), 2147483584u) >> 2u;
                                                    float2 _4741 = float2(0.0f, 0.0f);
                                                    uint _4744 = asuint(_4741.x);
                                                    uint _4754 = min((_205 + _4744), NULL_SLOT);
                                                    uint _4761 = (0u);
                                                    uint64_t _4765 = uint64_t(_1294 >> 3u) << 6ull;
                                                    uint64_t _4772 = uint64_t(asuint(asfloat(_4761))) << 8ull;
                                                    uint _4773 = uint(_4772);
                                                    uint _4775 = uint(_4772 >> 32ull);
                                                    uint _4776 = _4773 + uint(_4765);
                                                    uint _4778 = 60u | _4773;
                                                    bool _4781 = _4451 && (_4470 && (_4721 && (_4776 < _4773)));
                                                    uint _4786 = (_4775 + uint(_4765 >> 32ull)) + uint(_4453 ? _4781 : (_4454 && _4781));
                                                    uint _4787 = 60u | _4776;
                                                    uint _4792 = min(((_4778 >> 16u) | ((_4775 & 255u) << 16u)), 2097151u);
                                                    uint _4795 = min((_4792 << 3u), 2147483584u) >> 2u;
                                                    float2 _4802 = float2(0.0f, 0.0f);
                                                    uint _4805 = asuint(_4802.x);
                                                    uint _4815 = min((_205 + _4805), NULL_SLOT);
                                                    uint _4822 = (8355711u);
                                                    uint _4824 = asuint(asfloat(_4822));
                                                    uint _4829 = min(((_4787 >> 16u) | ((_4786 & 255u) << 16u)), 2097151u);
                                                    uint _4832 = min((_4829 << 3u), 2147483584u) >> 2u;
                                                    float2 _4839 = float2(0.0f, 0.0f);
                                                    uint _4842 = asuint(_4839.x);
                                                    uint _4852 = min((_205 + _4842), NULL_SLOT);
                                                    uint _4859 = (9u);
                                                    uint _4863 = asuint(asfloat(_4859)) >> ((24u & (_4720 << 3u)) & 31u);
                                                    uint _4865 = _4728 & 31u;
                                                    uint _4888 = ((1792u & ((1058u >> _4865) << 8u)) | ((1127293456u >> _4865) & 7u)) | (112u & ((1127293456u >> ((28u & (16u + _4728)) & 31u)) << 4u));
                                                    uint _4902 = 12u * ((((_4888 >> ((12u & _4863) & 31u)) & 7u) << 8u) >> 8u);
                                                    uint _4905 = 12u * ((((_4888 >> ((12u & (_4863 << 2u)) & 31u)) & 7u) << 8u) >> 8u);
                                                    uint _4908 = 12u * ((((_4888 >> ((12u & ((66072u >> ((30u & (_4863 << 1u)) & 31u)) << 2u)) & 31u)) & 7u) << 8u) >> 8u);
                                                    uint _4909 = _4905 + _4776;
                                                    bool _4913 = _4451 && (_4470 && (_4721 && (_4909 < _4905)));
                                                    uint _4918 = _4908 + _4776;
                                                    bool _4922 = _4451 && (_4470 && (_4721 && (_4918 < _4908)));
                                                    uint _4927 = _4902 + _4776;
                                                    bool _4931 = _4451 && (_4470 && (_4721 && (_4927 < _4902)));
                                                    uint _4940 = min(((_4909 >> 16u) | (((_4786 + uint(_4453 ? _4913 : (_4454 && _4913))) & 255u) << 16u)), 2097151u);
                                                    uint _4943 = min((_4940 << 3u), 2147483584u) >> 2u;
                                                    float2 _4950 = float2(0.0f, 0.0f);
                                                    uint _4953 = asuint(_4950.x);
                                                    uint _4963 = min((_205 + _4953), NULL_SLOT);
                                                    uint _4968 = min((asuint(_4950.y) + (_4909 & 65535u)), 2147483584u) >> 2u;
                                                    uint _4970 = (rt_pool.Load(rq2_tri + 12u));
                                                    uint _4973 = (rt_pool.Load(rq2_tri + 16u));
                                                    uint _4976 = (rt_pool.Load(rq2_tri + 20u));
                                                    float3 _4978 = asfloat(uint3(_4970, _4973, _4976));
                                                    float _4979 = _4978.x;
                                                    float _4981 = _4978.y;
                                                    float _4983 = _4978.z;
                                                    uint _4989 = min(((_4918 >> 16u) | (((_4786 + uint(_4453 ? _4922 : (_4454 && _4922))) & 255u) << 16u)), 2097151u);
                                                    uint _4992 = min((_4989 << 3u), 2147483584u) >> 2u;
                                                    float2 _4999 = float2(0.0f, 0.0f);
                                                    uint _5002 = asuint(_4999.x);
                                                    uint _5012 = min((_205 + _5002), NULL_SLOT);
                                                    uint _5017 = min((asuint(_4999.y) + (_4918 & 65535u)), 2147483584u) >> 2u;
                                                    uint _5019 = (rt_pool.Load(rq2_tri + 0u));
                                                    uint _5022 = (rt_pool.Load(rq2_tri + 4u));
                                                    uint _5025 = (rt_pool.Load(rq2_tri + 8u));
                                                    float3 _5027 = asfloat(uint3(_5019, _5022, _5025));
                                                    float _5028 = _5027.x;
                                                    float _5030 = _5027.y;
                                                    float _5032 = _5027.z;
                                                    uint _5039 = min(((_4927 >> 16u) | (((_4786 + uint(_4453 ? _4931 : (_4454 && _4931))) & 255u) << 16u)), 2097151u);
                                                    uint _5042 = min((_5039 << 3u), 2147483584u) >> 2u;
                                                    float2 _5049 = float2(0.0f, 0.0f);
                                                    uint _5052 = asuint(_5049.x);
                                                    uint _5062 = min((_205 + _5052), NULL_SLOT);
                                                    uint _5067 = min((asuint(_5049.y) + (_4927 & 65535u)), 2147483584u) >> 2u;
                                                    float3 _5077 = asfloat(uint3((rt_pool.Load(rq2_tri + 24u)), (rt_pool.Load(rq2_tri + 28u)), (rt_pool.Load(rq2_tri + 32u))));
                                                    rt_count(11u, !(dot(cross(_4978 - _5027, _5077 - _5027), cross(_4978 - _5027, _5077 - _5027)) > 0.0f));
                                                    float _5078 = _5077.x;
                                                    float _5080 = _5077.y;
                                                    float _5082 = _5077.z;
                                                    bool _5084 = !(16777215u < _4824);
                                                    bool _5086 = _4453 ? _5084 : (_4454 ? _5084 : true);
                                                    uint _5128;
                                                    uint _5129;
                                                    uint _5130;
                                                    uint _5131;
                                                    uint _5132;
                                                    uint _5133;
                                                    uint _5134;
                                                    uint _5135;
                                                    uint _5136;
                                                    if (_5086)
                                                    {
                                                        _5128 = asuint(_5028);
                                                        _5129 = asuint(_5030);
                                                        _5130 = asuint(_5032);
                                                        _5131 = asuint(_4979);
                                                        _5132 = asuint(_4981);
                                                        _5133 = asuint(_4983);
                                                        _5134 = asuint(_5078);
                                                        _5135 = asuint(_5080);
                                                        _5136 = asuint(_5082);
                                                    }
                                                    else
                                                    {
                                                        bool _5087 = int(0u) > int(_4824);
                                                        bool _5089 = _4453 ? _5087 : (_4454 && _5087);
                                                        uint _5094 = _5089 ? (16711422u - (_5089 ? (16777215u & _4824) : 1065353216u)) : 1065353216u;
                                                        float _5107 = asfloat(_5089 ? (2139095040u & (_5089 ? (_5094 << 23u) : 1065353216u)) : 1065353216u);
                                                        precise float _5108 = _5028 * _5107;
                                                        float _5110 = asfloat(_5089 ? (2139095040u & (_5089 ? (_5094 << 15u) : _1310)) : 1065353216u);
                                                        precise float _5111 = _5030 * _5110;
                                                        float _5113 = asfloat(_5089 ? (2139095040u & (_5089 ? (_5094 << 7u) : 1065353216u)) : 1065353216u);
                                                        precise float _5114 = _5032 * _5113;
                                                        precise float _5116 = _4979 * _5107;
                                                        precise float _5118 = _4981 * _5110;
                                                        precise float _5120 = _4983 * _5113;
                                                        precise float _5122 = _5078 * _5107;
                                                        precise float _5124 = _5080 * _5110;
                                                        precise float _5126 = _5082 * _5113;
                                                        _5128 = asuint(_5108);
                                                        _5129 = asuint(_5111);
                                                        _5130 = asuint(_5114);
                                                        _5131 = asuint(_5116);
                                                        _5132 = asuint(_5118);
                                                        _5133 = asuint(_5120);
                                                        _5134 = asuint(_5122);
                                                        _5135 = asuint(_5124);
                                                        _5136 = asuint(_5126);
                                                    }
                                                    float _5138 = asfloat(_5129);
                                                    precise float _5139 = asfloat(_5132) - _5138;
                                                    precise float _5141 = asfloat(_5135) - _5138;
                                                    float _5143 = asfloat(_5128);
                                                    precise float _5144 = asfloat(_5134) - _5143;
                                                    precise float _5146 = asfloat(_5131) - _5143;
                                                    float _5148 = asfloat(_5130);
                                                    precise float _5149 = asfloat(_5133) - _5148;
                                                    precise float _5150 = _5139 * _5139;
                                                    precise float _5151 = _5141 * _5141;
                                                    precise float _5153 = asfloat(_5136) - _5148;
                                                    precise float _5154 = _5146 * _5146;
                                                    precise float _5155 = _5154 + _5150;
                                                    precise float _5156 = _5144 * _5144;
                                                    precise float _5157 = _5156 + _5151;
                                                    precise float _5158 = _5149 * _5149;
                                                    precise float _5159 = _5158 + _5155;
                                                    precise float _5160 = _5153 * _5153;
                                                    precise float _5161 = _5160 + _5157;
                                                    float _5162 = rsqrt(_5159);
                                                    float _5163 = rsqrt(_5161);
                                                    precise float _5164 = _5146 * _5162;
                                                    precise float _5165 = _5149 * _5162;
                                                    precise float _5166 = _5139 * _5162;
                                                    precise float _5167 = _5153 * _5163;
                                                    precise float _5168 = _5144 * _5163;
                                                    precise float _5169 = _5141 * _5163;
                                                    precise float _5170 = _5164 * _5167;
                                                    precise float _5171 = _5166 * _5168;
                                                    precise float _5172 = _5165 * _5169;
                                                    precise float _5173 = (-0.0f) - _5170;
                                                    precise float _5174 = _5165 * _5168;
                                                    precise float _5175 = _5174 + _5173;
                                                    precise float _5176 = (-0.0f) - _5171;
                                                    precise float _5177 = _5164 * _5169;
                                                    precise float _5178 = _5177 + _5176;
                                                    precise float _5179 = (-0.0f) - _5172;
                                                    precise float _5180 = _5166 * _5167;
                                                    precise float _5181 = _5180 + _5179;
                                                    precise float _5182 = _5175 * _5175;
                                                    precise float _5183 = _5181 * _5181;
                                                    precise float _5184 = _5183 + _5182;
                                                    precise float _5185 = _5178 * _5178;
                                                    precise float _5186 = _5185 + _5184;
                                                    float _5187 = rsqrt(_5186);
                                                    precise float _5188 = _5187 * _5181;
                                                    uint _5189 = asuint(_5188);
                                                    precise float _5190 = _5187 * _5175;
                                                    uint _5191 = asuint(_5190);
                                                    precise float _5192 = _5187 * _5178;
                                                    uint _5193 = asuint(_5192);
                                                    uint _17953;
                                                    uint _17959;
                                                    uint _17962;
                                                    if (_5086)
                                                    {
                                                        _17953 = _5193;
                                                        _17959 = _5191;
                                                        _17962 = _5189;
                                                    }
                                                    else
                                                    {
                                                        uint _5195 = (_4824 >> 24u) & 63u;
                                                        bool _5198 = !(0u != _5195);
                                                        uint _17952;
                                                        uint _17958;
                                                        uint _17961;
                                                        if (_4453 ? _5198 : (_4454 ? _5198 : true))
                                                        {
                                                            _17952 = _5193;
                                                            _17958 = _5191;
                                                            _17961 = _5189;
                                                        }
                                                        else
                                                        {
                                                            uint _5204 = (9u * ((_5195 << 8u) >> 8u)) << 2u;
                                                            uint _5205 = _5204 + 25712u;
                                                            uint _5210 = (_5205 - 25712u) >> 2u;
                                                            uint _5219 = ((_5205 + 4u) - 25712u) >> 2u;
                                                            uint _5226 = ((_5205 + 8u) - 25712u) >> 2u;
                                                            uint _5233 = ((_5205 + 12u) - 25712u) >> 2u;
                                                            uint _5238 = 25728u + _5204;
                                                            uint _5241 = (_5238 - 25712u) >> 2u;
                                                            uint _5248 = ((_5238 + 4u) - 25712u) >> 2u;
                                                            uint _5255 = ((_5238 + 8u) - 25712u) >> 2u;
                                                            uint _5262 = ((_5238 + 12u) - 25712u) >> 2u;
                                                            uint _5268 = ((_5204 + 25744u) - 25712u) >> 2u;
                                                            precise float _5274 = _5188 * asfloat(_138[(_5226 > 1187u) ? 1187u : _5226]);
                                                            precise float _5276 = _5188 * asfloat(_138[(_5219 > 1187u) ? 1187u : _5219]);
                                                            precise float _5278 = _5188 * asfloat(_138[(_5210 > 1187u) ? 1187u : _5210]);
                                                            precise float _5280 = asfloat(_138[(_5248 > 1187u) ? 1187u : _5248]) * _5190;
                                                            precise float _5281 = _5280 + _5274;
                                                            precise float _5283 = asfloat(_138[(_5241 > 1187u) ? 1187u : _5241]) * _5190;
                                                            precise float _5284 = _5283 + _5276;
                                                            precise float _5286 = asfloat(_138[(_5233 > 1187u) ? 1187u : _5233]) * _5190;
                                                            precise float _5287 = _5286 + _5278;
                                                            precise float _5289 = asfloat(_138[(_5268 > 1187u) ? 1187u : _5268]) * _5192;
                                                            precise float _5290 = _5289 + _5281;
                                                            precise float _5293 = asfloat(_138[(_5262 > 1187u) ? 1187u : _5262]) * _5192;
                                                            precise float _5294 = _5293 + _5284;
                                                            precise float _5297 = asfloat(_138[(_5255 > 1187u) ? 1187u : _5255]) * _5192;
                                                            precise float _5298 = _5297 + _5287;
                                                            _17952 = asuint(_5290);
                                                            _17958 = asuint(_5294);
                                                            _17961 = asuint(_5298);
                                                        }
                                                        _17953 = _17952;
                                                        _17959 = _17958;
                                                        _17962 = _17961;
                                                    }
                                                    _17954 = _17953;
                                                    _17957 = 4294967295u;
                                                    _17960 = _17959;
                                                    _17963 = _17962;
                                                }
                                                _5303 = _17954;
                                                _5304 = _17957;
                                                _5305 = _17960;
                                                _5306 = _17963;
                                            }
                                            bool _5307 = 4294967295u == _5304;
                                            bool _5308 = !_5307;
                                            uint _5476;
                                            uint _5477;
                                            uint _5478;
                                            if (_4453 ? _5308 : (_4454 ? _5308 : true))
                                            {
                                                _5476 = 0u;
                                                _5477 = 0u;
                                                _5478 = 0u;
                                            }
                                            else
                                            {
                                                uint _5311 = 16u | _4463;
                                                uint _5312 = 32u | _4463;
                                                uint _5315 = min(((_4463 >> 16u) | _4474), 2097151u);
                                                uint _5318 = min((_5315 << 3u), 2147483584u) >> 2u;
                                                float2 _5325 = float2(0.0f, 0.0f);
                                                uint _5328 = asuint(_5325.x);
                                                uint _5338 = min((_205 + _5328), NULL_SLOT);
                                                uint _5343 = min((asuint(_5325.y) + (_4463 & 65535u)), 2147483584u) >> 2u;
                                                uint _5345 = (asuint(rq2_o2w[0][0]));
                                                uint _5348 = (asuint(rq2_o2w[0][1]));
                                                uint _5351 = (asuint(rq2_o2w[0][2]));
                                                float3 _5353 = asfloat(uint3(_5345, _5348, _5351));
                                                uint _5360 = min(((_5311 >> 16u) | _4474), 2097151u);
                                                uint _5363 = min((_5360 << 3u), 2147483584u) >> 2u;
                                                float2 _5370 = float2(0.0f, 0.0f);
                                                uint _5373 = asuint(_5370.x);
                                                uint _5383 = min((_205 + _5373), NULL_SLOT);
                                                uint _5388 = min((asuint(_5370.y) + (_5311 & 65535u)), 2147483584u) >> 2u;
                                                uint _5390 = (asuint(rq2_o2w[1][0]));
                                                uint _5393 = (asuint(rq2_o2w[1][1]));
                                                uint _5396 = (asuint(rq2_o2w[1][2]));
                                                float3 _5398 = asfloat(uint3(_5390, _5393, _5396));
                                                uint _5404 = min(((_5312 >> 16u) | _4474), 2097151u);
                                                uint _5407 = min((_5404 << 3u), 2147483584u) >> 2u;
                                                float2 _5414 = float2(0.0f, 0.0f);
                                                uint _5417 = asuint(_5414.x);
                                                uint _5427 = min((_205 + _5417), NULL_SLOT);
                                                uint _5432 = min((asuint(_5414.y) + (_5312 & 65535u)), 2147483584u) >> 2u;
                                                float3 _5442 = asfloat(uint3((asuint(rq2_o2w[2][0])), (asuint(rq2_o2w[2][1])), (asuint(rq2_o2w[2][2]))));
                                                float _5446 = asfloat(_5306);
                                                precise float _5447 = _5446 * _5353.x;
                                                precise float _5448 = _5446 * _5398.x;
                                                precise float _5449 = _5446 * _5442.x;
                                                float _5450 = asfloat(_5305);
                                                precise float _5451 = _5353.y * _5450;
                                                precise float _5452 = _5451 + _5447;
                                                precise float _5453 = _5398.y * _5450;
                                                precise float _5454 = _5453 + _5448;
                                                precise float _5455 = _5442.y * _5450;
                                                precise float _5456 = _5455 + _5449;
                                                bool _5457 = _5307 && (254u == _1292);
                                                float _5462 = asfloat(_5303);
                                                precise float _5463 = _5353.z * _5462;
                                                precise float _5464 = _5463 + _5452;
                                                precise float _5465 = _5398.z * _5462;
                                                precise float _5466 = _5465 + _5454;
                                                precise float _5467 = _5442.z * _5462;
                                                precise float _5468 = _5467 + _5456;
                                                float _5469 = asfloat((_4453 ? _5457 : (_4454 && _5457)) ? 1065353216u : 3212836864u);
                                                precise float _5470 = _5469 * _5464;
                                                precise float _5472 = _5469 * _5466;
                                                precise float _5474 = _5469 * _5468;
                                                _5476 = asuint(_5470);
                                                _5477 = asuint(_5474);
                                                _5478 = asuint(_5472);
                                            }
                                            uint _16926;
                                            uint _16941;
                                            uint _16956;
                                            uint _16971;
                                            uint _16986;
                                            uint _17001;
                                            uint _17016;
                                            uint _17031;
                                            uint _17046;
                                            uint _17061;
                                            uint _17076;
                                            uint _17091;
                                            uint _17106;
                                            uint _17121;
                                            uint _17136;
                                            uint _17151;
                                            uint _17166;
                                            uint _17181;
                                            uint _17197;
                                            uint _17214;
                                            uint _17231;
                                            uint _17248;
                                            uint _17265;
                                            uint _17282;
                                            uint _17299;
                                            uint _17316;
                                            uint _17333;
                                            uint _17350;
                                            uint _17367;
                                            uint _17384;
                                            uint _17401;
                                            uint _17418;
                                            uint _17435;
                                            uint _17452;
                                            uint _17469;
                                            uint _17486;
                                            uint _17503;
                                            uint _17519;
                                            uint _17535;
                                            uint _17551;
                                            uint _17567;
                                            uint _17583;
                                            uint _17599;
                                            uint _17615;
                                            uint _17631;
                                            uint _17647;
                                            uint _17663;
                                            uint _17679;
                                            uint _17695;
                                            uint _17711;
                                            uint _17727;
                                            uint _17743;
                                            uint _17759;
                                            uint _17775;
                                            uint _17791;
                                            bool _18120;
                                            bool _18136;
                                            bool _18153;
                                            if (_4453 ? _4453 : (_4454 ? _4453 : true))
                                            {
                                                _16926 = _4450;
                                                _16941 = _4442;
                                                _16956 = _4716;
                                                _16971 = _4463;
                                                _16986 = 0u;
                                                _17001 = 4294967295u;
                                                _17016 = _4612;
                                                _17031 = _1280;
                                                _17046 = 4294967295u;
                                                _17061 = 0u;
                                                _17076 = 3212836864u;
                                                _17091 = 1u;
                                                _17106 = _1278;
                                                _17121 = _4447;
                                                _17136 = _5476;
                                                _17151 = _5477;
                                                _17166 = _5478;
                                                _17181 = _1320;
                                                _17197 = _591;
                                                _17214 = _591;
                                                _17231 = _591;
                                                _17248 = _591;
                                                _17265 = _591;
                                                _17282 = _591;
                                                _17299 = _591;
                                                _17316 = _591;
                                                _17333 = _591;
                                                _17350 = _591;
                                                _17367 = _591;
                                                _17384 = _591;
                                                _17401 = _591;
                                                _17418 = _591;
                                                _17435 = _591;
                                                _17452 = _591;
                                                _17469 = _591;
                                                _17486 = _591;
                                                _17503 = _591;
                                                _17519 = _591;
                                                _17535 = _591;
                                                _17551 = _591;
                                                _17567 = _591;
                                                _17583 = _591;
                                                _17599 = _591;
                                                _17615 = _591;
                                                _17631 = _591;
                                                _17647 = _591;
                                                _17663 = _591;
                                                _17679 = _591;
                                                _17695 = _591;
                                                _17711 = _591;
                                                _17727 = _591;
                                                _17743 = _591;
                                                _17759 = _591;
                                                _17775 = _591;
                                                _17791 = _591;
                                                _18120 = true;
                                                _18136 = false;
                                                _18153 = false;
                                            }
                                            else
                                            {
                                                uint _5481 = _1186 | 112u;
                                                uint _5482 = _5481 + _4460;
                                                uint _5493 = min(((_5482 >> 16u) | (((_4467 + uint(_4453 ? false : (_4454 && (_4453 ? false : (_5482 < _5481))))) & 255u) << 16u)), 2097151u);
                                                uint _5496 = min((_5493 << 3u), 2147483584u) >> 2u;
                                                float2 _5503 = float2(0.0f, 0.0f);
                                                uint _5506 = asuint(_5503.x);
                                                uint _5516 = min((_205 + _5506), NULL_SLOT);
                                                uint _5526 = 65535u & asuint(asfloat((rq2_index)));
                                                uint _17196;
                                                uint _17213;
                                                uint _17230;
                                                uint _17247;
                                                uint _17264;
                                                uint _17281;
                                                uint _17298;
                                                uint _17315;
                                                uint _17332;
                                                uint _17349;
                                                uint _17366;
                                                uint _17383;
                                                uint _17400;
                                                uint _17417;
                                                uint _17434;
                                                uint _17451;
                                                uint _17468;
                                                uint _17485;
                                                uint _17502;
                                                uint _17518;
                                                uint _17534;
                                                uint _17550;
                                                uint _17566;
                                                uint _17582;
                                                uint _17598;
                                                uint _17614;
                                                uint _17630;
                                                uint _17646;
                                                uint _17662;
                                                uint _17678;
                                                uint _17694;
                                                uint _17710;
                                                uint _17726;
                                                uint _17742;
                                                uint _17758;
                                                uint _17774;
                                                uint _17790;
                                                bool _18135;
                                                bool _18152;
                                                if (_4514)
                                                {
                                                    _17196 = _4450;
                                                    _17213 = _4442;
                                                    _17230 = _4716;
                                                    _17247 = _4463;
                                                    _17264 = _5526;
                                                    _17281 = _4612;
                                                    _17298 = 4294967295u;
                                                    _17315 = _1276;
                                                    _17332 = _1278;
                                                    _17349 = _1280;
                                                    _17366 = _4447;
                                                    _17383 = _1288;
                                                    _17400 = _1290;
                                                    _17417 = _1292;
                                                    _17434 = _5476;
                                                    _17451 = _5477;
                                                    _17468 = _5478;
                                                    _17485 = _1320;
                                                    _17502 = _591;
                                                    _17518 = _591;
                                                    _17534 = _591;
                                                    _17550 = _591;
                                                    _17566 = _591;
                                                    _17582 = _591;
                                                    _17598 = _591;
                                                    _17614 = _591;
                                                    _17630 = _591;
                                                    _17646 = _591;
                                                    _17662 = _591;
                                                    _17678 = _591;
                                                    _17694 = _591;
                                                    _17710 = _591;
                                                    _17726 = _591;
                                                    _17742 = _591;
                                                    _17758 = _591;
                                                    _17774 = _591;
                                                    _17790 = _591;
                                                    _18135 = true;
                                                    _18152 = false;
                                                }
                                                else
                                                {
                                                    _17196 = _591;
                                                    _17213 = _591;
                                                    _17230 = _591;
                                                    _17247 = _591;
                                                    _17264 = _591;
                                                    _17281 = _591;
                                                    _17298 = _591;
                                                    _17315 = _591;
                                                    _17332 = _591;
                                                    _17349 = _591;
                                                    _17366 = _591;
                                                    _17383 = _591;
                                                    _17400 = _591;
                                                    _17417 = _591;
                                                    _17434 = _591;
                                                    _17451 = _591;
                                                    _17468 = _591;
                                                    _17485 = _591;
                                                    _17502 = _4450;
                                                    _17518 = _4442;
                                                    _17534 = _4716;
                                                    _17550 = _4463;
                                                    _17566 = _4469;
                                                    _17582 = _5526;
                                                    _17598 = _4612;
                                                    _17614 = _1276;
                                                    _17630 = _1278;
                                                    _17646 = _1280;
                                                    _17662 = _4447;
                                                    _17678 = _1288;
                                                    _17694 = _1290;
                                                    _17710 = _1292;
                                                    _17726 = _1294;
                                                    _17742 = _5476;
                                                    _17758 = _5477;
                                                    _17774 = _5478;
                                                    _17790 = _1320;
                                                    _18135 = false;
                                                    _18152 = true;
                                                }
                                                _16926 = _591;
                                                _16941 = _591;
                                                _16956 = _591;
                                                _16971 = _591;
                                                _16986 = _591;
                                                _17001 = _591;
                                                _17016 = _591;
                                                _17031 = _591;
                                                _17046 = _591;
                                                _17061 = _591;
                                                _17076 = _591;
                                                _17091 = _591;
                                                _17106 = _591;
                                                _17121 = _591;
                                                _17136 = _591;
                                                _17151 = _591;
                                                _17166 = _591;
                                                _17181 = _591;
                                                _17197 = _17196;
                                                _17214 = _17213;
                                                _17231 = _17230;
                                                _17248 = _17247;
                                                _17265 = _17264;
                                                _17282 = _17281;
                                                _17299 = _17298;
                                                _17316 = _17315;
                                                _17333 = _17332;
                                                _17350 = _17349;
                                                _17367 = _17366;
                                                _17384 = _17383;
                                                _17401 = _17400;
                                                _17418 = _17417;
                                                _17435 = _17434;
                                                _17452 = _17451;
                                                _17469 = _17468;
                                                _17486 = _17485;
                                                _17503 = _17502;
                                                _17519 = _17518;
                                                _17535 = _17534;
                                                _17551 = _17550;
                                                _17567 = _17566;
                                                _17583 = _17582;
                                                _17599 = _17598;
                                                _17615 = _17614;
                                                _17631 = _17630;
                                                _17647 = _17646;
                                                _17663 = _17662;
                                                _17679 = _17678;
                                                _17695 = _17694;
                                                _17711 = _17710;
                                                _17727 = _17726;
                                                _17743 = _17742;
                                                _17759 = _17758;
                                                _17775 = _17774;
                                                _17791 = _17790;
                                                _18120 = false;
                                                _18136 = _18135;
                                                _18153 = _18152;
                                            }
                                            _16927 = _16926;
                                            _16942 = _16941;
                                            _16957 = _16956;
                                            _16972 = _16971;
                                            _16987 = _16986;
                                            _17002 = _17001;
                                            _17017 = _17016;
                                            _17032 = _17031;
                                            _17047 = _17046;
                                            _17062 = _17061;
                                            _17077 = _17076;
                                            _17092 = _17091;
                                            _17107 = _17106;
                                            _17122 = _17121;
                                            _17137 = _17136;
                                            _17152 = _17151;
                                            _17167 = _17166;
                                            _17182 = _17181;
                                            _17198 = _17197;
                                            _17215 = _17214;
                                            _17232 = _17231;
                                            _17249 = _17248;
                                            _17266 = _17265;
                                            _17283 = _17282;
                                            _17300 = _17299;
                                            _17317 = _17316;
                                            _17334 = _17333;
                                            _17351 = _17350;
                                            _17368 = _17367;
                                            _17385 = _17384;
                                            _17402 = _17401;
                                            _17419 = _17418;
                                            _17436 = _17435;
                                            _17453 = _17452;
                                            _17470 = _17469;
                                            _17487 = _17486;
                                            _17504 = _17503;
                                            _17520 = _17519;
                                            _17536 = _17535;
                                            _17552 = _17551;
                                            _17568 = _17567;
                                            _17584 = _17583;
                                            _17600 = _17599;
                                            _17616 = _17615;
                                            _17632 = _17631;
                                            _17648 = _17647;
                                            _17664 = _17663;
                                            _17680 = _17679;
                                            _17696 = _17695;
                                            _17712 = _17711;
                                            _17728 = _17727;
                                            _17744 = _17743;
                                            _17760 = _17759;
                                            _17776 = _17775;
                                            _17792 = _17791;
                                            _18121 = _18120;
                                            _18137 = _18136;
                                            _18154 = _18153;
                                        }
                                        _16928 = _16927;
                                        _16943 = _16942;
                                        _16958 = _16957;
                                        _16973 = _16972;
                                        _16988 = _16987;
                                        _17003 = _17002;
                                        _17018 = _17017;
                                        _17033 = _17032;
                                        _17048 = _17047;
                                        _17063 = _17062;
                                        _17078 = _17077;
                                        _17093 = _17092;
                                        _17108 = _17107;
                                        _17123 = _17122;
                                        _17138 = _17137;
                                        _17153 = _17152;
                                        _17168 = _17167;
                                        _17183 = _17182;
                                        _17199 = _17198;
                                        _17216 = _17215;
                                        _17233 = _17232;
                                        _17250 = _17249;
                                        _17267 = _17266;
                                        _17284 = _17283;
                                        _17301 = _17300;
                                        _17318 = _17317;
                                        _17335 = _17334;
                                        _17352 = _17351;
                                        _17369 = _17368;
                                        _17386 = _17385;
                                        _17403 = _17402;
                                        _17420 = _17419;
                                        _17437 = _17436;
                                        _17454 = _17453;
                                        _17471 = _17470;
                                        _17488 = _17487;
                                        _17505 = _17504;
                                        _17521 = _17520;
                                        _17537 = _17536;
                                        _17553 = _17552;
                                        _17569 = _17568;
                                        _17585 = _17584;
                                        _17601 = _17600;
                                        _17617 = _17616;
                                        _17633 = _17632;
                                        _17649 = _17648;
                                        _17665 = _17664;
                                        _17681 = _17680;
                                        _17697 = _17696;
                                        _17713 = _17712;
                                        _17729 = _17728;
                                        _17745 = _17744;
                                        _17761 = _17760;
                                        _17777 = _17776;
                                        _17793 = _17792;
                                        _18122 = _18121;
                                        _18138 = _18137;
                                        _18155 = _18154;
                                    }
                                    else
                                    {
                                        _16928 = _591;
                                        _16943 = _591;
                                        _16958 = _591;
                                        _16973 = _591;
                                        _16988 = _591;
                                        _17003 = _591;
                                        _17018 = _591;
                                        _17033 = _591;
                                        _17048 = _591;
                                        _17063 = _591;
                                        _17078 = _591;
                                        _17093 = _591;
                                        _17108 = _591;
                                        _17123 = _591;
                                        _17138 = _591;
                                        _17153 = _591;
                                        _17168 = _591;
                                        _17183 = _591;
                                        _17199 = _591;
                                        _17216 = _591;
                                        _17233 = _591;
                                        _17250 = _591;
                                        _17267 = _591;
                                        _17284 = _591;
                                        _17301 = _591;
                                        _17318 = _591;
                                        _17335 = _591;
                                        _17352 = _591;
                                        _17369 = _591;
                                        _17386 = _591;
                                        _17403 = _591;
                                        _17420 = _591;
                                        _17437 = _591;
                                        _17454 = _591;
                                        _17471 = _591;
                                        _17488 = _591;
                                        _17505 = _591;
                                        _17521 = _591;
                                        _17537 = _591;
                                        _17553 = _591;
                                        _17569 = _591;
                                        _17585 = _591;
                                        _17601 = _591;
                                        _17617 = _591;
                                        _17633 = _591;
                                        _17649 = _591;
                                        _17665 = _591;
                                        _17681 = _591;
                                        _17697 = _591;
                                        _17713 = _591;
                                        _17729 = _591;
                                        _17745 = _591;
                                        _17761 = _591;
                                        _17777 = _591;
                                        _17793 = _591;
                                        _18122 = false;
                                        _18138 = false;
                                        _18155 = false;
                                    }
                                    _16929 = _16928;
                                    _16944 = _16943;
                                    _16959 = _16958;
                                    _16974 = _16973;
                                    _16989 = _16988;
                                    _17004 = _17003;
                                    _17019 = _17018;
                                    _17034 = _17033;
                                    _17049 = _17048;
                                    _17064 = _17063;
                                    _17079 = _17078;
                                    _17094 = _17093;
                                    _17109 = _17108;
                                    _17124 = _17123;
                                    _17139 = _17138;
                                    _17154 = _17153;
                                    _17169 = _17168;
                                    _17184 = _17183;
                                    _17200 = _17199;
                                    _17217 = _17216;
                                    _17234 = _17233;
                                    _17251 = _17250;
                                    _17268 = _17267;
                                    _17285 = _17284;
                                    _17302 = _17301;
                                    _17319 = _17318;
                                    _17336 = _17335;
                                    _17353 = _17352;
                                    _17370 = _17369;
                                    _17387 = _17386;
                                    _17404 = _17403;
                                    _17421 = _17420;
                                    _17438 = _17437;
                                    _17455 = _17454;
                                    _17472 = _17471;
                                    _17489 = _17488;
                                    _17506 = _17505;
                                    _17522 = _17521;
                                    _17538 = _17537;
                                    _17554 = _17553;
                                    _17570 = _17569;
                                    _17586 = _17585;
                                    _17602 = _17601;
                                    _17618 = _17617;
                                    _17634 = _17633;
                                    _17650 = _17649;
                                    _17666 = _17665;
                                    _17682 = _17681;
                                    _17698 = _17697;
                                    _17714 = _17713;
                                    _17730 = _17729;
                                    _17746 = _17745;
                                    _17762 = _17761;
                                    _17778 = _17777;
                                    _17794 = _17793;
                                    _18101 = _18100;
                                    _18123 = _18122;
                                    _18139 = _18138;
                                    _18156 = _18155;
                                }
                                _16930 = _16929;
                                _16945 = _16944;
                                _16960 = _16959;
                                _16975 = _16974;
                                _16990 = _16989;
                                _17005 = _17004;
                                _17020 = _17019;
                                _17035 = _17034;
                                _17050 = _17049;
                                _17065 = _17064;
                                _17080 = _17079;
                                _17095 = _17094;
                                _17110 = _17109;
                                _17125 = _17124;
                                _17140 = _17139;
                                _17155 = _17154;
                                _17170 = _17169;
                                _17185 = _17184;
                                _17201 = _17200;
                                _17218 = _17217;
                                _17235 = _17234;
                                _17252 = _17251;
                                _17269 = _17268;
                                _17286 = _17285;
                                _17303 = _17302;
                                _17320 = _17319;
                                _17337 = _17336;
                                _17354 = _17353;
                                _17371 = _17370;
                                _17388 = _17387;
                                _17405 = _17404;
                                _17422 = _17421;
                                _17439 = _17438;
                                _17456 = _17455;
                                _17473 = _17472;
                                _17490 = _17489;
                                _17507 = _17506;
                                _17523 = _17522;
                                _17539 = _17538;
                                _17555 = _17554;
                                _17571 = _17570;
                                _17587 = _17586;
                                _17603 = _17602;
                                _17619 = _17618;
                                _17635 = _17634;
                                _17651 = _17650;
                                _17667 = _17666;
                                _17683 = _17682;
                                _17699 = _17698;
                                _17715 = _17714;
                                _17731 = _17730;
                                _17747 = _17746;
                                _17763 = _17762;
                                _17779 = _17778;
                                _17795 = _17794;
                                _18102 = _18101;
                                _18124 = _18123;
                                _18140 = _18139;
                                _18157 = _18156;
                            }
                            _16931 = _16930;
                            _16946 = _16945;
                            _16961 = _16960;
                            _16976 = _16975;
                            _16991 = _16990;
                            _17006 = _17005;
                            _17021 = _17020;
                            _17036 = _17035;
                            _17051 = _17050;
                            _17066 = _17065;
                            _17081 = _17080;
                            _17096 = _17095;
                            _17111 = _17110;
                            _17126 = _17125;
                            _17141 = _17140;
                            _17156 = _17155;
                            _17171 = _17170;
                            _17186 = _17185;
                            _17202 = _17201;
                            _17219 = _17218;
                            _17236 = _17235;
                            _17253 = _17252;
                            _17270 = _17269;
                            _17287 = _17286;
                            _17304 = _17303;
                            _17321 = _17320;
                            _17338 = _17337;
                            _17355 = _17354;
                            _17372 = _17371;
                            _17389 = _17388;
                            _17406 = _17405;
                            _17423 = _17422;
                            _17440 = _17439;
                            _17457 = _17456;
                            _17474 = _17473;
                            _17491 = _17490;
                            _17508 = _17507;
                            _17524 = _17523;
                            _17540 = _17539;
                            _17556 = _17555;
                            _17572 = _17571;
                            _17588 = _17587;
                            _17604 = _17603;
                            _17620 = _17619;
                            _17636 = _17635;
                            _17652 = _17651;
                            _17668 = _17667;
                            _17684 = _17683;
                            _17700 = _17699;
                            _17716 = _17715;
                            _17732 = _17731;
                            _17748 = _17747;
                            _17764 = _17763;
                            _17780 = _17779;
                            _17796 = _17795;
                            _18103 = _18102;
                            _18125 = _18124;
                            _18141 = _18140;
                            _18158 = _18157;
                        }
                        _16932 = _16931;
                        _16947 = _16946;
                        _16962 = _16961;
                        _16977 = _16976;
                        _16992 = _16991;
                        _17007 = _17006;
                        _17022 = _17021;
                        _17037 = _17036;
                        _17052 = _17051;
                        _17067 = _17066;
                        _17082 = _17081;
                        _17097 = _17096;
                        _17112 = _17111;
                        _17127 = _17126;
                        _17142 = _17141;
                        _17157 = _17156;
                        _17172 = _17171;
                        _17187 = _17186;
                        _17203 = _17202;
                        _17220 = _17219;
                        _17237 = _17236;
                        _17254 = _17253;
                        _17271 = _17270;
                        _17288 = _17287;
                        _17305 = _17304;
                        _17322 = _17321;
                        _17339 = _17338;
                        _17356 = _17355;
                        _17373 = _17372;
                        _17390 = _17389;
                        _17407 = _17406;
                        _17424 = _17423;
                        _17441 = _17440;
                        _17458 = _17457;
                        _17475 = _17474;
                        _17492 = _17491;
                        _17509 = _17508;
                        _17525 = _17524;
                        _17541 = _17540;
                        _17557 = _17556;
                        _17573 = _17572;
                        _17589 = _17588;
                        _17605 = _17604;
                        _17621 = _17620;
                        _17637 = _17636;
                        _17653 = _17652;
                        _17669 = _17668;
                        _17685 = _17684;
                        _17701 = _17700;
                        _17717 = _17716;
                        _17733 = _17732;
                        _17749 = _17748;
                        _17765 = _17764;
                        _17781 = _17780;
                        _17797 = _17796;
                        _18104 = _18103;
                        _18126 = _18125;
                        _18142 = _18141;
                        _18159 = _18158;
                    }
                    _16940 = _16932;
                    _16955 = _16947;
                    _16970 = _16962;
                    _16985 = _16977;
                    _17000 = _16992;
                    _17015 = _17007;
                    _17030 = _17022;
                    _17045 = _17037;
                    _17060 = _17052;
                    _17075 = _17067;
                    _17090 = _17082;
                    _17105 = _17097;
                    _17120 = _17112;
                    _17135 = _17127;
                    _17150 = _17142;
                    _17165 = _17157;
                    _17180 = _17172;
                    _17195 = _17187;
                    _17212 = _17203;
                    _17229 = _17220;
                    _17246 = _17237;
                    _17263 = _17254;
                    _17280 = _17271;
                    _17297 = _17288;
                    _17314 = _17305;
                    _17331 = _17322;
                    _17348 = _17339;
                    _17365 = _17356;
                    _17382 = _17373;
                    _17399 = _17390;
                    _17416 = _17407;
                    _17433 = _17424;
                    _17450 = _17441;
                    _17467 = _17458;
                    _17484 = _17475;
                    _17501 = _17492;
                    _10067 = _17509;
                    _10068 = _17525;
                    _10069 = _17541;
                    _10070 = _17557;
                    _10071 = _17573;
                    _10072 = _17589;
                    _10073 = _17605;
                    _10074 = _17621;
                    _10075 = _17637;
                    _10076 = _17653;
                    _10077 = _17669;
                    _10078 = _17685;
                    _10079 = _17701;
                    _10080 = _17717;
                    _10081 = _17733;
                    _10082 = _17749;
                    _10083 = _17765;
                    _10084 = _17781;
                    _10085 = _17797;
                    _18110 = _18104;
                    _18134 = _18126;
                    _18151 = _18142;
                    _16726 = _18159;
                }
                uint _10186;
                uint _10187;
                uint _10188;
                uint _10189;
                uint _10190;
                uint _10191;
                uint _10192;
                uint _10193;
                uint _10194;
                uint _10195;
                uint _10196;
                uint _10197;
                uint _10198;
                uint _10199;
                uint _10200;
                uint _10201;
                uint _10202;
                uint _10203;
                bool _16724;
                if (_16726)
                {
                    uint _10086 = 60u | _10070;
                    uint _10087 = 7u & _10081;
                    uint _10093 = min(((_10086 >> 16u) | ((_10071 & 255u) << 16u)), 2097151u);
                    uint _10096 = min((_10093 << 3u), 2147483584u) >> 2u;
                    float2 _10103 = float2(0.0f, 0.0f);
                    uint _10106 = asuint(_10103.x);
                    uint _10116 = min((_205 + _10106), NULL_SLOT);
                    uint _10123 = (0u);
                    uint64_t _10130 = uint64_t(_10081 >> 3u) << 6ull;
                    uint _10134 = (2u > _10087) ? ((_10087 << 2u) + 52u) : 52u;
                    uint _10135 = _10134 + uint(_10130);
                    uint64_t _10140 = uint64_t(asuint(asfloat(_10123))) << 8ull;
                    uint _10144 = _10135 + uint(_10140);
                    uint _10153 = min(((_10144 >> 16u) | (((((uint(_10130 >> 32ull) + uint(_10135 < _10134)) + uint(_10140 >> 32ull)) + uint(_10144 < _10135)) & 255u) << 16u)), 2097151u);
                    uint _10156 = min((_10153 << 3u), 2147483584u) >> 2u;
                    float2 _10163 = float2(0.0f, 0.0f);
                    uint _10166 = asuint(_10163.x);
                    uint _10176 = min((_205 + _10166), NULL_SLOT);
                    _10186 = _10067;
                    _10187 = _10068;
                    _10188 = _10069;
                    _10189 = _10144;
                    _10190 = _10072;
                    _10191 = _10073;
                    _10192 = asuint(asfloat((rq12_prim)));
                    _10193 = _10074;
                    _10194 = _10075;
                    _10195 = _10076;
                    _10196 = _10077;
                    _10197 = _10078;
                    _10198 = _10079;
                    _10199 = _10080;
                    _10200 = _10082;
                    _10201 = _10083;
                    _10202 = _10084;
                    _10203 = _10085;
                    _16724 = true;
                }
                else
                {
                    _10186 = _17212;
                    _10187 = _17229;
                    _10188 = _17246;
                    _10189 = _17263;
                    _10190 = _17280;
                    _10191 = _17297;
                    _10192 = _17314;
                    _10193 = _17331;
                    _10194 = _17348;
                    _10195 = _17365;
                    _10196 = _17382;
                    _10197 = _17399;
                    _10198 = _17416;
                    _10199 = _17433;
                    _10200 = _17450;
                    _10201 = _17467;
                    _10202 = _17484;
                    _10203 = _17501;
                    _16724 = _18151;
                }
                uint _10229;
                uint _10230;
                uint _10231;
                uint _10232;
                uint _10233;
                uint _10234;
                uint _10235;
                uint _10236;
                uint _10237;
                uint _10238;
                uint _10239;
                uint _10240;
                uint _10241;
                uint _10242;
                uint _10243;
                uint _10244;
                uint _10245;
                uint _10246;
                bool _16722;
                if (_16724)
                {
                    float _10205 = asfloat(_10193);
                    precise float _10207 = 0.0f + _10205;
                    _10229 = _10186;
                    _10230 = _10187;
                    _10231 = _10188;
                    _10232 = _10189;
                    _10233 = (asfloat(_10198) <= _10205) ? _10197 : 0u;
                    _10234 = _10190;
                    _10235 = _10191;
                    _10236 = _10195;
                    _10237 = _10192;
                    _10238 = uint(254u == _10199);
                    _10239 = asuint(_10207);
                    _10240 = 1u;
                    _10241 = _10194;
                    _10242 = _10196;
                    _10243 = _10200;
                    _10244 = _10201;
                    _10245 = _10202;
                    _10246 = _10203;
                    _16722 = true;
                }
                else
                {
                    _10229 = _16940;
                    _10230 = _16955;
                    _10231 = _16970;
                    _10232 = _16985;
                    _10233 = _17000;
                    _10234 = _17015;
                    _10235 = _17030;
                    _10236 = _17045;
                    _10237 = _17060;
                    _10238 = _17075;
                    _10239 = _17090;
                    _10240 = _17105;
                    _10241 = _17120;
                    _10242 = _17135;
                    _10243 = _17150;
                    _10244 = _17165;
                    _10245 = _17180;
                    _10246 = _17195;
                    _16722 = _18134;
                }
                bool _16720;
                uint _16746;
                uint _16752;
                if (_16722)
                {
                    bool _10261 = 31u != _10230;
                    bool _10262 = _201 != 2u;
                    uint _10826;
                    bool _16732;
                    bool _18112;
                    uint tl_169_384 = table_lists.Load<uint>(((((_169 + 384u) >> 5u) << 2u) >> 2u) * 4 + 0);
                    uint s_169_384 = min(tl_169_384, NULL_SLOT);
                    RWBuffer<float4> h_RWBuffer_float4_169_384 = heap_RWBuffer_float4(s_169_384);
                    uint tl_169_672 = table_lists.Load<uint>(((((_169 + 672u) >> 5u) << 2u) >> 2u) * 4 + 0);
                    bool cbp_169_672 = (tl_169_672 >> 31u) != 0u;
                    uint cbo_169_672 = cbp_169_672 ? (tl_169_672 << 4u) : 0u;
                    uint cbs_169_672 = min((cbp_169_672 ? HEAP_VIEW_SLOT : tl_169_672), NULL_SLOT);
                    ByteAddressBuffer cb_169_672 = heap_ByteAddressBuffer(cbs_169_672);
                    uint tl_202_640 = table_lists.Load<uint>(((((_202 + 640u) >> 5u) << 2u) >> 2u) * 4 + 0);
                    uint s_202_640 = min(tl_202_640, NULL_SLOT);
                    ByteAddressBuffer h_ByteAddressBuffer_202_640 = heap_ByteAddressBuffer(s_202_640);
                    uint sh_202_640 = view_shifts.Load<uint>((min((min(tl_202_640, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0);
                    uint tl_202_800 = table_lists.Load<uint>(((((_202 + 800u) >> 5u) << 2u) >> 2u) * 4 + 0);
                    uint s_202_800 = min(tl_202_800, NULL_SLOT);
                    ByteAddressBuffer h_ByteAddressBuffer_202_800 = heap_ByteAddressBuffer(s_202_800);
                    uint sh_202_800 = view_shifts.Load<uint>((min((min(tl_202_800, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0);
                    if (_10261 ? (!_10262) : true)
                    {
                        _10826 = _10232;
                        _18112 = _18110;
                        _16732 = true;
                    }
                    else
                    {
                        uint _10265 = _10230 * 4u;
                        uint _10279 = _10265 + sh_202_640;
                        precise float _10316 = 1.0f / _830;
                        precise float _10326 = (-0.0f) - _848;
                        precise float _10328 = asfloat(uint3(_591, _591, cb_169_672.Load<uint>(((min((cbo_169_672 + 192u), 2147483584u) >> 2u) + 2u) * 4 + 0))).z + mad(spvUnpackHalf2x16(asuint(asfloat(h_ByteAddressBuffer_202_640.Load<uint>((min(((_10279 < sh_202_640) ? _10265 : _10279), 2147483584u) >> 2u) * 4 + 0)))).x, 1.0f, _10326);
                        uint _10344 = 1588u + sh_202_800;
                        uint _10353 = 1592u + sh_202_800;
                        uint _10362 = 1596u + sh_202_800;
                        uint _10371 = 1600u + sh_202_800;
                        float _10379 = asfloat(h_ByteAddressBuffer_202_800.Load<uint>((((_10371 < sh_202_800) ? 1600u : _10371) >> 2u) * 4 + 0));
                        uint _10380 = 1680u + sh_202_800;
                        float _10389 = asfloat((_10261 && (_10262 && ((0.0f < _830) || (0.0f > _830)))) ? asuint(_10316) : 0u);
                        precise float _10390 = _10328 * _10389;
                        float _10394 = ((_10328 == 0.0f) || (_10389 == 0.0f)) ? 0.0f : _10390;
                        float _10404 = max(9.9999997473787516355514526367188e-05f, _10394);
                        float _10405 = mad(_10404, _834, _852);
                        float _10406 = mad(_10404, _826, _856);
                        float _10407 = mad(_10404, _830, _848);
                        uint _10409 = asuint(mad(_10379, _10405, asfloat(h_ByteAddressBuffer_202_800.Load<uint>((((_10344 < sh_202_800) ? 1588u : _10344) >> 2u) * 4 + 0))));
                        uint _10411 = asuint(mad(asfloat(h_ByteAddressBuffer_202_800.Load<uint>((((_10380 < sh_202_800) ? 1680u : _10380) >> 2u) * 4 + 0)), _10407, asfloat(h_ByteAddressBuffer_202_800.Load<uint>((((_10362 < sh_202_800) ? 1596u : _10362) >> 2u) * 4 + 0))));
                        uint _10413 = asuint(mad(_10379, _10406, asfloat(h_ByteAddressBuffer_202_800.Load<uint>((((_10353 < sh_202_800) ? 1592u : _10353) >> 2u) * 4 + 0))));
                        uint _10416;
                        _10416 = 0u;
                        bool _16734;
                        bool _18111;
                        uint _10414 = 0u;
                        uint _10418 = _10411;
                        uint _10420 = _10413;
                        uint _10422 = _10409;
                        float _10424;
                        float _10427;
                        float _10430;
                        uint _10433;
                        uint _10434;
                        uint _10435;
                        bool _10438;
                        for (;;)
                        {
                            _10424 = asfloat(_10422);
                            _10427 = asfloat(_10420);
                            _10430 = asfloat(_10418);
                            _10433 = 2147483647u & _10422;
                            _10434 = 2147483647u & _10420;
                            _10435 = 2147483647u & _10418;
                            _10438 = (abs(_10424) >= 1.0f) ? false : ((abs(_10427) >= 1.0f) ? false : (!(abs(_10430) >= 1.0f)));
                            uint _10467;
                            if (_10438)
                            {
                                _10467 = 0u;
                            }
                            else
                            {
                                uint _10454 = 1840u + sh_202_800;
                                _10467 = ((asuint(asfloat(h_ByteAddressBuffer_202_800.Load<uint>((((_10454 < sh_202_800) ? 1840u : _10454) >> 2u) * 4 + 0))) + 4294967295u) > _10416) ? 4294967295u : 0u;
                            }
                            if (4294967295u == _10467)
                            {
                                uint _10417 = _10416 + 1u;
                                uint _10761 = _10417 << 4u;
                                uint _10762 = _10761 + 1588u;
                                uint _10763 = _10761 + 1680u;
                                uint _10779 = _10762 + sh_202_800;
                                uint _10787 = _10762 + 4u;
                                uint _10788 = _10787 + sh_202_800;
                                uint _10796 = _10762 + 8u;
                                uint _10797 = _10796 + sh_202_800;
                                uint _10805 = _10762 + 12u;
                                uint _10806 = _10805 + sh_202_800;
                                float _10813 = asfloat(h_ByteAddressBuffer_202_800.Load<uint>((min(((_10806 < sh_202_800) ? _10805 : _10806), 2147483584u) >> 2u) * 4 + 0));
                                uint _10814 = _10763 + sh_202_800;
                                uint _10415 = _10414 + 1u;
                                if (_10415 < 4096u)
                                {
                                    _10414 = _10415;
                                    _10416 = _10417;
                                    _10418 = asuint(mad(asfloat(h_ByteAddressBuffer_202_800.Load<uint>((min(((_10814 < sh_202_800) ? _10763 : _10814), 2147483584u) >> 2u) * 4 + 0)), _10407, asfloat(h_ByteAddressBuffer_202_800.Load<uint>((min(((_10797 < sh_202_800) ? _10796 : _10797), 2147483584u) >> 2u) * 4 + 0))));
                                    _10420 = asuint(mad(_10813, _10406, asfloat(h_ByteAddressBuffer_202_800.Load<uint>((min(((_10788 < sh_202_800) ? _10787 : _10788), 2147483584u) >> 2u) * 4 + 0))));
                                    _10422 = asuint(mad(_10813, _10405, asfloat(h_ByteAddressBuffer_202_800.Load<uint>((min(((_10779 < sh_202_800) ? _10762 : _10779), 2147483584u) >> 2u) * 4 + 0))));
                                    continue;
                                }
                                else
                                {
                                    _18111 = true;
                                    _16734 = false;
                                    break;
                                }
                            }
                            else
                            {
                                _18111 = false;
                                _16734 = true;
                                break;
                            }
                        }
                        uint _16909;
                        bool _18170;
                        if (_16734)
                        {
                            uint _16908;
                            if ((1.0f < asfloat(_10433)) || ((1.0f < asfloat(_10434)) || (1.0f < asfloat(_10435))))
                            {
                                _16908 = _10416;
                            }
                            else
                            {
                                uint _10492 = 1420u + sh_202_800;
                                uint _10501 = asuint(asfloat(h_ByteAddressBuffer_202_800.Load<uint>((((_10492 < sh_202_800) ? 1420u : _10492) >> 2u) * 4 + 0)));
                                uint _10502 = 1424u + sh_202_800;
                                uint _10511 = asuint(asfloat(h_ByteAddressBuffer_202_800.Load<uint>((((_10502 < sh_202_800) ? 1424u : _10502) >> 2u) * 4 + 0)));
                                float _10512 = mad(_10430, 0.5f, 0.5f);
                                float _10513 = mad(_10424, 0.5f, 0.5f);
                                float _10514 = float(_10511);
                                float _10515 = float(_10501);
                                precise float _10518 = _10514 * _10512;
                                float _10522 = ((_10514 == 0.0f) || (_10512 == 0.0f)) ? 0.0f : _10518;
                                float _10523 = mad(_10427, 0.5f, 0.5f);
                                uint _10525 = uint(int(mad(_10514, _10512, -0.5f)));
                                precise float _10527 = _10515 * _10523;
                                bool _10528 = _10515 == 0.0f;
                                float _10531 = (_10528 || (_10523 == 0.0f)) ? 0.0f : _10527;
                                uint _10532 = uint(int(mad(_10515, _10513, -0.5f)));
                                precise float _10533 = _10515 * _10513;
                                float _10536 = (_10528 || (_10513 == 0.0f)) ? 0.0f : _10533;
                                uint _10537 = uint(int(mad(_10515, _10523, -0.5f)));
                                uint _10692;
                                uint _10543;
                                uint _10545;
                                uint _10547;
                                uint _10549;
                                uint _10538 = 0u;
                                uint _10540 = 0u;
                                uint _10542 = 4294967295u;
                                uint _10544 = 4294967295u;
                                uint _10546 = 4294967295u;
                                uint _10548 = 0u;
                                bool _10551;
                                uint _10552;
                                bool _10553;
                                bool _10554;
                                bool _10556;
                                for (;;)
                                {
                                    _10551 = _10501 <= _10537;
                                    _10552 = (_10540 >> 2u) + _10532;
                                    _10553 = _10511 <= _10525;
                                    _10554 = _10501 <= _10552;
                                    _10556 = _10551 || (_10553 || _10554);
                                    uint _10595;
                                    uint _10596;
                                    uint _10597;
                                    uint _10598;
                                    if (_10556)
                                    {
                                        _10595 = _10542;
                                        _10596 = _10544;
                                        _10597 = _10546;
                                        _10598 = _10548;
                                    }
                                    else
                                    {
                                        uint _16922;
                                        uint _16923;
                                        uint _16924;
                                        uint _16925;
                                        if (int(4294967295u) < int((_10525 | _10552) | _10537))
                                        {
                                            precise float _10561 = 0.5f - _10531;
                                            precise float _10563 = 0.5f - _10536;
                                            precise float _10564 = 0.5f - _10522;
                                            precise float _10565 = _10561 + float(int(_10537));
                                            precise float _10567 = _10563 + float(int(_10552));
                                            precise float _10568 = _10565 * _10565;
                                            precise float _10571 = _10564 + float(int(_10525));
                                            float _10574 = rsqrt(mad(_10571, _10571, mad(_10567, _10567, _10568)));
                                            precise float _10575 = _10574 * _10571;
                                            float _10580 = clamp(((_10574 == 0.0f) || (_10571 == 0.0f)) ? 0.0f : _10575, 0.0f, 1.0f);
                                            float _10582 = asfloat(_10548);
                                            bool _10583 = _10580 > _10582;
                                            _16922 = _10583 ? _10525 : _10542;
                                            _16923 = _10583 ? _10537 : _10544;
                                            _16924 = _10583 ? _10552 : _10546;
                                            _16925 = asuint(max(_10580, _10582));
                                        }
                                        else
                                        {
                                            _16922 = _10542;
                                            _16923 = _10544;
                                            _16924 = _10546;
                                            _16925 = _10548;
                                        }
                                        _10595 = _16922;
                                        _10596 = _16923;
                                        _10597 = _16924;
                                        _10598 = _16925;
                                    }
                                    uint _10599 = 1u + _10525;
                                    bool _10600 = _10511 <= _10599;
                                    uint _10641;
                                    uint _10642;
                                    uint _10643;
                                    uint _10644;
                                    if (_10551 || (_10554 || _10600))
                                    {
                                        _10641 = _10595;
                                        _10642 = _10596;
                                        _10643 = _10597;
                                        _10644 = _10598;
                                    }
                                    else
                                    {
                                        uint _16918;
                                        uint _16919;
                                        uint _16920;
                                        uint _16921;
                                        if (int(4294967295u) < int((_10599 | _10552) | _10537))
                                        {
                                            precise float _10607 = 0.5f - _10531;
                                            precise float _10609 = 0.5f - _10536;
                                            precise float _10610 = 0.5f - _10522;
                                            precise float _10611 = _10607 + float(int(_10537));
                                            precise float _10613 = _10609 + float(int(_10552));
                                            precise float _10614 = _10611 * _10611;
                                            precise float _10617 = _10610 + float(int(_10599));
                                            float _10620 = rsqrt(mad(_10617, _10617, mad(_10613, _10613, _10614)));
                                            precise float _10621 = _10620 * _10617;
                                            float _10626 = clamp(((_10620 == 0.0f) || (_10617 == 0.0f)) ? 0.0f : _10621, 0.0f, 1.0f);
                                            float _10628 = asfloat(_10598);
                                            bool _10629 = _10626 > _10628;
                                            _16918 = _10629 ? _10599 : _10595;
                                            _16919 = _10629 ? _10537 : _10596;
                                            _16920 = _10629 ? _10552 : _10597;
                                            _16921 = asuint(max(_10626, _10628));
                                        }
                                        else
                                        {
                                            _16918 = _10595;
                                            _16919 = _10596;
                                            _16920 = _10597;
                                            _16921 = _10598;
                                        }
                                        _10641 = _16918;
                                        _10642 = _16919;
                                        _10643 = _16920;
                                        _10644 = _16921;
                                    }
                                    uint _10645 = 1u + _10537;
                                    bool _10647 = _10501 <= _10645;
                                    uint _10688;
                                    uint _10689;
                                    uint _10690;
                                    uint _10691;
                                    if (_10553 || (_10554 || _10647))
                                    {
                                        _10688 = _10641;
                                        _10689 = _10642;
                                        _10690 = _10643;
                                        _10691 = _10644;
                                    }
                                    else
                                    {
                                        uint _16914;
                                        uint _16915;
                                        uint _16916;
                                        uint _16917;
                                        if (int(4294967295u) < int((_10525 | _10552) | _10645))
                                        {
                                            precise float _10654 = 0.5f - _10531;
                                            precise float _10656 = 0.5f - _10536;
                                            precise float _10657 = 0.5f - _10522;
                                            precise float _10658 = _10654 + float(int(_10645));
                                            precise float _10660 = _10656 + float(int(_10552));
                                            precise float _10661 = _10658 * _10658;
                                            precise float _10664 = _10657 + float(int(_10525));
                                            float _10667 = rsqrt(mad(_10664, _10664, mad(_10660, _10660, _10661)));
                                            precise float _10668 = _10667 * _10664;
                                            float _10673 = clamp(((_10667 == 0.0f) || (_10664 == 0.0f)) ? 0.0f : _10668, 0.0f, 1.0f);
                                            float _10675 = asfloat(_10644);
                                            bool _10676 = _10673 > _10675;
                                            _16914 = _10676 ? _10525 : _10641;
                                            _16915 = _10676 ? _10645 : _10642;
                                            _16916 = _10676 ? _10552 : _10643;
                                            _16917 = asuint(max(_10673, _10675));
                                        }
                                        else
                                        {
                                            _16914 = _10641;
                                            _16915 = _10642;
                                            _16916 = _10643;
                                            _16917 = _10644;
                                        }
                                        _10688 = _16914;
                                        _10689 = _16915;
                                        _10690 = _16916;
                                        _10691 = _16917;
                                    }
                                    _10692 = (_10540 + 1u) + 1u;
                                    if (_10554 || (_10600 || _10647))
                                    {
                                        _10543 = _10688;
                                        _10545 = _10689;
                                        _10547 = _10690;
                                        _10549 = _10691;
                                    }
                                    else
                                    {
                                        uint _16910;
                                        uint _16911;
                                        uint _16912;
                                        uint _16913;
                                        if (int(4294967295u) < int((_10599 | _10552) | _10645))
                                        {
                                            precise float _10699 = 0.5f - _10531;
                                            precise float _10701 = 0.5f - _10536;
                                            precise float _10702 = 0.5f - _10522;
                                            precise float _10703 = _10699 + float(int(_10645));
                                            precise float _10705 = _10701 + float(int(_10552));
                                            precise float _10706 = _10703 * _10703;
                                            precise float _10709 = _10702 + float(int(_10599));
                                            float _10712 = rsqrt(mad(_10709, _10709, mad(_10705, _10705, _10706)));
                                            precise float _10713 = _10712 * _10709;
                                            float _10718 = clamp(((_10712 == 0.0f) || (_10709 == 0.0f)) ? 0.0f : _10713, 0.0f, 1.0f);
                                            float _10720 = asfloat(_10691);
                                            bool _10721 = _10718 > _10720;
                                            _16910 = _10721 ? _10599 : _10688;
                                            _16911 = _10721 ? _10645 : _10689;
                                            _16912 = _10721 ? _10552 : _10690;
                                            _16913 = asuint(max(_10718, _10720));
                                        }
                                        else
                                        {
                                            _16910 = _10688;
                                            _16911 = _10689;
                                            _16912 = _10690;
                                            _16913 = _10691;
                                        }
                                        _10543 = _16910;
                                        _10545 = _16911;
                                        _10547 = _16912;
                                        _10549 = _16913;
                                    }
                                    uint _10541 = (_10692 + 1u) + 1u;
                                    uint _10539 = _10538 + 1u;
                                    if ((_10541 == 8u) || (_10539 >= 4096u))
                                    {
                                        break;
                                    }
                                    else
                                    {
                                        _10538 = _10539;
                                        _10540 = _10541;
                                        _10542 = _10543;
                                        _10544 = _10545;
                                        _10546 = _10547;
                                        _10548 = _10549;
                                        continue;
                                    }
                                }
                                uint _16907;
                                if (4294967295u != _10547)
                                {
                                    uint _10748 = ((_10543 + (((_10501 * uint(float(_10416))) * _10501) * _10511)) + (_10511 * _10545)) + ((_10511 * _10547) * _10501);
                                    h_RWBuffer_float4_169_384[min(_10748, 134217727u)] = 8.9683101716788292539118693330555e-44f.xxxx;
                                    _16907 = _10748;
                                }
                                else
                                {
                                    _16907 = _10416;
                                }
                                _16908 = _16907;
                            }
                            _16909 = _16908;
                            _18170 = true;
                        }
                        else
                        {
                            _16909 = _591;
                            _18170 = false;
                        }
                        _10826 = _16909;
                        _18112 = _18111;
                        _16732 = _18170;
                    }
                    uint _16745;
                    uint _16751;
                    bool _18119;
                    if (_16732)
                    {
                        bool _10827 = 0u == _10240;
                        bool _10828 = 1023u == _10231;
                        uint _10850;
                        uint _10851;
                        uint _10852;
                        uint _10853;
                        uint _10854;
                        uint _10855;
                        uint _10856;
                        if (_10827 ? false : (!_10828))
                        {
                            _10850 = asuint(_810);
                            _10851 = asuint(_808);
                            _10852 = asuint(_812);
                            _10853 = _519;
                            _10854 = _520;
                            _10855 = _10826;
                            _10856 = _10239;
                        }
                        else
                        {
                            _10850 = asuint(asfloat(cb_202_4128.Load<uint>((min((cbo_202_4128 + 624u), 2147483584u) >> 2u) * 4 + 0)));
                            _10851 = 65535u;
                            _10852 = 0u;
                            _10853 = 3212836864u;
                            _10854 = 3212836864u;
                            _10855 = 0u;
                            _10856 = 3212836864u;
                        }
                        uint _15187;
                        uint _15188;
                        uint _15189;
                        uint _15190;
                        uint _15191;
                        uint _15192;
                        uint _15193;
                        uint _15194;
                        bool _16736;
                        bool _18118;
                        if (_10827 || _10828)
                        {
                            _15187 = _658;
                            _15188 = _10850;
                            _15189 = _10851;
                            _15190 = _10852;
                            _15191 = _10853;
                            _15192 = _10854;
                            _15193 = _10855;
                            _15194 = _10242;
                            _18118 = _18112;
                            _16736 = true;
                        }
                        else
                        {
                            uint _10876 = asuint(asfloat(cb_202_4128.Load<uint>((min((cbo_202_4128 + 384u), 2147483584u) >> 2u) * 4 + 0)));
                            uint _10896 = min((cbo_169_672 + 352u), 2147483584u) >> 2u;
                            float4 _10909 = asfloat(uint4(cb_169_672.Load<uint>(_10896 * 4 + 0), cb_169_672.Load<uint>((_10896 + 1u) * 4 + 0), cb_169_672.Load<uint>((_10896 + 2u) * 4 + 0), cb_169_672.Load<uint>((_10896 + 3u) * 4 + 0)));
                            uint _10916 = min((cbo_169_672 + 368u), 2147483584u) >> 2u;
                            float4 _10929 = asfloat(uint4(cb_169_672.Load<uint>(_10916 * 4 + 0), cb_169_672.Load<uint>((_10916 + 1u) * 4 + 0), cb_169_672.Load<uint>((_10916 + 2u) * 4 + 0), cb_169_672.Load<uint>((_10916 + 3u) * 4 + 0)));
                            uint _10936 = min((cbo_169_672 + 384u), 2147483584u) >> 2u;
                            float4 _10949 = asfloat(uint4(cb_169_672.Load<uint>(_10936 * 4 + 0), cb_169_672.Load<uint>((_10936 + 1u) * 4 + 0), cb_169_672.Load<uint>((_10936 + 2u) * 4 + 0), cb_169_672.Load<uint>((_10936 + 3u) * 4 + 0)));
                            uint _10957 = min((cbo_169_672 + 400u), 2147483584u) >> 2u;
                            float4 _10970 = asfloat(uint4(cb_169_672.Load<uint>(_10957 * 4 + 0), cb_169_672.Load<uint>((_10957 + 1u) * 4 + 0), cb_169_672.Load<uint>((_10957 + 2u) * 4 + 0), cb_169_672.Load<uint>((_10957 + 3u) * 4 + 0)));
                            float _10975 = asfloat(_10856);
                            precise float _10976 = _834 * _10975;
                            precise float _10977 = _10976 + _852;
                            precise float _10978 = _830 * _10975;
                            precise float _10979 = _10978 + _848;
                            uint _10984 = (12616645u * ((_10854 << 8u) >> 8u)) + 1013904223u;
                            uint _10988 = (12616645u * ((_10853 << 8u) >> 8u)) + 1013904223u;
                            precise float _10989 = _826 * _10975;
                            precise float _10990 = _10989 + _856;
                            precise float _10992 = _10909.w * _10977;
                            precise float _10994 = _10909.x * _10977;
                            precise float _10996 = _10909.y * _10977;
                            uint _10997 = 1013904223u + (((_10876 & 8u) & 16777215u) * 12616645u);
                            precise float _10998 = _10929.w * _10990;
                            precise float _10999 = _10998 + _10992;
                            uint _11001 = (_10988 << 8u) >> 8u;
                            uint _11003 = (_10997 << 8u) >> 8u;
                            uint _11005 = (_11001 * _11003) + _10984;
                            precise float _11006 = _10929.x * _10990;
                            precise float _11007 = _11006 + _10994;
                            precise float _11008 = _10929.y * _10990;
                            precise float _11009 = _11008 + _10996;
                            precise float _11010 = _10909.z * _10977;
                            precise float _11011 = _10949.w * _10979;
                            precise float _11012 = _11011 + _10999;
                            uint _11014 = (_11005 << 8u) >> 8u;
                            uint _11016 = (_11014 * _11003) + _10988;
                            precise float _11018 = _10949.x * _10979;
                            precise float _11019 = _11018 + _11007;
                            precise float _11020 = _10929.z * _10990;
                            precise float _11021 = _11020 + _11010;
                            precise float _11022 = _10949.y * _10979;
                            precise float _11023 = _11022 + _11009;
                            uint _11027 = (_11014 * ((_11016 << 8u) >> 8u)) + _10997;
                            precise float _11030 = _10970.w + _11012;
                            precise float _11032 = _10949.z * _10979;
                            precise float _11033 = _11032 + _11021;
                            precise float _11036 = _10970.z + _11033;
                            precise float _11038 = 1.0f / _11030;
                            precise float _11039 = 0.25f * _830;
                            precise float _11049 = _10970.y + _11023;
                            precise float _11050 = _10970.x + _11019;
                            precise float _11051 = 0.25f * _826;
                            precise float _11054 = 0.25f * _834;
                            float _11056 = (_834 == 0.0f) ? 0.0f : _11054;
                            precise float _11059 = _11049 * _11038;
                            precise float _11060 = _11050 * _11038;
                            precise float _11061 = _11036 * _11038;
                            precise float _11063 = (-0.0f) - _11059;
                            precise float _11064 = _11063 * 0.5f;
                            precise float _11065 = _11064 + 0.5f;
                            uint _11066 = asuint(_11065);
                            precise float _11067 = _11060 * 0.5f;
                            precise float _11068 = _11067 + 0.5f;
                            uint _11069 = asuint(_11068);
                            precise float _11070 = 5.9604644775390625e-08f * float(16777215u & ((((((_11016 >> 12u) ^ _11016) << 8u) >> 8u) * ((((_11027 >> 12u) ^ _11027) << 8u) >> 8u)) + ((_11005 >> 12u) ^ _11005)));
                            uint _11097;
                            if (_256)
                            {
                                _11097 = (asfloat(uint4(_591, _591, _591, cb_202_4128.Load<uint>(((min((cbo_202_4128 + 752u), 2147483584u) >> 2u) + 3u) * 4 + 0))).w > _11070) ? 4294967295u : 0u;
                            }
                            else
                            {
                                _11097 = 4294967295u;
                            }
                            bool _11098 = 4294967295u == _11097;
                            uint _11118;
                            if (_208.y == 0u)
                            {
                                _11118 = 0u;
                            }
                            else
                            {
                                _11118 = (_11098 && ((0.0f < _11061) && ((clamp(max(_11068, _11068), 0.0f, 1.0f) == _11068) && (clamp(max(_11065, _11065), 0.0f, 1.0f) == _11065)))) ? 4294967295u : 0u;
                            }
                            uint _11685;
                            uint _11686;
                            uint _11687;
                            uint _11688;
                            uint _11689;
                            if (4294967295u == _11118)
                            {
                                uint tl_202_3008 = table_lists.Load<uint>(((((_202 + 3008u) >> 5u) << 2u) >> 2u) * 4 + 0);
                                uint s_202_3008 = min(tl_202_3008, NULL_SLOT);
                                Texture2D<float4> h_Texture2D_float4_202_3008 = heap_Texture2D_float4(s_202_3008);
                                float4 _11136 = h_Texture2D_float4_202_3008.GatherRed(_69, float2(_11068, _11065));
                                float _11137 = _11136.x;
                                float _11139 = _11136.y;
                                float _11141 = _11136.z;
                                float _11143 = _11136.w;
                                uint _11160 = 8u + sh_169_192;
                                float _11167 = asfloat(h_ByteAddressBuffer_169_192.Load<uint>((((_11160 < sh_169_192) ? 8u : _11160) >> 2u) * 4 + 0));
                                uint _11168 = 12u + sh_169_192;
                                precise float _11176 = asfloat(h_ByteAddressBuffer_169_192.Load<uint>((((_11168 < sh_169_192) ? 12u : _11168) >> 2u) * 4 + 0)) + 1.0f;
                                float _11182 = min(_11137, _11139);
                                float _11189 = min(_11182, _11141);
                                float _11191 = asfloat(_10851);
                                precise float _11192 = _826 * _11191;
                                float _11199 = asfloat(_10850);
                                precise float _11200 = _834 * _11199;
                                precise float _11201 = _11200 + _11192;
                                precise float _11202 = _11176 - (min(_11189, _11143));
                                float _11203 = asfloat(_10852);
                                precise float _11204 = _830 * _11203;
                                precise float _11205 = _11204 + _11201;
                                precise float _11206 = 1.0f / _11202;
                                precise float _11207 = _11167 * _11206;
                                uint _11208 = asuint(_11207);
                                precise float _11209 = (-0.0f) - _11167;
                                precise float _11210 = _11209 * _11206;
                                precise float _11211 = _11210 + _11030;
                                precise float _11212 = 0.100000001490116119384765625f * _11207;
                                precise float _11215 = 0.00999999977648258209228515625f * _11070;
                                precise float _11220 = asfloat(_11098 ? 1065353216u : 0u) * asfloat((abs(_11211) < _11212) ? 1065353216u : 0u);
                                uint _11339;
                                if (_11205 > _11215)
                                {
                                    uint _11238 = 68u + sh_169_192;
                                    uint _11246 = 72u + sh_169_192;
                                    precise float _11268 = asfloat(h_ByteAddressBuffer_169_192.Load<uint>((((_11238 < sh_169_192) ? 68u : _11238) >> 2u) * 4 + 0)) * _11068;
                                    precise float _11269 = asfloat(h_ByteAddressBuffer_169_192.Load<uint>((((_11246 < sh_169_192) ? 72u : _11246) >> 2u) * 4 + 0)) * _11065;
                                    uint tl_169_288 = table_lists.Load<uint>(((((_169 + 288u) >> 5u) << 2u) >> 2u) * 4 + 0);
                                    uint s_169_288 = min(tl_169_288, NULL_SLOT);
                                    Texture2D<float4> h_Texture2D_float4_169_288 = heap_Texture2D_float4(s_169_288);
                                    float4 _11272 = h_Texture2D_float4_169_288.Load(int3(uint2(uint(int(_11268)), uint(int(_11269))), 0u));
                                    precise float _11277 = 255.0f * _11272.x;
                                    precise float _11279 = 255.0f * _11272.y;
                                    precise float _11280 = 255.0f * _11272.z;
                                    uint _11285 = (uint(_11279) << 8u) | uint(_11277);
                                    precise float _11293 = 0.00024420025874860584735870361328125f * float(4095u & _11285);
                                    precise float _11294 = 0.00024420025874860584735870361328125f * float((((uint(_11280) << 16u) | _11285) >> 12u) & 4095u);
                                    precise float _11295 = _11293 * 2.0f;
                                    precise float _11296 = _11295 + (-1.0f);
                                    precise float _11297 = _11294 * 2.0f;
                                    precise float _11298 = _11297 + (-1.0f);
                                    precise float _11300 = 1.0f - abs(_11296);
                                    precise float _11303 = _11300 - abs(_11298);
                                    precise float _11304 = (-0.0f) - _11303;
                                    float _11310 = clamp(max(_11304, _11304), 0.0f, 1.0f);
                                    precise float _11311 = (-0.0f) - _11310;
                                    precise float _11314 = _11298 + ((0.0f <= _11298) ? _11311 : _11310);
                                    precise float _11316 = _11296 + ((0.0f <= _11296) ? _11311 : _11310);
                                    precise float _11317 = _11314 * _11314;
                                    precise float _11318 = _11316 * _11316;
                                    precise float _11319 = _11318 + _11317;
                                    precise float _11320 = _11303 * _11303;
                                    precise float _11321 = _11320 + _11319;
                                    float _11322 = rsqrt(_11321);
                                    precise float _11323 = _11314 * _11322;
                                    precise float _11324 = _11316 * _11322;
                                    precise float _11325 = _11303 * _11322;
                                    precise float _11326 = _11323 * _826;
                                    precise float _11327 = (-0.0f) - _834;
                                    precise float _11328 = (-0.0f) - _11326;
                                    precise float _11329 = _11324 * _11327;
                                    precise float _11330 = _11329 + _11328;
                                    precise float _11331 = (-0.0f) - _11325;
                                    precise float _11332 = _830 * _11331;
                                    precise float _11333 = _11332 + _11330;
                                    precise float _11337 = _11220 * asfloat((0.0f < _11333) ? 1065353216u : 0u);
                                    _11339 = asuint(_11337);
                                }
                                else
                                {
                                    _11339 = asuint(_11220);
                                }
                                uint _11343 = 1013904223u + (((_10876 & 7u) & 16777215u) * 12616645u);
                                uint _11345 = (_11343 << 8u) >> 8u;
                                uint _11347 = (_11001 * _11345) + _10984;
                                uint _11349 = (_11347 << 8u) >> 8u;
                                uint _11351 = (_11349 * _11345) + _10988;
                                uint _11356 = (_11349 * ((_11351 << 8u) >> 8u)) + _11343;
                                precise float _11390 = _11068 * 2.0f;
                                precise float _11391 = _11390 + (-1.0f);
                                precise float _11392 = _11065 * 2.0f;
                                precise float _11393 = _11392 + (-1.0f);
                                uint _11394 = asuint(_11393);
                                float _11396 = abs(_11391);
                                float _11397 = abs(_11393);
                                precise float _11408 = asfloat(cb_202_4128.Load<uint>((min((cbo_202_4128 + ((((_201 + 3u) << 4u) | 8u) & 4294967292u)), 2147483584u) >> 2u) * 4 + 0)) * (-2.0f);
                                precise float _11409 = _11408 + 1.0f;
                                precise float _11410 = (-5.9604644775390625e-08f) * float(16777215u & ((((((_11351 >> 12u) ^ _11351) << 8u) >> 8u) * ((((_11356 >> 12u) ^ _11356) << 8u) >> 8u)) + ((_11347 >> 12u) ^ _11347)));
                                precise float _11412 = 0.100000001490116119384765625f * _11410;
                                precise float _11413 = _11412 + _11409;
                                uint _11414 = asuint(_11413);
                                precise float _11419 = asfloat(_11339) * asfloat(((max(_11396, _11397)) < _11413) ? 1065353216u : 0u);
                                uint _16898;
                                uint _16899;
                                uint _16900;
                                uint _16901;
                                uint _16902;
                                if (0.0f < _11419)
                                {
                                    uint _11657;
                                    uint _11658;
                                    uint _11659;
                                    uint _11660;
                                    if (_256)
                                    {
                                        uint _16903;
                                        uint _16904;
                                        uint _16905;
                                        uint _16906;
                                        if (asuint(asfloat(uint3(_591, _591, cb_202_4128.Load<uint>(((min((cbo_202_4128 + 672u), 2147483584u) >> 2u) + 2u) * 4 + 0))).z) != 0u)
                                        {
                                            _16903 = 1u;
                                            _16904 = _11208;
                                            _16905 = _11394;
                                            _16906 = _11414;
                                        }
                                        else
                                        {
                                            uint tl_202_2112 = table_lists.Load<uint>(((((_202 + 2112u) >> 5u) << 2u) >> 2u) * 4 + 0);
                                            uint s_202_2112 = min(tl_202_2112, NULL_SLOT);
                                            Texture2D<float4> h_Texture2D_float4_202_2112 = heap_Texture2D_float4(s_202_2112);
                                            float4 _11459 = h_Texture2D_float4_202_2112.SampleLevel(_69, float2(_11068, _11065), 0.0f);
                                            uint _11478 = 76u + sh_169_192;
                                            uint _11486 = 80u + sh_169_192;
                                            precise float _11494 = asfloat(h_ByteAddressBuffer_169_192.Load<uint>((((_11478 < sh_169_192) ? 76u : _11478) >> 2u) * 4 + 0)) * _11459.x;
                                            precise float _11495 = _11494 + _11068;
                                            precise float _11497 = asfloat(h_ByteAddressBuffer_169_192.Load<uint>((((_11486 < sh_169_192) ? 80u : _11486) >> 2u) * 4 + 0)) * _11459.y;
                                            precise float _11498 = _11497 + _11065;
                                            float _11509 = clamp(max(_11498, _11498), 0.0f, 1.0f);
                                            bool _11511 = clamp(max(_11495, _11495), 0.0f, 1.0f) == _11495;
                                            bool _11512 = _11509 == _11498;
                                            uint _11651;
                                            uint _11652;
                                            uint _11653;
                                            uint _11654;
                                            if (_11511 ? (!_11512) : true)
                                            {
                                                _11651 = 0u;
                                                _11652 = _11208;
                                                _11653 = asuint(_11509);
                                                _11654 = _11414;
                                            }
                                            else
                                            {
                                                uint tl_169_256 = table_lists.Load<uint>(((((_169 + 256u) >> 5u) << 2u) >> 2u) * 4 + 0);
                                                uint s_169_256 = min(tl_169_256, NULL_SLOT);
                                                Texture2D<float4> h_Texture2D_float4_169_256 = heap_Texture2D_float4(s_169_256);
                                                float4 _11530 = h_Texture2D_float4_169_256.GatherRed(_69, float2(_11495, _11498));
                                                float2 _11555 = asfloat(uint2(_591, cb_202_4128.Load<uint>(((min((cbo_202_4128 + 768u), 2147483584u) >> 2u) + 1u) * 4 + 0)));
                                                float _11556 = _11555.y;
                                                precise float _11558 = abs(_11530.x) + _11556;
                                                precise float _11561 = abs(_11530.y) + _11556;
                                                precise float _11564 = abs(_11530.z) + _11556;
                                                precise float _11567 = abs(_11530.w) + _11556;
                                                precise float _11599 = _11558 - _11207;
                                                precise float _11600 = 1.0f / (max(9.9999997473787516355514526367188e-06f, _11558));
                                                precise float _11602 = _11561 - _11207;
                                                precise float _11603 = _11564 - _11207;
                                                precise float _11604 = _11567 - _11207;
                                                precise float _11606 = 1.0f / (max(9.9999997473787516355514526367188e-06f, _11561));
                                                precise float _11607 = 1.0f / (max(9.9999997473787516355514526367188e-06f, _11564));
                                                precise float _11609 = abs(_11599) * _11600;
                                                precise float _11611 = 1.0f / (max(9.9999997473787516355514526367188e-06f, _11567));
                                                precise float _11613 = abs(_11602) * _11606;
                                                precise float _11616 = abs(_11603) * _11607;
                                                precise float _11619 = abs(_11604) * _11611;
                                                uint _11620 = asuint(_11619);
                                                float _11626 = min(_11609, _11613);
                                                float _11633 = min(_11626, _11616);
                                                _11651 = (_11511 && (_11512 && (0.5f > asfloat((_11511 && (_11512 && (0.125f < (min(_11633, _11619))))) ? 1065353216u : 0u)))) ? 4294967295u : 0u;
                                                _11652 = _11620;
                                                _11653 = asuint(_11604);
                                                _11654 = asuint(_11600);
                                            }
                                            _16903 = uint(4294967295u == _11651);
                                            _16904 = _11652;
                                            _16905 = _11653;
                                            _16906 = _11654;
                                        }
                                        _11657 = _16903;
                                        _11658 = _16904;
                                        _11659 = _16905;
                                        _11660 = _16906;
                                    }
                                    else
                                    {
                                        _11657 = 1u;
                                        _11658 = _11208;
                                        _11659 = _11394;
                                        _11660 = _11414;
                                    }
                                    bool _11661 = 0u != _11657;
                                    precise float _11663 = asfloat(_10245) * _11191;
                                    precise float _11668 = asfloat(_10243) * _11199;
                                    precise float _11669 = _11668 + asfloat(_11661 ? asuint(_11663) : _10851);
                                    precise float _11674 = asfloat(_10244) * _11203;
                                    precise float _11675 = _11674 + asfloat(_11661 ? asuint(_11669) : _10851);
                                    rt_count(12u, _11661);
                                    rt_count(13u, _11661 && (0.100000001490116119384765625f <= _11675));
                                    uint _11682 = _11661 ? ((_11661 && (0.100000001490116119384765625f <= asfloat(_11661 ? asuint(_11675) : _10851))) ? 4294967295u : 0u) : 0u;
                                    _16898 = uint(4294967295u == _11682);
                                    _16899 = _11682;
                                    _16900 = _11658;
                                    _16901 = _11659;
                                    _16902 = _11660;
                                }
                                else
                                {
                                    _16898 = 0u;
                                    _16899 = asuint(_11419);
                                    _16900 = _11208;
                                    _16901 = _11394;
                                    _16902 = _11414;
                                }
                                _11685 = _16898;
                                _11686 = _16899;
                                _11687 = _16900;
                                _11688 = _16901;
                                _11689 = _16902;
                            }
                            else
                            {
                                _11685 = 0u;
                                _11686 = _10988;
                                _11687 = _11118;
                                _11688 = asuint(_11030);
                                _11689 = asuint(_11070);
                            }
                            uint _14437;
                            uint _14438;
                            uint _14439;
                            uint _14440;
                            uint _14441;
                            uint _14442;
                            bool _16738;
                            bool _18117;
                            if (0u == _11685)
                            {
                                uint _11691 = 16383u & _10235;
                                uint _11692 = _11691 * 116u;
                                uint _11706 = _11692 + sh_202_576;
                                uint _11716 = asuint(asfloat(h_ByteAddressBuffer_202_576.Load<uint>((((_11706 < sh_202_576) ? _11692 : _11706) >> 2u) * 4 + 0)));
                                uint _11909;
                                uint _11910;
                                if (4290772992u > _11716)
                                {
                                    uint _11719 = _11692 + 4u;
                                    uint _11733 = _11719 + sh_202_576;
                                    uint _11743 = asuint(asfloat(h_ByteAddressBuffer_202_576.Load<uint>((((_11733 < sh_202_576) ? _11719 : _11733) >> 2u) * 4 + 0)));
                                    uint _11773;
                                    uint _11774;
                                    if (_208.x == 0u)
                                    {
                                        _11773 = 65535u;
                                        _11774 = _11691;
                                    }
                                    else
                                    {
                                        uint _11769;
                                        uint _11770;
                                        if (_622)
                                        {
                                            uint _16896;
                                            uint _16897;
                                            if ((asuint(asfloat(cb_202_4128.Load<uint>((min((cbo_202_4128 + 704u), 2147483584u) >> 2u) * 4 + 0))) & (1u << ((_201 & 31u) & 31u))) != 0u)
                                            {
                                                _16896 = 65535u;
                                                _16897 = _11691;
                                            }
                                            else
                                            {
                                                _16896 = _11691;
                                                _16897 = 65535u;
                                            }
                                            _11769 = _16896;
                                            _11770 = _16897;
                                        }
                                        else
                                        {
                                            _11769 = _11691;
                                            _11770 = _11686;
                                        }
                                        _11773 = _11769;
                                        _11774 = (!_622) ? 65535u : _11770;
                                    }
                                    if (!((0u != ((_11743 & 512u) | _759)) ? (!(0u == (272u & _11743))) : true))
                                    {
                                        uint _11806 = ((32767u & _10234) * 64u) + 48u;
                                        uint tl_169_160 = table_lists.Load<uint>(((((_169 + 160u) >> 5u) << 2u) >> 2u) * 4 + 0);
                                        uint s_169_160 = min(tl_169_160, NULL_SLOT);
                                        ByteAddressBuffer h_ByteAddressBuffer_169_160 = heap_ByteAddressBuffer(s_169_160);
                                        uint sh_169_160 = view_shifts.Load<uint>((min((min(tl_169_160, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0);
                                        uint _11807 = _11806 + sh_169_160;
                                        uint _11815 = asuint(asfloat(h_ByteAddressBuffer_169_160.Load<uint>((((_11807 < sh_169_160) ? _11806 : _11807) >> 2u) * 4 + 0)));
                                        if (0u != ((_11815 & 1073741824u) | (1u & _11716)))
                                        {
                                            uint _11841 = (_11815 >> 10u) & 8191u;
                                            uint _11885 = (_11841 * 68u) + 24u;
                                            uint tl_202_32 = table_lists.Load<uint>(((((_202 + 32u) >> 5u) << 2u) >> 2u) * 4 + 0);
                                            uint s_202_32 = min(tl_202_32, NULL_SLOT);
                                            ByteAddressBuffer h_ByteAddressBuffer_202_32 = heap_ByteAddressBuffer(s_202_32);
                                            uint sh_202_32 = view_shifts.Load<uint>((min((min(tl_202_32, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0);
                                            uint _11886 = _11885 + sh_202_32;
                                            uint _11895 = _11841 * 8u;
                                            uint tl_169_416 = table_lists.Load<uint>(((((_169 + 416u) >> 5u) << 2u) >> 2u) * 4 + 0);
                                            uint s_169_416 = min(tl_169_416, NULL_SLOT);
                                            RWByteAddressBuffer h_RWByteAddressBuffer_169_416 = heap_RWByteAddressBuffer(s_169_416);
                                            uint sh_169_416 = view_shifts.Load<uint>((min((min(tl_169_416, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0);
                                            uint _11896 = _11895 + sh_169_416;
                                            h_RWByteAddressBuffer_169_416.Store<uint>((((_11896 < sh_169_416) ? _11895 : _11896) >> 2u) * 4 + 0, asuint(asfloat(h_ByteAddressBuffer_202_32.Load<uint>((((_11886 < sh_202_32) ? _11885 : _11886) >> 2u) * 4 + 0))));
                                            uint _11902 = _11895 + 4u;
                                            uint _11903 = _11902 + sh_169_416;
                                            h_RWByteAddressBuffer_169_416.Store<uint>((((_11903 < sh_169_416) ? _11902 : _11903) >> 2u) * 4 + 0, asuint(asfloat(uint3(_591, _591, cb_202_4128.Load<uint>(((min((cbo_202_4128 + 768u), 2147483584u) >> 2u) + 2u) * 4 + 0))).z));
                                        }
                                    }
                                    _11909 = _11774;
                                    _11910 = _11773;
                                }
                                else
                                {
                                    _11909 = 65535u;
                                    _11910 = 65535u;
                                }
                                uint _11926 = 1588u + sh_202_800;
                                uint _11934 = 1592u + sh_202_800;
                                uint _11942 = 1596u + sh_202_800;
                                uint _11950 = 1600u + sh_202_800;
                                float _11957 = asfloat(h_ByteAddressBuffer_202_800.Load<uint>((((_11950 < sh_202_800) ? 1600u : _11950) >> 2u) * 4 + 0));
                                uint _11958 = 1680u + sh_202_800;
                                precise float _11966 = _10977 - _11056;
                                precise float _11967 = _10990 - ((_826 == 0.0f) ? 0.0f : _11051);
                                precise float _11968 = _10979 - ((_830 == 0.0f) ? 0.0f : _11039);
                                uint _11970 = asuint(mad(_11957, _11966, asfloat(h_ByteAddressBuffer_202_800.Load<uint>((((_11926 < sh_202_800) ? 1588u : _11926) >> 2u) * 4 + 0))));
                                uint _11972 = asuint(mad(asfloat(h_ByteAddressBuffer_202_800.Load<uint>((((_11958 < sh_202_800) ? 1680u : _11958) >> 2u) * 4 + 0)), _11968, asfloat(h_ByteAddressBuffer_202_800.Load<uint>((((_11942 < sh_202_800) ? 1596u : _11942) >> 2u) * 4 + 0))));
                                uint _11974 = asuint(mad(_11957, _11967, asfloat(h_ByteAddressBuffer_202_800.Load<uint>((((_11934 < sh_202_800) ? 1592u : _11934) >> 2u) * 4 + 0))));
                                uint _11977;
                                _11977 = 0u;
                                bool _16740;
                                bool _18113;
                                uint _11975 = 0u;
                                uint _11979 = _11972;
                                uint _11981 = _11974;
                                uint _11983 = _11970;
                                float _11985;
                                float _11988;
                                float _11991;
                                uint _11994;
                                uint _11995;
                                uint _11996;
                                bool _11999;
                                for (;;)
                                {
                                    _11985 = asfloat(_11983);
                                    _11988 = asfloat(_11981);
                                    _11991 = asfloat(_11979);
                                    _11994 = 2147483647u & _11983;
                                    _11995 = 2147483647u & _11981;
                                    _11996 = 2147483647u & _11979;
                                    _11999 = (abs(_11985) >= 1.0f) ? false : ((abs(_11988) >= 1.0f) ? false : (!(abs(_11991) >= 1.0f)));
                                    uint _12027;
                                    if (_11999)
                                    {
                                        _12027 = 0u;
                                    }
                                    else
                                    {
                                        uint _12015 = 1840u + sh_202_800;
                                        _12027 = ((asuint(asfloat(h_ByteAddressBuffer_202_800.Load<uint>((((_12015 < sh_202_800) ? 1840u : _12015) >> 2u) * 4 + 0))) + 4294967295u) > _11977) ? 4294967295u : 0u;
                                    }
                                    if (4294967295u == _12027)
                                    {
                                        uint _11978 = _11977 + 1u;
                                        uint _15122 = _11978 << 4u;
                                        uint _15123 = _15122 + 1588u;
                                        uint _15124 = _15122 + 1680u;
                                        uint _15140 = _15123 + sh_202_800;
                                        uint _15148 = _15123 + 4u;
                                        uint _15149 = _15148 + sh_202_800;
                                        uint _15157 = _15123 + 8u;
                                        uint _15158 = _15157 + sh_202_800;
                                        uint _15166 = _15123 + 12u;
                                        uint _15167 = _15166 + sh_202_800;
                                        float _15174 = asfloat(h_ByteAddressBuffer_202_800.Load<uint>((min(((_15167 < sh_202_800) ? _15166 : _15167), 2147483584u) >> 2u) * 4 + 0));
                                        uint _15175 = _15124 + sh_202_800;
                                        uint _11976 = _11975 + 1u;
                                        if (_11976 < 4096u)
                                        {
                                            _11975 = _11976;
                                            _11977 = _11978;
                                            _11979 = asuint(mad(asfloat(h_ByteAddressBuffer_202_800.Load<uint>((min(((_15175 < sh_202_800) ? _15124 : _15175), 2147483584u) >> 2u) * 4 + 0)), _11968, asfloat(h_ByteAddressBuffer_202_800.Load<uint>((min(((_15158 < sh_202_800) ? _15157 : _15158), 2147483584u) >> 2u) * 4 + 0))));
                                            _11981 = asuint(mad(_15174, _11967, asfloat(h_ByteAddressBuffer_202_800.Load<uint>((min(((_15149 < sh_202_800) ? _15148 : _15149), 2147483584u) >> 2u) * 4 + 0))));
                                            _11983 = asuint(mad(_15174, _11966, asfloat(h_ByteAddressBuffer_202_800.Load<uint>((min(((_15140 < sh_202_800) ? _15123 : _15140), 2147483584u) >> 2u) * 4 + 0))));
                                            continue;
                                        }
                                        else
                                        {
                                            _18113 = true;
                                            _16740 = false;
                                            break;
                                        }
                                    }
                                    else
                                    {
                                        _18113 = false;
                                        _16740 = true;
                                        break;
                                    }
                                }
                                uint _16784;
                                uint _16787;
                                uint _16790;
                                uint _16793;
                                uint _16796;
                                uint _16799;
                                bool _18116;
                                bool _18175;
                                if (_16740)
                                {
                                    uint _12392;
                                    uint _12393;
                                    uint _12394;
                                    uint _12395;
                                    uint _12396;
                                    if ((1.0f < asfloat(_11994)) || ((1.0f < asfloat(_11995)) || (1.0f < asfloat(_11996))))
                                    {
                                        _12392 = _11996;
                                        _12393 = _11687;
                                        _12394 = _11688;
                                        _12395 = _11689;
                                        _12396 = _10243;
                                    }
                                    else
                                    {
                                        uint _12052 = 1420u + sh_202_800;
                                        uint _12060 = asuint(asfloat(h_ByteAddressBuffer_202_800.Load<uint>((((_12052 < sh_202_800) ? 1420u : _12052) >> 2u) * 4 + 0)));
                                        uint _12061 = 1424u + sh_202_800;
                                        uint _12069 = asuint(asfloat(h_ByteAddressBuffer_202_800.Load<uint>((((_12061 < sh_202_800) ? 1424u : _12061) >> 2u) * 4 + 0)));
                                        float _12070 = mad(_11991, 0.5f, 0.5f);
                                        float _12071 = mad(_11985, 0.5f, 0.5f);
                                        float _12072 = float(_12069);
                                        float _12073 = float(_12060);
                                        precise float _12075 = _12072 * _12070;
                                        float _12079 = ((_12072 == 0.0f) || (_12070 == 0.0f)) ? 0.0f : _12075;
                                        float _12080 = mad(_11988, 0.5f, 0.5f);
                                        uint _12082 = uint(int(mad(_12072, _12070, -0.5f)));
                                        precise float _12084 = _12073 * _12080;
                                        bool _12085 = _12073 == 0.0f;
                                        float _12088 = (_12085 || (_12080 == 0.0f)) ? 0.0f : _12084;
                                        uint _12090 = uint(int(mad(_12073, _12071, -0.5f)));
                                        precise float _12091 = _12073 * _12071;
                                        float _12094 = (_12085 || (_12071 == 0.0f)) ? 0.0f : _12091;
                                        uint _12095 = uint(int(mad(_12073, _12080, -0.5f)));
                                        uint _12178;
                                        uint _12243;
                                        uint _12308;
                                        uint _12101;
                                        uint _12103;
                                        uint _12105;
                                        uint _12107;
                                        uint _12109;
                                        uint _12096 = 0u;
                                        uint _12098 = 0u;
                                        uint _12100 = 4294967295u;
                                        uint _12102 = 4294967295u;
                                        uint _12104 = 4294967295u;
                                        uint _12106 = 0u;
                                        uint _12108 = _10243;
                                        bool _12111;
                                        uint _12112;
                                        bool _12113;
                                        bool _12114;
                                        bool _12116;
                                        for (;;)
                                        {
                                            _12111 = _12060 <= _12095;
                                            _12112 = (_12098 >> 2u) + _12090;
                                            _12113 = _12069 <= _12082;
                                            _12114 = _12060 <= _12112;
                                            _12116 = _12111 || (_12113 || _12114);
                                            uint _12173;
                                            uint _12174;
                                            uint _12175;
                                            uint _12176;
                                            uint _12177;
                                            if (_12116)
                                            {
                                                _12173 = _12100;
                                                _12174 = _12102;
                                                _12175 = _12104;
                                                _12176 = _12106;
                                                _12177 = _12108;
                                            }
                                            else
                                            {
                                                uint _16891;
                                                uint _16892;
                                                uint _16893;
                                                uint _16894;
                                                uint _16895;
                                                if (int(4294967295u) < int((_12082 | _12112) | _12095))
                                                {
                                                    precise float _12121 = 0.5f - _12088;
                                                    precise float _12123 = 0.5f - _12094;
                                                    precise float _12124 = 0.5f - _12079;
                                                    precise float _12125 = _12121 + float(int(_12095));
                                                    precise float _12127 = _12123 + float(int(_12112));
                                                    precise float _12129 = _12125 * _12125;
                                                    bool _12130 = _12125 == 0.0f;
                                                    precise float _12132 = _12124 + float(int(_12082));
                                                    float _12135 = rsqrt(mad(_12132, _12132, mad(_12127, _12127, _12129)));
                                                    precise float _12136 = _12135 * _12125;
                                                    bool _12137 = _12135 == 0.0f;
                                                    float _12139 = (_12137 || _12130) ? 0.0f : _12136;
                                                    precise float _12140 = _12135 * _12127;
                                                    precise float _12144 = _12135 * _12132;
                                                    precise float _12148 = (-0.0f) - _826;
                                                    precise float _12149 = _12148 * _12139;
                                                    precise float _12154 = (-0.0f) - _834;
                                                    precise float _12156 = (-0.0f) - _830;
                                                    float _12158 = clamp(mad((_12137 || (_12132 == 0.0f)) ? 0.0f : _12144, _12156, mad(_12154, (_12137 || (_12127 == 0.0f)) ? 0.0f : _12140, ((_12148 == 0.0f) || (_12139 == 0.0f)) ? 0.0f : _12149)), 0.0f, 1.0f);
                                                    float _12160 = asfloat(_12106);
                                                    bool _12161 = _12158 > _12160;
                                                    _16891 = _12161 ? _12082 : _12100;
                                                    _16892 = _12161 ? _12095 : _12102;
                                                    _16893 = _12161 ? _12112 : _12104;
                                                    _16894 = asuint(max(_12158, _12160));
                                                    _16895 = asuint(_12127);
                                                }
                                                else
                                                {
                                                    _16891 = _12100;
                                                    _16892 = _12102;
                                                    _16893 = _12104;
                                                    _16894 = _12106;
                                                    _16895 = _12108;
                                                }
                                                _12173 = _16891;
                                                _12174 = _16892;
                                                _12175 = _16893;
                                                _12176 = _16894;
                                                _12177 = _16895;
                                            }
                                            _12178 = 1u + _12082;
                                            bool _12179 = _12069 <= _12178;
                                            uint _12238;
                                            uint _12239;
                                            uint _12240;
                                            uint _12241;
                                            uint _12242;
                                            if (_12111 || (_12114 || _12179))
                                            {
                                                _12238 = _12173;
                                                _12239 = _12174;
                                                _12240 = _12175;
                                                _12241 = _12176;
                                                _12242 = _12177;
                                            }
                                            else
                                            {
                                                uint _16886;
                                                uint _16887;
                                                uint _16888;
                                                uint _16889;
                                                uint _16890;
                                                if (int(4294967295u) < int((_12178 | _12112) | _12095))
                                                {
                                                    precise float _12186 = 0.5f - _12088;
                                                    precise float _12188 = 0.5f - _12094;
                                                    precise float _12189 = 0.5f - _12079;
                                                    precise float _12190 = _12186 + float(int(_12095));
                                                    precise float _12192 = _12188 + float(int(_12112));
                                                    precise float _12193 = _12190 * _12190;
                                                    bool _12194 = _12190 == 0.0f;
                                                    precise float _12196 = _12189 + float(int(_12178));
                                                    float _12199 = rsqrt(mad(_12196, _12196, mad(_12192, _12192, _12193)));
                                                    precise float _12200 = _12199 * _12190;
                                                    bool _12201 = _12199 == 0.0f;
                                                    float _12203 = (_12201 || _12194) ? 0.0f : _12200;
                                                    precise float _12204 = _12199 * _12192;
                                                    precise float _12208 = _12199 * _12196;
                                                    float _12211 = (_12201 || (_12196 == 0.0f)) ? 0.0f : _12208;
                                                    precise float _12213 = (-0.0f) - _826;
                                                    precise float _12214 = _12213 * _12203;
                                                    precise float _12219 = (-0.0f) - _834;
                                                    precise float _12221 = (-0.0f) - _830;
                                                    float _12223 = clamp(mad(_12211, _12221, mad(_12219, (_12201 || (_12192 == 0.0f)) ? 0.0f : _12204, ((_12213 == 0.0f) || (_12203 == 0.0f)) ? 0.0f : _12214)), 0.0f, 1.0f);
                                                    float _12225 = asfloat(_12176);
                                                    bool _12226 = _12223 > _12225;
                                                    _16886 = _12226 ? _12178 : _12173;
                                                    _16887 = _12226 ? _12095 : _12174;
                                                    _16888 = _12226 ? _12112 : _12175;
                                                    _16889 = asuint(max(_12223, _12225));
                                                    _16890 = asuint(_12211);
                                                }
                                                else
                                                {
                                                    _16886 = _12173;
                                                    _16887 = _12174;
                                                    _16888 = _12175;
                                                    _16889 = _12176;
                                                    _16890 = _12177;
                                                }
                                                _12238 = _16886;
                                                _12239 = _16887;
                                                _12240 = _16888;
                                                _12241 = _16889;
                                                _12242 = _16890;
                                            }
                                            _12243 = 1u + _12095;
                                            bool _12245 = _12060 <= _12243;
                                            uint _12303;
                                            uint _12304;
                                            uint _12305;
                                            uint _12306;
                                            uint _12307;
                                            if (_12113 || (_12114 || _12245))
                                            {
                                                _12303 = _12238;
                                                _12304 = _12239;
                                                _12305 = _12240;
                                                _12306 = _12241;
                                                _12307 = _12242;
                                            }
                                            else
                                            {
                                                uint _12249 = (_12082 | _12112) | _12243;
                                                uint _16881;
                                                uint _16882;
                                                uint _16883;
                                                uint _16884;
                                                uint _16885;
                                                if (int(4294967295u) < int(_12249))
                                                {
                                                    precise float _12252 = 0.5f - _12088;
                                                    precise float _12254 = 0.5f - _12094;
                                                    precise float _12255 = 0.5f - _12079;
                                                    precise float _12256 = _12252 + float(int(_12243));
                                                    precise float _12258 = _12254 + float(int(_12112));
                                                    precise float _12259 = _12256 * _12256;
                                                    bool _12260 = _12256 == 0.0f;
                                                    precise float _12262 = _12255 + float(int(_12082));
                                                    float _12265 = rsqrt(mad(_12262, _12262, mad(_12258, _12258, _12259)));
                                                    precise float _12266 = _12265 * _12256;
                                                    bool _12267 = _12265 == 0.0f;
                                                    float _12269 = (_12267 || _12260) ? 0.0f : _12266;
                                                    precise float _12270 = _12265 * _12258;
                                                    precise float _12274 = _12265 * _12262;
                                                    precise float _12278 = (-0.0f) - _826;
                                                    precise float _12279 = _12278 * _12269;
                                                    precise float _12284 = (-0.0f) - _834;
                                                    precise float _12286 = (-0.0f) - _830;
                                                    float _12288 = clamp(mad((_12267 || (_12262 == 0.0f)) ? 0.0f : _12274, _12286, mad(_12284, (_12267 || (_12258 == 0.0f)) ? 0.0f : _12270, ((_12278 == 0.0f) || (_12269 == 0.0f)) ? 0.0f : _12279)), 0.0f, 1.0f);
                                                    uint _12289 = asuint(_12288);
                                                    float _12290 = asfloat(_12241);
                                                    bool _12291 = _12288 > _12290;
                                                    _16881 = _12291 ? _12082 : _12238;
                                                    _16882 = _12291 ? _12243 : _12239;
                                                    _16883 = _12291 ? _12112 : _12240;
                                                    _16884 = asuint(max(_12288, _12290));
                                                    _16885 = _12289;
                                                }
                                                else
                                                {
                                                    _16881 = _12238;
                                                    _16882 = _12239;
                                                    _16883 = _12240;
                                                    _16884 = _12241;
                                                    _16885 = _12249;
                                                }
                                                _12303 = _16881;
                                                _12304 = _16882;
                                                _12305 = _16883;
                                                _12306 = _16884;
                                                _12307 = _16885;
                                            }
                                            _12308 = (_12098 + 1u) + 1u;
                                            if (_12114 || (_12179 || _12245))
                                            {
                                                _12101 = _12303;
                                                _12103 = _12304;
                                                _12105 = _12305;
                                                _12107 = _12306;
                                                _12109 = _12307;
                                            }
                                            else
                                            {
                                                uint _12312 = (_12178 | _12112) | _12243;
                                                uint _16876;
                                                uint _16877;
                                                uint _16878;
                                                uint _16879;
                                                uint _16880;
                                                if (int(4294967295u) < int(_12312))
                                                {
                                                    precise float _12315 = 0.5f - _12088;
                                                    precise float _12317 = 0.5f - _12094;
                                                    precise float _12318 = 0.5f - _12079;
                                                    precise float _12319 = _12315 + float(int(_12243));
                                                    precise float _12321 = _12317 + float(int(_12112));
                                                    precise float _12322 = _12319 * _12319;
                                                    bool _12323 = _12319 == 0.0f;
                                                    precise float _12325 = _12318 + float(int(_12178));
                                                    float _12328 = rsqrt(mad(_12325, _12325, mad(_12321, _12321, _12322)));
                                                    precise float _12329 = _12328 * _12319;
                                                    bool _12330 = _12328 == 0.0f;
                                                    float _12332 = (_12330 || _12323) ? 0.0f : _12329;
                                                    precise float _12333 = _12328 * _12321;
                                                    precise float _12337 = _12328 * _12325;
                                                    precise float _12341 = (-0.0f) - _826;
                                                    precise float _12342 = _12341 * _12332;
                                                    precise float _12347 = (-0.0f) - _834;
                                                    precise float _12349 = (-0.0f) - _830;
                                                    float _12351 = clamp(mad((_12330 || (_12325 == 0.0f)) ? 0.0f : _12337, _12349, mad(_12347, (_12330 || (_12321 == 0.0f)) ? 0.0f : _12333, ((_12341 == 0.0f) || (_12332 == 0.0f)) ? 0.0f : _12342)), 0.0f, 1.0f);
                                                    uint _12352 = asuint(_12351);
                                                    float _12353 = asfloat(_12306);
                                                    bool _12354 = _12351 > _12353;
                                                    _16876 = _12354 ? _12178 : _12303;
                                                    _16877 = _12354 ? _12243 : _12304;
                                                    _16878 = _12354 ? _12112 : _12305;
                                                    _16879 = asuint(max(_12351, _12353));
                                                    _16880 = _12352;
                                                }
                                                else
                                                {
                                                    _16876 = _12303;
                                                    _16877 = _12304;
                                                    _16878 = _12305;
                                                    _16879 = _12306;
                                                    _16880 = _12312;
                                                }
                                                _12101 = _16876;
                                                _12103 = _16877;
                                                _12105 = _16878;
                                                _12107 = _16879;
                                                _12109 = _16880;
                                            }
                                            uint _12099 = (_12308 + 1u) + 1u;
                                            uint _12097 = _12096 + 1u;
                                            if ((_12099 == 8u) || (_12097 >= 4096u))
                                            {
                                                break;
                                            }
                                            else
                                            {
                                                _12096 = _12097;
                                                _12098 = _12099;
                                                _12100 = _12101;
                                                _12102 = _12103;
                                                _12104 = _12105;
                                                _12106 = _12107;
                                                _12108 = _12109;
                                                continue;
                                            }
                                        }
                                        uint _16871;
                                        uint _16872;
                                        uint _16873;
                                        uint _16874;
                                        uint _16875;
                                        if (4294967295u != _12105)
                                        {
                                            uint _12373 = _12069 * _12103;
                                            h_RWBuffer_float4_169_384[min((((_12101 + (((_12060 * uint(float(_11977))) * _12060) * _12069)) + _12373) + ((_12069 * _12105) * _12060)), 134217727u)] = 8.9683101716788292539118693330555e-44f.xxxx;
                                            _16871 = 64u;
                                            _16872 = _12112;
                                            _16873 = _12373;
                                            _16874 = _12243;
                                            _16875 = _12109;
                                        }
                                        else
                                        {
                                            _16871 = asuint(_12088);
                                            _16872 = _12112;
                                            _16873 = _12178;
                                            _16874 = _12243;
                                            _16875 = _12109;
                                        }
                                        _12392 = _16871;
                                        _12393 = _16872;
                                        _12394 = _16873;
                                        _12395 = _16874;
                                        _12396 = _16875;
                                    }
                                    bool _12397 = 500.0f > _657;
                                    uint _16783;
                                    uint _16786;
                                    uint _16789;
                                    uint _16792;
                                    uint _16795;
                                    uint _16798;
                                    bool _18115;
                                    bool _18174;
                                    if (_794 ? (_10262 ? false : (!_12397)) : true)
                                    {
                                        _16783 = _658;
                                        _16786 = _11909;
                                        _16789 = _11910;
                                        _16792 = 0u;
                                        _16795 = 0u;
                                        _16798 = _12392;
                                        _18115 = _18113;
                                        _18174 = true;
                                    }
                                    else
                                    {
                                        uint _12402 = _215 & 4294967040u;
                                        uint _12403 = _216 & 255u;
                                        uint _12404 = _12402 | 48u;
                                        uint _12411 = uint((uint64_t(_215) | (uint64_t(_216 & 65535u) << 32ull)) >> 8ull);
                                        uint _12414 = (_12403 & 255u) << 16u;
                                        uint _12416 = min(((_12404 >> 16u) | _12414), 2097151u);
                                        uint _12419 = min((_12416 << 3u), 2147483584u) >> 2u;
                                        float2 _12426 = float2(0.0f, 0.0f);
                                        uint _12429 = asuint(_12426.x);
                                        uint _12439 = min((_205 + _12429), NULL_SLOT);
                                        uint _12448 = asuint(asfloat((1u)));
                                        uint _12456 = countbits((WaveGetLaneIndex() >= 32u) ? 4294967295u : ((1u << (WaveGetLaneIndex() & 31u)) - 1u)) << 2u;
                                        uint _12462;
                                        uint _12815;
                                        uint _12464;
                                        uint _12466;
                                        uint _12468;
                                        uint _12470;
                                        uint _12472;
                                        uint _12474;
                                        uint _12476;
                                        uint _12478;
                                        uint _12480;
                                        uint _12482;
                                        uint _12484;
                                        uint _12486;
                                        uint _12488;
                                        uint _12490;
                                        uint _12492;
                                        uint _12494;
                                        uint _12496;
                                        uint _12498;
                                        uint _12500;
                                        uint _12502;
                                        uint _12504;
                                        uint _12506;
                                        uint _12508;
                                        uint _12510;
                                        uint _12512;
                                        bool _16742;
                                        bool _18114;
                                        uint _12459 = 0u;
                                        uint _12461 = 0u;
                                        uint _12463 = 1176256512u;
                                        uint _12465 = 1176256512u;
                                        uint _12467 = 0u;
                                        uint _12469 = 0u;
                                        uint _12471 = 0u;
                                        uint _12473 = _12456;
                                        uint _12475 = _835;
                                        uint _12477 = _853;
                                        uint _12479 = _827;
                                        uint _12481 = _857;
                                        uint _12483 = 0u;
                                        uint _12485 = _831;
                                        uint _12487 = _12393;
                                        uint _12489 = _12394;
                                        uint _12491 = _12395;
                                        uint _12493 = _12396;
                                        uint _12495 = _849;
                                        uint _12497 = _12448;
                                        uint _12499 = _12411;
                                        uint _12501 = 0u;
                                        uint _12503 = _12448;
                                        uint _12505 = 4294967295u;
                                        uint _12507 = 4294967295u;
                                        uint _12509 = 4294967295u;
                                        uint _12511 = _10246;
                                        bool _12513;
                                        // Site 3 (console E 0x4D20, X 0x54A0): the walk as a host ray query of structure view 1 (t249).
                                        // Ray: origin (_853, _857, _849), direction (_835, _827, _831), t max _12463, t min 0, mask
                                        // 0xFF, no culling, every triangle non-opaque (state bits 4-5 = 2). Its inline body: a
                                        // front face (kind 0xFE) is not taken and keeps the nearest front t in _12465; a back face
                                        // commits.
                                        bool rq3_hit = false;
                                        float rq3_t = 0.0f;
                                        // The pass count and the cap flag the stop in the loop below leaves (0 when the query runs no candidate).
                                        _12462 = 0u;
                                        _12815 = 0u;
                                        {
                                            float3 rq_o = float3(asfloat(_853), asfloat(_857), asfloat(_849));
                                            float3 rq_d = float3(asfloat(_835), asfloat(_827), asfloat(_831));
                                            float rq_tmax = asfloat(_12463);
                                            if ((0.0f < rq_tmax) && !any(isnan(rq_o)) && !any(isnan(rq_d)))
                                            {
                                                RayDesc rq_ray = { rq_o, 0.0f, rq_d, rq_tmax };
                                                RayQuery<RAY_FLAG_FORCE_NON_OPAQUE | RAY_FLAG_SKIP_PROCEDURAL_PRIMITIVES> rq;
                                                rq.TraceRayInline(scene1, RAY_FLAG_FORCE_NON_OPAQUE | RAY_FLAG_SKIP_PROCEDURAL_PRIMITIVES, 255u, rq_ray);
                                                while (rq.Proceed())
                                                {
                                                    // The title's stop (console 0x4EDC-0x4F04): a pass a candidate; at the cap (cb +0x1AC, _1008 <= the
                                                    // count) the cap flag is all ones and the query ends.
                                                    _12462 += 1u;
                                                    if (_1008 <= _12462)
                                                    {
                                                        _12815 = 4294967295u;
                                                        rq.Abort();
                                                        break;
                                                    }
                                                    float rq_ct = rq.CandidateTriangleRayT();
                                                    if (rq.CandidateTriangleFrontFace())
                                                    {
                                                        // The walk's min, as the translation computes v_min_f32 (0x533c-0x534c).
                                                        uint rq_or = _12465 | asuint(rq_ct);
                                                        _12465 = asuint(((rq_or & 2147483647u) == 0u) ? asfloat(rq_or) : min(asfloat(_12465), rq_ct));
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
                                        }
                                        _12482 = _12481;  // walk state, not read (dead in the compiled program)
                                        _12470 = rq3_hit ? 1u : _12469;
                                        _12466 = _12465;
                                        _12464 = rq3_hit ? asuint(rq3_t) : _12463;
                                        _16742 = true;
                                        _18114 = false;
                                        uint _16782;
                                        uint _16785;
                                        uint _16788;
                                        uint _16791;
                                        uint _16794;
                                        uint _16797;
                                        bool _18173;
                                        if (_16742)
                                        {
                                            bool _14358 = 4294967295u == _12815;
                                            bool _14359 = 4u > (4u & _12470);
                                            bool _14364 = 0u != _12470;
                                            bool _14369 = 0u != ((_794 && (_10262 ? _14364 : (_12397 && _14364))) ? ((_794 && (_10262 ? _14359 : (_12397 && _14359))) ? 1u : 2u) : 0u);
                                            bool _14371 = _14358 ? false : (!_14369);
                                            uint _14428;
                                            if (_10262 ? _14371 : (_12397 ? _14371 : true))
                                            {
                                                _14428 = 0u;
                                            }
                                            else
                                            {
                                                uint _14389 = min((cbo_202_4128 + 720u), 2147483584u) >> 2u;
                                                float2 _14396 = asfloat(uint2(cb_202_4128.Load<uint>(_14389 * 4 + 0), cb_202_4128.Load<uint>((_14389 + 1u) * 4 + 0)));
                                                float _14397 = _14396.x;
                                                precise float _14399 = _14397 + _10975;
                                                precise float _14400 = _10975 - _14397;
                                                float _14402 = asfloat(_12466);
                                                bool _14403 = _14399 > _14402;
                                                float _14404 = asfloat(_12464);
                                                bool _14405 = _14400 < _14404;
                                                bool _14407 = _14403 ? (!_14405) : true;
                                                bool _14409 = _14358 ? _14407 : (_14369 && _14407);
                                                bool _14411 = _10262 ? _14409 : (_12397 && _14409);
                                                precise float _14412 = _10975 - _14396.y;
                                                bool _14418 = (_14404 < _14402) && (_14404 >= asfloat(_14411 ? asuint(_14412) : asuint(_14400)));
                                                bool _14420 = _14403 ? (_14405 ? false : _14418) : _14418;
                                                bool _14422 = _14358 ? _14420 : (_14369 && _14420);
                                                _14428 = _14411 ? ((_794 && (_10262 ? _14422 : (_12397 && _14422))) ? 4294967295u : 0u) : 4294967295u;
                                            }
                                            bool _14429 = 4294967295u == _14428;
                                            _16782 = _12464;
                                            _16785 = _11909;
                                            _16788 = _11910;
                                            _16791 = uint(_794 && (_10262 ? _14429 : (_12397 && _14429)));
                                            _16794 = 0u;
                                            _16797 = _12482;
                                            _18173 = true;
                                        }
                                        else
                                        {
                                            _16782 = _591;
                                            _16785 = _591;
                                            _16788 = _591;
                                            _16791 = _591;
                                            _16794 = _591;
                                            _16797 = _591;
                                            _18173 = false;
                                        }
                                        _16783 = _16782;
                                        _16786 = _16785;
                                        _16789 = _16788;
                                        _16792 = _16791;
                                        _16795 = _16794;
                                        _16798 = _16797;
                                        _18115 = _18114;
                                        _18174 = _18173;
                                    }
                                    _16784 = _16783;
                                    _16787 = _16786;
                                    _16790 = _16789;
                                    _16793 = _16792;
                                    _16796 = _16795;
                                    _16799 = _16798;
                                    _18116 = _18115;
                                    _18175 = _18174;
                                }
                                else
                                {
                                    _16784 = _591;
                                    _16787 = _591;
                                    _16790 = _591;
                                    _16793 = _591;
                                    _16796 = _591;
                                    _16799 = _591;
                                    _18116 = _18113;
                                    _18175 = false;
                                }
                                _14437 = _16784;
                                _14438 = _16787;
                                _14439 = _16790;
                                _14440 = _16793;
                                _14441 = _16796;
                                _14442 = _16799;
                                _18117 = _18116;
                                _16738 = _18175;
                            }
                            else
                            {
                                _14437 = _658;
                                _14438 = 65535u;
                                _14439 = 65535u;
                                _14440 = 0u;
                                _14441 = _10242;
                                _14442 = asuint(_11056);
                                _18117 = _18112;
                                _16738 = true;
                            }
                            uint _16764;
                            uint _16766;
                            uint _16768;
                            uint _16770;
                            uint _16772;
                            uint _16774;
                            uint _16776;
                            uint _16778;
                            bool _18172;
                            if (_16738)
                            {
                                uint _16763;
                                uint _16765;
                                uint _16767;
                                uint _16769;
                                uint _16771;
                                uint _16773;
                                uint _16775;
                                uint _16777;
                                if (_256)
                                {
                                    uint _14444 = (16383u & _10235) * 116u;
                                    uint _14445 = _14444 + 4u;
                                    uint _14459 = _14445 + sh_202_576;
                                    uint _14469 = asuint(asfloat(h_ByteAddressBuffer_202_576.Load<uint>((((_14459 < sh_202_576) ? _14445 : _14459) >> 2u) * 4 + 0)));
                                    uint _15010;
                                    uint _15011;
                                    uint _15012;
                                    if (0u == (304u & _14469))
                                    {
                                        uint _14473 = _14444 + 20u;
                                        uint _14487 = _14473 + sh_202_576;
                                        uint _14497 = asuint(asfloat(h_ByteAddressBuffer_202_576.Load<uint>((((_14487 < sh_202_576) ? _14473 : _14487) >> 2u) * 4 + 0)));
                                        uint _14498 = _14444 + 88u;
                                        uint _14499 = _14498 + sh_202_576;
                                        uint _14507 = asuint(asfloat(h_ByteAddressBuffer_202_576.Load<uint>((((_14499 < sh_202_576) ? _14498 : _14499) >> 2u) * 4 + 0)));
                                        bool _14509 = 0u != _14497;
                                        uint _14513 = _14507 >> 9u;
                                        uint _14514 = _14507 >> 18u;
                                        float _14517 = float(510u & _14507);
                                        float _14525 = float(510u & _14513);
                                        float _14528 = float(510u & _14514);
                                        float _14529 = exp2(float(int((_14507 >> 27u) - 24u)));
                                        float _14531 = asfloat((1u == (1u & _14507)) ? 3212836864u : 1065353216u);
                                        precise float _14532 = _14531 * _14517;
                                        float _14536 = _14532;
                                        float _14539 = asfloat((1u == (1u & _14513)) ? 3212836864u : 1065353216u);
                                        precise float _14540 = _14539 * _14525;
                                        float _14544 = _14540;
                                        bool _14546 = 0u == (8u & _14469);
                                        precise float _14547 = _14544 * _14529;
                                        float _14553 = asfloat((1u == (1u & _14514)) ? 3212836864u : 1065353216u);
                                        precise float _14554 = _14553 * _14528;
                                        float _14558 = _14554;
                                        precise float _14560 = _14536 * _14529;
                                        precise float _14565 = _14558 * _14529;
                                        uint _16779;
                                        uint _16780;
                                        uint _16781;
                                        if (_14509 ? (!_14546) : true)
                                        {
                                            _16779 = asuint(_14565);
                                            _16780 = asuint(_14547);
                                            _16781 = asuint(_14560);
                                        }
                                        else
                                        {
                                            uint _14572 = _14444 + 12u;
                                            uint _14586 = _14572 + sh_202_576;
                                            uint _14597 = _14444 + 24u;
                                            uint _14598 = _14597 + sh_202_576;
                                            uint _14606 = asuint(asfloat(h_ByteAddressBuffer_202_576.Load<uint>((((_14598 < sh_202_576) ? _14597 : _14598) >> 2u) * 4 + 0)));
                                            uint _14607 = _14444 + 28u;
                                            uint _14608 = _14607 + sh_202_576;
                                            uint _14612 = ((_14608 < sh_202_576) ? _14607 : _14608) >> 2u;
                                            float2 _14619 = asfloat(uint2(h_ByteAddressBuffer_202_576.Load<uint>(_14612 * 4 + 0), h_ByteAddressBuffer_202_576.Load<uint>((_14612 + 1u) * 4 + 0)));
                                            uint _14621 = asuint(_14619.x);
                                            uint _14623 = asuint(_14619.y);
                                            float _14624 = asfloat(_10241);
                                            precise float _14625 = 1.0f - _14624;
                                            float _14626 = asfloat(_10236);
                                            precise float _14627 = _14625 - _14626;
                                            uint _14628 = asuint(asfloat(h_ByteAddressBuffer_202_576.Load<uint>((((_14586 < sh_202_576) ? _14572 : _14586) >> 2u) * 4 + 0))) << 5u;
                                            bool _14629 = int(0u) > int(_14606);
                                            uint _14784;
                                            uint _14785;
                                            uint _14786;
                                            uint _14787;
                                            uint _14788;
                                            if (_14629)
                                            {
                                                uint _14631 = min((_14628 >> 5u), TITLE_LIMIT);
                                                uint _14632 = _14631;
                                                uint _14636 = min((min(_14631, 2097151u) << 2u), 2147483584u);
                                                uint _14643 = min(asuint(asfloat(view_shifts.Load<uint>((_14636 >> 2u) * 4 + 0))), 2147483584u) >> 2u;
                                                float2 _14650 = asfloat(uint2(heap_ByteAddressBuffer(NonUniformResourceIndex(_14632)).Load<uint>(_14643 * 4 + 0), heap_ByteAddressBuffer(NonUniformResourceIndex(_14632)).Load<uint>((_14643 + 1u) * 4 + 0)));
                                                uint _14657 = ((asuint(_14650.x) << 4u) & 2097136u) | 12u;
                                                uint _14659 = (_10237 << 2u) + _14657;
                                                uint _14664 = asuint(asfloat(view_shifts.Load<uint>((_14636 >> 2u) * 4 + 0)));
                                                uint _14665 = _14659 + _14664;
                                                uint _14673 = asuint(asfloat(heap_ByteAddressBuffer(NonUniformResourceIndex(_14632)).Load<uint>((min(((_14665 < _14664) ? _14659 : _14665), 2147483584u) >> 2u) * 4 + 0)));
                                                uint _14680 = asuint(asfloat(view_shifts.Load<uint>((_14636 >> 2u) * 4 + 0)));
                                                uint _14681 = 12u + (32752u & (_14673 >> 17u));
                                                uint _14682 = _14681 + _14680;
                                                uint _14686 = ((_14682 < _14680) ? _14681 : _14682) >> 2u;
                                                float2 _14693 = asfloat(uint2(heap_ByteAddressBuffer(NonUniformResourceIndex(_14632)).Load<uint>(_14686 * 4 + 0), heap_ByteAddressBuffer(NonUniformResourceIndex(_14632)).Load<uint>((_14686 + 1u) * 4 + 0)));
                                                uint _14707 = (_14657 + (asuint(_14650.y) << 2u)) + ((((asuint(_14693.x) << 2u) & 65536u) | (65535u & asuint(_14693.y))) << 1u);
                                                uint _14708 = _14707 + (254u & (_14673 << 1u));
                                                uint _14709 = 2147483644u & _14708;
                                                uint _14714 = asuint(asfloat(view_shifts.Load<uint>((_14636 >> 2u) * 4 + 0)));
                                                uint _14715 = _14709 + _14714;
                                                uint _14723 = asuint(asfloat(heap_ByteAddressBuffer(NonUniformResourceIndex(_14632)).Load<uint>((min(((_14715 < _14714) ? _14709 : _14715), 2147483584u) >> 2u) * 4 + 0)));
                                                uint _14729 = 1u & (_14708 >> 1u);
                                                uint _14730 = _14707 + (254u & (_14673 >> 6u));
                                                uint _14735 = 2147483644u & _14730;
                                                uint _14740 = asuint(asfloat(view_shifts.Load<uint>((_14636 >> 2u) * 4 + 0)));
                                                uint _14741 = _14735 + _14740;
                                                uint _14749 = asuint(asfloat(heap_ByteAddressBuffer(NonUniformResourceIndex(_14632)).Load<uint>((min(((_14741 < _14740) ? _14735 : _14741), 2147483584u) >> 2u) * 4 + 0)));
                                                uint _14756 = _14707 + (254u & (_14673 >> 13u));
                                                uint _14758 = 2147483644u & _14756;
                                                uint _14766 = asuint(asfloat(view_shifts.Load<uint>((_14636 >> 2u) * 4 + 0)));
                                                uint _14767 = _14758 + _14766;
                                                uint _14775 = asuint(asfloat(heap_ByteAddressBuffer(NonUniformResourceIndex(_14632)).Load<uint>((min(((_14767 < _14766) ? _14758 : _14767), 2147483584u) >> 2u) * 4 + 0)));
                                                uint _14779 = 1u & (_14756 >> 1u);
                                                _14784 = _14779;
                                                _14785 = _14729;
                                                _14786 = (_14509 && (_14546 && (1u == _14779))) ? (_14775 >> 16u) : (65535u & _14775);
                                                _14787 = (_14509 && (_14546 && (1u == (1u & (_14730 >> 1u))))) ? (_14749 >> 16u) : (65535u & _14749);
                                                _14788 = (_14509 && (_14546 && (1u == _14729))) ? (_14723 >> 16u) : (65535u & _14723);
                                            }
                                            else
                                            {
                                                _14784 = _14628;
                                                _14785 = _14606;
                                                _14786 = asuint(_14558);
                                                _14787 = asuint(_14529);
                                                _14788 = _14442;
                                            }
                                            uint _14812;
                                            uint _14813;
                                            uint _14814;
                                            if (_14629)
                                            {
                                                _14812 = _14786;
                                                _14813 = _14787;
                                                _14814 = _14788;
                                            }
                                            else
                                            {
                                                uint _14792 = (2147483647u & _14785) + ((_10237 << 1u) + _10237);
                                                uint _14795 = (min((_14784 >> 5u), TITLE_LIMIT));
                                                _14812 = asuint(heap_Buffer_float4(NonUniformResourceIndex(_14795)).Load(min((2u + _14792), 134217727u)).x);
                                                _14813 = asuint(heap_Buffer_float4(NonUniformResourceIndex(_14795)).Load(min((1u + _14792), 134217727u)).x);
                                                _14814 = asuint(heap_Buffer_float4(NonUniformResourceIndex(_14795)).Load(min(_14792, 134217727u)).x);
                                            }
                                            uint _14821 = (min(((_14497 << 5u) >> 5u), TITLE_LIMIT));
                                            uint _14827 = asuint(heap_Buffer_float4(NonUniformResourceIndex(_14821)).Load(min((1u + ((_14814 + _14621) * _14623)), 134217727u)).x);
                                            uint _14830 = _14827 >> 9u;
                                            uint _14831 = _14827 >> 18u;
                                            float _14841 = float(510u & _14827);
                                            float _14845 = exp2(float(int((_14827 >> 27u) - 24u)));
                                            float _14847 = float(510u & _14830);
                                            float _14848 = float(510u & _14831);
                                            precise float _14850 = _14845 * _14627;
                                            float _14854 = ((_14845 == 0.0f) || (_14627 == 0.0f)) ? 0.0f : _14850;
                                            precise float _14860 = _14854 * _14841;
                                            bool _14861 = _14854 == 0.0f;
                                            float _14864 = (_14861 || (_14841 == 0.0f)) ? 0.0f : _14860;
                                            precise float _14865 = _14854 * _14847;
                                            float _14868 = (_14861 || (_14847 == 0.0f)) ? 0.0f : _14865;
                                            precise float _14872 = _14854 * _14848;
                                            float _14875 = (_14861 || (_14848 == 0.0f)) ? 0.0f : _14872;
                                            float _14876 = asfloat((_14509 && (_14546 && (1u == (1u & _14827)))) ? 3212836864u : 1065353216u);
                                            precise float _14877 = _14864 * _14876;
                                            float _14882 = asfloat((_14509 && (_14546 && (1u == (1u & _14830)))) ? 3212836864u : 1065353216u);
                                            precise float _14883 = _14868 * _14882;
                                            float _14888 = asfloat((_14509 && (_14546 && (1u == (1u & _14831)))) ? 3212836864u : 1065353216u);
                                            precise float _14889 = _14875 * _14888;
                                            uint _14897 = asuint(heap_Buffer_float4(NonUniformResourceIndex(_14821)).Load(min((1u + ((_14813 + _14621) * _14623)), 134217727u)).x);
                                            uint _14900 = _14897 >> 18u;
                                            uint _14901 = _14897 >> 9u;
                                            float _14915 = exp2(float(int((_14897 >> 27u) - 24u)));
                                            float _14917 = float(510u & _14901);
                                            float _14918 = float(510u & _14897);
                                            float _14919 = float(510u & _14900);
                                            precise float _14925 = _14915 * _14624;
                                            float _14929 = ((_14915 == 0.0f) || (_14624 == 0.0f)) ? 0.0f : _14925;
                                            precise float _14933 = _14929 * _14918;
                                            bool _14934 = _14929 == 0.0f;
                                            precise float _14938 = _14929 * _14917;
                                            precise float _14942 = _14929 * _14919;
                                            uint _14955 = asuint(heap_Buffer_float4(NonUniformResourceIndex(_14821)).Load(min((1u + ((_14812 + _14621) * _14623)), 134217727u)).x);
                                            uint _14958 = _14955 >> 9u;
                                            uint _14959 = _14955 >> 18u;
                                            float _14962 = float(510u & _14955);
                                            float _14969 = float(510u & _14958);
                                            float _14973 = exp2(float(int((_14955 >> 27u) - 24u)));
                                            float _14975 = float(510u & _14959);
                                            precise float _14980 = _14973 * _14626;
                                            float _14984 = ((_14973 == 0.0f) || (_14626 == 0.0f)) ? 0.0f : _14980;
                                            precise float _14988 = _14984 * _14962;
                                            bool _14989 = _14984 == 0.0f;
                                            precise float _14993 = _14984 * _14969;
                                            precise float _14997 = _14984 * _14975;
                                            _16779 = asuint(mad((_14989 || (_14975 == 0.0f)) ? 0.0f : _14997, asfloat((_14509 && (_14546 && (1u == (1u & _14959)))) ? 3212836864u : 1065353216u), mad((_14934 || (_14919 == 0.0f)) ? 0.0f : _14942, asfloat((_14509 && (_14546 && (1u == (1u & _14900)))) ? 3212836864u : 1065353216u), ((_14875 == 0.0f) || (_14888 == 0.0f)) ? 0.0f : _14889)));
                                            _16780 = asuint(mad((_14989 || (_14969 == 0.0f)) ? 0.0f : _14993, asfloat((_14509 && (_14546 && (1u == (1u & _14958)))) ? 3212836864u : 1065353216u), mad((_14934 || (_14917 == 0.0f)) ? 0.0f : _14938, asfloat((_14509 && (_14546 && (1u == (1u & _14901)))) ? 3212836864u : 1065353216u), ((_14868 == 0.0f) || (_14882 == 0.0f)) ? 0.0f : _14883)));
                                            _16781 = asuint(mad((_14989 || (_14962 == 0.0f)) ? 0.0f : _14988, asfloat((_14509 && (_14546 && (1u == (1u & _14955)))) ? 3212836864u : 1065353216u), mad((_14934 || (_14918 == 0.0f)) ? 0.0f : _14933, asfloat((_14509 && (_14546 && (1u == (1u & _14897)))) ? 3212836864u : 1065353216u), ((_14864 == 0.0f) || (_14876 == 0.0f)) ? 0.0f : _14877)));
                                        }
                                        _15010 = _16779;
                                        _15011 = _16780;
                                        _15012 = _16781;
                                    }
                                    else
                                    {
                                        _15010 = 0u;
                                        _15011 = 0u;
                                        _15012 = 0u;
                                    }
                                    uint _15013 = 2147483647u & _15012;
                                    uint _15014 = 2147483647u & _15011;
                                    uint _15015 = 2147483647u & _15010;
                                    float _15032 = asfloat(_15013);
                                    float _15041 = clamp(_15032, 0.0f, 65408.0f);
                                    float _15043 = asfloat(_15014);
                                    float _15051 = clamp(_15043, 0.0f, 65408.0f);
                                    float _15053 = asfloat(_15015);
                                    float _15061 = clamp(_15053, 0.0f, 65408.0f);
                                    float _15074 = max(1.52587890625e-05f, _15041);
                                    float _15082 = max(_15074, _15051);
                                    uint _15096 = 125845504u + asuint(max(_15082, _15061));
                                    uint _15100 = 2139095040u & _15096;
                                    float _15101 = asfloat(_15100);
                                    precise float _15102 = _15101 + _15051;
                                    precise float _15104 = _15101 + _15061;
                                    precise float _15108 = _15101 + _15041;
                                    uint tl_169_544 = table_lists.Load<uint>(((((_169 + 544u) >> 5u) << 2u) >> 2u) * 4 + 0);
                                    uint s_169_544 = min(tl_169_544, NULL_SLOT);
                                    RWTexture2D<float4> h_RWTexture2D_float4_169_544 = heap_RWTexture2D_float4(s_169_544);
                                    h_RWTexture2D_float4_169_544[uint2(_240, _241)] = asfloat((((((0.0f <= asfloat(_15011)) ? 0u : 512u) | uint(!(0.0f <= asfloat(_15012)))) | ((0.0f <= asfloat(_15010)) ? 0u : 262144u)) | (510u & asuint(_15108))) | (4294704128u & (((asuint(_15104) << 18u) | ((_15100 << 4u) + 268435456u)) | (asuint(_15102) << 9u)))).xxxx;
                                    _16763 = _15096;
                                    _16765 = _14438;
                                    _16767 = _14439;
                                    _16769 = _14440;
                                    _16771 = _11069;
                                    _16773 = _11066;
                                    _16775 = _11685;
                                    _16777 = _14441;
                                }
                                else
                                {
                                    _16763 = _14437;
                                    _16765 = _14438;
                                    _16767 = _14439;
                                    _16769 = _14440;
                                    _16771 = _11069;
                                    _16773 = _11066;
                                    _16775 = _11685;
                                    _16777 = _14441;
                                }
                                _16764 = _16763;
                                _16766 = _16765;
                                _16768 = _16767;
                                _16770 = _16769;
                                _16772 = _16771;
                                _16774 = _16773;
                                _16776 = _16775;
                                _16778 = _16777;
                                _18172 = true;
                            }
                            else
                            {
                                _16764 = _591;
                                _16766 = _591;
                                _16768 = _591;
                                _16770 = _591;
                                _16772 = _591;
                                _16774 = _591;
                                _16776 = _591;
                                _16778 = _591;
                                _18172 = false;
                            }
                            _15187 = _16764;
                            _15188 = _16766;
                            _15189 = _16768;
                            _15190 = _16770;
                            _15191 = _16772;
                            _15192 = _16774;
                            _15193 = _16776;
                            _15194 = _16778;
                            _18118 = _18117;
                            _16736 = _18172;
                        }
                        uint _16744;
                        uint _16750;
                        if (_16736)
                        {
                            uint tl_169_576 = table_lists.Load<uint>(((((_169 + 576u) >> 5u) << 2u) >> 2u) * 4 + 0);
                            uint s_169_576 = min(tl_169_576, NULL_SLOT);
                            RWTexture2D<float4> h_RWTexture2D_float4_169_576 = heap_RWTexture2D_float4(s_169_576);
                            h_RWTexture2D_float4_169_576[uint2(_240, _241)] = float4(asfloat(_10856), h_RWTexture2D_float4_169_576[uint2(_240, _241)].xxxx.yzw).x;
                            uint _15271;
                            if (_256)
                            {
                                _15271 = asuint(asfloat(cb_202_4128.Load<uint>((min(cbo_202_4128, 2147483584u) >> 2u) * 4 + 0)));
                            }
                            else
                            {
                                uint _16762;
                                if (_621)
                                {
                                    _16762 = asuint(asfloat(cb_202_4128.Load<uint>((min((cbo_202_4128 + 16u), 2147483584u) >> 2u) * 4 + 0)));
                                }
                                else
                                {
                                    _16762 = asuint(asfloat(cb_202_4128.Load<uint>((min((cbo_202_4128 + 32u), 2147483584u) >> 2u) * 4 + 0)));
                                }
                                _15271 = _16762;
                            }
                            float _15279 = mad(asfloat(_15271), float(_241), float(_240));
                            precise float _15280 = 3.0f * _15279;
                            uint _15284 = uint((_15279 == 0.0f) ? 0.0f : _15280);
                            bool _15285 = 0u == _15193;
                            uint _15414;
                            uint _15415;
                            uint _15416;
                            uint tl_169_512 = table_lists.Load<uint>(((((_169 + 512u) >> 5u) << 2u) >> 2u) * 4 + 0);
                            uint s_169_512 = min(tl_169_512, NULL_SLOT);
                            RWBuffer<float4> h_RWBuffer_float4_169_512 = heap_RWBuffer_float4(s_169_512);
                            if (_15285)
                            {
                                float _15286 = asfloat(_10241);
                                precise float _15287 = 2047.0f * _15286;
                                float _15291 = asfloat(_10236);
                                precise float _15292 = 2047.0f * _15291;
                                uint _15298 = _10233 << 10u;
                                uint _15378 = 268433408u & (_10237 << 11u);
                                h_RWBuffer_float4_169_512[min(_15284, 134217727u)] = asfloat((((uint((_15291 == 0.0f) ? 0.0f : _15292) << 16u) | (_10230 << 27u)) | ((0u != _15194) ? 32768u : 0u)) | (32767u & ((_15187 & 4294901760u) | (uint(asuint16(float16_t(asfloat(_10856)))) & 65535u)))).xxxx;
                                h_RWBuffer_float4_169_512[min((1u + _15284), 134217727u)] = asfloat(((130048u & _15298) | (_10234 << 17u)) | (1023u & _10231)).xxxx;
                                h_RWBuffer_float4_169_512[min((2u + _15284), 134217727u)] = asfloat((((((0u != _10240) ? 2147483648u : 0u) | ((0u != _10238) ? 1073741824u : 0u)) | uint((_15286 == 0.0f) ? 0.0f : _15287)) | _15378) | ((0u != _15190) ? 268435456u : 0u)).xxxx;
                                uint tl_169_448 = table_lists.Load<uint>(((((_169 + 448u) >> 5u) << 2u) >> 2u) * 4 + 0);
                                uint s_169_448 = min(tl_169_448, NULL_SLOT);
                                RWBuffer<float4> h_RWBuffer_float4_169_448 = heap_RWBuffer_float4(s_169_448);
                                h_RWBuffer_float4_169_448[min(uint(_15279), 134217727u)] = asfloat(_10229).xxxx;
                                _15414 = _15298;
                                _15415 = _15378;
                                _15416 = _10229;
                            }
                            else
                            {
                                _15414 = _15191;
                                _15415 = _15192;
                                _15416 = _10230;
                            }
                            uint _15743;
                            uint _15744;
                            if (_15285)
                            {
                                _15743 = _15188;
                                _15744 = _15189;
                            }
                            else
                            {
                                uint _15709;
                                if (int(4294967295u) < int(_10229))
                                {
                                    bool _15418 = 31u == _15416;
                                    uint _15679;
                                    if (_15418)
                                    {
                                        uint _16761;
                                        if (1u == (1u & (_262 >> 26u)))
                                        {
                                            float _15419 = asfloat(_15414);
                                            float _15421 = asfloat(_15415);
                                            uint _16760;
                                            if (((-1.0f) != _15419) ? (!((-1.0f) != _15421)) : true)
                                            {
                                                _16760 = 3296329728u;
                                            }
                                            else
                                            {
                                                uint _15440 = 68u + sh_169_192;
                                                uint _15448 = 72u + sh_169_192;
                                                precise float _15483 = asfloat(h_ByteAddressBuffer_169_192.Load<uint>((((_15440 < sh_169_192) ? 68u : _15440) >> 2u) * 4 + 0)) * _15419;
                                                precise float _15484 = asfloat(h_ByteAddressBuffer_169_192.Load<uint>((((_15448 < sh_169_192) ? 72u : _15448) >> 2u) * 4 + 0)) * _15421;
                                                uint _15485 = uint(_15483);
                                                uint _15486 = uint(_15484);
                                                uint _15508;
                                                uint tl_202_4224 = table_lists.Load<uint>(((((_202 + 4224u) >> 5u) << 2u) >> 2u) * 4 + 0);
                                                bool cbp_202_4224 = (tl_202_4224 >> 31u) != 0u;
                                                uint cbo_202_4224 = cbp_202_4224 ? (tl_202_4224 << 4u) : 0u;
                                                uint cbs_202_4224 = min((cbp_202_4224 ? HEAP_VIEW_SLOT : tl_202_4224), NULL_SLOT);
                                                ByteAddressBuffer cb_202_4224 = heap_ByteAddressBuffer(cbs_202_4224);
                                                if (asfloat(uint2(_591, cb_202_4224.Load<uint>(((min((cbo_202_4224 + 2832u), 2147483584u) >> 2u) + 1u) * 4 + 0))).y == (-1.0f))
                                                {
                                                    _15508 = 3296329728u;
                                                }
                                                else
                                                {
                                                    _15508 = asuint(asfloat(cb_202_4224.Load<uint>((min((cbo_202_4224 + 2352u), 2147483584u) >> 2u) * 4 + 0)));
                                                }
                                                uint tl_202_4000 = table_lists.Load<uint>(((((_202 + 4000u) >> 5u) << 2u) >> 2u) * 4 + 0);
                                                uint s_202_4000 = min(tl_202_4000, NULL_SLOT);
                                                Texture2D<float4> h_Texture2D_float4_202_4000 = heap_Texture2D_float4(s_202_4000);
                                                float4 _15536 = h_Texture2D_float4_202_4000.Load(int3(uint2(_15485, _15486), 0u));
                                                float _15538 = _15536.x;
                                                uint tl_202_2432 = table_lists.Load<uint>(((((_202 + 2432u) >> 5u) << 2u) >> 2u) * 4 + 0);
                                                uint s_202_2432 = min(tl_202_2432, NULL_SLOT);
                                                Texture2D<float4> h_Texture2D_float4_202_2432 = heap_Texture2D_float4(s_202_2432);
                                                float4 _15539 = h_Texture2D_float4_202_2432.Load(int3(uint2(_15485, _15486), 0u));
                                                float _15541 = _15539.x;
                                                bool _15542 = 0.0f < _15538;
                                                bool _15543 = 0.0f < _15541;
                                                uint _16759;
                                                if (_15542 ? false : (!_15543))
                                                {
                                                    _16759 = _15508;
                                                }
                                                else
                                                {
                                                    bool _15546 = _15541 > _15538;
                                                    bool _15547 = !_15546;
                                                    uint _15580;
                                                    if (_15542 ? _15547 : (_15543 ? _15547 : true))
                                                    {
                                                        _15580 = _15508;
                                                    }
                                                    else
                                                    {
                                                        uint tl_202_896 = table_lists.Load<uint>(((((_202 + 896u) >> 5u) << 2u) >> 2u) * 4 + 0);
                                                        uint s_202_896 = min(tl_202_896, NULL_SLOT);
                                                        ByteAddressBuffer h_ByteAddressBuffer_202_896 = heap_ByteAddressBuffer(s_202_896);
                                                        uint sh_202_896 = view_shifts.Load<uint>((min((min(tl_202_896, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0);
                                                        uint _15570 = 880u + sh_202_896;
                                                        _15580 = asuint(asfloat(h_ByteAddressBuffer_202_896.Load<uint>((((_15570 < sh_202_896) ? 880u : _15570) >> 2u) * 4 + 0)));
                                                    }
                                                    uint _16758;
                                                    if (_15542 ? _15546 : (_15543 ? _15546 : true))
                                                    {
                                                        _16758 = _15580;
                                                    }
                                                    else
                                                    {
                                                        uint _15598 = 8u + sh_169_192;
                                                        float _15605 = asfloat(h_ByteAddressBuffer_169_192.Load<uint>((((_15598 < sh_169_192) ? 8u : _15598) >> 2u) * 4 + 0));
                                                        uint _15606 = 12u + sh_169_192;
                                                        uint _15614 = 40u + sh_169_192;
                                                        uint _15622 = 44u + sh_169_192;
                                                        uint _15630 = 48u + sh_169_192;
                                                        precise float _15664 = asfloat(h_ByteAddressBuffer_169_192.Load<uint>((((_15606 < sh_169_192) ? 12u : _15606) >> 2u) * 4 + 0)) + 1.0f;
                                                        precise float _15665 = _15664 - _15538;
                                                        precise float _15667 = 1.0f / _15665;
                                                        precise float _15670 = _15605 * _15667;
                                                        precise float _15675 = (-0.0f) - asfloat(uint3(_591, _591, cb_169_672.Load<uint>(((min((cbo_169_672 + 192u), 2147483584u) >> 2u) + 2u) * 4 + 0))).z;
                                                        _16758 = asuint(mad(((_15605 == 0.0f) || (_15667 == 0.0f)) ? 0.0f : _15670, mad(asfloat(h_ByteAddressBuffer_169_192.Load<uint>((((_15614 < sh_169_192) ? 40u : _15614) >> 2u) * 4 + 0)), mad(_15419, 2.0f, -1.0f), mad(mad(_15421, -2.0f, 1.0f), asfloat(h_ByteAddressBuffer_169_192.Load<uint>((((_15622 < sh_169_192) ? 44u : _15622) >> 2u) * 4 + 0)), asfloat(h_ByteAddressBuffer_169_192.Load<uint>((((_15630 < sh_169_192) ? 48u : _15630) >> 2u) * 4 + 0)))), _15675));
                                                    }
                                                    _16759 = _16758;
                                                }
                                                _16760 = _16759;
                                            }
                                            _16761 = _16760;
                                        }
                                        else
                                        {
                                            _16761 = 3296329728u;
                                        }
                                        _15679 = _16761;
                                    }
                                    else
                                    {
                                        _15679 = 3296329728u;
                                    }
                                    uint _16757;
                                    if (_15418)
                                    {
                                        _16757 = _15679;
                                    }
                                    else
                                    {
                                        uint _15680 = _15416 * 4u;
                                        uint _15694 = _15680 + sh_202_640;
                                        _16757 = asuint(spvUnpackHalf2x16(asuint(asfloat(h_ByteAddressBuffer_202_640.Load<uint>((min(((_15694 < sh_202_640) ? _15680 : _15694), 2147483584u) >> 2u) * 4 + 0))) & 65535u).x);
                                    }
                                    _15709 = _16757;
                                }
                                else
                                {
                                    _15709 = 3296329728u;
                                }
                                h_RWBuffer_float4_169_512[min(_15284, 134217727u)] = asfloat(_15709).xxxx;
                                h_RWBuffer_float4_169_512[min((1u + _15284), 134217727u)] = 0.0f.xxxx;
                                _15743 = asuint(asfloat(cb_202_4128.Load<uint>((min((cbo_202_4128 + 752u), 2147483584u) >> 2u) * 4 + 0)));
                                _15744 = 65535u;
                            }
                            bool _15749 = 65535u == _15744;
                            uint _15763;
                            uint _15764;
                            uint tl_169_608 = table_lists.Load<uint>(((((_169 + 608u) >> 5u) << 2u) >> 2u) * 4 + 0);
                            uint s_169_608 = min(tl_169_608, NULL_SLOT);
                            RWTexture2D<float4> h_RWTexture2D_float4_169_608 = heap_RWTexture2D_float4(s_169_608);
                            if (_15749)
                            {
                                uint _16755;
                                if (65535u != _15743)
                                {
                                    h_RWTexture2D_float4_169_608[uint2(_240, _241)] = asfloat(_15743).xxxx;
                                    _16755 = _15743;
                                }
                                else
                                {
                                    _16755 = 65535u;
                                }
                                _15763 = _16755;
                                _15764 = 65535u;
                            }
                            else
                            {
                                _15763 = _15743;
                                _15764 = _15744;
                            }
                            uint _16743;
                            uint _16749;
                            if (_15749)
                            {
                                _16743 = _15763;
                                _16749 = _15764;
                            }
                            else
                            {
                                h_RWTexture2D_float4_169_608[uint2(_240, _241)] = asfloat(32768u | _15764).xxxx;
                                _16743 = _15763;
                                _16749 = _15764;
                            }
                            _16744 = _16743;
                            _16750 = _16749;
                        }
                        else
                        {
                            _16744 = _591;
                            _16750 = _591;
                        }
                        _16745 = _16744;
                        _16751 = _16750;
                        _18119 = _18118;
                    }
                    else
                    {
                        _16745 = _591;
                        _16751 = _591;
                        _18119 = _18112;
                    }
                    _16746 = _16745;
                    _16752 = _16751;
                    _16720 = _18119;
                }
                else
                {
                    _16746 = _591;
                    _16752 = _591;
                    _16720 = _18110;
                }
                if (_16720)
                {
                    return;
                }
                _16747 = _16746;
                _16753 = _16752;
            }
            _16748 = _16747;
            _16754 = _16753;
        }
        else
        {
            _16748 = 65535u;
            _16754 = 65535u;
        }
        _15777 = _16748;
        _15778 = _16754;
    }
    else
    {
        _15777 = 65535u;
        _15778 = 65535u;
    }
    uint _15786;
    uint _15783 = 0u;
    uint _15785 = 1u;
    bool _15787;
    for (;;)
    {
        _15787 = 0u != _15785;
        if (_15787)
        {
            uint _15788 = WaveReadLaneFirst(_15778);
            bool _15789 = 65535u != _15778;
            bool _15790 = _15788 == _15778;
            if (!(_15789 ? (!_15790) : true))
            {
                bool _15793 = _15789 && _15790;
                uint _15795 = WaveActiveSum(uint(_15793));
                if (firstbitlow(WaveActiveBallot(_15793).x) == countbits((WaveGetLaneIndex() >= 32u) ? 4294967295u : ((1u << (WaveGetLaneIndex() & 31u)) - 1u)))
                {
                    uint _15807 = _15788 * 4u;
                    uint tl_169_352 = table_lists.Load<uint>(((((_169 + 352u) >> 5u) << 2u) >> 2u) * 4 + 0);
                    uint s_169_352 = min(tl_169_352, NULL_SLOT);
                    RWByteAddressBuffer h_RWByteAddressBuffer_169_352 = heap_RWByteAddressBuffer(s_169_352);
                    uint sh_169_352 = view_shifts.Load<uint>((min((min(tl_169_352, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0);
                    uint _15821 = _15807 + sh_169_352;
                    uint _15829;
                    h_RWByteAddressBuffer_169_352.InterlockedAdd((min(((_15821 < sh_169_352) ? _15807 : _15821), 2147483584u) >> 2u) * 4 + 0, _15795, _15829);
                }
            }
            _15786 = 1u ^ uint(_15790);
        }
        else
        {
            _15786 = 0u;
        }
        uint _15784 = _15783 + 1u;
        if ((countbits(WaveActiveBallot(0u != _15786).x) != 0u) && (_15784 < 4096u))
        {
            _15783 = _15784;
            _15785 = _15786;
            continue;
        }
        else
        {
            break;
        }
    }
    uint _15847;
    uint _15844 = 0u;
    uint _15846 = 1u;
    bool _15848;
    for (;;)
    {
        _15848 = 0u != _15846;
        if (_15848)
        {
            uint _15849 = WaveReadLaneFirst(_15777);
            bool _15850 = 65535u != _15777;
            bool _15851 = _15849 == _15777;
            if (!(_15850 ? (!_15851) : true))
            {
                bool _15854 = _15850 && _15851;
                uint _15856 = WaveActiveSum(uint(_15854));
                if (firstbitlow(WaveActiveBallot(_15854).x) == countbits((WaveGetLaneIndex() >= 32u) ? 4294967295u : ((1u << (WaveGetLaneIndex() & 31u)) - 1u)))
                {
                    uint _15868 = _15849 * 4u;
                    uint tl_169_480 = table_lists.Load<uint>(((((_169 + 480u) >> 5u) << 2u) >> 2u) * 4 + 0);
                    uint s_169_480 = min(tl_169_480, NULL_SLOT);
                    RWByteAddressBuffer h_RWByteAddressBuffer_169_480 = heap_RWByteAddressBuffer(s_169_480);
                    uint sh_169_480 = view_shifts.Load<uint>((min((min(tl_169_480, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0);
                    uint _15882 = _15868 + sh_169_480;
                    uint _15890;
                    h_RWByteAddressBuffer_169_480.InterlockedAdd((min(((_15882 < sh_169_480) ? _15868 : _15882), 2147483584u) >> 2u) * 4 + 0, _15856, _15890);
                }
            }
            _15847 = 1u ^ uint(_15851);
        }
        else
        {
            _15847 = 0u;
        }
        uint _15845 = _15844 + 1u;
        if ((countbits(WaveActiveBallot(0u != _15847).x) != 0u) && (_15845 < 4096u))
        {
            _15844 = _15845;
            _15846 = _15847;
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
