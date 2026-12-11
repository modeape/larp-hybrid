// 881646f629ed5b13, compute: RTShadowTrace32HQFarOnly.
//
// The layer's translation of the console program, its walks left in, turned into HLSL
// (bindings restored as the translation makes them), with these changes, each marked where it is:
// - each walk of the console's ray-tracing structure (`// site N`) is a host ray query of the structure view
//   the walk reads (881646f629ed5b13.compute.views); the root load before it (header +48) is the constant 1, so the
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
// | 0 | far | 0x1d10 | 0x2c20 | scene0 | _3497 (v31) | _3500 (v36) | asfloat(1166016512u) | 65535u > v32 (0x2b44) | _7012 v18 BaryJ _7013 v19 BaryI _7014 v26 CommittedTOrEntry _7015 v27 Hit _7016 v28 Instance _7017 v32 count _7018 scratch | Contribution, Base, Geometry, Base, Primitive |
// | 1 | far | 0x4e80 | 0x5d58 | scene0 | _10787 (v35) | _10808 (v36) | asfloat(1166016512u) | 65535u > v31 (0x5c84) | _14108 v18 BaryJ _14109 v19 BaryI _14110 v29 CommittedTOrEntry _14111 v30 Hit _14112 v31 count _14113 v32 Instance | Contribution, Base, Geometry, Base, Primitive |
// | 2 | far | 0x83e8 | 0x9308 | scene0 | _18181 (v25) | _18189 (v30) | asfloat(1166016512u) | 65535u > v26 (0x922c) | _21664 v10 BaryJ _21665 v11 BaryI _21666 v20 CommittedTOrEntry _21667 v21 Hit _21668 v22 Instance _21669 v26 count | Contribution, Base, Geometry, Base, Primitive |
// | 3 | far | 0xb560 | 0xc448 | scene0 | _25412 (v27) | _25433 (v28) | asfloat(1166016512u) | 65535u > v23 (0xc374) | _28737 v10 BaryJ _28738 v11 BaryI _28739 v21 CommittedTOrEntry _28740 v22 Hit _28741 v23 count _28742 v24 Instance | Contribution, Base, Geometry, Base, Primitive |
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

static uint _914;
static bool _31187;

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

// The host top levels of the structure views (881646f629ed5b13.compute.views).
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

// The candidate body of site 0 (console C 0x27d0 .. J 0x2a14): the walk's, as the translation has it,
// with what it reads of the walk from the query (header). Arguments: a0 _204, a1 _1735, a2 _3392, a3 _1746, a4 _3394, a5 _1739, a6 _3393, a7 _64.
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

// The candidate body of site 1 (console C 0x5910 .. J 0x5b54): the walk's, as the translation has it,
// with what it reads of the walk from the query (header). Arguments: a0 _204, a1 _8881, a2 _10706, a3 _8890, a4 _10708, a5 _8884, a6 _10707, a7 _64.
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

// The candidate body of site 2 (console C 0x8eb8 .. J 0x90fc): the walk's, as the translation has it,
// with what it reads of the walk from the query (header). Arguments: a0 _204, a1 _16514, a2 _18092, a3 _16521, a4 _18093, a5 _16510, a6 _18091, a7 _64.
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

// The candidate body of site 3 (console C 0xc000 .. J 0xc244): the walk's, as the translation has it,
// with what it reads of the walk from the query (header). Arguments: a0 _204, a1 _23515, a2 _25332, a3 _23521, a4 _25333, a5 _23512, a6 _25331, a7 _64.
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
    uint _146 = _143 >> 3u;
    float _147 = float(_143);
    precise float _148 = 0.5f + _145;
    precise float _150 = 0.5f + _147;
    uint _151 = 72u + _127;
    float _160 = asfloat(heap_ByteAddressBuffer(_115).Load<uint>((min(((_151 < _127) ? 72u : _151), 2147483584u) >> 2u) * 4 + 0));
    uint _161 = 76u + _127;
    uint _171 = 80u + _127;
    float4 _181 = heap_RWTexture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((_132 >> 2u) * 4 + 0))), NULL_SLOT))[uint2(_144, _146)].xxxx;
    uint _186 = WaveReadLaneFirst(asuint(asfloat(heap_ByteAddressBuffer(_115).Load<uint>((min(((_171 < _127) ? 80u : _171), 2147483584u) >> 2u) * 4 + 0))));
    uint _187 = WaveReadLaneFirst(asuint(asfloat(heap_ByteAddressBuffer(_115).Load<uint>((min(((_161 < _127) ? 76u : _161), 2147483584u) >> 2u) * 4 + 0))));
    float _188 = asfloat(_186);
    precise float _189 = _188 * _150;
    float _190 = asfloat(_187);
    precise float _191 = _190 * _148;
    bool _200 = 1u == (1u & (asuint(_181.x) >> 1u));
    uint _204 = _96.x;
    uint _205 = _96.w;
    uint4 _208 = asuint(_58_m0[2u]);
    uint _209 = _208.x;
    uint _210 = _208.y;
    if (!((1.0f <= _189) || ((0.0f > _189) || ((1.0f <= _191) || (0.0f > _191)))))
    {
        uint _215 = min((((_97 + 192u) >> 5u) << 2u), 2147483584u);
        uint _229 = asuint(asfloat(table_lists.Load<uint>((_107 >> 2u) * 4 + 0)));
        uint _230 = min(_229, NULL_SLOT);
        uint _239 = asuint(asfloat(view_shifts.Load<uint>((min((min(_229, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
        uint _240 = 4u + _239;
        float _247 = asfloat(heap_ByteAddressBuffer(_230).Load<uint>((min(((_240 < _239) ? 4u : _240), 2147483584u) >> 2u) * 4 + 0));
        uint _248 = 8u + _239;
        float _255 = asfloat(heap_ByteAddressBuffer(_230).Load<uint>((min(((_248 < _239) ? 8u : _248), 2147483584u) >> 2u) * 4 + 0));
        uint _256 = 12u + _239;
        uint _269 = min((((_204 + 800u) >> 5u) << 2u), 2147483584u);
        float4 _278 = heap_Texture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((_215 >> 2u) * 4 + 0))), NULL_SLOT)).Load(int3(uint2(_99, _143), 0u));
        float _280 = _278.x;
        precise float _281 = asfloat(heap_ByteAddressBuffer(_230).Load<uint>((min(((_256 < _239) ? 12u : _256), 2147483584u) >> 2u) * 4 + 0)) + 1.0f;
        uint _286 = asuint(heap_Texture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((_269 >> 2u) * 4 + 0))), NULL_SLOT)).Load(int3(uint2(_99, _143), 0u)).y);
        precise float _287 = _281 - _280;
        precise float _291 = 1.0f / _287;
        precise float _298 = _255 * _291;
        precise float _301 = (-0.0f) - _298;
        float _303 = ((1u == (3u & _286)) || ((2u == (7u & _286)) || (1u == (1u & (_286 >> 6u))))) ? _301 : _298;
        bool _305 = 0.0f == _280;
        uint _15253;
        bool _31174;
        bool _32248;
        if (_305)
        {
            uint _311 = min(asuint(asfloat(table_lists.Load<uint>((_215 >> 2u) * 4 + 0))), NULL_SLOT);
            uint _314 = 4294967294u & _99;
            uint _316 = 1u | _99;
            uint _317 = 4294967294u & _143;
            uint _318 = 1u | _143;
            float4 _319 = heap_Texture2D_float4(_311).Load(int3(uint2(_316, _317), 0u));
            float _321 = _319.x;
            float4 _323 = heap_Texture2D_float4(_311).Load(int3(uint2(_314, _317), 0u));
            float _325 = _323.x;
            float4 _327 = heap_Texture2D_float4(_311).Load(int3(uint2(_314, _318), 0u));
            float _329 = _327.x;
            float4 _331 = heap_Texture2D_float4(_311).Load(int3(uint2(_316, _318), 0u));
            float _333 = _331.x;
            bool _335 = _321 > _325;
            uint _336 = _335 ? asuint(_321) : asuint(_325);
            bool _339 = _329 > asfloat(_336);
            uint _340 = _339 ? asuint(_329) : _336;
            bool _343 = _333 > asfloat(_340);
            uint _344 = _343 ? 3u : (_339 ? 2u : uint(_335));
            uint _348 = (_344 & 1u) | _314;
            uint _349 = (_344 >> 1u) | _317;
            bool _351 = 0.0f == asfloat(_343 ? asuint(_333) : _340);
            uint _363;
            if (_351)
            {
                heap_RWTexture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((_132 >> 2u) * 4 + 0))), NULL_SLOT))[uint2(_144, _146)] = 0.0f.xxxx;
                _363 = 0u;
            }
            else
            {
                _363 = asuint(_281);
            }
            uint _31757;
            bool _32247;
            bool _32262;
            if (_351)
            {
                _31757 = 0u;
                _32247 = false;
                _32262 = true;
            }
            else
            {
                float _380 = float(_349);
                float _381 = float(_348);
                precise float _382 = 0.5f + _380;
                precise float _383 = 0.5f + _381;
                precise float _384 = _188 * _382;
                precise float _385 = _190 * _383;
                uint _389 = asuint(heap_Texture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((_269 >> 2u) * 4 + 0))), NULL_SLOT)).Load(int3(uint2(_348, _349), 0u)).y);
                uint _394 = min((((_204 + 2240u) >> 5u) << 2u), 2147483584u);
                uint _399 = asuint(asfloat(table_lists.Load<uint>((_394 >> 2u) * 4 + 0)));
                bool _402 = (_399 >> 31u) != 0u;
                uint _407 = min((_402 ? HEAP_VIEW_SLOT : _399), NULL_SLOT);
                float _415 = asfloat(heap_ByteAddressBuffer(_407).Load<uint>((min(((_402 ? (_399 << 4u) : 0u) + 208u), 2147483584u) >> 2u) * 4 + 0));
                precise float _422 = asfloat(_363) - heap_Texture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((_215 >> 2u) * 4 + 0))), NULL_SLOT)).Load(int3(uint2(_348, _349), 0u)).x;
                precise float _427 = 1.0f / _422;
                precise float _432 = _255 * _427;
                precise float _435 = (-0.0f) - _432;
                float _436 = ((1u == (3u & _389)) || ((2u == (7u & _389)) || (1u == (1u & (_389 >> 6u))))) ? _435 : _432;
                precise float _439 = abs(_436) * _415;
                uint _440 = 2147483647u & asuint(_436);
                bool _442 = 0.0f > _436;
                precise float _443 = _439 + _439;
                uint _824;
                if (_442)
                {
                    float4 _457 = heap_Texture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((min((((_97 + 256u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0))), NULL_SLOT)).Load(int3(uint2(_348, _349), 0u));
                    precise float _461 = _457.x * _190;
                    precise float _462 = _461 + _385;
                    uint _463 = asuint(_462);
                    precise float _464 = _457.y * _188;
                    precise float _465 = _464 + _384;
                    uint _466 = asuint(_465);
                    precise float _467 = _462 * 2.0f;
                    precise float _469 = _467 + (-1.0f);
                    precise float _471 = _465 * 2.0f;
                    precise float _472 = _471 + (-1.0f);
                    bool _474 = abs(_469) < 1.0f;
                    bool _476 = abs(_472) < 1.0f;
                    precise float _477 = _465 + _465;
                    uint _817;
                    if (_474 ? (!_476) : true)
                    {
                        _817 = 0u;
                    }
                    else
                    {
                        uint _485 = asuint(asfloat(table_lists.Load<uint>((_107 >> 2u) * 4 + 0)));
                        uint _486 = min(_485, NULL_SLOT);
                        uint _495 = asuint(asfloat(view_shifts.Load<uint>((min((min(_485, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                        uint _516 = asuint(asfloat(table_lists.Load<uint>((min(((_97 >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                        uint _517 = min(_516, NULL_SLOT);
                        uint _526 = asuint(asfloat(view_shifts.Load<uint>((min((min(_516, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                        precise float _527 = 1.0f - _477;
                        precise float _528 = _384 * (-2.0f);
                        precise float _530 = _528 + 1.0f;
                        precise float _531 = _385 * 2.0f;
                        precise float _532 = _531 + (-1.0f);
                        float _533 = asfloat(_440);
                        precise float _534 = _533 + _533;
                        uint _537 = WaveGetLaneIndex() & 4294967292u;
                        float _547 = asfloat(QuadReadLaneAt(_463, 0u));
                        float _548 = asfloat(QuadReadLaneAt(_466, 0u));
                        precise float _553 = asfloat(QuadReadLaneAt(_463, 1u)) - _547;
                        precise float _554 = asfloat(QuadReadLaneAt(_463, 2u)) - _547;
                        precise float _555 = asfloat(QuadReadLaneAt(_466, 1u)) - _548;
                        precise float _556 = asfloat(QuadReadLaneAt(_466, 2u)) - _548;
                        uint _569 = asuint(asfloat(table_lists.Load<uint>((_394 >> 2u) * 4 + 0)));
                        bool _571 = (_569 >> 31u) != 0u;
                        uint _574 = _571 ? (_569 << 4u) : 0u;
                        uint _575 = min((_571 ? HEAP_VIEW_SLOT : _569), NULL_SLOT);
                        uint _578 = min(_574, 2147483584u) >> 2u;
                        float3 _589 = asfloat(uint3(heap_ByteAddressBuffer(_575).Load<uint>(_578 * 4 + 0), heap_ByteAddressBuffer(_575).Load<uint>((_578 + 1u) * 4 + 0), heap_ByteAddressBuffer(_575).Load<uint>((_578 + 2u) * 4 + 0)));
                        uint _596 = min((_574 + 16u), 2147483584u) >> 2u;
                        float3 _606 = asfloat(uint3(heap_ByteAddressBuffer(_575).Load<uint>(_596 * 4 + 0), heap_ByteAddressBuffer(_575).Load<uint>((_596 + 1u) * 4 + 0), heap_ByteAddressBuffer(_575).Load<uint>((_596 + 2u) * 4 + 0)));
                        uint _613 = min((_574 + 32u), 2147483584u) >> 2u;
                        float3 _623 = asfloat(uint3(heap_ByteAddressBuffer(_575).Load<uint>(_613 * 4 + 0), heap_ByteAddressBuffer(_575).Load<uint>((_613 + 1u) * 4 + 0), heap_ByteAddressBuffer(_575).Load<uint>((_613 + 2u) * 4 + 0)));
                        uint _630 = min((_574 + 48u), 2147483584u) >> 2u;
                        float3 _640 = asfloat(uint3(heap_ByteAddressBuffer(_575).Load<uint>(_630 * 4 + 0), heap_ByteAddressBuffer(_575).Load<uint>((_630 + 1u) * 4 + 0), heap_ByteAddressBuffer(_575).Load<uint>((_630 + 2u) * 4 + 0)));
                        uint _644 = 16u + _495;
                        uint _652 = 20u + _495;
                        uint _661 = 24u + _495;
                        uint _670 = 28u + _495;
                        uint _679 = 32u + _495;
                        uint _687 = 36u + _495;
                        uint _696 = 40u + _495;
                        uint _705 = 44u + _495;
                        uint _714 = 48u + _495;
                        uint _722 = 272u + _526;
                        uint _731 = 276u + _526;
                        uint _740 = 280u + _526;
                        precise float _749 = _606.y * _527;
                        precise float _750 = _589.y * _527;
                        precise float _751 = asfloat(heap_ByteAddressBuffer(_486).Load<uint>((min(((_679 < _495) ? 32u : _679), 2147483584u) >> 2u) * 4 + 0)) * _530;
                        precise float _752 = asfloat(heap_ByteAddressBuffer(_486).Load<uint>((min(((_652 < _495) ? 20u : _652), 2147483584u) >> 2u) * 4 + 0)) * _530;
                        precise float _753 = _623.y * _527;
                        precise float _754 = _606.x * _469;
                        precise float _755 = _754 + _749;
                        precise float _756 = _589.x * _469;
                        precise float _757 = _756 + _750;
                        precise float _758 = asfloat(heap_ByteAddressBuffer(_486).Load<uint>((min(((_670 < _495) ? 28u : _670), 2147483584u) >> 2u) * 4 + 0)) * _532;
                        precise float _759 = _758 + _751;
                        precise float _760 = asfloat(heap_ByteAddressBuffer(_486).Load<uint>((min(((_705 < _495) ? 44u : _705), 2147483584u) >> 2u) * 4 + 0)) * _530;
                        precise float _761 = _623.x * _469;
                        precise float _762 = _761 + _753;
                        precise float _763 = _606.z + _755;
                        precise float _764 = asfloat(heap_ByteAddressBuffer(_486).Load<uint>((min(((_644 < _495) ? 16u : _644), 2147483584u) >> 2u) * 4 + 0)) * _532;
                        precise float _765 = _764 + _752;
                        precise float _766 = asfloat(heap_ByteAddressBuffer(_486).Load<uint>((min(((_687 < _495) ? 36u : _687), 2147483584u) >> 2u) * 4 + 0)) + _759;
                        precise float _767 = _589.z + _757;
                        precise float _768 = asfloat(heap_ByteAddressBuffer(_486).Load<uint>((min(((_696 < _495) ? 40u : _696), 2147483584u) >> 2u) * 4 + 0)) * _532;
                        precise float _769 = _768 + _760;
                        precise float _770 = _623.z + _762;
                        precise float _771 = asfloat(heap_ByteAddressBuffer(_486).Load<uint>((min(((_661 < _495) ? 24u : _661), 2147483584u) >> 2u) * 4 + 0)) + _765;
                        float _772 = abs(heap_Texture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((min((((_97 + 224u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0))), NULL_SLOT)).SampleGrad(_61, float2(_462, _465), float2(_553, _555), float2(_554, _556)).x);
                        precise float _773 = _772 * _763;
                        precise float _774 = _772 * _767;
                        precise float _775 = _772 * _770;
                        precise float _776 = (-0.0f) - _773;
                        precise float _777 = _533 * _766;
                        precise float _778 = _777 + _776;
                        precise float _779 = (-0.0f) - _774;
                        precise float _780 = _533 * _771;
                        precise float _781 = _780 + _779;
                        precise float _782 = asfloat(heap_ByteAddressBuffer(_486).Load<uint>((min(((_714 < _495) ? 48u : _714), 2147483584u) >> 2u) * 4 + 0)) + _769;
                        precise float _783 = 1.0f / _160;
                        precise float _784 = _640.y + _778;
                        precise float _785 = _640.x + _781;
                        precise float _786 = (-0.0f) - _775;
                        precise float _787 = _533 * _782;
                        precise float _788 = _787 + _786;
                        precise float _789 = asfloat(heap_ByteAddressBuffer(_517).Load<uint>((min(((_731 < _526) ? 276u : _731), 2147483584u) >> 2u) * 4 + 0)) * _784;
                        precise float _790 = _784 * _784;
                        precise float _791 = _640.z + _788;
                        precise float _792 = (-0.0f) - asfloat(heap_ByteAddressBuffer(_517).Load<uint>((min(((_722 < _526) ? 272u : _722), 2147483584u) >> 2u) * 4 + 0));
                        precise float _793 = (-0.0f) - _789;
                        precise float _794 = _785 * _792;
                        precise float _795 = _794 + _793;
                        precise float _796 = _785 * _785;
                        precise float _797 = _796 + _790;
                        precise float _798 = _247 * _534;
                        precise float _799 = (-0.0f) - _791;
                        precise float _800 = asfloat(heap_ByteAddressBuffer(_517).Load<uint>((min(((_740 < _526) ? 280u : _740), 2147483584u) >> 2u) * 4 + 0)) * _799;
                        precise float _801 = _800 + _795;
                        precise float _802 = _791 * _791;
                        precise float _803 = _802 + _797;
                        precise float _804 = _798 * _783;
                        precise float _805 = (-0.0f) - _801;
                        precise float _806 = _801 * _805;
                        precise float _807 = _806 + _803;
                        precise float _808 = _804 + _804;
                        precise float _810 = 1.5f * _808;
                        _817 = (_474 && (_476 && (sqrt(_807) > _810))) ? 4294967295u : 0u;
                    }
                    _824 = uint(countbits(WaveActiveBallot(4294967295u == _817).x) > 16u);
                }
                else
                {
                    _824 = 0u;
                }
                uint _829 = min((((_204 + 1664u) >> 5u) << 2u), 2147483584u);
                uint _842 = asuint(asfloat(table_lists.Load<uint>((_107 >> 2u) * 4 + 0)));
                uint _843 = min(_842, NULL_SLOT);
                uint _852 = asuint(asfloat(view_shifts.Load<uint>((min((min(_842, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                precise float _853 = _384 * (-2.0f);
                precise float _854 = _853 + 1.0f;
                precise float _855 = _385 * 2.0f;
                precise float _856 = _855 + (-1.0f);
                float4 _857 = heap_Texture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((_829 >> 2u) * 4 + 0))), NULL_SLOT)).Load(int3(uint2(_348, _349), 0u));
                uint _865 = min((((_204 + 320u) >> 5u) << 2u), 2147483584u);
                uint _870 = asuint(asfloat(table_lists.Load<uint>((_865 >> 2u) * 4 + 0)));
                uint _871 = min(_870, NULL_SLOT);
                uint _880 = asuint(asfloat(view_shifts.Load<uint>((min((min(_870, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                uint _885 = min((((_204 + 1376u) >> 5u) << 2u), 2147483584u);
                uint _898 = min((((_97 + 416u) >> 5u) << 2u), 2147483584u);
                uint _903 = asuint(asfloat(table_lists.Load<uint>((_898 >> 2u) * 4 + 0)));
                bool _905 = (_903 >> 31u) != 0u;
                uint _908 = _905 ? (_903 << 4u) : 0u;
                uint _909 = min((_905 ? HEAP_VIEW_SLOT : _903), NULL_SLOT);
                uint _938 = 308u + _880;
                float _946 = asfloat(heap_ByteAddressBuffer(_871).Load<uint>((min(((_938 < _880) ? 308u : _938), 2147483584u) >> 2u) * 4 + 0));
                float4 _947 = heap_Texture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((_885 >> 2u) * 4 + 0))), NULL_SLOT)).Load(int3(uint2(_348, _349), 0u));
                float _949 = _947.x;
                uint _950 = asuint(_949);
                uint _953 = 40u + _852;
                float _960 = asfloat(heap_ByteAddressBuffer(_843).Load<uint>((min(((_953 < _852) ? 40u : _953), 2147483584u) >> 2u) * 4 + 0));
                uint _961 = 44u + _852;
                float _968 = asfloat(heap_ByteAddressBuffer(_843).Load<uint>((min(((_961 < _852) ? 44u : _961), 2147483584u) >> 2u) * 4 + 0));
                uint _969 = 48u + _852;
                float _976 = asfloat(heap_ByteAddressBuffer(_843).Load<uint>((min(((_969 < _852) ? 48u : _969), 2147483584u) >> 2u) * 4 + 0));
                uint _977 = 16u + _852;
                uint _985 = 20u + _852;
                uint _993 = 24u + _852;
                uint _1001 = 28u + _852;
                uint _1009 = 32u + _852;
                uint _1017 = 36u + _852;
                precise float _1025 = _968 * _854;
                precise float _1026 = asfloat(heap_ByteAddressBuffer(_843).Load<uint>((min(((_1009 < _852) ? 32u : _1009), 2147483584u) >> 2u) * 4 + 0)) * _854;
                precise float _1027 = _960 * _856;
                precise float _1028 = _1027 + _1025;
                precise float _1029 = asfloat(heap_ByteAddressBuffer(_843).Load<uint>((min(((_1001 < _852) ? 28u : _1001), 2147483584u) >> 2u) * 4 + 0)) * _856;
                precise float _1030 = _1029 + _1026;
                precise float _1031 = _976 + _1028;
                precise float _1032 = 255.0f * _857.y;
                precise float _1034 = 255.0f * _857.z;
                precise float _1035 = 255.0f * _857.w;
                uint _1039 = (uint(_1034) << 8u) | uint(_1032);
                precise float _1048 = _949 * 2.0f;
                precise float _1049 = _1048 + (-1.0f);
                precise float _1051 = 0.00024420025874860584735870361328125f * float(4095u & _1039);
                precise float _1053 = 0.00024420025874860584735870361328125f * float((((uint(_1035) << 16u) | _1039) >> 12u) & 4095u);
                precise float _1054 = _1051 * 2.0f;
                precise float _1055 = _1054 + (-1.0f);
                precise float _1056 = _1053 * 2.0f;
                precise float _1057 = _1056 + (-1.0f);
                precise float _1059 = 1.0f - abs(_1055);
                precise float _1062 = _1059 - abs(_1057);
                precise float _1063 = (-0.0f) - _1062;
                float _1069 = clamp(((asuint(_1063) & 2147483647u) == 0u) ? _1063 : max(_1063, _1063), 0.0f, 1.0f);
                precise float _1070 = (-0.0f) - _1069;
                precise float _1073 = _1057 + ((0.0f <= _1057) ? _1070 : _1069);
                uint _1074 = asuint(_1073);
                precise float _1076 = asfloat(heap_ByteAddressBuffer(_843).Load<uint>((min(((_985 < _852) ? 20u : _985), 2147483584u) >> 2u) * 4 + 0)) * _854;
                precise float _1077 = _946 * 0.5f;
                uint _1078 = asuint(_1077);
                precise float _1079 = _1055 + ((0.0f <= _1055) ? _1070 : _1069);
                precise float _1080 = _1073 * _1073;
                precise float _1081 = asfloat(heap_ByteAddressBuffer(_843).Load<uint>((min(((_977 < _852) ? 16u : _977), 2147483584u) >> 2u) * 4 + 0)) * _856;
                precise float _1082 = _1081 + _1076;
                precise float _1084 = abs(_1049) * _1049;
                precise float _1085 = _1079 * _1079;
                precise float _1086 = _1085 + _1080;
                precise float _1087 = asfloat(heap_ByteAddressBuffer(_843).Load<uint>((min(((_993 < _852) ? 24u : _993), 2147483584u) >> 2u) * 4 + 0)) + _1082;
                precise float _1088 = asfloat(heap_ByteAddressBuffer(_843).Load<uint>((min(((_1017 < _852) ? 36u : _1017), 2147483584u) >> 2u) * 4 + 0)) + _1030;
                float _1089 = asfloat(_440);
                precise float _1090 = _1089 * _1031;
                precise float _1091 = _1090 + 0.0f;
                precise float _1092 = _1062 * _1062;
                precise float _1093 = _1092 + _1086;
                precise float _1094 = _1089 * _1087;
                precise float _1095 = _1094 + 0.0f;
                precise float _1096 = _1089 * _1088;
                precise float _1097 = _1096 + 0.0f;
                float _1098 = rsqrt(_1093);
                precise float _1099 = 5.75904178619384765625f * _1077;
                precise float _1101 = _1084 * _1099;
                precise float _1103 = _1062 * _1098;
                uint _1104 = asuint(_1103);
                precise float _1105 = _1073 * _1098;
                uint _1106 = asuint(_1105);
                precise float _1107 = _1079 * _1098;
                uint _1108 = asuint(_1107);
                bool _1109 = !_442;
                precise float _1110 = _1105 * _1088;
                precise float _1113 = (-0.0f) - _1087;
                precise float _1115 = (-0.0f) - asfloat(_1109 ? asuint(_1110) : _1074);
                precise float _1116 = _1107 * _1113;
                precise float _1117 = _1116 + _1115;
                precise float _1120 = _946 * (-0.5f);
                uint _1123 = _1109 ? asuint(_1120) : _1074;
                precise float _1124 = (-0.0f) - _1103;
                precise float _1126 = _1031 * _1124;
                precise float _1127 = _1126 + asfloat(_1109 ? asuint(_1117) : 0u);
                precise float _1131 = _1101 * asfloat(_1109 ? asuint(_1127) : 0u);
                uint _1133 = _1109 ? asuint(_1131) : 0u;
                float _1134 = abs(_1101);
                uint _1137 = asuint(_1134) | _1078;
                float _1144 = asfloat(_1133);
                float _1145 = asfloat(_1123);
                float _1146 = min(_1144, _1145);
                precise float _1164 = 0.5f * asfloat(_1109 ? asuint(((_1137 & 2147483647u) == 0u) ? asfloat(_1137) : min(_1134, _1077)) : asuint(_1101));
                precise float _1170 = 1.5f * abs(asfloat(_1109 ? asuint(((((_1133 & 2147483647u) > 2139095040u) || ((_1123 & 2147483647u) > 2139095040u)) || ((_1078 & 2147483647u) > 2139095040u)) ? min(_1146, _1077) : max(_1146, min(max(_1144, _1145), _1077))) : 0u));
                precise float _1171 = _1170 + asfloat(_1109 ? asuint(_1164) : _1078);
                uint _1178 = min((((_204 + 288u) >> 5u) << 2u), 2147483584u);
                uint _1183 = asuint(asfloat(table_lists.Load<uint>((_1178 >> 2u) * 4 + 0)));
                uint _1184 = min(_1183, NULL_SLOT);
                uint _1193 = asuint(asfloat(view_shifts.Load<uint>((min((min(_1183, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                uint _1197 = min((_908 + 528u), 2147483584u) >> 2u;
                float4 _1210 = asfloat(uint4(heap_ByteAddressBuffer(_909).Load<uint>(_1197 * 4 + 0), heap_ByteAddressBuffer(_909).Load<uint>((_1197 + 1u) * 4 + 0), heap_ByteAddressBuffer(_909).Load<uint>((_1197 + 2u) * 4 + 0), heap_ByteAddressBuffer(_909).Load<uint>((_1197 + 3u) * 4 + 0)));
                uint _1218 = min((_908 + 544u), 2147483584u) >> 2u;
                float4 _1231 = asfloat(uint4(heap_ByteAddressBuffer(_909).Load<uint>(_1218 * 4 + 0), heap_ByteAddressBuffer(_909).Load<uint>((_1218 + 1u) * 4 + 0), heap_ByteAddressBuffer(_909).Load<uint>((_1218 + 2u) * 4 + 0), heap_ByteAddressBuffer(_909).Load<uint>((_1218 + 3u) * 4 + 0)));
                uint _1239 = min((_908 + 560u), 2147483584u) >> 2u;
                float4 _1252 = asfloat(uint4(heap_ByteAddressBuffer(_909).Load<uint>(_1239 * 4 + 0), heap_ByteAddressBuffer(_909).Load<uint>((_1239 + 1u) * 4 + 0), heap_ByteAddressBuffer(_909).Load<uint>((_1239 + 2u) * 4 + 0), heap_ByteAddressBuffer(_909).Load<uint>((_1239 + 3u) * 4 + 0)));
                float _1253 = _1252.x;
                float _1254 = _1252.y;
                float _1255 = _1252.z;
                float _1256 = _1252.w;
                uint _1257 = 580u + _1193;
                uint _1266 = 584u + _1193;
                precise float _1275 = _1210.x * _1095;
                precise float _1276 = _1231.x * _1095;
                precise float _1277 = _1253 * _1095;
                precise float _1278 = _1210.y * _1097;
                precise float _1279 = _1278 + _1275;
                precise float _1280 = _1231.y * _1097;
                precise float _1281 = _1280 + _1276;
                precise float _1282 = _1254 * _1097;
                precise float _1283 = _1282 + _1277;
                precise float _1284 = _1210.z * _1091;
                precise float _1285 = _1284 + _1279;
                precise float _1286 = _1231.z * _1091;
                precise float _1287 = _1286 + _1281;
                precise float _1288 = _1255 * _1091;
                precise float _1289 = _1288 + _1283;
                precise float _1290 = _1210.w + _1285;
                precise float _1291 = _1231.w + _1287;
                precise float _1292 = _1256 + _1289;
                precise float _1293 = _1290 * 2.0f;
                precise float _1294 = _1293 + (-1.0f);
                precise float _1296 = _1291 * 2.0f;
                precise float _1297 = _1296 + (-1.0f);
                uint _1303 = 2147483647u & asuint(_1294);
                uint _1304 = 2147483647u & asuint(_1297);
                uint _1345;
                uint _1346;
                uint _1347;
                uint _1348;
                if ((!(abs(_1294) > 1.0f)) ? (!(!(abs(_1297) > 1.0f))) : true)
                {
                    _1345 = 0u;
                    _1346 = 0u;
                    _1347 = 0u;
                    _1348 = 1065353216u;
                }
                else
                {
                    precise float _1329 = (-0.89999997615814208984375f) + ((((_1303 | _1304) & 2147483647u) == 0u) ? asfloat(_1303 & _1304) : max(asfloat(_1303), asfloat(_1304)));
                    precise float _1331 = 10.0f * _1329;
                    float4 _1337 = heap_Texture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((min((((_204 + 1248u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0))), NULL_SLOT)).SampleLevel(_62, float2(_1290, _1291), 1.0f);
                    _1345 = asuint(_1337.x);
                    _1346 = asuint(_1337.y);
                    _1347 = asuint(_1337.z);
                    _1348 = asuint(clamp(_1331, 0.0f, 1.0f));
                }
                uint _1354 = min((((_204 + 1888u) >> 5u) << 2u), 2147483584u);
                precise float _1365 = (-0.0f) - asfloat(_1345);
                precise float _1366 = _1292 * asfloat(_1346);
                precise float _1367 = _1366 + _1365;
                float _1372 = ((asuint(_1367) & 2147483647u) == 0u) ? 0.0f : max(0.0f, _1367);
                uint _1376 = _1347 | asuint(_1372);
                uint _1381 = (1u == (1u & (_389 >> 3u))) ? 1065353216u : 0u;
                precise float _1382 = (-1.44269502162933349609375f) * (((_1376 & 2147483647u) == 0u) ? asfloat(_1376) : min(asfloat(_1347), _1372));
                float4 _1384 = heap_Texture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((_1354 >> 2u) * 4 + 0))), NULL_SLOT)).Load(int3(uint2(_348, _349), 0u));
                float _1386 = _1384.x;
                uint _1387 = asuint(_1386);
                precise float _1389 = asfloat(heap_ByteAddressBuffer(_1184).Load<uint>((min(((_1266 < _1193) ? 584u : _1266), 2147483584u) >> 2u) * 4 + 0)) + exp2(_1382);
                float _1390 = clamp(_1389, 0.0f, 1.0f);
                precise float _1391 = asfloat(heap_ByteAddressBuffer(_1184).Load<uint>((min(((_1257 < _1193) ? 580u : _1257), 2147483584u) >> 2u) * 4 + 0)) - _1390;
                uint _1396 = asuint(asfloat(table_lists.Load<uint>((_394 >> 2u) * 4 + 0)));
                bool _1398 = (_1396 >> 31u) != 0u;
                uint _1402 = min((_1398 ? HEAP_VIEW_SLOT : _1396), NULL_SLOT);
                uint _1407 = min(((_1398 ? (_1396 << 4u) : 0u) + 176u), 2147483584u) >> 2u;
                float4 _1420 = asfloat(uint4(heap_ByteAddressBuffer(_1402).Load<uint>(_1407 * 4 + 0), heap_ByteAddressBuffer(_1402).Load<uint>((_1407 + 1u) * 4 + 0), heap_ByteAddressBuffer(_1402).Load<uint>((_1407 + 2u) * 4 + 0), heap_ByteAddressBuffer(_1402).Load<uint>((_1407 + 3u) * 4 + 0)));
                float _1422 = _1420.y;
                float _1424 = _1420.w;
                precise float _1426 = asfloat(_1348) * _1391;
                precise float _1427 = _1426 + _1390;
                precise float _1428 = _1420.z - _1424;
                precise float _1429 = _1427 * _1428;
                precise float _1430 = _1429 + _1424;
                float _1439 = (((_1381 | _1387) & 2147483647u) == 0u) ? asfloat(_1381 & _1387) : max(asfloat(_1381), _1386);
                bool _1440 = 0.0f < _1439;
                uint _1473;
                if (_1440)
                {
                    uint _1445 = asuint(asfloat(table_lists.Load<uint>((_394 >> 2u) * 4 + 0)));
                    bool _1447 = (_1445 >> 31u) != 0u;
                    uint _1451 = min((_1447 ? HEAP_VIEW_SLOT : _1445), NULL_SLOT);
                    uint _1455 = min(((_1447 ? (_1445 << 4u) : 0u) + 192u), 2147483584u) >> 2u;
                    float4 _1463 = asfloat(uint4(_914, _914, heap_ByteAddressBuffer(_1451).Load<uint>((_1455 + 2u) * 4 + 0), heap_ByteAddressBuffer(_1451).Load<uint>((_1455 + 3u) * 4 + 0)));
                    float _1465 = _1463.w;
                    precise float _1466 = _1463.z - _1465;
                    precise float _1467 = _1427 * _1466;
                    precise float _1468 = _1467 + _1465;
                    precise float _1469 = _1468 - _1430;
                    precise float _1470 = _1439 * _1469;
                    precise float _1471 = _1470 + _1430;
                    _1473 = asuint(_1471);
                }
                else
                {
                    _1473 = asuint(_1430);
                }
                float _1477 = asfloat(_1473);
                precise float _1478 = (-0.0f) - _1477;
                precise float _1479 = _1478 * _1477;
                precise float _1480 = _1479 + 1.0f;
                float _1483 = sqrt(_1480);
                uint _1488 = asuint(asfloat(table_lists.Load<uint>((_394 >> 2u) * 4 + 0)));
                bool _1490 = (_1488 >> 31u) != 0u;
                uint _1494 = min((_1490 ? HEAP_VIEW_SLOT : _1488), NULL_SLOT);
                uint _1510 = min((((_204 + 576u) >> 5u) << 2u), 2147483584u);
                uint _1524 = _200 ? 0u : ((asuint(asfloat(uint4(_914, _914, _914, heap_ByteAddressBuffer(_1494).Load<uint>(((min(((_1490 ? (_1488 << 4u) : 0u) + 208u), 2147483584u) >> 2u) + 3u) * 4 + 0))).w) << 14u) & 114688u);
                uint _1531 = asuint(heap_Buffer_float4(min(asuint(asfloat(table_lists.Load<uint>((_1510 >> 2u) * 4 + 0))), NULL_SLOT)).Load(min((((127u & _348) | _1524) | (16256u & (_349 << 7u))), 134217727u)).x);
                precise float _1541 = 0.5f + float(_1531 & 255u);
                precise float _1542 = 0.5f + float((_1531 >> 8u) & 255u);
                precise float _1543 = 0.5f + float((_1531 >> 16u) & 255u);
                precise float _1544 = 0.00390625f * _1541;
                precise float _1546 = 0.00390625f * _1542;
                precise float _1548 = 0.00390625f * _1543;
                precise float _1549 = _1544 * 2.0f;
                precise float _1550 = _1549 + (-1.0f);
                uint _1551 = asuint(_1550);
                precise float _1552 = _1546 * 2.0f;
                precise float _1553 = _1552 + (-1.0f);
                bool _1557 = abs(_1550) > abs(_1553);
                precise float _1558 = 1.0f / _1550;
                precise float _1562 = _1553 * asfloat(_1557 ? asuint(_1558) : _1473);
                uint _1564 = _1557 ? asuint(_1562) : asuint(_1553);
                float _1565 = asfloat(_1564);
                precise float _1566 = 0.785398185253143310546875f * _1565;
                bool _1570 = !_1557;
                precise float _1571 = 1.0f / _1565;
                precise float _1575 = _1550 * asfloat(_1570 ? asuint(_1571) : asuint(_1546));
                precise float _1579 = asfloat(_1570 ? asuint(_1575) : _1551) * (-0.785398185253143310546875f);
                precise float _1581 = _1579 + 1.57079637050628662109375f;
                uint _1590 = min((((_204 + 960u) >> 5u) << 2u), 2147483584u);
                uint _1603 = min((((_204 + 1344u) >> 5u) << 2u), 2147483584u);
                uint _1616 = min((((_204 + 1088u) >> 5u) << 2u), 2147483584u);
                float _1625 = asfloat(_1570 ? asuint(_1581) : (_1557 ? asuint(_1566) : _1348));
                precise float _1626 = 0.15915493667125701904296875f * _1625;
                precise float _1628 = 255.0f * _947.w;
                precise float _1629 = 255.0f * _947.z;
                precise float _1633 = (-0.0f) - trunc(_1626);
                precise float _1634 = _1625 * 0.15915493667125701904296875f;
                precise float _1635 = _1634 + _1633;
                precise float _1637 = _1635 - round(_1635);
                float _1639 = (_1635 == 0.0f) ? _1635 : _1637;
                precise float _1640 = _1639 * 6.283185482025146484375f;
                float _1643 = abs(_1639);
                float4 _1653 = heap_Texture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((_1616 >> 2u) * 4 + 0))), NULL_SLOT)).Load(int3(uint2(_348, _349), 0u));
                uint _1658 = asuint(_1653.z);
                float _1659 = _1653.w;
                uint _1660 = asuint(_1659);
                uint _1669 = min((((_97 + 480u) >> 5u) << 2u), 2147483584u);
                uint _1674 = asuint(asfloat(table_lists.Load<uint>((_1669 >> 2u) * 4 + 0)));
                bool _1676 = (_1674 >> 31u) != 0u;
                uint _1679 = _1676 ? (_1674 << 4u) : 0u;
                uint _1680 = min((_1676 ? HEAP_VIEW_SLOT : _1674), NULL_SLOT);
                uint _1684 = min((_1679 + 208u), 2147483584u) >> 2u;
                float3 _1694 = asfloat(uint3(heap_ByteAddressBuffer(_1680).Load<uint>(_1684 * 4 + 0), heap_ByteAddressBuffer(_1680).Load<uint>((_1684 + 1u) * 4 + 0), heap_ByteAddressBuffer(_1680).Load<uint>((_1684 + 2u) * 4 + 0)));
                uint _1700 = min((_1679 + 224u), 2147483584u) >> 2u;
                float3 _1710 = asfloat(uint3(heap_ByteAddressBuffer(_1680).Load<uint>(_1700 * 4 + 0), heap_ByteAddressBuffer(_1680).Load<uint>((_1700 + 1u) * 4 + 0), heap_ByteAddressBuffer(_1680).Load<uint>((_1700 + 2u) * 4 + 0)));
                float _1714 = asfloat(_1570 ? _1564 : _1551);
                precise float _1715 = _1714 * ((_1643 == 0.5f) ? 0.0f : sin(_1640));
                precise float _1716 = _1714 * ((_1643 == 0.25f) ? 0.0f : cos(_1640));
                precise float _1717 = _1483 * _1715;
                precise float _1718 = _1483 * _1716;
                precise float _1719 = _1717 * _1717;
                precise float _1720 = _1718 * _1718;
                precise float _1721 = _1720 + _1719;
                precise float _1722 = _1710.x * _1717;
                precise float _1723 = 1.0f - _1721;
                precise float _1724 = _1694.x * _1718;
                precise float _1725 = _1724 + _1722;
                float _1726 = sqrt(_1723);
                precise float _1727 = _1710.y * _1717;
                precise float _1728 = _1710.z * _1717;
                precise float _1729 = _1694.y * _1718;
                precise float _1730 = _1729 + _1727;
                precise float _1731 = _1694.z * _1718;
                precise float _1732 = _1731 + _1728;
                precise float _1733 = (-0.0f) - asfloat(uint3(_914, _914, heap_ByteAddressBuffer(_909).Load<uint>(((min(_908, 2147483584u) >> 2u) + 2u) * 4 + 0))).z;
                precise float _1734 = _1733 * _1726;
                precise float _1735 = _1734 + _1725;
                uint _1736 = asuint(_1735);
                precise float _1737 = (-0.0f) - asfloat(uint3(_914, _914, heap_ByteAddressBuffer(_909).Load<uint>(((min((_908 + 16u), 2147483584u) >> 2u) + 2u) * 4 + 0))).z;
                precise float _1738 = _1726 * _1737;
                precise float _1739 = _1738 + _1730;
                uint _1740 = asuint(_1739);
                precise float _1741 = 255.0f * heap_Texture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((_1590 >> 2u) * 4 + 0))), NULL_SLOT)).Load(int3(uint2(_348, _349), 0u)).w;
                precise float _1744 = (-0.0f) - asfloat(uint3(_914, _914, heap_ByteAddressBuffer(_909).Load<uint>(((min((_908 + 32u), 2147483584u) >> 2u) + 2u) * 4 + 0))).z;
                precise float _1745 = _1744 * _1726;
                precise float _1746 = _1745 + _1732;
                uint _1747 = asuint(_1746);
                uint _1750 = 31u & uint(_1741);
                uint _1810;
                if (0u != _1750)
                {
                    uint _32236;
                    if (1u != _1750)
                    {
                        uint _32235;
                        if (2u != _1750)
                        {
                            uint _32234;
                            if (3u != _1750)
                            {
                                uint _32233;
                                if (4u != _1750)
                                {
                                    uint _32232;
                                    if (5u != _1750)
                                    {
                                        uint _32231;
                                        if (6u != _1750)
                                        {
                                            uint _32230;
                                            if (7u != _1750)
                                            {
                                                uint _32229;
                                                if (8u != _1750)
                                                {
                                                    uint _32228;
                                                    if (9u != _1750)
                                                    {
                                                        uint _32227;
                                                        if (10u != _1750)
                                                        {
                                                            uint _32226;
                                                            if (11u != _1750)
                                                            {
                                                                uint _32225;
                                                                if (12u != _1750)
                                                                {
                                                                    uint _32224;
                                                                    if (28u != _1750)
                                                                    {
                                                                        uint _32223;
                                                                        if (29u != _1750)
                                                                        {
                                                                            uint _32222;
                                                                            if (13u != _1750)
                                                                            {
                                                                                uint _32221;
                                                                                if (14u != _1750)
                                                                                {
                                                                                    uint _32220;
                                                                                    if (15u != _1750)
                                                                                    {
                                                                                        uint _32219;
                                                                                        if (16u != _1750)
                                                                                        {
                                                                                            uint _32218;
                                                                                            if (17u != _1750)
                                                                                            {
                                                                                                uint _32217;
                                                                                                if (18u != _1750)
                                                                                                {
                                                                                                    uint _32216;
                                                                                                    if (19u != _1750)
                                                                                                    {
                                                                                                        uint _32215;
                                                                                                        if (20u != _1750)
                                                                                                        {
                                                                                                            uint _32214;
                                                                                                            if (21u != _1750)
                                                                                                            {
                                                                                                                uint _32213;
                                                                                                                if (22u != _1750)
                                                                                                                {
                                                                                                                    uint _32212;
                                                                                                                    if (23u != _1750)
                                                                                                                    {
                                                                                                                        bool _1789 = 24u != _1750;
                                                                                                                        uint _1790 = _1789 ? 33280u : 32832u;
                                                                                                                        bool _1793 = 25u != _1750;
                                                                                                                        bool _1797 = _1789 && _1793;
                                                                                                                        _32212 = _1797 ? ((_1789 && (_1793 && (26u != _1750))) ? (_1797 ? ((_1789 && (_1793 && (27u == _1750))) ? 135184u : 0u) : _1790) : 135168u) : _1790;
                                                                                                                    }
                                                                                                                    else
                                                                                                                    {
                                                                                                                        _32212 = 576u;
                                                                                                                    }
                                                                                                                    _32213 = _32212;
                                                                                                                }
                                                                                                                else
                                                                                                                {
                                                                                                                    _32213 = 1570u;
                                                                                                                }
                                                                                                                _32214 = _32213;
                                                                                                            }
                                                                                                            else
                                                                                                            {
                                                                                                                _32214 = 1058u;
                                                                                                            }
                                                                                                            _32215 = _32214;
                                                                                                        }
                                                                                                        else
                                                                                                        {
                                                                                                            _32215 = 10u;
                                                                                                        }
                                                                                                        _32216 = _32215;
                                                                                                    }
                                                                                                    else
                                                                                                    {
                                                                                                        _32216 = 44u;
                                                                                                    }
                                                                                                    _32217 = _32216;
                                                                                                }
                                                                                                else
                                                                                                {
                                                                                                    _32217 = 12u;
                                                                                                }
                                                                                                _32218 = _32217;
                                                                                            }
                                                                                            else
                                                                                            {
                                                                                                _32218 = 4097u;
                                                                                            }
                                                                                            _32219 = _32218;
                                                                                        }
                                                                                        else
                                                                                        {
                                                                                            _32219 = 3u;
                                                                                        }
                                                                                        _32220 = _32219;
                                                                                    }
                                                                                    else
                                                                                    {
                                                                                        _32220 = 98305u;
                                                                                    }
                                                                                    _32221 = _32220;
                                                                                }
                                                                                else
                                                                                {
                                                                                    _32221 = 32769u;
                                                                                }
                                                                                _32222 = _32221;
                                                                            }
                                                                            else
                                                                            {
                                                                                _32222 = 5u;
                                                                            }
                                                                            _32223 = _32222;
                                                                        }
                                                                        else
                                                                        {
                                                                            _32223 = 8224u;
                                                                        }
                                                                        _32224 = _32223;
                                                                    }
                                                                    else
                                                                    {
                                                                        _32224 = 262144u;
                                                                    }
                                                                    _32225 = _32224;
                                                                }
                                                                else
                                                                {
                                                                    _32225 = 98304u;
                                                                }
                                                                _32226 = _32225;
                                                            }
                                                            else
                                                            {
                                                                _32226 = 32768u;
                                                            }
                                                            _32227 = _32226;
                                                        }
                                                        else
                                                        {
                                                            _32227 = 16384u;
                                                        }
                                                        _32228 = _32227;
                                                    }
                                                    else
                                                    {
                                                        _32228 = 512u;
                                                    }
                                                    _32229 = _32228;
                                                }
                                                else
                                                {
                                                    _32229 = 4096u;
                                                }
                                                _32230 = _32229;
                                            }
                                            else
                                            {
                                                _32230 = 8u;
                                            }
                                            _32231 = _32230;
                                        }
                                        else
                                        {
                                            _32231 = 128u;
                                        }
                                        _32232 = _32231;
                                    }
                                    else
                                    {
                                        _32232 = 16u;
                                    }
                                    _32233 = _32232;
                                }
                                else
                                {
                                    _32233 = 64u;
                                }
                                _32234 = _32233;
                            }
                            else
                            {
                                _32234 = 2u;
                            }
                            _32235 = _32234;
                        }
                        else
                        {
                            _32235 = 4u;
                        }
                        _32236 = _32235;
                    }
                    else
                    {
                        _32236 = 1u;
                    }
                    _1810 = _32236;
                }
                else
                {
                    _1810 = 0u;
                }
                uint _1828 = asuint(asfloat(table_lists.Load<uint>((_107 >> 2u) * 4 + 0)));
                uint _1829 = min(_1828, NULL_SLOT);
                uint _1838 = asuint(asfloat(view_shifts.Load<uint>((min((min(_1828, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                float _1839 = float(int(_348));
                float _1840 = float(int(_349));
                uint _1846 = min(asuint(asfloat(table_lists.Load<uint>((_1603 >> 2u) * 4 + 0))), NULL_SLOT);
                uint _1849 = 68u + _1838;
                float _1857 = asfloat(heap_ByteAddressBuffer(_1829).Load<uint>((min(((_1849 < _1838) ? 68u : _1849), 2147483584u) >> 2u) * 4 + 0));
                uint _1858 = 72u + _1838;
                uint _1866 = 76u + _1838;
                float _1873 = asfloat(heap_ByteAddressBuffer(_1829).Load<uint>((min(((_1866 < _1838) ? 76u : _1866), 2147483584u) >> 2u) * 4 + 0));
                uint _1874 = 80u + _1838;
                float _1881 = asfloat(heap_ByteAddressBuffer(_1829).Load<uint>((min(((_1874 < _1838) ? 80u : _1874), 2147483584u) >> 2u) * 4 + 0));
                uint _1886 = min((((_204 + 1152u) >> 5u) << 2u), 2147483584u);
                precise float _1895 = _1857 + (-1.0f);
                precise float _1896 = asfloat(heap_ByteAddressBuffer(_1829).Load<uint>((min(((_1858 < _1838) ? 72u : _1858), 2147483584u) >> 2u) * 4 + 0)) + (-1.0f);
                uint _1898 = uint(int(_1896));
                uint _1899 = uint(int(_1895));
                precise float _1900 = 0.5f + _1839;
                uint _1901 = (_1839 == _1895) ? 4294967295u : 1u;
                uint _1904 = (int(_349) < int(0u)) ? _349 : 0u;
                uint _1906 = (int(_349) > int(0u)) ? _349 : 0u;
                uint _1908 = (int(_1906) < int(_1898)) ? _1906 : _1898;
                precise float _1911 = 0.5f + _1840;
                precise float _1912 = _1873 * _1900;
                uint _1913 = _1901 + _348;
                uint _1914 = (_1840 == _1896) ? 4294967295u : 1u;
                float _1915 = float(int(_1901));
                precise float _1916 = _1881 * _1911;
                precise float _1917 = _1912 * 2.0f;
                precise float _1918 = _1917 + (-1.0f);
                uint _1920 = (int(_1913) < int(0u)) ? _1913 : 0u;
                uint _1922 = (int(_1913) > int(0u)) ? _1913 : 0u;
                uint _1924 = (int(_1922) < int(_1899)) ? _1922 : _1899;
                uint _1927 = _1914 + _349;
                uint _1929 = (int(_348) < int(0u)) ? _348 : 0u;
                uint _1931 = (int(_348) > int(0u)) ? _348 : 0u;
                uint _1933 = (int(_1931) < int(_1899)) ? _1931 : _1899;
                float _1936 = float(int(_1914));
                precise float _1937 = _1916 * (-2.0f);
                precise float _1938 = _1937 + 1.0f;
                precise float _1939 = _1915 + _1915;
                uint _1941 = (int(_1927) < int(0u)) ? _1927 : 0u;
                uint _1943 = (int(_1927) > int(0u)) ? _1927 : 0u;
                uint _1945 = (int(_1943) < int(_1898)) ? _1943 : _1898;
                precise float _1951 = 0.0f * _1881;
                precise float _1952 = _1951 + _1938;
                precise float _1953 = _1873 * _1939;
                precise float _1954 = _1953 + _1918;
                float4 _1958 = heap_Texture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((_1886 >> 2u) * 4 + 0))), NULL_SLOT)).Load(int3(uint2(_348, _349), 0u));
                uint _1964 = 8u + _1838;
                float _1971 = asfloat(heap_ByteAddressBuffer(_1829).Load<uint>((min(((_1964 < _1838) ? 8u : _1964), 2147483584u) >> 2u) * 4 + 0));
                uint _1972 = 12u + _1838;
                uint _1980 = 16u + _1838;
                float _1987 = asfloat(heap_ByteAddressBuffer(_1829).Load<uint>((min(((_1980 < _1838) ? 16u : _1980), 2147483584u) >> 2u) * 4 + 0));
                uint _1988 = 20u + _1838;
                float _1995 = asfloat(heap_ByteAddressBuffer(_1829).Load<uint>((min(((_1988 < _1838) ? 20u : _1988), 2147483584u) >> 2u) * 4 + 0));
                uint _1996 = 24u + _1838;
                float _2003 = asfloat(heap_ByteAddressBuffer(_1829).Load<uint>((min(((_1996 < _1838) ? 24u : _1996), 2147483584u) >> 2u) * 4 + 0));
                uint _2004 = 28u + _1838;
                float _2011 = asfloat(heap_ByteAddressBuffer(_1829).Load<uint>((min(((_2004 < _1838) ? 28u : _2004), 2147483584u) >> 2u) * 4 + 0));
                uint _2012 = 32u + _1838;
                float _2019 = asfloat(heap_ByteAddressBuffer(_1829).Load<uint>((min(((_2012 < _1838) ? 32u : _2012), 2147483584u) >> 2u) * 4 + 0));
                uint _2020 = 36u + _1838;
                float _2027 = asfloat(heap_ByteAddressBuffer(_1829).Load<uint>((min(((_2020 < _1838) ? 36u : _2020), 2147483584u) >> 2u) * 4 + 0));
                precise float _2028 = (-0.0f) - _1873;
                precise float _2029 = 0.0f * _2028;
                precise float _2030 = _2029 + _1918;
                precise float _2031 = asfloat(heap_ByteAddressBuffer(_1829).Load<uint>((min(((_1972 < _1838) ? 12u : _1972), 2147483584u) >> 2u) * 4 + 0)) + 1.0f;
                precise float _2032 = _2019 * _1952;
                precise float _2034 = _2031 - asfloat(2147483647u & asuint(heap_Texture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((_1603 >> 2u) * 4 + 0))), NULL_SLOT)).Load(int3(uint2(_348, _349), 0u)).x));
                precise float _2035 = _2011 * _1954;
                precise float _2036 = _2035 + _2032;
                precise float _2037 = 1.0f / _2034;
                precise float _2038 = _2027 + _2036;
                precise float _2039 = _1971 * _2037;
                precise float _2040 = _1087 * _2039;
                precise float _2041 = _2040 + 0.0f;
                precise float _2042 = _1088 * _2039;
                precise float _2043 = _2042 + 0.0f;
                precise float _2044 = _1031 * _2039;
                precise float _2045 = _2044 + 0.0f;
                precise float _2046 = _1936 + _1936;
                precise float _2047 = _1995 * _1952;
                precise float _2048 = _968 * _1952;
                precise float _2049 = (-0.0f) - _2046;
                precise float _2050 = _2049 * _1881;
                precise float _2051 = _2050 + _1938;
                precise float _2052 = _1987 * _1954;
                precise float _2053 = _2052 + _2047;
                precise float _2054 = _960 * _1954;
                precise float _2055 = _2054 + _2048;
                precise float _2056 = _1995 * _2051;
                precise float _2057 = _2019 * _2051;
                precise float _2058 = _968 * _2051;
                precise float _2059 = _976 + _2055;
                precise float _2060 = _2003 + _2053;
                precise float _2061 = _1987 * _2030;
                precise float _2062 = _2061 + _2056;
                precise float _2063 = _2011 * _2030;
                precise float _2064 = _2063 + _2057;
                precise float _2065 = _960 * _2030;
                precise float _2066 = _2065 + _2058;
                precise float _2067 = _2003 + _2062;
                precise float _2068 = _976 + _2066;
                precise float _2070 = _2031 - abs(heap_Texture2D_float4(_1846).Load(int3(uint2((int(_1920) > int(_1924)) ? _1920 : _1924, (int(_1904) > int(_1908)) ? _1904 : _1908), 0u)).x);
                precise float _2072 = _2031 - abs(heap_Texture2D_float4(_1846).Load(int3(uint2((int(_1929) > int(_1933)) ? _1929 : _1933, (int(_1941) > int(_1945)) ? _1941 : _1945), 0u)).x);
                precise float _2073 = 255.0f * _1958.x;
                precise float _2074 = 255.0f * _1958.y;
                precise float _2075 = 1.0f / _2070;
                precise float _2076 = 255.0f * _1958.z;
                precise float _2079 = 1.0f / _2072;
                precise float _2081 = _2027 + _2064;
                uint _2083 = (uint(_2074) << 8u) | uint(_2073);
                precise float _2084 = _1971 * _2075;
                precise float _2087 = _1971 * _2079;
                precise float _2088 = (-0.0f) - _2045;
                precise float _2089 = _2084 * _2059;
                precise float _2090 = _2089 + _2088;
                precise float _2094 = (-0.0f) - _2041;
                precise float _2095 = _2087 * _2067;
                precise float _2096 = _2095 + _2094;
                precise float _2097 = _2084 * _2060;
                precise float _2098 = _2097 + _2094;
                precise float _2099 = (-0.0f) - _2043;
                precise float _2100 = _2084 * _2038;
                precise float _2101 = _2100 + _2099;
                precise float _2102 = _2087 * _2068;
                precise float _2103 = _2102 + _2088;
                precise float _2105 = _2090 * _2096;
                precise float _2106 = _2087 * _2081;
                precise float _2107 = _2106 + _2099;
                precise float _2108 = _2101 * _2103;
                precise float _2109 = (-0.0f) - _2105;
                precise float _2110 = _2098 * _2103;
                precise float _2111 = _2110 + _2109;
                precise float _2113 = 0.00024420025874860584735870361328125f * float(4095u & _2083);
                precise float _2114 = _2098 * _2107;
                precise float _2115 = (-0.0f) - _2108;
                precise float _2116 = _2090 * _2107;
                precise float _2117 = _2116 + _2115;
                precise float _2118 = _2111 * _2111;
                precise float _2119 = 0.00024420025874860584735870361328125f * float((((uint(_2076) << 16u) | _2083) >> 12u) & 4095u);
                precise float _2120 = _2113 * 2.0f;
                precise float _2121 = _2120 + (-1.0f);
                precise float _2122 = (-0.0f) - _2114;
                precise float _2123 = _2101 * _2096;
                precise float _2124 = _2123 + _2122;
                precise float _2126 = _2117 * _2117;
                precise float _2127 = _2126 + _2118;
                precise float _2128 = _2119 * 2.0f;
                precise float _2129 = _2128 + (-1.0f);
                precise float _2131 = 1.0f - abs(_2121);
                precise float _2132 = _2124 * _2124;
                precise float _2133 = _2132 + _2127;
                precise float _2136 = _2131 - abs(_2129);
                float _2137 = rsqrt(_2133);
                precise float _2138 = (-0.0f) - _2136;
                float _2144 = clamp(((asuint(_2138) & 2147483647u) == 0u) ? _2138 : max(_2138, _2138), 0.0f, 1.0f);
                precise float _2145 = (-0.0f) - _2144;
                precise float _2148 = _2137 * _2111;
                precise float _2149 = _2137 * _2117;
                precise float _2150 = _2129 + ((0.0f <= _2129) ? _2145 : _2144);
                precise float _2154 = _2137 * _2124;
                precise float _2155 = 1.0f - _1958.w;
                uint _2156 = asuint(_2155);
                float _2157 = asfloat((_1901 != _1914) ? 3212836864u : 1065353216u);
                precise float _2158 = _2157 * _2148;
                precise float _2160 = _2157 * _2149;
                precise float _2161 = _2157 * _2154;
                precise float _2162 = _2158 * _2158;
                precise float _2163 = _2121 + ((0.0f <= _2121) ? _2145 : _2144);
                precise float _2164 = _2150 * _2150;
                precise float _2165 = _2160 * _2160;
                precise float _2166 = _2165 + _2162;
                precise float _2167 = _2163 * _2163;
                precise float _2168 = _2167 + _2164;
                precise float _2169 = _2161 * _2161;
                precise float _2170 = _2169 + _2166;
                precise float _2171 = _2136 * _2136;
                precise float _2172 = _2171 + _2168;
                float _2173 = rsqrt(_2170);
                float _2174 = rsqrt(_2172);
                precise float _2175 = _2150 * _2174;
                uint _2176 = asuint(_2175);
                precise float _2177 = _2173 * _2158;
                uint _2178 = asuint(_2177);
                precise float _2179 = _2163 * _2174;
                precise float _2181 = _2136 * _2174;
                uint _2182 = asuint(_2181);
                precise float _2183 = _2173 * _2160;
                precise float _2184 = _2173 * _2161;
                uint _2973;
                uint _2974;
                uint _2975;
                uint _2976;
                uint _2977;
                uint _2978;
                uint _2979;
                if (0u == (128u & _1810))
                {
                    uint _2199 = 9216u & _1810;
                    float4 _2201 = heap_Texture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((min((((_204 + 1856u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0))), NULL_SLOT)).Load(int3(uint2(_348, _349), 0u));
                    float _2203 = _2201.x;
                    float _2205 = _2201.z;
                    float _2207 = _2201.w;
                    uint _2208 = asuint(_2207);
                    bool _2209 = 0u == _2199;
                    uint _2390;
                    uint _2391;
                    uint _2392;
                    uint _2393;
                    uint _2394;
                    uint _2395;
                    if (_2209)
                    {
                        uint _2210 = 5u & _1810;
                        uint _32190;
                        uint _32192;
                        uint _32194;
                        uint _32196;
                        uint _32198;
                        uint _32200;
                        if (5u != _2210)
                        {
                            uint _2212 = 32769u & _1810;
                            uint _2214 = 4097u & _1810;
                            bool _2215 = 32769u != _2212;
                            bool _2216 = 3u != (3u & _1810);
                            bool _2217 = 4097u != _2214;
                            uint _32189;
                            uint _32191;
                            uint _32193;
                            uint _32195;
                            uint _32197;
                            uint _32199;
                            if (_2215 ? (_2216 ? (!_2217) : true) : true)
                            {
                                _32189 = _2212;
                                _32191 = _1810;
                                _32193 = 0u;
                                _32195 = _2214;
                                _32197 = _1660;
                                _32199 = 0u;
                            }
                            else
                            {
                                uint _2221 = 12u & _1810;
                                bool _2222 = 12u == _2221;
                                uint _2292;
                                uint _2293;
                                if (_2222)
                                {
                                    uint _2285;
                                    if (1u == (1u & (_1810 >> 5u)))
                                    {
                                        precise float _2226 = 255.0f * _2205;
                                        precise float _2227 = 255.0f * _2207;
                                        bool _2232 = 32767u < ((uint(_2227) << 8u) + uint(_2226));
                                        uint _2259;
                                        if (_2232)
                                        {
                                            uint _2238 = asuint(asfloat(table_lists.Load<uint>((_865 >> 2u) * 4 + 0)));
                                            uint _2239 = min(_2238, NULL_SLOT);
                                            uint _2248 = asuint(asfloat(view_shifts.Load<uint>((min((min(_2238, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                                            uint _2249 = 1504u + _2248;
                                            _2259 = asuint(asfloat(heap_ByteAddressBuffer(_2239).Load<uint>((min(((_2249 < _2248) ? 1504u : _2249), 2147483584u) >> 2u) * 4 + 0)));
                                        }
                                        else
                                        {
                                            _2259 = 0u;
                                        }
                                        uint _32211;
                                        if (_2232)
                                        {
                                            _32211 = _2259;
                                        }
                                        else
                                        {
                                            uint _2264 = asuint(asfloat(table_lists.Load<uint>((_865 >> 2u) * 4 + 0)));
                                            uint _2265 = min(_2264, NULL_SLOT);
                                            uint _2274 = asuint(asfloat(view_shifts.Load<uint>((min((min(_2264, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                                            uint _2275 = 1508u + _2274;
                                            _32211 = asuint(asfloat(heap_ByteAddressBuffer(_2265).Load<uint>((min(((_2275 < _2274) ? 1508u : _2275), 2147483584u) >> 2u) * 4 + 0)));
                                        }
                                        _2285 = _32211;
                                    }
                                    else
                                    {
                                        _2285 = 0u;
                                    }
                                    _2292 = (_2215 && (_2216 && (_2217 && (0.0f < _1659)))) ? (16u | _1810) : _1810;
                                    _2293 = _2285;
                                }
                                else
                                {
                                    _2292 = _2221;
                                    _2293 = 0u;
                                }
                                uint _2380;
                                uint _2381;
                                uint _2382;
                                uint _2383;
                                if (_2222)
                                {
                                    _2380 = _2292;
                                    _2381 = _2214;
                                    _2382 = _1660;
                                    _2383 = _2293;
                                }
                                else
                                {
                                    uint _2294 = 10u & _1810;
                                    bool _2295 = 10u == _2294;
                                    uint _2296 = 16u | _1810;
                                    bool _2298 = 0.0f < _1659;
                                    uint _32201;
                                    uint _32202;
                                    uint _32203;
                                    if (_2295)
                                    {
                                        _32201 = _2295 ? ((_2215 && (_2216 && (_2217 && (_2295 && _2298)))) ? (_2295 ? _2296 : _2294) : _1810) : _2294;
                                        _32202 = _2214;
                                        _32203 = _1660;
                                    }
                                    else
                                    {
                                        uint _2305 = 32832u & _1810;
                                        uint _2374;
                                        uint _2375;
                                        uint _2376;
                                        if (32832u != _2305)
                                        {
                                            uint _2307 = 4096u & _1810;
                                            bool _2308 = 0u == _2307;
                                            uint _2349;
                                            uint _2350;
                                            uint _2351;
                                            if (_2308)
                                            {
                                                uint _2309 = 16u & _1810;
                                                bool _2310 = 0u == _2309;
                                                uint _2325;
                                                uint _2326;
                                                uint _2327;
                                                if (_2310)
                                                {
                                                    uint _2311 = 16897u & _1810;
                                                    bool _2313 = 0u == _2311;
                                                    bool _2320 = _2215 && (_2216 && (_2217 && (_2313 && ((0u != _1810) && _2298))));
                                                    _2325 = _2313 ? (_2320 ? _1660 : 0u) : 0u;
                                                    _2326 = _2313 ? (_2320 ? (_2313 ? _2296 : _1810) : _1810) : _1810;
                                                    _2327 = _2311;
                                                }
                                                else
                                                {
                                                    _2325 = _2309;
                                                    _2326 = _2305;
                                                    _2327 = _2214;
                                                }
                                                uint _32208;
                                                uint _32209;
                                                uint _32210;
                                                if (_2310)
                                                {
                                                    _32208 = _2325;
                                                    _32209 = _2326;
                                                    _32210 = _2327;
                                                }
                                                else
                                                {
                                                    bool _2328 = 27u == _1750;
                                                    precise float _2329 = 255.0f * _1659;
                                                    precise float _2343 = 0.066666670143604278564453125f * asfloat(_2328 ? asuint(float((_2328 ? (((_2328 ? uint(asfloat(_2328 ? asuint(_2329) : _2325)) : _2325) >> 4u) & 15u) : _2325) & 255u)) : _2325);
                                                    _32208 = _2328 ? asuint(_2343) : _1660;
                                                    _32209 = _1810;
                                                    _32210 = _2327;
                                                }
                                                _2349 = _32208;
                                                _2350 = _32209;
                                                _2351 = _32210;
                                            }
                                            else
                                            {
                                                _2349 = _2307;
                                                _2350 = _2305;
                                                _2351 = _2214;
                                            }
                                            uint _32205;
                                            uint _32206;
                                            uint _32207;
                                            if (_2308)
                                            {
                                                _32205 = _2349;
                                                _32206 = _2350;
                                                _32207 = _2351;
                                            }
                                            else
                                            {
                                                bool _2354 = 131088u == (131088u & _1810);
                                                precise float _2355 = 255.0f * _1659;
                                                precise float _2369 = 0.066666670143604278564453125f * asfloat(_2354 ? asuint(float((_2354 ? (((_2354 ? uint(asfloat(_2354 ? asuint(_2355) : 0u)) : 0u) >> 4u) & 15u) : 0u) & 255u)) : 0u);
                                                _32205 = _2354 ? asuint(_2369) : 0u;
                                                _32206 = _1810;
                                                _32207 = _2351;
                                            }
                                            _2374 = _32205;
                                            _2375 = _32206;
                                            _2376 = _32207;
                                        }
                                        else
                                        {
                                            _2374 = 0u;
                                            _2375 = _1810;
                                            _2376 = _2214;
                                        }
                                        _32201 = _2375;
                                        _32202 = _2376;
                                        _32203 = _2374;
                                    }
                                    _2380 = _32201;
                                    _2381 = _32202;
                                    _2382 = _32203;
                                    _2383 = 0u;
                                }
                                _32189 = _2380;
                                _32191 = _2380;
                                _32193 = _2382;
                                _32195 = _2381;
                                _32197 = _2382;
                                _32199 = _2383;
                            }
                            _32190 = _32189;
                            _32192 = _32191;
                            _32194 = _32193;
                            _32196 = _32195;
                            _32198 = _32197;
                            _32200 = _32199;
                        }
                        else
                        {
                            _32190 = _2210;
                            _32192 = _1810;
                            _32194 = 0u;
                            _32196 = _1658;
                            _32198 = _1660;
                            _32200 = 0u;
                        }
                        _2390 = _32190;
                        _2391 = _32192;
                        _2392 = _32194;
                        _2393 = _32196;
                        _2394 = _32198;
                        _2395 = _32200;
                    }
                    else
                    {
                        _2390 = asuint(_2179);
                        _2391 = _1810;
                        _2392 = asuint(_1653.y);
                        _2393 = _1658;
                        _2394 = _1660;
                        _2395 = _2199;
                    }
                    uint _32140;
                    uint _32142;
                    uint _32144;
                    uint _32146;
                    uint _32148;
                    uint _32150;
                    uint _32152;
                    if (_2209)
                    {
                        _32140 = _2391;
                        _32142 = _950;
                        _32144 = _2392;
                        _32146 = _2395;
                        _32148 = _1108;
                        _32150 = _1106;
                        _32152 = _1104;
                    }
                    else
                    {
                        precise float _2409 = _1857 * _380;
                        precise float _2410 = _2409 + _381;
                        uint _2411 = uint(_2410);
                        uint _2419 = (1u << (_2411 & 31u)) & asuint(heap_Buffer_float4(min(asuint(asfloat(table_lists.Load<uint>((min((((_204 + 160u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0))), NULL_SLOT)).Load(min((_2411 >> 5u), 134217727u)).x);
                        uint _2420 = 8192u & _2391;
                        bool _2422 = 0u != _2419;
                        bool _2423 = 0u == _2420;
                        uint _2857;
                        uint _2858;
                        uint _2859;
                        uint _2860;
                        uint _2861;
                        uint _2862;
                        uint _2863;
                        uint _2864;
                        uint _2865;
                        uint _2866;
                        uint _2867;
                        uint _2868;
                        if (_2423)
                        {
                            uint _32165;
                            uint _32166;
                            uint _32168;
                            uint _32169;
                            uint _32170;
                            uint _32171;
                            uint _32172;
                            uint _32173;
                            uint _32174;
                            uint _32175;
                            uint _32176;
                            if (1u == (1u & (_2391 >> 10u)))
                            {
                                uint _2431 = asuint(asfloat(table_lists.Load<uint>((_865 >> 2u) * 4 + 0)));
                                uint _2432 = min(_2431, NULL_SLOT);
                                uint _2441 = asuint(asfloat(view_shifts.Load<uint>((min((min(_2431, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                                precise float _2442 = 255.0f * _2201.y;
                                precise float _2443 = 255.0f * _2203;
                                precise float _2444 = 255.0f * _949;
                                uint _2445 = uint(_2442);
                                uint _2453 = ((_2445 << 8u) & 1792u) | uint(_2443);
                                uint _2456 = 1500u + _2441;
                                uint _2466 = (0u == (8u & _2445)) ? asuint(_2205) : 0u;
                                bool _2467 = 2047u != _2453;
                                uint _2667;
                                uint _2668;
                                uint _2669;
                                uint _2670;
                                uint _2671;
                                uint _2672;
                                uint _2673;
                                uint _2674;
                                uint _2675;
                                uint _2676;
                                uint _2677;
                                uint _2678;
                                if (_2467)
                                {
                                    uint _2477 = asuint(asfloat(table_lists.Load<uint>((min((((_204 + 480u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                                    uint _2478 = min(_2477, NULL_SLOT);
                                    uint _2487 = asuint(asfloat(view_shifts.Load<uint>((min((min(_2477, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                                    uint _2488 = _2453 * 32u;
                                    uint _2489 = _2488 + _2487;
                                    uint _2493 = min(((_2489 < _2487) ? _2488 : _2489), 2147483584u) >> 2u;
                                    float3 _2503 = asfloat(uint3(heap_ByteAddressBuffer(_2478).Load<uint>(_2493 * 4 + 0), heap_ByteAddressBuffer(_2478).Load<uint>((_2493 + 1u) * 4 + 0), heap_ByteAddressBuffer(_2478).Load<uint>((_2493 + 2u) * 4 + 0)));
                                    float _2504 = _2503.x;
                                    float _2505 = _2503.y;
                                    float _2506 = _2503.z;
                                    uint _2507 = _2488 + 12u;
                                    uint _2508 = _2507 + _2487;
                                    uint _2512 = min(((_2508 < _2487) ? _2507 : _2508), 2147483584u) >> 2u;
                                    float3 _2522 = asfloat(uint3(heap_ByteAddressBuffer(_2478).Load<uint>(_2512 * 4 + 0), heap_ByteAddressBuffer(_2478).Load<uint>((_2512 + 1u) * 4 + 0), heap_ByteAddressBuffer(_2478).Load<uint>((_2512 + 2u) * 4 + 0)));
                                    float _2523 = _2522.x;
                                    uint _2524 = asuint(_2523);
                                    float _2525 = _2522.y;
                                    uint _2526 = asuint(_2525);
                                    float _2527 = _2522.z;
                                    uint _2528 = asuint(_2527);
                                    precise float _2529 = _2505 * _2525;
                                    precise float _2530 = _2504 * _2523;
                                    precise float _2531 = _2530 + _2529;
                                    precise float _2532 = _2506 * _2527;
                                    precise float _2533 = _2532 + _2531;
                                    precise float _2534 = (-0.0f) - _2525;
                                    precise float _2535 = _2534 * _2533;
                                    precise float _2536 = _2535 + _2505;
                                    precise float _2537 = (-0.0f) - _2523;
                                    precise float _2538 = _2537 * _2533;
                                    precise float _2539 = _2538 + _2504;
                                    precise float _2540 = (-0.0f) - _2527;
                                    precise float _2541 = _2540 * _2533;
                                    precise float _2542 = _2541 + _2506;
                                    precise float _2543 = _2536 * _2536;
                                    precise float _2544 = _2539 * _2539;
                                    precise float _2545 = _2544 + _2543;
                                    precise float _2546 = _2542 * _2542;
                                    precise float _2547 = _2546 + _2545;
                                    float _2548 = rsqrt(_2547);
                                    precise float _2549 = _2536 * _2548;
                                    uint _2550 = asuint(_2549);
                                    precise float _2551 = _2542 * _2548;
                                    uint _2552 = asuint(_2551);
                                    precise float _2553 = _2504 * _2527;
                                    precise float _2554 = _2539 * _2548;
                                    uint _2555 = asuint(_2554);
                                    precise float _2556 = _2506 * _2525;
                                    precise float _2557 = (-0.0f) - _2553;
                                    precise float _2558 = _2506 * _2523;
                                    precise float _2559 = _2558 + _2557;
                                    precise float _2560 = (-0.0f) - _2556;
                                    precise float _2561 = _2505 * _2527;
                                    precise float _2562 = _2561 + _2560;
                                    precise float _2563 = _2505 * _2523;
                                    precise float _2564 = _2559 * _2559;
                                    precise float _2565 = (-0.0f) - _2563;
                                    precise float _2566 = _2504 * _2525;
                                    precise float _2567 = _2566 + _2565;
                                    precise float _2568 = _2562 * _2562;
                                    precise float _2569 = _2568 + _2564;
                                    precise float _2570 = _2567 * _2567;
                                    precise float _2571 = _2570 + _2569;
                                    float _2572 = rsqrt(_2571);
                                    precise float _2573 = _2572 * _2562;
                                    uint _2574 = asuint(_2573);
                                    precise float _2575 = _2572 * _2559;
                                    uint _2576 = asuint(_2575);
                                    precise float _2577 = _2572 * _2567;
                                    uint _2578 = asuint(_2577);
                                    uint _32177;
                                    uint _32178;
                                    uint _32179;
                                    uint _32180;
                                    uint _32181;
                                    uint _32182;
                                    uint _32183;
                                    uint _32184;
                                    uint _32185;
                                    uint _32186;
                                    uint _32187;
                                    uint _32188;
                                    if (1.0f > _2205)
                                    {
                                        precise float _2580 = 1.0f - _2205;
                                        uint _2590 = asuint(asfloat(table_lists.Load<uint>((min((((_204 + 2112u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                                        bool _2592 = (_2590 >> 31u) != 0u;
                                        uint _2596 = min((_2592 ? HEAP_VIEW_SLOT : _2590), NULL_SLOT);
                                        uint _2600 = min(((_2592 ? (_2590 << 4u) : 0u) + 48u), 2147483584u) >> 2u;
                                        float4 _2608 = asfloat(uint4(_914, _914, heap_ByteAddressBuffer(_2596).Load<uint>((_2600 + 2u) * 4 + 0), heap_ByteAddressBuffer(_2596).Load<uint>((_2600 + 3u) * 4 + 0)));
                                        float _2609 = _2608.z;
                                        float _2610 = _2608.w;
                                        precise float _2625 = _2610 * asfloat(_2392);
                                        precise float _2627 = _2610 * asfloat(_2393);
                                        float4 _2630 = heap_Texture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((min((((_204 + 704u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0))), NULL_SLOT)).SampleLevel(_63, float2(_2625, _2627), 0.0f);
                                        precise float _2634 = _2630.y * 2.0f;
                                        precise float _2635 = _2634 + (-1.0f);
                                        precise float _2636 = _2630.x * 2.0f;
                                        precise float _2637 = _2636 + (-1.0f);
                                        precise float _2638 = _2609 * _2635;
                                        precise float _2639 = _2609 * _2637;
                                        precise float _2640 = _2575 * _2638;
                                        precise float _2641 = _2573 * _2638;
                                        precise float _2642 = _2577 * _2638;
                                        precise float _2643 = _2549 * _2639;
                                        precise float _2644 = _2643 + _2640;
                                        precise float _2645 = _2554 * _2639;
                                        precise float _2646 = _2645 + _2641;
                                        precise float _2647 = _2551 * _2639;
                                        precise float _2648 = _2647 + _2642;
                                        precise float _2649 = _2580 * _2644;
                                        precise float _2650 = _2649 + _1105;
                                        precise float _2651 = _2580 * _2646;
                                        precise float _2652 = _2651 + _1107;
                                        precise float _2653 = _2580 * _2648;
                                        precise float _2654 = _2653 + _1103;
                                        precise float _2655 = _2650 * _2650;
                                        precise float _2656 = _2652 * _2652;
                                        precise float _2657 = _2656 + _2655;
                                        precise float _2658 = _2654 * _2654;
                                        precise float _2659 = _2658 + _2657;
                                        float _2660 = rsqrt(_2659);
                                        precise float _2661 = _2660 * _2650;
                                        precise float _2663 = _2660 * _2652;
                                        precise float _2665 = _2660 * _2654;
                                        _32177 = _2555;
                                        _32178 = _2552;
                                        _32179 = _2524;
                                        _32180 = _2526;
                                        _32181 = _2528;
                                        _32182 = asuint(_2663);
                                        _32183 = asuint(_2661);
                                        _32184 = asuint(_2665);
                                        _32185 = _2550;
                                        _32186 = _2574;
                                        _32187 = _2578;
                                        _32188 = _2576;
                                    }
                                    else
                                    {
                                        _32177 = _2555;
                                        _32178 = _2552;
                                        _32179 = _2524;
                                        _32180 = _2526;
                                        _32181 = _2528;
                                        _32182 = _1108;
                                        _32183 = _1106;
                                        _32184 = _1104;
                                        _32185 = _2550;
                                        _32186 = _2574;
                                        _32187 = _2578;
                                        _32188 = _2576;
                                    }
                                    _2667 = _32177;
                                    _2668 = _32178;
                                    _2669 = _32179;
                                    _2670 = _32180;
                                    _2671 = _32181;
                                    _2672 = _32182;
                                    _2673 = _32183;
                                    _2674 = _32184;
                                    _2675 = _32185;
                                    _2676 = _32186;
                                    _2677 = _32187;
                                    _2678 = _32188;
                                }
                                else
                                {
                                    _2667 = 1065353216u;
                                    _2668 = 0u;
                                    _2669 = 0u;
                                    _2670 = 0u;
                                    _2671 = 1065353216u;
                                    _2672 = _1108;
                                    _2673 = _1106;
                                    _2674 = _1104;
                                    _2675 = 0u;
                                    _2676 = 0u;
                                    _2677 = 0u;
                                    _2678 = 1065353216u;
                                }
                                float _2679 = asfloat(_2673);
                                precise float _2680 = _2175 - _2679;
                                float _2682 = asfloat(_2672);
                                precise float _2683 = asfloat(_2390) - _2682;
                                float _2684 = asfloat(_2674);
                                precise float _2685 = _2181 - _2684;
                                float _2686 = asfloat(_2466);
                                precise float _2689 = _2155 * _2680;
                                precise float _2690 = _2689 + _2679;
                                precise float _2691 = _2155 * _2683;
                                precise float _2692 = _2691 + _2682;
                                precise float _2693 = _2155 * _2685;
                                precise float _2694 = _2693 + _2684;
                                precise float _2695 = _2690 * _2690;
                                precise float _2696 = _2692 * _2692;
                                precise float _2697 = _2696 + _2695;
                                precise float _2698 = _2694 * _2694;
                                precise float _2699 = _2698 + _2697;
                                float _2700 = rsqrt(_2699);
                                precise float _2701 = _2692 * _2700;
                                precise float _2703 = _2690 * _2700;
                                precise float _2705 = _2694 * _2700;
                                uint _2841;
                                uint _2842;
                                uint _2843;
                                uint _2844;
                                uint _2845;
                                if ((0.01960784383118152618408203125f < _2686) ? (!_2467) : true)
                                {
                                    _2841 = _2466;
                                    _2842 = 1u | _2391;
                                    _2843 = _1108;
                                    _2844 = _1106;
                                    _2845 = _1104;
                                }
                                else
                                {
                                    precise float _2711 = asfloat(_2393) * 2.0f;
                                    precise float _2712 = _2711 + (-1.0f);
                                    precise float _2714 = asfloat(_2392) * 2.0f;
                                    precise float _2715 = _2714 + (-1.0f);
                                    precise float _2717 = _2712 * asfloat(_2678);
                                    precise float _2718 = _2712 * _2712;
                                    precise float _2720 = _2712 * asfloat(_2676);
                                    precise float _2722 = _2712 * asfloat(_2677);
                                    precise float _2724 = _2715 * asfloat(_2675);
                                    precise float _2725 = _2724 + _2717;
                                    precise float _2726 = _2715 * _2715;
                                    precise float _2727 = _2726 + _2718;
                                    precise float _2729 = _2715 * asfloat(_2667);
                                    precise float _2730 = _2729 + _2720;
                                    precise float _2732 = _2715 * asfloat(_2668);
                                    precise float _2733 = _2732 + _2722;
                                    precise float _2734 = _2725 * _2725;
                                    uint _2744 = asuint(asfloat(table_lists.Load<uint>((min((((_204 + 2112u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                                    bool _2746 = (_2744 >> 31u) != 0u;
                                    uint _2750 = min((_2746 ? HEAP_VIEW_SLOT : _2744), NULL_SLOT);
                                    uint _2754 = min(((_2746 ? (_2744 << 4u) : 0u) + 80u), 2147483584u) >> 2u;
                                    float3 _2764 = asfloat(uint3(heap_ByteAddressBuffer(_2750).Load<uint>(_2754 * 4 + 0), heap_ByteAddressBuffer(_2750).Load<uint>((_2754 + 1u) * 4 + 0), heap_ByteAddressBuffer(_2750).Load<uint>((_2754 + 2u) * 4 + 0)));
                                    float _2766 = _2764.y;
                                    precise float _2768 = _2730 * _2730;
                                    precise float _2769 = _2768 + _2734;
                                    precise float _2770 = _2733 * _2733;
                                    precise float _2771 = _2770 + _2769;
                                    precise float _2772 = sqrt(_2727) * _2764.x;
                                    precise float _2776 = (-0.0f) - rsqrt(_2771);
                                    float _2777 = asfloat(_2670);
                                    precise float _2778 = (-0.0f) - _2777;
                                    precise float _2779 = _2725 * _2776;
                                    precise float _2780 = _2779 + _2778;
                                    float _2781 = asfloat(_2669);
                                    precise float _2782 = (-0.0f) - _2781;
                                    precise float _2783 = _2730 * _2776;
                                    precise float _2784 = _2783 + _2782;
                                    float _2785 = asfloat(_2671);
                                    precise float _2786 = (-0.0f) - _2785;
                                    precise float _2787 = _2733 * _2776;
                                    precise float _2788 = _2787 + _2786;
                                    precise float _2789 = _2764.z * log2(clamp(_2772, 0.0f, 1.0f));
                                    precise float _2790 = _2766 * _2780;
                                    precise float _2791 = _2790 + _2777;
                                    precise float _2792 = _2766 * _2784;
                                    precise float _2793 = _2792 + _2781;
                                    precise float _2794 = _2766 * _2788;
                                    precise float _2795 = _2794 + _2785;
                                    float _2796 = exp2(_2789);
                                    precise float _2797 = _2777 - _2791;
                                    precise float _2798 = _2781 - _2793;
                                    precise float _2799 = _2797 * _2796;
                                    precise float _2800 = _2799 + _2791;
                                    precise float _2801 = _2785 - _2795;
                                    precise float _2802 = _2798 * _2796;
                                    precise float _2803 = _2802 + _2793;
                                    precise float _2804 = _2800 * _2800;
                                    precise float _2805 = _2801 * _2796;
                                    precise float _2806 = _2805 + _2795;
                                    precise float _2807 = _2803 * _2803;
                                    precise float _2808 = _2807 + _2804;
                                    precise float _2809 = _2806 * _2806;
                                    precise float _2810 = _2809 + _2808;
                                    float _2811 = rsqrt(_2810);
                                    precise float _2812 = (-0.0f) - _1105;
                                    precise float _2813 = _2800 * _2811;
                                    precise float _2814 = _2813 + _2812;
                                    precise float _2815 = (-0.0f) - _1107;
                                    precise float _2816 = _2803 * _2811;
                                    precise float _2817 = _2816 + _2815;
                                    precise float _2818 = _2806 * _2811;
                                    precise float _2819 = _2818 + _1124;
                                    precise float _2820 = _2686 * _2814;
                                    precise float _2821 = _2820 + _1105;
                                    precise float _2822 = _2686 * _2817;
                                    precise float _2823 = _2822 + _1107;
                                    precise float _2824 = _2686 * _2819;
                                    precise float _2825 = _2824 + _1103;
                                    precise float _2826 = _2821 * _2821;
                                    precise float _2827 = _2823 * _2823;
                                    precise float _2828 = _2827 + _2826;
                                    precise float _2829 = _2825 * _2825;
                                    precise float _2830 = _2829 + _2828;
                                    float _2831 = rsqrt(_2830);
                                    precise float _2835 = _2831 * _2823;
                                    precise float _2837 = _2831 * _2821;
                                    precise float _2839 = _2831 * _2825;
                                    _2841 = asuint(_2831);
                                    _2842 = 2053u | _2391;
                                    _2843 = asuint(_2835);
                                    _2844 = asuint(_2837);
                                    _2845 = asuint(_2839);
                                }
                                _32165 = asuint(_2701);
                                _32166 = _2842;
                                _32168 = _2841;
                                _32169 = (uint(_2444) >> 6u) & 1u;
                                _32170 = _2156;
                                _32171 = asuint(asfloat(heap_ByteAddressBuffer(_2432).Load<uint>((min(((_2456 < _2441) ? 1500u : _2456), 2147483584u) >> 2u) * 4 + 0)));
                                _32172 = asuint(_2705);
                                _32173 = asuint(_2703);
                                _32174 = _2843;
                                _32175 = _2844;
                                _32176 = _2845;
                            }
                            else
                            {
                                _32165 = _2390;
                                _32166 = _2391;
                                _32168 = _950;
                                _32169 = 0u;
                                _32170 = 0u;
                                _32171 = 0u;
                                _32172 = _2182;
                                _32173 = _2176;
                                _32174 = _1108;
                                _32175 = _1106;
                                _32176 = _1104;
                            }
                            _2857 = _32165;
                            _2858 = _32166;
                            _2859 = 0u;
                            _2860 = _32168;
                            _2861 = _32169;
                            _2862 = _32170;
                            _2863 = _32171;
                            _2864 = _32172;
                            _2865 = _32173;
                            _2866 = _32174;
                            _2867 = _32175;
                            _2868 = _32176;
                        }
                        else
                        {
                            _2857 = _2390;
                            _2858 = _2391;
                            _2859 = _2392;
                            _2860 = _950;
                            _2861 = _2420;
                            _2862 = _2394;
                            _2863 = _2395;
                            _2864 = _2182;
                            _2865 = _2176;
                            _2866 = _1108;
                            _2867 = _1106;
                            _2868 = _1104;
                        }
                        uint _2918;
                        uint _2919;
                        uint _2920;
                        uint _2921;
                        uint _2922;
                        uint _2923;
                        uint _2924;
                        uint _2925;
                        uint _2926;
                        uint _2927;
                        uint _2928;
                        uint _2929;
                        if (_2423)
                        {
                            _2918 = _2857;
                            _2919 = _2858;
                            _2920 = _2859;
                            _2921 = _2860;
                            _2922 = _2861;
                            _2923 = _2862;
                            _2924 = _2863;
                            _2925 = _2864;
                            _2926 = _2865;
                            _2927 = _2866;
                            _2928 = _2867;
                            _2929 = _2868;
                        }
                        else
                        {
                            precise float _2869 = 255.0f * _2203;
                            uint _2870 = 16u | _2858;
                            uint _2871 = uint(_2869);
                            uint _2873 = 127u & _2871;
                            uint _2875 = (_2871 & 128u) | _2419;
                            bool _2876 = 0u != _2875;
                            precise float _2878 = 255.0f * asfloat(_2860);
                            uint _2886 = _2876 ? (((_2876 ? uint(asfloat(_2876 ? asuint(_2878) : _2875)) : _2875) >> 6u) & 1u) : 0u;
                            uint _32153;
                            uint _32154;
                            uint _32155;
                            uint _32156;
                            uint _32157;
                            uint _32158;
                            uint _32159;
                            uint _32160;
                            uint _32161;
                            uint _32162;
                            uint _32163;
                            uint _32164;
                            if (_2422)
                            {
                                precise float _2888 = asfloat(_2865) - _1105;
                                precise float _2890 = asfloat(_2857) - _1107;
                                precise float _2892 = asfloat(_2864) - _1103;
                                float _2893 = asfloat(_2422 ? _2156 : 0u);
                                precise float _2894 = _2888 * _2893;
                                precise float _2895 = _2894 + _1105;
                                precise float _2896 = _2890 * _2893;
                                precise float _2897 = _2896 + _1107;
                                precise float _2898 = _2892 * _2893;
                                precise float _2899 = _2898 + _1103;
                                precise float _2900 = _2895 * _2895;
                                precise float _2901 = _2897 * _2897;
                                precise float _2902 = _2901 + _2900;
                                precise float _2903 = _2899 * _2899;
                                precise float _2904 = _2903 + _2902;
                                float _2905 = rsqrt(_2904);
                                precise float _2907 = _2897 * _2905;
                                precise float _2909 = _2895 * _2905;
                                precise float _2911 = _2899 * _2905;
                                _32153 = asuint(_2907);
                                _32154 = _2870;
                                _32155 = _2208;
                                _32156 = asuint(_2905);
                                _32157 = _2886;
                                _32158 = _2156;
                                _32159 = _2873;
                                _32160 = asuint(_2911);
                                _32161 = asuint(_2909);
                                _32162 = _1108;
                                _32163 = _1106;
                                _32164 = _1104;
                            }
                            else
                            {
                                _32153 = _2857;
                                _32154 = _2870;
                                _32155 = _2208;
                                _32156 = _2860;
                                _32157 = _2886;
                                _32158 = 0u;
                                _32159 = _2873;
                                _32160 = _2864;
                                _32161 = _2865;
                                _32162 = _1108;
                                _32163 = _1106;
                                _32164 = _1104;
                            }
                            _2918 = _32153;
                            _2919 = _32154;
                            _2920 = _32155;
                            _2921 = _32156;
                            _2922 = _32157;
                            _2923 = _32158;
                            _2924 = _32159;
                            _2925 = _32160;
                            _2926 = _32161;
                            _2927 = _32162;
                            _2928 = _32163;
                            _2929 = _32164;
                        }
                        uint _32139;
                        uint _32141;
                        uint _32143;
                        uint _32145;
                        uint _32147;
                        uint _32149;
                        uint _32151;
                        if ((0u != _2922) ? (!(0u != ((_2919 & 1024u) | _2419))) : true)
                        {
                            _32139 = _2919;
                            _32141 = _2921;
                            _32143 = _2920;
                            _32145 = _2924;
                            _32147 = _2927;
                            _32149 = _2928;
                            _32151 = _2929;
                        }
                        else
                        {
                            float _2938 = asfloat(_2928);
                            precise float _2939 = asfloat(_2926) - _2938;
                            float _2941 = asfloat(_2927);
                            precise float _2942 = asfloat(_2918) - _2941;
                            float _2944 = asfloat(_2929);
                            precise float _2945 = asfloat(_2925) - _2944;
                            float _2946 = asfloat(_2923);
                            precise float _2947 = _2939 * _2946;
                            precise float _2948 = _2947 + _2938;
                            precise float _2949 = _2942 * _2946;
                            precise float _2950 = _2949 + _2941;
                            precise float _2951 = _2945 * _2946;
                            precise float _2952 = _2951 + _2944;
                            precise float _2953 = _2948 * _2948;
                            precise float _2954 = _2950 * _2950;
                            precise float _2955 = _2954 + _2953;
                            precise float _2956 = _2952 * _2952;
                            precise float _2957 = _2956 + _2955;
                            float _2958 = rsqrt(_2957);
                            precise float _2960 = _2950 * _2958;
                            precise float _2962 = _2948 * _2958;
                            precise float _2964 = _2952 * _2958;
                            _32139 = _2919;
                            _32141 = asuint(_2958);
                            _32143 = _2920;
                            _32145 = _2924;
                            _32147 = asuint(_2960);
                            _32149 = asuint(_2962);
                            _32151 = asuint(_2964);
                        }
                        _32140 = _32139;
                        _32142 = _32141;
                        _32144 = _32143;
                        _32146 = _32145;
                        _32148 = _32147;
                        _32150 = _32149;
                        _32152 = _32151;
                    }
                    _2973 = _32140;
                    _2974 = _32142;
                    _2975 = _32144;
                    _2976 = _32146;
                    _2977 = _32148;
                    _2978 = _32150;
                    _2979 = _32152;
                }
                else
                {
                    _2973 = _1810;
                    _2974 = _950;
                    _2975 = _1660;
                    _2976 = 0u;
                    _2977 = _1108;
                    _2978 = _1106;
                    _2979 = _1104;
                }
                precise float _2980 = _1420.x - _1422;
                precise float _2981 = _1427 * _2980;
                precise float _2982 = _2981 + _1422;
                uint _3016;
                uint _3017;
                if (_1440)
                {
                    uint _2988 = asuint(asfloat(table_lists.Load<uint>((_394 >> 2u) * 4 + 0)));
                    bool _2990 = (_2988 >> 31u) != 0u;
                    uint _2994 = min((_2990 ? HEAP_VIEW_SLOT : _2988), NULL_SLOT);
                    uint _2998 = min(((_2990 ? (_2988 << 4u) : 0u) + 192u), 2147483584u) >> 2u;
                    float2 _3005 = asfloat(uint2(heap_ByteAddressBuffer(_2994).Load<uint>(_2998 * 4 + 0), heap_ByteAddressBuffer(_2994).Load<uint>((_2998 + 1u) * 4 + 0)));
                    float _3007 = _3005.y;
                    precise float _3008 = _3005.x - _3007;
                    precise float _3010 = _1427 * _3008;
                    precise float _3011 = _3010 + _3007;
                    precise float _3012 = _3011 - _2982;
                    precise float _3013 = _1439 * _3012;
                    precise float _3014 = _3013 + _2982;
                    _3016 = asuint(_3014);
                    _3017 = asuint(_3008);
                }
                else
                {
                    _3016 = asuint(_2982);
                    _3017 = _2974;
                }
                precise float _3018 = _1739 * _1105;
                float _3019 = asfloat(_2975);
                precise float _3021 = _1735 * _1107;
                precise float _3022 = _3021 + _3018;
                precise float _3023 = _1746 * _1103;
                precise float _3024 = _3023 + _3022;
                uint _7911;
                uint _7912;
                uint _7913;
                uint _7914;
                uint _7915;
                uint _7916;
                uint _7917;
                bool _31176;
                bool _32240;
                if (countbits(WaveActiveBallot((0.0f == _3019) ? (!(0.0f >= _3024)) : true).x) != 0u)
                {
                    precise float _3041 = _2177 * asfloat(_2978);
                    bool _3044 = 0.0f < _3019;
                    precise float _3046 = _2183 * asfloat(_2977);
                    precise float _3047 = _3046 + _3041;
                    precise float _3049 = 0.5f * _1089;
                    precise float _3051 = _2184 * asfloat(_2979);
                    precise float _3052 = _3051 + _3047;
                    precise float _3053 = 0.004999999888241291046142578125f * _3049;
                    precise float _3055 = _3053 + 0.0f;
                    precise float _3057 = _3052 * _3052;
                    uint _3061 = asuint(heap_Texture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((_269 >> 2u) * 4 + 0))), NULL_SLOT)).Load(int3(uint2(_348, _349), 0u)).y);
                    precise float _3062 = (-0.0f) - _3057;
                    precise float _3063 = _3062 * _3057;
                    precise float _3064 = _3063 + 1.0f;
                    uint _3070 = asuint(asfloat(table_lists.Load<uint>((_1669 >> 2u) * 4 + 0)));
                    bool _3072 = (_3070 >> 31u) != 0u;
                    uint _3076 = min((_3072 ? HEAP_VIEW_SLOT : _3070), NULL_SLOT);
                    uint _3080 = min(((_3072 ? (_3070 << 4u) : 0u) + 256u), 2147483584u) >> 2u;
                    float2 _3087 = asfloat(uint2(heap_ByteAddressBuffer(_3076).Load<uint>(_3080 * 4 + 0), heap_ByteAddressBuffer(_3076).Load<uint>((_3080 + 1u) * 4 + 0)));
                    float _3088 = _3087.x;
                    uint _3090 = 7u & _3061;
                    bool _3092 = 5u != _3090;
                    bool _3098 = 1u == (3u & _3061);
                    float _3099 = asfloat((_3044 && ((0u == (3104u & _2973)) && _3092)) ? 1000593162u : 981668463u);
                    precise float _3100 = _1548 * _3099;
                    precise float _3101 = _3100 + _3099;
                    uint _3103 = _3098 ? 0u : asuint(_3055);
                    precise float _3104 = clamp(_3064, 0.0f, 1.0f) * _3101;
                    uint _3105 = asuint(_3104);
                    float _3113 = (((_3105 | _3103) & 2147483647u) == 0u) ? asfloat(_3105 & _3103) : max(_3104, asfloat(_3103));
                    precise float _3114 = _1107 * _3113;
                    precise float _3115 = _3114 + _1095;
                    uint _3116 = asuint(_3115);
                    precise float _3117 = _1105 * _3113;
                    precise float _3118 = _3117 + _1097;
                    uint _3119 = asuint(_3118);
                    precise float _3120 = _1103 * _3113;
                    precise float _3121 = _3120 + _1091;
                    uint _3122 = asuint(_3121);
                    uint _3123 = _1440 ? 16u : 32u;
                    uint _3241;
                    uint _3242;
                    if (_3088 <= _1089)
                    {
                        uint _3129 = asuint(asfloat(table_lists.Load<uint>((_865 >> 2u) * 4 + 0)));
                        uint _3130 = min(_3129, NULL_SLOT);
                        uint _3139 = asuint(asfloat(view_shifts.Load<uint>((min((min(_3129, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                        uint _3140 = 1532u + _3139;
                        uint _3150 = 1536u + _3139;
                        uint _3160 = 1520u + _3139;
                        precise float _3174 = 0.3333333432674407958984375f * float(asuint(asfloat(heap_ByteAddressBuffer(_3130).Load<uint>((min(((_3150 < _3139) ? 1536u : _3150), 2147483584u) >> 2u) * 4 + 0))) + _349);
                        precise float _3176 = 0.3333333432674407958984375f * float(asuint(asfloat(heap_ByteAddressBuffer(_3130).Load<uint>((min(((_3140 < _3139) ? 1532u : _3140), 2147483584u) >> 2u) * 4 + 0))) + _348);
                        float _3177 = frac(_3174);
                        float _3179 = (_3177 >= 1.0f) ? 0.999999940395355224609375f : _3177;
                        precise float _3181 = (-0.0f) - _3174;
                        precise float _3183 = (-0.0f) - _3179;
                        float _3185 = frac(_3176);
                        float _3187 = (_3185 >= 1.0f) ? 0.999999940395355224609375f : _3185;
                        precise float _3188 = (-0.0f) - _3176;
                        precise float _3190 = 3.0f * ((_3174 >= _3181) ? _3179 : _3183);
                        precise float _3192 = (-0.0f) - _3187;
                        precise float _3194 = 3.0f * _3190;
                        precise float _3195 = 3.0f * ((_3176 >= _3188) ? _3187 : _3192);
                        precise float _3196 = _3195 + _3194;
                        uint _3198 = asuint(asfloat(heap_ByteAddressBuffer(_3130).Load<uint>((min(((_3160 < _3139) ? 1520u : _3160), 2147483584u) >> 2u) * 4 + 0))) + uint(int(_3196));
                        uint _3206 = uint((954437177ull * uint64_t(_3198)) >> 32ull) >> 1u;
                        uint _3209 = _3198 - ((_3206 << 3u) + _3206);
                        bool _3210 = 0u != _3209;
                        precise float _3227 = 0.100000001490116119384765625f * asfloat(_3210 ? asuint(float((_3210 ? ((407331666u >> ((_3210 ? (28u & (_3210 ? ((_3209 << 2u) + 28u) : 1063675494u)) : 1063675494u) & 31u)) & 15u) : 1063675494u) & 255u)) : 1063675494u);
                        precise float _3231 = _3087.y - _3088;
                        precise float _3232 = _1089 - _3088;
                        precise float _3233 = 1.0f / _3231;
                        precise float _3234 = _3232 * _3233;
                        float _3235 = clamp(_3234, 0.0f, 1.0f);
                        _3241 = ((asfloat(_3210 ? asuint(_3227) : 1063675494u) > _3235) ? 0u : 128u) | _3123;
                        _3242 = asuint(_3235);
                    }
                    else
                    {
                        _3241 = _3123;
                        _3242 = asuint(_3101);
                    }
                    bool _3243 = 0.0f > _3024;
                    uint _3392;
                    uint _3393;
                    uint _3394;
                    if (_3044 ? (_3092 ? (!_3243) : true) : true)
                    {
                        _3392 = _3116;
                        _3393 = _3119;
                        _3394 = _3122;
                    }
                    else
                    {
                        uint _3317;
                        if (0u == _3090)
                        {
                            uint _3257 = asuint(asfloat(table_lists.Load<uint>((min((((_204 + 608u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                            uint _3258 = min(_3257, NULL_SLOT);
                            uint _3267 = asuint(asfloat(view_shifts.Load<uint>((min((min(_3257, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                            uint _3269 = (((uint(_1628) << 8u) | uint(_1629)) * 48u) + 12u;
                            uint _3270 = _3269 + _3267;
                            uint _3287 = asuint(asfloat(table_lists.Load<uint>((min((((_204 + 96u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                            uint _3288 = min(_3287, NULL_SLOT);
                            uint _3297 = asuint(asfloat(view_shifts.Load<uint>((min((min(_3287, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                            uint _3300 = ((asuint(asfloat(heap_ByteAddressBuffer(_3258).Load<uint>((min(((_3270 < _3267) ? _3269 : _3270), 2147483584u) >> 2u) * 4 + 0))) >> 16u) * 32u) + 24u;
                            uint _3301 = _3300 + _3297;
                            _3317 = (_3044 && (_3092 && (_3243 && (1u == (1u & (asuint(asfloat(heap_ByteAddressBuffer(_3288).Load<uint>((min(((_3301 < _3297) ? _3300 : _3301), 2147483584u) >> 2u) * 4 + 0))) >> 20u)))))) ? 4294967295u : 0u;
                        }
                        else
                        {
                            _3317 = 0u;
                        }
                        uint _32136;
                        uint _32137;
                        uint _32138;
                        if (4294967295u == _3317)
                        {
                            _32136 = _3116;
                            _32137 = _3119;
                            _32138 = _3122;
                        }
                        else
                        {
                            uint _3379;
                            if (0u != _2976)
                            {
                                uint _3332 = asuint(asfloat(table_lists.Load<uint>((min((((_204 + 640u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                                uint _3333 = min(_3332, NULL_SLOT);
                                uint _3342 = asuint(asfloat(view_shifts.Load<uint>((min((min(_3332, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                                precise float _3343 = 1.0f - _3019;
                                uint _3345 = _2976 * 48u;
                                uint _3346 = _3345 + 36u;
                                uint _3347 = _3346 + _3342;
                                uint _3355 = _3345 + 40u;
                                uint _3356 = _3355 + _3342;
                                float _3363 = asfloat(heap_ByteAddressBuffer(_3333).Load<uint>((min(((_3356 < _3342) ? _3355 : _3356), 2147483584u) >> 2u) * 4 + 0));
                                uint _3364 = _3345 + 44u;
                                uint _3365 = _3364 + _3342;
                                precise float _3373 = asfloat(heap_ByteAddressBuffer(_3333).Load<uint>((min(((_3347 < _3342) ? _3346 : _3347), 2147483584u) >> 2u) * 4 + 0)) * log2(_3343);
                                precise float _3374 = asfloat(heap_ByteAddressBuffer(_3333).Load<uint>((min(((_3365 < _3342) ? _3364 : _3365), 2147483584u) >> 2u) * 4 + 0)) - _3363;
                                precise float _3376 = exp2(_3373) * _3374;
                                precise float _3377 = _3376 + _3363;
                                _3379 = asuint(_3377);
                            }
                            else
                            {
                                _3379 = _3098 ? 1022739087u : 1036831949u;
                            }
                            precise float _3380 = (-0.0f) - _1107;
                            float _3381 = asfloat(_3379);
                            precise float _3382 = _3380 * _3381;
                            precise float _3383 = _3382 + _1095;
                            precise float _3385 = (-0.0f) - _1105;
                            precise float _3386 = _3385 * _3381;
                            precise float _3387 = _3386 + _1097;
                            precise float _3389 = _1124 * _3381;
                            precise float _3390 = _3389 + _1091;
                            _32136 = asuint(_3383);
                            _32137 = asuint(_3387);
                            _32138 = asuint(_3390);
                        }
                        _3392 = _32136;
                        _3393 = _32137;
                        _3394 = _32138;
                    }
                    uint _3395 = _209 & 65535u;
                    uint _3403 = uint((uint64_t(_205) | (uint64_t(_3395) << 32ull)) >> 8ull);
                    uint4 _3404 = WaveActiveBallot(true);
                    precise float _3407 = (-140.0f) + _1089;
                    float _3409 = asfloat(_1109 ? asuint(_1171) : 0u);
                    precise float _3410 = _443 + _3409;
                    uint _3411 = asuint(_3410);
                    uint _3412 = WaveReadLaneAt(_3403, firstbitlow(_3404.x));
                    precise float _3413 = 0.01666666753590106964111328125f * _3407;
                    float _3415 = clamp(_3413, 0.0f, 1.0f);
                    float _3416 = abs(_3024);
                    uint _3418 = asuint(_3416);
                    uint64_t _3434 = uint64_t(_3412) << 8ull;
                    precise float _3438 = (-2.0f) * _3415;
                    precise float _3439 = _3438 + 3.0f;
                    uint _3440 = uint(_3434) | 48u;
                    precise float _3441 = 1.0f / ((((1036831949u | _3418) & 2147483647u) == 0u) ? asfloat(1036831949u & _3418) : max(0.100000001490116119384765625f, _3416));
                    uint _3446 = min(((_3440 >> 16u) | ((uint(_3434 >> 32ull) & 255u) << 16u)), 2097151u);
                    uint _3449 = min((_3446 << 3u), 2147483584u) >> 2u;
                    float2 _3456 = asfloat(uint2(0u, 0u));
                    uint _3459 = asuint(_3456.x);
                    uint _3469 = min((_210 + _3459), NULL_SLOT);
                    uint _3479 = 1u;
                    precise float _3480 = _3415 * _3439;
                    uint _3487 = countbits((WaveGetLaneIndex() >= 32u) ? 4294967295u : ((1u << (WaveGetLaneIndex() & 31u)) - 1u));
                    precise float _3488 = _3415 * _3480;
                    precise float _3489 = 0.20000000298023223876953125f * _3441;
                    precise float _3491 = _3489 + _3409;
                    precise float _3492 = _3488 * (-5.0f);
                    precise float _3494 = _3492 + 8.5f;
                    precise float _3496 = _3491 + _3494;
                    uint _3497 = 516u | _3241;
                    bool _3499 = int(_3479) > int(0u);
                    precise float _3500 = ((((981668463u | _3411) & 2147483647u) == 0u) ? asfloat(981668463u & _3411) : max(0.001000000047497451305389404296875f, _3410)) + _3496;
                    uint4 _3501 = WaveActiveBallot(_3499);
                    uint _3502 = _3501.x;
                    uint _7012;
                    uint _7013;
                    uint _7014;
                    uint _7015;
                    uint _7016;
                    uint _7017;
                    uint _7018;
                    bool _31178;
                    bool _32239;
                    if (_3499)
                    {
                        // site 0 (console E 0x1d10, X 0x2c20): the walk is a host ray query of scene0; the root load before
                        // it (header +48) is the constant 1. The header comment says what each value is.
                        {
                            float3 rq_origin = float3(asfloat(_3392), asfloat(_3393), asfloat(_3394));
                            float3 rq_direction = float3(_1735, _1739, _1746);
                            float rq_tmin = max(_3500, 0.0f);
                            float rq_tmax = asfloat(1166016512u);
                            bool rq_hit = false;
                            float rq_t = 0.0f;
                            float2 rq_bary = 0.0f.xx;
                            bool rq_front = false;
                            uint rq_count = 0u;
                            if ((rq_tmin < rq_tmax) && !isnan(_3500) && !any(isnan(rq_origin)) && !any(isnan(rq_direction)))
                            {
                                RayQuery<RAY_FLAG_ACCEPT_FIRST_HIT_AND_END_SEARCH | RAY_FLAG_SKIP_PROCEDURAL_PRIMITIVES> rq;
                                RayDesc rq_ray = { rq_origin, rq_tmin, rq_direction, rq_tmax };
                                rq.TraceRayInline(scene0, _3497, 0xA0u, rq_ray);
                                while (rq.Proceed())
                                {
                                    // the walk's stop (console 0x2b44): the lane leaves where 65535u > its count of passes fails
                                    if (!(65535u > rq_count))
                                    {
                                        rq.Abort();
                                        break;
                                    }
                                    rq_count = rq_count + 1u;
                                    // a non-opaque candidate: the body decides; its commit ends the walk (accept-first)
                                    if ((rq.CandidateType() == CANDIDATE_NON_OPAQUE_TRIANGLE) && site0_commits(rq.CandidateTriangleRayT(),
                                        rq.CandidateInstanceID(), rq.CandidateInstanceContributionToHitGroupIndex(), rq.CandidateGeometryIndex(), _204, _1735, _3392, _1746, _3394, _1739, _3393, _64))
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
                            _7012 = rq_hit ? asuint(rq_bary.y) : 0u; // v18 BaryJ
                            _7013 = rq_hit ? asuint(rq_bary.x) : 0u; // v19 BaryI
                            _7014 = rq_hit ? asuint(rq_t) : 1166016512u; // v26 CommittedTOrEntry
                            _7015 = rq_hit ? 1u : 0u; // v27 Hit
                            _7016 = rq_hit ? 1u : 0u; // v28 Instance
                            _7017 = rq_count; // v32 count
                            _7018 = _3242; // the walk's scratch: its value at E
                            _32239 = false; // as at a walk left normally
                            _31178 = true; // as at a walk left normally
                        }
                    }
                    else
                    {
                        _7012 = 0u;
                        _7013 = 0u;
                        _7014 = 1166016512u;
                        _7015 = 0u;
                        _7016 = 0u;
                        _7017 = 0u;
                        _7018 = _3242;
                        _32239 = false;
                        _31178 = true;
                    }
                    uint _31996;
                    uint _31998;
                    uint _32000;
                    uint _32002;
                    uint _32004;
                    uint _32006;
                    uint _32008;
                    bool _32264;
                    if (_31178)
                    {
                        bool _7022 = 0u != _7015;
                        bool _7024 = 65534u < _7017;
                        bool _7026 = 0u != (_7022 ? ((4u > (4u & _7015)) ? 1u : 2u) : 0u);
                        uint _7296;
                        uint _7298;
                        uint _7299;
                        uint _7300;
                        uint _7301;
                        uint _7302;
                        if (_7024 ? false : (!_7026))
                        {
                            _7296 = 3296329728u;
                            _7298 = 0u;
                            _7299 = 0u;
                            _7300 = 0u;
                            _7301 = 0u;
                            _7302 = 0u;
                        }
                        else
                        {
                            uint64_t _7033 = uint64_t(_7016 >> 3u) << 6ull;
                            uint _7034 = uint(_7033);
                            uint _7037 = _7034 + (_205 & 4294967040u);
                            bool _7038 = _7037 < _7034;
                            bool _7044 = 0u != _7016;
                            uint _7045 = 52u | _7037;
                            uint _7048 = ((((_3395 & 255u) + uint(_7033 >> 32ull)) + uint(_7024 ? _7038 : (_7026 && _7038))) & 255u) << 16u;
                            uint _7050 = min(((_7045 >> 16u) | _7048), 2097151u);
                            uint _7053 = min((_7050 << 3u), 2147483584u) >> 2u;
                            float2 _7060 = asfloat(uint2(0u, 0u));
                            uint _7063 = asuint(_7060.x);
                            uint _7073 = min((_210 + _7063), NULL_SLOT);
                            uint _7080 = rt_contribution;
                            bool _7085 = _7044 ? (!_7022) : true;
                            bool _7087 = _7024 ? _7085 : (_7026 ? _7085 : true);
                            uint _7183;
                            if (_7087)
                            {
                                _7183 = 0u;
                            }
                            else
                            {
                                uint _7088 = 60u | _7037;
                                uint _7092 = min(((_7088 >> 16u) | _7048), 2097151u);
                                uint _7095 = min((_7092 << 3u), 2147483584u) >> 2u;
                                float2 _7102 = asfloat(uint2(0u, 0u));
                                uint _7105 = asuint(_7102.x);
                                uint _7115 = min((_210 + _7105), NULL_SLOT);
                                uint _7122 = 0u;
                                uint64_t _7126 = uint64_t(_7015 >> 3u) << 6ull;
                                uint64_t _7131 = uint64_t(asuint(asfloat(_7122))) << 8ull;
                                uint _7132 = uint(_7131);
                                uint _7135 = _7132 + uint(_7126);
                                bool _7138 = _7044 && (_7022 && (_7135 < _7132));
                                uint _7144 = 48u | _7135;
                                uint _7149 = min(((_7144 >> 16u) | ((((uint(_7131 >> 32ull) + uint(_7126 >> 32ull)) + uint(_7024 ? _7138 : (_7026 && _7138))) & 255u) << 16u)), 2097151u);
                                uint _7152 = min((_7149 << 3u), 2147483584u) >> 2u;
                                float2 _7159 = asfloat(uint2(0u, 0u));
                                uint _7162 = asuint(_7159.x);
                                uint _7172 = min((_210 + _7162), NULL_SLOT);
                                _7183 = asuint(asfloat((rt_geometry << 8u))) >> 8u;
                            }
                            uint _7184 = _7183 + (16383u & asuint(asfloat(_7080)));
                            uint _32013;
                            uint _32014;
                            uint _32015;
                            uint _32016;
                            uint _32018;
                            if (_7087)
                            {
                                _32013 = _7014;
                                _32014 = _7012;
                                _32015 = _7184;
                                _32016 = 4294967295u;
                                _32018 = _7013;
                            }
                            else
                            {
                                uint _7185 = 60u | _7037;
                                uint _7186 = 7u & _7015;
                                uint _7189 = min(((_7185 >> 16u) | _7048), 2097151u);
                                uint _7192 = min((_7189 << 3u), 2147483584u) >> 2u;
                                float2 _7199 = asfloat(uint2(0u, 0u));
                                uint _7202 = asuint(_7199.x);
                                uint _7212 = min((_210 + _7202), NULL_SLOT);
                                uint _7219 = 0u;
                                uint64_t _7227 = uint64_t(_7015 >> 3u) << 6ull;
                                bool _7232 = _7044 && (_7022 && (2u > _7186));
                                uint _7235 = (_7024 ? _7232 : (_7026 && _7232)) ? ((_7186 << 2u) + 52u) : 52u;
                                uint _7236 = _7235 + uint(_7227);
                                bool _7239 = _7044 && (_7022 && (_7236 < _7235));
                                uint64_t _7245 = uint64_t(asuint(asfloat(_7219))) << 8ull;
                                uint _7249 = _7236 + uint(_7245);
                                bool _7252 = _7044 && (_7022 && (_7249 < _7236));
                                uint _7262 = min(((_7249 >> 16u) | (((((uint(_7227 >> 32ull) + uint(_7024 ? _7239 : (_7026 && _7239))) + uint(_7245 >> 32ull)) + uint(_7024 ? _7252 : (_7026 && _7252))) & 255u) << 16u)), 2097151u);
                                uint _7265 = min((_7262 << 3u), 2147483584u) >> 2u;
                                float2 _7272 = asfloat(uint2(0u, 0u));
                                uint _7275 = asuint(_7272.x);
                                uint _7285 = min((_210 + _7275), NULL_SLOT);
                                _32013 = _7014;
                                _32014 = _7012;
                                _32015 = _7184;
                                _32016 = asuint(asfloat(rt_primitive));
                                _32018 = _7013;
                            }
                            _7296 = _32013;
                            _7298 = _32014;
                            _7299 = _32015;
                            _7300 = _32016;
                            _7301 = 4294967295u;
                            _7302 = _32018;
                        }
                        uint _31995;
                        uint _31997;
                        uint _31999;
                        uint _32001;
                        uint _32003;
                        uint _32005;
                        uint _32007;
                        if (4294967295u == _7301)
                        {
                            uint _7307 = min((((_204 + 256u) >> 5u) << 2u), 2147483584u);
                            uint _7312 = asuint(asfloat(table_lists.Load<uint>((_7307 >> 2u) * 4 + 0)));
                            uint _7313 = min(_7312, NULL_SLOT);
                            uint _7322 = asuint(asfloat(view_shifts.Load<uint>((min((min(_7312, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                            uint _7327 = asuint(asfloat(table_lists.Load<uint>((_865 >> 2u) * 4 + 0)));
                            uint _7328 = min(_7327, NULL_SLOT);
                            uint _7337 = asuint(asfloat(view_shifts.Load<uint>((min((min(_7327, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                            uint _7338 = _7299 * 116u;
                            uint _7339 = _7338 + 8u;
                            uint _7340 = _7339 + _7322;
                            uint _7349 = _7338 + _7322;
                            uint _7358 = 1808u + _7337;
                            uint _7901;
                            uint _7902;
                            if (asuint(asfloat(heap_ByteAddressBuffer(_7328).Load<uint>((min(((_7358 < _7337) ? 1808u : _7358), 2147483584u) >> 2u) * 4 + 0))) == asuint(asfloat(heap_ByteAddressBuffer(_7313).Load<uint>((min(((_7340 < _7322) ? _7339 : _7340), 2147483584u) >> 2u) * 4 + 0))))
                            {
                                uint _7373 = asuint(asfloat(table_lists.Load<uint>((_7307 >> 2u) * 4 + 0)));
                                uint _7374 = min(_7373, NULL_SLOT);
                                uint _7383 = asuint(asfloat(view_shifts.Load<uint>((min((min(_7373, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                                uint _7384 = _7338 + 4u;
                                uint _7385 = _7384 + _7383;
                                uint _32010;
                                uint _32012;
                                if (0u == (8u & asuint(asfloat(heap_ByteAddressBuffer(_7374).Load<uint>((min(((_7385 < _7383) ? _7384 : _7385), 2147483584u) >> 2u) * 4 + 0)))))
                                {
                                    uint _7400 = asuint(asfloat(table_lists.Load<uint>((_7307 >> 2u) * 4 + 0)));
                                    uint _7401 = min(_7400, NULL_SLOT);
                                    uint _7410 = asuint(asfloat(view_shifts.Load<uint>((min((min(_7400, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                                    uint _7411 = _7338 + 20u;
                                    uint _7412 = _7411 + _7410;
                                    uint _7420 = asuint(asfloat(heap_ByteAddressBuffer(_7401).Load<uint>((min(((_7412 < _7410) ? _7411 : _7412), 2147483584u) >> 2u) * 4 + 0)));
                                    bool _7421 = 0u == _7420;
                                    uint _7490;
                                    uint _7491;
                                    uint _7492;
                                    uint _7493;
                                    uint _7494;
                                    if (_7421)
                                    {
                                        uint _7426 = asuint(asfloat(table_lists.Load<uint>((_7307 >> 2u) * 4 + 0)));
                                        uint _7427 = min(_7426, NULL_SLOT);
                                        uint _7436 = asuint(asfloat(view_shifts.Load<uint>((min((min(_7426, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                                        uint _7437 = _7338 + 88u;
                                        uint _7439 = _7437 + _7436;
                                        uint _7447 = asuint(asfloat(heap_ByteAddressBuffer(_7427).Load<uint>((min(((_7439 < _7436) ? _7437 : _7439), 2147483584u) >> 2u) * 4 + 0)));
                                        uint _7449 = _7447 >> 9u;
                                        uint _7452 = _7447 >> 18u;
                                        float _7463 = float(510u & _7452);
                                        float _7465 = exp2(float(int((_7447 >> 27u) - 24u)));
                                        precise float _7470 = float(510u & _7449) * _7465;
                                        precise float _7471 = float(510u & _7447) * _7465;
                                        precise float _7473 = _7463 * _7465;
                                        uint _7474 = (1u == (1u & _7452)) ? 3212836864u : 1065353216u;
                                        precise float _7476 = asfloat((1u == (1u & _7449)) ? 3212836864u : 1065353216u) * _7470;
                                        precise float _7478 = asfloat((1u == (1u & _7447)) ? 3212836864u : 1065353216u) * _7471;
                                        precise float _7481 = asfloat(_7474) * _7473;
                                        precise float _7482 = _7476 * _7476;
                                        precise float _7483 = _7478 * _7478;
                                        precise float _7484 = _7483 + _7482;
                                        precise float _7485 = _7481 * _7481;
                                        precise float _7486 = _7485 + _7484;
                                        _7490 = asuint(_7478);
                                        _7491 = asuint(clamp(sqrt(_7486), 0.0f, 1.0f));
                                        _7492 = _7474;
                                        _7493 = asuint(_7471);
                                        _7494 = asuint(_7463);
                                    }
                                    else
                                    {
                                        _7490 = _7298;
                                        _7491 = 1065353216u;
                                        _7492 = _7420;
                                        _7493 = _7299;
                                        _7494 = _7300;
                                    }
                                    uint _32009;
                                    uint _32011;
                                    if (_7421)
                                    {
                                        _32009 = _7491;
                                        _32011 = _7018;
                                    }
                                    else
                                    {
                                        uint _7499 = asuint(asfloat(table_lists.Load<uint>((_7307 >> 2u) * 4 + 0)));
                                        uint _7500 = min(_7499, NULL_SLOT);
                                        uint _7509 = asuint(asfloat(view_shifts.Load<uint>((min((min(_7499, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                                        float _7510 = asfloat(_7302);
                                        precise float _7511 = 1.0f - _7510;
                                        float _7512 = asfloat(_7490);
                                        precise float _7513 = _7511 - _7512;
                                        uint _7514 = _7493 * 116u;
                                        uint _7515 = _7514 + 12u;
                                        uint _7516 = _7515 + _7509;
                                        uint _7525 = _7514 + 24u;
                                        uint _7526 = _7525 + _7509;
                                        uint _7534 = asuint(asfloat(heap_ByteAddressBuffer(_7500).Load<uint>((min(((_7526 < _7509) ? _7525 : _7526), 2147483584u) >> 2u) * 4 + 0)));
                                        uint _7535 = asuint(asfloat(heap_ByteAddressBuffer(_7500).Load<uint>((min(((_7516 < _7509) ? _7515 : _7516), 2147483584u) >> 2u) * 4 + 0))) << 5u;
                                        bool _7536 = int(0u) > int(_7534);
                                        uint _7690;
                                        uint _7691;
                                        uint _7692;
                                        uint _7693;
                                        uint _7694;
                                        if (_7536)
                                        {
                                            uint _7538 = min((_7535 >> 5u), TITLE_LIMIT);
                                            uint _7539 = min(_7538, NULL_SLOT);
                                            uint _7543 = min((min(_7538, 2097151u) << 2u), 2147483584u);
                                            uint _7550 = min(asuint(asfloat(view_shifts.Load<uint>((_7543 >> 2u) * 4 + 0))), 2147483584u) >> 2u;
                                            float2 _7557 = asfloat(uint2(heap_ByteAddressBuffer(NonUniformResourceIndex(_7539)).Load<uint>(_7550 * 4 + 0), heap_ByteAddressBuffer(NonUniformResourceIndex(_7539)).Load<uint>((_7550 + 1u) * 4 + 0)));
                                            uint _7565 = ((asuint(_7557.x) << 4u) & 2097136u) | 12u;
                                            uint _7567 = (_7494 << 2u) + _7565;
                                            uint _7572 = asuint(asfloat(view_shifts.Load<uint>((_7543 >> 2u) * 4 + 0)));
                                            uint _7573 = _7567 + _7572;
                                            uint _7581 = asuint(asfloat(heap_ByteAddressBuffer(NonUniformResourceIndex(_7539)).Load<uint>((min(((_7573 < _7572) ? _7567 : _7573), 2147483584u) >> 2u) * 4 + 0)));
                                            uint _7589 = asuint(asfloat(view_shifts.Load<uint>((_7543 >> 2u) * 4 + 0)));
                                            uint _7590 = 12u + (32752u & (_7581 >> 17u));
                                            uint _7591 = _7590 + _7589;
                                            uint _7595 = min(((_7591 < _7589) ? _7590 : _7591), 2147483584u) >> 2u;
                                            float2 _7602 = asfloat(uint2(heap_ByteAddressBuffer(NonUniformResourceIndex(_7539)).Load<uint>(_7595 * 4 + 0), heap_ByteAddressBuffer(NonUniformResourceIndex(_7539)).Load<uint>((_7595 + 1u) * 4 + 0)));
                                            uint _7616 = (_7565 + (asuint(_7557.y) << 2u)) + ((((asuint(_7602.x) << 2u) & 65536u) | (65535u & asuint(_7602.y))) << 1u);
                                            uint _7619 = _7616 + (254u & (_7581 << 1u));
                                            uint _7620 = 2147483644u & _7619;
                                            uint _7626 = asuint(asfloat(view_shifts.Load<uint>((_7543 >> 2u) * 4 + 0)));
                                            uint _7627 = _7620 + _7626;
                                            uint _7635 = asuint(asfloat(heap_ByteAddressBuffer(NonUniformResourceIndex(_7539)).Load<uint>((min(((_7627 < _7626) ? _7620 : _7627), 2147483584u) >> 2u) * 4 + 0)));
                                            uint _7642 = _7616 + (254u & (_7581 >> 6u));
                                            uint _7645 = 2147483644u & _7642;
                                            uint _7650 = asuint(asfloat(view_shifts.Load<uint>((_7543 >> 2u) * 4 + 0)));
                                            uint _7651 = _7645 + _7650;
                                            uint _7659 = asuint(asfloat(heap_ByteAddressBuffer(NonUniformResourceIndex(_7539)).Load<uint>((min(((_7651 < _7650) ? _7645 : _7651), 2147483584u) >> 2u) * 4 + 0)));
                                            uint _7666 = _7616 + (254u & (_7581 >> 13u));
                                            uint _7668 = 2147483644u & _7666;
                                            uint _7674 = asuint(asfloat(view_shifts.Load<uint>((_7543 >> 2u) * 4 + 0)));
                                            uint _7675 = _7668 + _7674;
                                            uint _7683 = asuint(asfloat(heap_ByteAddressBuffer(NonUniformResourceIndex(_7539)).Load<uint>((min(((_7675 < _7674) ? _7668 : _7675), 2147483584u) >> 2u) * 4 + 0)));
                                            uint _7685 = _7683 >> 16u;
                                            uint _7687 = 1u & (_7666 >> 1u);
                                            _7690 = _7687;
                                            _7691 = (1u == (1u & (_7619 >> 1u))) ? (_7635 >> 16u) : (65535u & _7635);
                                            _7692 = _7685;
                                            _7693 = (1u == _7687) ? _7685 : (65535u & _7683);
                                            _7694 = (1u == (1u & (_7642 >> 1u))) ? (_7659 >> 16u) : (65535u & _7659);
                                        }
                                        else
                                        {
                                            _7690 = _7535;
                                            _7691 = _7494;
                                            _7692 = _7534;
                                            _7693 = _3392;
                                            _7694 = 0u;
                                        }
                                        uint _7718;
                                        uint _7719;
                                        uint _7720;
                                        if (_7536)
                                        {
                                            _7718 = _7691;
                                            _7719 = _7693;
                                            _7720 = _7694;
                                        }
                                        else
                                        {
                                            uint _7698 = (2147483647u & _7692) + ((_7691 << 1u) + _7691);
                                            uint _7701 = min(min((_7690 >> 5u), TITLE_LIMIT), NULL_SLOT);
                                            _7718 = asuint(heap_Buffer_float4(NonUniformResourceIndex(_7701)).Load(min(_7698, 134217727u)).x);
                                            _7719 = asuint(heap_Buffer_float4(NonUniformResourceIndex(_7701)).Load(min((2u + _7698), 134217727u)).x);
                                            _7720 = asuint(heap_Buffer_float4(NonUniformResourceIndex(_7701)).Load(min((1u + _7698), 134217727u)).x);
                                        }
                                        uint _7725 = asuint(asfloat(table_lists.Load<uint>((_7307 >> 2u) * 4 + 0)));
                                        uint _7726 = min(_7725, NULL_SLOT);
                                        uint _7735 = asuint(asfloat(view_shifts.Load<uint>((min((min(_7725, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                                        uint _7737 = _7514 + 28u;
                                        uint _7738 = _7737 + _7735;
                                        uint _7742 = min(((_7738 < _7735) ? _7737 : _7738), 2147483584u) >> 2u;
                                        float2 _7749 = asfloat(uint2(heap_ByteAddressBuffer(_7726).Load<uint>(_7742 * 4 + 0), heap_ByteAddressBuffer(_7726).Load<uint>((_7742 + 1u) * 4 + 0)));
                                        uint _7751 = asuint(_7749.x);
                                        uint _7753 = asuint(_7749.y);
                                        uint _7759 = min(min(((_7492 << 5u) >> 5u), TITLE_LIMIT), NULL_SLOT);
                                        uint _7765 = asuint(heap_Buffer_float4(NonUniformResourceIndex(_7759)).Load(min((1u + ((_7718 + _7751) * _7753)), 134217727u)).x);
                                        uint _7768 = _7765 >> 9u;
                                        uint _7769 = _7765 >> 18u;
                                        float _7781 = exp2(float(int((_7765 >> 27u) - 24u)));
                                        precise float _7788 = _7781 * float(510u & _7765);
                                        precise float _7789 = _7781 * float(510u & _7768);
                                        precise float _7791 = _7781 * float(510u & _7769);
                                        precise float _7793 = _7788 * asfloat((1u == (1u & _7765)) ? 3212836864u : 1065353216u);
                                        precise float _7795 = asfloat((1u == (1u & _7768)) ? 3212836864u : 1065353216u) * _7789;
                                        precise float _7797 = asfloat((1u == (1u & _7769)) ? 3212836864u : 1065353216u) * _7791;
                                        precise float _7798 = _7513 * _7793;
                                        precise float _7799 = _7798 + 0.0f;
                                        precise float _7800 = _7513 * _7795;
                                        precise float _7801 = _7800 + 0.0f;
                                        precise float _7803 = _7513 * _7797;
                                        precise float _7804 = _7803 + 0.0f;
                                        uint _7808 = asuint(heap_Buffer_float4(NonUniformResourceIndex(_7759)).Load(min((1u + ((_7720 + _7751) * _7753)), 134217727u)).x);
                                        uint _7811 = _7808 >> 18u;
                                        uint _7812 = _7808 >> 9u;
                                        float _7824 = exp2(float(int((_7808 >> 27u) - 24u)));
                                        precise float _7832 = _7824 * float(510u & _7808);
                                        precise float _7833 = _7824 * float(510u & _7812);
                                        precise float _7834 = _7824 * float(510u & _7811);
                                        precise float _7837 = _7832 * asfloat((1u == (1u & _7808)) ? 3212836864u : 1065353216u);
                                        precise float _7839 = asfloat((1u == (1u & _7812)) ? 3212836864u : 1065353216u) * _7833;
                                        precise float _7841 = asfloat((1u == (1u & _7811)) ? 3212836864u : 1065353216u) * _7834;
                                        precise float _7843 = _7510 * _7837;
                                        precise float _7844 = _7843 + _7799;
                                        precise float _7845 = _7510 * _7839;
                                        precise float _7846 = _7845 + _7801;
                                        precise float _7847 = _7510 * _7841;
                                        precise float _7848 = _7847 + _7804;
                                        uint _7852 = asuint(heap_Buffer_float4(NonUniformResourceIndex(_7759)).Load(min((1u + ((_7719 + _7751) * _7753)), 134217727u)).x);
                                        uint _7854 = _7852 >> 9u;
                                        uint _7856 = _7852 >> 18u;
                                        float _7868 = exp2(float(int((_7852 >> 27u) - 24u)));
                                        precise float _7873 = _7868 * float(510u & _7854);
                                        precise float _7874 = _7868 * float(510u & _7852);
                                        precise float _7875 = _7868 * float(510u & _7856);
                                        precise float _7878 = asfloat((1u == (1u & _7854)) ? 3212836864u : 1065353216u) * _7873;
                                        precise float _7880 = _7874 * asfloat((1u == (1u & _7852)) ? 3212836864u : 1065353216u);
                                        precise float _7882 = asfloat((1u == (1u & _7856)) ? 3212836864u : 1065353216u) * _7875;
                                        precise float _7883 = _7512 * _7878;
                                        precise float _7884 = _7883 + _7846;
                                        precise float _7885 = _7512 * _7880;
                                        precise float _7886 = _7885 + _7844;
                                        precise float _7887 = _7512 * _7882;
                                        precise float _7888 = _7887 + _7848;
                                        precise float _7889 = 20.0f * _7884;
                                        precise float _7891 = 20.0f * _7886;
                                        precise float _7892 = 20.0f * _7888;
                                        precise float _7893 = _7889 * _7889;
                                        precise float _7894 = _7891 * _7891;
                                        precise float _7895 = _7894 + _7893;
                                        precise float _7896 = _7892 * _7892;
                                        precise float _7897 = _7896 + _7895;
                                        _32009 = asuint(clamp(sqrt(_7897), 0.0f, 1.0f));
                                        _32011 = asuint(_7824);
                                    }
                                    _32010 = _32009;
                                    _32012 = _32011;
                                }
                                else
                                {
                                    _32010 = 1065353216u;
                                    _32012 = _7018;
                                }
                                _7901 = _32010;
                                _7902 = _32012;
                            }
                            else
                            {
                                _7901 = 0u;
                                _7902 = _7018;
                            }
                            bool _7904 = 3u == (23u & asuint(asfloat(heap_ByteAddressBuffer(_7313).Load<uint>((min(((_7349 < _7322) ? _7338 : _7349), 2147483584u) >> 2u) * 4 + 0))));
                            _31995 = _7012;
                            _31997 = _7013;
                            _31999 = _7296;
                            _32001 = 0u;
                            _32003 = uint(_7904);
                            _32005 = _7904 ? 0u : _7901;
                            _32007 = _7902;
                        }
                        else
                        {
                            _31995 = _7012;
                            _31997 = _7013;
                            _31999 = _7296;
                            _32001 = 1065353216u;
                            _32003 = 0u;
                            _32005 = 0u;
                            _32007 = _7018;
                        }
                        _31996 = _31995;
                        _31998 = _31997;
                        _32000 = _31999;
                        _32002 = _32001;
                        _32004 = _32003;
                        _32006 = _32005;
                        _32008 = _32007;
                        _32264 = true;
                    }
                    else
                    {
                        _31996 = _914;
                        _31998 = _914;
                        _32000 = _914;
                        _32002 = _914;
                        _32004 = _914;
                        _32006 = _914;
                        _32008 = _914;
                        _32264 = false;
                    }
                    _7911 = _31996;
                    _7912 = _31998;
                    _7913 = _32000;
                    _7914 = _32002;
                    _7915 = _32004;
                    _7916 = _32006;
                    _7917 = _32008;
                    _32240 = _32239;
                    _31176 = _32264;
                }
                else
                {
                    _7911 = 0u;
                    _7912 = 0u;
                    _7913 = 0u;
                    _7914 = 0u;
                    _7915 = 0u;
                    _7916 = 0u;
                    _7917 = _3017;
                    _32240 = false;
                    _31176 = true;
                }
                uint _31756;
                bool _32246;
                bool _32261;
                if (_31176)
                {
                    float _7918 = asfloat(_3016);
                    precise float _7919 = 0.15915493667125701904296875f * _7918;
                    bool _7920 = 0u != _7915;
                    precise float _7922 = (-0.0f) - trunc(_7919);
                    precise float _7923 = _7918 * 0.15915493667125701904296875f;
                    precise float _7924 = _7923 + _7922;
                    uint4 _7925 = WaveActiveBallot(_7920);
                    uint _7929 = uint(countbits(_7925.x) != 0u);
                    bool _7930 = _7929 != 0u;
                    precise float _7932 = _7924 - round(_7924);
                    float _7934 = (_7924 == 0.0f) ? _7924 : _7932;
                    precise float _7935 = _7934 * 6.283185482025146484375f;
                    float _7937 = abs(_7934);
                    precise float _7944 = 1.0f / ((_7937 == 0.25f) ? 0.0f : cos(_7935));
                    precise float _7945 = ((_7937 == 0.5f) ? 0.0f : sin(_7935)) * _7944;
                    float _7946 = asfloat(_7913);
                    precise float _7947 = _7946 * _7945;
                    uint _7948 = asuint(_7947);
                    uint _7987;
                    if (!(asfloat(_7916) > ((((1028443341u | _7948) & 2147483647u) == 0u) ? asfloat(1028443341u & _7948) : max(0.0500000007450580596923828125f, _7947))))
                    {
                        uint _7965 = asuint(asfloat(table_lists.Load<uint>((_394 >> 2u) * 4 + 0)));
                        bool _7967 = (_7965 >> 31u) != 0u;
                        uint _7971 = min((_7967 ? HEAP_VIEW_SLOT : _7965), NULL_SLOT);
                        bool _7983 = asuint(asfloat(uint2(_914, heap_ByteAddressBuffer(_7971).Load<uint>(((min(((_7967 ? (_7965 << 4u) : 0u) + 208u), 2147483584u) >> 2u) + 1u) * 4 + 0))).y) != 0u;
                        _7987 = ((_7929 == 0u) ? ((0u != _824) || _7983) : _7983) ? 4294967295u : 0u;
                    }
                    else
                    {
                        _7987 = 4294967295u;
                    }
                    uint4 _7988 = WaveActiveBallot(true);
                    bool _7991 = 4294967295u == _7987;
                    uint _7992 = WaveReadLaneAt(_7914, firstbitlow(_7988.x));
                    uint _7993 = uint(_7991);
                    float _7995 = asfloat(_7914);
                    uint4 _7998 = WaveActiveBallot(!(asfloat(_7992) == _7995));
                    bool _8003 = ((countbits(_7998.x) != 0u) ? 0u : 1u) == 0u;
                    bool _8004 = !_8003;
                    uint _15080;
                    uint _15081;
                    bool _31189;
                    bool _32245;
                    if (_200 ? (_7930 || _8004) : (_7930 || (_7991 ? _8004 : true)))
                    {
                        _15080 = _7993;
                        _15081 = _7917;
                        _32245 = _32240;
                        _31189 = true;
                    }
                    else
                    {
                        float4 _8017 = heap_Texture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((_829 >> 2u) * 4 + 0))), NULL_SLOT)).Load(int3(uint2(_99, _143), 0u));
                        uint _8026 = asuint(asfloat(table_lists.Load<uint>((_107 >> 2u) * 4 + 0)));
                        uint _8027 = min(_8026, NULL_SLOT);
                        uint _8036 = asuint(asfloat(view_shifts.Load<uint>((min((min(_8026, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                        uint _8049 = asuint(asfloat(table_lists.Load<uint>((_865 >> 2u) * 4 + 0)));
                        uint _8050 = min(_8049, NULL_SLOT);
                        uint _8059 = asuint(asfloat(view_shifts.Load<uint>((min((min(_8049, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                        uint _8076 = 40u + _8036;
                        float _8083 = asfloat(heap_ByteAddressBuffer(_8027).Load<uint>((min(((_8076 < _8036) ? 40u : _8076), 2147483584u) >> 2u) * 4 + 0));
                        uint _8084 = 44u + _8036;
                        float _8091 = asfloat(heap_ByteAddressBuffer(_8027).Load<uint>((min(((_8084 < _8036) ? 44u : _8084), 2147483584u) >> 2u) * 4 + 0));
                        uint _8092 = 48u + _8036;
                        float _8099 = asfloat(heap_ByteAddressBuffer(_8027).Load<uint>((min(((_8092 < _8036) ? 48u : _8092), 2147483584u) >> 2u) * 4 + 0));
                        uint _8103 = 68u + _8036;
                        float _8110 = asfloat(heap_ByteAddressBuffer(_8027).Load<uint>((min(((_8103 < _8036) ? 68u : _8103), 2147483584u) >> 2u) * 4 + 0));
                        uint _8111 = 72u + _8036;
                        uint _8119 = 76u + _8036;
                        float _8126 = asfloat(heap_ByteAddressBuffer(_8027).Load<uint>((min(((_8119 < _8036) ? 76u : _8119), 2147483584u) >> 2u) * 4 + 0));
                        uint _8127 = 80u + _8036;
                        float _8134 = asfloat(heap_ByteAddressBuffer(_8027).Load<uint>((min(((_8127 < _8036) ? 80u : _8127), 2147483584u) >> 2u) * 4 + 0));
                        uint _8138 = asuint(heap_Texture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((_269 >> 2u) * 4 + 0))), NULL_SLOT)).Load(int3(uint2(_99, _143), 0u)).y);
                        float4 _8139 = heap_Texture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((_885 >> 2u) * 4 + 0))), NULL_SLOT)).Load(int3(uint2(_99, _143), 0u));
                        float _8141 = _8139.x;
                        uint _8142 = asuint(_8141);
                        uint _8145 = 8u + _8036;
                        uint _8153 = 12u + _8036;
                        uint _8161 = 16u + _8036;
                        uint _8169 = 20u + _8036;
                        uint _8177 = 24u + _8036;
                        uint _8185 = 28u + _8036;
                        uint _8193 = 32u + _8036;
                        uint _8201 = 36u + _8036;
                        precise float _8209 = _8126 * _148;
                        precise float _8210 = asfloat(heap_ByteAddressBuffer(_8027).Load<uint>((min(((_8153 < _8036) ? 12u : _8153), 2147483584u) >> 2u) * 4 + 0)) + 1.0f;
                        uint _8211 = 308u + _8059;
                        float _8218 = asfloat(heap_ByteAddressBuffer(_8050).Load<uint>((min(((_8211 < _8059) ? 308u : _8211), 2147483584u) >> 2u) * 4 + 0));
                        precise float _8219 = _8209 * 2.0f;
                        precise float _8220 = _8219 + (-1.0f);
                        precise float _8221 = 255.0f * _8017.y;
                        precise float _8222 = 255.0f * _8017.z;
                        precise float _8223 = 255.0f * _8017.w;
                        uint _8227 = (uint(_8222) << 8u) | uint(_8221);
                        precise float _8235 = _8210 - heap_Texture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((_215 >> 2u) * 4 + 0))), NULL_SLOT)).Load(int3(uint2(_99, _143), 0u)).x;
                        uint _8236 = 7u & _8138;
                        precise float _8238 = 0.00024420025874860584735870361328125f * float(4095u & _8227);
                        precise float _8239 = 1.0f / _8235;
                        precise float _8241 = 0.00024420025874860584735870361328125f * float((((uint(_8223) << 16u) | _8227) >> 12u) & 4095u);
                        precise float _8242 = _8238 * 2.0f;
                        precise float _8243 = _8242 + (-1.0f);
                        precise float _8244 = _8241 * 2.0f;
                        precise float _8245 = _8244 + (-1.0f);
                        precise float _8247 = 1.0f - abs(_8243);
                        precise float _8248 = _8134 * _150;
                        precise float _8249 = asfloat(heap_ByteAddressBuffer(_8027).Load<uint>((min(((_8145 < _8036) ? 8u : _8145), 2147483584u) >> 2u) * 4 + 0)) * _8239;
                        precise float _8252 = _8247 - abs(_8245);
                        precise float _8253 = _8248 * (-2.0f);
                        precise float _8254 = _8253 + 1.0f;
                        precise float _8255 = (-0.0f) - _8252;
                        float _8261 = clamp(((asuint(_8255) & 2147483647u) == 0u) ? _8255 : max(_8255, _8255), 0.0f, 1.0f);
                        precise float _8262 = asfloat(heap_ByteAddressBuffer(_8027).Load<uint>((min(((_8169 < _8036) ? 20u : _8169), 2147483584u) >> 2u) * 4 + 0)) * _8254;
                        bool _8263 = _8003 && (0.0f <= _8245);
                        precise float _8268 = (-0.0f) - _8261;
                        precise float _8271 = asfloat(heap_ByteAddressBuffer(_8027).Load<uint>((min(((_8161 < _8036) ? 16u : _8161), 2147483584u) >> 2u) * 4 + 0)) * _8220;
                        precise float _8272 = _8271 + _8262;
                        precise float _8273 = _8245 + ((_200 ? (_7930 ? false : _8263) : (_7930 ? false : (_7991 && _8263))) ? _8268 : _8261);
                        bool _8274 = _8003 && (0.0f <= _8243);
                        precise float _8281 = asfloat(heap_ByteAddressBuffer(_8027).Load<uint>((min(((_8193 < _8036) ? 32u : _8193), 2147483584u) >> 2u) * 4 + 0)) * _8254;
                        precise float _8282 = _8091 * _8254;
                        precise float _8283 = asfloat(heap_ByteAddressBuffer(_8027).Load<uint>((min(((_8177 < _8036) ? 24u : _8177), 2147483584u) >> 2u) * 4 + 0)) + _8272;
                        precise float _8284 = _8243 + ((_200 ? (_7930 ? false : _8274) : (_7930 ? false : (_7991 && _8274))) ? _8268 : _8261);
                        precise float _8285 = _8273 * _8273;
                        precise float _8289 = _8083 * _8220;
                        precise float _8290 = _8289 + _8282;
                        precise float _8291 = _8284 * _8284;
                        precise float _8292 = _8291 + _8285;
                        bool _8293 = 1u == (3u & _8138);
                        precise float _8295 = asfloat(heap_ByteAddressBuffer(_8027).Load<uint>((min(((_8185 < _8036) ? 28u : _8185), 2147483584u) >> 2u) * 4 + 0)) * _8220;
                        precise float _8296 = _8295 + _8281;
                        precise float _8297 = _8218 * 0.5f;
                        uint _8298 = asuint(_8297);
                        precise float _8299 = _8252 * _8252;
                        precise float _8300 = _8299 + _8292;
                        precise float _8301 = _8141 * 2.0f;
                        precise float _8302 = _8301 + (-1.0f);
                        precise float _8303 = _8099 + _8290;
                        float _8304 = rsqrt(_8300);
                        bool _8308 = _8003 && ((2u == _8236) || (_8293 || (1u == (1u & (_8138 >> 6u)))));
                        precise float _8313 = (-0.0f) - _8249;
                        float _8314 = (_200 ? (_7930 ? false : _8308) : (_7930 ? false : (_7991 && _8308))) ? _8313 : _8249;
                        precise float _8316 = asfloat(heap_ByteAddressBuffer(_8027).Load<uint>((min(((_8201 < _8036) ? 36u : _8201), 2147483584u) >> 2u) * 4 + 0)) + _8296;
                        precise float _8319 = abs(_8302) * _8302;
                        precise float _8320 = 5.75904178619384765625f * _8297;
                        float _8321 = abs(_8314);
                        precise float _8322 = _8321 * _415;
                        precise float _8324 = _8321 * _8303;
                        precise float _8325 = _8324 + 0.0f;
                        precise float _8326 = _8319 * _8320;
                        uint _8327 = asuint(_8326);
                        precise float _8328 = _8321 * _8316;
                        precise float _8329 = _8328 + 0.0f;
                        precise float _8330 = _8321 * _8283;
                        precise float _8331 = _8330 + 0.0f;
                        precise float _8332 = _8322 + _8322;
                        precise float _8334 = _8252 * _8304;
                        uint _8335 = asuint(_8334);
                        precise float _8336 = _8273 * _8304;
                        uint _8337 = asuint(_8336);
                        precise float _8338 = _8284 * _8304;
                        uint _8339 = asuint(_8338);
                        bool _8340 = !(0.0f > _8314);
                        bool _8342 = _200 ? _8340 : (_7991 && _8340);
                        precise float _8343 = _8336 * _8316;
                        precise float _8346 = _8218 * (-0.5f);
                        uint _8348 = _8342 ? asuint(_8346) : asuint(_8304);
                        precise float _8349 = (-0.0f) - _8283;
                        precise float _8351 = (-0.0f) - asfloat(_8342 ? asuint(_8343) : 0u);
                        precise float _8352 = _8338 * _8349;
                        precise float _8353 = _8352 + _8351;
                        precise float _8356 = (-0.0f) - _8334;
                        precise float _8358 = _8303 * _8356;
                        precise float _8359 = _8358 + asfloat(_8342 ? asuint(_8353) : 0u);
                        precise float _8363 = _8326 * asfloat(_8342 ? asuint(_8359) : 0u);
                        uint _8365 = _8342 ? asuint(_8363) : 0u;
                        float _8366 = abs(_8326);
                        uint _8369 = asuint(_8366) | _8298;
                        float _8376 = asfloat(_8365);
                        float _8377 = asfloat(_8348);
                        float _8378 = min(_8376, _8377);
                        precise float _8395 = 0.5f * asfloat(_8342 ? asuint(((_8369 & 2147483647u) == 0u) ? asfloat(_8369) : min(_8366, _8297)) : _8327);
                        precise float _8401 = 1.5f * abs(asfloat(_8342 ? asuint(((((_8365 & 2147483647u) > 2139095040u) || ((_8348 & 2147483647u) > 2139095040u)) || ((_8298 & 2147483647u) > 2139095040u)) ? min(_8378, _8297) : max(_8378, min(max(_8376, _8377), _8297))) : _8298));
                        precise float _8402 = _8401 + asfloat(_8342 ? asuint(_8395) : _8327);
                        uint _8409 = asuint(asfloat(table_lists.Load<uint>((_1178 >> 2u) * 4 + 0)));
                        uint _8410 = min(_8409, NULL_SLOT);
                        uint _8419 = asuint(asfloat(view_shifts.Load<uint>((min((min(_8409, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                        uint _8424 = asuint(asfloat(table_lists.Load<uint>((_898 >> 2u) * 4 + 0)));
                        bool _8426 = (_8424 >> 31u) != 0u;
                        uint _8429 = _8426 ? (_8424 << 4u) : 0u;
                        uint _8430 = min((_8426 ? HEAP_VIEW_SLOT : _8424), NULL_SLOT);
                        uint _8434 = min((_8429 + 528u), 2147483584u) >> 2u;
                        float4 _8447 = asfloat(uint4(heap_ByteAddressBuffer(_8430).Load<uint>(_8434 * 4 + 0), heap_ByteAddressBuffer(_8430).Load<uint>((_8434 + 1u) * 4 + 0), heap_ByteAddressBuffer(_8430).Load<uint>((_8434 + 2u) * 4 + 0), heap_ByteAddressBuffer(_8430).Load<uint>((_8434 + 3u) * 4 + 0)));
                        uint _8454 = min((_8429 + 544u), 2147483584u) >> 2u;
                        float4 _8467 = asfloat(uint4(heap_ByteAddressBuffer(_8430).Load<uint>(_8454 * 4 + 0), heap_ByteAddressBuffer(_8430).Load<uint>((_8454 + 1u) * 4 + 0), heap_ByteAddressBuffer(_8430).Load<uint>((_8454 + 2u) * 4 + 0), heap_ByteAddressBuffer(_8430).Load<uint>((_8454 + 3u) * 4 + 0)));
                        precise float _8472 = _1253 * _8331;
                        precise float _8473 = _1254 * _8329;
                        precise float _8474 = _8473 + _8472;
                        precise float _8475 = _1255 * _8325;
                        precise float _8476 = _8475 + _8474;
                        precise float _8477 = _1256 + _8476;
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
                        precise float _8507 = _8504 * 2.0f;
                        precise float _8508 = _8507 + (-1.0f);
                        precise float _8510 = _8505 * 2.0f;
                        precise float _8511 = _8510 + (-1.0f);
                        uint _8517 = 2147483647u & asuint(_8508);
                        uint _8518 = 2147483647u & asuint(_8511);
                        bool _8520 = (!(abs(_8508) > 1.0f)) ? (!(!(abs(_8511) > 1.0f))) : true;
                        uint _8558;
                        uint _8559;
                        uint _8560;
                        uint _8561;
                        if (_200 ? _8520 : (_7991 ? _8520 : true))
                        {
                            _8558 = 1065353216u;
                            _8559 = 0u;
                            _8560 = 0u;
                            _8561 = 0u;
                        }
                        else
                        {
                            float4 _8537 = heap_Texture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((min((((_204 + 1248u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0))), NULL_SLOT)).SampleLevel(_62, float2(_8504, _8505), 1.0f);
                            precise float _8554 = (-0.89999997615814208984375f) + ((((_8517 | _8518) & 2147483647u) == 0u) ? asfloat(_8517 & _8518) : max(asfloat(_8517), asfloat(_8518)));
                            precise float _8555 = 10.0f * _8554;
                            _8558 = asuint(clamp(_8555, 0.0f, 1.0f));
                            _8559 = asuint(_8537.x);
                            _8560 = asuint(_8537.y);
                            _8561 = asuint(_8537.z);
                        }
                        precise float _8572 = (-0.0f) - asfloat(_8559);
                        precise float _8573 = _8477 * asfloat(_8560);
                        precise float _8574 = _8573 + _8572;
                        bool _8576 = _8003 && (1u == (1u & (_8138 >> 3u)));
                        uint _8581 = (_200 ? (_7930 ? false : _8576) : (_7930 ? false : (_7991 && _8576))) ? 1065353216u : 0u;
                        float _8585 = ((asuint(_8574) & 2147483647u) == 0u) ? 0.0f : max(0.0f, _8574);
                        uint _8589 = _8561 | asuint(_8585);
                        precise float _8594 = (-1.44269502162933349609375f) * (((_8589 & 2147483647u) == 0u) ? asfloat(_8589) : min(asfloat(_8561), _8585));
                        float4 _8595 = heap_Texture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((_1354 >> 2u) * 4 + 0))), NULL_SLOT)).Load(int3(uint2(_99, _143), 0u));
                        float _8597 = _8595.x;
                        uint _8598 = asuint(_8597);
                        precise float _8600 = asfloat(heap_ByteAddressBuffer(_8410).Load<uint>((min(((_8486 < _8419) ? 584u : _8486), 2147483584u) >> 2u) * 4 + 0)) + exp2(_8594);
                        float _8601 = clamp(_8600, 0.0f, 1.0f);
                        precise float _8602 = asfloat(heap_ByteAddressBuffer(_8410).Load<uint>((min(((_8478 < _8419) ? 580u : _8478), 2147483584u) >> 2u) * 4 + 0)) - _8601;
                        uint _8607 = asuint(asfloat(table_lists.Load<uint>((_394 >> 2u) * 4 + 0)));
                        bool _8609 = (_8607 >> 31u) != 0u;
                        uint _8613 = min((_8609 ? HEAP_VIEW_SLOT : _8607), NULL_SLOT);
                        uint _8617 = min(((_8609 ? (_8607 << 4u) : 0u) + 176u), 2147483584u) >> 2u;
                        float4 _8625 = asfloat(uint4(_914, _914, heap_ByteAddressBuffer(_8613).Load<uint>((_8617 + 2u) * 4 + 0), heap_ByteAddressBuffer(_8613).Load<uint>((_8617 + 3u) * 4 + 0)));
                        float _8627 = _8625.w;
                        precise float _8629 = asfloat(_8558) * _8602;
                        precise float _8630 = _8629 + _8601;
                        float _8638 = (((_8581 | _8598) & 2147483647u) == 0u) ? asfloat(_8581 & _8598) : max(asfloat(_8581), _8597);
                        precise float _8639 = _8625.z - _8627;
                        bool _8640 = 0.0f < _8638;
                        precise float _8641 = _8630 * _8639;
                        precise float _8642 = _8641 + _8627;
                        bool _8644 = !_8640;
                        uint _8679;
                        if (_200 ? _8644 : (_7991 ? _8644 : true))
                        {
                            _8679 = asuint(_8642);
                        }
                        else
                        {
                            uint _8651 = asuint(asfloat(table_lists.Load<uint>((_394 >> 2u) * 4 + 0)));
                            bool _8653 = (_8651 >> 31u) != 0u;
                            uint _8657 = min((_8653 ? HEAP_VIEW_SLOT : _8651), NULL_SLOT);
                            uint _8661 = min(((_8653 ? (_8651 << 4u) : 0u) + 192u), 2147483584u) >> 2u;
                            float4 _8669 = asfloat(uint4(_914, _914, heap_ByteAddressBuffer(_8657).Load<uint>((_8661 + 2u) * 4 + 0), heap_ByteAddressBuffer(_8657).Load<uint>((_8661 + 3u) * 4 + 0)));
                            float _8671 = _8669.w;
                            precise float _8672 = _8669.z - _8671;
                            precise float _8673 = _8630 * _8672;
                            precise float _8674 = _8673 + _8671;
                            precise float _8675 = _8674 - _8642;
                            precise float _8676 = _8638 * _8675;
                            precise float _8677 = _8676 + _8642;
                            _8679 = asuint(_8677);
                        }
                        float _8690 = asfloat(_8679);
                        precise float _8691 = (-0.0f) - _8690;
                        precise float _8692 = _8691 * _8690;
                        precise float _8693 = _8692 + 1.0f;
                        uint _8700 = asuint(heap_Buffer_float4(min(asuint(asfloat(table_lists.Load<uint>((_1510 >> 2u) * 4 + 0))), NULL_SLOT)).Load(min((((16256u & (_143 << 7u)) | (127u & _99)) | _1524), 134217727u)).x);
                        float _8708 = float((_8700 >> 16u) & 255u);
                        float _8710 = sqrt(_8693);
                        precise float _8711 = 0.5f + float(_8700 & 255u);
                        precise float _8712 = 0.5f + float((_8700 >> 8u) & 255u);
                        precise float _8713 = 0.00390625f * _8711;
                        precise float _8714 = 0.00390625f * _8712;
                        precise float _8715 = 0.5f + _8708;
                        precise float _8716 = _8713 * 2.0f;
                        precise float _8717 = _8716 + (-1.0f);
                        uint _8718 = asuint(_8717);
                        precise float _8719 = _8714 * 2.0f;
                        precise float _8720 = _8719 + (-1.0f);
                        precise float _8722 = 0.00390625f * _8715;
                        bool _8726 = abs(_8717) > abs(_8720);
                        bool _8728 = _200 ? _8726 : (_7991 && _8726);
                        precise float _8729 = 1.0f / _8717;
                        precise float _8733 = _8720 * asfloat(_8728 ? asuint(_8729) : asuint(_8505));
                        uint _8735 = _8728 ? asuint(_8733) : asuint(_8720);
                        float _8736 = asfloat(_8735);
                        precise float _8737 = 0.785398185253143310546875f * _8736;
                        uint _8739 = _8728 ? asuint(_8737) : asuint(_8708);
                        bool _8740 = !_8726;
                        bool _8742 = _200 ? _8740 : (_7991 && _8740);
                        precise float _8743 = 1.0f / _8736;
                        precise float _8747 = _8717 * asfloat(_8742 ? asuint(_8743) : _8739);
                        precise float _8751 = asfloat(_8742 ? asuint(_8747) : _8718) * (-0.785398185253143310546875f);
                        precise float _8752 = _8751 + 1.57079637050628662109375f;
                        float _8780 = asfloat(_8742 ? asuint(_8752) : _8739);
                        precise float _8781 = 0.15915493667125701904296875f * _8780;
                        precise float _8782 = 255.0f * _8139.w;
                        precise float _8783 = 255.0f * _8139.z;
                        precise float _8787 = (-0.0f) - trunc(_8781);
                        precise float _8788 = _8780 * 0.15915493667125701904296875f;
                        precise float _8789 = _8788 + _8787;
                        precise float _8791 = _8789 - round(_8789);
                        float _8793 = (_8789 == 0.0f) ? _8789 : _8791;
                        precise float _8794 = _8793 * 6.283185482025146484375f;
                        float _8796 = abs(_8793);
                        float4 _8806 = heap_Texture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((_1616 >> 2u) * 4 + 0))), NULL_SLOT)).Load(int3(uint2(_99, _143), 0u));
                        float _8812 = _8806.w;
                        uint _8813 = asuint(_8812);
                        uint _8821 = asuint(asfloat(table_lists.Load<uint>((_1669 >> 2u) * 4 + 0)));
                        bool _8823 = (_8821 >> 31u) != 0u;
                        uint _8826 = _8823 ? (_8821 << 4u) : 0u;
                        uint _8827 = min((_8823 ? HEAP_VIEW_SLOT : _8821), NULL_SLOT);
                        uint _8831 = min((_8826 + 208u), 2147483584u) >> 2u;
                        float3 _8841 = asfloat(uint3(heap_ByteAddressBuffer(_8827).Load<uint>(_8831 * 4 + 0), heap_ByteAddressBuffer(_8827).Load<uint>((_8831 + 1u) * 4 + 0), heap_ByteAddressBuffer(_8827).Load<uint>((_8831 + 2u) * 4 + 0)));
                        uint _8847 = min((_8826 + 224u), 2147483584u) >> 2u;
                        float3 _8857 = asfloat(uint3(heap_ByteAddressBuffer(_8827).Load<uint>(_8847 * 4 + 0), heap_ByteAddressBuffer(_8827).Load<uint>((_8847 + 1u) * 4 + 0), heap_ByteAddressBuffer(_8827).Load<uint>((_8847 + 2u) * 4 + 0)));
                        float _8861 = asfloat(_8742 ? _8735 : _8718);
                        precise float _8862 = _8861 * ((_8796 == 0.5f) ? 0.0f : sin(_8794));
                        precise float _8863 = _8861 * ((_8796 == 0.25f) ? 0.0f : cos(_8794));
                        precise float _8864 = _8710 * _8862;
                        precise float _8865 = _8710 * _8863;
                        precise float _8866 = _8864 * _8864;
                        precise float _8867 = _8865 * _8865;
                        precise float _8868 = _8867 + _8866;
                        precise float _8869 = _8857.x * _8864;
                        precise float _8870 = 1.0f - _8868;
                        precise float _8871 = _8841.x * _8865;
                        precise float _8872 = _8871 + _8869;
                        float _8873 = sqrt(_8870);
                        precise float _8874 = _8857.y * _8864;
                        precise float _8875 = _8857.z * _8864;
                        precise float _8876 = _8841.y * _8865;
                        precise float _8877 = _8876 + _8874;
                        precise float _8878 = _8841.z * _8865;
                        precise float _8879 = _8878 + _8875;
                        precise float _8880 = _1733 * _8873;
                        precise float _8881 = _8880 + _8872;
                        uint _8882 = asuint(_8881);
                        precise float _8883 = _8873 * _1737;
                        precise float _8884 = _8883 + _8877;
                        uint _8885 = asuint(_8884);
                        precise float _8886 = 255.0f * heap_Texture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((_1590 >> 2u) * 4 + 0))), NULL_SLOT)).Load(int3(uint2(_99, _143), 0u)).w;
                        precise float _8889 = _1744 * _8873;
                        precise float _8890 = _8889 + _8879;
                        uint _8891 = asuint(_8890);
                        uint _8894 = 31u & uint(_8886);
                        bool _8895 = 0u != _8894;
                        bool _8896 = !_8895;
                        uint _9079;
                        if (_200 ? _8896 : (_7991 ? _8896 : true))
                        {
                            _9079 = 0u;
                        }
                        else
                        {
                            bool _8899 = 1u != _8894;
                            bool _8900 = !_8899;
                            uint _31994;
                            if (_200 ? _8900 : (_7991 ? _8900 : true))
                            {
                                _31994 = 1u;
                            }
                            else
                            {
                                bool _8903 = 2u != _8894;
                                bool _8904 = !_8903;
                                uint _31993;
                                if (_200 ? _8904 : (_7991 ? _8904 : true))
                                {
                                    _31993 = 4u;
                                }
                                else
                                {
                                    bool _8907 = 3u != _8894;
                                    bool _8908 = !_8907;
                                    uint _31992;
                                    if (_200 ? _8908 : (_7991 ? _8908 : true))
                                    {
                                        _31992 = 2u;
                                    }
                                    else
                                    {
                                        bool _8911 = 4u != _8894;
                                        bool _8912 = !_8911;
                                        uint _31991;
                                        if (_200 ? _8912 : (_7991 ? _8912 : true))
                                        {
                                            _31991 = 64u;
                                        }
                                        else
                                        {
                                            bool _8915 = 5u != _8894;
                                            bool _8916 = !_8915;
                                            uint _31990;
                                            if (_200 ? _8916 : (_7991 ? _8916 : true))
                                            {
                                                _31990 = 16u;
                                            }
                                            else
                                            {
                                                bool _8919 = 6u != _8894;
                                                bool _8920 = !_8919;
                                                uint _31989;
                                                if (_200 ? _8920 : (_7991 ? _8920 : true))
                                                {
                                                    _31989 = 128u;
                                                }
                                                else
                                                {
                                                    bool _8923 = 7u != _8894;
                                                    bool _8924 = !_8923;
                                                    uint _31988;
                                                    if (_200 ? _8924 : (_7991 ? _8924 : true))
                                                    {
                                                        _31988 = 8u;
                                                    }
                                                    else
                                                    {
                                                        bool _8927 = 8u != _8894;
                                                        bool _8928 = !_8927;
                                                        uint _31987;
                                                        if (_200 ? _8928 : (_7991 ? _8928 : true))
                                                        {
                                                            _31987 = 4096u;
                                                        }
                                                        else
                                                        {
                                                            bool _8931 = 9u != _8894;
                                                            bool _8932 = !_8931;
                                                            uint _31986;
                                                            if (_200 ? _8932 : (_7991 ? _8932 : true))
                                                            {
                                                                _31986 = 512u;
                                                            }
                                                            else
                                                            {
                                                                bool _8935 = 10u != _8894;
                                                                bool _8936 = !_8935;
                                                                uint _31985;
                                                                if (_200 ? _8936 : (_7991 ? _8936 : true))
                                                                {
                                                                    _31985 = 16384u;
                                                                }
                                                                else
                                                                {
                                                                    bool _8939 = 11u != _8894;
                                                                    bool _8940 = !_8939;
                                                                    uint _31984;
                                                                    if (_200 ? _8940 : (_7991 ? _8940 : true))
                                                                    {
                                                                        _31984 = 32768u;
                                                                    }
                                                                    else
                                                                    {
                                                                        bool _8943 = 12u != _8894;
                                                                        bool _8944 = !_8943;
                                                                        uint _31983;
                                                                        if (_200 ? _8944 : (_7991 ? _8944 : true))
                                                                        {
                                                                            _31983 = 98304u;
                                                                        }
                                                                        else
                                                                        {
                                                                            bool _8947 = 28u != _8894;
                                                                            bool _8948 = !_8947;
                                                                            uint _31982;
                                                                            if (_200 ? _8948 : (_7991 ? _8948 : true))
                                                                            {
                                                                                _31982 = 262144u;
                                                                            }
                                                                            else
                                                                            {
                                                                                bool _8951 = 29u != _8894;
                                                                                bool _8952 = !_8951;
                                                                                uint _31981;
                                                                                if (_200 ? _8952 : (_7991 ? _8952 : true))
                                                                                {
                                                                                    _31981 = 8224u;
                                                                                }
                                                                                else
                                                                                {
                                                                                    bool _8955 = 13u != _8894;
                                                                                    bool _8956 = !_8955;
                                                                                    uint _31980;
                                                                                    if (_200 ? _8956 : (_7991 ? _8956 : true))
                                                                                    {
                                                                                        _31980 = 5u;
                                                                                    }
                                                                                    else
                                                                                    {
                                                                                        bool _8959 = 14u != _8894;
                                                                                        bool _8960 = !_8959;
                                                                                        uint _31979;
                                                                                        if (_200 ? _8960 : (_7991 ? _8960 : true))
                                                                                        {
                                                                                            _31979 = 32769u;
                                                                                        }
                                                                                        else
                                                                                        {
                                                                                            bool _8963 = 15u != _8894;
                                                                                            bool _8964 = !_8963;
                                                                                            uint _31978;
                                                                                            if (_200 ? _8964 : (_7991 ? _8964 : true))
                                                                                            {
                                                                                                _31978 = 98305u;
                                                                                            }
                                                                                            else
                                                                                            {
                                                                                                bool _8967 = 16u != _8894;
                                                                                                bool _8968 = !_8967;
                                                                                                uint _31977;
                                                                                                if (_200 ? _8968 : (_7991 ? _8968 : true))
                                                                                                {
                                                                                                    _31977 = 3u;
                                                                                                }
                                                                                                else
                                                                                                {
                                                                                                    bool _8971 = 17u != _8894;
                                                                                                    bool _8972 = !_8971;
                                                                                                    uint _31976;
                                                                                                    if (_200 ? _8972 : (_7991 ? _8972 : true))
                                                                                                    {
                                                                                                        _31976 = 4097u;
                                                                                                    }
                                                                                                    else
                                                                                                    {
                                                                                                        bool _8975 = 18u != _8894;
                                                                                                        bool _8976 = !_8975;
                                                                                                        uint _31975;
                                                                                                        if (_200 ? _8976 : (_7991 ? _8976 : true))
                                                                                                        {
                                                                                                            _31975 = 12u;
                                                                                                        }
                                                                                                        else
                                                                                                        {
                                                                                                            bool _8979 = 19u != _8894;
                                                                                                            bool _8980 = !_8979;
                                                                                                            uint _31974;
                                                                                                            if (_200 ? _8980 : (_7991 ? _8980 : true))
                                                                                                            {
                                                                                                                _31974 = 44u;
                                                                                                            }
                                                                                                            else
                                                                                                            {
                                                                                                                bool _8983 = 20u != _8894;
                                                                                                                bool _8984 = !_8983;
                                                                                                                uint _31973;
                                                                                                                if (_200 ? _8984 : (_7991 ? _8984 : true))
                                                                                                                {
                                                                                                                    _31973 = 10u;
                                                                                                                }
                                                                                                                else
                                                                                                                {
                                                                                                                    bool _8987 = 21u != _8894;
                                                                                                                    bool _8988 = !_8987;
                                                                                                                    uint _31972;
                                                                                                                    if (_200 ? _8988 : (_7991 ? _8988 : true))
                                                                                                                    {
                                                                                                                        _31972 = 1058u;
                                                                                                                    }
                                                                                                                    else
                                                                                                                    {
                                                                                                                        bool _8991 = 22u != _8894;
                                                                                                                        bool _8992 = !_8991;
                                                                                                                        uint _31971;
                                                                                                                        if (_200 ? _8992 : (_7991 ? _8992 : true))
                                                                                                                        {
                                                                                                                            _31971 = 1570u;
                                                                                                                        }
                                                                                                                        else
                                                                                                                        {
                                                                                                                            bool _8995 = 23u != _8894;
                                                                                                                            bool _8996 = !_8995;
                                                                                                                            uint _31970;
                                                                                                                            if (_200 ? _8996 : (_7991 ? _8996 : true))
                                                                                                                            {
                                                                                                                                _31970 = 576u;
                                                                                                                            }
                                                                                                                            else
                                                                                                                            {
                                                                                                                                bool _8999 = 24u != _8894;
                                                                                                                                uint _9002 = (_200 ? _8999 : (_7991 && _8999)) ? 33280u : 32832u;
                                                                                                                                bool _9003 = 25u != _8894;
                                                                                                                                bool _9005 = _8999 && _9003;
                                                                                                                                bool _9007 = _200 ? _9005 : (_7991 && _9005);
                                                                                                                                bool _9036 = _8003 && (_8895 && (_8899 && (_8903 && (_8907 && (_8911 && (_8915 && (_8919 && (_8923 && (_8927 && (_8931 && (_8935 && (_8939 && (_8943 && (_8947 && (_8951 && (_8955 && (_8959 && (_8963 && (_8967 && (_8971 && (_8975 && (_8979 && (_8983 && (_8987 && (_8991 && (_8995 && (_8999 && (_9003 && (27u == _8894)))))))))))))))))))))))))))));
                                                                                                                                bool _9072 = _8003 && (_8895 && (_8899 && (_8903 && (_8907 && (_8911 && (_8915 && (_8919 && (_8923 && (_8927 && (_8931 && (_8935 && (_8939 && (_8943 && (_8947 && (_8951 && (_8955 && (_8959 && (_8963 && (_8967 && (_8971 && (_8975 && (_8979 && (_8983 && (_8987 && (_8991 && (_8995 && (_8999 && (_9003 && (26u != _8894)))))))))))))))))))))))))))));
                                                                                                                                _31970 = _9007 ? ((_200 ? (_7930 ? false : _9072) : (_7930 ? false : (_7991 && _9072))) ? (_9007 ? ((_200 ? (_7930 ? false : _9036) : (_7930 ? false : (_7991 && _9036))) ? 135184u : 0u) : _9002) : 135168u) : _9002;
                                                                                                                            }
                                                                                                                            _31971 = _31970;
                                                                                                                        }
                                                                                                                        _31972 = _31971;
                                                                                                                    }
                                                                                                                    _31973 = _31972;
                                                                                                                }
                                                                                                                _31974 = _31973;
                                                                                                            }
                                                                                                            _31975 = _31974;
                                                                                                        }
                                                                                                        _31976 = _31975;
                                                                                                    }
                                                                                                    _31977 = _31976;
                                                                                                }
                                                                                                _31978 = _31977;
                                                                                            }
                                                                                            _31979 = _31978;
                                                                                        }
                                                                                        _31980 = _31979;
                                                                                    }
                                                                                    _31981 = _31980;
                                                                                }
                                                                                _31982 = _31981;
                                                                            }
                                                                            _31983 = _31982;
                                                                        }
                                                                        _31984 = _31983;
                                                                    }
                                                                    _31985 = _31984;
                                                                }
                                                                _31986 = _31985;
                                                            }
                                                            _31987 = _31986;
                                                        }
                                                        _31988 = _31987;
                                                    }
                                                    _31989 = _31988;
                                                }
                                                _31990 = _31989;
                                            }
                                            _31991 = _31990;
                                        }
                                        _31992 = _31991;
                                    }
                                    _31993 = _31992;
                                }
                                _31994 = _31993;
                            }
                            _9079 = _31994;
                        }
                        precise float _9080 = _8110 + (-1.0f);
                        float _9081 = float(int(_99));
                        precise float _9082 = asfloat(heap_ByteAddressBuffer(_8027).Load<uint>((min(((_8111 < _8036) ? 72u : _8111), 2147483584u) >> 2u) * 4 + 0)) + (-1.0f);
                        float _9083 = float(int(_143));
                        uint _9089 = min(asuint(asfloat(table_lists.Load<uint>((_1603 >> 2u) * 4 + 0))), NULL_SLOT);
                        uint _9101 = uint(int(_9080));
                        uint _9102 = uint(int(_9082));
                        bool _9103 = _8003 && (_9081 == _9080);
                        uint _9108 = (_200 ? (_7930 ? false : _9103) : (_7930 ? false : (_7991 && _9103))) ? 4294967295u : 1u;
                        uint _9111 = (int(_143) < int(0u)) ? _143 : 0u;
                        uint _9113 = (int(_143) > int(0u)) ? _143 : 0u;
                        uint _9115 = (int(_9113) < int(_9102)) ? _9113 : _9102;
                        precise float _9118 = 0.5f + _9083;
                        precise float _9119 = 0.5f + _9081;
                        uint _9120 = _9108 + _99;
                        bool _9121 = _8003 && (_9083 == _9082);
                        uint _9126 = (_200 ? (_7930 ? false : _9121) : (_7930 ? false : (_7991 && _9121))) ? 4294967295u : 1u;
                        precise float _9128 = _8210 - asfloat(2147483647u & asuint(heap_Texture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((_1603 >> 2u) * 4 + 0))), NULL_SLOT)).Load(int3(uint2(_99, _143), 0u)).x));
                        precise float _9129 = _8134 * _9118;
                        precise float _9130 = _8126 * _9119;
                        uint _9132 = (int(_9120) < int(0u)) ? _9120 : 0u;
                        uint _9134 = (int(_9120) > int(0u)) ? _9120 : 0u;
                        uint _9136 = (int(_9134) < int(_9101)) ? _9134 : _9101;
                        uint _9139 = _9126 + _143;
                        uint _9141 = (int(_99) < int(0u)) ? _99 : 0u;
                        uint _9143 = (int(_99) > int(0u)) ? _99 : 0u;
                        uint _9145 = (int(_9143) < int(_9101)) ? _9143 : _9101;
                        float _9148 = float(int(_9126));
                        float _9149 = float(int(_9108));
                        precise float _9150 = _9129 * (-2.0f);
                        precise float _9151 = _9150 + 1.0f;
                        uint _9153 = (int(_9139) < int(0u)) ? _9139 : 0u;
                        uint _9155 = (int(_9139) > int(0u)) ? _9139 : 0u;
                        uint _9157 = (int(_9155) < int(_9102)) ? _9155 : _9102;
                        precise float _9163 = _9148 + _9148;
                        precise float _9164 = 1.0f / _9128;
                        precise float _9165 = 0.0f * _8134;
                        precise float _9166 = _9165 + _9151;
                        float4 _9170 = heap_Texture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((_1886 >> 2u) * 4 + 0))), NULL_SLOT)).Load(int3(uint2(_99, _143), 0u));
                        uint _9180 = asuint(asfloat(table_lists.Load<uint>((_107 >> 2u) * 4 + 0)));
                        uint _9181 = min(_9180, NULL_SLOT);
                        uint _9190 = asuint(asfloat(view_shifts.Load<uint>((min((min(_9180, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                        uint _9191 = 8u + _9190;
                        float _9198 = asfloat(heap_ByteAddressBuffer(_9181).Load<uint>((min(((_9191 < _9190) ? 8u : _9191), 2147483584u) >> 2u) * 4 + 0));
                        uint _9199 = 16u + _9190;
                        float _9206 = asfloat(heap_ByteAddressBuffer(_9181).Load<uint>((min(((_9199 < _9190) ? 16u : _9199), 2147483584u) >> 2u) * 4 + 0));
                        uint _9207 = 20u + _9190;
                        float _9214 = asfloat(heap_ByteAddressBuffer(_9181).Load<uint>((min(((_9207 < _9190) ? 20u : _9207), 2147483584u) >> 2u) * 4 + 0));
                        uint _9215 = 24u + _9190;
                        float _9222 = asfloat(heap_ByteAddressBuffer(_9181).Load<uint>((min(((_9215 < _9190) ? 24u : _9215), 2147483584u) >> 2u) * 4 + 0));
                        uint _9223 = 28u + _9190;
                        float _9230 = asfloat(heap_ByteAddressBuffer(_9181).Load<uint>((min(((_9223 < _9190) ? 28u : _9223), 2147483584u) >> 2u) * 4 + 0));
                        uint _9231 = 32u + _9190;
                        float _9238 = asfloat(heap_ByteAddressBuffer(_9181).Load<uint>((min(((_9231 < _9190) ? 32u : _9231), 2147483584u) >> 2u) * 4 + 0));
                        uint _9239 = 36u + _9190;
                        float _9246 = asfloat(heap_ByteAddressBuffer(_9181).Load<uint>((min(((_9239 < _9190) ? 36u : _9239), 2147483584u) >> 2u) * 4 + 0));
                        precise float _9247 = (-0.0f) - _9163;
                        precise float _9248 = _8134 * _9247;
                        precise float _9249 = _9248 + _9151;
                        precise float _9250 = _9130 * 2.0f;
                        precise float _9251 = _9250 + (-1.0f);
                        precise float _9252 = _9149 + _9149;
                        precise float _9253 = _8126 * _9252;
                        precise float _9254 = _9253 + _9251;
                        precise float _9255 = (-0.0f) - _8126;
                        precise float _9256 = 0.0f * _9255;
                        precise float _9257 = _9256 + _9251;
                        precise float _9258 = _9214 * _9249;
                        precise float _9259 = _9238 * _9249;
                        precise float _9260 = _8091 * _9249;
                        precise float _9261 = _9198 * _9164;
                        precise float _9262 = _9238 * _9166;
                        precise float _9263 = _9206 * _9257;
                        precise float _9264 = _9263 + _9258;
                        precise float _9265 = _9230 * _9257;
                        precise float _9266 = _9265 + _9259;
                        precise float _9267 = _8083 * _9257;
                        precise float _9268 = _9267 + _9260;
                        precise float _9269 = _8283 * _9261;
                        precise float _9270 = _9269 + 0.0f;
                        precise float _9271 = _8316 * _9261;
                        precise float _9272 = _9271 + 0.0f;
                        precise float _9273 = _8303 * _9261;
                        precise float _9274 = _9273 + 0.0f;
                        precise float _9275 = _9214 * _9166;
                        precise float _9276 = _8091 * _9166;
                        precise float _9277 = _9230 * _9254;
                        precise float _9278 = _9277 + _9262;
                        precise float _9279 = _8099 + _9268;
                        precise float _9280 = _9206 * _9254;
                        precise float _9281 = _9280 + _9275;
                        precise float _9282 = _8083 * _9254;
                        precise float _9283 = _9282 + _9276;
                        precise float _9284 = _9222 + _9264;
                        precise float _9285 = _9222 + _9281;
                        precise float _9287 = _8210 - abs(heap_Texture2D_float4(_9089).Load(int3(uint2((int(_9132) > int(_9136)) ? _9132 : _9136, (int(_9111) > int(_9115)) ? _9111 : _9115), 0u)).x);
                        precise float _9288 = _8099 + _9283;
                        precise float _9290 = _8210 - abs(heap_Texture2D_float4(_9089).Load(int3(uint2((int(_9141) > int(_9145)) ? _9141 : _9145, (int(_9153) > int(_9157)) ? _9153 : _9157), 0u)).x);
                        precise float _9291 = 255.0f * _9170.x;
                        precise float _9292 = 255.0f * _9170.y;
                        precise float _9293 = 1.0f / _9287;
                        precise float _9294 = 255.0f * _9170.z;
                        precise float _9295 = _9246 + _9278;
                        precise float _9298 = 1.0f / _9290;
                        precise float _9300 = 1.0f - _9170.w;
                        uint _9301 = asuint(_9300);
                        uint _9303 = (uint(_9292) << 8u) | uint(_9291);
                        precise float _9304 = _9198 * _9293;
                        precise float _9305 = _9246 + _9266;
                        precise float _9308 = _9198 * _9298;
                        precise float _9310 = (-0.0f) - _9274;
                        precise float _9311 = _9304 * _9288;
                        precise float _9312 = _9311 + _9310;
                        precise float _9315 = (-0.0f) - _9270;
                        precise float _9316 = _9308 * _9284;
                        precise float _9317 = _9316 + _9315;
                        precise float _9318 = _9304 * _9285;
                        precise float _9319 = _9318 + _9315;
                        precise float _9321 = _9308 * _9279;
                        precise float _9322 = _9321 + _9310;
                        precise float _9323 = (-0.0f) - _9272;
                        precise float _9324 = _9304 * _9295;
                        precise float _9325 = _9324 + _9323;
                        precise float _9326 = _9312 * _9317;
                        precise float _9327 = _9308 * _9305;
                        precise float _9328 = _9327 + _9323;
                        precise float _9329 = 0.00024420025874860584735870361328125f * float(4095u & _9303);
                        precise float _9330 = _9325 * _9322;
                        precise float _9331 = (-0.0f) - _9326;
                        precise float _9332 = _9319 * _9322;
                        precise float _9333 = _9332 + _9331;
                        precise float _9335 = _9319 * _9328;
                        precise float _9336 = _9329 * 2.0f;
                        precise float _9337 = _9336 + (-1.0f);
                        precise float _9338 = (-0.0f) - _9330;
                        precise float _9339 = _9312 * _9328;
                        precise float _9340 = _9339 + _9338;
                        precise float _9341 = _9333 * _9333;
                        precise float _9342 = 0.00024420025874860584735870361328125f * float((((uint(_9294) << 16u) | _9303) >> 12u) & 4095u);
                        precise float _9343 = (-0.0f) - _9335;
                        precise float _9344 = _9325 * _9317;
                        precise float _9345 = _9344 + _9343;
                        precise float _9346 = _9340 * _9340;
                        precise float _9347 = _9346 + _9341;
                        precise float _9348 = _9342 * 2.0f;
                        precise float _9349 = _9348 + (-1.0f);
                        precise float _9351 = 1.0f - abs(_9337);
                        precise float _9352 = _9345 * _9345;
                        precise float _9353 = _9352 + _9347;
                        precise float _9356 = _9351 - abs(_9349);
                        float _9357 = rsqrt(_9353);
                        precise float _9358 = (-0.0f) - _9356;
                        float _9364 = clamp(((asuint(_9358) & 2147483647u) == 0u) ? _9358 : max(_9358, _9358), 0.0f, 1.0f);
                        bool _9365 = _8003 && (0.0f <= _9349);
                        precise float _9370 = (-0.0f) - _9364;
                        precise float _9374 = _9357 * _9333;
                        precise float _9375 = _9357 * _9340;
                        precise float _9376 = _9349 + ((_200 ? (_7930 ? false : _9365) : (_7930 ? false : (_7991 && _9365))) ? _9370 : _9364);
                        bool _9377 = _8003 && (_9108 != _9126);
                        precise float _9384 = _9357 * _9345;
                        float _9385 = asfloat((_200 ? (_7930 ? false : _9377) : (_7930 ? false : (_7991 && _9377))) ? 3212836864u : 1065353216u);
                        precise float _9386 = _9385 * _9374;
                        bool _9387 = _8003 && (0.0f <= _9337);
                        precise float _9393 = _9385 * _9375;
                        precise float _9394 = _9385 * _9384;
                        precise float _9395 = _9386 * _9386;
                        precise float _9396 = _9337 + ((_200 ? (_7930 ? false : _9387) : (_7930 ? false : (_7991 && _9387))) ? _9370 : _9364);
                        precise float _9397 = _9376 * _9376;
                        precise float _9398 = _9393 * _9393;
                        precise float _9399 = _9398 + _9395;
                        precise float _9400 = _9396 * _9396;
                        precise float _9401 = _9400 + _9397;
                        precise float _9402 = _9394 * _9394;
                        precise float _9403 = _9402 + _9399;
                        precise float _9404 = _9356 * _9356;
                        precise float _9405 = _9404 + _9401;
                        float _9406 = rsqrt(_9403);
                        float _9407 = rsqrt(_9405);
                        precise float _9408 = _9396 * _9407;
                        uint _9409 = asuint(_9408);
                        precise float _9410 = _9376 * _9407;
                        uint _9411 = asuint(_9410);
                        precise float _9412 = _9356 * _9407;
                        uint _9413 = asuint(_9412);
                        precise float _9414 = _9406 * _9393;
                        precise float _9415 = _9406 * _9386;
                        precise float _9416 = _9406 * _9394;
                        bool _9418 = 0u == (128u & _9079);
                        bool _9419 = !_9418;
                        uint _10302;
                        uint _10303;
                        uint _10304;
                        uint _10305;
                        uint _10306;
                        uint _10307;
                        if (_200 ? _9419 : (_7991 ? _9419 : true))
                        {
                            _10302 = _9079;
                            _10303 = _8813;
                            _10304 = 0u;
                            _10305 = _8339;
                            _10306 = _8337;
                            _10307 = _8335;
                        }
                        else
                        {
                            uint _9434 = 9216u & _9079;
                            float4 _9435 = heap_Texture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((min((((_204 + 1856u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0))), NULL_SLOT)).Load(int3(uint2(_99, _143), 0u));
                            float _9437 = _9435.x;
                            float _9439 = _9435.z;
                            float _9441 = _9435.w;
                            uint _9442 = asuint(_9441);
                            bool _9443 = 0u == _9434;
                            bool _9444 = !_9443;
                            uint _9693;
                            uint _9694;
                            uint _9695;
                            uint _9696;
                            uint _9697;
                            uint _9698;
                            if (_200 ? _9444 : (_7991 ? _9444 : true))
                            {
                                _9693 = _9079;
                                _9694 = asuint(_8806.y);
                                _9695 = asuint(_8806.z);
                                _9696 = _8142;
                                _9697 = _8813;
                                _9698 = _9434;
                            }
                            else
                            {
                                uint _9447 = 5u & _9079;
                                bool _9448 = 5u != _9447;
                                bool _9449 = !_9448;
                                uint _31948;
                                uint _31950;
                                uint _31952;
                                uint _31954;
                                uint _31956;
                                uint _31958;
                                if (_200 ? _9449 : (_7991 ? _9449 : true))
                                {
                                    _31948 = _9079;
                                    _31950 = 0u;
                                    _31952 = _9447;
                                    _31954 = _8142;
                                    _31956 = _8813;
                                    _31958 = 0u;
                                }
                                else
                                {
                                    uint _9453 = 3u & _9079;
                                    uint _9454 = 4097u & _9079;
                                    bool _9455 = 32769u != (32769u & _9079);
                                    bool _9456 = 3u != _9453;
                                    bool _9457 = 4097u != _9454;
                                    bool _9460 = _9455 ? (_9456 ? (!_9457) : true) : true;
                                    uint _31947;
                                    uint _31949;
                                    uint _31951;
                                    uint _31953;
                                    uint _31955;
                                    uint _31957;
                                    if (_200 ? _9460 : (_7991 ? _9460 : true))
                                    {
                                        _31947 = _9079;
                                        _31949 = 0u;
                                        _31951 = _9453;
                                        _31953 = _9454;
                                        _31955 = _8813;
                                        _31957 = 0u;
                                    }
                                    else
                                    {
                                        bool _9464 = 12u == (12u & _9079);
                                        bool _9465 = !_9464;
                                        uint _9551;
                                        uint _9552;
                                        if (_200 ? _9465 : (_7991 ? _9465 : true))
                                        {
                                            _9551 = _9453;
                                            _9552 = 0u;
                                        }
                                        else
                                        {
                                            bool _9471 = !(1u == (1u & (_9079 >> 5u)));
                                            uint _9535;
                                            if (_200 ? _9471 : (_7991 ? _9471 : true))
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
                                                if (_200 ? _9481 : (_7991 ? _9481 : true))
                                                {
                                                    _9508 = 0u;
                                                }
                                                else
                                                {
                                                    uint _9488 = asuint(asfloat(table_lists.Load<uint>((_865 >> 2u) * 4 + 0)));
                                                    uint _9489 = min(_9488, NULL_SLOT);
                                                    uint _9498 = asuint(asfloat(view_shifts.Load<uint>((min((min(_9488, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                                                    uint _9499 = 1504u + _9498;
                                                    _9508 = asuint(asfloat(heap_ByteAddressBuffer(_9489).Load<uint>((min(((_9499 < _9498) ? 1504u : _9499), 2147483584u) >> 2u) * 4 + 0)));
                                                }
                                                uint _31969;
                                                if (_200 ? _9480 : (_7991 ? _9480 : true))
                                                {
                                                    _31969 = _9508;
                                                }
                                                else
                                                {
                                                    uint _9515 = asuint(asfloat(table_lists.Load<uint>((_865 >> 2u) * 4 + 0)));
                                                    uint _9516 = min(_9515, NULL_SLOT);
                                                    uint _9525 = asuint(asfloat(view_shifts.Load<uint>((min((min(_9515, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                                                    uint _9526 = 1508u + _9525;
                                                    _31969 = asuint(asfloat(heap_ByteAddressBuffer(_9516).Load<uint>((min(((_9526 < _9525) ? 1508u : _9526), 2147483584u) >> 2u) * 4 + 0)));
                                                }
                                                _9535 = _31969;
                                            }
                                            bool _9545 = _8003 && (_9418 && (_9443 && (_9448 && (_9455 && (_9456 && (_9457 && (_9464 && (0.0f < _8812))))))));
                                            _9551 = (_200 ? (_7930 ? false : _9545) : (_7930 ? false : (_7991 && _9545))) ? (16u | _9079) : _9079;
                                            _9552 = _9535;
                                        }
                                        uint _9683;
                                        uint _9684;
                                        uint _9685;
                                        uint _9686;
                                        if (_200 ? _9464 : (_7991 ? _9464 : true))
                                        {
                                            _9683 = _9551;
                                            _9684 = _9454;
                                            _9685 = _8813;
                                            _9686 = _9552;
                                        }
                                        else
                                        {
                                            uint _9555 = 10u & _9079;
                                            bool _9556 = 10u == _9555;
                                            bool _9558 = _200 ? _9556 : (_7991 && _9556);
                                            uint _9559 = 16u | _9079;
                                            bool _9561 = 0.0f < _8812;
                                            bool _9570 = _8003 && (_9418 && (_9443 && (_9448 && (_9455 && (_9456 && (_9457 && (_9464 ? false : (_9556 && _9561))))))));
                                            uint _31959;
                                            uint _31960;
                                            uint _31961;
                                            if (_200 ? _9556 : (_7991 ? _9556 : true))
                                            {
                                                _31959 = _9558 ? ((_200 ? (_7930 ? false : _9570) : (_7930 ? false : (_7991 && _9570))) ? (_9558 ? _9559 : _9555) : _9079) : _9551;
                                                _31960 = _9454;
                                                _31961 = _8813;
                                            }
                                            else
                                            {
                                                uint _9579 = 32832u & _9079;
                                                bool _9580 = 32832u != _9579;
                                                bool _9581 = !_9580;
                                                uint _9677;
                                                uint _9678;
                                                uint _9679;
                                                if (_200 ? _9581 : (_7991 ? _9581 : true))
                                                {
                                                    _9677 = _9079;
                                                    _9678 = 0u;
                                                    _9679 = _9454;
                                                }
                                                else
                                                {
                                                    uint _9584 = 4096u & _9079;
                                                    bool _9585 = 0u == _9584;
                                                    bool _9586 = !_9585;
                                                    uint _9649;
                                                    uint _9650;
                                                    uint _9651;
                                                    if (_200 ? _9586 : (_7991 ? _9586 : true))
                                                    {
                                                        _9649 = _9584;
                                                        _9650 = _9579;
                                                        _9651 = _9454;
                                                    }
                                                    else
                                                    {
                                                        uint _9589 = 16u & _9079;
                                                        bool _9590 = 0u == _9589;
                                                        bool _9591 = !_9590;
                                                        uint _9622;
                                                        uint _9623;
                                                        uint _9624;
                                                        if (_200 ? _9591 : (_7991 ? _9591 : true))
                                                        {
                                                            _9622 = _9589;
                                                            _9623 = _9579;
                                                            _9624 = _9454;
                                                        }
                                                        else
                                                        {
                                                            uint _9594 = 16897u & _9079;
                                                            bool _9595 = 0u == _9594;
                                                            bool _9598 = _200 ? _9595 : (_7991 && _9595);
                                                            bool _9613 = _8003 && (_9418 && (_9443 && (_9448 && (_9455 && (_9456 && (_9457 && (_9464 ? false : (_9556 ? false : (_9580 && (_9585 && (_9590 && (_9595 && ((0u != _9079) && _9561)))))))))))));
                                                            bool _9617 = _200 ? (_7930 ? false : _9613) : (_7930 ? false : (_7991 && _9613));
                                                            _9622 = _9598 ? (_9617 ? _8813 : 0u) : 0u;
                                                            _9623 = _9598 ? (_9617 ? (_9598 ? _9559 : _9079) : _9079) : _9079;
                                                            _9624 = _9594;
                                                        }
                                                        uint _31966;
                                                        uint _31967;
                                                        uint _31968;
                                                        if (_200 ? _9590 : (_7991 ? _9590 : true))
                                                        {
                                                            _31966 = _9622;
                                                            _31967 = _9623;
                                                            _31968 = _9624;
                                                        }
                                                        else
                                                        {
                                                            bool _9627 = 27u == _8894;
                                                            bool _9629 = _200 ? _9627 : (_7991 && _9627);
                                                            precise float _9630 = 255.0f * _8812;
                                                            precise float _9644 = 0.066666670143604278564453125f * asfloat(_9629 ? asuint(float((_9629 ? (((_9629 ? uint(asfloat(_9629 ? asuint(_9630) : _9622)) : _9622) >> 4u) & 15u) : _9622) & 255u)) : _9622);
                                                            _31966 = _9629 ? asuint(_9644) : _8813;
                                                            _31967 = _9079;
                                                            _31968 = _9624;
                                                        }
                                                        _9649 = _31966;
                                                        _9650 = _31967;
                                                        _9651 = _31968;
                                                    }
                                                    uint _31963;
                                                    uint _31964;
                                                    uint _31965;
                                                    if (_200 ? _9585 : (_7991 ? _9585 : true))
                                                    {
                                                        _31963 = _9650;
                                                        _31964 = _9649;
                                                        _31965 = _9651;
                                                    }
                                                    else
                                                    {
                                                        bool _9655 = 131088u == (131088u & _9079);
                                                        bool _9657 = _200 ? _9655 : (_7991 && _9655);
                                                        precise float _9658 = 255.0f * _8812;
                                                        precise float _9672 = 0.066666670143604278564453125f * asfloat(_9657 ? asuint(float((_9657 ? (((_9657 ? uint(asfloat(_9657 ? asuint(_9658) : 0u)) : 0u) >> 4u) & 15u) : 0u) & 255u)) : 0u);
                                                        _31963 = _9079;
                                                        _31964 = _9657 ? asuint(_9672) : 0u;
                                                        _31965 = _9651;
                                                    }
                                                    _9677 = _31963;
                                                    _9678 = _31964;
                                                    _9679 = _31965;
                                                }
                                                _31959 = _9677;
                                                _31960 = _9679;
                                                _31961 = _9678;
                                            }
                                            _9683 = _31959;
                                            _9684 = _31960;
                                            _9685 = _31961;
                                            _9686 = 0u;
                                        }
                                        _31947 = _9683;
                                        _31949 = _9685;
                                        _31951 = _9683;
                                        _31953 = _9684;
                                        _31955 = _9685;
                                        _31957 = _9686;
                                    }
                                    _31948 = _31947;
                                    _31950 = _31949;
                                    _31952 = _31951;
                                    _31954 = _31953;
                                    _31956 = _31955;
                                    _31958 = _31957;
                                }
                                _9693 = _31948;
                                _9694 = _31950;
                                _9695 = _31952;
                                _9696 = _31954;
                                _9697 = _31956;
                                _9698 = _31958;
                            }
                            uint _31901;
                            uint _31903;
                            uint _31905;
                            uint _31907;
                            uint _31909;
                            uint _31911;
                            if (_200 ? _9443 : (_7991 ? _9443 : true))
                            {
                                _31901 = _9693;
                                _31903 = _9694;
                                _31905 = _9698;
                                _31907 = _8339;
                                _31909 = _8337;
                                _31911 = _8335;
                            }
                            else
                            {
                                precise float _9713 = _8110 * _147;
                                precise float _9714 = _9713 + _145;
                                uint _9715 = uint(_9714);
                                uint _9723 = (1u << (_9715 & 31u)) & asuint(heap_Buffer_float4(min(asuint(asfloat(table_lists.Load<uint>((min((((_204 + 160u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0))), NULL_SLOT)).Load(min((_9715 >> 5u), 134217727u)).x);
                                uint _9724 = 8192u & _9693;
                                bool _9725 = 0u != _9723;
                                bool _9726 = 0u == _9724;
                                bool _9727 = !_9726;
                                uint _10176;
                                uint _10177;
                                uint _10178;
                                uint _10179;
                                uint _10180;
                                uint _10181;
                                uint _10182;
                                uint _10183;
                                uint _10184;
                                uint _10185;
                                uint _10186;
                                uint _10187;
                                if (_200 ? _9727 : (_7991 ? _9727 : true))
                                {
                                    _10176 = _9693;
                                    _10177 = _9694;
                                    _10178 = _9696;
                                    _10179 = _9724;
                                    _10180 = _9697;
                                    _10181 = _9698;
                                    _10182 = _9409;
                                    _10183 = _9411;
                                    _10184 = _9413;
                                    _10185 = _8339;
                                    _10186 = _8337;
                                    _10187 = _8335;
                                }
                                else
                                {
                                    bool _9732 = 1u == (1u & (_9693 >> 10u));
                                    bool _9733 = !_9732;
                                    uint _31923;
                                    uint _31925;
                                    uint _31926;
                                    uint _31927;
                                    uint _31928;
                                    uint _31929;
                                    uint _31930;
                                    uint _31931;
                                    uint _31932;
                                    uint _31933;
                                    uint _31934;
                                    if (_200 ? _9733 : (_7991 ? _9733 : true))
                                    {
                                        _31923 = _9693;
                                        _31925 = _9696;
                                        _31926 = 0u;
                                        _31927 = 0u;
                                        _31928 = 0u;
                                        _31929 = _9409;
                                        _31930 = _9411;
                                        _31931 = _9413;
                                        _31932 = _8339;
                                        _31933 = _8337;
                                        _31934 = _8335;
                                    }
                                    else
                                    {
                                        uint _9740 = asuint(asfloat(table_lists.Load<uint>((_865 >> 2u) * 4 + 0)));
                                        uint _9741 = min(_9740, NULL_SLOT);
                                        uint _9750 = asuint(asfloat(view_shifts.Load<uint>((min((min(_9740, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                                        precise float _9751 = 255.0f * _9435.y;
                                        precise float _9753 = 255.0f * asfloat(_9696);
                                        precise float _9754 = 255.0f * _9437;
                                        uint _9755 = uint(_9751);
                                        uint _9761 = ((_9755 << 8u) & 1792u) | uint(_9754);
                                        uint _9764 = 1500u + _9750;
                                        bool _9778 = _8003 && (_9418 && (_9443 ? false : (_9726 && (_9732 && (0u == (8u & _9755))))));
                                        uint _9783 = (_200 ? (_7930 ? false : _9778) : (_7930 ? false : (_7991 && _9778))) ? asuint(_9439) : 0u;
                                        bool _9784 = 2047u != _9761;
                                        bool _9785 = !_9784;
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
                                        if (_200 ? _9785 : (_7991 ? _9785 : true))
                                        {
                                            _9987 = 1065353216u;
                                            _9988 = 0u;
                                            _9989 = 0u;
                                            _9990 = 0u;
                                            _9991 = 1065353216u;
                                            _9992 = _8339;
                                            _9993 = _8337;
                                            _9994 = 0u;
                                            _9995 = _8335;
                                            _9996 = 0u;
                                            _9997 = 0u;
                                            _9998 = 1065353216u;
                                        }
                                        else
                                        {
                                            uint _9796 = asuint(asfloat(table_lists.Load<uint>((min((((_204 + 480u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                                            uint _9797 = min(_9796, NULL_SLOT);
                                            uint _9806 = asuint(asfloat(view_shifts.Load<uint>((min((min(_9796, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                                            uint _9807 = _9761 * 32u;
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
                                            uint _31935;
                                            uint _31936;
                                            uint _31937;
                                            uint _31938;
                                            uint _31939;
                                            uint _31940;
                                            uint _31941;
                                            uint _31942;
                                            uint _31943;
                                            uint _31944;
                                            uint _31945;
                                            uint _31946;
                                            if (_200 ? _9899 : (_7991 ? _9899 : true))
                                            {
                                                _31935 = _9874;
                                                _31936 = _9871;
                                                _31937 = _9843;
                                                _31938 = _9845;
                                                _31939 = _9847;
                                                _31940 = _8339;
                                                _31941 = _8337;
                                                _31942 = _9869;
                                                _31943 = _8335;
                                                _31944 = _9893;
                                                _31945 = _9897;
                                                _31946 = _9895;
                                            }
                                            else
                                            {
                                                precise float _9902 = 1.0f - _9439;
                                                uint _9911 = asuint(asfloat(table_lists.Load<uint>((min((((_204 + 2112u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                                                bool _9913 = (_9911 >> 31u) != 0u;
                                                uint _9917 = min((_9913 ? HEAP_VIEW_SLOT : _9911), NULL_SLOT);
                                                uint _9921 = min(((_9913 ? (_9911 << 4u) : 0u) + 48u), 2147483584u) >> 2u;
                                                float4 _9929 = asfloat(uint4(_914, _914, heap_ByteAddressBuffer(_9917).Load<uint>((_9921 + 2u) * 4 + 0), heap_ByteAddressBuffer(_9917).Load<uint>((_9921 + 3u) * 4 + 0)));
                                                float _9930 = _9929.z;
                                                float _9931 = _9929.w;
                                                precise float _9945 = _9931 * asfloat(_9694);
                                                precise float _9947 = _9931 * asfloat(_9695);
                                                float4 _9950 = heap_Texture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((min((((_204 + 704u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0))), NULL_SLOT)).SampleLevel(_63, float2(_9945, _9947), 0.0f);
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
                                                _31935 = _9874;
                                                _31936 = _9871;
                                                _31937 = _9843;
                                                _31938 = _9845;
                                                _31939 = _9847;
                                                _31940 = asuint(_9983);
                                                _31941 = asuint(_9981);
                                                _31942 = _9869;
                                                _31943 = asuint(_9985);
                                                _31944 = _9893;
                                                _31945 = _9897;
                                                _31946 = _9895;
                                            }
                                            _9987 = _31935;
                                            _9988 = _31936;
                                            _9989 = _31937;
                                            _9990 = _31938;
                                            _9991 = _31939;
                                            _9992 = _31940;
                                            _9993 = _31941;
                                            _9994 = _31942;
                                            _9995 = _31943;
                                            _9996 = _31944;
                                            _9997 = _31945;
                                            _9998 = _31946;
                                        }
                                        float _9999 = asfloat(_9992);
                                        precise float _10000 = _9408 - _9999;
                                        float _10001 = asfloat(_9993);
                                        precise float _10002 = _9410 - _10001;
                                        float _10003 = asfloat(_9995);
                                        precise float _10004 = _9412 - _10003;
                                        float _10005 = asfloat(_9783);
                                        precise float _10007 = _9300 * _10000;
                                        precise float _10008 = _10007 + _9999;
                                        precise float _10009 = _9300 * _10002;
                                        precise float _10010 = _10009 + _10001;
                                        precise float _10011 = _9300 * _10004;
                                        precise float _10012 = _10011 + _10003;
                                        precise float _10014 = _10010 * _10010;
                                        precise float _10015 = _10008 * _10008;
                                        precise float _10016 = _10015 + _10014;
                                        precise float _10017 = _10012 * _10012;
                                        precise float _10018 = _10017 + _10016;
                                        float _10019 = rsqrt(_10018);
                                        precise float _10020 = _10008 * _10019;
                                        precise float _10022 = _10010 * _10019;
                                        precise float _10024 = _10012 * _10019;
                                        bool _10027 = _9784 ? (!(0.01960784383118152618408203125f < _10005)) : true;
                                        uint _10160;
                                        uint _10161;
                                        uint _10162;
                                        uint _10163;
                                        uint _10164;
                                        if (_200 ? _10027 : (_7991 ? _10027 : true))
                                        {
                                            _10160 = _9783;
                                            _10161 = 1u | _9693;
                                            _10162 = _8339;
                                            _10163 = _8337;
                                            _10164 = _8335;
                                        }
                                        else
                                        {
                                            precise float _10031 = asfloat(_9695) * 2.0f;
                                            precise float _10032 = _10031 + (-1.0f);
                                            precise float _10034 = asfloat(_9694) * 2.0f;
                                            precise float _10035 = _10034 + (-1.0f);
                                            precise float _10037 = _10032 * asfloat(_9998);
                                            precise float _10038 = _10032 * _10032;
                                            precise float _10040 = _10032 * asfloat(_9996);
                                            precise float _10042 = _10032 * asfloat(_9997);
                                            precise float _10044 = _10035 * asfloat(_9994);
                                            precise float _10045 = _10044 + _10037;
                                            precise float _10046 = _10035 * _10035;
                                            precise float _10047 = _10046 + _10038;
                                            precise float _10049 = _10035 * asfloat(_9987);
                                            precise float _10050 = _10049 + _10040;
                                            precise float _10052 = _10035 * asfloat(_9988);
                                            precise float _10053 = _10052 + _10042;
                                            precise float _10054 = _10045 * _10045;
                                            uint _10064 = asuint(asfloat(table_lists.Load<uint>((min((((_204 + 2112u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                                            bool _10066 = (_10064 >> 31u) != 0u;
                                            uint _10070 = min((_10066 ? HEAP_VIEW_SLOT : _10064), NULL_SLOT);
                                            uint _10074 = min(((_10066 ? (_10064 << 4u) : 0u) + 80u), 2147483584u) >> 2u;
                                            float3 _10084 = asfloat(uint3(heap_ByteAddressBuffer(_10070).Load<uint>(_10074 * 4 + 0), heap_ByteAddressBuffer(_10070).Load<uint>((_10074 + 1u) * 4 + 0), heap_ByteAddressBuffer(_10070).Load<uint>((_10074 + 2u) * 4 + 0)));
                                            float _10086 = _10084.y;
                                            precise float _10088 = _10050 * _10050;
                                            precise float _10089 = _10088 + _10054;
                                            precise float _10090 = _10053 * _10053;
                                            precise float _10091 = _10090 + _10089;
                                            precise float _10092 = sqrt(_10047) * _10084.x;
                                            precise float _10096 = (-0.0f) - rsqrt(_10091);
                                            float _10097 = asfloat(_9990);
                                            precise float _10098 = (-0.0f) - _10097;
                                            precise float _10099 = _10045 * _10096;
                                            precise float _10100 = _10099 + _10098;
                                            float _10101 = asfloat(_9989);
                                            precise float _10102 = (-0.0f) - _10101;
                                            precise float _10103 = _10050 * _10096;
                                            precise float _10104 = _10103 + _10102;
                                            float _10105 = asfloat(_9991);
                                            precise float _10106 = (-0.0f) - _10105;
                                            precise float _10107 = _10053 * _10096;
                                            precise float _10108 = _10107 + _10106;
                                            precise float _10109 = _10084.z * log2(clamp(_10092, 0.0f, 1.0f));
                                            precise float _10110 = _10086 * _10100;
                                            precise float _10111 = _10110 + _10097;
                                            precise float _10112 = _10086 * _10104;
                                            precise float _10113 = _10112 + _10101;
                                            precise float _10114 = _10086 * _10108;
                                            precise float _10115 = _10114 + _10105;
                                            float _10116 = exp2(_10109);
                                            precise float _10117 = _10097 - _10111;
                                            precise float _10118 = _10101 - _10113;
                                            precise float _10119 = _10117 * _10116;
                                            precise float _10120 = _10119 + _10111;
                                            precise float _10121 = _10105 - _10115;
                                            precise float _10122 = _10118 * _10116;
                                            precise float _10123 = _10122 + _10113;
                                            precise float _10124 = _10120 * _10120;
                                            precise float _10125 = _10121 * _10116;
                                            precise float _10126 = _10125 + _10115;
                                            precise float _10127 = _10123 * _10123;
                                            precise float _10128 = _10127 + _10124;
                                            precise float _10129 = _10126 * _10126;
                                            precise float _10130 = _10129 + _10128;
                                            float _10131 = rsqrt(_10130);
                                            precise float _10132 = (-0.0f) - _8336;
                                            precise float _10133 = _10120 * _10131;
                                            precise float _10134 = _10133 + _10132;
                                            precise float _10135 = (-0.0f) - _8338;
                                            precise float _10136 = _10123 * _10131;
                                            precise float _10137 = _10136 + _10135;
                                            precise float _10138 = _10126 * _10131;
                                            precise float _10139 = _10138 + _8356;
                                            precise float _10140 = _10005 * _10134;
                                            precise float _10141 = _10140 + _8336;
                                            precise float _10142 = _10005 * _10137;
                                            precise float _10143 = _10142 + _8338;
                                            precise float _10144 = _10005 * _10139;
                                            precise float _10145 = _10144 + _8334;
                                            precise float _10146 = _10141 * _10141;
                                            precise float _10147 = _10143 * _10143;
                                            precise float _10148 = _10147 + _10146;
                                            precise float _10149 = _10145 * _10145;
                                            precise float _10150 = _10149 + _10148;
                                            float _10151 = rsqrt(_10150);
                                            precise float _10153 = _10151 * _10141;
                                            precise float _10155 = _10151 * _10143;
                                            precise float _10157 = _10151 * _10145;
                                            _10160 = asuint(_10151);
                                            _10161 = 2053u | _9693;
                                            _10162 = asuint(_10155);
                                            _10163 = asuint(_10153);
                                            _10164 = asuint(_10157);
                                        }
                                        _31923 = _10161;
                                        _31925 = _10160;
                                        _31926 = (uint(_9753) >> 6u) & 1u;
                                        _31927 = _9301;
                                        _31928 = asuint(asfloat(heap_ByteAddressBuffer(_9741).Load<uint>((min(((_9764 < _9750) ? 1500u : _9764), 2147483584u) >> 2u) * 4 + 0)));
                                        _31929 = asuint(_10020);
                                        _31930 = asuint(_10022);
                                        _31931 = asuint(_10024);
                                        _31932 = _10162;
                                        _31933 = _10163;
                                        _31934 = _10164;
                                    }
                                    _10176 = _31923;
                                    _10177 = 0u;
                                    _10178 = _31925;
                                    _10179 = _31926;
                                    _10180 = _31927;
                                    _10181 = _31928;
                                    _10182 = _31929;
                                    _10183 = _31930;
                                    _10184 = _31931;
                                    _10185 = _31932;
                                    _10186 = _31933;
                                    _10187 = _31934;
                                }
                                uint _10249;
                                uint _10250;
                                uint _10251;
                                uint _10252;
                                uint _10253;
                                uint _10254;
                                uint _10255;
                                uint _10256;
                                uint _10257;
                                uint _10258;
                                uint _10259;
                                if (_200 ? _9726 : (_7991 ? _9726 : true))
                                {
                                    _10249 = _10176;
                                    _10250 = _10177;
                                    _10251 = _10179;
                                    _10252 = _10180;
                                    _10253 = _10181;
                                    _10254 = _10182;
                                    _10255 = _10183;
                                    _10256 = _10184;
                                    _10257 = _10185;
                                    _10258 = _10186;
                                    _10259 = _10187;
                                }
                                else
                                {
                                    precise float _10190 = 255.0f * _9437;
                                    uint _10191 = 16u | _10176;
                                    uint _10192 = uint(_10190);
                                    bool _10195 = _8003 && (_9418 && (_9443 ? false : _9725));
                                    uint _10201 = 127u & _10192;
                                    uint _10203 = (_10192 & 128u) | _9723;
                                    bool _10204 = 0u != _10203;
                                    bool _10206 = _200 ? _10204 : (_7991 && _10204);
                                    precise float _10208 = 255.0f * asfloat(_10178);
                                    uint _10216 = _10206 ? (((_10206 ? uint(asfloat(_10206 ? asuint(_10208) : _10203)) : _10203) >> 6u) & 1u) : 0u;
                                    bool _10217 = !_9725;
                                    uint _31912;
                                    uint _31913;
                                    uint _31914;
                                    uint _31915;
                                    uint _31916;
                                    uint _31917;
                                    uint _31918;
                                    uint _31919;
                                    uint _31920;
                                    uint _31921;
                                    uint _31922;
                                    if (_200 ? _10217 : (_7991 ? _10217 : true))
                                    {
                                        _31912 = _10191;
                                        _31913 = _9442;
                                        _31914 = _10216;
                                        _31915 = 0u;
                                        _31916 = _10201;
                                        _31917 = _10182;
                                        _31918 = _10183;
                                        _31919 = _10184;
                                        _31920 = _8339;
                                        _31921 = _8337;
                                        _31922 = _8335;
                                    }
                                    else
                                    {
                                        precise float _10221 = asfloat(_10183) - _8336;
                                        precise float _10223 = asfloat(_10182) - _8338;
                                        precise float _10225 = asfloat(_10184) - _8334;
                                        float _10226 = asfloat((_200 ? (_7930 ? false : _10195) : (_7930 ? false : (_7991 && _10195))) ? _9301 : 0u);
                                        precise float _10227 = _10221 * _10226;
                                        precise float _10228 = _10227 + _8336;
                                        precise float _10229 = _10223 * _10226;
                                        precise float _10230 = _10229 + _8338;
                                        precise float _10231 = _10225 * _10226;
                                        precise float _10232 = _10231 + _8334;
                                        precise float _10233 = _10228 * _10228;
                                        precise float _10234 = _10230 * _10230;
                                        precise float _10235 = _10234 + _10233;
                                        precise float _10236 = _10232 * _10232;
                                        precise float _10237 = _10236 + _10235;
                                        float _10238 = rsqrt(_10237);
                                        precise float _10239 = _10230 * _10238;
                                        precise float _10241 = _10228 * _10238;
                                        precise float _10243 = _10232 * _10238;
                                        _31912 = _10191;
                                        _31913 = _9442;
                                        _31914 = _10216;
                                        _31915 = _9301;
                                        _31916 = _10201;
                                        _31917 = asuint(_10239);
                                        _31918 = asuint(_10241);
                                        _31919 = asuint(_10243);
                                        _31920 = _8339;
                                        _31921 = _8337;
                                        _31922 = _8335;
                                    }
                                    _10249 = _31912;
                                    _10250 = _31913;
                                    _10251 = _31914;
                                    _10252 = _31915;
                                    _10253 = _31916;
                                    _10254 = _31917;
                                    _10255 = _31918;
                                    _10256 = _31919;
                                    _10257 = _31920;
                                    _10258 = _31921;
                                    _10259 = _31922;
                                }
                                bool _10265 = (0u != _10251) ? (!(0u != ((_10249 & 1024u) | _9723))) : true;
                                uint _31900;
                                uint _31902;
                                uint _31904;
                                uint _31906;
                                uint _31908;
                                uint _31910;
                                if (_200 ? _10265 : (_7991 ? _10265 : true))
                                {
                                    _31900 = _10249;
                                    _31902 = _10250;
                                    _31904 = _10253;
                                    _31906 = _10257;
                                    _31908 = _10258;
                                    _31910 = _10259;
                                }
                                else
                                {
                                    float _10269 = asfloat(_10258);
                                    precise float _10270 = asfloat(_10255) - _10269;
                                    float _10272 = asfloat(_10257);
                                    precise float _10273 = asfloat(_10254) - _10272;
                                    float _10274 = asfloat(_10252);
                                    precise float _10275 = _10270 * _10274;
                                    precise float _10276 = _10275 + _10269;
                                    float _10278 = asfloat(_10259);
                                    precise float _10279 = asfloat(_10256) - _10278;
                                    precise float _10280 = _10273 * _10274;
                                    precise float _10281 = _10280 + _10272;
                                    precise float _10282 = _10276 * _10276;
                                    precise float _10283 = _10279 * _10274;
                                    precise float _10284 = _10283 + _10278;
                                    precise float _10285 = _10281 * _10281;
                                    precise float _10286 = _10285 + _10282;
                                    precise float _10287 = _10284 * _10284;
                                    precise float _10288 = _10287 + _10286;
                                    float _10289 = rsqrt(_10288);
                                    precise float _10290 = _10281 * _10289;
                                    precise float _10292 = _10276 * _10289;
                                    precise float _10294 = _10284 * _10289;
                                    _31900 = _10249;
                                    _31902 = _10250;
                                    _31904 = _10253;
                                    _31906 = asuint(_10290);
                                    _31908 = asuint(_10292);
                                    _31910 = asuint(_10294);
                                }
                                _31901 = _31900;
                                _31903 = _31902;
                                _31905 = _31904;
                                _31907 = _31906;
                                _31909 = _31908;
                                _31911 = _31910;
                            }
                            _10302 = _31901;
                            _10303 = _31903;
                            _10304 = _31905;
                            _10305 = _31907;
                            _10306 = _31909;
                            _10307 = _31911;
                        }
                        precise float _10308 = _8884 * _8336;
                        float _10309 = asfloat(_10303);
                        precise float _10311 = _8881 * _8338;
                        precise float _10312 = _10311 + _10308;
                        precise float _10313 = _8890 * _8334;
                        precise float _10314 = _10313 + _10312;
                        bool _10318 = _8003 && ((0.0f == _10309) ? (!(0.0f >= _10314)) : true);
                        uint _15044;
                        uint _15045;
                        uint _15046;
                        uint _15047;
                        bool _31191;
                        bool _32244;
                        if (countbits(WaveActiveBallot(_200 ? (_7930 ? false : _10318) : (_7930 ? false : (_7991 && _10318))).x) != 0u)
                        {
                            precise float _10328 = _9415 * asfloat(_10306);
                            bool _10330 = 0.0f < _10309;
                            bool _10331 = 5u != _8236;
                            precise float _10333 = _9414 * asfloat(_10305);
                            precise float _10334 = _10333 + _10328;
                            float _10335 = asfloat(2147483647u & asuint(_8314));
                            precise float _10336 = 0.5f * _10335;
                            precise float _10339 = _9416 * asfloat(_10307);
                            precise float _10340 = _10339 + _10334;
                            precise float _10341 = 0.004999999888241291046142578125f * _10336;
                            precise float _10342 = _10341 + 0.0f;
                            precise float _10344 = _10340 * _10340;
                            bool _10347 = _8003 && (_10330 && (_10331 && (0u == (3104u & _10302))));
                            float _10353 = asfloat((_200 ? (_7930 ? false : _10347) : (_7930 ? false : (_7991 && _10347))) ? 1000593162u : 981668463u);
                            precise float _10354 = _8722 * _10353;
                            precise float _10355 = _10354 + _10353;
                            precise float _10356 = (-0.0f) - _10344;
                            precise float _10357 = _10356 * _10344;
                            precise float _10358 = _10357 + 1.0f;
                            uint _10364 = asuint(asfloat(table_lists.Load<uint>((_1669 >> 2u) * 4 + 0)));
                            bool _10366 = (_10364 >> 31u) != 0u;
                            uint _10370 = min((_10366 ? HEAP_VIEW_SLOT : _10364), NULL_SLOT);
                            uint _10374 = min(((_10366 ? (_10364 << 4u) : 0u) + 256u), 2147483584u) >> 2u;
                            float2 _10381 = asfloat(uint2(heap_ByteAddressBuffer(_10370).Load<uint>(_10374 * 4 + 0), heap_ByteAddressBuffer(_10370).Load<uint>((_10374 + 1u) * 4 + 0)));
                            float _10382 = _10381.x;
                            bool _10384 = _8003 && _8293;
                            bool _10388 = _200 ? (_7930 ? false : _10384) : (_7930 ? false : (_7991 && _10384));
                            uint _10389 = _10388 ? 0u : asuint(_10342);
                            precise float _10390 = clamp(_10358, 0.0f, 1.0f) * _10355;
                            uint _10391 = asuint(_10390);
                            float _10399 = (((_10391 | _10389) & 2147483647u) == 0u) ? asfloat(_10391 & _10389) : max(_10390, asfloat(_10389));
                            precise float _10400 = _8338 * _10399;
                            precise float _10401 = _10400 + _8331;
                            uint _10402 = asuint(_10401);
                            precise float _10403 = _8336 * _10399;
                            precise float _10404 = _10403 + _8329;
                            uint _10405 = asuint(_10404);
                            precise float _10406 = _8334 * _10399;
                            precise float _10407 = _10406 + _8325;
                            uint _10408 = asuint(_10407);
                            bool _10409 = _8003 && _8640;
                            uint _10414 = (_200 ? (_7930 ? false : _10409) : (_7930 ? false : (_7991 && _10409))) ? 16u : 32u;
                            bool _10415 = _10382 <= _10335;
                            bool _10416 = !_10415;
                            uint _10543;
                            uint _10544;
                            if (_200 ? _10416 : (_7991 ? _10416 : true))
                            {
                                _10543 = _10414;
                                _10544 = asuint(_9416);
                            }
                            else
                            {
                                uint _10423 = asuint(asfloat(table_lists.Load<uint>((_865 >> 2u) * 4 + 0)));
                                uint _10424 = min(_10423, NULL_SLOT);
                                uint _10433 = asuint(asfloat(view_shifts.Load<uint>((min((min(_10423, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                                uint _10434 = 1532u + _10433;
                                uint _10443 = 1536u + _10433;
                                uint _10452 = 1520u + _10433;
                                precise float _10465 = 0.3333333432674407958984375f * float(asuint(asfloat(heap_ByteAddressBuffer(_10424).Load<uint>((min(((_10443 < _10433) ? 1536u : _10443), 2147483584u) >> 2u) * 4 + 0))) + _143);
                                precise float _10466 = 0.3333333432674407958984375f * float(asuint(asfloat(heap_ByteAddressBuffer(_10424).Load<uint>((min(((_10434 < _10433) ? 1532u : _10434), 2147483584u) >> 2u) * 4 + 0))) + _99);
                                float _10467 = frac(_10465);
                                float _10469 = (_10467 >= 1.0f) ? 0.999999940395355224609375f : _10467;
                                precise float _10470 = (-0.0f) - _10465;
                                bool _10473 = _8003 && (_10415 && (_10465 >= _10470));
                                precise float _10478 = (-0.0f) - _10469;
                                float _10480 = frac(_10466);
                                float _10482 = (_10480 >= 1.0f) ? 0.999999940395355224609375f : _10480;
                                precise float _10483 = (-0.0f) - _10466;
                                precise float _10485 = 3.0f * ((_200 ? (_7930 ? false : _10473) : (_7930 ? false : (_7991 && _10473))) ? _10469 : _10478);
                                bool _10487 = _8003 && (_10415 && (_10466 >= _10483));
                                precise float _10492 = (-0.0f) - _10482;
                                precise float _10494 = 3.0f * _10485;
                                precise float _10495 = 3.0f * ((_200 ? (_7930 ? false : _10487) : (_7930 ? false : (_7991 && _10487))) ? _10482 : _10492);
                                precise float _10496 = _10495 + _10494;
                                uint _10498 = asuint(asfloat(heap_ByteAddressBuffer(_10424).Load<uint>((min(((_10452 < _10433) ? 1520u : _10452), 2147483584u) >> 2u) * 4 + 0))) + uint(int(_10496));
                                uint _10503 = uint((954437177ull * uint64_t(_10498)) >> 32ull) >> 1u;
                                uint _10506 = _10498 - ((_10503 << 3u) + _10503);
                                bool _10507 = 0u != _10506;
                                bool _10509 = _200 ? _10507 : (_7991 && _10507);
                                precise float _10524 = 0.100000001490116119384765625f * asfloat(_10509 ? asuint(float((_10509 ? ((407331666u >> ((_10509 ? (28u & (_10509 ? ((_10506 << 2u) + 28u) : 1063675494u)) : 1063675494u) & 31u)) & 15u) : 1063675494u) & 255u)) : 1063675494u);
                                precise float _10527 = _10381.y - _10382;
                                precise float _10528 = _10335 - _10382;
                                precise float _10529 = 1.0f / _10527;
                                precise float _10530 = _10528 * _10529;
                                float _10531 = clamp(_10530, 0.0f, 1.0f);
                                bool _10536 = _8003 && (_10415 && (asfloat(_10509 ? asuint(_10524) : 1063675494u) > _10531));
                                _10543 = ((_200 ? (_7930 ? false : _10536) : (_7930 ? false : (_7991 && _10536))) ? 0u : 128u) | _10414;
                                _10544 = asuint(_10531);
                            }
                            bool _10545 = 0.0f > _10314;
                            bool _10548 = _10330 ? (_10331 ? (!_10545) : true) : true;
                            uint _10706;
                            uint _10707;
                            uint _10708;
                            if (_200 ? _10548 : (_7991 ? _10548 : true))
                            {
                                _10706 = _10402;
                                _10707 = _10405;
                                _10708 = _10408;
                            }
                            else
                            {
                                bool _10551 = 0u == _8236;
                                bool _10552 = !_10551;
                                uint _10629;
                                if (_200 ? _10552 : (_7991 ? _10552 : true))
                                {
                                    _10629 = 0u;
                                }
                                else
                                {
                                    uint _10563 = asuint(asfloat(table_lists.Load<uint>((min((((_204 + 608u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                                    uint _10564 = min(_10563, NULL_SLOT);
                                    uint _10573 = asuint(asfloat(view_shifts.Load<uint>((min((min(_10563, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                                    uint _10575 = (((uint(_8782) << 8u) | uint(_8783)) * 48u) + 12u;
                                    uint _10576 = _10575 + _10573;
                                    uint _10593 = asuint(asfloat(table_lists.Load<uint>((min((((_204 + 96u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                                    uint _10594 = min(_10593, NULL_SLOT);
                                    uint _10603 = asuint(asfloat(view_shifts.Load<uint>((min((min(_10593, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                                    uint _10606 = ((asuint(asfloat(heap_ByteAddressBuffer(_10564).Load<uint>((min(((_10576 < _10573) ? _10575 : _10576), 2147483584u) >> 2u) * 4 + 0))) >> 16u) * 32u) + 24u;
                                    uint _10607 = _10606 + _10603;
                                    bool _10623 = _8003 && (_10330 && (_10331 && (_10545 && (_10551 && (1u == (1u & (asuint(asfloat(heap_ByteAddressBuffer(_10594).Load<uint>((min(((_10607 < _10603) ? _10606 : _10607), 2147483584u) >> 2u) * 4 + 0))) >> 20u)))))));
                                    _10629 = (_200 ? (_7930 ? false : _10623) : (_7930 ? false : (_7991 && _10623))) ? 4294967295u : 0u;
                                }
                                bool _10630 = 4294967295u == _10629;
                                uint _31897;
                                uint _31898;
                                uint _31899;
                                if (_200 ? _10630 : (_7991 ? _10630 : true))
                                {
                                    _31897 = _10402;
                                    _31898 = _10405;
                                    _31899 = _10408;
                                }
                                else
                                {
                                    bool _10635 = !(0u != _10304);
                                    uint _10693;
                                    if (_200 ? _10635 : (_7991 ? _10635 : true))
                                    {
                                        _10693 = _10388 ? 1022739087u : 1036831949u;
                                    }
                                    else
                                    {
                                        uint _10646 = asuint(asfloat(table_lists.Load<uint>((min((((_204 + 640u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                                        uint _10647 = min(_10646, NULL_SLOT);
                                        uint _10656 = asuint(asfloat(view_shifts.Load<uint>((min((min(_10646, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                                        precise float _10657 = 1.0f - _10309;
                                        uint _10659 = _10304 * 48u;
                                        uint _10660 = _10659 + 36u;
                                        uint _10661 = _10660 + _10656;
                                        uint _10669 = _10659 + 40u;
                                        uint _10670 = _10669 + _10656;
                                        float _10677 = asfloat(heap_ByteAddressBuffer(_10647).Load<uint>((min(((_10670 < _10656) ? _10669 : _10670), 2147483584u) >> 2u) * 4 + 0));
                                        uint _10678 = _10659 + 44u;
                                        uint _10679 = _10678 + _10656;
                                        precise float _10687 = asfloat(heap_ByteAddressBuffer(_10647).Load<uint>((min(((_10661 < _10656) ? _10660 : _10661), 2147483584u) >> 2u) * 4 + 0)) * log2(_10657);
                                        precise float _10688 = asfloat(heap_ByteAddressBuffer(_10647).Load<uint>((min(((_10679 < _10656) ? _10678 : _10679), 2147483584u) >> 2u) * 4 + 0)) - _10677;
                                        precise float _10690 = exp2(_10687) * _10688;
                                        precise float _10691 = _10690 + _10677;
                                        _10693 = asuint(_10691);
                                    }
                                    precise float _10694 = (-0.0f) - _8338;
                                    float _10695 = asfloat(_10693);
                                    precise float _10696 = _10694 * _10695;
                                    precise float _10697 = _10696 + _8331;
                                    precise float _10699 = (-0.0f) - _8336;
                                    precise float _10700 = _10699 * _10695;
                                    precise float _10701 = _10700 + _8329;
                                    precise float _10703 = _8356 * _10695;
                                    precise float _10704 = _10703 + _8325;
                                    _31897 = asuint(_10697);
                                    _31898 = asuint(_10701);
                                    _31899 = asuint(_10704);
                                }
                                _10706 = _31897;
                                _10707 = _31898;
                                _10708 = _31899;
                            }
                            uint _10709 = _209 & 65535u;
                            uint _10715 = uint((uint64_t(_205) | (uint64_t(_10709) << 32ull)) >> 8ull);
                            uint4 _10720 = WaveActiveBallot(_200 ? (_7930 ? false : _8003) : (_7930 ? false : (_7991 && _8003)));
                            precise float _10723 = (-140.0f) + _10335;
                            float _10724 = asfloat(_8342 ? asuint(_8402) : 0u);
                            precise float _10725 = _8332 + _10724;
                            uint _10726 = asuint(_10725);
                            uint _10727 = WaveReadLaneAt(_10715, firstbitlow(_10720.x));
                            precise float _10728 = 0.01666666753590106964111328125f * _10723;
                            float _10729 = clamp(_10728, 0.0f, 1.0f);
                            float _10730 = abs(_10314);
                            uint _10732 = asuint(_10730);
                            uint64_t _10740 = uint64_t(_10727) << 8ull;
                            precise float _10744 = (-2.0f) * _10729;
                            precise float _10745 = _10744 + 3.0f;
                            uint _10746 = uint(_10740) | 48u;
                            precise float _10747 = 1.0f / ((((1036831949u | _10732) & 2147483647u) == 0u) ? asfloat(1036831949u & _10732) : max(0.100000001490116119384765625f, _10730));
                            uint _10752 = min(((_10746 >> 16u) | ((uint(_10740 >> 32ull) & 255u) << 16u)), 2097151u);
                            uint _10755 = min((_10752 << 3u), 2147483584u) >> 2u;
                            float2 _10762 = asfloat(uint2(0u, 0u));
                            uint _10765 = asuint(_10762.x);
                            uint _10775 = min((_210 + _10765), NULL_SLOT);
                            uint _10784 = 1u;
                            precise float _10785 = _10729 * _10745;
                            precise float _10786 = _10729 * _10785;
                            uint _10787 = 516u | _10543;
                            precise float _10788 = 0.20000000298023223876953125f * _10747;
                            precise float _10789 = _10788 + _10724;
                            uint _10796 = countbits((WaveGetLaneIndex() >= 32u) ? 4294967295u : ((1u << (WaveGetLaneIndex() & 31u)) - 1u));
                            precise float _10797 = _10786 * (-5.0f);
                            precise float _10798 = _10797 + 8.5f;
                            precise float _10806 = _10789 + _10798;
                            bool _10807 = int(_10784) > int(0u);
                            precise float _10808 = ((((981668463u | _10726) & 2147483647u) == 0u) ? asfloat(981668463u & _10726) : max(0.001000000047497451305389404296875f, _10725)) + _10806;
                            bool _10809 = _8003 && _10807;
                            bool _10813 = _200 ? (_7930 ? false : _10809) : (_7930 ? false : (_7991 && _10809));
                            uint4 _10814 = WaveActiveBallot(_10813);
                            uint _10815 = _10814.x;
                            bool _10816 = !_10807;
                            uint _14108;
                            uint _14109;
                            uint _14110;
                            uint _14111;
                            uint _14112;
                            uint _14113;
                            bool _31193;
                            bool _32243;
                            if (_200 ? _10816 : (_7991 ? _10816 : true))
                            {
                                _14108 = _7911;
                                _14109 = _7912;
                                _14110 = 1166016512u;
                                _14111 = 0u;
                                _14112 = 0u;
                                _14113 = 0u;
                                _32243 = _32240;
                                _31193 = true;
                            }
                            else
                            {
                                // site 1 (console E 0x4e80, X 0x5d58): the walk is a host ray query of scene0; the root load before
                                // it (header +48) is the constant 1. The header comment says what each value is.
                                {
                                    float3 rq_origin = float3(asfloat(_10706), asfloat(_10707), asfloat(_10708));
                                    float3 rq_direction = float3(_8881, _8884, _8890);
                                    float rq_tmin = max(_10808, 0.0f);
                                    float rq_tmax = asfloat(1166016512u);
                                    bool rq_hit = false;
                                    float rq_t = 0.0f;
                                    float2 rq_bary = 0.0f.xx;
                                    bool rq_front = false;
                                    uint rq_count = 0u;
                                    if ((rq_tmin < rq_tmax) && !isnan(_10808) && !any(isnan(rq_origin)) && !any(isnan(rq_direction)))
                                    {
                                        RayQuery<RAY_FLAG_ACCEPT_FIRST_HIT_AND_END_SEARCH | RAY_FLAG_SKIP_PROCEDURAL_PRIMITIVES> rq;
                                        RayDesc rq_ray = { rq_origin, rq_tmin, rq_direction, rq_tmax };
                                        rq.TraceRayInline(scene0, _10787, 0xA0u, rq_ray);
                                        while (rq.Proceed())
                                        {
                                            // the walk's stop (console 0x5c84): the lane leaves where 65535u > its count of passes fails
                                            if (!(65535u > rq_count))
                                            {
                                                rq.Abort();
                                                break;
                                            }
                                            rq_count = rq_count + 1u;
                                            // a non-opaque candidate: the body decides; its commit ends the walk (accept-first)
                                            if ((rq.CandidateType() == CANDIDATE_NON_OPAQUE_TRIANGLE) && site1_commits(rq.CandidateTriangleRayT(),
                                                rq.CandidateInstanceID(), rq.CandidateInstanceContributionToHitGroupIndex(), rq.CandidateGeometryIndex(), _204, _8881, _10706, _8890, _10708, _8884, _10707, _64))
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
                                    _14108 = rq_hit ? asuint(rq_bary.y) : _7911; // v18 BaryJ
                                    _14109 = rq_hit ? asuint(rq_bary.x) : _7912; // v19 BaryI
                                    _14110 = rq_hit ? asuint(rq_t) : 1166016512u; // v29 CommittedTOrEntry
                                    _14111 = rq_hit ? 1u : 0u; // v30 Hit
                                    _14112 = rq_count; // v31 count
                                    _14113 = rq_hit ? 1u : 0u; // v32 Instance
                                    _32243 = _32240; // as at a walk left normally
                                    _31193 = true; // as at a walk left normally
                                }
                            }
                            uint _31762;
                            uint _31764;
                            uint _31766;
                            uint _31768;
                            bool _32269;
                            if (_31193)
                            {
                                bool _14114 = 65534u < _14112;
                                bool _14115 = 0u != _14111;
                                uint _14378;
                                uint _14379;
                                uint _14380;
                                uint _14381;
                                uint _14382;
                                uint _14383;
                                uint _14384;
                                uint _14385;
                                if (_14114 ? false : (!_14115))
                                {
                                    _14378 = 0u;
                                    _14379 = 0u;
                                    _14380 = 0u;
                                    _14381 = 0u;
                                    _14382 = _14113;
                                    _14383 = 0u;
                                    _14384 = _10543;
                                    _14385 = 3296329728u;
                                }
                                else
                                {
                                    uint64_t _14122 = uint64_t(_14113 >> 3u) << 6ull;
                                    uint _14123 = uint(_14122);
                                    uint _14126 = _14123 + (_205 & 4294967040u);
                                    bool _14127 = _14126 < _14123;
                                    bool _14133 = 0u != _14113;
                                    uint _14134 = 52u | _14126;
                                    uint _14137 = ((((_10709 & 255u) + uint(_14122 >> 32ull)) + uint(_14114 ? _14127 : (_14115 && _14127))) & 255u) << 16u;
                                    uint _14139 = min(((_14134 >> 16u) | _14137), 2097151u);
                                    uint _14142 = min((_14139 << 3u), 2147483584u) >> 2u;
                                    float2 _14149 = asfloat(uint2(0u, 0u));
                                    uint _14152 = asuint(_14149.x);
                                    uint _14162 = min((_210 + _14152), NULL_SLOT);
                                    uint _14169 = rt_contribution;
                                    bool _14174 = _14115 ? (!_14133) : true;
                                    uint _14268;
                                    uint _14269;
                                    uint _14270;
                                    if (_14174)
                                    {
                                        _14268 = 0u;
                                        _14269 = _14113;
                                        _14270 = _10543;
                                    }
                                    else
                                    {
                                        uint _14175 = 60u | _14126;
                                        uint _14179 = min(((_14175 >> 16u) | _14137), 2097151u);
                                        uint _14182 = min((_14179 << 3u), 2147483584u) >> 2u;
                                        float2 _14189 = asfloat(uint2(0u, 0u));
                                        uint _14192 = asuint(_14189.x);
                                        uint _14202 = min((_210 + _14192), NULL_SLOT);
                                        uint _14209 = 0u;
                                        uint64_t _14213 = uint64_t(_14111 >> 3u) << 6ull;
                                        uint _14216 = uint(_14213 >> 32ull);
                                        uint64_t _14218 = uint64_t(asuint(asfloat(_14209))) << 8ull;
                                        uint _14219 = uint(_14218);
                                        uint _14222 = _14219 + uint(_14213);
                                        uint _14228 = (uint(_14218 >> 32ull) + _14216) + uint(_14115 && (_14133 && (_14222 < _14219)));
                                        uint _14229 = 48u | _14222;
                                        uint _14234 = min(((_14229 >> 16u) | ((_14228 & 255u) << 16u)), 2097151u);
                                        uint _14237 = min((_14234 << 3u), 2147483584u) >> 2u;
                                        float2 _14244 = asfloat(uint2(0u, 0u));
                                        uint _14247 = asuint(_14244.x);
                                        uint _14257 = min((_210 + _14247), NULL_SLOT);
                                        _14268 = asuint(asfloat((rt_geometry << 8u))) >> 8u;
                                        _14269 = _14228;
                                        _14270 = _14216;
                                    }
                                    uint _14271 = _14268 + (16383u & asuint(asfloat(_14169)));
                                    uint _31773;
                                    uint _31774;
                                    uint _31775;
                                    uint _31777;
                                    uint _31778;
                                    uint _31779;
                                    uint _31780;
                                    if (_14174)
                                    {
                                        _31773 = _14108;
                                        _31774 = _14109;
                                        _31775 = _14271;
                                        _31777 = _14269;
                                        _31778 = 4294967295u;
                                        _31779 = _14270;
                                        _31780 = _14110;
                                    }
                                    else
                                    {
                                        uint _14272 = 60u | _14126;
                                        uint _14273 = 7u & _14111;
                                        uint _14276 = min(((_14272 >> 16u) | _14137), 2097151u);
                                        uint _14279 = min((_14276 << 3u), 2147483584u) >> 2u;
                                        float2 _14286 = asfloat(uint2(0u, 0u));
                                        uint _14289 = asuint(_14286.x);
                                        uint _14299 = min((_210 + _14289), NULL_SLOT);
                                        uint _14306 = 0u;
                                        uint64_t _14314 = uint64_t(_14111 >> 3u) << 6ull;
                                        uint _14320 = (_14115 && (_14133 && (2u > _14273))) ? ((_14273 << 2u) + 52u) : 52u;
                                        uint _14321 = _14320 + uint(_14314);
                                        uint64_t _14328 = uint64_t(asuint(asfloat(_14306))) << 8ull;
                                        uint _14332 = _14321 + uint(_14328);
                                        uint _14343 = min(((_14332 >> 16u) | (((((uint(_14314 >> 32ull) + uint(_14115 && (_14133 && (_14321 < _14320)))) + uint(_14328 >> 32ull)) + uint(_14115 && (_14133 && (_14332 < _14321)))) & 255u) << 16u)), 2097151u);
                                        uint _14346 = min((_14343 << 3u), 2147483584u) >> 2u;
                                        float2 _14353 = asfloat(uint2(0u, 0u));
                                        uint _14356 = asuint(_14353.x);
                                        uint _14366 = min((_210 + _14356), NULL_SLOT);
                                        _31773 = _14108;
                                        _31774 = _14109;
                                        _31775 = _14271;
                                        _31777 = 0u;
                                        _31778 = asuint(asfloat(rt_primitive));
                                        _31779 = _14270;
                                        _31780 = _14110;
                                    }
                                    _14378 = _31773;
                                    _14379 = _31774;
                                    _14380 = _31775;
                                    _14381 = 4294967295u;
                                    _14382 = _31777;
                                    _14383 = _31778;
                                    _14384 = _31779;
                                    _14385 = _31780;
                                }
                                uint _31761;
                                uint _31763;
                                uint _31765;
                                uint _31767;
                                if (4294967295u == _14381)
                                {
                                    uint _14390 = min((((_204 + 256u) >> 5u) << 2u), 2147483584u);
                                    uint _14395 = asuint(asfloat(table_lists.Load<uint>((_14390 >> 2u) * 4 + 0)));
                                    uint _14396 = min(_14395, NULL_SLOT);
                                    uint _14405 = asuint(asfloat(view_shifts.Load<uint>((min((min(_14395, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                                    uint _14410 = asuint(asfloat(table_lists.Load<uint>((_865 >> 2u) * 4 + 0)));
                                    uint _14411 = min(_14410, NULL_SLOT);
                                    uint _14420 = asuint(asfloat(view_shifts.Load<uint>((min((min(_14410, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                                    uint _14421 = _14380 * 116u;
                                    uint _14422 = _14421 + 8u;
                                    uint _14423 = _14422 + _14405;
                                    uint _14432 = _14421 + _14405;
                                    uint _14441 = 1808u + _14420;
                                    uint _15036;
                                    uint _15037;
                                    if (asuint(asfloat(heap_ByteAddressBuffer(_14411).Load<uint>((min(((_14441 < _14420) ? 1808u : _14441), 2147483584u) >> 2u) * 4 + 0))) == asuint(asfloat(heap_ByteAddressBuffer(_14396).Load<uint>((min(((_14423 < _14405) ? _14422 : _14423), 2147483584u) >> 2u) * 4 + 0))))
                                    {
                                        uint _14455 = asuint(asfloat(table_lists.Load<uint>((_14390 >> 2u) * 4 + 0)));
                                        uint _14456 = min(_14455, NULL_SLOT);
                                        uint _14465 = asuint(asfloat(view_shifts.Load<uint>((min((min(_14455, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                                        uint _14466 = _14421 + 4u;
                                        uint _14467 = _14466 + _14465;
                                        uint _31770;
                                        uint _31772;
                                        if (0u == (8u & asuint(asfloat(heap_ByteAddressBuffer(_14456).Load<uint>((min(((_14467 < _14465) ? _14466 : _14467), 2147483584u) >> 2u) * 4 + 0)))))
                                        {
                                            uint _14482 = asuint(asfloat(table_lists.Load<uint>((_14390 >> 2u) * 4 + 0)));
                                            uint _14483 = min(_14482, NULL_SLOT);
                                            uint _14492 = asuint(asfloat(view_shifts.Load<uint>((min((min(_14482, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                                            uint _14493 = _14421 + 20u;
                                            uint _14494 = _14493 + _14492;
                                            uint _14502 = asuint(asfloat(heap_ByteAddressBuffer(_14483).Load<uint>((min(((_14494 < _14492) ? _14493 : _14494), 2147483584u) >> 2u) * 4 + 0)));
                                            bool _14503 = 0u == _14502;
                                            uint _14593;
                                            uint _14594;
                                            uint _14595;
                                            uint _14596;
                                            uint _14597;
                                            if (_14503)
                                            {
                                                uint _14508 = asuint(asfloat(table_lists.Load<uint>((_14390 >> 2u) * 4 + 0)));
                                                uint _14509 = min(_14508, NULL_SLOT);
                                                uint _14518 = asuint(asfloat(view_shifts.Load<uint>((min((min(_14508, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                                                uint _14519 = _14421 + 88u;
                                                uint _14520 = _14519 + _14518;
                                                uint _14528 = asuint(asfloat(heap_ByteAddressBuffer(_14509).Load<uint>((min(((_14520 < _14518) ? _14519 : _14520), 2147483584u) >> 2u) * 4 + 0)));
                                                uint _14531 = _14528 >> 9u;
                                                uint _14532 = _14528 >> 18u;
                                                float _14535 = float(510u & _14528);
                                                float _14542 = float(510u & _14531);
                                                float _14545 = exp2(float(int((_14528 >> 27u) - 24u)));
                                                float _14546 = asfloat((1u == (1u & _14528)) ? 3212836864u : 1065353216u);
                                                precise float _14547 = _14546 * _14535;
                                                float _14551 = ((_14546 == 0.0f) || (_14535 == 0.0f)) ? 0.0f : _14547;
                                                float _14554 = float(510u & _14532);
                                                float _14556 = asfloat((1u == (1u & _14531)) ? 3212836864u : 1065353216u);
                                                precise float _14557 = _14556 * _14542;
                                                float _14561 = ((_14556 == 0.0f) || (_14542 == 0.0f)) ? 0.0f : _14557;
                                                precise float _14564 = _14551 * _14545;
                                                bool _14566 = _14545 == 0.0f;
                                                float _14568 = ((_14551 == 0.0f) || _14566) ? 0.0f : _14564;
                                                precise float _14569 = _14561 * _14545;
                                                float _14572 = ((_14561 == 0.0f) || _14566) ? 0.0f : _14569;
                                                float _14573 = asfloat((1u == (1u & _14532)) ? 3212836864u : 1065353216u);
                                                precise float _14574 = _14573 * _14554;
                                                float _14578 = ((_14573 == 0.0f) || (_14554 == 0.0f)) ? 0.0f : _14574;
                                                precise float _14580 = _14568 * _14568;
                                                precise float _14583 = _14578 * _14545;
                                                float _14586 = ((_14578 == 0.0f) || _14566) ? 0.0f : _14583;
                                                _14593 = asuint(clamp(sqrt(mad(_14586, _14586, mad(_14572, _14572, (_14568 == 0.0f) ? 0.0f : _14580))), 0.0f, 1.0f));
                                                _14594 = asuint(_14586);
                                                _14595 = asuint(_14561);
                                                _14596 = asuint(_14578);
                                                _14597 = asuint(_14554);
                                            }
                                            else
                                            {
                                                _14593 = 1065353216u;
                                                _14594 = _14378;
                                                _14595 = _14379;
                                                _14596 = _14380;
                                                _14597 = _14502;
                                            }
                                            uint _31769;
                                            uint _31771;
                                            if (_14503)
                                            {
                                                _31769 = _14593;
                                                _31771 = _14384;
                                            }
                                            else
                                            {
                                                uint _14602 = asuint(asfloat(table_lists.Load<uint>((_14390 >> 2u) * 4 + 0)));
                                                uint _14603 = min(_14602, NULL_SLOT);
                                                uint _14612 = asuint(asfloat(view_shifts.Load<uint>((min((min(_14602, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                                                float _14613 = asfloat(_14595);
                                                precise float _14614 = 1.0f - _14613;
                                                float _14615 = asfloat(_14594);
                                                precise float _14616 = _14614 - _14615;
                                                uint _14617 = _14596 * 116u;
                                                uint _14618 = _14617 + 12u;
                                                uint _14619 = _14618 + _14612;
                                                uint _14628 = _14617 + 24u;
                                                uint _14629 = _14628 + _14612;
                                                uint _14637 = asuint(asfloat(heap_ByteAddressBuffer(_14603).Load<uint>((min(((_14629 < _14612) ? _14628 : _14629), 2147483584u) >> 2u) * 4 + 0)));
                                                uint _14638 = asuint(asfloat(heap_ByteAddressBuffer(_14603).Load<uint>((min(((_14619 < _14612) ? _14618 : _14619), 2147483584u) >> 2u) * 4 + 0))) << 5u;
                                                bool _14639 = int(0u) > int(_14637);
                                                uint _14788;
                                                uint _14789;
                                                uint _14790;
                                                uint _14791;
                                                if (_14639)
                                                {
                                                    uint _14641 = min((_14638 >> 5u), TITLE_LIMIT);
                                                    uint _14642 = min(_14641, NULL_SLOT);
                                                    uint _14646 = min((min(_14641, 2097151u) << 2u), 2147483584u);
                                                    uint _14653 = min(asuint(asfloat(view_shifts.Load<uint>((_14646 >> 2u) * 4 + 0))), 2147483584u) >> 2u;
                                                    float2 _14660 = asfloat(uint2(heap_ByteAddressBuffer(NonUniformResourceIndex(_14642)).Load<uint>(_14653 * 4 + 0), heap_ByteAddressBuffer(NonUniformResourceIndex(_14642)).Load<uint>((_14653 + 1u) * 4 + 0)));
                                                    uint _14667 = ((asuint(_14660.x) << 4u) & 2097136u) | 12u;
                                                    uint _14669 = (_14383 << 2u) + _14667;
                                                    uint _14674 = asuint(asfloat(view_shifts.Load<uint>((_14646 >> 2u) * 4 + 0)));
                                                    uint _14675 = _14669 + _14674;
                                                    uint _14683 = asuint(asfloat(heap_ByteAddressBuffer(NonUniformResourceIndex(_14642)).Load<uint>((min(((_14675 < _14674) ? _14669 : _14675), 2147483584u) >> 2u) * 4 + 0)));
                                                    uint _14690 = asuint(asfloat(view_shifts.Load<uint>((_14646 >> 2u) * 4 + 0)));
                                                    uint _14691 = 12u + (32752u & (_14683 >> 17u));
                                                    uint _14692 = _14691 + _14690;
                                                    uint _14696 = min(((_14692 < _14690) ? _14691 : _14692), 2147483584u) >> 2u;
                                                    float2 _14703 = asfloat(uint2(heap_ByteAddressBuffer(NonUniformResourceIndex(_14642)).Load<uint>(_14696 * 4 + 0), heap_ByteAddressBuffer(NonUniformResourceIndex(_14642)).Load<uint>((_14696 + 1u) * 4 + 0)));
                                                    uint _14716 = (_14667 + (asuint(_14660.y) << 2u)) + ((((asuint(_14703.x) << 2u) & 65536u) | (65535u & asuint(_14703.y))) << 1u);
                                                    uint _14718 = _14716 + (254u & (_14683 << 1u));
                                                    uint _14719 = 2147483644u & _14718;
                                                    uint _14724 = asuint(asfloat(view_shifts.Load<uint>((_14646 >> 2u) * 4 + 0)));
                                                    uint _14725 = _14719 + _14724;
                                                    uint _14733 = asuint(asfloat(heap_ByteAddressBuffer(NonUniformResourceIndex(_14642)).Load<uint>((min(((_14725 < _14724) ? _14719 : _14725), 2147483584u) >> 2u) * 4 + 0)));
                                                    uint _14740 = _14716 + (254u & (_14683 >> 6u));
                                                    uint _14743 = 2147483644u & _14740;
                                                    uint _14748 = asuint(asfloat(view_shifts.Load<uint>((_14646 >> 2u) * 4 + 0)));
                                                    uint _14749 = _14743 + _14748;
                                                    uint _14757 = asuint(asfloat(heap_ByteAddressBuffer(NonUniformResourceIndex(_14642)).Load<uint>((min(((_14749 < _14748) ? _14743 : _14749), 2147483584u) >> 2u) * 4 + 0)));
                                                    uint _14764 = _14716 + (254u & (_14683 >> 13u));
                                                    uint _14766 = 2147483644u & _14764;
                                                    uint _14772 = asuint(asfloat(view_shifts.Load<uint>((_14646 >> 2u) * 4 + 0)));
                                                    uint _14773 = _14766 + _14772;
                                                    uint _14781 = asuint(asfloat(heap_ByteAddressBuffer(NonUniformResourceIndex(_14642)).Load<uint>((min(((_14773 < _14772) ? _14766 : _14773), 2147483584u) >> 2u) * 4 + 0)));
                                                    uint _14785 = 1u & (_14764 >> 1u);
                                                    _14788 = _14785;
                                                    _14789 = (1u == (1u & (_14718 >> 1u))) ? (_14733 >> 16u) : (65535u & _14733);
                                                    _14790 = (1u == _14785) ? (_14781 >> 16u) : (65535u & _14781);
                                                    _14791 = (1u == (1u & (_14740 >> 1u))) ? (_14757 >> 16u) : (65535u & _14757);
                                                }
                                                else
                                                {
                                                    _14788 = _14638;
                                                    _14789 = _14637;
                                                    _14790 = _14382;
                                                    _14791 = _14383;
                                                }
                                                uint _14815;
                                                uint _14816;
                                                uint _14817;
                                                if (_14639)
                                                {
                                                    _14815 = _14789;
                                                    _14816 = _14790;
                                                    _14817 = _14791;
                                                }
                                                else
                                                {
                                                    uint _14795 = (2147483647u & _14789) + ((_14791 << 1u) + _14791);
                                                    uint _14798 = min(min((_14788 >> 5u), TITLE_LIMIT), NULL_SLOT);
                                                    _14815 = asuint(heap_Buffer_float4(NonUniformResourceIndex(_14798)).Load(min(_14795, 134217727u)).x);
                                                    _14816 = asuint(heap_Buffer_float4(NonUniformResourceIndex(_14798)).Load(min((2u + _14795), 134217727u)).x);
                                                    _14817 = asuint(heap_Buffer_float4(NonUniformResourceIndex(_14798)).Load(min((1u + _14795), 134217727u)).x);
                                                }
                                                uint _14822 = asuint(asfloat(table_lists.Load<uint>((_14390 >> 2u) * 4 + 0)));
                                                uint _14823 = min(_14822, NULL_SLOT);
                                                uint _14832 = asuint(asfloat(view_shifts.Load<uint>((min((min(_14822, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                                                uint _14833 = _14617 + 28u;
                                                uint _14834 = _14833 + _14832;
                                                uint _14838 = min(((_14834 < _14832) ? _14833 : _14834), 2147483584u) >> 2u;
                                                float2 _14845 = asfloat(uint2(heap_ByteAddressBuffer(_14823).Load<uint>(_14838 * 4 + 0), heap_ByteAddressBuffer(_14823).Load<uint>((_14838 + 1u) * 4 + 0)));
                                                uint _14847 = asuint(_14845.x);
                                                uint _14849 = asuint(_14845.y);
                                                uint _14856 = min(min(((_14597 << 5u) >> 5u), TITLE_LIMIT), NULL_SLOT);
                                                uint _14862 = asuint(heap_Buffer_float4(NonUniformResourceIndex(_14856)).Load(min((1u + ((_14815 + _14847) * _14849)), 134217727u)).x);
                                                uint _14865 = _14862 >> 9u;
                                                uint _14866 = _14862 >> 18u;
                                                float _14876 = float(510u & _14862);
                                                float _14878 = exp2(float(int((_14862 >> 27u) - 24u)));
                                                float _14880 = float(510u & _14865);
                                                float _14881 = float(510u & _14866);
                                                precise float _14883 = _14878 * _14616;
                                                float _14887 = ((_14878 == 0.0f) || (_14616 == 0.0f)) ? 0.0f : _14883;
                                                precise float _14890 = _14887 * _14880;
                                                bool _14891 = _14887 == 0.0f;
                                                float _14894 = (_14891 || (_14880 == 0.0f)) ? 0.0f : _14890;
                                                precise float _14895 = _14887 * _14876;
                                                float _14898 = (_14891 || (_14876 == 0.0f)) ? 0.0f : _14895;
                                                precise float _14900 = _14887 * _14881;
                                                float _14903 = (_14891 || (_14881 == 0.0f)) ? 0.0f : _14900;
                                                float _14904 = asfloat((1u == (1u & _14865)) ? 3212836864u : 1065353216u);
                                                precise float _14905 = _14894 * _14904;
                                                float _14910 = asfloat((1u == (1u & _14862)) ? 3212836864u : 1065353216u);
                                                precise float _14911 = _14898 * _14910;
                                                float _14916 = asfloat((1u == (1u & _14866)) ? 3212836864u : 1065353216u);
                                                precise float _14917 = _14903 * _14916;
                                                uint _14926 = asuint(heap_Buffer_float4(NonUniformResourceIndex(_14856)).Load(min((1u + ((_14817 + _14847) * _14849)), 134217727u)).x);
                                                uint _14929 = _14926 >> 18u;
                                                uint _14930 = _14926 >> 9u;
                                                float _14942 = exp2(float(int((_14926 >> 27u) - 24u)));
                                                float _14944 = float(510u & _14926);
                                                float _14945 = float(510u & _14930);
                                                float _14946 = float(510u & _14929);
                                                precise float _14949 = _14942 * _14613;
                                                float _14953 = ((_14942 == 0.0f) || (_14613 == 0.0f)) ? 0.0f : _14949;
                                                precise float _14955 = _14953 * _14944;
                                                bool _14956 = _14953 == 0.0f;
                                                precise float _14960 = _14953 * _14945;
                                                precise float _14964 = _14953 * _14946;
                                                uint _14978 = asuint(heap_Buffer_float4(NonUniformResourceIndex(_14856)).Load(min((1u + ((_14816 + _14847) * _14849)), 134217727u)).x);
                                                uint _14981 = _14978 >> 9u;
                                                uint _14982 = _14978 >> 18u;
                                                float _14985 = float(510u & _14978);
                                                float _14991 = float(510u & _14981);
                                                float _14994 = exp2(float(int((_14978 >> 27u) - 24u)));
                                                precise float _14998 = _14994 * _14615;
                                                float _15002 = ((_14994 == 0.0f) || (_14615 == 0.0f)) ? 0.0f : _14998;
                                                float _15004 = float(510u & _14982);
                                                precise float _15005 = _15002 * _14985;
                                                bool _15006 = _15002 == 0.0f;
                                                precise float _15010 = _15002 * _14991;
                                                precise float _15014 = _15002 * _15004;
                                                precise float _15023 = 20.0f * mad((_15006 || (_14985 == 0.0f)) ? 0.0f : _15005, asfloat((1u == (1u & _14978)) ? 3212836864u : 1065353216u), mad((_14956 || (_14944 == 0.0f)) ? 0.0f : _14955, asfloat((1u == (1u & _14926)) ? 3212836864u : 1065353216u), ((_14898 == 0.0f) || (_14910 == 0.0f)) ? 0.0f : _14911));
                                                precise float _15026 = 20.0f * mad((_15006 || (_14991 == 0.0f)) ? 0.0f : _15010, asfloat((1u == (1u & _14981)) ? 3212836864u : 1065353216u), mad((_14956 || (_14945 == 0.0f)) ? 0.0f : _14960, asfloat((1u == (1u & _14930)) ? 3212836864u : 1065353216u), ((_14894 == 0.0f) || (_14904 == 0.0f)) ? 0.0f : _14905));
                                                precise float _15027 = _15023 * _15023;
                                                precise float _15030 = 20.0f * mad((_15006 || (_15004 == 0.0f)) ? 0.0f : _15014, asfloat((1u == (1u & _14982)) ? 3212836864u : 1065353216u), mad((_14956 || (_14946 == 0.0f)) ? 0.0f : _14964, asfloat((1u == (1u & _14929)) ? 3212836864u : 1065353216u), ((_14903 == 0.0f) || (_14916 == 0.0f)) ? 0.0f : _14917));
                                                _31769 = asuint(clamp(sqrt(mad(_15030, _15030, mad(_15026, _15026, (_15023 == 0.0f) ? 0.0f : _15027))), 0.0f, 1.0f));
                                                _31771 = asuint(_15002);
                                            }
                                            _31770 = _31769;
                                            _31772 = _31771;
                                        }
                                        else
                                        {
                                            _31770 = 1065353216u;
                                            _31772 = _14384;
                                        }
                                        _15036 = _31770;
                                        _15037 = _31772;
                                    }
                                    else
                                    {
                                        _15036 = 0u;
                                        _15037 = _14384;
                                    }
                                    uint _15038 = 23u & asuint(asfloat(heap_ByteAddressBuffer(_14396).Load<uint>((min(((_14432 < _14405) ? _14421 : _14432), 2147483584u) >> 2u) * 4 + 0)));
                                    _31761 = _15038;
                                    _31763 = _15037;
                                    _31765 = _14385;
                                    _31767 = (3u != _15038) ? _15036 : 0u;
                                }
                                else
                                {
                                    _31761 = _14108;
                                    _31763 = _14384;
                                    _31765 = _14385;
                                    _31767 = 0u;
                                }
                                _31762 = _31761;
                                _31764 = _31763;
                                _31766 = _31765;
                                _31768 = _31767;
                                _32269 = true;
                            }
                            else
                            {
                                _31762 = _914;
                                _31764 = _914;
                                _31766 = _914;
                                _31768 = _914;
                                _32269 = false;
                            }
                            _15044 = _31762;
                            _15045 = _31764;
                            _15046 = _31766;
                            _15047 = _31768;
                            _32244 = _32243;
                            _31191 = _32269;
                        }
                        else
                        {
                            _15044 = _7911;
                            _15045 = asuint(_8722);
                            _15046 = 0u;
                            _15047 = 0u;
                            _32244 = _32240;
                            _31191 = true;
                        }
                        uint _31759;
                        uint _31760;
                        bool _32267;
                        if (_31191)
                        {
                            bool _15048 = !_7991;
                            float _15049 = asfloat(_15046);
                            precise float _15050 = _7945 * _15049;
                            uint _15056 = _15048 ? asuint(((_7945 == 0.0f) || (_15049 == 0.0f)) ? 0.0f : _15050) : _15044;
                            _31759 = _15048 ? uint(_7991 ? false : (uint(countbits(WaveActiveBallot(_7991 ? false : (asfloat(_15047) > asfloat(_15048 ? asuint((((1028443341u | _15056) & 2147483647u) == 0u) ? asfloat(1028443341u & _15056) : max(0.0500000007450580596923828125f, asfloat(_15056))) : _15044))).x) != 0u) != 0u)) : _7993;
                            _31760 = _15045;
                            _32267 = true;
                        }
                        else
                        {
                            _31759 = _914;
                            _31760 = _914;
                            _32267 = false;
                        }
                        _15080 = _31759;
                        _15081 = _31760;
                        _32245 = _32244;
                        _31189 = _32267;
                    }
                    uint _31755;
                    bool _32260;
                    if (_31189)
                    {
                        precise float _15082 = 1.0f / _443;
                        bool _15083 = 0.0f <= _7946;
                        precise float _15085 = _7947 * _15082;
                        uint4 _15090 = WaveActiveBallot(_15083);
                        uint _15092 = countbits(_15090.x);
                        uint _15109;
                        if (_15092 != 0u)
                        {
                            precise float _15096 = 1.0f / (((_7947 == 0.0f) || (_15082 == 0.0f)) ? 0.0f : _15085);
                            precise float _15098 = 1.0f / float(_15092 & 255u);
                            float _15101 = WaveActiveSum(asfloat(_15083 ? asuint(_15096) : 0u));
                            precise float _15102 = _15101 * _15098;
                            precise float _15107 = 1.0f / (((_15101 == 0.0f) || (_15098 == 0.0f)) ? 0.0f : _15102);
                            _15109 = asuint(_15107);
                        }
                        else
                        {
                            _15109 = 0u;
                        }
                        float _15115 = WaveActiveMin(0.0f);
                        uint _15116 = asuint(_15115);
                        bool _15124 = 0u == _15080;
                        precise float _15125 = 1.0f / ((((_15116 | 1065353216u) & 2147483647u) == 0u) ? asfloat(_15116 & 1065353216u) : max(_15115, 1.0f));
                        float _15129 = asfloat(_15109);
                        precise float _15130 = _15129 + _15129;
                        uint _15131 = asuint(_15130);
                        uint _15132 = (0.000244140625f <= _7995) ? _7914 : 0u;
                        uint _15135 = WaveReadLaneFirst(_15132);
                        uint _15136 = _15124 ? ((_7930 && (0u != _824)) ? _15131 : _15109) : _15131;
                        float _15137 = asfloat(_15132);
                        float _15149 = (((1073741824u | _15136) & 2147483647u) == 0u) ? asfloat(1073741824u & _15136) : max(2.0f, asfloat(_15136));
                        uint4 _15152 = WaveActiveBallot(!(asfloat(_15135) == _15137));
                        precise float _15157 = _15125 * _15149;
                        bool _15163 = ((countbits(_15152.x) != 0u) ? 0u : 1u) != 0u;
                        uint _15167 = WaveReadLaneFirst(asuint(((_15125 == 0.0f) || (_15149 == 0.0f)) ? 0.0f : _15157));
                        heap_RWTexture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((min((((_97 + 352u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0))), NULL_SLOT))[uint2(_348, _349)] = asfloat(uint(mad(255.0f, sqrt(_15137), 0.5f))).xxxx;
                        uint _15215;
                        if (_15124)
                        {
                            bool _15202 = !(!(0.0f <= _7946));
                            uint _31758;
                            if (countbits(WaveActiveBallot(_15202).x) != 0u)
                            {
                                _31758 = (((countbits(WaveActiveBallot(_7920 ? false : _15202).x) != 0u) ? 0u : 1u) != 0u) ? 16u : 0u;
                            }
                            else
                            {
                                _31758 = 0u;
                            }
                            _15215 = _31758;
                        }
                        else
                        {
                            _15215 = 0u;
                        }
                        float _15236 = asfloat((_200 ? (_7930 ? false : _8003) : (_7930 ? false : (_7991 && _8003))) ? _15167 : asuint((((1069547520u | _15167) & 2147483647u) == 0u) ? asfloat(1069547520u & _15167) : max(1.5f, asfloat(_15167))));
                        precise float _15237 = 0.02083333395421504974365234375f * _15236;
                        heap_RWTexture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((_132 >> 2u) * 4 + 0))), NULL_SLOT))[uint2(_144, _146)] = asfloat((((((0.0f == _15137) && _15163) ? 128u : 0u) | ((0u != _15080) ? 2u : 0u)) | ((_15163 && (1.0f == _15137)) ? 32u : 0u)) | _15215).xxxx;
                        float _15248 = asfloat(_15163 ? 0u : asuint((_15236 == 0.0f) ? 0.0f : _15237));
                        heap_RWTexture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((min((((_97 + 288u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0))), NULL_SLOT))[uint2(_144, _146)] = float4(_15248, asfloat(_15163 ? 0u : 1065353216u), _15248, _15248);
                        _31755 = _15081;
                        _32260 = true;
                    }
                    else
                    {
                        _31755 = _914;
                        _32260 = false;
                    }
                    _31756 = _31755;
                    _32246 = _32245;
                    _32261 = _32260;
                }
                else
                {
                    _31756 = _914;
                    _32246 = _32240;
                    _32261 = false;
                }
                _31757 = _31756;
                _32247 = _32246;
                _32262 = _32261;
            }
            _15253 = _31757;
            _32248 = _32247;
            _31174 = _32262;
        }
        else
        {
            _15253 = 0u;
            _32248 = false;
            _31174 = true;
        }
        bool _31172;
        if (_31174)
        {
            bool _32259;
            if (_305)
            {
                _32259 = _32248;
            }
            else
            {
                uint _15255 = 2147483647u & asuint(_303);
                bool _15256 = 0.0f > _303;
                uint _15262 = min((((_204 + 2240u) >> 5u) << 2u), 2147483584u);
                uint _15267 = asuint(asfloat(table_lists.Load<uint>((_15262 >> 2u) * 4 + 0)));
                bool _15269 = (_15267 >> 31u) != 0u;
                uint _15273 = min((_15269 ? HEAP_VIEW_SLOT : _15267), NULL_SLOT);
                float _15280 = asfloat(heap_ByteAddressBuffer(_15273).Load<uint>((min(((_15269 ? (_15267 << 4u) : 0u) + 208u), 2147483584u) >> 2u) * 4 + 0));
                float _15281 = abs(_303);
                precise float _15282 = _15281 * _15280;
                precise float _15283 = _15280 * _15281;
                precise float _15284 = _15283 + _15282;
                uint _15641;
                if (_15256)
                {
                    float4 _15297 = heap_Texture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((min((((_97 + 256u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0))), NULL_SLOT)).Load(int3(uint2(_99, _143), 0u));
                    precise float _15301 = _15297.x * _190;
                    precise float _15302 = _15301 + _191;
                    uint _15303 = asuint(_15302);
                    precise float _15304 = _15297.y * _188;
                    precise float _15305 = _15304 + _189;
                    uint _15306 = asuint(_15305);
                    precise float _15307 = _15302 * 2.0f;
                    precise float _15308 = _15307 + (-1.0f);
                    precise float _15309 = _15305 * 2.0f;
                    precise float _15310 = _15309 + (-1.0f);
                    bool _15312 = abs(_15308) < 1.0f;
                    bool _15314 = abs(_15310) < 1.0f;
                    precise float _15315 = _15305 + _15305;
                    uint _15634;
                    if (_15312 ? (!_15314) : true)
                    {
                        _15634 = 0u;
                    }
                    else
                    {
                        uint _15322 = asuint(asfloat(table_lists.Load<uint>((_107 >> 2u) * 4 + 0)));
                        uint _15323 = min(_15322, NULL_SLOT);
                        uint _15332 = asuint(asfloat(view_shifts.Load<uint>((min((min(_15322, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                        uint _15352 = asuint(asfloat(table_lists.Load<uint>((min(((_97 >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                        uint _15353 = min(_15352, NULL_SLOT);
                        uint _15362 = asuint(asfloat(view_shifts.Load<uint>((min((min(_15352, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                        precise float _15363 = 1.0f - _15315;
                        precise float _15364 = _189 * (-2.0f);
                        precise float _15365 = _15364 + 1.0f;
                        precise float _15366 = _191 * 2.0f;
                        precise float _15367 = _15366 + (-1.0f);
                        float _15368 = asfloat(_15255);
                        precise float _15369 = _15368 + _15368;
                        uint _15372 = WaveGetLaneIndex() & 4294967292u;
                        float _15381 = asfloat(QuadReadLaneAt(_15303, 0u));
                        float _15382 = asfloat(QuadReadLaneAt(_15306, 0u));
                        precise float _15387 = asfloat(QuadReadLaneAt(_15303, 1u)) - _15381;
                        precise float _15388 = asfloat(QuadReadLaneAt(_15303, 2u)) - _15381;
                        precise float _15389 = asfloat(QuadReadLaneAt(_15306, 1u)) - _15382;
                        precise float _15390 = asfloat(QuadReadLaneAt(_15306, 2u)) - _15382;
                        uint _15401 = asuint(asfloat(table_lists.Load<uint>((_15262 >> 2u) * 4 + 0)));
                        bool _15403 = (_15401 >> 31u) != 0u;
                        uint _15406 = _15403 ? (_15401 << 4u) : 0u;
                        uint _15407 = min((_15403 ? HEAP_VIEW_SLOT : _15401), NULL_SLOT);
                        uint _15410 = min(_15406, 2147483584u) >> 2u;
                        float3 _15420 = asfloat(uint3(heap_ByteAddressBuffer(_15407).Load<uint>(_15410 * 4 + 0), heap_ByteAddressBuffer(_15407).Load<uint>((_15410 + 1u) * 4 + 0), heap_ByteAddressBuffer(_15407).Load<uint>((_15410 + 2u) * 4 + 0)));
                        uint _15426 = min((_15406 + 16u), 2147483584u) >> 2u;
                        float3 _15436 = asfloat(uint3(heap_ByteAddressBuffer(_15407).Load<uint>(_15426 * 4 + 0), heap_ByteAddressBuffer(_15407).Load<uint>((_15426 + 1u) * 4 + 0), heap_ByteAddressBuffer(_15407).Load<uint>((_15426 + 2u) * 4 + 0)));
                        uint _15442 = min((_15406 + 32u), 2147483584u) >> 2u;
                        float3 _15452 = asfloat(uint3(heap_ByteAddressBuffer(_15407).Load<uint>(_15442 * 4 + 0), heap_ByteAddressBuffer(_15407).Load<uint>((_15442 + 1u) * 4 + 0), heap_ByteAddressBuffer(_15407).Load<uint>((_15442 + 2u) * 4 + 0)));
                        uint _15458 = min((_15406 + 48u), 2147483584u) >> 2u;
                        float3 _15468 = asfloat(uint3(heap_ByteAddressBuffer(_15407).Load<uint>(_15458 * 4 + 0), heap_ByteAddressBuffer(_15407).Load<uint>((_15458 + 1u) * 4 + 0), heap_ByteAddressBuffer(_15407).Load<uint>((_15458 + 2u) * 4 + 0)));
                        uint _15472 = 16u + _15332;
                        uint _15480 = 20u + _15332;
                        uint _15488 = 24u + _15332;
                        uint _15496 = 28u + _15332;
                        uint _15504 = 32u + _15332;
                        uint _15512 = 36u + _15332;
                        uint _15520 = 40u + _15332;
                        uint _15528 = 44u + _15332;
                        uint _15536 = 48u + _15332;
                        uint _15544 = 272u + _15362;
                        uint _15552 = 276u + _15362;
                        uint _15560 = 280u + _15362;
                        precise float _15568 = _15436.y * _15363;
                        precise float _15569 = _15420.y * _15363;
                        precise float _15570 = asfloat(heap_ByteAddressBuffer(_15323).Load<uint>((min(((_15504 < _15332) ? 32u : _15504), 2147483584u) >> 2u) * 4 + 0)) * _15365;
                        precise float _15571 = asfloat(heap_ByteAddressBuffer(_15323).Load<uint>((min(((_15480 < _15332) ? 20u : _15480), 2147483584u) >> 2u) * 4 + 0)) * _15365;
                        precise float _15572 = _15452.y * _15363;
                        precise float _15573 = _15436.x * _15308;
                        precise float _15574 = _15573 + _15568;
                        precise float _15575 = _15420.x * _15308;
                        precise float _15576 = _15575 + _15569;
                        precise float _15577 = asfloat(heap_ByteAddressBuffer(_15323).Load<uint>((min(((_15496 < _15332) ? 28u : _15496), 2147483584u) >> 2u) * 4 + 0)) * _15367;
                        precise float _15578 = _15577 + _15570;
                        precise float _15579 = asfloat(heap_ByteAddressBuffer(_15323).Load<uint>((min(((_15528 < _15332) ? 44u : _15528), 2147483584u) >> 2u) * 4 + 0)) * _15365;
                        precise float _15580 = _15452.x * _15308;
                        precise float _15581 = _15580 + _15572;
                        precise float _15582 = _15436.z + _15574;
                        precise float _15583 = asfloat(heap_ByteAddressBuffer(_15323).Load<uint>((min(((_15472 < _15332) ? 16u : _15472), 2147483584u) >> 2u) * 4 + 0)) * _15367;
                        precise float _15584 = _15583 + _15571;
                        precise float _15585 = asfloat(heap_ByteAddressBuffer(_15323).Load<uint>((min(((_15512 < _15332) ? 36u : _15512), 2147483584u) >> 2u) * 4 + 0)) + _15578;
                        precise float _15586 = _15420.z + _15576;
                        precise float _15587 = asfloat(heap_ByteAddressBuffer(_15323).Load<uint>((min(((_15520 < _15332) ? 40u : _15520), 2147483584u) >> 2u) * 4 + 0)) * _15367;
                        precise float _15588 = _15587 + _15579;
                        precise float _15589 = _15452.z + _15581;
                        precise float _15590 = asfloat(heap_ByteAddressBuffer(_15323).Load<uint>((min(((_15488 < _15332) ? 24u : _15488), 2147483584u) >> 2u) * 4 + 0)) + _15584;
                        float _15591 = abs(heap_Texture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((min((((_97 + 224u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0))), NULL_SLOT)).SampleGrad(_61, float2(_15302, _15305), float2(_15387, _15389), float2(_15388, _15390)).x);
                        precise float _15592 = _15591 * _15582;
                        precise float _15593 = _15591 * _15586;
                        precise float _15594 = _15591 * _15589;
                        precise float _15595 = (-0.0f) - _15592;
                        precise float _15596 = _15368 * _15585;
                        precise float _15597 = _15596 + _15595;
                        precise float _15598 = asfloat(heap_ByteAddressBuffer(_15323).Load<uint>((min(((_15536 < _15332) ? 48u : _15536), 2147483584u) >> 2u) * 4 + 0)) + _15588;
                        precise float _15599 = (-0.0f) - _15593;
                        precise float _15600 = _15368 * _15590;
                        precise float _15601 = _15600 + _15599;
                        precise float _15602 = 1.0f / _160;
                        precise float _15603 = _15468.y + _15597;
                        precise float _15604 = (-0.0f) - _15594;
                        precise float _15605 = _15368 * _15598;
                        precise float _15606 = _15605 + _15604;
                        precise float _15607 = _15468.x + _15601;
                        precise float _15608 = asfloat(heap_ByteAddressBuffer(_15353).Load<uint>((min(((_15552 < _15362) ? 276u : _15552), 2147483584u) >> 2u) * 4 + 0)) * _15603;
                        precise float _15609 = _15603 * _15603;
                        precise float _15610 = _15468.z + _15606;
                        precise float _15611 = (-0.0f) - asfloat(heap_ByteAddressBuffer(_15353).Load<uint>((min(((_15544 < _15362) ? 272u : _15544), 2147483584u) >> 2u) * 4 + 0));
                        precise float _15612 = (-0.0f) - _15608;
                        precise float _15613 = _15607 * _15611;
                        precise float _15614 = _15613 + _15612;
                        precise float _15615 = _15607 * _15607;
                        precise float _15616 = _15615 + _15609;
                        precise float _15617 = _247 * _15369;
                        precise float _15618 = (-0.0f) - _15610;
                        precise float _15619 = asfloat(heap_ByteAddressBuffer(_15353).Load<uint>((min(((_15560 < _15362) ? 280u : _15560), 2147483584u) >> 2u) * 4 + 0)) * _15618;
                        precise float _15620 = _15619 + _15614;
                        precise float _15621 = _15610 * _15610;
                        precise float _15622 = _15621 + _15616;
                        precise float _15623 = _15617 * _15602;
                        precise float _15624 = (-0.0f) - _15620;
                        precise float _15625 = _15620 * _15624;
                        precise float _15626 = _15625 + _15622;
                        precise float _15627 = _15623 + _15623;
                        precise float _15629 = 1.5f * _15627;
                        _15634 = (_15312 && (_15314 && (sqrt(_15626) > _15629))) ? 4294967295u : 0u;
                    }
                    _15641 = uint(countbits(WaveActiveBallot(4294967295u == _15634).x) > 16u);
                }
                else
                {
                    _15641 = 0u;
                }
                uint _15645 = min((((_204 + 1664u) >> 5u) << 2u), 2147483584u);
                uint _15658 = asuint(asfloat(table_lists.Load<uint>((_107 >> 2u) * 4 + 0)));
                uint _15659 = min(_15658, NULL_SLOT);
                uint _15668 = asuint(asfloat(view_shifts.Load<uint>((min((min(_15658, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                precise float _15669 = _189 * (-2.0f);
                precise float _15670 = _15669 + 1.0f;
                precise float _15671 = _191 * 2.0f;
                precise float _15672 = _15671 + (-1.0f);
                float4 _15673 = heap_Texture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((_15645 >> 2u) * 4 + 0))), NULL_SLOT)).Load(int3(uint2(_99, _143), 0u));
                uint _15681 = min((((_204 + 320u) >> 5u) << 2u), 2147483584u);
                uint _15686 = asuint(asfloat(table_lists.Load<uint>((_15681 >> 2u) * 4 + 0)));
                uint _15687 = min(_15686, NULL_SLOT);
                uint _15696 = asuint(asfloat(view_shifts.Load<uint>((min((min(_15686, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                uint _15700 = min((((_204 + 1376u) >> 5u) << 2u), 2147483584u);
                uint _15712 = min((((_97 + 416u) >> 5u) << 2u), 2147483584u);
                uint _15717 = asuint(asfloat(table_lists.Load<uint>((_15712 >> 2u) * 4 + 0)));
                bool _15719 = (_15717 >> 31u) != 0u;
                uint _15722 = _15719 ? (_15717 << 4u) : 0u;
                uint _15723 = min((_15719 ? HEAP_VIEW_SLOT : _15717), NULL_SLOT);
                uint _15751 = 308u + _15696;
                float _15758 = asfloat(heap_ByteAddressBuffer(_15687).Load<uint>((min(((_15751 < _15696) ? 308u : _15751), 2147483584u) >> 2u) * 4 + 0));
                float4 _15759 = heap_Texture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((_15700 >> 2u) * 4 + 0))), NULL_SLOT)).Load(int3(uint2(_99, _143), 0u));
                float _15761 = _15759.x;
                uint _15762 = asuint(_15761);
                uint _15765 = 40u + _15668;
                float _15772 = asfloat(heap_ByteAddressBuffer(_15659).Load<uint>((min(((_15765 < _15668) ? 40u : _15765), 2147483584u) >> 2u) * 4 + 0));
                uint _15773 = 44u + _15668;
                float _15780 = asfloat(heap_ByteAddressBuffer(_15659).Load<uint>((min(((_15773 < _15668) ? 44u : _15773), 2147483584u) >> 2u) * 4 + 0));
                uint _15781 = 48u + _15668;
                float _15788 = asfloat(heap_ByteAddressBuffer(_15659).Load<uint>((min(((_15781 < _15668) ? 48u : _15781), 2147483584u) >> 2u) * 4 + 0));
                uint _15789 = 16u + _15668;
                uint _15797 = 20u + _15668;
                uint _15805 = 24u + _15668;
                uint _15813 = 28u + _15668;
                uint _15821 = 32u + _15668;
                uint _15829 = 36u + _15668;
                precise float _15837 = asfloat(heap_ByteAddressBuffer(_15659).Load<uint>((min(((_15797 < _15668) ? 20u : _15797), 2147483584u) >> 2u) * 4 + 0)) * _15670;
                precise float _15838 = asfloat(heap_ByteAddressBuffer(_15659).Load<uint>((min(((_15821 < _15668) ? 32u : _15821), 2147483584u) >> 2u) * 4 + 0)) * _15670;
                precise float _15839 = _15780 * _15670;
                precise float _15840 = asfloat(heap_ByteAddressBuffer(_15659).Load<uint>((min(((_15789 < _15668) ? 16u : _15789), 2147483584u) >> 2u) * 4 + 0)) * _15672;
                precise float _15841 = _15840 + _15837;
                precise float _15842 = asfloat(heap_ByteAddressBuffer(_15659).Load<uint>((min(((_15813 < _15668) ? 28u : _15813), 2147483584u) >> 2u) * 4 + 0)) * _15672;
                precise float _15843 = _15842 + _15838;
                precise float _15844 = _15772 * _15672;
                precise float _15845 = _15844 + _15839;
                precise float _15846 = asfloat(heap_ByteAddressBuffer(_15659).Load<uint>((min(((_15805 < _15668) ? 24u : _15805), 2147483584u) >> 2u) * 4 + 0)) + _15841;
                precise float _15847 = asfloat(heap_ByteAddressBuffer(_15659).Load<uint>((min(((_15829 < _15668) ? 36u : _15829), 2147483584u) >> 2u) * 4 + 0)) + _15843;
                precise float _15848 = _15788 + _15845;
                float _15849 = asfloat(_15255);
                precise float _15850 = _15849 * _15846;
                precise float _15851 = _15850 + 0.0f;
                precise float _15852 = _15849 * _15847;
                precise float _15853 = _15852 + 0.0f;
                precise float _15854 = 255.0f * _15673.y;
                precise float _15855 = 255.0f * _15673.z;
                precise float _15856 = 255.0f * _15673.w;
                uint _15860 = (uint(_15855) << 8u) | uint(_15854);
                precise float _15868 = _15761 * 2.0f;
                precise float _15869 = _15868 + (-1.0f);
                precise float _15871 = 0.00024420025874860584735870361328125f * float(4095u & _15860);
                precise float _15873 = abs(_15869) * _15869;
                precise float _15874 = _15849 * _15848;
                precise float _15875 = _15874 + 0.0f;
                precise float _15876 = 0.00024420025874860584735870361328125f * float((((uint(_15856) << 16u) | _15860) >> 12u) & 4095u);
                precise float _15877 = _15871 * 2.0f;
                precise float _15878 = _15877 + (-1.0f);
                precise float _15879 = _15876 * 2.0f;
                precise float _15880 = _15879 + (-1.0f);
                precise float _15882 = 1.0f - abs(_15878);
                precise float _15885 = _15882 - abs(_15880);
                precise float _15887 = (-0.0f) - _15885;
                float _15893 = clamp(((asuint(_15887) & 2147483647u) == 0u) ? _15887 : max(_15887, _15887), 0.0f, 1.0f);
                precise float _15894 = (-0.0f) - _15893;
                precise float _15897 = _15880 + ((0.0f <= _15880) ? _15894 : _15893);
                precise float _15899 = _15897 * _15897;
                precise float _15900 = _15878 + ((0.0f <= _15878) ? _15894 : _15893);
                precise float _15901 = _15758 * 0.5f;
                uint _15902 = asuint(_15901);
                precise float _15903 = _15900 * _15900;
                precise float _15904 = _15903 + _15899;
                precise float _15905 = _15885 * _15885;
                precise float _15906 = _15905 + _15904;
                float _15907 = rsqrt(_15906);
                precise float _15908 = 5.75904178619384765625f * _15901;
                precise float _15910 = _15873 * _15908;
                precise float _15911 = _15885 * _15907;
                uint _15912 = asuint(_15911);
                precise float _15913 = _15897 * _15907;
                uint _15914 = asuint(_15913);
                precise float _15915 = _15900 * _15907;
                uint _15916 = asuint(_15915);
                bool _15917 = !_15256;
                precise float _15918 = _15913 * _15847;
                precise float _15921 = _15758 * (-0.5f);
                uint _15923 = _15917 ? asuint(_15921) : asuint(_15885);
                float _15924 = abs(_15910);
                uint _15927 = asuint(_15924) | _15902;
                precise float _15934 = (-0.0f) - _15846;
                precise float _15936 = (-0.0f) - asfloat(_15917 ? asuint(_15918) : 0u);
                precise float _15937 = _15915 * _15934;
                precise float _15938 = _15937 + _15936;
                precise float _15941 = (-0.0f) - _15911;
                precise float _15943 = _15848 * _15941;
                precise float _15944 = _15943 + asfloat(_15917 ? asuint(_15938) : 0u);
                precise float _15948 = _15910 * asfloat(_15917 ? asuint(_15944) : 0u);
                uint _15950 = _15917 ? asuint(_15948) : 0u;
                float _15951 = asfloat(_15950);
                float _15952 = asfloat(_15923);
                float _15953 = min(_15951, _15952);
                precise float _15970 = 0.5f * asfloat(_15917 ? asuint(((_15927 & 2147483647u) == 0u) ? asfloat(_15927) : min(_15924, _15901)) : asuint(_15908));
                precise float _15976 = 1.5f * abs(asfloat(_15917 ? asuint(((((_15950 & 2147483647u) > 2139095040u) || ((_15923 & 2147483647u) > 2139095040u)) || ((_15902 & 2147483647u) > 2139095040u)) ? min(_15953, _15901) : max(_15953, min(max(_15951, _15952), _15901))) : 0u));
                precise float _15977 = _15976 + asfloat(_15917 ? asuint(_15970) : _15902);
                uint _15983 = min((((_204 + 288u) >> 5u) << 2u), 2147483584u);
                uint _15988 = asuint(asfloat(table_lists.Load<uint>((_15983 >> 2u) * 4 + 0)));
                uint _15989 = min(_15988, NULL_SLOT);
                uint _15998 = asuint(asfloat(view_shifts.Load<uint>((min((min(_15988, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                uint _16001 = min((_15722 + 528u), 2147483584u) >> 2u;
                float4 _16014 = asfloat(uint4(heap_ByteAddressBuffer(_15723).Load<uint>(_16001 * 4 + 0), heap_ByteAddressBuffer(_15723).Load<uint>((_16001 + 1u) * 4 + 0), heap_ByteAddressBuffer(_15723).Load<uint>((_16001 + 2u) * 4 + 0), heap_ByteAddressBuffer(_15723).Load<uint>((_16001 + 3u) * 4 + 0)));
                uint _16021 = min((_15722 + 544u), 2147483584u) >> 2u;
                float4 _16034 = asfloat(uint4(heap_ByteAddressBuffer(_15723).Load<uint>(_16021 * 4 + 0), heap_ByteAddressBuffer(_15723).Load<uint>((_16021 + 1u) * 4 + 0), heap_ByteAddressBuffer(_15723).Load<uint>((_16021 + 2u) * 4 + 0), heap_ByteAddressBuffer(_15723).Load<uint>((_16021 + 3u) * 4 + 0)));
                uint _16041 = min((_15722 + 560u), 2147483584u) >> 2u;
                float4 _16054 = asfloat(uint4(heap_ByteAddressBuffer(_15723).Load<uint>(_16041 * 4 + 0), heap_ByteAddressBuffer(_15723).Load<uint>((_16041 + 1u) * 4 + 0), heap_ByteAddressBuffer(_15723).Load<uint>((_16041 + 2u) * 4 + 0), heap_ByteAddressBuffer(_15723).Load<uint>((_16041 + 3u) * 4 + 0)));
                float _16055 = _16054.x;
                float _16056 = _16054.y;
                float _16057 = _16054.z;
                float _16058 = _16054.w;
                uint _16059 = 580u + _15998;
                uint _16067 = 584u + _15998;
                precise float _16075 = _16014.x * _15851;
                precise float _16076 = _16034.x * _15851;
                precise float _16077 = _16055 * _15851;
                precise float _16078 = _16014.y * _15853;
                precise float _16079 = _16078 + _16075;
                precise float _16080 = _16034.y * _15853;
                precise float _16081 = _16080 + _16076;
                precise float _16082 = _16056 * _15853;
                precise float _16083 = _16082 + _16077;
                precise float _16084 = _16014.z * _15875;
                precise float _16085 = _16084 + _16079;
                precise float _16086 = _16034.z * _15875;
                precise float _16087 = _16086 + _16081;
                precise float _16088 = _16057 * _15875;
                precise float _16089 = _16088 + _16083;
                precise float _16090 = _16014.w + _16085;
                precise float _16091 = _16034.w + _16087;
                precise float _16093 = _16058 + _16089;
                precise float _16094 = _16090 * 2.0f;
                precise float _16095 = _16094 + (-1.0f);
                precise float _16097 = _16091 * 2.0f;
                precise float _16098 = _16097 + (-1.0f);
                uint _16104 = 2147483647u & asuint(_16095);
                uint _16105 = 2147483647u & asuint(_16098);
                uint _16143;
                uint _16144;
                uint _16145;
                uint _16146;
                if ((!(abs(_16095) > 1.0f)) ? (!(!(abs(_16098) > 1.0f))) : true)
                {
                    _16143 = 0u;
                    _16144 = 0u;
                    _16145 = 0u;
                    _16146 = 1065353216u;
                }
                else
                {
                    precise float _16129 = (-0.89999997615814208984375f) + ((((_16104 | _16105) & 2147483647u) == 0u) ? asfloat(_16104 & _16105) : max(asfloat(_16104), asfloat(_16105)));
                    precise float _16130 = 10.0f * _16129;
                    float4 _16135 = heap_Texture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((min((((_204 + 1248u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0))), NULL_SLOT)).SampleLevel(_62, float2(_16090, _16091), 1.0f);
                    _16143 = asuint(_16135.x);
                    _16144 = asuint(_16135.y);
                    _16145 = asuint(_16135.z);
                    _16146 = asuint(clamp(_16130, 0.0f, 1.0f));
                }
                uint _16150 = min((((_204 + 1888u) >> 5u) << 2u), 2147483584u);
                precise float _16161 = (-0.0f) - asfloat(_16143);
                precise float _16162 = _16093 * asfloat(_16144);
                precise float _16163 = _16162 + _16161;
                float _16168 = ((asuint(_16163) & 2147483647u) == 0u) ? 0.0f : max(0.0f, _16163);
                uint _16172 = _16145 | asuint(_16168);
                uint _16177 = (1u == (1u & (_286 >> 3u))) ? 1065353216u : 0u;
                precise float _16178 = (-1.44269502162933349609375f) * (((_16172 & 2147483647u) == 0u) ? asfloat(_16172) : min(asfloat(_16145), _16168));
                float4 _16179 = heap_Texture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((_16150 >> 2u) * 4 + 0))), NULL_SLOT)).Load(int3(uint2(_99, _143), 0u));
                float _16181 = _16179.x;
                uint _16182 = asuint(_16181);
                precise float _16184 = asfloat(heap_ByteAddressBuffer(_15989).Load<uint>((min(((_16067 < _15998) ? 584u : _16067), 2147483584u) >> 2u) * 4 + 0)) + exp2(_16178);
                float _16185 = clamp(_16184, 0.0f, 1.0f);
                precise float _16186 = asfloat(heap_ByteAddressBuffer(_15989).Load<uint>((min(((_16059 < _15998) ? 580u : _16059), 2147483584u) >> 2u) * 4 + 0)) - _16185;
                uint _16191 = asuint(asfloat(table_lists.Load<uint>((_15262 >> 2u) * 4 + 0)));
                bool _16193 = (_16191 >> 31u) != 0u;
                uint _16197 = min((_16193 ? HEAP_VIEW_SLOT : _16191), NULL_SLOT);
                uint _16201 = min(((_16193 ? (_16191 << 4u) : 0u) + 176u), 2147483584u) >> 2u;
                float4 _16214 = asfloat(uint4(heap_ByteAddressBuffer(_16197).Load<uint>(_16201 * 4 + 0), heap_ByteAddressBuffer(_16197).Load<uint>((_16201 + 1u) * 4 + 0), heap_ByteAddressBuffer(_16197).Load<uint>((_16201 + 2u) * 4 + 0), heap_ByteAddressBuffer(_16197).Load<uint>((_16201 + 3u) * 4 + 0)));
                float _16216 = _16214.y;
                float _16218 = _16214.w;
                precise float _16220 = asfloat(_16146) * _16186;
                precise float _16221 = _16220 + _16185;
                precise float _16222 = _16214.z - _16218;
                precise float _16223 = _16221 * _16222;
                precise float _16224 = _16223 + _16218;
                float _16233 = (((_16177 | _16182) & 2147483647u) == 0u) ? asfloat(_16177 & _16182) : max(asfloat(_16177), _16181);
                bool _16234 = 0.0f < _16233;
                uint _16267;
                if (_16234)
                {
                    uint _16239 = asuint(asfloat(table_lists.Load<uint>((_15262 >> 2u) * 4 + 0)));
                    bool _16241 = (_16239 >> 31u) != 0u;
                    uint _16245 = min((_16241 ? HEAP_VIEW_SLOT : _16239), NULL_SLOT);
                    uint _16249 = min(((_16241 ? (_16239 << 4u) : 0u) + 192u), 2147483584u) >> 2u;
                    float4 _16257 = asfloat(uint4(_914, _914, heap_ByteAddressBuffer(_16245).Load<uint>((_16249 + 2u) * 4 + 0), heap_ByteAddressBuffer(_16245).Load<uint>((_16249 + 3u) * 4 + 0)));
                    float _16259 = _16257.w;
                    precise float _16260 = _16257.z - _16259;
                    precise float _16261 = _16221 * _16260;
                    precise float _16262 = _16261 + _16259;
                    precise float _16263 = _16262 - _16224;
                    precise float _16264 = _16233 * _16263;
                    precise float _16265 = _16264 + _16224;
                    _16267 = asuint(_16265);
                }
                else
                {
                    _16267 = asuint(_16224);
                }
                uint _16269 = 127u & _99;
                float _16270 = asfloat(_16267);
                precise float _16271 = (-0.0f) - _16270;
                precise float _16272 = _16271 * _16270;
                precise float _16273 = _16272 + 1.0f;
                uint _16274 = 16256u & (_143 << 7u);
                float _16275 = sqrt(_16273);
                uint _16280 = asuint(asfloat(table_lists.Load<uint>((_15262 >> 2u) * 4 + 0)));
                bool _16282 = (_16280 >> 31u) != 0u;
                uint _16286 = min((_16282 ? HEAP_VIEW_SLOT : _16280), NULL_SLOT);
                uint _16301 = min((((_204 + 576u) >> 5u) << 2u), 2147483584u);
                uint _16312 = _200 ? 0u : ((asuint(asfloat(uint4(_914, _914, _914, heap_ByteAddressBuffer(_16286).Load<uint>(((min(((_16282 ? (_16280 << 4u) : 0u) + 208u), 2147483584u) >> 2u) + 3u) * 4 + 0))).w) << 14u) & 114688u);
                uint _16318 = asuint(heap_Buffer_float4(min(asuint(asfloat(table_lists.Load<uint>((_16301 >> 2u) * 4 + 0))), NULL_SLOT)).Load(min(((_16269 | _16312) | _16274), 134217727u)).x);
                precise float _16327 = 0.5f + float(_16318 & 255u);
                precise float _16328 = 0.5f + float((_16318 >> 8u) & 255u);
                precise float _16329 = 0.5f + float((_16318 >> 16u) & 255u);
                precise float _16330 = 0.00390625f * _16327;
                precise float _16331 = 0.00390625f * _16328;
                precise float _16333 = 0.00390625f * _16329;
                precise float _16334 = _16330 * 2.0f;
                precise float _16335 = _16334 + (-1.0f);
                uint _16336 = asuint(_16335);
                precise float _16337 = _16331 * 2.0f;
                precise float _16338 = _16337 + (-1.0f);
                bool _16342 = abs(_16335) > abs(_16338);
                precise float _16343 = 1.0f / _16335;
                precise float _16347 = _16338 * asfloat(_16342 ? asuint(_16343) : asuint(_16091));
                uint _16349 = _16342 ? asuint(_16347) : asuint(_16338);
                float _16350 = asfloat(_16349);
                precise float _16351 = 0.785398185253143310546875f * _16350;
                bool _16354 = !_16342;
                precise float _16355 = 1.0f / _16350;
                precise float _16359 = _16335 * asfloat(_16354 ? asuint(_16355) : asuint(_16331));
                precise float _16363 = asfloat(_16354 ? asuint(_16359) : _16336) * (-0.785398185253143310546875f);
                precise float _16364 = _16363 + 1.57079637050628662109375f;
                uint _16371 = min((((_204 + 960u) >> 5u) << 2u), 2147483584u);
                uint _16383 = min((((_204 + 1344u) >> 5u) << 2u), 2147483584u);
                uint _16395 = min((((_204 + 1088u) >> 5u) << 2u), 2147483584u);
                float _16404 = asfloat(_16354 ? asuint(_16364) : (_16342 ? asuint(_16351) : _15253));
                precise float _16405 = 0.15915493667125701904296875f * _16404;
                precise float _16406 = 255.0f * _15759.w;
                precise float _16407 = 255.0f * _15759.z;
                precise float _16411 = (-0.0f) - trunc(_16405);
                precise float _16412 = _16404 * 0.15915493667125701904296875f;
                precise float _16413 = _16412 + _16411;
                precise float _16415 = _16413 - round(_16413);
                float _16417 = (_16413 == 0.0f) ? _16413 : _16415;
                precise float _16418 = _16417 * 6.283185482025146484375f;
                float _16420 = abs(_16417);
                float4 _16430 = heap_Texture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((_16395 >> 2u) * 4 + 0))), NULL_SLOT)).Load(int3(uint2(_99, _143), 0u));
                uint _16435 = asuint(_16430.z);
                float _16436 = _16430.w;
                uint _16437 = asuint(_16436);
                uint _16444 = min((((_97 + 480u) >> 5u) << 2u), 2147483584u);
                uint _16449 = asuint(asfloat(table_lists.Load<uint>((_16444 >> 2u) * 4 + 0)));
                bool _16451 = (_16449 >> 31u) != 0u;
                uint _16454 = _16451 ? (_16449 << 4u) : 0u;
                uint _16455 = min((_16451 ? HEAP_VIEW_SLOT : _16449), NULL_SLOT);
                uint _16459 = min((_16454 + 208u), 2147483584u) >> 2u;
                float3 _16469 = asfloat(uint3(heap_ByteAddressBuffer(_16455).Load<uint>(_16459 * 4 + 0), heap_ByteAddressBuffer(_16455).Load<uint>((_16459 + 1u) * 4 + 0), heap_ByteAddressBuffer(_16455).Load<uint>((_16459 + 2u) * 4 + 0)));
                uint _16475 = min((_16454 + 224u), 2147483584u) >> 2u;
                float3 _16485 = asfloat(uint3(heap_ByteAddressBuffer(_16455).Load<uint>(_16475 * 4 + 0), heap_ByteAddressBuffer(_16455).Load<uint>((_16475 + 1u) * 4 + 0), heap_ByteAddressBuffer(_16455).Load<uint>((_16475 + 2u) * 4 + 0)));
                float _16489 = asfloat(_16354 ? _16349 : _16336);
                precise float _16490 = _16489 * ((_16420 == 0.5f) ? 0.0f : sin(_16418));
                precise float _16491 = _16489 * ((_16420 == 0.25f) ? 0.0f : cos(_16418));
                precise float _16492 = _16275 * _16490;
                precise float _16493 = _16275 * _16491;
                precise float _16494 = _16492 * _16492;
                precise float _16495 = _16493 * _16493;
                precise float _16496 = _16495 + _16494;
                precise float _16497 = _16485.x * _16492;
                precise float _16498 = 1.0f - _16496;
                precise float _16499 = _16469.x * _16493;
                precise float _16500 = _16499 + _16497;
                float _16501 = sqrt(_16498);
                precise float _16502 = _16485.y * _16492;
                precise float _16503 = _16485.z * _16492;
                precise float _16504 = _16469.y * _16493;
                precise float _16505 = _16504 + _16502;
                precise float _16506 = _16469.z * _16493;
                precise float _16507 = _16506 + _16503;
                precise float _16508 = (-0.0f) - asfloat(uint3(_914, _914, heap_ByteAddressBuffer(_15723).Load<uint>(((min(_15722, 2147483584u) >> 2u) + 2u) * 4 + 0))).z;
                precise float _16509 = _16508 * _16501;
                precise float _16510 = _16509 + _16500;
                uint _16511 = asuint(_16510);
                precise float _16512 = (-0.0f) - asfloat(uint3(_914, _914, heap_ByteAddressBuffer(_15723).Load<uint>(((min((_15722 + 16u), 2147483584u) >> 2u) + 2u) * 4 + 0))).z;
                precise float _16513 = _16501 * _16512;
                precise float _16514 = _16513 + _16505;
                uint _16515 = asuint(_16514);
                precise float _16516 = 255.0f * heap_Texture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((_16371 >> 2u) * 4 + 0))), NULL_SLOT)).Load(int3(uint2(_99, _143), 0u)).w;
                precise float _16519 = (-0.0f) - asfloat(uint3(_914, _914, heap_ByteAddressBuffer(_15723).Load<uint>(((min((_15722 + 32u), 2147483584u) >> 2u) + 2u) * 4 + 0))).z;
                precise float _16520 = _16519 * _16501;
                precise float _16521 = _16520 + _16507;
                uint _16522 = asuint(_16521);
                uint _16525 = 31u & uint(_16516);
                uint _16566;
                if (0u != _16525)
                {
                    uint _31754;
                    if (1u != _16525)
                    {
                        uint _31753;
                        if (2u != _16525)
                        {
                            uint _31752;
                            if (3u != _16525)
                            {
                                uint _31751;
                                if (4u != _16525)
                                {
                                    uint _31750;
                                    if (5u != _16525)
                                    {
                                        uint _31749;
                                        if (6u != _16525)
                                        {
                                            uint _31748;
                                            if (7u != _16525)
                                            {
                                                uint _31747;
                                                if (8u != _16525)
                                                {
                                                    uint _31746;
                                                    if (9u != _16525)
                                                    {
                                                        uint _31745;
                                                        if (10u != _16525)
                                                        {
                                                            uint _31744;
                                                            if (11u != _16525)
                                                            {
                                                                uint _31743;
                                                                if (12u != _16525)
                                                                {
                                                                    uint _31742;
                                                                    if (28u != _16525)
                                                                    {
                                                                        uint _31741;
                                                                        if (29u != _16525)
                                                                        {
                                                                            uint _31740;
                                                                            if (13u != _16525)
                                                                            {
                                                                                uint _31739;
                                                                                if (14u != _16525)
                                                                                {
                                                                                    uint _31738;
                                                                                    if (15u != _16525)
                                                                                    {
                                                                                        uint _31737;
                                                                                        if (16u != _16525)
                                                                                        {
                                                                                            uint _31736;
                                                                                            if (17u != _16525)
                                                                                            {
                                                                                                uint _31735;
                                                                                                if (18u != _16525)
                                                                                                {
                                                                                                    uint _31734;
                                                                                                    if (19u != _16525)
                                                                                                    {
                                                                                                        uint _31733;
                                                                                                        if (20u != _16525)
                                                                                                        {
                                                                                                            uint _31732;
                                                                                                            if (21u != _16525)
                                                                                                            {
                                                                                                                uint _31731;
                                                                                                                if (22u != _16525)
                                                                                                                {
                                                                                                                    uint _31730;
                                                                                                                    if (23u != _16525)
                                                                                                                    {
                                                                                                                        bool _16552 = 24u != _16525;
                                                                                                                        uint _16553 = _16552 ? 33280u : 32832u;
                                                                                                                        bool _16554 = 25u != _16525;
                                                                                                                        bool _16556 = _16552 && _16554;
                                                                                                                        _31730 = _16556 ? ((_16552 && (_16554 && (26u != _16525))) ? (_16556 ? ((_16552 && (_16554 && (27u == _16525))) ? 135184u : 0u) : _16553) : 135168u) : _16553;
                                                                                                                    }
                                                                                                                    else
                                                                                                                    {
                                                                                                                        _31730 = 576u;
                                                                                                                    }
                                                                                                                    _31731 = _31730;
                                                                                                                }
                                                                                                                else
                                                                                                                {
                                                                                                                    _31731 = 1570u;
                                                                                                                }
                                                                                                                _31732 = _31731;
                                                                                                            }
                                                                                                            else
                                                                                                            {
                                                                                                                _31732 = 1058u;
                                                                                                            }
                                                                                                            _31733 = _31732;
                                                                                                        }
                                                                                                        else
                                                                                                        {
                                                                                                            _31733 = 10u;
                                                                                                        }
                                                                                                        _31734 = _31733;
                                                                                                    }
                                                                                                    else
                                                                                                    {
                                                                                                        _31734 = 44u;
                                                                                                    }
                                                                                                    _31735 = _31734;
                                                                                                }
                                                                                                else
                                                                                                {
                                                                                                    _31735 = 12u;
                                                                                                }
                                                                                                _31736 = _31735;
                                                                                            }
                                                                                            else
                                                                                            {
                                                                                                _31736 = 4097u;
                                                                                            }
                                                                                            _31737 = _31736;
                                                                                        }
                                                                                        else
                                                                                        {
                                                                                            _31737 = 3u;
                                                                                        }
                                                                                        _31738 = _31737;
                                                                                    }
                                                                                    else
                                                                                    {
                                                                                        _31738 = 98305u;
                                                                                    }
                                                                                    _31739 = _31738;
                                                                                }
                                                                                else
                                                                                {
                                                                                    _31739 = 32769u;
                                                                                }
                                                                                _31740 = _31739;
                                                                            }
                                                                            else
                                                                            {
                                                                                _31740 = 5u;
                                                                            }
                                                                            _31741 = _31740;
                                                                        }
                                                                        else
                                                                        {
                                                                            _31741 = 8224u;
                                                                        }
                                                                        _31742 = _31741;
                                                                    }
                                                                    else
                                                                    {
                                                                        _31742 = 262144u;
                                                                    }
                                                                    _31743 = _31742;
                                                                }
                                                                else
                                                                {
                                                                    _31743 = 98304u;
                                                                }
                                                                _31744 = _31743;
                                                            }
                                                            else
                                                            {
                                                                _31744 = 32768u;
                                                            }
                                                            _31745 = _31744;
                                                        }
                                                        else
                                                        {
                                                            _31745 = 16384u;
                                                        }
                                                        _31746 = _31745;
                                                    }
                                                    else
                                                    {
                                                        _31746 = 512u;
                                                    }
                                                    _31747 = _31746;
                                                }
                                                else
                                                {
                                                    _31747 = 4096u;
                                                }
                                                _31748 = _31747;
                                            }
                                            else
                                            {
                                                _31748 = 8u;
                                            }
                                            _31749 = _31748;
                                        }
                                        else
                                        {
                                            _31749 = 128u;
                                        }
                                        _31750 = _31749;
                                    }
                                    else
                                    {
                                        _31750 = 16u;
                                    }
                                    _31751 = _31750;
                                }
                                else
                                {
                                    _31751 = 64u;
                                }
                                _31752 = _31751;
                            }
                            else
                            {
                                _31752 = 2u;
                            }
                            _31753 = _31752;
                        }
                        else
                        {
                            _31753 = 4u;
                        }
                        _31754 = _31753;
                    }
                    else
                    {
                        _31754 = 1u;
                    }
                    _16566 = _31754;
                }
                else
                {
                    _16566 = 0u;
                }
                uint _16571 = asuint(asfloat(table_lists.Load<uint>((_107 >> 2u) * 4 + 0)));
                uint _16572 = min(_16571, NULL_SLOT);
                uint _16581 = asuint(asfloat(view_shifts.Load<uint>((min((min(_16571, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                float _16582 = float(int(_99));
                float _16583 = float(int(_143));
                uint _16589 = min(asuint(asfloat(table_lists.Load<uint>((_16383 >> 2u) * 4 + 0))), NULL_SLOT);
                uint _16592 = 68u + _16581;
                float _16599 = asfloat(heap_ByteAddressBuffer(_16572).Load<uint>((min(((_16592 < _16581) ? 68u : _16592), 2147483584u) >> 2u) * 4 + 0));
                uint _16600 = 72u + _16581;
                uint _16608 = 76u + _16581;
                float _16615 = asfloat(heap_ByteAddressBuffer(_16572).Load<uint>((min(((_16608 < _16581) ? 76u : _16608), 2147483584u) >> 2u) * 4 + 0));
                uint _16616 = 80u + _16581;
                float _16623 = asfloat(heap_ByteAddressBuffer(_16572).Load<uint>((min(((_16616 < _16581) ? 80u : _16616), 2147483584u) >> 2u) * 4 + 0));
                uint _16627 = min((((_204 + 1152u) >> 5u) << 2u), 2147483584u);
                precise float _16636 = _16599 + (-1.0f);
                precise float _16637 = asfloat(heap_ByteAddressBuffer(_16572).Load<uint>((min(((_16600 < _16581) ? 72u : _16600), 2147483584u) >> 2u) * 4 + 0)) + (-1.0f);
                uint _16639 = uint(int(_16637));
                uint _16640 = uint(int(_16636));
                precise float _16641 = 0.5f + _16582;
                uint _16642 = (_16582 == _16636) ? 4294967295u : 1u;
                uint _16645 = (int(_143) < int(0u)) ? _143 : 0u;
                uint _16647 = (int(_143) > int(0u)) ? _143 : 0u;
                uint _16649 = (int(_16647) < int(_16639)) ? _16647 : _16639;
                precise float _16652 = 0.5f + _16583;
                precise float _16653 = _16615 * _16641;
                uint _16654 = _16642 + _99;
                uint _16655 = (_16583 == _16637) ? 4294967295u : 1u;
                float _16656 = float(int(_16642));
                precise float _16657 = _16623 * _16652;
                precise float _16658 = _16653 * 2.0f;
                precise float _16659 = _16658 + (-1.0f);
                uint _16661 = (int(_16654) < int(0u)) ? _16654 : 0u;
                uint _16663 = (int(_16654) > int(0u)) ? _16654 : 0u;
                uint _16665 = (int(_16663) < int(_16640)) ? _16663 : _16640;
                uint _16668 = _16655 + _143;
                uint _16670 = (int(_99) < int(0u)) ? _99 : 0u;
                uint _16672 = (int(_99) > int(0u)) ? _99 : 0u;
                uint _16674 = (int(_16672) < int(_16640)) ? _16672 : _16640;
                float _16677 = float(int(_16655));
                precise float _16678 = _16657 * (-2.0f);
                precise float _16679 = _16678 + 1.0f;
                precise float _16680 = _16656 + _16656;
                uint _16682 = (int(_16668) < int(0u)) ? _16668 : 0u;
                uint _16684 = (int(_16668) > int(0u)) ? _16668 : 0u;
                uint _16686 = (int(_16684) < int(_16639)) ? _16684 : _16639;
                precise float _16692 = 0.0f * _16623;
                precise float _16693 = _16692 + _16679;
                precise float _16694 = _16615 * _16680;
                precise float _16695 = _16694 + _16659;
                float4 _16699 = heap_Texture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((_16627 >> 2u) * 4 + 0))), NULL_SLOT)).Load(int3(uint2(_99, _143), 0u));
                uint _16705 = 8u + _16581;
                float _16712 = asfloat(heap_ByteAddressBuffer(_16572).Load<uint>((min(((_16705 < _16581) ? 8u : _16705), 2147483584u) >> 2u) * 4 + 0));
                uint _16713 = 12u + _16581;
                uint _16721 = 16u + _16581;
                float _16728 = asfloat(heap_ByteAddressBuffer(_16572).Load<uint>((min(((_16721 < _16581) ? 16u : _16721), 2147483584u) >> 2u) * 4 + 0));
                uint _16729 = 20u + _16581;
                float _16736 = asfloat(heap_ByteAddressBuffer(_16572).Load<uint>((min(((_16729 < _16581) ? 20u : _16729), 2147483584u) >> 2u) * 4 + 0));
                uint _16737 = 24u + _16581;
                float _16744 = asfloat(heap_ByteAddressBuffer(_16572).Load<uint>((min(((_16737 < _16581) ? 24u : _16737), 2147483584u) >> 2u) * 4 + 0));
                uint _16745 = 28u + _16581;
                float _16752 = asfloat(heap_ByteAddressBuffer(_16572).Load<uint>((min(((_16745 < _16581) ? 28u : _16745), 2147483584u) >> 2u) * 4 + 0));
                uint _16753 = 32u + _16581;
                float _16760 = asfloat(heap_ByteAddressBuffer(_16572).Load<uint>((min(((_16753 < _16581) ? 32u : _16753), 2147483584u) >> 2u) * 4 + 0));
                uint _16761 = 36u + _16581;
                float _16768 = asfloat(heap_ByteAddressBuffer(_16572).Load<uint>((min(((_16761 < _16581) ? 36u : _16761), 2147483584u) >> 2u) * 4 + 0));
                precise float _16769 = (-0.0f) - _16615;
                precise float _16770 = 0.0f * _16769;
                precise float _16771 = _16770 + _16659;
                precise float _16772 = asfloat(heap_ByteAddressBuffer(_16572).Load<uint>((min(((_16713 < _16581) ? 12u : _16713), 2147483584u) >> 2u) * 4 + 0)) + 1.0f;
                precise float _16773 = _16760 * _16693;
                precise float _16775 = _16772 - asfloat(2147483647u & asuint(heap_Texture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((_16383 >> 2u) * 4 + 0))), NULL_SLOT)).Load(int3(uint2(_99, _143), 0u)).x));
                precise float _16776 = _16752 * _16695;
                precise float _16777 = _16776 + _16773;
                precise float _16778 = 1.0f / _16775;
                precise float _16779 = _16768 + _16777;
                precise float _16780 = _16712 * _16778;
                precise float _16781 = _15846 * _16780;
                precise float _16782 = _16781 + 0.0f;
                precise float _16783 = _15847 * _16780;
                precise float _16784 = _16783 + 0.0f;
                precise float _16785 = _15848 * _16780;
                precise float _16786 = _16785 + 0.0f;
                precise float _16787 = _16677 + _16677;
                precise float _16788 = _16736 * _16693;
                precise float _16789 = _15780 * _16693;
                precise float _16790 = (-0.0f) - _16787;
                precise float _16791 = _16790 * _16623;
                precise float _16792 = _16791 + _16679;
                precise float _16793 = _16728 * _16695;
                precise float _16794 = _16793 + _16788;
                precise float _16795 = _15772 * _16695;
                precise float _16796 = _16795 + _16789;
                precise float _16797 = _16736 * _16792;
                precise float _16798 = _16760 * _16792;
                precise float _16799 = _15780 * _16792;
                precise float _16800 = _15788 + _16796;
                precise float _16801 = _16744 + _16794;
                precise float _16802 = _16728 * _16771;
                precise float _16803 = _16802 + _16797;
                precise float _16804 = _16752 * _16771;
                precise float _16805 = _16804 + _16798;
                precise float _16806 = _15772 * _16771;
                precise float _16807 = _16806 + _16799;
                precise float _16808 = _16744 + _16803;
                precise float _16809 = _15788 + _16807;
                precise float _16811 = _16772 - abs(heap_Texture2D_float4(_16589).Load(int3(uint2((int(_16661) > int(_16665)) ? _16661 : _16665, (int(_16645) > int(_16649)) ? _16645 : _16649), 0u)).x);
                precise float _16813 = _16772 - abs(heap_Texture2D_float4(_16589).Load(int3(uint2((int(_16670) > int(_16674)) ? _16670 : _16674, (int(_16682) > int(_16686)) ? _16682 : _16686), 0u)).x);
                precise float _16814 = 255.0f * _16699.x;
                precise float _16815 = 255.0f * _16699.y;
                precise float _16816 = 1.0f / _16811;
                precise float _16817 = 255.0f * _16699.z;
                precise float _16820 = 1.0f / _16813;
                uint _16823 = (uint(_16815) << 8u) | uint(_16814);
                precise float _16824 = _16712 * _16816;
                precise float _16825 = _16768 + _16805;
                precise float _16828 = _16712 * _16820;
                precise float _16830 = (-0.0f) - _16786;
                precise float _16831 = _16824 * _16800;
                precise float _16832 = _16831 + _16830;
                precise float _16835 = (-0.0f) - _16782;
                precise float _16836 = _16828 * _16808;
                precise float _16837 = _16836 + _16835;
                precise float _16838 = _16824 * _16801;
                precise float _16839 = _16838 + _16835;
                precise float _16841 = (-0.0f) - _16784;
                precise float _16842 = _16824 * _16779;
                precise float _16843 = _16842 + _16841;
                precise float _16844 = _16828 * _16809;
                precise float _16845 = _16844 + _16830;
                precise float _16846 = _16832 * _16837;
                precise float _16847 = _16828 * _16825;
                precise float _16848 = _16847 + _16841;
                precise float _16849 = 0.00024420025874860584735870361328125f * float(4095u & _16823);
                precise float _16850 = _16843 * _16845;
                precise float _16851 = (-0.0f) - _16846;
                precise float _16852 = _16839 * _16845;
                precise float _16853 = _16852 + _16851;
                precise float _16855 = _16839 * _16848;
                precise float _16856 = _16849 * 2.0f;
                precise float _16857 = _16856 + (-1.0f);
                precise float _16858 = (-0.0f) - _16850;
                precise float _16859 = _16832 * _16848;
                precise float _16860 = _16859 + _16858;
                precise float _16861 = _16853 * _16853;
                precise float _16862 = 0.00024420025874860584735870361328125f * float((((uint(_16817) << 16u) | _16823) >> 12u) & 4095u);
                precise float _16863 = (-0.0f) - _16855;
                precise float _16864 = _16843 * _16837;
                precise float _16865 = _16864 + _16863;
                precise float _16867 = 1.0f - abs(_16857);
                precise float _16869 = _16860 * _16860;
                precise float _16870 = _16869 + _16861;
                precise float _16871 = _16862 * 2.0f;
                precise float _16872 = _16871 + (-1.0f);
                precise float _16873 = _16865 * _16865;
                precise float _16874 = _16873 + _16870;
                precise float _16876 = _16867 - abs(_16872);
                float _16878 = rsqrt(_16874);
                precise float _16879 = (-0.0f) - _16876;
                float _16885 = clamp(((asuint(_16879) & 2147483647u) == 0u) ? _16879 : max(_16879, _16879), 0.0f, 1.0f);
                precise float _16886 = (-0.0f) - _16885;
                precise float _16889 = _16878 * _16853;
                precise float _16890 = _16872 + ((0.0f <= _16872) ? _16886 : _16885);
                precise float _16893 = _16878 * _16860;
                precise float _16894 = _16878 * _16865;
                precise float _16895 = _16890 * _16890;
                float _16896 = asfloat((_16642 != _16655) ? 3212836864u : 1065353216u);
                precise float _16897 = _16896 * _16889;
                precise float _16899 = _16896 * _16893;
                precise float _16900 = _16896 * _16894;
                precise float _16901 = _16897 * _16897;
                precise float _16902 = _16857 + ((0.0f <= _16857) ? _16886 : _16885);
                precise float _16903 = 1.0f - _16699.w;
                uint _16904 = asuint(_16903);
                precise float _16905 = _16899 * _16899;
                precise float _16906 = _16905 + _16901;
                precise float _16907 = _16902 * _16902;
                precise float _16908 = _16907 + _16895;
                precise float _16909 = _16900 * _16900;
                precise float _16910 = _16909 + _16906;
                precise float _16911 = _16876 * _16876;
                precise float _16912 = _16911 + _16908;
                float _16913 = rsqrt(_16912);
                float _16914 = rsqrt(_16910);
                precise float _16915 = _16902 * _16913;
                precise float _16917 = _16890 * _16913;
                uint _16918 = asuint(_16917);
                precise float _16919 = _16876 * _16913;
                uint _16920 = asuint(_16919);
                precise float _16921 = _16914 * _16897;
                precise float _16922 = _16914 * _16899;
                precise float _16923 = _16914 * _16900;
                uint _17697;
                uint _17698;
                uint _17699;
                uint _17700;
                uint _17701;
                uint _17702;
                if (0u == (128u & _16566))
                {
                    uint _16937 = 9216u & _16566;
                    float4 _16938 = heap_Texture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((min((((_204 + 1856u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0))), NULL_SLOT)).Load(int3(uint2(_99, _143), 0u));
                    float _16940 = _16938.x;
                    uint _16941 = asuint(_16940);
                    float _16943 = _16938.z;
                    float _16945 = _16938.w;
                    bool _16947 = 0u == _16937;
                    uint _17122;
                    uint _17123;
                    uint _17124;
                    uint _17125;
                    uint _17126;
                    uint _17127;
                    if (_16947)
                    {
                        uint _16948 = 5u & _16566;
                        uint _31708;
                        uint _31710;
                        uint _31712;
                        uint _31714;
                        uint _31716;
                        uint _31718;
                        if (5u != _16948)
                        {
                            uint _16950 = 32769u & _16566;
                            uint _16952 = 4097u & _16566;
                            bool _16953 = 32769u != _16950;
                            bool _16954 = 3u != (3u & _16566);
                            bool _16955 = 4097u != _16952;
                            uint _31707;
                            uint _31709;
                            uint _31711;
                            uint _31713;
                            uint _31715;
                            uint _31717;
                            if (_16953 ? (_16954 ? (!_16955) : true) : true)
                            {
                                _31707 = _16950;
                                _31709 = _16566;
                                _31711 = 0u;
                                _31713 = _16952;
                                _31715 = 0u;
                                _31717 = _16437;
                            }
                            else
                            {
                                uint _16959 = 12u & _16566;
                                bool _16960 = 12u == _16959;
                                uint _17027;
                                uint _17028;
                                if (_16960)
                                {
                                    uint _17020;
                                    if (1u == (1u & (_16566 >> 5u)))
                                    {
                                        precise float _16964 = 255.0f * _16943;
                                        precise float _16965 = 255.0f * _16945;
                                        bool _16970 = 32767u < ((uint(_16965) << 8u) + uint(_16964));
                                        uint _16995;
                                        if (_16970)
                                        {
                                            uint _16975 = asuint(asfloat(table_lists.Load<uint>((_15681 >> 2u) * 4 + 0)));
                                            uint _16976 = min(_16975, NULL_SLOT);
                                            uint _16985 = asuint(asfloat(view_shifts.Load<uint>((min((min(_16975, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                                            uint _16986 = 1504u + _16985;
                                            _16995 = asuint(asfloat(heap_ByteAddressBuffer(_16976).Load<uint>((min(((_16986 < _16985) ? 1504u : _16986), 2147483584u) >> 2u) * 4 + 0)));
                                        }
                                        else
                                        {
                                            _16995 = 0u;
                                        }
                                        uint _31729;
                                        if (_16970)
                                        {
                                            _31729 = _16995;
                                        }
                                        else
                                        {
                                            uint _17000 = asuint(asfloat(table_lists.Load<uint>((_15681 >> 2u) * 4 + 0)));
                                            uint _17001 = min(_17000, NULL_SLOT);
                                            uint _17010 = asuint(asfloat(view_shifts.Load<uint>((min((min(_17000, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                                            uint _17011 = 1508u + _17010;
                                            _31729 = asuint(asfloat(heap_ByteAddressBuffer(_17001).Load<uint>((min(((_17011 < _17010) ? 1508u : _17011), 2147483584u) >> 2u) * 4 + 0)));
                                        }
                                        _17020 = _31729;
                                    }
                                    else
                                    {
                                        _17020 = 0u;
                                    }
                                    _17027 = (_16953 && (_16954 && (_16955 && (0.0f < _16436)))) ? (16u | _16566) : _16566;
                                    _17028 = _17020;
                                }
                                else
                                {
                                    _17027 = _16959;
                                    _17028 = 0u;
                                }
                                uint _17112;
                                uint _17113;
                                uint _17114;
                                uint _17115;
                                if (_16960)
                                {
                                    _17112 = _17027;
                                    _17113 = _16952;
                                    _17114 = _17028;
                                    _17115 = _16437;
                                }
                                else
                                {
                                    uint _17029 = 10u & _16566;
                                    bool _17030 = 10u == _17029;
                                    uint _17031 = 16u | _16566;
                                    bool _17033 = 0.0f < _16436;
                                    uint _31719;
                                    uint _31720;
                                    uint _31722;
                                    if (_17030)
                                    {
                                        _31719 = _17030 ? ((_16953 && (_16954 && (_16955 && (_17030 && _17033)))) ? (_17030 ? _17031 : _17029) : _16566) : _17029;
                                        _31720 = _16952;
                                        _31722 = _16437;
                                    }
                                    else
                                    {
                                        uint _17040 = 32832u & _16566;
                                        uint _17106;
                                        uint _17107;
                                        uint _17108;
                                        if (32832u != _17040)
                                        {
                                            uint _17042 = 4096u & _16566;
                                            bool _17043 = 0u == _17042;
                                            uint _17082;
                                            uint _17083;
                                            uint _17084;
                                            if (_17043)
                                            {
                                                uint _17044 = 16u & _16566;
                                                bool _17045 = 0u == _17044;
                                                uint _17059;
                                                uint _17060;
                                                uint _17061;
                                                if (_17045)
                                                {
                                                    uint _17046 = 16897u & _16566;
                                                    bool _17047 = 0u == _17046;
                                                    bool _17054 = _16953 && (_16954 && (_16955 && (_17047 && ((0u != _16566) && _17033))));
                                                    _17059 = _17047 ? (_17054 ? _16437 : 0u) : 0u;
                                                    _17060 = _17047 ? (_17054 ? (_17047 ? _17031 : _16566) : _16566) : _16566;
                                                    _17061 = _17046;
                                                }
                                                else
                                                {
                                                    _17059 = _17044;
                                                    _17060 = _17040;
                                                    _17061 = _16952;
                                                }
                                                uint _31726;
                                                uint _31727;
                                                uint _31728;
                                                if (_17045)
                                                {
                                                    _31726 = _17059;
                                                    _31727 = _17060;
                                                    _31728 = _17061;
                                                }
                                                else
                                                {
                                                    bool _17062 = 27u == _16525;
                                                    precise float _17063 = 255.0f * _16436;
                                                    precise float _17077 = 0.066666670143604278564453125f * asfloat(_17062 ? asuint(float((_17062 ? (((_17062 ? uint(asfloat(_17062 ? asuint(_17063) : _17059)) : _17059) >> 4u) & 15u) : _17059) & 255u)) : _17059);
                                                    _31726 = _17062 ? asuint(_17077) : _16437;
                                                    _31727 = _16566;
                                                    _31728 = _17061;
                                                }
                                                _17082 = _31726;
                                                _17083 = _31727;
                                                _17084 = _31728;
                                            }
                                            else
                                            {
                                                _17082 = _17042;
                                                _17083 = _17040;
                                                _17084 = _16952;
                                            }
                                            uint _31723;
                                            uint _31724;
                                            uint _31725;
                                            if (_17043)
                                            {
                                                _31723 = _17082;
                                                _31724 = _17083;
                                                _31725 = _17084;
                                            }
                                            else
                                            {
                                                bool _17086 = 131088u == (131088u & _16566);
                                                precise float _17087 = 255.0f * _16436;
                                                precise float _17101 = 0.066666670143604278564453125f * asfloat(_17086 ? asuint(float((_17086 ? (((_17086 ? uint(asfloat(_17086 ? asuint(_17087) : 0u)) : 0u) >> 4u) & 15u) : 0u) & 255u)) : 0u);
                                                _31723 = _17086 ? asuint(_17101) : 0u;
                                                _31724 = _16566;
                                                _31725 = _17084;
                                            }
                                            _17106 = _31723;
                                            _17107 = _31724;
                                            _17108 = _31725;
                                        }
                                        else
                                        {
                                            _17106 = 0u;
                                            _17107 = _16566;
                                            _17108 = _16952;
                                        }
                                        _31719 = _17107;
                                        _31720 = _17108;
                                        _31722 = _17106;
                                    }
                                    _17112 = _31719;
                                    _17113 = _31720;
                                    _17114 = 0u;
                                    _17115 = _31722;
                                }
                                _31707 = _17112;
                                _31709 = _17112;
                                _31711 = _17115;
                                _31713 = _17113;
                                _31715 = _17114;
                                _31717 = _17115;
                            }
                            _31708 = _31707;
                            _31710 = _31709;
                            _31712 = _31711;
                            _31714 = _31713;
                            _31716 = _31715;
                            _31718 = _31717;
                        }
                        else
                        {
                            _31708 = _16948;
                            _31710 = _16566;
                            _31712 = 0u;
                            _31714 = _16435;
                            _31716 = 0u;
                            _31718 = _16437;
                        }
                        _17122 = _31708;
                        _17123 = _31710;
                        _17124 = _31712;
                        _17125 = _31714;
                        _17126 = _31716;
                        _17127 = _31718;
                    }
                    else
                    {
                        _17122 = asuint(_16915);
                        _17123 = _16566;
                        _17124 = asuint(_16430.y);
                        _17125 = _16435;
                        _17126 = _16937;
                        _17127 = _16437;
                    }
                    uint _31659;
                    uint _31661;
                    uint _31663;
                    uint _31665;
                    uint _31667;
                    uint _31669;
                    if (_16947)
                    {
                        _31659 = _17123;
                        _31661 = _17126;
                        _31663 = _17124;
                        _31665 = _15916;
                        _31667 = _15914;
                        _31669 = _15912;
                    }
                    else
                    {
                        precise float _17140 = _16599 * _147;
                        precise float _17141 = _17140 + _145;
                        uint _17142 = uint(_17141);
                        uint _17150 = (1u << (_17142 & 31u)) & asuint(heap_Buffer_float4(min(asuint(asfloat(table_lists.Load<uint>((min((((_204 + 160u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0))), NULL_SLOT)).Load(min((_17142 >> 5u), 134217727u)).x);
                        uint _17151 = 8192u & _17123;
                        bool _17152 = 0u != _17150;
                        bool _17153 = 0u == _17151;
                        uint _17584;
                        uint _17585;
                        uint _17586;
                        uint _17587;
                        uint _17588;
                        uint _17589;
                        uint _17590;
                        uint _17591;
                        uint _17592;
                        uint _17593;
                        uint _17594;
                        uint _17595;
                        uint _17596;
                        uint _17597;
                        if (_17153)
                        {
                            uint _17155 = 1u & (_17123 >> 10u);
                            uint _31681;
                            uint _31682;
                            uint _31684;
                            uint _31685;
                            uint _31686;
                            uint _31687;
                            uint _31688;
                            uint _31689;
                            uint _31690;
                            uint _31691;
                            uint _31692;
                            uint _31693;
                            uint _31694;
                            if (1u == _17155)
                            {
                                uint _17161 = asuint(asfloat(table_lists.Load<uint>((_15681 >> 2u) * 4 + 0)));
                                uint _17162 = min(_17161, NULL_SLOT);
                                uint _17171 = asuint(asfloat(view_shifts.Load<uint>((min((min(_17161, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                                precise float _17172 = 255.0f * _16938.y;
                                precise float _17173 = 255.0f * _16940;
                                precise float _17174 = 255.0f * _15761;
                                uint _17175 = uint(_17172);
                                uint _17182 = ((_17175 << 8u) & 1792u) | uint(_17173);
                                uint _17185 = 1500u + _17171;
                                uint _17194 = (0u == (8u & _17175)) ? asuint(_16943) : 0u;
                                bool _17195 = 2047u != _17182;
                                uint _17392;
                                uint _17393;
                                uint _17394;
                                uint _17395;
                                uint _17396;
                                uint _17397;
                                uint _17398;
                                uint _17399;
                                uint _17400;
                                uint _17401;
                                uint _17402;
                                uint _17403;
                                if (_17195)
                                {
                                    uint _17204 = asuint(asfloat(table_lists.Load<uint>((min((((_204 + 480u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                                    uint _17205 = min(_17204, NULL_SLOT);
                                    uint _17214 = asuint(asfloat(view_shifts.Load<uint>((min((min(_17204, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                                    uint _17215 = _17182 * 32u;
                                    uint _17216 = _17215 + _17214;
                                    uint _17220 = min(((_17216 < _17214) ? _17215 : _17216), 2147483584u) >> 2u;
                                    float3 _17230 = asfloat(uint3(heap_ByteAddressBuffer(_17205).Load<uint>(_17220 * 4 + 0), heap_ByteAddressBuffer(_17205).Load<uint>((_17220 + 1u) * 4 + 0), heap_ByteAddressBuffer(_17205).Load<uint>((_17220 + 2u) * 4 + 0)));
                                    float _17231 = _17230.x;
                                    float _17232 = _17230.y;
                                    float _17233 = _17230.z;
                                    uint _17234 = _17215 + 12u;
                                    uint _17235 = _17234 + _17214;
                                    uint _17239 = min(((_17235 < _17214) ? _17234 : _17235), 2147483584u) >> 2u;
                                    float3 _17249 = asfloat(uint3(heap_ByteAddressBuffer(_17205).Load<uint>(_17239 * 4 + 0), heap_ByteAddressBuffer(_17205).Load<uint>((_17239 + 1u) * 4 + 0), heap_ByteAddressBuffer(_17205).Load<uint>((_17239 + 2u) * 4 + 0)));
                                    float _17250 = _17249.x;
                                    uint _17251 = asuint(_17250);
                                    float _17252 = _17249.y;
                                    uint _17253 = asuint(_17252);
                                    float _17254 = _17249.z;
                                    uint _17255 = asuint(_17254);
                                    precise float _17256 = _17232 * _17252;
                                    precise float _17257 = _17231 * _17250;
                                    precise float _17258 = _17257 + _17256;
                                    precise float _17259 = _17233 * _17254;
                                    precise float _17260 = _17259 + _17258;
                                    precise float _17261 = (-0.0f) - _17252;
                                    precise float _17262 = _17261 * _17260;
                                    precise float _17263 = _17262 + _17232;
                                    precise float _17264 = (-0.0f) - _17250;
                                    precise float _17265 = _17264 * _17260;
                                    precise float _17266 = _17265 + _17231;
                                    precise float _17267 = (-0.0f) - _17254;
                                    precise float _17268 = _17267 * _17260;
                                    precise float _17269 = _17268 + _17233;
                                    precise float _17270 = _17263 * _17263;
                                    precise float _17271 = _17266 * _17266;
                                    precise float _17272 = _17271 + _17270;
                                    precise float _17273 = _17269 * _17269;
                                    precise float _17274 = _17273 + _17272;
                                    float _17275 = rsqrt(_17274);
                                    precise float _17276 = _17263 * _17275;
                                    uint _17277 = asuint(_17276);
                                    precise float _17278 = _17269 * _17275;
                                    uint _17279 = asuint(_17278);
                                    precise float _17280 = _17231 * _17254;
                                    precise float _17281 = _17266 * _17275;
                                    uint _17282 = asuint(_17281);
                                    precise float _17283 = _17233 * _17252;
                                    precise float _17284 = (-0.0f) - _17280;
                                    precise float _17285 = _17233 * _17250;
                                    precise float _17286 = _17285 + _17284;
                                    precise float _17287 = (-0.0f) - _17283;
                                    precise float _17288 = _17232 * _17254;
                                    precise float _17289 = _17288 + _17287;
                                    precise float _17290 = _17232 * _17250;
                                    precise float _17291 = _17286 * _17286;
                                    precise float _17292 = (-0.0f) - _17290;
                                    precise float _17293 = _17231 * _17252;
                                    precise float _17294 = _17293 + _17292;
                                    precise float _17295 = _17289 * _17289;
                                    precise float _17296 = _17295 + _17291;
                                    precise float _17297 = _17294 * _17294;
                                    precise float _17298 = _17297 + _17296;
                                    float _17299 = rsqrt(_17298);
                                    precise float _17300 = _17299 * _17289;
                                    uint _17301 = asuint(_17300);
                                    precise float _17302 = _17299 * _17286;
                                    uint _17303 = asuint(_17302);
                                    precise float _17304 = _17299 * _17294;
                                    uint _17305 = asuint(_17304);
                                    uint _31695;
                                    uint _31696;
                                    uint _31697;
                                    uint _31698;
                                    uint _31699;
                                    uint _31700;
                                    uint _31701;
                                    uint _31702;
                                    uint _31703;
                                    uint _31704;
                                    uint _31705;
                                    uint _31706;
                                    if (1.0f > _16943)
                                    {
                                        precise float _17307 = 1.0f - _16943;
                                        uint _17316 = asuint(asfloat(table_lists.Load<uint>((min((((_204 + 2112u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                                        bool _17318 = (_17316 >> 31u) != 0u;
                                        uint _17322 = min((_17318 ? HEAP_VIEW_SLOT : _17316), NULL_SLOT);
                                        uint _17326 = min(((_17318 ? (_17316 << 4u) : 0u) + 48u), 2147483584u) >> 2u;
                                        float4 _17334 = asfloat(uint4(_914, _914, heap_ByteAddressBuffer(_17322).Load<uint>((_17326 + 2u) * 4 + 0), heap_ByteAddressBuffer(_17322).Load<uint>((_17326 + 3u) * 4 + 0)));
                                        float _17335 = _17334.z;
                                        float _17336 = _17334.w;
                                        precise float _17350 = _17336 * asfloat(_17124);
                                        precise float _17352 = _17336 * asfloat(_17125);
                                        float4 _17355 = heap_Texture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((min((((_204 + 704u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0))), NULL_SLOT)).SampleLevel(_63, float2(_17350, _17352), 0.0f);
                                        precise float _17359 = _17355.y * 2.0f;
                                        precise float _17360 = _17359 + (-1.0f);
                                        precise float _17361 = _17355.x * 2.0f;
                                        precise float _17362 = _17361 + (-1.0f);
                                        precise float _17363 = _17335 * _17360;
                                        precise float _17364 = _17335 * _17362;
                                        precise float _17365 = _17302 * _17363;
                                        precise float _17366 = _17300 * _17363;
                                        precise float _17367 = _17304 * _17363;
                                        precise float _17368 = _17276 * _17364;
                                        precise float _17369 = _17368 + _17365;
                                        precise float _17370 = _17281 * _17364;
                                        precise float _17371 = _17370 + _17366;
                                        precise float _17372 = _17278 * _17364;
                                        precise float _17373 = _17372 + _17367;
                                        precise float _17374 = _17307 * _17369;
                                        precise float _17375 = _17374 + _15913;
                                        precise float _17376 = _17307 * _17371;
                                        precise float _17377 = _17376 + _15915;
                                        precise float _17378 = _17307 * _17373;
                                        precise float _17379 = _17378 + _15911;
                                        precise float _17380 = _17375 * _17375;
                                        precise float _17381 = _17377 * _17377;
                                        precise float _17382 = _17381 + _17380;
                                        precise float _17383 = _17379 * _17379;
                                        precise float _17384 = _17383 + _17382;
                                        float _17385 = rsqrt(_17384);
                                        precise float _17386 = _17385 * _17375;
                                        precise float _17388 = _17385 * _17377;
                                        precise float _17390 = _17385 * _17379;
                                        _31695 = _17282;
                                        _31696 = _17279;
                                        _31697 = _17277;
                                        _31698 = _17251;
                                        _31699 = _17253;
                                        _31700 = _17255;
                                        _31701 = asuint(_17388);
                                        _31702 = asuint(_17386);
                                        _31703 = asuint(_17390);
                                        _31704 = _17301;
                                        _31705 = _17305;
                                        _31706 = _17303;
                                    }
                                    else
                                    {
                                        _31695 = _17282;
                                        _31696 = _17279;
                                        _31697 = _17277;
                                        _31698 = _17251;
                                        _31699 = _17253;
                                        _31700 = _17255;
                                        _31701 = _15916;
                                        _31702 = _15914;
                                        _31703 = _15912;
                                        _31704 = _17301;
                                        _31705 = _17305;
                                        _31706 = _17303;
                                    }
                                    _17392 = _31695;
                                    _17393 = _31696;
                                    _17394 = _31697;
                                    _17395 = _31698;
                                    _17396 = _31699;
                                    _17397 = _31700;
                                    _17398 = _31701;
                                    _17399 = _31702;
                                    _17400 = _31703;
                                    _17401 = _31704;
                                    _17402 = _31705;
                                    _17403 = _31706;
                                }
                                else
                                {
                                    _17392 = 1065353216u;
                                    _17393 = 0u;
                                    _17394 = 0u;
                                    _17395 = 0u;
                                    _17396 = 0u;
                                    _17397 = 1065353216u;
                                    _17398 = _15916;
                                    _17399 = _15914;
                                    _17400 = _15912;
                                    _17401 = 0u;
                                    _17402 = 0u;
                                    _17403 = 1065353216u;
                                }
                                float _17404 = asfloat(_17399);
                                precise float _17405 = _16917 - _17404;
                                float _17407 = asfloat(_17398);
                                precise float _17408 = asfloat(_17122) - _17407;
                                float _17409 = asfloat(_17400);
                                precise float _17410 = _16919 - _17409;
                                float _17411 = asfloat(_17194);
                                precise float _17413 = _16903 * _17405;
                                precise float _17414 = _17413 + _17404;
                                precise float _17415 = _16903 * _17408;
                                precise float _17416 = _17415 + _17407;
                                precise float _17417 = _16903 * _17410;
                                precise float _17418 = _17417 + _17409;
                                precise float _17420 = _17414 * _17414;
                                precise float _17421 = _17416 * _17416;
                                precise float _17422 = _17421 + _17420;
                                precise float _17423 = _17418 * _17418;
                                precise float _17424 = _17423 + _17422;
                                float _17425 = rsqrt(_17424);
                                precise float _17426 = _17416 * _17425;
                                precise float _17428 = _17414 * _17425;
                                precise float _17430 = _17418 * _17425;
                                uint _17565;
                                uint _17566;
                                uint _17567;
                                uint _17568;
                                uint _17569;
                                uint _17570;
                                if ((0.01960784383118152618408203125f < _17411) ? (!_17195) : true)
                                {
                                    _17565 = _17393;
                                    _17566 = 1u | _17123;
                                    _17567 = _17395;
                                    _17568 = _15916;
                                    _17569 = _15914;
                                    _17570 = _15912;
                                }
                                else
                                {
                                    precise float _17435 = asfloat(_17125) * 2.0f;
                                    precise float _17436 = _17435 + (-1.0f);
                                    precise float _17438 = asfloat(_17124) * 2.0f;
                                    precise float _17439 = _17438 + (-1.0f);
                                    precise float _17441 = _17436 * asfloat(_17403);
                                    precise float _17442 = _17436 * _17436;
                                    precise float _17444 = _17436 * asfloat(_17401);
                                    precise float _17446 = _17436 * asfloat(_17402);
                                    precise float _17448 = _17439 * asfloat(_17394);
                                    precise float _17449 = _17448 + _17441;
                                    precise float _17450 = _17439 * _17439;
                                    precise float _17451 = _17450 + _17442;
                                    precise float _17453 = _17439 * asfloat(_17392);
                                    precise float _17454 = _17453 + _17444;
                                    precise float _17456 = _17439 * asfloat(_17393);
                                    precise float _17457 = _17456 + _17446;
                                    precise float _17458 = _17449 * _17449;
                                    uint _17468 = asuint(asfloat(table_lists.Load<uint>((min((((_204 + 2112u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                                    bool _17470 = (_17468 >> 31u) != 0u;
                                    uint _17474 = min((_17470 ? HEAP_VIEW_SLOT : _17468), NULL_SLOT);
                                    uint _17478 = min(((_17470 ? (_17468 << 4u) : 0u) + 80u), 2147483584u) >> 2u;
                                    float3 _17488 = asfloat(uint3(heap_ByteAddressBuffer(_17474).Load<uint>(_17478 * 4 + 0), heap_ByteAddressBuffer(_17474).Load<uint>((_17478 + 1u) * 4 + 0), heap_ByteAddressBuffer(_17474).Load<uint>((_17478 + 2u) * 4 + 0)));
                                    float _17490 = _17488.y;
                                    precise float _17492 = _17454 * _17454;
                                    precise float _17493 = _17492 + _17458;
                                    precise float _17494 = _17457 * _17457;
                                    precise float _17495 = _17494 + _17493;
                                    precise float _17496 = sqrt(_17451) * _17488.x;
                                    precise float _17500 = (-0.0f) - rsqrt(_17495);
                                    float _17501 = asfloat(_17396);
                                    precise float _17502 = (-0.0f) - _17501;
                                    precise float _17503 = _17449 * _17500;
                                    precise float _17504 = _17503 + _17502;
                                    float _17505 = asfloat(_17395);
                                    precise float _17506 = (-0.0f) - _17505;
                                    precise float _17507 = _17454 * _17500;
                                    precise float _17508 = _17507 + _17506;
                                    float _17509 = asfloat(_17397);
                                    precise float _17510 = (-0.0f) - _17509;
                                    precise float _17511 = _17457 * _17500;
                                    precise float _17512 = _17511 + _17510;
                                    precise float _17513 = _17488.z * log2(clamp(_17496, 0.0f, 1.0f));
                                    precise float _17514 = _17490 * _17504;
                                    precise float _17515 = _17514 + _17501;
                                    precise float _17516 = _17490 * _17508;
                                    precise float _17517 = _17516 + _17505;
                                    precise float _17518 = _17490 * _17512;
                                    precise float _17519 = _17518 + _17509;
                                    float _17520 = exp2(_17513);
                                    precise float _17521 = _17501 - _17515;
                                    precise float _17522 = _17505 - _17517;
                                    precise float _17523 = _17509 - _17519;
                                    precise float _17524 = _17521 * _17520;
                                    precise float _17525 = _17524 + _17515;
                                    precise float _17526 = _17522 * _17520;
                                    precise float _17527 = _17526 + _17517;
                                    precise float _17528 = _17523 * _17520;
                                    precise float _17529 = _17528 + _17519;
                                    precise float _17531 = _17525 * _17525;
                                    precise float _17532 = _17527 * _17527;
                                    precise float _17533 = _17532 + _17531;
                                    precise float _17534 = _17529 * _17529;
                                    precise float _17535 = _17534 + _17533;
                                    float _17536 = rsqrt(_17535);
                                    precise float _17537 = (-0.0f) - _15913;
                                    precise float _17538 = _17525 * _17536;
                                    precise float _17539 = _17538 + _17537;
                                    precise float _17540 = (-0.0f) - _15915;
                                    precise float _17541 = _17527 * _17536;
                                    precise float _17542 = _17541 + _17540;
                                    precise float _17543 = _17411 * _17539;
                                    precise float _17544 = _17543 + _15913;
                                    precise float _17545 = _17529 * _17536;
                                    precise float _17546 = _17545 + _15941;
                                    precise float _17548 = _17411 * _17542;
                                    precise float _17549 = _17548 + _15915;
                                    precise float _17551 = _17544 * _17544;
                                    precise float _17552 = _17411 * _17546;
                                    precise float _17553 = _17552 + _15911;
                                    precise float _17554 = _17549 * _17549;
                                    precise float _17555 = _17554 + _17551;
                                    precise float _17556 = _17553 * _17553;
                                    precise float _17557 = _17556 + _17555;
                                    float _17558 = rsqrt(_17557);
                                    precise float _17559 = _17558 * _17549;
                                    precise float _17561 = _17558 * _17544;
                                    precise float _17563 = _17558 * _17553;
                                    _17565 = asuint(_17546);
                                    _17566 = 2053u | _17123;
                                    _17567 = asuint(_17549);
                                    _17568 = asuint(_17559);
                                    _17569 = asuint(_17561);
                                    _17570 = asuint(_17563);
                                }
                                _31681 = asuint(_17426);
                                _31682 = _17566;
                                _31684 = _17194;
                                _31685 = asuint(asfloat(heap_ByteAddressBuffer(_17162).Load<uint>((min(((_17185 < _17171) ? 1500u : _17185), 2147483584u) >> 2u) * 4 + 0)));
                                _31686 = (uint(_17174) >> 6u) & 1u;
                                _31687 = _16904;
                                _31688 = asuint(_17428);
                                _31689 = asuint(_17430);
                                _31690 = _17565;
                                _31691 = _17567;
                                _31692 = _17568;
                                _31693 = _17569;
                                _31694 = _17570;
                            }
                            else
                            {
                                _31681 = _17122;
                                _31682 = _17123;
                                _31684 = _15762;
                                _31685 = 0u;
                                _31686 = 0u;
                                _31687 = 0u;
                                _31688 = _16918;
                                _31689 = _16920;
                                _31690 = _16941;
                                _31691 = _17155;
                                _31692 = _15916;
                                _31693 = _15914;
                                _31694 = _15912;
                            }
                            _17584 = _31681;
                            _17585 = _31682;
                            _17586 = 0u;
                            _17587 = _31684;
                            _17588 = _31685;
                            _17589 = _31686;
                            _17590 = _31687;
                            _17591 = _31688;
                            _17592 = _31689;
                            _17593 = _31690;
                            _17594 = _31691;
                            _17595 = _31692;
                            _17596 = _31693;
                            _17597 = _31694;
                        }
                        else
                        {
                            _17584 = _17122;
                            _17585 = _17123;
                            _17586 = _17124;
                            _17587 = _15762;
                            _17588 = _17151;
                            _17589 = _16525;
                            _17590 = _17127;
                            _17591 = _16918;
                            _17592 = _16920;
                            _17593 = _16941;
                            _17594 = asuint(_16945);
                            _17595 = _15916;
                            _17596 = _15914;
                            _17597 = _15912;
                        }
                        uint _17646;
                        uint _17647;
                        uint _17648;
                        uint _17649;
                        uint _17650;
                        uint _17651;
                        uint _17652;
                        uint _17653;
                        uint _17654;
                        uint _17655;
                        uint _17656;
                        if (_17153)
                        {
                            _17646 = _17584;
                            _17647 = _17585;
                            _17648 = _17586;
                            _17649 = _17588;
                            _17650 = _17589;
                            _17651 = _17590;
                            _17652 = _17591;
                            _17653 = _17592;
                            _17654 = _17595;
                            _17655 = _17596;
                            _17656 = _17597;
                        }
                        else
                        {
                            precise float _17599 = 255.0f * asfloat(_17593);
                            uint _17600 = 16u | _17585;
                            uint _17601 = uint(_17599);
                            uint _17603 = 127u & _17601;
                            uint _17605 = (_17601 & 128u) | _17150;
                            bool _17606 = 0u != _17605;
                            precise float _17608 = 255.0f * asfloat(_17587);
                            uint _17616 = _17606 ? (((_17606 ? uint(asfloat(_17606 ? asuint(_17608) : _17605)) : _17605) >> 6u) & 1u) : 0u;
                            uint _31670;
                            uint _31671;
                            uint _31672;
                            uint _31673;
                            uint _31674;
                            uint _31675;
                            uint _31676;
                            uint _31677;
                            uint _31678;
                            uint _31679;
                            uint _31680;
                            if (_17152)
                            {
                                precise float _17618 = asfloat(_17591) - _15913;
                                precise float _17620 = asfloat(_17584) - _15915;
                                precise float _17622 = asfloat(_17592) - _15911;
                                float _17623 = asfloat(_17152 ? _16904 : 0u);
                                precise float _17624 = _17618 * _17623;
                                precise float _17625 = _17624 + _15913;
                                precise float _17626 = _17620 * _17623;
                                precise float _17627 = _17626 + _15915;
                                precise float _17628 = _17622 * _17623;
                                precise float _17629 = _17628 + _15911;
                                precise float _17630 = _17625 * _17625;
                                precise float _17631 = _17627 * _17627;
                                precise float _17632 = _17631 + _17630;
                                precise float _17633 = _17629 * _17629;
                                precise float _17634 = _17633 + _17632;
                                float _17635 = rsqrt(_17634);
                                precise float _17636 = _17627 * _17635;
                                precise float _17638 = _17625 * _17635;
                                precise float _17640 = _17629 * _17635;
                                _31670 = asuint(_17636);
                                _31671 = _17600;
                                _31672 = _17594;
                                _31673 = _17603;
                                _31674 = _17616;
                                _31675 = _16904;
                                _31676 = asuint(_17638);
                                _31677 = asuint(_17640);
                                _31678 = _15916;
                                _31679 = _15914;
                                _31680 = _15912;
                            }
                            else
                            {
                                _31670 = _17584;
                                _31671 = _17600;
                                _31672 = _17594;
                                _31673 = _17603;
                                _31674 = _17616;
                                _31675 = 0u;
                                _31676 = _17591;
                                _31677 = _17592;
                                _31678 = _15916;
                                _31679 = _15914;
                                _31680 = _15912;
                            }
                            _17646 = _31670;
                            _17647 = _31671;
                            _17648 = _31672;
                            _17649 = _31673;
                            _17650 = _31674;
                            _17651 = _31675;
                            _17652 = _31676;
                            _17653 = _31677;
                            _17654 = _31678;
                            _17655 = _31679;
                            _17656 = _31680;
                        }
                        uint _31658;
                        uint _31660;
                        uint _31662;
                        uint _31664;
                        uint _31666;
                        uint _31668;
                        if ((0u != _17650) ? (!(0u != ((_17647 & 1024u) | _17150))) : true)
                        {
                            _31658 = _17647;
                            _31660 = _17649;
                            _31662 = _17648;
                            _31664 = _17654;
                            _31666 = _17655;
                            _31668 = _17656;
                        }
                        else
                        {
                            float _17664 = asfloat(_17655);
                            precise float _17665 = asfloat(_17652) - _17664;
                            float _17667 = asfloat(_17654);
                            precise float _17668 = asfloat(_17646) - _17667;
                            float _17670 = asfloat(_17656);
                            precise float _17671 = asfloat(_17653) - _17670;
                            float _17672 = asfloat(_17651);
                            precise float _17673 = _17665 * _17672;
                            precise float _17674 = _17673 + _17664;
                            precise float _17675 = _17668 * _17672;
                            precise float _17676 = _17675 + _17667;
                            precise float _17677 = _17671 * _17672;
                            precise float _17678 = _17677 + _17670;
                            precise float _17679 = _17674 * _17674;
                            precise float _17680 = _17676 * _17676;
                            precise float _17681 = _17680 + _17679;
                            precise float _17682 = _17678 * _17678;
                            precise float _17683 = _17682 + _17681;
                            float _17684 = rsqrt(_17683);
                            precise float _17685 = _17676 * _17684;
                            precise float _17687 = _17674 * _17684;
                            precise float _17689 = _17678 * _17684;
                            _31658 = _17647;
                            _31660 = _17649;
                            _31662 = _17648;
                            _31664 = asuint(_17685);
                            _31666 = asuint(_17687);
                            _31668 = asuint(_17689);
                        }
                        _31659 = _31658;
                        _31661 = _31660;
                        _31663 = _31662;
                        _31665 = _31664;
                        _31667 = _31666;
                        _31669 = _31668;
                    }
                    _17697 = _31659;
                    _17698 = _31661;
                    _17699 = _31663;
                    _17700 = _31665;
                    _17701 = _31667;
                    _17702 = _31669;
                }
                else
                {
                    _17697 = _16566;
                    _17698 = 0u;
                    _17699 = _16437;
                    _17700 = _15916;
                    _17701 = _15914;
                    _17702 = _15912;
                }
                precise float _17703 = _16214.x - _16216;
                precise float _17704 = _16221 * _17703;
                precise float _17705 = _17704 + _16216;
                uint _17738;
                if (_16234)
                {
                    uint _17711 = asuint(asfloat(table_lists.Load<uint>((_15262 >> 2u) * 4 + 0)));
                    bool _17713 = (_17711 >> 31u) != 0u;
                    uint _17717 = min((_17713 ? HEAP_VIEW_SLOT : _17711), NULL_SLOT);
                    uint _17721 = min(((_17713 ? (_17711 << 4u) : 0u) + 192u), 2147483584u) >> 2u;
                    float2 _17728 = asfloat(uint2(heap_ByteAddressBuffer(_17717).Load<uint>(_17721 * 4 + 0), heap_ByteAddressBuffer(_17717).Load<uint>((_17721 + 1u) * 4 + 0)));
                    float _17730 = _17728.y;
                    precise float _17731 = _17728.x - _17730;
                    precise float _17732 = _16221 * _17731;
                    precise float _17733 = _17732 + _17730;
                    precise float _17734 = _17733 - _17705;
                    precise float _17735 = _16233 * _17734;
                    precise float _17736 = _17735 + _17705;
                    _17738 = asuint(_17736);
                }
                else
                {
                    _17738 = asuint(_17705);
                }
                precise float _17739 = _16514 * _15913;
                float _17740 = asfloat(_17699);
                precise float _17742 = _16510 * _15915;
                precise float _17743 = _17742 + _17739;
                precise float _17744 = _16521 * _15911;
                precise float _17745 = _17744 + _17743;
                uint _22550;
                uint _22551;
                uint _22552;
                uint _22553;
                uint _22554;
                uint _22555;
                bool _31203;
                bool _32252;
                if (countbits(WaveActiveBallot((0.0f == _17740) ? (!(0.0f >= _17745)) : true).x) != 0u)
                {
                    precise float _17762 = _16921 * asfloat(_17701);
                    bool _17764 = 0.0f < _17740;
                    precise float _17766 = _16922 * asfloat(_17700);
                    precise float _17767 = _17766 + _17762;
                    precise float _17769 = 0.5f * _15849;
                    precise float _17771 = _16923 * asfloat(_17702);
                    precise float _17772 = _17771 + _17767;
                    uint _17773 = asuint(_17772);
                    precise float _17774 = 0.004999999888241291046142578125f * _17769;
                    precise float _17775 = _17774 + 0.0f;
                    precise float _17777 = _17772 * _17772;
                    uint _17781 = asuint(heap_Texture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((_269 >> 2u) * 4 + 0))), NULL_SLOT)).Load(int3(uint2(_99, _143), 0u)).y);
                    precise float _17782 = (-0.0f) - _17777;
                    precise float _17783 = _17782 * _17777;
                    precise float _17784 = _17783 + 1.0f;
                    uint _17790 = asuint(asfloat(table_lists.Load<uint>((_16444 >> 2u) * 4 + 0)));
                    bool _17792 = (_17790 >> 31u) != 0u;
                    uint _17796 = min((_17792 ? HEAP_VIEW_SLOT : _17790), NULL_SLOT);
                    uint _17800 = min(((_17792 ? (_17790 << 4u) : 0u) + 256u), 2147483584u) >> 2u;
                    float2 _17807 = asfloat(uint2(heap_ByteAddressBuffer(_17796).Load<uint>(_17800 * 4 + 0), heap_ByteAddressBuffer(_17796).Load<uint>((_17800 + 1u) * 4 + 0)));
                    float _17808 = _17807.x;
                    uint _17810 = 7u & _17781;
                    bool _17812 = 5u != _17810;
                    bool _17816 = 1u == (3u & _17781);
                    float _17817 = asfloat((_17764 && ((0u == (3104u & _17697)) && _17812)) ? 1000593162u : 981668463u);
                    precise float _17818 = _16333 * _17817;
                    precise float _17819 = _17818 + _17817;
                    uint _17820 = _17816 ? 0u : asuint(_17775);
                    precise float _17821 = clamp(_17784, 0.0f, 1.0f) * _17819;
                    uint _17822 = asuint(_17821);
                    float _17830 = (((_17822 | _17820) & 2147483647u) == 0u) ? asfloat(_17822 & _17820) : max(_17821, asfloat(_17820));
                    precise float _17831 = _15915 * _17830;
                    precise float _17832 = _17831 + _15851;
                    uint _17833 = asuint(_17832);
                    precise float _17834 = _15913 * _17830;
                    precise float _17835 = _17834 + _15853;
                    uint _17836 = asuint(_17835);
                    precise float _17837 = _15911 * _17830;
                    precise float _17838 = _17837 + _15875;
                    uint _17839 = asuint(_17838);
                    uint _17840 = _16234 ? 16u : 32u;
                    uint _17945;
                    if (_17808 <= _15849)
                    {
                        uint _17846 = asuint(asfloat(table_lists.Load<uint>((_15681 >> 2u) * 4 + 0)));
                        uint _17847 = min(_17846, NULL_SLOT);
                        uint _17856 = asuint(asfloat(view_shifts.Load<uint>((min((min(_17846, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                        uint _17857 = 1532u + _17856;
                        uint _17866 = 1536u + _17856;
                        uint _17875 = 1520u + _17856;
                        precise float _17888 = 0.3333333432674407958984375f * float(asuint(asfloat(heap_ByteAddressBuffer(_17847).Load<uint>((min(((_17866 < _17856) ? 1536u : _17866), 2147483584u) >> 2u) * 4 + 0))) + _143);
                        precise float _17889 = 0.3333333432674407958984375f * float(asuint(asfloat(heap_ByteAddressBuffer(_17847).Load<uint>((min(((_17857 < _17856) ? 1532u : _17857), 2147483584u) >> 2u) * 4 + 0))) + _99);
                        float _17890 = frac(_17888);
                        float _17892 = (_17890 >= 1.0f) ? 0.999999940395355224609375f : _17890;
                        precise float _17893 = (-0.0f) - _17888;
                        precise float _17895 = (-0.0f) - _17892;
                        float _17897 = frac(_17889);
                        float _17899 = (_17897 >= 1.0f) ? 0.999999940395355224609375f : _17897;
                        precise float _17900 = (-0.0f) - _17889;
                        precise float _17902 = 3.0f * ((_17888 >= _17893) ? _17892 : _17895);
                        precise float _17903 = (-0.0f) - _17899;
                        precise float _17905 = 3.0f * _17902;
                        precise float _17906 = 3.0f * ((_17889 >= _17900) ? _17899 : _17903);
                        precise float _17907 = _17906 + _17905;
                        uint _17909 = asuint(asfloat(heap_ByteAddressBuffer(_17847).Load<uint>((min(((_17875 < _17856) ? 1520u : _17875), 2147483584u) >> 2u) * 4 + 0))) + uint(int(_17907));
                        uint _17914 = uint((954437177ull * uint64_t(_17909)) >> 32ull) >> 1u;
                        uint _17917 = _17909 - ((_17914 << 3u) + _17914);
                        bool _17918 = 0u != _17917;
                        precise float _17933 = 0.100000001490116119384765625f * asfloat(_17918 ? asuint(float((_17918 ? ((407331666u >> ((_17918 ? (28u & (_17918 ? ((_17917 << 2u) + 28u) : 1063675494u)) : 1063675494u) & 31u)) & 15u) : 1063675494u) & 255u)) : 1063675494u);
                        precise float _17936 = _17807.y - _17808;
                        precise float _17937 = _15849 - _17808;
                        precise float _17938 = 1.0f / _17936;
                        precise float _17939 = _17937 * _17938;
                        _17945 = ((asfloat(_17918 ? asuint(_17933) : 1063675494u) > clamp(_17939, 0.0f, 1.0f)) ? 0u : 128u) | _17840;
                    }
                    else
                    {
                        _17945 = _17840;
                    }
                    bool _17946 = 0.0f > _17745;
                    uint _18091;
                    uint _18092;
                    uint _18093;
                    if (_17764 ? (_17812 ? (!_17946) : true) : true)
                    {
                        _18091 = _17833;
                        _18092 = _17836;
                        _18093 = _17839;
                    }
                    else
                    {
                        uint _18019;
                        if (0u == _17810)
                        {
                            uint _17959 = asuint(asfloat(table_lists.Load<uint>((min((((_204 + 608u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                            uint _17960 = min(_17959, NULL_SLOT);
                            uint _17969 = asuint(asfloat(view_shifts.Load<uint>((min((min(_17959, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                            uint _17971 = (((uint(_16406) << 8u) | uint(_16407)) * 48u) + 12u;
                            uint _17972 = _17971 + _17969;
                            uint _17989 = asuint(asfloat(table_lists.Load<uint>((min((((_204 + 96u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                            uint _17990 = min(_17989, NULL_SLOT);
                            uint _17999 = asuint(asfloat(view_shifts.Load<uint>((min((min(_17989, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                            uint _18002 = ((asuint(asfloat(heap_ByteAddressBuffer(_17960).Load<uint>((min(((_17972 < _17969) ? _17971 : _17972), 2147483584u) >> 2u) * 4 + 0))) >> 16u) * 32u) + 24u;
                            uint _18003 = _18002 + _17999;
                            _18019 = (_17764 && (_17812 && (_17946 && (1u == (1u & (asuint(asfloat(heap_ByteAddressBuffer(_17990).Load<uint>((min(((_18003 < _17999) ? _18002 : _18003), 2147483584u) >> 2u) * 4 + 0))) >> 20u)))))) ? 4294967295u : 0u;
                        }
                        else
                        {
                            _18019 = 0u;
                        }
                        uint _31655;
                        uint _31656;
                        uint _31657;
                        if (4294967295u == _18019)
                        {
                            _31655 = _17833;
                            _31656 = _17836;
                            _31657 = _17839;
                        }
                        else
                        {
                            uint _18078;
                            if (0u != _17698)
                            {
                                uint _18031 = asuint(asfloat(table_lists.Load<uint>((min((((_204 + 640u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                                uint _18032 = min(_18031, NULL_SLOT);
                                uint _18041 = asuint(asfloat(view_shifts.Load<uint>((min((min(_18031, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                                precise float _18042 = 1.0f - _17740;
                                uint _18044 = _17698 * 48u;
                                uint _18045 = _18044 + 36u;
                                uint _18046 = _18045 + _18041;
                                uint _18054 = _18044 + 40u;
                                uint _18055 = _18054 + _18041;
                                float _18062 = asfloat(heap_ByteAddressBuffer(_18032).Load<uint>((min(((_18055 < _18041) ? _18054 : _18055), 2147483584u) >> 2u) * 4 + 0));
                                uint _18063 = _18044 + 44u;
                                uint _18064 = _18063 + _18041;
                                precise float _18072 = asfloat(heap_ByteAddressBuffer(_18032).Load<uint>((min(((_18046 < _18041) ? _18045 : _18046), 2147483584u) >> 2u) * 4 + 0)) * log2(_18042);
                                precise float _18073 = asfloat(heap_ByteAddressBuffer(_18032).Load<uint>((min(((_18064 < _18041) ? _18063 : _18064), 2147483584u) >> 2u) * 4 + 0)) - _18062;
                                precise float _18075 = exp2(_18072) * _18073;
                                precise float _18076 = _18075 + _18062;
                                _18078 = asuint(_18076);
                            }
                            else
                            {
                                _18078 = _17816 ? 1022739087u : 1036831949u;
                            }
                            precise float _18079 = (-0.0f) - _15915;
                            float _18080 = asfloat(_18078);
                            precise float _18081 = _18079 * _18080;
                            precise float _18082 = _18081 + _15851;
                            precise float _18084 = (-0.0f) - _15913;
                            precise float _18085 = _18084 * _18080;
                            precise float _18086 = _18085 + _15853;
                            precise float _18088 = _15941 * _18080;
                            precise float _18089 = _18088 + _15875;
                            _31655 = asuint(_18082);
                            _31656 = asuint(_18086);
                            _31657 = asuint(_18089);
                        }
                        _18091 = _31655;
                        _18092 = _31656;
                        _18093 = _31657;
                    }
                    uint _18094 = _209 & 65535u;
                    uint _18100 = uint((uint64_t(_205) | (uint64_t(_18094) << 32ull)) >> 8ull);
                    uint4 _18101 = WaveActiveBallot(true);
                    precise float _18104 = (-140.0f) + _15849;
                    float _18105 = asfloat(_15917 ? asuint(_15977) : 0u);
                    precise float _18106 = _15284 + _18105;
                    uint _18107 = asuint(_18106);
                    uint _18108 = WaveReadLaneAt(_18100, firstbitlow(_18101.x));
                    precise float _18109 = 0.01666666753590106964111328125f * _18104;
                    float _18110 = clamp(_18109, 0.0f, 1.0f);
                    float _18111 = abs(_17745);
                    uint _18113 = asuint(_18111);
                    uint64_t _18128 = uint64_t(_18108) << 8ull;
                    precise float _18132 = (-2.0f) * _18110;
                    precise float _18133 = _18132 + 3.0f;
                    uint _18134 = uint(_18128) | 48u;
                    precise float _18135 = 1.0f / ((((1036831949u | _18113) & 2147483647u) == 0u) ? asfloat(1036831949u & _18113) : max(0.100000001490116119384765625f, _18111));
                    uint _18140 = min(((_18134 >> 16u) | ((uint(_18128 >> 32ull) & 255u) << 16u)), 2097151u);
                    uint _18143 = min((_18140 << 3u), 2147483584u) >> 2u;
                    float2 _18150 = asfloat(uint2(0u, 0u));
                    uint _18153 = asuint(_18150.x);
                    uint _18163 = min((_210 + _18153), NULL_SLOT);
                    uint _18172 = 1u;
                    precise float _18173 = _18110 * _18133;
                    uint _18180 = countbits((WaveGetLaneIndex() >= 32u) ? 4294967295u : ((1u << (WaveGetLaneIndex() & 31u)) - 1u));
                    uint _18181 = 516u | _17945;
                    precise float _18182 = _18110 * _18173;
                    precise float _18183 = 0.20000000298023223876953125f * _18135;
                    precise float _18184 = _18183 + _18105;
                    precise float _18185 = _18182 * (-5.0f);
                    precise float _18186 = _18185 + 8.5f;
                    precise float _18187 = _18184 + _18186;
                    bool _18188 = int(_18172) > int(0u);
                    precise float _18189 = ((((981668463u | _18107) & 2147483647u) == 0u) ? asfloat(981668463u & _18107) : max(0.001000000047497451305389404296875f, _18106)) + _18187;
                    uint4 _18190 = WaveActiveBallot(_18188);
                    uint _18191 = _18190.x;
                    uint _21664;
                    uint _21665;
                    uint _21666;
                    uint _21667;
                    uint _21668;
                    uint _21669;
                    bool _31205;
                    bool _32251;
                    if (_18188)
                    {
                        // site 2 (console E 0x83e8, X 0x9308): the walk is a host ray query of scene0; the root load before
                        // it (header +48) is the constant 1. The header comment says what each value is.
                        {
                            float3 rq_origin = float3(asfloat(_18091), asfloat(_18092), asfloat(_18093));
                            float3 rq_direction = float3(_16510, _16514, _16521);
                            float rq_tmin = max(_18189, 0.0f);
                            float rq_tmax = asfloat(1166016512u);
                            bool rq_hit = false;
                            float rq_t = 0.0f;
                            float2 rq_bary = 0.0f.xx;
                            bool rq_front = false;
                            uint rq_count = 0u;
                            if ((rq_tmin < rq_tmax) && !isnan(_18189) && !any(isnan(rq_origin)) && !any(isnan(rq_direction)))
                            {
                                RayQuery<RAY_FLAG_ACCEPT_FIRST_HIT_AND_END_SEARCH | RAY_FLAG_SKIP_PROCEDURAL_PRIMITIVES> rq;
                                RayDesc rq_ray = { rq_origin, rq_tmin, rq_direction, rq_tmax };
                                rq.TraceRayInline(scene0, _18181, 0xA0u, rq_ray);
                                while (rq.Proceed())
                                {
                                    // the walk's stop (console 0x922c): the lane leaves where 65535u > its count of passes fails
                                    if (!(65535u > rq_count))
                                    {
                                        rq.Abort();
                                        break;
                                    }
                                    rq_count = rq_count + 1u;
                                    // a non-opaque candidate: the body decides; its commit ends the walk (accept-first)
                                    if ((rq.CandidateType() == CANDIDATE_NON_OPAQUE_TRIANGLE) && site2_commits(rq.CandidateTriangleRayT(),
                                        rq.CandidateInstanceID(), rq.CandidateInstanceContributionToHitGroupIndex(), rq.CandidateGeometryIndex(), _204, _16514, _18092, _16521, _18093, _16510, _18091, _64))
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
                            _21664 = rq_hit ? asuint(rq_bary.y) : 0u; // v10 BaryJ
                            _21665 = rq_hit ? asuint(rq_bary.x) : 0u; // v11 BaryI
                            _21666 = rq_hit ? asuint(rq_t) : 1166016512u; // v20 CommittedTOrEntry
                            _21667 = rq_hit ? 1u : 0u; // v21 Hit
                            _21668 = rq_hit ? 1u : 0u; // v22 Instance
                            _21669 = rq_count; // v26 count
                            _32251 = _32248; // as at a walk left normally
                            _31205 = true; // as at a walk left normally
                        }
                    }
                    else
                    {
                        _21664 = 0u;
                        _21665 = 0u;
                        _21666 = 1166016512u;
                        _21667 = 0u;
                        _21668 = 0u;
                        _21669 = 0u;
                        _32251 = _32248;
                        _31205 = true;
                    }
                    uint _31535;
                    uint _31537;
                    uint _31539;
                    uint _31541;
                    uint _31543;
                    uint _31545;
                    bool _32273;
                    if (_31205)
                    {
                        bool _21673 = 0u != _21667;
                        bool _21675 = 65534u < _21669;
                        bool _21676 = 0u != (_21673 ? ((4u > (4u & _21667)) ? 1u : 2u) : 0u);
                        uint _21946;
                        uint _21947;
                        uint _21948;
                        uint _21949;
                        uint _21950;
                        uint _21951;
                        if (_21675 ? false : (!_21676))
                        {
                            _21946 = 3296329728u;
                            _21947 = 0u;
                            _21948 = 0u;
                            _21949 = 0u;
                            _21950 = 0u;
                            _21951 = 0u;
                        }
                        else
                        {
                            uint64_t _21683 = uint64_t(_21668 >> 3u) << 6ull;
                            uint _21684 = uint(_21683);
                            uint _21687 = _21684 + (_205 & 4294967040u);
                            bool _21688 = _21687 < _21684;
                            bool _21694 = 0u != _21668;
                            uint _21695 = 52u | _21687;
                            uint _21698 = ((((_18094 & 255u) + uint(_21683 >> 32ull)) + uint(_21675 ? _21688 : (_21676 && _21688))) & 255u) << 16u;
                            uint _21700 = min(((_21695 >> 16u) | _21698), 2097151u);
                            uint _21703 = min((_21700 << 3u), 2147483584u) >> 2u;
                            float2 _21710 = asfloat(uint2(0u, 0u));
                            uint _21713 = asuint(_21710.x);
                            uint _21723 = min((_210 + _21713), NULL_SLOT);
                            uint _21730 = rt_contribution;
                            bool _21735 = _21694 ? (!_21673) : true;
                            bool _21737 = _21675 ? _21735 : (_21676 ? _21735 : true);
                            uint _21833;
                            if (_21737)
                            {
                                _21833 = 0u;
                            }
                            else
                            {
                                uint _21738 = 60u | _21687;
                                uint _21742 = min(((_21738 >> 16u) | _21698), 2097151u);
                                uint _21745 = min((_21742 << 3u), 2147483584u) >> 2u;
                                float2 _21752 = asfloat(uint2(0u, 0u));
                                uint _21755 = asuint(_21752.x);
                                uint _21765 = min((_210 + _21755), NULL_SLOT);
                                uint _21772 = 0u;
                                uint64_t _21776 = uint64_t(_21667 >> 3u) << 6ull;
                                uint64_t _21781 = uint64_t(asuint(asfloat(_21772))) << 8ull;
                                uint _21782 = uint(_21781);
                                uint _21785 = _21782 + uint(_21776);
                                bool _21788 = _21694 && (_21673 && (_21785 < _21782));
                                uint _21794 = 48u | _21785;
                                uint _21799 = min(((_21794 >> 16u) | ((((uint(_21781 >> 32ull) + uint(_21776 >> 32ull)) + uint(_21675 ? _21788 : (_21676 && _21788))) & 255u) << 16u)), 2097151u);
                                uint _21802 = min((_21799 << 3u), 2147483584u) >> 2u;
                                float2 _21809 = asfloat(uint2(0u, 0u));
                                uint _21812 = asuint(_21809.x);
                                uint _21822 = min((_210 + _21812), NULL_SLOT);
                                _21833 = asuint(asfloat((rt_geometry << 8u))) >> 8u;
                            }
                            uint _21834 = _21833 + (16383u & asuint(asfloat(_21730)));
                            uint _31548;
                            uint _31549;
                            uint _31550;
                            uint _31551;
                            uint _31553;
                            if (_21737)
                            {
                                _31548 = _21666;
                                _31549 = _21664;
                                _31550 = _21834;
                                _31551 = 4294967295u;
                                _31553 = _21665;
                            }
                            else
                            {
                                uint _21835 = 60u | _21687;
                                uint _21836 = 7u & _21667;
                                uint _21839 = min(((_21835 >> 16u) | _21698), 2097151u);
                                uint _21842 = min((_21839 << 3u), 2147483584u) >> 2u;
                                float2 _21849 = asfloat(uint2(0u, 0u));
                                uint _21852 = asuint(_21849.x);
                                uint _21862 = min((_210 + _21852), NULL_SLOT);
                                uint _21869 = 0u;
                                uint64_t _21877 = uint64_t(_21667 >> 3u) << 6ull;
                                bool _21882 = _21694 && (_21673 && (2u > _21836));
                                uint _21885 = (_21675 ? _21882 : (_21676 && _21882)) ? ((_21836 << 2u) + 52u) : 52u;
                                uint _21886 = _21885 + uint(_21877);
                                bool _21889 = _21694 && (_21673 && (_21886 < _21885));
                                uint64_t _21895 = uint64_t(asuint(asfloat(_21869))) << 8ull;
                                uint _21899 = _21886 + uint(_21895);
                                bool _21902 = _21694 && (_21673 && (_21899 < _21886));
                                uint _21912 = min(((_21899 >> 16u) | (((((uint(_21877 >> 32ull) + uint(_21675 ? _21889 : (_21676 && _21889))) + uint(_21895 >> 32ull)) + uint(_21675 ? _21902 : (_21676 && _21902))) & 255u) << 16u)), 2097151u);
                                uint _21915 = min((_21912 << 3u), 2147483584u) >> 2u;
                                float2 _21922 = asfloat(uint2(0u, 0u));
                                uint _21925 = asuint(_21922.x);
                                uint _21935 = min((_210 + _21925), NULL_SLOT);
                                _31548 = _21666;
                                _31549 = _21664;
                                _31550 = _21834;
                                _31551 = asuint(asfloat(rt_primitive));
                                _31553 = _21665;
                            }
                            _21946 = _31548;
                            _21947 = _31549;
                            _21948 = _31550;
                            _21949 = _31551;
                            _21950 = 4294967295u;
                            _21951 = _31553;
                        }
                        uint _31534;
                        uint _31536;
                        uint _31538;
                        uint _31540;
                        uint _31542;
                        uint _31544;
                        if (4294967295u == _21950)
                        {
                            uint _21956 = min((((_204 + 256u) >> 5u) << 2u), 2147483584u);
                            uint _21961 = asuint(asfloat(table_lists.Load<uint>((_21956 >> 2u) * 4 + 0)));
                            uint _21962 = min(_21961, NULL_SLOT);
                            uint _21971 = asuint(asfloat(view_shifts.Load<uint>((min((min(_21961, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                            uint _21976 = asuint(asfloat(table_lists.Load<uint>((_15681 >> 2u) * 4 + 0)));
                            uint _21977 = min(_21976, NULL_SLOT);
                            uint _21986 = asuint(asfloat(view_shifts.Load<uint>((min((min(_21976, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                            uint _21987 = _21948 * 116u;
                            uint _21988 = _21987 + 8u;
                            uint _21989 = _21988 + _21971;
                            uint _21998 = _21987 + _21971;
                            uint _22007 = 1808u + _21986;
                            uint _22542;
                            if (asuint(asfloat(heap_ByteAddressBuffer(_21977).Load<uint>((min(((_22007 < _21986) ? 1808u : _22007), 2147483584u) >> 2u) * 4 + 0))) == asuint(asfloat(heap_ByteAddressBuffer(_21962).Load<uint>((min(((_21989 < _21971) ? _21988 : _21989), 2147483584u) >> 2u) * 4 + 0))))
                            {
                                uint _22021 = asuint(asfloat(table_lists.Load<uint>((_21956 >> 2u) * 4 + 0)));
                                uint _22022 = min(_22021, NULL_SLOT);
                                uint _22031 = asuint(asfloat(view_shifts.Load<uint>((min((min(_22021, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                                uint _22032 = _21987 + 4u;
                                uint _22033 = _22032 + _22031;
                                uint _31547;
                                if (0u == (8u & asuint(asfloat(heap_ByteAddressBuffer(_22022).Load<uint>((min(((_22033 < _22031) ? _22032 : _22033), 2147483584u) >> 2u) * 4 + 0)))))
                                {
                                    uint _22048 = asuint(asfloat(table_lists.Load<uint>((_21956 >> 2u) * 4 + 0)));
                                    uint _22049 = min(_22048, NULL_SLOT);
                                    uint _22058 = asuint(asfloat(view_shifts.Load<uint>((min((min(_22048, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                                    uint _22059 = _21987 + 20u;
                                    uint _22060 = _22059 + _22058;
                                    uint _22068 = asuint(asfloat(heap_ByteAddressBuffer(_22049).Load<uint>((min(((_22060 < _22058) ? _22059 : _22060), 2147483584u) >> 2u) * 4 + 0)));
                                    bool _22069 = 0u == _22068;
                                    uint _22137;
                                    uint _22138;
                                    uint _22139;
                                    uint _22140;
                                    uint _22141;
                                    uint _22142;
                                    if (_22069)
                                    {
                                        uint _22074 = asuint(asfloat(table_lists.Load<uint>((_21956 >> 2u) * 4 + 0)));
                                        uint _22075 = min(_22074, NULL_SLOT);
                                        uint _22084 = asuint(asfloat(view_shifts.Load<uint>((min((min(_22074, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                                        uint _22085 = _21987 + 88u;
                                        uint _22086 = _22085 + _22084;
                                        uint _22094 = asuint(asfloat(heap_ByteAddressBuffer(_22075).Load<uint>((min(((_22086 < _22084) ? _22085 : _22086), 2147483584u) >> 2u) * 4 + 0)));
                                        uint _22096 = _22094 >> 9u;
                                        uint _22098 = _22094 >> 18u;
                                        float _22106 = float(510u & _22096);
                                        float _22110 = float(510u & _22098);
                                        float _22112 = exp2(float(int((_22094 >> 27u) - 24u)));
                                        precise float _22117 = _22106 * _22112;
                                        precise float _22118 = float(510u & _22094) * _22112;
                                        precise float _22120 = _22110 * _22112;
                                        uint _22121 = (1u == (1u & _22098)) ? 3212836864u : 1065353216u;
                                        precise float _22123 = asfloat((1u == (1u & _22096)) ? 3212836864u : 1065353216u) * _22117;
                                        precise float _22125 = asfloat((1u == (1u & _22094)) ? 3212836864u : 1065353216u) * _22118;
                                        precise float _22128 = asfloat(_22121) * _22120;
                                        precise float _22129 = _22123 * _22123;
                                        precise float _22130 = _22125 * _22125;
                                        precise float _22131 = _22130 + _22129;
                                        precise float _22132 = _22128 * _22128;
                                        precise float _22133 = _22132 + _22131;
                                        _22137 = asuint(_22125);
                                        _22138 = asuint(clamp(sqrt(_22133), 0.0f, 1.0f));
                                        _22139 = _22121;
                                        _22140 = asuint(_22118);
                                        _22141 = asuint(_22110);
                                        _22142 = asuint(_22106);
                                    }
                                    else
                                    {
                                        _22137 = _21947;
                                        _22138 = 1065353216u;
                                        _22139 = _22068;
                                        _22140 = _21948;
                                        _22141 = _21949;
                                        _22142 = 0u;
                                    }
                                    uint _31546;
                                    if (_22069)
                                    {
                                        _31546 = _22138;
                                    }
                                    else
                                    {
                                        uint _22147 = asuint(asfloat(table_lists.Load<uint>((_21956 >> 2u) * 4 + 0)));
                                        uint _22148 = min(_22147, NULL_SLOT);
                                        uint _22157 = asuint(asfloat(view_shifts.Load<uint>((min((min(_22147, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                                        float _22158 = asfloat(_21951);
                                        precise float _22159 = 1.0f - _22158;
                                        float _22160 = asfloat(_22137);
                                        precise float _22161 = _22159 - _22160;
                                        uint _22162 = _22140 * 116u;
                                        uint _22163 = _22162 + 12u;
                                        uint _22164 = _22163 + _22157;
                                        uint _22173 = _22162 + 24u;
                                        uint _22174 = _22173 + _22157;
                                        uint _22182 = asuint(asfloat(heap_ByteAddressBuffer(_22148).Load<uint>((min(((_22174 < _22157) ? _22173 : _22174), 2147483584u) >> 2u) * 4 + 0)));
                                        uint _22183 = asuint(asfloat(heap_ByteAddressBuffer(_22148).Load<uint>((min(((_22164 < _22157) ? _22163 : _22164), 2147483584u) >> 2u) * 4 + 0))) << 5u;
                                        bool _22184 = int(0u) > int(_22182);
                                        uint _22333;
                                        uint _22334;
                                        uint _22335;
                                        uint _22336;
                                        uint _22337;
                                        if (_22184)
                                        {
                                            uint _22186 = min((_22183 >> 5u), TITLE_LIMIT);
                                            uint _22187 = min(_22186, NULL_SLOT);
                                            uint _22191 = min((min(_22186, 2097151u) << 2u), 2147483584u);
                                            uint _22198 = min(asuint(asfloat(view_shifts.Load<uint>((_22191 >> 2u) * 4 + 0))), 2147483584u) >> 2u;
                                            float2 _22205 = asfloat(uint2(heap_ByteAddressBuffer(NonUniformResourceIndex(_22187)).Load<uint>(_22198 * 4 + 0), heap_ByteAddressBuffer(NonUniformResourceIndex(_22187)).Load<uint>((_22198 + 1u) * 4 + 0)));
                                            uint _22212 = ((asuint(_22205.x) << 4u) & 2097136u) | 12u;
                                            uint _22214 = (_22141 << 2u) + _22212;
                                            uint _22219 = asuint(asfloat(view_shifts.Load<uint>((_22191 >> 2u) * 4 + 0)));
                                            uint _22220 = _22214 + _22219;
                                            uint _22228 = asuint(asfloat(heap_ByteAddressBuffer(NonUniformResourceIndex(_22187)).Load<uint>((min(((_22220 < _22219) ? _22214 : _22220), 2147483584u) >> 2u) * 4 + 0)));
                                            uint _22235 = asuint(asfloat(view_shifts.Load<uint>((_22191 >> 2u) * 4 + 0)));
                                            uint _22236 = 12u + (32752u & (_22228 >> 17u));
                                            uint _22237 = _22236 + _22235;
                                            uint _22241 = min(((_22237 < _22235) ? _22236 : _22237), 2147483584u) >> 2u;
                                            float2 _22248 = asfloat(uint2(heap_ByteAddressBuffer(NonUniformResourceIndex(_22187)).Load<uint>(_22241 * 4 + 0), heap_ByteAddressBuffer(NonUniformResourceIndex(_22187)).Load<uint>((_22241 + 1u) * 4 + 0)));
                                            uint _22261 = (_22212 + (asuint(_22205.y) << 2u)) + ((((asuint(_22248.x) << 2u) & 65536u) | (65535u & asuint(_22248.y))) << 1u);
                                            uint _22263 = _22261 + (254u & (_22228 << 1u));
                                            uint _22264 = 2147483644u & _22263;
                                            uint _22269 = asuint(asfloat(view_shifts.Load<uint>((_22191 >> 2u) * 4 + 0)));
                                            uint _22270 = _22264 + _22269;
                                            uint _22278 = asuint(asfloat(heap_ByteAddressBuffer(NonUniformResourceIndex(_22187)).Load<uint>((min(((_22270 < _22269) ? _22264 : _22270), 2147483584u) >> 2u) * 4 + 0)));
                                            uint _22285 = _22261 + (254u & (_22228 >> 6u));
                                            uint _22288 = 2147483644u & _22285;
                                            uint _22293 = asuint(asfloat(view_shifts.Load<uint>((_22191 >> 2u) * 4 + 0)));
                                            uint _22294 = _22288 + _22293;
                                            uint _22302 = asuint(asfloat(heap_ByteAddressBuffer(NonUniformResourceIndex(_22187)).Load<uint>((min(((_22294 < _22293) ? _22288 : _22294), 2147483584u) >> 2u) * 4 + 0)));
                                            uint _22309 = _22261 + (254u & (_22228 >> 13u));
                                            uint _22311 = 2147483644u & _22309;
                                            uint _22317 = asuint(asfloat(view_shifts.Load<uint>((_22191 >> 2u) * 4 + 0)));
                                            uint _22318 = _22311 + _22317;
                                            uint _22326 = asuint(asfloat(heap_ByteAddressBuffer(NonUniformResourceIndex(_22187)).Load<uint>((min(((_22318 < _22317) ? _22311 : _22318), 2147483584u) >> 2u) * 4 + 0)));
                                            uint _22328 = _22326 >> 16u;
                                            uint _22330 = 1u & (_22309 >> 1u);
                                            _22333 = _22330;
                                            _22334 = (1u == (1u & (_22263 >> 1u))) ? (_22278 >> 16u) : (65535u & _22278);
                                            _22335 = _22328;
                                            _22336 = (1u == _22330) ? _22328 : (65535u & _22326);
                                            _22337 = (1u == (1u & (_22285 >> 1u))) ? (_22302 >> 16u) : (65535u & _22302);
                                        }
                                        else
                                        {
                                            _22333 = _22183;
                                            _22334 = _22141;
                                            _22335 = _22182;
                                            _22336 = _22142;
                                            _22337 = _18092;
                                        }
                                        uint _22361;
                                        uint _22362;
                                        uint _22363;
                                        if (_22184)
                                        {
                                            _22361 = _22334;
                                            _22362 = _22336;
                                            _22363 = _22337;
                                        }
                                        else
                                        {
                                            uint _22341 = (2147483647u & _22335) + ((_22334 << 1u) + _22334);
                                            uint _22344 = min(min((_22333 >> 5u), TITLE_LIMIT), NULL_SLOT);
                                            _22361 = asuint(heap_Buffer_float4(NonUniformResourceIndex(_22344)).Load(min(_22341, 134217727u)).x);
                                            _22362 = asuint(heap_Buffer_float4(NonUniformResourceIndex(_22344)).Load(min((2u + _22341), 134217727u)).x);
                                            _22363 = asuint(heap_Buffer_float4(NonUniformResourceIndex(_22344)).Load(min((1u + _22341), 134217727u)).x);
                                        }
                                        uint _22368 = asuint(asfloat(table_lists.Load<uint>((_21956 >> 2u) * 4 + 0)));
                                        uint _22369 = min(_22368, NULL_SLOT);
                                        uint _22378 = asuint(asfloat(view_shifts.Load<uint>((min((min(_22368, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                                        uint _22380 = _22162 + 28u;
                                        uint _22381 = _22380 + _22378;
                                        uint _22385 = min(((_22381 < _22378) ? _22380 : _22381), 2147483584u) >> 2u;
                                        float2 _22392 = asfloat(uint2(heap_ByteAddressBuffer(_22369).Load<uint>(_22385 * 4 + 0), heap_ByteAddressBuffer(_22369).Load<uint>((_22385 + 1u) * 4 + 0)));
                                        uint _22394 = asuint(_22392.x);
                                        uint _22396 = asuint(_22392.y);
                                        uint _22402 = min(min(((_22139 << 5u) >> 5u), TITLE_LIMIT), NULL_SLOT);
                                        uint _22408 = asuint(heap_Buffer_float4(NonUniformResourceIndex(_22402)).Load(min((1u + ((_22361 + _22394) * _22396)), 134217727u)).x);
                                        uint _22411 = _22408 >> 9u;
                                        uint _22412 = _22408 >> 18u;
                                        float _22424 = exp2(float(int((_22408 >> 27u) - 24u)));
                                        precise float _22431 = _22424 * float(510u & _22408);
                                        precise float _22432 = _22424 * float(510u & _22411);
                                        precise float _22434 = _22424 * float(510u & _22412);
                                        precise float _22436 = _22431 * asfloat((1u == (1u & _22408)) ? 3212836864u : 1065353216u);
                                        precise float _22438 = asfloat((1u == (1u & _22411)) ? 3212836864u : 1065353216u) * _22432;
                                        precise float _22440 = asfloat((1u == (1u & _22412)) ? 3212836864u : 1065353216u) * _22434;
                                        precise float _22441 = _22161 * _22436;
                                        precise float _22442 = _22441 + 0.0f;
                                        precise float _22443 = _22161 * _22438;
                                        precise float _22444 = _22443 + 0.0f;
                                        precise float _22446 = _22161 * _22440;
                                        precise float _22447 = _22446 + 0.0f;
                                        uint _22451 = asuint(heap_Buffer_float4(NonUniformResourceIndex(_22402)).Load(min((1u + ((_22363 + _22394) * _22396)), 134217727u)).x);
                                        uint _22454 = _22451 >> 18u;
                                        uint _22455 = _22451 >> 9u;
                                        float _22467 = exp2(float(int((_22451 >> 27u) - 24u)));
                                        precise float _22474 = _22467 * float(510u & _22451);
                                        precise float _22475 = _22467 * float(510u & _22455);
                                        precise float _22477 = _22467 * float(510u & _22454);
                                        precise float _22479 = _22474 * asfloat((1u == (1u & _22451)) ? 3212836864u : 1065353216u);
                                        precise float _22481 = asfloat((1u == (1u & _22455)) ? 3212836864u : 1065353216u) * _22475;
                                        precise float _22483 = asfloat((1u == (1u & _22454)) ? 3212836864u : 1065353216u) * _22477;
                                        precise float _22485 = _22158 * _22479;
                                        precise float _22486 = _22485 + _22442;
                                        precise float _22487 = _22158 * _22481;
                                        precise float _22488 = _22487 + _22444;
                                        precise float _22489 = _22158 * _22483;
                                        precise float _22490 = _22489 + _22447;
                                        uint _22494 = asuint(heap_Buffer_float4(NonUniformResourceIndex(_22402)).Load(min((1u + ((_22362 + _22394) * _22396)), 134217727u)).x);
                                        uint _22496 = _22494 >> 9u;
                                        uint _22498 = _22494 >> 18u;
                                        float _22510 = exp2(float(int((_22494 >> 27u) - 24u)));
                                        precise float _22515 = _22510 * float(510u & _22496);
                                        precise float _22516 = _22510 * float(510u & _22494);
                                        precise float _22517 = _22510 * float(510u & _22498);
                                        precise float _22520 = asfloat((1u == (1u & _22496)) ? 3212836864u : 1065353216u) * _22515;
                                        precise float _22522 = _22516 * asfloat((1u == (1u & _22494)) ? 3212836864u : 1065353216u);
                                        precise float _22524 = asfloat((1u == (1u & _22498)) ? 3212836864u : 1065353216u) * _22517;
                                        precise float _22525 = _22160 * _22520;
                                        precise float _22526 = _22525 + _22488;
                                        precise float _22527 = _22160 * _22522;
                                        precise float _22528 = _22527 + _22486;
                                        precise float _22529 = _22160 * _22524;
                                        precise float _22530 = _22529 + _22490;
                                        precise float _22531 = 20.0f * _22526;
                                        precise float _22532 = 20.0f * _22528;
                                        precise float _22533 = 20.0f * _22530;
                                        precise float _22534 = _22531 * _22531;
                                        precise float _22535 = _22532 * _22532;
                                        precise float _22536 = _22535 + _22534;
                                        precise float _22537 = _22533 * _22533;
                                        precise float _22538 = _22537 + _22536;
                                        _31546 = asuint(clamp(sqrt(_22538), 0.0f, 1.0f));
                                    }
                                    _31547 = _31546;
                                }
                                else
                                {
                                    _31547 = 1065353216u;
                                }
                                _22542 = _31547;
                            }
                            else
                            {
                                _22542 = 0u;
                            }
                            bool _22544 = 3u == (23u & asuint(asfloat(heap_ByteAddressBuffer(_21962).Load<uint>((min(((_21998 < _21971) ? _21987 : _21998), 2147483584u) >> 2u) * 4 + 0))));
                            _31534 = _21664;
                            _31536 = _21665;
                            _31538 = _21946;
                            _31540 = 0u;
                            _31542 = uint(_22544);
                            _31544 = _22544 ? 0u : _22542;
                        }
                        else
                        {
                            _31534 = _21664;
                            _31536 = _21665;
                            _31538 = _21946;
                            _31540 = 1065353216u;
                            _31542 = 0u;
                            _31544 = 0u;
                        }
                        _31535 = _31534;
                        _31537 = _31536;
                        _31539 = _31538;
                        _31541 = _31540;
                        _31543 = _31542;
                        _31545 = _31544;
                        _32273 = true;
                    }
                    else
                    {
                        _31535 = _914;
                        _31537 = _914;
                        _31539 = _914;
                        _31541 = _914;
                        _31543 = _914;
                        _31545 = _914;
                        _32273 = false;
                    }
                    _22550 = _31535;
                    _22551 = _31537;
                    _22552 = _31539;
                    _22553 = _31541;
                    _22554 = _31543;
                    _22555 = _31545;
                    _32252 = _32251;
                    _31203 = _32273;
                }
                else
                {
                    _22550 = 0u;
                    _22551 = 0u;
                    _22552 = 0u;
                    _22553 = 0u;
                    _22554 = 0u;
                    _22555 = 0u;
                    _32252 = _32248;
                    _31203 = true;
                }
                bool _32258;
                if (_31203)
                {
                    float _22556 = asfloat(_17738);
                    precise float _22557 = 0.15915493667125701904296875f * _22556;
                    bool _22558 = 0u != _22554;
                    precise float _22560 = (-0.0f) - trunc(_22557);
                    precise float _22561 = _22556 * 0.15915493667125701904296875f;
                    precise float _22562 = _22561 + _22560;
                    uint4 _22563 = WaveActiveBallot(_22558);
                    uint _22567 = uint(countbits(_22563.x) != 0u);
                    bool _22568 = _22567 != 0u;
                    precise float _22570 = _22562 - round(_22562);
                    float _22572 = (_22562 == 0.0f) ? _22562 : _22570;
                    precise float _22573 = _22572 * 6.283185482025146484375f;
                    float _22575 = abs(_22572);
                    precise float _22582 = 1.0f / ((_22575 == 0.25f) ? 0.0f : cos(_22573));
                    precise float _22583 = ((_22575 == 0.5f) ? 0.0f : sin(_22573)) * _22582;
                    float _22584 = asfloat(_22552);
                    precise float _22585 = _22584 * _22583;
                    uint _22586 = asuint(_22585);
                    uint _22623;
                    if (!(asfloat(_22555) > ((((1028443341u | _22586) & 2147483647u) == 0u) ? asfloat(1028443341u & _22586) : max(0.0500000007450580596923828125f, _22585))))
                    {
                        uint _22601 = asuint(asfloat(table_lists.Load<uint>((_15262 >> 2u) * 4 + 0)));
                        bool _22603 = (_22601 >> 31u) != 0u;
                        uint _22607 = min((_22603 ? HEAP_VIEW_SLOT : _22601), NULL_SLOT);
                        bool _22619 = asuint(asfloat(uint2(_914, heap_ByteAddressBuffer(_22607).Load<uint>(((min(((_22603 ? (_22601 << 4u) : 0u) + 208u), 2147483584u) >> 2u) + 1u) * 4 + 0))).y) != 0u;
                        _22623 = ((_22567 == 0u) ? ((0u != _15641) || _22619) : _22619) ? 4294967295u : 0u;
                    }
                    else
                    {
                        _22623 = 4294967295u;
                    }
                    uint4 _22624 = WaveActiveBallot(true);
                    bool _22627 = 4294967295u == _22623;
                    uint _22628 = WaveReadLaneAt(_22553, firstbitlow(_22624.x));
                    uint _22629 = uint(_22627);
                    float _22631 = asfloat(_22553);
                    uint4 _22634 = WaveActiveBallot(!(asfloat(_22628) == _22631));
                    bool _22639 = ((countbits(_22634.x) != 0u) ? 0u : 1u) == 0u;
                    bool _22640 = !_22639;
                    uint _29702;
                    bool _31221;
                    bool _32257;
                    if (_200 ? (_22568 || _22640) : (_22568 || (_22627 ? _22640 : true)))
                    {
                        _29702 = _22629;
                        _32257 = _32252;
                        _31221 = true;
                    }
                    else
                    {
                        float4 _22653 = heap_Texture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((_15645 >> 2u) * 4 + 0))), NULL_SLOT)).Load(int3(uint2(_99, _143), 0u));
                        uint _22662 = asuint(asfloat(table_lists.Load<uint>((_107 >> 2u) * 4 + 0)));
                        uint _22663 = min(_22662, NULL_SLOT);
                        uint _22672 = asuint(asfloat(view_shifts.Load<uint>((min((min(_22662, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                        uint _22685 = asuint(asfloat(table_lists.Load<uint>((_15681 >> 2u) * 4 + 0)));
                        uint _22686 = min(_22685, NULL_SLOT);
                        uint _22695 = asuint(asfloat(view_shifts.Load<uint>((min((min(_22685, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                        uint _22712 = 40u + _22672;
                        float _22719 = asfloat(heap_ByteAddressBuffer(_22663).Load<uint>((min(((_22712 < _22672) ? 40u : _22712), 2147483584u) >> 2u) * 4 + 0));
                        uint _22720 = 44u + _22672;
                        float _22727 = asfloat(heap_ByteAddressBuffer(_22663).Load<uint>((min(((_22720 < _22672) ? 44u : _22720), 2147483584u) >> 2u) * 4 + 0));
                        uint _22728 = 48u + _22672;
                        float _22735 = asfloat(heap_ByteAddressBuffer(_22663).Load<uint>((min(((_22728 < _22672) ? 48u : _22728), 2147483584u) >> 2u) * 4 + 0));
                        uint _22739 = 68u + _22672;
                        float _22746 = asfloat(heap_ByteAddressBuffer(_22663).Load<uint>((min(((_22739 < _22672) ? 68u : _22739), 2147483584u) >> 2u) * 4 + 0));
                        uint _22747 = 72u + _22672;
                        uint _22755 = 76u + _22672;
                        float _22762 = asfloat(heap_ByteAddressBuffer(_22663).Load<uint>((min(((_22755 < _22672) ? 76u : _22755), 2147483584u) >> 2u) * 4 + 0));
                        uint _22763 = 80u + _22672;
                        float _22770 = asfloat(heap_ByteAddressBuffer(_22663).Load<uint>((min(((_22763 < _22672) ? 80u : _22763), 2147483584u) >> 2u) * 4 + 0));
                        uint _22774 = asuint(heap_Texture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((_269 >> 2u) * 4 + 0))), NULL_SLOT)).Load(int3(uint2(_99, _143), 0u)).y);
                        float4 _22775 = heap_Texture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((_15700 >> 2u) * 4 + 0))), NULL_SLOT)).Load(int3(uint2(_99, _143), 0u));
                        float _22777 = _22775.x;
                        uint _22778 = asuint(_22777);
                        uint _22781 = 8u + _22672;
                        uint _22789 = 12u + _22672;
                        uint _22797 = 16u + _22672;
                        uint _22805 = 20u + _22672;
                        uint _22813 = 24u + _22672;
                        uint _22821 = 28u + _22672;
                        uint _22829 = 32u + _22672;
                        uint _22837 = 36u + _22672;
                        uint _22845 = 308u + _22695;
                        float _22852 = asfloat(heap_ByteAddressBuffer(_22686).Load<uint>((min(((_22845 < _22695) ? 308u : _22845), 2147483584u) >> 2u) * 4 + 0));
                        precise float _22853 = _22770 * _150;
                        precise float _22854 = _22762 * _148;
                        precise float _22855 = asfloat(heap_ByteAddressBuffer(_22663).Load<uint>((min(((_22789 < _22672) ? 12u : _22789), 2147483584u) >> 2u) * 4 + 0)) + 1.0f;
                        precise float _22856 = _22853 * (-2.0f);
                        precise float _22857 = _22856 + 1.0f;
                        precise float _22858 = _22854 * 2.0f;
                        precise float _22859 = _22858 + (-1.0f);
                        precise float _22860 = _22852 * 0.5f;
                        uint _22861 = asuint(_22860);
                        precise float _22862 = 255.0f * _22653.y;
                        precise float _22863 = 255.0f * _22653.z;
                        precise float _22864 = 255.0f * _22653.w;
                        uint _22868 = (uint(_22863) << 8u) | uint(_22862);
                        precise float _22876 = _22855 - heap_Texture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((_215 >> 2u) * 4 + 0))), NULL_SLOT)).Load(int3(uint2(_99, _143), 0u)).x;
                        uint _22877 = 7u & _22774;
                        precise float _22879 = 0.00024420025874860584735870361328125f * float(4095u & _22868);
                        precise float _22881 = 0.00024420025874860584735870361328125f * float((((uint(_22864) << 16u) | _22868) >> 12u) & 4095u);
                        precise float _22882 = _22879 * 2.0f;
                        precise float _22883 = _22882 + (-1.0f);
                        precise float _22884 = _22881 * 2.0f;
                        precise float _22885 = _22884 + (-1.0f);
                        precise float _22887 = 1.0f - abs(_22883);
                        precise float _22888 = 1.0f / _22876;
                        precise float _22892 = _22887 - abs(_22885);
                        precise float _22894 = (-0.0f) - _22892;
                        float _22900 = clamp(((asuint(_22894) & 2147483647u) == 0u) ? _22894 : max(_22894, _22894), 0.0f, 1.0f);
                        precise float _22901 = asfloat(heap_ByteAddressBuffer(_22663).Load<uint>((min(((_22781 < _22672) ? 8u : _22781), 2147483584u) >> 2u) * 4 + 0)) * _22888;
                        precise float _22903 = _22777 * 2.0f;
                        precise float _22904 = _22903 + (-1.0f);
                        bool _22905 = _22639 && (0.0f <= _22885);
                        precise float _22910 = (-0.0f) - _22900;
                        precise float _22914 = abs(_22904) * _22904;
                        precise float _22915 = _22885 + ((_200 ? (_22568 ? false : _22905) : (_22568 ? false : (_22627 && _22905))) ? _22910 : _22900);
                        bool _22917 = _22639 && (0.0f <= _22883);
                        precise float _22923 = asfloat(heap_ByteAddressBuffer(_22663).Load<uint>((min(((_22829 < _22672) ? 32u : _22829), 2147483584u) >> 2u) * 4 + 0)) * _22857;
                        precise float _22924 = _22883 + ((_200 ? (_22568 ? false : _22917) : (_22568 ? false : (_22627 && _22917))) ? _22910 : _22900);
                        precise float _22925 = _22915 * _22915;
                        precise float _22927 = asfloat(heap_ByteAddressBuffer(_22663).Load<uint>((min(((_22821 < _22672) ? 28u : _22821), 2147483584u) >> 2u) * 4 + 0)) * _22859;
                        precise float _22928 = _22927 + _22923;
                        precise float _22930 = _22924 * _22924;
                        precise float _22931 = _22930 + _22925;
                        bool _22932 = 1u == (3u & _22774);
                        precise float _22933 = asfloat(heap_ByteAddressBuffer(_22663).Load<uint>((min(((_22805 < _22672) ? 20u : _22805), 2147483584u) >> 2u) * 4 + 0)) * _22857;
                        precise float _22934 = _22727 * _22857;
                        precise float _22935 = asfloat(heap_ByteAddressBuffer(_22663).Load<uint>((min(((_22837 < _22672) ? 36u : _22837), 2147483584u) >> 2u) * 4 + 0)) + _22928;
                        precise float _22936 = _22892 * _22892;
                        precise float _22937 = _22936 + _22931;
                        precise float _22938 = asfloat(heap_ByteAddressBuffer(_22663).Load<uint>((min(((_22797 < _22672) ? 16u : _22797), 2147483584u) >> 2u) * 4 + 0)) * _22859;
                        precise float _22939 = _22938 + _22933;
                        precise float _22940 = _22719 * _22859;
                        precise float _22941 = _22940 + _22934;
                        float _22942 = rsqrt(_22937);
                        bool _22945 = _22639 && ((2u == _22877) || ((1u == (1u & (_22774 >> 6u))) || _22932));
                        precise float _22950 = (-0.0f) - _22901;
                        float _22951 = (_200 ? (_22568 ? false : _22945) : (_22568 ? false : (_22627 && _22945))) ? _22950 : _22901;
                        precise float _22953 = asfloat(heap_ByteAddressBuffer(_22663).Load<uint>((min(((_22813 < _22672) ? 24u : _22813), 2147483584u) >> 2u) * 4 + 0)) + _22939;
                        precise float _22955 = _22735 + _22941;
                        precise float _22956 = 5.75904178619384765625f * _22860;
                        float _22957 = abs(_22951);
                        precise float _22958 = _22957 * _15280;
                        precise float _22960 = _22957 * _22955;
                        precise float _22961 = _22960 + 0.0f;
                        precise float _22962 = _22914 * _22956;
                        uint _22963 = asuint(_22962);
                        precise float _22964 = _22957 * _22935;
                        precise float _22965 = _22964 + 0.0f;
                        precise float _22966 = _22957 * _22953;
                        precise float _22967 = _22966 + 0.0f;
                        precise float _22968 = _22958 + _22958;
                        precise float _22970 = _22892 * _22942;
                        uint _22971 = asuint(_22970);
                        precise float _22972 = _22915 * _22942;
                        uint _22973 = asuint(_22972);
                        precise float _22974 = _22924 * _22942;
                        uint _22975 = asuint(_22974);
                        bool _22976 = !(0.0f > _22951);
                        bool _22978 = _200 ? _22976 : (_22627 && _22976);
                        precise float _22979 = _22972 * _22935;
                        precise float _22982 = _22852 * (-0.5f);
                        uint _22984 = _22978 ? asuint(_22982) : asuint(_22915);
                        precise float _22985 = (-0.0f) - _22953;
                        precise float _22987 = (-0.0f) - asfloat(_22978 ? asuint(_22979) : 0u);
                        precise float _22988 = _22974 * _22985;
                        precise float _22989 = _22988 + _22987;
                        precise float _22992 = (-0.0f) - _22970;
                        precise float _22994 = _22955 * _22992;
                        precise float _22995 = _22994 + asfloat(_22978 ? asuint(_22989) : 0u);
                        precise float _22999 = _22962 * asfloat(_22978 ? asuint(_22995) : 0u);
                        uint _23001 = _22978 ? asuint(_22999) : 0u;
                        float _23002 = abs(_22962);
                        uint _23005 = asuint(_23002) | _22861;
                        float _23012 = asfloat(_23001);
                        float _23013 = asfloat(_22984);
                        float _23014 = min(_23012, _23013);
                        precise float _23031 = 0.5f * asfloat(_22978 ? asuint(((_23005 & 2147483647u) == 0u) ? asfloat(_23005) : min(_23002, _22860)) : _22963);
                        precise float _23037 = 1.5f * abs(asfloat(_22978 ? asuint(((((_23001 & 2147483647u) > 2139095040u) || ((_22984 & 2147483647u) > 2139095040u)) || ((_22861 & 2147483647u) > 2139095040u)) ? min(_23014, _22860) : max(_23014, min(max(_23012, _23013), _22860))) : _22861));
                        precise float _23038 = _23037 + asfloat(_22978 ? asuint(_23031) : _22963);
                        uint _23045 = asuint(asfloat(table_lists.Load<uint>((_15983 >> 2u) * 4 + 0)));
                        uint _23046 = min(_23045, NULL_SLOT);
                        uint _23055 = asuint(asfloat(view_shifts.Load<uint>((min((min(_23045, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                        uint _23060 = asuint(asfloat(table_lists.Load<uint>((_15712 >> 2u) * 4 + 0)));
                        bool _23062 = (_23060 >> 31u) != 0u;
                        uint _23065 = _23062 ? (_23060 << 4u) : 0u;
                        uint _23066 = min((_23062 ? HEAP_VIEW_SLOT : _23060), NULL_SLOT);
                        uint _23070 = min((_23065 + 528u), 2147483584u) >> 2u;
                        float4 _23083 = asfloat(uint4(heap_ByteAddressBuffer(_23066).Load<uint>(_23070 * 4 + 0), heap_ByteAddressBuffer(_23066).Load<uint>((_23070 + 1u) * 4 + 0), heap_ByteAddressBuffer(_23066).Load<uint>((_23070 + 2u) * 4 + 0), heap_ByteAddressBuffer(_23066).Load<uint>((_23070 + 3u) * 4 + 0)));
                        uint _23090 = min((_23065 + 544u), 2147483584u) >> 2u;
                        float4 _23103 = asfloat(uint4(heap_ByteAddressBuffer(_23066).Load<uint>(_23090 * 4 + 0), heap_ByteAddressBuffer(_23066).Load<uint>((_23090 + 1u) * 4 + 0), heap_ByteAddressBuffer(_23066).Load<uint>((_23090 + 2u) * 4 + 0), heap_ByteAddressBuffer(_23066).Load<uint>((_23090 + 3u) * 4 + 0)));
                        precise float _23108 = _16055 * _22967;
                        precise float _23109 = _16056 * _22965;
                        precise float _23110 = _23109 + _23108;
                        precise float _23111 = _16057 * _22961;
                        precise float _23112 = _23111 + _23110;
                        precise float _23113 = _16058 + _23112;
                        uint _23114 = 580u + _23055;
                        uint _23122 = 584u + _23055;
                        precise float _23130 = _23083.x * _22967;
                        precise float _23131 = _23103.x * _22967;
                        precise float _23132 = _23083.y * _22965;
                        precise float _23133 = _23132 + _23130;
                        precise float _23134 = _23103.y * _22965;
                        precise float _23135 = _23134 + _23131;
                        precise float _23136 = _23083.z * _22961;
                        precise float _23137 = _23136 + _23133;
                        precise float _23138 = _23103.z * _22961;
                        precise float _23139 = _23138 + _23135;
                        precise float _23140 = _23083.w + _23137;
                        precise float _23141 = _23103.w + _23139;
                        precise float _23142 = _23140 * 2.0f;
                        precise float _23143 = _23142 + (-1.0f);
                        precise float _23145 = _23141 * 2.0f;
                        precise float _23146 = _23145 + (-1.0f);
                        uint _23152 = 2147483647u & asuint(_23143);
                        uint _23153 = 2147483647u & asuint(_23146);
                        bool _23155 = (!(abs(_23143) > 1.0f)) ? (!(!(abs(_23146) > 1.0f))) : true;
                        uint _23193;
                        uint _23194;
                        uint _23195;
                        uint _23196;
                        if (_200 ? _23155 : (_22627 ? _23155 : true))
                        {
                            _23193 = 1065353216u;
                            _23194 = 0u;
                            _23195 = 0u;
                            _23196 = 0u;
                        }
                        else
                        {
                            precise float _23179 = (-0.89999997615814208984375f) + ((((_23152 | _23153) & 2147483647u) == 0u) ? asfloat(_23152 & _23153) : max(asfloat(_23152), asfloat(_23153)));
                            precise float _23180 = 10.0f * _23179;
                            float4 _23185 = heap_Texture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((min((((_204 + 1248u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0))), NULL_SLOT)).SampleLevel(_62, float2(_23140, _23141), 1.0f);
                            _23193 = asuint(clamp(_23180, 0.0f, 1.0f));
                            _23194 = asuint(_23185.x);
                            _23195 = asuint(_23185.y);
                            _23196 = asuint(_23185.z);
                        }
                        precise float _23207 = (-0.0f) - asfloat(_23194);
                        precise float _23208 = _23113 * asfloat(_23195);
                        precise float _23209 = _23208 + _23207;
                        bool _23211 = _22639 && (1u == (1u & (_22774 >> 3u)));
                        uint _23216 = (_200 ? (_22568 ? false : _23211) : (_22568 ? false : (_22627 && _23211))) ? 1065353216u : 0u;
                        float _23220 = ((asuint(_23209) & 2147483647u) == 0u) ? 0.0f : max(0.0f, _23209);
                        uint _23224 = _23196 | asuint(_23220);
                        precise float _23229 = (-1.44269502162933349609375f) * (((_23224 & 2147483647u) == 0u) ? asfloat(_23224) : min(asfloat(_23196), _23220));
                        float4 _23230 = heap_Texture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((_16150 >> 2u) * 4 + 0))), NULL_SLOT)).Load(int3(uint2(_99, _143), 0u));
                        float _23232 = _23230.x;
                        uint _23233 = asuint(_23232);
                        precise float _23235 = asfloat(heap_ByteAddressBuffer(_23046).Load<uint>((min(((_23122 < _23055) ? 584u : _23122), 2147483584u) >> 2u) * 4 + 0)) + exp2(_23229);
                        float _23236 = clamp(_23235, 0.0f, 1.0f);
                        precise float _23237 = asfloat(heap_ByteAddressBuffer(_23046).Load<uint>((min(((_23114 < _23055) ? 580u : _23114), 2147483584u) >> 2u) * 4 + 0)) - _23236;
                        uint _23242 = asuint(asfloat(table_lists.Load<uint>((_15262 >> 2u) * 4 + 0)));
                        bool _23244 = (_23242 >> 31u) != 0u;
                        uint _23248 = min((_23244 ? HEAP_VIEW_SLOT : _23242), NULL_SLOT);
                        uint _23252 = min(((_23244 ? (_23242 << 4u) : 0u) + 176u), 2147483584u) >> 2u;
                        float4 _23260 = asfloat(uint4(_914, _914, heap_ByteAddressBuffer(_23248).Load<uint>((_23252 + 2u) * 4 + 0), heap_ByteAddressBuffer(_23248).Load<uint>((_23252 + 3u) * 4 + 0)));
                        float _23262 = _23260.w;
                        precise float _23264 = asfloat(_23193) * _23237;
                        precise float _23265 = _23264 + _23236;
                        precise float _23266 = _23260.z - _23262;
                        precise float _23267 = _23265 * _23266;
                        precise float _23268 = _23267 + _23262;
                        float _23277 = (((_23216 | _23233) & 2147483647u) == 0u) ? asfloat(_23216 & _23233) : max(asfloat(_23216), _23232);
                        bool _23278 = 0.0f < _23277;
                        bool _23279 = !_23278;
                        uint _23314;
                        if (_200 ? _23279 : (_22627 ? _23279 : true))
                        {
                            _23314 = asuint(_23268);
                        }
                        else
                        {
                            uint _23286 = asuint(asfloat(table_lists.Load<uint>((_15262 >> 2u) * 4 + 0)));
                            bool _23288 = (_23286 >> 31u) != 0u;
                            uint _23292 = min((_23288 ? HEAP_VIEW_SLOT : _23286), NULL_SLOT);
                            uint _23296 = min(((_23288 ? (_23286 << 4u) : 0u) + 192u), 2147483584u) >> 2u;
                            float4 _23304 = asfloat(uint4(_914, _914, heap_ByteAddressBuffer(_23292).Load<uint>((_23296 + 2u) * 4 + 0), heap_ByteAddressBuffer(_23292).Load<uint>((_23296 + 3u) * 4 + 0)));
                            float _23306 = _23304.w;
                            precise float _23307 = _23304.z - _23306;
                            precise float _23308 = _23265 * _23307;
                            precise float _23309 = _23308 + _23306;
                            precise float _23310 = _23309 - _23268;
                            precise float _23311 = _23277 * _23310;
                            precise float _23312 = _23311 + _23268;
                            _23314 = asuint(_23312);
                        }
                        float _23323 = asfloat(_23314);
                        precise float _23324 = (-0.0f) - _23323;
                        precise float _23325 = _23324 * _23323;
                        precise float _23326 = _23325 + 1.0f;
                        float _23327 = sqrt(_23326);
                        uint _23333 = asuint(heap_Buffer_float4(min(asuint(asfloat(table_lists.Load<uint>((_16301 >> 2u) * 4 + 0))), NULL_SLOT)).Load(min(((_16274 | _16269) | _16312), 134217727u)).x);
                        precise float _23342 = 0.5f + float(_23333 & 255u);
                        precise float _23343 = 0.5f + float((_23333 >> 8u) & 255u);
                        precise float _23344 = 0.5f + float((_23333 >> 16u) & 255u);
                        precise float _23345 = 0.00390625f * _23342;
                        precise float _23346 = 0.00390625f * _23343;
                        uint _23347 = asuint(_23346);
                        precise float _23348 = 0.00390625f * _23344;
                        precise float _23349 = _23345 * 2.0f;
                        precise float _23350 = _23349 + (-1.0f);
                        uint _23351 = asuint(_23350);
                        precise float _23352 = _23346 * 2.0f;
                        precise float _23353 = _23352 + (-1.0f);
                        bool _23357 = abs(_23350) > abs(_23353);
                        bool _23359 = _200 ? _23357 : (_22627 && _23357);
                        precise float _23360 = 1.0f / _23350;
                        precise float _23364 = _23353 * asfloat(_23359 ? asuint(_23360) : _23347);
                        uint _23366 = _23359 ? asuint(_23364) : asuint(_23353);
                        float _23367 = asfloat(_23366);
                        precise float _23368 = 0.785398185253143310546875f * _23367;
                        uint _23370 = _23359 ? asuint(_23368) : _23347;
                        bool _23371 = !_23357;
                        bool _23373 = _200 ? _23371 : (_22627 && _23371);
                        precise float _23374 = 1.0f / _23367;
                        precise float _23378 = _23350 * asfloat(_23373 ? asuint(_23374) : _23370);
                        precise float _23382 = asfloat(_23373 ? asuint(_23378) : _23351) * (-0.785398185253143310546875f);
                        precise float _23383 = _23382 + 1.57079637050628662109375f;
                        float _23411 = asfloat(_23373 ? asuint(_23383) : _23370);
                        precise float _23412 = 0.15915493667125701904296875f * _23411;
                        precise float _23413 = 255.0f * _22775.w;
                        precise float _23414 = 255.0f * _22775.z;
                        precise float _23418 = (-0.0f) - trunc(_23412);
                        precise float _23419 = _23411 * 0.15915493667125701904296875f;
                        precise float _23420 = _23419 + _23418;
                        precise float _23422 = _23420 - round(_23420);
                        float _23424 = (_23420 == 0.0f) ? _23420 : _23422;
                        precise float _23425 = _23424 * 6.283185482025146484375f;
                        float _23427 = abs(_23424);
                        float4 _23437 = heap_Texture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((_16395 >> 2u) * 4 + 0))), NULL_SLOT)).Load(int3(uint2(_99, _143), 0u));
                        float _23443 = _23437.w;
                        uint _23444 = asuint(_23443);
                        uint _23452 = asuint(asfloat(table_lists.Load<uint>((_16444 >> 2u) * 4 + 0)));
                        bool _23454 = (_23452 >> 31u) != 0u;
                        uint _23457 = _23454 ? (_23452 << 4u) : 0u;
                        uint _23458 = min((_23454 ? HEAP_VIEW_SLOT : _23452), NULL_SLOT);
                        uint _23462 = min((_23457 + 208u), 2147483584u) >> 2u;
                        float3 _23472 = asfloat(uint3(heap_ByteAddressBuffer(_23458).Load<uint>(_23462 * 4 + 0), heap_ByteAddressBuffer(_23458).Load<uint>((_23462 + 1u) * 4 + 0), heap_ByteAddressBuffer(_23458).Load<uint>((_23462 + 2u) * 4 + 0)));
                        uint _23478 = min((_23457 + 224u), 2147483584u) >> 2u;
                        float3 _23488 = asfloat(uint3(heap_ByteAddressBuffer(_23458).Load<uint>(_23478 * 4 + 0), heap_ByteAddressBuffer(_23458).Load<uint>((_23478 + 1u) * 4 + 0), heap_ByteAddressBuffer(_23458).Load<uint>((_23478 + 2u) * 4 + 0)));
                        float _23492 = asfloat(_23373 ? _23366 : _23351);
                        precise float _23493 = _23492 * ((_23427 == 0.5f) ? 0.0f : sin(_23425));
                        precise float _23494 = _23492 * ((_23427 == 0.25f) ? 0.0f : cos(_23425));
                        precise float _23495 = _23327 * _23493;
                        precise float _23496 = _23327 * _23494;
                        precise float _23497 = _23495 * _23495;
                        precise float _23498 = _23496 * _23496;
                        precise float _23499 = _23498 + _23497;
                        precise float _23500 = _23488.x * _23495;
                        precise float _23501 = 1.0f - _23499;
                        precise float _23502 = _23472.x * _23496;
                        precise float _23503 = _23502 + _23500;
                        float _23504 = sqrt(_23501);
                        precise float _23505 = _23488.y * _23495;
                        precise float _23506 = _23488.z * _23495;
                        precise float _23507 = _23472.y * _23496;
                        precise float _23508 = _23507 + _23505;
                        precise float _23509 = _23472.z * _23496;
                        precise float _23510 = _23509 + _23506;
                        precise float _23511 = _16508 * _23504;
                        precise float _23512 = _23511 + _23503;
                        uint _23513 = asuint(_23512);
                        precise float _23514 = _23504 * _16512;
                        precise float _23515 = _23514 + _23508;
                        uint _23516 = asuint(_23515);
                        precise float _23517 = 255.0f * heap_Texture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((_16371 >> 2u) * 4 + 0))), NULL_SLOT)).Load(int3(uint2(_99, _143), 0u)).w;
                        precise float _23520 = _16519 * _23504;
                        precise float _23521 = _23520 + _23510;
                        uint _23522 = asuint(_23521);
                        uint _23525 = 31u & uint(_23517);
                        bool _23526 = 0u != _23525;
                        bool _23527 = !_23526;
                        uint _23710;
                        if (_200 ? _23527 : (_22627 ? _23527 : true))
                        {
                            _23710 = 0u;
                        }
                        else
                        {
                            bool _23530 = 1u != _23525;
                            bool _23531 = !_23530;
                            uint _31533;
                            if (_200 ? _23531 : (_22627 ? _23531 : true))
                            {
                                _31533 = 1u;
                            }
                            else
                            {
                                bool _23534 = 2u != _23525;
                                bool _23535 = !_23534;
                                uint _31532;
                                if (_200 ? _23535 : (_22627 ? _23535 : true))
                                {
                                    _31532 = 4u;
                                }
                                else
                                {
                                    bool _23538 = 3u != _23525;
                                    bool _23539 = !_23538;
                                    uint _31531;
                                    if (_200 ? _23539 : (_22627 ? _23539 : true))
                                    {
                                        _31531 = 2u;
                                    }
                                    else
                                    {
                                        bool _23542 = 4u != _23525;
                                        bool _23543 = !_23542;
                                        uint _31530;
                                        if (_200 ? _23543 : (_22627 ? _23543 : true))
                                        {
                                            _31530 = 64u;
                                        }
                                        else
                                        {
                                            bool _23546 = 5u != _23525;
                                            bool _23547 = !_23546;
                                            uint _31529;
                                            if (_200 ? _23547 : (_22627 ? _23547 : true))
                                            {
                                                _31529 = 16u;
                                            }
                                            else
                                            {
                                                bool _23550 = 6u != _23525;
                                                bool _23551 = !_23550;
                                                uint _31528;
                                                if (_200 ? _23551 : (_22627 ? _23551 : true))
                                                {
                                                    _31528 = 128u;
                                                }
                                                else
                                                {
                                                    bool _23554 = 7u != _23525;
                                                    bool _23555 = !_23554;
                                                    uint _31527;
                                                    if (_200 ? _23555 : (_22627 ? _23555 : true))
                                                    {
                                                        _31527 = 8u;
                                                    }
                                                    else
                                                    {
                                                        bool _23558 = 8u != _23525;
                                                        bool _23559 = !_23558;
                                                        uint _31526;
                                                        if (_200 ? _23559 : (_22627 ? _23559 : true))
                                                        {
                                                            _31526 = 4096u;
                                                        }
                                                        else
                                                        {
                                                            bool _23562 = 9u != _23525;
                                                            bool _23563 = !_23562;
                                                            uint _31525;
                                                            if (_200 ? _23563 : (_22627 ? _23563 : true))
                                                            {
                                                                _31525 = 512u;
                                                            }
                                                            else
                                                            {
                                                                bool _23566 = 10u != _23525;
                                                                bool _23567 = !_23566;
                                                                uint _31524;
                                                                if (_200 ? _23567 : (_22627 ? _23567 : true))
                                                                {
                                                                    _31524 = 16384u;
                                                                }
                                                                else
                                                                {
                                                                    bool _23570 = 11u != _23525;
                                                                    bool _23571 = !_23570;
                                                                    uint _31523;
                                                                    if (_200 ? _23571 : (_22627 ? _23571 : true))
                                                                    {
                                                                        _31523 = 32768u;
                                                                    }
                                                                    else
                                                                    {
                                                                        bool _23574 = 12u != _23525;
                                                                        bool _23575 = !_23574;
                                                                        uint _31522;
                                                                        if (_200 ? _23575 : (_22627 ? _23575 : true))
                                                                        {
                                                                            _31522 = 98304u;
                                                                        }
                                                                        else
                                                                        {
                                                                            bool _23578 = 28u != _23525;
                                                                            bool _23579 = !_23578;
                                                                            uint _31521;
                                                                            if (_200 ? _23579 : (_22627 ? _23579 : true))
                                                                            {
                                                                                _31521 = 262144u;
                                                                            }
                                                                            else
                                                                            {
                                                                                bool _23582 = 29u != _23525;
                                                                                bool _23583 = !_23582;
                                                                                uint _31520;
                                                                                if (_200 ? _23583 : (_22627 ? _23583 : true))
                                                                                {
                                                                                    _31520 = 8224u;
                                                                                }
                                                                                else
                                                                                {
                                                                                    bool _23586 = 13u != _23525;
                                                                                    bool _23587 = !_23586;
                                                                                    uint _31519;
                                                                                    if (_200 ? _23587 : (_22627 ? _23587 : true))
                                                                                    {
                                                                                        _31519 = 5u;
                                                                                    }
                                                                                    else
                                                                                    {
                                                                                        bool _23590 = 14u != _23525;
                                                                                        bool _23591 = !_23590;
                                                                                        uint _31518;
                                                                                        if (_200 ? _23591 : (_22627 ? _23591 : true))
                                                                                        {
                                                                                            _31518 = 32769u;
                                                                                        }
                                                                                        else
                                                                                        {
                                                                                            bool _23594 = 15u != _23525;
                                                                                            bool _23595 = !_23594;
                                                                                            uint _31517;
                                                                                            if (_200 ? _23595 : (_22627 ? _23595 : true))
                                                                                            {
                                                                                                _31517 = 98305u;
                                                                                            }
                                                                                            else
                                                                                            {
                                                                                                bool _23598 = 16u != _23525;
                                                                                                bool _23599 = !_23598;
                                                                                                uint _31516;
                                                                                                if (_200 ? _23599 : (_22627 ? _23599 : true))
                                                                                                {
                                                                                                    _31516 = 3u;
                                                                                                }
                                                                                                else
                                                                                                {
                                                                                                    bool _23602 = 17u != _23525;
                                                                                                    bool _23603 = !_23602;
                                                                                                    uint _31515;
                                                                                                    if (_200 ? _23603 : (_22627 ? _23603 : true))
                                                                                                    {
                                                                                                        _31515 = 4097u;
                                                                                                    }
                                                                                                    else
                                                                                                    {
                                                                                                        bool _23606 = 18u != _23525;
                                                                                                        bool _23607 = !_23606;
                                                                                                        uint _31514;
                                                                                                        if (_200 ? _23607 : (_22627 ? _23607 : true))
                                                                                                        {
                                                                                                            _31514 = 12u;
                                                                                                        }
                                                                                                        else
                                                                                                        {
                                                                                                            bool _23610 = 19u != _23525;
                                                                                                            bool _23611 = !_23610;
                                                                                                            uint _31513;
                                                                                                            if (_200 ? _23611 : (_22627 ? _23611 : true))
                                                                                                            {
                                                                                                                _31513 = 44u;
                                                                                                            }
                                                                                                            else
                                                                                                            {
                                                                                                                bool _23614 = 20u != _23525;
                                                                                                                bool _23615 = !_23614;
                                                                                                                uint _31512;
                                                                                                                if (_200 ? _23615 : (_22627 ? _23615 : true))
                                                                                                                {
                                                                                                                    _31512 = 10u;
                                                                                                                }
                                                                                                                else
                                                                                                                {
                                                                                                                    bool _23618 = 21u != _23525;
                                                                                                                    bool _23619 = !_23618;
                                                                                                                    uint _31511;
                                                                                                                    if (_200 ? _23619 : (_22627 ? _23619 : true))
                                                                                                                    {
                                                                                                                        _31511 = 1058u;
                                                                                                                    }
                                                                                                                    else
                                                                                                                    {
                                                                                                                        bool _23622 = 22u != _23525;
                                                                                                                        bool _23623 = !_23622;
                                                                                                                        uint _31510;
                                                                                                                        if (_200 ? _23623 : (_22627 ? _23623 : true))
                                                                                                                        {
                                                                                                                            _31510 = 1570u;
                                                                                                                        }
                                                                                                                        else
                                                                                                                        {
                                                                                                                            bool _23626 = 23u != _23525;
                                                                                                                            bool _23627 = !_23626;
                                                                                                                            uint _31509;
                                                                                                                            if (_200 ? _23627 : (_22627 ? _23627 : true))
                                                                                                                            {
                                                                                                                                _31509 = 576u;
                                                                                                                            }
                                                                                                                            else
                                                                                                                            {
                                                                                                                                bool _23630 = 24u != _23525;
                                                                                                                                uint _23633 = (_200 ? _23630 : (_22627 && _23630)) ? 33280u : 32832u;
                                                                                                                                bool _23634 = 25u != _23525;
                                                                                                                                bool _23636 = _23630 && _23634;
                                                                                                                                bool _23638 = _200 ? _23636 : (_22627 && _23636);
                                                                                                                                bool _23667 = _22639 && (_23526 && (_23530 && (_23534 && (_23538 && (_23542 && (_23546 && (_23550 && (_23554 && (_23558 && (_23562 && (_23566 && (_23570 && (_23574 && (_23578 && (_23582 && (_23586 && (_23590 && (_23594 && (_23598 && (_23602 && (_23606 && (_23610 && (_23614 && (_23618 && (_23622 && (_23626 && (_23630 && (_23634 && (27u == _23525)))))))))))))))))))))))))))));
                                                                                                                                bool _23703 = _22639 && (_23526 && (_23530 && (_23534 && (_23538 && (_23542 && (_23546 && (_23550 && (_23554 && (_23558 && (_23562 && (_23566 && (_23570 && (_23574 && (_23578 && (_23582 && (_23586 && (_23590 && (_23594 && (_23598 && (_23602 && (_23606 && (_23610 && (_23614 && (_23618 && (_23622 && (_23626 && (_23630 && (_23634 && (26u != _23525)))))))))))))))))))))))))))));
                                                                                                                                _31509 = _23638 ? ((_200 ? (_22568 ? false : _23703) : (_22568 ? false : (_22627 && _23703))) ? (_23638 ? ((_200 ? (_22568 ? false : _23667) : (_22568 ? false : (_22627 && _23667))) ? 135184u : 0u) : _23633) : 135168u) : _23633;
                                                                                                                            }
                                                                                                                            _31510 = _31509;
                                                                                                                        }
                                                                                                                        _31511 = _31510;
                                                                                                                    }
                                                                                                                    _31512 = _31511;
                                                                                                                }
                                                                                                                _31513 = _31512;
                                                                                                            }
                                                                                                            _31514 = _31513;
                                                                                                        }
                                                                                                        _31515 = _31514;
                                                                                                    }
                                                                                                    _31516 = _31515;
                                                                                                }
                                                                                                _31517 = _31516;
                                                                                            }
                                                                                            _31518 = _31517;
                                                                                        }
                                                                                        _31519 = _31518;
                                                                                    }
                                                                                    _31520 = _31519;
                                                                                }
                                                                                _31521 = _31520;
                                                                            }
                                                                            _31522 = _31521;
                                                                        }
                                                                        _31523 = _31522;
                                                                    }
                                                                    _31524 = _31523;
                                                                }
                                                                _31525 = _31524;
                                                            }
                                                            _31526 = _31525;
                                                        }
                                                        _31527 = _31526;
                                                    }
                                                    _31528 = _31527;
                                                }
                                                _31529 = _31528;
                                            }
                                            _31530 = _31529;
                                        }
                                        _31531 = _31530;
                                    }
                                    _31532 = _31531;
                                }
                                _31533 = _31532;
                            }
                            _23710 = _31533;
                        }
                        precise float _23711 = _22746 + (-1.0f);
                        precise float _23712 = asfloat(heap_ByteAddressBuffer(_22663).Load<uint>((min(((_22747 < _22672) ? 72u : _22747), 2147483584u) >> 2u) * 4 + 0)) + (-1.0f);
                        uint _23718 = min(asuint(asfloat(table_lists.Load<uint>((_16383 >> 2u) * 4 + 0))), NULL_SLOT);
                        uint _23730 = uint(int(_23712));
                        uint _23731 = uint(int(_23711));
                        precise float _23733 = _22855 - asfloat(2147483647u & asuint(heap_Texture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((_16383 >> 2u) * 4 + 0))), NULL_SLOT)).Load(int3(uint2(_99, _143), 0u)).x));
                        bool _23734 = _22639 && (_16582 == _23711);
                        uint _23739 = (_200 ? (_22568 ? false : _23734) : (_22568 ? false : (_22627 && _23734))) ? 4294967295u : 1u;
                        uint _23742 = (int(_16647) < int(_23730)) ? _16647 : _23730;
                        precise float _23745 = _22762 * _16641;
                        uint _23746 = _23739 + _99;
                        bool _23747 = _22639 && (_16583 == _23712);
                        uint _23752 = (_200 ? (_22568 ? false : _23747) : (_22568 ? false : (_22627 && _23747))) ? 4294967295u : 1u;
                        float _23753 = float(int(_23739));
                        precise float _23754 = _22770 * _16652;
                        precise float _23755 = 1.0f / _23733;
                        uint _23757 = (int(_23746) < int(0u)) ? _23746 : 0u;
                        uint _23759 = (int(_23746) > int(0u)) ? _23746 : 0u;
                        uint _23761 = (int(_23759) < int(_23731)) ? _23759 : _23731;
                        uint _23764 = _23752 + _143;
                        uint _23766 = (int(_16672) < int(_23731)) ? _16672 : _23731;
                        float _23769 = float(int(_23752));
                        precise float _23770 = _23754 * (-2.0f);
                        precise float _23771 = _23770 + 1.0f;
                        precise float _23772 = _23745 * 2.0f;
                        precise float _23773 = _23772 + (-1.0f);
                        uint _23775 = (int(_23764) < int(0u)) ? _23764 : 0u;
                        uint _23777 = (int(_23764) > int(0u)) ? _23764 : 0u;
                        uint _23779 = (int(_23777) < int(_23730)) ? _23777 : _23730;
                        precise float _23785 = _23769 + _23769;
                        precise float _23786 = _23753 + _23753;
                        precise float _23787 = 0.0f * _22770;
                        precise float _23788 = _23787 + _23771;
                        float4 _23792 = heap_Texture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((_16627 >> 2u) * 4 + 0))), NULL_SLOT)).Load(int3(uint2(_99, _143), 0u));
                        uint _23802 = asuint(asfloat(table_lists.Load<uint>((_107 >> 2u) * 4 + 0)));
                        uint _23803 = min(_23802, NULL_SLOT);
                        uint _23812 = asuint(asfloat(view_shifts.Load<uint>((min((min(_23802, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                        uint _23813 = 8u + _23812;
                        float _23820 = asfloat(heap_ByteAddressBuffer(_23803).Load<uint>((min(((_23813 < _23812) ? 8u : _23813), 2147483584u) >> 2u) * 4 + 0));
                        uint _23821 = 16u + _23812;
                        float _23828 = asfloat(heap_ByteAddressBuffer(_23803).Load<uint>((min(((_23821 < _23812) ? 16u : _23821), 2147483584u) >> 2u) * 4 + 0));
                        uint _23829 = 20u + _23812;
                        float _23836 = asfloat(heap_ByteAddressBuffer(_23803).Load<uint>((min(((_23829 < _23812) ? 20u : _23829), 2147483584u) >> 2u) * 4 + 0));
                        uint _23837 = 24u + _23812;
                        float _23844 = asfloat(heap_ByteAddressBuffer(_23803).Load<uint>((min(((_23837 < _23812) ? 24u : _23837), 2147483584u) >> 2u) * 4 + 0));
                        uint _23845 = 28u + _23812;
                        float _23852 = asfloat(heap_ByteAddressBuffer(_23803).Load<uint>((min(((_23845 < _23812) ? 28u : _23845), 2147483584u) >> 2u) * 4 + 0));
                        uint _23853 = 32u + _23812;
                        float _23860 = asfloat(heap_ByteAddressBuffer(_23803).Load<uint>((min(((_23853 < _23812) ? 32u : _23853), 2147483584u) >> 2u) * 4 + 0));
                        uint _23861 = 36u + _23812;
                        float _23868 = asfloat(heap_ByteAddressBuffer(_23803).Load<uint>((min(((_23861 < _23812) ? 36u : _23861), 2147483584u) >> 2u) * 4 + 0));
                        precise float _23869 = (-0.0f) - _23785;
                        precise float _23870 = _22770 * _23869;
                        precise float _23871 = _23870 + _23771;
                        precise float _23872 = _22762 * _23786;
                        precise float _23873 = _23872 + _23773;
                        precise float _23874 = (-0.0f) - _22762;
                        precise float _23875 = 0.0f * _23874;
                        precise float _23876 = _23875 + _23773;
                        precise float _23877 = _23836 * _23871;
                        precise float _23878 = _23860 * _23871;
                        precise float _23879 = _22727 * _23871;
                        precise float _23880 = _23820 * _23755;
                        precise float _23881 = _23860 * _23788;
                        precise float _23882 = _23828 * _23876;
                        precise float _23883 = _23882 + _23877;
                        precise float _23884 = _23852 * _23876;
                        precise float _23885 = _23884 + _23878;
                        precise float _23886 = _22719 * _23876;
                        precise float _23887 = _23886 + _23879;
                        precise float _23888 = _22953 * _23880;
                        precise float _23889 = _23888 + 0.0f;
                        precise float _23890 = _22935 * _23880;
                        precise float _23891 = _23890 + 0.0f;
                        precise float _23892 = _22955 * _23880;
                        precise float _23893 = _23892 + 0.0f;
                        precise float _23894 = _23836 * _23788;
                        precise float _23895 = _22727 * _23788;
                        precise float _23896 = _23852 * _23873;
                        precise float _23897 = _23896 + _23881;
                        precise float _23898 = _22735 + _23887;
                        precise float _23899 = _23828 * _23873;
                        precise float _23900 = _23899 + _23894;
                        precise float _23901 = _22719 * _23873;
                        precise float _23902 = _23901 + _23895;
                        precise float _23903 = _23844 + _23883;
                        precise float _23904 = _23844 + _23900;
                        precise float _23906 = _22855 - abs(heap_Texture2D_float4(_23718).Load(int3(uint2((int(_23757) > int(_23761)) ? _23757 : _23761, (int(_16645) > int(_23742)) ? _16645 : _23742), 0u)).x);
                        precise float _23907 = _23868 + _23897;
                        precise float _23909 = _22855 - abs(heap_Texture2D_float4(_23718).Load(int3(uint2((int(_16670) > int(_23766)) ? _16670 : _23766, (int(_23775) > int(_23779)) ? _23775 : _23779), 0u)).x);
                        precise float _23910 = 255.0f * _23792.x;
                        precise float _23911 = 255.0f * _23792.y;
                        precise float _23912 = 1.0f / _23906;
                        precise float _23913 = 255.0f * _23792.z;
                        precise float _23914 = _22735 + _23902;
                        precise float _23917 = 1.0f / _23909;
                        uint _23920 = (uint(_23911) << 8u) | uint(_23910);
                        precise float _23921 = _23820 * _23912;
                        precise float _23922 = _23868 + _23885;
                        precise float _23925 = _23820 * _23917;
                        precise float _23927 = (-0.0f) - _23893;
                        precise float _23928 = _23921 * _23914;
                        precise float _23929 = _23928 + _23927;
                        precise float _23932 = (-0.0f) - _23889;
                        precise float _23933 = _23925 * _23903;
                        precise float _23934 = _23933 + _23932;
                        precise float _23935 = _23921 * _23904;
                        precise float _23936 = _23935 + _23932;
                        precise float _23938 = (-0.0f) - _23891;
                        precise float _23939 = _23921 * _23907;
                        precise float _23940 = _23939 + _23938;
                        precise float _23941 = _23925 * _23898;
                        precise float _23942 = _23941 + _23927;
                        precise float _23943 = _23929 * _23934;
                        precise float _23944 = _23925 * _23922;
                        precise float _23945 = _23944 + _23938;
                        precise float _23946 = 0.00024420025874860584735870361328125f * float(4095u & _23920);
                        precise float _23947 = _23940 * _23942;
                        precise float _23948 = (-0.0f) - _23943;
                        precise float _23949 = _23936 * _23942;
                        precise float _23950 = _23949 + _23948;
                        precise float _23952 = _23936 * _23945;
                        precise float _23953 = _23946 * 2.0f;
                        precise float _23954 = _23953 + (-1.0f);
                        precise float _23955 = (-0.0f) - _23947;
                        precise float _23956 = _23929 * _23945;
                        precise float _23957 = _23956 + _23955;
                        precise float _23958 = _23950 * _23950;
                        precise float _23959 = 0.00024420025874860584735870361328125f * float((((uint(_23913) << 16u) | _23920) >> 12u) & 4095u);
                        precise float _23960 = (-0.0f) - _23952;
                        precise float _23961 = _23940 * _23934;
                        precise float _23962 = _23961 + _23960;
                        precise float _23964 = _23957 * _23957;
                        precise float _23965 = _23964 + _23958;
                        precise float _23966 = _23959 * 2.0f;
                        precise float _23967 = _23966 + (-1.0f);
                        precise float _23969 = 1.0f - abs(_23954);
                        precise float _23970 = _23962 * _23962;
                        precise float _23971 = _23970 + _23965;
                        precise float _23974 = _23969 - abs(_23967);
                        float _23975 = rsqrt(_23971);
                        precise float _23976 = (-0.0f) - _23974;
                        float _23982 = clamp(((asuint(_23976) & 2147483647u) == 0u) ? _23976 : max(_23976, _23976), 0.0f, 1.0f);
                        bool _23983 = _22639 && (0.0f <= _23967);
                        precise float _23988 = (-0.0f) - _23982;
                        precise float _23991 = _23975 * _23950;
                        precise float _23992 = _23975 * _23957;
                        precise float _23993 = _23967 + ((_200 ? (_22568 ? false : _23983) : (_22568 ? false : (_22627 && _23983))) ? _23988 : _23982);
                        bool _23994 = _22639 && (_23739 != _23752);
                        precise float _24001 = _23975 * _23962;
                        float _24002 = asfloat((_200 ? (_22568 ? false : _23994) : (_22568 ? false : (_22627 && _23994))) ? 3212836864u : 1065353216u);
                        precise float _24003 = _24002 * _23991;
                        bool _24004 = _22639 && (0.0f <= _23954);
                        precise float _24010 = _24002 * _23992;
                        precise float _24011 = _24002 * _24001;
                        precise float _24012 = _24003 * _24003;
                        precise float _24013 = _23954 + ((_200 ? (_22568 ? false : _24004) : (_22568 ? false : (_22627 && _24004))) ? _23988 : _23982);
                        precise float _24014 = _23993 * _23993;
                        precise float _24015 = _24010 * _24010;
                        precise float _24016 = _24015 + _24012;
                        precise float _24017 = _24013 * _24013;
                        precise float _24018 = _24017 + _24014;
                        precise float _24019 = _24011 * _24011;
                        precise float _24020 = _24019 + _24016;
                        precise float _24021 = _23974 * _23974;
                        precise float _24022 = _24021 + _24018;
                        float _24023 = rsqrt(_24020);
                        precise float _24024 = 1.0f - _23792.w;
                        uint _24025 = asuint(_24024);
                        float _24026 = rsqrt(_24022);
                        precise float _24027 = _24013 * _24026;
                        uint _24028 = asuint(_24027);
                        precise float _24029 = _23993 * _24026;
                        uint _24030 = asuint(_24029);
                        precise float _24031 = _23974 * _24026;
                        uint _24032 = asuint(_24031);
                        precise float _24033 = _24023 * _24010;
                        precise float _24034 = _24023 * _24003;
                        precise float _24035 = _24023 * _24011;
                        bool _24036 = 0u == (128u & _23710);
                        bool _24037 = !_24036;
                        uint _24926;
                        uint _24927;
                        uint _24928;
                        uint _24929;
                        uint _24930;
                        uint _24931;
                        uint _24932;
                        if (_200 ? _24037 : (_22627 ? _24037 : true))
                        {
                            _24926 = _23710;
                            _24927 = _23444;
                            _24928 = 0u;
                            _24929 = _23444;
                            _24930 = _22975;
                            _24931 = _22973;
                            _24932 = _22971;
                        }
                        else
                        {
                            uint _24052 = 9216u & _23710;
                            float4 _24053 = heap_Texture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((min((((_204 + 1856u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0))), NULL_SLOT)).Load(int3(uint2(_99, _143), 0u));
                            float _24055 = _24053.x;
                            uint _24056 = asuint(_24055);
                            float _24058 = _24053.z;
                            float _24060 = _24053.w;
                            uint _24061 = asuint(_24060);
                            bool _24062 = 0u == _24052;
                            bool _24063 = !_24062;
                            uint _24311;
                            uint _24312;
                            uint _24313;
                            uint _24314;
                            uint _24315;
                            if (_200 ? _24063 : (_22627 ? _24063 : true))
                            {
                                _24311 = _23710;
                                _24312 = asuint(_23437.y);
                                _24313 = asuint(_23437.z);
                                _24314 = _22778;
                                _24315 = _24052;
                            }
                            else
                            {
                                uint _24066 = 5u & _23710;
                                bool _24067 = 5u != _24066;
                                bool _24068 = !_24067;
                                uint _31489;
                                uint _31491;
                                uint _31493;
                                uint _31495;
                                uint _31497;
                                if (_200 ? _24068 : (_22627 ? _24068 : true))
                                {
                                    _31489 = _23710;
                                    _31491 = 0u;
                                    _31493 = _24066;
                                    _31495 = _22778;
                                    _31497 = 0u;
                                }
                                else
                                {
                                    uint _24072 = 3u & _23710;
                                    uint _24073 = 4097u & _23710;
                                    bool _24074 = 32769u != (32769u & _23710);
                                    bool _24075 = 3u != _24072;
                                    bool _24076 = 4097u != _24073;
                                    bool _24079 = _24074 ? (_24075 ? (!_24076) : true) : true;
                                    uint _31488;
                                    uint _31490;
                                    uint _31492;
                                    uint _31494;
                                    uint _31496;
                                    if (_200 ? _24079 : (_22627 ? _24079 : true))
                                    {
                                        _31488 = _23710;
                                        _31490 = 0u;
                                        _31492 = _24072;
                                        _31494 = _24073;
                                        _31496 = 0u;
                                    }
                                    else
                                    {
                                        bool _24083 = 12u == (12u & _23710);
                                        bool _24084 = !_24083;
                                        uint _24170;
                                        uint _24171;
                                        if (_200 ? _24084 : (_22627 ? _24084 : true))
                                        {
                                            _24170 = _24072;
                                            _24171 = 0u;
                                        }
                                        else
                                        {
                                            bool _24090 = !(1u == (1u & (_23710 >> 5u)));
                                            uint _24154;
                                            if (_200 ? _24090 : (_22627 ? _24090 : true))
                                            {
                                                _24154 = 0u;
                                            }
                                            else
                                            {
                                                precise float _24093 = 255.0f * _24058;
                                                precise float _24094 = 255.0f * _24060;
                                                bool _24099 = 32767u < ((uint(_24094) << 8u) + uint(_24093));
                                                bool _24100 = !_24099;
                                                uint _24127;
                                                if (_200 ? _24100 : (_22627 ? _24100 : true))
                                                {
                                                    _24127 = 0u;
                                                }
                                                else
                                                {
                                                    uint _24107 = asuint(asfloat(table_lists.Load<uint>((_15681 >> 2u) * 4 + 0)));
                                                    uint _24108 = min(_24107, NULL_SLOT);
                                                    uint _24117 = asuint(asfloat(view_shifts.Load<uint>((min((min(_24107, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                                                    uint _24118 = 1504u + _24117;
                                                    _24127 = asuint(asfloat(heap_ByteAddressBuffer(_24108).Load<uint>((min(((_24118 < _24117) ? 1504u : _24118), 2147483584u) >> 2u) * 4 + 0)));
                                                }
                                                uint _31508;
                                                if (_200 ? _24099 : (_22627 ? _24099 : true))
                                                {
                                                    _31508 = _24127;
                                                }
                                                else
                                                {
                                                    uint _24134 = asuint(asfloat(table_lists.Load<uint>((_15681 >> 2u) * 4 + 0)));
                                                    uint _24135 = min(_24134, NULL_SLOT);
                                                    uint _24144 = asuint(asfloat(view_shifts.Load<uint>((min((min(_24134, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                                                    uint _24145 = 1508u + _24144;
                                                    _31508 = asuint(asfloat(heap_ByteAddressBuffer(_24135).Load<uint>((min(((_24145 < _24144) ? 1508u : _24145), 2147483584u) >> 2u) * 4 + 0)));
                                                }
                                                _24154 = _31508;
                                            }
                                            bool _24164 = _22639 && (_24036 && (_24062 && (_24067 && (_24074 && (_24075 && (_24076 && (_24083 && (0.0f < _23443))))))));
                                            _24170 = (_200 ? (_22568 ? false : _24164) : (_22568 ? false : (_22627 && _24164))) ? (16u | _23710) : _23710;
                                            _24171 = _24154;
                                        }
                                        uint _24302;
                                        uint _24303;
                                        uint _24304;
                                        uint _24305;
                                        if (_200 ? _24083 : (_22627 ? _24083 : true))
                                        {
                                            _24302 = _24170;
                                            _24303 = _24073;
                                            _24304 = _24171;
                                            _24305 = _23444;
                                        }
                                        else
                                        {
                                            uint _24174 = 10u & _23710;
                                            bool _24175 = 10u == _24174;
                                            bool _24177 = _200 ? _24175 : (_22627 && _24175);
                                            uint _24178 = 16u | _23710;
                                            bool _24180 = 0.0f < _23443;
                                            bool _24189 = _22639 && (_24036 && (_24062 && (_24067 && (_24074 && (_24075 && (_24076 && (_24083 ? false : (_24175 && _24180))))))));
                                            uint _31498;
                                            uint _31499;
                                            uint _31501;
                                            if (_200 ? _24175 : (_22627 ? _24175 : true))
                                            {
                                                _31498 = _24177 ? ((_200 ? (_22568 ? false : _24189) : (_22568 ? false : (_22627 && _24189))) ? (_24177 ? _24178 : _24174) : _23710) : _24170;
                                                _31499 = _24073;
                                                _31501 = _23444;
                                            }
                                            else
                                            {
                                                uint _24198 = 32832u & _23710;
                                                bool _24199 = 32832u != _24198;
                                                bool _24200 = !_24199;
                                                uint _24296;
                                                uint _24297;
                                                uint _24298;
                                                if (_200 ? _24200 : (_22627 ? _24200 : true))
                                                {
                                                    _24296 = _23710;
                                                    _24297 = 0u;
                                                    _24298 = _24073;
                                                }
                                                else
                                                {
                                                    uint _24203 = 4096u & _23710;
                                                    bool _24204 = 0u == _24203;
                                                    bool _24205 = !_24204;
                                                    uint _24268;
                                                    uint _24269;
                                                    uint _24270;
                                                    if (_200 ? _24205 : (_22627 ? _24205 : true))
                                                    {
                                                        _24268 = _24203;
                                                        _24269 = _24198;
                                                        _24270 = _24073;
                                                    }
                                                    else
                                                    {
                                                        uint _24208 = 16u & _23710;
                                                        bool _24209 = 0u == _24208;
                                                        bool _24210 = !_24209;
                                                        uint _24241;
                                                        uint _24242;
                                                        uint _24243;
                                                        if (_200 ? _24210 : (_22627 ? _24210 : true))
                                                        {
                                                            _24241 = _24208;
                                                            _24242 = _24198;
                                                            _24243 = _24073;
                                                        }
                                                        else
                                                        {
                                                            uint _24213 = 16897u & _23710;
                                                            bool _24214 = 0u == _24213;
                                                            bool _24217 = _200 ? _24214 : (_22627 && _24214);
                                                            bool _24232 = _22639 && (_24036 && (_24062 && (_24067 && (_24074 && (_24075 && (_24076 && (_24083 ? false : (_24175 ? false : (_24199 && (_24204 && (_24209 && (_24214 && ((0u != _23710) && _24180)))))))))))));
                                                            bool _24236 = _200 ? (_22568 ? false : _24232) : (_22568 ? false : (_22627 && _24232));
                                                            _24241 = _24217 ? (_24236 ? _23444 : 0u) : 0u;
                                                            _24242 = _24217 ? (_24236 ? (_24217 ? _24178 : _23710) : _23710) : _23710;
                                                            _24243 = _24213;
                                                        }
                                                        uint _31505;
                                                        uint _31506;
                                                        uint _31507;
                                                        if (_200 ? _24209 : (_22627 ? _24209 : true))
                                                        {
                                                            _31505 = _24241;
                                                            _31506 = _24242;
                                                            _31507 = _24243;
                                                        }
                                                        else
                                                        {
                                                            bool _24246 = 27u == _23525;
                                                            bool _24248 = _200 ? _24246 : (_22627 && _24246);
                                                            precise float _24249 = 255.0f * _23443;
                                                            precise float _24263 = 0.066666670143604278564453125f * asfloat(_24248 ? asuint(float((_24248 ? (((_24248 ? uint(asfloat(_24248 ? asuint(_24249) : _24241)) : _24241) >> 4u) & 15u) : _24241) & 255u)) : _24241);
                                                            _31505 = _24248 ? asuint(_24263) : _23444;
                                                            _31506 = _23710;
                                                            _31507 = _24243;
                                                        }
                                                        _24268 = _31505;
                                                        _24269 = _31506;
                                                        _24270 = _31507;
                                                    }
                                                    uint _31502;
                                                    uint _31503;
                                                    uint _31504;
                                                    if (_200 ? _24204 : (_22627 ? _24204 : true))
                                                    {
                                                        _31502 = _24269;
                                                        _31503 = _24268;
                                                        _31504 = _24270;
                                                    }
                                                    else
                                                    {
                                                        bool _24274 = 131088u == (131088u & _23710);
                                                        bool _24276 = _200 ? _24274 : (_22627 && _24274);
                                                        precise float _24277 = 255.0f * _23443;
                                                        precise float _24291 = 0.066666670143604278564453125f * asfloat(_24276 ? asuint(float((_24276 ? (((_24276 ? uint(asfloat(_24276 ? asuint(_24277) : 0u)) : 0u) >> 4u) & 15u) : 0u) & 255u)) : 0u);
                                                        _31502 = _23710;
                                                        _31503 = _24276 ? asuint(_24291) : 0u;
                                                        _31504 = _24270;
                                                    }
                                                    _24296 = _31502;
                                                    _24297 = _31503;
                                                    _24298 = _31504;
                                                }
                                                _31498 = _24296;
                                                _31499 = _24298;
                                                _31501 = _24297;
                                            }
                                            _24302 = _31498;
                                            _24303 = _31499;
                                            _24304 = 0u;
                                            _24305 = _31501;
                                        }
                                        _31488 = _24302;
                                        _31490 = _24305;
                                        _31492 = _24302;
                                        _31494 = _24303;
                                        _31496 = _24304;
                                    }
                                    _31489 = _31488;
                                    _31491 = _31490;
                                    _31493 = _31492;
                                    _31495 = _31494;
                                    _31497 = _31496;
                                }
                                _24311 = _31489;
                                _24312 = _31491;
                                _24313 = _31493;
                                _24314 = _31495;
                                _24315 = _31497;
                            }
                            uint _31438;
                            uint _31440;
                            uint _31442;
                            uint _31444;
                            uint _31446;
                            uint _31448;
                            uint _31450;
                            if (_200 ? _24062 : (_22627 ? _24062 : true))
                            {
                                _31438 = _24311;
                                _31440 = _23444;
                                _31442 = _24315;
                                _31444 = _24312;
                                _31446 = _22975;
                                _31448 = _22973;
                                _31450 = _22971;
                            }
                            else
                            {
                                precise float _24330 = _22746 * _147;
                                precise float _24331 = _24330 + _145;
                                uint _24332 = uint(_24331);
                                uint _24340 = (1u << (_24332 & 31u)) & asuint(heap_Buffer_float4(min(asuint(asfloat(table_lists.Load<uint>((min((((_204 + 160u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0))), NULL_SLOT)).Load(min((_24332 >> 5u), 134217727u)).x);
                                uint _24341 = 8192u & _24311;
                                bool _24342 = 0u != _24340;
                                bool _24343 = 0u == _24341;
                                bool _24344 = !_24343;
                                uint _24796;
                                uint _24797;
                                uint _24798;
                                uint _24799;
                                uint _24800;
                                uint _24801;
                                uint _24802;
                                uint _24803;
                                uint _24804;
                                uint _24805;
                                uint _24806;
                                uint _24807;
                                uint _24808;
                                uint _24809;
                                if (_200 ? _24344 : (_22627 ? _24344 : true))
                                {
                                    _24796 = _24341;
                                    _24797 = _24311;
                                    _24798 = _24312;
                                    _24799 = _23444;
                                    _24800 = _24314;
                                    _24801 = _24030;
                                    _24802 = _24032;
                                    _24803 = _24315;
                                    _24804 = _24028;
                                    _24805 = _24056;
                                    _24806 = _24061;
                                    _24807 = _22975;
                                    _24808 = _22973;
                                    _24809 = _22971;
                                }
                                else
                                {
                                    bool _24349 = 1u == (1u & (_24311 >> 10u));
                                    bool _24350 = !_24349;
                                    uint _31462;
                                    uint _31463;
                                    uint _31465;
                                    uint _31466;
                                    uint _31467;
                                    uint _31468;
                                    uint _31469;
                                    uint _31470;
                                    uint _31471;
                                    uint _31472;
                                    uint _31473;
                                    uint _31474;
                                    uint _31475;
                                    if (_200 ? _24350 : (_22627 ? _24350 : true))
                                    {
                                        _31462 = 0u;
                                        _31463 = _24311;
                                        _31465 = 0u;
                                        _31466 = _24314;
                                        _31467 = _24030;
                                        _31468 = _24032;
                                        _31469 = 0u;
                                        _31470 = _24028;
                                        _31471 = _24056;
                                        _31472 = _24061;
                                        _31473 = _22975;
                                        _31474 = _22973;
                                        _31475 = _22971;
                                    }
                                    else
                                    {
                                        uint _24357 = asuint(asfloat(table_lists.Load<uint>((_15681 >> 2u) * 4 + 0)));
                                        uint _24358 = min(_24357, NULL_SLOT);
                                        uint _24367 = asuint(asfloat(view_shifts.Load<uint>((min((min(_24357, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                                        precise float _24368 = 255.0f * _24053.y;
                                        precise float _24369 = 255.0f * _24055;
                                        precise float _24371 = 255.0f * asfloat(_24314);
                                        uint _24372 = uint(_24368);
                                        uint _24378 = ((_24372 << 8u) & 1792u) | uint(_24369);
                                        uint _24382 = 1500u + _24367;
                                        bool _24395 = _22639 && (_24036 && (_24062 ? false : (_24343 && (_24349 && (0u == (8u & _24372))))));
                                        bool _24402 = !(2047u != _24378);
                                        uint _24604;
                                        uint _24605;
                                        uint _24606;
                                        uint _24607;
                                        uint _24608;
                                        uint _24609;
                                        uint _24610;
                                        uint _24611;
                                        uint _24612;
                                        uint _24613;
                                        uint _24614;
                                        uint _24615;
                                        if (_200 ? _24402 : (_22627 ? _24402 : true))
                                        {
                                            _24604 = 0u;
                                            _24605 = 0u;
                                            _24606 = 1065353216u;
                                            _24607 = 1065353216u;
                                            _24608 = 0u;
                                            _24609 = 0u;
                                            _24610 = _22975;
                                            _24611 = _22973;
                                            _24612 = _22971;
                                            _24613 = 0u;
                                            _24614 = 0u;
                                            _24615 = 1065353216u;
                                        }
                                        else
                                        {
                                            uint _24413 = asuint(asfloat(table_lists.Load<uint>((min((((_204 + 480u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                                            uint _24414 = min(_24413, NULL_SLOT);
                                            uint _24423 = asuint(asfloat(view_shifts.Load<uint>((min((min(_24413, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                                            uint _24424 = _24378 * 32u;
                                            uint _24425 = _24424 + _24423;
                                            uint _24429 = min(((_24425 < _24423) ? _24424 : _24425), 2147483584u) >> 2u;
                                            float3 _24439 = asfloat(uint3(heap_ByteAddressBuffer(_24414).Load<uint>(_24429 * 4 + 0), heap_ByteAddressBuffer(_24414).Load<uint>((_24429 + 1u) * 4 + 0), heap_ByteAddressBuffer(_24414).Load<uint>((_24429 + 2u) * 4 + 0)));
                                            float _24440 = _24439.x;
                                            float _24441 = _24439.y;
                                            float _24442 = _24439.z;
                                            uint _24443 = _24424 + 12u;
                                            uint _24444 = _24443 + _24423;
                                            uint _24448 = min(((_24444 < _24423) ? _24443 : _24444), 2147483584u) >> 2u;
                                            float3 _24458 = asfloat(uint3(heap_ByteAddressBuffer(_24414).Load<uint>(_24448 * 4 + 0), heap_ByteAddressBuffer(_24414).Load<uint>((_24448 + 1u) * 4 + 0), heap_ByteAddressBuffer(_24414).Load<uint>((_24448 + 2u) * 4 + 0)));
                                            float _24459 = _24458.x;
                                            uint _24460 = asuint(_24459);
                                            float _24461 = _24458.y;
                                            uint _24462 = asuint(_24461);
                                            float _24463 = _24458.z;
                                            uint _24464 = asuint(_24463);
                                            precise float _24465 = _24441 * _24461;
                                            precise float _24466 = _24440 * _24459;
                                            precise float _24467 = _24466 + _24465;
                                            precise float _24468 = _24442 * _24463;
                                            precise float _24469 = _24468 + _24467;
                                            precise float _24470 = (-0.0f) - _24461;
                                            precise float _24471 = _24470 * _24469;
                                            precise float _24472 = _24471 + _24441;
                                            precise float _24473 = (-0.0f) - _24459;
                                            precise float _24474 = _24473 * _24469;
                                            precise float _24475 = _24474 + _24440;
                                            precise float _24476 = (-0.0f) - _24463;
                                            precise float _24477 = _24476 * _24469;
                                            precise float _24478 = _24477 + _24442;
                                            precise float _24479 = _24472 * _24472;
                                            precise float _24480 = _24475 * _24475;
                                            precise float _24481 = _24480 + _24479;
                                            precise float _24482 = _24478 * _24478;
                                            precise float _24483 = _24482 + _24481;
                                            float _24484 = rsqrt(_24483);
                                            precise float _24485 = _24472 * _24484;
                                            uint _24486 = asuint(_24485);
                                            precise float _24487 = _24478 * _24484;
                                            uint _24488 = asuint(_24487);
                                            precise float _24489 = _24440 * _24463;
                                            precise float _24490 = _24475 * _24484;
                                            uint _24491 = asuint(_24490);
                                            precise float _24492 = _24442 * _24461;
                                            precise float _24493 = (-0.0f) - _24489;
                                            precise float _24494 = _24442 * _24459;
                                            precise float _24495 = _24494 + _24493;
                                            precise float _24496 = (-0.0f) - _24492;
                                            precise float _24497 = _24441 * _24463;
                                            precise float _24498 = _24497 + _24496;
                                            precise float _24499 = _24441 * _24459;
                                            precise float _24500 = _24495 * _24495;
                                            precise float _24501 = (-0.0f) - _24499;
                                            precise float _24502 = _24440 * _24461;
                                            precise float _24503 = _24502 + _24501;
                                            precise float _24504 = _24498 * _24498;
                                            precise float _24505 = _24504 + _24500;
                                            precise float _24506 = _24503 * _24503;
                                            precise float _24507 = _24506 + _24505;
                                            float _24508 = rsqrt(_24507);
                                            precise float _24509 = _24508 * _24498;
                                            uint _24510 = asuint(_24509);
                                            precise float _24511 = _24508 * _24495;
                                            uint _24512 = asuint(_24511);
                                            precise float _24513 = _24508 * _24503;
                                            uint _24514 = asuint(_24513);
                                            bool _24516 = !(1.0f > _24058);
                                            uint _31476;
                                            uint _31477;
                                            uint _31478;
                                            uint _31479;
                                            uint _31480;
                                            uint _31481;
                                            uint _31482;
                                            uint _31483;
                                            uint _31484;
                                            uint _31485;
                                            uint _31486;
                                            uint _31487;
                                            if (_200 ? _24516 : (_22627 ? _24516 : true))
                                            {
                                                _31476 = _24460;
                                                _31477 = _24462;
                                                _31478 = _24464;
                                                _31479 = _24491;
                                                _31480 = _24488;
                                                _31481 = _24486;
                                                _31482 = _22975;
                                                _31483 = _22973;
                                                _31484 = _22971;
                                                _31485 = _24510;
                                                _31486 = _24514;
                                                _31487 = _24512;
                                            }
                                            else
                                            {
                                                precise float _24519 = 1.0f - _24058;
                                                uint _24528 = asuint(asfloat(table_lists.Load<uint>((min((((_204 + 2112u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                                                bool _24530 = (_24528 >> 31u) != 0u;
                                                uint _24534 = min((_24530 ? HEAP_VIEW_SLOT : _24528), NULL_SLOT);
                                                uint _24538 = min(((_24530 ? (_24528 << 4u) : 0u) + 48u), 2147483584u) >> 2u;
                                                float4 _24546 = asfloat(uint4(_914, _914, heap_ByteAddressBuffer(_24534).Load<uint>((_24538 + 2u) * 4 + 0), heap_ByteAddressBuffer(_24534).Load<uint>((_24538 + 3u) * 4 + 0)));
                                                float _24547 = _24546.z;
                                                float _24548 = _24546.w;
                                                precise float _24562 = _24548 * asfloat(_24312);
                                                precise float _24564 = _24548 * asfloat(_24313);
                                                float4 _24567 = heap_Texture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((min((((_204 + 704u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0))), NULL_SLOT)).SampleLevel(_63, float2(_24562, _24564), 0.0f);
                                                precise float _24571 = _24567.y * 2.0f;
                                                precise float _24572 = _24571 + (-1.0f);
                                                precise float _24573 = _24567.x * 2.0f;
                                                precise float _24574 = _24573 + (-1.0f);
                                                precise float _24575 = _24547 * _24572;
                                                precise float _24576 = _24547 * _24574;
                                                precise float _24577 = _24511 * _24575;
                                                precise float _24578 = _24509 * _24575;
                                                precise float _24579 = _24513 * _24575;
                                                precise float _24580 = _24485 * _24576;
                                                precise float _24581 = _24580 + _24577;
                                                precise float _24582 = _24490 * _24576;
                                                precise float _24583 = _24582 + _24578;
                                                precise float _24584 = _24487 * _24576;
                                                precise float _24585 = _24584 + _24579;
                                                precise float _24586 = _24519 * _24581;
                                                precise float _24587 = _24586 + _22972;
                                                precise float _24588 = _24519 * _24583;
                                                precise float _24589 = _24588 + _22974;
                                                precise float _24590 = _24519 * _24585;
                                                precise float _24591 = _24590 + _22970;
                                                precise float _24592 = _24587 * _24587;
                                                precise float _24593 = _24589 * _24589;
                                                precise float _24594 = _24593 + _24592;
                                                precise float _24595 = _24591 * _24591;
                                                precise float _24596 = _24595 + _24594;
                                                float _24597 = rsqrt(_24596);
                                                precise float _24598 = _24597 * _24587;
                                                precise float _24600 = _24597 * _24589;
                                                precise float _24602 = _24597 * _24591;
                                                _31476 = _24460;
                                                _31477 = _24462;
                                                _31478 = _24464;
                                                _31479 = _24491;
                                                _31480 = _24488;
                                                _31481 = _24486;
                                                _31482 = asuint(_24600);
                                                _31483 = asuint(_24598);
                                                _31484 = asuint(_24602);
                                                _31485 = _24510;
                                                _31486 = _24514;
                                                _31487 = _24512;
                                            }
                                            _24604 = _31476;
                                            _24605 = _31477;
                                            _24606 = _31478;
                                            _24607 = _31479;
                                            _24608 = _31480;
                                            _24609 = _31481;
                                            _24610 = _31482;
                                            _24611 = _31483;
                                            _24612 = _31484;
                                            _24613 = _31485;
                                            _24614 = _31486;
                                            _24615 = _31487;
                                        }
                                        float _24616 = asfloat(_24611);
                                        precise float _24617 = _24029 - _24616;
                                        float _24618 = asfloat(_24610);
                                        precise float _24619 = _24027 - _24618;
                                        float _24620 = asfloat(_24612);
                                        precise float _24621 = _24031 - _24620;
                                        float _24622 = asfloat((_200 ? (_22568 ? false : _24395) : (_22568 ? false : (_22627 && _24395))) ? asuint(_24058) : 0u);
                                        precise float _24624 = _24024 * _24617;
                                        precise float _24625 = _24624 + _24616;
                                        precise float _24626 = _24024 * _24619;
                                        precise float _24627 = _24626 + _24618;
                                        precise float _24628 = _24024 * _24621;
                                        precise float _24629 = _24628 + _24620;
                                        precise float _24631 = _24625 * _24625;
                                        precise float _24632 = _24627 * _24627;
                                        precise float _24633 = _24632 + _24631;
                                        precise float _24634 = _24629 * _24629;
                                        precise float _24635 = _24634 + _24633;
                                        float _24636 = rsqrt(_24635);
                                        precise float _24637 = _24627 * _24636;
                                        precise float _24639 = _24625 * _24636;
                                        precise float _24641 = _24629 * _24636;
                                        bool _24643 = (0.01960784383118152618408203125f < _24622) ? _24402 : true;
                                        uint _24777;
                                        uint _24778;
                                        uint _24779;
                                        uint _24780;
                                        uint _24781;
                                        uint _24782;
                                        if (_200 ? _24643 : (_22627 ? _24643 : true))
                                        {
                                            _24777 = _24378;
                                            _24778 = _24607;
                                            _24779 = 1u | _24311;
                                            _24780 = _22975;
                                            _24781 = _22973;
                                            _24782 = _22971;
                                        }
                                        else
                                        {
                                            precise float _24647 = asfloat(_24313) * 2.0f;
                                            precise float _24648 = _24647 + (-1.0f);
                                            precise float _24650 = asfloat(_24312) * 2.0f;
                                            precise float _24651 = _24650 + (-1.0f);
                                            precise float _24653 = _24648 * asfloat(_24615);
                                            precise float _24654 = _24648 * _24648;
                                            precise float _24656 = _24648 * asfloat(_24613);
                                            precise float _24658 = _24648 * asfloat(_24614);
                                            precise float _24660 = _24651 * asfloat(_24609);
                                            precise float _24661 = _24660 + _24653;
                                            precise float _24662 = _24651 * _24651;
                                            precise float _24663 = _24662 + _24654;
                                            precise float _24665 = _24651 * asfloat(_24607);
                                            precise float _24666 = _24665 + _24656;
                                            precise float _24668 = _24651 * asfloat(_24608);
                                            precise float _24669 = _24668 + _24658;
                                            precise float _24670 = _24661 * _24661;
                                            uint _24680 = asuint(asfloat(table_lists.Load<uint>((min((((_204 + 2112u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                                            bool _24682 = (_24680 >> 31u) != 0u;
                                            uint _24686 = min((_24682 ? HEAP_VIEW_SLOT : _24680), NULL_SLOT);
                                            uint _24690 = min(((_24682 ? (_24680 << 4u) : 0u) + 80u), 2147483584u) >> 2u;
                                            float3 _24700 = asfloat(uint3(heap_ByteAddressBuffer(_24686).Load<uint>(_24690 * 4 + 0), heap_ByteAddressBuffer(_24686).Load<uint>((_24690 + 1u) * 4 + 0), heap_ByteAddressBuffer(_24686).Load<uint>((_24690 + 2u) * 4 + 0)));
                                            float _24702 = _24700.y;
                                            precise float _24704 = _24666 * _24666;
                                            precise float _24705 = _24704 + _24670;
                                            precise float _24706 = _24669 * _24669;
                                            precise float _24707 = _24706 + _24705;
                                            precise float _24709 = sqrt(_24663) * _24700.x;
                                            precise float _24711 = (-0.0f) - rsqrt(_24707);
                                            float _24712 = asfloat(_24605);
                                            precise float _24713 = (-0.0f) - _24712;
                                            precise float _24714 = _24661 * _24711;
                                            precise float _24715 = _24714 + _24713;
                                            float _24716 = asfloat(_24604);
                                            precise float _24717 = (-0.0f) - _24716;
                                            precise float _24718 = _24666 * _24711;
                                            precise float _24719 = _24718 + _24717;
                                            float _24720 = asfloat(_24606);
                                            precise float _24721 = (-0.0f) - _24720;
                                            precise float _24722 = _24669 * _24711;
                                            precise float _24723 = _24722 + _24721;
                                            precise float _24726 = _24702 * _24715;
                                            precise float _24727 = _24726 + _24712;
                                            precise float _24728 = _24702 * _24719;
                                            precise float _24729 = _24728 + _24716;
                                            precise float _24730 = _24702 * _24723;
                                            precise float _24731 = _24730 + _24720;
                                            precise float _24732 = _24712 - _24727;
                                            precise float _24733 = _24716 - _24729;
                                            precise float _24734 = _24700.z * log2(clamp(_24709, 0.0f, 1.0f));
                                            float _24735 = exp2(_24734);
                                            precise float _24736 = _24732 * _24735;
                                            precise float _24737 = _24736 + _24727;
                                            precise float _24738 = _24720 - _24731;
                                            precise float _24739 = _24733 * _24735;
                                            precise float _24740 = _24739 + _24729;
                                            precise float _24742 = _24737 * _24737;
                                            precise float _24743 = _24738 * _24735;
                                            precise float _24744 = _24743 + _24731;
                                            precise float _24745 = _24740 * _24740;
                                            precise float _24746 = _24745 + _24742;
                                            precise float _24747 = _24744 * _24744;
                                            precise float _24748 = _24747 + _24746;
                                            float _24749 = rsqrt(_24748);
                                            precise float _24750 = (-0.0f) - _22972;
                                            precise float _24751 = _24737 * _24749;
                                            precise float _24752 = _24751 + _24750;
                                            precise float _24753 = (-0.0f) - _22974;
                                            precise float _24754 = _24740 * _24749;
                                            precise float _24755 = _24754 + _24753;
                                            precise float _24756 = _24744 * _24749;
                                            precise float _24757 = _24756 + _22992;
                                            precise float _24758 = _24622 * _24752;
                                            precise float _24759 = _24758 + _22972;
                                            precise float _24761 = _24622 * _24755;
                                            precise float _24762 = _24761 + _22974;
                                            precise float _24763 = _24622 * _24757;
                                            precise float _24764 = _24763 + _22970;
                                            precise float _24765 = _24759 * _24759;
                                            precise float _24766 = _24762 * _24762;
                                            precise float _24767 = _24766 + _24765;
                                            precise float _24768 = _24764 * _24764;
                                            precise float _24769 = _24768 + _24767;
                                            float _24770 = rsqrt(_24769);
                                            precise float _24771 = _24770 * _24762;
                                            precise float _24773 = _24770 * _24759;
                                            precise float _24775 = _24770 * _24764;
                                            _24777 = asuint(_24759);
                                            _24778 = asuint(_24740);
                                            _24779 = 2053u | _24311;
                                            _24780 = asuint(_24771);
                                            _24781 = asuint(_24773);
                                            _24782 = asuint(_24775);
                                        }
                                        _31462 = (uint(_24371) >> 6u) & 1u;
                                        _31463 = _24779;
                                        _31465 = _24025;
                                        _31466 = _24777;
                                        _31467 = asuint(_24639);
                                        _31468 = asuint(_24641);
                                        _31469 = asuint(asfloat(heap_ByteAddressBuffer(_24358).Load<uint>((min(((_24382 < _24367) ? 1500u : _24382), 2147483584u) >> 2u) * 4 + 0)));
                                        _31470 = asuint(_24637);
                                        _31471 = _24778;
                                        _31472 = _24609;
                                        _31473 = _24780;
                                        _31474 = _24781;
                                        _31475 = _24782;
                                    }
                                    _24796 = _31462;
                                    _24797 = _31463;
                                    _24798 = 0u;
                                    _24799 = _31465;
                                    _24800 = _31466;
                                    _24801 = _31467;
                                    _24802 = _31468;
                                    _24803 = _31469;
                                    _24804 = _31470;
                                    _24805 = _31471;
                                    _24806 = _31472;
                                    _24807 = _31473;
                                    _24808 = _31474;
                                    _24809 = _31475;
                                }
                                uint _24872;
                                uint _24873;
                                uint _24874;
                                uint _24875;
                                uint _24876;
                                uint _24877;
                                uint _24878;
                                uint _24879;
                                uint _24880;
                                uint _24881;
                                uint _24882;
                                if (_200 ? _24343 : (_22627 ? _24343 : true))
                                {
                                    _24872 = _24796;
                                    _24873 = _24797;
                                    _24874 = _24798;
                                    _24875 = _24799;
                                    _24876 = _24801;
                                    _24877 = _24802;
                                    _24878 = _24803;
                                    _24879 = _24804;
                                    _24880 = _24807;
                                    _24881 = _24808;
                                    _24882 = _24809;
                                }
                                else
                                {
                                    precise float _24813 = 255.0f * asfloat(_24805);
                                    bool _24816 = _22639 && (_24036 && (_24062 ? false : _24342));
                                    uint _24822 = 16u | _24797;
                                    uint _24823 = uint(_24813);
                                    uint _24824 = 127u & _24823;
                                    bool _24827 = 0u != ((_24823 & 128u) | _24340);
                                    bool _24829 = _200 ? _24827 : (_22627 && _24827);
                                    precise float _24831 = 255.0f * asfloat(_24800);
                                    uint _24839 = _24829 ? (((_24829 ? uint(asfloat(_24829 ? asuint(_24831) : 0u)) : 0u) >> 6u) & 1u) : 0u;
                                    bool _24840 = !_24342;
                                    uint _31451;
                                    uint _31452;
                                    uint _31453;
                                    uint _31454;
                                    uint _31455;
                                    uint _31456;
                                    uint _31457;
                                    uint _31458;
                                    uint _31459;
                                    uint _31460;
                                    uint _31461;
                                    if (_200 ? _24840 : (_22627 ? _24840 : true))
                                    {
                                        _31451 = _24839;
                                        _31452 = _24822;
                                        _31453 = _24806;
                                        _31454 = 0u;
                                        _31455 = _24801;
                                        _31456 = _24802;
                                        _31457 = _24824;
                                        _31458 = _24804;
                                        _31459 = _22975;
                                        _31460 = _22973;
                                        _31461 = _22971;
                                    }
                                    else
                                    {
                                        precise float _24844 = asfloat(_24801) - _22972;
                                        precise float _24846 = asfloat(_24804) - _22974;
                                        precise float _24848 = asfloat(_24802) - _22970;
                                        float _24849 = asfloat((_200 ? (_22568 ? false : _24816) : (_22568 ? false : (_22627 && _24816))) ? _24025 : 0u);
                                        precise float _24850 = _24844 * _24849;
                                        precise float _24851 = _24850 + _22972;
                                        precise float _24852 = _24846 * _24849;
                                        precise float _24853 = _24852 + _22974;
                                        precise float _24854 = _24848 * _24849;
                                        precise float _24855 = _24854 + _22970;
                                        precise float _24856 = _24851 * _24851;
                                        precise float _24857 = _24853 * _24853;
                                        precise float _24858 = _24857 + _24856;
                                        precise float _24859 = _24855 * _24855;
                                        precise float _24860 = _24859 + _24858;
                                        float _24861 = rsqrt(_24860);
                                        precise float _24862 = _24853 * _24861;
                                        precise float _24864 = _24851 * _24861;
                                        precise float _24866 = _24855 * _24861;
                                        _31451 = _24839;
                                        _31452 = _24822;
                                        _31453 = _24806;
                                        _31454 = _24025;
                                        _31455 = asuint(_24864);
                                        _31456 = asuint(_24866);
                                        _31457 = _24824;
                                        _31458 = asuint(_24862);
                                        _31459 = _22975;
                                        _31460 = _22973;
                                        _31461 = _22971;
                                    }
                                    _24872 = _31451;
                                    _24873 = _31452;
                                    _24874 = _31453;
                                    _24875 = _31454;
                                    _24876 = _31455;
                                    _24877 = _31456;
                                    _24878 = _31457;
                                    _24879 = _31458;
                                    _24880 = _31459;
                                    _24881 = _31460;
                                    _24882 = _31461;
                                }
                                bool _24888 = (0u != _24872) ? (!(0u != ((_24873 & 1024u) | _24340))) : true;
                                uint _31437;
                                uint _31439;
                                uint _31441;
                                uint _31443;
                                uint _31445;
                                uint _31447;
                                uint _31449;
                                if (_200 ? _24888 : (_22627 ? _24888 : true))
                                {
                                    _31437 = _24873;
                                    _31439 = _24875;
                                    _31441 = _24878;
                                    _31443 = _24874;
                                    _31445 = _24880;
                                    _31447 = _24881;
                                    _31449 = _24882;
                                }
                                else
                                {
                                    float _24892 = asfloat(_24881);
                                    precise float _24893 = asfloat(_24876) - _24892;
                                    float _24895 = asfloat(_24880);
                                    precise float _24896 = asfloat(_24879) - _24895;
                                    float _24898 = asfloat(_24882);
                                    precise float _24899 = asfloat(_24877) - _24898;
                                    float _24900 = asfloat(_24875);
                                    precise float _24901 = _24893 * _24900;
                                    precise float _24902 = _24901 + _24892;
                                    precise float _24903 = _24896 * _24900;
                                    precise float _24904 = _24903 + _24895;
                                    precise float _24905 = _24899 * _24900;
                                    precise float _24906 = _24905 + _24898;
                                    precise float _24907 = _24902 * _24902;
                                    precise float _24908 = _24904 * _24904;
                                    precise float _24909 = _24908 + _24907;
                                    precise float _24910 = _24906 * _24906;
                                    precise float _24911 = _24910 + _24909;
                                    float _24912 = rsqrt(_24911);
                                    precise float _24913 = _24904 * _24912;
                                    precise float _24915 = _24902 * _24912;
                                    precise float _24917 = _24906 * _24912;
                                    _31437 = _24873;
                                    _31439 = _24875;
                                    _31441 = _24878;
                                    _31443 = _24874;
                                    _31445 = asuint(_24913);
                                    _31447 = asuint(_24915);
                                    _31449 = asuint(_24917);
                                }
                                _31438 = _31437;
                                _31440 = _31439;
                                _31442 = _31441;
                                _31444 = _31443;
                                _31446 = _31445;
                                _31448 = _31447;
                                _31450 = _31449;
                            }
                            _24926 = _31438;
                            _24927 = _31440;
                            _24928 = _31442;
                            _24929 = _31444;
                            _24930 = _31446;
                            _24931 = _31448;
                            _24932 = _31450;
                        }
                        precise float _24933 = _23515 * _22972;
                        float _24934 = asfloat(_24929);
                        precise float _24936 = _23512 * _22974;
                        precise float _24937 = _24936 + _24933;
                        precise float _24938 = _23521 * _22970;
                        precise float _24939 = _24938 + _24937;
                        bool _24943 = _22639 && ((0.0f == _24934) ? (!(0.0f >= _24939)) : true);
                        uint _29668;
                        uint _29669;
                        bool _31223;
                        bool _32256;
                        if (countbits(WaveActiveBallot(_200 ? (_22568 ? false : _24943) : (_22568 ? false : (_22627 && _24943))).x) != 0u)
                        {
                            precise float _24953 = _24034 * asfloat(_24931);
                            bool _24955 = 0.0f < _24934;
                            bool _24956 = 5u != _22877;
                            precise float _24958 = _24033 * asfloat(_24930);
                            precise float _24959 = _24958 + _24953;
                            float _24960 = asfloat(2147483647u & asuint(_22951));
                            precise float _24961 = 0.5f * _24960;
                            precise float _24964 = _24035 * asfloat(_24932);
                            precise float _24965 = _24964 + _24959;
                            precise float _24966 = 0.004999999888241291046142578125f * _24961;
                            precise float _24967 = _24966 + 0.0f;
                            precise float _24969 = _24965 * _24965;
                            bool _24972 = _22639 && (_24955 && (_24956 && (0u == (3104u & _24926))));
                            precise float _24978 = (-0.0f) - _24969;
                            precise float _24979 = _24978 * _24969;
                            precise float _24980 = _24979 + 1.0f;
                            float _24982 = asfloat((_200 ? (_22568 ? false : _24972) : (_22568 ? false : (_22627 && _24972))) ? 1000593162u : 981668463u);
                            precise float _24983 = _23348 * _24982;
                            precise float _24984 = _24983 + _24982;
                            uint _24989 = asuint(asfloat(table_lists.Load<uint>((_16444 >> 2u) * 4 + 0)));
                            bool _24991 = (_24989 >> 31u) != 0u;
                            uint _24995 = min((_24991 ? HEAP_VIEW_SLOT : _24989), NULL_SLOT);
                            uint _24999 = min(((_24991 ? (_24989 << 4u) : 0u) + 256u), 2147483584u) >> 2u;
                            float2 _25006 = asfloat(uint2(heap_ByteAddressBuffer(_24995).Load<uint>(_24999 * 4 + 0), heap_ByteAddressBuffer(_24995).Load<uint>((_24999 + 1u) * 4 + 0)));
                            float _25007 = _25006.x;
                            bool _25009 = _22639 && _22932;
                            bool _25013 = _200 ? (_22568 ? false : _25009) : (_22568 ? false : (_22627 && _25009));
                            uint _25014 = _25013 ? 0u : asuint(_24967);
                            precise float _25015 = clamp(_24980, 0.0f, 1.0f) * _24984;
                            uint _25016 = asuint(_25015);
                            float _25024 = (((_25016 | _25014) & 2147483647u) == 0u) ? asfloat(_25016 & _25014) : max(_25015, asfloat(_25014));
                            precise float _25025 = _22974 * _25024;
                            precise float _25026 = _25025 + _22967;
                            uint _25027 = asuint(_25026);
                            precise float _25028 = _22972 * _25024;
                            precise float _25029 = _25028 + _22965;
                            uint _25030 = asuint(_25029);
                            precise float _25031 = _22970 * _25024;
                            precise float _25032 = _25031 + _22961;
                            uint _25033 = asuint(_25032);
                            bool _25034 = _22639 && _23278;
                            uint _25039 = (_200 ? (_22568 ? false : _25034) : (_22568 ? false : (_22627 && _25034))) ? 16u : 32u;
                            bool _25040 = _25007 <= _24960;
                            bool _25041 = !_25040;
                            uint _25168;
                            uint _25169;
                            if (_200 ? _25041 : (_22627 ? _25041 : true))
                            {
                                _25168 = _25039;
                                _25169 = _24927;
                            }
                            else
                            {
                                uint _25048 = asuint(asfloat(table_lists.Load<uint>((_15681 >> 2u) * 4 + 0)));
                                uint _25049 = min(_25048, NULL_SLOT);
                                uint _25058 = asuint(asfloat(view_shifts.Load<uint>((min((min(_25048, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                                uint _25059 = 1532u + _25058;
                                uint _25068 = 1536u + _25058;
                                uint _25077 = 1520u + _25058;
                                precise float _25090 = 0.3333333432674407958984375f * float(asuint(asfloat(heap_ByteAddressBuffer(_25049).Load<uint>((min(((_25068 < _25058) ? 1536u : _25068), 2147483584u) >> 2u) * 4 + 0))) + _143);
                                precise float _25091 = 0.3333333432674407958984375f * float(asuint(asfloat(heap_ByteAddressBuffer(_25049).Load<uint>((min(((_25059 < _25058) ? 1532u : _25059), 2147483584u) >> 2u) * 4 + 0))) + _99);
                                float _25092 = frac(_25090);
                                float _25094 = (_25092 >= 1.0f) ? 0.999999940395355224609375f : _25092;
                                precise float _25095 = (-0.0f) - _25090;
                                bool _25098 = _22639 && (_25040 && (_25090 >= _25095));
                                precise float _25103 = (-0.0f) - _25094;
                                float _25105 = frac(_25091);
                                float _25107 = (_25105 >= 1.0f) ? 0.999999940395355224609375f : _25105;
                                precise float _25108 = (-0.0f) - _25091;
                                precise float _25110 = 3.0f * ((_200 ? (_22568 ? false : _25098) : (_22568 ? false : (_22627 && _25098))) ? _25094 : _25103);
                                bool _25112 = _22639 && (_25040 && (_25091 >= _25108));
                                precise float _25117 = (-0.0f) - _25107;
                                precise float _25119 = 3.0f * _25110;
                                precise float _25120 = 3.0f * ((_200 ? (_22568 ? false : _25112) : (_22568 ? false : (_22627 && _25112))) ? _25107 : _25117);
                                precise float _25121 = _25120 + _25119;
                                uint _25123 = asuint(asfloat(heap_ByteAddressBuffer(_25049).Load<uint>((min(((_25077 < _25058) ? 1520u : _25077), 2147483584u) >> 2u) * 4 + 0))) + uint(int(_25121));
                                uint _25128 = uint((954437177ull * uint64_t(_25123)) >> 32ull) >> 1u;
                                uint _25131 = _25123 - ((_25128 << 3u) + _25128);
                                bool _25132 = 0u != _25131;
                                bool _25134 = _200 ? _25132 : (_22627 && _25132);
                                precise float _25149 = 0.100000001490116119384765625f * asfloat(_25134 ? asuint(float((_25134 ? ((407331666u >> ((_25134 ? (28u & (_25134 ? ((_25131 << 2u) + 28u) : 1063675494u)) : 1063675494u) & 31u)) & 15u) : 1063675494u) & 255u)) : 1063675494u);
                                precise float _25152 = _25006.y - _25007;
                                precise float _25153 = _24960 - _25007;
                                precise float _25154 = 1.0f / _25152;
                                precise float _25155 = _25153 * _25154;
                                float _25156 = clamp(_25155, 0.0f, 1.0f);
                                bool _25161 = _22639 && (_25040 && (asfloat(_25134 ? asuint(_25149) : 1063675494u) > _25156));
                                _25168 = ((_200 ? (_22568 ? false : _25161) : (_22568 ? false : (_22627 && _25161))) ? 0u : 128u) | _25039;
                                _25169 = asuint(_25156);
                            }
                            bool _25170 = 0.0f > _24939;
                            bool _25173 = _24955 ? (_24956 ? (!_25170) : true) : true;
                            uint _25331;
                            uint _25332;
                            uint _25333;
                            if (_200 ? _25173 : (_22627 ? _25173 : true))
                            {
                                _25331 = _25027;
                                _25332 = _25030;
                                _25333 = _25033;
                            }
                            else
                            {
                                bool _25176 = 0u == _22877;
                                bool _25177 = !_25176;
                                uint _25254;
                                if (_200 ? _25177 : (_22627 ? _25177 : true))
                                {
                                    _25254 = 0u;
                                }
                                else
                                {
                                    uint _25188 = asuint(asfloat(table_lists.Load<uint>((min((((_204 + 608u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                                    uint _25189 = min(_25188, NULL_SLOT);
                                    uint _25198 = asuint(asfloat(view_shifts.Load<uint>((min((min(_25188, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                                    uint _25200 = (((uint(_23413) << 8u) | uint(_23414)) * 48u) + 12u;
                                    uint _25201 = _25200 + _25198;
                                    uint _25218 = asuint(asfloat(table_lists.Load<uint>((min((((_204 + 96u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                                    uint _25219 = min(_25218, NULL_SLOT);
                                    uint _25228 = asuint(asfloat(view_shifts.Load<uint>((min((min(_25218, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                                    uint _25231 = ((asuint(asfloat(heap_ByteAddressBuffer(_25189).Load<uint>((min(((_25201 < _25198) ? _25200 : _25201), 2147483584u) >> 2u) * 4 + 0))) >> 16u) * 32u) + 24u;
                                    uint _25232 = _25231 + _25228;
                                    bool _25248 = _22639 && (_24955 && (_24956 && (_25170 && (_25176 && (1u == (1u & (asuint(asfloat(heap_ByteAddressBuffer(_25219).Load<uint>((min(((_25232 < _25228) ? _25231 : _25232), 2147483584u) >> 2u) * 4 + 0))) >> 20u)))))));
                                    _25254 = (_200 ? (_22568 ? false : _25248) : (_22568 ? false : (_22627 && _25248))) ? 4294967295u : 0u;
                                }
                                bool _25255 = 4294967295u == _25254;
                                uint _31434;
                                uint _31435;
                                uint _31436;
                                if (_200 ? _25255 : (_22627 ? _25255 : true))
                                {
                                    _31434 = _25027;
                                    _31435 = _25030;
                                    _31436 = _25033;
                                }
                                else
                                {
                                    bool _25260 = !(0u != _24928);
                                    uint _25318;
                                    if (_200 ? _25260 : (_22627 ? _25260 : true))
                                    {
                                        _25318 = _25013 ? 1022739087u : 1036831949u;
                                    }
                                    else
                                    {
                                        uint _25271 = asuint(asfloat(table_lists.Load<uint>((min((((_204 + 640u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                                        uint _25272 = min(_25271, NULL_SLOT);
                                        uint _25281 = asuint(asfloat(view_shifts.Load<uint>((min((min(_25271, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                                        precise float _25282 = 1.0f - _24934;
                                        uint _25284 = _24928 * 48u;
                                        uint _25285 = _25284 + 36u;
                                        uint _25286 = _25285 + _25281;
                                        uint _25294 = _25284 + 40u;
                                        uint _25295 = _25294 + _25281;
                                        float _25302 = asfloat(heap_ByteAddressBuffer(_25272).Load<uint>((min(((_25295 < _25281) ? _25294 : _25295), 2147483584u) >> 2u) * 4 + 0));
                                        uint _25303 = _25284 + 44u;
                                        uint _25304 = _25303 + _25281;
                                        precise float _25312 = asfloat(heap_ByteAddressBuffer(_25272).Load<uint>((min(((_25286 < _25281) ? _25285 : _25286), 2147483584u) >> 2u) * 4 + 0)) * log2(_25282);
                                        precise float _25313 = asfloat(heap_ByteAddressBuffer(_25272).Load<uint>((min(((_25304 < _25281) ? _25303 : _25304), 2147483584u) >> 2u) * 4 + 0)) - _25302;
                                        precise float _25315 = exp2(_25312) * _25313;
                                        precise float _25316 = _25315 + _25302;
                                        _25318 = asuint(_25316);
                                    }
                                    precise float _25319 = (-0.0f) - _22974;
                                    float _25320 = asfloat(_25318);
                                    precise float _25321 = _25319 * _25320;
                                    precise float _25322 = _25321 + _22967;
                                    precise float _25324 = (-0.0f) - _22972;
                                    precise float _25325 = _25324 * _25320;
                                    precise float _25326 = _25325 + _22965;
                                    precise float _25328 = _22992 * _25320;
                                    precise float _25329 = _25328 + _22961;
                                    _31434 = asuint(_25322);
                                    _31435 = asuint(_25326);
                                    _31436 = asuint(_25329);
                                }
                                _25331 = _31434;
                                _25332 = _31435;
                                _25333 = _31436;
                            }
                            uint _25334 = _209 & 65535u;
                            uint _25340 = uint((uint64_t(_205) | (uint64_t(_25334) << 32ull)) >> 8ull);
                            uint4 _25345 = WaveActiveBallot(_200 ? (_22568 ? false : _22639) : (_22568 ? false : (_22627 && _22639)));
                            precise float _25348 = (-140.0f) + _24960;
                            float _25349 = asfloat(_22978 ? asuint(_23038) : 0u);
                            precise float _25350 = _22968 + _25349;
                            uint _25351 = asuint(_25350);
                            uint _25352 = WaveReadLaneAt(_25340, firstbitlow(_25345.x));
                            precise float _25353 = 0.01666666753590106964111328125f * _25348;
                            float _25354 = clamp(_25353, 0.0f, 1.0f);
                            float _25355 = abs(_24939);
                            uint _25357 = asuint(_25355);
                            uint64_t _25365 = uint64_t(_25352) << 8ull;
                            precise float _25369 = (-2.0f) * _25354;
                            precise float _25370 = _25369 + 3.0f;
                            uint _25371 = uint(_25365) | 48u;
                            precise float _25372 = 1.0f / ((((1036831949u | _25357) & 2147483647u) == 0u) ? asfloat(1036831949u & _25357) : max(0.100000001490116119384765625f, _25355));
                            uint _25377 = min(((_25371 >> 16u) | ((uint(_25365 >> 32ull) & 255u) << 16u)), 2097151u);
                            uint _25380 = min((_25377 << 3u), 2147483584u) >> 2u;
                            float2 _25387 = asfloat(uint2(0u, 0u));
                            uint _25390 = asuint(_25387.x);
                            uint _25400 = min((_210 + _25390), NULL_SLOT);
                            uint _25409 = 1u;
                            precise float _25410 = _25354 * _25370;
                            precise float _25411 = _25354 * _25410;
                            uint _25412 = 516u | _25168;
                            precise float _25413 = 0.20000000298023223876953125f * _25372;
                            precise float _25414 = _25413 + _25349;
                            uint _25421 = countbits((WaveGetLaneIndex() >= 32u) ? 4294967295u : ((1u << (WaveGetLaneIndex() & 31u)) - 1u));
                            precise float _25422 = _25411 * (-5.0f);
                            precise float _25423 = _25422 + 8.5f;
                            precise float _25431 = _25414 + _25423;
                            bool _25432 = int(_25409) > int(0u);
                            precise float _25433 = ((((981668463u | _25351) & 2147483647u) == 0u) ? asfloat(981668463u & _25351) : max(0.001000000047497451305389404296875f, _25350)) + _25431;
                            bool _25434 = _22639 && _25432;
                            bool _25438 = _200 ? (_22568 ? false : _25434) : (_22568 ? false : (_22627 && _25434));
                            uint4 _25439 = WaveActiveBallot(_25438);
                            uint _25440 = _25439.x;
                            bool _25441 = !_25432;
                            uint _28737;
                            uint _28738;
                            uint _28739;
                            uint _28740;
                            uint _28741;
                            uint _28742;
                            bool _31225;
                            bool _32255;
                            if (_200 ? _25441 : (_22627 ? _25441 : true))
                            {
                                _28737 = _22550;
                                _28738 = _22551;
                                _28739 = 1166016512u;
                                _28740 = 0u;
                                _28741 = 0u;
                                _28742 = 0u;
                                _32255 = _32252;
                                _31225 = true;
                            }
                            else
                            {
                                // site 3 (console E 0xb560, X 0xc448): the walk is a host ray query of scene0; the root load before
                                // it (header +48) is the constant 1. The header comment says what each value is.
                                {
                                    float3 rq_origin = float3(asfloat(_25331), asfloat(_25332), asfloat(_25333));
                                    float3 rq_direction = float3(_23512, _23515, _23521);
                                    float rq_tmin = max(_25433, 0.0f);
                                    float rq_tmax = asfloat(1166016512u);
                                    bool rq_hit = false;
                                    float rq_t = 0.0f;
                                    float2 rq_bary = 0.0f.xx;
                                    bool rq_front = false;
                                    uint rq_count = 0u;
                                    if ((rq_tmin < rq_tmax) && !isnan(_25433) && !any(isnan(rq_origin)) && !any(isnan(rq_direction)))
                                    {
                                        RayQuery<RAY_FLAG_ACCEPT_FIRST_HIT_AND_END_SEARCH | RAY_FLAG_SKIP_PROCEDURAL_PRIMITIVES> rq;
                                        RayDesc rq_ray = { rq_origin, rq_tmin, rq_direction, rq_tmax };
                                        rq.TraceRayInline(scene0, _25412, 0xA0u, rq_ray);
                                        while (rq.Proceed())
                                        {
                                            // the walk's stop (console 0xc374): the lane leaves where 65535u > its count of passes fails
                                            if (!(65535u > rq_count))
                                            {
                                                rq.Abort();
                                                break;
                                            }
                                            rq_count = rq_count + 1u;
                                            // a non-opaque candidate: the body decides; its commit ends the walk (accept-first)
                                            if ((rq.CandidateType() == CANDIDATE_NON_OPAQUE_TRIANGLE) && site3_commits(rq.CandidateTriangleRayT(),
                                                rq.CandidateInstanceID(), rq.CandidateInstanceContributionToHitGroupIndex(), rq.CandidateGeometryIndex(), _204, _23515, _25332, _23521, _25333, _23512, _25331, _64))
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
                                    _28737 = rq_hit ? asuint(rq_bary.y) : _22550; // v10 BaryJ
                                    _28738 = rq_hit ? asuint(rq_bary.x) : _22551; // v11 BaryI
                                    _28739 = rq_hit ? asuint(rq_t) : 1166016512u; // v21 CommittedTOrEntry
                                    _28740 = rq_hit ? 1u : 0u; // v22 Hit
                                    _28741 = rq_count; // v23 count
                                    _28742 = rq_hit ? 1u : 0u; // v24 Instance
                                    _32255 = _32252; // as at a walk left normally
                                    _31225 = true; // as at a walk left normally
                                }
                            }
                            uint _31321;
                            uint _31323;
                            bool _32279;
                            if (_31225)
                            {
                                bool _28743 = 65534u < _28741;
                                bool _28744 = 0u != _28740;
                                uint _29005;
                                uint _29006;
                                uint _29007;
                                uint _29008;
                                uint _29009;
                                uint _29010;
                                uint _29011;
                                if (_28743 ? false : (!_28744))
                                {
                                    _29005 = 3296329728u;
                                    _29006 = 0u;
                                    _29007 = 0u;
                                    _29008 = 0u;
                                    _29009 = 0u;
                                    _29010 = _28742;
                                    _29011 = 0u;
                                }
                                else
                                {
                                    uint64_t _28751 = uint64_t(_28742 >> 3u) << 6ull;
                                    uint _28752 = uint(_28751);
                                    uint _28755 = _28752 + (_205 & 4294967040u);
                                    bool _28756 = _28755 < _28752;
                                    bool _28762 = 0u != _28742;
                                    uint _28763 = 52u | _28755;
                                    uint _28766 = ((((_25334 & 255u) + uint(_28751 >> 32ull)) + uint(_28743 ? _28756 : (_28744 && _28756))) & 255u) << 16u;
                                    uint _28768 = min(((_28763 >> 16u) | _28766), 2097151u);
                                    uint _28771 = min((_28768 << 3u), 2147483584u) >> 2u;
                                    float2 _28778 = asfloat(uint2(0u, 0u));
                                    uint _28781 = asuint(_28778.x);
                                    uint _28791 = min((_210 + _28781), NULL_SLOT);
                                    uint _28798 = rt_contribution;
                                    bool _28803 = _28744 ? (!_28762) : true;
                                    uint _28897;
                                    uint _28898;
                                    if (_28803)
                                    {
                                        _28897 = 0u;
                                        _28898 = _28742;
                                    }
                                    else
                                    {
                                        uint _28804 = 60u | _28755;
                                        uint _28808 = min(((_28804 >> 16u) | _28766), 2097151u);
                                        uint _28811 = min((_28808 << 3u), 2147483584u) >> 2u;
                                        float2 _28818 = asfloat(uint2(0u, 0u));
                                        uint _28821 = asuint(_28818.x);
                                        uint _28831 = min((_210 + _28821), NULL_SLOT);
                                        uint _28838 = 0u;
                                        uint64_t _28842 = uint64_t(_28740 >> 3u) << 6ull;
                                        uint64_t _28847 = uint64_t(asuint(asfloat(_28838))) << 8ull;
                                        uint _28848 = uint(_28847);
                                        uint _28851 = _28848 + uint(_28842);
                                        uint _28857 = (uint(_28847 >> 32ull) + uint(_28842 >> 32ull)) + uint(_28744 && (_28762 && (_28851 < _28848)));
                                        uint _28858 = 48u | _28851;
                                        uint _28863 = min(((_28858 >> 16u) | ((_28857 & 255u) << 16u)), 2097151u);
                                        uint _28866 = min((_28863 << 3u), 2147483584u) >> 2u;
                                        float2 _28873 = asfloat(uint2(0u, 0u));
                                        uint _28876 = asuint(_28873.x);
                                        uint _28886 = min((_210 + _28876), NULL_SLOT);
                                        _28897 = asuint(asfloat((rt_geometry << 8u))) >> 8u;
                                        _28898 = _28857;
                                    }
                                    uint _28899 = _28897 + (16383u & asuint(asfloat(_28798)));
                                    uint _31326;
                                    uint _31327;
                                    uint _31328;
                                    uint _31329;
                                    uint _31331;
                                    uint _31332;
                                    if (_28803)
                                    {
                                        _31326 = _28739;
                                        _31327 = _28737;
                                        _31328 = _28738;
                                        _31329 = _28899;
                                        _31331 = _28898;
                                        _31332 = 4294967295u;
                                    }
                                    else
                                    {
                                        uint _28900 = 60u | _28755;
                                        uint _28901 = 7u & _28740;
                                        uint _28904 = min(((_28900 >> 16u) | _28766), 2097151u);
                                        uint _28907 = min((_28904 << 3u), 2147483584u) >> 2u;
                                        float2 _28914 = asfloat(uint2(0u, 0u));
                                        uint _28917 = asuint(_28914.x);
                                        uint _28927 = min((_210 + _28917), NULL_SLOT);
                                        uint _28934 = 0u;
                                        uint64_t _28942 = uint64_t(_28740 >> 3u) << 6ull;
                                        uint _28948 = (_28744 && (_28762 && (2u > _28901))) ? ((_28901 << 2u) + 52u) : 52u;
                                        uint _28949 = _28948 + uint(_28942);
                                        uint64_t _28956 = uint64_t(asuint(asfloat(_28934))) << 8ull;
                                        uint _28960 = _28949 + uint(_28956);
                                        uint _28971 = min(((_28960 >> 16u) | (((((uint(_28942 >> 32ull) + uint(_28744 && (_28762 && (_28949 < _28948)))) + uint(_28956 >> 32ull)) + uint(_28744 && (_28762 && (_28960 < _28949)))) & 255u) << 16u)), 2097151u);
                                        uint _28974 = min((_28971 << 3u), 2147483584u) >> 2u;
                                        float2 _28981 = asfloat(uint2(0u, 0u));
                                        uint _28984 = asuint(_28981.x);
                                        uint _28994 = min((_210 + _28984), NULL_SLOT);
                                        _31326 = _28739;
                                        _31327 = _28737;
                                        _31328 = _28738;
                                        _31329 = _28899;
                                        _31331 = _28898;
                                        _31332 = asuint(asfloat(rt_primitive));
                                    }
                                    _29005 = _31326;
                                    _29006 = _31327;
                                    _29007 = _31328;
                                    _29008 = _31329;
                                    _29009 = 4294967295u;
                                    _29010 = _31331;
                                    _29011 = _31332;
                                }
                                uint _31320;
                                uint _31322;
                                if (4294967295u == _29009)
                                {
                                    uint _29016 = min((((_204 + 256u) >> 5u) << 2u), 2147483584u);
                                    uint _29021 = asuint(asfloat(table_lists.Load<uint>((_29016 >> 2u) * 4 + 0)));
                                    uint _29022 = min(_29021, NULL_SLOT);
                                    uint _29031 = asuint(asfloat(view_shifts.Load<uint>((min((min(_29021, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                                    uint _29036 = asuint(asfloat(table_lists.Load<uint>((_15681 >> 2u) * 4 + 0)));
                                    uint _29037 = min(_29036, NULL_SLOT);
                                    uint _29046 = asuint(asfloat(view_shifts.Load<uint>((min((min(_29036, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                                    uint _29047 = _29008 * 116u;
                                    uint _29048 = _29047 + 8u;
                                    uint _29049 = _29048 + _29031;
                                    uint _29058 = _29047 + _29031;
                                    uint _29067 = 1808u + _29046;
                                    uint _29663;
                                    if (asuint(asfloat(heap_ByteAddressBuffer(_29037).Load<uint>((min(((_29067 < _29046) ? 1808u : _29067), 2147483584u) >> 2u) * 4 + 0))) == asuint(asfloat(heap_ByteAddressBuffer(_29022).Load<uint>((min(((_29049 < _29031) ? _29048 : _29049), 2147483584u) >> 2u) * 4 + 0))))
                                    {
                                        uint _29081 = asuint(asfloat(table_lists.Load<uint>((_29016 >> 2u) * 4 + 0)));
                                        uint _29082 = min(_29081, NULL_SLOT);
                                        uint _29091 = asuint(asfloat(view_shifts.Load<uint>((min((min(_29081, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                                        uint _29092 = _29047 + 4u;
                                        uint _29093 = _29092 + _29091;
                                        uint _31325;
                                        if (0u == (8u & asuint(asfloat(heap_ByteAddressBuffer(_29082).Load<uint>((min(((_29093 < _29091) ? _29092 : _29093), 2147483584u) >> 2u) * 4 + 0)))))
                                        {
                                            uint _29108 = asuint(asfloat(table_lists.Load<uint>((_29016 >> 2u) * 4 + 0)));
                                            uint _29109 = min(_29108, NULL_SLOT);
                                            uint _29118 = asuint(asfloat(view_shifts.Load<uint>((min((min(_29108, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                                            uint _29119 = _29047 + 20u;
                                            uint _29120 = _29119 + _29118;
                                            uint _29128 = asuint(asfloat(heap_ByteAddressBuffer(_29109).Load<uint>((min(((_29120 < _29118) ? _29119 : _29120), 2147483584u) >> 2u) * 4 + 0)));
                                            bool _29129 = 0u == _29128;
                                            uint _29219;
                                            uint _29220;
                                            uint _29221;
                                            uint _29222;
                                            uint _29223;
                                            uint _29224;
                                            if (_29129)
                                            {
                                                uint _29134 = asuint(asfloat(table_lists.Load<uint>((_29016 >> 2u) * 4 + 0)));
                                                uint _29135 = min(_29134, NULL_SLOT);
                                                uint _29144 = asuint(asfloat(view_shifts.Load<uint>((min((min(_29134, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                                                uint _29145 = _29047 + 88u;
                                                uint _29146 = _29145 + _29144;
                                                uint _29154 = asuint(asfloat(heap_ByteAddressBuffer(_29135).Load<uint>((min(((_29146 < _29144) ? _29145 : _29146), 2147483584u) >> 2u) * 4 + 0)));
                                                uint _29157 = _29154 >> 9u;
                                                uint _29158 = _29154 >> 18u;
                                                float _29161 = float(510u & _29154);
                                                float _29168 = float(510u & _29157);
                                                uint _29169 = (1u == (1u & _29154)) ? 3212836864u : 1065353216u;
                                                float _29171 = exp2(float(int((_29154 >> 27u) - 24u)));
                                                float _29172 = asfloat(_29169);
                                                precise float _29173 = _29172 * _29161;
                                                float _29177 = ((_29172 == 0.0f) || (_29161 == 0.0f)) ? 0.0f : _29173;
                                                float _29180 = float(510u & _29158);
                                                float _29182 = asfloat((1u == (1u & _29157)) ? 3212836864u : 1065353216u);
                                                precise float _29183 = _29182 * _29168;
                                                float _29187 = ((_29182 == 0.0f) || (_29168 == 0.0f)) ? 0.0f : _29183;
                                                precise float _29189 = _29177 * _29171;
                                                bool _29191 = _29171 == 0.0f;
                                                float _29193 = ((_29177 == 0.0f) || _29191) ? 0.0f : _29189;
                                                precise float _29194 = _29187 * _29171;
                                                float _29197 = ((_29187 == 0.0f) || _29191) ? 0.0f : _29194;
                                                float _29198 = asfloat((1u == (1u & _29158)) ? 3212836864u : 1065353216u);
                                                precise float _29199 = _29198 * _29180;
                                                float _29203 = ((_29198 == 0.0f) || (_29180 == 0.0f)) ? 0.0f : _29199;
                                                precise float _29205 = _29193 * _29193;
                                                precise float _29208 = _29203 * _29171;
                                                float _29211 = ((_29203 == 0.0f) || _29191) ? 0.0f : _29208;
                                                float _29214 = mad(_29211, _29211, mad(_29197, _29197, (_29193 == 0.0f) ? 0.0f : _29205));
                                                _29219 = asuint(_29214);
                                                _29220 = asuint(_29211);
                                                _29221 = asuint(clamp(sqrt(_29214), 0.0f, 1.0f));
                                                _29222 = asuint(_29203);
                                                _29223 = asuint(_29180);
                                                _29224 = _29169;
                                            }
                                            else
                                            {
                                                _29219 = _29006;
                                                _29220 = _29007;
                                                _29221 = 1065353216u;
                                                _29222 = _29128;
                                                _29223 = _29008;
                                                _29224 = _29009;
                                            }
                                            uint _31324;
                                            if (_29129)
                                            {
                                                _31324 = _29221;
                                            }
                                            else
                                            {
                                                uint _29229 = asuint(asfloat(table_lists.Load<uint>((_29016 >> 2u) * 4 + 0)));
                                                uint _29230 = min(_29229, NULL_SLOT);
                                                uint _29239 = asuint(asfloat(view_shifts.Load<uint>((min((min(_29229, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                                                float _29240 = asfloat(_29220);
                                                precise float _29241 = 1.0f - _29240;
                                                float _29242 = asfloat(_29219);
                                                precise float _29243 = _29241 - _29242;
                                                uint _29244 = _29223 * 116u;
                                                uint _29245 = _29244 + 12u;
                                                uint _29246 = _29245 + _29239;
                                                uint _29255 = _29244 + 24u;
                                                uint _29256 = _29255 + _29239;
                                                uint _29264 = asuint(asfloat(heap_ByteAddressBuffer(_29230).Load<uint>((min(((_29256 < _29239) ? _29255 : _29256), 2147483584u) >> 2u) * 4 + 0)));
                                                uint _29265 = asuint(asfloat(heap_ByteAddressBuffer(_29230).Load<uint>((min(((_29246 < _29239) ? _29245 : _29246), 2147483584u) >> 2u) * 4 + 0))) << 5u;
                                                bool _29266 = int(0u) > int(_29264);
                                                uint _29415;
                                                uint _29416;
                                                uint _29417;
                                                uint _29418;
                                                uint _29419;
                                                if (_29266)
                                                {
                                                    uint _29268 = min((_29265 >> 5u), TITLE_LIMIT);
                                                    uint _29269 = min(_29268, NULL_SLOT);
                                                    uint _29273 = min((min(_29268, 2097151u) << 2u), 2147483584u);
                                                    uint _29280 = min(asuint(asfloat(view_shifts.Load<uint>((_29273 >> 2u) * 4 + 0))), 2147483584u) >> 2u;
                                                    float2 _29287 = asfloat(uint2(heap_ByteAddressBuffer(NonUniformResourceIndex(_29269)).Load<uint>(_29280 * 4 + 0), heap_ByteAddressBuffer(NonUniformResourceIndex(_29269)).Load<uint>((_29280 + 1u) * 4 + 0)));
                                                    uint _29294 = ((asuint(_29287.x) << 4u) & 2097136u) | 12u;
                                                    uint _29296 = (_29011 << 2u) + _29294;
                                                    uint _29301 = asuint(asfloat(view_shifts.Load<uint>((_29273 >> 2u) * 4 + 0)));
                                                    uint _29302 = _29296 + _29301;
                                                    uint _29310 = asuint(asfloat(heap_ByteAddressBuffer(NonUniformResourceIndex(_29269)).Load<uint>((min(((_29302 < _29301) ? _29296 : _29302), 2147483584u) >> 2u) * 4 + 0)));
                                                    uint _29317 = asuint(asfloat(view_shifts.Load<uint>((_29273 >> 2u) * 4 + 0)));
                                                    uint _29318 = 12u + (32752u & (_29310 >> 17u));
                                                    uint _29319 = _29318 + _29317;
                                                    uint _29323 = min(((_29319 < _29317) ? _29318 : _29319), 2147483584u) >> 2u;
                                                    float2 _29330 = asfloat(uint2(heap_ByteAddressBuffer(NonUniformResourceIndex(_29269)).Load<uint>(_29323 * 4 + 0), heap_ByteAddressBuffer(NonUniformResourceIndex(_29269)).Load<uint>((_29323 + 1u) * 4 + 0)));
                                                    uint _29343 = (_29294 + (asuint(_29287.y) << 2u)) + ((((asuint(_29330.x) << 2u) & 65536u) | (65535u & asuint(_29330.y))) << 1u);
                                                    uint _29345 = _29343 + (254u & (_29310 << 1u));
                                                    uint _29346 = 2147483644u & _29345;
                                                    uint _29351 = asuint(asfloat(view_shifts.Load<uint>((_29273 >> 2u) * 4 + 0)));
                                                    uint _29352 = _29346 + _29351;
                                                    uint _29360 = asuint(asfloat(heap_ByteAddressBuffer(NonUniformResourceIndex(_29269)).Load<uint>((min(((_29352 < _29351) ? _29346 : _29352), 2147483584u) >> 2u) * 4 + 0)));
                                                    uint _29367 = _29343 + (254u & (_29310 >> 6u));
                                                    uint _29370 = 2147483644u & _29367;
                                                    uint _29375 = asuint(asfloat(view_shifts.Load<uint>((_29273 >> 2u) * 4 + 0)));
                                                    uint _29376 = _29370 + _29375;
                                                    uint _29384 = asuint(asfloat(heap_ByteAddressBuffer(NonUniformResourceIndex(_29269)).Load<uint>((min(((_29376 < _29375) ? _29370 : _29376), 2147483584u) >> 2u) * 4 + 0)));
                                                    uint _29391 = _29343 + (254u & (_29310 >> 13u));
                                                    uint _29393 = 2147483644u & _29391;
                                                    uint _29399 = asuint(asfloat(view_shifts.Load<uint>((_29273 >> 2u) * 4 + 0)));
                                                    uint _29400 = _29393 + _29399;
                                                    uint _29408 = asuint(asfloat(heap_ByteAddressBuffer(NonUniformResourceIndex(_29269)).Load<uint>((min(((_29400 < _29399) ? _29393 : _29400), 2147483584u) >> 2u) * 4 + 0)));
                                                    uint _29411 = 65535u & _29408;
                                                    uint _29412 = 1u & (_29391 >> 1u);
                                                    _29415 = _29412;
                                                    _29416 = (1u == (1u & (_29345 >> 1u))) ? (_29360 >> 16u) : (65535u & _29360);
                                                    _29417 = (1u == _29412) ? (_29408 >> 16u) : _29411;
                                                    _29418 = (1u == (1u & (_29367 >> 1u))) ? (_29384 >> 16u) : (65535u & _29384);
                                                    _29419 = _29411;
                                                }
                                                else
                                                {
                                                    _29415 = _29265;
                                                    _29416 = _29264;
                                                    _29417 = _29224;
                                                    _29418 = _29010;
                                                    _29419 = _29011;
                                                }
                                                uint _29443;
                                                uint _29444;
                                                uint _29445;
                                                if (_29266)
                                                {
                                                    _29443 = _29416;
                                                    _29444 = _29417;
                                                    _29445 = _29418;
                                                }
                                                else
                                                {
                                                    uint _29423 = (2147483647u & _29416) + ((_29419 << 1u) + _29419);
                                                    uint _29426 = min(min((_29415 >> 5u), TITLE_LIMIT), NULL_SLOT);
                                                    _29443 = asuint(heap_Buffer_float4(NonUniformResourceIndex(_29426)).Load(min(_29423, 134217727u)).x);
                                                    _29444 = asuint(heap_Buffer_float4(NonUniformResourceIndex(_29426)).Load(min((2u + _29423), 134217727u)).x);
                                                    _29445 = asuint(heap_Buffer_float4(NonUniformResourceIndex(_29426)).Load(min((1u + _29423), 134217727u)).x);
                                                }
                                                uint _29450 = asuint(asfloat(table_lists.Load<uint>((_29016 >> 2u) * 4 + 0)));
                                                uint _29451 = min(_29450, NULL_SLOT);
                                                uint _29460 = asuint(asfloat(view_shifts.Load<uint>((min((min(_29450, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                                                uint _29462 = _29244 + 28u;
                                                uint _29463 = _29462 + _29460;
                                                uint _29467 = min(((_29463 < _29460) ? _29462 : _29463), 2147483584u) >> 2u;
                                                float2 _29474 = asfloat(uint2(heap_ByteAddressBuffer(_29451).Load<uint>(_29467 * 4 + 0), heap_ByteAddressBuffer(_29451).Load<uint>((_29467 + 1u) * 4 + 0)));
                                                uint _29476 = asuint(_29474.x);
                                                uint _29478 = asuint(_29474.y);
                                                uint _29484 = min(min(((_29222 << 5u) >> 5u), TITLE_LIMIT), NULL_SLOT);
                                                uint _29490 = asuint(heap_Buffer_float4(NonUniformResourceIndex(_29484)).Load(min((1u + ((_29443 + _29476) * _29478)), 134217727u)).x);
                                                uint _29493 = _29490 >> 9u;
                                                uint _29494 = _29490 >> 18u;
                                                float _29504 = float(510u & _29490);
                                                float _29506 = exp2(float(int((_29490 >> 27u) - 24u)));
                                                float _29508 = float(510u & _29493);
                                                float _29509 = float(510u & _29494);
                                                precise float _29511 = _29506 * _29243;
                                                float _29515 = ((_29506 == 0.0f) || (_29243 == 0.0f)) ? 0.0f : _29511;
                                                precise float _29518 = _29515 * _29504;
                                                bool _29519 = _29515 == 0.0f;
                                                float _29522 = (_29519 || (_29504 == 0.0f)) ? 0.0f : _29518;
                                                precise float _29523 = _29515 * _29508;
                                                float _29526 = (_29519 || (_29508 == 0.0f)) ? 0.0f : _29523;
                                                precise float _29528 = _29515 * _29509;
                                                float _29531 = (_29519 || (_29509 == 0.0f)) ? 0.0f : _29528;
                                                float _29532 = asfloat((1u == (1u & _29490)) ? 3212836864u : 1065353216u);
                                                precise float _29533 = _29522 * _29532;
                                                float _29538 = asfloat((1u == (1u & _29493)) ? 3212836864u : 1065353216u);
                                                precise float _29539 = _29526 * _29538;
                                                float _29544 = asfloat((1u == (1u & _29494)) ? 3212836864u : 1065353216u);
                                                precise float _29545 = _29531 * _29544;
                                                uint _29554 = asuint(heap_Buffer_float4(NonUniformResourceIndex(_29484)).Load(min((1u + ((_29445 + _29476) * _29478)), 134217727u)).x);
                                                uint _29557 = _29554 >> 18u;
                                                uint _29558 = _29554 >> 9u;
                                                float _29570 = exp2(float(int((_29554 >> 27u) - 24u)));
                                                float _29572 = float(510u & _29554);
                                                float _29573 = float(510u & _29558);
                                                float _29574 = float(510u & _29557);
                                                precise float _29575 = _29570 * _29240;
                                                float _29579 = ((_29570 == 0.0f) || (_29240 == 0.0f)) ? 0.0f : _29575;
                                                precise float _29582 = _29579 * _29572;
                                                bool _29583 = _29579 == 0.0f;
                                                precise float _29587 = _29579 * _29573;
                                                precise float _29592 = _29579 * _29574;
                                                uint _29606 = asuint(heap_Buffer_float4(NonUniformResourceIndex(_29484)).Load(min((1u + ((_29444 + _29476) * _29478)), 134217727u)).x);
                                                uint _29609 = _29606 >> 9u;
                                                uint _29610 = _29606 >> 18u;
                                                float _29613 = float(510u & _29606);
                                                float _29619 = float(510u & _29609);
                                                float _29622 = exp2(float(int((_29606 >> 27u) - 24u)));
                                                precise float _29626 = _29622 * _29242;
                                                float _29630 = ((_29622 == 0.0f) || (_29242 == 0.0f)) ? 0.0f : _29626;
                                                float _29631 = float(510u & _29610);
                                                precise float _29633 = _29630 * _29613;
                                                bool _29634 = _29630 == 0.0f;
                                                precise float _29638 = _29630 * _29619;
                                                precise float _29642 = _29630 * _29631;
                                                precise float _29652 = 20.0f * mad((_29634 || (_29613 == 0.0f)) ? 0.0f : _29633, asfloat((1u == (1u & _29606)) ? 3212836864u : 1065353216u), mad((_29583 || (_29572 == 0.0f)) ? 0.0f : _29582, asfloat((1u == (1u & _29554)) ? 3212836864u : 1065353216u), ((_29522 == 0.0f) || (_29532 == 0.0f)) ? 0.0f : _29533));
                                                precise float _29653 = 20.0f * mad((_29634 || (_29619 == 0.0f)) ? 0.0f : _29638, asfloat((1u == (1u & _29609)) ? 3212836864u : 1065353216u), mad((_29583 || (_29573 == 0.0f)) ? 0.0f : _29587, asfloat((1u == (1u & _29558)) ? 3212836864u : 1065353216u), ((_29526 == 0.0f) || (_29538 == 0.0f)) ? 0.0f : _29539));
                                                precise float _29654 = 20.0f * mad((_29634 || (_29631 == 0.0f)) ? 0.0f : _29642, asfloat((1u == (1u & _29610)) ? 3212836864u : 1065353216u), mad((_29583 || (_29574 == 0.0f)) ? 0.0f : _29592, asfloat((1u == (1u & _29557)) ? 3212836864u : 1065353216u), ((_29531 == 0.0f) || (_29544 == 0.0f)) ? 0.0f : _29545));
                                                precise float _29655 = _29652 * _29652;
                                                _31324 = asuint(clamp(sqrt(mad(_29654, _29654, mad(_29653, _29653, (_29652 == 0.0f) ? 0.0f : _29655))), 0.0f, 1.0f));
                                            }
                                            _31325 = _31324;
                                        }
                                        else
                                        {
                                            _31325 = 1065353216u;
                                        }
                                        _29663 = _31325;
                                    }
                                    else
                                    {
                                        _29663 = 0u;
                                    }
                                    _31320 = _29005;
                                    _31322 = (3u != (23u & asuint(asfloat(heap_ByteAddressBuffer(_29022).Load<uint>((min(((_29058 < _29031) ? _29047 : _29058), 2147483584u) >> 2u) * 4 + 0))))) ? _29663 : 0u;
                                }
                                else
                                {
                                    _31320 = _29005;
                                    _31322 = 0u;
                                }
                                _31321 = _31320;
                                _31323 = _31322;
                                _32279 = true;
                            }
                            else
                            {
                                _31321 = _914;
                                _31323 = _914;
                                _32279 = false;
                            }
                            _29668 = _31321;
                            _29669 = _31323;
                            _32256 = _32255;
                            _31223 = _32279;
                        }
                        else
                        {
                            _29668 = 0u;
                            _29669 = 0u;
                            _32256 = _32252;
                            _31223 = true;
                        }
                        uint _31319;
                        bool _32277;
                        if (_31223)
                        {
                            bool _29670 = !_22627;
                            float _29671 = asfloat(_29668);
                            precise float _29672 = _22583 * _29671;
                            uint _29678 = _29670 ? asuint(((_22583 == 0.0f) || (_29671 == 0.0f)) ? 0.0f : _29672) : _29668;
                            _31319 = _29670 ? uint(_22627 ? false : (uint(countbits(WaveActiveBallot(_22627 ? false : (asfloat(_29669) > asfloat(_29670 ? asuint((((1028443341u | _29678) & 2147483647u) == 0u) ? asfloat(1028443341u & _29678) : max(0.0500000007450580596923828125f, asfloat(_29678))) : _29668))).x) != 0u) != 0u)) : _22629;
                            _32277 = true;
                        }
                        else
                        {
                            _31319 = _914;
                            _32277 = false;
                        }
                        _29702 = _31319;
                        _32257 = _32256;
                        _31221 = _32277;
                    }
                    if (_31221)
                    {
                        precise float _29703 = 1.0f / _15284;
                        bool _29704 = 0.0f <= _22584;
                        precise float _29706 = _22585 * _29703;
                        uint4 _29711 = WaveActiveBallot(_29704);
                        uint _29713 = countbits(_29711.x);
                        uint _29730;
                        if (_29713 != 0u)
                        {
                            precise float _29717 = 1.0f / (((_22585 == 0.0f) || (_29703 == 0.0f)) ? 0.0f : _29706);
                            precise float _29719 = 1.0f / float(_29713 & 255u);
                            float _29722 = WaveActiveSum(asfloat(_29704 ? asuint(_29717) : 0u));
                            precise float _29723 = _29722 * _29719;
                            precise float _29728 = 1.0f / (((_29722 == 0.0f) || (_29719 == 0.0f)) ? 0.0f : _29723);
                            _29730 = asuint(_29728);
                        }
                        else
                        {
                            _29730 = 0u;
                        }
                        float _29735 = WaveActiveMin(0.0f);
                        uint _29736 = asuint(_29735);
                        bool _29744 = 0u == _29702;
                        precise float _29745 = 1.0f / ((((_29736 | 1065353216u) & 2147483647u) == 0u) ? asfloat(_29736 & 1065353216u) : max(_29735, 1.0f));
                        float _29748 = asfloat(_29730);
                        precise float _29749 = _29748 + _29748;
                        uint _29750 = asuint(_29749);
                        uint _29752 = (0.000244140625f <= _22631) ? _22553 : 0u;
                        uint _29755 = WaveReadLaneFirst(_29752);
                        float _29756 = asfloat(_29752);
                        uint _29758 = _29744 ? ((_22568 && (0u != _15641)) ? _29750 : _29730) : _29750;
                        float _29769 = (((1073741824u | _29758) & 2147483647u) == 0u) ? asfloat(1073741824u & _29758) : max(2.0f, asfloat(_29758));
                        uint4 _29772 = WaveActiveBallot(!(asfloat(_29755) == _29756));
                        precise float _29777 = _29745 * _29769;
                        bool _29783 = ((countbits(_29772.x) != 0u) ? 0u : 1u) != 0u;
                        uint _29785 = WaveReadLaneFirst(asuint(((_29745 == 0.0f) || (_29769 == 0.0f)) ? 0.0f : _29777));
                        heap_RWTexture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((min((((_97 + 352u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0))), NULL_SLOT))[uint2(_99, _143)] = asfloat(uint(mad(255.0f, sqrt(_29756), 0.5f))).xxxx;
                        uint _29832;
                        if (_29744)
                        {
                            bool _29819 = !(!(0.0f <= _22584));
                            uint _31318;
                            if (countbits(WaveActiveBallot(_29819).x) != 0u)
                            {
                                _31318 = (((countbits(WaveActiveBallot(_22558 ? false : _29819).x) != 0u) ? 0u : 1u) != 0u) ? 16u : 0u;
                            }
                            else
                            {
                                _31318 = 0u;
                            }
                            _29832 = _31318;
                        }
                        else
                        {
                            _29832 = 0u;
                        }
                        float _29853 = asfloat((_200 ? (_22568 ? false : _22639) : (_22568 ? false : (_22627 && _22639))) ? _29785 : asuint((((1069547520u | _29785) & 2147483647u) == 0u) ? asfloat(1069547520u & _29785) : max(1.5f, asfloat(_29785))));
                        precise float _29854 = 0.02083333395421504974365234375f * _29853;
                        heap_RWTexture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((_132 >> 2u) * 4 + 0))), NULL_SLOT))[uint2(_144, _146)] = asfloat((((((0.0f == _29756) && _29783) ? 128u : 0u) | ((0u != _29702) ? 2u : 0u)) | (((1.0f == _29756) && _29783) ? 32u : 0u)) | _29832).xxxx;
                        float _29864 = asfloat(_29783 ? 0u : asuint((_29853 == 0.0f) ? 0.0f : _29854));
                        heap_RWTexture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((min((((_97 + 288u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0))), NULL_SLOT))[uint2(_144, _146)] = float4(_29864, asfloat(_29783 ? 0u : 1065353216u), _29864, _29864);
                    }
                    _32258 = _32257;
                }
                else
                {
                    _32258 = _32252;
                }
                _32259 = _32258;
            }
            _31172 = _32259;
        }
        else
        {
            _31172 = _32248;
        }
        if (_31172)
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
