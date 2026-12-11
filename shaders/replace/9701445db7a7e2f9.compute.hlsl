// 9701445db7a7e2f9, compute: RTShadowTrace32TemporalHQ_OneOver4RPPFarOnly.
//
// The layer's translation of the console program, its walks left in, turned into HLSL
// (bindings restored as the translation makes them), with these changes, each marked where it is:
// - each walk of the console's ray-tracing structure (`// site N`) is a host ray query of the structure view
//   the walk reads (9701445db7a7e2f9.compute.views); the root load before it (header +48) is the constant 1, so the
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
// | 0 | far | 0x1cf8 | 0x2bf8 | scene0 | _3729 (v29) | _3765 (v39) | asfloat(1166016512u) | 65535u > v42 (0x2b1c) | _7270 v35 BaryJ _7271 v36 CommittedTOrEntry _7272 v37 BaryI _7273 v38 Hit _7274 v41 Instance _7275 v42 count _7276 scratch | Contribution, Base, Geometry, Base, Primitive |
// | 1 | far | 0x7228 | 0x8110 | scene0 | _15329 (v7) | _15364 (v29) | asfloat(1166016512u) | 65535u > v32 (0x8034) | _18823 v25 CommittedTOrEntry _18824 v26 BaryJ _18825 v27 BaryI _18826 v28 Hit _18827 v31 Instance _18828 v32 count _18829 scratch | Contribution, Base, Geometry, Base, Primitive |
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

static uint _189;
static bool _24534;

static const uint _71[52] = { 0u, 0u, 1u, 1u, 0u, 1u, 1u, 0u, 3212902400u, 3214868480u, 3214868480u, 3214868480u, 3214868480u, 3214868480u, 3214868480u, 3214868480u, 3214868480u, 3214868480u, 3214868480u, 3214868480u, 3214868480u, 3214868480u, 3214868480u, 3214868480u, 3214868480u, 3214868480u, 3214868480u, 3214868480u, 3214868480u, 3214868480u, 3214868480u, 3214868480u, 3214868480u, 3214868480u, 3214868480u, 3214868480u, 3214868480u, 3214868480u, 3214868480u, 3214868480u, 3214868480u, 3214868480u, 3214868480u, 3214868480u, 3214868480u, 3214868480u, 3214868480u, 3214868480u, 3214868480u, 3214868480u, 3214868480u, 3214868480u };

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

// The host top levels of the structure views (9701445db7a7e2f9.compute.views).
RaytracingAccelerationStructure scene0 : register(t248, space1); // table at root parameter 1, dword 8 (+0x20): sites 0, 1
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

groupshared uint _77[512];

uint spvPackHalf2x16(float2 value)
{
    uint2 Packed = f32tof16(value);
    return Packed.x | (Packed.y << 16);
}

float2 spvUnpackHalf2x16(uint value)
{
    return f16tof32(uint2(value & 0xffff, value >> 16));
}

// The candidate body of site 0 (console C 0x27b0 .. J 0x29ec): the walk's, as the translation has it,
// with what it reads of the walk from the query (header). Arguments: a0 _164, a1 _1897, a2 _3699, a3 _1895, a4 _3698, a5 _1907, a6 _3700, a7 _64.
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
        float b22 = mad(cand_t, a1, asfloat(a2));
        float b23 = mad(cand_t, a3, asfloat(a4));
        uint b24 = (b13 * 116u) + 84u;
        uint b25 = b24 + b21;
        uint b26 = asuint(asfloat(cand_instance_id));
        uint b27 = ((b26 >> 10u) & 8191u) * 68u;
        uint b28 = b27 + 48u;
        uint b29 = asuint(asfloat(table_lists.Load<uint>((min((((a0 + 32u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
        uint b30 = min(b29, NULL_SLOT);
        uint b31 = asuint(asfloat(view_shifts.Load<uint>((min((min(b29, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
        uint b32 = b27 + 60u;
        uint b33 = b28 + b31;
        uint b34 = b32 + b31;
        float b35 = mad(cand_t, a5, asfloat(a6));
        uint b36 = ((asuint(asfloat(heap_ByteAddressBuffer(b30).Load<uint>((min(((b34 < b31) ? b32 : b34), 2147483584u) >> 2u) * 4 + 0))) >> 16u) + (1023u & b26)) << 5u;
        uint b37 = asuint(asfloat(table_lists.Load<uint>((min((((a0 + 672u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
        uint b38 = min(b37, NULL_SLOT);
        uint b39 = asuint(asfloat(view_shifts.Load<uint>((min((min(b37, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
        uint b40 = b36 + b39;
        uint b41 = b36 + 4u;
        uint b42 = b41 + b39;
        uint b43 = b36 + 8u;
        uint b44 = b43 + b39;
        uint b45 = b36 + 12u;
        uint b46 = b45 + b39;
        uint b47 = b36 + 16u;
        uint b48 = b47 + b39;
        uint b49 = b36 + 20u;
        uint b50 = b49 + b39;
        uint b51 = b36 + 24u;
        uint b52 = b51 + b39;
        uint b53 = b36 + 28u;
        uint b54 = b53 + b39;
        float4 b55 = heap_Texture2D_float4(NonUniformResourceIndex(min(min(((asuint(asfloat(heap_ByteAddressBuffer(b30).Load<uint>((min(((b33 < b31) ? b28 : b33), 2147483584u) >> 2u) * 4 + 0))) << 5u) >> 5u), TITLE_LIMIT), NULL_SLOT))).SampleLevel(a7, float2(mad(asfloat(heap_ByteAddressBuffer(b38).Load<uint>((min(((b40 < b39) ? b36 : b40), 2147483584u) >> 2u) * 4 + 0)), b23, mad(asfloat(heap_ByteAddressBuffer(b38).Load<uint>((min(((b42 < b39) ? b41 : b42), 2147483584u) >> 2u) * 4 + 0)), b22, mad(asfloat(heap_ByteAddressBuffer(b38).Load<uint>((min(((b44 < b39) ? b43 : b44), 2147483584u) >> 2u) * 4 + 0)), b35, asfloat(heap_ByteAddressBuffer(b38).Load<uint>((min(((b46 < b39) ? b45 : b46), 2147483584u) >> 2u) * 4 + 0))))), mad(asfloat(heap_ByteAddressBuffer(b38).Load<uint>((min(((b48 < b39) ? b47 : b48), 2147483584u) >> 2u) * 4 + 0)), b23, mad(asfloat(heap_ByteAddressBuffer(b38).Load<uint>((min(((b50 < b39) ? b49 : b50), 2147483584u) >> 2u) * 4 + 0)), b22, mad(asfloat(heap_ByteAddressBuffer(b38).Load<uint>((min(((b52 < b39) ? b51 : b52), 2147483584u) >> 2u) * 4 + 0)), b35, asfloat(heap_ByteAddressBuffer(b38).Load<uint>((min(((b54 < b39) ? b53 : b54), 2147483584u) >> 2u) * 4 + 0)))))), 0.0f);
        uint b56 = asuint(b55.x);
        uint b66 = asuint(b55.y);
        uint b76 = ((uint(asuint16(float16_t(asfloat(b56)))) | (uint(asuint16(float16_t(asfloat(b66)))) << 16u)) >> 16u) & 65535u;
        b18 = (true && (true && (true && (spvUnpackHalf2x16(b76).x >= asfloat(heap_ByteAddressBuffer(b20).Load<uint>((min(((b25 < b21) ? b24 : b25), 2147483584u) >> 2u) * 4 + 0)))))) ? 4294967295u : 0u;
    }
    return 4294967295u == b18;
}

// The candidate body of site 1 (console C 0x7cf0 .. J 0x7f04): the walk's, as the translation has it,
// with what it reads of the walk from the query (header). Arguments: a0 _15303, a1 _13562, a2 _15297, a3 _13575, a4 _15298, a5 _164, a6 _13564, a7 _15299, a8 _64.
bool site1_commits(float cand_t, uint cand_instance_id, uint cand_contribution, uint cand_geometry, uint a0, float a1, uint a2, float a3, uint a4, uint a5, float a6, uint a7, SamplerState a8)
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
    uint b4 = b3 + (16383u & asuint(asfloat(b2)));
    uint b5 = b4 * 116u;
    uint b6 = b5 + 4u;
    uint b7 = asuint(asfloat(table_lists.Load<uint>((a0 >> 2u) * 4 + 0)));
    uint b8 = asuint(asfloat(view_shifts.Load<uint>((min((min(b7, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
    uint b9 = b6 + b8;
    uint b10 = min(b7, NULL_SLOT);
    bool b11 = 0u == (32u & asuint(asfloat(heap_ByteAddressBuffer(b10).Load<uint>((min(((b9 < b8) ? b6 : b9), 2147483584u) >> 2u) * 4 + 0))));
    uint b12;
    if (b11)
    {
        uint b13 = asuint(asfloat(table_lists.Load<uint>((a0 >> 2u) * 4 + 0)));
        uint b14 = asuint(asfloat(view_shifts.Load<uint>((min((min(b13, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
        uint b15 = b5 + b14;
        uint b16 = min(b13, NULL_SLOT);
        b12 = (true && (true && (true && (3u == (7u & asuint(asfloat(heap_ByteAddressBuffer(b16).Load<uint>((min(((b15 < b14) ? b5 : b15), 2147483584u) >> 2u) * 4 + 0)))))))) ? 4294967295u : 0u;
    }
    else
    {
        b12 = b4;
    }
    uint b17;
    if (b11)
    {
        b17 = b12;
    }
    else
    {
        float b18 = mad(cand_t, a1, asfloat(a2));
        uint b19 = asuint(asfloat(cand_instance_id));
        float b20 = mad(cand_t, a3, asfloat(a4));
        uint b21 = ((b19 >> 10u) & 8191u) * 68u;
        uint b22 = b21 + 60u;
        uint b23 = b21 + 48u;
        uint b24 = asuint(asfloat(table_lists.Load<uint>((min((((a5 + 32u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
        uint b25 = min(b24, NULL_SLOT);
        uint b26 = asuint(asfloat(view_shifts.Load<uint>((min((min(b24, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
        uint b27 = b22 + b26;
        uint b28 = b23 + b26;
        float b29 = mad(cand_t, a6, asfloat(a7));
        uint b30 = ((asuint(asfloat(heap_ByteAddressBuffer(b25).Load<uint>((min(((b27 < b26) ? b22 : b27), 2147483584u) >> 2u) * 4 + 0))) >> 16u) + (1023u & b19)) << 5u;
        uint b31 = asuint(asfloat(table_lists.Load<uint>((min((((a5 + 672u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
        uint b32 = min(b31, NULL_SLOT);
        uint b33 = asuint(asfloat(view_shifts.Load<uint>((min((min(b31, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
        uint b34 = b30 + b33;
        uint b35 = b30 + 4u;
        uint b36 = b35 + b33;
        uint b37 = b30 + 8u;
        uint b38 = b37 + b33;
        uint b39 = b30 + 12u;
        uint b40 = b39 + b33;
        uint b41 = b30 + 16u;
        uint b42 = b41 + b33;
        uint b43 = b30 + 20u;
        uint b44 = b43 + b33;
        uint b45 = b30 + 24u;
        uint b46 = b45 + b33;
        uint b47 = b30 + 28u;
        uint b48 = b47 + b33;
        float4 b49 = heap_Texture2D_float4(NonUniformResourceIndex(min(min(((asuint(asfloat(heap_ByteAddressBuffer(b25).Load<uint>((min(((b28 < b26) ? b23 : b28), 2147483584u) >> 2u) * 4 + 0))) << 5u) >> 5u), TITLE_LIMIT), NULL_SLOT))).SampleLevel(a8, float2(mad(asfloat(heap_ByteAddressBuffer(b32).Load<uint>((min(((b34 < b33) ? b30 : b34), 2147483584u) >> 2u) * 4 + 0)), b18, mad(asfloat(heap_ByteAddressBuffer(b32).Load<uint>((min(((b36 < b33) ? b35 : b36), 2147483584u) >> 2u) * 4 + 0)), b20, mad(asfloat(heap_ByteAddressBuffer(b32).Load<uint>((min(((b38 < b33) ? b37 : b38), 2147483584u) >> 2u) * 4 + 0)), b29, asfloat(heap_ByteAddressBuffer(b32).Load<uint>((min(((b40 < b33) ? b39 : b40), 2147483584u) >> 2u) * 4 + 0))))), mad(asfloat(heap_ByteAddressBuffer(b32).Load<uint>((min(((b42 < b33) ? b41 : b42), 2147483584u) >> 2u) * 4 + 0)), b18, mad(asfloat(heap_ByteAddressBuffer(b32).Load<uint>((min(((b44 < b33) ? b43 : b44), 2147483584u) >> 2u) * 4 + 0)), b20, mad(asfloat(heap_ByteAddressBuffer(b32).Load<uint>((min(((b46 < b33) ? b45 : b46), 2147483584u) >> 2u) * 4 + 0)), b29, asfloat(heap_ByteAddressBuffer(b32).Load<uint>((min(((b48 < b33) ? b47 : b48), 2147483584u) >> 2u) * 4 + 0)))))), 0.0f);
        uint b50 = asuint(b49.x);
        uint b60 = asuint(b49.y);
        uint b70 = (b12 * 116u) + 84u;
        uint b71 = asuint(asfloat(table_lists.Load<uint>((a0 >> 2u) * 4 + 0)));
        uint b72 = asuint(asfloat(view_shifts.Load<uint>((min((min(b71, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
        uint b73 = b70 + b72;
        uint b74 = min(b71, NULL_SLOT);
        uint b75 = ((uint(asuint16(float16_t(asfloat(b50)))) | (uint(asuint16(float16_t(asfloat(b60)))) << 16u)) >> 16u) & 65535u;
        b17 = (true && (true && (true && (spvUnpackHalf2x16(b75).x >= asfloat(heap_ByteAddressBuffer(b74).Load<uint>((min(((b73 < b72) ? b70 : b73), 2147483584u) >> 2u) * 4 + 0)))))) ? 4294967295u : 0u;
    }
    return 4294967295u == b17;
}

void comp_main()
{
    uint _88 = WaveReadLaneFirst(gl_LocalInvocationIndex);
    uint _93 = (_88 & 4294967264u) + WaveGetLaneIndex();
    uint _94 = _93 % 8u;
    uint _97 = (_93 / 8u) % 4u;
    uint4 _103 = asuint(_58_m0[1u]);
    uint _104 = _103.y;
    uint _106 = (gl_WorkGroupID.x << 3u) + _94;
    uint _114 = min((((_104 + 320u) >> 5u) << 2u), 2147483584u);
    uint _128 = (gl_WorkGroupID.y << 2u) + _97;
    uint _131 = (_106 >> 2u) & 536870911u;
    uint _134 = (_128 >> 2u) & 536870911u;
    uint _139 = min((((_104 + 96u) >> 5u) << 2u), 2147483584u);
    uint _144 = asuint(asfloat(table_lists.Load<uint>((_139 >> 2u) * 4 + 0)));
    uint _145 = min(_144, NULL_SLOT);
    uint _156 = asuint(asfloat(view_shifts.Load<uint>((min((min(_144, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
    uint _157 = _106 << 1u;
    uint _158 = _128 << 1u;
    float4 _159 = heap_RWTexture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((_114 >> 2u) * 4 + 0))), NULL_SLOT))[uint2(_131, _134)].xxxx;
    uint _164 = _103.x;
    uint _169 = min((((_164 + 2240u) >> 5u) << 2u), 2147483584u);
    uint _174 = asuint(asfloat(table_lists.Load<uint>((_169 >> 2u) * 4 + 0)));
    bool _178 = (_174 >> 31u) != 0u;
    uint _183 = min((_178 ? HEAP_VIEW_SLOT : _174), NULL_SLOT);
    uint _197 = 72u + _156;
    float _205 = asfloat(heap_ByteAddressBuffer(_145).Load<uint>((min(((_197 < _156) ? 72u : _197), 2147483584u) >> 2u) * 4 + 0));
    uint _206 = 76u + _156;
    float _214 = asfloat(heap_ByteAddressBuffer(_145).Load<uint>((min(((_206 < _156) ? 76u : _206), 2147483584u) >> 2u) * 4 + 0));
    uint _215 = 80u + _156;
    float _223 = asfloat(heap_ByteAddressBuffer(_145).Load<uint>((min(((_215 < _156) ? 80u : _215), 2147483584u) >> 2u) * 4 + 0));
    uint _226 = (0u == (2u & asuint(_159.x))) ? asuint(asfloat(uint4(_189, _189, _189, heap_ByteAddressBuffer(_183).Load<uint>(((min(((_178 ? (_174 << 4u) : 0u) + 208u), 2147483584u) >> 2u) + 3u) * 4 + 0))).w) : 0u;
    uint _228 = ((_97 << 3u) + _94) + _226;
    uint _231 = ((3u & _228) << 3u) + 44336u;
    uint _234 = (_231 - 44336u) >> 2u;
    uint _240 = _71[(_234 > 51u) ? 51u : _234];
    uint _243 = ((_231 + 4u) - 44336u) >> 2u;
    uint _247 = _71[(_243 > 51u) ? 51u : _243];
    uint _248 = _240 + _157;
    uint _249 = _247 + _158;
    float _250 = float(_248);
    float _251 = float(_249);
    precise float _252 = 0.5f + _250;
    precise float _254 = 0.5f + _251;
    precise float _255 = _214 * _252;
    precise float _256 = _223 * _254;
    uint _266 = _103.w;
    uint4 _269 = asuint(_58_m0[2u]);
    uint _270 = _269.x;
    uint _271 = _269.y;
    if (!((0.0f > _255) || ((1.0f <= _255) || ((0.0f > _256) || (1.0f <= _256)))))
    {
        uint _276 = min((((_104 + 192u) >> 5u) << 2u), 2147483584u);
        uint _290 = min((((_164 + 800u) >> 5u) << 2u), 2147483584u);
        uint _303 = asuint(asfloat(table_lists.Load<uint>((_139 >> 2u) * 4 + 0)));
        uint _304 = min(_303, NULL_SLOT);
        uint _313 = asuint(asfloat(view_shifts.Load<uint>((min((min(_303, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
        uint _314 = 4u + _313;
        float _321 = asfloat(heap_ByteAddressBuffer(_304).Load<uint>((min(((_314 < _313) ? 4u : _314), 2147483584u) >> 2u) * 4 + 0));
        uint _322 = 8u + _313;
        float _329 = asfloat(heap_ByteAddressBuffer(_304).Load<uint>((min(((_322 < _313) ? 8u : _322), 2147483584u) >> 2u) * 4 + 0));
        uint _330 = 12u + _313;
        float4 _339 = heap_Texture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((_276 >> 2u) * 4 + 0))), NULL_SLOT)).Load(int3(uint2(_248, _249), 0u));
        float _341 = _339.x;
        uint _345 = asuint(heap_Texture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((_290 >> 2u) * 4 + 0))), NULL_SLOT)).Load(int3(uint2(_248, _249), 0u)).y);
        precise float _346 = asfloat(heap_ByteAddressBuffer(_304).Load<uint>((min(((_330 < _313) ? 12u : _330), 2147483584u) >> 2u) * 4 + 0)) + 1.0f;
        precise float _348 = _346 - _341;
        precise float _354 = 1.0f / _348;
        precise float _359 = _329 * _354;
        bool _360 = _329 == 0.0f;
        float _363 = (_360 || (_354 == 0.0f)) ? 0.0f : _359;
        precise float _366 = (-0.0f) - _363;
        float _368 = ((1u == (3u & _345)) || ((2u == (7u & _345)) || (1u == (1u & (_345 >> 6u))))) ? _366 : _363;
        uint _369 = asuint(_368);
        bool _370 = 0.0f == _341;
        bool _24519;
        bool _25131;
        if (_370)
        {
            uint _376 = min(asuint(asfloat(table_lists.Load<uint>((_276 >> 2u) * 4 + 0))), NULL_SLOT);
            uint _379 = 4294967294u & _248;
            uint _381 = 1u | _248;
            uint _382 = 4294967294u & _249;
            uint _383 = 1u | _249;
            float4 _384 = heap_Texture2D_float4(_376).Load(int3(uint2(_381, _382), 0u));
            float _386 = _384.x;
            float4 _388 = heap_Texture2D_float4(_376).Load(int3(uint2(_379, _382), 0u));
            float _390 = _388.x;
            float4 _392 = heap_Texture2D_float4(_376).Load(int3(uint2(_379, _383), 0u));
            float _394 = _392.x;
            float4 _396 = heap_Texture2D_float4(_376).Load(int3(uint2(_381, _383), 0u));
            float _398 = _396.x;
            bool _400 = _386 > _390;
            uint _401 = _400 ? asuint(_386) : asuint(_390);
            bool _404 = _394 > asfloat(_401);
            uint _405 = _404 ? asuint(_394) : _401;
            bool _408 = _398 > asfloat(_405);
            uint _409 = _408 ? 3u : (_404 ? 2u : uint(_400));
            uint _413 = (_409 & 1u) | _379;
            uint _414 = (_409 >> 1u) | _382;
            bool _416 = 0.0f == asfloat(_408 ? asuint(_398) : _405);
            uint _428;
            if (_416)
            {
                heap_RWTexture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((_114 >> 2u) * 4 + 0))), NULL_SLOT))[uint2(_131, _134)] = 0.0f.xxxx;
                _428 = 0u;
            }
            else
            {
                _428 = asuint(_346);
            }
            bool _24521;
            bool _25130;
            if (_416)
            {
                _25130 = false;
                _24521 = true;
            }
            else
            {
                uint _450 = asuint(heap_Texture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((_290 >> 2u) * 4 + 0))), NULL_SLOT)).Load(int3(uint2(_413, _414), 0u)).y);
                uint _457 = asuint(asfloat(table_lists.Load<uint>((_169 >> 2u) * 4 + 0)));
                bool _459 = (_457 >> 31u) != 0u;
                uint _463 = min((_459 ? HEAP_VIEW_SLOT : _457), NULL_SLOT);
                float _470 = asfloat(heap_ByteAddressBuffer(_463).Load<uint>((min(((_459 ? (_457 << 4u) : 0u) + 208u), 2147483584u) >> 2u) * 4 + 0));
                uint _477 = ((3u & (1u + _228)) << 3u) + 44336u;
                uint _478 = ((3u & (2u + _228)) << 3u) + 44336u;
                uint _482 = ((3u & (4294967295u + _228)) << 3u) + 44336u;
                uint _484 = (_477 - 44336u) >> 2u;
                uint _488 = _71[(_484 > 51u) ? 51u : _484];
                uint _491 = ((_477 + 4u) - 44336u) >> 2u;
                uint _495 = _71[(_491 > 51u) ? 51u : _491];
                uint _497 = (_478 - 44336u) >> 2u;
                uint _501 = _71[(_497 > 51u) ? 51u : _497];
                uint _504 = ((_478 + 4u) - 44336u) >> 2u;
                uint _508 = _71[(_504 > 51u) ? 51u : _504];
                uint _510 = (_482 - 44336u) >> 2u;
                uint _514 = _71[(_510 > 51u) ? 51u : _510];
                uint _517 = ((_482 + 4u) - 44336u) >> 2u;
                uint _521 = _71[(_517 > 51u) ? 51u : _517];
                float _522 = float(_413);
                float _523 = float(_414);
                precise float _524 = 0.5f + _522;
                precise float _525 = 0.5f + _523;
                precise float _526 = _214 * _524;
                float _530 = ((_214 == 0.0f) || (_524 == 0.0f)) ? 0.0f : _526;
                precise float _531 = _223 * _525;
                float _535 = ((_223 == 0.0f) || (_525 == 0.0f)) ? 0.0f : _531;
                precise float _542 = asfloat(_428) - heap_Texture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((_276 >> 2u) * 4 + 0))), NULL_SLOT)).Load(int3(uint2(_413, _414), 0u)).x;
                uint _545 = _488 + _157;
                precise float _546 = 1.0f / _542;
                uint _549 = _508 + _158;
                uint _550 = _501 + _157;
                uint _551 = _495 + _158;
                uint _553 = _521 + _158;
                precise float _554 = _329 * _546;
                float _557 = (_360 || (_546 == 0.0f)) ? 0.0f : _554;
                precise float _560 = (-0.0f) - _557;
                float _561 = ((1u == (3u & _450)) || ((1u == (1u & (_450 >> 6u))) || (2u == (7u & _450)))) ? _560 : _557;
                uint _562 = asuint(_561);
                uint _563 = _514 + _157;
                float _564 = abs(_561);
                precise float _565 = _564 + _564;
                uint _566 = 2147483647u & _562;
                bool _568 = 0.0f > _561;
                precise float _569 = _470 * _565;
                bool _571 = _565 == 0.0f;
                float _573 = ((_470 == 0.0f) || _571) ? 0.0f : _569;
                uint _949;
                if (_568)
                {
                    float4 _587 = heap_Texture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((min((((_104 + 256u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0))), NULL_SLOT)).Load(int3(uint2(_413, _414), 0u));
                    float _591 = mad(_223, _587.y, _535);
                    uint _592 = asuint(_591);
                    float _593 = mad(_214, _587.x, _530);
                    uint _594 = asuint(_593);
                    float _598 = mad(_593, 2.0f, -1.0f);
                    bool _600 = abs(mad(_591, 2.0f, -1.0f)) < 1.0f;
                    bool _602 = abs(_598) < 1.0f;
                    precise float _603 = _591 + _591;
                    uint _942;
                    if (_600 ? (!_602) : true)
                    {
                        _942 = 0u;
                    }
                    else
                    {
                        uint _614 = asuint(asfloat(table_lists.Load<uint>((min(((_104 >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                        uint _615 = min(_614, NULL_SLOT);
                        uint _624 = asuint(asfloat(view_shifts.Load<uint>((min((min(_614, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                        precise float _638 = 1.0f - _603;
                        float _639 = mad(_535, -2.0f, 1.0f);
                        uint _643 = WaveGetLaneIndex() & 4294967292u;
                        float _653 = asfloat(QuadReadLaneAt(_594, 0u));
                        float _654 = asfloat(QuadReadLaneAt(_592, 0u));
                        precise float _659 = asfloat(QuadReadLaneAt(_594, 1u)) - _653;
                        precise float _660 = asfloat(QuadReadLaneAt(_594, 2u)) - _653;
                        precise float _661 = asfloat(QuadReadLaneAt(_592, 1u)) - _654;
                        precise float _662 = asfloat(QuadReadLaneAt(_592, 2u)) - _654;
                        uint _675 = asuint(asfloat(table_lists.Load<uint>((_169 >> 2u) * 4 + 0)));
                        bool _677 = (_675 >> 31u) != 0u;
                        uint _680 = _677 ? (_675 << 4u) : 0u;
                        uint _681 = min((_677 ? HEAP_VIEW_SLOT : _675), NULL_SLOT);
                        uint _684 = min(_680, 2147483584u) >> 2u;
                        float3 _695 = asfloat(uint3(heap_ByteAddressBuffer(_681).Load<uint>(_684 * 4 + 0), heap_ByteAddressBuffer(_681).Load<uint>((_684 + 1u) * 4 + 0), heap_ByteAddressBuffer(_681).Load<uint>((_684 + 2u) * 4 + 0)));
                        uint _702 = min((_680 + 16u), 2147483584u) >> 2u;
                        float3 _712 = asfloat(uint3(heap_ByteAddressBuffer(_681).Load<uint>(_702 * 4 + 0), heap_ByteAddressBuffer(_681).Load<uint>((_702 + 1u) * 4 + 0), heap_ByteAddressBuffer(_681).Load<uint>((_702 + 2u) * 4 + 0)));
                        uint _719 = min((_680 + 32u), 2147483584u) >> 2u;
                        float3 _729 = asfloat(uint3(heap_ByteAddressBuffer(_681).Load<uint>(_719 * 4 + 0), heap_ByteAddressBuffer(_681).Load<uint>((_719 + 1u) * 4 + 0), heap_ByteAddressBuffer(_681).Load<uint>((_719 + 2u) * 4 + 0)));
                        uint _736 = min((_680 + 48u), 2147483584u) >> 2u;
                        float3 _746 = asfloat(uint3(heap_ByteAddressBuffer(_681).Load<uint>(_736 * 4 + 0), heap_ByteAddressBuffer(_681).Load<uint>((_736 + 1u) * 4 + 0), heap_ByteAddressBuffer(_681).Load<uint>((_736 + 2u) * 4 + 0)));
                        uint _754 = asuint(asfloat(table_lists.Load<uint>((_139 >> 2u) * 4 + 0)));
                        uint _755 = min(_754, NULL_SLOT);
                        uint _764 = asuint(asfloat(view_shifts.Load<uint>((min((min(_754, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                        uint _765 = 16u + _764;
                        uint _773 = 20u + _764;
                        uint _782 = 24u + _764;
                        uint _791 = 28u + _764;
                        uint _800 = 32u + _764;
                        uint _808 = 36u + _764;
                        uint _817 = 40u + _764;
                        uint _826 = 44u + _764;
                        uint _835 = 48u + _764;
                        float _843 = mad(_530, 2.0f, -1.0f);
                        float _849 = mad(_712.x, _598, mad(_712.y, _638, _712.z));
                        uint _850 = 272u + _624;
                        uint _859 = 276u + _624;
                        float _867 = asfloat(heap_ByteAddressBuffer(_615).Load<uint>((min(((_859 < _624) ? 276u : _859), 2147483584u) >> 2u) * 4 + 0));
                        uint _868 = 280u + _624;
                        float _877 = mad(_695.x, _598, mad(_695.y, _638, _695.z));
                        float _881 = mad(_729.x, _598, mad(_729.y, _638, _729.z));
                        float _883 = abs(heap_Texture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((min((((_104 + 224u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0))), NULL_SLOT)).SampleGrad(_61, float2(_593, _591), float2(_659, _661), float2(_660, _662)).x);
                        precise float _884 = _849 * _883;
                        bool _886 = _883 == 0.0f;
                        precise float _889 = _877 * _883;
                        precise float _893 = _881 * _883;
                        float _897 = asfloat(_566);
                        precise float _898 = (-0.0f) - (((_849 == 0.0f) || _886) ? 0.0f : _884);
                        precise float _900 = (-0.0f) - (((_877 == 0.0f) || _886) ? 0.0f : _889);
                        precise float _902 = (-0.0f) - (((_881 == 0.0f) || _886) ? 0.0f : _893);
                        precise float _904 = _746.y + mad(mad(asfloat(heap_ByteAddressBuffer(_755).Load<uint>((min(((_791 < _764) ? 28u : _791), 2147483584u) >> 2u) * 4 + 0)), _843, mad(_639, asfloat(heap_ByteAddressBuffer(_755).Load<uint>((min(((_800 < _764) ? 32u : _800), 2147483584u) >> 2u) * 4 + 0)), asfloat(heap_ByteAddressBuffer(_755).Load<uint>((min(((_808 < _764) ? 36u : _808), 2147483584u) >> 2u) * 4 + 0)))), _897, _898);
                        precise float _905 = _746.x + mad(mad(asfloat(heap_ByteAddressBuffer(_755).Load<uint>((min(((_765 < _764) ? 16u : _765), 2147483584u) >> 2u) * 4 + 0)), _843, mad(_639, asfloat(heap_ByteAddressBuffer(_755).Load<uint>((min(((_773 < _764) ? 20u : _773), 2147483584u) >> 2u) * 4 + 0)), asfloat(heap_ByteAddressBuffer(_755).Load<uint>((min(((_782 < _764) ? 24u : _782), 2147483584u) >> 2u) * 4 + 0)))), _897, _900);
                        precise float _906 = _746.z + mad(mad(asfloat(heap_ByteAddressBuffer(_755).Load<uint>((min(((_817 < _764) ? 40u : _817), 2147483584u) >> 2u) * 4 + 0)), _843, mad(_639, asfloat(heap_ByteAddressBuffer(_755).Load<uint>((min(((_826 < _764) ? 44u : _826), 2147483584u) >> 2u) * 4 + 0)), asfloat(heap_ByteAddressBuffer(_755).Load<uint>((min(((_835 < _764) ? 48u : _835), 2147483584u) >> 2u) * 4 + 0)))), _897, _902);
                        precise float _907 = _867 * _904;
                        bool _909 = _904 == 0.0f;
                        precise float _912 = _904 * _904;
                        precise float _914 = (-0.0f) - asfloat(heap_ByteAddressBuffer(_615).Load<uint>((min(((_850 < _624) ? 272u : _850), 2147483584u) >> 2u) * 4 + 0));
                        precise float _915 = (-0.0f) - (((_867 == 0.0f) || _909) ? 0.0f : _907);
                        precise float _918 = 1.0f / _205;
                        precise float _919 = (-0.0f) - _906;
                        float _920 = mad(_919, asfloat(heap_ByteAddressBuffer(_615).Load<uint>((min(((_868 < _624) ? 280u : _868), 2147483584u) >> 2u) * 4 + 0)), mad(_905, _914, _915));
                        precise float _922 = _321 * _565;
                        float _925 = ((_321 == 0.0f) || _571) ? 0.0f : _922;
                        precise float _926 = (-0.0f) - _920;
                        precise float _928 = _925 * _918;
                        float _932 = ((_925 == 0.0f) || (_918 == 0.0f)) ? 0.0f : _928;
                        precise float _934 = 3.0f * _932;
                        _942 = (_600 && (_602 && (sqrt(mad(_926, _920, mad(_906, _906, mad(_905, _905, _909 ? 0.0f : _912)))) > ((_932 == 0.0f) ? 0.0f : _934)))) ? 4294967295u : 0u;
                    }
                    _949 = uint(countbits(WaveActiveBallot(4294967295u == _942).x) > 16u);
                }
                else
                {
                    _949 = 0u;
                }
                uint _954 = min((((_164 + 1664u) >> 5u) << 2u), 2147483584u);
                uint _966 = min((((_164 + 320u) >> 5u) << 2u), 2147483584u);
                uint _971 = asuint(asfloat(table_lists.Load<uint>((_966 >> 2u) * 4 + 0)));
                uint _972 = min(_971, NULL_SLOT);
                uint _981 = asuint(asfloat(view_shifts.Load<uint>((min((min(_971, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                uint _999 = asuint(asfloat(table_lists.Load<uint>((_139 >> 2u) * 4 + 0)));
                uint _1000 = min(_999, NULL_SLOT);
                uint _1009 = asuint(asfloat(view_shifts.Load<uint>((min((min(_999, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                uint _1010 = 16u + _1009;
                uint _1018 = 20u + _1009;
                uint _1026 = 24u + _1009;
                uint _1034 = 28u + _1009;
                uint _1042 = 32u + _1009;
                uint _1050 = 36u + _1009;
                uint _1058 = 40u + _1009;
                float _1065 = asfloat(heap_ByteAddressBuffer(_1000).Load<uint>((min(((_1058 < _1009) ? 40u : _1058), 2147483584u) >> 2u) * 4 + 0));
                uint _1066 = 44u + _1009;
                float _1073 = asfloat(heap_ByteAddressBuffer(_1000).Load<uint>((min(((_1066 < _1009) ? 44u : _1066), 2147483584u) >> 2u) * 4 + 0));
                uint _1074 = 48u + _1009;
                float _1081 = asfloat(heap_ByteAddressBuffer(_1000).Load<uint>((min(((_1074 < _1009) ? 48u : _1074), 2147483584u) >> 2u) * 4 + 0));
                float _1082 = mad(_535, -2.0f, 1.0f);
                float _1083 = mad(_530, 2.0f, -1.0f);
                uint _1093 = asuint(asfloat(table_lists.Load<uint>((min((((_104 + 416u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                bool _1095 = (_1093 >> 31u) != 0u;
                uint _1098 = _1095 ? (_1093 << 4u) : 0u;
                uint _1099 = min((_1095 ? HEAP_VIEW_SLOT : _1093), NULL_SLOT);
                float3 _1107 = asfloat(uint3(_189, _189, heap_ByteAddressBuffer(_1099).Load<uint>(((min(_1098, 2147483584u) >> 2u) + 2u) * 4 + 0)));
                float _1108 = _1107.z;
                float4 _1109 = heap_Texture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((_954 >> 2u) * 4 + 0))), NULL_SLOT)).Load(int3(uint2(_413, _414), 0u));
                float3 _1121 = asfloat(uint3(_189, _189, heap_ByteAddressBuffer(_1099).Load<uint>(((min((_1098 + 16u), 2147483584u) >> 2u) + 2u) * 4 + 0)));
                float _1122 = _1121.z;
                float4 _1123 = heap_Texture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((min((((_164 + 1376u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0))), NULL_SLOT)).Load(int3(uint2(_413, _414), 0u));
                uint _1126 = asuint(_1123.x);
                float3 _1136 = asfloat(uint3(_189, _189, heap_ByteAddressBuffer(_1099).Load<uint>(((min((_1098 + 32u), 2147483584u) >> 2u) + 2u) * 4 + 0)));
                float _1137 = _1136.z;
                float _1140 = mad(asfloat(heap_ByteAddressBuffer(_1000).Load<uint>((min(((_1010 < _1009) ? 16u : _1010), 2147483584u) >> 2u) * 4 + 0)), _1083, mad(asfloat(heap_ByteAddressBuffer(_1000).Load<uint>((min(((_1018 < _1009) ? 20u : _1018), 2147483584u) >> 2u) * 4 + 0)), _1082, asfloat(heap_ByteAddressBuffer(_1000).Load<uint>((min(((_1026 < _1009) ? 24u : _1026), 2147483584u) >> 2u) * 4 + 0))));
                float _1141 = mad(_1065, _1083, mad(_1073, _1082, _1081));
                float _1142 = asfloat(_566);
                precise float _1143 = _1140 * _1142;
                bool _1144 = _1140 == 0.0f;
                bool _1145 = _1142 == 0.0f;
                float _1147 = (_1144 || _1145) ? 0.0f : _1143;
                precise float _1148 = _1141 * _1142;
                bool _1149 = _1141 == 0.0f;
                float _1151 = (_1149 || _1145) ? 0.0f : _1148;
                precise float _1152 = 255.0f * _1109.y;
                precise float _1156 = 255.0f * _1109.z;
                precise float _1159 = 255.0f * _1109.w;
                float _1162 = mad(_1123.x, 2.0f, -1.0f);
                float _1166 = abs(_1162);
                precise float _1167 = 2.879520893096923828125f * _1166;
                float _1170 = (_1166 == 0.0f) ? 0.0f : _1167;
                uint _1172 = (uint((_1109.z == 0.0f) ? 0.0f : _1156) << 8u) | uint((_1109.y == 0.0f) ? 0.0f : _1152);
                float _1181 = mad(0.0004884005174972116947174072265625f, float(4095u & _1172), -1.0f);
                float _1183 = mad(0.0004884005174972116947174072265625f, float((((uint((_1109.w == 0.0f) ? 0.0f : _1159) << 16u) | _1172) >> 12u) & 4095u), -1.0f);
                precise float _1185 = 1.0f - abs(_1181);
                precise float _1188 = _1185 - abs(_1183);
                precise float _1190 = (-0.0f) - _1188;
                float _1196 = clamp(((asuint(_1190) & 2147483647u) == 0u) ? _1190 : max(_1190, _1190), 0.0f, 1.0f);
                precise float _1197 = (-0.0f) - _1196;
                precise float _1200 = ((0.0f <= _1183) ? _1197 : _1196) + _1183;
                uint _1201 = asuint(_1200);
                uint _1203 = 308u + _981;
                float _1211 = asfloat(heap_ByteAddressBuffer(_972).Load<uint>((min(((_1203 < _981) ? 308u : _1203), 2147483584u) >> 2u) * 4 + 0));
                precise float _1213 = ((0.0f <= _1181) ? _1197 : _1196) + _1181;
                precise float _1215 = _1200 * _1200;
                bool _1216 = _1200 == 0.0f;
                float _1218 = mad(asfloat(heap_ByteAddressBuffer(_1000).Load<uint>((min(((_1034 < _1009) ? 28u : _1034), 2147483584u) >> 2u) * 4 + 0)), _1083, mad(asfloat(heap_ByteAddressBuffer(_1000).Load<uint>((min(((_1042 < _1009) ? 32u : _1042), 2147483584u) >> 2u) * 4 + 0)), _1082, asfloat(heap_ByteAddressBuffer(_1000).Load<uint>((min(((_1050 < _1009) ? 36u : _1050), 2147483584u) >> 2u) * 4 + 0))));
                precise float _1220 = _1218 * _1142;
                bool _1221 = _1218 == 0.0f;
                float _1223 = (_1221 || _1145) ? 0.0f : _1220;
                float _1225 = rsqrt(mad(_1188, _1188, mad(_1213, _1213, _1216 ? 0.0f : _1215)));
                precise float _1226 = _1170 * _1162;
                float _1230 = ((_1170 == 0.0f) || (_1162 == 0.0f)) ? 0.0f : _1226;
                precise float _1231 = _1211 * _1230;
                bool _1232 = _1211 == 0.0f;
                float _1235 = (_1232 || (_1230 == 0.0f)) ? 0.0f : _1231;
                precise float _1237 = _1213 * _1225;
                bool _1239 = _1225 == 0.0f;
                float _1241 = ((_1213 == 0.0f) || _1239) ? 0.0f : _1237;
                uint _1242 = asuint(_1241);
                precise float _1243 = _1200 * _1225;
                float _1245 = (_1216 || _1239) ? 0.0f : _1243;
                uint _1246 = asuint(_1245);
                precise float _1247 = _1225 * _1188;
                float _1250 = (_1239 || (_1188 == 0.0f)) ? 0.0f : _1247;
                uint _1251 = asuint(_1250);
                bool _1252 = !_568;
                precise float _1253 = _1245 * _1218;
                bool _1254 = _1245 == 0.0f;
                precise float _1259 = _1211 * 0.5f;
                uint _1262 = _1252 ? asuint(_1232 ? 0.0f : _1259) : asuint(_1188);
                precise float _1263 = _1211 * (-0.5f);
                uint _1267 = _1252 ? asuint(_1232 ? 0.0f : _1263) : asuint(_1213);
                precise float _1268 = (-0.0f) - _1140;
                precise float _1270 = (-0.0f) - asfloat(_1252 ? asuint((_1254 || _1221) ? 0.0f : _1253) : _1201);
                precise float _1274 = (-0.0f) - _1250;
                float _1279 = asfloat(_1252 ? asuint(mad(_1274, _1141, asfloat(_1252 ? asuint(mad(_1241, _1268, _1270)) : _1201))) : _1201);
                precise float _1280 = _1279 * _1235;
                uint _1286 = _1252 ? asuint(((_1279 == 0.0f) || (_1235 == 0.0f)) ? 0.0f : _1280) : _1201;
                float _1287 = abs(_1235);
                float _1288 = asfloat(_1262);
                uint _1291 = asuint(_1287) | _1262;
                float _1298 = asfloat(_1286);
                float _1299 = asfloat(_1267);
                float _1300 = min(_1298, _1299);
                float _1318 = abs(asfloat(_1252 ? asuint(((((_1286 & 2147483647u) > 2139095040u) || ((_1267 & 2147483647u) > 2139095040u)) || ((_1262 & 2147483647u) > 2139095040u)) ? min(_1300, _1288) : max(_1300, min(max(_1298, _1299), _1288))) : _1201));
                precise float _1319 = 1.5f * _1318;
                uint _1339 = asuint(asfloat(table_lists.Load<uint>((min((((_164 + 288u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                uint _1340 = min(_1339, NULL_SLOT);
                uint _1349 = asuint(asfloat(view_shifts.Load<uint>((min((min(_1339, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                uint _1353 = min((_1098 + 528u), 2147483584u) >> 2u;
                float4 _1366 = asfloat(uint4(heap_ByteAddressBuffer(_1099).Load<uint>(_1353 * 4 + 0), heap_ByteAddressBuffer(_1099).Load<uint>((_1353 + 1u) * 4 + 0), heap_ByteAddressBuffer(_1099).Load<uint>((_1353 + 2u) * 4 + 0), heap_ByteAddressBuffer(_1099).Load<uint>((_1353 + 3u) * 4 + 0)));
                float _1367 = _1366.x;
                uint _1374 = min((_1098 + 544u), 2147483584u) >> 2u;
                float4 _1387 = asfloat(uint4(heap_ByteAddressBuffer(_1099).Load<uint>(_1374 * 4 + 0), heap_ByteAddressBuffer(_1099).Load<uint>((_1374 + 1u) * 4 + 0), heap_ByteAddressBuffer(_1099).Load<uint>((_1374 + 2u) * 4 + 0), heap_ByteAddressBuffer(_1099).Load<uint>((_1374 + 3u) * 4 + 0)));
                float _1388 = _1387.x;
                uint _1395 = min((_1098 + 560u), 2147483584u) >> 2u;
                float4 _1408 = asfloat(uint4(heap_ByteAddressBuffer(_1099).Load<uint>(_1395 * 4 + 0), heap_ByteAddressBuffer(_1099).Load<uint>((_1395 + 1u) * 4 + 0), heap_ByteAddressBuffer(_1099).Load<uint>((_1395 + 2u) * 4 + 0), heap_ByteAddressBuffer(_1099).Load<uint>((_1395 + 3u) * 4 + 0)));
                float _1409 = _1408.x;
                uint _1413 = 580u + _1349;
                uint _1422 = 584u + _1349;
                precise float _1431 = _1367 * _1147;
                bool _1433 = _1147 == 0.0f;
                precise float _1436 = _1388 * _1147;
                precise float _1440 = _1409 * _1147;
                precise float _1450 = _1366.w + mad(_1366.z, _1151, mad(_1366.y, _1223, ((_1367 == 0.0f) || _1433) ? 0.0f : _1431));
                precise float _1451 = _1387.w + mad(_1387.z, _1151, mad(_1387.y, _1223, ((_1388 == 0.0f) || _1433) ? 0.0f : _1436));
                precise float _1452 = _1408.w + mad(_1408.z, _1151, mad(_1408.y, _1223, ((_1409 == 0.0f) || _1433) ? 0.0f : _1440));
                float _1453 = mad(_1450, 2.0f, -1.0f);
                float _1455 = mad(_1451, 2.0f, -1.0f);
                uint _1461 = 2147483647u & asuint(_1453);
                uint _1462 = 2147483647u & asuint(_1455);
                uint _1505;
                uint _1506;
                uint _1507;
                uint _1508;
                if ((abs(_1453) <= 1.0f) ? (!(abs(_1455) <= 1.0f)) : true)
                {
                    _1505 = 0u;
                    _1506 = 0u;
                    _1507 = 0u;
                    _1508 = 1065353216u;
                }
                else
                {
                    float4 _1480 = heap_Texture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((min((((_164 + 1248u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0))), NULL_SLOT)).SampleLevel(_62, float2(_1450, _1451), 1.0f);
                    precise float _1497 = (-0.89999997615814208984375f) + ((((_1461 | _1462) & 2147483647u) == 0u) ? asfloat(_1461 & _1462) : max(asfloat(_1461), asfloat(_1462)));
                    precise float _1499 = 10.0f * _1497;
                    _1505 = asuint(_1480.x);
                    _1506 = asuint(_1480.y);
                    _1507 = asuint(_1480.z);
                    _1508 = asuint(clamp((_1497 == 0.0f) ? 0.0f : _1499, 0.0f, 1.0f));
                }
                precise float _1525 = (-0.0f) - asfloat(_1505);
                float _1526 = mad(asfloat(_1506), _1452, _1525);
                uint _1532 = asuint(asfloat(table_lists.Load<uint>((_169 >> 2u) * 4 + 0)));
                bool _1534 = (_1532 >> 31u) != 0u;
                uint _1538 = min((_1534 ? HEAP_VIEW_SLOT : _1532), NULL_SLOT);
                uint _1543 = min(((_1534 ? (_1532 << 4u) : 0u) + 176u), 2147483584u) >> 2u;
                float4 _1556 = asfloat(uint4(heap_ByteAddressBuffer(_1538).Load<uint>(_1543 * 4 + 0), heap_ByteAddressBuffer(_1538).Load<uint>((_1543 + 1u) * 4 + 0), heap_ByteAddressBuffer(_1538).Load<uint>((_1543 + 2u) * 4 + 0), heap_ByteAddressBuffer(_1538).Load<uint>((_1543 + 3u) * 4 + 0)));
                float _1558 = _1556.y;
                float _1560 = _1556.w;
                float _1564 = ((asuint(_1526) & 2147483647u) == 0u) ? 0.0f : max(0.0f, _1526);
                uint _1568 = _1507 | asuint(_1564);
                float _1572 = ((_1568 & 2147483647u) == 0u) ? asfloat(_1568) : min(asfloat(_1507), _1564);
                uint _1573 = (1u == (1u & (_450 >> 3u))) ? 1065353216u : 0u;
                precise float _1574 = (-1.44269502162933349609375f) * _1572;
                float4 _1578 = heap_Texture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((min((((_164 + 1888u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0))), NULL_SLOT)).Load(int3(uint2(_413, _414), 0u));
                float _1580 = _1578.x;
                uint _1581 = asuint(_1580);
                precise float _1583 = _1556.z - _1560;
                precise float _1584 = exp2((_1572 == 0.0f) ? 0.0f : _1574) + asfloat(heap_ByteAddressBuffer(_1340).Load<uint>((min(((_1422 < _1349) ? 584u : _1422), 2147483584u) >> 2u) * 4 + 0));
                float _1585 = clamp(_1584, 0.0f, 1.0f);
                precise float _1586 = asfloat(heap_ByteAddressBuffer(_1340).Load<uint>((min(((_1413 < _1349) ? 580u : _1413), 2147483584u) >> 2u) * 4 + 0)) - _1585;
                float _1588 = mad(_1586, asfloat(_1508), _1585);
                float _1589 = mad(_1583, _1588, _1560);
                float _1598 = (((_1573 | _1581) & 2147483647u) == 0u) ? asfloat(_1573 & _1581) : max(asfloat(_1573), _1580);
                bool _1599 = 0.0f < _1598;
                uint _1630;
                if (_1599)
                {
                    uint _1604 = asuint(asfloat(table_lists.Load<uint>((_169 >> 2u) * 4 + 0)));
                    bool _1606 = (_1604 >> 31u) != 0u;
                    uint _1610 = min((_1606 ? HEAP_VIEW_SLOT : _1604), NULL_SLOT);
                    uint _1614 = min(((_1606 ? (_1604 << 4u) : 0u) + 192u), 2147483584u) >> 2u;
                    float4 _1622 = asfloat(uint4(_189, _189, heap_ByteAddressBuffer(_1610).Load<uint>((_1614 + 2u) * 4 + 0), heap_ByteAddressBuffer(_1610).Load<uint>((_1614 + 3u) * 4 + 0)));
                    float _1624 = _1622.w;
                    precise float _1625 = _1622.z - _1624;
                    precise float _1626 = _1624 - _1589;
                    _1630 = asuint(mad(mad(_1625, _1588, _1626), _1598, _1589));
                }
                else
                {
                    _1630 = asuint(_1589);
                }
                float _1649 = asfloat(_1630);
                precise float _1650 = (-0.0f) - _1649;
                float _1656 = sqrt(mad(_1650, _1649, 1.0f));
                uint _1663 = asuint(heap_Buffer_float4(min(asuint(asfloat(table_lists.Load<uint>((min((((_164 + 576u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0))), NULL_SLOT)).Load(min((((127u & _413) | (114688u & (_226 << 12u))) | (16256u & (_414 << 7u))), 134217727u)).x);
                precise float _1673 = 0.5f + float(_1663 & 255u);
                precise float _1674 = 0.5f + float((_1663 >> 8u) & 255u);
                uint _1675 = asuint(_1674);
                precise float _1676 = 0.5f + float((_1663 >> 16u) & 255u);
                float _1677 = mad(0.0078125f, _1673, -1.0f);
                uint _1679 = asuint(_1677);
                float _1680 = mad(0.0078125f, _1674, -1.0f);
                precise float _1682 = 0.00390625f * _1676;
                bool _1688 = abs(_1677) > abs(_1680);
                precise float _1689 = 1.0f / _1677;
                float _1692 = asfloat(_1688 ? asuint(_1689) : _1675);
                precise float _1693 = _1680 * _1692;
                uint _1699 = _1688 ? asuint(((_1680 == 0.0f) || (_1692 == 0.0f)) ? 0.0f : _1693) : asuint(_1680);
                float _1700 = asfloat(_1699);
                precise float _1701 = 0.785398185253143310546875f * _1700;
                uint _1706 = _1688 ? asuint((_1700 == 0.0f) ? 0.0f : _1701) : _1675;
                bool _1707 = !_1688;
                precise float _1708 = 1.0f / _1700;
                float _1711 = asfloat(_1707 ? asuint(_1708) : _1706);
                precise float _1712 = _1677 * _1711;
                uint _1743 = min((((_164 + 1344u) >> 5u) << 2u), 2147483584u);
                float _1765 = asfloat(_1707 ? asuint(mad(asfloat(_1707 ? asuint(((_1677 == 0.0f) || (_1711 == 0.0f)) ? 0.0f : _1712) : _1679), -0.785398185253143310546875f, 1.57079637050628662109375f)) : _1706);
                precise float _1766 = 0.15915493667125701904296875f * _1765;
                float _1770 = asfloat(_1707 ? _1699 : _1679);
                precise float _1771 = _1770 * _1656;
                float _1775 = ((_1770 == 0.0f) || (_1656 == 0.0f)) ? 0.0f : _1771;
                precise float _1777 = (-0.0f) - trunc((_1765 == 0.0f) ? 0.0f : _1766);
                float _1778 = mad(_1765, 0.15915493667125701904296875f, _1777);
                precise float _1780 = _1778 - round(_1778);
                float _1782 = (_1778 == 0.0f) ? _1778 : _1780;
                precise float _1783 = _1782 * 6.283185482025146484375f;
                float _1786 = abs(_1782);
                float _1788 = (_1786 == 0.5f) ? 0.0f : sin(_1783);
                float4 _1789 = heap_Texture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((min((((_164 + 960u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0))), NULL_SLOT)).Load(int3(uint2(_413, _414), 0u));
                float _1791 = _1789.w;
                float4 _1796 = heap_Texture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((min((((_164 + 1088u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0))), NULL_SLOT)).Load(int3(uint2(_413, _414), 0u));
                uint _1801 = asuint(_1796.z);
                uint _1803 = asuint(_1796.w);
                float _1807 = (_1786 == 0.25f) ? 0.0f : cos(_1783);
                precise float _1808 = _1775 * _1788;
                bool _1809 = _1775 == 0.0f;
                float _1812 = (_1809 || (_1788 == 0.0f)) ? 0.0f : _1808;
                precise float _1813 = _1775 * _1807;
                float _1816 = (_1809 || (_1807 == 0.0f)) ? 0.0f : _1813;
                precise float _1817 = (-0.0f) - _1812;
                precise float _1819 = (-0.0f) - _1816;
                uint _1825 = min((((_104 + 480u) >> 5u) << 2u), 2147483584u);
                uint _1830 = asuint(asfloat(table_lists.Load<uint>((_1825 >> 2u) * 4 + 0)));
                bool _1832 = (_1830 >> 31u) != 0u;
                uint _1835 = _1832 ? (_1830 << 4u) : 0u;
                uint _1836 = min((_1832 ? HEAP_VIEW_SLOT : _1830), NULL_SLOT);
                uint _1840 = min((_1835 + 208u), 2147483584u) >> 2u;
                float3 _1850 = asfloat(uint3(heap_ByteAddressBuffer(_1836).Load<uint>(_1840 * 4 + 0), heap_ByteAddressBuffer(_1836).Load<uint>((_1840 + 1u) * 4 + 0), heap_ByteAddressBuffer(_1836).Load<uint>((_1840 + 2u) * 4 + 0)));
                uint _1856 = min((_1835 + 224u), 2147483584u) >> 2u;
                float3 _1866 = asfloat(uint3(heap_ByteAddressBuffer(_1836).Load<uint>(_1856 * 4 + 0), heap_ByteAddressBuffer(_1836).Load<uint>((_1856 + 1u) * 4 + 0), heap_ByteAddressBuffer(_1836).Load<uint>((_1856 + 2u) * 4 + 0)));
                float _1870 = sqrt(mad(_1819, _1816, mad(_1817, _1812, 1.0f)));
                precise float _1871 = 255.0f * _1123.z;
                precise float _1874 = 255.0f * _1123.w;
                precise float _1878 = _1122 * _1870;
                bool _1880 = _1870 == 0.0f;
                precise float _1883 = _1108 * _1870;
                precise float _1887 = _1137 * _1870;
                precise float _1891 = (-0.0f) - (((_1108 == 0.0f) || _1880) ? 0.0f : _1883);
                precise float _1893 = (-0.0f) - (((_1122 == 0.0f) || _1880) ? 0.0f : _1878);
                float _1895 = mad(_1866.x, _1812, mad(_1850.x, _1816, _1891));
                uint _1896 = asuint(_1895);
                float _1897 = mad(_1866.y, _1812, mad(_1850.y, _1816, _1893));
                uint _1898 = asuint(_1897);
                precise float _1899 = 255.0f * _1791;
                precise float _1902 = (-0.0f) - (((_1137 == 0.0f) || _1880) ? 0.0f : _1887);
                float _1907 = mad(_1866.z, _1812, mad(_1850.z, _1816, _1902));
                uint _1908 = asuint(_1907);
                uint _1911 = 31u & uint((_1791 == 0.0f) ? 0.0f : _1899);
                uint _1972;
                if (0u != _1911)
                {
                    uint _25125;
                    if (1u != _1911)
                    {
                        uint _25124;
                        if (2u != _1911)
                        {
                            uint _25123;
                            if (3u != _1911)
                            {
                                uint _25122;
                                if (4u != _1911)
                                {
                                    uint _25121;
                                    if (5u != _1911)
                                    {
                                        uint _25120;
                                        if (6u != _1911)
                                        {
                                            uint _25119;
                                            if (7u != _1911)
                                            {
                                                uint _25118;
                                                if (8u != _1911)
                                                {
                                                    uint _25117;
                                                    if (9u != _1911)
                                                    {
                                                        uint _25116;
                                                        if (10u != _1911)
                                                        {
                                                            uint _25115;
                                                            if (11u != _1911)
                                                            {
                                                                uint _25114;
                                                                if (12u != _1911)
                                                                {
                                                                    uint _25113;
                                                                    if (28u != _1911)
                                                                    {
                                                                        uint _25112;
                                                                        if (29u != _1911)
                                                                        {
                                                                            uint _25111;
                                                                            if (13u != _1911)
                                                                            {
                                                                                uint _25110;
                                                                                if (14u != _1911)
                                                                                {
                                                                                    uint _25109;
                                                                                    if (15u != _1911)
                                                                                    {
                                                                                        uint _25108;
                                                                                        if (16u != _1911)
                                                                                        {
                                                                                            uint _25107;
                                                                                            if (17u != _1911)
                                                                                            {
                                                                                                uint _25106;
                                                                                                if (18u != _1911)
                                                                                                {
                                                                                                    uint _25105;
                                                                                                    if (19u != _1911)
                                                                                                    {
                                                                                                        uint _25104;
                                                                                                        if (20u != _1911)
                                                                                                        {
                                                                                                            uint _25103;
                                                                                                            if (21u != _1911)
                                                                                                            {
                                                                                                                uint _25102;
                                                                                                                if (22u != _1911)
                                                                                                                {
                                                                                                                    uint _25101;
                                                                                                                    if (23u != _1911)
                                                                                                                    {
                                                                                                                        bool _1951 = 24u != _1911;
                                                                                                                        uint _1952 = _1951 ? 33280u : 32832u;
                                                                                                                        bool _1955 = 25u != _1911;
                                                                                                                        bool _1959 = _1951 && _1955;
                                                                                                                        _25101 = _1959 ? ((_1951 && (_1955 && (26u != _1911))) ? (_1959 ? ((_1951 && (_1955 && (27u == _1911))) ? 135184u : 0u) : _1952) : 135168u) : _1952;
                                                                                                                    }
                                                                                                                    else
                                                                                                                    {
                                                                                                                        _25101 = 576u;
                                                                                                                    }
                                                                                                                    _25102 = _25101;
                                                                                                                }
                                                                                                                else
                                                                                                                {
                                                                                                                    _25102 = 1570u;
                                                                                                                }
                                                                                                                _25103 = _25102;
                                                                                                            }
                                                                                                            else
                                                                                                            {
                                                                                                                _25103 = 1058u;
                                                                                                            }
                                                                                                            _25104 = _25103;
                                                                                                        }
                                                                                                        else
                                                                                                        {
                                                                                                            _25104 = 10u;
                                                                                                        }
                                                                                                        _25105 = _25104;
                                                                                                    }
                                                                                                    else
                                                                                                    {
                                                                                                        _25105 = 44u;
                                                                                                    }
                                                                                                    _25106 = _25105;
                                                                                                }
                                                                                                else
                                                                                                {
                                                                                                    _25106 = 12u;
                                                                                                }
                                                                                                _25107 = _25106;
                                                                                            }
                                                                                            else
                                                                                            {
                                                                                                _25107 = 4097u;
                                                                                            }
                                                                                            _25108 = _25107;
                                                                                        }
                                                                                        else
                                                                                        {
                                                                                            _25108 = 3u;
                                                                                        }
                                                                                        _25109 = _25108;
                                                                                    }
                                                                                    else
                                                                                    {
                                                                                        _25109 = 98305u;
                                                                                    }
                                                                                    _25110 = _25109;
                                                                                }
                                                                                else
                                                                                {
                                                                                    _25110 = 32769u;
                                                                                }
                                                                                _25111 = _25110;
                                                                            }
                                                                            else
                                                                            {
                                                                                _25111 = 5u;
                                                                            }
                                                                            _25112 = _25111;
                                                                        }
                                                                        else
                                                                        {
                                                                            _25112 = 8224u;
                                                                        }
                                                                        _25113 = _25112;
                                                                    }
                                                                    else
                                                                    {
                                                                        _25113 = 262144u;
                                                                    }
                                                                    _25114 = _25113;
                                                                }
                                                                else
                                                                {
                                                                    _25114 = 98304u;
                                                                }
                                                                _25115 = _25114;
                                                            }
                                                            else
                                                            {
                                                                _25115 = 32768u;
                                                            }
                                                            _25116 = _25115;
                                                        }
                                                        else
                                                        {
                                                            _25116 = 16384u;
                                                        }
                                                        _25117 = _25116;
                                                    }
                                                    else
                                                    {
                                                        _25117 = 512u;
                                                    }
                                                    _25118 = _25117;
                                                }
                                                else
                                                {
                                                    _25118 = 4096u;
                                                }
                                                _25119 = _25118;
                                            }
                                            else
                                            {
                                                _25119 = 8u;
                                            }
                                            _25120 = _25119;
                                        }
                                        else
                                        {
                                            _25120 = 128u;
                                        }
                                        _25121 = _25120;
                                    }
                                    else
                                    {
                                        _25121 = 16u;
                                    }
                                    _25122 = _25121;
                                }
                                else
                                {
                                    _25122 = 64u;
                                }
                                _25123 = _25122;
                            }
                            else
                            {
                                _25123 = 2u;
                            }
                            _25124 = _25123;
                        }
                        else
                        {
                            _25124 = 4u;
                        }
                        _25125 = _25124;
                    }
                    else
                    {
                        _25125 = 1u;
                    }
                    _1972 = _25125;
                }
                else
                {
                    _1972 = 0u;
                }
                uint _1990 = asuint(asfloat(table_lists.Load<uint>((_139 >> 2u) * 4 + 0)));
                uint _1991 = min(_1990, NULL_SLOT);
                uint _2000 = asuint(asfloat(view_shifts.Load<uint>((min((min(_1990, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                uint _2001 = 68u + _2000;
                float _2009 = asfloat(heap_ByteAddressBuffer(_1991).Load<uint>((min(((_2001 < _2000) ? 68u : _2001), 2147483584u) >> 2u) * 4 + 0));
                uint _2010 = 72u + _2000;
                uint _2018 = 76u + _2000;
                float _2025 = asfloat(heap_ByteAddressBuffer(_1991).Load<uint>((min(((_2018 < _2000) ? 76u : _2018), 2147483584u) >> 2u) * 4 + 0));
                uint _2026 = 80u + _2000;
                float _2033 = asfloat(heap_ByteAddressBuffer(_1991).Load<uint>((min(((_2026 < _2000) ? 80u : _2026), 2147483584u) >> 2u) * 4 + 0));
                float _2034 = float(int(_413));
                float _2035 = float(int(_414));
                uint _2041 = min(asuint(asfloat(table_lists.Load<uint>((_1743 >> 2u) * 4 + 0))), NULL_SLOT);
                precise float _2057 = _2009 + (-1.0f);
                precise float _2058 = asfloat(heap_ByteAddressBuffer(_1991).Load<uint>((min(((_2010 < _2000) ? 72u : _2010), 2147483584u) >> 2u) * 4 + 0)) + (-1.0f);
                uint _2060 = uint(int(_2058));
                uint _2061 = uint(int(_2057));
                precise float _2062 = _2034 + 0.5f;
                precise float _2063 = _2062 * 2.0f;
                uint _2064 = (_2034 == _2057) ? 4294967295u : 1u;
                uint _2067 = (int(_414) < int(0u)) ? _414 : 0u;
                uint _2069 = (int(_414) > int(0u)) ? _414 : 0u;
                uint _2071 = (int(_2069) < int(_2060)) ? _2069 : _2060;
                precise float _2074 = _2035 + 0.5f;
                precise float _2075 = _2074 * 2.0f;
                float _2076 = mad(_2063, _2025, -1.0f);
                uint _2077 = _2064 + _413;
                uint _2078 = (_2035 == _2058) ? 4294967295u : 1u;
                precise float _2080 = float(int(_2064)) * 2.0f;
                precise float _2081 = (-0.0f) - _2075;
                float _2082 = mad(_2081, _2033, 1.0f);
                uint _2084 = (int(_2077) < int(0u)) ? _2077 : 0u;
                uint _2086 = (int(_2077) > int(0u)) ? _2077 : 0u;
                uint _2088 = (int(_2086) < int(_2061)) ? _2086 : _2061;
                uint _2091 = _2078 + _414;
                uint _2093 = (int(_413) < int(0u)) ? _413 : 0u;
                uint _2095 = (int(_413) > int(0u)) ? _413 : 0u;
                uint _2097 = (int(_2095) < int(_2061)) ? _2095 : _2061;
                precise float _2101 = float(int(_2078)) * 2.0f;
                float _2102 = mad(_2025, _2080, _2076);
                uint _2105 = (int(_2091) < int(0u)) ? _2091 : 0u;
                uint _2107 = (int(_2091) > int(0u)) ? _2091 : 0u;
                uint _2109 = (int(_2107) < int(_2060)) ? _2107 : _2060;
                float4 _2120 = heap_Texture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((min((((_164 + 1152u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0))), NULL_SLOT)).Load(int3(uint2(_413, _414), 0u));
                uint _2126 = 8u + _2000;
                float _2133 = asfloat(heap_ByteAddressBuffer(_1991).Load<uint>((min(((_2126 < _2000) ? 8u : _2126), 2147483584u) >> 2u) * 4 + 0));
                uint _2134 = 12u + _2000;
                uint _2142 = 16u + _2000;
                float _2149 = asfloat(heap_ByteAddressBuffer(_1991).Load<uint>((min(((_2142 < _2000) ? 16u : _2142), 2147483584u) >> 2u) * 4 + 0));
                uint _2150 = 20u + _2000;
                float _2157 = asfloat(heap_ByteAddressBuffer(_1991).Load<uint>((min(((_2150 < _2000) ? 20u : _2150), 2147483584u) >> 2u) * 4 + 0));
                uint _2158 = 24u + _2000;
                float _2165 = asfloat(heap_ByteAddressBuffer(_1991).Load<uint>((min(((_2158 < _2000) ? 24u : _2158), 2147483584u) >> 2u) * 4 + 0));
                uint _2166 = 28u + _2000;
                float _2173 = asfloat(heap_ByteAddressBuffer(_1991).Load<uint>((min(((_2166 < _2000) ? 28u : _2166), 2147483584u) >> 2u) * 4 + 0));
                uint _2174 = 32u + _2000;
                float _2181 = asfloat(heap_ByteAddressBuffer(_1991).Load<uint>((min(((_2174 < _2000) ? 32u : _2174), 2147483584u) >> 2u) * 4 + 0));
                uint _2182 = 36u + _2000;
                float _2189 = asfloat(heap_ByteAddressBuffer(_1991).Load<uint>((min(((_2182 < _2000) ? 36u : _2182), 2147483584u) >> 2u) * 4 + 0));
                precise float _2190 = asfloat(heap_ByteAddressBuffer(_1991).Load<uint>((min(((_2134 < _2000) ? 12u : _2134), 2147483584u) >> 2u) * 4 + 0)) + 1.0f;
                precise float _2193 = (-0.0f) - _2101;
                float _2194 = mad(_2193, _2033, _2082);
                precise float _2196 = _2190 - asfloat(2147483647u & asuint(heap_Texture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((_1743 >> 2u) * 4 + 0))), NULL_SLOT)).Load(int3(uint2(_413, _414), 0u)).x));
                precise float _2200 = 1.0f / _2196;
                precise float _2202 = _2133 * _2200;
                bool _2203 = _2133 == 0.0f;
                float _2206 = (_2203 || (_2200 == 0.0f)) ? 0.0f : _2202;
                precise float _2207 = _2206 * _1140;
                bool _2208 = _2206 == 0.0f;
                precise float _2211 = _2206 * _1218;
                precise float _2214 = _2206 * _1141;
                precise float _2218 = _2190 - abs(heap_Texture2D_float4(_2041).Load(int3(uint2((int(_2084) > int(_2088)) ? _2084 : _2088, (int(_2067) > int(_2071)) ? _2067 : _2071), 0u)).x);
                precise float _2220 = _2190 - abs(heap_Texture2D_float4(_2041).Load(int3(uint2((int(_2093) > int(_2097)) ? _2093 : _2097, (int(_2105) > int(_2109)) ? _2105 : _2109), 0u)).x);
                precise float _2221 = 1.0f / _2218;
                precise float _2223 = 255.0f * _2120.x;
                precise float _2226 = 255.0f * _2120.y;
                precise float _2230 = 1.0f / _2220;
                precise float _2231 = 255.0f * _2120.z;
                precise float _2237 = _2133 * _2221;
                float _2240 = (_2203 || (_2221 == 0.0f)) ? 0.0f : _2237;
                uint _2244 = (uint((_2120.y == 0.0f) ? 0.0f : _2226) << 8u) | uint((_2120.x == 0.0f) ? 0.0f : _2223);
                precise float _2245 = _2133 * _2230;
                float _2248 = (_2203 || (_2230 == 0.0f)) ? 0.0f : _2245;
                precise float _2249 = (-0.0f) - ((_2208 || _1149) ? 0.0f : _2214);
                float _2250 = mad(mad(_1065, _2102, mad(_1073, _2082, _1081)), _2240, _2249);
                precise float _2251 = (-0.0f) - ((_2208 || _1221) ? 0.0f : _2211);
                float _2252 = mad(mad(_2173, _2102, mad(_2181, _2082, _2189)), _2240, _2251);
                precise float _2255 = (-0.0f) - ((_2208 || _1144) ? 0.0f : _2207);
                float _2256 = mad(mad(_2149, _2076, mad(_2157, _2194, _2165)), _2248, _2255);
                float _2257 = mad(mad(_2149, _2102, mad(_2157, _2082, _2165)), _2240, _2255);
                float _2258 = mad(mad(_1065, _2076, mad(_1073, _2194, _1081)), _2248, _2249);
                float _2260 = mad(mad(_2173, _2076, mad(_2181, _2194, _2189)), _2248, _2251);
                precise float _2261 = _2256 * _2250;
                precise float _2268 = _2258 * _2252;
                precise float _2275 = (-0.0f) - (((_2256 == 0.0f) || (_2250 == 0.0f)) ? 0.0f : _2261);
                float _2276 = mad(_2258, _2257, _2275);
                precise float _2277 = _2260 * _2257;
                precise float _2282 = (-0.0f) - (((_2258 == 0.0f) || (_2252 == 0.0f)) ? 0.0f : _2268);
                float _2283 = mad(_2260, _2250, _2282);
                float _2285 = mad(0.0004884005174972116947174072265625f, float(4095u & _2244), -1.0f);
                precise float _2286 = _2276 * _2276;
                bool _2287 = _2276 == 0.0f;
                precise float _2289 = (-0.0f) - (((_2260 == 0.0f) || (_2257 == 0.0f)) ? 0.0f : _2277);
                float _2290 = mad(_2256, _2252, _2289);
                float _2293 = mad(0.0004884005174972116947174072265625f, float((((uint((_2120.z == 0.0f) ? 0.0f : _2231) << 16u) | _2244) >> 12u) & 4095u), -1.0f);
                precise float _2295 = 1.0f - abs(_2285);
                precise float _2299 = _2295 - abs(_2293);
                float _2301 = rsqrt(mad(_2290, _2290, mad(_2283, _2283, _2287 ? 0.0f : _2286)));
                precise float _2302 = (-0.0f) - _2299;
                float _2308 = clamp(((asuint(_2302) & 2147483647u) == 0u) ? _2302 : max(_2302, _2302), 0.0f, 1.0f);
                precise float _2309 = (-0.0f) - _2308;
                float _2312 = asfloat((_2064 != _2078) ? 3212836864u : 1065353216u);
                precise float _2313 = _2301 * _2312;
                float _2317 = ((_2301 == 0.0f) || (_2312 == 0.0f)) ? 0.0f : _2313;
                precise float _2318 = ((0.0f <= _2293) ? _2309 : _2308) + _2293;
                precise float _2320 = 1.0f - _2120.w;
                uint _2321 = asuint(_2320);
                precise float _2322 = _2317 * _2276;
                bool _2323 = _2317 == 0.0f;
                float _2325 = (_2323 || _2287) ? 0.0f : _2322;
                precise float _2326 = _2317 * _2283;
                float _2329 = (_2323 || (_2283 == 0.0f)) ? 0.0f : _2326;
                precise float _2330 = ((0.0f <= _2285) ? _2309 : _2308) + _2285;
                precise float _2331 = _2318 * _2318;
                bool _2332 = _2318 == 0.0f;
                precise float _2334 = _2317 * _2290;
                float _2337 = (_2323 || (_2290 == 0.0f)) ? 0.0f : _2334;
                precise float _2338 = _2325 * _2325;
                bool _2339 = _2325 == 0.0f;
                float _2345 = rsqrt(mad(_2299, _2299, mad(_2330, _2330, _2332 ? 0.0f : _2331)));
                float _2346 = rsqrt(mad(_2337, _2337, mad(_2329, _2329, _2339 ? 0.0f : _2338)));
                precise float _2347 = _2330 * _2345;
                bool _2349 = _2345 == 0.0f;
                float _2351 = ((_2330 == 0.0f) || _2349) ? 0.0f : _2347;
                uint _2352 = asuint(_2351);
                precise float _2353 = _2318 * _2345;
                float _2355 = (_2332 || _2349) ? 0.0f : _2353;
                uint _2356 = asuint(_2355);
                precise float _2357 = _2345 * _2299;
                precise float _2362 = _2329 * _2346;
                bool _2364 = _2346 == 0.0f;
                precise float _2367 = _2325 * _2346;
                float _2369 = (_2339 || _2364) ? 0.0f : _2367;
                precise float _2370 = _2337 * _2346;
                uint _3276;
                uint _3277;
                uint _3278;
                uint _3279;
                uint _3280;
                uint _3281;
                if (0u == (128u & _1972))
                {
                    uint _2388 = 9216u & _1972;
                    float4 _2390 = heap_Texture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((min((((_164 + 1856u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0))), NULL_SLOT)).Load(int3(uint2(_413, _414), 0u));
                    uint _2393 = asuint(_2390.x);
                    bool _2399 = 0u == _2388;
                    uint _2594;
                    uint _2595;
                    uint _2596;
                    uint _2597;
                    uint _2598;
                    uint _2599;
                    if (_2399)
                    {
                        uint _2400 = 5u & _1972;
                        uint _25078;
                        uint _25080;
                        uint _25082;
                        uint _25084;
                        uint _25086;
                        uint _25088;
                        if (5u != _2400)
                        {
                            uint _2402 = 32769u & _1972;
                            uint _2404 = 4097u & _1972;
                            bool _2405 = 32769u != _2402;
                            bool _2406 = 3u != (3u & _1972);
                            bool _2407 = 4097u != _2404;
                            uint _25077;
                            uint _25079;
                            uint _25081;
                            uint _25083;
                            uint _25085;
                            uint _25087;
                            if (_2405 ? (_2406 ? (!_2407) : true) : true)
                            {
                                _25077 = _2402;
                                _25079 = _1972;
                                _25081 = 0u;
                                _25083 = _2404;
                                _25085 = 0u;
                                _25087 = _1803;
                            }
                            else
                            {
                                uint _2411 = 12u & _1972;
                                bool _2412 = 12u == _2411;
                                uint _2487;
                                uint _2488;
                                uint _2489;
                                if (_2412)
                                {
                                    uint _2479;
                                    uint _2480;
                                    if (1u == (1u & (_1972 >> 5u)))
                                    {
                                        precise float _2416 = 255.0f * _2390.w;
                                        precise float _2419 = 255.0f * _2390.z;
                                        uint _2423 = uint((_2390.z == 0.0f) ? 0.0f : _2419);
                                        bool _2426 = 32767u < ((uint((_2390.w == 0.0f) ? 0.0f : _2416) << 8u) + _2423);
                                        uint _2453;
                                        if (_2426)
                                        {
                                            uint _2432 = asuint(asfloat(table_lists.Load<uint>((_966 >> 2u) * 4 + 0)));
                                            uint _2433 = min(_2432, NULL_SLOT);
                                            uint _2442 = asuint(asfloat(view_shifts.Load<uint>((min((min(_2432, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                                            uint _2443 = 1504u + _2442;
                                            _2453 = asuint(asfloat(heap_ByteAddressBuffer(_2433).Load<uint>((min(((_2443 < _2442) ? 1504u : _2443), 2147483584u) >> 2u) * 4 + 0)));
                                        }
                                        else
                                        {
                                            _2453 = 0u;
                                        }
                                        uint _25099;
                                        uint _25100;
                                        if (_2426)
                                        {
                                            _25099 = _2423;
                                            _25100 = _2453;
                                        }
                                        else
                                        {
                                            uint _2458 = asuint(asfloat(table_lists.Load<uint>((_966 >> 2u) * 4 + 0)));
                                            uint _2459 = min(_2458, NULL_SLOT);
                                            uint _2468 = asuint(asfloat(view_shifts.Load<uint>((min((min(_2458, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                                            uint _2469 = 1508u + _2468;
                                            _25099 = _2423;
                                            _25100 = asuint(asfloat(heap_ByteAddressBuffer(_2459).Load<uint>((min(((_2469 < _2468) ? 1508u : _2469), 2147483584u) >> 2u) * 4 + 0)));
                                        }
                                        _2479 = _25099;
                                        _2480 = _25100;
                                    }
                                    else
                                    {
                                        _2479 = _2404;
                                        _2480 = 0u;
                                    }
                                    _2487 = (_2405 && (_2406 && (_2407 && (0.0f < _1796.w)))) ? (16u | _1972) : _1972;
                                    _2488 = _2479;
                                    _2489 = _2480;
                                }
                                else
                                {
                                    _2487 = _2411;
                                    _2488 = _2404;
                                    _2489 = 0u;
                                }
                                uint _2584;
                                uint _2585;
                                uint _2586;
                                uint _2587;
                                if (_2412)
                                {
                                    _2584 = _2487;
                                    _2585 = _2488;
                                    _2586 = _2489;
                                    _2587 = _1803;
                                }
                                else
                                {
                                    uint _2490 = 10u & _1972;
                                    bool _2491 = 10u == _2490;
                                    uint _2492 = 16u | _1972;
                                    bool _2494 = 0.0f < _1796.w;
                                    uint _25089;
                                    uint _25090;
                                    uint _25092;
                                    if (_2491)
                                    {
                                        _25089 = _2491 ? ((_2405 && (_2406 && (_2407 && (_2491 && _2494)))) ? (_2491 ? _2492 : _2490) : _1972) : _2490;
                                        _25090 = _2488;
                                        _25092 = _1803;
                                    }
                                    else
                                    {
                                        uint _2501 = 32832u & _1972;
                                        uint _2578;
                                        uint _2579;
                                        uint _2580;
                                        if (32832u != _2501)
                                        {
                                            uint _2503 = 4096u & _1972;
                                            bool _2504 = 0u == _2503;
                                            uint _2549;
                                            uint _2550;
                                            uint _2551;
                                            if (_2504)
                                            {
                                                uint _2505 = 16u & _1972;
                                                bool _2506 = 0u == _2505;
                                                uint _2521;
                                                uint _2522;
                                                uint _2523;
                                                if (_2506)
                                                {
                                                    uint _2507 = 16897u & _1972;
                                                    bool _2509 = 0u == _2507;
                                                    bool _2516 = _2405 && (_2406 && (_2407 && (_2509 && ((0u != _1972) && _2494))));
                                                    _2521 = _2509 ? (_2516 ? _1803 : 0u) : 0u;
                                                    _2522 = _2509 ? (_2516 ? (_2509 ? _2492 : _1972) : _1972) : _1972;
                                                    _2523 = _2507;
                                                }
                                                else
                                                {
                                                    _2521 = _2505;
                                                    _2522 = _2501;
                                                    _2523 = _2488;
                                                }
                                                uint _25096;
                                                uint _25097;
                                                uint _25098;
                                                if (_2506)
                                                {
                                                    _25096 = _2521;
                                                    _25097 = _2522;
                                                    _25098 = _2523;
                                                }
                                                else
                                                {
                                                    bool _2524 = 27u == _1911;
                                                    precise float _2525 = 255.0f * _1796.w;
                                                    float _2540 = asfloat(_2524 ? asuint(float((_2524 ? (((_2524 ? uint(asfloat(_2524 ? asuint((_1796.w == 0.0f) ? 0.0f : _2525) : _2521)) : _2521) >> 4u) & 15u) : _2521) & 255u)) : _2521);
                                                    precise float _2541 = 0.066666670143604278564453125f * _2540;
                                                    _25096 = _2524 ? asuint((_2540 == 0.0f) ? 0.0f : _2541) : _1803;
                                                    _25097 = _1972;
                                                    _25098 = _2523;
                                                }
                                                _2549 = _25096;
                                                _2550 = _25097;
                                                _2551 = _25098;
                                            }
                                            else
                                            {
                                                _2549 = _2503;
                                                _2550 = _2501;
                                                _2551 = _2488;
                                            }
                                            uint _25093;
                                            uint _25094;
                                            uint _25095;
                                            if (_2504)
                                            {
                                                _25093 = _2549;
                                                _25094 = _2550;
                                                _25095 = _2551;
                                            }
                                            else
                                            {
                                                bool _2554 = 131088u == (131088u & _1972);
                                                precise float _2555 = 255.0f * _1796.w;
                                                float _2570 = asfloat(_2554 ? asuint(float((_2554 ? (((_2554 ? uint(asfloat(_2554 ? asuint((_1796.w == 0.0f) ? 0.0f : _2555) : 0u)) : 0u) >> 4u) & 15u) : 0u) & 255u)) : 0u);
                                                precise float _2571 = 0.066666670143604278564453125f * _2570;
                                                _25093 = _2554 ? asuint((_2570 == 0.0f) ? 0.0f : _2571) : 0u;
                                                _25094 = _1972;
                                                _25095 = _2551;
                                            }
                                            _2578 = _25093;
                                            _2579 = _25094;
                                            _2580 = _25095;
                                        }
                                        else
                                        {
                                            _2578 = 0u;
                                            _2579 = _1972;
                                            _2580 = _2488;
                                        }
                                        _25089 = _2579;
                                        _25090 = _2580;
                                        _25092 = _2578;
                                    }
                                    _2584 = _25089;
                                    _2585 = _25090;
                                    _2586 = 0u;
                                    _2587 = _25092;
                                }
                                _25077 = _2584;
                                _25079 = _2584;
                                _25081 = _2587;
                                _25083 = _2585;
                                _25085 = _2586;
                                _25087 = _2587;
                            }
                            _25078 = _25077;
                            _25080 = _25079;
                            _25082 = _25081;
                            _25084 = _25083;
                            _25086 = _25085;
                            _25088 = _25087;
                        }
                        else
                        {
                            _25078 = _2400;
                            _25080 = _1972;
                            _25082 = 0u;
                            _25084 = _1801;
                            _25086 = 0u;
                            _25088 = _1803;
                        }
                        _2594 = _25078;
                        _2595 = _25080;
                        _2596 = _25082;
                        _2597 = _25084;
                        _2598 = _25086;
                        _2599 = _25088;
                    }
                    else
                    {
                        _2594 = asuint((_2349 || (_2299 == 0.0f)) ? 0.0f : _2357);
                        _2595 = _1972;
                        _2596 = asuint(_1796.y);
                        _2597 = _1801;
                        _2598 = _2388;
                        _2599 = _1803;
                    }
                    uint _25029;
                    uint _25031;
                    uint _25033;
                    uint _25035;
                    uint _25037;
                    uint _25039;
                    if (_2399)
                    {
                        _25029 = _2595;
                        _25031 = _2598;
                        _25033 = _2596;
                        _25035 = _1242;
                        _25037 = _1246;
                        _25039 = _1251;
                    }
                    else
                    {
                        uint _2614 = uint(mad(_2009, _523, _522));
                        uint _2622 = (1u << (_2614 & 31u)) & asuint(heap_Buffer_float4(min(asuint(asfloat(table_lists.Load<uint>((min((((_164 + 160u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0))), NULL_SLOT)).Load(min((_2614 >> 5u), 134217727u)).x);
                        uint _2623 = 8192u & _2595;
                        bool _2625 = 0u != _2622;
                        bool _2626 = 0u == _2623;
                        uint _3146;
                        uint _3147;
                        uint _3148;
                        uint _3149;
                        uint _3150;
                        uint _3151;
                        uint _3152;
                        uint _3153;
                        uint _3154;
                        uint _3155;
                        uint _3156;
                        uint _3157;
                        uint _3158;
                        uint _3159;
                        if (_2626)
                        {
                            uint _2628 = 1u & (_2595 >> 10u);
                            uint _25051;
                            uint _25052;
                            uint _25054;
                            uint _25055;
                            uint _25056;
                            uint _25057;
                            uint _25058;
                            uint _25059;
                            uint _25060;
                            uint _25061;
                            uint _25062;
                            uint _25063;
                            uint _25064;
                            if (1u == _2628)
                            {
                                uint _2634 = asuint(asfloat(table_lists.Load<uint>((_966 >> 2u) * 4 + 0)));
                                uint _2635 = min(_2634, NULL_SLOT);
                                uint _2644 = asuint(asfloat(view_shifts.Load<uint>((min((min(_2634, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                                precise float _2645 = 255.0f * _1123.x;
                                precise float _2648 = 255.0f * _2390.y;
                                precise float _2652 = 255.0f * _2390.x;
                                uint _2655 = uint((_2390.y == 0.0f) ? 0.0f : _2648);
                                uint _2662 = ((_2655 << 8u) & 1792u) | uint((_2390.x == 0.0f) ? 0.0f : _2652);
                                uint _2664 = 1500u + _2644;
                                uint _2675 = (0u == (8u & _2655)) ? asuint(_2390.z) : 0u;
                                bool _2676 = 2047u != _2662;
                                uint _2923;
                                uint _2924;
                                uint _2925;
                                uint _2926;
                                uint _2927;
                                uint _2928;
                                uint _2929;
                                uint _2930;
                                uint _2931;
                                uint _2932;
                                uint _2933;
                                uint _2934;
                                if (_2676)
                                {
                                    uint _2686 = asuint(asfloat(table_lists.Load<uint>((min((((_164 + 480u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                                    uint _2687 = min(_2686, NULL_SLOT);
                                    uint _2696 = asuint(asfloat(view_shifts.Load<uint>((min((min(_2686, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                                    uint _2697 = _2662 * 32u;
                                    uint _2698 = _2697 + _2696;
                                    uint _2702 = min(((_2698 < _2696) ? _2697 : _2698), 2147483584u) >> 2u;
                                    float3 _2712 = asfloat(uint3(heap_ByteAddressBuffer(_2687).Load<uint>(_2702 * 4 + 0), heap_ByteAddressBuffer(_2687).Load<uint>((_2702 + 1u) * 4 + 0), heap_ByteAddressBuffer(_2687).Load<uint>((_2702 + 2u) * 4 + 0)));
                                    float _2713 = _2712.x;
                                    float _2714 = _2712.y;
                                    float _2715 = _2712.z;
                                    uint _2716 = _2697 + 12u;
                                    uint _2717 = _2716 + _2696;
                                    uint _2721 = min(((_2717 < _2696) ? _2716 : _2717), 2147483584u) >> 2u;
                                    float3 _2731 = asfloat(uint3(heap_ByteAddressBuffer(_2687).Load<uint>(_2721 * 4 + 0), heap_ByteAddressBuffer(_2687).Load<uint>((_2721 + 1u) * 4 + 0), heap_ByteAddressBuffer(_2687).Load<uint>((_2721 + 2u) * 4 + 0)));
                                    float _2732 = _2731.x;
                                    uint _2733 = asuint(_2732);
                                    float _2734 = _2731.y;
                                    uint _2735 = asuint(_2734);
                                    float _2736 = _2731.z;
                                    uint _2737 = asuint(_2736);
                                    precise float _2738 = _2714 * _2734;
                                    bool _2739 = _2714 == 0.0f;
                                    bool _2740 = _2734 == 0.0f;
                                    precise float _2745 = (-0.0f) - mad(_2715, _2736, mad(_2713, _2732, (_2739 || _2740) ? 0.0f : _2738));
                                    float _2746 = mad(_2734, _2745, _2714);
                                    float _2747 = mad(_2732, _2745, _2713);
                                    float _2748 = mad(_2736, _2745, _2715);
                                    precise float _2749 = _2746 * _2746;
                                    bool _2750 = _2746 == 0.0f;
                                    float _2754 = rsqrt(mad(_2748, _2748, mad(_2747, _2747, _2750 ? 0.0f : _2749)));
                                    precise float _2755 = _2746 * _2754;
                                    bool _2756 = _2754 == 0.0f;
                                    float _2758 = (_2750 || _2756) ? 0.0f : _2755;
                                    uint _2759 = asuint(_2758);
                                    precise float _2760 = _2748 * _2754;
                                    float _2763 = ((_2748 == 0.0f) || _2756) ? 0.0f : _2760;
                                    uint _2764 = asuint(_2763);
                                    precise float _2765 = _2736 * _2713;
                                    precise float _2770 = _2747 * _2754;
                                    float _2773 = ((_2747 == 0.0f) || _2756) ? 0.0f : _2770;
                                    uint _2774 = asuint(_2773);
                                    precise float _2775 = _2734 * _2715;
                                    precise float _2779 = (-0.0f) - (((_2736 == 0.0f) || (_2713 == 0.0f)) ? 0.0f : _2765);
                                    float _2780 = mad(_2732, _2715, _2779);
                                    precise float _2781 = (-0.0f) - ((_2740 || (_2715 == 0.0f)) ? 0.0f : _2775);
                                    float _2782 = mad(_2736, _2714, _2781);
                                    precise float _2783 = _2732 * _2714;
                                    precise float _2787 = _2780 * _2780;
                                    bool _2788 = _2780 == 0.0f;
                                    precise float _2790 = (-0.0f) - (((_2732 == 0.0f) || _2739) ? 0.0f : _2783);
                                    float _2791 = mad(_2734, _2713, _2790);
                                    float _2794 = rsqrt(mad(_2791, _2791, mad(_2782, _2782, _2788 ? 0.0f : _2787)));
                                    precise float _2795 = _2782 * _2794;
                                    bool _2797 = _2794 == 0.0f;
                                    float _2799 = ((_2782 == 0.0f) || _2797) ? 0.0f : _2795;
                                    uint _2800 = asuint(_2799);
                                    precise float _2801 = _2780 * _2794;
                                    float _2803 = (_2788 || _2797) ? 0.0f : _2801;
                                    uint _2804 = asuint(_2803);
                                    precise float _2805 = _2791 * _2794;
                                    float _2808 = ((_2791 == 0.0f) || _2797) ? 0.0f : _2805;
                                    uint _2809 = asuint(_2808);
                                    uint _25065;
                                    uint _25066;
                                    uint _25067;
                                    uint _25068;
                                    uint _25069;
                                    uint _25070;
                                    uint _25071;
                                    uint _25072;
                                    uint _25073;
                                    uint _25074;
                                    uint _25075;
                                    uint _25076;
                                    if (1.0f > _2390.z)
                                    {
                                        uint _2820 = asuint(asfloat(table_lists.Load<uint>((min((((_164 + 2112u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                                        bool _2822 = (_2820 >> 31u) != 0u;
                                        uint _2826 = min((_2822 ? HEAP_VIEW_SLOT : _2820), NULL_SLOT);
                                        uint _2830 = min(((_2822 ? (_2820 << 4u) : 0u) + 48u), 2147483584u) >> 2u;
                                        float4 _2838 = asfloat(uint4(_189, _189, heap_ByteAddressBuffer(_2826).Load<uint>((_2830 + 2u) * 4 + 0), heap_ByteAddressBuffer(_2826).Load<uint>((_2830 + 3u) * 4 + 0)));
                                        float _2839 = _2838.z;
                                        float _2840 = _2838.w;
                                        precise float _2854 = 1.0f - _2390.z;
                                        float _2855 = asfloat(_2596);
                                        precise float _2856 = _2840 * _2855;
                                        bool _2857 = _2840 == 0.0f;
                                        float _2861 = asfloat(_2597);
                                        precise float _2862 = _2840 * _2861;
                                        float4 _2868 = heap_Texture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((min((((_164 + 704u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0))), NULL_SLOT)).SampleLevel(_63, float2((_2857 || (_2855 == 0.0f)) ? 0.0f : _2856, (_2857 || (_2861 == 0.0f)) ? 0.0f : _2862), 0.0f);
                                        float _2872 = mad(_2868.y, 2.0f, -1.0f);
                                        float _2873 = mad(_2868.x, 2.0f, -1.0f);
                                        precise float _2874 = _2839 * _2872;
                                        bool _2875 = _2839 == 0.0f;
                                        float _2878 = (_2875 || (_2872 == 0.0f)) ? 0.0f : _2874;
                                        precise float _2879 = _2839 * _2873;
                                        float _2882 = (_2875 || (_2873 == 0.0f)) ? 0.0f : _2879;
                                        precise float _2883 = _2878 * _2803;
                                        bool _2884 = _2878 == 0.0f;
                                        precise float _2888 = _2878 * _2799;
                                        precise float _2892 = _2878 * _2808;
                                        float _2899 = mad(mad(_2882, _2758, (_2884 || (_2803 == 0.0f)) ? 0.0f : _2883), _2854, _1245);
                                        float _2900 = mad(mad(_2882, _2773, (_2884 || (_2799 == 0.0f)) ? 0.0f : _2888), _2854, _1241);
                                        float _2901 = mad(mad(_2882, _2763, (_2884 || (_2808 == 0.0f)) ? 0.0f : _2892), _2854, _1250);
                                        precise float _2902 = _2899 * _2899;
                                        bool _2903 = _2899 == 0.0f;
                                        float _2907 = rsqrt(mad(_2901, _2901, mad(_2900, _2900, _2903 ? 0.0f : _2902)));
                                        precise float _2908 = _2899 * _2907;
                                        bool _2909 = _2907 == 0.0f;
                                        precise float _2913 = _2900 * _2907;
                                        precise float _2918 = _2901 * _2907;
                                        _25065 = _2774;
                                        _25066 = _2764;
                                        _25067 = _2759;
                                        _25068 = _2733;
                                        _25069 = _2735;
                                        _25070 = _2737;
                                        _25071 = asuint(((_2900 == 0.0f) || _2909) ? 0.0f : _2913);
                                        _25072 = asuint((_2903 || _2909) ? 0.0f : _2908);
                                        _25073 = asuint(((_2901 == 0.0f) || _2909) ? 0.0f : _2918);
                                        _25074 = _2800;
                                        _25075 = _2809;
                                        _25076 = _2804;
                                    }
                                    else
                                    {
                                        _25065 = _2774;
                                        _25066 = _2764;
                                        _25067 = _2759;
                                        _25068 = _2733;
                                        _25069 = _2735;
                                        _25070 = _2737;
                                        _25071 = _1242;
                                        _25072 = _1246;
                                        _25073 = _1251;
                                        _25074 = _2800;
                                        _25075 = _2809;
                                        _25076 = _2804;
                                    }
                                    _2923 = _25065;
                                    _2924 = _25066;
                                    _2925 = _25067;
                                    _2926 = _25068;
                                    _2927 = _25069;
                                    _2928 = _25070;
                                    _2929 = _25071;
                                    _2930 = _25072;
                                    _2931 = _25073;
                                    _2932 = _25074;
                                    _2933 = _25075;
                                    _2934 = _25076;
                                }
                                else
                                {
                                    _2923 = 1065353216u;
                                    _2924 = 0u;
                                    _2925 = 0u;
                                    _2926 = 0u;
                                    _2927 = 0u;
                                    _2928 = 1065353216u;
                                    _2929 = _1242;
                                    _2930 = _1246;
                                    _2931 = _1251;
                                    _2932 = 0u;
                                    _2933 = 0u;
                                    _2934 = 1065353216u;
                                }
                                float _2935 = asfloat(_2930);
                                precise float _2936 = _2355 - _2935;
                                float _2937 = asfloat(_2929);
                                precise float _2938 = _2351 - _2937;
                                float _2940 = asfloat(_2931);
                                precise float _2941 = asfloat(_2594) - _2940;
                                float _2942 = asfloat(_2675);
                                float _2945 = mad(_2936, _2320, _2935);
                                float _2946 = mad(_2938, _2320, _2937);
                                float _2947 = mad(_2941, _2320, _2940);
                                precise float _2949 = _2945 * _2945;
                                bool _2950 = _2945 == 0.0f;
                                float _2954 = rsqrt(mad(_2947, _2947, mad(_2946, _2946, _2950 ? 0.0f : _2949)));
                                precise float _2955 = _2954 * _2946;
                                bool _2956 = _2954 == 0.0f;
                                precise float _2961 = _2954 * _2945;
                                precise float _2965 = _2954 * _2947;
                                uint _3126;
                                uint _3127;
                                uint _3128;
                                uint _3129;
                                uint _3130;
                                uint _3131;
                                uint _3132;
                                if ((0.01960784383118152618408203125f < _2942) ? (!_2676) : true)
                                {
                                    _3126 = _2675;
                                    _3127 = _2924;
                                    _3128 = 1u | _2595;
                                    _3129 = _2926;
                                    _3130 = _1242;
                                    _3131 = _1246;
                                    _3132 = _1251;
                                }
                                else
                                {
                                    float _2973 = mad(asfloat(_2597), 2.0f, -1.0f);
                                    float _2975 = mad(asfloat(_2596), 2.0f, -1.0f);
                                    uint _2984 = asuint(asfloat(table_lists.Load<uint>((min((((_164 + 2112u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                                    bool _2986 = (_2984 >> 31u) != 0u;
                                    uint _2990 = min((_2986 ? HEAP_VIEW_SLOT : _2984), NULL_SLOT);
                                    uint _2994 = min(((_2986 ? (_2984 << 4u) : 0u) + 80u), 2147483584u) >> 2u;
                                    float3 _3004 = asfloat(uint3(heap_ByteAddressBuffer(_2990).Load<uint>(_2994 * 4 + 0), heap_ByteAddressBuffer(_2990).Load<uint>((_2994 + 1u) * 4 + 0), heap_ByteAddressBuffer(_2990).Load<uint>((_2994 + 2u) * 4 + 0)));
                                    float _3005 = _3004.x;
                                    float _3006 = _3004.y;
                                    float _3007 = _3004.z;
                                    precise float _3010 = _2973 * _2973;
                                    float _3013 = asfloat(_2925);
                                    precise float _3014 = _3013 * _2975;
                                    bool _3016 = _2975 == 0.0f;
                                    float _3019 = asfloat(_2923);
                                    precise float _3020 = _3019 * _2975;
                                    float _3026 = mad(asfloat(_2934), _2973, ((_3013 == 0.0f) || _3016) ? 0.0f : _3014);
                                    float _3027 = asfloat(_2924);
                                    precise float _3028 = _3027 * _2975;
                                    float _3033 = mad(asfloat(_2932), _2973, ((_3019 == 0.0f) || _3016) ? 0.0f : _3020);
                                    float _3034 = sqrt(mad(_2975, _2975, (_2973 == 0.0f) ? 0.0f : _3010));
                                    precise float _3035 = _3026 * _3026;
                                    float _3039 = mad(asfloat(_2933), _2973, ((_3027 == 0.0f) || _3016) ? 0.0f : _3028);
                                    precise float _3041 = _3005 * _3034;
                                    float _3048 = log2(clamp(((_3005 == 0.0f) || (_3034 == 0.0f)) ? 0.0f : _3041, 0.0f, 1.0f));
                                    float _3049 = rsqrt(mad(_3039, _3039, mad(_3033, _3033, (_3026 == 0.0f) ? 0.0f : _3035)));
                                    precise float _3050 = _3007 * _3048;
                                    precise float _3055 = (-0.0f) - _3026;
                                    float _3056 = asfloat(_2927);
                                    precise float _3057 = (-0.0f) - _3056;
                                    float _3058 = mad(_3055, _3049, _3057);
                                    precise float _3061 = (-0.0f) - _3033;
                                    float _3062 = asfloat(_2926);
                                    precise float _3063 = (-0.0f) - _3062;
                                    float _3064 = mad(_3061, _3049, _3063);
                                    precise float _3065 = (-0.0f) - _3039;
                                    float _3066 = asfloat(_2928);
                                    precise float _3067 = (-0.0f) - _3066;
                                    float _3068 = mad(_3065, _3049, _3067);
                                    precise float _3069 = _3006 * _3058;
                                    bool _3070 = _3006 == 0.0f;
                                    precise float _3075 = _3006 * _3064;
                                    precise float _3080 = _3006 * _3068;
                                    precise float _3085 = (-0.0f) - exp2(((_3007 == 0.0f) || (_3048 == 0.0f)) ? 0.0f : _3050);
                                    float _3086 = mad(_3085, (_3070 || (_3058 == 0.0f)) ? 0.0f : _3069, mad(_3006, _3058, _3056));
                                    float _3087 = mad(_3085, (_3070 || (_3064 == 0.0f)) ? 0.0f : _3075, mad(_3006, _3064, _3062));
                                    float _3089 = mad(_3085, (_3070 || (_3068 == 0.0f)) ? 0.0f : _3080, mad(_3006, _3068, _3066));
                                    precise float _3090 = _3086 * _3086;
                                    float _3095 = rsqrt(mad(_3089, _3089, mad(_3087, _3087, (_3086 == 0.0f) ? 0.0f : _3090)));
                                    precise float _3096 = (-0.0f) - _1245;
                                    precise float _3098 = (-0.0f) - _1241;
                                    float _3101 = mad(mad(_3086, _3095, _3096), _2942, _1245);
                                    float _3102 = mad(mad(_3087, _3095, _3098), _2942, _1241);
                                    float _3103 = mad(mad(_3089, _3095, _1274), _2942, _1250);
                                    precise float _3104 = _3101 * _3101;
                                    bool _3105 = _3101 == 0.0f;
                                    float _3109 = rsqrt(mad(_3103, _3103, mad(_3102, _3102, _3105 ? 0.0f : _3104)));
                                    precise float _3111 = _3102 * _3109;
                                    bool _3113 = _3109 == 0.0f;
                                    precise float _3117 = _3101 * _3109;
                                    precise float _3121 = _3103 * _3109;
                                    _3126 = asuint(_3109);
                                    _3127 = asuint(_3058);
                                    _3128 = 2053u | _2595;
                                    _3129 = asuint(_3087);
                                    _3130 = asuint(((_3102 == 0.0f) || _3113) ? 0.0f : _3111);
                                    _3131 = asuint((_3105 || _3113) ? 0.0f : _3117);
                                    _3132 = asuint(((_3103 == 0.0f) || _3113) ? 0.0f : _3121);
                                }
                                _25051 = asuint((_2956 || (_2947 == 0.0f)) ? 0.0f : _2965);
                                _25052 = _3128;
                                _25054 = _3126;
                                _25055 = asuint(asfloat(heap_ByteAddressBuffer(_2635).Load<uint>((min(((_2664 < _2644) ? 1500u : _2664), 2147483584u) >> 2u) * 4 + 0)));
                                _25056 = (uint((_1123.x == 0.0f) ? 0.0f : _2645) >> 6u) & 1u;
                                _25057 = _2321;
                                _25058 = asuint((_2956 || _2950) ? 0.0f : _2961);
                                _25059 = asuint((_2956 || (_2946 == 0.0f)) ? 0.0f : _2955);
                                _25060 = _3127;
                                _25061 = _3129;
                                _25062 = _3130;
                                _25063 = _3131;
                                _25064 = _3132;
                            }
                            else
                            {
                                _25051 = _2594;
                                _25052 = _2595;
                                _25054 = _1126;
                                _25055 = 0u;
                                _25056 = 0u;
                                _25057 = 0u;
                                _25058 = _2356;
                                _25059 = _2352;
                                _25060 = _2393;
                                _25061 = _2628;
                                _25062 = _1242;
                                _25063 = _1246;
                                _25064 = _1251;
                            }
                            _3146 = _25051;
                            _3147 = _25052;
                            _3148 = 0u;
                            _3149 = _25054;
                            _3150 = _25055;
                            _3151 = _25056;
                            _3152 = _25057;
                            _3153 = _25058;
                            _3154 = _25059;
                            _3155 = _25060;
                            _3156 = _25061;
                            _3157 = _25062;
                            _3158 = _25063;
                            _3159 = _25064;
                        }
                        else
                        {
                            _3146 = _2594;
                            _3147 = _2595;
                            _3148 = _2596;
                            _3149 = _1126;
                            _3150 = _2623;
                            _3151 = _1911;
                            _3152 = _2599;
                            _3153 = _2356;
                            _3154 = _2352;
                            _3155 = _2393;
                            _3156 = asuint(_2390.w);
                            _3157 = _1242;
                            _3158 = _1246;
                            _3159 = _1251;
                        }
                        uint _3218;
                        uint _3219;
                        uint _3220;
                        uint _3221;
                        uint _3222;
                        uint _3223;
                        uint _3224;
                        uint _3225;
                        uint _3226;
                        uint _3227;
                        uint _3228;
                        if (_2626)
                        {
                            _3218 = _3146;
                            _3219 = _3147;
                            _3220 = _3148;
                            _3221 = _3150;
                            _3222 = _3151;
                            _3223 = _3152;
                            _3224 = _3153;
                            _3225 = _3154;
                            _3226 = _3157;
                            _3227 = _3158;
                            _3228 = _3159;
                        }
                        else
                        {
                            float _3160 = asfloat(_3155);
                            precise float _3161 = 255.0f * _3160;
                            uint _3164 = 16u | _3147;
                            uint _3165 = uint((_3160 == 0.0f) ? 0.0f : _3161);
                            uint _3167 = 127u & _3165;
                            uint _3169 = (_3165 & 128u) | _2622;
                            bool _3170 = 0u != _3169;
                            float _3171 = asfloat(_3149);
                            precise float _3172 = 255.0f * _3171;
                            uint _3182 = _3170 ? (((_3170 ? uint(asfloat(_3170 ? asuint((_3171 == 0.0f) ? 0.0f : _3172) : _3169)) : _3169) >> 6u) & 1u) : 0u;
                            uint _25040;
                            uint _25041;
                            uint _25042;
                            uint _25043;
                            uint _25044;
                            uint _25045;
                            uint _25046;
                            uint _25047;
                            uint _25048;
                            uint _25049;
                            uint _25050;
                            if (_2625)
                            {
                                precise float _3184 = asfloat(_3153) - _1245;
                                precise float _3186 = asfloat(_3154) - _1241;
                                precise float _3188 = asfloat(_3146) - _1250;
                                float _3189 = asfloat(_2625 ? _2321 : 0u);
                                float _3190 = mad(_3189, _3184, _1245);
                                float _3191 = mad(_3189, _3186, _1241);
                                float _3192 = mad(_3189, _3188, _1250);
                                precise float _3193 = _3190 * _3190;
                                bool _3194 = _3190 == 0.0f;
                                float _3198 = rsqrt(mad(_3192, _3192, mad(_3191, _3191, _3194 ? 0.0f : _3193)));
                                precise float _3199 = _3198 * _3191;
                                bool _3200 = _3198 == 0.0f;
                                precise float _3205 = _3198 * _3190;
                                precise float _3209 = _3198 * _3192;
                                _25040 = asuint((_3200 || (_3192 == 0.0f)) ? 0.0f : _3209);
                                _25041 = _3164;
                                _25042 = _3156;
                                _25043 = _3167;
                                _25044 = _3182;
                                _25045 = _2321;
                                _25046 = asuint((_3200 || _3194) ? 0.0f : _3205);
                                _25047 = asuint((_3200 || (_3191 == 0.0f)) ? 0.0f : _3199);
                                _25048 = _1242;
                                _25049 = _1246;
                                _25050 = _1251;
                            }
                            else
                            {
                                _25040 = _3146;
                                _25041 = _3164;
                                _25042 = _3156;
                                _25043 = _3167;
                                _25044 = _3182;
                                _25045 = 0u;
                                _25046 = _3153;
                                _25047 = _3154;
                                _25048 = _1242;
                                _25049 = _1246;
                                _25050 = _1251;
                            }
                            _3218 = _25040;
                            _3219 = _25041;
                            _3220 = _25042;
                            _3221 = _25043;
                            _3222 = _25044;
                            _3223 = _25045;
                            _3224 = _25046;
                            _3225 = _25047;
                            _3226 = _25048;
                            _3227 = _25049;
                            _3228 = _25050;
                        }
                        uint _25028;
                        uint _25030;
                        uint _25032;
                        uint _25034;
                        uint _25036;
                        uint _25038;
                        if ((0u != _3222) ? (!(0u != ((_3219 & 1024u) | _2622))) : true)
                        {
                            _25028 = _3219;
                            _25030 = _3221;
                            _25032 = _3220;
                            _25034 = _3226;
                            _25036 = _3227;
                            _25038 = _3228;
                        }
                        else
                        {
                            float _3237 = asfloat(_3227);
                            precise float _3238 = asfloat(_3224) - _3237;
                            float _3240 = asfloat(_3226);
                            precise float _3241 = asfloat(_3225) - _3240;
                            float _3243 = asfloat(_3228);
                            precise float _3244 = asfloat(_3218) - _3243;
                            float _3245 = asfloat(_3223);
                            float _3246 = mad(_3245, _3238, _3237);
                            float _3247 = mad(_3245, _3241, _3240);
                            float _3248 = mad(_3245, _3244, _3243);
                            precise float _3249 = _3246 * _3246;
                            bool _3250 = _3246 == 0.0f;
                            float _3254 = rsqrt(mad(_3248, _3248, mad(_3247, _3247, _3250 ? 0.0f : _3249)));
                            precise float _3255 = _3254 * _3247;
                            bool _3256 = _3254 == 0.0f;
                            precise float _3261 = _3254 * _3246;
                            precise float _3265 = _3254 * _3248;
                            _25028 = _3219;
                            _25030 = _3221;
                            _25032 = _3220;
                            _25034 = asuint((_3256 || (_3247 == 0.0f)) ? 0.0f : _3255);
                            _25036 = asuint((_3256 || _3250) ? 0.0f : _3261);
                            _25038 = asuint((_3256 || (_3248 == 0.0f)) ? 0.0f : _3265);
                        }
                        _25029 = _25028;
                        _25031 = _25030;
                        _25033 = _25032;
                        _25035 = _25034;
                        _25037 = _25036;
                        _25039 = _25038;
                    }
                    _3276 = _25029;
                    _3277 = _25031;
                    _3278 = _25033;
                    _3279 = _25035;
                    _3280 = _25037;
                    _3281 = _25039;
                }
                else
                {
                    _3276 = _1972;
                    _3277 = 0u;
                    _3278 = _1803;
                    _3279 = _1242;
                    _3280 = _1246;
                    _3281 = _1251;
                }
                precise float _3282 = _1556.x - _1558;
                float _3283 = mad(_3282, _1588, _1558);
                uint _3314;
                if (_1599)
                {
                    uint _3289 = asuint(asfloat(table_lists.Load<uint>((_169 >> 2u) * 4 + 0)));
                    bool _3291 = (_3289 >> 31u) != 0u;
                    uint _3295 = min((_3291 ? HEAP_VIEW_SLOT : _3289), NULL_SLOT);
                    uint _3299 = min(((_3291 ? (_3289 << 4u) : 0u) + 192u), 2147483584u) >> 2u;
                    float2 _3306 = asfloat(uint2(heap_ByteAddressBuffer(_3295).Load<uint>(_3299 * 4 + 0), heap_ByteAddressBuffer(_3295).Load<uint>((_3299 + 1u) * 4 + 0)));
                    float _3308 = _3306.y;
                    precise float _3309 = _3306.x - _3308;
                    precise float _3310 = _3308 - _3283;
                    _3314 = asuint(mad(mad(_3309, _1588, _3310), _1598, _3283));
                }
                else
                {
                    _3314 = asuint(_3283);
                }
                precise float _3315 = _1897 * _1245;
                bool _3316 = _1897 == 0.0f;
                float _3319 = asfloat(_3278);
                float _3322 = mad(_1907, _1250, mad(_1895, _1241, (_3316 || _1254) ? 0.0f : _3315));
                uint _8234;
                uint _8235;
                uint _8236;
                uint _8237;
                uint _8238;
                bool _24523;
                bool _25129;
                if (countbits(WaveActiveBallot((0.0f == _3319) ? (!(0.0f >= _3322)) : true).x) != 0u)
                {
                    uint _3341 = asuint(heap_Texture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((_290 >> 2u) * 4 + 0))), NULL_SLOT)).Load(int3(uint2(_413, _414), 0u)).y);
                    float _3342 = asfloat(_3280);
                    precise float _3343 = _2369 * _3342;
                    bool _3350 = 0.0f < _3319;
                    float _3355 = mad(((_2337 == 0.0f) || _2364) ? 0.0f : _2370, asfloat(_3281), mad(((_2329 == 0.0f) || _2364) ? 0.0f : _2362, asfloat(_3279), ((_2369 == 0.0f) || (_3342 == 0.0f)) ? 0.0f : _3343));
                    precise float _3356 = _3355 * _3355;
                    float _3358 = (_3355 == 0.0f) ? 0.0f : _3356;
                    precise float _3359 = (-0.0f) - _3358;
                    float _3361 = clamp(mad(_3359, _3358, 1.0f), 0.0f, 1.0f);
                    uint _3366 = asuint(asfloat(table_lists.Load<uint>((_1825 >> 2u) * 4 + 0)));
                    bool _3368 = (_3366 >> 31u) != 0u;
                    uint _3372 = min((_3368 ? HEAP_VIEW_SLOT : _3366), NULL_SLOT);
                    uint _3376 = min(((_3368 ? (_3366 << 4u) : 0u) + 256u), 2147483584u) >> 2u;
                    float2 _3383 = asfloat(uint2(heap_ByteAddressBuffer(_3372).Load<uint>(_3376 * 4 + 0), heap_ByteAddressBuffer(_3372).Load<uint>((_3376 + 1u) * 4 + 0)));
                    float _3384 = _3383.x;
                    uint _3386 = 7u & _3341;
                    bool _3388 = 5u != _3386;
                    bool _3394 = 1u == (3u & _3341);
                    precise float _3395 = 0.0024999999441206455230712890625f * _1142;
                    float _3399 = asfloat((_3350 && ((0u == (3104u & _3276)) && _3388)) ? 1000593162u : 981668463u);
                    float _3400 = mad((_1676 == 0.0f) ? 0.0f : _1682, _3399, _3399);
                    uint _3401 = _3394 ? 0u : asuint(_1145 ? 0.0f : _3395);
                    precise float _3402 = _3400 * _3361;
                    float _3406 = ((_3400 == 0.0f) || (_3361 == 0.0f)) ? 0.0f : _3402;
                    uint _3407 = asuint(_3406);
                    float _3415 = (((_3407 | _3401) & 2147483647u) == 0u) ? asfloat(_3407 & _3401) : max(_3406, asfloat(_3401));
                    uint _3416 = _1599 ? 16u : 32u;
                    uint _3418 = asuint(mad(_3415, _1241, _1147));
                    uint _3420 = asuint(mad(_3415, _1245, _1223));
                    uint _3422 = asuint(mad(_3415, _1250, _1151));
                    uint _3549;
                    if (_3384 <= _1142)
                    {
                        uint _3428 = asuint(asfloat(table_lists.Load<uint>((_966 >> 2u) * 4 + 0)));
                        uint _3429 = min(_3428, NULL_SLOT);
                        uint _3438 = asuint(asfloat(view_shifts.Load<uint>((min((min(_3428, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                        uint _3439 = 1532u + _3438;
                        uint _3449 = 1536u + _3438;
                        uint _3459 = 1520u + _3438;
                        float _3471 = float(asuint(asfloat(heap_ByteAddressBuffer(_3429).Load<uint>((min(((_3439 < _3438) ? 1532u : _3439), 2147483584u) >> 2u) * 4 + 0))) + _413);
                        float _3472 = float(asuint(asfloat(heap_ByteAddressBuffer(_3429).Load<uint>((min(((_3449 < _3438) ? 1536u : _3449), 2147483584u) >> 2u) * 4 + 0))) + _414);
                        precise float _3473 = 0.3333333432674407958984375f * _3471;
                        float _3476 = (_3471 == 0.0f) ? 0.0f : _3473;
                        precise float _3477 = 0.3333333432674407958984375f * _3472;
                        float _3479 = (_3472 == 0.0f) ? 0.0f : _3477;
                        float _3480 = frac(_3476);
                        float _3482 = (_3480 >= 1.0f) ? 0.999999940395355224609375f : _3480;
                        precise float _3484 = (-0.0f) - _3476;
                        precise float _3486 = (-0.0f) - _3482;
                        float _3487 = (_3476 >= _3484) ? _3482 : _3486;
                        float _3488 = frac(_3479);
                        float _3490 = (_3488 >= 1.0f) ? 0.999999940395355224609375f : _3488;
                        precise float _3491 = (-0.0f) - _3479;
                        precise float _3493 = 3.0f * _3487;
                        precise float _3496 = (-0.0f) - _3490;
                        uint _3501 = asuint(asfloat(heap_ByteAddressBuffer(_3429).Load<uint>((min(((_3459 < _3438) ? 1520u : _3459), 2147483584u) >> 2u) * 4 + 0))) + uint(int(mad(9.0f, (_3479 >= _3491) ? _3490 : _3496, (_3487 == 0.0f) ? 0.0f : _3493)));
                        uint _3509 = uint((954437177ull * uint64_t(_3501)) >> 32ull) >> 1u;
                        uint _3512 = _3501 - ((_3509 << 3u) + _3509);
                        bool _3513 = 0u != _3512;
                        float _3529 = asfloat(_3513 ? asuint(float((_3513 ? ((407331666u >> ((_3513 ? (28u & (_3513 ? ((_3512 << 2u) + 28u) : 1063675494u)) : 1063675494u) & 31u)) & 15u) : 1063675494u) & 255u)) : 1063675494u);
                        precise float _3530 = 0.100000001490116119384765625f * _3529;
                        precise float _3536 = _3383.y - _3384;
                        precise float _3537 = _1142 - _3384;
                        precise float _3538 = 1.0f / _3536;
                        precise float _3539 = _3537 * _3538;
                        _3549 = ((asfloat(_3513 ? asuint((_3529 == 0.0f) ? 0.0f : _3530) : 1063675494u) > clamp(((_3537 == 0.0f) || (_3538 == 0.0f)) ? 0.0f : _3539, 0.0f, 1.0f)) ? 0u : 128u) | _3416;
                    }
                    else
                    {
                        _3549 = _3416;
                    }
                    bool _3550 = 0.0f > _3322;
                    uint _3698;
                    uint _3699;
                    uint _3700;
                    if (_3350 ? (_3388 ? (!_3550) : true) : true)
                    {
                        _3698 = _3418;
                        _3699 = _3420;
                        _3700 = _3422;
                    }
                    else
                    {
                        uint _3624;
                        if (0u == _3386)
                        {
                            uint _3564 = asuint(asfloat(table_lists.Load<uint>((min((((_164 + 608u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                            uint _3565 = min(_3564, NULL_SLOT);
                            uint _3574 = asuint(asfloat(view_shifts.Load<uint>((min((min(_3564, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                            uint _3576 = (((uint((_1123.w == 0.0f) ? 0.0f : _1874) << 8u) | uint((_1123.z == 0.0f) ? 0.0f : _1871)) * 48u) + 12u;
                            uint _3577 = _3576 + _3574;
                            uint _3594 = asuint(asfloat(table_lists.Load<uint>((min((((_164 + 96u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                            uint _3595 = min(_3594, NULL_SLOT);
                            uint _3604 = asuint(asfloat(view_shifts.Load<uint>((min((min(_3594, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                            uint _3607 = ((asuint(asfloat(heap_ByteAddressBuffer(_3565).Load<uint>((min(((_3577 < _3574) ? _3576 : _3577), 2147483584u) >> 2u) * 4 + 0))) >> 16u) * 32u) + 24u;
                            uint _3608 = _3607 + _3604;
                            _3624 = (_3350 && (_3388 && (_3550 && (1u == (1u & (asuint(asfloat(heap_ByteAddressBuffer(_3595).Load<uint>((min(((_3608 < _3604) ? _3607 : _3608), 2147483584u) >> 2u) * 4 + 0))) >> 20u)))))) ? 4294967295u : 0u;
                        }
                        else
                        {
                            _3624 = 0u;
                        }
                        uint _25025;
                        uint _25026;
                        uint _25027;
                        if (4294967295u == _3624)
                        {
                            _25025 = _3418;
                            _25026 = _3420;
                            _25027 = _3422;
                        }
                        else
                        {
                            uint _3689;
                            if (0u != _3277)
                            {
                                uint _3639 = asuint(asfloat(table_lists.Load<uint>((min((((_164 + 640u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                                uint _3640 = min(_3639, NULL_SLOT);
                                uint _3649 = asuint(asfloat(view_shifts.Load<uint>((min((min(_3639, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                                precise float _3650 = 1.0f - _3319;
                                float _3651 = log2(_3650);
                                uint _3652 = _3277 * 48u;
                                uint _3653 = _3652 + 36u;
                                uint _3654 = _3653 + _3649;
                                float _3661 = asfloat(heap_ByteAddressBuffer(_3640).Load<uint>((min(((_3654 < _3649) ? _3653 : _3654), 2147483584u) >> 2u) * 4 + 0));
                                uint _3662 = _3652 + 40u;
                                uint _3663 = _3662 + _3649;
                                float _3670 = asfloat(heap_ByteAddressBuffer(_3640).Load<uint>((min(((_3663 < _3649) ? _3662 : _3663), 2147483584u) >> 2u) * 4 + 0));
                                uint _3671 = _3652 + 44u;
                                uint _3672 = _3671 + _3649;
                                precise float _3680 = _3651 * _3661;
                                precise float _3685 = asfloat(heap_ByteAddressBuffer(_3640).Load<uint>((min(((_3672 < _3649) ? _3671 : _3672), 2147483584u) >> 2u) * 4 + 0)) - _3670;
                                _3689 = asuint(mad(exp2(((_3651 == 0.0f) || (_3661 == 0.0f)) ? 0.0f : _3680), _3685, _3670));
                            }
                            else
                            {
                                _3689 = _3394 ? 1022739087u : 1036831949u;
                            }
                            precise float _3691 = (-0.0f) - asfloat(_3689);
                            _25025 = asuint(mad(_3691, _1241, _1147));
                            _25026 = asuint(mad(_3691, _1245, _1223));
                            _25027 = asuint(mad(_3691, _1250, _1151));
                        }
                        _3698 = _25025;
                        _3699 = _25026;
                        _3700 = _25027;
                    }
                    float _3701 = abs(_3322);
                    uint _3703 = asuint(_3701);
                    float _3710 = asfloat(_1252 ? asuint(mad(0.5f, asfloat(_1252 ? asuint(((_1291 & 2147483647u) == 0u) ? asfloat(_1291) : min(_1287, _1288)) : asuint(_1235)), asfloat(_1252 ? asuint((_1318 == 0.0f) ? 0.0f : _1319) : 0u))) : 0u);
                    precise float _3711 = _3710 + _573;
                    uint _3712 = asuint(_3711);
                    precise float _3713 = 8.5f + _3710;
                    precise float _3715 = 1.0f / ((((1036831949u | _3703) & 2147483647u) == 0u) ? asfloat(1036831949u & _3703) : max(0.100000001490116119384765625f, _3701));
                    uint4 _3724 = WaveActiveBallot(true);
                    precise float _3727 = (-140.0f) + _1142;
                    uint _3729 = 516u | _3549;
                    uint _3737 = countbits((WaveGetLaneIndex() >= 32u) ? 4294967295u : ((1u << (WaveGetLaneIndex() & 31u)) - 1u));
                    precise float _3738 = 0.01666666753590106964111328125f * _3727;
                    float _3742 = clamp((_3727 == 0.0f) ? 0.0f : _3738, 0.0f, 1.0f);
                    precise float _3745 = (-2.0f) * _3742;
                    precise float _3746 = _3745 + 3.0f;
                    uint _3747 = _270 & 65535u;
                    precise float _3749 = mad(0.20000000298023223876953125f, _3715, _3713) + ((((981668463u | _3712) & 2147483647u) == 0u) ? asfloat(981668463u & _3712) : max(0.001000000047497451305389404296875f, _3711));
                    uint _3756 = uint((uint64_t(_266) | (uint64_t(_3747) << 32ull)) >> 8ull);
                    precise float _3757 = _3742 * _3742;
                    float _3759 = (_3742 == 0.0f) ? 0.0f : _3757;
                    precise float _3760 = (-5.0f) * _3759;
                    uint _3764 = WaveReadLaneAt(_3756, firstbitlow(_3724.x));
                    float _3765 = mad((_3759 == 0.0f) ? 0.0f : _3760, _3746, _3749);
                    uint64_t _3767 = uint64_t(_3764) << 8ull;
                    uint _3771 = uint(_3767) | 48u;
                    uint _3776 = min(((_3771 >> 16u) | ((uint(_3767 >> 32ull) & 255u) << 16u)), 2097151u);
                    uint _3779 = min((_3776 << 3u), 2147483584u) >> 2u;
                    float2 _3786 = asfloat(uint2(0u, 0u));
                    uint _3789 = asuint(_3786.x);
                    uint _3799 = min((_271 + _3789), NULL_SLOT);
                    uint _3809 = 1u;
                    bool _3810 = int(_3809) > int(0u);
                    uint4 _3811 = WaveActiveBallot(_3810);
                    uint _3812 = _3811.x;
                    uint _7270;
                    uint _7271;
                    uint _7272;
                    uint _7273;
                    uint _7274;
                    uint _7275;
                    uint _7276;
                    bool _24525;
                    bool _25128;
                    if (_3810)
                    {
                        // site 0 (console E 0x1cf8, X 0x2bf8): the walk is a host ray query of scene0; the root load before
                        // it (header +48) is the constant 1. The header comment says what each value is.
                        {
                            float3 rq_origin = float3(asfloat(_3698), asfloat(_3699), asfloat(_3700));
                            float3 rq_direction = float3(_1895, _1897, _1907);
                            float rq_tmin = max(_3765, 0.0f);
                            float rq_tmax = asfloat(1166016512u);
                            bool rq_hit = false;
                            float rq_t = 0.0f;
                            float2 rq_bary = 0.0f.xx;
                            bool rq_front = false;
                            uint rq_count = 0u;
                            if ((rq_tmin < rq_tmax) && !isnan(_3765) && !any(isnan(rq_origin)) && !any(isnan(rq_direction)))
                            {
                                RayQuery<RAY_FLAG_ACCEPT_FIRST_HIT_AND_END_SEARCH | RAY_FLAG_SKIP_PROCEDURAL_PRIMITIVES> rq;
                                RayDesc rq_ray = { rq_origin, rq_tmin, rq_direction, rq_tmax };
                                rq.TraceRayInline(scene0, _3729, 0xA0u, rq_ray);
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
                                        rq.CandidateInstanceID(), rq.CandidateInstanceContributionToHitGroupIndex(), rq.CandidateGeometryIndex(), _164, _1897, _3699, _1895, _3698, _1907, _3700, _64))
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
                            _7270 = rq_hit ? asuint(rq_bary.y) : 0u; // v35 BaryJ
                            _7271 = rq_hit ? asuint(rq_t) : 1166016512u; // v36 CommittedTOrEntry
                            _7272 = rq_hit ? asuint(rq_bary.x) : 0u; // v37 BaryI
                            _7273 = rq_hit ? 1u : 0u; // v38 Hit
                            _7274 = rq_hit ? 1u : 0u; // v41 Instance
                            _7275 = rq_count; // v42 count
                            _7276 = _3278; // the walk's scratch: its value at E
                            _25128 = false; // as at a walk left normally
                            _24525 = true; // as at a walk left normally
                        }
                    }
                    else
                    {
                        _7270 = 0u;
                        _7271 = 1166016512u;
                        _7272 = 0u;
                        _7273 = 0u;
                        _7274 = 0u;
                        _7275 = 0u;
                        _7276 = _3278;
                        _25128 = false;
                        _24525 = true;
                    }
                    uint _24886;
                    uint _24888;
                    uint _24890;
                    uint _24892;
                    uint _24894;
                    bool _25140;
                    if (_24525)
                    {
                        bool _7280 = 0u != _7273;
                        bool _7282 = 65534u < _7275;
                        bool _7284 = 0u != (_7280 ? ((4u > (4u & _7273)) ? 1u : 2u) : 0u);
                        uint _7555;
                        uint _7557;
                        uint _7558;
                        uint _7559;
                        uint _7560;
                        uint _7561;
                        uint _7562;
                        if (_7282 ? false : (!_7284))
                        {
                            _7555 = 3296329728u;
                            _7557 = 0u;
                            _7558 = 0u;
                            _7559 = 0u;
                            _7560 = _7273;
                            _7561 = 0u;
                            _7562 = 0u;
                        }
                        else
                        {
                            uint64_t _7291 = uint64_t(_7274 >> 3u) << 6ull;
                            uint _7292 = uint(_7291);
                            uint _7295 = _7292 + (_266 & 4294967040u);
                            bool _7296 = _7295 < _7292;
                            bool _7302 = 0u != _7274;
                            uint _7303 = 52u | _7295;
                            uint _7306 = ((((_3747 & 255u) + uint(_7291 >> 32ull)) + uint(_7282 ? _7296 : (_7284 && _7296))) & 255u) << 16u;
                            uint _7308 = min(((_7303 >> 16u) | _7306), 2097151u);
                            uint _7311 = min((_7308 << 3u), 2147483584u) >> 2u;
                            float2 _7318 = asfloat(uint2(0u, 0u));
                            uint _7321 = asuint(_7318.x);
                            uint _7331 = min((_271 + _7321), NULL_SLOT);
                            uint _7338 = rt_contribution;
                            bool _7343 = _7302 ? (!_7280) : true;
                            bool _7345 = _7282 ? _7343 : (_7284 ? _7343 : true);
                            uint _7441;
                            if (_7345)
                            {
                                _7441 = 0u;
                            }
                            else
                            {
                                uint _7346 = 60u | _7295;
                                uint _7350 = min(((_7346 >> 16u) | _7306), 2097151u);
                                uint _7353 = min((_7350 << 3u), 2147483584u) >> 2u;
                                float2 _7360 = asfloat(uint2(0u, 0u));
                                uint _7363 = asuint(_7360.x);
                                uint _7373 = min((_271 + _7363), NULL_SLOT);
                                uint _7380 = 0u;
                                uint64_t _7384 = uint64_t(_7273 >> 3u) << 6ull;
                                uint64_t _7389 = uint64_t(asuint(asfloat(_7380))) << 8ull;
                                uint _7390 = uint(_7389);
                                uint _7393 = _7390 + uint(_7384);
                                bool _7396 = _7302 && (_7280 && (_7393 < _7390));
                                uint _7402 = 48u | _7393;
                                uint _7407 = min(((_7402 >> 16u) | ((((uint(_7389 >> 32ull) + uint(_7384 >> 32ull)) + uint(_7282 ? _7396 : (_7284 && _7396))) & 255u) << 16u)), 2097151u);
                                uint _7410 = min((_7407 << 3u), 2147483584u) >> 2u;
                                float2 _7417 = asfloat(uint2(0u, 0u));
                                uint _7420 = asuint(_7417.x);
                                uint _7430 = min((_271 + _7420), NULL_SLOT);
                                _7441 = asuint(asfloat((rt_geometry << 8u))) >> 8u;
                            }
                            uint _7442 = _7441 + (16383u & asuint(asfloat(_7338)));
                            uint _24897;
                            uint _24899;
                            uint _24900;
                            uint _24901;
                            uint _24902;
                            uint _24903;
                            if (_7345)
                            {
                                _24897 = _7271;
                                _24899 = _7270;
                                _24900 = _7272;
                                _24901 = _7273;
                                _24902 = _7442;
                                _24903 = 4294967295u;
                            }
                            else
                            {
                                uint _7443 = 60u | _7295;
                                uint _7444 = 7u & _7273;
                                uint _7447 = min(((_7443 >> 16u) | _7306), 2097151u);
                                uint _7450 = min((_7447 << 3u), 2147483584u) >> 2u;
                                float2 _7457 = asfloat(uint2(0u, 0u));
                                uint _7460 = asuint(_7457.x);
                                uint _7470 = min((_271 + _7460), NULL_SLOT);
                                uint _7477 = 0u;
                                uint _7482 = (_7444 << 2u) + 52u;
                                uint64_t _7485 = uint64_t(_7273 >> 3u) << 6ull;
                                bool _7490 = _7302 && (_7280 && (2u > _7444));
                                uint _7493 = (_7282 ? _7490 : (_7284 && _7490)) ? _7482 : 52u;
                                uint _7494 = _7493 + uint(_7485);
                                bool _7497 = _7302 && (_7280 && (_7494 < _7493));
                                uint64_t _7503 = uint64_t(asuint(asfloat(_7477))) << 8ull;
                                uint _7507 = _7494 + uint(_7503);
                                bool _7510 = _7302 && (_7280 && (_7507 < _7494));
                                uint _7520 = min(((_7507 >> 16u) | (((((uint(_7485 >> 32ull) + uint(_7282 ? _7497 : (_7284 && _7497))) + uint(_7503 >> 32ull)) + uint(_7282 ? _7510 : (_7284 && _7510))) & 255u) << 16u)), 2097151u);
                                uint _7523 = min((_7520 << 3u), 2147483584u) >> 2u;
                                float2 _7530 = asfloat(uint2(0u, 0u));
                                uint _7533 = asuint(_7530.x);
                                uint _7543 = min((_271 + _7533), NULL_SLOT);
                                _24897 = _7271;
                                _24899 = _7270;
                                _24900 = _7272;
                                _24901 = _7482;
                                _24902 = _7442;
                                _24903 = asuint(asfloat(rt_primitive));
                            }
                            _7555 = _24897;
                            _7557 = 4294967295u;
                            _7558 = _24899;
                            _7559 = _24900;
                            _7560 = _24901;
                            _7561 = _24902;
                            _7562 = _24903;
                        }
                        uint _24885;
                        uint _24887;
                        uint _24889;
                        uint _24891;
                        uint _24893;
                        if (4294967295u == _7557)
                        {
                            uint _7567 = min((((_164 + 256u) >> 5u) << 2u), 2147483584u);
                            uint _7572 = asuint(asfloat(table_lists.Load<uint>((_7567 >> 2u) * 4 + 0)));
                            uint _7573 = min(_7572, NULL_SLOT);
                            uint _7582 = asuint(asfloat(view_shifts.Load<uint>((min((min(_7572, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                            uint _7587 = asuint(asfloat(table_lists.Load<uint>((_966 >> 2u) * 4 + 0)));
                            uint _7588 = min(_7587, NULL_SLOT);
                            uint _7597 = asuint(asfloat(view_shifts.Load<uint>((min((min(_7587, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                            uint _7598 = _7561 * 116u;
                            uint _7599 = _7598 + 8u;
                            uint _7600 = _7599 + _7582;
                            uint _7609 = _7598 + _7582;
                            uint _7618 = 1808u + _7597;
                            uint _8226;
                            if (asuint(asfloat(heap_ByteAddressBuffer(_7588).Load<uint>((min(((_7618 < _7597) ? 1808u : _7618), 2147483584u) >> 2u) * 4 + 0))) == asuint(asfloat(heap_ByteAddressBuffer(_7573).Load<uint>((min(((_7600 < _7582) ? _7599 : _7600), 2147483584u) >> 2u) * 4 + 0))))
                            {
                                uint _7633 = asuint(asfloat(table_lists.Load<uint>((_7567 >> 2u) * 4 + 0)));
                                uint _7634 = min(_7633, NULL_SLOT);
                                uint _7643 = asuint(asfloat(view_shifts.Load<uint>((min((min(_7633, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                                uint _7644 = _7598 + 4u;
                                uint _7645 = _7644 + _7643;
                                uint _24896;
                                if (0u == (8u & asuint(asfloat(heap_ByteAddressBuffer(_7634).Load<uint>((min(((_7645 < _7643) ? _7644 : _7645), 2147483584u) >> 2u) * 4 + 0)))))
                                {
                                    uint _7660 = asuint(asfloat(table_lists.Load<uint>((_7567 >> 2u) * 4 + 0)));
                                    uint _7661 = min(_7660, NULL_SLOT);
                                    uint _7670 = asuint(asfloat(view_shifts.Load<uint>((min((min(_7660, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                                    uint _7671 = _7598 + 20u;
                                    uint _7672 = _7671 + _7670;
                                    uint _7680 = asuint(asfloat(heap_ByteAddressBuffer(_7661).Load<uint>((min(((_7672 < _7670) ? _7671 : _7672), 2147483584u) >> 2u) * 4 + 0)));
                                    bool _7681 = 0u == _7680;
                                    uint _7772;
                                    uint _7773;
                                    uint _7774;
                                    uint _7775;
                                    uint _7776;
                                    if (_7681)
                                    {
                                        uint _7686 = asuint(asfloat(table_lists.Load<uint>((_7567 >> 2u) * 4 + 0)));
                                        uint _7687 = min(_7686, NULL_SLOT);
                                        uint _7696 = asuint(asfloat(view_shifts.Load<uint>((min((min(_7686, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                                        uint _7697 = _7598 + 88u;
                                        uint _7699 = _7697 + _7696;
                                        uint _7707 = asuint(asfloat(heap_ByteAddressBuffer(_7687).Load<uint>((min(((_7699 < _7696) ? _7697 : _7699), 2147483584u) >> 2u) * 4 + 0)));
                                        uint _7711 = _7707 >> 9u;
                                        uint _7712 = _7707 >> 18u;
                                        float _7715 = float(510u & _7707);
                                        uint _7720 = 510u & _7712;
                                        float _7722 = float(510u & _7711);
                                        float _7725 = exp2(float(int((_7707 >> 27u) - 24u)));
                                        float _7726 = asfloat((1u == (1u & _7707)) ? 3212836864u : 1065353216u);
                                        precise float _7727 = _7726 * _7715;
                                        float _7731 = ((_7726 == 0.0f) || (_7715 == 0.0f)) ? 0.0f : _7727;
                                        float _7734 = float(_7720);
                                        float _7735 = asfloat((1u == (1u & _7711)) ? 3212836864u : 1065353216u);
                                        precise float _7736 = _7735 * _7722;
                                        float _7740 = ((_7735 == 0.0f) || (_7722 == 0.0f)) ? 0.0f : _7736;
                                        precise float _7742 = _7731 * _7725;
                                        bool _7744 = _7725 == 0.0f;
                                        float _7746 = ((_7731 == 0.0f) || _7744) ? 0.0f : _7742;
                                        precise float _7747 = _7740 * _7725;
                                        float _7750 = ((_7740 == 0.0f) || _7744) ? 0.0f : _7747;
                                        float _7751 = asfloat((1u == (1u & _7712)) ? 3212836864u : 1065353216u);
                                        precise float _7752 = _7751 * _7734;
                                        float _7756 = ((_7751 == 0.0f) || (_7734 == 0.0f)) ? 0.0f : _7752;
                                        precise float _7758 = _7746 * _7746;
                                        precise float _7761 = _7756 * _7725;
                                        float _7764 = ((_7756 == 0.0f) || _7744) ? 0.0f : _7761;
                                        float _7767 = mad(_7764, _7764, mad(_7750, _7750, (_7746 == 0.0f) ? 0.0f : _7758));
                                        _7772 = asuint(_7767);
                                        _7773 = asuint(_7764);
                                        _7774 = asuint(clamp(sqrt(_7767), 0.0f, 1.0f));
                                        _7775 = asuint(_7756);
                                        _7776 = _7720;
                                    }
                                    else
                                    {
                                        _7772 = _7558;
                                        _7773 = _7559;
                                        _7774 = 1065353216u;
                                        _7775 = _7680;
                                        _7776 = _7560;
                                    }
                                    uint _24895;
                                    if (_7681)
                                    {
                                        _24895 = _7774;
                                    }
                                    else
                                    {
                                        uint _7781 = asuint(asfloat(table_lists.Load<uint>((_7567 >> 2u) * 4 + 0)));
                                        uint _7782 = min(_7781, NULL_SLOT);
                                        uint _7791 = asuint(asfloat(view_shifts.Load<uint>((min((min(_7781, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                                        float _7792 = asfloat(_7773);
                                        precise float _7793 = 1.0f - _7792;
                                        float _7794 = asfloat(_7772);
                                        precise float _7795 = _7793 - _7794;
                                        uint _7796 = _7598 + 12u;
                                        uint _7797 = _7796 + _7791;
                                        uint _7806 = _7598 + 24u;
                                        uint _7807 = _7806 + _7791;
                                        uint _7815 = asuint(asfloat(heap_ByteAddressBuffer(_7782).Load<uint>((min(((_7807 < _7791) ? _7806 : _7807), 2147483584u) >> 2u) * 4 + 0)));
                                        uint _7816 = asuint(asfloat(heap_ByteAddressBuffer(_7782).Load<uint>((min(((_7797 < _7791) ? _7796 : _7797), 2147483584u) >> 2u) * 4 + 0))) << 5u;
                                        bool _7817 = int(0u) > int(_7815);
                                        uint _7971;
                                        uint _7972;
                                        uint _7973;
                                        uint _7974;
                                        uint _7975;
                                        if (_7817)
                                        {
                                            uint _7819 = min((_7816 >> 5u), TITLE_LIMIT);
                                            uint _7820 = min(_7819, NULL_SLOT);
                                            uint _7824 = min((min(_7819, 2097151u) << 2u), 2147483584u);
                                            uint _7831 = min(asuint(asfloat(view_shifts.Load<uint>((_7824 >> 2u) * 4 + 0))), 2147483584u) >> 2u;
                                            float2 _7838 = asfloat(uint2(heap_ByteAddressBuffer(NonUniformResourceIndex(_7820)).Load<uint>(_7831 * 4 + 0), heap_ByteAddressBuffer(NonUniformResourceIndex(_7820)).Load<uint>((_7831 + 1u) * 4 + 0)));
                                            uint _7846 = ((asuint(_7838.x) << 4u) & 2097136u) | 12u;
                                            uint _7848 = (_7562 << 2u) + _7846;
                                            uint _7853 = asuint(asfloat(view_shifts.Load<uint>((_7824 >> 2u) * 4 + 0)));
                                            uint _7854 = _7848 + _7853;
                                            uint _7862 = asuint(asfloat(heap_ByteAddressBuffer(NonUniformResourceIndex(_7820)).Load<uint>((min(((_7854 < _7853) ? _7848 : _7854), 2147483584u) >> 2u) * 4 + 0)));
                                            uint _7870 = asuint(asfloat(view_shifts.Load<uint>((_7824 >> 2u) * 4 + 0)));
                                            uint _7871 = 12u + (32752u & (_7862 >> 17u));
                                            uint _7872 = _7871 + _7870;
                                            uint _7876 = min(((_7872 < _7870) ? _7871 : _7872), 2147483584u) >> 2u;
                                            float2 _7883 = asfloat(uint2(heap_ByteAddressBuffer(NonUniformResourceIndex(_7820)).Load<uint>(_7876 * 4 + 0), heap_ByteAddressBuffer(NonUniformResourceIndex(_7820)).Load<uint>((_7876 + 1u) * 4 + 0)));
                                            uint _7899 = (_7846 + (asuint(_7838.y) << 2u)) + ((((asuint(_7883.x) << 2u) & 65536u) | (65535u & asuint(_7883.y))) << 1u);
                                            uint _7900 = _7899 + (254u & (_7862 << 1u));
                                            uint _7901 = 2147483644u & _7900;
                                            uint _7907 = asuint(asfloat(view_shifts.Load<uint>((_7824 >> 2u) * 4 + 0)));
                                            uint _7908 = _7901 + _7907;
                                            uint _7916 = asuint(asfloat(heap_ByteAddressBuffer(NonUniformResourceIndex(_7820)).Load<uint>((min(((_7908 < _7907) ? _7901 : _7908), 2147483584u) >> 2u) * 4 + 0)));
                                            uint _7922 = 1u & (_7900 >> 1u);
                                            uint _7923 = _7899 + (254u & (_7862 >> 6u));
                                            uint _7926 = 2147483644u & _7923;
                                            uint _7931 = asuint(asfloat(view_shifts.Load<uint>((_7824 >> 2u) * 4 + 0)));
                                            uint _7932 = _7926 + _7931;
                                            uint _7940 = asuint(asfloat(heap_ByteAddressBuffer(NonUniformResourceIndex(_7820)).Load<uint>((min(((_7932 < _7931) ? _7926 : _7932), 2147483584u) >> 2u) * 4 + 0)));
                                            uint _7947 = _7899 + (254u & (_7862 >> 13u));
                                            uint _7949 = 2147483644u & _7947;
                                            uint _7955 = asuint(asfloat(view_shifts.Load<uint>((_7824 >> 2u) * 4 + 0)));
                                            uint _7956 = _7949 + _7955;
                                            uint _7964 = asuint(asfloat(heap_ByteAddressBuffer(NonUniformResourceIndex(_7820)).Load<uint>((min(((_7956 < _7955) ? _7949 : _7956), 2147483584u) >> 2u) * 4 + 0)));
                                            uint _7968 = 1u & (_7947 >> 1u);
                                            _7971 = _7968;
                                            _7972 = _7922;
                                            _7973 = (1u == _7968) ? (_7964 >> 16u) : (65535u & _7964);
                                            _7974 = (1u == (1u & (_7923 >> 1u))) ? (_7940 >> 16u) : (65535u & _7940);
                                            _7975 = (1u == _7922) ? (_7916 >> 16u) : (65535u & _7916);
                                        }
                                        else
                                        {
                                            _7971 = _7816;
                                            _7972 = _7815;
                                            _7973 = _7776;
                                            _7974 = _7562;
                                            _7975 = 0u;
                                        }
                                        uint _7999;
                                        uint _8000;
                                        uint _8001;
                                        if (_7817)
                                        {
                                            _7999 = _7973;
                                            _8000 = _7974;
                                            _8001 = _7975;
                                        }
                                        else
                                        {
                                            uint _7979 = (2147483647u & _7972) + ((_7974 << 1u) + _7974);
                                            uint _7982 = min(min((_7971 >> 5u), TITLE_LIMIT), NULL_SLOT);
                                            _7999 = asuint(heap_Buffer_float4(NonUniformResourceIndex(_7982)).Load(min((2u + _7979), 134217727u)).x);
                                            _8000 = asuint(heap_Buffer_float4(NonUniformResourceIndex(_7982)).Load(min((1u + _7979), 134217727u)).x);
                                            _8001 = asuint(heap_Buffer_float4(NonUniformResourceIndex(_7982)).Load(min(_7979, 134217727u)).x);
                                        }
                                        uint _8006 = asuint(asfloat(table_lists.Load<uint>((_7567 >> 2u) * 4 + 0)));
                                        uint _8007 = min(_8006, NULL_SLOT);
                                        uint _8016 = asuint(asfloat(view_shifts.Load<uint>((min((min(_8006, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                                        uint _8018 = _7598 + 28u;
                                        uint _8019 = _8018 + _8016;
                                        uint _8023 = min(((_8019 < _8016) ? _8018 : _8019), 2147483584u) >> 2u;
                                        float2 _8030 = asfloat(uint2(heap_ByteAddressBuffer(_8007).Load<uint>(_8023 * 4 + 0), heap_ByteAddressBuffer(_8007).Load<uint>((_8023 + 1u) * 4 + 0)));
                                        uint _8032 = asuint(_8030.x);
                                        uint _8034 = asuint(_8030.y);
                                        uint _8040 = min(min(((_7775 << 5u) >> 5u), TITLE_LIMIT), NULL_SLOT);
                                        uint _8046 = asuint(heap_Buffer_float4(NonUniformResourceIndex(_8040)).Load(min((1u + ((_8001 + _8032) * _8034)), 134217727u)).x);
                                        uint _8049 = _8046 >> 9u;
                                        uint _8050 = _8046 >> 18u;
                                        float _8060 = float(510u & _8046);
                                        float _8062 = exp2(float(int((_8046 >> 27u) - 24u)));
                                        float _8064 = float(510u & _8049);
                                        float _8065 = float(510u & _8050);
                                        precise float _8067 = _8062 * _7795;
                                        float _8071 = ((_8062 == 0.0f) || (_7795 == 0.0f)) ? 0.0f : _8067;
                                        precise float _8074 = _8071 * _8060;
                                        bool _8075 = _8071 == 0.0f;
                                        float _8078 = (_8075 || (_8060 == 0.0f)) ? 0.0f : _8074;
                                        precise float _8079 = _8071 * _8064;
                                        float _8082 = (_8075 || (_8064 == 0.0f)) ? 0.0f : _8079;
                                        precise float _8084 = _8071 * _8065;
                                        float _8087 = (_8075 || (_8065 == 0.0f)) ? 0.0f : _8084;
                                        float _8088 = asfloat((1u == (1u & _8046)) ? 3212836864u : 1065353216u);
                                        precise float _8089 = _8078 * _8088;
                                        float _8094 = asfloat((1u == (1u & _8049)) ? 3212836864u : 1065353216u);
                                        precise float _8095 = _8082 * _8094;
                                        float _8100 = asfloat((1u == (1u & _8050)) ? 3212836864u : 1065353216u);
                                        precise float _8101 = _8087 * _8100;
                                        uint _8110 = asuint(heap_Buffer_float4(NonUniformResourceIndex(_8040)).Load(min((1u + ((_8000 + _8032) * _8034)), 134217727u)).x);
                                        uint _8113 = _8110 >> 18u;
                                        uint _8114 = _8110 >> 9u;
                                        float _8126 = exp2(float(int((_8110 >> 27u) - 24u)));
                                        float _8128 = float(510u & _8110);
                                        float _8129 = float(510u & _8114);
                                        float _8130 = float(510u & _8113);
                                        precise float _8132 = _8126 * _7792;
                                        float _8136 = ((_8126 == 0.0f) || (_7792 == 0.0f)) ? 0.0f : _8132;
                                        precise float _8139 = _8136 * _8128;
                                        bool _8140 = _8136 == 0.0f;
                                        precise float _8144 = _8136 * _8129;
                                        precise float _8149 = _8136 * _8130;
                                        uint _8162 = asuint(heap_Buffer_float4(NonUniformResourceIndex(_8040)).Load(min((1u + ((_7999 + _8032) * _8034)), 134217727u)).x);
                                        uint _8165 = _8162 >> 9u;
                                        uint _8166 = _8162 >> 18u;
                                        float _8169 = float(510u & _8162);
                                        float _8175 = float(510u & _8165);
                                        float _8178 = exp2(float(int((_8162 >> 27u) - 24u)));
                                        float _8180 = float(510u & _8166);
                                        precise float _8183 = _8178 * _7794;
                                        float _8187 = ((_8178 == 0.0f) || (_7794 == 0.0f)) ? 0.0f : _8183;
                                        precise float _8188 = _8187 * _8169;
                                        bool _8189 = _8187 == 0.0f;
                                        precise float _8193 = _8187 * _8175;
                                        precise float _8197 = _8187 * _8180;
                                        float _8202 = mad((_8189 || (_8169 == 0.0f)) ? 0.0f : _8188, asfloat((1u == (1u & _8162)) ? 3212836864u : 1065353216u), mad((_8140 || (_8128 == 0.0f)) ? 0.0f : _8139, asfloat((1u == (1u & _8110)) ? 3212836864u : 1065353216u), ((_8078 == 0.0f) || (_8088 == 0.0f)) ? 0.0f : _8089));
                                        float _8205 = mad((_8189 || (_8175 == 0.0f)) ? 0.0f : _8193, asfloat((1u == (1u & _8165)) ? 3212836864u : 1065353216u), mad((_8140 || (_8129 == 0.0f)) ? 0.0f : _8144, asfloat((1u == (1u & _8114)) ? 3212836864u : 1065353216u), ((_8082 == 0.0f) || (_8094 == 0.0f)) ? 0.0f : _8095));
                                        precise float _8206 = 20.0f * _8202;
                                        float _8209 = (_8202 == 0.0f) ? 0.0f : _8206;
                                        float _8211 = mad((_8189 || (_8180 == 0.0f)) ? 0.0f : _8197, asfloat((1u == (1u & _8166)) ? 3212836864u : 1065353216u), mad((_8140 || (_8130 == 0.0f)) ? 0.0f : _8149, asfloat((1u == (1u & _8113)) ? 3212836864u : 1065353216u), ((_8087 == 0.0f) || (_8100 == 0.0f)) ? 0.0f : _8101));
                                        precise float _8212 = 20.0f * _8205;
                                        float _8214 = (_8205 == 0.0f) ? 0.0f : _8212;
                                        precise float _8215 = _8209 * _8209;
                                        precise float _8218 = 20.0f * _8211;
                                        float _8220 = (_8211 == 0.0f) ? 0.0f : _8218;
                                        _24895 = asuint(clamp(sqrt(mad(_8220, _8220, mad(_8214, _8214, (_8209 == 0.0f) ? 0.0f : _8215))), 0.0f, 1.0f));
                                    }
                                    _24896 = _24895;
                                }
                                else
                                {
                                    _24896 = 1065353216u;
                                }
                                _8226 = _24896;
                            }
                            else
                            {
                                _8226 = 0u;
                            }
                            bool _8228 = 3u == (23u & asuint(asfloat(heap_ByteAddressBuffer(_7573).Load<uint>((min(((_7609 < _7582) ? _7598 : _7609), 2147483584u) >> 2u) * 4 + 0))));
                            _24885 = _7555;
                            _24887 = 0u;
                            _24889 = _8228 ? 0u : _8226;
                            _24891 = uint(_8228);
                            _24893 = _7276;
                        }
                        else
                        {
                            _24885 = _7555;
                            _24887 = 1065353216u;
                            _24889 = 0u;
                            _24891 = 0u;
                            _24893 = _7276;
                        }
                        _24886 = _24885;
                        _24888 = _24887;
                        _24890 = _24889;
                        _24892 = _24891;
                        _24894 = _24893;
                        _25140 = true;
                    }
                    else
                    {
                        _24886 = _189;
                        _24888 = _189;
                        _24890 = _189;
                        _24892 = _189;
                        _24894 = _189;
                        _25140 = false;
                    }
                    _8234 = _24886;
                    _8235 = _24888;
                    _8236 = _24890;
                    _8237 = _24892;
                    _8238 = _24894;
                    _25129 = _25128;
                    _24523 = _25140;
                }
                else
                {
                    _8234 = 0u;
                    _8235 = 0u;
                    _8236 = 0u;
                    _8237 = 0u;
                    _8238 = _3278;
                    _25129 = false;
                    _24523 = true;
                }
                bool _25138;
                if (_24523)
                {
                    float _8239 = asfloat(_3314);
                    precise float _8240 = 0.15915493667125701904296875f * _8239;
                    bool _8241 = 0u != _8237;
                    precise float _8243 = (-0.0f) - trunc(_8240);
                    float _8244 = mad(_8239, 0.15915493667125701904296875f, _8243);
                    uint4 _8245 = WaveActiveBallot(_8241);
                    precise float _8252 = _8244 - round(_8244);
                    float _8254 = (_8244 == 0.0f) ? _8244 : _8252;
                    precise float _8255 = _8254 * 6.283185482025146484375f;
                    float _8257 = abs(_8254);
                    precise float _8263 = 1.0f / ((_8257 == 0.25f) ? 0.0f : cos(_8255));
                    precise float _8264 = ((_8257 == 0.5f) ? 0.0f : sin(_8255)) * _8263;
                    float _8265 = asfloat(_8234);
                    precise float _8266 = _8264 * _8265;
                    float _8270 = ((_8264 == 0.0f) || (_8265 == 0.0f)) ? 0.0f : _8266;
                    uint _8271 = asuint(_8270);
                    uint _8307;
                    if (asfloat(_8236) <= ((((1028443341u | _8271) & 2147483647u) == 0u) ? asfloat(1028443341u & _8271) : max(0.0500000007450580596923828125f, _8270)))
                    {
                        uint _8287 = asuint(asfloat(table_lists.Load<uint>((_169 >> 2u) * 4 + 0)));
                        bool _8289 = (_8287 >> 31u) != 0u;
                        uint _8293 = min((_8289 ? HEAP_VIEW_SLOT : _8287), NULL_SLOT);
                        _8307 = (asuint(asfloat(uint2(_189, heap_ByteAddressBuffer(_8293).Load<uint>(((min(((_8289 ? (_8287 << 4u) : 0u) + 208u), 2147483584u) >> 2u) + 1u) * 4 + 0))).y) != 0u) ? 4294967295u : 0u;
                    }
                    else
                    {
                        _8307 = 4294967295u;
                    }
                    float4 _8316 = heap_Texture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((_954 >> 2u) * 4 + 0))), NULL_SLOT)).Load(int3(uint2(_413, _414), 0u));
                    uint _8325 = asuint(asfloat(table_lists.Load<uint>((_139 >> 2u) * 4 + 0)));
                    uint _8333 = asuint(asfloat(view_shifts.Load<uint>((min((min(_8325, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                    uint _8334 = 28u + _8333;
                    uint _8337 = min(_8325, NULL_SLOT);
                    uint _8340 = min(((_8334 < _8333) ? 28u : _8334), 2147483584u) >> 2u;
                    float3 _8350 = asfloat(uint3(heap_ByteAddressBuffer(_8337).Load<uint>(_8340 * 4 + 0), heap_ByteAddressBuffer(_8337).Load<uint>((_8340 + 1u) * 4 + 0), heap_ByteAddressBuffer(_8337).Load<uint>((_8340 + 2u) * 4 + 0)));
                    float _8351 = _8350.x;
                    float _8352 = _8350.y;
                    float _8353 = _8350.z;
                    uint _8354 = 16u + _8333;
                    uint _8358 = min(((_8354 < _8333) ? 16u : _8354), 2147483584u) >> 2u;
                    float3 _8368 = asfloat(uint3(heap_ByteAddressBuffer(_8337).Load<uint>(_8358 * 4 + 0), heap_ByteAddressBuffer(_8337).Load<uint>((_8358 + 1u) * 4 + 0), heap_ByteAddressBuffer(_8337).Load<uint>((_8358 + 2u) * 4 + 0)));
                    float _8369 = _8368.x;
                    uint _8370 = asuint(_8369);
                    float _8371 = _8368.y;
                    float _8372 = _8368.z;
                    uint _8373 = 40u + _8333;
                    uint _8377 = min(((_8373 < _8333) ? 40u : _8373), 2147483584u) >> 2u;
                    float3 _8387 = asfloat(uint3(heap_ByteAddressBuffer(_8337).Load<uint>(_8377 * 4 + 0), heap_ByteAddressBuffer(_8337).Load<uint>((_8377 + 1u) * 4 + 0), heap_ByteAddressBuffer(_8337).Load<uint>((_8377 + 2u) * 4 + 0)));
                    float _8388 = _8387.x;
                    float _8389 = _8387.y;
                    float _8390 = _8387.z;
                    precise float _8403 = 255.0f * _8316.y;
                    precise float _8406 = 255.0f * _8316.z;
                    precise float _8409 = 255.0f * _8316.w;
                    uint _8421 = (uint((_8316.z == 0.0f) ? 0.0f : _8406) << 8u) | uint((_8316.y == 0.0f) ? 0.0f : _8403);
                    bool _8422 = 3u == (7u & asuint(heap_Texture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((_290 >> 2u) * 4 + 0))), NULL_SLOT)).Load(int3(uint2(_413, _414), 0u)).y));
                    float _8430 = mad(0.0004884005174972116947174072265625f, float(4095u & _8421), -1.0f);
                    float _8431 = mad(0.0004884005174972116947174072265625f, float((((uint((_8316.w == 0.0f) ? 0.0f : _8409) << 16u) | _8421) >> 12u) & 4095u), -1.0f);
                    precise float _8433 = 1.0f - abs(_8430);
                    precise float _8436 = _8433 - abs(_8431);
                    precise float _8437 = (-0.0f) - _8436;
                    float _8443 = clamp(((asuint(_8437) & 2147483647u) == 0u) ? _8437 : max(_8437, _8437), 0.0f, 1.0f);
                    precise float _8444 = (-0.0f) - _8443;
                    precise float _8447 = ((0.0f <= _8431) ? _8444 : _8443) + _8431;
                    bool _8450 = 4294967295u == _8307;
                    uint _8453 = (WaveGetLaneIndex() & 3u) << 1u;
                    uint _8457 = WaveGetLaneIndex() & 4294967292u;
                    uint _8458 = _8457 | ((78u >> _8453) & 3u);
                    uint _8459 = WaveReadLaneAt(_8235, _8458);
                    precise float _8460 = ((0.0f <= _8430) ? _8444 : _8443) + _8430;
                    precise float _8461 = _8447 * _8447;
                    bool _8462 = _8447 == 0.0f;
                    float _8464 = mad(_1083, _8351, mad(_1082, _8352, _8353));
                    uint _8467 = _8457 | ((27u >> _8453) & 3u);
                    uint _8468 = WaveReadLaneAt(_8235, _8467);
                    float _8471 = rsqrt(mad(_8436, _8436, mad(_8460, _8460, _8462 ? 0.0f : _8461)));
                    uint _8472 = WaveReadLaneAt(_562, _8467);
                    precise float _8473 = _8447 * _8471;
                    bool _8474 = _8471 == 0.0f;
                    float _8476 = (_8462 || _8474) ? 0.0f : _8473;
                    precise float _8477 = _8460 * _8471;
                    precise float _8481 = _8464 * _8476;
                    precise float _8486 = _8471 * _8436;
                    uint _8493 = _8457 | ((177u >> _8453) & 3u);
                    uint _8494 = WaveReadLaneAt(_562, _8493);
                    uint _8495 = WaveReadLaneAt(_562, _8458);
                    precise float _8497 = 1.0f / _573;
                    uint _8498 = WaveReadLaneAt(_8235, _8493);
                    uint _8500 = _8450 ? 0u : 1065353216u;
                    bool _8501 = 0.0f <= _8265;
                    precise float _8503 = 1.0f - abs(mad(mad(_1083, _8388, mad(_1082, _8389, _8390)), (_8474 || (_8436 == 0.0f)) ? 0.0f : _8486, mad(mad(_1083, _8369, mad(_1082, _8371, _8372)), ((_8460 == 0.0f) || _8474) ? 0.0f : _8477, ((_8464 == 0.0f) || (_8476 == 0.0f)) ? 0.0f : _8481)));
                    uint _8504 = WaveReadLaneAt(_8500, _8467);
                    uint _8505 = WaveReadLaneAt(_8500, _8458);
                    precise float _8506 = _8503 * _8503;
                    float _8508 = (_8503 == 0.0f) ? 0.0f : _8506;
                    uint _8509 = WaveReadLaneAt(_8500, _8493);
                    uint _8513 = asuint(mad(_8508, 0.01500000059604644775390625f, 0.0199999995529651641845703125f));
                    precise float _8517 = _8270 * _8497;
                    uint _8522 = _8422 ? 1024416809u : _8513;
                    uint _8524 = _8422 ? 1092616192u : asuint(mad(5.0f, _8508, 1.0f));
                    uint4 _8526 = WaveActiveBallot(_8501);
                    uint _8528 = countbits(_8526.x);
                    uint _8545;
                    if (_8528 != 0u)
                    {
                        precise float _8532 = 1.0f / (((_8270 == 0.0f) || (_8497 == 0.0f)) ? 0.0f : _8517);
                        precise float _8534 = 1.0f / float(_8528 & 255u);
                        float _8537 = WaveActiveSum(asfloat(_8501 ? asuint(_8532) : 0u));
                        precise float _8538 = _8537 * _8534;
                        precise float _8543 = 1.0f / (((_8537 == 0.0f) || (_8534 == 0.0f)) ? 0.0f : _8538);
                        _8545 = asuint(_8543);
                    }
                    else
                    {
                        _8545 = 0u;
                    }
                    uint _8547 = (_568 || _8241) ? 1065353216u : 1082130432u;
                    uint _9207;
                    uint _9208;
                    uint _9209;
                    uint _9210;
                    uint _9211;
                    if (_8450)
                    {
                        _9207 = _8370;
                        _9208 = _8513;
                        _9209 = _8238;
                        _9210 = 0u;
                        _9211 = _8235;
                    }
                    else
                    {
                        uint _8565 = asuint(asfloat(table_lists.Load<uint>((_139 >> 2u) * 4 + 0)));
                        uint _8566 = min(_8565, NULL_SLOT);
                        uint _8575 = asuint(asfloat(view_shifts.Load<uint>((min((min(_8565, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                        uint _8576 = 68u + _8575;
                        float _8583 = asfloat(heap_ByteAddressBuffer(_8566).Load<uint>((min(((_8576 < _8575) ? 68u : _8576), 2147483584u) >> 2u) * 4 + 0));
                        uint _8584 = 72u + _8575;
                        float _8591 = asfloat(heap_ByteAddressBuffer(_8566).Load<uint>((min(((_8584 < _8575) ? 72u : _8584), 2147483584u) >> 2u) * 4 + 0));
                        uint _8592 = 76u + _8575;
                        float _8599 = asfloat(heap_ByteAddressBuffer(_8566).Load<uint>((min(((_8592 < _8575) ? 76u : _8592), 2147483584u) >> 2u) * 4 + 0));
                        uint _8600 = 80u + _8575;
                        float _8607 = asfloat(heap_ByteAddressBuffer(_8566).Load<uint>((min(((_8600 < _8575) ? 80u : _8600), 2147483584u) >> 2u) * 4 + 0));
                        uint _8615 = asuint(asfloat(table_lists.Load<uint>((min(((_104 >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                        uint _8616 = min(_8615, NULL_SLOT);
                        uint _8625 = asuint(asfloat(view_shifts.Load<uint>((min((min(_8615, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                        float4 _8638 = heap_Texture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((min((((_104 + 256u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0))), NULL_SLOT)).Load(int3(uint2(_413, _414), 0u));
                        uint _8642 = 272u + _8625;
                        uint _8650 = 276u + _8625;
                        uint _8658 = 280u + _8625;
                        precise float _8666 = _8638.y + _525;
                        precise float _8667 = _8638.x + _524;
                        precise float _8668 = 1.0f / _8591;
                        precise float _8669 = _8607 * _8666;
                        bool _8670 = _8607 == 0.0f;
                        float _8673 = (_8670 || (_8666 == 0.0f)) ? 0.0f : _8669;
                        precise float _8674 = _8599 * _8667;
                        bool _8675 = _8599 == 0.0f;
                        float _8678 = (_8675 || (_8667 == 0.0f)) ? 0.0f : _8674;
                        precise float _8679 = 1.0f / _8583;
                        float _8680 = mad(_8591, _8673, -0.5f);
                        float _8681 = mad(_8583, _8678, -0.5f);
                        float _8683 = mad(_8678, 2.0f, -1.0f);
                        float _8687 = frac(_8681);
                        float _8689 = (_8687 >= 1.0f) ? 0.999999940395355224609375f : _8687;
                        float _8690 = frac(_8680);
                        float _8692 = (_8690 >= 1.0f) ? 0.999999940395355224609375f : _8690;
                        bool _8694 = abs(mad(_8673, 2.0f, -1.0f)) < 1.0f;
                        precise float _8695 = 1.0f + floor(_8680);
                        precise float _8696 = 1.0f + floor(_8681);
                        precise float _8697 = 1.0f - _8689;
                        precise float _8698 = 1.0f - _8692;
                        precise float _8699 = _8692 * _8689;
                        bool _8700 = _8692 == 0.0f;
                        bool _8701 = _8689 == 0.0f;
                        float _8703 = (_8700 || _8701) ? 0.0f : _8699;
                        precise float _8704 = _8695 * _8668;
                        bool _8705 = _8695 == 0.0f;
                        bool _8706 = _8668 == 0.0f;
                        precise float _8709 = _8696 * _8679;
                        bool _8710 = _8696 == 0.0f;
                        precise float _8714 = _8697 * _8692;
                        bool _8715 = _8697 == 0.0f;
                        float _8717 = (_8715 || _8700) ? 0.0f : _8714;
                        precise float _8718 = _8698 * _8697;
                        bool _8719 = _8698 == 0.0f;
                        float _8721 = (_8719 || _8715) ? 0.0f : _8718;
                        precise float _8722 = _8698 * _8689;
                        float _8724 = (_8719 || _8701) ? 0.0f : _8722;
                        bool _8726 = abs(_8683) < 1.0f;
                        float4 _8730 = heap_Texture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((min((((_104 + 160u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0))), NULL_SLOT)).GatherRed(_61, float2((_8710 || (_8679 == 0.0f)) ? 0.0f : _8709, (_8705 || _8706) ? 0.0f : _8704));
                        uint _8732 = asuint(_8730.x);
                        uint _8734 = asuint(_8730.y);
                        uint _8736 = asuint(_8730.z);
                        uint _8738 = asuint(_8730.w);
                        float _8740 = float(_8732 & 255u);
                        float _8742 = float(_8734 & 255u);
                        float _8744 = float(_8738 & 255u);
                        float _8746 = float(_8736 & 255u);
                        uint _8748 = (_8738 >> 8u) & 15u;
                        uint _8750 = (_8732 >> 8u) & 15u;
                        uint _8752 = (_8736 >> 8u) & 15u;
                        precise float _8753 = 0.0039215688593685626983642578125f * _8744;
                        float _8756 = (_8744 == 0.0f) ? 0.0f : _8753;
                        uint _8758 = (_8734 >> 8u) & 15u;
                        precise float _8759 = 0.0039215688593685626983642578125f * _8746;
                        float _8761 = (_8746 == 0.0f) ? 0.0f : _8759;
                        precise float _8762 = 0.0039215688593685626983642578125f * _8740;
                        float _8764 = (_8740 == 0.0f) ? 0.0f : _8762;
                        precise float _8765 = 0.0039215688593685626983642578125f * _8742;
                        float _8767 = (_8742 == 0.0f) ? 0.0f : _8765;
                        precise float _8768 = _8756 * _8756;
                        float _8770 = (_8756 == 0.0f) ? 0.0f : _8768;
                        uint _8771 = asuint(_8770);
                        precise float _8774 = _8761 * _8761;
                        float _8776 = (_8761 == 0.0f) ? 0.0f : _8774;
                        precise float _8777 = _8764 * _8764;
                        float _8781 = float(_8752 & 255u);
                        float _8783 = float(_8750 & 255u);
                        uint _8784 = asuint(_8783);
                        precise float _8787 = _8767 * _8767;
                        uint _24876;
                        uint _24878;
                        uint _24880;
                        uint _24882;
                        uint _24884;
                        if (_8694 ? (!_8726) : true)
                        {
                            _24876 = _8370;
                            _24878 = _8771;
                            _24880 = _8784;
                            _24882 = 1065353216u;
                            _24884 = _8235;
                        }
                        else
                        {
                            precise float _8804 = _8599 * _8696;
                            precise float _8807 = _8607 * _8695;
                            precise float _8810 = _524 + _524;
                            uint _8823 = asuint(asfloat(table_lists.Load<uint>((_139 >> 2u) * 4 + 0)));
                            uint _8824 = min(_8823, NULL_SLOT);
                            uint _8833 = asuint(asfloat(view_shifts.Load<uint>((min((min(_8823, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                            uint _8834 = 4u + _8833;
                            float _8841 = asfloat(heap_ByteAddressBuffer(_8824).Load<uint>((min(((_8834 < _8833) ? 4u : _8834), 2147483584u) >> 2u) * 4 + 0));
                            float _8843 = mad(_8810, _8599, -1.0f);
                            float4 _8846 = heap_Texture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((min((((_104 + 224u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0))), NULL_SLOT)).GatherRed(_61, float2((_8675 || _8710) ? 0.0f : _8804, (_8670 || _8705) ? 0.0f : _8807));
                            uint _8855 = asuint(asfloat(table_lists.Load<uint>((_169 >> 2u) * 4 + 0)));
                            bool _8857 = (_8855 >> 31u) != 0u;
                            uint _8860 = _8857 ? (_8855 << 4u) : 0u;
                            uint _8861 = min((_8857 ? HEAP_VIEW_SLOT : _8855), NULL_SLOT);
                            uint _8864 = min(_8860, 2147483584u) >> 2u;
                            float3 _8874 = asfloat(uint3(heap_ByteAddressBuffer(_8861).Load<uint>(_8864 * 4 + 0), heap_ByteAddressBuffer(_8861).Load<uint>((_8864 + 1u) * 4 + 0), heap_ByteAddressBuffer(_8861).Load<uint>((_8864 + 2u) * 4 + 0)));
                            uint _8880 = min((_8860 + 16u), 2147483584u) >> 2u;
                            float3 _8890 = asfloat(uint3(heap_ByteAddressBuffer(_8861).Load<uint>(_8880 * 4 + 0), heap_ByteAddressBuffer(_8861).Load<uint>((_8880 + 1u) * 4 + 0), heap_ByteAddressBuffer(_8861).Load<uint>((_8880 + 2u) * 4 + 0)));
                            uint _8896 = min((_8860 + 32u), 2147483584u) >> 2u;
                            float3 _8906 = asfloat(uint3(heap_ByteAddressBuffer(_8861).Load<uint>(_8896 * 4 + 0), heap_ByteAddressBuffer(_8861).Load<uint>((_8896 + 1u) * 4 + 0), heap_ByteAddressBuffer(_8861).Load<uint>((_8896 + 2u) * 4 + 0)));
                            uint _8912 = min((_8860 + 48u), 2147483584u) >> 2u;
                            float3 _8922 = asfloat(uint3(heap_ByteAddressBuffer(_8861).Load<uint>(_8912 * 4 + 0), heap_ByteAddressBuffer(_8861).Load<uint>((_8912 + 1u) * 4 + 0), heap_ByteAddressBuffer(_8861).Load<uint>((_8912 + 2u) * 4 + 0)));
                            float _8923 = _8922.x;
                            float _8924 = _8922.y;
                            float _8925 = _8922.z;
                            precise float _8926 = _525 + _525;
                            precise float _8927 = 1.0f - mad(_8607, _8666, _8673);
                            precise float _8928 = _8841 * _565;
                            float _8931 = ((_8841 == 0.0f) || _571) ? 0.0f : _8928;
                            precise float _8933 = (-0.0f) - _8926;
                            float _8934 = mad(_8933, _8607, 1.0f);
                            precise float _8938 = _8931 * _8668;
                            float _8941 = ((_8931 == 0.0f) || _8706) ? 0.0f : _8938;
                            precise float _8946 = ((((1065353216u | _8524) & 2147483647u) == 0u) ? asfloat(1065353216u & _8524) : max(1.0f, asfloat(_8524))) * asfloat(_568 ? 1077936128u : 1099956224u);
                            float _8947 = mad(_8843, _8369, mad(_8934, _8371, _8372));
                            float _8948 = mad(_8843, _8351, mad(_8934, _8352, _8353));
                            float _8949 = mad(_8843, _8388, mad(_8934, _8389, _8390));
                            precise float _8950 = _8946 * _8941;
                            float _8954 = ((_8946 == 0.0f) || (_8941 == 0.0f)) ? 0.0f : _8950;
                            float _8959 = mad(_8890.x, _8683, mad(_8890.y, _8927, _8890.z));
                            float _8960 = mad(_8874.x, _8683, mad(_8874.y, _8927, _8874.z));
                            float _8961 = mad(_8906.x, _8683, mad(_8906.y, _8927, _8906.z));
                            float _8963 = abs(_8846.z);
                            precise float _8964 = _8959 * _8963;
                            bool _8965 = _8959 == 0.0f;
                            bool _8966 = _8963 == 0.0f;
                            float _8969 = abs(_8846.w);
                            precise float _8970 = _8959 * _8969;
                            bool _8971 = _8969 == 0.0f;
                            float _8974 = abs(_8846.x);
                            precise float _8975 = _8959 * _8974;
                            bool _8976 = _8974 == 0.0f;
                            float _8979 = abs(_8846.y);
                            precise float _8980 = _8959 * _8979;
                            bool _8981 = _8979 == 0.0f;
                            precise float _8984 = _8960 * _8963;
                            bool _8985 = _8960 == 0.0f;
                            precise float _8988 = (-0.0f) - ((_8965 || _8966) ? 0.0f : _8964);
                            precise float _8990 = _8960 * _8969;
                            precise float _8993 = _8960 * _8974;
                            precise float _8996 = _8960 * _8979;
                            precise float _8999 = (-0.0f) - ((_8965 || _8971) ? 0.0f : _8970);
                            precise float _9001 = (-0.0f) - ((_8965 || _8976) ? 0.0f : _8975);
                            precise float _9003 = (-0.0f) - ((_8965 || _8981) ? 0.0f : _8980);
                            precise float _9005 = _8961 * _8963;
                            bool _9006 = _8961 == 0.0f;
                            precise float _9009 = _8924 + mad(_8948, _1142, _8988);
                            precise float _9010 = (-0.0f) - ((_8985 || _8966) ? 0.0f : _8984);
                            precise float _9012 = _8961 * _8969;
                            precise float _9015 = _8961 * _8974;
                            precise float _9018 = (-0.0f) - ((_8985 || _8981) ? 0.0f : _8996);
                            precise float _9020 = _8924 + mad(_8948, _1142, _9003);
                            precise float _9021 = _8961 * _8979;
                            precise float _9024 = (-0.0f) - ((_8985 || _8971) ? 0.0f : _8990);
                            precise float _9026 = (-0.0f) - ((_8985 || _8976) ? 0.0f : _8993);
                            precise float _9028 = _8923 + mad(_8947, _1142, _9010);
                            precise float _9029 = _8924 + mad(_8948, _1142, _9001);
                            precise float _9030 = (-0.0f) - asfloat(heap_ByteAddressBuffer(_8616).Load<uint>((min(((_8650 < _8625) ? 276u : _8650), 2147483584u) >> 2u) * 4 + 0));
                            precise float _9031 = _9030 * _9009;
                            bool _9032 = _9030 == 0.0f;
                            bool _9033 = _9009 == 0.0f;
                            precise float _9036 = _9009 * _9009;
                            precise float _9038 = (-0.0f) - ((_9006 || _8966) ? 0.0f : _9005);
                            precise float _9040 = _8924 + mad(_8948, _1142, _8999);
                            precise float _9041 = (-0.0f) - ((_9006 || _8971) ? 0.0f : _9012);
                            precise float _9043 = (-0.0f) - ((_9006 || _8976) ? 0.0f : _9015);
                            precise float _9045 = (-0.0f) - ((_9006 || _8981) ? 0.0f : _9021);
                            precise float _9047 = _9030 * _9020;
                            bool _9048 = _9020 == 0.0f;
                            precise float _9051 = _8923 + mad(_8947, _1142, _9018);
                            precise float _9052 = _9020 * _9020;
                            precise float _9054 = _8925 + mad(_8949, _1142, _9038);
                            precise float _9055 = (-0.0f) - asfloat(heap_ByteAddressBuffer(_8616).Load<uint>((min(((_8642 < _8625) ? 272u : _8642), 2147483584u) >> 2u) * 4 + 0));
                            precise float _9058 = _8923 + mad(_8947, _1142, _9026);
                            precise float _9059 = _9030 * _9040;
                            bool _9060 = _9040 == 0.0f;
                            precise float _9063 = _8923 + mad(_8947, _1142, _9024);
                            precise float _9064 = _9040 * _9040;
                            precise float _9066 = _8925 + mad(_8949, _1142, _9043);
                            precise float _9067 = _9030 * _9029;
                            bool _9068 = _9029 == 0.0f;
                            precise float _9071 = _9029 * _9029;
                            precise float _9073 = _8925 + mad(_8949, _1142, _9045);
                            precise float _9076 = _8925 + mad(_8949, _1142, _9041);
                            uint _9077 = asuint(_9076);
                            precise float _9080 = (-0.0f) - asfloat(heap_ByteAddressBuffer(_8616).Load<uint>((min(((_8658 < _8625) ? 280u : _8658), 2147483584u) >> 2u) * 4 + 0));
                            float _9081 = mad(_9080, _9054, mad(_9055, _9028, (_9032 || _9033) ? 0.0f : _9031));
                            float _9085 = mad(_9080, _9073, mad(_9055, _9051, (_9032 || _9048) ? 0.0f : _9047));
                            precise float _9087 = (-0.0f) - _9081;
                            float _9089 = mad(_9080, _9076, mad(_9055, _9063, (_9032 || _9060) ? 0.0f : _9059));
                            float _9091 = mad(_9080, _9066, mad(_9055, _9058, (_9032 || _9068) ? 0.0f : _9067));
                            precise float _9093 = (-0.0f) - _9085;
                            precise float _9096 = (-0.0f) - _9089;
                            precise float _9098 = (-0.0f) - _9091;
                            float _9119 = asfloat((_8694 && (_8726 && ((0u != _8752) && (sqrt(mad(_9087, _9081, mad(_9054, _9054, mad(_9028, _9028, _9033 ? 0.0f : _9036)))) < _8954)))) ? 1065353216u : 0u);
                            precise float _9120 = _8724 * _9119;
                            float _9124 = ((_8724 == 0.0f) || (_9119 == 0.0f)) ? 0.0f : _9120;
                            float _9129 = asfloat((_8694 && (_8726 && ((0u != _8758) && (sqrt(mad(_9093, _9085, mad(_9073, _9073, mad(_9051, _9051, _9048 ? 0.0f : _9052)))) < _8954)))) ? 1065353216u : 0u);
                            precise float _9130 = _8703 * _9129;
                            float _9134 = ((_8703 == 0.0f) || (_9129 == 0.0f)) ? 0.0f : _9130;
                            float _9135 = asfloat((_8694 && (_8726 && ((0u != _8748) && (sqrt(mad(_9096, _9089, mad(_9076, _9076, mad(_9063, _9063, _9060 ? 0.0f : _9064)))) < _8954)))) ? 1065353216u : 0u);
                            precise float _9137 = _8721 * _9135;
                            float _9141 = ((_8721 == 0.0f) || (_9135 == 0.0f)) ? 0.0f : _9137;
                            float _9142 = asfloat((_8694 && (_8726 && ((0u != _8750) && (sqrt(mad(_9098, _9091, mad(_9066, _9066, mad(_9058, _9058, _9068 ? 0.0f : _9071)))) < _8954)))) ? 1065353216u : 0u);
                            precise float _9144 = _8717 * _9142;
                            float _9148 = ((_8717 == 0.0f) || (_9142 == 0.0f)) ? 0.0f : _9144;
                            precise float _9149 = mad(_8721, _9135, _9124) + mad(_8717, _9142, _9134);
                            uint _24875;
                            uint _24877;
                            uint _24879;
                            uint _24881;
                            uint _24883;
                            if (9.9999997473787516355514526367188e-05f < _9149)
                            {
                                precise float _9152 = 1.0f / _9149;
                                precise float _9153 = _9152 * _9124;
                                bool _9154 = _9152 == 0.0f;
                                float _9157 = (_9154 || (_9124 == 0.0f)) ? 0.0f : _9153;
                                precise float _9158 = _9152 * _9141;
                                float _9161 = (_9154 || (_9141 == 0.0f)) ? 0.0f : _9158;
                                precise float _9162 = _9152 * _9134;
                                float _9165 = (_9154 || (_9134 == 0.0f)) ? 0.0f : _9162;
                                precise float _9166 = _9152 * _9148;
                                float _9169 = (_9154 || (_9148 == 0.0f)) ? 0.0f : _9166;
                                precise float _9170 = _8781 * _9157;
                                bool _9172 = _9157 == 0.0f;
                                precise float _9175 = _8776 * _9157;
                                float _9184 = mad((_8764 == 0.0f) ? 0.0f : _8777, _9169, mad((_8767 == 0.0f) ? 0.0f : _8787, _9165, mad(_8770, _9161, ((_8776 == 0.0f) || _9172) ? 0.0f : _9175)));
                                precise float _9185 = 1.0f + mad(_8783, _9169, mad(float(_8758 & 255u), _9165, mad(float(_8748 & 255u), _9161, ((_8781 == 0.0f) || _9172) ? 0.0f : _9170)));
                                uint _9189 = asuint(_9185) | _8547;
                                float _9193 = ((_9189 & 2147483647u) == 0u) ? asfloat(_9189) : min(_9185, asfloat(_8547));
                                uint _9194 = asuint(_9193);
                                precise float _9196 = asfloat(_8235) - _9184;
                                precise float _9204 = 1.0f / ((((1065353216u | _9194) & 2147483647u) == 0u) ? asfloat(1065353216u & _9194) : max(1.0f, _9193));
                                _24875 = _9077;
                                _24877 = _8771;
                                _24879 = _8784;
                                _24881 = _9194;
                                _24883 = asuint(mad(_9204, _9196, _9184));
                            }
                            else
                            {
                                _24875 = _9077;
                                _24877 = _8771;
                                _24879 = _8784;
                                _24881 = 1065353216u;
                                _24883 = _8235;
                            }
                            _24876 = _24875;
                            _24878 = _24877;
                            _24880 = _24879;
                            _24882 = _24881;
                            _24884 = _24883;
                        }
                        _9207 = _24876;
                        _9208 = _24878;
                        _9209 = _24880;
                        _9210 = _24882;
                        _9211 = _24884;
                    }
                    uint _9216 = min((((_104 + 352u) >> 5u) << 2u), 2147483584u);
                    float _9217 = asfloat(_9210);
                    float _9218 = WaveActiveMin(_9217);
                    uint _9219 = asuint(_9218);
                    float _9228 = asfloat(_8545);
                    precise float _9229 = _9228 + _9228;
                    precise float _9231 = 1.0f / ((((_9219 | 1065353216u) & 2147483647u) == 0u) ? asfloat(_9219 & 1065353216u) : max(_9218, 1.0f));
                    precise float _9235 = 0.5f + _9217;
                    uint _9236 = (0.000244140625f <= asfloat(_9211)) ? _9211 : 0u;
                    uint _9239 = ((uint(countbits(_8245.x) != 0u) != 0u) ? ((0u != _949) || _8450) : _8450) ? asuint(_9229) : _8545;
                    uint _9240 = uint(_9235);
                    float _9241 = asfloat(_9236);
                    uint _9243 = WaveReadLaneFirst(_9236);
                    float _9253 = (((1073741824u | _9239) & 2147483647u) == 0u) ? asfloat(1073741824u & _9239) : max(2.0f, asfloat(_9239));
                    precise float _9259 = _9231 * _9253;
                    uint4 _9267 = WaveActiveBallot(!(asfloat(_9243) == _9241));
                    bool _9273 = ((countbits(_9267.x) != 0u) ? 0u : 1u) != 0u;
                    uint _9274 = WaveReadLaneFirst(asuint(((_9231 == 0.0f) || (_9253 == 0.0f)) ? 0.0f : _9259));
                    heap_RWTexture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((_9216 >> 2u) * 4 + 0))), NULL_SLOT))[uint2(_413, _414)] = asfloat((((15u < _9240) ? 15u : _9240) << 8u) | uint(mad(255.0f, sqrt(_9241), 0.5f))).xxxx;
                    uint _9301 = asuint(asfloat(table_lists.Load<uint>((_139 >> 2u) * 4 + 0)));
                    uint _9302 = min(_9301, NULL_SLOT);
                    uint _9311 = asuint(asfloat(view_shifts.Load<uint>((min((min(_9301, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                    uint _9312 = 4u + _9311;
                    float _9319 = asfloat(heap_ByteAddressBuffer(_9302).Load<uint>((min(((_9312 < _9311) ? 4u : _9312), 2147483584u) >> 2u) * 4 + 0));
                    uint _9320 = 8u + _9311;
                    float _9327 = asfloat(heap_ByteAddressBuffer(_9302).Load<uint>((min(((_9320 < _9311) ? 8u : _9320), 2147483584u) >> 2u) * 4 + 0));
                    uint _9328 = 12u + _9311;
                    uint _9350 = asuint(heap_Texture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((_290 >> 2u) * 4 + 0))), NULL_SLOT)).Load(int3(uint2(_545, _551), 0u)).y);
                    precise float _9351 = asfloat(heap_ByteAddressBuffer(_9302).Load<uint>((min(((_9328 < _9311) ? 12u : _9328), 2147483584u) >> 2u) * 4 + 0)) + 1.0f;
                    precise float _9352 = _9351 - heap_Texture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((_276 >> 2u) * 4 + 0))), NULL_SLOT)).Load(int3(uint2(_545, _551), 0u)).x;
                    uint _9355 = 7u & _9350;
                    precise float _9356 = 1.0f / _9352;
                    uint _9357 = 1u & (_9350 >> 6u);
                    precise float _9361 = _9327 * _9356;
                    bool _9362 = _9327 == 0.0f;
                    float _9365 = (_9362 || (_9356 == 0.0f)) ? 0.0f : _9361;
                    precise float _9368 = (-0.0f) - _9365;
                    float _9369 = ((1u == (3u & _9350)) || ((2u == _9355) || (1u == _9357))) ? _9368 : _9365;
                    uint _9397;
                    uint _9398;
                    uint _9399;
                    if (_8450)
                    {
                        precise float _9371 = 1.0f / abs(_9369);
                        precise float _9372 = (-0.0f) - _1142;
                        float _9373 = mad(_9372, _9371, 1.0f);
                        uint _9374 = asuint(_9373);
                        bool _9376 = 0.0199999995529651641845703125f > abs(_9373);
                        _9397 = _9376 ? ((_9376 && ((_9376 ? ((_9376 ? ((_9376 && (0.0f > _9369)) ? 4294967295u : 0u) : 4294967295u) + uint(_9376 && (0.0f < _9369))) : 4294967295u) != (_9376 ? ((_9376 ? (_568 ? 4294967295u : 0u) : _9374) + uint(_9376 && (0.0f < _561))) : _9374))) ? 4294967295u : 0u) : 4294967295u;
                        _9398 = 0u;
                        _9399 = _8235;
                    }
                    else
                    {
                        _9397 = _9355;
                        _9398 = _9357;
                        _9399 = _9209;
                    }
                    uint _10132;
                    uint _10133;
                    uint _10134;
                    uint _10135;
                    uint _10136;
                    if (_8450)
                    {
                        _10132 = _9397;
                        _10133 = _9398;
                        _10134 = _9207;
                        _10135 = _9208;
                        _10136 = _9399;
                    }
                    else
                    {
                        uint _9417 = asuint(asfloat(table_lists.Load<uint>((_139 >> 2u) * 4 + 0)));
                        uint _9418 = min(_9417, NULL_SLOT);
                        uint _9427 = asuint(asfloat(view_shifts.Load<uint>((min((min(_9417, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                        uint _9428 = 68u + _9427;
                        float _9435 = asfloat(heap_ByteAddressBuffer(_9418).Load<uint>((min(((_9428 < _9427) ? 68u : _9428), 2147483584u) >> 2u) * 4 + 0));
                        uint _9436 = 72u + _9427;
                        float _9443 = asfloat(heap_ByteAddressBuffer(_9418).Load<uint>((min(((_9436 < _9427) ? 72u : _9436), 2147483584u) >> 2u) * 4 + 0));
                        uint _9444 = 76u + _9427;
                        float _9451 = asfloat(heap_ByteAddressBuffer(_9418).Load<uint>((min(((_9444 < _9427) ? 76u : _9444), 2147483584u) >> 2u) * 4 + 0));
                        uint _9452 = 80u + _9427;
                        float _9459 = asfloat(heap_ByteAddressBuffer(_9418).Load<uint>((min(((_9452 < _9427) ? 80u : _9452), 2147483584u) >> 2u) * 4 + 0));
                        uint _9467 = asuint(asfloat(table_lists.Load<uint>((min(((_104 >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                        uint _9468 = min(_9467, NULL_SLOT);
                        uint _9477 = asuint(asfloat(view_shifts.Load<uint>((min((min(_9467, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                        precise float _9491 = 0.5f + float(_551);
                        precise float _9492 = 0.5f + float(_545);
                        float4 _9493 = heap_Texture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((min((((_104 + 256u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0))), NULL_SLOT)).Load(int3(uint2(_545, _551), 0u));
                        precise float _9497 = 1.0f / _9443;
                        uint _9498 = 272u + _9477;
                        uint _9506 = 276u + _9477;
                        uint _9514 = 280u + _9477;
                        precise float _9522 = _9493.x + _9492;
                        precise float _9523 = _9493.y + _9491;
                        precise float _9524 = 1.0f / _9435;
                        precise float _9525 = _9451 * _9522;
                        bool _9526 = _9451 == 0.0f;
                        float _9529 = (_9526 || (_9522 == 0.0f)) ? 0.0f : _9525;
                        precise float _9530 = _9459 * _9523;
                        bool _9531 = _9459 == 0.0f;
                        float _9534 = (_9531 || (_9523 == 0.0f)) ? 0.0f : _9530;
                        float _9535 = mad(_9435, _9529, -0.5f);
                        float _9536 = mad(_9443, _9534, -0.5f);
                        float _9537 = mad(_9529, 2.0f, -1.0f);
                        float _9542 = frac(_9535);
                        float _9544 = (_9542 >= 1.0f) ? 0.999999940395355224609375f : _9542;
                        float _9545 = frac(_9536);
                        float _9547 = (_9545 >= 1.0f) ? 0.999999940395355224609375f : _9545;
                        bool _9549 = abs(_9537) < 1.0f;
                        precise float _9550 = 1.0f + floor(_9535);
                        precise float _9551 = 1.0f + floor(_9536);
                        precise float _9552 = 1.0f - _9547;
                        precise float _9553 = _9547 * _9544;
                        bool _9554 = _9547 == 0.0f;
                        bool _9555 = _9544 == 0.0f;
                        float _9557 = (_9554 || _9555) ? 0.0f : _9553;
                        precise float _9558 = _9550 * _9524;
                        bool _9559 = _9550 == 0.0f;
                        precise float _9563 = _9551 * _9497;
                        bool _9564 = _9551 == 0.0f;
                        bool _9565 = _9497 == 0.0f;
                        precise float _9568 = _9552 * _9544;
                        bool _9569 = _9552 == 0.0f;
                        float _9571 = (_9569 || _9555) ? 0.0f : _9568;
                        float4 _9575 = heap_Texture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((min((((_104 + 160u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0))), NULL_SLOT)).GatherRed(_61, float2((_9559 || (_9524 == 0.0f)) ? 0.0f : _9558, (_9564 || _9565) ? 0.0f : _9563));
                        uint _9577 = asuint(_9575.x);
                        uint _9579 = asuint(_9575.y);
                        uint _9581 = asuint(_9575.z);
                        uint _9583 = asuint(_9575.w);
                        precise float _9584 = 1.0f - _9544;
                        bool _9586 = abs(mad(_9534, 2.0f, -1.0f)) < 1.0f;
                        precise float _9587 = _9552 * _9584;
                        bool _9588 = _9584 == 0.0f;
                        float _9590 = (_9569 || _9588) ? 0.0f : _9587;
                        precise float _9592 = _9584 * _9547;
                        float _9594 = (_9588 || _9554) ? 0.0f : _9592;
                        float _9596 = float(_9583 & 255u);
                        float _9598 = float(_9581 & 255u);
                        float _9600 = float(_9577 & 255u);
                        float _9602 = float(_9579 & 255u);
                        uint _9604 = (_9581 >> 8u) & 15u;
                        precise float _9605 = 0.0039215688593685626983642578125f * _9596;
                        float _9607 = (_9596 == 0.0f) ? 0.0f : _9605;
                        uint _9609 = (_9577 >> 8u) & 15u;
                        uint _9611 = (_9579 >> 8u) & 15u;
                        precise float _9612 = 0.0039215688593685626983642578125f * _9598;
                        float _9614 = (_9598 == 0.0f) ? 0.0f : _9612;
                        uint _9616 = (_9583 >> 8u) & 15u;
                        precise float _9617 = 0.0039215688593685626983642578125f * _9600;
                        float _9619 = (_9600 == 0.0f) ? 0.0f : _9617;
                        precise float _9620 = 0.0039215688593685626983642578125f * _9602;
                        float _9622 = (_9602 == 0.0f) ? 0.0f : _9620;
                        float _9624 = float(_9604 & 255u);
                        precise float _9625 = _9614 * _9614;
                        float _9627 = (_9614 == 0.0f) ? 0.0f : _9625;
                        precise float _9630 = _9619 * _9619;
                        precise float _9637 = _9607 * _9607;
                        precise float _9640 = _9622 * _9622;
                        float _9642 = (_9622 == 0.0f) ? 0.0f : _9640;
                        uint _10108;
                        uint _10109;
                        uint _10110;
                        uint _10111;
                        if (_9549 ? (!_9586) : true)
                        {
                            _10108 = 1065353216u;
                            _10109 = asuint(_9590);
                            _10110 = 4294967295u;
                            _10111 = _8235;
                        }
                        else
                        {
                            precise float _9658 = _9451 * _9550;
                            precise float _9661 = _9459 * _9551;
                            precise float _9664 = _9319 + _9319;
                            precise float _9666 = _9491 + _9491;
                            precise float _9667 = 1.0f - mad(_9459, _9523, _9534);
                            float _9668 = abs(_9369);
                            precise float _9669 = _9668 * _9664;
                            float _9673 = ((_9668 == 0.0f) || (_9664 == 0.0f)) ? 0.0f : _9669;
                            uint _9682 = asuint(asfloat(table_lists.Load<uint>((_169 >> 2u) * 4 + 0)));
                            bool _9684 = (_9682 >> 31u) != 0u;
                            uint _9687 = _9684 ? (_9682 << 4u) : 0u;
                            uint _9688 = min((_9684 ? HEAP_VIEW_SLOT : _9682), NULL_SLOT);
                            uint _9691 = min(_9687, 2147483584u) >> 2u;
                            float3 _9701 = asfloat(uint3(heap_ByteAddressBuffer(_9688).Load<uint>(_9691 * 4 + 0), heap_ByteAddressBuffer(_9688).Load<uint>((_9691 + 1u) * 4 + 0), heap_ByteAddressBuffer(_9688).Load<uint>((_9691 + 2u) * 4 + 0)));
                            uint _9707 = min((_9687 + 16u), 2147483584u) >> 2u;
                            float3 _9717 = asfloat(uint3(heap_ByteAddressBuffer(_9688).Load<uint>(_9707 * 4 + 0), heap_ByteAddressBuffer(_9688).Load<uint>((_9707 + 1u) * 4 + 0), heap_ByteAddressBuffer(_9688).Load<uint>((_9707 + 2u) * 4 + 0)));
                            uint _9723 = min((_9687 + 32u), 2147483584u) >> 2u;
                            float3 _9733 = asfloat(uint3(heap_ByteAddressBuffer(_9688).Load<uint>(_9723 * 4 + 0), heap_ByteAddressBuffer(_9688).Load<uint>((_9723 + 1u) * 4 + 0), heap_ByteAddressBuffer(_9688).Load<uint>((_9723 + 2u) * 4 + 0)));
                            uint _9739 = min((_9687 + 48u), 2147483584u) >> 2u;
                            float3 _9749 = asfloat(uint3(heap_ByteAddressBuffer(_9688).Load<uint>(_9739 * 4 + 0), heap_ByteAddressBuffer(_9688).Load<uint>((_9739 + 1u) * 4 + 0), heap_ByteAddressBuffer(_9688).Load<uint>((_9739 + 2u) * 4 + 0)));
                            float _9750 = _9749.x;
                            float _9751 = _9749.y;
                            float _9752 = _9749.z;
                            uint _9757 = asuint(asfloat(table_lists.Load<uint>((_139 >> 2u) * 4 + 0)));
                            uint _9758 = min(_9757, NULL_SLOT);
                            uint _9767 = asuint(asfloat(view_shifts.Load<uint>((min((min(_9757, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                            uint _9768 = 16u + _9767;
                            uint _9776 = 20u + _9767;
                            uint _9784 = 24u + _9767;
                            uint _9792 = 28u + _9767;
                            uint _9800 = 32u + _9767;
                            uint _9808 = 36u + _9767;
                            uint _9816 = 40u + _9767;
                            uint _9824 = 44u + _9767;
                            uint _9832 = 48u + _9767;
                            precise float _9840 = _9492 + _9492;
                            precise float _9841 = (-0.0f) - _9666;
                            float _9842 = mad(_9841, _9459, 1.0f);
                            float4 _9854 = heap_Texture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((min((((_104 + 224u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0))), NULL_SLOT)).GatherRed(_61, float2((_9526 || _9559) ? 0.0f : _9658, (_9531 || _9564) ? 0.0f : _9661));
                            float _9859 = mad(_9840, _9451, -1.0f);
                            precise float _9862 = _9673 * _9497;
                            float _9865 = ((_9673 == 0.0f) || _9565) ? 0.0f : _9862;
                            float _9871 = mad(_9717.x, _9537, mad(_9717.y, _9667, _9717.z));
                            float _9872 = mad(_9701.x, _9537, mad(_9701.y, _9667, _9701.z));
                            float _9874 = mad(_9733.x, _9537, mad(_9733.y, _9667, _9733.z));
                            precise float _9876 = ((((1065353216u | _8524) & 2147483647u) == 0u) ? asfloat(1065353216u & _8524) : max(1.0f, asfloat(_8524))) * asfloat((_9549 && (_9586 && (0.0f > _9369))) ? 1077936128u : 1099956224u);
                            float _9877 = mad(asfloat(heap_ByteAddressBuffer(_9758).Load<uint>((min(((_9792 < _9767) ? 28u : _9792), 2147483584u) >> 2u) * 4 + 0)), _9859, mad(_9842, asfloat(heap_ByteAddressBuffer(_9758).Load<uint>((min(((_9800 < _9767) ? 32u : _9800), 2147483584u) >> 2u) * 4 + 0)), asfloat(heap_ByteAddressBuffer(_9758).Load<uint>((min(((_9808 < _9767) ? 36u : _9808), 2147483584u) >> 2u) * 4 + 0))));
                            float _9878 = mad(asfloat(heap_ByteAddressBuffer(_9758).Load<uint>((min(((_9768 < _9767) ? 16u : _9768), 2147483584u) >> 2u) * 4 + 0)), _9859, mad(_9842, asfloat(heap_ByteAddressBuffer(_9758).Load<uint>((min(((_9776 < _9767) ? 20u : _9776), 2147483584u) >> 2u) * 4 + 0)), asfloat(heap_ByteAddressBuffer(_9758).Load<uint>((min(((_9784 < _9767) ? 24u : _9784), 2147483584u) >> 2u) * 4 + 0))));
                            float _9879 = mad(asfloat(heap_ByteAddressBuffer(_9758).Load<uint>((min(((_9816 < _9767) ? 40u : _9816), 2147483584u) >> 2u) * 4 + 0)), _9859, mad(_9842, asfloat(heap_ByteAddressBuffer(_9758).Load<uint>((min(((_9824 < _9767) ? 44u : _9824), 2147483584u) >> 2u) * 4 + 0)), asfloat(heap_ByteAddressBuffer(_9758).Load<uint>((min(((_9832 < _9767) ? 48u : _9832), 2147483584u) >> 2u) * 4 + 0))));
                            precise float _9880 = _9876 * _9865;
                            float _9884 = ((_9876 == 0.0f) || (_9865 == 0.0f)) ? 0.0f : _9880;
                            float _9885 = abs(_9854.z);
                            precise float _9886 = _9871 * _9885;
                            bool _9887 = _9871 == 0.0f;
                            bool _9888 = _9885 == 0.0f;
                            float _9891 = abs(_9854.y);
                            precise float _9892 = _9871 * _9891;
                            bool _9893 = _9891 == 0.0f;
                            float _9896 = abs(_9854.w);
                            precise float _9897 = _9871 * _9896;
                            bool _9898 = _9896 == 0.0f;
                            precise float _9901 = _9872 * _9885;
                            bool _9902 = _9872 == 0.0f;
                            float _9905 = abs(_9854.x);
                            precise float _9906 = _9871 * _9905;
                            bool _9907 = _9905 == 0.0f;
                            precise float _9910 = (-0.0f) - ((_9887 || _9888) ? 0.0f : _9886);
                            precise float _9912 = (-0.0f) - ((_9887 || _9893) ? 0.0f : _9892);
                            precise float _9914 = _9872 * _9891;
                            precise float _9917 = _9872 * _9896;
                            precise float _9920 = (-0.0f) - ((_9887 || _9898) ? 0.0f : _9897);
                            precise float _9922 = (-0.0f) - ((_9887 || _9907) ? 0.0f : _9906);
                            precise float _9924 = _9874 * _9885;
                            bool _9925 = _9874 == 0.0f;
                            precise float _9928 = (-0.0f) - ((_9902 || _9888) ? 0.0f : _9901);
                            precise float _9930 = _9874 * _9891;
                            precise float _9933 = _9751 + mad(_9877, _9668, _9910);
                            precise float _9934 = (-0.0f) - ((_9902 || _9893) ? 0.0f : _9914);
                            precise float _9936 = _9872 * _9905;
                            precise float _9939 = _9751 + mad(_9877, _9668, _9912);
                            precise float _9940 = _9874 * _9896;
                            precise float _9943 = (-0.0f) - ((_9902 || _9898) ? 0.0f : _9917);
                            precise float _9945 = _9751 + mad(_9877, _9668, _9920);
                            precise float _9946 = (-0.0f) - ((_9925 || _9888) ? 0.0f : _9924);
                            precise float _9948 = (-0.0f) - ((_9925 || _9893) ? 0.0f : _9930);
                            precise float _9950 = (-0.0f) - asfloat(heap_ByteAddressBuffer(_9468).Load<uint>((min(((_9506 < _9477) ? 276u : _9506), 2147483584u) >> 2u) * 4 + 0));
                            precise float _9951 = _9950 * _9933;
                            bool _9952 = _9950 == 0.0f;
                            bool _9953 = _9933 == 0.0f;
                            precise float _9956 = _9750 + mad(_9878, _9668, _9928);
                            precise float _9957 = _9933 * _9933;
                            precise float _9959 = _9874 * _9905;
                            precise float _9962 = (-0.0f) - ((_9902 || _9907) ? 0.0f : _9936);
                            precise float _9964 = _9750 + mad(_9878, _9668, _9934);
                            precise float _9965 = _9950 * _9939;
                            bool _9966 = _9939 == 0.0f;
                            precise float _9969 = _9939 * _9939;
                            precise float _9971 = _9751 + mad(_9877, _9668, _9922);
                            precise float _9972 = (-0.0f) - ((_9925 || _9898) ? 0.0f : _9940);
                            precise float _9974 = _9950 * _9945;
                            bool _9975 = _9945 == 0.0f;
                            precise float _9978 = _9750 + mad(_9878, _9668, _9943);
                            precise float _9979 = _9945 * _9945;
                            precise float _9981 = (-0.0f) - ((_9925 || _9907) ? 0.0f : _9959);
                            precise float _9983 = _9750 + mad(_9878, _9668, _9962);
                            precise float _9984 = _9950 * _9971;
                            bool _9985 = _9971 == 0.0f;
                            precise float _9988 = _9971 * _9971;
                            precise float _9990 = _9752 + mad(_9879, _9668, _9946);
                            precise float _9991 = (-0.0f) - asfloat(heap_ByteAddressBuffer(_9468).Load<uint>((min(((_9498 < _9477) ? 272u : _9498), 2147483584u) >> 2u) * 4 + 0));
                            precise float _9994 = _9752 + mad(_9879, _9668, _9948);
                            precise float _9997 = _9752 + mad(_9879, _9668, _9972);
                            precise float _10000 = (-0.0f) - asfloat(heap_ByteAddressBuffer(_9468).Load<uint>((min(((_9514 < _9477) ? 280u : _9514), 2147483584u) >> 2u) * 4 + 0));
                            float _10001 = mad(_10000, _9990, mad(_9991, _9956, (_9952 || _9953) ? 0.0f : _9951));
                            precise float _10003 = _9752 + mad(_9879, _9668, _9981);
                            float _10006 = mad(_10000, _9994, mad(_9991, _9964, (_9952 || _9966) ? 0.0f : _9965));
                            float _10008 = mad(_10000, _9997, mad(_9991, _9978, (_9952 || _9975) ? 0.0f : _9974));
                            float _10010 = mad(_10000, _10003, mad(_9991, _9983, (_9952 || _9985) ? 0.0f : _9984));
                            precise float _10012 = (-0.0f) - _10001;
                            precise float _10014 = (-0.0f) - _10006;
                            precise float _10016 = (-0.0f) - _10008;
                            precise float _10018 = (-0.0f) - _10010;
                            float _10031 = asfloat((_9549 && (_9586 && ((0u != _9604) && (sqrt(mad(_10012, _10001, mad(_9990, _9990, mad(_9956, _9956, _9953 ? 0.0f : _9957)))) < _9884)))) ? 1065353216u : 0u);
                            precise float _10032 = _9571 * _10031;
                            float _10036 = ((_9571 == 0.0f) || (_10031 == 0.0f)) ? 0.0f : _10032;
                            float _10046 = asfloat((_9549 && (_9586 && ((0u != _9611) && (sqrt(mad(_10014, _10006, mad(_9994, _9994, mad(_9964, _9964, _9966 ? 0.0f : _9969)))) < _9884)))) ? 1065353216u : 0u);
                            precise float _10047 = _9557 * _10046;
                            float _10051 = ((_9557 == 0.0f) || (_10046 == 0.0f)) ? 0.0f : _10047;
                            float _10056 = asfloat((_9549 && (_9586 && ((0u != _9616) && (sqrt(mad(_10016, _10008, mad(_9997, _9997, mad(_9978, _9978, _9975 ? 0.0f : _9979)))) < _9884)))) ? 1065353216u : 0u);
                            precise float _10058 = _9590 * _10056;
                            float _10062 = ((_9590 == 0.0f) || (_10056 == 0.0f)) ? 0.0f : _10058;
                            float _10063 = asfloat((_9549 && (_9586 && ((0u != _9609) && (sqrt(mad(_10018, _10010, mad(_10003, _10003, mad(_9983, _9983, _9985 ? 0.0f : _9988)))) < _9884)))) ? 1065353216u : 0u);
                            precise float _10065 = _9594 * _10063;
                            float _10069 = ((_9594 == 0.0f) || (_10063 == 0.0f)) ? 0.0f : _10065;
                            uint _10070 = asuint(_10069);
                            precise float _10071 = mad(_9590, _10056, _10036) + mad(_9594, _10063, _10051);
                            uint _24871;
                            uint _24872;
                            uint _24873;
                            uint _24874;
                            if (9.9999997473787516355514526367188e-05f < _10071)
                            {
                                precise float _10073 = 1.0f / _10071;
                                precise float _10074 = _10073 * _10036;
                                bool _10075 = _10073 == 0.0f;
                                float _10078 = (_10075 || (_10036 == 0.0f)) ? 0.0f : _10074;
                                precise float _10079 = _10073 * _10062;
                                float _10082 = (_10075 || (_10062 == 0.0f)) ? 0.0f : _10079;
                                precise float _10083 = _10073 * _10051;
                                float _10086 = (_10075 || (_10051 == 0.0f)) ? 0.0f : _10083;
                                precise float _10087 = _9624 * _10078;
                                bool _10089 = _10078 == 0.0f;
                                precise float _10092 = _9627 * _10078;
                                precise float _10098 = _10073 * _10069;
                                float _10101 = (_10075 || (_10069 == 0.0f)) ? 0.0f : _10098;
                                _24871 = asuint(mad(float(_9609 & 255u), _10101, mad(float(_9611 & 255u), _10086, mad(float(_9616 & 255u), _10082, ((_9624 == 0.0f) || _10089) ? 0.0f : _10087))));
                                _24872 = _10070;
                                _24873 = 0u;
                                _24874 = asuint(mad((_9619 == 0.0f) ? 0.0f : _9630, _10101, mad(_9642, _10086, mad((_9607 == 0.0f) ? 0.0f : _9637, _10082, ((_9627 == 0.0f) || _10089) ? 0.0f : _10092))));
                            }
                            else
                            {
                                _24871 = 1065353216u;
                                _24872 = _10070;
                                _24873 = 4294967295u;
                                _24874 = _8235;
                            }
                            _10108 = _24871;
                            _10109 = _24872;
                            _10110 = _24873;
                            _10111 = _24874;
                        }
                        bool _10112 = 4294967295u == _10110;
                        precise float _10115 = 1.0f / abs(_9369);
                        precise float _10118 = (-0.0f) - _1142;
                        _10132 = (0u != (_10112 ? ((_10112 && (abs(asfloat(_10112 ? asuint(mad(_10118, asfloat(_10112 ? asuint(_10115) : _10109), 1.0f)) : _10109)) >= asfloat(_8522))) ? uint(_10112) : 0u) : 0u)) ? 4294967295u : 0u;
                        _10133 = _10108;
                        _10134 = asuint(_9642);
                        _10135 = _10110;
                        _10136 = _10111;
                    }
                    uint _10227;
                    uint _10228;
                    if (4294967295u == _10132)
                    {
                        precise float _10140 = 1.0f / abs(asfloat(_8494));
                        float _10141 = asfloat(_8498);
                        precise float _10142 = 0.25f * _10141;
                        bool _10143 = _10141 == 0.0f;
                        precise float _10145 = 1.0f / _1142;
                        float _10146 = asfloat(_8235);
                        precise float _10150 = 1.0f / abs(asfloat(_8495));
                        precise float _10152 = (-0.0f) - abs(_9369);
                        float _10154 = asfloat(_8459);
                        precise float _10158 = 1.0f / abs(asfloat(_8472));
                        bool _10161 = 0.02500000037252902984619140625f > abs(mad(_10152, _10140, 1.0f));
                        float _10163 = asfloat(_8468);
                        bool _10168 = 0.02500000037252902984619140625f > abs(mad(_10152, _10145, 1.0f));
                        bool _10171 = 0.02500000037252902984619140625f > abs(mad(_10152, _10150, 1.0f));
                        bool _10175 = 0.02500000037252902984619140625f > abs(mad(_10152, _10158, 1.0f));
                        uint _24869;
                        uint _24870;
                        if (_10161 ? false : (_10168 ? false : (_10171 ? false : (!_10175))))
                        {
                            _24869 = 0u;
                            _24870 = asuint(mad(0.25f, _10163, mad(0.25f, _10154, mad(0.25f, _10146, _10143 ? 0.0f : _10142))));
                        }
                        else
                        {
                            float _10182 = asfloat(_10168 ? 1065353216u : 0u);
                            float _10183 = asfloat(_10161 ? 1065353216u : 0u);
                            precise float _10184 = _10182 + _10183;
                            float _10185 = asfloat(_10175 ? 1065353216u : 0u);
                            float _10186 = asfloat(_10171 ? 1065353216u : 0u);
                            precise float _10187 = _10185 + _10186;
                            precise float _10188 = _10184 + _10187;
                            precise float _10189 = 1.0f / _10188;
                            precise float _10190 = _10189 * _10183;
                            bool _10191 = _10189 == 0.0f;
                            float _10194 = (_10191 || (_10183 == 0.0f)) ? 0.0f : _10190;
                            precise float _10195 = _10189 * _10182;
                            float _10198 = (_10191 || (_10182 == 0.0f)) ? 0.0f : _10195;
                            precise float _10199 = _10189 * _10186;
                            float _10202 = (_10191 || (_10186 == 0.0f)) ? 0.0f : _10199;
                            precise float _10203 = _10189 * _10185;
                            float _10206 = (_10191 || (_10185 == 0.0f)) ? 0.0f : _10203;
                            precise float _10207 = _10141 * _10194;
                            bool _10208 = _10194 == 0.0f;
                            float _10211 = asfloat(_8509);
                            precise float _10212 = _10211 * _10194;
                            _24869 = asuint(mad(asfloat(_8504), _10206, mad(asfloat(_8505), _10202, mad(asfloat(_8500), _10198, ((_10211 == 0.0f) || _10208) ? 0.0f : _10212))));
                            _24870 = asuint(mad(_10163, _10206, mad(_10154, _10202, mad(_10146, _10198, (_10143 || _10208) ? 0.0f : _10207))));
                        }
                        _10227 = _24869;
                        _10228 = _24870;
                    }
                    else
                    {
                        _10227 = _10133;
                        _10228 = _10136;
                    }
                    uint _10231 = (0.000244140625f <= asfloat(_10228)) ? _10228 : 0u;
                    float _10237 = asfloat(_10231);
                    uint _10252;
                    uint _10253;
                    uint _10254;
                    if (countbits(WaveActiveBallot(!(asfloat(WaveReadLaneAt(_10231, firstbitlow(WaveActiveBallot(true).x))) == _10237)).x) != 0u)
                    {
                        _10252 = 0u;
                        _10253 = 0u;
                        _10254 = 0u;
                    }
                    else
                    {
                        _10252 = uint((0.0f == _10237) && ((0.0f == _9241) && _9273));
                        _10253 = uint((1.0f == _10237) && (_9273 && (1.0f == _9241)));
                        _10254 = uint(_9273);
                    }
                    precise float _10257 = 0.5f + asfloat(_10227);
                    uint _10266 = WaveReadLaneFirst(_10254);
                    uint _10267 = uint(_10257);
                    heap_RWTexture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((_9216 >> 2u) * 4 + 0))), NULL_SLOT))[uint2(_545, _551)] = asfloat((((15u < _10267) ? 15u : _10267) << 8u) | uint(mad(255.0f, sqrt(_10237), 0.5f))).xxxx;
                    uint _10299 = asuint(heap_Texture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((_290 >> 2u) * 4 + 0))), NULL_SLOT)).Load(int3(uint2(_550, _549), 0u)).y);
                    precise float _10300 = _9351 - heap_Texture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((_276 >> 2u) * 4 + 0))), NULL_SLOT)).Load(int3(uint2(_550, _549), 0u)).x;
                    uint _10303 = 7u & _10299;
                    precise float _10304 = 1.0f / _10300;
                    uint _10305 = 1u & (_10299 >> 6u);
                    precise float _10309 = _9327 * _10304;
                    float _10312 = (_9362 || (_10304 == 0.0f)) ? 0.0f : _10309;
                    precise float _10315 = (-0.0f) - _10312;
                    float _10316 = ((1u == (3u & _10299)) || ((2u == _10303) || (1u == _10305))) ? _10315 : _10312;
                    uint _10344;
                    uint _10345;
                    uint _10346;
                    if (_8450)
                    {
                        precise float _10318 = 1.0f / abs(_10316);
                        precise float _10319 = (-0.0f) - _1142;
                        float _10320 = mad(_10319, _10318, 1.0f);
                        bool _10323 = 0.0199999995529651641845703125f > abs(_10320);
                        _10344 = _10323 ? ((_10323 && ((_10323 ? ((_10323 ? ((_10323 && (0.0f > _10316)) ? 4294967295u : 0u) : 4294967295u) + uint(_10323 && (0.0f < _10316))) : 4294967295u) != (_10323 ? ((_10323 ? (_568 ? 4294967295u : 0u) : asuint(_10320)) + uint(_10323 && (0.0f < _561))) : _10254))) ? 4294967295u : 0u) : 4294967295u;
                        _10345 = 0u;
                        _10346 = _8235;
                    }
                    else
                    {
                        _10344 = _10303;
                        _10345 = _10305;
                        _10346 = _10135;
                    }
                    uint _11079;
                    uint _11080;
                    uint _11081;
                    uint _11082;
                    if (_8450)
                    {
                        _11079 = _10344;
                        _11080 = _10345;
                        _11081 = _10134;
                        _11082 = _10346;
                    }
                    else
                    {
                        uint _10363 = asuint(asfloat(table_lists.Load<uint>((_139 >> 2u) * 4 + 0)));
                        uint _10364 = min(_10363, NULL_SLOT);
                        uint _10373 = asuint(asfloat(view_shifts.Load<uint>((min((min(_10363, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                        uint _10374 = 68u + _10373;
                        float _10381 = asfloat(heap_ByteAddressBuffer(_10364).Load<uint>((min(((_10374 < _10373) ? 68u : _10374), 2147483584u) >> 2u) * 4 + 0));
                        uint _10382 = 72u + _10373;
                        float _10389 = asfloat(heap_ByteAddressBuffer(_10364).Load<uint>((min(((_10382 < _10373) ? 72u : _10382), 2147483584u) >> 2u) * 4 + 0));
                        uint _10390 = 76u + _10373;
                        float _10397 = asfloat(heap_ByteAddressBuffer(_10364).Load<uint>((min(((_10390 < _10373) ? 76u : _10390), 2147483584u) >> 2u) * 4 + 0));
                        uint _10398 = 80u + _10373;
                        float _10405 = asfloat(heap_ByteAddressBuffer(_10364).Load<uint>((min(((_10398 < _10373) ? 80u : _10398), 2147483584u) >> 2u) * 4 + 0));
                        uint _10413 = asuint(asfloat(table_lists.Load<uint>((min(((_104 >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                        uint _10414 = min(_10413, NULL_SLOT);
                        uint _10423 = asuint(asfloat(view_shifts.Load<uint>((min((min(_10413, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                        precise float _10438 = 0.5f + float(_550);
                        precise float _10439 = 0.5f + float(_549);
                        float4 _10440 = heap_Texture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((min((((_104 + 256u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0))), NULL_SLOT)).Load(int3(uint2(_550, _549), 0u));
                        precise float _10444 = 1.0f / _10381;
                        uint _10445 = 272u + _10423;
                        uint _10453 = 276u + _10423;
                        uint _10461 = 280u + _10423;
                        precise float _10469 = 1.0f / _10389;
                        precise float _10470 = _10440.x + _10438;
                        precise float _10471 = _10440.y + _10439;
                        precise float _10472 = _10397 * _10470;
                        bool _10473 = _10397 == 0.0f;
                        float _10476 = (_10473 || (_10470 == 0.0f)) ? 0.0f : _10472;
                        precise float _10477 = _10405 * _10471;
                        bool _10478 = _10405 == 0.0f;
                        float _10481 = (_10478 || (_10471 == 0.0f)) ? 0.0f : _10477;
                        float _10482 = mad(_10381, _10476, -0.5f);
                        float _10483 = mad(_10389, _10481, -0.5f);
                        float _10484 = mad(_10476, 2.0f, -1.0f);
                        float _10489 = frac(_10482);
                        float _10491 = (_10489 >= 1.0f) ? 0.999999940395355224609375f : _10489;
                        float _10492 = frac(_10483);
                        float _10494 = (_10492 >= 1.0f) ? 0.999999940395355224609375f : _10492;
                        bool _10496 = abs(mad(_10481, 2.0f, -1.0f)) < 1.0f;
                        precise float _10497 = 1.0f + floor(_10482);
                        precise float _10498 = 1.0f + floor(_10483);
                        bool _10500 = abs(_10484) < 1.0f;
                        precise float _10501 = _10497 * _10444;
                        bool _10502 = _10497 == 0.0f;
                        precise float _10506 = _10498 * _10469;
                        bool _10507 = _10498 == 0.0f;
                        bool _10508 = _10469 == 0.0f;
                        precise float _10511 = 1.0f - _10491;
                        float4 _10515 = heap_Texture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((min((((_104 + 160u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0))), NULL_SLOT)).GatherRed(_61, float2((_10502 || (_10444 == 0.0f)) ? 0.0f : _10501, (_10507 || _10508) ? 0.0f : _10506));
                        uint _10517 = asuint(_10515.x);
                        uint _10519 = asuint(_10515.y);
                        uint _10521 = asuint(_10515.z);
                        uint _10523 = asuint(_10515.w);
                        precise float _10524 = 1.0f - _10494;
                        precise float _10525 = _10494 * _10491;
                        bool _10526 = _10494 == 0.0f;
                        bool _10527 = _10491 == 0.0f;
                        float _10529 = (_10526 || _10527) ? 0.0f : _10525;
                        precise float _10530 = _10524 * _10511;
                        bool _10531 = _10524 == 0.0f;
                        bool _10532 = _10511 == 0.0f;
                        float _10534 = (_10531 || _10532) ? 0.0f : _10530;
                        precise float _10536 = _10524 * _10491;
                        float _10538 = (_10531 || _10527) ? 0.0f : _10536;
                        precise float _10539 = _10511 * _10494;
                        float _10541 = (_10532 || _10526) ? 0.0f : _10539;
                        float _10543 = float(_10523 & 255u);
                        float _10545 = float(_10521 & 255u);
                        float _10547 = float(_10517 & 255u);
                        float _10549 = float(_10519 & 255u);
                        uint _10551 = (_10521 >> 8u) & 15u;
                        precise float _10552 = 0.0039215688593685626983642578125f * _10543;
                        float _10554 = (_10543 == 0.0f) ? 0.0f : _10552;
                        uint _10556 = (_10517 >> 8u) & 15u;
                        uint _10558 = (_10519 >> 8u) & 15u;
                        precise float _10559 = 0.0039215688593685626983642578125f * _10545;
                        float _10561 = (_10545 == 0.0f) ? 0.0f : _10559;
                        uint _10563 = (_10523 >> 8u) & 15u;
                        precise float _10564 = 0.0039215688593685626983642578125f * _10547;
                        float _10566 = (_10547 == 0.0f) ? 0.0f : _10564;
                        precise float _10567 = 0.0039215688593685626983642578125f * _10549;
                        float _10569 = (_10549 == 0.0f) ? 0.0f : _10567;
                        float _10571 = float(_10551 & 255u);
                        precise float _10573 = _10561 * _10561;
                        float _10575 = (_10561 == 0.0f) ? 0.0f : _10573;
                        precise float _10578 = _10566 * _10566;
                        precise float _10585 = _10554 * _10554;
                        precise float _10588 = _10569 * _10569;
                        uint _11055;
                        uint _11056;
                        uint _11057;
                        uint _11058;
                        if (_10496 ? (!_10500) : true)
                        {
                            _11055 = 1065353216u;
                            _11056 = asuint(_10534);
                            _11057 = 4294967295u;
                            _11058 = _8235;
                        }
                        else
                        {
                            precise float _10605 = _10397 * _10497;
                            precise float _10608 = _10405 * _10498;
                            precise float _10611 = _9319 + _9319;
                            precise float _10613 = _10439 + _10439;
                            precise float _10614 = 1.0f - mad(_10405, _10471, _10481);
                            float _10615 = abs(_10316);
                            precise float _10616 = _10615 * _10611;
                            float _10620 = ((_10615 == 0.0f) || (_10611 == 0.0f)) ? 0.0f : _10616;
                            uint _10629 = asuint(asfloat(table_lists.Load<uint>((_169 >> 2u) * 4 + 0)));
                            bool _10631 = (_10629 >> 31u) != 0u;
                            uint _10634 = _10631 ? (_10629 << 4u) : 0u;
                            uint _10635 = min((_10631 ? HEAP_VIEW_SLOT : _10629), NULL_SLOT);
                            uint _10638 = min(_10634, 2147483584u) >> 2u;
                            float3 _10648 = asfloat(uint3(heap_ByteAddressBuffer(_10635).Load<uint>(_10638 * 4 + 0), heap_ByteAddressBuffer(_10635).Load<uint>((_10638 + 1u) * 4 + 0), heap_ByteAddressBuffer(_10635).Load<uint>((_10638 + 2u) * 4 + 0)));
                            uint _10654 = min((_10634 + 16u), 2147483584u) >> 2u;
                            float3 _10664 = asfloat(uint3(heap_ByteAddressBuffer(_10635).Load<uint>(_10654 * 4 + 0), heap_ByteAddressBuffer(_10635).Load<uint>((_10654 + 1u) * 4 + 0), heap_ByteAddressBuffer(_10635).Load<uint>((_10654 + 2u) * 4 + 0)));
                            uint _10670 = min((_10634 + 32u), 2147483584u) >> 2u;
                            float3 _10680 = asfloat(uint3(heap_ByteAddressBuffer(_10635).Load<uint>(_10670 * 4 + 0), heap_ByteAddressBuffer(_10635).Load<uint>((_10670 + 1u) * 4 + 0), heap_ByteAddressBuffer(_10635).Load<uint>((_10670 + 2u) * 4 + 0)));
                            uint _10686 = min((_10634 + 48u), 2147483584u) >> 2u;
                            float3 _10696 = asfloat(uint3(heap_ByteAddressBuffer(_10635).Load<uint>(_10686 * 4 + 0), heap_ByteAddressBuffer(_10635).Load<uint>((_10686 + 1u) * 4 + 0), heap_ByteAddressBuffer(_10635).Load<uint>((_10686 + 2u) * 4 + 0)));
                            float _10697 = _10696.x;
                            float _10698 = _10696.y;
                            float _10699 = _10696.z;
                            uint _10704 = asuint(asfloat(table_lists.Load<uint>((_139 >> 2u) * 4 + 0)));
                            uint _10705 = min(_10704, NULL_SLOT);
                            uint _10714 = asuint(asfloat(view_shifts.Load<uint>((min((min(_10704, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                            uint _10715 = 16u + _10714;
                            uint _10723 = 20u + _10714;
                            uint _10731 = 24u + _10714;
                            uint _10739 = 28u + _10714;
                            uint _10747 = 32u + _10714;
                            uint _10755 = 36u + _10714;
                            uint _10763 = 40u + _10714;
                            uint _10771 = 44u + _10714;
                            uint _10779 = 48u + _10714;
                            precise float _10787 = _10438 + _10438;
                            precise float _10788 = (-0.0f) - _10613;
                            float _10789 = mad(_10788, _10405, 1.0f);
                            float4 _10801 = heap_Texture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((min((((_104 + 224u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0))), NULL_SLOT)).GatherRed(_61, float2((_10473 || _10502) ? 0.0f : _10605, (_10478 || _10507) ? 0.0f : _10608));
                            float _10806 = mad(_10787, _10397, -1.0f);
                            precise float _10808 = _10620 * _10469;
                            float _10811 = ((_10620 == 0.0f) || _10508) ? 0.0f : _10808;
                            float _10817 = mad(_10664.x, _10484, mad(_10664.y, _10614, _10664.z));
                            float _10818 = mad(_10648.x, _10484, mad(_10648.y, _10614, _10648.z));
                            float _10820 = mad(_10680.x, _10484, mad(_10680.y, _10614, _10680.z));
                            precise float _10822 = ((((1065353216u | _8524) & 2147483647u) == 0u) ? asfloat(1065353216u & _8524) : max(1.0f, asfloat(_8524))) * asfloat((_10496 && (_10500 && (0.0f > _10316))) ? 1077936128u : 1099956224u);
                            float _10823 = mad(asfloat(heap_ByteAddressBuffer(_10705).Load<uint>((min(((_10739 < _10714) ? 28u : _10739), 2147483584u) >> 2u) * 4 + 0)), _10806, mad(_10789, asfloat(heap_ByteAddressBuffer(_10705).Load<uint>((min(((_10747 < _10714) ? 32u : _10747), 2147483584u) >> 2u) * 4 + 0)), asfloat(heap_ByteAddressBuffer(_10705).Load<uint>((min(((_10755 < _10714) ? 36u : _10755), 2147483584u) >> 2u) * 4 + 0))));
                            float _10824 = mad(asfloat(heap_ByteAddressBuffer(_10705).Load<uint>((min(((_10715 < _10714) ? 16u : _10715), 2147483584u) >> 2u) * 4 + 0)), _10806, mad(_10789, asfloat(heap_ByteAddressBuffer(_10705).Load<uint>((min(((_10723 < _10714) ? 20u : _10723), 2147483584u) >> 2u) * 4 + 0)), asfloat(heap_ByteAddressBuffer(_10705).Load<uint>((min(((_10731 < _10714) ? 24u : _10731), 2147483584u) >> 2u) * 4 + 0))));
                            float _10825 = mad(asfloat(heap_ByteAddressBuffer(_10705).Load<uint>((min(((_10763 < _10714) ? 40u : _10763), 2147483584u) >> 2u) * 4 + 0)), _10806, mad(_10789, asfloat(heap_ByteAddressBuffer(_10705).Load<uint>((min(((_10771 < _10714) ? 44u : _10771), 2147483584u) >> 2u) * 4 + 0)), asfloat(heap_ByteAddressBuffer(_10705).Load<uint>((min(((_10779 < _10714) ? 48u : _10779), 2147483584u) >> 2u) * 4 + 0))));
                            precise float _10827 = _10822 * _10811;
                            float _10831 = ((_10822 == 0.0f) || (_10811 == 0.0f)) ? 0.0f : _10827;
                            float _10832 = abs(_10801.z);
                            precise float _10833 = _10817 * _10832;
                            bool _10834 = _10817 == 0.0f;
                            bool _10835 = _10832 == 0.0f;
                            float _10838 = abs(_10801.y);
                            precise float _10839 = _10817 * _10838;
                            bool _10840 = _10838 == 0.0f;
                            float _10843 = abs(_10801.w);
                            precise float _10844 = _10817 * _10843;
                            bool _10845 = _10843 == 0.0f;
                            precise float _10848 = _10818 * _10832;
                            bool _10849 = _10818 == 0.0f;
                            float _10852 = abs(_10801.x);
                            precise float _10853 = _10817 * _10852;
                            bool _10854 = _10852 == 0.0f;
                            precise float _10857 = (-0.0f) - ((_10834 || _10835) ? 0.0f : _10833);
                            precise float _10859 = (-0.0f) - ((_10834 || _10840) ? 0.0f : _10839);
                            precise float _10861 = _10818 * _10838;
                            precise float _10864 = _10818 * _10843;
                            precise float _10867 = (-0.0f) - ((_10834 || _10845) ? 0.0f : _10844);
                            precise float _10869 = (-0.0f) - ((_10834 || _10854) ? 0.0f : _10853);
                            precise float _10871 = _10820 * _10832;
                            bool _10872 = _10820 == 0.0f;
                            precise float _10875 = (-0.0f) - ((_10849 || _10835) ? 0.0f : _10848);
                            precise float _10877 = _10820 * _10838;
                            precise float _10880 = _10698 + mad(_10823, _10615, _10857);
                            precise float _10881 = (-0.0f) - ((_10849 || _10840) ? 0.0f : _10861);
                            precise float _10883 = _10818 * _10852;
                            precise float _10886 = _10698 + mad(_10823, _10615, _10859);
                            precise float _10887 = _10820 * _10843;
                            precise float _10890 = (-0.0f) - ((_10849 || _10845) ? 0.0f : _10864);
                            precise float _10892 = _10698 + mad(_10823, _10615, _10867);
                            precise float _10893 = (-0.0f) - ((_10872 || _10835) ? 0.0f : _10871);
                            precise float _10895 = (-0.0f) - ((_10872 || _10840) ? 0.0f : _10877);
                            precise float _10897 = (-0.0f) - asfloat(heap_ByteAddressBuffer(_10414).Load<uint>((min(((_10453 < _10423) ? 276u : _10453), 2147483584u) >> 2u) * 4 + 0));
                            precise float _10898 = _10897 * _10880;
                            bool _10899 = _10897 == 0.0f;
                            bool _10900 = _10880 == 0.0f;
                            precise float _10903 = _10697 + mad(_10824, _10615, _10875);
                            precise float _10904 = _10880 * _10880;
                            precise float _10906 = _10820 * _10852;
                            precise float _10909 = (-0.0f) - ((_10849 || _10854) ? 0.0f : _10883);
                            precise float _10911 = _10697 + mad(_10824, _10615, _10881);
                            precise float _10912 = _10897 * _10886;
                            bool _10913 = _10886 == 0.0f;
                            precise float _10916 = _10886 * _10886;
                            precise float _10918 = _10698 + mad(_10823, _10615, _10869);
                            precise float _10919 = (-0.0f) - ((_10872 || _10845) ? 0.0f : _10887);
                            precise float _10921 = _10897 * _10892;
                            bool _10922 = _10892 == 0.0f;
                            precise float _10925 = _10697 + mad(_10824, _10615, _10890);
                            precise float _10926 = _10892 * _10892;
                            precise float _10928 = (-0.0f) - ((_10872 || _10854) ? 0.0f : _10906);
                            precise float _10930 = _10697 + mad(_10824, _10615, _10909);
                            precise float _10931 = _10897 * _10918;
                            bool _10932 = _10918 == 0.0f;
                            precise float _10935 = _10918 * _10918;
                            precise float _10937 = _10699 + mad(_10825, _10615, _10893);
                            precise float _10938 = (-0.0f) - asfloat(heap_ByteAddressBuffer(_10414).Load<uint>((min(((_10445 < _10423) ? 272u : _10445), 2147483584u) >> 2u) * 4 + 0));
                            precise float _10941 = _10699 + mad(_10825, _10615, _10895);
                            precise float _10944 = _10699 + mad(_10825, _10615, _10919);
                            precise float _10947 = (-0.0f) - asfloat(heap_ByteAddressBuffer(_10414).Load<uint>((min(((_10461 < _10423) ? 280u : _10461), 2147483584u) >> 2u) * 4 + 0));
                            float _10948 = mad(_10947, _10937, mad(_10938, _10903, (_10899 || _10900) ? 0.0f : _10898));
                            precise float _10950 = _10699 + mad(_10825, _10615, _10928);
                            float _10953 = mad(_10947, _10941, mad(_10938, _10911, (_10899 || _10913) ? 0.0f : _10912));
                            float _10955 = mad(_10947, _10944, mad(_10938, _10925, (_10899 || _10922) ? 0.0f : _10921));
                            float _10957 = mad(_10947, _10950, mad(_10938, _10930, (_10899 || _10932) ? 0.0f : _10931));
                            precise float _10959 = (-0.0f) - _10948;
                            precise float _10961 = (-0.0f) - _10953;
                            precise float _10963 = (-0.0f) - _10955;
                            precise float _10965 = (-0.0f) - _10957;
                            float _10978 = asfloat((_10496 && (_10500 && ((0u != _10551) && (sqrt(mad(_10959, _10948, mad(_10937, _10937, mad(_10903, _10903, _10900 ? 0.0f : _10904)))) < _10831)))) ? 1065353216u : 0u);
                            precise float _10979 = _10538 * _10978;
                            float _10983 = ((_10538 == 0.0f) || (_10978 == 0.0f)) ? 0.0f : _10979;
                            float _10993 = asfloat((_10496 && (_10500 && ((0u != _10558) && (sqrt(mad(_10961, _10953, mad(_10941, _10941, mad(_10911, _10911, _10913 ? 0.0f : _10916)))) < _10831)))) ? 1065353216u : 0u);
                            precise float _10994 = _10529 * _10993;
                            float _10998 = ((_10529 == 0.0f) || (_10993 == 0.0f)) ? 0.0f : _10994;
                            float _11003 = asfloat((_10496 && (_10500 && ((0u != _10563) && (sqrt(mad(_10963, _10955, mad(_10944, _10944, mad(_10925, _10925, _10922 ? 0.0f : _10926)))) < _10831)))) ? 1065353216u : 0u);
                            precise float _11005 = _10534 * _11003;
                            float _11009 = ((_10534 == 0.0f) || (_11003 == 0.0f)) ? 0.0f : _11005;
                            float _11010 = asfloat((_10496 && (_10500 && ((0u != _10556) && (sqrt(mad(_10965, _10957, mad(_10950, _10950, mad(_10930, _10930, _10932 ? 0.0f : _10935)))) < _10831)))) ? 1065353216u : 0u);
                            precise float _11012 = _10541 * _11010;
                            float _11016 = ((_10541 == 0.0f) || (_11010 == 0.0f)) ? 0.0f : _11012;
                            uint _11017 = asuint(_11016);
                            precise float _11018 = mad(_10534, _11003, _10983) + mad(_10541, _11010, _10998);
                            uint _24865;
                            uint _24866;
                            uint _24867;
                            uint _24868;
                            if (9.9999997473787516355514526367188e-05f < _11018)
                            {
                                precise float _11020 = 1.0f / _11018;
                                precise float _11021 = _11020 * _10983;
                                bool _11022 = _11020 == 0.0f;
                                float _11025 = (_11022 || (_10983 == 0.0f)) ? 0.0f : _11021;
                                precise float _11026 = _11020 * _11009;
                                float _11029 = (_11022 || (_11009 == 0.0f)) ? 0.0f : _11026;
                                precise float _11030 = _11020 * _10998;
                                float _11033 = (_11022 || (_10998 == 0.0f)) ? 0.0f : _11030;
                                precise float _11034 = _10571 * _11025;
                                bool _11036 = _11025 == 0.0f;
                                precise float _11039 = _10575 * _11025;
                                precise float _11045 = _11020 * _11016;
                                float _11048 = (_11022 || (_11016 == 0.0f)) ? 0.0f : _11045;
                                _24865 = asuint(mad(float(_10556 & 255u), _11048, mad(float(_10558 & 255u), _11033, mad(float(_10563 & 255u), _11029, ((_10571 == 0.0f) || _11036) ? 0.0f : _11034))));
                                _24866 = _11017;
                                _24867 = 0u;
                                _24868 = asuint(mad((_10566 == 0.0f) ? 0.0f : _10578, _11048, mad((_10569 == 0.0f) ? 0.0f : _10588, _11033, mad((_10554 == 0.0f) ? 0.0f : _10585, _11029, ((_10575 == 0.0f) || _11036) ? 0.0f : _11039))));
                            }
                            else
                            {
                                _24865 = 1065353216u;
                                _24866 = _11017;
                                _24867 = 4294967295u;
                                _24868 = _8235;
                            }
                            _11055 = _24865;
                            _11056 = _24866;
                            _11057 = _24867;
                            _11058 = _24868;
                        }
                        bool _11059 = 4294967295u == _11057;
                        precise float _11062 = 1.0f / abs(_10316);
                        precise float _11065 = (-0.0f) - _1142;
                        _11079 = (0u != (_11059 ? ((_11059 && (abs(asfloat(_11059 ? asuint(mad(_11065, asfloat(_11059 ? asuint(_11062) : _11056), 1.0f)) : _11056)) >= asfloat(_8522))) ? uint(_11059) : 0u) : 0u)) ? 4294967295u : 0u;
                        _11080 = _11055;
                        _11081 = asuint(_10571);
                        _11082 = _11058;
                    }
                    uint _11172;
                    uint _11173;
                    if (4294967295u == _11079)
                    {
                        precise float _11086 = 1.0f / abs(asfloat(_8494));
                        float _11087 = asfloat(_8498);
                        precise float _11088 = 0.25f * _11087;
                        bool _11089 = _11087 == 0.0f;
                        precise float _11091 = 1.0f / _1142;
                        float _11092 = asfloat(_8235);
                        precise float _11096 = 1.0f / abs(asfloat(_8495));
                        precise float _11098 = (-0.0f) - abs(_10316);
                        float _11100 = asfloat(_8459);
                        precise float _11104 = 1.0f / abs(asfloat(_8472));
                        bool _11107 = 0.02500000037252902984619140625f > abs(mad(_11098, _11086, 1.0f));
                        float _11108 = asfloat(_8468);
                        bool _11113 = 0.02500000037252902984619140625f > abs(mad(_11098, _11091, 1.0f));
                        bool _11116 = 0.02500000037252902984619140625f > abs(mad(_11098, _11096, 1.0f));
                        bool _11120 = 0.02500000037252902984619140625f > abs(mad(_11098, _11104, 1.0f));
                        uint _24863;
                        uint _24864;
                        if (_11107 ? false : (_11113 ? false : (_11116 ? false : (!_11120))))
                        {
                            _24863 = 0u;
                            _24864 = asuint(mad(0.25f, _11108, mad(0.25f, _11100, mad(0.25f, _11092, _11089 ? 0.0f : _11088))));
                        }
                        else
                        {
                            float _11127 = asfloat(_11113 ? 1065353216u : 0u);
                            float _11128 = asfloat(_11107 ? 1065353216u : 0u);
                            precise float _11129 = _11127 + _11128;
                            float _11130 = asfloat(_11120 ? 1065353216u : 0u);
                            float _11131 = asfloat(_11116 ? 1065353216u : 0u);
                            precise float _11132 = _11130 + _11131;
                            precise float _11133 = _11129 + _11132;
                            precise float _11134 = 1.0f / _11133;
                            precise float _11135 = _11134 * _11128;
                            bool _11136 = _11134 == 0.0f;
                            float _11139 = (_11136 || (_11128 == 0.0f)) ? 0.0f : _11135;
                            precise float _11140 = _11134 * _11127;
                            float _11143 = (_11136 || (_11127 == 0.0f)) ? 0.0f : _11140;
                            precise float _11144 = _11134 * _11130;
                            float _11147 = (_11136 || (_11130 == 0.0f)) ? 0.0f : _11144;
                            precise float _11148 = _11087 * _11139;
                            bool _11149 = _11139 == 0.0f;
                            float _11152 = asfloat(_8509);
                            precise float _11153 = _11152 * _11139;
                            precise float _11157 = _11134 * _11131;
                            float _11160 = (_11136 || (_11131 == 0.0f)) ? 0.0f : _11157;
                            _24863 = asuint(mad(asfloat(_8504), _11147, mad(asfloat(_8505), _11160, mad(asfloat(_8500), _11143, ((_11152 == 0.0f) || _11149) ? 0.0f : _11153))));
                            _24864 = asuint(mad(_11108, _11147, mad(_11100, _11160, mad(_11092, _11143, (_11089 || _11149) ? 0.0f : _11148))));
                        }
                        _11172 = _24863;
                        _11173 = _24864;
                    }
                    else
                    {
                        _11172 = _11080;
                        _11173 = _11082;
                    }
                    uint _11176 = (0.000244140625f <= asfloat(_11173)) ? _11173 : 0u;
                    float _11182 = asfloat(_11176);
                    uint _11197;
                    uint _11198;
                    uint _11199;
                    if (countbits(WaveActiveBallot(!(asfloat(WaveReadLaneAt(_11176, firstbitlow(WaveActiveBallot(true).x))) == _11182)).x) != 0u)
                    {
                        _11197 = 0u;
                        _11198 = 0u;
                        _11199 = 0u;
                    }
                    else
                    {
                        _11197 = _10266;
                        _11198 = uint((0u != _10252) && (0.0f == _11182));
                        _11199 = uint((0u != _10253) && (1.0f == _11182));
                    }
                    precise float _11202 = 0.5f + asfloat(_11172);
                    uint _11211 = uint(_11202);
                    heap_RWTexture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((_9216 >> 2u) * 4 + 0))), NULL_SLOT))[uint2(_550, _549)] = asfloat((((15u < _11211) ? 15u : _11211) << 8u) | uint(mad(255.0f, sqrt(_11182), 0.5f))).xxxx;
                    uint _11243 = asuint(heap_Texture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((_290 >> 2u) * 4 + 0))), NULL_SLOT)).Load(int3(uint2(_563, _553), 0u)).y);
                    precise float _11244 = _9351 - heap_Texture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((_276 >> 2u) * 4 + 0))), NULL_SLOT)).Load(int3(uint2(_563, _553), 0u)).x;
                    uint _11247 = 7u & _11243;
                    precise float _11248 = 1.0f / _11244;
                    precise float _11253 = _9327 * _11248;
                    float _11256 = (_9362 || (_11248 == 0.0f)) ? 0.0f : _11253;
                    precise float _11259 = (-0.0f) - _11256;
                    float _11260 = ((1u == (3u & _11243)) || ((2u == _11247) || (1u == (1u & (_11243 >> 6u))))) ? _11259 : _11256;
                    uint _11288;
                    uint _11289;
                    uint _11290;
                    if (_8450)
                    {
                        precise float _11262 = 1.0f / abs(_11260);
                        precise float _11263 = (-0.0f) - _1142;
                        float _11264 = mad(_11263, _11262, 1.0f);
                        bool _11267 = 0.0199999995529651641845703125f > abs(_11264);
                        _11288 = 0u;
                        _11289 = _11267 ? ((_11267 && ((_11267 ? ((_11267 ? ((_11267 && (0.0f > _11260)) ? 4294967295u : 0u) : 4294967295u) + uint(_11267 && (0.0f < _11260))) : 4294967295u) != (_11267 ? ((_11267 ? (_568 ? 4294967295u : 0u) : asuint(_11264)) + uint(_11267 && (0.0f < _561))) : _562))) ? 4294967295u : 0u) : 4294967295u;
                        _11290 = _8235;
                    }
                    else
                    {
                        _11288 = _562;
                        _11289 = _11247;
                        _11290 = _11081;
                    }
                    uint _12023;
                    uint _12024;
                    uint _12025;
                    if (_8450)
                    {
                        _12023 = _11288;
                        _12024 = _11289;
                        _12025 = _11290;
                    }
                    else
                    {
                        uint _11307 = asuint(asfloat(table_lists.Load<uint>((_139 >> 2u) * 4 + 0)));
                        uint _11308 = min(_11307, NULL_SLOT);
                        uint _11317 = asuint(asfloat(view_shifts.Load<uint>((min((min(_11307, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                        uint _11318 = 68u + _11317;
                        float _11325 = asfloat(heap_ByteAddressBuffer(_11308).Load<uint>((min(((_11318 < _11317) ? 68u : _11318), 2147483584u) >> 2u) * 4 + 0));
                        uint _11326 = 72u + _11317;
                        float _11333 = asfloat(heap_ByteAddressBuffer(_11308).Load<uint>((min(((_11326 < _11317) ? 72u : _11326), 2147483584u) >> 2u) * 4 + 0));
                        uint _11334 = 76u + _11317;
                        float _11341 = asfloat(heap_ByteAddressBuffer(_11308).Load<uint>((min(((_11334 < _11317) ? 76u : _11334), 2147483584u) >> 2u) * 4 + 0));
                        uint _11342 = 80u + _11317;
                        float _11349 = asfloat(heap_ByteAddressBuffer(_11308).Load<uint>((min(((_11342 < _11317) ? 80u : _11342), 2147483584u) >> 2u) * 4 + 0));
                        uint _11357 = asuint(asfloat(table_lists.Load<uint>((min(((_104 >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                        uint _11358 = min(_11357, NULL_SLOT);
                        uint _11367 = asuint(asfloat(view_shifts.Load<uint>((min((min(_11357, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                        precise float _11382 = 0.5f + float(_563);
                        precise float _11383 = 0.5f + float(_553);
                        float4 _11384 = heap_Texture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((min((((_104 + 256u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0))), NULL_SLOT)).Load(int3(uint2(_563, _553), 0u));
                        uint _11388 = 272u + _11367;
                        uint _11396 = 276u + _11367;
                        uint _11404 = 280u + _11367;
                        precise float _11412 = _11384.x + _11382;
                        precise float _11413 = _11384.y + _11383;
                        precise float _11414 = 1.0f / _11333;
                        precise float _11415 = _11341 * _11412;
                        bool _11416 = _11341 == 0.0f;
                        float _11419 = (_11416 || (_11412 == 0.0f)) ? 0.0f : _11415;
                        precise float _11420 = _11349 * _11413;
                        bool _11421 = _11349 == 0.0f;
                        float _11424 = (_11421 || (_11413 == 0.0f)) ? 0.0f : _11420;
                        precise float _11425 = 1.0f / _11325;
                        float _11426 = mad(_11325, _11419, -0.5f);
                        float _11427 = mad(_11333, _11424, -0.5f);
                        float _11428 = mad(_11419, 2.0f, -1.0f);
                        float _11433 = frac(_11426);
                        float _11435 = (_11433 >= 1.0f) ? 0.999999940395355224609375f : _11433;
                        float _11436 = frac(_11427);
                        float _11438 = (_11436 >= 1.0f) ? 0.999999940395355224609375f : _11436;
                        bool _11440 = abs(_11428) < 1.0f;
                        precise float _11441 = 1.0f + floor(_11426);
                        precise float _11442 = 1.0f + floor(_11427);
                        precise float _11443 = 1.0f - _11435;
                        precise float _11444 = _11441 * _11425;
                        bool _11445 = _11441 == 0.0f;
                        precise float _11449 = _11442 * _11414;
                        bool _11450 = _11442 == 0.0f;
                        bool _11451 = _11414 == 0.0f;
                        precise float _11454 = _11443 * _11438;
                        bool _11455 = _11443 == 0.0f;
                        bool _11456 = _11438 == 0.0f;
                        float _11458 = (_11455 || _11456) ? 0.0f : _11454;
                        float4 _11462 = heap_Texture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((min((((_104 + 160u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0))), NULL_SLOT)).GatherRed(_61, float2((_11445 || (_11425 == 0.0f)) ? 0.0f : _11444, (_11450 || _11451) ? 0.0f : _11449));
                        uint _11464 = asuint(_11462.x);
                        uint _11466 = asuint(_11462.y);
                        uint _11468 = asuint(_11462.z);
                        uint _11470 = asuint(_11462.w);
                        precise float _11471 = 1.0f - _11438;
                        precise float _11472 = _11438 * _11435;
                        bool _11473 = _11435 == 0.0f;
                        float _11475 = (_11456 || _11473) ? 0.0f : _11472;
                        bool _11477 = abs(mad(_11424, 2.0f, -1.0f)) < 1.0f;
                        precise float _11478 = _11471 * _11435;
                        bool _11479 = _11471 == 0.0f;
                        float _11481 = (_11479 || _11473) ? 0.0f : _11478;
                        precise float _11482 = _11471 * _11443;
                        float _11484 = (_11479 || _11455) ? 0.0f : _11482;
                        float _11487 = float(_11470 & 255u);
                        float _11489 = float(_11468 & 255u);
                        float _11491 = float(_11464 & 255u);
                        float _11493 = float(_11466 & 255u);
                        uint _11495 = (_11468 >> 8u) & 15u;
                        precise float _11496 = 0.0039215688593685626983642578125f * _11487;
                        float _11498 = (_11487 == 0.0f) ? 0.0f : _11496;
                        uint _11500 = (_11464 >> 8u) & 15u;
                        uint _11502 = (_11466 >> 8u) & 15u;
                        precise float _11503 = 0.0039215688593685626983642578125f * _11489;
                        float _11505 = (_11489 == 0.0f) ? 0.0f : _11503;
                        uint _11507 = (_11470 >> 8u) & 15u;
                        precise float _11508 = 0.0039215688593685626983642578125f * _11491;
                        float _11510 = (_11491 == 0.0f) ? 0.0f : _11508;
                        precise float _11511 = 0.0039215688593685626983642578125f * _11493;
                        float _11513 = (_11493 == 0.0f) ? 0.0f : _11511;
                        float _11515 = float(_11495 & 255u);
                        precise float _11516 = _11505 * _11505;
                        float _11518 = (_11505 == 0.0f) ? 0.0f : _11516;
                        precise float _11521 = _11510 * _11510;
                        precise float _11528 = _11498 * _11498;
                        precise float _11531 = _11513 * _11513;
                        uint _11999;
                        uint _12000;
                        uint _12001;
                        uint _12002;
                        if (_11440 ? (!_11477) : true)
                        {
                            _11999 = 1065353216u;
                            _12000 = asuint(_11484);
                            _12001 = 4294967295u;
                            _12002 = _8235;
                        }
                        else
                        {
                            precise float _11548 = _11341 * _11441;
                            precise float _11551 = _11349 * _11442;
                            precise float _11554 = _9319 + _9319;
                            precise float _11556 = _11383 + _11383;
                            precise float _11557 = 1.0f - mad(_11349, _11413, _11424);
                            float _11558 = abs(_11260);
                            precise float _11559 = _11558 * _11554;
                            float _11563 = ((_11558 == 0.0f) || (_11554 == 0.0f)) ? 0.0f : _11559;
                            uint _11572 = asuint(asfloat(table_lists.Load<uint>((_169 >> 2u) * 4 + 0)));
                            bool _11574 = (_11572 >> 31u) != 0u;
                            uint _11577 = _11574 ? (_11572 << 4u) : 0u;
                            uint _11578 = min((_11574 ? HEAP_VIEW_SLOT : _11572), NULL_SLOT);
                            uint _11581 = min(_11577, 2147483584u) >> 2u;
                            float3 _11591 = asfloat(uint3(heap_ByteAddressBuffer(_11578).Load<uint>(_11581 * 4 + 0), heap_ByteAddressBuffer(_11578).Load<uint>((_11581 + 1u) * 4 + 0), heap_ByteAddressBuffer(_11578).Load<uint>((_11581 + 2u) * 4 + 0)));
                            uint _11597 = min((_11577 + 16u), 2147483584u) >> 2u;
                            float3 _11607 = asfloat(uint3(heap_ByteAddressBuffer(_11578).Load<uint>(_11597 * 4 + 0), heap_ByteAddressBuffer(_11578).Load<uint>((_11597 + 1u) * 4 + 0), heap_ByteAddressBuffer(_11578).Load<uint>((_11597 + 2u) * 4 + 0)));
                            uint _11613 = min((_11577 + 32u), 2147483584u) >> 2u;
                            float3 _11623 = asfloat(uint3(heap_ByteAddressBuffer(_11578).Load<uint>(_11613 * 4 + 0), heap_ByteAddressBuffer(_11578).Load<uint>((_11613 + 1u) * 4 + 0), heap_ByteAddressBuffer(_11578).Load<uint>((_11613 + 2u) * 4 + 0)));
                            uint _11629 = min((_11577 + 48u), 2147483584u) >> 2u;
                            float3 _11639 = asfloat(uint3(heap_ByteAddressBuffer(_11578).Load<uint>(_11629 * 4 + 0), heap_ByteAddressBuffer(_11578).Load<uint>((_11629 + 1u) * 4 + 0), heap_ByteAddressBuffer(_11578).Load<uint>((_11629 + 2u) * 4 + 0)));
                            float _11640 = _11639.x;
                            float _11641 = _11639.y;
                            float _11642 = _11639.z;
                            uint _11647 = asuint(asfloat(table_lists.Load<uint>((_139 >> 2u) * 4 + 0)));
                            uint _11648 = min(_11647, NULL_SLOT);
                            uint _11657 = asuint(asfloat(view_shifts.Load<uint>((min((min(_11647, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                            uint _11658 = 16u + _11657;
                            uint _11666 = 20u + _11657;
                            uint _11674 = 24u + _11657;
                            uint _11682 = 28u + _11657;
                            uint _11690 = 32u + _11657;
                            uint _11698 = 36u + _11657;
                            uint _11706 = 40u + _11657;
                            uint _11714 = 44u + _11657;
                            uint _11722 = 48u + _11657;
                            precise float _11730 = _11382 + _11382;
                            precise float _11731 = (-0.0f) - _11556;
                            float _11732 = mad(_11731, _11349, 1.0f);
                            float4 _11737 = heap_Texture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((min((((_104 + 224u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0))), NULL_SLOT)).GatherRed(_61, float2((_11416 || _11445) ? 0.0f : _11548, (_11421 || _11450) ? 0.0f : _11551));
                            precise float _11742 = _11563 * _11414;
                            float _11745 = ((_11563 == 0.0f) || _11451) ? 0.0f : _11742;
                            float _11746 = mad(_11730, _11341, -1.0f);
                            precise float _11757 = ((((1065353216u | _8524) & 2147483647u) == 0u) ? asfloat(1065353216u & _8524) : max(1.0f, asfloat(_8524))) * asfloat((_11440 && (_11477 && (0.0f > _11260))) ? 1077936128u : 1099956224u);
                            float _11763 = mad(_11607.x, _11428, mad(_11607.y, _11557, _11607.z));
                            float _11765 = mad(_11591.x, _11428, mad(_11591.y, _11557, _11591.z));
                            float _11766 = mad(asfloat(heap_ByteAddressBuffer(_11648).Load<uint>((min(((_11682 < _11657) ? 28u : _11682), 2147483584u) >> 2u) * 4 + 0)), _11746, mad(_11732, asfloat(heap_ByteAddressBuffer(_11648).Load<uint>((min(((_11690 < _11657) ? 32u : _11690), 2147483584u) >> 2u) * 4 + 0)), asfloat(heap_ByteAddressBuffer(_11648).Load<uint>((min(((_11698 < _11657) ? 36u : _11698), 2147483584u) >> 2u) * 4 + 0))));
                            float _11767 = mad(_11623.x, _11428, mad(_11623.y, _11557, _11623.z));
                            float _11768 = mad(asfloat(heap_ByteAddressBuffer(_11648).Load<uint>((min(((_11658 < _11657) ? 16u : _11658), 2147483584u) >> 2u) * 4 + 0)), _11746, mad(_11732, asfloat(heap_ByteAddressBuffer(_11648).Load<uint>((min(((_11666 < _11657) ? 20u : _11666), 2147483584u) >> 2u) * 4 + 0)), asfloat(heap_ByteAddressBuffer(_11648).Load<uint>((min(((_11674 < _11657) ? 24u : _11674), 2147483584u) >> 2u) * 4 + 0))));
                            float _11769 = mad(asfloat(heap_ByteAddressBuffer(_11648).Load<uint>((min(((_11706 < _11657) ? 40u : _11706), 2147483584u) >> 2u) * 4 + 0)), _11746, mad(_11732, asfloat(heap_ByteAddressBuffer(_11648).Load<uint>((min(((_11714 < _11657) ? 44u : _11714), 2147483584u) >> 2u) * 4 + 0)), asfloat(heap_ByteAddressBuffer(_11648).Load<uint>((min(((_11722 < _11657) ? 48u : _11722), 2147483584u) >> 2u) * 4 + 0))));
                            precise float _11770 = _11757 * _11745;
                            float _11774 = ((_11757 == 0.0f) || (_11745 == 0.0f)) ? 0.0f : _11770;
                            float _11775 = abs(_11737.z);
                            precise float _11776 = _11763 * _11775;
                            bool _11777 = _11763 == 0.0f;
                            bool _11778 = _11775 == 0.0f;
                            float _11781 = abs(_11737.y);
                            precise float _11782 = _11763 * _11781;
                            bool _11783 = _11781 == 0.0f;
                            float _11786 = abs(_11737.w);
                            precise float _11787 = _11763 * _11786;
                            bool _11788 = _11786 == 0.0f;
                            precise float _11791 = _11765 * _11786;
                            bool _11792 = _11765 == 0.0f;
                            precise float _11795 = _11767 * _11786;
                            bool _11796 = _11767 == 0.0f;
                            precise float _11799 = _11765 * _11775;
                            precise float _11802 = (-0.0f) - ((_11777 || _11778) ? 0.0f : _11776);
                            float _11804 = abs(_11737.x);
                            precise float _11805 = _11763 * _11804;
                            bool _11806 = _11804 == 0.0f;
                            precise float _11809 = _11765 * _11781;
                            precise float _11812 = (-0.0f) - ((_11777 || _11783) ? 0.0f : _11782);
                            precise float _11814 = (-0.0f) - ((_11777 || _11788) ? 0.0f : _11787);
                            precise float _11816 = _11767 * _11775;
                            precise float _11819 = _11767 * _11781;
                            precise float _11822 = (-0.0f) - ((_11777 || _11806) ? 0.0f : _11805);
                            precise float _11824 = (-0.0f) - ((_11792 || _11778) ? 0.0f : _11799);
                            precise float _11826 = _11641 + mad(_11766, _11558, _11802);
                            precise float _11827 = (-0.0f) - ((_11792 || _11783) ? 0.0f : _11809);
                            precise float _11829 = _11765 * _11804;
                            precise float _11832 = _11641 + mad(_11766, _11558, _11812);
                            precise float _11833 = (-0.0f) - ((_11792 || _11788) ? 0.0f : _11791);
                            precise float _11835 = _11641 + mad(_11766, _11558, _11814);
                            precise float _11836 = (-0.0f) - ((_11796 || _11778) ? 0.0f : _11816);
                            precise float _11838 = (-0.0f) - ((_11796 || _11783) ? 0.0f : _11819);
                            precise float _11840 = (-0.0f) - asfloat(heap_ByteAddressBuffer(_11358).Load<uint>((min(((_11396 < _11367) ? 276u : _11396), 2147483584u) >> 2u) * 4 + 0));
                            precise float _11841 = _11840 * _11826;
                            bool _11842 = _11840 == 0.0f;
                            bool _11843 = _11826 == 0.0f;
                            precise float _11846 = _11640 + mad(_11768, _11558, _11824);
                            precise float _11847 = _11826 * _11826;
                            precise float _11849 = _11767 * _11804;
                            precise float _11852 = (-0.0f) - ((_11792 || _11806) ? 0.0f : _11829);
                            precise float _11854 = _11640 + mad(_11768, _11558, _11827);
                            precise float _11855 = _11840 * _11832;
                            bool _11856 = _11832 == 0.0f;
                            precise float _11859 = _11832 * _11832;
                            precise float _11861 = _11641 + mad(_11766, _11558, _11822);
                            precise float _11862 = (-0.0f) - ((_11796 || _11788) ? 0.0f : _11795);
                            precise float _11864 = _11840 * _11835;
                            bool _11865 = _11835 == 0.0f;
                            precise float _11868 = _11640 + mad(_11768, _11558, _11833);
                            precise float _11869 = _11835 * _11835;
                            precise float _11871 = (-0.0f) - ((_11796 || _11806) ? 0.0f : _11849);
                            precise float _11873 = _11640 + mad(_11768, _11558, _11852);
                            precise float _11874 = _11840 * _11861;
                            bool _11875 = _11861 == 0.0f;
                            precise float _11878 = _11642 + mad(_11769, _11558, _11836);
                            precise float _11879 = (-0.0f) - asfloat(heap_ByteAddressBuffer(_11358).Load<uint>((min(((_11388 < _11367) ? 272u : _11388), 2147483584u) >> 2u) * 4 + 0));
                            precise float _11882 = _11861 * _11861;
                            precise float _11884 = _11642 + mad(_11769, _11558, _11838);
                            precise float _11887 = _11642 + mad(_11769, _11558, _11862);
                            precise float _11890 = (-0.0f) - asfloat(heap_ByteAddressBuffer(_11358).Load<uint>((min(((_11404 < _11367) ? 280u : _11404), 2147483584u) >> 2u) * 4 + 0));
                            float _11891 = mad(_11890, _11878, mad(_11879, _11846, (_11842 || _11843) ? 0.0f : _11841));
                            precise float _11893 = _11642 + mad(_11769, _11558, _11871);
                            float _11896 = mad(_11890, _11884, mad(_11879, _11854, (_11842 || _11856) ? 0.0f : _11855));
                            float _11898 = mad(_11890, _11887, mad(_11879, _11868, (_11842 || _11865) ? 0.0f : _11864));
                            float _11900 = mad(_11890, _11893, mad(_11879, _11873, (_11842 || _11875) ? 0.0f : _11874));
                            precise float _11902 = (-0.0f) - _11891;
                            precise float _11904 = (-0.0f) - _11896;
                            precise float _11906 = (-0.0f) - _11898;
                            precise float _11908 = (-0.0f) - _11900;
                            float _11930 = asfloat((_11440 && (_11477 && ((0u != _11495) && (sqrt(mad(_11902, _11891, mad(_11878, _11878, mad(_11846, _11846, _11843 ? 0.0f : _11847)))) < _11774)))) ? 1065353216u : 0u);
                            precise float _11931 = _11481 * _11930;
                            float _11935 = ((_11481 == 0.0f) || (_11930 == 0.0f)) ? 0.0f : _11931;
                            float _11936 = asfloat((_11440 && (_11477 && ((0u != _11502) && (sqrt(mad(_11904, _11896, mad(_11884, _11884, mad(_11854, _11854, _11856 ? 0.0f : _11859)))) < _11774)))) ? 1065353216u : 0u);
                            precise float _11937 = _11475 * _11936;
                            float _11941 = ((_11475 == 0.0f) || (_11936 == 0.0f)) ? 0.0f : _11937;
                            float _11946 = asfloat((_11440 && (_11477 && ((0u != _11507) && (sqrt(mad(_11906, _11898, mad(_11887, _11887, mad(_11868, _11868, _11865 ? 0.0f : _11869)))) < _11774)))) ? 1065353216u : 0u);
                            precise float _11947 = _11484 * _11946;
                            float _11951 = ((_11484 == 0.0f) || (_11946 == 0.0f)) ? 0.0f : _11947;
                            float _11953 = asfloat((_11440 && (_11477 && ((0u != _11500) && (sqrt(mad(_11908, _11900, mad(_11893, _11893, mad(_11873, _11873, _11875 ? 0.0f : _11882)))) < _11774)))) ? 1065353216u : 0u);
                            precise float _11955 = _11458 * _11953;
                            float _11959 = ((_11458 == 0.0f) || (_11953 == 0.0f)) ? 0.0f : _11955;
                            precise float _11961 = mad(_11484, _11946, _11935) + mad(_11458, _11953, _11941);
                            uint _24859;
                            uint _24860;
                            uint _24861;
                            uint _24862;
                            if (9.9999997473787516355514526367188e-05f < _11961)
                            {
                                precise float _11963 = 1.0f / _11961;
                                precise float _11964 = _11963 * _11935;
                                bool _11965 = _11963 == 0.0f;
                                float _11968 = (_11965 || (_11935 == 0.0f)) ? 0.0f : _11964;
                                precise float _11969 = _11963 * _11951;
                                float _11972 = (_11965 || (_11951 == 0.0f)) ? 0.0f : _11969;
                                precise float _11973 = _11963 * _11959;
                                float _11976 = (_11965 || (_11959 == 0.0f)) ? 0.0f : _11973;
                                precise float _11978 = _11518 * _11968;
                                bool _11980 = _11968 == 0.0f;
                                precise float _11983 = _11515 * _11968;
                                precise float _11987 = _11963 * _11941;
                                float _11990 = (_11965 || (_11941 == 0.0f)) ? 0.0f : _11987;
                                _24859 = asuint(mad(float(_11500 & 255u), _11976, mad(float(_11502 & 255u), _11990, mad(float(_11507 & 255u), _11972, ((_11515 == 0.0f) || _11980) ? 0.0f : _11983))));
                                _24860 = asuint(_11976);
                                _24861 = 0u;
                                _24862 = asuint(mad((_11510 == 0.0f) ? 0.0f : _11521, _11976, mad((_11513 == 0.0f) ? 0.0f : _11531, _11990, mad((_11498 == 0.0f) ? 0.0f : _11528, _11972, ((_11518 == 0.0f) || _11980) ? 0.0f : _11978))));
                            }
                            else
                            {
                                _24859 = 1065353216u;
                                _24860 = asuint(_11959);
                                _24861 = 4294967295u;
                                _24862 = _8235;
                            }
                            _11999 = _24859;
                            _12000 = _24860;
                            _12001 = _24861;
                            _12002 = _24862;
                        }
                        bool _12003 = 4294967295u == _12001;
                        precise float _12006 = 1.0f / abs(_11260);
                        precise float _12009 = (-0.0f) - _1142;
                        _12023 = _11999;
                        _12024 = (0u != (_12003 ? ((_12003 && (abs(asfloat(_12003 ? asuint(mad(_12009, asfloat(_12003 ? asuint(_12006) : _12000), 1.0f)) : _12000)) >= asfloat(_8522))) ? uint(_12003) : 0u) : 0u)) ? 4294967295u : 0u;
                        _12025 = _12002;
                    }
                    uint _12115;
                    uint _12116;
                    if (4294967295u == _12024)
                    {
                        precise float _12029 = 1.0f / abs(asfloat(_8494));
                        float _12030 = asfloat(_8498);
                        precise float _12031 = 0.25f * _12030;
                        bool _12032 = _12030 == 0.0f;
                        precise float _12034 = 1.0f / _1142;
                        float _12035 = asfloat(_8235);
                        precise float _12039 = 1.0f / abs(asfloat(_8495));
                        precise float _12041 = (-0.0f) - abs(_11260);
                        float _12043 = asfloat(_8459);
                        precise float _12047 = 1.0f / abs(asfloat(_8472));
                        bool _12050 = 0.02500000037252902984619140625f > abs(mad(_12041, _12029, 1.0f));
                        float _12051 = asfloat(_8468);
                        bool _12056 = 0.02500000037252902984619140625f > abs(mad(_12041, _12034, 1.0f));
                        bool _12059 = 0.02500000037252902984619140625f > abs(mad(_12041, _12039, 1.0f));
                        bool _12063 = 0.02500000037252902984619140625f > abs(mad(_12041, _12047, 1.0f));
                        uint _24857;
                        uint _24858;
                        if (_12050 ? false : (_12056 ? false : (_12059 ? false : (!_12063))))
                        {
                            _24857 = 0u;
                            _24858 = asuint(mad(0.25f, _12051, mad(0.25f, _12043, mad(0.25f, _12035, _12032 ? 0.0f : _12031))));
                        }
                        else
                        {
                            float _12070 = asfloat(_12056 ? 1065353216u : 0u);
                            float _12071 = asfloat(_12050 ? 1065353216u : 0u);
                            precise float _12072 = _12070 + _12071;
                            float _12073 = asfloat(_12063 ? 1065353216u : 0u);
                            float _12074 = asfloat(_12059 ? 1065353216u : 0u);
                            precise float _12075 = _12073 + _12074;
                            precise float _12076 = _12072 + _12075;
                            precise float _12077 = 1.0f / _12076;
                            precise float _12078 = _12077 * _12071;
                            bool _12079 = _12077 == 0.0f;
                            float _12082 = (_12079 || (_12071 == 0.0f)) ? 0.0f : _12078;
                            precise float _12083 = _12077 * _12070;
                            float _12086 = (_12079 || (_12070 == 0.0f)) ? 0.0f : _12083;
                            precise float _12087 = _12077 * _12074;
                            float _12090 = (_12079 || (_12074 == 0.0f)) ? 0.0f : _12087;
                            precise float _12091 = _12077 * _12073;
                            float _12094 = (_12079 || (_12073 == 0.0f)) ? 0.0f : _12091;
                            precise float _12095 = _12030 * _12082;
                            bool _12096 = _12082 == 0.0f;
                            float _12099 = asfloat(_8509);
                            precise float _12100 = _12099 * _12082;
                            _24857 = asuint(mad(asfloat(_8504), _12094, mad(asfloat(_8505), _12090, mad(asfloat(_8500), _12086, ((_12099 == 0.0f) || _12096) ? 0.0f : _12100))));
                            _24858 = asuint(mad(_12051, _12094, mad(_12043, _12090, mad(_12035, _12086, (_12032 || _12096) ? 0.0f : _12095))));
                        }
                        _12115 = _24857;
                        _12116 = _24858;
                    }
                    else
                    {
                        _12115 = _12023;
                        _12116 = _12025;
                    }
                    uint _12119 = (0.000244140625f <= asfloat(_12116)) ? _12116 : 0u;
                    float _12125 = asfloat(_12119);
                    uint _12140;
                    uint _12141;
                    uint _12142;
                    if (countbits(WaveActiveBallot(!(asfloat(WaveReadLaneAt(_12119, firstbitlow(WaveActiveBallot(true).x))) == _12125)).x) != 0u)
                    {
                        _12140 = 0u;
                        _12141 = 0u;
                        _12142 = 0u;
                    }
                    else
                    {
                        _12140 = _11197;
                        _12141 = ((0u != _11198) && (0.0f == _12125)) ? 128u : 0u;
                        _12142 = ((0u != _11199) && (1.0f == _12125)) ? 32u : 0u;
                    }
                    precise float _12145 = 0.5f + asfloat(_12115);
                    uint _12154 = uint(_12145);
                    heap_RWTexture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((_9216 >> 2u) * 4 + 0))), NULL_SLOT))[uint2(_563, _553)] = asfloat((((15u < _12154) ? 15u : _12154) << 8u) | uint(mad(255.0f, sqrt(_12125), 0.5f))).xxxx;
                    uint _12181;
                    if (_8450)
                    {
                        _12181 = 0u;
                    }
                    else
                    {
                        bool _12168 = !(!(0.0f <= _8265));
                        uint _24856;
                        if (countbits(WaveActiveBallot(_12168).x) != 0u)
                        {
                            _24856 = (((countbits(WaveActiveBallot(_8241 ? false : _12168).x) != 0u) ? 0u : 1u) != 0u) ? 16u : 0u;
                        }
                        else
                        {
                            _24856 = 0u;
                        }
                        _12181 = _24856;
                    }
                    bool _12203 = _12140 != 0u;
                    heap_RWTexture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((_114 >> 2u) * 4 + 0))), NULL_SLOT))[uint2(_131, _134)] = asfloat(((_12141 | (_8450 ? 2u : 0u)) | _12142) | _12181).xxxx;
                    float _12207 = asfloat(_9274);
                    precise float _12208 = 0.02083333395421504974365234375f * _12207;
                    float _12215 = asfloat(_12203 ? 0u : asuint((_12207 == 0.0f) ? 0.0f : _12208));
                    heap_RWTexture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((min((((_104 + 288u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0))), NULL_SLOT))[uint2(_131, _134)] = float4(_12215, asfloat(_12203 ? 0u : 1065353216u), _12215, _12215);
                    _25138 = true;
                }
                else
                {
                    _25138 = false;
                }
                _25130 = _25129;
                _24521 = _25138;
            }
            bool _25137;
            if (_24521)
            {
                _25137 = true;
            }
            else
            {
                _25137 = false;
            }
            _25131 = _25130;
            _24519 = _25137;
        }
        else
        {
            _25131 = false;
            _24519 = true;
        }
        bool _24517;
        if (_24519)
        {
            bool _25136;
            if (_370)
            {
                _25136 = _25131;
            }
            else
            {
                uint _12226 = asuint(asfloat(table_lists.Load<uint>((_169 >> 2u) * 4 + 0)));
                bool _12228 = (_12226 >> 31u) != 0u;
                uint _12232 = min((_12228 ? HEAP_VIEW_SLOT : _12226), NULL_SLOT);
                float _12239 = asfloat(heap_ByteAddressBuffer(_12232).Load<uint>((min(((_12228 ? (_12226 << 4u) : 0u) + 208u), 2147483584u) >> 2u) * 4 + 0));
                bool _12240 = 0.0f > _368;
                uint _12247 = ((3u & (1u + _228)) << 3u) + 44336u;
                uint _12248 = ((3u & (2u + _228)) << 3u) + 44336u;
                uint _12249 = ((3u & (4294967295u + _228)) << 3u) + 44336u;
                uint _12251 = (_12247 - 44336u) >> 2u;
                uint _12255 = _71[(_12251 > 51u) ? 51u : _12251];
                uint _12258 = ((_12247 + 4u) - 44336u) >> 2u;
                uint _12262 = _71[(_12258 > 51u) ? 51u : _12258];
                uint _12265 = (_12248 - 44336u) >> 2u;
                uint _12269 = _71[(_12265 > 51u) ? 51u : _12265];
                uint _12272 = ((_12248 + 4u) - 44336u) >> 2u;
                uint _12276 = _71[(_12272 > 51u) ? 51u : _12272];
                uint _12278 = (_12249 - 44336u) >> 2u;
                uint _12282 = _71[(_12278 > 51u) ? 51u : _12278];
                uint _12285 = ((_12249 + 4u) - 44336u) >> 2u;
                uint _12289 = _71[(_12285 > 51u) ? 51u : _12285];
                float _12291 = abs(_368);
                precise float _12292 = _12291 + _12291;
                uint _12293 = 2147483647u & _369;
                precise float _12295 = _12239 * _12292;
                bool _12297 = _12292 == 0.0f;
                float _12299 = ((_12239 == 0.0f) || _12297) ? 0.0f : _12295;
                uint _12300 = _12255 + _157;
                uint _12301 = _12262 + _158;
                uint _12302 = _12269 + _157;
                uint _12303 = _12276 + _158;
                uint _12304 = _12282 + _157;
                uint _12305 = _12289 + _158;
                uint _12658;
                if (_12240)
                {
                    float4 _12318 = heap_Texture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((min((((_104 + 256u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0))), NULL_SLOT)).Load(int3(uint2(_248, _249), 0u));
                    float _12322 = mad(_214, _12318.x, _255);
                    uint _12323 = asuint(_12322);
                    float _12324 = mad(_223, _12318.y, _256);
                    uint _12325 = asuint(_12324);
                    float _12326 = mad(_12322, 2.0f, -1.0f);
                    bool _12329 = abs(_12326) < 1.0f;
                    bool _12331 = abs(mad(_12324, 2.0f, -1.0f)) < 1.0f;
                    precise float _12332 = _12324 + _12324;
                    uint _12651;
                    if (_12329 ? (!_12331) : true)
                    {
                        _12651 = 0u;
                    }
                    else
                    {
                        uint _12342 = asuint(asfloat(table_lists.Load<uint>((min(((_104 >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                        uint _12343 = min(_12342, NULL_SLOT);
                        uint _12352 = asuint(asfloat(view_shifts.Load<uint>((min((min(_12342, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                        precise float _12365 = 1.0f - _12332;
                        float _12366 = mad(_256, -2.0f, 1.0f);
                        uint _12369 = WaveGetLaneIndex() & 4294967292u;
                        float _12378 = asfloat(QuadReadLaneAt(_12323, 0u));
                        float _12379 = asfloat(QuadReadLaneAt(_12325, 0u));
                        precise float _12384 = asfloat(QuadReadLaneAt(_12323, 1u)) - _12378;
                        precise float _12385 = asfloat(QuadReadLaneAt(_12323, 2u)) - _12378;
                        precise float _12386 = asfloat(QuadReadLaneAt(_12325, 1u)) - _12379;
                        precise float _12387 = asfloat(QuadReadLaneAt(_12325, 2u)) - _12379;
                        uint _12398 = asuint(asfloat(table_lists.Load<uint>((_169 >> 2u) * 4 + 0)));
                        bool _12400 = (_12398 >> 31u) != 0u;
                        uint _12403 = _12400 ? (_12398 << 4u) : 0u;
                        uint _12404 = min((_12400 ? HEAP_VIEW_SLOT : _12398), NULL_SLOT);
                        uint _12407 = min(_12403, 2147483584u) >> 2u;
                        float3 _12417 = asfloat(uint3(heap_ByteAddressBuffer(_12404).Load<uint>(_12407 * 4 + 0), heap_ByteAddressBuffer(_12404).Load<uint>((_12407 + 1u) * 4 + 0), heap_ByteAddressBuffer(_12404).Load<uint>((_12407 + 2u) * 4 + 0)));
                        uint _12423 = min((_12403 + 16u), 2147483584u) >> 2u;
                        float3 _12433 = asfloat(uint3(heap_ByteAddressBuffer(_12404).Load<uint>(_12423 * 4 + 0), heap_ByteAddressBuffer(_12404).Load<uint>((_12423 + 1u) * 4 + 0), heap_ByteAddressBuffer(_12404).Load<uint>((_12423 + 2u) * 4 + 0)));
                        uint _12439 = min((_12403 + 32u), 2147483584u) >> 2u;
                        float3 _12449 = asfloat(uint3(heap_ByteAddressBuffer(_12404).Load<uint>(_12439 * 4 + 0), heap_ByteAddressBuffer(_12404).Load<uint>((_12439 + 1u) * 4 + 0), heap_ByteAddressBuffer(_12404).Load<uint>((_12439 + 2u) * 4 + 0)));
                        uint _12455 = min((_12403 + 48u), 2147483584u) >> 2u;
                        float3 _12465 = asfloat(uint3(heap_ByteAddressBuffer(_12404).Load<uint>(_12455 * 4 + 0), heap_ByteAddressBuffer(_12404).Load<uint>((_12455 + 1u) * 4 + 0), heap_ByteAddressBuffer(_12404).Load<uint>((_12455 + 2u) * 4 + 0)));
                        uint _12473 = asuint(asfloat(table_lists.Load<uint>((_139 >> 2u) * 4 + 0)));
                        uint _12474 = min(_12473, NULL_SLOT);
                        uint _12483 = asuint(asfloat(view_shifts.Load<uint>((min((min(_12473, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                        uint _12484 = 16u + _12483;
                        uint _12492 = 20u + _12483;
                        uint _12500 = 24u + _12483;
                        uint _12508 = 28u + _12483;
                        uint _12516 = 32u + _12483;
                        uint _12524 = 36u + _12483;
                        uint _12532 = 40u + _12483;
                        uint _12540 = 44u + _12483;
                        uint _12548 = 48u + _12483;
                        float _12556 = mad(_255, 2.0f, -1.0f);
                        float _12562 = mad(_12433.x, _12326, mad(_12433.y, _12365, _12433.z));
                        uint _12563 = 272u + _12352;
                        uint _12571 = 276u + _12352;
                        float _12578 = asfloat(heap_ByteAddressBuffer(_12343).Load<uint>((min(((_12571 < _12352) ? 276u : _12571), 2147483584u) >> 2u) * 4 + 0));
                        uint _12579 = 280u + _12352;
                        float _12587 = mad(_12417.x, _12326, mad(_12417.y, _12365, _12417.z));
                        float _12590 = mad(_12449.x, _12326, mad(_12449.y, _12365, _12449.z));
                        float _12593 = abs(heap_Texture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((min((((_104 + 224u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0))), NULL_SLOT)).SampleGrad(_61, float2(_12322, _12324), float2(_12384, _12386), float2(_12385, _12387)).x);
                        precise float _12594 = _12562 * _12593;
                        bool _12596 = _12593 == 0.0f;
                        precise float _12599 = _12587 * _12593;
                        precise float _12603 = _12590 * _12593;
                        float _12607 = asfloat(_12293);
                        precise float _12608 = (-0.0f) - (((_12562 == 0.0f) || _12596) ? 0.0f : _12594);
                        precise float _12610 = (-0.0f) - (((_12587 == 0.0f) || _12596) ? 0.0f : _12599);
                        precise float _12612 = (-0.0f) - (((_12590 == 0.0f) || _12596) ? 0.0f : _12603);
                        precise float _12614 = _12465.y + mad(mad(asfloat(heap_ByteAddressBuffer(_12474).Load<uint>((min(((_12508 < _12483) ? 28u : _12508), 2147483584u) >> 2u) * 4 + 0)), _12556, mad(_12366, asfloat(heap_ByteAddressBuffer(_12474).Load<uint>((min(((_12516 < _12483) ? 32u : _12516), 2147483584u) >> 2u) * 4 + 0)), asfloat(heap_ByteAddressBuffer(_12474).Load<uint>((min(((_12524 < _12483) ? 36u : _12524), 2147483584u) >> 2u) * 4 + 0)))), _12607, _12608);
                        precise float _12615 = _12465.x + mad(mad(asfloat(heap_ByteAddressBuffer(_12474).Load<uint>((min(((_12484 < _12483) ? 16u : _12484), 2147483584u) >> 2u) * 4 + 0)), _12556, mad(_12366, asfloat(heap_ByteAddressBuffer(_12474).Load<uint>((min(((_12492 < _12483) ? 20u : _12492), 2147483584u) >> 2u) * 4 + 0)), asfloat(heap_ByteAddressBuffer(_12474).Load<uint>((min(((_12500 < _12483) ? 24u : _12500), 2147483584u) >> 2u) * 4 + 0)))), _12607, _12610);
                        precise float _12616 = _12465.z + mad(mad(asfloat(heap_ByteAddressBuffer(_12474).Load<uint>((min(((_12532 < _12483) ? 40u : _12532), 2147483584u) >> 2u) * 4 + 0)), _12556, mad(_12366, asfloat(heap_ByteAddressBuffer(_12474).Load<uint>((min(((_12540 < _12483) ? 44u : _12540), 2147483584u) >> 2u) * 4 + 0)), asfloat(heap_ByteAddressBuffer(_12474).Load<uint>((min(((_12548 < _12483) ? 48u : _12548), 2147483584u) >> 2u) * 4 + 0)))), _12607, _12612);
                        precise float _12617 = 1.0f / _205;
                        precise float _12618 = _12578 * _12614;
                        bool _12620 = _12614 == 0.0f;
                        precise float _12623 = _12614 * _12614;
                        precise float _12625 = (-0.0f) - asfloat(heap_ByteAddressBuffer(_12343).Load<uint>((min(((_12563 < _12352) ? 272u : _12563), 2147483584u) >> 2u) * 4 + 0));
                        precise float _12626 = (-0.0f) - (((_12578 == 0.0f) || _12620) ? 0.0f : _12618);
                        precise float _12629 = (-0.0f) - _12616;
                        float _12630 = mad(_12629, asfloat(heap_ByteAddressBuffer(_12343).Load<uint>((min(((_12579 < _12352) ? 280u : _12579), 2147483584u) >> 2u) * 4 + 0)), mad(_12615, _12625, _12626));
                        precise float _12632 = _321 * _12292;
                        float _12635 = ((_321 == 0.0f) || _12297) ? 0.0f : _12632;
                        precise float _12636 = (-0.0f) - _12630;
                        precise float _12638 = _12635 * _12617;
                        float _12642 = ((_12635 == 0.0f) || (_12617 == 0.0f)) ? 0.0f : _12638;
                        precise float _12644 = 3.0f * _12642;
                        _12651 = (_12329 && (_12331 && (sqrt(mad(_12636, _12630, mad(_12616, _12616, mad(_12615, _12615, _12620 ? 0.0f : _12623)))) > ((_12642 == 0.0f) ? 0.0f : _12644)))) ? 4294967295u : 0u;
                    }
                    _12658 = uint(countbits(WaveActiveBallot(4294967295u == _12651).x) > 16u);
                }
                else
                {
                    _12658 = 0u;
                }
                uint _12662 = min((((_164 + 1664u) >> 5u) << 2u), 2147483584u);
                uint _12674 = min((((_164 + 320u) >> 5u) << 2u), 2147483584u);
                uint _12679 = asuint(asfloat(table_lists.Load<uint>((_12674 >> 2u) * 4 + 0)));
                uint _12680 = min(_12679, NULL_SLOT);
                uint _12689 = asuint(asfloat(view_shifts.Load<uint>((min((min(_12679, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                uint _12706 = asuint(asfloat(table_lists.Load<uint>((_139 >> 2u) * 4 + 0)));
                uint _12707 = min(_12706, NULL_SLOT);
                uint _12716 = asuint(asfloat(view_shifts.Load<uint>((min((min(_12706, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                uint _12717 = 16u + _12716;
                uint _12725 = 20u + _12716;
                uint _12733 = 24u + _12716;
                uint _12741 = 28u + _12716;
                uint _12749 = 32u + _12716;
                uint _12757 = 36u + _12716;
                uint _12765 = 40u + _12716;
                float _12772 = asfloat(heap_ByteAddressBuffer(_12707).Load<uint>((min(((_12765 < _12716) ? 40u : _12765), 2147483584u) >> 2u) * 4 + 0));
                uint _12773 = 44u + _12716;
                float _12780 = asfloat(heap_ByteAddressBuffer(_12707).Load<uint>((min(((_12773 < _12716) ? 44u : _12773), 2147483584u) >> 2u) * 4 + 0));
                uint _12781 = 48u + _12716;
                float _12788 = asfloat(heap_ByteAddressBuffer(_12707).Load<uint>((min(((_12781 < _12716) ? 48u : _12781), 2147483584u) >> 2u) * 4 + 0));
                float _12789 = mad(_256, -2.0f, 1.0f);
                float _12790 = mad(_255, 2.0f, -1.0f);
                uint _12799 = asuint(asfloat(table_lists.Load<uint>((min((((_104 + 416u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                bool _12801 = (_12799 >> 31u) != 0u;
                uint _12804 = _12801 ? (_12799 << 4u) : 0u;
                uint _12805 = min((_12801 ? HEAP_VIEW_SLOT : _12799), NULL_SLOT);
                float3 _12813 = asfloat(uint3(_189, _189, heap_ByteAddressBuffer(_12805).Load<uint>(((min(_12804, 2147483584u) >> 2u) + 2u) * 4 + 0)));
                float _12814 = _12813.z;
                float4 _12815 = heap_Texture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((_12662 >> 2u) * 4 + 0))), NULL_SLOT)).Load(int3(uint2(_248, _249), 0u));
                float _12817 = _12815.y;
                float _12818 = _12815.z;
                float _12819 = _12815.w;
                float3 _12827 = asfloat(uint3(_189, _189, heap_ByteAddressBuffer(_12805).Load<uint>(((min((_12804 + 16u), 2147483584u) >> 2u) + 2u) * 4 + 0)));
                float _12828 = _12827.z;
                float4 _12829 = heap_Texture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((min((((_164 + 1376u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0))), NULL_SLOT)).Load(int3(uint2(_248, _249), 0u));
                float _12831 = _12829.x;
                uint _12832 = asuint(_12831);
                float _12833 = _12829.z;
                float _12834 = _12829.w;
                float3 _12842 = asfloat(uint3(_189, _189, heap_ByteAddressBuffer(_12805).Load<uint>(((min((_12804 + 32u), 2147483584u) >> 2u) + 2u) * 4 + 0)));
                float _12843 = _12842.z;
                float _12846 = mad(asfloat(heap_ByteAddressBuffer(_12707).Load<uint>((min(((_12717 < _12716) ? 16u : _12717), 2147483584u) >> 2u) * 4 + 0)), _12790, mad(asfloat(heap_ByteAddressBuffer(_12707).Load<uint>((min(((_12725 < _12716) ? 20u : _12725), 2147483584u) >> 2u) * 4 + 0)), _12789, asfloat(heap_ByteAddressBuffer(_12707).Load<uint>((min(((_12733 < _12716) ? 24u : _12733), 2147483584u) >> 2u) * 4 + 0))));
                float _12847 = mad(_12772, _12790, mad(_12780, _12789, _12788));
                float _12848 = asfloat(_12293);
                precise float _12849 = _12847 * _12848;
                bool _12850 = _12847 == 0.0f;
                bool _12851 = _12848 == 0.0f;
                float _12853 = (_12850 || _12851) ? 0.0f : _12849;
                precise float _12854 = 255.0f * _12817;
                precise float _12857 = 255.0f * _12818;
                precise float _12860 = 255.0f * _12819;
                float _12863 = mad(_12831, 2.0f, -1.0f);
                float _12867 = abs(_12863);
                precise float _12868 = 2.879520893096923828125f * _12867;
                float _12870 = (_12867 == 0.0f) ? 0.0f : _12868;
                uint _12872 = (uint((_12818 == 0.0f) ? 0.0f : _12857) << 8u) | uint((_12817 == 0.0f) ? 0.0f : _12854);
                float _12880 = mad(0.0004884005174972116947174072265625f, float(4095u & _12872), -1.0f);
                float _12881 = mad(0.0004884005174972116947174072265625f, float((((uint((_12819 == 0.0f) ? 0.0f : _12860) << 16u) | _12872) >> 12u) & 4095u), -1.0f);
                precise float _12883 = 1.0f - abs(_12880);
                precise float _12886 = _12883 - abs(_12881);
                uint _12887 = asuint(_12886);
                precise float _12888 = (-0.0f) - _12886;
                float _12894 = clamp(((asuint(_12888) & 2147483647u) == 0u) ? _12888 : max(_12888, _12888), 0.0f, 1.0f);
                precise float _12895 = (-0.0f) - _12894;
                float _12896 = (0.0f <= _12881) ? _12895 : _12894;
                precise float _12899 = _12896 + _12881;
                uint _12900 = asuint(_12899);
                uint _12902 = 308u + _12689;
                float _12909 = asfloat(heap_ByteAddressBuffer(_12680).Load<uint>((min(((_12902 < _12689) ? 308u : _12902), 2147483584u) >> 2u) * 4 + 0));
                precise float _12910 = ((0.0f <= _12880) ? _12895 : _12894) + _12880;
                precise float _12911 = _12899 * _12899;
                bool _12912 = _12899 == 0.0f;
                float _12916 = mad(asfloat(heap_ByteAddressBuffer(_12707).Load<uint>((min(((_12741 < _12716) ? 28u : _12741), 2147483584u) >> 2u) * 4 + 0)), _12790, mad(asfloat(heap_ByteAddressBuffer(_12707).Load<uint>((min(((_12749 < _12716) ? 32u : _12749), 2147483584u) >> 2u) * 4 + 0)), _12789, asfloat(heap_ByteAddressBuffer(_12707).Load<uint>((min(((_12757 < _12716) ? 36u : _12757), 2147483584u) >> 2u) * 4 + 0))));
                precise float _12918 = _12916 * _12848;
                bool _12919 = _12916 == 0.0f;
                float _12921 = (_12919 || _12851) ? 0.0f : _12918;
                float _12922 = rsqrt(mad(_12886, _12886, mad(_12910, _12910, _12912 ? 0.0f : _12911)));
                precise float _12923 = _12870 * _12863;
                float _12927 = ((_12870 == 0.0f) || (_12863 == 0.0f)) ? 0.0f : _12923;
                precise float _12928 = _12846 * _12848;
                bool _12929 = _12846 == 0.0f;
                float _12931 = (_12929 || _12851) ? 0.0f : _12928;
                precise float _12932 = _12909 * _12927;
                bool _12933 = _12909 == 0.0f;
                float _12936 = (_12933 || (_12927 == 0.0f)) ? 0.0f : _12932;
                precise float _12938 = _12910 * _12922;
                bool _12940 = _12922 == 0.0f;
                float _12942 = ((_12910 == 0.0f) || _12940) ? 0.0f : _12938;
                uint _12943 = asuint(_12942);
                precise float _12944 = _12899 * _12922;
                float _12946 = (_12912 || _12940) ? 0.0f : _12944;
                uint _12947 = asuint(_12946);
                precise float _12948 = _12922 * _12886;
                float _12951 = (_12940 || (_12886 == 0.0f)) ? 0.0f : _12948;
                uint _12952 = asuint(_12951);
                bool _12953 = !_12240;
                precise float _12954 = _12946 * _12916;
                bool _12955 = _12946 == 0.0f;
                precise float _12960 = _12909 * (-0.5f);
                uint _12963 = _12953 ? asuint(_12933 ? 0.0f : _12960) : asuint(_12896);
                precise float _12964 = (-0.0f) - _12846;
                precise float _12966 = (-0.0f) - asfloat(_12953 ? asuint((_12955 || _12919) ? 0.0f : _12954) : _12887);
                precise float _12970 = _12909 * 0.5f;
                uint _12973 = _12953 ? asuint(_12933 ? 0.0f : _12970) : _12887;
                precise float _12974 = (-0.0f) - _12951;
                float _12979 = asfloat(_12953 ? asuint(mad(_12974, _12847, asfloat(_12953 ? asuint(mad(_12942, _12964, _12966)) : _12900))) : _12900);
                precise float _12980 = _12979 * _12936;
                uint _12986 = _12953 ? asuint(((_12979 == 0.0f) || (_12936 == 0.0f)) ? 0.0f : _12980) : _12900;
                float _12987 = abs(_12936);
                float _12988 = asfloat(_12973);
                uint _12991 = asuint(_12987) | _12973;
                float _12998 = asfloat(_12986);
                float _12999 = asfloat(_12963);
                float _13000 = min(_12998, _12999);
                float _13017 = abs(asfloat(_12953 ? asuint(((((_12986 & 2147483647u) > 2139095040u) || ((_12963 & 2147483647u) > 2139095040u)) || ((_12973 & 2147483647u) > 2139095040u)) ? min(_13000, _12988) : max(_13000, min(max(_12998, _12999), _12988))) : _12900));
                precise float _13018 = 1.5f * _13017;
                uint _13036 = asuint(asfloat(table_lists.Load<uint>((min((((_164 + 288u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                uint _13037 = min(_13036, NULL_SLOT);
                uint _13046 = asuint(asfloat(view_shifts.Load<uint>((min((min(_13036, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                uint _13049 = min((_12804 + 528u), 2147483584u) >> 2u;
                float4 _13062 = asfloat(uint4(heap_ByteAddressBuffer(_12805).Load<uint>(_13049 * 4 + 0), heap_ByteAddressBuffer(_12805).Load<uint>((_13049 + 1u) * 4 + 0), heap_ByteAddressBuffer(_12805).Load<uint>((_13049 + 2u) * 4 + 0), heap_ByteAddressBuffer(_12805).Load<uint>((_13049 + 3u) * 4 + 0)));
                float _13063 = _13062.x;
                uint _13069 = min((_12804 + 544u), 2147483584u) >> 2u;
                float4 _13082 = asfloat(uint4(heap_ByteAddressBuffer(_12805).Load<uint>(_13069 * 4 + 0), heap_ByteAddressBuffer(_12805).Load<uint>((_13069 + 1u) * 4 + 0), heap_ByteAddressBuffer(_12805).Load<uint>((_13069 + 2u) * 4 + 0), heap_ByteAddressBuffer(_12805).Load<uint>((_13069 + 3u) * 4 + 0)));
                float _13083 = _13082.x;
                uint _13089 = min((_12804 + 560u), 2147483584u) >> 2u;
                float4 _13102 = asfloat(uint4(heap_ByteAddressBuffer(_12805).Load<uint>(_13089 * 4 + 0), heap_ByteAddressBuffer(_12805).Load<uint>((_13089 + 1u) * 4 + 0), heap_ByteAddressBuffer(_12805).Load<uint>((_13089 + 2u) * 4 + 0), heap_ByteAddressBuffer(_12805).Load<uint>((_13089 + 3u) * 4 + 0)));
                float _13103 = _13102.x;
                uint _13107 = 580u + _13046;
                uint _13115 = 584u + _13046;
                precise float _13123 = _13063 * _12931;
                bool _13125 = _12931 == 0.0f;
                precise float _13128 = _13083 * _12931;
                precise float _13132 = _13103 * _12931;
                precise float _13142 = _13062.w + mad(_13062.z, _12853, mad(_13062.y, _12921, ((_13063 == 0.0f) || _13125) ? 0.0f : _13123));
                precise float _13143 = _13082.w + mad(_13082.z, _12853, mad(_13082.y, _12921, ((_13083 == 0.0f) || _13125) ? 0.0f : _13128));
                precise float _13144 = _13102.w + mad(_13102.z, _12853, mad(_13102.y, _12921, ((_13103 == 0.0f) || _13125) ? 0.0f : _13132));
                float _13145 = mad(_13142, 2.0f, -1.0f);
                float _13147 = mad(_13143, 2.0f, -1.0f);
                uint _13153 = 2147483647u & asuint(_13145);
                uint _13154 = 2147483647u & asuint(_13147);
                uint _13194;
                uint _13195;
                uint _13196;
                uint _13197;
                if ((abs(_13145) <= 1.0f) ? (!(abs(_13147) <= 1.0f)) : true)
                {
                    _13194 = 0u;
                    _13195 = 0u;
                    _13196 = 0u;
                    _13197 = 1065353216u;
                }
                else
                {
                    precise float _13178 = (-0.89999997615814208984375f) + ((((_13153 | _13154) & 2147483647u) == 0u) ? asfloat(_13153 & _13154) : max(asfloat(_13153), asfloat(_13154)));
                    precise float _13179 = 10.0f * _13178;
                    float4 _13186 = heap_Texture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((min((((_164 + 1248u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0))), NULL_SLOT)).SampleLevel(_62, float2(_13142, _13143), 1.0f);
                    _13194 = asuint(_13186.x);
                    _13195 = asuint(_13186.y);
                    _13196 = asuint(_13186.z);
                    _13197 = asuint(clamp((_13178 == 0.0f) ? 0.0f : _13179, 0.0f, 1.0f));
                }
                precise float _13212 = (-0.0f) - asfloat(_13194);
                float _13213 = mad(asfloat(_13195), _13144, _13212);
                uint _13219 = asuint(asfloat(table_lists.Load<uint>((_169 >> 2u) * 4 + 0)));
                bool _13221 = (_13219 >> 31u) != 0u;
                uint _13225 = min((_13221 ? HEAP_VIEW_SLOT : _13219), NULL_SLOT);
                uint _13229 = min(((_13221 ? (_13219 << 4u) : 0u) + 176u), 2147483584u) >> 2u;
                float4 _13242 = asfloat(uint4(heap_ByteAddressBuffer(_13225).Load<uint>(_13229 * 4 + 0), heap_ByteAddressBuffer(_13225).Load<uint>((_13229 + 1u) * 4 + 0), heap_ByteAddressBuffer(_13225).Load<uint>((_13229 + 2u) * 4 + 0), heap_ByteAddressBuffer(_13225).Load<uint>((_13229 + 3u) * 4 + 0)));
                float _13244 = _13242.y;
                float _13246 = _13242.w;
                uint _13247 = (1u == (1u & (_345 >> 3u))) ? 1065353216u : 0u;
                float _13251 = ((asuint(_13213) & 2147483647u) == 0u) ? 0.0f : max(0.0f, _13213);
                uint _13255 = _13196 | asuint(_13251);
                float _13259 = ((_13255 & 2147483647u) == 0u) ? asfloat(_13255) : min(asfloat(_13196), _13251);
                precise float _13260 = (-1.44269502162933349609375f) * _13259;
                float4 _13263 = heap_Texture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((min((((_164 + 1888u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0))), NULL_SLOT)).Load(int3(uint2(_248, _249), 0u));
                float _13265 = _13263.x;
                uint _13266 = asuint(_13265);
                precise float _13268 = exp2((_13259 == 0.0f) ? 0.0f : _13260) + asfloat(heap_ByteAddressBuffer(_13037).Load<uint>((min(((_13115 < _13046) ? 584u : _13115), 2147483584u) >> 2u) * 4 + 0));
                float _13269 = clamp(_13268, 0.0f, 1.0f);
                precise float _13270 = asfloat(heap_ByteAddressBuffer(_13037).Load<uint>((min(((_13107 < _13046) ? 580u : _13107), 2147483584u) >> 2u) * 4 + 0)) - _13269;
                float _13272 = mad(_13270, asfloat(_13197), _13269);
                precise float _13273 = _13242.z - _13246;
                float _13274 = mad(_13273, _13272, _13246);
                float _13283 = (((_13247 | _13266) & 2147483647u) == 0u) ? asfloat(_13247 & _13266) : max(asfloat(_13247), _13265);
                bool _13284 = 0.0f < _13283;
                uint _13315;
                if (_13284)
                {
                    uint _13289 = asuint(asfloat(table_lists.Load<uint>((_169 >> 2u) * 4 + 0)));
                    bool _13291 = (_13289 >> 31u) != 0u;
                    uint _13295 = min((_13291 ? HEAP_VIEW_SLOT : _13289), NULL_SLOT);
                    uint _13299 = min(((_13291 ? (_13289 << 4u) : 0u) + 192u), 2147483584u) >> 2u;
                    float4 _13307 = asfloat(uint4(_189, _189, heap_ByteAddressBuffer(_13295).Load<uint>((_13299 + 2u) * 4 + 0), heap_ByteAddressBuffer(_13295).Load<uint>((_13299 + 3u) * 4 + 0)));
                    float _13309 = _13307.w;
                    precise float _13310 = _13307.z - _13309;
                    precise float _13311 = _13309 - _13274;
                    _13315 = asuint(mad(mad(_13310, _13272, _13311), _13283, _13274));
                }
                else
                {
                    _13315 = asuint(_13274);
                }
                float _13331 = asfloat(_13315);
                precise float _13332 = (-0.0f) - _13331;
                uint _13341 = asuint(heap_Buffer_float4(min(asuint(asfloat(table_lists.Load<uint>((min((((_164 + 576u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0))), NULL_SLOT)).Load(min((((127u & _248) | (114688u & (_226 << 12u))) | (16256u & (_249 << 7u))), 134217727u)).x);
                float _13350 = sqrt(mad(_13332, _13331, 1.0f));
                precise float _13351 = 0.5f + float(_13341 & 255u);
                precise float _13352 = 0.5f + float((_13341 >> 8u) & 255u);
                precise float _13353 = 0.5f + float((_13341 >> 16u) & 255u);
                uint _13354 = asuint(_13353);
                float _13355 = mad(0.0078125f, _13351, -1.0f);
                uint _13356 = asuint(_13355);
                float _13357 = mad(0.0078125f, _13352, -1.0f);
                precise float _13359 = 0.00390625f * _13353;
                bool _13364 = abs(_13355) > abs(_13357);
                precise float _13365 = 1.0f / _13355;
                float _13368 = asfloat(_13364 ? asuint(_13365) : _13354);
                precise float _13369 = _13357 * _13368;
                uint _13375 = _13364 ? asuint(((_13357 == 0.0f) || (_13368 == 0.0f)) ? 0.0f : _13369) : asuint(_13357);
                float _13376 = asfloat(_13375);
                precise float _13377 = 0.785398185253143310546875f * _13376;
                uint _13381 = _13364 ? asuint((_13376 == 0.0f) ? 0.0f : _13377) : _13354;
                bool _13382 = !_13364;
                precise float _13383 = 1.0f / _13376;
                float _13386 = asfloat(_13382 ? asuint(_13383) : _13381);
                precise float _13387 = _13355 * _13386;
                uint _13414 = min((((_164 + 1344u) >> 5u) << 2u), 2147483584u);
                float _13435 = asfloat(_13382 ? asuint(mad(asfloat(_13382 ? asuint(((_13355 == 0.0f) || (_13386 == 0.0f)) ? 0.0f : _13387) : _13356), -0.785398185253143310546875f, 1.57079637050628662109375f)) : _13381);
                precise float _13436 = 0.15915493667125701904296875f * _13435;
                float _13439 = asfloat(_13382 ? _13375 : _13356);
                precise float _13440 = _13439 * _13350;
                float _13444 = ((_13439 == 0.0f) || (_13350 == 0.0f)) ? 0.0f : _13440;
                precise float _13446 = (-0.0f) - trunc((_13435 == 0.0f) ? 0.0f : _13436);
                float _13447 = mad(_13435, 0.15915493667125701904296875f, _13446);
                precise float _13449 = _13447 - round(_13447);
                float _13451 = (_13447 == 0.0f) ? _13447 : _13449;
                precise float _13452 = _13451 * 6.283185482025146484375f;
                float _13454 = abs(_13451);
                float _13456 = (_13454 == 0.5f) ? 0.0f : sin(_13452);
                float4 _13457 = heap_Texture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((min((((_164 + 960u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0))), NULL_SLOT)).Load(int3(uint2(_248, _249), 0u));
                float _13459 = _13457.w;
                float4 _13464 = heap_Texture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((min((((_164 + 1088u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0))), NULL_SLOT)).Load(int3(uint2(_248, _249), 0u));
                uint _13469 = asuint(_13464.z);
                float _13470 = _13464.w;
                uint _13471 = asuint(_13470);
                float _13474 = (_13454 == 0.25f) ? 0.0f : cos(_13452);
                precise float _13475 = _13444 * _13456;
                bool _13476 = _13444 == 0.0f;
                float _13479 = (_13476 || (_13456 == 0.0f)) ? 0.0f : _13475;
                precise float _13480 = (-0.0f) - _13479;
                precise float _13482 = _13444 * _13474;
                float _13485 = (_13476 || (_13474 == 0.0f)) ? 0.0f : _13482;
                precise float _13486 = 255.0f * _12833;
                precise float _13489 = 255.0f * _12834;
                precise float _13492 = (-0.0f) - _13485;
                uint _13498 = min((((_104 + 480u) >> 5u) << 2u), 2147483584u);
                uint _13503 = asuint(asfloat(table_lists.Load<uint>((_13498 >> 2u) * 4 + 0)));
                bool _13505 = (_13503 >> 31u) != 0u;
                uint _13508 = _13505 ? (_13503 << 4u) : 0u;
                uint _13509 = min((_13505 ? HEAP_VIEW_SLOT : _13503), NULL_SLOT);
                uint _13513 = min((_13508 + 208u), 2147483584u) >> 2u;
                float3 _13523 = asfloat(uint3(heap_ByteAddressBuffer(_13509).Load<uint>(_13513 * 4 + 0), heap_ByteAddressBuffer(_13509).Load<uint>((_13513 + 1u) * 4 + 0), heap_ByteAddressBuffer(_13509).Load<uint>((_13513 + 2u) * 4 + 0)));
                uint _13529 = min((_13508 + 224u), 2147483584u) >> 2u;
                float3 _13539 = asfloat(uint3(heap_ByteAddressBuffer(_13509).Load<uint>(_13529 * 4 + 0), heap_ByteAddressBuffer(_13509).Load<uint>((_13529 + 1u) * 4 + 0), heap_ByteAddressBuffer(_13509).Load<uint>((_13529 + 2u) * 4 + 0)));
                float _13543 = sqrt(mad(_13492, _13485, mad(_13480, _13479, 1.0f)));
                precise float _13544 = _12843 * _13543;
                bool _13546 = _13543 == 0.0f;
                precise float _13549 = _12814 * _13543;
                precise float _13553 = _12828 * _13543;
                precise float _13557 = (-0.0f) - (((_12814 == 0.0f) || _13546) ? 0.0f : _13549);
                precise float _13559 = (-0.0f) - (((_12843 == 0.0f) || _13546) ? 0.0f : _13544);
                float _13562 = mad(_13539.x, _13479, mad(_13523.x, _13485, _13557));
                uint _13563 = asuint(_13562);
                float _13564 = mad(_13539.z, _13479, mad(_13523.z, _13485, _13559));
                uint _13565 = asuint(_13564);
                precise float _13566 = 255.0f * _13459;
                precise float _13569 = (-0.0f) - (((_12828 == 0.0f) || _13546) ? 0.0f : _13553);
                float _13575 = mad(_13539.y, _13479, mad(_13523.y, _13485, _13569));
                uint _13576 = asuint(_13575);
                uint _13577 = 31u & uint((_13459 == 0.0f) ? 0.0f : _13566);
                uint _13618;
                if (0u != _13577)
                {
                    uint _24855;
                    if (1u != _13577)
                    {
                        uint _24854;
                        if (2u != _13577)
                        {
                            uint _24853;
                            if (3u != _13577)
                            {
                                uint _24852;
                                if (4u != _13577)
                                {
                                    uint _24851;
                                    if (5u != _13577)
                                    {
                                        uint _24850;
                                        if (6u != _13577)
                                        {
                                            uint _24849;
                                            if (7u != _13577)
                                            {
                                                uint _24848;
                                                if (8u != _13577)
                                                {
                                                    uint _24847;
                                                    if (9u != _13577)
                                                    {
                                                        uint _24846;
                                                        if (10u != _13577)
                                                        {
                                                            uint _24845;
                                                            if (11u != _13577)
                                                            {
                                                                uint _24844;
                                                                if (12u != _13577)
                                                                {
                                                                    uint _24843;
                                                                    if (28u != _13577)
                                                                    {
                                                                        uint _24842;
                                                                        if (29u != _13577)
                                                                        {
                                                                            uint _24841;
                                                                            if (13u != _13577)
                                                                            {
                                                                                uint _24840;
                                                                                if (14u != _13577)
                                                                                {
                                                                                    uint _24839;
                                                                                    if (15u != _13577)
                                                                                    {
                                                                                        uint _24838;
                                                                                        if (16u != _13577)
                                                                                        {
                                                                                            uint _24837;
                                                                                            if (17u != _13577)
                                                                                            {
                                                                                                uint _24836;
                                                                                                if (18u != _13577)
                                                                                                {
                                                                                                    uint _24835;
                                                                                                    if (19u != _13577)
                                                                                                    {
                                                                                                        uint _24834;
                                                                                                        if (20u != _13577)
                                                                                                        {
                                                                                                            uint _24833;
                                                                                                            if (21u != _13577)
                                                                                                            {
                                                                                                                uint _24832;
                                                                                                                if (22u != _13577)
                                                                                                                {
                                                                                                                    uint _24831;
                                                                                                                    if (23u != _13577)
                                                                                                                    {
                                                                                                                        bool _13604 = 24u != _13577;
                                                                                                                        uint _13605 = _13604 ? 33280u : 32832u;
                                                                                                                        bool _13606 = 25u != _13577;
                                                                                                                        bool _13608 = _13604 && _13606;
                                                                                                                        _24831 = _13608 ? ((_13604 && (_13606 && (26u != _13577))) ? (_13608 ? ((_13604 && (_13606 && (27u == _13577))) ? 135184u : 0u) : _13605) : 135168u) : _13605;
                                                                                                                    }
                                                                                                                    else
                                                                                                                    {
                                                                                                                        _24831 = 576u;
                                                                                                                    }
                                                                                                                    _24832 = _24831;
                                                                                                                }
                                                                                                                else
                                                                                                                {
                                                                                                                    _24832 = 1570u;
                                                                                                                }
                                                                                                                _24833 = _24832;
                                                                                                            }
                                                                                                            else
                                                                                                            {
                                                                                                                _24833 = 1058u;
                                                                                                            }
                                                                                                            _24834 = _24833;
                                                                                                        }
                                                                                                        else
                                                                                                        {
                                                                                                            _24834 = 10u;
                                                                                                        }
                                                                                                        _24835 = _24834;
                                                                                                    }
                                                                                                    else
                                                                                                    {
                                                                                                        _24835 = 44u;
                                                                                                    }
                                                                                                    _24836 = _24835;
                                                                                                }
                                                                                                else
                                                                                                {
                                                                                                    _24836 = 12u;
                                                                                                }
                                                                                                _24837 = _24836;
                                                                                            }
                                                                                            else
                                                                                            {
                                                                                                _24837 = 4097u;
                                                                                            }
                                                                                            _24838 = _24837;
                                                                                        }
                                                                                        else
                                                                                        {
                                                                                            _24838 = 3u;
                                                                                        }
                                                                                        _24839 = _24838;
                                                                                    }
                                                                                    else
                                                                                    {
                                                                                        _24839 = 98305u;
                                                                                    }
                                                                                    _24840 = _24839;
                                                                                }
                                                                                else
                                                                                {
                                                                                    _24840 = 32769u;
                                                                                }
                                                                                _24841 = _24840;
                                                                            }
                                                                            else
                                                                            {
                                                                                _24841 = 5u;
                                                                            }
                                                                            _24842 = _24841;
                                                                        }
                                                                        else
                                                                        {
                                                                            _24842 = 8224u;
                                                                        }
                                                                        _24843 = _24842;
                                                                    }
                                                                    else
                                                                    {
                                                                        _24843 = 262144u;
                                                                    }
                                                                    _24844 = _24843;
                                                                }
                                                                else
                                                                {
                                                                    _24844 = 98304u;
                                                                }
                                                                _24845 = _24844;
                                                            }
                                                            else
                                                            {
                                                                _24845 = 32768u;
                                                            }
                                                            _24846 = _24845;
                                                        }
                                                        else
                                                        {
                                                            _24846 = 16384u;
                                                        }
                                                        _24847 = _24846;
                                                    }
                                                    else
                                                    {
                                                        _24847 = 512u;
                                                    }
                                                    _24848 = _24847;
                                                }
                                                else
                                                {
                                                    _24848 = 4096u;
                                                }
                                                _24849 = _24848;
                                            }
                                            else
                                            {
                                                _24849 = 8u;
                                            }
                                            _24850 = _24849;
                                        }
                                        else
                                        {
                                            _24850 = 128u;
                                        }
                                        _24851 = _24850;
                                    }
                                    else
                                    {
                                        _24851 = 16u;
                                    }
                                    _24852 = _24851;
                                }
                                else
                                {
                                    _24852 = 64u;
                                }
                                _24853 = _24852;
                            }
                            else
                            {
                                _24853 = 2u;
                            }
                            _24854 = _24853;
                        }
                        else
                        {
                            _24854 = 4u;
                        }
                        _24855 = _24854;
                    }
                    else
                    {
                        _24855 = 1u;
                    }
                    _13618 = _24855;
                }
                else
                {
                    _13618 = 0u;
                }
                uint _13623 = asuint(asfloat(table_lists.Load<uint>((_139 >> 2u) * 4 + 0)));
                uint _13624 = min(_13623, NULL_SLOT);
                uint _13633 = asuint(asfloat(view_shifts.Load<uint>((min((min(_13623, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                uint _13634 = 68u + _13633;
                float _13641 = asfloat(heap_ByteAddressBuffer(_13624).Load<uint>((min(((_13634 < _13633) ? 68u : _13634), 2147483584u) >> 2u) * 4 + 0));
                uint _13642 = 72u + _13633;
                uint _13650 = 76u + _13633;
                float _13657 = asfloat(heap_ByteAddressBuffer(_13624).Load<uint>((min(((_13650 < _13633) ? 76u : _13650), 2147483584u) >> 2u) * 4 + 0));
                uint _13658 = 80u + _13633;
                float _13665 = asfloat(heap_ByteAddressBuffer(_13624).Load<uint>((min(((_13658 < _13633) ? 80u : _13658), 2147483584u) >> 2u) * 4 + 0));
                float _13666 = float(int(_248));
                float _13667 = float(int(_249));
                uint _13673 = min(asuint(asfloat(table_lists.Load<uint>((_13414 >> 2u) * 4 + 0))), NULL_SLOT);
                precise float _13688 = _13641 + (-1.0f);
                precise float _13689 = asfloat(heap_ByteAddressBuffer(_13624).Load<uint>((min(((_13642 < _13633) ? 72u : _13642), 2147483584u) >> 2u) * 4 + 0)) + (-1.0f);
                uint _13691 = uint(int(_13688));
                uint _13692 = uint(int(_13689));
                precise float _13693 = _13666 + 0.5f;
                precise float _13694 = _13693 * 2.0f;
                uint _13695 = (_13666 == _13688) ? 4294967295u : 1u;
                uint _13698 = (int(_249) < int(0u)) ? _249 : 0u;
                uint _13700 = (int(_249) > int(0u)) ? _249 : 0u;
                uint _13702 = (int(_13700) < int(_13692)) ? _13700 : _13692;
                precise float _13705 = _13667 + 0.5f;
                precise float _13706 = _13705 * 2.0f;
                float _13707 = mad(_13694, _13657, -1.0f);
                uint _13708 = _13695 + _248;
                uint _13709 = (_13667 == _13689) ? 4294967295u : 1u;
                precise float _13711 = float(int(_13695)) * 2.0f;
                precise float _13712 = (-0.0f) - _13706;
                float _13713 = mad(_13712, _13665, 1.0f);
                uint _13715 = (int(_13708) < int(0u)) ? _13708 : 0u;
                uint _13717 = (int(_13708) > int(0u)) ? _13708 : 0u;
                uint _13719 = (int(_13717) < int(_13691)) ? _13717 : _13691;
                uint _13722 = _13709 + _249;
                uint _13724 = (int(_248) < int(0u)) ? _248 : 0u;
                uint _13726 = (int(_248) > int(0u)) ? _248 : 0u;
                uint _13728 = (int(_13726) < int(_13691)) ? _13726 : _13691;
                precise float _13732 = float(int(_13709)) * 2.0f;
                float _13733 = mad(_13657, _13711, _13707);
                uint _13736 = (int(_13722) < int(0u)) ? _13722 : 0u;
                uint _13738 = (int(_13722) > int(0u)) ? _13722 : 0u;
                uint _13740 = (int(_13738) < int(_13692)) ? _13738 : _13692;
                float4 _13751 = heap_Texture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((min((((_164 + 1152u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0))), NULL_SLOT)).Load(int3(uint2(_248, _249), 0u));
                float _13753 = _13751.x;
                float _13754 = _13751.y;
                float _13755 = _13751.z;
                uint _13757 = 8u + _13633;
                float _13764 = asfloat(heap_ByteAddressBuffer(_13624).Load<uint>((min(((_13757 < _13633) ? 8u : _13757), 2147483584u) >> 2u) * 4 + 0));
                uint _13765 = 12u + _13633;
                uint _13773 = 16u + _13633;
                float _13780 = asfloat(heap_ByteAddressBuffer(_13624).Load<uint>((min(((_13773 < _13633) ? 16u : _13773), 2147483584u) >> 2u) * 4 + 0));
                uint _13781 = 20u + _13633;
                float _13788 = asfloat(heap_ByteAddressBuffer(_13624).Load<uint>((min(((_13781 < _13633) ? 20u : _13781), 2147483584u) >> 2u) * 4 + 0));
                uint _13789 = 24u + _13633;
                float _13796 = asfloat(heap_ByteAddressBuffer(_13624).Load<uint>((min(((_13789 < _13633) ? 24u : _13789), 2147483584u) >> 2u) * 4 + 0));
                uint _13797 = 28u + _13633;
                float _13804 = asfloat(heap_ByteAddressBuffer(_13624).Load<uint>((min(((_13797 < _13633) ? 28u : _13797), 2147483584u) >> 2u) * 4 + 0));
                uint _13805 = 32u + _13633;
                float _13812 = asfloat(heap_ByteAddressBuffer(_13624).Load<uint>((min(((_13805 < _13633) ? 32u : _13805), 2147483584u) >> 2u) * 4 + 0));
                uint _13813 = 36u + _13633;
                float _13820 = asfloat(heap_ByteAddressBuffer(_13624).Load<uint>((min(((_13813 < _13633) ? 36u : _13813), 2147483584u) >> 2u) * 4 + 0));
                precise float _13821 = asfloat(heap_ByteAddressBuffer(_13624).Load<uint>((min(((_13765 < _13633) ? 12u : _13765), 2147483584u) >> 2u) * 4 + 0)) + 1.0f;
                precise float _13824 = (-0.0f) - _13732;
                float _13825 = mad(_13824, _13665, _13713);
                precise float _13827 = _13821 - asfloat(2147483647u & asuint(heap_Texture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((_13414 >> 2u) * 4 + 0))), NULL_SLOT)).Load(int3(uint2(_248, _249), 0u)).x));
                precise float _13831 = 1.0f / _13827;
                precise float _13833 = _13764 * _13831;
                bool _13834 = _13764 == 0.0f;
                float _13837 = (_13834 || (_13831 == 0.0f)) ? 0.0f : _13833;
                precise float _13838 = _13837 * _12846;
                bool _13839 = _13837 == 0.0f;
                precise float _13842 = _13837 * _12916;
                precise float _13845 = _13837 * _12847;
                precise float _13849 = _13821 - abs(heap_Texture2D_float4(_13673).Load(int3(uint2((int(_13715) > int(_13719)) ? _13715 : _13719, (int(_13698) > int(_13702)) ? _13698 : _13702), 0u)).x);
                precise float _13851 = _13821 - abs(heap_Texture2D_float4(_13673).Load(int3(uint2((int(_13724) > int(_13728)) ? _13724 : _13728, (int(_13736) > int(_13740)) ? _13736 : _13740), 0u)).x);
                precise float _13852 = 1.0f / _13849;
                precise float _13854 = 255.0f * _13753;
                precise float _13857 = 255.0f * _13754;
                precise float _13861 = 1.0f / _13851;
                precise float _13862 = 255.0f * _13755;
                precise float _13868 = _13764 * _13852;
                float _13871 = (_13834 || (_13852 == 0.0f)) ? 0.0f : _13868;
                uint _13875 = (uint((_13754 == 0.0f) ? 0.0f : _13857) << 8u) | uint((_13753 == 0.0f) ? 0.0f : _13854);
                precise float _13876 = _13764 * _13861;
                float _13879 = (_13834 || (_13861 == 0.0f)) ? 0.0f : _13876;
                precise float _13880 = (-0.0f) - ((_13839 || _12850) ? 0.0f : _13845);
                float _13881 = mad(mad(_12772, _13733, mad(_12780, _13713, _12788)), _13871, _13880);
                precise float _13882 = (-0.0f) - ((_13839 || _12919) ? 0.0f : _13842);
                float _13883 = mad(mad(_13804, _13733, mad(_13812, _13713, _13820)), _13871, _13882);
                precise float _13886 = (-0.0f) - ((_13839 || _12929) ? 0.0f : _13838);
                float _13887 = mad(mad(_13780, _13707, mad(_13788, _13825, _13796)), _13879, _13886);
                float _13888 = mad(mad(_12772, _13707, mad(_12780, _13825, _12788)), _13879, _13880);
                float _13889 = mad(mad(_13780, _13733, mad(_13788, _13713, _13796)), _13871, _13886);
                float _13891 = mad(mad(_13804, _13707, mad(_13812, _13825, _13820)), _13879, _13882);
                precise float _13892 = _13887 * _13881;
                precise float _13897 = _13888 * _13883;
                precise float _13905 = (-0.0f) - (((_13887 == 0.0f) || (_13881 == 0.0f)) ? 0.0f : _13892);
                float _13906 = mad(_13888, _13889, _13905);
                precise float _13907 = _13891 * _13889;
                precise float _13912 = (-0.0f) - (((_13888 == 0.0f) || (_13883 == 0.0f)) ? 0.0f : _13897);
                float _13913 = mad(_13891, _13881, _13912);
                float _13915 = mad(0.0004884005174972116947174072265625f, float(4095u & _13875), -1.0f);
                precise float _13916 = _13906 * _13906;
                bool _13917 = _13906 == 0.0f;
                precise float _13919 = (-0.0f) - (((_13891 == 0.0f) || (_13889 == 0.0f)) ? 0.0f : _13907);
                float _13920 = mad(_13887, _13883, _13919);
                float _13922 = mad(0.0004884005174972116947174072265625f, float((((uint((_13755 == 0.0f) ? 0.0f : _13862) << 16u) | _13875) >> 12u) & 4095u), -1.0f);
                precise float _13924 = 1.0f - abs(_13915);
                precise float _13929 = _13924 - abs(_13922);
                precise float _13931 = (-0.0f) - _13929;
                float _13937 = clamp(((asuint(_13931) & 2147483647u) == 0u) ? _13931 : max(_13931, _13931), 0.0f, 1.0f);
                float _13938 = rsqrt(mad(_13920, _13920, mad(_13913, _13913, _13917 ? 0.0f : _13916)));
                precise float _13939 = (-0.0f) - _13937;
                precise float _13942 = ((0.0f <= _13922) ? _13939 : _13937) + _13922;
                float _13943 = asfloat((_13695 != _13709) ? 3212836864u : 1065353216u);
                precise float _13944 = _13938 * _13943;
                float _13948 = ((_13938 == 0.0f) || (_13943 == 0.0f)) ? 0.0f : _13944;
                precise float _13950 = _13948 * _13906;
                bool _13951 = _13948 == 0.0f;
                float _13953 = (_13951 || _13917) ? 0.0f : _13950;
                precise float _13954 = ((0.0f <= _13915) ? _13939 : _13937) + _13915;
                precise float _13955 = _13942 * _13942;
                bool _13956 = _13942 == 0.0f;
                precise float _13958 = _13948 * _13913;
                float _13961 = (_13951 || (_13913 == 0.0f)) ? 0.0f : _13958;
                precise float _13962 = _13948 * _13920;
                float _13965 = (_13951 || (_13920 == 0.0f)) ? 0.0f : _13962;
                precise float _13966 = _13953 * _13953;
                bool _13967 = _13953 == 0.0f;
                precise float _13970 = 1.0f - _13751.w;
                uint _13971 = asuint(_13970);
                float _13975 = rsqrt(mad(_13929, _13929, mad(_13954, _13954, _13956 ? 0.0f : _13955)));
                float _13976 = rsqrt(mad(_13965, _13965, mad(_13961, _13961, _13967 ? 0.0f : _13966)));
                precise float _13977 = _13954 * _13975;
                bool _13979 = _13975 == 0.0f;
                precise float _13983 = _13942 * _13975;
                float _13985 = (_13956 || _13979) ? 0.0f : _13983;
                uint _13986 = asuint(_13985);
                precise float _13987 = _13975 * _13929;
                float _13990 = (_13979 || (_13929 == 0.0f)) ? 0.0f : _13987;
                uint _13991 = asuint(_13990);
                precise float _13992 = _13961 * _13976;
                bool _13994 = _13976 == 0.0f;
                precise float _13997 = _13953 * _13976;
                float _13999 = (_13967 || _13994) ? 0.0f : _13997;
                uint _14000 = asuint(_13999);
                precise float _14001 = _13965 * _13976;
                uint _14895;
                uint _14896;
                uint _14897;
                uint _14898;
                uint _14899;
                uint _14900;
                if (0u == (128u & _13618))
                {
                    uint _14018 = 9216u & _13618;
                    float4 _14019 = heap_Texture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((min((((_164 + 1856u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0))), NULL_SLOT)).Load(int3(uint2(_248, _249), 0u));
                    float _14021 = _14019.x;
                    uint _14022 = asuint(_14021);
                    float _14023 = _14019.y;
                    float _14024 = _14019.z;
                    float _14026 = _14019.w;
                    bool _14028 = 0u == _14018;
                    uint _14221;
                    uint _14222;
                    uint _14223;
                    uint _14224;
                    uint _14225;
                    uint _14226;
                    uint _14227;
                    if (_14028)
                    {
                        uint _14029 = 5u & _13618;
                        uint _24805;
                        uint _24807;
                        uint _24809;
                        uint _24811;
                        uint _24813;
                        uint _24815;
                        uint _24817;
                        if (5u != _14029)
                        {
                            uint _14031 = 32769u & _13618;
                            uint _14033 = 4097u & _13618;
                            bool _14034 = 32769u != _14031;
                            bool _14035 = 3u != (3u & _13618);
                            bool _14036 = 4097u != _14033;
                            uint _24804;
                            uint _24806;
                            uint _24808;
                            uint _24810;
                            uint _24812;
                            uint _24814;
                            uint _24816;
                            if (_14034 ? (_14035 ? (!_14036) : true) : true)
                            {
                                _24804 = _14031;
                                _24806 = _13618;
                                _24808 = 0u;
                                _24810 = _14033;
                                _24812 = 0u;
                                _24814 = _13471;
                                _24816 = _13971;
                            }
                            else
                            {
                                uint _14040 = 12u & _13618;
                                bool _14041 = 12u == _14040;
                                uint _14113;
                                uint _14114;
                                uint _14115;
                                uint _14116;
                                if (_14041)
                                {
                                    uint _14105;
                                    uint _14106;
                                    if (1u == (1u & (_13618 >> 5u)))
                                    {
                                        precise float _14045 = 255.0f * _14026;
                                        precise float _14048 = 255.0f * _14024;
                                        uint _14051 = uint((_14026 == 0.0f) ? 0.0f : _14045);
                                        bool _14055 = 32767u < ((_14051 << 8u) + uint((_14024 == 0.0f) ? 0.0f : _14048));
                                        uint _14080;
                                        if (_14055)
                                        {
                                            uint _14060 = asuint(asfloat(table_lists.Load<uint>((_12674 >> 2u) * 4 + 0)));
                                            uint _14061 = min(_14060, NULL_SLOT);
                                            uint _14070 = asuint(asfloat(view_shifts.Load<uint>((min((min(_14060, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                                            uint _14071 = 1504u + _14070;
                                            _14080 = asuint(asfloat(heap_ByteAddressBuffer(_14061).Load<uint>((min(((_14071 < _14070) ? 1504u : _14071), 2147483584u) >> 2u) * 4 + 0)));
                                        }
                                        else
                                        {
                                            _14080 = 0u;
                                        }
                                        uint _24829;
                                        uint _24830;
                                        if (_14055)
                                        {
                                            _24829 = _14051;
                                            _24830 = _14080;
                                        }
                                        else
                                        {
                                            uint _14085 = asuint(asfloat(table_lists.Load<uint>((_12674 >> 2u) * 4 + 0)));
                                            uint _14086 = min(_14085, NULL_SLOT);
                                            uint _14095 = asuint(asfloat(view_shifts.Load<uint>((min((min(_14085, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                                            uint _14096 = 1508u + _14095;
                                            _24829 = _14051;
                                            _24830 = asuint(asfloat(heap_ByteAddressBuffer(_14086).Load<uint>((min(((_14096 < _14095) ? 1508u : _14096), 2147483584u) >> 2u) * 4 + 0)));
                                        }
                                        _14105 = _24829;
                                        _14106 = _24830;
                                    }
                                    else
                                    {
                                        _14105 = _14040;
                                        _14106 = 0u;
                                    }
                                    uint _14107 = 16u | _13618;
                                    _14113 = (_14034 && (_14035 && (_14036 && (0.0f < _13470)))) ? _14107 : _13618;
                                    _14114 = _14105;
                                    _14115 = _14106;
                                    _14116 = _14107;
                                }
                                else
                                {
                                    _14113 = _13577;
                                    _14114 = _14040;
                                    _14115 = 0u;
                                    _14116 = _13971;
                                }
                                uint _14209;
                                uint _14210;
                                uint _14211;
                                uint _14212;
                                uint _14213;
                                if (_14041)
                                {
                                    _14209 = _14113;
                                    _14210 = _14114;
                                    _14211 = _14115;
                                    _14212 = _13471;
                                    _14213 = _14116;
                                }
                                else
                                {
                                    uint _14117 = 10u & _13618;
                                    bool _14118 = 10u == _14117;
                                    uint _14119 = 16u | _13618;
                                    uint _14120 = _14118 ? _14119 : _14116;
                                    bool _14121 = 0.0f < _13470;
                                    uint _14127 = _14118 ? ((_14034 && (_14035 && (_14036 && (_14118 && _14121)))) ? _14120 : _13618) : _14113;
                                    uint _24818;
                                    uint _24819;
                                    uint _24821;
                                    uint _24822;
                                    if (_14118)
                                    {
                                        _24818 = _14127;
                                        _24819 = _14117;
                                        _24821 = _13471;
                                        _24822 = _14120;
                                    }
                                    else
                                    {
                                        uint _14202;
                                        uint _14203;
                                        uint _14204;
                                        if (32832u != (32832u & _13618))
                                        {
                                            uint _14130 = 4096u & _13618;
                                            bool _14131 = 0u == _14130;
                                            uint _14174;
                                            uint _14175;
                                            uint _14176;
                                            if (_14131)
                                            {
                                                uint _14132 = 16u & _13618;
                                                bool _14133 = 0u == _14132;
                                                uint _14147;
                                                uint _14148;
                                                uint _14149;
                                                if (_14133)
                                                {
                                                    bool _14135 = 0u == (16897u & _13618);
                                                    uint _14137 = _14135 ? _14119 : _14120;
                                                    bool _14142 = _14034 && (_14035 && (_14036 && (_14135 && ((0u != _13618) && _14121))));
                                                    _14147 = _14135 ? (_14142 ? _14137 : _13618) : _13618;
                                                    _14148 = _14135 ? (_14142 ? _13471 : 0u) : 0u;
                                                    _14149 = _14137;
                                                }
                                                else
                                                {
                                                    _14147 = _14127;
                                                    _14148 = _14132;
                                                    _14149 = _14120;
                                                }
                                                uint _24826;
                                                uint _24827;
                                                uint _24828;
                                                if (_14133)
                                                {
                                                    _24826 = _14147;
                                                    _24827 = _14148;
                                                    _24828 = _14149;
                                                }
                                                else
                                                {
                                                    bool _14150 = 27u == _14147;
                                                    precise float _14151 = 255.0f * _13470;
                                                    float _14166 = asfloat(_14150 ? asuint(float((_14150 ? (((_14150 ? uint(asfloat(_14150 ? asuint((_13470 == 0.0f) ? 0.0f : _14151) : _14147)) : _14147) >> 4u) & 15u) : _14147) & 255u)) : _14147);
                                                    precise float _14167 = 0.066666670143604278564453125f * _14166;
                                                    _24826 = _13618;
                                                    _24827 = _14150 ? asuint((_14166 == 0.0f) ? 0.0f : _14167) : _13471;
                                                    _24828 = _14149;
                                                }
                                                _14174 = _24826;
                                                _14175 = _24827;
                                                _14176 = _24828;
                                            }
                                            else
                                            {
                                                _14174 = _14127;
                                                _14175 = _14130;
                                                _14176 = _14120;
                                            }
                                            uint _24823;
                                            uint _24824;
                                            uint _24825;
                                            if (_14131)
                                            {
                                                _24823 = _14175;
                                                _24824 = _14174;
                                                _24825 = _14176;
                                            }
                                            else
                                            {
                                                uint _14177 = 131088u & _13618;
                                                bool _14178 = 131088u == _14177;
                                                precise float _14179 = 255.0f * _13470;
                                                float _14194 = asfloat(_14178 ? asuint(float((_14178 ? (((_14178 ? uint(asfloat(_14178 ? asuint((_13470 == 0.0f) ? 0.0f : _14179) : _14177)) : _14177) >> 4u) & 15u) : _14177) & 255u)) : _14177);
                                                precise float _14195 = 0.066666670143604278564453125f * _14194;
                                                _24823 = _14178 ? asuint((_14194 == 0.0f) ? 0.0f : _14195) : 0u;
                                                _24824 = _13618;
                                                _24825 = _14176;
                                            }
                                            _14202 = _24823;
                                            _14203 = _24824;
                                            _14204 = _24825;
                                        }
                                        else
                                        {
                                            _14202 = 0u;
                                            _14203 = _13618;
                                            _14204 = _14120;
                                        }
                                        _24818 = _14203;
                                        _24819 = _14202;
                                        _24821 = _14202;
                                        _24822 = _14204;
                                    }
                                    _14209 = _24818;
                                    _14210 = _24819;
                                    _14211 = 0u;
                                    _14212 = _24821;
                                    _14213 = _24822;
                                }
                                _24804 = _14210;
                                _24806 = _14209;
                                _24808 = _14212;
                                _24810 = _14033;
                                _24812 = _14211;
                                _24814 = _14212;
                                _24816 = _14213;
                            }
                            _24805 = _24804;
                            _24807 = _24806;
                            _24809 = _24808;
                            _24811 = _24810;
                            _24813 = _24812;
                            _24815 = _24814;
                            _24817 = _24816;
                        }
                        else
                        {
                            _24805 = _14029;
                            _24807 = _13618;
                            _24809 = 0u;
                            _24811 = _13469;
                            _24813 = 0u;
                            _24815 = _13471;
                            _24817 = _13971;
                        }
                        _14221 = _24805;
                        _14222 = _24807;
                        _14223 = _24809;
                        _14224 = _24811;
                        _14225 = _24813;
                        _14226 = _24815;
                        _14227 = _24817;
                    }
                    else
                    {
                        _14221 = asuint(((_13954 == 0.0f) || _13979) ? 0.0f : _13977);
                        _14222 = _13618;
                        _14223 = asuint(_13464.y);
                        _14224 = _13469;
                        _14225 = _14018;
                        _14226 = _13471;
                        _14227 = _13971;
                    }
                    uint _24756;
                    uint _24758;
                    uint _24760;
                    uint _24762;
                    uint _24764;
                    uint _24766;
                    if (_14028)
                    {
                        _24756 = _14222;
                        _24758 = _14225;
                        _24760 = _14223;
                        _24762 = _12943;
                        _24764 = _12947;
                        _24766 = _12952;
                    }
                    else
                    {
                        uint _14241 = uint(mad(_13641, _251, _250));
                        uint _14249 = (1u << (_14241 & 31u)) & asuint(heap_Buffer_float4(min(asuint(asfloat(table_lists.Load<uint>((min((((_164 + 160u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0))), NULL_SLOT)).Load(min((_14241 >> 5u), 134217727u)).x);
                        uint _14250 = 8192u & _14222;
                        bool _14251 = 0u != _14249;
                        bool _14252 = 0u == _14250;
                        uint _14766;
                        uint _14767;
                        uint _14768;
                        uint _14769;
                        uint _14770;
                        uint _14771;
                        uint _14772;
                        uint _14773;
                        uint _14774;
                        uint _14775;
                        uint _14776;
                        uint _14777;
                        uint _14778;
                        uint _14779;
                        if (_14252)
                        {
                            uint _14254 = 1u & (_14222 >> 10u);
                            uint _24778;
                            uint _24779;
                            uint _24781;
                            uint _24782;
                            uint _24783;
                            uint _24784;
                            uint _24785;
                            uint _24786;
                            uint _24787;
                            uint _24788;
                            uint _24789;
                            uint _24790;
                            uint _24791;
                            if (1u == _14254)
                            {
                                precise float _14256 = 255.0f * _14023;
                                precise float _14259 = 255.0f * _12831;
                                precise float _14262 = 255.0f * _14021;
                                uint _14269 = asuint(asfloat(table_lists.Load<uint>((_12674 >> 2u) * 4 + 0)));
                                uint _14270 = min(_14269, NULL_SLOT);
                                uint _14279 = asuint(asfloat(view_shifts.Load<uint>((min((min(_14269, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                                uint _14280 = 1500u + _14279;
                                uint _14289 = uint((_14023 == 0.0f) ? 0.0f : _14256);
                                uint _14296 = ((_14289 << 8u) & 1792u) | uint((_14021 == 0.0f) ? 0.0f : _14262);
                                uint _14299 = (0u == (8u & _14289)) ? asuint(_14024) : 0u;
                                bool _14300 = 2047u != _14296;
                                uint _14544;
                                uint _14545;
                                uint _14546;
                                uint _14547;
                                uint _14548;
                                uint _14549;
                                uint _14550;
                                uint _14551;
                                uint _14552;
                                uint _14553;
                                uint _14554;
                                uint _14555;
                                if (_14300)
                                {
                                    uint _14309 = asuint(asfloat(table_lists.Load<uint>((min((((_164 + 480u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                                    uint _14310 = min(_14309, NULL_SLOT);
                                    uint _14319 = asuint(asfloat(view_shifts.Load<uint>((min((min(_14309, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                                    uint _14320 = _14296 * 32u;
                                    uint _14321 = _14320 + _14319;
                                    uint _14325 = min(((_14321 < _14319) ? _14320 : _14321), 2147483584u) >> 2u;
                                    float3 _14335 = asfloat(uint3(heap_ByteAddressBuffer(_14310).Load<uint>(_14325 * 4 + 0), heap_ByteAddressBuffer(_14310).Load<uint>((_14325 + 1u) * 4 + 0), heap_ByteAddressBuffer(_14310).Load<uint>((_14325 + 2u) * 4 + 0)));
                                    float _14336 = _14335.x;
                                    float _14337 = _14335.y;
                                    float _14338 = _14335.z;
                                    uint _14339 = _14320 + 12u;
                                    uint _14340 = _14339 + _14319;
                                    uint _14344 = min(((_14340 < _14319) ? _14339 : _14340), 2147483584u) >> 2u;
                                    float3 _14354 = asfloat(uint3(heap_ByteAddressBuffer(_14310).Load<uint>(_14344 * 4 + 0), heap_ByteAddressBuffer(_14310).Load<uint>((_14344 + 1u) * 4 + 0), heap_ByteAddressBuffer(_14310).Load<uint>((_14344 + 2u) * 4 + 0)));
                                    float _14355 = _14354.x;
                                    uint _14356 = asuint(_14355);
                                    float _14357 = _14354.y;
                                    uint _14358 = asuint(_14357);
                                    float _14359 = _14354.z;
                                    uint _14360 = asuint(_14359);
                                    precise float _14361 = _14337 * _14357;
                                    bool _14362 = _14337 == 0.0f;
                                    bool _14363 = _14357 == 0.0f;
                                    precise float _14368 = (-0.0f) - mad(_14338, _14359, mad(_14336, _14355, (_14362 || _14363) ? 0.0f : _14361));
                                    float _14369 = mad(_14357, _14368, _14337);
                                    float _14370 = mad(_14355, _14368, _14336);
                                    float _14371 = mad(_14359, _14368, _14338);
                                    precise float _14372 = _14369 * _14369;
                                    bool _14373 = _14369 == 0.0f;
                                    float _14377 = rsqrt(mad(_14371, _14371, mad(_14370, _14370, _14373 ? 0.0f : _14372)));
                                    precise float _14378 = _14369 * _14377;
                                    bool _14379 = _14377 == 0.0f;
                                    float _14381 = (_14373 || _14379) ? 0.0f : _14378;
                                    uint _14382 = asuint(_14381);
                                    precise float _14383 = _14371 * _14377;
                                    float _14386 = ((_14371 == 0.0f) || _14379) ? 0.0f : _14383;
                                    uint _14387 = asuint(_14386);
                                    precise float _14388 = _14359 * _14336;
                                    precise float _14393 = _14370 * _14377;
                                    float _14396 = ((_14370 == 0.0f) || _14379) ? 0.0f : _14393;
                                    uint _14397 = asuint(_14396);
                                    precise float _14398 = _14357 * _14338;
                                    precise float _14402 = (-0.0f) - (((_14359 == 0.0f) || (_14336 == 0.0f)) ? 0.0f : _14388);
                                    float _14403 = mad(_14355, _14338, _14402);
                                    precise float _14404 = (-0.0f) - ((_14363 || (_14338 == 0.0f)) ? 0.0f : _14398);
                                    float _14405 = mad(_14359, _14337, _14404);
                                    precise float _14406 = _14355 * _14337;
                                    precise float _14410 = _14403 * _14403;
                                    bool _14411 = _14403 == 0.0f;
                                    precise float _14413 = (-0.0f) - (((_14355 == 0.0f) || _14362) ? 0.0f : _14406);
                                    float _14414 = mad(_14357, _14336, _14413);
                                    float _14417 = rsqrt(mad(_14414, _14414, mad(_14405, _14405, _14411 ? 0.0f : _14410)));
                                    precise float _14418 = _14405 * _14417;
                                    bool _14420 = _14417 == 0.0f;
                                    float _14422 = ((_14405 == 0.0f) || _14420) ? 0.0f : _14418;
                                    uint _14423 = asuint(_14422);
                                    precise float _14424 = _14403 * _14417;
                                    float _14426 = (_14411 || _14420) ? 0.0f : _14424;
                                    uint _14427 = asuint(_14426);
                                    precise float _14428 = _14414 * _14417;
                                    float _14431 = ((_14414 == 0.0f) || _14420) ? 0.0f : _14428;
                                    uint _14432 = asuint(_14431);
                                    uint _24792;
                                    uint _24793;
                                    uint _24794;
                                    uint _24795;
                                    uint _24796;
                                    uint _24797;
                                    uint _24798;
                                    uint _24799;
                                    uint _24800;
                                    uint _24801;
                                    uint _24802;
                                    uint _24803;
                                    if (1.0f > _14024)
                                    {
                                        uint _14442 = asuint(asfloat(table_lists.Load<uint>((min((((_164 + 2112u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                                        bool _14444 = (_14442 >> 31u) != 0u;
                                        uint _14448 = min((_14444 ? HEAP_VIEW_SLOT : _14442), NULL_SLOT);
                                        uint _14452 = min(((_14444 ? (_14442 << 4u) : 0u) + 48u), 2147483584u) >> 2u;
                                        float4 _14460 = asfloat(uint4(_189, _189, heap_ByteAddressBuffer(_14448).Load<uint>((_14452 + 2u) * 4 + 0), heap_ByteAddressBuffer(_14448).Load<uint>((_14452 + 3u) * 4 + 0)));
                                        float _14461 = _14460.z;
                                        float _14462 = _14460.w;
                                        precise float _14475 = 1.0f - _14024;
                                        float _14476 = asfloat(_14223);
                                        precise float _14477 = _14462 * _14476;
                                        bool _14478 = _14462 == 0.0f;
                                        float _14482 = asfloat(_14224);
                                        precise float _14483 = _14462 * _14482;
                                        float4 _14489 = heap_Texture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((min((((_164 + 704u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0))), NULL_SLOT)).SampleLevel(_63, float2((_14478 || (_14476 == 0.0f)) ? 0.0f : _14477, (_14478 || (_14482 == 0.0f)) ? 0.0f : _14483), 0.0f);
                                        float _14493 = mad(_14489.y, 2.0f, -1.0f);
                                        float _14494 = mad(_14489.x, 2.0f, -1.0f);
                                        precise float _14495 = _14461 * _14493;
                                        bool _14496 = _14461 == 0.0f;
                                        float _14499 = (_14496 || (_14493 == 0.0f)) ? 0.0f : _14495;
                                        precise float _14500 = _14461 * _14494;
                                        float _14503 = (_14496 || (_14494 == 0.0f)) ? 0.0f : _14500;
                                        precise float _14504 = _14499 * _14426;
                                        bool _14505 = _14499 == 0.0f;
                                        precise float _14509 = _14499 * _14422;
                                        precise float _14513 = _14499 * _14431;
                                        float _14520 = mad(mad(_14503, _14381, (_14505 || (_14426 == 0.0f)) ? 0.0f : _14504), _14475, _12946);
                                        float _14521 = mad(mad(_14503, _14396, (_14505 || (_14422 == 0.0f)) ? 0.0f : _14509), _14475, _12942);
                                        float _14522 = mad(mad(_14503, _14386, (_14505 || (_14431 == 0.0f)) ? 0.0f : _14513), _14475, _12951);
                                        precise float _14523 = _14520 * _14520;
                                        bool _14524 = _14520 == 0.0f;
                                        float _14528 = rsqrt(mad(_14522, _14522, mad(_14521, _14521, _14524 ? 0.0f : _14523)));
                                        precise float _14529 = _14520 * _14528;
                                        bool _14530 = _14528 == 0.0f;
                                        precise float _14534 = _14521 * _14528;
                                        precise float _14539 = _14522 * _14528;
                                        _24792 = _14397;
                                        _24793 = _14387;
                                        _24794 = _14382;
                                        _24795 = _14356;
                                        _24796 = _14358;
                                        _24797 = _14360;
                                        _24798 = asuint(((_14521 == 0.0f) || _14530) ? 0.0f : _14534);
                                        _24799 = asuint((_14524 || _14530) ? 0.0f : _14529);
                                        _24800 = asuint(((_14522 == 0.0f) || _14530) ? 0.0f : _14539);
                                        _24801 = _14423;
                                        _24802 = _14432;
                                        _24803 = _14427;
                                    }
                                    else
                                    {
                                        _24792 = _14397;
                                        _24793 = _14387;
                                        _24794 = _14382;
                                        _24795 = _14356;
                                        _24796 = _14358;
                                        _24797 = _14360;
                                        _24798 = _12943;
                                        _24799 = _12947;
                                        _24800 = _12952;
                                        _24801 = _14423;
                                        _24802 = _14432;
                                        _24803 = _14427;
                                    }
                                    _14544 = _24792;
                                    _14545 = _24793;
                                    _14546 = _24794;
                                    _14547 = _24795;
                                    _14548 = _24796;
                                    _14549 = _24797;
                                    _14550 = _24798;
                                    _14551 = _24799;
                                    _14552 = _24800;
                                    _14553 = _24801;
                                    _14554 = _24802;
                                    _14555 = _24803;
                                }
                                else
                                {
                                    _14544 = 1065353216u;
                                    _14545 = 0u;
                                    _14546 = 0u;
                                    _14547 = 0u;
                                    _14548 = 0u;
                                    _14549 = 1065353216u;
                                    _14550 = _12943;
                                    _14551 = _12947;
                                    _14552 = _12952;
                                    _14553 = 0u;
                                    _14554 = 0u;
                                    _14555 = 1065353216u;
                                }
                                float _14556 = asfloat(_14551);
                                precise float _14557 = _13985 - _14556;
                                float _14559 = asfloat(_14550);
                                precise float _14560 = asfloat(_14221) - _14559;
                                float _14561 = asfloat(_14552);
                                precise float _14562 = _13990 - _14561;
                                float _14563 = asfloat(_14299);
                                float _14565 = asfloat(_14227);
                                float _14566 = mad(_14557, _14565, _14556);
                                float _14567 = mad(_14560, _14565, _14559);
                                float _14568 = mad(_14562, _14565, _14561);
                                precise float _14570 = _14566 * _14566;
                                bool _14571 = _14566 == 0.0f;
                                float _14575 = rsqrt(mad(_14568, _14568, mad(_14567, _14567, _14571 ? 0.0f : _14570)));
                                precise float _14576 = _14575 * _14567;
                                bool _14577 = _14575 == 0.0f;
                                precise float _14582 = _14575 * _14566;
                                precise float _14586 = _14575 * _14568;
                                uint _14746;
                                uint _14747;
                                uint _14748;
                                uint _14749;
                                uint _14750;
                                uint _14751;
                                uint _14752;
                                if ((0.01960784383118152618408203125f < _14563) ? (!_14300) : true)
                                {
                                    _14746 = _14299;
                                    _14747 = _14545;
                                    _14748 = 1u | _14222;
                                    _14749 = _14547;
                                    _14750 = _12943;
                                    _14751 = _12947;
                                    _14752 = _12952;
                                }
                                else
                                {
                                    float _14594 = mad(asfloat(_14224), 2.0f, -1.0f);
                                    float _14596 = mad(asfloat(_14223), 2.0f, -1.0f);
                                    uint _14605 = asuint(asfloat(table_lists.Load<uint>((min((((_164 + 2112u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                                    bool _14607 = (_14605 >> 31u) != 0u;
                                    uint _14611 = min((_14607 ? HEAP_VIEW_SLOT : _14605), NULL_SLOT);
                                    uint _14615 = min(((_14607 ? (_14605 << 4u) : 0u) + 80u), 2147483584u) >> 2u;
                                    float3 _14625 = asfloat(uint3(heap_ByteAddressBuffer(_14611).Load<uint>(_14615 * 4 + 0), heap_ByteAddressBuffer(_14611).Load<uint>((_14615 + 1u) * 4 + 0), heap_ByteAddressBuffer(_14611).Load<uint>((_14615 + 2u) * 4 + 0)));
                                    float _14626 = _14625.x;
                                    float _14627 = _14625.y;
                                    float _14628 = _14625.z;
                                    precise float _14630 = _14594 * _14594;
                                    float _14633 = asfloat(_14546);
                                    precise float _14634 = _14633 * _14596;
                                    bool _14636 = _14596 == 0.0f;
                                    float _14639 = asfloat(_14544);
                                    precise float _14640 = _14639 * _14596;
                                    float _14646 = mad(asfloat(_14555), _14594, ((_14633 == 0.0f) || _14636) ? 0.0f : _14634);
                                    float _14647 = asfloat(_14545);
                                    precise float _14648 = _14647 * _14596;
                                    float _14653 = mad(asfloat(_14553), _14594, ((_14639 == 0.0f) || _14636) ? 0.0f : _14640);
                                    float _14654 = sqrt(mad(_14596, _14596, (_14594 == 0.0f) ? 0.0f : _14630));
                                    precise float _14655 = _14646 * _14646;
                                    float _14659 = mad(asfloat(_14554), _14594, ((_14647 == 0.0f) || _14636) ? 0.0f : _14648);
                                    precise float _14661 = _14626 * _14654;
                                    float _14668 = log2(clamp(((_14626 == 0.0f) || (_14654 == 0.0f)) ? 0.0f : _14661, 0.0f, 1.0f));
                                    float _14669 = rsqrt(mad(_14659, _14659, mad(_14653, _14653, (_14646 == 0.0f) ? 0.0f : _14655)));
                                    precise float _14670 = _14628 * _14668;
                                    precise float _14675 = (-0.0f) - _14646;
                                    float _14676 = asfloat(_14548);
                                    precise float _14677 = (-0.0f) - _14676;
                                    float _14678 = mad(_14675, _14669, _14677);
                                    precise float _14681 = (-0.0f) - _14653;
                                    float _14682 = asfloat(_14547);
                                    precise float _14683 = (-0.0f) - _14682;
                                    float _14684 = mad(_14681, _14669, _14683);
                                    precise float _14685 = (-0.0f) - _14659;
                                    float _14686 = asfloat(_14549);
                                    precise float _14687 = (-0.0f) - _14686;
                                    float _14688 = mad(_14685, _14669, _14687);
                                    precise float _14689 = _14627 * _14678;
                                    bool _14690 = _14627 == 0.0f;
                                    precise float _14695 = _14627 * _14684;
                                    precise float _14700 = _14627 * _14688;
                                    precise float _14705 = (-0.0f) - exp2(((_14628 == 0.0f) || (_14668 == 0.0f)) ? 0.0f : _14670);
                                    float _14706 = mad(_14705, (_14690 || (_14678 == 0.0f)) ? 0.0f : _14689, mad(_14627, _14678, _14676));
                                    float _14707 = mad(_14705, (_14690 || (_14684 == 0.0f)) ? 0.0f : _14695, mad(_14627, _14684, _14682));
                                    float _14709 = mad(_14705, (_14690 || (_14688 == 0.0f)) ? 0.0f : _14700, mad(_14627, _14688, _14686));
                                    precise float _14710 = _14706 * _14706;
                                    float _14715 = rsqrt(mad(_14709, _14709, mad(_14707, _14707, (_14706 == 0.0f) ? 0.0f : _14710)));
                                    precise float _14716 = (-0.0f) - _12946;
                                    precise float _14718 = (-0.0f) - _12942;
                                    float _14721 = mad(mad(_14706, _14715, _14716), _14563, _12946);
                                    float _14722 = mad(mad(_14707, _14715, _14718), _14563, _12942);
                                    float _14723 = mad(mad(_14709, _14715, _12974), _14563, _12951);
                                    precise float _14724 = _14721 * _14721;
                                    bool _14725 = _14721 == 0.0f;
                                    float _14729 = rsqrt(mad(_14723, _14723, mad(_14722, _14722, _14725 ? 0.0f : _14724)));
                                    precise float _14731 = _14722 * _14729;
                                    bool _14733 = _14729 == 0.0f;
                                    precise float _14737 = _14721 * _14729;
                                    precise float _14741 = _14723 * _14729;
                                    _14746 = asuint(_14729);
                                    _14747 = asuint(_14678);
                                    _14748 = 2053u | _14222;
                                    _14749 = asuint(_14707);
                                    _14750 = asuint(((_14722 == 0.0f) || _14733) ? 0.0f : _14731);
                                    _14751 = asuint((_14725 || _14733) ? 0.0f : _14737);
                                    _14752 = asuint(((_14723 == 0.0f) || _14733) ? 0.0f : _14741);
                                }
                                _24778 = asuint((_14577 || (_14567 == 0.0f)) ? 0.0f : _14576);
                                _24779 = _14748;
                                _24781 = (uint((_12831 == 0.0f) ? 0.0f : _14259) >> 6u) & 1u;
                                _24782 = _14746;
                                _24783 = asuint(asfloat(heap_ByteAddressBuffer(_14270).Load<uint>((min(((_14280 < _14279) ? 1500u : _14280), 2147483584u) >> 2u) * 4 + 0)));
                                _24784 = _14227;
                                _24785 = asuint((_14577 || (_14568 == 0.0f)) ? 0.0f : _14586);
                                _24786 = asuint((_14577 || _14571) ? 0.0f : _14582);
                                _24787 = _14747;
                                _24788 = _14749;
                                _24789 = _14750;
                                _24790 = _14751;
                                _24791 = _14752;
                            }
                            else
                            {
                                _24778 = _14221;
                                _24779 = _14222;
                                _24781 = 0u;
                                _24782 = _12832;
                                _24783 = 0u;
                                _24784 = 0u;
                                _24785 = _13991;
                                _24786 = _13986;
                                _24787 = _14022;
                                _24788 = _14254;
                                _24789 = _12943;
                                _24790 = _12947;
                                _24791 = _12952;
                            }
                            _14766 = _24778;
                            _14767 = _24779;
                            _14768 = 0u;
                            _14769 = _24781;
                            _14770 = _24782;
                            _14771 = _24783;
                            _14772 = _24784;
                            _14773 = _24785;
                            _14774 = _24786;
                            _14775 = _24787;
                            _14776 = _24788;
                            _14777 = _24789;
                            _14778 = _24790;
                            _14779 = _24791;
                        }
                        else
                        {
                            _14766 = _14221;
                            _14767 = _14222;
                            _14768 = _14223;
                            _14769 = _14250;
                            _14770 = _12832;
                            _14771 = _14225;
                            _14772 = _14226;
                            _14773 = _13991;
                            _14774 = _13986;
                            _14775 = _14022;
                            _14776 = asuint(_14026);
                            _14777 = _12943;
                            _14778 = _12947;
                            _14779 = _12952;
                        }
                        uint _14838;
                        uint _14839;
                        uint _14840;
                        uint _14841;
                        uint _14842;
                        uint _14843;
                        uint _14844;
                        uint _14845;
                        uint _14846;
                        uint _14847;
                        uint _14848;
                        if (_14252)
                        {
                            _14838 = _14766;
                            _14839 = _14767;
                            _14840 = _14768;
                            _14841 = _14769;
                            _14842 = _14771;
                            _14843 = _14772;
                            _14844 = _14773;
                            _14845 = _14774;
                            _14846 = _14777;
                            _14847 = _14778;
                            _14848 = _14779;
                        }
                        else
                        {
                            float _14780 = asfloat(_14775);
                            precise float _14781 = 255.0f * _14780;
                            uint _14784 = 16u | _14767;
                            uint _14785 = uint((_14780 == 0.0f) ? 0.0f : _14781);
                            uint _14787 = 127u & _14785;
                            uint _14789 = (_14785 & 128u) | _14249;
                            bool _14790 = 0u != _14789;
                            float _14791 = asfloat(_14770);
                            precise float _14792 = 255.0f * _14791;
                            uint _14802 = _14790 ? (((_14790 ? uint(asfloat(_14790 ? asuint((_14791 == 0.0f) ? 0.0f : _14792) : _14789)) : _14789) >> 6u) & 1u) : 0u;
                            uint _24767;
                            uint _24768;
                            uint _24769;
                            uint _24770;
                            uint _24771;
                            uint _24772;
                            uint _24773;
                            uint _24774;
                            uint _24775;
                            uint _24776;
                            uint _24777;
                            if (_14251)
                            {
                                precise float _14804 = asfloat(_14774) - _12946;
                                precise float _14806 = asfloat(_14766) - _12942;
                                precise float _14808 = asfloat(_14773) - _12951;
                                float _14809 = asfloat(_14251 ? _14227 : 0u);
                                float _14810 = mad(_14809, _14804, _12946);
                                float _14811 = mad(_14809, _14806, _12942);
                                float _14812 = mad(_14809, _14808, _12951);
                                precise float _14813 = _14810 * _14810;
                                bool _14814 = _14810 == 0.0f;
                                float _14818 = rsqrt(mad(_14812, _14812, mad(_14811, _14811, _14814 ? 0.0f : _14813)));
                                precise float _14819 = _14818 * _14811;
                                bool _14820 = _14818 == 0.0f;
                                precise float _14825 = _14818 * _14810;
                                precise float _14829 = _14818 * _14812;
                                _24767 = asuint((_14820 || (_14811 == 0.0f)) ? 0.0f : _14819);
                                _24768 = _14784;
                                _24769 = _14776;
                                _24770 = _14802;
                                _24771 = _14787;
                                _24772 = _14227;
                                _24773 = asuint((_14820 || (_14812 == 0.0f)) ? 0.0f : _14829);
                                _24774 = asuint((_14820 || _14814) ? 0.0f : _14825);
                                _24775 = _12943;
                                _24776 = _12947;
                                _24777 = _12952;
                            }
                            else
                            {
                                _24767 = _14766;
                                _24768 = _14784;
                                _24769 = _14776;
                                _24770 = _14802;
                                _24771 = _14787;
                                _24772 = 0u;
                                _24773 = _14773;
                                _24774 = _14774;
                                _24775 = _12943;
                                _24776 = _12947;
                                _24777 = _12952;
                            }
                            _14838 = _24767;
                            _14839 = _24768;
                            _14840 = _24769;
                            _14841 = _24770;
                            _14842 = _24771;
                            _14843 = _24772;
                            _14844 = _24773;
                            _14845 = _24774;
                            _14846 = _24775;
                            _14847 = _24776;
                            _14848 = _24777;
                        }
                        uint _24755;
                        uint _24757;
                        uint _24759;
                        uint _24761;
                        uint _24763;
                        uint _24765;
                        if ((0u != _14841) ? (!(0u != ((_14839 & 1024u) | _14249))) : true)
                        {
                            _24755 = _14839;
                            _24757 = _14842;
                            _24759 = _14840;
                            _24761 = _14846;
                            _24763 = _14847;
                            _24765 = _14848;
                        }
                        else
                        {
                            float _14856 = asfloat(_14847);
                            precise float _14857 = asfloat(_14845) - _14856;
                            float _14859 = asfloat(_14846);
                            precise float _14860 = asfloat(_14838) - _14859;
                            float _14862 = asfloat(_14848);
                            precise float _14863 = asfloat(_14844) - _14862;
                            float _14864 = asfloat(_14843);
                            float _14865 = mad(_14864, _14857, _14856);
                            float _14866 = mad(_14864, _14860, _14859);
                            float _14867 = mad(_14864, _14863, _14862);
                            precise float _14868 = _14865 * _14865;
                            bool _14869 = _14865 == 0.0f;
                            float _14873 = rsqrt(mad(_14867, _14867, mad(_14866, _14866, _14869 ? 0.0f : _14868)));
                            precise float _14874 = _14873 * _14866;
                            bool _14875 = _14873 == 0.0f;
                            precise float _14880 = _14873 * _14865;
                            precise float _14884 = _14873 * _14867;
                            _24755 = _14839;
                            _24757 = _14842;
                            _24759 = _14840;
                            _24761 = asuint((_14875 || (_14866 == 0.0f)) ? 0.0f : _14874);
                            _24763 = asuint((_14875 || _14869) ? 0.0f : _14880);
                            _24765 = asuint((_14875 || (_14867 == 0.0f)) ? 0.0f : _14884);
                        }
                        _24756 = _24755;
                        _24758 = _24757;
                        _24760 = _24759;
                        _24762 = _24761;
                        _24764 = _24763;
                        _24766 = _24765;
                    }
                    _14895 = _24756;
                    _14896 = _24758;
                    _14897 = _24760;
                    _14898 = _24762;
                    _14899 = _24764;
                    _14900 = _24766;
                }
                else
                {
                    _14895 = _13618;
                    _14896 = 0u;
                    _14897 = _13471;
                    _14898 = _12943;
                    _14899 = _12947;
                    _14900 = _12952;
                }
                precise float _14901 = _13242.x - _13244;
                float _14902 = mad(_14901, _13272, _13244);
                uint _14933;
                if (_13284)
                {
                    uint _14908 = asuint(asfloat(table_lists.Load<uint>((_169 >> 2u) * 4 + 0)));
                    bool _14910 = (_14908 >> 31u) != 0u;
                    uint _14914 = min((_14910 ? HEAP_VIEW_SLOT : _14908), NULL_SLOT);
                    uint _14918 = min(((_14910 ? (_14908 << 4u) : 0u) + 192u), 2147483584u) >> 2u;
                    float2 _14925 = asfloat(uint2(heap_ByteAddressBuffer(_14914).Load<uint>(_14918 * 4 + 0), heap_ByteAddressBuffer(_14914).Load<uint>((_14918 + 1u) * 4 + 0)));
                    float _14927 = _14925.y;
                    precise float _14928 = _14925.x - _14927;
                    precise float _14929 = _14927 - _14902;
                    _14933 = asuint(mad(mad(_14928, _13272, _14929), _13283, _14902));
                }
                else
                {
                    _14933 = asuint(_14902);
                }
                precise float _14934 = _13575 * _12946;
                bool _14935 = _13575 == 0.0f;
                float _14938 = asfloat(_14897);
                float _14941 = mad(_13564, _12951, mad(_13562, _12942, (_14935 || _12955) ? 0.0f : _14934));
                uint _19770;
                uint _19771;
                uint _19772;
                uint _19773;
                uint _19774;
                bool _24536;
                bool _25135;
                if (countbits(WaveActiveBallot((0.0f == _14938) ? (!(0.0f >= _14941)) : true).x) != 0u)
                {
                    uint _14960 = asuint(heap_Texture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((_290 >> 2u) * 4 + 0))), NULL_SLOT)).Load(int3(uint2(_248, _249), 0u)).y);
                    float _14961 = asfloat(_14899);
                    precise float _14962 = _13999 * _14961;
                    bool _14968 = 0.0f < _14938;
                    float _14973 = mad(((_13965 == 0.0f) || _13994) ? 0.0f : _14001, asfloat(_14900), mad(((_13961 == 0.0f) || _13994) ? 0.0f : _13992, asfloat(_14898), ((_13999 == 0.0f) || (_14961 == 0.0f)) ? 0.0f : _14962));
                    precise float _14974 = _14973 * _14973;
                    float _14976 = (_14973 == 0.0f) ? 0.0f : _14974;
                    uint _14981 = asuint(asfloat(table_lists.Load<uint>((_13498 >> 2u) * 4 + 0)));
                    bool _14983 = (_14981 >> 31u) != 0u;
                    uint _14987 = min((_14983 ? HEAP_VIEW_SLOT : _14981), NULL_SLOT);
                    uint _14991 = min(((_14983 ? (_14981 << 4u) : 0u) + 256u), 2147483584u) >> 2u;
                    float2 _14998 = asfloat(uint2(heap_ByteAddressBuffer(_14987).Load<uint>(_14991 * 4 + 0), heap_ByteAddressBuffer(_14987).Load<uint>((_14991 + 1u) * 4 + 0)));
                    float _14999 = _14998.x;
                    precise float _15001 = (-0.0f) - _14976;
                    float _15003 = clamp(mad(_15001, _14976, 1.0f), 0.0f, 1.0f);
                    uint _15004 = 7u & _14960;
                    bool _15006 = 5u != _15004;
                    bool _15010 = 1u == (3u & _14960);
                    precise float _15011 = 0.0024999999441206455230712890625f * _12848;
                    float _15014 = asfloat((_14968 && ((0u == (3104u & _14895)) && _15006)) ? 1000593162u : 981668463u);
                    float _15015 = mad((_13353 == 0.0f) ? 0.0f : _13359, _15014, _15014);
                    uint _15016 = _15010 ? 0u : asuint(_12851 ? 0.0f : _15011);
                    precise float _15017 = _15015 * _15003;
                    float _15021 = ((_15015 == 0.0f) || (_15003 == 0.0f)) ? 0.0f : _15017;
                    uint _15022 = asuint(_15021);
                    float _15030 = (((_15022 | _15016) & 2147483647u) == 0u) ? asfloat(_15022 & _15016) : max(_15021, asfloat(_15016));
                    uint _15031 = _13284 ? 16u : 32u;
                    uint _15033 = asuint(mad(_15030, _12942, _12931));
                    uint _15035 = asuint(mad(_15030, _12946, _12921));
                    uint _15037 = asuint(mad(_15030, _12951, _12853));
                    uint _15152;
                    if (_14999 <= _12848)
                    {
                        uint _15043 = asuint(asfloat(table_lists.Load<uint>((_12674 >> 2u) * 4 + 0)));
                        uint _15044 = min(_15043, NULL_SLOT);
                        uint _15053 = asuint(asfloat(view_shifts.Load<uint>((min((min(_15043, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                        uint _15054 = 1532u + _15053;
                        uint _15063 = 1536u + _15053;
                        uint _15074 = 1520u + _15053;
                        float _15083 = float(asuint(asfloat(heap_ByteAddressBuffer(_15044).Load<uint>((min(((_15054 < _15053) ? 1532u : _15054), 2147483584u) >> 2u) * 4 + 0))) + _248);
                        float _15084 = float(asuint(asfloat(heap_ByteAddressBuffer(_15044).Load<uint>((min(((_15063 < _15053) ? 1536u : _15063), 2147483584u) >> 2u) * 4 + 0))) + _249);
                        precise float _15085 = 0.3333333432674407958984375f * _15083;
                        float _15087 = (_15083 == 0.0f) ? 0.0f : _15085;
                        precise float _15088 = 0.3333333432674407958984375f * _15084;
                        float _15090 = (_15084 == 0.0f) ? 0.0f : _15088;
                        float _15091 = frac(_15087);
                        float _15093 = (_15091 >= 1.0f) ? 0.999999940395355224609375f : _15091;
                        precise float _15094 = (-0.0f) - _15087;
                        precise float _15096 = (-0.0f) - _15093;
                        float _15097 = (_15087 >= _15094) ? _15093 : _15096;
                        float _15098 = frac(_15090);
                        float _15100 = (_15098 >= 1.0f) ? 0.999999940395355224609375f : _15098;
                        precise float _15101 = (-0.0f) - _15090;
                        precise float _15103 = 3.0f * _15097;
                        precise float _15106 = (-0.0f) - _15100;
                        uint _15110 = asuint(asfloat(heap_ByteAddressBuffer(_15044).Load<uint>((min(((_15074 < _15053) ? 1520u : _15074), 2147483584u) >> 2u) * 4 + 0))) + uint(int(mad(9.0f, (_15090 >= _15101) ? _15100 : _15106, (_15097 == 0.0f) ? 0.0f : _15103)));
                        uint _15115 = uint((954437177ull * uint64_t(_15110)) >> 32ull) >> 1u;
                        uint _15118 = _15110 - ((_15115 << 3u) + _15115);
                        bool _15119 = 0u != _15118;
                        float _15133 = asfloat(_15119 ? asuint(float((_15119 ? ((407331666u >> ((_15119 ? (28u & (_15119 ? ((_15118 << 2u) + 28u) : 1063675494u)) : 1063675494u) & 31u)) & 15u) : 1063675494u) & 255u)) : 1063675494u);
                        precise float _15134 = 0.100000001490116119384765625f * _15133;
                        precise float _15139 = _14998.y - _14999;
                        precise float _15140 = _12848 - _14999;
                        precise float _15141 = 1.0f / _15139;
                        precise float _15142 = _15140 * _15141;
                        _15152 = ((asfloat(_15119 ? asuint((_15133 == 0.0f) ? 0.0f : _15134) : 1063675494u) > clamp(((_15140 == 0.0f) || (_15141 == 0.0f)) ? 0.0f : _15142, 0.0f, 1.0f)) ? 0u : 128u) | _15031;
                    }
                    else
                    {
                        _15152 = _15031;
                    }
                    bool _15153 = 0.0f > _14941;
                    uint _15297;
                    uint _15298;
                    uint _15299;
                    if (_14968 ? (_15006 ? (!_15153) : true) : true)
                    {
                        _15297 = _15033;
                        _15298 = _15035;
                        _15299 = _15037;
                    }
                    else
                    {
                        uint _15226;
                        if (0u == _15004)
                        {
                            uint _15166 = asuint(asfloat(table_lists.Load<uint>((min((((_164 + 608u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                            uint _15167 = min(_15166, NULL_SLOT);
                            uint _15176 = asuint(asfloat(view_shifts.Load<uint>((min((min(_15166, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                            uint _15178 = (((uint((_12834 == 0.0f) ? 0.0f : _13489) << 8u) | uint((_12833 == 0.0f) ? 0.0f : _13486)) * 48u) + 12u;
                            uint _15179 = _15178 + _15176;
                            uint _15196 = asuint(asfloat(table_lists.Load<uint>((min((((_164 + 96u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                            uint _15197 = min(_15196, NULL_SLOT);
                            uint _15206 = asuint(asfloat(view_shifts.Load<uint>((min((min(_15196, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                            uint _15209 = ((asuint(asfloat(heap_ByteAddressBuffer(_15167).Load<uint>((min(((_15179 < _15176) ? _15178 : _15179), 2147483584u) >> 2u) * 4 + 0))) >> 16u) * 32u) + 24u;
                            uint _15210 = _15209 + _15206;
                            _15226 = (_14968 && (_15006 && (_15153 && (1u == (1u & (asuint(asfloat(heap_ByteAddressBuffer(_15197).Load<uint>((min(((_15210 < _15206) ? _15209 : _15210), 2147483584u) >> 2u) * 4 + 0))) >> 20u)))))) ? 4294967295u : 0u;
                        }
                        else
                        {
                            _15226 = 0u;
                        }
                        uint _24752;
                        uint _24753;
                        uint _24754;
                        if (4294967295u == _15226)
                        {
                            _24752 = _15033;
                            _24753 = _15035;
                            _24754 = _15037;
                        }
                        else
                        {
                            uint _15288;
                            if (0u != _14896)
                            {
                                uint _15238 = asuint(asfloat(table_lists.Load<uint>((min((((_164 + 640u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                                uint _15239 = min(_15238, NULL_SLOT);
                                uint _15248 = asuint(asfloat(view_shifts.Load<uint>((min((min(_15238, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                                precise float _15249 = 1.0f - _14938;
                                float _15250 = log2(_15249);
                                uint _15251 = _14896 * 48u;
                                uint _15252 = _15251 + 36u;
                                uint _15253 = _15252 + _15248;
                                float _15260 = asfloat(heap_ByteAddressBuffer(_15239).Load<uint>((min(((_15253 < _15248) ? _15252 : _15253), 2147483584u) >> 2u) * 4 + 0));
                                uint _15261 = _15251 + 40u;
                                uint _15262 = _15261 + _15248;
                                float _15269 = asfloat(heap_ByteAddressBuffer(_15239).Load<uint>((min(((_15262 < _15248) ? _15261 : _15262), 2147483584u) >> 2u) * 4 + 0));
                                uint _15270 = _15251 + 44u;
                                uint _15271 = _15270 + _15248;
                                precise float _15279 = _15250 * _15260;
                                precise float _15284 = asfloat(heap_ByteAddressBuffer(_15239).Load<uint>((min(((_15271 < _15248) ? _15270 : _15271), 2147483584u) >> 2u) * 4 + 0)) - _15269;
                                _15288 = asuint(mad(exp2(((_15250 == 0.0f) || (_15260 == 0.0f)) ? 0.0f : _15279), _15284, _15269));
                            }
                            else
                            {
                                _15288 = _15010 ? 1022739087u : 1036831949u;
                            }
                            precise float _15290 = (-0.0f) - asfloat(_15288);
                            _24752 = asuint(mad(_15290, _12942, _12931));
                            _24753 = asuint(mad(_15290, _12946, _12921));
                            _24754 = asuint(mad(_15290, _12951, _12853));
                        }
                        _15297 = _24752;
                        _15298 = _24753;
                        _15299 = _24754;
                    }
                    uint _15303 = min((((_164 + 256u) >> 5u) << 2u), 2147483584u);
                    float _15304 = abs(_14941);
                    uint _15306 = asuint(_15304);
                    float _15313 = asfloat(_12953 ? asuint(mad(0.5f, asfloat(_12953 ? asuint(((_12991 & 2147483647u) == 0u) ? asfloat(_12991) : min(_12987, _12988)) : asuint(_12936)), asfloat(_12953 ? asuint((_13017 == 0.0f) ? 0.0f : _13018) : 0u))) : 0u);
                    precise float _15314 = _15313 + _12299;
                    uint _15315 = asuint(_15314);
                    precise float _15316 = 8.5f + _15313;
                    precise float _15317 = 1.0f / ((((1036831949u | _15306) & 2147483647u) == 0u) ? asfloat(1036831949u & _15306) : max(0.100000001490116119384765625f, _15304));
                    uint4 _15325 = WaveActiveBallot(true);
                    precise float _15328 = (-140.0f) + _12848;
                    uint _15329 = 516u | _15152;
                    uint _15336 = countbits((WaveGetLaneIndex() >= 32u) ? 4294967295u : ((1u << (WaveGetLaneIndex() & 31u)) - 1u));
                    precise float _15337 = 0.01666666753590106964111328125f * _15328;
                    float _15340 = clamp((_15328 == 0.0f) ? 0.0f : _15337, 0.0f, 1.0f);
                    precise float _15342 = (-2.0f) * _15340;
                    precise float _15343 = _15342 + 3.0f;
                    uint _15344 = _270 & 65535u;
                    precise float _15345 = mad(0.20000000298023223876953125f, _15317, _15316) + ((((981668463u | _15315) & 2147483647u) == 0u) ? asfloat(981668463u & _15315) : max(0.001000000047497451305389404296875f, _15314));
                    uint _15351 = uint((uint64_t(_266) | (uint64_t(_15344) << 32ull)) >> 8ull);
                    precise float _15352 = _15340 * _15340;
                    float _15354 = (_15340 == 0.0f) ? 0.0f : _15352;
                    uint _15355 = WaveReadLaneAt(_15351, firstbitlow(_15325.x));
                    precise float _15356 = (-5.0f) * _15354;
                    uint64_t _15360 = uint64_t(_15355) << 8ull;
                    float _15364 = mad((_15354 == 0.0f) ? 0.0f : _15356, _15343, _15345);
                    uint _15365 = uint(_15360) | 48u;
                    uint _15370 = min(((_15365 >> 16u) | ((uint(_15360 >> 32ull) & 255u) << 16u)), 2097151u);
                    uint _15373 = min((_15370 << 3u), 2147483584u) >> 2u;
                    float2 _15380 = asfloat(uint2(0u, 0u));
                    uint _15383 = asuint(_15380.x);
                    uint _15393 = min((_271 + _15383), NULL_SLOT);
                    uint _15402 = 1u;
                    bool _15403 = int(_15402) > int(0u);
                    uint4 _15404 = WaveActiveBallot(_15403);
                    uint _15405 = _15404.x;
                    uint _18823;
                    uint _18824;
                    uint _18825;
                    uint _18826;
                    uint _18827;
                    uint _18828;
                    uint _18829;
                    bool _24538;
                    bool _25134;
                    if (_15403)
                    {
                        // site 1 (console E 0x7228, X 0x8110): the walk is a host ray query of scene0; the root load before
                        // it (header +48) is the constant 1. The header comment says what each value is.
                        {
                            float3 rq_origin = float3(asfloat(_15297), asfloat(_15298), asfloat(_15299));
                            float3 rq_direction = float3(_13562, _13575, _13564);
                            float rq_tmin = max(_15364, 0.0f);
                            float rq_tmax = asfloat(1166016512u);
                            bool rq_hit = false;
                            float rq_t = 0.0f;
                            float2 rq_bary = 0.0f.xx;
                            bool rq_front = false;
                            uint rq_count = 0u;
                            if ((rq_tmin < rq_tmax) && !isnan(_15364) && !any(isnan(rq_origin)) && !any(isnan(rq_direction)))
                            {
                                RayQuery<RAY_FLAG_ACCEPT_FIRST_HIT_AND_END_SEARCH | RAY_FLAG_SKIP_PROCEDURAL_PRIMITIVES> rq;
                                RayDesc rq_ray = { rq_origin, rq_tmin, rq_direction, rq_tmax };
                                rq.TraceRayInline(scene0, _15329, 0xA0u, rq_ray);
                                while (rq.Proceed())
                                {
                                    // the walk's stop (console 0x8034): the lane leaves where 65535u > its count of passes fails
                                    if (!(65535u > rq_count))
                                    {
                                        rq.Abort();
                                        break;
                                    }
                                    rq_count = rq_count + 1u;
                                    // a non-opaque candidate: the body decides; its commit ends the walk (accept-first)
                                    if ((rq.CandidateType() == CANDIDATE_NON_OPAQUE_TRIANGLE) && site1_commits(rq.CandidateTriangleRayT(),
                                        rq.CandidateInstanceID(), rq.CandidateInstanceContributionToHitGroupIndex(), rq.CandidateGeometryIndex(), _15303, _13562, _15297, _13575, _15298, _164, _13564, _15299, _64))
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
                            _18823 = rq_hit ? asuint(rq_t) : 1166016512u; // v25 CommittedTOrEntry
                            _18824 = rq_hit ? asuint(rq_bary.y) : 0u; // v26 BaryJ
                            _18825 = rq_hit ? asuint(rq_bary.x) : 0u; // v27 BaryI
                            _18826 = rq_hit ? 1u : 0u; // v28 Hit
                            _18827 = rq_hit ? 1u : 0u; // v31 Instance
                            _18828 = rq_count; // v32 count
                            _18829 = _14897; // the walk's scratch: its value at E
                            _25134 = _25131; // as at a walk left normally
                            _24538 = true; // as at a walk left normally
                        }
                    }
                    else
                    {
                        _18823 = 1166016512u;
                        _18824 = 0u;
                        _18825 = 0u;
                        _18826 = 0u;
                        _18827 = 0u;
                        _18828 = 0u;
                        _18829 = _14897;
                        _25134 = _25131;
                        _24538 = true;
                    }
                    uint _24632;
                    uint _24634;
                    uint _24636;
                    uint _24638;
                    uint _24640;
                    bool _25144;
                    if (_24538)
                    {
                        bool _18833 = 0u != _18826;
                        bool _18835 = 65534u < _18828;
                        bool _18836 = 0u != (_18833 ? ((4u > (4u & _18826)) ? 1u : 2u) : 0u);
                        uint _19106;
                        uint _19107;
                        uint _19108;
                        uint _19109;
                        uint _19110;
                        uint _19111;
                        if (_18835 ? false : (!_18836))
                        {
                            _19106 = 3296329728u;
                            _19107 = 0u;
                            _19108 = 0u;
                            _19109 = 0u;
                            _19110 = 0u;
                            _19111 = 0u;
                        }
                        else
                        {
                            uint64_t _18843 = uint64_t(_18827 >> 3u) << 6ull;
                            uint _18844 = uint(_18843);
                            uint _18847 = _18844 + (_266 & 4294967040u);
                            bool _18848 = _18847 < _18844;
                            bool _18854 = 0u != _18827;
                            uint _18855 = 52u | _18847;
                            uint _18858 = ((((_15344 & 255u) + uint(_18843 >> 32ull)) + uint(_18835 ? _18848 : (_18836 && _18848))) & 255u) << 16u;
                            uint _18860 = min(((_18855 >> 16u) | _18858), 2097151u);
                            uint _18863 = min((_18860 << 3u), 2147483584u) >> 2u;
                            float2 _18870 = asfloat(uint2(0u, 0u));
                            uint _18873 = asuint(_18870.x);
                            uint _18883 = min((_271 + _18873), NULL_SLOT);
                            uint _18890 = rt_contribution;
                            bool _18895 = _18854 ? (!_18833) : true;
                            bool _18897 = _18835 ? _18895 : (_18836 ? _18895 : true);
                            uint _18993;
                            if (_18897)
                            {
                                _18993 = 0u;
                            }
                            else
                            {
                                uint _18898 = 60u | _18847;
                                uint _18902 = min(((_18898 >> 16u) | _18858), 2097151u);
                                uint _18905 = min((_18902 << 3u), 2147483584u) >> 2u;
                                float2 _18912 = asfloat(uint2(0u, 0u));
                                uint _18915 = asuint(_18912.x);
                                uint _18925 = min((_271 + _18915), NULL_SLOT);
                                uint _18932 = 0u;
                                uint64_t _18936 = uint64_t(_18826 >> 3u) << 6ull;
                                uint64_t _18941 = uint64_t(asuint(asfloat(_18932))) << 8ull;
                                uint _18942 = uint(_18941);
                                uint _18945 = _18942 + uint(_18936);
                                bool _18948 = _18854 && (_18833 && (_18945 < _18942));
                                uint _18954 = 48u | _18945;
                                uint _18959 = min(((_18954 >> 16u) | ((((uint(_18941 >> 32ull) + uint(_18936 >> 32ull)) + uint(_18835 ? _18948 : (_18836 && _18948))) & 255u) << 16u)), 2097151u);
                                uint _18962 = min((_18959 << 3u), 2147483584u) >> 2u;
                                float2 _18969 = asfloat(uint2(0u, 0u));
                                uint _18972 = asuint(_18969.x);
                                uint _18982 = min((_271 + _18972), NULL_SLOT);
                                _18993 = asuint(asfloat((rt_geometry << 8u))) >> 8u;
                            }
                            uint _18994 = _18993 + (16383u & asuint(asfloat(_18890)));
                            uint _24643;
                            uint _24645;
                            uint _24646;
                            uint _24647;
                            uint _24648;
                            if (_18897)
                            {
                                _24643 = _18823;
                                _24645 = _18824;
                                _24646 = _18825;
                                _24647 = _18994;
                                _24648 = 4294967295u;
                            }
                            else
                            {
                                uint _18995 = 60u | _18847;
                                uint _18996 = 7u & _18826;
                                uint _19000 = min(((_18995 >> 16u) | _18858), 2097151u);
                                uint _19003 = min((_19000 << 3u), 2147483584u) >> 2u;
                                float2 _19010 = asfloat(uint2(0u, 0u));
                                uint _19013 = asuint(_19010.x);
                                uint _19023 = min((_271 + _19013), NULL_SLOT);
                                uint _19030 = 0u;
                                uint64_t _19037 = uint64_t(_18826 >> 3u) << 6ull;
                                bool _19042 = _18854 && (_18833 && (2u > _18996));
                                uint _19045 = (_18835 ? _19042 : (_18836 && _19042)) ? ((_18996 << 2u) + 52u) : 52u;
                                uint _19046 = _19045 + uint(_19037);
                                bool _19049 = _18854 && (_18833 && (_19046 < _19045));
                                uint64_t _19055 = uint64_t(asuint(asfloat(_19030))) << 8ull;
                                uint _19059 = _19046 + uint(_19055);
                                bool _19062 = _18854 && (_18833 && (_19059 < _19046));
                                uint _19072 = min(((_19059 >> 16u) | (((((uint(_19037 >> 32ull) + uint(_18835 ? _19049 : (_18836 && _19049))) + uint(_19055 >> 32ull)) + uint(_18835 ? _19062 : (_18836 && _19062))) & 255u) << 16u)), 2097151u);
                                uint _19075 = min((_19072 << 3u), 2147483584u) >> 2u;
                                float2 _19082 = asfloat(uint2(0u, 0u));
                                uint _19085 = asuint(_19082.x);
                                uint _19095 = min((_271 + _19085), NULL_SLOT);
                                _24643 = _18823;
                                _24645 = _18824;
                                _24646 = _18825;
                                _24647 = _18994;
                                _24648 = asuint(asfloat(rt_primitive));
                            }
                            _19106 = _24643;
                            _19107 = 4294967295u;
                            _19108 = _24645;
                            _19109 = _24646;
                            _19110 = _24647;
                            _19111 = _24648;
                        }
                        uint _24631;
                        uint _24633;
                        uint _24635;
                        uint _24637;
                        uint _24639;
                        if (4294967295u == _19107)
                        {
                            uint _19113 = _19110 * 116u;
                            uint _19114 = _19113 + 8u;
                            uint _19119 = asuint(asfloat(table_lists.Load<uint>((_15303 >> 2u) * 4 + 0)));
                            uint _19127 = asuint(asfloat(view_shifts.Load<uint>((min((min(_19119, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                            uint _19128 = _19114 + _19127;
                            uint _19131 = min(_19119, NULL_SLOT);
                            uint _19139 = _19113 + _19127;
                            uint _19152 = asuint(asfloat(table_lists.Load<uint>((_12674 >> 2u) * 4 + 0)));
                            uint _19153 = min(_19152, NULL_SLOT);
                            uint _19162 = asuint(asfloat(view_shifts.Load<uint>((min((min(_19152, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                            uint _19163 = 1808u + _19162;
                            uint _19762;
                            if (asuint(asfloat(heap_ByteAddressBuffer(_19153).Load<uint>((min(((_19163 < _19162) ? 1808u : _19163), 2147483584u) >> 2u) * 4 + 0))) == asuint(asfloat(heap_ByteAddressBuffer(_19131).Load<uint>((min(((_19128 < _19127) ? _19114 : _19128), 2147483584u) >> 2u) * 4 + 0))))
                            {
                                uint _19173 = _19113 + 4u;
                                uint _19178 = asuint(asfloat(table_lists.Load<uint>((_15303 >> 2u) * 4 + 0)));
                                uint _19186 = asuint(asfloat(view_shifts.Load<uint>((min((min(_19178, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                                uint _19187 = _19173 + _19186;
                                uint _19190 = min(_19178, NULL_SLOT);
                                uint _24642;
                                if (0u == (8u & asuint(asfloat(heap_ByteAddressBuffer(_19190).Load<uint>((min(((_19187 < _19186) ? _19173 : _19187), 2147483584u) >> 2u) * 4 + 0)))))
                                {
                                    uint _19200 = _19113 + 20u;
                                    uint _19205 = asuint(asfloat(table_lists.Load<uint>((_15303 >> 2u) * 4 + 0)));
                                    uint _19213 = asuint(asfloat(view_shifts.Load<uint>((min((min(_19205, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                                    uint _19214 = _19200 + _19213;
                                    uint _19217 = min(_19205, NULL_SLOT);
                                    uint _19224 = asuint(asfloat(heap_ByteAddressBuffer(_19217).Load<uint>((min(((_19214 < _19213) ? _19200 : _19214), 2147483584u) >> 2u) * 4 + 0)));
                                    bool _19225 = 0u == _19224;
                                    uint _19314;
                                    uint _19315;
                                    uint _19316;
                                    uint _19317;
                                    uint _19318;
                                    if (_19225)
                                    {
                                        uint _19226 = _19113 + 88u;
                                        uint _19231 = asuint(asfloat(table_lists.Load<uint>((_15303 >> 2u) * 4 + 0)));
                                        uint _19239 = asuint(asfloat(view_shifts.Load<uint>((min((min(_19231, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                                        uint _19240 = _19226 + _19239;
                                        uint _19243 = min(_19231, NULL_SLOT);
                                        uint _19250 = asuint(asfloat(heap_ByteAddressBuffer(_19243).Load<uint>((min(((_19240 < _19239) ? _19226 : _19240), 2147483584u) >> 2u) * 4 + 0)));
                                        uint _19253 = _19250 >> 9u;
                                        uint _19254 = _19250 >> 18u;
                                        float _19257 = float(510u & _19250);
                                        uint _19262 = 510u & _19254;
                                        float _19264 = float(510u & _19253);
                                        float _19267 = exp2(float(int((_19250 >> 27u) - 24u)));
                                        float _19268 = asfloat((1u == (1u & _19250)) ? 3212836864u : 1065353216u);
                                        precise float _19269 = _19268 * _19257;
                                        float _19273 = ((_19268 == 0.0f) || (_19257 == 0.0f)) ? 0.0f : _19269;
                                        float _19276 = float(_19262);
                                        float _19277 = asfloat((1u == (1u & _19253)) ? 3212836864u : 1065353216u);
                                        precise float _19278 = _19277 * _19264;
                                        float _19282 = ((_19277 == 0.0f) || (_19264 == 0.0f)) ? 0.0f : _19278;
                                        precise float _19284 = _19273 * _19267;
                                        bool _19286 = _19267 == 0.0f;
                                        float _19288 = ((_19273 == 0.0f) || _19286) ? 0.0f : _19284;
                                        precise float _19289 = _19282 * _19267;
                                        float _19292 = ((_19282 == 0.0f) || _19286) ? 0.0f : _19289;
                                        float _19293 = asfloat((1u == (1u & _19254)) ? 3212836864u : 1065353216u);
                                        precise float _19294 = _19293 * _19276;
                                        float _19298 = ((_19293 == 0.0f) || (_19276 == 0.0f)) ? 0.0f : _19294;
                                        precise float _19300 = _19288 * _19288;
                                        precise float _19303 = _19298 * _19267;
                                        float _19306 = ((_19298 == 0.0f) || _19286) ? 0.0f : _19303;
                                        float _19309 = mad(_19306, _19306, mad(_19292, _19292, (_19288 == 0.0f) ? 0.0f : _19300));
                                        _19314 = asuint(_19309);
                                        _19315 = asuint(_19306);
                                        _19316 = asuint(clamp(sqrt(_19309), 0.0f, 1.0f));
                                        _19317 = asuint(_19298);
                                        _19318 = _19262;
                                    }
                                    else
                                    {
                                        _19314 = _19108;
                                        _19315 = _19109;
                                        _19316 = 1065353216u;
                                        _19317 = _19224;
                                        _19318 = _18826;
                                    }
                                    uint _24641;
                                    if (_19225)
                                    {
                                        _24641 = _19316;
                                    }
                                    else
                                    {
                                        uint _19319 = _19113 + 12u;
                                        uint _19324 = asuint(asfloat(table_lists.Load<uint>((_15303 >> 2u) * 4 + 0)));
                                        uint _19332 = asuint(asfloat(view_shifts.Load<uint>((min((min(_19324, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                                        uint _19333 = _19319 + _19332;
                                        uint _19336 = min(_19324, NULL_SLOT);
                                        uint _19344 = _19113 + 24u;
                                        uint _19345 = _19344 + _19332;
                                        uint _19353 = asuint(asfloat(heap_ByteAddressBuffer(_19336).Load<uint>((min(((_19345 < _19332) ? _19344 : _19345), 2147483584u) >> 2u) * 4 + 0)));
                                        float _19354 = asfloat(_19315);
                                        precise float _19355 = 1.0f - _19354;
                                        float _19356 = asfloat(_19314);
                                        precise float _19357 = _19355 - _19356;
                                        uint _19358 = asuint(asfloat(heap_ByteAddressBuffer(_19336).Load<uint>((min(((_19333 < _19332) ? _19319 : _19333), 2147483584u) >> 2u) * 4 + 0))) << 5u;
                                        bool _19359 = int(0u) > int(_19353);
                                        uint _19508;
                                        uint _19509;
                                        uint _19510;
                                        uint _19511;
                                        uint _19512;
                                        if (_19359)
                                        {
                                            uint _19361 = min((_19358 >> 5u), TITLE_LIMIT);
                                            uint _19362 = min(_19361, NULL_SLOT);
                                            uint _19366 = min((min(_19361, 2097151u) << 2u), 2147483584u);
                                            uint _19373 = min(asuint(asfloat(view_shifts.Load<uint>((_19366 >> 2u) * 4 + 0))), 2147483584u) >> 2u;
                                            float2 _19380 = asfloat(uint2(heap_ByteAddressBuffer(NonUniformResourceIndex(_19362)).Load<uint>(_19373 * 4 + 0), heap_ByteAddressBuffer(NonUniformResourceIndex(_19362)).Load<uint>((_19373 + 1u) * 4 + 0)));
                                            uint _19387 = ((asuint(_19380.x) << 4u) & 2097136u) | 12u;
                                            uint _19389 = (_19111 << 2u) + _19387;
                                            uint _19394 = asuint(asfloat(view_shifts.Load<uint>((_19366 >> 2u) * 4 + 0)));
                                            uint _19395 = _19389 + _19394;
                                            uint _19403 = asuint(asfloat(heap_ByteAddressBuffer(NonUniformResourceIndex(_19362)).Load<uint>((min(((_19395 < _19394) ? _19389 : _19395), 2147483584u) >> 2u) * 4 + 0)));
                                            uint _19410 = asuint(asfloat(view_shifts.Load<uint>((_19366 >> 2u) * 4 + 0)));
                                            uint _19411 = 12u + (32752u & (_19403 >> 17u));
                                            uint _19412 = _19411 + _19410;
                                            uint _19416 = min(((_19412 < _19410) ? _19411 : _19412), 2147483584u) >> 2u;
                                            float2 _19423 = asfloat(uint2(heap_ByteAddressBuffer(NonUniformResourceIndex(_19362)).Load<uint>(_19416 * 4 + 0), heap_ByteAddressBuffer(NonUniformResourceIndex(_19362)).Load<uint>((_19416 + 1u) * 4 + 0)));
                                            uint _19437 = (_19387 + (asuint(_19380.y) << 2u)) + ((((asuint(_19423.x) << 2u) & 65536u) | (65535u & asuint(_19423.y))) << 1u);
                                            uint _19438 = _19437 + (254u & (_19403 << 1u));
                                            uint _19439 = 2147483644u & _19438;
                                            uint _19444 = asuint(asfloat(view_shifts.Load<uint>((_19366 >> 2u) * 4 + 0)));
                                            uint _19445 = _19439 + _19444;
                                            uint _19453 = asuint(asfloat(heap_ByteAddressBuffer(NonUniformResourceIndex(_19362)).Load<uint>((min(((_19445 < _19444) ? _19439 : _19445), 2147483584u) >> 2u) * 4 + 0)));
                                            uint _19459 = 1u & (_19438 >> 1u);
                                            uint _19460 = _19437 + (254u & (_19403 >> 6u));
                                            uint _19463 = 2147483644u & _19460;
                                            uint _19468 = asuint(asfloat(view_shifts.Load<uint>((_19366 >> 2u) * 4 + 0)));
                                            uint _19469 = _19463 + _19468;
                                            uint _19477 = asuint(asfloat(heap_ByteAddressBuffer(NonUniformResourceIndex(_19362)).Load<uint>((min(((_19469 < _19468) ? _19463 : _19469), 2147483584u) >> 2u) * 4 + 0)));
                                            uint _19484 = _19437 + (254u & (_19403 >> 13u));
                                            uint _19486 = 2147483644u & _19484;
                                            uint _19492 = asuint(asfloat(view_shifts.Load<uint>((_19366 >> 2u) * 4 + 0)));
                                            uint _19493 = _19486 + _19492;
                                            uint _19501 = asuint(asfloat(heap_ByteAddressBuffer(NonUniformResourceIndex(_19362)).Load<uint>((min(((_19493 < _19492) ? _19486 : _19493), 2147483584u) >> 2u) * 4 + 0)));
                                            uint _19505 = 1u & (_19484 >> 1u);
                                            _19508 = _19505;
                                            _19509 = _19459;
                                            _19510 = (1u == _19505) ? (_19501 >> 16u) : (65535u & _19501);
                                            _19511 = (1u == (1u & (_19460 >> 1u))) ? (_19477 >> 16u) : (65535u & _19477);
                                            _19512 = (1u == _19459) ? (_19453 >> 16u) : (65535u & _19453);
                                        }
                                        else
                                        {
                                            _19508 = _19358;
                                            _19509 = _19353;
                                            _19510 = _19318;
                                            _19511 = _19111;
                                            _19512 = 0u;
                                        }
                                        uint _19536;
                                        uint _19537;
                                        uint _19538;
                                        if (_19359)
                                        {
                                            _19536 = _19510;
                                            _19537 = _19511;
                                            _19538 = _19512;
                                        }
                                        else
                                        {
                                            uint _19516 = (2147483647u & _19509) + ((_19511 << 1u) + _19511);
                                            uint _19519 = min(min((_19508 >> 5u), TITLE_LIMIT), NULL_SLOT);
                                            _19536 = asuint(heap_Buffer_float4(NonUniformResourceIndex(_19519)).Load(min((2u + _19516), 134217727u)).x);
                                            _19537 = asuint(heap_Buffer_float4(NonUniformResourceIndex(_19519)).Load(min((1u + _19516), 134217727u)).x);
                                            _19538 = asuint(heap_Buffer_float4(NonUniformResourceIndex(_19519)).Load(min(_19516, 134217727u)).x);
                                        }
                                        uint _19539 = _19113 + 28u;
                                        uint _19544 = asuint(asfloat(table_lists.Load<uint>((_15303 >> 2u) * 4 + 0)));
                                        uint _19552 = asuint(asfloat(view_shifts.Load<uint>((min((min(_19544, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                                        uint _19553 = _19539 + _19552;
                                        uint _19556 = min(_19544, NULL_SLOT);
                                        uint _19559 = min(((_19553 < _19552) ? _19539 : _19553), 2147483584u) >> 2u;
                                        float2 _19566 = asfloat(uint2(heap_ByteAddressBuffer(_19556).Load<uint>(_19559 * 4 + 0), heap_ByteAddressBuffer(_19556).Load<uint>((_19559 + 1u) * 4 + 0)));
                                        uint _19568 = asuint(_19566.x);
                                        uint _19570 = asuint(_19566.y);
                                        uint _19577 = min(min(((_19317 << 5u) >> 5u), TITLE_LIMIT), NULL_SLOT);
                                        uint _19583 = asuint(heap_Buffer_float4(NonUniformResourceIndex(_19577)).Load(min((1u + ((_19538 + _19568) * _19570)), 134217727u)).x);
                                        uint _19586 = _19583 >> 9u;
                                        uint _19587 = _19583 >> 18u;
                                        float _19597 = float(510u & _19583);
                                        float _19599 = exp2(float(int((_19583 >> 27u) - 24u)));
                                        float _19601 = float(510u & _19586);
                                        float _19602 = float(510u & _19587);
                                        precise float _19604 = _19599 * _19357;
                                        float _19608 = ((_19599 == 0.0f) || (_19357 == 0.0f)) ? 0.0f : _19604;
                                        precise float _19611 = _19608 * _19597;
                                        bool _19612 = _19608 == 0.0f;
                                        float _19615 = (_19612 || (_19597 == 0.0f)) ? 0.0f : _19611;
                                        precise float _19616 = _19608 * _19601;
                                        float _19619 = (_19612 || (_19601 == 0.0f)) ? 0.0f : _19616;
                                        precise float _19621 = _19608 * _19602;
                                        float _19624 = (_19612 || (_19602 == 0.0f)) ? 0.0f : _19621;
                                        float _19625 = asfloat((1u == (1u & _19583)) ? 3212836864u : 1065353216u);
                                        precise float _19626 = _19615 * _19625;
                                        float _19631 = asfloat((1u == (1u & _19586)) ? 3212836864u : 1065353216u);
                                        precise float _19632 = _19619 * _19631;
                                        float _19637 = asfloat((1u == (1u & _19587)) ? 3212836864u : 1065353216u);
                                        precise float _19638 = _19624 * _19637;
                                        uint _19647 = asuint(heap_Buffer_float4(NonUniformResourceIndex(_19577)).Load(min((1u + ((_19537 + _19568) * _19570)), 134217727u)).x);
                                        uint _19650 = _19647 >> 18u;
                                        uint _19651 = _19647 >> 9u;
                                        float _19663 = exp2(float(int((_19647 >> 27u) - 24u)));
                                        float _19665 = float(510u & _19647);
                                        float _19666 = float(510u & _19651);
                                        float _19667 = float(510u & _19650);
                                        precise float _19669 = _19663 * _19354;
                                        float _19673 = ((_19663 == 0.0f) || (_19354 == 0.0f)) ? 0.0f : _19669;
                                        precise float _19676 = _19673 * _19665;
                                        bool _19677 = _19673 == 0.0f;
                                        precise float _19681 = _19673 * _19666;
                                        precise float _19686 = _19673 * _19667;
                                        uint _19699 = asuint(heap_Buffer_float4(NonUniformResourceIndex(_19577)).Load(min((1u + ((_19536 + _19568) * _19570)), 134217727u)).x);
                                        uint _19702 = _19699 >> 9u;
                                        uint _19703 = _19699 >> 18u;
                                        float _19706 = float(510u & _19699);
                                        float _19712 = float(510u & _19702);
                                        float _19715 = exp2(float(int((_19699 >> 27u) - 24u)));
                                        float _19717 = float(510u & _19703);
                                        precise float _19720 = _19715 * _19356;
                                        float _19724 = ((_19715 == 0.0f) || (_19356 == 0.0f)) ? 0.0f : _19720;
                                        precise float _19725 = _19724 * _19706;
                                        bool _19726 = _19724 == 0.0f;
                                        precise float _19730 = _19724 * _19712;
                                        precise float _19734 = _19724 * _19717;
                                        float _19739 = mad((_19726 || (_19706 == 0.0f)) ? 0.0f : _19725, asfloat((1u == (1u & _19699)) ? 3212836864u : 1065353216u), mad((_19677 || (_19665 == 0.0f)) ? 0.0f : _19676, asfloat((1u == (1u & _19647)) ? 3212836864u : 1065353216u), ((_19615 == 0.0f) || (_19625 == 0.0f)) ? 0.0f : _19626));
                                        float _19742 = mad((_19726 || (_19712 == 0.0f)) ? 0.0f : _19730, asfloat((1u == (1u & _19702)) ? 3212836864u : 1065353216u), mad((_19677 || (_19666 == 0.0f)) ? 0.0f : _19681, asfloat((1u == (1u & _19651)) ? 3212836864u : 1065353216u), ((_19619 == 0.0f) || (_19631 == 0.0f)) ? 0.0f : _19632));
                                        precise float _19743 = 20.0f * _19739;
                                        float _19745 = (_19739 == 0.0f) ? 0.0f : _19743;
                                        float _19747 = mad((_19726 || (_19717 == 0.0f)) ? 0.0f : _19734, asfloat((1u == (1u & _19703)) ? 3212836864u : 1065353216u), mad((_19677 || (_19667 == 0.0f)) ? 0.0f : _19686, asfloat((1u == (1u & _19650)) ? 3212836864u : 1065353216u), ((_19624 == 0.0f) || (_19637 == 0.0f)) ? 0.0f : _19638));
                                        precise float _19748 = 20.0f * _19742;
                                        float _19750 = (_19742 == 0.0f) ? 0.0f : _19748;
                                        precise float _19751 = _19745 * _19745;
                                        precise float _19754 = 20.0f * _19747;
                                        float _19756 = (_19747 == 0.0f) ? 0.0f : _19754;
                                        _24641 = asuint(clamp(sqrt(mad(_19756, _19756, mad(_19750, _19750, (_19745 == 0.0f) ? 0.0f : _19751))), 0.0f, 1.0f));
                                    }
                                    _24642 = _24641;
                                }
                                else
                                {
                                    _24642 = 1065353216u;
                                }
                                _19762 = _24642;
                            }
                            else
                            {
                                _19762 = 0u;
                            }
                            bool _19764 = 3u == (23u & asuint(asfloat(heap_ByteAddressBuffer(_19131).Load<uint>((min(((_19139 < _19127) ? _19113 : _19139), 2147483584u) >> 2u) * 4 + 0))));
                            _24631 = _19106;
                            _24633 = 0u;
                            _24635 = _19764 ? 0u : _19762;
                            _24637 = uint(_19764);
                            _24639 = _18829;
                        }
                        else
                        {
                            _24631 = _19106;
                            _24633 = 1065353216u;
                            _24635 = 0u;
                            _24637 = 0u;
                            _24639 = _18829;
                        }
                        _24632 = _24631;
                        _24634 = _24633;
                        _24636 = _24635;
                        _24638 = _24637;
                        _24640 = _24639;
                        _25144 = true;
                    }
                    else
                    {
                        _24632 = _189;
                        _24634 = _189;
                        _24636 = _189;
                        _24638 = _189;
                        _24640 = _189;
                        _25144 = false;
                    }
                    _19770 = _24632;
                    _19771 = _24634;
                    _19772 = _24636;
                    _19773 = _24638;
                    _19774 = _24640;
                    _25135 = _25134;
                    _24536 = _25144;
                }
                else
                {
                    _19770 = 0u;
                    _19771 = 0u;
                    _19772 = 0u;
                    _19773 = 0u;
                    _19774 = _14897;
                    _25135 = _25131;
                    _24536 = true;
                }
                if (_24536)
                {
                    float _19775 = asfloat(_14933);
                    precise float _19776 = 0.15915493667125701904296875f * _19775;
                    bool _19777 = 0u != _19773;
                    precise float _19779 = (-0.0f) - trunc(_19776);
                    float _19780 = mad(_19775, 0.15915493667125701904296875f, _19779);
                    uint4 _19781 = WaveActiveBallot(_19777);
                    precise float _19788 = _19780 - round(_19780);
                    float _19790 = (_19780 == 0.0f) ? _19780 : _19788;
                    precise float _19791 = _19790 * 6.283185482025146484375f;
                    float _19793 = abs(_19790);
                    precise float _19799 = 1.0f / ((_19793 == 0.25f) ? 0.0f : cos(_19791));
                    precise float _19800 = ((_19793 == 0.5f) ? 0.0f : sin(_19791)) * _19799;
                    float _19801 = asfloat(_19770);
                    precise float _19802 = _19800 * _19801;
                    float _19806 = ((_19800 == 0.0f) || (_19801 == 0.0f)) ? 0.0f : _19802;
                    uint _19807 = asuint(_19806);
                    uint _19841;
                    if (asfloat(_19772) <= ((((1028443341u | _19807) & 2147483647u) == 0u) ? asfloat(1028443341u & _19807) : max(0.0500000007450580596923828125f, _19806)))
                    {
                        uint _19821 = asuint(asfloat(table_lists.Load<uint>((_169 >> 2u) * 4 + 0)));
                        bool _19823 = (_19821 >> 31u) != 0u;
                        uint _19827 = min((_19823 ? HEAP_VIEW_SLOT : _19821), NULL_SLOT);
                        _19841 = (asuint(asfloat(uint2(_189, heap_ByteAddressBuffer(_19827).Load<uint>(((min(((_19823 ? (_19821 << 4u) : 0u) + 208u), 2147483584u) >> 2u) + 1u) * 4 + 0))).y) != 0u) ? 4294967295u : 0u;
                    }
                    else
                    {
                        _19841 = 4294967295u;
                    }
                    float4 _19850 = heap_Texture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((_12662 >> 2u) * 4 + 0))), NULL_SLOT)).Load(int3(uint2(_248, _249), 0u));
                    float _19852 = _19850.y;
                    float _19853 = _19850.z;
                    float _19854 = _19850.w;
                    uint _19859 = asuint(asfloat(table_lists.Load<uint>((_139 >> 2u) * 4 + 0)));
                    uint _19867 = asuint(asfloat(view_shifts.Load<uint>((min((min(_19859, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                    uint _19868 = 28u + _19867;
                    uint _19871 = min(_19859, NULL_SLOT);
                    uint _19874 = min(((_19868 < _19867) ? 28u : _19868), 2147483584u) >> 2u;
                    float3 _19884 = asfloat(uint3(heap_ByteAddressBuffer(_19871).Load<uint>(_19874 * 4 + 0), heap_ByteAddressBuffer(_19871).Load<uint>((_19874 + 1u) * 4 + 0), heap_ByteAddressBuffer(_19871).Load<uint>((_19874 + 2u) * 4 + 0)));
                    float _19885 = _19884.x;
                    float _19886 = _19884.y;
                    float _19887 = _19884.z;
                    uint _19888 = 16u + _19867;
                    uint _19892 = min(((_19888 < _19867) ? 16u : _19888), 2147483584u) >> 2u;
                    float3 _19902 = asfloat(uint3(heap_ByteAddressBuffer(_19871).Load<uint>(_19892 * 4 + 0), heap_ByteAddressBuffer(_19871).Load<uint>((_19892 + 1u) * 4 + 0), heap_ByteAddressBuffer(_19871).Load<uint>((_19892 + 2u) * 4 + 0)));
                    float _19903 = _19902.x;
                    uint _19904 = asuint(_19903);
                    float _19905 = _19902.y;
                    float _19906 = _19902.z;
                    uint _19907 = 40u + _19867;
                    uint _19911 = min(((_19907 < _19867) ? 40u : _19907), 2147483584u) >> 2u;
                    float3 _19921 = asfloat(uint3(heap_ByteAddressBuffer(_19871).Load<uint>(_19911 * 4 + 0), heap_ByteAddressBuffer(_19871).Load<uint>((_19911 + 1u) * 4 + 0), heap_ByteAddressBuffer(_19871).Load<uint>((_19911 + 2u) * 4 + 0)));
                    float _19922 = _19921.x;
                    float _19923 = _19921.y;
                    float _19924 = _19921.z;
                    precise float _19937 = 255.0f * _19852;
                    precise float _19940 = 255.0f * _19853;
                    precise float _19943 = 255.0f * _19854;
                    uint _19955 = (uint((_19853 == 0.0f) ? 0.0f : _19940) << 8u) | uint((_19852 == 0.0f) ? 0.0f : _19937);
                    bool _19956 = 3u == (7u & asuint(heap_Texture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((_290 >> 2u) * 4 + 0))), NULL_SLOT)).Load(int3(uint2(_248, _249), 0u)).y));
                    float _19964 = mad(0.0004884005174972116947174072265625f, float(4095u & _19955), -1.0f);
                    float _19965 = mad(0.0004884005174972116947174072265625f, float((((uint((_19854 == 0.0f) ? 0.0f : _19943) << 16u) | _19955) >> 12u) & 4095u), -1.0f);
                    precise float _19967 = 1.0f - abs(_19964);
                    precise float _19970 = _19967 - abs(_19965);
                    precise float _19971 = (-0.0f) - _19970;
                    float _19977 = clamp(((asuint(_19971) & 2147483647u) == 0u) ? _19971 : max(_19971, _19971), 0.0f, 1.0f);
                    precise float _19978 = (-0.0f) - _19977;
                    precise float _19981 = ((0.0f <= _19965) ? _19978 : _19977) + _19965;
                    bool _19984 = 4294967295u == _19841;
                    uint _19987 = (WaveGetLaneIndex() & 3u) << 1u;
                    uint _19990 = WaveGetLaneIndex() & 4294967292u;
                    uint _19991 = _19990 | ((78u >> _19987) & 3u);
                    uint _19992 = WaveReadLaneAt(_19771, _19991);
                    precise float _19993 = ((0.0f <= _19964) ? _19978 : _19977) + _19964;
                    precise float _19994 = _19981 * _19981;
                    bool _19995 = _19981 == 0.0f;
                    float _19997 = mad(_12790, _19885, mad(_12789, _19886, _19887));
                    uint _20000 = _19990 | ((27u >> _19987) & 3u);
                    uint _20001 = WaveReadLaneAt(_19771, _20000);
                    float _20004 = rsqrt(mad(_19970, _19970, mad(_19993, _19993, _19995 ? 0.0f : _19994)));
                    uint _20005 = WaveReadLaneAt(_369, _20000);
                    precise float _20006 = _19981 * _20004;
                    bool _20007 = _20004 == 0.0f;
                    float _20009 = (_19995 || _20007) ? 0.0f : _20006;
                    precise float _20010 = _19993 * _20004;
                    precise float _20014 = _19997 * _20009;
                    precise float _20019 = _20004 * _19970;
                    uint _20025 = _19990 | ((177u >> _19987) & 3u);
                    uint _20026 = WaveReadLaneAt(_369, _20025);
                    uint _20027 = WaveReadLaneAt(_369, _19991);
                    precise float _20029 = 1.0f / _12299;
                    uint _20030 = WaveReadLaneAt(_19771, _20025);
                    uint _20032 = _19984 ? 0u : 1065353216u;
                    bool _20033 = 0.0f <= _19801;
                    precise float _20035 = 1.0f - abs(mad(mad(_12790, _19922, mad(_12789, _19923, _19924)), (_20007 || (_19970 == 0.0f)) ? 0.0f : _20019, mad(mad(_12790, _19903, mad(_12789, _19905, _19906)), ((_19993 == 0.0f) || _20007) ? 0.0f : _20010, ((_19997 == 0.0f) || (_20009 == 0.0f)) ? 0.0f : _20014)));
                    uint _20036 = WaveReadLaneAt(_20032, _20000);
                    uint _20037 = WaveReadLaneAt(_20032, _19991);
                    precise float _20038 = _20035 * _20035;
                    float _20040 = (_20035 == 0.0f) ? 0.0f : _20038;
                    uint _20041 = WaveReadLaneAt(_20032, _20025);
                    uint _20043 = asuint(mad(_20040, 0.01500000059604644775390625f, 0.0199999995529651641845703125f));
                    precise float _20046 = _19806 * _20029;
                    uint _20051 = _19956 ? 1024416809u : _20043;
                    uint _20052 = _19956 ? 1092616192u : asuint(mad(5.0f, _20040, 1.0f));
                    uint4 _20053 = WaveActiveBallot(_20033);
                    uint _20055 = countbits(_20053.x);
                    uint _20072;
                    if (_20055 != 0u)
                    {
                        precise float _20059 = 1.0f / (((_19806 == 0.0f) || (_20029 == 0.0f)) ? 0.0f : _20046);
                        precise float _20061 = 1.0f / float(_20055 & 255u);
                        float _20064 = WaveActiveSum(asfloat(_20033 ? asuint(_20059) : 0u));
                        precise float _20065 = _20064 * _20061;
                        precise float _20070 = 1.0f / (((_20064 == 0.0f) || (_20061 == 0.0f)) ? 0.0f : _20065);
                        _20072 = asuint(_20070);
                    }
                    else
                    {
                        _20072 = 0u;
                    }
                    uint _20074 = (_12240 || _19777) ? 1065353216u : 1082130432u;
                    uint _20730;
                    uint _20731;
                    uint _20732;
                    uint _20733;
                    uint _20734;
                    if (_19984)
                    {
                        _20730 = _19904;
                        _20731 = _20043;
                        _20732 = _19774;
                        _20733 = 0u;
                        _20734 = _19771;
                    }
                    else
                    {
                        uint _20091 = asuint(asfloat(table_lists.Load<uint>((_139 >> 2u) * 4 + 0)));
                        uint _20092 = min(_20091, NULL_SLOT);
                        uint _20101 = asuint(asfloat(view_shifts.Load<uint>((min((min(_20091, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                        uint _20102 = 68u + _20101;
                        float _20109 = asfloat(heap_ByteAddressBuffer(_20092).Load<uint>((min(((_20102 < _20101) ? 68u : _20102), 2147483584u) >> 2u) * 4 + 0));
                        uint _20110 = 72u + _20101;
                        float _20117 = asfloat(heap_ByteAddressBuffer(_20092).Load<uint>((min(((_20110 < _20101) ? 72u : _20110), 2147483584u) >> 2u) * 4 + 0));
                        uint _20118 = 76u + _20101;
                        float _20125 = asfloat(heap_ByteAddressBuffer(_20092).Load<uint>((min(((_20118 < _20101) ? 76u : _20118), 2147483584u) >> 2u) * 4 + 0));
                        uint _20126 = 80u + _20101;
                        float _20133 = asfloat(heap_ByteAddressBuffer(_20092).Load<uint>((min(((_20126 < _20101) ? 80u : _20126), 2147483584u) >> 2u) * 4 + 0));
                        uint _20141 = asuint(asfloat(table_lists.Load<uint>((min(((_104 >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                        uint _20142 = min(_20141, NULL_SLOT);
                        uint _20151 = asuint(asfloat(view_shifts.Load<uint>((min((min(_20141, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                        float4 _20164 = heap_Texture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((min((((_104 + 256u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0))), NULL_SLOT)).Load(int3(uint2(_248, _249), 0u));
                        precise float _20168 = 1.0f / _20109;
                        uint _20169 = 272u + _20151;
                        uint _20177 = 276u + _20151;
                        uint _20185 = 280u + _20151;
                        precise float _20193 = 1.0f / _20117;
                        precise float _20194 = _20164.x + _252;
                        precise float _20195 = _20164.y + _254;
                        precise float _20196 = _20125 * _20194;
                        bool _20197 = _20125 == 0.0f;
                        float _20200 = (_20197 || (_20194 == 0.0f)) ? 0.0f : _20196;
                        precise float _20201 = _20133 * _20195;
                        bool _20202 = _20133 == 0.0f;
                        float _20205 = (_20202 || (_20195 == 0.0f)) ? 0.0f : _20201;
                        float _20206 = mad(_20109, _20200, -0.5f);
                        float _20207 = mad(_20117, _20205, -0.5f);
                        float _20208 = mad(_20200, 2.0f, -1.0f);
                        float _20213 = frac(_20206);
                        float _20215 = (_20213 >= 1.0f) ? 0.999999940395355224609375f : _20213;
                        float _20216 = frac(_20207);
                        float _20218 = (_20216 >= 1.0f) ? 0.999999940395355224609375f : _20216;
                        bool _20220 = abs(mad(_20205, 2.0f, -1.0f)) < 1.0f;
                        precise float _20221 = 1.0f + floor(_20206);
                        precise float _20222 = 1.0f + floor(_20207);
                        bool _20224 = abs(_20208) < 1.0f;
                        precise float _20225 = _20218 * _20215;
                        bool _20226 = _20218 == 0.0f;
                        bool _20227 = _20215 == 0.0f;
                        float _20229 = (_20226 || _20227) ? 0.0f : _20225;
                        precise float _20230 = _20221 * _20168;
                        bool _20231 = _20221 == 0.0f;
                        precise float _20235 = _20222 * _20193;
                        bool _20236 = _20222 == 0.0f;
                        bool _20237 = _20193 == 0.0f;
                        float4 _20243 = heap_Texture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((min((((_104 + 160u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0))), NULL_SLOT)).GatherRed(_61, float2((_20231 || (_20168 == 0.0f)) ? 0.0f : _20230, (_20236 || _20237) ? 0.0f : _20235));
                        uint _20245 = asuint(_20243.x);
                        uint _20247 = asuint(_20243.y);
                        uint _20249 = asuint(_20243.z);
                        uint _20251 = asuint(_20243.w);
                        precise float _20252 = 1.0f - _20218;
                        precise float _20253 = 1.0f - _20215;
                        precise float _20254 = _20252 * _20215;
                        bool _20255 = _20252 == 0.0f;
                        float _20257 = (_20255 || _20227) ? 0.0f : _20254;
                        precise float _20258 = _20252 * _20253;
                        bool _20259 = _20253 == 0.0f;
                        float _20261 = (_20255 || _20259) ? 0.0f : _20258;
                        uint _20262 = asuint(_20261);
                        precise float _20263 = _20253 * _20218;
                        float _20265 = (_20259 || _20226) ? 0.0f : _20263;
                        float _20267 = float(_20251 & 255u);
                        float _20269 = float(_20247 & 255u);
                        float _20271 = float(_20249 & 255u);
                        float _20273 = float(_20245 & 255u);
                        uint _20275 = (_20251 >> 8u) & 15u;
                        uint _20277 = (_20249 >> 8u) & 15u;
                        precise float _20278 = 0.0039215688593685626983642578125f * _20269;
                        float _20280 = (_20269 == 0.0f) ? 0.0f : _20278;
                        precise float _20281 = 0.0039215688593685626983642578125f * _20271;
                        float _20283 = (_20271 == 0.0f) ? 0.0f : _20281;
                        uint _20285 = (_20247 >> 8u) & 15u;
                        precise float _20286 = 0.0039215688593685626983642578125f * _20267;
                        float _20288 = (_20267 == 0.0f) ? 0.0f : _20286;
                        uint _20290 = (_20245 >> 8u) & 15u;
                        precise float _20291 = 0.0039215688593685626983642578125f * _20273;
                        float _20293 = (_20273 == 0.0f) ? 0.0f : _20291;
                        float _20297 = float(_20277 & 255u);
                        precise float _20298 = _20288 * _20288;
                        float _20300 = (_20288 == 0.0f) ? 0.0f : _20298;
                        uint _20301 = asuint(_20300);
                        precise float _20304 = _20293 * _20293;
                        precise float _20309 = _20283 * _20283;
                        float _20311 = (_20283 == 0.0f) ? 0.0f : _20309;
                        precise float _20312 = _20280 * _20280;
                        uint _24622;
                        uint _24624;
                        uint _24626;
                        uint _24628;
                        uint _24630;
                        if (_20220 ? (!_20224) : true)
                        {
                            _24622 = _19904;
                            _24624 = _20301;
                            _24626 = _20262;
                            _24628 = 1065353216u;
                            _24630 = _19771;
                        }
                        else
                        {
                            precise float _20329 = _20125 * _20221;
                            precise float _20332 = _20133 * _20222;
                            precise float _20335 = _252 + _252;
                            uint _20348 = asuint(asfloat(table_lists.Load<uint>((_139 >> 2u) * 4 + 0)));
                            uint _20349 = min(_20348, NULL_SLOT);
                            uint _20358 = asuint(asfloat(view_shifts.Load<uint>((min((min(_20348, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                            uint _20359 = 4u + _20358;
                            float _20366 = asfloat(heap_ByteAddressBuffer(_20349).Load<uint>((min(((_20359 < _20358) ? 4u : _20359), 2147483584u) >> 2u) * 4 + 0));
                            float _20368 = mad(_20335, _20125, -1.0f);
                            float4 _20371 = heap_Texture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((min((((_104 + 224u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0))), NULL_SLOT)).GatherRed(_61, float2((_20197 || _20231) ? 0.0f : _20329, (_20202 || _20236) ? 0.0f : _20332));
                            uint _20380 = asuint(asfloat(table_lists.Load<uint>((_169 >> 2u) * 4 + 0)));
                            bool _20382 = (_20380 >> 31u) != 0u;
                            uint _20385 = _20382 ? (_20380 << 4u) : 0u;
                            uint _20386 = min((_20382 ? HEAP_VIEW_SLOT : _20380), NULL_SLOT);
                            uint _20389 = min(_20385, 2147483584u) >> 2u;
                            float3 _20399 = asfloat(uint3(heap_ByteAddressBuffer(_20386).Load<uint>(_20389 * 4 + 0), heap_ByteAddressBuffer(_20386).Load<uint>((_20389 + 1u) * 4 + 0), heap_ByteAddressBuffer(_20386).Load<uint>((_20389 + 2u) * 4 + 0)));
                            uint _20405 = min((_20385 + 16u), 2147483584u) >> 2u;
                            float3 _20415 = asfloat(uint3(heap_ByteAddressBuffer(_20386).Load<uint>(_20405 * 4 + 0), heap_ByteAddressBuffer(_20386).Load<uint>((_20405 + 1u) * 4 + 0), heap_ByteAddressBuffer(_20386).Load<uint>((_20405 + 2u) * 4 + 0)));
                            uint _20421 = min((_20385 + 32u), 2147483584u) >> 2u;
                            float3 _20431 = asfloat(uint3(heap_ByteAddressBuffer(_20386).Load<uint>(_20421 * 4 + 0), heap_ByteAddressBuffer(_20386).Load<uint>((_20421 + 1u) * 4 + 0), heap_ByteAddressBuffer(_20386).Load<uint>((_20421 + 2u) * 4 + 0)));
                            uint _20437 = min((_20385 + 48u), 2147483584u) >> 2u;
                            float3 _20447 = asfloat(uint3(heap_ByteAddressBuffer(_20386).Load<uint>(_20437 * 4 + 0), heap_ByteAddressBuffer(_20386).Load<uint>((_20437 + 1u) * 4 + 0), heap_ByteAddressBuffer(_20386).Load<uint>((_20437 + 2u) * 4 + 0)));
                            float _20448 = _20447.x;
                            float _20449 = _20447.y;
                            float _20450 = _20447.z;
                            precise float _20451 = _254 + _254;
                            precise float _20452 = 1.0f - mad(_20133, _20195, _20205);
                            precise float _20453 = _20366 * _12292;
                            float _20456 = ((_20366 == 0.0f) || _12297) ? 0.0f : _20453;
                            precise float _20458 = (-0.0f) - _20451;
                            float _20459 = mad(_20458, _20133, 1.0f);
                            precise float _20461 = _20456 * _20193;
                            float _20464 = ((_20456 == 0.0f) || _20237) ? 0.0f : _20461;
                            precise float _20469 = ((((1065353216u | _20052) & 2147483647u) == 0u) ? asfloat(1065353216u & _20052) : max(1.0f, asfloat(_20052))) * asfloat(_12240 ? 1077936128u : 1099956224u);
                            float _20470 = mad(_20368, _19903, mad(_20459, _19905, _19906));
                            float _20471 = mad(_20368, _19885, mad(_20459, _19886, _19887));
                            float _20472 = mad(_20368, _19922, mad(_20459, _19923, _19924));
                            precise float _20473 = _20469 * _20464;
                            float _20477 = ((_20469 == 0.0f) || (_20464 == 0.0f)) ? 0.0f : _20473;
                            float _20482 = mad(_20415.x, _20208, mad(_20415.y, _20452, _20415.z));
                            float _20483 = mad(_20399.x, _20208, mad(_20399.y, _20452, _20399.z));
                            float _20484 = mad(_20431.x, _20208, mad(_20431.y, _20452, _20431.z));
                            float _20486 = abs(_20371.z);
                            precise float _20487 = _20482 * _20486;
                            bool _20488 = _20482 == 0.0f;
                            bool _20489 = _20486 == 0.0f;
                            float _20492 = abs(_20371.w);
                            precise float _20493 = _20482 * _20492;
                            bool _20494 = _20492 == 0.0f;
                            float _20497 = abs(_20371.x);
                            precise float _20498 = _20482 * _20497;
                            bool _20499 = _20497 == 0.0f;
                            float _20502 = abs(_20371.y);
                            precise float _20503 = _20482 * _20502;
                            bool _20504 = _20502 == 0.0f;
                            precise float _20507 = _20483 * _20486;
                            bool _20508 = _20483 == 0.0f;
                            precise float _20511 = (-0.0f) - ((_20488 || _20489) ? 0.0f : _20487);
                            precise float _20513 = _20483 * _20492;
                            precise float _20516 = _20483 * _20497;
                            precise float _20519 = _20483 * _20502;
                            precise float _20522 = (-0.0f) - ((_20488 || _20494) ? 0.0f : _20493);
                            precise float _20524 = (-0.0f) - ((_20488 || _20499) ? 0.0f : _20498);
                            precise float _20526 = (-0.0f) - ((_20488 || _20504) ? 0.0f : _20503);
                            precise float _20528 = _20484 * _20486;
                            bool _20529 = _20484 == 0.0f;
                            precise float _20532 = _20449 + mad(_20471, _12848, _20511);
                            precise float _20533 = (-0.0f) - ((_20508 || _20489) ? 0.0f : _20507);
                            precise float _20535 = _20484 * _20492;
                            precise float _20538 = _20484 * _20497;
                            precise float _20541 = (-0.0f) - ((_20508 || _20504) ? 0.0f : _20519);
                            precise float _20543 = _20449 + mad(_20471, _12848, _20526);
                            precise float _20544 = _20484 * _20502;
                            precise float _20547 = (-0.0f) - ((_20508 || _20494) ? 0.0f : _20513);
                            precise float _20549 = (-0.0f) - ((_20508 || _20499) ? 0.0f : _20516);
                            precise float _20551 = _20448 + mad(_20470, _12848, _20533);
                            precise float _20552 = _20449 + mad(_20471, _12848, _20524);
                            precise float _20553 = (-0.0f) - asfloat(heap_ByteAddressBuffer(_20142).Load<uint>((min(((_20177 < _20151) ? 276u : _20177), 2147483584u) >> 2u) * 4 + 0));
                            precise float _20554 = _20553 * _20532;
                            bool _20555 = _20553 == 0.0f;
                            bool _20556 = _20532 == 0.0f;
                            precise float _20559 = _20532 * _20532;
                            precise float _20561 = (-0.0f) - ((_20529 || _20489) ? 0.0f : _20528);
                            precise float _20563 = _20449 + mad(_20471, _12848, _20522);
                            precise float _20564 = (-0.0f) - ((_20529 || _20494) ? 0.0f : _20535);
                            precise float _20566 = (-0.0f) - ((_20529 || _20499) ? 0.0f : _20538);
                            precise float _20568 = (-0.0f) - ((_20529 || _20504) ? 0.0f : _20544);
                            precise float _20570 = _20553 * _20543;
                            bool _20571 = _20543 == 0.0f;
                            precise float _20574 = _20448 + mad(_20470, _12848, _20541);
                            precise float _20575 = _20543 * _20543;
                            precise float _20577 = _20450 + mad(_20472, _12848, _20561);
                            precise float _20578 = (-0.0f) - asfloat(heap_ByteAddressBuffer(_20142).Load<uint>((min(((_20169 < _20151) ? 272u : _20169), 2147483584u) >> 2u) * 4 + 0));
                            precise float _20581 = _20448 + mad(_20470, _12848, _20549);
                            precise float _20582 = _20553 * _20563;
                            bool _20583 = _20563 == 0.0f;
                            precise float _20586 = _20448 + mad(_20470, _12848, _20547);
                            precise float _20587 = _20563 * _20563;
                            precise float _20589 = _20450 + mad(_20472, _12848, _20566);
                            precise float _20590 = _20553 * _20552;
                            bool _20591 = _20552 == 0.0f;
                            precise float _20594 = _20552 * _20552;
                            precise float _20596 = _20450 + mad(_20472, _12848, _20568);
                            precise float _20599 = _20450 + mad(_20472, _12848, _20564);
                            precise float _20602 = (-0.0f) - asfloat(heap_ByteAddressBuffer(_20142).Load<uint>((min(((_20185 < _20151) ? 280u : _20185), 2147483584u) >> 2u) * 4 + 0));
                            float _20603 = mad(_20602, _20577, mad(_20578, _20551, (_20555 || _20556) ? 0.0f : _20554));
                            float _20607 = mad(_20602, _20596, mad(_20578, _20574, (_20555 || _20571) ? 0.0f : _20570));
                            precise float _20609 = (-0.0f) - _20603;
                            float _20611 = mad(_20602, _20599, mad(_20578, _20586, (_20555 || _20583) ? 0.0f : _20582));
                            float _20613 = mad(_20602, _20589, mad(_20578, _20581, (_20555 || _20591) ? 0.0f : _20590));
                            precise float _20615 = (-0.0f) - _20607;
                            precise float _20618 = (-0.0f) - _20611;
                            precise float _20620 = (-0.0f) - _20613;
                            float _20622 = sqrt(mad(_20615, _20607, mad(_20596, _20596, mad(_20574, _20574, _20571 ? 0.0f : _20575))));
                            float _20642 = asfloat((_20220 && (_20224 && ((0u != _20277) && (sqrt(mad(_20609, _20603, mad(_20577, _20577, mad(_20551, _20551, _20556 ? 0.0f : _20559)))) < _20477)))) ? 1065353216u : 0u);
                            precise float _20643 = _20257 * _20642;
                            float _20647 = ((_20257 == 0.0f) || (_20642 == 0.0f)) ? 0.0f : _20643;
                            float _20652 = asfloat((_20220 && (_20224 && ((0u != _20285) && (_20622 < _20477)))) ? 1065353216u : 0u);
                            precise float _20653 = _20229 * _20652;
                            float _20657 = ((_20229 == 0.0f) || (_20652 == 0.0f)) ? 0.0f : _20653;
                            float _20658 = asfloat((_20220 && (_20224 && ((0u != _20275) && (sqrt(mad(_20618, _20611, mad(_20599, _20599, mad(_20586, _20586, _20583 ? 0.0f : _20587)))) < _20477)))) ? 1065353216u : 0u);
                            precise float _20660 = _20261 * _20658;
                            float _20664 = ((_20261 == 0.0f) || (_20658 == 0.0f)) ? 0.0f : _20660;
                            float _20665 = asfloat((_20220 && (_20224 && ((0u != _20290) && (sqrt(mad(_20620, _20613, mad(_20589, _20589, mad(_20581, _20581, _20591 ? 0.0f : _20594)))) < _20477)))) ? 1065353216u : 0u);
                            precise float _20667 = _20265 * _20665;
                            float _20671 = ((_20265 == 0.0f) || (_20665 == 0.0f)) ? 0.0f : _20667;
                            precise float _20672 = mad(_20261, _20658, _20647) + mad(_20265, _20665, _20657);
                            uint _24621;
                            uint _24623;
                            uint _24625;
                            uint _24627;
                            uint _24629;
                            if (9.9999997473787516355514526367188e-05f < _20672)
                            {
                                precise float _20674 = 1.0f / _20672;
                                precise float _20675 = _20674 * _20647;
                                bool _20676 = _20674 == 0.0f;
                                float _20679 = (_20676 || (_20647 == 0.0f)) ? 0.0f : _20675;
                                precise float _20680 = _20674 * _20664;
                                float _20683 = (_20676 || (_20664 == 0.0f)) ? 0.0f : _20680;
                                precise float _20684 = _20674 * _20657;
                                float _20687 = (_20676 || (_20657 == 0.0f)) ? 0.0f : _20684;
                                precise float _20688 = _20674 * _20671;
                                float _20691 = (_20676 || (_20671 == 0.0f)) ? 0.0f : _20688;
                                precise float _20693 = _20297 * _20679;
                                bool _20695 = _20679 == 0.0f;
                                precise float _20698 = _20311 * _20679;
                                float _20707 = mad((_20293 == 0.0f) ? 0.0f : _20304, _20691, mad((_20280 == 0.0f) ? 0.0f : _20312, _20687, mad(_20300, _20683, ((_20311 == 0.0f) || _20695) ? 0.0f : _20698)));
                                precise float _20708 = 1.0f + mad(float(_20290 & 255u), _20691, mad(float(_20285 & 255u), _20687, mad(float(_20275 & 255u), _20683, ((_20297 == 0.0f) || _20695) ? 0.0f : _20693)));
                                uint _20712 = asuint(_20708) | _20074;
                                float _20716 = ((_20712 & 2147483647u) == 0u) ? asfloat(_20712) : min(_20708, asfloat(_20074));
                                uint _20717 = asuint(_20716);
                                precise float _20719 = asfloat(_19771) - _20707;
                                precise float _20727 = 1.0f / ((((1065353216u | _20717) & 2147483647u) == 0u) ? asfloat(1065353216u & _20717) : max(1.0f, _20716));
                                _24621 = asuint(_20691);
                                _24623 = _20301;
                                _24625 = _20262;
                                _24627 = _20717;
                                _24629 = asuint(mad(_20727, _20719, _20707));
                            }
                            else
                            {
                                _24621 = asuint(_20622);
                                _24623 = _20301;
                                _24625 = _20262;
                                _24627 = 1065353216u;
                                _24629 = _19771;
                            }
                            _24622 = _24621;
                            _24624 = _24623;
                            _24626 = _24625;
                            _24628 = _24627;
                            _24630 = _24629;
                        }
                        _20730 = _24622;
                        _20731 = _24624;
                        _20732 = _24626;
                        _20733 = _24628;
                        _20734 = _24630;
                    }
                    uint _20738 = min((((_104 + 352u) >> 5u) << 2u), 2147483584u);
                    float _20739 = asfloat(_20733);
                    float _20740 = WaveActiveMin(_20739);
                    uint _20741 = asuint(_20740);
                    float _20750 = asfloat(_20072);
                    precise float _20751 = _20750 + _20750;
                    precise float _20753 = 1.0f / ((((_20741 | 1065353216u) & 2147483647u) == 0u) ? asfloat(_20741 & 1065353216u) : max(_20740, 1.0f));
                    precise float _20756 = 0.5f + _20739;
                    uint _20757 = (0.000244140625f <= asfloat(_20734)) ? _20734 : 0u;
                    uint _20760 = ((uint(countbits(_19781.x) != 0u) != 0u) ? ((0u != _12658) || _19984) : _19984) ? asuint(_20751) : _20072;
                    uint _20761 = uint(_20756);
                    float _20762 = asfloat(_20757);
                    uint _20764 = WaveReadLaneFirst(_20757);
                    float _20773 = (((1073741824u | _20760) & 2147483647u) == 0u) ? asfloat(1073741824u & _20760) : max(2.0f, asfloat(_20760));
                    precise float _20778 = _20753 * _20773;
                    uint4 _20786 = WaveActiveBallot(!(asfloat(_20764) == _20762));
                    bool _20792 = ((countbits(_20786.x) != 0u) ? 0u : 1u) != 0u;
                    uint _20794 = WaveReadLaneFirst(asuint(((_20753 == 0.0f) || (_20773 == 0.0f)) ? 0.0f : _20778));
                    heap_RWTexture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((_20738 >> 2u) * 4 + 0))), NULL_SLOT))[uint2(_248, _249)] = asfloat((((15u < _20761) ? 15u : _20761) << 8u) | uint(mad(255.0f, sqrt(_20762), 0.5f))).xxxx;
                    uint _20821 = asuint(asfloat(table_lists.Load<uint>((_139 >> 2u) * 4 + 0)));
                    uint _20822 = min(_20821, NULL_SLOT);
                    uint _20831 = asuint(asfloat(view_shifts.Load<uint>((min((min(_20821, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                    uint _20832 = 4u + _20831;
                    float _20839 = asfloat(heap_ByteAddressBuffer(_20822).Load<uint>((min(((_20832 < _20831) ? 4u : _20832), 2147483584u) >> 2u) * 4 + 0));
                    uint _20840 = 8u + _20831;
                    float _20847 = asfloat(heap_ByteAddressBuffer(_20822).Load<uint>((min(((_20840 < _20831) ? 8u : _20840), 2147483584u) >> 2u) * 4 + 0));
                    uint _20848 = 12u + _20831;
                    uint _20870 = asuint(heap_Texture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((_290 >> 2u) * 4 + 0))), NULL_SLOT)).Load(int3(uint2(_12300, _12301), 0u)).y);
                    precise float _20871 = asfloat(heap_ByteAddressBuffer(_20822).Load<uint>((min(((_20848 < _20831) ? 12u : _20848), 2147483584u) >> 2u) * 4 + 0)) + 1.0f;
                    precise float _20872 = _20871 - heap_Texture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((_276 >> 2u) * 4 + 0))), NULL_SLOT)).Load(int3(uint2(_12300, _12301), 0u)).x;
                    uint _20875 = 7u & _20870;
                    precise float _20876 = 1.0f / _20872;
                    uint _20877 = 1u & (_20870 >> 6u);
                    precise float _20881 = _20847 * _20876;
                    bool _20882 = _20847 == 0.0f;
                    float _20885 = (_20882 || (_20876 == 0.0f)) ? 0.0f : _20881;
                    precise float _20888 = (-0.0f) - _20885;
                    float _20889 = ((1u == (3u & _20870)) || ((2u == _20875) || (1u == _20877))) ? _20888 : _20885;
                    uint _20917;
                    uint _20918;
                    uint _20919;
                    if (_19984)
                    {
                        precise float _20891 = 1.0f / abs(_20889);
                        precise float _20892 = (-0.0f) - _12848;
                        float _20893 = mad(_20892, _20891, 1.0f);
                        uint _20894 = asuint(_20893);
                        bool _20896 = 0.0199999995529651641845703125f > abs(_20893);
                        _20917 = _20896 ? ((_20896 && ((_20896 ? ((_20896 ? ((_20896 && (0.0f > _20889)) ? 4294967295u : 0u) : 4294967295u) + uint(_20896 && (0.0f < _20889))) : 4294967295u) != (_20896 ? ((_20896 ? (_12240 ? 4294967295u : 0u) : _20894) + uint(_20896 && (0.0f < _368))) : _20894))) ? 4294967295u : 0u) : 4294967295u;
                        _20918 = 0u;
                        _20919 = _19771;
                    }
                    else
                    {
                        _20917 = _20875;
                        _20918 = _20877;
                        _20919 = _20732;
                    }
                    uint _21653;
                    uint _21654;
                    uint _21655;
                    uint _21656;
                    uint _21657;
                    if (_19984)
                    {
                        _21653 = _20917;
                        _21654 = _20918;
                        _21655 = _20730;
                        _21656 = _20731;
                        _21657 = _20919;
                    }
                    else
                    {
                        uint _20937 = asuint(asfloat(table_lists.Load<uint>((_139 >> 2u) * 4 + 0)));
                        uint _20938 = min(_20937, NULL_SLOT);
                        uint _20947 = asuint(asfloat(view_shifts.Load<uint>((min((min(_20937, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                        uint _20948 = 68u + _20947;
                        float _20955 = asfloat(heap_ByteAddressBuffer(_20938).Load<uint>((min(((_20948 < _20947) ? 68u : _20948), 2147483584u) >> 2u) * 4 + 0));
                        uint _20956 = 72u + _20947;
                        float _20963 = asfloat(heap_ByteAddressBuffer(_20938).Load<uint>((min(((_20956 < _20947) ? 72u : _20956), 2147483584u) >> 2u) * 4 + 0));
                        uint _20964 = 76u + _20947;
                        float _20971 = asfloat(heap_ByteAddressBuffer(_20938).Load<uint>((min(((_20964 < _20947) ? 76u : _20964), 2147483584u) >> 2u) * 4 + 0));
                        uint _20972 = 80u + _20947;
                        float _20979 = asfloat(heap_ByteAddressBuffer(_20938).Load<uint>((min(((_20972 < _20947) ? 80u : _20972), 2147483584u) >> 2u) * 4 + 0));
                        uint _20987 = asuint(asfloat(table_lists.Load<uint>((min(((_104 >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                        uint _20988 = min(_20987, NULL_SLOT);
                        uint _20997 = asuint(asfloat(view_shifts.Load<uint>((min((min(_20987, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                        precise float _21011 = 0.5f + float(_12301);
                        precise float _21012 = 0.5f + float(_12300);
                        float4 _21013 = heap_Texture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((min((((_104 + 256u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0))), NULL_SLOT)).Load(int3(uint2(_12300, _12301), 0u));
                        precise float _21017 = 1.0f / _20955;
                        uint _21018 = 272u + _20997;
                        uint _21026 = 276u + _20997;
                        uint _21034 = 280u + _20997;
                        precise float _21042 = 1.0f / _20963;
                        precise float _21043 = _21013.x + _21012;
                        precise float _21044 = _21013.y + _21011;
                        precise float _21045 = _20971 * _21043;
                        bool _21046 = _20971 == 0.0f;
                        float _21049 = (_21046 || (_21043 == 0.0f)) ? 0.0f : _21045;
                        precise float _21050 = _20979 * _21044;
                        bool _21051 = _20979 == 0.0f;
                        float _21054 = (_21051 || (_21044 == 0.0f)) ? 0.0f : _21050;
                        float _21055 = mad(_20955, _21049, -0.5f);
                        float _21056 = mad(_20963, _21054, -0.5f);
                        float _21057 = mad(_21049, 2.0f, -1.0f);
                        float _21062 = frac(_21056);
                        float _21064 = (_21062 >= 1.0f) ? 0.999999940395355224609375f : _21062;
                        float _21065 = frac(_21055);
                        float _21067 = (_21065 >= 1.0f) ? 0.999999940395355224609375f : _21065;
                        bool _21069 = abs(_21057) < 1.0f;
                        precise float _21070 = 1.0f + floor(_21055);
                        precise float _21071 = 1.0f + floor(_21056);
                        precise float _21072 = 1.0f - _21064;
                        precise float _21073 = _21070 * _21017;
                        bool _21074 = _21070 == 0.0f;
                        precise float _21078 = _21071 * _21042;
                        bool _21079 = _21071 == 0.0f;
                        bool _21080 = _21042 == 0.0f;
                        precise float _21083 = 1.0f - _21067;
                        precise float _21084 = _21072 * _21067;
                        bool _21085 = _21072 == 0.0f;
                        bool _21086 = _21067 == 0.0f;
                        float _21088 = (_21085 || _21086) ? 0.0f : _21084;
                        float4 _21092 = heap_Texture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((min((((_104 + 160u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0))), NULL_SLOT)).GatherRed(_61, float2((_21074 || (_21017 == 0.0f)) ? 0.0f : _21073, (_21079 || _21080) ? 0.0f : _21078));
                        uint _21094 = asuint(_21092.x);
                        uint _21096 = asuint(_21092.y);
                        uint _21098 = asuint(_21092.z);
                        uint _21100 = asuint(_21092.w);
                        bool _21102 = abs(mad(_21054, 2.0f, -1.0f)) < 1.0f;
                        precise float _21103 = _21064 * _21067;
                        bool _21104 = _21064 == 0.0f;
                        float _21106 = (_21104 || _21086) ? 0.0f : _21103;
                        precise float _21107 = _21072 * _21083;
                        bool _21108 = _21083 == 0.0f;
                        float _21110 = (_21085 || _21108) ? 0.0f : _21107;
                        precise float _21112 = _21083 * _21064;
                        float _21114 = (_21108 || _21104) ? 0.0f : _21112;
                        float _21116 = float(_21100 & 255u);
                        float _21118 = float(_21098 & 255u);
                        float _21120 = float(_21094 & 255u);
                        float _21122 = float(_21096 & 255u);
                        uint _21124 = (_21098 >> 8u) & 15u;
                        precise float _21125 = 0.0039215688593685626983642578125f * _21116;
                        float _21127 = (_21116 == 0.0f) ? 0.0f : _21125;
                        uint _21129 = (_21094 >> 8u) & 15u;
                        uint _21131 = (_21096 >> 8u) & 15u;
                        precise float _21132 = 0.0039215688593685626983642578125f * _21118;
                        float _21134 = (_21118 == 0.0f) ? 0.0f : _21132;
                        uint _21136 = (_21100 >> 8u) & 15u;
                        precise float _21137 = 0.0039215688593685626983642578125f * _21120;
                        float _21139 = (_21120 == 0.0f) ? 0.0f : _21137;
                        precise float _21140 = 0.0039215688593685626983642578125f * _21122;
                        float _21142 = (_21122 == 0.0f) ? 0.0f : _21140;
                        float _21144 = float(_21124 & 255u);
                        precise float _21145 = _21134 * _21134;
                        float _21147 = (_21134 == 0.0f) ? 0.0f : _21145;
                        precise float _21150 = _21139 * _21139;
                        float _21152 = (_21139 == 0.0f) ? 0.0f : _21150;
                        precise float _21158 = _21127 * _21127;
                        precise float _21161 = _21142 * _21142;
                        float _21163 = (_21142 == 0.0f) ? 0.0f : _21161;
                        uint _21629;
                        uint _21630;
                        uint _21631;
                        uint _21632;
                        if (_21069 ? (!_21102) : true)
                        {
                            _21629 = 1065353216u;
                            _21630 = asuint(_21110);
                            _21631 = 4294967295u;
                            _21632 = _19771;
                        }
                        else
                        {
                            precise float _21179 = _20971 * _21070;
                            precise float _21182 = _20979 * _21071;
                            precise float _21185 = _20839 + _20839;
                            precise float _21187 = _21011 + _21011;
                            precise float _21188 = 1.0f - mad(_20979, _21044, _21054);
                            float _21189 = abs(_20889);
                            precise float _21190 = _21189 * _21185;
                            float _21194 = ((_21189 == 0.0f) || (_21185 == 0.0f)) ? 0.0f : _21190;
                            uint _21203 = asuint(asfloat(table_lists.Load<uint>((_169 >> 2u) * 4 + 0)));
                            bool _21205 = (_21203 >> 31u) != 0u;
                            uint _21208 = _21205 ? (_21203 << 4u) : 0u;
                            uint _21209 = min((_21205 ? HEAP_VIEW_SLOT : _21203), NULL_SLOT);
                            uint _21212 = min(_21208, 2147483584u) >> 2u;
                            float3 _21222 = asfloat(uint3(heap_ByteAddressBuffer(_21209).Load<uint>(_21212 * 4 + 0), heap_ByteAddressBuffer(_21209).Load<uint>((_21212 + 1u) * 4 + 0), heap_ByteAddressBuffer(_21209).Load<uint>((_21212 + 2u) * 4 + 0)));
                            uint _21228 = min((_21208 + 16u), 2147483584u) >> 2u;
                            float3 _21238 = asfloat(uint3(heap_ByteAddressBuffer(_21209).Load<uint>(_21228 * 4 + 0), heap_ByteAddressBuffer(_21209).Load<uint>((_21228 + 1u) * 4 + 0), heap_ByteAddressBuffer(_21209).Load<uint>((_21228 + 2u) * 4 + 0)));
                            uint _21244 = min((_21208 + 32u), 2147483584u) >> 2u;
                            float3 _21254 = asfloat(uint3(heap_ByteAddressBuffer(_21209).Load<uint>(_21244 * 4 + 0), heap_ByteAddressBuffer(_21209).Load<uint>((_21244 + 1u) * 4 + 0), heap_ByteAddressBuffer(_21209).Load<uint>((_21244 + 2u) * 4 + 0)));
                            uint _21260 = min((_21208 + 48u), 2147483584u) >> 2u;
                            float3 _21270 = asfloat(uint3(heap_ByteAddressBuffer(_21209).Load<uint>(_21260 * 4 + 0), heap_ByteAddressBuffer(_21209).Load<uint>((_21260 + 1u) * 4 + 0), heap_ByteAddressBuffer(_21209).Load<uint>((_21260 + 2u) * 4 + 0)));
                            float _21271 = _21270.x;
                            float _21272 = _21270.y;
                            float _21273 = _21270.z;
                            uint _21278 = asuint(asfloat(table_lists.Load<uint>((_139 >> 2u) * 4 + 0)));
                            uint _21279 = min(_21278, NULL_SLOT);
                            uint _21288 = asuint(asfloat(view_shifts.Load<uint>((min((min(_21278, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                            uint _21289 = 16u + _21288;
                            uint _21297 = 20u + _21288;
                            uint _21305 = 24u + _21288;
                            uint _21313 = 28u + _21288;
                            uint _21321 = 32u + _21288;
                            uint _21329 = 36u + _21288;
                            uint _21337 = 40u + _21288;
                            uint _21345 = 44u + _21288;
                            uint _21353 = 48u + _21288;
                            precise float _21361 = _21012 + _21012;
                            precise float _21362 = (-0.0f) - _21187;
                            float _21363 = mad(_21362, _20979, 1.0f);
                            float4 _21375 = heap_Texture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((min((((_104 + 224u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0))), NULL_SLOT)).GatherRed(_61, float2((_21046 || _21074) ? 0.0f : _21179, (_21051 || _21079) ? 0.0f : _21182));
                            float _21380 = mad(_21361, _20971, -1.0f);
                            precise float _21383 = _21194 * _21042;
                            float _21386 = ((_21194 == 0.0f) || _21080) ? 0.0f : _21383;
                            float _21392 = mad(_21238.x, _21057, mad(_21238.y, _21188, _21238.z));
                            float _21393 = mad(_21222.x, _21057, mad(_21222.y, _21188, _21222.z));
                            float _21395 = mad(_21254.x, _21057, mad(_21254.y, _21188, _21254.z));
                            precise float _21397 = ((((1065353216u | _20052) & 2147483647u) == 0u) ? asfloat(1065353216u & _20052) : max(1.0f, asfloat(_20052))) * asfloat((_21069 && (_21102 && (0.0f > _20889))) ? 1077936128u : 1099956224u);
                            float _21398 = mad(asfloat(heap_ByteAddressBuffer(_21279).Load<uint>((min(((_21313 < _21288) ? 28u : _21313), 2147483584u) >> 2u) * 4 + 0)), _21380, mad(_21363, asfloat(heap_ByteAddressBuffer(_21279).Load<uint>((min(((_21321 < _21288) ? 32u : _21321), 2147483584u) >> 2u) * 4 + 0)), asfloat(heap_ByteAddressBuffer(_21279).Load<uint>((min(((_21329 < _21288) ? 36u : _21329), 2147483584u) >> 2u) * 4 + 0))));
                            float _21399 = mad(asfloat(heap_ByteAddressBuffer(_21279).Load<uint>((min(((_21289 < _21288) ? 16u : _21289), 2147483584u) >> 2u) * 4 + 0)), _21380, mad(_21363, asfloat(heap_ByteAddressBuffer(_21279).Load<uint>((min(((_21297 < _21288) ? 20u : _21297), 2147483584u) >> 2u) * 4 + 0)), asfloat(heap_ByteAddressBuffer(_21279).Load<uint>((min(((_21305 < _21288) ? 24u : _21305), 2147483584u) >> 2u) * 4 + 0))));
                            float _21400 = mad(asfloat(heap_ByteAddressBuffer(_21279).Load<uint>((min(((_21337 < _21288) ? 40u : _21337), 2147483584u) >> 2u) * 4 + 0)), _21380, mad(_21363, asfloat(heap_ByteAddressBuffer(_21279).Load<uint>((min(((_21345 < _21288) ? 44u : _21345), 2147483584u) >> 2u) * 4 + 0)), asfloat(heap_ByteAddressBuffer(_21279).Load<uint>((min(((_21353 < _21288) ? 48u : _21353), 2147483584u) >> 2u) * 4 + 0))));
                            precise float _21401 = _21397 * _21386;
                            float _21405 = ((_21397 == 0.0f) || (_21386 == 0.0f)) ? 0.0f : _21401;
                            float _21406 = abs(_21375.z);
                            precise float _21407 = _21392 * _21406;
                            bool _21408 = _21392 == 0.0f;
                            bool _21409 = _21406 == 0.0f;
                            float _21412 = abs(_21375.y);
                            precise float _21413 = _21392 * _21412;
                            bool _21414 = _21412 == 0.0f;
                            float _21417 = abs(_21375.w);
                            precise float _21418 = _21392 * _21417;
                            bool _21419 = _21417 == 0.0f;
                            precise float _21422 = _21393 * _21406;
                            bool _21423 = _21393 == 0.0f;
                            float _21426 = abs(_21375.x);
                            precise float _21427 = _21392 * _21426;
                            bool _21428 = _21426 == 0.0f;
                            precise float _21431 = (-0.0f) - ((_21408 || _21409) ? 0.0f : _21407);
                            precise float _21433 = (-0.0f) - ((_21408 || _21414) ? 0.0f : _21413);
                            precise float _21435 = _21393 * _21412;
                            precise float _21438 = _21393 * _21417;
                            precise float _21441 = (-0.0f) - ((_21408 || _21419) ? 0.0f : _21418);
                            precise float _21443 = (-0.0f) - ((_21408 || _21428) ? 0.0f : _21427);
                            precise float _21445 = _21395 * _21406;
                            bool _21446 = _21395 == 0.0f;
                            precise float _21449 = (-0.0f) - ((_21423 || _21409) ? 0.0f : _21422);
                            precise float _21451 = _21395 * _21412;
                            precise float _21454 = _21272 + mad(_21398, _21189, _21431);
                            precise float _21455 = (-0.0f) - ((_21423 || _21414) ? 0.0f : _21435);
                            precise float _21457 = _21393 * _21426;
                            precise float _21460 = _21272 + mad(_21398, _21189, _21433);
                            precise float _21461 = _21395 * _21417;
                            precise float _21464 = (-0.0f) - ((_21423 || _21419) ? 0.0f : _21438);
                            precise float _21466 = _21272 + mad(_21398, _21189, _21441);
                            precise float _21467 = (-0.0f) - ((_21446 || _21409) ? 0.0f : _21445);
                            precise float _21469 = (-0.0f) - ((_21446 || _21414) ? 0.0f : _21451);
                            precise float _21471 = (-0.0f) - asfloat(heap_ByteAddressBuffer(_20988).Load<uint>((min(((_21026 < _20997) ? 276u : _21026), 2147483584u) >> 2u) * 4 + 0));
                            precise float _21472 = _21471 * _21454;
                            bool _21473 = _21471 == 0.0f;
                            bool _21474 = _21454 == 0.0f;
                            precise float _21477 = _21271 + mad(_21399, _21189, _21449);
                            precise float _21478 = _21454 * _21454;
                            precise float _21480 = _21395 * _21426;
                            precise float _21483 = (-0.0f) - ((_21423 || _21428) ? 0.0f : _21457);
                            precise float _21485 = _21271 + mad(_21399, _21189, _21455);
                            precise float _21486 = _21471 * _21460;
                            bool _21487 = _21460 == 0.0f;
                            precise float _21490 = _21460 * _21460;
                            precise float _21492 = _21272 + mad(_21398, _21189, _21443);
                            precise float _21493 = (-0.0f) - ((_21446 || _21419) ? 0.0f : _21461);
                            precise float _21495 = _21471 * _21466;
                            bool _21496 = _21466 == 0.0f;
                            precise float _21499 = _21271 + mad(_21399, _21189, _21464);
                            precise float _21500 = _21466 * _21466;
                            precise float _21502 = (-0.0f) - ((_21446 || _21428) ? 0.0f : _21480);
                            precise float _21504 = _21271 + mad(_21399, _21189, _21483);
                            precise float _21505 = _21471 * _21492;
                            bool _21506 = _21492 == 0.0f;
                            precise float _21509 = _21492 * _21492;
                            precise float _21511 = _21273 + mad(_21400, _21189, _21467);
                            precise float _21512 = (-0.0f) - asfloat(heap_ByteAddressBuffer(_20988).Load<uint>((min(((_21018 < _20997) ? 272u : _21018), 2147483584u) >> 2u) * 4 + 0));
                            precise float _21515 = _21273 + mad(_21400, _21189, _21469);
                            precise float _21518 = _21273 + mad(_21400, _21189, _21493);
                            precise float _21521 = (-0.0f) - asfloat(heap_ByteAddressBuffer(_20988).Load<uint>((min(((_21034 < _20997) ? 280u : _21034), 2147483584u) >> 2u) * 4 + 0));
                            float _21522 = mad(_21521, _21511, mad(_21512, _21477, (_21473 || _21474) ? 0.0f : _21472));
                            precise float _21524 = _21273 + mad(_21400, _21189, _21502);
                            float _21527 = mad(_21521, _21515, mad(_21512, _21485, (_21473 || _21487) ? 0.0f : _21486));
                            float _21529 = mad(_21521, _21518, mad(_21512, _21499, (_21473 || _21496) ? 0.0f : _21495));
                            float _21531 = mad(_21521, _21524, mad(_21512, _21504, (_21473 || _21506) ? 0.0f : _21505));
                            precise float _21533 = (-0.0f) - _21522;
                            precise float _21535 = (-0.0f) - _21527;
                            precise float _21537 = (-0.0f) - _21529;
                            precise float _21539 = (-0.0f) - _21531;
                            float _21552 = asfloat((_21069 && (_21102 && ((0u != _21124) && (sqrt(mad(_21533, _21522, mad(_21511, _21511, mad(_21477, _21477, _21474 ? 0.0f : _21478)))) < _21405)))) ? 1065353216u : 0u);
                            precise float _21553 = _21088 * _21552;
                            float _21557 = ((_21088 == 0.0f) || (_21552 == 0.0f)) ? 0.0f : _21553;
                            float _21567 = asfloat((_21069 && (_21102 && ((0u != _21131) && (sqrt(mad(_21535, _21527, mad(_21515, _21515, mad(_21485, _21485, _21487 ? 0.0f : _21490)))) < _21405)))) ? 1065353216u : 0u);
                            precise float _21568 = _21106 * _21567;
                            float _21572 = ((_21106 == 0.0f) || (_21567 == 0.0f)) ? 0.0f : _21568;
                            float _21577 = asfloat((_21069 && (_21102 && ((0u != _21136) && (sqrt(mad(_21537, _21529, mad(_21518, _21518, mad(_21499, _21499, _21496 ? 0.0f : _21500)))) < _21405)))) ? 1065353216u : 0u);
                            precise float _21579 = _21110 * _21577;
                            float _21583 = ((_21110 == 0.0f) || (_21577 == 0.0f)) ? 0.0f : _21579;
                            float _21584 = asfloat((_21069 && (_21102 && ((0u != _21129) && (sqrt(mad(_21539, _21531, mad(_21524, _21524, mad(_21504, _21504, _21506 ? 0.0f : _21509)))) < _21405)))) ? 1065353216u : 0u);
                            precise float _21586 = _21114 * _21584;
                            float _21590 = ((_21114 == 0.0f) || (_21584 == 0.0f)) ? 0.0f : _21586;
                            uint _21591 = asuint(_21590);
                            precise float _21592 = mad(_21110, _21577, _21557) + mad(_21114, _21584, _21572);
                            uint _24617;
                            uint _24618;
                            uint _24619;
                            uint _24620;
                            if (9.9999997473787516355514526367188e-05f < _21592)
                            {
                                precise float _21594 = 1.0f / _21592;
                                precise float _21595 = _21594 * _21557;
                                bool _21596 = _21594 == 0.0f;
                                float _21599 = (_21596 || (_21557 == 0.0f)) ? 0.0f : _21595;
                                precise float _21600 = _21594 * _21583;
                                float _21603 = (_21596 || (_21583 == 0.0f)) ? 0.0f : _21600;
                                precise float _21604 = _21594 * _21572;
                                float _21607 = (_21596 || (_21572 == 0.0f)) ? 0.0f : _21604;
                                precise float _21608 = _21144 * _21599;
                                bool _21610 = _21599 == 0.0f;
                                precise float _21613 = _21147 * _21599;
                                precise float _21619 = _21594 * _21590;
                                float _21622 = (_21596 || (_21590 == 0.0f)) ? 0.0f : _21619;
                                _24617 = asuint(mad(float(_21129 & 255u), _21622, mad(float(_21131 & 255u), _21607, mad(float(_21136 & 255u), _21603, ((_21144 == 0.0f) || _21610) ? 0.0f : _21608))));
                                _24618 = _21591;
                                _24619 = 0u;
                                _24620 = asuint(mad(_21152, _21622, mad(_21163, _21607, mad((_21127 == 0.0f) ? 0.0f : _21158, _21603, ((_21147 == 0.0f) || _21610) ? 0.0f : _21613))));
                            }
                            else
                            {
                                _24617 = 1065353216u;
                                _24618 = _21591;
                                _24619 = 4294967295u;
                                _24620 = _19771;
                            }
                            _21629 = _24617;
                            _21630 = _24618;
                            _21631 = _24619;
                            _21632 = _24620;
                        }
                        bool _21633 = 4294967295u == _21631;
                        precise float _21636 = 1.0f / abs(_20889);
                        precise float _21639 = (-0.0f) - _12848;
                        _21653 = (0u != (_21633 ? ((_21633 && (abs(asfloat(_21633 ? asuint(mad(_21639, asfloat(_21633 ? asuint(_21636) : asuint(_21152)), 1.0f)) : _21630)) >= asfloat(_20051))) ? uint(_21633) : 0u) : 0u)) ? 4294967295u : 0u;
                        _21654 = _21629;
                        _21655 = asuint(_21163);
                        _21656 = _21631;
                        _21657 = _21632;
                    }
                    uint _21747;
                    uint _21748;
                    if (4294967295u == _21653)
                    {
                        precise float _21661 = 1.0f / abs(asfloat(_20026));
                        float _21662 = asfloat(_20030);
                        precise float _21663 = 0.25f * _21662;
                        bool _21664 = _21662 == 0.0f;
                        precise float _21666 = 1.0f / _12848;
                        float _21667 = asfloat(_19771);
                        precise float _21671 = 1.0f / abs(asfloat(_20027));
                        precise float _21673 = (-0.0f) - abs(_20889);
                        float _21675 = asfloat(_19992);
                        precise float _21679 = 1.0f / abs(asfloat(_20005));
                        bool _21682 = 0.02500000037252902984619140625f > abs(mad(_21673, _21661, 1.0f));
                        float _21683 = asfloat(_20001);
                        bool _21688 = 0.02500000037252902984619140625f > abs(mad(_21673, _21666, 1.0f));
                        bool _21691 = 0.02500000037252902984619140625f > abs(mad(_21673, _21671, 1.0f));
                        bool _21695 = 0.02500000037252902984619140625f > abs(mad(_21673, _21679, 1.0f));
                        uint _24615;
                        uint _24616;
                        if (_21682 ? false : (_21688 ? false : (_21691 ? false : (!_21695))))
                        {
                            _24615 = 0u;
                            _24616 = asuint(mad(0.25f, _21683, mad(0.25f, _21675, mad(0.25f, _21667, _21664 ? 0.0f : _21663))));
                        }
                        else
                        {
                            float _21702 = asfloat(_21688 ? 1065353216u : 0u);
                            float _21703 = asfloat(_21682 ? 1065353216u : 0u);
                            precise float _21704 = _21702 + _21703;
                            float _21705 = asfloat(_21695 ? 1065353216u : 0u);
                            float _21706 = asfloat(_21691 ? 1065353216u : 0u);
                            precise float _21707 = _21705 + _21706;
                            precise float _21708 = _21704 + _21707;
                            precise float _21709 = 1.0f / _21708;
                            precise float _21710 = _21709 * _21703;
                            bool _21711 = _21709 == 0.0f;
                            float _21714 = (_21711 || (_21703 == 0.0f)) ? 0.0f : _21710;
                            precise float _21715 = _21709 * _21702;
                            float _21718 = (_21711 || (_21702 == 0.0f)) ? 0.0f : _21715;
                            precise float _21719 = _21709 * _21706;
                            float _21722 = (_21711 || (_21706 == 0.0f)) ? 0.0f : _21719;
                            precise float _21723 = _21709 * _21705;
                            float _21726 = (_21711 || (_21705 == 0.0f)) ? 0.0f : _21723;
                            precise float _21727 = _21662 * _21714;
                            bool _21728 = _21714 == 0.0f;
                            float _21731 = asfloat(_20041);
                            precise float _21732 = _21731 * _21714;
                            _24615 = asuint(mad(asfloat(_20036), _21726, mad(asfloat(_20037), _21722, mad(asfloat(_20032), _21718, ((_21731 == 0.0f) || _21728) ? 0.0f : _21732))));
                            _24616 = asuint(mad(_21683, _21726, mad(_21675, _21722, mad(_21667, _21718, (_21664 || _21728) ? 0.0f : _21727))));
                        }
                        _21747 = _24615;
                        _21748 = _24616;
                    }
                    else
                    {
                        _21747 = _21654;
                        _21748 = _21657;
                    }
                    uint _21751 = (0.000244140625f <= asfloat(_21748)) ? _21748 : 0u;
                    float _21757 = asfloat(_21751);
                    uint _21772;
                    uint _21773;
                    uint _21774;
                    if (countbits(WaveActiveBallot(!(asfloat(WaveReadLaneAt(_21751, firstbitlow(WaveActiveBallot(true).x))) == _21757)).x) != 0u)
                    {
                        _21772 = 0u;
                        _21773 = 0u;
                        _21774 = 0u;
                    }
                    else
                    {
                        _21772 = uint((0.0f == _21757) && ((0.0f == _20762) && _20792));
                        _21773 = uint((1.0f == _21757) && (_20792 && (1.0f == _20762)));
                        _21774 = uint(_20792);
                    }
                    precise float _21777 = 0.5f + asfloat(_21747);
                    uint _21778 = WaveReadLaneFirst(_21774);
                    uint _21779 = uint(_21777);
                    heap_RWTexture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((_20738 >> 2u) * 4 + 0))), NULL_SLOT))[uint2(_12300, _12301)] = asfloat((((15u < _21779) ? 15u : _21779) << 8u) | uint(mad(255.0f, sqrt(_21757), 0.5f))).xxxx;
                    uint _21819 = asuint(heap_Texture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((_290 >> 2u) * 4 + 0))), NULL_SLOT)).Load(int3(uint2(_12302, _12303), 0u)).y);
                    precise float _21820 = _20871 - heap_Texture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((_276 >> 2u) * 4 + 0))), NULL_SLOT)).Load(int3(uint2(_12302, _12303), 0u)).x;
                    uint _21823 = 7u & _21819;
                    precise float _21824 = 1.0f / _21820;
                    uint _21825 = 1u & (_21819 >> 6u);
                    precise float _21829 = _20847 * _21824;
                    float _21832 = (_20882 || (_21824 == 0.0f)) ? 0.0f : _21829;
                    precise float _21835 = (-0.0f) - _21832;
                    float _21836 = ((1u == (3u & _21819)) || ((2u == _21823) || (1u == _21825))) ? _21835 : _21832;
                    uint _21864;
                    uint _21865;
                    uint _21866;
                    if (_19984)
                    {
                        precise float _21838 = 1.0f / abs(_21836);
                        precise float _21839 = (-0.0f) - _12848;
                        float _21840 = mad(_21839, _21838, 1.0f);
                        uint _21841 = asuint(_21840);
                        bool _21843 = 0.0199999995529651641845703125f > abs(_21840);
                        _21864 = 0u;
                        _21865 = _21843 ? ((_21843 && ((_21843 ? ((_21843 ? ((_21843 && (0.0f > _21836)) ? 4294967295u : 0u) : _21841) + uint(_21843 && (0.0f < _21836))) : _21841) != (_21843 ? ((_21843 ? (_12240 ? 4294967295u : 0u) : 4294967295u) + uint(_21843 && (0.0f < _368))) : 4294967295u))) ? 4294967295u : 0u) : 4294967295u;
                        _21866 = _19771;
                    }
                    else
                    {
                        _21864 = _21823;
                        _21865 = _21825;
                        _21866 = _21656;
                    }
                    uint _22599;
                    uint _22600;
                    uint _22601;
                    uint _22602;
                    if (_19984)
                    {
                        _22599 = _21864;
                        _22600 = _21865;
                        _22601 = _21655;
                        _22602 = _21866;
                    }
                    else
                    {
                        uint _21883 = asuint(asfloat(table_lists.Load<uint>((_139 >> 2u) * 4 + 0)));
                        uint _21884 = min(_21883, NULL_SLOT);
                        uint _21893 = asuint(asfloat(view_shifts.Load<uint>((min((min(_21883, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                        uint _21894 = 68u + _21893;
                        float _21901 = asfloat(heap_ByteAddressBuffer(_21884).Load<uint>((min(((_21894 < _21893) ? 68u : _21894), 2147483584u) >> 2u) * 4 + 0));
                        uint _21902 = 72u + _21893;
                        float _21909 = asfloat(heap_ByteAddressBuffer(_21884).Load<uint>((min(((_21902 < _21893) ? 72u : _21902), 2147483584u) >> 2u) * 4 + 0));
                        uint _21910 = 76u + _21893;
                        float _21917 = asfloat(heap_ByteAddressBuffer(_21884).Load<uint>((min(((_21910 < _21893) ? 76u : _21910), 2147483584u) >> 2u) * 4 + 0));
                        uint _21918 = 80u + _21893;
                        float _21925 = asfloat(heap_ByteAddressBuffer(_21884).Load<uint>((min(((_21918 < _21893) ? 80u : _21918), 2147483584u) >> 2u) * 4 + 0));
                        uint _21933 = asuint(asfloat(table_lists.Load<uint>((min(((_104 >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                        uint _21934 = min(_21933, NULL_SLOT);
                        uint _21943 = asuint(asfloat(view_shifts.Load<uint>((min((min(_21933, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                        precise float _21958 = 0.5f + float(_12302);
                        precise float _21959 = 0.5f + float(_12303);
                        float4 _21960 = heap_Texture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((min((((_104 + 256u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0))), NULL_SLOT)).Load(int3(uint2(_12302, _12303), 0u));
                        precise float _21964 = 1.0f / _21909;
                        uint _21965 = 272u + _21943;
                        uint _21973 = 276u + _21943;
                        uint _21981 = 280u + _21943;
                        precise float _21989 = _21960.x + _21958;
                        precise float _21990 = _21960.y + _21959;
                        precise float _21991 = _21917 * _21989;
                        bool _21992 = _21917 == 0.0f;
                        float _21995 = (_21992 || (_21989 == 0.0f)) ? 0.0f : _21991;
                        precise float _21996 = _21925 * _21990;
                        bool _21997 = _21925 == 0.0f;
                        float _22000 = (_21997 || (_21990 == 0.0f)) ? 0.0f : _21996;
                        precise float _22001 = 1.0f / _21901;
                        float _22002 = mad(_21901, _21995, -0.5f);
                        float _22003 = mad(_21909, _22000, -0.5f);
                        float _22004 = mad(_21995, 2.0f, -1.0f);
                        float _22009 = frac(_22003);
                        float _22011 = (_22009 >= 1.0f) ? 0.999999940395355224609375f : _22009;
                        float _22012 = frac(_22002);
                        float _22014 = (_22012 >= 1.0f) ? 0.999999940395355224609375f : _22012;
                        bool _22016 = abs(mad(_22000, 2.0f, -1.0f)) < 1.0f;
                        precise float _22017 = 1.0f + floor(_22002);
                        precise float _22018 = 1.0f + floor(_22003);
                        precise float _22019 = 1.0f - _22011;
                        bool _22021 = abs(_22004) < 1.0f;
                        precise float _22022 = _22017 * _22001;
                        bool _22023 = _22017 == 0.0f;
                        precise float _22027 = _22018 * _21964;
                        bool _22028 = _22018 == 0.0f;
                        bool _22029 = _21964 == 0.0f;
                        precise float _22032 = 1.0f - _22014;
                        precise float _22033 = _22019 * _22014;
                        bool _22034 = _22019 == 0.0f;
                        bool _22035 = _22014 == 0.0f;
                        float _22037 = (_22034 || _22035) ? 0.0f : _22033;
                        float4 _22041 = heap_Texture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((min((((_104 + 160u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0))), NULL_SLOT)).GatherRed(_61, float2((_22023 || (_22001 == 0.0f)) ? 0.0f : _22022, (_22028 || _22029) ? 0.0f : _22027));
                        uint _22043 = asuint(_22041.x);
                        uint _22045 = asuint(_22041.y);
                        uint _22047 = asuint(_22041.z);
                        uint _22049 = asuint(_22041.w);
                        precise float _22050 = _22011 * _22014;
                        bool _22051 = _22011 == 0.0f;
                        float _22053 = (_22051 || _22035) ? 0.0f : _22050;
                        precise float _22054 = _22019 * _22032;
                        bool _22055 = _22032 == 0.0f;
                        float _22057 = (_22034 || _22055) ? 0.0f : _22054;
                        precise float _22059 = _22032 * _22011;
                        float _22061 = (_22055 || _22051) ? 0.0f : _22059;
                        float _22063 = float(_22049 & 255u);
                        float _22065 = float(_22047 & 255u);
                        float _22067 = float(_22043 & 255u);
                        float _22069 = float(_22045 & 255u);
                        uint _22071 = (_22047 >> 8u) & 15u;
                        precise float _22072 = 0.0039215688593685626983642578125f * _22063;
                        float _22074 = (_22063 == 0.0f) ? 0.0f : _22072;
                        uint _22076 = (_22043 >> 8u) & 15u;
                        uint _22078 = (_22045 >> 8u) & 15u;
                        precise float _22079 = 0.0039215688593685626983642578125f * _22065;
                        float _22081 = (_22065 == 0.0f) ? 0.0f : _22079;
                        uint _22083 = (_22049 >> 8u) & 15u;
                        precise float _22084 = 0.0039215688593685626983642578125f * _22067;
                        float _22086 = (_22067 == 0.0f) ? 0.0f : _22084;
                        precise float _22087 = 0.0039215688593685626983642578125f * _22069;
                        float _22089 = (_22069 == 0.0f) ? 0.0f : _22087;
                        float _22091 = float(_22071 & 255u);
                        precise float _22093 = _22081 * _22081;
                        float _22095 = (_22081 == 0.0f) ? 0.0f : _22093;
                        precise float _22098 = _22086 * _22086;
                        precise float _22105 = _22074 * _22074;
                        precise float _22108 = _22089 * _22089;
                        uint _22575;
                        uint _22576;
                        uint _22577;
                        uint _22578;
                        if (_22016 ? (!_22021) : true)
                        {
                            _22575 = 1065353216u;
                            _22576 = asuint(_22057);
                            _22577 = 4294967295u;
                            _22578 = _19771;
                        }
                        else
                        {
                            precise float _22125 = _21917 * _22017;
                            precise float _22128 = _21925 * _22018;
                            precise float _22131 = _20839 + _20839;
                            precise float _22133 = _21959 + _21959;
                            precise float _22134 = 1.0f - mad(_21925, _21990, _22000);
                            float _22135 = abs(_21836);
                            precise float _22136 = _22135 * _22131;
                            float _22140 = ((_22135 == 0.0f) || (_22131 == 0.0f)) ? 0.0f : _22136;
                            uint _22149 = asuint(asfloat(table_lists.Load<uint>((_169 >> 2u) * 4 + 0)));
                            bool _22151 = (_22149 >> 31u) != 0u;
                            uint _22154 = _22151 ? (_22149 << 4u) : 0u;
                            uint _22155 = min((_22151 ? HEAP_VIEW_SLOT : _22149), NULL_SLOT);
                            uint _22158 = min(_22154, 2147483584u) >> 2u;
                            float3 _22168 = asfloat(uint3(heap_ByteAddressBuffer(_22155).Load<uint>(_22158 * 4 + 0), heap_ByteAddressBuffer(_22155).Load<uint>((_22158 + 1u) * 4 + 0), heap_ByteAddressBuffer(_22155).Load<uint>((_22158 + 2u) * 4 + 0)));
                            uint _22174 = min((_22154 + 16u), 2147483584u) >> 2u;
                            float3 _22184 = asfloat(uint3(heap_ByteAddressBuffer(_22155).Load<uint>(_22174 * 4 + 0), heap_ByteAddressBuffer(_22155).Load<uint>((_22174 + 1u) * 4 + 0), heap_ByteAddressBuffer(_22155).Load<uint>((_22174 + 2u) * 4 + 0)));
                            uint _22190 = min((_22154 + 32u), 2147483584u) >> 2u;
                            float3 _22200 = asfloat(uint3(heap_ByteAddressBuffer(_22155).Load<uint>(_22190 * 4 + 0), heap_ByteAddressBuffer(_22155).Load<uint>((_22190 + 1u) * 4 + 0), heap_ByteAddressBuffer(_22155).Load<uint>((_22190 + 2u) * 4 + 0)));
                            uint _22206 = min((_22154 + 48u), 2147483584u) >> 2u;
                            float3 _22216 = asfloat(uint3(heap_ByteAddressBuffer(_22155).Load<uint>(_22206 * 4 + 0), heap_ByteAddressBuffer(_22155).Load<uint>((_22206 + 1u) * 4 + 0), heap_ByteAddressBuffer(_22155).Load<uint>((_22206 + 2u) * 4 + 0)));
                            float _22217 = _22216.x;
                            float _22218 = _22216.y;
                            float _22219 = _22216.z;
                            uint _22224 = asuint(asfloat(table_lists.Load<uint>((_139 >> 2u) * 4 + 0)));
                            uint _22225 = min(_22224, NULL_SLOT);
                            uint _22234 = asuint(asfloat(view_shifts.Load<uint>((min((min(_22224, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                            uint _22235 = 16u + _22234;
                            uint _22243 = 20u + _22234;
                            uint _22251 = 24u + _22234;
                            uint _22259 = 28u + _22234;
                            uint _22267 = 32u + _22234;
                            uint _22275 = 36u + _22234;
                            uint _22283 = 40u + _22234;
                            uint _22291 = 44u + _22234;
                            uint _22299 = 48u + _22234;
                            precise float _22307 = _21958 + _21958;
                            precise float _22308 = (-0.0f) - _22133;
                            float _22309 = mad(_22308, _21925, 1.0f);
                            float4 _22321 = heap_Texture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((min((((_104 + 224u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0))), NULL_SLOT)).GatherRed(_61, float2((_21992 || _22023) ? 0.0f : _22125, (_21997 || _22028) ? 0.0f : _22128));
                            float _22326 = mad(_22307, _21917, -1.0f);
                            precise float _22328 = _22140 * _21964;
                            float _22331 = ((_22140 == 0.0f) || _22029) ? 0.0f : _22328;
                            float _22337 = mad(_22184.x, _22004, mad(_22184.y, _22134, _22184.z));
                            float _22338 = mad(_22168.x, _22004, mad(_22168.y, _22134, _22168.z));
                            float _22340 = mad(_22200.x, _22004, mad(_22200.y, _22134, _22200.z));
                            precise float _22342 = ((((1065353216u | _20052) & 2147483647u) == 0u) ? asfloat(1065353216u & _20052) : max(1.0f, asfloat(_20052))) * asfloat((_22016 && (_22021 && (0.0f > _21836))) ? 1077936128u : 1099956224u);
                            float _22343 = mad(asfloat(heap_ByteAddressBuffer(_22225).Load<uint>((min(((_22259 < _22234) ? 28u : _22259), 2147483584u) >> 2u) * 4 + 0)), _22326, mad(_22309, asfloat(heap_ByteAddressBuffer(_22225).Load<uint>((min(((_22267 < _22234) ? 32u : _22267), 2147483584u) >> 2u) * 4 + 0)), asfloat(heap_ByteAddressBuffer(_22225).Load<uint>((min(((_22275 < _22234) ? 36u : _22275), 2147483584u) >> 2u) * 4 + 0))));
                            float _22344 = mad(asfloat(heap_ByteAddressBuffer(_22225).Load<uint>((min(((_22235 < _22234) ? 16u : _22235), 2147483584u) >> 2u) * 4 + 0)), _22326, mad(_22309, asfloat(heap_ByteAddressBuffer(_22225).Load<uint>((min(((_22243 < _22234) ? 20u : _22243), 2147483584u) >> 2u) * 4 + 0)), asfloat(heap_ByteAddressBuffer(_22225).Load<uint>((min(((_22251 < _22234) ? 24u : _22251), 2147483584u) >> 2u) * 4 + 0))));
                            float _22345 = mad(asfloat(heap_ByteAddressBuffer(_22225).Load<uint>((min(((_22283 < _22234) ? 40u : _22283), 2147483584u) >> 2u) * 4 + 0)), _22326, mad(_22309, asfloat(heap_ByteAddressBuffer(_22225).Load<uint>((min(((_22291 < _22234) ? 44u : _22291), 2147483584u) >> 2u) * 4 + 0)), asfloat(heap_ByteAddressBuffer(_22225).Load<uint>((min(((_22299 < _22234) ? 48u : _22299), 2147483584u) >> 2u) * 4 + 0))));
                            precise float _22347 = _22342 * _22331;
                            float _22351 = ((_22342 == 0.0f) || (_22331 == 0.0f)) ? 0.0f : _22347;
                            float _22352 = abs(_22321.z);
                            precise float _22353 = _22337 * _22352;
                            bool _22354 = _22337 == 0.0f;
                            bool _22355 = _22352 == 0.0f;
                            float _22358 = abs(_22321.y);
                            precise float _22359 = _22337 * _22358;
                            bool _22360 = _22358 == 0.0f;
                            float _22363 = abs(_22321.w);
                            precise float _22364 = _22337 * _22363;
                            bool _22365 = _22363 == 0.0f;
                            precise float _22368 = _22338 * _22352;
                            bool _22369 = _22338 == 0.0f;
                            float _22372 = abs(_22321.x);
                            precise float _22373 = _22337 * _22372;
                            bool _22374 = _22372 == 0.0f;
                            precise float _22377 = (-0.0f) - ((_22354 || _22355) ? 0.0f : _22353);
                            precise float _22379 = (-0.0f) - ((_22354 || _22360) ? 0.0f : _22359);
                            precise float _22381 = _22338 * _22358;
                            precise float _22384 = _22338 * _22363;
                            precise float _22387 = (-0.0f) - ((_22354 || _22365) ? 0.0f : _22364);
                            precise float _22389 = (-0.0f) - ((_22354 || _22374) ? 0.0f : _22373);
                            precise float _22391 = _22340 * _22352;
                            bool _22392 = _22340 == 0.0f;
                            precise float _22395 = (-0.0f) - ((_22369 || _22355) ? 0.0f : _22368);
                            precise float _22397 = _22340 * _22358;
                            precise float _22400 = _22218 + mad(_22343, _22135, _22377);
                            precise float _22401 = (-0.0f) - ((_22369 || _22360) ? 0.0f : _22381);
                            precise float _22403 = _22338 * _22372;
                            precise float _22406 = _22218 + mad(_22343, _22135, _22379);
                            precise float _22407 = _22340 * _22363;
                            precise float _22410 = (-0.0f) - ((_22369 || _22365) ? 0.0f : _22384);
                            precise float _22412 = _22218 + mad(_22343, _22135, _22387);
                            precise float _22413 = (-0.0f) - ((_22392 || _22355) ? 0.0f : _22391);
                            precise float _22415 = (-0.0f) - ((_22392 || _22360) ? 0.0f : _22397);
                            precise float _22417 = (-0.0f) - asfloat(heap_ByteAddressBuffer(_21934).Load<uint>((min(((_21973 < _21943) ? 276u : _21973), 2147483584u) >> 2u) * 4 + 0));
                            precise float _22418 = _22417 * _22400;
                            bool _22419 = _22417 == 0.0f;
                            bool _22420 = _22400 == 0.0f;
                            precise float _22423 = _22217 + mad(_22344, _22135, _22395);
                            precise float _22424 = _22400 * _22400;
                            precise float _22426 = _22340 * _22372;
                            precise float _22429 = (-0.0f) - ((_22369 || _22374) ? 0.0f : _22403);
                            precise float _22431 = _22217 + mad(_22344, _22135, _22401);
                            precise float _22432 = _22417 * _22406;
                            bool _22433 = _22406 == 0.0f;
                            precise float _22436 = _22406 * _22406;
                            precise float _22438 = _22218 + mad(_22343, _22135, _22389);
                            precise float _22439 = (-0.0f) - ((_22392 || _22365) ? 0.0f : _22407);
                            precise float _22441 = _22417 * _22412;
                            bool _22442 = _22412 == 0.0f;
                            precise float _22445 = _22217 + mad(_22344, _22135, _22410);
                            precise float _22446 = _22412 * _22412;
                            precise float _22448 = (-0.0f) - ((_22392 || _22374) ? 0.0f : _22426);
                            precise float _22450 = _22217 + mad(_22344, _22135, _22429);
                            precise float _22451 = _22417 * _22438;
                            bool _22452 = _22438 == 0.0f;
                            precise float _22455 = _22438 * _22438;
                            precise float _22457 = _22219 + mad(_22345, _22135, _22413);
                            precise float _22458 = (-0.0f) - asfloat(heap_ByteAddressBuffer(_21934).Load<uint>((min(((_21965 < _21943) ? 272u : _21965), 2147483584u) >> 2u) * 4 + 0));
                            precise float _22461 = _22219 + mad(_22345, _22135, _22415);
                            precise float _22464 = _22219 + mad(_22345, _22135, _22439);
                            precise float _22467 = (-0.0f) - asfloat(heap_ByteAddressBuffer(_21934).Load<uint>((min(((_21981 < _21943) ? 280u : _21981), 2147483584u) >> 2u) * 4 + 0));
                            float _22468 = mad(_22467, _22457, mad(_22458, _22423, (_22419 || _22420) ? 0.0f : _22418));
                            precise float _22470 = _22219 + mad(_22345, _22135, _22448);
                            float _22473 = mad(_22467, _22461, mad(_22458, _22431, (_22419 || _22433) ? 0.0f : _22432));
                            float _22475 = mad(_22467, _22464, mad(_22458, _22445, (_22419 || _22442) ? 0.0f : _22441));
                            float _22477 = mad(_22467, _22470, mad(_22458, _22450, (_22419 || _22452) ? 0.0f : _22451));
                            precise float _22479 = (-0.0f) - _22468;
                            precise float _22481 = (-0.0f) - _22473;
                            precise float _22483 = (-0.0f) - _22475;
                            precise float _22485 = (-0.0f) - _22477;
                            float _22498 = asfloat((_22016 && (_22021 && ((0u != _22071) && (sqrt(mad(_22479, _22468, mad(_22457, _22457, mad(_22423, _22423, _22420 ? 0.0f : _22424)))) < _22351)))) ? 1065353216u : 0u);
                            precise float _22499 = _22037 * _22498;
                            float _22503 = ((_22037 == 0.0f) || (_22498 == 0.0f)) ? 0.0f : _22499;
                            float _22513 = asfloat((_22016 && (_22021 && ((0u != _22078) && (sqrt(mad(_22481, _22473, mad(_22461, _22461, mad(_22431, _22431, _22433 ? 0.0f : _22436)))) < _22351)))) ? 1065353216u : 0u);
                            precise float _22514 = _22053 * _22513;
                            float _22518 = ((_22053 == 0.0f) || (_22513 == 0.0f)) ? 0.0f : _22514;
                            float _22523 = asfloat((_22016 && (_22021 && ((0u != _22083) && (sqrt(mad(_22483, _22475, mad(_22464, _22464, mad(_22445, _22445, _22442 ? 0.0f : _22446)))) < _22351)))) ? 1065353216u : 0u);
                            precise float _22525 = _22057 * _22523;
                            float _22529 = ((_22057 == 0.0f) || (_22523 == 0.0f)) ? 0.0f : _22525;
                            float _22530 = asfloat((_22016 && (_22021 && ((0u != _22076) && (sqrt(mad(_22485, _22477, mad(_22470, _22470, mad(_22450, _22450, _22452 ? 0.0f : _22455)))) < _22351)))) ? 1065353216u : 0u);
                            precise float _22532 = _22061 * _22530;
                            float _22536 = ((_22061 == 0.0f) || (_22530 == 0.0f)) ? 0.0f : _22532;
                            uint _22537 = asuint(_22536);
                            precise float _22538 = mad(_22057, _22523, _22503) + mad(_22061, _22530, _22518);
                            uint _24611;
                            uint _24612;
                            uint _24613;
                            uint _24614;
                            if (9.9999997473787516355514526367188e-05f < _22538)
                            {
                                precise float _22540 = 1.0f / _22538;
                                precise float _22541 = _22540 * _22503;
                                bool _22542 = _22540 == 0.0f;
                                float _22545 = (_22542 || (_22503 == 0.0f)) ? 0.0f : _22541;
                                precise float _22546 = _22540 * _22529;
                                float _22549 = (_22542 || (_22529 == 0.0f)) ? 0.0f : _22546;
                                precise float _22550 = _22540 * _22518;
                                float _22553 = (_22542 || (_22518 == 0.0f)) ? 0.0f : _22550;
                                precise float _22554 = _22091 * _22545;
                                bool _22556 = _22545 == 0.0f;
                                precise float _22559 = _22095 * _22545;
                                precise float _22565 = _22540 * _22536;
                                float _22568 = (_22542 || (_22536 == 0.0f)) ? 0.0f : _22565;
                                _24611 = asuint(mad(float(_22076 & 255u), _22568, mad(float(_22078 & 255u), _22553, mad(float(_22083 & 255u), _22549, ((_22091 == 0.0f) || _22556) ? 0.0f : _22554))));
                                _24612 = _22537;
                                _24613 = 0u;
                                _24614 = asuint(mad((_22086 == 0.0f) ? 0.0f : _22098, _22568, mad((_22089 == 0.0f) ? 0.0f : _22108, _22553, mad((_22074 == 0.0f) ? 0.0f : _22105, _22549, ((_22095 == 0.0f) || _22556) ? 0.0f : _22559))));
                            }
                            else
                            {
                                _24611 = 1065353216u;
                                _24612 = _22537;
                                _24613 = 4294967295u;
                                _24614 = _19771;
                            }
                            _22575 = _24611;
                            _22576 = _24612;
                            _22577 = _24613;
                            _22578 = _24614;
                        }
                        bool _22579 = 4294967295u == _22577;
                        precise float _22582 = 1.0f / abs(_21836);
                        precise float _22585 = (-0.0f) - _12848;
                        _22599 = _22575;
                        _22600 = (0u != (_22579 ? ((_22579 && (abs(asfloat(_22579 ? asuint(mad(_22585, asfloat(_22579 ? asuint(_22582) : _22576), 1.0f)) : _22576)) >= asfloat(_20051))) ? uint(_22579) : 0u) : 0u)) ? 4294967295u : 0u;
                        _22601 = asuint(_22091);
                        _22602 = _22578;
                    }
                    uint _22692;
                    uint _22693;
                    if (4294967295u == _22600)
                    {
                        precise float _22606 = 1.0f / abs(asfloat(_20026));
                        float _22607 = asfloat(_20030);
                        precise float _22608 = 0.25f * _22607;
                        bool _22609 = _22607 == 0.0f;
                        precise float _22611 = 1.0f / _12848;
                        float _22612 = asfloat(_19771);
                        precise float _22616 = 1.0f / abs(asfloat(_20027));
                        precise float _22618 = (-0.0f) - abs(_21836);
                        float _22620 = asfloat(_19992);
                        precise float _22624 = 1.0f / abs(asfloat(_20005));
                        bool _22627 = 0.02500000037252902984619140625f > abs(mad(_22618, _22606, 1.0f));
                        float _22628 = asfloat(_20001);
                        bool _22633 = 0.02500000037252902984619140625f > abs(mad(_22618, _22611, 1.0f));
                        bool _22636 = 0.02500000037252902984619140625f > abs(mad(_22618, _22616, 1.0f));
                        bool _22640 = 0.02500000037252902984619140625f > abs(mad(_22618, _22624, 1.0f));
                        uint _24609;
                        uint _24610;
                        if (_22627 ? false : (_22633 ? false : (_22636 ? false : (!_22640))))
                        {
                            _24609 = 0u;
                            _24610 = asuint(mad(0.25f, _22628, mad(0.25f, _22620, mad(0.25f, _22612, _22609 ? 0.0f : _22608))));
                        }
                        else
                        {
                            float _22647 = asfloat(_22633 ? 1065353216u : 0u);
                            float _22648 = asfloat(_22627 ? 1065353216u : 0u);
                            precise float _22649 = _22647 + _22648;
                            float _22650 = asfloat(_22640 ? 1065353216u : 0u);
                            float _22651 = asfloat(_22636 ? 1065353216u : 0u);
                            precise float _22652 = _22650 + _22651;
                            precise float _22653 = _22649 + _22652;
                            precise float _22654 = 1.0f / _22653;
                            precise float _22655 = _22654 * _22648;
                            bool _22656 = _22654 == 0.0f;
                            float _22659 = (_22656 || (_22648 == 0.0f)) ? 0.0f : _22655;
                            precise float _22660 = _22654 * _22647;
                            float _22663 = (_22656 || (_22647 == 0.0f)) ? 0.0f : _22660;
                            precise float _22664 = _22654 * _22651;
                            float _22667 = (_22656 || (_22651 == 0.0f)) ? 0.0f : _22664;
                            precise float _22668 = _22654 * _22650;
                            float _22671 = (_22656 || (_22650 == 0.0f)) ? 0.0f : _22668;
                            precise float _22672 = _22607 * _22659;
                            bool _22673 = _22659 == 0.0f;
                            float _22676 = asfloat(_20041);
                            precise float _22677 = _22676 * _22659;
                            _24609 = asuint(mad(asfloat(_20036), _22671, mad(asfloat(_20037), _22667, mad(asfloat(_20032), _22663, ((_22676 == 0.0f) || _22673) ? 0.0f : _22677))));
                            _24610 = asuint(mad(_22628, _22671, mad(_22620, _22667, mad(_22612, _22663, (_22609 || _22673) ? 0.0f : _22672))));
                        }
                        _22692 = _24609;
                        _22693 = _24610;
                    }
                    else
                    {
                        _22692 = _22599;
                        _22693 = _22602;
                    }
                    uint _22696 = (0.000244140625f <= asfloat(_22693)) ? _22693 : 0u;
                    float _22702 = asfloat(_22696);
                    uint _22717;
                    uint _22718;
                    uint _22719;
                    if (countbits(WaveActiveBallot(!(asfloat(WaveReadLaneAt(_22696, firstbitlow(WaveActiveBallot(true).x))) == _22702)).x) != 0u)
                    {
                        _22717 = 0u;
                        _22718 = 0u;
                        _22719 = 0u;
                    }
                    else
                    {
                        _22717 = _21778;
                        _22718 = uint((0u != _21772) && (0.0f == _22702));
                        _22719 = uint((0u != _21773) && (1.0f == _22702));
                    }
                    precise float _22722 = 0.5f + asfloat(_22692);
                    uint _22723 = uint(_22722);
                    heap_RWTexture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((_20738 >> 2u) * 4 + 0))), NULL_SLOT))[uint2(_12302, _12303)] = asfloat((((15u < _22723) ? 15u : _22723) << 8u) | uint(mad(255.0f, sqrt(_22702), 0.5f))).xxxx;
                    uint _22763 = asuint(heap_Texture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((_290 >> 2u) * 4 + 0))), NULL_SLOT)).Load(int3(uint2(_12304, _12305), 0u)).y);
                    precise float _22764 = _20871 - heap_Texture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((_276 >> 2u) * 4 + 0))), NULL_SLOT)).Load(int3(uint2(_12304, _12305), 0u)).x;
                    precise float _22768 = 1.0f / _22764;
                    uint _22769 = 1u & (_22763 >> 6u);
                    precise float _22773 = _20847 * _22768;
                    float _22776 = (_20882 || (_22768 == 0.0f)) ? 0.0f : _22773;
                    precise float _22779 = (-0.0f) - _22776;
                    float _22780 = ((1u == (3u & _22763)) || ((2u == (7u & _22763)) || (1u == _22769))) ? _22779 : _22776;
                    uint _22808;
                    uint _22809;
                    uint _22810;
                    if (_19984)
                    {
                        precise float _22782 = 1.0f / abs(_22780);
                        precise float _22783 = (-0.0f) - _12848;
                        float _22784 = mad(_22783, _22782, 1.0f);
                        bool _22787 = 0.0199999995529651641845703125f > abs(_22784);
                        _22808 = 0u;
                        _22809 = _22787 ? ((_22787 && ((_22787 ? ((_22787 ? ((_22787 && (0.0f > _22780)) ? 4294967295u : 0u) : 4294967295u) + uint(_22787 && (0.0f < _22780))) : 4294967295u) != (_22787 ? ((_22787 ? (_12240 ? 4294967295u : 0u) : asuint(_22784)) + uint(_22787 && (0.0f < _368))) : _369))) ? 4294967295u : 0u) : 4294967295u;
                        _22810 = _19771;
                    }
                    else
                    {
                        _22808 = _369;
                        _22809 = _22769;
                        _22810 = _22601;
                    }
                    uint _23543;
                    uint _23544;
                    uint _23545;
                    if (_19984)
                    {
                        _23543 = _22808;
                        _23544 = _22809;
                        _23545 = _22810;
                    }
                    else
                    {
                        uint _22827 = asuint(asfloat(table_lists.Load<uint>((_139 >> 2u) * 4 + 0)));
                        uint _22828 = min(_22827, NULL_SLOT);
                        uint _22837 = asuint(asfloat(view_shifts.Load<uint>((min((min(_22827, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                        uint _22838 = 68u + _22837;
                        float _22845 = asfloat(heap_ByteAddressBuffer(_22828).Load<uint>((min(((_22838 < _22837) ? 68u : _22838), 2147483584u) >> 2u) * 4 + 0));
                        uint _22846 = 72u + _22837;
                        float _22853 = asfloat(heap_ByteAddressBuffer(_22828).Load<uint>((min(((_22846 < _22837) ? 72u : _22846), 2147483584u) >> 2u) * 4 + 0));
                        uint _22854 = 76u + _22837;
                        float _22861 = asfloat(heap_ByteAddressBuffer(_22828).Load<uint>((min(((_22854 < _22837) ? 76u : _22854), 2147483584u) >> 2u) * 4 + 0));
                        uint _22862 = 80u + _22837;
                        float _22869 = asfloat(heap_ByteAddressBuffer(_22828).Load<uint>((min(((_22862 < _22837) ? 80u : _22862), 2147483584u) >> 2u) * 4 + 0));
                        uint _22877 = asuint(asfloat(table_lists.Load<uint>((min(((_104 >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                        uint _22878 = min(_22877, NULL_SLOT);
                        uint _22887 = asuint(asfloat(view_shifts.Load<uint>((min((min(_22877, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                        precise float _22902 = 0.5f + float(_12304);
                        precise float _22903 = 0.5f + float(_12305);
                        float4 _22904 = heap_Texture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((min((((_104 + 256u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0))), NULL_SLOT)).Load(int3(uint2(_12304, _12305), 0u));
                        precise float _22908 = 1.0f / _22853;
                        uint _22909 = 272u + _22887;
                        uint _22917 = 276u + _22887;
                        uint _22925 = 280u + _22887;
                        precise float _22933 = _22904.x + _22902;
                        precise float _22934 = _22904.y + _22903;
                        precise float _22935 = _22861 * _22933;
                        bool _22936 = _22861 == 0.0f;
                        float _22939 = (_22936 || (_22933 == 0.0f)) ? 0.0f : _22935;
                        precise float _22940 = _22869 * _22934;
                        bool _22941 = _22869 == 0.0f;
                        float _22944 = (_22941 || (_22934 == 0.0f)) ? 0.0f : _22940;
                        precise float _22945 = 1.0f / _22845;
                        float _22946 = mad(_22845, _22939, -0.5f);
                        float _22947 = mad(_22853, _22944, -0.5f);
                        float _22948 = mad(_22939, 2.0f, -1.0f);
                        float _22953 = frac(_22947);
                        float _22955 = (_22953 >= 1.0f) ? 0.999999940395355224609375f : _22953;
                        float _22956 = frac(_22946);
                        float _22958 = (_22956 >= 1.0f) ? 0.999999940395355224609375f : _22956;
                        bool _22960 = abs(mad(_22944, 2.0f, -1.0f)) < 1.0f;
                        precise float _22961 = 1.0f + floor(_22946);
                        precise float _22962 = 1.0f + floor(_22947);
                        precise float _22963 = 1.0f - _22955;
                        bool _22965 = abs(_22948) < 1.0f;
                        precise float _22966 = _22961 * _22945;
                        bool _22967 = _22961 == 0.0f;
                        precise float _22971 = _22962 * _22908;
                        bool _22972 = _22962 == 0.0f;
                        bool _22973 = _22908 == 0.0f;
                        precise float _22976 = 1.0f - _22958;
                        precise float _22977 = _22963 * _22958;
                        bool _22978 = _22963 == 0.0f;
                        bool _22979 = _22958 == 0.0f;
                        float _22981 = (_22978 || _22979) ? 0.0f : _22977;
                        float4 _22985 = heap_Texture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((min((((_104 + 160u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0))), NULL_SLOT)).GatherRed(_61, float2((_22967 || (_22945 == 0.0f)) ? 0.0f : _22966, (_22972 || _22973) ? 0.0f : _22971));
                        uint _22987 = asuint(_22985.x);
                        uint _22989 = asuint(_22985.y);
                        uint _22991 = asuint(_22985.z);
                        uint _22993 = asuint(_22985.w);
                        precise float _22994 = _22955 * _22958;
                        bool _22995 = _22955 == 0.0f;
                        float _22997 = (_22995 || _22979) ? 0.0f : _22994;
                        precise float _22998 = _22963 * _22976;
                        bool _22999 = _22976 == 0.0f;
                        float _23001 = (_22978 || _22999) ? 0.0f : _22998;
                        precise float _23003 = _22976 * _22955;
                        float _23005 = (_22999 || _22995) ? 0.0f : _23003;
                        float _23007 = float(_22993 & 255u);
                        float _23009 = float(_22991 & 255u);
                        float _23011 = float(_22987 & 255u);
                        float _23013 = float(_22989 & 255u);
                        uint _23015 = (_22991 >> 8u) & 15u;
                        precise float _23016 = 0.0039215688593685626983642578125f * _23007;
                        float _23018 = (_23007 == 0.0f) ? 0.0f : _23016;
                        uint _23020 = (_22987 >> 8u) & 15u;
                        uint _23022 = (_22989 >> 8u) & 15u;
                        precise float _23023 = 0.0039215688593685626983642578125f * _23009;
                        float _23025 = (_23009 == 0.0f) ? 0.0f : _23023;
                        uint _23027 = (_22993 >> 8u) & 15u;
                        precise float _23028 = 0.0039215688593685626983642578125f * _23011;
                        float _23030 = (_23011 == 0.0f) ? 0.0f : _23028;
                        precise float _23031 = 0.0039215688593685626983642578125f * _23013;
                        float _23033 = (_23013 == 0.0f) ? 0.0f : _23031;
                        float _23035 = float(_23015 & 255u);
                        precise float _23036 = _23025 * _23025;
                        float _23038 = (_23025 == 0.0f) ? 0.0f : _23036;
                        precise float _23041 = _23030 * _23030;
                        precise float _23048 = _23018 * _23018;
                        precise float _23051 = _23033 * _23033;
                        uint _23519;
                        uint _23520;
                        uint _23521;
                        uint _23522;
                        if (_22960 ? (!_22965) : true)
                        {
                            _23519 = 1065353216u;
                            _23520 = asuint(_23001);
                            _23521 = 4294967295u;
                            _23522 = _19771;
                        }
                        else
                        {
                            precise float _23068 = _22903 + _22903;
                            precise float _23069 = _22861 * _22961;
                            precise float _23072 = 1.0f - mad(_22869, _22934, _22944);
                            precise float _23073 = _20839 + _20839;
                            precise float _23074 = _22869 * _22962;
                            float _23079 = abs(_22780);
                            precise float _23080 = _23079 * _23073;
                            float _23084 = ((_23079 == 0.0f) || (_23073 == 0.0f)) ? 0.0f : _23080;
                            uint _23089 = asuint(asfloat(table_lists.Load<uint>((_169 >> 2u) * 4 + 0)));
                            bool _23091 = (_23089 >> 31u) != 0u;
                            uint _23094 = _23091 ? (_23089 << 4u) : 0u;
                            uint _23095 = min((_23091 ? HEAP_VIEW_SLOT : _23089), NULL_SLOT);
                            uint _23098 = min(_23094, 2147483584u) >> 2u;
                            float3 _23108 = asfloat(uint3(heap_ByteAddressBuffer(_23095).Load<uint>(_23098 * 4 + 0), heap_ByteAddressBuffer(_23095).Load<uint>((_23098 + 1u) * 4 + 0), heap_ByteAddressBuffer(_23095).Load<uint>((_23098 + 2u) * 4 + 0)));
                            uint _23114 = min((_23094 + 16u), 2147483584u) >> 2u;
                            float3 _23124 = asfloat(uint3(heap_ByteAddressBuffer(_23095).Load<uint>(_23114 * 4 + 0), heap_ByteAddressBuffer(_23095).Load<uint>((_23114 + 1u) * 4 + 0), heap_ByteAddressBuffer(_23095).Load<uint>((_23114 + 2u) * 4 + 0)));
                            uint _23130 = min((_23094 + 32u), 2147483584u) >> 2u;
                            float3 _23140 = asfloat(uint3(heap_ByteAddressBuffer(_23095).Load<uint>(_23130 * 4 + 0), heap_ByteAddressBuffer(_23095).Load<uint>((_23130 + 1u) * 4 + 0), heap_ByteAddressBuffer(_23095).Load<uint>((_23130 + 2u) * 4 + 0)));
                            uint _23146 = min((_23094 + 48u), 2147483584u) >> 2u;
                            float3 _23156 = asfloat(uint3(heap_ByteAddressBuffer(_23095).Load<uint>(_23146 * 4 + 0), heap_ByteAddressBuffer(_23095).Load<uint>((_23146 + 1u) * 4 + 0), heap_ByteAddressBuffer(_23095).Load<uint>((_23146 + 2u) * 4 + 0)));
                            float _23157 = _23156.x;
                            float _23158 = _23156.y;
                            float _23159 = _23156.z;
                            uint _23164 = asuint(asfloat(table_lists.Load<uint>((_139 >> 2u) * 4 + 0)));
                            uint _23165 = min(_23164, NULL_SLOT);
                            uint _23174 = asuint(asfloat(view_shifts.Load<uint>((min((min(_23164, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                            uint _23175 = 16u + _23174;
                            uint _23183 = 20u + _23174;
                            uint _23191 = 24u + _23174;
                            uint _23199 = 28u + _23174;
                            uint _23210 = 32u + _23174;
                            uint _23218 = 36u + _23174;
                            uint _23226 = 40u + _23174;
                            uint _23234 = 44u + _23174;
                            uint _23242 = 48u + _23174;
                            precise float _23250 = _22902 + _22902;
                            precise float _23251 = (-0.0f) - _23068;
                            float _23252 = mad(_23251, _22869, 1.0f);
                            float4 _23264 = heap_Texture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((min((((_104 + 224u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0))), NULL_SLOT)).GatherRed(_61, float2((_22936 || _22967) ? 0.0f : _23069, (_22941 || _22972) ? 0.0f : _23074));
                            float _23269 = mad(_23250, _22861, -1.0f);
                            precise float _23272 = _23084 * _22908;
                            float _23275 = ((_23084 == 0.0f) || _22973) ? 0.0f : _23272;
                            float _23281 = mad(_23124.x, _22948, mad(_23124.y, _23072, _23124.z));
                            float _23283 = mad(_23108.x, _22948, mad(_23108.y, _23072, _23108.z));
                            float _23284 = mad(asfloat(heap_ByteAddressBuffer(_23165).Load<uint>((min(((_23199 < _23174) ? 28u : _23199), 2147483584u) >> 2u) * 4 + 0)), _23269, mad(_23252, asfloat(heap_ByteAddressBuffer(_23165).Load<uint>((min(((_23210 < _23174) ? 32u : _23210), 2147483584u) >> 2u) * 4 + 0)), asfloat(heap_ByteAddressBuffer(_23165).Load<uint>((min(((_23218 < _23174) ? 36u : _23218), 2147483584u) >> 2u) * 4 + 0))));
                            float _23285 = mad(_23140.x, _22948, mad(_23140.y, _23072, _23140.z));
                            precise float _23287 = ((((1065353216u | _20052) & 2147483647u) == 0u) ? asfloat(1065353216u & _20052) : max(1.0f, asfloat(_20052))) * asfloat((_22960 && (_22965 && (0.0f > _22780))) ? 1077936128u : 1099956224u);
                            float _23288 = mad(asfloat(heap_ByteAddressBuffer(_23165).Load<uint>((min(((_23175 < _23174) ? 16u : _23175), 2147483584u) >> 2u) * 4 + 0)), _23269, mad(_23252, asfloat(heap_ByteAddressBuffer(_23165).Load<uint>((min(((_23183 < _23174) ? 20u : _23183), 2147483584u) >> 2u) * 4 + 0)), asfloat(heap_ByteAddressBuffer(_23165).Load<uint>((min(((_23191 < _23174) ? 24u : _23191), 2147483584u) >> 2u) * 4 + 0))));
                            float _23289 = mad(asfloat(heap_ByteAddressBuffer(_23165).Load<uint>((min(((_23226 < _23174) ? 40u : _23226), 2147483584u) >> 2u) * 4 + 0)), _23269, mad(_23252, asfloat(heap_ByteAddressBuffer(_23165).Load<uint>((min(((_23234 < _23174) ? 44u : _23234), 2147483584u) >> 2u) * 4 + 0)), asfloat(heap_ByteAddressBuffer(_23165).Load<uint>((min(((_23242 < _23174) ? 48u : _23242), 2147483584u) >> 2u) * 4 + 0))));
                            precise float _23290 = _23287 * _23275;
                            float _23294 = ((_23287 == 0.0f) || (_23275 == 0.0f)) ? 0.0f : _23290;
                            float _23295 = abs(_23264.z);
                            precise float _23296 = _23281 * _23295;
                            bool _23297 = _23281 == 0.0f;
                            bool _23298 = _23295 == 0.0f;
                            float _23301 = abs(_23264.y);
                            precise float _23302 = _23281 * _23301;
                            bool _23303 = _23301 == 0.0f;
                            float _23306 = abs(_23264.w);
                            precise float _23307 = _23281 * _23306;
                            bool _23308 = _23306 == 0.0f;
                            precise float _23311 = _23283 * _23306;
                            bool _23312 = _23283 == 0.0f;
                            precise float _23315 = _23285 * _23306;
                            bool _23316 = _23285 == 0.0f;
                            precise float _23319 = _23283 * _23295;
                            precise float _23322 = (-0.0f) - ((_23297 || _23298) ? 0.0f : _23296);
                            float _23324 = abs(_23264.x);
                            precise float _23325 = _23281 * _23324;
                            bool _23326 = _23324 == 0.0f;
                            precise float _23329 = _23283 * _23301;
                            precise float _23332 = (-0.0f) - ((_23297 || _23303) ? 0.0f : _23302);
                            precise float _23334 = (-0.0f) - ((_23297 || _23308) ? 0.0f : _23307);
                            precise float _23336 = _23285 * _23295;
                            precise float _23339 = _23285 * _23301;
                            precise float _23342 = (-0.0f) - ((_23297 || _23326) ? 0.0f : _23325);
                            precise float _23344 = (-0.0f) - ((_23312 || _23298) ? 0.0f : _23319);
                            precise float _23346 = _23158 + mad(_23284, _23079, _23322);
                            precise float _23347 = (-0.0f) - ((_23312 || _23303) ? 0.0f : _23329);
                            precise float _23349 = _23283 * _23324;
                            precise float _23352 = _23158 + mad(_23284, _23079, _23332);
                            precise float _23353 = (-0.0f) - ((_23312 || _23308) ? 0.0f : _23311);
                            precise float _23355 = _23158 + mad(_23284, _23079, _23334);
                            precise float _23356 = (-0.0f) - ((_23316 || _23298) ? 0.0f : _23336);
                            precise float _23358 = (-0.0f) - ((_23316 || _23303) ? 0.0f : _23339);
                            precise float _23360 = (-0.0f) - asfloat(heap_ByteAddressBuffer(_22878).Load<uint>((min(((_22917 < _22887) ? 276u : _22917), 2147483584u) >> 2u) * 4 + 0));
                            precise float _23361 = _23360 * _23346;
                            bool _23362 = _23360 == 0.0f;
                            bool _23363 = _23346 == 0.0f;
                            precise float _23366 = _23157 + mad(_23288, _23079, _23344);
                            precise float _23367 = _23346 * _23346;
                            precise float _23369 = _23285 * _23324;
                            precise float _23372 = (-0.0f) - ((_23312 || _23326) ? 0.0f : _23349);
                            precise float _23374 = _23157 + mad(_23288, _23079, _23347);
                            precise float _23375 = _23360 * _23352;
                            bool _23376 = _23352 == 0.0f;
                            precise float _23379 = _23352 * _23352;
                            precise float _23381 = _23158 + mad(_23284, _23079, _23342);
                            precise float _23382 = (-0.0f) - ((_23316 || _23308) ? 0.0f : _23315);
                            precise float _23384 = _23360 * _23355;
                            bool _23385 = _23355 == 0.0f;
                            precise float _23388 = _23157 + mad(_23288, _23079, _23353);
                            precise float _23389 = _23355 * _23355;
                            precise float _23391 = (-0.0f) - ((_23316 || _23326) ? 0.0f : _23369);
                            precise float _23393 = _23157 + mad(_23288, _23079, _23372);
                            precise float _23394 = _23360 * _23381;
                            bool _23395 = _23381 == 0.0f;
                            precise float _23398 = _23159 + mad(_23289, _23079, _23356);
                            precise float _23399 = (-0.0f) - asfloat(heap_ByteAddressBuffer(_22878).Load<uint>((min(((_22909 < _22887) ? 272u : _22909), 2147483584u) >> 2u) * 4 + 0));
                            precise float _23402 = _23381 * _23381;
                            precise float _23404 = _23159 + mad(_23289, _23079, _23358);
                            precise float _23407 = _23159 + mad(_23289, _23079, _23382);
                            precise float _23410 = (-0.0f) - asfloat(heap_ByteAddressBuffer(_22878).Load<uint>((min(((_22925 < _22887) ? 280u : _22925), 2147483584u) >> 2u) * 4 + 0));
                            float _23411 = mad(_23410, _23398, mad(_23399, _23366, (_23362 || _23363) ? 0.0f : _23361));
                            precise float _23413 = _23159 + mad(_23289, _23079, _23391);
                            float _23416 = mad(_23410, _23404, mad(_23399, _23374, (_23362 || _23376) ? 0.0f : _23375));
                            float _23418 = mad(_23410, _23407, mad(_23399, _23388, (_23362 || _23385) ? 0.0f : _23384));
                            float _23420 = mad(_23410, _23413, mad(_23399, _23393, (_23362 || _23395) ? 0.0f : _23394));
                            precise float _23422 = (-0.0f) - _23411;
                            precise float _23424 = (-0.0f) - _23416;
                            precise float _23426 = (-0.0f) - _23418;
                            precise float _23428 = (-0.0f) - _23420;
                            float _23450 = asfloat((_22960 && (_22965 && ((0u != _23015) && (sqrt(mad(_23422, _23411, mad(_23398, _23398, mad(_23366, _23366, _23363 ? 0.0f : _23367)))) < _23294)))) ? 1065353216u : 0u);
                            precise float _23451 = _22981 * _23450;
                            float _23455 = ((_22981 == 0.0f) || (_23450 == 0.0f)) ? 0.0f : _23451;
                            float _23456 = asfloat((_22960 && (_22965 && ((0u != _23022) && (sqrt(mad(_23424, _23416, mad(_23404, _23404, mad(_23374, _23374, _23376 ? 0.0f : _23379)))) < _23294)))) ? 1065353216u : 0u);
                            precise float _23457 = _22997 * _23456;
                            float _23461 = ((_22997 == 0.0f) || (_23456 == 0.0f)) ? 0.0f : _23457;
                            float _23466 = asfloat((_22960 && (_22965 && ((0u != _23027) && (sqrt(mad(_23426, _23418, mad(_23407, _23407, mad(_23388, _23388, _23385 ? 0.0f : _23389)))) < _23294)))) ? 1065353216u : 0u);
                            precise float _23467 = _23001 * _23466;
                            float _23471 = ((_23001 == 0.0f) || (_23466 == 0.0f)) ? 0.0f : _23467;
                            float _23473 = asfloat((_22960 && (_22965 && ((0u != _23020) && (sqrt(mad(_23428, _23420, mad(_23413, _23413, mad(_23393, _23393, _23395 ? 0.0f : _23402)))) < _23294)))) ? 1065353216u : 0u);
                            precise float _23475 = _23005 * _23473;
                            float _23479 = ((_23005 == 0.0f) || (_23473 == 0.0f)) ? 0.0f : _23475;
                            precise float _23481 = mad(_23001, _23466, _23455) + mad(_23005, _23473, _23461);
                            uint _24605;
                            uint _24606;
                            uint _24607;
                            uint _24608;
                            if (9.9999997473787516355514526367188e-05f < _23481)
                            {
                                precise float _23483 = 1.0f / _23481;
                                precise float _23484 = _23483 * _23455;
                                bool _23485 = _23483 == 0.0f;
                                float _23488 = (_23485 || (_23455 == 0.0f)) ? 0.0f : _23484;
                                precise float _23489 = _23483 * _23471;
                                float _23492 = (_23485 || (_23471 == 0.0f)) ? 0.0f : _23489;
                                precise float _23493 = _23483 * _23461;
                                float _23496 = (_23485 || (_23461 == 0.0f)) ? 0.0f : _23493;
                                precise float _23497 = _23483 * _23479;
                                float _23500 = (_23485 || (_23479 == 0.0f)) ? 0.0f : _23497;
                                precise float _23502 = _23035 * _23488;
                                bool _23504 = _23488 == 0.0f;
                                precise float _23507 = _23038 * _23488;
                                _24605 = asuint(mad(float(_23020 & 255u), _23500, mad(float(_23022 & 255u), _23496, mad(float(_23027 & 255u), _23492, ((_23035 == 0.0f) || _23504) ? 0.0f : _23502))));
                                _24606 = asuint(_23500);
                                _24607 = 0u;
                                _24608 = asuint(mad((_23030 == 0.0f) ? 0.0f : _23041, _23500, mad((_23033 == 0.0f) ? 0.0f : _23051, _23496, mad((_23018 == 0.0f) ? 0.0f : _23048, _23492, ((_23038 == 0.0f) || _23504) ? 0.0f : _23507))));
                            }
                            else
                            {
                                _24605 = 1065353216u;
                                _24606 = asuint(_23479);
                                _24607 = 4294967295u;
                                _24608 = _19771;
                            }
                            _23519 = _24605;
                            _23520 = _24606;
                            _23521 = _24607;
                            _23522 = _24608;
                        }
                        bool _23523 = 4294967295u == _23521;
                        precise float _23526 = 1.0f / abs(_22780);
                        precise float _23529 = (-0.0f) - _12848;
                        _23543 = _23519;
                        _23544 = (0u != (_23523 ? ((_23523 && (abs(asfloat(_23523 ? asuint(mad(_23529, asfloat(_23523 ? asuint(_23526) : _23520), 1.0f)) : _23520)) >= asfloat(_20051))) ? uint(_23523) : 0u) : 0u)) ? 4294967295u : 0u;
                        _23545 = _23522;
                    }
                    uint _23635;
                    uint _23636;
                    if (4294967295u == _23544)
                    {
                        precise float _23549 = 1.0f / abs(asfloat(_20026));
                        float _23550 = asfloat(_20030);
                        precise float _23551 = 0.25f * _23550;
                        bool _23552 = _23550 == 0.0f;
                        precise float _23554 = 1.0f / _12848;
                        float _23555 = asfloat(_19771);
                        precise float _23559 = 1.0f / abs(asfloat(_20027));
                        precise float _23561 = (-0.0f) - abs(_22780);
                        float _23563 = asfloat(_19992);
                        precise float _23567 = 1.0f / abs(asfloat(_20005));
                        bool _23570 = 0.02500000037252902984619140625f > abs(mad(_23561, _23549, 1.0f));
                        float _23571 = asfloat(_20001);
                        bool _23576 = 0.02500000037252902984619140625f > abs(mad(_23561, _23554, 1.0f));
                        bool _23579 = 0.02500000037252902984619140625f > abs(mad(_23561, _23559, 1.0f));
                        bool _23583 = 0.02500000037252902984619140625f > abs(mad(_23561, _23567, 1.0f));
                        uint _24603;
                        uint _24604;
                        if (_23570 ? false : (_23576 ? false : (_23579 ? false : (!_23583))))
                        {
                            _24603 = 0u;
                            _24604 = asuint(mad(0.25f, _23571, mad(0.25f, _23563, mad(0.25f, _23555, _23552 ? 0.0f : _23551))));
                        }
                        else
                        {
                            float _23590 = asfloat(_23576 ? 1065353216u : 0u);
                            float _23591 = asfloat(_23570 ? 1065353216u : 0u);
                            precise float _23592 = _23590 + _23591;
                            float _23593 = asfloat(_23583 ? 1065353216u : 0u);
                            float _23594 = asfloat(_23579 ? 1065353216u : 0u);
                            precise float _23595 = _23593 + _23594;
                            precise float _23596 = _23592 + _23595;
                            precise float _23597 = 1.0f / _23596;
                            precise float _23598 = _23597 * _23591;
                            bool _23599 = _23597 == 0.0f;
                            float _23602 = (_23599 || (_23591 == 0.0f)) ? 0.0f : _23598;
                            precise float _23603 = _23597 * _23590;
                            float _23606 = (_23599 || (_23590 == 0.0f)) ? 0.0f : _23603;
                            precise float _23607 = _23597 * _23594;
                            float _23610 = (_23599 || (_23594 == 0.0f)) ? 0.0f : _23607;
                            precise float _23611 = _23597 * _23593;
                            float _23614 = (_23599 || (_23593 == 0.0f)) ? 0.0f : _23611;
                            precise float _23615 = _23550 * _23602;
                            bool _23616 = _23602 == 0.0f;
                            float _23619 = asfloat(_20041);
                            precise float _23620 = _23619 * _23602;
                            _24603 = asuint(mad(asfloat(_20036), _23614, mad(asfloat(_20037), _23610, mad(asfloat(_20032), _23606, ((_23619 == 0.0f) || _23616) ? 0.0f : _23620))));
                            _24604 = asuint(mad(_23571, _23614, mad(_23563, _23610, mad(_23555, _23606, (_23552 || _23616) ? 0.0f : _23615))));
                        }
                        _23635 = _24603;
                        _23636 = _24604;
                    }
                    else
                    {
                        _23635 = _23543;
                        _23636 = _23545;
                    }
                    uint _23639 = (0.000244140625f <= asfloat(_23636)) ? _23636 : 0u;
                    float _23645 = asfloat(_23639);
                    uint _23660;
                    uint _23661;
                    uint _23662;
                    if (countbits(WaveActiveBallot(!(asfloat(WaveReadLaneAt(_23639, firstbitlow(WaveActiveBallot(true).x))) == _23645)).x) != 0u)
                    {
                        _23660 = 0u;
                        _23661 = 0u;
                        _23662 = 0u;
                    }
                    else
                    {
                        _23660 = _22717;
                        _23661 = ((0u != _22718) && (0.0f == _23645)) ? 128u : 0u;
                        _23662 = ((0u != _22719) && (1.0f == _23645)) ? 32u : 0u;
                    }
                    precise float _23665 = 0.5f + asfloat(_23635);
                    uint _23666 = uint(_23665);
                    heap_RWTexture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((_20738 >> 2u) * 4 + 0))), NULL_SLOT))[uint2(_12304, _12305)] = asfloat((((15u < _23666) ? 15u : _23666) << 8u) | uint(mad(255.0f, sqrt(_23645), 0.5f))).xxxx;
                    uint _23701;
                    if (_19984)
                    {
                        _23701 = 0u;
                    }
                    else
                    {
                        bool _23688 = !(!(0.0f <= _19801));
                        uint _24602;
                        if (countbits(WaveActiveBallot(_23688).x) != 0u)
                        {
                            _24602 = (((countbits(WaveActiveBallot(_19777 ? false : _23688).x) != 0u) ? 0u : 1u) != 0u) ? 16u : 0u;
                        }
                        else
                        {
                            _24602 = 0u;
                        }
                        _23701 = _24602;
                    }
                    float _23723 = asfloat(_20794);
                    precise float _23724 = 0.02083333395421504974365234375f * _23723;
                    heap_RWTexture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((_114 >> 2u) * 4 + 0))), NULL_SLOT))[uint2(_131, _134)] = asfloat(((_23661 | (_19984 ? 2u : 0u)) | _23662) | _23701).xxxx;
                    bool _23731 = _23660 != 0u;
                    float _23734 = asfloat(_23731 ? 0u : asuint((_23723 == 0.0f) ? 0.0f : _23724));
                    heap_RWTexture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((min((((_104 + 288u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0))), NULL_SLOT))[uint2(_131, _134)] = float4(_23734, asfloat(_23731 ? 0u : 1065353216u), _23734, _23734);
                }
                _25136 = _25135;
            }
            _24517 = _25136;
        }
        else
        {
            _24517 = _25131;
        }
        if (_24517)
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
