// e9c39e7efe3c508d, compute: RTShadowTrace32HQ.
//
// The layer's translation of the console program, its walks left in, turned into HLSL
// (bindings restored as the translation makes them), with these changes, each marked where it is:
// - each walk of the console's ray-tracing structure (`// site N`) is a host ray query of the structure view
//   the walk reads (e9c39e7efe3c508d.compute.views); the root load before it (header +48) is the constant 1, so the
//   root test's skip is gone and an empty structure is a miss of the query;
// - each walk's candidate body, the alpha test of a non-opaque shadow caster, is a function siteN_commits()
//   of its site (the bodies are the same test, but the decompile orders and hoists each differently, so
//   each is taken from its own walk): the translation's block from the opaque test to J, the decision
//   test, with what it reads of the walk from the query: the candidate's t (CandidateTriangleRayT), the
//   instance +48 (CandidateInstanceID), +52 (CandidateInstanceContributionToHitGroupIndex), +60 (a base
//   for the triangle's address: 0), the triangle +48 (CandidateGeometryIndex << 8); node pointers it tests
//   only for != 0 are 1; the walk's own tests of the candidate (t >= t min, t < t max, the face cull),
//   which every candidate of a query has passed, are true; its first-lane reads (v_readfirstlane: on the
//   console the wave is at one instance) are the lane's own value and the texture is indexed per lane
//   (NonUniformResourceIndex). It is called for each non-opaque candidate in the query's Proceed loop;
//   where it decides to commit (the decision all ones) the candidate is committed and the walk ends
//   (accept-first). Opaque candidates are committed by the query and end it (accept-first);
// - the reads after a site of the committed hit's fields through the node pointers it leaves are the
//   query's committed fields: instance +52 rt_contribution, +60 (a base for the triangle's address) 0,
//   triangle +48 rt_geometry << 8, triangle +52/+56 by the pointer's kind rt_primitive. They are set at
//   each commit, so after a trace of several sites (near, continuation, far) they are those of the site
//   that committed last, whose node pointers the console's shared committed registers then hold;
// - title memory by address (memory_pages t254, memory_faults u253), which only the walks, their root
//   loads and those field loads read, and the walks' group-shared stack are not used; no memory_copy_*
//   read is left.
//
// Every site: the ray is the one the walk's first node test takes at E (origin, direction; t max the
// walk's t max at E), t min the register the walk's triangle test compares t with (t >= t min), taken
// as max(t min, 0) (the walk's box test takes no box behind the origin) and traced only where
// t min < t max and no part of the ray is NaN (an empty interval takes nothing). Accept-first: an opaque
// candidate or a body's commit ends the walk (the walk's action 0). What the code after X reads of the
// walk (the registers in the console's register order, as the translation carries them):
// - the triangle and instance pointers: 1 on a hit, 0 on a miss (the code tests != 0 and & 4, and
//   addresses the field loads above with them);
// - t: the committed t on a hit, else the walk's t max at E;
// - the barycentrics I and J: CommittedTriangleBarycentrics .x and .y on a hit, else their value at E;
// - the hit kind (near sites): 0xFE on a front face, 0xFF on a back face (CommittedTriangleFrontFace,
//   which holds the instance's winding), else its value at E;
// - the walk's count of passes (count), which the code takes past 0xfffe as shadowed: the candidate
//   loop's count (the stop, below);
// - the values the translation carries through a walk that the readers do not list (the walk's
//   scratch registers; marked at each site): their value at E. Not established: that the code after X
//   never reads them on a lane before writing them (see "Not established").
// Far sites: flags the per-lane register the walk reads (0x204 | (16 or 32) | (0x80 or 0)):
// ACCEPT_FIRST_HIT_AND_END_SEARCH | SKIP_PROCEDURAL_PRIMITIVES, the face cull and CULL_NON_OPAQUE per lane,
// passed as the query's flags; mask 0xA0. Near sites: ACCEPT_FIRST_HIT_AND_END_SEARCH, no cull, mask 0xE5.
//
// The stop, every site: the walk counts its passes from 0 at E, one at each top-level and one at each
// bottom-level node test (`v_add_nc_u32 vC, 1, vC`), and after a pass compares the count with the cap,
// the literal 0xFFFF (`v_cmp_gt_u32 vcc, 0xffff, vC`; the stop column gives vC and the compare's address):
// where cap > count fails it sets the walk's action to 0, and the lane leaves the walk with its count and
// its committed registers as they stand; it sets no flag. The site's candidate loop counts its passes
// from 0, one per candidate it is entered for, and before running the body for a candidate makes the
// console's test on the passes made so far (cap > count, the literal as the console has it); where it
// fails it ends the query (Abort) and leaves the loop. The code after the site gets the count and the
// committed state as it stands: a commit ends the walk (accept-first), so a lane that stops has
// committed nothing and leaves with a miss's values and the count at the cap, which the code takes past
// 0xfffe as shadowed, as the console's. A ray not traced (an empty or NaN interval, above) has the count
// 0. A pass of the console's walk is a node visit and a pass of the candidate loop is a candidate, and a
// ray has at most as many candidates as node visits: so the host's stop never ends a ray the console
// would not have ended; it may let one go on that the console would have ended.
//
// | site | form | E | X | view | flags | t min | t max | stop | outputs (v: what) | fields read after X |
// | 0 | near | 0x1d18 | 0x2bf8 | scene0 | const | _3457 (v38) | asfloat(1166016512u) | 65535u > v33 (0x2b1c) | _7058 v18 BaryJ _7059 v19 BaryI _7060 v21 HitKind _7061 v33 count _7062 v34 Hit _7063 v35 Instance _7064 v37 CommittedTOrEntry _7065 scratch _7066 scratch _7067 scratch _7068 scratch _7069 scratch | Contribution, Base, Geometry |
// | 1 | near | 0x2de8 | 0x3cb0 | scene0 | const | _3457 (v38) | asfloat(1166016512u) | 65535u > v33 (0x3bdc) | _10787 v18 BaryJ _10788 v19 BaryI _10789 v21 HitKind _10790 v33 count _10791 v34 Hit _10792 v35 Instance _10793 v40 CommittedTOrEntry _10794 scratch _10795 scratch _10796 scratch _10797 scratch _10798 scratch _10799 scratch | none |
// | 2 | far | 0x3da0 | 0x4ce0 | scene1 | _10843 (v38) | _3523 (v32) | asfloat(1166016512u) | 65535u > v33 (0x4c0c) | _64214 v18 BaryJ _64216 v19 BaryI _64218 v21 HitKind _64220 v33 count _64222 v34 Hit _64224 v35 Instance _64226 v37 CommittedTOrEntry _64228 scratch _64230 scratch _64232 scratch _64234 scratch _64236 scratch | Contribution, Base, Geometry, Base, Primitive |
// | 3 | near | 0x6f40 | 0x7de8 | scene0 | const | _18190 (v41) | asfloat(1166016512u) | 65535u > v34 (0x7d14) | _21558 v18 BaryJ _21559 v19 BaryI _21560 v21 HitKind _21561 v34 count _21562 v37 Hit _21563 v38 Instance _21564 v40 CommittedTOrEntry _21565 scratch _21566 scratch _21567 scratch _21568 scratch _21569 scratch | Contribution, Base, Geometry |
// | 4 | near | 0x7fd8 | 0x8e48 | scene0 | const | _18190 (v41) | asfloat(1166016512u) | 65535u > v34 (0x8d74) | _25089 v18 BaryJ _25090 v19 BaryI _25091 v21 CommittedTOrEntry _25092 v34 count _25093 v37 Hit _25094 v38 Instance _25095 scratch _25096 scratch _25097 scratch _25098 scratch _25099 scratch _25100 scratch | none |
// | 5 | far | 0x8f30 | 0x9e08 | scene1 | _25142 (v21) | _18252 (v36) | asfloat(1166016512u) | 65535u > v34 (0x9d34) | _63593 v18 BaryJ _63595 v19 BaryI _63597 v34 count _63599 v37 Hit _63601 v38 Instance _63603 v40 CommittedTOrEntry _63591 scratch _63605 scratch _63607 scratch _63609 scratch _63611 scratch | Contribution, Base, Geometry, Base, Primitive |
// | 6 | near | 0xc4a0 | 0xd398 | scene0 | const | _32554 (v32) | asfloat(1166016512u) | 65535u > v27 (0xd2b4) | _36078 v10 BaryJ _36079 v11 BaryI _36080 v15 HitKind _36081 v27 count _36082 v28 Hit _36083 v29 Instance _36084 v31 CommittedTOrEntry _36085 scratch | Contribution, Base, Geometry |
// | 7 | near | 0xd588 | 0xe450 | scene0 | const | _32554 (v32) | asfloat(1166016512u) | 65535u > v27 (0xe37c) | _39800 v10 BaryJ _39801 v11 BaryI _39802 v15 HitKind _39803 v27 count _39804 v28 Hit _39805 v29 Instance _39806 v33 CommittedTOrEntry _39807 scratch _39808 scratch _39809 scratch _39810 scratch | none |
// | 8 | far | 0xe540 | 0xf490 | scene1 | _39849 (v32) | _32616 (v26) | asfloat(1166016512u) | 65535u > v27 (0xf3bc) | _63029 v10 BaryJ _63031 v11 BaryI _63033 v15 HitKind _63035 v27 count _63037 v28 Hit _63039 v29 Instance _63041 v31 CommittedTOrEntry _63043 scratch _63045 scratch _63047 scratch _63049 scratch | Contribution, Base, Geometry, Base, Primitive |
// | 9 | near | 0x116e0 | 0x12598 | scene0 | const | _47157 (v31) | asfloat(1166016512u) | 65535u > v24 (0x124c4) | _50511 v10 BaryJ _50512 v11 BaryI _50513 v15 HitKind _50514 v24 count _50515 v27 Hit _50516 v28 Instance _50517 v30 CommittedTOrEntry _50518 scratch | Contribution, Base, Geometry |
// | 10 | near | 0x12788 | 0x135f0 | scene0 | const | _47157 (v31) | asfloat(1166016512u) | 65535u > v24 (0x1351c) | _54022 v10 BaryJ _54023 v11 BaryI _54024 v15 CommittedTOrEntry _54025 v24 count _54026 v27 Hit _54027 v28 Instance _54028 scratch _54029 scratch _54030 scratch | none |
// | 11 | far | 0x136d8 | 0x145c0 | scene1 | _54066 (v15) | _47219 (v26) | asfloat(1166016512u) | 65535u > v24 (0x144ec) | _62508 v10 BaryJ _62510 v11 BaryI _62512 v24 count _62514 v27 Hit _62516 v28 Instance _62518 v30 CommittedTOrEntry _62520 scratch _62522 scratch | Contribution, Base, Geometry, Base, Primitive |
//
// Not established:
// - the scratch values above: the translation carries them through each walk because the code after X
//   writes those registers under lane masks; the query leaves them their value at E;
// - t min as max(t min, 0): read from the walk's box test, not measured on a ray with t min < 0;
// - far flags: the console's bits are taken as D3D's (0x10/0x20 the face cull, 0x80 CULL_NON_OPAQUE),
//   as the walk reads them (checked: bits 4-5 for the cull, 0x40/0x80 for the opacity cull); what sets
//   the uniform 0x80 is not read;
// - the meaning of record bit 13, which the code before a continuation site tests, and what the code
//   after a far site reads past the record R[contribution + geometry] (the readers' [I]).
// The rest is the translation as it came: every name is a number of the decompile.

#include "view_heap_layout.hlsli"

static uint _917;
static bool _62012;

ByteAddressBuffer table_lists : register(t252, space1);
ByteAddressBuffer view_shifts : register(t253, space1);
ByteAddressBuffer view_strides : register(t255, space1);
cbuffer _56_58 : register(b0, space0)
{
    float4 _58_m0[3] : packoffset(c0);
};

SamplerState _61 : register(s0, space0);
SamplerState _62 : register(s1, space0);
SamplerState _63 : register(s2, space0);
SamplerState _64 : register(s3, space0);

// The host top levels of the structure views (e9c39e7efe3c508d.compute.views).
RaytracingAccelerationStructure scene0 : register(t248, space1); // table at root parameter 1, dword 16 (+0x40): sites 0, 1, 3, 4, 6, 7, 9, 10
RaytracingAccelerationStructure scene1 : register(t249, space1); // table at root parameter 1, dword 8 (+0x20): sites 2, 5, 8, 11
// The committed hit's fields the code after a site reads through the node pointers it leaves:
// set at each commit, so that after a trace's last site they are those of the site that
// committed last, as the console's shared committed registers are.
static uint rt_contribution;
static uint rt_geometry;
static uint rt_primitive;

// The views the code takes from the view heap by index, typed as the translation's handles.
Buffer<float4> heap_Buffer_float4(uint i) { Buffer<float4> r = ResourceDescriptorHeap[i]; return r; }
ByteAddressBuffer heap_ByteAddressBuffer(uint i) { ByteAddressBuffer r = ResourceDescriptorHeap[i]; return r; }
RWTexture2D<float4> heap_RWTexture2D_float4(uint i) { RWTexture2D<float4> r = ResourceDescriptorHeap[i]; return r; }
Texture2D<float4> heap_Texture2D_float4(uint i) { Texture2D<float4> r = ResourceDescriptorHeap[i]; return r; }

static uint3 gl_WorkGroupID;
static uint gl_LocalInvocationIndex;
struct SPIRV_Cross_Input
{
    uint3 gl_WorkGroupID : SV_GroupID;
    uint gl_LocalInvocationIndex : SV_GroupIndex;
};

groupshared uint _68[512];

uint spvPackHalf2x16(float2 value)
{
    uint2 Packed = f32tof16(value);
    return Packed.x | (Packed.y << 16);
}

float2 spvUnpackHalf2x16(uint value)
{
    return f16tof32(uint2(value & 0xffff, value >> 16));
}

// The candidate body of site 0 (console C 0x2798 .. J 0x29dc): the walk's, as the translation has it,
// with what it reads of the walk from the query (header). Arguments: a0 _205, a1 _1744, a2 _3416, a3 _1753, a4 _3417, a5 _1740, a6 _3415, a7 _64.
bool site0_commits(float cand_t, uint cand_instance_id, uint cand_contribution, uint cand_geometry, uint a0, float a1, uint a2, float a3, uint a4, float a5, uint a6, SamplerState a7)
{
    bool b0 = 0u != 1u;
    bool b1 = 1u != 0u;
    uint b2 = cand_contribution;
    uint b3;
    if (b0 ? (!b1) : true)
    {
        b3 = 0u;
    }
    else
    {
        b3 = asuint(asfloat((cand_geometry << 8u))) >> 8u;
    }
    uint b4 = min((((a0 + 256u) >> 5u) << 2u), 2147483584u);
    uint b5 = asuint(asfloat(table_lists.Load<uint>((b4 >> 2u) * 4 + 0)));
    uint b6 = min(b5, NULL_SLOT);
    uint b7 = asuint(asfloat(view_shifts.Load<uint>((min((min(b5, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
    uint b8 = b3 + (16383u & asuint(asfloat(b2)));
    uint b9 = b8 * 116u;
    uint b10 = b9 + 4u;
    uint b11 = b10 + b7;
    bool b12 = 0u == (32u & asuint(asfloat(heap_ByteAddressBuffer(b6).Load<uint>((min(((b11 < b7) ? b10 : b11), 2147483584u) >> 2u) * 4 + 0))));
    uint b13;
    if (b12)
    {
        uint b14 = asuint(asfloat(table_lists.Load<uint>((b4 >> 2u) * 4 + 0)));
        uint b15 = min(b14, NULL_SLOT);
        uint b16 = asuint(asfloat(view_shifts.Load<uint>((min((min(b14, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
        uint b17 = b9 + b16;
        b13 = (true && (true && (true && (3u == (7u & asuint(asfloat(heap_ByteAddressBuffer(b15).Load<uint>((min(((b17 < b16) ? b9 : b17), 2147483584u) >> 2u) * 4 + 0)))))))) ? 4294967295u : 0u;
    }
    else
    {
        b13 = b8;
    }
    uint b18;
    if (b12)
    {
        b18 = b13;
    }
    else
    {
        uint b19 = asuint(asfloat(table_lists.Load<uint>((b4 >> 2u) * 4 + 0)));
        uint b20 = min(b19, NULL_SLOT);
        uint b21 = asuint(asfloat(view_shifts.Load<uint>((min((min(b19, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
        precise float b22 = a1 * cand_t;
        precise float b23 = b22 + asfloat(a2);
        precise float b24 = a3 * cand_t;
        precise float b25 = b24 + asfloat(a4);
        uint b26 = (b13 * 116u) + 84u;
        uint b27 = b26 + b21;
        float b28 = asfloat(heap_ByteAddressBuffer(b20).Load<uint>((min(((b27 < b21) ? b26 : b27), 2147483584u) >> 2u) * 4 + 0));
        uint b29 = asuint(asfloat(cand_instance_id));
        precise float b30 = a5 * cand_t;
        precise float b31 = b30 + asfloat(a6);
        uint b32 = ((b29 >> 10u) & 8191u) * 68u;
        uint b33 = b32 + 48u;
        uint b34 = asuint(asfloat(table_lists.Load<uint>((min((((a0 + 32u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
        uint b35 = min(b34, NULL_SLOT);
        uint b36 = asuint(asfloat(view_shifts.Load<uint>((min((min(b34, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
        uint b37 = b32 + 60u;
        uint b38 = b33 + b36;
        uint b39 = b37 + b36;
        uint b40 = ((asuint(asfloat(heap_ByteAddressBuffer(b35).Load<uint>((min(((b39 < b36) ? b37 : b39), 2147483584u) >> 2u) * 4 + 0))) >> 16u) + (1023u & b29)) << 5u;
        uint b41 = asuint(asfloat(table_lists.Load<uint>((min((((a0 + 672u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
        uint b42 = min(b41, NULL_SLOT);
        uint b43 = asuint(asfloat(view_shifts.Load<uint>((min((min(b41, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
        uint b44 = b40 + b43;
        ByteAddressBuffer b42_buf = heap_ByteAddressBuffer(b42);
        uint b44_off = (min(((b44 < b43) ? b40 : b44), 2147483584u) >> 2u) * 4u;
        uint4 b44_m0 = b42_buf.Load4(b44_off);
        uint4 b44_m1 = b42_buf.Load4(b44_off + 16u);
        precise float b59 = asfloat(b44_m0.y) * b23;
        precise float b60 = asfloat(b44_m1.y) * b23;
        precise float b61 = asfloat(b44_m0.z) * b25;
        precise float b62 = b61 + asfloat(b44_m0.w);
        precise float b63 = asfloat(b44_m0.x) * b31;
        precise float b64 = b63 + b59;
        precise float b65 = asfloat(b44_m1.x) * b31;
        precise float b66 = b65 + b60;
        precise float b67 = asfloat(b44_m1.z) * b25;
        precise float b68 = b67 + asfloat(b44_m1.w);
        precise float b69 = b64 + b62;
        precise float b70 = b66 + b68;
        float4 b71 = heap_Texture2D_float4(NonUniformResourceIndex(min(min(((asuint(asfloat(heap_ByteAddressBuffer(b35).Load<uint>((min(((b38 < b36) ? b33 : b38), 2147483584u) >> 2u) * 4 + 0))) << 5u) >> 5u), TITLE_LIMIT), NULL_SLOT))).SampleLevel(a7, float2(b69, b70), 0.0f);
        uint b72 = asuint(b71.x);
        uint b82 = asuint(b71.y);
        uint b92 = ((uint(asuint16(float16_t(asfloat(b72)))) | (uint(asuint16(float16_t(asfloat(b82)))) << 16u)) >> 16u) & 65535u;
        b18 = (true && (true && (true && (spvUnpackHalf2x16(b92).x >= b28)))) ? 4294967295u : 0u;
    }
    return 4294967295u == b18;
}

// The candidate body of site 1 (console C 0x3868 .. J 0x3a9c): the walk's, as the translation has it,
// with what it reads of the walk from the query (header). Arguments: a0 _7227, a1 _1744, a2 _7273, a3 _1753, a4 _7269, a5 _1740, a6 _7313, a7 _205, a8 _64.
bool site1_commits(float cand_t, uint cand_instance_id, uint cand_contribution, uint cand_geometry, uint a0, float a1, float a2, float a3, float a4, float a5, float a6, uint a7, SamplerState a8)
{
    bool b0 = 0u != 1u;
    bool b1 = 1u != 0u;
    uint b2 = cand_contribution;
    uint b3;
    if (b0 ? (!b1) : true)
    {
        b3 = 0u;
    }
    else
    {
        b3 = asuint(asfloat((cand_geometry << 8u))) >> 8u;
    }
    uint b4 = asuint(asfloat(table_lists.Load<uint>((a0 >> 2u) * 4 + 0)));
    uint b5 = min(b4, NULL_SLOT);
    uint b6 = asuint(asfloat(view_shifts.Load<uint>((min((min(b4, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
    uint b7 = b3 + (16383u & asuint(asfloat(b2)));
    uint b8 = b7 * 116u;
    uint b9 = b8 + 4u;
    uint b10 = b9 + b6;
    bool b11 = 0u == (32u & asuint(asfloat(heap_ByteAddressBuffer(b5).Load<uint>((min(((b10 < b6) ? b9 : b10), 2147483584u) >> 2u) * 4 + 0))));
    uint b12;
    if (b11)
    {
        uint b13 = asuint(asfloat(table_lists.Load<uint>((a0 >> 2u) * 4 + 0)));
        uint b14 = min(b13, NULL_SLOT);
        uint b15 = asuint(asfloat(view_shifts.Load<uint>((min((min(b13, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
        uint b16 = b8 + b15;
        b12 = (true && (true && (true && (3u == (7u & asuint(asfloat(heap_ByteAddressBuffer(b14).Load<uint>((min(((b16 < b15) ? b8 : b16), 2147483584u) >> 2u) * 4 + 0)))))))) ? 4294967295u : 0u;
    }
    else
    {
        b12 = b7;
    }
    uint b17;
    if (b11)
    {
        b17 = b12;
    }
    else
    {
        uint b18 = asuint(asfloat(table_lists.Load<uint>((a0 >> 2u) * 4 + 0)));
        uint b19 = min(b18, NULL_SLOT);
        uint b20 = asuint(asfloat(view_shifts.Load<uint>((min((min(b18, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
        precise float b21 = a1 * cand_t;
        precise float b22 = b21 + a2;
        precise float b23 = a3 * cand_t;
        precise float b24 = b23 + a4;
        uint b25 = (b12 * 116u) + 84u;
        uint b26 = b25 + b20;
        uint b27 = asuint(asfloat(cand_instance_id));
        precise float b28 = a5 * cand_t;
        precise float b29 = b28 + a6;
        uint b30 = ((b27 >> 10u) & 8191u) * 68u;
        uint b31 = b30 + 48u;
        uint b32 = asuint(asfloat(table_lists.Load<uint>((min((((a7 + 32u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
        uint b33 = min(b32, NULL_SLOT);
        uint b34 = asuint(asfloat(view_shifts.Load<uint>((min((min(b32, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
        uint b35 = b30 + 60u;
        uint b36 = b31 + b34;
        uint b37 = b35 + b34;
        uint b38 = ((asuint(asfloat(heap_ByteAddressBuffer(b33).Load<uint>((min(((b37 < b34) ? b35 : b37), 2147483584u) >> 2u) * 4 + 0))) >> 16u) + (1023u & b27)) << 5u;
        uint b39 = asuint(asfloat(table_lists.Load<uint>((min((((a7 + 672u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
        uint b40 = min(b39, NULL_SLOT);
        uint b41 = asuint(asfloat(view_shifts.Load<uint>((min((min(b39, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
        uint b42 = b38 + b41;
        ByteAddressBuffer b40_buf = heap_ByteAddressBuffer(b40);
        uint b42_off = (min(((b42 < b41) ? b38 : b42), 2147483584u) >> 2u) * 4u;
        uint4 b42_m0 = b40_buf.Load4(b42_off);
        uint4 b42_m1 = b40_buf.Load4(b42_off + 16u);
        precise float b57 = asfloat(b42_m0.y) * b22;
        precise float b58 = asfloat(b42_m1.y) * b22;
        precise float b59 = asfloat(b42_m0.z) * b24;
        precise float b60 = b59 + asfloat(b42_m0.w);
        precise float b61 = asfloat(b42_m0.x) * b29;
        precise float b62 = b61 + b57;
        precise float b63 = asfloat(b42_m1.x) * b29;
        precise float b64 = b63 + b58;
        precise float b65 = asfloat(b42_m1.z) * b24;
        precise float b66 = b65 + asfloat(b42_m1.w);
        precise float b67 = b62 + b60;
        precise float b68 = b64 + b66;
        float4 b69 = heap_Texture2D_float4(NonUniformResourceIndex(min(min(((asuint(asfloat(heap_ByteAddressBuffer(b33).Load<uint>((min(((b36 < b34) ? b31 : b36), 2147483584u) >> 2u) * 4 + 0))) << 5u) >> 5u), TITLE_LIMIT), NULL_SLOT))).SampleLevel(a8, float2(b67, b68), 0.0f);
        uint b70 = asuint(b69.x);
        uint b80 = asuint(b69.y);
        uint b90 = ((uint(asuint16(float16_t(asfloat(b70)))) | (uint(asuint16(float16_t(asfloat(b80)))) << 16u)) >> 16u) & 65535u;
        b17 = (true && (true && (true && (spvUnpackHalf2x16(b90).x >= asfloat(heap_ByteAddressBuffer(b19).Load<uint>((min(((b26 < b20) ? b25 : b26), 2147483584u) >> 2u) * 4 + 0)))))) ? 4294967295u : 0u;
    }
    return 4294967295u == b17;
}

// The candidate body of site 2 (console C 0x4888 .. J 0x4acc): the walk's, as the translation has it,
// with what it reads of the walk from the query (header). Arguments: a0 _205, a1 _1744, a2 _3416, a3 _1753, a4 _3417, a5 _1740, a6 _3415, a7 _64.
bool site2_commits(float cand_t, uint cand_instance_id, uint cand_contribution, uint cand_geometry, uint a0, float a1, uint a2, float a3, uint a4, float a5, uint a6, SamplerState a7)
{
    bool b0 = 0u != 1u;
    bool b1 = 1u != 0u;
    uint b2 = cand_contribution;
    uint b3;
    if (b0 ? (!b1) : true)
    {
        b3 = 0u;
    }
    else
    {
        b3 = asuint(asfloat((cand_geometry << 8u))) >> 8u;
    }
    uint b4 = min((((a0 + 256u) >> 5u) << 2u), 2147483584u);
    uint b5 = asuint(asfloat(table_lists.Load<uint>((b4 >> 2u) * 4 + 0)));
    uint b6 = min(b5, NULL_SLOT);
    uint b7 = asuint(asfloat(view_shifts.Load<uint>((min((min(b5, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
    uint b8 = b3 + (16383u & asuint(asfloat(b2)));
    uint b9 = b8 * 116u;
    uint b10 = b9 + 4u;
    uint b11 = b10 + b7;
    bool b12 = 0u == (32u & asuint(asfloat(heap_ByteAddressBuffer(b6).Load<uint>((min(((b11 < b7) ? b10 : b11), 2147483584u) >> 2u) * 4 + 0))));
    uint b13;
    if (b12)
    {
        uint b14 = asuint(asfloat(table_lists.Load<uint>((b4 >> 2u) * 4 + 0)));
        uint b15 = min(b14, NULL_SLOT);
        uint b16 = asuint(asfloat(view_shifts.Load<uint>((min((min(b14, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
        uint b17 = b9 + b16;
        b13 = (true && (true && (true && (3u == (7u & asuint(asfloat(heap_ByteAddressBuffer(b15).Load<uint>((min(((b17 < b16) ? b9 : b17), 2147483584u) >> 2u) * 4 + 0)))))))) ? 4294967295u : 0u;
    }
    else
    {
        b13 = b8;
    }
    uint b18;
    if (b12)
    {
        b18 = b13;
    }
    else
    {
        uint b19 = asuint(asfloat(table_lists.Load<uint>((b4 >> 2u) * 4 + 0)));
        uint b20 = min(b19, NULL_SLOT);
        uint b21 = asuint(asfloat(view_shifts.Load<uint>((min((min(b19, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
        precise float b22 = a1 * cand_t;
        precise float b23 = b22 + asfloat(a2);
        precise float b24 = a3 * cand_t;
        precise float b25 = b24 + asfloat(a4);
        uint b26 = (b13 * 116u) + 84u;
        uint b27 = b26 + b21;
        uint b28 = asuint(asfloat(cand_instance_id));
        precise float b29 = a5 * cand_t;
        precise float b30 = b29 + asfloat(a6);
        uint b31 = ((b28 >> 10u) & 8191u) * 68u;
        uint b32 = b31 + 48u;
        uint b33 = asuint(asfloat(table_lists.Load<uint>((min((((a0 + 32u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
        uint b34 = min(b33, NULL_SLOT);
        uint b35 = asuint(asfloat(view_shifts.Load<uint>((min((min(b33, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
        uint b36 = b31 + 60u;
        uint b37 = b32 + b35;
        uint b38 = b36 + b35;
        uint b39 = ((asuint(asfloat(heap_ByteAddressBuffer(b34).Load<uint>((min(((b38 < b35) ? b36 : b38), 2147483584u) >> 2u) * 4 + 0))) >> 16u) + (1023u & b28)) << 5u;
        uint b40 = asuint(asfloat(table_lists.Load<uint>((min((((a0 + 672u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
        uint b41 = min(b40, NULL_SLOT);
        uint b42 = asuint(asfloat(view_shifts.Load<uint>((min((min(b40, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
        uint b43 = b39 + b42;
        ByteAddressBuffer b41_buf = heap_ByteAddressBuffer(b41);
        uint b43_off = (min(((b43 < b42) ? b39 : b43), 2147483584u) >> 2u) * 4u;
        uint4 b43_m0 = b41_buf.Load4(b43_off);
        uint4 b43_m1 = b41_buf.Load4(b43_off + 16u);
        precise float b58 = asfloat(b43_m0.y) * b23;
        precise float b59 = asfloat(b43_m1.y) * b23;
        precise float b60 = asfloat(b43_m0.z) * b25;
        precise float b61 = b60 + asfloat(b43_m0.w);
        precise float b62 = asfloat(b43_m0.x) * b30;
        precise float b63 = b62 + b58;
        precise float b64 = asfloat(b43_m1.x) * b30;
        precise float b65 = b64 + b59;
        precise float b66 = asfloat(b43_m1.z) * b25;
        precise float b67 = b66 + asfloat(b43_m1.w);
        precise float b68 = b63 + b61;
        precise float b69 = b65 + b67;
        float4 b70 = heap_Texture2D_float4(NonUniformResourceIndex(min(min(((asuint(asfloat(heap_ByteAddressBuffer(b34).Load<uint>((min(((b37 < b35) ? b32 : b37), 2147483584u) >> 2u) * 4 + 0))) << 5u) >> 5u), TITLE_LIMIT), NULL_SLOT))).SampleLevel(a7, float2(b68, b69), 0.0f);
        uint b71 = asuint(b70.x);
        uint b81 = asuint(b70.y);
        uint b91 = ((uint(asuint16(float16_t(asfloat(b71)))) | (uint(asuint16(float16_t(asfloat(b81)))) << 16u)) >> 16u) & 65535u;
        b18 = (true && (true && (true && (spvUnpackHalf2x16(b91).x >= asfloat(heap_ByteAddressBuffer(b20).Load<uint>((min(((b27 < b21) ? b26 : b27), 2147483584u) >> 2u) * 4 + 0)))))) ? 4294967295u : 0u;
    }
    return 4294967295u == b18;
}

// The candidate body of site 3 (console C 0x7998 .. J 0x7bd4): the walk's, as the translation has it,
// with what it reads of the walk from the query (header). Arguments: a0 _205, a1 _16301, a2 _18150, a3 _16309, a4 _18151, a5 _16298, a6 _18149, a7 _64.
bool site3_commits(float cand_t, uint cand_instance_id, uint cand_contribution, uint cand_geometry, uint a0, float a1, uint a2, float a3, uint a4, float a5, uint a6, SamplerState a7)
{
    bool b0 = 0u != 1u;
    bool b1 = 1u != 0u;
    uint b2 = cand_contribution;
    uint b3;
    if (b0 ? (!b1) : true)
    {
        b3 = 0u;
    }
    else
    {
        b3 = asuint(asfloat((cand_geometry << 8u))) >> 8u;
    }
    uint b4 = min((((a0 + 256u) >> 5u) << 2u), 2147483584u);
    uint b5 = asuint(asfloat(table_lists.Load<uint>((b4 >> 2u) * 4 + 0)));
    uint b6 = min(b5, NULL_SLOT);
    uint b7 = asuint(asfloat(view_shifts.Load<uint>((min((min(b5, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
    uint b8 = b3 + (16383u & asuint(asfloat(b2)));
    uint b9 = b8 * 116u;
    uint b10 = b9 + 4u;
    uint b11 = b10 + b7;
    bool b12 = 0u == (32u & asuint(asfloat(heap_ByteAddressBuffer(b6).Load<uint>((min(((b11 < b7) ? b10 : b11), 2147483584u) >> 2u) * 4 + 0))));
    uint b13;
    if (b12)
    {
        uint b14 = asuint(asfloat(table_lists.Load<uint>((b4 >> 2u) * 4 + 0)));
        uint b15 = min(b14, NULL_SLOT);
        uint b16 = asuint(asfloat(view_shifts.Load<uint>((min((min(b14, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
        uint b17 = b9 + b16;
        b13 = (true && (true && (true && (3u == (7u & asuint(asfloat(heap_ByteAddressBuffer(b15).Load<uint>((min(((b17 < b16) ? b9 : b17), 2147483584u) >> 2u) * 4 + 0)))))))) ? 4294967295u : 0u;
    }
    else
    {
        b13 = b8;
    }
    uint b18;
    if (b12)
    {
        b18 = b13;
    }
    else
    {
        uint b19 = asuint(asfloat(table_lists.Load<uint>((b4 >> 2u) * 4 + 0)));
        uint b20 = min(b19, NULL_SLOT);
        uint b21 = asuint(asfloat(view_shifts.Load<uint>((min((min(b19, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
        precise float b22 = a1 * cand_t;
        precise float b23 = b22 + asfloat(a2);
        precise float b24 = a3 * cand_t;
        precise float b25 = b24 + asfloat(a4);
        uint b26 = (b13 * 116u) + 84u;
        uint b27 = b26 + b21;
        uint b28 = asuint(asfloat(cand_instance_id));
        precise float b29 = a5 * cand_t;
        precise float b30 = b29 + asfloat(a6);
        uint b31 = ((b28 >> 10u) & 8191u) * 68u;
        uint b32 = b31 + 48u;
        uint b33 = asuint(asfloat(table_lists.Load<uint>((min((((a0 + 32u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
        uint b34 = min(b33, NULL_SLOT);
        uint b35 = asuint(asfloat(view_shifts.Load<uint>((min((min(b33, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
        uint b36 = b31 + 60u;
        uint b37 = b32 + b35;
        uint b38 = b36 + b35;
        uint b39 = ((asuint(asfloat(heap_ByteAddressBuffer(b34).Load<uint>((min(((b38 < b35) ? b36 : b38), 2147483584u) >> 2u) * 4 + 0))) >> 16u) + (1023u & b28)) << 5u;
        uint b40 = asuint(asfloat(table_lists.Load<uint>((min((((a0 + 672u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
        uint b41 = min(b40, NULL_SLOT);
        uint b42 = asuint(asfloat(view_shifts.Load<uint>((min((min(b40, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
        uint b43 = b39 + b42;
        ByteAddressBuffer b41_buf = heap_ByteAddressBuffer(b41);
        uint b43_off = (min(((b43 < b42) ? b39 : b43), 2147483584u) >> 2u) * 4u;
        uint4 b43_m0 = b41_buf.Load4(b43_off);
        uint4 b43_m1 = b41_buf.Load4(b43_off + 16u);
        precise float b58 = asfloat(b43_m0.y) * b23;
        precise float b59 = asfloat(b43_m1.y) * b23;
        precise float b60 = asfloat(b43_m0.z) * b25;
        precise float b61 = b60 + asfloat(b43_m0.w);
        precise float b62 = asfloat(b43_m0.x) * b30;
        precise float b63 = b62 + b58;
        precise float b64 = asfloat(b43_m1.x) * b30;
        precise float b65 = b64 + b59;
        precise float b66 = asfloat(b43_m1.z) * b25;
        precise float b67 = b66 + asfloat(b43_m1.w);
        precise float b68 = b63 + b61;
        precise float b69 = b65 + b67;
        float4 b70 = heap_Texture2D_float4(NonUniformResourceIndex(min(min(((asuint(asfloat(heap_ByteAddressBuffer(b34).Load<uint>((min(((b37 < b35) ? b32 : b37), 2147483584u) >> 2u) * 4 + 0))) << 5u) >> 5u), TITLE_LIMIT), NULL_SLOT))).SampleLevel(a7, float2(b68, b69), 0.0f);
        uint b71 = asuint(b70.x);
        uint b81 = asuint(b70.y);
        uint b91 = ((uint(asuint16(float16_t(asfloat(b71)))) | (uint(asuint16(float16_t(asfloat(b81)))) << 16u)) >> 16u) & 65535u;
        b18 = (true && (true && (true && (spvUnpackHalf2x16(b91).x >= asfloat(heap_ByteAddressBuffer(b20).Load<uint>((min(((b27 < b21) ? b26 : b27), 2147483584u) >> 2u) * 4 + 0)))))) ? 4294967295u : 0u;
    }
    return 4294967295u == b18;
}

// The candidate body of site 4 (console C 0x8a10 .. J 0x8c44): the walk's, as the translation has it,
// with what it reads of the walk from the query (header). Arguments: a0 _21726, a1 _16298, a2 _21812, a3 _16309, a4 _21768, a5 _205, a6 _16301, a7 _21772, a8 _64.
bool site4_commits(float cand_t, uint cand_instance_id, uint cand_contribution, uint cand_geometry, uint a0, float a1, float a2, float a3, float a4, uint a5, float a6, float a7, SamplerState a8)
{
    bool b0 = 0u != 1u;
    bool b1 = 1u != 0u;
    uint b2 = cand_contribution;
    uint b3;
    if (b0 ? (!b1) : true)
    {
        b3 = 0u;
    }
    else
    {
        b3 = asuint(asfloat((cand_geometry << 8u))) >> 8u;
    }
    uint b4 = asuint(asfloat(table_lists.Load<uint>((a0 >> 2u) * 4 + 0)));
    uint b5 = min(b4, NULL_SLOT);
    uint b6 = asuint(asfloat(view_shifts.Load<uint>((min((min(b4, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
    uint b7 = (16383u & asuint(asfloat(b2))) + b3;
    uint b8 = b7 * 116u;
    uint b9 = b8 + 4u;
    uint b10 = b9 + b6;
    bool b11 = 0u == (32u & asuint(asfloat(heap_ByteAddressBuffer(b5).Load<uint>((min(((b10 < b6) ? b9 : b10), 2147483584u) >> 2u) * 4 + 0))));
    uint b12;
    if (b11)
    {
        uint b13 = asuint(asfloat(table_lists.Load<uint>((a0 >> 2u) * 4 + 0)));
        uint b14 = min(b13, NULL_SLOT);
        uint b15 = asuint(asfloat(view_shifts.Load<uint>((min((min(b13, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
        uint b16 = b8 + b15;
        b12 = (true && (true && (true && (3u == (7u & asuint(asfloat(heap_ByteAddressBuffer(b14).Load<uint>((min(((b16 < b15) ? b8 : b16), 2147483584u) >> 2u) * 4 + 0)))))))) ? 4294967295u : 0u;
    }
    else
    {
        b12 = b7;
    }
    uint b17;
    if (b11)
    {
        b17 = b12;
    }
    else
    {
        uint b18 = asuint(asfloat(table_lists.Load<uint>((a0 >> 2u) * 4 + 0)));
        uint b19 = min(b18, NULL_SLOT);
        uint b20 = asuint(asfloat(view_shifts.Load<uint>((min((min(b18, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
        precise float b21 = a1 * cand_t;
        precise float b22 = b21 + a2;
        precise float b23 = a3 * cand_t;
        precise float b24 = b23 + a4;
        uint b25 = (b12 * 116u) + 84u;
        uint b26 = b25 + b20;
        uint b27 = asuint(asfloat(cand_instance_id));
        uint b28 = ((b27 >> 10u) & 8191u) * 68u;
        uint b29 = b28 + 48u;
        uint b30 = asuint(asfloat(table_lists.Load<uint>((min((((a5 + 32u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
        uint b31 = min(b30, NULL_SLOT);
        uint b32 = asuint(asfloat(view_shifts.Load<uint>((min((min(b30, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
        uint b33 = b28 + 60u;
        uint b34 = b29 + b32;
        uint b35 = b33 + b32;
        precise float b36 = a6 * cand_t;
        precise float b37 = b36 + a7;
        uint b38 = ((asuint(asfloat(heap_ByteAddressBuffer(b31).Load<uint>((min(((b35 < b32) ? b33 : b35), 2147483584u) >> 2u) * 4 + 0))) >> 16u) + (1023u & b27)) << 5u;
        uint b39 = asuint(asfloat(table_lists.Load<uint>((min((((a5 + 672u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
        uint b40 = min(b39, NULL_SLOT);
        uint b41 = asuint(asfloat(view_shifts.Load<uint>((min((min(b39, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
        uint b42 = b38 + b41;
        ByteAddressBuffer b40_buf = heap_ByteAddressBuffer(b40);
        uint b42_off = (min(((b42 < b41) ? b38 : b42), 2147483584u) >> 2u) * 4u;
        uint4 b42_m0 = b40_buf.Load4(b42_off);
        uint4 b42_m1 = b40_buf.Load4(b42_off + 16u);
        precise float b57 = asfloat(b42_m0.y) * b37;
        precise float b58 = asfloat(b42_m1.y) * b37;
        precise float b59 = asfloat(b42_m0.z) * b24;
        precise float b60 = b59 + asfloat(b42_m0.w);
        precise float b61 = asfloat(b42_m0.x) * b22;
        precise float b62 = b61 + b57;
        precise float b63 = asfloat(b42_m1.x) * b22;
        precise float b64 = b63 + b58;
        precise float b65 = asfloat(b42_m1.z) * b24;
        precise float b66 = b65 + asfloat(b42_m1.w);
        precise float b67 = b62 + b60;
        precise float b68 = b64 + b66;
        float4 b69 = heap_Texture2D_float4(NonUniformResourceIndex(min(min(((asuint(asfloat(heap_ByteAddressBuffer(b31).Load<uint>((min(((b34 < b32) ? b29 : b34), 2147483584u) >> 2u) * 4 + 0))) << 5u) >> 5u), TITLE_LIMIT), NULL_SLOT))).SampleLevel(a8, float2(b67, b68), 0.0f);
        uint b70 = asuint(b69.x);
        uint b80 = asuint(b69.y);
        uint b90 = ((uint(asuint16(float16_t(asfloat(b70)))) | (uint(asuint16(float16_t(asfloat(b80)))) << 16u)) >> 16u) & 65535u;
        b17 = (true && (true && (true && (spvUnpackHalf2x16(b90).x >= asfloat(heap_ByteAddressBuffer(b19).Load<uint>((min(((b26 < b20) ? b25 : b26), 2147483584u) >> 2u) * 4 + 0)))))) ? 4294967295u : 0u;
    }
    return 4294967295u == b17;
}

// The candidate body of site 5 (console C 0x99c0 .. J 0x9c04): the walk's, as the translation has it,
// with what it reads of the walk from the query (header). Arguments: a0 _205, a1 _16301, a2 _18150, a3 _16309, a4 _18151, a5 _16298, a6 _18149, a7 _64.
bool site5_commits(float cand_t, uint cand_instance_id, uint cand_contribution, uint cand_geometry, uint a0, float a1, uint a2, float a3, uint a4, float a5, uint a6, SamplerState a7)
{
    bool b0 = 0u != 1u;
    bool b1 = 1u != 0u;
    uint b2 = cand_contribution;
    uint b3;
    if (b0 ? (!b1) : true)
    {
        b3 = 0u;
    }
    else
    {
        b3 = asuint(asfloat((cand_geometry << 8u))) >> 8u;
    }
    uint b4 = min((((a0 + 256u) >> 5u) << 2u), 2147483584u);
    uint b5 = asuint(asfloat(table_lists.Load<uint>((b4 >> 2u) * 4 + 0)));
    uint b6 = min(b5, NULL_SLOT);
    uint b7 = asuint(asfloat(view_shifts.Load<uint>((min((min(b5, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
    uint b8 = b3 + (16383u & asuint(asfloat(b2)));
    uint b9 = b8 * 116u;
    uint b10 = b9 + 4u;
    uint b11 = b10 + b7;
    bool b12 = 0u == (32u & asuint(asfloat(heap_ByteAddressBuffer(b6).Load<uint>((min(((b11 < b7) ? b10 : b11), 2147483584u) >> 2u) * 4 + 0))));
    uint b13;
    if (b12)
    {
        uint b14 = asuint(asfloat(table_lists.Load<uint>((b4 >> 2u) * 4 + 0)));
        uint b15 = min(b14, NULL_SLOT);
        uint b16 = asuint(asfloat(view_shifts.Load<uint>((min((min(b14, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
        uint b17 = b9 + b16;
        b13 = (true && (true && (true && (3u == (7u & asuint(asfloat(heap_ByteAddressBuffer(b15).Load<uint>((min(((b17 < b16) ? b9 : b17), 2147483584u) >> 2u) * 4 + 0)))))))) ? 4294967295u : 0u;
    }
    else
    {
        b13 = b8;
    }
    uint b18;
    if (b12)
    {
        b18 = b13;
    }
    else
    {
        uint b19 = asuint(asfloat(table_lists.Load<uint>((b4 >> 2u) * 4 + 0)));
        uint b20 = min(b19, NULL_SLOT);
        uint b21 = asuint(asfloat(view_shifts.Load<uint>((min((min(b19, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
        precise float b22 = a1 * cand_t;
        precise float b23 = b22 + asfloat(a2);
        precise float b24 = a3 * cand_t;
        precise float b25 = b24 + asfloat(a4);
        uint b26 = (b13 * 116u) + 84u;
        uint b27 = b26 + b21;
        uint b28 = asuint(asfloat(cand_instance_id));
        precise float b29 = a5 * cand_t;
        precise float b30 = b29 + asfloat(a6);
        uint b31 = ((b28 >> 10u) & 8191u) * 68u;
        uint b32 = b31 + 48u;
        uint b33 = asuint(asfloat(table_lists.Load<uint>((min((((a0 + 32u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
        uint b34 = min(b33, NULL_SLOT);
        uint b35 = asuint(asfloat(view_shifts.Load<uint>((min((min(b33, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
        uint b36 = b31 + 60u;
        uint b37 = b32 + b35;
        uint b38 = b36 + b35;
        uint b39 = ((asuint(asfloat(heap_ByteAddressBuffer(b34).Load<uint>((min(((b38 < b35) ? b36 : b38), 2147483584u) >> 2u) * 4 + 0))) >> 16u) + (1023u & b28)) << 5u;
        uint b40 = asuint(asfloat(table_lists.Load<uint>((min((((a0 + 672u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
        uint b41 = min(b40, NULL_SLOT);
        uint b42 = asuint(asfloat(view_shifts.Load<uint>((min((min(b40, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
        uint b43 = b39 + b42;
        ByteAddressBuffer b41_buf = heap_ByteAddressBuffer(b41);
        uint b43_off = (min(((b43 < b42) ? b39 : b43), 2147483584u) >> 2u) * 4u;
        uint4 b43_m0 = b41_buf.Load4(b43_off);
        uint4 b43_m1 = b41_buf.Load4(b43_off + 16u);
        precise float b58 = asfloat(b43_m0.y) * b23;
        precise float b59 = asfloat(b43_m1.y) * b23;
        precise float b60 = asfloat(b43_m0.z) * b25;
        precise float b61 = b60 + asfloat(b43_m0.w);
        precise float b62 = asfloat(b43_m0.x) * b30;
        precise float b63 = b62 + b58;
        precise float b64 = asfloat(b43_m1.x) * b30;
        precise float b65 = b64 + b59;
        precise float b66 = asfloat(b43_m1.z) * b25;
        precise float b67 = b66 + asfloat(b43_m1.w);
        precise float b68 = b63 + b61;
        precise float b69 = b65 + b67;
        float4 b70 = heap_Texture2D_float4(NonUniformResourceIndex(min(min(((asuint(asfloat(heap_ByteAddressBuffer(b34).Load<uint>((min(((b37 < b35) ? b32 : b37), 2147483584u) >> 2u) * 4 + 0))) << 5u) >> 5u), TITLE_LIMIT), NULL_SLOT))).SampleLevel(a7, float2(b68, b69), 0.0f);
        uint b71 = asuint(b70.x);
        uint b81 = asuint(b70.y);
        uint b91 = ((uint(asuint16(float16_t(asfloat(b71)))) | (uint(asuint16(float16_t(asfloat(b81)))) << 16u)) >> 16u) & 65535u;
        b18 = (true && (true && (true && (spvUnpackHalf2x16(b91).x >= asfloat(heap_ByteAddressBuffer(b20).Load<uint>((min(((b27 < b21) ? b26 : b27), 2147483584u) >> 2u) * 4 + 0)))))) ? 4294967295u : 0u;
    }
    return 4294967295u == b18;
}

// The candidate body of site 6 (console C 0xcf30 .. J 0xd174): the walk's, as the translation has it,
// with what it reads of the walk from the query (header). Arguments: a0 _205, a1 _30933, a2 _32518, a3 _30942, a4 _32519, a5 _30929, a6 _32517, a7 _64.
bool site6_commits(float cand_t, uint cand_instance_id, uint cand_contribution, uint cand_geometry, uint a0, float a1, uint a2, float a3, uint a4, float a5, uint a6, SamplerState a7)
{
    bool b0 = 0u != 1u;
    bool b1 = 1u != 0u;
    uint b2 = cand_contribution;
    uint b3;
    if (b0 ? (!b1) : true)
    {
        b3 = 0u;
    }
    else
    {
        b3 = asuint(asfloat((cand_geometry << 8u))) >> 8u;
    }
    uint b4 = min((((a0 + 256u) >> 5u) << 2u), 2147483584u);
    uint b5 = asuint(asfloat(table_lists.Load<uint>((b4 >> 2u) * 4 + 0)));
    uint b6 = min(b5, NULL_SLOT);
    uint b7 = asuint(asfloat(view_shifts.Load<uint>((min((min(b5, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
    uint b8 = b3 + (16383u & asuint(asfloat(b2)));
    uint b9 = b8 * 116u;
    uint b10 = b9 + 4u;
    uint b11 = b10 + b7;
    bool b12 = 0u == (32u & asuint(asfloat(heap_ByteAddressBuffer(b6).Load<uint>((min(((b11 < b7) ? b10 : b11), 2147483584u) >> 2u) * 4 + 0))));
    uint b13;
    if (b12)
    {
        uint b14 = asuint(asfloat(table_lists.Load<uint>((b4 >> 2u) * 4 + 0)));
        uint b15 = min(b14, NULL_SLOT);
        uint b16 = asuint(asfloat(view_shifts.Load<uint>((min((min(b14, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
        uint b17 = b9 + b16;
        b13 = (true && (true && (true && (3u == (7u & asuint(asfloat(heap_ByteAddressBuffer(b15).Load<uint>((min(((b17 < b16) ? b9 : b17), 2147483584u) >> 2u) * 4 + 0)))))))) ? 4294967295u : 0u;
    }
    else
    {
        b13 = b8;
    }
    uint b18;
    if (b12)
    {
        b18 = b13;
    }
    else
    {
        uint b19 = asuint(asfloat(table_lists.Load<uint>((b4 >> 2u) * 4 + 0)));
        uint b20 = min(b19, NULL_SLOT);
        uint b21 = asuint(asfloat(view_shifts.Load<uint>((min((min(b19, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
        precise float b22 = a1 * cand_t;
        precise float b23 = b22 + asfloat(a2);
        precise float b24 = a3 * cand_t;
        precise float b25 = b24 + asfloat(a4);
        uint b26 = (b13 * 116u) + 84u;
        uint b27 = b26 + b21;
        uint b28 = asuint(asfloat(cand_instance_id));
        precise float b29 = a5 * cand_t;
        precise float b30 = b29 + asfloat(a6);
        uint b31 = ((b28 >> 10u) & 8191u) * 68u;
        uint b32 = b31 + 48u;
        uint b33 = asuint(asfloat(table_lists.Load<uint>((min((((a0 + 32u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
        uint b34 = min(b33, NULL_SLOT);
        uint b35 = asuint(asfloat(view_shifts.Load<uint>((min((min(b33, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
        uint b36 = b31 + 60u;
        uint b37 = b32 + b35;
        uint b38 = b36 + b35;
        uint b39 = ((asuint(asfloat(heap_ByteAddressBuffer(b34).Load<uint>((min(((b38 < b35) ? b36 : b38), 2147483584u) >> 2u) * 4 + 0))) >> 16u) + (1023u & b28)) << 5u;
        uint b40 = asuint(asfloat(table_lists.Load<uint>((min((((a0 + 672u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
        uint b41 = min(b40, NULL_SLOT);
        uint b42 = asuint(asfloat(view_shifts.Load<uint>((min((min(b40, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
        uint b43 = b39 + b42;
        ByteAddressBuffer b41_buf = heap_ByteAddressBuffer(b41);
        uint b43_off = (min(((b43 < b42) ? b39 : b43), 2147483584u) >> 2u) * 4u;
        uint4 b43_m0 = b41_buf.Load4(b43_off);
        uint4 b43_m1 = b41_buf.Load4(b43_off + 16u);
        precise float b58 = asfloat(b43_m0.y) * b23;
        precise float b59 = asfloat(b43_m1.y) * b23;
        precise float b60 = asfloat(b43_m0.z) * b25;
        precise float b61 = b60 + asfloat(b43_m0.w);
        precise float b62 = asfloat(b43_m0.x) * b30;
        precise float b63 = b62 + b58;
        precise float b64 = asfloat(b43_m1.x) * b30;
        precise float b65 = b64 + b59;
        precise float b66 = asfloat(b43_m1.z) * b25;
        precise float b67 = b66 + asfloat(b43_m1.w);
        precise float b68 = b63 + b61;
        precise float b69 = b65 + b67;
        float4 b70 = heap_Texture2D_float4(NonUniformResourceIndex(min(min(((asuint(asfloat(heap_ByteAddressBuffer(b34).Load<uint>((min(((b37 < b35) ? b32 : b37), 2147483584u) >> 2u) * 4 + 0))) << 5u) >> 5u), TITLE_LIMIT), NULL_SLOT))).SampleLevel(a7, float2(b68, b69), 0.0f);
        uint b71 = asuint(b70.x);
        uint b81 = asuint(b70.y);
        uint b91 = ((uint(asuint16(float16_t(asfloat(b71)))) | (uint(asuint16(float16_t(asfloat(b81)))) << 16u)) >> 16u) & 65535u;
        b18 = (true && (true && (true && (spvUnpackHalf2x16(b91).x >= asfloat(heap_ByteAddressBuffer(b20).Load<uint>((min(((b27 < b21) ? b26 : b27), 2147483584u) >> 2u) * 4 + 0)))))) ? 4294967295u : 0u;
    }
    return 4294967295u == b18;
}

// The candidate body of site 7 (console C 0xe008 .. J 0xe23c): the walk's, as the translation has it,
// with what it reads of the walk from the query (header). Arguments: a0 _36242, a1 _30933, a2 _36288, a3 _30942, a4 _36284, a5 _30929, a6 _36328, a7 _205, a8 _64.
bool site7_commits(float cand_t, uint cand_instance_id, uint cand_contribution, uint cand_geometry, uint a0, float a1, float a2, float a3, float a4, float a5, float a6, uint a7, SamplerState a8)
{
    bool b0 = 0u != 1u;
    bool b1 = 1u != 0u;
    uint b2 = cand_contribution;
    uint b3;
    if (b0 ? (!b1) : true)
    {
        b3 = 0u;
    }
    else
    {
        b3 = asuint(asfloat((cand_geometry << 8u))) >> 8u;
    }
    uint b4 = asuint(asfloat(table_lists.Load<uint>((a0 >> 2u) * 4 + 0)));
    uint b5 = min(b4, NULL_SLOT);
    uint b6 = asuint(asfloat(view_shifts.Load<uint>((min((min(b4, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
    uint b7 = b3 + (16383u & asuint(asfloat(b2)));
    uint b8 = b7 * 116u;
    uint b9 = b8 + 4u;
    uint b10 = b9 + b6;
    bool b11 = 0u == (32u & asuint(asfloat(heap_ByteAddressBuffer(b5).Load<uint>((min(((b10 < b6) ? b9 : b10), 2147483584u) >> 2u) * 4 + 0))));
    uint b12;
    if (b11)
    {
        uint b13 = asuint(asfloat(table_lists.Load<uint>((a0 >> 2u) * 4 + 0)));
        uint b14 = min(b13, NULL_SLOT);
        uint b15 = asuint(asfloat(view_shifts.Load<uint>((min((min(b13, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
        uint b16 = b8 + b15;
        b12 = (true && (true && (true && (3u == (7u & asuint(asfloat(heap_ByteAddressBuffer(b14).Load<uint>((min(((b16 < b15) ? b8 : b16), 2147483584u) >> 2u) * 4 + 0)))))))) ? 4294967295u : 0u;
    }
    else
    {
        b12 = b7;
    }
    uint b17;
    if (b11)
    {
        b17 = b12;
    }
    else
    {
        uint b18 = asuint(asfloat(table_lists.Load<uint>((a0 >> 2u) * 4 + 0)));
        uint b19 = min(b18, NULL_SLOT);
        uint b20 = asuint(asfloat(view_shifts.Load<uint>((min((min(b18, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
        precise float b21 = a1 * cand_t;
        precise float b22 = b21 + a2;
        precise float b23 = a3 * cand_t;
        precise float b24 = b23 + a4;
        uint b25 = (b12 * 116u) + 84u;
        uint b26 = b25 + b20;
        float b27 = asfloat(heap_ByteAddressBuffer(b19).Load<uint>((min(((b26 < b20) ? b25 : b26), 2147483584u) >> 2u) * 4 + 0));
        uint b28 = asuint(asfloat(cand_instance_id));
        precise float b29 = a5 * cand_t;
        precise float b30 = b29 + a6;
        uint b31 = ((b28 >> 10u) & 8191u) * 68u;
        uint b32 = b31 + 48u;
        uint b33 = asuint(asfloat(table_lists.Load<uint>((min((((a7 + 32u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
        uint b34 = min(b33, NULL_SLOT);
        uint b35 = asuint(asfloat(view_shifts.Load<uint>((min((min(b33, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
        uint b36 = b31 + 60u;
        uint b37 = b32 + b35;
        uint b38 = b36 + b35;
        uint b39 = ((asuint(asfloat(heap_ByteAddressBuffer(b34).Load<uint>((min(((b38 < b35) ? b36 : b38), 2147483584u) >> 2u) * 4 + 0))) >> 16u) + (1023u & b28)) << 5u;
        uint b40 = asuint(asfloat(table_lists.Load<uint>((min((((a7 + 672u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
        uint b41 = min(b40, NULL_SLOT);
        uint b42 = asuint(asfloat(view_shifts.Load<uint>((min((min(b40, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
        uint b43 = b39 + b42;
        ByteAddressBuffer b41_buf = heap_ByteAddressBuffer(b41);
        uint b43_off = (min(((b43 < b42) ? b39 : b43), 2147483584u) >> 2u) * 4u;
        uint4 b43_m0 = b41_buf.Load4(b43_off);
        uint4 b43_m1 = b41_buf.Load4(b43_off + 16u);
        precise float b58 = asfloat(b43_m0.y) * b22;
        precise float b59 = asfloat(b43_m1.y) * b22;
        precise float b60 = asfloat(b43_m0.z) * b24;
        precise float b61 = b60 + asfloat(b43_m0.w);
        precise float b62 = asfloat(b43_m0.x) * b30;
        precise float b63 = b62 + b58;
        precise float b64 = asfloat(b43_m1.x) * b30;
        precise float b65 = b64 + b59;
        precise float b66 = asfloat(b43_m1.z) * b24;
        precise float b67 = b66 + asfloat(b43_m1.w);
        precise float b68 = b63 + b61;
        precise float b69 = b65 + b67;
        float4 b70 = heap_Texture2D_float4(NonUniformResourceIndex(min(min(((asuint(asfloat(heap_ByteAddressBuffer(b34).Load<uint>((min(((b37 < b35) ? b32 : b37), 2147483584u) >> 2u) * 4 + 0))) << 5u) >> 5u), TITLE_LIMIT), NULL_SLOT))).SampleLevel(a8, float2(b68, b69), 0.0f);
        uint b71 = asuint(b70.x);
        uint b81 = asuint(b70.y);
        uint b91 = ((uint(asuint16(float16_t(asfloat(b71)))) | (uint(asuint16(float16_t(asfloat(b81)))) << 16u)) >> 16u) & 65535u;
        b17 = (true && (true && (true && (spvUnpackHalf2x16(b91).x >= b27)))) ? 4294967295u : 0u;
    }
    return 4294967295u == b17;
}

// The candidate body of site 8 (console C 0xf038 .. J 0xf27c): the walk's, as the translation has it,
// with what it reads of the walk from the query (header). Arguments: a0 _205, a1 _30933, a2 _32518, a3 _30942, a4 _32519, a5 _30929, a6 _32517, a7 _64.
bool site8_commits(float cand_t, uint cand_instance_id, uint cand_contribution, uint cand_geometry, uint a0, float a1, uint a2, float a3, uint a4, float a5, uint a6, SamplerState a7)
{
    bool b0 = 0u != 1u;
    bool b1 = 1u != 0u;
    uint b2 = cand_contribution;
    uint b3;
    if (b0 ? (!b1) : true)
    {
        b3 = 0u;
    }
    else
    {
        b3 = asuint(asfloat((cand_geometry << 8u))) >> 8u;
    }
    uint b4 = min((((a0 + 256u) >> 5u) << 2u), 2147483584u);
    uint b5 = asuint(asfloat(table_lists.Load<uint>((b4 >> 2u) * 4 + 0)));
    uint b6 = min(b5, NULL_SLOT);
    uint b7 = asuint(asfloat(view_shifts.Load<uint>((min((min(b5, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
    uint b8 = b3 + (16383u & asuint(asfloat(b2)));
    uint b9 = b8 * 116u;
    uint b10 = b9 + 4u;
    uint b11 = b10 + b7;
    bool b12 = 0u == (32u & asuint(asfloat(heap_ByteAddressBuffer(b6).Load<uint>((min(((b11 < b7) ? b10 : b11), 2147483584u) >> 2u) * 4 + 0))));
    uint b13;
    if (b12)
    {
        uint b14 = asuint(asfloat(table_lists.Load<uint>((b4 >> 2u) * 4 + 0)));
        uint b15 = min(b14, NULL_SLOT);
        uint b16 = asuint(asfloat(view_shifts.Load<uint>((min((min(b14, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
        uint b17 = b9 + b16;
        b13 = (true && (true && (true && (3u == (7u & asuint(asfloat(heap_ByteAddressBuffer(b15).Load<uint>((min(((b17 < b16) ? b9 : b17), 2147483584u) >> 2u) * 4 + 0)))))))) ? 4294967295u : 0u;
    }
    else
    {
        b13 = b8;
    }
    uint b18;
    if (b12)
    {
        b18 = b13;
    }
    else
    {
        uint b19 = asuint(asfloat(table_lists.Load<uint>((b4 >> 2u) * 4 + 0)));
        uint b20 = min(b19, NULL_SLOT);
        uint b21 = asuint(asfloat(view_shifts.Load<uint>((min((min(b19, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
        precise float b22 = a1 * cand_t;
        precise float b23 = b22 + asfloat(a2);
        precise float b24 = a3 * cand_t;
        precise float b25 = b24 + asfloat(a4);
        uint b26 = (b13 * 116u) + 84u;
        uint b27 = b26 + b21;
        uint b28 = asuint(asfloat(cand_instance_id));
        precise float b29 = a5 * cand_t;
        precise float b30 = b29 + asfloat(a6);
        uint b31 = ((b28 >> 10u) & 8191u) * 68u;
        uint b32 = b31 + 48u;
        uint b33 = asuint(asfloat(table_lists.Load<uint>((min((((a0 + 32u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
        uint b34 = min(b33, NULL_SLOT);
        uint b35 = asuint(asfloat(view_shifts.Load<uint>((min((min(b33, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
        uint b36 = b31 + 60u;
        uint b37 = b32 + b35;
        uint b38 = b36 + b35;
        uint b39 = ((asuint(asfloat(heap_ByteAddressBuffer(b34).Load<uint>((min(((b38 < b35) ? b36 : b38), 2147483584u) >> 2u) * 4 + 0))) >> 16u) + (1023u & b28)) << 5u;
        uint b40 = asuint(asfloat(table_lists.Load<uint>((min((((a0 + 672u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
        uint b41 = min(b40, NULL_SLOT);
        uint b42 = asuint(asfloat(view_shifts.Load<uint>((min((min(b40, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
        uint b43 = b39 + b42;
        ByteAddressBuffer b41_buf = heap_ByteAddressBuffer(b41);
        uint b43_off = (min(((b43 < b42) ? b39 : b43), 2147483584u) >> 2u) * 4u;
        uint4 b43_m0 = b41_buf.Load4(b43_off);
        uint4 b43_m1 = b41_buf.Load4(b43_off + 16u);
        precise float b58 = asfloat(b43_m0.y) * b23;
        precise float b59 = asfloat(b43_m1.y) * b23;
        precise float b60 = asfloat(b43_m0.z) * b25;
        precise float b61 = b60 + asfloat(b43_m0.w);
        precise float b62 = asfloat(b43_m0.x) * b30;
        precise float b63 = b62 + b58;
        precise float b64 = asfloat(b43_m1.x) * b30;
        precise float b65 = b64 + b59;
        precise float b66 = asfloat(b43_m1.z) * b25;
        precise float b67 = b66 + asfloat(b43_m1.w);
        precise float b68 = b63 + b61;
        precise float b69 = b65 + b67;
        float4 b70 = heap_Texture2D_float4(NonUniformResourceIndex(min(min(((asuint(asfloat(heap_ByteAddressBuffer(b34).Load<uint>((min(((b37 < b35) ? b32 : b37), 2147483584u) >> 2u) * 4 + 0))) << 5u) >> 5u), TITLE_LIMIT), NULL_SLOT))).SampleLevel(a7, float2(b68, b69), 0.0f);
        uint b71 = asuint(b70.x);
        uint b81 = asuint(b70.y);
        uint b91 = ((uint(asuint16(float16_t(asfloat(b71)))) | (uint(asuint16(float16_t(asfloat(b81)))) << 16u)) >> 16u) & 65535u;
        b18 = (true && (true && (true && (spvUnpackHalf2x16(b91).x >= asfloat(heap_ByteAddressBuffer(b20).Load<uint>((min(((b27 < b21) ? b26 : b27), 2147483584u) >> 2u) * 4 + 0)))))) ? 4294967295u : 0u;
    }
    return 4294967295u == b18;
}

// The candidate body of site 9 (console C 0x12148 .. J 0x12384): the walk's, as the translation has it,
// with what it reads of the walk from the query (header). Arguments: a0 _205, a1 _45289, a2 _47116, a3 _45297, a4 _47117, a5 _45286, a6 _47115, a7 _64.
bool site9_commits(float cand_t, uint cand_instance_id, uint cand_contribution, uint cand_geometry, uint a0, float a1, uint a2, float a3, uint a4, float a5, uint a6, SamplerState a7)
{
    bool b0 = 0u != 1u;
    bool b1 = 1u != 0u;
    uint b2 = cand_contribution;
    uint b3;
    if (b0 ? (!b1) : true)
    {
        b3 = 0u;
    }
    else
    {
        b3 = asuint(asfloat((cand_geometry << 8u))) >> 8u;
    }
    uint b4 = min((((a0 + 256u) >> 5u) << 2u), 2147483584u);
    uint b5 = asuint(asfloat(table_lists.Load<uint>((b4 >> 2u) * 4 + 0)));
    uint b6 = min(b5, NULL_SLOT);
    uint b7 = asuint(asfloat(view_shifts.Load<uint>((min((min(b5, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
    uint b8 = b3 + (16383u & asuint(asfloat(b2)));
    uint b9 = b8 * 116u;
    uint b10 = b9 + 4u;
    uint b11 = b10 + b7;
    bool b12 = 0u == (32u & asuint(asfloat(heap_ByteAddressBuffer(b6).Load<uint>((min(((b11 < b7) ? b10 : b11), 2147483584u) >> 2u) * 4 + 0))));
    uint b13;
    if (b12)
    {
        uint b14 = asuint(asfloat(table_lists.Load<uint>((b4 >> 2u) * 4 + 0)));
        uint b15 = min(b14, NULL_SLOT);
        uint b16 = asuint(asfloat(view_shifts.Load<uint>((min((min(b14, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
        uint b17 = b9 + b16;
        b13 = (true && (true && (true && (3u == (7u & asuint(asfloat(heap_ByteAddressBuffer(b15).Load<uint>((min(((b17 < b16) ? b9 : b17), 2147483584u) >> 2u) * 4 + 0)))))))) ? 4294967295u : 0u;
    }
    else
    {
        b13 = b8;
    }
    uint b18;
    if (b12)
    {
        b18 = b13;
    }
    else
    {
        uint b19 = asuint(asfloat(table_lists.Load<uint>((b4 >> 2u) * 4 + 0)));
        uint b20 = min(b19, NULL_SLOT);
        uint b21 = asuint(asfloat(view_shifts.Load<uint>((min((min(b19, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
        precise float b22 = a1 * cand_t;
        precise float b23 = b22 + asfloat(a2);
        precise float b24 = a3 * cand_t;
        precise float b25 = b24 + asfloat(a4);
        uint b26 = (b13 * 116u) + 84u;
        uint b27 = b26 + b21;
        uint b28 = asuint(asfloat(cand_instance_id));
        precise float b29 = a5 * cand_t;
        precise float b30 = b29 + asfloat(a6);
        uint b31 = ((b28 >> 10u) & 8191u) * 68u;
        uint b32 = b31 + 48u;
        uint b33 = asuint(asfloat(table_lists.Load<uint>((min((((a0 + 32u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
        uint b34 = min(b33, NULL_SLOT);
        uint b35 = asuint(asfloat(view_shifts.Load<uint>((min((min(b33, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
        uint b36 = b31 + 60u;
        uint b37 = b32 + b35;
        uint b38 = b36 + b35;
        uint b39 = ((asuint(asfloat(heap_ByteAddressBuffer(b34).Load<uint>((min(((b38 < b35) ? b36 : b38), 2147483584u) >> 2u) * 4 + 0))) >> 16u) + (1023u & b28)) << 5u;
        uint b40 = asuint(asfloat(table_lists.Load<uint>((min((((a0 + 672u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
        uint b41 = min(b40, NULL_SLOT);
        uint b42 = asuint(asfloat(view_shifts.Load<uint>((min((min(b40, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
        uint b43 = b39 + b42;
        ByteAddressBuffer b41_buf = heap_ByteAddressBuffer(b41);
        uint b43_off = (min(((b43 < b42) ? b39 : b43), 2147483584u) >> 2u) * 4u;
        uint4 b43_m0 = b41_buf.Load4(b43_off);
        uint4 b43_m1 = b41_buf.Load4(b43_off + 16u);
        precise float b58 = asfloat(b43_m0.y) * b23;
        precise float b59 = asfloat(b43_m1.y) * b23;
        precise float b60 = asfloat(b43_m0.z) * b25;
        precise float b61 = b60 + asfloat(b43_m0.w);
        precise float b62 = asfloat(b43_m0.x) * b30;
        precise float b63 = b62 + b58;
        precise float b64 = asfloat(b43_m1.x) * b30;
        precise float b65 = b64 + b59;
        precise float b66 = asfloat(b43_m1.z) * b25;
        precise float b67 = b66 + asfloat(b43_m1.w);
        precise float b68 = b63 + b61;
        precise float b69 = b65 + b67;
        float4 b70 = heap_Texture2D_float4(NonUniformResourceIndex(min(min(((asuint(asfloat(heap_ByteAddressBuffer(b34).Load<uint>((min(((b37 < b35) ? b32 : b37), 2147483584u) >> 2u) * 4 + 0))) << 5u) >> 5u), TITLE_LIMIT), NULL_SLOT))).SampleLevel(a7, float2(b68, b69), 0.0f);
        uint b71 = asuint(b70.x);
        uint b81 = asuint(b70.y);
        uint b91 = ((uint(asuint16(float16_t(asfloat(b71)))) | (uint(asuint16(float16_t(asfloat(b81)))) << 16u)) >> 16u) & 65535u;
        b18 = (true && (true && (true && (spvUnpackHalf2x16(b91).x >= asfloat(heap_ByteAddressBuffer(b20).Load<uint>((min(((b27 < b21) ? b26 : b27), 2147483584u) >> 2u) * 4 + 0)))))) ? 4294967295u : 0u;
    }
    return 4294967295u == b18;
}

// The candidate body of site 10 (console C 0x131b8 .. J 0x133ec): the walk's, as the translation has it,
// with what it reads of the walk from the query (header). Arguments: a0 _50675, a1 _45289, a2 _50722, a3 _45297, a4 _50718, a5 _45286, a6 _50762, a7 _205, a8 _64.
bool site10_commits(float cand_t, uint cand_instance_id, uint cand_contribution, uint cand_geometry, uint a0, float a1, float a2, float a3, float a4, float a5, float a6, uint a7, SamplerState a8)
{
    bool b0 = 0u != 1u;
    bool b1 = 1u != 0u;
    uint b2 = cand_contribution;
    uint b3;
    if (b0 ? (!b1) : true)
    {
        b3 = 0u;
    }
    else
    {
        b3 = asuint(asfloat((cand_geometry << 8u))) >> 8u;
    }
    uint b4 = asuint(asfloat(table_lists.Load<uint>((a0 >> 2u) * 4 + 0)));
    uint b5 = min(b4, NULL_SLOT);
    uint b6 = asuint(asfloat(view_shifts.Load<uint>((min((min(b4, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
    uint b7 = b3 + (16383u & asuint(asfloat(b2)));
    uint b8 = b7 * 116u;
    uint b9 = b8 + 4u;
    uint b10 = b9 + b6;
    bool b11 = 0u == (32u & asuint(asfloat(heap_ByteAddressBuffer(b5).Load<uint>((min(((b10 < b6) ? b9 : b10), 2147483584u) >> 2u) * 4 + 0))));
    uint b12;
    if (b11)
    {
        uint b13 = asuint(asfloat(table_lists.Load<uint>((a0 >> 2u) * 4 + 0)));
        uint b14 = min(b13, NULL_SLOT);
        uint b15 = asuint(asfloat(view_shifts.Load<uint>((min((min(b13, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
        uint b16 = b8 + b15;
        b12 = (true && (true && (true && (3u == (7u & asuint(asfloat(heap_ByteAddressBuffer(b14).Load<uint>((min(((b16 < b15) ? b8 : b16), 2147483584u) >> 2u) * 4 + 0)))))))) ? 4294967295u : 0u;
    }
    else
    {
        b12 = b7;
    }
    uint b17;
    if (b11)
    {
        b17 = b12;
    }
    else
    {
        uint b18 = asuint(asfloat(table_lists.Load<uint>((a0 >> 2u) * 4 + 0)));
        uint b19 = min(b18, NULL_SLOT);
        uint b20 = asuint(asfloat(view_shifts.Load<uint>((min((min(b18, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
        precise float b21 = a1 * cand_t;
        precise float b22 = b21 + a2;
        precise float b23 = a3 * cand_t;
        precise float b24 = b23 + a4;
        uint b25 = (b12 * 116u) + 84u;
        uint b26 = b25 + b20;
        uint b27 = asuint(asfloat(cand_instance_id));
        precise float b28 = a5 * cand_t;
        precise float b29 = b28 + a6;
        uint b30 = ((b27 >> 10u) & 8191u) * 68u;
        uint b31 = b30 + 48u;
        uint b32 = asuint(asfloat(table_lists.Load<uint>((min((((a7 + 32u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
        uint b33 = min(b32, NULL_SLOT);
        uint b34 = asuint(asfloat(view_shifts.Load<uint>((min((min(b32, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
        uint b35 = b30 + 60u;
        uint b36 = b31 + b34;
        uint b37 = b35 + b34;
        uint b38 = ((asuint(asfloat(heap_ByteAddressBuffer(b33).Load<uint>((min(((b37 < b34) ? b35 : b37), 2147483584u) >> 2u) * 4 + 0))) >> 16u) + (1023u & b27)) << 5u;
        uint b39 = asuint(asfloat(table_lists.Load<uint>((min((((a7 + 672u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
        uint b40 = min(b39, NULL_SLOT);
        uint b41 = asuint(asfloat(view_shifts.Load<uint>((min((min(b39, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
        uint b42 = b38 + b41;
        ByteAddressBuffer b40_buf = heap_ByteAddressBuffer(b40);
        uint b42_off = (min(((b42 < b41) ? b38 : b42), 2147483584u) >> 2u) * 4u;
        uint4 b42_m0 = b40_buf.Load4(b42_off);
        uint4 b42_m1 = b40_buf.Load4(b42_off + 16u);
        precise float b57 = asfloat(b42_m0.y) * b22;
        precise float b58 = asfloat(b42_m1.y) * b22;
        precise float b59 = asfloat(b42_m0.z) * b24;
        precise float b60 = b59 + asfloat(b42_m0.w);
        precise float b61 = asfloat(b42_m0.x) * b29;
        precise float b62 = b61 + b57;
        precise float b63 = asfloat(b42_m1.x) * b29;
        precise float b64 = b63 + b58;
        precise float b65 = asfloat(b42_m1.z) * b24;
        precise float b66 = b65 + asfloat(b42_m1.w);
        precise float b67 = b62 + b60;
        precise float b68 = b64 + b66;
        float4 b69 = heap_Texture2D_float4(NonUniformResourceIndex(min(min(((asuint(asfloat(heap_ByteAddressBuffer(b33).Load<uint>((min(((b36 < b34) ? b31 : b36), 2147483584u) >> 2u) * 4 + 0))) << 5u) >> 5u), TITLE_LIMIT), NULL_SLOT))).SampleLevel(a8, float2(b67, b68), 0.0f);
        uint b70 = asuint(b69.x);
        uint b80 = asuint(b69.y);
        uint b90 = ((uint(asuint16(float16_t(asfloat(b70)))) | (uint(asuint16(float16_t(asfloat(b80)))) << 16u)) >> 16u) & 65535u;
        b17 = (true && (true && (true && (spvUnpackHalf2x16(b90).x >= asfloat(heap_ByteAddressBuffer(b19).Load<uint>((min(((b26 < b20) ? b25 : b26), 2147483584u) >> 2u) * 4 + 0)))))) ? 4294967295u : 0u;
    }
    return 4294967295u == b17;
}

// The candidate body of site 11 (console C 0x14178 .. J 0x143bc): the walk's, as the translation has it,
// with what it reads of the walk from the query (header). Arguments: a0 _205, a1 _45289, a2 _47116, a3 _45297, a4 _47117, a5 _45286, a6 _47115, a7 _64.
bool site11_commits(float cand_t, uint cand_instance_id, uint cand_contribution, uint cand_geometry, uint a0, float a1, uint a2, float a3, uint a4, float a5, uint a6, SamplerState a7)
{
    bool b0 = 0u != 1u;
    bool b1 = 1u != 0u;
    uint b2 = cand_contribution;
    uint b3;
    if (b0 ? (!b1) : true)
    {
        b3 = 0u;
    }
    else
    {
        b3 = asuint(asfloat((cand_geometry << 8u))) >> 8u;
    }
    uint b4 = min((((a0 + 256u) >> 5u) << 2u), 2147483584u);
    uint b5 = asuint(asfloat(table_lists.Load<uint>((b4 >> 2u) * 4 + 0)));
    uint b6 = min(b5, NULL_SLOT);
    uint b7 = asuint(asfloat(view_shifts.Load<uint>((min((min(b5, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
    uint b8 = b3 + (16383u & asuint(asfloat(b2)));
    uint b9 = b8 * 116u;
    uint b10 = b9 + 4u;
    uint b11 = b10 + b7;
    bool b12 = 0u == (32u & asuint(asfloat(heap_ByteAddressBuffer(b6).Load<uint>((min(((b11 < b7) ? b10 : b11), 2147483584u) >> 2u) * 4 + 0))));
    uint b13;
    if (b12)
    {
        uint b14 = asuint(asfloat(table_lists.Load<uint>((b4 >> 2u) * 4 + 0)));
        uint b15 = min(b14, NULL_SLOT);
        uint b16 = asuint(asfloat(view_shifts.Load<uint>((min((min(b14, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
        uint b17 = b9 + b16;
        b13 = (true && (true && (true && (3u == (7u & asuint(asfloat(heap_ByteAddressBuffer(b15).Load<uint>((min(((b17 < b16) ? b9 : b17), 2147483584u) >> 2u) * 4 + 0)))))))) ? 4294967295u : 0u;
    }
    else
    {
        b13 = b8;
    }
    uint b18;
    if (b12)
    {
        b18 = b13;
    }
    else
    {
        uint b19 = asuint(asfloat(table_lists.Load<uint>((b4 >> 2u) * 4 + 0)));
        uint b20 = min(b19, NULL_SLOT);
        uint b21 = asuint(asfloat(view_shifts.Load<uint>((min((min(b19, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
        precise float b22 = a1 * cand_t;
        precise float b23 = b22 + asfloat(a2);
        precise float b24 = a3 * cand_t;
        precise float b25 = b24 + asfloat(a4);
        uint b26 = (b13 * 116u) + 84u;
        uint b27 = b26 + b21;
        uint b28 = asuint(asfloat(cand_instance_id));
        precise float b29 = a5 * cand_t;
        precise float b30 = b29 + asfloat(a6);
        uint b31 = ((b28 >> 10u) & 8191u) * 68u;
        uint b32 = b31 + 48u;
        uint b33 = asuint(asfloat(table_lists.Load<uint>((min((((a0 + 32u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
        uint b34 = min(b33, NULL_SLOT);
        uint b35 = asuint(asfloat(view_shifts.Load<uint>((min((min(b33, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
        uint b36 = b31 + 60u;
        uint b37 = b32 + b35;
        uint b38 = b36 + b35;
        uint b39 = ((asuint(asfloat(heap_ByteAddressBuffer(b34).Load<uint>((min(((b38 < b35) ? b36 : b38), 2147483584u) >> 2u) * 4 + 0))) >> 16u) + (1023u & b28)) << 5u;
        uint b40 = asuint(asfloat(table_lists.Load<uint>((min((((a0 + 672u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
        uint b41 = min(b40, NULL_SLOT);
        uint b42 = asuint(asfloat(view_shifts.Load<uint>((min((min(b40, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
        uint b43 = b39 + b42;
        ByteAddressBuffer b41_buf = heap_ByteAddressBuffer(b41);
        uint b43_off = (min(((b43 < b42) ? b39 : b43), 2147483584u) >> 2u) * 4u;
        uint4 b43_m0 = b41_buf.Load4(b43_off);
        uint4 b43_m1 = b41_buf.Load4(b43_off + 16u);
        precise float b58 = asfloat(b43_m0.y) * b23;
        precise float b59 = asfloat(b43_m1.y) * b23;
        precise float b60 = asfloat(b43_m0.z) * b25;
        precise float b61 = b60 + asfloat(b43_m0.w);
        precise float b62 = asfloat(b43_m0.x) * b30;
        precise float b63 = b62 + b58;
        precise float b64 = asfloat(b43_m1.x) * b30;
        precise float b65 = b64 + b59;
        precise float b66 = asfloat(b43_m1.z) * b25;
        precise float b67 = b66 + asfloat(b43_m1.w);
        precise float b68 = b63 + b61;
        precise float b69 = b65 + b67;
        float4 b70 = heap_Texture2D_float4(NonUniformResourceIndex(min(min(((asuint(asfloat(heap_ByteAddressBuffer(b34).Load<uint>((min(((b37 < b35) ? b32 : b37), 2147483584u) >> 2u) * 4 + 0))) << 5u) >> 5u), TITLE_LIMIT), NULL_SLOT))).SampleLevel(a7, float2(b68, b69), 0.0f);
        uint b71 = asuint(b70.x);
        uint b81 = asuint(b70.y);
        uint b91 = ((uint(asuint16(float16_t(asfloat(b71)))) | (uint(asuint16(float16_t(asfloat(b81)))) << 16u)) >> 16u) & 65535u;
        b18 = (true && (true && (true && (spvUnpackHalf2x16(b91).x >= asfloat(heap_ByteAddressBuffer(b20).Load<uint>((min(((b27 < b21) ? b26 : b27), 2147483584u) >> 2u) * 4 + 0)))))) ? 4294967295u : 0u;
    }
    return 4294967295u == b18;
}

void comp_main()
{
    uint _81 = WaveReadLaneFirst(gl_LocalInvocationIndex);
    uint _86 = (_81 & 4294967264u) + WaveGetLaneIndex();
    uint4 _96 = asuint(_58_m0[1u]);
    uint _97 = _96.y;
    uint _99 = (gl_WorkGroupID.x << 3u) + (_86 % 8u);
    uint _107 = min((((_97 + 96u) >> 5u) << 2u), 2147483584u);
    uint _114 = asuint(asfloat(table_lists.Load<uint>((_107 >> 2u) * 4 + 0)));
    uint _115 = min(_114, NULL_SLOT);
    uint _127 = asuint(asfloat(view_shifts.Load<uint>((min((min(_114, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
    uint _132 = min((((_97 + 320u) >> 5u) << 2u), 2147483584u);
    uint _143 = (gl_WorkGroupID.y << 2u) + ((_86 / 8u) % 4u);
    uint _144 = _99 >> 3u;
    float _145 = float(_99);
    uint _146 = _143 >> 3u;
    float _147 = float(_143);
    uint _148 = asuint(_147);
    precise float _149 = 0.5f + _145;
    precise float _151 = 0.5f + _147;
    uint _152 = 72u + _127;
    float _161 = asfloat(heap_ByteAddressBuffer(_115).Load<uint>((min(((_152 < _127) ? 72u : _152), 2147483584u) >> 2u) * 4 + 0));
    uint _162 = 76u + _127;
    uint _172 = 80u + _127;
    float4 _182 = heap_RWTexture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((_132 >> 2u) * 4 + 0))), NULL_SLOT))[uint2(_144, _146)].xxxx;
    uint _187 = WaveReadLaneFirst(asuint(asfloat(heap_ByteAddressBuffer(_115).Load<uint>((min(((_172 < _127) ? 80u : _172), 2147483584u) >> 2u) * 4 + 0))));
    uint _188 = WaveReadLaneFirst(asuint(asfloat(heap_ByteAddressBuffer(_115).Load<uint>((min(((_162 < _127) ? 76u : _162), 2147483584u) >> 2u) * 4 + 0))));
    float _189 = asfloat(_187);
    precise float _190 = _189 * _151;
    float _191 = asfloat(_188);
    precise float _192 = _191 * _149;
    bool _201 = 1u == (1u & (asuint(_182.x) >> 1u));
    uint _205 = _96.x;
    uint _206 = _96.w;
    uint4 _209 = asuint(_58_m0[2u]);
    uint _210 = _209.x;
    uint _211 = _209.y;
    uint _212 = _209.z;
    uint _213 = _209.w;
    if (!((1.0f <= _190) || ((0.0f > _190) || ((1.0f <= _192) || (0.0f > _192)))))
    {
        uint _218 = min((((_97 + 192u) >> 5u) << 2u), 2147483584u);
        uint _232 = asuint(asfloat(table_lists.Load<uint>((_107 >> 2u) * 4 + 0)));
        uint _233 = min(_232, NULL_SLOT);
        uint _242 = asuint(asfloat(view_shifts.Load<uint>((min((min(_232, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
        uint _243 = 4u + _242;
        float _250 = asfloat(heap_ByteAddressBuffer(_233).Load<uint>((min(((_243 < _242) ? 4u : _243), 2147483584u) >> 2u) * 4 + 0));
        uint _251 = 8u + _242;
        float _258 = asfloat(heap_ByteAddressBuffer(_233).Load<uint>((min(((_251 < _242) ? 8u : _251), 2147483584u) >> 2u) * 4 + 0));
        uint _259 = 12u + _242;
        uint _272 = min((((_205 + 800u) >> 5u) << 2u), 2147483584u);
        float4 _281 = heap_Texture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((_218 >> 2u) * 4 + 0))), NULL_SLOT)).Load(int3(uint2(_99, _143), 0u));
        float _283 = _281.x;
        precise float _284 = asfloat(heap_ByteAddressBuffer(_233).Load<uint>((min(((_259 < _242) ? 12u : _259), 2147483584u) >> 2u) * 4 + 0)) + 1.0f;
        uint _289 = asuint(heap_Texture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((_272 >> 2u) * 4 + 0))), NULL_SLOT)).Load(int3(uint2(_99, _143), 0u)).y);
        precise float _290 = _284 - _283;
        precise float _294 = 1.0f / _290;
        precise float _301 = _258 * _294;
        precise float _304 = (-0.0f) - _301;
        float _306 = ((1u == (3u & _289)) || ((2u == (7u & _289)) || (1u == (1u & (_289 >> 6u))))) ? _304 : _301;
        bool _308 = 0.0f == _283;
        uint _29670;
        uint _29671;
        uint _29672;
        bool _61999;
        bool _64862;
        if (_308)
        {
            uint _314 = min(asuint(asfloat(table_lists.Load<uint>((_218 >> 2u) * 4 + 0))), NULL_SLOT);
            uint _317 = 4294967294u & _99;
            uint _319 = 1u | _99;
            uint _320 = 4294967294u & _143;
            uint _321 = 1u | _143;
            float4 _322 = heap_Texture2D_float4(_314).Load(int3(uint2(_319, _320), 0u));
            float _324 = _322.x;
            float4 _326 = heap_Texture2D_float4(_314).Load(int3(uint2(_317, _320), 0u));
            float _328 = _326.x;
            float4 _330 = heap_Texture2D_float4(_314).Load(int3(uint2(_317, _321), 0u));
            float _332 = _330.x;
            float4 _334 = heap_Texture2D_float4(_314).Load(int3(uint2(_319, _321), 0u));
            float _336 = _334.x;
            bool _338 = _324 > _328;
            uint _339 = _338 ? asuint(_324) : asuint(_328);
            bool _342 = _332 > asfloat(_339);
            uint _343 = _342 ? asuint(_332) : _339;
            bool _346 = _336 > asfloat(_343);
            uint _347 = _346 ? 3u : (_342 ? 2u : uint(_338));
            uint _351 = (_347 & 1u) | _317;
            uint _352 = (_347 >> 1u) | _320;
            bool _354 = 0.0f == asfloat(_346 ? asuint(_336) : _343);
            uint _366;
            if (_354)
            {
                heap_RWTexture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((_132 >> 2u) * 4 + 0))), NULL_SLOT))[uint2(_144, _146)] = 0.0f.xxxx;
                _366 = 0u;
            }
            else
            {
                _366 = asuint(_284);
            }
            uint _63545;
            uint _63548;
            uint _63551;
            bool _64861;
            bool _64900;
            if (_354)
            {
                _63545 = 0u;
                _63548 = 0u;
                _63551 = 0u;
                _64861 = false;
                _64900 = true;
            }
            else
            {
                float _383 = float(_352);
                float _384 = float(_351);
                precise float _385 = 0.5f + _383;
                precise float _386 = 0.5f + _384;
                precise float _387 = _189 * _385;
                precise float _388 = _191 * _386;
                uint _392 = asuint(heap_Texture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((_272 >> 2u) * 4 + 0))), NULL_SLOT)).Load(int3(uint2(_351, _352), 0u)).y);
                uint _397 = min((((_205 + 2240u) >> 5u) << 2u), 2147483584u);
                uint _402 = asuint(asfloat(table_lists.Load<uint>((_397 >> 2u) * 4 + 0)));
                bool _405 = (_402 >> 31u) != 0u;
                uint _410 = min((_405 ? HEAP_VIEW_SLOT : _402), NULL_SLOT);
                float _418 = asfloat(heap_ByteAddressBuffer(_410).Load<uint>((min(((_405 ? (_402 << 4u) : 0u) + 208u), 2147483584u) >> 2u) * 4 + 0));
                precise float _425 = asfloat(_366) - heap_Texture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((_218 >> 2u) * 4 + 0))), NULL_SLOT)).Load(int3(uint2(_351, _352), 0u)).x;
                precise float _430 = 1.0f / _425;
                precise float _435 = _258 * _430;
                precise float _438 = (-0.0f) - _435;
                float _439 = ((1u == (3u & _392)) || ((2u == (7u & _392)) || (1u == (1u & (_392 >> 6u))))) ? _438 : _435;
                precise float _442 = abs(_439) * _418;
                uint _443 = 2147483647u & asuint(_439);
                bool _445 = 0.0f > _439;
                precise float _446 = _442 + _442;
                uint _827;
                if (_445)
                {
                    float4 _460 = heap_Texture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((min((((_97 + 256u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0))), NULL_SLOT)).Load(int3(uint2(_351, _352), 0u));
                    precise float _464 = _460.x * _191;
                    precise float _465 = _464 + _388;
                    uint _466 = asuint(_465);
                    precise float _467 = _460.y * _189;
                    precise float _468 = _467 + _387;
                    uint _469 = asuint(_468);
                    precise float _470 = _465 * 2.0f;
                    precise float _472 = _470 + (-1.0f);
                    precise float _474 = _468 * 2.0f;
                    precise float _475 = _474 + (-1.0f);
                    bool _477 = abs(_472) < 1.0f;
                    bool _479 = abs(_475) < 1.0f;
                    precise float _480 = _468 + _468;
                    uint _820;
                    if (_477 ? (!_479) : true)
                    {
                        _820 = 0u;
                    }
                    else
                    {
                        uint _488 = asuint(asfloat(table_lists.Load<uint>((_107 >> 2u) * 4 + 0)));
                        uint _489 = min(_488, NULL_SLOT);
                        uint _498 = asuint(asfloat(view_shifts.Load<uint>((min((min(_488, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                        uint _519 = asuint(asfloat(table_lists.Load<uint>((min(((_97 >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                        uint _520 = min(_519, NULL_SLOT);
                        uint _529 = asuint(asfloat(view_shifts.Load<uint>((min((min(_519, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                        precise float _530 = 1.0f - _480;
                        precise float _531 = _387 * (-2.0f);
                        precise float _533 = _531 + 1.0f;
                        precise float _534 = _388 * 2.0f;
                        precise float _535 = _534 + (-1.0f);
                        float _536 = asfloat(_443);
                        precise float _537 = _536 + _536;
                        uint _540 = WaveGetLaneIndex() & 4294967292u;
                        float _550 = asfloat(QuadReadLaneAt(_466, 0u));
                        float _551 = asfloat(QuadReadLaneAt(_469, 0u));
                        precise float _556 = asfloat(QuadReadLaneAt(_466, 1u)) - _550;
                        precise float _557 = asfloat(QuadReadLaneAt(_466, 2u)) - _550;
                        precise float _558 = asfloat(QuadReadLaneAt(_469, 1u)) - _551;
                        precise float _559 = asfloat(QuadReadLaneAt(_469, 2u)) - _551;
                        uint _572 = asuint(asfloat(table_lists.Load<uint>((_397 >> 2u) * 4 + 0)));
                        bool _574 = (_572 >> 31u) != 0u;
                        uint _577 = _574 ? (_572 << 4u) : 0u;
                        uint _578 = min((_574 ? HEAP_VIEW_SLOT : _572), NULL_SLOT);
                        uint _581 = min(_577, 2147483584u) >> 2u;
                        float3 _592 = asfloat(uint3(heap_ByteAddressBuffer(_578).Load<uint>(_581 * 4 + 0), heap_ByteAddressBuffer(_578).Load<uint>((_581 + 1u) * 4 + 0), heap_ByteAddressBuffer(_578).Load<uint>((_581 + 2u) * 4 + 0)));
                        uint _599 = min((_577 + 16u), 2147483584u) >> 2u;
                        float3 _609 = asfloat(uint3(heap_ByteAddressBuffer(_578).Load<uint>(_599 * 4 + 0), heap_ByteAddressBuffer(_578).Load<uint>((_599 + 1u) * 4 + 0), heap_ByteAddressBuffer(_578).Load<uint>((_599 + 2u) * 4 + 0)));
                        uint _616 = min((_577 + 32u), 2147483584u) >> 2u;
                        float3 _626 = asfloat(uint3(heap_ByteAddressBuffer(_578).Load<uint>(_616 * 4 + 0), heap_ByteAddressBuffer(_578).Load<uint>((_616 + 1u) * 4 + 0), heap_ByteAddressBuffer(_578).Load<uint>((_616 + 2u) * 4 + 0)));
                        uint _633 = min((_577 + 48u), 2147483584u) >> 2u;
                        float3 _643 = asfloat(uint3(heap_ByteAddressBuffer(_578).Load<uint>(_633 * 4 + 0), heap_ByteAddressBuffer(_578).Load<uint>((_633 + 1u) * 4 + 0), heap_ByteAddressBuffer(_578).Load<uint>((_633 + 2u) * 4 + 0)));
                        uint _647 = 16u + _498;
                        uint _655 = 20u + _498;
                        uint _664 = 24u + _498;
                        uint _673 = 28u + _498;
                        uint _682 = 32u + _498;
                        uint _690 = 36u + _498;
                        uint _699 = 40u + _498;
                        uint _708 = 44u + _498;
                        uint _717 = 48u + _498;
                        uint _725 = 272u + _529;
                        uint _734 = 276u + _529;
                        uint _743 = 280u + _529;
                        precise float _752 = _609.y * _530;
                        precise float _753 = _592.y * _530;
                        precise float _754 = asfloat(heap_ByteAddressBuffer(_489).Load<uint>((min(((_682 < _498) ? 32u : _682), 2147483584u) >> 2u) * 4 + 0)) * _533;
                        precise float _755 = asfloat(heap_ByteAddressBuffer(_489).Load<uint>((min(((_655 < _498) ? 20u : _655), 2147483584u) >> 2u) * 4 + 0)) * _533;
                        precise float _756 = _626.y * _530;
                        precise float _757 = _609.x * _472;
                        precise float _758 = _757 + _752;
                        precise float _759 = _592.x * _472;
                        precise float _760 = _759 + _753;
                        precise float _761 = asfloat(heap_ByteAddressBuffer(_489).Load<uint>((min(((_673 < _498) ? 28u : _673), 2147483584u) >> 2u) * 4 + 0)) * _535;
                        precise float _762 = _761 + _754;
                        precise float _763 = asfloat(heap_ByteAddressBuffer(_489).Load<uint>((min(((_708 < _498) ? 44u : _708), 2147483584u) >> 2u) * 4 + 0)) * _533;
                        precise float _764 = _626.x * _472;
                        precise float _765 = _764 + _756;
                        precise float _766 = _609.z + _758;
                        precise float _767 = asfloat(heap_ByteAddressBuffer(_489).Load<uint>((min(((_647 < _498) ? 16u : _647), 2147483584u) >> 2u) * 4 + 0)) * _535;
                        precise float _768 = _767 + _755;
                        precise float _769 = asfloat(heap_ByteAddressBuffer(_489).Load<uint>((min(((_690 < _498) ? 36u : _690), 2147483584u) >> 2u) * 4 + 0)) + _762;
                        precise float _770 = _592.z + _760;
                        precise float _771 = asfloat(heap_ByteAddressBuffer(_489).Load<uint>((min(((_699 < _498) ? 40u : _699), 2147483584u) >> 2u) * 4 + 0)) * _535;
                        precise float _772 = _771 + _763;
                        precise float _773 = _626.z + _765;
                        precise float _774 = asfloat(heap_ByteAddressBuffer(_489).Load<uint>((min(((_664 < _498) ? 24u : _664), 2147483584u) >> 2u) * 4 + 0)) + _768;
                        float _775 = abs(heap_Texture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((min((((_97 + 224u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0))), NULL_SLOT)).SampleGrad(_61, float2(_465, _468), float2(_556, _558), float2(_557, _559)).x);
                        precise float _776 = _775 * _766;
                        precise float _777 = _775 * _770;
                        precise float _778 = _775 * _773;
                        precise float _779 = (-0.0f) - _776;
                        precise float _780 = _536 * _769;
                        precise float _781 = _780 + _779;
                        precise float _782 = (-0.0f) - _777;
                        precise float _783 = _536 * _774;
                        precise float _784 = _783 + _782;
                        precise float _785 = asfloat(heap_ByteAddressBuffer(_489).Load<uint>((min(((_717 < _498) ? 48u : _717), 2147483584u) >> 2u) * 4 + 0)) + _772;
                        precise float _786 = 1.0f / _161;
                        precise float _787 = _643.y + _781;
                        precise float _788 = _643.x + _784;
                        precise float _789 = (-0.0f) - _778;
                        precise float _790 = _536 * _785;
                        precise float _791 = _790 + _789;
                        precise float _792 = asfloat(heap_ByteAddressBuffer(_520).Load<uint>((min(((_734 < _529) ? 276u : _734), 2147483584u) >> 2u) * 4 + 0)) * _787;
                        precise float _793 = _787 * _787;
                        precise float _794 = _643.z + _791;
                        precise float _795 = (-0.0f) - asfloat(heap_ByteAddressBuffer(_520).Load<uint>((min(((_725 < _529) ? 272u : _725), 2147483584u) >> 2u) * 4 + 0));
                        precise float _796 = (-0.0f) - _792;
                        precise float _797 = _788 * _795;
                        precise float _798 = _797 + _796;
                        precise float _799 = _788 * _788;
                        precise float _800 = _799 + _793;
                        precise float _801 = _250 * _537;
                        precise float _802 = (-0.0f) - _794;
                        precise float _803 = asfloat(heap_ByteAddressBuffer(_520).Load<uint>((min(((_743 < _529) ? 280u : _743), 2147483584u) >> 2u) * 4 + 0)) * _802;
                        precise float _804 = _803 + _798;
                        precise float _805 = _794 * _794;
                        precise float _806 = _805 + _800;
                        precise float _807 = _801 * _786;
                        precise float _808 = (-0.0f) - _804;
                        precise float _809 = _804 * _808;
                        precise float _810 = _809 + _806;
                        precise float _811 = _807 + _807;
                        precise float _813 = 1.5f * _811;
                        _820 = (_477 && (_479 && (sqrt(_810) > _813))) ? 4294967295u : 0u;
                    }
                    _827 = uint(countbits(WaveActiveBallot(4294967295u == _820).x) > 16u);
                }
                else
                {
                    _827 = 0u;
                }
                uint _832 = min((((_205 + 1664u) >> 5u) << 2u), 2147483584u);
                uint _845 = asuint(asfloat(table_lists.Load<uint>((_107 >> 2u) * 4 + 0)));
                uint _846 = min(_845, NULL_SLOT);
                uint _855 = asuint(asfloat(view_shifts.Load<uint>((min((min(_845, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                precise float _856 = _387 * (-2.0f);
                precise float _857 = _856 + 1.0f;
                precise float _858 = _388 * 2.0f;
                precise float _859 = _858 + (-1.0f);
                float4 _860 = heap_Texture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((_832 >> 2u) * 4 + 0))), NULL_SLOT)).Load(int3(uint2(_351, _352), 0u));
                uint _868 = min((((_205 + 320u) >> 5u) << 2u), 2147483584u);
                uint _873 = asuint(asfloat(table_lists.Load<uint>((_868 >> 2u) * 4 + 0)));
                uint _874 = min(_873, NULL_SLOT);
                uint _883 = asuint(asfloat(view_shifts.Load<uint>((min((min(_873, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                uint _888 = min((((_205 + 1376u) >> 5u) << 2u), 2147483584u);
                uint _901 = min((((_97 + 416u) >> 5u) << 2u), 2147483584u);
                uint _906 = asuint(asfloat(table_lists.Load<uint>((_901 >> 2u) * 4 + 0)));
                bool _908 = (_906 >> 31u) != 0u;
                uint _911 = _908 ? (_906 << 4u) : 0u;
                uint _912 = min((_908 ? HEAP_VIEW_SLOT : _906), NULL_SLOT);
                uint _941 = 308u + _883;
                float _949 = asfloat(heap_ByteAddressBuffer(_874).Load<uint>((min(((_941 < _883) ? 308u : _941), 2147483584u) >> 2u) * 4 + 0));
                float4 _950 = heap_Texture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((_888 >> 2u) * 4 + 0))), NULL_SLOT)).Load(int3(uint2(_351, _352), 0u));
                float _952 = _950.x;
                uint _953 = asuint(_952);
                uint _956 = 40u + _855;
                float _963 = asfloat(heap_ByteAddressBuffer(_846).Load<uint>((min(((_956 < _855) ? 40u : _956), 2147483584u) >> 2u) * 4 + 0));
                uint _964 = 44u + _855;
                float _971 = asfloat(heap_ByteAddressBuffer(_846).Load<uint>((min(((_964 < _855) ? 44u : _964), 2147483584u) >> 2u) * 4 + 0));
                uint _972 = 48u + _855;
                float _979 = asfloat(heap_ByteAddressBuffer(_846).Load<uint>((min(((_972 < _855) ? 48u : _972), 2147483584u) >> 2u) * 4 + 0));
                uint _980 = 16u + _855;
                uint _988 = 20u + _855;
                uint _996 = 24u + _855;
                uint _1004 = 28u + _855;
                uint _1012 = 32u + _855;
                uint _1020 = 36u + _855;
                precise float _1028 = _971 * _857;
                precise float _1029 = asfloat(heap_ByteAddressBuffer(_846).Load<uint>((min(((_1012 < _855) ? 32u : _1012), 2147483584u) >> 2u) * 4 + 0)) * _857;
                precise float _1030 = _963 * _859;
                precise float _1031 = _1030 + _1028;
                precise float _1032 = asfloat(heap_ByteAddressBuffer(_846).Load<uint>((min(((_1004 < _855) ? 28u : _1004), 2147483584u) >> 2u) * 4 + 0)) * _859;
                precise float _1033 = _1032 + _1029;
                precise float _1034 = _979 + _1031;
                precise float _1035 = asfloat(heap_ByteAddressBuffer(_846).Load<uint>((min(((_1020 < _855) ? 36u : _1020), 2147483584u) >> 2u) * 4 + 0)) + _1033;
                float _1036 = asfloat(_443);
                precise float _1037 = _1036 * _1035;
                precise float _1038 = _1037 + 0.0f;
                precise float _1039 = 255.0f * _860.y;
                precise float _1041 = 255.0f * _860.z;
                precise float _1042 = 255.0f * _860.w;
                uint _1046 = (uint(_1041) << 8u) | uint(_1039);
                precise float _1055 = _952 * 2.0f;
                precise float _1056 = _1055 + (-1.0f);
                precise float _1058 = 0.00024420025874860584735870361328125f * float(4095u & _1046);
                precise float _1061 = abs(_1056) * _1056;
                precise float _1062 = 0.00024420025874860584735870361328125f * float((((uint(_1042) << 16u) | _1046) >> 12u) & 4095u);
                precise float _1063 = _1058 * 2.0f;
                precise float _1064 = _1063 + (-1.0f);
                precise float _1065 = _1062 * 2.0f;
                precise float _1066 = _1065 + (-1.0f);
                precise float _1068 = 1.0f - abs(_1064);
                precise float _1071 = _1068 - abs(_1066);
                precise float _1073 = (-0.0f) - _1071;
                float _1079 = clamp(((asuint(_1073) & 2147483647u) == 0u) ? _1073 : max(_1073, _1073), 0.0f, 1.0f);
                precise float _1080 = (-0.0f) - _1079;
                precise float _1083 = _1066 + ((0.0f <= _1066) ? _1080 : _1079);
                precise float _1085 = asfloat(heap_ByteAddressBuffer(_846).Load<uint>((min(((_988 < _855) ? 20u : _988), 2147483584u) >> 2u) * 4 + 0)) * _857;
                precise float _1086 = _949 * 0.5f;
                uint _1087 = asuint(_1086);
                precise float _1088 = _1064 + ((0.0f <= _1064) ? _1080 : _1079);
                precise float _1089 = _1083 * _1083;
                precise float _1090 = asfloat(heap_ByteAddressBuffer(_846).Load<uint>((min(((_980 < _855) ? 16u : _980), 2147483584u) >> 2u) * 4 + 0)) * _859;
                precise float _1091 = _1090 + _1085;
                precise float _1092 = _1088 * _1088;
                precise float _1093 = _1092 + _1089;
                precise float _1094 = asfloat(heap_ByteAddressBuffer(_846).Load<uint>((min(((_996 < _855) ? 24u : _996), 2147483584u) >> 2u) * 4 + 0)) + _1091;
                precise float _1095 = 5.75904178619384765625f * _1086;
                precise float _1097 = _1071 * _1071;
                precise float _1098 = _1097 + _1093;
                precise float _1099 = _1036 * _1094;
                precise float _1100 = _1099 + 0.0f;
                precise float _1101 = _1061 * _1095;
                float _1103 = rsqrt(_1098);
                precise float _1104 = _1036 * _1034;
                precise float _1105 = _1104 + 0.0f;
                precise float _1106 = _1071 * _1103;
                uint _1107 = asuint(_1106);
                precise float _1108 = _1083 * _1103;
                uint _1109 = asuint(_1108);
                precise float _1110 = _1088 * _1103;
                uint _1111 = asuint(_1110);
                bool _1112 = !_445;
                precise float _1113 = _1108 * _1035;
                precise float _1116 = _949 * (-0.5f);
                uint _1119 = _1112 ? asuint(_1116) : asuint(_1071);
                precise float _1120 = (-0.0f) - _1094;
                precise float _1122 = (-0.0f) - asfloat(_1112 ? asuint(_1113) : 0u);
                precise float _1123 = _1110 * _1120;
                precise float _1124 = _1123 + _1122;
                precise float _1127 = (-0.0f) - _1106;
                precise float _1129 = _1034 * _1127;
                precise float _1130 = _1129 + asfloat(_1112 ? asuint(_1124) : 0u);
                precise float _1134 = _1101 * asfloat(_1112 ? asuint(_1130) : 0u);
                uint _1136 = _1112 ? asuint(_1134) : 0u;
                float _1137 = abs(_1101);
                uint _1140 = asuint(_1137) | _1087;
                float _1147 = asfloat(_1136);
                float _1148 = asfloat(_1119);
                float _1149 = min(_1147, _1148);
                precise float _1167 = 0.5f * asfloat(_1112 ? asuint(((_1140 & 2147483647u) == 0u) ? asfloat(_1140) : min(_1137, _1086)) : asuint(_1101));
                precise float _1173 = 1.5f * abs(asfloat(_1112 ? asuint(((((_1136 & 2147483647u) > 2139095040u) || ((_1119 & 2147483647u) > 2139095040u)) || ((_1087 & 2147483647u) > 2139095040u)) ? min(_1149, _1086) : max(_1149, min(max(_1147, _1148), _1086))) : 0u));
                precise float _1174 = _1173 + asfloat(_1112 ? asuint(_1167) : _1087);
                uint _1181 = min((((_205 + 288u) >> 5u) << 2u), 2147483584u);
                uint _1186 = asuint(asfloat(table_lists.Load<uint>((_1181 >> 2u) * 4 + 0)));
                uint _1187 = min(_1186, NULL_SLOT);
                uint _1196 = asuint(asfloat(view_shifts.Load<uint>((min((min(_1186, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                uint _1200 = min((_911 + 528u), 2147483584u) >> 2u;
                float4 _1213 = asfloat(uint4(heap_ByteAddressBuffer(_912).Load<uint>(_1200 * 4 + 0), heap_ByteAddressBuffer(_912).Load<uint>((_1200 + 1u) * 4 + 0), heap_ByteAddressBuffer(_912).Load<uint>((_1200 + 2u) * 4 + 0), heap_ByteAddressBuffer(_912).Load<uint>((_1200 + 3u) * 4 + 0)));
                uint _1221 = min((_911 + 544u), 2147483584u) >> 2u;
                float4 _1234 = asfloat(uint4(heap_ByteAddressBuffer(_912).Load<uint>(_1221 * 4 + 0), heap_ByteAddressBuffer(_912).Load<uint>((_1221 + 1u) * 4 + 0), heap_ByteAddressBuffer(_912).Load<uint>((_1221 + 2u) * 4 + 0), heap_ByteAddressBuffer(_912).Load<uint>((_1221 + 3u) * 4 + 0)));
                uint _1242 = min((_911 + 560u), 2147483584u) >> 2u;
                float4 _1255 = asfloat(uint4(heap_ByteAddressBuffer(_912).Load<uint>(_1242 * 4 + 0), heap_ByteAddressBuffer(_912).Load<uint>((_1242 + 1u) * 4 + 0), heap_ByteAddressBuffer(_912).Load<uint>((_1242 + 2u) * 4 + 0), heap_ByteAddressBuffer(_912).Load<uint>((_1242 + 3u) * 4 + 0)));
                float _1256 = _1255.x;
                float _1257 = _1255.y;
                float _1258 = _1255.z;
                float _1259 = _1255.w;
                uint _1260 = 580u + _1196;
                uint _1269 = 584u + _1196;
                precise float _1278 = _1213.x * _1100;
                precise float _1279 = _1234.x * _1100;
                precise float _1280 = _1256 * _1100;
                precise float _1281 = _1213.y * _1038;
                precise float _1282 = _1281 + _1278;
                precise float _1283 = _1234.y * _1038;
                precise float _1284 = _1283 + _1279;
                precise float _1285 = _1257 * _1038;
                precise float _1286 = _1285 + _1280;
                precise float _1287 = _1213.z * _1105;
                precise float _1288 = _1287 + _1282;
                precise float _1289 = _1234.z * _1105;
                precise float _1290 = _1289 + _1284;
                precise float _1291 = _1258 * _1105;
                precise float _1292 = _1291 + _1286;
                precise float _1293 = _1213.w + _1288;
                precise float _1294 = _1234.w + _1290;
                precise float _1295 = _1259 + _1292;
                precise float _1296 = _1293 * 2.0f;
                precise float _1297 = _1296 + (-1.0f);
                precise float _1299 = _1294 * 2.0f;
                precise float _1300 = _1299 + (-1.0f);
                uint _1306 = 2147483647u & asuint(_1297);
                uint _1307 = 2147483647u & asuint(_1300);
                uint _1348;
                uint _1349;
                uint _1350;
                uint _1351;
                uint _1353;
                if ((!(abs(_1297) > 1.0f)) ? (!(!(abs(_1300) > 1.0f))) : true)
                {
                    _1348 = 0u;
                    _1349 = 0u;
                    _1350 = 0u;
                    _1351 = 1065353216u;
                    _1353 = 0u;
                }
                else
                {
                    precise float _1332 = (-0.89999997615814208984375f) + ((((_1306 | _1307) & 2147483647u) == 0u) ? asfloat(_1306 & _1307) : max(asfloat(_1306), asfloat(_1307)));
                    precise float _1334 = 10.0f * _1332;
                    float4 _1340 = heap_Texture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((min((((_205 + 1248u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0))), NULL_SLOT)).SampleLevel(_62, float2(_1293, _1294), 1.0f);
                    _1348 = asuint(_1340.x);
                    _1349 = asuint(_1340.y);
                    _1350 = asuint(_1340.z);
                    _1351 = asuint(clamp(_1334, 0.0f, 1.0f));
                    _1353 = 1065353216u;
                }
                uint _1358 = min((((_205 + 1888u) >> 5u) << 2u), 2147483584u);
                precise float _1369 = (-0.0f) - asfloat(_1348);
                precise float _1370 = _1295 * asfloat(_1349);
                precise float _1371 = _1370 + _1369;
                uint _1373 = (1u == (1u & (_392 >> 3u))) ? 1065353216u : 0u;
                float _1377 = ((asuint(_1371) & 2147483647u) == 0u) ? 0.0f : max(0.0f, _1371);
                uint _1381 = _1350 | asuint(_1377);
                precise float _1386 = (-1.44269502162933349609375f) * (((_1381 & 2147483647u) == 0u) ? asfloat(_1381) : min(asfloat(_1350), _1377));
                float4 _1388 = heap_Texture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((_1358 >> 2u) * 4 + 0))), NULL_SLOT)).Load(int3(uint2(_351, _352), 0u));
                float _1390 = _1388.x;
                uint _1391 = asuint(_1390);
                precise float _1393 = asfloat(heap_ByteAddressBuffer(_1187).Load<uint>((min(((_1269 < _1196) ? 584u : _1269), 2147483584u) >> 2u) * 4 + 0)) + exp2(_1386);
                float _1394 = clamp(_1393, 0.0f, 1.0f);
                precise float _1395 = asfloat(heap_ByteAddressBuffer(_1187).Load<uint>((min(((_1260 < _1196) ? 580u : _1260), 2147483584u) >> 2u) * 4 + 0)) - _1394;
                uint _1400 = asuint(asfloat(table_lists.Load<uint>((_397 >> 2u) * 4 + 0)));
                bool _1402 = (_1400 >> 31u) != 0u;
                uint _1406 = min((_1402 ? HEAP_VIEW_SLOT : _1400), NULL_SLOT);
                uint _1411 = min(((_1402 ? (_1400 << 4u) : 0u) + 176u), 2147483584u) >> 2u;
                float4 _1424 = asfloat(uint4(heap_ByteAddressBuffer(_1406).Load<uint>(_1411 * 4 + 0), heap_ByteAddressBuffer(_1406).Load<uint>((_1411 + 1u) * 4 + 0), heap_ByteAddressBuffer(_1406).Load<uint>((_1411 + 2u) * 4 + 0), heap_ByteAddressBuffer(_1406).Load<uint>((_1411 + 3u) * 4 + 0)));
                float _1426 = _1424.y;
                float _1428 = _1424.w;
                precise float _1430 = asfloat(_1351) * _1395;
                precise float _1431 = _1430 + _1394;
                precise float _1432 = _1424.z - _1428;
                precise float _1433 = _1431 * _1432;
                precise float _1434 = _1433 + _1428;
                float _1443 = (((_1373 | _1391) & 2147483647u) == 0u) ? asfloat(_1373 & _1391) : max(asfloat(_1373), _1390);
                bool _1444 = 0.0f < _1443;
                uint _1477;
                if (_1444)
                {
                    uint _1449 = asuint(asfloat(table_lists.Load<uint>((_397 >> 2u) * 4 + 0)));
                    bool _1451 = (_1449 >> 31u) != 0u;
                    uint _1455 = min((_1451 ? HEAP_VIEW_SLOT : _1449), NULL_SLOT);
                    uint _1459 = min(((_1451 ? (_1449 << 4u) : 0u) + 192u), 2147483584u) >> 2u;
                    float4 _1467 = asfloat(uint4(_917, _917, heap_ByteAddressBuffer(_1455).Load<uint>((_1459 + 2u) * 4 + 0), heap_ByteAddressBuffer(_1455).Load<uint>((_1459 + 3u) * 4 + 0)));
                    float _1469 = _1467.w;
                    precise float _1470 = _1467.z - _1469;
                    precise float _1471 = _1431 * _1470;
                    precise float _1472 = _1471 + _1469;
                    precise float _1473 = _1472 - _1434;
                    precise float _1474 = _1443 * _1473;
                    precise float _1475 = _1474 + _1434;
                    _1477 = asuint(_1475);
                }
                else
                {
                    _1477 = asuint(_1434);
                }
                float _1481 = asfloat(_1477);
                precise float _1482 = (-0.0f) - _1481;
                precise float _1483 = _1482 * _1481;
                precise float _1484 = _1483 + 1.0f;
                float _1487 = sqrt(_1484);
                uint _1492 = asuint(asfloat(table_lists.Load<uint>((_397 >> 2u) * 4 + 0)));
                bool _1494 = (_1492 >> 31u) != 0u;
                uint _1498 = min((_1494 ? HEAP_VIEW_SLOT : _1492), NULL_SLOT);
                uint _1514 = min((((_205 + 576u) >> 5u) << 2u), 2147483584u);
                uint _1528 = _201 ? 0u : ((asuint(asfloat(uint4(_917, _917, _917, heap_ByteAddressBuffer(_1498).Load<uint>(((min(((_1494 ? (_1492 << 4u) : 0u) + 208u), 2147483584u) >> 2u) + 3u) * 4 + 0))).w) << 14u) & 114688u);
                uint _1535 = asuint(heap_Buffer_float4(min(asuint(asfloat(table_lists.Load<uint>((_1514 >> 2u) * 4 + 0))), NULL_SLOT)).Load(min((((127u & _351) | _1528) | (16256u & (_352 << 7u))), 134217727u)).x);
                float _1544 = float((_1535 >> 16u) & 255u);
                precise float _1546 = 0.5f + float(_1535 & 255u);
                precise float _1547 = 0.5f + float((_1535 >> 8u) & 255u);
                precise float _1548 = 0.5f + _1544;
                precise float _1550 = 0.00390625f * _1546;
                precise float _1552 = 0.00390625f * _1547;
                precise float _1553 = _1550 * 2.0f;
                precise float _1554 = _1553 + (-1.0f);
                precise float _1556 = _1552 * 2.0f;
                precise float _1557 = _1556 + (-1.0f);
                precise float _1559 = 0.00390625f * _1548;
                bool _1562 = abs(_1554) > abs(_1557);
                precise float _1563 = 1.0f / _1554;
                precise float _1567 = _1557 * asfloat(_1562 ? asuint(_1563) : _1353);
                uint _1569 = _1562 ? asuint(_1567) : asuint(_1557);
                float _1570 = asfloat(_1569);
                precise float _1571 = 0.785398185253143310546875f * _1570;
                uint _1574 = _1562 ? asuint(_1571) : asuint(_1548);
                bool _1575 = !_1562;
                precise float _1576 = 1.0f / _1570;
                precise float _1580 = _1554 * asfloat(_1575 ? asuint(_1576) : _1574);
                precise float _1585 = asfloat(_1575 ? asuint(_1580) : asuint(_1544)) * (-0.785398185253143310546875f);
                precise float _1587 = _1585 + 1.57079637050628662109375f;
                uint _1595 = min((((_205 + 960u) >> 5u) << 2u), 2147483584u);
                uint _1608 = min((((_205 + 1344u) >> 5u) << 2u), 2147483584u);
                uint _1621 = min((((_205 + 1088u) >> 5u) << 2u), 2147483584u);
                float _1630 = asfloat(_1575 ? asuint(_1587) : _1574);
                precise float _1631 = 0.15915493667125701904296875f * _1630;
                precise float _1633 = 255.0f * _950.w;
                precise float _1634 = 255.0f * _950.z;
                precise float _1638 = (-0.0f) - trunc(_1631);
                precise float _1639 = _1630 * 0.15915493667125701904296875f;
                precise float _1640 = _1639 + _1638;
                precise float _1642 = _1640 - round(_1640);
                float _1644 = (_1640 == 0.0f) ? _1640 : _1642;
                precise float _1645 = _1644 * 6.283185482025146484375f;
                float _1648 = abs(_1644);
                float4 _1658 = heap_Texture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((_1621 >> 2u) * 4 + 0))), NULL_SLOT)).Load(int3(uint2(_351, _352), 0u));
                uint _1663 = asuint(_1658.z);
                float _1664 = _1658.w;
                uint _1665 = asuint(_1664);
                uint _1674 = min((((_97 + 480u) >> 5u) << 2u), 2147483584u);
                uint _1679 = asuint(asfloat(table_lists.Load<uint>((_1674 >> 2u) * 4 + 0)));
                bool _1681 = (_1679 >> 31u) != 0u;
                uint _1684 = _1681 ? (_1679 << 4u) : 0u;
                uint _1685 = min((_1681 ? HEAP_VIEW_SLOT : _1679), NULL_SLOT);
                uint _1689 = min((_1684 + 208u), 2147483584u) >> 2u;
                float3 _1699 = asfloat(uint3(heap_ByteAddressBuffer(_1685).Load<uint>(_1689 * 4 + 0), heap_ByteAddressBuffer(_1685).Load<uint>((_1689 + 1u) * 4 + 0), heap_ByteAddressBuffer(_1685).Load<uint>((_1689 + 2u) * 4 + 0)));
                uint _1705 = min((_1684 + 224u), 2147483584u) >> 2u;
                float3 _1715 = asfloat(uint3(heap_ByteAddressBuffer(_1685).Load<uint>(_1705 * 4 + 0), heap_ByteAddressBuffer(_1685).Load<uint>((_1705 + 1u) * 4 + 0), heap_ByteAddressBuffer(_1685).Load<uint>((_1705 + 2u) * 4 + 0)));
                float _1719 = asfloat(_1575 ? _1569 : asuint(_1554));
                precise float _1720 = _1719 * ((_1648 == 0.5f) ? 0.0f : sin(_1645));
                precise float _1721 = _1719 * ((_1648 == 0.25f) ? 0.0f : cos(_1645));
                precise float _1722 = _1487 * _1720;
                precise float _1723 = _1487 * _1721;
                precise float _1724 = _1722 * _1722;
                precise float _1725 = _1723 * _1723;
                precise float _1726 = _1725 + _1724;
                precise float _1727 = _1715.x * _1722;
                precise float _1728 = 1.0f - _1726;
                precise float _1729 = _1699.x * _1723;
                precise float _1730 = _1729 + _1727;
                float _1731 = sqrt(_1728);
                precise float _1732 = _1715.y * _1722;
                precise float _1733 = _1715.z * _1722;
                precise float _1734 = _1699.y * _1723;
                precise float _1735 = _1734 + _1732;
                precise float _1736 = _1699.z * _1723;
                precise float _1737 = _1736 + _1733;
                precise float _1738 = (-0.0f) - asfloat(uint3(_917, _917, heap_ByteAddressBuffer(_912).Load<uint>(((min(_911, 2147483584u) >> 2u) + 2u) * 4 + 0))).z;
                precise float _1739 = _1738 * _1731;
                precise float _1740 = _1739 + _1730;
                uint _1741 = asuint(_1740);
                precise float _1742 = (-0.0f) - asfloat(uint3(_917, _917, heap_ByteAddressBuffer(_912).Load<uint>(((min((_911 + 16u), 2147483584u) >> 2u) + 2u) * 4 + 0))).z;
                precise float _1743 = _1731 * _1742;
                precise float _1744 = _1743 + _1735;
                uint _1745 = asuint(_1744);
                precise float _1746 = 255.0f * heap_Texture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((_1595 >> 2u) * 4 + 0))), NULL_SLOT)).Load(int3(uint2(_351, _352), 0u)).w;
                precise float _1751 = (-0.0f) - asfloat(uint3(_917, _917, heap_ByteAddressBuffer(_912).Load<uint>(((min((_911 + 32u), 2147483584u) >> 2u) + 2u) * 4 + 0))).z;
                precise float _1752 = _1751 * _1731;
                precise float _1753 = _1752 + _1737;
                uint _1754 = asuint(_1753);
                uint _1755 = 31u & uint(_1746);
                uint _1815;
                if (0u != _1755)
                {
                    uint _64826;
                    if (1u != _1755)
                    {
                        uint _64825;
                        if (2u != _1755)
                        {
                            uint _64824;
                            if (3u != _1755)
                            {
                                uint _64823;
                                if (4u != _1755)
                                {
                                    uint _64822;
                                    if (5u != _1755)
                                    {
                                        uint _64821;
                                        if (6u != _1755)
                                        {
                                            uint _64820;
                                            if (7u != _1755)
                                            {
                                                uint _64819;
                                                if (8u != _1755)
                                                {
                                                    uint _64818;
                                                    if (9u != _1755)
                                                    {
                                                        uint _64817;
                                                        if (10u != _1755)
                                                        {
                                                            uint _64816;
                                                            if (11u != _1755)
                                                            {
                                                                uint _64815;
                                                                if (12u != _1755)
                                                                {
                                                                    uint _64814;
                                                                    if (28u != _1755)
                                                                    {
                                                                        uint _64813;
                                                                        if (29u != _1755)
                                                                        {
                                                                            uint _64812;
                                                                            if (13u != _1755)
                                                                            {
                                                                                uint _64811;
                                                                                if (14u != _1755)
                                                                                {
                                                                                    uint _64810;
                                                                                    if (15u != _1755)
                                                                                    {
                                                                                        uint _64809;
                                                                                        if (16u != _1755)
                                                                                        {
                                                                                            uint _64808;
                                                                                            if (17u != _1755)
                                                                                            {
                                                                                                uint _64807;
                                                                                                if (18u != _1755)
                                                                                                {
                                                                                                    uint _64806;
                                                                                                    if (19u != _1755)
                                                                                                    {
                                                                                                        uint _64805;
                                                                                                        if (20u != _1755)
                                                                                                        {
                                                                                                            uint _64804;
                                                                                                            if (21u != _1755)
                                                                                                            {
                                                                                                                uint _64803;
                                                                                                                if (22u != _1755)
                                                                                                                {
                                                                                                                    uint _64802;
                                                                                                                    if (23u != _1755)
                                                                                                                    {
                                                                                                                        bool _1794 = 24u != _1755;
                                                                                                                        uint _1795 = _1794 ? 33280u : 32832u;
                                                                                                                        bool _1798 = 25u != _1755;
                                                                                                                        bool _1802 = _1794 && _1798;
                                                                                                                        _64802 = _1802 ? ((_1794 && (_1798 && (26u != _1755))) ? (_1802 ? ((_1794 && (_1798 && (27u == _1755))) ? 135184u : 0u) : _1795) : 135168u) : _1795;
                                                                                                                    }
                                                                                                                    else
                                                                                                                    {
                                                                                                                        _64802 = 576u;
                                                                                                                    }
                                                                                                                    _64803 = _64802;
                                                                                                                }
                                                                                                                else
                                                                                                                {
                                                                                                                    _64803 = 1570u;
                                                                                                                }
                                                                                                                _64804 = _64803;
                                                                                                            }
                                                                                                            else
                                                                                                            {
                                                                                                                _64804 = 1058u;
                                                                                                            }
                                                                                                            _64805 = _64804;
                                                                                                        }
                                                                                                        else
                                                                                                        {
                                                                                                            _64805 = 10u;
                                                                                                        }
                                                                                                        _64806 = _64805;
                                                                                                    }
                                                                                                    else
                                                                                                    {
                                                                                                        _64806 = 44u;
                                                                                                    }
                                                                                                    _64807 = _64806;
                                                                                                }
                                                                                                else
                                                                                                {
                                                                                                    _64807 = 12u;
                                                                                                }
                                                                                                _64808 = _64807;
                                                                                            }
                                                                                            else
                                                                                            {
                                                                                                _64808 = 4097u;
                                                                                            }
                                                                                            _64809 = _64808;
                                                                                        }
                                                                                        else
                                                                                        {
                                                                                            _64809 = 3u;
                                                                                        }
                                                                                        _64810 = _64809;
                                                                                    }
                                                                                    else
                                                                                    {
                                                                                        _64810 = 98305u;
                                                                                    }
                                                                                    _64811 = _64810;
                                                                                }
                                                                                else
                                                                                {
                                                                                    _64811 = 32769u;
                                                                                }
                                                                                _64812 = _64811;
                                                                            }
                                                                            else
                                                                            {
                                                                                _64812 = 5u;
                                                                            }
                                                                            _64813 = _64812;
                                                                        }
                                                                        else
                                                                        {
                                                                            _64813 = 8224u;
                                                                        }
                                                                        _64814 = _64813;
                                                                    }
                                                                    else
                                                                    {
                                                                        _64814 = 262144u;
                                                                    }
                                                                    _64815 = _64814;
                                                                }
                                                                else
                                                                {
                                                                    _64815 = 98304u;
                                                                }
                                                                _64816 = _64815;
                                                            }
                                                            else
                                                            {
                                                                _64816 = 32768u;
                                                            }
                                                            _64817 = _64816;
                                                        }
                                                        else
                                                        {
                                                            _64817 = 16384u;
                                                        }
                                                        _64818 = _64817;
                                                    }
                                                    else
                                                    {
                                                        _64818 = 512u;
                                                    }
                                                    _64819 = _64818;
                                                }
                                                else
                                                {
                                                    _64819 = 4096u;
                                                }
                                                _64820 = _64819;
                                            }
                                            else
                                            {
                                                _64820 = 8u;
                                            }
                                            _64821 = _64820;
                                        }
                                        else
                                        {
                                            _64821 = 128u;
                                        }
                                        _64822 = _64821;
                                    }
                                    else
                                    {
                                        _64822 = 16u;
                                    }
                                    _64823 = _64822;
                                }
                                else
                                {
                                    _64823 = 64u;
                                }
                                _64824 = _64823;
                            }
                            else
                            {
                                _64824 = 2u;
                            }
                            _64825 = _64824;
                        }
                        else
                        {
                            _64825 = 4u;
                        }
                        _64826 = _64825;
                    }
                    else
                    {
                        _64826 = 1u;
                    }
                    _1815 = _64826;
                }
                else
                {
                    _1815 = 0u;
                }
                uint _1833 = asuint(asfloat(table_lists.Load<uint>((_107 >> 2u) * 4 + 0)));
                uint _1834 = min(_1833, NULL_SLOT);
                uint _1843 = asuint(asfloat(view_shifts.Load<uint>((min((min(_1833, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                float _1844 = float(int(_351));
                float _1845 = float(int(_352));
                uint _1851 = min(asuint(asfloat(table_lists.Load<uint>((_1608 >> 2u) * 4 + 0))), NULL_SLOT);
                uint _1854 = 68u + _1843;
                float _1862 = asfloat(heap_ByteAddressBuffer(_1834).Load<uint>((min(((_1854 < _1843) ? 68u : _1854), 2147483584u) >> 2u) * 4 + 0));
                uint _1863 = 72u + _1843;
                uint _1871 = 76u + _1843;
                float _1878 = asfloat(heap_ByteAddressBuffer(_1834).Load<uint>((min(((_1871 < _1843) ? 76u : _1871), 2147483584u) >> 2u) * 4 + 0));
                uint _1879 = 80u + _1843;
                float _1886 = asfloat(heap_ByteAddressBuffer(_1834).Load<uint>((min(((_1879 < _1843) ? 80u : _1879), 2147483584u) >> 2u) * 4 + 0));
                uint _1891 = min((((_205 + 1152u) >> 5u) << 2u), 2147483584u);
                precise float _1900 = _1862 + (-1.0f);
                precise float _1901 = asfloat(heap_ByteAddressBuffer(_1834).Load<uint>((min(((_1863 < _1843) ? 72u : _1863), 2147483584u) >> 2u) * 4 + 0)) + (-1.0f);
                uint _1903 = uint(int(_1901));
                uint _1904 = uint(int(_1900));
                precise float _1905 = 0.5f + _1844;
                uint _1906 = (_1844 == _1900) ? 4294967295u : 1u;
                uint _1909 = (int(_352) < int(0u)) ? _352 : 0u;
                uint _1911 = (int(_352) > int(0u)) ? _352 : 0u;
                uint _1913 = (int(_1911) < int(_1903)) ? _1911 : _1903;
                precise float _1916 = 0.5f + _1845;
                precise float _1917 = _1878 * _1905;
                uint _1918 = _1906 + _351;
                uint _1919 = (_1845 == _1901) ? 4294967295u : 1u;
                float _1920 = float(int(_1906));
                precise float _1921 = _1886 * _1916;
                precise float _1922 = _1917 * 2.0f;
                precise float _1923 = _1922 + (-1.0f);
                uint _1925 = (int(_1918) < int(0u)) ? _1918 : 0u;
                uint _1927 = (int(_1918) > int(0u)) ? _1918 : 0u;
                uint _1929 = (int(_1927) < int(_1904)) ? _1927 : _1904;
                uint _1932 = _1919 + _352;
                uint _1934 = (int(_351) < int(0u)) ? _351 : 0u;
                uint _1936 = (int(_351) > int(0u)) ? _351 : 0u;
                uint _1938 = (int(_1936) < int(_1904)) ? _1936 : _1904;
                float _1941 = float(int(_1919));
                precise float _1942 = _1921 * (-2.0f);
                precise float _1943 = _1942 + 1.0f;
                precise float _1944 = _1920 + _1920;
                uint _1946 = (int(_1932) < int(0u)) ? _1932 : 0u;
                uint _1948 = (int(_1932) > int(0u)) ? _1932 : 0u;
                uint _1950 = (int(_1948) < int(_1903)) ? _1948 : _1903;
                precise float _1956 = 0.0f * _1886;
                precise float _1957 = _1956 + _1943;
                precise float _1958 = _1878 * _1944;
                precise float _1959 = _1958 + _1923;
                float4 _1963 = heap_Texture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((_1891 >> 2u) * 4 + 0))), NULL_SLOT)).Load(int3(uint2(_351, _352), 0u));
                uint _1969 = 8u + _1843;
                float _1976 = asfloat(heap_ByteAddressBuffer(_1834).Load<uint>((min(((_1969 < _1843) ? 8u : _1969), 2147483584u) >> 2u) * 4 + 0));
                uint _1977 = 12u + _1843;
                uint _1985 = 16u + _1843;
                float _1992 = asfloat(heap_ByteAddressBuffer(_1834).Load<uint>((min(((_1985 < _1843) ? 16u : _1985), 2147483584u) >> 2u) * 4 + 0));
                uint _1993 = 20u + _1843;
                float _2000 = asfloat(heap_ByteAddressBuffer(_1834).Load<uint>((min(((_1993 < _1843) ? 20u : _1993), 2147483584u) >> 2u) * 4 + 0));
                uint _2001 = 24u + _1843;
                float _2008 = asfloat(heap_ByteAddressBuffer(_1834).Load<uint>((min(((_2001 < _1843) ? 24u : _2001), 2147483584u) >> 2u) * 4 + 0));
                uint _2009 = 28u + _1843;
                float _2016 = asfloat(heap_ByteAddressBuffer(_1834).Load<uint>((min(((_2009 < _1843) ? 28u : _2009), 2147483584u) >> 2u) * 4 + 0));
                uint _2017 = 32u + _1843;
                float _2024 = asfloat(heap_ByteAddressBuffer(_1834).Load<uint>((min(((_2017 < _1843) ? 32u : _2017), 2147483584u) >> 2u) * 4 + 0));
                uint _2025 = 36u + _1843;
                float _2032 = asfloat(heap_ByteAddressBuffer(_1834).Load<uint>((min(((_2025 < _1843) ? 36u : _2025), 2147483584u) >> 2u) * 4 + 0));
                precise float _2033 = (-0.0f) - _1878;
                precise float _2034 = 0.0f * _2033;
                precise float _2035 = _2034 + _1923;
                precise float _2036 = asfloat(heap_ByteAddressBuffer(_1834).Load<uint>((min(((_1977 < _1843) ? 12u : _1977), 2147483584u) >> 2u) * 4 + 0)) + 1.0f;
                precise float _2037 = _2024 * _1957;
                precise float _2039 = _2036 - asfloat(2147483647u & asuint(heap_Texture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((_1608 >> 2u) * 4 + 0))), NULL_SLOT)).Load(int3(uint2(_351, _352), 0u)).x));
                precise float _2040 = _2016 * _1959;
                precise float _2041 = _2040 + _2037;
                precise float _2042 = 1.0f / _2039;
                precise float _2043 = _2032 + _2041;
                precise float _2044 = _1976 * _2042;
                precise float _2045 = _1094 * _2044;
                precise float _2046 = _2045 + 0.0f;
                precise float _2047 = _1035 * _2044;
                precise float _2048 = _2047 + 0.0f;
                precise float _2049 = _1034 * _2044;
                precise float _2050 = _2049 + 0.0f;
                precise float _2051 = _1941 + _1941;
                precise float _2052 = _2000 * _1957;
                precise float _2053 = _971 * _1957;
                precise float _2054 = (-0.0f) - _2051;
                precise float _2055 = _2054 * _1886;
                precise float _2056 = _2055 + _1943;
                precise float _2057 = _1992 * _1959;
                precise float _2058 = _2057 + _2052;
                precise float _2059 = _963 * _1959;
                precise float _2060 = _2059 + _2053;
                precise float _2061 = _2000 * _2056;
                precise float _2062 = _2024 * _2056;
                precise float _2063 = _971 * _2056;
                precise float _2064 = _979 + _2060;
                precise float _2065 = _2008 + _2058;
                precise float _2066 = _1992 * _2035;
                precise float _2067 = _2066 + _2061;
                precise float _2068 = _2016 * _2035;
                precise float _2069 = _2068 + _2062;
                precise float _2070 = _963 * _2035;
                precise float _2071 = _2070 + _2063;
                precise float _2072 = _2008 + _2067;
                precise float _2073 = _979 + _2071;
                precise float _2075 = _2036 - abs(heap_Texture2D_float4(_1851).Load(int3(uint2((int(_1925) > int(_1929)) ? _1925 : _1929, (int(_1909) > int(_1913)) ? _1909 : _1913), 0u)).x);
                precise float _2077 = _2036 - abs(heap_Texture2D_float4(_1851).Load(int3(uint2((int(_1934) > int(_1938)) ? _1934 : _1938, (int(_1946) > int(_1950)) ? _1946 : _1950), 0u)).x);
                precise float _2078 = 255.0f * _1963.x;
                precise float _2079 = 255.0f * _1963.y;
                precise float _2080 = 1.0f / _2075;
                precise float _2081 = 255.0f * _1963.z;
                precise float _2084 = 1.0f / _2077;
                precise float _2086 = _2032 + _2069;
                uint _2088 = (uint(_2079) << 8u) | uint(_2078);
                precise float _2089 = _1976 * _2080;
                precise float _2092 = _1976 * _2084;
                precise float _2093 = (-0.0f) - _2050;
                precise float _2094 = _2089 * _2064;
                precise float _2095 = _2094 + _2093;
                precise float _2099 = (-0.0f) - _2046;
                precise float _2100 = _2092 * _2072;
                precise float _2101 = _2100 + _2099;
                precise float _2102 = _2089 * _2065;
                precise float _2103 = _2102 + _2099;
                precise float _2104 = (-0.0f) - _2048;
                precise float _2105 = _2089 * _2043;
                precise float _2106 = _2105 + _2104;
                precise float _2107 = _2092 * _2073;
                precise float _2108 = _2107 + _2093;
                precise float _2110 = _2095 * _2101;
                precise float _2111 = _2092 * _2086;
                precise float _2112 = _2111 + _2104;
                precise float _2113 = _2106 * _2108;
                precise float _2114 = (-0.0f) - _2110;
                precise float _2115 = _2103 * _2108;
                precise float _2116 = _2115 + _2114;
                precise float _2118 = 0.00024420025874860584735870361328125f * float(4095u & _2088);
                precise float _2119 = _2103 * _2112;
                precise float _2120 = (-0.0f) - _2113;
                precise float _2121 = _2095 * _2112;
                precise float _2122 = _2121 + _2120;
                precise float _2123 = _2116 * _2116;
                precise float _2124 = 0.00024420025874860584735870361328125f * float((((uint(_2081) << 16u) | _2088) >> 12u) & 4095u);
                precise float _2125 = _2118 * 2.0f;
                precise float _2126 = _2125 + (-1.0f);
                precise float _2127 = (-0.0f) - _2119;
                precise float _2128 = _2106 * _2101;
                precise float _2129 = _2128 + _2127;
                precise float _2131 = _2122 * _2122;
                precise float _2132 = _2131 + _2123;
                precise float _2133 = _2124 * 2.0f;
                precise float _2134 = _2133 + (-1.0f);
                precise float _2136 = 1.0f - abs(_2126);
                precise float _2137 = _2129 * _2129;
                precise float _2138 = _2137 + _2132;
                precise float _2141 = _2136 - abs(_2134);
                float _2143 = rsqrt(_2138);
                precise float _2144 = (-0.0f) - _2141;
                float _2150 = clamp(((asuint(_2144) & 2147483647u) == 0u) ? _2144 : max(_2144, _2144), 0.0f, 1.0f);
                precise float _2151 = (-0.0f) - _2150;
                precise float _2154 = _2143 * _2116;
                precise float _2155 = _2143 * _2122;
                precise float _2156 = _2134 + ((0.0f <= _2134) ? _2151 : _2150);
                precise float _2160 = _2143 * _2129;
                precise float _2161 = 1.0f - _1963.w;
                uint _2162 = asuint(_2161);
                float _2163 = asfloat((_1906 != _1919) ? 3212836864u : 1065353216u);
                precise float _2164 = _2163 * _2154;
                precise float _2166 = _2163 * _2155;
                precise float _2167 = _2163 * _2160;
                precise float _2168 = _2164 * _2164;
                precise float _2169 = _2126 + ((0.0f <= _2126) ? _2151 : _2150);
                precise float _2171 = _2156 * _2156;
                precise float _2172 = _2166 * _2166;
                precise float _2173 = _2172 + _2168;
                precise float _2174 = _2169 * _2169;
                precise float _2175 = _2174 + _2171;
                precise float _2176 = _2167 * _2167;
                precise float _2177 = _2176 + _2173;
                precise float _2178 = _2141 * _2141;
                precise float _2179 = _2178 + _2175;
                float _2180 = rsqrt(_2177);
                float _2181 = rsqrt(_2179);
                precise float _2182 = _2156 * _2181;
                uint _2183 = asuint(_2182);
                precise float _2184 = _2169 * _2181;
                precise float _2186 = _2141 * _2181;
                uint _2187 = asuint(_2186);
                precise float _2188 = _2180 * _2164;
                uint _2189 = asuint(_2188);
                precise float _2190 = _2180 * _2166;
                precise float _2191 = _2180 * _2167;
                uint _2997;
                uint _2998;
                uint _2999;
                uint _3000;
                uint _3001;
                uint _3002;
                uint _3003;
                uint _3004;
                uint _3005;
                uint _3006;
                uint _3007;
                if (0u == (128u & _1815))
                {
                    uint _2206 = 9216u & _1815;
                    float4 _2208 = heap_Texture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((min((((_205 + 1856u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0))), NULL_SLOT)).Load(int3(uint2(_351, _352), 0u));
                    float _2210 = _2208.x;
                    uint _2211 = asuint(_2210);
                    float _2213 = _2208.z;
                    uint _2214 = asuint(_2213);
                    float _2215 = _2208.w;
                    uint _2216 = asuint(_2215);
                    bool _2217 = 0u == _2206;
                    uint _2399;
                    uint _2400;
                    uint _2401;
                    uint _2402;
                    uint _2403;
                    uint _2404;
                    if (_2217)
                    {
                        uint _2218 = 5u & _1815;
                        uint _64780;
                        uint _64782;
                        uint _64784;
                        uint _64786;
                        uint _64788;
                        uint _64790;
                        if (5u != _2218)
                        {
                            uint _2220 = 32769u & _1815;
                            uint _2222 = 4097u & _1815;
                            bool _2223 = 32769u != _2220;
                            bool _2224 = 3u != (3u & _1815);
                            bool _2225 = 4097u != _2222;
                            uint _64779;
                            uint _64781;
                            uint _64783;
                            uint _64785;
                            uint _64787;
                            uint _64789;
                            if (_2223 ? (_2224 ? (!_2225) : true) : true)
                            {
                                _64779 = _2220;
                                _64781 = _1815;
                                _64783 = 0u;
                                _64785 = _2222;
                                _64787 = _1665;
                                _64789 = 0u;
                            }
                            else
                            {
                                uint _2229 = 12u & _1815;
                                bool _2230 = 12u == _2229;
                                uint _2300;
                                uint _2301;
                                if (_2230)
                                {
                                    uint _2293;
                                    if (1u == (1u & (_1815 >> 5u)))
                                    {
                                        precise float _2234 = 255.0f * _2213;
                                        precise float _2235 = 255.0f * _2215;
                                        bool _2240 = 32767u < ((uint(_2235) << 8u) + uint(_2234));
                                        uint _2267;
                                        if (_2240)
                                        {
                                            uint _2246 = asuint(asfloat(table_lists.Load<uint>((_868 >> 2u) * 4 + 0)));
                                            uint _2247 = min(_2246, NULL_SLOT);
                                            uint _2256 = asuint(asfloat(view_shifts.Load<uint>((min((min(_2246, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                                            uint _2257 = 1504u + _2256;
                                            _2267 = asuint(asfloat(heap_ByteAddressBuffer(_2247).Load<uint>((min(((_2257 < _2256) ? 1504u : _2257), 2147483584u) >> 2u) * 4 + 0)));
                                        }
                                        else
                                        {
                                            _2267 = 0u;
                                        }
                                        uint _64801;
                                        if (_2240)
                                        {
                                            _64801 = _2267;
                                        }
                                        else
                                        {
                                            uint _2272 = asuint(asfloat(table_lists.Load<uint>((_868 >> 2u) * 4 + 0)));
                                            uint _2273 = min(_2272, NULL_SLOT);
                                            uint _2282 = asuint(asfloat(view_shifts.Load<uint>((min((min(_2272, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                                            uint _2283 = 1508u + _2282;
                                            _64801 = asuint(asfloat(heap_ByteAddressBuffer(_2273).Load<uint>((min(((_2283 < _2282) ? 1508u : _2283), 2147483584u) >> 2u) * 4 + 0)));
                                        }
                                        _2293 = _64801;
                                    }
                                    else
                                    {
                                        _2293 = 0u;
                                    }
                                    _2300 = (_2223 && (_2224 && (_2225 && (0.0f < _1664)))) ? (16u | _1815) : _1815;
                                    _2301 = _2293;
                                }
                                else
                                {
                                    _2300 = _2229;
                                    _2301 = 0u;
                                }
                                uint _2389;
                                uint _2390;
                                uint _2391;
                                uint _2392;
                                if (_2230)
                                {
                                    _2389 = _2300;
                                    _2390 = _2222;
                                    _2391 = _1665;
                                    _2392 = _2301;
                                }
                                else
                                {
                                    uint _2302 = 10u & _1815;
                                    bool _2303 = 10u == _2302;
                                    uint _2304 = 16u | _1815;
                                    bool _2306 = 0.0f < _1664;
                                    uint _64791;
                                    uint _64792;
                                    uint _64793;
                                    if (_2303)
                                    {
                                        _64791 = _2303 ? ((_2223 && (_2224 && (_2225 && (_2303 && _2306)))) ? (_2303 ? _2304 : _2302) : _1815) : _2302;
                                        _64792 = _2222;
                                        _64793 = _1665;
                                    }
                                    else
                                    {
                                        uint _2313 = 32832u & _1815;
                                        uint _2383;
                                        uint _2384;
                                        uint _2385;
                                        if (32832u != _2313)
                                        {
                                            uint _2315 = 4096u & _1815;
                                            bool _2316 = 0u == _2315;
                                            uint _2358;
                                            uint _2359;
                                            uint _2360;
                                            if (_2316)
                                            {
                                                uint _2317 = 16u & _1815;
                                                bool _2318 = 0u == _2317;
                                                uint _2333;
                                                uint _2334;
                                                uint _2335;
                                                uint _2336;
                                                if (_2318)
                                                {
                                                    uint _2319 = 16897u & _1815;
                                                    bool _2321 = 0u == _2319;
                                                    uint _2323 = _2321 ? _2304 : _1755;
                                                    bool _2328 = _2223 && (_2224 && (_2225 && (_2321 && ((0u != _1815) && _2306))));
                                                    _2333 = _2321 ? (_2328 ? _1665 : 0u) : 0u;
                                                    _2334 = _2321 ? (_2328 ? _2323 : _1815) : _1815;
                                                    _2335 = _2319;
                                                    _2336 = _2323;
                                                }
                                                else
                                                {
                                                    _2333 = _2317;
                                                    _2334 = _2313;
                                                    _2335 = _2222;
                                                    _2336 = _1755;
                                                }
                                                uint _64798;
                                                uint _64799;
                                                uint _64800;
                                                if (_2318)
                                                {
                                                    _64798 = _2333;
                                                    _64799 = _2334;
                                                    _64800 = _2335;
                                                }
                                                else
                                                {
                                                    bool _2337 = 27u == _2336;
                                                    precise float _2338 = 255.0f * _1664;
                                                    precise float _2352 = 0.066666670143604278564453125f * asfloat(_2337 ? asuint(float((_2337 ? (((_2337 ? uint(asfloat(_2337 ? asuint(_2338) : _2333)) : _2333) >> 4u) & 15u) : _2333) & 255u)) : _2333);
                                                    _64798 = _2337 ? asuint(_2352) : _1665;
                                                    _64799 = _1815;
                                                    _64800 = _2335;
                                                }
                                                _2358 = _64798;
                                                _2359 = _64799;
                                                _2360 = _64800;
                                            }
                                            else
                                            {
                                                _2358 = _2315;
                                                _2359 = _2313;
                                                _2360 = _2222;
                                            }
                                            uint _64795;
                                            uint _64796;
                                            uint _64797;
                                            if (_2316)
                                            {
                                                _64795 = _2358;
                                                _64796 = _2359;
                                                _64797 = _2360;
                                            }
                                            else
                                            {
                                                bool _2363 = 131088u == (131088u & _1815);
                                                precise float _2364 = 255.0f * _1664;
                                                precise float _2378 = 0.066666670143604278564453125f * asfloat(_2363 ? asuint(float((_2363 ? (((_2363 ? uint(asfloat(_2363 ? asuint(_2364) : 0u)) : 0u) >> 4u) & 15u) : 0u) & 255u)) : 0u);
                                                _64795 = _2363 ? asuint(_2378) : 0u;
                                                _64796 = _1815;
                                                _64797 = _2360;
                                            }
                                            _2383 = _64795;
                                            _2384 = _64796;
                                            _2385 = _64797;
                                        }
                                        else
                                        {
                                            _2383 = 0u;
                                            _2384 = _1815;
                                            _2385 = _2222;
                                        }
                                        _64791 = _2384;
                                        _64792 = _2385;
                                        _64793 = _2383;
                                    }
                                    _2389 = _64791;
                                    _2390 = _64792;
                                    _2391 = _64793;
                                    _2392 = 0u;
                                }
                                _64779 = _2389;
                                _64781 = _2389;
                                _64783 = _2391;
                                _64785 = _2390;
                                _64787 = _2391;
                                _64789 = _2392;
                            }
                            _64780 = _64779;
                            _64782 = _64781;
                            _64784 = _64783;
                            _64786 = _64785;
                            _64788 = _64787;
                            _64790 = _64789;
                        }
                        else
                        {
                            _64780 = _2218;
                            _64782 = _1815;
                            _64784 = 0u;
                            _64786 = _1663;
                            _64788 = _1665;
                            _64790 = 0u;
                        }
                        _2399 = _64780;
                        _2400 = _64782;
                        _2401 = _64784;
                        _2402 = _64786;
                        _2403 = _64788;
                        _2404 = _64790;
                    }
                    else
                    {
                        _2399 = asuint(_2184);
                        _2400 = _1815;
                        _2401 = asuint(_1658.y);
                        _2402 = _1663;
                        _2403 = _1665;
                        _2404 = _2206;
                    }
                    uint _64717;
                    uint _64719;
                    uint _64721;
                    uint _64723;
                    uint _64725;
                    uint _64727;
                    uint _64729;
                    uint _64731;
                    uint _64733;
                    uint _64735;
                    uint _64737;
                    if (_2217)
                    {
                        _64717 = _2400;
                        _64719 = _2211;
                        _64721 = _2214;
                        _64723 = _2401;
                        _64725 = _2404;
                        _64727 = _1111;
                        _64729 = _1109;
                        _64731 = _1107;
                        _64733 = 0u;
                        _64735 = 0u;
                        _64737 = 0u;
                    }
                    else
                    {
                        precise float _2418 = _1862 * _383;
                        precise float _2419 = _2418 + _384;
                        uint _2420 = uint(_2419);
                        uint _2428 = (1u << (_2420 & 31u)) & asuint(heap_Buffer_float4(min(asuint(asfloat(table_lists.Load<uint>((min((((_205 + 160u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0))), NULL_SLOT)).Load(min((_2420 >> 5u), 134217727u)).x);
                        uint _2429 = 8192u & _2400;
                        bool _2431 = 0u != _2428;
                        bool _2432 = 0u == _2429;
                        uint _2873;
                        uint _2874;
                        uint _2875;
                        uint _2876;
                        uint _2877;
                        uint _2878;
                        uint _2879;
                        uint _2880;
                        uint _2881;
                        uint _2882;
                        uint _2883;
                        uint _2884;
                        uint _2885;
                        uint _2886;
                        uint _2887;
                        uint _2888;
                        if (_2432)
                        {
                            uint _64750;
                            uint _64751;
                            uint _64753;
                            uint _64754;
                            uint _64755;
                            uint _64756;
                            uint _64757;
                            uint _64758;
                            uint _64759;
                            uint _64760;
                            uint _64761;
                            uint _64762;
                            uint _64763;
                            uint _64764;
                            uint _64765;
                            if (1u == (1u & (_2400 >> 10u)))
                            {
                                uint _2440 = asuint(asfloat(table_lists.Load<uint>((_868 >> 2u) * 4 + 0)));
                                uint _2441 = min(_2440, NULL_SLOT);
                                uint _2450 = asuint(asfloat(view_shifts.Load<uint>((min((min(_2440, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                                precise float _2451 = 255.0f * _2208.y;
                                precise float _2452 = 255.0f * _2210;
                                precise float _2453 = 255.0f * _952;
                                uint _2454 = uint(_2451);
                                uint _2462 = ((_2454 << 8u) & 1792u) | uint(_2452);
                                uint _2465 = 1500u + _2450;
                                uint _2475 = (0u == (8u & _2454)) ? _2214 : 0u;
                                bool _2476 = 2047u != _2462;
                                uint _2678;
                                uint _2679;
                                uint _2680;
                                uint _2681;
                                uint _2682;
                                uint _2683;
                                uint _2684;
                                uint _2685;
                                uint _2686;
                                uint _2687;
                                uint _2688;
                                uint _2689;
                                uint _2690;
                                if (_2476)
                                {
                                    uint _2486 = asuint(asfloat(table_lists.Load<uint>((min((((_205 + 480u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                                    uint _2487 = min(_2486, NULL_SLOT);
                                    uint _2496 = asuint(asfloat(view_shifts.Load<uint>((min((min(_2486, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                                    uint _2497 = _2462 * 32u;
                                    uint _2498 = _2497 + _2496;
                                    uint _2502 = min(((_2498 < _2496) ? _2497 : _2498), 2147483584u) >> 2u;
                                    float3 _2512 = asfloat(uint3(heap_ByteAddressBuffer(_2487).Load<uint>(_2502 * 4 + 0), heap_ByteAddressBuffer(_2487).Load<uint>((_2502 + 1u) * 4 + 0), heap_ByteAddressBuffer(_2487).Load<uint>((_2502 + 2u) * 4 + 0)));
                                    float _2513 = _2512.x;
                                    float _2514 = _2512.y;
                                    float _2515 = _2512.z;
                                    uint _2516 = _2497 + 12u;
                                    uint _2517 = _2516 + _2496;
                                    uint _2521 = min(((_2517 < _2496) ? _2516 : _2517), 2147483584u) >> 2u;
                                    float3 _2531 = asfloat(uint3(heap_ByteAddressBuffer(_2487).Load<uint>(_2521 * 4 + 0), heap_ByteAddressBuffer(_2487).Load<uint>((_2521 + 1u) * 4 + 0), heap_ByteAddressBuffer(_2487).Load<uint>((_2521 + 2u) * 4 + 0)));
                                    float _2532 = _2531.x;
                                    uint _2533 = asuint(_2532);
                                    float _2534 = _2531.y;
                                    uint _2535 = asuint(_2534);
                                    float _2536 = _2531.z;
                                    uint _2537 = asuint(_2536);
                                    precise float _2538 = _2514 * _2534;
                                    precise float _2539 = _2513 * _2532;
                                    precise float _2540 = _2539 + _2538;
                                    precise float _2541 = _2515 * _2536;
                                    precise float _2542 = _2541 + _2540;
                                    precise float _2543 = (-0.0f) - _2534;
                                    precise float _2544 = _2543 * _2542;
                                    precise float _2545 = _2544 + _2514;
                                    precise float _2546 = (-0.0f) - _2532;
                                    precise float _2547 = _2546 * _2542;
                                    precise float _2548 = _2547 + _2513;
                                    precise float _2549 = (-0.0f) - _2536;
                                    precise float _2550 = _2549 * _2542;
                                    precise float _2551 = _2550 + _2515;
                                    precise float _2552 = _2545 * _2545;
                                    precise float _2553 = _2548 * _2548;
                                    precise float _2554 = _2553 + _2552;
                                    precise float _2555 = _2551 * _2551;
                                    precise float _2556 = _2555 + _2554;
                                    float _2557 = rsqrt(_2556);
                                    precise float _2558 = _2545 * _2557;
                                    uint _2559 = asuint(_2558);
                                    precise float _2560 = _2551 * _2557;
                                    uint _2561 = asuint(_2560);
                                    precise float _2562 = _2513 * _2536;
                                    precise float _2563 = _2548 * _2557;
                                    uint _2564 = asuint(_2563);
                                    precise float _2565 = _2515 * _2534;
                                    precise float _2566 = (-0.0f) - _2562;
                                    precise float _2567 = _2515 * _2532;
                                    precise float _2568 = _2567 + _2566;
                                    precise float _2569 = (-0.0f) - _2565;
                                    precise float _2570 = _2514 * _2536;
                                    precise float _2571 = _2570 + _2569;
                                    precise float _2573 = _2514 * _2532;
                                    precise float _2574 = _2568 * _2568;
                                    precise float _2575 = (-0.0f) - _2573;
                                    precise float _2576 = _2513 * _2534;
                                    precise float _2577 = _2576 + _2575;
                                    precise float _2578 = _2571 * _2571;
                                    precise float _2579 = _2578 + _2574;
                                    precise float _2580 = _2577 * _2577;
                                    precise float _2581 = _2580 + _2579;
                                    float _2582 = rsqrt(_2581);
                                    precise float _2583 = _2582 * _2571;
                                    uint _2584 = asuint(_2583);
                                    precise float _2585 = _2582 * _2568;
                                    uint _2586 = asuint(_2585);
                                    precise float _2587 = _2582 * _2577;
                                    uint _2588 = asuint(_2587);
                                    uint _64766;
                                    uint _64767;
                                    uint _64768;
                                    uint _64769;
                                    uint _64770;
                                    uint _64771;
                                    uint _64772;
                                    uint _64773;
                                    uint _64774;
                                    uint _64775;
                                    uint _64776;
                                    uint _64777;
                                    uint _64778;
                                    if (1.0f > _2213)
                                    {
                                        precise float _2590 = 1.0f - _2213;
                                        uint _2600 = asuint(asfloat(table_lists.Load<uint>((min((((_205 + 2112u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                                        bool _2602 = (_2600 >> 31u) != 0u;
                                        uint _2606 = min((_2602 ? HEAP_VIEW_SLOT : _2600), NULL_SLOT);
                                        uint _2610 = min(((_2602 ? (_2600 << 4u) : 0u) + 48u), 2147483584u) >> 2u;
                                        float4 _2618 = asfloat(uint4(_917, _917, heap_ByteAddressBuffer(_2606).Load<uint>((_2610 + 2u) * 4 + 0), heap_ByteAddressBuffer(_2606).Load<uint>((_2610 + 3u) * 4 + 0)));
                                        float _2619 = _2618.z;
                                        float _2620 = _2618.w;
                                        precise float _2635 = _2620 * asfloat(_2401);
                                        precise float _2637 = _2620 * asfloat(_2402);
                                        float4 _2640 = heap_Texture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((min((((_205 + 704u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0))), NULL_SLOT)).SampleLevel(_63, float2(_2635, _2637), 0.0f);
                                        precise float _2644 = _2640.y * 2.0f;
                                        precise float _2645 = _2644 + (-1.0f);
                                        precise float _2646 = _2640.x * 2.0f;
                                        precise float _2647 = _2646 + (-1.0f);
                                        precise float _2648 = _2619 * _2645;
                                        precise float _2649 = _2619 * _2647;
                                        precise float _2650 = _2585 * _2648;
                                        precise float _2651 = _2583 * _2648;
                                        precise float _2652 = _2587 * _2648;
                                        precise float _2653 = _2558 * _2649;
                                        precise float _2654 = _2653 + _2650;
                                        precise float _2655 = _2563 * _2649;
                                        precise float _2656 = _2655 + _2651;
                                        precise float _2657 = _2560 * _2649;
                                        precise float _2658 = _2657 + _2652;
                                        precise float _2659 = _2590 * _2654;
                                        precise float _2660 = _2659 + _1108;
                                        precise float _2661 = _2590 * _2656;
                                        precise float _2662 = _2661 + _1110;
                                        precise float _2663 = _2590 * _2658;
                                        precise float _2664 = _2663 + _1106;
                                        precise float _2665 = _2660 * _2660;
                                        precise float _2666 = _2662 * _2662;
                                        precise float _2667 = _2666 + _2665;
                                        precise float _2668 = _2664 * _2664;
                                        precise float _2669 = _2668 + _2667;
                                        float _2670 = rsqrt(_2669);
                                        precise float _2672 = _2670 * _2660;
                                        precise float _2674 = _2670 * _2662;
                                        precise float _2676 = _2670 * _2664;
                                        _64766 = _2564;
                                        _64767 = _2561;
                                        _64768 = _2533;
                                        _64769 = _2535;
                                        _64770 = _2537;
                                        _64771 = asuint(_2674);
                                        _64772 = asuint(_2672);
                                        _64773 = asuint(_2676);
                                        _64774 = _2559;
                                        _64775 = _2584;
                                        _64776 = _2588;
                                        _64777 = _2586;
                                        _64778 = asuint(_2670);
                                    }
                                    else
                                    {
                                        _64766 = _2564;
                                        _64767 = _2561;
                                        _64768 = _2533;
                                        _64769 = _2535;
                                        _64770 = _2537;
                                        _64771 = _1111;
                                        _64772 = _1109;
                                        _64773 = _1107;
                                        _64774 = _2559;
                                        _64775 = _2584;
                                        _64776 = _2588;
                                        _64777 = _2586;
                                        _64778 = asuint(_2571);
                                    }
                                    _2678 = _64766;
                                    _2679 = _64767;
                                    _2680 = _64768;
                                    _2681 = _64769;
                                    _2682 = _64770;
                                    _2683 = _64771;
                                    _2684 = _64772;
                                    _2685 = _64773;
                                    _2686 = _64774;
                                    _2687 = _64775;
                                    _2688 = _64776;
                                    _2689 = _64777;
                                    _2690 = _64778;
                                }
                                else
                                {
                                    _2678 = 1065353216u;
                                    _2679 = 0u;
                                    _2680 = 0u;
                                    _2681 = 0u;
                                    _2682 = 1065353216u;
                                    _2683 = _1111;
                                    _2684 = _1109;
                                    _2685 = _1107;
                                    _2686 = 0u;
                                    _2687 = 0u;
                                    _2688 = 0u;
                                    _2689 = 1065353216u;
                                    _2690 = 0u;
                                }
                                float _2691 = asfloat(_2684);
                                precise float _2692 = _2182 - _2691;
                                float _2694 = asfloat(_2683);
                                precise float _2695 = asfloat(_2399) - _2694;
                                float _2696 = asfloat(_2685);
                                precise float _2697 = _2186 - _2696;
                                float _2698 = asfloat(_2475);
                                precise float _2701 = _2161 * _2692;
                                precise float _2702 = _2701 + _2691;
                                precise float _2703 = _2161 * _2695;
                                precise float _2704 = _2703 + _2694;
                                precise float _2705 = _2161 * _2697;
                                precise float _2706 = _2705 + _2696;
                                precise float _2707 = _2702 * _2702;
                                precise float _2708 = _2704 * _2704;
                                precise float _2709 = _2708 + _2707;
                                precise float _2710 = _2706 * _2706;
                                precise float _2711 = _2710 + _2709;
                                float _2712 = rsqrt(_2711);
                                precise float _2713 = _2704 * _2712;
                                precise float _2715 = _2702 * _2712;
                                precise float _2717 = _2706 * _2712;
                                uint _2853;
                                uint _2854;
                                uint _2855;
                                uint _2856;
                                uint _2857;
                                if ((0.01960784383118152618408203125f < _2698) ? (!_2476) : true)
                                {
                                    _2853 = _2475;
                                    _2854 = 1u | _2400;
                                    _2855 = _1111;
                                    _2856 = _1109;
                                    _2857 = _1107;
                                }
                                else
                                {
                                    precise float _2723 = asfloat(_2402) * 2.0f;
                                    precise float _2724 = _2723 + (-1.0f);
                                    precise float _2726 = asfloat(_2401) * 2.0f;
                                    precise float _2727 = _2726 + (-1.0f);
                                    precise float _2729 = _2724 * asfloat(_2689);
                                    precise float _2730 = _2724 * _2724;
                                    precise float _2732 = _2724 * asfloat(_2687);
                                    precise float _2734 = _2724 * asfloat(_2688);
                                    precise float _2736 = _2727 * asfloat(_2686);
                                    precise float _2737 = _2736 + _2729;
                                    precise float _2738 = _2727 * _2727;
                                    precise float _2739 = _2738 + _2730;
                                    precise float _2741 = _2727 * asfloat(_2678);
                                    precise float _2742 = _2741 + _2732;
                                    precise float _2744 = _2727 * asfloat(_2679);
                                    precise float _2745 = _2744 + _2734;
                                    precise float _2746 = _2737 * _2737;
                                    uint _2756 = asuint(asfloat(table_lists.Load<uint>((min((((_205 + 2112u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                                    bool _2758 = (_2756 >> 31u) != 0u;
                                    uint _2762 = min((_2758 ? HEAP_VIEW_SLOT : _2756), NULL_SLOT);
                                    uint _2766 = min(((_2758 ? (_2756 << 4u) : 0u) + 80u), 2147483584u) >> 2u;
                                    float3 _2776 = asfloat(uint3(heap_ByteAddressBuffer(_2762).Load<uint>(_2766 * 4 + 0), heap_ByteAddressBuffer(_2762).Load<uint>((_2766 + 1u) * 4 + 0), heap_ByteAddressBuffer(_2762).Load<uint>((_2766 + 2u) * 4 + 0)));
                                    float _2778 = _2776.y;
                                    precise float _2780 = _2742 * _2742;
                                    precise float _2781 = _2780 + _2746;
                                    precise float _2782 = _2745 * _2745;
                                    precise float _2783 = _2782 + _2781;
                                    precise float _2784 = sqrt(_2739) * _2776.x;
                                    precise float _2788 = (-0.0f) - rsqrt(_2783);
                                    float _2789 = asfloat(_2681);
                                    precise float _2790 = (-0.0f) - _2789;
                                    precise float _2791 = _2737 * _2788;
                                    precise float _2792 = _2791 + _2790;
                                    float _2793 = asfloat(_2680);
                                    precise float _2794 = (-0.0f) - _2793;
                                    precise float _2795 = _2742 * _2788;
                                    precise float _2796 = _2795 + _2794;
                                    float _2797 = asfloat(_2682);
                                    precise float _2798 = (-0.0f) - _2797;
                                    precise float _2799 = _2745 * _2788;
                                    precise float _2800 = _2799 + _2798;
                                    precise float _2801 = _2776.z * log2(clamp(_2784, 0.0f, 1.0f));
                                    precise float _2802 = _2778 * _2792;
                                    precise float _2803 = _2802 + _2789;
                                    precise float _2804 = _2778 * _2796;
                                    precise float _2805 = _2804 + _2793;
                                    precise float _2806 = _2778 * _2800;
                                    precise float _2807 = _2806 + _2797;
                                    float _2808 = exp2(_2801);
                                    precise float _2809 = _2789 - _2803;
                                    precise float _2810 = _2793 - _2805;
                                    precise float _2811 = _2809 * _2808;
                                    precise float _2812 = _2811 + _2803;
                                    precise float _2813 = _2797 - _2807;
                                    precise float _2814 = _2810 * _2808;
                                    precise float _2815 = _2814 + _2805;
                                    precise float _2816 = _2812 * _2812;
                                    precise float _2817 = _2813 * _2808;
                                    precise float _2818 = _2817 + _2807;
                                    precise float _2819 = _2815 * _2815;
                                    precise float _2820 = _2819 + _2816;
                                    precise float _2821 = _2818 * _2818;
                                    precise float _2822 = _2821 + _2820;
                                    float _2823 = rsqrt(_2822);
                                    precise float _2824 = (-0.0f) - _1108;
                                    precise float _2825 = _2812 * _2823;
                                    precise float _2826 = _2825 + _2824;
                                    precise float _2827 = (-0.0f) - _1110;
                                    precise float _2828 = _2815 * _2823;
                                    precise float _2829 = _2828 + _2827;
                                    precise float _2830 = _2818 * _2823;
                                    precise float _2831 = _2830 + _1127;
                                    precise float _2832 = _2698 * _2826;
                                    precise float _2833 = _2832 + _1108;
                                    precise float _2834 = _2698 * _2829;
                                    precise float _2835 = _2834 + _1110;
                                    precise float _2836 = _2698 * _2831;
                                    precise float _2837 = _2836 + _1106;
                                    precise float _2838 = _2833 * _2833;
                                    precise float _2839 = _2835 * _2835;
                                    precise float _2840 = _2839 + _2838;
                                    precise float _2841 = _2837 * _2837;
                                    precise float _2842 = _2841 + _2840;
                                    float _2843 = rsqrt(_2842);
                                    precise float _2847 = _2843 * _2835;
                                    precise float _2849 = _2843 * _2833;
                                    precise float _2851 = _2843 * _2837;
                                    _2853 = asuint(_2843);
                                    _2854 = 2053u | _2400;
                                    _2855 = asuint(_2847);
                                    _2856 = asuint(_2849);
                                    _2857 = asuint(_2851);
                                }
                                _64750 = asuint(_2713);
                                _64751 = _2854;
                                _64753 = _2853;
                                _64754 = _2854;
                                _64755 = (uint(_2453) >> 6u) & 1u;
                                _64756 = _2162;
                                _64757 = asuint(asfloat(heap_ByteAddressBuffer(_2441).Load<uint>((min(((_2465 < _2450) ? 1500u : _2465), 2147483584u) >> 2u) * 4 + 0)));
                                _64758 = asuint(_2715);
                                _64759 = asuint(_2717);
                                _64760 = _2855;
                                _64761 = _2856;
                                _64762 = _2857;
                                _64763 = _2688;
                                _64764 = _2689;
                                _64765 = _2690;
                            }
                            else
                            {
                                _64750 = _2399;
                                _64751 = _2400;
                                _64753 = _953;
                                _64754 = _2214;
                                _64755 = 0u;
                                _64756 = 0u;
                                _64757 = 0u;
                                _64758 = _2183;
                                _64759 = _2187;
                                _64760 = _1111;
                                _64761 = _1109;
                                _64762 = _1107;
                                _64763 = 0u;
                                _64764 = 0u;
                                _64765 = 0u;
                            }
                            _2873 = _64750;
                            _2874 = _64751;
                            _2875 = 0u;
                            _2876 = _64753;
                            _2877 = _64754;
                            _2878 = _64755;
                            _2879 = _64756;
                            _2880 = _64757;
                            _2881 = _64758;
                            _2882 = _64759;
                            _2883 = _64760;
                            _2884 = _64761;
                            _2885 = _64762;
                            _2886 = _64763;
                            _2887 = _64764;
                            _2888 = _64765;
                        }
                        else
                        {
                            _2873 = _2399;
                            _2874 = _2400;
                            _2875 = _2401;
                            _2876 = _953;
                            _2877 = _2214;
                            _2878 = _2429;
                            _2879 = _2403;
                            _2880 = _2404;
                            _2881 = _2183;
                            _2882 = _2187;
                            _2883 = _1111;
                            _2884 = _1109;
                            _2885 = _1107;
                            _2886 = 0u;
                            _2887 = 0u;
                            _2888 = 0u;
                        }
                        uint _2938;
                        uint _2939;
                        uint _2940;
                        uint _2941;
                        uint _2942;
                        uint _2943;
                        uint _2944;
                        uint _2945;
                        uint _2946;
                        uint _2947;
                        uint _2948;
                        uint _2949;
                        if (_2432)
                        {
                            _2938 = _2873;
                            _2939 = _2874;
                            _2940 = _2875;
                            _2941 = _2211;
                            _2942 = _2878;
                            _2943 = _2879;
                            _2944 = _2880;
                            _2945 = _2881;
                            _2946 = _2882;
                            _2947 = _2883;
                            _2948 = _2884;
                            _2949 = _2885;
                        }
                        else
                        {
                            precise float _2889 = 255.0f * _2210;
                            uint _2890 = 16u | _2874;
                            uint _2891 = uint(_2889);
                            uint _2893 = 127u & _2891;
                            uint _2895 = (_2891 & 128u) | _2428;
                            bool _2896 = 0u != _2895;
                            precise float _2898 = 255.0f * asfloat(_2876);
                            uint _2906 = _2896 ? (((_2896 ? uint(asfloat(_2896 ? asuint(_2898) : _2895)) : _2895) >> 6u) & 1u) : 0u;
                            uint _64738;
                            uint _64739;
                            uint _64740;
                            uint _64741;
                            uint _64742;
                            uint _64743;
                            uint _64744;
                            uint _64745;
                            uint _64746;
                            uint _64747;
                            uint _64748;
                            uint _64749;
                            if (_2431)
                            {
                                precise float _2908 = asfloat(_2881) - _1108;
                                precise float _2910 = asfloat(_2873) - _1110;
                                precise float _2912 = asfloat(_2882) - _1106;
                                float _2913 = asfloat(_2431 ? _2162 : 0u);
                                precise float _2914 = _2908 * _2913;
                                precise float _2915 = _2914 + _1108;
                                precise float _2916 = _2910 * _2913;
                                precise float _2917 = _2916 + _1110;
                                precise float _2918 = _2912 * _2913;
                                precise float _2919 = _2918 + _1106;
                                precise float _2920 = _2915 * _2915;
                                precise float _2921 = _2917 * _2917;
                                precise float _2922 = _2921 + _2920;
                                precise float _2923 = _2919 * _2919;
                                precise float _2924 = _2923 + _2922;
                                float _2926 = rsqrt(_2924);
                                precise float _2927 = _2917 * _2926;
                                precise float _2929 = _2915 * _2926;
                                precise float _2931 = _2919 * _2926;
                                _64738 = asuint(_2927);
                                _64739 = _2890;
                                _64740 = _2216;
                                _64741 = asuint(_2924);
                                _64742 = _2906;
                                _64743 = _2162;
                                _64744 = _2893;
                                _64745 = asuint(_2929);
                                _64746 = asuint(_2931);
                                _64747 = _1111;
                                _64748 = _1109;
                                _64749 = _1107;
                            }
                            else
                            {
                                _64738 = _2873;
                                _64739 = _2890;
                                _64740 = _2216;
                                _64741 = _2211;
                                _64742 = _2906;
                                _64743 = 0u;
                                _64744 = _2893;
                                _64745 = _2881;
                                _64746 = _2882;
                                _64747 = _1111;
                                _64748 = _1109;
                                _64749 = _1107;
                            }
                            _2938 = _64738;
                            _2939 = _64739;
                            _2940 = _64740;
                            _2941 = _64741;
                            _2942 = _64742;
                            _2943 = _64743;
                            _2944 = _64744;
                            _2945 = _64745;
                            _2946 = _64746;
                            _2947 = _64747;
                            _2948 = _64748;
                            _2949 = _64749;
                        }
                        uint _64716;
                        uint _64718;
                        uint _64720;
                        uint _64722;
                        uint _64724;
                        uint _64726;
                        uint _64728;
                        uint _64730;
                        uint _64732;
                        uint _64734;
                        uint _64736;
                        if ((0u != _2942) ? (!(0u != ((_2939 & 1024u) | _2428))) : true)
                        {
                            _64716 = _2939;
                            _64718 = _2941;
                            _64720 = _2877;
                            _64722 = _2940;
                            _64724 = _2944;
                            _64726 = _2947;
                            _64728 = _2948;
                            _64730 = _2949;
                            _64732 = _2886;
                            _64734 = _2887;
                            _64736 = _2888;
                        }
                        else
                        {
                            float _2958 = asfloat(_2948);
                            precise float _2959 = asfloat(_2945) - _2958;
                            float _2961 = asfloat(_2947);
                            precise float _2962 = asfloat(_2938) - _2961;
                            float _2964 = asfloat(_2949);
                            precise float _2965 = asfloat(_2946) - _2964;
                            float _2967 = asfloat(_2943);
                            precise float _2968 = _2959 * _2967;
                            precise float _2969 = _2968 + _2958;
                            precise float _2970 = _2962 * _2967;
                            precise float _2971 = _2970 + _2961;
                            precise float _2972 = _2965 * _2967;
                            precise float _2973 = _2972 + _2964;
                            precise float _2974 = _2969 * _2969;
                            precise float _2975 = _2971 * _2971;
                            precise float _2976 = _2975 + _2974;
                            precise float _2977 = _2973 * _2973;
                            precise float _2978 = _2977 + _2976;
                            float _2979 = rsqrt(_2978);
                            precise float _2980 = _2971 * _2979;
                            precise float _2982 = _2969 * _2979;
                            precise float _2984 = _2973 * _2979;
                            _64716 = _2939;
                            _64718 = asuint(_2965);
                            _64720 = _2877;
                            _64722 = _2940;
                            _64724 = _2944;
                            _64726 = asuint(_2980);
                            _64728 = asuint(_2982);
                            _64730 = asuint(_2984);
                            _64732 = _2886;
                            _64734 = _2887;
                            _64736 = _2888;
                        }
                        _64717 = _64716;
                        _64719 = _64718;
                        _64721 = _64720;
                        _64723 = _64722;
                        _64725 = _64724;
                        _64727 = _64726;
                        _64729 = _64728;
                        _64731 = _64730;
                        _64733 = _64732;
                        _64735 = _64734;
                        _64737 = _64736;
                    }
                    _2997 = _64717;
                    _2998 = _64719;
                    _2999 = _64721;
                    _3000 = _64723;
                    _3001 = _64725;
                    _3002 = _64727;
                    _3003 = _64729;
                    _3004 = _64731;
                    _3005 = _64733;
                    _3006 = _64735;
                    _3007 = _64737;
                }
                else
                {
                    _2997 = _1815;
                    _2998 = asuint(_2141);
                    _2999 = asuint(_2169);
                    _3000 = _1665;
                    _3001 = 0u;
                    _3002 = _1111;
                    _3003 = _1109;
                    _3004 = _1107;
                    _3005 = 0u;
                    _3006 = 0u;
                    _3007 = 0u;
                }
                precise float _3008 = _1424.x - _1426;
                precise float _3009 = _1431 * _3008;
                precise float _3010 = _3009 + _1426;
                uint _3043;
                if (_1444)
                {
                    uint _3016 = asuint(asfloat(table_lists.Load<uint>((_397 >> 2u) * 4 + 0)));
                    bool _3018 = (_3016 >> 31u) != 0u;
                    uint _3022 = min((_3018 ? HEAP_VIEW_SLOT : _3016), NULL_SLOT);
                    uint _3026 = min(((_3018 ? (_3016 << 4u) : 0u) + 192u), 2147483584u) >> 2u;
                    float2 _3033 = asfloat(uint2(heap_ByteAddressBuffer(_3022).Load<uint>(_3026 * 4 + 0), heap_ByteAddressBuffer(_3022).Load<uint>((_3026 + 1u) * 4 + 0)));
                    float _3035 = _3033.y;
                    precise float _3036 = _3033.x - _3035;
                    precise float _3037 = _1431 * _3036;
                    precise float _3038 = _3037 + _3035;
                    precise float _3039 = _3038 - _3010;
                    precise float _3040 = _1443 * _3039;
                    precise float _3041 = _3040 + _3010;
                    _3043 = asuint(_3041);
                }
                else
                {
                    _3043 = asuint(_3010);
                }
                precise float _3044 = _1744 * _1108;
                float _3045 = asfloat(_3000);
                precise float _3047 = _1740 * _1110;
                precise float _3048 = _3047 + _3044;
                precise float _3049 = _1753 * _1106;
                precise float _3050 = _3049 + _3048;
                uint _15327;
                uint _15328;
                uint _15329;
                uint _15330;
                uint _15331;
                uint _15332;
                uint _15333;
                uint _15334;
                uint _15335;
                uint _15336;
                bool _62001;
                bool _64842;
                if (countbits(WaveActiveBallot((0.0f == _3045) ? (!(0.0f >= _3050)) : true).x) != 0u)
                {
                    precise float _3067 = _2188 * asfloat(_3003);
                    bool _3070 = 0.0f < _3045;
                    precise float _3072 = _2190 * asfloat(_3002);
                    precise float _3073 = _3072 + _3067;
                    precise float _3075 = 0.5f * _1036;
                    precise float _3077 = _2191 * asfloat(_3004);
                    precise float _3078 = _3077 + _3073;
                    precise float _3079 = 0.004999999888241291046142578125f * _3075;
                    precise float _3081 = _3079 + 0.0f;
                    precise float _3083 = _3078 * _3078;
                    uint _3087 = asuint(heap_Texture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((_272 >> 2u) * 4 + 0))), NULL_SLOT)).Load(int3(uint2(_351, _352), 0u)).y);
                    precise float _3088 = (-0.0f) - _3083;
                    precise float _3089 = _3088 * _3083;
                    precise float _3090 = _3089 + 1.0f;
                    uint _3096 = asuint(asfloat(table_lists.Load<uint>((_1674 >> 2u) * 4 + 0)));
                    bool _3098 = (_3096 >> 31u) != 0u;
                    uint _3102 = min((_3098 ? HEAP_VIEW_SLOT : _3096), NULL_SLOT);
                    uint _3106 = min(((_3098 ? (_3096 << 4u) : 0u) + 256u), 2147483584u) >> 2u;
                    float2 _3113 = asfloat(uint2(heap_ByteAddressBuffer(_3102).Load<uint>(_3106 * 4 + 0), heap_ByteAddressBuffer(_3102).Load<uint>((_3106 + 1u) * 4 + 0)));
                    float _3114 = _3113.x;
                    uint _3116 = 7u & _3087;
                    bool _3118 = 5u != _3116;
                    bool _3124 = 1u == (3u & _3087);
                    float _3125 = asfloat((_3070 && ((0u == (3104u & _2997)) && _3118)) ? 1000593162u : 981668463u);
                    precise float _3126 = _1559 * _3125;
                    precise float _3127 = _3126 + _3125;
                    uint _3128 = _3124 ? 0u : asuint(_3081);
                    precise float _3129 = clamp(_3090, 0.0f, 1.0f) * _3127;
                    uint _3130 = asuint(_3129);
                    float _3138 = (((_3130 | _3128) & 2147483647u) == 0u) ? asfloat(_3130 & _3128) : max(_3129, asfloat(_3128));
                    uint _3139 = _1444 ? 16u : 32u;
                    precise float _3140 = _1110 * _3138;
                    precise float _3141 = _3140 + _1100;
                    uint _3142 = asuint(_3141);
                    precise float _3143 = _1108 * _3138;
                    precise float _3144 = _3143 + _1038;
                    uint _3145 = asuint(_3144);
                    precise float _3146 = _1106 * _3138;
                    precise float _3147 = _3146 + _1105;
                    uint _3148 = asuint(_3147);
                    uint _3265;
                    if (_3114 <= _1036)
                    {
                        uint _3154 = asuint(asfloat(table_lists.Load<uint>((_868 >> 2u) * 4 + 0)));
                        uint _3155 = min(_3154, NULL_SLOT);
                        uint _3164 = asuint(asfloat(view_shifts.Load<uint>((min((min(_3154, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                        uint _3165 = 1532u + _3164;
                        uint _3175 = 1536u + _3164;
                        uint _3185 = 1520u + _3164;
                        precise float _3199 = 0.3333333432674407958984375f * float(asuint(asfloat(heap_ByteAddressBuffer(_3155).Load<uint>((min(((_3175 < _3164) ? 1536u : _3175), 2147483584u) >> 2u) * 4 + 0))) + _352);
                        precise float _3201 = 0.3333333432674407958984375f * float(asuint(asfloat(heap_ByteAddressBuffer(_3155).Load<uint>((min(((_3165 < _3164) ? 1532u : _3165), 2147483584u) >> 2u) * 4 + 0))) + _351);
                        float _3202 = frac(_3199);
                        float _3204 = (_3202 >= 1.0f) ? 0.999999940395355224609375f : _3202;
                        precise float _3206 = (-0.0f) - _3199;
                        precise float _3208 = (-0.0f) - _3204;
                        float _3210 = frac(_3201);
                        float _3212 = (_3210 >= 1.0f) ? 0.999999940395355224609375f : _3210;
                        precise float _3213 = (-0.0f) - _3201;
                        precise float _3215 = 3.0f * ((_3199 >= _3206) ? _3204 : _3208);
                        precise float _3217 = (-0.0f) - _3212;
                        precise float _3219 = 3.0f * _3215;
                        precise float _3220 = 3.0f * ((_3201 >= _3213) ? _3212 : _3217);
                        precise float _3221 = _3220 + _3219;
                        uint _3223 = asuint(asfloat(heap_ByteAddressBuffer(_3155).Load<uint>((min(((_3185 < _3164) ? 1520u : _3185), 2147483584u) >> 2u) * 4 + 0))) + uint(int(_3221));
                        uint _3231 = uint((954437177ull * uint64_t(_3223)) >> 32ull) >> 1u;
                        uint _3234 = _3223 - ((_3231 << 3u) + _3231);
                        bool _3235 = 0u != _3234;
                        precise float _3252 = 0.100000001490116119384765625f * asfloat(_3235 ? asuint(float((_3235 ? ((407331666u >> ((_3235 ? (28u & (_3235 ? ((_3234 << 2u) + 28u) : 1063675494u)) : 1063675494u) & 31u)) & 15u) : 1063675494u) & 255u)) : 1063675494u);
                        precise float _3256 = _3113.y - _3114;
                        precise float _3257 = _1036 - _3114;
                        precise float _3258 = 1.0f / _3256;
                        precise float _3259 = _3257 * _3258;
                        _3265 = ((asfloat(_3235 ? asuint(_3252) : 1063675494u) > clamp(_3259, 0.0f, 1.0f)) ? 0u : 128u) | _3139;
                    }
                    else
                    {
                        _3265 = _3139;
                    }
                    bool _3266 = 0.0f > _3050;
                    uint _3415;
                    uint _3416;
                    uint _3417;
                    if (_3070 ? (_3118 ? (!_3266) : true) : true)
                    {
                        _3415 = _3142;
                        _3416 = _3145;
                        _3417 = _3148;
                    }
                    else
                    {
                        uint _3340;
                        if (0u == _3116)
                        {
                            uint _3280 = asuint(asfloat(table_lists.Load<uint>((min((((_205 + 608u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                            uint _3281 = min(_3280, NULL_SLOT);
                            uint _3290 = asuint(asfloat(view_shifts.Load<uint>((min((min(_3280, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                            uint _3292 = (((uint(_1633) << 8u) | uint(_1634)) * 48u) + 12u;
                            uint _3293 = _3292 + _3290;
                            uint _3310 = asuint(asfloat(table_lists.Load<uint>((min((((_205 + 96u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                            uint _3311 = min(_3310, NULL_SLOT);
                            uint _3320 = asuint(asfloat(view_shifts.Load<uint>((min((min(_3310, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                            uint _3323 = ((asuint(asfloat(heap_ByteAddressBuffer(_3281).Load<uint>((min(((_3293 < _3290) ? _3292 : _3293), 2147483584u) >> 2u) * 4 + 0))) >> 16u) * 32u) + 24u;
                            uint _3324 = _3323 + _3320;
                            _3340 = (_3070 && (_3118 && (_3266 && (1u == (1u & (asuint(asfloat(heap_ByteAddressBuffer(_3311).Load<uint>((min(((_3324 < _3320) ? _3323 : _3324), 2147483584u) >> 2u) * 4 + 0))) >> 20u)))))) ? 4294967295u : 0u;
                        }
                        else
                        {
                            _3340 = 0u;
                        }
                        uint _64713;
                        uint _64714;
                        uint _64715;
                        if (4294967295u == _3340)
                        {
                            _64713 = _3142;
                            _64714 = _3145;
                            _64715 = _3148;
                        }
                        else
                        {
                            uint _3402;
                            if (0u != _3001)
                            {
                                uint _3355 = asuint(asfloat(table_lists.Load<uint>((min((((_205 + 640u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                                uint _3356 = min(_3355, NULL_SLOT);
                                uint _3365 = asuint(asfloat(view_shifts.Load<uint>((min((min(_3355, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                                precise float _3366 = 1.0f - _3045;
                                uint _3368 = _3001 * 48u;
                                uint _3369 = _3368 + 36u;
                                uint _3370 = _3369 + _3365;
                                uint _3378 = _3368 + 40u;
                                uint _3379 = _3378 + _3365;
                                float _3386 = asfloat(heap_ByteAddressBuffer(_3356).Load<uint>((min(((_3379 < _3365) ? _3378 : _3379), 2147483584u) >> 2u) * 4 + 0));
                                uint _3387 = _3368 + 44u;
                                uint _3388 = _3387 + _3365;
                                precise float _3396 = asfloat(heap_ByteAddressBuffer(_3356).Load<uint>((min(((_3370 < _3365) ? _3369 : _3370), 2147483584u) >> 2u) * 4 + 0)) * log2(_3366);
                                precise float _3397 = asfloat(heap_ByteAddressBuffer(_3356).Load<uint>((min(((_3388 < _3365) ? _3387 : _3388), 2147483584u) >> 2u) * 4 + 0)) - _3386;
                                precise float _3399 = exp2(_3396) * _3397;
                                precise float _3400 = _3399 + _3386;
                                _3402 = asuint(_3400);
                            }
                            else
                            {
                                _3402 = _3124 ? 1022739087u : 1036831949u;
                            }
                            precise float _3403 = (-0.0f) - _1110;
                            float _3404 = asfloat(_3402);
                            precise float _3405 = _3403 * _3404;
                            precise float _3406 = _3405 + _1100;
                            precise float _3408 = (-0.0f) - _1108;
                            precise float _3409 = _3408 * _3404;
                            precise float _3410 = _3409 + _1038;
                            precise float _3412 = _1127 * _3404;
                            precise float _3413 = _3412 + _1105;
                            _64713 = asuint(_3406);
                            _64714 = asuint(_3410);
                            _64715 = asuint(_3413);
                        }
                        _3415 = _64713;
                        _3416 = _64714;
                        _3417 = _64715;
                    }
                    uint _3418 = _212 & 65535u;
                    uint64_t _3424 = (uint64_t(_211) | (uint64_t(_3418) << 32ull)) >> 8ull;
                    uint _3426 = uint(_3424);
                    uint4 _3429 = WaveActiveBallot(true);
                    precise float _3432 = (-140.0f) + _1036;
                    float _3434 = asfloat(_1112 ? asuint(_1174) : 0u);
                    precise float _3435 = _446 + _3434;
                    uint _3436 = asuint(_3435);
                    uint _3437 = WaveReadLaneAt(_3426, firstbitlow(_3429.x));
                    precise float _3438 = 0.01666666753590106964111328125f * _3432;
                    float _3440 = clamp(_3438, 0.0f, 1.0f);
                    float _3441 = abs(_3050);
                    uint _3443 = asuint(_3441);
                    float _3457 = (((981668463u | _3436) & 2147483647u) == 0u) ? asfloat(981668463u & _3436) : max(0.001000000047497451305389404296875f, _3435);
                    uint64_t _3459 = uint64_t(_3437) << 8ull;
                    precise float _3463 = (-2.0f) * _3440;
                    precise float _3464 = _3463 + 3.0f;
                    uint _3465 = uint(_3459) | 48u;
                    precise float _3466 = 1.0f / ((((1036831949u | _3443) & 2147483647u) == 0u) ? asfloat(1036831949u & _3443) : max(0.100000001490116119384765625f, _3441));
                    uint _3471 = min(((_3465 >> 16u) | ((uint(_3459 >> 32ull) & 255u) << 16u)), 2097151u);
                    uint _3474 = min((_3471 << 3u), 2147483584u) >> 2u;
                    float2 _3481 = asfloat(uint2(0u, 0u));
                    uint _3484 = asuint(_3481.x);
                    uint _3494 = min((_213 + _3484), NULL_SLOT);
                    uint _3504 = 1u;
                    precise float _3505 = _3440 * _3464;
                    precise float _3506 = _3440 * _3505;
                    precise float _3507 = 0.20000000298023223876953125f * _3466;
                    precise float _3509 = _3507 + _3434;
                    uint _3516 = countbits((WaveGetLaneIndex() >= 32u) ? 4294967295u : ((1u << (WaveGetLaneIndex() & 31u)) - 1u));
                    precise float _3517 = _3506 * (-5.0f);
                    precise float _3519 = _3517 + 8.5f;
                    precise float _3521 = _3509 + _3519;
                    bool _3522 = int(_3504) > int(0u);
                    precise float _3523 = _3457 + _3521;
                    uint4 _3524 = WaveActiveBallot(_3522);
                    uint _3525 = _3524.x;
                    uint _7058;
                    uint _7059;
                    uint _7060;
                    uint _7061;
                    uint _7062;
                    uint _7063;
                    uint _7064;
                    uint _7065;
                    uint _7066;
                    uint _7067;
                    uint _7068;
                    uint _7069;
                    bool _62003;
                    bool _64829;
                    if (_3522)
                    {
                        // site 0 (console E 0x1d18, X 0x2bf8): the walk is a host ray query of scene0; the root load before
                        // it (header +48) is the constant 1. The header comment says what each value is.
                        {
                            float3 rq_origin = float3(asfloat(_3415), asfloat(_3416), asfloat(_3417));
                            float3 rq_direction = float3(_1740, _1744, _1753);
                            float rq_tmin = max(_3457, 0.0f);
                            float rq_tmax = asfloat(1166016512u);
                            bool rq_hit = false;
                            float rq_t = 0.0f;
                            float2 rq_bary = 0.0f.xx;
                            bool rq_front = false;
                            uint rq_count = 0u;
                            if ((rq_tmin < rq_tmax) && !isnan(_3457) && !any(isnan(rq_origin)) && !any(isnan(rq_direction)))
                            {
                                RayQuery<RAY_FLAG_ACCEPT_FIRST_HIT_AND_END_SEARCH | RAY_FLAG_SKIP_PROCEDURAL_PRIMITIVES> rq;
                                RayDesc rq_ray = { rq_origin, rq_tmin, rq_direction, rq_tmax };
                                rq.TraceRayInline(scene0, RAY_FLAG_ACCEPT_FIRST_HIT_AND_END_SEARCH | RAY_FLAG_SKIP_PROCEDURAL_PRIMITIVES, 0xE5u, rq_ray);
                                while (rq.Proceed())
                                {
                                    // the walk's stop (console 0x2b1c): the lane leaves where 65535u > its count of passes fails
                                    if (!(65535u > rq_count))
                                    {
                                        rq.Abort();
                                        break;
                                    }
                                    rq_count = rq_count + 1u;
                                    // a non-opaque candidate: the body decides; its commit ends the walk (accept-first)
                                    if ((rq.CandidateType() == CANDIDATE_NON_OPAQUE_TRIANGLE) && site0_commits(rq.CandidateTriangleRayT(),
                                        rq.CandidateInstanceID(), rq.CandidateInstanceContributionToHitGroupIndex(), rq.CandidateGeometryIndex(), _205, _1744, _3416, _1753, _3417, _1740, _3415, _64))
                                    {
                                        rq.CommitNonOpaqueTriangleHit();
                                        break;
                                    }
                                }
                                if (rq.CommittedStatus() == COMMITTED_TRIANGLE_HIT)
                                {
                                    rq_hit = true;
                                    rq_t = rq.CommittedRayT();
                                    rq_bary = rq.CommittedTriangleBarycentrics();
                                    rq_front = rq.CommittedTriangleFrontFace();
                                    rt_contribution = rq.CommittedInstanceContributionToHitGroupIndex();
                                    rt_geometry = rq.CommittedGeometryIndex();
                                    rt_primitive = rq.CommittedPrimitiveIndex();
                                }
                            }
                            _7058 = rq_hit ? asuint(rq_bary.y) : 0u; // v18 BaryJ
                            _7059 = rq_hit ? asuint(rq_bary.x) : 0u; // v19 BaryI
                            _7060 = rq_hit ? (rq_front ? 254u : 255u) : 0u; // v21 HitKind
                            _7061 = rq_count; // v33 count
                            _7062 = rq_hit ? 1u : 0u; // v34 Hit
                            _7063 = rq_hit ? 1u : 0u; // v35 Instance
                            _7064 = rq_hit ? asuint(rq_t) : 1166016512u; // v37 CommittedTOrEntry
                            _7065 = _2998; // the walk's scratch: its value at E
                            _7066 = _2999; // the walk's scratch: its value at E
                            _7067 = _3005; // the walk's scratch: its value at E
                            _7068 = _3006; // the walk's scratch: its value at E
                            _7069 = _3007; // the walk's scratch: its value at E
                            _64829 = false; // as at a walk left normally
                            _62003 = true; // as at a walk left normally
                        }
                    }
                    else
                    {
                        _7058 = 0u;
                        _7059 = 0u;
                        _7060 = 0u;
                        _7061 = 0u;
                        _7062 = 0u;
                        _7063 = 0u;
                        _7064 = 1166016512u;
                        _7065 = _2998;
                        _7066 = _2999;
                        _7067 = _3005;
                        _7068 = _3006;
                        _7069 = _3007;
                        _64829 = false;
                        _62003 = true;
                    }
                    uint _64168;
                    uint _64172;
                    uint _64176;
                    uint _64180;
                    uint _64184;
                    uint _64188;
                    uint _64192;
                    uint _64196;
                    uint _64200;
                    uint _64204;
                    bool _64841;
                    bool _64904;
                    if (_62003)
                    {
                        uint _10815;
                        uint _10816;
                        uint _10817;
                        uint _10818;
                        uint _10819;
                        uint _10820;
                        uint _10821;
                        uint _10822;
                        uint _10823;
                        uint _10824;
                        uint _10825;
                        uint _10826;
                        uint _10827;
                        uint _10828;
                        uint _10829;
                        bool _62014;
                        bool _64835;
                        if (0u != _7062)
                        {
                            uint _7072 = _211 & 4294967040u;
                            uint _7073 = _3418 & 255u;
                            uint64_t _7075 = uint64_t(_7063 >> 3u) << 6ull;
                            uint _7076 = uint(_7075);
                            uint _7079 = _7076 + _7072;
                            uint _7085 = 52u | _7079;
                            uint _7088 = (((_7073 + uint(_7075 >> 32ull)) + uint(_7079 < _7076)) & 255u) << 16u;
                            uint _7090 = min(((_7085 >> 16u) | _7088), 2097151u);
                            uint _7093 = min((_7090 << 3u), 2147483584u) >> 2u;
                            float2 _7100 = asfloat(uint2(0u, 0u));
                            uint _7103 = asuint(_7100.x);
                            uint _7113 = min((_213 + _7103), NULL_SLOT);
                            uint _7120 = rt_contribution;
                            uint _7216;
                            if (!(0u != _7063))
                            {
                                _7216 = 0u;
                            }
                            else
                            {
                                uint _7125 = 60u | _7079;
                                uint _7128 = min(((_7125 >> 16u) | _7088), 2097151u);
                                uint _7131 = min((_7128 << 3u), 2147483584u) >> 2u;
                                float2 _7138 = asfloat(uint2(0u, 0u));
                                uint _7141 = asuint(_7138.x);
                                uint _7151 = min((_213 + _7141), NULL_SLOT);
                                uint _7158 = 0u;
                                uint64_t _7163 = uint64_t(_7062 >> 3u) << 6ull;
                                uint64_t _7168 = uint64_t(asuint(asfloat(_7158))) << 8ull;
                                uint _7169 = uint(_7168);
                                uint _7172 = _7169 + uint(_7163);
                                uint _7177 = 48u | _7172;
                                uint _7182 = min(((_7177 >> 16u) | ((((uint(_7168 >> 32ull) + uint(_7163 >> 32ull)) + uint(_7172 < _7169)) & 255u) << 16u)), 2097151u);
                                uint _7185 = min((_7182 << 3u), 2147483584u) >> 2u;
                                float2 _7192 = asfloat(uint2(0u, 0u));
                                uint _7195 = asuint(_7192.x);
                                uint _7205 = min((_213 + _7195), NULL_SLOT);
                                _7216 = asuint(asfloat((rt_geometry << 8u))) >> 8u;
                            }
                            bool _7217 = 254u != _7060;
                            float _7218 = asfloat(_7064);
                            bool _7219 = 0.4000000059604644775390625f > _7218;
                            uint _7221 = _7216 + (16383u & asuint(asfloat(_7120)));
                            uint _64383;
                            uint _64386;
                            uint _64389;
                            uint _64392;
                            uint _64395;
                            uint _64398;
                            uint _64401;
                            uint _64404;
                            uint _64407;
                            uint _64410;
                            uint _64413;
                            uint _64416;
                            uint _64419;
                            uint _64422;
                            uint _64425;
                            bool _64834;
                            bool _64909;
                            if (_7217 ? (!_7219) : true)
                            {
                                _64383 = _7058;
                                _64386 = _7059;
                                _64389 = _7064;
                                _64392 = _7060;
                                _64395 = _7061;
                                _64398 = _7062;
                                _64401 = _7063;
                                _64404 = _7221;
                                _64407 = _7064;
                                _64410 = _7216;
                                _64413 = _7067;
                                _64416 = _7068;
                                _64419 = _7069;
                                _64422 = 0u;
                                _64425 = 0u;
                                _64834 = _64829;
                                _64909 = true;
                            }
                            else
                            {
                                uint _7227 = min((((_205 + 256u) >> 5u) << 2u), 2147483584u);
                                uint _7232 = asuint(asfloat(table_lists.Load<uint>((_7227 >> 2u) * 4 + 0)));
                                uint _7233 = min(_7232, NULL_SLOT);
                                uint _7242 = asuint(asfloat(view_shifts.Load<uint>((min((min(_7232, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                                uint _7243 = _7221 * 116u;
                                uint _7244 = _7243 + _7242;
                                uint _64382;
                                uint _64385;
                                uint _64388;
                                uint _64391;
                                uint _64394;
                                uint _64397;
                                uint _64400;
                                uint _64403;
                                uint _64406;
                                uint _64409;
                                uint _64412;
                                uint _64415;
                                uint _64418;
                                uint _64421;
                                uint _64424;
                                bool _64833;
                                bool _64908;
                                if (1u == (1u & (asuint(asfloat(heap_ByteAddressBuffer(_7233).Load<uint>((min(((_7244 < _7242) ? _7243 : _7244), 2147483584u) >> 2u) * 4 + 0))) >> 13u)))
                                {
                                    bool _7256 = _7217 && _7219;
                                    uint4 _7257 = WaveActiveBallot(_7256);
                                    uint _7260 = WaveReadLaneAt(_3426, firstbitlow(_7257.x));
                                    precise float _7261 = 0.001000000047497451305389404296875f + _7218;
                                    uint64_t _7263 = uint64_t(_7260) << 8ull;
                                    precise float _7268 = _1753 * _7261;
                                    precise float _7269 = _7268 + asfloat(_3417);
                                    uint _7270 = uint(_7263) | 48u;
                                    precise float _7272 = _1744 * _7261;
                                    precise float _7273 = _7272 + asfloat(_3416);
                                    uint _7278 = min(((_7270 >> 16u) | ((uint(_7263 >> 32ull) & 255u) << 16u)), 2097151u);
                                    uint _7281 = min((_7278 << 3u), 2147483584u) >> 2u;
                                    float2 _7288 = asfloat(uint2(0u, 0u));
                                    uint _7291 = asuint(_7288.x);
                                    uint _7301 = min((_213 + _7291), NULL_SLOT);
                                    uint _7310 = 1u;
                                    precise float _7312 = _1740 * _7261;
                                    precise float _7313 = _7312 + asfloat(_3415);
                                    bool _7314 = int(_7310) > int(0u);
                                    uint4 _7317 = WaveActiveBallot(_7217 && (_7219 && _7314));
                                    uint _7318 = _7317.x;
                                    uint _10787;
                                    uint _10788;
                                    uint _10789;
                                    uint _10790;
                                    uint _10791;
                                    uint _10792;
                                    uint _10793;
                                    uint _10794;
                                    uint _10795;
                                    uint _10796;
                                    uint _10797;
                                    uint _10798;
                                    uint _10799;
                                    bool _62016;
                                    bool _64832;
                                    if (_7314)
                                    {
                                        // site 1 (console E 0x2de8, X 0x3cb0): the walk is a host ray query of scene0; the root load before
                                        // it (header +48) is the constant 1. The header comment says what each value is.
                                        {
                                            float3 rq_origin = float3(_7313, _7273, _7269);
                                            float3 rq_direction = float3(_1740, _1744, _1753);
                                            float rq_tmin = max(_3457, 0.0f);
                                            float rq_tmax = asfloat(1166016512u);
                                            bool rq_hit = false;
                                            float rq_t = 0.0f;
                                            float2 rq_bary = 0.0f.xx;
                                            bool rq_front = false;
                                            uint rq_count = 0u;
                                            if ((rq_tmin < rq_tmax) && !isnan(_3457) && !any(isnan(rq_origin)) && !any(isnan(rq_direction)))
                                            {
                                                RayQuery<RAY_FLAG_ACCEPT_FIRST_HIT_AND_END_SEARCH | RAY_FLAG_SKIP_PROCEDURAL_PRIMITIVES> rq;
                                                RayDesc rq_ray = { rq_origin, rq_tmin, rq_direction, rq_tmax };
                                                rq.TraceRayInline(scene0, RAY_FLAG_ACCEPT_FIRST_HIT_AND_END_SEARCH | RAY_FLAG_SKIP_PROCEDURAL_PRIMITIVES, 0xE5u, rq_ray);
                                                while (rq.Proceed())
                                                {
                                                    // the walk's stop (console 0x3bdc): the lane leaves where 65535u > its count of passes fails
                                                    if (!(65535u > rq_count))
                                                    {
                                                        rq.Abort();
                                                        break;
                                                    }
                                                    rq_count = rq_count + 1u;
                                                    // a non-opaque candidate: the body decides; its commit ends the walk (accept-first)
                                                    if ((rq.CandidateType() == CANDIDATE_NON_OPAQUE_TRIANGLE) && site1_commits(rq.CandidateTriangleRayT(),
                                                        rq.CandidateInstanceID(), rq.CandidateInstanceContributionToHitGroupIndex(), rq.CandidateGeometryIndex(), _7227, _1744, _7273, _1753, _7269, _1740, _7313, _205, _64))
                                                    {
                                                        rq.CommitNonOpaqueTriangleHit();
                                                        break;
                                                    }
                                                }
                                                if (rq.CommittedStatus() == COMMITTED_TRIANGLE_HIT)
                                                {
                                                    rq_hit = true;
                                                    rq_t = rq.CommittedRayT();
                                                    rq_bary = rq.CommittedTriangleBarycentrics();
                                                    rq_front = rq.CommittedTriangleFrontFace();
                                                    rt_contribution = rq.CommittedInstanceContributionToHitGroupIndex();
                                                    rt_geometry = rq.CommittedGeometryIndex();
                                                    rt_primitive = rq.CommittedPrimitiveIndex();
                                                }
                                            }
                                            _10787 = rq_hit ? asuint(rq_bary.y) : _7058; // v18 BaryJ
                                            _10788 = rq_hit ? asuint(rq_bary.x) : _7059; // v19 BaryI
                                            _10789 = rq_hit ? (rq_front ? 254u : 255u) : _7060; // v21 HitKind
                                            _10790 = rq_count; // v33 count
                                            _10791 = rq_hit ? 1u : 0u; // v34 Hit
                                            _10792 = rq_hit ? 1u : 0u; // v35 Instance
                                            _10793 = rq_hit ? asuint(rq_t) : 1166016512u; // v40 CommittedTOrEntry
                                            _10794 = _7216; // the walk's scratch: its value at E
                                            _10795 = _7067; // the walk's scratch: its value at E
                                            _10796 = _7068; // the walk's scratch: its value at E
                                            _10797 = _7069; // the walk's scratch: its value at E
                                            _10798 = 0u; // the walk's scratch: its value at E
                                            _10799 = 0u; // the walk's scratch: its value at E
                                            _64832 = _64829; // as at a walk left normally
                                            _62016 = true; // as at a walk left normally
                                        }
                                    }
                                    else
                                    {
                                        _10787 = _7058;
                                        _10788 = _7059;
                                        _10789 = _7060;
                                        _10790 = 0u;
                                        _10791 = 0u;
                                        _10792 = 0u;
                                        _10793 = 1166016512u;
                                        _10794 = _7216;
                                        _10795 = _7067;
                                        _10796 = _7068;
                                        _10797 = _7069;
                                        _10798 = 0u;
                                        _10799 = 0u;
                                        _64832 = _64829;
                                        _62016 = true;
                                    }
                                    uint _64381;
                                    uint _64384;
                                    uint _64387;
                                    uint _64390;
                                    uint _64393;
                                    uint _64396;
                                    uint _64399;
                                    uint _64402;
                                    uint _64405;
                                    uint _64408;
                                    uint _64411;
                                    uint _64414;
                                    uint _64417;
                                    uint _64420;
                                    uint _64423;
                                    bool _64907;
                                    if (_62016)
                                    {
                                        _64381 = _10787;
                                        _64384 = _10788;
                                        _64387 = 3296329728u;
                                        _64390 = _10789;
                                        _64393 = _10790;
                                        _64396 = _10791;
                                        _64399 = _10792;
                                        _64402 = _7221;
                                        _64405 = _10793;
                                        _64408 = _10794;
                                        _64411 = _10795;
                                        _64414 = _10796;
                                        _64417 = _10797;
                                        _64420 = _10798;
                                        _64423 = _10799;
                                        _64907 = true;
                                    }
                                    else
                                    {
                                        _64381 = _917;
                                        _64384 = _917;
                                        _64387 = _917;
                                        _64390 = _917;
                                        _64393 = _917;
                                        _64396 = _917;
                                        _64399 = _917;
                                        _64402 = _917;
                                        _64405 = _917;
                                        _64408 = _917;
                                        _64411 = _917;
                                        _64414 = _917;
                                        _64417 = _917;
                                        _64420 = _917;
                                        _64423 = _917;
                                        _64907 = false;
                                    }
                                    _64382 = _64381;
                                    _64385 = _64384;
                                    _64388 = _64387;
                                    _64391 = _64390;
                                    _64394 = _64393;
                                    _64397 = _64396;
                                    _64400 = _64399;
                                    _64403 = _64402;
                                    _64406 = _64405;
                                    _64409 = _64408;
                                    _64412 = _64411;
                                    _64415 = _64414;
                                    _64418 = _64417;
                                    _64421 = _64420;
                                    _64424 = _64423;
                                    _64833 = _64832;
                                    _64908 = _64907;
                                }
                                else
                                {
                                    _64382 = _7058;
                                    _64385 = _7059;
                                    _64388 = _7064;
                                    _64391 = _7060;
                                    _64394 = _7061;
                                    _64397 = _7062;
                                    _64400 = _7063;
                                    _64403 = _7221;
                                    _64406 = _7064;
                                    _64409 = _7216;
                                    _64412 = _7067;
                                    _64415 = _7068;
                                    _64418 = _7069;
                                    _64421 = 0u;
                                    _64424 = 0u;
                                    _64833 = _64829;
                                    _64908 = true;
                                }
                                _64383 = _64382;
                                _64386 = _64385;
                                _64389 = _64388;
                                _64392 = _64391;
                                _64395 = _64394;
                                _64398 = _64397;
                                _64401 = _64400;
                                _64404 = _64403;
                                _64407 = _64406;
                                _64410 = _64409;
                                _64413 = _64412;
                                _64416 = _64415;
                                _64419 = _64418;
                                _64422 = _64421;
                                _64425 = _64424;
                                _64834 = _64833;
                                _64909 = _64908;
                            }
                            _10815 = _64383;
                            _10816 = _64386;
                            _10817 = _64389;
                            _10818 = _64392;
                            _10819 = _64395;
                            _10820 = _64398;
                            _10821 = _64401;
                            _10822 = _64404;
                            _10823 = _64407;
                            _10824 = _64410;
                            _10825 = _64413;
                            _10826 = _64416;
                            _10827 = _64419;
                            _10828 = _64422;
                            _10829 = _64425;
                            _64835 = _64834;
                            _62014 = _64909;
                        }
                        else
                        {
                            _10815 = _7058;
                            _10816 = _7059;
                            _10817 = 3296329728u;
                            _10818 = _7060;
                            _10819 = _7061;
                            _10820 = _7062;
                            _10821 = _7063;
                            _10822 = 0u;
                            _10823 = _7064;
                            _10824 = _7065;
                            _10825 = _7067;
                            _10826 = _7068;
                            _10827 = _7069;
                            _10828 = 0u;
                            _10829 = 0u;
                            _64835 = _64829;
                            _62014 = true;
                        }
                        uint _64167;
                        uint _64171;
                        uint _64175;
                        uint _64179;
                        uint _64183;
                        uint _64187;
                        uint _64191;
                        uint _64195;
                        uint _64199;
                        uint _64203;
                        bool _64840;
                        bool _64903;
                        if (_62014)
                        {
                            uint _14424;
                            uint _14425;
                            uint _14426;
                            uint _14427;
                            uint _14428;
                            uint _14429;
                            uint _14430;
                            uint _14431;
                            uint _14432;
                            uint _14433;
                            uint _14434;
                            uint _14435;
                            bool _62026;
                            bool _64839;
                            if (0u == _10820)
                            {
                                uint _10831 = _210 & 65535u;
                                uint64_t _10836 = (uint64_t(_206) | (uint64_t(_10831) << 32ull)) >> 8ull;
                                uint _10837 = uint(_10836);
                                uint _10839 = uint(_10836 >> 32ull);
                                uint4 _10840 = WaveActiveBallot(true);
                                uint _10843 = 516u | _3265;
                                uint _10845 = WaveReadLaneAt(_10837, firstbitlow(_10840.x));
                                uint64_t _10847 = uint64_t(_10845) << 8ull;
                                uint _10851 = uint(_10847) | 48u;
                                uint _10856 = min(((_10851 >> 16u) | ((uint(_10847 >> 32ull) & 255u) << 16u)), 2097151u);
                                uint _10859 = min((_10856 << 3u), 2147483584u) >> 2u;
                                float2 _10866 = asfloat(uint2(0u, 0u));
                                uint _10869 = asuint(_10866.x);
                                uint _10879 = min((_213 + _10869), NULL_SLOT);
                                uint _10888 = 1u;
                                bool _10889 = int(_10888) > int(0u);
                                uint4 _10890 = WaveActiveBallot(_10889);
                                uint _10891 = _10890.x;
                                uint _64214;
                                uint _64216;
                                uint _64218;
                                uint _64220;
                                uint _64222;
                                uint _64224;
                                uint _64226;
                                uint _64228;
                                uint _64230;
                                uint _64232;
                                uint _64234;
                                uint _64236;
                                bool _64838;
                                bool _64913;
                                if (_10889)
                                {
                                    // site 2 (console E 0x3da0, X 0x4ce0): the walk is a host ray query of scene1; the root load before
                                    // it (header +48) is the constant 1. The header comment says what each value is.
                                    {
                                        float3 rq_origin = float3(asfloat(_3415), asfloat(_3416), asfloat(_3417));
                                        float3 rq_direction = float3(_1740, _1744, _1753);
                                        float rq_tmin = max(_3523, 0.0f);
                                        float rq_tmax = asfloat(1166016512u);
                                        bool rq_hit = false;
                                        float rq_t = 0.0f;
                                        float2 rq_bary = 0.0f.xx;
                                        bool rq_front = false;
                                        uint rq_count = 0u;
                                        if ((rq_tmin < rq_tmax) && !isnan(_3523) && !any(isnan(rq_origin)) && !any(isnan(rq_direction)))
                                        {
                                            RayQuery<RAY_FLAG_ACCEPT_FIRST_HIT_AND_END_SEARCH | RAY_FLAG_SKIP_PROCEDURAL_PRIMITIVES> rq;
                                            RayDesc rq_ray = { rq_origin, rq_tmin, rq_direction, rq_tmax };
                                            rq.TraceRayInline(scene1, _10843, 0xA0u, rq_ray);
                                            while (rq.Proceed())
                                            {
                                                // the walk's stop (console 0x4c0c): the lane leaves where 65535u > its count of passes fails
                                                if (!(65535u > rq_count))
                                                {
                                                    rq.Abort();
                                                    break;
                                                }
                                                rq_count = rq_count + 1u;
                                                // a non-opaque candidate: the body decides; its commit ends the walk (accept-first)
                                                if ((rq.CandidateType() == CANDIDATE_NON_OPAQUE_TRIANGLE) && site2_commits(rq.CandidateTriangleRayT(),
                                                    rq.CandidateInstanceID(), rq.CandidateInstanceContributionToHitGroupIndex(), rq.CandidateGeometryIndex(), _205, _1744, _3416, _1753, _3417, _1740, _3415, _64))
                                                {
                                                    rq.CommitNonOpaqueTriangleHit();
                                                    break;
                                                }
                                            }
                                            if (rq.CommittedStatus() == COMMITTED_TRIANGLE_HIT)
                                            {
                                                rq_hit = true;
                                                rq_t = rq.CommittedRayT();
                                                rq_bary = rq.CommittedTriangleBarycentrics();
                                                rq_front = rq.CommittedTriangleFrontFace();
                                                rt_contribution = rq.CommittedInstanceContributionToHitGroupIndex();
                                                rt_geometry = rq.CommittedGeometryIndex();
                                                rt_primitive = rq.CommittedPrimitiveIndex();
                                            }
                                        }
                                        _64214 = rq_hit ? asuint(rq_bary.y) : _10815; // v18 BaryJ
                                        _64216 = rq_hit ? asuint(rq_bary.x) : _10816; // v19 BaryI
                                        _64218 = rq_hit ? (rq_front ? 254u : 255u) : _10818; // v21 HitKind
                                        _64220 = rq_count; // v33 count
                                        _64222 = rq_hit ? 1u : 0u; // v34 Hit
                                        _64224 = rq_hit ? 1u : 0u; // v35 Instance
                                        _64226 = rq_hit ? asuint(rq_t) : 1166016512u; // v37 CommittedTOrEntry
                                        _64228 = _10837; // the walk's scratch: its value at E
                                        _64230 = _10839; // the walk's scratch: its value at E
                                        _64232 = _10825; // the walk's scratch: its value at E
                                        _64234 = _10826; // the walk's scratch: its value at E
                                        _64236 = _10827; // the walk's scratch: its value at E
                                        _64838 = _64835; // as at a walk left normally
                                        _64913 = true; // as at a walk left normally
                                    }
                                }
                                else
                                {
                                    _64214 = _10815;
                                    _64216 = _10816;
                                    _64218 = _10818;
                                    _64220 = 0u;
                                    _64222 = 0u;
                                    _64224 = 0u;
                                    _64226 = 1166016512u;
                                    _64228 = _10837;
                                    _64230 = _10839;
                                    _64232 = _10825;
                                    _64234 = _10826;
                                    _64236 = _10827;
                                    _64838 = _64835;
                                    _64913 = true;
                                }
                                _14424 = _64214;
                                _14425 = _64216;
                                _14426 = _64218;
                                _14427 = _64220;
                                _14428 = _64222;
                                _14429 = _64224;
                                _14430 = _64226;
                                _14431 = _64228;
                                _14432 = _64230;
                                _14433 = _64232;
                                _14434 = _64234;
                                _14435 = _64236;
                                _64839 = _64838;
                                _62026 = _64913;
                            }
                            else
                            {
                                _14424 = _10815;
                                _14425 = _10816;
                                _14426 = _10818;
                                _14427 = _10819;
                                _14428 = _10820;
                                _14429 = _10821;
                                _14430 = _10823;
                                _14431 = _3426;
                                _14432 = uint(_3424 >> 32ull);
                                _14433 = _10825;
                                _14434 = _10826;
                                _14435 = _10827;
                                _64839 = _64835;
                                _62026 = true;
                            }
                            uint _64166;
                            uint _64170;
                            uint _64174;
                            uint _64178;
                            uint _64182;
                            uint _64186;
                            uint _64190;
                            uint _64194;
                            uint _64198;
                            uint _64202;
                            bool _64902;
                            if (_62026)
                            {
                                bool _14437 = 65534u < _14427;
                                bool _14441 = 0u != _14428;
                                bool _14443 = 0u != (_14441 ? ((4u > (4u & _14428)) ? 1u : 2u) : 0u);
                                uint _14720;
                                uint _14721;
                                uint _14722;
                                uint _14723;
                                uint _14724;
                                uint _14725;
                                if (_14437 ? false : (!_14443))
                                {
                                    _14720 = _10817;
                                    _14721 = 0u;
                                    _14722 = 0u;
                                    _14723 = 0u;
                                    _14724 = _10822;
                                    _14725 = 0u;
                                }
                                else
                                {
                                    uint64_t _14451 = (uint64_t(_14431) | (uint64_t(_14432) << 32ull)) << 8ull;
                                    uint64_t _14456 = uint64_t(_14429 >> 3u) << 6ull;
                                    uint _14457 = uint(_14456);
                                    uint _14461 = _14457 + uint(_14451);
                                    bool _14462 = _14461 < _14457;
                                    bool _14468 = 0u != _14429;
                                    uint _14469 = 52u | _14461;
                                    uint _14472 = (((uint(_14456 >> 32ull) + (255u & uint(_14451 >> 32ull))) + uint(_14437 ? _14462 : (_14443 && _14462))) & 255u) << 16u;
                                    uint _14474 = min(((_14469 >> 16u) | _14472), 2097151u);
                                    uint _14477 = min((_14474 << 3u), 2147483584u) >> 2u;
                                    float2 _14484 = asfloat(uint2(0u, 0u));
                                    uint _14487 = asuint(_14484.x);
                                    uint _14497 = min((_213 + _14487), NULL_SLOT);
                                    uint _14504 = rt_contribution;
                                    bool _14509 = _14441 ? (!_14468) : true;
                                    bool _14511 = _14437 ? _14509 : (_14443 ? _14509 : true);
                                    uint _14607;
                                    if (_14511)
                                    {
                                        _14607 = 0u;
                                    }
                                    else
                                    {
                                        uint _14512 = 60u | _14461;
                                        uint _14516 = min(((_14512 >> 16u) | _14472), 2097151u);
                                        uint _14519 = min((_14516 << 3u), 2147483584u) >> 2u;
                                        float2 _14526 = asfloat(uint2(0u, 0u));
                                        uint _14529 = asuint(_14526.x);
                                        uint _14539 = min((_213 + _14529), NULL_SLOT);
                                        uint _14546 = 0u;
                                        uint64_t _14550 = uint64_t(_14428 >> 3u) << 6ull;
                                        uint64_t _14555 = uint64_t(asuint(asfloat(_14546))) << 8ull;
                                        uint _14556 = uint(_14555);
                                        uint _14559 = _14556 + uint(_14550);
                                        bool _14562 = _14441 && (_14468 && (_14559 < _14556));
                                        uint _14568 = 48u | _14559;
                                        uint _14573 = min(((_14568 >> 16u) | ((((uint(_14555 >> 32ull) + uint(_14550 >> 32ull)) + uint(_14437 ? _14562 : (_14443 && _14562))) & 255u) << 16u)), 2097151u);
                                        uint _14576 = min((_14573 << 3u), 2147483584u) >> 2u;
                                        float2 _14583 = asfloat(uint2(0u, 0u));
                                        uint _14586 = asuint(_14583.x);
                                        uint _14596 = min((_213 + _14586), NULL_SLOT);
                                        _14607 = asuint(asfloat((rt_geometry << 8u))) >> 8u;
                                    }
                                    uint _14608 = _14607 + (16383u & asuint(asfloat(_14504)));
                                    uint _64207;
                                    uint _64208;
                                    uint _64210;
                                    uint _64211;
                                    uint _64212;
                                    if (_14511)
                                    {
                                        _64207 = _14430;
                                        _64208 = _14424;
                                        _64210 = 4294967295u;
                                        _64211 = _14608;
                                        _64212 = _14425;
                                    }
                                    else
                                    {
                                        uint _14609 = 60u | _14461;
                                        uint _14610 = 7u & _14428;
                                        uint _14614 = min(((_14609 >> 16u) | _14472), 2097151u);
                                        uint _14617 = min((_14614 << 3u), 2147483584u) >> 2u;
                                        float2 _14624 = asfloat(uint2(0u, 0u));
                                        uint _14627 = asuint(_14624.x);
                                        uint _14637 = min((_213 + _14627), NULL_SLOT);
                                        uint _14644 = 0u;
                                        uint64_t _14651 = uint64_t(_14428 >> 3u) << 6ull;
                                        bool _14656 = _14441 && (_14468 && (2u > _14610));
                                        uint _14659 = (_14437 ? _14656 : (_14443 && _14656)) ? ((_14610 << 2u) + 52u) : 52u;
                                        uint _14660 = _14659 + uint(_14651);
                                        bool _14663 = _14441 && (_14468 && (_14660 < _14659));
                                        uint64_t _14669 = uint64_t(asuint(asfloat(_14644))) << 8ull;
                                        uint _14673 = _14660 + uint(_14669);
                                        bool _14676 = _14441 && (_14468 && (_14673 < _14660));
                                        uint _14686 = min(((_14673 >> 16u) | (((((uint(_14651 >> 32ull) + uint(_14437 ? _14663 : (_14443 && _14663))) + uint(_14669 >> 32ull)) + uint(_14437 ? _14676 : (_14443 && _14676))) & 255u) << 16u)), 2097151u);
                                        uint _14689 = min((_14686 << 3u), 2147483584u) >> 2u;
                                        float2 _14696 = asfloat(uint2(0u, 0u));
                                        uint _14699 = asuint(_14696.x);
                                        uint _14709 = min((_213 + _14699), NULL_SLOT);
                                        _64207 = _14430;
                                        _64208 = _14424;
                                        _64210 = asuint(asfloat(rt_primitive));
                                        _64211 = _14608;
                                        _64212 = _14425;
                                    }
                                    _14720 = _64207;
                                    _14721 = _64208;
                                    _14722 = 4294967295u;
                                    _14723 = _64210;
                                    _14724 = _64211;
                                    _14725 = _64212;
                                }
                                uint _64165;
                                uint _64169;
                                uint _64173;
                                uint _64177;
                                uint _64181;
                                uint _64185;
                                uint _64189;
                                uint _64193;
                                uint _64197;
                                uint _64201;
                                if (4294967295u == _14722)
                                {
                                    uint _14730 = min((((_205 + 256u) >> 5u) << 2u), 2147483584u);
                                    uint _14735 = asuint(asfloat(table_lists.Load<uint>((_14730 >> 2u) * 4 + 0)));
                                    uint _14736 = min(_14735, NULL_SLOT);
                                    uint _14745 = asuint(asfloat(view_shifts.Load<uint>((min((min(_14735, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                                    uint _14750 = asuint(asfloat(table_lists.Load<uint>((_868 >> 2u) * 4 + 0)));
                                    uint _14751 = min(_14750, NULL_SLOT);
                                    uint _14760 = asuint(asfloat(view_shifts.Load<uint>((min((min(_14750, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                                    uint _14761 = _14724 * 116u;
                                    uint _14762 = _14761 + 8u;
                                    uint _14763 = _14762 + _14745;
                                    uint _14772 = _14761 + _14745;
                                    uint _14781 = 1808u + _14760;
                                    uint _15319;
                                    if (asuint(asfloat(heap_ByteAddressBuffer(_14751).Load<uint>((min(((_14781 < _14760) ? 1808u : _14781), 2147483584u) >> 2u) * 4 + 0))) == asuint(asfloat(heap_ByteAddressBuffer(_14736).Load<uint>((min(((_14763 < _14745) ? _14762 : _14763), 2147483584u) >> 2u) * 4 + 0))))
                                    {
                                        uint _14796 = asuint(asfloat(table_lists.Load<uint>((_14730 >> 2u) * 4 + 0)));
                                        uint _14797 = min(_14796, NULL_SLOT);
                                        uint _14806 = asuint(asfloat(view_shifts.Load<uint>((min((min(_14796, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                                        uint _14807 = _14761 + 4u;
                                        uint _14808 = _14807 + _14806;
                                        uint _64206;
                                        if (0u == (8u & asuint(asfloat(heap_ByteAddressBuffer(_14797).Load<uint>((min(((_14808 < _14806) ? _14807 : _14808), 2147483584u) >> 2u) * 4 + 0)))))
                                        {
                                            uint _14823 = asuint(asfloat(table_lists.Load<uint>((_14730 >> 2u) * 4 + 0)));
                                            uint _14824 = min(_14823, NULL_SLOT);
                                            uint _14833 = asuint(asfloat(view_shifts.Load<uint>((min((min(_14823, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                                            uint _14834 = _14761 + 20u;
                                            uint _14835 = _14834 + _14833;
                                            uint _14843 = asuint(asfloat(heap_ByteAddressBuffer(_14824).Load<uint>((min(((_14835 < _14833) ? _14834 : _14835), 2147483584u) >> 2u) * 4 + 0)));
                                            bool _14844 = 0u == _14843;
                                            uint _14912;
                                            uint _14913;
                                            uint _14914;
                                            uint _14915;
                                            if (_14844)
                                            {
                                                uint _14849 = asuint(asfloat(table_lists.Load<uint>((_14730 >> 2u) * 4 + 0)));
                                                uint _14850 = min(_14849, NULL_SLOT);
                                                uint _14859 = asuint(asfloat(view_shifts.Load<uint>((min((min(_14849, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                                                uint _14860 = _14761 + 88u;
                                                uint _14862 = _14860 + _14859;
                                                uint _14870 = asuint(asfloat(heap_ByteAddressBuffer(_14850).Load<uint>((min(((_14862 < _14859) ? _14860 : _14862), 2147483584u) >> 2u) * 4 + 0)));
                                                uint _14872 = _14870 >> 9u;
                                                uint _14875 = _14870 >> 18u;
                                                float _14887 = exp2(float(int((_14870 >> 27u) - 24u)));
                                                precise float _14892 = float(510u & _14872) * _14887;
                                                precise float _14893 = float(510u & _14870) * _14887;
                                                precise float _14895 = float(510u & _14875) * _14887;
                                                uint _14896 = (1u == (1u & _14875)) ? 3212836864u : 1065353216u;
                                                precise float _14898 = asfloat((1u == (1u & _14872)) ? 3212836864u : 1065353216u) * _14892;
                                                precise float _14900 = asfloat((1u == (1u & _14870)) ? 3212836864u : 1065353216u) * _14893;
                                                precise float _14903 = asfloat(_14896) * _14895;
                                                precise float _14904 = _14898 * _14898;
                                                precise float _14905 = _14900 * _14900;
                                                precise float _14906 = _14905 + _14904;
                                                precise float _14907 = _14903 * _14903;
                                                precise float _14908 = _14907 + _14906;
                                                _14912 = asuint(_14900);
                                                _14913 = asuint(clamp(sqrt(_14908), 0.0f, 1.0f));
                                                _14914 = _14896;
                                                _14915 = asuint(_14893);
                                            }
                                            else
                                            {
                                                _14912 = _14721;
                                                _14913 = 1065353216u;
                                                _14914 = _14843;
                                                _14915 = _14723;
                                            }
                                            uint _64205;
                                            if (_14844)
                                            {
                                                _64205 = _14913;
                                            }
                                            else
                                            {
                                                uint _14920 = asuint(asfloat(table_lists.Load<uint>((_14730 >> 2u) * 4 + 0)));
                                                uint _14921 = min(_14920, NULL_SLOT);
                                                uint _14930 = asuint(asfloat(view_shifts.Load<uint>((min((min(_14920, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                                                float _14931 = asfloat(_14725);
                                                precise float _14932 = 1.0f - _14931;
                                                float _14933 = asfloat(_14912);
                                                precise float _14934 = _14932 - _14933;
                                                uint _14935 = _14761 + 12u;
                                                uint _14936 = _14935 + _14930;
                                                uint _14945 = _14761 + 24u;
                                                uint _14946 = _14945 + _14930;
                                                uint _14954 = asuint(asfloat(heap_ByteAddressBuffer(_14921).Load<uint>((min(((_14946 < _14930) ? _14945 : _14946), 2147483584u) >> 2u) * 4 + 0)));
                                                uint _14955 = asuint(asfloat(heap_ByteAddressBuffer(_14921).Load<uint>((min(((_14936 < _14930) ? _14935 : _14936), 2147483584u) >> 2u) * 4 + 0))) << 5u;
                                                bool _14956 = int(0u) > int(_14954);
                                                uint _15109;
                                                uint _15110;
                                                uint _15111;
                                                uint _15112;
                                                uint _15113;
                                                if (_14956)
                                                {
                                                    uint _14958 = min((_14955 >> 5u), TITLE_LIMIT);
                                                    uint _14959 = min(_14958, NULL_SLOT);
                                                    uint _14963 = min((min(_14958, 2097151u) << 2u), 2147483584u);
                                                    uint _14970 = min(asuint(asfloat(view_shifts.Load<uint>((_14963 >> 2u) * 4 + 0))), 2147483584u) >> 2u;
                                                    float2 _14977 = asfloat(uint2(heap_ByteAddressBuffer(NonUniformResourceIndex(_14959)).Load<uint>(_14970 * 4 + 0), heap_ByteAddressBuffer(NonUniformResourceIndex(_14959)).Load<uint>((_14970 + 1u) * 4 + 0)));
                                                    uint _14985 = ((asuint(_14977.x) << 4u) & 2097136u) | 12u;
                                                    uint _14987 = (_14915 << 2u) + _14985;
                                                    uint _14992 = asuint(asfloat(view_shifts.Load<uint>((_14963 >> 2u) * 4 + 0)));
                                                    uint _14993 = _14987 + _14992;
                                                    uint _15001 = asuint(asfloat(heap_ByteAddressBuffer(NonUniformResourceIndex(_14959)).Load<uint>((min(((_14993 < _14992) ? _14987 : _14993), 2147483584u) >> 2u) * 4 + 0)));
                                                    uint _15009 = asuint(asfloat(view_shifts.Load<uint>((_14963 >> 2u) * 4 + 0)));
                                                    uint _15010 = 12u + (32752u & (_15001 >> 17u));
                                                    uint _15011 = _15010 + _15009;
                                                    uint _15015 = min(((_15011 < _15009) ? _15010 : _15011), 2147483584u) >> 2u;
                                                    float2 _15022 = asfloat(uint2(heap_ByteAddressBuffer(NonUniformResourceIndex(_14959)).Load<uint>(_15015 * 4 + 0), heap_ByteAddressBuffer(NonUniformResourceIndex(_14959)).Load<uint>((_15015 + 1u) * 4 + 0)));
                                                    uint _15036 = (_14985 + (asuint(_14977.y) << 2u)) + ((((asuint(_15022.x) << 2u) & 65536u) | (65535u & asuint(_15022.y))) << 1u);
                                                    uint _15038 = _15036 + (254u & (_15001 << 1u));
                                                    uint _15039 = 2147483644u & _15038;
                                                    uint _15045 = asuint(asfloat(view_shifts.Load<uint>((_14963 >> 2u) * 4 + 0)));
                                                    uint _15046 = _15039 + _15045;
                                                    uint _15054 = asuint(asfloat(heap_ByteAddressBuffer(NonUniformResourceIndex(_14959)).Load<uint>((min(((_15046 < _15045) ? _15039 : _15046), 2147483584u) >> 2u) * 4 + 0)));
                                                    uint _15061 = _15036 + (254u & (_15001 >> 6u));
                                                    uint _15064 = 2147483644u & _15061;
                                                    uint _15069 = asuint(asfloat(view_shifts.Load<uint>((_14963 >> 2u) * 4 + 0)));
                                                    uint _15070 = _15064 + _15069;
                                                    uint _15078 = asuint(asfloat(heap_ByteAddressBuffer(NonUniformResourceIndex(_14959)).Load<uint>((min(((_15070 < _15069) ? _15064 : _15070), 2147483584u) >> 2u) * 4 + 0)));
                                                    uint _15085 = _15036 + (254u & (_15001 >> 13u));
                                                    uint _15087 = 2147483644u & _15085;
                                                    uint _15093 = asuint(asfloat(view_shifts.Load<uint>((_14963 >> 2u) * 4 + 0)));
                                                    uint _15094 = _15087 + _15093;
                                                    uint _15102 = asuint(asfloat(heap_ByteAddressBuffer(NonUniformResourceIndex(_14959)).Load<uint>((min(((_15094 < _15093) ? _15087 : _15094), 2147483584u) >> 2u) * 4 + 0)));
                                                    uint _15104 = _15102 >> 16u;
                                                    uint _15106 = 1u & (_15085 >> 1u);
                                                    _15109 = _15106;
                                                    _15110 = (1u == (1u & (_15038 >> 1u))) ? (_15054 >> 16u) : (65535u & _15054);
                                                    _15111 = _15104;
                                                    _15112 = (1u == _15106) ? _15104 : (65535u & _15102);
                                                    _15113 = (1u == (1u & (_15061 >> 1u))) ? (_15078 >> 16u) : (65535u & _15078);
                                                }
                                                else
                                                {
                                                    _15109 = _14955;
                                                    _15110 = _14915;
                                                    _15111 = _14954;
                                                    _15112 = _14427;
                                                    _15113 = _14428;
                                                }
                                                uint _15137;
                                                uint _15138;
                                                uint _15139;
                                                if (_14956)
                                                {
                                                    _15137 = _15110;
                                                    _15138 = _15112;
                                                    _15139 = _15113;
                                                }
                                                else
                                                {
                                                    uint _15117 = (2147483647u & _15111) + ((_15110 << 1u) + _15110);
                                                    uint _15120 = min(min((_15109 >> 5u), TITLE_LIMIT), NULL_SLOT);
                                                    _15137 = asuint(heap_Buffer_float4(NonUniformResourceIndex(_15120)).Load(min(_15117, 134217727u)).x);
                                                    _15138 = asuint(heap_Buffer_float4(NonUniformResourceIndex(_15120)).Load(min((2u + _15117), 134217727u)).x);
                                                    _15139 = asuint(heap_Buffer_float4(NonUniformResourceIndex(_15120)).Load(min((1u + _15117), 134217727u)).x);
                                                }
                                                uint _15144 = asuint(asfloat(table_lists.Load<uint>((_14730 >> 2u) * 4 + 0)));
                                                uint _15145 = min(_15144, NULL_SLOT);
                                                uint _15154 = asuint(asfloat(view_shifts.Load<uint>((min((min(_15144, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                                                uint _15156 = _14761 + 28u;
                                                uint _15157 = _15156 + _15154;
                                                uint _15161 = min(((_15157 < _15154) ? _15156 : _15157), 2147483584u) >> 2u;
                                                float2 _15168 = asfloat(uint2(heap_ByteAddressBuffer(_15145).Load<uint>(_15161 * 4 + 0), heap_ByteAddressBuffer(_15145).Load<uint>((_15161 + 1u) * 4 + 0)));
                                                uint _15170 = asuint(_15168.x);
                                                uint _15172 = asuint(_15168.y);
                                                uint _15178 = min(min(((_14914 << 5u) >> 5u), TITLE_LIMIT), NULL_SLOT);
                                                uint _15184 = asuint(heap_Buffer_float4(NonUniformResourceIndex(_15178)).Load(min((1u + ((_15137 + _15170) * _15172)), 134217727u)).x);
                                                uint _15187 = _15184 >> 9u;
                                                uint _15188 = _15184 >> 18u;
                                                float _15200 = exp2(float(int((_15184 >> 27u) - 24u)));
                                                precise float _15207 = _15200 * float(510u & _15184);
                                                precise float _15208 = _15200 * float(510u & _15187);
                                                precise float _15210 = _15200 * float(510u & _15188);
                                                precise float _15212 = _15207 * asfloat((1u == (1u & _15184)) ? 3212836864u : 1065353216u);
                                                precise float _15214 = asfloat((1u == (1u & _15187)) ? 3212836864u : 1065353216u) * _15208;
                                                precise float _15217 = asfloat((1u == (1u & _15188)) ? 3212836864u : 1065353216u) * _15210;
                                                precise float _15218 = _14934 * _15212;
                                                precise float _15219 = _15218 + 0.0f;
                                                precise float _15220 = _14934 * _15214;
                                                precise float _15221 = _15220 + 0.0f;
                                                precise float _15222 = _14934 * _15217;
                                                precise float _15223 = _15222 + 0.0f;
                                                uint _15227 = asuint(heap_Buffer_float4(NonUniformResourceIndex(_15178)).Load(min((1u + ((_15139 + _15170) * _15172)), 134217727u)).x);
                                                uint _15230 = _15227 >> 18u;
                                                uint _15231 = _15227 >> 9u;
                                                float _15243 = exp2(float(int((_15227 >> 27u) - 24u)));
                                                precise float _15250 = _15243 * float(510u & _15227);
                                                precise float _15251 = _15243 * float(510u & _15231);
                                                precise float _15252 = _15243 * float(510u & _15230);
                                                precise float _15256 = _15250 * asfloat((1u == (1u & _15227)) ? 3212836864u : 1065353216u);
                                                precise float _15258 = asfloat((1u == (1u & _15231)) ? 3212836864u : 1065353216u) * _15251;
                                                precise float _15260 = asfloat((1u == (1u & _15230)) ? 3212836864u : 1065353216u) * _15252;
                                                precise float _15261 = _14931 * _15256;
                                                precise float _15262 = _15261 + _15219;
                                                precise float _15263 = _14931 * _15258;
                                                precise float _15264 = _15263 + _15221;
                                                precise float _15265 = _14931 * _15260;
                                                precise float _15266 = _15265 + _15223;
                                                uint _15270 = asuint(heap_Buffer_float4(NonUniformResourceIndex(_15178)).Load(min((1u + ((_15138 + _15170) * _15172)), 134217727u)).x);
                                                uint _15272 = _15270 >> 9u;
                                                uint _15274 = _15270 >> 18u;
                                                float _15286 = exp2(float(int((_15270 >> 27u) - 24u)));
                                                precise float _15291 = _15286 * float(510u & _15272);
                                                precise float _15292 = _15286 * float(510u & _15270);
                                                precise float _15293 = _15286 * float(510u & _15274);
                                                precise float _15296 = asfloat((1u == (1u & _15272)) ? 3212836864u : 1065353216u) * _15291;
                                                precise float _15298 = _15292 * asfloat((1u == (1u & _15270)) ? 3212836864u : 1065353216u);
                                                precise float _15300 = asfloat((1u == (1u & _15274)) ? 3212836864u : 1065353216u) * _15293;
                                                precise float _15301 = _14933 * _15296;
                                                precise float _15302 = _15301 + _15264;
                                                precise float _15303 = _14933 * _15298;
                                                precise float _15304 = _15303 + _15262;
                                                precise float _15305 = _14933 * _15300;
                                                precise float _15306 = _15305 + _15266;
                                                precise float _15307 = 20.0f * _15302;
                                                precise float _15309 = 20.0f * _15304;
                                                precise float _15310 = 20.0f * _15306;
                                                precise float _15311 = _15307 * _15307;
                                                precise float _15312 = _15309 * _15309;
                                                precise float _15313 = _15312 + _15311;
                                                precise float _15314 = _15310 * _15310;
                                                precise float _15315 = _15314 + _15313;
                                                _64205 = asuint(clamp(sqrt(_15315), 0.0f, 1.0f));
                                            }
                                            _64206 = _64205;
                                        }
                                        else
                                        {
                                            _64206 = 1065353216u;
                                        }
                                        _15319 = _64206;
                                    }
                                    else
                                    {
                                        _15319 = 0u;
                                    }
                                    bool _15321 = 3u == (23u & asuint(asfloat(heap_ByteAddressBuffer(_14736).Load<uint>((min(((_14772 < _14745) ? _14761 : _14772), 2147483584u) >> 2u) * 4 + 0))));
                                    _64165 = _14424;
                                    _64169 = _14425;
                                    _64173 = _14720;
                                    _64177 = _14426;
                                    _64181 = 0u;
                                    _64185 = uint(_15321);
                                    _64189 = _15321 ? 0u : _15319;
                                    _64193 = _14433;
                                    _64197 = _14434;
                                    _64201 = _14435;
                                }
                                else
                                {
                                    _64165 = _14424;
                                    _64169 = _14425;
                                    _64173 = _14720;
                                    _64177 = _14426;
                                    _64181 = 1065353216u;
                                    _64185 = 0u;
                                    _64189 = 0u;
                                    _64193 = _14433;
                                    _64197 = _14434;
                                    _64201 = _14435;
                                }
                                _64166 = _64165;
                                _64170 = _64169;
                                _64174 = _64173;
                                _64178 = _64177;
                                _64182 = _64181;
                                _64186 = _64185;
                                _64190 = _64189;
                                _64194 = _64193;
                                _64198 = _64197;
                                _64202 = _64201;
                                _64902 = true;
                            }
                            else
                            {
                                _64166 = _917;
                                _64170 = _917;
                                _64174 = _917;
                                _64178 = _917;
                                _64182 = _917;
                                _64186 = _917;
                                _64190 = _917;
                                _64194 = _917;
                                _64198 = _917;
                                _64202 = _917;
                                _64902 = false;
                            }
                            _64167 = _64166;
                            _64171 = _64170;
                            _64175 = _64174;
                            _64179 = _64178;
                            _64183 = _64182;
                            _64187 = _64186;
                            _64191 = _64190;
                            _64195 = _64194;
                            _64199 = _64198;
                            _64203 = _64202;
                            _64840 = _64839;
                            _64903 = _64902;
                        }
                        else
                        {
                            _64167 = _917;
                            _64171 = _917;
                            _64175 = _917;
                            _64179 = _917;
                            _64183 = _917;
                            _64187 = _917;
                            _64191 = _917;
                            _64195 = _917;
                            _64199 = _917;
                            _64203 = _917;
                            _64840 = _64835;
                            _64903 = false;
                        }
                        _64168 = _64167;
                        _64172 = _64171;
                        _64176 = _64175;
                        _64180 = _64179;
                        _64184 = _64183;
                        _64188 = _64187;
                        _64192 = _64191;
                        _64196 = _64195;
                        _64200 = _64199;
                        _64204 = _64203;
                        _64841 = _64840;
                        _64904 = _64903;
                    }
                    else
                    {
                        _64168 = _917;
                        _64172 = _917;
                        _64176 = _917;
                        _64180 = _917;
                        _64184 = _917;
                        _64188 = _917;
                        _64192 = _917;
                        _64196 = _917;
                        _64200 = _917;
                        _64204 = _917;
                        _64841 = _64829;
                        _64904 = false;
                    }
                    _15327 = _64168;
                    _15328 = _64172;
                    _15329 = _64176;
                    _15330 = _64180;
                    _15331 = _64184;
                    _15332 = _64188;
                    _15333 = _64192;
                    _15334 = _64196;
                    _15335 = _64200;
                    _15336 = _64204;
                    _64842 = _64841;
                    _62001 = _64904;
                }
                else
                {
                    _15327 = 0u;
                    _15328 = 0u;
                    _15329 = 0u;
                    _15330 = 0u;
                    _15331 = 0u;
                    _15332 = 0u;
                    _15333 = 0u;
                    _15334 = _3005;
                    _15335 = _3006;
                    _15336 = _3007;
                    _64842 = false;
                    _62001 = true;
                }
                uint _63544;
                uint _63547;
                uint _63550;
                bool _64860;
                bool _64899;
                if (_62001)
                {
                    float _15337 = asfloat(_3043);
                    precise float _15338 = 0.15915493667125701904296875f * _15337;
                    bool _15339 = 0u != _15332;
                    precise float _15341 = (-0.0f) - trunc(_15338);
                    precise float _15342 = _15337 * 0.15915493667125701904296875f;
                    precise float _15343 = _15342 + _15341;
                    uint4 _15344 = WaveActiveBallot(_15339);
                    uint _15348 = uint(countbits(_15344.x) != 0u);
                    bool _15349 = _15348 != 0u;
                    precise float _15351 = _15343 - round(_15343);
                    float _15353 = (_15343 == 0.0f) ? _15343 : _15351;
                    precise float _15354 = _15353 * 6.283185482025146484375f;
                    float _15356 = abs(_15353);
                    precise float _15363 = 1.0f / ((_15356 == 0.25f) ? 0.0f : cos(_15354));
                    precise float _15364 = ((_15356 == 0.5f) ? 0.0f : sin(_15354)) * _15363;
                    float _15365 = asfloat(_15329);
                    precise float _15366 = _15365 * _15364;
                    uint _15367 = asuint(_15366);
                    uint _15406;
                    if (!(asfloat(_15333) > ((((1028443341u | _15367) & 2147483647u) == 0u) ? asfloat(1028443341u & _15367) : max(0.0500000007450580596923828125f, _15366))))
                    {
                        uint _15384 = asuint(asfloat(table_lists.Load<uint>((_397 >> 2u) * 4 + 0)));
                        bool _15386 = (_15384 >> 31u) != 0u;
                        uint _15390 = min((_15386 ? HEAP_VIEW_SLOT : _15384), NULL_SLOT);
                        bool _15402 = asuint(asfloat(uint2(_917, heap_ByteAddressBuffer(_15390).Load<uint>(((min(((_15386 ? (_15384 << 4u) : 0u) + 208u), 2147483584u) >> 2u) + 1u) * 4 + 0))).y) != 0u;
                        _15406 = ((_15348 == 0u) ? ((0u != _827) || _15402) : _15402) ? 4294967295u : 0u;
                    }
                    else
                    {
                        _15406 = 4294967295u;
                    }
                    uint4 _15407 = WaveActiveBallot(true);
                    bool _15410 = 4294967295u == _15406;
                    uint _15411 = WaveReadLaneAt(_15331, firstbitlow(_15407.x));
                    uint _15412 = uint(_15410);
                    float _15414 = asfloat(_15331);
                    uint4 _15417 = WaveActiveBallot(!(asfloat(_15411) == _15414));
                    bool _15422 = ((countbits(_15417.x) != 0u) ? 0u : 1u) == 0u;
                    bool _15423 = !_15422;
                    uint _29493;
                    uint _29494;
                    uint _29495;
                    uint _29496;
                    bool _62036;
                    bool _64859;
                    if (_201 ? (_15349 || _15423) : (_15349 || (_15410 ? _15423 : true)))
                    {
                        _29493 = _15412;
                        _29494 = _15334;
                        _29495 = _15335;
                        _29496 = _15336;
                        _64859 = _64842;
                        _62036 = true;
                    }
                    else
                    {
                        float4 _15436 = heap_Texture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((_832 >> 2u) * 4 + 0))), NULL_SLOT)).Load(int3(uint2(_99, _143), 0u));
                        uint _15445 = asuint(asfloat(table_lists.Load<uint>((_107 >> 2u) * 4 + 0)));
                        uint _15446 = min(_15445, NULL_SLOT);
                        uint _15455 = asuint(asfloat(view_shifts.Load<uint>((min((min(_15445, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                        uint _15468 = asuint(asfloat(table_lists.Load<uint>((_868 >> 2u) * 4 + 0)));
                        uint _15469 = min(_15468, NULL_SLOT);
                        uint _15478 = asuint(asfloat(view_shifts.Load<uint>((min((min(_15468, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                        uint _15495 = 40u + _15455;
                        float _15502 = asfloat(heap_ByteAddressBuffer(_15446).Load<uint>((min(((_15495 < _15455) ? 40u : _15495), 2147483584u) >> 2u) * 4 + 0));
                        uint _15503 = 44u + _15455;
                        float _15510 = asfloat(heap_ByteAddressBuffer(_15446).Load<uint>((min(((_15503 < _15455) ? 44u : _15503), 2147483584u) >> 2u) * 4 + 0));
                        uint _15511 = 48u + _15455;
                        float _15518 = asfloat(heap_ByteAddressBuffer(_15446).Load<uint>((min(((_15511 < _15455) ? 48u : _15511), 2147483584u) >> 2u) * 4 + 0));
                        uint _15522 = 68u + _15455;
                        float _15529 = asfloat(heap_ByteAddressBuffer(_15446).Load<uint>((min(((_15522 < _15455) ? 68u : _15522), 2147483584u) >> 2u) * 4 + 0));
                        uint _15530 = 72u + _15455;
                        uint _15538 = 76u + _15455;
                        float _15545 = asfloat(heap_ByteAddressBuffer(_15446).Load<uint>((min(((_15538 < _15455) ? 76u : _15538), 2147483584u) >> 2u) * 4 + 0));
                        uint _15546 = 80u + _15455;
                        float _15553 = asfloat(heap_ByteAddressBuffer(_15446).Load<uint>((min(((_15546 < _15455) ? 80u : _15546), 2147483584u) >> 2u) * 4 + 0));
                        uint _15557 = asuint(heap_Texture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((_272 >> 2u) * 4 + 0))), NULL_SLOT)).Load(int3(uint2(_99, _143), 0u)).y);
                        float4 _15558 = heap_Texture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((_888 >> 2u) * 4 + 0))), NULL_SLOT)).Load(int3(uint2(_99, _143), 0u));
                        float _15560 = _15558.x;
                        uint _15561 = asuint(_15560);
                        uint _15564 = 8u + _15455;
                        uint _15572 = 12u + _15455;
                        uint _15580 = 16u + _15455;
                        uint _15588 = 20u + _15455;
                        uint _15596 = 24u + _15455;
                        uint _15604 = 28u + _15455;
                        uint _15612 = 32u + _15455;
                        uint _15620 = 36u + _15455;
                        precise float _15628 = _15545 * _149;
                        precise float _15629 = asfloat(heap_ByteAddressBuffer(_15446).Load<uint>((min(((_15572 < _15455) ? 12u : _15572), 2147483584u) >> 2u) * 4 + 0)) + 1.0f;
                        uint _15630 = 308u + _15478;
                        float _15637 = asfloat(heap_ByteAddressBuffer(_15469).Load<uint>((min(((_15630 < _15478) ? 308u : _15630), 2147483584u) >> 2u) * 4 + 0));
                        precise float _15638 = _15628 * 2.0f;
                        precise float _15639 = _15638 + (-1.0f);
                        precise float _15640 = 255.0f * _15436.y;
                        precise float _15641 = 255.0f * _15436.z;
                        precise float _15642 = 255.0f * _15436.w;
                        uint _15646 = (uint(_15641) << 8u) | uint(_15640);
                        precise float _15654 = _15629 - heap_Texture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((_218 >> 2u) * 4 + 0))), NULL_SLOT)).Load(int3(uint2(_99, _143), 0u)).x;
                        uint _15655 = 7u & _15557;
                        precise float _15657 = 0.00024420025874860584735870361328125f * float(4095u & _15646);
                        precise float _15658 = 1.0f / _15654;
                        precise float _15660 = 0.00024420025874860584735870361328125f * float((((uint(_15642) << 16u) | _15646) >> 12u) & 4095u);
                        precise float _15661 = _15657 * 2.0f;
                        precise float _15662 = _15661 + (-1.0f);
                        precise float _15663 = _15660 * 2.0f;
                        precise float _15664 = _15663 + (-1.0f);
                        precise float _15666 = 1.0f - abs(_15662);
                        precise float _15667 = asfloat(heap_ByteAddressBuffer(_15446).Load<uint>((min(((_15564 < _15455) ? 8u : _15564), 2147483584u) >> 2u) * 4 + 0)) * _15658;
                        precise float _15670 = _15666 - abs(_15664);
                        precise float _15671 = (-0.0f) - _15670;
                        float _15677 = clamp(((asuint(_15671) & 2147483647u) == 0u) ? _15671 : max(_15671, _15671), 0.0f, 1.0f);
                        bool _15678 = _15422 && (0.0f <= _15664);
                        precise float _15683 = (-0.0f) - _15677;
                        precise float _15686 = _15664 + ((_201 ? (_15349 ? false : _15678) : (_15349 ? false : (_15410 && _15678))) ? _15683 : _15677);
                        bool _15687 = _15422 && (0.0f <= _15662);
                        precise float _15694 = _15553 * _151;
                        precise float _15695 = _15662 + ((_201 ? (_15349 ? false : _15687) : (_15349 ? false : (_15410 && _15687))) ? _15683 : _15677);
                        precise float _15696 = _15686 * _15686;
                        precise float _15699 = _15694 * (-2.0f);
                        precise float _15700 = _15699 + 1.0f;
                        precise float _15701 = _15695 * _15695;
                        precise float _15702 = _15701 + _15696;
                        bool _15703 = 1u == (3u & _15557);
                        precise float _15705 = asfloat(heap_ByteAddressBuffer(_15446).Load<uint>((min(((_15588 < _15455) ? 20u : _15588), 2147483584u) >> 2u) * 4 + 0)) * _15700;
                        precise float _15706 = asfloat(heap_ByteAddressBuffer(_15446).Load<uint>((min(((_15612 < _15455) ? 32u : _15612), 2147483584u) >> 2u) * 4 + 0)) * _15700;
                        precise float _15707 = _15510 * _15700;
                        precise float _15708 = _15670 * _15670;
                        precise float _15709 = _15708 + _15702;
                        precise float _15710 = _15637 * 0.5f;
                        uint _15711 = asuint(_15710);
                        precise float _15712 = _15502 * _15639;
                        precise float _15713 = _15712 + _15707;
                        float _15714 = rsqrt(_15709);
                        precise float _15715 = asfloat(heap_ByteAddressBuffer(_15446).Load<uint>((min(((_15604 < _15455) ? 28u : _15604), 2147483584u) >> 2u) * 4 + 0)) * _15639;
                        precise float _15716 = _15715 + _15706;
                        precise float _15717 = asfloat(heap_ByteAddressBuffer(_15446).Load<uint>((min(((_15580 < _15455) ? 16u : _15580), 2147483584u) >> 2u) * 4 + 0)) * _15639;
                        precise float _15718 = _15717 + _15705;
                        bool _15722 = _15422 && ((2u == _15655) || (_15703 || (1u == (1u & (_15557 >> 6u)))));
                        precise float _15727 = (-0.0f) - _15667;
                        float _15728 = (_201 ? (_15349 ? false : _15722) : (_15349 ? false : (_15410 && _15722))) ? _15727 : _15667;
                        uint _15729 = asuint(_15728);
                        precise float _15730 = _15560 * 2.0f;
                        precise float _15731 = _15730 + (-1.0f);
                        precise float _15732 = asfloat(heap_ByteAddressBuffer(_15446).Load<uint>((min(((_15620 < _15455) ? 36u : _15620), 2147483584u) >> 2u) * 4 + 0)) + _15716;
                        precise float _15733 = asfloat(heap_ByteAddressBuffer(_15446).Load<uint>((min(((_15596 < _15455) ? 24u : _15596), 2147483584u) >> 2u) * 4 + 0)) + _15718;
                        precise float _15735 = _15518 + _15713;
                        precise float _15736 = 5.75904178619384765625f * _15710;
                        precise float _15738 = abs(_15731) * _15731;
                        float _15739 = abs(_15728);
                        precise float _15740 = _15739 * _418;
                        uint _15741 = asuint(_15740);
                        precise float _15743 = _15739 * _15735;
                        precise float _15744 = _15743 + 0.0f;
                        precise float _15745 = _15738 * _15736;
                        uint _15746 = asuint(_15745);
                        precise float _15747 = _15739 * _15732;
                        precise float _15748 = _15747 + 0.0f;
                        precise float _15749 = _15739 * _15733;
                        precise float _15750 = _15749 + 0.0f;
                        precise float _15751 = _15740 + _15740;
                        precise float _15753 = _15670 * _15714;
                        uint _15754 = asuint(_15753);
                        precise float _15755 = _15686 * _15714;
                        uint _15756 = asuint(_15755);
                        precise float _15757 = _15695 * _15714;
                        uint _15758 = asuint(_15757);
                        bool _15759 = !(0.0f > _15728);
                        bool _15761 = _201 ? _15759 : (_15410 && _15759);
                        precise float _15762 = _15755 * _15732;
                        precise float _15765 = _15637 * (-0.5f);
                        uint _15767 = _15761 ? asuint(_15765) : _15729;
                        precise float _15768 = (-0.0f) - _15733;
                        precise float _15770 = (-0.0f) - asfloat(_15761 ? asuint(_15762) : _15741);
                        precise float _15771 = _15757 * _15768;
                        precise float _15772 = _15771 + _15770;
                        precise float _15775 = (-0.0f) - _15753;
                        precise float _15777 = _15735 * _15775;
                        precise float _15778 = _15777 + asfloat(_15761 ? asuint(_15772) : _15741);
                        precise float _15782 = _15745 * asfloat(_15761 ? asuint(_15778) : _15741);
                        uint _15784 = _15761 ? asuint(_15782) : _15741;
                        float _15785 = abs(_15745);
                        uint _15788 = asuint(_15785) | _15711;
                        float _15795 = asfloat(_15784);
                        float _15796 = asfloat(_15767);
                        float _15797 = min(_15795, _15796);
                        precise float _15814 = 0.5f * asfloat(_15761 ? asuint(((_15788 & 2147483647u) == 0u) ? asfloat(_15788) : min(_15785, _15710)) : _15746);
                        precise float _15820 = 1.5f * abs(asfloat(_15761 ? asuint(((((_15784 & 2147483647u) > 2139095040u) || ((_15767 & 2147483647u) > 2139095040u)) || ((_15711 & 2147483647u) > 2139095040u)) ? min(_15797, _15710) : max(_15797, min(max(_15795, _15796), _15710))) : _15711));
                        precise float _15821 = _15820 + asfloat(_15761 ? asuint(_15814) : _15746);
                        uint _15828 = asuint(asfloat(table_lists.Load<uint>((_1181 >> 2u) * 4 + 0)));
                        uint _15829 = min(_15828, NULL_SLOT);
                        uint _15838 = asuint(asfloat(view_shifts.Load<uint>((min((min(_15828, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                        uint _15843 = asuint(asfloat(table_lists.Load<uint>((_901 >> 2u) * 4 + 0)));
                        bool _15845 = (_15843 >> 31u) != 0u;
                        uint _15848 = _15845 ? (_15843 << 4u) : 0u;
                        uint _15849 = min((_15845 ? HEAP_VIEW_SLOT : _15843), NULL_SLOT);
                        uint _15853 = min((_15848 + 528u), 2147483584u) >> 2u;
                        float4 _15866 = asfloat(uint4(heap_ByteAddressBuffer(_15849).Load<uint>(_15853 * 4 + 0), heap_ByteAddressBuffer(_15849).Load<uint>((_15853 + 1u) * 4 + 0), heap_ByteAddressBuffer(_15849).Load<uint>((_15853 + 2u) * 4 + 0), heap_ByteAddressBuffer(_15849).Load<uint>((_15853 + 3u) * 4 + 0)));
                        uint _15873 = min((_15848 + 544u), 2147483584u) >> 2u;
                        float4 _15886 = asfloat(uint4(heap_ByteAddressBuffer(_15849).Load<uint>(_15873 * 4 + 0), heap_ByteAddressBuffer(_15849).Load<uint>((_15873 + 1u) * 4 + 0), heap_ByteAddressBuffer(_15849).Load<uint>((_15873 + 2u) * 4 + 0), heap_ByteAddressBuffer(_15849).Load<uint>((_15873 + 3u) * 4 + 0)));
                        precise float _15891 = _1256 * _15750;
                        precise float _15892 = _1257 * _15748;
                        precise float _15893 = _15892 + _15891;
                        precise float _15894 = _1258 * _15744;
                        precise float _15895 = _15894 + _15893;
                        uint _15896 = 580u + _15838;
                        uint _15904 = 584u + _15838;
                        precise float _15912 = _15866.x * _15750;
                        precise float _15913 = _15886.x * _15750;
                        precise float _15914 = _15866.y * _15748;
                        precise float _15915 = _15914 + _15912;
                        precise float _15916 = _15886.y * _15748;
                        precise float _15917 = _15916 + _15913;
                        precise float _15918 = _15866.z * _15744;
                        precise float _15919 = _15918 + _15915;
                        precise float _15920 = _15886.z * _15744;
                        precise float _15921 = _15920 + _15917;
                        precise float _15922 = _15866.w + _15919;
                        precise float _15923 = _15886.w + _15921;
                        precise float _15924 = _1259 + _15895;
                        precise float _15925 = _15922 * 2.0f;
                        precise float _15926 = _15925 + (-1.0f);
                        precise float _15928 = _15923 * 2.0f;
                        precise float _15929 = _15928 + (-1.0f);
                        uint _15935 = 2147483647u & asuint(_15926);
                        uint _15936 = 2147483647u & asuint(_15929);
                        bool _15938 = (!(abs(_15926) > 1.0f)) ? (!(!(abs(_15929) > 1.0f))) : true;
                        uint _15976;
                        uint _15977;
                        uint _15978;
                        uint _15979;
                        if (_201 ? _15938 : (_15410 ? _15938 : true))
                        {
                            _15976 = 0u;
                            _15977 = 0u;
                            _15978 = 0u;
                            _15979 = 1065353216u;
                        }
                        else
                        {
                            precise float _15962 = (-0.89999997615814208984375f) + ((((_15935 | _15936) & 2147483647u) == 0u) ? asfloat(_15935 & _15936) : max(asfloat(_15935), asfloat(_15936)));
                            precise float _15963 = 10.0f * _15962;
                            float4 _15968 = heap_Texture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((min((((_205 + 1248u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0))), NULL_SLOT)).SampleLevel(_62, float2(_15922, _15923), 1.0f);
                            _15976 = asuint(_15968.x);
                            _15977 = asuint(_15968.y);
                            _15978 = asuint(_15968.z);
                            _15979 = asuint(clamp(_15963, 0.0f, 1.0f));
                        }
                        precise float _15990 = (-0.0f) - asfloat(_15976);
                        precise float _15991 = _15924 * asfloat(_15977);
                        precise float _15992 = _15991 + _15990;
                        bool _15994 = _15422 && (1u == (1u & (_15557 >> 3u)));
                        uint _15999 = (_201 ? (_15349 ? false : _15994) : (_15349 ? false : (_15410 && _15994))) ? 1065353216u : 0u;
                        float _16003 = ((asuint(_15992) & 2147483647u) == 0u) ? 0.0f : max(0.0f, _15992);
                        uint _16007 = _15978 | asuint(_16003);
                        precise float _16012 = (-1.44269502162933349609375f) * (((_16007 & 2147483647u) == 0u) ? asfloat(_16007) : min(asfloat(_15978), _16003));
                        float4 _16013 = heap_Texture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((_1358 >> 2u) * 4 + 0))), NULL_SLOT)).Load(int3(uint2(_99, _143), 0u));
                        float _16015 = _16013.x;
                        uint _16016 = asuint(_16015);
                        precise float _16018 = asfloat(heap_ByteAddressBuffer(_15829).Load<uint>((min(((_15904 < _15838) ? 584u : _15904), 2147483584u) >> 2u) * 4 + 0)) + exp2(_16012);
                        float _16019 = clamp(_16018, 0.0f, 1.0f);
                        precise float _16020 = asfloat(heap_ByteAddressBuffer(_15829).Load<uint>((min(((_15896 < _15838) ? 580u : _15896), 2147483584u) >> 2u) * 4 + 0)) - _16019;
                        uint _16025 = asuint(asfloat(table_lists.Load<uint>((_397 >> 2u) * 4 + 0)));
                        bool _16027 = (_16025 >> 31u) != 0u;
                        uint _16031 = min((_16027 ? HEAP_VIEW_SLOT : _16025), NULL_SLOT);
                        uint _16035 = min(((_16027 ? (_16025 << 4u) : 0u) + 176u), 2147483584u) >> 2u;
                        float4 _16043 = asfloat(uint4(_917, _917, heap_ByteAddressBuffer(_16031).Load<uint>((_16035 + 2u) * 4 + 0), heap_ByteAddressBuffer(_16031).Load<uint>((_16035 + 3u) * 4 + 0)));
                        float _16045 = _16043.w;
                        precise float _16047 = asfloat(_15979) * _16020;
                        precise float _16048 = _16047 + _16019;
                        precise float _16049 = _16043.z - _16045;
                        precise float _16050 = _16048 * _16049;
                        precise float _16051 = _16050 + _16045;
                        float _16060 = (((_15999 | _16016) & 2147483647u) == 0u) ? asfloat(_15999 & _16016) : max(asfloat(_15999), _16015);
                        bool _16061 = 0.0f < _16060;
                        bool _16062 = !_16061;
                        uint _16097;
                        if (_201 ? _16062 : (_15410 ? _16062 : true))
                        {
                            _16097 = asuint(_16051);
                        }
                        else
                        {
                            uint _16069 = asuint(asfloat(table_lists.Load<uint>((_397 >> 2u) * 4 + 0)));
                            bool _16071 = (_16069 >> 31u) != 0u;
                            uint _16075 = min((_16071 ? HEAP_VIEW_SLOT : _16069), NULL_SLOT);
                            uint _16079 = min(((_16071 ? (_16069 << 4u) : 0u) + 192u), 2147483584u) >> 2u;
                            float4 _16087 = asfloat(uint4(_917, _917, heap_ByteAddressBuffer(_16075).Load<uint>((_16079 + 2u) * 4 + 0), heap_ByteAddressBuffer(_16075).Load<uint>((_16079 + 3u) * 4 + 0)));
                            float _16089 = _16087.w;
                            precise float _16090 = _16087.z - _16089;
                            precise float _16091 = _16048 * _16090;
                            precise float _16092 = _16091 + _16089;
                            precise float _16093 = _16092 - _16051;
                            precise float _16094 = _16060 * _16093;
                            precise float _16095 = _16094 + _16051;
                            _16097 = asuint(_16095);
                        }
                        float _16108 = asfloat(_16097);
                        precise float _16109 = (-0.0f) - _16108;
                        precise float _16110 = _16109 * _16108;
                        precise float _16111 = _16110 + 1.0f;
                        uint _16118 = asuint(heap_Buffer_float4(min(asuint(asfloat(table_lists.Load<uint>((_1514 >> 2u) * 4 + 0))), NULL_SLOT)).Load(min((((16256u & (_143 << 7u)) | (127u & _99)) | _1528), 134217727u)).x);
                        float _16126 = float((_16118 >> 16u) & 255u);
                        uint _16127 = asuint(_16126);
                        float _16128 = sqrt(_16111);
                        precise float _16129 = 0.5f + float(_16118 & 255u);
                        precise float _16130 = 0.5f + float((_16118 >> 8u) & 255u);
                        precise float _16131 = 0.00390625f * _16129;
                        precise float _16132 = 0.00390625f * _16130;
                        precise float _16133 = 0.5f + _16126;
                        precise float _16134 = _16131 * 2.0f;
                        precise float _16135 = _16134 + (-1.0f);
                        uint _16136 = asuint(_16135);
                        precise float _16137 = _16132 * 2.0f;
                        precise float _16138 = _16137 + (-1.0f);
                        precise float _16140 = 0.00390625f * _16133;
                        bool _16143 = abs(_16135) > abs(_16138);
                        bool _16145 = _201 ? _16143 : (_15410 && _16143);
                        precise float _16146 = 1.0f / _16135;
                        precise float _16150 = _16138 * asfloat(_16145 ? asuint(_16146) : _16127);
                        uint _16152 = _16145 ? asuint(_16150) : asuint(_16138);
                        float _16153 = asfloat(_16152);
                        precise float _16154 = 0.785398185253143310546875f * _16153;
                        uint _16156 = _16145 ? asuint(_16154) : _16127;
                        bool _16157 = !_16143;
                        bool _16159 = _201 ? _16157 : (_15410 && _16157);
                        precise float _16160 = 1.0f / _16153;
                        precise float _16164 = _16135 * asfloat(_16159 ? asuint(_16160) : _16156);
                        precise float _16168 = asfloat(_16159 ? asuint(_16164) : _16136) * (-0.785398185253143310546875f);
                        precise float _16169 = _16168 + 1.57079637050628662109375f;
                        float _16197 = asfloat(_16159 ? asuint(_16169) : _16156);
                        precise float _16198 = 0.15915493667125701904296875f * _16197;
                        precise float _16199 = 255.0f * _15558.z;
                        precise float _16200 = 255.0f * _15558.w;
                        precise float _16204 = (-0.0f) - trunc(_16198);
                        precise float _16205 = _16197 * 0.15915493667125701904296875f;
                        precise float _16206 = _16205 + _16204;
                        precise float _16208 = _16206 - round(_16206);
                        float _16210 = (_16206 == 0.0f) ? _16206 : _16208;
                        precise float _16211 = _16210 * 6.283185482025146484375f;
                        float _16213 = abs(_16210);
                        float4 _16223 = heap_Texture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((_1621 >> 2u) * 4 + 0))), NULL_SLOT)).Load(int3(uint2(_99, _143), 0u));
                        uint _16228 = asuint(_16223.z);
                        float _16229 = _16223.w;
                        uint _16230 = asuint(_16229);
                        uint _16238 = asuint(asfloat(table_lists.Load<uint>((_1674 >> 2u) * 4 + 0)));
                        bool _16240 = (_16238 >> 31u) != 0u;
                        uint _16243 = _16240 ? (_16238 << 4u) : 0u;
                        uint _16244 = min((_16240 ? HEAP_VIEW_SLOT : _16238), NULL_SLOT);
                        uint _16248 = min((_16243 + 208u), 2147483584u) >> 2u;
                        float3 _16258 = asfloat(uint3(heap_ByteAddressBuffer(_16244).Load<uint>(_16248 * 4 + 0), heap_ByteAddressBuffer(_16244).Load<uint>((_16248 + 1u) * 4 + 0), heap_ByteAddressBuffer(_16244).Load<uint>((_16248 + 2u) * 4 + 0)));
                        uint _16264 = min((_16243 + 224u), 2147483584u) >> 2u;
                        float3 _16274 = asfloat(uint3(heap_ByteAddressBuffer(_16244).Load<uint>(_16264 * 4 + 0), heap_ByteAddressBuffer(_16244).Load<uint>((_16264 + 1u) * 4 + 0), heap_ByteAddressBuffer(_16244).Load<uint>((_16264 + 2u) * 4 + 0)));
                        float _16278 = asfloat(_16159 ? _16152 : _16136);
                        precise float _16279 = _16278 * ((_16213 == 0.5f) ? 0.0f : sin(_16211));
                        precise float _16280 = _16278 * ((_16213 == 0.25f) ? 0.0f : cos(_16211));
                        precise float _16281 = _16128 * _16279;
                        precise float _16282 = _16128 * _16280;
                        precise float _16283 = _16281 * _16281;
                        precise float _16284 = _16282 * _16282;
                        precise float _16285 = _16284 + _16283;
                        precise float _16286 = _16274.x * _16281;
                        precise float _16287 = 1.0f - _16285;
                        precise float _16288 = _16258.x * _16282;
                        precise float _16289 = _16288 + _16286;
                        float _16290 = sqrt(_16287);
                        precise float _16291 = _16274.y * _16281;
                        precise float _16292 = _16274.z * _16281;
                        precise float _16293 = _16258.y * _16282;
                        precise float _16294 = _16293 + _16291;
                        precise float _16295 = _16258.z * _16282;
                        precise float _16296 = _16295 + _16292;
                        precise float _16297 = _1738 * _16290;
                        precise float _16298 = _16297 + _16289;
                        uint _16299 = asuint(_16298);
                        precise float _16300 = _16290 * _1742;
                        precise float _16301 = _16300 + _16294;
                        uint _16302 = asuint(_16301);
                        precise float _16303 = 255.0f * heap_Texture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((_1595 >> 2u) * 4 + 0))), NULL_SLOT)).Load(int3(uint2(_99, _143), 0u)).w;
                        precise float _16308 = _1751 * _16290;
                        precise float _16309 = _16308 + _16296;
                        uint _16310 = asuint(_16309);
                        uint _16311 = 31u & uint(_16303);
                        bool _16312 = 0u != _16311;
                        bool _16313 = !_16312;
                        uint _16496;
                        if (_201 ? _16313 : (_15410 ? _16313 : true))
                        {
                            _16496 = 0u;
                        }
                        else
                        {
                            bool _16316 = 1u != _16311;
                            bool _16317 = !_16316;
                            uint _64164;
                            if (_201 ? _16317 : (_15410 ? _16317 : true))
                            {
                                _64164 = 1u;
                            }
                            else
                            {
                                bool _16320 = 2u != _16311;
                                bool _16321 = !_16320;
                                uint _64163;
                                if (_201 ? _16321 : (_15410 ? _16321 : true))
                                {
                                    _64163 = 4u;
                                }
                                else
                                {
                                    bool _16324 = 3u != _16311;
                                    bool _16325 = !_16324;
                                    uint _64162;
                                    if (_201 ? _16325 : (_15410 ? _16325 : true))
                                    {
                                        _64162 = 2u;
                                    }
                                    else
                                    {
                                        bool _16328 = 4u != _16311;
                                        bool _16329 = !_16328;
                                        uint _64161;
                                        if (_201 ? _16329 : (_15410 ? _16329 : true))
                                        {
                                            _64161 = 64u;
                                        }
                                        else
                                        {
                                            bool _16332 = 5u != _16311;
                                            bool _16333 = !_16332;
                                            uint _64160;
                                            if (_201 ? _16333 : (_15410 ? _16333 : true))
                                            {
                                                _64160 = 16u;
                                            }
                                            else
                                            {
                                                bool _16336 = 6u != _16311;
                                                bool _16337 = !_16336;
                                                uint _64159;
                                                if (_201 ? _16337 : (_15410 ? _16337 : true))
                                                {
                                                    _64159 = 128u;
                                                }
                                                else
                                                {
                                                    bool _16340 = 7u != _16311;
                                                    bool _16341 = !_16340;
                                                    uint _64158;
                                                    if (_201 ? _16341 : (_15410 ? _16341 : true))
                                                    {
                                                        _64158 = 8u;
                                                    }
                                                    else
                                                    {
                                                        bool _16344 = 8u != _16311;
                                                        bool _16345 = !_16344;
                                                        uint _64157;
                                                        if (_201 ? _16345 : (_15410 ? _16345 : true))
                                                        {
                                                            _64157 = 4096u;
                                                        }
                                                        else
                                                        {
                                                            bool _16348 = 9u != _16311;
                                                            bool _16349 = !_16348;
                                                            uint _64156;
                                                            if (_201 ? _16349 : (_15410 ? _16349 : true))
                                                            {
                                                                _64156 = 512u;
                                                            }
                                                            else
                                                            {
                                                                bool _16352 = 10u != _16311;
                                                                bool _16353 = !_16352;
                                                                uint _64155;
                                                                if (_201 ? _16353 : (_15410 ? _16353 : true))
                                                                {
                                                                    _64155 = 16384u;
                                                                }
                                                                else
                                                                {
                                                                    bool _16356 = 11u != _16311;
                                                                    bool _16357 = !_16356;
                                                                    uint _64154;
                                                                    if (_201 ? _16357 : (_15410 ? _16357 : true))
                                                                    {
                                                                        _64154 = 32768u;
                                                                    }
                                                                    else
                                                                    {
                                                                        bool _16360 = 12u != _16311;
                                                                        bool _16361 = !_16360;
                                                                        uint _64153;
                                                                        if (_201 ? _16361 : (_15410 ? _16361 : true))
                                                                        {
                                                                            _64153 = 98304u;
                                                                        }
                                                                        else
                                                                        {
                                                                            bool _16364 = 28u != _16311;
                                                                            bool _16365 = !_16364;
                                                                            uint _64152;
                                                                            if (_201 ? _16365 : (_15410 ? _16365 : true))
                                                                            {
                                                                                _64152 = 262144u;
                                                                            }
                                                                            else
                                                                            {
                                                                                bool _16368 = 29u != _16311;
                                                                                bool _16369 = !_16368;
                                                                                uint _64151;
                                                                                if (_201 ? _16369 : (_15410 ? _16369 : true))
                                                                                {
                                                                                    _64151 = 8224u;
                                                                                }
                                                                                else
                                                                                {
                                                                                    bool _16372 = 13u != _16311;
                                                                                    bool _16373 = !_16372;
                                                                                    uint _64150;
                                                                                    if (_201 ? _16373 : (_15410 ? _16373 : true))
                                                                                    {
                                                                                        _64150 = 5u;
                                                                                    }
                                                                                    else
                                                                                    {
                                                                                        bool _16376 = 14u != _16311;
                                                                                        bool _16377 = !_16376;
                                                                                        uint _64149;
                                                                                        if (_201 ? _16377 : (_15410 ? _16377 : true))
                                                                                        {
                                                                                            _64149 = 32769u;
                                                                                        }
                                                                                        else
                                                                                        {
                                                                                            bool _16380 = 15u != _16311;
                                                                                            bool _16381 = !_16380;
                                                                                            uint _64148;
                                                                                            if (_201 ? _16381 : (_15410 ? _16381 : true))
                                                                                            {
                                                                                                _64148 = 98305u;
                                                                                            }
                                                                                            else
                                                                                            {
                                                                                                bool _16384 = 16u != _16311;
                                                                                                bool _16385 = !_16384;
                                                                                                uint _64147;
                                                                                                if (_201 ? _16385 : (_15410 ? _16385 : true))
                                                                                                {
                                                                                                    _64147 = 3u;
                                                                                                }
                                                                                                else
                                                                                                {
                                                                                                    bool _16388 = 17u != _16311;
                                                                                                    bool _16389 = !_16388;
                                                                                                    uint _64146;
                                                                                                    if (_201 ? _16389 : (_15410 ? _16389 : true))
                                                                                                    {
                                                                                                        _64146 = 4097u;
                                                                                                    }
                                                                                                    else
                                                                                                    {
                                                                                                        bool _16392 = 18u != _16311;
                                                                                                        bool _16393 = !_16392;
                                                                                                        uint _64145;
                                                                                                        if (_201 ? _16393 : (_15410 ? _16393 : true))
                                                                                                        {
                                                                                                            _64145 = 12u;
                                                                                                        }
                                                                                                        else
                                                                                                        {
                                                                                                            bool _16396 = 19u != _16311;
                                                                                                            bool _16397 = !_16396;
                                                                                                            uint _64144;
                                                                                                            if (_201 ? _16397 : (_15410 ? _16397 : true))
                                                                                                            {
                                                                                                                _64144 = 44u;
                                                                                                            }
                                                                                                            else
                                                                                                            {
                                                                                                                bool _16400 = 20u != _16311;
                                                                                                                bool _16401 = !_16400;
                                                                                                                uint _64143;
                                                                                                                if (_201 ? _16401 : (_15410 ? _16401 : true))
                                                                                                                {
                                                                                                                    _64143 = 10u;
                                                                                                                }
                                                                                                                else
                                                                                                                {
                                                                                                                    bool _16404 = 21u != _16311;
                                                                                                                    bool _16405 = !_16404;
                                                                                                                    uint _64142;
                                                                                                                    if (_201 ? _16405 : (_15410 ? _16405 : true))
                                                                                                                    {
                                                                                                                        _64142 = 1058u;
                                                                                                                    }
                                                                                                                    else
                                                                                                                    {
                                                                                                                        bool _16408 = 22u != _16311;
                                                                                                                        bool _16409 = !_16408;
                                                                                                                        uint _64141;
                                                                                                                        if (_201 ? _16409 : (_15410 ? _16409 : true))
                                                                                                                        {
                                                                                                                            _64141 = 1570u;
                                                                                                                        }
                                                                                                                        else
                                                                                                                        {
                                                                                                                            bool _16412 = 23u != _16311;
                                                                                                                            bool _16413 = !_16412;
                                                                                                                            uint _64140;
                                                                                                                            if (_201 ? _16413 : (_15410 ? _16413 : true))
                                                                                                                            {
                                                                                                                                _64140 = 576u;
                                                                                                                            }
                                                                                                                            else
                                                                                                                            {
                                                                                                                                bool _16416 = 24u != _16311;
                                                                                                                                uint _16419 = (_201 ? _16416 : (_15410 && _16416)) ? 33280u : 32832u;
                                                                                                                                bool _16420 = 25u != _16311;
                                                                                                                                bool _16422 = _16416 && _16420;
                                                                                                                                bool _16424 = _201 ? _16422 : (_15410 && _16422);
                                                                                                                                bool _16453 = _15422 && (_16312 && (_16316 && (_16320 && (_16324 && (_16328 && (_16332 && (_16336 && (_16340 && (_16344 && (_16348 && (_16352 && (_16356 && (_16360 && (_16364 && (_16368 && (_16372 && (_16376 && (_16380 && (_16384 && (_16388 && (_16392 && (_16396 && (_16400 && (_16404 && (_16408 && (_16412 && (_16416 && (_16420 && (27u == _16311)))))))))))))))))))))))))))));
                                                                                                                                bool _16489 = _15422 && (_16312 && (_16316 && (_16320 && (_16324 && (_16328 && (_16332 && (_16336 && (_16340 && (_16344 && (_16348 && (_16352 && (_16356 && (_16360 && (_16364 && (_16368 && (_16372 && (_16376 && (_16380 && (_16384 && (_16388 && (_16392 && (_16396 && (_16400 && (_16404 && (_16408 && (_16412 && (_16416 && (_16420 && (26u != _16311)))))))))))))))))))))))))))));
                                                                                                                                _64140 = _16424 ? ((_201 ? (_15349 ? false : _16489) : (_15349 ? false : (_15410 && _16489))) ? (_16424 ? ((_201 ? (_15349 ? false : _16453) : (_15349 ? false : (_15410 && _16453))) ? 135184u : 0u) : _16419) : 135168u) : _16419;
                                                                                                                            }
                                                                                                                            _64141 = _64140;
                                                                                                                        }
                                                                                                                        _64142 = _64141;
                                                                                                                    }
                                                                                                                    _64143 = _64142;
                                                                                                                }
                                                                                                                _64144 = _64143;
                                                                                                            }
                                                                                                            _64145 = _64144;
                                                                                                        }
                                                                                                        _64146 = _64145;
                                                                                                    }
                                                                                                    _64147 = _64146;
                                                                                                }
                                                                                                _64148 = _64147;
                                                                                            }
                                                                                            _64149 = _64148;
                                                                                        }
                                                                                        _64150 = _64149;
                                                                                    }
                                                                                    _64151 = _64150;
                                                                                }
                                                                                _64152 = _64151;
                                                                            }
                                                                            _64153 = _64152;
                                                                        }
                                                                        _64154 = _64153;
                                                                    }
                                                                    _64155 = _64154;
                                                                }
                                                                _64156 = _64155;
                                                            }
                                                            _64157 = _64156;
                                                        }
                                                        _64158 = _64157;
                                                    }
                                                    _64159 = _64158;
                                                }
                                                _64160 = _64159;
                                            }
                                            _64161 = _64160;
                                        }
                                        _64162 = _64161;
                                    }
                                    _64163 = _64162;
                                }
                                _64164 = _64163;
                            }
                            _16496 = _64164;
                        }
                        precise float _16497 = _15529 + (-1.0f);
                        float _16498 = float(int(_99));
                        precise float _16499 = asfloat(heap_ByteAddressBuffer(_15446).Load<uint>((min(((_15530 < _15455) ? 72u : _15530), 2147483584u) >> 2u) * 4 + 0)) + (-1.0f);
                        float _16500 = float(int(_143));
                        uint _16506 = min(asuint(asfloat(table_lists.Load<uint>((_1608 >> 2u) * 4 + 0))), NULL_SLOT);
                        uint _16518 = uint(int(_16497));
                        uint _16519 = uint(int(_16499));
                        bool _16520 = _15422 && (_16498 == _16497);
                        uint _16525 = (_201 ? (_15349 ? false : _16520) : (_15349 ? false : (_15410 && _16520))) ? 4294967295u : 1u;
                        uint _16528 = (int(_143) < int(0u)) ? _143 : 0u;
                        uint _16530 = (int(_143) > int(0u)) ? _143 : 0u;
                        uint _16532 = (int(_16530) < int(_16519)) ? _16530 : _16519;
                        precise float _16535 = 0.5f + _16500;
                        precise float _16536 = 0.5f + _16498;
                        uint _16537 = _16525 + _99;
                        bool _16538 = _15422 && (_16500 == _16499);
                        uint _16543 = (_201 ? (_15349 ? false : _16538) : (_15349 ? false : (_15410 && _16538))) ? 4294967295u : 1u;
                        precise float _16545 = _15629 - asfloat(2147483647u & asuint(heap_Texture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((_1608 >> 2u) * 4 + 0))), NULL_SLOT)).Load(int3(uint2(_99, _143), 0u)).x));
                        precise float _16546 = _15553 * _16535;
                        precise float _16547 = _15545 * _16536;
                        uint _16549 = (int(_16537) < int(0u)) ? _16537 : 0u;
                        uint _16551 = (int(_16537) > int(0u)) ? _16537 : 0u;
                        uint _16553 = (int(_16551) < int(_16518)) ? _16551 : _16518;
                        uint _16556 = _16543 + _143;
                        uint _16558 = (int(_99) < int(0u)) ? _99 : 0u;
                        uint _16560 = (int(_99) > int(0u)) ? _99 : 0u;
                        uint _16562 = (int(_16560) < int(_16518)) ? _16560 : _16518;
                        float _16565 = float(int(_16543));
                        float _16566 = float(int(_16525));
                        precise float _16567 = _16546 * (-2.0f);
                        precise float _16568 = _16567 + 1.0f;
                        uint _16570 = (int(_16556) < int(0u)) ? _16556 : 0u;
                        uint _16572 = (int(_16556) > int(0u)) ? _16556 : 0u;
                        uint _16574 = (int(_16572) < int(_16519)) ? _16572 : _16519;
                        precise float _16580 = _16565 + _16565;
                        precise float _16581 = 1.0f / _16545;
                        precise float _16582 = 0.0f * _15553;
                        precise float _16583 = _16582 + _16568;
                        float4 _16587 = heap_Texture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((_1891 >> 2u) * 4 + 0))), NULL_SLOT)).Load(int3(uint2(_99, _143), 0u));
                        uint _16597 = asuint(asfloat(table_lists.Load<uint>((_107 >> 2u) * 4 + 0)));
                        uint _16598 = min(_16597, NULL_SLOT);
                        uint _16607 = asuint(asfloat(view_shifts.Load<uint>((min((min(_16597, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                        uint _16608 = 8u + _16607;
                        float _16615 = asfloat(heap_ByteAddressBuffer(_16598).Load<uint>((min(((_16608 < _16607) ? 8u : _16608), 2147483584u) >> 2u) * 4 + 0));
                        uint _16616 = 16u + _16607;
                        float _16623 = asfloat(heap_ByteAddressBuffer(_16598).Load<uint>((min(((_16616 < _16607) ? 16u : _16616), 2147483584u) >> 2u) * 4 + 0));
                        uint _16624 = 20u + _16607;
                        float _16631 = asfloat(heap_ByteAddressBuffer(_16598).Load<uint>((min(((_16624 < _16607) ? 20u : _16624), 2147483584u) >> 2u) * 4 + 0));
                        uint _16632 = 24u + _16607;
                        float _16639 = asfloat(heap_ByteAddressBuffer(_16598).Load<uint>((min(((_16632 < _16607) ? 24u : _16632), 2147483584u) >> 2u) * 4 + 0));
                        uint _16640 = 28u + _16607;
                        float _16647 = asfloat(heap_ByteAddressBuffer(_16598).Load<uint>((min(((_16640 < _16607) ? 28u : _16640), 2147483584u) >> 2u) * 4 + 0));
                        uint _16648 = 32u + _16607;
                        float _16655 = asfloat(heap_ByteAddressBuffer(_16598).Load<uint>((min(((_16648 < _16607) ? 32u : _16648), 2147483584u) >> 2u) * 4 + 0));
                        uint _16656 = 36u + _16607;
                        float _16663 = asfloat(heap_ByteAddressBuffer(_16598).Load<uint>((min(((_16656 < _16607) ? 36u : _16656), 2147483584u) >> 2u) * 4 + 0));
                        precise float _16664 = (-0.0f) - _16580;
                        precise float _16665 = _15553 * _16664;
                        precise float _16666 = _16665 + _16568;
                        precise float _16667 = _16547 * 2.0f;
                        precise float _16668 = _16667 + (-1.0f);
                        precise float _16669 = _16566 + _16566;
                        precise float _16670 = _15545 * _16669;
                        precise float _16671 = _16670 + _16668;
                        precise float _16672 = (-0.0f) - _15545;
                        precise float _16673 = 0.0f * _16672;
                        precise float _16674 = _16673 + _16668;
                        precise float _16675 = _16631 * _16666;
                        precise float _16676 = _16655 * _16666;
                        precise float _16677 = _15510 * _16666;
                        precise float _16678 = _16615 * _16581;
                        precise float _16679 = _16655 * _16583;
                        precise float _16680 = _16623 * _16674;
                        precise float _16681 = _16680 + _16675;
                        precise float _16682 = _16647 * _16674;
                        precise float _16683 = _16682 + _16676;
                        precise float _16684 = _15502 * _16674;
                        precise float _16685 = _16684 + _16677;
                        precise float _16686 = _15733 * _16678;
                        precise float _16687 = _16686 + 0.0f;
                        precise float _16688 = _15732 * _16678;
                        precise float _16689 = _16688 + 0.0f;
                        precise float _16690 = _15735 * _16678;
                        precise float _16691 = _16690 + 0.0f;
                        precise float _16692 = _16631 * _16583;
                        precise float _16693 = _15510 * _16583;
                        precise float _16694 = _16647 * _16671;
                        precise float _16695 = _16694 + _16679;
                        precise float _16696 = _15518 + _16685;
                        precise float _16697 = _16623 * _16671;
                        precise float _16698 = _16697 + _16692;
                        precise float _16699 = _15502 * _16671;
                        precise float _16700 = _16699 + _16693;
                        precise float _16701 = _16639 + _16681;
                        precise float _16702 = _16639 + _16698;
                        precise float _16704 = _15629 - abs(heap_Texture2D_float4(_16506).Load(int3(uint2((int(_16549) > int(_16553)) ? _16549 : _16553, (int(_16528) > int(_16532)) ? _16528 : _16532), 0u)).x);
                        precise float _16705 = _16663 + _16695;
                        uint _16706 = asuint(_16705);
                        precise float _16708 = _15629 - abs(heap_Texture2D_float4(_16506).Load(int3(uint2((int(_16558) > int(_16562)) ? _16558 : _16562, (int(_16570) > int(_16574)) ? _16570 : _16574), 0u)).x);
                        precise float _16709 = 255.0f * _16587.x;
                        precise float _16710 = 255.0f * _16587.y;
                        precise float _16711 = 1.0f / _16704;
                        precise float _16712 = 255.0f * _16587.z;
                        precise float _16713 = _15518 + _16700;
                        precise float _16716 = 1.0f / _16708;
                        uint _16719 = (uint(_16710) << 8u) | uint(_16709);
                        precise float _16720 = _16615 * _16711;
                        precise float _16721 = _16663 + _16683;
                        precise float _16724 = _16615 * _16716;
                        precise float _16726 = (-0.0f) - _16691;
                        precise float _16727 = _16720 * _16713;
                        precise float _16728 = _16727 + _16726;
                        precise float _16731 = (-0.0f) - _16687;
                        precise float _16732 = _16724 * _16701;
                        precise float _16733 = _16732 + _16731;
                        precise float _16735 = _16720 * _16702;
                        precise float _16736 = _16735 + _16731;
                        precise float _16737 = (-0.0f) - _16689;
                        precise float _16738 = _16720 * _16705;
                        precise float _16739 = _16738 + _16737;
                        precise float _16740 = _16724 * _16696;
                        precise float _16741 = _16740 + _16726;
                        precise float _16742 = _16728 * _16733;
                        precise float _16743 = 0.00024420025874860584735870361328125f * float(4095u & _16719);
                        precise float _16744 = _16724 * _16721;
                        precise float _16745 = _16744 + _16737;
                        precise float _16746 = _16739 * _16741;
                        precise float _16747 = (-0.0f) - _16742;
                        precise float _16748 = _16736 * _16741;
                        precise float _16749 = _16748 + _16747;
                        precise float _16751 = _16736 * _16745;
                        precise float _16752 = _16743 * 2.0f;
                        precise float _16753 = _16752 + (-1.0f);
                        precise float _16754 = (-0.0f) - _16746;
                        precise float _16755 = _16728 * _16745;
                        precise float _16756 = _16755 + _16754;
                        precise float _16757 = _16749 * _16749;
                        precise float _16758 = 0.00024420025874860584735870361328125f * float((((uint(_16712) << 16u) | _16719) >> 12u) & 4095u);
                        precise float _16759 = (-0.0f) - _16751;
                        precise float _16760 = _16739 * _16733;
                        precise float _16761 = _16760 + _16759;
                        precise float _16762 = _16756 * _16756;
                        precise float _16763 = _16762 + _16757;
                        precise float _16764 = _16758 * 2.0f;
                        precise float _16765 = _16764 + (-1.0f);
                        precise float _16767 = 1.0f - abs(_16753);
                        precise float _16768 = _16761 * _16761;
                        precise float _16769 = _16768 + _16763;
                        precise float _16772 = _16767 - abs(_16765);
                        float _16773 = rsqrt(_16769);
                        precise float _16774 = (-0.0f) - _16772;
                        float _16780 = clamp(((asuint(_16774) & 2147483647u) == 0u) ? _16774 : max(_16774, _16774), 0.0f, 1.0f);
                        bool _16781 = _15422 && (0.0f <= _16765);
                        precise float _16786 = (-0.0f) - _16780;
                        uint _16789 = 128u & _16496;
                        precise float _16790 = _16773 * _16749;
                        precise float _16791 = _16773 * _16756;
                        precise float _16792 = _16765 + ((_201 ? (_15349 ? false : _16781) : (_15349 ? false : (_15410 && _16781))) ? _16786 : _16780);
                        bool _16793 = _15422 && (_16525 != _16543);
                        precise float _16800 = _16773 * _16761;
                        precise float _16801 = _16792 * _16792;
                        float _16802 = asfloat((_201 ? (_15349 ? false : _16793) : (_15349 ? false : (_15410 && _16793))) ? 3212836864u : 1065353216u);
                        precise float _16803 = _16802 * _16790;
                        bool _16804 = _15422 && (0.0f <= _16753);
                        precise float _16810 = _16802 * _16791;
                        precise float _16811 = _16802 * _16800;
                        precise float _16812 = _16803 * _16803;
                        precise float _16813 = _16753 + ((_201 ? (_15349 ? false : _16804) : (_15349 ? false : (_15410 && _16804))) ? _16786 : _16780);
                        precise float _16814 = 1.0f - _16587.w;
                        uint _16815 = asuint(_16814);
                        precise float _16816 = _16810 * _16810;
                        precise float _16817 = _16816 + _16812;
                        precise float _16818 = _16813 * _16813;
                        precise float _16819 = _16818 + _16801;
                        precise float _16820 = _16811 * _16811;
                        precise float _16821 = _16820 + _16817;
                        precise float _16822 = _16772 * _16772;
                        precise float _16823 = _16822 + _16819;
                        float _16824 = rsqrt(_16821);
                        float _16825 = rsqrt(_16823);
                        precise float _16826 = _16824 * _16803;
                        precise float _16827 = _16813 * _16825;
                        precise float _16829 = _16792 * _16825;
                        uint _16830 = asuint(_16829);
                        precise float _16831 = _16772 * _16825;
                        uint _16832 = asuint(_16831);
                        precise float _16833 = _16824 * _16810;
                        precise float _16834 = _16824 * _16811;
                        bool _16835 = 0u == _16789;
                        bool _16836 = !_16835;
                        uint _17740;
                        uint _17741;
                        uint _17742;
                        uint _17743;
                        uint _17744;
                        uint _17745;
                        uint _17746;
                        uint _17747;
                        uint _17748;
                        uint _17749;
                        if (_201 ? _16836 : (_15410 ? _16836 : true))
                        {
                            _17740 = _16496;
                            _17741 = _16230;
                            _17742 = 0u;
                            _17743 = _16230;
                            _17744 = _16789;
                            _17745 = _16706;
                            _17746 = _15758;
                            _17747 = _15756;
                            _17748 = _15754;
                            _17749 = 0u;
                        }
                        else
                        {
                            uint _16851 = 9216u & _16496;
                            float4 _16852 = heap_Texture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((min((((_205 + 1856u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0))), NULL_SLOT)).Load(int3(uint2(_99, _143), 0u));
                            float _16854 = _16852.x;
                            uint _16855 = asuint(_16854);
                            float _16857 = _16852.z;
                            float _16859 = _16852.w;
                            bool _16861 = 0u == _16851;
                            bool _16862 = !_16861;
                            uint _17113;
                            uint _17114;
                            uint _17115;
                            uint _17116;
                            uint _17117;
                            uint _17118;
                            if (_201 ? _16862 : (_15410 ? _16862 : true))
                            {
                                _17113 = _16496;
                                _17114 = asuint(_16827);
                                _17115 = asuint(_16223.y);
                                _17116 = _16228;
                                _17117 = _16851;
                                _17118 = _16230;
                            }
                            else
                            {
                                uint _16865 = 5u & _16496;
                                bool _16866 = 5u != _16865;
                                bool _16867 = !_16866;
                                uint _64117;
                                uint _64119;
                                uint _64121;
                                uint _64123;
                                uint _64125;
                                uint _64127;
                                if (_201 ? _16867 : (_15410 ? _16867 : true))
                                {
                                    _64117 = _16496;
                                    _64119 = _16865;
                                    _64121 = 0u;
                                    _64123 = _16228;
                                    _64125 = 0u;
                                    _64127 = _16230;
                                }
                                else
                                {
                                    uint _16870 = 32769u & _16496;
                                    uint _16872 = 4097u & _16496;
                                    bool _16873 = 32769u != _16870;
                                    bool _16874 = 3u != (3u & _16496);
                                    bool _16875 = 4097u != _16872;
                                    bool _16878 = _16873 ? (_16874 ? (!_16875) : true) : true;
                                    uint _64116;
                                    uint _64118;
                                    uint _64120;
                                    uint _64122;
                                    uint _64124;
                                    uint _64126;
                                    if (_201 ? _16878 : (_15410 ? _16878 : true))
                                    {
                                        _64116 = _16496;
                                        _64118 = _16870;
                                        _64120 = 0u;
                                        _64122 = _16872;
                                        _64124 = 0u;
                                        _64126 = _16230;
                                    }
                                    else
                                    {
                                        uint _16881 = 12u & _16496;
                                        bool _16882 = 12u == _16881;
                                        bool _16883 = !_16882;
                                        uint _16970;
                                        uint _16971;
                                        uint _16972;
                                        if (_201 ? _16883 : (_15410 ? _16883 : true))
                                        {
                                            _16970 = _16881;
                                            _16971 = _16872;
                                            _16972 = 0u;
                                        }
                                        else
                                        {
                                            bool _16889 = !(1u == (1u & (_16496 >> 5u)));
                                            uint _16953;
                                            uint _16954;
                                            if (_201 ? _16889 : (_15410 ? _16889 : true))
                                            {
                                                _16953 = _16872;
                                                _16954 = 0u;
                                            }
                                            else
                                            {
                                                precise float _16892 = 255.0f * _16859;
                                                precise float _16893 = 255.0f * _16857;
                                                uint _16895 = uint(_16893);
                                                bool _16898 = 32767u < ((uint(_16892) << 8u) + _16895);
                                                bool _16899 = !_16898;
                                                uint _16926;
                                                if (_201 ? _16899 : (_15410 ? _16899 : true))
                                                {
                                                    _16926 = 0u;
                                                }
                                                else
                                                {
                                                    uint _16906 = asuint(asfloat(table_lists.Load<uint>((_868 >> 2u) * 4 + 0)));
                                                    uint _16907 = min(_16906, NULL_SLOT);
                                                    uint _16916 = asuint(asfloat(view_shifts.Load<uint>((min((min(_16906, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                                                    uint _16917 = 1504u + _16916;
                                                    _16926 = asuint(asfloat(heap_ByteAddressBuffer(_16907).Load<uint>((min(((_16917 < _16916) ? 1504u : _16917), 2147483584u) >> 2u) * 4 + 0)));
                                                }
                                                uint _64138;
                                                uint _64139;
                                                if (_201 ? _16898 : (_15410 ? _16898 : true))
                                                {
                                                    _64138 = _16895;
                                                    _64139 = _16926;
                                                }
                                                else
                                                {
                                                    uint _16933 = asuint(asfloat(table_lists.Load<uint>((_868 >> 2u) * 4 + 0)));
                                                    uint _16934 = min(_16933, NULL_SLOT);
                                                    uint _16943 = asuint(asfloat(view_shifts.Load<uint>((min((min(_16933, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                                                    uint _16944 = 1508u + _16943;
                                                    _64138 = _16895;
                                                    _64139 = asuint(asfloat(heap_ByteAddressBuffer(_16934).Load<uint>((min(((_16944 < _16943) ? 1508u : _16944), 2147483584u) >> 2u) * 4 + 0)));
                                                }
                                                _16953 = _64138;
                                                _16954 = _64139;
                                            }
                                            bool _16964 = _15422 && (_16835 && (_16861 && (_16866 && (_16873 && (_16874 && (_16875 && (_16882 && (0.0f < _16229))))))));
                                            _16970 = (_201 ? (_15349 ? false : _16964) : (_15349 ? false : (_15410 && _16964))) ? (16u | _16496) : _16496;
                                            _16971 = _16953;
                                            _16972 = _16954;
                                        }
                                        uint _17103;
                                        uint _17104;
                                        uint _17105;
                                        uint _17106;
                                        if (_201 ? _16882 : (_15410 ? _16882 : true))
                                        {
                                            _17103 = _16970;
                                            _17104 = _16971;
                                            _17105 = _16972;
                                            _17106 = _16230;
                                        }
                                        else
                                        {
                                            uint _16975 = 10u & _16496;
                                            bool _16976 = 10u == _16975;
                                            bool _16978 = _201 ? _16976 : (_15410 && _16976);
                                            uint _16979 = 16u | _16496;
                                            bool _16981 = 0.0f < _16229;
                                            bool _16990 = _15422 && (_16835 && (_16861 && (_16866 && (_16873 && (_16874 && (_16875 && (_16882 ? false : (_16976 && _16981))))))));
                                            uint _64128;
                                            uint _64129;
                                            uint _64131;
                                            if (_201 ? _16976 : (_15410 ? _16976 : true))
                                            {
                                                _64128 = _16978 ? ((_201 ? (_15349 ? false : _16990) : (_15349 ? false : (_15410 && _16990))) ? (_16978 ? _16979 : _16975) : _16496) : _16975;
                                                _64129 = _16971;
                                                _64131 = _16230;
                                            }
                                            else
                                            {
                                                uint _16999 = 32832u & _16496;
                                                bool _17000 = 32832u != _16999;
                                                bool _17001 = !_17000;
                                                uint _17097;
                                                uint _17098;
                                                uint _17099;
                                                if (_201 ? _17001 : (_15410 ? _17001 : true))
                                                {
                                                    _17097 = _16496;
                                                    _17098 = 0u;
                                                    _17099 = _16971;
                                                }
                                                else
                                                {
                                                    uint _17004 = 4096u & _16496;
                                                    bool _17005 = 0u == _17004;
                                                    bool _17006 = !_17005;
                                                    uint _17069;
                                                    uint _17070;
                                                    uint _17071;
                                                    if (_201 ? _17006 : (_15410 ? _17006 : true))
                                                    {
                                                        _17069 = _17004;
                                                        _17070 = _16999;
                                                        _17071 = _16971;
                                                    }
                                                    else
                                                    {
                                                        uint _17009 = 16u & _16496;
                                                        bool _17010 = 0u == _17009;
                                                        bool _17011 = !_17010;
                                                        uint _17042;
                                                        uint _17043;
                                                        uint _17044;
                                                        if (_201 ? _17011 : (_15410 ? _17011 : true))
                                                        {
                                                            _17042 = _17009;
                                                            _17043 = _16999;
                                                            _17044 = _16971;
                                                        }
                                                        else
                                                        {
                                                            uint _17014 = 16897u & _16496;
                                                            bool _17015 = 0u == _17014;
                                                            bool _17018 = _201 ? _17015 : (_15410 && _17015);
                                                            bool _17033 = _15422 && (_16835 && (_16861 && (_16866 && (_16873 && (_16874 && (_16875 && (_16882 ? false : (_16976 ? false : (_17000 && (_17005 && (_17010 && (_17015 && ((0u != _16496) && _16981)))))))))))));
                                                            bool _17037 = _201 ? (_15349 ? false : _17033) : (_15349 ? false : (_15410 && _17033));
                                                            _17042 = _17018 ? (_17037 ? _16230 : 0u) : 0u;
                                                            _17043 = _17018 ? (_17037 ? (_17018 ? _16979 : _16496) : _16496) : _16496;
                                                            _17044 = _17014;
                                                        }
                                                        uint _64135;
                                                        uint _64136;
                                                        uint _64137;
                                                        if (_201 ? _17010 : (_15410 ? _17010 : true))
                                                        {
                                                            _64135 = _17042;
                                                            _64136 = _17043;
                                                            _64137 = _17044;
                                                        }
                                                        else
                                                        {
                                                            bool _17047 = 27u == _16311;
                                                            bool _17049 = _201 ? _17047 : (_15410 && _17047);
                                                            precise float _17050 = 255.0f * _16229;
                                                            precise float _17064 = 0.066666670143604278564453125f * asfloat(_17049 ? asuint(float((_17049 ? (((_17049 ? uint(asfloat(_17049 ? asuint(_17050) : _17042)) : _17042) >> 4u) & 15u) : _17042) & 255u)) : _17042);
                                                            _64135 = _17049 ? asuint(_17064) : _16230;
                                                            _64136 = _16496;
                                                            _64137 = _17044;
                                                        }
                                                        _17069 = _64135;
                                                        _17070 = _64136;
                                                        _17071 = _64137;
                                                    }
                                                    uint _64132;
                                                    uint _64133;
                                                    uint _64134;
                                                    if (_201 ? _17005 : (_15410 ? _17005 : true))
                                                    {
                                                        _64132 = _17070;
                                                        _64133 = _17069;
                                                        _64134 = _17071;
                                                    }
                                                    else
                                                    {
                                                        bool _17075 = 131088u == (131088u & _16496);
                                                        bool _17077 = _201 ? _17075 : (_15410 && _17075);
                                                        precise float _17078 = 255.0f * _16229;
                                                        precise float _17092 = 0.066666670143604278564453125f * asfloat(_17077 ? asuint(float((_17077 ? (((_17077 ? uint(asfloat(_17077 ? asuint(_17078) : 0u)) : 0u) >> 4u) & 15u) : 0u) & 255u)) : 0u);
                                                        _64132 = _16496;
                                                        _64133 = _17077 ? asuint(_17092) : 0u;
                                                        _64134 = _17071;
                                                    }
                                                    _17097 = _64132;
                                                    _17098 = _64133;
                                                    _17099 = _64134;
                                                }
                                                _64128 = _17097;
                                                _64129 = _17099;
                                                _64131 = _17098;
                                            }
                                            _17103 = _64128;
                                            _17104 = _64129;
                                            _17105 = 0u;
                                            _17106 = _64131;
                                        }
                                        _64116 = _17103;
                                        _64118 = _17103;
                                        _64120 = _17106;
                                        _64122 = _17104;
                                        _64124 = _17105;
                                        _64126 = _17106;
                                    }
                                    _64117 = _64116;
                                    _64119 = _64118;
                                    _64121 = _64120;
                                    _64123 = _64122;
                                    _64125 = _64124;
                                    _64127 = _64126;
                                }
                                _17113 = _64117;
                                _17114 = _64119;
                                _17115 = _64121;
                                _17116 = _64123;
                                _17117 = _64125;
                                _17118 = _64127;
                            }
                            uint _64056;
                            uint _64058;
                            uint _64060;
                            uint _64062;
                            uint _64064;
                            uint _64066;
                            uint _64068;
                            uint _64070;
                            uint _64072;
                            uint _64074;
                            if (_201 ? _16861 : (_15410 ? _16861 : true))
                            {
                                _64056 = _17113;
                                _64058 = _16230;
                                _64060 = _17117;
                                _64062 = _17115;
                                _64064 = _16789;
                                _64066 = _16706;
                                _64068 = _15758;
                                _64070 = _15756;
                                _64072 = _15754;
                                _64074 = 0u;
                            }
                            else
                            {
                                precise float _17133 = _15529 * _147;
                                precise float _17134 = _17133 + _145;
                                uint _17135 = uint(_17134);
                                uint _17143 = (1u << (_17135 & 31u)) & asuint(heap_Buffer_float4(min(asuint(asfloat(table_lists.Load<uint>((min((((_205 + 160u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0))), NULL_SLOT)).Load(min((_17135 >> 5u), 134217727u)).x);
                                uint _17144 = 8192u & _17113;
                                bool _17145 = 0u != _17143;
                                bool _17146 = 0u == _17144;
                                bool _17147 = !_17146;
                                uint _17604;
                                uint _17605;
                                uint _17606;
                                uint _17607;
                                uint _17608;
                                uint _17609;
                                uint _17610;
                                uint _17611;
                                uint _17612;
                                uint _17613;
                                uint _17614;
                                uint _17615;
                                uint _17616;
                                uint _17617;
                                uint _17618;
                                uint _17619;
                                uint _17620;
                                if (_201 ? _17147 : (_15410 ? _17147 : true))
                                {
                                    _17604 = _17113;
                                    _17605 = _17114;
                                    _17606 = _17115;
                                    _17607 = _15561;
                                    _17608 = _17144;
                                    _17609 = _17117;
                                    _17610 = _17118;
                                    _17611 = _16830;
                                    _17612 = _16832;
                                    _17613 = _16855;
                                    _17614 = asuint(_16859);
                                    _17615 = _16789;
                                    _17616 = _16706;
                                    _17617 = _15758;
                                    _17618 = _15756;
                                    _17619 = _15754;
                                    _17620 = 0u;
                                }
                                else
                                {
                                    uint _17151 = 1u & (_17113 >> 10u);
                                    bool _17152 = 1u == _17151;
                                    bool _17153 = !_17152;
                                    uint _64086;
                                    uint _64087;
                                    uint _64089;
                                    uint _64090;
                                    uint _64091;
                                    uint _64092;
                                    uint _64093;
                                    uint _64094;
                                    uint _64095;
                                    uint _64096;
                                    uint _64097;
                                    uint _64098;
                                    uint _64099;
                                    uint _64100;
                                    uint _64101;
                                    uint _64102;
                                    if (_201 ? _17153 : (_15410 ? _17153 : true))
                                    {
                                        _64086 = _17113;
                                        _64087 = _17114;
                                        _64089 = _15561;
                                        _64090 = 0u;
                                        _64091 = 0u;
                                        _64092 = 0u;
                                        _64093 = _16830;
                                        _64094 = _16832;
                                        _64095 = _16855;
                                        _64096 = _17151;
                                        _64097 = _16789;
                                        _64098 = _16706;
                                        _64099 = _15758;
                                        _64100 = _15756;
                                        _64101 = _15754;
                                        _64102 = 0u;
                                    }
                                    else
                                    {
                                        uint _17160 = asuint(asfloat(table_lists.Load<uint>((_868 >> 2u) * 4 + 0)));
                                        uint _17161 = min(_17160, NULL_SLOT);
                                        uint _17170 = asuint(asfloat(view_shifts.Load<uint>((min((min(_17160, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                                        precise float _17171 = 255.0f * _16852.y;
                                        precise float _17172 = 255.0f * _16854;
                                        precise float _17173 = 255.0f * _15560;
                                        uint _17174 = uint(_17171);
                                        uint _17180 = ((_17174 << 8u) & 1792u) | uint(_17172);
                                        uint _17181 = 1500u + _17170;
                                        bool _17197 = _15422 && (_16835 && (_16861 ? false : (_17146 && (_17152 && (0u == (8u & _17174))))));
                                        uint _17202 = (_201 ? (_15349 ? false : _17197) : (_15349 ? false : (_15410 && _17197))) ? asuint(_16857) : 0u;
                                        bool _17204 = !(2047u != _17180);
                                        uint _17407;
                                        uint _17408;
                                        uint _17409;
                                        uint _17410;
                                        uint _17411;
                                        uint _17412;
                                        uint _17413;
                                        uint _17414;
                                        uint _17415;
                                        uint _17416;
                                        uint _17417;
                                        uint _17418;
                                        uint _17419;
                                        if (_201 ? _17204 : (_15410 ? _17204 : true))
                                        {
                                            _17407 = 1065353216u;
                                            _17408 = 0u;
                                            _17409 = 0u;
                                            _17410 = 0u;
                                            _17411 = 0u;
                                            _17412 = 1065353216u;
                                            _17413 = _15758;
                                            _17414 = _15756;
                                            _17415 = _15754;
                                            _17416 = 0u;
                                            _17417 = 0u;
                                            _17418 = 1065353216u;
                                            _17419 = 0u;
                                        }
                                        else
                                        {
                                            uint _17215 = asuint(asfloat(table_lists.Load<uint>((min((((_205 + 480u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                                            uint _17216 = min(_17215, NULL_SLOT);
                                            uint _17225 = asuint(asfloat(view_shifts.Load<uint>((min((min(_17215, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                                            uint _17226 = _17180 * 32u;
                                            uint _17227 = _17226 + _17225;
                                            uint _17231 = min(((_17227 < _17225) ? _17226 : _17227), 2147483584u) >> 2u;
                                            float3 _17241 = asfloat(uint3(heap_ByteAddressBuffer(_17216).Load<uint>(_17231 * 4 + 0), heap_ByteAddressBuffer(_17216).Load<uint>((_17231 + 1u) * 4 + 0), heap_ByteAddressBuffer(_17216).Load<uint>((_17231 + 2u) * 4 + 0)));
                                            float _17242 = _17241.x;
                                            float _17243 = _17241.y;
                                            float _17244 = _17241.z;
                                            uint _17245 = _17226 + 12u;
                                            uint _17246 = _17245 + _17225;
                                            uint _17250 = min(((_17246 < _17225) ? _17245 : _17246), 2147483584u) >> 2u;
                                            float3 _17260 = asfloat(uint3(heap_ByteAddressBuffer(_17216).Load<uint>(_17250 * 4 + 0), heap_ByteAddressBuffer(_17216).Load<uint>((_17250 + 1u) * 4 + 0), heap_ByteAddressBuffer(_17216).Load<uint>((_17250 + 2u) * 4 + 0)));
                                            float _17261 = _17260.x;
                                            uint _17262 = asuint(_17261);
                                            float _17263 = _17260.y;
                                            uint _17264 = asuint(_17263);
                                            float _17265 = _17260.z;
                                            uint _17266 = asuint(_17265);
                                            precise float _17267 = _17243 * _17263;
                                            precise float _17268 = _17242 * _17261;
                                            precise float _17269 = _17268 + _17267;
                                            precise float _17270 = _17244 * _17265;
                                            precise float _17271 = _17270 + _17269;
                                            precise float _17272 = (-0.0f) - _17263;
                                            precise float _17273 = _17272 * _17271;
                                            precise float _17274 = _17273 + _17243;
                                            precise float _17275 = (-0.0f) - _17261;
                                            precise float _17276 = _17275 * _17271;
                                            precise float _17277 = _17276 + _17242;
                                            precise float _17278 = (-0.0f) - _17265;
                                            precise float _17279 = _17278 * _17271;
                                            precise float _17280 = _17279 + _17244;
                                            precise float _17281 = _17274 * _17274;
                                            precise float _17282 = _17277 * _17277;
                                            precise float _17283 = _17282 + _17281;
                                            precise float _17284 = _17280 * _17280;
                                            precise float _17285 = _17284 + _17283;
                                            float _17286 = rsqrt(_17285);
                                            uint _17287 = asuint(_17286);
                                            precise float _17288 = _17274 * _17286;
                                            uint _17289 = asuint(_17288);
                                            precise float _17290 = _17280 * _17286;
                                            uint _17291 = asuint(_17290);
                                            precise float _17292 = _17242 * _17265;
                                            precise float _17293 = _17277 * _17286;
                                            uint _17294 = asuint(_17293);
                                            precise float _17295 = _17244 * _17263;
                                            precise float _17296 = (-0.0f) - _17292;
                                            precise float _17297 = _17244 * _17261;
                                            precise float _17298 = _17297 + _17296;
                                            precise float _17299 = (-0.0f) - _17295;
                                            precise float _17300 = _17243 * _17265;
                                            precise float _17301 = _17300 + _17299;
                                            precise float _17302 = _17243 * _17261;
                                            precise float _17303 = _17298 * _17298;
                                            precise float _17304 = (-0.0f) - _17302;
                                            precise float _17305 = _17242 * _17263;
                                            precise float _17306 = _17305 + _17304;
                                            precise float _17307 = _17301 * _17301;
                                            precise float _17308 = _17307 + _17303;
                                            precise float _17309 = _17306 * _17306;
                                            precise float _17310 = _17309 + _17308;
                                            float _17311 = rsqrt(_17310);
                                            precise float _17312 = _17311 * _17301;
                                            uint _17313 = asuint(_17312);
                                            precise float _17314 = _17311 * _17298;
                                            uint _17315 = asuint(_17314);
                                            precise float _17316 = _17311 * _17306;
                                            uint _17317 = asuint(_17316);
                                            bool _17319 = !(1.0f > _16857);
                                            uint _64103;
                                            uint _64104;
                                            uint _64105;
                                            uint _64106;
                                            uint _64107;
                                            uint _64108;
                                            uint _64109;
                                            uint _64110;
                                            uint _64111;
                                            uint _64112;
                                            uint _64113;
                                            uint _64114;
                                            uint _64115;
                                            if (_201 ? _17319 : (_15410 ? _17319 : true))
                                            {
                                                _64103 = _17294;
                                                _64104 = _17291;
                                                _64105 = _17289;
                                                _64106 = _17262;
                                                _64107 = _17264;
                                                _64108 = _17266;
                                                _64109 = _15758;
                                                _64110 = _15756;
                                                _64111 = _15754;
                                                _64112 = _17313;
                                                _64113 = _17317;
                                                _64114 = _17315;
                                                _64115 = _17287;
                                            }
                                            else
                                            {
                                                precise float _17322 = 1.0f - _16857;
                                                uint _17331 = asuint(asfloat(table_lists.Load<uint>((min((((_205 + 2112u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                                                bool _17333 = (_17331 >> 31u) != 0u;
                                                uint _17337 = min((_17333 ? HEAP_VIEW_SLOT : _17331), NULL_SLOT);
                                                uint _17341 = min(((_17333 ? (_17331 << 4u) : 0u) + 48u), 2147483584u) >> 2u;
                                                float4 _17349 = asfloat(uint4(_917, _917, heap_ByteAddressBuffer(_17337).Load<uint>((_17341 + 2u) * 4 + 0), heap_ByteAddressBuffer(_17337).Load<uint>((_17341 + 3u) * 4 + 0)));
                                                float _17350 = _17349.z;
                                                float _17351 = _17349.w;
                                                precise float _17365 = _17351 * asfloat(_17115);
                                                precise float _17367 = _17351 * asfloat(_17116);
                                                float4 _17370 = heap_Texture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((min((((_205 + 704u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0))), NULL_SLOT)).SampleLevel(_63, float2(_17365, _17367), 0.0f);
                                                precise float _17374 = _17370.y * 2.0f;
                                                precise float _17375 = _17374 + (-1.0f);
                                                precise float _17376 = _17370.x * 2.0f;
                                                precise float _17377 = _17376 + (-1.0f);
                                                precise float _17378 = _17350 * _17375;
                                                precise float _17379 = _17350 * _17377;
                                                precise float _17380 = _17314 * _17378;
                                                precise float _17381 = _17312 * _17378;
                                                precise float _17382 = _17316 * _17378;
                                                precise float _17383 = _17288 * _17379;
                                                precise float _17384 = _17383 + _17380;
                                                precise float _17385 = _17293 * _17379;
                                                precise float _17386 = _17385 + _17381;
                                                precise float _17387 = _17290 * _17379;
                                                precise float _17388 = _17387 + _17382;
                                                precise float _17389 = _17322 * _17384;
                                                precise float _17390 = _17389 + _15755;
                                                precise float _17391 = _17322 * _17386;
                                                precise float _17392 = _17391 + _15757;
                                                precise float _17393 = _17322 * _17388;
                                                precise float _17394 = _17393 + _15753;
                                                precise float _17395 = _17390 * _17390;
                                                precise float _17396 = _17392 * _17392;
                                                precise float _17397 = _17396 + _17395;
                                                precise float _17398 = _17394 * _17394;
                                                precise float _17399 = _17398 + _17397;
                                                float _17400 = rsqrt(_17399);
                                                precise float _17401 = _17400 * _17390;
                                                precise float _17403 = _17400 * _17392;
                                                precise float _17405 = _17400 * _17394;
                                                _64103 = _17294;
                                                _64104 = _17291;
                                                _64105 = _17289;
                                                _64106 = _17262;
                                                _64107 = _17264;
                                                _64108 = _17266;
                                                _64109 = asuint(_17403);
                                                _64110 = asuint(_17401);
                                                _64111 = asuint(_17405);
                                                _64112 = _17313;
                                                _64113 = _17317;
                                                _64114 = _17315;
                                                _64115 = _17287;
                                            }
                                            _17407 = _64103;
                                            _17408 = _64104;
                                            _17409 = _64105;
                                            _17410 = _64106;
                                            _17411 = _64107;
                                            _17412 = _64108;
                                            _17413 = _64109;
                                            _17414 = _64110;
                                            _17415 = _64111;
                                            _17416 = _64112;
                                            _17417 = _64113;
                                            _17418 = _64114;
                                            _17419 = _64115;
                                        }
                                        float _17420 = asfloat(_17414);
                                        precise float _17421 = _16829 - _17420;
                                        float _17423 = asfloat(_17413);
                                        precise float _17424 = asfloat(_17114) - _17423;
                                        float _17425 = asfloat(_17415);
                                        precise float _17426 = _16831 - _17425;
                                        float _17427 = asfloat(_17202);
                                        precise float _17429 = _16814 * _17421;
                                        precise float _17430 = _17429 + _17420;
                                        precise float _17431 = _16814 * _17424;
                                        precise float _17432 = _17431 + _17423;
                                        precise float _17433 = _16814 * _17426;
                                        precise float _17434 = _17433 + _17425;
                                        precise float _17436 = _17430 * _17430;
                                        precise float _17437 = _17432 * _17432;
                                        precise float _17438 = _17437 + _17436;
                                        precise float _17439 = _17434 * _17434;
                                        precise float _17440 = _17439 + _17438;
                                        float _17441 = rsqrt(_17440);
                                        precise float _17442 = _17432 * _17441;
                                        precise float _17444 = _17430 * _17441;
                                        precise float _17446 = _17434 * _17441;
                                        bool _17448 = (0.01960784383118152618408203125f < _17427) ? _17204 : true;
                                        uint _17582;
                                        uint _17583;
                                        uint _17584;
                                        uint _17585;
                                        uint _17586;
                                        uint _17587;
                                        if (_201 ? _17448 : (_15410 ? _17448 : true))
                                        {
                                            _17582 = _17202;
                                            _17583 = _17408;
                                            _17584 = 1u | _17113;
                                            _17585 = _15758;
                                            _17586 = _15756;
                                            _17587 = _15754;
                                        }
                                        else
                                        {
                                            precise float _17452 = asfloat(_17116) * 2.0f;
                                            precise float _17453 = _17452 + (-1.0f);
                                            precise float _17455 = asfloat(_17115) * 2.0f;
                                            precise float _17456 = _17455 + (-1.0f);
                                            precise float _17458 = _17453 * asfloat(_17418);
                                            precise float _17459 = _17453 * _17453;
                                            precise float _17461 = _17453 * asfloat(_17416);
                                            precise float _17463 = _17453 * asfloat(_17417);
                                            precise float _17465 = _17456 * asfloat(_17409);
                                            precise float _17466 = _17465 + _17458;
                                            precise float _17467 = _17456 * _17456;
                                            precise float _17468 = _17467 + _17459;
                                            precise float _17470 = _17456 * asfloat(_17407);
                                            precise float _17471 = _17470 + _17461;
                                            precise float _17473 = _17456 * asfloat(_17408);
                                            precise float _17474 = _17473 + _17463;
                                            precise float _17475 = _17466 * _17466;
                                            uint _17486 = asuint(asfloat(table_lists.Load<uint>((min((((_205 + 2112u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                                            bool _17488 = (_17486 >> 31u) != 0u;
                                            uint _17492 = min((_17488 ? HEAP_VIEW_SLOT : _17486), NULL_SLOT);
                                            uint _17496 = min(((_17488 ? (_17486 << 4u) : 0u) + 80u), 2147483584u) >> 2u;
                                            float3 _17506 = asfloat(uint3(heap_ByteAddressBuffer(_17492).Load<uint>(_17496 * 4 + 0), heap_ByteAddressBuffer(_17492).Load<uint>((_17496 + 1u) * 4 + 0), heap_ByteAddressBuffer(_17492).Load<uint>((_17496 + 2u) * 4 + 0)));
                                            float _17508 = _17506.y;
                                            precise float _17510 = _17471 * _17471;
                                            precise float _17511 = _17510 + _17475;
                                            precise float _17512 = _17474 * _17474;
                                            precise float _17513 = _17512 + _17511;
                                            precise float _17515 = sqrt(_17468) * _17506.x;
                                            precise float _17517 = (-0.0f) - rsqrt(_17513);
                                            float _17518 = asfloat(_17411);
                                            precise float _17519 = (-0.0f) - _17518;
                                            precise float _17520 = _17466 * _17517;
                                            precise float _17521 = _17520 + _17519;
                                            float _17522 = asfloat(_17410);
                                            precise float _17523 = (-0.0f) - _17522;
                                            precise float _17524 = _17471 * _17517;
                                            precise float _17525 = _17524 + _17523;
                                            float _17526 = asfloat(_17412);
                                            precise float _17527 = (-0.0f) - _17526;
                                            precise float _17528 = _17474 * _17517;
                                            precise float _17529 = _17528 + _17527;
                                            precise float _17531 = _17508 * _17521;
                                            precise float _17532 = _17531 + _17518;
                                            precise float _17533 = _17508 * _17525;
                                            precise float _17534 = _17533 + _17522;
                                            precise float _17535 = _17508 * _17529;
                                            precise float _17536 = _17535 + _17526;
                                            precise float _17537 = _17518 - _17532;
                                            precise float _17538 = _17522 - _17534;
                                            precise float _17539 = _17506.z * log2(clamp(_17515, 0.0f, 1.0f));
                                            float _17540 = exp2(_17539);
                                            precise float _17541 = _17537 * _17540;
                                            precise float _17542 = _17541 + _17532;
                                            precise float _17543 = _17526 - _17536;
                                            precise float _17545 = _17538 * _17540;
                                            precise float _17546 = _17545 + _17534;
                                            precise float _17547 = _17542 * _17542;
                                            precise float _17548 = _17543 * _17540;
                                            precise float _17549 = _17548 + _17536;
                                            precise float _17550 = _17546 * _17546;
                                            precise float _17551 = _17550 + _17547;
                                            precise float _17552 = _17549 * _17549;
                                            precise float _17553 = _17552 + _17551;
                                            float _17554 = rsqrt(_17553);
                                            precise float _17555 = (-0.0f) - _15755;
                                            precise float _17556 = _17542 * _17554;
                                            precise float _17557 = _17556 + _17555;
                                            precise float _17558 = (-0.0f) - _15757;
                                            precise float _17559 = _17546 * _17554;
                                            precise float _17560 = _17559 + _17558;
                                            precise float _17561 = _17549 * _17554;
                                            precise float _17562 = _17561 + _15775;
                                            precise float _17563 = _17427 * _17557;
                                            precise float _17564 = _17563 + _15755;
                                            precise float _17565 = _17427 * _17560;
                                            precise float _17566 = _17565 + _15757;
                                            precise float _17567 = _17427 * _17562;
                                            precise float _17568 = _17567 + _15753;
                                            precise float _17569 = _17564 * _17564;
                                            precise float _17570 = _17566 * _17566;
                                            precise float _17571 = _17570 + _17569;
                                            precise float _17572 = _17568 * _17568;
                                            precise float _17573 = _17572 + _17571;
                                            float _17574 = rsqrt(_17573);
                                            precise float _17576 = _17574 * _17566;
                                            precise float _17578 = _17574 * _17564;
                                            precise float _17580 = _17574 * _17568;
                                            _17582 = asuint(_17574);
                                            _17583 = asuint(_17543);
                                            _17584 = 2053u | _17113;
                                            _17585 = asuint(_17576);
                                            _17586 = asuint(_17578);
                                            _17587 = asuint(_17580);
                                        }
                                        _64086 = _17584;
                                        _64087 = asuint(_17442);
                                        _64089 = _17582;
                                        _64090 = (uint(_17173) >> 6u) & 1u;
                                        _64091 = asuint(asfloat(heap_ByteAddressBuffer(_17161).Load<uint>((min(((_17181 < _17170) ? 1500u : _17181), 2147483584u) >> 2u) * 4 + 0)));
                                        _64092 = _16815;
                                        _64093 = asuint(_17444);
                                        _64094 = asuint(_17446);
                                        _64095 = _17583;
                                        _64096 = _17410;
                                        _64097 = _17411;
                                        _64098 = _17412;
                                        _64099 = _17585;
                                        _64100 = _17586;
                                        _64101 = _17587;
                                        _64102 = _17419;
                                    }
                                    _17604 = _64086;
                                    _17605 = _64087;
                                    _17606 = 0u;
                                    _17607 = _64089;
                                    _17608 = _64090;
                                    _17609 = _64091;
                                    _17610 = _64092;
                                    _17611 = _64093;
                                    _17612 = _64094;
                                    _17613 = _64095;
                                    _17614 = _64096;
                                    _17615 = _64097;
                                    _17616 = _64098;
                                    _17617 = _64099;
                                    _17618 = _64100;
                                    _17619 = _64101;
                                    _17620 = _64102;
                                }
                                uint _17683;
                                uint _17684;
                                uint _17685;
                                uint _17686;
                                uint _17687;
                                uint _17688;
                                uint _17689;
                                uint _17690;
                                uint _17691;
                                uint _17692;
                                uint _17693;
                                if (_201 ? _17146 : (_15410 ? _17146 : true))
                                {
                                    _17683 = _17604;
                                    _17684 = _17605;
                                    _17685 = _17606;
                                    _17686 = _17608;
                                    _17687 = _17609;
                                    _17688 = _17610;
                                    _17689 = _17611;
                                    _17690 = _17612;
                                    _17691 = _17617;
                                    _17692 = _17618;
                                    _17693 = _17619;
                                }
                                else
                                {
                                    precise float _17624 = 255.0f * asfloat(_17613);
                                    uint _17625 = 16u | _17604;
                                    uint _17626 = uint(_17624);
                                    bool _17629 = _15422 && (_16835 && (_16861 ? false : _17145));
                                    uint _17635 = 127u & _17626;
                                    uint _17637 = (_17626 & 128u) | _17143;
                                    bool _17638 = 0u != _17637;
                                    bool _17640 = _201 ? _17638 : (_15410 && _17638);
                                    precise float _17642 = 255.0f * asfloat(_17607);
                                    uint _17650 = _17640 ? (((_17640 ? uint(asfloat(_17640 ? asuint(_17642) : _17637)) : _17637) >> 6u) & 1u) : 0u;
                                    bool _17651 = !_17145;
                                    uint _64075;
                                    uint _64076;
                                    uint _64077;
                                    uint _64078;
                                    uint _64079;
                                    uint _64080;
                                    uint _64081;
                                    uint _64082;
                                    uint _64083;
                                    uint _64084;
                                    uint _64085;
                                    if (_201 ? _17651 : (_15410 ? _17651 : true))
                                    {
                                        _64075 = _17625;
                                        _64076 = _17605;
                                        _64077 = _17614;
                                        _64078 = _17650;
                                        _64079 = _17635;
                                        _64080 = 0u;
                                        _64081 = _17611;
                                        _64082 = _17612;
                                        _64083 = _15758;
                                        _64084 = _15756;
                                        _64085 = _15754;
                                    }
                                    else
                                    {
                                        precise float _17655 = asfloat(_17611) - _15755;
                                        precise float _17657 = asfloat(_17605) - _15757;
                                        precise float _17659 = asfloat(_17612) - _15753;
                                        float _17660 = asfloat((_201 ? (_15349 ? false : _17629) : (_15349 ? false : (_15410 && _17629))) ? _16815 : 0u);
                                        precise float _17661 = _17655 * _17660;
                                        precise float _17662 = _17661 + _15755;
                                        precise float _17663 = _17657 * _17660;
                                        precise float _17664 = _17663 + _15757;
                                        precise float _17665 = _17659 * _17660;
                                        precise float _17666 = _17665 + _15753;
                                        precise float _17667 = _17662 * _17662;
                                        precise float _17668 = _17664 * _17664;
                                        precise float _17669 = _17668 + _17667;
                                        precise float _17670 = _17666 * _17666;
                                        precise float _17671 = _17670 + _17669;
                                        float _17672 = rsqrt(_17671);
                                        precise float _17673 = _17664 * _17672;
                                        precise float _17675 = _17662 * _17672;
                                        precise float _17677 = _17666 * _17672;
                                        _64075 = _17625;
                                        _64076 = asuint(_17673);
                                        _64077 = _17614;
                                        _64078 = _17650;
                                        _64079 = _17635;
                                        _64080 = _16815;
                                        _64081 = asuint(_17675);
                                        _64082 = asuint(_17677);
                                        _64083 = _15758;
                                        _64084 = _15756;
                                        _64085 = _15754;
                                    }
                                    _17683 = _64075;
                                    _17684 = _64076;
                                    _17685 = _64077;
                                    _17686 = _64078;
                                    _17687 = _64079;
                                    _17688 = _64080;
                                    _17689 = _64081;
                                    _17690 = _64082;
                                    _17691 = _64083;
                                    _17692 = _64084;
                                    _17693 = _64085;
                                }
                                bool _17699 = (0u != _17686) ? (!(0u != ((_17683 & 1024u) | _17143))) : true;
                                uint _64055;
                                uint _64057;
                                uint _64059;
                                uint _64061;
                                uint _64063;
                                uint _64065;
                                uint _64067;
                                uint _64069;
                                uint _64071;
                                uint _64073;
                                if (_201 ? _17699 : (_15410 ? _17699 : true))
                                {
                                    _64055 = _17683;
                                    _64057 = _17143;
                                    _64059 = _17687;
                                    _64061 = _17685;
                                    _64063 = _17615;
                                    _64065 = _17616;
                                    _64067 = _17691;
                                    _64069 = _17692;
                                    _64071 = _17693;
                                    _64073 = _17620;
                                }
                                else
                                {
                                    float _17703 = asfloat(_17692);
                                    precise float _17704 = asfloat(_17689) - _17703;
                                    float _17706 = asfloat(_17691);
                                    precise float _17707 = asfloat(_17684) - _17706;
                                    float _17708 = asfloat(_17688);
                                    precise float _17709 = _17704 * _17708;
                                    precise float _17710 = _17709 + _17703;
                                    float _17712 = asfloat(_17693);
                                    precise float _17713 = asfloat(_17690) - _17712;
                                    precise float _17714 = _17707 * _17708;
                                    precise float _17715 = _17714 + _17706;
                                    precise float _17716 = _17710 * _17710;
                                    precise float _17717 = _17713 * _17708;
                                    precise float _17718 = _17717 + _17712;
                                    precise float _17719 = _17715 * _17715;
                                    precise float _17720 = _17719 + _17716;
                                    precise float _17721 = _17718 * _17718;
                                    precise float _17722 = _17721 + _17720;
                                    float _17723 = rsqrt(_17722);
                                    precise float _17724 = _17715 * _17723;
                                    precise float _17726 = _17710 * _17723;
                                    precise float _17728 = _17718 * _17723;
                                    _64055 = _17683;
                                    _64057 = _17143;
                                    _64059 = _17687;
                                    _64061 = _17685;
                                    _64063 = _17615;
                                    _64065 = _17616;
                                    _64067 = asuint(_17724);
                                    _64069 = asuint(_17726);
                                    _64071 = asuint(_17728);
                                    _64073 = _17620;
                                }
                                _64056 = _64055;
                                _64058 = _64057;
                                _64060 = _64059;
                                _64062 = _64061;
                                _64064 = _64063;
                                _64066 = _64065;
                                _64068 = _64067;
                                _64070 = _64069;
                                _64072 = _64071;
                                _64074 = _64073;
                            }
                            _17740 = _64056;
                            _17741 = _64058;
                            _17742 = _64060;
                            _17743 = _64062;
                            _17744 = _64064;
                            _17745 = _64066;
                            _17746 = _64068;
                            _17747 = _64070;
                            _17748 = _64072;
                            _17749 = _64074;
                        }
                        precise float _17750 = _16301 * _15755;
                        float _17751 = asfloat(_17743);
                        precise float _17753 = _16298 * _15757;
                        precise float _17754 = _17753 + _17750;
                        precise float _17755 = _16309 * _15753;
                        precise float _17756 = _17755 + _17754;
                        uint _17757 = asuint(_17756);
                        bool _17761 = _15422 && ((0.0f == _17751) ? (!(0.0f >= _17756)) : true);
                        uint _29455;
                        uint _29456;
                        uint _29457;
                        uint _29458;
                        uint _29459;
                        uint _29460;
                        bool _62038;
                        bool _64858;
                        if (countbits(WaveActiveBallot(_201 ? (_15349 ? false : _17761) : (_15349 ? false : (_15410 && _17761))).x) != 0u)
                        {
                            precise float _17771 = _16826 * asfloat(_17747);
                            bool _17773 = 0.0f < _17751;
                            bool _17774 = 5u != _15655;
                            precise float _17776 = _16833 * asfloat(_17746);
                            precise float _17777 = _17776 + _17771;
                            precise float _17780 = _16834 * asfloat(_17748);
                            precise float _17781 = _17780 + _17777;
                            float _17782 = asfloat(2147483647u & _15729);
                            precise float _17783 = 0.5f * _17782;
                            precise float _17784 = _17781 * _17781;
                            bool _17787 = _15422 && (_17773 && (_17774 && (0u == (3104u & _17740))));
                            precise float _17793 = 0.004999999888241291046142578125f * _17783;
                            precise float _17794 = _17793 + 0.0f;
                            float _17796 = asfloat((_201 ? (_15349 ? false : _17787) : (_15349 ? false : (_15410 && _17787))) ? 1000593162u : 981668463u);
                            precise float _17797 = _16140 * _17796;
                            precise float _17798 = _17797 + _17796;
                            precise float _17799 = (-0.0f) - _17784;
                            precise float _17800 = _17799 * _17784;
                            precise float _17801 = _17800 + 1.0f;
                            uint _17807 = asuint(asfloat(table_lists.Load<uint>((_1674 >> 2u) * 4 + 0)));
                            bool _17809 = (_17807 >> 31u) != 0u;
                            uint _17813 = min((_17809 ? HEAP_VIEW_SLOT : _17807), NULL_SLOT);
                            uint _17817 = min(((_17809 ? (_17807 << 4u) : 0u) + 256u), 2147483584u) >> 2u;
                            float2 _17824 = asfloat(uint2(heap_ByteAddressBuffer(_17813).Load<uint>(_17817 * 4 + 0), heap_ByteAddressBuffer(_17813).Load<uint>((_17817 + 1u) * 4 + 0)));
                            float _17825 = _17824.x;
                            bool _17827 = _15422 && _15703;
                            bool _17831 = _201 ? (_15349 ? false : _17827) : (_15349 ? false : (_15410 && _17827));
                            uint _17832 = _17831 ? 0u : asuint(_17794);
                            precise float _17833 = clamp(_17801, 0.0f, 1.0f) * _17798;
                            uint _17834 = asuint(_17833);
                            float _17842 = (((_17834 | _17832) & 2147483647u) == 0u) ? asfloat(_17834 & _17832) : max(_17833, asfloat(_17832));
                            precise float _17843 = _15757 * _17842;
                            precise float _17844 = _17843 + _15750;
                            uint _17845 = asuint(_17844);
                            precise float _17846 = _15755 * _17842;
                            precise float _17847 = _17846 + _15748;
                            uint _17848 = asuint(_17847);
                            precise float _17849 = _15753 * _17842;
                            precise float _17850 = _17849 + _15744;
                            uint _17851 = asuint(_17850);
                            bool _17852 = _15422 && _16061;
                            uint _17857 = (_201 ? (_15349 ? false : _17852) : (_15349 ? false : (_15410 && _17852))) ? 16u : 32u;
                            bool _17858 = _17825 <= _17782;
                            bool _17859 = !_17858;
                            uint _17986;
                            uint _17987;
                            if (_201 ? _17859 : (_15410 ? _17859 : true))
                            {
                                _17986 = _17857;
                                _17987 = _17741;
                            }
                            else
                            {
                                uint _17866 = asuint(asfloat(table_lists.Load<uint>((_868 >> 2u) * 4 + 0)));
                                uint _17867 = min(_17866, NULL_SLOT);
                                uint _17876 = asuint(asfloat(view_shifts.Load<uint>((min((min(_17866, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                                uint _17877 = 1532u + _17876;
                                uint _17886 = 1536u + _17876;
                                uint _17895 = 1520u + _17876;
                                precise float _17908 = 0.3333333432674407958984375f * float(asuint(asfloat(heap_ByteAddressBuffer(_17867).Load<uint>((min(((_17886 < _17876) ? 1536u : _17886), 2147483584u) >> 2u) * 4 + 0))) + _143);
                                precise float _17909 = 0.3333333432674407958984375f * float(asuint(asfloat(heap_ByteAddressBuffer(_17867).Load<uint>((min(((_17877 < _17876) ? 1532u : _17877), 2147483584u) >> 2u) * 4 + 0))) + _99);
                                float _17910 = frac(_17908);
                                float _17912 = (_17910 >= 1.0f) ? 0.999999940395355224609375f : _17910;
                                precise float _17913 = (-0.0f) - _17908;
                                bool _17916 = _15422 && (_17858 && (_17908 >= _17913));
                                precise float _17921 = (-0.0f) - _17912;
                                float _17923 = frac(_17909);
                                float _17925 = (_17923 >= 1.0f) ? 0.999999940395355224609375f : _17923;
                                precise float _17926 = (-0.0f) - _17909;
                                precise float _17928 = 3.0f * ((_201 ? (_15349 ? false : _17916) : (_15349 ? false : (_15410 && _17916))) ? _17912 : _17921);
                                bool _17930 = _15422 && (_17858 && (_17909 >= _17926));
                                precise float _17935 = (-0.0f) - _17925;
                                precise float _17937 = 3.0f * _17928;
                                precise float _17938 = 3.0f * ((_201 ? (_15349 ? false : _17930) : (_15349 ? false : (_15410 && _17930))) ? _17925 : _17935);
                                precise float _17939 = _17938 + _17937;
                                uint _17941 = asuint(asfloat(heap_ByteAddressBuffer(_17867).Load<uint>((min(((_17895 < _17876) ? 1520u : _17895), 2147483584u) >> 2u) * 4 + 0))) + uint(int(_17939));
                                uint _17946 = uint((954437177ull * uint64_t(_17941)) >> 32ull) >> 1u;
                                uint _17949 = _17941 - ((_17946 << 3u) + _17946);
                                bool _17950 = 0u != _17949;
                                bool _17952 = _201 ? _17950 : (_15410 && _17950);
                                precise float _17967 = 0.100000001490116119384765625f * asfloat(_17952 ? asuint(float((_17952 ? ((407331666u >> ((_17952 ? (28u & (_17952 ? ((_17949 << 2u) + 28u) : 1063675494u)) : 1063675494u) & 31u)) & 15u) : 1063675494u) & 255u)) : 1063675494u);
                                precise float _17970 = _17824.y - _17825;
                                precise float _17971 = _17782 - _17825;
                                precise float _17973 = 1.0f / _17970;
                                precise float _17974 = _17971 * _17973;
                                bool _17979 = _15422 && (_17858 && (asfloat(_17952 ? asuint(_17967) : 1063675494u) > clamp(_17974, 0.0f, 1.0f)));
                                _17986 = ((_201 ? (_15349 ? false : _17979) : (_15349 ? false : (_15410 && _17979))) ? 0u : 128u) | _17857;
                                _17987 = asuint(_17971);
                            }
                            bool _17988 = 0.0f > _17756;
                            bool _17991 = _17773 ? (_17774 ? (!_17988) : true) : true;
                            uint _18149;
                            uint _18150;
                            uint _18151;
                            if (_201 ? _17991 : (_15410 ? _17991 : true))
                            {
                                _18149 = _17845;
                                _18150 = _17848;
                                _18151 = _17851;
                            }
                            else
                            {
                                bool _17994 = 0u == _15655;
                                bool _17995 = !_17994;
                                uint _18072;
                                if (_201 ? _17995 : (_15410 ? _17995 : true))
                                {
                                    _18072 = 0u;
                                }
                                else
                                {
                                    uint _18006 = asuint(asfloat(table_lists.Load<uint>((min((((_205 + 608u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                                    uint _18007 = min(_18006, NULL_SLOT);
                                    uint _18016 = asuint(asfloat(view_shifts.Load<uint>((min((min(_18006, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                                    uint _18018 = (((uint(_16200) << 8u) | uint(_16199)) * 48u) + 12u;
                                    uint _18019 = _18018 + _18016;
                                    uint _18036 = asuint(asfloat(table_lists.Load<uint>((min((((_205 + 96u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                                    uint _18037 = min(_18036, NULL_SLOT);
                                    uint _18046 = asuint(asfloat(view_shifts.Load<uint>((min((min(_18036, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                                    uint _18049 = ((asuint(asfloat(heap_ByteAddressBuffer(_18007).Load<uint>((min(((_18019 < _18016) ? _18018 : _18019), 2147483584u) >> 2u) * 4 + 0))) >> 16u) * 32u) + 24u;
                                    uint _18050 = _18049 + _18046;
                                    bool _18066 = _15422 && (_17773 && (_17774 && (_17988 && (_17994 && (1u == (1u & (asuint(asfloat(heap_ByteAddressBuffer(_18037).Load<uint>((min(((_18050 < _18046) ? _18049 : _18050), 2147483584u) >> 2u) * 4 + 0))) >> 20u)))))));
                                    _18072 = (_201 ? (_15349 ? false : _18066) : (_15349 ? false : (_15410 && _18066))) ? 4294967295u : 0u;
                                }
                                bool _18073 = 4294967295u == _18072;
                                uint _64052;
                                uint _64053;
                                uint _64054;
                                if (_201 ? _18073 : (_15410 ? _18073 : true))
                                {
                                    _64052 = _17845;
                                    _64053 = _17848;
                                    _64054 = _17851;
                                }
                                else
                                {
                                    bool _18078 = !(0u != _17742);
                                    uint _18136;
                                    if (_201 ? _18078 : (_15410 ? _18078 : true))
                                    {
                                        _18136 = _17831 ? 1022739087u : 1036831949u;
                                    }
                                    else
                                    {
                                        uint _18089 = asuint(asfloat(table_lists.Load<uint>((min((((_205 + 640u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                                        uint _18090 = min(_18089, NULL_SLOT);
                                        uint _18099 = asuint(asfloat(view_shifts.Load<uint>((min((min(_18089, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                                        precise float _18100 = 1.0f - _17751;
                                        uint _18102 = _17742 * 48u;
                                        uint _18103 = _18102 + 36u;
                                        uint _18104 = _18103 + _18099;
                                        uint _18112 = _18102 + 40u;
                                        uint _18113 = _18112 + _18099;
                                        float _18120 = asfloat(heap_ByteAddressBuffer(_18090).Load<uint>((min(((_18113 < _18099) ? _18112 : _18113), 2147483584u) >> 2u) * 4 + 0));
                                        uint _18121 = _18102 + 44u;
                                        uint _18122 = _18121 + _18099;
                                        precise float _18130 = asfloat(heap_ByteAddressBuffer(_18090).Load<uint>((min(((_18104 < _18099) ? _18103 : _18104), 2147483584u) >> 2u) * 4 + 0)) * log2(_18100);
                                        precise float _18131 = asfloat(heap_ByteAddressBuffer(_18090).Load<uint>((min(((_18122 < _18099) ? _18121 : _18122), 2147483584u) >> 2u) * 4 + 0)) - _18120;
                                        precise float _18133 = exp2(_18130) * _18131;
                                        precise float _18134 = _18133 + _18120;
                                        _18136 = asuint(_18134);
                                    }
                                    precise float _18137 = (-0.0f) - _15757;
                                    float _18138 = asfloat(_18136);
                                    precise float _18139 = _18137 * _18138;
                                    precise float _18140 = _18139 + _15750;
                                    precise float _18142 = (-0.0f) - _15755;
                                    precise float _18143 = _18142 * _18138;
                                    precise float _18144 = _18143 + _15748;
                                    precise float _18146 = _15775 * _18138;
                                    precise float _18147 = _18146 + _15744;
                                    _64052 = asuint(_18140);
                                    _64053 = asuint(_18144);
                                    _64054 = asuint(_18147);
                                }
                                _18149 = _64052;
                                _18150 = _64053;
                                _18151 = _64054;
                            }
                            uint _18152 = _212 & 65535u;
                            uint64_t _18157 = (uint64_t(_211) | (uint64_t(_18152) << 32ull)) >> 8ull;
                            uint _18158 = uint(_18157);
                            uint4 _18165 = WaveActiveBallot(_201 ? (_15349 ? false : _15422) : (_15349 ? false : (_15410 && _15422)));
                            precise float _18168 = (-140.0f) + _17782;
                            float _18169 = asfloat(_15761 ? asuint(_15821) : 0u);
                            precise float _18170 = _15751 + _18169;
                            uint _18171 = asuint(_18170);
                            uint _18172 = WaveReadLaneAt(_18158, firstbitlow(_18165.x));
                            precise float _18173 = 0.01666666753590106964111328125f * _18168;
                            float _18174 = clamp(_18173, 0.0f, 1.0f);
                            float _18175 = abs(_17756);
                            uint _18177 = asuint(_18175);
                            float _18190 = (((981668463u | _18171) & 2147483647u) == 0u) ? asfloat(981668463u & _18171) : max(0.001000000047497451305389404296875f, _18170);
                            uint64_t _18192 = uint64_t(_18172) << 8ull;
                            precise float _18196 = (-2.0f) * _18174;
                            precise float _18197 = _18196 + 3.0f;
                            uint _18198 = uint(_18192) | 48u;
                            precise float _18199 = 1.0f / ((((1036831949u | _18177) & 2147483647u) == 0u) ? asfloat(1036831949u & _18177) : max(0.100000001490116119384765625f, _18175));
                            uint _18204 = min(((_18198 >> 16u) | ((uint(_18192 >> 32ull) & 255u) << 16u)), 2097151u);
                            uint _18207 = min((_18204 << 3u), 2147483584u) >> 2u;
                            float2 _18214 = asfloat(uint2(0u, 0u));
                            uint _18217 = asuint(_18214.x);
                            uint _18227 = min((_213 + _18217), NULL_SLOT);
                            uint _18236 = 1u;
                            precise float _18237 = _18174 * _18197;
                            uint _18244 = countbits((WaveGetLaneIndex() >= 32u) ? 4294967295u : ((1u << (WaveGetLaneIndex() & 31u)) - 1u));
                            precise float _18245 = _18174 * _18237;
                            precise float _18246 = 0.20000000298023223876953125f * _18199;
                            precise float _18247 = _18246 + _18169;
                            precise float _18248 = _18245 * (-5.0f);
                            precise float _18249 = _18248 + 8.5f;
                            precise float _18250 = _18247 + _18249;
                            bool _18251 = int(_18236) > int(0u);
                            precise float _18252 = _18190 + _18250;
                            bool _18253 = _15422 && _18251;
                            bool _18257 = _201 ? (_15349 ? false : _18253) : (_15349 ? false : (_15410 && _18253));
                            uint4 _18258 = WaveActiveBallot(_18257);
                            uint _18259 = _18258.x;
                            bool _18260 = !_18251;
                            uint _21558;
                            uint _21559;
                            uint _21560;
                            uint _21561;
                            uint _21562;
                            uint _21563;
                            uint _21564;
                            uint _21565;
                            uint _21566;
                            uint _21567;
                            uint _21568;
                            uint _21569;
                            bool _62040;
                            bool _64845;
                            if (_201 ? _18260 : (_15410 ? _18260 : true))
                            {
                                _21558 = _15327;
                                _21559 = _15328;
                                _21560 = _15330;
                                _21561 = 0u;
                                _21562 = 0u;
                                _21563 = 0u;
                                _21564 = 1166016512u;
                                _21565 = _17757;
                                _21566 = _17987;
                                _21567 = _17744;
                                _21568 = _17745;
                                _21569 = _17746;
                                _64845 = _64842;
                                _62040 = true;
                            }
                            else
                            {
                                // site 3 (console E 0x6f40, X 0x7de8): the walk is a host ray query of scene0; the root load before
                                // it (header +48) is the constant 1. The header comment says what each value is.
                                {
                                    float3 rq_origin = float3(asfloat(_18149), asfloat(_18150), asfloat(_18151));
                                    float3 rq_direction = float3(_16298, _16301, _16309);
                                    float rq_tmin = max(_18190, 0.0f);
                                    float rq_tmax = asfloat(1166016512u);
                                    bool rq_hit = false;
                                    float rq_t = 0.0f;
                                    float2 rq_bary = 0.0f.xx;
                                    bool rq_front = false;
                                    uint rq_count = 0u;
                                    if ((rq_tmin < rq_tmax) && !isnan(_18190) && !any(isnan(rq_origin)) && !any(isnan(rq_direction)))
                                    {
                                        RayQuery<RAY_FLAG_ACCEPT_FIRST_HIT_AND_END_SEARCH | RAY_FLAG_SKIP_PROCEDURAL_PRIMITIVES> rq;
                                        RayDesc rq_ray = { rq_origin, rq_tmin, rq_direction, rq_tmax };
                                        rq.TraceRayInline(scene0, RAY_FLAG_ACCEPT_FIRST_HIT_AND_END_SEARCH | RAY_FLAG_SKIP_PROCEDURAL_PRIMITIVES, 0xE5u, rq_ray);
                                        while (rq.Proceed())
                                        {
                                            // the walk's stop (console 0x7d14): the lane leaves where 65535u > its count of passes fails
                                            if (!(65535u > rq_count))
                                            {
                                                rq.Abort();
                                                break;
                                            }
                                            rq_count = rq_count + 1u;
                                            // a non-opaque candidate: the body decides; its commit ends the walk (accept-first)
                                            if ((rq.CandidateType() == CANDIDATE_NON_OPAQUE_TRIANGLE) && site3_commits(rq.CandidateTriangleRayT(),
                                                rq.CandidateInstanceID(), rq.CandidateInstanceContributionToHitGroupIndex(), rq.CandidateGeometryIndex(), _205, _16301, _18150, _16309, _18151, _16298, _18149, _64))
                                            {
                                                rq.CommitNonOpaqueTriangleHit();
                                                break;
                                            }
                                        }
                                        if (rq.CommittedStatus() == COMMITTED_TRIANGLE_HIT)
                                        {
                                            rq_hit = true;
                                            rq_t = rq.CommittedRayT();
                                            rq_bary = rq.CommittedTriangleBarycentrics();
                                            rq_front = rq.CommittedTriangleFrontFace();
                                            rt_contribution = rq.CommittedInstanceContributionToHitGroupIndex();
                                            rt_geometry = rq.CommittedGeometryIndex();
                                            rt_primitive = rq.CommittedPrimitiveIndex();
                                        }
                                    }
                                    _21558 = rq_hit ? asuint(rq_bary.y) : _15327; // v18 BaryJ
                                    _21559 = rq_hit ? asuint(rq_bary.x) : _15328; // v19 BaryI
                                    _21560 = rq_hit ? (rq_front ? 254u : 255u) : _15330; // v21 HitKind
                                    _21561 = rq_count; // v34 count
                                    _21562 = rq_hit ? 1u : 0u; // v37 Hit
                                    _21563 = rq_hit ? 1u : 0u; // v38 Instance
                                    _21564 = rq_hit ? asuint(rq_t) : 1166016512u; // v40 CommittedTOrEntry
                                    _21565 = _17757; // the walk's scratch: its value at E
                                    _21566 = _17987; // the walk's scratch: its value at E
                                    _21567 = _17744; // the walk's scratch: its value at E
                                    _21568 = _17745; // the walk's scratch: its value at E
                                    _21569 = _17746; // the walk's scratch: its value at E
                                    _64845 = _64842; // as at a walk left normally
                                    _62040 = true; // as at a walk left normally
                                }
                            }
                            uint _63560;
                            uint _63564;
                            uint _63568;
                            uint _63572;
                            uint _63576;
                            uint _63580;
                            bool _64857;
                            bool _64919;
                            if (_62040)
                            {
                                uint _25114;
                                uint _25115;
                                uint _25116;
                                uint _25117;
                                uint _25118;
                                uint _25119;
                                uint _25120;
                                uint _25121;
                                uint _25122;
                                uint _25123;
                                uint _25124;
                                uint _25125;
                                uint _25126;
                                uint _25127;
                                bool _62050;
                                bool _64851;
                                if (0u != _21562)
                                {
                                    uint _21572 = _211 & 4294967040u;
                                    uint _21573 = _18152 & 255u;
                                    uint64_t _21575 = uint64_t(_21563 >> 3u) << 6ull;
                                    uint _21576 = uint(_21575);
                                    uint _21579 = _21576 + _21572;
                                    uint _21585 = 52u | _21579;
                                    uint _21588 = (((_21573 + uint(_21575 >> 32ull)) + uint(_21579 < _21576)) & 255u) << 16u;
                                    uint _21590 = min(((_21585 >> 16u) | _21588), 2097151u);
                                    uint _21593 = min((_21590 << 3u), 2147483584u) >> 2u;
                                    float2 _21600 = asfloat(uint2(0u, 0u));
                                    uint _21603 = asuint(_21600.x);
                                    uint _21613 = min((_213 + _21603), NULL_SLOT);
                                    uint _21620 = rt_contribution;
                                    uint _21716;
                                    if (!(0u != _21563))
                                    {
                                        _21716 = 0u;
                                    }
                                    else
                                    {
                                        uint _21625 = 60u | _21579;
                                        uint _21628 = min(((_21625 >> 16u) | _21588), 2097151u);
                                        uint _21631 = min((_21628 << 3u), 2147483584u) >> 2u;
                                        float2 _21638 = asfloat(uint2(0u, 0u));
                                        uint _21641 = asuint(_21638.x);
                                        uint _21651 = min((_213 + _21641), NULL_SLOT);
                                        uint _21658 = 0u;
                                        uint64_t _21663 = uint64_t(_21562 >> 3u) << 6ull;
                                        uint64_t _21668 = uint64_t(asuint(asfloat(_21658))) << 8ull;
                                        uint _21669 = uint(_21668);
                                        uint _21672 = _21669 + uint(_21663);
                                        uint _21677 = 48u | _21672;
                                        uint _21682 = min(((_21677 >> 16u) | ((((uint(_21668 >> 32ull) + uint(_21663 >> 32ull)) + uint(_21672 < _21669)) & 255u) << 16u)), 2097151u);
                                        uint _21685 = min((_21682 << 3u), 2147483584u) >> 2u;
                                        float2 _21692 = asfloat(uint2(0u, 0u));
                                        uint _21695 = asuint(_21692.x);
                                        uint _21705 = min((_213 + _21695), NULL_SLOT);
                                        _21716 = asuint(asfloat((rt_geometry << 8u))) >> 8u;
                                    }
                                    bool _21717 = 254u != _21560;
                                    float _21718 = asfloat(_21564);
                                    bool _21719 = 0.4000000059604644775390625f > _21718;
                                    uint _21720 = _21716 + (16383u & asuint(asfloat(_21620)));
                                    uint _63744;
                                    uint _63747;
                                    uint _63750;
                                    uint _63753;
                                    uint _63756;
                                    uint _63759;
                                    uint _63762;
                                    uint _63765;
                                    uint _63768;
                                    uint _63771;
                                    uint _63774;
                                    uint _63777;
                                    uint _63780;
                                    uint _63783;
                                    bool _64850;
                                    bool _64924;
                                    if (_21717 ? (!_21719) : true)
                                    {
                                        _63744 = _21558;
                                        _63747 = _21559;
                                        _63750 = _21561;
                                        _63753 = _21562;
                                        _63756 = _21563;
                                        _63759 = _21720;
                                        _63762 = _21564;
                                        _63765 = _21564;
                                        _63768 = _21565;
                                        _63771 = _21567;
                                        _63774 = _21568;
                                        _63777 = _21569;
                                        _63780 = _17749;
                                        _63783 = 0u;
                                        _64850 = _64845;
                                        _64924 = true;
                                    }
                                    else
                                    {
                                        uint _21726 = min((((_205 + 256u) >> 5u) << 2u), 2147483584u);
                                        uint _21731 = asuint(asfloat(table_lists.Load<uint>((_21726 >> 2u) * 4 + 0)));
                                        uint _21732 = min(_21731, NULL_SLOT);
                                        uint _21741 = asuint(asfloat(view_shifts.Load<uint>((min((min(_21731, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                                        uint _21742 = _21720 * 116u;
                                        uint _21743 = _21742 + _21741;
                                        uint _63743;
                                        uint _63746;
                                        uint _63749;
                                        uint _63752;
                                        uint _63755;
                                        uint _63758;
                                        uint _63761;
                                        uint _63764;
                                        uint _63767;
                                        uint _63770;
                                        uint _63773;
                                        uint _63776;
                                        uint _63779;
                                        uint _63782;
                                        bool _64849;
                                        bool _64923;
                                        if (1u == (1u & (asuint(asfloat(heap_ByteAddressBuffer(_21732).Load<uint>((min(((_21743 < _21741) ? _21742 : _21743), 2147483584u) >> 2u) * 4 + 0))) >> 13u)))
                                        {
                                            bool _21755 = _21717 && _21719;
                                            uint4 _21756 = WaveActiveBallot(_21755);
                                            uint _21759 = WaveReadLaneAt(_18158, firstbitlow(_21756.x));
                                            precise float _21760 = 0.001000000047497451305389404296875f + _21718;
                                            uint64_t _21762 = uint64_t(_21759) << 8ull;
                                            precise float _21767 = _16309 * _21760;
                                            precise float _21768 = _21767 + asfloat(_18151);
                                            uint _21769 = uint(_21762) | 48u;
                                            precise float _21771 = _16301 * _21760;
                                            precise float _21772 = _21771 + asfloat(_18150);
                                            uint _21777 = min(((_21769 >> 16u) | ((uint(_21762 >> 32ull) & 255u) << 16u)), 2097151u);
                                            uint _21780 = min((_21777 << 3u), 2147483584u) >> 2u;
                                            float2 _21787 = asfloat(uint2(0u, 0u));
                                            uint _21790 = asuint(_21787.x);
                                            uint _21800 = min((_213 + _21790), NULL_SLOT);
                                            uint _21809 = 1u;
                                            precise float _21811 = _16298 * _21760;
                                            precise float _21812 = _21811 + asfloat(_18149);
                                            bool _21813 = int(_21809) > int(0u);
                                            uint4 _21816 = WaveActiveBallot(_21717 && (_21719 && _21813));
                                            uint _21817 = _21816.x;
                                            uint _25089;
                                            uint _25090;
                                            uint _25091;
                                            uint _25092;
                                            uint _25093;
                                            uint _25094;
                                            uint _25095;
                                            uint _25096;
                                            uint _25097;
                                            uint _25098;
                                            uint _25099;
                                            uint _25100;
                                            bool _62052;
                                            bool _64848;
                                            if (_21813)
                                            {
                                                // site 4 (console E 0x7fd8, X 0x8e48): the walk is a host ray query of scene0; the root load before
                                                // it (header +48) is the constant 1. The header comment says what each value is.
                                                {
                                                    float3 rq_origin = float3(_21812, _21772, _21768);
                                                    float3 rq_direction = float3(_16298, _16301, _16309);
                                                    float rq_tmin = max(_18190, 0.0f);
                                                    float rq_tmax = asfloat(1166016512u);
                                                    bool rq_hit = false;
                                                    float rq_t = 0.0f;
                                                    float2 rq_bary = 0.0f.xx;
                                                    bool rq_front = false;
                                                    uint rq_count = 0u;
                                                    if ((rq_tmin < rq_tmax) && !isnan(_18190) && !any(isnan(rq_origin)) && !any(isnan(rq_direction)))
                                                    {
                                                        RayQuery<RAY_FLAG_ACCEPT_FIRST_HIT_AND_END_SEARCH | RAY_FLAG_SKIP_PROCEDURAL_PRIMITIVES> rq;
                                                        RayDesc rq_ray = { rq_origin, rq_tmin, rq_direction, rq_tmax };
                                                        rq.TraceRayInline(scene0, RAY_FLAG_ACCEPT_FIRST_HIT_AND_END_SEARCH | RAY_FLAG_SKIP_PROCEDURAL_PRIMITIVES, 0xE5u, rq_ray);
                                                        while (rq.Proceed())
                                                        {
                                                            // the walk's stop (console 0x8d74): the lane leaves where 65535u > its count of passes fails
                                                            if (!(65535u > rq_count))
                                                            {
                                                                rq.Abort();
                                                                break;
                                                            }
                                                            rq_count = rq_count + 1u;
                                                            // a non-opaque candidate: the body decides; its commit ends the walk (accept-first)
                                                            if ((rq.CandidateType() == CANDIDATE_NON_OPAQUE_TRIANGLE) && site4_commits(rq.CandidateTriangleRayT(),
                                                                rq.CandidateInstanceID(), rq.CandidateInstanceContributionToHitGroupIndex(), rq.CandidateGeometryIndex(), _21726, _16298, _21812, _16309, _21768, _205, _16301, _21772, _64))
                                                            {
                                                                rq.CommitNonOpaqueTriangleHit();
                                                                break;
                                                            }
                                                        }
                                                        if (rq.CommittedStatus() == COMMITTED_TRIANGLE_HIT)
                                                        {
                                                            rq_hit = true;
                                                            rq_t = rq.CommittedRayT();
                                                            rq_bary = rq.CommittedTriangleBarycentrics();
                                                            rq_front = rq.CommittedTriangleFrontFace();
                                                            rt_contribution = rq.CommittedInstanceContributionToHitGroupIndex();
                                                            rt_geometry = rq.CommittedGeometryIndex();
                                                            rt_primitive = rq.CommittedPrimitiveIndex();
                                                        }
                                                    }
                                                    _25089 = rq_hit ? asuint(rq_bary.y) : _21558; // v18 BaryJ
                                                    _25090 = rq_hit ? asuint(rq_bary.x) : _21559; // v19 BaryI
                                                    _25091 = rq_hit ? asuint(rq_t) : 1166016512u; // v21 CommittedTOrEntry
                                                    _25092 = rq_count; // v34 count
                                                    _25093 = rq_hit ? 1u : 0u; // v37 Hit
                                                    _25094 = rq_hit ? 1u : 0u; // v38 Instance
                                                    _25095 = _21565; // the walk's scratch: its value at E
                                                    _25096 = _21567; // the walk's scratch: its value at E
                                                    _25097 = _21568; // the walk's scratch: its value at E
                                                    _25098 = _21569; // the walk's scratch: its value at E
                                                    _25099 = _17749; // the walk's scratch: its value at E
                                                    _25100 = 0u; // the walk's scratch: its value at E
                                                    _64848 = _64845; // as at a walk left normally
                                                    _62052 = true; // as at a walk left normally
                                                }
                                            }
                                            else
                                            {
                                                _25089 = _21558;
                                                _25090 = _21559;
                                                _25091 = 1166016512u;
                                                _25092 = 0u;
                                                _25093 = 0u;
                                                _25094 = 0u;
                                                _25095 = _21565;
                                                _25096 = _21567;
                                                _25097 = _21568;
                                                _25098 = _21569;
                                                _25099 = _17749;
                                                _25100 = 0u;
                                                _64848 = _64845;
                                                _62052 = true;
                                            }
                                            uint _63742;
                                            uint _63745;
                                            uint _63748;
                                            uint _63751;
                                            uint _63754;
                                            uint _63757;
                                            uint _63760;
                                            uint _63763;
                                            uint _63766;
                                            uint _63769;
                                            uint _63772;
                                            uint _63775;
                                            uint _63778;
                                            uint _63781;
                                            bool _64922;
                                            if (_62052)
                                            {
                                                _63742 = _25089;
                                                _63745 = _25090;
                                                _63748 = _25092;
                                                _63751 = _25093;
                                                _63754 = _25094;
                                                _63757 = _21720;
                                                _63760 = _25091;
                                                _63763 = 3296329728u;
                                                _63766 = _25095;
                                                _63769 = _25096;
                                                _63772 = _25097;
                                                _63775 = _25098;
                                                _63778 = _25099;
                                                _63781 = _25100;
                                                _64922 = true;
                                            }
                                            else
                                            {
                                                _63742 = _917;
                                                _63745 = _917;
                                                _63748 = _917;
                                                _63751 = _917;
                                                _63754 = _917;
                                                _63757 = _917;
                                                _63760 = _917;
                                                _63763 = _917;
                                                _63766 = _917;
                                                _63769 = _917;
                                                _63772 = _917;
                                                _63775 = _917;
                                                _63778 = _917;
                                                _63781 = _917;
                                                _64922 = false;
                                            }
                                            _63743 = _63742;
                                            _63746 = _63745;
                                            _63749 = _63748;
                                            _63752 = _63751;
                                            _63755 = _63754;
                                            _63758 = _63757;
                                            _63761 = _63760;
                                            _63764 = _63763;
                                            _63767 = _63766;
                                            _63770 = _63769;
                                            _63773 = _63772;
                                            _63776 = _63775;
                                            _63779 = _63778;
                                            _63782 = _63781;
                                            _64849 = _64848;
                                            _64923 = _64922;
                                        }
                                        else
                                        {
                                            _63743 = _21558;
                                            _63746 = _21559;
                                            _63749 = _21561;
                                            _63752 = _21562;
                                            _63755 = _21563;
                                            _63758 = _21720;
                                            _63761 = _21564;
                                            _63764 = _21564;
                                            _63767 = _21565;
                                            _63770 = _21567;
                                            _63773 = _21568;
                                            _63776 = _21569;
                                            _63779 = _17749;
                                            _63782 = 0u;
                                            _64849 = _64845;
                                            _64923 = true;
                                        }
                                        _63744 = _63743;
                                        _63747 = _63746;
                                        _63750 = _63749;
                                        _63753 = _63752;
                                        _63756 = _63755;
                                        _63759 = _63758;
                                        _63762 = _63761;
                                        _63765 = _63764;
                                        _63768 = _63767;
                                        _63771 = _63770;
                                        _63774 = _63773;
                                        _63777 = _63776;
                                        _63780 = _63779;
                                        _63783 = _63782;
                                        _64850 = _64849;
                                        _64924 = _64923;
                                    }
                                    _25114 = _63744;
                                    _25115 = _63747;
                                    _25116 = _63750;
                                    _25117 = _63753;
                                    _25118 = _63756;
                                    _25119 = _63759;
                                    _25120 = _63762;
                                    _25121 = _63765;
                                    _25122 = _63768;
                                    _25123 = _63771;
                                    _25124 = _63774;
                                    _25125 = _63777;
                                    _25126 = _63780;
                                    _25127 = _63783;
                                    _64851 = _64850;
                                    _62050 = _64924;
                                }
                                else
                                {
                                    _25114 = _21558;
                                    _25115 = _21559;
                                    _25116 = _21561;
                                    _25117 = _21562;
                                    _25118 = _21563;
                                    _25119 = 0u;
                                    _25120 = _21564;
                                    _25121 = 3296329728u;
                                    _25122 = _21565;
                                    _25123 = _21567;
                                    _25124 = _21568;
                                    _25125 = _21569;
                                    _25126 = _17749;
                                    _25127 = 0u;
                                    _64851 = _64845;
                                    _62050 = true;
                                }
                                uint _63559;
                                uint _63563;
                                uint _63567;
                                uint _63571;
                                uint _63575;
                                uint _63579;
                                bool _64856;
                                bool _64918;
                                if (_62050)
                                {
                                    uint _28514;
                                    uint _28515;
                                    uint _28516;
                                    uint _28517;
                                    uint _28518;
                                    uint _28519;
                                    uint _28520;
                                    uint _28521;
                                    uint _28522;
                                    uint _28523;
                                    uint _28524;
                                    bool _62062;
                                    bool _64855;
                                    if (0u == _25117)
                                    {
                                        uint _25129 = _210 & 65535u;
                                        uint64_t _25134 = (uint64_t(_206) | (uint64_t(_25129) << 32ull)) >> 8ull;
                                        uint _25135 = uint(_25134);
                                        uint _25137 = uint(_25134 >> 32ull);
                                        uint4 _25138 = WaveActiveBallot(true);
                                        uint _25141 = WaveReadLaneAt(_25135, firstbitlow(_25138.x));
                                        uint _25142 = 516u | _17986;
                                        uint64_t _25144 = uint64_t(_25141) << 8ull;
                                        uint _25148 = uint(_25144) | 48u;
                                        uint _25153 = min(((_25148 >> 16u) | ((uint(_25144 >> 32ull) & 255u) << 16u)), 2097151u);
                                        uint _25156 = min((_25153 << 3u), 2147483584u) >> 2u;
                                        float2 _25163 = asfloat(uint2(0u, 0u));
                                        uint _25166 = asuint(_25163.x);
                                        uint _25176 = min((_213 + _25166), NULL_SLOT);
                                        uint _25185 = 1u;
                                        bool _25186 = int(_25185) > int(0u);
                                        uint4 _25187 = WaveActiveBallot(_25186);
                                        uint _25188 = _25187.x;
                                        uint _63591;
                                        uint _63593;
                                        uint _63595;
                                        uint _63597;
                                        uint _63599;
                                        uint _63601;
                                        uint _63603;
                                        uint _63605;
                                        uint _63607;
                                        uint _63609;
                                        uint _63611;
                                        bool _64854;
                                        bool _64928;
                                        if (_25186)
                                        {
                                            // site 5 (console E 0x8f30, X 0x9e08): the walk is a host ray query of scene1; the root load before
                                            // it (header +48) is the constant 1. The header comment says what each value is.
                                            {
                                                float3 rq_origin = float3(asfloat(_18149), asfloat(_18150), asfloat(_18151));
                                                float3 rq_direction = float3(_16298, _16301, _16309);
                                                float rq_tmin = max(_18252, 0.0f);
                                                float rq_tmax = asfloat(1166016512u);
                                                bool rq_hit = false;
                                                float rq_t = 0.0f;
                                                float2 rq_bary = 0.0f.xx;
                                                bool rq_front = false;
                                                uint rq_count = 0u;
                                                if ((rq_tmin < rq_tmax) && !isnan(_18252) && !any(isnan(rq_origin)) && !any(isnan(rq_direction)))
                                                {
                                                    RayQuery<RAY_FLAG_ACCEPT_FIRST_HIT_AND_END_SEARCH | RAY_FLAG_SKIP_PROCEDURAL_PRIMITIVES> rq;
                                                    RayDesc rq_ray = { rq_origin, rq_tmin, rq_direction, rq_tmax };
                                                    rq.TraceRayInline(scene1, _25142, 0xA0u, rq_ray);
                                                    while (rq.Proceed())
                                                    {
                                                        // the walk's stop (console 0x9d34): the lane leaves where 65535u > its count of passes fails
                                                        if (!(65535u > rq_count))
                                                        {
                                                            rq.Abort();
                                                            break;
                                                        }
                                                        rq_count = rq_count + 1u;
                                                        // a non-opaque candidate: the body decides; its commit ends the walk (accept-first)
                                                        if ((rq.CandidateType() == CANDIDATE_NON_OPAQUE_TRIANGLE) && site5_commits(rq.CandidateTriangleRayT(),
                                                            rq.CandidateInstanceID(), rq.CandidateInstanceContributionToHitGroupIndex(), rq.CandidateGeometryIndex(), _205, _16301, _18150, _16309, _18151, _16298, _18149, _64))
                                                        {
                                                            rq.CommitNonOpaqueTriangleHit();
                                                            break;
                                                        }
                                                    }
                                                    if (rq.CommittedStatus() == COMMITTED_TRIANGLE_HIT)
                                                    {
                                                        rq_hit = true;
                                                        rq_t = rq.CommittedRayT();
                                                        rq_bary = rq.CommittedTriangleBarycentrics();
                                                        rq_front = rq.CommittedTriangleFrontFace();
                                                        rt_contribution = rq.CommittedInstanceContributionToHitGroupIndex();
                                                        rt_geometry = rq.CommittedGeometryIndex();
                                                        rt_primitive = rq.CommittedPrimitiveIndex();
                                                    }
                                                }
                                                _63593 = rq_hit ? asuint(rq_bary.y) : _25114; // v18 BaryJ
                                                _63595 = rq_hit ? asuint(rq_bary.x) : _25115; // v19 BaryI
                                                _63597 = rq_count; // v34 count
                                                _63599 = rq_hit ? 1u : 0u; // v37 Hit
                                                _63601 = rq_hit ? 1u : 0u; // v38 Instance
                                                _63603 = rq_hit ? asuint(rq_t) : 1166016512u; // v40 CommittedTOrEntry
                                                _63591 = _25135; // the walk's scratch: its value at E
                                                _63605 = _25137; // the walk's scratch: its value at E
                                                _63607 = _25123; // the walk's scratch: its value at E
                                                _63609 = _25124; // the walk's scratch: its value at E
                                                _63611 = _25125; // the walk's scratch: its value at E
                                                _64854 = _64851; // as at a walk left normally
                                                _64928 = true; // as at a walk left normally
                                            }
                                        }
                                        else
                                        {
                                            _63591 = _25135;
                                            _63593 = _25114;
                                            _63595 = _25115;
                                            _63597 = 0u;
                                            _63599 = 0u;
                                            _63601 = 0u;
                                            _63603 = 1166016512u;
                                            _63605 = _25137;
                                            _63607 = _25123;
                                            _63609 = _25124;
                                            _63611 = _25125;
                                            _64854 = _64851;
                                            _64928 = true;
                                        }
                                        _28514 = _63591;
                                        _28515 = _63593;
                                        _28516 = _63595;
                                        _28517 = _63597;
                                        _28518 = _63599;
                                        _28519 = _63601;
                                        _28520 = _63603;
                                        _28521 = _63605;
                                        _28522 = _63607;
                                        _28523 = _63609;
                                        _28524 = _63611;
                                        _64855 = _64854;
                                        _62062 = _64928;
                                    }
                                    else
                                    {
                                        _28514 = _18158;
                                        _28515 = _25114;
                                        _28516 = _25115;
                                        _28517 = _25116;
                                        _28518 = _25117;
                                        _28519 = _25118;
                                        _28520 = _25120;
                                        _28521 = uint(_18157 >> 32ull);
                                        _28522 = _25123;
                                        _28523 = _25124;
                                        _28524 = _25125;
                                        _64855 = _64851;
                                        _62062 = true;
                                    }
                                    uint _63558;
                                    uint _63562;
                                    uint _63566;
                                    uint _63570;
                                    uint _63574;
                                    uint _63578;
                                    bool _64917;
                                    if (_62062)
                                    {
                                        bool _28525 = 0u != _28518;
                                        bool _28526 = 65534u < _28517;
                                        uint _28794;
                                        uint _28795;
                                        uint _28796;
                                        uint _28797;
                                        uint _28798;
                                        uint _28799;
                                        uint _28800;
                                        if (_28525 ? false : (!_28526))
                                        {
                                            _28794 = 0u;
                                            _28795 = 0u;
                                            _28796 = 0u;
                                            _28797 = 0u;
                                            _28798 = _18150;
                                            _28799 = _25119;
                                            _28800 = _25121;
                                        }
                                        else
                                        {
                                            uint64_t _28534 = (uint64_t(_28514) | (uint64_t(_28521) << 32ull)) << 8ull;
                                            uint64_t _28539 = uint64_t(_28519 >> 3u) << 6ull;
                                            uint _28540 = uint(_28539);
                                            uint _28544 = _28540 + uint(_28534);
                                            bool _28545 = _28544 < _28540;
                                            bool _28551 = 0u != _28519;
                                            uint _28552 = 52u | _28544;
                                            uint _28555 = (((uint(_28539 >> 32ull) + (255u & uint(_28534 >> 32ull))) + uint(_28525 ? _28545 : (_28526 && _28545))) & 255u) << 16u;
                                            uint _28557 = min(((_28552 >> 16u) | _28555), 2097151u);
                                            uint _28560 = min((_28557 << 3u), 2147483584u) >> 2u;
                                            float2 _28567 = asfloat(uint2(0u, 0u));
                                            uint _28570 = asuint(_28567.x);
                                            uint _28580 = min((_213 + _28570), NULL_SLOT);
                                            uint _28587 = rt_contribution;
                                            bool _28592 = _28525 ? (!_28551) : true;
                                            uint _28686;
                                            uint _28687;
                                            if (_28592)
                                            {
                                                _28686 = 0u;
                                                _28687 = _18150;
                                            }
                                            else
                                            {
                                                uint _28593 = 60u | _28544;
                                                uint _28597 = min(((_28593 >> 16u) | _28555), 2097151u);
                                                uint _28600 = min((_28597 << 3u), 2147483584u) >> 2u;
                                                float2 _28607 = asfloat(uint2(0u, 0u));
                                                uint _28610 = asuint(_28607.x);
                                                uint _28620 = min((_213 + _28610), NULL_SLOT);
                                                uint _28627 = 0u;
                                                uint64_t _28631 = uint64_t(_28518 >> 3u) << 6ull;
                                                uint _28632 = uint(_28631);
                                                uint64_t _28636 = uint64_t(asuint(asfloat(_28627))) << 8ull;
                                                uint _28637 = uint(_28636);
                                                uint _28640 = _28637 + _28632;
                                                uint _28647 = 48u | _28640;
                                                uint _28652 = min(((_28647 >> 16u) | ((((uint(_28636 >> 32ull) + uint(_28631 >> 32ull)) + uint(_28525 && (_28551 && (_28640 < _28637)))) & 255u) << 16u)), 2097151u);
                                                uint _28655 = min((_28652 << 3u), 2147483584u) >> 2u;
                                                float2 _28662 = asfloat(uint2(0u, 0u));
                                                uint _28665 = asuint(_28662.x);
                                                uint _28675 = min((_213 + _28665), NULL_SLOT);
                                                _28686 = asuint(asfloat((rt_geometry << 8u))) >> 8u;
                                                _28687 = _28632;
                                            }
                                            uint _28688 = _28686 + (16383u & asuint(asfloat(_28587)));
                                            uint _63583;
                                            uint _63584;
                                            uint _63586;
                                            uint _63587;
                                            uint _63588;
                                            uint _63589;
                                            if (_28592)
                                            {
                                                _63583 = _28515;
                                                _63584 = _28516;
                                                _63586 = 4294967295u;
                                                _63587 = _28687;
                                                _63588 = _28688;
                                                _63589 = _28520;
                                            }
                                            else
                                            {
                                                uint _28689 = 60u | _28544;
                                                uint _28690 = 7u & _28518;
                                                uint _28694 = min(((_28689 >> 16u) | _28555), 2097151u);
                                                uint _28697 = min((_28694 << 3u), 2147483584u) >> 2u;
                                                float2 _28704 = asfloat(uint2(0u, 0u));
                                                uint _28707 = asuint(_28704.x);
                                                uint _28717 = min((_213 + _28707), NULL_SLOT);
                                                uint _28724 = 0u;
                                                uint64_t _28731 = uint64_t(_28518 >> 3u) << 6ull;
                                                uint _28737 = (_28525 && (_28551 && (2u > _28690))) ? ((_28690 << 2u) + 52u) : 52u;
                                                uint _28738 = _28737 + uint(_28731);
                                                uint64_t _28745 = uint64_t(asuint(asfloat(_28724))) << 8ull;
                                                uint _28749 = _28738 + uint(_28745);
                                                uint _28760 = min(((_28749 >> 16u) | (((((uint(_28731 >> 32ull) + uint(_28525 && (_28551 && (_28738 < _28737)))) + uint(_28745 >> 32ull)) + uint(_28525 && (_28551 && (_28749 < _28738)))) & 255u) << 16u)), 2097151u);
                                                uint _28763 = min((_28760 << 3u), 2147483584u) >> 2u;
                                                float2 _28770 = asfloat(uint2(0u, 0u));
                                                uint _28773 = asuint(_28770.x);
                                                uint _28783 = min((_213 + _28773), NULL_SLOT);
                                                _63583 = _28515;
                                                _63584 = _28516;
                                                _63586 = asuint(asfloat(rt_primitive));
                                                _63587 = _28687;
                                                _63588 = _28688;
                                                _63589 = _28520;
                                            }
                                            _28794 = _63583;
                                            _28795 = _63584;
                                            _28796 = 4294967295u;
                                            _28797 = _63586;
                                            _28798 = _63587;
                                            _28799 = _63588;
                                            _28800 = _63589;
                                        }
                                        uint _63557;
                                        uint _63561;
                                        uint _63565;
                                        uint _63569;
                                        uint _63573;
                                        uint _63577;
                                        if (4294967295u == _28796)
                                        {
                                            uint _28805 = min((((_205 + 256u) >> 5u) << 2u), 2147483584u);
                                            uint _28810 = asuint(asfloat(table_lists.Load<uint>((_28805 >> 2u) * 4 + 0)));
                                            uint _28811 = min(_28810, NULL_SLOT);
                                            uint _28820 = asuint(asfloat(view_shifts.Load<uint>((min((min(_28810, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                                            uint _28825 = asuint(asfloat(table_lists.Load<uint>((_868 >> 2u) * 4 + 0)));
                                            uint _28826 = min(_28825, NULL_SLOT);
                                            uint _28835 = asuint(asfloat(view_shifts.Load<uint>((min((min(_28825, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                                            uint _28836 = _28799 * 116u;
                                            uint _28837 = _28836 + 8u;
                                            uint _28838 = _28837 + _28820;
                                            uint _28847 = _28836 + _28820;
                                            uint _28856 = 1808u + _28835;
                                            uint _29449;
                                            if (asuint(asfloat(heap_ByteAddressBuffer(_28826).Load<uint>((min(((_28856 < _28835) ? 1808u : _28856), 2147483584u) >> 2u) * 4 + 0))) == asuint(asfloat(heap_ByteAddressBuffer(_28811).Load<uint>((min(((_28838 < _28820) ? _28837 : _28838), 2147483584u) >> 2u) * 4 + 0))))
                                            {
                                                uint _28870 = asuint(asfloat(table_lists.Load<uint>((_28805 >> 2u) * 4 + 0)));
                                                uint _28871 = min(_28870, NULL_SLOT);
                                                uint _28880 = asuint(asfloat(view_shifts.Load<uint>((min((min(_28870, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                                                uint _28881 = _28836 + 4u;
                                                uint _28882 = _28881 + _28880;
                                                uint _63582;
                                                if (0u == (8u & asuint(asfloat(heap_ByteAddressBuffer(_28871).Load<uint>((min(((_28882 < _28880) ? _28881 : _28882), 2147483584u) >> 2u) * 4 + 0)))))
                                                {
                                                    uint _28897 = asuint(asfloat(table_lists.Load<uint>((_28805 >> 2u) * 4 + 0)));
                                                    uint _28898 = min(_28897, NULL_SLOT);
                                                    uint _28907 = asuint(asfloat(view_shifts.Load<uint>((min((min(_28897, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                                                    uint _28908 = _28836 + 20u;
                                                    uint _28909 = _28908 + _28907;
                                                    uint _28917 = asuint(asfloat(heap_ByteAddressBuffer(_28898).Load<uint>((min(((_28909 < _28907) ? _28908 : _28909), 2147483584u) >> 2u) * 4 + 0)));
                                                    bool _28918 = 0u == _28917;
                                                    uint _29008;
                                                    uint _29009;
                                                    uint _29010;
                                                    uint _29011;
                                                    uint _29012;
                                                    if (_28918)
                                                    {
                                                        uint _28923 = asuint(asfloat(table_lists.Load<uint>((_28805 >> 2u) * 4 + 0)));
                                                        uint _28924 = min(_28923, NULL_SLOT);
                                                        uint _28933 = asuint(asfloat(view_shifts.Load<uint>((min((min(_28923, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                                                        uint _28934 = _28836 + 88u;
                                                        uint _28935 = _28934 + _28933;
                                                        uint _28943 = asuint(asfloat(heap_ByteAddressBuffer(_28924).Load<uint>((min(((_28935 < _28933) ? _28934 : _28935), 2147483584u) >> 2u) * 4 + 0)));
                                                        uint _28946 = _28943 >> 9u;
                                                        uint _28947 = _28943 >> 18u;
                                                        float _28950 = float(510u & _28943);
                                                        float _28957 = float(510u & _28946);
                                                        float _28960 = exp2(float(int((_28943 >> 27u) - 24u)));
                                                        float _28961 = asfloat((1u == (1u & _28943)) ? 3212836864u : 1065353216u);
                                                        precise float _28962 = _28961 * _28950;
                                                        float _28966 = ((_28961 == 0.0f) || (_28950 == 0.0f)) ? 0.0f : _28962;
                                                        float _28969 = float(510u & _28947);
                                                        float _28970 = asfloat((1u == (1u & _28946)) ? 3212836864u : 1065353216u);
                                                        precise float _28971 = _28970 * _28957;
                                                        float _28975 = ((_28970 == 0.0f) || (_28957 == 0.0f)) ? 0.0f : _28971;
                                                        precise float _28978 = _28966 * _28960;
                                                        bool _28980 = _28960 == 0.0f;
                                                        float _28982 = ((_28966 == 0.0f) || _28980) ? 0.0f : _28978;
                                                        precise float _28983 = _28975 * _28960;
                                                        float _28986 = ((_28975 == 0.0f) || _28980) ? 0.0f : _28983;
                                                        float _28988 = asfloat((1u == (1u & _28947)) ? 3212836864u : 1065353216u);
                                                        precise float _28989 = _28988 * _28969;
                                                        float _28993 = ((_28988 == 0.0f) || (_28969 == 0.0f)) ? 0.0f : _28989;
                                                        precise float _28995 = _28982 * _28982;
                                                        precise float _28998 = _28993 * _28960;
                                                        float _29001 = ((_28993 == 0.0f) || _28980) ? 0.0f : _28998;
                                                        _29008 = asuint(clamp(sqrt(mad(_29001, _29001, mad(_28986, _28986, (_28982 == 0.0f) ? 0.0f : _28995))), 0.0f, 1.0f));
                                                        _29009 = asuint(_29001);
                                                        _29010 = asuint(_28975);
                                                        _29011 = asuint(_28993);
                                                        _29012 = asuint(_28986);
                                                    }
                                                    else
                                                    {
                                                        _29008 = 1065353216u;
                                                        _29009 = _28794;
                                                        _29010 = _28795;
                                                        _29011 = _28917;
                                                        _29012 = _28797;
                                                    }
                                                    uint _63581;
                                                    if (_28918)
                                                    {
                                                        _63581 = _29008;
                                                    }
                                                    else
                                                    {
                                                        uint _29017 = asuint(asfloat(table_lists.Load<uint>((_28805 >> 2u) * 4 + 0)));
                                                        uint _29018 = min(_29017, NULL_SLOT);
                                                        uint _29027 = asuint(asfloat(view_shifts.Load<uint>((min((min(_29017, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                                                        float _29028 = asfloat(_29010);
                                                        precise float _29029 = 1.0f - _29028;
                                                        float _29030 = asfloat(_29009);
                                                        precise float _29031 = _29029 - _29030;
                                                        uint _29032 = _28836 + 12u;
                                                        uint _29033 = _29032 + _29027;
                                                        uint _29042 = _28836 + 24u;
                                                        uint _29043 = _29042 + _29027;
                                                        uint _29051 = asuint(asfloat(heap_ByteAddressBuffer(_29018).Load<uint>((min(((_29043 < _29027) ? _29042 : _29043), 2147483584u) >> 2u) * 4 + 0)));
                                                        uint _29052 = asuint(asfloat(heap_ByteAddressBuffer(_29018).Load<uint>((min(((_29033 < _29027) ? _29032 : _29033), 2147483584u) >> 2u) * 4 + 0))) << 5u;
                                                        bool _29053 = int(0u) > int(_29051);
                                                        uint _29202;
                                                        uint _29203;
                                                        uint _29204;
                                                        uint _29205;
                                                        if (_29053)
                                                        {
                                                            uint _29055 = min((_29052 >> 5u), TITLE_LIMIT);
                                                            uint _29056 = min(_29055, NULL_SLOT);
                                                            uint _29060 = min((min(_29055, 2097151u) << 2u), 2147483584u);
                                                            uint _29067 = min(asuint(asfloat(view_shifts.Load<uint>((_29060 >> 2u) * 4 + 0))), 2147483584u) >> 2u;
                                                            float2 _29074 = asfloat(uint2(heap_ByteAddressBuffer(NonUniformResourceIndex(_29056)).Load<uint>(_29067 * 4 + 0), heap_ByteAddressBuffer(NonUniformResourceIndex(_29056)).Load<uint>((_29067 + 1u) * 4 + 0)));
                                                            uint _29081 = ((asuint(_29074.x) << 4u) & 2097136u) | 12u;
                                                            uint _29083 = (_29012 << 2u) + _29081;
                                                            uint _29088 = asuint(asfloat(view_shifts.Load<uint>((_29060 >> 2u) * 4 + 0)));
                                                            uint _29089 = _29083 + _29088;
                                                            uint _29097 = asuint(asfloat(heap_ByteAddressBuffer(NonUniformResourceIndex(_29056)).Load<uint>((min(((_29089 < _29088) ? _29083 : _29089), 2147483584u) >> 2u) * 4 + 0)));
                                                            uint _29104 = asuint(asfloat(view_shifts.Load<uint>((_29060 >> 2u) * 4 + 0)));
                                                            uint _29105 = 12u + (32752u & (_29097 >> 17u));
                                                            uint _29106 = _29105 + _29104;
                                                            uint _29110 = min(((_29106 < _29104) ? _29105 : _29106), 2147483584u) >> 2u;
                                                            float2 _29117 = asfloat(uint2(heap_ByteAddressBuffer(NonUniformResourceIndex(_29056)).Load<uint>(_29110 * 4 + 0), heap_ByteAddressBuffer(NonUniformResourceIndex(_29056)).Load<uint>((_29110 + 1u) * 4 + 0)));
                                                            uint _29130 = (_29081 + (asuint(_29074.y) << 2u)) + ((((asuint(_29117.x) << 2u) & 65536u) | (65535u & asuint(_29117.y))) << 1u);
                                                            uint _29132 = _29130 + (254u & (_29097 << 1u));
                                                            uint _29133 = 2147483644u & _29132;
                                                            uint _29138 = asuint(asfloat(view_shifts.Load<uint>((_29060 >> 2u) * 4 + 0)));
                                                            uint _29139 = _29133 + _29138;
                                                            uint _29147 = asuint(asfloat(heap_ByteAddressBuffer(NonUniformResourceIndex(_29056)).Load<uint>((min(((_29139 < _29138) ? _29133 : _29139), 2147483584u) >> 2u) * 4 + 0)));
                                                            uint _29154 = _29130 + (254u & (_29097 >> 6u));
                                                            uint _29157 = 2147483644u & _29154;
                                                            uint _29162 = asuint(asfloat(view_shifts.Load<uint>((_29060 >> 2u) * 4 + 0)));
                                                            uint _29163 = _29157 + _29162;
                                                            uint _29171 = asuint(asfloat(heap_ByteAddressBuffer(NonUniformResourceIndex(_29056)).Load<uint>((min(((_29163 < _29162) ? _29157 : _29163), 2147483584u) >> 2u) * 4 + 0)));
                                                            uint _29178 = _29130 + (254u & (_29097 >> 13u));
                                                            uint _29180 = 2147483644u & _29178;
                                                            uint _29186 = asuint(asfloat(view_shifts.Load<uint>((_29060 >> 2u) * 4 + 0)));
                                                            uint _29187 = _29180 + _29186;
                                                            uint _29195 = asuint(asfloat(heap_ByteAddressBuffer(NonUniformResourceIndex(_29056)).Load<uint>((min(((_29187 < _29186) ? _29180 : _29187), 2147483584u) >> 2u) * 4 + 0)));
                                                            uint _29199 = 1u & (_29178 >> 1u);
                                                            _29202 = _29199;
                                                            _29203 = (1u == (1u & (_29132 >> 1u))) ? (_29147 >> 16u) : (65535u & _29147);
                                                            _29204 = (1u == _29199) ? (_29195 >> 16u) : (65535u & _29195);
                                                            _29205 = (1u == (1u & (_29154 >> 1u))) ? (_29171 >> 16u) : (65535u & _29171);
                                                        }
                                                        else
                                                        {
                                                            _29202 = _29052;
                                                            _29203 = _29012;
                                                            _29204 = _29051;
                                                            _29205 = _28798;
                                                        }
                                                        uint _29229;
                                                        uint _29230;
                                                        uint _29231;
                                                        if (_29053)
                                                        {
                                                            _29229 = _29203;
                                                            _29230 = _29204;
                                                            _29231 = _29205;
                                                        }
                                                        else
                                                        {
                                                            uint _29209 = (2147483647u & _29204) + ((_29203 << 1u) + _29203);
                                                            uint _29212 = min(min((_29202 >> 5u), TITLE_LIMIT), NULL_SLOT);
                                                            _29229 = asuint(heap_Buffer_float4(NonUniformResourceIndex(_29212)).Load(min(_29209, 134217727u)).x);
                                                            _29230 = asuint(heap_Buffer_float4(NonUniformResourceIndex(_29212)).Load(min((2u + _29209), 134217727u)).x);
                                                            _29231 = asuint(heap_Buffer_float4(NonUniformResourceIndex(_29212)).Load(min((1u + _29209), 134217727u)).x);
                                                        }
                                                        uint _29236 = asuint(asfloat(table_lists.Load<uint>((_28805 >> 2u) * 4 + 0)));
                                                        uint _29237 = min(_29236, NULL_SLOT);
                                                        uint _29246 = asuint(asfloat(view_shifts.Load<uint>((min((min(_29236, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                                                        uint _29248 = _28836 + 28u;
                                                        uint _29249 = _29248 + _29246;
                                                        uint _29253 = min(((_29249 < _29246) ? _29248 : _29249), 2147483584u) >> 2u;
                                                        float2 _29260 = asfloat(uint2(heap_ByteAddressBuffer(_29237).Load<uint>(_29253 * 4 + 0), heap_ByteAddressBuffer(_29237).Load<uint>((_29253 + 1u) * 4 + 0)));
                                                        uint _29262 = asuint(_29260.x);
                                                        uint _29264 = asuint(_29260.y);
                                                        uint _29270 = min(min(((_29011 << 5u) >> 5u), TITLE_LIMIT), NULL_SLOT);
                                                        uint _29276 = asuint(heap_Buffer_float4(NonUniformResourceIndex(_29270)).Load(min((1u + ((_29229 + _29262) * _29264)), 134217727u)).x);
                                                        uint _29279 = _29276 >> 9u;
                                                        uint _29280 = _29276 >> 18u;
                                                        float _29290 = float(510u & _29276);
                                                        float _29292 = exp2(float(int((_29276 >> 27u) - 24u)));
                                                        float _29294 = float(510u & _29279);
                                                        float _29295 = float(510u & _29280);
                                                        precise float _29297 = _29292 * _29031;
                                                        float _29301 = ((_29292 == 0.0f) || (_29031 == 0.0f)) ? 0.0f : _29297;
                                                        precise float _29305 = _29301 * _29294;
                                                        bool _29306 = _29301 == 0.0f;
                                                        float _29309 = (_29306 || (_29294 == 0.0f)) ? 0.0f : _29305;
                                                        precise float _29310 = _29301 * _29290;
                                                        float _29313 = (_29306 || (_29290 == 0.0f)) ? 0.0f : _29310;
                                                        precise float _29315 = _29301 * _29295;
                                                        float _29318 = (_29306 || (_29295 == 0.0f)) ? 0.0f : _29315;
                                                        float _29319 = asfloat((1u == (1u & _29279)) ? 3212836864u : 1065353216u);
                                                        precise float _29320 = _29309 * _29319;
                                                        float _29325 = asfloat((1u == (1u & _29276)) ? 3212836864u : 1065353216u);
                                                        precise float _29326 = _29313 * _29325;
                                                        float _29331 = asfloat((1u == (1u & _29280)) ? 3212836864u : 1065353216u);
                                                        precise float _29332 = _29318 * _29331;
                                                        uint _29340 = asuint(heap_Buffer_float4(NonUniformResourceIndex(_29270)).Load(min((1u + ((_29231 + _29262) * _29264)), 134217727u)).x);
                                                        uint _29343 = _29340 >> 18u;
                                                        uint _29344 = _29340 >> 9u;
                                                        float _29356 = exp2(float(int((_29340 >> 27u) - 24u)));
                                                        float _29358 = float(510u & _29340);
                                                        float _29359 = float(510u & _29344);
                                                        float _29360 = float(510u & _29343);
                                                        precise float _29362 = _29356 * _29028;
                                                        float _29366 = ((_29356 == 0.0f) || (_29028 == 0.0f)) ? 0.0f : _29362;
                                                        precise float _29369 = _29366 * _29358;
                                                        bool _29370 = _29366 == 0.0f;
                                                        precise float _29374 = _29366 * _29359;
                                                        precise float _29379 = _29366 * _29360;
                                                        uint _29392 = asuint(heap_Buffer_float4(NonUniformResourceIndex(_29270)).Load(min((1u + ((_29230 + _29262) * _29264)), 134217727u)).x);
                                                        uint _29395 = _29392 >> 9u;
                                                        uint _29396 = _29392 >> 18u;
                                                        float _29399 = float(510u & _29392);
                                                        float _29405 = float(510u & _29395);
                                                        float _29408 = exp2(float(int((_29392 >> 27u) - 24u)));
                                                        precise float _29412 = _29408 * _29030;
                                                        float _29416 = ((_29408 == 0.0f) || (_29030 == 0.0f)) ? 0.0f : _29412;
                                                        float _29417 = float(510u & _29396);
                                                        precise float _29419 = _29416 * _29399;
                                                        bool _29420 = _29416 == 0.0f;
                                                        precise float _29424 = _29416 * _29405;
                                                        precise float _29428 = _29416 * _29417;
                                                        precise float _29438 = 20.0f * mad((_29420 || (_29399 == 0.0f)) ? 0.0f : _29419, asfloat((1u == (1u & _29392)) ? 3212836864u : 1065353216u), mad((_29370 || (_29358 == 0.0f)) ? 0.0f : _29369, asfloat((1u == (1u & _29340)) ? 3212836864u : 1065353216u), ((_29313 == 0.0f) || (_29325 == 0.0f)) ? 0.0f : _29326));
                                                        precise float _29439 = 20.0f * mad((_29420 || (_29405 == 0.0f)) ? 0.0f : _29424, asfloat((1u == (1u & _29395)) ? 3212836864u : 1065353216u), mad((_29370 || (_29359 == 0.0f)) ? 0.0f : _29374, asfloat((1u == (1u & _29344)) ? 3212836864u : 1065353216u), ((_29309 == 0.0f) || (_29319 == 0.0f)) ? 0.0f : _29320));
                                                        precise float _29440 = 20.0f * mad((_29420 || (_29417 == 0.0f)) ? 0.0f : _29428, asfloat((1u == (1u & _29396)) ? 3212836864u : 1065353216u), mad((_29370 || (_29360 == 0.0f)) ? 0.0f : _29379, asfloat((1u == (1u & _29343)) ? 3212836864u : 1065353216u), ((_29318 == 0.0f) || (_29331 == 0.0f)) ? 0.0f : _29332));
                                                        precise float _29441 = _29438 * _29438;
                                                        _63581 = asuint(clamp(sqrt(mad(_29440, _29440, mad(_29439, _29439, (_29438 == 0.0f) ? 0.0f : _29441))), 0.0f, 1.0f));
                                                    }
                                                    _63582 = _63581;
                                                }
                                                else
                                                {
                                                    _63582 = 1065353216u;
                                                }
                                                _29449 = _63582;
                                            }
                                            else
                                            {
                                                _29449 = 0u;
                                            }
                                            uint _29450 = 23u & asuint(asfloat(heap_ByteAddressBuffer(_28811).Load<uint>((min(((_28847 < _28820) ? _28836 : _28847), 2147483584u) >> 2u) * 4 + 0)));
                                            _63557 = _29450;
                                            _63561 = _28800;
                                            _63565 = (3u != _29450) ? _29449 : 0u;
                                            _63569 = _28522;
                                            _63573 = _28523;
                                            _63577 = _28524;
                                        }
                                        else
                                        {
                                            _63557 = _28515;
                                            _63561 = _28800;
                                            _63565 = 0u;
                                            _63569 = _28522;
                                            _63573 = _28523;
                                            _63577 = _28524;
                                        }
                                        _63558 = _63557;
                                        _63562 = _63561;
                                        _63566 = _63565;
                                        _63570 = _63569;
                                        _63574 = _63573;
                                        _63578 = _63577;
                                        _64917 = true;
                                    }
                                    else
                                    {
                                        _63558 = _917;
                                        _63562 = _917;
                                        _63566 = _917;
                                        _63570 = _917;
                                        _63574 = _917;
                                        _63578 = _917;
                                        _64917 = false;
                                    }
                                    _63559 = _63558;
                                    _63563 = _63562;
                                    _63567 = _63566;
                                    _63571 = _63570;
                                    _63575 = _63574;
                                    _63579 = _63578;
                                    _64856 = _64855;
                                    _64918 = _64917;
                                }
                                else
                                {
                                    _63559 = _917;
                                    _63563 = _917;
                                    _63567 = _917;
                                    _63571 = _917;
                                    _63575 = _917;
                                    _63579 = _917;
                                    _64856 = _64851;
                                    _64918 = false;
                                }
                                _63560 = _63559;
                                _63564 = _63563;
                                _63568 = _63567;
                                _63572 = _63571;
                                _63576 = _63575;
                                _63580 = _63579;
                                _64857 = _64856;
                                _64919 = _64918;
                            }
                            else
                            {
                                _63560 = _917;
                                _63564 = _917;
                                _63568 = _917;
                                _63572 = _917;
                                _63576 = _917;
                                _63580 = _917;
                                _64857 = _64845;
                                _64919 = false;
                            }
                            _29455 = _63560;
                            _29456 = _63564;
                            _29457 = _63568;
                            _29458 = _63572;
                            _29459 = _63576;
                            _29460 = _63580;
                            _64858 = _64857;
                            _62038 = _64919;
                        }
                        else
                        {
                            _29455 = _15327;
                            _29456 = 0u;
                            _29457 = 0u;
                            _29458 = _17744;
                            _29459 = _17745;
                            _29460 = _17746;
                            _64858 = _64842;
                            _62038 = true;
                        }
                        uint _63553;
                        uint _63554;
                        uint _63555;
                        uint _63556;
                        bool _64915;
                        if (_62038)
                        {
                            bool _29461 = !_15410;
                            float _29462 = asfloat(_29456);
                            precise float _29463 = _15364 * _29462;
                            uint _29469 = _29461 ? asuint(((_15364 == 0.0f) || (_29462 == 0.0f)) ? 0.0f : _29463) : _29455;
                            _63553 = _29461 ? uint(_15410 ? false : (uint(countbits(WaveActiveBallot(_15410 ? false : (asfloat(_29457) > asfloat(_29461 ? asuint((((1028443341u | _29469) & 2147483647u) == 0u) ? asfloat(1028443341u & _29469) : max(0.0500000007450580596923828125f, asfloat(_29469))) : _29455))).x) != 0u) != 0u)) : _15412;
                            _63554 = _29458;
                            _63555 = _29459;
                            _63556 = _29460;
                            _64915 = true;
                        }
                        else
                        {
                            _63553 = _917;
                            _63554 = _917;
                            _63555 = _917;
                            _63556 = _917;
                            _64915 = false;
                        }
                        _29493 = _63553;
                        _29494 = _63554;
                        _29495 = _63555;
                        _29496 = _63556;
                        _64859 = _64858;
                        _62036 = _64915;
                    }
                    uint _63543;
                    uint _63546;
                    uint _63549;
                    bool _64898;
                    if (_62036)
                    {
                        precise float _29497 = 1.0f / _446;
                        bool _29498 = 0.0f <= _15365;
                        precise float _29500 = _15366 * _29497;
                        uint4 _29505 = WaveActiveBallot(_29498);
                        uint _29507 = countbits(_29505.x);
                        uint _29524;
                        if (_29507 != 0u)
                        {
                            precise float _29511 = 1.0f / (((_15366 == 0.0f) || (_29497 == 0.0f)) ? 0.0f : _29500);
                            precise float _29513 = 1.0f / float(_29507 & 255u);
                            float _29516 = WaveActiveSum(asfloat(_29498 ? asuint(_29511) : 0u));
                            precise float _29517 = _29516 * _29513;
                            precise float _29522 = 1.0f / (((_29516 == 0.0f) || (_29513 == 0.0f)) ? 0.0f : _29517);
                            _29524 = asuint(_29522);
                        }
                        else
                        {
                            _29524 = 0u;
                        }
                        float _29530 = WaveActiveMin(0.0f);
                        uint _29531 = asuint(_29530);
                        bool _29539 = 0u == _29493;
                        precise float _29540 = 1.0f / ((((_29531 | 1065353216u) & 2147483647u) == 0u) ? asfloat(_29531 & 1065353216u) : max(_29530, 1.0f));
                        float _29544 = asfloat(_29524);
                        precise float _29545 = _29544 + _29544;
                        uint _29546 = asuint(_29545);
                        uint _29547 = (0.000244140625f <= _15414) ? _15331 : 0u;
                        uint _29550 = WaveReadLaneFirst(_29547);
                        uint _29551 = _29539 ? ((_15349 && (0u != _827)) ? _29546 : _29524) : _29546;
                        float _29552 = asfloat(_29547);
                        float _29564 = (((1073741824u | _29551) & 2147483647u) == 0u) ? asfloat(1073741824u & _29551) : max(2.0f, asfloat(_29551));
                        uint4 _29567 = WaveActiveBallot(!(asfloat(_29550) == _29552));
                        precise float _29572 = _29540 * _29564;
                        bool _29578 = ((countbits(_29567.x) != 0u) ? 0u : 1u) != 0u;
                        uint _29582 = WaveReadLaneFirst(asuint(((_29540 == 0.0f) || (_29564 == 0.0f)) ? 0.0f : _29572));
                        heap_RWTexture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((min((((_97 + 352u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0))), NULL_SLOT))[uint2(_351, _352)] = asfloat(uint(mad(255.0f, sqrt(_29552), 0.5f))).xxxx;
                        uint _29630;
                        if (_29539)
                        {
                            bool _29617 = !(!(0.0f <= _15365));
                            uint _63552;
                            if (countbits(WaveActiveBallot(_29617).x) != 0u)
                            {
                                _63552 = (((countbits(WaveActiveBallot(_15339 ? false : _29617).x) != 0u) ? 0u : 1u) != 0u) ? 16u : 0u;
                            }
                            else
                            {
                                _63552 = 0u;
                            }
                            _29630 = _63552;
                        }
                        else
                        {
                            _29630 = 0u;
                        }
                        float _29651 = asfloat((_201 ? (_15349 ? false : _15422) : (_15349 ? false : (_15410 && _15422))) ? _29582 : asuint((((1069547520u | _29582) & 2147483647u) == 0u) ? asfloat(1069547520u & _29582) : max(1.5f, asfloat(_29582))));
                        precise float _29652 = 0.02083333395421504974365234375f * _29651;
                        heap_RWTexture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((_132 >> 2u) * 4 + 0))), NULL_SLOT))[uint2(_144, _146)] = asfloat((((((0.0f == _29552) && _29578) ? 128u : 0u) | ((0u != _29493) ? 2u : 0u)) | ((_29578 && (1.0f == _29552)) ? 32u : 0u)) | _29630).xxxx;
                        float _29663 = asfloat(_29578 ? 0u : asuint((_29651 == 0.0f) ? 0.0f : _29652));
                        heap_RWTexture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((min((((_97 + 288u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0))), NULL_SLOT))[uint2(_144, _146)] = float4(_29663, asfloat(_29578 ? 0u : 1065353216u), _29663, _29663);
                        _63543 = _29494;
                        _63546 = _29495;
                        _63549 = _29496;
                        _64898 = true;
                    }
                    else
                    {
                        _63543 = _917;
                        _63546 = _917;
                        _63549 = _917;
                        _64898 = false;
                    }
                    _63544 = _63543;
                    _63547 = _63546;
                    _63550 = _63549;
                    _64860 = _64859;
                    _64899 = _64898;
                }
                else
                {
                    _63544 = _917;
                    _63547 = _917;
                    _63550 = _917;
                    _64860 = _64842;
                    _64899 = false;
                }
                _63545 = _63544;
                _63548 = _63547;
                _63551 = _63550;
                _64861 = _64860;
                _64900 = _64899;
            }
            _29670 = _63545;
            _29671 = _63548;
            _29672 = _63551;
            _64862 = _64861;
            _61999 = _64900;
        }
        else
        {
            _29670 = 0u;
            _29671 = 0u;
            _29672 = 0u;
            _64862 = false;
            _61999 = true;
        }
        bool _61997;
        if (_61999)
        {
            bool _64897;
            if (_308)
            {
                _64897 = _64862;
            }
            else
            {
                uint _29674 = 2147483647u & asuint(_306);
                bool _29675 = 0.0f > _306;
                uint _29681 = min((((_205 + 2240u) >> 5u) << 2u), 2147483584u);
                uint _29686 = asuint(asfloat(table_lists.Load<uint>((_29681 >> 2u) * 4 + 0)));
                bool _29688 = (_29686 >> 31u) != 0u;
                uint _29692 = min((_29688 ? HEAP_VIEW_SLOT : _29686), NULL_SLOT);
                float _29699 = asfloat(heap_ByteAddressBuffer(_29692).Load<uint>((min(((_29688 ? (_29686 << 4u) : 0u) + 208u), 2147483584u) >> 2u) * 4 + 0));
                float _29700 = abs(_306);
                precise float _29701 = _29700 * _29699;
                precise float _29702 = _29699 * _29700;
                precise float _29703 = _29702 + _29701;
                uint _30060;
                if (_29675)
                {
                    float4 _29716 = heap_Texture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((min((((_97 + 256u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0))), NULL_SLOT)).Load(int3(uint2(_99, _143), 0u));
                    precise float _29720 = _29716.y * _189;
                    precise float _29721 = _29720 + _190;
                    uint _29722 = asuint(_29721);
                    precise float _29723 = _29716.x * _191;
                    precise float _29724 = _29723 + _192;
                    uint _29725 = asuint(_29724);
                    precise float _29726 = _29721 * 2.0f;
                    precise float _29727 = _29726 + (-1.0f);
                    precise float _29728 = _29724 * 2.0f;
                    precise float _29729 = _29728 + (-1.0f);
                    bool _29731 = abs(_29727) < 1.0f;
                    bool _29733 = abs(_29729) < 1.0f;
                    precise float _29734 = _29721 + _29721;
                    uint _30053;
                    if (_29731 ? (!_29733) : true)
                    {
                        _30053 = 0u;
                    }
                    else
                    {
                        uint _29741 = asuint(asfloat(table_lists.Load<uint>((_107 >> 2u) * 4 + 0)));
                        uint _29742 = min(_29741, NULL_SLOT);
                        uint _29751 = asuint(asfloat(view_shifts.Load<uint>((min((min(_29741, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                        uint _29771 = asuint(asfloat(table_lists.Load<uint>((min(((_97 >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                        uint _29772 = min(_29771, NULL_SLOT);
                        uint _29781 = asuint(asfloat(view_shifts.Load<uint>((min((min(_29771, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                        precise float _29782 = 1.0f - _29734;
                        precise float _29783 = _190 * (-2.0f);
                        precise float _29784 = _29783 + 1.0f;
                        precise float _29785 = _192 * 2.0f;
                        precise float _29786 = _29785 + (-1.0f);
                        float _29787 = asfloat(_29674);
                        precise float _29788 = _29787 + _29787;
                        uint _29791 = WaveGetLaneIndex() & 4294967292u;
                        float _29800 = asfloat(QuadReadLaneAt(_29725, 0u));
                        float _29801 = asfloat(QuadReadLaneAt(_29722, 0u));
                        precise float _29806 = asfloat(QuadReadLaneAt(_29725, 1u)) - _29800;
                        precise float _29807 = asfloat(QuadReadLaneAt(_29725, 2u)) - _29800;
                        precise float _29808 = asfloat(QuadReadLaneAt(_29722, 1u)) - _29801;
                        precise float _29809 = asfloat(QuadReadLaneAt(_29722, 2u)) - _29801;
                        uint _29820 = asuint(asfloat(table_lists.Load<uint>((_29681 >> 2u) * 4 + 0)));
                        bool _29822 = (_29820 >> 31u) != 0u;
                        uint _29825 = _29822 ? (_29820 << 4u) : 0u;
                        uint _29826 = min((_29822 ? HEAP_VIEW_SLOT : _29820), NULL_SLOT);
                        uint _29829 = min(_29825, 2147483584u) >> 2u;
                        float3 _29839 = asfloat(uint3(heap_ByteAddressBuffer(_29826).Load<uint>(_29829 * 4 + 0), heap_ByteAddressBuffer(_29826).Load<uint>((_29829 + 1u) * 4 + 0), heap_ByteAddressBuffer(_29826).Load<uint>((_29829 + 2u) * 4 + 0)));
                        uint _29845 = min((_29825 + 16u), 2147483584u) >> 2u;
                        float3 _29855 = asfloat(uint3(heap_ByteAddressBuffer(_29826).Load<uint>(_29845 * 4 + 0), heap_ByteAddressBuffer(_29826).Load<uint>((_29845 + 1u) * 4 + 0), heap_ByteAddressBuffer(_29826).Load<uint>((_29845 + 2u) * 4 + 0)));
                        uint _29861 = min((_29825 + 32u), 2147483584u) >> 2u;
                        float3 _29871 = asfloat(uint3(heap_ByteAddressBuffer(_29826).Load<uint>(_29861 * 4 + 0), heap_ByteAddressBuffer(_29826).Load<uint>((_29861 + 1u) * 4 + 0), heap_ByteAddressBuffer(_29826).Load<uint>((_29861 + 2u) * 4 + 0)));
                        uint _29877 = min((_29825 + 48u), 2147483584u) >> 2u;
                        float3 _29887 = asfloat(uint3(heap_ByteAddressBuffer(_29826).Load<uint>(_29877 * 4 + 0), heap_ByteAddressBuffer(_29826).Load<uint>((_29877 + 1u) * 4 + 0), heap_ByteAddressBuffer(_29826).Load<uint>((_29877 + 2u) * 4 + 0)));
                        uint _29891 = 16u + _29751;
                        uint _29899 = 20u + _29751;
                        uint _29907 = 24u + _29751;
                        uint _29915 = 28u + _29751;
                        uint _29923 = 32u + _29751;
                        uint _29931 = 36u + _29751;
                        uint _29939 = 40u + _29751;
                        uint _29947 = 44u + _29751;
                        uint _29955 = 48u + _29751;
                        uint _29963 = 272u + _29781;
                        uint _29971 = 276u + _29781;
                        uint _29979 = 280u + _29781;
                        precise float _29987 = _29855.y * _29782;
                        precise float _29988 = _29839.y * _29782;
                        precise float _29989 = asfloat(heap_ByteAddressBuffer(_29742).Load<uint>((min(((_29923 < _29751) ? 32u : _29923), 2147483584u) >> 2u) * 4 + 0)) * _29784;
                        precise float _29990 = asfloat(heap_ByteAddressBuffer(_29742).Load<uint>((min(((_29899 < _29751) ? 20u : _29899), 2147483584u) >> 2u) * 4 + 0)) * _29784;
                        precise float _29991 = _29871.y * _29782;
                        precise float _29992 = _29855.x * _29729;
                        precise float _29993 = _29992 + _29987;
                        precise float _29994 = _29839.x * _29729;
                        precise float _29995 = _29994 + _29988;
                        precise float _29996 = asfloat(heap_ByteAddressBuffer(_29742).Load<uint>((min(((_29915 < _29751) ? 28u : _29915), 2147483584u) >> 2u) * 4 + 0)) * _29786;
                        precise float _29997 = _29996 + _29989;
                        precise float _29998 = asfloat(heap_ByteAddressBuffer(_29742).Load<uint>((min(((_29947 < _29751) ? 44u : _29947), 2147483584u) >> 2u) * 4 + 0)) * _29784;
                        precise float _29999 = _29871.x * _29729;
                        precise float _30000 = _29999 + _29991;
                        precise float _30001 = _29855.z + _29993;
                        precise float _30002 = asfloat(heap_ByteAddressBuffer(_29742).Load<uint>((min(((_29891 < _29751) ? 16u : _29891), 2147483584u) >> 2u) * 4 + 0)) * _29786;
                        precise float _30003 = _30002 + _29990;
                        precise float _30004 = asfloat(heap_ByteAddressBuffer(_29742).Load<uint>((min(((_29931 < _29751) ? 36u : _29931), 2147483584u) >> 2u) * 4 + 0)) + _29997;
                        precise float _30005 = _29839.z + _29995;
                        precise float _30006 = asfloat(heap_ByteAddressBuffer(_29742).Load<uint>((min(((_29939 < _29751) ? 40u : _29939), 2147483584u) >> 2u) * 4 + 0)) * _29786;
                        precise float _30007 = _30006 + _29998;
                        precise float _30008 = _29871.z + _30000;
                        precise float _30009 = asfloat(heap_ByteAddressBuffer(_29742).Load<uint>((min(((_29907 < _29751) ? 24u : _29907), 2147483584u) >> 2u) * 4 + 0)) + _30003;
                        float _30010 = abs(heap_Texture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((min((((_97 + 224u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0))), NULL_SLOT)).SampleGrad(_61, float2(_29724, _29721), float2(_29806, _29808), float2(_29807, _29809)).x);
                        precise float _30011 = _30010 * _30001;
                        precise float _30012 = _30010 * _30005;
                        precise float _30013 = _30010 * _30008;
                        precise float _30014 = (-0.0f) - _30011;
                        precise float _30015 = _29787 * _30004;
                        precise float _30016 = _30015 + _30014;
                        precise float _30017 = asfloat(heap_ByteAddressBuffer(_29742).Load<uint>((min(((_29955 < _29751) ? 48u : _29955), 2147483584u) >> 2u) * 4 + 0)) + _30007;
                        precise float _30018 = (-0.0f) - _30012;
                        precise float _30019 = _29787 * _30009;
                        precise float _30020 = _30019 + _30018;
                        precise float _30021 = 1.0f / _161;
                        precise float _30022 = _29887.y + _30016;
                        precise float _30023 = (-0.0f) - _30013;
                        precise float _30024 = _29787 * _30017;
                        precise float _30025 = _30024 + _30023;
                        precise float _30026 = _29887.x + _30020;
                        precise float _30027 = asfloat(heap_ByteAddressBuffer(_29772).Load<uint>((min(((_29971 < _29781) ? 276u : _29971), 2147483584u) >> 2u) * 4 + 0)) * _30022;
                        precise float _30028 = _30022 * _30022;
                        precise float _30029 = _29887.z + _30025;
                        precise float _30030 = (-0.0f) - asfloat(heap_ByteAddressBuffer(_29772).Load<uint>((min(((_29963 < _29781) ? 272u : _29963), 2147483584u) >> 2u) * 4 + 0));
                        precise float _30031 = (-0.0f) - _30027;
                        precise float _30032 = _30026 * _30030;
                        precise float _30033 = _30032 + _30031;
                        precise float _30034 = _30026 * _30026;
                        precise float _30035 = _30034 + _30028;
                        precise float _30036 = _250 * _29788;
                        precise float _30037 = (-0.0f) - _30029;
                        precise float _30038 = _30037 * asfloat(heap_ByteAddressBuffer(_29772).Load<uint>((min(((_29979 < _29781) ? 280u : _29979), 2147483584u) >> 2u) * 4 + 0));
                        precise float _30039 = _30038 + _30033;
                        precise float _30040 = _30029 * _30029;
                        precise float _30041 = _30040 + _30035;
                        precise float _30042 = _30036 * _30021;
                        precise float _30043 = (-0.0f) - _30039;
                        precise float _30044 = _30039 * _30043;
                        precise float _30045 = _30044 + _30041;
                        precise float _30046 = _30042 + _30042;
                        precise float _30048 = 1.5f * _30046;
                        _30053 = (_29731 && (_29733 && (sqrt(_30045) > _30048))) ? 4294967295u : 0u;
                    }
                    _30060 = uint(countbits(WaveActiveBallot(4294967295u == _30053).x) > 16u);
                }
                else
                {
                    _30060 = 0u;
                }
                uint _30064 = min((((_205 + 1664u) >> 5u) << 2u), 2147483584u);
                uint _30077 = asuint(asfloat(table_lists.Load<uint>((_107 >> 2u) * 4 + 0)));
                uint _30078 = min(_30077, NULL_SLOT);
                uint _30087 = asuint(asfloat(view_shifts.Load<uint>((min((min(_30077, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                precise float _30088 = _190 * (-2.0f);
                precise float _30089 = _30088 + 1.0f;
                precise float _30090 = _192 * 2.0f;
                precise float _30091 = _30090 + (-1.0f);
                float4 _30092 = heap_Texture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((_30064 >> 2u) * 4 + 0))), NULL_SLOT)).Load(int3(uint2(_99, _143), 0u));
                uint _30100 = min((((_205 + 320u) >> 5u) << 2u), 2147483584u);
                uint _30105 = asuint(asfloat(table_lists.Load<uint>((_30100 >> 2u) * 4 + 0)));
                uint _30106 = min(_30105, NULL_SLOT);
                uint _30115 = asuint(asfloat(view_shifts.Load<uint>((min((min(_30105, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                uint _30119 = min((((_205 + 1376u) >> 5u) << 2u), 2147483584u);
                uint _30131 = min((((_97 + 416u) >> 5u) << 2u), 2147483584u);
                uint _30136 = asuint(asfloat(table_lists.Load<uint>((_30131 >> 2u) * 4 + 0)));
                bool _30138 = (_30136 >> 31u) != 0u;
                uint _30141 = _30138 ? (_30136 << 4u) : 0u;
                uint _30142 = min((_30138 ? HEAP_VIEW_SLOT : _30136), NULL_SLOT);
                uint _30170 = 308u + _30115;
                float _30177 = asfloat(heap_ByteAddressBuffer(_30106).Load<uint>((min(((_30170 < _30115) ? 308u : _30170), 2147483584u) >> 2u) * 4 + 0));
                float4 _30178 = heap_Texture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((_30119 >> 2u) * 4 + 0))), NULL_SLOT)).Load(int3(uint2(_99, _143), 0u));
                float _30180 = _30178.x;
                uint _30181 = asuint(_30180);
                uint _30184 = 40u + _30087;
                float _30191 = asfloat(heap_ByteAddressBuffer(_30078).Load<uint>((min(((_30184 < _30087) ? 40u : _30184), 2147483584u) >> 2u) * 4 + 0));
                uint _30192 = 44u + _30087;
                float _30199 = asfloat(heap_ByteAddressBuffer(_30078).Load<uint>((min(((_30192 < _30087) ? 44u : _30192), 2147483584u) >> 2u) * 4 + 0));
                uint _30200 = 48u + _30087;
                float _30207 = asfloat(heap_ByteAddressBuffer(_30078).Load<uint>((min(((_30200 < _30087) ? 48u : _30200), 2147483584u) >> 2u) * 4 + 0));
                uint _30208 = 16u + _30087;
                uint _30216 = 20u + _30087;
                uint _30224 = 24u + _30087;
                uint _30232 = 28u + _30087;
                uint _30240 = 32u + _30087;
                uint _30248 = 36u + _30087;
                precise float _30256 = asfloat(heap_ByteAddressBuffer(_30078).Load<uint>((min(((_30216 < _30087) ? 20u : _30216), 2147483584u) >> 2u) * 4 + 0)) * _30089;
                precise float _30257 = asfloat(heap_ByteAddressBuffer(_30078).Load<uint>((min(((_30240 < _30087) ? 32u : _30240), 2147483584u) >> 2u) * 4 + 0)) * _30089;
                precise float _30258 = _30199 * _30089;
                precise float _30259 = asfloat(heap_ByteAddressBuffer(_30078).Load<uint>((min(((_30208 < _30087) ? 16u : _30208), 2147483584u) >> 2u) * 4 + 0)) * _30091;
                precise float _30260 = _30259 + _30256;
                precise float _30261 = asfloat(heap_ByteAddressBuffer(_30078).Load<uint>((min(((_30232 < _30087) ? 28u : _30232), 2147483584u) >> 2u) * 4 + 0)) * _30091;
                precise float _30262 = _30261 + _30257;
                precise float _30263 = _30191 * _30091;
                precise float _30264 = _30263 + _30258;
                precise float _30265 = asfloat(heap_ByteAddressBuffer(_30078).Load<uint>((min(((_30224 < _30087) ? 24u : _30224), 2147483584u) >> 2u) * 4 + 0)) + _30260;
                precise float _30266 = asfloat(heap_ByteAddressBuffer(_30078).Load<uint>((min(((_30248 < _30087) ? 36u : _30248), 2147483584u) >> 2u) * 4 + 0)) + _30262;
                precise float _30267 = _30207 + _30264;
                float _30268 = asfloat(_29674);
                precise float _30269 = _30268 * _30265;
                precise float _30270 = _30269 + 0.0f;
                precise float _30271 = _30268 * _30266;
                precise float _30272 = _30271 + 0.0f;
                precise float _30273 = 255.0f * _30092.y;
                precise float _30274 = 255.0f * _30092.z;
                precise float _30275 = 255.0f * _30092.w;
                uint _30279 = (uint(_30274) << 8u) | uint(_30273);
                precise float _30287 = _30180 * 2.0f;
                precise float _30288 = _30287 + (-1.0f);
                precise float _30290 = 0.00024420025874860584735870361328125f * float(4095u & _30279);
                precise float _30292 = abs(_30288) * _30288;
                precise float _30293 = _30268 * _30267;
                precise float _30294 = _30293 + 0.0f;
                precise float _30295 = 0.00024420025874860584735870361328125f * float((((uint(_30275) << 16u) | _30279) >> 12u) & 4095u);
                precise float _30296 = _30290 * 2.0f;
                precise float _30297 = _30296 + (-1.0f);
                precise float _30298 = _30177 * 0.5f;
                uint _30299 = asuint(_30298);
                precise float _30300 = _30295 * 2.0f;
                precise float _30301 = _30300 + (-1.0f);
                precise float _30303 = 1.0f - abs(_30297);
                precise float _30306 = _30303 - abs(_30301);
                precise float _30308 = (-0.0f) - _30306;
                float _30314 = clamp(((asuint(_30308) & 2147483647u) == 0u) ? _30308 : max(_30308, _30308), 0.0f, 1.0f);
                precise float _30315 = (-0.0f) - _30314;
                precise float _30318 = _30301 + ((0.0f <= _30301) ? _30315 : _30314);
                precise float _30320 = _30318 * _30318;
                precise float _30321 = _30297 + ((0.0f <= _30297) ? _30315 : _30314);
                precise float _30322 = _30321 * _30321;
                precise float _30323 = _30322 + _30320;
                precise float _30324 = _30306 * _30306;
                precise float _30325 = _30324 + _30323;
                float _30326 = rsqrt(_30325);
                precise float _30327 = 5.75904178619384765625f * _30298;
                precise float _30328 = _30292 * _30327;
                precise float _30330 = _30306 * _30326;
                uint _30331 = asuint(_30330);
                precise float _30332 = _30318 * _30326;
                uint _30333 = asuint(_30332);
                precise float _30334 = _30321 * _30326;
                uint _30335 = asuint(_30334);
                bool _30336 = !_29675;
                precise float _30337 = _30332 * _30266;
                precise float _30340 = _30177 * (-0.5f);
                uint _30342 = _30336 ? asuint(_30340) : asuint(_30306);
                precise float _30343 = (-0.0f) - _30265;
                precise float _30345 = (-0.0f) - asfloat(_30336 ? asuint(_30337) : 0u);
                precise float _30346 = _30334 * _30343;
                precise float _30347 = _30346 + _30345;
                precise float _30350 = (-0.0f) - _30330;
                precise float _30352 = _30267 * _30350;
                precise float _30353 = _30352 + asfloat(_30336 ? asuint(_30347) : 0u);
                precise float _30357 = _30328 * asfloat(_30336 ? asuint(_30353) : 0u);
                uint _30359 = _30336 ? asuint(_30357) : 0u;
                float _30360 = abs(_30328);
                uint _30363 = asuint(_30360) | _30299;
                float _30370 = asfloat(_30359);
                float _30371 = asfloat(_30342);
                float _30372 = min(_30370, _30371);
                precise float _30389 = 0.5f * asfloat(_30336 ? asuint(((_30363 & 2147483647u) == 0u) ? asfloat(_30363) : min(_30360, _30298)) : asuint(_30328));
                precise float _30395 = 1.5f * abs(asfloat(_30336 ? asuint(((((_30359 & 2147483647u) > 2139095040u) || ((_30342 & 2147483647u) > 2139095040u)) || ((_30299 & 2147483647u) > 2139095040u)) ? min(_30372, _30298) : max(_30372, min(max(_30370, _30371), _30298))) : 0u));
                precise float _30396 = _30395 + asfloat(_30336 ? asuint(_30389) : _30299);
                uint _30402 = min((((_205 + 288u) >> 5u) << 2u), 2147483584u);
                uint _30407 = asuint(asfloat(table_lists.Load<uint>((_30402 >> 2u) * 4 + 0)));
                uint _30408 = min(_30407, NULL_SLOT);
                uint _30417 = asuint(asfloat(view_shifts.Load<uint>((min((min(_30407, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                uint _30420 = min((_30141 + 528u), 2147483584u) >> 2u;
                float4 _30433 = asfloat(uint4(heap_ByteAddressBuffer(_30142).Load<uint>(_30420 * 4 + 0), heap_ByteAddressBuffer(_30142).Load<uint>((_30420 + 1u) * 4 + 0), heap_ByteAddressBuffer(_30142).Load<uint>((_30420 + 2u) * 4 + 0), heap_ByteAddressBuffer(_30142).Load<uint>((_30420 + 3u) * 4 + 0)));
                uint _30440 = min((_30141 + 544u), 2147483584u) >> 2u;
                float4 _30453 = asfloat(uint4(heap_ByteAddressBuffer(_30142).Load<uint>(_30440 * 4 + 0), heap_ByteAddressBuffer(_30142).Load<uint>((_30440 + 1u) * 4 + 0), heap_ByteAddressBuffer(_30142).Load<uint>((_30440 + 2u) * 4 + 0), heap_ByteAddressBuffer(_30142).Load<uint>((_30440 + 3u) * 4 + 0)));
                uint _30460 = min((_30141 + 560u), 2147483584u) >> 2u;
                float4 _30473 = asfloat(uint4(heap_ByteAddressBuffer(_30142).Load<uint>(_30460 * 4 + 0), heap_ByteAddressBuffer(_30142).Load<uint>((_30460 + 1u) * 4 + 0), heap_ByteAddressBuffer(_30142).Load<uint>((_30460 + 2u) * 4 + 0), heap_ByteAddressBuffer(_30142).Load<uint>((_30460 + 3u) * 4 + 0)));
                float _30474 = _30473.x;
                float _30475 = _30473.y;
                float _30476 = _30473.z;
                float _30477 = _30473.w;
                uint _30478 = 580u + _30417;
                uint _30486 = 584u + _30417;
                precise float _30494 = _30433.x * _30270;
                precise float _30495 = _30453.x * _30270;
                precise float _30496 = _30474 * _30270;
                precise float _30497 = _30433.y * _30272;
                precise float _30498 = _30497 + _30494;
                precise float _30499 = _30453.y * _30272;
                precise float _30500 = _30499 + _30495;
                precise float _30501 = _30475 * _30272;
                precise float _30502 = _30501 + _30496;
                precise float _30503 = _30433.z * _30294;
                precise float _30504 = _30503 + _30498;
                precise float _30505 = _30453.z * _30294;
                precise float _30506 = _30505 + _30500;
                precise float _30507 = _30476 * _30294;
                precise float _30508 = _30507 + _30502;
                precise float _30509 = _30433.w + _30504;
                precise float _30510 = _30453.w + _30506;
                precise float _30511 = _30477 + _30508;
                precise float _30512 = _30509 * 2.0f;
                precise float _30513 = _30512 + (-1.0f);
                precise float _30515 = _30510 * 2.0f;
                precise float _30516 = _30515 + (-1.0f);
                uint _30522 = 2147483647u & asuint(_30513);
                uint _30523 = 2147483647u & asuint(_30516);
                uint _30561;
                uint _30562;
                uint _30563;
                uint _30564;
                if ((!(abs(_30513) > 1.0f)) ? (!(!(abs(_30516) > 1.0f))) : true)
                {
                    _30561 = 0u;
                    _30562 = 0u;
                    _30563 = 0u;
                    _30564 = 1065353216u;
                }
                else
                {
                    precise float _30547 = (-0.89999997615814208984375f) + ((((_30522 | _30523) & 2147483647u) == 0u) ? asfloat(_30522 & _30523) : max(asfloat(_30522), asfloat(_30523)));
                    precise float _30548 = 10.0f * _30547;
                    float4 _30553 = heap_Texture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((min((((_205 + 1248u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0))), NULL_SLOT)).SampleLevel(_62, float2(_30509, _30510), 1.0f);
                    _30561 = asuint(_30553.x);
                    _30562 = asuint(_30553.y);
                    _30563 = asuint(_30553.z);
                    _30564 = asuint(clamp(_30548, 0.0f, 1.0f));
                }
                uint _30568 = min((((_205 + 1888u) >> 5u) << 2u), 2147483584u);
                precise float _30579 = (-0.0f) - asfloat(_30561);
                precise float _30580 = _30511 * asfloat(_30562);
                precise float _30581 = _30580 + _30579;
                float _30586 = ((asuint(_30581) & 2147483647u) == 0u) ? 0.0f : max(0.0f, _30581);
                uint _30590 = _30563 | asuint(_30586);
                uint _30595 = (1u == (1u & (_289 >> 3u))) ? 1065353216u : 0u;
                precise float _30596 = (-1.44269502162933349609375f) * (((_30590 & 2147483647u) == 0u) ? asfloat(_30590) : min(asfloat(_30563), _30586));
                float4 _30597 = heap_Texture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((_30568 >> 2u) * 4 + 0))), NULL_SLOT)).Load(int3(uint2(_99, _143), 0u));
                float _30599 = _30597.x;
                uint _30600 = asuint(_30599);
                precise float _30602 = asfloat(heap_ByteAddressBuffer(_30408).Load<uint>((min(((_30486 < _30417) ? 584u : _30486), 2147483584u) >> 2u) * 4 + 0)) + exp2(_30596);
                float _30603 = clamp(_30602, 0.0f, 1.0f);
                precise float _30604 = asfloat(heap_ByteAddressBuffer(_30408).Load<uint>((min(((_30478 < _30417) ? 580u : _30478), 2147483584u) >> 2u) * 4 + 0)) - _30603;
                uint _30609 = asuint(asfloat(table_lists.Load<uint>((_29681 >> 2u) * 4 + 0)));
                bool _30611 = (_30609 >> 31u) != 0u;
                uint _30615 = min((_30611 ? HEAP_VIEW_SLOT : _30609), NULL_SLOT);
                uint _30619 = min(((_30611 ? (_30609 << 4u) : 0u) + 176u), 2147483584u) >> 2u;
                float4 _30632 = asfloat(uint4(heap_ByteAddressBuffer(_30615).Load<uint>(_30619 * 4 + 0), heap_ByteAddressBuffer(_30615).Load<uint>((_30619 + 1u) * 4 + 0), heap_ByteAddressBuffer(_30615).Load<uint>((_30619 + 2u) * 4 + 0), heap_ByteAddressBuffer(_30615).Load<uint>((_30619 + 3u) * 4 + 0)));
                float _30634 = _30632.y;
                float _30636 = _30632.w;
                precise float _30638 = asfloat(_30564) * _30604;
                precise float _30639 = _30638 + _30603;
                precise float _30640 = _30632.z - _30636;
                precise float _30641 = _30639 * _30640;
                precise float _30642 = _30641 + _30636;
                float _30651 = (((_30595 | _30600) & 2147483647u) == 0u) ? asfloat(_30595 & _30600) : max(asfloat(_30595), _30599);
                bool _30652 = 0.0f < _30651;
                uint _30685;
                if (_30652)
                {
                    uint _30657 = asuint(asfloat(table_lists.Load<uint>((_29681 >> 2u) * 4 + 0)));
                    bool _30659 = (_30657 >> 31u) != 0u;
                    uint _30663 = min((_30659 ? HEAP_VIEW_SLOT : _30657), NULL_SLOT);
                    uint _30667 = min(((_30659 ? (_30657 << 4u) : 0u) + 192u), 2147483584u) >> 2u;
                    float4 _30675 = asfloat(uint4(_917, _917, heap_ByteAddressBuffer(_30663).Load<uint>((_30667 + 2u) * 4 + 0), heap_ByteAddressBuffer(_30663).Load<uint>((_30667 + 3u) * 4 + 0)));
                    float _30677 = _30675.w;
                    precise float _30678 = _30675.z - _30677;
                    precise float _30679 = _30639 * _30678;
                    precise float _30680 = _30679 + _30677;
                    precise float _30681 = _30680 - _30642;
                    precise float _30682 = _30651 * _30681;
                    precise float _30683 = _30682 + _30642;
                    _30685 = asuint(_30683);
                }
                else
                {
                    _30685 = asuint(_30642);
                }
                uint _30687 = 127u & _99;
                float _30688 = asfloat(_30685);
                precise float _30689 = (-0.0f) - _30688;
                precise float _30690 = _30689 * _30688;
                precise float _30691 = _30690 + 1.0f;
                uint _30692 = 16256u & (_143 << 7u);
                float _30693 = sqrt(_30691);
                uint _30698 = asuint(asfloat(table_lists.Load<uint>((_29681 >> 2u) * 4 + 0)));
                bool _30700 = (_30698 >> 31u) != 0u;
                uint _30704 = min((_30700 ? HEAP_VIEW_SLOT : _30698), NULL_SLOT);
                uint _30719 = min((((_205 + 576u) >> 5u) << 2u), 2147483584u);
                uint _30730 = _201 ? 0u : ((asuint(asfloat(uint4(_917, _917, _917, heap_ByteAddressBuffer(_30704).Load<uint>(((min(((_30700 ? (_30698 << 4u) : 0u) + 208u), 2147483584u) >> 2u) + 3u) * 4 + 0))).w) << 14u) & 114688u);
                uint _30736 = asuint(heap_Buffer_float4(min(asuint(asfloat(table_lists.Load<uint>((_30719 >> 2u) * 4 + 0))), NULL_SLOT)).Load(min(((_30687 | _30730) | _30692), 134217727u)).x);
                float _30744 = float((_30736 >> 16u) & 255u);
                precise float _30746 = 0.5f + float(_30736 & 255u);
                precise float _30747 = 0.5f + float((_30736 >> 8u) & 255u);
                precise float _30748 = 0.5f + _30744;
                precise float _30750 = 0.00390625f * _30746;
                precise float _30751 = 0.00390625f * _30747;
                precise float _30752 = _30750 * 2.0f;
                precise float _30753 = _30752 + (-1.0f);
                precise float _30755 = _30751 * 2.0f;
                precise float _30756 = _30755 + (-1.0f);
                precise float _30758 = 0.00390625f * _30748;
                bool _30761 = abs(_30753) > abs(_30756);
                precise float _30762 = 1.0f / _30753;
                precise float _30766 = _30756 * asfloat(_30761 ? asuint(_30762) : _30523);
                uint _30768 = _30761 ? asuint(_30766) : asuint(_30756);
                float _30769 = asfloat(_30768);
                precise float _30770 = 0.785398185253143310546875f * _30769;
                uint _30772 = _30761 ? asuint(_30770) : asuint(_30748);
                bool _30773 = !_30761;
                precise float _30774 = 1.0f / _30769;
                precise float _30778 = _30753 * asfloat(_30773 ? asuint(_30774) : _30772);
                precise float _30783 = asfloat(_30773 ? asuint(_30778) : asuint(_30744)) * (-0.785398185253143310546875f);
                precise float _30784 = _30783 + 1.57079637050628662109375f;
                uint _30790 = min((((_205 + 960u) >> 5u) << 2u), 2147483584u);
                uint _30802 = min((((_205 + 1344u) >> 5u) << 2u), 2147483584u);
                uint _30814 = min((((_205 + 1088u) >> 5u) << 2u), 2147483584u);
                float _30823 = asfloat(_30773 ? asuint(_30784) : _30772);
                precise float _30824 = 0.15915493667125701904296875f * _30823;
                precise float _30825 = 255.0f * _30178.z;
                precise float _30826 = 255.0f * _30178.w;
                precise float _30830 = (-0.0f) - trunc(_30824);
                precise float _30831 = _30823 * 0.15915493667125701904296875f;
                precise float _30832 = _30831 + _30830;
                precise float _30834 = _30832 - round(_30832);
                float _30836 = (_30832 == 0.0f) ? _30832 : _30834;
                precise float _30837 = _30836 * 6.283185482025146484375f;
                float _30839 = abs(_30836);
                float4 _30849 = heap_Texture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((_30814 >> 2u) * 4 + 0))), NULL_SLOT)).Load(int3(uint2(_99, _143), 0u));
                uint _30854 = asuint(_30849.z);
                float _30855 = _30849.w;
                uint _30856 = asuint(_30855);
                uint _30863 = min((((_97 + 480u) >> 5u) << 2u), 2147483584u);
                uint _30868 = asuint(asfloat(table_lists.Load<uint>((_30863 >> 2u) * 4 + 0)));
                bool _30870 = (_30868 >> 31u) != 0u;
                uint _30873 = _30870 ? (_30868 << 4u) : 0u;
                uint _30874 = min((_30870 ? HEAP_VIEW_SLOT : _30868), NULL_SLOT);
                uint _30878 = min((_30873 + 208u), 2147483584u) >> 2u;
                float3 _30888 = asfloat(uint3(heap_ByteAddressBuffer(_30874).Load<uint>(_30878 * 4 + 0), heap_ByteAddressBuffer(_30874).Load<uint>((_30878 + 1u) * 4 + 0), heap_ByteAddressBuffer(_30874).Load<uint>((_30878 + 2u) * 4 + 0)));
                uint _30894 = min((_30873 + 224u), 2147483584u) >> 2u;
                float3 _30904 = asfloat(uint3(heap_ByteAddressBuffer(_30874).Load<uint>(_30894 * 4 + 0), heap_ByteAddressBuffer(_30874).Load<uint>((_30894 + 1u) * 4 + 0), heap_ByteAddressBuffer(_30874).Load<uint>((_30894 + 2u) * 4 + 0)));
                float _30908 = asfloat(_30773 ? _30768 : asuint(_30753));
                precise float _30909 = _30908 * ((_30839 == 0.5f) ? 0.0f : sin(_30837));
                precise float _30910 = _30908 * ((_30839 == 0.25f) ? 0.0f : cos(_30837));
                precise float _30911 = _30693 * _30909;
                precise float _30912 = _30693 * _30910;
                precise float _30913 = _30911 * _30911;
                precise float _30914 = _30912 * _30912;
                precise float _30915 = _30914 + _30913;
                precise float _30916 = _30904.x * _30911;
                precise float _30917 = 1.0f - _30915;
                precise float _30918 = _30888.x * _30912;
                precise float _30919 = _30918 + _30916;
                float _30920 = sqrt(_30917);
                precise float _30921 = _30904.y * _30911;
                precise float _30922 = _30904.z * _30911;
                precise float _30923 = _30888.y * _30912;
                precise float _30924 = _30923 + _30921;
                precise float _30925 = _30888.z * _30912;
                precise float _30926 = _30925 + _30922;
                precise float _30927 = (-0.0f) - asfloat(uint3(_917, _917, heap_ByteAddressBuffer(_30142).Load<uint>(((min(_30141, 2147483584u) >> 2u) + 2u) * 4 + 0))).z;
                precise float _30928 = _30927 * _30920;
                precise float _30929 = _30928 + _30919;
                uint _30930 = asuint(_30929);
                precise float _30931 = (-0.0f) - asfloat(uint3(_917, _917, heap_ByteAddressBuffer(_30142).Load<uint>(((min((_30141 + 16u), 2147483584u) >> 2u) + 2u) * 4 + 0))).z;
                precise float _30932 = _30920 * _30931;
                precise float _30933 = _30932 + _30924;
                uint _30934 = asuint(_30933);
                precise float _30935 = 255.0f * heap_Texture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((_30790 >> 2u) * 4 + 0))), NULL_SLOT)).Load(int3(uint2(_99, _143), 0u)).w;
                precise float _30940 = (-0.0f) - asfloat(uint3(_917, _917, heap_ByteAddressBuffer(_30142).Load<uint>(((min((_30141 + 32u), 2147483584u) >> 2u) + 2u) * 4 + 0))).z;
                precise float _30941 = _30940 * _30920;
                precise float _30942 = _30941 + _30926;
                uint _30943 = asuint(_30942);
                uint _30944 = 31u & uint(_30935);
                uint _30985;
                if (0u != _30944)
                {
                    uint _63542;
                    if (1u != _30944)
                    {
                        uint _63541;
                        if (2u != _30944)
                        {
                            uint _63540;
                            if (3u != _30944)
                            {
                                uint _63539;
                                if (4u != _30944)
                                {
                                    uint _63538;
                                    if (5u != _30944)
                                    {
                                        uint _63537;
                                        if (6u != _30944)
                                        {
                                            uint _63536;
                                            if (7u != _30944)
                                            {
                                                uint _63535;
                                                if (8u != _30944)
                                                {
                                                    uint _63534;
                                                    if (9u != _30944)
                                                    {
                                                        uint _63533;
                                                        if (10u != _30944)
                                                        {
                                                            uint _63532;
                                                            if (11u != _30944)
                                                            {
                                                                uint _63531;
                                                                if (12u != _30944)
                                                                {
                                                                    uint _63530;
                                                                    if (28u != _30944)
                                                                    {
                                                                        uint _63529;
                                                                        if (29u != _30944)
                                                                        {
                                                                            uint _63528;
                                                                            if (13u != _30944)
                                                                            {
                                                                                uint _63527;
                                                                                if (14u != _30944)
                                                                                {
                                                                                    uint _63526;
                                                                                    if (15u != _30944)
                                                                                    {
                                                                                        uint _63525;
                                                                                        if (16u != _30944)
                                                                                        {
                                                                                            uint _63524;
                                                                                            if (17u != _30944)
                                                                                            {
                                                                                                uint _63523;
                                                                                                if (18u != _30944)
                                                                                                {
                                                                                                    uint _63522;
                                                                                                    if (19u != _30944)
                                                                                                    {
                                                                                                        uint _63521;
                                                                                                        if (20u != _30944)
                                                                                                        {
                                                                                                            uint _63520;
                                                                                                            if (21u != _30944)
                                                                                                            {
                                                                                                                uint _63519;
                                                                                                                if (22u != _30944)
                                                                                                                {
                                                                                                                    uint _63518;
                                                                                                                    if (23u != _30944)
                                                                                                                    {
                                                                                                                        bool _30971 = 24u != _30944;
                                                                                                                        uint _30972 = _30971 ? 33280u : 32832u;
                                                                                                                        bool _30973 = 25u != _30944;
                                                                                                                        bool _30975 = _30971 && _30973;
                                                                                                                        _63518 = _30975 ? ((_30971 && (_30973 && (26u != _30944))) ? (_30975 ? ((_30971 && (_30973 && (27u == _30944))) ? 135184u : 0u) : _30972) : 135168u) : _30972;
                                                                                                                    }
                                                                                                                    else
                                                                                                                    {
                                                                                                                        _63518 = 576u;
                                                                                                                    }
                                                                                                                    _63519 = _63518;
                                                                                                                }
                                                                                                                else
                                                                                                                {
                                                                                                                    _63519 = 1570u;
                                                                                                                }
                                                                                                                _63520 = _63519;
                                                                                                            }
                                                                                                            else
                                                                                                            {
                                                                                                                _63520 = 1058u;
                                                                                                            }
                                                                                                            _63521 = _63520;
                                                                                                        }
                                                                                                        else
                                                                                                        {
                                                                                                            _63521 = 10u;
                                                                                                        }
                                                                                                        _63522 = _63521;
                                                                                                    }
                                                                                                    else
                                                                                                    {
                                                                                                        _63522 = 44u;
                                                                                                    }
                                                                                                    _63523 = _63522;
                                                                                                }
                                                                                                else
                                                                                                {
                                                                                                    _63523 = 12u;
                                                                                                }
                                                                                                _63524 = _63523;
                                                                                            }
                                                                                            else
                                                                                            {
                                                                                                _63524 = 4097u;
                                                                                            }
                                                                                            _63525 = _63524;
                                                                                        }
                                                                                        else
                                                                                        {
                                                                                            _63525 = 3u;
                                                                                        }
                                                                                        _63526 = _63525;
                                                                                    }
                                                                                    else
                                                                                    {
                                                                                        _63526 = 98305u;
                                                                                    }
                                                                                    _63527 = _63526;
                                                                                }
                                                                                else
                                                                                {
                                                                                    _63527 = 32769u;
                                                                                }
                                                                                _63528 = _63527;
                                                                            }
                                                                            else
                                                                            {
                                                                                _63528 = 5u;
                                                                            }
                                                                            _63529 = _63528;
                                                                        }
                                                                        else
                                                                        {
                                                                            _63529 = 8224u;
                                                                        }
                                                                        _63530 = _63529;
                                                                    }
                                                                    else
                                                                    {
                                                                        _63530 = 262144u;
                                                                    }
                                                                    _63531 = _63530;
                                                                }
                                                                else
                                                                {
                                                                    _63531 = 98304u;
                                                                }
                                                                _63532 = _63531;
                                                            }
                                                            else
                                                            {
                                                                _63532 = 32768u;
                                                            }
                                                            _63533 = _63532;
                                                        }
                                                        else
                                                        {
                                                            _63533 = 16384u;
                                                        }
                                                        _63534 = _63533;
                                                    }
                                                    else
                                                    {
                                                        _63534 = 512u;
                                                    }
                                                    _63535 = _63534;
                                                }
                                                else
                                                {
                                                    _63535 = 4096u;
                                                }
                                                _63536 = _63535;
                                            }
                                            else
                                            {
                                                _63536 = 8u;
                                            }
                                            _63537 = _63536;
                                        }
                                        else
                                        {
                                            _63537 = 128u;
                                        }
                                        _63538 = _63537;
                                    }
                                    else
                                    {
                                        _63538 = 16u;
                                    }
                                    _63539 = _63538;
                                }
                                else
                                {
                                    _63539 = 64u;
                                }
                                _63540 = _63539;
                            }
                            else
                            {
                                _63540 = 2u;
                            }
                            _63541 = _63540;
                        }
                        else
                        {
                            _63541 = 4u;
                        }
                        _63542 = _63541;
                    }
                    else
                    {
                        _63542 = 1u;
                    }
                    _30985 = _63542;
                }
                else
                {
                    _30985 = 0u;
                }
                uint _30990 = asuint(asfloat(table_lists.Load<uint>((_107 >> 2u) * 4 + 0)));
                uint _30991 = min(_30990, NULL_SLOT);
                uint _31000 = asuint(asfloat(view_shifts.Load<uint>((min((min(_30990, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                float _31001 = float(int(_99));
                float _31002 = float(int(_143));
                uint _31008 = min(asuint(asfloat(table_lists.Load<uint>((_30802 >> 2u) * 4 + 0))), NULL_SLOT);
                uint _31011 = 68u + _31000;
                float _31018 = asfloat(heap_ByteAddressBuffer(_30991).Load<uint>((min(((_31011 < _31000) ? 68u : _31011), 2147483584u) >> 2u) * 4 + 0));
                uint _31019 = 72u + _31000;
                uint _31027 = 76u + _31000;
                float _31034 = asfloat(heap_ByteAddressBuffer(_30991).Load<uint>((min(((_31027 < _31000) ? 76u : _31027), 2147483584u) >> 2u) * 4 + 0));
                uint _31035 = 80u + _31000;
                float _31042 = asfloat(heap_ByteAddressBuffer(_30991).Load<uint>((min(((_31035 < _31000) ? 80u : _31035), 2147483584u) >> 2u) * 4 + 0));
                uint _31046 = min((((_205 + 1152u) >> 5u) << 2u), 2147483584u);
                precise float _31055 = _31018 + (-1.0f);
                precise float _31056 = asfloat(heap_ByteAddressBuffer(_30991).Load<uint>((min(((_31019 < _31000) ? 72u : _31019), 2147483584u) >> 2u) * 4 + 0)) + (-1.0f);
                uint _31058 = uint(int(_31056));
                uint _31059 = uint(int(_31055));
                precise float _31060 = 0.5f + _31001;
                uint _31061 = (_31001 == _31055) ? 4294967295u : 1u;
                uint _31064 = (int(_143) < int(0u)) ? _143 : 0u;
                uint _31066 = (int(_143) > int(0u)) ? _143 : 0u;
                uint _31068 = (int(_31066) < int(_31058)) ? _31066 : _31058;
                precise float _31071 = 0.5f + _31002;
                precise float _31072 = _31034 * _31060;
                uint _31073 = _31061 + _99;
                uint _31074 = (_31002 == _31056) ? 4294967295u : 1u;
                float _31075 = float(int(_31061));
                precise float _31076 = _31042 * _31071;
                precise float _31077 = _31072 * 2.0f;
                precise float _31078 = _31077 + (-1.0f);
                uint _31080 = (int(_31073) < int(0u)) ? _31073 : 0u;
                uint _31082 = (int(_31073) > int(0u)) ? _31073 : 0u;
                uint _31084 = (int(_31082) < int(_31059)) ? _31082 : _31059;
                uint _31087 = _31074 + _143;
                uint _31089 = (int(_99) < int(0u)) ? _99 : 0u;
                uint _31091 = (int(_99) > int(0u)) ? _99 : 0u;
                uint _31093 = (int(_31091) < int(_31059)) ? _31091 : _31059;
                float _31096 = float(int(_31074));
                precise float _31097 = _31076 * (-2.0f);
                precise float _31098 = _31097 + 1.0f;
                precise float _31099 = _31075 + _31075;
                uint _31101 = (int(_31087) < int(0u)) ? _31087 : 0u;
                uint _31103 = (int(_31087) > int(0u)) ? _31087 : 0u;
                uint _31105 = (int(_31103) < int(_31058)) ? _31103 : _31058;
                precise float _31111 = 0.0f * _31042;
                precise float _31112 = _31111 + _31098;
                precise float _31113 = _31034 * _31099;
                precise float _31114 = _31113 + _31078;
                float4 _31118 = heap_Texture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((_31046 >> 2u) * 4 + 0))), NULL_SLOT)).Load(int3(uint2(_99, _143), 0u));
                uint _31124 = 8u + _31000;
                float _31131 = asfloat(heap_ByteAddressBuffer(_30991).Load<uint>((min(((_31124 < _31000) ? 8u : _31124), 2147483584u) >> 2u) * 4 + 0));
                uint _31132 = 12u + _31000;
                uint _31140 = 16u + _31000;
                float _31147 = asfloat(heap_ByteAddressBuffer(_30991).Load<uint>((min(((_31140 < _31000) ? 16u : _31140), 2147483584u) >> 2u) * 4 + 0));
                uint _31148 = 20u + _31000;
                float _31155 = asfloat(heap_ByteAddressBuffer(_30991).Load<uint>((min(((_31148 < _31000) ? 20u : _31148), 2147483584u) >> 2u) * 4 + 0));
                uint _31156 = 24u + _31000;
                float _31163 = asfloat(heap_ByteAddressBuffer(_30991).Load<uint>((min(((_31156 < _31000) ? 24u : _31156), 2147483584u) >> 2u) * 4 + 0));
                uint _31164 = 28u + _31000;
                float _31171 = asfloat(heap_ByteAddressBuffer(_30991).Load<uint>((min(((_31164 < _31000) ? 28u : _31164), 2147483584u) >> 2u) * 4 + 0));
                uint _31172 = 32u + _31000;
                float _31179 = asfloat(heap_ByteAddressBuffer(_30991).Load<uint>((min(((_31172 < _31000) ? 32u : _31172), 2147483584u) >> 2u) * 4 + 0));
                uint _31180 = 36u + _31000;
                float _31187 = asfloat(heap_ByteAddressBuffer(_30991).Load<uint>((min(((_31180 < _31000) ? 36u : _31180), 2147483584u) >> 2u) * 4 + 0));
                precise float _31188 = (-0.0f) - _31034;
                precise float _31189 = 0.0f * _31188;
                precise float _31190 = _31189 + _31078;
                precise float _31191 = asfloat(heap_ByteAddressBuffer(_30991).Load<uint>((min(((_31132 < _31000) ? 12u : _31132), 2147483584u) >> 2u) * 4 + 0)) + 1.0f;
                precise float _31192 = _31179 * _31112;
                precise float _31194 = _31191 - asfloat(2147483647u & asuint(heap_Texture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((_30802 >> 2u) * 4 + 0))), NULL_SLOT)).Load(int3(uint2(_99, _143), 0u)).x));
                precise float _31195 = _31171 * _31114;
                precise float _31196 = _31195 + _31192;
                precise float _31197 = 1.0f / _31194;
                precise float _31198 = _31187 + _31196;
                precise float _31199 = _31131 * _31197;
                precise float _31200 = _30265 * _31199;
                precise float _31201 = _31200 + 0.0f;
                precise float _31202 = _30266 * _31199;
                precise float _31203 = _31202 + 0.0f;
                precise float _31204 = _30267 * _31199;
                precise float _31205 = _31204 + 0.0f;
                precise float _31206 = _31096 + _31096;
                precise float _31207 = _31155 * _31112;
                precise float _31208 = _30199 * _31112;
                precise float _31209 = (-0.0f) - _31206;
                precise float _31210 = _31209 * _31042;
                precise float _31211 = _31210 + _31098;
                precise float _31212 = _31147 * _31114;
                precise float _31213 = _31212 + _31207;
                precise float _31214 = _30191 * _31114;
                precise float _31215 = _31214 + _31208;
                precise float _31216 = _31155 * _31211;
                precise float _31217 = _31179 * _31211;
                precise float _31218 = _30199 * _31211;
                precise float _31219 = _30207 + _31215;
                precise float _31220 = _31163 + _31213;
                precise float _31221 = _31147 * _31190;
                precise float _31222 = _31221 + _31216;
                precise float _31223 = _31171 * _31190;
                precise float _31224 = _31223 + _31217;
                precise float _31225 = _30191 * _31190;
                precise float _31226 = _31225 + _31218;
                precise float _31227 = _31163 + _31222;
                precise float _31228 = _30207 + _31226;
                precise float _31230 = _31191 - abs(heap_Texture2D_float4(_31008).Load(int3(uint2((int(_31080) > int(_31084)) ? _31080 : _31084, (int(_31064) > int(_31068)) ? _31064 : _31068), 0u)).x);
                precise float _31232 = _31191 - abs(heap_Texture2D_float4(_31008).Load(int3(uint2((int(_31089) > int(_31093)) ? _31089 : _31093, (int(_31101) > int(_31105)) ? _31101 : _31105), 0u)).x);
                precise float _31233 = 255.0f * _31118.x;
                precise float _31234 = 255.0f * _31118.y;
                precise float _31235 = 1.0f / _31230;
                precise float _31236 = 255.0f * _31118.z;
                precise float _31239 = 1.0f / _31232;
                precise float _31241 = _31187 + _31224;
                uint _31243 = (uint(_31234) << 8u) | uint(_31233);
                precise float _31244 = _31131 * _31235;
                precise float _31247 = _31131 * _31239;
                precise float _31248 = (-0.0f) - _31205;
                precise float _31249 = _31244 * _31219;
                precise float _31250 = _31249 + _31248;
                precise float _31254 = (-0.0f) - _31201;
                precise float _31255 = _31247 * _31227;
                precise float _31256 = _31255 + _31254;
                precise float _31257 = _31244 * _31220;
                precise float _31258 = _31257 + _31254;
                precise float _31259 = (-0.0f) - _31203;
                precise float _31260 = _31244 * _31198;
                precise float _31261 = _31260 + _31259;
                precise float _31262 = _31247 * _31228;
                precise float _31263 = _31262 + _31248;
                precise float _31265 = _31250 * _31256;
                precise float _31266 = _31247 * _31241;
                precise float _31267 = _31266 + _31259;
                precise float _31268 = _31261 * _31263;
                precise float _31269 = (-0.0f) - _31265;
                precise float _31270 = _31258 * _31263;
                precise float _31271 = _31270 + _31269;
                precise float _31273 = 0.00024420025874860584735870361328125f * float(4095u & _31243);
                precise float _31274 = _31258 * _31267;
                precise float _31275 = (-0.0f) - _31268;
                precise float _31276 = _31250 * _31267;
                precise float _31277 = _31276 + _31275;
                precise float _31278 = _31271 * _31271;
                precise float _31279 = 0.00024420025874860584735870361328125f * float((((uint(_31236) << 16u) | _31243) >> 12u) & 4095u);
                precise float _31280 = _31273 * 2.0f;
                precise float _31281 = _31280 + (-1.0f);
                precise float _31282 = (-0.0f) - _31274;
                precise float _31283 = _31261 * _31256;
                precise float _31284 = _31283 + _31282;
                precise float _31286 = _31277 * _31277;
                precise float _31287 = _31286 + _31278;
                precise float _31288 = _31279 * 2.0f;
                precise float _31289 = _31288 + (-1.0f);
                precise float _31291 = 1.0f - abs(_31281);
                precise float _31292 = _31284 * _31284;
                precise float _31293 = _31292 + _31287;
                precise float _31296 = _31291 - abs(_31289);
                float _31298 = rsqrt(_31293);
                precise float _31299 = (-0.0f) - _31296;
                float _31305 = clamp(((asuint(_31299) & 2147483647u) == 0u) ? _31299 : max(_31299, _31299), 0.0f, 1.0f);
                precise float _31306 = (-0.0f) - _31305;
                precise float _31309 = _31298 * _31271;
                precise float _31310 = _31298 * _31277;
                precise float _31311 = _31289 + ((0.0f <= _31289) ? _31306 : _31305);
                precise float _31314 = _31298 * _31284;
                precise float _31315 = 1.0f - _31118.w;
                uint _31316 = asuint(_31315);
                float _31317 = asfloat((_31061 != _31074) ? 3212836864u : 1065353216u);
                precise float _31318 = _31317 * _31309;
                precise float _31320 = _31317 * _31310;
                precise float _31321 = _31317 * _31314;
                precise float _31322 = _31318 * _31318;
                precise float _31323 = _31281 + ((0.0f <= _31281) ? _31306 : _31305);
                precise float _31324 = _31311 * _31311;
                precise float _31325 = _31320 * _31320;
                precise float _31326 = _31325 + _31322;
                precise float _31327 = _31323 * _31323;
                precise float _31328 = _31327 + _31324;
                precise float _31329 = _31321 * _31321;
                precise float _31330 = _31329 + _31326;
                precise float _31331 = _31296 * _31296;
                precise float _31332 = _31331 + _31328;
                float _31333 = rsqrt(_31330);
                float _31334 = rsqrt(_31332);
                precise float _31335 = _31323 * _31334;
                precise float _31337 = _31311 * _31334;
                uint _31338 = asuint(_31337);
                precise float _31339 = _31296 * _31334;
                uint _31340 = asuint(_31339);
                precise float _31341 = _31333 * _31318;
                uint _31342 = asuint(_31341);
                precise float _31343 = _31333 * _31320;
                precise float _31344 = _31333 * _31321;
                uint _32123;
                uint _32124;
                uint _32125;
                uint _32126;
                uint _32127;
                uint _32128;
                uint _32129;
                if (0u == (128u & _30985))
                {
                    uint _31358 = 9216u & _30985;
                    float4 _31359 = heap_Texture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((min((((_205 + 1856u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0))), NULL_SLOT)).Load(int3(uint2(_99, _143), 0u));
                    float _31361 = _31359.x;
                    uint _31362 = asuint(_31361);
                    float _31364 = _31359.z;
                    float _31366 = _31359.w;
                    uint _31367 = asuint(_31366);
                    bool _31368 = 0u == _31358;
                    uint _31549;
                    uint _31550;
                    uint _31551;
                    uint _31552;
                    uint _31553;
                    uint _31554;
                    uint _31555;
                    if (_31368)
                    {
                        uint _31369 = 5u & _30985;
                        uint _63491;
                        uint _63493;
                        uint _63495;
                        uint _63497;
                        uint _63499;
                        uint _63501;
                        uint _63503;
                        if (5u != _31369)
                        {
                            uint _31371 = 32769u & _30985;
                            uint _31373 = 4097u & _30985;
                            bool _31374 = 32769u != _31371;
                            bool _31375 = 3u != (3u & _30985);
                            bool _31376 = 4097u != _31373;
                            uint _63490;
                            uint _63492;
                            uint _63494;
                            uint _63496;
                            uint _63498;
                            uint _63500;
                            uint _63502;
                            if (_31374 ? (_31375 ? (!_31376) : true) : true)
                            {
                                _63490 = _31371;
                                _63492 = _30985;
                                _63494 = 0u;
                                _63496 = _31373;
                                _63498 = _30181;
                                _63500 = _30856;
                                _63502 = 0u;
                            }
                            else
                            {
                                uint _31380 = 12u & _30985;
                                bool _31381 = 12u == _31380;
                                uint _31448;
                                uint _31449;
                                if (_31381)
                                {
                                    uint _31441;
                                    if (1u == (1u & (_30985 >> 5u)))
                                    {
                                        precise float _31385 = 255.0f * _31364;
                                        precise float _31386 = 255.0f * _31366;
                                        bool _31391 = 32767u < ((uint(_31386) << 8u) + uint(_31385));
                                        uint _31416;
                                        if (_31391)
                                        {
                                            uint _31396 = asuint(asfloat(table_lists.Load<uint>((_30100 >> 2u) * 4 + 0)));
                                            uint _31397 = min(_31396, NULL_SLOT);
                                            uint _31406 = asuint(asfloat(view_shifts.Load<uint>((min((min(_31396, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                                            uint _31407 = 1504u + _31406;
                                            _31416 = asuint(asfloat(heap_ByteAddressBuffer(_31397).Load<uint>((min(((_31407 < _31406) ? 1504u : _31407), 2147483584u) >> 2u) * 4 + 0)));
                                        }
                                        else
                                        {
                                            _31416 = 0u;
                                        }
                                        uint _63517;
                                        if (_31391)
                                        {
                                            _63517 = _31416;
                                        }
                                        else
                                        {
                                            uint _31421 = asuint(asfloat(table_lists.Load<uint>((_30100 >> 2u) * 4 + 0)));
                                            uint _31422 = min(_31421, NULL_SLOT);
                                            uint _31431 = asuint(asfloat(view_shifts.Load<uint>((min((min(_31421, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                                            uint _31432 = 1508u + _31431;
                                            _63517 = asuint(asfloat(heap_ByteAddressBuffer(_31422).Load<uint>((min(((_31432 < _31431) ? 1508u : _31432), 2147483584u) >> 2u) * 4 + 0)));
                                        }
                                        _31441 = _63517;
                                    }
                                    else
                                    {
                                        _31441 = 0u;
                                    }
                                    _31448 = (_31374 && (_31375 && (_31376 && (0.0f < _30855)))) ? (16u | _30985) : _30985;
                                    _31449 = _31441;
                                }
                                else
                                {
                                    _31448 = _31380;
                                    _31449 = 0u;
                                }
                                uint _31537;
                                uint _31538;
                                uint _31539;
                                uint _31540;
                                uint _31541;
                                if (_31381)
                                {
                                    _31537 = _31448;
                                    _31538 = _31373;
                                    _31539 = _30181;
                                    _31540 = _30856;
                                    _31541 = _31449;
                                }
                                else
                                {
                                    uint _31450 = 10u & _30985;
                                    bool _31451 = 10u == _31450;
                                    uint _31452 = 16u | _30985;
                                    bool _31454 = 0.0f < _30855;
                                    uint _63504;
                                    uint _63505;
                                    uint _63506;
                                    uint _63507;
                                    if (_31451)
                                    {
                                        _63504 = _31451 ? ((_31374 && (_31375 && (_31376 && (_31451 && _31454)))) ? (_31451 ? _31452 : _31450) : _30985) : _31450;
                                        _63505 = _31373;
                                        _63506 = _30181;
                                        _63507 = _30856;
                                    }
                                    else
                                    {
                                        uint _31461 = 32832u & _30985;
                                        uint _31529;
                                        uint _31530;
                                        uint _31531;
                                        uint _31532;
                                        if (32832u != _31461)
                                        {
                                            uint _31463 = 4096u & _30985;
                                            bool _31464 = 0u == _31463;
                                            uint _31504;
                                            uint _31505;
                                            uint _31506;
                                            uint _31507;
                                            if (_31464)
                                            {
                                                uint _31465 = 16u & _30985;
                                                bool _31466 = 0u == _31465;
                                                uint _31480;
                                                uint _31481;
                                                uint _31482;
                                                uint _31483;
                                                if (_31466)
                                                {
                                                    uint _31467 = 16897u & _30985;
                                                    bool _31468 = 0u == _31467;
                                                    uint _31470 = _31468 ? _31452 : _30181;
                                                    bool _31475 = _31374 && (_31375 && (_31376 && (_31468 && ((0u != _30985) && _31454))));
                                                    _31480 = _31468 ? (_31475 ? _30856 : 0u) : 0u;
                                                    _31481 = _31468 ? (_31475 ? _31470 : _30985) : _30985;
                                                    _31482 = _31467;
                                                    _31483 = _31470;
                                                }
                                                else
                                                {
                                                    _31480 = _31465;
                                                    _31481 = _31461;
                                                    _31482 = _31373;
                                                    _31483 = _30181;
                                                }
                                                uint _63513;
                                                uint _63514;
                                                uint _63515;
                                                uint _63516;
                                                if (_31466)
                                                {
                                                    _63513 = _31480;
                                                    _63514 = _31481;
                                                    _63515 = _31482;
                                                    _63516 = _31483;
                                                }
                                                else
                                                {
                                                    bool _31484 = 27u == _30944;
                                                    precise float _31485 = 255.0f * _30855;
                                                    precise float _31499 = 0.066666670143604278564453125f * asfloat(_31484 ? asuint(float((_31484 ? (((_31484 ? uint(asfloat(_31484 ? asuint(_31485) : _31480)) : _31480) >> 4u) & 15u) : _31480) & 255u)) : _31480);
                                                    _63513 = _31484 ? asuint(_31499) : _30856;
                                                    _63514 = _30985;
                                                    _63515 = _31482;
                                                    _63516 = _31483;
                                                }
                                                _31504 = _63513;
                                                _31505 = _63514;
                                                _31506 = _63515;
                                                _31507 = _63516;
                                            }
                                            else
                                            {
                                                _31504 = _31463;
                                                _31505 = _31461;
                                                _31506 = _31373;
                                                _31507 = _30181;
                                            }
                                            uint _63509;
                                            uint _63510;
                                            uint _63511;
                                            uint _63512;
                                            if (_31464)
                                            {
                                                _63509 = _31504;
                                                _63510 = _31505;
                                                _63511 = _31506;
                                                _63512 = _31507;
                                            }
                                            else
                                            {
                                                bool _31509 = 131088u == (131088u & _30985);
                                                precise float _31510 = 255.0f * _30855;
                                                precise float _31524 = 0.066666670143604278564453125f * asfloat(_31509 ? asuint(float((_31509 ? (((_31509 ? uint(asfloat(_31509 ? asuint(_31510) : 0u)) : 0u) >> 4u) & 15u) : 0u) & 255u)) : 0u);
                                                _63509 = _31509 ? asuint(_31524) : 0u;
                                                _63510 = _30985;
                                                _63511 = _31506;
                                                _63512 = _31507;
                                            }
                                            _31529 = _63509;
                                            _31530 = _63510;
                                            _31531 = _63511;
                                            _31532 = _63512;
                                        }
                                        else
                                        {
                                            _31529 = 0u;
                                            _31530 = _30985;
                                            _31531 = _31373;
                                            _31532 = _30181;
                                        }
                                        _63504 = _31530;
                                        _63505 = _31531;
                                        _63506 = _31532;
                                        _63507 = _31529;
                                    }
                                    _31537 = _63504;
                                    _31538 = _63505;
                                    _31539 = _63506;
                                    _31540 = _63507;
                                    _31541 = 0u;
                                }
                                _63490 = _31537;
                                _63492 = _31537;
                                _63494 = _31540;
                                _63496 = _31538;
                                _63498 = _31539;
                                _63500 = _31540;
                                _63502 = _31541;
                            }
                            _63491 = _63490;
                            _63493 = _63492;
                            _63495 = _63494;
                            _63497 = _63496;
                            _63499 = _63498;
                            _63501 = _63500;
                            _63503 = _63502;
                        }
                        else
                        {
                            _63491 = _31369;
                            _63493 = _30985;
                            _63495 = 0u;
                            _63497 = _30854;
                            _63499 = _30181;
                            _63501 = _30856;
                            _63503 = 0u;
                        }
                        _31549 = _63491;
                        _31550 = _63493;
                        _31551 = _63495;
                        _31552 = _63497;
                        _31553 = _63499;
                        _31554 = _63501;
                        _31555 = _63503;
                    }
                    else
                    {
                        _31549 = asuint(_31335);
                        _31550 = _30985;
                        _31551 = asuint(_30849.y);
                        _31552 = _30854;
                        _31553 = _30181;
                        _31554 = _30856;
                        _31555 = _31358;
                    }
                    uint _63441;
                    uint _63443;
                    uint _63445;
                    uint _63447;
                    uint _63449;
                    uint _63451;
                    uint _63453;
                    if (_31368)
                    {
                        _63441 = _31550;
                        _63443 = _31362;
                        _63445 = _31551;
                        _63447 = _31555;
                        _63449 = _30335;
                        _63451 = _30333;
                        _63453 = _30331;
                    }
                    else
                    {
                        precise float _31568 = _31018 * _147;
                        precise float _31569 = _31568 + _145;
                        uint _31570 = uint(_31569);
                        uint _31577 = asuint(heap_Buffer_float4(min(asuint(asfloat(table_lists.Load<uint>((min((((_205 + 160u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0))), NULL_SLOT)).Load(min((_31570 >> 5u), 134217727u)).x);
                        uint _31578 = 8192u & _31550;
                        uint _31579 = (1u << (_31570 & 31u)) & _31577;
                        bool _31580 = 0u != _31579;
                        bool _31581 = 0u == _31578;
                        uint _32009;
                        uint _32010;
                        uint _32011;
                        uint _32012;
                        uint _32013;
                        uint _32014;
                        uint _32015;
                        uint _32016;
                        uint _32017;
                        uint _32018;
                        uint _32019;
                        uint _32020;
                        if (_31581)
                        {
                            uint _63466;
                            uint _63467;
                            uint _63469;
                            uint _63470;
                            uint _63471;
                            uint _63472;
                            uint _63473;
                            uint _63474;
                            uint _63475;
                            uint _63476;
                            uint _63477;
                            if (1u == (1u & (_31550 >> 10u)))
                            {
                                uint _31589 = asuint(asfloat(table_lists.Load<uint>((_30100 >> 2u) * 4 + 0)));
                                uint _31590 = min(_31589, NULL_SLOT);
                                uint _31599 = asuint(asfloat(view_shifts.Load<uint>((min((min(_31589, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                                precise float _31600 = 255.0f * _31359.y;
                                precise float _31601 = 255.0f * _31361;
                                precise float _31603 = 255.0f * asfloat(_31553);
                                uint _31604 = uint(_31600);
                                uint _31611 = ((_31604 << 8u) & 1792u) | uint(_31601);
                                uint _31614 = 1500u + _31599;
                                uint _31623 = (0u == (8u & _31604)) ? asuint(_31364) : 0u;
                                bool _31624 = 2047u != _31611;
                                uint _31821;
                                uint _31822;
                                uint _31823;
                                uint _31824;
                                uint _31825;
                                uint _31826;
                                uint _31827;
                                uint _31828;
                                uint _31829;
                                uint _31830;
                                uint _31831;
                                uint _31832;
                                if (_31624)
                                {
                                    uint _31633 = asuint(asfloat(table_lists.Load<uint>((min((((_205 + 480u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                                    uint _31634 = min(_31633, NULL_SLOT);
                                    uint _31643 = asuint(asfloat(view_shifts.Load<uint>((min((min(_31633, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                                    uint _31644 = _31611 * 32u;
                                    uint _31645 = _31644 + _31643;
                                    uint _31649 = min(((_31645 < _31643) ? _31644 : _31645), 2147483584u) >> 2u;
                                    float3 _31659 = asfloat(uint3(heap_ByteAddressBuffer(_31634).Load<uint>(_31649 * 4 + 0), heap_ByteAddressBuffer(_31634).Load<uint>((_31649 + 1u) * 4 + 0), heap_ByteAddressBuffer(_31634).Load<uint>((_31649 + 2u) * 4 + 0)));
                                    float _31660 = _31659.x;
                                    float _31661 = _31659.y;
                                    float _31662 = _31659.z;
                                    uint _31663 = _31644 + 12u;
                                    uint _31664 = _31663 + _31643;
                                    uint _31668 = min(((_31664 < _31643) ? _31663 : _31664), 2147483584u) >> 2u;
                                    float3 _31678 = asfloat(uint3(heap_ByteAddressBuffer(_31634).Load<uint>(_31668 * 4 + 0), heap_ByteAddressBuffer(_31634).Load<uint>((_31668 + 1u) * 4 + 0), heap_ByteAddressBuffer(_31634).Load<uint>((_31668 + 2u) * 4 + 0)));
                                    float _31679 = _31678.x;
                                    uint _31680 = asuint(_31679);
                                    float _31681 = _31678.y;
                                    uint _31682 = asuint(_31681);
                                    float _31683 = _31678.z;
                                    uint _31684 = asuint(_31683);
                                    precise float _31685 = _31661 * _31681;
                                    precise float _31686 = _31660 * _31679;
                                    precise float _31687 = _31686 + _31685;
                                    precise float _31688 = _31662 * _31683;
                                    precise float _31689 = _31688 + _31687;
                                    precise float _31690 = (-0.0f) - _31681;
                                    precise float _31691 = _31690 * _31689;
                                    precise float _31692 = _31691 + _31661;
                                    precise float _31693 = (-0.0f) - _31679;
                                    precise float _31694 = _31693 * _31689;
                                    precise float _31695 = _31694 + _31660;
                                    precise float _31696 = (-0.0f) - _31683;
                                    precise float _31697 = _31696 * _31689;
                                    precise float _31698 = _31697 + _31662;
                                    precise float _31699 = _31692 * _31692;
                                    precise float _31700 = _31695 * _31695;
                                    precise float _31701 = _31700 + _31699;
                                    precise float _31702 = _31698 * _31698;
                                    precise float _31703 = _31702 + _31701;
                                    float _31704 = rsqrt(_31703);
                                    precise float _31705 = _31692 * _31704;
                                    uint _31706 = asuint(_31705);
                                    precise float _31707 = _31698 * _31704;
                                    uint _31708 = asuint(_31707);
                                    precise float _31709 = _31660 * _31683;
                                    precise float _31710 = _31695 * _31704;
                                    uint _31711 = asuint(_31710);
                                    precise float _31712 = _31662 * _31681;
                                    precise float _31713 = (-0.0f) - _31709;
                                    precise float _31714 = _31662 * _31679;
                                    precise float _31715 = _31714 + _31713;
                                    precise float _31716 = (-0.0f) - _31712;
                                    precise float _31717 = _31661 * _31683;
                                    precise float _31718 = _31717 + _31716;
                                    precise float _31719 = _31661 * _31679;
                                    precise float _31720 = _31715 * _31715;
                                    precise float _31721 = (-0.0f) - _31719;
                                    precise float _31722 = _31660 * _31681;
                                    precise float _31723 = _31722 + _31721;
                                    precise float _31724 = _31718 * _31718;
                                    precise float _31725 = _31724 + _31720;
                                    precise float _31726 = _31723 * _31723;
                                    precise float _31727 = _31726 + _31725;
                                    float _31728 = rsqrt(_31727);
                                    precise float _31729 = _31728 * _31718;
                                    uint _31730 = asuint(_31729);
                                    precise float _31731 = _31728 * _31715;
                                    uint _31732 = asuint(_31731);
                                    precise float _31733 = _31728 * _31723;
                                    uint _31734 = asuint(_31733);
                                    uint _63478;
                                    uint _63479;
                                    uint _63480;
                                    uint _63481;
                                    uint _63482;
                                    uint _63483;
                                    uint _63484;
                                    uint _63485;
                                    uint _63486;
                                    uint _63487;
                                    uint _63488;
                                    uint _63489;
                                    if (1.0f > _31364)
                                    {
                                        precise float _31736 = 1.0f - _31364;
                                        uint _31745 = asuint(asfloat(table_lists.Load<uint>((min((((_205 + 2112u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                                        bool _31747 = (_31745 >> 31u) != 0u;
                                        uint _31751 = min((_31747 ? HEAP_VIEW_SLOT : _31745), NULL_SLOT);
                                        uint _31755 = min(((_31747 ? (_31745 << 4u) : 0u) + 48u), 2147483584u) >> 2u;
                                        float4 _31763 = asfloat(uint4(_917, _917, heap_ByteAddressBuffer(_31751).Load<uint>((_31755 + 2u) * 4 + 0), heap_ByteAddressBuffer(_31751).Load<uint>((_31755 + 3u) * 4 + 0)));
                                        float _31764 = _31763.z;
                                        float _31765 = _31763.w;
                                        precise float _31779 = _31765 * asfloat(_31551);
                                        precise float _31781 = _31765 * asfloat(_31552);
                                        float4 _31784 = heap_Texture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((min((((_205 + 704u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0))), NULL_SLOT)).SampleLevel(_63, float2(_31779, _31781), 0.0f);
                                        precise float _31788 = _31784.y * 2.0f;
                                        precise float _31789 = _31788 + (-1.0f);
                                        precise float _31790 = _31784.x * 2.0f;
                                        precise float _31791 = _31790 + (-1.0f);
                                        precise float _31792 = _31764 * _31789;
                                        precise float _31793 = _31764 * _31791;
                                        precise float _31794 = _31731 * _31792;
                                        precise float _31795 = _31729 * _31792;
                                        precise float _31796 = _31733 * _31792;
                                        precise float _31797 = _31705 * _31793;
                                        precise float _31798 = _31797 + _31794;
                                        precise float _31799 = _31710 * _31793;
                                        precise float _31800 = _31799 + _31795;
                                        precise float _31801 = _31707 * _31793;
                                        precise float _31802 = _31801 + _31796;
                                        precise float _31803 = _31736 * _31798;
                                        precise float _31804 = _31803 + _30332;
                                        precise float _31805 = _31736 * _31800;
                                        precise float _31806 = _31805 + _30334;
                                        precise float _31807 = _31736 * _31802;
                                        precise float _31808 = _31807 + _30330;
                                        precise float _31809 = _31804 * _31804;
                                        precise float _31810 = _31806 * _31806;
                                        precise float _31811 = _31810 + _31809;
                                        precise float _31812 = _31808 * _31808;
                                        precise float _31813 = _31812 + _31811;
                                        float _31814 = rsqrt(_31813);
                                        precise float _31815 = _31814 * _31804;
                                        precise float _31817 = _31814 * _31806;
                                        precise float _31819 = _31814 * _31808;
                                        _63478 = _31711;
                                        _63479 = _31708;
                                        _63480 = _31680;
                                        _63481 = _31682;
                                        _63482 = _31684;
                                        _63483 = asuint(_31817);
                                        _63484 = asuint(_31815);
                                        _63485 = asuint(_31819);
                                        _63486 = _31706;
                                        _63487 = _31730;
                                        _63488 = _31734;
                                        _63489 = _31732;
                                    }
                                    else
                                    {
                                        _63478 = _31711;
                                        _63479 = _31708;
                                        _63480 = _31680;
                                        _63481 = _31682;
                                        _63482 = _31684;
                                        _63483 = _30335;
                                        _63484 = _30333;
                                        _63485 = _30331;
                                        _63486 = _31706;
                                        _63487 = _31730;
                                        _63488 = _31734;
                                        _63489 = _31732;
                                    }
                                    _31821 = _63478;
                                    _31822 = _63479;
                                    _31823 = _63480;
                                    _31824 = _63481;
                                    _31825 = _63482;
                                    _31826 = _63483;
                                    _31827 = _63484;
                                    _31828 = _63485;
                                    _31829 = _63486;
                                    _31830 = _63487;
                                    _31831 = _63488;
                                    _31832 = _63489;
                                }
                                else
                                {
                                    _31821 = 1065353216u;
                                    _31822 = 0u;
                                    _31823 = 0u;
                                    _31824 = 0u;
                                    _31825 = 1065353216u;
                                    _31826 = _30335;
                                    _31827 = _30333;
                                    _31828 = _30331;
                                    _31829 = 0u;
                                    _31830 = 0u;
                                    _31831 = 0u;
                                    _31832 = 1065353216u;
                                }
                                float _31833 = asfloat(_31827);
                                precise float _31834 = _31337 - _31833;
                                float _31836 = asfloat(_31826);
                                precise float _31837 = asfloat(_31549) - _31836;
                                float _31838 = asfloat(_31828);
                                precise float _31839 = _31339 - _31838;
                                float _31840 = asfloat(_31623);
                                precise float _31842 = _31315 * _31834;
                                precise float _31843 = _31842 + _31833;
                                precise float _31844 = _31315 * _31837;
                                precise float _31845 = _31844 + _31836;
                                precise float _31846 = _31315 * _31839;
                                precise float _31847 = _31846 + _31838;
                                precise float _31848 = _31843 * _31843;
                                precise float _31849 = _31845 * _31845;
                                precise float _31850 = _31849 + _31848;
                                precise float _31851 = _31847 * _31847;
                                precise float _31852 = _31851 + _31850;
                                float _31853 = rsqrt(_31852);
                                precise float _31855 = _31845 * _31853;
                                precise float _31857 = _31843 * _31853;
                                precise float _31859 = _31847 * _31853;
                                uint _31993;
                                uint _31994;
                                uint _31995;
                                uint _31996;
                                uint _31997;
                                if ((0.01960784383118152618408203125f < _31840) ? (!_31624) : true)
                                {
                                    _31993 = _31623;
                                    _31994 = 1u | _31550;
                                    _31995 = _30335;
                                    _31996 = _30333;
                                    _31997 = _30331;
                                }
                                else
                                {
                                    precise float _31864 = asfloat(_31552) * 2.0f;
                                    precise float _31865 = _31864 + (-1.0f);
                                    precise float _31867 = asfloat(_31551) * 2.0f;
                                    precise float _31868 = _31867 + (-1.0f);
                                    precise float _31870 = _31865 * asfloat(_31832);
                                    precise float _31871 = _31865 * _31865;
                                    precise float _31873 = _31865 * asfloat(_31830);
                                    precise float _31875 = _31865 * asfloat(_31831);
                                    precise float _31877 = _31868 * asfloat(_31829);
                                    precise float _31878 = _31877 + _31870;
                                    precise float _31879 = _31868 * _31868;
                                    precise float _31880 = _31879 + _31871;
                                    precise float _31882 = _31868 * asfloat(_31821);
                                    precise float _31883 = _31882 + _31873;
                                    precise float _31885 = _31868 * asfloat(_31822);
                                    precise float _31886 = _31885 + _31875;
                                    precise float _31887 = _31878 * _31878;
                                    uint _31897 = asuint(asfloat(table_lists.Load<uint>((min((((_205 + 2112u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                                    bool _31899 = (_31897 >> 31u) != 0u;
                                    uint _31903 = min((_31899 ? HEAP_VIEW_SLOT : _31897), NULL_SLOT);
                                    uint _31907 = min(((_31899 ? (_31897 << 4u) : 0u) + 80u), 2147483584u) >> 2u;
                                    float3 _31917 = asfloat(uint3(heap_ByteAddressBuffer(_31903).Load<uint>(_31907 * 4 + 0), heap_ByteAddressBuffer(_31903).Load<uint>((_31907 + 1u) * 4 + 0), heap_ByteAddressBuffer(_31903).Load<uint>((_31907 + 2u) * 4 + 0)));
                                    float _31919 = _31917.y;
                                    precise float _31921 = _31883 * _31883;
                                    precise float _31922 = _31921 + _31887;
                                    precise float _31923 = _31886 * _31886;
                                    precise float _31924 = _31923 + _31922;
                                    precise float _31925 = sqrt(_31880) * _31917.x;
                                    precise float _31929 = (-0.0f) - rsqrt(_31924);
                                    float _31930 = asfloat(_31824);
                                    precise float _31931 = (-0.0f) - _31930;
                                    precise float _31932 = _31878 * _31929;
                                    precise float _31933 = _31932 + _31931;
                                    float _31934 = asfloat(_31823);
                                    precise float _31935 = (-0.0f) - _31934;
                                    precise float _31936 = _31883 * _31929;
                                    precise float _31937 = _31936 + _31935;
                                    float _31938 = asfloat(_31825);
                                    precise float _31939 = (-0.0f) - _31938;
                                    precise float _31940 = _31886 * _31929;
                                    precise float _31941 = _31940 + _31939;
                                    precise float _31942 = _31917.z * log2(clamp(_31925, 0.0f, 1.0f));
                                    precise float _31943 = _31919 * _31933;
                                    precise float _31944 = _31943 + _31930;
                                    precise float _31945 = _31919 * _31937;
                                    precise float _31946 = _31945 + _31934;
                                    precise float _31947 = _31919 * _31941;
                                    precise float _31948 = _31947 + _31938;
                                    float _31949 = exp2(_31942);
                                    precise float _31950 = _31930 - _31944;
                                    precise float _31951 = _31934 - _31946;
                                    precise float _31952 = _31950 * _31949;
                                    precise float _31953 = _31952 + _31944;
                                    precise float _31954 = _31938 - _31948;
                                    precise float _31955 = _31951 * _31949;
                                    precise float _31956 = _31955 + _31946;
                                    precise float _31957 = _31953 * _31953;
                                    precise float _31958 = _31954 * _31949;
                                    precise float _31959 = _31958 + _31948;
                                    precise float _31960 = _31956 * _31956;
                                    precise float _31961 = _31960 + _31957;
                                    precise float _31962 = _31959 * _31959;
                                    precise float _31963 = _31962 + _31961;
                                    float _31964 = rsqrt(_31963);
                                    precise float _31965 = (-0.0f) - _30332;
                                    precise float _31966 = _31953 * _31964;
                                    precise float _31967 = _31966 + _31965;
                                    precise float _31968 = (-0.0f) - _30334;
                                    precise float _31969 = _31956 * _31964;
                                    precise float _31970 = _31969 + _31968;
                                    precise float _31971 = _31959 * _31964;
                                    precise float _31972 = _31971 + _30350;
                                    precise float _31973 = _31840 * _31967;
                                    precise float _31974 = _31973 + _30332;
                                    precise float _31975 = _31840 * _31970;
                                    precise float _31976 = _31975 + _30334;
                                    precise float _31977 = _31840 * _31972;
                                    precise float _31978 = _31977 + _30330;
                                    precise float _31980 = _31974 * _31974;
                                    precise float _31981 = _31976 * _31976;
                                    precise float _31982 = _31981 + _31980;
                                    precise float _31983 = _31978 * _31978;
                                    precise float _31984 = _31983 + _31982;
                                    float _31985 = rsqrt(_31984);
                                    precise float _31987 = _31985 * _31976;
                                    precise float _31989 = _31985 * _31974;
                                    precise float _31991 = _31985 * _31978;
                                    _31993 = asuint(_31985);
                                    _31994 = 2053u | _31550;
                                    _31995 = asuint(_31987);
                                    _31996 = asuint(_31989);
                                    _31997 = asuint(_31991);
                                }
                                _63466 = asuint(_31855);
                                _63467 = _31994;
                                _63469 = _31993;
                                _63470 = (uint(_31603) >> 6u) & 1u;
                                _63471 = _31316;
                                _63472 = asuint(asfloat(heap_ByteAddressBuffer(_31590).Load<uint>((min(((_31614 < _31599) ? 1500u : _31614), 2147483584u) >> 2u) * 4 + 0)));
                                _63473 = asuint(_31859);
                                _63474 = asuint(_31857);
                                _63475 = _31995;
                                _63476 = _31996;
                                _63477 = _31997;
                            }
                            else
                            {
                                _63466 = _31549;
                                _63467 = _31550;
                                _63469 = _31553;
                                _63470 = 0u;
                                _63471 = 0u;
                                _63472 = 0u;
                                _63473 = _31340;
                                _63474 = _31338;
                                _63475 = _30335;
                                _63476 = _30333;
                                _63477 = _30331;
                            }
                            _32009 = _63466;
                            _32010 = _63467;
                            _32011 = 0u;
                            _32012 = _63469;
                            _32013 = _63470;
                            _32014 = _63471;
                            _32015 = _63472;
                            _32016 = _63473;
                            _32017 = _63474;
                            _32018 = _63475;
                            _32019 = _63476;
                            _32020 = _63477;
                        }
                        else
                        {
                            _32009 = _31549;
                            _32010 = _31550;
                            _32011 = _31551;
                            _32012 = _31553;
                            _32013 = _31578;
                            _32014 = _31554;
                            _32015 = _31577;
                            _32016 = _31340;
                            _32017 = _31338;
                            _32018 = _30335;
                            _32019 = _30333;
                            _32020 = _30331;
                        }
                        uint _32070;
                        uint _32071;
                        uint _32072;
                        uint _32073;
                        uint _32074;
                        uint _32075;
                        uint _32076;
                        uint _32077;
                        uint _32078;
                        uint _32079;
                        uint _32080;
                        uint _32081;
                        if (_31581)
                        {
                            _32070 = _32009;
                            _32071 = _32010;
                            _32072 = _32011;
                            _32073 = _31362;
                            _32074 = _32013;
                            _32075 = _32014;
                            _32076 = _32015;
                            _32077 = _32016;
                            _32078 = _32017;
                            _32079 = _32018;
                            _32080 = _32019;
                            _32081 = _32020;
                        }
                        else
                        {
                            precise float _32021 = 255.0f * _31361;
                            uint _32022 = 16u | _32010;
                            uint _32023 = uint(_32021);
                            uint _32025 = 127u & _32023;
                            uint _32027 = (_32023 & 128u) | _31579;
                            bool _32028 = 0u != _32027;
                            precise float _32030 = 255.0f * asfloat(_32012);
                            uint _32038 = _32028 ? (((_32028 ? uint(asfloat(_32028 ? asuint(_32030) : _32027)) : _32027) >> 6u) & 1u) : 0u;
                            uint _63454;
                            uint _63455;
                            uint _63456;
                            uint _63457;
                            uint _63458;
                            uint _63459;
                            uint _63460;
                            uint _63461;
                            uint _63462;
                            uint _63463;
                            uint _63464;
                            uint _63465;
                            if (_31580)
                            {
                                precise float _32040 = asfloat(_32017) - _30332;
                                precise float _32042 = asfloat(_32009) - _30334;
                                precise float _32044 = asfloat(_32016) - _30330;
                                float _32045 = asfloat(_31580 ? _31316 : 0u);
                                precise float _32046 = _32040 * _32045;
                                precise float _32047 = _32046 + _30332;
                                precise float _32048 = _32042 * _32045;
                                precise float _32049 = _32048 + _30334;
                                precise float _32050 = _32044 * _32045;
                                precise float _32051 = _32050 + _30330;
                                precise float _32052 = _32047 * _32047;
                                precise float _32053 = _32049 * _32049;
                                precise float _32054 = _32053 + _32052;
                                precise float _32055 = _32051 * _32051;
                                precise float _32056 = _32055 + _32054;
                                float _32058 = rsqrt(_32056);
                                precise float _32059 = _32049 * _32058;
                                precise float _32061 = _32047 * _32058;
                                precise float _32063 = _32051 * _32058;
                                _63454 = asuint(_32059);
                                _63455 = _32022;
                                _63456 = _31367;
                                _63457 = asuint(_32056);
                                _63458 = _32038;
                                _63459 = _31316;
                                _63460 = _32025;
                                _63461 = asuint(_32063);
                                _63462 = asuint(_32061);
                                _63463 = _30335;
                                _63464 = _30333;
                                _63465 = _30331;
                            }
                            else
                            {
                                _63454 = _32009;
                                _63455 = _32022;
                                _63456 = _31367;
                                _63457 = _31362;
                                _63458 = _32038;
                                _63459 = 0u;
                                _63460 = _32025;
                                _63461 = _32016;
                                _63462 = _32017;
                                _63463 = _30335;
                                _63464 = _30333;
                                _63465 = _30331;
                            }
                            _32070 = _63454;
                            _32071 = _63455;
                            _32072 = _63456;
                            _32073 = _63457;
                            _32074 = _63458;
                            _32075 = _63459;
                            _32076 = _63460;
                            _32077 = _63461;
                            _32078 = _63462;
                            _32079 = _63463;
                            _32080 = _63464;
                            _32081 = _63465;
                        }
                        uint _63440;
                        uint _63442;
                        uint _63444;
                        uint _63446;
                        uint _63448;
                        uint _63450;
                        uint _63452;
                        if ((0u != _32074) ? (!(0u != ((_32071 & 1024u) | _31579))) : true)
                        {
                            _63440 = _32071;
                            _63442 = _32073;
                            _63444 = _32072;
                            _63446 = _32076;
                            _63448 = _32079;
                            _63450 = _32080;
                            _63452 = _32081;
                        }
                        else
                        {
                            float _32089 = asfloat(_32080);
                            precise float _32090 = asfloat(_32078) - _32089;
                            float _32092 = asfloat(_32079);
                            precise float _32093 = asfloat(_32070) - _32092;
                            float _32095 = asfloat(_32081);
                            precise float _32096 = asfloat(_32077) - _32095;
                            float _32097 = asfloat(_32075);
                            precise float _32098 = _32090 * _32097;
                            precise float _32099 = _32098 + _32089;
                            precise float _32100 = _32093 * _32097;
                            precise float _32101 = _32100 + _32092;
                            precise float _32102 = _32096 * _32097;
                            precise float _32103 = _32102 + _32095;
                            precise float _32104 = _32099 * _32099;
                            precise float _32105 = _32101 * _32101;
                            precise float _32106 = _32105 + _32104;
                            precise float _32107 = _32103 * _32103;
                            precise float _32108 = _32107 + _32106;
                            float _32109 = rsqrt(_32108);
                            precise float _32110 = _32101 * _32109;
                            precise float _32112 = _32099 * _32109;
                            precise float _32114 = _32103 * _32109;
                            _63440 = _32071;
                            _63442 = _32073;
                            _63444 = _32072;
                            _63446 = _32076;
                            _63448 = asuint(_32110);
                            _63450 = asuint(_32112);
                            _63452 = asuint(_32114);
                        }
                        _63441 = _63440;
                        _63443 = _63442;
                        _63445 = _63444;
                        _63447 = _63446;
                        _63449 = _63448;
                        _63451 = _63450;
                        _63453 = _63452;
                    }
                    _32123 = _63441;
                    _32124 = _63443;
                    _32125 = _63445;
                    _32126 = _63447;
                    _32127 = _63449;
                    _32128 = _63451;
                    _32129 = _63453;
                }
                else
                {
                    _32123 = _30985;
                    _32124 = asuint(_31296);
                    _32125 = _30856;
                    _32126 = 0u;
                    _32127 = _30335;
                    _32128 = _30333;
                    _32129 = _30331;
                }
                precise float _32130 = _30632.x - _30634;
                precise float _32131 = _30639 * _32130;
                precise float _32132 = _32131 + _30634;
                uint _32165;
                if (_30652)
                {
                    uint _32138 = asuint(asfloat(table_lists.Load<uint>((_29681 >> 2u) * 4 + 0)));
                    bool _32140 = (_32138 >> 31u) != 0u;
                    uint _32144 = min((_32140 ? HEAP_VIEW_SLOT : _32138), NULL_SLOT);
                    uint _32148 = min(((_32140 ? (_32138 << 4u) : 0u) + 192u), 2147483584u) >> 2u;
                    float2 _32155 = asfloat(uint2(heap_ByteAddressBuffer(_32144).Load<uint>(_32148 * 4 + 0), heap_ByteAddressBuffer(_32144).Load<uint>((_32148 + 1u) * 4 + 0)));
                    float _32157 = _32155.y;
                    precise float _32158 = _32155.x - _32157;
                    precise float _32159 = _30639 * _32158;
                    precise float _32160 = _32159 + _32157;
                    precise float _32161 = _32160 - _32132;
                    precise float _32162 = _30651 * _32161;
                    precise float _32163 = _32162 + _32132;
                    _32165 = asuint(_32163);
                }
                else
                {
                    _32165 = asuint(_32132);
                }
                precise float _32166 = _30933 * _30332;
                float _32167 = asfloat(_32125);
                precise float _32169 = _30929 * _30334;
                precise float _32170 = _32169 + _32166;
                precise float _32171 = _30942 * _30330;
                precise float _32172 = _32171 + _32170;
                uint _44319;
                uint _44320;
                uint _44321;
                uint _44322;
                uint _44323;
                uint _44324;
                uint _44325;
                uint _44326;
                uint _44327;
                bool _62072;
                bool _64878;
                if (countbits(WaveActiveBallot((0.0f == _32167) ? (!(0.0f >= _32172)) : true).x) != 0u)
                {
                    precise float _32189 = _31341 * asfloat(_32128);
                    bool _32191 = 0.0f < _32167;
                    precise float _32193 = _31343 * asfloat(_32127);
                    precise float _32194 = _32193 + _32189;
                    precise float _32196 = 0.5f * _30268;
                    precise float _32198 = _31344 * asfloat(_32129);
                    precise float _32199 = _32198 + _32194;
                    precise float _32200 = 0.004999999888241291046142578125f * _32196;
                    precise float _32201 = _32200 + 0.0f;
                    precise float _32203 = _32199 * _32199;
                    uint _32207 = asuint(heap_Texture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((_272 >> 2u) * 4 + 0))), NULL_SLOT)).Load(int3(uint2(_99, _143), 0u)).y);
                    precise float _32208 = (-0.0f) - _32203;
                    precise float _32209 = _32208 * _32203;
                    precise float _32210 = _32209 + 1.0f;
                    uint _32216 = asuint(asfloat(table_lists.Load<uint>((_30863 >> 2u) * 4 + 0)));
                    bool _32218 = (_32216 >> 31u) != 0u;
                    uint _32222 = min((_32218 ? HEAP_VIEW_SLOT : _32216), NULL_SLOT);
                    uint _32226 = min(((_32218 ? (_32216 << 4u) : 0u) + 256u), 2147483584u) >> 2u;
                    float2 _32233 = asfloat(uint2(heap_ByteAddressBuffer(_32222).Load<uint>(_32226 * 4 + 0), heap_ByteAddressBuffer(_32222).Load<uint>((_32226 + 1u) * 4 + 0)));
                    float _32234 = _32233.x;
                    uint _32236 = 7u & _32207;
                    bool _32238 = 5u != _32236;
                    bool _32242 = 1u == (3u & _32207);
                    float _32243 = asfloat((_32191 && ((0u == (3104u & _32123)) && _32238)) ? 1000593162u : 981668463u);
                    precise float _32244 = _30758 * _32243;
                    precise float _32245 = _32244 + _32243;
                    uint _32246 = _32242 ? 0u : asuint(_32201);
                    precise float _32247 = clamp(_32210, 0.0f, 1.0f) * _32245;
                    uint _32248 = asuint(_32247);
                    float _32256 = (((_32248 | _32246) & 2147483647u) == 0u) ? asfloat(_32248 & _32246) : max(_32247, asfloat(_32246));
                    uint _32257 = _30652 ? 16u : 32u;
                    precise float _32258 = _30334 * _32256;
                    precise float _32259 = _32258 + _30270;
                    uint _32260 = asuint(_32259);
                    precise float _32261 = _30332 * _32256;
                    precise float _32262 = _32261 + _30272;
                    uint _32263 = asuint(_32262);
                    precise float _32264 = _30330 * _32256;
                    precise float _32265 = _32264 + _30294;
                    uint _32266 = asuint(_32265);
                    uint _32371;
                    if (_32234 <= _30268)
                    {
                        uint _32272 = asuint(asfloat(table_lists.Load<uint>((_30100 >> 2u) * 4 + 0)));
                        uint _32273 = min(_32272, NULL_SLOT);
                        uint _32282 = asuint(asfloat(view_shifts.Load<uint>((min((min(_32272, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                        uint _32283 = 1532u + _32282;
                        uint _32292 = 1536u + _32282;
                        uint _32301 = 1520u + _32282;
                        precise float _32314 = 0.3333333432674407958984375f * float(asuint(asfloat(heap_ByteAddressBuffer(_32273).Load<uint>((min(((_32292 < _32282) ? 1536u : _32292), 2147483584u) >> 2u) * 4 + 0))) + _143);
                        precise float _32315 = 0.3333333432674407958984375f * float(asuint(asfloat(heap_ByteAddressBuffer(_32273).Load<uint>((min(((_32283 < _32282) ? 1532u : _32283), 2147483584u) >> 2u) * 4 + 0))) + _99);
                        float _32316 = frac(_32314);
                        float _32318 = (_32316 >= 1.0f) ? 0.999999940395355224609375f : _32316;
                        precise float _32319 = (-0.0f) - _32314;
                        precise float _32321 = (-0.0f) - _32318;
                        float _32323 = frac(_32315);
                        float _32325 = (_32323 >= 1.0f) ? 0.999999940395355224609375f : _32323;
                        precise float _32326 = (-0.0f) - _32315;
                        precise float _32328 = 3.0f * ((_32314 >= _32319) ? _32318 : _32321);
                        precise float _32329 = (-0.0f) - _32325;
                        precise float _32331 = 3.0f * _32328;
                        precise float _32332 = 3.0f * ((_32315 >= _32326) ? _32325 : _32329);
                        precise float _32333 = _32332 + _32331;
                        uint _32335 = asuint(asfloat(heap_ByteAddressBuffer(_32273).Load<uint>((min(((_32301 < _32282) ? 1520u : _32301), 2147483584u) >> 2u) * 4 + 0))) + uint(int(_32333));
                        uint _32340 = uint((954437177ull * uint64_t(_32335)) >> 32ull) >> 1u;
                        uint _32343 = _32335 - ((_32340 << 3u) + _32340);
                        bool _32344 = 0u != _32343;
                        precise float _32359 = 0.100000001490116119384765625f * asfloat(_32344 ? asuint(float((_32344 ? ((407331666u >> ((_32344 ? (28u & (_32344 ? ((_32343 << 2u) + 28u) : 1063675494u)) : 1063675494u) & 31u)) & 15u) : 1063675494u) & 255u)) : 1063675494u);
                        precise float _32362 = _32233.y - _32234;
                        precise float _32363 = _30268 - _32234;
                        precise float _32364 = 1.0f / _32362;
                        precise float _32365 = _32363 * _32364;
                        _32371 = ((asfloat(_32344 ? asuint(_32359) : 1063675494u) > clamp(_32365, 0.0f, 1.0f)) ? 0u : 128u) | _32257;
                    }
                    else
                    {
                        _32371 = _32257;
                    }
                    bool _32372 = 0.0f > _32172;
                    uint _32517;
                    uint _32518;
                    uint _32519;
                    if (_32191 ? (_32238 ? (!_32372) : true) : true)
                    {
                        _32517 = _32260;
                        _32518 = _32263;
                        _32519 = _32266;
                    }
                    else
                    {
                        uint _32445;
                        if (0u == _32236)
                        {
                            uint _32385 = asuint(asfloat(table_lists.Load<uint>((min((((_205 + 608u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                            uint _32386 = min(_32385, NULL_SLOT);
                            uint _32395 = asuint(asfloat(view_shifts.Load<uint>((min((min(_32385, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                            uint _32397 = (((uint(_30826) << 8u) | uint(_30825)) * 48u) + 12u;
                            uint _32398 = _32397 + _32395;
                            uint _32415 = asuint(asfloat(table_lists.Load<uint>((min((((_205 + 96u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                            uint _32416 = min(_32415, NULL_SLOT);
                            uint _32425 = asuint(asfloat(view_shifts.Load<uint>((min((min(_32415, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                            uint _32428 = ((asuint(asfloat(heap_ByteAddressBuffer(_32386).Load<uint>((min(((_32398 < _32395) ? _32397 : _32398), 2147483584u) >> 2u) * 4 + 0))) >> 16u) * 32u) + 24u;
                            uint _32429 = _32428 + _32425;
                            _32445 = (_32191 && (_32238 && (_32372 && (1u == (1u & (asuint(asfloat(heap_ByteAddressBuffer(_32416).Load<uint>((min(((_32429 < _32425) ? _32428 : _32429), 2147483584u) >> 2u) * 4 + 0))) >> 20u)))))) ? 4294967295u : 0u;
                        }
                        else
                        {
                            _32445 = 0u;
                        }
                        uint _63437;
                        uint _63438;
                        uint _63439;
                        if (4294967295u == _32445)
                        {
                            _63437 = _32260;
                            _63438 = _32263;
                            _63439 = _32266;
                        }
                        else
                        {
                            uint _32504;
                            if (0u != _32126)
                            {
                                uint _32457 = asuint(asfloat(table_lists.Load<uint>((min((((_205 + 640u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                                uint _32458 = min(_32457, NULL_SLOT);
                                uint _32467 = asuint(asfloat(view_shifts.Load<uint>((min((min(_32457, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                                precise float _32468 = 1.0f - _32167;
                                uint _32470 = _32126 * 48u;
                                uint _32471 = _32470 + 36u;
                                uint _32472 = _32471 + _32467;
                                uint _32480 = _32470 + 40u;
                                uint _32481 = _32480 + _32467;
                                float _32488 = asfloat(heap_ByteAddressBuffer(_32458).Load<uint>((min(((_32481 < _32467) ? _32480 : _32481), 2147483584u) >> 2u) * 4 + 0));
                                uint _32489 = _32470 + 44u;
                                uint _32490 = _32489 + _32467;
                                precise float _32498 = asfloat(heap_ByteAddressBuffer(_32458).Load<uint>((min(((_32472 < _32467) ? _32471 : _32472), 2147483584u) >> 2u) * 4 + 0)) * log2(_32468);
                                precise float _32499 = asfloat(heap_ByteAddressBuffer(_32458).Load<uint>((min(((_32490 < _32467) ? _32489 : _32490), 2147483584u) >> 2u) * 4 + 0)) - _32488;
                                precise float _32501 = exp2(_32498) * _32499;
                                precise float _32502 = _32501 + _32488;
                                _32504 = asuint(_32502);
                            }
                            else
                            {
                                _32504 = _32242 ? 1022739087u : 1036831949u;
                            }
                            precise float _32505 = (-0.0f) - _30334;
                            float _32506 = asfloat(_32504);
                            precise float _32507 = _32505 * _32506;
                            precise float _32508 = _32507 + _30270;
                            precise float _32510 = (-0.0f) - _30332;
                            precise float _32511 = _32510 * _32506;
                            precise float _32512 = _32511 + _30272;
                            precise float _32514 = _30350 * _32506;
                            precise float _32515 = _32514 + _30294;
                            _63437 = asuint(_32508);
                            _63438 = asuint(_32512);
                            _63439 = asuint(_32515);
                        }
                        _32517 = _63437;
                        _32518 = _63438;
                        _32519 = _63439;
                    }
                    uint _32520 = _212 & 65535u;
                    uint64_t _32525 = (uint64_t(_211) | (uint64_t(_32520) << 32ull)) >> 8ull;
                    uint _32526 = uint(_32525);
                    uint4 _32529 = WaveActiveBallot(true);
                    precise float _32532 = (-140.0f) + _30268;
                    float _32533 = asfloat(_30336 ? asuint(_30396) : 0u);
                    precise float _32534 = _29703 + _32533;
                    uint _32535 = asuint(_32534);
                    uint _32536 = WaveReadLaneAt(_32526, firstbitlow(_32529.x));
                    precise float _32537 = 0.01666666753590106964111328125f * _32532;
                    float _32538 = clamp(_32537, 0.0f, 1.0f);
                    float _32539 = abs(_32172);
                    uint _32541 = asuint(_32539);
                    float _32554 = (((981668463u | _32535) & 2147483647u) == 0u) ? asfloat(981668463u & _32535) : max(0.001000000047497451305389404296875f, _32534);
                    uint64_t _32556 = uint64_t(_32536) << 8ull;
                    precise float _32560 = (-2.0f) * _32538;
                    precise float _32561 = _32560 + 3.0f;
                    uint _32562 = uint(_32556) | 48u;
                    precise float _32563 = 1.0f / ((((1036831949u | _32541) & 2147483647u) == 0u) ? asfloat(1036831949u & _32541) : max(0.100000001490116119384765625f, _32539));
                    uint _32568 = min(((_32562 >> 16u) | ((uint(_32556 >> 32ull) & 255u) << 16u)), 2097151u);
                    uint _32571 = min((_32568 << 3u), 2147483584u) >> 2u;
                    float2 _32578 = asfloat(uint2(0u, 0u));
                    uint _32581 = asuint(_32578.x);
                    uint _32591 = min((_213 + _32581), NULL_SLOT);
                    uint _32600 = 1u;
                    precise float _32601 = _32538 * _32561;
                    precise float _32602 = _32538 * _32601;
                    precise float _32603 = 0.20000000298023223876953125f * _32563;
                    precise float _32604 = _32603 + _32533;
                    uint _32611 = countbits((WaveGetLaneIndex() >= 32u) ? 4294967295u : ((1u << (WaveGetLaneIndex() & 31u)) - 1u));
                    precise float _32612 = _32602 * (-5.0f);
                    precise float _32613 = _32612 + 8.5f;
                    precise float _32614 = _32604 + _32613;
                    bool _32615 = int(_32600) > int(0u);
                    precise float _32616 = _32554 + _32614;
                    uint4 _32617 = WaveActiveBallot(_32615);
                    uint _32618 = _32617.x;
                    uint _36078;
                    uint _36079;
                    uint _36080;
                    uint _36081;
                    uint _36082;
                    uint _36083;
                    uint _36084;
                    uint _36085;
                    bool _62074;
                    bool _64865;
                    if (_32615)
                    {
                        // site 6 (console E 0xc4a0, X 0xd398): the walk is a host ray query of scene0; the root load before
                        // it (header +48) is the constant 1. The header comment says what each value is.
                        {
                            float3 rq_origin = float3(asfloat(_32517), asfloat(_32518), asfloat(_32519));
                            float3 rq_direction = float3(_30929, _30933, _30942);
                            float rq_tmin = max(_32554, 0.0f);
                            float rq_tmax = asfloat(1166016512u);
                            bool rq_hit = false;
                            float rq_t = 0.0f;
                            float2 rq_bary = 0.0f.xx;
                            bool rq_front = false;
                            uint rq_count = 0u;
                            if ((rq_tmin < rq_tmax) && !isnan(_32554) && !any(isnan(rq_origin)) && !any(isnan(rq_direction)))
                            {
                                RayQuery<RAY_FLAG_ACCEPT_FIRST_HIT_AND_END_SEARCH | RAY_FLAG_SKIP_PROCEDURAL_PRIMITIVES> rq;
                                RayDesc rq_ray = { rq_origin, rq_tmin, rq_direction, rq_tmax };
                                rq.TraceRayInline(scene0, RAY_FLAG_ACCEPT_FIRST_HIT_AND_END_SEARCH | RAY_FLAG_SKIP_PROCEDURAL_PRIMITIVES, 0xE5u, rq_ray);
                                while (rq.Proceed())
                                {
                                    // the walk's stop (console 0xd2b4): the lane leaves where 65535u > its count of passes fails
                                    if (!(65535u > rq_count))
                                    {
                                        rq.Abort();
                                        break;
                                    }
                                    rq_count = rq_count + 1u;
                                    // a non-opaque candidate: the body decides; its commit ends the walk (accept-first)
                                    if ((rq.CandidateType() == CANDIDATE_NON_OPAQUE_TRIANGLE) && site6_commits(rq.CandidateTriangleRayT(),
                                        rq.CandidateInstanceID(), rq.CandidateInstanceContributionToHitGroupIndex(), rq.CandidateGeometryIndex(), _205, _30933, _32518, _30942, _32519, _30929, _32517, _64))
                                    {
                                        rq.CommitNonOpaqueTriangleHit();
                                        break;
                                    }
                                }
                                if (rq.CommittedStatus() == COMMITTED_TRIANGLE_HIT)
                                {
                                    rq_hit = true;
                                    rq_t = rq.CommittedRayT();
                                    rq_bary = rq.CommittedTriangleBarycentrics();
                                    rq_front = rq.CommittedTriangleFrontFace();
                                    rt_contribution = rq.CommittedInstanceContributionToHitGroupIndex();
                                    rt_geometry = rq.CommittedGeometryIndex();
                                    rt_primitive = rq.CommittedPrimitiveIndex();
                                }
                            }
                            _36078 = rq_hit ? asuint(rq_bary.y) : 0u; // v10 BaryJ
                            _36079 = rq_hit ? asuint(rq_bary.x) : 0u; // v11 BaryI
                            _36080 = rq_hit ? (rq_front ? 254u : 255u) : 0u; // v15 HitKind
                            _36081 = rq_count; // v27 count
                            _36082 = rq_hit ? 1u : 0u; // v28 Hit
                            _36083 = rq_hit ? 1u : 0u; // v29 Instance
                            _36084 = rq_hit ? asuint(rq_t) : 1166016512u; // v31 CommittedTOrEntry
                            _36085 = _32124; // the walk's scratch: its value at E
                            _64865 = _64862; // as at a walk left normally
                            _62074 = true; // as at a walk left normally
                        }
                    }
                    else
                    {
                        _36078 = 0u;
                        _36079 = 0u;
                        _36080 = 0u;
                        _36081 = 0u;
                        _36082 = 0u;
                        _36083 = 0u;
                        _36084 = 1166016512u;
                        _36085 = _32124;
                        _64865 = _64862;
                        _62074 = true;
                    }
                    uint _62987;
                    uint _62991;
                    uint _62995;
                    uint _62999;
                    uint _63003;
                    uint _63007;
                    uint _63011;
                    uint _63015;
                    uint _63019;
                    bool _64877;
                    bool _64933;
                    if (_62074)
                    {
                        uint _39823;
                        uint _39824;
                        uint _39825;
                        uint _39826;
                        uint _39827;
                        uint _39828;
                        uint _39829;
                        uint _39830;
                        uint _39831;
                        uint _39832;
                        uint _39833;
                        uint _39834;
                        uint _39835;
                        bool _62090;
                        bool _64871;
                        if (0u != _36082)
                        {
                            uint _36088 = _211 & 4294967040u;
                            uint _36089 = _32520 & 255u;
                            uint64_t _36091 = uint64_t(_36083 >> 3u) << 6ull;
                            uint _36092 = uint(_36091);
                            uint _36095 = _36092 + _36088;
                            uint _36101 = 52u | _36095;
                            uint _36104 = (((_36089 + uint(_36091 >> 32ull)) + uint(_36095 < _36092)) & 255u) << 16u;
                            uint _36106 = min(((_36101 >> 16u) | _36104), 2097151u);
                            uint _36109 = min((_36106 << 3u), 2147483584u) >> 2u;
                            float2 _36116 = asfloat(uint2(0u, 0u));
                            uint _36119 = asuint(_36116.x);
                            uint _36129 = min((_213 + _36119), NULL_SLOT);
                            uint _36136 = rt_contribution;
                            uint _36232;
                            if (!(0u != _36083))
                            {
                                _36232 = 0u;
                            }
                            else
                            {
                                uint _36141 = 60u | _36095;
                                uint _36144 = min(((_36141 >> 16u) | _36104), 2097151u);
                                uint _36147 = min((_36144 << 3u), 2147483584u) >> 2u;
                                float2 _36154 = asfloat(uint2(0u, 0u));
                                uint _36157 = asuint(_36154.x);
                                uint _36167 = min((_213 + _36157), NULL_SLOT);
                                uint _36174 = 0u;
                                uint64_t _36179 = uint64_t(_36082 >> 3u) << 6ull;
                                uint64_t _36184 = uint64_t(asuint(asfloat(_36174))) << 8ull;
                                uint _36185 = uint(_36184);
                                uint _36188 = _36185 + uint(_36179);
                                uint _36193 = 48u | _36188;
                                uint _36198 = min(((_36193 >> 16u) | ((((uint(_36184 >> 32ull) + uint(_36179 >> 32ull)) + uint(_36188 < _36185)) & 255u) << 16u)), 2097151u);
                                uint _36201 = min((_36198 << 3u), 2147483584u) >> 2u;
                                float2 _36208 = asfloat(uint2(0u, 0u));
                                uint _36211 = asuint(_36208.x);
                                uint _36221 = min((_213 + _36211), NULL_SLOT);
                                _36232 = asuint(asfloat((rt_geometry << 8u))) >> 8u;
                            }
                            bool _36233 = 254u != _36080;
                            float _36234 = asfloat(_36084);
                            bool _36235 = 0.4000000059604644775390625f > _36234;
                            uint _36236 = _36232 + (16383u & asuint(asfloat(_36136)));
                            uint _63168;
                            uint _63171;
                            uint _63174;
                            uint _63177;
                            uint _63180;
                            uint _63183;
                            uint _63186;
                            uint _63189;
                            uint _63192;
                            uint _63195;
                            uint _63198;
                            uint _63201;
                            uint _63204;
                            bool _64870;
                            bool _64939;
                            if (_36233 ? (!_36235) : true)
                            {
                                _63168 = _36078;
                                _63171 = _36079;
                                _63174 = _36084;
                                _63177 = _36080;
                                _63180 = _36081;
                                _63183 = _36082;
                                _63186 = _36083;
                                _63189 = _36236;
                                _63192 = _36084;
                                _63195 = _36085;
                                _63198 = _29670;
                                _63201 = _29671;
                                _63204 = _29672;
                                _64870 = _64865;
                                _64939 = true;
                            }
                            else
                            {
                                uint _36242 = min((((_205 + 256u) >> 5u) << 2u), 2147483584u);
                                uint _36247 = asuint(asfloat(table_lists.Load<uint>((_36242 >> 2u) * 4 + 0)));
                                uint _36248 = min(_36247, NULL_SLOT);
                                uint _36257 = asuint(asfloat(view_shifts.Load<uint>((min((min(_36247, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                                uint _36258 = _36236 * 116u;
                                uint _36259 = _36258 + _36257;
                                uint _63167;
                                uint _63170;
                                uint _63173;
                                uint _63176;
                                uint _63179;
                                uint _63182;
                                uint _63185;
                                uint _63188;
                                uint _63191;
                                uint _63194;
                                uint _63197;
                                uint _63200;
                                uint _63203;
                                bool _64869;
                                bool _64938;
                                if (1u == (1u & (asuint(asfloat(heap_ByteAddressBuffer(_36248).Load<uint>((min(((_36259 < _36257) ? _36258 : _36259), 2147483584u) >> 2u) * 4 + 0))) >> 13u)))
                                {
                                    bool _36271 = _36233 && _36235;
                                    uint4 _36272 = WaveActiveBallot(_36271);
                                    uint _36275 = WaveReadLaneAt(_32526, firstbitlow(_36272.x));
                                    precise float _36276 = 0.001000000047497451305389404296875f + _36234;
                                    uint64_t _36278 = uint64_t(_36275) << 8ull;
                                    precise float _36283 = _30942 * _36276;
                                    precise float _36284 = _36283 + asfloat(_32519);
                                    uint _36285 = uint(_36278) | 48u;
                                    precise float _36287 = _30933 * _36276;
                                    precise float _36288 = _36287 + asfloat(_32518);
                                    uint _36293 = min(((_36285 >> 16u) | ((uint(_36278 >> 32ull) & 255u) << 16u)), 2097151u);
                                    uint _36296 = min((_36293 << 3u), 2147483584u) >> 2u;
                                    float2 _36303 = asfloat(uint2(0u, 0u));
                                    uint _36306 = asuint(_36303.x);
                                    uint _36316 = min((_213 + _36306), NULL_SLOT);
                                    uint _36325 = 1u;
                                    precise float _36327 = _30929 * _36276;
                                    precise float _36328 = _36327 + asfloat(_32517);
                                    bool _36329 = int(_36325) > int(0u);
                                    uint4 _36332 = WaveActiveBallot(_36233 && (_36235 && _36329));
                                    uint _36333 = _36332.x;
                                    uint _39800;
                                    uint _39801;
                                    uint _39802;
                                    uint _39803;
                                    uint _39804;
                                    uint _39805;
                                    uint _39806;
                                    uint _39807;
                                    uint _39808;
                                    uint _39809;
                                    uint _39810;
                                    bool _62092;
                                    bool _64868;
                                    if (_36329)
                                    {
                                        // site 7 (console E 0xd588, X 0xe450): the walk is a host ray query of scene0; the root load before
                                        // it (header +48) is the constant 1. The header comment says what each value is.
                                        {
                                            float3 rq_origin = float3(_36328, _36288, _36284);
                                            float3 rq_direction = float3(_30929, _30933, _30942);
                                            float rq_tmin = max(_32554, 0.0f);
                                            float rq_tmax = asfloat(1166016512u);
                                            bool rq_hit = false;
                                            float rq_t = 0.0f;
                                            float2 rq_bary = 0.0f.xx;
                                            bool rq_front = false;
                                            uint rq_count = 0u;
                                            if ((rq_tmin < rq_tmax) && !isnan(_32554) && !any(isnan(rq_origin)) && !any(isnan(rq_direction)))
                                            {
                                                RayQuery<RAY_FLAG_ACCEPT_FIRST_HIT_AND_END_SEARCH | RAY_FLAG_SKIP_PROCEDURAL_PRIMITIVES> rq;
                                                RayDesc rq_ray = { rq_origin, rq_tmin, rq_direction, rq_tmax };
                                                rq.TraceRayInline(scene0, RAY_FLAG_ACCEPT_FIRST_HIT_AND_END_SEARCH | RAY_FLAG_SKIP_PROCEDURAL_PRIMITIVES, 0xE5u, rq_ray);
                                                while (rq.Proceed())
                                                {
                                                    // the walk's stop (console 0xe37c): the lane leaves where 65535u > its count of passes fails
                                                    if (!(65535u > rq_count))
                                                    {
                                                        rq.Abort();
                                                        break;
                                                    }
                                                    rq_count = rq_count + 1u;
                                                    // a non-opaque candidate: the body decides; its commit ends the walk (accept-first)
                                                    if ((rq.CandidateType() == CANDIDATE_NON_OPAQUE_TRIANGLE) && site7_commits(rq.CandidateTriangleRayT(),
                                                        rq.CandidateInstanceID(), rq.CandidateInstanceContributionToHitGroupIndex(), rq.CandidateGeometryIndex(), _36242, _30933, _36288, _30942, _36284, _30929, _36328, _205, _64))
                                                    {
                                                        rq.CommitNonOpaqueTriangleHit();
                                                        break;
                                                    }
                                                }
                                                if (rq.CommittedStatus() == COMMITTED_TRIANGLE_HIT)
                                                {
                                                    rq_hit = true;
                                                    rq_t = rq.CommittedRayT();
                                                    rq_bary = rq.CommittedTriangleBarycentrics();
                                                    rq_front = rq.CommittedTriangleFrontFace();
                                                    rt_contribution = rq.CommittedInstanceContributionToHitGroupIndex();
                                                    rt_geometry = rq.CommittedGeometryIndex();
                                                    rt_primitive = rq.CommittedPrimitiveIndex();
                                                }
                                            }
                                            _39800 = rq_hit ? asuint(rq_bary.y) : _36078; // v10 BaryJ
                                            _39801 = rq_hit ? asuint(rq_bary.x) : _36079; // v11 BaryI
                                            _39802 = rq_hit ? (rq_front ? 254u : 255u) : _36080; // v15 HitKind
                                            _39803 = rq_count; // v27 count
                                            _39804 = rq_hit ? 1u : 0u; // v28 Hit
                                            _39805 = rq_hit ? 1u : 0u; // v29 Instance
                                            _39806 = rq_hit ? asuint(rq_t) : 1166016512u; // v33 CommittedTOrEntry
                                            _39807 = _36085; // the walk's scratch: its value at E
                                            _39808 = _29670; // the walk's scratch: its value at E
                                            _39809 = _29671; // the walk's scratch: its value at E
                                            _39810 = _29672; // the walk's scratch: its value at E
                                            _64868 = _64865; // as at a walk left normally
                                            _62092 = true; // as at a walk left normally
                                        }
                                    }
                                    else
                                    {
                                        _39800 = _36078;
                                        _39801 = _36079;
                                        _39802 = _36080;
                                        _39803 = 0u;
                                        _39804 = 0u;
                                        _39805 = 0u;
                                        _39806 = 1166016512u;
                                        _39807 = _36085;
                                        _39808 = _29670;
                                        _39809 = _29671;
                                        _39810 = _29672;
                                        _64868 = _64865;
                                        _62092 = true;
                                    }
                                    uint _63166;
                                    uint _63169;
                                    uint _63172;
                                    uint _63175;
                                    uint _63178;
                                    uint _63181;
                                    uint _63184;
                                    uint _63187;
                                    uint _63190;
                                    uint _63193;
                                    uint _63196;
                                    uint _63199;
                                    uint _63202;
                                    bool _64937;
                                    if (_62092)
                                    {
                                        _63166 = _39800;
                                        _63169 = _39801;
                                        _63172 = 3296329728u;
                                        _63175 = _39802;
                                        _63178 = _39803;
                                        _63181 = _39804;
                                        _63184 = _39805;
                                        _63187 = _36236;
                                        _63190 = _39806;
                                        _63193 = _39807;
                                        _63196 = _39808;
                                        _63199 = _39809;
                                        _63202 = _39810;
                                        _64937 = true;
                                    }
                                    else
                                    {
                                        _63166 = _917;
                                        _63169 = _917;
                                        _63172 = _917;
                                        _63175 = _917;
                                        _63178 = _917;
                                        _63181 = _917;
                                        _63184 = _917;
                                        _63187 = _917;
                                        _63190 = _917;
                                        _63193 = _917;
                                        _63196 = _917;
                                        _63199 = _917;
                                        _63202 = _917;
                                        _64937 = false;
                                    }
                                    _63167 = _63166;
                                    _63170 = _63169;
                                    _63173 = _63172;
                                    _63176 = _63175;
                                    _63179 = _63178;
                                    _63182 = _63181;
                                    _63185 = _63184;
                                    _63188 = _63187;
                                    _63191 = _63190;
                                    _63194 = _63193;
                                    _63197 = _63196;
                                    _63200 = _63199;
                                    _63203 = _63202;
                                    _64869 = _64868;
                                    _64938 = _64937;
                                }
                                else
                                {
                                    _63167 = _36078;
                                    _63170 = _36079;
                                    _63173 = _36084;
                                    _63176 = _36080;
                                    _63179 = _36081;
                                    _63182 = _36082;
                                    _63185 = _36083;
                                    _63188 = _36236;
                                    _63191 = _36084;
                                    _63194 = _36085;
                                    _63197 = _29670;
                                    _63200 = _29671;
                                    _63203 = _29672;
                                    _64869 = _64865;
                                    _64938 = true;
                                }
                                _63168 = _63167;
                                _63171 = _63170;
                                _63174 = _63173;
                                _63177 = _63176;
                                _63180 = _63179;
                                _63183 = _63182;
                                _63186 = _63185;
                                _63189 = _63188;
                                _63192 = _63191;
                                _63195 = _63194;
                                _63198 = _63197;
                                _63201 = _63200;
                                _63204 = _63203;
                                _64870 = _64869;
                                _64939 = _64938;
                            }
                            _39823 = _63168;
                            _39824 = _63171;
                            _39825 = _63174;
                            _39826 = _63177;
                            _39827 = _63180;
                            _39828 = _63183;
                            _39829 = _63186;
                            _39830 = _63189;
                            _39831 = _63192;
                            _39832 = _63195;
                            _39833 = _63198;
                            _39834 = _63201;
                            _39835 = _63204;
                            _64871 = _64870;
                            _62090 = _64939;
                        }
                        else
                        {
                            _39823 = _36078;
                            _39824 = _36079;
                            _39825 = 3296329728u;
                            _39826 = _36080;
                            _39827 = _36081;
                            _39828 = _36082;
                            _39829 = _36083;
                            _39830 = 0u;
                            _39831 = _36084;
                            _39832 = _36085;
                            _39833 = _29670;
                            _39834 = _29671;
                            _39835 = _29672;
                            _64871 = _64865;
                            _62090 = true;
                        }
                        uint _62986;
                        uint _62990;
                        uint _62994;
                        uint _62998;
                        uint _63002;
                        uint _63006;
                        uint _63010;
                        uint _63014;
                        uint _63018;
                        bool _64876;
                        bool _64932;
                        if (_62090)
                        {
                            uint _43426;
                            uint _43427;
                            uint _43428;
                            uint _43429;
                            uint _43430;
                            uint _43431;
                            uint _43432;
                            uint _43433;
                            uint _43434;
                            uint _43435;
                            uint _43436;
                            bool _62102;
                            bool _64875;
                            if (0u == _39828)
                            {
                                uint _39837 = _210 & 65535u;
                                uint64_t _39842 = (uint64_t(_206) | (uint64_t(_39837) << 32ull)) >> 8ull;
                                uint _39843 = uint(_39842);
                                uint _39845 = uint(_39842 >> 32ull);
                                uint4 _39846 = WaveActiveBallot(true);
                                uint _39849 = 516u | _32371;
                                uint _39850 = WaveReadLaneAt(_39843, firstbitlow(_39846.x));
                                uint64_t _39852 = uint64_t(_39850) << 8ull;
                                uint _39856 = uint(_39852) | 48u;
                                uint _39861 = min(((_39856 >> 16u) | ((uint(_39852 >> 32ull) & 255u) << 16u)), 2097151u);
                                uint _39864 = min((_39861 << 3u), 2147483584u) >> 2u;
                                float2 _39871 = asfloat(uint2(0u, 0u));
                                uint _39874 = asuint(_39871.x);
                                uint _39884 = min((_213 + _39874), NULL_SLOT);
                                uint _39893 = 1u;
                                bool _39894 = int(_39893) > int(0u);
                                uint4 _39895 = WaveActiveBallot(_39894);
                                uint _39896 = _39895.x;
                                uint _63029;
                                uint _63031;
                                uint _63033;
                                uint _63035;
                                uint _63037;
                                uint _63039;
                                uint _63041;
                                uint _63043;
                                uint _63045;
                                uint _63047;
                                uint _63049;
                                bool _64874;
                                bool _64943;
                                if (_39894)
                                {
                                    // site 8 (console E 0xe540, X 0xf490): the walk is a host ray query of scene1; the root load before
                                    // it (header +48) is the constant 1. The header comment says what each value is.
                                    {
                                        float3 rq_origin = float3(asfloat(_32517), asfloat(_32518), asfloat(_32519));
                                        float3 rq_direction = float3(_30929, _30933, _30942);
                                        float rq_tmin = max(_32616, 0.0f);
                                        float rq_tmax = asfloat(1166016512u);
                                        bool rq_hit = false;
                                        float rq_t = 0.0f;
                                        float2 rq_bary = 0.0f.xx;
                                        bool rq_front = false;
                                        uint rq_count = 0u;
                                        if ((rq_tmin < rq_tmax) && !isnan(_32616) && !any(isnan(rq_origin)) && !any(isnan(rq_direction)))
                                        {
                                            RayQuery<RAY_FLAG_ACCEPT_FIRST_HIT_AND_END_SEARCH | RAY_FLAG_SKIP_PROCEDURAL_PRIMITIVES> rq;
                                            RayDesc rq_ray = { rq_origin, rq_tmin, rq_direction, rq_tmax };
                                            rq.TraceRayInline(scene1, _39849, 0xA0u, rq_ray);
                                            while (rq.Proceed())
                                            {
                                                // the walk's stop (console 0xf3bc): the lane leaves where 65535u > its count of passes fails
                                                if (!(65535u > rq_count))
                                                {
                                                    rq.Abort();
                                                    break;
                                                }
                                                rq_count = rq_count + 1u;
                                                // a non-opaque candidate: the body decides; its commit ends the walk (accept-first)
                                                if ((rq.CandidateType() == CANDIDATE_NON_OPAQUE_TRIANGLE) && site8_commits(rq.CandidateTriangleRayT(),
                                                    rq.CandidateInstanceID(), rq.CandidateInstanceContributionToHitGroupIndex(), rq.CandidateGeometryIndex(), _205, _30933, _32518, _30942, _32519, _30929, _32517, _64))
                                                {
                                                    rq.CommitNonOpaqueTriangleHit();
                                                    break;
                                                }
                                            }
                                            if (rq.CommittedStatus() == COMMITTED_TRIANGLE_HIT)
                                            {
                                                rq_hit = true;
                                                rq_t = rq.CommittedRayT();
                                                rq_bary = rq.CommittedTriangleBarycentrics();
                                                rq_front = rq.CommittedTriangleFrontFace();
                                                rt_contribution = rq.CommittedInstanceContributionToHitGroupIndex();
                                                rt_geometry = rq.CommittedGeometryIndex();
                                                rt_primitive = rq.CommittedPrimitiveIndex();
                                            }
                                        }
                                        _63029 = rq_hit ? asuint(rq_bary.y) : _39823; // v10 BaryJ
                                        _63031 = rq_hit ? asuint(rq_bary.x) : _39824; // v11 BaryI
                                        _63033 = rq_hit ? (rq_front ? 254u : 255u) : _39826; // v15 HitKind
                                        _63035 = rq_count; // v27 count
                                        _63037 = rq_hit ? 1u : 0u; // v28 Hit
                                        _63039 = rq_hit ? 1u : 0u; // v29 Instance
                                        _63041 = rq_hit ? asuint(rq_t) : 1166016512u; // v31 CommittedTOrEntry
                                        _63043 = _39843; // the walk's scratch: its value at E
                                        _63045 = _39845; // the walk's scratch: its value at E
                                        _63047 = _39833; // the walk's scratch: its value at E
                                        _63049 = _39834; // the walk's scratch: its value at E
                                        _64874 = _64871; // as at a walk left normally
                                        _64943 = true; // as at a walk left normally
                                    }
                                }
                                else
                                {
                                    _63029 = _39823;
                                    _63031 = _39824;
                                    _63033 = _39826;
                                    _63035 = 0u;
                                    _63037 = 0u;
                                    _63039 = 0u;
                                    _63041 = 1166016512u;
                                    _63043 = _39843;
                                    _63045 = _39845;
                                    _63047 = _39833;
                                    _63049 = _39834;
                                    _64874 = _64871;
                                    _64943 = true;
                                }
                                _43426 = _63029;
                                _43427 = _63031;
                                _43428 = _63033;
                                _43429 = _63035;
                                _43430 = _63037;
                                _43431 = _63039;
                                _43432 = _63041;
                                _43433 = _63043;
                                _43434 = _63045;
                                _43435 = _63047;
                                _43436 = _63049;
                                _64875 = _64874;
                                _62102 = _64943;
                            }
                            else
                            {
                                _43426 = _39823;
                                _43427 = _39824;
                                _43428 = _39826;
                                _43429 = _39827;
                                _43430 = _39828;
                                _43431 = _39829;
                                _43432 = _39831;
                                _43433 = _32526;
                                _43434 = uint(_32525 >> 32ull);
                                _43435 = _39833;
                                _43436 = _39834;
                                _64875 = _64871;
                                _62102 = true;
                            }
                            uint _62985;
                            uint _62989;
                            uint _62993;
                            uint _62997;
                            uint _63001;
                            uint _63005;
                            uint _63009;
                            uint _63013;
                            uint _63017;
                            bool _64931;
                            if (_62102)
                            {
                                bool _43438 = 65534u < _43429;
                                bool _43441 = 0u != _43430;
                                bool _43443 = 0u != (_43441 ? ((4u > (4u & _43430)) ? 1u : 2u) : 0u);
                                uint _43720;
                                uint _43721;
                                uint _43722;
                                uint _43723;
                                uint _43724;
                                uint _43725;
                                if (_43438 ? false : (!_43443))
                                {
                                    _43720 = _39825;
                                    _43721 = 0u;
                                    _43722 = 0u;
                                    _43723 = 0u;
                                    _43724 = _39830;
                                    _43725 = 0u;
                                }
                                else
                                {
                                    uint64_t _43451 = (uint64_t(_43433) | (uint64_t(_43434) << 32ull)) << 8ull;
                                    uint64_t _43456 = uint64_t(_43431 >> 3u) << 6ull;
                                    uint _43457 = uint(_43456);
                                    uint _43461 = _43457 + uint(_43451);
                                    bool _43462 = _43461 < _43457;
                                    bool _43468 = 0u != _43431;
                                    uint _43469 = 52u | _43461;
                                    uint _43472 = (((uint(_43456 >> 32ull) + (255u & uint(_43451 >> 32ull))) + uint(_43438 ? _43462 : (_43443 && _43462))) & 255u) << 16u;
                                    uint _43474 = min(((_43469 >> 16u) | _43472), 2097151u);
                                    uint _43477 = min((_43474 << 3u), 2147483584u) >> 2u;
                                    float2 _43484 = asfloat(uint2(0u, 0u));
                                    uint _43487 = asuint(_43484.x);
                                    uint _43497 = min((_213 + _43487), NULL_SLOT);
                                    uint _43504 = rt_contribution;
                                    bool _43509 = _43441 ? (!_43468) : true;
                                    bool _43511 = _43438 ? _43509 : (_43443 ? _43509 : true);
                                    uint _43607;
                                    if (_43511)
                                    {
                                        _43607 = 0u;
                                    }
                                    else
                                    {
                                        uint _43512 = 60u | _43461;
                                        uint _43516 = min(((_43512 >> 16u) | _43472), 2097151u);
                                        uint _43519 = min((_43516 << 3u), 2147483584u) >> 2u;
                                        float2 _43526 = asfloat(uint2(0u, 0u));
                                        uint _43529 = asuint(_43526.x);
                                        uint _43539 = min((_213 + _43529), NULL_SLOT);
                                        uint _43546 = 0u;
                                        uint64_t _43550 = uint64_t(_43430 >> 3u) << 6ull;
                                        uint64_t _43555 = uint64_t(asuint(asfloat(_43546))) << 8ull;
                                        uint _43556 = uint(_43555);
                                        uint _43559 = _43556 + uint(_43550);
                                        bool _43562 = _43441 && (_43468 && (_43559 < _43556));
                                        uint _43568 = 48u | _43559;
                                        uint _43573 = min(((_43568 >> 16u) | ((((uint(_43555 >> 32ull) + uint(_43550 >> 32ull)) + uint(_43438 ? _43562 : (_43443 && _43562))) & 255u) << 16u)), 2097151u);
                                        uint _43576 = min((_43573 << 3u), 2147483584u) >> 2u;
                                        float2 _43583 = asfloat(uint2(0u, 0u));
                                        uint _43586 = asuint(_43583.x);
                                        uint _43596 = min((_213 + _43586), NULL_SLOT);
                                        _43607 = asuint(asfloat((rt_geometry << 8u))) >> 8u;
                                    }
                                    uint _43608 = _43607 + (16383u & asuint(asfloat(_43504)));
                                    uint _63022;
                                    uint _63023;
                                    uint _63025;
                                    uint _63026;
                                    uint _63027;
                                    if (_43511)
                                    {
                                        _63022 = _43432;
                                        _63023 = _43426;
                                        _63025 = 4294967295u;
                                        _63026 = _43608;
                                        _63027 = _43427;
                                    }
                                    else
                                    {
                                        uint _43609 = 60u | _43461;
                                        uint _43610 = 7u & _43430;
                                        uint _43614 = min(((_43609 >> 16u) | _43472), 2097151u);
                                        uint _43617 = min((_43614 << 3u), 2147483584u) >> 2u;
                                        float2 _43624 = asfloat(uint2(0u, 0u));
                                        uint _43627 = asuint(_43624.x);
                                        uint _43637 = min((_213 + _43627), NULL_SLOT);
                                        uint _43644 = 0u;
                                        uint64_t _43651 = uint64_t(_43430 >> 3u) << 6ull;
                                        bool _43656 = _43441 && (_43468 && (2u > _43610));
                                        uint _43659 = (_43438 ? _43656 : (_43443 && _43656)) ? ((_43610 << 2u) + 52u) : 52u;
                                        uint _43660 = _43659 + uint(_43651);
                                        bool _43663 = _43441 && (_43468 && (_43660 < _43659));
                                        uint64_t _43669 = uint64_t(asuint(asfloat(_43644))) << 8ull;
                                        uint _43673 = _43660 + uint(_43669);
                                        bool _43676 = _43441 && (_43468 && (_43673 < _43660));
                                        uint _43686 = min(((_43673 >> 16u) | (((((uint(_43651 >> 32ull) + uint(_43438 ? _43663 : (_43443 && _43663))) + uint(_43669 >> 32ull)) + uint(_43438 ? _43676 : (_43443 && _43676))) & 255u) << 16u)), 2097151u);
                                        uint _43689 = min((_43686 << 3u), 2147483584u) >> 2u;
                                        float2 _43696 = asfloat(uint2(0u, 0u));
                                        uint _43699 = asuint(_43696.x);
                                        uint _43709 = min((_213 + _43699), NULL_SLOT);
                                        _63022 = _43432;
                                        _63023 = _43426;
                                        _63025 = asuint(asfloat(rt_primitive));
                                        _63026 = _43608;
                                        _63027 = _43427;
                                    }
                                    _43720 = _63022;
                                    _43721 = _63023;
                                    _43722 = 4294967295u;
                                    _43723 = _63025;
                                    _43724 = _63026;
                                    _43725 = _63027;
                                }
                                uint _62984;
                                uint _62988;
                                uint _62992;
                                uint _62996;
                                uint _63000;
                                uint _63004;
                                uint _63008;
                                uint _63012;
                                uint _63016;
                                if (4294967295u == _43722)
                                {
                                    uint _43730 = min((((_205 + 256u) >> 5u) << 2u), 2147483584u);
                                    uint _43735 = asuint(asfloat(table_lists.Load<uint>((_43730 >> 2u) * 4 + 0)));
                                    uint _43736 = min(_43735, NULL_SLOT);
                                    uint _43745 = asuint(asfloat(view_shifts.Load<uint>((min((min(_43735, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                                    uint _43750 = asuint(asfloat(table_lists.Load<uint>((_30100 >> 2u) * 4 + 0)));
                                    uint _43751 = min(_43750, NULL_SLOT);
                                    uint _43760 = asuint(asfloat(view_shifts.Load<uint>((min((min(_43750, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                                    uint _43761 = _43724 * 116u;
                                    uint _43762 = _43761 + 8u;
                                    uint _43763 = _43762 + _43745;
                                    uint _43772 = _43761 + _43745;
                                    uint _43781 = 1808u + _43760;
                                    uint _44311;
                                    if (asuint(asfloat(heap_ByteAddressBuffer(_43751).Load<uint>((min(((_43781 < _43760) ? 1808u : _43781), 2147483584u) >> 2u) * 4 + 0))) == asuint(asfloat(heap_ByteAddressBuffer(_43736).Load<uint>((min(((_43763 < _43745) ? _43762 : _43763), 2147483584u) >> 2u) * 4 + 0))))
                                    {
                                        uint _43795 = asuint(asfloat(table_lists.Load<uint>((_43730 >> 2u) * 4 + 0)));
                                        uint _43796 = min(_43795, NULL_SLOT);
                                        uint _43805 = asuint(asfloat(view_shifts.Load<uint>((min((min(_43795, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                                        uint _43806 = _43761 + 4u;
                                        uint _43807 = _43806 + _43805;
                                        uint _63021;
                                        if (0u == (8u & asuint(asfloat(heap_ByteAddressBuffer(_43796).Load<uint>((min(((_43807 < _43805) ? _43806 : _43807), 2147483584u) >> 2u) * 4 + 0)))))
                                        {
                                            uint _43822 = asuint(asfloat(table_lists.Load<uint>((_43730 >> 2u) * 4 + 0)));
                                            uint _43823 = min(_43822, NULL_SLOT);
                                            uint _43832 = asuint(asfloat(view_shifts.Load<uint>((min((min(_43822, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                                            uint _43833 = _43761 + 20u;
                                            uint _43834 = _43833 + _43832;
                                            uint _43842 = asuint(asfloat(heap_ByteAddressBuffer(_43823).Load<uint>((min(((_43834 < _43832) ? _43833 : _43834), 2147483584u) >> 2u) * 4 + 0)));
                                            bool _43843 = 0u == _43842;
                                            uint _43909;
                                            uint _43910;
                                            uint _43911;
                                            uint _43912;
                                            if (_43843)
                                            {
                                                uint _43848 = asuint(asfloat(table_lists.Load<uint>((_43730 >> 2u) * 4 + 0)));
                                                uint _43849 = min(_43848, NULL_SLOT);
                                                uint _43858 = asuint(asfloat(view_shifts.Load<uint>((min((min(_43848, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                                                uint _43859 = _43761 + 88u;
                                                uint _43860 = _43859 + _43858;
                                                uint _43868 = asuint(asfloat(heap_ByteAddressBuffer(_43849).Load<uint>((min(((_43860 < _43858) ? _43859 : _43860), 2147483584u) >> 2u) * 4 + 0)));
                                                uint _43870 = _43868 >> 9u;
                                                uint _43872 = _43868 >> 18u;
                                                float _43884 = exp2(float(int((_43868 >> 27u) - 24u)));
                                                precise float _43889 = float(510u & _43870) * _43884;
                                                precise float _43890 = float(510u & _43868) * _43884;
                                                precise float _43892 = float(510u & _43872) * _43884;
                                                uint _43893 = (1u == (1u & _43872)) ? 3212836864u : 1065353216u;
                                                precise float _43895 = asfloat((1u == (1u & _43870)) ? 3212836864u : 1065353216u) * _43889;
                                                precise float _43897 = asfloat((1u == (1u & _43868)) ? 3212836864u : 1065353216u) * _43890;
                                                precise float _43900 = asfloat(_43893) * _43892;
                                                precise float _43901 = _43895 * _43895;
                                                precise float _43902 = _43897 * _43897;
                                                precise float _43903 = _43902 + _43901;
                                                precise float _43904 = _43900 * _43900;
                                                precise float _43905 = _43904 + _43903;
                                                _43909 = asuint(_43897);
                                                _43910 = asuint(clamp(sqrt(_43905), 0.0f, 1.0f));
                                                _43911 = _43893;
                                                _43912 = asuint(_43890);
                                            }
                                            else
                                            {
                                                _43909 = _43721;
                                                _43910 = 1065353216u;
                                                _43911 = _43842;
                                                _43912 = _43723;
                                            }
                                            uint _63020;
                                            if (_43843)
                                            {
                                                _63020 = _43910;
                                            }
                                            else
                                            {
                                                uint _43917 = asuint(asfloat(table_lists.Load<uint>((_43730 >> 2u) * 4 + 0)));
                                                uint _43918 = min(_43917, NULL_SLOT);
                                                uint _43927 = asuint(asfloat(view_shifts.Load<uint>((min((min(_43917, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                                                float _43928 = asfloat(_43725);
                                                precise float _43929 = 1.0f - _43928;
                                                float _43930 = asfloat(_43909);
                                                precise float _43931 = _43929 - _43930;
                                                uint _43932 = _43761 + 12u;
                                                uint _43933 = _43932 + _43927;
                                                uint _43942 = _43761 + 24u;
                                                uint _43943 = _43942 + _43927;
                                                uint _43951 = asuint(asfloat(heap_ByteAddressBuffer(_43918).Load<uint>((min(((_43943 < _43927) ? _43942 : _43943), 2147483584u) >> 2u) * 4 + 0)));
                                                uint _43952 = asuint(asfloat(heap_ByteAddressBuffer(_43918).Load<uint>((min(((_43933 < _43927) ? _43932 : _43933), 2147483584u) >> 2u) * 4 + 0))) << 5u;
                                                bool _43953 = int(0u) > int(_43951);
                                                uint _44102;
                                                uint _44103;
                                                uint _44104;
                                                uint _44105;
                                                uint _44106;
                                                if (_43953)
                                                {
                                                    uint _43955 = min((_43952 >> 5u), TITLE_LIMIT);
                                                    uint _43956 = min(_43955, NULL_SLOT);
                                                    uint _43960 = min((min(_43955, 2097151u) << 2u), 2147483584u);
                                                    uint _43967 = min(asuint(asfloat(view_shifts.Load<uint>((_43960 >> 2u) * 4 + 0))), 2147483584u) >> 2u;
                                                    float2 _43974 = asfloat(uint2(heap_ByteAddressBuffer(NonUniformResourceIndex(_43956)).Load<uint>(_43967 * 4 + 0), heap_ByteAddressBuffer(NonUniformResourceIndex(_43956)).Load<uint>((_43967 + 1u) * 4 + 0)));
                                                    uint _43981 = ((asuint(_43974.x) << 4u) & 2097136u) | 12u;
                                                    uint _43983 = (_43912 << 2u) + _43981;
                                                    uint _43988 = asuint(asfloat(view_shifts.Load<uint>((_43960 >> 2u) * 4 + 0)));
                                                    uint _43989 = _43983 + _43988;
                                                    uint _43997 = asuint(asfloat(heap_ByteAddressBuffer(NonUniformResourceIndex(_43956)).Load<uint>((min(((_43989 < _43988) ? _43983 : _43989), 2147483584u) >> 2u) * 4 + 0)));
                                                    uint _44004 = asuint(asfloat(view_shifts.Load<uint>((_43960 >> 2u) * 4 + 0)));
                                                    uint _44005 = 12u + (32752u & (_43997 >> 17u));
                                                    uint _44006 = _44005 + _44004;
                                                    uint _44010 = min(((_44006 < _44004) ? _44005 : _44006), 2147483584u) >> 2u;
                                                    float2 _44017 = asfloat(uint2(heap_ByteAddressBuffer(NonUniformResourceIndex(_43956)).Load<uint>(_44010 * 4 + 0), heap_ByteAddressBuffer(NonUniformResourceIndex(_43956)).Load<uint>((_44010 + 1u) * 4 + 0)));
                                                    uint _44030 = (_43981 + (asuint(_43974.y) << 2u)) + ((((asuint(_44017.x) << 2u) & 65536u) | (65535u & asuint(_44017.y))) << 1u);
                                                    uint _44032 = _44030 + (254u & (_43997 << 1u));
                                                    uint _44033 = 2147483644u & _44032;
                                                    uint _44038 = asuint(asfloat(view_shifts.Load<uint>((_43960 >> 2u) * 4 + 0)));
                                                    uint _44039 = _44033 + _44038;
                                                    uint _44047 = asuint(asfloat(heap_ByteAddressBuffer(NonUniformResourceIndex(_43956)).Load<uint>((min(((_44039 < _44038) ? _44033 : _44039), 2147483584u) >> 2u) * 4 + 0)));
                                                    uint _44054 = _44030 + (254u & (_43997 >> 6u));
                                                    uint _44057 = 2147483644u & _44054;
                                                    uint _44062 = asuint(asfloat(view_shifts.Load<uint>((_43960 >> 2u) * 4 + 0)));
                                                    uint _44063 = _44057 + _44062;
                                                    uint _44071 = asuint(asfloat(heap_ByteAddressBuffer(NonUniformResourceIndex(_43956)).Load<uint>((min(((_44063 < _44062) ? _44057 : _44063), 2147483584u) >> 2u) * 4 + 0)));
                                                    uint _44078 = _44030 + (254u & (_43997 >> 13u));
                                                    uint _44080 = 2147483644u & _44078;
                                                    uint _44086 = asuint(asfloat(view_shifts.Load<uint>((_43960 >> 2u) * 4 + 0)));
                                                    uint _44087 = _44080 + _44086;
                                                    uint _44095 = asuint(asfloat(heap_ByteAddressBuffer(NonUniformResourceIndex(_43956)).Load<uint>((min(((_44087 < _44086) ? _44080 : _44087), 2147483584u) >> 2u) * 4 + 0)));
                                                    uint _44097 = _44095 >> 16u;
                                                    uint _44099 = 1u & (_44078 >> 1u);
                                                    _44102 = _44099;
                                                    _44103 = (1u == (1u & (_44032 >> 1u))) ? (_44047 >> 16u) : (65535u & _44047);
                                                    _44104 = _44097;
                                                    _44105 = (1u == _44099) ? _44097 : (65535u & _44095);
                                                    _44106 = (1u == (1u & (_44054 >> 1u))) ? (_44071 >> 16u) : (65535u & _44071);
                                                }
                                                else
                                                {
                                                    _44102 = _43952;
                                                    _44103 = _43912;
                                                    _44104 = _43951;
                                                    _44105 = 0u;
                                                    _44106 = _43430;
                                                }
                                                uint _44130;
                                                uint _44131;
                                                uint _44132;
                                                if (_43953)
                                                {
                                                    _44130 = _44103;
                                                    _44131 = _44105;
                                                    _44132 = _44106;
                                                }
                                                else
                                                {
                                                    uint _44110 = (2147483647u & _44104) + ((_44103 << 1u) + _44103);
                                                    uint _44113 = min(min((_44102 >> 5u), TITLE_LIMIT), NULL_SLOT);
                                                    _44130 = asuint(heap_Buffer_float4(NonUniformResourceIndex(_44113)).Load(min(_44110, 134217727u)).x);
                                                    _44131 = asuint(heap_Buffer_float4(NonUniformResourceIndex(_44113)).Load(min((2u + _44110), 134217727u)).x);
                                                    _44132 = asuint(heap_Buffer_float4(NonUniformResourceIndex(_44113)).Load(min((1u + _44110), 134217727u)).x);
                                                }
                                                uint _44137 = asuint(asfloat(table_lists.Load<uint>((_43730 >> 2u) * 4 + 0)));
                                                uint _44138 = min(_44137, NULL_SLOT);
                                                uint _44147 = asuint(asfloat(view_shifts.Load<uint>((min((min(_44137, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                                                uint _44149 = _43761 + 28u;
                                                uint _44150 = _44149 + _44147;
                                                uint _44154 = min(((_44150 < _44147) ? _44149 : _44150), 2147483584u) >> 2u;
                                                float2 _44161 = asfloat(uint2(heap_ByteAddressBuffer(_44138).Load<uint>(_44154 * 4 + 0), heap_ByteAddressBuffer(_44138).Load<uint>((_44154 + 1u) * 4 + 0)));
                                                uint _44163 = asuint(_44161.x);
                                                uint _44165 = asuint(_44161.y);
                                                uint _44171 = min(min(((_43911 << 5u) >> 5u), TITLE_LIMIT), NULL_SLOT);
                                                uint _44177 = asuint(heap_Buffer_float4(NonUniformResourceIndex(_44171)).Load(min((1u + ((_44130 + _44163) * _44165)), 134217727u)).x);
                                                uint _44180 = _44177 >> 9u;
                                                uint _44181 = _44177 >> 18u;
                                                float _44193 = exp2(float(int((_44177 >> 27u) - 24u)));
                                                precise float _44200 = _44193 * float(510u & _44177);
                                                precise float _44201 = _44193 * float(510u & _44180);
                                                precise float _44203 = _44193 * float(510u & _44181);
                                                precise float _44205 = _44200 * asfloat((1u == (1u & _44177)) ? 3212836864u : 1065353216u);
                                                precise float _44207 = asfloat((1u == (1u & _44180)) ? 3212836864u : 1065353216u) * _44201;
                                                precise float _44210 = asfloat((1u == (1u & _44181)) ? 3212836864u : 1065353216u) * _44203;
                                                precise float _44211 = _43931 * _44205;
                                                precise float _44212 = _44211 + 0.0f;
                                                precise float _44213 = _43931 * _44207;
                                                precise float _44214 = _44213 + 0.0f;
                                                precise float _44215 = _43931 * _44210;
                                                precise float _44216 = _44215 + 0.0f;
                                                uint _44220 = asuint(heap_Buffer_float4(NonUniformResourceIndex(_44171)).Load(min((1u + ((_44132 + _44163) * _44165)), 134217727u)).x);
                                                uint _44223 = _44220 >> 18u;
                                                uint _44224 = _44220 >> 9u;
                                                float _44236 = exp2(float(int((_44220 >> 27u) - 24u)));
                                                precise float _44243 = _44236 * float(510u & _44220);
                                                precise float _44244 = _44236 * float(510u & _44224);
                                                precise float _44245 = _44236 * float(510u & _44223);
                                                precise float _44249 = _44243 * asfloat((1u == (1u & _44220)) ? 3212836864u : 1065353216u);
                                                precise float _44251 = asfloat((1u == (1u & _44224)) ? 3212836864u : 1065353216u) * _44244;
                                                precise float _44253 = asfloat((1u == (1u & _44223)) ? 3212836864u : 1065353216u) * _44245;
                                                precise float _44254 = _43928 * _44249;
                                                precise float _44255 = _44254 + _44212;
                                                precise float _44256 = _43928 * _44251;
                                                precise float _44257 = _44256 + _44214;
                                                precise float _44258 = _43928 * _44253;
                                                precise float _44259 = _44258 + _44216;
                                                uint _44263 = asuint(heap_Buffer_float4(NonUniformResourceIndex(_44171)).Load(min((1u + ((_44131 + _44163) * _44165)), 134217727u)).x);
                                                uint _44265 = _44263 >> 9u;
                                                uint _44267 = _44263 >> 18u;
                                                float _44279 = exp2(float(int((_44263 >> 27u) - 24u)));
                                                precise float _44284 = _44279 * float(510u & _44265);
                                                precise float _44285 = _44279 * float(510u & _44263);
                                                precise float _44286 = _44279 * float(510u & _44267);
                                                precise float _44288 = asfloat((1u == (1u & _44265)) ? 3212836864u : 1065353216u) * _44284;
                                                precise float _44291 = _44285 * asfloat((1u == (1u & _44263)) ? 3212836864u : 1065353216u);
                                                precise float _44292 = _43930 * _44288;
                                                precise float _44293 = _44292 + _44257;
                                                precise float _44295 = asfloat((1u == (1u & _44267)) ? 3212836864u : 1065353216u) * _44286;
                                                precise float _44296 = _43930 * _44291;
                                                precise float _44297 = _44296 + _44255;
                                                precise float _44298 = 20.0f * _44293;
                                                precise float _44299 = _43930 * _44295;
                                                precise float _44300 = _44299 + _44259;
                                                precise float _44301 = 20.0f * _44297;
                                                precise float _44302 = _44298 * _44298;
                                                precise float _44303 = 20.0f * _44300;
                                                precise float _44304 = _44301 * _44301;
                                                precise float _44305 = _44304 + _44302;
                                                precise float _44306 = _44303 * _44303;
                                                precise float _44307 = _44306 + _44305;
                                                _63020 = asuint(clamp(sqrt(_44307), 0.0f, 1.0f));
                                            }
                                            _63021 = _63020;
                                        }
                                        else
                                        {
                                            _63021 = 1065353216u;
                                        }
                                        _44311 = _63021;
                                    }
                                    else
                                    {
                                        _44311 = 0u;
                                    }
                                    bool _44313 = 3u == (23u & asuint(asfloat(heap_ByteAddressBuffer(_43736).Load<uint>((min(((_43772 < _43745) ? _43761 : _43772), 2147483584u) >> 2u) * 4 + 0))));
                                    _62984 = _43426;
                                    _62988 = _43427;
                                    _62992 = _43720;
                                    _62996 = _43428;
                                    _63000 = 0u;
                                    _63004 = uint(_44313);
                                    _63008 = _44313 ? 0u : _44311;
                                    _63012 = _43435;
                                    _63016 = _43436;
                                }
                                else
                                {
                                    _62984 = _43426;
                                    _62988 = _43427;
                                    _62992 = _43720;
                                    _62996 = _43428;
                                    _63000 = 1065353216u;
                                    _63004 = 0u;
                                    _63008 = 0u;
                                    _63012 = _43435;
                                    _63016 = _43436;
                                }
                                _62985 = _62984;
                                _62989 = _62988;
                                _62993 = _62992;
                                _62997 = _62996;
                                _63001 = _63000;
                                _63005 = _63004;
                                _63009 = _63008;
                                _63013 = _63012;
                                _63017 = _63016;
                                _64931 = true;
                            }
                            else
                            {
                                _62985 = _917;
                                _62989 = _917;
                                _62993 = _917;
                                _62997 = _917;
                                _63001 = _917;
                                _63005 = _917;
                                _63009 = _917;
                                _63013 = _917;
                                _63017 = _917;
                                _64931 = false;
                            }
                            _62986 = _62985;
                            _62990 = _62989;
                            _62994 = _62993;
                            _62998 = _62997;
                            _63002 = _63001;
                            _63006 = _63005;
                            _63010 = _63009;
                            _63014 = _63013;
                            _63018 = _63017;
                            _64876 = _64875;
                            _64932 = _64931;
                        }
                        else
                        {
                            _62986 = _917;
                            _62990 = _917;
                            _62994 = _917;
                            _62998 = _917;
                            _63002 = _917;
                            _63006 = _917;
                            _63010 = _917;
                            _63014 = _917;
                            _63018 = _917;
                            _64876 = _64871;
                            _64932 = false;
                        }
                        _62987 = _62986;
                        _62991 = _62990;
                        _62995 = _62994;
                        _62999 = _62998;
                        _63003 = _63002;
                        _63007 = _63006;
                        _63011 = _63010;
                        _63015 = _63014;
                        _63019 = _63018;
                        _64877 = _64876;
                        _64933 = _64932;
                    }
                    else
                    {
                        _62987 = _917;
                        _62991 = _917;
                        _62995 = _917;
                        _62999 = _917;
                        _63003 = _917;
                        _63007 = _917;
                        _63011 = _917;
                        _63015 = _917;
                        _63019 = _917;
                        _64877 = _64865;
                        _64933 = false;
                    }
                    _44319 = _62987;
                    _44320 = _62991;
                    _44321 = _62995;
                    _44322 = _62999;
                    _44323 = _63003;
                    _44324 = _63007;
                    _44325 = _63011;
                    _44326 = _63015;
                    _44327 = _63019;
                    _64878 = _64877;
                    _62072 = _64933;
                }
                else
                {
                    _44319 = 0u;
                    _44320 = 0u;
                    _44321 = 0u;
                    _44322 = 0u;
                    _44323 = 0u;
                    _44324 = 0u;
                    _44325 = 0u;
                    _44326 = _29670;
                    _44327 = _29671;
                    _64878 = _64862;
                    _62072 = true;
                }
                bool _64896;
                if (_62072)
                {
                    float _44328 = asfloat(_32165);
                    precise float _44329 = 0.15915493667125701904296875f * _44328;
                    bool _44330 = 0u != _44324;
                    precise float _44332 = (-0.0f) - trunc(_44329);
                    precise float _44333 = _44328 * 0.15915493667125701904296875f;
                    precise float _44334 = _44333 + _44332;
                    uint4 _44335 = WaveActiveBallot(_44330);
                    uint _44339 = uint(countbits(_44335.x) != 0u);
                    bool _44340 = _44339 != 0u;
                    precise float _44342 = _44334 - round(_44334);
                    float _44344 = (_44334 == 0.0f) ? _44334 : _44342;
                    precise float _44345 = _44344 * 6.283185482025146484375f;
                    float _44347 = abs(_44344);
                    precise float _44354 = 1.0f / ((_44347 == 0.25f) ? 0.0f : cos(_44345));
                    precise float _44355 = ((_44347 == 0.5f) ? 0.0f : sin(_44345)) * _44354;
                    float _44356 = asfloat(_44321);
                    precise float _44357 = _44356 * _44355;
                    uint _44358 = asuint(_44357);
                    uint _44395;
                    if (!(asfloat(_44325) > ((((1028443341u | _44358) & 2147483647u) == 0u) ? asfloat(1028443341u & _44358) : max(0.0500000007450580596923828125f, _44357))))
                    {
                        uint _44373 = asuint(asfloat(table_lists.Load<uint>((_29681 >> 2u) * 4 + 0)));
                        bool _44375 = (_44373 >> 31u) != 0u;
                        uint _44379 = min((_44375 ? HEAP_VIEW_SLOT : _44373), NULL_SLOT);
                        bool _44391 = asuint(asfloat(uint2(_917, heap_ByteAddressBuffer(_44379).Load<uint>(((min(((_44375 ? (_44373 << 4u) : 0u) + 208u), 2147483584u) >> 2u) + 1u) * 4 + 0))).y) != 0u;
                        _44395 = ((_44339 == 0u) ? ((0u != _30060) || _44391) : _44391) ? 4294967295u : 0u;
                    }
                    else
                    {
                        _44395 = 4294967295u;
                    }
                    uint4 _44396 = WaveActiveBallot(true);
                    bool _44399 = 4294967295u == _44395;
                    uint _44400 = WaveReadLaneAt(_44323, firstbitlow(_44396.x));
                    uint _44401 = uint(_44399);
                    float _44403 = asfloat(_44323);
                    uint4 _44406 = WaveActiveBallot(!(asfloat(_44400) == _44403));
                    bool _44411 = ((countbits(_44406.x) != 0u) ? 0u : 1u) == 0u;
                    bool _44412 = !_44411;
                    uint _58401;
                    bool _62112;
                    bool _64895;
                    if (_201 ? (_44340 || _44412) : (_44340 || (_44399 ? _44412 : true)))
                    {
                        _58401 = _44401;
                        _64895 = _64878;
                        _62112 = true;
                    }
                    else
                    {
                        float4 _44425 = heap_Texture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((_30064 >> 2u) * 4 + 0))), NULL_SLOT)).Load(int3(uint2(_99, _143), 0u));
                        uint _44434 = asuint(asfloat(table_lists.Load<uint>((_107 >> 2u) * 4 + 0)));
                        uint _44435 = min(_44434, NULL_SLOT);
                        uint _44444 = asuint(asfloat(view_shifts.Load<uint>((min((min(_44434, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                        uint _44457 = asuint(asfloat(table_lists.Load<uint>((_30100 >> 2u) * 4 + 0)));
                        uint _44458 = min(_44457, NULL_SLOT);
                        uint _44467 = asuint(asfloat(view_shifts.Load<uint>((min((min(_44457, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                        uint _44484 = 40u + _44444;
                        float _44491 = asfloat(heap_ByteAddressBuffer(_44435).Load<uint>((min(((_44484 < _44444) ? 40u : _44484), 2147483584u) >> 2u) * 4 + 0));
                        uint _44492 = 44u + _44444;
                        float _44499 = asfloat(heap_ByteAddressBuffer(_44435).Load<uint>((min(((_44492 < _44444) ? 44u : _44492), 2147483584u) >> 2u) * 4 + 0));
                        uint _44500 = 48u + _44444;
                        float _44507 = asfloat(heap_ByteAddressBuffer(_44435).Load<uint>((min(((_44500 < _44444) ? 48u : _44500), 2147483584u) >> 2u) * 4 + 0));
                        uint _44511 = 68u + _44444;
                        float _44518 = asfloat(heap_ByteAddressBuffer(_44435).Load<uint>((min(((_44511 < _44444) ? 68u : _44511), 2147483584u) >> 2u) * 4 + 0));
                        uint _44519 = 72u + _44444;
                        uint _44527 = 76u + _44444;
                        float _44534 = asfloat(heap_ByteAddressBuffer(_44435).Load<uint>((min(((_44527 < _44444) ? 76u : _44527), 2147483584u) >> 2u) * 4 + 0));
                        uint _44535 = 80u + _44444;
                        float _44542 = asfloat(heap_ByteAddressBuffer(_44435).Load<uint>((min(((_44535 < _44444) ? 80u : _44535), 2147483584u) >> 2u) * 4 + 0));
                        uint _44546 = asuint(heap_Texture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((_272 >> 2u) * 4 + 0))), NULL_SLOT)).Load(int3(uint2(_99, _143), 0u)).y);
                        float4 _44547 = heap_Texture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((_30119 >> 2u) * 4 + 0))), NULL_SLOT)).Load(int3(uint2(_99, _143), 0u));
                        float _44549 = _44547.x;
                        uint _44550 = asuint(_44549);
                        uint _44553 = 8u + _44444;
                        uint _44561 = 12u + _44444;
                        uint _44569 = 16u + _44444;
                        uint _44577 = 20u + _44444;
                        uint _44585 = 24u + _44444;
                        uint _44593 = 28u + _44444;
                        uint _44601 = 32u + _44444;
                        uint _44609 = 36u + _44444;
                        uint _44617 = 308u + _44467;
                        float _44624 = asfloat(heap_ByteAddressBuffer(_44458).Load<uint>((min(((_44617 < _44467) ? 308u : _44617), 2147483584u) >> 2u) * 4 + 0));
                        precise float _44625 = _44542 * _151;
                        precise float _44626 = _44534 * _149;
                        precise float _44627 = asfloat(heap_ByteAddressBuffer(_44435).Load<uint>((min(((_44561 < _44444) ? 12u : _44561), 2147483584u) >> 2u) * 4 + 0)) + 1.0f;
                        precise float _44628 = _44625 * (-2.0f);
                        precise float _44629 = _44628 + 1.0f;
                        precise float _44630 = _44626 * 2.0f;
                        precise float _44631 = _44630 + (-1.0f);
                        precise float _44632 = _44624 * 0.5f;
                        uint _44633 = asuint(_44632);
                        precise float _44634 = asfloat(heap_ByteAddressBuffer(_44435).Load<uint>((min(((_44601 < _44444) ? 32u : _44601), 2147483584u) >> 2u) * 4 + 0)) * _44629;
                        precise float _44635 = asfloat(heap_ByteAddressBuffer(_44435).Load<uint>((min(((_44593 < _44444) ? 28u : _44593), 2147483584u) >> 2u) * 4 + 0)) * _44631;
                        precise float _44636 = _44635 + _44634;
                        precise float _44637 = asfloat(heap_ByteAddressBuffer(_44435).Load<uint>((min(((_44609 < _44444) ? 36u : _44609), 2147483584u) >> 2u) * 4 + 0)) + _44636;
                        precise float _44638 = 255.0f * _44425.y;
                        precise float _44639 = 255.0f * _44425.z;
                        precise float _44640 = 255.0f * _44425.w;
                        uint _44644 = (uint(_44639) << 8u) | uint(_44638);
                        precise float _44652 = _44627 - heap_Texture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((_218 >> 2u) * 4 + 0))), NULL_SLOT)).Load(int3(uint2(_99, _143), 0u)).x;
                        precise float _44655 = 0.00024420025874860584735870361328125f * float(4095u & _44644);
                        precise float _44656 = 1.0f / _44652;
                        precise float _44657 = 0.00024420025874860584735870361328125f * float((((uint(_44640) << 16u) | _44644) >> 12u) & 4095u);
                        precise float _44658 = _44655 * 2.0f;
                        precise float _44659 = _44658 + (-1.0f);
                        precise float _44660 = _44657 * 2.0f;
                        precise float _44661 = _44660 + (-1.0f);
                        precise float _44663 = 1.0f - abs(_44659);
                        precise float _44664 = asfloat(heap_ByteAddressBuffer(_44435).Load<uint>((min(((_44553 < _44444) ? 8u : _44553), 2147483584u) >> 2u) * 4 + 0)) * _44656;
                        precise float _44667 = _44663 - abs(_44661);
                        precise float _44668 = (-0.0f) - _44667;
                        float _44674 = clamp(((asuint(_44668) & 2147483647u) == 0u) ? _44668 : max(_44668, _44668), 0.0f, 1.0f);
                        bool _44675 = _44411 && (0.0f <= _44661);
                        precise float _44680 = (-0.0f) - _44674;
                        precise float _44683 = _44661 + ((_201 ? (_44340 ? false : _44675) : (_44340 ? false : (_44399 && _44675))) ? _44680 : _44674);
                        uint _44684 = asuint(_44683);
                        bool _44685 = _44411 && (0.0f <= _44659);
                        uint _44692 = 7u & _44546;
                        bool _44693 = 1u == (3u & _44546);
                        precise float _44694 = asfloat(heap_ByteAddressBuffer(_44435).Load<uint>((min(((_44577 < _44444) ? 20u : _44577), 2147483584u) >> 2u) * 4 + 0)) * _44629;
                        precise float _44695 = _44659 + ((_201 ? (_44340 ? false : _44685) : (_44340 ? false : (_44399 && _44685))) ? _44680 : _44674);
                        uint _44696 = asuint(_44695);
                        precise float _44697 = _44683 * _44683;
                        precise float _44700 = _44499 * _44629;
                        precise float _44701 = asfloat(heap_ByteAddressBuffer(_44435).Load<uint>((min(((_44569 < _44444) ? 16u : _44569), 2147483584u) >> 2u) * 4 + 0)) * _44631;
                        precise float _44702 = _44701 + _44694;
                        precise float _44703 = _44695 * _44695;
                        precise float _44704 = _44703 + _44697;
                        precise float _44706 = _44491 * _44631;
                        precise float _44707 = _44706 + _44700;
                        precise float _44708 = _44549 * 2.0f;
                        precise float _44709 = _44708 + (-1.0f);
                        precise float _44710 = _44667 * _44667;
                        precise float _44711 = _44710 + _44704;
                        bool _44715 = _44411 && (_44693 || ((2u == _44692) || (1u == (1u & (_44546 >> 6u)))));
                        precise float _44720 = (-0.0f) - _44664;
                        float _44721 = (_201 ? (_44340 ? false : _44715) : (_44340 ? false : (_44399 && _44715))) ? _44720 : _44664;
                        precise float _44723 = asfloat(heap_ByteAddressBuffer(_44435).Load<uint>((min(((_44585 < _44444) ? 24u : _44585), 2147483584u) >> 2u) * 4 + 0)) + _44702;
                        float _44724 = rsqrt(_44711);
                        precise float _44725 = _44507 + _44707;
                        precise float _44728 = abs(_44709) * _44709;
                        precise float _44729 = 5.75904178619384765625f * _44632;
                        float _44730 = abs(_44721);
                        precise float _44731 = _44730 * _29699;
                        precise float _44733 = _44730 * _44725;
                        precise float _44734 = _44733 + 0.0f;
                        precise float _44735 = _44728 * _44729;
                        uint _44736 = asuint(_44735);
                        precise float _44737 = _44731 + _44731;
                        precise float _44738 = _44730 * _44637;
                        precise float _44739 = _44738 + 0.0f;
                        precise float _44740 = _44730 * _44723;
                        precise float _44741 = _44740 + 0.0f;
                        precise float _44743 = _44667 * _44724;
                        uint _44744 = asuint(_44743);
                        precise float _44745 = _44683 * _44724;
                        uint _44746 = asuint(_44745);
                        precise float _44747 = _44695 * _44724;
                        uint _44748 = asuint(_44747);
                        bool _44749 = !(0.0f > _44721);
                        bool _44751 = _201 ? _44749 : (_44399 && _44749);
                        precise float _44752 = _44745 * _44637;
                        precise float _44755 = (-0.0f) - _44723;
                        precise float _44757 = (-0.0f) - asfloat(_44751 ? asuint(_44752) : _44684);
                        precise float _44758 = _44747 * _44755;
                        precise float _44759 = _44758 + _44757;
                        precise float _44762 = (-0.0f) - _44743;
                        precise float _44764 = _44762 * _44725;
                        precise float _44765 = _44764 + asfloat(_44751 ? asuint(_44759) : _44684);
                        precise float _44768 = _44624 * (-0.5f);
                        uint _44770 = _44751 ? asuint(_44768) : _44684;
                        precise float _44772 = _44735 * asfloat(_44751 ? asuint(_44765) : _44696);
                        uint _44774 = _44751 ? asuint(_44772) : _44696;
                        float _44775 = abs(_44735);
                        uint _44778 = asuint(_44775) | _44633;
                        float _44785 = asfloat(_44774);
                        float _44786 = asfloat(_44770);
                        float _44787 = min(_44785, _44786);
                        precise float _44804 = 0.5f * asfloat(_44751 ? asuint(((_44778 & 2147483647u) == 0u) ? asfloat(_44778) : min(_44775, _44632)) : _44736);
                        precise float _44810 = 1.5f * abs(asfloat(_44751 ? asuint(((((_44774 & 2147483647u) > 2139095040u) || ((_44770 & 2147483647u) > 2139095040u)) || ((_44633 & 2147483647u) > 2139095040u)) ? min(_44787, _44632) : max(_44787, min(max(_44785, _44786), _44632))) : _44633));
                        precise float _44811 = _44810 + asfloat(_44751 ? asuint(_44804) : _44736);
                        uint _44818 = asuint(asfloat(table_lists.Load<uint>((_30402 >> 2u) * 4 + 0)));
                        uint _44819 = min(_44818, NULL_SLOT);
                        uint _44828 = asuint(asfloat(view_shifts.Load<uint>((min((min(_44818, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                        uint _44833 = asuint(asfloat(table_lists.Load<uint>((_30131 >> 2u) * 4 + 0)));
                        bool _44835 = (_44833 >> 31u) != 0u;
                        uint _44838 = _44835 ? (_44833 << 4u) : 0u;
                        uint _44839 = min((_44835 ? HEAP_VIEW_SLOT : _44833), NULL_SLOT);
                        uint _44843 = min((_44838 + 528u), 2147483584u) >> 2u;
                        float4 _44856 = asfloat(uint4(heap_ByteAddressBuffer(_44839).Load<uint>(_44843 * 4 + 0), heap_ByteAddressBuffer(_44839).Load<uint>((_44843 + 1u) * 4 + 0), heap_ByteAddressBuffer(_44839).Load<uint>((_44843 + 2u) * 4 + 0), heap_ByteAddressBuffer(_44839).Load<uint>((_44843 + 3u) * 4 + 0)));
                        uint _44863 = min((_44838 + 544u), 2147483584u) >> 2u;
                        float4 _44876 = asfloat(uint4(heap_ByteAddressBuffer(_44839).Load<uint>(_44863 * 4 + 0), heap_ByteAddressBuffer(_44839).Load<uint>((_44863 + 1u) * 4 + 0), heap_ByteAddressBuffer(_44839).Load<uint>((_44863 + 2u) * 4 + 0), heap_ByteAddressBuffer(_44839).Load<uint>((_44863 + 3u) * 4 + 0)));
                        precise float _44881 = _30474 * _44741;
                        precise float _44882 = _30475 * _44739;
                        precise float _44883 = _44882 + _44881;
                        precise float _44884 = _30476 * _44734;
                        precise float _44885 = _44884 + _44883;
                        precise float _44886 = _30477 + _44885;
                        uint _44887 = 580u + _44828;
                        uint _44895 = 584u + _44828;
                        precise float _44903 = _44856.x * _44741;
                        precise float _44904 = _44876.x * _44741;
                        precise float _44905 = _44856.y * _44739;
                        precise float _44906 = _44905 + _44903;
                        precise float _44907 = _44876.y * _44739;
                        precise float _44908 = _44907 + _44904;
                        precise float _44909 = _44856.z * _44734;
                        precise float _44910 = _44909 + _44906;
                        precise float _44911 = _44876.z * _44734;
                        precise float _44912 = _44911 + _44908;
                        precise float _44913 = _44856.w + _44910;
                        precise float _44914 = _44876.w + _44912;
                        precise float _44915 = _44913 * 2.0f;
                        precise float _44916 = _44915 + (-1.0f);
                        precise float _44918 = _44914 * 2.0f;
                        precise float _44919 = _44918 + (-1.0f);
                        uint _44925 = 2147483647u & asuint(_44916);
                        uint _44926 = 2147483647u & asuint(_44919);
                        bool _44928 = (!(abs(_44916) > 1.0f)) ? (!(!(abs(_44919) > 1.0f))) : true;
                        uint _44966;
                        uint _44967;
                        uint _44968;
                        uint _44969;
                        if (_201 ? _44928 : (_44399 ? _44928 : true))
                        {
                            _44966 = 1065353216u;
                            _44967 = 0u;
                            _44968 = 0u;
                            _44969 = 0u;
                        }
                        else
                        {
                            float4 _44945 = heap_Texture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((min((((_205 + 1248u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0))), NULL_SLOT)).SampleLevel(_62, float2(_44913, _44914), 1.0f);
                            precise float _44962 = (-0.89999997615814208984375f) + ((((_44925 | _44926) & 2147483647u) == 0u) ? asfloat(_44925 & _44926) : max(asfloat(_44925), asfloat(_44926)));
                            precise float _44963 = 10.0f * _44962;
                            _44966 = asuint(clamp(_44963, 0.0f, 1.0f));
                            _44967 = asuint(_44945.x);
                            _44968 = asuint(_44945.y);
                            _44969 = asuint(_44945.z);
                        }
                        precise float _44980 = (-0.0f) - asfloat(_44967);
                        precise float _44981 = _44886 * asfloat(_44968);
                        precise float _44982 = _44981 + _44980;
                        bool _44984 = _44411 && (1u == (1u & (_44546 >> 3u)));
                        uint _44989 = (_201 ? (_44340 ? false : _44984) : (_44340 ? false : (_44399 && _44984))) ? 1065353216u : 0u;
                        float _44993 = ((asuint(_44982) & 2147483647u) == 0u) ? 0.0f : max(0.0f, _44982);
                        uint _44997 = _44969 | asuint(_44993);
                        precise float _45002 = (-1.44269502162933349609375f) * (((_44997 & 2147483647u) == 0u) ? asfloat(_44997) : min(asfloat(_44969), _44993));
                        float4 _45003 = heap_Texture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((_30568 >> 2u) * 4 + 0))), NULL_SLOT)).Load(int3(uint2(_99, _143), 0u));
                        float _45005 = _45003.x;
                        uint _45006 = asuint(_45005);
                        precise float _45008 = asfloat(heap_ByteAddressBuffer(_44819).Load<uint>((min(((_44895 < _44828) ? 584u : _44895), 2147483584u) >> 2u) * 4 + 0)) + exp2(_45002);
                        float _45009 = clamp(_45008, 0.0f, 1.0f);
                        precise float _45010 = asfloat(heap_ByteAddressBuffer(_44819).Load<uint>((min(((_44887 < _44828) ? 580u : _44887), 2147483584u) >> 2u) * 4 + 0)) - _45009;
                        uint _45015 = asuint(asfloat(table_lists.Load<uint>((_29681 >> 2u) * 4 + 0)));
                        bool _45017 = (_45015 >> 31u) != 0u;
                        uint _45021 = min((_45017 ? HEAP_VIEW_SLOT : _45015), NULL_SLOT);
                        uint _45025 = min(((_45017 ? (_45015 << 4u) : 0u) + 176u), 2147483584u) >> 2u;
                        float4 _45033 = asfloat(uint4(_917, _917, heap_ByteAddressBuffer(_45021).Load<uint>((_45025 + 2u) * 4 + 0), heap_ByteAddressBuffer(_45021).Load<uint>((_45025 + 3u) * 4 + 0)));
                        float _45035 = _45033.w;
                        precise float _45037 = asfloat(_44966) * _45010;
                        precise float _45038 = _45037 + _45009;
                        precise float _45039 = _45033.z - _45035;
                        precise float _45040 = _45038 * _45039;
                        precise float _45041 = _45040 + _45035;
                        float _45050 = (((_44989 | _45006) & 2147483647u) == 0u) ? asfloat(_44989 & _45006) : max(asfloat(_44989), _45005);
                        bool _45051 = 0.0f < _45050;
                        bool _45052 = !_45051;
                        uint _45087;
                        if (_201 ? _45052 : (_44399 ? _45052 : true))
                        {
                            _45087 = asuint(_45041);
                        }
                        else
                        {
                            uint _45059 = asuint(asfloat(table_lists.Load<uint>((_29681 >> 2u) * 4 + 0)));
                            bool _45061 = (_45059 >> 31u) != 0u;
                            uint _45065 = min((_45061 ? HEAP_VIEW_SLOT : _45059), NULL_SLOT);
                            uint _45069 = min(((_45061 ? (_45059 << 4u) : 0u) + 192u), 2147483584u) >> 2u;
                            float4 _45077 = asfloat(uint4(_917, _917, heap_ByteAddressBuffer(_45065).Load<uint>((_45069 + 2u) * 4 + 0), heap_ByteAddressBuffer(_45065).Load<uint>((_45069 + 3u) * 4 + 0)));
                            float _45079 = _45077.w;
                            precise float _45080 = _45077.z - _45079;
                            precise float _45081 = _45038 * _45080;
                            precise float _45082 = _45081 + _45079;
                            precise float _45083 = _45082 - _45041;
                            precise float _45084 = _45050 * _45083;
                            precise float _45085 = _45084 + _45041;
                            _45087 = asuint(_45085);
                        }
                        float _45096 = asfloat(_45087);
                        precise float _45097 = (-0.0f) - _45096;
                        precise float _45098 = _45097 * _45096;
                        precise float _45099 = _45098 + 1.0f;
                        float _45100 = sqrt(_45099);
                        uint _45106 = asuint(heap_Buffer_float4(min(asuint(asfloat(table_lists.Load<uint>((_30719 >> 2u) * 4 + 0))), NULL_SLOT)).Load(min(((_30692 | _30687) | _30730), 134217727u)).x);
                        precise float _45115 = 0.5f + float(_45106 & 255u);
                        precise float _45116 = 0.5f + float((_45106 >> 8u) & 255u);
                        precise float _45117 = 0.5f + float((_45106 >> 16u) & 255u);
                        uint _45118 = asuint(_45117);
                        precise float _45119 = 0.00390625f * _45115;
                        precise float _45121 = 0.00390625f * _45116;
                        precise float _45122 = _45119 * 2.0f;
                        precise float _45123 = _45122 + (-1.0f);
                        uint _45124 = asuint(_45123);
                        precise float _45125 = _45121 * 2.0f;
                        precise float _45126 = _45125 + (-1.0f);
                        precise float _45128 = 0.00390625f * _45117;
                        bool _45131 = abs(_45123) > abs(_45126);
                        bool _45133 = _201 ? _45131 : (_44399 && _45131);
                        precise float _45134 = 1.0f / _45123;
                        precise float _45138 = _45126 * asfloat(_45133 ? asuint(_45134) : _45118);
                        precise float _45142 = 0.785398185253143310546875f * asfloat(_45133 ? asuint(_45138) : asuint(_45119));
                        uint _45144 = _45133 ? asuint(_45142) : _45118;
                        bool _45145 = !_45131;
                        bool _45147 = _201 ? _45145 : (_44399 && _45145);
                        precise float _45148 = 1.0f / _45126;
                        precise float _45152 = _45123 * asfloat(_45147 ? asuint(_45148) : _45144);
                        precise float _45156 = asfloat(_45147 ? asuint(_45152) : _45124) * (-0.785398185253143310546875f);
                        precise float _45157 = _45156 + 1.57079637050628662109375f;
                        float _45185 = asfloat(_45147 ? asuint(_45157) : _45144);
                        precise float _45186 = 0.15915493667125701904296875f * _45185;
                        precise float _45187 = 255.0f * _44547.w;
                        precise float _45188 = 255.0f * _44547.z;
                        precise float _45191 = (-0.0f) - trunc(_45186);
                        precise float _45192 = _45185 * 0.15915493667125701904296875f;
                        precise float _45193 = _45192 + _45191;
                        precise float _45195 = _45193 - round(_45193);
                        float _45197 = (_45193 == 0.0f) ? _45193 : _45195;
                        precise float _45198 = _45197 * 6.283185482025146484375f;
                        float _45200 = abs(_45197);
                        float4 _45210 = heap_Texture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((_30814 >> 2u) * 4 + 0))), NULL_SLOT)).Load(int3(uint2(_99, _143), 0u));
                        uint _45213 = asuint(_45210.y);
                        uint _45215 = asuint(_45210.z);
                        float _45216 = _45210.w;
                        uint _45217 = asuint(_45216);
                        uint _45225 = asuint(asfloat(table_lists.Load<uint>((_30863 >> 2u) * 4 + 0)));
                        bool _45227 = (_45225 >> 31u) != 0u;
                        uint _45230 = _45227 ? (_45225 << 4u) : 0u;
                        uint _45231 = min((_45227 ? HEAP_VIEW_SLOT : _45225), NULL_SLOT);
                        uint _45235 = min((_45230 + 208u), 2147483584u) >> 2u;
                        float3 _45245 = asfloat(uint3(heap_ByteAddressBuffer(_45231).Load<uint>(_45235 * 4 + 0), heap_ByteAddressBuffer(_45231).Load<uint>((_45235 + 1u) * 4 + 0), heap_ByteAddressBuffer(_45231).Load<uint>((_45235 + 2u) * 4 + 0)));
                        uint _45251 = min((_45230 + 224u), 2147483584u) >> 2u;
                        float3 _45261 = asfloat(uint3(heap_ByteAddressBuffer(_45231).Load<uint>(_45251 * 4 + 0), heap_ByteAddressBuffer(_45231).Load<uint>((_45251 + 1u) * 4 + 0), heap_ByteAddressBuffer(_45231).Load<uint>((_45251 + 2u) * 4 + 0)));
                        float _45265 = asfloat(_45147 ? asuint(_45126) : _45124);
                        precise float _45266 = _45265 * ((_45200 == 0.5f) ? 0.0f : sin(_45198));
                        precise float _45268 = _45265 * ((_45200 == 0.25f) ? 0.0f : cos(_45198));
                        precise float _45269 = _45100 * _45266;
                        precise float _45270 = _45100 * _45268;
                        precise float _45271 = _45269 * _45269;
                        precise float _45272 = _45270 * _45270;
                        precise float _45273 = _45272 + _45271;
                        precise float _45274 = _45261.x * _45269;
                        precise float _45275 = 1.0f - _45273;
                        precise float _45276 = _45245.x * _45270;
                        precise float _45277 = _45276 + _45274;
                        float _45278 = sqrt(_45275);
                        precise float _45279 = _45261.y * _45269;
                        precise float _45280 = _45261.z * _45269;
                        precise float _45281 = _45245.y * _45270;
                        precise float _45282 = _45281 + _45279;
                        precise float _45283 = _45245.z * _45270;
                        precise float _45284 = _45283 + _45280;
                        precise float _45285 = _30927 * _45278;
                        precise float _45286 = _45285 + _45277;
                        uint _45287 = asuint(_45286);
                        precise float _45288 = _45278 * _30931;
                        precise float _45289 = _45288 + _45282;
                        uint _45290 = asuint(_45289);
                        precise float _45291 = 255.0f * heap_Texture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((_30790 >> 2u) * 4 + 0))), NULL_SLOT)).Load(int3(uint2(_99, _143), 0u)).w;
                        precise float _45296 = _30940 * _45278;
                        precise float _45297 = _45296 + _45284;
                        uint _45298 = asuint(_45297);
                        uint _45299 = 31u & uint(_45291);
                        bool _45300 = 0u != _45299;
                        bool _45301 = !_45300;
                        uint _45484;
                        if (_201 ? _45301 : (_44399 ? _45301 : true))
                        {
                            _45484 = 0u;
                        }
                        else
                        {
                            bool _45304 = 1u != _45299;
                            bool _45305 = !_45304;
                            uint _62983;
                            if (_201 ? _45305 : (_44399 ? _45305 : true))
                            {
                                _62983 = 1u;
                            }
                            else
                            {
                                bool _45308 = 2u != _45299;
                                bool _45309 = !_45308;
                                uint _62982;
                                if (_201 ? _45309 : (_44399 ? _45309 : true))
                                {
                                    _62982 = 4u;
                                }
                                else
                                {
                                    bool _45312 = 3u != _45299;
                                    bool _45313 = !_45312;
                                    uint _62981;
                                    if (_201 ? _45313 : (_44399 ? _45313 : true))
                                    {
                                        _62981 = 2u;
                                    }
                                    else
                                    {
                                        bool _45316 = 4u != _45299;
                                        bool _45317 = !_45316;
                                        uint _62980;
                                        if (_201 ? _45317 : (_44399 ? _45317 : true))
                                        {
                                            _62980 = 64u;
                                        }
                                        else
                                        {
                                            bool _45320 = 5u != _45299;
                                            bool _45321 = !_45320;
                                            uint _62979;
                                            if (_201 ? _45321 : (_44399 ? _45321 : true))
                                            {
                                                _62979 = 16u;
                                            }
                                            else
                                            {
                                                bool _45324 = 6u != _45299;
                                                bool _45325 = !_45324;
                                                uint _62978;
                                                if (_201 ? _45325 : (_44399 ? _45325 : true))
                                                {
                                                    _62978 = 128u;
                                                }
                                                else
                                                {
                                                    bool _45328 = 7u != _45299;
                                                    bool _45329 = !_45328;
                                                    uint _62977;
                                                    if (_201 ? _45329 : (_44399 ? _45329 : true))
                                                    {
                                                        _62977 = 8u;
                                                    }
                                                    else
                                                    {
                                                        bool _45332 = 8u != _45299;
                                                        bool _45333 = !_45332;
                                                        uint _62976;
                                                        if (_201 ? _45333 : (_44399 ? _45333 : true))
                                                        {
                                                            _62976 = 4096u;
                                                        }
                                                        else
                                                        {
                                                            bool _45336 = 9u != _45299;
                                                            bool _45337 = !_45336;
                                                            uint _62975;
                                                            if (_201 ? _45337 : (_44399 ? _45337 : true))
                                                            {
                                                                _62975 = 512u;
                                                            }
                                                            else
                                                            {
                                                                bool _45340 = 10u != _45299;
                                                                bool _45341 = !_45340;
                                                                uint _62974;
                                                                if (_201 ? _45341 : (_44399 ? _45341 : true))
                                                                {
                                                                    _62974 = 16384u;
                                                                }
                                                                else
                                                                {
                                                                    bool _45344 = 11u != _45299;
                                                                    bool _45345 = !_45344;
                                                                    uint _62973;
                                                                    if (_201 ? _45345 : (_44399 ? _45345 : true))
                                                                    {
                                                                        _62973 = 32768u;
                                                                    }
                                                                    else
                                                                    {
                                                                        bool _45348 = 12u != _45299;
                                                                        bool _45349 = !_45348;
                                                                        uint _62972;
                                                                        if (_201 ? _45349 : (_44399 ? _45349 : true))
                                                                        {
                                                                            _62972 = 98304u;
                                                                        }
                                                                        else
                                                                        {
                                                                            bool _45352 = 28u != _45299;
                                                                            bool _45353 = !_45352;
                                                                            uint _62971;
                                                                            if (_201 ? _45353 : (_44399 ? _45353 : true))
                                                                            {
                                                                                _62971 = 262144u;
                                                                            }
                                                                            else
                                                                            {
                                                                                bool _45356 = 29u != _45299;
                                                                                bool _45357 = !_45356;
                                                                                uint _62970;
                                                                                if (_201 ? _45357 : (_44399 ? _45357 : true))
                                                                                {
                                                                                    _62970 = 8224u;
                                                                                }
                                                                                else
                                                                                {
                                                                                    bool _45360 = 13u != _45299;
                                                                                    bool _45361 = !_45360;
                                                                                    uint _62969;
                                                                                    if (_201 ? _45361 : (_44399 ? _45361 : true))
                                                                                    {
                                                                                        _62969 = 5u;
                                                                                    }
                                                                                    else
                                                                                    {
                                                                                        bool _45364 = 14u != _45299;
                                                                                        bool _45365 = !_45364;
                                                                                        uint _62968;
                                                                                        if (_201 ? _45365 : (_44399 ? _45365 : true))
                                                                                        {
                                                                                            _62968 = 32769u;
                                                                                        }
                                                                                        else
                                                                                        {
                                                                                            bool _45368 = 15u != _45299;
                                                                                            bool _45369 = !_45368;
                                                                                            uint _62967;
                                                                                            if (_201 ? _45369 : (_44399 ? _45369 : true))
                                                                                            {
                                                                                                _62967 = 98305u;
                                                                                            }
                                                                                            else
                                                                                            {
                                                                                                bool _45372 = 16u != _45299;
                                                                                                bool _45373 = !_45372;
                                                                                                uint _62966;
                                                                                                if (_201 ? _45373 : (_44399 ? _45373 : true))
                                                                                                {
                                                                                                    _62966 = 3u;
                                                                                                }
                                                                                                else
                                                                                                {
                                                                                                    bool _45376 = 17u != _45299;
                                                                                                    bool _45377 = !_45376;
                                                                                                    uint _62965;
                                                                                                    if (_201 ? _45377 : (_44399 ? _45377 : true))
                                                                                                    {
                                                                                                        _62965 = 4097u;
                                                                                                    }
                                                                                                    else
                                                                                                    {
                                                                                                        bool _45380 = 18u != _45299;
                                                                                                        bool _45381 = !_45380;
                                                                                                        uint _62964;
                                                                                                        if (_201 ? _45381 : (_44399 ? _45381 : true))
                                                                                                        {
                                                                                                            _62964 = 12u;
                                                                                                        }
                                                                                                        else
                                                                                                        {
                                                                                                            bool _45384 = 19u != _45299;
                                                                                                            bool _45385 = !_45384;
                                                                                                            uint _62963;
                                                                                                            if (_201 ? _45385 : (_44399 ? _45385 : true))
                                                                                                            {
                                                                                                                _62963 = 44u;
                                                                                                            }
                                                                                                            else
                                                                                                            {
                                                                                                                bool _45388 = 20u != _45299;
                                                                                                                bool _45389 = !_45388;
                                                                                                                uint _62962;
                                                                                                                if (_201 ? _45389 : (_44399 ? _45389 : true))
                                                                                                                {
                                                                                                                    _62962 = 10u;
                                                                                                                }
                                                                                                                else
                                                                                                                {
                                                                                                                    bool _45392 = 21u != _45299;
                                                                                                                    bool _45393 = !_45392;
                                                                                                                    uint _62961;
                                                                                                                    if (_201 ? _45393 : (_44399 ? _45393 : true))
                                                                                                                    {
                                                                                                                        _62961 = 1058u;
                                                                                                                    }
                                                                                                                    else
                                                                                                                    {
                                                                                                                        bool _45396 = 22u != _45299;
                                                                                                                        bool _45397 = !_45396;
                                                                                                                        uint _62960;
                                                                                                                        if (_201 ? _45397 : (_44399 ? _45397 : true))
                                                                                                                        {
                                                                                                                            _62960 = 1570u;
                                                                                                                        }
                                                                                                                        else
                                                                                                                        {
                                                                                                                            bool _45400 = 23u != _45299;
                                                                                                                            bool _45401 = !_45400;
                                                                                                                            uint _62959;
                                                                                                                            if (_201 ? _45401 : (_44399 ? _45401 : true))
                                                                                                                            {
                                                                                                                                _62959 = 576u;
                                                                                                                            }
                                                                                                                            else
                                                                                                                            {
                                                                                                                                bool _45404 = 24u != _45299;
                                                                                                                                uint _45407 = (_201 ? _45404 : (_44399 && _45404)) ? 33280u : 32832u;
                                                                                                                                bool _45408 = 25u != _45299;
                                                                                                                                bool _45410 = _45404 && _45408;
                                                                                                                                bool _45412 = _201 ? _45410 : (_44399 && _45410);
                                                                                                                                bool _45441 = _44411 && (_45300 && (_45304 && (_45308 && (_45312 && (_45316 && (_45320 && (_45324 && (_45328 && (_45332 && (_45336 && (_45340 && (_45344 && (_45348 && (_45352 && (_45356 && (_45360 && (_45364 && (_45368 && (_45372 && (_45376 && (_45380 && (_45384 && (_45388 && (_45392 && (_45396 && (_45400 && (_45404 && (_45408 && (27u == _45299)))))))))))))))))))))))))))));
                                                                                                                                bool _45477 = _44411 && (_45300 && (_45304 && (_45308 && (_45312 && (_45316 && (_45320 && (_45324 && (_45328 && (_45332 && (_45336 && (_45340 && (_45344 && (_45348 && (_45352 && (_45356 && (_45360 && (_45364 && (_45368 && (_45372 && (_45376 && (_45380 && (_45384 && (_45388 && (_45392 && (_45396 && (_45400 && (_45404 && (_45408 && (26u != _45299)))))))))))))))))))))))))))));
                                                                                                                                _62959 = _45412 ? ((_201 ? (_44340 ? false : _45477) : (_44340 ? false : (_44399 && _45477))) ? (_45412 ? ((_201 ? (_44340 ? false : _45441) : (_44340 ? false : (_44399 && _45441))) ? 135184u : 0u) : _45407) : 135168u) : _45407;
                                                                                                                            }
                                                                                                                            _62960 = _62959;
                                                                                                                        }
                                                                                                                        _62961 = _62960;
                                                                                                                    }
                                                                                                                    _62962 = _62961;
                                                                                                                }
                                                                                                                _62963 = _62962;
                                                                                                            }
                                                                                                            _62964 = _62963;
                                                                                                        }
                                                                                                        _62965 = _62964;
                                                                                                    }
                                                                                                    _62966 = _62965;
                                                                                                }
                                                                                                _62967 = _62966;
                                                                                            }
                                                                                            _62968 = _62967;
                                                                                        }
                                                                                        _62969 = _62968;
                                                                                    }
                                                                                    _62970 = _62969;
                                                                                }
                                                                                _62971 = _62970;
                                                                            }
                                                                            _62972 = _62971;
                                                                        }
                                                                        _62973 = _62972;
                                                                    }
                                                                    _62974 = _62973;
                                                                }
                                                                _62975 = _62974;
                                                            }
                                                            _62976 = _62975;
                                                        }
                                                        _62977 = _62976;
                                                    }
                                                    _62978 = _62977;
                                                }
                                                _62979 = _62978;
                                            }
                                            _62980 = _62979;
                                        }
                                        _62981 = _62980;
                                    }
                                    _62982 = _62981;
                                }
                                _62983 = _62982;
                            }
                            _45484 = _62983;
                        }
                        precise float _45485 = _44518 + (-1.0f);
                        precise float _45486 = asfloat(heap_ByteAddressBuffer(_44435).Load<uint>((min(((_44519 < _44444) ? 72u : _44519), 2147483584u) >> 2u) * 4 + 0)) + (-1.0f);
                        uint _45492 = min(asuint(asfloat(table_lists.Load<uint>((_30802 >> 2u) * 4 + 0))), NULL_SLOT);
                        uint _45504 = uint(int(_45486));
                        uint _45505 = uint(int(_45485));
                        precise float _45507 = _44627 - asfloat(2147483647u & asuint(heap_Texture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((_30802 >> 2u) * 4 + 0))), NULL_SLOT)).Load(int3(uint2(_99, _143), 0u)).x));
                        bool _45508 = _44411 && (_31001 == _45485);
                        uint _45513 = (_201 ? (_44340 ? false : _45508) : (_44340 ? false : (_44399 && _45508))) ? 4294967295u : 1u;
                        uint _45516 = (int(_31066) < int(_45504)) ? _31066 : _45504;
                        precise float _45519 = _44534 * _31060;
                        uint _45520 = _45513 + _99;
                        bool _45521 = _44411 && (_31002 == _45486);
                        uint _45526 = (_201 ? (_44340 ? false : _45521) : (_44340 ? false : (_44399 && _45521))) ? 4294967295u : 1u;
                        float _45527 = float(int(_45513));
                        precise float _45528 = _44542 * _31071;
                        precise float _45529 = 1.0f / _45507;
                        uint _45531 = (int(_45520) < int(0u)) ? _45520 : 0u;
                        uint _45533 = (int(_45520) > int(0u)) ? _45520 : 0u;
                        uint _45535 = (int(_45533) < int(_45505)) ? _45533 : _45505;
                        uint _45538 = _45526 + _143;
                        uint _45540 = (int(_31091) < int(_45505)) ? _31091 : _45505;
                        float _45543 = float(int(_45526));
                        precise float _45544 = _45528 * (-2.0f);
                        precise float _45545 = _45544 + 1.0f;
                        precise float _45546 = _45519 * 2.0f;
                        precise float _45547 = _45546 + (-1.0f);
                        uint _45549 = (int(_45538) < int(0u)) ? _45538 : 0u;
                        uint _45551 = (int(_45538) > int(0u)) ? _45538 : 0u;
                        uint _45553 = (int(_45551) < int(_45504)) ? _45551 : _45504;
                        precise float _45559 = _45543 + _45543;
                        precise float _45560 = _45527 + _45527;
                        precise float _45561 = 0.0f * _44542;
                        precise float _45562 = _45561 + _45545;
                        float4 _45566 = heap_Texture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((_31046 >> 2u) * 4 + 0))), NULL_SLOT)).Load(int3(uint2(_99, _143), 0u));
                        uint _45576 = asuint(asfloat(table_lists.Load<uint>((_107 >> 2u) * 4 + 0)));
                        uint _45577 = min(_45576, NULL_SLOT);
                        uint _45586 = asuint(asfloat(view_shifts.Load<uint>((min((min(_45576, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                        uint _45587 = 8u + _45586;
                        float _45594 = asfloat(heap_ByteAddressBuffer(_45577).Load<uint>((min(((_45587 < _45586) ? 8u : _45587), 2147483584u) >> 2u) * 4 + 0));
                        uint _45595 = 16u + _45586;
                        float _45602 = asfloat(heap_ByteAddressBuffer(_45577).Load<uint>((min(((_45595 < _45586) ? 16u : _45595), 2147483584u) >> 2u) * 4 + 0));
                        uint _45603 = 20u + _45586;
                        float _45610 = asfloat(heap_ByteAddressBuffer(_45577).Load<uint>((min(((_45603 < _45586) ? 20u : _45603), 2147483584u) >> 2u) * 4 + 0));
                        uint _45611 = 24u + _45586;
                        float _45618 = asfloat(heap_ByteAddressBuffer(_45577).Load<uint>((min(((_45611 < _45586) ? 24u : _45611), 2147483584u) >> 2u) * 4 + 0));
                        uint _45619 = 28u + _45586;
                        float _45626 = asfloat(heap_ByteAddressBuffer(_45577).Load<uint>((min(((_45619 < _45586) ? 28u : _45619), 2147483584u) >> 2u) * 4 + 0));
                        uint _45627 = 32u + _45586;
                        float _45634 = asfloat(heap_ByteAddressBuffer(_45577).Load<uint>((min(((_45627 < _45586) ? 32u : _45627), 2147483584u) >> 2u) * 4 + 0));
                        uint _45635 = 36u + _45586;
                        float _45642 = asfloat(heap_ByteAddressBuffer(_45577).Load<uint>((min(((_45635 < _45586) ? 36u : _45635), 2147483584u) >> 2u) * 4 + 0));
                        precise float _45643 = (-0.0f) - _45559;
                        precise float _45644 = _44542 * _45643;
                        precise float _45645 = _45644 + _45545;
                        precise float _45646 = _44534 * _45560;
                        precise float _45647 = _45646 + _45547;
                        precise float _45648 = (-0.0f) - _44534;
                        precise float _45649 = 0.0f * _45648;
                        precise float _45650 = _45649 + _45547;
                        precise float _45651 = _45610 * _45645;
                        precise float _45652 = _45634 * _45645;
                        precise float _45653 = _44499 * _45645;
                        precise float _45654 = _45594 * _45529;
                        precise float _45655 = _45634 * _45562;
                        precise float _45656 = _45602 * _45650;
                        precise float _45657 = _45656 + _45651;
                        precise float _45658 = _45626 * _45650;
                        precise float _45659 = _45658 + _45652;
                        precise float _45660 = _44491 * _45650;
                        precise float _45661 = _45660 + _45653;
                        precise float _45662 = _44723 * _45654;
                        precise float _45663 = _45662 + 0.0f;
                        precise float _45664 = _44637 * _45654;
                        precise float _45665 = _45664 + 0.0f;
                        precise float _45666 = _44725 * _45654;
                        precise float _45667 = _45666 + 0.0f;
                        precise float _45668 = _45610 * _45562;
                        precise float _45669 = _44499 * _45562;
                        precise float _45670 = _45626 * _45647;
                        precise float _45671 = _45670 + _45655;
                        precise float _45672 = _44507 + _45661;
                        precise float _45673 = _45602 * _45647;
                        precise float _45674 = _45673 + _45668;
                        precise float _45675 = _44491 * _45647;
                        precise float _45676 = _45675 + _45669;
                        precise float _45677 = _45618 + _45657;
                        precise float _45678 = _45618 + _45674;
                        precise float _45680 = _44627 - abs(heap_Texture2D_float4(_45492).Load(int3(uint2((int(_45531) > int(_45535)) ? _45531 : _45535, (int(_31064) > int(_45516)) ? _31064 : _45516), 0u)).x);
                        precise float _45681 = _45642 + _45671;
                        precise float _45683 = _44627 - abs(heap_Texture2D_float4(_45492).Load(int3(uint2((int(_31089) > int(_45540)) ? _31089 : _45540, (int(_45549) > int(_45553)) ? _45549 : _45553), 0u)).x);
                        precise float _45684 = 255.0f * _45566.x;
                        precise float _45685 = 255.0f * _45566.y;
                        precise float _45686 = 1.0f / _45680;
                        precise float _45687 = 255.0f * _45566.z;
                        precise float _45688 = _44507 + _45676;
                        precise float _45691 = 1.0f / _45683;
                        uint _45694 = (uint(_45685) << 8u) | uint(_45684);
                        precise float _45695 = _45594 * _45686;
                        precise float _45696 = _45642 + _45659;
                        precise float _45699 = _45594 * _45691;
                        precise float _45701 = (-0.0f) - _45667;
                        precise float _45702 = _45695 * _45688;
                        precise float _45703 = _45702 + _45701;
                        precise float _45706 = (-0.0f) - _45663;
                        precise float _45707 = _45699 * _45677;
                        precise float _45708 = _45707 + _45706;
                        precise float _45709 = _45695 * _45678;
                        precise float _45710 = _45709 + _45706;
                        precise float _45712 = (-0.0f) - _45665;
                        precise float _45713 = _45695 * _45681;
                        precise float _45714 = _45713 + _45712;
                        precise float _45715 = _45699 * _45672;
                        precise float _45716 = _45715 + _45701;
                        precise float _45717 = _45703 * _45708;
                        precise float _45718 = _45699 * _45696;
                        precise float _45719 = _45718 + _45712;
                        precise float _45720 = 0.00024420025874860584735870361328125f * float(4095u & _45694);
                        precise float _45722 = _45714 * _45716;
                        precise float _45723 = (-0.0f) - _45717;
                        precise float _45724 = _45710 * _45716;
                        precise float _45725 = _45724 + _45723;
                        precise float _45727 = _45710 * _45719;
                        precise float _45728 = _45720 * 2.0f;
                        precise float _45729 = _45728 + (-1.0f);
                        precise float _45730 = (-0.0f) - _45722;
                        precise float _45731 = _45703 * _45719;
                        precise float _45732 = _45731 + _45730;
                        precise float _45733 = _45725 * _45725;
                        precise float _45734 = 0.00024420025874860584735870361328125f * float((((uint(_45687) << 16u) | _45694) >> 12u) & 4095u);
                        precise float _45735 = (-0.0f) - _45727;
                        precise float _45736 = _45714 * _45708;
                        precise float _45737 = _45736 + _45735;
                        precise float _45738 = _45732 * _45732;
                        precise float _45739 = _45738 + _45733;
                        precise float _45740 = _45734 * 2.0f;
                        precise float _45741 = _45740 + (-1.0f);
                        precise float _45743 = 1.0f - abs(_45729);
                        precise float _45744 = _45737 * _45737;
                        precise float _45745 = _45744 + _45739;
                        precise float _45748 = _45743 - abs(_45741);
                        float _45749 = rsqrt(_45745);
                        precise float _45750 = (-0.0f) - _45748;
                        float _45756 = clamp(((asuint(_45750) & 2147483647u) == 0u) ? _45750 : max(_45750, _45750), 0.0f, 1.0f);
                        bool _45757 = _44411 && (0.0f <= _45741);
                        precise float _45762 = (-0.0f) - _45756;
                        precise float _45765 = _45749 * _45725;
                        precise float _45766 = _45749 * _45732;
                        precise float _45767 = _45741 + ((_201 ? (_44340 ? false : _45757) : (_44340 ? false : (_44399 && _45757))) ? _45762 : _45756);
                        bool _45768 = _44411 && (_45513 != _45526);
                        precise float _45775 = _45749 * _45737;
                        float _45776 = asfloat((_201 ? (_44340 ? false : _45768) : (_44340 ? false : (_44399 && _45768))) ? 3212836864u : 1065353216u);
                        precise float _45777 = _45776 * _45765;
                        bool _45778 = _44411 && (0.0f <= _45729);
                        precise float _45784 = _45776 * _45766;
                        precise float _45785 = _45776 * _45775;
                        precise float _45786 = _45777 * _45777;
                        precise float _45787 = _45729 + ((_201 ? (_44340 ? false : _45778) : (_44340 ? false : (_44399 && _45778))) ? _45762 : _45756);
                        precise float _45788 = _45767 * _45767;
                        precise float _45789 = _45784 * _45784;
                        precise float _45790 = _45789 + _45786;
                        precise float _45791 = _45787 * _45787;
                        precise float _45792 = _45791 + _45788;
                        precise float _45793 = _45785 * _45785;
                        precise float _45794 = _45793 + _45790;
                        precise float _45795 = _45748 * _45748;
                        precise float _45796 = _45795 + _45792;
                        float _45797 = rsqrt(_45794);
                        float _45798 = rsqrt(_45796);
                        precise float _45799 = 1.0f - _45566.w;
                        uint _45800 = asuint(_45799);
                        precise float _45801 = _45767 * _45798;
                        uint _45802 = asuint(_45801);
                        precise float _45803 = _45797 * _45777;
                        precise float _45804 = _45787 * _45798;
                        uint _45805 = asuint(_45804);
                        precise float _45806 = _45748 * _45798;
                        precise float _45808 = _45797 * _45784;
                        precise float _45809 = _45797 * _45785;
                        bool _45810 = 0u == (128u & _45484);
                        bool _45811 = !_45810;
                        uint _46710;
                        uint _46711;
                        uint _46712;
                        uint _46713;
                        uint _46714;
                        uint _46715;
                        uint _46716;
                        uint _46717;
                        uint _46718;
                        if (_201 ? _45811 : (_44399 ? _45811 : true))
                        {
                            _46710 = _148;
                            _46711 = _45484;
                            _46712 = _45213;
                            _46713 = 0u;
                            _46714 = _45217;
                            _46715 = _44748;
                            _46716 = _44746;
                            _46717 = _44744;
                            _46718 = _44326;
                        }
                        else
                        {
                            uint _45826 = 9216u & _45484;
                            float4 _45827 = heap_Texture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((min((((_205 + 1856u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0))), NULL_SLOT)).Load(int3(uint2(_99, _143), 0u));
                            float _45829 = _45827.x;
                            uint _45830 = asuint(_45829);
                            float _45832 = _45827.z;
                            float _45834 = _45827.w;
                            uint _45835 = asuint(_45834);
                            bool _45836 = 0u == _45826;
                            bool _45837 = !_45836;
                            uint _46088;
                            uint _46089;
                            uint _46090;
                            uint _46091;
                            uint _46092;
                            uint _46093;
                            if (_201 ? _45837 : (_44399 ? _45837 : true))
                            {
                                _46088 = _45484;
                                _46089 = asuint(_45806);
                                _46090 = _45213;
                                _46091 = _45215;
                                _46092 = _44550;
                                _46093 = _45826;
                            }
                            else
                            {
                                uint _45840 = 5u & _45484;
                                bool _45841 = 5u != _45840;
                                bool _45842 = !_45841;
                                uint _62936;
                                uint _62938;
                                uint _62940;
                                uint _62942;
                                uint _62944;
                                uint _62946;
                                if (_201 ? _45842 : (_44399 ? _45842 : true))
                                {
                                    _62936 = _45484;
                                    _62938 = _45840;
                                    _62940 = 0u;
                                    _62942 = _45215;
                                    _62944 = _44550;
                                    _62946 = 0u;
                                }
                                else
                                {
                                    uint _45845 = 32769u & _45484;
                                    uint _45847 = 4097u & _45484;
                                    bool _45848 = 32769u != _45845;
                                    bool _45849 = 3u != (3u & _45484);
                                    bool _45850 = 4097u != _45847;
                                    bool _45853 = _45848 ? (_45849 ? (!_45850) : true) : true;
                                    uint _62935;
                                    uint _62937;
                                    uint _62939;
                                    uint _62941;
                                    uint _62943;
                                    uint _62945;
                                    if (_201 ? _45853 : (_44399 ? _45853 : true))
                                    {
                                        _62935 = _45484;
                                        _62937 = _45845;
                                        _62939 = 0u;
                                        _62941 = _45847;
                                        _62943 = _44550;
                                        _62945 = 0u;
                                    }
                                    else
                                    {
                                        uint _45856 = 12u & _45484;
                                        bool _45857 = 12u == _45856;
                                        bool _45858 = !_45857;
                                        uint _45945;
                                        uint _45946;
                                        uint _45947;
                                        if (_201 ? _45858 : (_44399 ? _45858 : true))
                                        {
                                            _45945 = _45856;
                                            _45946 = _44550;
                                            _45947 = 0u;
                                        }
                                        else
                                        {
                                            bool _45864 = !(1u == (1u & (_45484 >> 5u)));
                                            uint _45928;
                                            uint _45929;
                                            if (_201 ? _45864 : (_44399 ? _45864 : true))
                                            {
                                                _45928 = _44550;
                                                _45929 = 0u;
                                            }
                                            else
                                            {
                                                precise float _45867 = 255.0f * _45834;
                                                precise float _45868 = 255.0f * _45832;
                                                uint _45870 = uint(_45868);
                                                bool _45873 = 32767u < ((uint(_45867) << 8u) + _45870);
                                                bool _45874 = !_45873;
                                                uint _45901;
                                                if (_201 ? _45874 : (_44399 ? _45874 : true))
                                                {
                                                    _45901 = 0u;
                                                }
                                                else
                                                {
                                                    uint _45881 = asuint(asfloat(table_lists.Load<uint>((_30100 >> 2u) * 4 + 0)));
                                                    uint _45882 = min(_45881, NULL_SLOT);
                                                    uint _45891 = asuint(asfloat(view_shifts.Load<uint>((min((min(_45881, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                                                    uint _45892 = 1504u + _45891;
                                                    _45901 = asuint(asfloat(heap_ByteAddressBuffer(_45882).Load<uint>((min(((_45892 < _45891) ? 1504u : _45892), 2147483584u) >> 2u) * 4 + 0)));
                                                }
                                                uint _62957;
                                                uint _62958;
                                                if (_201 ? _45873 : (_44399 ? _45873 : true))
                                                {
                                                    _62957 = _45870;
                                                    _62958 = _45901;
                                                }
                                                else
                                                {
                                                    uint _45908 = asuint(asfloat(table_lists.Load<uint>((_30100 >> 2u) * 4 + 0)));
                                                    uint _45909 = min(_45908, NULL_SLOT);
                                                    uint _45918 = asuint(asfloat(view_shifts.Load<uint>((min((min(_45908, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                                                    uint _45919 = 1508u + _45918;
                                                    _62957 = _45870;
                                                    _62958 = asuint(asfloat(heap_ByteAddressBuffer(_45909).Load<uint>((min(((_45919 < _45918) ? 1508u : _45919), 2147483584u) >> 2u) * 4 + 0)));
                                                }
                                                _45928 = _62957;
                                                _45929 = _62958;
                                            }
                                            bool _45939 = _44411 && (_45810 && (_45836 && (_45841 && (_45848 && (_45849 && (_45850 && (_45857 && (0.0f < _45216))))))));
                                            _45945 = (_201 ? (_44340 ? false : _45939) : (_44340 ? false : (_44399 && _45939))) ? (16u | _45484) : _45484;
                                            _45946 = _45928;
                                            _45947 = _45929;
                                        }
                                        uint _46078;
                                        uint _46079;
                                        uint _46080;
                                        uint _46081;
                                        if (_201 ? _45857 : (_44399 ? _45857 : true))
                                        {
                                            _46078 = _45945;
                                            _46079 = _45847;
                                            _46080 = _45947;
                                            _46081 = _45217;
                                        }
                                        else
                                        {
                                            uint _45950 = 10u & _45484;
                                            bool _45951 = 10u == _45950;
                                            bool _45953 = _201 ? _45951 : (_44399 && _45951);
                                            uint _45954 = 16u | _45484;
                                            bool _45956 = 0.0f < _45216;
                                            bool _45965 = _44411 && (_45810 && (_45836 && (_45841 && (_45848 && (_45849 && (_45850 && (_45857 ? false : (_45951 && _45956))))))));
                                            uint _62947;
                                            uint _62948;
                                            uint _62950;
                                            if (_201 ? _45951 : (_44399 ? _45951 : true))
                                            {
                                                _62947 = _45953 ? ((_201 ? (_44340 ? false : _45965) : (_44340 ? false : (_44399 && _45965))) ? (_45953 ? _45954 : _45950) : _45484) : _45950;
                                                _62948 = _45847;
                                                _62950 = _45217;
                                            }
                                            else
                                            {
                                                uint _45974 = 32832u & _45484;
                                                bool _45975 = 32832u != _45974;
                                                bool _45976 = !_45975;
                                                uint _46072;
                                                uint _46073;
                                                uint _46074;
                                                if (_201 ? _45976 : (_44399 ? _45976 : true))
                                                {
                                                    _46072 = _45484;
                                                    _46073 = 0u;
                                                    _46074 = _45847;
                                                }
                                                else
                                                {
                                                    uint _45979 = 4096u & _45484;
                                                    bool _45980 = 0u == _45979;
                                                    bool _45981 = !_45980;
                                                    uint _46044;
                                                    uint _46045;
                                                    uint _46046;
                                                    if (_201 ? _45981 : (_44399 ? _45981 : true))
                                                    {
                                                        _46044 = _45979;
                                                        _46045 = _45974;
                                                        _46046 = _45847;
                                                    }
                                                    else
                                                    {
                                                        uint _45984 = 16u & _45484;
                                                        bool _45985 = 0u == _45984;
                                                        bool _45986 = !_45985;
                                                        uint _46017;
                                                        uint _46018;
                                                        uint _46019;
                                                        if (_201 ? _45986 : (_44399 ? _45986 : true))
                                                        {
                                                            _46017 = _45984;
                                                            _46018 = _45974;
                                                            _46019 = _45847;
                                                        }
                                                        else
                                                        {
                                                            uint _45989 = 16897u & _45484;
                                                            bool _45990 = 0u == _45989;
                                                            bool _45993 = _201 ? _45990 : (_44399 && _45990);
                                                            bool _46008 = _44411 && (_45810 && (_45836 && (_45841 && (_45848 && (_45849 && (_45850 && (_45857 ? false : (_45951 ? false : (_45975 && (_45980 && (_45985 && (_45990 && ((0u != _45484) && _45956)))))))))))));
                                                            bool _46012 = _201 ? (_44340 ? false : _46008) : (_44340 ? false : (_44399 && _46008));
                                                            _46017 = _45993 ? (_46012 ? _45217 : 0u) : 0u;
                                                            _46018 = _45993 ? (_46012 ? (_45993 ? _45954 : _45484) : _45484) : _45484;
                                                            _46019 = _45989;
                                                        }
                                                        uint _62954;
                                                        uint _62955;
                                                        uint _62956;
                                                        if (_201 ? _45985 : (_44399 ? _45985 : true))
                                                        {
                                                            _62954 = _46017;
                                                            _62955 = _46018;
                                                            _62956 = _46019;
                                                        }
                                                        else
                                                        {
                                                            bool _46022 = 27u == _45299;
                                                            bool _46024 = _201 ? _46022 : (_44399 && _46022);
                                                            precise float _46025 = 255.0f * _45216;
                                                            precise float _46039 = 0.066666670143604278564453125f * asfloat(_46024 ? asuint(float((_46024 ? (((_46024 ? uint(asfloat(_46024 ? asuint(_46025) : _46017)) : _46017) >> 4u) & 15u) : _46017) & 255u)) : _46017);
                                                            _62954 = _46024 ? asuint(_46039) : _45217;
                                                            _62955 = _45484;
                                                            _62956 = _46019;
                                                        }
                                                        _46044 = _62954;
                                                        _46045 = _62955;
                                                        _46046 = _62956;
                                                    }
                                                    uint _62951;
                                                    uint _62952;
                                                    uint _62953;
                                                    if (_201 ? _45980 : (_44399 ? _45980 : true))
                                                    {
                                                        _62951 = _46045;
                                                        _62952 = _46044;
                                                        _62953 = _46046;
                                                    }
                                                    else
                                                    {
                                                        bool _46050 = 131088u == (131088u & _45484);
                                                        bool _46052 = _201 ? _46050 : (_44399 && _46050);
                                                        precise float _46053 = 255.0f * _45216;
                                                        precise float _46067 = 0.066666670143604278564453125f * asfloat(_46052 ? asuint(float((_46052 ? (((_46052 ? uint(asfloat(_46052 ? asuint(_46053) : 0u)) : 0u) >> 4u) & 15u) : 0u) & 255u)) : 0u);
                                                        _62951 = _45484;
                                                        _62952 = _46052 ? asuint(_46067) : 0u;
                                                        _62953 = _46046;
                                                    }
                                                    _46072 = _62951;
                                                    _46073 = _62952;
                                                    _46074 = _62953;
                                                }
                                                _62947 = _46072;
                                                _62948 = _46074;
                                                _62950 = _46073;
                                            }
                                            _46078 = _62947;
                                            _46079 = _62948;
                                            _46080 = 0u;
                                            _46081 = _62950;
                                        }
                                        _62935 = _46078;
                                        _62937 = _46078;
                                        _62939 = _46081;
                                        _62941 = _46079;
                                        _62943 = _45946;
                                        _62945 = _46080;
                                    }
                                    _62936 = _62935;
                                    _62938 = _62937;
                                    _62940 = _62939;
                                    _62942 = _62941;
                                    _62944 = _62943;
                                    _62946 = _62945;
                                }
                                _46088 = _62936;
                                _46089 = _62938;
                                _46090 = _62940;
                                _46091 = _62942;
                                _46092 = _62944;
                                _46093 = _62946;
                            }
                            uint _62879;
                            uint _62881;
                            uint _62883;
                            uint _62885;
                            uint _62887;
                            uint _62889;
                            uint _62891;
                            uint _62893;
                            uint _62895;
                            if (_201 ? _45836 : (_44399 ? _45836 : true))
                            {
                                _62879 = _148;
                                _62881 = _46088;
                                _62883 = _46090;
                                _62885 = _46093;
                                _62887 = _46090;
                                _62889 = _44748;
                                _62891 = _44746;
                                _62893 = _44744;
                                _62895 = _44326;
                            }
                            else
                            {
                                precise float _46108 = _44518 * _147;
                                precise float _46109 = _46108 + _145;
                                uint _46110 = uint(_46109);
                                uint _46118 = (1u << (_46110 & 31u)) & asuint(heap_Buffer_float4(min(asuint(asfloat(table_lists.Load<uint>((min((((_205 + 160u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0))), NULL_SLOT)).Load(min((_46110 >> 5u), 134217727u)).x);
                                uint _46119 = 8192u & _46088;
                                bool _46120 = 0u != _46118;
                                bool _46121 = 0u == _46119;
                                bool _46122 = !_46121;
                                uint _46578;
                                uint _46579;
                                uint _46580;
                                uint _46581;
                                uint _46582;
                                uint _46583;
                                uint _46584;
                                uint _46585;
                                uint _46586;
                                uint _46587;
                                uint _46588;
                                uint _46589;
                                uint _46590;
                                uint _46591;
                                uint _46592;
                                if (_201 ? _46122 : (_44399 ? _46122 : true))
                                {
                                    _46578 = _46119;
                                    _46579 = _46088;
                                    _46580 = _46089;
                                    _46581 = _46090;
                                    _46582 = _45217;
                                    _46583 = _46092;
                                    _46584 = _46093;
                                    _46585 = _45805;
                                    _46586 = _45802;
                                    _46587 = _45830;
                                    _46588 = _45835;
                                    _46589 = _44748;
                                    _46590 = _44746;
                                    _46591 = _44744;
                                    _46592 = _44326;
                                }
                                else
                                {
                                    bool _46127 = 1u == (1u & (_46088 >> 10u));
                                    bool _46128 = !_46127;
                                    uint _62907;
                                    uint _62908;
                                    uint _62909;
                                    uint _62911;
                                    uint _62912;
                                    uint _62913;
                                    uint _62914;
                                    uint _62915;
                                    uint _62916;
                                    uint _62917;
                                    uint _62918;
                                    uint _62919;
                                    uint _62920;
                                    uint _62921;
                                    if (_201 ? _46128 : (_44399 ? _46128 : true))
                                    {
                                        _62907 = 0u;
                                        _62908 = _46088;
                                        _62909 = _46089;
                                        _62911 = 0u;
                                        _62912 = _46092;
                                        _62913 = 0u;
                                        _62914 = _45805;
                                        _62915 = _45802;
                                        _62916 = _45830;
                                        _62917 = _45835;
                                        _62918 = _44748;
                                        _62919 = _44746;
                                        _62920 = _44744;
                                        _62921 = _44326;
                                    }
                                    else
                                    {
                                        uint _46135 = asuint(asfloat(table_lists.Load<uint>((_30100 >> 2u) * 4 + 0)));
                                        uint _46136 = min(_46135, NULL_SLOT);
                                        uint _46145 = asuint(asfloat(view_shifts.Load<uint>((min((min(_46135, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                                        precise float _46146 = 255.0f * _45827.y;
                                        precise float _46147 = 255.0f * _45829;
                                        precise float _46149 = 255.0f * asfloat(_46092);
                                        uint _46150 = uint(_46146);
                                        uint _46156 = ((_46150 << 8u) & 1792u) | uint(_46147);
                                        uint _46160 = 1500u + _46145;
                                        bool _46173 = _44411 && (_45810 && (_45836 ? false : (_46121 && (_46127 && (0u == (8u & _46150))))));
                                        bool _46180 = !(2047u != _46156);
                                        uint _46383;
                                        uint _46384;
                                        uint _46385;
                                        uint _46386;
                                        uint _46387;
                                        uint _46388;
                                        uint _46389;
                                        uint _46390;
                                        uint _46391;
                                        uint _46392;
                                        uint _46393;
                                        uint _46394;
                                        uint _46395;
                                        if (_201 ? _46180 : (_44399 ? _46180 : true))
                                        {
                                            _46383 = 1065353216u;
                                            _46384 = 0u;
                                            _46385 = 0u;
                                            _46386 = 0u;
                                            _46387 = 0u;
                                            _46388 = 0u;
                                            _46389 = 0u;
                                            _46390 = 1065353216u;
                                            _46391 = _44748;
                                            _46392 = _44746;
                                            _46393 = _44744;
                                            _46394 = 1065353216u;
                                            _46395 = _44326;
                                        }
                                        else
                                        {
                                            uint _46191 = asuint(asfloat(table_lists.Load<uint>((min((((_205 + 480u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                                            uint _46192 = min(_46191, NULL_SLOT);
                                            uint _46201 = asuint(asfloat(view_shifts.Load<uint>((min((min(_46191, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                                            uint _46202 = _46156 * 32u;
                                            uint _46203 = _46202 + _46201;
                                            uint _46207 = min(((_46203 < _46201) ? _46202 : _46203), 2147483584u) >> 2u;
                                            float3 _46217 = asfloat(uint3(heap_ByteAddressBuffer(_46192).Load<uint>(_46207 * 4 + 0), heap_ByteAddressBuffer(_46192).Load<uint>((_46207 + 1u) * 4 + 0), heap_ByteAddressBuffer(_46192).Load<uint>((_46207 + 2u) * 4 + 0)));
                                            float _46218 = _46217.x;
                                            float _46219 = _46217.y;
                                            float _46220 = _46217.z;
                                            uint _46221 = _46202 + 12u;
                                            uint _46222 = _46221 + _46201;
                                            uint _46226 = min(((_46222 < _46201) ? _46221 : _46222), 2147483584u) >> 2u;
                                            float3 _46236 = asfloat(uint3(heap_ByteAddressBuffer(_46192).Load<uint>(_46226 * 4 + 0), heap_ByteAddressBuffer(_46192).Load<uint>((_46226 + 1u) * 4 + 0), heap_ByteAddressBuffer(_46192).Load<uint>((_46226 + 2u) * 4 + 0)));
                                            float _46237 = _46236.x;
                                            uint _46238 = asuint(_46237);
                                            float _46239 = _46236.y;
                                            uint _46240 = asuint(_46239);
                                            float _46241 = _46236.z;
                                            uint _46242 = asuint(_46241);
                                            precise float _46243 = _46219 * _46239;
                                            precise float _46244 = _46218 * _46237;
                                            precise float _46245 = _46244 + _46243;
                                            precise float _46246 = _46220 * _46241;
                                            precise float _46247 = _46246 + _46245;
                                            precise float _46248 = (-0.0f) - _46239;
                                            precise float _46249 = _46248 * _46247;
                                            precise float _46250 = _46249 + _46219;
                                            precise float _46251 = (-0.0f) - _46237;
                                            precise float _46252 = _46251 * _46247;
                                            precise float _46253 = _46252 + _46218;
                                            precise float _46254 = (-0.0f) - _46241;
                                            precise float _46255 = _46254 * _46247;
                                            precise float _46256 = _46255 + _46220;
                                            precise float _46257 = _46250 * _46250;
                                            precise float _46258 = _46253 * _46253;
                                            precise float _46259 = _46258 + _46257;
                                            precise float _46260 = _46256 * _46256;
                                            precise float _46261 = _46260 + _46259;
                                            float _46262 = rsqrt(_46261);
                                            uint _46263 = asuint(_46262);
                                            precise float _46264 = _46250 * _46262;
                                            uint _46265 = asuint(_46264);
                                            precise float _46266 = _46256 * _46262;
                                            uint _46267 = asuint(_46266);
                                            precise float _46268 = _46218 * _46241;
                                            precise float _46269 = _46253 * _46262;
                                            uint _46270 = asuint(_46269);
                                            precise float _46271 = _46220 * _46239;
                                            precise float _46272 = (-0.0f) - _46268;
                                            precise float _46273 = _46220 * _46237;
                                            precise float _46274 = _46273 + _46272;
                                            precise float _46275 = (-0.0f) - _46271;
                                            precise float _46276 = _46219 * _46241;
                                            precise float _46277 = _46276 + _46275;
                                            precise float _46278 = _46219 * _46237;
                                            precise float _46279 = _46274 * _46274;
                                            precise float _46280 = (-0.0f) - _46278;
                                            precise float _46281 = _46218 * _46239;
                                            precise float _46282 = _46281 + _46280;
                                            precise float _46283 = _46277 * _46277;
                                            precise float _46284 = _46283 + _46279;
                                            precise float _46285 = _46282 * _46282;
                                            precise float _46286 = _46285 + _46284;
                                            float _46287 = rsqrt(_46286);
                                            precise float _46288 = _46287 * _46274;
                                            uint _46289 = asuint(_46288);
                                            precise float _46290 = _46287 * _46277;
                                            uint _46291 = asuint(_46290);
                                            precise float _46292 = _46287 * _46282;
                                            uint _46293 = asuint(_46292);
                                            bool _46295 = !(1.0f > _45832);
                                            uint _62922;
                                            uint _62923;
                                            uint _62924;
                                            uint _62925;
                                            uint _62926;
                                            uint _62927;
                                            uint _62928;
                                            uint _62929;
                                            uint _62930;
                                            uint _62931;
                                            uint _62932;
                                            uint _62933;
                                            uint _62934;
                                            if (_201 ? _46295 : (_44399 ? _46295 : true))
                                            {
                                                _62922 = _46270;
                                                _62923 = _46267;
                                                _62924 = _46265;
                                                _62925 = _46291;
                                                _62926 = _46293;
                                                _62927 = _46238;
                                                _62928 = _46240;
                                                _62929 = _46242;
                                                _62930 = _44748;
                                                _62931 = _44746;
                                                _62932 = _44744;
                                                _62933 = _46289;
                                                _62934 = _46263;
                                            }
                                            else
                                            {
                                                precise float _46298 = 1.0f - _45832;
                                                uint _46307 = asuint(asfloat(table_lists.Load<uint>((min((((_205 + 2112u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                                                bool _46309 = (_46307 >> 31u) != 0u;
                                                uint _46313 = min((_46309 ? HEAP_VIEW_SLOT : _46307), NULL_SLOT);
                                                uint _46317 = min(((_46309 ? (_46307 << 4u) : 0u) + 48u), 2147483584u) >> 2u;
                                                float4 _46325 = asfloat(uint4(_917, _917, heap_ByteAddressBuffer(_46313).Load<uint>((_46317 + 2u) * 4 + 0), heap_ByteAddressBuffer(_46313).Load<uint>((_46317 + 3u) * 4 + 0)));
                                                float _46326 = _46325.z;
                                                float _46327 = _46325.w;
                                                precise float _46341 = _46327 * asfloat(_46090);
                                                precise float _46343 = _46327 * asfloat(_46091);
                                                float4 _46346 = heap_Texture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((min((((_205 + 704u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0))), NULL_SLOT)).SampleLevel(_63, float2(_46341, _46343), 0.0f);
                                                precise float _46350 = _46346.y * 2.0f;
                                                precise float _46351 = _46350 + (-1.0f);
                                                precise float _46352 = _46346.x * 2.0f;
                                                precise float _46353 = _46352 + (-1.0f);
                                                precise float _46354 = _46326 * _46351;
                                                precise float _46355 = _46326 * _46353;
                                                precise float _46356 = _46288 * _46354;
                                                precise float _46357 = _46290 * _46354;
                                                precise float _46358 = _46292 * _46354;
                                                precise float _46359 = _46264 * _46355;
                                                precise float _46360 = _46359 + _46356;
                                                precise float _46361 = _46269 * _46355;
                                                precise float _46362 = _46361 + _46357;
                                                precise float _46363 = _46266 * _46355;
                                                precise float _46364 = _46363 + _46358;
                                                precise float _46365 = _46298 * _46360;
                                                precise float _46366 = _46365 + _44745;
                                                precise float _46367 = _46298 * _46362;
                                                precise float _46368 = _46367 + _44747;
                                                precise float _46369 = _46298 * _46364;
                                                precise float _46370 = _46369 + _44743;
                                                precise float _46371 = _46366 * _46366;
                                                precise float _46372 = _46368 * _46368;
                                                precise float _46373 = _46372 + _46371;
                                                precise float _46374 = _46370 * _46370;
                                                precise float _46375 = _46374 + _46373;
                                                float _46376 = rsqrt(_46375);
                                                precise float _46377 = _46376 * _46366;
                                                precise float _46379 = _46376 * _46368;
                                                precise float _46381 = _46376 * _46370;
                                                _62922 = _46270;
                                                _62923 = _46267;
                                                _62924 = _46265;
                                                _62925 = _46291;
                                                _62926 = _46293;
                                                _62927 = _46238;
                                                _62928 = _46240;
                                                _62929 = _46242;
                                                _62930 = asuint(_46379);
                                                _62931 = asuint(_46377);
                                                _62932 = asuint(_46381);
                                                _62933 = _46289;
                                                _62934 = _46263;
                                            }
                                            _46383 = _62922;
                                            _46384 = _62923;
                                            _46385 = _62924;
                                            _46386 = _62925;
                                            _46387 = _62926;
                                            _46388 = _62927;
                                            _46389 = _62928;
                                            _46390 = _62929;
                                            _46391 = _62930;
                                            _46392 = _62931;
                                            _46393 = _62932;
                                            _46394 = _62933;
                                            _46395 = _62934;
                                        }
                                        float _46396 = asfloat(_46392);
                                        precise float _46397 = _45801 - _46396;
                                        float _46398 = asfloat(_46391);
                                        precise float _46399 = _45804 - _46398;
                                        float _46401 = asfloat(_46393);
                                        precise float _46402 = asfloat(_46089) - _46401;
                                        float _46403 = asfloat((_201 ? (_44340 ? false : _46173) : (_44340 ? false : (_44399 && _46173))) ? asuint(_45832) : 0u);
                                        precise float _46405 = _45799 * _46397;
                                        precise float _46406 = _46405 + _46396;
                                        precise float _46407 = _45799 * _46399;
                                        precise float _46408 = _46407 + _46398;
                                        precise float _46409 = _45799 * _46402;
                                        precise float _46410 = _46409 + _46401;
                                        precise float _46412 = _46406 * _46406;
                                        precise float _46413 = _46408 * _46408;
                                        precise float _46414 = _46413 + _46412;
                                        precise float _46415 = _46410 * _46410;
                                        precise float _46416 = _46415 + _46414;
                                        float _46417 = rsqrt(_46416);
                                        precise float _46418 = _46408 * _46417;
                                        precise float _46420 = _46406 * _46417;
                                        precise float _46422 = _46410 * _46417;
                                        bool _46424 = (0.01960784383118152618408203125f < _46403) ? _46180 : true;
                                        uint _46558;
                                        uint _46559;
                                        uint _46560;
                                        uint _46561;
                                        uint _46562;
                                        uint _46563;
                                        if (_201 ? _46424 : (_44399 ? _46424 : true))
                                        {
                                            _46558 = _46156;
                                            _46559 = _46386;
                                            _46560 = 1u | _46088;
                                            _46561 = _44748;
                                            _46562 = _44746;
                                            _46563 = _44744;
                                        }
                                        else
                                        {
                                            precise float _46428 = asfloat(_46091) * 2.0f;
                                            precise float _46429 = _46428 + (-1.0f);
                                            precise float _46431 = asfloat(_46090) * 2.0f;
                                            precise float _46432 = _46431 + (-1.0f);
                                            precise float _46434 = _46429 * asfloat(_46394);
                                            precise float _46435 = _46429 * _46429;
                                            precise float _46437 = _46429 * asfloat(_46386);
                                            precise float _46439 = _46429 * asfloat(_46387);
                                            precise float _46441 = _46432 * asfloat(_46385);
                                            precise float _46442 = _46441 + _46434;
                                            precise float _46443 = _46432 * _46432;
                                            precise float _46444 = _46443 + _46435;
                                            precise float _46446 = _46432 * asfloat(_46383);
                                            precise float _46447 = _46446 + _46437;
                                            precise float _46450 = _46432 * asfloat(_46384);
                                            precise float _46451 = _46450 + _46439;
                                            precise float _46452 = _46442 * _46442;
                                            uint _46463 = asuint(asfloat(table_lists.Load<uint>((min((((_205 + 2112u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                                            bool _46465 = (_46463 >> 31u) != 0u;
                                            uint _46469 = min((_46465 ? HEAP_VIEW_SLOT : _46463), NULL_SLOT);
                                            uint _46473 = min(((_46465 ? (_46463 << 4u) : 0u) + 80u), 2147483584u) >> 2u;
                                            float3 _46483 = asfloat(uint3(heap_ByteAddressBuffer(_46469).Load<uint>(_46473 * 4 + 0), heap_ByteAddressBuffer(_46469).Load<uint>((_46473 + 1u) * 4 + 0), heap_ByteAddressBuffer(_46469).Load<uint>((_46473 + 2u) * 4 + 0)));
                                            float _46485 = _46483.y;
                                            precise float _46487 = _46447 * _46447;
                                            precise float _46488 = _46487 + _46452;
                                            precise float _46489 = _46451 * _46451;
                                            precise float _46490 = _46489 + _46488;
                                            precise float _46492 = sqrt(_46444) * _46483.x;
                                            precise float _46494 = (-0.0f) - rsqrt(_46490);
                                            float _46495 = asfloat(_46389);
                                            precise float _46496 = (-0.0f) - _46495;
                                            precise float _46497 = _46442 * _46494;
                                            precise float _46498 = _46497 + _46496;
                                            float _46499 = asfloat(_46388);
                                            precise float _46500 = (-0.0f) - _46499;
                                            precise float _46501 = _46447 * _46494;
                                            precise float _46502 = _46501 + _46500;
                                            float _46503 = asfloat(_46390);
                                            precise float _46504 = (-0.0f) - _46503;
                                            precise float _46505 = _46451 * _46494;
                                            precise float _46506 = _46505 + _46504;
                                            precise float _46508 = _46485 * _46498;
                                            precise float _46509 = _46508 + _46495;
                                            precise float _46510 = _46485 * _46502;
                                            precise float _46511 = _46510 + _46499;
                                            precise float _46512 = _46485 * _46506;
                                            precise float _46513 = _46512 + _46503;
                                            precise float _46514 = _46495 - _46509;
                                            precise float _46515 = _46499 - _46511;
                                            precise float _46516 = _46483.z * log2(clamp(_46492, 0.0f, 1.0f));
                                            float _46517 = exp2(_46516);
                                            precise float _46518 = _46514 * _46517;
                                            precise float _46519 = _46518 + _46509;
                                            precise float _46520 = _46503 - _46513;
                                            precise float _46521 = _46515 * _46517;
                                            precise float _46522 = _46521 + _46511;
                                            precise float _46523 = _46519 * _46519;
                                            precise float _46524 = _46520 * _46517;
                                            precise float _46525 = _46524 + _46513;
                                            precise float _46526 = _46522 * _46522;
                                            precise float _46527 = _46526 + _46523;
                                            precise float _46528 = _46525 * _46525;
                                            precise float _46529 = _46528 + _46527;
                                            float _46530 = rsqrt(_46529);
                                            precise float _46531 = (-0.0f) - _44745;
                                            precise float _46532 = _46519 * _46530;
                                            precise float _46533 = _46532 + _46531;
                                            precise float _46534 = (-0.0f) - _44747;
                                            precise float _46535 = _46522 * _46530;
                                            precise float _46536 = _46535 + _46534;
                                            precise float _46537 = _46525 * _46530;
                                            precise float _46538 = _46537 + _44762;
                                            precise float _46539 = _46403 * _46533;
                                            precise float _46540 = _46539 + _44745;
                                            precise float _46542 = _46403 * _46536;
                                            precise float _46543 = _46542 + _44747;
                                            precise float _46544 = _46403 * _46538;
                                            precise float _46545 = _46544 + _44743;
                                            precise float _46546 = _46540 * _46540;
                                            precise float _46547 = _46543 * _46543;
                                            precise float _46548 = _46547 + _46546;
                                            precise float _46549 = _46545 * _46545;
                                            precise float _46550 = _46549 + _46548;
                                            float _46551 = rsqrt(_46550);
                                            precise float _46552 = _46551 * _46543;
                                            precise float _46554 = _46551 * _46540;
                                            precise float _46556 = _46551 * _46545;
                                            _46558 = asuint(_46540);
                                            _46559 = asuint(_46447);
                                            _46560 = 2053u | _46088;
                                            _46561 = asuint(_46552);
                                            _46562 = asuint(_46554);
                                            _46563 = asuint(_46556);
                                        }
                                        _62907 = (uint(_46149) >> 6u) & 1u;
                                        _62908 = _46560;
                                        _62909 = asuint(_46422);
                                        _62911 = _45800;
                                        _62912 = _46558;
                                        _62913 = asuint(asfloat(heap_ByteAddressBuffer(_46136).Load<uint>((min(((_46160 < _46145) ? 1500u : _46160), 2147483584u) >> 2u) * 4 + 0)));
                                        _62914 = asuint(_46418);
                                        _62915 = asuint(_46420);
                                        _62916 = _46559;
                                        _62917 = _46388;
                                        _62918 = _46561;
                                        _62919 = _46562;
                                        _62920 = _46563;
                                        _62921 = _46395;
                                    }
                                    _46578 = _62907;
                                    _46579 = _62908;
                                    _46580 = _62909;
                                    _46581 = 0u;
                                    _46582 = _62911;
                                    _46583 = _62912;
                                    _46584 = _62913;
                                    _46585 = _62914;
                                    _46586 = _62915;
                                    _46587 = _62916;
                                    _46588 = _62917;
                                    _46589 = _62918;
                                    _46590 = _62919;
                                    _46591 = _62920;
                                    _46592 = _62921;
                                }
                                uint _46655;
                                uint _46656;
                                uint _46657;
                                uint _46658;
                                uint _46659;
                                uint _46660;
                                uint _46661;
                                uint _46662;
                                uint _46663;
                                uint _46664;
                                uint _46665;
                                if (_201 ? _46121 : (_44399 ? _46121 : true))
                                {
                                    _46655 = _46578;
                                    _46656 = _46579;
                                    _46657 = _46580;
                                    _46658 = _46581;
                                    _46659 = _46582;
                                    _46660 = _46584;
                                    _46661 = _46585;
                                    _46662 = _46586;
                                    _46663 = _46589;
                                    _46664 = _46590;
                                    _46665 = _46591;
                                }
                                else
                                {
                                    precise float _46596 = 255.0f * asfloat(_46587);
                                    bool _46599 = _44411 && (_45810 && (_45836 ? false : _46120));
                                    uint _46605 = 16u | _46579;
                                    uint _46606 = uint(_46596);
                                    uint _46607 = 127u & _46606;
                                    bool _46610 = 0u != ((_46606 & 128u) | _46118);
                                    bool _46612 = _201 ? _46610 : (_44399 && _46610);
                                    precise float _46614 = 255.0f * asfloat(_46583);
                                    uint _46622 = _46612 ? (((_46612 ? uint(asfloat(_46612 ? asuint(_46614) : 0u)) : 0u) >> 6u) & 1u) : 0u;
                                    bool _46623 = !_46120;
                                    uint _62896;
                                    uint _62897;
                                    uint _62898;
                                    uint _62899;
                                    uint _62900;
                                    uint _62901;
                                    uint _62902;
                                    uint _62903;
                                    uint _62904;
                                    uint _62905;
                                    uint _62906;
                                    if (_201 ? _46623 : (_44399 ? _46623 : true))
                                    {
                                        _62896 = _46622;
                                        _62897 = _46605;
                                        _62898 = _46580;
                                        _62899 = _46588;
                                        _62900 = 0u;
                                        _62901 = _46607;
                                        _62902 = _46585;
                                        _62903 = _46586;
                                        _62904 = _44748;
                                        _62905 = _44746;
                                        _62906 = _44744;
                                    }
                                    else
                                    {
                                        precise float _46627 = asfloat(_46586) - _44745;
                                        precise float _46629 = asfloat(_46585) - _44747;
                                        precise float _46631 = asfloat(_46580) - _44743;
                                        float _46632 = asfloat((_201 ? (_44340 ? false : _46599) : (_44340 ? false : (_44399 && _46599))) ? _45800 : 0u);
                                        precise float _46633 = _46627 * _46632;
                                        precise float _46634 = _46633 + _44745;
                                        precise float _46635 = _46629 * _46632;
                                        precise float _46636 = _46635 + _44747;
                                        precise float _46637 = _46631 * _46632;
                                        precise float _46638 = _46637 + _44743;
                                        precise float _46639 = _46634 * _46634;
                                        precise float _46640 = _46636 * _46636;
                                        precise float _46641 = _46640 + _46639;
                                        precise float _46642 = _46638 * _46638;
                                        precise float _46643 = _46642 + _46641;
                                        float _46644 = rsqrt(_46643);
                                        precise float _46645 = _46636 * _46644;
                                        precise float _46647 = _46634 * _46644;
                                        precise float _46649 = _46638 * _46644;
                                        _62896 = _46622;
                                        _62897 = _46605;
                                        _62898 = asuint(_46649);
                                        _62899 = _46588;
                                        _62900 = _45800;
                                        _62901 = _46607;
                                        _62902 = asuint(_46645);
                                        _62903 = asuint(_46647);
                                        _62904 = _44748;
                                        _62905 = _44746;
                                        _62906 = _44744;
                                    }
                                    _46655 = _62896;
                                    _46656 = _62897;
                                    _46657 = _62898;
                                    _46658 = _62899;
                                    _46659 = _62900;
                                    _46660 = _62901;
                                    _46661 = _62902;
                                    _46662 = _62903;
                                    _46663 = _62904;
                                    _46664 = _62905;
                                    _46665 = _62906;
                                }
                                bool _46671 = (0u != _46655) ? (!(0u != ((_46656 & 1024u) | _46118))) : true;
                                uint _62878;
                                uint _62880;
                                uint _62882;
                                uint _62884;
                                uint _62886;
                                uint _62888;
                                uint _62890;
                                uint _62892;
                                uint _62894;
                                if (_201 ? _46671 : (_44399 ? _46671 : true))
                                {
                                    _62878 = _46655;
                                    _62880 = _46656;
                                    _62882 = _46658;
                                    _62884 = _46660;
                                    _62886 = _46658;
                                    _62888 = _46663;
                                    _62890 = _46664;
                                    _62892 = _46665;
                                    _62894 = _46592;
                                }
                                else
                                {
                                    float _46675 = asfloat(_46664);
                                    precise float _46676 = asfloat(_46662) - _46675;
                                    float _46678 = asfloat(_46663);
                                    precise float _46679 = asfloat(_46661) - _46678;
                                    float _46680 = asfloat(_46659);
                                    precise float _46681 = _46676 * _46680;
                                    precise float _46682 = _46681 + _46675;
                                    float _46684 = asfloat(_46665);
                                    precise float _46685 = asfloat(_46657) - _46684;
                                    precise float _46686 = _46679 * _46680;
                                    precise float _46687 = _46686 + _46678;
                                    precise float _46688 = _46682 * _46682;
                                    precise float _46689 = _46685 * _46680;
                                    precise float _46690 = _46689 + _46684;
                                    precise float _46691 = _46687 * _46687;
                                    precise float _46692 = _46691 + _46688;
                                    precise float _46693 = _46690 * _46690;
                                    precise float _46694 = _46693 + _46692;
                                    float _46695 = rsqrt(_46694);
                                    precise float _46696 = _46687 * _46695;
                                    precise float _46698 = _46682 * _46695;
                                    precise float _46700 = _46690 * _46695;
                                    _62878 = _46655;
                                    _62880 = _46656;
                                    _62882 = _46658;
                                    _62884 = _46660;
                                    _62886 = _46658;
                                    _62888 = asuint(_46696);
                                    _62890 = asuint(_46698);
                                    _62892 = asuint(_46700);
                                    _62894 = _46592;
                                }
                                _62879 = _62878;
                                _62881 = _62880;
                                _62883 = _62882;
                                _62885 = _62884;
                                _62887 = _62886;
                                _62889 = _62888;
                                _62891 = _62890;
                                _62893 = _62892;
                                _62895 = _62894;
                            }
                            _46710 = _62879;
                            _46711 = _62881;
                            _46712 = _62883;
                            _46713 = _62885;
                            _46714 = _62887;
                            _46715 = _62889;
                            _46716 = _62891;
                            _46717 = _62893;
                            _46718 = _62895;
                        }
                        precise float _46719 = _45289 * _44745;
                        float _46720 = asfloat(_46714);
                        precise float _46722 = _45286 * _44747;
                        precise float _46723 = _46722 + _46719;
                        precise float _46724 = _45297 * _44743;
                        precise float _46725 = _46724 + _46723;
                        bool _46729 = _44411 && ((0.0f == _46720) ? (!(0.0f >= _46725)) : true);
                        uint _58366;
                        uint _58367;
                        uint _58368;
                        bool _62114;
                        bool _64894;
                        if (countbits(WaveActiveBallot(_201 ? (_44340 ? false : _46729) : (_44340 ? false : (_44399 && _46729))).x) != 0u)
                        {
                            precise float _46739 = _45803 * asfloat(_46716);
                            bool _46741 = 0.0f < _46720;
                            bool _46742 = 5u != _44692;
                            precise float _46744 = _45808 * asfloat(_46715);
                            precise float _46745 = _46744 + _46739;
                            float _46746 = asfloat(2147483647u & asuint(_44721));
                            precise float _46747 = 0.5f * _46746;
                            precise float _46750 = _45809 * asfloat(_46717);
                            precise float _46751 = _46750 + _46745;
                            precise float _46752 = 0.004999999888241291046142578125f * _46747;
                            precise float _46753 = _46752 + 0.0f;
                            precise float _46755 = _46751 * _46751;
                            bool _46758 = _44411 && (_46741 && (_46742 && (0u == (3104u & _46711))));
                            bool _46764 = _44411 && _44693;
                            bool _46768 = _201 ? (_44340 ? false : _46764) : (_44340 ? false : (_44399 && _46764));
                            uint _46769 = _46768 ? 0u : asuint(_46753);
                            precise float _46770 = (-0.0f) - _46755;
                            precise float _46771 = _46770 * _46755;
                            precise float _46772 = _46771 + 1.0f;
                            float _46774 = asfloat((_201 ? (_44340 ? false : _46758) : (_44340 ? false : (_44399 && _46758))) ? 1000593162u : 981668463u);
                            precise float _46775 = _45128 * _46774;
                            precise float _46776 = _46775 + _46774;
                            uint _46781 = asuint(asfloat(table_lists.Load<uint>((_30863 >> 2u) * 4 + 0)));
                            bool _46783 = (_46781 >> 31u) != 0u;
                            uint _46787 = min((_46783 ? HEAP_VIEW_SLOT : _46781), NULL_SLOT);
                            uint _46791 = min(((_46783 ? (_46781 << 4u) : 0u) + 256u), 2147483584u) >> 2u;
                            float2 _46798 = asfloat(uint2(heap_ByteAddressBuffer(_46787).Load<uint>(_46791 * 4 + 0), heap_ByteAddressBuffer(_46787).Load<uint>((_46791 + 1u) * 4 + 0)));
                            float _46799 = _46798.x;
                            precise float _46801 = clamp(_46772, 0.0f, 1.0f) * _46776;
                            uint _46802 = asuint(_46801);
                            float _46810 = (((_46802 | _46769) & 2147483647u) == 0u) ? asfloat(_46802 & _46769) : max(_46801, asfloat(_46769));
                            precise float _46811 = _44747 * _46810;
                            precise float _46812 = _46811 + _44741;
                            uint _46813 = asuint(_46812);
                            precise float _46814 = _44745 * _46810;
                            precise float _46815 = _46814 + _44739;
                            uint _46816 = asuint(_46815);
                            precise float _46817 = _44743 * _46810;
                            precise float _46818 = _46817 + _44734;
                            uint _46819 = asuint(_46818);
                            bool _46820 = _44411 && _45051;
                            uint _46825 = (_201 ? (_44340 ? false : _46820) : (_44340 ? false : (_44399 && _46820))) ? 16u : 32u;
                            bool _46826 = _46799 <= _46746;
                            bool _46827 = !_46826;
                            uint _46953;
                            if (_201 ? _46827 : (_44399 ? _46827 : true))
                            {
                                _46953 = _46825;
                            }
                            else
                            {
                                uint _46834 = asuint(asfloat(table_lists.Load<uint>((_30100 >> 2u) * 4 + 0)));
                                uint _46835 = min(_46834, NULL_SLOT);
                                uint _46844 = asuint(asfloat(view_shifts.Load<uint>((min((min(_46834, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                                uint _46845 = 1532u + _46844;
                                uint _46854 = 1536u + _46844;
                                uint _46863 = 1520u + _46844;
                                precise float _46876 = 0.3333333432674407958984375f * float(asuint(asfloat(heap_ByteAddressBuffer(_46835).Load<uint>((min(((_46854 < _46844) ? 1536u : _46854), 2147483584u) >> 2u) * 4 + 0))) + _143);
                                precise float _46877 = 0.3333333432674407958984375f * float(asuint(asfloat(heap_ByteAddressBuffer(_46835).Load<uint>((min(((_46845 < _46844) ? 1532u : _46845), 2147483584u) >> 2u) * 4 + 0))) + _99);
                                float _46878 = frac(_46876);
                                float _46880 = (_46878 >= 1.0f) ? 0.999999940395355224609375f : _46878;
                                precise float _46881 = (-0.0f) - _46876;
                                bool _46884 = _44411 && (_46826 && (_46876 >= _46881));
                                precise float _46889 = (-0.0f) - _46880;
                                float _46891 = frac(_46877);
                                float _46893 = (_46891 >= 1.0f) ? 0.999999940395355224609375f : _46891;
                                precise float _46894 = (-0.0f) - _46877;
                                precise float _46896 = 3.0f * ((_201 ? (_44340 ? false : _46884) : (_44340 ? false : (_44399 && _46884))) ? _46880 : _46889);
                                bool _46898 = _44411 && (_46826 && (_46877 >= _46894));
                                precise float _46903 = (-0.0f) - _46893;
                                precise float _46905 = 3.0f * _46896;
                                precise float _46906 = 3.0f * ((_201 ? (_44340 ? false : _46898) : (_44340 ? false : (_44399 && _46898))) ? _46893 : _46903);
                                precise float _46907 = _46906 + _46905;
                                uint _46909 = asuint(asfloat(heap_ByteAddressBuffer(_46835).Load<uint>((min(((_46863 < _46844) ? 1520u : _46863), 2147483584u) >> 2u) * 4 + 0))) + uint(int(_46907));
                                uint _46914 = uint((954437177ull * uint64_t(_46909)) >> 32ull) >> 1u;
                                uint _46917 = _46909 - ((_46914 << 3u) + _46914);
                                bool _46918 = 0u != _46917;
                                bool _46920 = _201 ? _46918 : (_44399 && _46918);
                                precise float _46935 = 0.100000001490116119384765625f * asfloat(_46920 ? asuint(float((_46920 ? ((407331666u >> ((_46920 ? (28u & (_46920 ? ((_46917 << 2u) + 28u) : 1063675494u)) : 1063675494u) & 31u)) & 15u) : 1063675494u) & 255u)) : 1063675494u);
                                precise float _46938 = _46798.y - _46799;
                                precise float _46939 = _46746 - _46799;
                                precise float _46940 = 1.0f / _46938;
                                precise float _46941 = _46939 * _46940;
                                bool _46946 = _44411 && (_46826 && (asfloat(_46920 ? asuint(_46935) : 1063675494u) > clamp(_46941, 0.0f, 1.0f)));
                                _46953 = ((_201 ? (_44340 ? false : _46946) : (_44340 ? false : (_44399 && _46946))) ? 0u : 128u) | _46825;
                            }
                            bool _46954 = 0.0f > _46725;
                            bool _46957 = _46741 ? (_46742 ? (!_46954) : true) : true;
                            uint _47115;
                            uint _47116;
                            uint _47117;
                            uint _47118;
                            if (_201 ? _46957 : (_44399 ? _46957 : true))
                            {
                                _47115 = _46813;
                                _47116 = _46816;
                                _47117 = _46819;
                                _47118 = _46712;
                            }
                            else
                            {
                                bool _46960 = 0u == _44692;
                                bool _46961 = !_46960;
                                uint _47038;
                                if (_201 ? _46961 : (_44399 ? _46961 : true))
                                {
                                    _47038 = 0u;
                                }
                                else
                                {
                                    uint _46972 = asuint(asfloat(table_lists.Load<uint>((min((((_205 + 608u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                                    uint _46973 = min(_46972, NULL_SLOT);
                                    uint _46982 = asuint(asfloat(view_shifts.Load<uint>((min((min(_46972, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                                    uint _46984 = (((uint(_45187) << 8u) | uint(_45188)) * 48u) + 12u;
                                    uint _46985 = _46984 + _46982;
                                    uint _47002 = asuint(asfloat(table_lists.Load<uint>((min((((_205 + 96u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                                    uint _47003 = min(_47002, NULL_SLOT);
                                    uint _47012 = asuint(asfloat(view_shifts.Load<uint>((min((min(_47002, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                                    uint _47015 = ((asuint(asfloat(heap_ByteAddressBuffer(_46973).Load<uint>((min(((_46985 < _46982) ? _46984 : _46985), 2147483584u) >> 2u) * 4 + 0))) >> 16u) * 32u) + 24u;
                                    uint _47016 = _47015 + _47012;
                                    bool _47032 = _44411 && (_46741 && (_46742 && (_46954 && (_46960 && (1u == (1u & (asuint(asfloat(heap_ByteAddressBuffer(_47003).Load<uint>((min(((_47016 < _47012) ? _47015 : _47016), 2147483584u) >> 2u) * 4 + 0))) >> 20u)))))));
                                    _47038 = (_201 ? (_44340 ? false : _47032) : (_44340 ? false : (_44399 && _47032))) ? 4294967295u : 0u;
                                }
                                bool _47039 = 4294967295u == _47038;
                                uint _62874;
                                uint _62875;
                                uint _62876;
                                uint _62877;
                                if (_201 ? _47039 : (_44399 ? _47039 : true))
                                {
                                    _62874 = _46813;
                                    _62875 = _46816;
                                    _62876 = _46819;
                                    _62877 = _46712;
                                }
                                else
                                {
                                    bool _47044 = !(0u != _46713);
                                    uint _47102;
                                    if (_201 ? _47044 : (_44399 ? _47044 : true))
                                    {
                                        _47102 = _46768 ? 1022739087u : 1036831949u;
                                    }
                                    else
                                    {
                                        uint _47055 = asuint(asfloat(table_lists.Load<uint>((min((((_205 + 640u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                                        uint _47056 = min(_47055, NULL_SLOT);
                                        uint _47065 = asuint(asfloat(view_shifts.Load<uint>((min((min(_47055, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                                        precise float _47066 = 1.0f - _46720;
                                        uint _47068 = _46713 * 48u;
                                        uint _47069 = _47068 + 36u;
                                        uint _47070 = _47069 + _47065;
                                        uint _47078 = _47068 + 40u;
                                        uint _47079 = _47078 + _47065;
                                        float _47086 = asfloat(heap_ByteAddressBuffer(_47056).Load<uint>((min(((_47079 < _47065) ? _47078 : _47079), 2147483584u) >> 2u) * 4 + 0));
                                        uint _47087 = _47068 + 44u;
                                        uint _47088 = _47087 + _47065;
                                        precise float _47096 = asfloat(heap_ByteAddressBuffer(_47056).Load<uint>((min(((_47070 < _47065) ? _47069 : _47070), 2147483584u) >> 2u) * 4 + 0)) * log2(_47066);
                                        precise float _47097 = asfloat(heap_ByteAddressBuffer(_47056).Load<uint>((min(((_47088 < _47065) ? _47087 : _47088), 2147483584u) >> 2u) * 4 + 0)) - _47086;
                                        precise float _47099 = exp2(_47096) * _47097;
                                        precise float _47100 = _47099 + _47086;
                                        _47102 = asuint(_47100);
                                    }
                                    precise float _47103 = (-0.0f) - _44747;
                                    float _47104 = asfloat(_47102);
                                    precise float _47105 = _47103 * _47104;
                                    precise float _47106 = _47105 + _44741;
                                    precise float _47108 = (-0.0f) - _44745;
                                    precise float _47109 = _47108 * _47104;
                                    precise float _47110 = _47109 + _44739;
                                    precise float _47112 = _44762 * _47104;
                                    precise float _47113 = _47112 + _44734;
                                    _62874 = asuint(_47106);
                                    _62875 = asuint(_47110);
                                    _62876 = asuint(_47113);
                                    _62877 = _47102;
                                }
                                _47115 = _62874;
                                _47116 = _62875;
                                _47117 = _62876;
                                _47118 = _62877;
                            }
                            uint _47119 = _212 & 65535u;
                            uint64_t _47124 = (uint64_t(_211) | (uint64_t(_47119) << 32ull)) >> 8ull;
                            uint _47125 = uint(_47124);
                            uint4 _47132 = WaveActiveBallot(_201 ? (_44340 ? false : _44411) : (_44340 ? false : (_44399 && _44411)));
                            precise float _47135 = (-140.0f) + _46746;
                            float _47136 = asfloat(_44751 ? asuint(_44811) : 0u);
                            precise float _47137 = _44737 + _47136;
                            uint _47138 = asuint(_47137);
                            uint _47139 = WaveReadLaneAt(_47125, firstbitlow(_47132.x));
                            precise float _47140 = 0.01666666753590106964111328125f * _47135;
                            float _47141 = clamp(_47140, 0.0f, 1.0f);
                            float _47142 = abs(_46725);
                            uint _47144 = asuint(_47142);
                            float _47157 = (((981668463u | _47138) & 2147483647u) == 0u) ? asfloat(981668463u & _47138) : max(0.001000000047497451305389404296875f, _47137);
                            uint64_t _47159 = uint64_t(_47139) << 8ull;
                            precise float _47163 = (-2.0f) * _47141;
                            precise float _47164 = _47163 + 3.0f;
                            uint _47165 = uint(_47159) | 48u;
                            precise float _47166 = 1.0f / ((((1036831949u | _47144) & 2147483647u) == 0u) ? asfloat(1036831949u & _47144) : max(0.100000001490116119384765625f, _47142));
                            uint _47171 = min(((_47165 >> 16u) | ((uint(_47159 >> 32ull) & 255u) << 16u)), 2097151u);
                            uint _47174 = min((_47171 << 3u), 2147483584u) >> 2u;
                            float2 _47181 = asfloat(uint2(0u, 0u));
                            uint _47184 = asuint(_47181.x);
                            uint _47194 = min((_213 + _47184), NULL_SLOT);
                            uint _47203 = 1u;
                            precise float _47204 = _47141 * _47164;
                            uint _47211 = countbits((WaveGetLaneIndex() >= 32u) ? 4294967295u : ((1u << (WaveGetLaneIndex() & 31u)) - 1u));
                            precise float _47212 = _47141 * _47204;
                            precise float _47213 = 0.20000000298023223876953125f * _47166;
                            precise float _47214 = _47213 + _47136;
                            precise float _47215 = _47212 * (-5.0f);
                            precise float _47216 = _47215 + 8.5f;
                            precise float _47217 = _47214 + _47216;
                            bool _47218 = int(_47203) > int(0u);
                            precise float _47219 = _47157 + _47217;
                            bool _47221 = _44411 && _47218;
                            bool _47225 = _201 ? (_44340 ? false : _47221) : (_44340 ? false : (_44399 && _47221));
                            uint4 _47226 = WaveActiveBallot(_47225);
                            uint _47227 = _47226.x;
                            bool _47228 = !_47218;
                            uint _50511;
                            uint _50512;
                            uint _50513;
                            uint _50514;
                            uint _50515;
                            uint _50516;
                            uint _50517;
                            uint _50518;
                            bool _62116;
                            bool _64881;
                            if (_201 ? _47228 : (_44399 ? _47228 : true))
                            {
                                _50511 = _44319;
                                _50512 = _44320;
                                _50513 = _44322;
                                _50514 = 0u;
                                _50515 = 0u;
                                _50516 = 0u;
                                _50517 = 1166016512u;
                                _50518 = _47118;
                                _64881 = _64878;
                                _62116 = true;
                            }
                            else
                            {
                                // site 9 (console E 0x116e0, X 0x12598): the walk is a host ray query of scene0; the root load before
                                // it (header +48) is the constant 1. The header comment says what each value is.
                                {
                                    float3 rq_origin = float3(asfloat(_47115), asfloat(_47116), asfloat(_47117));
                                    float3 rq_direction = float3(_45286, _45289, _45297);
                                    float rq_tmin = max(_47157, 0.0f);
                                    float rq_tmax = asfloat(1166016512u);
                                    bool rq_hit = false;
                                    float rq_t = 0.0f;
                                    float2 rq_bary = 0.0f.xx;
                                    bool rq_front = false;
                                    uint rq_count = 0u;
                                    if ((rq_tmin < rq_tmax) && !isnan(_47157) && !any(isnan(rq_origin)) && !any(isnan(rq_direction)))
                                    {
                                        RayQuery<RAY_FLAG_ACCEPT_FIRST_HIT_AND_END_SEARCH | RAY_FLAG_SKIP_PROCEDURAL_PRIMITIVES> rq;
                                        RayDesc rq_ray = { rq_origin, rq_tmin, rq_direction, rq_tmax };
                                        rq.TraceRayInline(scene0, RAY_FLAG_ACCEPT_FIRST_HIT_AND_END_SEARCH | RAY_FLAG_SKIP_PROCEDURAL_PRIMITIVES, 0xE5u, rq_ray);
                                        while (rq.Proceed())
                                        {
                                            // the walk's stop (console 0x124c4): the lane leaves where 65535u > its count of passes fails
                                            if (!(65535u > rq_count))
                                            {
                                                rq.Abort();
                                                break;
                                            }
                                            rq_count = rq_count + 1u;
                                            // a non-opaque candidate: the body decides; its commit ends the walk (accept-first)
                                            if ((rq.CandidateType() == CANDIDATE_NON_OPAQUE_TRIANGLE) && site9_commits(rq.CandidateTriangleRayT(),
                                                rq.CandidateInstanceID(), rq.CandidateInstanceContributionToHitGroupIndex(), rq.CandidateGeometryIndex(), _205, _45289, _47116, _45297, _47117, _45286, _47115, _64))
                                            {
                                                rq.CommitNonOpaqueTriangleHit();
                                                break;
                                            }
                                        }
                                        if (rq.CommittedStatus() == COMMITTED_TRIANGLE_HIT)
                                        {
                                            rq_hit = true;
                                            rq_t = rq.CommittedRayT();
                                            rq_bary = rq.CommittedTriangleBarycentrics();
                                            rq_front = rq.CommittedTriangleFrontFace();
                                            rt_contribution = rq.CommittedInstanceContributionToHitGroupIndex();
                                            rt_geometry = rq.CommittedGeometryIndex();
                                            rt_primitive = rq.CommittedPrimitiveIndex();
                                        }
                                    }
                                    _50511 = rq_hit ? asuint(rq_bary.y) : _44319; // v10 BaryJ
                                    _50512 = rq_hit ? asuint(rq_bary.x) : _44320; // v11 BaryI
                                    _50513 = rq_hit ? (rq_front ? 254u : 255u) : _44322; // v15 HitKind
                                    _50514 = rq_count; // v24 count
                                    _50515 = rq_hit ? 1u : 0u; // v27 Hit
                                    _50516 = rq_hit ? 1u : 0u; // v28 Instance
                                    _50517 = rq_hit ? asuint(rq_t) : 1166016512u; // v30 CommittedTOrEntry
                                    _50518 = _47118; // the walk's scratch: its value at E
                                    _64881 = _64878; // as at a walk left normally
                                    _62116 = true; // as at a walk left normally
                                }
                            }
                            uint _62487;
                            uint _62491;
                            uint _62495;
                            bool _64893;
                            bool _64950;
                            if (_62116)
                            {
                                uint _54041;
                                uint _54042;
                                uint _54043;
                                uint _54044;
                                uint _54045;
                                uint _54046;
                                uint _54047;
                                uint _54048;
                                uint _54049;
                                uint _54050;
                                uint _54051;
                                bool _62126;
                                bool _64887;
                                if (0u != _50515)
                                {
                                    uint _50521 = _211 & 4294967040u;
                                    uint _50522 = _47119 & 255u;
                                    uint64_t _50524 = uint64_t(_50516 >> 3u) << 6ull;
                                    uint _50525 = uint(_50524);
                                    uint _50528 = _50525 + _50521;
                                    uint _50534 = 52u | _50528;
                                    uint _50537 = (((_50522 + uint(_50524 >> 32ull)) + uint(_50528 < _50525)) & 255u) << 16u;
                                    uint _50539 = min(((_50534 >> 16u) | _50537), 2097151u);
                                    uint _50542 = min((_50539 << 3u), 2147483584u) >> 2u;
                                    float2 _50549 = asfloat(uint2(0u, 0u));
                                    uint _50552 = asuint(_50549.x);
                                    uint _50562 = min((_213 + _50552), NULL_SLOT);
                                    uint _50569 = rt_contribution;
                                    uint _50665;
                                    if (!(0u != _50516))
                                    {
                                        _50665 = 0u;
                                    }
                                    else
                                    {
                                        uint _50574 = 60u | _50528;
                                        uint _50577 = min(((_50574 >> 16u) | _50537), 2097151u);
                                        uint _50580 = min((_50577 << 3u), 2147483584u) >> 2u;
                                        float2 _50587 = asfloat(uint2(0u, 0u));
                                        uint _50590 = asuint(_50587.x);
                                        uint _50600 = min((_213 + _50590), NULL_SLOT);
                                        uint _50607 = 0u;
                                        uint64_t _50612 = uint64_t(_50515 >> 3u) << 6ull;
                                        uint64_t _50617 = uint64_t(asuint(asfloat(_50607))) << 8ull;
                                        uint _50618 = uint(_50617);
                                        uint _50621 = _50618 + uint(_50612);
                                        uint _50626 = 48u | _50621;
                                        uint _50631 = min(((_50626 >> 16u) | ((((uint(_50617 >> 32ull) + uint(_50612 >> 32ull)) + uint(_50621 < _50618)) & 255u) << 16u)), 2097151u);
                                        uint _50634 = min((_50631 << 3u), 2147483584u) >> 2u;
                                        float2 _50641 = asfloat(uint2(0u, 0u));
                                        uint _50644 = asuint(_50641.x);
                                        uint _50654 = min((_213 + _50644), NULL_SLOT);
                                        _50665 = asuint(asfloat((rt_geometry << 8u))) >> 8u;
                                    }
                                    bool _50666 = 254u != _50513;
                                    float _50667 = asfloat(_50517);
                                    bool _50668 = 0.4000000059604644775390625f > _50667;
                                    uint _50669 = _50665 + (16383u & asuint(asfloat(_50569)));
                                    uint _62626;
                                    uint _62629;
                                    uint _62632;
                                    uint _62635;
                                    uint _62638;
                                    uint _62641;
                                    uint _62644;
                                    uint _62647;
                                    uint _62650;
                                    uint _62653;
                                    uint _62656;
                                    bool _64886;
                                    bool _64956;
                                    if (_50666 ? (!_50668) : true)
                                    {
                                        _62626 = _50511;
                                        _62629 = _50512;
                                        _62632 = _50514;
                                        _62635 = _50515;
                                        _62638 = _50516;
                                        _62641 = _50669;
                                        _62644 = _50517;
                                        _62647 = _50517;
                                        _62650 = _50518;
                                        _62653 = _46718;
                                        _62656 = _44327;
                                        _64886 = _64881;
                                        _64956 = true;
                                    }
                                    else
                                    {
                                        uint _50675 = min((((_205 + 256u) >> 5u) << 2u), 2147483584u);
                                        uint _50680 = asuint(asfloat(table_lists.Load<uint>((_50675 >> 2u) * 4 + 0)));
                                        uint _50681 = min(_50680, NULL_SLOT);
                                        uint _50690 = asuint(asfloat(view_shifts.Load<uint>((min((min(_50680, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                                        uint _50691 = _50669 * 116u;
                                        uint _50692 = _50691 + _50690;
                                        uint _62625;
                                        uint _62628;
                                        uint _62631;
                                        uint _62634;
                                        uint _62637;
                                        uint _62640;
                                        uint _62643;
                                        uint _62646;
                                        uint _62649;
                                        uint _62652;
                                        uint _62655;
                                        bool _64885;
                                        bool _64955;
                                        if (1u == (1u & (asuint(asfloat(heap_ByteAddressBuffer(_50681).Load<uint>((min(((_50692 < _50690) ? _50691 : _50692), 2147483584u) >> 2u) * 4 + 0))) >> 13u)))
                                        {
                                            bool _50704 = _50666 && _50668;
                                            uint4 _50705 = WaveActiveBallot(_50704);
                                            uint _50708 = WaveReadLaneAt(_47125, firstbitlow(_50705.x));
                                            precise float _50709 = 0.001000000047497451305389404296875f + _50667;
                                            uint _50710 = asuint(_50709);
                                            uint64_t _50712 = uint64_t(_50708) << 8ull;
                                            precise float _50717 = _45297 * _50709;
                                            precise float _50718 = _50717 + asfloat(_47117);
                                            uint _50719 = uint(_50712) | 48u;
                                            precise float _50721 = _45289 * _50709;
                                            precise float _50722 = _50721 + asfloat(_47116);
                                            uint _50727 = min(((_50719 >> 16u) | ((uint(_50712 >> 32ull) & 255u) << 16u)), 2097151u);
                                            uint _50730 = min((_50727 << 3u), 2147483584u) >> 2u;
                                            float2 _50737 = asfloat(uint2(0u, 0u));
                                            uint _50740 = asuint(_50737.x);
                                            uint _50750 = min((_213 + _50740), NULL_SLOT);
                                            uint _50759 = 1u;
                                            precise float _50761 = _45286 * _50709;
                                            precise float _50762 = _50761 + asfloat(_47115);
                                            bool _50763 = int(_50759) > int(0u);
                                            uint4 _50766 = WaveActiveBallot(_50666 && (_50668 && _50763));
                                            uint _50767 = _50766.x;
                                            uint _54022;
                                            uint _54023;
                                            uint _54024;
                                            uint _54025;
                                            uint _54026;
                                            uint _54027;
                                            uint _54028;
                                            uint _54029;
                                            uint _54030;
                                            bool _62128;
                                            bool _64884;
                                            if (_50763)
                                            {
                                                // site 10 (console E 0x12788, X 0x135f0): the walk is a host ray query of scene0; the root load before
                                                // it (header +48) is the constant 1. The header comment says what each value is.
                                                {
                                                    float3 rq_origin = float3(_50762, _50722, _50718);
                                                    float3 rq_direction = float3(_45286, _45289, _45297);
                                                    float rq_tmin = max(_47157, 0.0f);
                                                    float rq_tmax = asfloat(1166016512u);
                                                    bool rq_hit = false;
                                                    float rq_t = 0.0f;
                                                    float2 rq_bary = 0.0f.xx;
                                                    bool rq_front = false;
                                                    uint rq_count = 0u;
                                                    if ((rq_tmin < rq_tmax) && !isnan(_47157) && !any(isnan(rq_origin)) && !any(isnan(rq_direction)))
                                                    {
                                                        RayQuery<RAY_FLAG_ACCEPT_FIRST_HIT_AND_END_SEARCH | RAY_FLAG_SKIP_PROCEDURAL_PRIMITIVES> rq;
                                                        RayDesc rq_ray = { rq_origin, rq_tmin, rq_direction, rq_tmax };
                                                        rq.TraceRayInline(scene0, RAY_FLAG_ACCEPT_FIRST_HIT_AND_END_SEARCH | RAY_FLAG_SKIP_PROCEDURAL_PRIMITIVES, 0xE5u, rq_ray);
                                                        while (rq.Proceed())
                                                        {
                                                            // the walk's stop (console 0x1351c): the lane leaves where 65535u > its count of passes fails
                                                            if (!(65535u > rq_count))
                                                            {
                                                                rq.Abort();
                                                                break;
                                                            }
                                                            rq_count = rq_count + 1u;
                                                            // a non-opaque candidate: the body decides; its commit ends the walk (accept-first)
                                                            if ((rq.CandidateType() == CANDIDATE_NON_OPAQUE_TRIANGLE) && site10_commits(rq.CandidateTriangleRayT(),
                                                                rq.CandidateInstanceID(), rq.CandidateInstanceContributionToHitGroupIndex(), rq.CandidateGeometryIndex(), _50675, _45289, _50722, _45297, _50718, _45286, _50762, _205, _64))
                                                            {
                                                                rq.CommitNonOpaqueTriangleHit();
                                                                break;
                                                            }
                                                        }
                                                        if (rq.CommittedStatus() == COMMITTED_TRIANGLE_HIT)
                                                        {
                                                            rq_hit = true;
                                                            rq_t = rq.CommittedRayT();
                                                            rq_bary = rq.CommittedTriangleBarycentrics();
                                                            rq_front = rq.CommittedTriangleFrontFace();
                                                            rt_contribution = rq.CommittedInstanceContributionToHitGroupIndex();
                                                            rt_geometry = rq.CommittedGeometryIndex();
                                                            rt_primitive = rq.CommittedPrimitiveIndex();
                                                        }
                                                    }
                                                    _54022 = rq_hit ? asuint(rq_bary.y) : _50511; // v10 BaryJ
                                                    _54023 = rq_hit ? asuint(rq_bary.x) : _50512; // v11 BaryI
                                                    _54024 = rq_hit ? asuint(rq_t) : 1166016512u; // v15 CommittedTOrEntry
                                                    _54025 = rq_count; // v24 count
                                                    _54026 = rq_hit ? 1u : 0u; // v27 Hit
                                                    _54027 = rq_hit ? 1u : 0u; // v28 Instance
                                                    _54028 = _50518; // the walk's scratch: its value at E
                                                    _54029 = _46718; // the walk's scratch: its value at E
                                                    _54030 = _44327; // the walk's scratch: its value at E
                                                    _64884 = _64881; // as at a walk left normally
                                                    _62128 = true; // as at a walk left normally
                                                }
                                            }
                                            else
                                            {
                                                _54022 = _50511;
                                                _54023 = _50512;
                                                _54024 = 1166016512u;
                                                _54025 = 0u;
                                                _54026 = 0u;
                                                _54027 = 0u;
                                                _54028 = _50518;
                                                _54029 = _46718;
                                                _54030 = _44327;
                                                _64884 = _64881;
                                                _62128 = true;
                                            }
                                            uint _62624;
                                            uint _62627;
                                            uint _62630;
                                            uint _62633;
                                            uint _62636;
                                            uint _62639;
                                            uint _62642;
                                            uint _62645;
                                            uint _62648;
                                            uint _62651;
                                            uint _62654;
                                            bool _64954;
                                            if (_62128)
                                            {
                                                _62624 = _54022;
                                                _62627 = _54023;
                                                _62630 = _54025;
                                                _62633 = _54026;
                                                _62636 = _54027;
                                                _62639 = _50669;
                                                _62642 = _54024;
                                                _62645 = 3296329728u;
                                                _62648 = _54028;
                                                _62651 = _54029;
                                                _62654 = _54030;
                                                _64954 = true;
                                            }
                                            else
                                            {
                                                _62624 = _917;
                                                _62627 = _917;
                                                _62630 = _917;
                                                _62633 = _917;
                                                _62636 = _917;
                                                _62639 = _917;
                                                _62642 = _917;
                                                _62645 = _917;
                                                _62648 = _917;
                                                _62651 = _917;
                                                _62654 = _917;
                                                _64954 = false;
                                            }
                                            _62625 = _62624;
                                            _62628 = _62627;
                                            _62631 = _62630;
                                            _62634 = _62633;
                                            _62637 = _62636;
                                            _62640 = _62639;
                                            _62643 = _62642;
                                            _62646 = _62645;
                                            _62649 = _62648;
                                            _62652 = _62651;
                                            _62655 = _62654;
                                            _64885 = _64884;
                                            _64955 = _64954;
                                        }
                                        else
                                        {
                                            _62625 = _50511;
                                            _62628 = _50512;
                                            _62631 = _50514;
                                            _62634 = _50515;
                                            _62637 = _50516;
                                            _62640 = _50669;
                                            _62643 = _50517;
                                            _62646 = _50517;
                                            _62649 = _50518;
                                            _62652 = _46718;
                                            _62655 = _44327;
                                            _64885 = _64881;
                                            _64955 = true;
                                        }
                                        _62626 = _62625;
                                        _62629 = _62628;
                                        _62632 = _62631;
                                        _62635 = _62634;
                                        _62638 = _62637;
                                        _62641 = _62640;
                                        _62644 = _62643;
                                        _62647 = _62646;
                                        _62650 = _62649;
                                        _62653 = _62652;
                                        _62656 = _62655;
                                        _64886 = _64885;
                                        _64956 = _64955;
                                    }
                                    _54041 = _62626;
                                    _54042 = _62629;
                                    _54043 = _62632;
                                    _54044 = _62635;
                                    _54045 = _62638;
                                    _54046 = _62641;
                                    _54047 = _62644;
                                    _54048 = _62647;
                                    _54049 = _62650;
                                    _54050 = _62653;
                                    _54051 = _62656;
                                    _64887 = _64886;
                                    _62126 = _64956;
                                }
                                else
                                {
                                    _54041 = _50511;
                                    _54042 = _50512;
                                    _54043 = _50514;
                                    _54044 = _50515;
                                    _54045 = _50516;
                                    _54046 = 0u;
                                    _54047 = _50517;
                                    _54048 = 3296329728u;
                                    _54049 = _50518;
                                    _54050 = _46718;
                                    _54051 = _44327;
                                    _64887 = _64881;
                                    _62126 = true;
                                }
                                uint _62486;
                                uint _62490;
                                uint _62494;
                                bool _64892;
                                bool _64949;
                                if (_62126)
                                {
                                    uint _57424;
                                    uint _57425;
                                    uint _57426;
                                    uint _57427;
                                    uint _57428;
                                    uint _57429;
                                    uint _57430;
                                    uint _57431;
                                    bool _62138;
                                    bool _64891;
                                    if (0u == _54044)
                                    {
                                        uint _54053 = _210 & 65535u;
                                        uint64_t _54058 = (uint64_t(_206) | (uint64_t(_54053) << 32ull)) >> 8ull;
                                        uint _54059 = uint(_54058);
                                        uint _54061 = uint(_54058 >> 32ull);
                                        uint4 _54062 = WaveActiveBallot(true);
                                        uint _54065 = WaveReadLaneAt(_54059, firstbitlow(_54062.x));
                                        uint _54066 = 516u | _46953;
                                        uint64_t _54068 = uint64_t(_54065) << 8ull;
                                        uint _54072 = uint(_54068) | 48u;
                                        uint _54077 = min(((_54072 >> 16u) | ((uint(_54068 >> 32ull) & 255u) << 16u)), 2097151u);
                                        uint _54080 = min((_54077 << 3u), 2147483584u) >> 2u;
                                        float2 _54087 = asfloat(uint2(0u, 0u));
                                        uint _54090 = asuint(_54087.x);
                                        uint _54100 = min((_213 + _54090), NULL_SLOT);
                                        uint _54109 = 1u;
                                        bool _54110 = int(_54109) > int(0u);
                                        uint4 _54111 = WaveActiveBallot(_54110);
                                        uint _54112 = _54111.x;
                                        uint _62508;
                                        uint _62510;
                                        uint _62512;
                                        uint _62514;
                                        uint _62516;
                                        uint _62518;
                                        uint _62520;
                                        uint _62522;
                                        bool _64890;
                                        bool _64960;
                                        if (_54110)
                                        {
                                            // site 11 (console E 0x136d8, X 0x145c0): the walk is a host ray query of scene1; the root load before
                                            // it (header +48) is the constant 1. The header comment says what each value is.
                                            {
                                                float3 rq_origin = float3(asfloat(_47115), asfloat(_47116), asfloat(_47117));
                                                float3 rq_direction = float3(_45286, _45289, _45297);
                                                float rq_tmin = max(_47219, 0.0f);
                                                float rq_tmax = asfloat(1166016512u);
                                                bool rq_hit = false;
                                                float rq_t = 0.0f;
                                                float2 rq_bary = 0.0f.xx;
                                                bool rq_front = false;
                                                uint rq_count = 0u;
                                                if ((rq_tmin < rq_tmax) && !isnan(_47219) && !any(isnan(rq_origin)) && !any(isnan(rq_direction)))
                                                {
                                                    RayQuery<RAY_FLAG_ACCEPT_FIRST_HIT_AND_END_SEARCH | RAY_FLAG_SKIP_PROCEDURAL_PRIMITIVES> rq;
                                                    RayDesc rq_ray = { rq_origin, rq_tmin, rq_direction, rq_tmax };
                                                    rq.TraceRayInline(scene1, _54066, 0xA0u, rq_ray);
                                                    while (rq.Proceed())
                                                    {
                                                        // the walk's stop (console 0x144ec): the lane leaves where 65535u > its count of passes fails
                                                        if (!(65535u > rq_count))
                                                        {
                                                            rq.Abort();
                                                            break;
                                                        }
                                                        rq_count = rq_count + 1u;
                                                        // a non-opaque candidate: the body decides; its commit ends the walk (accept-first)
                                                        if ((rq.CandidateType() == CANDIDATE_NON_OPAQUE_TRIANGLE) && site11_commits(rq.CandidateTriangleRayT(),
                                                            rq.CandidateInstanceID(), rq.CandidateInstanceContributionToHitGroupIndex(), rq.CandidateGeometryIndex(), _205, _45289, _47116, _45297, _47117, _45286, _47115, _64))
                                                        {
                                                            rq.CommitNonOpaqueTriangleHit();
                                                            break;
                                                        }
                                                    }
                                                    if (rq.CommittedStatus() == COMMITTED_TRIANGLE_HIT)
                                                    {
                                                        rq_hit = true;
                                                        rq_t = rq.CommittedRayT();
                                                        rq_bary = rq.CommittedTriangleBarycentrics();
                                                        rq_front = rq.CommittedTriangleFrontFace();
                                                        rt_contribution = rq.CommittedInstanceContributionToHitGroupIndex();
                                                        rt_geometry = rq.CommittedGeometryIndex();
                                                        rt_primitive = rq.CommittedPrimitiveIndex();
                                                    }
                                                }
                                                _62508 = rq_hit ? asuint(rq_bary.y) : _54041; // v10 BaryJ
                                                _62510 = rq_hit ? asuint(rq_bary.x) : _54042; // v11 BaryI
                                                _62512 = rq_count; // v24 count
                                                _62514 = rq_hit ? 1u : 0u; // v27 Hit
                                                _62516 = rq_hit ? 1u : 0u; // v28 Instance
                                                _62518 = rq_hit ? asuint(rq_t) : 1166016512u; // v30 CommittedTOrEntry
                                                _62520 = _54059; // the walk's scratch: its value at E
                                                _62522 = _54061; // the walk's scratch: its value at E
                                                _64890 = _64887; // as at a walk left normally
                                                _64960 = true; // as at a walk left normally
                                            }
                                        }
                                        else
                                        {
                                            _62508 = _54041;
                                            _62510 = _54042;
                                            _62512 = 0u;
                                            _62514 = 0u;
                                            _62516 = 0u;
                                            _62518 = 1166016512u;
                                            _62520 = _54059;
                                            _62522 = _54061;
                                            _64890 = _64887;
                                            _64960 = true;
                                        }
                                        _57424 = _62508;
                                        _57425 = _62510;
                                        _57426 = _62512;
                                        _57427 = _62514;
                                        _57428 = _62516;
                                        _57429 = _62518;
                                        _57430 = _62520;
                                        _57431 = _62522;
                                        _64891 = _64890;
                                        _62138 = _64960;
                                    }
                                    else
                                    {
                                        _57424 = _54041;
                                        _57425 = _54042;
                                        _57426 = _54043;
                                        _57427 = _54044;
                                        _57428 = _54045;
                                        _57429 = _54047;
                                        _57430 = _47125;
                                        _57431 = uint(_47124 >> 32ull);
                                        _64891 = _64887;
                                        _62138 = true;
                                    }
                                    uint _62485;
                                    uint _62489;
                                    uint _62493;
                                    bool _64948;
                                    if (_62138)
                                    {
                                        bool _57432 = 0u != _57427;
                                        bool _57433 = 65534u < _57426;
                                        uint _57701;
                                        uint _57702;
                                        uint _57703;
                                        uint _57704;
                                        uint _57705;
                                        uint _57706;
                                        uint _57707;
                                        if (_57432 ? false : (!_57433))
                                        {
                                            _57701 = 0u;
                                            _57702 = 0u;
                                            _57703 = 0u;
                                            _57704 = 0u;
                                            _57705 = _47116;
                                            _57706 = _54046;
                                            _57707 = _54048;
                                        }
                                        else
                                        {
                                            uint64_t _57441 = (uint64_t(_57430) | (uint64_t(_57431) << 32ull)) << 8ull;
                                            uint64_t _57446 = uint64_t(_57428 >> 3u) << 6ull;
                                            uint _57447 = uint(_57446);
                                            uint _57451 = _57447 + uint(_57441);
                                            bool _57452 = _57451 < _57447;
                                            bool _57458 = 0u != _57428;
                                            uint _57459 = 52u | _57451;
                                            uint _57462 = (((uint(_57446 >> 32ull) + (255u & uint(_57441 >> 32ull))) + uint(_57432 ? _57452 : (_57433 && _57452))) & 255u) << 16u;
                                            uint _57464 = min(((_57459 >> 16u) | _57462), 2097151u);
                                            uint _57467 = min((_57464 << 3u), 2147483584u) >> 2u;
                                            float2 _57474 = asfloat(uint2(0u, 0u));
                                            uint _57477 = asuint(_57474.x);
                                            uint _57487 = min((_213 + _57477), NULL_SLOT);
                                            uint _57494 = rt_contribution;
                                            bool _57499 = _57432 ? (!_57458) : true;
                                            uint _57593;
                                            uint _57594;
                                            if (_57499)
                                            {
                                                _57593 = 0u;
                                                _57594 = _47116;
                                            }
                                            else
                                            {
                                                uint _57500 = 60u | _57451;
                                                uint _57504 = min(((_57500 >> 16u) | _57462), 2097151u);
                                                uint _57507 = min((_57504 << 3u), 2147483584u) >> 2u;
                                                float2 _57514 = asfloat(uint2(0u, 0u));
                                                uint _57517 = asuint(_57514.x);
                                                uint _57527 = min((_213 + _57517), NULL_SLOT);
                                                uint _57534 = 0u;
                                                uint64_t _57538 = uint64_t(_57427 >> 3u) << 6ull;
                                                uint64_t _57543 = uint64_t(asuint(asfloat(_57534))) << 8ull;
                                                uint _57544 = uint(_57543);
                                                uint _57547 = _57544 + uint(_57538);
                                                uint _57554 = 48u | _57547;
                                                uint _57559 = min(((_57554 >> 16u) | ((((uint(_57543 >> 32ull) + uint(_57538 >> 32ull)) + uint(_57432 && (_57458 && (_57547 < _57544)))) & 255u) << 16u)), 2097151u);
                                                uint _57562 = min((_57559 << 3u), 2147483584u) >> 2u;
                                                float2 _57569 = asfloat(uint2(0u, 0u));
                                                uint _57572 = asuint(_57569.x);
                                                uint _57582 = min((_213 + _57572), NULL_SLOT);
                                                _57593 = asuint(asfloat((rt_geometry << 8u))) >> 8u;
                                                _57594 = _57554;
                                            }
                                            uint _57595 = _57593 + (16383u & asuint(asfloat(_57494)));
                                            uint _62500;
                                            uint _62501;
                                            uint _62503;
                                            uint _62504;
                                            uint _62505;
                                            uint _62506;
                                            if (_57499)
                                            {
                                                _62500 = _57424;
                                                _62501 = _57425;
                                                _62503 = 4294967295u;
                                                _62504 = _57594;
                                                _62505 = _57595;
                                                _62506 = _57429;
                                            }
                                            else
                                            {
                                                uint _57596 = 60u | _57451;
                                                uint _57597 = 7u & _57427;
                                                uint _57600 = min(((_57596 >> 16u) | _57462), 2097151u);
                                                uint _57603 = min((_57600 << 3u), 2147483584u) >> 2u;
                                                float2 _57610 = asfloat(uint2(0u, 0u));
                                                uint _57613 = asuint(_57610.x);
                                                uint _57623 = min((_213 + _57613), NULL_SLOT);
                                                uint _57630 = 0u;
                                                uint64_t _57638 = uint64_t(_57427 >> 3u) << 6ull;
                                                uint _57644 = (_57432 && (_57458 && (2u > _57597))) ? ((_57597 << 2u) + 52u) : 52u;
                                                uint _57645 = _57644 + uint(_57638);
                                                uint64_t _57652 = uint64_t(asuint(asfloat(_57630))) << 8ull;
                                                uint _57656 = _57645 + uint(_57652);
                                                uint _57667 = min(((_57656 >> 16u) | (((((uint(_57638 >> 32ull) + uint(_57432 && (_57458 && (_57645 < _57644)))) + uint(_57652 >> 32ull)) + uint(_57432 && (_57458 && (_57656 < _57645)))) & 255u) << 16u)), 2097151u);
                                                uint _57670 = min((_57667 << 3u), 2147483584u) >> 2u;
                                                float2 _57677 = asfloat(uint2(0u, 0u));
                                                uint _57680 = asuint(_57677.x);
                                                uint _57690 = min((_213 + _57680), NULL_SLOT);
                                                _62500 = _57424;
                                                _62501 = _57425;
                                                _62503 = asuint(asfloat(rt_primitive));
                                                _62504 = _57594;
                                                _62505 = _57595;
                                                _62506 = _57429;
                                            }
                                            _57701 = _62500;
                                            _57702 = _62501;
                                            _57703 = 4294967295u;
                                            _57704 = _62503;
                                            _57705 = _62504;
                                            _57706 = _62505;
                                            _57707 = _62506;
                                        }
                                        uint _62484;
                                        uint _62488;
                                        uint _62492;
                                        if (4294967295u == _57703)
                                        {
                                            uint _57712 = min((((_205 + 256u) >> 5u) << 2u), 2147483584u);
                                            uint _57717 = asuint(asfloat(table_lists.Load<uint>((_57712 >> 2u) * 4 + 0)));
                                            uint _57718 = min(_57717, NULL_SLOT);
                                            uint _57727 = asuint(asfloat(view_shifts.Load<uint>((min((min(_57717, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                                            uint _57732 = asuint(asfloat(table_lists.Load<uint>((_30100 >> 2u) * 4 + 0)));
                                            uint _57733 = min(_57732, NULL_SLOT);
                                            uint _57742 = asuint(asfloat(view_shifts.Load<uint>((min((min(_57732, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                                            uint _57743 = _57706 * 116u;
                                            uint _57744 = _57743 + 8u;
                                            uint _57745 = _57744 + _57727;
                                            uint _57754 = _57743 + _57727;
                                            uint _57763 = 1808u + _57742;
                                            uint _58359;
                                            uint _58360;
                                            if (asuint(asfloat(heap_ByteAddressBuffer(_57733).Load<uint>((min(((_57763 < _57742) ? 1808u : _57763), 2147483584u) >> 2u) * 4 + 0))) == asuint(asfloat(heap_ByteAddressBuffer(_57718).Load<uint>((min(((_57745 < _57727) ? _57744 : _57745), 2147483584u) >> 2u) * 4 + 0))))
                                            {
                                                uint _57777 = asuint(asfloat(table_lists.Load<uint>((_57712 >> 2u) * 4 + 0)));
                                                uint _57778 = min(_57777, NULL_SLOT);
                                                uint _57787 = asuint(asfloat(view_shifts.Load<uint>((min((min(_57777, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                                                uint _57788 = _57743 + 4u;
                                                uint _57789 = _57788 + _57787;
                                                uint _62497;
                                                uint _62499;
                                                if (0u == (8u & asuint(asfloat(heap_ByteAddressBuffer(_57778).Load<uint>((min(((_57789 < _57787) ? _57788 : _57789), 2147483584u) >> 2u) * 4 + 0)))))
                                                {
                                                    uint _57804 = asuint(asfloat(table_lists.Load<uint>((_57712 >> 2u) * 4 + 0)));
                                                    uint _57805 = min(_57804, NULL_SLOT);
                                                    uint _57814 = asuint(asfloat(view_shifts.Load<uint>((min((min(_57804, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                                                    uint _57815 = _57743 + 20u;
                                                    uint _57816 = _57815 + _57814;
                                                    uint _57824 = asuint(asfloat(heap_ByteAddressBuffer(_57805).Load<uint>((min(((_57816 < _57814) ? _57815 : _57816), 2147483584u) >> 2u) * 4 + 0)));
                                                    bool _57825 = 0u == _57824;
                                                    uint _57915;
                                                    uint _57916;
                                                    uint _57917;
                                                    uint _57918;
                                                    uint _57919;
                                                    uint _57920;
                                                    if (_57825)
                                                    {
                                                        uint _57830 = asuint(asfloat(table_lists.Load<uint>((_57712 >> 2u) * 4 + 0)));
                                                        uint _57831 = min(_57830, NULL_SLOT);
                                                        uint _57840 = asuint(asfloat(view_shifts.Load<uint>((min((min(_57830, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                                                        uint _57841 = _57743 + 88u;
                                                        uint _57842 = _57841 + _57840;
                                                        uint _57850 = asuint(asfloat(heap_ByteAddressBuffer(_57831).Load<uint>((min(((_57842 < _57840) ? _57841 : _57842), 2147483584u) >> 2u) * 4 + 0)));
                                                        uint _57853 = _57850 >> 9u;
                                                        uint _57854 = _57850 >> 18u;
                                                        float _57857 = float(510u & _57850);
                                                        float _57864 = float(510u & _57853);
                                                        uint _57866 = (1u == (1u & _57850)) ? 3212836864u : 1065353216u;
                                                        float _57868 = exp2(float(int((_57850 >> 27u) - 24u)));
                                                        float _57869 = asfloat(_57866);
                                                        precise float _57870 = _57869 * _57857;
                                                        float _57874 = ((_57869 == 0.0f) || (_57857 == 0.0f)) ? 0.0f : _57870;
                                                        float _57877 = float(510u & _57854);
                                                        float _57878 = asfloat((1u == (1u & _57853)) ? 3212836864u : 1065353216u);
                                                        precise float _57879 = _57878 * _57864;
                                                        float _57883 = ((_57878 == 0.0f) || (_57864 == 0.0f)) ? 0.0f : _57879;
                                                        precise float _57885 = _57874 * _57868;
                                                        bool _57887 = _57868 == 0.0f;
                                                        float _57889 = ((_57874 == 0.0f) || _57887) ? 0.0f : _57885;
                                                        precise float _57890 = _57883 * _57868;
                                                        float _57893 = ((_57883 == 0.0f) || _57887) ? 0.0f : _57890;
                                                        float _57894 = asfloat((1u == (1u & _57854)) ? 3212836864u : 1065353216u);
                                                        precise float _57895 = _57894 * _57877;
                                                        float _57899 = ((_57894 == 0.0f) || (_57877 == 0.0f)) ? 0.0f : _57895;
                                                        precise float _57901 = _57889 * _57889;
                                                        precise float _57904 = _57899 * _57868;
                                                        float _57907 = ((_57899 == 0.0f) || _57887) ? 0.0f : _57904;
                                                        float _57910 = mad(_57907, _57907, mad(_57893, _57893, (_57889 == 0.0f) ? 0.0f : _57901));
                                                        _57915 = asuint(_57910);
                                                        _57916 = asuint(_57907);
                                                        _57917 = asuint(clamp(sqrt(_57910), 0.0f, 1.0f));
                                                        _57918 = asuint(_57899);
                                                        _57919 = asuint(_57864);
                                                        _57920 = _57866;
                                                    }
                                                    else
                                                    {
                                                        _57915 = _57701;
                                                        _57916 = _57702;
                                                        _57917 = 1065353216u;
                                                        _57918 = _57824;
                                                        _57919 = _57704;
                                                        _57920 = _57705;
                                                    }
                                                    uint _62496;
                                                    uint _62498;
                                                    if (_57825)
                                                    {
                                                        _62496 = _57915;
                                                        _62498 = _57917;
                                                    }
                                                    else
                                                    {
                                                        uint _57925 = asuint(asfloat(table_lists.Load<uint>((_57712 >> 2u) * 4 + 0)));
                                                        uint _57926 = min(_57925, NULL_SLOT);
                                                        uint _57935 = asuint(asfloat(view_shifts.Load<uint>((min((min(_57925, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                                                        float _57936 = asfloat(_57916);
                                                        precise float _57937 = 1.0f - _57936;
                                                        float _57938 = asfloat(_57915);
                                                        precise float _57939 = _57937 - _57938;
                                                        uint _57940 = _57743 + 12u;
                                                        uint _57941 = _57940 + _57935;
                                                        uint _57950 = _57743 + 24u;
                                                        uint _57951 = _57950 + _57935;
                                                        uint _57959 = asuint(asfloat(heap_ByteAddressBuffer(_57926).Load<uint>((min(((_57951 < _57935) ? _57950 : _57951), 2147483584u) >> 2u) * 4 + 0)));
                                                        uint _57960 = asuint(asfloat(heap_ByteAddressBuffer(_57926).Load<uint>((min(((_57941 < _57935) ? _57940 : _57941), 2147483584u) >> 2u) * 4 + 0))) << 5u;
                                                        bool _57961 = int(0u) > int(_57959);
                                                        uint _58110;
                                                        uint _58111;
                                                        uint _58112;
                                                        uint _58113;
                                                        uint _58114;
                                                        if (_57961)
                                                        {
                                                            uint _57963 = min((_57960 >> 5u), TITLE_LIMIT);
                                                            uint _57964 = min(_57963, NULL_SLOT);
                                                            uint _57968 = min((min(_57963, 2097151u) << 2u), 2147483584u);
                                                            uint _57975 = min(asuint(asfloat(view_shifts.Load<uint>((_57968 >> 2u) * 4 + 0))), 2147483584u) >> 2u;
                                                            float2 _57982 = asfloat(uint2(heap_ByteAddressBuffer(NonUniformResourceIndex(_57964)).Load<uint>(_57975 * 4 + 0), heap_ByteAddressBuffer(NonUniformResourceIndex(_57964)).Load<uint>((_57975 + 1u) * 4 + 0)));
                                                            uint _57989 = ((asuint(_57982.x) << 4u) & 2097136u) | 12u;
                                                            uint _57991 = (_57919 << 2u) + _57989;
                                                            uint _57996 = asuint(asfloat(view_shifts.Load<uint>((_57968 >> 2u) * 4 + 0)));
                                                            uint _57997 = _57991 + _57996;
                                                            uint _58005 = asuint(asfloat(heap_ByteAddressBuffer(NonUniformResourceIndex(_57964)).Load<uint>((min(((_57997 < _57996) ? _57991 : _57997), 2147483584u) >> 2u) * 4 + 0)));
                                                            uint _58012 = asuint(asfloat(view_shifts.Load<uint>((_57968 >> 2u) * 4 + 0)));
                                                            uint _58013 = 12u + (32752u & (_58005 >> 17u));
                                                            uint _58014 = _58013 + _58012;
                                                            uint _58018 = min(((_58014 < _58012) ? _58013 : _58014), 2147483584u) >> 2u;
                                                            float2 _58025 = asfloat(uint2(heap_ByteAddressBuffer(NonUniformResourceIndex(_57964)).Load<uint>(_58018 * 4 + 0), heap_ByteAddressBuffer(NonUniformResourceIndex(_57964)).Load<uint>((_58018 + 1u) * 4 + 0)));
                                                            uint _58038 = (_57989 + (asuint(_57982.y) << 2u)) + ((((asuint(_58025.x) << 2u) & 65536u) | (65535u & asuint(_58025.y))) << 1u);
                                                            uint _58040 = _58038 + (254u & (_58005 << 1u));
                                                            uint _58041 = 2147483644u & _58040;
                                                            uint _58046 = asuint(asfloat(view_shifts.Load<uint>((_57968 >> 2u) * 4 + 0)));
                                                            uint _58047 = _58041 + _58046;
                                                            uint _58055 = asuint(asfloat(heap_ByteAddressBuffer(NonUniformResourceIndex(_57964)).Load<uint>((min(((_58047 < _58046) ? _58041 : _58047), 2147483584u) >> 2u) * 4 + 0)));
                                                            uint _58061 = 1u & (_58040 >> 1u);
                                                            uint _58062 = _58038 + (254u & (_58005 >> 6u));
                                                            uint _58065 = 2147483644u & _58062;
                                                            uint _58070 = asuint(asfloat(view_shifts.Load<uint>((_57968 >> 2u) * 4 + 0)));
                                                            uint _58071 = _58065 + _58070;
                                                            uint _58079 = asuint(asfloat(heap_ByteAddressBuffer(NonUniformResourceIndex(_57964)).Load<uint>((min(((_58071 < _58070) ? _58065 : _58071), 2147483584u) >> 2u) * 4 + 0)));
                                                            uint _58086 = _58038 + (254u & (_58005 >> 13u));
                                                            uint _58088 = 2147483644u & _58086;
                                                            uint _58094 = asuint(asfloat(view_shifts.Load<uint>((_57968 >> 2u) * 4 + 0)));
                                                            uint _58095 = _58088 + _58094;
                                                            uint _58103 = asuint(asfloat(heap_ByteAddressBuffer(NonUniformResourceIndex(_57964)).Load<uint>((min(((_58095 < _58094) ? _58088 : _58095), 2147483584u) >> 2u) * 4 + 0)));
                                                            uint _58107 = 1u & (_58086 >> 1u);
                                                            _58110 = _58107;
                                                            _58111 = _58061;
                                                            _58112 = (1u == _58107) ? (_58103 >> 16u) : (65535u & _58103);
                                                            _58113 = (1u == (1u & (_58062 >> 1u))) ? (_58079 >> 16u) : (65535u & _58079);
                                                            _58114 = (1u == _58061) ? (_58055 >> 16u) : (65535u & _58055);
                                                        }
                                                        else
                                                        {
                                                            _58110 = _57960;
                                                            _58111 = _57919;
                                                            _58112 = _57959;
                                                            _58113 = _57920;
                                                            _58114 = asuint(_47219);
                                                        }
                                                        uint _58138;
                                                        uint _58139;
                                                        uint _58140;
                                                        if (_57961)
                                                        {
                                                            _58138 = _58112;
                                                            _58139 = _58113;
                                                            _58140 = _58114;
                                                        }
                                                        else
                                                        {
                                                            uint _58118 = (2147483647u & _58112) + ((_58111 << 1u) + _58111);
                                                            uint _58121 = min(min((_58110 >> 5u), TITLE_LIMIT), NULL_SLOT);
                                                            _58138 = asuint(heap_Buffer_float4(NonUniformResourceIndex(_58121)).Load(min((2u + _58118), 134217727u)).x);
                                                            _58139 = asuint(heap_Buffer_float4(NonUniformResourceIndex(_58121)).Load(min((1u + _58118), 134217727u)).x);
                                                            _58140 = asuint(heap_Buffer_float4(NonUniformResourceIndex(_58121)).Load(min(_58118, 134217727u)).x);
                                                        }
                                                        uint _58145 = asuint(asfloat(table_lists.Load<uint>((_57712 >> 2u) * 4 + 0)));
                                                        uint _58146 = min(_58145, NULL_SLOT);
                                                        uint _58155 = asuint(asfloat(view_shifts.Load<uint>((min((min(_58145, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                                                        uint _58157 = _57743 + 28u;
                                                        uint _58158 = _58157 + _58155;
                                                        uint _58162 = min(((_58158 < _58155) ? _58157 : _58158), 2147483584u) >> 2u;
                                                        float2 _58169 = asfloat(uint2(heap_ByteAddressBuffer(_58146).Load<uint>(_58162 * 4 + 0), heap_ByteAddressBuffer(_58146).Load<uint>((_58162 + 1u) * 4 + 0)));
                                                        uint _58171 = asuint(_58169.x);
                                                        uint _58173 = asuint(_58169.y);
                                                        uint _58179 = min(min(((_57918 << 5u) >> 5u), TITLE_LIMIT), NULL_SLOT);
                                                        uint _58185 = asuint(heap_Buffer_float4(NonUniformResourceIndex(_58179)).Load(min((1u + ((_58140 + _58171) * _58173)), 134217727u)).x);
                                                        uint _58188 = _58185 >> 9u;
                                                        uint _58189 = _58185 >> 18u;
                                                        float _58199 = float(510u & _58185);
                                                        float _58201 = exp2(float(int((_58185 >> 27u) - 24u)));
                                                        float _58203 = float(510u & _58188);
                                                        float _58204 = float(510u & _58189);
                                                        precise float _58206 = _58201 * _57939;
                                                        float _58210 = ((_58201 == 0.0f) || (_57939 == 0.0f)) ? 0.0f : _58206;
                                                        precise float _58214 = _58210 * _58199;
                                                        bool _58215 = _58210 == 0.0f;
                                                        float _58218 = (_58215 || (_58199 == 0.0f)) ? 0.0f : _58214;
                                                        precise float _58219 = _58210 * _58203;
                                                        float _58222 = (_58215 || (_58203 == 0.0f)) ? 0.0f : _58219;
                                                        precise float _58224 = _58210 * _58204;
                                                        float _58227 = (_58215 || (_58204 == 0.0f)) ? 0.0f : _58224;
                                                        float _58228 = asfloat((1u == (1u & _58185)) ? 3212836864u : 1065353216u);
                                                        precise float _58229 = _58218 * _58228;
                                                        float _58234 = asfloat((1u == (1u & _58188)) ? 3212836864u : 1065353216u);
                                                        precise float _58235 = _58222 * _58234;
                                                        float _58240 = asfloat((1u == (1u & _58189)) ? 3212836864u : 1065353216u);
                                                        precise float _58241 = _58227 * _58240;
                                                        uint _58249 = asuint(heap_Buffer_float4(NonUniformResourceIndex(_58179)).Load(min((1u + ((_58139 + _58171) * _58173)), 134217727u)).x);
                                                        uint _58252 = _58249 >> 18u;
                                                        uint _58253 = _58249 >> 9u;
                                                        float _58265 = exp2(float(int((_58249 >> 27u) - 24u)));
                                                        float _58267 = float(510u & _58249);
                                                        float _58268 = float(510u & _58253);
                                                        float _58269 = float(510u & _58252);
                                                        precise float _58271 = _58265 * _57936;
                                                        float _58275 = ((_58265 == 0.0f) || (_57936 == 0.0f)) ? 0.0f : _58271;
                                                        precise float _58278 = _58275 * _58267;
                                                        bool _58279 = _58275 == 0.0f;
                                                        precise float _58283 = _58275 * _58268;
                                                        precise float _58288 = _58275 * _58269;
                                                        uint _58301 = asuint(heap_Buffer_float4(NonUniformResourceIndex(_58179)).Load(min((1u + ((_58138 + _58171) * _58173)), 134217727u)).x);
                                                        uint _58304 = _58301 >> 9u;
                                                        uint _58305 = _58301 >> 18u;
                                                        float _58308 = float(510u & _58301);
                                                        float _58314 = float(510u & _58304);
                                                        float _58317 = exp2(float(int((_58301 >> 27u) - 24u)));
                                                        precise float _58321 = _58317 * _57938;
                                                        float _58325 = ((_58317 == 0.0f) || (_57938 == 0.0f)) ? 0.0f : _58321;
                                                        float _58326 = float(510u & _58305);
                                                        precise float _58327 = _58325 * _58308;
                                                        bool _58328 = _58325 == 0.0f;
                                                        precise float _58332 = _58325 * _58314;
                                                        precise float _58336 = _58325 * _58326;
                                                        precise float _58345 = 20.0f * mad((_58328 || (_58308 == 0.0f)) ? 0.0f : _58327, asfloat((1u == (1u & _58301)) ? 3212836864u : 1065353216u), mad((_58279 || (_58267 == 0.0f)) ? 0.0f : _58278, asfloat((1u == (1u & _58249)) ? 3212836864u : 1065353216u), ((_58218 == 0.0f) || (_58228 == 0.0f)) ? 0.0f : _58229));
                                                        precise float _58348 = 20.0f * mad((_58328 || (_58314 == 0.0f)) ? 0.0f : _58332, asfloat((1u == (1u & _58304)) ? 3212836864u : 1065353216u), mad((_58279 || (_58268 == 0.0f)) ? 0.0f : _58283, asfloat((1u == (1u & _58253)) ? 3212836864u : 1065353216u), ((_58222 == 0.0f) || (_58234 == 0.0f)) ? 0.0f : _58235));
                                                        precise float _58350 = _58345 * _58345;
                                                        precise float _58353 = 20.0f * mad((_58328 || (_58326 == 0.0f)) ? 0.0f : _58336, asfloat((1u == (1u & _58305)) ? 3212836864u : 1065353216u), mad((_58279 || (_58269 == 0.0f)) ? 0.0f : _58288, asfloat((1u == (1u & _58252)) ? 3212836864u : 1065353216u), ((_58227 == 0.0f) || (_58240 == 0.0f)) ? 0.0f : _58241));
                                                        _62496 = asuint(_58348);
                                                        _62498 = asuint(clamp(sqrt(mad(_58353, _58353, mad(_58348, _58348, (_58345 == 0.0f) ? 0.0f : _58350))), 0.0f, 1.0f));
                                                    }
                                                    _62497 = _62496;
                                                    _62499 = _62498;
                                                }
                                                else
                                                {
                                                    _62497 = _57701;
                                                    _62499 = 1065353216u;
                                                }
                                                _58359 = _62497;
                                                _58360 = _62499;
                                            }
                                            else
                                            {
                                                _58359 = _57701;
                                                _58360 = 0u;
                                            }
                                            _62484 = (3u != (23u & asuint(asfloat(heap_ByteAddressBuffer(_57718).Load<uint>((min(((_57754 < _57727) ? _57743 : _57754), 2147483584u) >> 2u) * 4 + 0))))) ? _58360 : 0u;
                                            _62488 = _58359;
                                            _62492 = _57707;
                                        }
                                        else
                                        {
                                            _62484 = 0u;
                                            _62488 = _57701;
                                            _62492 = _57707;
                                        }
                                        _62485 = _62484;
                                        _62489 = _62488;
                                        _62493 = _62492;
                                        _64948 = true;
                                    }
                                    else
                                    {
                                        _62485 = _917;
                                        _62489 = _917;
                                        _62493 = _917;
                                        _64948 = false;
                                    }
                                    _62486 = _62485;
                                    _62490 = _62489;
                                    _62494 = _62493;
                                    _64892 = _64891;
                                    _64949 = _64948;
                                }
                                else
                                {
                                    _62486 = _917;
                                    _62490 = _917;
                                    _62494 = _917;
                                    _64892 = _64887;
                                    _64949 = false;
                                }
                                _62487 = _62486;
                                _62491 = _62490;
                                _62495 = _62494;
                                _64893 = _64892;
                                _64950 = _64949;
                            }
                            else
                            {
                                _62487 = _917;
                                _62491 = _917;
                                _62495 = _917;
                                _64893 = _64881;
                                _64950 = false;
                            }
                            _58366 = _62487;
                            _58367 = _62491;
                            _58368 = _62495;
                            _64894 = _64893;
                            _62114 = _64950;
                        }
                        else
                        {
                            _58366 = 0u;
                            _58367 = _46710;
                            _58368 = 0u;
                            _64894 = _64878;
                            _62114 = true;
                        }
                        uint _62483;
                        bool _64946;
                        if (_62114)
                        {
                            bool _58369 = !_44399;
                            float _58370 = asfloat(_58368);
                            precise float _58371 = _44355 * _58370;
                            uint _58377 = _58369 ? asuint(((_44355 == 0.0f) || (_58370 == 0.0f)) ? 0.0f : _58371) : _58367;
                            _62483 = _58369 ? uint(_44399 ? false : (uint(countbits(WaveActiveBallot(_44399 ? false : (asfloat(_58366) > asfloat(_58369 ? asuint((((1028443341u | _58377) & 2147483647u) == 0u) ? asfloat(1028443341u & _58377) : max(0.0500000007450580596923828125f, asfloat(_58377))) : _58367))).x) != 0u) != 0u)) : _44401;
                            _64946 = true;
                        }
                        else
                        {
                            _62483 = _917;
                            _64946 = false;
                        }
                        _58401 = _62483;
                        _64895 = _64894;
                        _62112 = _64946;
                    }
                    if (_62112)
                    {
                        precise float _58402 = 1.0f / _29703;
                        bool _58403 = 0.0f <= _44356;
                        precise float _58405 = _44357 * _58402;
                        uint4 _58410 = WaveActiveBallot(_58403);
                        uint _58412 = countbits(_58410.x);
                        uint _58429;
                        if (_58412 != 0u)
                        {
                            precise float _58416 = 1.0f / (((_44357 == 0.0f) || (_58402 == 0.0f)) ? 0.0f : _58405);
                            precise float _58418 = 1.0f / float(_58412 & 255u);
                            float _58421 = WaveActiveSum(asfloat(_58403 ? asuint(_58416) : 0u));
                            precise float _58422 = _58421 * _58418;
                            precise float _58427 = 1.0f / (((_58421 == 0.0f) || (_58418 == 0.0f)) ? 0.0f : _58422);
                            _58429 = asuint(_58427);
                        }
                        else
                        {
                            _58429 = 0u;
                        }
                        float _58434 = WaveActiveMin(0.0f);
                        uint _58435 = asuint(_58434);
                        bool _58443 = 0u == _58401;
                        precise float _58444 = 1.0f / ((((_58435 | 1065353216u) & 2147483647u) == 0u) ? asfloat(_58435 & 1065353216u) : max(_58434, 1.0f));
                        float _58447 = asfloat(_58429);
                        precise float _58448 = _58447 + _58447;
                        uint _58449 = asuint(_58448);
                        uint _58451 = (0.000244140625f <= _44403) ? _44323 : 0u;
                        uint _58454 = WaveReadLaneFirst(_58451);
                        float _58455 = asfloat(_58451);
                        uint _58457 = _58443 ? ((_44340 && (0u != _30060)) ? _58449 : _58429) : _58449;
                        float _58468 = (((1073741824u | _58457) & 2147483647u) == 0u) ? asfloat(1073741824u & _58457) : max(2.0f, asfloat(_58457));
                        uint4 _58471 = WaveActiveBallot(!(asfloat(_58454) == _58455));
                        precise float _58476 = _58444 * _58468;
                        bool _58482 = ((countbits(_58471.x) != 0u) ? 0u : 1u) != 0u;
                        uint _58484 = WaveReadLaneFirst(asuint(((_58444 == 0.0f) || (_58468 == 0.0f)) ? 0.0f : _58476));
                        heap_RWTexture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((min((((_97 + 352u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0))), NULL_SLOT))[uint2(_99, _143)] = asfloat(uint(mad(255.0f, sqrt(_58455), 0.5f))).xxxx;
                        uint _58531;
                        if (_58443)
                        {
                            bool _58518 = !(!(0.0f <= _44356));
                            uint _62482;
                            if (countbits(WaveActiveBallot(_58518).x) != 0u)
                            {
                                _62482 = (((countbits(WaveActiveBallot(_44330 ? false : _58518).x) != 0u) ? 0u : 1u) != 0u) ? 16u : 0u;
                            }
                            else
                            {
                                _62482 = 0u;
                            }
                            _58531 = _62482;
                        }
                        else
                        {
                            _58531 = 0u;
                        }
                        float _58552 = asfloat((_201 ? (_44340 ? false : _44411) : (_44340 ? false : (_44399 && _44411))) ? _58484 : asuint((((1069547520u | _58484) & 2147483647u) == 0u) ? asfloat(1069547520u & _58484) : max(1.5f, asfloat(_58484))));
                        precise float _58553 = 0.02083333395421504974365234375f * _58552;
                        heap_RWTexture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((_132 >> 2u) * 4 + 0))), NULL_SLOT))[uint2(_144, _146)] = asfloat((((((0.0f == _58455) && _58482) ? 128u : 0u) | ((0u != _58401) ? 2u : 0u)) | (((1.0f == _58455) && _58482) ? 32u : 0u)) | _58531).xxxx;
                        float _58563 = asfloat(_58482 ? 0u : asuint((_58552 == 0.0f) ? 0.0f : _58553));
                        heap_RWTexture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((min((((_97 + 288u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0))), NULL_SLOT))[uint2(_144, _146)] = float4(_58563, asfloat(_58482 ? 0u : 1065353216u), _58563, _58563);
                    }
                    _64896 = _64895;
                }
                else
                {
                    _64896 = _64878;
                }
                _64897 = _64896;
            }
            _61997 = _64897;
        }
        else
        {
            _61997 = _64862;
        }
        if (_61997)
        {
            return;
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
