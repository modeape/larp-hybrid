// b1e1f8b58b12a8bb, compute: RTShadowTrace32TemporalHQFarOnly.
//
// The layer's translation of the console program, its walks left in, turned into HLSL
// (bindings restored as the translation makes them), with these changes, each marked where it is:
// - each walk of the console's ray-tracing structure (`// site N`) is a host ray query of the structure view
//   the walk reads (b1e1f8b58b12a8bb.compute.views); the root load before it (header +48) is the constant 1, so the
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
// | 0 | far | 0x1d20 | 0x2c30 | scene0 | _3499 (v34) | _3502 (v39) | asfloat(1166016512u) | 65535u > v38 (0x2b54) | _7014 v21 BaryJ _7015 v23 BaryI _7016 v29 CommittedTOrEntry _7017 v30 Hit _7018 v31 Instance _7019 v38 count _7020 scratch | Contribution, Base, Geometry, Base, Primitive |
// | 1 | far | 0x4e90 | 0x5d68 | scene0 | _10793 (v38) | _10814 (v39) | asfloat(1166016512u) | 65535u > v34 (0x5c94) | _14114 v21 BaryJ _14115 v23 BaryI _14116 v32 CommittedTOrEntry _14117 v33 Hit _14118 v34 count _14119 v35 Instance | Contribution, Base, Geometry, Base, Primitive |
// | 2 | far | 0x8ad8 | 0x99f8 | scene0 | _19053 (v28) | _19061 (v33) | asfloat(1166016512u) | 65535u > v32 (0x991c) | _22536 v13 BaryJ _22537 v17 BaryI _22538 v23 CommittedTOrEntry _22539 v24 Hit _22540 v25 Instance _22541 v32 count | Contribution, Base, Geometry, Base, Primitive |
// | 3 | far | 0xbc58 | 0xcb40 | scene0 | _26284 (v30) | _26305 (v31) | asfloat(1166016512u) | 65535u > v26 (0xca6c) | _29609 v13 BaryJ _29610 v17 BaryI _29611 v24 CommittedTOrEntry _29612 v25 Hit _29613 v26 count _29614 v27 Instance | Contribution, Base, Geometry, Base, Primitive |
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

static uint _920;
static bool _32932;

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

// The host top levels of the structure views (b1e1f8b58b12a8bb.compute.views).
RaytracingAccelerationStructure scene0 : register(t248, space1); // table at root parameter 1, dword 8 (+0x20): sites 0, 1, 2, 3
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

// The candidate body of site 0 (console C 0x27e0 .. J 0x2a24): the walk's, as the translation has it,
// with what it reads of the walk from the query (header). Arguments: a0 _205, a1 _1745, a2 _3395, a3 _1752, a4 _3396, a5 _1741, a6 _3394, a7 _64.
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

// The candidate body of site 1 (console C 0x5920 .. J 0x5b64): the walk's, as the translation has it,
// with what it reads of the walk from the query (header). Arguments: a0 _205, a1 _8880, a2 _10712, a3 _8889, a4 _10714, a5 _8883, a6 _10713, a7 _64.
bool site1_commits(float cand_t, uint cand_instance_id, uint cand_contribution, uint cand_geometry, uint a0, float a1, uint a2, float a3, uint a4, float a5, uint a6, SamplerState a7)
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
    uint b8 = (16383u & asuint(asfloat(b2))) + b3;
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
        uint b29 = ((b28 >> 10u) & 8191u) * 68u;
        uint b30 = b29 + 48u;
        uint b31 = asuint(asfloat(table_lists.Load<uint>((min((((a0 + 32u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
        uint b32 = min(b31, NULL_SLOT);
        uint b33 = asuint(asfloat(view_shifts.Load<uint>((min((min(b31, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
        uint b34 = b29 + 60u;
        uint b35 = b30 + b33;
        uint b36 = b34 + b33;
        precise float b37 = a5 * cand_t;
        precise float b38 = b37 + asfloat(a6);
        uint b39 = ((asuint(asfloat(heap_ByteAddressBuffer(b32).Load<uint>((min(((b36 < b33) ? b34 : b36), 2147483584u) >> 2u) * 4 + 0))) >> 16u) + (1023u & b28)) << 5u;
        uint b40 = asuint(asfloat(table_lists.Load<uint>((min((((a0 + 672u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
        uint b41 = min(b40, NULL_SLOT);
        uint b42 = asuint(asfloat(view_shifts.Load<uint>((min((min(b40, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
        uint b43 = b39 + b42;
        ByteAddressBuffer b41_buf = heap_ByteAddressBuffer(b41);
        uint b43_off = (min(((b43 < b42) ? b39 : b43), 2147483584u) >> 2u) * 4u;
        uint4 b43_m0 = b41_buf.Load4(b43_off);
        uint4 b43_m1 = b41_buf.Load4(b43_off + 16u);
        precise float b58 = asfloat(b43_m0.y) * b38;
        precise float b59 = asfloat(b43_m1.y) * b38;
        precise float b60 = asfloat(b43_m0.z) * b25;
        precise float b61 = b60 + asfloat(b43_m0.w);
        precise float b62 = asfloat(b43_m0.x) * b23;
        precise float b63 = b62 + b58;
        precise float b64 = asfloat(b43_m1.x) * b23;
        precise float b65 = b64 + b59;
        precise float b66 = asfloat(b43_m1.z) * b25;
        precise float b67 = b66 + asfloat(b43_m1.w);
        precise float b68 = b63 + b61;
        precise float b69 = b65 + b67;
        float4 b70 = heap_Texture2D_float4(NonUniformResourceIndex(min(min(((asuint(asfloat(heap_ByteAddressBuffer(b32).Load<uint>((min(((b35 < b33) ? b30 : b35), 2147483584u) >> 2u) * 4 + 0))) << 5u) >> 5u), TITLE_LIMIT), NULL_SLOT))).SampleLevel(a7, float2(b68, b69), 0.0f);
        uint b71 = asuint(b70.x);
        uint b81 = asuint(b70.y);
        uint b91 = ((uint(asuint16(float16_t(asfloat(b71)))) | (uint(asuint16(float16_t(asfloat(b81)))) << 16u)) >> 16u) & 65535u;
        b18 = (true && (true && (true && (spvUnpackHalf2x16(b91).x >= asfloat(heap_ByteAddressBuffer(b20).Load<uint>((min(((b27 < b21) ? b26 : b27), 2147483584u) >> 2u) * 4 + 0)))))) ? 4294967295u : 0u;
    }
    return 4294967295u == b18;
}

// The candidate body of site 2 (console C 0x95a8 .. J 0x97ec): the walk's, as the translation has it,
// with what it reads of the walk from the query (header). Arguments: a0 _205, a1 _17389, a2 _18964, a3 _17396, a4 _18965, a5 _17385, a6 _18963, a7 _64.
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

// The candidate body of site 3 (console C 0xc6f8 .. J 0xc93c): the walk's, as the translation has it,
// with what it reads of the walk from the query (header). Arguments: a0 _205, a1 _24385, a2 _26204, a3 _24391, a4 _26205, a5 _24382, a6 _26203, a7 _64.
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
    uint _146 = asuint(_145);
    uint _147 = _143 >> 3u;
    float _148 = float(_143);
    precise float _149 = 0.5f + _145;
    precise float _151 = 0.5f + _148;
    uint _152 = 72u + _127;
    float _161 = asfloat(heap_ByteAddressBuffer(_115).Load<uint>((min(((_152 < _127) ? 72u : _152), 2147483584u) >> 2u) * 4 + 0));
    uint _162 = 76u + _127;
    uint _172 = 80u + _127;
    float4 _182 = heap_RWTexture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((_132 >> 2u) * 4 + 0))), NULL_SLOT))[uint2(_144, _147)].xxxx;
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
    if (!((1.0f <= _190) || ((0.0f > _190) || ((1.0f <= _192) || (0.0f > _192)))))
    {
        uint _216 = min((((_97 + 192u) >> 5u) << 2u), 2147483584u);
        uint _230 = asuint(asfloat(table_lists.Load<uint>((_107 >> 2u) * 4 + 0)));
        uint _231 = min(_230, NULL_SLOT);
        uint _240 = asuint(asfloat(view_shifts.Load<uint>((min((min(_230, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
        uint _241 = 4u + _240;
        float _248 = asfloat(heap_ByteAddressBuffer(_231).Load<uint>((min(((_241 < _240) ? 4u : _241), 2147483584u) >> 2u) * 4 + 0));
        uint _249 = 8u + _240;
        float _256 = asfloat(heap_ByteAddressBuffer(_231).Load<uint>((min(((_249 < _240) ? 8u : _249), 2147483584u) >> 2u) * 4 + 0));
        uint _257 = 12u + _240;
        uint _270 = min((((_205 + 800u) >> 5u) << 2u), 2147483584u);
        float4 _279 = heap_Texture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((_216 >> 2u) * 4 + 0))), NULL_SLOT)).Load(int3(uint2(_99, _143), 0u));
        float _281 = _279.x;
        precise float _282 = asfloat(heap_ByteAddressBuffer(_231).Load<uint>((min(((_257 < _240) ? 12u : _257), 2147483584u) >> 2u) * 4 + 0)) + 1.0f;
        uint _287 = asuint(heap_Texture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((_270 >> 2u) * 4 + 0))), NULL_SLOT)).Load(int3(uint2(_99, _143), 0u)).y);
        precise float _288 = _282 - _281;
        precise float _292 = 1.0f / _288;
        precise float _299 = _256 * _292;
        precise float _302 = (-0.0f) - _299;
        float _304 = ((1u == (3u & _287)) || ((2u == (7u & _287)) || (1u == (1u & (_287 >> 6u))))) ? _302 : _299;
        bool _306 = 0.0f == _281;
        uint _16127;
        uint _16128;
        bool _32919;
        bool _34013;
        if (_306)
        {
            uint _312 = min(asuint(asfloat(table_lists.Load<uint>((_216 >> 2u) * 4 + 0))), NULL_SLOT);
            uint _315 = 4294967294u & _99;
            uint _317 = 1u | _99;
            uint _318 = 4294967294u & _143;
            uint _319 = 1u | _143;
            float4 _320 = heap_Texture2D_float4(_312).Load(int3(uint2(_317, _318), 0u));
            float _322 = _320.x;
            float4 _324 = heap_Texture2D_float4(_312).Load(int3(uint2(_315, _318), 0u));
            float _326 = _324.x;
            float4 _328 = heap_Texture2D_float4(_312).Load(int3(uint2(_315, _319), 0u));
            float _330 = _328.x;
            float4 _332 = heap_Texture2D_float4(_312).Load(int3(uint2(_317, _319), 0u));
            float _334 = _332.x;
            bool _336 = _322 > _326;
            uint _337 = _336 ? asuint(_322) : asuint(_326);
            bool _340 = _330 > asfloat(_337);
            uint _341 = _340 ? asuint(_330) : _337;
            bool _344 = _334 > asfloat(_341);
            uint _345 = _344 ? 3u : (_340 ? 2u : uint(_336));
            uint _349 = (_345 & 1u) | _315;
            uint _350 = (_345 >> 1u) | _318;
            bool _352 = 0.0f == asfloat(_344 ? asuint(_334) : _341);
            uint _364;
            uint _365;
            if (_352)
            {
                heap_RWTexture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((_132 >> 2u) * 4 + 0))), NULL_SLOT))[uint2(_144, _147)] = 0.0f.xxxx;
                _364 = 0u;
                _365 = 0u;
            }
            else
            {
                _364 = asuint(_282);
                _365 = _345;
            }
            uint _33513;
            uint _33516;
            bool _34012;
            bool _34027;
            if (_352)
            {
                _33513 = _365;
                _33516 = 0u;
                _34012 = false;
                _34027 = true;
            }
            else
            {
                float _382 = float(_350);
                float _383 = float(_349);
                precise float _384 = 0.5f + _382;
                precise float _385 = 0.5f + _383;
                precise float _386 = _189 * _384;
                precise float _387 = _191 * _385;
                uint _391 = asuint(heap_Texture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((_270 >> 2u) * 4 + 0))), NULL_SLOT)).Load(int3(uint2(_349, _350), 0u)).y);
                uint _396 = min((((_205 + 2240u) >> 5u) << 2u), 2147483584u);
                uint _401 = asuint(asfloat(table_lists.Load<uint>((_396 >> 2u) * 4 + 0)));
                bool _404 = (_401 >> 31u) != 0u;
                uint _409 = min((_404 ? HEAP_VIEW_SLOT : _401), NULL_SLOT);
                float _417 = asfloat(heap_ByteAddressBuffer(_409).Load<uint>((min(((_404 ? (_401 << 4u) : 0u) + 208u), 2147483584u) >> 2u) * 4 + 0));
                precise float _424 = asfloat(_364) - heap_Texture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((_216 >> 2u) * 4 + 0))), NULL_SLOT)).Load(int3(uint2(_349, _350), 0u)).x;
                precise float _429 = 1.0f / _424;
                precise float _434 = _256 * _429;
                precise float _437 = (-0.0f) - _434;
                float _438 = ((1u == (3u & _391)) || ((2u == (7u & _391)) || (1u == (1u & (_391 >> 6u))))) ? _437 : _434;
                float _440 = abs(_438);
                precise float _441 = _440 * _417;
                uint _442 = 2147483647u & asuint(_438);
                bool _444 = 0.0f > _438;
                precise float _445 = _417 * _440;
                precise float _446 = _445 + _441;
                uint _829;
                uint _830;
                if (_444)
                {
                    float4 _460 = heap_Texture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((min((((_97 + 256u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0))), NULL_SLOT)).Load(int3(uint2(_349, _350), 0u));
                    precise float _464 = _460.x * _191;
                    precise float _465 = _464 + _387;
                    uint _466 = asuint(_465);
                    precise float _467 = _460.y * _189;
                    precise float _468 = _467 + _386;
                    uint _469 = asuint(_468);
                    precise float _470 = _465 * 2.0f;
                    precise float _472 = _470 + (-1.0f);
                    precise float _474 = _468 * 2.0f;
                    precise float _475 = _474 + (-1.0f);
                    bool _477 = abs(_472) < 1.0f;
                    bool _479 = abs(_475) < 1.0f;
                    precise float _480 = _468 + _468;
                    uint _821;
                    uint _822;
                    if (_477 ? (!_479) : true)
                    {
                        _821 = 0u;
                        _822 = 0u;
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
                        precise float _531 = _386 * (-2.0f);
                        precise float _533 = _531 + 1.0f;
                        precise float _534 = _387 * 2.0f;
                        precise float _535 = _534 + (-1.0f);
                        float _536 = asfloat(_442);
                        precise float _537 = _536 + _536;
                        uint _538 = 16u + _498;
                        uint _547 = 20u + _498;
                        uint _556 = 24u + _498;
                        uint _565 = 28u + _498;
                        uint _576 = WaveGetLaneIndex() & 4294967292u;
                        float _586 = asfloat(QuadReadLaneAt(_466, 0u));
                        float _587 = asfloat(QuadReadLaneAt(_469, 0u));
                        precise float _592 = asfloat(QuadReadLaneAt(_466, 1u)) - _586;
                        precise float _593 = asfloat(QuadReadLaneAt(_466, 2u)) - _586;
                        precise float _594 = asfloat(QuadReadLaneAt(_469, 1u)) - _587;
                        precise float _595 = asfloat(QuadReadLaneAt(_469, 2u)) - _587;
                        uint _604 = 32u + _498;
                        uint _613 = 36u + _498;
                        uint _622 = 40u + _498;
                        uint _635 = asuint(asfloat(table_lists.Load<uint>((_396 >> 2u) * 4 + 0)));
                        bool _637 = (_635 >> 31u) != 0u;
                        uint _640 = _637 ? (_635 << 4u) : 0u;
                        uint _641 = min((_637 ? HEAP_VIEW_SLOT : _635), NULL_SLOT);
                        uint _644 = min(_640, 2147483584u) >> 2u;
                        float3 _655 = asfloat(uint3(heap_ByteAddressBuffer(_641).Load<uint>(_644 * 4 + 0), heap_ByteAddressBuffer(_641).Load<uint>((_644 + 1u) * 4 + 0), heap_ByteAddressBuffer(_641).Load<uint>((_644 + 2u) * 4 + 0)));
                        uint _661 = min((_640 + 16u), 2147483584u) >> 2u;
                        float3 _671 = asfloat(uint3(heap_ByteAddressBuffer(_641).Load<uint>(_661 * 4 + 0), heap_ByteAddressBuffer(_641).Load<uint>((_661 + 1u) * 4 + 0), heap_ByteAddressBuffer(_641).Load<uint>((_661 + 2u) * 4 + 0)));
                        uint _677 = min((_640 + 32u), 2147483584u) >> 2u;
                        float3 _687 = asfloat(uint3(heap_ByteAddressBuffer(_641).Load<uint>(_677 * 4 + 0), heap_ByteAddressBuffer(_641).Load<uint>((_677 + 1u) * 4 + 0), heap_ByteAddressBuffer(_641).Load<uint>((_677 + 2u) * 4 + 0)));
                        uint _694 = min((_640 + 48u), 2147483584u) >> 2u;
                        float3 _704 = asfloat(uint3(heap_ByteAddressBuffer(_641).Load<uint>(_694 * 4 + 0), heap_ByteAddressBuffer(_641).Load<uint>((_694 + 1u) * 4 + 0), heap_ByteAddressBuffer(_641).Load<uint>((_694 + 2u) * 4 + 0)));
                        uint _708 = 44u + _498;
                        uint _717 = 48u + _498;
                        uint _725 = 272u + _529;
                        uint _734 = 276u + _529;
                        uint _743 = 280u + _529;
                        precise float _752 = asfloat(heap_ByteAddressBuffer(_489).Load<uint>((min(((_547 < _498) ? 20u : _547), 2147483584u) >> 2u) * 4 + 0)) * _533;
                        precise float _753 = asfloat(heap_ByteAddressBuffer(_489).Load<uint>((min(((_604 < _498) ? 32u : _604), 2147483584u) >> 2u) * 4 + 0)) * _533;
                        precise float _754 = asfloat(heap_ByteAddressBuffer(_489).Load<uint>((min(((_538 < _498) ? 16u : _538), 2147483584u) >> 2u) * 4 + 0)) * _535;
                        precise float _755 = _754 + _752;
                        precise float _756 = _671.y * _530;
                        precise float _757 = _655.y * _530;
                        precise float _758 = _687.y * _530;
                        precise float _759 = asfloat(heap_ByteAddressBuffer(_489).Load<uint>((min(((_565 < _498) ? 28u : _565), 2147483584u) >> 2u) * 4 + 0)) * _535;
                        precise float _760 = _759 + _753;
                        precise float _761 = asfloat(heap_ByteAddressBuffer(_489).Load<uint>((min(((_708 < _498) ? 44u : _708), 2147483584u) >> 2u) * 4 + 0)) * _533;
                        precise float _762 = _671.x * _472;
                        precise float _763 = _762 + _756;
                        precise float _764 = _655.x * _472;
                        precise float _765 = _764 + _757;
                        precise float _766 = _687.x * _472;
                        precise float _767 = _766 + _758;
                        precise float _768 = asfloat(heap_ByteAddressBuffer(_489).Load<uint>((min(((_613 < _498) ? 36u : _613), 2147483584u) >> 2u) * 4 + 0)) + _760;
                        precise float _769 = asfloat(heap_ByteAddressBuffer(_489).Load<uint>((min(((_622 < _498) ? 40u : _622), 2147483584u) >> 2u) * 4 + 0)) * _535;
                        precise float _770 = _769 + _761;
                        precise float _772 = _671.z + _763;
                        precise float _773 = _655.z + _765;
                        precise float _774 = asfloat(heap_ByteAddressBuffer(_489).Load<uint>((min(((_556 < _498) ? 24u : _556), 2147483584u) >> 2u) * 4 + 0)) + _755;
                        precise float _775 = _687.z + _767;
                        float _776 = abs(heap_Texture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((min((((_97 + 224u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0))), NULL_SLOT)).SampleGrad(_61, float2(_465, _468), float2(_592, _594), float2(_593, _595)).x);
                        precise float _777 = _776 * _772;
                        precise float _778 = _776 * _773;
                        precise float _779 = _776 * _775;
                        precise float _780 = (-0.0f) - _777;
                        precise float _781 = _536 * _768;
                        precise float _782 = _781 + _780;
                        precise float _783 = asfloat(heap_ByteAddressBuffer(_489).Load<uint>((min(((_717 < _498) ? 48u : _717), 2147483584u) >> 2u) * 4 + 0)) + _770;
                        precise float _784 = (-0.0f) - _778;
                        precise float _785 = _536 * _774;
                        precise float _786 = _785 + _784;
                        precise float _787 = 1.0f / _161;
                        precise float _788 = _704.y + _782;
                        precise float _789 = (-0.0f) - _779;
                        precise float _790 = _536 * _783;
                        precise float _791 = _790 + _789;
                        precise float _792 = _704.x + _786;
                        precise float _793 = asfloat(heap_ByteAddressBuffer(_520).Load<uint>((min(((_734 < _529) ? 276u : _734), 2147483584u) >> 2u) * 4 + 0)) * _788;
                        precise float _794 = _788 * _788;
                        precise float _795 = _704.z + _791;
                        precise float _796 = (-0.0f) - asfloat(heap_ByteAddressBuffer(_520).Load<uint>((min(((_725 < _529) ? 272u : _725), 2147483584u) >> 2u) * 4 + 0));
                        precise float _797 = (-0.0f) - _793;
                        precise float _798 = _792 * _796;
                        precise float _799 = _798 + _797;
                        precise float _800 = _792 * _792;
                        precise float _801 = _800 + _794;
                        precise float _802 = _248 * _537;
                        precise float _803 = (-0.0f) - _795;
                        precise float _804 = asfloat(heap_ByteAddressBuffer(_520).Load<uint>((min(((_743 < _529) ? 280u : _743), 2147483584u) >> 2u) * 4 + 0)) * _803;
                        precise float _805 = _804 + _799;
                        precise float _806 = _795 * _795;
                        precise float _807 = _806 + _801;
                        precise float _808 = _802 * _787;
                        precise float _809 = (-0.0f) - _805;
                        precise float _810 = _805 * _809;
                        precise float _811 = _810 + _807;
                        precise float _812 = _808 + _808;
                        precise float _814 = 1.5f * _812;
                        _821 = (_477 && (_479 && (sqrt(_811) > _814))) ? 4294967295u : 0u;
                        _822 = asuint(_770);
                    }
                    _829 = uint(countbits(WaveActiveBallot(4294967295u == _821).x) > 16u);
                    _830 = _822;
                }
                else
                {
                    _829 = 0u;
                    _830 = 0u;
                }
                uint _835 = min((((_205 + 1664u) >> 5u) << 2u), 2147483584u);
                uint _848 = asuint(asfloat(table_lists.Load<uint>((_107 >> 2u) * 4 + 0)));
                uint _849 = min(_848, NULL_SLOT);
                uint _858 = asuint(asfloat(view_shifts.Load<uint>((min((min(_848, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                precise float _859 = _386 * (-2.0f);
                precise float _860 = _859 + 1.0f;
                precise float _861 = _387 * 2.0f;
                precise float _862 = _861 + (-1.0f);
                float4 _863 = heap_Texture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((_835 >> 2u) * 4 + 0))), NULL_SLOT)).Load(int3(uint2(_349, _350), 0u));
                uint _871 = min((((_205 + 320u) >> 5u) << 2u), 2147483584u);
                uint _876 = asuint(asfloat(table_lists.Load<uint>((_871 >> 2u) * 4 + 0)));
                uint _877 = min(_876, NULL_SLOT);
                uint _886 = asuint(asfloat(view_shifts.Load<uint>((min((min(_876, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                uint _891 = min((((_205 + 1376u) >> 5u) << 2u), 2147483584u);
                uint _904 = min((((_97 + 416u) >> 5u) << 2u), 2147483584u);
                uint _909 = asuint(asfloat(table_lists.Load<uint>((_904 >> 2u) * 4 + 0)));
                bool _911 = (_909 >> 31u) != 0u;
                uint _914 = _911 ? (_909 << 4u) : 0u;
                uint _915 = min((_911 ? HEAP_VIEW_SLOT : _909), NULL_SLOT);
                uint _944 = 308u + _886;
                float _952 = asfloat(heap_ByteAddressBuffer(_877).Load<uint>((min(((_944 < _886) ? 308u : _944), 2147483584u) >> 2u) * 4 + 0));
                float4 _953 = heap_Texture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((_891 >> 2u) * 4 + 0))), NULL_SLOT)).Load(int3(uint2(_349, _350), 0u));
                float _955 = _953.x;
                uint _956 = asuint(_955);
                uint _959 = 40u + _858;
                float _966 = asfloat(heap_ByteAddressBuffer(_849).Load<uint>((min(((_959 < _858) ? 40u : _959), 2147483584u) >> 2u) * 4 + 0));
                uint _967 = 44u + _858;
                float _974 = asfloat(heap_ByteAddressBuffer(_849).Load<uint>((min(((_967 < _858) ? 44u : _967), 2147483584u) >> 2u) * 4 + 0));
                uint _975 = 48u + _858;
                float _982 = asfloat(heap_ByteAddressBuffer(_849).Load<uint>((min(((_975 < _858) ? 48u : _975), 2147483584u) >> 2u) * 4 + 0));
                uint _983 = 16u + _858;
                uint _991 = 20u + _858;
                uint _999 = 24u + _858;
                uint _1007 = 28u + _858;
                uint _1015 = 32u + _858;
                uint _1023 = 36u + _858;
                precise float _1031 = _974 * _860;
                precise float _1032 = asfloat(heap_ByteAddressBuffer(_849).Load<uint>((min(((_991 < _858) ? 20u : _991), 2147483584u) >> 2u) * 4 + 0)) * _860;
                precise float _1033 = _966 * _862;
                precise float _1034 = _1033 + _1031;
                precise float _1035 = asfloat(heap_ByteAddressBuffer(_849).Load<uint>((min(((_983 < _858) ? 16u : _983), 2147483584u) >> 2u) * 4 + 0)) * _862;
                precise float _1036 = _1035 + _1032;
                precise float _1037 = _982 + _1034;
                precise float _1038 = asfloat(heap_ByteAddressBuffer(_849).Load<uint>((min(((_999 < _858) ? 24u : _999), 2147483584u) >> 2u) * 4 + 0)) + _1036;
                float _1039 = asfloat(_442);
                precise float _1040 = _1039 * _1038;
                precise float _1041 = _1040 + 0.0f;
                precise float _1042 = 255.0f * _863.y;
                precise float _1044 = 255.0f * _863.z;
                precise float _1045 = 255.0f * _863.w;
                uint _1049 = (uint(_1044) << 8u) | uint(_1042);
                precise float _1058 = _955 * 2.0f;
                precise float _1059 = _1058 + (-1.0f);
                precise float _1061 = 0.00024420025874860584735870361328125f * float(4095u & _1049);
                precise float _1064 = abs(_1059) * _1059;
                precise float _1065 = 0.00024420025874860584735870361328125f * float((((uint(_1045) << 16u) | _1049) >> 12u) & 4095u);
                precise float _1066 = _1061 * 2.0f;
                precise float _1067 = _1066 + (-1.0f);
                precise float _1068 = _1065 * 2.0f;
                precise float _1069 = _1068 + (-1.0f);
                precise float _1071 = 1.0f - abs(_1067);
                precise float _1074 = _1071 - abs(_1069);
                precise float _1075 = (-0.0f) - _1074;
                float _1081 = clamp(((asuint(_1075) & 2147483647u) == 0u) ? _1075 : max(_1075, _1075), 0.0f, 1.0f);
                precise float _1082 = (-0.0f) - _1081;
                precise float _1085 = _1069 + ((0.0f <= _1069) ? _1082 : _1081);
                precise float _1087 = asfloat(heap_ByteAddressBuffer(_849).Load<uint>((min(((_1015 < _858) ? 32u : _1015), 2147483584u) >> 2u) * 4 + 0)) * _860;
                precise float _1088 = _952 * 0.5f;
                uint _1089 = asuint(_1088);
                precise float _1090 = _1067 + ((0.0f <= _1067) ? _1082 : _1081);
                precise float _1091 = _1085 * _1085;
                precise float _1092 = asfloat(heap_ByteAddressBuffer(_849).Load<uint>((min(((_1007 < _858) ? 28u : _1007), 2147483584u) >> 2u) * 4 + 0)) * _862;
                precise float _1093 = _1092 + _1087;
                precise float _1094 = _1090 * _1090;
                precise float _1095 = _1094 + _1091;
                precise float _1096 = asfloat(heap_ByteAddressBuffer(_849).Load<uint>((min(((_1023 < _858) ? 36u : _1023), 2147483584u) >> 2u) * 4 + 0)) + _1093;
                precise float _1097 = 5.75904178619384765625f * _1088;
                precise float _1099 = _1074 * _1074;
                precise float _1100 = _1099 + _1095;
                precise float _1101 = _1039 * _1096;
                precise float _1102 = _1101 + 0.0f;
                precise float _1103 = _1064 * _1097;
                float _1105 = rsqrt(_1100);
                precise float _1106 = _1039 * _1037;
                precise float _1107 = _1106 + 0.0f;
                precise float _1108 = _1074 * _1105;
                uint _1109 = asuint(_1108);
                precise float _1110 = _1085 * _1105;
                uint _1111 = asuint(_1110);
                precise float _1112 = _1090 * _1105;
                uint _1113 = asuint(_1112);
                bool _1114 = !_444;
                precise float _1115 = _1110 * _1096;
                precise float _1118 = _952 * (-0.5f);
                uint _1121 = _1114 ? asuint(_1118) : _830;
                precise float _1122 = (-0.0f) - _1038;
                precise float _1124 = (-0.0f) - asfloat(_1114 ? asuint(_1115) : 0u);
                precise float _1125 = _1112 * _1122;
                precise float _1126 = _1125 + _1124;
                precise float _1129 = (-0.0f) - _1108;
                precise float _1131 = _1037 * _1129;
                precise float _1132 = _1131 + asfloat(_1114 ? asuint(_1126) : 0u);
                precise float _1136 = _1103 * asfloat(_1114 ? asuint(_1132) : 0u);
                uint _1138 = _1114 ? asuint(_1136) : 0u;
                float _1139 = abs(_1103);
                uint _1142 = asuint(_1139) | _1089;
                float _1149 = asfloat(_1138);
                float _1150 = asfloat(_1121);
                float _1151 = min(_1149, _1150);
                precise float _1169 = 0.5f * asfloat(_1114 ? asuint(((_1142 & 2147483647u) == 0u) ? asfloat(_1142) : min(_1139, _1088)) : asuint(_1103));
                precise float _1175 = 1.5f * abs(asfloat(_1114 ? asuint(((((_1138 & 2147483647u) > 2139095040u) || ((_1121 & 2147483647u) > 2139095040u)) || ((_1089 & 2147483647u) > 2139095040u)) ? min(_1151, _1088) : max(_1151, min(max(_1149, _1150), _1088))) : _1089));
                precise float _1176 = _1175 + asfloat(_1114 ? asuint(_1169) : 0u);
                uint _1183 = min((((_205 + 288u) >> 5u) << 2u), 2147483584u);
                uint _1188 = asuint(asfloat(table_lists.Load<uint>((_1183 >> 2u) * 4 + 0)));
                uint _1189 = min(_1188, NULL_SLOT);
                uint _1198 = asuint(asfloat(view_shifts.Load<uint>((min((min(_1188, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                uint _1202 = min((_914 + 528u), 2147483584u) >> 2u;
                float4 _1215 = asfloat(uint4(heap_ByteAddressBuffer(_915).Load<uint>(_1202 * 4 + 0), heap_ByteAddressBuffer(_915).Load<uint>((_1202 + 1u) * 4 + 0), heap_ByteAddressBuffer(_915).Load<uint>((_1202 + 2u) * 4 + 0), heap_ByteAddressBuffer(_915).Load<uint>((_1202 + 3u) * 4 + 0)));
                uint _1223 = min((_914 + 544u), 2147483584u) >> 2u;
                float4 _1236 = asfloat(uint4(heap_ByteAddressBuffer(_915).Load<uint>(_1223 * 4 + 0), heap_ByteAddressBuffer(_915).Load<uint>((_1223 + 1u) * 4 + 0), heap_ByteAddressBuffer(_915).Load<uint>((_1223 + 2u) * 4 + 0), heap_ByteAddressBuffer(_915).Load<uint>((_1223 + 3u) * 4 + 0)));
                uint _1244 = min((_914 + 560u), 2147483584u) >> 2u;
                float4 _1257 = asfloat(uint4(heap_ByteAddressBuffer(_915).Load<uint>(_1244 * 4 + 0), heap_ByteAddressBuffer(_915).Load<uint>((_1244 + 1u) * 4 + 0), heap_ByteAddressBuffer(_915).Load<uint>((_1244 + 2u) * 4 + 0), heap_ByteAddressBuffer(_915).Load<uint>((_1244 + 3u) * 4 + 0)));
                float _1258 = _1257.x;
                float _1259 = _1257.y;
                float _1260 = _1257.z;
                float _1261 = _1257.w;
                uint _1262 = 580u + _1198;
                uint _1271 = 584u + _1198;
                precise float _1280 = _1215.x * _1041;
                precise float _1281 = _1236.x * _1041;
                precise float _1282 = _1258 * _1041;
                precise float _1283 = _1215.y * _1102;
                precise float _1284 = _1283 + _1280;
                precise float _1285 = _1236.y * _1102;
                precise float _1286 = _1285 + _1281;
                precise float _1287 = _1259 * _1102;
                precise float _1288 = _1287 + _1282;
                precise float _1289 = _1215.z * _1107;
                precise float _1290 = _1289 + _1284;
                precise float _1291 = _1236.z * _1107;
                precise float _1292 = _1291 + _1286;
                precise float _1293 = _1260 * _1107;
                precise float _1294 = _1293 + _1288;
                precise float _1295 = _1215.w + _1290;
                precise float _1296 = _1236.w + _1292;
                precise float _1298 = _1261 + _1294;
                precise float _1299 = _1295 * 2.0f;
                precise float _1300 = _1299 + (-1.0f);
                precise float _1302 = _1296 * 2.0f;
                precise float _1303 = _1302 + (-1.0f);
                uint _1309 = 2147483647u & asuint(_1300);
                uint _1310 = 2147483647u & asuint(_1303);
                uint _1351;
                uint _1352;
                uint _1353;
                uint _1354;
                if ((!(abs(_1300) > 1.0f)) ? (!(!(abs(_1303) > 1.0f))) : true)
                {
                    _1351 = 0u;
                    _1352 = 0u;
                    _1353 = 0u;
                    _1354 = 1065353216u;
                }
                else
                {
                    precise float _1335 = (-0.89999997615814208984375f) + ((((_1309 | _1310) & 2147483647u) == 0u) ? asfloat(_1309 & _1310) : max(asfloat(_1309), asfloat(_1310)));
                    precise float _1337 = 10.0f * _1335;
                    float4 _1343 = heap_Texture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((min((((_205 + 1248u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0))), NULL_SLOT)).SampleLevel(_62, float2(_1295, _1296), 1.0f);
                    _1351 = asuint(_1343.x);
                    _1352 = asuint(_1343.y);
                    _1353 = asuint(_1343.z);
                    _1354 = asuint(clamp(_1337, 0.0f, 1.0f));
                }
                uint _1360 = min((((_205 + 1888u) >> 5u) << 2u), 2147483584u);
                precise float _1371 = (-0.0f) - asfloat(_1351);
                precise float _1372 = _1298 * asfloat(_1352);
                precise float _1373 = _1372 + _1371;
                uint _1375 = (1u == (1u & (_391 >> 3u))) ? 1065353216u : 0u;
                float _1379 = ((asuint(_1373) & 2147483647u) == 0u) ? 0.0f : max(0.0f, _1373);
                uint _1383 = _1353 | asuint(_1379);
                precise float _1388 = (-1.44269502162933349609375f) * (((_1383 & 2147483647u) == 0u) ? asfloat(_1383) : min(asfloat(_1353), _1379));
                float4 _1390 = heap_Texture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((_1360 >> 2u) * 4 + 0))), NULL_SLOT)).Load(int3(uint2(_349, _350), 0u));
                float _1392 = _1390.x;
                uint _1393 = asuint(_1392);
                precise float _1395 = asfloat(heap_ByteAddressBuffer(_1189).Load<uint>((min(((_1271 < _1198) ? 584u : _1271), 2147483584u) >> 2u) * 4 + 0)) + exp2(_1388);
                float _1396 = clamp(_1395, 0.0f, 1.0f);
                precise float _1397 = asfloat(heap_ByteAddressBuffer(_1189).Load<uint>((min(((_1262 < _1198) ? 580u : _1262), 2147483584u) >> 2u) * 4 + 0)) - _1396;
                uint _1402 = asuint(asfloat(table_lists.Load<uint>((_396 >> 2u) * 4 + 0)));
                bool _1404 = (_1402 >> 31u) != 0u;
                uint _1408 = min((_1404 ? HEAP_VIEW_SLOT : _1402), NULL_SLOT);
                uint _1413 = min(((_1404 ? (_1402 << 4u) : 0u) + 176u), 2147483584u) >> 2u;
                float4 _1426 = asfloat(uint4(heap_ByteAddressBuffer(_1408).Load<uint>(_1413 * 4 + 0), heap_ByteAddressBuffer(_1408).Load<uint>((_1413 + 1u) * 4 + 0), heap_ByteAddressBuffer(_1408).Load<uint>((_1413 + 2u) * 4 + 0), heap_ByteAddressBuffer(_1408).Load<uint>((_1413 + 3u) * 4 + 0)));
                float _1428 = _1426.y;
                float _1430 = _1426.w;
                precise float _1432 = asfloat(_1354) * _1397;
                precise float _1433 = _1432 + _1396;
                precise float _1434 = _1426.z - _1430;
                precise float _1435 = _1433 * _1434;
                precise float _1436 = _1435 + _1430;
                float _1445 = (((_1375 | _1393) & 2147483647u) == 0u) ? asfloat(_1375 & _1393) : max(asfloat(_1375), _1392);
                bool _1446 = 0.0f < _1445;
                uint _1479;
                if (_1446)
                {
                    uint _1451 = asuint(asfloat(table_lists.Load<uint>((_396 >> 2u) * 4 + 0)));
                    bool _1453 = (_1451 >> 31u) != 0u;
                    uint _1457 = min((_1453 ? HEAP_VIEW_SLOT : _1451), NULL_SLOT);
                    uint _1461 = min(((_1453 ? (_1451 << 4u) : 0u) + 192u), 2147483584u) >> 2u;
                    float4 _1469 = asfloat(uint4(_920, _920, heap_ByteAddressBuffer(_1457).Load<uint>((_1461 + 2u) * 4 + 0), heap_ByteAddressBuffer(_1457).Load<uint>((_1461 + 3u) * 4 + 0)));
                    float _1471 = _1469.w;
                    precise float _1472 = _1469.z - _1471;
                    precise float _1473 = _1433 * _1472;
                    precise float _1474 = _1473 + _1471;
                    precise float _1475 = _1474 - _1436;
                    precise float _1476 = _1445 * _1475;
                    precise float _1477 = _1476 + _1436;
                    _1479 = asuint(_1477);
                }
                else
                {
                    _1479 = asuint(_1436);
                }
                float _1483 = asfloat(_1479);
                precise float _1484 = (-0.0f) - _1483;
                precise float _1485 = _1484 * _1483;
                precise float _1486 = _1485 + 1.0f;
                float _1489 = sqrt(_1486);
                uint _1494 = asuint(asfloat(table_lists.Load<uint>((_396 >> 2u) * 4 + 0)));
                bool _1496 = (_1494 >> 31u) != 0u;
                uint _1500 = min((_1496 ? HEAP_VIEW_SLOT : _1494), NULL_SLOT);
                uint _1516 = min((((_205 + 576u) >> 5u) << 2u), 2147483584u);
                uint _1530 = _201 ? 0u : ((asuint(asfloat(uint4(_920, _920, _920, heap_ByteAddressBuffer(_1500).Load<uint>(((min(((_1496 ? (_1494 << 4u) : 0u) + 208u), 2147483584u) >> 2u) + 3u) * 4 + 0))).w) << 14u) & 114688u);
                uint _1537 = asuint(heap_Buffer_float4(min(asuint(asfloat(table_lists.Load<uint>((_1516 >> 2u) * 4 + 0))), NULL_SLOT)).Load(min((((127u & _349) | _1530) | (16256u & (_350 << 7u))), 134217727u)).x);
                precise float _1547 = 0.5f + float(_1537 & 255u);
                precise float _1548 = 0.5f + float((_1537 >> 8u) & 255u);
                precise float _1549 = 0.5f + float((_1537 >> 16u) & 255u);
                precise float _1550 = 0.00390625f * _1547;
                precise float _1552 = 0.00390625f * _1548;
                precise float _1554 = 0.00390625f * _1549;
                precise float _1555 = _1550 * 2.0f;
                precise float _1556 = _1555 + (-1.0f);
                uint _1557 = asuint(_1556);
                precise float _1558 = _1552 * 2.0f;
                precise float _1559 = _1558 + (-1.0f);
                bool _1563 = abs(_1556) > abs(_1559);
                precise float _1564 = 1.0f / _1556;
                precise float _1568 = _1559 * asfloat(_1563 ? asuint(_1564) : asuint(_1296));
                uint _1570 = _1563 ? asuint(_1568) : asuint(_1559);
                float _1571 = asfloat(_1570);
                precise float _1572 = 0.785398185253143310546875f * _1571;
                bool _1576 = !_1563;
                precise float _1577 = 1.0f / _1571;
                precise float _1581 = _1556 * asfloat(_1576 ? asuint(_1577) : asuint(_1552));
                precise float _1585 = asfloat(_1576 ? asuint(_1581) : _1557) * (-0.785398185253143310546875f);
                precise float _1587 = _1585 + 1.57079637050628662109375f;
                uint _1596 = min((((_205 + 960u) >> 5u) << 2u), 2147483584u);
                uint _1609 = min((((_205 + 1344u) >> 5u) << 2u), 2147483584u);
                uint _1622 = min((((_205 + 1088u) >> 5u) << 2u), 2147483584u);
                float _1631 = asfloat(_1576 ? asuint(_1587) : (_1563 ? asuint(_1572) : 0u));
                precise float _1632 = 0.15915493667125701904296875f * _1631;
                precise float _1634 = 255.0f * _953.w;
                precise float _1635 = 255.0f * _953.z;
                precise float _1639 = (-0.0f) - trunc(_1632);
                precise float _1640 = _1631 * 0.15915493667125701904296875f;
                precise float _1641 = _1640 + _1639;
                precise float _1643 = _1641 - round(_1641);
                float _1645 = (_1641 == 0.0f) ? _1641 : _1643;
                precise float _1646 = _1645 * 6.283185482025146484375f;
                float _1649 = abs(_1645);
                float4 _1659 = heap_Texture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((_1622 >> 2u) * 4 + 0))), NULL_SLOT)).Load(int3(uint2(_349, _350), 0u));
                uint _1664 = asuint(_1659.z);
                float _1665 = _1659.w;
                uint _1666 = asuint(_1665);
                uint _1675 = min((((_97 + 480u) >> 5u) << 2u), 2147483584u);
                uint _1680 = asuint(asfloat(table_lists.Load<uint>((_1675 >> 2u) * 4 + 0)));
                bool _1682 = (_1680 >> 31u) != 0u;
                uint _1685 = _1682 ? (_1680 << 4u) : 0u;
                uint _1686 = min((_1682 ? HEAP_VIEW_SLOT : _1680), NULL_SLOT);
                uint _1690 = min((_1685 + 208u), 2147483584u) >> 2u;
                float3 _1700 = asfloat(uint3(heap_ByteAddressBuffer(_1686).Load<uint>(_1690 * 4 + 0), heap_ByteAddressBuffer(_1686).Load<uint>((_1690 + 1u) * 4 + 0), heap_ByteAddressBuffer(_1686).Load<uint>((_1690 + 2u) * 4 + 0)));
                uint _1706 = min((_1685 + 224u), 2147483584u) >> 2u;
                float3 _1716 = asfloat(uint3(heap_ByteAddressBuffer(_1686).Load<uint>(_1706 * 4 + 0), heap_ByteAddressBuffer(_1686).Load<uint>((_1706 + 1u) * 4 + 0), heap_ByteAddressBuffer(_1686).Load<uint>((_1706 + 2u) * 4 + 0)));
                float _1720 = asfloat(_1576 ? _1570 : _1557);
                precise float _1721 = _1720 * ((_1649 == 0.5f) ? 0.0f : sin(_1646));
                precise float _1722 = _1720 * ((_1649 == 0.25f) ? 0.0f : cos(_1646));
                precise float _1723 = _1489 * _1721;
                precise float _1724 = _1489 * _1722;
                precise float _1725 = _1723 * _1723;
                precise float _1726 = _1724 * _1724;
                precise float _1727 = _1726 + _1725;
                precise float _1728 = _1716.x * _1723;
                precise float _1729 = 1.0f - _1727;
                precise float _1730 = _1700.x * _1724;
                precise float _1731 = _1730 + _1728;
                float _1732 = sqrt(_1729);
                precise float _1733 = _1716.y * _1723;
                precise float _1734 = _1716.z * _1723;
                precise float _1735 = _1700.y * _1724;
                precise float _1736 = _1735 + _1733;
                precise float _1737 = _1700.z * _1724;
                precise float _1738 = _1737 + _1734;
                precise float _1739 = (-0.0f) - asfloat(uint3(_920, _920, heap_ByteAddressBuffer(_915).Load<uint>(((min(_914, 2147483584u) >> 2u) + 2u) * 4 + 0))).z;
                precise float _1740 = _1739 * _1732;
                precise float _1741 = _1740 + _1731;
                uint _1742 = asuint(_1741);
                precise float _1743 = (-0.0f) - asfloat(uint3(_920, _920, heap_ByteAddressBuffer(_915).Load<uint>(((min((_914 + 16u), 2147483584u) >> 2u) + 2u) * 4 + 0))).z;
                precise float _1744 = _1732 * _1743;
                precise float _1745 = _1744 + _1736;
                uint _1746 = asuint(_1745);
                precise float _1747 = 255.0f * heap_Texture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((_1596 >> 2u) * 4 + 0))), NULL_SLOT)).Load(int3(uint2(_349, _350), 0u)).w;
                precise float _1750 = (-0.0f) - asfloat(uint3(_920, _920, heap_ByteAddressBuffer(_915).Load<uint>(((min((_914 + 32u), 2147483584u) >> 2u) + 2u) * 4 + 0))).z;
                precise float _1751 = _1750 * _1732;
                precise float _1752 = _1751 + _1738;
                uint _1753 = asuint(_1752);
                uint _1756 = 31u & uint(_1747);
                uint _1816;
                if (0u != _1756)
                {
                    uint _34001;
                    if (1u != _1756)
                    {
                        uint _34000;
                        if (2u != _1756)
                        {
                            uint _33999;
                            if (3u != _1756)
                            {
                                uint _33998;
                                if (4u != _1756)
                                {
                                    uint _33997;
                                    if (5u != _1756)
                                    {
                                        uint _33996;
                                        if (6u != _1756)
                                        {
                                            uint _33995;
                                            if (7u != _1756)
                                            {
                                                uint _33994;
                                                if (8u != _1756)
                                                {
                                                    uint _33993;
                                                    if (9u != _1756)
                                                    {
                                                        uint _33992;
                                                        if (10u != _1756)
                                                        {
                                                            uint _33991;
                                                            if (11u != _1756)
                                                            {
                                                                uint _33990;
                                                                if (12u != _1756)
                                                                {
                                                                    uint _33989;
                                                                    if (28u != _1756)
                                                                    {
                                                                        uint _33988;
                                                                        if (29u != _1756)
                                                                        {
                                                                            uint _33987;
                                                                            if (13u != _1756)
                                                                            {
                                                                                uint _33986;
                                                                                if (14u != _1756)
                                                                                {
                                                                                    uint _33985;
                                                                                    if (15u != _1756)
                                                                                    {
                                                                                        uint _33984;
                                                                                        if (16u != _1756)
                                                                                        {
                                                                                            uint _33983;
                                                                                            if (17u != _1756)
                                                                                            {
                                                                                                uint _33982;
                                                                                                if (18u != _1756)
                                                                                                {
                                                                                                    uint _33981;
                                                                                                    if (19u != _1756)
                                                                                                    {
                                                                                                        uint _33980;
                                                                                                        if (20u != _1756)
                                                                                                        {
                                                                                                            uint _33979;
                                                                                                            if (21u != _1756)
                                                                                                            {
                                                                                                                uint _33978;
                                                                                                                if (22u != _1756)
                                                                                                                {
                                                                                                                    uint _33977;
                                                                                                                    if (23u != _1756)
                                                                                                                    {
                                                                                                                        bool _1795 = 24u != _1756;
                                                                                                                        uint _1796 = _1795 ? 33280u : 32832u;
                                                                                                                        bool _1799 = 25u != _1756;
                                                                                                                        bool _1803 = _1795 && _1799;
                                                                                                                        _33977 = _1803 ? ((_1795 && (_1799 && (26u != _1756))) ? (_1803 ? ((_1795 && (_1799 && (27u == _1756))) ? 135184u : 0u) : _1796) : 135168u) : _1796;
                                                                                                                    }
                                                                                                                    else
                                                                                                                    {
                                                                                                                        _33977 = 576u;
                                                                                                                    }
                                                                                                                    _33978 = _33977;
                                                                                                                }
                                                                                                                else
                                                                                                                {
                                                                                                                    _33978 = 1570u;
                                                                                                                }
                                                                                                                _33979 = _33978;
                                                                                                            }
                                                                                                            else
                                                                                                            {
                                                                                                                _33979 = 1058u;
                                                                                                            }
                                                                                                            _33980 = _33979;
                                                                                                        }
                                                                                                        else
                                                                                                        {
                                                                                                            _33980 = 10u;
                                                                                                        }
                                                                                                        _33981 = _33980;
                                                                                                    }
                                                                                                    else
                                                                                                    {
                                                                                                        _33981 = 44u;
                                                                                                    }
                                                                                                    _33982 = _33981;
                                                                                                }
                                                                                                else
                                                                                                {
                                                                                                    _33982 = 12u;
                                                                                                }
                                                                                                _33983 = _33982;
                                                                                            }
                                                                                            else
                                                                                            {
                                                                                                _33983 = 4097u;
                                                                                            }
                                                                                            _33984 = _33983;
                                                                                        }
                                                                                        else
                                                                                        {
                                                                                            _33984 = 3u;
                                                                                        }
                                                                                        _33985 = _33984;
                                                                                    }
                                                                                    else
                                                                                    {
                                                                                        _33985 = 98305u;
                                                                                    }
                                                                                    _33986 = _33985;
                                                                                }
                                                                                else
                                                                                {
                                                                                    _33986 = 32769u;
                                                                                }
                                                                                _33987 = _33986;
                                                                            }
                                                                            else
                                                                            {
                                                                                _33987 = 5u;
                                                                            }
                                                                            _33988 = _33987;
                                                                        }
                                                                        else
                                                                        {
                                                                            _33988 = 8224u;
                                                                        }
                                                                        _33989 = _33988;
                                                                    }
                                                                    else
                                                                    {
                                                                        _33989 = 262144u;
                                                                    }
                                                                    _33990 = _33989;
                                                                }
                                                                else
                                                                {
                                                                    _33990 = 98304u;
                                                                }
                                                                _33991 = _33990;
                                                            }
                                                            else
                                                            {
                                                                _33991 = 32768u;
                                                            }
                                                            _33992 = _33991;
                                                        }
                                                        else
                                                        {
                                                            _33992 = 16384u;
                                                        }
                                                        _33993 = _33992;
                                                    }
                                                    else
                                                    {
                                                        _33993 = 512u;
                                                    }
                                                    _33994 = _33993;
                                                }
                                                else
                                                {
                                                    _33994 = 4096u;
                                                }
                                                _33995 = _33994;
                                            }
                                            else
                                            {
                                                _33995 = 8u;
                                            }
                                            _33996 = _33995;
                                        }
                                        else
                                        {
                                            _33996 = 128u;
                                        }
                                        _33997 = _33996;
                                    }
                                    else
                                    {
                                        _33997 = 16u;
                                    }
                                    _33998 = _33997;
                                }
                                else
                                {
                                    _33998 = 64u;
                                }
                                _33999 = _33998;
                            }
                            else
                            {
                                _33999 = 2u;
                            }
                            _34000 = _33999;
                        }
                        else
                        {
                            _34000 = 4u;
                        }
                        _34001 = _34000;
                    }
                    else
                    {
                        _34001 = 1u;
                    }
                    _1816 = _34001;
                }
                else
                {
                    _1816 = 0u;
                }
                uint _1834 = asuint(asfloat(table_lists.Load<uint>((_107 >> 2u) * 4 + 0)));
                uint _1835 = min(_1834, NULL_SLOT);
                uint _1844 = asuint(asfloat(view_shifts.Load<uint>((min((min(_1834, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                float _1845 = float(int(_349));
                float _1846 = float(int(_350));
                uint _1852 = min(asuint(asfloat(table_lists.Load<uint>((_1609 >> 2u) * 4 + 0))), NULL_SLOT);
                uint _1855 = 68u + _1844;
                float _1863 = asfloat(heap_ByteAddressBuffer(_1835).Load<uint>((min(((_1855 < _1844) ? 68u : _1855), 2147483584u) >> 2u) * 4 + 0));
                uint _1864 = 72u + _1844;
                uint _1872 = 76u + _1844;
                float _1879 = asfloat(heap_ByteAddressBuffer(_1835).Load<uint>((min(((_1872 < _1844) ? 76u : _1872), 2147483584u) >> 2u) * 4 + 0));
                uint _1880 = 80u + _1844;
                float _1887 = asfloat(heap_ByteAddressBuffer(_1835).Load<uint>((min(((_1880 < _1844) ? 80u : _1880), 2147483584u) >> 2u) * 4 + 0));
                uint _1892 = min((((_205 + 1152u) >> 5u) << 2u), 2147483584u);
                precise float _1901 = _1863 + (-1.0f);
                precise float _1902 = asfloat(heap_ByteAddressBuffer(_1835).Load<uint>((min(((_1864 < _1844) ? 72u : _1864), 2147483584u) >> 2u) * 4 + 0)) + (-1.0f);
                uint _1904 = uint(int(_1902));
                uint _1905 = uint(int(_1901));
                precise float _1906 = 0.5f + _1845;
                uint _1907 = (_1845 == _1901) ? 4294967295u : 1u;
                uint _1910 = (int(_350) < int(0u)) ? _350 : 0u;
                uint _1912 = (int(_350) > int(0u)) ? _350 : 0u;
                uint _1914 = (int(_1912) < int(_1904)) ? _1912 : _1904;
                precise float _1917 = 0.5f + _1846;
                precise float _1918 = _1879 * _1906;
                uint _1919 = _1907 + _349;
                uint _1920 = (_1846 == _1902) ? 4294967295u : 1u;
                float _1921 = float(int(_1907));
                precise float _1922 = _1887 * _1917;
                precise float _1923 = _1918 * 2.0f;
                precise float _1924 = _1923 + (-1.0f);
                uint _1926 = (int(_1919) < int(0u)) ? _1919 : 0u;
                uint _1928 = (int(_1919) > int(0u)) ? _1919 : 0u;
                uint _1930 = (int(_1928) < int(_1905)) ? _1928 : _1905;
                uint _1933 = _1920 + _350;
                uint _1935 = (int(_349) < int(0u)) ? _349 : 0u;
                uint _1937 = (int(_349) > int(0u)) ? _349 : 0u;
                uint _1939 = (int(_1937) < int(_1905)) ? _1937 : _1905;
                float _1942 = float(int(_1920));
                precise float _1943 = _1922 * (-2.0f);
                precise float _1944 = _1943 + 1.0f;
                precise float _1945 = _1921 + _1921;
                uint _1947 = (int(_1933) < int(0u)) ? _1933 : 0u;
                uint _1949 = (int(_1933) > int(0u)) ? _1933 : 0u;
                uint _1951 = (int(_1949) < int(_1904)) ? _1949 : _1904;
                precise float _1957 = 0.0f * _1887;
                precise float _1958 = _1957 + _1944;
                precise float _1959 = _1879 * _1945;
                precise float _1960 = _1959 + _1924;
                float4 _1964 = heap_Texture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((_1892 >> 2u) * 4 + 0))), NULL_SLOT)).Load(int3(uint2(_349, _350), 0u));
                uint _1970 = 8u + _1844;
                float _1977 = asfloat(heap_ByteAddressBuffer(_1835).Load<uint>((min(((_1970 < _1844) ? 8u : _1970), 2147483584u) >> 2u) * 4 + 0));
                uint _1978 = 12u + _1844;
                uint _1986 = 16u + _1844;
                float _1993 = asfloat(heap_ByteAddressBuffer(_1835).Load<uint>((min(((_1986 < _1844) ? 16u : _1986), 2147483584u) >> 2u) * 4 + 0));
                uint _1994 = 20u + _1844;
                float _2001 = asfloat(heap_ByteAddressBuffer(_1835).Load<uint>((min(((_1994 < _1844) ? 20u : _1994), 2147483584u) >> 2u) * 4 + 0));
                uint _2002 = 24u + _1844;
                float _2009 = asfloat(heap_ByteAddressBuffer(_1835).Load<uint>((min(((_2002 < _1844) ? 24u : _2002), 2147483584u) >> 2u) * 4 + 0));
                uint _2010 = 28u + _1844;
                float _2017 = asfloat(heap_ByteAddressBuffer(_1835).Load<uint>((min(((_2010 < _1844) ? 28u : _2010), 2147483584u) >> 2u) * 4 + 0));
                uint _2018 = 32u + _1844;
                float _2025 = asfloat(heap_ByteAddressBuffer(_1835).Load<uint>((min(((_2018 < _1844) ? 32u : _2018), 2147483584u) >> 2u) * 4 + 0));
                uint _2026 = 36u + _1844;
                float _2033 = asfloat(heap_ByteAddressBuffer(_1835).Load<uint>((min(((_2026 < _1844) ? 36u : _2026), 2147483584u) >> 2u) * 4 + 0));
                precise float _2034 = (-0.0f) - _1879;
                precise float _2035 = 0.0f * _2034;
                precise float _2036 = _2035 + _1924;
                precise float _2037 = asfloat(heap_ByteAddressBuffer(_1835).Load<uint>((min(((_1978 < _1844) ? 12u : _1978), 2147483584u) >> 2u) * 4 + 0)) + 1.0f;
                precise float _2038 = _2025 * _1958;
                precise float _2040 = _2037 - asfloat(2147483647u & asuint(heap_Texture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((_1609 >> 2u) * 4 + 0))), NULL_SLOT)).Load(int3(uint2(_349, _350), 0u)).x));
                precise float _2041 = _2017 * _1960;
                precise float _2042 = _2041 + _2038;
                precise float _2043 = 1.0f / _2040;
                precise float _2044 = _2033 + _2042;
                precise float _2045 = _1977 * _2043;
                precise float _2046 = _1038 * _2045;
                precise float _2047 = _2046 + 0.0f;
                precise float _2048 = _1096 * _2045;
                precise float _2049 = _2048 + 0.0f;
                precise float _2050 = _1037 * _2045;
                precise float _2051 = _2050 + 0.0f;
                precise float _2052 = _1942 + _1942;
                precise float _2053 = _2001 * _1958;
                precise float _2054 = _974 * _1958;
                precise float _2055 = (-0.0f) - _2052;
                precise float _2056 = _2055 * _1887;
                precise float _2057 = _2056 + _1944;
                precise float _2058 = _1993 * _1960;
                precise float _2059 = _2058 + _2053;
                precise float _2060 = _966 * _1960;
                precise float _2061 = _2060 + _2054;
                precise float _2062 = _2001 * _2057;
                precise float _2063 = _2025 * _2057;
                precise float _2064 = _974 * _2057;
                precise float _2065 = _982 + _2061;
                precise float _2066 = _2009 + _2059;
                precise float _2067 = _1993 * _2036;
                precise float _2068 = _2067 + _2062;
                precise float _2069 = _2017 * _2036;
                precise float _2070 = _2069 + _2063;
                precise float _2071 = _966 * _2036;
                precise float _2072 = _2071 + _2064;
                precise float _2073 = _2009 + _2068;
                precise float _2074 = _982 + _2072;
                precise float _2076 = _2037 - abs(heap_Texture2D_float4(_1852).Load(int3(uint2((int(_1926) > int(_1930)) ? _1926 : _1930, (int(_1910) > int(_1914)) ? _1910 : _1914), 0u)).x);
                precise float _2078 = _2037 - abs(heap_Texture2D_float4(_1852).Load(int3(uint2((int(_1935) > int(_1939)) ? _1935 : _1939, (int(_1947) > int(_1951)) ? _1947 : _1951), 0u)).x);
                precise float _2079 = 255.0f * _1964.x;
                precise float _2080 = 255.0f * _1964.y;
                precise float _2081 = 1.0f / _2076;
                precise float _2082 = 255.0f * _1964.z;
                precise float _2083 = 1.0f - _1964.w;
                uint _2084 = asuint(_2083);
                precise float _2087 = 1.0f / _2078;
                precise float _2089 = _2033 + _2070;
                uint _2091 = (uint(_2080) << 8u) | uint(_2079);
                precise float _2092 = _1977 * _2081;
                precise float _2095 = _1977 * _2087;
                precise float _2096 = (-0.0f) - _2051;
                precise float _2097 = _2092 * _2065;
                precise float _2098 = _2097 + _2096;
                precise float _2102 = (-0.0f) - _2047;
                precise float _2103 = _2095 * _2073;
                precise float _2104 = _2103 + _2102;
                precise float _2105 = _2092 * _2066;
                precise float _2106 = _2105 + _2102;
                precise float _2107 = (-0.0f) - _2049;
                precise float _2108 = _2092 * _2044;
                precise float _2109 = _2108 + _2107;
                precise float _2110 = _2095 * _2074;
                precise float _2111 = _2110 + _2096;
                precise float _2113 = _2098 * _2104;
                precise float _2114 = _2095 * _2089;
                precise float _2115 = _2114 + _2107;
                precise float _2116 = _2109 * _2111;
                precise float _2117 = (-0.0f) - _2113;
                precise float _2118 = _2106 * _2111;
                precise float _2119 = _2118 + _2117;
                precise float _2121 = 0.00024420025874860584735870361328125f * float(4095u & _2091);
                precise float _2122 = _2106 * _2115;
                precise float _2123 = (-0.0f) - _2116;
                precise float _2124 = _2098 * _2115;
                precise float _2125 = _2124 + _2123;
                precise float _2126 = _2119 * _2119;
                precise float _2127 = 0.00024420025874860584735870361328125f * float((((uint(_2082) << 16u) | _2091) >> 12u) & 4095u);
                precise float _2128 = _2121 * 2.0f;
                precise float _2129 = _2128 + (-1.0f);
                precise float _2130 = (-0.0f) - _2122;
                precise float _2131 = _2109 * _2104;
                precise float _2132 = _2131 + _2130;
                precise float _2134 = _2125 * _2125;
                precise float _2135 = _2134 + _2126;
                precise float _2136 = _2127 * 2.0f;
                precise float _2137 = _2136 + (-1.0f);
                precise float _2139 = 1.0f - abs(_2129);
                precise float _2140 = _2132 * _2132;
                precise float _2141 = _2140 + _2135;
                precise float _2144 = _2139 - abs(_2137);
                float _2146 = rsqrt(_2141);
                precise float _2147 = (-0.0f) - _2144;
                float _2153 = clamp(((asuint(_2147) & 2147483647u) == 0u) ? _2147 : max(_2147, _2147), 0.0f, 1.0f);
                precise float _2154 = (-0.0f) - _2153;
                precise float _2157 = _2146 * _2119;
                precise float _2158 = _2146 * _2125;
                precise float _2159 = _2137 + ((0.0f <= _2137) ? _2154 : _2153);
                precise float _2163 = _2146 * _2132;
                float _2164 = asfloat((_1907 != _1920) ? 3212836864u : 1065353216u);
                precise float _2165 = _2164 * _2157;
                precise float _2167 = _2164 * _2158;
                precise float _2168 = _2164 * _2163;
                precise float _2169 = _2165 * _2165;
                precise float _2170 = _2129 + ((0.0f <= _2129) ? _2154 : _2153);
                precise float _2171 = _2159 * _2159;
                precise float _2172 = _2167 * _2167;
                precise float _2173 = _2172 + _2169;
                precise float _2174 = _2170 * _2170;
                precise float _2175 = _2174 + _2171;
                precise float _2176 = _2168 * _2168;
                precise float _2177 = _2176 + _2173;
                precise float _2178 = _2144 * _2144;
                precise float _2179 = _2178 + _2175;
                float _2180 = rsqrt(_2177);
                float _2181 = rsqrt(_2179);
                precise float _2182 = _2159 * _2181;
                uint _2183 = asuint(_2182);
                precise float _2184 = _2180 * _2165;
                precise float _2185 = _2170 * _2181;
                precise float _2187 = _2144 * _2181;
                uint _2188 = asuint(_2187);
                precise float _2189 = _2180 * _2167;
                uint _2190 = asuint(_2189);
                precise float _2191 = _2180 * _2168;
                uint _2980;
                uint _2981;
                uint _2982;
                uint _2983;
                uint _2984;
                uint _2985;
                uint _2986;
                if (0u == (128u & _1816))
                {
                    uint _2206 = 9216u & _1816;
                    float4 _2208 = heap_Texture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((min((((_205 + 1856u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0))), NULL_SLOT)).Load(int3(uint2(_349, _350), 0u));
                    float _2210 = _2208.x;
                    uint _2211 = asuint(_2210);
                    float _2213 = _2208.z;
                    float _2215 = _2208.w;
                    uint _2216 = asuint(_2215);
                    bool _2217 = 0u == _2206;
                    uint _2398;
                    uint _2399;
                    uint _2400;
                    uint _2401;
                    uint _2402;
                    uint _2403;
                    if (_2217)
                    {
                        uint _2218 = 5u & _1816;
                        uint _33955;
                        uint _33957;
                        uint _33959;
                        uint _33961;
                        uint _33963;
                        uint _33965;
                        if (5u != _2218)
                        {
                            uint _2220 = 32769u & _1816;
                            uint _2222 = 4097u & _1816;
                            bool _2223 = 32769u != _2220;
                            bool _2224 = 3u != (3u & _1816);
                            bool _2225 = 4097u != _2222;
                            uint _33954;
                            uint _33956;
                            uint _33958;
                            uint _33960;
                            uint _33962;
                            uint _33964;
                            if (_2223 ? (_2224 ? (!_2225) : true) : true)
                            {
                                _33954 = _2220;
                                _33956 = _1816;
                                _33958 = 0u;
                                _33960 = _2222;
                                _33962 = _1666;
                                _33964 = 0u;
                            }
                            else
                            {
                                uint _2229 = 12u & _1816;
                                bool _2230 = 12u == _2229;
                                uint _2300;
                                uint _2301;
                                if (_2230)
                                {
                                    uint _2293;
                                    if (1u == (1u & (_1816 >> 5u)))
                                    {
                                        precise float _2234 = 255.0f * _2213;
                                        precise float _2235 = 255.0f * _2215;
                                        bool _2240 = 32767u < ((uint(_2235) << 8u) + uint(_2234));
                                        uint _2267;
                                        if (_2240)
                                        {
                                            uint _2246 = asuint(asfloat(table_lists.Load<uint>((_871 >> 2u) * 4 + 0)));
                                            uint _2247 = min(_2246, NULL_SLOT);
                                            uint _2256 = asuint(asfloat(view_shifts.Load<uint>((min((min(_2246, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                                            uint _2257 = 1504u + _2256;
                                            _2267 = asuint(asfloat(heap_ByteAddressBuffer(_2247).Load<uint>((min(((_2257 < _2256) ? 1504u : _2257), 2147483584u) >> 2u) * 4 + 0)));
                                        }
                                        else
                                        {
                                            _2267 = 0u;
                                        }
                                        uint _33976;
                                        if (_2240)
                                        {
                                            _33976 = _2267;
                                        }
                                        else
                                        {
                                            uint _2272 = asuint(asfloat(table_lists.Load<uint>((_871 >> 2u) * 4 + 0)));
                                            uint _2273 = min(_2272, NULL_SLOT);
                                            uint _2282 = asuint(asfloat(view_shifts.Load<uint>((min((min(_2272, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                                            uint _2283 = 1508u + _2282;
                                            _33976 = asuint(asfloat(heap_ByteAddressBuffer(_2273).Load<uint>((min(((_2283 < _2282) ? 1508u : _2283), 2147483584u) >> 2u) * 4 + 0)));
                                        }
                                        _2293 = _33976;
                                    }
                                    else
                                    {
                                        _2293 = 0u;
                                    }
                                    _2300 = (_2223 && (_2224 && (_2225 && (0.0f < _1665)))) ? (16u | _1816) : _1816;
                                    _2301 = _2293;
                                }
                                else
                                {
                                    _2300 = _2229;
                                    _2301 = 0u;
                                }
                                uint _2388;
                                uint _2389;
                                uint _2390;
                                uint _2391;
                                if (_2230)
                                {
                                    _2388 = _2300;
                                    _2389 = _2222;
                                    _2390 = _1666;
                                    _2391 = _2301;
                                }
                                else
                                {
                                    uint _2302 = 10u & _1816;
                                    bool _2303 = 10u == _2302;
                                    uint _2304 = 16u | _1816;
                                    bool _2306 = 0.0f < _1665;
                                    uint _33966;
                                    uint _33967;
                                    uint _33968;
                                    if (_2303)
                                    {
                                        _33966 = _2303 ? ((_2223 && (_2224 && (_2225 && (_2303 && _2306)))) ? (_2303 ? _2304 : _2302) : _1816) : _2302;
                                        _33967 = _2222;
                                        _33968 = _1666;
                                    }
                                    else
                                    {
                                        uint _2313 = 32832u & _1816;
                                        uint _2382;
                                        uint _2383;
                                        uint _2384;
                                        if (32832u != _2313)
                                        {
                                            uint _2315 = 4096u & _1816;
                                            bool _2316 = 0u == _2315;
                                            uint _2357;
                                            uint _2358;
                                            uint _2359;
                                            if (_2316)
                                            {
                                                uint _2317 = 16u & _1816;
                                                bool _2318 = 0u == _2317;
                                                uint _2333;
                                                uint _2334;
                                                uint _2335;
                                                if (_2318)
                                                {
                                                    uint _2319 = 16897u & _1816;
                                                    bool _2321 = 0u == _2319;
                                                    bool _2328 = _2223 && (_2224 && (_2225 && (_2321 && ((0u != _1816) && _2306))));
                                                    _2333 = _2321 ? (_2328 ? _1666 : 0u) : 0u;
                                                    _2334 = _2321 ? (_2328 ? (_2321 ? _2304 : _1816) : _1816) : _1816;
                                                    _2335 = _2319;
                                                }
                                                else
                                                {
                                                    _2333 = _2317;
                                                    _2334 = _2313;
                                                    _2335 = _2222;
                                                }
                                                uint _33973;
                                                uint _33974;
                                                uint _33975;
                                                if (_2318)
                                                {
                                                    _33973 = _2333;
                                                    _33974 = _2334;
                                                    _33975 = _2335;
                                                }
                                                else
                                                {
                                                    bool _2336 = 27u == _1756;
                                                    precise float _2337 = 255.0f * _1665;
                                                    precise float _2351 = 0.066666670143604278564453125f * asfloat(_2336 ? asuint(float((_2336 ? (((_2336 ? uint(asfloat(_2336 ? asuint(_2337) : _2333)) : _2333) >> 4u) & 15u) : _2333) & 255u)) : _2333);
                                                    _33973 = _2336 ? asuint(_2351) : _1666;
                                                    _33974 = _1816;
                                                    _33975 = _2335;
                                                }
                                                _2357 = _33973;
                                                _2358 = _33974;
                                                _2359 = _33975;
                                            }
                                            else
                                            {
                                                _2357 = _2315;
                                                _2358 = _2313;
                                                _2359 = _2222;
                                            }
                                            uint _33970;
                                            uint _33971;
                                            uint _33972;
                                            if (_2316)
                                            {
                                                _33970 = _2357;
                                                _33971 = _2358;
                                                _33972 = _2359;
                                            }
                                            else
                                            {
                                                bool _2362 = 131088u == (131088u & _1816);
                                                precise float _2363 = 255.0f * _1665;
                                                precise float _2377 = 0.066666670143604278564453125f * asfloat(_2362 ? asuint(float((_2362 ? (((_2362 ? uint(asfloat(_2362 ? asuint(_2363) : 0u)) : 0u) >> 4u) & 15u) : 0u) & 255u)) : 0u);
                                                _33970 = _2362 ? asuint(_2377) : 0u;
                                                _33971 = _1816;
                                                _33972 = _2359;
                                            }
                                            _2382 = _33970;
                                            _2383 = _33971;
                                            _2384 = _33972;
                                        }
                                        else
                                        {
                                            _2382 = 0u;
                                            _2383 = _1816;
                                            _2384 = _2222;
                                        }
                                        _33966 = _2383;
                                        _33967 = _2384;
                                        _33968 = _2382;
                                    }
                                    _2388 = _33966;
                                    _2389 = _33967;
                                    _2390 = _33968;
                                    _2391 = 0u;
                                }
                                _33954 = _2388;
                                _33956 = _2388;
                                _33958 = _2390;
                                _33960 = _2389;
                                _33962 = _2390;
                                _33964 = _2391;
                            }
                            _33955 = _33954;
                            _33957 = _33956;
                            _33959 = _33958;
                            _33961 = _33960;
                            _33963 = _33962;
                            _33965 = _33964;
                        }
                        else
                        {
                            _33955 = _2218;
                            _33957 = _1816;
                            _33959 = 0u;
                            _33961 = _1664;
                            _33963 = _1666;
                            _33965 = 0u;
                        }
                        _2398 = _33955;
                        _2399 = _33957;
                        _2400 = _33959;
                        _2401 = _33961;
                        _2402 = _33963;
                        _2403 = _33965;
                    }
                    else
                    {
                        _2398 = asuint(_2185);
                        _2399 = _1816;
                        _2400 = asuint(_1659.y);
                        _2401 = _1664;
                        _2402 = _1666;
                        _2403 = _2206;
                    }
                    uint _33905;
                    uint _33907;
                    uint _33909;
                    uint _33911;
                    uint _33913;
                    uint _33915;
                    uint _33917;
                    if (_2217)
                    {
                        _33905 = _2399;
                        _33907 = _2211;
                        _33909 = _2400;
                        _33911 = _2403;
                        _33913 = _1113;
                        _33915 = _1111;
                        _33917 = _1109;
                    }
                    else
                    {
                        precise float _2417 = _1863 * _382;
                        precise float _2418 = _2417 + _383;
                        uint _2419 = uint(_2418);
                        uint _2427 = (1u << (_2419 & 31u)) & asuint(heap_Buffer_float4(min(asuint(asfloat(table_lists.Load<uint>((min((((_205 + 160u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0))), NULL_SLOT)).Load(min((_2419 >> 5u), 134217727u)).x);
                        uint _2428 = 8192u & _2399;
                        bool _2430 = 0u != _2427;
                        bool _2431 = 0u == _2428;
                        uint _2865;
                        uint _2866;
                        uint _2867;
                        uint _2868;
                        uint _2869;
                        uint _2870;
                        uint _2871;
                        uint _2872;
                        uint _2873;
                        uint _2874;
                        uint _2875;
                        uint _2876;
                        if (_2431)
                        {
                            uint _33930;
                            uint _33931;
                            uint _33933;
                            uint _33934;
                            uint _33935;
                            uint _33936;
                            uint _33937;
                            uint _33938;
                            uint _33939;
                            uint _33940;
                            uint _33941;
                            if (1u == (1u & (_2399 >> 10u)))
                            {
                                uint _2439 = asuint(asfloat(table_lists.Load<uint>((_871 >> 2u) * 4 + 0)));
                                uint _2440 = min(_2439, NULL_SLOT);
                                uint _2449 = asuint(asfloat(view_shifts.Load<uint>((min((min(_2439, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                                precise float _2450 = 255.0f * _2208.y;
                                precise float _2451 = 255.0f * _2210;
                                precise float _2452 = 255.0f * _955;
                                uint _2453 = uint(_2450);
                                uint _2461 = ((_2453 << 8u) & 1792u) | uint(_2451);
                                uint _2464 = 1500u + _2449;
                                uint _2474 = (0u == (8u & _2453)) ? asuint(_2213) : 0u;
                                bool _2475 = 2047u != _2461;
                                uint _2675;
                                uint _2676;
                                uint _2677;
                                uint _2678;
                                uint _2679;
                                uint _2680;
                                uint _2681;
                                uint _2682;
                                uint _2683;
                                uint _2684;
                                uint _2685;
                                uint _2686;
                                if (_2475)
                                {
                                    uint _2485 = asuint(asfloat(table_lists.Load<uint>((min((((_205 + 480u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                                    uint _2486 = min(_2485, NULL_SLOT);
                                    uint _2495 = asuint(asfloat(view_shifts.Load<uint>((min((min(_2485, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                                    uint _2496 = _2461 * 32u;
                                    uint _2497 = _2496 + _2495;
                                    uint _2501 = min(((_2497 < _2495) ? _2496 : _2497), 2147483584u) >> 2u;
                                    float3 _2511 = asfloat(uint3(heap_ByteAddressBuffer(_2486).Load<uint>(_2501 * 4 + 0), heap_ByteAddressBuffer(_2486).Load<uint>((_2501 + 1u) * 4 + 0), heap_ByteAddressBuffer(_2486).Load<uint>((_2501 + 2u) * 4 + 0)));
                                    float _2512 = _2511.x;
                                    float _2513 = _2511.y;
                                    float _2514 = _2511.z;
                                    uint _2515 = _2496 + 12u;
                                    uint _2516 = _2515 + _2495;
                                    uint _2520 = min(((_2516 < _2495) ? _2515 : _2516), 2147483584u) >> 2u;
                                    float3 _2530 = asfloat(uint3(heap_ByteAddressBuffer(_2486).Load<uint>(_2520 * 4 + 0), heap_ByteAddressBuffer(_2486).Load<uint>((_2520 + 1u) * 4 + 0), heap_ByteAddressBuffer(_2486).Load<uint>((_2520 + 2u) * 4 + 0)));
                                    float _2531 = _2530.x;
                                    uint _2532 = asuint(_2531);
                                    float _2533 = _2530.y;
                                    uint _2534 = asuint(_2533);
                                    float _2535 = _2530.z;
                                    uint _2536 = asuint(_2535);
                                    precise float _2537 = _2513 * _2533;
                                    precise float _2538 = _2512 * _2531;
                                    precise float _2539 = _2538 + _2537;
                                    precise float _2540 = _2514 * _2535;
                                    precise float _2541 = _2540 + _2539;
                                    precise float _2542 = (-0.0f) - _2533;
                                    precise float _2543 = _2542 * _2541;
                                    precise float _2544 = _2543 + _2513;
                                    precise float _2545 = (-0.0f) - _2531;
                                    precise float _2546 = _2545 * _2541;
                                    precise float _2547 = _2546 + _2512;
                                    precise float _2548 = (-0.0f) - _2535;
                                    precise float _2549 = _2548 * _2541;
                                    precise float _2550 = _2549 + _2514;
                                    precise float _2551 = _2544 * _2544;
                                    precise float _2552 = _2547 * _2547;
                                    precise float _2553 = _2552 + _2551;
                                    precise float _2554 = _2550 * _2550;
                                    precise float _2555 = _2554 + _2553;
                                    float _2556 = rsqrt(_2555);
                                    precise float _2557 = _2544 * _2556;
                                    uint _2558 = asuint(_2557);
                                    precise float _2559 = _2550 * _2556;
                                    uint _2560 = asuint(_2559);
                                    precise float _2561 = _2512 * _2535;
                                    precise float _2562 = _2547 * _2556;
                                    uint _2563 = asuint(_2562);
                                    precise float _2564 = _2514 * _2533;
                                    precise float _2565 = (-0.0f) - _2561;
                                    precise float _2566 = _2514 * _2531;
                                    precise float _2567 = _2566 + _2565;
                                    precise float _2568 = (-0.0f) - _2564;
                                    precise float _2569 = _2513 * _2535;
                                    precise float _2570 = _2569 + _2568;
                                    precise float _2571 = _2513 * _2531;
                                    precise float _2572 = _2567 * _2567;
                                    precise float _2573 = (-0.0f) - _2571;
                                    precise float _2574 = _2512 * _2533;
                                    precise float _2575 = _2574 + _2573;
                                    precise float _2576 = _2570 * _2570;
                                    precise float _2577 = _2576 + _2572;
                                    precise float _2578 = _2575 * _2575;
                                    precise float _2579 = _2578 + _2577;
                                    float _2580 = rsqrt(_2579);
                                    precise float _2581 = _2580 * _2570;
                                    uint _2582 = asuint(_2581);
                                    precise float _2583 = _2580 * _2567;
                                    uint _2584 = asuint(_2583);
                                    precise float _2585 = _2580 * _2575;
                                    uint _2586 = asuint(_2585);
                                    uint _33942;
                                    uint _33943;
                                    uint _33944;
                                    uint _33945;
                                    uint _33946;
                                    uint _33947;
                                    uint _33948;
                                    uint _33949;
                                    uint _33950;
                                    uint _33951;
                                    uint _33952;
                                    uint _33953;
                                    if (1.0f > _2213)
                                    {
                                        precise float _2588 = 1.0f - _2213;
                                        uint _2598 = asuint(asfloat(table_lists.Load<uint>((min((((_205 + 2112u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                                        bool _2600 = (_2598 >> 31u) != 0u;
                                        uint _2604 = min((_2600 ? HEAP_VIEW_SLOT : _2598), NULL_SLOT);
                                        uint _2608 = min(((_2600 ? (_2598 << 4u) : 0u) + 48u), 2147483584u) >> 2u;
                                        float4 _2616 = asfloat(uint4(_920, _920, heap_ByteAddressBuffer(_2604).Load<uint>((_2608 + 2u) * 4 + 0), heap_ByteAddressBuffer(_2604).Load<uint>((_2608 + 3u) * 4 + 0)));
                                        float _2617 = _2616.z;
                                        float _2618 = _2616.w;
                                        precise float _2633 = _2618 * asfloat(_2400);
                                        precise float _2635 = _2618 * asfloat(_2401);
                                        float4 _2638 = heap_Texture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((min((((_205 + 704u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0))), NULL_SLOT)).SampleLevel(_63, float2(_2633, _2635), 0.0f);
                                        precise float _2642 = _2638.y * 2.0f;
                                        precise float _2643 = _2642 + (-1.0f);
                                        precise float _2644 = _2638.x * 2.0f;
                                        precise float _2645 = _2644 + (-1.0f);
                                        precise float _2646 = _2617 * _2643;
                                        precise float _2647 = _2617 * _2645;
                                        precise float _2648 = _2583 * _2646;
                                        precise float _2649 = _2581 * _2646;
                                        precise float _2650 = _2585 * _2646;
                                        precise float _2651 = _2557 * _2647;
                                        precise float _2652 = _2651 + _2648;
                                        precise float _2653 = _2562 * _2647;
                                        precise float _2654 = _2653 + _2649;
                                        precise float _2655 = _2559 * _2647;
                                        precise float _2656 = _2655 + _2650;
                                        precise float _2657 = _2588 * _2652;
                                        precise float _2658 = _2657 + _1110;
                                        precise float _2659 = _2588 * _2654;
                                        precise float _2660 = _2659 + _1112;
                                        precise float _2661 = _2588 * _2656;
                                        precise float _2662 = _2661 + _1108;
                                        precise float _2663 = _2658 * _2658;
                                        precise float _2664 = _2660 * _2660;
                                        precise float _2665 = _2664 + _2663;
                                        precise float _2666 = _2662 * _2662;
                                        precise float _2667 = _2666 + _2665;
                                        float _2668 = rsqrt(_2667);
                                        precise float _2669 = _2668 * _2658;
                                        precise float _2671 = _2668 * _2660;
                                        precise float _2673 = _2668 * _2662;
                                        _33942 = _2563;
                                        _33943 = _2560;
                                        _33944 = _2532;
                                        _33945 = _2534;
                                        _33946 = _2536;
                                        _33947 = asuint(_2671);
                                        _33948 = asuint(_2669);
                                        _33949 = asuint(_2673);
                                        _33950 = _2558;
                                        _33951 = _2582;
                                        _33952 = _2586;
                                        _33953 = _2584;
                                    }
                                    else
                                    {
                                        _33942 = _2563;
                                        _33943 = _2560;
                                        _33944 = _2532;
                                        _33945 = _2534;
                                        _33946 = _2536;
                                        _33947 = _1113;
                                        _33948 = _1111;
                                        _33949 = _1109;
                                        _33950 = _2558;
                                        _33951 = _2582;
                                        _33952 = _2586;
                                        _33953 = _2584;
                                    }
                                    _2675 = _33942;
                                    _2676 = _33943;
                                    _2677 = _33944;
                                    _2678 = _33945;
                                    _2679 = _33946;
                                    _2680 = _33947;
                                    _2681 = _33948;
                                    _2682 = _33949;
                                    _2683 = _33950;
                                    _2684 = _33951;
                                    _2685 = _33952;
                                    _2686 = _33953;
                                }
                                else
                                {
                                    _2675 = 1065353216u;
                                    _2676 = 0u;
                                    _2677 = 0u;
                                    _2678 = 0u;
                                    _2679 = 1065353216u;
                                    _2680 = _1113;
                                    _2681 = _1111;
                                    _2682 = _1109;
                                    _2683 = 0u;
                                    _2684 = 0u;
                                    _2685 = 0u;
                                    _2686 = 1065353216u;
                                }
                                float _2687 = asfloat(_2681);
                                precise float _2688 = _2182 - _2687;
                                float _2690 = asfloat(_2680);
                                precise float _2691 = asfloat(_2398) - _2690;
                                float _2692 = asfloat(_2682);
                                precise float _2693 = _2187 - _2692;
                                float _2694 = asfloat(_2474);
                                precise float _2697 = _2083 * _2688;
                                precise float _2698 = _2697 + _2687;
                                precise float _2699 = _2083 * _2691;
                                precise float _2700 = _2699 + _2690;
                                precise float _2701 = _2083 * _2693;
                                precise float _2702 = _2701 + _2692;
                                precise float _2703 = _2698 * _2698;
                                precise float _2704 = _2700 * _2700;
                                precise float _2705 = _2704 + _2703;
                                precise float _2706 = _2702 * _2702;
                                precise float _2707 = _2706 + _2705;
                                float _2708 = rsqrt(_2707);
                                precise float _2709 = _2700 * _2708;
                                precise float _2711 = _2698 * _2708;
                                precise float _2713 = _2702 * _2708;
                                uint _2849;
                                uint _2850;
                                uint _2851;
                                uint _2852;
                                uint _2853;
                                if ((0.01960784383118152618408203125f < _2694) ? (!_2475) : true)
                                {
                                    _2849 = _2474;
                                    _2850 = 1u | _2399;
                                    _2851 = _1113;
                                    _2852 = _1111;
                                    _2853 = _1109;
                                }
                                else
                                {
                                    precise float _2719 = asfloat(_2401) * 2.0f;
                                    precise float _2720 = _2719 + (-1.0f);
                                    precise float _2722 = asfloat(_2400) * 2.0f;
                                    precise float _2723 = _2722 + (-1.0f);
                                    precise float _2725 = _2720 * asfloat(_2686);
                                    precise float _2726 = _2720 * _2720;
                                    precise float _2728 = _2720 * asfloat(_2684);
                                    precise float _2730 = _2720 * asfloat(_2685);
                                    precise float _2732 = _2723 * asfloat(_2683);
                                    precise float _2733 = _2732 + _2725;
                                    precise float _2734 = _2723 * _2723;
                                    precise float _2735 = _2734 + _2726;
                                    precise float _2737 = _2723 * asfloat(_2675);
                                    precise float _2738 = _2737 + _2728;
                                    precise float _2740 = _2723 * asfloat(_2676);
                                    precise float _2741 = _2740 + _2730;
                                    precise float _2742 = _2733 * _2733;
                                    uint _2752 = asuint(asfloat(table_lists.Load<uint>((min((((_205 + 2112u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                                    bool _2754 = (_2752 >> 31u) != 0u;
                                    uint _2758 = min((_2754 ? HEAP_VIEW_SLOT : _2752), NULL_SLOT);
                                    uint _2762 = min(((_2754 ? (_2752 << 4u) : 0u) + 80u), 2147483584u) >> 2u;
                                    float3 _2772 = asfloat(uint3(heap_ByteAddressBuffer(_2758).Load<uint>(_2762 * 4 + 0), heap_ByteAddressBuffer(_2758).Load<uint>((_2762 + 1u) * 4 + 0), heap_ByteAddressBuffer(_2758).Load<uint>((_2762 + 2u) * 4 + 0)));
                                    float _2774 = _2772.y;
                                    precise float _2776 = _2738 * _2738;
                                    precise float _2777 = _2776 + _2742;
                                    precise float _2778 = _2741 * _2741;
                                    precise float _2779 = _2778 + _2777;
                                    precise float _2780 = sqrt(_2735) * _2772.x;
                                    precise float _2784 = (-0.0f) - rsqrt(_2779);
                                    float _2785 = asfloat(_2678);
                                    precise float _2786 = (-0.0f) - _2785;
                                    precise float _2787 = _2733 * _2784;
                                    precise float _2788 = _2787 + _2786;
                                    float _2789 = asfloat(_2677);
                                    precise float _2790 = (-0.0f) - _2789;
                                    precise float _2791 = _2738 * _2784;
                                    precise float _2792 = _2791 + _2790;
                                    float _2793 = asfloat(_2679);
                                    precise float _2794 = (-0.0f) - _2793;
                                    precise float _2795 = _2741 * _2784;
                                    precise float _2796 = _2795 + _2794;
                                    precise float _2797 = _2772.z * log2(clamp(_2780, 0.0f, 1.0f));
                                    precise float _2798 = _2774 * _2788;
                                    precise float _2799 = _2798 + _2785;
                                    precise float _2800 = _2774 * _2792;
                                    precise float _2801 = _2800 + _2789;
                                    precise float _2802 = _2774 * _2796;
                                    precise float _2803 = _2802 + _2793;
                                    float _2804 = exp2(_2797);
                                    precise float _2805 = _2785 - _2799;
                                    precise float _2806 = _2789 - _2801;
                                    precise float _2807 = _2805 * _2804;
                                    precise float _2808 = _2807 + _2799;
                                    precise float _2809 = _2793 - _2803;
                                    precise float _2810 = _2806 * _2804;
                                    precise float _2811 = _2810 + _2801;
                                    precise float _2812 = _2808 * _2808;
                                    precise float _2813 = _2809 * _2804;
                                    precise float _2814 = _2813 + _2803;
                                    precise float _2815 = _2811 * _2811;
                                    precise float _2816 = _2815 + _2812;
                                    precise float _2817 = _2814 * _2814;
                                    precise float _2818 = _2817 + _2816;
                                    float _2819 = rsqrt(_2818);
                                    precise float _2820 = (-0.0f) - _1110;
                                    precise float _2821 = _2808 * _2819;
                                    precise float _2822 = _2821 + _2820;
                                    precise float _2823 = (-0.0f) - _1112;
                                    precise float _2824 = _2811 * _2819;
                                    precise float _2825 = _2824 + _2823;
                                    precise float _2826 = _2814 * _2819;
                                    precise float _2827 = _2826 + _1129;
                                    precise float _2828 = _2694 * _2822;
                                    precise float _2829 = _2828 + _1110;
                                    precise float _2830 = _2694 * _2825;
                                    precise float _2831 = _2830 + _1112;
                                    precise float _2832 = _2694 * _2827;
                                    precise float _2833 = _2832 + _1108;
                                    precise float _2834 = _2829 * _2829;
                                    precise float _2835 = _2831 * _2831;
                                    precise float _2836 = _2835 + _2834;
                                    precise float _2837 = _2833 * _2833;
                                    precise float _2838 = _2837 + _2836;
                                    float _2839 = rsqrt(_2838);
                                    precise float _2843 = _2839 * _2831;
                                    precise float _2845 = _2839 * _2829;
                                    precise float _2847 = _2839 * _2833;
                                    _2849 = asuint(_2839);
                                    _2850 = 2053u | _2399;
                                    _2851 = asuint(_2843);
                                    _2852 = asuint(_2845);
                                    _2853 = asuint(_2847);
                                }
                                _33930 = asuint(_2709);
                                _33931 = _2850;
                                _33933 = _2849;
                                _33934 = (uint(_2452) >> 6u) & 1u;
                                _33935 = _2084;
                                _33936 = asuint(asfloat(heap_ByteAddressBuffer(_2440).Load<uint>((min(((_2464 < _2449) ? 1500u : _2464), 2147483584u) >> 2u) * 4 + 0)));
                                _33937 = asuint(_2711);
                                _33938 = asuint(_2713);
                                _33939 = _2851;
                                _33940 = _2852;
                                _33941 = _2853;
                            }
                            else
                            {
                                _33930 = _2398;
                                _33931 = _2399;
                                _33933 = _956;
                                _33934 = 0u;
                                _33935 = 0u;
                                _33936 = 0u;
                                _33937 = _2183;
                                _33938 = _2188;
                                _33939 = _1113;
                                _33940 = _1111;
                                _33941 = _1109;
                            }
                            _2865 = _33930;
                            _2866 = _33931;
                            _2867 = 0u;
                            _2868 = _33933;
                            _2869 = _33934;
                            _2870 = _33935;
                            _2871 = _33936;
                            _2872 = _33937;
                            _2873 = _33938;
                            _2874 = _33939;
                            _2875 = _33940;
                            _2876 = _33941;
                        }
                        else
                        {
                            _2865 = _2398;
                            _2866 = _2399;
                            _2867 = _2400;
                            _2868 = _956;
                            _2869 = _2428;
                            _2870 = _2402;
                            _2871 = _2403;
                            _2872 = _2183;
                            _2873 = _2188;
                            _2874 = _1113;
                            _2875 = _1111;
                            _2876 = _1109;
                        }
                        uint _2926;
                        uint _2927;
                        uint _2928;
                        uint _2929;
                        uint _2930;
                        uint _2931;
                        uint _2932;
                        uint _2933;
                        uint _2934;
                        uint _2935;
                        uint _2936;
                        uint _2937;
                        if (_2431)
                        {
                            _2926 = _2865;
                            _2927 = _2866;
                            _2928 = _2867;
                            _2929 = _2211;
                            _2930 = _2869;
                            _2931 = _2870;
                            _2932 = _2871;
                            _2933 = _2872;
                            _2934 = _2873;
                            _2935 = _2874;
                            _2936 = _2875;
                            _2937 = _2876;
                        }
                        else
                        {
                            precise float _2877 = 255.0f * _2210;
                            uint _2878 = 16u | _2866;
                            uint _2879 = uint(_2877);
                            uint _2881 = 127u & _2879;
                            uint _2883 = (_2879 & 128u) | _2427;
                            bool _2884 = 0u != _2883;
                            precise float _2886 = 255.0f * asfloat(_2868);
                            uint _2894 = _2884 ? (((_2884 ? uint(asfloat(_2884 ? asuint(_2886) : _2883)) : _2883) >> 6u) & 1u) : 0u;
                            uint _33918;
                            uint _33919;
                            uint _33920;
                            uint _33921;
                            uint _33922;
                            uint _33923;
                            uint _33924;
                            uint _33925;
                            uint _33926;
                            uint _33927;
                            uint _33928;
                            uint _33929;
                            if (_2430)
                            {
                                precise float _2896 = asfloat(_2872) - _1110;
                                precise float _2898 = asfloat(_2865) - _1112;
                                precise float _2900 = asfloat(_2873) - _1108;
                                float _2901 = asfloat(_2430 ? _2084 : 0u);
                                precise float _2902 = _2896 * _2901;
                                precise float _2903 = _2902 + _1110;
                                precise float _2904 = _2898 * _2901;
                                precise float _2905 = _2904 + _1112;
                                precise float _2906 = _2900 * _2901;
                                precise float _2907 = _2906 + _1108;
                                precise float _2908 = _2903 * _2903;
                                precise float _2909 = _2905 * _2905;
                                precise float _2910 = _2909 + _2908;
                                precise float _2911 = _2907 * _2907;
                                precise float _2912 = _2911 + _2910;
                                float _2914 = rsqrt(_2912);
                                precise float _2915 = _2905 * _2914;
                                precise float _2917 = _2903 * _2914;
                                precise float _2919 = _2907 * _2914;
                                _33918 = asuint(_2915);
                                _33919 = _2878;
                                _33920 = _2216;
                                _33921 = asuint(_2912);
                                _33922 = _2894;
                                _33923 = _2084;
                                _33924 = _2881;
                                _33925 = asuint(_2917);
                                _33926 = asuint(_2919);
                                _33927 = _1113;
                                _33928 = _1111;
                                _33929 = _1109;
                            }
                            else
                            {
                                _33918 = _2865;
                                _33919 = _2878;
                                _33920 = _2216;
                                _33921 = _2211;
                                _33922 = _2894;
                                _33923 = 0u;
                                _33924 = _2881;
                                _33925 = _2872;
                                _33926 = _2873;
                                _33927 = _1113;
                                _33928 = _1111;
                                _33929 = _1109;
                            }
                            _2926 = _33918;
                            _2927 = _33919;
                            _2928 = _33920;
                            _2929 = _33921;
                            _2930 = _33922;
                            _2931 = _33923;
                            _2932 = _33924;
                            _2933 = _33925;
                            _2934 = _33926;
                            _2935 = _33927;
                            _2936 = _33928;
                            _2937 = _33929;
                        }
                        uint _33904;
                        uint _33906;
                        uint _33908;
                        uint _33910;
                        uint _33912;
                        uint _33914;
                        uint _33916;
                        if ((0u != _2930) ? (!(0u != ((_2927 & 1024u) | _2427))) : true)
                        {
                            _33904 = _2927;
                            _33906 = _2929;
                            _33908 = _2928;
                            _33910 = _2932;
                            _33912 = _2935;
                            _33914 = _2936;
                            _33916 = _2937;
                        }
                        else
                        {
                            float _2946 = asfloat(_2936);
                            precise float _2947 = asfloat(_2933) - _2946;
                            float _2949 = asfloat(_2935);
                            precise float _2950 = asfloat(_2926) - _2949;
                            float _2952 = asfloat(_2937);
                            precise float _2953 = asfloat(_2934) - _2952;
                            float _2954 = asfloat(_2931);
                            precise float _2955 = _2947 * _2954;
                            precise float _2956 = _2955 + _2946;
                            precise float _2957 = _2950 * _2954;
                            precise float _2958 = _2957 + _2949;
                            precise float _2959 = _2953 * _2954;
                            precise float _2960 = _2959 + _2952;
                            precise float _2961 = _2956 * _2956;
                            precise float _2962 = _2958 * _2958;
                            precise float _2963 = _2962 + _2961;
                            precise float _2964 = _2960 * _2960;
                            precise float _2965 = _2964 + _2963;
                            float _2966 = rsqrt(_2965);
                            precise float _2967 = _2958 * _2966;
                            precise float _2969 = _2956 * _2966;
                            precise float _2971 = _2960 * _2966;
                            _33904 = _2927;
                            _33906 = _2929;
                            _33908 = _2928;
                            _33910 = _2932;
                            _33912 = asuint(_2967);
                            _33914 = asuint(_2969);
                            _33916 = asuint(_2971);
                        }
                        _33905 = _33904;
                        _33907 = _33906;
                        _33909 = _33908;
                        _33911 = _33910;
                        _33913 = _33912;
                        _33915 = _33914;
                        _33917 = _33916;
                    }
                    _2980 = _33905;
                    _2981 = _33907;
                    _2982 = _33909;
                    _2983 = _33911;
                    _2984 = _33913;
                    _2985 = _33915;
                    _2986 = _33917;
                }
                else
                {
                    _2980 = _1816;
                    _2981 = asuint(_2144);
                    _2982 = _1666;
                    _2983 = 0u;
                    _2984 = _1113;
                    _2985 = _1111;
                    _2986 = _1109;
                }
                precise float _2987 = _1426.x - _1428;
                precise float _2988 = _1433 * _2987;
                precise float _2989 = _2988 + _1428;
                uint _3022;
                if (_1446)
                {
                    uint _2995 = asuint(asfloat(table_lists.Load<uint>((_396 >> 2u) * 4 + 0)));
                    bool _2997 = (_2995 >> 31u) != 0u;
                    uint _3001 = min((_2997 ? HEAP_VIEW_SLOT : _2995), NULL_SLOT);
                    uint _3005 = min(((_2997 ? (_2995 << 4u) : 0u) + 192u), 2147483584u) >> 2u;
                    float2 _3012 = asfloat(uint2(heap_ByteAddressBuffer(_3001).Load<uint>(_3005 * 4 + 0), heap_ByteAddressBuffer(_3001).Load<uint>((_3005 + 1u) * 4 + 0)));
                    float _3014 = _3012.y;
                    precise float _3015 = _3012.x - _3014;
                    precise float _3016 = _1433 * _3015;
                    precise float _3017 = _3016 + _3014;
                    precise float _3018 = _3017 - _2989;
                    precise float _3019 = _1445 * _3018;
                    precise float _3020 = _3019 + _2989;
                    _3022 = asuint(_3020);
                }
                else
                {
                    _3022 = asuint(_2989);
                }
                precise float _3023 = _1745 * _1110;
                float _3024 = asfloat(_2982);
                precise float _3026 = _1741 * _1112;
                precise float _3027 = _3026 + _3023;
                precise float _3028 = _1752 * _1108;
                precise float _3029 = _3028 + _3027;
                uint _7912;
                uint _7913;
                uint _7914;
                uint _7915;
                uint _7916;
                uint _7917;
                uint _7918;
                bool _32921;
                bool _34005;
                if (countbits(WaveActiveBallot((0.0f == _3024) ? (!(0.0f >= _3029)) : true).x) != 0u)
                {
                    precise float _3046 = _2184 * asfloat(_2985);
                    bool _3049 = 0.0f < _3024;
                    precise float _3051 = _2189 * asfloat(_2984);
                    precise float _3052 = _3051 + _3046;
                    precise float _3054 = 0.5f * _1039;
                    precise float _3056 = _2191 * asfloat(_2986);
                    precise float _3057 = _3056 + _3052;
                    precise float _3058 = 0.004999999888241291046142578125f * _3054;
                    precise float _3060 = _3058 + 0.0f;
                    precise float _3062 = _3057 * _3057;
                    uint _3066 = asuint(heap_Texture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((_270 >> 2u) * 4 + 0))), NULL_SLOT)).Load(int3(uint2(_349, _350), 0u)).y);
                    precise float _3067 = (-0.0f) - _3062;
                    precise float _3068 = _3067 * _3062;
                    precise float _3069 = _3068 + 1.0f;
                    uint _3075 = asuint(asfloat(table_lists.Load<uint>((_1675 >> 2u) * 4 + 0)));
                    bool _3077 = (_3075 >> 31u) != 0u;
                    uint _3081 = min((_3077 ? HEAP_VIEW_SLOT : _3075), NULL_SLOT);
                    uint _3085 = min(((_3077 ? (_3075 << 4u) : 0u) + 256u), 2147483584u) >> 2u;
                    float2 _3092 = asfloat(uint2(heap_ByteAddressBuffer(_3081).Load<uint>(_3085 * 4 + 0), heap_ByteAddressBuffer(_3081).Load<uint>((_3085 + 1u) * 4 + 0)));
                    float _3093 = _3092.x;
                    uint _3095 = 7u & _3066;
                    bool _3097 = 5u != _3095;
                    bool _3103 = 1u == (3u & _3066);
                    float _3104 = asfloat((_3049 && ((0u == (3104u & _2980)) && _3097)) ? 1000593162u : 981668463u);
                    precise float _3105 = _1554 * _3104;
                    precise float _3106 = _3105 + _3104;
                    uint _3107 = _3103 ? 0u : asuint(_3060);
                    precise float _3108 = clamp(_3069, 0.0f, 1.0f) * _3106;
                    uint _3109 = asuint(_3108);
                    float _3117 = (((_3109 | _3107) & 2147483647u) == 0u) ? asfloat(_3109 & _3107) : max(_3108, asfloat(_3107));
                    precise float _3118 = _1112 * _3117;
                    precise float _3119 = _3118 + _1041;
                    uint _3120 = asuint(_3119);
                    precise float _3121 = _1110 * _3117;
                    precise float _3122 = _3121 + _1102;
                    uint _3123 = asuint(_3122);
                    precise float _3124 = _1108 * _3117;
                    precise float _3125 = _3124 + _1107;
                    uint _3126 = asuint(_3125);
                    uint _3127 = _1446 ? 16u : 32u;
                    uint _3244;
                    if (_3093 <= _1039)
                    {
                        uint _3133 = asuint(asfloat(table_lists.Load<uint>((_871 >> 2u) * 4 + 0)));
                        uint _3134 = min(_3133, NULL_SLOT);
                        uint _3143 = asuint(asfloat(view_shifts.Load<uint>((min((min(_3133, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                        uint _3144 = 1532u + _3143;
                        uint _3154 = 1536u + _3143;
                        uint _3164 = 1520u + _3143;
                        precise float _3178 = 0.3333333432674407958984375f * float(asuint(asfloat(heap_ByteAddressBuffer(_3134).Load<uint>((min(((_3154 < _3143) ? 1536u : _3154), 2147483584u) >> 2u) * 4 + 0))) + _350);
                        precise float _3180 = 0.3333333432674407958984375f * float(asuint(asfloat(heap_ByteAddressBuffer(_3134).Load<uint>((min(((_3144 < _3143) ? 1532u : _3144), 2147483584u) >> 2u) * 4 + 0))) + _349);
                        float _3181 = frac(_3178);
                        float _3183 = (_3181 >= 1.0f) ? 0.999999940395355224609375f : _3181;
                        precise float _3185 = (-0.0f) - _3178;
                        precise float _3187 = (-0.0f) - _3183;
                        float _3189 = frac(_3180);
                        float _3191 = (_3189 >= 1.0f) ? 0.999999940395355224609375f : _3189;
                        precise float _3192 = (-0.0f) - _3180;
                        precise float _3194 = 3.0f * ((_3178 >= _3185) ? _3183 : _3187);
                        precise float _3196 = (-0.0f) - _3191;
                        precise float _3198 = 3.0f * _3194;
                        precise float _3199 = 3.0f * ((_3180 >= _3192) ? _3191 : _3196);
                        precise float _3200 = _3199 + _3198;
                        uint _3202 = asuint(asfloat(heap_ByteAddressBuffer(_3134).Load<uint>((min(((_3164 < _3143) ? 1520u : _3164), 2147483584u) >> 2u) * 4 + 0))) + uint(int(_3200));
                        uint _3210 = uint((954437177ull * uint64_t(_3202)) >> 32ull) >> 1u;
                        uint _3213 = _3202 - ((_3210 << 3u) + _3210);
                        bool _3214 = 0u != _3213;
                        precise float _3231 = 0.100000001490116119384765625f * asfloat(_3214 ? asuint(float((_3214 ? ((407331666u >> ((_3214 ? (28u & (_3214 ? ((_3213 << 2u) + 28u) : 1063675494u)) : 1063675494u) & 31u)) & 15u) : 1063675494u) & 255u)) : 1063675494u);
                        precise float _3235 = _3092.y - _3093;
                        precise float _3236 = _1039 - _3093;
                        precise float _3237 = 1.0f / _3235;
                        precise float _3238 = _3236 * _3237;
                        _3244 = ((asfloat(_3214 ? asuint(_3231) : 1063675494u) > clamp(_3238, 0.0f, 1.0f)) ? 0u : 128u) | _3127;
                    }
                    else
                    {
                        _3244 = _3127;
                    }
                    bool _3245 = 0.0f > _3029;
                    uint _3394;
                    uint _3395;
                    uint _3396;
                    if (_3049 ? (_3097 ? (!_3245) : true) : true)
                    {
                        _3394 = _3120;
                        _3395 = _3123;
                        _3396 = _3126;
                    }
                    else
                    {
                        uint _3319;
                        if (0u == _3095)
                        {
                            uint _3259 = asuint(asfloat(table_lists.Load<uint>((min((((_205 + 608u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                            uint _3260 = min(_3259, NULL_SLOT);
                            uint _3269 = asuint(asfloat(view_shifts.Load<uint>((min((min(_3259, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                            uint _3271 = (((uint(_1634) << 8u) | uint(_1635)) * 48u) + 12u;
                            uint _3272 = _3271 + _3269;
                            uint _3289 = asuint(asfloat(table_lists.Load<uint>((min((((_205 + 96u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                            uint _3290 = min(_3289, NULL_SLOT);
                            uint _3299 = asuint(asfloat(view_shifts.Load<uint>((min((min(_3289, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                            uint _3302 = ((asuint(asfloat(heap_ByteAddressBuffer(_3260).Load<uint>((min(((_3272 < _3269) ? _3271 : _3272), 2147483584u) >> 2u) * 4 + 0))) >> 16u) * 32u) + 24u;
                            uint _3303 = _3302 + _3299;
                            _3319 = (_3049 && (_3097 && (_3245 && (1u == (1u & (asuint(asfloat(heap_ByteAddressBuffer(_3290).Load<uint>((min(((_3303 < _3299) ? _3302 : _3303), 2147483584u) >> 2u) * 4 + 0))) >> 20u)))))) ? 4294967295u : 0u;
                        }
                        else
                        {
                            _3319 = 0u;
                        }
                        uint _33901;
                        uint _33902;
                        uint _33903;
                        if (4294967295u == _3319)
                        {
                            _33901 = _3120;
                            _33902 = _3123;
                            _33903 = _3126;
                        }
                        else
                        {
                            uint _3381;
                            if (0u != _2983)
                            {
                                uint _3334 = asuint(asfloat(table_lists.Load<uint>((min((((_205 + 640u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                                uint _3335 = min(_3334, NULL_SLOT);
                                uint _3344 = asuint(asfloat(view_shifts.Load<uint>((min((min(_3334, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                                precise float _3345 = 1.0f - _3024;
                                uint _3347 = _2983 * 48u;
                                uint _3348 = _3347 + 36u;
                                uint _3349 = _3348 + _3344;
                                uint _3357 = _3347 + 40u;
                                uint _3358 = _3357 + _3344;
                                float _3365 = asfloat(heap_ByteAddressBuffer(_3335).Load<uint>((min(((_3358 < _3344) ? _3357 : _3358), 2147483584u) >> 2u) * 4 + 0));
                                uint _3366 = _3347 + 44u;
                                uint _3367 = _3366 + _3344;
                                precise float _3375 = asfloat(heap_ByteAddressBuffer(_3335).Load<uint>((min(((_3349 < _3344) ? _3348 : _3349), 2147483584u) >> 2u) * 4 + 0)) * log2(_3345);
                                precise float _3376 = asfloat(heap_ByteAddressBuffer(_3335).Load<uint>((min(((_3367 < _3344) ? _3366 : _3367), 2147483584u) >> 2u) * 4 + 0)) - _3365;
                                precise float _3378 = exp2(_3375) * _3376;
                                precise float _3379 = _3378 + _3365;
                                _3381 = asuint(_3379);
                            }
                            else
                            {
                                _3381 = _3103 ? 1022739087u : 1036831949u;
                            }
                            precise float _3382 = (-0.0f) - _1112;
                            float _3383 = asfloat(_3381);
                            precise float _3384 = _3382 * _3383;
                            precise float _3385 = _3384 + _1041;
                            precise float _3387 = (-0.0f) - _1110;
                            precise float _3388 = _3387 * _3383;
                            precise float _3389 = _3388 + _1102;
                            precise float _3391 = _1129 * _3383;
                            precise float _3392 = _3391 + _1107;
                            _33901 = asuint(_3385);
                            _33902 = asuint(_3389);
                            _33903 = asuint(_3392);
                        }
                        _3394 = _33901;
                        _3395 = _33902;
                        _3396 = _33903;
                    }
                    uint _3397 = _210 & 65535u;
                    uint _3405 = uint((uint64_t(_206) | (uint64_t(_3397) << 32ull)) >> 8ull);
                    uint4 _3406 = WaveActiveBallot(true);
                    precise float _3409 = (-140.0f) + _1039;
                    float _3411 = asfloat(_1114 ? asuint(_1176) : 0u);
                    precise float _3412 = _446 + _3411;
                    uint _3413 = asuint(_3412);
                    uint _3414 = WaveReadLaneAt(_3405, firstbitlow(_3406.x));
                    precise float _3415 = 0.01666666753590106964111328125f * _3409;
                    float _3417 = clamp(_3415, 0.0f, 1.0f);
                    float _3418 = abs(_3029);
                    uint _3420 = asuint(_3418);
                    uint _3433 = countbits((WaveGetLaneIndex() >= 32u) ? 4294967295u : ((1u << (WaveGetLaneIndex() & 31u)) - 1u));
                    uint64_t _3443 = uint64_t(_3414) << 8ull;
                    precise float _3447 = (-2.0f) * _3417;
                    precise float _3448 = _3447 + 3.0f;
                    uint _3449 = uint(_3443) | 48u;
                    precise float _3450 = 1.0f / ((((1036831949u | _3420) & 2147483647u) == 0u) ? asfloat(1036831949u & _3420) : max(0.100000001490116119384765625f, _3418));
                    uint _3455 = min(((_3449 >> 16u) | ((uint(_3443 >> 32ull) & 255u) << 16u)), 2097151u);
                    uint _3458 = min((_3455 << 3u), 2147483584u) >> 2u;
                    float2 _3465 = asfloat(uint2(0u, 0u));
                    uint _3468 = asuint(_3465.x);
                    uint _3478 = min((_211 + _3468), NULL_SLOT);
                    uint _3488 = 1u;
                    precise float _3489 = _3417 * _3448;
                    precise float _3490 = _3417 * _3489;
                    precise float _3491 = 0.20000000298023223876953125f * _3450;
                    precise float _3493 = _3491 + _3411;
                    precise float _3494 = _3490 * (-5.0f);
                    precise float _3496 = _3494 + 8.5f;
                    precise float _3498 = _3493 + _3496;
                    uint _3499 = 516u | _3244;
                    bool _3501 = int(_3488) > int(0u);
                    precise float _3502 = ((((981668463u | _3413) & 2147483647u) == 0u) ? asfloat(981668463u & _3413) : max(0.001000000047497451305389404296875f, _3412)) + _3498;
                    uint4 _3503 = WaveActiveBallot(_3501);
                    uint _3504 = _3503.x;
                    uint _7014;
                    uint _7015;
                    uint _7016;
                    uint _7017;
                    uint _7018;
                    uint _7019;
                    uint _7020;
                    bool _32923;
                    bool _34004;
                    if (_3501)
                    {
                        // site 0 (console E 0x1d20, X 0x2c30): the walk is a host ray query of scene0; the root load before
                        // it (header +48) is the constant 1. The header comment says what each value is.
                        {
                            float3 rq_origin = float3(asfloat(_3394), asfloat(_3395), asfloat(_3396));
                            float3 rq_direction = float3(_1741, _1745, _1752);
                            float rq_tmin = max(_3502, 0.0f);
                            float rq_tmax = asfloat(1166016512u);
                            bool rq_hit = false;
                            float rq_t = 0.0f;
                            float2 rq_bary = 0.0f.xx;
                            bool rq_front = false;
                            uint rq_count = 0u;
                            if ((rq_tmin < rq_tmax) && !isnan(_3502) && !any(isnan(rq_origin)) && !any(isnan(rq_direction)))
                            {
                                RayQuery<RAY_FLAG_ACCEPT_FIRST_HIT_AND_END_SEARCH | RAY_FLAG_SKIP_PROCEDURAL_PRIMITIVES> rq;
                                RayDesc rq_ray = { rq_origin, rq_tmin, rq_direction, rq_tmax };
                                rq.TraceRayInline(scene0, _3499, 0xA0u, rq_ray);
                                while (rq.Proceed())
                                {
                                    // the walk's stop (console 0x2b54): the lane leaves where 65535u > its count of passes fails
                                    if (!(65535u > rq_count))
                                    {
                                        rq.Abort();
                                        break;
                                    }
                                    rq_count = rq_count + 1u;
                                    // a non-opaque candidate: the body decides; its commit ends the walk (accept-first)
                                    if ((rq.CandidateType() == CANDIDATE_NON_OPAQUE_TRIANGLE) && site0_commits(rq.CandidateTriangleRayT(),
                                        rq.CandidateInstanceID(), rq.CandidateInstanceContributionToHitGroupIndex(), rq.CandidateGeometryIndex(), _205, _1745, _3395, _1752, _3396, _1741, _3394, _64))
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
                            _7014 = rq_hit ? asuint(rq_bary.y) : 0u; // v21 BaryJ
                            _7015 = rq_hit ? asuint(rq_bary.x) : 0u; // v23 BaryI
                            _7016 = rq_hit ? asuint(rq_t) : 1166016512u; // v29 CommittedTOrEntry
                            _7017 = rq_hit ? 1u : 0u; // v30 Hit
                            _7018 = rq_hit ? 1u : 0u; // v31 Instance
                            _7019 = rq_count; // v38 count
                            _7020 = _2190; // the walk's scratch: its value at E
                            _34004 = false; // as at a walk left normally
                            _32923 = true; // as at a walk left normally
                        }
                    }
                    else
                    {
                        _7014 = 0u;
                        _7015 = 0u;
                        _7016 = 1166016512u;
                        _7017 = 0u;
                        _7018 = 0u;
                        _7019 = 0u;
                        _7020 = _2190;
                        _34004 = false;
                        _32923 = true;
                    }
                    uint _33761;
                    uint _33763;
                    uint _33765;
                    uint _33767;
                    uint _33769;
                    uint _33771;
                    uint _33773;
                    bool _34029;
                    if (_32923)
                    {
                        bool _7024 = 0u != _7017;
                        bool _7026 = 65534u < _7019;
                        bool _7028 = 0u != (_7024 ? ((4u > (4u & _7017)) ? 1u : 2u) : 0u);
                        uint _7298;
                        uint _7300;
                        uint _7301;
                        uint _7302;
                        uint _7303;
                        uint _7304;
                        if (_7026 ? false : (!_7028))
                        {
                            _7298 = 3296329728u;
                            _7300 = 0u;
                            _7301 = 0u;
                            _7302 = 0u;
                            _7303 = 0u;
                            _7304 = 0u;
                        }
                        else
                        {
                            uint64_t _7035 = uint64_t(_7018 >> 3u) << 6ull;
                            uint _7036 = uint(_7035);
                            uint _7039 = _7036 + (_206 & 4294967040u);
                            bool _7040 = _7039 < _7036;
                            bool _7046 = 0u != _7018;
                            uint _7047 = 52u | _7039;
                            uint _7050 = ((((_3397 & 255u) + uint(_7035 >> 32ull)) + uint(_7026 ? _7040 : (_7028 && _7040))) & 255u) << 16u;
                            uint _7052 = min(((_7047 >> 16u) | _7050), 2097151u);
                            uint _7055 = min((_7052 << 3u), 2147483584u) >> 2u;
                            float2 _7062 = asfloat(uint2(0u, 0u));
                            uint _7065 = asuint(_7062.x);
                            uint _7075 = min((_211 + _7065), NULL_SLOT);
                            uint _7082 = rt_contribution;
                            bool _7087 = _7046 ? (!_7024) : true;
                            bool _7089 = _7026 ? _7087 : (_7028 ? _7087 : true);
                            uint _7185;
                            if (_7089)
                            {
                                _7185 = 0u;
                            }
                            else
                            {
                                uint _7090 = 60u | _7039;
                                uint _7094 = min(((_7090 >> 16u) | _7050), 2097151u);
                                uint _7097 = min((_7094 << 3u), 2147483584u) >> 2u;
                                float2 _7104 = asfloat(uint2(0u, 0u));
                                uint _7107 = asuint(_7104.x);
                                uint _7117 = min((_211 + _7107), NULL_SLOT);
                                uint _7124 = 0u;
                                uint64_t _7128 = uint64_t(_7017 >> 3u) << 6ull;
                                uint64_t _7133 = uint64_t(asuint(asfloat(_7124))) << 8ull;
                                uint _7134 = uint(_7133);
                                uint _7137 = _7134 + uint(_7128);
                                bool _7140 = _7046 && (_7024 && (_7137 < _7134));
                                uint _7146 = 48u | _7137;
                                uint _7151 = min(((_7146 >> 16u) | ((((uint(_7133 >> 32ull) + uint(_7128 >> 32ull)) + uint(_7026 ? _7140 : (_7028 && _7140))) & 255u) << 16u)), 2097151u);
                                uint _7154 = min((_7151 << 3u), 2147483584u) >> 2u;
                                float2 _7161 = asfloat(uint2(0u, 0u));
                                uint _7164 = asuint(_7161.x);
                                uint _7174 = min((_211 + _7164), NULL_SLOT);
                                _7185 = asuint(asfloat((rt_geometry << 8u))) >> 8u;
                            }
                            uint _7186 = _7185 + (16383u & asuint(asfloat(_7082)));
                            uint _33778;
                            uint _33779;
                            uint _33780;
                            uint _33781;
                            uint _33783;
                            if (_7089)
                            {
                                _33778 = _7016;
                                _33779 = _7015;
                                _33780 = _7186;
                                _33781 = 4294967295u;
                                _33783 = _7014;
                            }
                            else
                            {
                                uint _7187 = 60u | _7039;
                                uint _7188 = 7u & _7017;
                                uint _7192 = min(((_7187 >> 16u) | _7050), 2097151u);
                                uint _7195 = min((_7192 << 3u), 2147483584u) >> 2u;
                                float2 _7202 = asfloat(uint2(0u, 0u));
                                uint _7205 = asuint(_7202.x);
                                uint _7215 = min((_211 + _7205), NULL_SLOT);
                                uint _7222 = 0u;
                                uint64_t _7229 = uint64_t(_7017 >> 3u) << 6ull;
                                bool _7234 = _7046 && (_7024 && (2u > _7188));
                                uint _7237 = (_7026 ? _7234 : (_7028 && _7234)) ? ((_7188 << 2u) + 52u) : 52u;
                                uint _7238 = _7237 + uint(_7229);
                                bool _7241 = _7046 && (_7024 && (_7238 < _7237));
                                uint64_t _7247 = uint64_t(asuint(asfloat(_7222))) << 8ull;
                                uint _7251 = _7238 + uint(_7247);
                                bool _7254 = _7046 && (_7024 && (_7251 < _7238));
                                uint _7264 = min(((_7251 >> 16u) | (((((uint(_7229 >> 32ull) + uint(_7026 ? _7241 : (_7028 && _7241))) + uint(_7247 >> 32ull)) + uint(_7026 ? _7254 : (_7028 && _7254))) & 255u) << 16u)), 2097151u);
                                uint _7267 = min((_7264 << 3u), 2147483584u) >> 2u;
                                float2 _7274 = asfloat(uint2(0u, 0u));
                                uint _7277 = asuint(_7274.x);
                                uint _7287 = min((_211 + _7277), NULL_SLOT);
                                _33778 = _7016;
                                _33779 = _7015;
                                _33780 = _7186;
                                _33781 = asuint(asfloat(rt_primitive));
                                _33783 = _7014;
                            }
                            _7298 = _33778;
                            _7300 = _33779;
                            _7301 = _33780;
                            _7302 = _33781;
                            _7303 = 4294967295u;
                            _7304 = _33783;
                        }
                        uint _33760;
                        uint _33762;
                        uint _33764;
                        uint _33766;
                        uint _33768;
                        uint _33770;
                        uint _33772;
                        if (4294967295u == _7303)
                        {
                            uint _7309 = min((((_205 + 256u) >> 5u) << 2u), 2147483584u);
                            uint _7314 = asuint(asfloat(table_lists.Load<uint>((_7309 >> 2u) * 4 + 0)));
                            uint _7315 = min(_7314, NULL_SLOT);
                            uint _7324 = asuint(asfloat(view_shifts.Load<uint>((min((min(_7314, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                            uint _7329 = asuint(asfloat(table_lists.Load<uint>((_871 >> 2u) * 4 + 0)));
                            uint _7330 = min(_7329, NULL_SLOT);
                            uint _7339 = asuint(asfloat(view_shifts.Load<uint>((min((min(_7329, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                            uint _7340 = _7301 * 116u;
                            uint _7341 = _7340 + 8u;
                            uint _7342 = _7341 + _7324;
                            uint _7351 = _7340 + _7324;
                            uint _7360 = 1808u + _7339;
                            uint _7902;
                            uint _7903;
                            if (asuint(asfloat(heap_ByteAddressBuffer(_7330).Load<uint>((min(((_7360 < _7339) ? 1808u : _7360), 2147483584u) >> 2u) * 4 + 0))) == asuint(asfloat(heap_ByteAddressBuffer(_7315).Load<uint>((min(((_7342 < _7324) ? _7341 : _7342), 2147483584u) >> 2u) * 4 + 0))))
                            {
                                uint _7375 = asuint(asfloat(table_lists.Load<uint>((_7309 >> 2u) * 4 + 0)));
                                uint _7376 = min(_7375, NULL_SLOT);
                                uint _7385 = asuint(asfloat(view_shifts.Load<uint>((min((min(_7375, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                                uint _7386 = _7340 + 4u;
                                uint _7387 = _7386 + _7385;
                                uint _33775;
                                uint _33777;
                                if (0u == (8u & asuint(asfloat(heap_ByteAddressBuffer(_7376).Load<uint>((min(((_7387 < _7385) ? _7386 : _7387), 2147483584u) >> 2u) * 4 + 0)))))
                                {
                                    uint _7402 = asuint(asfloat(table_lists.Load<uint>((_7309 >> 2u) * 4 + 0)));
                                    uint _7403 = min(_7402, NULL_SLOT);
                                    uint _7412 = asuint(asfloat(view_shifts.Load<uint>((min((min(_7402, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                                    uint _7413 = _7340 + 20u;
                                    uint _7414 = _7413 + _7412;
                                    uint _7422 = asuint(asfloat(heap_ByteAddressBuffer(_7403).Load<uint>((min(((_7414 < _7412) ? _7413 : _7414), 2147483584u) >> 2u) * 4 + 0)));
                                    bool _7423 = 0u == _7422;
                                    uint _7492;
                                    uint _7493;
                                    uint _7494;
                                    uint _7495;
                                    uint _7496;
                                    if (_7423)
                                    {
                                        uint _7428 = asuint(asfloat(table_lists.Load<uint>((_7309 >> 2u) * 4 + 0)));
                                        uint _7429 = min(_7428, NULL_SLOT);
                                        uint _7438 = asuint(asfloat(view_shifts.Load<uint>((min((min(_7428, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                                        uint _7439 = _7340 + 88u;
                                        uint _7441 = _7439 + _7438;
                                        uint _7449 = asuint(asfloat(heap_ByteAddressBuffer(_7429).Load<uint>((min(((_7441 < _7438) ? _7439 : _7441), 2147483584u) >> 2u) * 4 + 0)));
                                        uint _7451 = _7449 >> 9u;
                                        uint _7454 = _7449 >> 18u;
                                        uint _7464 = 1u & _7454;
                                        float _7465 = float(510u & _7454);
                                        float _7467 = exp2(float(int((_7449 >> 27u) - 24u)));
                                        precise float _7472 = float(510u & _7451) * _7467;
                                        precise float _7473 = float(510u & _7449) * _7467;
                                        precise float _7475 = _7465 * _7467;
                                        precise float _7477 = asfloat((1u == (1u & _7451)) ? 3212836864u : 1065353216u) * _7472;
                                        precise float _7480 = asfloat((1u == (1u & _7449)) ? 3212836864u : 1065353216u) * _7473;
                                        precise float _7481 = _7477 * _7477;
                                        precise float _7483 = asfloat((1u == _7464) ? 3212836864u : 1065353216u) * _7475;
                                        precise float _7485 = _7480 * _7480;
                                        precise float _7486 = _7485 + _7481;
                                        precise float _7487 = _7483 * _7483;
                                        precise float _7488 = _7487 + _7486;
                                        _7492 = asuint(_7483);
                                        _7493 = asuint(clamp(sqrt(_7488), 0.0f, 1.0f));
                                        _7494 = _7464;
                                        _7495 = asuint(_7473);
                                        _7496 = asuint(_7465);
                                    }
                                    else
                                    {
                                        _7492 = _7300;
                                        _7493 = 1065353216u;
                                        _7494 = _7422;
                                        _7495 = _7301;
                                        _7496 = _7302;
                                    }
                                    uint _33774;
                                    uint _33776;
                                    if (_7423)
                                    {
                                        _33774 = _7493;
                                        _33776 = _7020;
                                    }
                                    else
                                    {
                                        uint _7501 = asuint(asfloat(table_lists.Load<uint>((_7309 >> 2u) * 4 + 0)));
                                        uint _7502 = min(_7501, NULL_SLOT);
                                        uint _7511 = asuint(asfloat(view_shifts.Load<uint>((min((min(_7501, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                                        float _7512 = asfloat(_7492);
                                        precise float _7513 = 1.0f - _7512;
                                        float _7514 = asfloat(_7304);
                                        precise float _7515 = _7513 - _7514;
                                        uint _7516 = _7495 * 116u;
                                        uint _7517 = _7516 + 12u;
                                        uint _7518 = _7517 + _7511;
                                        uint _7527 = _7516 + 24u;
                                        uint _7528 = _7527 + _7511;
                                        uint _7536 = asuint(asfloat(heap_ByteAddressBuffer(_7502).Load<uint>((min(((_7528 < _7511) ? _7527 : _7528), 2147483584u) >> 2u) * 4 + 0)));
                                        uint _7537 = asuint(asfloat(heap_ByteAddressBuffer(_7502).Load<uint>((min(((_7518 < _7511) ? _7517 : _7518), 2147483584u) >> 2u) * 4 + 0))) << 5u;
                                        bool _7538 = int(0u) > int(_7536);
                                        uint _7692;
                                        uint _7693;
                                        uint _7694;
                                        uint _7695;
                                        uint _7696;
                                        if (_7538)
                                        {
                                            uint _7540 = min((_7537 >> 5u), TITLE_LIMIT);
                                            uint _7541 = min(_7540, NULL_SLOT);
                                            uint _7545 = min((min(_7540, 2097151u) << 2u), 2147483584u);
                                            uint _7552 = min(asuint(asfloat(view_shifts.Load<uint>((_7545 >> 2u) * 4 + 0))), 2147483584u) >> 2u;
                                            float2 _7559 = asfloat(uint2(heap_ByteAddressBuffer(NonUniformResourceIndex(_7541)).Load<uint>(_7552 * 4 + 0), heap_ByteAddressBuffer(NonUniformResourceIndex(_7541)).Load<uint>((_7552 + 1u) * 4 + 0)));
                                            uint _7567 = ((asuint(_7559.x) << 4u) & 2097136u) | 12u;
                                            uint _7569 = (_7496 << 2u) + _7567;
                                            uint _7574 = asuint(asfloat(view_shifts.Load<uint>((_7545 >> 2u) * 4 + 0)));
                                            uint _7575 = _7569 + _7574;
                                            uint _7583 = asuint(asfloat(heap_ByteAddressBuffer(NonUniformResourceIndex(_7541)).Load<uint>((min(((_7575 < _7574) ? _7569 : _7575), 2147483584u) >> 2u) * 4 + 0)));
                                            uint _7591 = asuint(asfloat(view_shifts.Load<uint>((_7545 >> 2u) * 4 + 0)));
                                            uint _7592 = 12u + (32752u & (_7583 >> 17u));
                                            uint _7593 = _7592 + _7591;
                                            uint _7597 = min(((_7593 < _7591) ? _7592 : _7593), 2147483584u) >> 2u;
                                            float2 _7604 = asfloat(uint2(heap_ByteAddressBuffer(NonUniformResourceIndex(_7541)).Load<uint>(_7597 * 4 + 0), heap_ByteAddressBuffer(NonUniformResourceIndex(_7541)).Load<uint>((_7597 + 1u) * 4 + 0)));
                                            uint _7618 = (_7567 + (asuint(_7559.y) << 2u)) + ((((asuint(_7604.x) << 2u) & 65536u) | (65535u & asuint(_7604.y))) << 1u);
                                            uint _7621 = _7618 + (254u & (_7583 << 1u));
                                            uint _7622 = 2147483644u & _7621;
                                            uint _7628 = asuint(asfloat(view_shifts.Load<uint>((_7545 >> 2u) * 4 + 0)));
                                            uint _7629 = _7622 + _7628;
                                            uint _7637 = asuint(asfloat(heap_ByteAddressBuffer(NonUniformResourceIndex(_7541)).Load<uint>((min(((_7629 < _7628) ? _7622 : _7629), 2147483584u) >> 2u) * 4 + 0)));
                                            uint _7644 = _7618 + (254u & (_7583 >> 6u));
                                            uint _7647 = 2147483644u & _7644;
                                            uint _7652 = asuint(asfloat(view_shifts.Load<uint>((_7545 >> 2u) * 4 + 0)));
                                            uint _7653 = _7647 + _7652;
                                            uint _7661 = asuint(asfloat(heap_ByteAddressBuffer(NonUniformResourceIndex(_7541)).Load<uint>((min(((_7653 < _7652) ? _7647 : _7653), 2147483584u) >> 2u) * 4 + 0)));
                                            uint _7668 = _7618 + (254u & (_7583 >> 13u));
                                            uint _7670 = 2147483644u & _7668;
                                            uint _7676 = asuint(asfloat(view_shifts.Load<uint>((_7545 >> 2u) * 4 + 0)));
                                            uint _7677 = _7670 + _7676;
                                            uint _7685 = asuint(asfloat(heap_ByteAddressBuffer(NonUniformResourceIndex(_7541)).Load<uint>((min(((_7677 < _7676) ? _7670 : _7677), 2147483584u) >> 2u) * 4 + 0)));
                                            uint _7687 = _7685 >> 16u;
                                            uint _7689 = 1u & (_7668 >> 1u);
                                            _7692 = _7689;
                                            _7693 = (1u == (1u & (_7621 >> 1u))) ? (_7637 >> 16u) : (65535u & _7637);
                                            _7694 = _7687;
                                            _7695 = (1u == _7689) ? _7687 : (65535u & _7685);
                                            _7696 = (1u == (1u & (_7644 >> 1u))) ? (_7661 >> 16u) : (65535u & _7661);
                                        }
                                        else
                                        {
                                            _7692 = _7537;
                                            _7693 = _7496;
                                            _7694 = _7536;
                                            _7695 = _3395;
                                            _7696 = _3396;
                                        }
                                        uint _7720;
                                        uint _7721;
                                        uint _7722;
                                        if (_7538)
                                        {
                                            _7720 = _7693;
                                            _7721 = _7695;
                                            _7722 = _7696;
                                        }
                                        else
                                        {
                                            uint _7700 = (2147483647u & _7694) + ((_7693 << 1u) + _7693);
                                            uint _7703 = min(min((_7692 >> 5u), TITLE_LIMIT), NULL_SLOT);
                                            _7720 = asuint(heap_Buffer_float4(NonUniformResourceIndex(_7703)).Load(min(_7700, 134217727u)).x);
                                            _7721 = asuint(heap_Buffer_float4(NonUniformResourceIndex(_7703)).Load(min((2u + _7700), 134217727u)).x);
                                            _7722 = asuint(heap_Buffer_float4(NonUniformResourceIndex(_7703)).Load(min((1u + _7700), 134217727u)).x);
                                        }
                                        uint _7727 = asuint(asfloat(table_lists.Load<uint>((_7309 >> 2u) * 4 + 0)));
                                        uint _7728 = min(_7727, NULL_SLOT);
                                        uint _7737 = asuint(asfloat(view_shifts.Load<uint>((min((min(_7727, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                                        uint _7739 = _7516 + 28u;
                                        uint _7740 = _7739 + _7737;
                                        uint _7744 = min(((_7740 < _7737) ? _7739 : _7740), 2147483584u) >> 2u;
                                        float2 _7751 = asfloat(uint2(heap_ByteAddressBuffer(_7728).Load<uint>(_7744 * 4 + 0), heap_ByteAddressBuffer(_7728).Load<uint>((_7744 + 1u) * 4 + 0)));
                                        uint _7753 = asuint(_7751.x);
                                        uint _7755 = asuint(_7751.y);
                                        uint _7761 = min(min(((_7494 << 5u) >> 5u), TITLE_LIMIT), NULL_SLOT);
                                        uint _7767 = asuint(heap_Buffer_float4(NonUniformResourceIndex(_7761)).Load(min((1u + ((_7720 + _7753) * _7755)), 134217727u)).x);
                                        uint _7770 = _7767 >> 9u;
                                        uint _7771 = _7767 >> 18u;
                                        float _7783 = exp2(float(int((_7767 >> 27u) - 24u)));
                                        precise float _7790 = _7783 * float(510u & _7767);
                                        precise float _7791 = _7783 * float(510u & _7770);
                                        precise float _7793 = _7783 * float(510u & _7771);
                                        precise float _7795 = _7790 * asfloat((1u == (1u & _7767)) ? 3212836864u : 1065353216u);
                                        precise float _7797 = asfloat((1u == (1u & _7770)) ? 3212836864u : 1065353216u) * _7791;
                                        precise float _7800 = asfloat((1u == (1u & _7771)) ? 3212836864u : 1065353216u) * _7793;
                                        precise float _7801 = _7515 * _7795;
                                        precise float _7802 = _7801 + 0.0f;
                                        precise float _7803 = _7515 * _7797;
                                        precise float _7804 = _7803 + 0.0f;
                                        precise float _7805 = _7515 * _7800;
                                        precise float _7806 = _7805 + 0.0f;
                                        uint _7810 = asuint(heap_Buffer_float4(NonUniformResourceIndex(_7761)).Load(min((1u + ((_7722 + _7753) * _7755)), 134217727u)).x);
                                        uint _7813 = _7810 >> 18u;
                                        uint _7814 = _7810 >> 9u;
                                        float _7826 = exp2(float(int((_7810 >> 27u) - 24u)));
                                        precise float _7833 = _7826 * float(510u & _7810);
                                        precise float _7834 = _7826 * float(510u & _7814);
                                        precise float _7835 = _7826 * float(510u & _7813);
                                        precise float _7838 = _7833 * asfloat((1u == (1u & _7810)) ? 3212836864u : 1065353216u);
                                        precise float _7840 = asfloat((1u == (1u & _7814)) ? 3212836864u : 1065353216u) * _7834;
                                        precise float _7842 = asfloat((1u == (1u & _7813)) ? 3212836864u : 1065353216u) * _7835;
                                        precise float _7844 = _7512 * _7838;
                                        precise float _7845 = _7844 + _7802;
                                        precise float _7846 = _7512 * _7840;
                                        precise float _7847 = _7846 + _7804;
                                        precise float _7848 = _7512 * _7842;
                                        precise float _7849 = _7848 + _7806;
                                        uint _7853 = asuint(heap_Buffer_float4(NonUniformResourceIndex(_7761)).Load(min((1u + ((_7721 + _7753) * _7755)), 134217727u)).x);
                                        uint _7855 = _7853 >> 9u;
                                        uint _7857 = _7853 >> 18u;
                                        float _7869 = exp2(float(int((_7853 >> 27u) - 24u)));
                                        precise float _7874 = _7869 * float(510u & _7855);
                                        precise float _7875 = _7869 * float(510u & _7853);
                                        precise float _7876 = _7869 * float(510u & _7857);
                                        precise float _7878 = asfloat((1u == (1u & _7855)) ? 3212836864u : 1065353216u) * _7874;
                                        precise float _7881 = _7875 * asfloat((1u == (1u & _7853)) ? 3212836864u : 1065353216u);
                                        precise float _7882 = _7514 * _7878;
                                        precise float _7883 = _7882 + _7847;
                                        precise float _7885 = asfloat((1u == (1u & _7857)) ? 3212836864u : 1065353216u) * _7876;
                                        precise float _7886 = _7514 * _7881;
                                        precise float _7887 = _7886 + _7845;
                                        precise float _7888 = 20.0f * _7883;
                                        precise float _7890 = _7514 * _7885;
                                        precise float _7891 = _7890 + _7849;
                                        precise float _7892 = 20.0f * _7887;
                                        precise float _7893 = _7888 * _7888;
                                        precise float _7894 = 20.0f * _7891;
                                        precise float _7895 = _7892 * _7892;
                                        precise float _7896 = _7895 + _7893;
                                        precise float _7897 = _7894 * _7894;
                                        precise float _7898 = _7897 + _7896;
                                        _33774 = asuint(clamp(sqrt(_7898), 0.0f, 1.0f));
                                        _33776 = _7753;
                                    }
                                    _33775 = _33774;
                                    _33777 = _33776;
                                }
                                else
                                {
                                    _33775 = 1065353216u;
                                    _33777 = _7020;
                                }
                                _7902 = _33775;
                                _7903 = _33777;
                            }
                            else
                            {
                                _7902 = 0u;
                                _7903 = _7020;
                            }
                            bool _7905 = 3u == (23u & asuint(asfloat(heap_ByteAddressBuffer(_7315).Load<uint>((min(((_7351 < _7324) ? _7340 : _7351), 2147483584u) >> 2u) * 4 + 0))));
                            _33760 = _7014;
                            _33762 = _7298;
                            _33764 = _7015;
                            _33766 = 0u;
                            _33768 = uint(_7905);
                            _33770 = _7905 ? 0u : _7902;
                            _33772 = _7903;
                        }
                        else
                        {
                            _33760 = _7014;
                            _33762 = _7298;
                            _33764 = _7015;
                            _33766 = 1065353216u;
                            _33768 = 0u;
                            _33770 = 0u;
                            _33772 = _7020;
                        }
                        _33761 = _33760;
                        _33763 = _33762;
                        _33765 = _33764;
                        _33767 = _33766;
                        _33769 = _33768;
                        _33771 = _33770;
                        _33773 = _33772;
                        _34029 = true;
                    }
                    else
                    {
                        _33761 = _920;
                        _33763 = _920;
                        _33765 = _920;
                        _33767 = _920;
                        _33769 = _920;
                        _33771 = _920;
                        _33773 = _920;
                        _34029 = false;
                    }
                    _7912 = _33761;
                    _7913 = _33763;
                    _7914 = _33765;
                    _7915 = _33767;
                    _7916 = _33769;
                    _7917 = _33771;
                    _7918 = _33773;
                    _34005 = _34004;
                    _32921 = _34029;
                }
                else
                {
                    _7912 = 0u;
                    _7913 = 0u;
                    _7914 = 0u;
                    _7915 = 0u;
                    _7916 = 0u;
                    _7917 = 0u;
                    _7918 = _2190;
                    _34005 = false;
                    _32921 = true;
                }
                uint _33512;
                uint _33515;
                bool _34011;
                bool _34026;
                if (_32921)
                {
                    float _7919 = asfloat(_3022);
                    precise float _7920 = 0.15915493667125701904296875f * _7919;
                    bool _7921 = 0u != _7916;
                    precise float _7923 = (-0.0f) - trunc(_7920);
                    precise float _7924 = _7919 * 0.15915493667125701904296875f;
                    precise float _7925 = _7924 + _7923;
                    uint4 _7926 = WaveActiveBallot(_7921);
                    uint _7930 = uint(countbits(_7926.x) != 0u);
                    bool _7931 = _7930 != 0u;
                    precise float _7933 = _7925 - round(_7925);
                    float _7935 = (_7925 == 0.0f) ? _7925 : _7933;
                    precise float _7936 = _7935 * 6.283185482025146484375f;
                    float _7938 = abs(_7935);
                    precise float _7945 = 1.0f / ((_7938 == 0.25f) ? 0.0f : cos(_7936));
                    precise float _7946 = ((_7938 == 0.5f) ? 0.0f : sin(_7936)) * _7945;
                    float _7947 = asfloat(_7913);
                    precise float _7948 = _7947 * _7946;
                    uint _7949 = asuint(_7948);
                    uint _7988;
                    if (!(asfloat(_7917) > ((((1028443341u | _7949) & 2147483647u) == 0u) ? asfloat(1028443341u & _7949) : max(0.0500000007450580596923828125f, _7948))))
                    {
                        uint _7966 = asuint(asfloat(table_lists.Load<uint>((_396 >> 2u) * 4 + 0)));
                        bool _7968 = (_7966 >> 31u) != 0u;
                        uint _7972 = min((_7968 ? HEAP_VIEW_SLOT : _7966), NULL_SLOT);
                        bool _7984 = asuint(asfloat(uint2(_920, heap_ByteAddressBuffer(_7972).Load<uint>(((min(((_7968 ? (_7966 << 4u) : 0u) + 208u), 2147483584u) >> 2u) + 1u) * 4 + 0))).y) != 0u;
                        _7988 = ((_7930 == 0u) ? ((0u != _829) || _7984) : _7984) ? 4294967295u : 0u;
                    }
                    else
                    {
                        _7988 = 4294967295u;
                    }
                    uint4 _7989 = WaveActiveBallot(true);
                    bool _7992 = 4294967295u == _7988;
                    uint _7993 = WaveReadLaneAt(_7915, firstbitlow(_7989.x));
                    uint _7994 = uint(_7992);
                    float _7996 = asfloat(_7915);
                    uint4 _7999 = WaveActiveBallot(!(asfloat(_7993) == _7996));
                    bool _8004 = ((countbits(_7999.x) != 0u) ? 0u : 1u) == 0u;
                    bool _8005 = !_8004;
                    uint _15095;
                    uint _15096;
                    bool _32934;
                    bool _34010;
                    if (_201 ? (_7931 || _8005) : (_7931 || (_7992 ? _8005 : true)))
                    {
                        _15095 = _7994;
                        _15096 = _7918;
                        _34010 = _34005;
                        _32934 = true;
                    }
                    else
                    {
                        float4 _8018 = heap_Texture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((_835 >> 2u) * 4 + 0))), NULL_SLOT)).Load(int3(uint2(_99, _143), 0u));
                        uint _8027 = asuint(asfloat(table_lists.Load<uint>((_107 >> 2u) * 4 + 0)));
                        uint _8028 = min(_8027, NULL_SLOT);
                        uint _8037 = asuint(asfloat(view_shifts.Load<uint>((min((min(_8027, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                        uint _8050 = asuint(asfloat(table_lists.Load<uint>((_871 >> 2u) * 4 + 0)));
                        uint _8051 = min(_8050, NULL_SLOT);
                        uint _8060 = asuint(asfloat(view_shifts.Load<uint>((min((min(_8050, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                        uint _8077 = 40u + _8037;
                        float _8084 = asfloat(heap_ByteAddressBuffer(_8028).Load<uint>((min(((_8077 < _8037) ? 40u : _8077), 2147483584u) >> 2u) * 4 + 0));
                        uint _8085 = 44u + _8037;
                        float _8092 = asfloat(heap_ByteAddressBuffer(_8028).Load<uint>((min(((_8085 < _8037) ? 44u : _8085), 2147483584u) >> 2u) * 4 + 0));
                        uint _8093 = 48u + _8037;
                        float _8100 = asfloat(heap_ByteAddressBuffer(_8028).Load<uint>((min(((_8093 < _8037) ? 48u : _8093), 2147483584u) >> 2u) * 4 + 0));
                        uint _8104 = 68u + _8037;
                        float _8111 = asfloat(heap_ByteAddressBuffer(_8028).Load<uint>((min(((_8104 < _8037) ? 68u : _8104), 2147483584u) >> 2u) * 4 + 0));
                        uint _8112 = 72u + _8037;
                        uint _8120 = 76u + _8037;
                        float _8127 = asfloat(heap_ByteAddressBuffer(_8028).Load<uint>((min(((_8120 < _8037) ? 76u : _8120), 2147483584u) >> 2u) * 4 + 0));
                        uint _8128 = 80u + _8037;
                        float _8135 = asfloat(heap_ByteAddressBuffer(_8028).Load<uint>((min(((_8128 < _8037) ? 80u : _8128), 2147483584u) >> 2u) * 4 + 0));
                        uint _8139 = asuint(heap_Texture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((_270 >> 2u) * 4 + 0))), NULL_SLOT)).Load(int3(uint2(_99, _143), 0u)).y);
                        float4 _8140 = heap_Texture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((_891 >> 2u) * 4 + 0))), NULL_SLOT)).Load(int3(uint2(_99, _143), 0u));
                        float _8142 = _8140.x;
                        uint _8143 = asuint(_8142);
                        uint _8146 = 8u + _8037;
                        uint _8154 = 12u + _8037;
                        uint _8162 = 16u + _8037;
                        uint _8170 = 20u + _8037;
                        uint _8178 = 24u + _8037;
                        uint _8186 = 28u + _8037;
                        uint _8194 = 32u + _8037;
                        uint _8202 = 36u + _8037;
                        precise float _8210 = _8127 * _149;
                        precise float _8211 = asfloat(heap_ByteAddressBuffer(_8028).Load<uint>((min(((_8154 < _8037) ? 12u : _8154), 2147483584u) >> 2u) * 4 + 0)) + 1.0f;
                        uint _8212 = 308u + _8060;
                        float _8219 = asfloat(heap_ByteAddressBuffer(_8051).Load<uint>((min(((_8212 < _8060) ? 308u : _8212), 2147483584u) >> 2u) * 4 + 0));
                        precise float _8220 = _8210 * 2.0f;
                        precise float _8221 = _8220 + (-1.0f);
                        precise float _8222 = 255.0f * _8018.y;
                        precise float _8223 = 255.0f * _8018.z;
                        precise float _8224 = 255.0f * _8018.w;
                        uint _8228 = (uint(_8223) << 8u) | uint(_8222);
                        precise float _8236 = _8211 - heap_Texture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((_216 >> 2u) * 4 + 0))), NULL_SLOT)).Load(int3(uint2(_99, _143), 0u)).x;
                        uint _8237 = 7u & _8139;
                        precise float _8239 = 0.00024420025874860584735870361328125f * float(4095u & _8228);
                        precise float _8240 = 1.0f / _8236;
                        precise float _8242 = 0.00024420025874860584735870361328125f * float((((uint(_8224) << 16u) | _8228) >> 12u) & 4095u);
                        precise float _8243 = _8239 * 2.0f;
                        precise float _8244 = _8243 + (-1.0f);
                        precise float _8245 = _8242 * 2.0f;
                        precise float _8246 = _8245 + (-1.0f);
                        precise float _8248 = 1.0f - abs(_8244);
                        precise float _8249 = _8135 * _151;
                        precise float _8250 = asfloat(heap_ByteAddressBuffer(_8028).Load<uint>((min(((_8146 < _8037) ? 8u : _8146), 2147483584u) >> 2u) * 4 + 0)) * _8240;
                        precise float _8253 = _8248 - abs(_8246);
                        precise float _8254 = _8249 * (-2.0f);
                        precise float _8255 = _8254 + 1.0f;
                        precise float _8256 = (-0.0f) - _8253;
                        float _8262 = clamp(((asuint(_8256) & 2147483647u) == 0u) ? _8256 : max(_8256, _8256), 0.0f, 1.0f);
                        precise float _8263 = asfloat(heap_ByteAddressBuffer(_8028).Load<uint>((min(((_8170 < _8037) ? 20u : _8170), 2147483584u) >> 2u) * 4 + 0)) * _8255;
                        bool _8264 = _8004 && (0.0f <= _8246);
                        precise float _8269 = (-0.0f) - _8262;
                        precise float _8272 = asfloat(heap_ByteAddressBuffer(_8028).Load<uint>((min(((_8162 < _8037) ? 16u : _8162), 2147483584u) >> 2u) * 4 + 0)) * _8221;
                        precise float _8273 = _8272 + _8263;
                        precise float _8274 = _8246 + ((_201 ? (_7931 ? false : _8264) : (_7931 ? false : (_7992 && _8264))) ? _8269 : _8262);
                        bool _8275 = _8004 && (0.0f <= _8244);
                        precise float _8282 = asfloat(heap_ByteAddressBuffer(_8028).Load<uint>((min(((_8194 < _8037) ? 32u : _8194), 2147483584u) >> 2u) * 4 + 0)) * _8255;
                        precise float _8283 = _8092 * _8255;
                        precise float _8284 = asfloat(heap_ByteAddressBuffer(_8028).Load<uint>((min(((_8178 < _8037) ? 24u : _8178), 2147483584u) >> 2u) * 4 + 0)) + _8273;
                        precise float _8285 = _8244 + ((_201 ? (_7931 ? false : _8275) : (_7931 ? false : (_7992 && _8275))) ? _8269 : _8262);
                        precise float _8286 = _8274 * _8274;
                        precise float _8290 = _8084 * _8221;
                        precise float _8291 = _8290 + _8283;
                        precise float _8292 = _8285 * _8285;
                        precise float _8293 = _8292 + _8286;
                        bool _8294 = 1u == (3u & _8139);
                        precise float _8296 = asfloat(heap_ByteAddressBuffer(_8028).Load<uint>((min(((_8186 < _8037) ? 28u : _8186), 2147483584u) >> 2u) * 4 + 0)) * _8221;
                        precise float _8297 = _8296 + _8282;
                        precise float _8298 = _8219 * 0.5f;
                        uint _8299 = asuint(_8298);
                        precise float _8300 = _8253 * _8253;
                        precise float _8301 = _8300 + _8293;
                        precise float _8302 = _8142 * 2.0f;
                        precise float _8303 = _8302 + (-1.0f);
                        precise float _8304 = _8100 + _8291;
                        float _8305 = rsqrt(_8301);
                        bool _8308 = _8004 && ((2u == _8237) || (_8294 || (1u == (1u & (_8139 >> 6u)))));
                        precise float _8313 = (-0.0f) - _8250;
                        float _8314 = (_201 ? (_7931 ? false : _8308) : (_7931 ? false : (_7992 && _8308))) ? _8313 : _8250;
                        uint _8315 = asuint(_8314);
                        precise float _8316 = asfloat(heap_ByteAddressBuffer(_8028).Load<uint>((min(((_8202 < _8037) ? 36u : _8202), 2147483584u) >> 2u) * 4 + 0)) + _8297;
                        precise float _8319 = abs(_8303) * _8303;
                        precise float _8320 = 5.75904178619384765625f * _8298;
                        float _8321 = abs(_8314);
                        precise float _8322 = _8321 * _417;
                        precise float _8324 = _8321 * _8304;
                        precise float _8325 = _8324 + 0.0f;
                        precise float _8326 = _8319 * _8320;
                        uint _8327 = asuint(_8326);
                        precise float _8328 = _8321 * _8316;
                        precise float _8329 = _8328 + 0.0f;
                        precise float _8330 = _8321 * _8284;
                        precise float _8331 = _8330 + 0.0f;
                        precise float _8332 = _8322 + _8322;
                        precise float _8334 = _8253 * _8305;
                        uint _8335 = asuint(_8334);
                        precise float _8336 = _8274 * _8305;
                        uint _8337 = asuint(_8336);
                        precise float _8338 = _8285 * _8305;
                        uint _8339 = asuint(_8338);
                        bool _8340 = !(0.0f > _8314);
                        bool _8342 = _201 ? _8340 : (_7992 && _8340);
                        precise float _8343 = _8336 * _8316;
                        precise float _8346 = _8219 * (-0.5f);
                        uint _8348 = _8342 ? asuint(_8346) : _8315;
                        precise float _8349 = (-0.0f) - _8284;
                        precise float _8351 = (-0.0f) - asfloat(_8342 ? asuint(_8343) : 0u);
                        precise float _8352 = _8338 * _8349;
                        precise float _8353 = _8352 + _8351;
                        precise float _8356 = (-0.0f) - _8334;
                        precise float _8358 = _8304 * _8356;
                        precise float _8359 = _8358 + asfloat(_8342 ? asuint(_8353) : 0u);
                        precise float _8363 = _8326 * asfloat(_8342 ? asuint(_8359) : 0u);
                        uint _8365 = _8342 ? asuint(_8363) : 0u;
                        float _8366 = abs(_8326);
                        uint _8369 = asuint(_8366) | _8299;
                        float _8376 = asfloat(_8365);
                        float _8377 = asfloat(_8348);
                        float _8378 = min(_8376, _8377);
                        precise float _8395 = 0.5f * asfloat(_8342 ? asuint(((_8369 & 2147483647u) == 0u) ? asfloat(_8369) : min(_8366, _8298)) : _8327);
                        precise float _8401 = 1.5f * abs(asfloat(_8342 ? asuint(((((_8365 & 2147483647u) > 2139095040u) || ((_8348 & 2147483647u) > 2139095040u)) || ((_8299 & 2147483647u) > 2139095040u)) ? min(_8378, _8298) : max(_8378, min(max(_8376, _8377), _8298))) : _8299));
                        precise float _8402 = _8401 + asfloat(_8342 ? asuint(_8395) : _8327);
                        uint _8409 = asuint(asfloat(table_lists.Load<uint>((_1183 >> 2u) * 4 + 0)));
                        uint _8410 = min(_8409, NULL_SLOT);
                        uint _8419 = asuint(asfloat(view_shifts.Load<uint>((min((min(_8409, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                        uint _8424 = asuint(asfloat(table_lists.Load<uint>((_904 >> 2u) * 4 + 0)));
                        bool _8426 = (_8424 >> 31u) != 0u;
                        uint _8429 = _8426 ? (_8424 << 4u) : 0u;
                        uint _8430 = min((_8426 ? HEAP_VIEW_SLOT : _8424), NULL_SLOT);
                        uint _8434 = min((_8429 + 528u), 2147483584u) >> 2u;
                        float4 _8447 = asfloat(uint4(heap_ByteAddressBuffer(_8430).Load<uint>(_8434 * 4 + 0), heap_ByteAddressBuffer(_8430).Load<uint>((_8434 + 1u) * 4 + 0), heap_ByteAddressBuffer(_8430).Load<uint>((_8434 + 2u) * 4 + 0), heap_ByteAddressBuffer(_8430).Load<uint>((_8434 + 3u) * 4 + 0)));
                        uint _8454 = min((_8429 + 544u), 2147483584u) >> 2u;
                        float4 _8467 = asfloat(uint4(heap_ByteAddressBuffer(_8430).Load<uint>(_8454 * 4 + 0), heap_ByteAddressBuffer(_8430).Load<uint>((_8454 + 1u) * 4 + 0), heap_ByteAddressBuffer(_8430).Load<uint>((_8454 + 2u) * 4 + 0), heap_ByteAddressBuffer(_8430).Load<uint>((_8454 + 3u) * 4 + 0)));
                        precise float _8472 = _1258 * _8331;
                        precise float _8473 = _1259 * _8329;
                        precise float _8474 = _8473 + _8472;
                        precise float _8475 = _1260 * _8325;
                        precise float _8476 = _8475 + _8474;
                        precise float _8477 = _1261 + _8476;
                        uint _8478 = 580u + _8419;
                        uint _8486 = 584u + _8419;
                        precise float _8494 = _8447.x * _8331;
                        precise float _8495 = _8467.x * _8331;
                        precise float _8496 = _8447.y * _8329;
                        precise float _8497 = _8496 + _8494;
                        precise float _8498 = _8467.y * _8329;
                        precise float _8499 = _8498 + _8495;
                        precise float _8500 = _8447.z * _8325;
                        precise float _8501 = _8500 + _8497;
                        precise float _8502 = _8467.z * _8325;
                        precise float _8503 = _8502 + _8499;
                        precise float _8504 = _8447.w + _8501;
                        precise float _8505 = _8467.w + _8503;
                        precise float _8506 = _8504 * 2.0f;
                        precise float _8507 = _8506 + (-1.0f);
                        precise float _8509 = _8505 * 2.0f;
                        precise float _8510 = _8509 + (-1.0f);
                        uint _8516 = 2147483647u & asuint(_8507);
                        uint _8517 = 2147483647u & asuint(_8510);
                        bool _8519 = (!(abs(_8507) > 1.0f)) ? (!(!(abs(_8510) > 1.0f))) : true;
                        uint _8557;
                        uint _8558;
                        uint _8559;
                        uint _8560;
                        if (_201 ? _8519 : (_7992 ? _8519 : true))
                        {
                            _8557 = 1065353216u;
                            _8558 = 0u;
                            _8559 = 0u;
                            _8560 = 0u;
                        }
                        else
                        {
                            float4 _8536 = heap_Texture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((min((((_205 + 1248u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0))), NULL_SLOT)).SampleLevel(_62, float2(_8504, _8505), 1.0f);
                            precise float _8553 = (-0.89999997615814208984375f) + ((((_8516 | _8517) & 2147483647u) == 0u) ? asfloat(_8516 & _8517) : max(asfloat(_8516), asfloat(_8517)));
                            precise float _8554 = 10.0f * _8553;
                            _8557 = asuint(clamp(_8554, 0.0f, 1.0f));
                            _8558 = asuint(_8536.x);
                            _8559 = asuint(_8536.y);
                            _8560 = asuint(_8536.z);
                        }
                        precise float _8571 = (-0.0f) - asfloat(_8558);
                        precise float _8572 = _8477 * asfloat(_8559);
                        precise float _8573 = _8572 + _8571;
                        bool _8575 = _8004 && (1u == (1u & (_8139 >> 3u)));
                        uint _8580 = (_201 ? (_7931 ? false : _8575) : (_7931 ? false : (_7992 && _8575))) ? 1065353216u : 0u;
                        float _8584 = ((asuint(_8573) & 2147483647u) == 0u) ? 0.0f : max(0.0f, _8573);
                        uint _8588 = _8560 | asuint(_8584);
                        precise float _8593 = (-1.44269502162933349609375f) * (((_8588 & 2147483647u) == 0u) ? asfloat(_8588) : min(asfloat(_8560), _8584));
                        float4 _8594 = heap_Texture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((_1360 >> 2u) * 4 + 0))), NULL_SLOT)).Load(int3(uint2(_99, _143), 0u));
                        float _8596 = _8594.x;
                        uint _8597 = asuint(_8596);
                        precise float _8599 = asfloat(heap_ByteAddressBuffer(_8410).Load<uint>((min(((_8486 < _8419) ? 584u : _8486), 2147483584u) >> 2u) * 4 + 0)) + exp2(_8593);
                        float _8600 = clamp(_8599, 0.0f, 1.0f);
                        precise float _8601 = asfloat(heap_ByteAddressBuffer(_8410).Load<uint>((min(((_8478 < _8419) ? 580u : _8478), 2147483584u) >> 2u) * 4 + 0)) - _8600;
                        uint _8606 = asuint(asfloat(table_lists.Load<uint>((_396 >> 2u) * 4 + 0)));
                        bool _8608 = (_8606 >> 31u) != 0u;
                        uint _8612 = min((_8608 ? HEAP_VIEW_SLOT : _8606), NULL_SLOT);
                        uint _8616 = min(((_8608 ? (_8606 << 4u) : 0u) + 176u), 2147483584u) >> 2u;
                        float4 _8624 = asfloat(uint4(_920, _920, heap_ByteAddressBuffer(_8612).Load<uint>((_8616 + 2u) * 4 + 0), heap_ByteAddressBuffer(_8612).Load<uint>((_8616 + 3u) * 4 + 0)));
                        float _8626 = _8624.w;
                        precise float _8628 = asfloat(_8557) * _8601;
                        precise float _8629 = _8628 + _8600;
                        float _8637 = (((_8580 | _8597) & 2147483647u) == 0u) ? asfloat(_8580 & _8597) : max(asfloat(_8580), _8596);
                        precise float _8638 = _8624.z - _8626;
                        bool _8639 = 0.0f < _8637;
                        precise float _8640 = _8629 * _8638;
                        precise float _8641 = _8640 + _8626;
                        bool _8643 = !_8639;
                        uint _8678;
                        if (_201 ? _8643 : (_7992 ? _8643 : true))
                        {
                            _8678 = asuint(_8641);
                        }
                        else
                        {
                            uint _8650 = asuint(asfloat(table_lists.Load<uint>((_396 >> 2u) * 4 + 0)));
                            bool _8652 = (_8650 >> 31u) != 0u;
                            uint _8656 = min((_8652 ? HEAP_VIEW_SLOT : _8650), NULL_SLOT);
                            uint _8660 = min(((_8652 ? (_8650 << 4u) : 0u) + 192u), 2147483584u) >> 2u;
                            float4 _8668 = asfloat(uint4(_920, _920, heap_ByteAddressBuffer(_8656).Load<uint>((_8660 + 2u) * 4 + 0), heap_ByteAddressBuffer(_8656).Load<uint>((_8660 + 3u) * 4 + 0)));
                            float _8670 = _8668.w;
                            precise float _8671 = _8668.z - _8670;
                            precise float _8672 = _8629 * _8671;
                            precise float _8673 = _8672 + _8670;
                            precise float _8674 = _8673 - _8641;
                            precise float _8675 = _8637 * _8674;
                            precise float _8676 = _8675 + _8641;
                            _8678 = asuint(_8676);
                        }
                        float _8689 = asfloat(_8678);
                        precise float _8690 = (-0.0f) - _8689;
                        precise float _8691 = _8690 * _8689;
                        precise float _8692 = _8691 + 1.0f;
                        uint _8699 = asuint(heap_Buffer_float4(min(asuint(asfloat(table_lists.Load<uint>((_1516 >> 2u) * 4 + 0))), NULL_SLOT)).Load(min((((16256u & (_143 << 7u)) | (127u & _99)) | _1530), 134217727u)).x);
                        float _8708 = sqrt(_8692);
                        precise float _8709 = 0.5f + float(_8699 & 255u);
                        precise float _8710 = 0.5f + float((_8699 >> 8u) & 255u);
                        precise float _8711 = 0.00390625f * _8709;
                        precise float _8712 = 0.00390625f * _8710;
                        precise float _8713 = 0.5f + float((_8699 >> 16u) & 255u);
                        uint _8714 = asuint(_8713);
                        precise float _8715 = _8711 * 2.0f;
                        precise float _8716 = _8715 + (-1.0f);
                        uint _8717 = asuint(_8716);
                        precise float _8718 = _8712 * 2.0f;
                        precise float _8719 = _8718 + (-1.0f);
                        precise float _8721 = 0.00390625f * _8713;
                        bool _8725 = abs(_8716) > abs(_8719);
                        bool _8727 = _201 ? _8725 : (_7992 && _8725);
                        precise float _8728 = 1.0f / _8716;
                        precise float _8732 = _8719 * asfloat(_8727 ? asuint(_8728) : _8714);
                        uint _8734 = _8727 ? asuint(_8732) : asuint(_8719);
                        float _8735 = asfloat(_8734);
                        precise float _8736 = 0.785398185253143310546875f * _8735;
                        bool _8739 = !_8725;
                        bool _8741 = _201 ? _8739 : (_7992 && _8739);
                        precise float _8742 = 1.0f / _8735;
                        precise float _8746 = _8716 * asfloat(_8741 ? asuint(_8742) : _8516);
                        precise float _8750 = asfloat(_8741 ? asuint(_8746) : _8717) * (-0.785398185253143310546875f);
                        precise float _8751 = _8750 + 1.57079637050628662109375f;
                        float _8779 = asfloat(_8741 ? asuint(_8751) : (_8727 ? asuint(_8736) : _8714));
                        precise float _8780 = 0.15915493667125701904296875f * _8779;
                        precise float _8781 = 255.0f * _8140.w;
                        precise float _8782 = 255.0f * _8140.z;
                        precise float _8786 = (-0.0f) - trunc(_8780);
                        precise float _8787 = _8779 * 0.15915493667125701904296875f;
                        precise float _8788 = _8787 + _8786;
                        precise float _8790 = _8788 - round(_8788);
                        float _8792 = (_8788 == 0.0f) ? _8788 : _8790;
                        precise float _8793 = _8792 * 6.283185482025146484375f;
                        float _8795 = abs(_8792);
                        float4 _8805 = heap_Texture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((_1622 >> 2u) * 4 + 0))), NULL_SLOT)).Load(int3(uint2(_99, _143), 0u));
                        float _8811 = _8805.w;
                        uint _8812 = asuint(_8811);
                        uint _8820 = asuint(asfloat(table_lists.Load<uint>((_1675 >> 2u) * 4 + 0)));
                        bool _8822 = (_8820 >> 31u) != 0u;
                        uint _8825 = _8822 ? (_8820 << 4u) : 0u;
                        uint _8826 = min((_8822 ? HEAP_VIEW_SLOT : _8820), NULL_SLOT);
                        uint _8830 = min((_8825 + 208u), 2147483584u) >> 2u;
                        float3 _8840 = asfloat(uint3(heap_ByteAddressBuffer(_8826).Load<uint>(_8830 * 4 + 0), heap_ByteAddressBuffer(_8826).Load<uint>((_8830 + 1u) * 4 + 0), heap_ByteAddressBuffer(_8826).Load<uint>((_8830 + 2u) * 4 + 0)));
                        uint _8846 = min((_8825 + 224u), 2147483584u) >> 2u;
                        float3 _8856 = asfloat(uint3(heap_ByteAddressBuffer(_8826).Load<uint>(_8846 * 4 + 0), heap_ByteAddressBuffer(_8826).Load<uint>((_8846 + 1u) * 4 + 0), heap_ByteAddressBuffer(_8826).Load<uint>((_8846 + 2u) * 4 + 0)));
                        float _8860 = asfloat(_8741 ? _8734 : _8717);
                        precise float _8861 = _8860 * ((_8795 == 0.5f) ? 0.0f : sin(_8793));
                        precise float _8862 = _8860 * ((_8795 == 0.25f) ? 0.0f : cos(_8793));
                        precise float _8863 = _8708 * _8861;
                        precise float _8864 = _8708 * _8862;
                        precise float _8865 = _8863 * _8863;
                        precise float _8866 = _8864 * _8864;
                        precise float _8867 = _8866 + _8865;
                        precise float _8868 = _8856.x * _8863;
                        precise float _8869 = 1.0f - _8867;
                        precise float _8870 = _8840.x * _8864;
                        precise float _8871 = _8870 + _8868;
                        float _8872 = sqrt(_8869);
                        precise float _8873 = _8856.y * _8863;
                        precise float _8874 = _8856.z * _8863;
                        precise float _8875 = _8840.y * _8864;
                        precise float _8876 = _8875 + _8873;
                        precise float _8877 = _8840.z * _8864;
                        precise float _8878 = _8877 + _8874;
                        precise float _8879 = _1739 * _8872;
                        precise float _8880 = _8879 + _8871;
                        uint _8881 = asuint(_8880);
                        precise float _8882 = _8872 * _1743;
                        precise float _8883 = _8882 + _8876;
                        uint _8884 = asuint(_8883);
                        precise float _8885 = 255.0f * heap_Texture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((_1596 >> 2u) * 4 + 0))), NULL_SLOT)).Load(int3(uint2(_99, _143), 0u)).w;
                        precise float _8888 = _1750 * _8872;
                        precise float _8889 = _8888 + _8878;
                        uint _8890 = asuint(_8889);
                        uint _8893 = 31u & uint(_8885);
                        bool _8894 = 0u != _8893;
                        bool _8895 = !_8894;
                        uint _9078;
                        if (_201 ? _8895 : (_7992 ? _8895 : true))
                        {
                            _9078 = 0u;
                        }
                        else
                        {
                            bool _8898 = 1u != _8893;
                            bool _8899 = !_8898;
                            uint _33759;
                            if (_201 ? _8899 : (_7992 ? _8899 : true))
                            {
                                _33759 = 1u;
                            }
                            else
                            {
                                bool _8902 = 2u != _8893;
                                bool _8903 = !_8902;
                                uint _33758;
                                if (_201 ? _8903 : (_7992 ? _8903 : true))
                                {
                                    _33758 = 4u;
                                }
                                else
                                {
                                    bool _8906 = 3u != _8893;
                                    bool _8907 = !_8906;
                                    uint _33757;
                                    if (_201 ? _8907 : (_7992 ? _8907 : true))
                                    {
                                        _33757 = 2u;
                                    }
                                    else
                                    {
                                        bool _8910 = 4u != _8893;
                                        bool _8911 = !_8910;
                                        uint _33756;
                                        if (_201 ? _8911 : (_7992 ? _8911 : true))
                                        {
                                            _33756 = 64u;
                                        }
                                        else
                                        {
                                            bool _8914 = 5u != _8893;
                                            bool _8915 = !_8914;
                                            uint _33755;
                                            if (_201 ? _8915 : (_7992 ? _8915 : true))
                                            {
                                                _33755 = 16u;
                                            }
                                            else
                                            {
                                                bool _8918 = 6u != _8893;
                                                bool _8919 = !_8918;
                                                uint _33754;
                                                if (_201 ? _8919 : (_7992 ? _8919 : true))
                                                {
                                                    _33754 = 128u;
                                                }
                                                else
                                                {
                                                    bool _8922 = 7u != _8893;
                                                    bool _8923 = !_8922;
                                                    uint _33753;
                                                    if (_201 ? _8923 : (_7992 ? _8923 : true))
                                                    {
                                                        _33753 = 8u;
                                                    }
                                                    else
                                                    {
                                                        bool _8926 = 8u != _8893;
                                                        bool _8927 = !_8926;
                                                        uint _33752;
                                                        if (_201 ? _8927 : (_7992 ? _8927 : true))
                                                        {
                                                            _33752 = 4096u;
                                                        }
                                                        else
                                                        {
                                                            bool _8930 = 9u != _8893;
                                                            bool _8931 = !_8930;
                                                            uint _33751;
                                                            if (_201 ? _8931 : (_7992 ? _8931 : true))
                                                            {
                                                                _33751 = 512u;
                                                            }
                                                            else
                                                            {
                                                                bool _8934 = 10u != _8893;
                                                                bool _8935 = !_8934;
                                                                uint _33750;
                                                                if (_201 ? _8935 : (_7992 ? _8935 : true))
                                                                {
                                                                    _33750 = 16384u;
                                                                }
                                                                else
                                                                {
                                                                    bool _8938 = 11u != _8893;
                                                                    bool _8939 = !_8938;
                                                                    uint _33749;
                                                                    if (_201 ? _8939 : (_7992 ? _8939 : true))
                                                                    {
                                                                        _33749 = 32768u;
                                                                    }
                                                                    else
                                                                    {
                                                                        bool _8942 = 12u != _8893;
                                                                        bool _8943 = !_8942;
                                                                        uint _33748;
                                                                        if (_201 ? _8943 : (_7992 ? _8943 : true))
                                                                        {
                                                                            _33748 = 98304u;
                                                                        }
                                                                        else
                                                                        {
                                                                            bool _8946 = 28u != _8893;
                                                                            bool _8947 = !_8946;
                                                                            uint _33747;
                                                                            if (_201 ? _8947 : (_7992 ? _8947 : true))
                                                                            {
                                                                                _33747 = 262144u;
                                                                            }
                                                                            else
                                                                            {
                                                                                bool _8950 = 29u != _8893;
                                                                                bool _8951 = !_8950;
                                                                                uint _33746;
                                                                                if (_201 ? _8951 : (_7992 ? _8951 : true))
                                                                                {
                                                                                    _33746 = 8224u;
                                                                                }
                                                                                else
                                                                                {
                                                                                    bool _8954 = 13u != _8893;
                                                                                    bool _8955 = !_8954;
                                                                                    uint _33745;
                                                                                    if (_201 ? _8955 : (_7992 ? _8955 : true))
                                                                                    {
                                                                                        _33745 = 5u;
                                                                                    }
                                                                                    else
                                                                                    {
                                                                                        bool _8958 = 14u != _8893;
                                                                                        bool _8959 = !_8958;
                                                                                        uint _33744;
                                                                                        if (_201 ? _8959 : (_7992 ? _8959 : true))
                                                                                        {
                                                                                            _33744 = 32769u;
                                                                                        }
                                                                                        else
                                                                                        {
                                                                                            bool _8962 = 15u != _8893;
                                                                                            bool _8963 = !_8962;
                                                                                            uint _33743;
                                                                                            if (_201 ? _8963 : (_7992 ? _8963 : true))
                                                                                            {
                                                                                                _33743 = 98305u;
                                                                                            }
                                                                                            else
                                                                                            {
                                                                                                bool _8966 = 16u != _8893;
                                                                                                bool _8967 = !_8966;
                                                                                                uint _33742;
                                                                                                if (_201 ? _8967 : (_7992 ? _8967 : true))
                                                                                                {
                                                                                                    _33742 = 3u;
                                                                                                }
                                                                                                else
                                                                                                {
                                                                                                    bool _8970 = 17u != _8893;
                                                                                                    bool _8971 = !_8970;
                                                                                                    uint _33741;
                                                                                                    if (_201 ? _8971 : (_7992 ? _8971 : true))
                                                                                                    {
                                                                                                        _33741 = 4097u;
                                                                                                    }
                                                                                                    else
                                                                                                    {
                                                                                                        bool _8974 = 18u != _8893;
                                                                                                        bool _8975 = !_8974;
                                                                                                        uint _33740;
                                                                                                        if (_201 ? _8975 : (_7992 ? _8975 : true))
                                                                                                        {
                                                                                                            _33740 = 12u;
                                                                                                        }
                                                                                                        else
                                                                                                        {
                                                                                                            bool _8978 = 19u != _8893;
                                                                                                            bool _8979 = !_8978;
                                                                                                            uint _33739;
                                                                                                            if (_201 ? _8979 : (_7992 ? _8979 : true))
                                                                                                            {
                                                                                                                _33739 = 44u;
                                                                                                            }
                                                                                                            else
                                                                                                            {
                                                                                                                bool _8982 = 20u != _8893;
                                                                                                                bool _8983 = !_8982;
                                                                                                                uint _33738;
                                                                                                                if (_201 ? _8983 : (_7992 ? _8983 : true))
                                                                                                                {
                                                                                                                    _33738 = 10u;
                                                                                                                }
                                                                                                                else
                                                                                                                {
                                                                                                                    bool _8986 = 21u != _8893;
                                                                                                                    bool _8987 = !_8986;
                                                                                                                    uint _33737;
                                                                                                                    if (_201 ? _8987 : (_7992 ? _8987 : true))
                                                                                                                    {
                                                                                                                        _33737 = 1058u;
                                                                                                                    }
                                                                                                                    else
                                                                                                                    {
                                                                                                                        bool _8990 = 22u != _8893;
                                                                                                                        bool _8991 = !_8990;
                                                                                                                        uint _33736;
                                                                                                                        if (_201 ? _8991 : (_7992 ? _8991 : true))
                                                                                                                        {
                                                                                                                            _33736 = 1570u;
                                                                                                                        }
                                                                                                                        else
                                                                                                                        {
                                                                                                                            bool _8994 = 23u != _8893;
                                                                                                                            bool _8995 = !_8994;
                                                                                                                            uint _33735;
                                                                                                                            if (_201 ? _8995 : (_7992 ? _8995 : true))
                                                                                                                            {
                                                                                                                                _33735 = 576u;
                                                                                                                            }
                                                                                                                            else
                                                                                                                            {
                                                                                                                                bool _8998 = 24u != _8893;
                                                                                                                                uint _9001 = (_201 ? _8998 : (_7992 && _8998)) ? 33280u : 32832u;
                                                                                                                                bool _9002 = 25u != _8893;
                                                                                                                                bool _9004 = _8998 && _9002;
                                                                                                                                bool _9006 = _201 ? _9004 : (_7992 && _9004);
                                                                                                                                bool _9035 = _8004 && (_8894 && (_8898 && (_8902 && (_8906 && (_8910 && (_8914 && (_8918 && (_8922 && (_8926 && (_8930 && (_8934 && (_8938 && (_8942 && (_8946 && (_8950 && (_8954 && (_8958 && (_8962 && (_8966 && (_8970 && (_8974 && (_8978 && (_8982 && (_8986 && (_8990 && (_8994 && (_8998 && (_9002 && (27u == _8893)))))))))))))))))))))))))))));
                                                                                                                                bool _9071 = _8004 && (_8894 && (_8898 && (_8902 && (_8906 && (_8910 && (_8914 && (_8918 && (_8922 && (_8926 && (_8930 && (_8934 && (_8938 && (_8942 && (_8946 && (_8950 && (_8954 && (_8958 && (_8962 && (_8966 && (_8970 && (_8974 && (_8978 && (_8982 && (_8986 && (_8990 && (_8994 && (_8998 && (_9002 && (26u != _8893)))))))))))))))))))))))))))));
                                                                                                                                _33735 = _9006 ? ((_201 ? (_7931 ? false : _9071) : (_7931 ? false : (_7992 && _9071))) ? (_9006 ? ((_201 ? (_7931 ? false : _9035) : (_7931 ? false : (_7992 && _9035))) ? 135184u : 0u) : _9001) : 135168u) : _9001;
                                                                                                                            }
                                                                                                                            _33736 = _33735;
                                                                                                                        }
                                                                                                                        _33737 = _33736;
                                                                                                                    }
                                                                                                                    _33738 = _33737;
                                                                                                                }
                                                                                                                _33739 = _33738;
                                                                                                            }
                                                                                                            _33740 = _33739;
                                                                                                        }
                                                                                                        _33741 = _33740;
                                                                                                    }
                                                                                                    _33742 = _33741;
                                                                                                }
                                                                                                _33743 = _33742;
                                                                                            }
                                                                                            _33744 = _33743;
                                                                                        }
                                                                                        _33745 = _33744;
                                                                                    }
                                                                                    _33746 = _33745;
                                                                                }
                                                                                _33747 = _33746;
                                                                            }
                                                                            _33748 = _33747;
                                                                        }
                                                                        _33749 = _33748;
                                                                    }
                                                                    _33750 = _33749;
                                                                }
                                                                _33751 = _33750;
                                                            }
                                                            _33752 = _33751;
                                                        }
                                                        _33753 = _33752;
                                                    }
                                                    _33754 = _33753;
                                                }
                                                _33755 = _33754;
                                            }
                                            _33756 = _33755;
                                        }
                                        _33757 = _33756;
                                    }
                                    _33758 = _33757;
                                }
                                _33759 = _33758;
                            }
                            _9078 = _33759;
                        }
                        precise float _9079 = _8111 + (-1.0f);
                        float _9080 = float(int(_99));
                        precise float _9081 = asfloat(heap_ByteAddressBuffer(_8028).Load<uint>((min(((_8112 < _8037) ? 72u : _8112), 2147483584u) >> 2u) * 4 + 0)) + (-1.0f);
                        float _9082 = float(int(_143));
                        uint _9088 = min(asuint(asfloat(table_lists.Load<uint>((_1609 >> 2u) * 4 + 0))), NULL_SLOT);
                        uint _9100 = uint(int(_9079));
                        uint _9101 = uint(int(_9081));
                        bool _9102 = _8004 && (_9080 == _9079);
                        uint _9107 = (_201 ? (_7931 ? false : _9102) : (_7931 ? false : (_7992 && _9102))) ? 4294967295u : 1u;
                        uint _9110 = (int(_143) < int(0u)) ? _143 : 0u;
                        uint _9112 = (int(_143) > int(0u)) ? _143 : 0u;
                        uint _9114 = (int(_9112) < int(_9101)) ? _9112 : _9101;
                        precise float _9117 = 0.5f + _9082;
                        precise float _9118 = 0.5f + _9080;
                        uint _9119 = _9107 + _99;
                        bool _9120 = _8004 && (_9082 == _9081);
                        uint _9125 = (_201 ? (_7931 ? false : _9120) : (_7931 ? false : (_7992 && _9120))) ? 4294967295u : 1u;
                        precise float _9127 = _8211 - asfloat(2147483647u & asuint(heap_Texture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((_1609 >> 2u) * 4 + 0))), NULL_SLOT)).Load(int3(uint2(_99, _143), 0u)).x));
                        precise float _9128 = _8135 * _9117;
                        precise float _9129 = _8127 * _9118;
                        uint _9131 = (int(_9119) < int(0u)) ? _9119 : 0u;
                        uint _9133 = (int(_9119) > int(0u)) ? _9119 : 0u;
                        uint _9135 = (int(_9133) < int(_9100)) ? _9133 : _9100;
                        uint _9138 = _9125 + _143;
                        uint _9140 = (int(_99) < int(0u)) ? _99 : 0u;
                        uint _9142 = (int(_99) > int(0u)) ? _99 : 0u;
                        uint _9144 = (int(_9142) < int(_9100)) ? _9142 : _9100;
                        float _9147 = float(int(_9125));
                        float _9148 = float(int(_9107));
                        precise float _9149 = _9128 * (-2.0f);
                        precise float _9150 = _9149 + 1.0f;
                        uint _9152 = (int(_9138) < int(0u)) ? _9138 : 0u;
                        uint _9154 = (int(_9138) > int(0u)) ? _9138 : 0u;
                        uint _9156 = (int(_9154) < int(_9101)) ? _9154 : _9101;
                        precise float _9162 = _9147 + _9147;
                        precise float _9163 = 1.0f / _9127;
                        precise float _9164 = 0.0f * _8135;
                        precise float _9165 = _9164 + _9150;
                        float4 _9169 = heap_Texture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((_1892 >> 2u) * 4 + 0))), NULL_SLOT)).Load(int3(uint2(_99, _143), 0u));
                        uint _9179 = asuint(asfloat(table_lists.Load<uint>((_107 >> 2u) * 4 + 0)));
                        uint _9180 = min(_9179, NULL_SLOT);
                        uint _9189 = asuint(asfloat(view_shifts.Load<uint>((min((min(_9179, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                        uint _9190 = 8u + _9189;
                        float _9197 = asfloat(heap_ByteAddressBuffer(_9180).Load<uint>((min(((_9190 < _9189) ? 8u : _9190), 2147483584u) >> 2u) * 4 + 0));
                        uint _9198 = 16u + _9189;
                        float _9205 = asfloat(heap_ByteAddressBuffer(_9180).Load<uint>((min(((_9198 < _9189) ? 16u : _9198), 2147483584u) >> 2u) * 4 + 0));
                        uint _9206 = 20u + _9189;
                        float _9213 = asfloat(heap_ByteAddressBuffer(_9180).Load<uint>((min(((_9206 < _9189) ? 20u : _9206), 2147483584u) >> 2u) * 4 + 0));
                        uint _9214 = 24u + _9189;
                        float _9221 = asfloat(heap_ByteAddressBuffer(_9180).Load<uint>((min(((_9214 < _9189) ? 24u : _9214), 2147483584u) >> 2u) * 4 + 0));
                        uint _9222 = 28u + _9189;
                        float _9229 = asfloat(heap_ByteAddressBuffer(_9180).Load<uint>((min(((_9222 < _9189) ? 28u : _9222), 2147483584u) >> 2u) * 4 + 0));
                        uint _9230 = 32u + _9189;
                        float _9237 = asfloat(heap_ByteAddressBuffer(_9180).Load<uint>((min(((_9230 < _9189) ? 32u : _9230), 2147483584u) >> 2u) * 4 + 0));
                        uint _9238 = 36u + _9189;
                        float _9245 = asfloat(heap_ByteAddressBuffer(_9180).Load<uint>((min(((_9238 < _9189) ? 36u : _9238), 2147483584u) >> 2u) * 4 + 0));
                        precise float _9246 = (-0.0f) - _9162;
                        precise float _9247 = _8135 * _9246;
                        precise float _9248 = _9247 + _9150;
                        precise float _9249 = _9129 * 2.0f;
                        precise float _9250 = _9249 + (-1.0f);
                        precise float _9251 = _9148 + _9148;
                        precise float _9252 = _8127 * _9251;
                        precise float _9253 = _9252 + _9250;
                        precise float _9254 = (-0.0f) - _8127;
                        precise float _9255 = 0.0f * _9254;
                        precise float _9256 = _9255 + _9250;
                        precise float _9257 = _9213 * _9248;
                        precise float _9258 = _9237 * _9248;
                        precise float _9259 = _8092 * _9248;
                        precise float _9260 = _9197 * _9163;
                        precise float _9261 = _9237 * _9165;
                        precise float _9262 = _9205 * _9256;
                        precise float _9263 = _9262 + _9257;
                        precise float _9264 = _9229 * _9256;
                        precise float _9265 = _9264 + _9258;
                        precise float _9266 = _8084 * _9256;
                        precise float _9267 = _9266 + _9259;
                        precise float _9268 = _8284 * _9260;
                        precise float _9269 = _9268 + 0.0f;
                        precise float _9270 = _8316 * _9260;
                        precise float _9271 = _9270 + 0.0f;
                        precise float _9272 = _8304 * _9260;
                        precise float _9273 = _9272 + 0.0f;
                        precise float _9274 = _9213 * _9165;
                        precise float _9275 = _8092 * _9165;
                        precise float _9276 = _9229 * _9253;
                        precise float _9277 = _9276 + _9261;
                        precise float _9278 = _8100 + _9267;
                        precise float _9279 = _9205 * _9253;
                        precise float _9280 = _9279 + _9274;
                        precise float _9281 = _8084 * _9253;
                        precise float _9282 = _9281 + _9275;
                        precise float _9283 = _9221 + _9263;
                        precise float _9284 = _9221 + _9280;
                        precise float _9286 = _8211 - abs(heap_Texture2D_float4(_9088).Load(int3(uint2((int(_9131) > int(_9135)) ? _9131 : _9135, (int(_9110) > int(_9114)) ? _9110 : _9114), 0u)).x);
                        precise float _9287 = _9245 + _9277;
                        precise float _9289 = _8211 - abs(heap_Texture2D_float4(_9088).Load(int3(uint2((int(_9140) > int(_9144)) ? _9140 : _9144, (int(_9152) > int(_9156)) ? _9152 : _9156), 0u)).x);
                        precise float _9290 = 255.0f * _9169.x;
                        precise float _9291 = 255.0f * _9169.y;
                        precise float _9292 = 1.0f / _9286;
                        precise float _9293 = 255.0f * _9169.z;
                        precise float _9294 = _8100 + _9282;
                        precise float _9297 = 1.0f / _9289;
                        uint _9300 = (uint(_9291) << 8u) | uint(_9290);
                        precise float _9301 = _9197 * _9292;
                        precise float _9302 = _9245 + _9265;
                        precise float _9305 = _9197 * _9297;
                        precise float _9307 = (-0.0f) - _9273;
                        precise float _9308 = _9301 * _9294;
                        precise float _9309 = _9308 + _9307;
                        precise float _9312 = (-0.0f) - _9269;
                        precise float _9313 = _9305 * _9283;
                        precise float _9314 = _9313 + _9312;
                        precise float _9315 = _9301 * _9284;
                        precise float _9316 = _9315 + _9312;
                        precise float _9318 = _9305 * _9278;
                        precise float _9319 = _9318 + _9307;
                        precise float _9320 = (-0.0f) - _9271;
                        precise float _9321 = _9301 * _9287;
                        precise float _9322 = _9321 + _9320;
                        precise float _9323 = _9309 * _9314;
                        precise float _9324 = _9305 * _9302;
                        precise float _9325 = _9324 + _9320;
                        precise float _9326 = 0.00024420025874860584735870361328125f * float(4095u & _9300);
                        precise float _9327 = _9322 * _9319;
                        precise float _9328 = (-0.0f) - _9323;
                        precise float _9329 = _9316 * _9319;
                        precise float _9330 = _9329 + _9328;
                        precise float _9332 = _9316 * _9325;
                        precise float _9333 = _9326 * 2.0f;
                        precise float _9334 = _9333 + (-1.0f);
                        precise float _9335 = (-0.0f) - _9327;
                        precise float _9336 = _9309 * _9325;
                        precise float _9337 = _9336 + _9335;
                        precise float _9338 = _9330 * _9330;
                        precise float _9339 = 0.00024420025874860584735870361328125f * float((((uint(_9293) << 16u) | _9300) >> 12u) & 4095u);
                        precise float _9340 = (-0.0f) - _9332;
                        precise float _9341 = _9322 * _9314;
                        precise float _9342 = _9341 + _9340;
                        precise float _9343 = _9337 * _9337;
                        precise float _9344 = _9343 + _9338;
                        precise float _9345 = _9339 * 2.0f;
                        precise float _9346 = _9345 + (-1.0f);
                        precise float _9348 = 1.0f - abs(_9334);
                        precise float _9349 = _9342 * _9342;
                        precise float _9350 = _9349 + _9344;
                        precise float _9353 = _9348 - abs(_9346);
                        float _9354 = rsqrt(_9350);
                        precise float _9355 = (-0.0f) - _9353;
                        float _9361 = clamp(((asuint(_9355) & 2147483647u) == 0u) ? _9355 : max(_9355, _9355), 0.0f, 1.0f);
                        bool _9362 = _8004 && (0.0f <= _9346);
                        precise float _9367 = (-0.0f) - _9361;
                        precise float _9371 = _9354 * _9330;
                        precise float _9372 = _9354 * _9337;
                        precise float _9373 = _9346 + ((_201 ? (_7931 ? false : _9362) : (_7931 ? false : (_7992 && _9362))) ? _9367 : _9361);
                        bool _9374 = _8004 && (_9107 != _9125);
                        precise float _9381 = _9354 * _9342;
                        precise float _9382 = _9373 * _9373;
                        float _9383 = asfloat((_201 ? (_7931 ? false : _9374) : (_7931 ? false : (_7992 && _9374))) ? 3212836864u : 1065353216u);
                        precise float _9384 = _9383 * _9371;
                        bool _9385 = _8004 && (0.0f <= _9334);
                        precise float _9391 = _9383 * _9372;
                        precise float _9392 = _9383 * _9381;
                        precise float _9393 = _9384 * _9384;
                        precise float _9394 = _9334 + ((_201 ? (_7931 ? false : _9385) : (_7931 ? false : (_7992 && _9385))) ? _9367 : _9361);
                        precise float _9395 = 1.0f - _9169.w;
                        uint _9396 = asuint(_9395);
                        precise float _9397 = _9391 * _9391;
                        precise float _9398 = _9397 + _9393;
                        precise float _9399 = _9394 * _9394;
                        precise float _9400 = _9399 + _9382;
                        precise float _9401 = _9392 * _9392;
                        precise float _9402 = _9401 + _9398;
                        precise float _9403 = _9353 * _9353;
                        precise float _9404 = _9403 + _9400;
                        float _9405 = rsqrt(_9402);
                        float _9406 = rsqrt(_9404);
                        precise float _9407 = _9394 * _9406;
                        uint _9408 = asuint(_9407);
                        precise float _9409 = _9373 * _9406;
                        uint _9410 = asuint(_9409);
                        precise float _9411 = _9353 * _9406;
                        uint _9412 = asuint(_9411);
                        precise float _9413 = _9405 * _9391;
                        precise float _9414 = _9405 * _9384;
                        precise float _9415 = _9405 * _9392;
                        bool _9417 = 0u == (128u & _9078);
                        bool _9418 = !_9417;
                        uint _10308;
                        uint _10309;
                        uint _10310;
                        uint _10311;
                        uint _10312;
                        uint _10313;
                        if (_201 ? _9418 : (_7992 ? _9418 : true))
                        {
                            _10308 = _9078;
                            _10309 = 0u;
                            _10310 = _8812;
                            _10311 = _8339;
                            _10312 = _8337;
                            _10313 = _8335;
                        }
                        else
                        {
                            uint _9433 = 9216u & _9078;
                            float4 _9434 = heap_Texture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((min((((_205 + 1856u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0))), NULL_SLOT)).Load(int3(uint2(_99, _143), 0u));
                            float _9436 = _9434.x;
                            uint _9437 = asuint(_9436);
                            float _9439 = _9434.z;
                            float _9441 = _9434.w;
                            bool _9443 = 0u == _9433;
                            bool _9444 = !_9443;
                            uint _9693;
                            uint _9694;
                            uint _9695;
                            uint _9696;
                            uint _9697;
                            uint _9698;
                            if (_201 ? _9444 : (_7992 ? _9444 : true))
                            {
                                _9693 = _9078;
                                _9694 = asuint(_8805.y);
                                _9695 = asuint(_8805.z);
                                _9696 = _8143;
                                _9697 = _9433;
                                _9698 = _8812;
                            }
                            else
                            {
                                uint _9447 = 5u & _9078;
                                bool _9448 = 5u != _9447;
                                bool _9449 = !_9448;
                                uint _33713;
                                uint _33715;
                                uint _33717;
                                uint _33719;
                                uint _33721;
                                uint _33723;
                                if (_201 ? _9449 : (_7992 ? _9449 : true))
                                {
                                    _33713 = _9078;
                                    _33715 = 0u;
                                    _33717 = _9447;
                                    _33719 = _8143;
                                    _33721 = 0u;
                                    _33723 = _8812;
                                }
                                else
                                {
                                    uint _9453 = 3u & _9078;
                                    uint _9454 = 4097u & _9078;
                                    bool _9455 = 32769u != (32769u & _9078);
                                    bool _9456 = 3u != _9453;
                                    bool _9457 = 4097u != _9454;
                                    bool _9460 = _9455 ? (_9456 ? (!_9457) : true) : true;
                                    uint _33712;
                                    uint _33714;
                                    uint _33716;
                                    uint _33718;
                                    uint _33720;
                                    uint _33722;
                                    if (_201 ? _9460 : (_7992 ? _9460 : true))
                                    {
                                        _33712 = _9078;
                                        _33714 = 0u;
                                        _33716 = _9453;
                                        _33718 = _9454;
                                        _33720 = 0u;
                                        _33722 = _8812;
                                    }
                                    else
                                    {
                                        bool _9464 = 12u == (12u & _9078);
                                        bool _9465 = !_9464;
                                        uint _9551;
                                        uint _9552;
                                        if (_201 ? _9465 : (_7992 ? _9465 : true))
                                        {
                                            _9551 = _9453;
                                            _9552 = 0u;
                                        }
                                        else
                                        {
                                            bool _9471 = !(1u == (1u & (_9078 >> 5u)));
                                            uint _9535;
                                            if (_201 ? _9471 : (_7992 ? _9471 : true))
                                            {
                                                _9535 = 0u;
                                            }
                                            else
                                            {
                                                precise float _9474 = 255.0f * _9439;
                                                precise float _9475 = 255.0f * _9441;
                                                bool _9480 = 32767u < ((uint(_9475) << 8u) + uint(_9474));
                                                bool _9481 = !_9480;
                                                uint _9508;
                                                if (_201 ? _9481 : (_7992 ? _9481 : true))
                                                {
                                                    _9508 = 0u;
                                                }
                                                else
                                                {
                                                    uint _9488 = asuint(asfloat(table_lists.Load<uint>((_871 >> 2u) * 4 + 0)));
                                                    uint _9489 = min(_9488, NULL_SLOT);
                                                    uint _9498 = asuint(asfloat(view_shifts.Load<uint>((min((min(_9488, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                                                    uint _9499 = 1504u + _9498;
                                                    _9508 = asuint(asfloat(heap_ByteAddressBuffer(_9489).Load<uint>((min(((_9499 < _9498) ? 1504u : _9499), 2147483584u) >> 2u) * 4 + 0)));
                                                }
                                                uint _33734;
                                                if (_201 ? _9480 : (_7992 ? _9480 : true))
                                                {
                                                    _33734 = _9508;
                                                }
                                                else
                                                {
                                                    uint _9515 = asuint(asfloat(table_lists.Load<uint>((_871 >> 2u) * 4 + 0)));
                                                    uint _9516 = min(_9515, NULL_SLOT);
                                                    uint _9525 = asuint(asfloat(view_shifts.Load<uint>((min((min(_9515, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                                                    uint _9526 = 1508u + _9525;
                                                    _33734 = asuint(asfloat(heap_ByteAddressBuffer(_9516).Load<uint>((min(((_9526 < _9525) ? 1508u : _9526), 2147483584u) >> 2u) * 4 + 0)));
                                                }
                                                _9535 = _33734;
                                            }
                                            bool _9545 = _8004 && (_9417 && (_9443 && (_9448 && (_9455 && (_9456 && (_9457 && (_9464 && (0.0f < _8811))))))));
                                            _9551 = (_201 ? (_7931 ? false : _9545) : (_7931 ? false : (_7992 && _9545))) ? (16u | _9078) : _9078;
                                            _9552 = _9535;
                                        }
                                        uint _9683;
                                        uint _9684;
                                        uint _9685;
                                        uint _9686;
                                        if (_201 ? _9464 : (_7992 ? _9464 : true))
                                        {
                                            _9683 = _9551;
                                            _9684 = _9454;
                                            _9685 = _9552;
                                            _9686 = _8812;
                                        }
                                        else
                                        {
                                            uint _9555 = 10u & _9078;
                                            bool _9556 = 10u == _9555;
                                            bool _9558 = _201 ? _9556 : (_7992 && _9556);
                                            uint _9559 = 16u | _9078;
                                            bool _9561 = 0.0f < _8811;
                                            bool _9570 = _8004 && (_9417 && (_9443 && (_9448 && (_9455 && (_9456 && (_9457 && (_9464 ? false : (_9556 && _9561))))))));
                                            uint _33724;
                                            uint _33725;
                                            uint _33727;
                                            if (_201 ? _9556 : (_7992 ? _9556 : true))
                                            {
                                                _33724 = _9558 ? ((_201 ? (_7931 ? false : _9570) : (_7931 ? false : (_7992 && _9570))) ? (_9558 ? _9559 : _9555) : _9078) : _9551;
                                                _33725 = _9454;
                                                _33727 = _8812;
                                            }
                                            else
                                            {
                                                uint _9579 = 32832u & _9078;
                                                bool _9580 = 32832u != _9579;
                                                bool _9581 = !_9580;
                                                uint _9677;
                                                uint _9678;
                                                uint _9679;
                                                if (_201 ? _9581 : (_7992 ? _9581 : true))
                                                {
                                                    _9677 = _9078;
                                                    _9678 = 0u;
                                                    _9679 = _9454;
                                                }
                                                else
                                                {
                                                    uint _9584 = 4096u & _9078;
                                                    bool _9585 = 0u == _9584;
                                                    bool _9586 = !_9585;
                                                    uint _9649;
                                                    uint _9650;
                                                    uint _9651;
                                                    if (_201 ? _9586 : (_7992 ? _9586 : true))
                                                    {
                                                        _9649 = _9584;
                                                        _9650 = _9579;
                                                        _9651 = _9454;
                                                    }
                                                    else
                                                    {
                                                        uint _9589 = 16u & _9078;
                                                        bool _9590 = 0u == _9589;
                                                        bool _9591 = !_9590;
                                                        uint _9622;
                                                        uint _9623;
                                                        uint _9624;
                                                        if (_201 ? _9591 : (_7992 ? _9591 : true))
                                                        {
                                                            _9622 = _9589;
                                                            _9623 = _9579;
                                                            _9624 = _9454;
                                                        }
                                                        else
                                                        {
                                                            uint _9594 = 16897u & _9078;
                                                            bool _9595 = 0u == _9594;
                                                            bool _9598 = _201 ? _9595 : (_7992 && _9595);
                                                            bool _9613 = _8004 && (_9417 && (_9443 && (_9448 && (_9455 && (_9456 && (_9457 && (_9464 ? false : (_9556 ? false : (_9580 && (_9585 && (_9590 && (_9595 && ((0u != _9078) && _9561)))))))))))));
                                                            bool _9617 = _201 ? (_7931 ? false : _9613) : (_7931 ? false : (_7992 && _9613));
                                                            _9622 = _9598 ? (_9617 ? _8812 : 0u) : 0u;
                                                            _9623 = _9598 ? (_9617 ? (_9598 ? _9559 : _9078) : _9078) : _9078;
                                                            _9624 = _9594;
                                                        }
                                                        uint _33731;
                                                        uint _33732;
                                                        uint _33733;
                                                        if (_201 ? _9590 : (_7992 ? _9590 : true))
                                                        {
                                                            _33731 = _9622;
                                                            _33732 = _9623;
                                                            _33733 = _9624;
                                                        }
                                                        else
                                                        {
                                                            bool _9627 = 27u == _8893;
                                                            bool _9629 = _201 ? _9627 : (_7992 && _9627);
                                                            precise float _9630 = 255.0f * _8811;
                                                            precise float _9644 = 0.066666670143604278564453125f * asfloat(_9629 ? asuint(float((_9629 ? (((_9629 ? uint(asfloat(_9629 ? asuint(_9630) : _9622)) : _9622) >> 4u) & 15u) : _9622) & 255u)) : _9622);
                                                            _33731 = _9629 ? asuint(_9644) : _8812;
                                                            _33732 = _9078;
                                                            _33733 = _9624;
                                                        }
                                                        _9649 = _33731;
                                                        _9650 = _33732;
                                                        _9651 = _33733;
                                                    }
                                                    uint _33728;
                                                    uint _33729;
                                                    uint _33730;
                                                    if (_201 ? _9585 : (_7992 ? _9585 : true))
                                                    {
                                                        _33728 = _9650;
                                                        _33729 = _9649;
                                                        _33730 = _9651;
                                                    }
                                                    else
                                                    {
                                                        bool _9655 = 131088u == (131088u & _9078);
                                                        bool _9657 = _201 ? _9655 : (_7992 && _9655);
                                                        precise float _9658 = 255.0f * _8811;
                                                        precise float _9672 = 0.066666670143604278564453125f * asfloat(_9657 ? asuint(float((_9657 ? (((_9657 ? uint(asfloat(_9657 ? asuint(_9658) : 0u)) : 0u) >> 4u) & 15u) : 0u) & 255u)) : 0u);
                                                        _33728 = _9078;
                                                        _33729 = _9657 ? asuint(_9672) : 0u;
                                                        _33730 = _9651;
                                                    }
                                                    _9677 = _33728;
                                                    _9678 = _33729;
                                                    _9679 = _33730;
                                                }
                                                _33724 = _9677;
                                                _33725 = _9679;
                                                _33727 = _9678;
                                            }
                                            _9683 = _33724;
                                            _9684 = _33725;
                                            _9685 = 0u;
                                            _9686 = _33727;
                                        }
                                        _33712 = _9683;
                                        _33714 = _9686;
                                        _33716 = _9683;
                                        _33718 = _9684;
                                        _33720 = _9685;
                                        _33722 = _9686;
                                    }
                                    _33713 = _33712;
                                    _33715 = _33714;
                                    _33717 = _33716;
                                    _33719 = _33718;
                                    _33721 = _33720;
                                    _33723 = _33722;
                                }
                                _9693 = _33713;
                                _9694 = _33715;
                                _9695 = _33717;
                                _9696 = _33719;
                                _9697 = _33721;
                                _9698 = _33723;
                            }
                            uint _33664;
                            uint _33666;
                            uint _33668;
                            uint _33670;
                            uint _33672;
                            uint _33674;
                            if (_201 ? _9443 : (_7992 ? _9443 : true))
                            {
                                _33664 = _9693;
                                _33666 = _9697;
                                _33668 = _9694;
                                _33670 = _8339;
                                _33672 = _8337;
                                _33674 = _8335;
                            }
                            else
                            {
                                precise float _9713 = _8111 * _148;
                                precise float _9714 = _9713 + _145;
                                uint _9715 = uint(_9714);
                                uint _9723 = (1u << (_9715 & 31u)) & asuint(heap_Buffer_float4(min(asuint(asfloat(table_lists.Load<uint>((min((((_205 + 160u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0))), NULL_SLOT)).Load(min((_9715 >> 5u), 134217727u)).x);
                                uint _9724 = 8192u & _9693;
                                bool _9725 = 0u != _9723;
                                bool _9726 = 0u == _9724;
                                bool _9727 = !_9726;
                                uint _10179;
                                uint _10180;
                                uint _10181;
                                uint _10182;
                                uint _10183;
                                uint _10184;
                                uint _10185;
                                uint _10186;
                                uint _10187;
                                uint _10188;
                                uint _10189;
                                uint _10190;
                                uint _10191;
                                uint _10192;
                                if (_201 ? _9727 : (_7992 ? _9727 : true))
                                {
                                    _10179 = _9693;
                                    _10180 = _9694;
                                    _10181 = _9696;
                                    _10182 = _9724;
                                    _10183 = _9408;
                                    _10184 = _9412;
                                    _10185 = _8893;
                                    _10186 = _9698;
                                    _10187 = _9410;
                                    _10188 = _9437;
                                    _10189 = asuint(_9441);
                                    _10190 = _8339;
                                    _10191 = _8337;
                                    _10192 = _8335;
                                }
                                else
                                {
                                    uint _9731 = 1u & (_9693 >> 10u);
                                    bool _9732 = 1u == _9731;
                                    bool _9733 = !_9732;
                                    uint _33686;
                                    uint _33688;
                                    uint _33689;
                                    uint _33690;
                                    uint _33691;
                                    uint _33692;
                                    uint _33693;
                                    uint _33694;
                                    uint _33695;
                                    uint _33696;
                                    uint _33697;
                                    uint _33698;
                                    uint _33699;
                                    if (_201 ? _9733 : (_7992 ? _9733 : true))
                                    {
                                        _33686 = _9693;
                                        _33688 = _9696;
                                        _33689 = 0u;
                                        _33690 = _9408;
                                        _33691 = _9412;
                                        _33692 = 0u;
                                        _33693 = 0u;
                                        _33694 = _9410;
                                        _33695 = _9437;
                                        _33696 = _9731;
                                        _33697 = _8339;
                                        _33698 = _8337;
                                        _33699 = _8335;
                                    }
                                    else
                                    {
                                        uint _9740 = asuint(asfloat(table_lists.Load<uint>((_871 >> 2u) * 4 + 0)));
                                        uint _9741 = min(_9740, NULL_SLOT);
                                        uint _9750 = asuint(asfloat(view_shifts.Load<uint>((min((min(_9740, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                                        precise float _9751 = 255.0f * _9434.y;
                                        precise float _9752 = 255.0f * _9436;
                                        precise float _9754 = 255.0f * asfloat(_9696);
                                        uint _9755 = uint(_9751);
                                        uint _9762 = ((_9755 << 8u) & 1792u) | uint(_9752);
                                        uint _9765 = 1500u + _9750;
                                        bool _9778 = _8004 && (_9417 && (_9443 ? false : (_9726 && (_9732 && (0u == (8u & _9755))))));
                                        uint _9783 = (_201 ? (_7931 ? false : _9778) : (_7931 ? false : (_7992 && _9778))) ? asuint(_9439) : 0u;
                                        bool _9785 = !(2047u != _9762);
                                        uint _9987;
                                        uint _9988;
                                        uint _9989;
                                        uint _9990;
                                        uint _9991;
                                        uint _9992;
                                        uint _9993;
                                        uint _9994;
                                        uint _9995;
                                        uint _9996;
                                        uint _9997;
                                        uint _9998;
                                        if (_201 ? _9785 : (_7992 ? _9785 : true))
                                        {
                                            _9987 = 1065353216u;
                                            _9988 = 0u;
                                            _9989 = 0u;
                                            _9990 = 0u;
                                            _9991 = 0u;
                                            _9992 = 1065353216u;
                                            _9993 = _8339;
                                            _9994 = _8337;
                                            _9995 = _8335;
                                            _9996 = 0u;
                                            _9997 = 0u;
                                            _9998 = 1065353216u;
                                        }
                                        else
                                        {
                                            uint _9796 = asuint(asfloat(table_lists.Load<uint>((min((((_205 + 480u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                                            uint _9797 = min(_9796, NULL_SLOT);
                                            uint _9806 = asuint(asfloat(view_shifts.Load<uint>((min((min(_9796, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                                            uint _9807 = _9762 * 32u;
                                            uint _9808 = _9807 + _9806;
                                            uint _9812 = min(((_9808 < _9806) ? _9807 : _9808), 2147483584u) >> 2u;
                                            float3 _9822 = asfloat(uint3(heap_ByteAddressBuffer(_9797).Load<uint>(_9812 * 4 + 0), heap_ByteAddressBuffer(_9797).Load<uint>((_9812 + 1u) * 4 + 0), heap_ByteAddressBuffer(_9797).Load<uint>((_9812 + 2u) * 4 + 0)));
                                            float _9823 = _9822.x;
                                            float _9824 = _9822.y;
                                            float _9825 = _9822.z;
                                            uint _9826 = _9807 + 12u;
                                            uint _9827 = _9826 + _9806;
                                            uint _9831 = min(((_9827 < _9806) ? _9826 : _9827), 2147483584u) >> 2u;
                                            float3 _9841 = asfloat(uint3(heap_ByteAddressBuffer(_9797).Load<uint>(_9831 * 4 + 0), heap_ByteAddressBuffer(_9797).Load<uint>((_9831 + 1u) * 4 + 0), heap_ByteAddressBuffer(_9797).Load<uint>((_9831 + 2u) * 4 + 0)));
                                            float _9842 = _9841.x;
                                            uint _9843 = asuint(_9842);
                                            float _9844 = _9841.y;
                                            uint _9845 = asuint(_9844);
                                            float _9846 = _9841.z;
                                            uint _9847 = asuint(_9846);
                                            precise float _9848 = _9824 * _9844;
                                            precise float _9849 = _9823 * _9842;
                                            precise float _9850 = _9849 + _9848;
                                            precise float _9851 = _9825 * _9846;
                                            precise float _9852 = _9851 + _9850;
                                            precise float _9853 = (-0.0f) - _9844;
                                            precise float _9854 = _9853 * _9852;
                                            precise float _9855 = _9854 + _9824;
                                            precise float _9856 = (-0.0f) - _9842;
                                            precise float _9857 = _9856 * _9852;
                                            precise float _9858 = _9857 + _9823;
                                            precise float _9859 = (-0.0f) - _9846;
                                            precise float _9860 = _9859 * _9852;
                                            precise float _9861 = _9860 + _9825;
                                            precise float _9862 = _9855 * _9855;
                                            precise float _9863 = _9858 * _9858;
                                            precise float _9864 = _9863 + _9862;
                                            precise float _9865 = _9861 * _9861;
                                            precise float _9866 = _9865 + _9864;
                                            float _9867 = rsqrt(_9866);
                                            precise float _9868 = _9855 * _9867;
                                            uint _9869 = asuint(_9868);
                                            precise float _9870 = _9861 * _9867;
                                            uint _9871 = asuint(_9870);
                                            precise float _9872 = _9823 * _9846;
                                            precise float _9873 = _9858 * _9867;
                                            uint _9874 = asuint(_9873);
                                            precise float _9875 = _9825 * _9844;
                                            precise float _9876 = (-0.0f) - _9872;
                                            precise float _9877 = _9825 * _9842;
                                            precise float _9878 = _9877 + _9876;
                                            precise float _9879 = (-0.0f) - _9875;
                                            precise float _9880 = _9824 * _9846;
                                            precise float _9881 = _9880 + _9879;
                                            precise float _9882 = _9824 * _9842;
                                            precise float _9883 = _9878 * _9878;
                                            precise float _9884 = (-0.0f) - _9882;
                                            precise float _9885 = _9823 * _9844;
                                            precise float _9886 = _9885 + _9884;
                                            precise float _9887 = _9881 * _9881;
                                            precise float _9888 = _9887 + _9883;
                                            precise float _9889 = _9886 * _9886;
                                            precise float _9890 = _9889 + _9888;
                                            float _9891 = rsqrt(_9890);
                                            precise float _9892 = _9891 * _9881;
                                            uint _9893 = asuint(_9892);
                                            precise float _9894 = _9891 * _9878;
                                            uint _9895 = asuint(_9894);
                                            precise float _9896 = _9891 * _9886;
                                            uint _9897 = asuint(_9896);
                                            bool _9899 = !(1.0f > _9439);
                                            uint _33700;
                                            uint _33701;
                                            uint _33702;
                                            uint _33703;
                                            uint _33704;
                                            uint _33705;
                                            uint _33706;
                                            uint _33707;
                                            uint _33708;
                                            uint _33709;
                                            uint _33710;
                                            uint _33711;
                                            if (_201 ? _9899 : (_7992 ? _9899 : true))
                                            {
                                                _33700 = _9874;
                                                _33701 = _9871;
                                                _33702 = _9869;
                                                _33703 = _9843;
                                                _33704 = _9845;
                                                _33705 = _9847;
                                                _33706 = _8339;
                                                _33707 = _8337;
                                                _33708 = _8335;
                                                _33709 = _9893;
                                                _33710 = _9897;
                                                _33711 = _9895;
                                            }
                                            else
                                            {
                                                precise float _9902 = 1.0f - _9439;
                                                uint _9911 = asuint(asfloat(table_lists.Load<uint>((min((((_205 + 2112u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                                                bool _9913 = (_9911 >> 31u) != 0u;
                                                uint _9917 = min((_9913 ? HEAP_VIEW_SLOT : _9911), NULL_SLOT);
                                                uint _9921 = min(((_9913 ? (_9911 << 4u) : 0u) + 48u), 2147483584u) >> 2u;
                                                float4 _9929 = asfloat(uint4(_920, _920, heap_ByteAddressBuffer(_9917).Load<uint>((_9921 + 2u) * 4 + 0), heap_ByteAddressBuffer(_9917).Load<uint>((_9921 + 3u) * 4 + 0)));
                                                float _9930 = _9929.z;
                                                float _9931 = _9929.w;
                                                precise float _9945 = _9931 * asfloat(_9694);
                                                precise float _9947 = _9931 * asfloat(_9695);
                                                float4 _9950 = heap_Texture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((min((((_205 + 704u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0))), NULL_SLOT)).SampleLevel(_63, float2(_9945, _9947), 0.0f);
                                                precise float _9954 = _9950.y * 2.0f;
                                                precise float _9955 = _9954 + (-1.0f);
                                                precise float _9956 = _9950.x * 2.0f;
                                                precise float _9957 = _9956 + (-1.0f);
                                                precise float _9958 = _9930 * _9955;
                                                precise float _9959 = _9930 * _9957;
                                                precise float _9960 = _9894 * _9958;
                                                precise float _9961 = _9892 * _9958;
                                                precise float _9962 = _9896 * _9958;
                                                precise float _9963 = _9868 * _9959;
                                                precise float _9964 = _9963 + _9960;
                                                precise float _9965 = _9873 * _9959;
                                                precise float _9966 = _9965 + _9961;
                                                precise float _9967 = _9870 * _9959;
                                                precise float _9968 = _9967 + _9962;
                                                precise float _9969 = _9902 * _9964;
                                                precise float _9970 = _9969 + _8336;
                                                precise float _9971 = _9902 * _9966;
                                                precise float _9972 = _9971 + _8338;
                                                precise float _9973 = _9902 * _9968;
                                                precise float _9974 = _9973 + _8334;
                                                precise float _9975 = _9970 * _9970;
                                                precise float _9976 = _9972 * _9972;
                                                precise float _9977 = _9976 + _9975;
                                                precise float _9978 = _9974 * _9974;
                                                precise float _9979 = _9978 + _9977;
                                                float _9980 = rsqrt(_9979);
                                                precise float _9981 = _9980 * _9970;
                                                precise float _9983 = _9980 * _9972;
                                                precise float _9985 = _9980 * _9974;
                                                _33700 = _9874;
                                                _33701 = _9871;
                                                _33702 = _9869;
                                                _33703 = _9843;
                                                _33704 = _9845;
                                                _33705 = _9847;
                                                _33706 = asuint(_9983);
                                                _33707 = asuint(_9981);
                                                _33708 = asuint(_9985);
                                                _33709 = _9893;
                                                _33710 = _9897;
                                                _33711 = _9895;
                                            }
                                            _9987 = _33700;
                                            _9988 = _33701;
                                            _9989 = _33702;
                                            _9990 = _33703;
                                            _9991 = _33704;
                                            _9992 = _33705;
                                            _9993 = _33706;
                                            _9994 = _33707;
                                            _9995 = _33708;
                                            _9996 = _33709;
                                            _9997 = _33710;
                                            _9998 = _33711;
                                        }
                                        float _9999 = asfloat(_9994);
                                        precise float _10000 = _9409 - _9999;
                                        float _10001 = asfloat(_9993);
                                        precise float _10002 = _9407 - _10001;
                                        float _10003 = asfloat(_9995);
                                        precise float _10004 = _9411 - _10003;
                                        float _10005 = asfloat(_9783);
                                        precise float _10007 = _9395 * _10000;
                                        precise float _10008 = _10007 + _9999;
                                        precise float _10009 = _9395 * _10002;
                                        precise float _10010 = _10009 + _10001;
                                        precise float _10011 = _9395 * _10004;
                                        precise float _10012 = _10011 + _10003;
                                        precise float _10014 = _10008 * _10008;
                                        precise float _10015 = _10010 * _10010;
                                        precise float _10016 = _10015 + _10014;
                                        precise float _10017 = _10012 * _10012;
                                        precise float _10018 = _10017 + _10016;
                                        float _10019 = rsqrt(_10018);
                                        precise float _10020 = _10010 * _10019;
                                        precise float _10022 = _10008 * _10019;
                                        precise float _10024 = _10012 * _10019;
                                        bool _10026 = (0.01960784383118152618408203125f < _10005) ? _9785 : true;
                                        uint _10160;
                                        uint _10161;
                                        uint _10162;
                                        uint _10163;
                                        uint _10164;
                                        uint _10165;
                                        if (_201 ? _10026 : (_7992 ? _10026 : true))
                                        {
                                            _10160 = _9783;
                                            _10161 = _9988;
                                            _10162 = 1u | _9693;
                                            _10163 = _8339;
                                            _10164 = _8337;
                                            _10165 = _8335;
                                        }
                                        else
                                        {
                                            precise float _10030 = asfloat(_9695) * 2.0f;
                                            precise float _10031 = _10030 + (-1.0f);
                                            precise float _10033 = asfloat(_9694) * 2.0f;
                                            precise float _10034 = _10033 + (-1.0f);
                                            precise float _10036 = _10031 * asfloat(_9998);
                                            precise float _10037 = _10031 * _10031;
                                            precise float _10039 = _10031 * asfloat(_9996);
                                            precise float _10041 = _10031 * asfloat(_9997);
                                            precise float _10043 = _10034 * asfloat(_9989);
                                            precise float _10044 = _10043 + _10036;
                                            precise float _10045 = _10034 * _10034;
                                            precise float _10046 = _10045 + _10037;
                                            precise float _10048 = _10034 * asfloat(_9987);
                                            precise float _10049 = _10048 + _10039;
                                            precise float _10051 = _10034 * asfloat(_9988);
                                            precise float _10052 = _10051 + _10041;
                                            precise float _10053 = _10044 * _10044;
                                            uint _10064 = asuint(asfloat(table_lists.Load<uint>((min((((_205 + 2112u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                                            bool _10066 = (_10064 >> 31u) != 0u;
                                            uint _10070 = min((_10066 ? HEAP_VIEW_SLOT : _10064), NULL_SLOT);
                                            uint _10074 = min(((_10066 ? (_10064 << 4u) : 0u) + 80u), 2147483584u) >> 2u;
                                            float3 _10084 = asfloat(uint3(heap_ByteAddressBuffer(_10070).Load<uint>(_10074 * 4 + 0), heap_ByteAddressBuffer(_10070).Load<uint>((_10074 + 1u) * 4 + 0), heap_ByteAddressBuffer(_10070).Load<uint>((_10074 + 2u) * 4 + 0)));
                                            float _10086 = _10084.y;
                                            precise float _10088 = _10049 * _10049;
                                            precise float _10089 = _10088 + _10053;
                                            precise float _10090 = _10052 * _10052;
                                            precise float _10091 = _10090 + _10089;
                                            precise float _10093 = sqrt(_10046) * _10084.x;
                                            precise float _10095 = (-0.0f) - rsqrt(_10091);
                                            float _10096 = asfloat(_9991);
                                            precise float _10097 = (-0.0f) - _10096;
                                            precise float _10098 = _10044 * _10095;
                                            precise float _10099 = _10098 + _10097;
                                            float _10100 = asfloat(_9990);
                                            precise float _10101 = (-0.0f) - _10100;
                                            precise float _10102 = _10049 * _10095;
                                            precise float _10103 = _10102 + _10101;
                                            float _10104 = asfloat(_9992);
                                            precise float _10105 = (-0.0f) - _10104;
                                            precise float _10106 = _10052 * _10095;
                                            precise float _10107 = _10106 + _10105;
                                            precise float _10109 = _10086 * _10099;
                                            precise float _10110 = _10109 + _10096;
                                            precise float _10111 = _10086 * _10103;
                                            precise float _10112 = _10111 + _10100;
                                            precise float _10113 = _10086 * _10107;
                                            precise float _10114 = _10113 + _10104;
                                            precise float _10115 = _10096 - _10110;
                                            precise float _10116 = _10100 - _10112;
                                            precise float _10117 = _10084.z * log2(clamp(_10093, 0.0f, 1.0f));
                                            float _10118 = exp2(_10117);
                                            precise float _10119 = _10115 * _10118;
                                            precise float _10120 = _10119 + _10110;
                                            precise float _10121 = _10104 - _10114;
                                            precise float _10123 = _10116 * _10118;
                                            precise float _10124 = _10123 + _10112;
                                            precise float _10125 = _10120 * _10120;
                                            precise float _10126 = _10121 * _10118;
                                            precise float _10127 = _10126 + _10114;
                                            precise float _10128 = _10124 * _10124;
                                            precise float _10129 = _10128 + _10125;
                                            precise float _10130 = _10127 * _10127;
                                            precise float _10131 = _10130 + _10129;
                                            float _10132 = rsqrt(_10131);
                                            precise float _10133 = (-0.0f) - _8336;
                                            precise float _10134 = _10120 * _10132;
                                            precise float _10135 = _10134 + _10133;
                                            precise float _10136 = (-0.0f) - _8338;
                                            precise float _10137 = _10124 * _10132;
                                            precise float _10138 = _10137 + _10136;
                                            precise float _10139 = _10127 * _10132;
                                            precise float _10140 = _10139 + _8356;
                                            precise float _10141 = _10005 * _10135;
                                            precise float _10142 = _10141 + _8336;
                                            precise float _10143 = _10005 * _10138;
                                            precise float _10144 = _10143 + _8338;
                                            precise float _10145 = _10005 * _10140;
                                            precise float _10146 = _10145 + _8334;
                                            precise float _10147 = _10142 * _10142;
                                            precise float _10148 = _10144 * _10144;
                                            precise float _10149 = _10148 + _10147;
                                            precise float _10150 = _10146 * _10146;
                                            precise float _10151 = _10150 + _10149;
                                            float _10152 = rsqrt(_10151);
                                            precise float _10154 = _10152 * _10144;
                                            precise float _10156 = _10152 * _10142;
                                            precise float _10158 = _10152 * _10146;
                                            _10160 = asuint(_10152);
                                            _10161 = asuint(_10121);
                                            _10162 = 2053u | _9693;
                                            _10163 = asuint(_10154);
                                            _10164 = asuint(_10156);
                                            _10165 = asuint(_10158);
                                        }
                                        _33686 = _10162;
                                        _33688 = _10160;
                                        _33689 = asuint(asfloat(heap_ByteAddressBuffer(_9741).Load<uint>((min(((_9765 < _9750) ? 1500u : _9765), 2147483584u) >> 2u) * 4 + 0)));
                                        _33690 = asuint(_10020);
                                        _33691 = asuint(_10024);
                                        _33692 = (uint(_9754) >> 6u) & 1u;
                                        _33693 = _9396;
                                        _33694 = asuint(_10022);
                                        _33695 = _10161;
                                        _33696 = _9990;
                                        _33697 = _10163;
                                        _33698 = _10164;
                                        _33699 = _10165;
                                    }
                                    _10179 = _33686;
                                    _10180 = 0u;
                                    _10181 = _33688;
                                    _10182 = _33689;
                                    _10183 = _33690;
                                    _10184 = _33691;
                                    _10185 = _33692;
                                    _10186 = _33693;
                                    _10187 = _33694;
                                    _10188 = _33695;
                                    _10189 = _33696;
                                    _10190 = _33697;
                                    _10191 = _33698;
                                    _10192 = _33699;
                                }
                                uint _10255;
                                uint _10256;
                                uint _10257;
                                uint _10258;
                                uint _10259;
                                uint _10260;
                                uint _10261;
                                uint _10262;
                                uint _10263;
                                uint _10264;
                                uint _10265;
                                if (_201 ? _9726 : (_7992 ? _9726 : true))
                                {
                                    _10255 = _10179;
                                    _10256 = _10180;
                                    _10257 = _10182;
                                    _10258 = _10183;
                                    _10259 = _10184;
                                    _10260 = _10185;
                                    _10261 = _10186;
                                    _10262 = _10187;
                                    _10263 = _10190;
                                    _10264 = _10191;
                                    _10265 = _10192;
                                }
                                else
                                {
                                    precise float _10196 = 255.0f * asfloat(_10188);
                                    uint _10197 = 16u | _10179;
                                    uint _10198 = uint(_10196);
                                    bool _10201 = _8004 && (_9417 && (_9443 ? false : _9725));
                                    uint _10207 = 127u & _10198;
                                    uint _10209 = (_10198 & 128u) | _9723;
                                    bool _10210 = 0u != _10209;
                                    bool _10212 = _201 ? _10210 : (_7992 && _10210);
                                    precise float _10214 = 255.0f * asfloat(_10181);
                                    uint _10222 = _10212 ? (((_10212 ? uint(asfloat(_10212 ? asuint(_10214) : _10209)) : _10209) >> 6u) & 1u) : 0u;
                                    bool _10223 = !_9725;
                                    uint _33675;
                                    uint _33676;
                                    uint _33677;
                                    uint _33678;
                                    uint _33679;
                                    uint _33680;
                                    uint _33681;
                                    uint _33682;
                                    uint _33683;
                                    uint _33684;
                                    uint _33685;
                                    if (_201 ? _10223 : (_7992 ? _10223 : true))
                                    {
                                        _33675 = _10197;
                                        _33676 = _10189;
                                        _33677 = _10207;
                                        _33678 = _10183;
                                        _33679 = _10184;
                                        _33680 = _10222;
                                        _33681 = 0u;
                                        _33682 = _10187;
                                        _33683 = _8339;
                                        _33684 = _8337;
                                        _33685 = _8335;
                                    }
                                    else
                                    {
                                        precise float _10227 = asfloat(_10187) - _8336;
                                        precise float _10229 = asfloat(_10183) - _8338;
                                        precise float _10231 = asfloat(_10184) - _8334;
                                        float _10232 = asfloat((_201 ? (_7931 ? false : _10201) : (_7931 ? false : (_7992 && _10201))) ? _9396 : 0u);
                                        precise float _10233 = _10227 * _10232;
                                        precise float _10234 = _10233 + _8336;
                                        precise float _10235 = _10229 * _10232;
                                        precise float _10236 = _10235 + _8338;
                                        precise float _10237 = _10231 * _10232;
                                        precise float _10238 = _10237 + _8334;
                                        precise float _10239 = _10234 * _10234;
                                        precise float _10240 = _10236 * _10236;
                                        precise float _10241 = _10240 + _10239;
                                        precise float _10242 = _10238 * _10238;
                                        precise float _10243 = _10242 + _10241;
                                        float _10244 = rsqrt(_10243);
                                        precise float _10245 = _10236 * _10244;
                                        precise float _10247 = _10234 * _10244;
                                        precise float _10249 = _10238 * _10244;
                                        _33675 = _10197;
                                        _33676 = _10189;
                                        _33677 = _10207;
                                        _33678 = asuint(_10245);
                                        _33679 = asuint(_10249);
                                        _33680 = _10222;
                                        _33681 = _9396;
                                        _33682 = asuint(_10247);
                                        _33683 = _8339;
                                        _33684 = _8337;
                                        _33685 = _8335;
                                    }
                                    _10255 = _33675;
                                    _10256 = _33676;
                                    _10257 = _33677;
                                    _10258 = _33678;
                                    _10259 = _33679;
                                    _10260 = _33680;
                                    _10261 = _33681;
                                    _10262 = _33682;
                                    _10263 = _33683;
                                    _10264 = _33684;
                                    _10265 = _33685;
                                }
                                bool _10271 = (0u != _10260) ? (!(0u != ((_10255 & 1024u) | _9723))) : true;
                                uint _33663;
                                uint _33665;
                                uint _33667;
                                uint _33669;
                                uint _33671;
                                uint _33673;
                                if (_201 ? _10271 : (_7992 ? _10271 : true))
                                {
                                    _33663 = _10255;
                                    _33665 = _10257;
                                    _33667 = _10256;
                                    _33669 = _10263;
                                    _33671 = _10264;
                                    _33673 = _10265;
                                }
                                else
                                {
                                    float _10275 = asfloat(_10264);
                                    precise float _10276 = asfloat(_10262) - _10275;
                                    float _10278 = asfloat(_10263);
                                    precise float _10279 = asfloat(_10258) - _10278;
                                    float _10280 = asfloat(_10261);
                                    precise float _10281 = _10276 * _10280;
                                    precise float _10282 = _10281 + _10275;
                                    float _10284 = asfloat(_10265);
                                    precise float _10285 = asfloat(_10259) - _10284;
                                    precise float _10286 = _10279 * _10280;
                                    precise float _10287 = _10286 + _10278;
                                    precise float _10288 = _10282 * _10282;
                                    precise float _10289 = _10285 * _10280;
                                    precise float _10290 = _10289 + _10284;
                                    precise float _10291 = _10287 * _10287;
                                    precise float _10292 = _10291 + _10288;
                                    precise float _10293 = _10290 * _10290;
                                    precise float _10294 = _10293 + _10292;
                                    float _10295 = rsqrt(_10294);
                                    precise float _10296 = _10287 * _10295;
                                    precise float _10298 = _10282 * _10295;
                                    precise float _10300 = _10290 * _10295;
                                    _33663 = _10255;
                                    _33665 = _10257;
                                    _33667 = _10256;
                                    _33669 = asuint(_10296);
                                    _33671 = asuint(_10298);
                                    _33673 = asuint(_10300);
                                }
                                _33664 = _33663;
                                _33666 = _33665;
                                _33668 = _33667;
                                _33670 = _33669;
                                _33672 = _33671;
                                _33674 = _33673;
                            }
                            _10308 = _33664;
                            _10309 = _33666;
                            _10310 = _33668;
                            _10311 = _33670;
                            _10312 = _33672;
                            _10313 = _33674;
                        }
                        precise float _10314 = _8883 * _8336;
                        float _10315 = asfloat(_10310);
                        precise float _10317 = _8880 * _8338;
                        precise float _10318 = _10317 + _10314;
                        precise float _10319 = _8889 * _8334;
                        precise float _10320 = _10319 + _10318;
                        bool _10324 = _8004 && ((0.0f == _10315) ? (!(0.0f >= _10320)) : true);
                        uint _15059;
                        uint _15060;
                        uint _15061;
                        uint _15062;
                        bool _32936;
                        bool _34009;
                        if (countbits(WaveActiveBallot(_201 ? (_7931 ? false : _10324) : (_7931 ? false : (_7992 && _10324))).x) != 0u)
                        {
                            precise float _10334 = _9414 * asfloat(_10312);
                            bool _10336 = 0.0f < _10315;
                            bool _10337 = 5u != _8237;
                            precise float _10339 = _9413 * asfloat(_10311);
                            precise float _10340 = _10339 + _10334;
                            float _10341 = asfloat(2147483647u & _8315);
                            precise float _10342 = 0.5f * _10341;
                            precise float _10345 = _9415 * asfloat(_10313);
                            precise float _10346 = _10345 + _10340;
                            precise float _10347 = 0.004999999888241291046142578125f * _10342;
                            precise float _10348 = _10347 + 0.0f;
                            precise float _10350 = _10346 * _10346;
                            bool _10353 = _8004 && (_10336 && (_10337 && (0u == (3104u & _10308))));
                            float _10359 = asfloat((_201 ? (_7931 ? false : _10353) : (_7931 ? false : (_7992 && _10353))) ? 1000593162u : 981668463u);
                            precise float _10360 = _8721 * _10359;
                            precise float _10361 = _10360 + _10359;
                            precise float _10362 = (-0.0f) - _10350;
                            precise float _10363 = _10362 * _10350;
                            precise float _10364 = _10363 + 1.0f;
                            uint _10370 = asuint(asfloat(table_lists.Load<uint>((_1675 >> 2u) * 4 + 0)));
                            bool _10372 = (_10370 >> 31u) != 0u;
                            uint _10376 = min((_10372 ? HEAP_VIEW_SLOT : _10370), NULL_SLOT);
                            uint _10380 = min(((_10372 ? (_10370 << 4u) : 0u) + 256u), 2147483584u) >> 2u;
                            float2 _10387 = asfloat(uint2(heap_ByteAddressBuffer(_10376).Load<uint>(_10380 * 4 + 0), heap_ByteAddressBuffer(_10376).Load<uint>((_10380 + 1u) * 4 + 0)));
                            float _10388 = _10387.x;
                            bool _10390 = _8004 && _8294;
                            bool _10394 = _201 ? (_7931 ? false : _10390) : (_7931 ? false : (_7992 && _10390));
                            uint _10395 = _10394 ? 0u : asuint(_10348);
                            precise float _10396 = clamp(_10364, 0.0f, 1.0f) * _10361;
                            uint _10397 = asuint(_10396);
                            float _10405 = (((_10397 | _10395) & 2147483647u) == 0u) ? asfloat(_10397 & _10395) : max(_10396, asfloat(_10395));
                            bool _10406 = _8004 && _8639;
                            uint _10411 = (_201 ? (_7931 ? false : _10406) : (_7931 ? false : (_7992 && _10406))) ? 16u : 32u;
                            precise float _10412 = _8338 * _10405;
                            precise float _10413 = _10412 + _8331;
                            uint _10414 = asuint(_10413);
                            precise float _10415 = _8336 * _10405;
                            precise float _10416 = _10415 + _8329;
                            uint _10417 = asuint(_10416);
                            precise float _10418 = _8334 * _10405;
                            precise float _10419 = _10418 + _8325;
                            uint _10420 = asuint(_10419);
                            bool _10421 = _10388 <= _10341;
                            bool _10422 = !_10421;
                            uint _10549;
                            uint _10550;
                            if (_201 ? _10422 : (_7992 ? _10422 : true))
                            {
                                _10549 = _10411;
                                _10550 = asuint(_9415);
                            }
                            else
                            {
                                uint _10429 = asuint(asfloat(table_lists.Load<uint>((_871 >> 2u) * 4 + 0)));
                                uint _10430 = min(_10429, NULL_SLOT);
                                uint _10439 = asuint(asfloat(view_shifts.Load<uint>((min((min(_10429, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                                uint _10440 = 1532u + _10439;
                                uint _10449 = 1536u + _10439;
                                uint _10458 = 1520u + _10439;
                                precise float _10471 = 0.3333333432674407958984375f * float(asuint(asfloat(heap_ByteAddressBuffer(_10430).Load<uint>((min(((_10449 < _10439) ? 1536u : _10449), 2147483584u) >> 2u) * 4 + 0))) + _143);
                                precise float _10472 = 0.3333333432674407958984375f * float(asuint(asfloat(heap_ByteAddressBuffer(_10430).Load<uint>((min(((_10440 < _10439) ? 1532u : _10440), 2147483584u) >> 2u) * 4 + 0))) + _99);
                                float _10473 = frac(_10471);
                                float _10475 = (_10473 >= 1.0f) ? 0.999999940395355224609375f : _10473;
                                precise float _10476 = (-0.0f) - _10471;
                                bool _10479 = _8004 && (_10421 && (_10471 >= _10476));
                                precise float _10484 = (-0.0f) - _10475;
                                float _10486 = frac(_10472);
                                float _10488 = (_10486 >= 1.0f) ? 0.999999940395355224609375f : _10486;
                                precise float _10489 = (-0.0f) - _10472;
                                precise float _10491 = 3.0f * ((_201 ? (_7931 ? false : _10479) : (_7931 ? false : (_7992 && _10479))) ? _10475 : _10484);
                                bool _10493 = _8004 && (_10421 && (_10472 >= _10489));
                                precise float _10498 = (-0.0f) - _10488;
                                precise float _10500 = 3.0f * _10491;
                                precise float _10501 = 3.0f * ((_201 ? (_7931 ? false : _10493) : (_7931 ? false : (_7992 && _10493))) ? _10488 : _10498);
                                precise float _10502 = _10501 + _10500;
                                uint _10504 = asuint(asfloat(heap_ByteAddressBuffer(_10430).Load<uint>((min(((_10458 < _10439) ? 1520u : _10458), 2147483584u) >> 2u) * 4 + 0))) + uint(int(_10502));
                                uint _10509 = uint((954437177ull * uint64_t(_10504)) >> 32ull) >> 1u;
                                uint _10512 = _10504 - ((_10509 << 3u) + _10509);
                                bool _10513 = 0u != _10512;
                                bool _10515 = _201 ? _10513 : (_7992 && _10513);
                                precise float _10530 = 0.100000001490116119384765625f * asfloat(_10515 ? asuint(float((_10515 ? ((407331666u >> ((_10515 ? (28u & (_10515 ? ((_10512 << 2u) + 28u) : 1063675494u)) : 1063675494u) & 31u)) & 15u) : 1063675494u) & 255u)) : 1063675494u);
                                precise float _10533 = _10387.y - _10388;
                                precise float _10534 = _10341 - _10388;
                                precise float _10535 = 1.0f / _10533;
                                precise float _10536 = _10534 * _10535;
                                float _10537 = clamp(_10536, 0.0f, 1.0f);
                                bool _10542 = _8004 && (_10421 && (asfloat(_10515 ? asuint(_10530) : 1063675494u) > _10537));
                                _10549 = ((_201 ? (_7931 ? false : _10542) : (_7931 ? false : (_7992 && _10542))) ? 0u : 128u) | _10411;
                                _10550 = asuint(_10537);
                            }
                            bool _10551 = 0.0f > _10320;
                            bool _10554 = _10336 ? (_10337 ? (!_10551) : true) : true;
                            uint _10712;
                            uint _10713;
                            uint _10714;
                            if (_201 ? _10554 : (_7992 ? _10554 : true))
                            {
                                _10712 = _10414;
                                _10713 = _10417;
                                _10714 = _10420;
                            }
                            else
                            {
                                bool _10557 = 0u == _8237;
                                bool _10558 = !_10557;
                                uint _10635;
                                if (_201 ? _10558 : (_7992 ? _10558 : true))
                                {
                                    _10635 = 0u;
                                }
                                else
                                {
                                    uint _10569 = asuint(asfloat(table_lists.Load<uint>((min((((_205 + 608u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                                    uint _10570 = min(_10569, NULL_SLOT);
                                    uint _10579 = asuint(asfloat(view_shifts.Load<uint>((min((min(_10569, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                                    uint _10581 = (((uint(_8781) << 8u) | uint(_8782)) * 48u) + 12u;
                                    uint _10582 = _10581 + _10579;
                                    uint _10599 = asuint(asfloat(table_lists.Load<uint>((min((((_205 + 96u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                                    uint _10600 = min(_10599, NULL_SLOT);
                                    uint _10609 = asuint(asfloat(view_shifts.Load<uint>((min((min(_10599, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                                    uint _10612 = ((asuint(asfloat(heap_ByteAddressBuffer(_10570).Load<uint>((min(((_10582 < _10579) ? _10581 : _10582), 2147483584u) >> 2u) * 4 + 0))) >> 16u) * 32u) + 24u;
                                    uint _10613 = _10612 + _10609;
                                    bool _10629 = _8004 && (_10336 && (_10337 && (_10551 && (_10557 && (1u == (1u & (asuint(asfloat(heap_ByteAddressBuffer(_10600).Load<uint>((min(((_10613 < _10609) ? _10612 : _10613), 2147483584u) >> 2u) * 4 + 0))) >> 20u)))))));
                                    _10635 = (_201 ? (_7931 ? false : _10629) : (_7931 ? false : (_7992 && _10629))) ? 4294967295u : 0u;
                                }
                                bool _10636 = 4294967295u == _10635;
                                uint _33660;
                                uint _33661;
                                uint _33662;
                                if (_201 ? _10636 : (_7992 ? _10636 : true))
                                {
                                    _33660 = _10414;
                                    _33661 = _10417;
                                    _33662 = _10420;
                                }
                                else
                                {
                                    bool _10641 = !(0u != _10309);
                                    uint _10699;
                                    if (_201 ? _10641 : (_7992 ? _10641 : true))
                                    {
                                        _10699 = _10394 ? 1022739087u : 1036831949u;
                                    }
                                    else
                                    {
                                        uint _10652 = asuint(asfloat(table_lists.Load<uint>((min((((_205 + 640u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                                        uint _10653 = min(_10652, NULL_SLOT);
                                        uint _10662 = asuint(asfloat(view_shifts.Load<uint>((min((min(_10652, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                                        precise float _10663 = 1.0f - _10315;
                                        uint _10665 = _10309 * 48u;
                                        uint _10666 = _10665 + 36u;
                                        uint _10667 = _10666 + _10662;
                                        uint _10675 = _10665 + 40u;
                                        uint _10676 = _10675 + _10662;
                                        float _10683 = asfloat(heap_ByteAddressBuffer(_10653).Load<uint>((min(((_10676 < _10662) ? _10675 : _10676), 2147483584u) >> 2u) * 4 + 0));
                                        uint _10684 = _10665 + 44u;
                                        uint _10685 = _10684 + _10662;
                                        precise float _10693 = asfloat(heap_ByteAddressBuffer(_10653).Load<uint>((min(((_10667 < _10662) ? _10666 : _10667), 2147483584u) >> 2u) * 4 + 0)) * log2(_10663);
                                        precise float _10694 = asfloat(heap_ByteAddressBuffer(_10653).Load<uint>((min(((_10685 < _10662) ? _10684 : _10685), 2147483584u) >> 2u) * 4 + 0)) - _10683;
                                        precise float _10696 = exp2(_10693) * _10694;
                                        precise float _10697 = _10696 + _10683;
                                        _10699 = asuint(_10697);
                                    }
                                    precise float _10700 = (-0.0f) - _8338;
                                    float _10701 = asfloat(_10699);
                                    precise float _10702 = _10700 * _10701;
                                    precise float _10703 = _10702 + _8331;
                                    precise float _10705 = (-0.0f) - _8336;
                                    precise float _10706 = _10705 * _10701;
                                    precise float _10707 = _10706 + _8329;
                                    precise float _10709 = _8356 * _10701;
                                    precise float _10710 = _10709 + _8325;
                                    _33660 = asuint(_10703);
                                    _33661 = asuint(_10707);
                                    _33662 = asuint(_10710);
                                }
                                _10712 = _33660;
                                _10713 = _33661;
                                _10714 = _33662;
                            }
                            uint _10715 = _210 & 65535u;
                            uint _10721 = uint((uint64_t(_206) | (uint64_t(_10715) << 32ull)) >> 8ull);
                            uint4 _10726 = WaveActiveBallot(_201 ? (_7931 ? false : _8004) : (_7931 ? false : (_7992 && _8004)));
                            precise float _10729 = (-140.0f) + _10341;
                            float _10730 = asfloat(_8342 ? asuint(_8402) : 0u);
                            precise float _10731 = _8332 + _10730;
                            uint _10732 = asuint(_10731);
                            uint _10733 = WaveReadLaneAt(_10721, firstbitlow(_10726.x));
                            precise float _10734 = 0.01666666753590106964111328125f * _10729;
                            float _10735 = clamp(_10734, 0.0f, 1.0f);
                            float _10736 = abs(_10320);
                            uint _10738 = asuint(_10736);
                            uint64_t _10746 = uint64_t(_10733) << 8ull;
                            precise float _10750 = (-2.0f) * _10735;
                            precise float _10751 = _10750 + 3.0f;
                            uint _10752 = uint(_10746) | 48u;
                            precise float _10753 = 1.0f / ((((1036831949u | _10738) & 2147483647u) == 0u) ? asfloat(1036831949u & _10738) : max(0.100000001490116119384765625f, _10736));
                            uint _10758 = min(((_10752 >> 16u) | ((uint(_10746 >> 32ull) & 255u) << 16u)), 2097151u);
                            uint _10761 = min((_10758 << 3u), 2147483584u) >> 2u;
                            float2 _10768 = asfloat(uint2(0u, 0u));
                            uint _10771 = asuint(_10768.x);
                            uint _10781 = min((_211 + _10771), NULL_SLOT);
                            uint _10790 = 1u;
                            precise float _10791 = _10735 * _10751;
                            precise float _10792 = _10735 * _10791;
                            uint _10793 = 516u | _10549;
                            precise float _10794 = 0.20000000298023223876953125f * _10753;
                            precise float _10795 = _10794 + _10730;
                            uint _10802 = countbits((WaveGetLaneIndex() >= 32u) ? 4294967295u : ((1u << (WaveGetLaneIndex() & 31u)) - 1u));
                            precise float _10803 = _10792 * (-5.0f);
                            precise float _10804 = _10803 + 8.5f;
                            precise float _10812 = _10795 + _10804;
                            bool _10813 = int(_10790) > int(0u);
                            precise float _10814 = ((((981668463u | _10732) & 2147483647u) == 0u) ? asfloat(981668463u & _10732) : max(0.001000000047497451305389404296875f, _10731)) + _10812;
                            bool _10815 = _8004 && _10813;
                            bool _10819 = _201 ? (_7931 ? false : _10815) : (_7931 ? false : (_7992 && _10815));
                            uint4 _10820 = WaveActiveBallot(_10819);
                            uint _10821 = _10820.x;
                            bool _10822 = !_10813;
                            uint _14114;
                            uint _14115;
                            uint _14116;
                            uint _14117;
                            uint _14118;
                            uint _14119;
                            bool _32938;
                            bool _34008;
                            if (_201 ? _10822 : (_7992 ? _10822 : true))
                            {
                                _14114 = _7912;
                                _14115 = _7914;
                                _14116 = 1166016512u;
                                _14117 = 0u;
                                _14118 = 0u;
                                _14119 = 0u;
                                _34008 = _34005;
                                _32938 = true;
                            }
                            else
                            {
                                // site 1 (console E 0x4e90, X 0x5d68): the walk is a host ray query of scene0; the root load before
                                // it (header +48) is the constant 1. The header comment says what each value is.
                                {
                                    float3 rq_origin = float3(asfloat(_10712), asfloat(_10713), asfloat(_10714));
                                    float3 rq_direction = float3(_8880, _8883, _8889);
                                    float rq_tmin = max(_10814, 0.0f);
                                    float rq_tmax = asfloat(1166016512u);
                                    bool rq_hit = false;
                                    float rq_t = 0.0f;
                                    float2 rq_bary = 0.0f.xx;
                                    bool rq_front = false;
                                    uint rq_count = 0u;
                                    if ((rq_tmin < rq_tmax) && !isnan(_10814) && !any(isnan(rq_origin)) && !any(isnan(rq_direction)))
                                    {
                                        RayQuery<RAY_FLAG_ACCEPT_FIRST_HIT_AND_END_SEARCH | RAY_FLAG_SKIP_PROCEDURAL_PRIMITIVES> rq;
                                        RayDesc rq_ray = { rq_origin, rq_tmin, rq_direction, rq_tmax };
                                        rq.TraceRayInline(scene0, _10793, 0xA0u, rq_ray);
                                        while (rq.Proceed())
                                        {
                                            // the walk's stop (console 0x5c94): the lane leaves where 65535u > its count of passes fails
                                            if (!(65535u > rq_count))
                                            {
                                                rq.Abort();
                                                break;
                                            }
                                            rq_count = rq_count + 1u;
                                            // a non-opaque candidate: the body decides; its commit ends the walk (accept-first)
                                            if ((rq.CandidateType() == CANDIDATE_NON_OPAQUE_TRIANGLE) && site1_commits(rq.CandidateTriangleRayT(),
                                                rq.CandidateInstanceID(), rq.CandidateInstanceContributionToHitGroupIndex(), rq.CandidateGeometryIndex(), _205, _8880, _10712, _8889, _10714, _8883, _10713, _64))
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
                                    _14114 = rq_hit ? asuint(rq_bary.y) : _7912; // v21 BaryJ
                                    _14115 = rq_hit ? asuint(rq_bary.x) : _7914; // v23 BaryI
                                    _14116 = rq_hit ? asuint(rq_t) : 1166016512u; // v32 CommittedTOrEntry
                                    _14117 = rq_hit ? 1u : 0u; // v33 Hit
                                    _14118 = rq_count; // v34 count
                                    _14119 = rq_hit ? 1u : 0u; // v35 Instance
                                    _34008 = _34005; // as at a walk left normally
                                    _32938 = true; // as at a walk left normally
                                }
                            }
                            uint _33527;
                            uint _33529;
                            uint _33531;
                            uint _33533;
                            bool _34034;
                            if (_32938)
                            {
                                bool _14123 = 0u != _14117;
                                bool _14125 = 65534u < _14118;
                                bool _14126 = 0u != (_14123 ? ((4u > (4u & _14117)) ? 1u : 2u) : 0u);
                                uint _14396;
                                uint _14397;
                                uint _14398;
                                uint _14399;
                                uint _14400;
                                uint _14401;
                                if (_14125 ? false : (!_14126))
                                {
                                    _14396 = 0u;
                                    _14397 = 0u;
                                    _14398 = 0u;
                                    _14399 = 0u;
                                    _14400 = 0u;
                                    _14401 = 3296329728u;
                                }
                                else
                                {
                                    uint64_t _14133 = uint64_t(_14119 >> 3u) << 6ull;
                                    uint _14134 = uint(_14133);
                                    uint _14137 = _14134 + (_206 & 4294967040u);
                                    bool _14138 = _14137 < _14134;
                                    bool _14144 = 0u != _14119;
                                    uint _14145 = 52u | _14137;
                                    uint _14148 = ((((_10715 & 255u) + uint(_14133 >> 32ull)) + uint(_14125 ? _14138 : (_14126 && _14138))) & 255u) << 16u;
                                    uint _14150 = min(((_14145 >> 16u) | _14148), 2097151u);
                                    uint _14153 = min((_14150 << 3u), 2147483584u) >> 2u;
                                    float2 _14160 = asfloat(uint2(0u, 0u));
                                    uint _14163 = asuint(_14160.x);
                                    uint _14173 = min((_211 + _14163), NULL_SLOT);
                                    uint _14180 = rt_contribution;
                                    bool _14185 = _14144 ? (!_14123) : true;
                                    bool _14187 = _14125 ? _14185 : (_14126 ? _14185 : true);
                                    uint _14283;
                                    if (_14187)
                                    {
                                        _14283 = 0u;
                                    }
                                    else
                                    {
                                        uint _14188 = 60u | _14137;
                                        uint _14192 = min(((_14188 >> 16u) | _14148), 2097151u);
                                        uint _14195 = min((_14192 << 3u), 2147483584u) >> 2u;
                                        float2 _14202 = asfloat(uint2(0u, 0u));
                                        uint _14205 = asuint(_14202.x);
                                        uint _14215 = min((_211 + _14205), NULL_SLOT);
                                        uint _14222 = 0u;
                                        uint64_t _14226 = uint64_t(_14117 >> 3u) << 6ull;
                                        uint64_t _14231 = uint64_t(asuint(asfloat(_14222))) << 8ull;
                                        uint _14232 = uint(_14231);
                                        uint _14235 = _14232 + uint(_14226);
                                        bool _14238 = _14144 && (_14123 && (_14235 < _14232));
                                        uint _14244 = 48u | _14235;
                                        uint _14249 = min(((_14244 >> 16u) | ((((uint(_14231 >> 32ull) + uint(_14226 >> 32ull)) + uint(_14125 ? _14238 : (_14126 && _14238))) & 255u) << 16u)), 2097151u);
                                        uint _14252 = min((_14249 << 3u), 2147483584u) >> 2u;
                                        float2 _14259 = asfloat(uint2(0u, 0u));
                                        uint _14262 = asuint(_14259.x);
                                        uint _14272 = min((_211 + _14262), NULL_SLOT);
                                        _14283 = asuint(asfloat((rt_geometry << 8u))) >> 8u;
                                    }
                                    uint _14284 = _14283 + (16383u & asuint(asfloat(_14180)));
                                    uint _33538;
                                    uint _33539;
                                    uint _33540;
                                    uint _33542;
                                    uint _33543;
                                    if (_14187)
                                    {
                                        _33538 = _14115;
                                        _33539 = _14284;
                                        _33540 = 4294967295u;
                                        _33542 = _14114;
                                        _33543 = _14116;
                                    }
                                    else
                                    {
                                        uint _14285 = 60u | _14137;
                                        uint _14286 = 7u & _14117;
                                        uint _14289 = min(((_14285 >> 16u) | _14148), 2097151u);
                                        uint _14292 = min((_14289 << 3u), 2147483584u) >> 2u;
                                        float2 _14299 = asfloat(uint2(0u, 0u));
                                        uint _14302 = asuint(_14299.x);
                                        uint _14312 = min((_211 + _14302), NULL_SLOT);
                                        uint _14319 = 0u;
                                        uint64_t _14327 = uint64_t(_14117 >> 3u) << 6ull;
                                        bool _14332 = _14144 && (_14123 && (2u > _14286));
                                        uint _14335 = (_14125 ? _14332 : (_14126 && _14332)) ? ((_14286 << 2u) + 52u) : 52u;
                                        uint _14336 = _14335 + uint(_14327);
                                        uint64_t _14339 = uint64_t(asuint(asfloat(_14319))) << 8ull;
                                        bool _14344 = _14144 && (_14123 && (_14336 < _14335));
                                        uint _14349 = _14336 + uint(_14339);
                                        bool _14352 = _14144 && (_14123 && (_14349 < _14336));
                                        uint _14362 = min(((_14349 >> 16u) | (((((uint(_14327 >> 32ull) + uint(_14125 ? _14344 : (_14126 && _14344))) + uint(_14339 >> 32ull)) + uint(_14125 ? _14352 : (_14126 && _14352))) & 255u) << 16u)), 2097151u);
                                        uint _14365 = min((_14362 << 3u), 2147483584u) >> 2u;
                                        float2 _14372 = asfloat(uint2(0u, 0u));
                                        uint _14375 = asuint(_14372.x);
                                        uint _14385 = min((_211 + _14375), NULL_SLOT);
                                        _33538 = _14115;
                                        _33539 = _14284;
                                        _33540 = asuint(asfloat(rt_primitive));
                                        _33542 = _14114;
                                        _33543 = _14116;
                                    }
                                    _14396 = _33538;
                                    _14397 = _33539;
                                    _14398 = _33540;
                                    _14399 = 4294967295u;
                                    _14400 = _33542;
                                    _14401 = _33543;
                                }
                                uint _33526;
                                uint _33528;
                                uint _33530;
                                uint _33532;
                                if (4294967295u == _14399)
                                {
                                    uint _14406 = min((((_205 + 256u) >> 5u) << 2u), 2147483584u);
                                    uint _14411 = asuint(asfloat(table_lists.Load<uint>((_14406 >> 2u) * 4 + 0)));
                                    uint _14412 = min(_14411, NULL_SLOT);
                                    uint _14421 = asuint(asfloat(view_shifts.Load<uint>((min((min(_14411, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                                    uint _14426 = asuint(asfloat(table_lists.Load<uint>((_871 >> 2u) * 4 + 0)));
                                    uint _14427 = min(_14426, NULL_SLOT);
                                    uint _14436 = asuint(asfloat(view_shifts.Load<uint>((min((min(_14426, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                                    uint _14437 = _14397 * 116u;
                                    uint _14438 = _14437 + 8u;
                                    uint _14439 = _14438 + _14421;
                                    uint _14448 = _14437 + _14421;
                                    uint _14457 = 1808u + _14436;
                                    uint _15051;
                                    uint _15052;
                                    if (asuint(asfloat(heap_ByteAddressBuffer(_14427).Load<uint>((min(((_14457 < _14436) ? 1808u : _14457), 2147483584u) >> 2u) * 4 + 0))) == asuint(asfloat(heap_ByteAddressBuffer(_14412).Load<uint>((min(((_14439 < _14421) ? _14438 : _14439), 2147483584u) >> 2u) * 4 + 0))))
                                    {
                                        uint _14471 = asuint(asfloat(table_lists.Load<uint>((_14406 >> 2u) * 4 + 0)));
                                        uint _14472 = min(_14471, NULL_SLOT);
                                        uint _14481 = asuint(asfloat(view_shifts.Load<uint>((min((min(_14471, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                                        uint _14482 = _14437 + 4u;
                                        uint _14483 = _14482 + _14481;
                                        uint _33535;
                                        uint _33537;
                                        if (0u == (8u & asuint(asfloat(heap_ByteAddressBuffer(_14472).Load<uint>((min(((_14483 < _14481) ? _14482 : _14483), 2147483584u) >> 2u) * 4 + 0)))))
                                        {
                                            uint _14498 = asuint(asfloat(table_lists.Load<uint>((_14406 >> 2u) * 4 + 0)));
                                            uint _14499 = min(_14498, NULL_SLOT);
                                            uint _14508 = asuint(asfloat(view_shifts.Load<uint>((min((min(_14498, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                                            uint _14509 = _14437 + 20u;
                                            uint _14510 = _14509 + _14508;
                                            uint _14518 = asuint(asfloat(heap_ByteAddressBuffer(_14499).Load<uint>((min(((_14510 < _14508) ? _14509 : _14510), 2147483584u) >> 2u) * 4 + 0)));
                                            bool _14519 = 0u == _14518;
                                            uint _14608;
                                            uint _14609;
                                            uint _14610;
                                            uint _14611;
                                            uint _14612;
                                            if (_14519)
                                            {
                                                uint _14524 = asuint(asfloat(table_lists.Load<uint>((_14406 >> 2u) * 4 + 0)));
                                                uint _14525 = min(_14524, NULL_SLOT);
                                                uint _14534 = asuint(asfloat(view_shifts.Load<uint>((min((min(_14524, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                                                uint _14535 = _14437 + 88u;
                                                uint _14536 = _14535 + _14534;
                                                uint _14544 = asuint(asfloat(heap_ByteAddressBuffer(_14525).Load<uint>((min(((_14536 < _14534) ? _14535 : _14536), 2147483584u) >> 2u) * 4 + 0)));
                                                uint _14547 = _14544 >> 9u;
                                                uint _14548 = _14544 >> 18u;
                                                float _14551 = float(510u & _14544);
                                                float _14558 = float(510u & _14547);
                                                float _14561 = exp2(float(int((_14544 >> 27u) - 24u)));
                                                float _14562 = asfloat((1u == (1u & _14544)) ? 3212836864u : 1065353216u);
                                                precise float _14563 = _14562 * _14551;
                                                float _14567 = ((_14562 == 0.0f) || (_14551 == 0.0f)) ? 0.0f : _14563;
                                                float _14570 = float(510u & _14548);
                                                float _14572 = asfloat((1u == (1u & _14547)) ? 3212836864u : 1065353216u);
                                                precise float _14573 = _14572 * _14558;
                                                float _14577 = ((_14572 == 0.0f) || (_14558 == 0.0f)) ? 0.0f : _14573;
                                                uint _14578 = (1u == (1u & _14548)) ? 3212836864u : 1065353216u;
                                                precise float _14579 = _14567 * _14561;
                                                bool _14581 = _14561 == 0.0f;
                                                float _14583 = ((_14567 == 0.0f) || _14581) ? 0.0f : _14579;
                                                precise float _14584 = _14577 * _14561;
                                                float _14587 = ((_14577 == 0.0f) || _14581) ? 0.0f : _14584;
                                                float _14589 = asfloat(_14578);
                                                precise float _14590 = _14589 * _14570;
                                                float _14594 = ((_14589 == 0.0f) || (_14570 == 0.0f)) ? 0.0f : _14590;
                                                precise float _14596 = _14583 * _14583;
                                                precise float _14599 = _14594 * _14561;
                                                float _14602 = ((_14594 == 0.0f) || _14581) ? 0.0f : _14599;
                                                _14608 = asuint(clamp(sqrt(mad(_14602, _14602, mad(_14587, _14587, (_14583 == 0.0f) ? 0.0f : _14596))), 0.0f, 1.0f));
                                                _14609 = asuint(_14587);
                                                _14610 = _14578;
                                                _14611 = asuint(_14570);
                                                _14612 = asuint(_14594);
                                            }
                                            else
                                            {
                                                _14608 = 1065353216u;
                                                _14609 = _14396;
                                                _14610 = _14397;
                                                _14611 = _14518;
                                                _14612 = _14398;
                                            }
                                            uint _33534;
                                            uint _33536;
                                            if (_14519)
                                            {
                                                _33534 = _14608;
                                                _33536 = _10549;
                                            }
                                            else
                                            {
                                                uint _14617 = asuint(asfloat(table_lists.Load<uint>((_14406 >> 2u) * 4 + 0)));
                                                uint _14618 = min(_14617, NULL_SLOT);
                                                uint _14627 = asuint(asfloat(view_shifts.Load<uint>((min((min(_14617, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                                                float _14628 = asfloat(_14609);
                                                precise float _14629 = 1.0f - _14628;
                                                float _14630 = asfloat(_14400);
                                                precise float _14631 = _14629 - _14630;
                                                uint _14632 = _14610 * 116u;
                                                uint _14633 = _14632 + 12u;
                                                uint _14634 = _14633 + _14627;
                                                uint _14643 = _14632 + 24u;
                                                uint _14644 = _14643 + _14627;
                                                uint _14652 = asuint(asfloat(heap_ByteAddressBuffer(_14618).Load<uint>((min(((_14644 < _14627) ? _14643 : _14644), 2147483584u) >> 2u) * 4 + 0)));
                                                uint _14653 = asuint(asfloat(heap_ByteAddressBuffer(_14618).Load<uint>((min(((_14634 < _14627) ? _14633 : _14634), 2147483584u) >> 2u) * 4 + 0))) << 5u;
                                                bool _14654 = int(0u) > int(_14652);
                                                uint _14803;
                                                uint _14804;
                                                uint _14805;
                                                uint _14806;
                                                if (_14654)
                                                {
                                                    uint _14656 = min((_14653 >> 5u), TITLE_LIMIT);
                                                    uint _14657 = min(_14656, NULL_SLOT);
                                                    uint _14661 = min((min(_14656, 2097151u) << 2u), 2147483584u);
                                                    uint _14668 = min(asuint(asfloat(view_shifts.Load<uint>((_14661 >> 2u) * 4 + 0))), 2147483584u) >> 2u;
                                                    float2 _14675 = asfloat(uint2(heap_ByteAddressBuffer(NonUniformResourceIndex(_14657)).Load<uint>(_14668 * 4 + 0), heap_ByteAddressBuffer(NonUniformResourceIndex(_14657)).Load<uint>((_14668 + 1u) * 4 + 0)));
                                                    uint _14682 = ((asuint(_14675.x) << 4u) & 2097136u) | 12u;
                                                    uint _14684 = (_14612 << 2u) + _14682;
                                                    uint _14689 = asuint(asfloat(view_shifts.Load<uint>((_14661 >> 2u) * 4 + 0)));
                                                    uint _14690 = _14684 + _14689;
                                                    uint _14698 = asuint(asfloat(heap_ByteAddressBuffer(NonUniformResourceIndex(_14657)).Load<uint>((min(((_14690 < _14689) ? _14684 : _14690), 2147483584u) >> 2u) * 4 + 0)));
                                                    uint _14705 = asuint(asfloat(view_shifts.Load<uint>((_14661 >> 2u) * 4 + 0)));
                                                    uint _14706 = 12u + (32752u & (_14698 >> 17u));
                                                    uint _14707 = _14706 + _14705;
                                                    uint _14711 = min(((_14707 < _14705) ? _14706 : _14707), 2147483584u) >> 2u;
                                                    float2 _14718 = asfloat(uint2(heap_ByteAddressBuffer(NonUniformResourceIndex(_14657)).Load<uint>(_14711 * 4 + 0), heap_ByteAddressBuffer(NonUniformResourceIndex(_14657)).Load<uint>((_14711 + 1u) * 4 + 0)));
                                                    uint _14731 = (_14682 + (asuint(_14675.y) << 2u)) + ((((asuint(_14718.x) << 2u) & 65536u) | (65535u & asuint(_14718.y))) << 1u);
                                                    uint _14733 = _14731 + (254u & (_14698 << 1u));
                                                    uint _14734 = 2147483644u & _14733;
                                                    uint _14739 = asuint(asfloat(view_shifts.Load<uint>((_14661 >> 2u) * 4 + 0)));
                                                    uint _14740 = _14734 + _14739;
                                                    uint _14748 = asuint(asfloat(heap_ByteAddressBuffer(NonUniformResourceIndex(_14657)).Load<uint>((min(((_14740 < _14739) ? _14734 : _14740), 2147483584u) >> 2u) * 4 + 0)));
                                                    uint _14755 = _14731 + (254u & (_14698 >> 6u));
                                                    uint _14758 = 2147483644u & _14755;
                                                    uint _14763 = asuint(asfloat(view_shifts.Load<uint>((_14661 >> 2u) * 4 + 0)));
                                                    uint _14764 = _14758 + _14763;
                                                    uint _14772 = asuint(asfloat(heap_ByteAddressBuffer(NonUniformResourceIndex(_14657)).Load<uint>((min(((_14764 < _14763) ? _14758 : _14764), 2147483584u) >> 2u) * 4 + 0)));
                                                    uint _14779 = _14731 + (254u & (_14698 >> 13u));
                                                    uint _14781 = 2147483644u & _14779;
                                                    uint _14787 = asuint(asfloat(view_shifts.Load<uint>((_14661 >> 2u) * 4 + 0)));
                                                    uint _14788 = _14781 + _14787;
                                                    uint _14796 = asuint(asfloat(heap_ByteAddressBuffer(NonUniformResourceIndex(_14657)).Load<uint>((min(((_14788 < _14787) ? _14781 : _14788), 2147483584u) >> 2u) * 4 + 0)));
                                                    uint _14800 = 1u & (_14779 >> 1u);
                                                    _14803 = _14800;
                                                    _14804 = (1u == (1u & (_14733 >> 1u))) ? (_14748 >> 16u) : (65535u & _14748);
                                                    _14805 = (1u == _14800) ? (_14796 >> 16u) : (65535u & _14796);
                                                    _14806 = (1u == (1u & (_14755 >> 1u))) ? (_14772 >> 16u) : (65535u & _14772);
                                                }
                                                else
                                                {
                                                    _14803 = _14653;
                                                    _14804 = _14612;
                                                    _14805 = _14652;
                                                    _14806 = _14399;
                                                }
                                                uint _14830;
                                                uint _14831;
                                                uint _14832;
                                                if (_14654)
                                                {
                                                    _14830 = _14804;
                                                    _14831 = _14805;
                                                    _14832 = _14806;
                                                }
                                                else
                                                {
                                                    uint _14810 = (2147483647u & _14805) + ((_14804 << 1u) + _14804);
                                                    uint _14813 = min(min((_14803 >> 5u), TITLE_LIMIT), NULL_SLOT);
                                                    _14830 = asuint(heap_Buffer_float4(NonUniformResourceIndex(_14813)).Load(min(_14810, 134217727u)).x);
                                                    _14831 = asuint(heap_Buffer_float4(NonUniformResourceIndex(_14813)).Load(min((2u + _14810), 134217727u)).x);
                                                    _14832 = asuint(heap_Buffer_float4(NonUniformResourceIndex(_14813)).Load(min((1u + _14810), 134217727u)).x);
                                                }
                                                uint _14837 = asuint(asfloat(table_lists.Load<uint>((_14406 >> 2u) * 4 + 0)));
                                                uint _14838 = min(_14837, NULL_SLOT);
                                                uint _14847 = asuint(asfloat(view_shifts.Load<uint>((min((min(_14837, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                                                uint _14848 = _14632 + 28u;
                                                uint _14849 = _14848 + _14847;
                                                uint _14853 = min(((_14849 < _14847) ? _14848 : _14849), 2147483584u) >> 2u;
                                                float2 _14860 = asfloat(uint2(heap_ByteAddressBuffer(_14838).Load<uint>(_14853 * 4 + 0), heap_ByteAddressBuffer(_14838).Load<uint>((_14853 + 1u) * 4 + 0)));
                                                uint _14862 = asuint(_14860.x);
                                                uint _14864 = asuint(_14860.y);
                                                uint _14871 = min(min(((_14611 << 5u) >> 5u), TITLE_LIMIT), NULL_SLOT);
                                                uint _14877 = asuint(heap_Buffer_float4(NonUniformResourceIndex(_14871)).Load(min((1u + ((_14830 + _14862) * _14864)), 134217727u)).x);
                                                uint _14880 = _14877 >> 9u;
                                                uint _14881 = _14877 >> 18u;
                                                float _14891 = float(510u & _14877);
                                                float _14893 = exp2(float(int((_14877 >> 27u) - 24u)));
                                                float _14895 = float(510u & _14880);
                                                float _14896 = float(510u & _14881);
                                                precise float _14898 = _14893 * _14631;
                                                float _14902 = ((_14893 == 0.0f) || (_14631 == 0.0f)) ? 0.0f : _14898;
                                                precise float _14905 = _14902 * _14891;
                                                bool _14906 = _14902 == 0.0f;
                                                float _14909 = (_14906 || (_14891 == 0.0f)) ? 0.0f : _14905;
                                                precise float _14910 = _14902 * _14895;
                                                float _14913 = (_14906 || (_14895 == 0.0f)) ? 0.0f : _14910;
                                                precise float _14915 = _14902 * _14896;
                                                float _14918 = (_14906 || (_14896 == 0.0f)) ? 0.0f : _14915;
                                                float _14919 = asfloat((1u == (1u & _14877)) ? 3212836864u : 1065353216u);
                                                precise float _14920 = _14909 * _14919;
                                                float _14925 = asfloat((1u == (1u & _14880)) ? 3212836864u : 1065353216u);
                                                precise float _14926 = _14913 * _14925;
                                                float _14931 = asfloat((1u == (1u & _14881)) ? 3212836864u : 1065353216u);
                                                precise float _14932 = _14918 * _14931;
                                                uint _14941 = asuint(heap_Buffer_float4(NonUniformResourceIndex(_14871)).Load(min((1u + ((_14832 + _14862) * _14864)), 134217727u)).x);
                                                uint _14944 = _14941 >> 18u;
                                                uint _14945 = _14941 >> 9u;
                                                float _14957 = exp2(float(int((_14941 >> 27u) - 24u)));
                                                float _14959 = float(510u & _14941);
                                                float _14960 = float(510u & _14945);
                                                float _14961 = float(510u & _14944);
                                                precise float _14964 = _14957 * _14628;
                                                float _14968 = ((_14957 == 0.0f) || (_14628 == 0.0f)) ? 0.0f : _14964;
                                                precise float _14970 = _14968 * _14959;
                                                bool _14971 = _14968 == 0.0f;
                                                float _14974 = (_14971 || (_14959 == 0.0f)) ? 0.0f : _14970;
                                                precise float _14976 = _14968 * _14960;
                                                precise float _14980 = _14968 * _14961;
                                                uint _14994 = asuint(heap_Buffer_float4(NonUniformResourceIndex(_14871)).Load(min((1u + ((_14831 + _14862) * _14864)), 134217727u)).x);
                                                uint _14997 = _14994 >> 9u;
                                                uint _14998 = _14994 >> 18u;
                                                float _15001 = float(510u & _14994);
                                                float _15007 = float(510u & _14997);
                                                float _15010 = exp2(float(int((_14994 >> 27u) - 24u)));
                                                precise float _15014 = _15010 * _14630;
                                                float _15018 = ((_15010 == 0.0f) || (_14630 == 0.0f)) ? 0.0f : _15014;
                                                float _15019 = float(510u & _14998);
                                                precise float _15020 = _15018 * _15001;
                                                bool _15021 = _15018 == 0.0f;
                                                precise float _15025 = _15018 * _15007;
                                                precise float _15029 = _15018 * _15019;
                                                precise float _15038 = 20.0f * mad((_15021 || (_15001 == 0.0f)) ? 0.0f : _15020, asfloat((1u == (1u & _14994)) ? 3212836864u : 1065353216u), mad(_14974, asfloat((1u == (1u & _14941)) ? 3212836864u : 1065353216u), ((_14909 == 0.0f) || (_14919 == 0.0f)) ? 0.0f : _14920));
                                                precise float _15041 = 20.0f * mad((_15021 || (_15007 == 0.0f)) ? 0.0f : _15025, asfloat((1u == (1u & _14997)) ? 3212836864u : 1065353216u), mad((_14971 || (_14960 == 0.0f)) ? 0.0f : _14976, asfloat((1u == (1u & _14945)) ? 3212836864u : 1065353216u), ((_14913 == 0.0f) || (_14925 == 0.0f)) ? 0.0f : _14926));
                                                precise float _15042 = _15038 * _15038;
                                                precise float _15045 = 20.0f * mad((_15021 || (_15019 == 0.0f)) ? 0.0f : _15029, asfloat((1u == (1u & _14998)) ? 3212836864u : 1065353216u), mad((_14971 || (_14961 == 0.0f)) ? 0.0f : _14980, asfloat((1u == (1u & _14944)) ? 3212836864u : 1065353216u), ((_14918 == 0.0f) || (_14931 == 0.0f)) ? 0.0f : _14932));
                                                _33534 = asuint(clamp(sqrt(mad(_15045, _15045, mad(_15041, _15041, (_15038 == 0.0f) ? 0.0f : _15042))), 0.0f, 1.0f));
                                                _33536 = asuint(_14974);
                                            }
                                            _33535 = _33534;
                                            _33537 = _33536;
                                        }
                                        else
                                        {
                                            _33535 = 1065353216u;
                                            _33537 = _10549;
                                        }
                                        _15051 = _33535;
                                        _15052 = _33537;
                                    }
                                    else
                                    {
                                        _15051 = 0u;
                                        _15052 = _10549;
                                    }
                                    uint _15053 = 23u & asuint(asfloat(heap_ByteAddressBuffer(_14412).Load<uint>((min(((_14448 < _14421) ? _14437 : _14448), 2147483584u) >> 2u) * 4 + 0)));
                                    _33526 = _15053;
                                    _33528 = _15052;
                                    _33530 = _14401;
                                    _33532 = (3u != _15053) ? _15051 : 0u;
                                }
                                else
                                {
                                    _33526 = _14114;
                                    _33528 = _10549;
                                    _33530 = _14401;
                                    _33532 = 0u;
                                }
                                _33527 = _33526;
                                _33529 = _33528;
                                _33531 = _33530;
                                _33533 = _33532;
                                _34034 = true;
                            }
                            else
                            {
                                _33527 = _920;
                                _33529 = _920;
                                _33531 = _920;
                                _33533 = _920;
                                _34034 = false;
                            }
                            _15059 = _33527;
                            _15060 = _33529;
                            _15061 = _33531;
                            _15062 = _33533;
                            _34009 = _34008;
                            _32936 = _34034;
                        }
                        else
                        {
                            _15059 = _7912;
                            _15060 = asuint(_8721);
                            _15061 = 0u;
                            _15062 = 0u;
                            _34009 = _34005;
                            _32936 = true;
                        }
                        uint _33524;
                        uint _33525;
                        bool _34032;
                        if (_32936)
                        {
                            bool _15063 = !_7992;
                            float _15064 = asfloat(_15061);
                            precise float _15065 = _7946 * _15064;
                            uint _15071 = _15063 ? asuint(((_7946 == 0.0f) || (_15064 == 0.0f)) ? 0.0f : _15065) : _15059;
                            _33524 = _15063 ? uint(_7992 ? false : (uint(countbits(WaveActiveBallot(_7992 ? false : (asfloat(_15062) > asfloat(_15063 ? asuint((((1028443341u | _15071) & 2147483647u) == 0u) ? asfloat(1028443341u & _15071) : max(0.0500000007450580596923828125f, asfloat(_15071))) : _15059))).x) != 0u) != 0u)) : _7994;
                            _33525 = _15060;
                            _34032 = true;
                        }
                        else
                        {
                            _33524 = _920;
                            _33525 = _920;
                            _34032 = false;
                        }
                        _15095 = _33524;
                        _15096 = _33525;
                        _34010 = _34009;
                        _32934 = _34032;
                    }
                    uint _33511;
                    uint _33514;
                    bool _34025;
                    if (_32934)
                    {
                        uint _15109 = asuint(asfloat(table_lists.Load<uint>((_107 >> 2u) * 4 + 0)));
                        uint _15110 = min(_15109, NULL_SLOT);
                        uint _15119 = asuint(asfloat(view_shifts.Load<uint>((min((min(_15109, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                        float4 _15120 = heap_Texture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((_835 >> 2u) * 4 + 0))), NULL_SLOT)).Load(int3(uint2(_349, _350), 0u));
                        float _15122 = _15120.y;
                        float _15123 = _15120.z;
                        float _15124 = _15120.w;
                        uint _15125 = 28u + _15119;
                        uint _15129 = min(((_15125 < _15119) ? 28u : _15125), 2147483584u) >> 2u;
                        float3 _15139 = asfloat(uint3(heap_ByteAddressBuffer(_15110).Load<uint>(_15129 * 4 + 0), heap_ByteAddressBuffer(_15110).Load<uint>((_15129 + 1u) * 4 + 0), heap_ByteAddressBuffer(_15110).Load<uint>((_15129 + 2u) * 4 + 0)));
                        float _15140 = _15139.x;
                        float _15141 = _15139.y;
                        float _15142 = _15139.z;
                        uint _15143 = 16u + _15119;
                        uint _15147 = min(((_15143 < _15119) ? 16u : _15143), 2147483584u) >> 2u;
                        float3 _15157 = asfloat(uint3(heap_ByteAddressBuffer(_15110).Load<uint>(_15147 * 4 + 0), heap_ByteAddressBuffer(_15110).Load<uint>((_15147 + 1u) * 4 + 0), heap_ByteAddressBuffer(_15110).Load<uint>((_15147 + 2u) * 4 + 0)));
                        float _15158 = _15157.x;
                        float _15159 = _15157.y;
                        float _15160 = _15157.z;
                        uint _15169 = 40u + _15119;
                        uint _15173 = min(((_15169 < _15119) ? 40u : _15169), 2147483584u) >> 2u;
                        float3 _15183 = asfloat(uint3(heap_ByteAddressBuffer(_15110).Load<uint>(_15173 * 4 + 0), heap_ByteAddressBuffer(_15110).Load<uint>((_15173 + 1u) * 4 + 0), heap_ByteAddressBuffer(_15110).Load<uint>((_15173 + 2u) * 4 + 0)));
                        float _15184 = _15183.x;
                        float _15185 = _15183.y;
                        float _15186 = _15183.z;
                        precise float _15191 = 255.0f * _15122;
                        precise float _15194 = 255.0f * _15123;
                        precise float _15197 = 255.0f * _15124;
                        float _15205 = mad(_862, _15140, mad(_860, _15141, _15142));
                        uint _15209 = (uint((_15123 == 0.0f) ? 0.0f : _15194) << 8u) | uint((_15122 == 0.0f) ? 0.0f : _15191);
                        float _15218 = mad(0.0004884005174972116947174072265625f, float(4095u & _15209), -1.0f);
                        float _15220 = mad(0.0004884005174972116947174072265625f, float((((uint((_15124 == 0.0f) ? 0.0f : _15197) << 16u) | _15209) >> 12u) & 4095u), -1.0f);
                        precise float _15222 = 1.0f - abs(_15218);
                        precise float _15225 = _15222 - abs(_15220);
                        precise float _15226 = (-0.0f) - _15225;
                        float _15232 = clamp(((asuint(_15226) & 2147483647u) == 0u) ? _15226 : max(_15226, _15226), 0.0f, 1.0f);
                        precise float _15233 = (-0.0f) - _15232;
                        precise float _15236 = ((0.0f <= _15220) ? _15233 : _15232) + _15220;
                        precise float _15238 = ((0.0f <= _15218) ? _15233 : _15232) + _15218;
                        precise float _15239 = _15236 * _15236;
                        bool _15240 = _15236 == 0.0f;
                        float _15244 = rsqrt(mad(_15225, _15225, mad(_15238, _15238, _15240 ? 0.0f : _15239)));
                        precise float _15245 = _15236 * _15244;
                        bool _15246 = _15244 == 0.0f;
                        float _15248 = (_15240 || _15246) ? 0.0f : _15245;
                        precise float _15249 = _15238 * _15244;
                        precise float _15253 = _15244 * _15225;
                        precise float _15257 = _15205 * _15248;
                        precise float _15266 = 1.0f - abs(mad(mad(_862, _15184, mad(_860, _15185, _15186)), (_15246 || (_15225 == 0.0f)) ? 0.0f : _15253, mad(mad(_862, _15158, mad(_860, _15159, _15160)), ((_15238 == 0.0f) || _15246) ? 0.0f : _15249, ((_15205 == 0.0f) || (_15248 == 0.0f)) ? 0.0f : _15257)));
                        uint _15267 = asuint(_15266);
                        bool _15268 = 3u != (7u & asuint(heap_Texture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((_270 >> 2u) * 4 + 0))), NULL_SLOT)).Load(int3(uint2(_349, _350), 0u)).y));
                        precise float _15269 = _15266 * _15266;
                        precise float _15280 = 0.5f * asfloat(_15268 ? asuint(mad(5.0f, asfloat(_15268 ? asuint((_15266 == 0.0f) ? 0.0f : _15269) : _15267), 1.0f)) : _15267);
                        uint _15282 = _15268 ? asuint(_15280) : 1084227584u;
                        precise float _15284 = 1.0f / _446;
                        bool _15285 = 0.0f <= _7947;
                        precise float _15287 = _7948 * _15284;
                        uint4 _15292 = WaveActiveBallot(_15285);
                        uint _15294 = countbits(_15292.x);
                        uint _15311;
                        if (_15294 != 0u)
                        {
                            precise float _15298 = 1.0f / (((_7948 == 0.0f) || (_15284 == 0.0f)) ? 0.0f : _15287);
                            precise float _15300 = 1.0f / float(_15294 & 255u);
                            float _15303 = WaveActiveSum(asfloat(_15285 ? asuint(_15298) : 0u));
                            precise float _15304 = _15303 * _15300;
                            precise float _15309 = 1.0f / (((_15303 == 0.0f) || (_15300 == 0.0f)) ? 0.0f : _15304);
                            _15311 = asuint(_15309);
                        }
                        else
                        {
                            _15311 = 0u;
                        }
                        bool _15312 = 0u == _15095;
                        uint _15314 = (_444 || _7921) ? 1065353216u : 1082130432u;
                        uint _15973;
                        uint _15974;
                        uint _15975;
                        if (_15312)
                        {
                            uint _15347 = asuint(asfloat(table_lists.Load<uint>((min(((_97 >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                            uint _15348 = min(_15347, NULL_SLOT);
                            uint _15357 = asuint(asfloat(view_shifts.Load<uint>((min((min(_15347, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                            uint _15362 = asuint(asfloat(table_lists.Load<uint>((_107 >> 2u) * 4 + 0)));
                            uint _15363 = min(_15362, NULL_SLOT);
                            uint _15372 = asuint(asfloat(view_shifts.Load<uint>((min((min(_15362, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                            float4 _15373 = heap_Texture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((min((((_97 + 256u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0))), NULL_SLOT)).Load(int3(uint2(_349, _350), 0u));
                            uint _15377 = 272u + _15357;
                            uint _15385 = 276u + _15357;
                            uint _15393 = 280u + _15357;
                            uint _15401 = 68u + _15372;
                            float _15408 = asfloat(heap_ByteAddressBuffer(_15363).Load<uint>((min(((_15401 < _15372) ? 68u : _15401), 2147483584u) >> 2u) * 4 + 0));
                            uint _15409 = 72u + _15372;
                            float _15416 = asfloat(heap_ByteAddressBuffer(_15363).Load<uint>((min(((_15409 < _15372) ? 72u : _15409), 2147483584u) >> 2u) * 4 + 0));
                            uint _15417 = 76u + _15372;
                            float _15424 = asfloat(heap_ByteAddressBuffer(_15363).Load<uint>((min(((_15417 < _15372) ? 76u : _15417), 2147483584u) >> 2u) * 4 + 0));
                            uint _15425 = 80u + _15372;
                            float _15432 = asfloat(heap_ByteAddressBuffer(_15363).Load<uint>((min(((_15425 < _15372) ? 80u : _15425), 2147483584u) >> 2u) * 4 + 0));
                            precise float _15433 = 1.0f / _15408;
                            precise float _15434 = 1.0f / _15416;
                            precise float _15435 = _15373.x + _385;
                            precise float _15436 = _15373.y + _384;
                            precise float _15437 = _15424 * _15435;
                            bool _15438 = _15424 == 0.0f;
                            float _15441 = (_15438 || (_15435 == 0.0f)) ? 0.0f : _15437;
                            precise float _15442 = _15432 * _15436;
                            bool _15443 = _15432 == 0.0f;
                            float _15446 = (_15443 || (_15436 == 0.0f)) ? 0.0f : _15442;
                            float _15447 = mad(_15408, _15441, -0.5f);
                            float _15448 = mad(_15416, _15446, -0.5f);
                            float _15449 = mad(_15441, 2.0f, -1.0f);
                            float _15454 = frac(_15447);
                            float _15456 = (_15454 >= 1.0f) ? 0.999999940395355224609375f : _15454;
                            float _15457 = frac(_15448);
                            float _15459 = (_15457 >= 1.0f) ? 0.999999940395355224609375f : _15457;
                            precise float _15460 = 1.0f + floor(_15447);
                            precise float _15461 = 1.0f + floor(_15448);
                            precise float _15462 = 1.0f - _15459;
                            precise float _15463 = _15459 * _15456;
                            bool _15464 = _15459 == 0.0f;
                            bool _15465 = _15456 == 0.0f;
                            float _15467 = (_15464 || _15465) ? 0.0f : _15463;
                            precise float _15468 = _15460 * _15433;
                            bool _15469 = _15460 == 0.0f;
                            precise float _15473 = _15461 * _15434;
                            bool _15474 = _15461 == 0.0f;
                            bool _15475 = _15434 == 0.0f;
                            precise float _15478 = _15462 * _15456;
                            bool _15479 = _15462 == 0.0f;
                            float _15481 = (_15479 || _15465) ? 0.0f : _15478;
                            float4 _15485 = heap_Texture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((min((((_97 + 160u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0))), NULL_SLOT)).GatherRed(_61, float2((_15469 || (_15433 == 0.0f)) ? 0.0f : _15468, (_15474 || _15475) ? 0.0f : _15473));
                            uint _15487 = asuint(_15485.x);
                            uint _15489 = asuint(_15485.y);
                            uint _15491 = asuint(_15485.z);
                            uint _15493 = asuint(_15485.w);
                            precise float _15494 = 1.0f - _15456;
                            bool _15496 = abs(mad(_15446, 2.0f, -1.0f)) < 1.0f;
                            bool _15498 = abs(_15449) < 1.0f;
                            precise float _15499 = _15494 * _15459;
                            bool _15500 = _15494 == 0.0f;
                            float _15502 = (_15500 || _15464) ? 0.0f : _15499;
                            precise float _15503 = _15462 * _15494;
                            float _15505 = (_15479 || _15500) ? 0.0f : _15503;
                            float _15507 = float(_15493 & 255u);
                            float _15509 = float(_15491 & 255u);
                            float _15511 = float(_15487 & 255u);
                            float _15513 = float(_15489 & 255u);
                            uint _15515 = (_15493 >> 8u) & 15u;
                            uint _15517 = (_15491 >> 8u) & 15u;
                            uint _15519 = (_15487 >> 8u) & 15u;
                            uint _15521 = (_15489 >> 8u) & 15u;
                            precise float _15522 = 0.0039215688593685626983642578125f * _15509;
                            float _15525 = (_15509 == 0.0f) ? 0.0f : _15522;
                            precise float _15526 = 0.0039215688593685626983642578125f * _15513;
                            float _15528 = (_15513 == 0.0f) ? 0.0f : _15526;
                            precise float _15529 = 0.0039215688593685626983642578125f * _15507;
                            float _15531 = (_15507 == 0.0f) ? 0.0f : _15529;
                            precise float _15532 = 0.0039215688593685626983642578125f * _15511;
                            float _15534 = (_15511 == 0.0f) ? 0.0f : _15532;
                            precise float _15537 = _15525 * _15525;
                            float _15539 = (_15525 == 0.0f) ? 0.0f : _15537;
                            float _15541 = float(_15517 & 255u);
                            uint _15542 = asuint(_15541);
                            precise float _15543 = _15531 * _15531;
                            precise float _15546 = _15534 * _15534;
                            precise float _15553 = _15528 * _15528;
                            uint _33519;
                            uint _33521;
                            uint _33523;
                            if (_15496 ? (!_15498) : true)
                            {
                                _33519 = 1065353216u;
                                _33521 = _7915;
                                _33523 = _15542;
                            }
                            else
                            {
                                precise float _15570 = _15424 * _15460;
                                precise float _15573 = _15432 * _15461;
                                precise float _15579 = 1.0f - mad(_15432, _15436, _15446);
                                uint _15585 = asuint(asfloat(table_lists.Load<uint>((_107 >> 2u) * 4 + 0)));
                                uint _15586 = min(_15585, NULL_SLOT);
                                uint _15595 = asuint(asfloat(view_shifts.Load<uint>((min((min(_15585, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                                precise float _15596 = _384 + _384;
                                precise float _15597 = _385 + _385;
                                precise float _15607 = (-0.0f) - _15596;
                                float _15608 = mad(_15607, _15432, 1.0f);
                                float _15609 = mad(_15597, _15424, -1.0f);
                                float4 _15612 = heap_Texture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((min((((_97 + 224u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0))), NULL_SLOT)).GatherRed(_61, float2((_15438 || _15469) ? 0.0f : _15570, (_15443 || _15474) ? 0.0f : _15573));
                                precise float _15623 = ((((1065353216u | _15282) & 2147483647u) == 0u) ? asfloat(1065353216u & _15282) : max(1.0f, asfloat(_15282))) * asfloat(_444 ? 1077936128u : 1099956224u);
                                float _15624 = mad(_15609, _15184, mad(_15608, _15185, _15186));
                                float _15625 = mad(_15609, _15158, mad(_15608, _15159, _15160));
                                float _15626 = mad(_15609, _15140, mad(_15608, _15141, _15142));
                                uint _15631 = asuint(asfloat(table_lists.Load<uint>((_396 >> 2u) * 4 + 0)));
                                bool _15633 = (_15631 >> 31u) != 0u;
                                uint _15636 = _15633 ? (_15631 << 4u) : 0u;
                                uint _15637 = min((_15633 ? HEAP_VIEW_SLOT : _15631), NULL_SLOT);
                                uint _15640 = min(_15636, 2147483584u) >> 2u;
                                float3 _15650 = asfloat(uint3(heap_ByteAddressBuffer(_15637).Load<uint>(_15640 * 4 + 0), heap_ByteAddressBuffer(_15637).Load<uint>((_15640 + 1u) * 4 + 0), heap_ByteAddressBuffer(_15637).Load<uint>((_15640 + 2u) * 4 + 0)));
                                uint _15656 = min((_15636 + 16u), 2147483584u) >> 2u;
                                float3 _15666 = asfloat(uint3(heap_ByteAddressBuffer(_15637).Load<uint>(_15656 * 4 + 0), heap_ByteAddressBuffer(_15637).Load<uint>((_15656 + 1u) * 4 + 0), heap_ByteAddressBuffer(_15637).Load<uint>((_15656 + 2u) * 4 + 0)));
                                uint _15672 = min((_15636 + 32u), 2147483584u) >> 2u;
                                float3 _15682 = asfloat(uint3(heap_ByteAddressBuffer(_15637).Load<uint>(_15672 * 4 + 0), heap_ByteAddressBuffer(_15637).Load<uint>((_15672 + 1u) * 4 + 0), heap_ByteAddressBuffer(_15637).Load<uint>((_15672 + 2u) * 4 + 0)));
                                uint _15688 = min((_15636 + 48u), 2147483584u) >> 2u;
                                float3 _15698 = asfloat(uint3(heap_ByteAddressBuffer(_15637).Load<uint>(_15688 * 4 + 0), heap_ByteAddressBuffer(_15637).Load<uint>((_15688 + 1u) * 4 + 0), heap_ByteAddressBuffer(_15637).Load<uint>((_15688 + 2u) * 4 + 0)));
                                float _15699 = _15698.x;
                                float _15700 = _15698.y;
                                float _15701 = _15698.z;
                                uint _15702 = 4u + _15595;
                                float _15709 = asfloat(heap_ByteAddressBuffer(_15586).Load<uint>((min(((_15702 < _15595) ? 4u : _15702), 2147483584u) >> 2u) * 4 + 0));
                                precise float _15713 = _1039 * _15709;
                                precise float _15718 = (((_1039 == 0.0f) || (_15709 == 0.0f)) ? 0.0f : _15713) * 2.0f;
                                float _15719 = mad(_15666.x, _15449, mad(_15666.y, _15579, _15666.z));
                                float _15720 = mad(_15650.x, _15449, mad(_15650.y, _15579, _15650.z));
                                float _15721 = mad(_15682.x, _15449, mad(_15682.y, _15579, _15682.z));
                                precise float _15722 = _15718 * _15434;
                                float _15725 = ((_15718 == 0.0f) || _15475) ? 0.0f : _15722;
                                precise float _15726 = _15623 * _15725;
                                float _15730 = ((_15623 == 0.0f) || (_15725 == 0.0f)) ? 0.0f : _15726;
                                float _15731 = abs(_15612.z);
                                precise float _15732 = _15719 * _15731;
                                bool _15733 = _15719 == 0.0f;
                                bool _15734 = _15731 == 0.0f;
                                float _15737 = abs(_15612.w);
                                precise float _15738 = _15719 * _15737;
                                bool _15739 = _15737 == 0.0f;
                                float _15742 = abs(_15612.x);
                                precise float _15743 = _15719 * _15742;
                                bool _15744 = _15742 == 0.0f;
                                float _15747 = abs(_15612.y);
                                precise float _15748 = _15719 * _15747;
                                bool _15749 = _15747 == 0.0f;
                                precise float _15752 = _15720 * _15737;
                                bool _15753 = _15720 == 0.0f;
                                precise float _15756 = _15721 * _15737;
                                bool _15757 = _15721 == 0.0f;
                                precise float _15760 = _15720 * _15731;
                                precise float _15763 = _15720 * _15742;
                                precise float _15766 = (-0.0f) - ((_15733 || _15734) ? 0.0f : _15732);
                                precise float _15768 = _15721 * _15742;
                                precise float _15771 = _15720 * _15747;
                                precise float _15774 = (-0.0f) - ((_15733 || _15749) ? 0.0f : _15748);
                                precise float _15776 = _15721 * _15731;
                                precise float _15779 = (-0.0f) - ((_15733 || _15739) ? 0.0f : _15738);
                                precise float _15781 = _15721 * _15747;
                                precise float _15784 = (-0.0f) - ((_15753 || _15749) ? 0.0f : _15771);
                                precise float _15786 = (-0.0f) - ((_15757 || _15739) ? 0.0f : _15756);
                                precise float _15788 = (-0.0f) - ((_15753 || _15734) ? 0.0f : _15760);
                                precise float _15790 = (-0.0f) - ((_15753 || _15744) ? 0.0f : _15763);
                                precise float _15792 = (-0.0f) - ((_15733 || _15744) ? 0.0f : _15743);
                                precise float _15794 = (-0.0f) - ((_15757 || _15744) ? 0.0f : _15768);
                                precise float _15796 = _15700 + mad(_15626, _1039, _15766);
                                precise float _15797 = _15700 + mad(_15626, _1039, _15774);
                                precise float _15798 = (-0.0f) - ((_15753 || _15739) ? 0.0f : _15752);
                                precise float _15800 = (-0.0f) - ((_15757 || _15734) ? 0.0f : _15776);
                                precise float _15802 = (-0.0f) - ((_15757 || _15749) ? 0.0f : _15781);
                                precise float _15804 = _15700 + mad(_15626, _1039, _15779);
                                precise float _15805 = _15701 + mad(_15624, _1039, _15786);
                                precise float _15806 = _15700 + mad(_15626, _1039, _15792);
                                precise float _15807 = _15699 + mad(_15625, _1039, _15788);
                                precise float _15808 = _15699 + mad(_15625, _1039, _15790);
                                precise float _15809 = (-0.0f) - asfloat(heap_ByteAddressBuffer(_15348).Load<uint>((min(((_15385 < _15357) ? 276u : _15385), 2147483584u) >> 2u) * 4 + 0));
                                precise float _15810 = _15809 * _15796;
                                bool _15811 = _15809 == 0.0f;
                                bool _15812 = _15796 == 0.0f;
                                precise float _15815 = _15796 * _15796;
                                precise float _15817 = _15701 + mad(_15624, _1039, _15794);
                                precise float _15818 = _15809 * _15797;
                                bool _15819 = _15797 == 0.0f;
                                precise float _15822 = _15699 + mad(_15625, _1039, _15784);
                                precise float _15823 = _15797 * _15797;
                                precise float _15825 = _15701 + mad(_15624, _1039, _15800);
                                precise float _15826 = _15809 * _15804;
                                bool _15827 = _15804 == 0.0f;
                                precise float _15830 = _15699 + mad(_15625, _1039, _15798);
                                precise float _15831 = _15804 * _15804;
                                precise float _15833 = _15809 * _15806;
                                bool _15834 = _15806 == 0.0f;
                                precise float _15837 = _15806 * _15806;
                                precise float _15839 = (-0.0f) - asfloat(heap_ByteAddressBuffer(_15348).Load<uint>((min(((_15377 < _15357) ? 272u : _15377), 2147483584u) >> 2u) * 4 + 0));
                                precise float _15842 = _15701 + mad(_15624, _1039, _15802);
                                precise float _15849 = (-0.0f) - asfloat(heap_ByteAddressBuffer(_15348).Load<uint>((min(((_15393 < _15357) ? 280u : _15393), 2147483584u) >> 2u) * 4 + 0));
                                float _15850 = mad(_15849, _15825, mad(_15839, _15807, (_15811 || _15812) ? 0.0f : _15810));
                                float _15852 = mad(_15849, _15842, mad(_15839, _15822, (_15811 || _15819) ? 0.0f : _15818));
                                float _15854 = mad(_15849, _15805, mad(_15839, _15830, (_15811 || _15827) ? 0.0f : _15826));
                                precise float _15856 = (-0.0f) - _15850;
                                float _15858 = mad(_15849, _15817, mad(_15839, _15808, (_15811 || _15834) ? 0.0f : _15833));
                                precise float _15860 = (-0.0f) - _15852;
                                precise float _15862 = (-0.0f) - _15854;
                                precise float _15865 = (-0.0f) - _15858;
                                float _15881 = asfloat((_15496 && (_15498 && ((0u != _15517) && (sqrt(mad(_15856, _15850, mad(_15825, _15825, mad(_15807, _15807, _15812 ? 0.0f : _15815)))) < _15730)))) ? 1065353216u : 0u);
                                precise float _15882 = _15481 * _15881;
                                float _15886 = ((_15481 == 0.0f) || (_15881 == 0.0f)) ? 0.0f : _15882;
                                float _15892 = asfloat((_15496 && (_15498 && ((0u != _15521) && (sqrt(mad(_15860, _15852, mad(_15842, _15842, mad(_15822, _15822, _15819 ? 0.0f : _15823)))) < _15730)))) ? 1065353216u : 0u);
                                precise float _15893 = _15467 * _15892;
                                float _15897 = ((_15467 == 0.0f) || (_15892 == 0.0f)) ? 0.0f : _15893;
                                float _15902 = asfloat((_15496 && (_15498 && ((0u != _15515) && (sqrt(mad(_15862, _15854, mad(_15805, _15805, mad(_15830, _15830, _15827 ? 0.0f : _15831)))) < _15730)))) ? 1065353216u : 0u);
                                precise float _15904 = _15505 * _15902;
                                float _15908 = ((_15505 == 0.0f) || (_15902 == 0.0f)) ? 0.0f : _15904;
                                float _15909 = asfloat((_15496 && (_15498 && ((0u != _15519) && (sqrt(mad(_15865, _15858, mad(_15817, _15817, mad(_15808, _15808, _15834 ? 0.0f : _15837)))) < _15730)))) ? 1065353216u : 0u);
                                precise float _15911 = _15502 * _15909;
                                float _15915 = ((_15502 == 0.0f) || (_15909 == 0.0f)) ? 0.0f : _15911;
                                precise float _15916 = mad(_15505, _15902, _15886) + mad(_15502, _15909, _15897);
                                uint _33518;
                                uint _33520;
                                uint _33522;
                                if (9.9999997473787516355514526367188e-05f < _15916)
                                {
                                    precise float _15919 = 1.0f / _15916;
                                    precise float _15920 = _15919 * _15886;
                                    bool _15921 = _15919 == 0.0f;
                                    float _15924 = (_15921 || (_15886 == 0.0f)) ? 0.0f : _15920;
                                    precise float _15925 = _15919 * _15908;
                                    float _15928 = (_15921 || (_15908 == 0.0f)) ? 0.0f : _15925;
                                    precise float _15929 = _15919 * _15897;
                                    float _15932 = (_15921 || (_15897 == 0.0f)) ? 0.0f : _15929;
                                    precise float _15933 = _15919 * _15915;
                                    float _15936 = (_15921 || (_15915 == 0.0f)) ? 0.0f : _15933;
                                    precise float _15937 = _15541 * _15924;
                                    bool _15939 = _15924 == 0.0f;
                                    precise float _15942 = _15539 * _15924;
                                    float _15951 = mad((_15534 == 0.0f) ? 0.0f : _15546, _15936, mad((_15528 == 0.0f) ? 0.0f : _15553, _15932, mad((_15531 == 0.0f) ? 0.0f : _15543, _15928, ((_15539 == 0.0f) || _15939) ? 0.0f : _15942)));
                                    precise float _15952 = 1.0f + mad(float(_15519 & 255u), _15936, mad(float(_15521 & 255u), _15932, mad(float(_15515 & 255u), _15928, ((_15541 == 0.0f) || _15939) ? 0.0f : _15937)));
                                    uint _15956 = asuint(_15952) | _15314;
                                    float _15960 = ((_15956 & 2147483647u) == 0u) ? asfloat(_15956) : min(_15952, asfloat(_15314));
                                    uint _15961 = asuint(_15960);
                                    precise float _15962 = _7996 - _15951;
                                    precise float _15970 = 1.0f / ((((1065353216u | _15961) & 2147483647u) == 0u) ? asfloat(1065353216u & _15961) : max(1.0f, _15960));
                                    _33518 = _15961;
                                    _33520 = asuint(mad(_15970, _15962, _15951));
                                    _33522 = _15542;
                                }
                                else
                                {
                                    _33518 = 1065353216u;
                                    _33520 = _7915;
                                    _33522 = _15542;
                                }
                                _33519 = _33518;
                                _33521 = _33520;
                                _33523 = _33522;
                            }
                            _15973 = _33519;
                            _15974 = _33521;
                            _15975 = _33523;
                        }
                        else
                        {
                            _15973 = 0u;
                            _15974 = _7915;
                            _15975 = _15096;
                        }
                        float _15989 = asfloat(_15973);
                        float _15990 = WaveActiveMin(_15989);
                        uint _15991 = asuint(_15990);
                        float _15993 = asfloat(_15311);
                        precise float _15994 = _15993 + _15993;
                        uint _15995 = asuint(_15994);
                        precise float _16005 = 1.0f / ((((_15991 | 1065353216u) & 2147483647u) == 0u) ? asfloat(_15991 & 1065353216u) : max(_15990, 1.0f));
                        precise float _16006 = 0.5f + _15989;
                        uint _16007 = _15312 ? ((_7931 && (0u != _829)) ? _15995 : _15311) : _15995;
                        uint _16008 = uint(_16006);
                        float _16017 = (((1073741824u | _16007) & 2147483647u) == 0u) ? asfloat(1073741824u & _16007) : max(2.0f, asfloat(_16007));
                        precise float _16020 = _16005 * _16017;
                        uint _16026 = WaveReadLaneFirst(asuint(((_16005 == 0.0f) || (_16017 == 0.0f)) ? 0.0f : _16020));
                        uint _16045 = (0.000244140625f <= asfloat(_15974)) ? _15974 : 0u;
                        uint _16046 = WaveReadLaneFirst(_16045);
                        float _16047 = asfloat(_16045);
                        uint4 _16052 = WaveActiveBallot(!(asfloat(_16046) == _16047));
                        bool _16057 = ((countbits(_16052.x) != 0u) ? 0u : 1u) != 0u;
                        heap_RWTexture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((min((((_97 + 352u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0))), NULL_SLOT))[uint2(_349, _350)] = asfloat((((15u < _16008) ? 15u : _16008) << 8u) | uint(mad(255.0f, sqrt(_16047), 0.5f))).xxxx;
                        uint _16088;
                        if (_15312)
                        {
                            bool _16075 = !(!(0.0f <= _7947));
                            uint _33517;
                            if (countbits(WaveActiveBallot(_16075).x) != 0u)
                            {
                                _33517 = (((countbits(WaveActiveBallot(_7921 ? false : _16075).x) != 0u) ? 0u : 1u) != 0u) ? 16u : 0u;
                            }
                            else
                            {
                                _33517 = 0u;
                            }
                            _16088 = _33517;
                        }
                        else
                        {
                            _16088 = 0u;
                        }
                        float _16109 = asfloat((_201 ? (_7931 ? false : _8004) : (_7931 ? false : (_7992 && _8004))) ? _16026 : asuint((((1069547520u | _16026) & 2147483647u) == 0u) ? asfloat(1069547520u & _16026) : max(1.5f, asfloat(_16026))));
                        precise float _16110 = 0.02083333395421504974365234375f * _16109;
                        uint _16116 = _16057 ? 0u : 1065353216u;
                        heap_RWTexture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((_132 >> 2u) * 4 + 0))), NULL_SLOT))[uint2(_144, _147)] = asfloat((((((0.0f == _16047) && _16057) ? 128u : 0u) | ((0u != _15095) ? 2u : 0u)) | ((_16057 && (1.0f == _16047)) ? 32u : 0u)) | _16088).xxxx;
                        float _16121 = asfloat(_16057 ? 0u : asuint((_16109 == 0.0f) ? 0.0f : _16110));
                        heap_RWTexture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((min((((_97 + 288u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0))), NULL_SLOT))[uint2(_144, _147)] = float4(_16121, asfloat(_16116), _16121, _16121);
                        _33511 = _16116;
                        _33514 = _15975;
                        _34025 = true;
                    }
                    else
                    {
                        _33511 = _920;
                        _33514 = _920;
                        _34025 = false;
                    }
                    _33512 = _33511;
                    _33515 = _33514;
                    _34011 = _34010;
                    _34026 = _34025;
                }
                else
                {
                    _33512 = _920;
                    _33515 = _920;
                    _34011 = _34005;
                    _34026 = false;
                }
                _33513 = _33512;
                _33516 = _33515;
                _34012 = _34011;
                _34027 = _34026;
            }
            _16127 = _33513;
            _16128 = _33516;
            _34013 = _34012;
            _32919 = _34027;
        }
        else
        {
            _16127 = 0u;
            _16128 = 0u;
            _34013 = false;
            _32919 = true;
        }
        bool _32917;
        if (_32919)
        {
            bool _34024;
            if (_306)
            {
                _34024 = _34013;
            }
            else
            {
                uint _16130 = 2147483647u & asuint(_304);
                bool _16131 = 0.0f > _304;
                uint _16137 = min((((_205 + 2240u) >> 5u) << 2u), 2147483584u);
                uint _16142 = asuint(asfloat(table_lists.Load<uint>((_16137 >> 2u) * 4 + 0)));
                bool _16144 = (_16142 >> 31u) != 0u;
                uint _16148 = min((_16144 ? HEAP_VIEW_SLOT : _16142), NULL_SLOT);
                float _16155 = asfloat(heap_ByteAddressBuffer(_16148).Load<uint>((min(((_16144 ? (_16142 << 4u) : 0u) + 208u), 2147483584u) >> 2u) * 4 + 0));
                precise float _16157 = abs(_304) * _16155;
                precise float _16158 = _16157 + _16157;
                uint _16517;
                uint _16518;
                if (_16131)
                {
                    float4 _16171 = heap_Texture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((min((((_97 + 256u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0))), NULL_SLOT)).Load(int3(uint2(_99, _143), 0u));
                    precise float _16175 = _16171.y * _189;
                    precise float _16176 = _16175 + _190;
                    uint _16177 = asuint(_16176);
                    precise float _16178 = _16171.x * _191;
                    precise float _16179 = _16178 + _192;
                    uint _16180 = asuint(_16179);
                    precise float _16181 = _16176 * 2.0f;
                    precise float _16182 = _16181 + (-1.0f);
                    precise float _16183 = _16179 * 2.0f;
                    precise float _16184 = _16183 + (-1.0f);
                    bool _16186 = abs(_16182) < 1.0f;
                    bool _16188 = abs(_16184) < 1.0f;
                    precise float _16189 = _16176 + _16176;
                    uint _16509;
                    uint _16510;
                    if (_16186 ? (!_16188) : true)
                    {
                        _16509 = 0u;
                        _16510 = _16127;
                    }
                    else
                    {
                        uint _16196 = asuint(asfloat(table_lists.Load<uint>((_107 >> 2u) * 4 + 0)));
                        uint _16197 = min(_16196, NULL_SLOT);
                        uint _16206 = asuint(asfloat(view_shifts.Load<uint>((min((min(_16196, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                        uint _16226 = asuint(asfloat(table_lists.Load<uint>((min(((_97 >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                        uint _16227 = min(_16226, NULL_SLOT);
                        uint _16236 = asuint(asfloat(view_shifts.Load<uint>((min((min(_16226, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                        precise float _16237 = 1.0f - _16189;
                        precise float _16238 = _190 * (-2.0f);
                        precise float _16239 = _16238 + 1.0f;
                        precise float _16240 = _192 * 2.0f;
                        precise float _16241 = _16240 + (-1.0f);
                        float _16242 = asfloat(_16130);
                        precise float _16243 = _16242 + _16242;
                        uint _16244 = 16u + _16206;
                        uint _16252 = 20u + _16206;
                        uint _16260 = 24u + _16206;
                        uint _16268 = 28u + _16206;
                        uint _16278 = WaveGetLaneIndex() & 4294967292u;
                        float _16287 = asfloat(QuadReadLaneAt(_16180, 0u));
                        float _16288 = asfloat(QuadReadLaneAt(_16177, 0u));
                        precise float _16293 = asfloat(QuadReadLaneAt(_16180, 1u)) - _16287;
                        precise float _16294 = asfloat(QuadReadLaneAt(_16180, 2u)) - _16287;
                        precise float _16295 = asfloat(QuadReadLaneAt(_16177, 1u)) - _16288;
                        precise float _16296 = asfloat(QuadReadLaneAt(_16177, 2u)) - _16288;
                        uint _16303 = 32u + _16206;
                        uint _16311 = 36u + _16206;
                        uint _16319 = 40u + _16206;
                        uint _16331 = asuint(asfloat(table_lists.Load<uint>((_16137 >> 2u) * 4 + 0)));
                        bool _16333 = (_16331 >> 31u) != 0u;
                        uint _16336 = _16333 ? (_16331 << 4u) : 0u;
                        uint _16337 = min((_16333 ? HEAP_VIEW_SLOT : _16331), NULL_SLOT);
                        uint _16340 = min(_16336, 2147483584u) >> 2u;
                        float3 _16350 = asfloat(uint3(heap_ByteAddressBuffer(_16337).Load<uint>(_16340 * 4 + 0), heap_ByteAddressBuffer(_16337).Load<uint>((_16340 + 1u) * 4 + 0), heap_ByteAddressBuffer(_16337).Load<uint>((_16340 + 2u) * 4 + 0)));
                        uint _16356 = min((_16336 + 16u), 2147483584u) >> 2u;
                        float3 _16366 = asfloat(uint3(heap_ByteAddressBuffer(_16337).Load<uint>(_16356 * 4 + 0), heap_ByteAddressBuffer(_16337).Load<uint>((_16356 + 1u) * 4 + 0), heap_ByteAddressBuffer(_16337).Load<uint>((_16356 + 2u) * 4 + 0)));
                        uint _16372 = min((_16336 + 32u), 2147483584u) >> 2u;
                        float3 _16382 = asfloat(uint3(heap_ByteAddressBuffer(_16337).Load<uint>(_16372 * 4 + 0), heap_ByteAddressBuffer(_16337).Load<uint>((_16372 + 1u) * 4 + 0), heap_ByteAddressBuffer(_16337).Load<uint>((_16372 + 2u) * 4 + 0)));
                        uint _16388 = min((_16336 + 48u), 2147483584u) >> 2u;
                        float3 _16398 = asfloat(uint3(heap_ByteAddressBuffer(_16337).Load<uint>(_16388 * 4 + 0), heap_ByteAddressBuffer(_16337).Load<uint>((_16388 + 1u) * 4 + 0), heap_ByteAddressBuffer(_16337).Load<uint>((_16388 + 2u) * 4 + 0)));
                        uint _16402 = 44u + _16206;
                        uint _16410 = 48u + _16206;
                        uint _16418 = 272u + _16236;
                        uint _16426 = 276u + _16236;
                        uint _16434 = 280u + _16236;
                        precise float _16442 = asfloat(heap_ByteAddressBuffer(_16197).Load<uint>((min(((_16252 < _16206) ? 20u : _16252), 2147483584u) >> 2u) * 4 + 0)) * _16239;
                        precise float _16443 = asfloat(heap_ByteAddressBuffer(_16197).Load<uint>((min(((_16303 < _16206) ? 32u : _16303), 2147483584u) >> 2u) * 4 + 0)) * _16239;
                        precise float _16444 = asfloat(heap_ByteAddressBuffer(_16197).Load<uint>((min(((_16244 < _16206) ? 16u : _16244), 2147483584u) >> 2u) * 4 + 0)) * _16241;
                        precise float _16445 = _16444 + _16442;
                        precise float _16446 = _16366.y * _16237;
                        precise float _16447 = _16350.y * _16237;
                        precise float _16448 = _16382.y * _16237;
                        precise float _16449 = asfloat(heap_ByteAddressBuffer(_16197).Load<uint>((min(((_16268 < _16206) ? 28u : _16268), 2147483584u) >> 2u) * 4 + 0)) * _16241;
                        precise float _16450 = _16449 + _16443;
                        precise float _16451 = asfloat(heap_ByteAddressBuffer(_16197).Load<uint>((min(((_16402 < _16206) ? 44u : _16402), 2147483584u) >> 2u) * 4 + 0)) * _16239;
                        precise float _16452 = _16366.x * _16184;
                        precise float _16453 = _16452 + _16446;
                        precise float _16454 = _16350.x * _16184;
                        precise float _16455 = _16454 + _16447;
                        precise float _16456 = _16382.x * _16184;
                        precise float _16457 = _16456 + _16448;
                        precise float _16458 = asfloat(heap_ByteAddressBuffer(_16197).Load<uint>((min(((_16311 < _16206) ? 36u : _16311), 2147483584u) >> 2u) * 4 + 0)) + _16450;
                        precise float _16459 = asfloat(heap_ByteAddressBuffer(_16197).Load<uint>((min(((_16319 < _16206) ? 40u : _16319), 2147483584u) >> 2u) * 4 + 0)) * _16241;
                        precise float _16460 = _16459 + _16451;
                        precise float _16461 = _16366.z + _16453;
                        precise float _16462 = _16350.z + _16455;
                        precise float _16463 = asfloat(heap_ByteAddressBuffer(_16197).Load<uint>((min(((_16260 < _16206) ? 24u : _16260), 2147483584u) >> 2u) * 4 + 0)) + _16445;
                        precise float _16464 = _16382.z + _16457;
                        float _16465 = abs(heap_Texture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((min((((_97 + 224u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0))), NULL_SLOT)).SampleGrad(_61, float2(_16179, _16176), float2(_16293, _16295), float2(_16294, _16296)).x);
                        precise float _16466 = _16465 * _16461;
                        precise float _16467 = _16465 * _16462;
                        precise float _16468 = _16465 * _16464;
                        precise float _16469 = (-0.0f) - _16466;
                        precise float _16470 = _16242 * _16458;
                        precise float _16471 = _16470 + _16469;
                        precise float _16472 = asfloat(heap_ByteAddressBuffer(_16197).Load<uint>((min(((_16410 < _16206) ? 48u : _16410), 2147483584u) >> 2u) * 4 + 0)) + _16460;
                        precise float _16473 = (-0.0f) - _16467;
                        precise float _16474 = _16242 * _16463;
                        precise float _16475 = _16474 + _16473;
                        precise float _16476 = 1.0f / _161;
                        precise float _16478 = _16398.y + _16471;
                        precise float _16479 = (-0.0f) - _16468;
                        precise float _16480 = _16242 * _16472;
                        precise float _16481 = _16480 + _16479;
                        precise float _16482 = _16398.x + _16475;
                        precise float _16483 = _248 * _16243;
                        precise float _16484 = asfloat(heap_ByteAddressBuffer(_16227).Load<uint>((min(((_16426 < _16236) ? 276u : _16426), 2147483584u) >> 2u) * 4 + 0)) * _16478;
                        precise float _16485 = _16478 * _16478;
                        precise float _16486 = _16398.z + _16481;
                        precise float _16487 = _16483 * _16476;
                        precise float _16488 = (-0.0f) - asfloat(heap_ByteAddressBuffer(_16227).Load<uint>((min(((_16418 < _16236) ? 272u : _16418), 2147483584u) >> 2u) * 4 + 0));
                        precise float _16489 = (-0.0f) - _16484;
                        precise float _16490 = _16482 * _16488;
                        precise float _16491 = _16490 + _16489;
                        precise float _16492 = _16482 * _16482;
                        precise float _16493 = _16492 + _16485;
                        precise float _16494 = _16487 + _16487;
                        precise float _16495 = (-0.0f) - _16486;
                        precise float _16496 = asfloat(heap_ByteAddressBuffer(_16227).Load<uint>((min(((_16434 < _16236) ? 280u : _16434), 2147483584u) >> 2u) * 4 + 0)) * _16495;
                        precise float _16497 = _16496 + _16491;
                        precise float _16498 = _16486 * _16486;
                        precise float _16499 = _16498 + _16493;
                        precise float _16500 = 1.5f * _16494;
                        precise float _16501 = (-0.0f) - _16497;
                        precise float _16502 = _16497 * _16501;
                        precise float _16503 = _16502 + _16499;
                        _16509 = (_16186 && (_16188 && (sqrt(_16503) > _16500))) ? 4294967295u : 0u;
                        _16510 = asuint(_16476);
                    }
                    _16517 = uint(countbits(WaveActiveBallot(4294967295u == _16509).x) > 16u);
                    _16518 = _16510;
                }
                else
                {
                    _16517 = 0u;
                    _16518 = _16127;
                }
                uint _16522 = min((((_205 + 1664u) >> 5u) << 2u), 2147483584u);
                uint _16535 = asuint(asfloat(table_lists.Load<uint>((_107 >> 2u) * 4 + 0)));
                uint _16536 = min(_16535, NULL_SLOT);
                uint _16545 = asuint(asfloat(view_shifts.Load<uint>((min((min(_16535, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                precise float _16546 = _190 * (-2.0f);
                precise float _16547 = _16546 + 1.0f;
                precise float _16548 = _192 * 2.0f;
                precise float _16549 = _16548 + (-1.0f);
                float4 _16550 = heap_Texture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((_16522 >> 2u) * 4 + 0))), NULL_SLOT)).Load(int3(uint2(_99, _143), 0u));
                uint _16558 = min((((_205 + 320u) >> 5u) << 2u), 2147483584u);
                uint _16563 = asuint(asfloat(table_lists.Load<uint>((_16558 >> 2u) * 4 + 0)));
                uint _16564 = min(_16563, NULL_SLOT);
                uint _16573 = asuint(asfloat(view_shifts.Load<uint>((min((min(_16563, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                uint _16577 = min((((_205 + 1376u) >> 5u) << 2u), 2147483584u);
                uint _16589 = min((((_97 + 416u) >> 5u) << 2u), 2147483584u);
                uint _16594 = asuint(asfloat(table_lists.Load<uint>((_16589 >> 2u) * 4 + 0)));
                bool _16596 = (_16594 >> 31u) != 0u;
                uint _16599 = _16596 ? (_16594 << 4u) : 0u;
                uint _16600 = min((_16596 ? HEAP_VIEW_SLOT : _16594), NULL_SLOT);
                uint _16628 = 308u + _16573;
                float _16635 = asfloat(heap_ByteAddressBuffer(_16564).Load<uint>((min(((_16628 < _16573) ? 308u : _16628), 2147483584u) >> 2u) * 4 + 0));
                float4 _16636 = heap_Texture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((_16577 >> 2u) * 4 + 0))), NULL_SLOT)).Load(int3(uint2(_99, _143), 0u));
                float _16638 = _16636.x;
                uint _16639 = asuint(_16638);
                uint _16642 = 40u + _16545;
                float _16649 = asfloat(heap_ByteAddressBuffer(_16536).Load<uint>((min(((_16642 < _16545) ? 40u : _16642), 2147483584u) >> 2u) * 4 + 0));
                uint _16650 = 44u + _16545;
                float _16657 = asfloat(heap_ByteAddressBuffer(_16536).Load<uint>((min(((_16650 < _16545) ? 44u : _16650), 2147483584u) >> 2u) * 4 + 0));
                uint _16658 = 48u + _16545;
                float _16665 = asfloat(heap_ByteAddressBuffer(_16536).Load<uint>((min(((_16658 < _16545) ? 48u : _16658), 2147483584u) >> 2u) * 4 + 0));
                uint _16666 = 16u + _16545;
                uint _16674 = 20u + _16545;
                uint _16682 = 24u + _16545;
                uint _16690 = 28u + _16545;
                uint _16698 = 32u + _16545;
                uint _16706 = 36u + _16545;
                precise float _16714 = asfloat(heap_ByteAddressBuffer(_16536).Load<uint>((min(((_16698 < _16545) ? 32u : _16698), 2147483584u) >> 2u) * 4 + 0)) * _16547;
                precise float _16715 = asfloat(heap_ByteAddressBuffer(_16536).Load<uint>((min(((_16690 < _16545) ? 28u : _16690), 2147483584u) >> 2u) * 4 + 0)) * _16549;
                precise float _16716 = _16715 + _16714;
                precise float _16717 = asfloat(heap_ByteAddressBuffer(_16536).Load<uint>((min(((_16706 < _16545) ? 36u : _16706), 2147483584u) >> 2u) * 4 + 0)) + _16716;
                precise float _16718 = 255.0f * _16550.y;
                precise float _16719 = 255.0f * _16550.z;
                precise float _16720 = 255.0f * _16550.w;
                uint _16724 = (uint(_16719) << 8u) | uint(_16718);
                precise float _16732 = _16638 * 2.0f;
                precise float _16733 = _16732 + (-1.0f);
                precise float _16735 = 0.00024420025874860584735870361328125f * float(4095u & _16724);
                precise float _16737 = abs(_16733) * _16733;
                precise float _16738 = 0.00024420025874860584735870361328125f * float((((uint(_16720) << 16u) | _16724) >> 12u) & 4095u);
                precise float _16739 = _16735 * 2.0f;
                precise float _16740 = _16739 + (-1.0f);
                precise float _16741 = _16738 * 2.0f;
                precise float _16742 = _16741 + (-1.0f);
                precise float _16744 = 1.0f - abs(_16740);
                precise float _16747 = _16744 - abs(_16742);
                precise float _16748 = (-0.0f) - _16747;
                float _16754 = clamp(((asuint(_16748) & 2147483647u) == 0u) ? _16748 : max(_16748, _16748), 0.0f, 1.0f);
                precise float _16755 = (-0.0f) - _16754;
                precise float _16758 = _16742 + ((0.0f <= _16742) ? _16755 : _16754);
                precise float _16760 = _16635 * 0.5f;
                uint _16761 = asuint(_16760);
                precise float _16762 = _16758 * _16758;
                precise float _16763 = _16740 + ((0.0f <= _16740) ? _16755 : _16754);
                precise float _16764 = asfloat(heap_ByteAddressBuffer(_16536).Load<uint>((min(((_16674 < _16545) ? 20u : _16674), 2147483584u) >> 2u) * 4 + 0)) * _16547;
                precise float _16765 = _16657 * _16547;
                precise float _16766 = 5.75904178619384765625f * _16760;
                precise float _16767 = _16763 * _16763;
                precise float _16768 = _16767 + _16762;
                precise float _16769 = asfloat(heap_ByteAddressBuffer(_16536).Load<uint>((min(((_16666 < _16545) ? 16u : _16666), 2147483584u) >> 2u) * 4 + 0)) * _16549;
                precise float _16770 = _16769 + _16764;
                precise float _16771 = _16649 * _16549;
                precise float _16772 = _16771 + _16765;
                precise float _16773 = _16737 * _16766;
                precise float _16775 = _16747 * _16747;
                precise float _16776 = _16775 + _16768;
                precise float _16777 = asfloat(heap_ByteAddressBuffer(_16536).Load<uint>((min(((_16682 < _16545) ? 24u : _16682), 2147483584u) >> 2u) * 4 + 0)) + _16770;
                precise float _16778 = _16665 + _16772;
                float _16779 = asfloat(_16130);
                precise float _16780 = _16779 * _16717;
                precise float _16781 = _16780 + 0.0f;
                float _16782 = rsqrt(_16776);
                precise float _16783 = _16779 * _16777;
                precise float _16784 = _16783 + 0.0f;
                precise float _16785 = _16779 * _16778;
                precise float _16786 = _16785 + 0.0f;
                precise float _16787 = _16747 * _16782;
                uint _16788 = asuint(_16787);
                precise float _16789 = _16758 * _16782;
                uint _16790 = asuint(_16789);
                precise float _16791 = _16763 * _16782;
                uint _16792 = asuint(_16791);
                bool _16793 = !_16131;
                precise float _16794 = _16789 * _16717;
                precise float _16797 = _16635 * (-0.5f);
                uint _16799 = _16793 ? asuint(_16797) : _16518;
                precise float _16800 = (-0.0f) - _16777;
                precise float _16802 = (-0.0f) - asfloat(_16793 ? asuint(_16794) : 0u);
                precise float _16803 = _16791 * _16800;
                precise float _16804 = _16803 + _16802;
                precise float _16807 = (-0.0f) - _16787;
                precise float _16809 = _16778 * _16807;
                precise float _16810 = _16809 + asfloat(_16793 ? asuint(_16804) : 0u);
                precise float _16814 = _16773 * asfloat(_16793 ? asuint(_16810) : 0u);
                uint _16816 = _16793 ? asuint(_16814) : 0u;
                float _16817 = abs(_16773);
                uint _16820 = asuint(_16817) | _16761;
                float _16827 = asfloat(_16816);
                float _16828 = asfloat(_16799);
                float _16829 = min(_16827, _16828);
                precise float _16846 = 0.5f * asfloat(_16793 ? asuint(((_16820 & 2147483647u) == 0u) ? asfloat(_16820) : min(_16817, _16760)) : asuint(_16773));
                precise float _16852 = 1.5f * abs(asfloat(_16793 ? asuint(((((_16816 & 2147483647u) > 2139095040u) || ((_16799 & 2147483647u) > 2139095040u)) || ((_16761 & 2147483647u) > 2139095040u)) ? min(_16829, _16760) : max(_16829, min(max(_16827, _16828), _16760))) : _16761));
                precise float _16853 = _16852 + asfloat(_16793 ? asuint(_16846) : 0u);
                uint _16859 = min((((_205 + 288u) >> 5u) << 2u), 2147483584u);
                uint _16864 = asuint(asfloat(table_lists.Load<uint>((_16859 >> 2u) * 4 + 0)));
                uint _16865 = min(_16864, NULL_SLOT);
                uint _16874 = asuint(asfloat(view_shifts.Load<uint>((min((min(_16864, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                uint _16877 = min((_16599 + 528u), 2147483584u) >> 2u;
                float4 _16890 = asfloat(uint4(heap_ByteAddressBuffer(_16600).Load<uint>(_16877 * 4 + 0), heap_ByteAddressBuffer(_16600).Load<uint>((_16877 + 1u) * 4 + 0), heap_ByteAddressBuffer(_16600).Load<uint>((_16877 + 2u) * 4 + 0), heap_ByteAddressBuffer(_16600).Load<uint>((_16877 + 3u) * 4 + 0)));
                uint _16897 = min((_16599 + 544u), 2147483584u) >> 2u;
                float4 _16910 = asfloat(uint4(heap_ByteAddressBuffer(_16600).Load<uint>(_16897 * 4 + 0), heap_ByteAddressBuffer(_16600).Load<uint>((_16897 + 1u) * 4 + 0), heap_ByteAddressBuffer(_16600).Load<uint>((_16897 + 2u) * 4 + 0), heap_ByteAddressBuffer(_16600).Load<uint>((_16897 + 3u) * 4 + 0)));
                uint _16917 = min((_16599 + 560u), 2147483584u) >> 2u;
                float4 _16930 = asfloat(uint4(heap_ByteAddressBuffer(_16600).Load<uint>(_16917 * 4 + 0), heap_ByteAddressBuffer(_16600).Load<uint>((_16917 + 1u) * 4 + 0), heap_ByteAddressBuffer(_16600).Load<uint>((_16917 + 2u) * 4 + 0), heap_ByteAddressBuffer(_16600).Load<uint>((_16917 + 3u) * 4 + 0)));
                float _16931 = _16930.x;
                float _16932 = _16930.y;
                float _16933 = _16930.z;
                float _16934 = _16930.w;
                uint _16935 = 580u + _16874;
                uint _16943 = 584u + _16874;
                precise float _16951 = _16890.x * _16784;
                precise float _16952 = _16910.x * _16784;
                precise float _16953 = _16931 * _16784;
                precise float _16954 = _16890.y * _16781;
                precise float _16955 = _16954 + _16951;
                precise float _16956 = _16910.y * _16781;
                precise float _16957 = _16956 + _16952;
                precise float _16958 = _16932 * _16781;
                precise float _16959 = _16958 + _16953;
                precise float _16960 = _16890.z * _16786;
                precise float _16961 = _16960 + _16955;
                precise float _16962 = _16910.z * _16786;
                precise float _16963 = _16962 + _16957;
                precise float _16964 = _16933 * _16786;
                precise float _16965 = _16964 + _16959;
                precise float _16966 = _16890.w + _16961;
                precise float _16967 = _16910.w + _16963;
                precise float _16968 = _16934 + _16965;
                precise float _16969 = _16966 * 2.0f;
                precise float _16970 = _16969 + (-1.0f);
                precise float _16972 = _16967 * 2.0f;
                precise float _16973 = _16972 + (-1.0f);
                uint _16979 = 2147483647u & asuint(_16970);
                uint _16980 = 2147483647u & asuint(_16973);
                uint _17018;
                uint _17019;
                uint _17020;
                uint _17021;
                if ((!(abs(_16970) > 1.0f)) ? (!(!(abs(_16973) > 1.0f))) : true)
                {
                    _17018 = 0u;
                    _17019 = 0u;
                    _17020 = 0u;
                    _17021 = 1065353216u;
                }
                else
                {
                    precise float _17004 = (-0.89999997615814208984375f) + ((((_16979 | _16980) & 2147483647u) == 0u) ? asfloat(_16979 & _16980) : max(asfloat(_16979), asfloat(_16980)));
                    precise float _17005 = 10.0f * _17004;
                    float4 _17010 = heap_Texture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((min((((_205 + 1248u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0))), NULL_SLOT)).SampleLevel(_62, float2(_16966, _16967), 1.0f);
                    _17018 = asuint(_17010.x);
                    _17019 = asuint(_17010.y);
                    _17020 = asuint(_17010.z);
                    _17021 = asuint(clamp(_17005, 0.0f, 1.0f));
                }
                uint _17025 = min((((_205 + 1888u) >> 5u) << 2u), 2147483584u);
                precise float _17036 = (-0.0f) - asfloat(_17018);
                precise float _17037 = _16968 * asfloat(_17019);
                precise float _17038 = _17037 + _17036;
                float _17043 = ((asuint(_17038) & 2147483647u) == 0u) ? 0.0f : max(0.0f, _17038);
                uint _17047 = _17020 | asuint(_17043);
                uint _17052 = (1u == (1u & (_287 >> 3u))) ? 1065353216u : 0u;
                precise float _17053 = (-1.44269502162933349609375f) * (((_17047 & 2147483647u) == 0u) ? asfloat(_17047) : min(asfloat(_17020), _17043));
                float4 _17054 = heap_Texture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((_17025 >> 2u) * 4 + 0))), NULL_SLOT)).Load(int3(uint2(_99, _143), 0u));
                float _17056 = _17054.x;
                uint _17057 = asuint(_17056);
                precise float _17059 = asfloat(heap_ByteAddressBuffer(_16865).Load<uint>((min(((_16943 < _16874) ? 584u : _16943), 2147483584u) >> 2u) * 4 + 0)) + exp2(_17053);
                float _17060 = clamp(_17059, 0.0f, 1.0f);
                precise float _17061 = asfloat(heap_ByteAddressBuffer(_16865).Load<uint>((min(((_16935 < _16874) ? 580u : _16935), 2147483584u) >> 2u) * 4 + 0)) - _17060;
                uint _17066 = asuint(asfloat(table_lists.Load<uint>((_16137 >> 2u) * 4 + 0)));
                bool _17068 = (_17066 >> 31u) != 0u;
                uint _17072 = min((_17068 ? HEAP_VIEW_SLOT : _17066), NULL_SLOT);
                uint _17076 = min(((_17068 ? (_17066 << 4u) : 0u) + 176u), 2147483584u) >> 2u;
                float4 _17089 = asfloat(uint4(heap_ByteAddressBuffer(_17072).Load<uint>(_17076 * 4 + 0), heap_ByteAddressBuffer(_17072).Load<uint>((_17076 + 1u) * 4 + 0), heap_ByteAddressBuffer(_17072).Load<uint>((_17076 + 2u) * 4 + 0), heap_ByteAddressBuffer(_17072).Load<uint>((_17076 + 3u) * 4 + 0)));
                float _17091 = _17089.y;
                float _17093 = _17089.w;
                precise float _17095 = asfloat(_17021) * _17061;
                precise float _17096 = _17095 + _17060;
                precise float _17097 = _17089.z - _17093;
                precise float _17098 = _17096 * _17097;
                precise float _17099 = _17098 + _17093;
                float _17108 = (((_17052 | _17057) & 2147483647u) == 0u) ? asfloat(_17052 & _17057) : max(asfloat(_17052), _17056);
                bool _17109 = 0.0f < _17108;
                uint _17142;
                if (_17109)
                {
                    uint _17114 = asuint(asfloat(table_lists.Load<uint>((_16137 >> 2u) * 4 + 0)));
                    bool _17116 = (_17114 >> 31u) != 0u;
                    uint _17120 = min((_17116 ? HEAP_VIEW_SLOT : _17114), NULL_SLOT);
                    uint _17124 = min(((_17116 ? (_17114 << 4u) : 0u) + 192u), 2147483584u) >> 2u;
                    float4 _17132 = asfloat(uint4(_920, _920, heap_ByteAddressBuffer(_17120).Load<uint>((_17124 + 2u) * 4 + 0), heap_ByteAddressBuffer(_17120).Load<uint>((_17124 + 3u) * 4 + 0)));
                    float _17134 = _17132.w;
                    precise float _17135 = _17132.z - _17134;
                    precise float _17136 = _17096 * _17135;
                    precise float _17137 = _17136 + _17134;
                    precise float _17138 = _17137 - _17099;
                    precise float _17139 = _17108 * _17138;
                    precise float _17140 = _17139 + _17099;
                    _17142 = asuint(_17140);
                }
                else
                {
                    _17142 = asuint(_17099);
                }
                uint _17144 = 127u & _99;
                float _17145 = asfloat(_17142);
                precise float _17146 = (-0.0f) - _17145;
                precise float _17147 = _17146 * _17145;
                precise float _17148 = _17147 + 1.0f;
                uint _17149 = 16256u & (_143 << 7u);
                float _17150 = sqrt(_17148);
                uint _17155 = asuint(asfloat(table_lists.Load<uint>((_16137 >> 2u) * 4 + 0)));
                bool _17157 = (_17155 >> 31u) != 0u;
                uint _17161 = min((_17157 ? HEAP_VIEW_SLOT : _17155), NULL_SLOT);
                uint _17176 = min((((_205 + 576u) >> 5u) << 2u), 2147483584u);
                uint _17187 = _201 ? 0u : ((asuint(asfloat(uint4(_920, _920, _920, heap_ByteAddressBuffer(_17161).Load<uint>(((min(((_17157 ? (_17155 << 4u) : 0u) + 208u), 2147483584u) >> 2u) + 3u) * 4 + 0))).w) << 14u) & 114688u);
                uint _17193 = asuint(heap_Buffer_float4(min(asuint(asfloat(table_lists.Load<uint>((_17176 >> 2u) * 4 + 0))), NULL_SLOT)).Load(min(((_17144 | _17187) | _17149), 134217727u)).x);
                precise float _17202 = 0.5f + float(_17193 & 255u);
                precise float _17203 = 0.5f + float((_17193 >> 8u) & 255u);
                precise float _17204 = 0.5f + float((_17193 >> 16u) & 255u);
                precise float _17205 = 0.00390625f * _17202;
                precise float _17206 = 0.00390625f * _17203;
                precise float _17208 = 0.00390625f * _17204;
                precise float _17209 = _17205 * 2.0f;
                precise float _17210 = _17209 + (-1.0f);
                uint _17211 = asuint(_17210);
                precise float _17212 = _17206 * 2.0f;
                precise float _17213 = _17212 + (-1.0f);
                bool _17217 = abs(_17210) > abs(_17213);
                precise float _17218 = 1.0f / _17210;
                precise float _17222 = _17213 * asfloat(_17217 ? asuint(_17218) : _16980);
                uint _17224 = _17217 ? asuint(_17222) : asuint(_17213);
                float _17225 = asfloat(_17224);
                precise float _17226 = 0.785398185253143310546875f * _17225;
                bool _17229 = !_17217;
                precise float _17230 = 1.0f / _17225;
                precise float _17234 = _17210 * asfloat(_17229 ? asuint(_17230) : asuint(_17206));
                precise float _17238 = asfloat(_17229 ? asuint(_17234) : _17211) * (-0.785398185253143310546875f);
                precise float _17239 = _17238 + 1.57079637050628662109375f;
                uint _17246 = min((((_205 + 960u) >> 5u) << 2u), 2147483584u);
                uint _17258 = min((((_205 + 1344u) >> 5u) << 2u), 2147483584u);
                uint _17270 = min((((_205 + 1088u) >> 5u) << 2u), 2147483584u);
                float _17279 = asfloat(_17229 ? asuint(_17239) : (_17217 ? asuint(_17226) : _16128));
                precise float _17280 = 0.15915493667125701904296875f * _17279;
                precise float _17281 = 255.0f * _16636.w;
                precise float _17282 = 255.0f * _16636.z;
                precise float _17286 = (-0.0f) - trunc(_17280);
                precise float _17287 = _17279 * 0.15915493667125701904296875f;
                precise float _17288 = _17287 + _17286;
                precise float _17290 = _17288 - round(_17288);
                float _17292 = (_17288 == 0.0f) ? _17288 : _17290;
                precise float _17293 = _17292 * 6.283185482025146484375f;
                float _17295 = abs(_17292);
                float4 _17305 = heap_Texture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((_17270 >> 2u) * 4 + 0))), NULL_SLOT)).Load(int3(uint2(_99, _143), 0u));
                uint _17310 = asuint(_17305.z);
                float _17311 = _17305.w;
                uint _17312 = asuint(_17311);
                uint _17319 = min((((_97 + 480u) >> 5u) << 2u), 2147483584u);
                uint _17324 = asuint(asfloat(table_lists.Load<uint>((_17319 >> 2u) * 4 + 0)));
                bool _17326 = (_17324 >> 31u) != 0u;
                uint _17329 = _17326 ? (_17324 << 4u) : 0u;
                uint _17330 = min((_17326 ? HEAP_VIEW_SLOT : _17324), NULL_SLOT);
                uint _17334 = min((_17329 + 208u), 2147483584u) >> 2u;
                float3 _17344 = asfloat(uint3(heap_ByteAddressBuffer(_17330).Load<uint>(_17334 * 4 + 0), heap_ByteAddressBuffer(_17330).Load<uint>((_17334 + 1u) * 4 + 0), heap_ByteAddressBuffer(_17330).Load<uint>((_17334 + 2u) * 4 + 0)));
                uint _17350 = min((_17329 + 224u), 2147483584u) >> 2u;
                float3 _17360 = asfloat(uint3(heap_ByteAddressBuffer(_17330).Load<uint>(_17350 * 4 + 0), heap_ByteAddressBuffer(_17330).Load<uint>((_17350 + 1u) * 4 + 0), heap_ByteAddressBuffer(_17330).Load<uint>((_17350 + 2u) * 4 + 0)));
                float _17364 = asfloat(_17229 ? _17224 : _17211);
                precise float _17365 = _17364 * ((_17295 == 0.5f) ? 0.0f : sin(_17293));
                precise float _17366 = _17364 * ((_17295 == 0.25f) ? 0.0f : cos(_17293));
                precise float _17367 = _17150 * _17365;
                precise float _17368 = _17150 * _17366;
                precise float _17369 = _17367 * _17367;
                precise float _17370 = _17368 * _17368;
                precise float _17371 = _17370 + _17369;
                precise float _17372 = _17360.x * _17367;
                precise float _17373 = 1.0f - _17371;
                precise float _17374 = _17344.x * _17368;
                precise float _17375 = _17374 + _17372;
                float _17376 = sqrt(_17373);
                precise float _17377 = _17360.y * _17367;
                precise float _17378 = _17360.z * _17367;
                precise float _17379 = _17344.y * _17368;
                precise float _17380 = _17379 + _17377;
                precise float _17381 = _17344.z * _17368;
                precise float _17382 = _17381 + _17378;
                precise float _17383 = (-0.0f) - asfloat(uint3(_920, _920, heap_ByteAddressBuffer(_16600).Load<uint>(((min(_16599, 2147483584u) >> 2u) + 2u) * 4 + 0))).z;
                precise float _17384 = _17383 * _17376;
                precise float _17385 = _17384 + _17375;
                uint _17386 = asuint(_17385);
                precise float _17387 = (-0.0f) - asfloat(uint3(_920, _920, heap_ByteAddressBuffer(_16600).Load<uint>(((min((_16599 + 16u), 2147483584u) >> 2u) + 2u) * 4 + 0))).z;
                precise float _17388 = _17376 * _17387;
                precise float _17389 = _17388 + _17380;
                uint _17390 = asuint(_17389);
                precise float _17391 = 255.0f * heap_Texture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((_17246 >> 2u) * 4 + 0))), NULL_SLOT)).Load(int3(uint2(_99, _143), 0u)).w;
                precise float _17394 = (-0.0f) - asfloat(uint3(_920, _920, heap_ByteAddressBuffer(_16600).Load<uint>(((min((_16599 + 32u), 2147483584u) >> 2u) + 2u) * 4 + 0))).z;
                precise float _17395 = _17394 * _17376;
                precise float _17396 = _17395 + _17382;
                uint _17397 = asuint(_17396);
                uint _17400 = 31u & uint(_17391);
                uint _17441;
                if (0u != _17400)
                {
                    uint _33510;
                    if (1u != _17400)
                    {
                        uint _33509;
                        if (2u != _17400)
                        {
                            uint _33508;
                            if (3u != _17400)
                            {
                                uint _33507;
                                if (4u != _17400)
                                {
                                    uint _33506;
                                    if (5u != _17400)
                                    {
                                        uint _33505;
                                        if (6u != _17400)
                                        {
                                            uint _33504;
                                            if (7u != _17400)
                                            {
                                                uint _33503;
                                                if (8u != _17400)
                                                {
                                                    uint _33502;
                                                    if (9u != _17400)
                                                    {
                                                        uint _33501;
                                                        if (10u != _17400)
                                                        {
                                                            uint _33500;
                                                            if (11u != _17400)
                                                            {
                                                                uint _33499;
                                                                if (12u != _17400)
                                                                {
                                                                    uint _33498;
                                                                    if (28u != _17400)
                                                                    {
                                                                        uint _33497;
                                                                        if (29u != _17400)
                                                                        {
                                                                            uint _33496;
                                                                            if (13u != _17400)
                                                                            {
                                                                                uint _33495;
                                                                                if (14u != _17400)
                                                                                {
                                                                                    uint _33494;
                                                                                    if (15u != _17400)
                                                                                    {
                                                                                        uint _33493;
                                                                                        if (16u != _17400)
                                                                                        {
                                                                                            uint _33492;
                                                                                            if (17u != _17400)
                                                                                            {
                                                                                                uint _33491;
                                                                                                if (18u != _17400)
                                                                                                {
                                                                                                    uint _33490;
                                                                                                    if (19u != _17400)
                                                                                                    {
                                                                                                        uint _33489;
                                                                                                        if (20u != _17400)
                                                                                                        {
                                                                                                            uint _33488;
                                                                                                            if (21u != _17400)
                                                                                                            {
                                                                                                                uint _33487;
                                                                                                                if (22u != _17400)
                                                                                                                {
                                                                                                                    uint _33486;
                                                                                                                    if (23u != _17400)
                                                                                                                    {
                                                                                                                        bool _17427 = 24u != _17400;
                                                                                                                        uint _17428 = _17427 ? 33280u : 32832u;
                                                                                                                        bool _17429 = 25u != _17400;
                                                                                                                        bool _17431 = _17427 && _17429;
                                                                                                                        _33486 = _17431 ? ((_17427 && (_17429 && (26u != _17400))) ? (_17431 ? ((_17427 && (_17429 && (27u == _17400))) ? 135184u : 0u) : _17428) : 135168u) : _17428;
                                                                                                                    }
                                                                                                                    else
                                                                                                                    {
                                                                                                                        _33486 = 576u;
                                                                                                                    }
                                                                                                                    _33487 = _33486;
                                                                                                                }
                                                                                                                else
                                                                                                                {
                                                                                                                    _33487 = 1570u;
                                                                                                                }
                                                                                                                _33488 = _33487;
                                                                                                            }
                                                                                                            else
                                                                                                            {
                                                                                                                _33488 = 1058u;
                                                                                                            }
                                                                                                            _33489 = _33488;
                                                                                                        }
                                                                                                        else
                                                                                                        {
                                                                                                            _33489 = 10u;
                                                                                                        }
                                                                                                        _33490 = _33489;
                                                                                                    }
                                                                                                    else
                                                                                                    {
                                                                                                        _33490 = 44u;
                                                                                                    }
                                                                                                    _33491 = _33490;
                                                                                                }
                                                                                                else
                                                                                                {
                                                                                                    _33491 = 12u;
                                                                                                }
                                                                                                _33492 = _33491;
                                                                                            }
                                                                                            else
                                                                                            {
                                                                                                _33492 = 4097u;
                                                                                            }
                                                                                            _33493 = _33492;
                                                                                        }
                                                                                        else
                                                                                        {
                                                                                            _33493 = 3u;
                                                                                        }
                                                                                        _33494 = _33493;
                                                                                    }
                                                                                    else
                                                                                    {
                                                                                        _33494 = 98305u;
                                                                                    }
                                                                                    _33495 = _33494;
                                                                                }
                                                                                else
                                                                                {
                                                                                    _33495 = 32769u;
                                                                                }
                                                                                _33496 = _33495;
                                                                            }
                                                                            else
                                                                            {
                                                                                _33496 = 5u;
                                                                            }
                                                                            _33497 = _33496;
                                                                        }
                                                                        else
                                                                        {
                                                                            _33497 = 8224u;
                                                                        }
                                                                        _33498 = _33497;
                                                                    }
                                                                    else
                                                                    {
                                                                        _33498 = 262144u;
                                                                    }
                                                                    _33499 = _33498;
                                                                }
                                                                else
                                                                {
                                                                    _33499 = 98304u;
                                                                }
                                                                _33500 = _33499;
                                                            }
                                                            else
                                                            {
                                                                _33500 = 32768u;
                                                            }
                                                            _33501 = _33500;
                                                        }
                                                        else
                                                        {
                                                            _33501 = 16384u;
                                                        }
                                                        _33502 = _33501;
                                                    }
                                                    else
                                                    {
                                                        _33502 = 512u;
                                                    }
                                                    _33503 = _33502;
                                                }
                                                else
                                                {
                                                    _33503 = 4096u;
                                                }
                                                _33504 = _33503;
                                            }
                                            else
                                            {
                                                _33504 = 8u;
                                            }
                                            _33505 = _33504;
                                        }
                                        else
                                        {
                                            _33505 = 128u;
                                        }
                                        _33506 = _33505;
                                    }
                                    else
                                    {
                                        _33506 = 16u;
                                    }
                                    _33507 = _33506;
                                }
                                else
                                {
                                    _33507 = 64u;
                                }
                                _33508 = _33507;
                            }
                            else
                            {
                                _33508 = 2u;
                            }
                            _33509 = _33508;
                        }
                        else
                        {
                            _33509 = 4u;
                        }
                        _33510 = _33509;
                    }
                    else
                    {
                        _33510 = 1u;
                    }
                    _17441 = _33510;
                }
                else
                {
                    _17441 = 0u;
                }
                uint _17446 = asuint(asfloat(table_lists.Load<uint>((_107 >> 2u) * 4 + 0)));
                uint _17447 = min(_17446, NULL_SLOT);
                uint _17456 = asuint(asfloat(view_shifts.Load<uint>((min((min(_17446, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                float _17457 = float(int(_99));
                float _17458 = float(int(_143));
                uint _17464 = min(asuint(asfloat(table_lists.Load<uint>((_17258 >> 2u) * 4 + 0))), NULL_SLOT);
                uint _17467 = 68u + _17456;
                float _17474 = asfloat(heap_ByteAddressBuffer(_17447).Load<uint>((min(((_17467 < _17456) ? 68u : _17467), 2147483584u) >> 2u) * 4 + 0));
                uint _17475 = 72u + _17456;
                uint _17483 = 76u + _17456;
                float _17490 = asfloat(heap_ByteAddressBuffer(_17447).Load<uint>((min(((_17483 < _17456) ? 76u : _17483), 2147483584u) >> 2u) * 4 + 0));
                uint _17491 = 80u + _17456;
                float _17498 = asfloat(heap_ByteAddressBuffer(_17447).Load<uint>((min(((_17491 < _17456) ? 80u : _17491), 2147483584u) >> 2u) * 4 + 0));
                uint _17502 = min((((_205 + 1152u) >> 5u) << 2u), 2147483584u);
                precise float _17511 = _17474 + (-1.0f);
                precise float _17512 = asfloat(heap_ByteAddressBuffer(_17447).Load<uint>((min(((_17475 < _17456) ? 72u : _17475), 2147483584u) >> 2u) * 4 + 0)) + (-1.0f);
                uint _17514 = uint(int(_17512));
                uint _17515 = uint(int(_17511));
                precise float _17516 = 0.5f + _17457;
                uint _17517 = (_17457 == _17511) ? 4294967295u : 1u;
                uint _17520 = (int(_143) < int(0u)) ? _143 : 0u;
                uint _17522 = (int(_143) > int(0u)) ? _143 : 0u;
                uint _17524 = (int(_17522) < int(_17514)) ? _17522 : _17514;
                precise float _17527 = 0.5f + _17458;
                precise float _17528 = _17490 * _17516;
                uint _17529 = _17517 + _99;
                uint _17530 = (_17458 == _17512) ? 4294967295u : 1u;
                float _17531 = float(int(_17517));
                precise float _17532 = _17498 * _17527;
                precise float _17533 = _17528 * 2.0f;
                precise float _17534 = _17533 + (-1.0f);
                uint _17536 = (int(_17529) < int(0u)) ? _17529 : 0u;
                uint _17538 = (int(_17529) > int(0u)) ? _17529 : 0u;
                uint _17540 = (int(_17538) < int(_17515)) ? _17538 : _17515;
                uint _17543 = _17530 + _143;
                uint _17545 = (int(_99) < int(0u)) ? _99 : 0u;
                uint _17547 = (int(_99) > int(0u)) ? _99 : 0u;
                uint _17549 = (int(_17547) < int(_17515)) ? _17547 : _17515;
                float _17552 = float(int(_17530));
                precise float _17553 = _17532 * (-2.0f);
                precise float _17554 = _17553 + 1.0f;
                precise float _17555 = _17531 + _17531;
                uint _17557 = (int(_17543) < int(0u)) ? _17543 : 0u;
                uint _17559 = (int(_17543) > int(0u)) ? _17543 : 0u;
                uint _17561 = (int(_17559) < int(_17514)) ? _17559 : _17514;
                precise float _17567 = 0.0f * _17498;
                precise float _17568 = _17567 + _17554;
                precise float _17569 = _17490 * _17555;
                precise float _17570 = _17569 + _17534;
                float4 _17574 = heap_Texture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((_17502 >> 2u) * 4 + 0))), NULL_SLOT)).Load(int3(uint2(_99, _143), 0u));
                uint _17580 = 8u + _17456;
                float _17587 = asfloat(heap_ByteAddressBuffer(_17447).Load<uint>((min(((_17580 < _17456) ? 8u : _17580), 2147483584u) >> 2u) * 4 + 0));
                uint _17588 = 12u + _17456;
                uint _17596 = 16u + _17456;
                float _17603 = asfloat(heap_ByteAddressBuffer(_17447).Load<uint>((min(((_17596 < _17456) ? 16u : _17596), 2147483584u) >> 2u) * 4 + 0));
                uint _17604 = 20u + _17456;
                float _17611 = asfloat(heap_ByteAddressBuffer(_17447).Load<uint>((min(((_17604 < _17456) ? 20u : _17604), 2147483584u) >> 2u) * 4 + 0));
                uint _17612 = 24u + _17456;
                float _17619 = asfloat(heap_ByteAddressBuffer(_17447).Load<uint>((min(((_17612 < _17456) ? 24u : _17612), 2147483584u) >> 2u) * 4 + 0));
                uint _17620 = 28u + _17456;
                float _17627 = asfloat(heap_ByteAddressBuffer(_17447).Load<uint>((min(((_17620 < _17456) ? 28u : _17620), 2147483584u) >> 2u) * 4 + 0));
                uint _17628 = 32u + _17456;
                float _17635 = asfloat(heap_ByteAddressBuffer(_17447).Load<uint>((min(((_17628 < _17456) ? 32u : _17628), 2147483584u) >> 2u) * 4 + 0));
                uint _17636 = 36u + _17456;
                float _17643 = asfloat(heap_ByteAddressBuffer(_17447).Load<uint>((min(((_17636 < _17456) ? 36u : _17636), 2147483584u) >> 2u) * 4 + 0));
                precise float _17644 = (-0.0f) - _17490;
                precise float _17645 = 0.0f * _17644;
                precise float _17646 = _17645 + _17534;
                precise float _17647 = asfloat(heap_ByteAddressBuffer(_17447).Load<uint>((min(((_17588 < _17456) ? 12u : _17588), 2147483584u) >> 2u) * 4 + 0)) + 1.0f;
                precise float _17648 = _17635 * _17568;
                precise float _17650 = _17647 - asfloat(2147483647u & asuint(heap_Texture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((_17258 >> 2u) * 4 + 0))), NULL_SLOT)).Load(int3(uint2(_99, _143), 0u)).x));
                precise float _17651 = _17627 * _17570;
                precise float _17652 = _17651 + _17648;
                precise float _17653 = 1.0f / _17650;
                precise float _17654 = _17643 + _17652;
                precise float _17655 = _17587 * _17653;
                precise float _17656 = _16777 * _17655;
                precise float _17657 = _17656 + 0.0f;
                precise float _17658 = _16717 * _17655;
                precise float _17659 = _17658 + 0.0f;
                precise float _17660 = _16778 * _17655;
                precise float _17661 = _17660 + 0.0f;
                precise float _17662 = _17552 + _17552;
                precise float _17663 = _17611 * _17568;
                precise float _17664 = _16657 * _17568;
                precise float _17665 = (-0.0f) - _17662;
                precise float _17666 = _17665 * _17498;
                precise float _17667 = _17666 + _17554;
                precise float _17668 = _17603 * _17570;
                precise float _17669 = _17668 + _17663;
                precise float _17670 = _16649 * _17570;
                precise float _17671 = _17670 + _17664;
                precise float _17672 = _17611 * _17667;
                precise float _17673 = _17635 * _17667;
                precise float _17674 = _16657 * _17667;
                precise float _17675 = _16665 + _17671;
                precise float _17676 = _17619 + _17669;
                precise float _17677 = _17603 * _17646;
                precise float _17678 = _17677 + _17672;
                precise float _17679 = _17627 * _17646;
                precise float _17680 = _17679 + _17673;
                precise float _17681 = _16649 * _17646;
                precise float _17682 = _17681 + _17674;
                precise float _17683 = _17619 + _17678;
                precise float _17684 = _16665 + _17682;
                precise float _17686 = _17647 - abs(heap_Texture2D_float4(_17464).Load(int3(uint2((int(_17536) > int(_17540)) ? _17536 : _17540, (int(_17520) > int(_17524)) ? _17520 : _17524), 0u)).x);
                precise float _17688 = _17647 - abs(heap_Texture2D_float4(_17464).Load(int3(uint2((int(_17545) > int(_17549)) ? _17545 : _17549, (int(_17557) > int(_17561)) ? _17557 : _17561), 0u)).x);
                precise float _17689 = 255.0f * _17574.x;
                precise float _17690 = 255.0f * _17574.y;
                precise float _17691 = 1.0f / _17686;
                precise float _17692 = 255.0f * _17574.z;
                precise float _17695 = 1.0f / _17688;
                uint _17698 = (uint(_17690) << 8u) | uint(_17689);
                precise float _17699 = _17587 * _17691;
                precise float _17700 = _17643 + _17680;
                precise float _17703 = _17587 * _17695;
                precise float _17705 = (-0.0f) - _17661;
                precise float _17706 = _17699 * _17675;
                precise float _17707 = _17706 + _17705;
                precise float _17710 = (-0.0f) - _17657;
                precise float _17711 = _17703 * _17683;
                precise float _17712 = _17711 + _17710;
                precise float _17713 = _17699 * _17676;
                precise float _17714 = _17713 + _17710;
                precise float _17716 = (-0.0f) - _17659;
                precise float _17717 = _17699 * _17654;
                precise float _17718 = _17717 + _17716;
                precise float _17719 = _17703 * _17684;
                precise float _17720 = _17719 + _17705;
                precise float _17721 = _17707 * _17712;
                precise float _17722 = _17703 * _17700;
                precise float _17723 = _17722 + _17716;
                precise float _17724 = 0.00024420025874860584735870361328125f * float(4095u & _17698);
                precise float _17725 = _17718 * _17720;
                precise float _17726 = (-0.0f) - _17721;
                precise float _17727 = _17714 * _17720;
                precise float _17728 = _17727 + _17726;
                precise float _17730 = _17714 * _17723;
                precise float _17731 = _17724 * 2.0f;
                precise float _17732 = _17731 + (-1.0f);
                precise float _17733 = (-0.0f) - _17725;
                precise float _17734 = _17707 * _17723;
                precise float _17735 = _17734 + _17733;
                precise float _17736 = _17728 * _17728;
                precise float _17737 = 0.00024420025874860584735870361328125f * float((((uint(_17692) << 16u) | _17698) >> 12u) & 4095u);
                precise float _17738 = (-0.0f) - _17730;
                precise float _17739 = _17718 * _17712;
                precise float _17740 = _17739 + _17738;
                precise float _17742 = 1.0f - abs(_17732);
                precise float _17744 = _17735 * _17735;
                precise float _17745 = _17744 + _17736;
                precise float _17746 = _17737 * 2.0f;
                precise float _17747 = _17746 + (-1.0f);
                precise float _17748 = _17740 * _17740;
                precise float _17749 = _17748 + _17745;
                precise float _17751 = _17742 - abs(_17747);
                float _17753 = rsqrt(_17749);
                precise float _17754 = (-0.0f) - _17751;
                float _17760 = clamp(((asuint(_17754) & 2147483647u) == 0u) ? _17754 : max(_17754, _17754), 0.0f, 1.0f);
                precise float _17761 = (-0.0f) - _17760;
                precise float _17764 = _17753 * _17728;
                precise float _17765 = _17747 + ((0.0f <= _17747) ? _17761 : _17760);
                precise float _17768 = _17753 * _17735;
                precise float _17769 = _17753 * _17740;
                float _17770 = asfloat((_17517 != _17530) ? 3212836864u : 1065353216u);
                precise float _17771 = _17770 * _17764;
                precise float _17773 = _17770 * _17768;
                precise float _17774 = _17770 * _17769;
                precise float _17775 = 1.0f - _17574.w;
                uint _17776 = asuint(_17775);
                precise float _17777 = _17771 * _17771;
                precise float _17778 = _17732 + ((0.0f <= _17732) ? _17761 : _17760);
                precise float _17779 = _17765 * _17765;
                precise float _17780 = _17773 * _17773;
                precise float _17781 = _17780 + _17777;
                precise float _17782 = _17778 * _17778;
                precise float _17783 = _17782 + _17779;
                precise float _17784 = _17774 * _17774;
                precise float _17785 = _17784 + _17781;
                precise float _17786 = _17751 * _17751;
                precise float _17787 = _17786 + _17783;
                float _17788 = rsqrt(_17785);
                float _17789 = rsqrt(_17787);
                precise float _17790 = _17778 * _17789;
                uint _17791 = asuint(_17790);
                precise float _17792 = _17765 * _17789;
                precise float _17794 = _17751 * _17789;
                uint _17795 = asuint(_17794);
                precise float _17796 = _17788 * _17771;
                precise float _17797 = _17788 * _17773;
                precise float _17798 = _17788 * _17774;
                uint _18570;
                uint _18571;
                uint _18572;
                uint _18573;
                uint _18574;
                uint _18575;
                if (0u == (128u & _17441))
                {
                    uint _17812 = 9216u & _17441;
                    float4 _17813 = heap_Texture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((min((((_205 + 1856u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0))), NULL_SLOT)).Load(int3(uint2(_99, _143), 0u));
                    float _17815 = _17813.x;
                    uint _17816 = asuint(_17815);
                    float _17818 = _17813.z;
                    float _17820 = _17813.w;
                    bool _17822 = 0u == _17812;
                    uint _17997;
                    uint _17998;
                    uint _17999;
                    uint _18000;
                    uint _18001;
                    uint _18002;
                    if (_17822)
                    {
                        uint _17823 = 5u & _17441;
                        uint _33464;
                        uint _33466;
                        uint _33468;
                        uint _33470;
                        uint _33472;
                        uint _33474;
                        if (5u != _17823)
                        {
                            uint _17825 = 32769u & _17441;
                            uint _17827 = 4097u & _17441;
                            bool _17828 = 32769u != _17825;
                            bool _17829 = 3u != (3u & _17441);
                            bool _17830 = 4097u != _17827;
                            uint _33463;
                            uint _33465;
                            uint _33467;
                            uint _33469;
                            uint _33471;
                            uint _33473;
                            if (_17828 ? (_17829 ? (!_17830) : true) : true)
                            {
                                _33463 = _17825;
                                _33465 = _17441;
                                _33467 = 0u;
                                _33469 = _17827;
                                _33471 = 0u;
                                _33473 = _17312;
                            }
                            else
                            {
                                uint _17834 = 12u & _17441;
                                bool _17835 = 12u == _17834;
                                uint _17902;
                                uint _17903;
                                if (_17835)
                                {
                                    uint _17895;
                                    if (1u == (1u & (_17441 >> 5u)))
                                    {
                                        precise float _17839 = 255.0f * _17818;
                                        precise float _17840 = 255.0f * _17820;
                                        bool _17845 = 32767u < ((uint(_17840) << 8u) + uint(_17839));
                                        uint _17870;
                                        if (_17845)
                                        {
                                            uint _17850 = asuint(asfloat(table_lists.Load<uint>((_16558 >> 2u) * 4 + 0)));
                                            uint _17851 = min(_17850, NULL_SLOT);
                                            uint _17860 = asuint(asfloat(view_shifts.Load<uint>((min((min(_17850, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                                            uint _17861 = 1504u + _17860;
                                            _17870 = asuint(asfloat(heap_ByteAddressBuffer(_17851).Load<uint>((min(((_17861 < _17860) ? 1504u : _17861), 2147483584u) >> 2u) * 4 + 0)));
                                        }
                                        else
                                        {
                                            _17870 = 0u;
                                        }
                                        uint _33485;
                                        if (_17845)
                                        {
                                            _33485 = _17870;
                                        }
                                        else
                                        {
                                            uint _17875 = asuint(asfloat(table_lists.Load<uint>((_16558 >> 2u) * 4 + 0)));
                                            uint _17876 = min(_17875, NULL_SLOT);
                                            uint _17885 = asuint(asfloat(view_shifts.Load<uint>((min((min(_17875, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                                            uint _17886 = 1508u + _17885;
                                            _33485 = asuint(asfloat(heap_ByteAddressBuffer(_17876).Load<uint>((min(((_17886 < _17885) ? 1508u : _17886), 2147483584u) >> 2u) * 4 + 0)));
                                        }
                                        _17895 = _33485;
                                    }
                                    else
                                    {
                                        _17895 = 0u;
                                    }
                                    _17902 = (_17828 && (_17829 && (_17830 && (0.0f < _17311)))) ? (16u | _17441) : _17441;
                                    _17903 = _17895;
                                }
                                else
                                {
                                    _17902 = _17834;
                                    _17903 = 0u;
                                }
                                uint _17987;
                                uint _17988;
                                uint _17989;
                                uint _17990;
                                if (_17835)
                                {
                                    _17987 = _17902;
                                    _17988 = _17827;
                                    _17989 = _17903;
                                    _17990 = _17312;
                                }
                                else
                                {
                                    uint _17904 = 10u & _17441;
                                    bool _17905 = 10u == _17904;
                                    uint _17906 = 16u | _17441;
                                    bool _17908 = 0.0f < _17311;
                                    uint _33475;
                                    uint _33476;
                                    uint _33478;
                                    if (_17905)
                                    {
                                        _33475 = _17905 ? ((_17828 && (_17829 && (_17830 && (_17905 && _17908)))) ? (_17905 ? _17906 : _17904) : _17441) : _17904;
                                        _33476 = _17827;
                                        _33478 = _17312;
                                    }
                                    else
                                    {
                                        uint _17915 = 32832u & _17441;
                                        uint _17981;
                                        uint _17982;
                                        uint _17983;
                                        if (32832u != _17915)
                                        {
                                            uint _17917 = 4096u & _17441;
                                            bool _17918 = 0u == _17917;
                                            uint _17957;
                                            uint _17958;
                                            uint _17959;
                                            if (_17918)
                                            {
                                                uint _17919 = 16u & _17441;
                                                bool _17920 = 0u == _17919;
                                                uint _17934;
                                                uint _17935;
                                                uint _17936;
                                                if (_17920)
                                                {
                                                    uint _17921 = 16897u & _17441;
                                                    bool _17922 = 0u == _17921;
                                                    bool _17929 = _17828 && (_17829 && (_17830 && (_17922 && ((0u != _17441) && _17908))));
                                                    _17934 = _17922 ? (_17929 ? _17312 : 0u) : 0u;
                                                    _17935 = _17922 ? (_17929 ? (_17922 ? _17906 : _17441) : _17441) : _17441;
                                                    _17936 = _17921;
                                                }
                                                else
                                                {
                                                    _17934 = _17919;
                                                    _17935 = _17915;
                                                    _17936 = _17827;
                                                }
                                                uint _33482;
                                                uint _33483;
                                                uint _33484;
                                                if (_17920)
                                                {
                                                    _33482 = _17934;
                                                    _33483 = _17935;
                                                    _33484 = _17936;
                                                }
                                                else
                                                {
                                                    bool _17937 = 27u == _17400;
                                                    precise float _17938 = 255.0f * _17311;
                                                    precise float _17952 = 0.066666670143604278564453125f * asfloat(_17937 ? asuint(float((_17937 ? (((_17937 ? uint(asfloat(_17937 ? asuint(_17938) : _17934)) : _17934) >> 4u) & 15u) : _17934) & 255u)) : _17934);
                                                    _33482 = _17937 ? asuint(_17952) : _17312;
                                                    _33483 = _17441;
                                                    _33484 = _17936;
                                                }
                                                _17957 = _33482;
                                                _17958 = _33483;
                                                _17959 = _33484;
                                            }
                                            else
                                            {
                                                _17957 = _17917;
                                                _17958 = _17915;
                                                _17959 = _17827;
                                            }
                                            uint _33479;
                                            uint _33480;
                                            uint _33481;
                                            if (_17918)
                                            {
                                                _33479 = _17957;
                                                _33480 = _17958;
                                                _33481 = _17959;
                                            }
                                            else
                                            {
                                                bool _17961 = 131088u == (131088u & _17441);
                                                precise float _17962 = 255.0f * _17311;
                                                precise float _17976 = 0.066666670143604278564453125f * asfloat(_17961 ? asuint(float((_17961 ? (((_17961 ? uint(asfloat(_17961 ? asuint(_17962) : 0u)) : 0u) >> 4u) & 15u) : 0u) & 255u)) : 0u);
                                                _33479 = _17961 ? asuint(_17976) : 0u;
                                                _33480 = _17441;
                                                _33481 = _17959;
                                            }
                                            _17981 = _33479;
                                            _17982 = _33480;
                                            _17983 = _33481;
                                        }
                                        else
                                        {
                                            _17981 = 0u;
                                            _17982 = _17441;
                                            _17983 = _17827;
                                        }
                                        _33475 = _17982;
                                        _33476 = _17983;
                                        _33478 = _17981;
                                    }
                                    _17987 = _33475;
                                    _17988 = _33476;
                                    _17989 = 0u;
                                    _17990 = _33478;
                                }
                                _33463 = _17987;
                                _33465 = _17987;
                                _33467 = _17990;
                                _33469 = _17988;
                                _33471 = _17989;
                                _33473 = _17990;
                            }
                            _33464 = _33463;
                            _33466 = _33465;
                            _33468 = _33467;
                            _33470 = _33469;
                            _33472 = _33471;
                            _33474 = _33473;
                        }
                        else
                        {
                            _33464 = _17823;
                            _33466 = _17441;
                            _33468 = 0u;
                            _33470 = _17310;
                            _33472 = 0u;
                            _33474 = _17312;
                        }
                        _17997 = _33464;
                        _17998 = _33466;
                        _17999 = _33468;
                        _18000 = _33470;
                        _18001 = _33472;
                        _18002 = _33474;
                    }
                    else
                    {
                        _17997 = asuint(_17792);
                        _17998 = _17441;
                        _17999 = asuint(_17305.y);
                        _18000 = _17310;
                        _18001 = _17812;
                        _18002 = _17312;
                    }
                    uint _33415;
                    uint _33417;
                    uint _33419;
                    uint _33421;
                    uint _33423;
                    uint _33425;
                    if (_17822)
                    {
                        _33415 = _17998;
                        _33417 = _18001;
                        _33419 = _17999;
                        _33421 = _16792;
                        _33423 = _16790;
                        _33425 = _16788;
                    }
                    else
                    {
                        precise float _18015 = _17474 * _148;
                        precise float _18016 = _18015 + _145;
                        uint _18017 = uint(_18016);
                        uint _18025 = (1u << (_18017 & 31u)) & asuint(heap_Buffer_float4(min(asuint(asfloat(table_lists.Load<uint>((min((((_205 + 160u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0))), NULL_SLOT)).Load(min((_18017 >> 5u), 134217727u)).x);
                        uint _18026 = 8192u & _17998;
                        bool _18027 = 0u != _18025;
                        bool _18028 = 0u == _18026;
                        uint _18457;
                        uint _18458;
                        uint _18459;
                        uint _18460;
                        uint _18461;
                        uint _18462;
                        uint _18463;
                        uint _18464;
                        uint _18465;
                        uint _18466;
                        uint _18467;
                        uint _18468;
                        uint _18469;
                        uint _18470;
                        if (_18028)
                        {
                            uint _18030 = 1u & (_17998 >> 10u);
                            uint _33437;
                            uint _33438;
                            uint _33440;
                            uint _33441;
                            uint _33442;
                            uint _33443;
                            uint _33444;
                            uint _33445;
                            uint _33446;
                            uint _33447;
                            uint _33448;
                            uint _33449;
                            uint _33450;
                            if (1u == _18030)
                            {
                                uint _18036 = asuint(asfloat(table_lists.Load<uint>((_16558 >> 2u) * 4 + 0)));
                                uint _18037 = min(_18036, NULL_SLOT);
                                uint _18046 = asuint(asfloat(view_shifts.Load<uint>((min((min(_18036, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                                precise float _18047 = 255.0f * _17813.y;
                                precise float _18048 = 255.0f * _17815;
                                precise float _18049 = 255.0f * _16638;
                                uint _18050 = uint(_18047);
                                uint _18057 = ((_18050 << 8u) & 1792u) | uint(_18048);
                                uint _18060 = 1500u + _18046;
                                uint _18069 = (0u == (8u & _18050)) ? asuint(_17818) : 0u;
                                bool _18070 = 2047u != _18057;
                                uint _18267;
                                uint _18268;
                                uint _18269;
                                uint _18270;
                                uint _18271;
                                uint _18272;
                                uint _18273;
                                uint _18274;
                                uint _18275;
                                uint _18276;
                                uint _18277;
                                uint _18278;
                                if (_18070)
                                {
                                    uint _18079 = asuint(asfloat(table_lists.Load<uint>((min((((_205 + 480u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                                    uint _18080 = min(_18079, NULL_SLOT);
                                    uint _18089 = asuint(asfloat(view_shifts.Load<uint>((min((min(_18079, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                                    uint _18090 = _18057 * 32u;
                                    uint _18091 = _18090 + _18089;
                                    uint _18095 = min(((_18091 < _18089) ? _18090 : _18091), 2147483584u) >> 2u;
                                    float3 _18105 = asfloat(uint3(heap_ByteAddressBuffer(_18080).Load<uint>(_18095 * 4 + 0), heap_ByteAddressBuffer(_18080).Load<uint>((_18095 + 1u) * 4 + 0), heap_ByteAddressBuffer(_18080).Load<uint>((_18095 + 2u) * 4 + 0)));
                                    float _18106 = _18105.x;
                                    float _18107 = _18105.y;
                                    float _18108 = _18105.z;
                                    uint _18109 = _18090 + 12u;
                                    uint _18110 = _18109 + _18089;
                                    uint _18114 = min(((_18110 < _18089) ? _18109 : _18110), 2147483584u) >> 2u;
                                    float3 _18124 = asfloat(uint3(heap_ByteAddressBuffer(_18080).Load<uint>(_18114 * 4 + 0), heap_ByteAddressBuffer(_18080).Load<uint>((_18114 + 1u) * 4 + 0), heap_ByteAddressBuffer(_18080).Load<uint>((_18114 + 2u) * 4 + 0)));
                                    float _18125 = _18124.x;
                                    uint _18126 = asuint(_18125);
                                    float _18127 = _18124.y;
                                    uint _18128 = asuint(_18127);
                                    float _18129 = _18124.z;
                                    uint _18130 = asuint(_18129);
                                    precise float _18131 = _18107 * _18127;
                                    precise float _18132 = _18106 * _18125;
                                    precise float _18133 = _18132 + _18131;
                                    precise float _18134 = _18108 * _18129;
                                    precise float _18135 = _18134 + _18133;
                                    precise float _18136 = (-0.0f) - _18127;
                                    precise float _18137 = _18136 * _18135;
                                    precise float _18138 = _18137 + _18107;
                                    precise float _18139 = (-0.0f) - _18125;
                                    precise float _18140 = _18139 * _18135;
                                    precise float _18141 = _18140 + _18106;
                                    precise float _18142 = (-0.0f) - _18129;
                                    precise float _18143 = _18142 * _18135;
                                    precise float _18144 = _18143 + _18108;
                                    precise float _18145 = _18138 * _18138;
                                    precise float _18146 = _18141 * _18141;
                                    precise float _18147 = _18146 + _18145;
                                    precise float _18148 = _18144 * _18144;
                                    precise float _18149 = _18148 + _18147;
                                    float _18150 = rsqrt(_18149);
                                    precise float _18151 = _18138 * _18150;
                                    uint _18152 = asuint(_18151);
                                    precise float _18153 = _18144 * _18150;
                                    uint _18154 = asuint(_18153);
                                    precise float _18155 = _18106 * _18129;
                                    precise float _18156 = _18141 * _18150;
                                    uint _18157 = asuint(_18156);
                                    precise float _18158 = _18108 * _18127;
                                    precise float _18159 = (-0.0f) - _18155;
                                    precise float _18160 = _18108 * _18125;
                                    precise float _18161 = _18160 + _18159;
                                    precise float _18162 = (-0.0f) - _18158;
                                    precise float _18163 = _18107 * _18129;
                                    precise float _18164 = _18163 + _18162;
                                    precise float _18165 = _18107 * _18125;
                                    precise float _18166 = _18161 * _18161;
                                    precise float _18167 = (-0.0f) - _18165;
                                    precise float _18168 = _18106 * _18127;
                                    precise float _18169 = _18168 + _18167;
                                    precise float _18170 = _18164 * _18164;
                                    precise float _18171 = _18170 + _18166;
                                    precise float _18172 = _18169 * _18169;
                                    precise float _18173 = _18172 + _18171;
                                    float _18174 = rsqrt(_18173);
                                    precise float _18175 = _18174 * _18164;
                                    uint _18176 = asuint(_18175);
                                    precise float _18177 = _18174 * _18161;
                                    uint _18178 = asuint(_18177);
                                    precise float _18179 = _18174 * _18169;
                                    uint _18180 = asuint(_18179);
                                    uint _33451;
                                    uint _33452;
                                    uint _33453;
                                    uint _33454;
                                    uint _33455;
                                    uint _33456;
                                    uint _33457;
                                    uint _33458;
                                    uint _33459;
                                    uint _33460;
                                    uint _33461;
                                    uint _33462;
                                    if (1.0f > _17818)
                                    {
                                        precise float _18182 = 1.0f - _17818;
                                        uint _18191 = asuint(asfloat(table_lists.Load<uint>((min((((_205 + 2112u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                                        bool _18193 = (_18191 >> 31u) != 0u;
                                        uint _18197 = min((_18193 ? HEAP_VIEW_SLOT : _18191), NULL_SLOT);
                                        uint _18201 = min(((_18193 ? (_18191 << 4u) : 0u) + 48u), 2147483584u) >> 2u;
                                        float4 _18209 = asfloat(uint4(_920, _920, heap_ByteAddressBuffer(_18197).Load<uint>((_18201 + 2u) * 4 + 0), heap_ByteAddressBuffer(_18197).Load<uint>((_18201 + 3u) * 4 + 0)));
                                        float _18210 = _18209.z;
                                        float _18211 = _18209.w;
                                        precise float _18225 = _18211 * asfloat(_17999);
                                        precise float _18227 = _18211 * asfloat(_18000);
                                        float4 _18230 = heap_Texture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((min((((_205 + 704u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0))), NULL_SLOT)).SampleLevel(_63, float2(_18225, _18227), 0.0f);
                                        precise float _18234 = _18230.y * 2.0f;
                                        precise float _18235 = _18234 + (-1.0f);
                                        precise float _18236 = _18230.x * 2.0f;
                                        precise float _18237 = _18236 + (-1.0f);
                                        precise float _18238 = _18210 * _18235;
                                        precise float _18239 = _18210 * _18237;
                                        precise float _18240 = _18177 * _18238;
                                        precise float _18241 = _18175 * _18238;
                                        precise float _18242 = _18179 * _18238;
                                        precise float _18243 = _18151 * _18239;
                                        precise float _18244 = _18243 + _18240;
                                        precise float _18245 = _18156 * _18239;
                                        precise float _18246 = _18245 + _18241;
                                        precise float _18247 = _18153 * _18239;
                                        precise float _18248 = _18247 + _18242;
                                        precise float _18249 = _18182 * _18244;
                                        precise float _18250 = _18249 + _16789;
                                        precise float _18251 = _18182 * _18246;
                                        precise float _18252 = _18251 + _16791;
                                        precise float _18253 = _18182 * _18248;
                                        precise float _18254 = _18253 + _16787;
                                        precise float _18255 = _18250 * _18250;
                                        precise float _18256 = _18252 * _18252;
                                        precise float _18257 = _18256 + _18255;
                                        precise float _18258 = _18254 * _18254;
                                        precise float _18259 = _18258 + _18257;
                                        float _18260 = rsqrt(_18259);
                                        precise float _18261 = _18260 * _18250;
                                        precise float _18263 = _18260 * _18252;
                                        precise float _18265 = _18260 * _18254;
                                        _33451 = _18157;
                                        _33452 = _18154;
                                        _33453 = _18152;
                                        _33454 = _18126;
                                        _33455 = _18128;
                                        _33456 = _18130;
                                        _33457 = asuint(_18263);
                                        _33458 = asuint(_18261);
                                        _33459 = asuint(_18265);
                                        _33460 = _18176;
                                        _33461 = _18180;
                                        _33462 = _18178;
                                    }
                                    else
                                    {
                                        _33451 = _18157;
                                        _33452 = _18154;
                                        _33453 = _18152;
                                        _33454 = _18126;
                                        _33455 = _18128;
                                        _33456 = _18130;
                                        _33457 = _16792;
                                        _33458 = _16790;
                                        _33459 = _16788;
                                        _33460 = _18176;
                                        _33461 = _18180;
                                        _33462 = _18178;
                                    }
                                    _18267 = _33451;
                                    _18268 = _33452;
                                    _18269 = _33453;
                                    _18270 = _33454;
                                    _18271 = _33455;
                                    _18272 = _33456;
                                    _18273 = _33457;
                                    _18274 = _33458;
                                    _18275 = _33459;
                                    _18276 = _33460;
                                    _18277 = _33461;
                                    _18278 = _33462;
                                }
                                else
                                {
                                    _18267 = 1065353216u;
                                    _18268 = 0u;
                                    _18269 = 0u;
                                    _18270 = 0u;
                                    _18271 = 0u;
                                    _18272 = 1065353216u;
                                    _18273 = _16792;
                                    _18274 = _16790;
                                    _18275 = _16788;
                                    _18276 = 0u;
                                    _18277 = 0u;
                                    _18278 = 1065353216u;
                                }
                                float _18280 = asfloat(_18274);
                                precise float _18281 = asfloat(_17997) - _18280;
                                float _18282 = asfloat(_18273);
                                precise float _18283 = _17790 - _18282;
                                float _18284 = asfloat(_18275);
                                precise float _18285 = _17794 - _18284;
                                float _18286 = asfloat(_18069);
                                precise float _18288 = _17775 * _18281;
                                precise float _18289 = _18288 + _18280;
                                precise float _18290 = _17775 * _18283;
                                precise float _18291 = _18290 + _18282;
                                precise float _18292 = _17775 * _18285;
                                precise float _18293 = _18292 + _18284;
                                precise float _18295 = _18289 * _18289;
                                precise float _18296 = _18291 * _18291;
                                precise float _18297 = _18296 + _18295;
                                precise float _18298 = _18293 * _18293;
                                precise float _18299 = _18298 + _18297;
                                float _18300 = rsqrt(_18299);
                                precise float _18301 = _18291 * _18300;
                                precise float _18303 = _18289 * _18300;
                                precise float _18305 = _18293 * _18300;
                                uint _18439;
                                uint _18440;
                                uint _18441;
                                uint _18442;
                                uint _18443;
                                if ((0.01960784383118152618408203125f < _18286) ? (!_18070) : true)
                                {
                                    _18439 = _18268;
                                    _18440 = 1u | _17998;
                                    _18441 = _16792;
                                    _18442 = _16790;
                                    _18443 = _16788;
                                }
                                else
                                {
                                    precise float _18310 = asfloat(_18000) * 2.0f;
                                    precise float _18311 = _18310 + (-1.0f);
                                    precise float _18313 = asfloat(_17999) * 2.0f;
                                    precise float _18314 = _18313 + (-1.0f);
                                    precise float _18316 = _18311 * asfloat(_18278);
                                    precise float _18317 = _18311 * _18311;
                                    precise float _18319 = _18311 * asfloat(_18276);
                                    precise float _18321 = _18311 * asfloat(_18277);
                                    precise float _18323 = _18314 * asfloat(_18269);
                                    precise float _18324 = _18323 + _18316;
                                    precise float _18325 = _18314 * _18314;
                                    precise float _18326 = _18325 + _18317;
                                    precise float _18328 = _18314 * asfloat(_18267);
                                    precise float _18329 = _18328 + _18319;
                                    precise float _18331 = _18314 * asfloat(_18268);
                                    precise float _18332 = _18331 + _18321;
                                    precise float _18333 = _18324 * _18324;
                                    uint _18343 = asuint(asfloat(table_lists.Load<uint>((min((((_205 + 2112u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                                    bool _18345 = (_18343 >> 31u) != 0u;
                                    uint _18349 = min((_18345 ? HEAP_VIEW_SLOT : _18343), NULL_SLOT);
                                    uint _18353 = min(((_18345 ? (_18343 << 4u) : 0u) + 80u), 2147483584u) >> 2u;
                                    float3 _18363 = asfloat(uint3(heap_ByteAddressBuffer(_18349).Load<uint>(_18353 * 4 + 0), heap_ByteAddressBuffer(_18349).Load<uint>((_18353 + 1u) * 4 + 0), heap_ByteAddressBuffer(_18349).Load<uint>((_18353 + 2u) * 4 + 0)));
                                    float _18365 = _18363.y;
                                    precise float _18367 = _18329 * _18329;
                                    precise float _18368 = _18367 + _18333;
                                    precise float _18369 = _18332 * _18332;
                                    precise float _18370 = _18369 + _18368;
                                    precise float _18371 = sqrt(_18326) * _18363.x;
                                    precise float _18375 = (-0.0f) - rsqrt(_18370);
                                    float _18376 = asfloat(_18271);
                                    precise float _18377 = (-0.0f) - _18376;
                                    precise float _18378 = _18324 * _18375;
                                    precise float _18379 = _18378 + _18377;
                                    float _18380 = asfloat(_18270);
                                    precise float _18381 = (-0.0f) - _18380;
                                    precise float _18382 = _18329 * _18375;
                                    precise float _18383 = _18382 + _18381;
                                    float _18384 = asfloat(_18272);
                                    precise float _18385 = (-0.0f) - _18384;
                                    precise float _18386 = _18332 * _18375;
                                    precise float _18387 = _18386 + _18385;
                                    precise float _18388 = _18363.z * log2(clamp(_18371, 0.0f, 1.0f));
                                    precise float _18389 = _18365 * _18379;
                                    precise float _18390 = _18389 + _18376;
                                    precise float _18391 = _18365 * _18383;
                                    precise float _18392 = _18391 + _18380;
                                    precise float _18393 = _18365 * _18387;
                                    precise float _18394 = _18393 + _18384;
                                    float _18395 = exp2(_18388);
                                    precise float _18396 = _18376 - _18390;
                                    precise float _18397 = _18380 - _18392;
                                    precise float _18398 = _18384 - _18394;
                                    precise float _18399 = _18396 * _18395;
                                    precise float _18400 = _18399 + _18390;
                                    precise float _18401 = _18397 * _18395;
                                    precise float _18402 = _18401 + _18392;
                                    precise float _18403 = _18398 * _18395;
                                    precise float _18404 = _18403 + _18394;
                                    precise float _18405 = _18400 * _18400;
                                    precise float _18406 = _18402 * _18402;
                                    precise float _18407 = _18406 + _18405;
                                    precise float _18408 = _18404 * _18404;
                                    precise float _18409 = _18408 + _18407;
                                    float _18410 = rsqrt(_18409);
                                    precise float _18411 = (-0.0f) - _16789;
                                    precise float _18412 = _18400 * _18410;
                                    precise float _18413 = _18412 + _18411;
                                    precise float _18415 = (-0.0f) - _16791;
                                    precise float _18416 = _18402 * _18410;
                                    precise float _18417 = _18416 + _18415;
                                    precise float _18418 = _18404 * _18410;
                                    precise float _18419 = _18418 + _16807;
                                    precise float _18420 = _18286 * _18413;
                                    precise float _18421 = _18420 + _16789;
                                    precise float _18422 = _18286 * _18417;
                                    precise float _18423 = _18422 + _16791;
                                    precise float _18424 = _18286 * _18419;
                                    precise float _18425 = _18424 + _16787;
                                    precise float _18426 = _18421 * _18421;
                                    precise float _18427 = _18423 * _18423;
                                    precise float _18428 = _18427 + _18426;
                                    precise float _18429 = _18425 * _18425;
                                    precise float _18430 = _18429 + _18428;
                                    float _18431 = rsqrt(_18430);
                                    precise float _18433 = _18431 * _18423;
                                    precise float _18435 = _18431 * _18421;
                                    precise float _18437 = _18431 * _18425;
                                    _18439 = asuint(_18413);
                                    _18440 = 2053u | _17998;
                                    _18441 = asuint(_18433);
                                    _18442 = asuint(_18435);
                                    _18443 = asuint(_18437);
                                }
                                _33437 = asuint(_18303);
                                _33438 = _18440;
                                _33440 = _18069;
                                _33441 = asuint(asfloat(heap_ByteAddressBuffer(_18037).Load<uint>((min(((_18060 < _18046) ? 1500u : _18060), 2147483584u) >> 2u) * 4 + 0)));
                                _33442 = (uint(_18049) >> 6u) & 1u;
                                _33443 = _17776;
                                _33444 = asuint(_18305);
                                _33445 = asuint(_18301);
                                _33446 = _18439;
                                _33447 = _18270;
                                _33448 = _18441;
                                _33449 = _18442;
                                _33450 = _18443;
                            }
                            else
                            {
                                _33437 = _17997;
                                _33438 = _17998;
                                _33440 = _16639;
                                _33441 = 0u;
                                _33442 = 0u;
                                _33443 = 0u;
                                _33444 = _17795;
                                _33445 = _17791;
                                _33446 = _17816;
                                _33447 = _18030;
                                _33448 = _16792;
                                _33449 = _16790;
                                _33450 = _16788;
                            }
                            _18457 = _33437;
                            _18458 = _33438;
                            _18459 = 0u;
                            _18460 = _33440;
                            _18461 = _33441;
                            _18462 = _33442;
                            _18463 = _33443;
                            _18464 = _33444;
                            _18465 = _33445;
                            _18466 = _33446;
                            _18467 = _33447;
                            _18468 = _33448;
                            _18469 = _33449;
                            _18470 = _33450;
                        }
                        else
                        {
                            _18457 = _17997;
                            _18458 = _17998;
                            _18459 = _17999;
                            _18460 = _16639;
                            _18461 = _18026;
                            _18462 = _17400;
                            _18463 = _18002;
                            _18464 = _17795;
                            _18465 = _17791;
                            _18466 = _17816;
                            _18467 = asuint(_17820);
                            _18468 = _16792;
                            _18469 = _16790;
                            _18470 = _16788;
                        }
                        uint _18519;
                        uint _18520;
                        uint _18521;
                        uint _18522;
                        uint _18523;
                        uint _18524;
                        uint _18525;
                        uint _18526;
                        uint _18527;
                        uint _18528;
                        uint _18529;
                        if (_18028)
                        {
                            _18519 = _18457;
                            _18520 = _18458;
                            _18521 = _18459;
                            _18522 = _18461;
                            _18523 = _18462;
                            _18524 = _18463;
                            _18525 = _18464;
                            _18526 = _18465;
                            _18527 = _18468;
                            _18528 = _18469;
                            _18529 = _18470;
                        }
                        else
                        {
                            precise float _18472 = 255.0f * asfloat(_18466);
                            uint _18473 = 16u | _18458;
                            uint _18474 = uint(_18472);
                            uint _18476 = 127u & _18474;
                            uint _18478 = (_18474 & 128u) | _18025;
                            bool _18479 = 0u != _18478;
                            precise float _18481 = 255.0f * asfloat(_18460);
                            uint _18489 = _18479 ? (((_18479 ? uint(asfloat(_18479 ? asuint(_18481) : _18478)) : _18478) >> 6u) & 1u) : 0u;
                            uint _33426;
                            uint _33427;
                            uint _33428;
                            uint _33429;
                            uint _33430;
                            uint _33431;
                            uint _33432;
                            uint _33433;
                            uint _33434;
                            uint _33435;
                            uint _33436;
                            if (_18027)
                            {
                                precise float _18491 = asfloat(_18457) - _16789;
                                precise float _18493 = asfloat(_18465) - _16791;
                                float _18494 = asfloat(_18027 ? _17776 : 0u);
                                precise float _18495 = _18491 * _18494;
                                precise float _18496 = _18495 + _16789;
                                precise float _18498 = asfloat(_18464) - _16787;
                                precise float _18499 = _18493 * _18494;
                                precise float _18500 = _18499 + _16791;
                                precise float _18501 = _18496 * _18496;
                                precise float _18502 = _18498 * _18494;
                                precise float _18503 = _18502 + _16787;
                                precise float _18504 = _18500 * _18500;
                                precise float _18505 = _18504 + _18501;
                                precise float _18506 = _18503 * _18503;
                                precise float _18507 = _18506 + _18505;
                                float _18508 = rsqrt(_18507);
                                precise float _18509 = _18500 * _18508;
                                precise float _18511 = _18496 * _18508;
                                precise float _18513 = _18503 * _18508;
                                _33426 = asuint(_18511);
                                _33427 = _18473;
                                _33428 = _18467;
                                _33429 = _18476;
                                _33430 = _18489;
                                _33431 = _17776;
                                _33432 = asuint(_18513);
                                _33433 = asuint(_18509);
                                _33434 = _16792;
                                _33435 = _16790;
                                _33436 = _16788;
                            }
                            else
                            {
                                _33426 = _18457;
                                _33427 = _18473;
                                _33428 = _18467;
                                _33429 = _18476;
                                _33430 = _18489;
                                _33431 = 0u;
                                _33432 = _18464;
                                _33433 = _18465;
                                _33434 = _16792;
                                _33435 = _16790;
                                _33436 = _16788;
                            }
                            _18519 = _33426;
                            _18520 = _33427;
                            _18521 = _33428;
                            _18522 = _33429;
                            _18523 = _33430;
                            _18524 = _33431;
                            _18525 = _33432;
                            _18526 = _33433;
                            _18527 = _33434;
                            _18528 = _33435;
                            _18529 = _33436;
                        }
                        uint _33414;
                        uint _33416;
                        uint _33418;
                        uint _33420;
                        uint _33422;
                        uint _33424;
                        if ((0u != _18523) ? (!(0u != ((_18520 & 1024u) | _18025))) : true)
                        {
                            _33414 = _18520;
                            _33416 = _18522;
                            _33418 = _18521;
                            _33420 = _18527;
                            _33422 = _18528;
                            _33424 = _18529;
                        }
                        else
                        {
                            float _18537 = asfloat(_18528);
                            precise float _18538 = asfloat(_18519) - _18537;
                            float _18540 = asfloat(_18527);
                            precise float _18541 = asfloat(_18526) - _18540;
                            float _18542 = asfloat(_18524);
                            precise float _18543 = _18538 * _18542;
                            precise float _18544 = _18543 + _18537;
                            float _18546 = asfloat(_18529);
                            precise float _18547 = asfloat(_18525) - _18546;
                            precise float _18548 = _18541 * _18542;
                            precise float _18549 = _18548 + _18540;
                            precise float _18550 = _18544 * _18544;
                            precise float _18551 = _18547 * _18542;
                            precise float _18552 = _18551 + _18546;
                            precise float _18553 = _18549 * _18549;
                            precise float _18554 = _18553 + _18550;
                            precise float _18555 = _18552 * _18552;
                            precise float _18556 = _18555 + _18554;
                            float _18557 = rsqrt(_18556);
                            precise float _18558 = _18549 * _18557;
                            precise float _18560 = _18544 * _18557;
                            precise float _18562 = _18552 * _18557;
                            _33414 = _18520;
                            _33416 = _18522;
                            _33418 = _18521;
                            _33420 = asuint(_18558);
                            _33422 = asuint(_18560);
                            _33424 = asuint(_18562);
                        }
                        _33415 = _33414;
                        _33417 = _33416;
                        _33419 = _33418;
                        _33421 = _33420;
                        _33423 = _33422;
                        _33425 = _33424;
                    }
                    _18570 = _33415;
                    _18571 = _33417;
                    _18572 = _33419;
                    _18573 = _33421;
                    _18574 = _33423;
                    _18575 = _33425;
                }
                else
                {
                    _18570 = _17441;
                    _18571 = 0u;
                    _18572 = _17312;
                    _18573 = _16792;
                    _18574 = _16790;
                    _18575 = _16788;
                }
                precise float _18576 = _17089.x - _17091;
                precise float _18577 = _17096 * _18576;
                precise float _18578 = _18577 + _17091;
                uint _18611;
                if (_17109)
                {
                    uint _18584 = asuint(asfloat(table_lists.Load<uint>((_16137 >> 2u) * 4 + 0)));
                    bool _18586 = (_18584 >> 31u) != 0u;
                    uint _18590 = min((_18586 ? HEAP_VIEW_SLOT : _18584), NULL_SLOT);
                    uint _18594 = min(((_18586 ? (_18584 << 4u) : 0u) + 192u), 2147483584u) >> 2u;
                    float2 _18601 = asfloat(uint2(heap_ByteAddressBuffer(_18590).Load<uint>(_18594 * 4 + 0), heap_ByteAddressBuffer(_18590).Load<uint>((_18594 + 1u) * 4 + 0)));
                    float _18603 = _18601.y;
                    precise float _18604 = _18601.x - _18603;
                    precise float _18605 = _17096 * _18604;
                    precise float _18606 = _18605 + _18603;
                    precise float _18607 = _18606 - _18578;
                    precise float _18608 = _17108 * _18607;
                    precise float _18609 = _18608 + _18578;
                    _18611 = asuint(_18609);
                }
                else
                {
                    _18611 = asuint(_18578);
                }
                precise float _18612 = _17389 * _16789;
                float _18613 = asfloat(_18572);
                precise float _18615 = _17385 * _16791;
                precise float _18616 = _18615 + _18612;
                precise float _18617 = _17396 * _16787;
                precise float _18618 = _18617 + _18616;
                uint _23419;
                uint _23420;
                uint _23421;
                uint _23422;
                uint _23423;
                uint _23424;
                bool _32948;
                bool _34017;
                if (countbits(WaveActiveBallot((0.0f == _18613) ? (!(0.0f >= _18618)) : true).x) != 0u)
                {
                    precise float _18635 = _17796 * asfloat(_18574);
                    bool _18637 = 0.0f < _18613;
                    precise float _18639 = _17797 * asfloat(_18573);
                    precise float _18640 = _18639 + _18635;
                    precise float _18642 = 0.5f * _16779;
                    precise float _18644 = _17798 * asfloat(_18575);
                    precise float _18645 = _18644 + _18640;
                    precise float _18646 = 0.004999999888241291046142578125f * _18642;
                    precise float _18647 = _18646 + 0.0f;
                    precise float _18649 = _18645 * _18645;
                    uint _18653 = asuint(heap_Texture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((_270 >> 2u) * 4 + 0))), NULL_SLOT)).Load(int3(uint2(_99, _143), 0u)).y);
                    precise float _18654 = (-0.0f) - _18649;
                    precise float _18655 = _18654 * _18649;
                    precise float _18656 = _18655 + 1.0f;
                    uint _18662 = asuint(asfloat(table_lists.Load<uint>((_17319 >> 2u) * 4 + 0)));
                    bool _18664 = (_18662 >> 31u) != 0u;
                    uint _18668 = min((_18664 ? HEAP_VIEW_SLOT : _18662), NULL_SLOT);
                    uint _18672 = min(((_18664 ? (_18662 << 4u) : 0u) + 256u), 2147483584u) >> 2u;
                    float2 _18679 = asfloat(uint2(heap_ByteAddressBuffer(_18668).Load<uint>(_18672 * 4 + 0), heap_ByteAddressBuffer(_18668).Load<uint>((_18672 + 1u) * 4 + 0)));
                    float _18680 = _18679.x;
                    uint _18682 = 7u & _18653;
                    bool _18684 = 5u != _18682;
                    bool _18688 = 1u == (3u & _18653);
                    float _18689 = asfloat((_18637 && ((0u == (3104u & _18570)) && _18684)) ? 1000593162u : 981668463u);
                    precise float _18690 = _17208 * _18689;
                    precise float _18691 = _18690 + _18689;
                    uint _18692 = _18688 ? 0u : asuint(_18647);
                    precise float _18693 = clamp(_18656, 0.0f, 1.0f) * _18691;
                    uint _18694 = asuint(_18693);
                    float _18702 = (((_18694 | _18692) & 2147483647u) == 0u) ? asfloat(_18694 & _18692) : max(_18693, asfloat(_18692));
                    precise float _18703 = _16791 * _18702;
                    precise float _18704 = _18703 + _16784;
                    uint _18705 = asuint(_18704);
                    precise float _18706 = _16789 * _18702;
                    precise float _18707 = _18706 + _16781;
                    uint _18708 = asuint(_18707);
                    precise float _18709 = _16787 * _18702;
                    precise float _18710 = _18709 + _16786;
                    uint _18711 = asuint(_18710);
                    uint _18712 = _17109 ? 16u : 32u;
                    uint _18817;
                    if (_18680 <= _16779)
                    {
                        uint _18718 = asuint(asfloat(table_lists.Load<uint>((_16558 >> 2u) * 4 + 0)));
                        uint _18719 = min(_18718, NULL_SLOT);
                        uint _18728 = asuint(asfloat(view_shifts.Load<uint>((min((min(_18718, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                        uint _18729 = 1532u + _18728;
                        uint _18738 = 1536u + _18728;
                        uint _18747 = 1520u + _18728;
                        precise float _18760 = 0.3333333432674407958984375f * float(asuint(asfloat(heap_ByteAddressBuffer(_18719).Load<uint>((min(((_18738 < _18728) ? 1536u : _18738), 2147483584u) >> 2u) * 4 + 0))) + _143);
                        precise float _18761 = 0.3333333432674407958984375f * float(asuint(asfloat(heap_ByteAddressBuffer(_18719).Load<uint>((min(((_18729 < _18728) ? 1532u : _18729), 2147483584u) >> 2u) * 4 + 0))) + _99);
                        float _18762 = frac(_18760);
                        float _18764 = (_18762 >= 1.0f) ? 0.999999940395355224609375f : _18762;
                        precise float _18765 = (-0.0f) - _18760;
                        precise float _18767 = (-0.0f) - _18764;
                        float _18769 = frac(_18761);
                        float _18771 = (_18769 >= 1.0f) ? 0.999999940395355224609375f : _18769;
                        precise float _18772 = (-0.0f) - _18761;
                        precise float _18774 = 3.0f * ((_18760 >= _18765) ? _18764 : _18767);
                        precise float _18775 = (-0.0f) - _18771;
                        precise float _18777 = 3.0f * _18774;
                        precise float _18778 = 3.0f * ((_18761 >= _18772) ? _18771 : _18775);
                        precise float _18779 = _18778 + _18777;
                        uint _18781 = asuint(asfloat(heap_ByteAddressBuffer(_18719).Load<uint>((min(((_18747 < _18728) ? 1520u : _18747), 2147483584u) >> 2u) * 4 + 0))) + uint(int(_18779));
                        uint _18786 = uint((954437177ull * uint64_t(_18781)) >> 32ull) >> 1u;
                        uint _18789 = _18781 - ((_18786 << 3u) + _18786);
                        bool _18790 = 0u != _18789;
                        precise float _18805 = 0.100000001490116119384765625f * asfloat(_18790 ? asuint(float((_18790 ? ((407331666u >> ((_18790 ? (28u & (_18790 ? ((_18789 << 2u) + 28u) : 1063675494u)) : 1063675494u) & 31u)) & 15u) : 1063675494u) & 255u)) : 1063675494u);
                        precise float _18808 = _18679.y - _18680;
                        precise float _18809 = _16779 - _18680;
                        precise float _18810 = 1.0f / _18808;
                        precise float _18811 = _18809 * _18810;
                        _18817 = ((asfloat(_18790 ? asuint(_18805) : 1063675494u) > clamp(_18811, 0.0f, 1.0f)) ? 0u : 128u) | _18712;
                    }
                    else
                    {
                        _18817 = _18712;
                    }
                    bool _18818 = 0.0f > _18618;
                    uint _18963;
                    uint _18964;
                    uint _18965;
                    if (_18637 ? (_18684 ? (!_18818) : true) : true)
                    {
                        _18963 = _18705;
                        _18964 = _18708;
                        _18965 = _18711;
                    }
                    else
                    {
                        uint _18891;
                        if (0u == _18682)
                        {
                            uint _18831 = asuint(asfloat(table_lists.Load<uint>((min((((_205 + 608u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                            uint _18832 = min(_18831, NULL_SLOT);
                            uint _18841 = asuint(asfloat(view_shifts.Load<uint>((min((min(_18831, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                            uint _18843 = (((uint(_17281) << 8u) | uint(_17282)) * 48u) + 12u;
                            uint _18844 = _18843 + _18841;
                            uint _18861 = asuint(asfloat(table_lists.Load<uint>((min((((_205 + 96u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                            uint _18862 = min(_18861, NULL_SLOT);
                            uint _18871 = asuint(asfloat(view_shifts.Load<uint>((min((min(_18861, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                            uint _18874 = ((asuint(asfloat(heap_ByteAddressBuffer(_18832).Load<uint>((min(((_18844 < _18841) ? _18843 : _18844), 2147483584u) >> 2u) * 4 + 0))) >> 16u) * 32u) + 24u;
                            uint _18875 = _18874 + _18871;
                            _18891 = (_18637 && (_18684 && (_18818 && (1u == (1u & (asuint(asfloat(heap_ByteAddressBuffer(_18862).Load<uint>((min(((_18875 < _18871) ? _18874 : _18875), 2147483584u) >> 2u) * 4 + 0))) >> 20u)))))) ? 4294967295u : 0u;
                        }
                        else
                        {
                            _18891 = 0u;
                        }
                        uint _33411;
                        uint _33412;
                        uint _33413;
                        if (4294967295u == _18891)
                        {
                            _33411 = _18705;
                            _33412 = _18708;
                            _33413 = _18711;
                        }
                        else
                        {
                            uint _18950;
                            if (0u != _18571)
                            {
                                uint _18903 = asuint(asfloat(table_lists.Load<uint>((min((((_205 + 640u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                                uint _18904 = min(_18903, NULL_SLOT);
                                uint _18913 = asuint(asfloat(view_shifts.Load<uint>((min((min(_18903, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                                precise float _18914 = 1.0f - _18613;
                                uint _18916 = _18571 * 48u;
                                uint _18917 = _18916 + 36u;
                                uint _18918 = _18917 + _18913;
                                uint _18926 = _18916 + 40u;
                                uint _18927 = _18926 + _18913;
                                float _18934 = asfloat(heap_ByteAddressBuffer(_18904).Load<uint>((min(((_18927 < _18913) ? _18926 : _18927), 2147483584u) >> 2u) * 4 + 0));
                                uint _18935 = _18916 + 44u;
                                uint _18936 = _18935 + _18913;
                                precise float _18944 = asfloat(heap_ByteAddressBuffer(_18904).Load<uint>((min(((_18918 < _18913) ? _18917 : _18918), 2147483584u) >> 2u) * 4 + 0)) * log2(_18914);
                                precise float _18945 = asfloat(heap_ByteAddressBuffer(_18904).Load<uint>((min(((_18936 < _18913) ? _18935 : _18936), 2147483584u) >> 2u) * 4 + 0)) - _18934;
                                precise float _18947 = exp2(_18944) * _18945;
                                precise float _18948 = _18947 + _18934;
                                _18950 = asuint(_18948);
                            }
                            else
                            {
                                _18950 = _18688 ? 1022739087u : 1036831949u;
                            }
                            precise float _18951 = (-0.0f) - _16791;
                            float _18952 = asfloat(_18950);
                            precise float _18953 = _18951 * _18952;
                            precise float _18954 = _18953 + _16784;
                            precise float _18956 = (-0.0f) - _16789;
                            precise float _18957 = _18956 * _18952;
                            precise float _18958 = _18957 + _16781;
                            precise float _18960 = _16807 * _18952;
                            precise float _18961 = _18960 + _16786;
                            _33411 = asuint(_18954);
                            _33412 = asuint(_18958);
                            _33413 = asuint(_18961);
                        }
                        _18963 = _33411;
                        _18964 = _33412;
                        _18965 = _33413;
                    }
                    uint _18966 = _210 & 65535u;
                    uint _18972 = uint((uint64_t(_206) | (uint64_t(_18966) << 32ull)) >> 8ull);
                    uint4 _18973 = WaveActiveBallot(true);
                    precise float _18976 = (-140.0f) + _16779;
                    float _18977 = asfloat(_16793 ? asuint(_16853) : 0u);
                    precise float _18978 = _16158 + _18977;
                    uint _18979 = asuint(_18978);
                    uint _18980 = WaveReadLaneAt(_18972, firstbitlow(_18973.x));
                    precise float _18981 = 0.01666666753590106964111328125f * _18976;
                    float _18982 = clamp(_18981, 0.0f, 1.0f);
                    float _18983 = abs(_18618);
                    uint _18985 = asuint(_18983);
                    uint _18998 = countbits((WaveGetLaneIndex() >= 32u) ? 4294967295u : ((1u << (WaveGetLaneIndex() & 31u)) - 1u));
                    uint64_t _19007 = uint64_t(_18980) << 8ull;
                    precise float _19011 = (-2.0f) * _18982;
                    precise float _19012 = _19011 + 3.0f;
                    uint _19013 = uint(_19007) | 48u;
                    precise float _19014 = 1.0f / ((((1036831949u | _18985) & 2147483647u) == 0u) ? asfloat(1036831949u & _18985) : max(0.100000001490116119384765625f, _18983));
                    uint _19019 = min(((_19013 >> 16u) | ((uint(_19007 >> 32ull) & 255u) << 16u)), 2097151u);
                    uint _19022 = min((_19019 << 3u), 2147483584u) >> 2u;
                    float2 _19029 = asfloat(uint2(0u, 0u));
                    uint _19032 = asuint(_19029.x);
                    uint _19042 = min((_211 + _19032), NULL_SLOT);
                    uint _19051 = 1u;
                    precise float _19052 = _18982 * _19012;
                    uint _19053 = 516u | _18817;
                    precise float _19054 = _18982 * _19052;
                    precise float _19055 = 0.20000000298023223876953125f * _19014;
                    precise float _19056 = _19055 + _18977;
                    precise float _19057 = _19054 * (-5.0f);
                    precise float _19058 = _19057 + 8.5f;
                    precise float _19059 = _19056 + _19058;
                    bool _19060 = int(_19051) > int(0u);
                    precise float _19061 = ((((981668463u | _18979) & 2147483647u) == 0u) ? asfloat(981668463u & _18979) : max(0.001000000047497451305389404296875f, _18978)) + _19059;
                    uint4 _19062 = WaveActiveBallot(_19060);
                    uint _19063 = _19062.x;
                    uint _22536;
                    uint _22537;
                    uint _22538;
                    uint _22539;
                    uint _22540;
                    uint _22541;
                    bool _32950;
                    bool _34016;
                    if (_19060)
                    {
                        // site 2 (console E 0x8ad8, X 0x99f8): the walk is a host ray query of scene0; the root load before
                        // it (header +48) is the constant 1. The header comment says what each value is.
                        {
                            float3 rq_origin = float3(asfloat(_18963), asfloat(_18964), asfloat(_18965));
                            float3 rq_direction = float3(_17385, _17389, _17396);
                            float rq_tmin = max(_19061, 0.0f);
                            float rq_tmax = asfloat(1166016512u);
                            bool rq_hit = false;
                            float rq_t = 0.0f;
                            float2 rq_bary = 0.0f.xx;
                            bool rq_front = false;
                            uint rq_count = 0u;
                            if ((rq_tmin < rq_tmax) && !isnan(_19061) && !any(isnan(rq_origin)) && !any(isnan(rq_direction)))
                            {
                                RayQuery<RAY_FLAG_ACCEPT_FIRST_HIT_AND_END_SEARCH | RAY_FLAG_SKIP_PROCEDURAL_PRIMITIVES> rq;
                                RayDesc rq_ray = { rq_origin, rq_tmin, rq_direction, rq_tmax };
                                rq.TraceRayInline(scene0, _19053, 0xA0u, rq_ray);
                                while (rq.Proceed())
                                {
                                    // the walk's stop (console 0x991c): the lane leaves where 65535u > its count of passes fails
                                    if (!(65535u > rq_count))
                                    {
                                        rq.Abort();
                                        break;
                                    }
                                    rq_count = rq_count + 1u;
                                    // a non-opaque candidate: the body decides; its commit ends the walk (accept-first)
                                    if ((rq.CandidateType() == CANDIDATE_NON_OPAQUE_TRIANGLE) && site2_commits(rq.CandidateTriangleRayT(),
                                        rq.CandidateInstanceID(), rq.CandidateInstanceContributionToHitGroupIndex(), rq.CandidateGeometryIndex(), _205, _17389, _18964, _17396, _18965, _17385, _18963, _64))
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
                            _22536 = rq_hit ? asuint(rq_bary.y) : 0u; // v13 BaryJ
                            _22537 = rq_hit ? asuint(rq_bary.x) : 0u; // v17 BaryI
                            _22538 = rq_hit ? asuint(rq_t) : 1166016512u; // v23 CommittedTOrEntry
                            _22539 = rq_hit ? 1u : 0u; // v24 Hit
                            _22540 = rq_hit ? 1u : 0u; // v25 Instance
                            _22541 = rq_count; // v32 count
                            _34016 = _34013; // as at a walk left normally
                            _32950 = true; // as at a walk left normally
                        }
                    }
                    else
                    {
                        _22536 = 0u;
                        _22537 = 0u;
                        _22538 = 1166016512u;
                        _22539 = 0u;
                        _22540 = 0u;
                        _22541 = 0u;
                        _34016 = _34013;
                        _32950 = true;
                    }
                    uint _33291;
                    uint _33293;
                    uint _33295;
                    uint _33297;
                    uint _33299;
                    uint _33301;
                    bool _34038;
                    if (_32950)
                    {
                        bool _22545 = 0u != _22539;
                        bool _22547 = 65534u < _22541;
                        bool _22548 = 0u != (_22545 ? ((4u > (4u & _22539)) ? 1u : 2u) : 0u);
                        uint _22818;
                        uint _22819;
                        uint _22820;
                        uint _22821;
                        uint _22822;
                        uint _22823;
                        if (_22547 ? false : (!_22548))
                        {
                            _22818 = 3296329728u;
                            _22819 = 0u;
                            _22820 = 0u;
                            _22821 = 0u;
                            _22822 = 0u;
                            _22823 = 0u;
                        }
                        else
                        {
                            uint64_t _22555 = uint64_t(_22540 >> 3u) << 6ull;
                            uint _22556 = uint(_22555);
                            uint _22559 = _22556 + (_206 & 4294967040u);
                            bool _22560 = _22559 < _22556;
                            bool _22566 = 0u != _22540;
                            uint _22567 = 52u | _22559;
                            uint _22570 = ((((_18966 & 255u) + uint(_22555 >> 32ull)) + uint(_22547 ? _22560 : (_22548 && _22560))) & 255u) << 16u;
                            uint _22572 = min(((_22567 >> 16u) | _22570), 2097151u);
                            uint _22575 = min((_22572 << 3u), 2147483584u) >> 2u;
                            float2 _22582 = asfloat(uint2(0u, 0u));
                            uint _22585 = asuint(_22582.x);
                            uint _22595 = min((_211 + _22585), NULL_SLOT);
                            uint _22602 = rt_contribution;
                            bool _22607 = _22566 ? (!_22545) : true;
                            bool _22609 = _22547 ? _22607 : (_22548 ? _22607 : true);
                            uint _22705;
                            if (_22609)
                            {
                                _22705 = 0u;
                            }
                            else
                            {
                                uint _22610 = 60u | _22559;
                                uint _22614 = min(((_22610 >> 16u) | _22570), 2097151u);
                                uint _22617 = min((_22614 << 3u), 2147483584u) >> 2u;
                                float2 _22624 = asfloat(uint2(0u, 0u));
                                uint _22627 = asuint(_22624.x);
                                uint _22637 = min((_211 + _22627), NULL_SLOT);
                                uint _22644 = 0u;
                                uint64_t _22648 = uint64_t(_22539 >> 3u) << 6ull;
                                uint64_t _22653 = uint64_t(asuint(asfloat(_22644))) << 8ull;
                                uint _22654 = uint(_22653);
                                uint _22657 = _22654 + uint(_22648);
                                bool _22660 = _22566 && (_22545 && (_22657 < _22654));
                                uint _22666 = 48u | _22657;
                                uint _22671 = min(((_22666 >> 16u) | ((((uint(_22653 >> 32ull) + uint(_22648 >> 32ull)) + uint(_22547 ? _22660 : (_22548 && _22660))) & 255u) << 16u)), 2097151u);
                                uint _22674 = min((_22671 << 3u), 2147483584u) >> 2u;
                                float2 _22681 = asfloat(uint2(0u, 0u));
                                uint _22684 = asuint(_22681.x);
                                uint _22694 = min((_211 + _22684), NULL_SLOT);
                                _22705 = asuint(asfloat((rt_geometry << 8u))) >> 8u;
                            }
                            uint _22706 = _22705 + (16383u & asuint(asfloat(_22602)));
                            uint _33304;
                            uint _33305;
                            uint _33306;
                            uint _33307;
                            uint _33309;
                            if (_22609)
                            {
                                _33304 = _22538;
                                _33305 = _22537;
                                _33306 = _22706;
                                _33307 = 4294967295u;
                                _33309 = _22536;
                            }
                            else
                            {
                                uint _22707 = 60u | _22559;
                                uint _22708 = 7u & _22539;
                                uint _22712 = min(((_22707 >> 16u) | _22570), 2097151u);
                                uint _22715 = min((_22712 << 3u), 2147483584u) >> 2u;
                                float2 _22722 = asfloat(uint2(0u, 0u));
                                uint _22725 = asuint(_22722.x);
                                uint _22735 = min((_211 + _22725), NULL_SLOT);
                                uint _22742 = 0u;
                                uint64_t _22749 = uint64_t(_22539 >> 3u) << 6ull;
                                bool _22754 = _22566 && (_22545 && (2u > _22708));
                                uint _22757 = (_22547 ? _22754 : (_22548 && _22754)) ? ((_22708 << 2u) + 52u) : 52u;
                                uint _22758 = _22757 + uint(_22749);
                                bool _22761 = _22566 && (_22545 && (_22758 < _22757));
                                uint64_t _22767 = uint64_t(asuint(asfloat(_22742))) << 8ull;
                                uint _22771 = _22758 + uint(_22767);
                                bool _22774 = _22566 && (_22545 && (_22771 < _22758));
                                uint _22784 = min(((_22771 >> 16u) | (((((uint(_22749 >> 32ull) + uint(_22547 ? _22761 : (_22548 && _22761))) + uint(_22767 >> 32ull)) + uint(_22547 ? _22774 : (_22548 && _22774))) & 255u) << 16u)), 2097151u);
                                uint _22787 = min((_22784 << 3u), 2147483584u) >> 2u;
                                float2 _22794 = asfloat(uint2(0u, 0u));
                                uint _22797 = asuint(_22794.x);
                                uint _22807 = min((_211 + _22797), NULL_SLOT);
                                _33304 = _22538;
                                _33305 = _22537;
                                _33306 = _22706;
                                _33307 = asuint(asfloat(rt_primitive));
                                _33309 = _22536;
                            }
                            _22818 = _33304;
                            _22819 = _33305;
                            _22820 = _33306;
                            _22821 = _33307;
                            _22822 = 4294967295u;
                            _22823 = _33309;
                        }
                        uint _33290;
                        uint _33292;
                        uint _33294;
                        uint _33296;
                        uint _33298;
                        uint _33300;
                        if (4294967295u == _22822)
                        {
                            uint _22828 = min((((_205 + 256u) >> 5u) << 2u), 2147483584u);
                            uint _22833 = asuint(asfloat(table_lists.Load<uint>((_22828 >> 2u) * 4 + 0)));
                            uint _22834 = min(_22833, NULL_SLOT);
                            uint _22843 = asuint(asfloat(view_shifts.Load<uint>((min((min(_22833, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                            uint _22848 = asuint(asfloat(table_lists.Load<uint>((_16558 >> 2u) * 4 + 0)));
                            uint _22849 = min(_22848, NULL_SLOT);
                            uint _22858 = asuint(asfloat(view_shifts.Load<uint>((min((min(_22848, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                            uint _22859 = _22820 * 116u;
                            uint _22860 = _22859 + 8u;
                            uint _22861 = _22860 + _22843;
                            uint _22870 = _22859 + _22843;
                            uint _22879 = 1808u + _22858;
                            uint _23411;
                            if (asuint(asfloat(heap_ByteAddressBuffer(_22849).Load<uint>((min(((_22879 < _22858) ? 1808u : _22879), 2147483584u) >> 2u) * 4 + 0))) == asuint(asfloat(heap_ByteAddressBuffer(_22834).Load<uint>((min(((_22861 < _22843) ? _22860 : _22861), 2147483584u) >> 2u) * 4 + 0))))
                            {
                                uint _22893 = asuint(asfloat(table_lists.Load<uint>((_22828 >> 2u) * 4 + 0)));
                                uint _22894 = min(_22893, NULL_SLOT);
                                uint _22903 = asuint(asfloat(view_shifts.Load<uint>((min((min(_22893, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                                uint _22904 = _22859 + 4u;
                                uint _22905 = _22904 + _22903;
                                uint _33303;
                                if (0u == (8u & asuint(asfloat(heap_ByteAddressBuffer(_22894).Load<uint>((min(((_22905 < _22903) ? _22904 : _22905), 2147483584u) >> 2u) * 4 + 0)))))
                                {
                                    uint _22920 = asuint(asfloat(table_lists.Load<uint>((_22828 >> 2u) * 4 + 0)));
                                    uint _22921 = min(_22920, NULL_SLOT);
                                    uint _22930 = asuint(asfloat(view_shifts.Load<uint>((min((min(_22920, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                                    uint _22931 = _22859 + 20u;
                                    uint _22932 = _22931 + _22930;
                                    uint _22940 = asuint(asfloat(heap_ByteAddressBuffer(_22921).Load<uint>((min(((_22932 < _22930) ? _22931 : _22932), 2147483584u) >> 2u) * 4 + 0)));
                                    bool _22941 = 0u == _22940;
                                    uint _23007;
                                    uint _23008;
                                    uint _23009;
                                    uint _23010;
                                    uint _23011;
                                    if (_22941)
                                    {
                                        uint _22946 = asuint(asfloat(table_lists.Load<uint>((_22828 >> 2u) * 4 + 0)));
                                        uint _22947 = min(_22946, NULL_SLOT);
                                        uint _22956 = asuint(asfloat(view_shifts.Load<uint>((min((min(_22946, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                                        uint _22957 = _22859 + 88u;
                                        uint _22958 = _22957 + _22956;
                                        uint _22966 = asuint(asfloat(heap_ByteAddressBuffer(_22947).Load<uint>((min(((_22958 < _22956) ? _22957 : _22958), 2147483584u) >> 2u) * 4 + 0)));
                                        uint _22968 = _22966 >> 9u;
                                        uint _22970 = _22966 >> 18u;
                                        uint _22980 = 1u & _22970;
                                        float _22982 = exp2(float(int((_22966 >> 27u) - 24u)));
                                        precise float _22987 = float(510u & _22968) * _22982;
                                        precise float _22988 = float(510u & _22966) * _22982;
                                        precise float _22989 = float(510u & _22970) * _22982;
                                        uint _22990 = (1u == _22980) ? 3212836864u : 1065353216u;
                                        precise float _22992 = asfloat((1u == (1u & _22968)) ? 3212836864u : 1065353216u) * _22987;
                                        precise float _22994 = asfloat((1u == (1u & _22966)) ? 3212836864u : 1065353216u) * _22988;
                                        precise float _22997 = asfloat(_22990) * _22989;
                                        precise float _22999 = _22992 * _22992;
                                        precise float _23000 = _22994 * _22994;
                                        precise float _23001 = _23000 + _22999;
                                        precise float _23002 = _22997 * _22997;
                                        precise float _23003 = _23002 + _23001;
                                        _23007 = asuint(_22997);
                                        _23008 = asuint(clamp(sqrt(_23003), 0.0f, 1.0f));
                                        _23009 = _22980;
                                        _23010 = asuint(_22994);
                                        _23011 = _22990;
                                    }
                                    else
                                    {
                                        _23007 = _22819;
                                        _23008 = 1065353216u;
                                        _23009 = _22940;
                                        _23010 = _22820;
                                        _23011 = _22821;
                                    }
                                    uint _33302;
                                    if (_22941)
                                    {
                                        _33302 = _23008;
                                    }
                                    else
                                    {
                                        uint _23016 = asuint(asfloat(table_lists.Load<uint>((_22828 >> 2u) * 4 + 0)));
                                        uint _23017 = min(_23016, NULL_SLOT);
                                        uint _23026 = asuint(asfloat(view_shifts.Load<uint>((min((min(_23016, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                                        float _23027 = asfloat(_23007);
                                        precise float _23028 = 1.0f - _23027;
                                        float _23029 = asfloat(_22823);
                                        precise float _23030 = _23028 - _23029;
                                        uint _23031 = _23010 * 116u;
                                        uint _23032 = _23031 + 12u;
                                        uint _23033 = _23032 + _23026;
                                        uint _23042 = _23031 + 24u;
                                        uint _23043 = _23042 + _23026;
                                        uint _23051 = asuint(asfloat(heap_ByteAddressBuffer(_23017).Load<uint>((min(((_23043 < _23026) ? _23042 : _23043), 2147483584u) >> 2u) * 4 + 0)));
                                        uint _23052 = asuint(asfloat(heap_ByteAddressBuffer(_23017).Load<uint>((min(((_23033 < _23026) ? _23032 : _23033), 2147483584u) >> 2u) * 4 + 0))) << 5u;
                                        bool _23053 = int(0u) > int(_23051);
                                        uint _23202;
                                        uint _23203;
                                        uint _23204;
                                        uint _23205;
                                        uint _23206;
                                        if (_23053)
                                        {
                                            uint _23055 = min((_23052 >> 5u), TITLE_LIMIT);
                                            uint _23056 = min(_23055, NULL_SLOT);
                                            uint _23060 = min((min(_23055, 2097151u) << 2u), 2147483584u);
                                            uint _23067 = min(asuint(asfloat(view_shifts.Load<uint>((_23060 >> 2u) * 4 + 0))), 2147483584u) >> 2u;
                                            float2 _23074 = asfloat(uint2(heap_ByteAddressBuffer(NonUniformResourceIndex(_23056)).Load<uint>(_23067 * 4 + 0), heap_ByteAddressBuffer(NonUniformResourceIndex(_23056)).Load<uint>((_23067 + 1u) * 4 + 0)));
                                            uint _23081 = ((asuint(_23074.x) << 4u) & 2097136u) | 12u;
                                            uint _23083 = (_23011 << 2u) + _23081;
                                            uint _23088 = asuint(asfloat(view_shifts.Load<uint>((_23060 >> 2u) * 4 + 0)));
                                            uint _23089 = _23083 + _23088;
                                            uint _23097 = asuint(asfloat(heap_ByteAddressBuffer(NonUniformResourceIndex(_23056)).Load<uint>((min(((_23089 < _23088) ? _23083 : _23089), 2147483584u) >> 2u) * 4 + 0)));
                                            uint _23104 = asuint(asfloat(view_shifts.Load<uint>((_23060 >> 2u) * 4 + 0)));
                                            uint _23105 = 12u + (32752u & (_23097 >> 17u));
                                            uint _23106 = _23105 + _23104;
                                            uint _23110 = min(((_23106 < _23104) ? _23105 : _23106), 2147483584u) >> 2u;
                                            float2 _23117 = asfloat(uint2(heap_ByteAddressBuffer(NonUniformResourceIndex(_23056)).Load<uint>(_23110 * 4 + 0), heap_ByteAddressBuffer(NonUniformResourceIndex(_23056)).Load<uint>((_23110 + 1u) * 4 + 0)));
                                            uint _23130 = (_23081 + (asuint(_23074.y) << 2u)) + ((((asuint(_23117.x) << 2u) & 65536u) | (65535u & asuint(_23117.y))) << 1u);
                                            uint _23132 = _23130 + (254u & (_23097 << 1u));
                                            uint _23133 = 2147483644u & _23132;
                                            uint _23138 = asuint(asfloat(view_shifts.Load<uint>((_23060 >> 2u) * 4 + 0)));
                                            uint _23139 = _23133 + _23138;
                                            uint _23147 = asuint(asfloat(heap_ByteAddressBuffer(NonUniformResourceIndex(_23056)).Load<uint>((min(((_23139 < _23138) ? _23133 : _23139), 2147483584u) >> 2u) * 4 + 0)));
                                            uint _23154 = _23130 + (254u & (_23097 >> 6u));
                                            uint _23157 = 2147483644u & _23154;
                                            uint _23162 = asuint(asfloat(view_shifts.Load<uint>((_23060 >> 2u) * 4 + 0)));
                                            uint _23163 = _23157 + _23162;
                                            uint _23171 = asuint(asfloat(heap_ByteAddressBuffer(NonUniformResourceIndex(_23056)).Load<uint>((min(((_23163 < _23162) ? _23157 : _23163), 2147483584u) >> 2u) * 4 + 0)));
                                            uint _23178 = _23130 + (254u & (_23097 >> 13u));
                                            uint _23180 = 2147483644u & _23178;
                                            uint _23186 = asuint(asfloat(view_shifts.Load<uint>((_23060 >> 2u) * 4 + 0)));
                                            uint _23187 = _23180 + _23186;
                                            uint _23195 = asuint(asfloat(heap_ByteAddressBuffer(NonUniformResourceIndex(_23056)).Load<uint>((min(((_23187 < _23186) ? _23180 : _23187), 2147483584u) >> 2u) * 4 + 0)));
                                            uint _23197 = _23195 >> 16u;
                                            uint _23199 = 1u & (_23178 >> 1u);
                                            _23202 = _23199;
                                            _23203 = (1u == (1u & (_23132 >> 1u))) ? (_23147 >> 16u) : (65535u & _23147);
                                            _23204 = _23197;
                                            _23205 = (1u == _23199) ? _23197 : (65535u & _23195);
                                            _23206 = (1u == (1u & (_23154 >> 1u))) ? (_23171 >> 16u) : (65535u & _23171);
                                        }
                                        else
                                        {
                                            _23202 = _23052;
                                            _23203 = _23011;
                                            _23204 = _23051;
                                            _23205 = _18964;
                                            _23206 = 0u;
                                        }
                                        uint _23230;
                                        uint _23231;
                                        uint _23232;
                                        if (_23053)
                                        {
                                            _23230 = _23203;
                                            _23231 = _23205;
                                            _23232 = _23206;
                                        }
                                        else
                                        {
                                            uint _23210 = (2147483647u & _23204) + ((_23203 << 1u) + _23203);
                                            uint _23213 = min(min((_23202 >> 5u), TITLE_LIMIT), NULL_SLOT);
                                            _23230 = asuint(heap_Buffer_float4(NonUniformResourceIndex(_23213)).Load(min(_23210, 134217727u)).x);
                                            _23231 = asuint(heap_Buffer_float4(NonUniformResourceIndex(_23213)).Load(min((2u + _23210), 134217727u)).x);
                                            _23232 = asuint(heap_Buffer_float4(NonUniformResourceIndex(_23213)).Load(min((1u + _23210), 134217727u)).x);
                                        }
                                        uint _23237 = asuint(asfloat(table_lists.Load<uint>((_22828 >> 2u) * 4 + 0)));
                                        uint _23238 = min(_23237, NULL_SLOT);
                                        uint _23247 = asuint(asfloat(view_shifts.Load<uint>((min((min(_23237, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                                        uint _23249 = _23031 + 28u;
                                        uint _23250 = _23249 + _23247;
                                        uint _23254 = min(((_23250 < _23247) ? _23249 : _23250), 2147483584u) >> 2u;
                                        float2 _23261 = asfloat(uint2(heap_ByteAddressBuffer(_23238).Load<uint>(_23254 * 4 + 0), heap_ByteAddressBuffer(_23238).Load<uint>((_23254 + 1u) * 4 + 0)));
                                        uint _23263 = asuint(_23261.x);
                                        uint _23265 = asuint(_23261.y);
                                        uint _23271 = min(min(((_23009 << 5u) >> 5u), TITLE_LIMIT), NULL_SLOT);
                                        uint _23277 = asuint(heap_Buffer_float4(NonUniformResourceIndex(_23271)).Load(min((1u + ((_23230 + _23263) * _23265)), 134217727u)).x);
                                        uint _23280 = _23277 >> 9u;
                                        uint _23281 = _23277 >> 18u;
                                        float _23293 = exp2(float(int((_23277 >> 27u) - 24u)));
                                        precise float _23300 = _23293 * float(510u & _23277);
                                        precise float _23301 = _23293 * float(510u & _23280);
                                        precise float _23303 = _23293 * float(510u & _23281);
                                        precise float _23305 = _23300 * asfloat((1u == (1u & _23277)) ? 3212836864u : 1065353216u);
                                        precise float _23307 = asfloat((1u == (1u & _23280)) ? 3212836864u : 1065353216u) * _23301;
                                        precise float _23309 = asfloat((1u == (1u & _23281)) ? 3212836864u : 1065353216u) * _23303;
                                        precise float _23310 = _23030 * _23305;
                                        precise float _23311 = _23310 + 0.0f;
                                        precise float _23312 = _23030 * _23307;
                                        precise float _23313 = _23312 + 0.0f;
                                        precise float _23315 = _23030 * _23309;
                                        precise float _23316 = _23315 + 0.0f;
                                        uint _23320 = asuint(heap_Buffer_float4(NonUniformResourceIndex(_23271)).Load(min((1u + ((_23232 + _23263) * _23265)), 134217727u)).x);
                                        uint _23323 = _23320 >> 18u;
                                        uint _23324 = _23320 >> 9u;
                                        float _23336 = exp2(float(int((_23320 >> 27u) - 24u)));
                                        precise float _23343 = _23336 * float(510u & _23320);
                                        precise float _23344 = _23336 * float(510u & _23324);
                                        precise float _23346 = _23336 * float(510u & _23323);
                                        precise float _23348 = _23343 * asfloat((1u == (1u & _23320)) ? 3212836864u : 1065353216u);
                                        precise float _23350 = asfloat((1u == (1u & _23324)) ? 3212836864u : 1065353216u) * _23344;
                                        precise float _23352 = asfloat((1u == (1u & _23323)) ? 3212836864u : 1065353216u) * _23346;
                                        precise float _23354 = _23027 * _23348;
                                        precise float _23355 = _23354 + _23311;
                                        precise float _23356 = _23027 * _23350;
                                        precise float _23357 = _23356 + _23313;
                                        precise float _23358 = _23027 * _23352;
                                        precise float _23359 = _23358 + _23316;
                                        uint _23363 = asuint(heap_Buffer_float4(NonUniformResourceIndex(_23271)).Load(min((1u + ((_23231 + _23263) * _23265)), 134217727u)).x);
                                        uint _23365 = _23363 >> 9u;
                                        uint _23367 = _23363 >> 18u;
                                        float _23379 = exp2(float(int((_23363 >> 27u) - 24u)));
                                        precise float _23384 = _23379 * float(510u & _23365);
                                        precise float _23385 = _23379 * float(510u & _23363);
                                        precise float _23386 = _23379 * float(510u & _23367);
                                        precise float _23389 = asfloat((1u == (1u & _23365)) ? 3212836864u : 1065353216u) * _23384;
                                        precise float _23391 = _23385 * asfloat((1u == (1u & _23363)) ? 3212836864u : 1065353216u);
                                        precise float _23393 = asfloat((1u == (1u & _23367)) ? 3212836864u : 1065353216u) * _23386;
                                        precise float _23394 = _23029 * _23389;
                                        precise float _23395 = _23394 + _23357;
                                        precise float _23396 = _23029 * _23391;
                                        precise float _23397 = _23396 + _23355;
                                        precise float _23398 = _23029 * _23393;
                                        precise float _23399 = _23398 + _23359;
                                        precise float _23400 = 20.0f * _23395;
                                        precise float _23401 = 20.0f * _23397;
                                        precise float _23402 = 20.0f * _23399;
                                        precise float _23403 = _23400 * _23400;
                                        precise float _23404 = _23401 * _23401;
                                        precise float _23405 = _23404 + _23403;
                                        precise float _23406 = _23402 * _23402;
                                        precise float _23407 = _23406 + _23405;
                                        _33302 = asuint(clamp(sqrt(_23407), 0.0f, 1.0f));
                                    }
                                    _33303 = _33302;
                                }
                                else
                                {
                                    _33303 = 1065353216u;
                                }
                                _23411 = _33303;
                            }
                            else
                            {
                                _23411 = 0u;
                            }
                            bool _23413 = 3u == (23u & asuint(asfloat(heap_ByteAddressBuffer(_22834).Load<uint>((min(((_22870 < _22843) ? _22859 : _22870), 2147483584u) >> 2u) * 4 + 0))));
                            _33290 = _22536;
                            _33292 = _22818;
                            _33294 = _22537;
                            _33296 = 0u;
                            _33298 = uint(_23413);
                            _33300 = _23413 ? 0u : _23411;
                        }
                        else
                        {
                            _33290 = _22536;
                            _33292 = _22818;
                            _33294 = _22537;
                            _33296 = 1065353216u;
                            _33298 = 0u;
                            _33300 = 0u;
                        }
                        _33291 = _33290;
                        _33293 = _33292;
                        _33295 = _33294;
                        _33297 = _33296;
                        _33299 = _33298;
                        _33301 = _33300;
                        _34038 = true;
                    }
                    else
                    {
                        _33291 = _920;
                        _33293 = _920;
                        _33295 = _920;
                        _33297 = _920;
                        _33299 = _920;
                        _33301 = _920;
                        _34038 = false;
                    }
                    _23419 = _33291;
                    _23420 = _33293;
                    _23421 = _33295;
                    _23422 = _33297;
                    _23423 = _33299;
                    _23424 = _33301;
                    _34017 = _34016;
                    _32948 = _34038;
                }
                else
                {
                    _23419 = 0u;
                    _23420 = 0u;
                    _23421 = 0u;
                    _23422 = 0u;
                    _23423 = 0u;
                    _23424 = 0u;
                    _34017 = _34013;
                    _32948 = true;
                }
                bool _34023;
                if (_32948)
                {
                    float _23425 = asfloat(_18611);
                    precise float _23426 = 0.15915493667125701904296875f * _23425;
                    bool _23427 = 0u != _23423;
                    precise float _23429 = (-0.0f) - trunc(_23426);
                    precise float _23430 = _23425 * 0.15915493667125701904296875f;
                    precise float _23431 = _23430 + _23429;
                    uint4 _23432 = WaveActiveBallot(_23427);
                    uint _23436 = uint(countbits(_23432.x) != 0u);
                    bool _23437 = _23436 != 0u;
                    precise float _23439 = _23431 - round(_23431);
                    float _23441 = (_23431 == 0.0f) ? _23431 : _23439;
                    precise float _23442 = _23441 * 6.283185482025146484375f;
                    float _23444 = abs(_23441);
                    precise float _23451 = 1.0f / ((_23444 == 0.25f) ? 0.0f : cos(_23442));
                    precise float _23452 = ((_23444 == 0.5f) ? 0.0f : sin(_23442)) * _23451;
                    float _23453 = asfloat(_23420);
                    precise float _23454 = _23453 * _23452;
                    uint _23455 = asuint(_23454);
                    uint _23492;
                    if (!(asfloat(_23424) > ((((1028443341u | _23455) & 2147483647u) == 0u) ? asfloat(1028443341u & _23455) : max(0.0500000007450580596923828125f, _23454))))
                    {
                        uint _23470 = asuint(asfloat(table_lists.Load<uint>((_16137 >> 2u) * 4 + 0)));
                        bool _23472 = (_23470 >> 31u) != 0u;
                        uint _23476 = min((_23472 ? HEAP_VIEW_SLOT : _23470), NULL_SLOT);
                        bool _23488 = asuint(asfloat(uint2(_920, heap_ByteAddressBuffer(_23476).Load<uint>(((min(((_23472 ? (_23470 << 4u) : 0u) + 208u), 2147483584u) >> 2u) + 1u) * 4 + 0))).y) != 0u;
                        _23492 = ((_23436 == 0u) ? ((0u != _16517) || _23488) : _23488) ? 4294967295u : 0u;
                    }
                    else
                    {
                        _23492 = 4294967295u;
                    }
                    uint4 _23493 = WaveActiveBallot(true);
                    bool _23496 = 4294967295u == _23492;
                    uint _23497 = WaveReadLaneAt(_23422, firstbitlow(_23493.x));
                    uint _23498 = uint(_23496);
                    float _23500 = asfloat(_23422);
                    uint4 _23503 = WaveActiveBallot(!(asfloat(_23497) == _23500));
                    bool _23508 = ((countbits(_23503.x) != 0u) ? 0u : 1u) == 0u;
                    bool _23509 = !_23508;
                    uint _30591;
                    bool _32966;
                    bool _34022;
                    if (_201 ? (_23437 || _23509) : (_23437 || (_23496 ? _23509 : true)))
                    {
                        _30591 = _23498;
                        _34022 = _34017;
                        _32966 = true;
                    }
                    else
                    {
                        float4 _23522 = heap_Texture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((_16522 >> 2u) * 4 + 0))), NULL_SLOT)).Load(int3(uint2(_99, _143), 0u));
                        uint _23531 = asuint(asfloat(table_lists.Load<uint>((_107 >> 2u) * 4 + 0)));
                        uint _23532 = min(_23531, NULL_SLOT);
                        uint _23541 = asuint(asfloat(view_shifts.Load<uint>((min((min(_23531, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                        uint _23554 = asuint(asfloat(table_lists.Load<uint>((_16558 >> 2u) * 4 + 0)));
                        uint _23555 = min(_23554, NULL_SLOT);
                        uint _23564 = asuint(asfloat(view_shifts.Load<uint>((min((min(_23554, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                        uint _23581 = 40u + _23541;
                        float _23588 = asfloat(heap_ByteAddressBuffer(_23532).Load<uint>((min(((_23581 < _23541) ? 40u : _23581), 2147483584u) >> 2u) * 4 + 0));
                        uint _23589 = 44u + _23541;
                        float _23596 = asfloat(heap_ByteAddressBuffer(_23532).Load<uint>((min(((_23589 < _23541) ? 44u : _23589), 2147483584u) >> 2u) * 4 + 0));
                        uint _23597 = 48u + _23541;
                        float _23604 = asfloat(heap_ByteAddressBuffer(_23532).Load<uint>((min(((_23597 < _23541) ? 48u : _23597), 2147483584u) >> 2u) * 4 + 0));
                        uint _23608 = 68u + _23541;
                        float _23615 = asfloat(heap_ByteAddressBuffer(_23532).Load<uint>((min(((_23608 < _23541) ? 68u : _23608), 2147483584u) >> 2u) * 4 + 0));
                        uint _23616 = 72u + _23541;
                        uint _23624 = 76u + _23541;
                        float _23631 = asfloat(heap_ByteAddressBuffer(_23532).Load<uint>((min(((_23624 < _23541) ? 76u : _23624), 2147483584u) >> 2u) * 4 + 0));
                        uint _23632 = 80u + _23541;
                        float _23639 = asfloat(heap_ByteAddressBuffer(_23532).Load<uint>((min(((_23632 < _23541) ? 80u : _23632), 2147483584u) >> 2u) * 4 + 0));
                        uint _23643 = asuint(heap_Texture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((_270 >> 2u) * 4 + 0))), NULL_SLOT)).Load(int3(uint2(_99, _143), 0u)).y);
                        float4 _23644 = heap_Texture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((_16577 >> 2u) * 4 + 0))), NULL_SLOT)).Load(int3(uint2(_99, _143), 0u));
                        float _23646 = _23644.x;
                        uint _23647 = asuint(_23646);
                        uint _23650 = 8u + _23541;
                        uint _23658 = 12u + _23541;
                        uint _23666 = 16u + _23541;
                        uint _23674 = 20u + _23541;
                        uint _23682 = 24u + _23541;
                        uint _23690 = 28u + _23541;
                        uint _23698 = 32u + _23541;
                        uint _23706 = 36u + _23541;
                        precise float _23714 = _23639 * _151;
                        precise float _23715 = _23631 * _149;
                        precise float _23716 = asfloat(heap_ByteAddressBuffer(_23532).Load<uint>((min(((_23658 < _23541) ? 12u : _23658), 2147483584u) >> 2u) * 4 + 0)) + 1.0f;
                        uint _23717 = 308u + _23564;
                        float _23724 = asfloat(heap_ByteAddressBuffer(_23555).Load<uint>((min(((_23717 < _23564) ? 308u : _23717), 2147483584u) >> 2u) * 4 + 0));
                        precise float _23725 = _23714 * (-2.0f);
                        precise float _23726 = _23725 + 1.0f;
                        precise float _23727 = _23715 * 2.0f;
                        precise float _23728 = _23727 + (-1.0f);
                        precise float _23729 = _23724 * 0.5f;
                        uint _23730 = asuint(_23729);
                        precise float _23731 = 255.0f * _23522.y;
                        precise float _23732 = 255.0f * _23522.z;
                        precise float _23733 = 255.0f * _23522.w;
                        uint _23737 = (uint(_23732) << 8u) | uint(_23731);
                        precise float _23745 = _23716 - heap_Texture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((_216 >> 2u) * 4 + 0))), NULL_SLOT)).Load(int3(uint2(_99, _143), 0u)).x;
                        uint _23746 = 7u & _23643;
                        precise float _23748 = 0.00024420025874860584735870361328125f * float(4095u & _23737);
                        precise float _23750 = 0.00024420025874860584735870361328125f * float((((uint(_23733) << 16u) | _23737) >> 12u) & 4095u);
                        precise float _23751 = _23748 * 2.0f;
                        precise float _23752 = _23751 + (-1.0f);
                        precise float _23753 = _23750 * 2.0f;
                        precise float _23754 = _23753 + (-1.0f);
                        precise float _23756 = 1.0f - abs(_23752);
                        precise float _23757 = 1.0f / _23745;
                        precise float _23761 = _23756 - abs(_23754);
                        precise float _23763 = (-0.0f) - _23761;
                        float _23769 = clamp(((asuint(_23763) & 2147483647u) == 0u) ? _23763 : max(_23763, _23763), 0.0f, 1.0f);
                        precise float _23770 = asfloat(heap_ByteAddressBuffer(_23532).Load<uint>((min(((_23650 < _23541) ? 8u : _23650), 2147483584u) >> 2u) * 4 + 0)) * _23757;
                        precise float _23772 = _23646 * 2.0f;
                        precise float _23773 = _23772 + (-1.0f);
                        bool _23774 = _23508 && (0.0f <= _23754);
                        precise float _23779 = (-0.0f) - _23769;
                        precise float _23782 = _23754 + ((_201 ? (_23437 ? false : _23774) : (_23437 ? false : (_23496 && _23774))) ? _23779 : _23769);
                        bool _23784 = _23508 && (0.0f <= _23752);
                        precise float _23790 = asfloat(heap_ByteAddressBuffer(_23532).Load<uint>((min(((_23698 < _23541) ? 32u : _23698), 2147483584u) >> 2u) * 4 + 0)) * _23726;
                        precise float _23791 = _23752 + ((_201 ? (_23437 ? false : _23784) : (_23437 ? false : (_23496 && _23784))) ? _23779 : _23769);
                        precise float _23792 = _23782 * _23782;
                        precise float _23794 = asfloat(heap_ByteAddressBuffer(_23532).Load<uint>((min(((_23690 < _23541) ? 28u : _23690), 2147483584u) >> 2u) * 4 + 0)) * _23728;
                        precise float _23795 = _23794 + _23790;
                        precise float _23797 = _23791 * _23791;
                        precise float _23798 = _23797 + _23792;
                        bool _23799 = 1u == (3u & _23643);
                        precise float _23800 = asfloat(heap_ByteAddressBuffer(_23532).Load<uint>((min(((_23674 < _23541) ? 20u : _23674), 2147483584u) >> 2u) * 4 + 0)) * _23726;
                        precise float _23801 = _23596 * _23726;
                        precise float _23802 = asfloat(heap_ByteAddressBuffer(_23532).Load<uint>((min(((_23706 < _23541) ? 36u : _23706), 2147483584u) >> 2u) * 4 + 0)) + _23795;
                        precise float _23803 = _23761 * _23761;
                        precise float _23804 = _23803 + _23798;
                        precise float _23805 = asfloat(heap_ByteAddressBuffer(_23532).Load<uint>((min(((_23666 < _23541) ? 16u : _23666), 2147483584u) >> 2u) * 4 + 0)) * _23728;
                        precise float _23806 = _23805 + _23800;
                        precise float _23807 = _23588 * _23728;
                        precise float _23808 = _23807 + _23801;
                        float _23809 = rsqrt(_23804);
                        bool _23812 = _23508 && ((2u == _23746) || ((1u == (1u & (_23643 >> 6u))) || _23799));
                        precise float _23817 = (-0.0f) - _23770;
                        float _23818 = (_201 ? (_23437 ? false : _23812) : (_23437 ? false : (_23496 && _23812))) ? _23817 : _23770;
                        precise float _23820 = asfloat(heap_ByteAddressBuffer(_23532).Load<uint>((min(((_23682 < _23541) ? 24u : _23682), 2147483584u) >> 2u) * 4 + 0)) + _23806;
                        precise float _23822 = _23604 + _23808;
                        precise float _23824 = abs(_23773) * _23773;
                        uint _23825 = asuint(_23824);
                        precise float _23826 = 5.75904178619384765625f * _23729;
                        float _23827 = abs(_23818);
                        precise float _23828 = _23827 * _16155;
                        precise float _23830 = _23827 * _23822;
                        precise float _23831 = _23830 + 0.0f;
                        precise float _23832 = _23824 * _23826;
                        precise float _23833 = _23827 * _23802;
                        precise float _23834 = _23833 + 0.0f;
                        precise float _23835 = _23827 * _23820;
                        precise float _23836 = _23835 + 0.0f;
                        precise float _23837 = _23828 + _23828;
                        precise float _23839 = _23761 * _23809;
                        uint _23840 = asuint(_23839);
                        precise float _23841 = _23782 * _23809;
                        uint _23842 = asuint(_23841);
                        precise float _23843 = _23791 * _23809;
                        uint _23844 = asuint(_23843);
                        bool _23845 = !(0.0f > _23818);
                        bool _23847 = _201 ? _23845 : (_23496 && _23845);
                        precise float _23848 = _23841 * _23802;
                        float _23851 = abs(_23832);
                        uint _23854 = asuint(_23851) | _23730;
                        precise float _23861 = _23724 * (-0.5f);
                        uint _23863 = _23847 ? asuint(_23861) : asuint(_23782);
                        precise float _23864 = (-0.0f) - _23820;
                        precise float _23866 = (-0.0f) - asfloat(_23847 ? asuint(_23848) : 0u);
                        precise float _23867 = _23843 * _23864;
                        precise float _23868 = _23867 + _23866;
                        precise float _23872 = 0.5f * asfloat(_23847 ? asuint(((_23854 & 2147483647u) == 0u) ? asfloat(_23854) : min(_23851, _23729)) : _23825);
                        precise float _23875 = (-0.0f) - _23839;
                        precise float _23877 = _23822 * _23875;
                        precise float _23878 = _23877 + asfloat(_23847 ? asuint(_23868) : 0u);
                        precise float _23882 = _23832 * asfloat(_23847 ? asuint(_23878) : 0u);
                        uint _23884 = _23847 ? asuint(_23882) : 0u;
                        float _23885 = asfloat(_23884);
                        float _23886 = asfloat(_23863);
                        float _23887 = min(_23885, _23886);
                        precise float _23906 = 1.5f * abs(asfloat(_23847 ? asuint(((((_23884 & 2147483647u) > 2139095040u) || ((_23863 & 2147483647u) > 2139095040u)) || ((_23730 & 2147483647u) > 2139095040u)) ? min(_23887, _23729) : max(_23887, min(max(_23885, _23886), _23729))) : _23730));
                        precise float _23907 = _23906 + asfloat(_23847 ? asuint(_23872) : _23825);
                        uint _23914 = asuint(asfloat(table_lists.Load<uint>((_16859 >> 2u) * 4 + 0)));
                        uint _23915 = min(_23914, NULL_SLOT);
                        uint _23924 = asuint(asfloat(view_shifts.Load<uint>((min((min(_23914, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                        uint _23929 = asuint(asfloat(table_lists.Load<uint>((_16589 >> 2u) * 4 + 0)));
                        bool _23931 = (_23929 >> 31u) != 0u;
                        uint _23934 = _23931 ? (_23929 << 4u) : 0u;
                        uint _23935 = min((_23931 ? HEAP_VIEW_SLOT : _23929), NULL_SLOT);
                        uint _23939 = min((_23934 + 528u), 2147483584u) >> 2u;
                        float4 _23952 = asfloat(uint4(heap_ByteAddressBuffer(_23935).Load<uint>(_23939 * 4 + 0), heap_ByteAddressBuffer(_23935).Load<uint>((_23939 + 1u) * 4 + 0), heap_ByteAddressBuffer(_23935).Load<uint>((_23939 + 2u) * 4 + 0), heap_ByteAddressBuffer(_23935).Load<uint>((_23939 + 3u) * 4 + 0)));
                        uint _23959 = min((_23934 + 544u), 2147483584u) >> 2u;
                        float4 _23972 = asfloat(uint4(heap_ByteAddressBuffer(_23935).Load<uint>(_23959 * 4 + 0), heap_ByteAddressBuffer(_23935).Load<uint>((_23959 + 1u) * 4 + 0), heap_ByteAddressBuffer(_23935).Load<uint>((_23959 + 2u) * 4 + 0), heap_ByteAddressBuffer(_23935).Load<uint>((_23959 + 3u) * 4 + 0)));
                        precise float _23977 = _16931 * _23836;
                        precise float _23978 = _16932 * _23834;
                        precise float _23979 = _23978 + _23977;
                        precise float _23980 = _16933 * _23831;
                        precise float _23981 = _23980 + _23979;
                        precise float _23982 = _16934 + _23981;
                        uint _23983 = 580u + _23924;
                        uint _23991 = 584u + _23924;
                        precise float _23999 = _23952.x * _23836;
                        precise float _24000 = _23972.x * _23836;
                        precise float _24001 = _23952.y * _23834;
                        precise float _24002 = _24001 + _23999;
                        precise float _24003 = _23972.y * _23834;
                        precise float _24004 = _24003 + _24000;
                        precise float _24005 = _23952.z * _23831;
                        precise float _24006 = _24005 + _24002;
                        precise float _24007 = _23972.z * _23831;
                        precise float _24008 = _24007 + _24004;
                        precise float _24009 = _23952.w + _24006;
                        precise float _24010 = _23972.w + _24008;
                        precise float _24011 = _24009 * 2.0f;
                        precise float _24012 = _24011 + (-1.0f);
                        precise float _24014 = _24010 * 2.0f;
                        precise float _24015 = _24014 + (-1.0f);
                        uint _24021 = 2147483647u & asuint(_24012);
                        uint _24022 = 2147483647u & asuint(_24015);
                        bool _24024 = (!(abs(_24012) > 1.0f)) ? (!(!(abs(_24015) > 1.0f))) : true;
                        uint _24062;
                        uint _24063;
                        uint _24064;
                        uint _24065;
                        if (_201 ? _24024 : (_23496 ? _24024 : true))
                        {
                            _24062 = 1065353216u;
                            _24063 = 0u;
                            _24064 = 0u;
                            _24065 = 0u;
                        }
                        else
                        {
                            precise float _24048 = (-0.89999997615814208984375f) + ((((_24021 | _24022) & 2147483647u) == 0u) ? asfloat(_24021 & _24022) : max(asfloat(_24021), asfloat(_24022)));
                            precise float _24049 = 10.0f * _24048;
                            float4 _24054 = heap_Texture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((min((((_205 + 1248u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0))), NULL_SLOT)).SampleLevel(_62, float2(_24009, _24010), 1.0f);
                            _24062 = asuint(clamp(_24049, 0.0f, 1.0f));
                            _24063 = asuint(_24054.x);
                            _24064 = asuint(_24054.y);
                            _24065 = asuint(_24054.z);
                        }
                        precise float _24076 = (-0.0f) - asfloat(_24063);
                        precise float _24077 = _23982 * asfloat(_24064);
                        precise float _24078 = _24077 + _24076;
                        float _24083 = ((asuint(_24078) & 2147483647u) == 0u) ? 0.0f : max(0.0f, _24078);
                        uint _24087 = _24065 | asuint(_24083);
                        bool _24092 = _23508 && (1u == (1u & (_23643 >> 3u)));
                        uint _24097 = (_201 ? (_23437 ? false : _24092) : (_23437 ? false : (_23496 && _24092))) ? 1065353216u : 0u;
                        precise float _24098 = (-1.44269502162933349609375f) * (((_24087 & 2147483647u) == 0u) ? asfloat(_24087) : min(asfloat(_24065), _24083));
                        float4 _24099 = heap_Texture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((_17025 >> 2u) * 4 + 0))), NULL_SLOT)).Load(int3(uint2(_99, _143), 0u));
                        float _24101 = _24099.x;
                        uint _24102 = asuint(_24101);
                        precise float _24104 = asfloat(heap_ByteAddressBuffer(_23915).Load<uint>((min(((_23991 < _23924) ? 584u : _23991), 2147483584u) >> 2u) * 4 + 0)) + exp2(_24098);
                        float _24105 = clamp(_24104, 0.0f, 1.0f);
                        precise float _24106 = asfloat(heap_ByteAddressBuffer(_23915).Load<uint>((min(((_23983 < _23924) ? 580u : _23983), 2147483584u) >> 2u) * 4 + 0)) - _24105;
                        uint _24111 = asuint(asfloat(table_lists.Load<uint>((_16137 >> 2u) * 4 + 0)));
                        bool _24113 = (_24111 >> 31u) != 0u;
                        uint _24117 = min((_24113 ? HEAP_VIEW_SLOT : _24111), NULL_SLOT);
                        uint _24121 = min(((_24113 ? (_24111 << 4u) : 0u) + 176u), 2147483584u) >> 2u;
                        float4 _24129 = asfloat(uint4(_920, _920, heap_ByteAddressBuffer(_24117).Load<uint>((_24121 + 2u) * 4 + 0), heap_ByteAddressBuffer(_24117).Load<uint>((_24121 + 3u) * 4 + 0)));
                        float _24131 = _24129.w;
                        precise float _24133 = asfloat(_24062) * _24106;
                        precise float _24134 = _24133 + _24105;
                        precise float _24135 = _24129.z - _24131;
                        precise float _24136 = _24134 * _24135;
                        precise float _24137 = _24136 + _24131;
                        float _24146 = (((_24097 | _24102) & 2147483647u) == 0u) ? asfloat(_24097 & _24102) : max(asfloat(_24097), _24101);
                        bool _24147 = 0.0f < _24146;
                        bool _24148 = !_24147;
                        uint _24183;
                        if (_201 ? _24148 : (_23496 ? _24148 : true))
                        {
                            _24183 = asuint(_24137);
                        }
                        else
                        {
                            uint _24155 = asuint(asfloat(table_lists.Load<uint>((_16137 >> 2u) * 4 + 0)));
                            bool _24157 = (_24155 >> 31u) != 0u;
                            uint _24161 = min((_24157 ? HEAP_VIEW_SLOT : _24155), NULL_SLOT);
                            uint _24165 = min(((_24157 ? (_24155 << 4u) : 0u) + 192u), 2147483584u) >> 2u;
                            float4 _24173 = asfloat(uint4(_920, _920, heap_ByteAddressBuffer(_24161).Load<uint>((_24165 + 2u) * 4 + 0), heap_ByteAddressBuffer(_24161).Load<uint>((_24165 + 3u) * 4 + 0)));
                            float _24175 = _24173.w;
                            precise float _24176 = _24173.z - _24175;
                            precise float _24177 = _24134 * _24176;
                            precise float _24178 = _24177 + _24175;
                            precise float _24179 = _24178 - _24137;
                            precise float _24180 = _24146 * _24179;
                            precise float _24181 = _24180 + _24137;
                            _24183 = asuint(_24181);
                        }
                        float _24192 = asfloat(_24183);
                        precise float _24193 = (-0.0f) - _24192;
                        precise float _24194 = _24193 * _24192;
                        precise float _24195 = _24194 + 1.0f;
                        float _24196 = sqrt(_24195);
                        uint _24202 = asuint(heap_Buffer_float4(min(asuint(asfloat(table_lists.Load<uint>((_17176 >> 2u) * 4 + 0))), NULL_SLOT)).Load(min(((_17149 | _17144) | _17187), 134217727u)).x);
                        precise float _24211 = 0.5f + float(_24202 & 255u);
                        precise float _24212 = 0.5f + float((_24202 >> 8u) & 255u);
                        precise float _24213 = 0.5f + float((_24202 >> 16u) & 255u);
                        precise float _24214 = 0.00390625f * _24211;
                        precise float _24216 = 0.00390625f * _24212;
                        uint _24217 = asuint(_24216);
                        precise float _24218 = 0.00390625f * _24213;
                        precise float _24219 = _24214 * 2.0f;
                        precise float _24220 = _24219 + (-1.0f);
                        uint _24221 = asuint(_24220);
                        precise float _24222 = _24216 * 2.0f;
                        precise float _24223 = _24222 + (-1.0f);
                        bool _24227 = abs(_24220) > abs(_24223);
                        bool _24229 = _201 ? _24227 : (_23496 && _24227);
                        precise float _24230 = 1.0f / _24220;
                        precise float _24234 = _24223 * asfloat(_24229 ? asuint(_24230) : _24217);
                        precise float _24238 = 0.785398185253143310546875f * asfloat(_24229 ? asuint(_24234) : asuint(_24214));
                        uint _24240 = _24229 ? asuint(_24238) : _24217;
                        bool _24241 = !_24227;
                        bool _24243 = _201 ? _24241 : (_23496 && _24241);
                        precise float _24244 = 1.0f / _24223;
                        precise float _24248 = _24220 * asfloat(_24243 ? asuint(_24244) : _24240);
                        precise float _24252 = asfloat(_24243 ? asuint(_24248) : _24221) * (-0.785398185253143310546875f);
                        precise float _24253 = _24252 + 1.57079637050628662109375f;
                        float _24281 = asfloat(_24243 ? asuint(_24253) : _24240);
                        precise float _24282 = 0.15915493667125701904296875f * _24281;
                        precise float _24283 = 255.0f * _23644.w;
                        precise float _24284 = 255.0f * _23644.z;
                        precise float _24288 = (-0.0f) - trunc(_24282);
                        precise float _24289 = _24281 * 0.15915493667125701904296875f;
                        precise float _24290 = _24289 + _24288;
                        precise float _24292 = _24290 - round(_24290);
                        float _24294 = (_24290 == 0.0f) ? _24290 : _24292;
                        precise float _24295 = _24294 * 6.283185482025146484375f;
                        float _24297 = abs(_24294);
                        float4 _24307 = heap_Texture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((_17270 >> 2u) * 4 + 0))), NULL_SLOT)).Load(int3(uint2(_99, _143), 0u));
                        float _24313 = _24307.w;
                        uint _24314 = asuint(_24313);
                        uint _24322 = asuint(asfloat(table_lists.Load<uint>((_17319 >> 2u) * 4 + 0)));
                        bool _24324 = (_24322 >> 31u) != 0u;
                        uint _24327 = _24324 ? (_24322 << 4u) : 0u;
                        uint _24328 = min((_24324 ? HEAP_VIEW_SLOT : _24322), NULL_SLOT);
                        uint _24332 = min((_24327 + 208u), 2147483584u) >> 2u;
                        float3 _24342 = asfloat(uint3(heap_ByteAddressBuffer(_24328).Load<uint>(_24332 * 4 + 0), heap_ByteAddressBuffer(_24328).Load<uint>((_24332 + 1u) * 4 + 0), heap_ByteAddressBuffer(_24328).Load<uint>((_24332 + 2u) * 4 + 0)));
                        uint _24348 = min((_24327 + 224u), 2147483584u) >> 2u;
                        float3 _24358 = asfloat(uint3(heap_ByteAddressBuffer(_24328).Load<uint>(_24348 * 4 + 0), heap_ByteAddressBuffer(_24328).Load<uint>((_24348 + 1u) * 4 + 0), heap_ByteAddressBuffer(_24328).Load<uint>((_24348 + 2u) * 4 + 0)));
                        float _24362 = asfloat(_24243 ? asuint(_24223) : _24221);
                        precise float _24363 = _24362 * ((_24297 == 0.5f) ? 0.0f : sin(_24295));
                        precise float _24364 = _24362 * ((_24297 == 0.25f) ? 0.0f : cos(_24295));
                        precise float _24365 = _24196 * _24363;
                        precise float _24366 = _24196 * _24364;
                        precise float _24367 = _24365 * _24365;
                        precise float _24368 = _24366 * _24366;
                        precise float _24369 = _24368 + _24367;
                        precise float _24370 = _24358.x * _24365;
                        precise float _24371 = 1.0f - _24369;
                        precise float _24372 = _24342.x * _24366;
                        precise float _24373 = _24372 + _24370;
                        float _24374 = sqrt(_24371);
                        precise float _24375 = _24358.y * _24365;
                        precise float _24376 = _24358.z * _24365;
                        precise float _24377 = _24342.y * _24366;
                        precise float _24378 = _24377 + _24375;
                        precise float _24379 = _24342.z * _24366;
                        precise float _24380 = _24379 + _24376;
                        precise float _24381 = _17383 * _24374;
                        precise float _24382 = _24381 + _24373;
                        uint _24383 = asuint(_24382);
                        precise float _24384 = _24374 * _17387;
                        precise float _24385 = _24384 + _24378;
                        uint _24386 = asuint(_24385);
                        precise float _24387 = 255.0f * heap_Texture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((_17246 >> 2u) * 4 + 0))), NULL_SLOT)).Load(int3(uint2(_99, _143), 0u)).w;
                        precise float _24390 = _17394 * _24374;
                        precise float _24391 = _24390 + _24380;
                        uint _24392 = asuint(_24391);
                        uint _24395 = 31u & uint(_24387);
                        bool _24396 = 0u != _24395;
                        bool _24397 = !_24396;
                        uint _24580;
                        if (_201 ? _24397 : (_23496 ? _24397 : true))
                        {
                            _24580 = 0u;
                        }
                        else
                        {
                            bool _24400 = 1u != _24395;
                            bool _24401 = !_24400;
                            uint _33289;
                            if (_201 ? _24401 : (_23496 ? _24401 : true))
                            {
                                _33289 = 1u;
                            }
                            else
                            {
                                bool _24404 = 2u != _24395;
                                bool _24405 = !_24404;
                                uint _33288;
                                if (_201 ? _24405 : (_23496 ? _24405 : true))
                                {
                                    _33288 = 4u;
                                }
                                else
                                {
                                    bool _24408 = 3u != _24395;
                                    bool _24409 = !_24408;
                                    uint _33287;
                                    if (_201 ? _24409 : (_23496 ? _24409 : true))
                                    {
                                        _33287 = 2u;
                                    }
                                    else
                                    {
                                        bool _24412 = 4u != _24395;
                                        bool _24413 = !_24412;
                                        uint _33286;
                                        if (_201 ? _24413 : (_23496 ? _24413 : true))
                                        {
                                            _33286 = 64u;
                                        }
                                        else
                                        {
                                            bool _24416 = 5u != _24395;
                                            bool _24417 = !_24416;
                                            uint _33285;
                                            if (_201 ? _24417 : (_23496 ? _24417 : true))
                                            {
                                                _33285 = 16u;
                                            }
                                            else
                                            {
                                                bool _24420 = 6u != _24395;
                                                bool _24421 = !_24420;
                                                uint _33284;
                                                if (_201 ? _24421 : (_23496 ? _24421 : true))
                                                {
                                                    _33284 = 128u;
                                                }
                                                else
                                                {
                                                    bool _24424 = 7u != _24395;
                                                    bool _24425 = !_24424;
                                                    uint _33283;
                                                    if (_201 ? _24425 : (_23496 ? _24425 : true))
                                                    {
                                                        _33283 = 8u;
                                                    }
                                                    else
                                                    {
                                                        bool _24428 = 8u != _24395;
                                                        bool _24429 = !_24428;
                                                        uint _33282;
                                                        if (_201 ? _24429 : (_23496 ? _24429 : true))
                                                        {
                                                            _33282 = 4096u;
                                                        }
                                                        else
                                                        {
                                                            bool _24432 = 9u != _24395;
                                                            bool _24433 = !_24432;
                                                            uint _33281;
                                                            if (_201 ? _24433 : (_23496 ? _24433 : true))
                                                            {
                                                                _33281 = 512u;
                                                            }
                                                            else
                                                            {
                                                                bool _24436 = 10u != _24395;
                                                                bool _24437 = !_24436;
                                                                uint _33280;
                                                                if (_201 ? _24437 : (_23496 ? _24437 : true))
                                                                {
                                                                    _33280 = 16384u;
                                                                }
                                                                else
                                                                {
                                                                    bool _24440 = 11u != _24395;
                                                                    bool _24441 = !_24440;
                                                                    uint _33279;
                                                                    if (_201 ? _24441 : (_23496 ? _24441 : true))
                                                                    {
                                                                        _33279 = 32768u;
                                                                    }
                                                                    else
                                                                    {
                                                                        bool _24444 = 12u != _24395;
                                                                        bool _24445 = !_24444;
                                                                        uint _33278;
                                                                        if (_201 ? _24445 : (_23496 ? _24445 : true))
                                                                        {
                                                                            _33278 = 98304u;
                                                                        }
                                                                        else
                                                                        {
                                                                            bool _24448 = 28u != _24395;
                                                                            bool _24449 = !_24448;
                                                                            uint _33277;
                                                                            if (_201 ? _24449 : (_23496 ? _24449 : true))
                                                                            {
                                                                                _33277 = 262144u;
                                                                            }
                                                                            else
                                                                            {
                                                                                bool _24452 = 29u != _24395;
                                                                                bool _24453 = !_24452;
                                                                                uint _33276;
                                                                                if (_201 ? _24453 : (_23496 ? _24453 : true))
                                                                                {
                                                                                    _33276 = 8224u;
                                                                                }
                                                                                else
                                                                                {
                                                                                    bool _24456 = 13u != _24395;
                                                                                    bool _24457 = !_24456;
                                                                                    uint _33275;
                                                                                    if (_201 ? _24457 : (_23496 ? _24457 : true))
                                                                                    {
                                                                                        _33275 = 5u;
                                                                                    }
                                                                                    else
                                                                                    {
                                                                                        bool _24460 = 14u != _24395;
                                                                                        bool _24461 = !_24460;
                                                                                        uint _33274;
                                                                                        if (_201 ? _24461 : (_23496 ? _24461 : true))
                                                                                        {
                                                                                            _33274 = 32769u;
                                                                                        }
                                                                                        else
                                                                                        {
                                                                                            bool _24464 = 15u != _24395;
                                                                                            bool _24465 = !_24464;
                                                                                            uint _33273;
                                                                                            if (_201 ? _24465 : (_23496 ? _24465 : true))
                                                                                            {
                                                                                                _33273 = 98305u;
                                                                                            }
                                                                                            else
                                                                                            {
                                                                                                bool _24468 = 16u != _24395;
                                                                                                bool _24469 = !_24468;
                                                                                                uint _33272;
                                                                                                if (_201 ? _24469 : (_23496 ? _24469 : true))
                                                                                                {
                                                                                                    _33272 = 3u;
                                                                                                }
                                                                                                else
                                                                                                {
                                                                                                    bool _24472 = 17u != _24395;
                                                                                                    bool _24473 = !_24472;
                                                                                                    uint _33271;
                                                                                                    if (_201 ? _24473 : (_23496 ? _24473 : true))
                                                                                                    {
                                                                                                        _33271 = 4097u;
                                                                                                    }
                                                                                                    else
                                                                                                    {
                                                                                                        bool _24476 = 18u != _24395;
                                                                                                        bool _24477 = !_24476;
                                                                                                        uint _33270;
                                                                                                        if (_201 ? _24477 : (_23496 ? _24477 : true))
                                                                                                        {
                                                                                                            _33270 = 12u;
                                                                                                        }
                                                                                                        else
                                                                                                        {
                                                                                                            bool _24480 = 19u != _24395;
                                                                                                            bool _24481 = !_24480;
                                                                                                            uint _33269;
                                                                                                            if (_201 ? _24481 : (_23496 ? _24481 : true))
                                                                                                            {
                                                                                                                _33269 = 44u;
                                                                                                            }
                                                                                                            else
                                                                                                            {
                                                                                                                bool _24484 = 20u != _24395;
                                                                                                                bool _24485 = !_24484;
                                                                                                                uint _33268;
                                                                                                                if (_201 ? _24485 : (_23496 ? _24485 : true))
                                                                                                                {
                                                                                                                    _33268 = 10u;
                                                                                                                }
                                                                                                                else
                                                                                                                {
                                                                                                                    bool _24488 = 21u != _24395;
                                                                                                                    bool _24489 = !_24488;
                                                                                                                    uint _33267;
                                                                                                                    if (_201 ? _24489 : (_23496 ? _24489 : true))
                                                                                                                    {
                                                                                                                        _33267 = 1058u;
                                                                                                                    }
                                                                                                                    else
                                                                                                                    {
                                                                                                                        bool _24492 = 22u != _24395;
                                                                                                                        bool _24493 = !_24492;
                                                                                                                        uint _33266;
                                                                                                                        if (_201 ? _24493 : (_23496 ? _24493 : true))
                                                                                                                        {
                                                                                                                            _33266 = 1570u;
                                                                                                                        }
                                                                                                                        else
                                                                                                                        {
                                                                                                                            bool _24496 = 23u != _24395;
                                                                                                                            bool _24497 = !_24496;
                                                                                                                            uint _33265;
                                                                                                                            if (_201 ? _24497 : (_23496 ? _24497 : true))
                                                                                                                            {
                                                                                                                                _33265 = 576u;
                                                                                                                            }
                                                                                                                            else
                                                                                                                            {
                                                                                                                                bool _24500 = 24u != _24395;
                                                                                                                                uint _24503 = (_201 ? _24500 : (_23496 && _24500)) ? 33280u : 32832u;
                                                                                                                                bool _24504 = 25u != _24395;
                                                                                                                                bool _24506 = _24500 && _24504;
                                                                                                                                bool _24508 = _201 ? _24506 : (_23496 && _24506);
                                                                                                                                bool _24537 = _23508 && (_24396 && (_24400 && (_24404 && (_24408 && (_24412 && (_24416 && (_24420 && (_24424 && (_24428 && (_24432 && (_24436 && (_24440 && (_24444 && (_24448 && (_24452 && (_24456 && (_24460 && (_24464 && (_24468 && (_24472 && (_24476 && (_24480 && (_24484 && (_24488 && (_24492 && (_24496 && (_24500 && (_24504 && (27u == _24395)))))))))))))))))))))))))))));
                                                                                                                                bool _24573 = _23508 && (_24396 && (_24400 && (_24404 && (_24408 && (_24412 && (_24416 && (_24420 && (_24424 && (_24428 && (_24432 && (_24436 && (_24440 && (_24444 && (_24448 && (_24452 && (_24456 && (_24460 && (_24464 && (_24468 && (_24472 && (_24476 && (_24480 && (_24484 && (_24488 && (_24492 && (_24496 && (_24500 && (_24504 && (26u != _24395)))))))))))))))))))))))))))));
                                                                                                                                _33265 = _24508 ? ((_201 ? (_23437 ? false : _24573) : (_23437 ? false : (_23496 && _24573))) ? (_24508 ? ((_201 ? (_23437 ? false : _24537) : (_23437 ? false : (_23496 && _24537))) ? 135184u : 0u) : _24503) : 135168u) : _24503;
                                                                                                                            }
                                                                                                                            _33266 = _33265;
                                                                                                                        }
                                                                                                                        _33267 = _33266;
                                                                                                                    }
                                                                                                                    _33268 = _33267;
                                                                                                                }
                                                                                                                _33269 = _33268;
                                                                                                            }
                                                                                                            _33270 = _33269;
                                                                                                        }
                                                                                                        _33271 = _33270;
                                                                                                    }
                                                                                                    _33272 = _33271;
                                                                                                }
                                                                                                _33273 = _33272;
                                                                                            }
                                                                                            _33274 = _33273;
                                                                                        }
                                                                                        _33275 = _33274;
                                                                                    }
                                                                                    _33276 = _33275;
                                                                                }
                                                                                _33277 = _33276;
                                                                            }
                                                                            _33278 = _33277;
                                                                        }
                                                                        _33279 = _33278;
                                                                    }
                                                                    _33280 = _33279;
                                                                }
                                                                _33281 = _33280;
                                                            }
                                                            _33282 = _33281;
                                                        }
                                                        _33283 = _33282;
                                                    }
                                                    _33284 = _33283;
                                                }
                                                _33285 = _33284;
                                            }
                                            _33286 = _33285;
                                        }
                                        _33287 = _33286;
                                    }
                                    _33288 = _33287;
                                }
                                _33289 = _33288;
                            }
                            _24580 = _33289;
                        }
                        precise float _24581 = _23615 + (-1.0f);
                        precise float _24582 = asfloat(heap_ByteAddressBuffer(_23532).Load<uint>((min(((_23616 < _23541) ? 72u : _23616), 2147483584u) >> 2u) * 4 + 0)) + (-1.0f);
                        uint _24588 = min(asuint(asfloat(table_lists.Load<uint>((_17258 >> 2u) * 4 + 0))), NULL_SLOT);
                        uint _24600 = uint(int(_24582));
                        uint _24601 = uint(int(_24581));
                        precise float _24603 = _23716 - asfloat(2147483647u & asuint(heap_Texture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((_17258 >> 2u) * 4 + 0))), NULL_SLOT)).Load(int3(uint2(_99, _143), 0u)).x));
                        bool _24604 = _23508 && (_17457 == _24581);
                        uint _24609 = (_201 ? (_23437 ? false : _24604) : (_23437 ? false : (_23496 && _24604))) ? 4294967295u : 1u;
                        uint _24612 = (int(_17522) < int(_24600)) ? _17522 : _24600;
                        precise float _24615 = _23631 * _17516;
                        uint _24616 = _24609 + _99;
                        bool _24617 = _23508 && (_17458 == _24582);
                        uint _24622 = (_201 ? (_23437 ? false : _24617) : (_23437 ? false : (_23496 && _24617))) ? 4294967295u : 1u;
                        float _24623 = float(int(_24609));
                        precise float _24624 = _23639 * _17527;
                        precise float _24625 = 1.0f / _24603;
                        uint _24627 = (int(_24616) < int(0u)) ? _24616 : 0u;
                        uint _24629 = (int(_24616) > int(0u)) ? _24616 : 0u;
                        uint _24631 = (int(_24629) < int(_24601)) ? _24629 : _24601;
                        uint _24634 = _24622 + _143;
                        uint _24636 = (int(_17547) < int(_24601)) ? _17547 : _24601;
                        float _24639 = float(int(_24622));
                        precise float _24640 = _24624 * (-2.0f);
                        precise float _24641 = _24640 + 1.0f;
                        precise float _24642 = _24615 * 2.0f;
                        precise float _24643 = _24642 + (-1.0f);
                        uint _24645 = (int(_24634) < int(0u)) ? _24634 : 0u;
                        uint _24647 = (int(_24634) > int(0u)) ? _24634 : 0u;
                        uint _24649 = (int(_24647) < int(_24600)) ? _24647 : _24600;
                        precise float _24655 = _24639 + _24639;
                        precise float _24656 = _24623 + _24623;
                        precise float _24657 = 0.0f * _23639;
                        precise float _24658 = _24657 + _24641;
                        float4 _24662 = heap_Texture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((_17502 >> 2u) * 4 + 0))), NULL_SLOT)).Load(int3(uint2(_99, _143), 0u));
                        uint _24672 = asuint(asfloat(table_lists.Load<uint>((_107 >> 2u) * 4 + 0)));
                        uint _24673 = min(_24672, NULL_SLOT);
                        uint _24682 = asuint(asfloat(view_shifts.Load<uint>((min((min(_24672, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                        uint _24683 = 8u + _24682;
                        float _24690 = asfloat(heap_ByteAddressBuffer(_24673).Load<uint>((min(((_24683 < _24682) ? 8u : _24683), 2147483584u) >> 2u) * 4 + 0));
                        uint _24691 = 16u + _24682;
                        float _24698 = asfloat(heap_ByteAddressBuffer(_24673).Load<uint>((min(((_24691 < _24682) ? 16u : _24691), 2147483584u) >> 2u) * 4 + 0));
                        uint _24699 = 20u + _24682;
                        float _24706 = asfloat(heap_ByteAddressBuffer(_24673).Load<uint>((min(((_24699 < _24682) ? 20u : _24699), 2147483584u) >> 2u) * 4 + 0));
                        uint _24707 = 24u + _24682;
                        float _24714 = asfloat(heap_ByteAddressBuffer(_24673).Load<uint>((min(((_24707 < _24682) ? 24u : _24707), 2147483584u) >> 2u) * 4 + 0));
                        uint _24715 = 28u + _24682;
                        float _24722 = asfloat(heap_ByteAddressBuffer(_24673).Load<uint>((min(((_24715 < _24682) ? 28u : _24715), 2147483584u) >> 2u) * 4 + 0));
                        uint _24723 = 32u + _24682;
                        float _24730 = asfloat(heap_ByteAddressBuffer(_24673).Load<uint>((min(((_24723 < _24682) ? 32u : _24723), 2147483584u) >> 2u) * 4 + 0));
                        uint _24731 = 36u + _24682;
                        float _24738 = asfloat(heap_ByteAddressBuffer(_24673).Load<uint>((min(((_24731 < _24682) ? 36u : _24731), 2147483584u) >> 2u) * 4 + 0));
                        precise float _24739 = (-0.0f) - _24655;
                        precise float _24740 = _23639 * _24739;
                        precise float _24741 = _24740 + _24641;
                        precise float _24742 = _23631 * _24656;
                        precise float _24743 = _24742 + _24643;
                        precise float _24744 = (-0.0f) - _23631;
                        precise float _24745 = 0.0f * _24744;
                        precise float _24746 = _24745 + _24643;
                        precise float _24747 = _24706 * _24741;
                        precise float _24748 = _24730 * _24741;
                        precise float _24749 = _23596 * _24741;
                        precise float _24750 = _24690 * _24625;
                        precise float _24751 = _24730 * _24658;
                        precise float _24752 = _24698 * _24746;
                        precise float _24753 = _24752 + _24747;
                        precise float _24754 = _24722 * _24746;
                        precise float _24755 = _24754 + _24748;
                        precise float _24756 = _23588 * _24746;
                        precise float _24757 = _24756 + _24749;
                        precise float _24758 = _23820 * _24750;
                        precise float _24759 = _24758 + 0.0f;
                        precise float _24760 = _23802 * _24750;
                        precise float _24761 = _24760 + 0.0f;
                        precise float _24762 = _23822 * _24750;
                        precise float _24763 = _24762 + 0.0f;
                        precise float _24764 = _24706 * _24658;
                        precise float _24765 = _23596 * _24658;
                        precise float _24766 = _24722 * _24743;
                        precise float _24767 = _24766 + _24751;
                        precise float _24768 = _23604 + _24757;
                        precise float _24769 = _24698 * _24743;
                        precise float _24770 = _24769 + _24764;
                        precise float _24771 = _23588 * _24743;
                        precise float _24772 = _24771 + _24765;
                        precise float _24773 = _24714 + _24753;
                        precise float _24774 = _24714 + _24770;
                        precise float _24776 = _23716 - abs(heap_Texture2D_float4(_24588).Load(int3(uint2((int(_24627) > int(_24631)) ? _24627 : _24631, (int(_17520) > int(_24612)) ? _17520 : _24612), 0u)).x);
                        precise float _24777 = _24738 + _24767;
                        precise float _24779 = _23716 - abs(heap_Texture2D_float4(_24588).Load(int3(uint2((int(_17545) > int(_24636)) ? _17545 : _24636, (int(_24645) > int(_24649)) ? _24645 : _24649), 0u)).x);
                        precise float _24780 = 255.0f * _24662.x;
                        precise float _24781 = 255.0f * _24662.y;
                        precise float _24782 = 1.0f / _24776;
                        precise float _24783 = 255.0f * _24662.z;
                        precise float _24784 = _23604 + _24772;
                        precise float _24787 = 1.0f / _24779;
                        uint _24790 = (uint(_24781) << 8u) | uint(_24780);
                        precise float _24791 = _24690 * _24782;
                        precise float _24792 = _24738 + _24755;
                        precise float _24795 = _24690 * _24787;
                        precise float _24797 = (-0.0f) - _24763;
                        precise float _24798 = _24791 * _24784;
                        precise float _24799 = _24798 + _24797;
                        precise float _24802 = (-0.0f) - _24759;
                        precise float _24803 = _24795 * _24773;
                        precise float _24804 = _24803 + _24802;
                        precise float _24805 = _24791 * _24774;
                        precise float _24806 = _24805 + _24802;
                        precise float _24808 = (-0.0f) - _24761;
                        precise float _24809 = _24791 * _24777;
                        precise float _24810 = _24809 + _24808;
                        precise float _24811 = _24795 * _24768;
                        precise float _24812 = _24811 + _24797;
                        precise float _24813 = _24799 * _24804;
                        precise float _24814 = _24795 * _24792;
                        precise float _24815 = _24814 + _24808;
                        precise float _24816 = 0.00024420025874860584735870361328125f * float(4095u & _24790);
                        precise float _24818 = _24810 * _24812;
                        precise float _24819 = (-0.0f) - _24813;
                        precise float _24820 = _24806 * _24812;
                        precise float _24821 = _24820 + _24819;
                        precise float _24823 = _24806 * _24815;
                        precise float _24824 = _24816 * 2.0f;
                        precise float _24825 = _24824 + (-1.0f);
                        precise float _24826 = (-0.0f) - _24818;
                        precise float _24827 = _24799 * _24815;
                        precise float _24828 = _24827 + _24826;
                        precise float _24829 = _24821 * _24821;
                        precise float _24830 = 0.00024420025874860584735870361328125f * float((((uint(_24783) << 16u) | _24790) >> 12u) & 4095u);
                        precise float _24831 = (-0.0f) - _24823;
                        precise float _24832 = _24810 * _24804;
                        precise float _24833 = _24832 + _24831;
                        precise float _24834 = _24828 * _24828;
                        precise float _24835 = _24834 + _24829;
                        precise float _24836 = _24830 * 2.0f;
                        precise float _24837 = _24836 + (-1.0f);
                        precise float _24839 = 1.0f - abs(_24825);
                        precise float _24840 = _24833 * _24833;
                        precise float _24841 = _24840 + _24835;
                        precise float _24844 = _24839 - abs(_24837);
                        float _24845 = rsqrt(_24841);
                        precise float _24846 = (-0.0f) - _24844;
                        float _24852 = clamp(((asuint(_24846) & 2147483647u) == 0u) ? _24846 : max(_24846, _24846), 0.0f, 1.0f);
                        bool _24853 = _23508 && (0.0f <= _24837);
                        precise float _24858 = (-0.0f) - _24852;
                        precise float _24861 = _24845 * _24821;
                        precise float _24862 = _24845 * _24828;
                        precise float _24863 = _24837 + ((_201 ? (_23437 ? false : _24853) : (_23437 ? false : (_23496 && _24853))) ? _24858 : _24852);
                        bool _24864 = _23508 && (_24609 != _24622);
                        precise float _24871 = _24845 * _24833;
                        precise float _24872 = 1.0f - _24662.w;
                        uint _24873 = asuint(_24872);
                        float _24874 = asfloat((_201 ? (_23437 ? false : _24864) : (_23437 ? false : (_23496 && _24864))) ? 3212836864u : 1065353216u);
                        precise float _24875 = _24874 * _24861;
                        bool _24876 = _23508 && (0.0f <= _24825);
                        precise float _24882 = _24874 * _24862;
                        precise float _24883 = _24874 * _24871;
                        precise float _24884 = _24875 * _24875;
                        precise float _24885 = _24825 + ((_201 ? (_23437 ? false : _24876) : (_23437 ? false : (_23496 && _24876))) ? _24858 : _24852);
                        precise float _24886 = _24863 * _24863;
                        precise float _24887 = _24882 * _24882;
                        precise float _24888 = _24887 + _24884;
                        precise float _24889 = _24885 * _24885;
                        precise float _24890 = _24889 + _24886;
                        precise float _24891 = _24883 * _24883;
                        precise float _24892 = _24891 + _24888;
                        precise float _24893 = _24844 * _24844;
                        precise float _24894 = _24893 + _24890;
                        float _24895 = rsqrt(_24892);
                        float _24896 = rsqrt(_24894);
                        precise float _24897 = _24885 * _24896;
                        uint _24898 = asuint(_24897);
                        precise float _24899 = _24863 * _24896;
                        uint _24900 = asuint(_24899);
                        precise float _24901 = _24844 * _24896;
                        uint _24902 = asuint(_24901);
                        precise float _24903 = _24895 * _24882;
                        precise float _24904 = _24895 * _24875;
                        precise float _24905 = _24895 * _24883;
                        bool _24906 = 0u == (128u & _24580);
                        bool _24907 = !_24906;
                        uint _25798;
                        uint _25799;
                        uint _25800;
                        uint _25801;
                        uint _25802;
                        uint _25803;
                        uint _25804;
                        uint _25805;
                        if (_201 ? _24907 : (_23496 ? _24907 : true))
                        {
                            _25798 = _146;
                            _25799 = _24580;
                            _25800 = _24314;
                            _25801 = 0u;
                            _25802 = _24314;
                            _25803 = _23844;
                            _25804 = _23842;
                            _25805 = _23840;
                        }
                        else
                        {
                            uint _24922 = 9216u & _24580;
                            float4 _24923 = heap_Texture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((min((((_205 + 1856u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0))), NULL_SLOT)).Load(int3(uint2(_99, _143), 0u));
                            float _24925 = _24923.x;
                            uint _24926 = asuint(_24925);
                            float _24928 = _24923.z;
                            float _24930 = _24923.w;
                            uint _24931 = asuint(_24930);
                            bool _24932 = 0u == _24922;
                            bool _24933 = !_24932;
                            uint _25181;
                            uint _25182;
                            uint _25183;
                            uint _25184;
                            uint _25185;
                            if (_201 ? _24933 : (_23496 ? _24933 : true))
                            {
                                _25181 = _24580;
                                _25182 = asuint(_24307.y);
                                _25183 = asuint(_24307.z);
                                _25184 = _23647;
                                _25185 = _24922;
                            }
                            else
                            {
                                uint _24936 = 5u & _24580;
                                bool _24937 = 5u != _24936;
                                bool _24938 = !_24937;
                                uint _33245;
                                uint _33247;
                                uint _33249;
                                uint _33251;
                                uint _33253;
                                if (_201 ? _24938 : (_23496 ? _24938 : true))
                                {
                                    _33245 = _24580;
                                    _33247 = 0u;
                                    _33249 = _24936;
                                    _33251 = _23647;
                                    _33253 = 0u;
                                }
                                else
                                {
                                    uint _24942 = 3u & _24580;
                                    uint _24943 = 4097u & _24580;
                                    bool _24944 = 32769u != (32769u & _24580);
                                    bool _24945 = 3u != _24942;
                                    bool _24946 = 4097u != _24943;
                                    bool _24949 = _24944 ? (_24945 ? (!_24946) : true) : true;
                                    uint _33244;
                                    uint _33246;
                                    uint _33248;
                                    uint _33250;
                                    uint _33252;
                                    if (_201 ? _24949 : (_23496 ? _24949 : true))
                                    {
                                        _33244 = _24580;
                                        _33246 = 0u;
                                        _33248 = _24942;
                                        _33250 = _24943;
                                        _33252 = 0u;
                                    }
                                    else
                                    {
                                        bool _24953 = 12u == (12u & _24580);
                                        bool _24954 = !_24953;
                                        uint _25040;
                                        uint _25041;
                                        if (_201 ? _24954 : (_23496 ? _24954 : true))
                                        {
                                            _25040 = _24942;
                                            _25041 = 0u;
                                        }
                                        else
                                        {
                                            bool _24960 = !(1u == (1u & (_24580 >> 5u)));
                                            uint _25024;
                                            if (_201 ? _24960 : (_23496 ? _24960 : true))
                                            {
                                                _25024 = 0u;
                                            }
                                            else
                                            {
                                                precise float _24963 = 255.0f * _24928;
                                                precise float _24964 = 255.0f * _24930;
                                                bool _24969 = 32767u < ((uint(_24964) << 8u) + uint(_24963));
                                                bool _24970 = !_24969;
                                                uint _24997;
                                                if (_201 ? _24970 : (_23496 ? _24970 : true))
                                                {
                                                    _24997 = 0u;
                                                }
                                                else
                                                {
                                                    uint _24977 = asuint(asfloat(table_lists.Load<uint>((_16558 >> 2u) * 4 + 0)));
                                                    uint _24978 = min(_24977, NULL_SLOT);
                                                    uint _24987 = asuint(asfloat(view_shifts.Load<uint>((min((min(_24977, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                                                    uint _24988 = 1504u + _24987;
                                                    _24997 = asuint(asfloat(heap_ByteAddressBuffer(_24978).Load<uint>((min(((_24988 < _24987) ? 1504u : _24988), 2147483584u) >> 2u) * 4 + 0)));
                                                }
                                                uint _33264;
                                                if (_201 ? _24969 : (_23496 ? _24969 : true))
                                                {
                                                    _33264 = _24997;
                                                }
                                                else
                                                {
                                                    uint _25004 = asuint(asfloat(table_lists.Load<uint>((_16558 >> 2u) * 4 + 0)));
                                                    uint _25005 = min(_25004, NULL_SLOT);
                                                    uint _25014 = asuint(asfloat(view_shifts.Load<uint>((min((min(_25004, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                                                    uint _25015 = 1508u + _25014;
                                                    _33264 = asuint(asfloat(heap_ByteAddressBuffer(_25005).Load<uint>((min(((_25015 < _25014) ? 1508u : _25015), 2147483584u) >> 2u) * 4 + 0)));
                                                }
                                                _25024 = _33264;
                                            }
                                            bool _25034 = _23508 && (_24906 && (_24932 && (_24937 && (_24944 && (_24945 && (_24946 && (_24953 && (0.0f < _24313))))))));
                                            _25040 = (_201 ? (_23437 ? false : _25034) : (_23437 ? false : (_23496 && _25034))) ? (16u | _24580) : _24580;
                                            _25041 = _25024;
                                        }
                                        uint _25172;
                                        uint _25173;
                                        uint _25174;
                                        uint _25175;
                                        if (_201 ? _24953 : (_23496 ? _24953 : true))
                                        {
                                            _25172 = _25040;
                                            _25173 = _24943;
                                            _25174 = _25041;
                                            _25175 = _24314;
                                        }
                                        else
                                        {
                                            uint _25044 = 10u & _24580;
                                            bool _25045 = 10u == _25044;
                                            bool _25047 = _201 ? _25045 : (_23496 && _25045);
                                            uint _25048 = 16u | _24580;
                                            bool _25050 = 0.0f < _24313;
                                            bool _25059 = _23508 && (_24906 && (_24932 && (_24937 && (_24944 && (_24945 && (_24946 && (_24953 ? false : (_25045 && _25050))))))));
                                            uint _33254;
                                            uint _33255;
                                            uint _33257;
                                            if (_201 ? _25045 : (_23496 ? _25045 : true))
                                            {
                                                _33254 = _25047 ? ((_201 ? (_23437 ? false : _25059) : (_23437 ? false : (_23496 && _25059))) ? (_25047 ? _25048 : _25044) : _24580) : _25040;
                                                _33255 = _24943;
                                                _33257 = _24314;
                                            }
                                            else
                                            {
                                                uint _25068 = 32832u & _24580;
                                                bool _25069 = 32832u != _25068;
                                                bool _25070 = !_25069;
                                                uint _25166;
                                                uint _25167;
                                                uint _25168;
                                                if (_201 ? _25070 : (_23496 ? _25070 : true))
                                                {
                                                    _25166 = _24580;
                                                    _25167 = 0u;
                                                    _25168 = _24943;
                                                }
                                                else
                                                {
                                                    uint _25073 = 4096u & _24580;
                                                    bool _25074 = 0u == _25073;
                                                    bool _25075 = !_25074;
                                                    uint _25138;
                                                    uint _25139;
                                                    uint _25140;
                                                    if (_201 ? _25075 : (_23496 ? _25075 : true))
                                                    {
                                                        _25138 = _25073;
                                                        _25139 = _25068;
                                                        _25140 = _24943;
                                                    }
                                                    else
                                                    {
                                                        uint _25078 = 16u & _24580;
                                                        bool _25079 = 0u == _25078;
                                                        bool _25080 = !_25079;
                                                        uint _25111;
                                                        uint _25112;
                                                        uint _25113;
                                                        if (_201 ? _25080 : (_23496 ? _25080 : true))
                                                        {
                                                            _25111 = _25078;
                                                            _25112 = _25068;
                                                            _25113 = _24943;
                                                        }
                                                        else
                                                        {
                                                            uint _25083 = 16897u & _24580;
                                                            bool _25084 = 0u == _25083;
                                                            bool _25087 = _201 ? _25084 : (_23496 && _25084);
                                                            bool _25102 = _23508 && (_24906 && (_24932 && (_24937 && (_24944 && (_24945 && (_24946 && (_24953 ? false : (_25045 ? false : (_25069 && (_25074 && (_25079 && (_25084 && ((0u != _24580) && _25050)))))))))))));
                                                            bool _25106 = _201 ? (_23437 ? false : _25102) : (_23437 ? false : (_23496 && _25102));
                                                            _25111 = _25087 ? (_25106 ? _24314 : 0u) : 0u;
                                                            _25112 = _25087 ? (_25106 ? (_25087 ? _25048 : _24580) : _24580) : _24580;
                                                            _25113 = _25083;
                                                        }
                                                        uint _33261;
                                                        uint _33262;
                                                        uint _33263;
                                                        if (_201 ? _25079 : (_23496 ? _25079 : true))
                                                        {
                                                            _33261 = _25111;
                                                            _33262 = _25112;
                                                            _33263 = _25113;
                                                        }
                                                        else
                                                        {
                                                            bool _25116 = 27u == _24395;
                                                            bool _25118 = _201 ? _25116 : (_23496 && _25116);
                                                            precise float _25119 = 255.0f * _24313;
                                                            precise float _25133 = 0.066666670143604278564453125f * asfloat(_25118 ? asuint(float((_25118 ? (((_25118 ? uint(asfloat(_25118 ? asuint(_25119) : _25111)) : _25111) >> 4u) & 15u) : _25111) & 255u)) : _25111);
                                                            _33261 = _25118 ? asuint(_25133) : _24314;
                                                            _33262 = _24580;
                                                            _33263 = _25113;
                                                        }
                                                        _25138 = _33261;
                                                        _25139 = _33262;
                                                        _25140 = _33263;
                                                    }
                                                    uint _33258;
                                                    uint _33259;
                                                    uint _33260;
                                                    if (_201 ? _25074 : (_23496 ? _25074 : true))
                                                    {
                                                        _33258 = _25139;
                                                        _33259 = _25138;
                                                        _33260 = _25140;
                                                    }
                                                    else
                                                    {
                                                        bool _25144 = 131088u == (131088u & _24580);
                                                        bool _25146 = _201 ? _25144 : (_23496 && _25144);
                                                        precise float _25147 = 255.0f * _24313;
                                                        precise float _25161 = 0.066666670143604278564453125f * asfloat(_25146 ? asuint(float((_25146 ? (((_25146 ? uint(asfloat(_25146 ? asuint(_25147) : 0u)) : 0u) >> 4u) & 15u) : 0u) & 255u)) : 0u);
                                                        _33258 = _24580;
                                                        _33259 = _25146 ? asuint(_25161) : 0u;
                                                        _33260 = _25140;
                                                    }
                                                    _25166 = _33258;
                                                    _25167 = _33259;
                                                    _25168 = _33260;
                                                }
                                                _33254 = _25166;
                                                _33255 = _25168;
                                                _33257 = _25167;
                                            }
                                            _25172 = _33254;
                                            _25173 = _33255;
                                            _25174 = 0u;
                                            _25175 = _33257;
                                        }
                                        _33244 = _25172;
                                        _33246 = _25175;
                                        _33248 = _25172;
                                        _33250 = _25173;
                                        _33252 = _25174;
                                    }
                                    _33245 = _33244;
                                    _33247 = _33246;
                                    _33249 = _33248;
                                    _33251 = _33250;
                                    _33253 = _33252;
                                }
                                _25181 = _33245;
                                _25182 = _33247;
                                _25183 = _33249;
                                _25184 = _33251;
                                _25185 = _33253;
                            }
                            uint _33192;
                            uint _33194;
                            uint _33196;
                            uint _33198;
                            uint _33200;
                            uint _33202;
                            uint _33204;
                            uint _33206;
                            if (_201 ? _24932 : (_23496 ? _24932 : true))
                            {
                                _33192 = _146;
                                _33194 = _25181;
                                _33196 = _24314;
                                _33198 = _25185;
                                _33200 = _25182;
                                _33202 = _23844;
                                _33204 = _23842;
                                _33206 = _23840;
                            }
                            else
                            {
                                precise float _25200 = _23615 * _148;
                                precise float _25201 = _25200 + _145;
                                uint _25202 = uint(_25201);
                                uint _25210 = (1u << (_25202 & 31u)) & asuint(heap_Buffer_float4(min(asuint(asfloat(table_lists.Load<uint>((min((((_205 + 160u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0))), NULL_SLOT)).Load(min((_25202 >> 5u), 134217727u)).x);
                                uint _25211 = 8192u & _25181;
                                bool _25212 = 0u != _25210;
                                bool _25213 = 0u == _25211;
                                bool _25214 = !_25213;
                                uint _25666;
                                uint _25667;
                                uint _25668;
                                uint _25669;
                                uint _25670;
                                uint _25671;
                                uint _25672;
                                uint _25673;
                                uint _25674;
                                uint _25675;
                                uint _25676;
                                uint _25677;
                                uint _25678;
                                uint _25679;
                                if (_201 ? _25214 : (_23496 ? _25214 : true))
                                {
                                    _25666 = _25211;
                                    _25667 = _25181;
                                    _25668 = _25182;
                                    _25669 = _24314;
                                    _25670 = _25184;
                                    _25671 = _24898;
                                    _25672 = _25185;
                                    _25673 = _24900;
                                    _25674 = _24902;
                                    _25675 = _24926;
                                    _25676 = _24931;
                                    _25677 = _23844;
                                    _25678 = _23842;
                                    _25679 = _23840;
                                }
                                else
                                {
                                    bool _25219 = 1u == (1u & (_25181 >> 10u));
                                    bool _25220 = !_25219;
                                    uint _33218;
                                    uint _33219;
                                    uint _33221;
                                    uint _33222;
                                    uint _33223;
                                    uint _33224;
                                    uint _33225;
                                    uint _33226;
                                    uint _33227;
                                    uint _33228;
                                    uint _33229;
                                    uint _33230;
                                    uint _33231;
                                    if (_201 ? _25220 : (_23496 ? _25220 : true))
                                    {
                                        _33218 = 0u;
                                        _33219 = _25181;
                                        _33221 = 0u;
                                        _33222 = _25184;
                                        _33223 = _24898;
                                        _33224 = 0u;
                                        _33225 = _24900;
                                        _33226 = _24902;
                                        _33227 = _24926;
                                        _33228 = _24931;
                                        _33229 = _23844;
                                        _33230 = _23842;
                                        _33231 = _23840;
                                    }
                                    else
                                    {
                                        uint _25227 = asuint(asfloat(table_lists.Load<uint>((_16558 >> 2u) * 4 + 0)));
                                        uint _25228 = min(_25227, NULL_SLOT);
                                        uint _25237 = asuint(asfloat(view_shifts.Load<uint>((min((min(_25227, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                                        precise float _25238 = 255.0f * _24923.y;
                                        precise float _25239 = 255.0f * _24925;
                                        precise float _25241 = 255.0f * asfloat(_25184);
                                        uint _25242 = uint(_25238);
                                        uint _25248 = ((_25242 << 8u) & 1792u) | uint(_25239);
                                        uint _25249 = 1500u + _25237;
                                        bool _25265 = _23508 && (_24906 && (_24932 ? false : (_25213 && (_25219 && (0u == (8u & _25242))))));
                                        bool _25272 = !(2047u != _25248);
                                        uint _25474;
                                        uint _25475;
                                        uint _25476;
                                        uint _25477;
                                        uint _25478;
                                        uint _25479;
                                        uint _25480;
                                        uint _25481;
                                        uint _25482;
                                        uint _25483;
                                        uint _25484;
                                        uint _25485;
                                        if (_201 ? _25272 : (_23496 ? _25272 : true))
                                        {
                                            _25474 = 1065353216u;
                                            _25475 = 0u;
                                            _25476 = 0u;
                                            _25477 = 0u;
                                            _25478 = 0u;
                                            _25479 = 0u;
                                            _25480 = 0u;
                                            _25481 = 1065353216u;
                                            _25482 = _23844;
                                            _25483 = _23842;
                                            _25484 = _23840;
                                            _25485 = 1065353216u;
                                        }
                                        else
                                        {
                                            uint _25283 = asuint(asfloat(table_lists.Load<uint>((min((((_205 + 480u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                                            uint _25284 = min(_25283, NULL_SLOT);
                                            uint _25293 = asuint(asfloat(view_shifts.Load<uint>((min((min(_25283, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                                            uint _25294 = _25248 * 32u;
                                            uint _25295 = _25294 + _25293;
                                            uint _25299 = min(((_25295 < _25293) ? _25294 : _25295), 2147483584u) >> 2u;
                                            float3 _25309 = asfloat(uint3(heap_ByteAddressBuffer(_25284).Load<uint>(_25299 * 4 + 0), heap_ByteAddressBuffer(_25284).Load<uint>((_25299 + 1u) * 4 + 0), heap_ByteAddressBuffer(_25284).Load<uint>((_25299 + 2u) * 4 + 0)));
                                            float _25310 = _25309.x;
                                            float _25311 = _25309.y;
                                            float _25312 = _25309.z;
                                            uint _25313 = _25294 + 12u;
                                            uint _25314 = _25313 + _25293;
                                            uint _25318 = min(((_25314 < _25293) ? _25313 : _25314), 2147483584u) >> 2u;
                                            float3 _25328 = asfloat(uint3(heap_ByteAddressBuffer(_25284).Load<uint>(_25318 * 4 + 0), heap_ByteAddressBuffer(_25284).Load<uint>((_25318 + 1u) * 4 + 0), heap_ByteAddressBuffer(_25284).Load<uint>((_25318 + 2u) * 4 + 0)));
                                            float _25329 = _25328.x;
                                            uint _25330 = asuint(_25329);
                                            float _25331 = _25328.y;
                                            uint _25332 = asuint(_25331);
                                            float _25333 = _25328.z;
                                            uint _25334 = asuint(_25333);
                                            precise float _25335 = _25311 * _25331;
                                            precise float _25336 = _25310 * _25329;
                                            precise float _25337 = _25336 + _25335;
                                            precise float _25338 = _25312 * _25333;
                                            precise float _25339 = _25338 + _25337;
                                            precise float _25340 = (-0.0f) - _25331;
                                            precise float _25341 = _25340 * _25339;
                                            precise float _25342 = _25341 + _25311;
                                            precise float _25343 = (-0.0f) - _25329;
                                            precise float _25344 = _25343 * _25339;
                                            precise float _25345 = _25344 + _25310;
                                            precise float _25346 = (-0.0f) - _25333;
                                            precise float _25347 = _25346 * _25339;
                                            precise float _25348 = _25347 + _25312;
                                            precise float _25349 = _25342 * _25342;
                                            precise float _25350 = _25345 * _25345;
                                            precise float _25351 = _25350 + _25349;
                                            precise float _25352 = _25348 * _25348;
                                            precise float _25353 = _25352 + _25351;
                                            float _25354 = rsqrt(_25353);
                                            precise float _25355 = _25342 * _25354;
                                            uint _25356 = asuint(_25355);
                                            precise float _25357 = _25348 * _25354;
                                            uint _25358 = asuint(_25357);
                                            precise float _25359 = _25310 * _25333;
                                            precise float _25360 = _25345 * _25354;
                                            uint _25361 = asuint(_25360);
                                            precise float _25362 = _25312 * _25331;
                                            precise float _25363 = (-0.0f) - _25359;
                                            precise float _25364 = _25312 * _25329;
                                            precise float _25365 = _25364 + _25363;
                                            precise float _25366 = (-0.0f) - _25362;
                                            precise float _25367 = _25311 * _25333;
                                            precise float _25368 = _25367 + _25366;
                                            precise float _25369 = _25311 * _25329;
                                            precise float _25370 = _25365 * _25365;
                                            precise float _25371 = (-0.0f) - _25369;
                                            precise float _25372 = _25310 * _25331;
                                            precise float _25373 = _25372 + _25371;
                                            precise float _25374 = _25368 * _25368;
                                            precise float _25375 = _25374 + _25370;
                                            precise float _25376 = _25373 * _25373;
                                            precise float _25377 = _25376 + _25375;
                                            float _25378 = rsqrt(_25377);
                                            precise float _25379 = _25378 * _25365;
                                            uint _25380 = asuint(_25379);
                                            precise float _25381 = _25378 * _25368;
                                            uint _25382 = asuint(_25381);
                                            precise float _25383 = _25378 * _25373;
                                            uint _25384 = asuint(_25383);
                                            bool _25386 = !(1.0f > _24928);
                                            uint _33232;
                                            uint _33233;
                                            uint _33234;
                                            uint _33235;
                                            uint _33236;
                                            uint _33237;
                                            uint _33238;
                                            uint _33239;
                                            uint _33240;
                                            uint _33241;
                                            uint _33242;
                                            uint _33243;
                                            if (_201 ? _25386 : (_23496 ? _25386 : true))
                                            {
                                                _33232 = _25361;
                                                _33233 = _25358;
                                                _33234 = _25356;
                                                _33235 = _25382;
                                                _33236 = _25384;
                                                _33237 = _25330;
                                                _33238 = _25332;
                                                _33239 = _25334;
                                                _33240 = _23844;
                                                _33241 = _23842;
                                                _33242 = _23840;
                                                _33243 = _25380;
                                            }
                                            else
                                            {
                                                precise float _25389 = 1.0f - _24928;
                                                uint _25398 = asuint(asfloat(table_lists.Load<uint>((min((((_205 + 2112u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                                                bool _25400 = (_25398 >> 31u) != 0u;
                                                uint _25404 = min((_25400 ? HEAP_VIEW_SLOT : _25398), NULL_SLOT);
                                                uint _25408 = min(((_25400 ? (_25398 << 4u) : 0u) + 48u), 2147483584u) >> 2u;
                                                float4 _25416 = asfloat(uint4(_920, _920, heap_ByteAddressBuffer(_25404).Load<uint>((_25408 + 2u) * 4 + 0), heap_ByteAddressBuffer(_25404).Load<uint>((_25408 + 3u) * 4 + 0)));
                                                float _25417 = _25416.z;
                                                float _25418 = _25416.w;
                                                precise float _25432 = _25418 * asfloat(_25182);
                                                precise float _25434 = _25418 * asfloat(_25183);
                                                float4 _25437 = heap_Texture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((min((((_205 + 704u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0))), NULL_SLOT)).SampleLevel(_63, float2(_25432, _25434), 0.0f);
                                                precise float _25441 = _25437.y * 2.0f;
                                                precise float _25442 = _25441 + (-1.0f);
                                                precise float _25443 = _25437.x * 2.0f;
                                                precise float _25444 = _25443 + (-1.0f);
                                                precise float _25445 = _25417 * _25442;
                                                precise float _25446 = _25417 * _25444;
                                                precise float _25447 = _25379 * _25445;
                                                precise float _25448 = _25381 * _25445;
                                                precise float _25449 = _25383 * _25445;
                                                precise float _25450 = _25355 * _25446;
                                                precise float _25451 = _25450 + _25447;
                                                precise float _25452 = _25360 * _25446;
                                                precise float _25453 = _25452 + _25448;
                                                precise float _25454 = _25357 * _25446;
                                                precise float _25455 = _25454 + _25449;
                                                precise float _25456 = _25389 * _25451;
                                                precise float _25457 = _25456 + _23841;
                                                precise float _25458 = _25389 * _25453;
                                                precise float _25459 = _25458 + _23843;
                                                precise float _25460 = _25389 * _25455;
                                                precise float _25461 = _25460 + _23839;
                                                precise float _25462 = _25457 * _25457;
                                                precise float _25463 = _25459 * _25459;
                                                precise float _25464 = _25463 + _25462;
                                                precise float _25465 = _25461 * _25461;
                                                precise float _25466 = _25465 + _25464;
                                                float _25467 = rsqrt(_25466);
                                                precise float _25468 = _25467 * _25457;
                                                precise float _25470 = _25467 * _25459;
                                                precise float _25472 = _25467 * _25461;
                                                _33232 = _25361;
                                                _33233 = _25358;
                                                _33234 = _25356;
                                                _33235 = _25382;
                                                _33236 = _25384;
                                                _33237 = _25330;
                                                _33238 = _25332;
                                                _33239 = _25334;
                                                _33240 = asuint(_25470);
                                                _33241 = asuint(_25468);
                                                _33242 = asuint(_25472);
                                                _33243 = _25380;
                                            }
                                            _25474 = _33232;
                                            _25475 = _33233;
                                            _25476 = _33234;
                                            _25477 = _33235;
                                            _25478 = _33236;
                                            _25479 = _33237;
                                            _25480 = _33238;
                                            _25481 = _33239;
                                            _25482 = _33240;
                                            _25483 = _33241;
                                            _25484 = _33242;
                                            _25485 = _33243;
                                        }
                                        float _25486 = asfloat(_25483);
                                        precise float _25487 = _24899 - _25486;
                                        float _25488 = asfloat(_25482);
                                        precise float _25489 = _24897 - _25488;
                                        float _25490 = asfloat(_25484);
                                        precise float _25491 = _24901 - _25490;
                                        float _25492 = asfloat((_201 ? (_23437 ? false : _25265) : (_23437 ? false : (_23496 && _25265))) ? asuint(_24928) : 0u);
                                        precise float _25494 = _24872 * _25487;
                                        precise float _25495 = _25494 + _25486;
                                        precise float _25496 = _24872 * _25489;
                                        precise float _25497 = _25496 + _25488;
                                        precise float _25498 = _24872 * _25491;
                                        precise float _25499 = _25498 + _25490;
                                        precise float _25501 = _25495 * _25495;
                                        precise float _25502 = _25497 * _25497;
                                        precise float _25503 = _25502 + _25501;
                                        precise float _25504 = _25499 * _25499;
                                        precise float _25505 = _25504 + _25503;
                                        float _25506 = rsqrt(_25505);
                                        precise float _25507 = _25497 * _25506;
                                        precise float _25509 = _25495 * _25506;
                                        precise float _25511 = _25499 * _25506;
                                        bool _25513 = (0.01960784383118152618408203125f < _25492) ? _25272 : true;
                                        uint _25647;
                                        uint _25648;
                                        uint _25649;
                                        uint _25650;
                                        uint _25651;
                                        uint _25652;
                                        if (_201 ? _25513 : (_23496 ? _25513 : true))
                                        {
                                            _25647 = _25248;
                                            _25648 = _25477;
                                            _25649 = 1u | _25181;
                                            _25650 = _23844;
                                            _25651 = _23842;
                                            _25652 = _23840;
                                        }
                                        else
                                        {
                                            precise float _25517 = asfloat(_25183) * 2.0f;
                                            precise float _25518 = _25517 + (-1.0f);
                                            precise float _25520 = asfloat(_25182) * 2.0f;
                                            precise float _25521 = _25520 + (-1.0f);
                                            precise float _25523 = _25518 * asfloat(_25485);
                                            precise float _25524 = _25518 * _25518;
                                            precise float _25526 = _25518 * asfloat(_25477);
                                            precise float _25528 = _25518 * asfloat(_25478);
                                            precise float _25530 = _25521 * asfloat(_25476);
                                            precise float _25531 = _25530 + _25523;
                                            precise float _25532 = _25521 * _25521;
                                            precise float _25533 = _25532 + _25524;
                                            precise float _25535 = _25521 * asfloat(_25474);
                                            precise float _25536 = _25535 + _25526;
                                            precise float _25539 = _25521 * asfloat(_25475);
                                            precise float _25540 = _25539 + _25528;
                                            precise float _25541 = _25531 * _25531;
                                            uint _25552 = asuint(asfloat(table_lists.Load<uint>((min((((_205 + 2112u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                                            bool _25554 = (_25552 >> 31u) != 0u;
                                            uint _25558 = min((_25554 ? HEAP_VIEW_SLOT : _25552), NULL_SLOT);
                                            uint _25562 = min(((_25554 ? (_25552 << 4u) : 0u) + 80u), 2147483584u) >> 2u;
                                            float3 _25572 = asfloat(uint3(heap_ByteAddressBuffer(_25558).Load<uint>(_25562 * 4 + 0), heap_ByteAddressBuffer(_25558).Load<uint>((_25562 + 1u) * 4 + 0), heap_ByteAddressBuffer(_25558).Load<uint>((_25562 + 2u) * 4 + 0)));
                                            float _25574 = _25572.y;
                                            precise float _25576 = _25536 * _25536;
                                            precise float _25577 = _25576 + _25541;
                                            precise float _25578 = _25540 * _25540;
                                            precise float _25579 = _25578 + _25577;
                                            precise float _25581 = sqrt(_25533) * _25572.x;
                                            precise float _25583 = (-0.0f) - rsqrt(_25579);
                                            float _25584 = asfloat(_25480);
                                            precise float _25585 = (-0.0f) - _25584;
                                            precise float _25586 = _25531 * _25583;
                                            precise float _25587 = _25586 + _25585;
                                            float _25588 = asfloat(_25479);
                                            precise float _25589 = (-0.0f) - _25588;
                                            precise float _25590 = _25536 * _25583;
                                            precise float _25591 = _25590 + _25589;
                                            float _25592 = asfloat(_25481);
                                            precise float _25593 = (-0.0f) - _25592;
                                            precise float _25594 = _25540 * _25583;
                                            precise float _25595 = _25594 + _25593;
                                            precise float _25597 = _25574 * _25587;
                                            precise float _25598 = _25597 + _25584;
                                            precise float _25599 = _25574 * _25591;
                                            precise float _25600 = _25599 + _25588;
                                            precise float _25601 = _25574 * _25595;
                                            precise float _25602 = _25601 + _25592;
                                            precise float _25603 = _25584 - _25598;
                                            precise float _25604 = _25588 - _25600;
                                            precise float _25605 = _25572.z * log2(clamp(_25581, 0.0f, 1.0f));
                                            float _25606 = exp2(_25605);
                                            precise float _25607 = _25603 * _25606;
                                            precise float _25608 = _25607 + _25598;
                                            precise float _25609 = _25592 - _25602;
                                            precise float _25610 = _25604 * _25606;
                                            precise float _25611 = _25610 + _25600;
                                            precise float _25612 = _25608 * _25608;
                                            precise float _25613 = _25609 * _25606;
                                            precise float _25614 = _25613 + _25602;
                                            precise float _25615 = _25611 * _25611;
                                            precise float _25616 = _25615 + _25612;
                                            precise float _25617 = _25614 * _25614;
                                            precise float _25618 = _25617 + _25616;
                                            float _25619 = rsqrt(_25618);
                                            precise float _25620 = (-0.0f) - _23841;
                                            precise float _25621 = _25608 * _25619;
                                            precise float _25622 = _25621 + _25620;
                                            precise float _25623 = (-0.0f) - _23843;
                                            precise float _25624 = _25611 * _25619;
                                            precise float _25625 = _25624 + _25623;
                                            precise float _25626 = _25614 * _25619;
                                            precise float _25627 = _25626 + _23875;
                                            precise float _25628 = _25492 * _25622;
                                            precise float _25629 = _25628 + _23841;
                                            precise float _25631 = _25492 * _25625;
                                            precise float _25632 = _25631 + _23843;
                                            precise float _25633 = _25492 * _25627;
                                            precise float _25634 = _25633 + _23839;
                                            precise float _25635 = _25629 * _25629;
                                            precise float _25636 = _25632 * _25632;
                                            precise float _25637 = _25636 + _25635;
                                            precise float _25638 = _25634 * _25634;
                                            precise float _25639 = _25638 + _25637;
                                            float _25640 = rsqrt(_25639);
                                            precise float _25641 = _25640 * _25632;
                                            precise float _25643 = _25640 * _25629;
                                            precise float _25645 = _25640 * _25634;
                                            _25647 = asuint(_25629);
                                            _25648 = asuint(_25536);
                                            _25649 = 2053u | _25181;
                                            _25650 = asuint(_25641);
                                            _25651 = asuint(_25643);
                                            _25652 = asuint(_25645);
                                        }
                                        _33218 = (uint(_25241) >> 6u) & 1u;
                                        _33219 = _25649;
                                        _33221 = _24873;
                                        _33222 = _25647;
                                        _33223 = asuint(_25507);
                                        _33224 = asuint(asfloat(heap_ByteAddressBuffer(_25228).Load<uint>((min(((_25249 < _25237) ? 1500u : _25249), 2147483584u) >> 2u) * 4 + 0)));
                                        _33225 = asuint(_25509);
                                        _33226 = asuint(_25511);
                                        _33227 = _25648;
                                        _33228 = _25479;
                                        _33229 = _25650;
                                        _33230 = _25651;
                                        _33231 = _25652;
                                    }
                                    _25666 = _33218;
                                    _25667 = _33219;
                                    _25668 = 0u;
                                    _25669 = _33221;
                                    _25670 = _33222;
                                    _25671 = _33223;
                                    _25672 = _33224;
                                    _25673 = _33225;
                                    _25674 = _33226;
                                    _25675 = _33227;
                                    _25676 = _33228;
                                    _25677 = _33229;
                                    _25678 = _33230;
                                    _25679 = _33231;
                                }
                                uint _25742;
                                uint _25743;
                                uint _25744;
                                uint _25745;
                                uint _25746;
                                uint _25747;
                                uint _25748;
                                uint _25749;
                                uint _25750;
                                uint _25751;
                                uint _25752;
                                if (_201 ? _25213 : (_23496 ? _25213 : true))
                                {
                                    _25742 = _25666;
                                    _25743 = _25667;
                                    _25744 = _25668;
                                    _25745 = _25669;
                                    _25746 = _25671;
                                    _25747 = _25672;
                                    _25748 = _25673;
                                    _25749 = _25674;
                                    _25750 = _25677;
                                    _25751 = _25678;
                                    _25752 = _25679;
                                }
                                else
                                {
                                    precise float _25683 = 255.0f * asfloat(_25675);
                                    bool _25686 = _23508 && (_24906 && (_24932 ? false : _25212));
                                    uint _25692 = 16u | _25667;
                                    uint _25693 = uint(_25683);
                                    uint _25694 = 127u & _25693;
                                    bool _25697 = 0u != ((_25693 & 128u) | _25210);
                                    bool _25699 = _201 ? _25697 : (_23496 && _25697);
                                    precise float _25701 = 255.0f * asfloat(_25670);
                                    uint _25709 = _25699 ? (((_25699 ? uint(asfloat(_25699 ? asuint(_25701) : 0u)) : 0u) >> 6u) & 1u) : 0u;
                                    bool _25710 = !_25212;
                                    uint _33207;
                                    uint _33208;
                                    uint _33209;
                                    uint _33210;
                                    uint _33211;
                                    uint _33212;
                                    uint _33213;
                                    uint _33214;
                                    uint _33215;
                                    uint _33216;
                                    uint _33217;
                                    if (_201 ? _25710 : (_23496 ? _25710 : true))
                                    {
                                        _33207 = _25709;
                                        _33208 = _25692;
                                        _33209 = _25676;
                                        _33210 = 0u;
                                        _33211 = _25671;
                                        _33212 = _25694;
                                        _33213 = _25673;
                                        _33214 = _25674;
                                        _33215 = _23844;
                                        _33216 = _23842;
                                        _33217 = _23840;
                                    }
                                    else
                                    {
                                        precise float _25714 = asfloat(_25673) - _23841;
                                        precise float _25716 = asfloat(_25671) - _23843;
                                        precise float _25718 = asfloat(_25674) - _23839;
                                        float _25719 = asfloat((_201 ? (_23437 ? false : _25686) : (_23437 ? false : (_23496 && _25686))) ? _24873 : 0u);
                                        precise float _25720 = _25714 * _25719;
                                        precise float _25721 = _25720 + _23841;
                                        precise float _25722 = _25716 * _25719;
                                        precise float _25723 = _25722 + _23843;
                                        precise float _25724 = _25718 * _25719;
                                        precise float _25725 = _25724 + _23839;
                                        precise float _25726 = _25721 * _25721;
                                        precise float _25727 = _25723 * _25723;
                                        precise float _25728 = _25727 + _25726;
                                        precise float _25729 = _25725 * _25725;
                                        precise float _25730 = _25729 + _25728;
                                        float _25731 = rsqrt(_25730);
                                        precise float _25732 = _25723 * _25731;
                                        precise float _25734 = _25721 * _25731;
                                        precise float _25736 = _25725 * _25731;
                                        _33207 = _25709;
                                        _33208 = _25692;
                                        _33209 = _25676;
                                        _33210 = _24873;
                                        _33211 = asuint(_25732);
                                        _33212 = _25694;
                                        _33213 = asuint(_25734);
                                        _33214 = asuint(_25736);
                                        _33215 = _23844;
                                        _33216 = _23842;
                                        _33217 = _23840;
                                    }
                                    _25742 = _33207;
                                    _25743 = _33208;
                                    _25744 = _33209;
                                    _25745 = _33210;
                                    _25746 = _33211;
                                    _25747 = _33212;
                                    _25748 = _33213;
                                    _25749 = _33214;
                                    _25750 = _33215;
                                    _25751 = _33216;
                                    _25752 = _33217;
                                }
                                uint _25754 = (_25743 & 1024u) | _25210;
                                bool _25758 = (0u != _25742) ? (!(0u != _25754)) : true;
                                uint _33191;
                                uint _33193;
                                uint _33195;
                                uint _33197;
                                uint _33199;
                                uint _33201;
                                uint _33203;
                                uint _33205;
                                if (_201 ? _25758 : (_23496 ? _25758 : true))
                                {
                                    _33191 = _25754;
                                    _33193 = _25743;
                                    _33195 = _25745;
                                    _33197 = _25747;
                                    _33199 = _25744;
                                    _33201 = _25750;
                                    _33203 = _25751;
                                    _33205 = _25752;
                                }
                                else
                                {
                                    float _25762 = asfloat(_25751);
                                    precise float _25763 = asfloat(_25748) - _25762;
                                    float _25765 = asfloat(_25750);
                                    precise float _25766 = asfloat(_25746) - _25765;
                                    float _25768 = asfloat(_25752);
                                    precise float _25769 = asfloat(_25749) - _25768;
                                    float _25771 = asfloat(_25745);
                                    precise float _25772 = _25763 * _25771;
                                    precise float _25773 = _25772 + _25762;
                                    precise float _25774 = _25766 * _25771;
                                    precise float _25775 = _25774 + _25765;
                                    precise float _25776 = _25769 * _25771;
                                    precise float _25777 = _25776 + _25768;
                                    precise float _25778 = _25773 * _25773;
                                    precise float _25779 = _25775 * _25775;
                                    precise float _25780 = _25779 + _25778;
                                    precise float _25781 = _25777 * _25777;
                                    precise float _25782 = _25781 + _25780;
                                    float _25783 = rsqrt(_25782);
                                    precise float _25784 = _25775 * _25783;
                                    precise float _25786 = _25773 * _25783;
                                    precise float _25788 = _25777 * _25783;
                                    _33191 = asuint(_25769);
                                    _33193 = _25743;
                                    _33195 = _25745;
                                    _33197 = _25747;
                                    _33199 = _25744;
                                    _33201 = asuint(_25784);
                                    _33203 = asuint(_25786);
                                    _33205 = asuint(_25788);
                                }
                                _33192 = _33191;
                                _33194 = _33193;
                                _33196 = _33195;
                                _33198 = _33197;
                                _33200 = _33199;
                                _33202 = _33201;
                                _33204 = _33203;
                                _33206 = _33205;
                            }
                            _25798 = _33192;
                            _25799 = _33194;
                            _25800 = _33196;
                            _25801 = _33198;
                            _25802 = _33200;
                            _25803 = _33202;
                            _25804 = _33204;
                            _25805 = _33206;
                        }
                        precise float _25806 = _24385 * _23841;
                        float _25807 = asfloat(_25802);
                        precise float _25809 = _24382 * _23843;
                        precise float _25810 = _25809 + _25806;
                        precise float _25811 = _24391 * _23839;
                        precise float _25812 = _25811 + _25810;
                        bool _25816 = _23508 && ((0.0f == _25807) ? (!(0.0f >= _25812)) : true);
                        uint _30556;
                        uint _30557;
                        uint _30558;
                        bool _32968;
                        bool _34021;
                        if (countbits(WaveActiveBallot(_201 ? (_23437 ? false : _25816) : (_23437 ? false : (_23496 && _25816))).x) != 0u)
                        {
                            precise float _25826 = _24904 * asfloat(_25804);
                            bool _25828 = 0.0f < _25807;
                            bool _25829 = 5u != _23746;
                            precise float _25831 = _24903 * asfloat(_25803);
                            precise float _25832 = _25831 + _25826;
                            float _25833 = asfloat(2147483647u & asuint(_23818));
                            precise float _25834 = 0.5f * _25833;
                            precise float _25837 = _24905 * asfloat(_25805);
                            precise float _25838 = _25837 + _25832;
                            precise float _25839 = 0.004999999888241291046142578125f * _25834;
                            precise float _25840 = _25839 + 0.0f;
                            precise float _25842 = _25838 * _25838;
                            bool _25845 = _23508 && (_25828 && (_25829 && (0u == (3104u & _25799))));
                            precise float _25851 = (-0.0f) - _25842;
                            precise float _25852 = _25851 * _25842;
                            precise float _25853 = _25852 + 1.0f;
                            float _25855 = asfloat((_201 ? (_23437 ? false : _25845) : (_23437 ? false : (_23496 && _25845))) ? 1000593162u : 981668463u);
                            precise float _25856 = _24218 * _25855;
                            precise float _25857 = _25856 + _25855;
                            uint _25862 = asuint(asfloat(table_lists.Load<uint>((_17319 >> 2u) * 4 + 0)));
                            bool _25864 = (_25862 >> 31u) != 0u;
                            uint _25868 = min((_25864 ? HEAP_VIEW_SLOT : _25862), NULL_SLOT);
                            uint _25872 = min(((_25864 ? (_25862 << 4u) : 0u) + 256u), 2147483584u) >> 2u;
                            float2 _25879 = asfloat(uint2(heap_ByteAddressBuffer(_25868).Load<uint>(_25872 * 4 + 0), heap_ByteAddressBuffer(_25868).Load<uint>((_25872 + 1u) * 4 + 0)));
                            float _25880 = _25879.x;
                            bool _25882 = _23508 && _23799;
                            bool _25886 = _201 ? (_23437 ? false : _25882) : (_23437 ? false : (_23496 && _25882));
                            uint _25887 = _25886 ? 0u : asuint(_25840);
                            precise float _25888 = clamp(_25853, 0.0f, 1.0f) * _25857;
                            uint _25889 = asuint(_25888);
                            float _25897 = (((_25889 | _25887) & 2147483647u) == 0u) ? asfloat(_25889 & _25887) : max(_25888, asfloat(_25887));
                            precise float _25898 = _23843 * _25897;
                            precise float _25899 = _25898 + _23836;
                            uint _25900 = asuint(_25899);
                            precise float _25901 = _23841 * _25897;
                            precise float _25902 = _25901 + _23834;
                            uint _25903 = asuint(_25902);
                            precise float _25904 = _23839 * _25897;
                            precise float _25905 = _25904 + _23831;
                            uint _25906 = asuint(_25905);
                            bool _25907 = _23508 && _24147;
                            uint _25912 = (_201 ? (_23437 ? false : _25907) : (_23437 ? false : (_23496 && _25907))) ? 16u : 32u;
                            bool _25913 = _25880 <= _25833;
                            bool _25914 = !_25913;
                            uint _26040;
                            uint _26041;
                            if (_201 ? _25914 : (_23496 ? _25914 : true))
                            {
                                _26040 = _25912;
                                _26041 = _25800;
                            }
                            else
                            {
                                uint _25921 = asuint(asfloat(table_lists.Load<uint>((_16558 >> 2u) * 4 + 0)));
                                uint _25922 = min(_25921, NULL_SLOT);
                                uint _25931 = asuint(asfloat(view_shifts.Load<uint>((min((min(_25921, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                                uint _25932 = 1532u + _25931;
                                uint _25941 = 1536u + _25931;
                                uint _25950 = 1520u + _25931;
                                precise float _25963 = 0.3333333432674407958984375f * float(asuint(asfloat(heap_ByteAddressBuffer(_25922).Load<uint>((min(((_25941 < _25931) ? 1536u : _25941), 2147483584u) >> 2u) * 4 + 0))) + _143);
                                precise float _25964 = 0.3333333432674407958984375f * float(asuint(asfloat(heap_ByteAddressBuffer(_25922).Load<uint>((min(((_25932 < _25931) ? 1532u : _25932), 2147483584u) >> 2u) * 4 + 0))) + _99);
                                float _25965 = frac(_25963);
                                float _25967 = (_25965 >= 1.0f) ? 0.999999940395355224609375f : _25965;
                                precise float _25968 = (-0.0f) - _25963;
                                bool _25971 = _23508 && (_25913 && (_25963 >= _25968));
                                precise float _25976 = (-0.0f) - _25967;
                                float _25978 = frac(_25964);
                                float _25980 = (_25978 >= 1.0f) ? 0.999999940395355224609375f : _25978;
                                precise float _25981 = (-0.0f) - _25964;
                                precise float _25983 = 3.0f * ((_201 ? (_23437 ? false : _25971) : (_23437 ? false : (_23496 && _25971))) ? _25967 : _25976);
                                bool _25985 = _23508 && (_25913 && (_25964 >= _25981));
                                precise float _25990 = (-0.0f) - _25980;
                                precise float _25992 = 3.0f * _25983;
                                precise float _25993 = 3.0f * ((_201 ? (_23437 ? false : _25985) : (_23437 ? false : (_23496 && _25985))) ? _25980 : _25990);
                                precise float _25994 = _25993 + _25992;
                                uint _25996 = asuint(asfloat(heap_ByteAddressBuffer(_25922).Load<uint>((min(((_25950 < _25931) ? 1520u : _25950), 2147483584u) >> 2u) * 4 + 0))) + uint(int(_25994));
                                uint _26001 = uint((954437177ull * uint64_t(_25996)) >> 32ull) >> 1u;
                                uint _26004 = _25996 - ((_26001 << 3u) + _26001);
                                bool _26005 = 0u != _26004;
                                bool _26007 = _201 ? _26005 : (_23496 && _26005);
                                precise float _26022 = 0.100000001490116119384765625f * asfloat(_26007 ? asuint(float((_26007 ? ((407331666u >> ((_26007 ? (28u & (_26007 ? ((_26004 << 2u) + 28u) : 1063675494u)) : 1063675494u) & 31u)) & 15u) : 1063675494u) & 255u)) : 1063675494u);
                                precise float _26025 = _25879.y - _25880;
                                precise float _26026 = _25833 - _25880;
                                precise float _26027 = 1.0f / _26025;
                                precise float _26028 = _26026 * _26027;
                                bool _26033 = _23508 && (_25913 && (asfloat(_26007 ? asuint(_26022) : 1063675494u) > clamp(_26028, 0.0f, 1.0f)));
                                uint _26038 = (_201 ? (_23437 ? false : _26033) : (_23437 ? false : (_23496 && _26033))) ? 0u : 128u;
                                _26040 = _26038 | _25912;
                                _26041 = _26038;
                            }
                            bool _26042 = 0.0f > _25812;
                            bool _26045 = _25828 ? (_25829 ? (!_26042) : true) : true;
                            uint _26203;
                            uint _26204;
                            uint _26205;
                            if (_201 ? _26045 : (_23496 ? _26045 : true))
                            {
                                _26203 = _25900;
                                _26204 = _25903;
                                _26205 = _25906;
                            }
                            else
                            {
                                bool _26048 = 0u == _23746;
                                bool _26049 = !_26048;
                                uint _26126;
                                if (_201 ? _26049 : (_23496 ? _26049 : true))
                                {
                                    _26126 = 0u;
                                }
                                else
                                {
                                    uint _26060 = asuint(asfloat(table_lists.Load<uint>((min((((_205 + 608u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                                    uint _26061 = min(_26060, NULL_SLOT);
                                    uint _26070 = asuint(asfloat(view_shifts.Load<uint>((min((min(_26060, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                                    uint _26072 = (((uint(_24283) << 8u) | uint(_24284)) * 48u) + 12u;
                                    uint _26073 = _26072 + _26070;
                                    uint _26090 = asuint(asfloat(table_lists.Load<uint>((min((((_205 + 96u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                                    uint _26091 = min(_26090, NULL_SLOT);
                                    uint _26100 = asuint(asfloat(view_shifts.Load<uint>((min((min(_26090, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                                    uint _26103 = ((asuint(asfloat(heap_ByteAddressBuffer(_26061).Load<uint>((min(((_26073 < _26070) ? _26072 : _26073), 2147483584u) >> 2u) * 4 + 0))) >> 16u) * 32u) + 24u;
                                    uint _26104 = _26103 + _26100;
                                    bool _26120 = _23508 && (_25828 && (_25829 && (_26042 && (_26048 && (1u == (1u & (asuint(asfloat(heap_ByteAddressBuffer(_26091).Load<uint>((min(((_26104 < _26100) ? _26103 : _26104), 2147483584u) >> 2u) * 4 + 0))) >> 20u)))))));
                                    _26126 = (_201 ? (_23437 ? false : _26120) : (_23437 ? false : (_23496 && _26120))) ? 4294967295u : 0u;
                                }
                                bool _26127 = 4294967295u == _26126;
                                uint _33188;
                                uint _33189;
                                uint _33190;
                                if (_201 ? _26127 : (_23496 ? _26127 : true))
                                {
                                    _33188 = _25900;
                                    _33189 = _25903;
                                    _33190 = _25906;
                                }
                                else
                                {
                                    bool _26132 = !(0u != _25801);
                                    uint _26190;
                                    if (_201 ? _26132 : (_23496 ? _26132 : true))
                                    {
                                        _26190 = _25886 ? 1022739087u : 1036831949u;
                                    }
                                    else
                                    {
                                        uint _26143 = asuint(asfloat(table_lists.Load<uint>((min((((_205 + 640u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                                        uint _26144 = min(_26143, NULL_SLOT);
                                        uint _26153 = asuint(asfloat(view_shifts.Load<uint>((min((min(_26143, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                                        precise float _26154 = 1.0f - _25807;
                                        uint _26156 = _25801 * 48u;
                                        uint _26157 = _26156 + 36u;
                                        uint _26158 = _26157 + _26153;
                                        uint _26166 = _26156 + 40u;
                                        uint _26167 = _26166 + _26153;
                                        float _26174 = asfloat(heap_ByteAddressBuffer(_26144).Load<uint>((min(((_26167 < _26153) ? _26166 : _26167), 2147483584u) >> 2u) * 4 + 0));
                                        uint _26175 = _26156 + 44u;
                                        uint _26176 = _26175 + _26153;
                                        precise float _26184 = asfloat(heap_ByteAddressBuffer(_26144).Load<uint>((min(((_26158 < _26153) ? _26157 : _26158), 2147483584u) >> 2u) * 4 + 0)) * log2(_26154);
                                        precise float _26185 = asfloat(heap_ByteAddressBuffer(_26144).Load<uint>((min(((_26176 < _26153) ? _26175 : _26176), 2147483584u) >> 2u) * 4 + 0)) - _26174;
                                        precise float _26187 = exp2(_26184) * _26185;
                                        precise float _26188 = _26187 + _26174;
                                        _26190 = asuint(_26188);
                                    }
                                    precise float _26191 = (-0.0f) - _23843;
                                    float _26192 = asfloat(_26190);
                                    precise float _26193 = _26191 * _26192;
                                    precise float _26194 = _26193 + _23836;
                                    precise float _26196 = (-0.0f) - _23841;
                                    precise float _26197 = _26196 * _26192;
                                    precise float _26198 = _26197 + _23834;
                                    precise float _26200 = _23875 * _26192;
                                    precise float _26201 = _26200 + _23831;
                                    _33188 = asuint(_26194);
                                    _33189 = asuint(_26198);
                                    _33190 = asuint(_26201);
                                }
                                _26203 = _33188;
                                _26204 = _33189;
                                _26205 = _33190;
                            }
                            uint _26206 = _210 & 65535u;
                            uint _26212 = uint((uint64_t(_206) | (uint64_t(_26206) << 32ull)) >> 8ull);
                            uint4 _26217 = WaveActiveBallot(_201 ? (_23437 ? false : _23508) : (_23437 ? false : (_23496 && _23508)));
                            precise float _26220 = (-140.0f) + _25833;
                            float _26221 = asfloat(_23847 ? asuint(_23907) : 0u);
                            precise float _26222 = _23837 + _26221;
                            uint _26223 = asuint(_26222);
                            uint _26224 = WaveReadLaneAt(_26212, firstbitlow(_26217.x));
                            precise float _26225 = 0.01666666753590106964111328125f * _26220;
                            float _26226 = clamp(_26225, 0.0f, 1.0f);
                            float _26227 = abs(_25812);
                            uint _26229 = asuint(_26227);
                            uint64_t _26237 = uint64_t(_26224) << 8ull;
                            precise float _26241 = (-2.0f) * _26226;
                            precise float _26242 = _26241 + 3.0f;
                            uint _26243 = uint(_26237) | 48u;
                            precise float _26244 = 1.0f / ((((1036831949u | _26229) & 2147483647u) == 0u) ? asfloat(1036831949u & _26229) : max(0.100000001490116119384765625f, _26227));
                            uint _26249 = min(((_26243 >> 16u) | ((uint(_26237 >> 32ull) & 255u) << 16u)), 2097151u);
                            uint _26252 = min((_26249 << 3u), 2147483584u) >> 2u;
                            float2 _26259 = asfloat(uint2(0u, 0u));
                            uint _26262 = asuint(_26259.x);
                            uint _26272 = min((_211 + _26262), NULL_SLOT);
                            uint _26281 = 1u;
                            precise float _26282 = _26226 * _26242;
                            precise float _26283 = _26226 * _26282;
                            uint _26284 = 516u | _26040;
                            precise float _26285 = 0.20000000298023223876953125f * _26244;
                            precise float _26286 = _26285 + _26221;
                            uint _26293 = countbits((WaveGetLaneIndex() >= 32u) ? 4294967295u : ((1u << (WaveGetLaneIndex() & 31u)) - 1u));
                            precise float _26294 = _26283 * (-5.0f);
                            precise float _26295 = _26294 + 8.5f;
                            precise float _26303 = _26286 + _26295;
                            bool _26304 = int(_26281) > int(0u);
                            precise float _26305 = ((((981668463u | _26223) & 2147483647u) == 0u) ? asfloat(981668463u & _26223) : max(0.001000000047497451305389404296875f, _26222)) + _26303;
                            bool _26306 = _23508 && _26304;
                            bool _26310 = _201 ? (_23437 ? false : _26306) : (_23437 ? false : (_23496 && _26306));
                            uint4 _26311 = WaveActiveBallot(_26310);
                            uint _26312 = _26311.x;
                            bool _26313 = !_26304;
                            uint _29609;
                            uint _29610;
                            uint _29611;
                            uint _29612;
                            uint _29613;
                            uint _29614;
                            bool _32970;
                            bool _34020;
                            if (_201 ? _26313 : (_23496 ? _26313 : true))
                            {
                                _29609 = _23419;
                                _29610 = _23421;
                                _29611 = 1166016512u;
                                _29612 = 0u;
                                _29613 = 0u;
                                _29614 = 0u;
                                _34020 = _34017;
                                _32970 = true;
                            }
                            else
                            {
                                // site 3 (console E 0xbc58, X 0xcb40): the walk is a host ray query of scene0; the root load before
                                // it (header +48) is the constant 1. The header comment says what each value is.
                                {
                                    float3 rq_origin = float3(asfloat(_26203), asfloat(_26204), asfloat(_26205));
                                    float3 rq_direction = float3(_24382, _24385, _24391);
                                    float rq_tmin = max(_26305, 0.0f);
                                    float rq_tmax = asfloat(1166016512u);
                                    bool rq_hit = false;
                                    float rq_t = 0.0f;
                                    float2 rq_bary = 0.0f.xx;
                                    bool rq_front = false;
                                    uint rq_count = 0u;
                                    if ((rq_tmin < rq_tmax) && !isnan(_26305) && !any(isnan(rq_origin)) && !any(isnan(rq_direction)))
                                    {
                                        RayQuery<RAY_FLAG_ACCEPT_FIRST_HIT_AND_END_SEARCH | RAY_FLAG_SKIP_PROCEDURAL_PRIMITIVES> rq;
                                        RayDesc rq_ray = { rq_origin, rq_tmin, rq_direction, rq_tmax };
                                        rq.TraceRayInline(scene0, _26284, 0xA0u, rq_ray);
                                        while (rq.Proceed())
                                        {
                                            // the walk's stop (console 0xca6c): the lane leaves where 65535u > its count of passes fails
                                            if (!(65535u > rq_count))
                                            {
                                                rq.Abort();
                                                break;
                                            }
                                            rq_count = rq_count + 1u;
                                            // a non-opaque candidate: the body decides; its commit ends the walk (accept-first)
                                            if ((rq.CandidateType() == CANDIDATE_NON_OPAQUE_TRIANGLE) && site3_commits(rq.CandidateTriangleRayT(),
                                                rq.CandidateInstanceID(), rq.CandidateInstanceContributionToHitGroupIndex(), rq.CandidateGeometryIndex(), _205, _24385, _26204, _24391, _26205, _24382, _26203, _64))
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
                                    _29609 = rq_hit ? asuint(rq_bary.y) : _23419; // v13 BaryJ
                                    _29610 = rq_hit ? asuint(rq_bary.x) : _23421; // v17 BaryI
                                    _29611 = rq_hit ? asuint(rq_t) : 1166016512u; // v24 CommittedTOrEntry
                                    _29612 = rq_hit ? 1u : 0u; // v25 Hit
                                    _29613 = rq_count; // v26 count
                                    _29614 = rq_hit ? 1u : 0u; // v27 Instance
                                    _34020 = _34017; // as at a walk left normally
                                    _32970 = true; // as at a walk left normally
                                }
                            }
                            uint _33072;
                            uint _33074;
                            uint _33076;
                            bool _34044;
                            if (_32970)
                            {
                                bool _29618 = 0u != _29612;
                                uint _29619 = _29618 ? ((4u > (4u & _29612)) ? 1u : 2u) : 0u;
                                bool _29620 = 65534u < _29613;
                                bool _29621 = 0u != _29619;
                                uint _29893;
                                uint _29894;
                                uint _29895;
                                uint _29896;
                                uint _29897;
                                uint _29898;
                                uint _29899;
                                uint _29900;
                                if (_29620 ? false : (!_29621))
                                {
                                    _29893 = _29619;
                                    _29894 = 0u;
                                    _29895 = 0u;
                                    _29896 = 0u;
                                    _29897 = 0u;
                                    _29898 = _29614;
                                    _29899 = 0u;
                                    _29900 = 3296329728u;
                                }
                                else
                                {
                                    uint64_t _29628 = uint64_t(_29614 >> 3u) << 6ull;
                                    uint _29629 = uint(_29628);
                                    uint _29632 = _29629 + (_206 & 4294967040u);
                                    bool _29633 = _29632 < _29629;
                                    bool _29639 = 0u != _29614;
                                    uint _29640 = 52u | _29632;
                                    uint _29643 = ((((_26206 & 255u) + uint(_29628 >> 32ull)) + uint(_29620 ? _29633 : (_29621 && _29633))) & 255u) << 16u;
                                    uint _29645 = min(((_29640 >> 16u) | _29643), 2097151u);
                                    uint _29648 = min((_29645 << 3u), 2147483584u) >> 2u;
                                    float2 _29655 = asfloat(uint2(0u, 0u));
                                    uint _29658 = asuint(_29655.x);
                                    uint _29668 = min((_211 + _29658), NULL_SLOT);
                                    uint _29675 = rt_contribution;
                                    bool _29680 = _29639 ? (!_29618) : true;
                                    bool _29682 = _29620 ? _29680 : (_29621 ? _29680 : true);
                                    uint _29778;
                                    uint _29779;
                                    if (_29682)
                                    {
                                        _29778 = 0u;
                                        _29779 = _29614;
                                    }
                                    else
                                    {
                                        uint _29683 = 60u | _29632;
                                        uint _29687 = min(((_29683 >> 16u) | _29643), 2097151u);
                                        uint _29690 = min((_29687 << 3u), 2147483584u) >> 2u;
                                        float2 _29697 = asfloat(uint2(0u, 0u));
                                        uint _29700 = asuint(_29697.x);
                                        uint _29710 = min((_211 + _29700), NULL_SLOT);
                                        uint _29717 = 0u;
                                        uint64_t _29721 = uint64_t(_29612 >> 3u) << 6ull;
                                        uint64_t _29726 = uint64_t(asuint(asfloat(_29717))) << 8ull;
                                        uint _29727 = uint(_29726);
                                        uint _29730 = _29727 + uint(_29721);
                                        bool _29733 = _29639 && (_29618 && (_29730 < _29727));
                                        uint _29738 = (uint(_29726 >> 32ull) + uint(_29721 >> 32ull)) + uint(_29620 ? _29733 : (_29621 && _29733));
                                        uint _29739 = 48u | _29730;
                                        uint _29744 = min(((_29739 >> 16u) | ((_29738 & 255u) << 16u)), 2097151u);
                                        uint _29747 = min((_29744 << 3u), 2147483584u) >> 2u;
                                        float2 _29754 = asfloat(uint2(0u, 0u));
                                        uint _29757 = asuint(_29754.x);
                                        uint _29767 = min((_211 + _29757), NULL_SLOT);
                                        _29778 = asuint(asfloat((rt_geometry << 8u))) >> 8u;
                                        _29779 = _29738;
                                    }
                                    uint _29780 = _29778 + (16383u & asuint(asfloat(_29675)));
                                    uint _33079;
                                    uint _33080;
                                    uint _33081;
                                    uint _33082;
                                    uint _33083;
                                    uint _33084;
                                    uint _33086;
                                    if (_29682)
                                    {
                                        _33079 = _29632;
                                        _33080 = _29609;
                                        _33081 = _29610;
                                        _33082 = _29780;
                                        _33083 = 4294967295u;
                                        _33084 = _29779;
                                        _33086 = _29611;
                                    }
                                    else
                                    {
                                        uint _29781 = 60u | _29632;
                                        uint _29782 = 7u & _29612;
                                        uint _29785 = min(((_29781 >> 16u) | _29643), 2097151u);
                                        uint _29788 = min((_29785 << 3u), 2147483584u) >> 2u;
                                        float2 _29795 = asfloat(uint2(0u, 0u));
                                        uint _29798 = asuint(_29795.x);
                                        uint _29808 = min((_211 + _29798), NULL_SLOT);
                                        uint _29815 = 0u;
                                        uint64_t _29823 = uint64_t(_29612 >> 3u) << 6ull;
                                        bool _29828 = _29639 && (_29618 && (2u > _29782));
                                        uint _29831 = (_29620 ? _29828 : (_29621 && _29828)) ? ((_29782 << 2u) + 52u) : 52u;
                                        uint _29832 = _29831 + uint(_29823);
                                        bool _29835 = _29639 && (_29618 && (_29832 < _29831));
                                        uint64_t _29841 = uint64_t(asuint(asfloat(_29815))) << 8ull;
                                        uint _29845 = _29832 + uint(_29841);
                                        bool _29848 = _29639 && (_29618 && (_29845 < _29832));
                                        uint _29858 = min(((_29845 >> 16u) | (((((uint(_29823 >> 32ull) + uint(_29620 ? _29835 : (_29621 && _29835))) + uint(_29841 >> 32ull)) + uint(_29620 ? _29848 : (_29621 && _29848))) & 255u) << 16u)), 2097151u);
                                        uint _29861 = min((_29858 << 3u), 2147483584u) >> 2u;
                                        float2 _29868 = asfloat(uint2(0u, 0u));
                                        uint _29871 = asuint(_29868.x);
                                        uint _29881 = min((_211 + _29871), NULL_SLOT);
                                        _33079 = _29845;
                                        _33080 = _29609;
                                        _33081 = _29610;
                                        _33082 = _29780;
                                        _33083 = asuint(asfloat(rt_primitive));
                                        _33084 = _29779;
                                        _33086 = _29611;
                                    }
                                    _29893 = _33079;
                                    _29894 = _33080;
                                    _29895 = _33081;
                                    _29896 = _33082;
                                    _29897 = _33083;
                                    _29898 = _33084;
                                    _29899 = 4294967295u;
                                    _29900 = _33086;
                                }
                                uint _33071;
                                uint _33073;
                                uint _33075;
                                if (4294967295u == _29899)
                                {
                                    uint _29905 = min((((_205 + 256u) >> 5u) << 2u), 2147483584u);
                                    uint _29910 = asuint(asfloat(table_lists.Load<uint>((_29905 >> 2u) * 4 + 0)));
                                    uint _29911 = min(_29910, NULL_SLOT);
                                    uint _29920 = asuint(asfloat(view_shifts.Load<uint>((min((min(_29910, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                                    uint _29925 = asuint(asfloat(table_lists.Load<uint>((_16558 >> 2u) * 4 + 0)));
                                    uint _29926 = min(_29925, NULL_SLOT);
                                    uint _29935 = asuint(asfloat(view_shifts.Load<uint>((min((min(_29925, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                                    uint _29936 = _29896 * 116u;
                                    uint _29937 = _29936 + 8u;
                                    uint _29938 = _29937 + _29920;
                                    uint _29947 = _29936 + _29920;
                                    uint _29956 = 1808u + _29935;
                                    uint _30551;
                                    if (asuint(asfloat(heap_ByteAddressBuffer(_29926).Load<uint>((min(((_29956 < _29935) ? 1808u : _29956), 2147483584u) >> 2u) * 4 + 0))) == asuint(asfloat(heap_ByteAddressBuffer(_29911).Load<uint>((min(((_29938 < _29920) ? _29937 : _29938), 2147483584u) >> 2u) * 4 + 0))))
                                    {
                                        uint _29970 = asuint(asfloat(table_lists.Load<uint>((_29905 >> 2u) * 4 + 0)));
                                        uint _29971 = min(_29970, NULL_SLOT);
                                        uint _29980 = asuint(asfloat(view_shifts.Load<uint>((min((min(_29970, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                                        uint _29981 = _29936 + 4u;
                                        uint _29982 = _29981 + _29980;
                                        uint _33078;
                                        if (0u == (8u & asuint(asfloat(heap_ByteAddressBuffer(_29971).Load<uint>((min(((_29982 < _29980) ? _29981 : _29982), 2147483584u) >> 2u) * 4 + 0)))))
                                        {
                                            uint _29997 = asuint(asfloat(table_lists.Load<uint>((_29905 >> 2u) * 4 + 0)));
                                            uint _29998 = min(_29997, NULL_SLOT);
                                            uint _30007 = asuint(asfloat(view_shifts.Load<uint>((min((min(_29997, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                                            uint _30008 = _29936 + 20u;
                                            uint _30009 = _30008 + _30007;
                                            uint _30017 = asuint(asfloat(heap_ByteAddressBuffer(_29998).Load<uint>((min(((_30009 < _30007) ? _30008 : _30009), 2147483584u) >> 2u) * 4 + 0)));
                                            bool _30018 = 0u == _30017;
                                            uint _30108;
                                            uint _30109;
                                            uint _30110;
                                            uint _30111;
                                            uint _30112;
                                            uint _30113;
                                            if (_30018)
                                            {
                                                uint _30023 = asuint(asfloat(table_lists.Load<uint>((_29905 >> 2u) * 4 + 0)));
                                                uint _30024 = min(_30023, NULL_SLOT);
                                                uint _30033 = asuint(asfloat(view_shifts.Load<uint>((min((min(_30023, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                                                uint _30034 = _29936 + 88u;
                                                uint _30035 = _30034 + _30033;
                                                uint _30043 = asuint(asfloat(heap_ByteAddressBuffer(_30024).Load<uint>((min(((_30035 < _30033) ? _30034 : _30035), 2147483584u) >> 2u) * 4 + 0)));
                                                uint _30046 = _30043 >> 9u;
                                                uint _30047 = _30043 >> 18u;
                                                float _30050 = float(510u & _30043);
                                                uint _30056 = 1u & _30047;
                                                float _30057 = float(510u & _30046);
                                                float _30060 = exp2(float(int((_30043 >> 27u) - 24u)));
                                                float _30061 = asfloat((1u == (1u & _30043)) ? 3212836864u : 1065353216u);
                                                precise float _30062 = _30061 * _30050;
                                                float _30066 = ((_30061 == 0.0f) || (_30050 == 0.0f)) ? 0.0f : _30062;
                                                float _30069 = float(510u & _30047);
                                                float _30071 = asfloat((1u == (1u & _30046)) ? 3212836864u : 1065353216u);
                                                precise float _30072 = _30071 * _30057;
                                                float _30076 = ((_30071 == 0.0f) || (_30057 == 0.0f)) ? 0.0f : _30072;
                                                precise float _30077 = _30066 * _30060;
                                                bool _30079 = _30060 == 0.0f;
                                                float _30081 = ((_30066 == 0.0f) || _30079) ? 0.0f : _30077;
                                                precise float _30083 = _30076 * _30060;
                                                float _30086 = ((_30076 == 0.0f) || _30079) ? 0.0f : _30083;
                                                precise float _30087 = _30081 * _30081;
                                                float _30090 = asfloat((1u == _30056) ? 3212836864u : 1065353216u);
                                                precise float _30091 = _30090 * _30069;
                                                float _30095 = ((_30090 == 0.0f) || (_30069 == 0.0f)) ? 0.0f : _30091;
                                                precise float _30098 = _30095 * _30060;
                                                float _30101 = ((_30095 == 0.0f) || _30079) ? 0.0f : _30098;
                                                float _30103 = mad(_30101, _30101, mad(_30086, _30086, (_30081 == 0.0f) ? 0.0f : _30087));
                                                _30108 = asuint(_30103);
                                                _30109 = asuint(_30101);
                                                _30110 = asuint(clamp(sqrt(_30103), 0.0f, 1.0f));
                                                _30111 = _30056;
                                                _30112 = asuint(_30069);
                                                _30113 = asuint(_30095);
                                            }
                                            else
                                            {
                                                _30108 = _29894;
                                                _30109 = _29895;
                                                _30110 = 1065353216u;
                                                _30111 = _30017;
                                                _30112 = _29896;
                                                _30113 = _29898;
                                            }
                                            uint _33077;
                                            if (_30018)
                                            {
                                                _33077 = _30110;
                                            }
                                            else
                                            {
                                                uint _30118 = asuint(asfloat(table_lists.Load<uint>((_29905 >> 2u) * 4 + 0)));
                                                uint _30119 = min(_30118, NULL_SLOT);
                                                uint _30128 = asuint(asfloat(view_shifts.Load<uint>((min((min(_30118, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                                                float _30129 = asfloat(_30109);
                                                precise float _30130 = 1.0f - _30129;
                                                float _30131 = asfloat(_30108);
                                                precise float _30132 = _30130 - _30131;
                                                uint _30133 = _30112 * 116u;
                                                uint _30134 = _30133 + 12u;
                                                uint _30135 = _30134 + _30128;
                                                uint _30144 = _30133 + 24u;
                                                uint _30145 = _30144 + _30128;
                                                uint _30153 = asuint(asfloat(heap_ByteAddressBuffer(_30119).Load<uint>((min(((_30145 < _30128) ? _30144 : _30145), 2147483584u) >> 2u) * 4 + 0)));
                                                uint _30154 = asuint(asfloat(heap_ByteAddressBuffer(_30119).Load<uint>((min(((_30135 < _30128) ? _30134 : _30135), 2147483584u) >> 2u) * 4 + 0))) << 5u;
                                                bool _30155 = int(0u) > int(_30153);
                                                uint _30304;
                                                uint _30305;
                                                uint _30306;
                                                uint _30307;
                                                if (_30155)
                                                {
                                                    uint _30157 = min((_30154 >> 5u), TITLE_LIMIT);
                                                    uint _30158 = min(_30157, NULL_SLOT);
                                                    uint _30162 = min((min(_30157, 2097151u) << 2u), 2147483584u);
                                                    uint _30169 = min(asuint(asfloat(view_shifts.Load<uint>((_30162 >> 2u) * 4 + 0))), 2147483584u) >> 2u;
                                                    float2 _30176 = asfloat(uint2(heap_ByteAddressBuffer(NonUniformResourceIndex(_30158)).Load<uint>(_30169 * 4 + 0), heap_ByteAddressBuffer(NonUniformResourceIndex(_30158)).Load<uint>((_30169 + 1u) * 4 + 0)));
                                                    uint _30183 = ((asuint(_30176.x) << 4u) & 2097136u) | 12u;
                                                    uint _30185 = (_29897 << 2u) + _30183;
                                                    uint _30190 = asuint(asfloat(view_shifts.Load<uint>((_30162 >> 2u) * 4 + 0)));
                                                    uint _30191 = _30185 + _30190;
                                                    uint _30199 = asuint(asfloat(heap_ByteAddressBuffer(NonUniformResourceIndex(_30158)).Load<uint>((min(((_30191 < _30190) ? _30185 : _30191), 2147483584u) >> 2u) * 4 + 0)));
                                                    uint _30206 = asuint(asfloat(view_shifts.Load<uint>((_30162 >> 2u) * 4 + 0)));
                                                    uint _30207 = 12u + (32752u & (_30199 >> 17u));
                                                    uint _30208 = _30207 + _30206;
                                                    uint _30212 = min(((_30208 < _30206) ? _30207 : _30208), 2147483584u) >> 2u;
                                                    float2 _30219 = asfloat(uint2(heap_ByteAddressBuffer(NonUniformResourceIndex(_30158)).Load<uint>(_30212 * 4 + 0), heap_ByteAddressBuffer(NonUniformResourceIndex(_30158)).Load<uint>((_30212 + 1u) * 4 + 0)));
                                                    uint _30232 = (_30183 + (asuint(_30176.y) << 2u)) + ((((asuint(_30219.x) << 2u) & 65536u) | (65535u & asuint(_30219.y))) << 1u);
                                                    uint _30234 = _30232 + (254u & (_30199 << 1u));
                                                    uint _30235 = 2147483644u & _30234;
                                                    uint _30240 = asuint(asfloat(view_shifts.Load<uint>((_30162 >> 2u) * 4 + 0)));
                                                    uint _30241 = _30235 + _30240;
                                                    uint _30249 = asuint(asfloat(heap_ByteAddressBuffer(NonUniformResourceIndex(_30158)).Load<uint>((min(((_30241 < _30240) ? _30235 : _30241), 2147483584u) >> 2u) * 4 + 0)));
                                                    uint _30256 = _30232 + (254u & (_30199 >> 6u));
                                                    uint _30259 = 2147483644u & _30256;
                                                    uint _30264 = asuint(asfloat(view_shifts.Load<uint>((_30162 >> 2u) * 4 + 0)));
                                                    uint _30265 = _30259 + _30264;
                                                    uint _30273 = asuint(asfloat(heap_ByteAddressBuffer(NonUniformResourceIndex(_30158)).Load<uint>((min(((_30265 < _30264) ? _30259 : _30265), 2147483584u) >> 2u) * 4 + 0)));
                                                    uint _30280 = _30232 + (254u & (_30199 >> 13u));
                                                    uint _30282 = 2147483644u & _30280;
                                                    uint _30288 = asuint(asfloat(view_shifts.Load<uint>((_30162 >> 2u) * 4 + 0)));
                                                    uint _30289 = _30282 + _30288;
                                                    uint _30297 = asuint(asfloat(heap_ByteAddressBuffer(NonUniformResourceIndex(_30158)).Load<uint>((min(((_30289 < _30288) ? _30282 : _30289), 2147483584u) >> 2u) * 4 + 0)));
                                                    uint _30301 = 1u & (_30280 >> 1u);
                                                    _30304 = _30301;
                                                    _30305 = (1u == (1u & (_30234 >> 1u))) ? (_30249 >> 16u) : (65535u & _30249);
                                                    _30306 = (1u == _30301) ? (_30297 >> 16u) : (65535u & _30297);
                                                    _30307 = (1u == (1u & (_30256 >> 1u))) ? (_30273 >> 16u) : (65535u & _30273);
                                                }
                                                else
                                                {
                                                    _30304 = _30154;
                                                    _30305 = _30153;
                                                    _30306 = _29897;
                                                    _30307 = _30113;
                                                }
                                                uint _30331;
                                                uint _30332;
                                                uint _30333;
                                                if (_30155)
                                                {
                                                    _30331 = _30305;
                                                    _30332 = _30306;
                                                    _30333 = _30307;
                                                }
                                                else
                                                {
                                                    uint _30311 = (2147483647u & _30305) + ((_30306 << 1u) + _30306);
                                                    uint _30314 = min(min((_30304 >> 5u), TITLE_LIMIT), NULL_SLOT);
                                                    _30331 = asuint(heap_Buffer_float4(NonUniformResourceIndex(_30314)).Load(min(_30311, 134217727u)).x);
                                                    _30332 = asuint(heap_Buffer_float4(NonUniformResourceIndex(_30314)).Load(min((2u + _30311), 134217727u)).x);
                                                    _30333 = asuint(heap_Buffer_float4(NonUniformResourceIndex(_30314)).Load(min((1u + _30311), 134217727u)).x);
                                                }
                                                uint _30338 = asuint(asfloat(table_lists.Load<uint>((_29905 >> 2u) * 4 + 0)));
                                                uint _30339 = min(_30338, NULL_SLOT);
                                                uint _30348 = asuint(asfloat(view_shifts.Load<uint>((min((min(_30338, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                                                uint _30350 = _30133 + 28u;
                                                uint _30351 = _30350 + _30348;
                                                uint _30355 = min(((_30351 < _30348) ? _30350 : _30351), 2147483584u) >> 2u;
                                                float2 _30362 = asfloat(uint2(heap_ByteAddressBuffer(_30339).Load<uint>(_30355 * 4 + 0), heap_ByteAddressBuffer(_30339).Load<uint>((_30355 + 1u) * 4 + 0)));
                                                uint _30364 = asuint(_30362.x);
                                                uint _30366 = asuint(_30362.y);
                                                uint _30372 = min(min(((_30111 << 5u) >> 5u), TITLE_LIMIT), NULL_SLOT);
                                                uint _30378 = asuint(heap_Buffer_float4(NonUniformResourceIndex(_30372)).Load(min((1u + ((_30331 + _30364) * _30366)), 134217727u)).x);
                                                uint _30381 = _30378 >> 9u;
                                                uint _30382 = _30378 >> 18u;
                                                float _30392 = float(510u & _30378);
                                                float _30394 = exp2(float(int((_30378 >> 27u) - 24u)));
                                                float _30396 = float(510u & _30381);
                                                float _30397 = float(510u & _30382);
                                                precise float _30401 = _30394 * _30132;
                                                float _30405 = ((_30394 == 0.0f) || (_30132 == 0.0f)) ? 0.0f : _30401;
                                                precise float _30407 = _30405 * _30392;
                                                bool _30408 = _30405 == 0.0f;
                                                float _30411 = (_30408 || (_30392 == 0.0f)) ? 0.0f : _30407;
                                                precise float _30412 = _30405 * _30396;
                                                float _30415 = (_30408 || (_30396 == 0.0f)) ? 0.0f : _30412;
                                                precise float _30416 = _30405 * _30397;
                                                float _30419 = (_30408 || (_30397 == 0.0f)) ? 0.0f : _30416;
                                                float _30420 = asfloat((1u == (1u & _30378)) ? 3212836864u : 1065353216u);
                                                precise float _30421 = _30411 * _30420;
                                                float _30426 = asfloat((1u == (1u & _30381)) ? 3212836864u : 1065353216u);
                                                precise float _30427 = _30415 * _30426;
                                                float _30432 = asfloat((1u == (1u & _30382)) ? 3212836864u : 1065353216u);
                                                precise float _30433 = _30419 * _30432;
                                                uint _30442 = asuint(heap_Buffer_float4(NonUniformResourceIndex(_30372)).Load(min((1u + ((_30333 + _30364) * _30366)), 134217727u)).x);
                                                uint _30445 = _30442 >> 18u;
                                                uint _30446 = _30442 >> 9u;
                                                float _30458 = exp2(float(int((_30442 >> 27u) - 24u)));
                                                float _30460 = float(510u & _30442);
                                                float _30461 = float(510u & _30446);
                                                float _30462 = float(510u & _30445);
                                                precise float _30466 = _30458 * _30129;
                                                float _30470 = ((_30458 == 0.0f) || (_30129 == 0.0f)) ? 0.0f : _30466;
                                                precise float _30472 = _30470 * _30460;
                                                bool _30473 = _30470 == 0.0f;
                                                precise float _30477 = _30470 * _30461;
                                                precise float _30481 = _30470 * _30462;
                                                uint _30494 = asuint(heap_Buffer_float4(NonUniformResourceIndex(_30372)).Load(min((1u + ((_30332 + _30364) * _30366)), 134217727u)).x);
                                                uint _30497 = _30494 >> 9u;
                                                uint _30498 = _30494 >> 18u;
                                                float _30501 = float(510u & _30494);
                                                float _30507 = float(510u & _30497);
                                                float _30510 = exp2(float(int((_30494 >> 27u) - 24u)));
                                                precise float _30514 = _30510 * _30131;
                                                float _30518 = ((_30510 == 0.0f) || (_30131 == 0.0f)) ? 0.0f : _30514;
                                                float _30519 = float(510u & _30498);
                                                precise float _30520 = _30518 * _30501;
                                                bool _30521 = _30518 == 0.0f;
                                                precise float _30525 = _30518 * _30507;
                                                precise float _30529 = _30518 * _30519;
                                                precise float _30538 = 20.0f * mad((_30521 || (_30501 == 0.0f)) ? 0.0f : _30520, asfloat((1u == (1u & _30494)) ? 3212836864u : 1065353216u), mad((_30473 || (_30460 == 0.0f)) ? 0.0f : _30472, asfloat((1u == (1u & _30442)) ? 3212836864u : 1065353216u), ((_30411 == 0.0f) || (_30420 == 0.0f)) ? 0.0f : _30421));
                                                precise float _30541 = 20.0f * mad((_30521 || (_30507 == 0.0f)) ? 0.0f : _30525, asfloat((1u == (1u & _30497)) ? 3212836864u : 1065353216u), mad((_30473 || (_30461 == 0.0f)) ? 0.0f : _30477, asfloat((1u == (1u & _30446)) ? 3212836864u : 1065353216u), ((_30415 == 0.0f) || (_30426 == 0.0f)) ? 0.0f : _30427));
                                                precise float _30542 = _30538 * _30538;
                                                precise float _30545 = 20.0f * mad((_30521 || (_30519 == 0.0f)) ? 0.0f : _30529, asfloat((1u == (1u & _30498)) ? 3212836864u : 1065353216u), mad((_30473 || (_30462 == 0.0f)) ? 0.0f : _30481, asfloat((1u == (1u & _30445)) ? 3212836864u : 1065353216u), ((_30419 == 0.0f) || (_30432 == 0.0f)) ? 0.0f : _30433));
                                                _33077 = asuint(clamp(sqrt(mad(_30545, _30545, mad(_30541, _30541, (_30538 == 0.0f) ? 0.0f : _30542))), 0.0f, 1.0f));
                                            }
                                            _33078 = _33077;
                                        }
                                        else
                                        {
                                            _33078 = 1065353216u;
                                        }
                                        _30551 = _33078;
                                    }
                                    else
                                    {
                                        _30551 = 0u;
                                    }
                                    _33071 = _29893;
                                    _33073 = (3u != (23u & asuint(asfloat(heap_ByteAddressBuffer(_29911).Load<uint>((min(((_29947 < _29920) ? _29936 : _29947), 2147483584u) >> 2u) * 4 + 0))))) ? _30551 : 0u;
                                    _33075 = _29900;
                                }
                                else
                                {
                                    _33071 = _29893;
                                    _33073 = 0u;
                                    _33075 = _29900;
                                }
                                _33072 = _33071;
                                _33074 = _33073;
                                _33076 = _33075;
                                _34044 = true;
                            }
                            else
                            {
                                _33072 = _920;
                                _33074 = _920;
                                _33076 = _920;
                                _34044 = false;
                            }
                            _30556 = _33072;
                            _30557 = _33074;
                            _30558 = _33076;
                            _34021 = _34020;
                            _32968 = _34044;
                        }
                        else
                        {
                            _30556 = _25798;
                            _30557 = 0u;
                            _30558 = 0u;
                            _34021 = _34017;
                            _32968 = true;
                        }
                        uint _33070;
                        bool _34042;
                        if (_32968)
                        {
                            bool _30559 = !_23496;
                            float _30560 = asfloat(_30558);
                            precise float _30561 = _23452 * _30560;
                            uint _30567 = _30559 ? asuint(((_23452 == 0.0f) || (_30560 == 0.0f)) ? 0.0f : _30561) : _30556;
                            _33070 = _30559 ? uint(_23496 ? false : (uint(countbits(WaveActiveBallot(_23496 ? false : (asfloat(_30557) > asfloat(_30559 ? asuint((((1028443341u | _30567) & 2147483647u) == 0u) ? asfloat(1028443341u & _30567) : max(0.0500000007450580596923828125f, asfloat(_30567))) : _30556))).x) != 0u) != 0u)) : _23498;
                            _34042 = true;
                        }
                        else
                        {
                            _33070 = _920;
                            _34042 = false;
                        }
                        _30591 = _33070;
                        _34022 = _34021;
                        _32966 = _34042;
                    }
                    if (_32966)
                    {
                        uint _30604 = asuint(asfloat(table_lists.Load<uint>((_107 >> 2u) * 4 + 0)));
                        uint _30605 = min(_30604, NULL_SLOT);
                        uint _30614 = asuint(asfloat(view_shifts.Load<uint>((min((min(_30604, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                        float4 _30615 = heap_Texture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((_16522 >> 2u) * 4 + 0))), NULL_SLOT)).Load(int3(uint2(_99, _143), 0u));
                        float _30617 = _30615.y;
                        float _30618 = _30615.z;
                        float _30619 = _30615.w;
                        uint _30620 = 28u + _30614;
                        uint _30624 = min(((_30620 < _30614) ? 28u : _30620), 2147483584u) >> 2u;
                        float3 _30634 = asfloat(uint3(heap_ByteAddressBuffer(_30605).Load<uint>(_30624 * 4 + 0), heap_ByteAddressBuffer(_30605).Load<uint>((_30624 + 1u) * 4 + 0), heap_ByteAddressBuffer(_30605).Load<uint>((_30624 + 2u) * 4 + 0)));
                        float _30635 = _30634.x;
                        float _30636 = _30634.y;
                        float _30637 = _30634.z;
                        uint _30638 = 16u + _30614;
                        uint _30642 = min(((_30638 < _30614) ? 16u : _30638), 2147483584u) >> 2u;
                        float3 _30652 = asfloat(uint3(heap_ByteAddressBuffer(_30605).Load<uint>(_30642 * 4 + 0), heap_ByteAddressBuffer(_30605).Load<uint>((_30642 + 1u) * 4 + 0), heap_ByteAddressBuffer(_30605).Load<uint>((_30642 + 2u) * 4 + 0)));
                        float _30653 = _30652.x;
                        float _30654 = _30652.y;
                        float _30655 = _30652.z;
                        uint _30664 = 40u + _30614;
                        uint _30668 = min(((_30664 < _30614) ? 40u : _30664), 2147483584u) >> 2u;
                        float3 _30678 = asfloat(uint3(heap_ByteAddressBuffer(_30605).Load<uint>(_30668 * 4 + 0), heap_ByteAddressBuffer(_30605).Load<uint>((_30668 + 1u) * 4 + 0), heap_ByteAddressBuffer(_30605).Load<uint>((_30668 + 2u) * 4 + 0)));
                        float _30679 = _30678.x;
                        float _30680 = _30678.y;
                        float _30681 = _30678.z;
                        precise float _30686 = 255.0f * _30617;
                        precise float _30689 = 255.0f * _30618;
                        precise float _30692 = 255.0f * _30619;
                        uint _30701 = (uint((_30618 == 0.0f) ? 0.0f : _30689) << 8u) | uint((_30617 == 0.0f) ? 0.0f : _30686);
                        float _30709 = mad(0.0004884005174972116947174072265625f, float(4095u & _30701), -1.0f);
                        float _30710 = mad(0.0004884005174972116947174072265625f, float((((uint((_30619 == 0.0f) ? 0.0f : _30692) << 16u) | _30701) >> 12u) & 4095u), -1.0f);
                        precise float _30712 = 1.0f - abs(_30709);
                        precise float _30715 = _30712 - abs(_30710);
                        precise float _30716 = (-0.0f) - _30715;
                        float _30722 = clamp(((asuint(_30716) & 2147483647u) == 0u) ? _30716 : max(_30716, _30716), 0.0f, 1.0f);
                        precise float _30723 = (-0.0f) - _30722;
                        precise float _30726 = ((0.0f <= _30710) ? _30723 : _30722) + _30710;
                        precise float _30730 = ((0.0f <= _30709) ? _30723 : _30722) + _30709;
                        precise float _30731 = _30726 * _30726;
                        bool _30732 = _30726 == 0.0f;
                        float _30734 = mad(_16549, _30635, mad(_16547, _30636, _30637));
                        float _30738 = rsqrt(mad(_30715, _30715, mad(_30730, _30730, _30732 ? 0.0f : _30731)));
                        precise float _30739 = _30726 * _30738;
                        bool _30740 = _30738 == 0.0f;
                        float _30742 = (_30732 || _30740) ? 0.0f : _30739;
                        precise float _30743 = _30730 * _30738;
                        precise float _30747 = _30738 * _30715;
                        precise float _30751 = _30734 * _30742;
                        precise float _30760 = 1.0f - abs(mad(mad(_16549, _30679, mad(_16547, _30680, _30681)), (_30740 || (_30715 == 0.0f)) ? 0.0f : _30747, mad(mad(_16549, _30653, mad(_16547, _30654, _30655)), ((_30730 == 0.0f) || _30740) ? 0.0f : _30743, ((_30734 == 0.0f) || (_30742 == 0.0f)) ? 0.0f : _30751)));
                        uint _30761 = asuint(_30760);
                        bool _30762 = 3u != (7u & asuint(heap_Texture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((_270 >> 2u) * 4 + 0))), NULL_SLOT)).Load(int3(uint2(_99, _143), 0u)).y));
                        precise float _30763 = _30760 * _30760;
                        precise float _30773 = 0.5f * asfloat(_30762 ? asuint(mad(5.0f, asfloat(_30762 ? asuint((_30760 == 0.0f) ? 0.0f : _30763) : _30761), 1.0f)) : _30761);
                        uint _30775 = _30762 ? asuint(_30773) : 1084227584u;
                        precise float _30776 = 1.0f / _16158;
                        bool _30777 = 0.0f <= _23453;
                        precise float _30779 = _23454 * _30776;
                        uint4 _30784 = WaveActiveBallot(_30777);
                        uint _30786 = countbits(_30784.x);
                        uint _30803;
                        if (_30786 != 0u)
                        {
                            precise float _30790 = 1.0f / (((_23454 == 0.0f) || (_30776 == 0.0f)) ? 0.0f : _30779);
                            precise float _30792 = 1.0f / float(_30786 & 255u);
                            float _30795 = WaveActiveSum(asfloat(_30777 ? asuint(_30790) : 0u));
                            precise float _30796 = _30795 * _30792;
                            precise float _30801 = 1.0f / (((_30795 == 0.0f) || (_30792 == 0.0f)) ? 0.0f : _30796);
                            _30803 = asuint(_30801);
                        }
                        else
                        {
                            _30803 = 0u;
                        }
                        bool _30804 = 0u == _30591;
                        uint _30806 = (_16131 || _23427) ? 1065353216u : 1082130432u;
                        uint _31459;
                        uint _31460;
                        if (_30804)
                        {
                            uint _30838 = asuint(asfloat(table_lists.Load<uint>((min(((_97 >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                            uint _30839 = min(_30838, NULL_SLOT);
                            uint _30848 = asuint(asfloat(view_shifts.Load<uint>((min((min(_30838, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                            uint _30853 = asuint(asfloat(table_lists.Load<uint>((_107 >> 2u) * 4 + 0)));
                            uint _30854 = min(_30853, NULL_SLOT);
                            uint _30863 = asuint(asfloat(view_shifts.Load<uint>((min((min(_30853, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                            float4 _30864 = heap_Texture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((min((((_97 + 256u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0))), NULL_SLOT)).Load(int3(uint2(_99, _143), 0u));
                            uint _30868 = 272u + _30848;
                            uint _30876 = 276u + _30848;
                            uint _30884 = 280u + _30848;
                            uint _30892 = 68u + _30863;
                            float _30899 = asfloat(heap_ByteAddressBuffer(_30854).Load<uint>((min(((_30892 < _30863) ? 68u : _30892), 2147483584u) >> 2u) * 4 + 0));
                            uint _30900 = 72u + _30863;
                            float _30907 = asfloat(heap_ByteAddressBuffer(_30854).Load<uint>((min(((_30900 < _30863) ? 72u : _30900), 2147483584u) >> 2u) * 4 + 0));
                            uint _30908 = 76u + _30863;
                            float _30915 = asfloat(heap_ByteAddressBuffer(_30854).Load<uint>((min(((_30908 < _30863) ? 76u : _30908), 2147483584u) >> 2u) * 4 + 0));
                            uint _30916 = 80u + _30863;
                            float _30923 = asfloat(heap_ByteAddressBuffer(_30854).Load<uint>((min(((_30916 < _30863) ? 80u : _30916), 2147483584u) >> 2u) * 4 + 0));
                            precise float _30924 = 1.0f / _30899;
                            precise float _30925 = 1.0f / _30907;
                            precise float _30926 = _30864.x + _149;
                            precise float _30927 = _30864.y + _151;
                            precise float _30928 = _30915 * _30926;
                            bool _30929 = _30915 == 0.0f;
                            float _30932 = (_30929 || (_30926 == 0.0f)) ? 0.0f : _30928;
                            precise float _30933 = _30923 * _30927;
                            bool _30934 = _30923 == 0.0f;
                            float _30937 = (_30934 || (_30927 == 0.0f)) ? 0.0f : _30933;
                            float _30938 = mad(_30899, _30932, -0.5f);
                            float _30939 = mad(_30907, _30937, -0.5f);
                            float _30940 = mad(_30932, 2.0f, -1.0f);
                            float _30945 = frac(_30938);
                            float _30947 = (_30945 >= 1.0f) ? 0.999999940395355224609375f : _30945;
                            float _30948 = frac(_30939);
                            float _30950 = (_30948 >= 1.0f) ? 0.999999940395355224609375f : _30948;
                            bool _30952 = abs(mad(_30937, 2.0f, -1.0f)) < 1.0f;
                            precise float _30953 = 1.0f + floor(_30938);
                            precise float _30954 = 1.0f + floor(_30939);
                            bool _30956 = abs(_30940) < 1.0f;
                            precise float _30957 = _30953 * _30924;
                            bool _30958 = _30953 == 0.0f;
                            precise float _30962 = _30954 * _30925;
                            bool _30963 = _30954 == 0.0f;
                            bool _30964 = _30925 == 0.0f;
                            precise float _30967 = 1.0f - _30950;
                            precise float _30968 = 1.0f - _30947;
                            float4 _30972 = heap_Texture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((min((((_97 + 160u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0))), NULL_SLOT)).GatherRed(_61, float2((_30958 || (_30924 == 0.0f)) ? 0.0f : _30957, (_30963 || _30964) ? 0.0f : _30962));
                            uint _30974 = asuint(_30972.x);
                            uint _30976 = asuint(_30972.y);
                            uint _30978 = asuint(_30972.z);
                            uint _30980 = asuint(_30972.w);
                            precise float _30981 = _30950 * _30947;
                            bool _30982 = _30950 == 0.0f;
                            bool _30983 = _30947 == 0.0f;
                            float _30985 = (_30982 || _30983) ? 0.0f : _30981;
                            precise float _30986 = _30967 * _30947;
                            bool _30987 = _30967 == 0.0f;
                            float _30989 = (_30987 || _30983) ? 0.0f : _30986;
                            precise float _30990 = _30968 * _30950;
                            bool _30991 = _30968 == 0.0f;
                            float _30993 = (_30991 || _30982) ? 0.0f : _30990;
                            precise float _30994 = _30967 * _30968;
                            float _30996 = (_30987 || _30991) ? 0.0f : _30994;
                            float _30998 = float(_30980 & 255u);
                            float _31000 = float(_30978 & 255u);
                            float _31002 = float(_30974 & 255u);
                            float _31004 = float(_30976 & 255u);
                            uint _31006 = (_30980 >> 8u) & 15u;
                            uint _31008 = (_30978 >> 8u) & 15u;
                            uint _31010 = (_30974 >> 8u) & 15u;
                            uint _31012 = (_30976 >> 8u) & 15u;
                            precise float _31013 = 0.0039215688593685626983642578125f * _31000;
                            float _31015 = (_31000 == 0.0f) ? 0.0f : _31013;
                            precise float _31016 = 0.0039215688593685626983642578125f * _31004;
                            float _31018 = (_31004 == 0.0f) ? 0.0f : _31016;
                            precise float _31019 = 0.0039215688593685626983642578125f * _30998;
                            float _31021 = (_30998 == 0.0f) ? 0.0f : _31019;
                            precise float _31022 = 0.0039215688593685626983642578125f * _31002;
                            float _31024 = (_31002 == 0.0f) ? 0.0f : _31022;
                            precise float _31027 = _31015 * _31015;
                            float _31029 = (_31015 == 0.0f) ? 0.0f : _31027;
                            float _31031 = float(_31008 & 255u);
                            precise float _31032 = _31021 * _31021;
                            precise float _31035 = _31024 * _31024;
                            precise float _31042 = _31018 * _31018;
                            uint _33067;
                            uint _33069;
                            if (_30952 ? (!_30956) : true)
                            {
                                _33067 = 1065353216u;
                                _33069 = _23422;
                            }
                            else
                            {
                                precise float _31059 = _30915 * _30953;
                                precise float _31062 = _30923 * _30954;
                                precise float _31066 = 1.0f - mad(_30923, _30927, _30937);
                                uint _31072 = asuint(asfloat(table_lists.Load<uint>((_107 >> 2u) * 4 + 0)));
                                uint _31073 = min(_31072, NULL_SLOT);
                                uint _31082 = asuint(asfloat(view_shifts.Load<uint>((min((min(_31072, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                                precise float _31083 = _151 + _151;
                                precise float _31084 = _149 + _149;
                                precise float _31094 = (-0.0f) - _31083;
                                float _31095 = mad(_31094, _30923, 1.0f);
                                float _31096 = mad(_31084, _30915, -1.0f);
                                float4 _31099 = heap_Texture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((min((((_97 + 224u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0))), NULL_SLOT)).GatherRed(_61, float2((_30929 || _30958) ? 0.0f : _31059, (_30934 || _30963) ? 0.0f : _31062));
                                precise float _31108 = ((((1065353216u | _30775) & 2147483647u) == 0u) ? asfloat(1065353216u & _30775) : max(1.0f, asfloat(_30775))) * asfloat(_16131 ? 1077936128u : 1099956224u);
                                float _31109 = mad(_31096, _30653, mad(_31095, _30654, _30655));
                                float _31110 = mad(_31096, _30679, mad(_31095, _30680, _30681));
                                float _31111 = mad(_31096, _30635, mad(_31095, _30636, _30637));
                                uint _31116 = asuint(asfloat(table_lists.Load<uint>((_16137 >> 2u) * 4 + 0)));
                                bool _31118 = (_31116 >> 31u) != 0u;
                                uint _31121 = _31118 ? (_31116 << 4u) : 0u;
                                uint _31122 = min((_31118 ? HEAP_VIEW_SLOT : _31116), NULL_SLOT);
                                uint _31125 = min(_31121, 2147483584u) >> 2u;
                                float3 _31135 = asfloat(uint3(heap_ByteAddressBuffer(_31122).Load<uint>(_31125 * 4 + 0), heap_ByteAddressBuffer(_31122).Load<uint>((_31125 + 1u) * 4 + 0), heap_ByteAddressBuffer(_31122).Load<uint>((_31125 + 2u) * 4 + 0)));
                                uint _31141 = min((_31121 + 16u), 2147483584u) >> 2u;
                                float3 _31151 = asfloat(uint3(heap_ByteAddressBuffer(_31122).Load<uint>(_31141 * 4 + 0), heap_ByteAddressBuffer(_31122).Load<uint>((_31141 + 1u) * 4 + 0), heap_ByteAddressBuffer(_31122).Load<uint>((_31141 + 2u) * 4 + 0)));
                                uint _31157 = min((_31121 + 32u), 2147483584u) >> 2u;
                                float3 _31167 = asfloat(uint3(heap_ByteAddressBuffer(_31122).Load<uint>(_31157 * 4 + 0), heap_ByteAddressBuffer(_31122).Load<uint>((_31157 + 1u) * 4 + 0), heap_ByteAddressBuffer(_31122).Load<uint>((_31157 + 2u) * 4 + 0)));
                                uint _31173 = min((_31121 + 48u), 2147483584u) >> 2u;
                                float3 _31183 = asfloat(uint3(heap_ByteAddressBuffer(_31122).Load<uint>(_31173 * 4 + 0), heap_ByteAddressBuffer(_31122).Load<uint>((_31173 + 1u) * 4 + 0), heap_ByteAddressBuffer(_31122).Load<uint>((_31173 + 2u) * 4 + 0)));
                                float _31184 = _31183.x;
                                float _31185 = _31183.y;
                                float _31186 = _31183.z;
                                uint _31187 = 4u + _31082;
                                float _31194 = asfloat(heap_ByteAddressBuffer(_31073).Load<uint>((min(((_31187 < _31082) ? 4u : _31187), 2147483584u) >> 2u) * 4 + 0));
                                precise float _31200 = _16779 * _31194;
                                precise float _31205 = (((_16779 == 0.0f) || (_31194 == 0.0f)) ? 0.0f : _31200) * 2.0f;
                                float _31206 = mad(_31135.x, _30940, mad(_31135.y, _31066, _31135.z));
                                float _31207 = mad(_31151.x, _30940, mad(_31151.y, _31066, _31151.z));
                                float _31208 = mad(_31167.x, _30940, mad(_31167.y, _31066, _31167.z));
                                precise float _31209 = _31205 * _30925;
                                float _31212 = ((_31205 == 0.0f) || _30964) ? 0.0f : _31209;
                                precise float _31213 = _31108 * _31212;
                                float _31217 = ((_31108 == 0.0f) || (_31212 == 0.0f)) ? 0.0f : _31213;
                                float _31218 = abs(_31099.w);
                                precise float _31219 = _31206 * _31218;
                                bool _31220 = _31206 == 0.0f;
                                bool _31221 = _31218 == 0.0f;
                                float _31224 = abs(_31099.z);
                                precise float _31225 = _31207 * _31224;
                                bool _31226 = _31207 == 0.0f;
                                bool _31227 = _31224 == 0.0f;
                                precise float _31230 = _31207 * _31218;
                                precise float _31233 = _31208 * _31218;
                                bool _31234 = _31208 == 0.0f;
                                precise float _31237 = _31206 * _31224;
                                precise float _31240 = (-0.0f) - ((_31220 || _31221) ? 0.0f : _31219);
                                float _31242 = abs(_31099.x);
                                precise float _31243 = _31207 * _31242;
                                bool _31244 = _31242 == 0.0f;
                                float _31247 = abs(_31099.y);
                                precise float _31248 = _31207 * _31247;
                                bool _31249 = _31247 == 0.0f;
                                precise float _31252 = (-0.0f) - ((_31226 || _31227) ? 0.0f : _31225);
                                precise float _31254 = _31208 * _31242;
                                precise float _31257 = (-0.0f) - ((_31226 || _31221) ? 0.0f : _31230);
                                precise float _31259 = _31206 * _31242;
                                precise float _31262 = _31206 * _31247;
                                precise float _31265 = (-0.0f) - ((_31226 || _31249) ? 0.0f : _31248);
                                precise float _31267 = _31208 * _31224;
                                precise float _31270 = _31208 * _31247;
                                precise float _31273 = (-0.0f) - ((_31234 || _31221) ? 0.0f : _31233);
                                precise float _31275 = (-0.0f) - ((_31220 || _31244) ? 0.0f : _31259);
                                precise float _31277 = (-0.0f) - ((_31220 || _31227) ? 0.0f : _31237);
                                precise float _31279 = (-0.0f) - ((_31226 || _31244) ? 0.0f : _31243);
                                precise float _31281 = (-0.0f) - ((_31234 || _31244) ? 0.0f : _31254);
                                precise float _31283 = (-0.0f) - ((_31220 || _31249) ? 0.0f : _31262);
                                precise float _31285 = _31185 + mad(_31111, _16779, _31252);
                                precise float _31286 = _31185 + mad(_31111, _16779, _31265);
                                precise float _31287 = (-0.0f) - ((_31234 || _31227) ? 0.0f : _31267);
                                precise float _31289 = (-0.0f) - ((_31234 || _31249) ? 0.0f : _31270);
                                precise float _31291 = _31185 + mad(_31111, _16779, _31257);
                                precise float _31292 = _31184 + mad(_31109, _16779, _31240);
                                precise float _31293 = _31186 + mad(_31110, _16779, _31273);
                                precise float _31294 = _31184 + mad(_31109, _16779, _31277);
                                precise float _31295 = _31184 + mad(_31109, _16779, _31275);
                                precise float _31296 = (-0.0f) - asfloat(heap_ByteAddressBuffer(_30839).Load<uint>((min(((_30876 < _30848) ? 276u : _30876), 2147483584u) >> 2u) * 4 + 0));
                                precise float _31297 = _31296 * _31285;
                                bool _31298 = _31296 == 0.0f;
                                bool _31299 = _31285 == 0.0f;
                                precise float _31302 = _31285 * _31285;
                                precise float _31304 = _31185 + mad(_31111, _16779, _31279);
                                precise float _31305 = _31186 + mad(_31110, _16779, _31281);
                                precise float _31306 = _31296 * _31286;
                                bool _31307 = _31286 == 0.0f;
                                precise float _31310 = _31184 + mad(_31109, _16779, _31283);
                                precise float _31311 = _31286 * _31286;
                                precise float _31313 = _31186 + mad(_31110, _16779, _31287);
                                precise float _31314 = _31296 * _31291;
                                bool _31315 = _31291 == 0.0f;
                                precise float _31318 = _31291 * _31291;
                                precise float _31320 = _31296 * _31304;
                                bool _31321 = _31304 == 0.0f;
                                precise float _31324 = _31304 * _31304;
                                precise float _31326 = (-0.0f) - asfloat(heap_ByteAddressBuffer(_30839).Load<uint>((min(((_30868 < _30848) ? 272u : _30868), 2147483584u) >> 2u) * 4 + 0));
                                precise float _31329 = _31186 + mad(_31110, _16779, _31289);
                                precise float _31336 = (-0.0f) - asfloat(heap_ByteAddressBuffer(_30839).Load<uint>((min(((_30884 < _30848) ? 280u : _30884), 2147483584u) >> 2u) * 4 + 0));
                                float _31337 = mad(_31336, _31313, mad(_31326, _31294, (_31298 || _31299) ? 0.0f : _31297));
                                float _31339 = mad(_31336, _31329, mad(_31326, _31310, (_31298 || _31307) ? 0.0f : _31306));
                                float _31341 = mad(_31336, _31293, mad(_31326, _31292, (_31298 || _31315) ? 0.0f : _31314));
                                precise float _31343 = (-0.0f) - _31337;
                                float _31345 = mad(_31336, _31305, mad(_31326, _31295, (_31298 || _31321) ? 0.0f : _31320));
                                precise float _31347 = (-0.0f) - _31339;
                                precise float _31349 = (-0.0f) - _31341;
                                precise float _31352 = (-0.0f) - _31345;
                                float _31368 = asfloat((_30952 && (_30956 && ((0u != _31008) && (sqrt(mad(_31343, _31337, mad(_31313, _31313, mad(_31294, _31294, _31299 ? 0.0f : _31302)))) < _31217)))) ? 1065353216u : 0u);
                                precise float _31369 = _30989 * _31368;
                                float _31373 = ((_30989 == 0.0f) || (_31368 == 0.0f)) ? 0.0f : _31369;
                                float _31379 = asfloat((_30952 && (_30956 && ((0u != _31012) && (sqrt(mad(_31347, _31339, mad(_31329, _31329, mad(_31310, _31310, _31307 ? 0.0f : _31311)))) < _31217)))) ? 1065353216u : 0u);
                                precise float _31380 = _30985 * _31379;
                                float _31384 = ((_30985 == 0.0f) || (_31379 == 0.0f)) ? 0.0f : _31380;
                                float _31389 = asfloat((_30952 && (_30956 && ((0u != _31006) && (sqrt(mad(_31349, _31341, mad(_31293, _31293, mad(_31292, _31292, _31315 ? 0.0f : _31318)))) < _31217)))) ? 1065353216u : 0u);
                                precise float _31391 = _30996 * _31389;
                                float _31395 = ((_30996 == 0.0f) || (_31389 == 0.0f)) ? 0.0f : _31391;
                                float _31396 = asfloat((_30952 && (_30956 && ((0u != _31010) && (sqrt(mad(_31352, _31345, mad(_31305, _31305, mad(_31295, _31295, _31321 ? 0.0f : _31324)))) < _31217)))) ? 1065353216u : 0u);
                                precise float _31398 = _30993 * _31396;
                                float _31402 = ((_30993 == 0.0f) || (_31396 == 0.0f)) ? 0.0f : _31398;
                                precise float _31403 = mad(_30996, _31389, _31373) + mad(_30993, _31396, _31384);
                                uint _33066;
                                uint _33068;
                                if (9.9999997473787516355514526367188e-05f < _31403)
                                {
                                    precise float _31405 = 1.0f / _31403;
                                    precise float _31406 = _31405 * _31373;
                                    bool _31407 = _31405 == 0.0f;
                                    float _31410 = (_31407 || (_31373 == 0.0f)) ? 0.0f : _31406;
                                    precise float _31411 = _31405 * _31395;
                                    float _31414 = (_31407 || (_31395 == 0.0f)) ? 0.0f : _31411;
                                    precise float _31415 = _31405 * _31384;
                                    float _31418 = (_31407 || (_31384 == 0.0f)) ? 0.0f : _31415;
                                    precise float _31419 = _31405 * _31402;
                                    float _31422 = (_31407 || (_31402 == 0.0f)) ? 0.0f : _31419;
                                    precise float _31423 = _31031 * _31410;
                                    bool _31425 = _31410 == 0.0f;
                                    precise float _31428 = _31029 * _31410;
                                    float _31437 = mad((_31024 == 0.0f) ? 0.0f : _31035, _31422, mad((_31018 == 0.0f) ? 0.0f : _31042, _31418, mad((_31021 == 0.0f) ? 0.0f : _31032, _31414, ((_31029 == 0.0f) || _31425) ? 0.0f : _31428)));
                                    precise float _31438 = 1.0f + mad(float(_31010 & 255u), _31422, mad(float(_31012 & 255u), _31418, mad(float(_31006 & 255u), _31414, ((_31031 == 0.0f) || _31425) ? 0.0f : _31423)));
                                    precise float _31440 = _23500 - _31437;
                                    uint _31443 = asuint(_31438) | _30806;
                                    float _31447 = ((_31443 & 2147483647u) == 0u) ? asfloat(_31443) : min(_31438, asfloat(_30806));
                                    uint _31448 = asuint(_31447);
                                    precise float _31456 = 1.0f / ((((1065353216u | _31448) & 2147483647u) == 0u) ? asfloat(1065353216u & _31448) : max(1.0f, _31447));
                                    _33066 = _31448;
                                    _33068 = asuint(mad(_31456, _31440, _31437));
                                }
                                else
                                {
                                    _33066 = 1065353216u;
                                    _33068 = _23422;
                                }
                                _33067 = _33066;
                                _33069 = _33068;
                            }
                            _31459 = _33067;
                            _31460 = _33069;
                        }
                        else
                        {
                            _31459 = 0u;
                            _31460 = _23422;
                        }
                        float _31473 = asfloat(_31459);
                        float _31474 = WaveActiveMin(_31473);
                        uint _31475 = asuint(_31474);
                        float _31477 = asfloat(_30803);
                        precise float _31478 = _31477 + _31477;
                        uint _31479 = asuint(_31478);
                        precise float _31487 = 0.5f + _31473;
                        precise float _31490 = 1.0f / ((((_31475 | 1065353216u) & 2147483647u) == 0u) ? asfloat(_31475 & 1065353216u) : max(_31474, 1.0f));
                        uint _31493 = uint(_31487);
                        uint _31494 = _30804 ? ((_23437 && (0u != _16517)) ? _31479 : _30803) : _31479;
                        float _31504 = (((1073741824u | _31494) & 2147483647u) == 0u) ? asfloat(1073741824u & _31494) : max(2.0f, asfloat(_31494));
                        precise float _31505 = _31490 * _31504;
                        uint _31511 = (0.000244140625f <= asfloat(_31460)) ? _31460 : 0u;
                        uint _31512 = WaveReadLaneFirst(asuint(((_31490 == 0.0f) || (_31504 == 0.0f)) ? 0.0f : _31505));
                        uint _31513 = WaveReadLaneFirst(_31511);
                        float _31514 = asfloat(_31511);
                        uint4 _31535 = WaveActiveBallot(!(asfloat(_31513) == _31514));
                        bool _31540 = ((countbits(_31535.x) != 0u) ? 0u : 1u) != 0u;
                        heap_RWTexture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((min((((_97 + 352u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0))), NULL_SLOT))[uint2(_99, _143)] = asfloat((((15u < _31493) ? 15u : _31493) << 8u) | uint(mad(255.0f, sqrt(_31514), 0.5f))).xxxx;
                        uint _31569;
                        if (_30804)
                        {
                            bool _31556 = !(!(0.0f <= _23453));
                            uint _33065;
                            if (countbits(WaveActiveBallot(_31556).x) != 0u)
                            {
                                _33065 = (((countbits(WaveActiveBallot(_23427 ? false : _31556).x) != 0u) ? 0u : 1u) != 0u) ? 16u : 0u;
                            }
                            else
                            {
                                _33065 = 0u;
                            }
                            _31569 = _33065;
                        }
                        else
                        {
                            _31569 = 0u;
                        }
                        float _31590 = asfloat((_201 ? (_23437 ? false : _23508) : (_23437 ? false : (_23496 && _23508))) ? _31512 : asuint((((1069547520u | _31512) & 2147483647u) == 0u) ? asfloat(1069547520u & _31512) : max(1.5f, asfloat(_31512))));
                        precise float _31591 = 0.02083333395421504974365234375f * _31590;
                        heap_RWTexture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((_132 >> 2u) * 4 + 0))), NULL_SLOT))[uint2(_144, _147)] = asfloat((((((0.0f == _31514) && _31540) ? 128u : 0u) | ((0u != _30591) ? 2u : 0u)) | (((1.0f == _31514) && _31540) ? 32u : 0u)) | _31569).xxxx;
                        float _31601 = asfloat(_31540 ? 0u : asuint((_31590 == 0.0f) ? 0.0f : _31591));
                        heap_RWTexture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((min((((_97 + 288u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0))), NULL_SLOT))[uint2(_144, _147)] = float4(_31601, asfloat(_31540 ? 0u : 1065353216u), _31601, _31601);
                    }
                    _34023 = _34022;
                }
                else
                {
                    _34023 = _34017;
                }
                _34024 = _34023;
            }
            _32917 = _34024;
        }
        else
        {
            _32917 = _34013;
        }
        if (_32917)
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
