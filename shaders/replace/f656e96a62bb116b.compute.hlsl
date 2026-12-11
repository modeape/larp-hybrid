// f656e96a62bb116b, compute: RTShadowTrace32TemporalHQ_OneOver8RPPFarOnly.
//
// The layer's translation of the console program, its walks left in, turned into HLSL
// (bindings restored as the translation makes them), with these changes, each marked where it is:
// - each walk of the console's ray-tracing structure (`// site N`) is a host ray query of the structure view
//   the walk reads (f656e96a62bb116b.compute.views); the root load before it (header +48) is the constant 1, so the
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
// | 0 | far | 0x1da8 | 0x2ca8 | scene0 | _3805 (v30) | _3841 (v47) | asfloat(1166016512u) | 65535u > v50 (0x2bcc) | _7346 v43 BaryJ _7347 v44 CommittedTOrEntry _7348 v45 BaryI _7349 v46 Hit _7350 v49 Instance _7351 v50 count _7352 scratch | Contribution, Base, Geometry, Base, Primitive |
// | 1 | far | 0x94c8 | 0xa3b0 | scene0 | _19288 (v7) | _19318 (v37) | asfloat(1166016512u) | 65535u > v40 (0xa2d4) | _22782 v33 BaryJ _22783 v34 BaryI _22784 v35 CommittedTOrEntry _22785 v36 Hit _22786 v39 Instance _22787 v40 count _22788 scratch | Contribution, Base, Geometry, Base, Primitive |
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
static bool _32396;

static const uint _72[52] = { 0u, 0u, 0u, 2u, 1u, 1u, 1u, 3u, 0u, 1u, 0u, 3u, 1u, 0u, 1u, 2u, 3212902400u, 3214868480u, 3214868480u, 3214868480u, 3214868480u, 3214868480u, 3214868480u, 3214868480u, 3214868480u, 3214868480u, 3214868480u, 3214868480u, 3214868480u, 3214868480u, 3214868480u, 3214868480u, 3214868480u, 3214868480u, 3214868480u, 3214868480u, 3214868480u, 3214868480u, 3214868480u, 3214868480u, 3214868480u, 3214868480u, 3214868480u, 3214868480u, 3214868480u, 3214868480u, 3214868480u, 3214868480u, 3214868480u, 3214868480u, 3214868480u, 3214868480u };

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

// The host top levels of the structure views (f656e96a62bb116b.compute.views).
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

groupshared uint _78[512];

uint spvPackHalf2x16(float2 value)
{
    uint2 Packed = f32tof16(value);
    return Packed.x | (Packed.y << 16);
}

float2 spvUnpackHalf2x16(uint value)
{
    return f16tof32(uint2(value & 0xffff, value >> 16));
}

// The candidate body of site 0 (console C 0x2860 .. J 0x2a9c): the walk's, as the translation has it,
// with what it reads of the walk from the query (header). Arguments: a0 _164, a1 _1974, a2 _3775, a3 _1972, a4 _3774, a5 _1984, a6 _3776, a7 _64.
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

// The candidate body of site 1 (console C 0x9f90 .. J 0xa1a4): the walk's, as the translation has it,
// with what it reads of the walk from the query (header). Arguments: a0 _19262, a1 _17526, a2 _19256, a3 _17539, a4 _19257, a5 _164, a6 _17528, a7 _19258, a8 _64.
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
    uint _89 = WaveReadLaneFirst(gl_LocalInvocationIndex);
    uint _94 = (_89 & 4294967264u) + WaveGetLaneIndex();
    uint _95 = _94 % 8u;
    uint _98 = (_94 / 8u) % 4u;
    uint4 _104 = asuint(_58_m0[1u]);
    uint _105 = _104.y;
    uint _107 = (gl_WorkGroupID.x << 3u) + _95;
    uint _114 = min((((_105 + 320u) >> 5u) << 2u), 2147483584u);
    uint _128 = (gl_WorkGroupID.y << 2u) + _98;
    uint _131 = (_107 >> 2u) & 536870911u;
    uint _134 = (_128 >> 1u) & 536870911u;
    uint _139 = min((((_105 + 96u) >> 5u) << 2u), 2147483584u);
    uint _144 = asuint(asfloat(table_lists.Load<uint>((_139 >> 2u) * 4 + 0)));
    uint _145 = min(_144, NULL_SLOT);
    uint _156 = asuint(asfloat(view_shifts.Load<uint>((min((min(_144, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
    uint _157 = _107 << 1u;
    uint _158 = _128 << 2u;
    float4 _159 = heap_RWTexture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((_114 >> 2u) * 4 + 0))), NULL_SLOT))[uint2(_131, _134)].xxxx;
    uint _164 = _104.x;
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
    uint _228 = ((_98 << 3u) + _95) + _226;
    uint _232 = ((7u & _228) << 3u) + 61552u;
    uint _235 = (_232 - 61552u) >> 2u;
    uint _241 = _72[(_235 > 51u) ? 51u : _235];
    uint _244 = ((_232 + 4u) - 61552u) >> 2u;
    uint _248 = _72[(_244 > 51u) ? 51u : _244];
    uint _249 = _241 + _157;
    uint _250 = _248 + _158;
    float _251 = float(_249);
    float _252 = float(_250);
    precise float _253 = 0.5f + _251;
    precise float _255 = 0.5f + _252;
    precise float _256 = _214 * _253;
    precise float _257 = _223 * _255;
    uint _267 = _104.w;
    uint4 _270 = asuint(_58_m0[2u]);
    uint _271 = _270.x;
    uint _272 = _270.y;
    if (!((0.0f > _256) || ((1.0f <= _256) || ((0.0f > _257) || (1.0f <= _257)))))
    {
        uint _277 = min((((_105 + 192u) >> 5u) << 2u), 2147483584u);
        uint _291 = min((((_164 + 800u) >> 5u) << 2u), 2147483584u);
        uint _304 = asuint(asfloat(table_lists.Load<uint>((_139 >> 2u) * 4 + 0)));
        uint _305 = min(_304, NULL_SLOT);
        uint _314 = asuint(asfloat(view_shifts.Load<uint>((min((min(_304, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
        uint _315 = 4u + _314;
        float _322 = asfloat(heap_ByteAddressBuffer(_305).Load<uint>((min(((_315 < _314) ? 4u : _315), 2147483584u) >> 2u) * 4 + 0));
        uint _323 = 8u + _314;
        float _330 = asfloat(heap_ByteAddressBuffer(_305).Load<uint>((min(((_323 < _314) ? 8u : _323), 2147483584u) >> 2u) * 4 + 0));
        uint _331 = 12u + _314;
        float4 _340 = heap_Texture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((_277 >> 2u) * 4 + 0))), NULL_SLOT)).Load(int3(uint2(_249, _250), 0u));
        float _342 = _340.x;
        uint _346 = asuint(heap_Texture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((_291 >> 2u) * 4 + 0))), NULL_SLOT)).Load(int3(uint2(_249, _250), 0u)).y);
        precise float _347 = asfloat(heap_ByteAddressBuffer(_305).Load<uint>((min(((_331 < _314) ? 12u : _331), 2147483584u) >> 2u) * 4 + 0)) + 1.0f;
        precise float _349 = _347 - _342;
        precise float _354 = 1.0f / _349;
        precise float _359 = _330 * _354;
        bool _360 = _330 == 0.0f;
        float _363 = (_360 || (_354 == 0.0f)) ? 0.0f : _359;
        precise float _366 = (-0.0f) - _363;
        float _368 = ((1u == (3u & _346)) || ((2u == (7u & _346)) || (1u == (1u & (_346 >> 6u))))) ? _366 : _363;
        uint _369 = asuint(_368);
        bool _370 = 0.0f == _342;
        bool _32381;
        bool _33054;
        if (_370)
        {
            uint _376 = min(asuint(asfloat(table_lists.Load<uint>((_277 >> 2u) * 4 + 0))), NULL_SLOT);
            uint _379 = 4294967294u & _249;
            uint _381 = 1u | _249;
            uint _382 = 4294967294u & _250;
            uint _383 = 1u | _250;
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
                _428 = asuint(_347);
            }
            bool _32383;
            bool _33053;
            if (_416)
            {
                _33053 = false;
                _32383 = true;
            }
            else
            {
                uint _471 = asuint(heap_Texture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((_291 >> 2u) * 4 + 0))), NULL_SLOT)).Load(int3(uint2(_413, _414), 0u)).y);
                uint _474 = ((7u & (3u + _228)) << 3u) + 61552u;
                uint _475 = ((7u & (5u + _228)) << 3u) + 61552u;
                uint _476 = ((7u & (4294967295u + _228)) << 3u) + 61552u;
                uint _477 = ((7u & (6u + _228)) << 3u) + 61552u;
                uint _478 = ((7u & (1u + _228)) << 3u) + 61552u;
                uint _479 = ((7u & (4u + _228)) << 3u) + 61552u;
                uint _480 = ((7u & (2u + _228)) << 3u) + 61552u;
                uint _485 = asuint(asfloat(table_lists.Load<uint>((_169 >> 2u) * 4 + 0)));
                bool _487 = (_485 >> 31u) != 0u;
                uint _491 = min((_487 ? HEAP_VIEW_SLOT : _485), NULL_SLOT);
                float _498 = asfloat(heap_ByteAddressBuffer(_491).Load<uint>((min(((_487 ? (_485 << 4u) : 0u) + 208u), 2147483584u) >> 2u) * 4 + 0));
                uint _500 = (_478 - 61552u) >> 2u;
                uint _504 = _72[(_500 > 51u) ? 51u : _500];
                uint _507 = ((_478 + 4u) - 61552u) >> 2u;
                uint _511 = _72[(_507 > 51u) ? 51u : _507];
                uint _513 = (_480 - 61552u) >> 2u;
                uint _517 = _72[(_513 > 51u) ? 51u : _513];
                uint _520 = ((_480 + 4u) - 61552u) >> 2u;
                uint _524 = _72[(_520 > 51u) ? 51u : _520];
                uint _526 = (_474 - 61552u) >> 2u;
                uint _530 = _72[(_526 > 51u) ? 51u : _526];
                uint _533 = ((_474 + 4u) - 61552u) >> 2u;
                uint _537 = _72[(_533 > 51u) ? 51u : _533];
                uint _539 = (_479 - 61552u) >> 2u;
                uint _543 = _72[(_539 > 51u) ? 51u : _539];
                uint _546 = ((_479 + 4u) - 61552u) >> 2u;
                uint _550 = _72[(_546 > 51u) ? 51u : _546];
                uint _552 = (_475 - 61552u) >> 2u;
                uint _556 = _72[(_552 > 51u) ? 51u : _552];
                uint _559 = ((_475 + 4u) - 61552u) >> 2u;
                uint _563 = _72[(_559 > 51u) ? 51u : _559];
                uint _565 = (_477 - 61552u) >> 2u;
                uint _569 = _72[(_565 > 51u) ? 51u : _565];
                uint _572 = ((_477 + 4u) - 61552u) >> 2u;
                uint _576 = _72[(_572 > 51u) ? 51u : _572];
                uint _578 = (_476 - 61552u) >> 2u;
                uint _582 = _72[(_578 > 51u) ? 51u : _578];
                uint _585 = ((_476 + 4u) - 61552u) >> 2u;
                uint _589 = _72[(_585 > 51u) ? 51u : _585];
                precise float _591 = asfloat(_428) - heap_Texture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((_277 >> 2u) * 4 + 0))), NULL_SLOT)).Load(int3(uint2(_413, _414), 0u)).x;
                precise float _596 = 1.0f / _591;
                float _600 = float(_414);
                float _601 = float(_413);
                precise float _603 = 0.5f + _600;
                precise float _604 = _330 * _596;
                float _607 = (_360 || (_596 == 0.0f)) ? 0.0f : _604;
                precise float _608 = _223 * _603;
                float _612 = ((_223 == 0.0f) || (_603 == 0.0f)) ? 0.0f : _608;
                precise float _615 = (-0.0f) - _607;
                float _616 = ((1u == (3u & _471)) || ((2u == (7u & _471)) || (1u == (1u & (_471 >> 6u))))) ? _615 : _607;
                uint _617 = asuint(_616);
                precise float _618 = 0.5f + _601;
                uint _620 = _524 + _158;
                uint _621 = _537 + _158;
                float _622 = abs(_616);
                precise float _623 = _622 + _622;
                precise float _624 = _214 * _618;
                float _628 = ((_214 == 0.0f) || (_618 == 0.0f)) ? 0.0f : _624;
                uint _630 = _589 + _158;
                uint _631 = _576 + _158;
                uint _632 = _563 + _158;
                uint _633 = _511 + _158;
                bool _634 = 0.0f > _616;
                uint _635 = _582 + _157;
                uint _636 = _569 + _157;
                uint _637 = _556 + _157;
                uint _638 = _550 + _158;
                uint _639 = _543 + _157;
                uint _640 = _530 + _157;
                uint _641 = _517 + _157;
                uint _642 = _504 + _157;
                precise float _643 = _498 * _623;
                bool _645 = _623 == 0.0f;
                float _647 = ((_498 == 0.0f) || _645) ? 0.0f : _643;
                uint _648 = 2147483647u & _617;
                uint _1025;
                if (_634)
                {
                    float4 _663 = heap_Texture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((min((((_105 + 256u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0))), NULL_SLOT)).Load(int3(uint2(_413, _414), 0u));
                    float _667 = mad(_214, _663.x, _628);
                    uint _668 = asuint(_667);
                    float _669 = mad(_223, _663.y, _612);
                    uint _670 = asuint(_669);
                    float _671 = mad(_667, 2.0f, -1.0f);
                    bool _676 = abs(_671) < 1.0f;
                    bool _678 = abs(mad(_669, 2.0f, -1.0f)) < 1.0f;
                    precise float _679 = _669 + _669;
                    uint _1018;
                    if (_676 ? (!_678) : true)
                    {
                        _1018 = 0u;
                    }
                    else
                    {
                        uint _690 = asuint(asfloat(table_lists.Load<uint>((min(((_105 >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                        uint _691 = min(_690, NULL_SLOT);
                        uint _700 = asuint(asfloat(view_shifts.Load<uint>((min((min(_690, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                        precise float _714 = 1.0f - _679;
                        float _715 = mad(_612, -2.0f, 1.0f);
                        uint _719 = WaveGetLaneIndex() & 4294967292u;
                        float _729 = asfloat(QuadReadLaneAt(_668, 0u));
                        float _730 = asfloat(QuadReadLaneAt(_670, 0u));
                        precise float _735 = asfloat(QuadReadLaneAt(_668, 1u)) - _729;
                        precise float _736 = asfloat(QuadReadLaneAt(_668, 2u)) - _729;
                        precise float _737 = asfloat(QuadReadLaneAt(_670, 1u)) - _730;
                        precise float _738 = asfloat(QuadReadLaneAt(_670, 2u)) - _730;
                        uint _751 = asuint(asfloat(table_lists.Load<uint>((_169 >> 2u) * 4 + 0)));
                        bool _753 = (_751 >> 31u) != 0u;
                        uint _756 = _753 ? (_751 << 4u) : 0u;
                        uint _757 = min((_753 ? HEAP_VIEW_SLOT : _751), NULL_SLOT);
                        uint _760 = min(_756, 2147483584u) >> 2u;
                        float3 _771 = asfloat(uint3(heap_ByteAddressBuffer(_757).Load<uint>(_760 * 4 + 0), heap_ByteAddressBuffer(_757).Load<uint>((_760 + 1u) * 4 + 0), heap_ByteAddressBuffer(_757).Load<uint>((_760 + 2u) * 4 + 0)));
                        uint _778 = min((_756 + 16u), 2147483584u) >> 2u;
                        float3 _788 = asfloat(uint3(heap_ByteAddressBuffer(_757).Load<uint>(_778 * 4 + 0), heap_ByteAddressBuffer(_757).Load<uint>((_778 + 1u) * 4 + 0), heap_ByteAddressBuffer(_757).Load<uint>((_778 + 2u) * 4 + 0)));
                        uint _795 = min((_756 + 32u), 2147483584u) >> 2u;
                        float3 _805 = asfloat(uint3(heap_ByteAddressBuffer(_757).Load<uint>(_795 * 4 + 0), heap_ByteAddressBuffer(_757).Load<uint>((_795 + 1u) * 4 + 0), heap_ByteAddressBuffer(_757).Load<uint>((_795 + 2u) * 4 + 0)));
                        uint _812 = min((_756 + 48u), 2147483584u) >> 2u;
                        float3 _822 = asfloat(uint3(heap_ByteAddressBuffer(_757).Load<uint>(_812 * 4 + 0), heap_ByteAddressBuffer(_757).Load<uint>((_812 + 1u) * 4 + 0), heap_ByteAddressBuffer(_757).Load<uint>((_812 + 2u) * 4 + 0)));
                        uint _830 = asuint(asfloat(table_lists.Load<uint>((_139 >> 2u) * 4 + 0)));
                        uint _831 = min(_830, NULL_SLOT);
                        uint _840 = asuint(asfloat(view_shifts.Load<uint>((min((min(_830, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                        uint _841 = 16u + _840;
                        uint _849 = 20u + _840;
                        uint _858 = 24u + _840;
                        uint _867 = 28u + _840;
                        uint _876 = 32u + _840;
                        uint _884 = 36u + _840;
                        uint _893 = 40u + _840;
                        uint _902 = 44u + _840;
                        uint _911 = 48u + _840;
                        float _919 = mad(_628, 2.0f, -1.0f);
                        float _925 = mad(_788.x, _671, mad(_788.y, _714, _788.z));
                        uint _926 = 272u + _700;
                        uint _935 = 276u + _700;
                        float _943 = asfloat(heap_ByteAddressBuffer(_691).Load<uint>((min(((_935 < _700) ? 276u : _935), 2147483584u) >> 2u) * 4 + 0));
                        uint _944 = 280u + _700;
                        float _954 = mad(_771.x, _671, mad(_771.y, _714, _771.z));
                        float _956 = mad(_805.x, _671, mad(_805.y, _714, _805.z));
                        float _959 = abs(heap_Texture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((min((((_105 + 224u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0))), NULL_SLOT)).SampleGrad(_61, float2(_667, _669), float2(_735, _737), float2(_736, _738)).x);
                        precise float _960 = _925 * _959;
                        bool _962 = _959 == 0.0f;
                        precise float _965 = _954 * _959;
                        float _969 = asfloat(_648);
                        precise float _970 = (-0.0f) - (((_925 == 0.0f) || _962) ? 0.0f : _960);
                        precise float _972 = _956 * _959;
                        precise float _976 = (-0.0f) - (((_954 == 0.0f) || _962) ? 0.0f : _965);
                        precise float _978 = _822.y + mad(mad(asfloat(heap_ByteAddressBuffer(_831).Load<uint>((min(((_867 < _840) ? 28u : _867), 2147483584u) >> 2u) * 4 + 0)), _919, mad(_715, asfloat(heap_ByteAddressBuffer(_831).Load<uint>((min(((_876 < _840) ? 32u : _876), 2147483584u) >> 2u) * 4 + 0)), asfloat(heap_ByteAddressBuffer(_831).Load<uint>((min(((_884 < _840) ? 36u : _884), 2147483584u) >> 2u) * 4 + 0)))), _969, _970);
                        precise float _979 = (-0.0f) - (((_956 == 0.0f) || _962) ? 0.0f : _972);
                        precise float _981 = _822.x + mad(mad(asfloat(heap_ByteAddressBuffer(_831).Load<uint>((min(((_841 < _840) ? 16u : _841), 2147483584u) >> 2u) * 4 + 0)), _919, mad(_715, asfloat(heap_ByteAddressBuffer(_831).Load<uint>((min(((_849 < _840) ? 20u : _849), 2147483584u) >> 2u) * 4 + 0)), asfloat(heap_ByteAddressBuffer(_831).Load<uint>((min(((_858 < _840) ? 24u : _858), 2147483584u) >> 2u) * 4 + 0)))), _969, _976);
                        precise float _982 = _943 * _978;
                        bool _984 = _978 == 0.0f;
                        precise float _987 = _978 * _978;
                        precise float _989 = _822.z + mad(mad(asfloat(heap_ByteAddressBuffer(_831).Load<uint>((min(((_893 < _840) ? 40u : _893), 2147483584u) >> 2u) * 4 + 0)), _919, mad(_715, asfloat(heap_ByteAddressBuffer(_831).Load<uint>((min(((_902 < _840) ? 44u : _902), 2147483584u) >> 2u) * 4 + 0)), asfloat(heap_ByteAddressBuffer(_831).Load<uint>((min(((_911 < _840) ? 48u : _911), 2147483584u) >> 2u) * 4 + 0)))), _969, _979);
                        precise float _990 = (-0.0f) - asfloat(heap_ByteAddressBuffer(_691).Load<uint>((min(((_926 < _700) ? 272u : _926), 2147483584u) >> 2u) * 4 + 0));
                        precise float _991 = (-0.0f) - (((_943 == 0.0f) || _984) ? 0.0f : _982);
                        precise float _994 = 1.0f / _205;
                        precise float _995 = (-0.0f) - _989;
                        float _996 = mad(_995, asfloat(heap_ByteAddressBuffer(_691).Load<uint>((min(((_944 < _700) ? 280u : _944), 2147483584u) >> 2u) * 4 + 0)), mad(_981, _990, _991));
                        precise float _998 = _322 * _623;
                        float _1001 = ((_322 == 0.0f) || _645) ? 0.0f : _998;
                        precise float _1002 = (-0.0f) - _996;
                        precise float _1004 = _1001 * _994;
                        float _1008 = ((_1001 == 0.0f) || (_994 == 0.0f)) ? 0.0f : _1004;
                        precise float _1010 = 3.0f * _1008;
                        _1018 = (_676 && (_678 && (sqrt(mad(_1002, _996, mad(_989, _989, mad(_981, _981, _984 ? 0.0f : _987)))) > ((_1008 == 0.0f) ? 0.0f : _1010)))) ? 4294967295u : 0u;
                    }
                    _1025 = uint(countbits(WaveActiveBallot(4294967295u == _1018).x) > 16u);
                }
                else
                {
                    _1025 = 0u;
                }
                uint _1030 = min((((_164 + 1664u) >> 5u) << 2u), 2147483584u);
                uint _1042 = min((((_164 + 320u) >> 5u) << 2u), 2147483584u);
                uint _1047 = asuint(asfloat(table_lists.Load<uint>((_1042 >> 2u) * 4 + 0)));
                uint _1048 = min(_1047, NULL_SLOT);
                uint _1057 = asuint(asfloat(view_shifts.Load<uint>((min((min(_1047, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                uint _1075 = asuint(asfloat(table_lists.Load<uint>((_139 >> 2u) * 4 + 0)));
                uint _1076 = min(_1075, NULL_SLOT);
                uint _1085 = asuint(asfloat(view_shifts.Load<uint>((min((min(_1075, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                uint _1086 = 16u + _1085;
                uint _1094 = 20u + _1085;
                uint _1102 = 24u + _1085;
                uint _1110 = 28u + _1085;
                uint _1118 = 32u + _1085;
                uint _1126 = 36u + _1085;
                uint _1134 = 40u + _1085;
                float _1141 = asfloat(heap_ByteAddressBuffer(_1076).Load<uint>((min(((_1134 < _1085) ? 40u : _1134), 2147483584u) >> 2u) * 4 + 0));
                uint _1142 = 44u + _1085;
                float _1149 = asfloat(heap_ByteAddressBuffer(_1076).Load<uint>((min(((_1142 < _1085) ? 44u : _1142), 2147483584u) >> 2u) * 4 + 0));
                uint _1150 = 48u + _1085;
                float _1157 = asfloat(heap_ByteAddressBuffer(_1076).Load<uint>((min(((_1150 < _1085) ? 48u : _1150), 2147483584u) >> 2u) * 4 + 0));
                float _1158 = mad(_612, -2.0f, 1.0f);
                float _1159 = mad(_628, 2.0f, -1.0f);
                uint _1169 = asuint(asfloat(table_lists.Load<uint>((min((((_105 + 416u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                bool _1171 = (_1169 >> 31u) != 0u;
                uint _1174 = _1171 ? (_1169 << 4u) : 0u;
                uint _1175 = min((_1171 ? HEAP_VIEW_SLOT : _1169), NULL_SLOT);
                float3 _1183 = asfloat(uint3(_189, _189, heap_ByteAddressBuffer(_1175).Load<uint>(((min(_1174, 2147483584u) >> 2u) + 2u) * 4 + 0)));
                float _1184 = _1183.z;
                float4 _1185 = heap_Texture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((_1030 >> 2u) * 4 + 0))), NULL_SLOT)).Load(int3(uint2(_413, _414), 0u));
                float3 _1197 = asfloat(uint3(_189, _189, heap_ByteAddressBuffer(_1175).Load<uint>(((min((_1174 + 16u), 2147483584u) >> 2u) + 2u) * 4 + 0)));
                float _1198 = _1197.z;
                float4 _1199 = heap_Texture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((min((((_164 + 1376u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0))), NULL_SLOT)).Load(int3(uint2(_413, _414), 0u));
                uint _1202 = asuint(_1199.x);
                float3 _1212 = asfloat(uint3(_189, _189, heap_ByteAddressBuffer(_1175).Load<uint>(((min((_1174 + 32u), 2147483584u) >> 2u) + 2u) * 4 + 0)));
                float _1213 = _1212.z;
                float _1216 = mad(asfloat(heap_ByteAddressBuffer(_1076).Load<uint>((min(((_1086 < _1085) ? 16u : _1086), 2147483584u) >> 2u) * 4 + 0)), _1159, mad(asfloat(heap_ByteAddressBuffer(_1076).Load<uint>((min(((_1094 < _1085) ? 20u : _1094), 2147483584u) >> 2u) * 4 + 0)), _1158, asfloat(heap_ByteAddressBuffer(_1076).Load<uint>((min(((_1102 < _1085) ? 24u : _1102), 2147483584u) >> 2u) * 4 + 0))));
                float _1217 = mad(_1141, _1159, mad(_1149, _1158, _1157));
                float _1218 = asfloat(_648);
                precise float _1219 = _1216 * _1218;
                bool _1220 = _1216 == 0.0f;
                bool _1221 = _1218 == 0.0f;
                float _1223 = (_1220 || _1221) ? 0.0f : _1219;
                precise float _1224 = _1217 * _1218;
                bool _1225 = _1217 == 0.0f;
                float _1227 = (_1225 || _1221) ? 0.0f : _1224;
                precise float _1228 = 255.0f * _1185.y;
                precise float _1232 = 255.0f * _1185.z;
                precise float _1235 = 255.0f * _1185.w;
                float _1242 = mad(asfloat(heap_ByteAddressBuffer(_1076).Load<uint>((min(((_1110 < _1085) ? 28u : _1110), 2147483584u) >> 2u) * 4 + 0)), _1159, mad(asfloat(heap_ByteAddressBuffer(_1076).Load<uint>((min(((_1118 < _1085) ? 32u : _1118), 2147483584u) >> 2u) * 4 + 0)), _1158, asfloat(heap_ByteAddressBuffer(_1076).Load<uint>((min(((_1126 < _1085) ? 36u : _1126), 2147483584u) >> 2u) * 4 + 0))));
                uint _1244 = (uint((_1185.z == 0.0f) ? 0.0f : _1232) << 8u) | uint((_1185.y == 0.0f) ? 0.0f : _1228);
                precise float _1245 = _1242 * _1218;
                bool _1246 = _1242 == 0.0f;
                float _1248 = (_1246 || _1221) ? 0.0f : _1245;
                float _1257 = mad(0.0004884005174972116947174072265625f, float(4095u & _1244), -1.0f);
                float _1259 = mad(0.0004884005174972116947174072265625f, float((((uint((_1185.w == 0.0f) ? 0.0f : _1235) << 16u) | _1244) >> 12u) & 4095u), -1.0f);
                precise float _1261 = 1.0f - abs(_1257);
                precise float _1264 = _1261 - abs(_1259);
                precise float _1266 = (-0.0f) - _1264;
                float _1272 = clamp(((asuint(_1266) & 2147483647u) == 0u) ? _1266 : max(_1266, _1266), 0.0f, 1.0f);
                precise float _1273 = (-0.0f) - _1272;
                precise float _1276 = ((0.0f <= _1259) ? _1273 : _1272) + _1259;
                uint _1277 = asuint(_1276);
                uint _1279 = 308u + _1057;
                float _1287 = asfloat(heap_ByteAddressBuffer(_1048).Load<uint>((min(((_1279 < _1057) ? 308u : _1279), 2147483584u) >> 2u) * 4 + 0));
                float _1288 = mad(_1199.x, 2.0f, -1.0f);
                uint _1289 = asuint(_1288);
                precise float _1290 = ((0.0f <= _1257) ? _1273 : _1272) + _1257;
                precise float _1291 = _1276 * _1276;
                bool _1292 = _1276 == 0.0f;
                float _1294 = abs(_1288);
                precise float _1295 = 2.879520893096923828125f * _1294;
                float _1298 = (_1294 == 0.0f) ? 0.0f : _1295;
                float _1301 = rsqrt(mad(_1264, _1264, mad(_1290, _1290, _1292 ? 0.0f : _1291)));
                precise float _1302 = _1298 * _1288;
                float _1306 = ((_1298 == 0.0f) || (_1288 == 0.0f)) ? 0.0f : _1302;
                precise float _1307 = _1287 * _1306;
                bool _1308 = _1287 == 0.0f;
                float _1311 = (_1308 || (_1306 == 0.0f)) ? 0.0f : _1307;
                precise float _1313 = _1290 * _1301;
                bool _1315 = _1301 == 0.0f;
                float _1317 = ((_1290 == 0.0f) || _1315) ? 0.0f : _1313;
                uint _1318 = asuint(_1317);
                precise float _1319 = _1276 * _1301;
                float _1321 = (_1292 || _1315) ? 0.0f : _1319;
                uint _1322 = asuint(_1321);
                precise float _1323 = _1301 * _1264;
                float _1326 = (_1315 || (_1264 == 0.0f)) ? 0.0f : _1323;
                uint _1327 = asuint(_1326);
                bool _1328 = !_634;
                precise float _1329 = _1321 * _1242;
                bool _1330 = _1321 == 0.0f;
                precise float _1335 = _1287 * 0.5f;
                uint _1338 = _1328 ? asuint(_1308 ? 0.0f : _1335) : asuint(_1264);
                precise float _1339 = (-0.0f) - _1216;
                precise float _1341 = (-0.0f) - asfloat(_1328 ? asuint((_1330 || _1246) ? 0.0f : _1329) : _1289);
                precise float _1345 = _1287 * (-0.5f);
                uint _1349 = _1328 ? asuint(_1308 ? 0.0f : _1345) : _1289;
                precise float _1350 = (-0.0f) - _1326;
                float _1355 = asfloat(_1328 ? asuint(mad(_1350, _1217, asfloat(_1328 ? asuint(mad(_1317, _1339, _1341)) : _1277))) : _1277);
                precise float _1356 = _1355 * _1311;
                uint _1362 = _1328 ? asuint(((_1355 == 0.0f) || (_1311 == 0.0f)) ? 0.0f : _1356) : _1277;
                float _1363 = abs(_1311);
                float _1364 = asfloat(_1338);
                uint _1367 = asuint(_1363) | _1338;
                float _1374 = asfloat(_1362);
                float _1375 = asfloat(_1349);
                float _1376 = min(_1374, _1375);
                float _1394 = abs(asfloat(_1328 ? asuint(((((_1362 & 2147483647u) > 2139095040u) || ((_1349 & 2147483647u) > 2139095040u)) || ((_1338 & 2147483647u) > 2139095040u)) ? min(_1376, _1364) : max(_1376, min(max(_1374, _1375), _1364))) : _1277));
                precise float _1395 = 1.5f * _1394;
                uint _1415 = asuint(asfloat(table_lists.Load<uint>((min((((_164 + 288u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                uint _1416 = min(_1415, NULL_SLOT);
                uint _1425 = asuint(asfloat(view_shifts.Load<uint>((min((min(_1415, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                uint _1429 = min((_1174 + 528u), 2147483584u) >> 2u;
                float4 _1442 = asfloat(uint4(heap_ByteAddressBuffer(_1175).Load<uint>(_1429 * 4 + 0), heap_ByteAddressBuffer(_1175).Load<uint>((_1429 + 1u) * 4 + 0), heap_ByteAddressBuffer(_1175).Load<uint>((_1429 + 2u) * 4 + 0), heap_ByteAddressBuffer(_1175).Load<uint>((_1429 + 3u) * 4 + 0)));
                float _1443 = _1442.x;
                uint _1450 = min((_1174 + 544u), 2147483584u) >> 2u;
                float4 _1463 = asfloat(uint4(heap_ByteAddressBuffer(_1175).Load<uint>(_1450 * 4 + 0), heap_ByteAddressBuffer(_1175).Load<uint>((_1450 + 1u) * 4 + 0), heap_ByteAddressBuffer(_1175).Load<uint>((_1450 + 2u) * 4 + 0), heap_ByteAddressBuffer(_1175).Load<uint>((_1450 + 3u) * 4 + 0)));
                float _1464 = _1463.x;
                uint _1471 = min((_1174 + 560u), 2147483584u) >> 2u;
                float4 _1484 = asfloat(uint4(heap_ByteAddressBuffer(_1175).Load<uint>(_1471 * 4 + 0), heap_ByteAddressBuffer(_1175).Load<uint>((_1471 + 1u) * 4 + 0), heap_ByteAddressBuffer(_1175).Load<uint>((_1471 + 2u) * 4 + 0), heap_ByteAddressBuffer(_1175).Load<uint>((_1471 + 3u) * 4 + 0)));
                float _1485 = _1484.x;
                uint _1489 = 580u + _1425;
                uint _1498 = 584u + _1425;
                precise float _1507 = _1443 * _1223;
                bool _1509 = _1223 == 0.0f;
                precise float _1512 = _1464 * _1223;
                precise float _1516 = _1485 * _1223;
                precise float _1526 = _1442.w + mad(_1442.z, _1227, mad(_1442.y, _1248, ((_1443 == 0.0f) || _1509) ? 0.0f : _1507));
                precise float _1527 = _1463.w + mad(_1463.z, _1227, mad(_1463.y, _1248, ((_1464 == 0.0f) || _1509) ? 0.0f : _1512));
                precise float _1528 = _1484.w + mad(_1484.z, _1227, mad(_1484.y, _1248, ((_1485 == 0.0f) || _1509) ? 0.0f : _1516));
                float _1529 = mad(_1526, 2.0f, -1.0f);
                float _1531 = mad(_1527, 2.0f, -1.0f);
                uint _1537 = 2147483647u & asuint(_1529);
                uint _1538 = 2147483647u & asuint(_1531);
                uint _1581;
                uint _1583;
                uint _1584;
                uint _1585;
                if ((abs(_1529) <= 1.0f) ? (!(abs(_1531) <= 1.0f)) : true)
                {
                    _1581 = 1065353216u;
                    _1583 = 0u;
                    _1584 = 0u;
                    _1585 = 0u;
                }
                else
                {
                    float4 _1556 = heap_Texture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((min((((_164 + 1248u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0))), NULL_SLOT)).SampleLevel(_62, float2(_1526, _1527), 1.0f);
                    precise float _1573 = (-0.89999997615814208984375f) + ((((_1537 | _1538) & 2147483647u) == 0u) ? asfloat(_1537 & _1538) : max(asfloat(_1537), asfloat(_1538)));
                    precise float _1575 = 10.0f * _1573;
                    _1581 = asuint(clamp((_1573 == 0.0f) ? 0.0f : _1575, 0.0f, 1.0f));
                    _1583 = asuint(_1556.x);
                    _1584 = asuint(_1556.y);
                    _1585 = asuint(_1556.z);
                }
                precise float _1601 = (-0.0f) - asfloat(_1583);
                float _1602 = mad(asfloat(_1584), _1528, _1601);
                uint _1608 = asuint(asfloat(table_lists.Load<uint>((_169 >> 2u) * 4 + 0)));
                bool _1610 = (_1608 >> 31u) != 0u;
                uint _1614 = min((_1610 ? HEAP_VIEW_SLOT : _1608), NULL_SLOT);
                uint _1619 = min(((_1610 ? (_1608 << 4u) : 0u) + 176u), 2147483584u) >> 2u;
                float4 _1632 = asfloat(uint4(heap_ByteAddressBuffer(_1614).Load<uint>(_1619 * 4 + 0), heap_ByteAddressBuffer(_1614).Load<uint>((_1619 + 1u) * 4 + 0), heap_ByteAddressBuffer(_1614).Load<uint>((_1619 + 2u) * 4 + 0), heap_ByteAddressBuffer(_1614).Load<uint>((_1619 + 3u) * 4 + 0)));
                float _1634 = _1632.y;
                float _1636 = _1632.w;
                uint _1637 = (1u == (1u & (_471 >> 3u))) ? 1065353216u : 0u;
                float _1641 = ((asuint(_1602) & 2147483647u) == 0u) ? 0.0f : max(0.0f, _1602);
                uint _1645 = _1585 | asuint(_1641);
                float _1649 = ((_1645 & 2147483647u) == 0u) ? asfloat(_1645) : min(asfloat(_1585), _1641);
                precise float _1650 = (-1.44269502162933349609375f) * _1649;
                float4 _1654 = heap_Texture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((min((((_164 + 1888u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0))), NULL_SLOT)).Load(int3(uint2(_413, _414), 0u));
                float _1656 = _1654.x;
                uint _1657 = asuint(_1656);
                precise float _1659 = exp2((_1649 == 0.0f) ? 0.0f : _1650) + asfloat(heap_ByteAddressBuffer(_1416).Load<uint>((min(((_1498 < _1425) ? 584u : _1498), 2147483584u) >> 2u) * 4 + 0));
                float _1660 = clamp(_1659, 0.0f, 1.0f);
                precise float _1661 = asfloat(heap_ByteAddressBuffer(_1416).Load<uint>((min(((_1489 < _1425) ? 580u : _1489), 2147483584u) >> 2u) * 4 + 0)) - _1660;
                float _1663 = mad(_1661, asfloat(_1581), _1660);
                float _1671 = (((_1637 | _1657) & 2147483647u) == 0u) ? asfloat(_1637 & _1657) : max(asfloat(_1637), _1656);
                precise float _1672 = _1632.z - _1636;
                bool _1673 = 0.0f < _1671;
                float _1674 = mad(_1672, _1663, _1636);
                uint _1706;
                if (_1673)
                {
                    uint _1680 = asuint(asfloat(table_lists.Load<uint>((_169 >> 2u) * 4 + 0)));
                    bool _1682 = (_1680 >> 31u) != 0u;
                    uint _1686 = min((_1682 ? HEAP_VIEW_SLOT : _1680), NULL_SLOT);
                    uint _1690 = min(((_1682 ? (_1680 << 4u) : 0u) + 192u), 2147483584u) >> 2u;
                    float4 _1698 = asfloat(uint4(_189, _189, heap_ByteAddressBuffer(_1686).Load<uint>((_1690 + 2u) * 4 + 0), heap_ByteAddressBuffer(_1686).Load<uint>((_1690 + 3u) * 4 + 0)));
                    float _1700 = _1698.w;
                    precise float _1701 = _1698.z - _1700;
                    precise float _1702 = _1700 - _1674;
                    _1706 = asuint(mad(mad(_1701, _1663, _1702), _1671, _1674));
                }
                else
                {
                    _1706 = asuint(_1674);
                }
                float _1726 = asfloat(_1706);
                precise float _1727 = (-0.0f) - _1726;
                float _1733 = sqrt(mad(_1727, _1726, 1.0f));
                uint _1740 = asuint(heap_Buffer_float4(min(asuint(asfloat(table_lists.Load<uint>((min((((_164 + 576u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0))), NULL_SLOT)).Load(min((((127u & _413) | (114688u & (_226 << 11u))) | (16256u & (_414 << 7u))), 134217727u)).x);
                precise float _1750 = 0.5f + float(_1740 & 255u);
                precise float _1751 = 0.5f + float((_1740 >> 8u) & 255u);
                uint _1752 = asuint(_1751);
                precise float _1753 = 0.5f + float((_1740 >> 16u) & 255u);
                float _1754 = mad(0.0078125f, _1750, -1.0f);
                uint _1756 = asuint(_1754);
                float _1757 = mad(0.0078125f, _1751, -1.0f);
                precise float _1759 = 0.00390625f * _1753;
                bool _1765 = abs(_1754) > abs(_1757);
                precise float _1766 = 1.0f / _1754;
                float _1769 = asfloat(_1765 ? asuint(_1766) : _1752);
                precise float _1770 = _1757 * _1769;
                uint _1776 = _1765 ? asuint(((_1757 == 0.0f) || (_1769 == 0.0f)) ? 0.0f : _1770) : asuint(_1757);
                float _1777 = asfloat(_1776);
                precise float _1778 = 0.785398185253143310546875f * _1777;
                uint _1783 = _1765 ? asuint((_1777 == 0.0f) ? 0.0f : _1778) : _1752;
                bool _1784 = !_1765;
                precise float _1785 = 1.0f / _1777;
                float _1788 = asfloat(_1784 ? asuint(_1785) : _1783);
                precise float _1789 = _1754 * _1788;
                uint _1820 = min((((_164 + 1344u) >> 5u) << 2u), 2147483584u);
                float _1842 = asfloat(_1784 ? asuint(mad(asfloat(_1784 ? asuint(((_1754 == 0.0f) || (_1788 == 0.0f)) ? 0.0f : _1789) : _1756), -0.785398185253143310546875f, 1.57079637050628662109375f)) : _1783);
                precise float _1843 = 0.15915493667125701904296875f * _1842;
                float _1847 = asfloat(_1784 ? _1776 : _1756);
                precise float _1848 = _1847 * _1733;
                float _1852 = ((_1847 == 0.0f) || (_1733 == 0.0f)) ? 0.0f : _1848;
                precise float _1853 = 255.0f * _1199.z;
                precise float _1856 = 255.0f * _1199.w;
                precise float _1861 = (-0.0f) - trunc((_1842 == 0.0f) ? 0.0f : _1843);
                float _1862 = mad(_1842, 0.15915493667125701904296875f, _1861);
                precise float _1864 = _1862 - round(_1862);
                float _1866 = (_1862 == 0.0f) ? _1862 : _1864;
                precise float _1867 = _1866 * 6.283185482025146484375f;
                float _1870 = abs(_1866);
                float _1872 = (_1870 == 0.5f) ? 0.0f : sin(_1867);
                float4 _1873 = heap_Texture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((min((((_164 + 960u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0))), NULL_SLOT)).Load(int3(uint2(_413, _414), 0u));
                float _1875 = _1873.w;
                float4 _1880 = heap_Texture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((min((((_164 + 1088u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0))), NULL_SLOT)).Load(int3(uint2(_413, _414), 0u));
                uint _1885 = asuint(_1880.z);
                uint _1887 = asuint(_1880.w);
                float _1891 = (_1870 == 0.25f) ? 0.0f : cos(_1867);
                precise float _1892 = _1852 * _1872;
                bool _1893 = _1852 == 0.0f;
                float _1896 = (_1893 || (_1872 == 0.0f)) ? 0.0f : _1892;
                precise float _1897 = _1852 * _1891;
                float _1900 = (_1893 || (_1891 == 0.0f)) ? 0.0f : _1897;
                precise float _1901 = (-0.0f) - _1896;
                precise float _1903 = (-0.0f) - _1900;
                uint _1909 = min((((_105 + 480u) >> 5u) << 2u), 2147483584u);
                uint _1914 = asuint(asfloat(table_lists.Load<uint>((_1909 >> 2u) * 4 + 0)));
                bool _1916 = (_1914 >> 31u) != 0u;
                uint _1919 = _1916 ? (_1914 << 4u) : 0u;
                uint _1920 = min((_1916 ? HEAP_VIEW_SLOT : _1914), NULL_SLOT);
                uint _1924 = min((_1919 + 208u), 2147483584u) >> 2u;
                float3 _1934 = asfloat(uint3(heap_ByteAddressBuffer(_1920).Load<uint>(_1924 * 4 + 0), heap_ByteAddressBuffer(_1920).Load<uint>((_1924 + 1u) * 4 + 0), heap_ByteAddressBuffer(_1920).Load<uint>((_1924 + 2u) * 4 + 0)));
                uint _1940 = min((_1919 + 224u), 2147483584u) >> 2u;
                float3 _1950 = asfloat(uint3(heap_ByteAddressBuffer(_1920).Load<uint>(_1940 * 4 + 0), heap_ByteAddressBuffer(_1920).Load<uint>((_1940 + 1u) * 4 + 0), heap_ByteAddressBuffer(_1920).Load<uint>((_1940 + 2u) * 4 + 0)));
                float _1954 = sqrt(mad(_1903, _1900, mad(_1901, _1896, 1.0f)));
                precise float _1955 = _1198 * _1954;
                bool _1957 = _1954 == 0.0f;
                precise float _1960 = _1184 * _1954;
                precise float _1964 = _1213 * _1954;
                precise float _1968 = (-0.0f) - (((_1184 == 0.0f) || _1957) ? 0.0f : _1960);
                precise float _1970 = (-0.0f) - (((_1198 == 0.0f) || _1957) ? 0.0f : _1955);
                float _1972 = mad(_1950.x, _1896, mad(_1934.x, _1900, _1968));
                uint _1973 = asuint(_1972);
                float _1974 = mad(_1950.y, _1896, mad(_1934.y, _1900, _1970));
                uint _1975 = asuint(_1974);
                precise float _1976 = 255.0f * _1875;
                precise float _1979 = (-0.0f) - (((_1213 == 0.0f) || _1957) ? 0.0f : _1964);
                float _1984 = mad(_1950.z, _1896, mad(_1934.z, _1900, _1979));
                uint _1985 = asuint(_1984);
                uint _1988 = 31u & uint((_1875 == 0.0f) ? 0.0f : _1976);
                uint _2048;
                if (0u != _1988)
                {
                    uint _33048;
                    if (1u != _1988)
                    {
                        uint _33047;
                        if (2u != _1988)
                        {
                            uint _33046;
                            if (3u != _1988)
                            {
                                uint _33045;
                                if (4u != _1988)
                                {
                                    uint _33044;
                                    if (5u != _1988)
                                    {
                                        uint _33043;
                                        if (6u != _1988)
                                        {
                                            uint _33042;
                                            if (7u != _1988)
                                            {
                                                uint _33041;
                                                if (8u != _1988)
                                                {
                                                    uint _33040;
                                                    if (9u != _1988)
                                                    {
                                                        uint _33039;
                                                        if (10u != _1988)
                                                        {
                                                            uint _33038;
                                                            if (11u != _1988)
                                                            {
                                                                uint _33037;
                                                                if (12u != _1988)
                                                                {
                                                                    uint _33036;
                                                                    if (28u != _1988)
                                                                    {
                                                                        uint _33035;
                                                                        if (29u != _1988)
                                                                        {
                                                                            uint _33034;
                                                                            if (13u != _1988)
                                                                            {
                                                                                uint _33033;
                                                                                if (14u != _1988)
                                                                                {
                                                                                    uint _33032;
                                                                                    if (15u != _1988)
                                                                                    {
                                                                                        uint _33031;
                                                                                        if (16u != _1988)
                                                                                        {
                                                                                            uint _33030;
                                                                                            if (17u != _1988)
                                                                                            {
                                                                                                uint _33029;
                                                                                                if (18u != _1988)
                                                                                                {
                                                                                                    uint _33028;
                                                                                                    if (19u != _1988)
                                                                                                    {
                                                                                                        uint _33027;
                                                                                                        if (20u != _1988)
                                                                                                        {
                                                                                                            uint _33026;
                                                                                                            if (21u != _1988)
                                                                                                            {
                                                                                                                uint _33025;
                                                                                                                if (22u != _1988)
                                                                                                                {
                                                                                                                    uint _33024;
                                                                                                                    if (23u != _1988)
                                                                                                                    {
                                                                                                                        bool _2027 = 24u != _1988;
                                                                                                                        uint _2028 = _2027 ? 33280u : 32832u;
                                                                                                                        bool _2031 = 25u != _1988;
                                                                                                                        bool _2035 = _2027 && _2031;
                                                                                                                        _33024 = _2035 ? ((_2027 && (_2031 && (26u != _1988))) ? (_2035 ? ((_2027 && (_2031 && (27u == _1988))) ? 135184u : 0u) : _2028) : 135168u) : _2028;
                                                                                                                    }
                                                                                                                    else
                                                                                                                    {
                                                                                                                        _33024 = 576u;
                                                                                                                    }
                                                                                                                    _33025 = _33024;
                                                                                                                }
                                                                                                                else
                                                                                                                {
                                                                                                                    _33025 = 1570u;
                                                                                                                }
                                                                                                                _33026 = _33025;
                                                                                                            }
                                                                                                            else
                                                                                                            {
                                                                                                                _33026 = 1058u;
                                                                                                            }
                                                                                                            _33027 = _33026;
                                                                                                        }
                                                                                                        else
                                                                                                        {
                                                                                                            _33027 = 10u;
                                                                                                        }
                                                                                                        _33028 = _33027;
                                                                                                    }
                                                                                                    else
                                                                                                    {
                                                                                                        _33028 = 44u;
                                                                                                    }
                                                                                                    _33029 = _33028;
                                                                                                }
                                                                                                else
                                                                                                {
                                                                                                    _33029 = 12u;
                                                                                                }
                                                                                                _33030 = _33029;
                                                                                            }
                                                                                            else
                                                                                            {
                                                                                                _33030 = 4097u;
                                                                                            }
                                                                                            _33031 = _33030;
                                                                                        }
                                                                                        else
                                                                                        {
                                                                                            _33031 = 3u;
                                                                                        }
                                                                                        _33032 = _33031;
                                                                                    }
                                                                                    else
                                                                                    {
                                                                                        _33032 = 98305u;
                                                                                    }
                                                                                    _33033 = _33032;
                                                                                }
                                                                                else
                                                                                {
                                                                                    _33033 = 32769u;
                                                                                }
                                                                                _33034 = _33033;
                                                                            }
                                                                            else
                                                                            {
                                                                                _33034 = 5u;
                                                                            }
                                                                            _33035 = _33034;
                                                                        }
                                                                        else
                                                                        {
                                                                            _33035 = 8224u;
                                                                        }
                                                                        _33036 = _33035;
                                                                    }
                                                                    else
                                                                    {
                                                                        _33036 = 262144u;
                                                                    }
                                                                    _33037 = _33036;
                                                                }
                                                                else
                                                                {
                                                                    _33037 = 98304u;
                                                                }
                                                                _33038 = _33037;
                                                            }
                                                            else
                                                            {
                                                                _33038 = 32768u;
                                                            }
                                                            _33039 = _33038;
                                                        }
                                                        else
                                                        {
                                                            _33039 = 16384u;
                                                        }
                                                        _33040 = _33039;
                                                    }
                                                    else
                                                    {
                                                        _33040 = 512u;
                                                    }
                                                    _33041 = _33040;
                                                }
                                                else
                                                {
                                                    _33041 = 4096u;
                                                }
                                                _33042 = _33041;
                                            }
                                            else
                                            {
                                                _33042 = 8u;
                                            }
                                            _33043 = _33042;
                                        }
                                        else
                                        {
                                            _33043 = 128u;
                                        }
                                        _33044 = _33043;
                                    }
                                    else
                                    {
                                        _33044 = 16u;
                                    }
                                    _33045 = _33044;
                                }
                                else
                                {
                                    _33045 = 64u;
                                }
                                _33046 = _33045;
                            }
                            else
                            {
                                _33046 = 2u;
                            }
                            _33047 = _33046;
                        }
                        else
                        {
                            _33047 = 4u;
                        }
                        _33048 = _33047;
                    }
                    else
                    {
                        _33048 = 1u;
                    }
                    _2048 = _33048;
                }
                else
                {
                    _2048 = 0u;
                }
                uint _2066 = asuint(asfloat(table_lists.Load<uint>((_139 >> 2u) * 4 + 0)));
                uint _2067 = min(_2066, NULL_SLOT);
                uint _2076 = asuint(asfloat(view_shifts.Load<uint>((min((min(_2066, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                uint _2077 = 68u + _2076;
                float _2085 = asfloat(heap_ByteAddressBuffer(_2067).Load<uint>((min(((_2077 < _2076) ? 68u : _2077), 2147483584u) >> 2u) * 4 + 0));
                uint _2086 = 72u + _2076;
                uint _2094 = 76u + _2076;
                float _2101 = asfloat(heap_ByteAddressBuffer(_2067).Load<uint>((min(((_2094 < _2076) ? 76u : _2094), 2147483584u) >> 2u) * 4 + 0));
                uint _2102 = 80u + _2076;
                float _2109 = asfloat(heap_ByteAddressBuffer(_2067).Load<uint>((min(((_2102 < _2076) ? 80u : _2102), 2147483584u) >> 2u) * 4 + 0));
                float _2110 = float(int(_413));
                float _2111 = float(int(_414));
                uint _2117 = min(asuint(asfloat(table_lists.Load<uint>((_1820 >> 2u) * 4 + 0))), NULL_SLOT);
                precise float _2133 = _2085 + (-1.0f);
                precise float _2134 = asfloat(heap_ByteAddressBuffer(_2067).Load<uint>((min(((_2086 < _2076) ? 72u : _2086), 2147483584u) >> 2u) * 4 + 0)) + (-1.0f);
                uint _2136 = uint(int(_2134));
                uint _2137 = uint(int(_2133));
                precise float _2138 = _2110 + 0.5f;
                precise float _2139 = _2138 * 2.0f;
                uint _2140 = (_2110 == _2133) ? 4294967295u : 1u;
                uint _2143 = (int(_414) < int(0u)) ? _414 : 0u;
                uint _2145 = (int(_414) > int(0u)) ? _414 : 0u;
                uint _2147 = (int(_2145) < int(_2136)) ? _2145 : _2136;
                precise float _2150 = _2111 + 0.5f;
                precise float _2151 = _2150 * 2.0f;
                float _2152 = mad(_2139, _2101, -1.0f);
                uint _2153 = _2140 + _413;
                uint _2154 = (_2111 == _2134) ? 4294967295u : 1u;
                precise float _2156 = float(int(_2140)) * 2.0f;
                precise float _2157 = (-0.0f) - _2151;
                float _2158 = mad(_2157, _2109, 1.0f);
                uint _2160 = (int(_2153) < int(0u)) ? _2153 : 0u;
                uint _2162 = (int(_2153) > int(0u)) ? _2153 : 0u;
                uint _2164 = (int(_2162) < int(_2137)) ? _2162 : _2137;
                uint _2167 = _2154 + _414;
                uint _2169 = (int(_413) < int(0u)) ? _413 : 0u;
                uint _2171 = (int(_413) > int(0u)) ? _413 : 0u;
                uint _2173 = (int(_2171) < int(_2137)) ? _2171 : _2137;
                precise float _2177 = float(int(_2154)) * 2.0f;
                float _2178 = mad(_2101, _2156, _2152);
                uint _2181 = (int(_2167) < int(0u)) ? _2167 : 0u;
                uint _2183 = (int(_2167) > int(0u)) ? _2167 : 0u;
                uint _2185 = (int(_2183) < int(_2136)) ? _2183 : _2136;
                float4 _2196 = heap_Texture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((min((((_164 + 1152u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0))), NULL_SLOT)).Load(int3(uint2(_413, _414), 0u));
                uint _2202 = 8u + _2076;
                float _2209 = asfloat(heap_ByteAddressBuffer(_2067).Load<uint>((min(((_2202 < _2076) ? 8u : _2202), 2147483584u) >> 2u) * 4 + 0));
                uint _2210 = 12u + _2076;
                uint _2218 = 16u + _2076;
                float _2225 = asfloat(heap_ByteAddressBuffer(_2067).Load<uint>((min(((_2218 < _2076) ? 16u : _2218), 2147483584u) >> 2u) * 4 + 0));
                uint _2226 = 20u + _2076;
                float _2233 = asfloat(heap_ByteAddressBuffer(_2067).Load<uint>((min(((_2226 < _2076) ? 20u : _2226), 2147483584u) >> 2u) * 4 + 0));
                uint _2234 = 24u + _2076;
                float _2241 = asfloat(heap_ByteAddressBuffer(_2067).Load<uint>((min(((_2234 < _2076) ? 24u : _2234), 2147483584u) >> 2u) * 4 + 0));
                uint _2242 = 28u + _2076;
                float _2249 = asfloat(heap_ByteAddressBuffer(_2067).Load<uint>((min(((_2242 < _2076) ? 28u : _2242), 2147483584u) >> 2u) * 4 + 0));
                uint _2250 = 32u + _2076;
                float _2257 = asfloat(heap_ByteAddressBuffer(_2067).Load<uint>((min(((_2250 < _2076) ? 32u : _2250), 2147483584u) >> 2u) * 4 + 0));
                uint _2258 = 36u + _2076;
                float _2265 = asfloat(heap_ByteAddressBuffer(_2067).Load<uint>((min(((_2258 < _2076) ? 36u : _2258), 2147483584u) >> 2u) * 4 + 0));
                precise float _2268 = asfloat(heap_ByteAddressBuffer(_2067).Load<uint>((min(((_2210 < _2076) ? 12u : _2210), 2147483584u) >> 2u) * 4 + 0)) + 1.0f;
                precise float _2271 = (-0.0f) - _2177;
                float _2272 = mad(_2271, _2109, _2158);
                precise float _2274 = _2268 - asfloat(2147483647u & asuint(heap_Texture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((_1820 >> 2u) * 4 + 0))), NULL_SLOT)).Load(int3(uint2(_413, _414), 0u)).x));
                precise float _2278 = 1.0f / _2274;
                precise float _2280 = _2209 * _2278;
                bool _2281 = _2209 == 0.0f;
                float _2284 = (_2281 || (_2278 == 0.0f)) ? 0.0f : _2280;
                precise float _2285 = _2284 * _1216;
                bool _2286 = _2284 == 0.0f;
                precise float _2289 = _2284 * _1242;
                precise float _2292 = _2284 * _1217;
                precise float _2296 = _2268 - abs(heap_Texture2D_float4(_2117).Load(int3(uint2((int(_2160) > int(_2164)) ? _2160 : _2164, (int(_2143) > int(_2147)) ? _2143 : _2147), 0u)).x);
                precise float _2298 = _2268 - abs(heap_Texture2D_float4(_2117).Load(int3(uint2((int(_2169) > int(_2173)) ? _2169 : _2173, (int(_2181) > int(_2185)) ? _2181 : _2185), 0u)).x);
                precise float _2299 = 1.0f / _2296;
                precise float _2301 = 255.0f * _2196.x;
                precise float _2304 = 255.0f * _2196.y;
                precise float _2308 = 1.0f / _2298;
                precise float _2309 = 255.0f * _2196.z;
                precise float _2315 = _2209 * _2299;
                float _2318 = (_2281 || (_2299 == 0.0f)) ? 0.0f : _2315;
                uint _2322 = (uint((_2196.y == 0.0f) ? 0.0f : _2304) << 8u) | uint((_2196.x == 0.0f) ? 0.0f : _2301);
                precise float _2323 = _2209 * _2308;
                float _2326 = (_2281 || (_2308 == 0.0f)) ? 0.0f : _2323;
                precise float _2327 = (-0.0f) - ((_2286 || _1225) ? 0.0f : _2292);
                float _2328 = mad(mad(_1141, _2178, mad(_1149, _2158, _1157)), _2318, _2327);
                precise float _2329 = (-0.0f) - ((_2286 || _1246) ? 0.0f : _2289);
                float _2330 = mad(mad(_2249, _2178, mad(_2257, _2158, _2265)), _2318, _2329);
                precise float _2333 = (-0.0f) - ((_2286 || _1220) ? 0.0f : _2285);
                float _2334 = mad(mad(_2225, _2152, mad(_2233, _2272, _2241)), _2326, _2333);
                float _2335 = mad(mad(_2225, _2178, mad(_2233, _2158, _2241)), _2318, _2333);
                float _2336 = mad(mad(_1141, _2152, mad(_1149, _2272, _1157)), _2326, _2327);
                float _2338 = mad(mad(_2249, _2152, mad(_2257, _2272, _2265)), _2326, _2329);
                precise float _2339 = _2334 * _2328;
                precise float _2346 = _2336 * _2330;
                precise float _2352 = (-0.0f) - (((_2334 == 0.0f) || (_2328 == 0.0f)) ? 0.0f : _2339);
                float _2353 = mad(_2336, _2335, _2352);
                precise float _2354 = _2338 * _2335;
                precise float _2359 = (-0.0f) - (((_2336 == 0.0f) || (_2330 == 0.0f)) ? 0.0f : _2346);
                float _2360 = mad(_2338, _2328, _2359);
                float _2362 = mad(0.0004884005174972116947174072265625f, float(4095u & _2322), -1.0f);
                precise float _2363 = _2353 * _2353;
                bool _2364 = _2353 == 0.0f;
                precise float _2366 = (-0.0f) - (((_2338 == 0.0f) || (_2335 == 0.0f)) ? 0.0f : _2354);
                float _2367 = mad(_2334, _2330, _2366);
                float _2369 = mad(0.0004884005174972116947174072265625f, float((((uint((_2196.z == 0.0f) ? 0.0f : _2309) << 16u) | _2322) >> 12u) & 4095u), -1.0f);
                precise float _2371 = 1.0f - abs(_2362);
                precise float _2375 = _2371 - abs(_2369);
                precise float _2378 = (-0.0f) - _2375;
                float _2384 = clamp(((asuint(_2378) & 2147483647u) == 0u) ? _2378 : max(_2378, _2378), 0.0f, 1.0f);
                float _2385 = rsqrt(mad(_2367, _2367, mad(_2360, _2360, _2364 ? 0.0f : _2363)));
                precise float _2386 = (-0.0f) - _2384;
                precise float _2389 = ((0.0f <= _2369) ? _2386 : _2384) + _2369;
                float _2390 = asfloat((_2140 != _2154) ? 3212836864u : 1065353216u);
                precise float _2391 = _2385 * _2390;
                float _2395 = ((_2385 == 0.0f) || (_2390 == 0.0f)) ? 0.0f : _2391;
                precise float _2397 = 1.0f - _2196.w;
                uint _2398 = asuint(_2397);
                precise float _2399 = _2395 * _2353;
                bool _2400 = _2395 == 0.0f;
                float _2402 = (_2400 || _2364) ? 0.0f : _2399;
                precise float _2403 = ((0.0f <= _2362) ? _2386 : _2384) + _2362;
                precise float _2404 = _2389 * _2389;
                bool _2405 = _2389 == 0.0f;
                precise float _2407 = _2395 * _2360;
                float _2410 = (_2400 || (_2360 == 0.0f)) ? 0.0f : _2407;
                precise float _2411 = _2395 * _2367;
                float _2414 = (_2400 || (_2367 == 0.0f)) ? 0.0f : _2411;
                precise float _2416 = _2402 * _2402;
                bool _2417 = _2402 == 0.0f;
                float _2423 = rsqrt(mad(_2375, _2375, mad(_2403, _2403, _2405 ? 0.0f : _2404)));
                float _2424 = rsqrt(mad(_2414, _2414, mad(_2410, _2410, _2417 ? 0.0f : _2416)));
                precise float _2425 = _2403 * _2423;
                bool _2427 = _2423 == 0.0f;
                precise float _2431 = _2389 * _2423;
                float _2433 = (_2405 || _2427) ? 0.0f : _2431;
                uint _2434 = asuint(_2433);
                precise float _2435 = _2423 * _2375;
                float _2438 = (_2427 || (_2375 == 0.0f)) ? 0.0f : _2435;
                uint _2439 = asuint(_2438);
                precise float _2440 = _2410 * _2424;
                bool _2442 = _2424 == 0.0f;
                precise float _2445 = _2402 * _2424;
                float _2447 = (_2417 || _2442) ? 0.0f : _2445;
                precise float _2448 = _2414 * _2424;
                uint _3350;
                uint _3351;
                uint _3352;
                uint _3353;
                uint _3354;
                uint _3355;
                uint _3356;
                uint _3357;
                if (0u == (128u & _2048))
                {
                    uint _2466 = 9216u & _2048;
                    float4 _2468 = heap_Texture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((min((((_164 + 1856u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0))), NULL_SLOT)).Load(int3(uint2(_413, _414), 0u));
                    uint _2471 = asuint(_2468.x);
                    uint _2474 = asuint(_2468.z);
                    uint _2476 = asuint(_2468.w);
                    bool _2477 = 0u == _2466;
                    uint _2670;
                    uint _2671;
                    uint _2672;
                    uint _2673;
                    uint _2674;
                    uint _2675;
                    if (_2477)
                    {
                        uint _2478 = 5u & _2048;
                        uint _33002;
                        uint _33004;
                        uint _33006;
                        uint _33008;
                        uint _33010;
                        uint _33012;
                        if (5u != _2478)
                        {
                            uint _2480 = 32769u & _2048;
                            uint _2482 = 4097u & _2048;
                            bool _2483 = 32769u != _2480;
                            bool _2484 = 3u != (3u & _2048);
                            bool _2485 = 4097u != _2482;
                            uint _33001;
                            uint _33003;
                            uint _33005;
                            uint _33007;
                            uint _33009;
                            uint _33011;
                            if (_2483 ? (_2484 ? (!_2485) : true) : true)
                            {
                                _33001 = _2480;
                                _33003 = _2048;
                                _33005 = 0u;
                                _33007 = _2482;
                                _33009 = _1887;
                                _33011 = 0u;
                            }
                            else
                            {
                                uint _2489 = 12u & _2048;
                                bool _2490 = 12u == _2489;
                                uint _2564;
                                uint _2565;
                                if (_2490)
                                {
                                    uint _2557;
                                    if (1u == (1u & (_2048 >> 5u)))
                                    {
                                        precise float _2494 = 255.0f * _2468.z;
                                        precise float _2497 = 255.0f * _2468.w;
                                        bool _2504 = 32767u < ((uint((_2468.w == 0.0f) ? 0.0f : _2497) << 8u) + uint((_2468.z == 0.0f) ? 0.0f : _2494));
                                        uint _2531;
                                        if (_2504)
                                        {
                                            uint _2510 = asuint(asfloat(table_lists.Load<uint>((_1042 >> 2u) * 4 + 0)));
                                            uint _2511 = min(_2510, NULL_SLOT);
                                            uint _2520 = asuint(asfloat(view_shifts.Load<uint>((min((min(_2510, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                                            uint _2521 = 1504u + _2520;
                                            _2531 = asuint(asfloat(heap_ByteAddressBuffer(_2511).Load<uint>((min(((_2521 < _2520) ? 1504u : _2521), 2147483584u) >> 2u) * 4 + 0)));
                                        }
                                        else
                                        {
                                            _2531 = 0u;
                                        }
                                        uint _33023;
                                        if (_2504)
                                        {
                                            _33023 = _2531;
                                        }
                                        else
                                        {
                                            uint _2536 = asuint(asfloat(table_lists.Load<uint>((_1042 >> 2u) * 4 + 0)));
                                            uint _2537 = min(_2536, NULL_SLOT);
                                            uint _2546 = asuint(asfloat(view_shifts.Load<uint>((min((min(_2536, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                                            uint _2547 = 1508u + _2546;
                                            _33023 = asuint(asfloat(heap_ByteAddressBuffer(_2537).Load<uint>((min(((_2547 < _2546) ? 1508u : _2547), 2147483584u) >> 2u) * 4 + 0)));
                                        }
                                        _2557 = _33023;
                                    }
                                    else
                                    {
                                        _2557 = 0u;
                                    }
                                    _2564 = (_2483 && (_2484 && (_2485 && (0.0f < _1880.w)))) ? (16u | _2048) : _2048;
                                    _2565 = _2557;
                                }
                                else
                                {
                                    _2564 = _2489;
                                    _2565 = 0u;
                                }
                                uint _2660;
                                uint _2661;
                                uint _2662;
                                uint _2663;
                                if (_2490)
                                {
                                    _2660 = _2564;
                                    _2661 = _2482;
                                    _2662 = _1887;
                                    _2663 = _2565;
                                }
                                else
                                {
                                    uint _2566 = 10u & _2048;
                                    bool _2567 = 10u == _2566;
                                    uint _2568 = 16u | _2048;
                                    bool _2570 = 0.0f < _1880.w;
                                    uint _33013;
                                    uint _33014;
                                    uint _33015;
                                    if (_2567)
                                    {
                                        _33013 = _2567 ? ((_2483 && (_2484 && (_2485 && (_2567 && _2570)))) ? (_2567 ? _2568 : _2566) : _2048) : _2566;
                                        _33014 = _2482;
                                        _33015 = _1887;
                                    }
                                    else
                                    {
                                        uint _2577 = 32832u & _2048;
                                        uint _2654;
                                        uint _2655;
                                        uint _2656;
                                        if (32832u != _2577)
                                        {
                                            uint _2579 = 4096u & _2048;
                                            bool _2580 = 0u == _2579;
                                            uint _2625;
                                            uint _2626;
                                            uint _2627;
                                            if (_2580)
                                            {
                                                uint _2581 = 16u & _2048;
                                                bool _2582 = 0u == _2581;
                                                uint _2597;
                                                uint _2598;
                                                uint _2599;
                                                if (_2582)
                                                {
                                                    uint _2583 = 16897u & _2048;
                                                    bool _2585 = 0u == _2583;
                                                    bool _2592 = _2483 && (_2484 && (_2485 && (_2585 && ((0u != _2048) && _2570))));
                                                    _2597 = _2585 ? (_2592 ? _1887 : 0u) : 0u;
                                                    _2598 = _2585 ? (_2592 ? (_2585 ? _2568 : _2048) : _2048) : _2048;
                                                    _2599 = _2583;
                                                }
                                                else
                                                {
                                                    _2597 = _2581;
                                                    _2598 = _2577;
                                                    _2599 = _2482;
                                                }
                                                uint _33020;
                                                uint _33021;
                                                uint _33022;
                                                if (_2582)
                                                {
                                                    _33020 = _2597;
                                                    _33021 = _2598;
                                                    _33022 = _2599;
                                                }
                                                else
                                                {
                                                    bool _2600 = 27u == _1988;
                                                    precise float _2601 = 255.0f * _1880.w;
                                                    float _2616 = asfloat(_2600 ? asuint(float((_2600 ? (((_2600 ? uint(asfloat(_2600 ? asuint((_1880.w == 0.0f) ? 0.0f : _2601) : _2597)) : _2597) >> 4u) & 15u) : _2597) & 255u)) : _2597);
                                                    precise float _2617 = 0.066666670143604278564453125f * _2616;
                                                    _33020 = _2600 ? asuint((_2616 == 0.0f) ? 0.0f : _2617) : _1887;
                                                    _33021 = _2048;
                                                    _33022 = _2599;
                                                }
                                                _2625 = _33020;
                                                _2626 = _33021;
                                                _2627 = _33022;
                                            }
                                            else
                                            {
                                                _2625 = _2579;
                                                _2626 = _2577;
                                                _2627 = _2482;
                                            }
                                            uint _33017;
                                            uint _33018;
                                            uint _33019;
                                            if (_2580)
                                            {
                                                _33017 = _2625;
                                                _33018 = _2626;
                                                _33019 = _2627;
                                            }
                                            else
                                            {
                                                bool _2630 = 131088u == (131088u & _2048);
                                                precise float _2631 = 255.0f * _1880.w;
                                                float _2646 = asfloat(_2630 ? asuint(float((_2630 ? (((_2630 ? uint(asfloat(_2630 ? asuint((_1880.w == 0.0f) ? 0.0f : _2631) : 0u)) : 0u) >> 4u) & 15u) : 0u) & 255u)) : 0u);
                                                precise float _2647 = 0.066666670143604278564453125f * _2646;
                                                _33017 = _2630 ? asuint((_2646 == 0.0f) ? 0.0f : _2647) : 0u;
                                                _33018 = _2048;
                                                _33019 = _2627;
                                            }
                                            _2654 = _33017;
                                            _2655 = _33018;
                                            _2656 = _33019;
                                        }
                                        else
                                        {
                                            _2654 = 0u;
                                            _2655 = _2048;
                                            _2656 = _2482;
                                        }
                                        _33013 = _2655;
                                        _33014 = _2656;
                                        _33015 = _2654;
                                    }
                                    _2660 = _33013;
                                    _2661 = _33014;
                                    _2662 = _33015;
                                    _2663 = 0u;
                                }
                                _33001 = _2660;
                                _33003 = _2660;
                                _33005 = _2662;
                                _33007 = _2661;
                                _33009 = _2662;
                                _33011 = _2663;
                            }
                            _33002 = _33001;
                            _33004 = _33003;
                            _33006 = _33005;
                            _33008 = _33007;
                            _33010 = _33009;
                            _33012 = _33011;
                        }
                        else
                        {
                            _33002 = _2478;
                            _33004 = _2048;
                            _33006 = 0u;
                            _33008 = _1885;
                            _33010 = _1887;
                            _33012 = 0u;
                        }
                        _2670 = _33002;
                        _2671 = _33004;
                        _2672 = _33006;
                        _2673 = _33008;
                        _2674 = _33010;
                        _2675 = _33012;
                    }
                    else
                    {
                        _2670 = asuint(((_2403 == 0.0f) || _2427) ? 0.0f : _2425);
                        _2671 = _2048;
                        _2672 = asuint(_1880.y);
                        _2673 = _1885;
                        _2674 = _1887;
                        _2675 = _2466;
                    }
                    uint _32949;
                    uint _32951;
                    uint _32953;
                    uint _32955;
                    uint _32957;
                    uint _32959;
                    uint _32961;
                    uint _32963;
                    if (_2477)
                    {
                        _32949 = _2671;
                        _32951 = _2471;
                        _32953 = _2474;
                        _32955 = _2672;
                        _32957 = _2675;
                        _32959 = _1318;
                        _32961 = _1322;
                        _32963 = _1327;
                    }
                    else
                    {
                        uint _2690 = uint(mad(_2085, _600, _601));
                        uint _2698 = (1u << (_2690 & 31u)) & asuint(heap_Buffer_float4(min(asuint(asfloat(table_lists.Load<uint>((min((((_164 + 160u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0))), NULL_SLOT)).Load(min((_2690 >> 5u), 134217727u)).x);
                        uint _2699 = 8192u & _2671;
                        bool _2701 = 0u != _2698;
                        bool _2702 = 0u == _2699;
                        uint _3217;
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
                        uint _3229;
                        if (_2702)
                        {
                            uint _32976;
                            uint _32977;
                            uint _32979;
                            uint _32980;
                            uint _32981;
                            uint _32982;
                            uint _32983;
                            uint _32984;
                            uint _32985;
                            uint _32986;
                            uint _32987;
                            uint _32988;
                            if (1u == (1u & (_2671 >> 10u)))
                            {
                                uint _2710 = asuint(asfloat(table_lists.Load<uint>((_1042 >> 2u) * 4 + 0)));
                                uint _2711 = min(_2710, NULL_SLOT);
                                uint _2720 = asuint(asfloat(view_shifts.Load<uint>((min((min(_2710, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                                precise float _2721 = 255.0f * _1199.x;
                                precise float _2724 = 255.0f * _2468.y;
                                precise float _2728 = 255.0f * _2468.x;
                                uint _2731 = uint((_2468.y == 0.0f) ? 0.0f : _2724);
                                uint _2738 = ((_2731 << 8u) & 1792u) | uint((_2468.x == 0.0f) ? 0.0f : _2728);
                                uint _2740 = 1500u + _2720;
                                uint _2751 = (0u == (8u & _2731)) ? _2474 : 0u;
                                bool _2752 = 2047u != _2738;
                                uint _2999;
                                uint _3000;
                                uint _3001;
                                uint _3002;
                                uint _3003;
                                uint _3004;
                                uint _3005;
                                uint _3006;
                                uint _3007;
                                uint _3008;
                                uint _3009;
                                uint _3010;
                                if (_2752)
                                {
                                    uint _2762 = asuint(asfloat(table_lists.Load<uint>((min((((_164 + 480u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                                    uint _2763 = min(_2762, NULL_SLOT);
                                    uint _2772 = asuint(asfloat(view_shifts.Load<uint>((min((min(_2762, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                                    uint _2773 = _2738 * 32u;
                                    uint _2774 = _2773 + _2772;
                                    uint _2778 = min(((_2774 < _2772) ? _2773 : _2774), 2147483584u) >> 2u;
                                    float3 _2788 = asfloat(uint3(heap_ByteAddressBuffer(_2763).Load<uint>(_2778 * 4 + 0), heap_ByteAddressBuffer(_2763).Load<uint>((_2778 + 1u) * 4 + 0), heap_ByteAddressBuffer(_2763).Load<uint>((_2778 + 2u) * 4 + 0)));
                                    float _2789 = _2788.x;
                                    float _2790 = _2788.y;
                                    float _2791 = _2788.z;
                                    uint _2792 = _2773 + 12u;
                                    uint _2793 = _2792 + _2772;
                                    uint _2797 = min(((_2793 < _2772) ? _2792 : _2793), 2147483584u) >> 2u;
                                    float3 _2807 = asfloat(uint3(heap_ByteAddressBuffer(_2763).Load<uint>(_2797 * 4 + 0), heap_ByteAddressBuffer(_2763).Load<uint>((_2797 + 1u) * 4 + 0), heap_ByteAddressBuffer(_2763).Load<uint>((_2797 + 2u) * 4 + 0)));
                                    float _2808 = _2807.x;
                                    uint _2809 = asuint(_2808);
                                    float _2810 = _2807.y;
                                    uint _2811 = asuint(_2810);
                                    float _2812 = _2807.z;
                                    uint _2813 = asuint(_2812);
                                    precise float _2814 = _2790 * _2810;
                                    bool _2815 = _2790 == 0.0f;
                                    bool _2816 = _2810 == 0.0f;
                                    precise float _2821 = (-0.0f) - mad(_2791, _2812, mad(_2789, _2808, (_2815 || _2816) ? 0.0f : _2814));
                                    float _2822 = mad(_2810, _2821, _2790);
                                    float _2823 = mad(_2808, _2821, _2789);
                                    float _2824 = mad(_2812, _2821, _2791);
                                    precise float _2825 = _2822 * _2822;
                                    bool _2826 = _2822 == 0.0f;
                                    float _2830 = rsqrt(mad(_2824, _2824, mad(_2823, _2823, _2826 ? 0.0f : _2825)));
                                    precise float _2831 = _2822 * _2830;
                                    bool _2832 = _2830 == 0.0f;
                                    float _2834 = (_2826 || _2832) ? 0.0f : _2831;
                                    uint _2835 = asuint(_2834);
                                    precise float _2836 = _2824 * _2830;
                                    float _2839 = ((_2824 == 0.0f) || _2832) ? 0.0f : _2836;
                                    uint _2840 = asuint(_2839);
                                    precise float _2841 = _2812 * _2789;
                                    precise float _2846 = _2823 * _2830;
                                    float _2849 = ((_2823 == 0.0f) || _2832) ? 0.0f : _2846;
                                    uint _2850 = asuint(_2849);
                                    precise float _2851 = _2810 * _2791;
                                    precise float _2855 = (-0.0f) - (((_2812 == 0.0f) || (_2789 == 0.0f)) ? 0.0f : _2841);
                                    float _2856 = mad(_2808, _2791, _2855);
                                    precise float _2857 = (-0.0f) - ((_2816 || (_2791 == 0.0f)) ? 0.0f : _2851);
                                    float _2858 = mad(_2812, _2790, _2857);
                                    precise float _2859 = _2808 * _2790;
                                    precise float _2863 = _2856 * _2856;
                                    bool _2864 = _2856 == 0.0f;
                                    precise float _2866 = (-0.0f) - (((_2808 == 0.0f) || _2815) ? 0.0f : _2859);
                                    float _2867 = mad(_2810, _2789, _2866);
                                    float _2870 = rsqrt(mad(_2867, _2867, mad(_2858, _2858, _2864 ? 0.0f : _2863)));
                                    precise float _2871 = _2858 * _2870;
                                    bool _2873 = _2870 == 0.0f;
                                    float _2875 = ((_2858 == 0.0f) || _2873) ? 0.0f : _2871;
                                    uint _2876 = asuint(_2875);
                                    precise float _2877 = _2856 * _2870;
                                    float _2879 = (_2864 || _2873) ? 0.0f : _2877;
                                    uint _2880 = asuint(_2879);
                                    precise float _2881 = _2867 * _2870;
                                    float _2884 = ((_2867 == 0.0f) || _2873) ? 0.0f : _2881;
                                    uint _2885 = asuint(_2884);
                                    uint _32989;
                                    uint _32990;
                                    uint _32991;
                                    uint _32992;
                                    uint _32993;
                                    uint _32994;
                                    uint _32995;
                                    uint _32996;
                                    uint _32997;
                                    uint _32998;
                                    uint _32999;
                                    uint _33000;
                                    if (1.0f > _2468.z)
                                    {
                                        uint _2896 = asuint(asfloat(table_lists.Load<uint>((min((((_164 + 2112u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                                        bool _2898 = (_2896 >> 31u) != 0u;
                                        uint _2902 = min((_2898 ? HEAP_VIEW_SLOT : _2896), NULL_SLOT);
                                        uint _2906 = min(((_2898 ? (_2896 << 4u) : 0u) + 48u), 2147483584u) >> 2u;
                                        float4 _2914 = asfloat(uint4(_189, _189, heap_ByteAddressBuffer(_2902).Load<uint>((_2906 + 2u) * 4 + 0), heap_ByteAddressBuffer(_2902).Load<uint>((_2906 + 3u) * 4 + 0)));
                                        float _2915 = _2914.z;
                                        float _2916 = _2914.w;
                                        precise float _2930 = 1.0f - _2468.z;
                                        float _2931 = asfloat(_2672);
                                        precise float _2932 = _2916 * _2931;
                                        bool _2933 = _2916 == 0.0f;
                                        float _2937 = asfloat(_2673);
                                        precise float _2938 = _2916 * _2937;
                                        float4 _2944 = heap_Texture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((min((((_164 + 704u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0))), NULL_SLOT)).SampleLevel(_63, float2((_2933 || (_2931 == 0.0f)) ? 0.0f : _2932, (_2933 || (_2937 == 0.0f)) ? 0.0f : _2938), 0.0f);
                                        float _2948 = mad(_2944.y, 2.0f, -1.0f);
                                        float _2949 = mad(_2944.x, 2.0f, -1.0f);
                                        precise float _2950 = _2915 * _2948;
                                        bool _2951 = _2915 == 0.0f;
                                        float _2954 = (_2951 || (_2948 == 0.0f)) ? 0.0f : _2950;
                                        precise float _2955 = _2915 * _2949;
                                        float _2958 = (_2951 || (_2949 == 0.0f)) ? 0.0f : _2955;
                                        precise float _2959 = _2954 * _2879;
                                        bool _2960 = _2954 == 0.0f;
                                        precise float _2964 = _2954 * _2875;
                                        precise float _2968 = _2954 * _2884;
                                        float _2975 = mad(mad(_2958, _2834, (_2960 || (_2879 == 0.0f)) ? 0.0f : _2959), _2930, _1321);
                                        float _2976 = mad(mad(_2958, _2849, (_2960 || (_2875 == 0.0f)) ? 0.0f : _2964), _2930, _1317);
                                        float _2977 = mad(mad(_2958, _2839, (_2960 || (_2884 == 0.0f)) ? 0.0f : _2968), _2930, _1326);
                                        precise float _2978 = _2975 * _2975;
                                        bool _2979 = _2975 == 0.0f;
                                        float _2983 = rsqrt(mad(_2977, _2977, mad(_2976, _2976, _2979 ? 0.0f : _2978)));
                                        precise float _2984 = _2975 * _2983;
                                        bool _2985 = _2983 == 0.0f;
                                        precise float _2989 = _2976 * _2983;
                                        precise float _2994 = _2977 * _2983;
                                        _32989 = _2850;
                                        _32990 = _2840;
                                        _32991 = _2809;
                                        _32992 = _2811;
                                        _32993 = _2813;
                                        _32994 = asuint(((_2976 == 0.0f) || _2985) ? 0.0f : _2989);
                                        _32995 = asuint((_2979 || _2985) ? 0.0f : _2984);
                                        _32996 = asuint(((_2977 == 0.0f) || _2985) ? 0.0f : _2994);
                                        _32997 = _2835;
                                        _32998 = _2876;
                                        _32999 = _2885;
                                        _33000 = _2880;
                                    }
                                    else
                                    {
                                        _32989 = _2850;
                                        _32990 = _2840;
                                        _32991 = _2809;
                                        _32992 = _2811;
                                        _32993 = _2813;
                                        _32994 = _1318;
                                        _32995 = _1322;
                                        _32996 = _1327;
                                        _32997 = _2835;
                                        _32998 = _2876;
                                        _32999 = _2885;
                                        _33000 = _2880;
                                    }
                                    _2999 = _32989;
                                    _3000 = _32990;
                                    _3001 = _32991;
                                    _3002 = _32992;
                                    _3003 = _32993;
                                    _3004 = _32994;
                                    _3005 = _32995;
                                    _3006 = _32996;
                                    _3007 = _32997;
                                    _3008 = _32998;
                                    _3009 = _32999;
                                    _3010 = _33000;
                                }
                                else
                                {
                                    _2999 = 1065353216u;
                                    _3000 = 0u;
                                    _3001 = 0u;
                                    _3002 = 0u;
                                    _3003 = 1065353216u;
                                    _3004 = _1318;
                                    _3005 = _1322;
                                    _3006 = _1327;
                                    _3007 = 0u;
                                    _3008 = 0u;
                                    _3009 = 0u;
                                    _3010 = 1065353216u;
                                }
                                float _3011 = asfloat(_3005);
                                precise float _3012 = _2433 - _3011;
                                float _3014 = asfloat(_3004);
                                precise float _3015 = asfloat(_2670) - _3014;
                                float _3016 = asfloat(_3006);
                                precise float _3017 = _2438 - _3016;
                                float _3018 = asfloat(_2751);
                                float _3021 = mad(_3012, _2397, _3011);
                                float _3022 = mad(_3015, _2397, _3014);
                                float _3023 = mad(_3017, _2397, _3016);
                                precise float _3024 = _3021 * _3021;
                                bool _3025 = _3021 == 0.0f;
                                float _3029 = rsqrt(mad(_3023, _3023, mad(_3022, _3022, _3025 ? 0.0f : _3024)));
                                precise float _3030 = _3029 * _3022;
                                bool _3031 = _3029 == 0.0f;
                                precise float _3036 = _3029 * _3021;
                                precise float _3040 = _3029 * _3023;
                                uint _3200;
                                uint _3201;
                                uint _3202;
                                uint _3203;
                                uint _3204;
                                if ((0.01960784383118152618408203125f < _3018) ? (!_2752) : true)
                                {
                                    _3200 = _2751;
                                    _3201 = 1u | _2671;
                                    _3202 = _1318;
                                    _3203 = _1322;
                                    _3204 = _1327;
                                }
                                else
                                {
                                    float _3049 = mad(asfloat(_2673), 2.0f, -1.0f);
                                    float _3051 = mad(asfloat(_2672), 2.0f, -1.0f);
                                    uint _3060 = asuint(asfloat(table_lists.Load<uint>((min((((_164 + 2112u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                                    bool _3062 = (_3060 >> 31u) != 0u;
                                    uint _3066 = min((_3062 ? HEAP_VIEW_SLOT : _3060), NULL_SLOT);
                                    uint _3070 = min(((_3062 ? (_3060 << 4u) : 0u) + 80u), 2147483584u) >> 2u;
                                    float3 _3080 = asfloat(uint3(heap_ByteAddressBuffer(_3066).Load<uint>(_3070 * 4 + 0), heap_ByteAddressBuffer(_3066).Load<uint>((_3070 + 1u) * 4 + 0), heap_ByteAddressBuffer(_3066).Load<uint>((_3070 + 2u) * 4 + 0)));
                                    float _3081 = _3080.x;
                                    float _3082 = _3080.y;
                                    float _3083 = _3080.z;
                                    precise float _3084 = _3049 * _3049;
                                    float _3087 = asfloat(_3007);
                                    precise float _3088 = _3087 * _3051;
                                    bool _3090 = _3051 == 0.0f;
                                    float _3093 = asfloat(_2999);
                                    precise float _3094 = _3093 * _3051;
                                    float _3100 = mad(asfloat(_3010), _3049, ((_3087 == 0.0f) || _3090) ? 0.0f : _3088);
                                    float _3101 = asfloat(_3000);
                                    precise float _3102 = _3101 * _3051;
                                    float _3107 = mad(asfloat(_3008), _3049, ((_3093 == 0.0f) || _3090) ? 0.0f : _3094);
                                    float _3108 = sqrt(mad(_3051, _3051, (_3049 == 0.0f) ? 0.0f : _3084));
                                    precise float _3109 = _3100 * _3100;
                                    float _3113 = mad(asfloat(_3009), _3049, ((_3101 == 0.0f) || _3090) ? 0.0f : _3102);
                                    precise float _3115 = _3081 * _3108;
                                    float _3122 = log2(clamp(((_3081 == 0.0f) || (_3108 == 0.0f)) ? 0.0f : _3115, 0.0f, 1.0f));
                                    float _3123 = rsqrt(mad(_3113, _3113, mad(_3107, _3107, (_3100 == 0.0f) ? 0.0f : _3109)));
                                    precise float _3124 = _3083 * _3122;
                                    precise float _3129 = (-0.0f) - _3100;
                                    float _3130 = asfloat(_3002);
                                    precise float _3131 = (-0.0f) - _3130;
                                    float _3132 = mad(_3129, _3123, _3131);
                                    precise float _3134 = (-0.0f) - _3107;
                                    float _3135 = asfloat(_3001);
                                    precise float _3136 = (-0.0f) - _3135;
                                    float _3137 = mad(_3134, _3123, _3136);
                                    precise float _3138 = (-0.0f) - _3113;
                                    float _3139 = asfloat(_3003);
                                    precise float _3140 = (-0.0f) - _3139;
                                    float _3141 = mad(_3138, _3123, _3140);
                                    precise float _3142 = _3082 * _3132;
                                    bool _3143 = _3082 == 0.0f;
                                    precise float _3148 = _3082 * _3137;
                                    precise float _3153 = _3082 * _3141;
                                    precise float _3158 = (-0.0f) - exp2(((_3083 == 0.0f) || (_3122 == 0.0f)) ? 0.0f : _3124);
                                    float _3159 = mad(_3158, (_3143 || (_3132 == 0.0f)) ? 0.0f : _3142, mad(_3082, _3132, _3130));
                                    float _3160 = mad(_3158, (_3143 || (_3137 == 0.0f)) ? 0.0f : _3148, mad(_3082, _3137, _3135));
                                    float _3161 = mad(_3158, (_3143 || (_3141 == 0.0f)) ? 0.0f : _3153, mad(_3082, _3141, _3139));
                                    precise float _3162 = _3159 * _3159;
                                    float _3167 = rsqrt(mad(_3161, _3161, mad(_3160, _3160, (_3159 == 0.0f) ? 0.0f : _3162)));
                                    precise float _3168 = (-0.0f) - _1321;
                                    precise float _3170 = (-0.0f) - _1317;
                                    float _3173 = mad(mad(_3159, _3167, _3168), _3018, _1321);
                                    float _3174 = mad(mad(_3160, _3167, _3170), _3018, _1317);
                                    float _3175 = mad(mad(_3161, _3167, _1350), _3018, _1326);
                                    precise float _3176 = _3173 * _3173;
                                    bool _3177 = _3173 == 0.0f;
                                    float _3181 = rsqrt(mad(_3175, _3175, mad(_3174, _3174, _3177 ? 0.0f : _3176)));
                                    precise float _3185 = _3174 * _3181;
                                    bool _3187 = _3181 == 0.0f;
                                    precise float _3191 = _3173 * _3181;
                                    precise float _3195 = _3175 * _3181;
                                    _3200 = asuint(_3181);
                                    _3201 = 2053u | _2671;
                                    _3202 = asuint(((_3174 == 0.0f) || _3187) ? 0.0f : _3185);
                                    _3203 = asuint((_3177 || _3187) ? 0.0f : _3191);
                                    _3204 = asuint(((_3175 == 0.0f) || _3187) ? 0.0f : _3195);
                                }
                                _32976 = asuint((_3031 || (_3022 == 0.0f)) ? 0.0f : _3030);
                                _32977 = _3201;
                                _32979 = _3200;
                                _32980 = _3201;
                                _32981 = (uint((_1199.x == 0.0f) ? 0.0f : _2721) >> 6u) & 1u;
                                _32982 = _2398;
                                _32983 = asuint(asfloat(heap_ByteAddressBuffer(_2711).Load<uint>((min(((_2740 < _2720) ? 1500u : _2740), 2147483584u) >> 2u) * 4 + 0)));
                                _32984 = asuint((_3031 || _3025) ? 0.0f : _3036);
                                _32985 = asuint((_3031 || (_3023 == 0.0f)) ? 0.0f : _3040);
                                _32986 = _3202;
                                _32987 = _3203;
                                _32988 = _3204;
                            }
                            else
                            {
                                _32976 = _2670;
                                _32977 = _2671;
                                _32979 = _1202;
                                _32980 = _2474;
                                _32981 = 0u;
                                _32982 = 0u;
                                _32983 = 0u;
                                _32984 = _2434;
                                _32985 = _2439;
                                _32986 = _1318;
                                _32987 = _1322;
                                _32988 = _1327;
                            }
                            _3217 = _32976;
                            _3218 = _32977;
                            _3219 = 0u;
                            _3220 = _32979;
                            _3221 = _32980;
                            _3222 = _32981;
                            _3223 = _32982;
                            _3224 = _32983;
                            _3225 = _32984;
                            _3226 = _32985;
                            _3227 = _32986;
                            _3228 = _32987;
                            _3229 = _32988;
                        }
                        else
                        {
                            _3217 = _2670;
                            _3218 = _2671;
                            _3219 = _2672;
                            _3220 = _1202;
                            _3221 = _2474;
                            _3222 = _2699;
                            _3223 = _2674;
                            _3224 = _2675;
                            _3225 = _2434;
                            _3226 = _2439;
                            _3227 = _1318;
                            _3228 = _1322;
                            _3229 = _1327;
                        }
                        uint _3289;
                        uint _3290;
                        uint _3291;
                        uint _3292;
                        uint _3293;
                        uint _3294;
                        uint _3295;
                        uint _3296;
                        uint _3297;
                        uint _3298;
                        uint _3299;
                        uint _3300;
                        if (_2702)
                        {
                            _3289 = _3217;
                            _3290 = _3218;
                            _3291 = _3219;
                            _3292 = _2471;
                            _3293 = _3222;
                            _3294 = _3223;
                            _3295 = _3224;
                            _3296 = _3225;
                            _3297 = _3226;
                            _3298 = _3227;
                            _3299 = _3228;
                            _3300 = _3229;
                        }
                        else
                        {
                            precise float _3230 = 255.0f * _2468.x;
                            uint _3233 = 16u | _3218;
                            uint _3234 = uint((_2468.x == 0.0f) ? 0.0f : _3230);
                            uint _3236 = 127u & _3234;
                            uint _3238 = (_3234 & 128u) | _2698;
                            bool _3239 = 0u != _3238;
                            float _3240 = asfloat(_3220);
                            precise float _3241 = 255.0f * _3240;
                            uint _3251 = _3239 ? (((_3239 ? uint(asfloat(_3239 ? asuint((_3240 == 0.0f) ? 0.0f : _3241) : _3238)) : _3238) >> 6u) & 1u) : 0u;
                            uint _32964;
                            uint _32965;
                            uint _32966;
                            uint _32967;
                            uint _32968;
                            uint _32969;
                            uint _32970;
                            uint _32971;
                            uint _32972;
                            uint _32973;
                            uint _32974;
                            uint _32975;
                            if (_2701)
                            {
                                precise float _3253 = asfloat(_3225) - _1321;
                                precise float _3255 = asfloat(_3217) - _1317;
                                precise float _3257 = asfloat(_3226) - _1326;
                                float _3258 = asfloat(_2701 ? _2398 : 0u);
                                float _3259 = mad(_3258, _3253, _1321);
                                float _3260 = mad(_3258, _3255, _1317);
                                float _3261 = mad(_3258, _3257, _1326);
                                precise float _3262 = _3259 * _3259;
                                bool _3263 = _3259 == 0.0f;
                                float _3266 = mad(_3261, _3261, mad(_3260, _3260, _3263 ? 0.0f : _3262));
                                float _3268 = rsqrt(_3266);
                                precise float _3269 = _3268 * _3260;
                                bool _3270 = _3268 == 0.0f;
                                precise float _3275 = _3268 * _3259;
                                precise float _3279 = _3268 * _3261;
                                _32964 = asuint((_3270 || (_3260 == 0.0f)) ? 0.0f : _3269);
                                _32965 = _3233;
                                _32966 = _2476;
                                _32967 = asuint(_3266);
                                _32968 = _3251;
                                _32969 = _2398;
                                _32970 = _3236;
                                _32971 = asuint((_3270 || _3263) ? 0.0f : _3275);
                                _32972 = asuint((_3270 || (_3261 == 0.0f)) ? 0.0f : _3279);
                                _32973 = _1318;
                                _32974 = _1322;
                                _32975 = _1327;
                            }
                            else
                            {
                                _32964 = _3217;
                                _32965 = _3233;
                                _32966 = _2476;
                                _32967 = _2471;
                                _32968 = _3251;
                                _32969 = 0u;
                                _32970 = _3236;
                                _32971 = _3225;
                                _32972 = _3226;
                                _32973 = _1318;
                                _32974 = _1322;
                                _32975 = _1327;
                            }
                            _3289 = _32964;
                            _3290 = _32965;
                            _3291 = _32966;
                            _3292 = _32967;
                            _3293 = _32968;
                            _3294 = _32969;
                            _3295 = _32970;
                            _3296 = _32971;
                            _3297 = _32972;
                            _3298 = _32973;
                            _3299 = _32974;
                            _3300 = _32975;
                        }
                        uint _32948;
                        uint _32950;
                        uint _32952;
                        uint _32954;
                        uint _32956;
                        uint _32958;
                        uint _32960;
                        uint _32962;
                        if ((0u != _3293) ? (!(0u != ((_3290 & 1024u) | _2698))) : true)
                        {
                            _32948 = _3290;
                            _32950 = _3292;
                            _32952 = _3221;
                            _32954 = _3291;
                            _32956 = _3295;
                            _32958 = _3298;
                            _32960 = _3299;
                            _32962 = _3300;
                        }
                        else
                        {
                            float _3309 = asfloat(_3299);
                            precise float _3310 = asfloat(_3296) - _3309;
                            float _3312 = asfloat(_3298);
                            precise float _3313 = asfloat(_3289) - _3312;
                            float _3314 = asfloat(_3294);
                            float _3315 = mad(_3314, _3310, _3309);
                            float _3317 = asfloat(_3300);
                            precise float _3318 = asfloat(_3297) - _3317;
                            float _3319 = mad(_3314, _3313, _3312);
                            precise float _3320 = _3315 * _3315;
                            bool _3321 = _3315 == 0.0f;
                            float _3323 = mad(_3314, _3318, _3317);
                            float _3326 = rsqrt(mad(_3323, _3323, mad(_3319, _3319, _3321 ? 0.0f : _3320)));
                            precise float _3327 = _3326 * _3319;
                            bool _3328 = _3326 == 0.0f;
                            precise float _3333 = _3326 * _3315;
                            precise float _3337 = _3326 * _3323;
                            _32948 = _3290;
                            _32950 = _3292;
                            _32952 = _3221;
                            _32954 = _3291;
                            _32956 = _3295;
                            _32958 = asuint((_3328 || (_3319 == 0.0f)) ? 0.0f : _3327);
                            _32960 = asuint((_3328 || _3321) ? 0.0f : _3333);
                            _32962 = asuint((_3328 || (_3323 == 0.0f)) ? 0.0f : _3337);
                        }
                        _32949 = _32948;
                        _32951 = _32950;
                        _32953 = _32952;
                        _32955 = _32954;
                        _32957 = _32956;
                        _32959 = _32958;
                        _32961 = _32960;
                        _32963 = _32962;
                    }
                    _3350 = _32949;
                    _3351 = _32951;
                    _3352 = _32953;
                    _3353 = _32955;
                    _3354 = _32957;
                    _3355 = _32959;
                    _3356 = _32961;
                    _3357 = _32963;
                }
                else
                {
                    _3350 = _2048;
                    _3351 = asuint(_2414);
                    _3352 = asuint(_2375);
                    _3353 = _1887;
                    _3354 = 0u;
                    _3355 = _1318;
                    _3356 = _1322;
                    _3357 = _1327;
                }
                precise float _3358 = _1632.x - _1634;
                float _3359 = mad(_3358, _1663, _1634);
                uint _3390;
                if (_1673)
                {
                    uint _3365 = asuint(asfloat(table_lists.Load<uint>((_169 >> 2u) * 4 + 0)));
                    bool _3367 = (_3365 >> 31u) != 0u;
                    uint _3371 = min((_3367 ? HEAP_VIEW_SLOT : _3365), NULL_SLOT);
                    uint _3375 = min(((_3367 ? (_3365 << 4u) : 0u) + 192u), 2147483584u) >> 2u;
                    float2 _3382 = asfloat(uint2(heap_ByteAddressBuffer(_3371).Load<uint>(_3375 * 4 + 0), heap_ByteAddressBuffer(_3371).Load<uint>((_3375 + 1u) * 4 + 0)));
                    float _3384 = _3382.y;
                    precise float _3385 = _3382.x - _3384;
                    precise float _3386 = _3384 - _3359;
                    _3390 = asuint(mad(mad(_3385, _1663, _3386), _1671, _3359));
                }
                else
                {
                    _3390 = asuint(_3359);
                }
                precise float _3391 = _1974 * _1321;
                bool _3392 = _1974 == 0.0f;
                float _3395 = asfloat(_3353);
                float _3398 = mad(_1984, _1326, mad(_1972, _1317, (_3392 || _1330) ? 0.0f : _3391));
                uint _8310;
                uint _8311;
                uint _8312;
                uint _8313;
                uint _8314;
                bool _32385;
                bool _33052;
                if (countbits(WaveActiveBallot((0.0f == _3395) ? (!(0.0f >= _3398)) : true).x) != 0u)
                {
                    uint _3417 = asuint(heap_Texture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((_291 >> 2u) * 4 + 0))), NULL_SLOT)).Load(int3(uint2(_413, _414), 0u)).y);
                    float _3418 = asfloat(_3356);
                    precise float _3419 = _2447 * _3418;
                    bool _3426 = 0.0f < _3395;
                    float _3431 = mad(((_2414 == 0.0f) || _2442) ? 0.0f : _2448, asfloat(_3357), mad(((_2410 == 0.0f) || _2442) ? 0.0f : _2440, asfloat(_3355), ((_2447 == 0.0f) || (_3418 == 0.0f)) ? 0.0f : _3419));
                    precise float _3432 = _3431 * _3431;
                    float _3434 = (_3431 == 0.0f) ? 0.0f : _3432;
                    precise float _3435 = (-0.0f) - _3434;
                    float _3437 = clamp(mad(_3435, _3434, 1.0f), 0.0f, 1.0f);
                    uint _3442 = asuint(asfloat(table_lists.Load<uint>((_1909 >> 2u) * 4 + 0)));
                    bool _3444 = (_3442 >> 31u) != 0u;
                    uint _3448 = min((_3444 ? HEAP_VIEW_SLOT : _3442), NULL_SLOT);
                    uint _3452 = min(((_3444 ? (_3442 << 4u) : 0u) + 256u), 2147483584u) >> 2u;
                    float2 _3459 = asfloat(uint2(heap_ByteAddressBuffer(_3448).Load<uint>(_3452 * 4 + 0), heap_ByteAddressBuffer(_3448).Load<uint>((_3452 + 1u) * 4 + 0)));
                    float _3460 = _3459.x;
                    uint _3462 = 7u & _3417;
                    bool _3464 = 5u != _3462;
                    bool _3470 = 1u == (3u & _3417);
                    precise float _3471 = 0.0024999999441206455230712890625f * _1218;
                    float _3475 = asfloat((_3426 && ((0u == (3104u & _3350)) && _3464)) ? 1000593162u : 981668463u);
                    float _3476 = mad((_1753 == 0.0f) ? 0.0f : _1759, _3475, _3475);
                    uint _3477 = _3470 ? 0u : asuint(_1221 ? 0.0f : _3471);
                    precise float _3478 = _3476 * _3437;
                    float _3482 = ((_3476 == 0.0f) || (_3437 == 0.0f)) ? 0.0f : _3478;
                    uint _3483 = asuint(_3482);
                    float _3491 = (((_3483 | _3477) & 2147483647u) == 0u) ? asfloat(_3483 & _3477) : max(_3482, asfloat(_3477));
                    uint _3493 = asuint(mad(_3491, _1317, _1223));
                    uint _3495 = asuint(mad(_3491, _1321, _1248));
                    uint _3497 = asuint(mad(_3491, _1326, _1227));
                    uint _3498 = _1673 ? 16u : 32u;
                    uint _3625;
                    if (_3460 <= _1218)
                    {
                        uint _3504 = asuint(asfloat(table_lists.Load<uint>((_1042 >> 2u) * 4 + 0)));
                        uint _3505 = min(_3504, NULL_SLOT);
                        uint _3514 = asuint(asfloat(view_shifts.Load<uint>((min((min(_3504, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                        uint _3515 = 1532u + _3514;
                        uint _3525 = 1536u + _3514;
                        uint _3535 = 1520u + _3514;
                        float _3547 = float(asuint(asfloat(heap_ByteAddressBuffer(_3505).Load<uint>((min(((_3515 < _3514) ? 1532u : _3515), 2147483584u) >> 2u) * 4 + 0))) + _413);
                        float _3548 = float(asuint(asfloat(heap_ByteAddressBuffer(_3505).Load<uint>((min(((_3525 < _3514) ? 1536u : _3525), 2147483584u) >> 2u) * 4 + 0))) + _414);
                        precise float _3549 = 0.3333333432674407958984375f * _3547;
                        float _3552 = (_3547 == 0.0f) ? 0.0f : _3549;
                        precise float _3553 = 0.3333333432674407958984375f * _3548;
                        float _3555 = (_3548 == 0.0f) ? 0.0f : _3553;
                        float _3556 = frac(_3552);
                        float _3558 = (_3556 >= 1.0f) ? 0.999999940395355224609375f : _3556;
                        precise float _3560 = (-0.0f) - _3552;
                        precise float _3562 = (-0.0f) - _3558;
                        float _3563 = (_3552 >= _3560) ? _3558 : _3562;
                        float _3564 = frac(_3555);
                        float _3566 = (_3564 >= 1.0f) ? 0.999999940395355224609375f : _3564;
                        precise float _3567 = (-0.0f) - _3555;
                        precise float _3569 = 3.0f * _3563;
                        precise float _3572 = (-0.0f) - _3566;
                        uint _3577 = asuint(asfloat(heap_ByteAddressBuffer(_3505).Load<uint>((min(((_3535 < _3514) ? 1520u : _3535), 2147483584u) >> 2u) * 4 + 0))) + uint(int(mad(9.0f, (_3555 >= _3567) ? _3566 : _3572, (_3563 == 0.0f) ? 0.0f : _3569)));
                        uint _3585 = uint((954437177ull * uint64_t(_3577)) >> 32ull) >> 1u;
                        uint _3588 = _3577 - ((_3585 << 3u) + _3585);
                        bool _3589 = 0u != _3588;
                        float _3605 = asfloat(_3589 ? asuint(float((_3589 ? ((407331666u >> ((_3589 ? (28u & (_3589 ? ((_3588 << 2u) + 28u) : 1063675494u)) : 1063675494u) & 31u)) & 15u) : 1063675494u) & 255u)) : 1063675494u);
                        precise float _3606 = 0.100000001490116119384765625f * _3605;
                        precise float _3612 = _3459.y - _3460;
                        precise float _3613 = _1218 - _3460;
                        precise float _3614 = 1.0f / _3612;
                        precise float _3615 = _3613 * _3614;
                        _3625 = ((asfloat(_3589 ? asuint((_3605 == 0.0f) ? 0.0f : _3606) : 1063675494u) > clamp(((_3613 == 0.0f) || (_3614 == 0.0f)) ? 0.0f : _3615, 0.0f, 1.0f)) ? 0u : 128u) | _3498;
                    }
                    else
                    {
                        _3625 = _3498;
                    }
                    bool _3626 = 0.0f > _3398;
                    uint _3774;
                    uint _3775;
                    uint _3776;
                    if (_3426 ? (_3464 ? (!_3626) : true) : true)
                    {
                        _3774 = _3493;
                        _3775 = _3495;
                        _3776 = _3497;
                    }
                    else
                    {
                        uint _3700;
                        if (0u == _3462)
                        {
                            uint _3640 = asuint(asfloat(table_lists.Load<uint>((min((((_164 + 608u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                            uint _3641 = min(_3640, NULL_SLOT);
                            uint _3650 = asuint(asfloat(view_shifts.Load<uint>((min((min(_3640, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                            uint _3652 = (((uint((_1199.w == 0.0f) ? 0.0f : _1856) << 8u) | uint((_1199.z == 0.0f) ? 0.0f : _1853)) * 48u) + 12u;
                            uint _3653 = _3652 + _3650;
                            uint _3670 = asuint(asfloat(table_lists.Load<uint>((min((((_164 + 96u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                            uint _3671 = min(_3670, NULL_SLOT);
                            uint _3680 = asuint(asfloat(view_shifts.Load<uint>((min((min(_3670, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                            uint _3683 = ((asuint(asfloat(heap_ByteAddressBuffer(_3641).Load<uint>((min(((_3653 < _3650) ? _3652 : _3653), 2147483584u) >> 2u) * 4 + 0))) >> 16u) * 32u) + 24u;
                            uint _3684 = _3683 + _3680;
                            _3700 = (_3426 && (_3464 && (_3626 && (1u == (1u & (asuint(asfloat(heap_ByteAddressBuffer(_3671).Load<uint>((min(((_3684 < _3680) ? _3683 : _3684), 2147483584u) >> 2u) * 4 + 0))) >> 20u)))))) ? 4294967295u : 0u;
                        }
                        else
                        {
                            _3700 = 0u;
                        }
                        uint _32945;
                        uint _32946;
                        uint _32947;
                        if (4294967295u == _3700)
                        {
                            _32945 = _3493;
                            _32946 = _3495;
                            _32947 = _3497;
                        }
                        else
                        {
                            uint _3765;
                            if (0u != _3354)
                            {
                                uint _3715 = asuint(asfloat(table_lists.Load<uint>((min((((_164 + 640u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                                uint _3716 = min(_3715, NULL_SLOT);
                                uint _3725 = asuint(asfloat(view_shifts.Load<uint>((min((min(_3715, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                                precise float _3726 = 1.0f - _3395;
                                float _3727 = log2(_3726);
                                uint _3728 = _3354 * 48u;
                                uint _3729 = _3728 + 36u;
                                uint _3730 = _3729 + _3725;
                                float _3737 = asfloat(heap_ByteAddressBuffer(_3716).Load<uint>((min(((_3730 < _3725) ? _3729 : _3730), 2147483584u) >> 2u) * 4 + 0));
                                uint _3738 = _3728 + 40u;
                                uint _3739 = _3738 + _3725;
                                float _3746 = asfloat(heap_ByteAddressBuffer(_3716).Load<uint>((min(((_3739 < _3725) ? _3738 : _3739), 2147483584u) >> 2u) * 4 + 0));
                                uint _3747 = _3728 + 44u;
                                uint _3748 = _3747 + _3725;
                                precise float _3756 = _3727 * _3737;
                                precise float _3761 = asfloat(heap_ByteAddressBuffer(_3716).Load<uint>((min(((_3748 < _3725) ? _3747 : _3748), 2147483584u) >> 2u) * 4 + 0)) - _3746;
                                _3765 = asuint(mad(exp2(((_3727 == 0.0f) || (_3737 == 0.0f)) ? 0.0f : _3756), _3761, _3746));
                            }
                            else
                            {
                                _3765 = _3470 ? 1022739087u : 1036831949u;
                            }
                            precise float _3767 = (-0.0f) - asfloat(_3765);
                            _32945 = asuint(mad(_3767, _1317, _1223));
                            _32946 = asuint(mad(_3767, _1321, _1248));
                            _32947 = asuint(mad(_3767, _1326, _1227));
                        }
                        _3774 = _32945;
                        _3775 = _32946;
                        _3776 = _32947;
                    }
                    float _3777 = abs(_3398);
                    uint _3779 = asuint(_3777);
                    float _3786 = asfloat(_1328 ? asuint(mad(0.5f, asfloat(_1328 ? asuint(((_1367 & 2147483647u) == 0u) ? asfloat(_1367) : min(_1363, _1364)) : asuint(_1311)), asfloat(_1328 ? asuint((_1394 == 0.0f) ? 0.0f : _1395) : 0u))) : 0u);
                    precise float _3787 = _3786 + _647;
                    uint _3788 = asuint(_3787);
                    precise float _3789 = 8.5f + _3786;
                    precise float _3791 = 1.0f / ((((1036831949u | _3779) & 2147483647u) == 0u) ? asfloat(1036831949u & _3779) : max(0.100000001490116119384765625f, _3777));
                    uint4 _3800 = WaveActiveBallot(true);
                    precise float _3803 = (-140.0f) + _1218;
                    uint _3805 = 516u | _3625;
                    uint _3813 = countbits((WaveGetLaneIndex() >= 32u) ? 4294967295u : ((1u << (WaveGetLaneIndex() & 31u)) - 1u));
                    precise float _3814 = 0.01666666753590106964111328125f * _3803;
                    float _3818 = clamp((_3803 == 0.0f) ? 0.0f : _3814, 0.0f, 1.0f);
                    precise float _3821 = (-2.0f) * _3818;
                    precise float _3822 = _3821 + 3.0f;
                    uint _3823 = _271 & 65535u;
                    precise float _3825 = mad(0.20000000298023223876953125f, _3791, _3789) + ((((981668463u | _3788) & 2147483647u) == 0u) ? asfloat(981668463u & _3788) : max(0.001000000047497451305389404296875f, _3787));
                    uint _3832 = uint((uint64_t(_267) | (uint64_t(_3823) << 32ull)) >> 8ull);
                    precise float _3833 = _3818 * _3818;
                    float _3835 = (_3818 == 0.0f) ? 0.0f : _3833;
                    precise float _3836 = (-5.0f) * _3835;
                    uint _3840 = WaveReadLaneAt(_3832, firstbitlow(_3800.x));
                    float _3841 = mad((_3835 == 0.0f) ? 0.0f : _3836, _3822, _3825);
                    uint64_t _3843 = uint64_t(_3840) << 8ull;
                    uint _3847 = uint(_3843) | 48u;
                    uint _3852 = min(((_3847 >> 16u) | ((uint(_3843 >> 32ull) & 255u) << 16u)), 2097151u);
                    uint _3855 = min((_3852 << 3u), 2147483584u) >> 2u;
                    float2 _3862 = asfloat(uint2(0u, 0u));
                    uint _3865 = asuint(_3862.x);
                    uint _3875 = min((_272 + _3865), NULL_SLOT);
                    uint _3885 = 1u;
                    bool _3886 = int(_3885) > int(0u);
                    uint4 _3887 = WaveActiveBallot(_3886);
                    uint _3888 = _3887.x;
                    uint _7346;
                    uint _7347;
                    uint _7348;
                    uint _7349;
                    uint _7350;
                    uint _7351;
                    uint _7352;
                    bool _32387;
                    bool _33051;
                    if (_3886)
                    {
                        // site 0 (console E 0x1da8, X 0x2ca8): the walk is a host ray query of scene0; the root load before
                        // it (header +48) is the constant 1. The header comment says what each value is.
                        {
                            float3 rq_origin = float3(asfloat(_3774), asfloat(_3775), asfloat(_3776));
                            float3 rq_direction = float3(_1972, _1974, _1984);
                            float rq_tmin = max(_3841, 0.0f);
                            float rq_tmax = asfloat(1166016512u);
                            bool rq_hit = false;
                            float rq_t = 0.0f;
                            float2 rq_bary = 0.0f.xx;
                            bool rq_front = false;
                            uint rq_count = 0u;
                            if ((rq_tmin < rq_tmax) && !isnan(_3841) && !any(isnan(rq_origin)) && !any(isnan(rq_direction)))
                            {
                                RayQuery<RAY_FLAG_ACCEPT_FIRST_HIT_AND_END_SEARCH | RAY_FLAG_SKIP_PROCEDURAL_PRIMITIVES> rq;
                                RayDesc rq_ray = { rq_origin, rq_tmin, rq_direction, rq_tmax };
                                rq.TraceRayInline(scene0, _3805, 0xA0u, rq_ray);
                                while (rq.Proceed())
                                {
                                    // the walk's stop (console 0x2bcc): the lane leaves where 65535u > its count of passes fails
                                    if (!(65535u > rq_count))
                                    {
                                        rq.Abort();
                                        break;
                                    }
                                    rq_count = rq_count + 1u;
                                    // a non-opaque candidate: the body decides; its commit ends the walk (accept-first)
                                    if ((rq.CandidateType() == CANDIDATE_NON_OPAQUE_TRIANGLE) && site0_commits(rq.CandidateTriangleRayT(),
                                        rq.CandidateInstanceID(), rq.CandidateInstanceContributionToHitGroupIndex(), rq.CandidateGeometryIndex(), _164, _1974, _3775, _1972, _3774, _1984, _3776, _64))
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
                            _7346 = rq_hit ? asuint(rq_bary.y) : 0u; // v43 BaryJ
                            _7347 = rq_hit ? asuint(rq_t) : 1166016512u; // v44 CommittedTOrEntry
                            _7348 = rq_hit ? asuint(rq_bary.x) : 0u; // v45 BaryI
                            _7349 = rq_hit ? 1u : 0u; // v46 Hit
                            _7350 = rq_hit ? 1u : 0u; // v49 Instance
                            _7351 = rq_count; // v50 count
                            _7352 = _3352; // the walk's scratch: its value at E
                            _33051 = false; // as at a walk left normally
                            _32387 = true; // as at a walk left normally
                        }
                    }
                    else
                    {
                        _7346 = 0u;
                        _7347 = 1166016512u;
                        _7348 = 0u;
                        _7349 = 0u;
                        _7350 = 0u;
                        _7351 = 0u;
                        _7352 = _3352;
                        _33051 = false;
                        _32387 = true;
                    }
                    uint _32807;
                    uint _32809;
                    uint _32811;
                    uint _32813;
                    uint _32815;
                    bool _33063;
                    if (_32387)
                    {
                        bool _7356 = 0u != _7349;
                        bool _7358 = 65534u < _7351;
                        bool _7360 = 0u != (_7356 ? ((4u > (4u & _7349)) ? 1u : 2u) : 0u);
                        uint _7630;
                        uint _7632;
                        uint _7633;
                        uint _7634;
                        uint _7635;
                        uint _7636;
                        if (_7358 ? false : (!_7360))
                        {
                            _7630 = 3296329728u;
                            _7632 = 0u;
                            _7633 = 0u;
                            _7634 = 0u;
                            _7635 = 0u;
                            _7636 = 0u;
                        }
                        else
                        {
                            uint64_t _7367 = uint64_t(_7350 >> 3u) << 6ull;
                            uint _7368 = uint(_7367);
                            uint _7371 = _7368 + (_267 & 4294967040u);
                            bool _7372 = _7371 < _7368;
                            bool _7378 = 0u != _7350;
                            uint _7379 = 52u | _7371;
                            uint _7382 = ((((_3823 & 255u) + uint(_7367 >> 32ull)) + uint(_7358 ? _7372 : (_7360 && _7372))) & 255u) << 16u;
                            uint _7384 = min(((_7379 >> 16u) | _7382), 2097151u);
                            uint _7387 = min((_7384 << 3u), 2147483584u) >> 2u;
                            float2 _7394 = asfloat(uint2(0u, 0u));
                            uint _7397 = asuint(_7394.x);
                            uint _7407 = min((_272 + _7397), NULL_SLOT);
                            uint _7414 = rt_contribution;
                            bool _7419 = _7378 ? (!_7356) : true;
                            bool _7421 = _7358 ? _7419 : (_7360 ? _7419 : true);
                            uint _7517;
                            if (_7421)
                            {
                                _7517 = 0u;
                            }
                            else
                            {
                                uint _7422 = 60u | _7371;
                                uint _7426 = min(((_7422 >> 16u) | _7382), 2097151u);
                                uint _7429 = min((_7426 << 3u), 2147483584u) >> 2u;
                                float2 _7436 = asfloat(uint2(0u, 0u));
                                uint _7439 = asuint(_7436.x);
                                uint _7449 = min((_272 + _7439), NULL_SLOT);
                                uint _7456 = 0u;
                                uint64_t _7460 = uint64_t(_7349 >> 3u) << 6ull;
                                uint64_t _7465 = uint64_t(asuint(asfloat(_7456))) << 8ull;
                                uint _7466 = uint(_7465);
                                uint _7469 = _7466 + uint(_7460);
                                bool _7472 = _7378 && (_7356 && (_7469 < _7466));
                                uint _7478 = 48u | _7469;
                                uint _7483 = min(((_7478 >> 16u) | ((((uint(_7465 >> 32ull) + uint(_7460 >> 32ull)) + uint(_7358 ? _7472 : (_7360 && _7472))) & 255u) << 16u)), 2097151u);
                                uint _7486 = min((_7483 << 3u), 2147483584u) >> 2u;
                                float2 _7493 = asfloat(uint2(0u, 0u));
                                uint _7496 = asuint(_7493.x);
                                uint _7506 = min((_272 + _7496), NULL_SLOT);
                                _7517 = asuint(asfloat((rt_geometry << 8u))) >> 8u;
                            }
                            uint _7518 = _7517 + (16383u & asuint(asfloat(_7414)));
                            uint _32818;
                            uint _32820;
                            uint _32821;
                            uint _32822;
                            uint _32823;
                            if (_7421)
                            {
                                _32818 = _7347;
                                _32820 = _7346;
                                _32821 = _7348;
                                _32822 = _7518;
                                _32823 = 4294967295u;
                            }
                            else
                            {
                                uint _7519 = 60u | _7371;
                                uint _7520 = 7u & _7349;
                                uint _7524 = min(((_7519 >> 16u) | _7382), 2097151u);
                                uint _7527 = min((_7524 << 3u), 2147483584u) >> 2u;
                                float2 _7534 = asfloat(uint2(0u, 0u));
                                uint _7537 = asuint(_7534.x);
                                uint _7547 = min((_272 + _7537), NULL_SLOT);
                                uint _7554 = 0u;
                                uint64_t _7561 = uint64_t(_7349 >> 3u) << 6ull;
                                bool _7566 = _7378 && (_7356 && (2u > _7520));
                                uint _7569 = (_7358 ? _7566 : (_7360 && _7566)) ? ((_7520 << 2u) + 52u) : 52u;
                                uint _7570 = _7569 + uint(_7561);
                                bool _7573 = _7378 && (_7356 && (_7570 < _7569));
                                uint64_t _7579 = uint64_t(asuint(asfloat(_7554))) << 8ull;
                                uint _7583 = _7570 + uint(_7579);
                                bool _7586 = _7378 && (_7356 && (_7583 < _7570));
                                uint _7596 = min(((_7583 >> 16u) | (((((uint(_7561 >> 32ull) + uint(_7358 ? _7573 : (_7360 && _7573))) + uint(_7579 >> 32ull)) + uint(_7358 ? _7586 : (_7360 && _7586))) & 255u) << 16u)), 2097151u);
                                uint _7599 = min((_7596 << 3u), 2147483584u) >> 2u;
                                float2 _7606 = asfloat(uint2(0u, 0u));
                                uint _7609 = asuint(_7606.x);
                                uint _7619 = min((_272 + _7609), NULL_SLOT);
                                _32818 = _7347;
                                _32820 = _7346;
                                _32821 = _7348;
                                _32822 = _7518;
                                _32823 = asuint(asfloat(rt_primitive));
                            }
                            _7630 = _32818;
                            _7632 = 4294967295u;
                            _7633 = _32820;
                            _7634 = _32821;
                            _7635 = _32822;
                            _7636 = _32823;
                        }
                        uint _32806;
                        uint _32808;
                        uint _32810;
                        uint _32812;
                        uint _32814;
                        if (4294967295u == _7632)
                        {
                            uint _7641 = min((((_164 + 256u) >> 5u) << 2u), 2147483584u);
                            uint _7646 = asuint(asfloat(table_lists.Load<uint>((_7641 >> 2u) * 4 + 0)));
                            uint _7647 = min(_7646, NULL_SLOT);
                            uint _7656 = asuint(asfloat(view_shifts.Load<uint>((min((min(_7646, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                            uint _7661 = asuint(asfloat(table_lists.Load<uint>((_1042 >> 2u) * 4 + 0)));
                            uint _7662 = min(_7661, NULL_SLOT);
                            uint _7671 = asuint(asfloat(view_shifts.Load<uint>((min((min(_7661, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                            uint _7672 = _7635 * 116u;
                            uint _7673 = _7672 + 8u;
                            uint _7674 = _7673 + _7656;
                            uint _7683 = _7672 + _7656;
                            uint _7692 = 1808u + _7671;
                            uint _8302;
                            if (asuint(asfloat(heap_ByteAddressBuffer(_7662).Load<uint>((min(((_7692 < _7671) ? 1808u : _7692), 2147483584u) >> 2u) * 4 + 0))) == asuint(asfloat(heap_ByteAddressBuffer(_7647).Load<uint>((min(((_7674 < _7656) ? _7673 : _7674), 2147483584u) >> 2u) * 4 + 0))))
                            {
                                uint _7707 = asuint(asfloat(table_lists.Load<uint>((_7641 >> 2u) * 4 + 0)));
                                uint _7708 = min(_7707, NULL_SLOT);
                                uint _7717 = asuint(asfloat(view_shifts.Load<uint>((min((min(_7707, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                                uint _7718 = _7672 + 4u;
                                uint _7719 = _7718 + _7717;
                                uint _32817;
                                if (0u == (8u & asuint(asfloat(heap_ByteAddressBuffer(_7708).Load<uint>((min(((_7719 < _7717) ? _7718 : _7719), 2147483584u) >> 2u) * 4 + 0)))))
                                {
                                    uint _7734 = asuint(asfloat(table_lists.Load<uint>((_7641 >> 2u) * 4 + 0)));
                                    uint _7735 = min(_7734, NULL_SLOT);
                                    uint _7744 = asuint(asfloat(view_shifts.Load<uint>((min((min(_7734, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                                    uint _7745 = _7672 + 20u;
                                    uint _7746 = _7745 + _7744;
                                    uint _7754 = asuint(asfloat(heap_ByteAddressBuffer(_7735).Load<uint>((min(((_7746 < _7744) ? _7745 : _7746), 2147483584u) >> 2u) * 4 + 0)));
                                    bool _7755 = 0u == _7754;
                                    uint _7847;
                                    uint _7848;
                                    uint _7849;
                                    uint _7850;
                                    uint _7851;
                                    if (_7755)
                                    {
                                        uint _7760 = asuint(asfloat(table_lists.Load<uint>((_7641 >> 2u) * 4 + 0)));
                                        uint _7761 = min(_7760, NULL_SLOT);
                                        uint _7770 = asuint(asfloat(view_shifts.Load<uint>((min((min(_7760, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                                        uint _7771 = _7672 + 88u;
                                        uint _7773 = _7771 + _7770;
                                        uint _7781 = asuint(asfloat(heap_ByteAddressBuffer(_7761).Load<uint>((min(((_7773 < _7770) ? _7771 : _7773), 2147483584u) >> 2u) * 4 + 0)));
                                        uint _7785 = _7781 >> 9u;
                                        uint _7786 = _7781 >> 18u;
                                        float _7789 = float(510u & _7781);
                                        float _7796 = float(510u & _7785);
                                        float _7799 = exp2(float(int((_7781 >> 27u) - 24u)));
                                        float _7800 = asfloat((1u == (1u & _7781)) ? 3212836864u : 1065353216u);
                                        precise float _7801 = _7800 * _7789;
                                        float _7805 = ((_7800 == 0.0f) || (_7789 == 0.0f)) ? 0.0f : _7801;
                                        float _7808 = float(510u & _7786);
                                        float _7809 = asfloat((1u == (1u & _7785)) ? 3212836864u : 1065353216u);
                                        precise float _7810 = _7809 * _7796;
                                        float _7814 = ((_7809 == 0.0f) || (_7796 == 0.0f)) ? 0.0f : _7810;
                                        precise float _7816 = _7805 * _7799;
                                        bool _7818 = _7799 == 0.0f;
                                        float _7820 = ((_7805 == 0.0f) || _7818) ? 0.0f : _7816;
                                        precise float _7821 = _7814 * _7799;
                                        float _7824 = ((_7814 == 0.0f) || _7818) ? 0.0f : _7821;
                                        float _7826 = asfloat((1u == (1u & _7786)) ? 3212836864u : 1065353216u);
                                        precise float _7827 = _7826 * _7808;
                                        float _7831 = ((_7826 == 0.0f) || (_7808 == 0.0f)) ? 0.0f : _7827;
                                        precise float _7833 = _7820 * _7820;
                                        precise float _7836 = _7831 * _7799;
                                        float _7839 = ((_7831 == 0.0f) || _7818) ? 0.0f : _7836;
                                        float _7842 = mad(_7839, _7839, mad(_7824, _7824, (_7820 == 0.0f) ? 0.0f : _7833));
                                        _7847 = asuint(clamp(sqrt(_7842), 0.0f, 1.0f));
                                        _7848 = asuint(_7839);
                                        _7849 = asuint(_7824);
                                        _7850 = asuint(_7831);
                                        _7851 = asuint(_7842);
                                    }
                                    else
                                    {
                                        _7847 = 1065353216u;
                                        _7848 = _7633;
                                        _7849 = _7634;
                                        _7850 = _7754;
                                        _7851 = _7635;
                                    }
                                    uint _32816;
                                    if (_7755)
                                    {
                                        _32816 = _7847;
                                    }
                                    else
                                    {
                                        uint _7856 = asuint(asfloat(table_lists.Load<uint>((_7641 >> 2u) * 4 + 0)));
                                        uint _7857 = min(_7856, NULL_SLOT);
                                        uint _7866 = asuint(asfloat(view_shifts.Load<uint>((min((min(_7856, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                                        float _7867 = asfloat(_7849);
                                        precise float _7868 = 1.0f - _7867;
                                        float _7870 = asfloat(_7848);
                                        precise float _7871 = _7868 - _7870;
                                        uint _7872 = _7851 * 116u;
                                        uint _7873 = _7872 + 12u;
                                        uint _7874 = _7873 + _7866;
                                        uint _7883 = _7872 + 24u;
                                        uint _7884 = _7883 + _7866;
                                        uint _7892 = asuint(asfloat(heap_ByteAddressBuffer(_7857).Load<uint>((min(((_7884 < _7866) ? _7883 : _7884), 2147483584u) >> 2u) * 4 + 0)));
                                        uint _7893 = asuint(asfloat(heap_ByteAddressBuffer(_7857).Load<uint>((min(((_7874 < _7866) ? _7873 : _7874), 2147483584u) >> 2u) * 4 + 0))) << 5u;
                                        bool _7894 = int(0u) > int(_7892);
                                        uint _8048;
                                        uint _8049;
                                        uint _8050;
                                        uint _8051;
                                        if (_7894)
                                        {
                                            uint _7896 = min((_7893 >> 5u), TITLE_LIMIT);
                                            uint _7897 = min(_7896, NULL_SLOT);
                                            uint _7901 = min((min(_7896, 2097151u) << 2u), 2147483584u);
                                            uint _7908 = min(asuint(asfloat(view_shifts.Load<uint>((_7901 >> 2u) * 4 + 0))), 2147483584u) >> 2u;
                                            float2 _7915 = asfloat(uint2(heap_ByteAddressBuffer(NonUniformResourceIndex(_7897)).Load<uint>(_7908 * 4 + 0), heap_ByteAddressBuffer(NonUniformResourceIndex(_7897)).Load<uint>((_7908 + 1u) * 4 + 0)));
                                            uint _7923 = ((asuint(_7915.x) << 4u) & 2097136u) | 12u;
                                            uint _7925 = (_7636 << 2u) + _7923;
                                            uint _7930 = asuint(asfloat(view_shifts.Load<uint>((_7901 >> 2u) * 4 + 0)));
                                            uint _7931 = _7925 + _7930;
                                            uint _7939 = asuint(asfloat(heap_ByteAddressBuffer(NonUniformResourceIndex(_7897)).Load<uint>((min(((_7931 < _7930) ? _7925 : _7931), 2147483584u) >> 2u) * 4 + 0)));
                                            uint _7947 = asuint(asfloat(view_shifts.Load<uint>((_7901 >> 2u) * 4 + 0)));
                                            uint _7948 = 12u + (32752u & (_7939 >> 17u));
                                            uint _7949 = _7948 + _7947;
                                            uint _7953 = min(((_7949 < _7947) ? _7948 : _7949), 2147483584u) >> 2u;
                                            float2 _7960 = asfloat(uint2(heap_ByteAddressBuffer(NonUniformResourceIndex(_7897)).Load<uint>(_7953 * 4 + 0), heap_ByteAddressBuffer(NonUniformResourceIndex(_7897)).Load<uint>((_7953 + 1u) * 4 + 0)));
                                            uint _7974 = (_7923 + (asuint(_7915.y) << 2u)) + ((((asuint(_7960.x) << 2u) & 65536u) | (65535u & asuint(_7960.y))) << 1u);
                                            uint _7977 = _7974 + (254u & (_7939 << 1u));
                                            uint _7978 = 2147483644u & _7977;
                                            uint _7984 = asuint(asfloat(view_shifts.Load<uint>((_7901 >> 2u) * 4 + 0)));
                                            uint _7985 = _7978 + _7984;
                                            uint _7993 = asuint(asfloat(heap_ByteAddressBuffer(NonUniformResourceIndex(_7897)).Load<uint>((min(((_7985 < _7984) ? _7978 : _7985), 2147483584u) >> 2u) * 4 + 0)));
                                            uint _8000 = _7974 + (254u & (_7939 >> 6u));
                                            uint _8003 = 2147483644u & _8000;
                                            uint _8008 = asuint(asfloat(view_shifts.Load<uint>((_7901 >> 2u) * 4 + 0)));
                                            uint _8009 = _8003 + _8008;
                                            uint _8017 = asuint(asfloat(heap_ByteAddressBuffer(NonUniformResourceIndex(_7897)).Load<uint>((min(((_8009 < _8008) ? _8003 : _8009), 2147483584u) >> 2u) * 4 + 0)));
                                            uint _8024 = _7974 + (254u & (_7939 >> 13u));
                                            uint _8026 = 2147483644u & _8024;
                                            uint _8032 = asuint(asfloat(view_shifts.Load<uint>((_7901 >> 2u) * 4 + 0)));
                                            uint _8033 = _8026 + _8032;
                                            uint _8041 = asuint(asfloat(heap_ByteAddressBuffer(NonUniformResourceIndex(_7897)).Load<uint>((min(((_8033 < _8032) ? _8026 : _8033), 2147483584u) >> 2u) * 4 + 0)));
                                            uint _8045 = 1u & (_8024 >> 1u);
                                            _8048 = _8045;
                                            _8049 = (1u == (1u & (_7977 >> 1u))) ? (_7993 >> 16u) : (65535u & _7993);
                                            _8050 = (1u == _8045) ? (_8041 >> 16u) : (65535u & _8041);
                                            _8051 = (1u == (1u & (_8000 >> 1u))) ? (_8017 >> 16u) : (65535u & _8017);
                                        }
                                        else
                                        {
                                            _8048 = _7893;
                                            _8049 = _7892;
                                            _8050 = asuint(_7868);
                                            _8051 = _7636;
                                        }
                                        uint _8075;
                                        uint _8076;
                                        uint _8077;
                                        if (_7894)
                                        {
                                            _8075 = _8049;
                                            _8076 = _8050;
                                            _8077 = _8051;
                                        }
                                        else
                                        {
                                            uint _8055 = (2147483647u & _8049) + ((_8051 << 1u) + _8051);
                                            uint _8058 = min(min((_8048 >> 5u), TITLE_LIMIT), NULL_SLOT);
                                            _8075 = asuint(heap_Buffer_float4(NonUniformResourceIndex(_8058)).Load(min(_8055, 134217727u)).x);
                                            _8076 = asuint(heap_Buffer_float4(NonUniformResourceIndex(_8058)).Load(min((2u + _8055), 134217727u)).x);
                                            _8077 = asuint(heap_Buffer_float4(NonUniformResourceIndex(_8058)).Load(min((1u + _8055), 134217727u)).x);
                                        }
                                        uint _8082 = asuint(asfloat(table_lists.Load<uint>((_7641 >> 2u) * 4 + 0)));
                                        uint _8083 = min(_8082, NULL_SLOT);
                                        uint _8092 = asuint(asfloat(view_shifts.Load<uint>((min((min(_8082, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                                        uint _8094 = _7872 + 28u;
                                        uint _8095 = _8094 + _8092;
                                        uint _8099 = min(((_8095 < _8092) ? _8094 : _8095), 2147483584u) >> 2u;
                                        float2 _8106 = asfloat(uint2(heap_ByteAddressBuffer(_8083).Load<uint>(_8099 * 4 + 0), heap_ByteAddressBuffer(_8083).Load<uint>((_8099 + 1u) * 4 + 0)));
                                        uint _8108 = asuint(_8106.x);
                                        uint _8110 = asuint(_8106.y);
                                        uint _8116 = min(min(((_7850 << 5u) >> 5u), TITLE_LIMIT), NULL_SLOT);
                                        uint _8122 = asuint(heap_Buffer_float4(NonUniformResourceIndex(_8116)).Load(min((1u + ((_8075 + _8108) * _8110)), 134217727u)).x);
                                        uint _8125 = _8122 >> 9u;
                                        uint _8126 = _8122 >> 18u;
                                        float _8136 = float(510u & _8122);
                                        float _8138 = exp2(float(int((_8122 >> 27u) - 24u)));
                                        float _8140 = float(510u & _8125);
                                        float _8141 = float(510u & _8126);
                                        precise float _8143 = _8138 * _7871;
                                        float _8147 = ((_8138 == 0.0f) || (_7871 == 0.0f)) ? 0.0f : _8143;
                                        precise float _8150 = _8147 * _8136;
                                        bool _8151 = _8147 == 0.0f;
                                        float _8154 = (_8151 || (_8136 == 0.0f)) ? 0.0f : _8150;
                                        precise float _8155 = _8147 * _8140;
                                        float _8158 = (_8151 || (_8140 == 0.0f)) ? 0.0f : _8155;
                                        precise float _8160 = _8147 * _8141;
                                        float _8163 = (_8151 || (_8141 == 0.0f)) ? 0.0f : _8160;
                                        float _8164 = asfloat((1u == (1u & _8122)) ? 3212836864u : 1065353216u);
                                        precise float _8165 = _8154 * _8164;
                                        float _8170 = asfloat((1u == (1u & _8125)) ? 3212836864u : 1065353216u);
                                        precise float _8171 = _8158 * _8170;
                                        float _8176 = asfloat((1u == (1u & _8126)) ? 3212836864u : 1065353216u);
                                        precise float _8177 = _8163 * _8176;
                                        uint _8186 = asuint(heap_Buffer_float4(NonUniformResourceIndex(_8116)).Load(min((1u + ((_8077 + _8108) * _8110)), 134217727u)).x);
                                        uint _8189 = _8186 >> 18u;
                                        uint _8190 = _8186 >> 9u;
                                        float _8202 = exp2(float(int((_8186 >> 27u) - 24u)));
                                        float _8204 = float(510u & _8186);
                                        float _8205 = float(510u & _8190);
                                        float _8206 = float(510u & _8189);
                                        precise float _8208 = _8202 * _7867;
                                        float _8212 = ((_8202 == 0.0f) || (_7867 == 0.0f)) ? 0.0f : _8208;
                                        precise float _8215 = _8212 * _8204;
                                        bool _8216 = _8212 == 0.0f;
                                        precise float _8220 = _8212 * _8205;
                                        precise float _8225 = _8212 * _8206;
                                        uint _8238 = asuint(heap_Buffer_float4(NonUniformResourceIndex(_8116)).Load(min((1u + ((_8076 + _8108) * _8110)), 134217727u)).x);
                                        uint _8241 = _8238 >> 9u;
                                        uint _8242 = _8238 >> 18u;
                                        float _8245 = float(510u & _8238);
                                        float _8251 = float(510u & _8241);
                                        float _8254 = exp2(float(int((_8238 >> 27u) - 24u)));
                                        precise float _8258 = _8254 * _7870;
                                        float _8262 = ((_8254 == 0.0f) || (_7870 == 0.0f)) ? 0.0f : _8258;
                                        float _8263 = float(510u & _8242);
                                        precise float _8264 = _8262 * _8245;
                                        bool _8265 = _8262 == 0.0f;
                                        precise float _8269 = _8262 * _8251;
                                        precise float _8273 = _8262 * _8263;
                                        float _8278 = mad((_8265 || (_8245 == 0.0f)) ? 0.0f : _8264, asfloat((1u == (1u & _8238)) ? 3212836864u : 1065353216u), mad((_8216 || (_8204 == 0.0f)) ? 0.0f : _8215, asfloat((1u == (1u & _8186)) ? 3212836864u : 1065353216u), ((_8154 == 0.0f) || (_8164 == 0.0f)) ? 0.0f : _8165));
                                        float _8281 = mad((_8265 || (_8251 == 0.0f)) ? 0.0f : _8269, asfloat((1u == (1u & _8241)) ? 3212836864u : 1065353216u), mad((_8216 || (_8205 == 0.0f)) ? 0.0f : _8220, asfloat((1u == (1u & _8190)) ? 3212836864u : 1065353216u), ((_8158 == 0.0f) || (_8170 == 0.0f)) ? 0.0f : _8171));
                                        precise float _8282 = 20.0f * _8278;
                                        float _8285 = (_8278 == 0.0f) ? 0.0f : _8282;
                                        float _8287 = mad((_8265 || (_8263 == 0.0f)) ? 0.0f : _8273, asfloat((1u == (1u & _8242)) ? 3212836864u : 1065353216u), mad((_8216 || (_8206 == 0.0f)) ? 0.0f : _8225, asfloat((1u == (1u & _8189)) ? 3212836864u : 1065353216u), ((_8163 == 0.0f) || (_8176 == 0.0f)) ? 0.0f : _8177));
                                        precise float _8288 = 20.0f * _8281;
                                        float _8290 = (_8281 == 0.0f) ? 0.0f : _8288;
                                        precise float _8291 = _8285 * _8285;
                                        precise float _8294 = 20.0f * _8287;
                                        float _8296 = (_8287 == 0.0f) ? 0.0f : _8294;
                                        _32816 = asuint(clamp(sqrt(mad(_8296, _8296, mad(_8290, _8290, (_8285 == 0.0f) ? 0.0f : _8291))), 0.0f, 1.0f));
                                    }
                                    _32817 = _32816;
                                }
                                else
                                {
                                    _32817 = 1065353216u;
                                }
                                _8302 = _32817;
                            }
                            else
                            {
                                _8302 = 0u;
                            }
                            bool _8304 = 3u == (23u & asuint(asfloat(heap_ByteAddressBuffer(_7647).Load<uint>((min(((_7683 < _7656) ? _7672 : _7683), 2147483584u) >> 2u) * 4 + 0))));
                            _32806 = _7630;
                            _32808 = 0u;
                            _32810 = _8304 ? 0u : _8302;
                            _32812 = uint(_8304);
                            _32814 = _7352;
                        }
                        else
                        {
                            _32806 = _7630;
                            _32808 = 1065353216u;
                            _32810 = 0u;
                            _32812 = 0u;
                            _32814 = _7352;
                        }
                        _32807 = _32806;
                        _32809 = _32808;
                        _32811 = _32810;
                        _32813 = _32812;
                        _32815 = _32814;
                        _33063 = true;
                    }
                    else
                    {
                        _32807 = _189;
                        _32809 = _189;
                        _32811 = _189;
                        _32813 = _189;
                        _32815 = _189;
                        _33063 = false;
                    }
                    _8310 = _32807;
                    _8311 = _32809;
                    _8312 = _32811;
                    _8313 = _32813;
                    _8314 = _32815;
                    _33052 = _33051;
                    _32385 = _33063;
                }
                else
                {
                    _8310 = 0u;
                    _8311 = 0u;
                    _8312 = 0u;
                    _8313 = 0u;
                    _8314 = _3352;
                    _33052 = false;
                    _32385 = true;
                }
                bool _33061;
                if (_32385)
                {
                    float _8315 = asfloat(_3390);
                    precise float _8316 = 0.15915493667125701904296875f * _8315;
                    bool _8317 = 0u != _8313;
                    precise float _8319 = (-0.0f) - trunc(_8316);
                    float _8320 = mad(_8315, 0.15915493667125701904296875f, _8319);
                    uint4 _8321 = WaveActiveBallot(_8317);
                    precise float _8328 = _8320 - round(_8320);
                    float _8330 = (_8320 == 0.0f) ? _8320 : _8328;
                    precise float _8331 = _8330 * 6.283185482025146484375f;
                    float _8333 = abs(_8330);
                    precise float _8339 = 1.0f / ((_8333 == 0.25f) ? 0.0f : cos(_8331));
                    precise float _8340 = ((_8333 == 0.5f) ? 0.0f : sin(_8331)) * _8339;
                    float _8341 = asfloat(_8310);
                    precise float _8342 = _8340 * _8341;
                    float _8346 = ((_8340 == 0.0f) || (_8341 == 0.0f)) ? 0.0f : _8342;
                    uint _8347 = asuint(_8346);
                    uint _8383;
                    if (asfloat(_8312) <= ((((1028443341u | _8347) & 2147483647u) == 0u) ? asfloat(1028443341u & _8347) : max(0.0500000007450580596923828125f, _8346)))
                    {
                        uint _8363 = asuint(asfloat(table_lists.Load<uint>((_169 >> 2u) * 4 + 0)));
                        bool _8365 = (_8363 >> 31u) != 0u;
                        uint _8369 = min((_8365 ? HEAP_VIEW_SLOT : _8363), NULL_SLOT);
                        _8383 = (asuint(asfloat(uint2(_189, heap_ByteAddressBuffer(_8369).Load<uint>(((min(((_8365 ? (_8363 << 4u) : 0u) + 208u), 2147483584u) >> 2u) + 1u) * 4 + 0))).y) != 0u) ? 4294967295u : 0u;
                    }
                    else
                    {
                        _8383 = 4294967295u;
                    }
                    float4 _8392 = heap_Texture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((_1030 >> 2u) * 4 + 0))), NULL_SLOT)).Load(int3(uint2(_413, _414), 0u));
                    uint _8401 = asuint(asfloat(table_lists.Load<uint>((_139 >> 2u) * 4 + 0)));
                    uint _8409 = asuint(asfloat(view_shifts.Load<uint>((min((min(_8401, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                    uint _8410 = 28u + _8409;
                    uint _8413 = min(_8401, NULL_SLOT);
                    uint _8416 = min(((_8410 < _8409) ? 28u : _8410), 2147483584u) >> 2u;
                    float3 _8426 = asfloat(uint3(heap_ByteAddressBuffer(_8413).Load<uint>(_8416 * 4 + 0), heap_ByteAddressBuffer(_8413).Load<uint>((_8416 + 1u) * 4 + 0), heap_ByteAddressBuffer(_8413).Load<uint>((_8416 + 2u) * 4 + 0)));
                    float _8427 = _8426.x;
                    float _8428 = _8426.y;
                    float _8429 = _8426.z;
                    uint _8430 = 16u + _8409;
                    uint _8434 = min(((_8430 < _8409) ? 16u : _8430), 2147483584u) >> 2u;
                    float3 _8444 = asfloat(uint3(heap_ByteAddressBuffer(_8413).Load<uint>(_8434 * 4 + 0), heap_ByteAddressBuffer(_8413).Load<uint>((_8434 + 1u) * 4 + 0), heap_ByteAddressBuffer(_8413).Load<uint>((_8434 + 2u) * 4 + 0)));
                    float _8445 = _8444.x;
                    uint _8446 = asuint(_8445);
                    float _8447 = _8444.y;
                    float _8448 = _8444.z;
                    uint _8449 = asuint(_8448);
                    uint _8450 = 40u + _8409;
                    uint _8454 = min(((_8450 < _8409) ? 40u : _8450), 2147483584u) >> 2u;
                    float3 _8464 = asfloat(uint3(heap_ByteAddressBuffer(_8413).Load<uint>(_8454 * 4 + 0), heap_ByteAddressBuffer(_8413).Load<uint>((_8454 + 1u) * 4 + 0), heap_ByteAddressBuffer(_8413).Load<uint>((_8454 + 2u) * 4 + 0)));
                    float _8465 = _8464.x;
                    float _8466 = _8464.y;
                    float _8467 = _8464.z;
                    precise float _8480 = 255.0f * _8392.y;
                    precise float _8483 = 255.0f * _8392.z;
                    precise float _8486 = 255.0f * _8392.w;
                    bool _8495 = 3u == (7u & asuint(heap_Texture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((_291 >> 2u) * 4 + 0))), NULL_SLOT)).Load(int3(uint2(_413, _414), 0u)).y));
                    uint _8497 = (uint((_8392.z == 0.0f) ? 0.0f : _8483) << 8u) | uint((_8392.y == 0.0f) ? 0.0f : _8480);
                    float _8505 = mad(0.0004884005174972116947174072265625f, float(4095u & _8497), -1.0f);
                    float _8506 = mad(0.0004884005174972116947174072265625f, float((((uint((_8392.w == 0.0f) ? 0.0f : _8486) << 16u) | _8497) >> 12u) & 4095u), -1.0f);
                    precise float _8508 = 1.0f - abs(_8505);
                    precise float _8511 = _8508 - abs(_8506);
                    precise float _8512 = (-0.0f) - _8511;
                    float _8518 = clamp(((asuint(_8512) & 2147483647u) == 0u) ? _8512 : max(_8512, _8512), 0.0f, 1.0f);
                    precise float _8519 = (-0.0f) - _8518;
                    precise float _8522 = ((0.0f <= _8506) ? _8519 : _8518) + _8506;
                    bool _8526 = 4294967295u == _8383;
                    precise float _8527 = ((0.0f <= _8505) ? _8519 : _8518) + _8505;
                    precise float _8528 = _8522 * _8522;
                    bool _8529 = _8522 == 0.0f;
                    float _8531 = mad(_1159, _8427, mad(_1158, _8428, _8429));
                    uint _8535 = (WaveGetLaneIndex() & 3u) << 1u;
                    uint _8538 = WaveGetLaneIndex() & 4294967292u;
                    uint _8539 = _8538 | ((27u >> _8535) & 3u);
                    uint _8540 = WaveReadLaneAt(_8311, _8539);
                    float _8543 = rsqrt(mad(_8511, _8511, mad(_8527, _8527, _8529 ? 0.0f : _8528)));
                    uint _8547 = _8538 | ((177u >> _8535) & 3u);
                    uint _8548 = WaveReadLaneAt(_617, _8547);
                    precise float _8549 = _8522 * _8543;
                    bool _8550 = _8543 == 0.0f;
                    float _8552 = (_8529 || _8550) ? 0.0f : _8549;
                    precise float _8553 = _8527 * _8543;
                    precise float _8557 = _8531 * _8552;
                    precise float _8562 = _8543 * _8511;
                    uint _8566 = WaveReadLaneAt(_617, _8539);
                    uint _8570 = _8538 | ((78u >> _8535) & 3u);
                    uint _8571 = WaveReadLaneAt(_617, _8570);
                    precise float _8573 = 1.0f / _647;
                    uint _8574 = WaveReadLaneAt(_8311, _8547);
                    uint _8576 = _8526 ? 0u : 1065353216u;
                    bool _8577 = 0.0f <= _8341;
                    uint _8578 = WaveReadLaneAt(_8311, _8570);
                    precise float _8580 = 1.0f - abs(mad(mad(_1159, _8465, mad(_1158, _8466, _8467)), (_8550 || (_8511 == 0.0f)) ? 0.0f : _8562, mad(mad(_1159, _8445, mad(_1158, _8447, _8448)), ((_8527 == 0.0f) || _8550) ? 0.0f : _8553, ((_8531 == 0.0f) || (_8552 == 0.0f)) ? 0.0f : _8557)));
                    uint _8581 = WaveReadLaneAt(_8576, _8539);
                    uint _8582 = WaveReadLaneAt(_8576, _8570);
                    precise float _8583 = _8580 * _8580;
                    float _8585 = (_8580 == 0.0f) ? 0.0f : _8583;
                    uint _8586 = WaveReadLaneAt(_8576, _8547);
                    uint _8590 = asuint(mad(_8585, 0.01500000059604644775390625f, 0.0199999995529651641845703125f));
                    precise float _8594 = _8346 * _8573;
                    uint _8599 = _8495 ? 1024416809u : _8590;
                    uint _8601 = _8495 ? 1092616192u : asuint(mad(5.0f, _8585, 1.0f));
                    uint4 _8603 = WaveActiveBallot(_8577);
                    uint _8605 = countbits(_8603.x);
                    uint _8622;
                    if (_8605 != 0u)
                    {
                        precise float _8609 = 1.0f / (((_8346 == 0.0f) || (_8573 == 0.0f)) ? 0.0f : _8594);
                        precise float _8611 = 1.0f / float(_8605 & 255u);
                        float _8614 = WaveActiveSum(asfloat(_8577 ? asuint(_8609) : 0u));
                        precise float _8615 = _8614 * _8611;
                        precise float _8620 = 1.0f / (((_8614 == 0.0f) || (_8611 == 0.0f)) ? 0.0f : _8615);
                        _8622 = asuint(_8620);
                    }
                    else
                    {
                        _8622 = 0u;
                    }
                    uint _8624 = (_634 || _8317) ? 1065353216u : 1073741824u;
                    uint _9285;
                    uint _9286;
                    uint _9287;
                    uint _9288;
                    uint _9289;
                    uint _9290;
                    if (_8526)
                    {
                        _9285 = _8446;
                        _9286 = _8449;
                        _9287 = _8590;
                        _9288 = _8314;
                        _9289 = 0u;
                        _9290 = _8311;
                    }
                    else
                    {
                        uint _8642 = asuint(asfloat(table_lists.Load<uint>((_139 >> 2u) * 4 + 0)));
                        uint _8643 = min(_8642, NULL_SLOT);
                        uint _8652 = asuint(asfloat(view_shifts.Load<uint>((min((min(_8642, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                        uint _8653 = 68u + _8652;
                        float _8660 = asfloat(heap_ByteAddressBuffer(_8643).Load<uint>((min(((_8653 < _8652) ? 68u : _8653), 2147483584u) >> 2u) * 4 + 0));
                        uint _8661 = 72u + _8652;
                        float _8668 = asfloat(heap_ByteAddressBuffer(_8643).Load<uint>((min(((_8661 < _8652) ? 72u : _8661), 2147483584u) >> 2u) * 4 + 0));
                        uint _8669 = 76u + _8652;
                        float _8676 = asfloat(heap_ByteAddressBuffer(_8643).Load<uint>((min(((_8669 < _8652) ? 76u : _8669), 2147483584u) >> 2u) * 4 + 0));
                        uint _8677 = 80u + _8652;
                        float _8684 = asfloat(heap_ByteAddressBuffer(_8643).Load<uint>((min(((_8677 < _8652) ? 80u : _8677), 2147483584u) >> 2u) * 4 + 0));
                        uint _8692 = asuint(asfloat(table_lists.Load<uint>((min(((_105 >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                        uint _8693 = min(_8692, NULL_SLOT);
                        uint _8702 = asuint(asfloat(view_shifts.Load<uint>((min((min(_8692, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                        float4 _8715 = heap_Texture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((min((((_105 + 256u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0))), NULL_SLOT)).Load(int3(uint2(_413, _414), 0u));
                        uint _8719 = 272u + _8702;
                        uint _8727 = 276u + _8702;
                        uint _8735 = 280u + _8702;
                        precise float _8743 = _8715.y + _603;
                        precise float _8744 = _8715.x + _618;
                        precise float _8745 = 1.0f / _8668;
                        precise float _8746 = _8684 * _8743;
                        bool _8747 = _8684 == 0.0f;
                        float _8750 = (_8747 || (_8743 == 0.0f)) ? 0.0f : _8746;
                        precise float _8751 = _8676 * _8744;
                        bool _8752 = _8676 == 0.0f;
                        float _8755 = (_8752 || (_8744 == 0.0f)) ? 0.0f : _8751;
                        precise float _8756 = 1.0f / _8660;
                        float _8757 = mad(_8668, _8750, -0.5f);
                        float _8758 = mad(_8660, _8755, -0.5f);
                        float _8760 = mad(_8755, 2.0f, -1.0f);
                        float _8764 = frac(_8758);
                        float _8766 = (_8764 >= 1.0f) ? 0.999999940395355224609375f : _8764;
                        float _8767 = frac(_8757);
                        float _8769 = (_8767 >= 1.0f) ? 0.999999940395355224609375f : _8767;
                        bool _8771 = abs(mad(_8750, 2.0f, -1.0f)) < 1.0f;
                        precise float _8772 = 1.0f + floor(_8757);
                        precise float _8773 = 1.0f + floor(_8758);
                        precise float _8774 = 1.0f - _8766;
                        precise float _8775 = 1.0f - _8769;
                        precise float _8776 = _8769 * _8766;
                        bool _8777 = _8769 == 0.0f;
                        bool _8778 = _8766 == 0.0f;
                        float _8780 = (_8777 || _8778) ? 0.0f : _8776;
                        precise float _8781 = _8772 * _8745;
                        bool _8782 = _8772 == 0.0f;
                        bool _8783 = _8745 == 0.0f;
                        precise float _8786 = _8773 * _8756;
                        bool _8787 = _8773 == 0.0f;
                        precise float _8791 = _8774 * _8769;
                        bool _8792 = _8774 == 0.0f;
                        float _8794 = (_8792 || _8777) ? 0.0f : _8791;
                        precise float _8795 = _8775 * _8774;
                        bool _8796 = _8775 == 0.0f;
                        float _8798 = (_8796 || _8792) ? 0.0f : _8795;
                        precise float _8799 = _8775 * _8766;
                        float _8801 = (_8796 || _8778) ? 0.0f : _8799;
                        bool _8803 = abs(_8760) < 1.0f;
                        float4 _8807 = heap_Texture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((min((((_105 + 160u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0))), NULL_SLOT)).GatherRed(_61, float2((_8787 || (_8756 == 0.0f)) ? 0.0f : _8786, (_8782 || _8783) ? 0.0f : _8781));
                        uint _8809 = asuint(_8807.x);
                        uint _8811 = asuint(_8807.y);
                        uint _8813 = asuint(_8807.z);
                        uint _8815 = asuint(_8807.w);
                        float _8817 = float(_8809 & 255u);
                        float _8819 = float(_8811 & 255u);
                        float _8821 = float(_8815 & 255u);
                        float _8823 = float(_8813 & 255u);
                        uint _8825 = (_8815 >> 8u) & 15u;
                        uint _8827 = (_8809 >> 8u) & 15u;
                        uint _8829 = (_8813 >> 8u) & 15u;
                        precise float _8830 = 0.0039215688593685626983642578125f * _8821;
                        float _8833 = (_8821 == 0.0f) ? 0.0f : _8830;
                        uint _8835 = (_8811 >> 8u) & 15u;
                        precise float _8836 = 0.0039215688593685626983642578125f * _8823;
                        float _8838 = (_8823 == 0.0f) ? 0.0f : _8836;
                        precise float _8839 = 0.0039215688593685626983642578125f * _8817;
                        float _8841 = (_8817 == 0.0f) ? 0.0f : _8839;
                        precise float _8842 = 0.0039215688593685626983642578125f * _8819;
                        float _8844 = (_8819 == 0.0f) ? 0.0f : _8842;
                        precise float _8845 = _8833 * _8833;
                        float _8847 = (_8833 == 0.0f) ? 0.0f : _8845;
                        uint _8848 = asuint(_8847);
                        precise float _8851 = _8838 * _8838;
                        float _8853 = (_8838 == 0.0f) ? 0.0f : _8851;
                        precise float _8854 = _8841 * _8841;
                        float _8858 = float(_8829 & 255u);
                        float _8860 = float(_8827 & 255u);
                        uint _8861 = asuint(_8860);
                        precise float _8864 = _8844 * _8844;
                        uint _32795;
                        uint _32797;
                        uint _32799;
                        uint _32801;
                        uint _32803;
                        uint _32805;
                        if (_8771 ? (!_8803) : true)
                        {
                            _32795 = _8446;
                            _32797 = _8449;
                            _32799 = _8848;
                            _32801 = _8861;
                            _32803 = 1065353216u;
                            _32805 = _8311;
                        }
                        else
                        {
                            precise float _8881 = _8676 * _8773;
                            precise float _8884 = _8684 * _8772;
                            precise float _8887 = _618 + _618;
                            uint _8900 = asuint(asfloat(table_lists.Load<uint>((_139 >> 2u) * 4 + 0)));
                            uint _8901 = min(_8900, NULL_SLOT);
                            uint _8910 = asuint(asfloat(view_shifts.Load<uint>((min((min(_8900, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                            uint _8911 = 4u + _8910;
                            float _8918 = asfloat(heap_ByteAddressBuffer(_8901).Load<uint>((min(((_8911 < _8910) ? 4u : _8911), 2147483584u) >> 2u) * 4 + 0));
                            float _8920 = mad(_8887, _8676, -1.0f);
                            float4 _8923 = heap_Texture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((min((((_105 + 224u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0))), NULL_SLOT)).GatherRed(_61, float2((_8752 || _8787) ? 0.0f : _8881, (_8747 || _8782) ? 0.0f : _8884));
                            uint _8932 = asuint(asfloat(table_lists.Load<uint>((_169 >> 2u) * 4 + 0)));
                            bool _8934 = (_8932 >> 31u) != 0u;
                            uint _8937 = _8934 ? (_8932 << 4u) : 0u;
                            uint _8938 = min((_8934 ? HEAP_VIEW_SLOT : _8932), NULL_SLOT);
                            uint _8941 = min(_8937, 2147483584u) >> 2u;
                            float3 _8951 = asfloat(uint3(heap_ByteAddressBuffer(_8938).Load<uint>(_8941 * 4 + 0), heap_ByteAddressBuffer(_8938).Load<uint>((_8941 + 1u) * 4 + 0), heap_ByteAddressBuffer(_8938).Load<uint>((_8941 + 2u) * 4 + 0)));
                            uint _8957 = min((_8937 + 16u), 2147483584u) >> 2u;
                            float3 _8967 = asfloat(uint3(heap_ByteAddressBuffer(_8938).Load<uint>(_8957 * 4 + 0), heap_ByteAddressBuffer(_8938).Load<uint>((_8957 + 1u) * 4 + 0), heap_ByteAddressBuffer(_8938).Load<uint>((_8957 + 2u) * 4 + 0)));
                            uint _8973 = min((_8937 + 32u), 2147483584u) >> 2u;
                            float3 _8983 = asfloat(uint3(heap_ByteAddressBuffer(_8938).Load<uint>(_8973 * 4 + 0), heap_ByteAddressBuffer(_8938).Load<uint>((_8973 + 1u) * 4 + 0), heap_ByteAddressBuffer(_8938).Load<uint>((_8973 + 2u) * 4 + 0)));
                            uint _8989 = min((_8937 + 48u), 2147483584u) >> 2u;
                            float3 _8999 = asfloat(uint3(heap_ByteAddressBuffer(_8938).Load<uint>(_8989 * 4 + 0), heap_ByteAddressBuffer(_8938).Load<uint>((_8989 + 1u) * 4 + 0), heap_ByteAddressBuffer(_8938).Load<uint>((_8989 + 2u) * 4 + 0)));
                            float _9000 = _8999.x;
                            float _9001 = _8999.y;
                            float _9002 = _8999.z;
                            precise float _9003 = _603 + _603;
                            precise float _9004 = 1.0f - mad(_8684, _8743, _8750);
                            precise float _9005 = _8918 * _623;
                            float _9008 = ((_8918 == 0.0f) || _645) ? 0.0f : _9005;
                            precise float _9010 = (-0.0f) - _9003;
                            float _9011 = mad(_9010, _8684, 1.0f);
                            precise float _9015 = _9008 * _8745;
                            float _9018 = ((_9008 == 0.0f) || _8783) ? 0.0f : _9015;
                            precise float _9023 = ((((1065353216u | _8601) & 2147483647u) == 0u) ? asfloat(1065353216u & _8601) : max(1.0f, asfloat(_8601))) * asfloat(_634 ? 1077936128u : 1099956224u);
                            float _9024 = mad(_8920, _8445, mad(_9011, _8447, _8448));
                            float _9025 = mad(_8920, _8427, mad(_9011, _8428, _8429));
                            float _9026 = mad(_8920, _8465, mad(_9011, _8466, _8467));
                            precise float _9027 = _9023 * _9018;
                            float _9031 = ((_9023 == 0.0f) || (_9018 == 0.0f)) ? 0.0f : _9027;
                            float _9036 = mad(_8967.x, _8760, mad(_8967.y, _9004, _8967.z));
                            float _9037 = mad(_8951.x, _8760, mad(_8951.y, _9004, _8951.z));
                            float _9038 = mad(_8983.x, _8760, mad(_8983.y, _9004, _8983.z));
                            float _9040 = abs(_8923.z);
                            precise float _9041 = _9036 * _9040;
                            bool _9042 = _9036 == 0.0f;
                            bool _9043 = _9040 == 0.0f;
                            float _9046 = abs(_8923.w);
                            precise float _9047 = _9036 * _9046;
                            bool _9048 = _9046 == 0.0f;
                            float _9051 = abs(_8923.x);
                            precise float _9052 = _9036 * _9051;
                            bool _9053 = _9051 == 0.0f;
                            float _9056 = abs(_8923.y);
                            precise float _9057 = _9036 * _9056;
                            bool _9058 = _9056 == 0.0f;
                            precise float _9061 = _9037 * _9040;
                            bool _9062 = _9037 == 0.0f;
                            precise float _9065 = (-0.0f) - ((_9042 || _9043) ? 0.0f : _9041);
                            precise float _9067 = _9037 * _9046;
                            precise float _9070 = _9037 * _9051;
                            precise float _9073 = _9037 * _9056;
                            precise float _9076 = (-0.0f) - ((_9042 || _9048) ? 0.0f : _9047);
                            precise float _9078 = (-0.0f) - ((_9042 || _9053) ? 0.0f : _9052);
                            precise float _9080 = (-0.0f) - ((_9042 || _9058) ? 0.0f : _9057);
                            precise float _9082 = _9038 * _9040;
                            bool _9083 = _9038 == 0.0f;
                            precise float _9086 = _9001 + mad(_9025, _1218, _9065);
                            precise float _9087 = (-0.0f) - ((_9062 || _9043) ? 0.0f : _9061);
                            precise float _9089 = _9038 * _9046;
                            precise float _9092 = _9038 * _9051;
                            precise float _9095 = (-0.0f) - ((_9062 || _9058) ? 0.0f : _9073);
                            precise float _9097 = _9001 + mad(_9025, _1218, _9080);
                            precise float _9098 = _9038 * _9056;
                            precise float _9101 = (-0.0f) - ((_9062 || _9048) ? 0.0f : _9067);
                            precise float _9103 = (-0.0f) - ((_9062 || _9053) ? 0.0f : _9070);
                            precise float _9105 = _9000 + mad(_9024, _1218, _9087);
                            precise float _9106 = _9001 + mad(_9025, _1218, _9078);
                            precise float _9107 = (-0.0f) - asfloat(heap_ByteAddressBuffer(_8693).Load<uint>((min(((_8727 < _8702) ? 276u : _8727), 2147483584u) >> 2u) * 4 + 0));
                            precise float _9108 = _9107 * _9086;
                            bool _9109 = _9107 == 0.0f;
                            bool _9110 = _9086 == 0.0f;
                            precise float _9113 = _9086 * _9086;
                            precise float _9115 = (-0.0f) - ((_9083 || _9043) ? 0.0f : _9082);
                            precise float _9117 = _9001 + mad(_9025, _1218, _9076);
                            precise float _9118 = (-0.0f) - ((_9083 || _9048) ? 0.0f : _9089);
                            precise float _9120 = (-0.0f) - ((_9083 || _9053) ? 0.0f : _9092);
                            precise float _9122 = (-0.0f) - ((_9083 || _9058) ? 0.0f : _9098);
                            precise float _9124 = _9107 * _9097;
                            bool _9125 = _9097 == 0.0f;
                            precise float _9128 = _9000 + mad(_9024, _1218, _9095);
                            precise float _9129 = _9097 * _9097;
                            precise float _9131 = _9002 + mad(_9026, _1218, _9115);
                            precise float _9132 = (-0.0f) - asfloat(heap_ByteAddressBuffer(_8693).Load<uint>((min(((_8719 < _8702) ? 272u : _8719), 2147483584u) >> 2u) * 4 + 0));
                            precise float _9135 = _9000 + mad(_9024, _1218, _9103);
                            precise float _9136 = _9107 * _9117;
                            bool _9137 = _9117 == 0.0f;
                            precise float _9140 = _9000 + mad(_9024, _1218, _9101);
                            precise float _9141 = _9117 * _9117;
                            precise float _9143 = _9002 + mad(_9026, _1218, _9120);
                            precise float _9144 = _9107 * _9106;
                            bool _9145 = _9106 == 0.0f;
                            precise float _9148 = _9106 * _9106;
                            precise float _9150 = _9002 + mad(_9026, _1218, _9122);
                            precise float _9153 = _9002 + mad(_9026, _1218, _9118);
                            uint _9154 = asuint(_9153);
                            precise float _9157 = (-0.0f) - asfloat(heap_ByteAddressBuffer(_8693).Load<uint>((min(((_8735 < _8702) ? 280u : _8735), 2147483584u) >> 2u) * 4 + 0));
                            float _9158 = mad(_9157, _9131, mad(_9132, _9105, (_9109 || _9110) ? 0.0f : _9108));
                            float _9162 = mad(_9157, _9150, mad(_9132, _9128, (_9109 || _9125) ? 0.0f : _9124));
                            precise float _9164 = (-0.0f) - _9158;
                            float _9165 = mad(_9164, _9158, mad(_9131, _9131, mad(_9105, _9105, _9110 ? 0.0f : _9113)));
                            uint _9166 = asuint(_9165);
                            float _9167 = mad(_9157, _9153, mad(_9132, _9140, (_9109 || _9137) ? 0.0f : _9136));
                            float _9169 = mad(_9157, _9143, mad(_9132, _9135, (_9109 || _9145) ? 0.0f : _9144));
                            precise float _9171 = (-0.0f) - _9162;
                            precise float _9174 = (-0.0f) - _9167;
                            precise float _9176 = (-0.0f) - _9169;
                            float _9197 = asfloat((_8771 && (_8803 && ((0u != _8829) && (sqrt(_9165) < _9031)))) ? 1065353216u : 0u);
                            precise float _9198 = _8801 * _9197;
                            float _9202 = ((_8801 == 0.0f) || (_9197 == 0.0f)) ? 0.0f : _9198;
                            float _9207 = asfloat((_8771 && (_8803 && ((0u != _8835) && (sqrt(mad(_9171, _9162, mad(_9150, _9150, mad(_9128, _9128, _9125 ? 0.0f : _9129)))) < _9031)))) ? 1065353216u : 0u);
                            precise float _9208 = _8780 * _9207;
                            float _9212 = ((_8780 == 0.0f) || (_9207 == 0.0f)) ? 0.0f : _9208;
                            float _9213 = asfloat((_8771 && (_8803 && ((0u != _8825) && (sqrt(mad(_9174, _9167, mad(_9153, _9153, mad(_9140, _9140, _9137 ? 0.0f : _9141)))) < _9031)))) ? 1065353216u : 0u);
                            precise float _9215 = _8798 * _9213;
                            float _9219 = ((_8798 == 0.0f) || (_9213 == 0.0f)) ? 0.0f : _9215;
                            float _9220 = asfloat((_8771 && (_8803 && ((0u != _8827) && (sqrt(mad(_9176, _9169, mad(_9143, _9143, mad(_9135, _9135, _9145 ? 0.0f : _9148)))) < _9031)))) ? 1065353216u : 0u);
                            precise float _9222 = _8794 * _9220;
                            float _9226 = ((_8794 == 0.0f) || (_9220 == 0.0f)) ? 0.0f : _9222;
                            precise float _9227 = mad(_8798, _9213, _9202) + mad(_8794, _9220, _9212);
                            uint _32794;
                            uint _32796;
                            uint _32798;
                            uint _32800;
                            uint _32802;
                            uint _32804;
                            if (9.9999997473787516355514526367188e-05f < _9227)
                            {
                                precise float _9230 = 1.0f / _9227;
                                precise float _9231 = _9230 * _9202;
                                bool _9232 = _9230 == 0.0f;
                                float _9235 = (_9232 || (_9202 == 0.0f)) ? 0.0f : _9231;
                                precise float _9236 = _9230 * _9219;
                                float _9239 = (_9232 || (_9219 == 0.0f)) ? 0.0f : _9236;
                                precise float _9240 = _9230 * _9212;
                                float _9243 = (_9232 || (_9212 == 0.0f)) ? 0.0f : _9240;
                                precise float _9244 = _9230 * _9226;
                                float _9247 = (_9232 || (_9226 == 0.0f)) ? 0.0f : _9244;
                                precise float _9248 = _8858 * _9235;
                                bool _9250 = _9235 == 0.0f;
                                precise float _9253 = _8853 * _9235;
                                float _9262 = mad((_8841 == 0.0f) ? 0.0f : _8854, _9247, mad((_8844 == 0.0f) ? 0.0f : _8864, _9243, mad(_8847, _9239, ((_8853 == 0.0f) || _9250) ? 0.0f : _9253)));
                                precise float _9263 = 1.0f + mad(_8860, _9247, mad(float(_8835 & 255u), _9243, mad(float(_8825 & 255u), _9239, ((_8858 == 0.0f) || _9250) ? 0.0f : _9248)));
                                uint _9267 = asuint(_9263) | _8624;
                                float _9271 = ((_9267 & 2147483647u) == 0u) ? asfloat(_9267) : min(_9263, asfloat(_8624));
                                uint _9272 = asuint(_9271);
                                precise float _9274 = asfloat(_8311) - _9262;
                                precise float _9282 = 1.0f / ((((1065353216u | _9272) & 2147483647u) == 0u) ? asfloat(1065353216u & _9272) : max(1.0f, _9271));
                                _32794 = _9154;
                                _32796 = _9166;
                                _32798 = _8848;
                                _32800 = _8861;
                                _32802 = _9272;
                                _32804 = asuint(mad(_9282, _9274, _9262));
                            }
                            else
                            {
                                _32794 = _9154;
                                _32796 = _9166;
                                _32798 = _8848;
                                _32800 = _8861;
                                _32802 = 1065353216u;
                                _32804 = _8311;
                            }
                            _32795 = _32794;
                            _32797 = _32796;
                            _32799 = _32798;
                            _32801 = _32800;
                            _32803 = _32802;
                            _32805 = _32804;
                        }
                        _9285 = _32795;
                        _9286 = _32797;
                        _9287 = _32799;
                        _9288 = _32801;
                        _9289 = _32803;
                        _9290 = _32805;
                    }
                    uint _9295 = min((((_105 + 352u) >> 5u) << 2u), 2147483584u);
                    float _9296 = asfloat(_9289);
                    float _9297 = WaveActiveMin(_9296);
                    uint _9298 = asuint(_9297);
                    float _9307 = asfloat(_8622);
                    precise float _9308 = _9307 + _9307;
                    precise float _9310 = 1.0f / ((((_9298 | 1065353216u) & 2147483647u) == 0u) ? asfloat(_9298 & 1065353216u) : max(_9297, 1.0f));
                    precise float _9314 = 0.5f + _9296;
                    uint _9315 = (0.000244140625f <= asfloat(_9290)) ? _9290 : 0u;
                    uint _9318 = ((uint(countbits(_8321.x) != 0u) != 0u) ? ((0u != _1025) || _8526) : _8526) ? asuint(_9308) : _8622;
                    uint _9319 = uint(_9314);
                    float _9320 = asfloat(_9315);
                    uint _9322 = WaveReadLaneFirst(_9315);
                    float _9331 = (((1073741824u | _9318) & 2147483647u) == 0u) ? asfloat(1073741824u & _9318) : max(2.0f, asfloat(_9318));
                    precise float _9337 = _9310 * _9331;
                    uint4 _9345 = WaveActiveBallot(!(asfloat(_9322) == _9320));
                    bool _9351 = ((countbits(_9345.x) != 0u) ? 0u : 1u) != 0u;
                    uint _9352 = WaveReadLaneFirst(asuint(((_9310 == 0.0f) || (_9331 == 0.0f)) ? 0.0f : _9337));
                    heap_RWTexture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((_9295 >> 2u) * 4 + 0))), NULL_SLOT))[uint2(_413, _414)] = asfloat((((15u < _9319) ? 15u : _9319) << 8u) | uint(mad(255.0f, sqrt(_9320), 0.5f))).xxxx;
                    uint _9379 = asuint(asfloat(table_lists.Load<uint>((_139 >> 2u) * 4 + 0)));
                    uint _9380 = min(_9379, NULL_SLOT);
                    uint _9389 = asuint(asfloat(view_shifts.Load<uint>((min((min(_9379, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                    uint _9390 = 4u + _9389;
                    float _9397 = asfloat(heap_ByteAddressBuffer(_9380).Load<uint>((min(((_9390 < _9389) ? 4u : _9390), 2147483584u) >> 2u) * 4 + 0));
                    uint _9398 = 8u + _9389;
                    float _9405 = asfloat(heap_ByteAddressBuffer(_9380).Load<uint>((min(((_9398 < _9389) ? 8u : _9398), 2147483584u) >> 2u) * 4 + 0));
                    uint _9406 = 12u + _9389;
                    uint _9428 = asuint(heap_Texture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((_291 >> 2u) * 4 + 0))), NULL_SLOT)).Load(int3(uint2(_642, _633), 0u)).y);
                    precise float _9429 = asfloat(heap_ByteAddressBuffer(_9380).Load<uint>((min(((_9406 < _9389) ? 12u : _9406), 2147483584u) >> 2u) * 4 + 0)) + 1.0f;
                    precise float _9430 = _9429 - heap_Texture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((_277 >> 2u) * 4 + 0))), NULL_SLOT)).Load(int3(uint2(_642, _633), 0u)).x;
                    uint _9433 = 7u & _9428;
                    precise float _9434 = 1.0f / _9430;
                    uint _9435 = 1u & (_9428 >> 6u);
                    precise float _9439 = _9405 * _9434;
                    bool _9440 = _9405 == 0.0f;
                    float _9443 = (_9440 || (_9434 == 0.0f)) ? 0.0f : _9439;
                    precise float _9446 = (-0.0f) - _9443;
                    float _9447 = ((1u == (3u & _9428)) || ((2u == _9433) || (1u == _9435))) ? _9446 : _9443;
                    uint _9475;
                    uint _9476;
                    uint _9477;
                    if (_8526)
                    {
                        precise float _9449 = 1.0f / abs(_9447);
                        precise float _9450 = (-0.0f) - _1218;
                        float _9451 = mad(_9450, _9449, 1.0f);
                        uint _9452 = asuint(_9451);
                        bool _9454 = 0.0199999995529651641845703125f > abs(_9451);
                        _9475 = _9454 ? ((_9454 && ((_9454 ? ((_9454 ? ((_9454 && (0.0f > _9447)) ? 4294967295u : 0u) : 4294967295u) + uint(_9454 && (0.0f < _9447))) : 4294967295u) != (_9454 ? ((_9454 ? (_634 ? 4294967295u : 0u) : _9452) + uint(_9454 && (0.0f < _616))) : _9452))) ? 4294967295u : 0u) : 4294967295u;
                        _9476 = 0u;
                        _9477 = _8311;
                    }
                    else
                    {
                        _9475 = _9433;
                        _9476 = _9435;
                        _9477 = _9288;
                    }
                    uint _10215;
                    uint _10216;
                    uint _10217;
                    uint _10218;
                    uint _10219;
                    uint _10220;
                    if (_8526)
                    {
                        _10215 = _9475;
                        _10216 = _9476;
                        _10217 = _9285;
                        _10218 = _9286;
                        _10219 = _9287;
                        _10220 = _9477;
                    }
                    else
                    {
                        uint _9495 = asuint(asfloat(table_lists.Load<uint>((_139 >> 2u) * 4 + 0)));
                        uint _9496 = min(_9495, NULL_SLOT);
                        uint _9505 = asuint(asfloat(view_shifts.Load<uint>((min((min(_9495, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                        uint _9506 = 68u + _9505;
                        float _9513 = asfloat(heap_ByteAddressBuffer(_9496).Load<uint>((min(((_9506 < _9505) ? 68u : _9506), 2147483584u) >> 2u) * 4 + 0));
                        uint _9514 = 72u + _9505;
                        float _9521 = asfloat(heap_ByteAddressBuffer(_9496).Load<uint>((min(((_9514 < _9505) ? 72u : _9514), 2147483584u) >> 2u) * 4 + 0));
                        uint _9522 = 76u + _9505;
                        float _9529 = asfloat(heap_ByteAddressBuffer(_9496).Load<uint>((min(((_9522 < _9505) ? 76u : _9522), 2147483584u) >> 2u) * 4 + 0));
                        uint _9530 = 80u + _9505;
                        float _9537 = asfloat(heap_ByteAddressBuffer(_9496).Load<uint>((min(((_9530 < _9505) ? 80u : _9530), 2147483584u) >> 2u) * 4 + 0));
                        uint _9545 = asuint(asfloat(table_lists.Load<uint>((min(((_105 >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                        uint _9546 = min(_9545, NULL_SLOT);
                        uint _9555 = asuint(asfloat(view_shifts.Load<uint>((min((min(_9545, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                        precise float _9569 = 0.5f + float(_633);
                        precise float _9570 = 0.5f + float(_642);
                        float4 _9571 = heap_Texture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((min((((_105 + 256u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0))), NULL_SLOT)).Load(int3(uint2(_642, _633), 0u));
                        precise float _9575 = 1.0f / _9521;
                        uint _9576 = 272u + _9555;
                        uint _9584 = 276u + _9555;
                        uint _9592 = 280u + _9555;
                        precise float _9600 = _9571.x + _9570;
                        precise float _9601 = _9571.y + _9569;
                        precise float _9602 = 1.0f / _9513;
                        precise float _9603 = _9529 * _9600;
                        bool _9604 = _9529 == 0.0f;
                        float _9607 = (_9604 || (_9600 == 0.0f)) ? 0.0f : _9603;
                        precise float _9608 = _9537 * _9601;
                        bool _9609 = _9537 == 0.0f;
                        float _9612 = (_9609 || (_9601 == 0.0f)) ? 0.0f : _9608;
                        float _9613 = mad(_9513, _9607, -0.5f);
                        float _9614 = mad(_9521, _9612, -0.5f);
                        float _9615 = mad(_9607, 2.0f, -1.0f);
                        float _9620 = frac(_9613);
                        float _9622 = (_9620 >= 1.0f) ? 0.999999940395355224609375f : _9620;
                        float _9623 = frac(_9614);
                        float _9625 = (_9623 >= 1.0f) ? 0.999999940395355224609375f : _9623;
                        bool _9627 = abs(_9615) < 1.0f;
                        precise float _9628 = 1.0f + floor(_9613);
                        precise float _9629 = 1.0f + floor(_9614);
                        precise float _9630 = 1.0f - _9625;
                        precise float _9631 = _9625 * _9622;
                        bool _9632 = _9625 == 0.0f;
                        bool _9633 = _9622 == 0.0f;
                        float _9635 = (_9632 || _9633) ? 0.0f : _9631;
                        precise float _9636 = _9628 * _9602;
                        bool _9637 = _9628 == 0.0f;
                        precise float _9641 = _9629 * _9575;
                        bool _9642 = _9629 == 0.0f;
                        bool _9643 = _9575 == 0.0f;
                        precise float _9646 = _9630 * _9622;
                        bool _9647 = _9630 == 0.0f;
                        float _9649 = (_9647 || _9633) ? 0.0f : _9646;
                        float4 _9654 = heap_Texture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((min((((_105 + 160u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0))), NULL_SLOT)).GatherRed(_61, float2((_9637 || (_9602 == 0.0f)) ? 0.0f : _9636, (_9642 || _9643) ? 0.0f : _9641));
                        uint _9656 = asuint(_9654.x);
                        uint _9658 = asuint(_9654.y);
                        uint _9660 = asuint(_9654.z);
                        uint _9662 = asuint(_9654.w);
                        precise float _9663 = 1.0f - _9622;
                        bool _9665 = abs(mad(_9612, 2.0f, -1.0f)) < 1.0f;
                        precise float _9666 = _9630 * _9663;
                        bool _9667 = _9663 == 0.0f;
                        float _9669 = (_9647 || _9667) ? 0.0f : _9666;
                        precise float _9671 = _9663 * _9625;
                        float _9673 = (_9667 || _9632) ? 0.0f : _9671;
                        float _9675 = float(_9662 & 255u);
                        float _9677 = float(_9660 & 255u);
                        float _9679 = float(_9656 & 255u);
                        float _9681 = float(_9658 & 255u);
                        uint _9683 = (_9660 >> 8u) & 15u;
                        precise float _9684 = 0.0039215688593685626983642578125f * _9675;
                        float _9686 = (_9675 == 0.0f) ? 0.0f : _9684;
                        uint _9688 = (_9656 >> 8u) & 15u;
                        uint _9690 = (_9658 >> 8u) & 15u;
                        precise float _9691 = 0.0039215688593685626983642578125f * _9677;
                        float _9693 = (_9677 == 0.0f) ? 0.0f : _9691;
                        uint _9695 = (_9662 >> 8u) & 15u;
                        precise float _9696 = 0.0039215688593685626983642578125f * _9679;
                        float _9698 = (_9679 == 0.0f) ? 0.0f : _9696;
                        precise float _9699 = 0.0039215688593685626983642578125f * _9681;
                        float _9701 = (_9681 == 0.0f) ? 0.0f : _9699;
                        float _9703 = float(_9683 & 255u);
                        precise float _9704 = _9693 * _9693;
                        float _9706 = (_9693 == 0.0f) ? 0.0f : _9704;
                        precise float _9709 = _9698 * _9698;
                        precise float _9716 = _9686 * _9686;
                        precise float _9719 = _9701 * _9701;
                        float _9721 = (_9701 == 0.0f) ? 0.0f : _9719;
                        uint _10190;
                        uint _10191;
                        uint _10192;
                        uint _10193;
                        uint _10194;
                        if (_9627 ? (!_9665) : true)
                        {
                            _10190 = 1065353216u;
                            _10191 = asuint(_9669);
                            _10192 = asuint(_9649);
                            _10193 = 4294967295u;
                            _10194 = _8311;
                        }
                        else
                        {
                            precise float _9737 = _9529 * _9628;
                            precise float _9740 = _9537 * _9629;
                            precise float _9743 = _9397 + _9397;
                            precise float _9745 = _9569 + _9569;
                            precise float _9746 = 1.0f - mad(_9537, _9601, _9612);
                            float _9747 = abs(_9447);
                            precise float _9748 = _9747 * _9743;
                            float _9752 = ((_9747 == 0.0f) || (_9743 == 0.0f)) ? 0.0f : _9748;
                            uint _9761 = asuint(asfloat(table_lists.Load<uint>((_169 >> 2u) * 4 + 0)));
                            bool _9763 = (_9761 >> 31u) != 0u;
                            uint _9766 = _9763 ? (_9761 << 4u) : 0u;
                            uint _9767 = min((_9763 ? HEAP_VIEW_SLOT : _9761), NULL_SLOT);
                            uint _9770 = min(_9766, 2147483584u) >> 2u;
                            float3 _9780 = asfloat(uint3(heap_ByteAddressBuffer(_9767).Load<uint>(_9770 * 4 + 0), heap_ByteAddressBuffer(_9767).Load<uint>((_9770 + 1u) * 4 + 0), heap_ByteAddressBuffer(_9767).Load<uint>((_9770 + 2u) * 4 + 0)));
                            uint _9786 = min((_9766 + 16u), 2147483584u) >> 2u;
                            float3 _9796 = asfloat(uint3(heap_ByteAddressBuffer(_9767).Load<uint>(_9786 * 4 + 0), heap_ByteAddressBuffer(_9767).Load<uint>((_9786 + 1u) * 4 + 0), heap_ByteAddressBuffer(_9767).Load<uint>((_9786 + 2u) * 4 + 0)));
                            uint _9802 = min((_9766 + 32u), 2147483584u) >> 2u;
                            float3 _9812 = asfloat(uint3(heap_ByteAddressBuffer(_9767).Load<uint>(_9802 * 4 + 0), heap_ByteAddressBuffer(_9767).Load<uint>((_9802 + 1u) * 4 + 0), heap_ByteAddressBuffer(_9767).Load<uint>((_9802 + 2u) * 4 + 0)));
                            uint _9818 = min((_9766 + 48u), 2147483584u) >> 2u;
                            float3 _9828 = asfloat(uint3(heap_ByteAddressBuffer(_9767).Load<uint>(_9818 * 4 + 0), heap_ByteAddressBuffer(_9767).Load<uint>((_9818 + 1u) * 4 + 0), heap_ByteAddressBuffer(_9767).Load<uint>((_9818 + 2u) * 4 + 0)));
                            float _9829 = _9828.x;
                            float _9830 = _9828.y;
                            float _9831 = _9828.z;
                            uint _9836 = asuint(asfloat(table_lists.Load<uint>((_139 >> 2u) * 4 + 0)));
                            uint _9837 = min(_9836, NULL_SLOT);
                            uint _9846 = asuint(asfloat(view_shifts.Load<uint>((min((min(_9836, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                            uint _9847 = 16u + _9846;
                            uint _9855 = 20u + _9846;
                            uint _9863 = 24u + _9846;
                            uint _9871 = 28u + _9846;
                            uint _9879 = 32u + _9846;
                            uint _9887 = 36u + _9846;
                            uint _9895 = 40u + _9846;
                            uint _9903 = 44u + _9846;
                            uint _9911 = 48u + _9846;
                            precise float _9919 = _9570 + _9570;
                            precise float _9920 = (-0.0f) - _9745;
                            float _9921 = mad(_9920, _9537, 1.0f);
                            float4 _9933 = heap_Texture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((min((((_105 + 224u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0))), NULL_SLOT)).GatherRed(_61, float2((_9604 || _9637) ? 0.0f : _9737, (_9609 || _9642) ? 0.0f : _9740));
                            float _9938 = mad(_9919, _9529, -1.0f);
                            precise float _9941 = _9752 * _9575;
                            float _9944 = ((_9752 == 0.0f) || _9643) ? 0.0f : _9941;
                            float _9950 = mad(_9796.x, _9615, mad(_9796.y, _9746, _9796.z));
                            float _9951 = mad(_9780.x, _9615, mad(_9780.y, _9746, _9780.z));
                            float _9953 = mad(_9812.x, _9615, mad(_9812.y, _9746, _9812.z));
                            precise float _9955 = ((((1065353216u | _8601) & 2147483647u) == 0u) ? asfloat(1065353216u & _8601) : max(1.0f, asfloat(_8601))) * asfloat((_9627 && (_9665 && (0.0f > _9447))) ? 1077936128u : 1099956224u);
                            float _9956 = mad(asfloat(heap_ByteAddressBuffer(_9837).Load<uint>((min(((_9871 < _9846) ? 28u : _9871), 2147483584u) >> 2u) * 4 + 0)), _9938, mad(_9921, asfloat(heap_ByteAddressBuffer(_9837).Load<uint>((min(((_9879 < _9846) ? 32u : _9879), 2147483584u) >> 2u) * 4 + 0)), asfloat(heap_ByteAddressBuffer(_9837).Load<uint>((min(((_9887 < _9846) ? 36u : _9887), 2147483584u) >> 2u) * 4 + 0))));
                            float _9957 = mad(asfloat(heap_ByteAddressBuffer(_9837).Load<uint>((min(((_9847 < _9846) ? 16u : _9847), 2147483584u) >> 2u) * 4 + 0)), _9938, mad(_9921, asfloat(heap_ByteAddressBuffer(_9837).Load<uint>((min(((_9855 < _9846) ? 20u : _9855), 2147483584u) >> 2u) * 4 + 0)), asfloat(heap_ByteAddressBuffer(_9837).Load<uint>((min(((_9863 < _9846) ? 24u : _9863), 2147483584u) >> 2u) * 4 + 0))));
                            float _9958 = mad(asfloat(heap_ByteAddressBuffer(_9837).Load<uint>((min(((_9895 < _9846) ? 40u : _9895), 2147483584u) >> 2u) * 4 + 0)), _9938, mad(_9921, asfloat(heap_ByteAddressBuffer(_9837).Load<uint>((min(((_9903 < _9846) ? 44u : _9903), 2147483584u) >> 2u) * 4 + 0)), asfloat(heap_ByteAddressBuffer(_9837).Load<uint>((min(((_9911 < _9846) ? 48u : _9911), 2147483584u) >> 2u) * 4 + 0))));
                            precise float _9959 = _9955 * _9944;
                            float _9963 = ((_9955 == 0.0f) || (_9944 == 0.0f)) ? 0.0f : _9959;
                            float _9964 = abs(_9933.z);
                            precise float _9965 = _9950 * _9964;
                            bool _9966 = _9950 == 0.0f;
                            bool _9967 = _9964 == 0.0f;
                            float _9970 = abs(_9933.y);
                            precise float _9971 = _9950 * _9970;
                            bool _9972 = _9970 == 0.0f;
                            float _9975 = abs(_9933.w);
                            precise float _9976 = _9950 * _9975;
                            bool _9977 = _9975 == 0.0f;
                            precise float _9980 = _9951 * _9964;
                            bool _9981 = _9951 == 0.0f;
                            float _9984 = abs(_9933.x);
                            precise float _9985 = _9950 * _9984;
                            bool _9986 = _9984 == 0.0f;
                            precise float _9989 = (-0.0f) - ((_9966 || _9967) ? 0.0f : _9965);
                            precise float _9991 = (-0.0f) - ((_9966 || _9972) ? 0.0f : _9971);
                            precise float _9993 = _9951 * _9970;
                            precise float _9996 = _9951 * _9975;
                            precise float _9999 = (-0.0f) - ((_9966 || _9977) ? 0.0f : _9976);
                            precise float _10001 = (-0.0f) - ((_9966 || _9986) ? 0.0f : _9985);
                            precise float _10003 = _9953 * _9964;
                            bool _10004 = _9953 == 0.0f;
                            precise float _10007 = (-0.0f) - ((_9981 || _9967) ? 0.0f : _9980);
                            precise float _10009 = _9953 * _9970;
                            precise float _10012 = _9830 + mad(_9956, _9747, _9989);
                            precise float _10013 = (-0.0f) - ((_9981 || _9972) ? 0.0f : _9993);
                            precise float _10015 = _9951 * _9984;
                            precise float _10018 = _9830 + mad(_9956, _9747, _9991);
                            precise float _10019 = _9953 * _9975;
                            precise float _10022 = (-0.0f) - ((_9981 || _9977) ? 0.0f : _9996);
                            precise float _10024 = _9830 + mad(_9956, _9747, _9999);
                            precise float _10025 = (-0.0f) - ((_10004 || _9967) ? 0.0f : _10003);
                            precise float _10027 = (-0.0f) - ((_10004 || _9972) ? 0.0f : _10009);
                            precise float _10029 = (-0.0f) - asfloat(heap_ByteAddressBuffer(_9546).Load<uint>((min(((_9584 < _9555) ? 276u : _9584), 2147483584u) >> 2u) * 4 + 0));
                            precise float _10030 = _10029 * _10012;
                            bool _10031 = _10029 == 0.0f;
                            bool _10032 = _10012 == 0.0f;
                            precise float _10035 = _9829 + mad(_9957, _9747, _10007);
                            precise float _10036 = _10012 * _10012;
                            precise float _10038 = _9953 * _9984;
                            precise float _10041 = (-0.0f) - ((_9981 || _9986) ? 0.0f : _10015);
                            precise float _10043 = _9829 + mad(_9957, _9747, _10013);
                            precise float _10044 = _10029 * _10018;
                            bool _10045 = _10018 == 0.0f;
                            precise float _10048 = _10018 * _10018;
                            precise float _10050 = _9830 + mad(_9956, _9747, _10001);
                            precise float _10051 = (-0.0f) - ((_10004 || _9977) ? 0.0f : _10019);
                            precise float _10053 = _10029 * _10024;
                            bool _10054 = _10024 == 0.0f;
                            precise float _10057 = _9829 + mad(_9957, _9747, _10022);
                            precise float _10058 = _10024 * _10024;
                            precise float _10060 = (-0.0f) - ((_10004 || _9986) ? 0.0f : _10038);
                            precise float _10062 = _9829 + mad(_9957, _9747, _10041);
                            precise float _10063 = _10029 * _10050;
                            bool _10064 = _10050 == 0.0f;
                            precise float _10067 = _10050 * _10050;
                            precise float _10069 = _9831 + mad(_9958, _9747, _10025);
                            precise float _10070 = (-0.0f) - asfloat(heap_ByteAddressBuffer(_9546).Load<uint>((min(((_9576 < _9555) ? 272u : _9576), 2147483584u) >> 2u) * 4 + 0));
                            precise float _10073 = _9831 + mad(_9958, _9747, _10027);
                            precise float _10076 = _9831 + mad(_9958, _9747, _10051);
                            precise float _10079 = (-0.0f) - asfloat(heap_ByteAddressBuffer(_9546).Load<uint>((min(((_9592 < _9555) ? 280u : _9592), 2147483584u) >> 2u) * 4 + 0));
                            float _10080 = mad(_10079, _10069, mad(_10070, _10035, (_10031 || _10032) ? 0.0f : _10030));
                            precise float _10082 = _9831 + mad(_9958, _9747, _10060);
                            float _10085 = mad(_10079, _10073, mad(_10070, _10043, (_10031 || _10045) ? 0.0f : _10044));
                            float _10087 = mad(_10079, _10076, mad(_10070, _10057, (_10031 || _10054) ? 0.0f : _10053));
                            float _10089 = mad(_10079, _10082, mad(_10070, _10062, (_10031 || _10064) ? 0.0f : _10063));
                            precise float _10091 = (-0.0f) - _10080;
                            precise float _10093 = (-0.0f) - _10085;
                            precise float _10095 = (-0.0f) - _10087;
                            precise float _10097 = (-0.0f) - _10089;
                            float _10110 = asfloat((_9627 && (_9665 && ((0u != _9683) && (sqrt(mad(_10091, _10080, mad(_10069, _10069, mad(_10035, _10035, _10032 ? 0.0f : _10036)))) < _9963)))) ? 1065353216u : 0u);
                            precise float _10111 = _9649 * _10110;
                            float _10115 = ((_9649 == 0.0f) || (_10110 == 0.0f)) ? 0.0f : _10111;
                            float _10126 = asfloat((_9627 && (_9665 && ((0u != _9690) && (sqrt(mad(_10093, _10085, mad(_10073, _10073, mad(_10043, _10043, _10045 ? 0.0f : _10048)))) < _9963)))) ? 1065353216u : 0u);
                            precise float _10127 = _9635 * _10126;
                            float _10131 = ((_9635 == 0.0f) || (_10126 == 0.0f)) ? 0.0f : _10127;
                            float _10136 = asfloat((_9627 && (_9665 && ((0u != _9695) && (sqrt(mad(_10095, _10087, mad(_10076, _10076, mad(_10057, _10057, _10054 ? 0.0f : _10058)))) < _9963)))) ? 1065353216u : 0u);
                            precise float _10138 = _9669 * _10136;
                            float _10142 = ((_9669 == 0.0f) || (_10136 == 0.0f)) ? 0.0f : _10138;
                            float _10143 = asfloat((_9627 && (_9665 && ((0u != _9688) && (sqrt(mad(_10097, _10089, mad(_10082, _10082, mad(_10062, _10062, _10064 ? 0.0f : _10067)))) < _9963)))) ? 1065353216u : 0u);
                            precise float _10145 = _9673 * _10143;
                            float _10149 = ((_9673 == 0.0f) || (_10143 == 0.0f)) ? 0.0f : _10145;
                            precise float _10151 = mad(_9669, _10136, _10115) + mad(_9673, _10143, _10131);
                            uint _32789;
                            uint _32790;
                            uint _32791;
                            uint _32792;
                            uint _32793;
                            if (9.9999997473787516355514526367188e-05f < _10151)
                            {
                                precise float _10153 = 1.0f / _10151;
                                precise float _10154 = _10153 * _10115;
                                bool _10155 = _10153 == 0.0f;
                                float _10158 = (_10155 || (_10115 == 0.0f)) ? 0.0f : _10154;
                                precise float _10160 = _10153 * _10142;
                                float _10163 = (_10155 || (_10142 == 0.0f)) ? 0.0f : _10160;
                                precise float _10164 = _10153 * _10131;
                                float _10167 = (_10155 || (_10131 == 0.0f)) ? 0.0f : _10164;
                                precise float _10168 = _10153 * _10149;
                                float _10171 = (_10155 || (_10149 == 0.0f)) ? 0.0f : _10168;
                                precise float _10173 = _9703 * _10158;
                                bool _10175 = _10158 == 0.0f;
                                precise float _10178 = _9706 * _10158;
                                _32789 = asuint(mad(float(_9688 & 255u), _10171, mad(float(_9690 & 255u), _10167, mad(float(_9695 & 255u), _10163, ((_9703 == 0.0f) || _10175) ? 0.0f : _10173))));
                                _32790 = asuint(_10171);
                                _32791 = asuint(_10158);
                                _32792 = 0u;
                                _32793 = asuint(mad((_9698 == 0.0f) ? 0.0f : _9709, _10171, mad(_9721, _10167, mad((_9686 == 0.0f) ? 0.0f : _9716, _10163, ((_9706 == 0.0f) || _10175) ? 0.0f : _10178))));
                            }
                            else
                            {
                                _32789 = 1065353216u;
                                _32790 = asuint(_10149);
                                _32791 = asuint(_10115);
                                _32792 = 4294967295u;
                                _32793 = _8311;
                            }
                            _10190 = _32789;
                            _10191 = _32790;
                            _10192 = _32791;
                            _10193 = _32792;
                            _10194 = _32793;
                        }
                        bool _10195 = 4294967295u == _10193;
                        precise float _10198 = 1.0f / abs(_9447);
                        precise float _10201 = (-0.0f) - _1218;
                        _10215 = (0u != (_10195 ? ((_10195 && (abs(asfloat(_10195 ? asuint(mad(_10201, asfloat(_10195 ? asuint(_10198) : _10191), 1.0f)) : _10191)) >= asfloat(_8599))) ? uint(_10195) : 0u) : 0u)) ? 4294967295u : 0u;
                        _10216 = _10190;
                        _10217 = asuint(_9721);
                        _10218 = _10192;
                        _10219 = _10193;
                        _10220 = _10194;
                    }
                    uint _10311;
                    uint _10312;
                    if (4294967295u == _10215)
                    {
                        precise float _10224 = 1.0f / abs(asfloat(_8548));
                        float _10225 = asfloat(_8574);
                        precise float _10226 = 0.25f * _10225;
                        bool _10227 = _10225 == 0.0f;
                        precise float _10229 = 1.0f / _1218;
                        float _10230 = asfloat(_8311);
                        precise float _10234 = 1.0f / abs(asfloat(_8571));
                        precise float _10236 = (-0.0f) - abs(_9447);
                        float _10238 = asfloat(_8578);
                        precise float _10242 = 1.0f / abs(asfloat(_8566));
                        bool _10245 = 0.02500000037252902984619140625f > abs(mad(_10236, _10224, 1.0f));
                        float _10247 = asfloat(_8540);
                        bool _10252 = 0.02500000037252902984619140625f > abs(mad(_10236, _10229, 1.0f));
                        bool _10255 = 0.02500000037252902984619140625f > abs(mad(_10236, _10234, 1.0f));
                        bool _10259 = 0.02500000037252902984619140625f > abs(mad(_10236, _10242, 1.0f));
                        uint _32787;
                        uint _32788;
                        if (_10245 ? false : (_10252 ? false : (_10255 ? false : (!_10259))))
                        {
                            _32787 = 0u;
                            _32788 = asuint(mad(0.25f, _10247, mad(0.25f, _10238, mad(0.25f, _10230, _10227 ? 0.0f : _10226))));
                        }
                        else
                        {
                            float _10266 = asfloat(_10252 ? 1065353216u : 0u);
                            float _10267 = asfloat(_10245 ? 1065353216u : 0u);
                            precise float _10268 = _10266 + _10267;
                            float _10269 = asfloat(_10259 ? 1065353216u : 0u);
                            float _10270 = asfloat(_10255 ? 1065353216u : 0u);
                            precise float _10271 = _10269 + _10270;
                            precise float _10272 = _10268 + _10271;
                            precise float _10273 = 1.0f / _10272;
                            precise float _10274 = _10273 * _10267;
                            bool _10275 = _10273 == 0.0f;
                            float _10278 = (_10275 || (_10267 == 0.0f)) ? 0.0f : _10274;
                            precise float _10279 = _10273 * _10266;
                            float _10282 = (_10275 || (_10266 == 0.0f)) ? 0.0f : _10279;
                            precise float _10283 = _10273 * _10270;
                            float _10286 = (_10275 || (_10270 == 0.0f)) ? 0.0f : _10283;
                            precise float _10287 = _10273 * _10269;
                            float _10290 = (_10275 || (_10269 == 0.0f)) ? 0.0f : _10287;
                            precise float _10291 = _10225 * _10278;
                            bool _10292 = _10278 == 0.0f;
                            float _10295 = asfloat(_8586);
                            precise float _10296 = _10295 * _10278;
                            _32787 = asuint(mad(asfloat(_8581), _10290, mad(asfloat(_8582), _10286, mad(asfloat(_8576), _10282, ((_10295 == 0.0f) || _10292) ? 0.0f : _10296))));
                            _32788 = asuint(mad(_10247, _10290, mad(_10238, _10286, mad(_10230, _10282, (_10227 || _10292) ? 0.0f : _10291))));
                        }
                        _10311 = _32787;
                        _10312 = _32788;
                    }
                    else
                    {
                        _10311 = _10216;
                        _10312 = _10220;
                    }
                    uint _10315 = (0.000244140625f <= asfloat(_10312)) ? _10312 : 0u;
                    float _10321 = asfloat(_10315);
                    uint _10336;
                    uint _10337;
                    uint _10338;
                    if (countbits(WaveActiveBallot(!(asfloat(WaveReadLaneAt(_10315, firstbitlow(WaveActiveBallot(true).x))) == _10321)).x) != 0u)
                    {
                        _10336 = 0u;
                        _10337 = 0u;
                        _10338 = 0u;
                    }
                    else
                    {
                        _10336 = uint((0.0f == _10321) && ((0.0f == _9320) && _9351));
                        _10337 = uint((1.0f == _10321) && (_9351 && (1.0f == _9320)));
                        _10338 = uint(_9351);
                    }
                    precise float _10341 = 0.5f + asfloat(_10311);
                    uint _10350 = WaveReadLaneFirst(_10338);
                    uint _10351 = uint(_10341);
                    uint _10357 = (((15u < _10351) ? 15u : _10351) << 8u) | uint(mad(255.0f, sqrt(_10321), 0.5f));
                    heap_RWTexture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((_9295 >> 2u) * 4 + 0))), NULL_SLOT))[uint2(_642, _633)] = asfloat(_10357).xxxx;
                    uint _10383 = asuint(heap_Texture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((_291 >> 2u) * 4 + 0))), NULL_SLOT)).Load(int3(uint2(_641, _620), 0u)).y);
                    precise float _10384 = _9429 - heap_Texture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((_277 >> 2u) * 4 + 0))), NULL_SLOT)).Load(int3(uint2(_641, _620), 0u)).x;
                    uint _10387 = 7u & _10383;
                    precise float _10388 = 1.0f / _10384;
                    uint _10389 = 1u & (_10383 >> 6u);
                    precise float _10393 = _9405 * _10388;
                    float _10396 = (_9440 || (_10388 == 0.0f)) ? 0.0f : _10393;
                    precise float _10399 = (-0.0f) - _10396;
                    float _10400 = ((1u == (3u & _10383)) || ((2u == _10387) || (1u == _10389))) ? _10399 : _10396;
                    uint _10428;
                    uint _10429;
                    uint _10430;
                    if (_8526)
                    {
                        precise float _10402 = 1.0f / abs(_10400);
                        precise float _10403 = (-0.0f) - _1218;
                        float _10404 = mad(_10403, _10402, 1.0f);
                        uint _10405 = asuint(_10404);
                        bool _10407 = 0.0199999995529651641845703125f > abs(_10404);
                        _10428 = _10407 ? ((_10407 && ((_10407 ? ((_10407 ? ((_10407 && (0.0f > _10400)) ? 4294967295u : 0u) : 4294967295u) + uint(_10407 && (0.0f < _10400))) : 4294967295u) != (_10407 ? ((_10407 ? (_634 ? 4294967295u : 0u) : _10405) + uint(_10407 && (0.0f < _616))) : _10405))) ? 4294967295u : 0u) : 4294967295u;
                        _10429 = 0u;
                        _10430 = _8311;
                    }
                    else
                    {
                        _10428 = _10387;
                        _10429 = _10389;
                        _10430 = _10219;
                    }
                    uint _11170;
                    uint _11171;
                    uint _11172;
                    uint _11173;
                    uint _11174;
                    uint _11175;
                    uint _11176;
                    if (_8526)
                    {
                        _11170 = _10428;
                        _11171 = _10429;
                        _11172 = _10357;
                        _11173 = _10357;
                        _11174 = _10217;
                        _11175 = _10218;
                        _11176 = _10430;
                    }
                    else
                    {
                        uint _10447 = asuint(asfloat(table_lists.Load<uint>((_139 >> 2u) * 4 + 0)));
                        uint _10448 = min(_10447, NULL_SLOT);
                        uint _10457 = asuint(asfloat(view_shifts.Load<uint>((min((min(_10447, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                        uint _10458 = 68u + _10457;
                        float _10465 = asfloat(heap_ByteAddressBuffer(_10448).Load<uint>((min(((_10458 < _10457) ? 68u : _10458), 2147483584u) >> 2u) * 4 + 0));
                        uint _10466 = 72u + _10457;
                        float _10473 = asfloat(heap_ByteAddressBuffer(_10448).Load<uint>((min(((_10466 < _10457) ? 72u : _10466), 2147483584u) >> 2u) * 4 + 0));
                        uint _10474 = 76u + _10457;
                        float _10481 = asfloat(heap_ByteAddressBuffer(_10448).Load<uint>((min(((_10474 < _10457) ? 76u : _10474), 2147483584u) >> 2u) * 4 + 0));
                        uint _10482 = 80u + _10457;
                        float _10489 = asfloat(heap_ByteAddressBuffer(_10448).Load<uint>((min(((_10482 < _10457) ? 80u : _10482), 2147483584u) >> 2u) * 4 + 0));
                        uint _10497 = asuint(asfloat(table_lists.Load<uint>((min(((_105 >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                        uint _10498 = min(_10497, NULL_SLOT);
                        uint _10507 = asuint(asfloat(view_shifts.Load<uint>((min((min(_10497, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                        precise float _10522 = 0.5f + float(_641);
                        precise float _10523 = 0.5f + float(_620);
                        float4 _10524 = heap_Texture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((min((((_105 + 256u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0))), NULL_SLOT)).Load(int3(uint2(_641, _620), 0u));
                        precise float _10528 = 1.0f / _10465;
                        uint _10529 = 272u + _10507;
                        uint _10537 = 276u + _10507;
                        uint _10545 = 280u + _10507;
                        precise float _10553 = 1.0f / _10473;
                        precise float _10554 = _10524.x + _10522;
                        precise float _10555 = _10524.y + _10523;
                        precise float _10556 = _10481 * _10554;
                        bool _10557 = _10481 == 0.0f;
                        float _10560 = (_10557 || (_10554 == 0.0f)) ? 0.0f : _10556;
                        precise float _10561 = _10489 * _10555;
                        bool _10562 = _10489 == 0.0f;
                        float _10565 = (_10562 || (_10555 == 0.0f)) ? 0.0f : _10561;
                        float _10566 = mad(_10465, _10560, -0.5f);
                        float _10567 = mad(_10473, _10565, -0.5f);
                        float _10568 = mad(_10560, 2.0f, -1.0f);
                        float _10573 = frac(_10566);
                        float _10575 = (_10573 >= 1.0f) ? 0.999999940395355224609375f : _10573;
                        float _10576 = frac(_10567);
                        float _10578 = (_10576 >= 1.0f) ? 0.999999940395355224609375f : _10576;
                        bool _10580 = abs(mad(_10565, 2.0f, -1.0f)) < 1.0f;
                        precise float _10581 = 1.0f + floor(_10566);
                        precise float _10582 = 1.0f + floor(_10567);
                        bool _10584 = abs(_10568) < 1.0f;
                        precise float _10585 = 1.0f - _10578;
                        precise float _10586 = _10578 * _10575;
                        bool _10587 = _10578 == 0.0f;
                        bool _10588 = _10575 == 0.0f;
                        float _10590 = (_10587 || _10588) ? 0.0f : _10586;
                        precise float _10591 = _10581 * _10528;
                        bool _10592 = _10581 == 0.0f;
                        precise float _10596 = _10582 * _10553;
                        bool _10597 = _10582 == 0.0f;
                        bool _10598 = _10553 == 0.0f;
                        precise float _10601 = _10585 * _10575;
                        bool _10602 = _10585 == 0.0f;
                        float _10604 = (_10602 || _10588) ? 0.0f : _10601;
                        float4 _10608 = heap_Texture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((min((((_105 + 160u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0))), NULL_SLOT)).GatherRed(_61, float2((_10592 || (_10528 == 0.0f)) ? 0.0f : _10591, (_10597 || _10598) ? 0.0f : _10596));
                        uint _10610 = asuint(_10608.x);
                        uint _10612 = asuint(_10608.y);
                        uint _10614 = asuint(_10608.z);
                        uint _10616 = asuint(_10608.w);
                        precise float _10617 = 1.0f - _10575;
                        precise float _10618 = _10585 * _10617;
                        bool _10619 = _10617 == 0.0f;
                        float _10621 = (_10602 || _10619) ? 0.0f : _10618;
                        precise float _10623 = _10617 * _10578;
                        float _10625 = (_10619 || _10587) ? 0.0f : _10623;
                        float _10628 = float(_10616 & 255u);
                        float _10630 = float(_10614 & 255u);
                        float _10632 = float(_10610 & 255u);
                        float _10634 = float(_10612 & 255u);
                        uint _10636 = (_10614 >> 8u) & 15u;
                        precise float _10637 = 0.0039215688593685626983642578125f * _10628;
                        float _10639 = (_10628 == 0.0f) ? 0.0f : _10637;
                        uint _10641 = (_10610 >> 8u) & 15u;
                        uint _10643 = (_10612 >> 8u) & 15u;
                        precise float _10644 = 0.0039215688593685626983642578125f * _10630;
                        float _10646 = (_10630 == 0.0f) ? 0.0f : _10644;
                        uint _10648 = (_10616 >> 8u) & 15u;
                        precise float _10649 = 0.0039215688593685626983642578125f * _10632;
                        float _10651 = (_10632 == 0.0f) ? 0.0f : _10649;
                        precise float _10652 = 0.0039215688593685626983642578125f * _10634;
                        float _10654 = (_10634 == 0.0f) ? 0.0f : _10652;
                        float _10656 = float(_10636 & 255u);
                        precise float _10658 = _10646 * _10646;
                        float _10660 = (_10646 == 0.0f) ? 0.0f : _10658;
                        precise float _10664 = _10651 * _10651;
                        precise float _10671 = _10639 * _10639;
                        float _10673 = (_10639 == 0.0f) ? 0.0f : _10671;
                        precise float _10675 = _10654 * _10654;
                        uint _11145;
                        uint _11146;
                        uint _11147;
                        uint _11148;
                        uint _11149;
                        if (_10580 ? (!_10584) : true)
                        {
                            _11145 = 1065353216u;
                            _11146 = asuint(_10621);
                            _11147 = asuint(_10625);
                            _11148 = 4294967295u;
                            _11149 = _8311;
                        }
                        else
                        {
                            precise float _10692 = _10481 * _10581;
                            precise float _10695 = _10489 * _10582;
                            precise float _10698 = _9397 + _9397;
                            precise float _10700 = _10523 + _10523;
                            precise float _10701 = 1.0f - mad(_10489, _10555, _10565);
                            float _10702 = abs(_10400);
                            precise float _10703 = _10702 * _10698;
                            float _10707 = ((_10702 == 0.0f) || (_10698 == 0.0f)) ? 0.0f : _10703;
                            uint _10716 = asuint(asfloat(table_lists.Load<uint>((_169 >> 2u) * 4 + 0)));
                            bool _10718 = (_10716 >> 31u) != 0u;
                            uint _10721 = _10718 ? (_10716 << 4u) : 0u;
                            uint _10722 = min((_10718 ? HEAP_VIEW_SLOT : _10716), NULL_SLOT);
                            uint _10725 = min(_10721, 2147483584u) >> 2u;
                            float3 _10735 = asfloat(uint3(heap_ByteAddressBuffer(_10722).Load<uint>(_10725 * 4 + 0), heap_ByteAddressBuffer(_10722).Load<uint>((_10725 + 1u) * 4 + 0), heap_ByteAddressBuffer(_10722).Load<uint>((_10725 + 2u) * 4 + 0)));
                            uint _10741 = min((_10721 + 16u), 2147483584u) >> 2u;
                            float3 _10751 = asfloat(uint3(heap_ByteAddressBuffer(_10722).Load<uint>(_10741 * 4 + 0), heap_ByteAddressBuffer(_10722).Load<uint>((_10741 + 1u) * 4 + 0), heap_ByteAddressBuffer(_10722).Load<uint>((_10741 + 2u) * 4 + 0)));
                            uint _10757 = min((_10721 + 32u), 2147483584u) >> 2u;
                            float3 _10767 = asfloat(uint3(heap_ByteAddressBuffer(_10722).Load<uint>(_10757 * 4 + 0), heap_ByteAddressBuffer(_10722).Load<uint>((_10757 + 1u) * 4 + 0), heap_ByteAddressBuffer(_10722).Load<uint>((_10757 + 2u) * 4 + 0)));
                            uint _10773 = min((_10721 + 48u), 2147483584u) >> 2u;
                            float3 _10783 = asfloat(uint3(heap_ByteAddressBuffer(_10722).Load<uint>(_10773 * 4 + 0), heap_ByteAddressBuffer(_10722).Load<uint>((_10773 + 1u) * 4 + 0), heap_ByteAddressBuffer(_10722).Load<uint>((_10773 + 2u) * 4 + 0)));
                            float _10784 = _10783.x;
                            float _10785 = _10783.y;
                            float _10786 = _10783.z;
                            uint _10791 = asuint(asfloat(table_lists.Load<uint>((_139 >> 2u) * 4 + 0)));
                            uint _10792 = min(_10791, NULL_SLOT);
                            uint _10801 = asuint(asfloat(view_shifts.Load<uint>((min((min(_10791, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                            uint _10802 = 16u + _10801;
                            uint _10810 = 20u + _10801;
                            uint _10818 = 24u + _10801;
                            uint _10826 = 28u + _10801;
                            uint _10834 = 32u + _10801;
                            uint _10842 = 36u + _10801;
                            uint _10850 = 40u + _10801;
                            uint _10858 = 44u + _10801;
                            uint _10866 = 48u + _10801;
                            precise float _10874 = _10522 + _10522;
                            precise float _10875 = (-0.0f) - _10700;
                            float _10876 = mad(_10875, _10489, 1.0f);
                            float4 _10888 = heap_Texture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((min((((_105 + 224u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0))), NULL_SLOT)).GatherRed(_61, float2((_10557 || _10592) ? 0.0f : _10692, (_10562 || _10597) ? 0.0f : _10695));
                            float _10893 = mad(_10874, _10481, -1.0f);
                            precise float _10895 = _10707 * _10553;
                            float _10898 = ((_10707 == 0.0f) || _10598) ? 0.0f : _10895;
                            float _10904 = mad(_10751.x, _10568, mad(_10751.y, _10701, _10751.z));
                            float _10905 = mad(_10735.x, _10568, mad(_10735.y, _10701, _10735.z));
                            float _10907 = mad(_10767.x, _10568, mad(_10767.y, _10701, _10767.z));
                            precise float _10909 = ((((1065353216u | _8601) & 2147483647u) == 0u) ? asfloat(1065353216u & _8601) : max(1.0f, asfloat(_8601))) * asfloat((_10580 && (_10584 && (0.0f > _10400))) ? 1077936128u : 1099956224u);
                            float _10910 = mad(asfloat(heap_ByteAddressBuffer(_10792).Load<uint>((min(((_10826 < _10801) ? 28u : _10826), 2147483584u) >> 2u) * 4 + 0)), _10893, mad(_10876, asfloat(heap_ByteAddressBuffer(_10792).Load<uint>((min(((_10834 < _10801) ? 32u : _10834), 2147483584u) >> 2u) * 4 + 0)), asfloat(heap_ByteAddressBuffer(_10792).Load<uint>((min(((_10842 < _10801) ? 36u : _10842), 2147483584u) >> 2u) * 4 + 0))));
                            float _10911 = mad(asfloat(heap_ByteAddressBuffer(_10792).Load<uint>((min(((_10802 < _10801) ? 16u : _10802), 2147483584u) >> 2u) * 4 + 0)), _10893, mad(_10876, asfloat(heap_ByteAddressBuffer(_10792).Load<uint>((min(((_10810 < _10801) ? 20u : _10810), 2147483584u) >> 2u) * 4 + 0)), asfloat(heap_ByteAddressBuffer(_10792).Load<uint>((min(((_10818 < _10801) ? 24u : _10818), 2147483584u) >> 2u) * 4 + 0))));
                            float _10912 = mad(asfloat(heap_ByteAddressBuffer(_10792).Load<uint>((min(((_10850 < _10801) ? 40u : _10850), 2147483584u) >> 2u) * 4 + 0)), _10893, mad(_10876, asfloat(heap_ByteAddressBuffer(_10792).Load<uint>((min(((_10858 < _10801) ? 44u : _10858), 2147483584u) >> 2u) * 4 + 0)), asfloat(heap_ByteAddressBuffer(_10792).Load<uint>((min(((_10866 < _10801) ? 48u : _10866), 2147483584u) >> 2u) * 4 + 0))));
                            precise float _10914 = _10909 * _10898;
                            float _10918 = ((_10909 == 0.0f) || (_10898 == 0.0f)) ? 0.0f : _10914;
                            float _10919 = abs(_10888.z);
                            precise float _10920 = _10904 * _10919;
                            bool _10921 = _10904 == 0.0f;
                            bool _10922 = _10919 == 0.0f;
                            float _10925 = abs(_10888.y);
                            precise float _10926 = _10904 * _10925;
                            bool _10927 = _10925 == 0.0f;
                            float _10930 = abs(_10888.w);
                            precise float _10931 = _10904 * _10930;
                            bool _10932 = _10930 == 0.0f;
                            precise float _10935 = _10905 * _10919;
                            bool _10936 = _10905 == 0.0f;
                            float _10939 = abs(_10888.x);
                            precise float _10940 = _10904 * _10939;
                            bool _10941 = _10939 == 0.0f;
                            precise float _10944 = (-0.0f) - ((_10921 || _10922) ? 0.0f : _10920);
                            precise float _10946 = (-0.0f) - ((_10921 || _10927) ? 0.0f : _10926);
                            precise float _10948 = _10905 * _10925;
                            precise float _10951 = _10905 * _10930;
                            precise float _10954 = (-0.0f) - ((_10921 || _10932) ? 0.0f : _10931);
                            precise float _10956 = (-0.0f) - ((_10921 || _10941) ? 0.0f : _10940);
                            precise float _10958 = _10907 * _10919;
                            bool _10959 = _10907 == 0.0f;
                            precise float _10962 = (-0.0f) - ((_10936 || _10922) ? 0.0f : _10935);
                            precise float _10964 = _10907 * _10925;
                            precise float _10967 = _10785 + mad(_10910, _10702, _10944);
                            precise float _10968 = (-0.0f) - ((_10936 || _10927) ? 0.0f : _10948);
                            precise float _10970 = _10905 * _10939;
                            precise float _10973 = _10785 + mad(_10910, _10702, _10946);
                            precise float _10974 = _10907 * _10930;
                            precise float _10977 = (-0.0f) - ((_10936 || _10932) ? 0.0f : _10951);
                            precise float _10979 = _10785 + mad(_10910, _10702, _10954);
                            precise float _10980 = (-0.0f) - ((_10959 || _10922) ? 0.0f : _10958);
                            precise float _10982 = (-0.0f) - ((_10959 || _10927) ? 0.0f : _10964);
                            precise float _10984 = (-0.0f) - asfloat(heap_ByteAddressBuffer(_10498).Load<uint>((min(((_10537 < _10507) ? 276u : _10537), 2147483584u) >> 2u) * 4 + 0));
                            precise float _10985 = _10984 * _10967;
                            bool _10986 = _10984 == 0.0f;
                            bool _10987 = _10967 == 0.0f;
                            precise float _10990 = _10784 + mad(_10911, _10702, _10962);
                            precise float _10991 = _10967 * _10967;
                            precise float _10993 = _10907 * _10939;
                            precise float _10996 = (-0.0f) - ((_10936 || _10941) ? 0.0f : _10970);
                            precise float _10998 = _10784 + mad(_10911, _10702, _10968);
                            precise float _10999 = _10984 * _10973;
                            bool _11000 = _10973 == 0.0f;
                            precise float _11003 = _10973 * _10973;
                            precise float _11005 = _10785 + mad(_10910, _10702, _10956);
                            precise float _11006 = (-0.0f) - ((_10959 || _10932) ? 0.0f : _10974);
                            precise float _11008 = _10984 * _10979;
                            bool _11009 = _10979 == 0.0f;
                            precise float _11012 = _10784 + mad(_10911, _10702, _10977);
                            precise float _11013 = _10979 * _10979;
                            precise float _11015 = (-0.0f) - ((_10959 || _10941) ? 0.0f : _10993);
                            precise float _11017 = _10784 + mad(_10911, _10702, _10996);
                            precise float _11018 = _10984 * _11005;
                            bool _11019 = _11005 == 0.0f;
                            precise float _11022 = _11005 * _11005;
                            precise float _11024 = _10786 + mad(_10912, _10702, _10980);
                            precise float _11025 = (-0.0f) - asfloat(heap_ByteAddressBuffer(_10498).Load<uint>((min(((_10529 < _10507) ? 272u : _10529), 2147483584u) >> 2u) * 4 + 0));
                            precise float _11028 = _10786 + mad(_10912, _10702, _10982);
                            precise float _11031 = _10786 + mad(_10912, _10702, _11006);
                            precise float _11034 = (-0.0f) - asfloat(heap_ByteAddressBuffer(_10498).Load<uint>((min(((_10545 < _10507) ? 280u : _10545), 2147483584u) >> 2u) * 4 + 0));
                            float _11035 = mad(_11034, _11024, mad(_11025, _10990, (_10986 || _10987) ? 0.0f : _10985));
                            precise float _11037 = _10786 + mad(_10912, _10702, _11015);
                            float _11040 = mad(_11034, _11028, mad(_11025, _10998, (_10986 || _11000) ? 0.0f : _10999));
                            float _11042 = mad(_11034, _11031, mad(_11025, _11012, (_10986 || _11009) ? 0.0f : _11008));
                            float _11044 = mad(_11034, _11037, mad(_11025, _11017, (_10986 || _11019) ? 0.0f : _11018));
                            precise float _11046 = (-0.0f) - _11035;
                            precise float _11048 = (-0.0f) - _11040;
                            precise float _11050 = (-0.0f) - _11042;
                            precise float _11052 = (-0.0f) - _11044;
                            float _11065 = asfloat((_10580 && (_10584 && ((0u != _10636) && (sqrt(mad(_11046, _11035, mad(_11024, _11024, mad(_10990, _10990, _10987 ? 0.0f : _10991)))) < _10918)))) ? 1065353216u : 0u);
                            precise float _11066 = _10604 * _11065;
                            float _11070 = ((_10604 == 0.0f) || (_11065 == 0.0f)) ? 0.0f : _11066;
                            float _11080 = asfloat((_10580 && (_10584 && ((0u != _10643) && (sqrt(mad(_11048, _11040, mad(_11028, _11028, mad(_10998, _10998, _11000 ? 0.0f : _11003)))) < _10918)))) ? 1065353216u : 0u);
                            precise float _11081 = _10590 * _11080;
                            float _11085 = ((_10590 == 0.0f) || (_11080 == 0.0f)) ? 0.0f : _11081;
                            float _11090 = asfloat((_10580 && (_10584 && ((0u != _10648) && (sqrt(mad(_11050, _11042, mad(_11031, _11031, mad(_11012, _11012, _11009 ? 0.0f : _11013)))) < _10918)))) ? 1065353216u : 0u);
                            precise float _11092 = _10621 * _11090;
                            float _11096 = ((_10621 == 0.0f) || (_11090 == 0.0f)) ? 0.0f : _11092;
                            float _11097 = asfloat((_10580 && (_10584 && ((0u != _10641) && (sqrt(mad(_11052, _11044, mad(_11037, _11037, mad(_11017, _11017, _11019 ? 0.0f : _11022)))) < _10918)))) ? 1065353216u : 0u);
                            precise float _11099 = _10625 * _11097;
                            float _11103 = ((_10625 == 0.0f) || (_11097 == 0.0f)) ? 0.0f : _11099;
                            precise float _11105 = mad(_10621, _11090, _11070) + mad(_10625, _11097, _11085);
                            uint _32782;
                            uint _32783;
                            uint _32784;
                            uint _32785;
                            uint _32786;
                            if (9.9999997473787516355514526367188e-05f < _11105)
                            {
                                precise float _11108 = 1.0f / _11105;
                                precise float _11110 = _11108 * _11070;
                                bool _11111 = _11108 == 0.0f;
                                float _11114 = (_11111 || (_11070 == 0.0f)) ? 0.0f : _11110;
                                precise float _11115 = _11108 * _11096;
                                float _11118 = (_11111 || (_11096 == 0.0f)) ? 0.0f : _11115;
                                precise float _11119 = _11108 * _11085;
                                float _11122 = (_11111 || (_11085 == 0.0f)) ? 0.0f : _11119;
                                precise float _11123 = _11108 * _11103;
                                float _11126 = (_11111 || (_11103 == 0.0f)) ? 0.0f : _11123;
                                precise float _11128 = _10656 * _11114;
                                bool _11130 = _11114 == 0.0f;
                                precise float _11133 = _10660 * _11114;
                                _32782 = asuint(mad(float(_10641 & 255u), _11126, mad(float(_10643 & 255u), _11122, mad(float(_10648 & 255u), _11118, ((_10656 == 0.0f) || _11130) ? 0.0f : _11128))));
                                _32783 = asuint(_11126);
                                _32784 = asuint(_11108);
                                _32785 = 0u;
                                _32786 = asuint(mad((_10651 == 0.0f) ? 0.0f : _10664, _11126, mad((_10654 == 0.0f) ? 0.0f : _10675, _11122, mad(_10673, _11118, ((_10660 == 0.0f) || _11130) ? 0.0f : _11133))));
                            }
                            else
                            {
                                _32782 = 1065353216u;
                                _32783 = asuint(_11103);
                                _32784 = asuint(_11105);
                                _32785 = 4294967295u;
                                _32786 = _8311;
                            }
                            _11145 = _32782;
                            _11146 = _32783;
                            _11147 = _32784;
                            _11148 = _32785;
                            _11149 = _32786;
                        }
                        bool _11150 = 4294967295u == _11148;
                        precise float _11153 = 1.0f / abs(_10400);
                        precise float _11156 = (-0.0f) - _1218;
                        _11170 = (0u != (_11150 ? ((_11150 && (abs(asfloat(_11150 ? asuint(mad(_11156, asfloat(_11150 ? asuint(_11153) : _11146), 1.0f)) : _11146)) >= asfloat(_8599))) ? uint(_11150) : 0u) : 0u)) ? 4294967295u : 0u;
                        _11171 = _11145;
                        _11172 = _11147;
                        _11173 = asuint(_10673);
                        _11174 = asuint(_10656);
                        _11175 = asuint(_10660);
                        _11176 = _11149;
                    }
                    uint _11266;
                    uint _11267;
                    if (4294967295u == _11170)
                    {
                        precise float _11180 = 1.0f / abs(asfloat(_8548));
                        float _11181 = asfloat(_8574);
                        precise float _11182 = 0.25f * _11181;
                        bool _11183 = _11181 == 0.0f;
                        precise float _11185 = 1.0f / _1218;
                        float _11186 = asfloat(_8311);
                        precise float _11190 = 1.0f / abs(asfloat(_8571));
                        precise float _11192 = (-0.0f) - abs(_10400);
                        float _11194 = asfloat(_8578);
                        precise float _11198 = 1.0f / abs(asfloat(_8566));
                        bool _11201 = 0.02500000037252902984619140625f > abs(mad(_11192, _11180, 1.0f));
                        float _11202 = asfloat(_8540);
                        bool _11207 = 0.02500000037252902984619140625f > abs(mad(_11192, _11185, 1.0f));
                        bool _11210 = 0.02500000037252902984619140625f > abs(mad(_11192, _11190, 1.0f));
                        bool _11214 = 0.02500000037252902984619140625f > abs(mad(_11192, _11198, 1.0f));
                        uint _32780;
                        uint _32781;
                        if (_11201 ? false : (_11207 ? false : (_11210 ? false : (!_11214))))
                        {
                            _32780 = 0u;
                            _32781 = asuint(mad(0.25f, _11202, mad(0.25f, _11194, mad(0.25f, _11186, _11183 ? 0.0f : _11182))));
                        }
                        else
                        {
                            float _11221 = asfloat(_11207 ? 1065353216u : 0u);
                            float _11222 = asfloat(_11201 ? 1065353216u : 0u);
                            precise float _11223 = _11221 + _11222;
                            float _11224 = asfloat(_11214 ? 1065353216u : 0u);
                            float _11225 = asfloat(_11210 ? 1065353216u : 0u);
                            precise float _11226 = _11224 + _11225;
                            precise float _11227 = _11223 + _11226;
                            precise float _11228 = 1.0f / _11227;
                            precise float _11229 = _11228 * _11222;
                            bool _11230 = _11228 == 0.0f;
                            float _11233 = (_11230 || (_11222 == 0.0f)) ? 0.0f : _11229;
                            precise float _11234 = _11228 * _11221;
                            float _11237 = (_11230 || (_11221 == 0.0f)) ? 0.0f : _11234;
                            precise float _11238 = _11228 * _11225;
                            float _11241 = (_11230 || (_11225 == 0.0f)) ? 0.0f : _11238;
                            precise float _11242 = _11228 * _11224;
                            float _11245 = (_11230 || (_11224 == 0.0f)) ? 0.0f : _11242;
                            precise float _11246 = _11181 * _11233;
                            bool _11247 = _11233 == 0.0f;
                            float _11250 = asfloat(_8586);
                            precise float _11251 = _11250 * _11233;
                            _32780 = asuint(mad(asfloat(_8581), _11245, mad(asfloat(_8582), _11241, mad(asfloat(_8576), _11237, ((_11250 == 0.0f) || _11247) ? 0.0f : _11251))));
                            _32781 = asuint(mad(_11202, _11245, mad(_11194, _11241, mad(_11186, _11237, (_11183 || _11247) ? 0.0f : _11246))));
                        }
                        _11266 = _32780;
                        _11267 = _32781;
                    }
                    else
                    {
                        _11266 = _11171;
                        _11267 = _11176;
                    }
                    uint _11270 = (0.000244140625f <= asfloat(_11267)) ? _11267 : 0u;
                    float _11276 = asfloat(_11270);
                    uint _11291;
                    uint _11292;
                    uint _11293;
                    if (countbits(WaveActiveBallot(!(asfloat(WaveReadLaneAt(_11270, firstbitlow(WaveActiveBallot(true).x))) == _11276)).x) != 0u)
                    {
                        _11291 = 0u;
                        _11292 = 0u;
                        _11293 = 0u;
                    }
                    else
                    {
                        _11291 = _10350;
                        _11292 = uint((0u != _10336) && (0.0f == _11276));
                        _11293 = uint((0u != _10337) && (1.0f == _11276));
                    }
                    precise float _11296 = 0.5f + asfloat(_11266);
                    uint _11305 = uint(_11296);
                    heap_RWTexture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((_9295 >> 2u) * 4 + 0))), NULL_SLOT))[uint2(_641, _620)] = asfloat((((15u < _11305) ? 15u : _11305) << 8u) | uint(mad(255.0f, sqrt(_11276), 0.5f))).xxxx;
                    uint _11337 = asuint(heap_Texture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((_291 >> 2u) * 4 + 0))), NULL_SLOT)).Load(int3(uint2(_640, _621), 0u)).y);
                    precise float _11338 = _9429 - heap_Texture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((_277 >> 2u) * 4 + 0))), NULL_SLOT)).Load(int3(uint2(_640, _621), 0u)).x;
                    uint _11341 = 7u & _11337;
                    precise float _11342 = 1.0f / _11338;
                    uint _11343 = 1u & (_11337 >> 6u);
                    precise float _11347 = _9405 * _11342;
                    float _11350 = (_9440 || (_11342 == 0.0f)) ? 0.0f : _11347;
                    precise float _11353 = (-0.0f) - _11350;
                    float _11354 = ((1u == (3u & _11337)) || ((2u == _11341) || (1u == _11343))) ? _11353 : _11350;
                    uint _11382;
                    uint _11383;
                    uint _11384;
                    if (_8526)
                    {
                        precise float _11356 = 1.0f / abs(_11354);
                        precise float _11357 = (-0.0f) - _1218;
                        float _11358 = mad(_11357, _11356, 1.0f);
                        uint _11359 = asuint(_11358);
                        bool _11361 = 0.0199999995529651641845703125f > abs(_11358);
                        _11382 = _11361 ? ((_11361 && ((_11361 ? ((_11361 ? ((_11361 && (0.0f > _11354)) ? 4294967295u : 0u) : 4294967295u) + uint(_11361 && (0.0f < _11354))) : 4294967295u) != (_11361 ? ((_11361 ? (_634 ? 4294967295u : 0u) : _11359) + uint(_11361 && (0.0f < _616))) : _11359))) ? 4294967295u : 0u) : 4294967295u;
                        _11383 = 0u;
                        _11384 = _8311;
                    }
                    else
                    {
                        _11382 = _11341;
                        _11383 = _11343;
                        _11384 = _11175;
                    }
                    uint _12120;
                    uint _12121;
                    uint _12122;
                    uint _12123;
                    uint _12124;
                    uint _12125;
                    if (_8526)
                    {
                        _12120 = _11382;
                        _12121 = _11383;
                        _12122 = _11172;
                        _12123 = _11173;
                        _12124 = _11174;
                        _12125 = _11384;
                    }
                    else
                    {
                        uint _11402 = asuint(asfloat(table_lists.Load<uint>((_139 >> 2u) * 4 + 0)));
                        uint _11403 = min(_11402, NULL_SLOT);
                        uint _11412 = asuint(asfloat(view_shifts.Load<uint>((min((min(_11402, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                        uint _11413 = 68u + _11412;
                        float _11420 = asfloat(heap_ByteAddressBuffer(_11403).Load<uint>((min(((_11413 < _11412) ? 68u : _11413), 2147483584u) >> 2u) * 4 + 0));
                        uint _11421 = 72u + _11412;
                        float _11428 = asfloat(heap_ByteAddressBuffer(_11403).Load<uint>((min(((_11421 < _11412) ? 72u : _11421), 2147483584u) >> 2u) * 4 + 0));
                        uint _11429 = 76u + _11412;
                        float _11436 = asfloat(heap_ByteAddressBuffer(_11403).Load<uint>((min(((_11429 < _11412) ? 76u : _11429), 2147483584u) >> 2u) * 4 + 0));
                        uint _11437 = 80u + _11412;
                        float _11444 = asfloat(heap_ByteAddressBuffer(_11403).Load<uint>((min(((_11437 < _11412) ? 80u : _11437), 2147483584u) >> 2u) * 4 + 0));
                        uint _11452 = asuint(asfloat(table_lists.Load<uint>((min(((_105 >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                        uint _11453 = min(_11452, NULL_SLOT);
                        uint _11462 = asuint(asfloat(view_shifts.Load<uint>((min((min(_11452, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                        precise float _11476 = 0.5f + float(_621);
                        precise float _11477 = 0.5f + float(_640);
                        float4 _11478 = heap_Texture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((min((((_105 + 256u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0))), NULL_SLOT)).Load(int3(uint2(_640, _621), 0u));
                        precise float _11482 = 1.0f / _11428;
                        uint _11483 = 272u + _11462;
                        uint _11491 = 276u + _11462;
                        uint _11499 = 280u + _11462;
                        precise float _11507 = _11478.x + _11477;
                        precise float _11508 = _11478.y + _11476;
                        precise float _11509 = 1.0f / _11420;
                        precise float _11510 = _11436 * _11507;
                        bool _11511 = _11436 == 0.0f;
                        float _11514 = (_11511 || (_11507 == 0.0f)) ? 0.0f : _11510;
                        precise float _11515 = _11444 * _11508;
                        bool _11516 = _11444 == 0.0f;
                        float _11519 = (_11516 || (_11508 == 0.0f)) ? 0.0f : _11515;
                        float _11520 = mad(_11420, _11514, -0.5f);
                        float _11521 = mad(_11428, _11519, -0.5f);
                        float _11522 = mad(_11514, 2.0f, -1.0f);
                        float _11527 = frac(_11520);
                        float _11529 = (_11527 >= 1.0f) ? 0.999999940395355224609375f : _11527;
                        float _11530 = frac(_11521);
                        float _11532 = (_11530 >= 1.0f) ? 0.999999940395355224609375f : _11530;
                        bool _11534 = abs(mad(_11519, 2.0f, -1.0f)) < 1.0f;
                        precise float _11535 = 1.0f + floor(_11520);
                        precise float _11536 = 1.0f + floor(_11521);
                        bool _11538 = abs(_11522) < 1.0f;
                        precise float _11539 = 1.0f - _11532;
                        precise float _11540 = _11532 * _11529;
                        bool _11541 = _11532 == 0.0f;
                        bool _11542 = _11529 == 0.0f;
                        float _11544 = (_11541 || _11542) ? 0.0f : _11540;
                        precise float _11545 = _11535 * _11509;
                        bool _11546 = _11535 == 0.0f;
                        precise float _11550 = _11536 * _11482;
                        bool _11551 = _11536 == 0.0f;
                        bool _11552 = _11482 == 0.0f;
                        precise float _11555 = _11539 * _11529;
                        bool _11556 = _11539 == 0.0f;
                        float _11558 = (_11556 || _11542) ? 0.0f : _11555;
                        float4 _11562 = heap_Texture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((min((((_105 + 160u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0))), NULL_SLOT)).GatherRed(_61, float2((_11546 || (_11509 == 0.0f)) ? 0.0f : _11545, (_11551 || _11552) ? 0.0f : _11550));
                        uint _11564 = asuint(_11562.x);
                        uint _11566 = asuint(_11562.y);
                        uint _11568 = asuint(_11562.z);
                        uint _11570 = asuint(_11562.w);
                        precise float _11571 = 1.0f - _11529;
                        precise float _11572 = _11539 * _11571;
                        bool _11573 = _11571 == 0.0f;
                        float _11575 = (_11556 || _11573) ? 0.0f : _11572;
                        precise float _11577 = _11571 * _11532;
                        float _11579 = (_11573 || _11541) ? 0.0f : _11577;
                        float _11581 = float(_11570 & 255u);
                        float _11583 = float(_11568 & 255u);
                        float _11585 = float(_11564 & 255u);
                        float _11587 = float(_11566 & 255u);
                        uint _11589 = (_11568 >> 8u) & 15u;
                        precise float _11590 = 0.0039215688593685626983642578125f * _11581;
                        float _11592 = (_11581 == 0.0f) ? 0.0f : _11590;
                        uint _11594 = (_11564 >> 8u) & 15u;
                        uint _11596 = (_11566 >> 8u) & 15u;
                        precise float _11597 = 0.0039215688593685626983642578125f * _11583;
                        float _11599 = (_11583 == 0.0f) ? 0.0f : _11597;
                        uint _11601 = (_11570 >> 8u) & 15u;
                        precise float _11602 = 0.0039215688593685626983642578125f * _11585;
                        float _11604 = (_11585 == 0.0f) ? 0.0f : _11602;
                        precise float _11605 = 0.0039215688593685626983642578125f * _11587;
                        float _11607 = (_11587 == 0.0f) ? 0.0f : _11605;
                        float _11609 = float(_11589 & 255u);
                        precise float _11611 = _11599 * _11599;
                        float _11613 = (_11599 == 0.0f) ? 0.0f : _11611;
                        precise float _11617 = _11604 * _11604;
                        precise float _11624 = _11592 * _11592;
                        float _11626 = (_11592 == 0.0f) ? 0.0f : _11624;
                        precise float _11628 = _11607 * _11607;
                        uint _12096;
                        uint _12097;
                        uint _12098;
                        uint _12099;
                        if (_11534 ? (!_11538) : true)
                        {
                            _12096 = 1065353216u;
                            _12097 = asuint(_11575);
                            _12098 = 4294967295u;
                            _12099 = _8311;
                        }
                        else
                        {
                            precise float _11645 = _11436 * _11535;
                            precise float _11648 = _11444 * _11536;
                            precise float _11651 = _9397 + _9397;
                            precise float _11653 = _11476 + _11476;
                            precise float _11654 = 1.0f - mad(_11444, _11508, _11519);
                            float _11655 = abs(_11354);
                            precise float _11656 = _11655 * _11651;
                            float _11660 = ((_11655 == 0.0f) || (_11651 == 0.0f)) ? 0.0f : _11656;
                            uint _11669 = asuint(asfloat(table_lists.Load<uint>((_169 >> 2u) * 4 + 0)));
                            bool _11671 = (_11669 >> 31u) != 0u;
                            uint _11674 = _11671 ? (_11669 << 4u) : 0u;
                            uint _11675 = min((_11671 ? HEAP_VIEW_SLOT : _11669), NULL_SLOT);
                            uint _11678 = min(_11674, 2147483584u) >> 2u;
                            float3 _11688 = asfloat(uint3(heap_ByteAddressBuffer(_11675).Load<uint>(_11678 * 4 + 0), heap_ByteAddressBuffer(_11675).Load<uint>((_11678 + 1u) * 4 + 0), heap_ByteAddressBuffer(_11675).Load<uint>((_11678 + 2u) * 4 + 0)));
                            uint _11694 = min((_11674 + 16u), 2147483584u) >> 2u;
                            float3 _11704 = asfloat(uint3(heap_ByteAddressBuffer(_11675).Load<uint>(_11694 * 4 + 0), heap_ByteAddressBuffer(_11675).Load<uint>((_11694 + 1u) * 4 + 0), heap_ByteAddressBuffer(_11675).Load<uint>((_11694 + 2u) * 4 + 0)));
                            uint _11710 = min((_11674 + 32u), 2147483584u) >> 2u;
                            float3 _11720 = asfloat(uint3(heap_ByteAddressBuffer(_11675).Load<uint>(_11710 * 4 + 0), heap_ByteAddressBuffer(_11675).Load<uint>((_11710 + 1u) * 4 + 0), heap_ByteAddressBuffer(_11675).Load<uint>((_11710 + 2u) * 4 + 0)));
                            uint _11726 = min((_11674 + 48u), 2147483584u) >> 2u;
                            float3 _11736 = asfloat(uint3(heap_ByteAddressBuffer(_11675).Load<uint>(_11726 * 4 + 0), heap_ByteAddressBuffer(_11675).Load<uint>((_11726 + 1u) * 4 + 0), heap_ByteAddressBuffer(_11675).Load<uint>((_11726 + 2u) * 4 + 0)));
                            float _11737 = _11736.x;
                            float _11738 = _11736.y;
                            float _11739 = _11736.z;
                            uint _11744 = asuint(asfloat(table_lists.Load<uint>((_139 >> 2u) * 4 + 0)));
                            uint _11745 = min(_11744, NULL_SLOT);
                            uint _11754 = asuint(asfloat(view_shifts.Load<uint>((min((min(_11744, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                            uint _11755 = 16u + _11754;
                            uint _11763 = 20u + _11754;
                            uint _11771 = 24u + _11754;
                            uint _11779 = 28u + _11754;
                            uint _11787 = 32u + _11754;
                            uint _11795 = 36u + _11754;
                            uint _11803 = 40u + _11754;
                            uint _11811 = 44u + _11754;
                            uint _11819 = 48u + _11754;
                            precise float _11827 = _11477 + _11477;
                            precise float _11828 = (-0.0f) - _11653;
                            float _11829 = mad(_11828, _11444, 1.0f);
                            float4 _11841 = heap_Texture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((min((((_105 + 224u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0))), NULL_SLOT)).GatherRed(_61, float2((_11511 || _11546) ? 0.0f : _11645, (_11516 || _11551) ? 0.0f : _11648));
                            float _11846 = mad(_11827, _11436, -1.0f);
                            precise float _11848 = _11660 * _11482;
                            float _11851 = ((_11660 == 0.0f) || _11552) ? 0.0f : _11848;
                            float _11857 = mad(_11704.x, _11522, mad(_11704.y, _11654, _11704.z));
                            float _11858 = mad(_11688.x, _11522, mad(_11688.y, _11654, _11688.z));
                            float _11860 = mad(_11720.x, _11522, mad(_11720.y, _11654, _11720.z));
                            precise float _11862 = ((((1065353216u | _8601) & 2147483647u) == 0u) ? asfloat(1065353216u & _8601) : max(1.0f, asfloat(_8601))) * asfloat((_11534 && (_11538 && (0.0f > _11354))) ? 1077936128u : 1099956224u);
                            float _11863 = mad(asfloat(heap_ByteAddressBuffer(_11745).Load<uint>((min(((_11779 < _11754) ? 28u : _11779), 2147483584u) >> 2u) * 4 + 0)), _11846, mad(_11829, asfloat(heap_ByteAddressBuffer(_11745).Load<uint>((min(((_11787 < _11754) ? 32u : _11787), 2147483584u) >> 2u) * 4 + 0)), asfloat(heap_ByteAddressBuffer(_11745).Load<uint>((min(((_11795 < _11754) ? 36u : _11795), 2147483584u) >> 2u) * 4 + 0))));
                            float _11864 = mad(asfloat(heap_ByteAddressBuffer(_11745).Load<uint>((min(((_11755 < _11754) ? 16u : _11755), 2147483584u) >> 2u) * 4 + 0)), _11846, mad(_11829, asfloat(heap_ByteAddressBuffer(_11745).Load<uint>((min(((_11763 < _11754) ? 20u : _11763), 2147483584u) >> 2u) * 4 + 0)), asfloat(heap_ByteAddressBuffer(_11745).Load<uint>((min(((_11771 < _11754) ? 24u : _11771), 2147483584u) >> 2u) * 4 + 0))));
                            float _11865 = mad(asfloat(heap_ByteAddressBuffer(_11745).Load<uint>((min(((_11803 < _11754) ? 40u : _11803), 2147483584u) >> 2u) * 4 + 0)), _11846, mad(_11829, asfloat(heap_ByteAddressBuffer(_11745).Load<uint>((min(((_11811 < _11754) ? 44u : _11811), 2147483584u) >> 2u) * 4 + 0)), asfloat(heap_ByteAddressBuffer(_11745).Load<uint>((min(((_11819 < _11754) ? 48u : _11819), 2147483584u) >> 2u) * 4 + 0))));
                            precise float _11867 = _11862 * _11851;
                            float _11871 = ((_11862 == 0.0f) || (_11851 == 0.0f)) ? 0.0f : _11867;
                            float _11872 = abs(_11841.z);
                            precise float _11873 = _11857 * _11872;
                            bool _11874 = _11857 == 0.0f;
                            bool _11875 = _11872 == 0.0f;
                            float _11878 = abs(_11841.y);
                            precise float _11879 = _11857 * _11878;
                            bool _11880 = _11878 == 0.0f;
                            float _11883 = abs(_11841.w);
                            precise float _11884 = _11857 * _11883;
                            bool _11885 = _11883 == 0.0f;
                            precise float _11888 = _11858 * _11872;
                            bool _11889 = _11858 == 0.0f;
                            float _11892 = abs(_11841.x);
                            precise float _11893 = _11857 * _11892;
                            bool _11894 = _11892 == 0.0f;
                            precise float _11897 = (-0.0f) - ((_11874 || _11875) ? 0.0f : _11873);
                            precise float _11899 = (-0.0f) - ((_11874 || _11880) ? 0.0f : _11879);
                            precise float _11901 = _11858 * _11878;
                            precise float _11904 = _11858 * _11883;
                            precise float _11907 = (-0.0f) - ((_11874 || _11885) ? 0.0f : _11884);
                            precise float _11909 = (-0.0f) - ((_11874 || _11894) ? 0.0f : _11893);
                            precise float _11911 = _11860 * _11872;
                            bool _11912 = _11860 == 0.0f;
                            precise float _11915 = (-0.0f) - ((_11889 || _11875) ? 0.0f : _11888);
                            precise float _11917 = _11860 * _11878;
                            precise float _11920 = _11738 + mad(_11863, _11655, _11897);
                            precise float _11921 = (-0.0f) - ((_11889 || _11880) ? 0.0f : _11901);
                            precise float _11923 = _11858 * _11892;
                            precise float _11926 = _11738 + mad(_11863, _11655, _11899);
                            precise float _11927 = _11860 * _11883;
                            precise float _11930 = (-0.0f) - ((_11889 || _11885) ? 0.0f : _11904);
                            precise float _11932 = _11738 + mad(_11863, _11655, _11907);
                            precise float _11933 = (-0.0f) - ((_11912 || _11875) ? 0.0f : _11911);
                            precise float _11935 = (-0.0f) - ((_11912 || _11880) ? 0.0f : _11917);
                            precise float _11937 = (-0.0f) - asfloat(heap_ByteAddressBuffer(_11453).Load<uint>((min(((_11491 < _11462) ? 276u : _11491), 2147483584u) >> 2u) * 4 + 0));
                            precise float _11938 = _11937 * _11920;
                            bool _11939 = _11937 == 0.0f;
                            bool _11940 = _11920 == 0.0f;
                            precise float _11943 = _11737 + mad(_11864, _11655, _11915);
                            precise float _11944 = _11920 * _11920;
                            precise float _11946 = _11860 * _11892;
                            precise float _11949 = (-0.0f) - ((_11889 || _11894) ? 0.0f : _11923);
                            precise float _11951 = _11737 + mad(_11864, _11655, _11921);
                            precise float _11952 = _11937 * _11926;
                            bool _11953 = _11926 == 0.0f;
                            precise float _11956 = _11926 * _11926;
                            precise float _11958 = _11738 + mad(_11863, _11655, _11909);
                            precise float _11959 = (-0.0f) - ((_11912 || _11885) ? 0.0f : _11927);
                            precise float _11961 = _11937 * _11932;
                            bool _11962 = _11932 == 0.0f;
                            precise float _11965 = _11737 + mad(_11864, _11655, _11930);
                            precise float _11966 = _11932 * _11932;
                            precise float _11968 = (-0.0f) - ((_11912 || _11894) ? 0.0f : _11946);
                            precise float _11970 = _11737 + mad(_11864, _11655, _11949);
                            precise float _11971 = _11937 * _11958;
                            bool _11972 = _11958 == 0.0f;
                            precise float _11975 = _11958 * _11958;
                            precise float _11977 = _11739 + mad(_11865, _11655, _11933);
                            precise float _11978 = (-0.0f) - asfloat(heap_ByteAddressBuffer(_11453).Load<uint>((min(((_11483 < _11462) ? 272u : _11483), 2147483584u) >> 2u) * 4 + 0));
                            precise float _11981 = _11739 + mad(_11865, _11655, _11935);
                            precise float _11984 = _11739 + mad(_11865, _11655, _11959);
                            precise float _11987 = (-0.0f) - asfloat(heap_ByteAddressBuffer(_11453).Load<uint>((min(((_11499 < _11462) ? 280u : _11499), 2147483584u) >> 2u) * 4 + 0));
                            float _11988 = mad(_11987, _11977, mad(_11978, _11943, (_11939 || _11940) ? 0.0f : _11938));
                            precise float _11990 = _11739 + mad(_11865, _11655, _11968);
                            float _11993 = mad(_11987, _11981, mad(_11978, _11951, (_11939 || _11953) ? 0.0f : _11952));
                            float _11995 = mad(_11987, _11984, mad(_11978, _11965, (_11939 || _11962) ? 0.0f : _11961));
                            float _11997 = mad(_11987, _11990, mad(_11978, _11970, (_11939 || _11972) ? 0.0f : _11971));
                            precise float _11999 = (-0.0f) - _11988;
                            precise float _12001 = (-0.0f) - _11993;
                            precise float _12003 = (-0.0f) - _11995;
                            precise float _12005 = (-0.0f) - _11997;
                            float _12018 = asfloat((_11534 && (_11538 && ((0u != _11589) && (sqrt(mad(_11999, _11988, mad(_11977, _11977, mad(_11943, _11943, _11940 ? 0.0f : _11944)))) < _11871)))) ? 1065353216u : 0u);
                            precise float _12019 = _11558 * _12018;
                            float _12023 = ((_11558 == 0.0f) || (_12018 == 0.0f)) ? 0.0f : _12019;
                            float _12033 = asfloat((_11534 && (_11538 && ((0u != _11596) && (sqrt(mad(_12001, _11993, mad(_11981, _11981, mad(_11951, _11951, _11953 ? 0.0f : _11956)))) < _11871)))) ? 1065353216u : 0u);
                            precise float _12034 = _11544 * _12033;
                            float _12038 = ((_11544 == 0.0f) || (_12033 == 0.0f)) ? 0.0f : _12034;
                            float _12043 = asfloat((_11534 && (_11538 && ((0u != _11601) && (sqrt(mad(_12003, _11995, mad(_11984, _11984, mad(_11965, _11965, _11962 ? 0.0f : _11966)))) < _11871)))) ? 1065353216u : 0u);
                            precise float _12045 = _11575 * _12043;
                            float _12049 = ((_11575 == 0.0f) || (_12043 == 0.0f)) ? 0.0f : _12045;
                            float _12050 = asfloat((_11534 && (_11538 && ((0u != _11594) && (sqrt(mad(_12005, _11997, mad(_11990, _11990, mad(_11970, _11970, _11972 ? 0.0f : _11975)))) < _11871)))) ? 1065353216u : 0u);
                            precise float _12052 = _11579 * _12050;
                            float _12056 = ((_11579 == 0.0f) || (_12050 == 0.0f)) ? 0.0f : _12052;
                            precise float _12058 = mad(_11575, _12043, _12023) + mad(_11579, _12050, _12038);
                            uint _32776;
                            uint _32777;
                            uint _32778;
                            uint _32779;
                            if (9.9999997473787516355514526367188e-05f < _12058)
                            {
                                precise float _12060 = 1.0f / _12058;
                                precise float _12061 = _12060 * _12023;
                                bool _12062 = _12060 == 0.0f;
                                float _12065 = (_12062 || (_12023 == 0.0f)) ? 0.0f : _12061;
                                precise float _12066 = _12060 * _12049;
                                float _12069 = (_12062 || (_12049 == 0.0f)) ? 0.0f : _12066;
                                precise float _12070 = _12060 * _12038;
                                float _12073 = (_12062 || (_12038 == 0.0f)) ? 0.0f : _12070;
                                precise float _12074 = _12060 * _12056;
                                float _12077 = (_12062 || (_12056 == 0.0f)) ? 0.0f : _12074;
                                precise float _12079 = _11609 * _12065;
                                bool _12081 = _12065 == 0.0f;
                                precise float _12084 = _11613 * _12065;
                                _32776 = asuint(mad(float(_11594 & 255u), _12077, mad(float(_11596 & 255u), _12073, mad(float(_11601 & 255u), _12069, ((_11609 == 0.0f) || _12081) ? 0.0f : _12079))));
                                _32777 = asuint(_12077);
                                _32778 = 0u;
                                _32779 = asuint(mad((_11604 == 0.0f) ? 0.0f : _11617, _12077, mad((_11607 == 0.0f) ? 0.0f : _11628, _12073, mad(_11626, _12069, ((_11613 == 0.0f) || _12081) ? 0.0f : _12084))));
                            }
                            else
                            {
                                _32776 = 1065353216u;
                                _32777 = asuint(_12056);
                                _32778 = 4294967295u;
                                _32779 = _8311;
                            }
                            _12096 = _32776;
                            _12097 = _32777;
                            _12098 = _32778;
                            _12099 = _32779;
                        }
                        bool _12100 = 4294967295u == _12098;
                        precise float _12103 = 1.0f / abs(_11354);
                        precise float _12106 = (-0.0f) - _1218;
                        _12120 = (0u != (_12100 ? ((_12100 && (abs(asfloat(_12100 ? asuint(mad(_12106, asfloat(_12100 ? asuint(_12103) : _12097), 1.0f)) : _12097)) >= asfloat(_8599))) ? uint(_12100) : 0u) : 0u)) ? 4294967295u : 0u;
                        _12121 = _12096;
                        _12122 = asuint(_11626);
                        _12123 = asuint(_11609);
                        _12124 = asuint(_11613);
                        _12125 = _12099;
                    }
                    uint _12215;
                    uint _12216;
                    if (4294967295u == _12120)
                    {
                        precise float _12129 = 1.0f / abs(asfloat(_8548));
                        float _12130 = asfloat(_8574);
                        precise float _12131 = 0.25f * _12130;
                        bool _12132 = _12130 == 0.0f;
                        precise float _12134 = 1.0f / _1218;
                        float _12135 = asfloat(_8311);
                        precise float _12139 = 1.0f / abs(asfloat(_8571));
                        precise float _12141 = (-0.0f) - abs(_11354);
                        float _12143 = asfloat(_8578);
                        precise float _12147 = 1.0f / abs(asfloat(_8566));
                        bool _12150 = 0.02500000037252902984619140625f > abs(mad(_12141, _12129, 1.0f));
                        float _12151 = asfloat(_8540);
                        bool _12156 = 0.02500000037252902984619140625f > abs(mad(_12141, _12134, 1.0f));
                        bool _12159 = 0.02500000037252902984619140625f > abs(mad(_12141, _12139, 1.0f));
                        bool _12163 = 0.02500000037252902984619140625f > abs(mad(_12141, _12147, 1.0f));
                        uint _32774;
                        uint _32775;
                        if (_12150 ? false : (_12156 ? false : (_12159 ? false : (!_12163))))
                        {
                            _32774 = 0u;
                            _32775 = asuint(mad(0.25f, _12151, mad(0.25f, _12143, mad(0.25f, _12135, _12132 ? 0.0f : _12131))));
                        }
                        else
                        {
                            float _12170 = asfloat(_12156 ? 1065353216u : 0u);
                            float _12171 = asfloat(_12150 ? 1065353216u : 0u);
                            precise float _12172 = _12170 + _12171;
                            float _12173 = asfloat(_12163 ? 1065353216u : 0u);
                            float _12174 = asfloat(_12159 ? 1065353216u : 0u);
                            precise float _12175 = _12173 + _12174;
                            precise float _12176 = _12172 + _12175;
                            precise float _12177 = 1.0f / _12176;
                            precise float _12178 = _12177 * _12171;
                            bool _12179 = _12177 == 0.0f;
                            float _12182 = (_12179 || (_12171 == 0.0f)) ? 0.0f : _12178;
                            precise float _12183 = _12177 * _12170;
                            float _12186 = (_12179 || (_12170 == 0.0f)) ? 0.0f : _12183;
                            precise float _12187 = _12177 * _12174;
                            float _12190 = (_12179 || (_12174 == 0.0f)) ? 0.0f : _12187;
                            precise float _12191 = _12177 * _12173;
                            float _12194 = (_12179 || (_12173 == 0.0f)) ? 0.0f : _12191;
                            precise float _12195 = _12130 * _12182;
                            bool _12196 = _12182 == 0.0f;
                            float _12199 = asfloat(_8586);
                            precise float _12200 = _12199 * _12182;
                            _32774 = asuint(mad(asfloat(_8581), _12194, mad(asfloat(_8582), _12190, mad(asfloat(_8576), _12186, ((_12199 == 0.0f) || _12196) ? 0.0f : _12200))));
                            _32775 = asuint(mad(_12151, _12194, mad(_12143, _12190, mad(_12135, _12186, (_12132 || _12196) ? 0.0f : _12195))));
                        }
                        _12215 = _32774;
                        _12216 = _32775;
                    }
                    else
                    {
                        _12215 = _12121;
                        _12216 = _12125;
                    }
                    uint _12219 = (0.000244140625f <= asfloat(_12216)) ? _12216 : 0u;
                    float _12225 = asfloat(_12219);
                    uint _12240;
                    uint _12241;
                    uint _12242;
                    if (countbits(WaveActiveBallot(!(asfloat(WaveReadLaneAt(_12219, firstbitlow(WaveActiveBallot(true).x))) == _12225)).x) != 0u)
                    {
                        _12240 = 0u;
                        _12241 = 0u;
                        _12242 = 0u;
                    }
                    else
                    {
                        _12240 = _11291;
                        _12241 = uint((0u != _11292) && (0.0f == _12225));
                        _12242 = uint((0u != _11293) && (1.0f == _12225));
                    }
                    precise float _12245 = 0.5f + asfloat(_12215);
                    uint _12254 = uint(_12245);
                    uint _12260 = (((15u < _12254) ? 15u : _12254) << 8u) | uint(mad(255.0f, sqrt(_12225), 0.5f));
                    heap_RWTexture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((_9295 >> 2u) * 4 + 0))), NULL_SLOT))[uint2(_640, _621)] = asfloat(_12260).xxxx;
                    uint _12286 = asuint(heap_Texture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((_291 >> 2u) * 4 + 0))), NULL_SLOT)).Load(int3(uint2(_639, _638), 0u)).y);
                    precise float _12287 = _9429 - heap_Texture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((_277 >> 2u) * 4 + 0))), NULL_SLOT)).Load(int3(uint2(_639, _638), 0u)).x;
                    uint _12290 = 7u & _12286;
                    precise float _12291 = 1.0f / _12287;
                    uint _12292 = 1u & (_12286 >> 6u);
                    precise float _12296 = _9405 * _12291;
                    float _12299 = (_9440 || (_12291 == 0.0f)) ? 0.0f : _12296;
                    precise float _12302 = (-0.0f) - _12299;
                    float _12303 = ((1u == (3u & _12286)) || ((2u == _12290) || (1u == _12292))) ? _12302 : _12299;
                    uint _12331;
                    uint _12332;
                    uint _12333;
                    if (_8526)
                    {
                        precise float _12305 = 1.0f / abs(_12303);
                        precise float _12306 = (-0.0f) - _1218;
                        float _12307 = mad(_12306, _12305, 1.0f);
                        uint _12308 = asuint(_12307);
                        bool _12310 = 0.0199999995529651641845703125f > abs(_12307);
                        _12331 = _12310 ? ((_12310 && ((_12310 ? ((_12310 ? ((_12310 && (0.0f > _12303)) ? 4294967295u : 0u) : 4294967295u) + uint(_12310 && (0.0f < _12303))) : 4294967295u) != (_12310 ? ((_12310 ? (_634 ? 4294967295u : 0u) : _12308) + uint(_12310 && (0.0f < _616))) : _12308))) ? 4294967295u : 0u) : 4294967295u;
                        _12332 = 0u;
                        _12333 = _8311;
                    }
                    else
                    {
                        _12331 = _12290;
                        _12332 = _12292;
                        _12333 = _12124;
                    }
                    uint _13071;
                    uint _13072;
                    uint _13073;
                    uint _13074;
                    uint _13075;
                    uint _13076;
                    if (_8526)
                    {
                        _13071 = _12331;
                        _13072 = _12332;
                        _13073 = _12260;
                        _13074 = _12122;
                        _13075 = _12123;
                        _13076 = _12333;
                    }
                    else
                    {
                        uint _12351 = asuint(asfloat(table_lists.Load<uint>((_139 >> 2u) * 4 + 0)));
                        uint _12352 = min(_12351, NULL_SLOT);
                        uint _12361 = asuint(asfloat(view_shifts.Load<uint>((min((min(_12351, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                        uint _12362 = 68u + _12361;
                        float _12369 = asfloat(heap_ByteAddressBuffer(_12352).Load<uint>((min(((_12362 < _12361) ? 68u : _12362), 2147483584u) >> 2u) * 4 + 0));
                        uint _12370 = 72u + _12361;
                        float _12377 = asfloat(heap_ByteAddressBuffer(_12352).Load<uint>((min(((_12370 < _12361) ? 72u : _12370), 2147483584u) >> 2u) * 4 + 0));
                        uint _12378 = 76u + _12361;
                        float _12385 = asfloat(heap_ByteAddressBuffer(_12352).Load<uint>((min(((_12378 < _12361) ? 76u : _12378), 2147483584u) >> 2u) * 4 + 0));
                        uint _12386 = 80u + _12361;
                        float _12393 = asfloat(heap_ByteAddressBuffer(_12352).Load<uint>((min(((_12386 < _12361) ? 80u : _12386), 2147483584u) >> 2u) * 4 + 0));
                        uint _12401 = asuint(asfloat(table_lists.Load<uint>((min(((_105 >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                        uint _12402 = min(_12401, NULL_SLOT);
                        uint _12411 = asuint(asfloat(view_shifts.Load<uint>((min((min(_12401, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                        precise float _12425 = 0.5f + float(_638);
                        precise float _12426 = 0.5f + float(_639);
                        float4 _12427 = heap_Texture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((min((((_105 + 256u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0))), NULL_SLOT)).Load(int3(uint2(_639, _638), 0u));
                        precise float _12431 = 1.0f / _12377;
                        uint _12432 = 272u + _12411;
                        uint _12440 = 276u + _12411;
                        uint _12448 = 280u + _12411;
                        precise float _12456 = _12427.x + _12426;
                        precise float _12457 = _12427.y + _12425;
                        precise float _12458 = 1.0f / _12369;
                        precise float _12459 = _12385 * _12456;
                        bool _12460 = _12385 == 0.0f;
                        float _12463 = (_12460 || (_12456 == 0.0f)) ? 0.0f : _12459;
                        precise float _12464 = _12393 * _12457;
                        bool _12465 = _12393 == 0.0f;
                        float _12468 = (_12465 || (_12457 == 0.0f)) ? 0.0f : _12464;
                        float _12469 = mad(_12369, _12463, -0.5f);
                        float _12470 = mad(_12377, _12468, -0.5f);
                        float _12471 = mad(_12463, 2.0f, -1.0f);
                        float _12476 = frac(_12469);
                        float _12478 = (_12476 >= 1.0f) ? 0.999999940395355224609375f : _12476;
                        float _12479 = frac(_12470);
                        float _12481 = (_12479 >= 1.0f) ? 0.999999940395355224609375f : _12479;
                        bool _12483 = abs(mad(_12468, 2.0f, -1.0f)) < 1.0f;
                        precise float _12484 = 1.0f + floor(_12469);
                        precise float _12485 = 1.0f + floor(_12470);
                        bool _12487 = abs(_12471) < 1.0f;
                        precise float _12488 = 1.0f - _12481;
                        precise float _12489 = _12481 * _12478;
                        bool _12490 = _12481 == 0.0f;
                        bool _12491 = _12478 == 0.0f;
                        float _12493 = (_12490 || _12491) ? 0.0f : _12489;
                        precise float _12494 = _12484 * _12458;
                        bool _12495 = _12484 == 0.0f;
                        precise float _12499 = _12485 * _12431;
                        bool _12500 = _12485 == 0.0f;
                        bool _12501 = _12431 == 0.0f;
                        precise float _12504 = _12488 * _12478;
                        bool _12505 = _12488 == 0.0f;
                        float _12507 = (_12505 || _12491) ? 0.0f : _12504;
                        float4 _12511 = heap_Texture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((min((((_105 + 160u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0))), NULL_SLOT)).GatherRed(_61, float2((_12495 || (_12458 == 0.0f)) ? 0.0f : _12494, (_12500 || _12501) ? 0.0f : _12499));
                        uint _12513 = asuint(_12511.x);
                        uint _12515 = asuint(_12511.y);
                        uint _12517 = asuint(_12511.z);
                        uint _12519 = asuint(_12511.w);
                        precise float _12520 = 1.0f - _12478;
                        precise float _12521 = _12488 * _12520;
                        bool _12522 = _12520 == 0.0f;
                        float _12524 = (_12505 || _12522) ? 0.0f : _12521;
                        precise float _12526 = _12520 * _12481;
                        float _12528 = (_12522 || _12490) ? 0.0f : _12526;
                        float _12531 = float(_12519 & 255u);
                        float _12533 = float(_12517 & 255u);
                        float _12535 = float(_12513 & 255u);
                        float _12537 = float(_12515 & 255u);
                        uint _12539 = (_12517 >> 8u) & 15u;
                        precise float _12540 = 0.0039215688593685626983642578125f * _12531;
                        float _12542 = (_12531 == 0.0f) ? 0.0f : _12540;
                        uint _12544 = (_12513 >> 8u) & 15u;
                        uint _12546 = (_12515 >> 8u) & 15u;
                        precise float _12547 = 0.0039215688593685626983642578125f * _12533;
                        float _12549 = (_12533 == 0.0f) ? 0.0f : _12547;
                        uint _12551 = (_12519 >> 8u) & 15u;
                        precise float _12552 = 0.0039215688593685626983642578125f * _12535;
                        float _12554 = (_12535 == 0.0f) ? 0.0f : _12552;
                        precise float _12555 = 0.0039215688593685626983642578125f * _12537;
                        float _12557 = (_12537 == 0.0f) ? 0.0f : _12555;
                        float _12559 = float(_12539 & 255u);
                        precise float _12561 = _12549 * _12549;
                        float _12563 = (_12549 == 0.0f) ? 0.0f : _12561;
                        precise float _12567 = _12554 * _12554;
                        precise float _12574 = _12542 * _12542;
                        precise float _12577 = _12557 * _12557;
                        uint _13046;
                        uint _13047;
                        uint _13048;
                        uint _13049;
                        uint _13050;
                        if (_12483 ? (!_12487) : true)
                        {
                            _13046 = 1065353216u;
                            _13047 = asuint(_12524);
                            _13048 = asuint(_12528);
                            _13049 = 4294967295u;
                            _13050 = _8311;
                        }
                        else
                        {
                            precise float _12594 = _12385 * _12484;
                            precise float _12597 = _12393 * _12485;
                            precise float _12600 = _9397 + _9397;
                            precise float _12602 = _12425 + _12425;
                            precise float _12603 = 1.0f - mad(_12393, _12457, _12468);
                            float _12604 = abs(_12303);
                            precise float _12605 = _12604 * _12600;
                            float _12609 = ((_12604 == 0.0f) || (_12600 == 0.0f)) ? 0.0f : _12605;
                            uint _12618 = asuint(asfloat(table_lists.Load<uint>((_169 >> 2u) * 4 + 0)));
                            bool _12620 = (_12618 >> 31u) != 0u;
                            uint _12623 = _12620 ? (_12618 << 4u) : 0u;
                            uint _12624 = min((_12620 ? HEAP_VIEW_SLOT : _12618), NULL_SLOT);
                            uint _12627 = min(_12623, 2147483584u) >> 2u;
                            float3 _12637 = asfloat(uint3(heap_ByteAddressBuffer(_12624).Load<uint>(_12627 * 4 + 0), heap_ByteAddressBuffer(_12624).Load<uint>((_12627 + 1u) * 4 + 0), heap_ByteAddressBuffer(_12624).Load<uint>((_12627 + 2u) * 4 + 0)));
                            uint _12643 = min((_12623 + 16u), 2147483584u) >> 2u;
                            float3 _12653 = asfloat(uint3(heap_ByteAddressBuffer(_12624).Load<uint>(_12643 * 4 + 0), heap_ByteAddressBuffer(_12624).Load<uint>((_12643 + 1u) * 4 + 0), heap_ByteAddressBuffer(_12624).Load<uint>((_12643 + 2u) * 4 + 0)));
                            uint _12659 = min((_12623 + 32u), 2147483584u) >> 2u;
                            float3 _12669 = asfloat(uint3(heap_ByteAddressBuffer(_12624).Load<uint>(_12659 * 4 + 0), heap_ByteAddressBuffer(_12624).Load<uint>((_12659 + 1u) * 4 + 0), heap_ByteAddressBuffer(_12624).Load<uint>((_12659 + 2u) * 4 + 0)));
                            uint _12675 = min((_12623 + 48u), 2147483584u) >> 2u;
                            float3 _12685 = asfloat(uint3(heap_ByteAddressBuffer(_12624).Load<uint>(_12675 * 4 + 0), heap_ByteAddressBuffer(_12624).Load<uint>((_12675 + 1u) * 4 + 0), heap_ByteAddressBuffer(_12624).Load<uint>((_12675 + 2u) * 4 + 0)));
                            float _12686 = _12685.x;
                            float _12687 = _12685.y;
                            float _12688 = _12685.z;
                            uint _12693 = asuint(asfloat(table_lists.Load<uint>((_139 >> 2u) * 4 + 0)));
                            uint _12694 = min(_12693, NULL_SLOT);
                            uint _12703 = asuint(asfloat(view_shifts.Load<uint>((min((min(_12693, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                            uint _12704 = 16u + _12703;
                            uint _12712 = 20u + _12703;
                            uint _12720 = 24u + _12703;
                            uint _12728 = 28u + _12703;
                            uint _12736 = 32u + _12703;
                            uint _12744 = 36u + _12703;
                            uint _12752 = 40u + _12703;
                            uint _12760 = 44u + _12703;
                            uint _12768 = 48u + _12703;
                            precise float _12776 = _12426 + _12426;
                            precise float _12777 = (-0.0f) - _12602;
                            float _12778 = mad(_12777, _12393, 1.0f);
                            float4 _12790 = heap_Texture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((min((((_105 + 224u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0))), NULL_SLOT)).GatherRed(_61, float2((_12460 || _12495) ? 0.0f : _12594, (_12465 || _12500) ? 0.0f : _12597));
                            float _12795 = mad(_12776, _12385, -1.0f);
                            precise float _12797 = _12609 * _12431;
                            float _12800 = ((_12609 == 0.0f) || _12501) ? 0.0f : _12797;
                            float _12806 = mad(_12653.x, _12471, mad(_12653.y, _12603, _12653.z));
                            float _12807 = mad(_12637.x, _12471, mad(_12637.y, _12603, _12637.z));
                            float _12809 = mad(_12669.x, _12471, mad(_12669.y, _12603, _12669.z));
                            precise float _12811 = ((((1065353216u | _8601) & 2147483647u) == 0u) ? asfloat(1065353216u & _8601) : max(1.0f, asfloat(_8601))) * asfloat((_12483 && (_12487 && (0.0f > _12303))) ? 1077936128u : 1099956224u);
                            float _12812 = mad(asfloat(heap_ByteAddressBuffer(_12694).Load<uint>((min(((_12728 < _12703) ? 28u : _12728), 2147483584u) >> 2u) * 4 + 0)), _12795, mad(_12778, asfloat(heap_ByteAddressBuffer(_12694).Load<uint>((min(((_12736 < _12703) ? 32u : _12736), 2147483584u) >> 2u) * 4 + 0)), asfloat(heap_ByteAddressBuffer(_12694).Load<uint>((min(((_12744 < _12703) ? 36u : _12744), 2147483584u) >> 2u) * 4 + 0))));
                            float _12813 = mad(asfloat(heap_ByteAddressBuffer(_12694).Load<uint>((min(((_12704 < _12703) ? 16u : _12704), 2147483584u) >> 2u) * 4 + 0)), _12795, mad(_12778, asfloat(heap_ByteAddressBuffer(_12694).Load<uint>((min(((_12712 < _12703) ? 20u : _12712), 2147483584u) >> 2u) * 4 + 0)), asfloat(heap_ByteAddressBuffer(_12694).Load<uint>((min(((_12720 < _12703) ? 24u : _12720), 2147483584u) >> 2u) * 4 + 0))));
                            float _12814 = mad(asfloat(heap_ByteAddressBuffer(_12694).Load<uint>((min(((_12752 < _12703) ? 40u : _12752), 2147483584u) >> 2u) * 4 + 0)), _12795, mad(_12778, asfloat(heap_ByteAddressBuffer(_12694).Load<uint>((min(((_12760 < _12703) ? 44u : _12760), 2147483584u) >> 2u) * 4 + 0)), asfloat(heap_ByteAddressBuffer(_12694).Load<uint>((min(((_12768 < _12703) ? 48u : _12768), 2147483584u) >> 2u) * 4 + 0))));
                            precise float _12816 = _12811 * _12800;
                            float _12820 = ((_12811 == 0.0f) || (_12800 == 0.0f)) ? 0.0f : _12816;
                            float _12821 = abs(_12790.z);
                            precise float _12822 = _12806 * _12821;
                            bool _12823 = _12806 == 0.0f;
                            bool _12824 = _12821 == 0.0f;
                            float _12827 = abs(_12790.y);
                            precise float _12828 = _12806 * _12827;
                            bool _12829 = _12827 == 0.0f;
                            float _12832 = abs(_12790.w);
                            precise float _12833 = _12806 * _12832;
                            bool _12834 = _12832 == 0.0f;
                            precise float _12837 = _12807 * _12821;
                            bool _12838 = _12807 == 0.0f;
                            float _12841 = abs(_12790.x);
                            precise float _12842 = _12806 * _12841;
                            bool _12843 = _12841 == 0.0f;
                            precise float _12846 = (-0.0f) - ((_12823 || _12824) ? 0.0f : _12822);
                            precise float _12848 = (-0.0f) - ((_12823 || _12829) ? 0.0f : _12828);
                            precise float _12850 = _12807 * _12827;
                            precise float _12853 = _12807 * _12832;
                            precise float _12856 = (-0.0f) - ((_12823 || _12834) ? 0.0f : _12833);
                            precise float _12858 = (-0.0f) - ((_12823 || _12843) ? 0.0f : _12842);
                            precise float _12860 = _12809 * _12821;
                            bool _12861 = _12809 == 0.0f;
                            precise float _12864 = (-0.0f) - ((_12838 || _12824) ? 0.0f : _12837);
                            precise float _12866 = _12809 * _12827;
                            precise float _12869 = _12687 + mad(_12812, _12604, _12846);
                            precise float _12870 = (-0.0f) - ((_12838 || _12829) ? 0.0f : _12850);
                            precise float _12872 = _12807 * _12841;
                            precise float _12875 = _12687 + mad(_12812, _12604, _12848);
                            precise float _12876 = _12809 * _12832;
                            precise float _12879 = (-0.0f) - ((_12838 || _12834) ? 0.0f : _12853);
                            precise float _12881 = _12687 + mad(_12812, _12604, _12856);
                            precise float _12882 = (-0.0f) - ((_12861 || _12824) ? 0.0f : _12860);
                            precise float _12884 = (-0.0f) - ((_12861 || _12829) ? 0.0f : _12866);
                            precise float _12886 = (-0.0f) - asfloat(heap_ByteAddressBuffer(_12402).Load<uint>((min(((_12440 < _12411) ? 276u : _12440), 2147483584u) >> 2u) * 4 + 0));
                            precise float _12887 = _12886 * _12869;
                            bool _12888 = _12886 == 0.0f;
                            bool _12889 = _12869 == 0.0f;
                            precise float _12892 = _12686 + mad(_12813, _12604, _12864);
                            precise float _12893 = _12869 * _12869;
                            precise float _12895 = _12809 * _12841;
                            precise float _12898 = (-0.0f) - ((_12838 || _12843) ? 0.0f : _12872);
                            precise float _12900 = _12686 + mad(_12813, _12604, _12870);
                            precise float _12901 = _12886 * _12875;
                            bool _12902 = _12875 == 0.0f;
                            precise float _12905 = _12875 * _12875;
                            precise float _12907 = _12687 + mad(_12812, _12604, _12858);
                            precise float _12908 = (-0.0f) - ((_12861 || _12834) ? 0.0f : _12876);
                            precise float _12910 = _12886 * _12881;
                            bool _12911 = _12881 == 0.0f;
                            precise float _12914 = _12686 + mad(_12813, _12604, _12879);
                            precise float _12915 = _12881 * _12881;
                            precise float _12917 = (-0.0f) - ((_12861 || _12843) ? 0.0f : _12895);
                            precise float _12919 = _12686 + mad(_12813, _12604, _12898);
                            precise float _12920 = _12886 * _12907;
                            bool _12921 = _12907 == 0.0f;
                            precise float _12924 = _12907 * _12907;
                            precise float _12926 = _12688 + mad(_12814, _12604, _12882);
                            precise float _12927 = (-0.0f) - asfloat(heap_ByteAddressBuffer(_12402).Load<uint>((min(((_12432 < _12411) ? 272u : _12432), 2147483584u) >> 2u) * 4 + 0));
                            precise float _12930 = _12688 + mad(_12814, _12604, _12884);
                            precise float _12933 = _12688 + mad(_12814, _12604, _12908);
                            precise float _12936 = (-0.0f) - asfloat(heap_ByteAddressBuffer(_12402).Load<uint>((min(((_12448 < _12411) ? 280u : _12448), 2147483584u) >> 2u) * 4 + 0));
                            float _12937 = mad(_12936, _12926, mad(_12927, _12892, (_12888 || _12889) ? 0.0f : _12887));
                            precise float _12939 = _12688 + mad(_12814, _12604, _12917);
                            float _12942 = mad(_12936, _12930, mad(_12927, _12900, (_12888 || _12902) ? 0.0f : _12901));
                            float _12944 = mad(_12936, _12933, mad(_12927, _12914, (_12888 || _12911) ? 0.0f : _12910));
                            float _12946 = mad(_12936, _12939, mad(_12927, _12919, (_12888 || _12921) ? 0.0f : _12920));
                            precise float _12948 = (-0.0f) - _12937;
                            precise float _12950 = (-0.0f) - _12942;
                            precise float _12952 = (-0.0f) - _12944;
                            precise float _12954 = (-0.0f) - _12946;
                            float _12967 = asfloat((_12483 && (_12487 && ((0u != _12539) && (sqrt(mad(_12948, _12937, mad(_12926, _12926, mad(_12892, _12892, _12889 ? 0.0f : _12893)))) < _12820)))) ? 1065353216u : 0u);
                            precise float _12968 = _12507 * _12967;
                            float _12972 = ((_12507 == 0.0f) || (_12967 == 0.0f)) ? 0.0f : _12968;
                            float _12982 = asfloat((_12483 && (_12487 && ((0u != _12546) && (sqrt(mad(_12950, _12942, mad(_12930, _12930, mad(_12900, _12900, _12902 ? 0.0f : _12905)))) < _12820)))) ? 1065353216u : 0u);
                            precise float _12983 = _12493 * _12982;
                            float _12987 = ((_12493 == 0.0f) || (_12982 == 0.0f)) ? 0.0f : _12983;
                            float _12992 = asfloat((_12483 && (_12487 && ((0u != _12551) && (sqrt(mad(_12952, _12944, mad(_12933, _12933, mad(_12914, _12914, _12911 ? 0.0f : _12915)))) < _12820)))) ? 1065353216u : 0u);
                            precise float _12994 = _12524 * _12992;
                            float _12998 = ((_12524 == 0.0f) || (_12992 == 0.0f)) ? 0.0f : _12994;
                            float _12999 = asfloat((_12483 && (_12487 && ((0u != _12544) && (sqrt(mad(_12954, _12946, mad(_12939, _12939, mad(_12919, _12919, _12921 ? 0.0f : _12924)))) < _12820)))) ? 1065353216u : 0u);
                            precise float _13001 = _12528 * _12999;
                            float _13005 = ((_12528 == 0.0f) || (_12999 == 0.0f)) ? 0.0f : _13001;
                            uint _13006 = asuint(_13005);
                            precise float _13007 = mad(_12524, _12992, _12972) + mad(_12528, _12999, _12987);
                            uint _32769;
                            uint _32770;
                            uint _32771;
                            uint _32772;
                            uint _32773;
                            if (9.9999997473787516355514526367188e-05f < _13007)
                            {
                                precise float _13010 = 1.0f / _13007;
                                precise float _13012 = _13010 * _12972;
                                bool _13013 = _13010 == 0.0f;
                                float _13016 = (_13013 || (_12972 == 0.0f)) ? 0.0f : _13012;
                                precise float _13017 = _13010 * _12998;
                                float _13020 = (_13013 || (_12998 == 0.0f)) ? 0.0f : _13017;
                                precise float _13021 = _13010 * _12987;
                                float _13024 = (_13013 || (_12987 == 0.0f)) ? 0.0f : _13021;
                                precise float _13025 = _12559 * _13016;
                                bool _13027 = _13016 == 0.0f;
                                precise float _13030 = _12563 * _13016;
                                precise float _13036 = _13010 * _13005;
                                float _13039 = (_13013 || (_13005 == 0.0f)) ? 0.0f : _13036;
                                _32769 = asuint(mad(float(_12544 & 255u), _13039, mad(float(_12546 & 255u), _13024, mad(float(_12551 & 255u), _13020, ((_12559 == 0.0f) || _13027) ? 0.0f : _13025))));
                                _32770 = _13006;
                                _32771 = asuint(_13010);
                                _32772 = 0u;
                                _32773 = asuint(mad((_12554 == 0.0f) ? 0.0f : _12567, _13039, mad((_12557 == 0.0f) ? 0.0f : _12577, _13024, mad((_12542 == 0.0f) ? 0.0f : _12574, _13020, ((_12563 == 0.0f) || _13027) ? 0.0f : _13030))));
                            }
                            else
                            {
                                _32769 = 1065353216u;
                                _32770 = _13006;
                                _32771 = asuint(_13007);
                                _32772 = 4294967295u;
                                _32773 = _8311;
                            }
                            _13046 = _32769;
                            _13047 = _32770;
                            _13048 = _32771;
                            _13049 = _32772;
                            _13050 = _32773;
                        }
                        bool _13051 = 4294967295u == _13049;
                        precise float _13054 = 1.0f / abs(_12303);
                        precise float _13057 = (-0.0f) - _1218;
                        _13071 = (0u != (_13051 ? ((_13051 && (abs(asfloat(_13051 ? asuint(mad(_13057, asfloat(_13051 ? asuint(_13054) : _13047), 1.0f)) : _13047)) >= asfloat(_8599))) ? uint(_13051) : 0u) : 0u)) ? 4294967295u : 0u;
                        _13072 = _13046;
                        _13073 = _13048;
                        _13074 = asuint(_12559);
                        _13075 = asuint(_12563);
                        _13076 = _13050;
                    }
                    uint _13166;
                    uint _13167;
                    if (4294967295u == _13071)
                    {
                        precise float _13080 = 1.0f / abs(asfloat(_8548));
                        float _13081 = asfloat(_8574);
                        precise float _13082 = 0.25f * _13081;
                        bool _13083 = _13081 == 0.0f;
                        precise float _13085 = 1.0f / _1218;
                        float _13086 = asfloat(_8311);
                        precise float _13090 = 1.0f / abs(asfloat(_8571));
                        precise float _13092 = (-0.0f) - abs(_12303);
                        float _13094 = asfloat(_8578);
                        precise float _13098 = 1.0f / abs(asfloat(_8566));
                        bool _13101 = 0.02500000037252902984619140625f > abs(mad(_13092, _13080, 1.0f));
                        float _13102 = asfloat(_8540);
                        bool _13107 = 0.02500000037252902984619140625f > abs(mad(_13092, _13085, 1.0f));
                        bool _13110 = 0.02500000037252902984619140625f > abs(mad(_13092, _13090, 1.0f));
                        bool _13114 = 0.02500000037252902984619140625f > abs(mad(_13092, _13098, 1.0f));
                        uint _32767;
                        uint _32768;
                        if (_13101 ? false : (_13107 ? false : (_13110 ? false : (!_13114))))
                        {
                            _32767 = 0u;
                            _32768 = asuint(mad(0.25f, _13102, mad(0.25f, _13094, mad(0.25f, _13086, _13083 ? 0.0f : _13082))));
                        }
                        else
                        {
                            float _13121 = asfloat(_13107 ? 1065353216u : 0u);
                            float _13122 = asfloat(_13101 ? 1065353216u : 0u);
                            precise float _13123 = _13121 + _13122;
                            float _13124 = asfloat(_13114 ? 1065353216u : 0u);
                            float _13125 = asfloat(_13110 ? 1065353216u : 0u);
                            precise float _13126 = _13124 + _13125;
                            precise float _13127 = _13123 + _13126;
                            precise float _13128 = 1.0f / _13127;
                            precise float _13129 = _13128 * _13122;
                            bool _13130 = _13128 == 0.0f;
                            float _13133 = (_13130 || (_13122 == 0.0f)) ? 0.0f : _13129;
                            precise float _13134 = _13128 * _13121;
                            float _13137 = (_13130 || (_13121 == 0.0f)) ? 0.0f : _13134;
                            precise float _13138 = _13128 * _13125;
                            float _13141 = (_13130 || (_13125 == 0.0f)) ? 0.0f : _13138;
                            precise float _13142 = _13128 * _13124;
                            float _13145 = (_13130 || (_13124 == 0.0f)) ? 0.0f : _13142;
                            precise float _13146 = _13081 * _13133;
                            bool _13147 = _13133 == 0.0f;
                            float _13150 = asfloat(_8586);
                            precise float _13151 = _13150 * _13133;
                            _32767 = asuint(mad(asfloat(_8581), _13145, mad(asfloat(_8582), _13141, mad(asfloat(_8576), _13137, ((_13150 == 0.0f) || _13147) ? 0.0f : _13151))));
                            _32768 = asuint(mad(_13102, _13145, mad(_13094, _13141, mad(_13086, _13137, (_13083 || _13147) ? 0.0f : _13146))));
                        }
                        _13166 = _32767;
                        _13167 = _32768;
                    }
                    else
                    {
                        _13166 = _13072;
                        _13167 = _13076;
                    }
                    uint _13170 = (0.000244140625f <= asfloat(_13167)) ? _13167 : 0u;
                    float _13176 = asfloat(_13170);
                    uint _13191;
                    uint _13192;
                    uint _13193;
                    if (countbits(WaveActiveBallot(!(asfloat(WaveReadLaneAt(_13170, firstbitlow(WaveActiveBallot(true).x))) == _13176)).x) != 0u)
                    {
                        _13191 = 0u;
                        _13192 = 0u;
                        _13193 = 0u;
                    }
                    else
                    {
                        _13191 = _12240;
                        _13192 = uint((0u != _12241) && (0.0f == _13176));
                        _13193 = uint((0u != _12242) && (1.0f == _13176));
                    }
                    precise float _13196 = 0.5f + asfloat(_13166);
                    uint _13205 = uint(_13196);
                    heap_RWTexture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((_9295 >> 2u) * 4 + 0))), NULL_SLOT))[uint2(_639, _638)] = asfloat((((15u < _13205) ? 15u : _13205) << 8u) | uint(mad(255.0f, sqrt(_13176), 0.5f))).xxxx;
                    uint _13237 = asuint(heap_Texture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((_291 >> 2u) * 4 + 0))), NULL_SLOT)).Load(int3(uint2(_637, _632), 0u)).y);
                    precise float _13238 = _9429 - heap_Texture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((_277 >> 2u) * 4 + 0))), NULL_SLOT)).Load(int3(uint2(_637, _632), 0u)).x;
                    uint _13241 = 7u & _13237;
                    precise float _13242 = 1.0f / _13238;
                    uint _13243 = 1u & (_13237 >> 6u);
                    precise float _13247 = _9405 * _13242;
                    float _13250 = (_9440 || (_13242 == 0.0f)) ? 0.0f : _13247;
                    precise float _13253 = (-0.0f) - _13250;
                    float _13254 = ((1u == (3u & _13237)) || ((2u == _13241) || (1u == _13243))) ? _13253 : _13250;
                    uint _13282;
                    uint _13283;
                    uint _13284;
                    if (_8526)
                    {
                        precise float _13256 = 1.0f / abs(_13254);
                        precise float _13257 = (-0.0f) - _1218;
                        float _13258 = mad(_13257, _13256, 1.0f);
                        uint _13259 = asuint(_13258);
                        bool _13261 = 0.0199999995529651641845703125f > abs(_13258);
                        _13282 = _13261 ? ((_13261 && ((_13261 ? ((_13261 ? ((_13261 && (0.0f > _13254)) ? 4294967295u : 0u) : 4294967295u) + uint(_13261 && (0.0f < _13254))) : 4294967295u) != (_13261 ? ((_13261 ? (_634 ? 4294967295u : 0u) : _13259) + uint(_13261 && (0.0f < _616))) : _13259))) ? 4294967295u : 0u) : 4294967295u;
                        _13283 = 0u;
                        _13284 = _8311;
                    }
                    else
                    {
                        _13282 = _13241;
                        _13283 = _13243;
                        _13284 = _13075;
                    }
                    uint _14022;
                    uint _14023;
                    uint _14024;
                    uint _14025;
                    uint _14026;
                    if (_8526)
                    {
                        _14022 = _13282;
                        _14023 = _13283;
                        _14024 = _13073;
                        _14025 = _13074;
                        _14026 = _13284;
                    }
                    else
                    {
                        uint _13302 = asuint(asfloat(table_lists.Load<uint>((_139 >> 2u) * 4 + 0)));
                        uint _13303 = min(_13302, NULL_SLOT);
                        uint _13312 = asuint(asfloat(view_shifts.Load<uint>((min((min(_13302, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                        uint _13313 = 68u + _13312;
                        float _13320 = asfloat(heap_ByteAddressBuffer(_13303).Load<uint>((min(((_13313 < _13312) ? 68u : _13313), 2147483584u) >> 2u) * 4 + 0));
                        uint _13321 = 72u + _13312;
                        float _13328 = asfloat(heap_ByteAddressBuffer(_13303).Load<uint>((min(((_13321 < _13312) ? 72u : _13321), 2147483584u) >> 2u) * 4 + 0));
                        uint _13329 = 76u + _13312;
                        float _13336 = asfloat(heap_ByteAddressBuffer(_13303).Load<uint>((min(((_13329 < _13312) ? 76u : _13329), 2147483584u) >> 2u) * 4 + 0));
                        uint _13337 = 80u + _13312;
                        float _13344 = asfloat(heap_ByteAddressBuffer(_13303).Load<uint>((min(((_13337 < _13312) ? 80u : _13337), 2147483584u) >> 2u) * 4 + 0));
                        uint _13352 = asuint(asfloat(table_lists.Load<uint>((min(((_105 >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                        uint _13353 = min(_13352, NULL_SLOT);
                        uint _13362 = asuint(asfloat(view_shifts.Load<uint>((min((min(_13352, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                        precise float _13376 = 0.5f + float(_632);
                        precise float _13377 = 0.5f + float(_637);
                        float4 _13378 = heap_Texture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((min((((_105 + 256u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0))), NULL_SLOT)).Load(int3(uint2(_637, _632), 0u));
                        precise float _13382 = 1.0f / _13328;
                        uint _13383 = 272u + _13362;
                        uint _13391 = 276u + _13362;
                        uint _13399 = 280u + _13362;
                        precise float _13407 = _13378.x + _13377;
                        precise float _13408 = _13378.y + _13376;
                        precise float _13409 = 1.0f / _13320;
                        precise float _13410 = _13336 * _13407;
                        bool _13411 = _13336 == 0.0f;
                        float _13414 = (_13411 || (_13407 == 0.0f)) ? 0.0f : _13410;
                        precise float _13415 = _13344 * _13408;
                        bool _13416 = _13344 == 0.0f;
                        float _13419 = (_13416 || (_13408 == 0.0f)) ? 0.0f : _13415;
                        float _13420 = mad(_13320, _13414, -0.5f);
                        float _13421 = mad(_13328, _13419, -0.5f);
                        float _13422 = mad(_13414, 2.0f, -1.0f);
                        float _13427 = frac(_13420);
                        float _13429 = (_13427 >= 1.0f) ? 0.999999940395355224609375f : _13427;
                        float _13430 = frac(_13421);
                        float _13432 = (_13430 >= 1.0f) ? 0.999999940395355224609375f : _13430;
                        bool _13434 = abs(mad(_13419, 2.0f, -1.0f)) < 1.0f;
                        precise float _13435 = 1.0f + floor(_13420);
                        precise float _13436 = 1.0f + floor(_13421);
                        bool _13438 = abs(_13422) < 1.0f;
                        precise float _13439 = 1.0f - _13432;
                        precise float _13440 = _13432 * _13429;
                        bool _13441 = _13432 == 0.0f;
                        bool _13442 = _13429 == 0.0f;
                        float _13444 = (_13441 || _13442) ? 0.0f : _13440;
                        precise float _13446 = _13435 * _13409;
                        bool _13447 = _13435 == 0.0f;
                        precise float _13451 = _13436 * _13382;
                        bool _13452 = _13436 == 0.0f;
                        bool _13453 = _13382 == 0.0f;
                        precise float _13456 = _13439 * _13429;
                        bool _13457 = _13439 == 0.0f;
                        float _13459 = (_13457 || _13442) ? 0.0f : _13456;
                        float4 _13463 = heap_Texture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((min((((_105 + 160u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0))), NULL_SLOT)).GatherRed(_61, float2((_13447 || (_13409 == 0.0f)) ? 0.0f : _13446, (_13452 || _13453) ? 0.0f : _13451));
                        uint _13465 = asuint(_13463.x);
                        uint _13467 = asuint(_13463.y);
                        uint _13469 = asuint(_13463.z);
                        uint _13471 = asuint(_13463.w);
                        precise float _13472 = 1.0f - _13429;
                        precise float _13473 = _13439 * _13472;
                        bool _13474 = _13472 == 0.0f;
                        float _13476 = (_13457 || _13474) ? 0.0f : _13473;
                        precise float _13478 = _13472 * _13432;
                        float _13480 = (_13474 || _13441) ? 0.0f : _13478;
                        float _13482 = float(_13471 & 255u);
                        float _13484 = float(_13469 & 255u);
                        float _13486 = float(_13465 & 255u);
                        float _13488 = float(_13467 & 255u);
                        uint _13490 = (_13469 >> 8u) & 15u;
                        precise float _13491 = 0.0039215688593685626983642578125f * _13482;
                        float _13493 = (_13482 == 0.0f) ? 0.0f : _13491;
                        uint _13495 = (_13465 >> 8u) & 15u;
                        uint _13497 = (_13467 >> 8u) & 15u;
                        precise float _13498 = 0.0039215688593685626983642578125f * _13484;
                        float _13500 = (_13484 == 0.0f) ? 0.0f : _13498;
                        uint _13502 = (_13471 >> 8u) & 15u;
                        precise float _13503 = 0.0039215688593685626983642578125f * _13486;
                        float _13505 = (_13486 == 0.0f) ? 0.0f : _13503;
                        precise float _13506 = 0.0039215688593685626983642578125f * _13488;
                        float _13508 = (_13488 == 0.0f) ? 0.0f : _13506;
                        float _13510 = float(_13490 & 255u);
                        precise float _13511 = _13500 * _13500;
                        float _13513 = (_13500 == 0.0f) ? 0.0f : _13511;
                        precise float _13517 = _13505 * _13505;
                        precise float _13524 = _13493 * _13493;
                        float _13526 = (_13493 == 0.0f) ? 0.0f : _13524;
                        precise float _13528 = _13508 * _13508;
                        uint _13997;
                        uint _13998;
                        uint _13999;
                        uint _14000;
                        uint _14001;
                        if (_13434 ? (!_13438) : true)
                        {
                            _13997 = 1065353216u;
                            _13998 = asuint(_13476);
                            _13999 = asuint(_13444);
                            _14000 = 4294967295u;
                            _14001 = _8311;
                        }
                        else
                        {
                            precise float _13545 = _13336 * _13435;
                            precise float _13548 = _13344 * _13436;
                            precise float _13551 = _9397 + _9397;
                            precise float _13553 = _13376 + _13376;
                            precise float _13554 = 1.0f - mad(_13344, _13408, _13419);
                            float _13555 = abs(_13254);
                            precise float _13556 = _13555 * _13551;
                            float _13560 = ((_13555 == 0.0f) || (_13551 == 0.0f)) ? 0.0f : _13556;
                            uint _13569 = asuint(asfloat(table_lists.Load<uint>((_169 >> 2u) * 4 + 0)));
                            bool _13571 = (_13569 >> 31u) != 0u;
                            uint _13574 = _13571 ? (_13569 << 4u) : 0u;
                            uint _13575 = min((_13571 ? HEAP_VIEW_SLOT : _13569), NULL_SLOT);
                            uint _13578 = min(_13574, 2147483584u) >> 2u;
                            float3 _13588 = asfloat(uint3(heap_ByteAddressBuffer(_13575).Load<uint>(_13578 * 4 + 0), heap_ByteAddressBuffer(_13575).Load<uint>((_13578 + 1u) * 4 + 0), heap_ByteAddressBuffer(_13575).Load<uint>((_13578 + 2u) * 4 + 0)));
                            uint _13594 = min((_13574 + 16u), 2147483584u) >> 2u;
                            float3 _13604 = asfloat(uint3(heap_ByteAddressBuffer(_13575).Load<uint>(_13594 * 4 + 0), heap_ByteAddressBuffer(_13575).Load<uint>((_13594 + 1u) * 4 + 0), heap_ByteAddressBuffer(_13575).Load<uint>((_13594 + 2u) * 4 + 0)));
                            uint _13610 = min((_13574 + 32u), 2147483584u) >> 2u;
                            float3 _13620 = asfloat(uint3(heap_ByteAddressBuffer(_13575).Load<uint>(_13610 * 4 + 0), heap_ByteAddressBuffer(_13575).Load<uint>((_13610 + 1u) * 4 + 0), heap_ByteAddressBuffer(_13575).Load<uint>((_13610 + 2u) * 4 + 0)));
                            uint _13626 = min((_13574 + 48u), 2147483584u) >> 2u;
                            float3 _13636 = asfloat(uint3(heap_ByteAddressBuffer(_13575).Load<uint>(_13626 * 4 + 0), heap_ByteAddressBuffer(_13575).Load<uint>((_13626 + 1u) * 4 + 0), heap_ByteAddressBuffer(_13575).Load<uint>((_13626 + 2u) * 4 + 0)));
                            float _13637 = _13636.x;
                            float _13638 = _13636.y;
                            float _13639 = _13636.z;
                            uint _13644 = asuint(asfloat(table_lists.Load<uint>((_139 >> 2u) * 4 + 0)));
                            uint _13645 = min(_13644, NULL_SLOT);
                            uint _13654 = asuint(asfloat(view_shifts.Load<uint>((min((min(_13644, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                            uint _13655 = 16u + _13654;
                            uint _13663 = 20u + _13654;
                            uint _13671 = 24u + _13654;
                            uint _13679 = 28u + _13654;
                            uint _13687 = 32u + _13654;
                            uint _13695 = 36u + _13654;
                            uint _13703 = 40u + _13654;
                            uint _13711 = 44u + _13654;
                            uint _13719 = 48u + _13654;
                            precise float _13727 = _13377 + _13377;
                            precise float _13728 = (-0.0f) - _13553;
                            float _13729 = mad(_13728, _13344, 1.0f);
                            float4 _13741 = heap_Texture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((min((((_105 + 224u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0))), NULL_SLOT)).GatherRed(_61, float2((_13411 || _13447) ? 0.0f : _13545, (_13416 || _13452) ? 0.0f : _13548));
                            float _13746 = mad(_13727, _13336, -1.0f);
                            precise float _13748 = _13560 * _13382;
                            float _13751 = ((_13560 == 0.0f) || _13453) ? 0.0f : _13748;
                            float _13757 = mad(_13604.x, _13422, mad(_13604.y, _13554, _13604.z));
                            float _13758 = mad(_13588.x, _13422, mad(_13588.y, _13554, _13588.z));
                            float _13760 = mad(_13620.x, _13422, mad(_13620.y, _13554, _13620.z));
                            precise float _13762 = ((((1065353216u | _8601) & 2147483647u) == 0u) ? asfloat(1065353216u & _8601) : max(1.0f, asfloat(_8601))) * asfloat((_13434 && (_13438 && (0.0f > _13254))) ? 1077936128u : 1099956224u);
                            float _13763 = mad(asfloat(heap_ByteAddressBuffer(_13645).Load<uint>((min(((_13679 < _13654) ? 28u : _13679), 2147483584u) >> 2u) * 4 + 0)), _13746, mad(_13729, asfloat(heap_ByteAddressBuffer(_13645).Load<uint>((min(((_13687 < _13654) ? 32u : _13687), 2147483584u) >> 2u) * 4 + 0)), asfloat(heap_ByteAddressBuffer(_13645).Load<uint>((min(((_13695 < _13654) ? 36u : _13695), 2147483584u) >> 2u) * 4 + 0))));
                            float _13764 = mad(asfloat(heap_ByteAddressBuffer(_13645).Load<uint>((min(((_13655 < _13654) ? 16u : _13655), 2147483584u) >> 2u) * 4 + 0)), _13746, mad(_13729, asfloat(heap_ByteAddressBuffer(_13645).Load<uint>((min(((_13663 < _13654) ? 20u : _13663), 2147483584u) >> 2u) * 4 + 0)), asfloat(heap_ByteAddressBuffer(_13645).Load<uint>((min(((_13671 < _13654) ? 24u : _13671), 2147483584u) >> 2u) * 4 + 0))));
                            float _13765 = mad(asfloat(heap_ByteAddressBuffer(_13645).Load<uint>((min(((_13703 < _13654) ? 40u : _13703), 2147483584u) >> 2u) * 4 + 0)), _13746, mad(_13729, asfloat(heap_ByteAddressBuffer(_13645).Load<uint>((min(((_13711 < _13654) ? 44u : _13711), 2147483584u) >> 2u) * 4 + 0)), asfloat(heap_ByteAddressBuffer(_13645).Load<uint>((min(((_13719 < _13654) ? 48u : _13719), 2147483584u) >> 2u) * 4 + 0))));
                            precise float _13767 = _13762 * _13751;
                            float _13771 = ((_13762 == 0.0f) || (_13751 == 0.0f)) ? 0.0f : _13767;
                            float _13772 = abs(_13741.z);
                            precise float _13773 = _13757 * _13772;
                            bool _13774 = _13757 == 0.0f;
                            bool _13775 = _13772 == 0.0f;
                            float _13778 = abs(_13741.y);
                            precise float _13779 = _13757 * _13778;
                            bool _13780 = _13778 == 0.0f;
                            float _13783 = abs(_13741.w);
                            precise float _13784 = _13757 * _13783;
                            bool _13785 = _13783 == 0.0f;
                            precise float _13788 = _13758 * _13772;
                            bool _13789 = _13758 == 0.0f;
                            float _13792 = abs(_13741.x);
                            precise float _13793 = _13757 * _13792;
                            bool _13794 = _13792 == 0.0f;
                            precise float _13797 = (-0.0f) - ((_13774 || _13775) ? 0.0f : _13773);
                            precise float _13799 = (-0.0f) - ((_13774 || _13780) ? 0.0f : _13779);
                            precise float _13801 = _13758 * _13778;
                            precise float _13804 = _13758 * _13783;
                            precise float _13807 = (-0.0f) - ((_13774 || _13785) ? 0.0f : _13784);
                            precise float _13809 = (-0.0f) - ((_13774 || _13794) ? 0.0f : _13793);
                            precise float _13811 = _13760 * _13772;
                            bool _13812 = _13760 == 0.0f;
                            precise float _13815 = (-0.0f) - ((_13789 || _13775) ? 0.0f : _13788);
                            precise float _13817 = _13760 * _13778;
                            precise float _13820 = _13638 + mad(_13763, _13555, _13797);
                            precise float _13821 = (-0.0f) - ((_13789 || _13780) ? 0.0f : _13801);
                            precise float _13823 = _13758 * _13792;
                            precise float _13826 = _13638 + mad(_13763, _13555, _13799);
                            precise float _13827 = _13760 * _13783;
                            precise float _13830 = (-0.0f) - ((_13789 || _13785) ? 0.0f : _13804);
                            precise float _13832 = _13638 + mad(_13763, _13555, _13807);
                            precise float _13833 = (-0.0f) - ((_13812 || _13775) ? 0.0f : _13811);
                            precise float _13835 = (-0.0f) - ((_13812 || _13780) ? 0.0f : _13817);
                            precise float _13837 = (-0.0f) - asfloat(heap_ByteAddressBuffer(_13353).Load<uint>((min(((_13391 < _13362) ? 276u : _13391), 2147483584u) >> 2u) * 4 + 0));
                            precise float _13838 = _13837 * _13820;
                            bool _13839 = _13837 == 0.0f;
                            bool _13840 = _13820 == 0.0f;
                            precise float _13843 = _13637 + mad(_13764, _13555, _13815);
                            precise float _13844 = _13820 * _13820;
                            precise float _13846 = _13760 * _13792;
                            precise float _13849 = (-0.0f) - ((_13789 || _13794) ? 0.0f : _13823);
                            precise float _13851 = _13637 + mad(_13764, _13555, _13821);
                            precise float _13852 = _13837 * _13826;
                            bool _13853 = _13826 == 0.0f;
                            precise float _13856 = _13826 * _13826;
                            precise float _13858 = _13638 + mad(_13763, _13555, _13809);
                            precise float _13859 = (-0.0f) - ((_13812 || _13785) ? 0.0f : _13827);
                            precise float _13861 = _13837 * _13832;
                            bool _13862 = _13832 == 0.0f;
                            precise float _13865 = _13637 + mad(_13764, _13555, _13830);
                            precise float _13866 = _13832 * _13832;
                            precise float _13868 = (-0.0f) - ((_13812 || _13794) ? 0.0f : _13846);
                            precise float _13870 = _13637 + mad(_13764, _13555, _13849);
                            precise float _13871 = _13837 * _13858;
                            bool _13872 = _13858 == 0.0f;
                            precise float _13875 = _13858 * _13858;
                            precise float _13877 = _13639 + mad(_13765, _13555, _13833);
                            precise float _13878 = (-0.0f) - asfloat(heap_ByteAddressBuffer(_13353).Load<uint>((min(((_13383 < _13362) ? 272u : _13383), 2147483584u) >> 2u) * 4 + 0));
                            precise float _13881 = _13639 + mad(_13765, _13555, _13835);
                            precise float _13884 = _13639 + mad(_13765, _13555, _13859);
                            precise float _13887 = (-0.0f) - asfloat(heap_ByteAddressBuffer(_13353).Load<uint>((min(((_13399 < _13362) ? 280u : _13399), 2147483584u) >> 2u) * 4 + 0));
                            float _13888 = mad(_13887, _13877, mad(_13878, _13843, (_13839 || _13840) ? 0.0f : _13838));
                            precise float _13890 = _13639 + mad(_13765, _13555, _13868);
                            float _13893 = mad(_13887, _13881, mad(_13878, _13851, (_13839 || _13853) ? 0.0f : _13852));
                            float _13895 = mad(_13887, _13884, mad(_13878, _13865, (_13839 || _13862) ? 0.0f : _13861));
                            float _13897 = mad(_13887, _13890, mad(_13878, _13870, (_13839 || _13872) ? 0.0f : _13871));
                            precise float _13899 = (-0.0f) - _13888;
                            precise float _13901 = (-0.0f) - _13893;
                            precise float _13903 = (-0.0f) - _13895;
                            precise float _13905 = (-0.0f) - _13897;
                            float _13918 = asfloat((_13434 && (_13438 && ((0u != _13490) && (sqrt(mad(_13899, _13888, mad(_13877, _13877, mad(_13843, _13843, _13840 ? 0.0f : _13844)))) < _13771)))) ? 1065353216u : 0u);
                            precise float _13919 = _13459 * _13918;
                            float _13923 = ((_13459 == 0.0f) || (_13918 == 0.0f)) ? 0.0f : _13919;
                            float _13933 = asfloat((_13434 && (_13438 && ((0u != _13497) && (sqrt(mad(_13901, _13893, mad(_13881, _13881, mad(_13851, _13851, _13853 ? 0.0f : _13856)))) < _13771)))) ? 1065353216u : 0u);
                            precise float _13934 = _13444 * _13933;
                            float _13938 = ((_13444 == 0.0f) || (_13933 == 0.0f)) ? 0.0f : _13934;
                            float _13944 = asfloat((_13434 && (_13438 && ((0u != _13502) && (sqrt(mad(_13903, _13895, mad(_13884, _13884, mad(_13865, _13865, _13862 ? 0.0f : _13866)))) < _13771)))) ? 1065353216u : 0u);
                            precise float _13946 = _13476 * _13944;
                            float _13950 = ((_13476 == 0.0f) || (_13944 == 0.0f)) ? 0.0f : _13946;
                            float _13951 = asfloat((_13434 && (_13438 && ((0u != _13495) && (sqrt(mad(_13905, _13897, mad(_13890, _13890, mad(_13870, _13870, _13872 ? 0.0f : _13875)))) < _13771)))) ? 1065353216u : 0u);
                            precise float _13953 = _13480 * _13951;
                            float _13957 = ((_13480 == 0.0f) || (_13951 == 0.0f)) ? 0.0f : _13953;
                            uint _13958 = asuint(_13957);
                            precise float _13959 = mad(_13476, _13944, _13923) + mad(_13480, _13951, _13938);
                            uint _32762;
                            uint _32763;
                            uint _32764;
                            uint _32765;
                            uint _32766;
                            if (9.9999997473787516355514526367188e-05f < _13959)
                            {
                                precise float _13961 = 1.0f / _13959;
                                precise float _13962 = _13961 * _13923;
                                bool _13963 = _13961 == 0.0f;
                                float _13966 = (_13963 || (_13923 == 0.0f)) ? 0.0f : _13962;
                                precise float _13967 = _13961 * _13950;
                                float _13970 = (_13963 || (_13950 == 0.0f)) ? 0.0f : _13967;
                                precise float _13971 = _13961 * _13938;
                                float _13974 = (_13963 || (_13938 == 0.0f)) ? 0.0f : _13971;
                                precise float _13976 = _13961 * _13957;
                                float _13979 = (_13963 || (_13957 == 0.0f)) ? 0.0f : _13976;
                                precise float _13980 = _13510 * _13966;
                                bool _13982 = _13966 == 0.0f;
                                precise float _13985 = _13513 * _13966;
                                _32762 = asuint(mad(float(_13495 & 255u), _13979, mad(float(_13497 & 255u), _13974, mad(float(_13502 & 255u), _13970, ((_13510 == 0.0f) || _13982) ? 0.0f : _13980))));
                                _32763 = _13958;
                                _32764 = asuint(_13974);
                                _32765 = 0u;
                                _32766 = asuint(mad((_13505 == 0.0f) ? 0.0f : _13517, _13979, mad((_13508 == 0.0f) ? 0.0f : _13528, _13974, mad(_13526, _13970, ((_13513 == 0.0f) || _13982) ? 0.0f : _13985))));
                            }
                            else
                            {
                                _32762 = 1065353216u;
                                _32763 = _13958;
                                _32764 = asuint(_13938);
                                _32765 = 4294967295u;
                                _32766 = _8311;
                            }
                            _13997 = _32762;
                            _13998 = _32763;
                            _13999 = _32764;
                            _14000 = _32765;
                            _14001 = _32766;
                        }
                        bool _14002 = 4294967295u == _14000;
                        precise float _14005 = 1.0f / abs(_13254);
                        precise float _14008 = (-0.0f) - _1218;
                        _14022 = (0u != (_14002 ? ((_14002 && (abs(asfloat(_14002 ? asuint(mad(_14008, asfloat(_14002 ? asuint(_14005) : _13998), 1.0f)) : _13999)) >= asfloat(_8599))) ? uint(_14002) : 0u) : 0u)) ? 4294967295u : 0u;
                        _14023 = _13997;
                        _14024 = asuint(_13526);
                        _14025 = asuint(_13513);
                        _14026 = _14001;
                    }
                    uint _14116;
                    uint _14117;
                    if (4294967295u == _14022)
                    {
                        precise float _14030 = 1.0f / abs(asfloat(_8548));
                        float _14031 = asfloat(_8574);
                        precise float _14032 = 0.25f * _14031;
                        bool _14033 = _14031 == 0.0f;
                        precise float _14035 = 1.0f / _1218;
                        float _14036 = asfloat(_8311);
                        precise float _14040 = 1.0f / abs(asfloat(_8571));
                        precise float _14042 = (-0.0f) - abs(_13254);
                        float _14044 = asfloat(_8578);
                        precise float _14048 = 1.0f / abs(asfloat(_8566));
                        bool _14051 = 0.02500000037252902984619140625f > abs(mad(_14042, _14030, 1.0f));
                        float _14052 = asfloat(_8540);
                        bool _14057 = 0.02500000037252902984619140625f > abs(mad(_14042, _14035, 1.0f));
                        bool _14060 = 0.02500000037252902984619140625f > abs(mad(_14042, _14040, 1.0f));
                        bool _14064 = 0.02500000037252902984619140625f > abs(mad(_14042, _14048, 1.0f));
                        uint _32760;
                        uint _32761;
                        if (_14051 ? false : (_14057 ? false : (_14060 ? false : (!_14064))))
                        {
                            _32760 = 0u;
                            _32761 = asuint(mad(0.25f, _14052, mad(0.25f, _14044, mad(0.25f, _14036, _14033 ? 0.0f : _14032))));
                        }
                        else
                        {
                            float _14071 = asfloat(_14057 ? 1065353216u : 0u);
                            float _14072 = asfloat(_14051 ? 1065353216u : 0u);
                            precise float _14073 = _14071 + _14072;
                            float _14074 = asfloat(_14064 ? 1065353216u : 0u);
                            float _14075 = asfloat(_14060 ? 1065353216u : 0u);
                            precise float _14076 = _14074 + _14075;
                            precise float _14077 = _14073 + _14076;
                            precise float _14078 = 1.0f / _14077;
                            precise float _14079 = _14078 * _14072;
                            bool _14080 = _14078 == 0.0f;
                            float _14083 = (_14080 || (_14072 == 0.0f)) ? 0.0f : _14079;
                            precise float _14084 = _14078 * _14071;
                            float _14087 = (_14080 || (_14071 == 0.0f)) ? 0.0f : _14084;
                            precise float _14088 = _14078 * _14074;
                            float _14091 = (_14080 || (_14074 == 0.0f)) ? 0.0f : _14088;
                            precise float _14092 = _14031 * _14083;
                            bool _14093 = _14083 == 0.0f;
                            float _14096 = asfloat(_8586);
                            precise float _14097 = _14096 * _14083;
                            precise float _14101 = _14078 * _14075;
                            float _14104 = (_14080 || (_14075 == 0.0f)) ? 0.0f : _14101;
                            _32760 = asuint(mad(asfloat(_8581), _14091, mad(asfloat(_8582), _14104, mad(asfloat(_8576), _14087, ((_14096 == 0.0f) || _14093) ? 0.0f : _14097))));
                            _32761 = asuint(mad(_14052, _14091, mad(_14044, _14104, mad(_14036, _14087, (_14033 || _14093) ? 0.0f : _14092))));
                        }
                        _14116 = _32760;
                        _14117 = _32761;
                    }
                    else
                    {
                        _14116 = _14023;
                        _14117 = _14026;
                    }
                    uint _14120 = (0.000244140625f <= asfloat(_14117)) ? _14117 : 0u;
                    float _14126 = asfloat(_14120);
                    uint _14141;
                    uint _14142;
                    uint _14143;
                    if (countbits(WaveActiveBallot(!(asfloat(WaveReadLaneAt(_14120, firstbitlow(WaveActiveBallot(true).x))) == _14126)).x) != 0u)
                    {
                        _14141 = 0u;
                        _14142 = 0u;
                        _14143 = 0u;
                    }
                    else
                    {
                        _14141 = _13191;
                        _14142 = uint((0u != _13192) && (0.0f == _14126));
                        _14143 = uint((0u != _13193) && (1.0f == _14126));
                    }
                    precise float _14146 = 0.5f + asfloat(_14116);
                    uint _14155 = uint(_14146);
                    heap_RWTexture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((_9295 >> 2u) * 4 + 0))), NULL_SLOT))[uint2(_637, _632)] = asfloat((((15u < _14155) ? 15u : _14155) << 8u) | uint(mad(255.0f, sqrt(_14126), 0.5f))).xxxx;
                    uint _14187 = asuint(heap_Texture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((_291 >> 2u) * 4 + 0))), NULL_SLOT)).Load(int3(uint2(_636, _631), 0u)).y);
                    precise float _14188 = _9429 - heap_Texture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((_277 >> 2u) * 4 + 0))), NULL_SLOT)).Load(int3(uint2(_636, _631), 0u)).x;
                    uint _14191 = 7u & _14187;
                    precise float _14192 = 1.0f / _14188;
                    uint _14193 = 1u & (_14187 >> 6u);
                    precise float _14197 = _9405 * _14192;
                    float _14200 = (_9440 || (_14192 == 0.0f)) ? 0.0f : _14197;
                    precise float _14203 = (-0.0f) - _14200;
                    float _14204 = ((1u == (3u & _14187)) || ((2u == _14191) || (1u == _14193))) ? _14203 : _14200;
                    uint _14232;
                    uint _14233;
                    uint _14234;
                    if (_8526)
                    {
                        precise float _14206 = 1.0f / abs(_14204);
                        precise float _14207 = (-0.0f) - _1218;
                        float _14208 = mad(_14207, _14206, 1.0f);
                        uint _14209 = asuint(_14208);
                        bool _14211 = 0.0199999995529651641845703125f > abs(_14208);
                        _14232 = _14211 ? ((_14211 && ((_14211 ? ((_14211 ? ((_14211 && (0.0f > _14204)) ? 4294967295u : 0u) : 4294967295u) + uint(_14211 && (0.0f < _14204))) : 4294967295u) != (_14211 ? ((_14211 ? (_634 ? 4294967295u : 0u) : _14209) + uint(_14211 && (0.0f < _616))) : _14209))) ? 4294967295u : 0u) : 4294967295u;
                        _14233 = 0u;
                        _14234 = _8311;
                    }
                    else
                    {
                        _14232 = _14191;
                        _14233 = _14193;
                        _14234 = _14025;
                    }
                    uint _14967;
                    uint _14968;
                    uint _14969;
                    uint _14970;
                    if (_8526)
                    {
                        _14967 = _14232;
                        _14968 = _14233;
                        _14969 = _14024;
                        _14970 = _14234;
                    }
                    else
                    {
                        uint _14252 = asuint(asfloat(table_lists.Load<uint>((_139 >> 2u) * 4 + 0)));
                        uint _14253 = min(_14252, NULL_SLOT);
                        uint _14262 = asuint(asfloat(view_shifts.Load<uint>((min((min(_14252, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                        uint _14263 = 68u + _14262;
                        float _14270 = asfloat(heap_ByteAddressBuffer(_14253).Load<uint>((min(((_14263 < _14262) ? 68u : _14263), 2147483584u) >> 2u) * 4 + 0));
                        uint _14271 = 72u + _14262;
                        float _14278 = asfloat(heap_ByteAddressBuffer(_14253).Load<uint>((min(((_14271 < _14262) ? 72u : _14271), 2147483584u) >> 2u) * 4 + 0));
                        uint _14279 = 76u + _14262;
                        float _14286 = asfloat(heap_ByteAddressBuffer(_14253).Load<uint>((min(((_14279 < _14262) ? 76u : _14279), 2147483584u) >> 2u) * 4 + 0));
                        uint _14287 = 80u + _14262;
                        float _14294 = asfloat(heap_ByteAddressBuffer(_14253).Load<uint>((min(((_14287 < _14262) ? 80u : _14287), 2147483584u) >> 2u) * 4 + 0));
                        uint _14302 = asuint(asfloat(table_lists.Load<uint>((min(((_105 >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                        uint _14303 = min(_14302, NULL_SLOT);
                        uint _14312 = asuint(asfloat(view_shifts.Load<uint>((min((min(_14302, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                        precise float _14326 = 0.5f + float(_631);
                        precise float _14327 = 0.5f + float(_636);
                        float4 _14328 = heap_Texture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((min((((_105 + 256u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0))), NULL_SLOT)).Load(int3(uint2(_636, _631), 0u));
                        precise float _14332 = 1.0f / _14270;
                        uint _14333 = 272u + _14312;
                        uint _14341 = 276u + _14312;
                        uint _14349 = 280u + _14312;
                        precise float _14357 = 1.0f / _14278;
                        precise float _14358 = _14328.x + _14327;
                        precise float _14359 = _14328.y + _14326;
                        precise float _14360 = _14286 * _14358;
                        bool _14361 = _14286 == 0.0f;
                        float _14364 = (_14361 || (_14358 == 0.0f)) ? 0.0f : _14360;
                        precise float _14365 = _14294 * _14359;
                        bool _14366 = _14294 == 0.0f;
                        float _14369 = (_14366 || (_14359 == 0.0f)) ? 0.0f : _14365;
                        float _14370 = mad(_14270, _14364, -0.5f);
                        float _14371 = mad(_14278, _14369, -0.5f);
                        float _14372 = mad(_14364, 2.0f, -1.0f);
                        float _14377 = frac(_14370);
                        float _14379 = (_14377 >= 1.0f) ? 0.999999940395355224609375f : _14377;
                        float _14380 = frac(_14371);
                        float _14382 = (_14380 >= 1.0f) ? 0.999999940395355224609375f : _14380;
                        bool _14384 = abs(mad(_14369, 2.0f, -1.0f)) < 1.0f;
                        precise float _14385 = 1.0f + floor(_14370);
                        precise float _14386 = 1.0f + floor(_14371);
                        bool _14388 = abs(_14372) < 1.0f;
                        precise float _14389 = _14385 * _14332;
                        bool _14390 = _14385 == 0.0f;
                        precise float _14394 = _14386 * _14357;
                        bool _14395 = _14386 == 0.0f;
                        bool _14396 = _14357 == 0.0f;
                        precise float _14399 = 1.0f - _14382;
                        precise float _14400 = 1.0f - _14379;
                        float4 _14404 = heap_Texture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((min((((_105 + 160u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0))), NULL_SLOT)).GatherRed(_61, float2((_14390 || (_14332 == 0.0f)) ? 0.0f : _14389, (_14395 || _14396) ? 0.0f : _14394));
                        uint _14406 = asuint(_14404.x);
                        uint _14408 = asuint(_14404.y);
                        uint _14410 = asuint(_14404.z);
                        uint _14412 = asuint(_14404.w);
                        precise float _14413 = _14382 * _14379;
                        bool _14414 = _14382 == 0.0f;
                        bool _14415 = _14379 == 0.0f;
                        float _14417 = (_14414 || _14415) ? 0.0f : _14413;
                        precise float _14418 = _14399 * _14400;
                        bool _14419 = _14399 == 0.0f;
                        bool _14420 = _14400 == 0.0f;
                        float _14422 = (_14419 || _14420) ? 0.0f : _14418;
                        precise float _14424 = _14399 * _14379;
                        float _14426 = (_14419 || _14415) ? 0.0f : _14424;
                        precise float _14427 = _14400 * _14382;
                        float _14429 = (_14420 || _14414) ? 0.0f : _14427;
                        float _14431 = float(_14412 & 255u);
                        float _14433 = float(_14410 & 255u);
                        float _14435 = float(_14406 & 255u);
                        float _14437 = float(_14408 & 255u);
                        uint _14439 = (_14410 >> 8u) & 15u;
                        precise float _14440 = 0.0039215688593685626983642578125f * _14431;
                        float _14442 = (_14431 == 0.0f) ? 0.0f : _14440;
                        uint _14444 = (_14406 >> 8u) & 15u;
                        uint _14446 = (_14408 >> 8u) & 15u;
                        precise float _14447 = 0.0039215688593685626983642578125f * _14433;
                        float _14449 = (_14433 == 0.0f) ? 0.0f : _14447;
                        uint _14451 = (_14412 >> 8u) & 15u;
                        precise float _14452 = 0.0039215688593685626983642578125f * _14435;
                        float _14454 = (_14435 == 0.0f) ? 0.0f : _14452;
                        precise float _14455 = 0.0039215688593685626983642578125f * _14437;
                        float _14457 = (_14437 == 0.0f) ? 0.0f : _14455;
                        float _14459 = float(_14439 & 255u);
                        precise float _14461 = _14449 * _14449;
                        float _14463 = (_14449 == 0.0f) ? 0.0f : _14461;
                        precise float _14466 = _14454 * _14454;
                        precise float _14473 = _14442 * _14442;
                        precise float _14476 = _14457 * _14457;
                        uint _14943;
                        uint _14944;
                        uint _14945;
                        uint _14946;
                        if (_14384 ? (!_14388) : true)
                        {
                            _14943 = 1065353216u;
                            _14944 = asuint(_14422);
                            _14945 = 4294967295u;
                            _14946 = _8311;
                        }
                        else
                        {
                            precise float _14493 = _14286 * _14385;
                            precise float _14496 = _14294 * _14386;
                            precise float _14499 = _9397 + _9397;
                            precise float _14501 = _14326 + _14326;
                            precise float _14502 = 1.0f - mad(_14294, _14359, _14369);
                            float _14503 = abs(_14204);
                            precise float _14504 = _14503 * _14499;
                            float _14508 = ((_14503 == 0.0f) || (_14499 == 0.0f)) ? 0.0f : _14504;
                            uint _14517 = asuint(asfloat(table_lists.Load<uint>((_169 >> 2u) * 4 + 0)));
                            bool _14519 = (_14517 >> 31u) != 0u;
                            uint _14522 = _14519 ? (_14517 << 4u) : 0u;
                            uint _14523 = min((_14519 ? HEAP_VIEW_SLOT : _14517), NULL_SLOT);
                            uint _14526 = min(_14522, 2147483584u) >> 2u;
                            float3 _14536 = asfloat(uint3(heap_ByteAddressBuffer(_14523).Load<uint>(_14526 * 4 + 0), heap_ByteAddressBuffer(_14523).Load<uint>((_14526 + 1u) * 4 + 0), heap_ByteAddressBuffer(_14523).Load<uint>((_14526 + 2u) * 4 + 0)));
                            uint _14542 = min((_14522 + 16u), 2147483584u) >> 2u;
                            float3 _14552 = asfloat(uint3(heap_ByteAddressBuffer(_14523).Load<uint>(_14542 * 4 + 0), heap_ByteAddressBuffer(_14523).Load<uint>((_14542 + 1u) * 4 + 0), heap_ByteAddressBuffer(_14523).Load<uint>((_14542 + 2u) * 4 + 0)));
                            uint _14558 = min((_14522 + 32u), 2147483584u) >> 2u;
                            float3 _14568 = asfloat(uint3(heap_ByteAddressBuffer(_14523).Load<uint>(_14558 * 4 + 0), heap_ByteAddressBuffer(_14523).Load<uint>((_14558 + 1u) * 4 + 0), heap_ByteAddressBuffer(_14523).Load<uint>((_14558 + 2u) * 4 + 0)));
                            uint _14574 = min((_14522 + 48u), 2147483584u) >> 2u;
                            float3 _14584 = asfloat(uint3(heap_ByteAddressBuffer(_14523).Load<uint>(_14574 * 4 + 0), heap_ByteAddressBuffer(_14523).Load<uint>((_14574 + 1u) * 4 + 0), heap_ByteAddressBuffer(_14523).Load<uint>((_14574 + 2u) * 4 + 0)));
                            float _14585 = _14584.x;
                            float _14586 = _14584.y;
                            float _14587 = _14584.z;
                            uint _14592 = asuint(asfloat(table_lists.Load<uint>((_139 >> 2u) * 4 + 0)));
                            uint _14593 = min(_14592, NULL_SLOT);
                            uint _14602 = asuint(asfloat(view_shifts.Load<uint>((min((min(_14592, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                            uint _14603 = 16u + _14602;
                            uint _14611 = 20u + _14602;
                            uint _14619 = 24u + _14602;
                            uint _14627 = 28u + _14602;
                            uint _14635 = 32u + _14602;
                            uint _14643 = 36u + _14602;
                            uint _14651 = 40u + _14602;
                            uint _14659 = 44u + _14602;
                            uint _14667 = 48u + _14602;
                            precise float _14675 = _14327 + _14327;
                            precise float _14676 = (-0.0f) - _14501;
                            float _14677 = mad(_14676, _14294, 1.0f);
                            float4 _14689 = heap_Texture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((min((((_105 + 224u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0))), NULL_SLOT)).GatherRed(_61, float2((_14361 || _14390) ? 0.0f : _14493, (_14366 || _14395) ? 0.0f : _14496));
                            float _14694 = mad(_14675, _14286, -1.0f);
                            precise float _14696 = _14508 * _14357;
                            float _14699 = ((_14508 == 0.0f) || _14396) ? 0.0f : _14696;
                            float _14705 = mad(_14552.x, _14372, mad(_14552.y, _14502, _14552.z));
                            float _14706 = mad(_14536.x, _14372, mad(_14536.y, _14502, _14536.z));
                            float _14708 = mad(_14568.x, _14372, mad(_14568.y, _14502, _14568.z));
                            precise float _14710 = ((((1065353216u | _8601) & 2147483647u) == 0u) ? asfloat(1065353216u & _8601) : max(1.0f, asfloat(_8601))) * asfloat((_14384 && (_14388 && (0.0f > _14204))) ? 1077936128u : 1099956224u);
                            float _14711 = mad(asfloat(heap_ByteAddressBuffer(_14593).Load<uint>((min(((_14627 < _14602) ? 28u : _14627), 2147483584u) >> 2u) * 4 + 0)), _14694, mad(_14677, asfloat(heap_ByteAddressBuffer(_14593).Load<uint>((min(((_14635 < _14602) ? 32u : _14635), 2147483584u) >> 2u) * 4 + 0)), asfloat(heap_ByteAddressBuffer(_14593).Load<uint>((min(((_14643 < _14602) ? 36u : _14643), 2147483584u) >> 2u) * 4 + 0))));
                            float _14712 = mad(asfloat(heap_ByteAddressBuffer(_14593).Load<uint>((min(((_14603 < _14602) ? 16u : _14603), 2147483584u) >> 2u) * 4 + 0)), _14694, mad(_14677, asfloat(heap_ByteAddressBuffer(_14593).Load<uint>((min(((_14611 < _14602) ? 20u : _14611), 2147483584u) >> 2u) * 4 + 0)), asfloat(heap_ByteAddressBuffer(_14593).Load<uint>((min(((_14619 < _14602) ? 24u : _14619), 2147483584u) >> 2u) * 4 + 0))));
                            float _14713 = mad(asfloat(heap_ByteAddressBuffer(_14593).Load<uint>((min(((_14651 < _14602) ? 40u : _14651), 2147483584u) >> 2u) * 4 + 0)), _14694, mad(_14677, asfloat(heap_ByteAddressBuffer(_14593).Load<uint>((min(((_14659 < _14602) ? 44u : _14659), 2147483584u) >> 2u) * 4 + 0)), asfloat(heap_ByteAddressBuffer(_14593).Load<uint>((min(((_14667 < _14602) ? 48u : _14667), 2147483584u) >> 2u) * 4 + 0))));
                            precise float _14715 = _14710 * _14699;
                            float _14719 = ((_14710 == 0.0f) || (_14699 == 0.0f)) ? 0.0f : _14715;
                            float _14720 = abs(_14689.z);
                            precise float _14721 = _14705 * _14720;
                            bool _14722 = _14705 == 0.0f;
                            bool _14723 = _14720 == 0.0f;
                            float _14726 = abs(_14689.y);
                            precise float _14727 = _14705 * _14726;
                            bool _14728 = _14726 == 0.0f;
                            float _14731 = abs(_14689.w);
                            precise float _14732 = _14705 * _14731;
                            bool _14733 = _14731 == 0.0f;
                            precise float _14736 = _14706 * _14720;
                            bool _14737 = _14706 == 0.0f;
                            float _14740 = abs(_14689.x);
                            precise float _14741 = _14705 * _14740;
                            bool _14742 = _14740 == 0.0f;
                            precise float _14745 = (-0.0f) - ((_14722 || _14723) ? 0.0f : _14721);
                            precise float _14747 = (-0.0f) - ((_14722 || _14728) ? 0.0f : _14727);
                            precise float _14749 = _14706 * _14726;
                            precise float _14752 = _14706 * _14731;
                            precise float _14755 = (-0.0f) - ((_14722 || _14733) ? 0.0f : _14732);
                            precise float _14757 = (-0.0f) - ((_14722 || _14742) ? 0.0f : _14741);
                            precise float _14759 = _14708 * _14720;
                            bool _14760 = _14708 == 0.0f;
                            precise float _14763 = (-0.0f) - ((_14737 || _14723) ? 0.0f : _14736);
                            precise float _14765 = _14708 * _14726;
                            precise float _14768 = _14586 + mad(_14711, _14503, _14745);
                            precise float _14769 = (-0.0f) - ((_14737 || _14728) ? 0.0f : _14749);
                            precise float _14771 = _14706 * _14740;
                            precise float _14774 = _14586 + mad(_14711, _14503, _14747);
                            precise float _14775 = _14708 * _14731;
                            precise float _14778 = (-0.0f) - ((_14737 || _14733) ? 0.0f : _14752);
                            precise float _14780 = _14586 + mad(_14711, _14503, _14755);
                            precise float _14781 = (-0.0f) - ((_14760 || _14723) ? 0.0f : _14759);
                            precise float _14783 = (-0.0f) - ((_14760 || _14728) ? 0.0f : _14765);
                            precise float _14785 = (-0.0f) - asfloat(heap_ByteAddressBuffer(_14303).Load<uint>((min(((_14341 < _14312) ? 276u : _14341), 2147483584u) >> 2u) * 4 + 0));
                            precise float _14786 = _14785 * _14768;
                            bool _14787 = _14785 == 0.0f;
                            bool _14788 = _14768 == 0.0f;
                            precise float _14791 = _14585 + mad(_14712, _14503, _14763);
                            precise float _14792 = _14768 * _14768;
                            precise float _14794 = _14708 * _14740;
                            precise float _14797 = (-0.0f) - ((_14737 || _14742) ? 0.0f : _14771);
                            precise float _14799 = _14585 + mad(_14712, _14503, _14769);
                            precise float _14800 = _14785 * _14774;
                            bool _14801 = _14774 == 0.0f;
                            precise float _14804 = _14774 * _14774;
                            precise float _14806 = _14586 + mad(_14711, _14503, _14757);
                            precise float _14807 = (-0.0f) - ((_14760 || _14733) ? 0.0f : _14775);
                            precise float _14809 = _14785 * _14780;
                            bool _14810 = _14780 == 0.0f;
                            precise float _14813 = _14585 + mad(_14712, _14503, _14778);
                            precise float _14814 = _14780 * _14780;
                            precise float _14816 = (-0.0f) - ((_14760 || _14742) ? 0.0f : _14794);
                            precise float _14818 = _14585 + mad(_14712, _14503, _14797);
                            precise float _14819 = _14785 * _14806;
                            bool _14820 = _14806 == 0.0f;
                            precise float _14823 = _14806 * _14806;
                            precise float _14825 = _14587 + mad(_14713, _14503, _14781);
                            precise float _14826 = (-0.0f) - asfloat(heap_ByteAddressBuffer(_14303).Load<uint>((min(((_14333 < _14312) ? 272u : _14333), 2147483584u) >> 2u) * 4 + 0));
                            precise float _14829 = _14587 + mad(_14713, _14503, _14783);
                            precise float _14832 = _14587 + mad(_14713, _14503, _14807);
                            precise float _14835 = (-0.0f) - asfloat(heap_ByteAddressBuffer(_14303).Load<uint>((min(((_14349 < _14312) ? 280u : _14349), 2147483584u) >> 2u) * 4 + 0));
                            float _14836 = mad(_14835, _14825, mad(_14826, _14791, (_14787 || _14788) ? 0.0f : _14786));
                            precise float _14838 = _14587 + mad(_14713, _14503, _14816);
                            float _14841 = mad(_14835, _14829, mad(_14826, _14799, (_14787 || _14801) ? 0.0f : _14800));
                            float _14843 = mad(_14835, _14832, mad(_14826, _14813, (_14787 || _14810) ? 0.0f : _14809));
                            float _14845 = mad(_14835, _14838, mad(_14826, _14818, (_14787 || _14820) ? 0.0f : _14819));
                            precise float _14847 = (-0.0f) - _14836;
                            precise float _14849 = (-0.0f) - _14841;
                            precise float _14851 = (-0.0f) - _14843;
                            precise float _14853 = (-0.0f) - _14845;
                            float _14866 = asfloat((_14384 && (_14388 && ((0u != _14439) && (sqrt(mad(_14847, _14836, mad(_14825, _14825, mad(_14791, _14791, _14788 ? 0.0f : _14792)))) < _14719)))) ? 1065353216u : 0u);
                            precise float _14867 = _14426 * _14866;
                            float _14871 = ((_14426 == 0.0f) || (_14866 == 0.0f)) ? 0.0f : _14867;
                            float _14881 = asfloat((_14384 && (_14388 && ((0u != _14446) && (sqrt(mad(_14849, _14841, mad(_14829, _14829, mad(_14799, _14799, _14801 ? 0.0f : _14804)))) < _14719)))) ? 1065353216u : 0u);
                            precise float _14882 = _14417 * _14881;
                            float _14886 = ((_14417 == 0.0f) || (_14881 == 0.0f)) ? 0.0f : _14882;
                            float _14891 = asfloat((_14384 && (_14388 && ((0u != _14451) && (sqrt(mad(_14851, _14843, mad(_14832, _14832, mad(_14813, _14813, _14810 ? 0.0f : _14814)))) < _14719)))) ? 1065353216u : 0u);
                            precise float _14893 = _14422 * _14891;
                            float _14897 = ((_14422 == 0.0f) || (_14891 == 0.0f)) ? 0.0f : _14893;
                            float _14898 = asfloat((_14384 && (_14388 && ((0u != _14444) && (sqrt(mad(_14853, _14845, mad(_14838, _14838, mad(_14818, _14818, _14820 ? 0.0f : _14823)))) < _14719)))) ? 1065353216u : 0u);
                            precise float _14900 = _14429 * _14898;
                            float _14904 = ((_14429 == 0.0f) || (_14898 == 0.0f)) ? 0.0f : _14900;
                            uint _14905 = asuint(_14904);
                            precise float _14906 = mad(_14422, _14891, _14871) + mad(_14429, _14898, _14886);
                            uint _32756;
                            uint _32757;
                            uint _32758;
                            uint _32759;
                            if (9.9999997473787516355514526367188e-05f < _14906)
                            {
                                precise float _14908 = 1.0f / _14906;
                                precise float _14909 = _14908 * _14871;
                                bool _14910 = _14908 == 0.0f;
                                float _14913 = (_14910 || (_14871 == 0.0f)) ? 0.0f : _14909;
                                precise float _14914 = _14908 * _14897;
                                float _14917 = (_14910 || (_14897 == 0.0f)) ? 0.0f : _14914;
                                precise float _14918 = _14908 * _14886;
                                float _14921 = (_14910 || (_14886 == 0.0f)) ? 0.0f : _14918;
                                precise float _14922 = _14459 * _14913;
                                bool _14924 = _14913 == 0.0f;
                                precise float _14927 = _14463 * _14913;
                                precise float _14933 = _14908 * _14904;
                                float _14936 = (_14910 || (_14904 == 0.0f)) ? 0.0f : _14933;
                                _32756 = asuint(mad(float(_14444 & 255u), _14936, mad(float(_14446 & 255u), _14921, mad(float(_14451 & 255u), _14917, ((_14459 == 0.0f) || _14924) ? 0.0f : _14922))));
                                _32757 = _14905;
                                _32758 = 0u;
                                _32759 = asuint(mad((_14454 == 0.0f) ? 0.0f : _14466, _14936, mad((_14457 == 0.0f) ? 0.0f : _14476, _14921, mad((_14442 == 0.0f) ? 0.0f : _14473, _14917, ((_14463 == 0.0f) || _14924) ? 0.0f : _14927))));
                            }
                            else
                            {
                                _32756 = 1065353216u;
                                _32757 = _14905;
                                _32758 = 4294967295u;
                                _32759 = _8311;
                            }
                            _14943 = _32756;
                            _14944 = _32757;
                            _14945 = _32758;
                            _14946 = _32759;
                        }
                        bool _14947 = 4294967295u == _14945;
                        precise float _14950 = 1.0f / abs(_14204);
                        precise float _14953 = (-0.0f) - _1218;
                        _14967 = (0u != (_14947 ? ((_14947 && (abs(asfloat(_14947 ? asuint(mad(_14953, asfloat(_14947 ? asuint(_14950) : _14944), 1.0f)) : _14944)) >= asfloat(_8599))) ? uint(_14947) : 0u) : 0u)) ? 4294967295u : 0u;
                        _14968 = _14943;
                        _14969 = asuint(_14459);
                        _14970 = _14946;
                    }
                    uint _15060;
                    uint _15061;
                    if (4294967295u == _14967)
                    {
                        precise float _14974 = 1.0f / abs(asfloat(_8548));
                        float _14975 = asfloat(_8574);
                        precise float _14976 = 0.25f * _14975;
                        bool _14977 = _14975 == 0.0f;
                        precise float _14979 = 1.0f / _1218;
                        float _14980 = asfloat(_8311);
                        precise float _14984 = 1.0f / abs(asfloat(_8571));
                        precise float _14986 = (-0.0f) - abs(_14204);
                        float _14988 = asfloat(_8578);
                        precise float _14992 = 1.0f / abs(asfloat(_8566));
                        bool _14995 = 0.02500000037252902984619140625f > abs(mad(_14986, _14974, 1.0f));
                        float _14996 = asfloat(_8540);
                        bool _15001 = 0.02500000037252902984619140625f > abs(mad(_14986, _14979, 1.0f));
                        bool _15004 = 0.02500000037252902984619140625f > abs(mad(_14986, _14984, 1.0f));
                        bool _15008 = 0.02500000037252902984619140625f > abs(mad(_14986, _14992, 1.0f));
                        uint _32754;
                        uint _32755;
                        if (_14995 ? false : (_15001 ? false : (_15004 ? false : (!_15008))))
                        {
                            _32754 = 0u;
                            _32755 = asuint(mad(0.25f, _14996, mad(0.25f, _14988, mad(0.25f, _14980, _14977 ? 0.0f : _14976))));
                        }
                        else
                        {
                            float _15015 = asfloat(_15001 ? 1065353216u : 0u);
                            float _15016 = asfloat(_14995 ? 1065353216u : 0u);
                            precise float _15017 = _15015 + _15016;
                            float _15018 = asfloat(_15008 ? 1065353216u : 0u);
                            float _15019 = asfloat(_15004 ? 1065353216u : 0u);
                            precise float _15020 = _15018 + _15019;
                            precise float _15021 = _15017 + _15020;
                            precise float _15022 = 1.0f / _15021;
                            precise float _15023 = _15022 * _15016;
                            bool _15024 = _15022 == 0.0f;
                            float _15027 = (_15024 || (_15016 == 0.0f)) ? 0.0f : _15023;
                            precise float _15028 = _15022 * _15015;
                            float _15031 = (_15024 || (_15015 == 0.0f)) ? 0.0f : _15028;
                            precise float _15032 = _15022 * _15019;
                            float _15035 = (_15024 || (_15019 == 0.0f)) ? 0.0f : _15032;
                            precise float _15036 = _15022 * _15018;
                            float _15039 = (_15024 || (_15018 == 0.0f)) ? 0.0f : _15036;
                            precise float _15040 = _14975 * _15027;
                            bool _15041 = _15027 == 0.0f;
                            float _15044 = asfloat(_8586);
                            precise float _15045 = _15044 * _15027;
                            _32754 = asuint(mad(asfloat(_8581), _15039, mad(asfloat(_8582), _15035, mad(asfloat(_8576), _15031, ((_15044 == 0.0f) || _15041) ? 0.0f : _15045))));
                            _32755 = asuint(mad(_14996, _15039, mad(_14988, _15035, mad(_14980, _15031, (_14977 || _15041) ? 0.0f : _15040))));
                        }
                        _15060 = _32754;
                        _15061 = _32755;
                    }
                    else
                    {
                        _15060 = _14968;
                        _15061 = _14970;
                    }
                    uint _15064 = (0.000244140625f <= asfloat(_15061)) ? _15061 : 0u;
                    float _15070 = asfloat(_15064);
                    uint _15085;
                    uint _15086;
                    uint _15087;
                    if (countbits(WaveActiveBallot(!(asfloat(WaveReadLaneAt(_15064, firstbitlow(WaveActiveBallot(true).x))) == _15070)).x) != 0u)
                    {
                        _15085 = 0u;
                        _15086 = 0u;
                        _15087 = 0u;
                    }
                    else
                    {
                        _15085 = _14141;
                        _15086 = uint((0u != _14142) && (0.0f == _15070));
                        _15087 = uint((0u != _14143) && (1.0f == _15070));
                    }
                    precise float _15090 = 0.5f + asfloat(_15060);
                    uint _15099 = uint(_15090);
                    heap_RWTexture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((_9295 >> 2u) * 4 + 0))), NULL_SLOT))[uint2(_636, _631)] = asfloat((((15u < _15099) ? 15u : _15099) << 8u) | uint(mad(255.0f, sqrt(_15070), 0.5f))).xxxx;
                    uint _15131 = asuint(heap_Texture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((_291 >> 2u) * 4 + 0))), NULL_SLOT)).Load(int3(uint2(_635, _630), 0u)).y);
                    precise float _15132 = _9429 - heap_Texture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((_277 >> 2u) * 4 + 0))), NULL_SLOT)).Load(int3(uint2(_635, _630), 0u)).x;
                    uint _15135 = 7u & _15131;
                    precise float _15136 = 1.0f / _15132;
                    precise float _15141 = _9405 * _15136;
                    float _15144 = (_9440 || (_15136 == 0.0f)) ? 0.0f : _15141;
                    precise float _15147 = (-0.0f) - _15144;
                    float _15148 = ((1u == (3u & _15131)) || ((2u == _15135) || (1u == (1u & (_15131 >> 6u))))) ? _15147 : _15144;
                    uint _15176;
                    uint _15177;
                    uint _15178;
                    if (_8526)
                    {
                        precise float _15150 = 1.0f / abs(_15148);
                        precise float _15151 = (-0.0f) - _1218;
                        float _15152 = mad(_15151, _15150, 1.0f);
                        bool _15155 = 0.0199999995529651641845703125f > abs(_15152);
                        _15176 = 0u;
                        _15177 = _15155 ? ((_15155 && ((_15155 ? ((_15155 ? ((_15155 && (0.0f > _15148)) ? 4294967295u : 0u) : 4294967295u) + uint(_15155 && (0.0f < _15148))) : 4294967295u) != (_15155 ? ((_15155 ? (_634 ? 4294967295u : 0u) : asuint(_15152)) + uint(_15155 && (0.0f < _616))) : _617))) ? 4294967295u : 0u) : 4294967295u;
                        _15178 = _8311;
                    }
                    else
                    {
                        _15176 = _617;
                        _15177 = _15135;
                        _15178 = _14969;
                    }
                    uint _15911;
                    uint _15912;
                    uint _15913;
                    if (_8526)
                    {
                        _15911 = _15176;
                        _15912 = _15177;
                        _15913 = _15178;
                    }
                    else
                    {
                        uint _15195 = asuint(asfloat(table_lists.Load<uint>((_139 >> 2u) * 4 + 0)));
                        uint _15196 = min(_15195, NULL_SLOT);
                        uint _15205 = asuint(asfloat(view_shifts.Load<uint>((min((min(_15195, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                        uint _15206 = 68u + _15205;
                        float _15213 = asfloat(heap_ByteAddressBuffer(_15196).Load<uint>((min(((_15206 < _15205) ? 68u : _15206), 2147483584u) >> 2u) * 4 + 0));
                        uint _15214 = 72u + _15205;
                        float _15221 = asfloat(heap_ByteAddressBuffer(_15196).Load<uint>((min(((_15214 < _15205) ? 72u : _15214), 2147483584u) >> 2u) * 4 + 0));
                        uint _15222 = 76u + _15205;
                        float _15229 = asfloat(heap_ByteAddressBuffer(_15196).Load<uint>((min(((_15222 < _15205) ? 76u : _15222), 2147483584u) >> 2u) * 4 + 0));
                        uint _15230 = 80u + _15205;
                        float _15237 = asfloat(heap_ByteAddressBuffer(_15196).Load<uint>((min(((_15230 < _15205) ? 80u : _15230), 2147483584u) >> 2u) * 4 + 0));
                        uint _15245 = asuint(asfloat(table_lists.Load<uint>((min(((_105 >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                        uint _15246 = min(_15245, NULL_SLOT);
                        uint _15255 = asuint(asfloat(view_shifts.Load<uint>((min((min(_15245, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                        precise float _15270 = 0.5f + float(_635);
                        precise float _15271 = 0.5f + float(_630);
                        float4 _15272 = heap_Texture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((min((((_105 + 256u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0))), NULL_SLOT)).Load(int3(uint2(_635, _630), 0u));
                        uint _15276 = 272u + _15255;
                        uint _15284 = 276u + _15255;
                        uint _15292 = 280u + _15255;
                        precise float _15300 = _15272.y + _15271;
                        precise float _15301 = _15272.x + _15270;
                        precise float _15302 = 1.0f / _15221;
                        precise float _15303 = _15237 * _15300;
                        bool _15304 = _15237 == 0.0f;
                        float _15307 = (_15304 || (_15300 == 0.0f)) ? 0.0f : _15303;
                        precise float _15308 = _15229 * _15301;
                        bool _15309 = _15229 == 0.0f;
                        float _15312 = (_15309 || (_15301 == 0.0f)) ? 0.0f : _15308;
                        precise float _15313 = 1.0f / _15213;
                        float _15314 = mad(_15221, _15307, -0.5f);
                        float _15315 = mad(_15213, _15312, -0.5f);
                        float _15316 = mad(_15312, 2.0f, -1.0f);
                        float _15321 = frac(_15314);
                        float _15323 = (_15321 >= 1.0f) ? 0.999999940395355224609375f : _15321;
                        float _15324 = frac(_15315);
                        float _15326 = (_15324 >= 1.0f) ? 0.999999940395355224609375f : _15324;
                        bool _15328 = abs(_15316) < 1.0f;
                        precise float _15329 = 1.0f + floor(_15314);
                        precise float _15330 = 1.0f + floor(_15315);
                        precise float _15331 = 1.0f - _15323;
                        precise float _15332 = _15329 * _15302;
                        bool _15333 = _15329 == 0.0f;
                        bool _15334 = _15302 == 0.0f;
                        precise float _15337 = _15330 * _15313;
                        bool _15338 = _15330 == 0.0f;
                        precise float _15342 = 1.0f - _15326;
                        precise float _15343 = _15331 * _15326;
                        bool _15344 = _15331 == 0.0f;
                        bool _15345 = _15326 == 0.0f;
                        float _15347 = (_15344 || _15345) ? 0.0f : _15343;
                        float4 _15351 = heap_Texture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((min((((_105 + 160u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0))), NULL_SLOT)).GatherRed(_61, float2((_15338 || (_15313 == 0.0f)) ? 0.0f : _15337, (_15333 || _15334) ? 0.0f : _15332));
                        uint _15353 = asuint(_15351.x);
                        uint _15355 = asuint(_15351.y);
                        uint _15357 = asuint(_15351.z);
                        uint _15359 = asuint(_15351.w);
                        bool _15361 = abs(mad(_15307, 2.0f, -1.0f)) < 1.0f;
                        precise float _15362 = _15331 * _15342;
                        bool _15363 = _15342 == 0.0f;
                        float _15365 = (_15344 || _15363) ? 0.0f : _15362;
                        precise float _15367 = _15323 * _15326;
                        bool _15368 = _15323 == 0.0f;
                        float _15370 = (_15368 || _15345) ? 0.0f : _15367;
                        precise float _15371 = _15342 * _15323;
                        float _15373 = (_15363 || _15368) ? 0.0f : _15371;
                        float _15375 = float(_15359 & 255u);
                        float _15377 = float(_15357 & 255u);
                        float _15379 = float(_15353 & 255u);
                        float _15381 = float(_15355 & 255u);
                        uint _15383 = (_15357 >> 8u) & 15u;
                        precise float _15384 = 0.0039215688593685626983642578125f * _15375;
                        float _15386 = (_15375 == 0.0f) ? 0.0f : _15384;
                        uint _15388 = (_15353 >> 8u) & 15u;
                        uint _15390 = (_15355 >> 8u) & 15u;
                        precise float _15391 = 0.0039215688593685626983642578125f * _15377;
                        float _15393 = (_15377 == 0.0f) ? 0.0f : _15391;
                        uint _15395 = (_15359 >> 8u) & 15u;
                        precise float _15396 = 0.0039215688593685626983642578125f * _15379;
                        float _15398 = (_15379 == 0.0f) ? 0.0f : _15396;
                        precise float _15399 = 0.0039215688593685626983642578125f * _15381;
                        float _15401 = (_15381 == 0.0f) ? 0.0f : _15399;
                        float _15403 = float(_15383 & 255u);
                        precise float _15404 = _15393 * _15393;
                        float _15406 = (_15393 == 0.0f) ? 0.0f : _15404;
                        precise float _15409 = _15398 * _15398;
                        precise float _15416 = _15386 * _15386;
                        precise float _15419 = _15401 * _15401;
                        uint _15887;
                        uint _15888;
                        uint _15889;
                        uint _15890;
                        if (_15328 ? (!_15361) : true)
                        {
                            _15887 = 1065353216u;
                            _15888 = asuint(_15365);
                            _15889 = 4294967295u;
                            _15890 = _8311;
                        }
                        else
                        {
                            precise float _15436 = _15229 * _15330;
                            precise float _15439 = _15237 * _15329;
                            precise float _15442 = _9397 + _9397;
                            precise float _15444 = _15271 + _15271;
                            precise float _15445 = 1.0f - mad(_15237, _15300, _15307);
                            float _15446 = abs(_15148);
                            precise float _15447 = _15446 * _15442;
                            float _15451 = ((_15446 == 0.0f) || (_15442 == 0.0f)) ? 0.0f : _15447;
                            uint _15460 = asuint(asfloat(table_lists.Load<uint>((_169 >> 2u) * 4 + 0)));
                            bool _15462 = (_15460 >> 31u) != 0u;
                            uint _15465 = _15462 ? (_15460 << 4u) : 0u;
                            uint _15466 = min((_15462 ? HEAP_VIEW_SLOT : _15460), NULL_SLOT);
                            uint _15469 = min(_15465, 2147483584u) >> 2u;
                            float3 _15479 = asfloat(uint3(heap_ByteAddressBuffer(_15466).Load<uint>(_15469 * 4 + 0), heap_ByteAddressBuffer(_15466).Load<uint>((_15469 + 1u) * 4 + 0), heap_ByteAddressBuffer(_15466).Load<uint>((_15469 + 2u) * 4 + 0)));
                            uint _15485 = min((_15465 + 16u), 2147483584u) >> 2u;
                            float3 _15495 = asfloat(uint3(heap_ByteAddressBuffer(_15466).Load<uint>(_15485 * 4 + 0), heap_ByteAddressBuffer(_15466).Load<uint>((_15485 + 1u) * 4 + 0), heap_ByteAddressBuffer(_15466).Load<uint>((_15485 + 2u) * 4 + 0)));
                            uint _15501 = min((_15465 + 32u), 2147483584u) >> 2u;
                            float3 _15511 = asfloat(uint3(heap_ByteAddressBuffer(_15466).Load<uint>(_15501 * 4 + 0), heap_ByteAddressBuffer(_15466).Load<uint>((_15501 + 1u) * 4 + 0), heap_ByteAddressBuffer(_15466).Load<uint>((_15501 + 2u) * 4 + 0)));
                            uint _15517 = min((_15465 + 48u), 2147483584u) >> 2u;
                            float3 _15527 = asfloat(uint3(heap_ByteAddressBuffer(_15466).Load<uint>(_15517 * 4 + 0), heap_ByteAddressBuffer(_15466).Load<uint>((_15517 + 1u) * 4 + 0), heap_ByteAddressBuffer(_15466).Load<uint>((_15517 + 2u) * 4 + 0)));
                            float _15528 = _15527.x;
                            float _15529 = _15527.y;
                            float _15530 = _15527.z;
                            uint _15535 = asuint(asfloat(table_lists.Load<uint>((_139 >> 2u) * 4 + 0)));
                            uint _15536 = min(_15535, NULL_SLOT);
                            uint _15545 = asuint(asfloat(view_shifts.Load<uint>((min((min(_15535, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                            uint _15546 = 16u + _15545;
                            uint _15554 = 20u + _15545;
                            uint _15562 = 24u + _15545;
                            uint _15570 = 28u + _15545;
                            uint _15578 = 32u + _15545;
                            uint _15586 = 36u + _15545;
                            uint _15594 = 40u + _15545;
                            uint _15602 = 44u + _15545;
                            uint _15610 = 48u + _15545;
                            precise float _15618 = _15270 + _15270;
                            precise float _15619 = (-0.0f) - _15444;
                            float _15620 = mad(_15619, _15237, 1.0f);
                            float4 _15625 = heap_Texture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((min((((_105 + 224u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0))), NULL_SLOT)).GatherRed(_61, float2((_15309 || _15338) ? 0.0f : _15436, (_15304 || _15333) ? 0.0f : _15439));
                            precise float _15630 = _15451 * _15302;
                            float _15633 = ((_15451 == 0.0f) || _15334) ? 0.0f : _15630;
                            float _15634 = mad(_15618, _15229, -1.0f);
                            precise float _15645 = ((((1065353216u | _8601) & 2147483647u) == 0u) ? asfloat(1065353216u & _8601) : max(1.0f, asfloat(_8601))) * asfloat((_15328 && (_15361 && (0.0f > _15148))) ? 1077936128u : 1099956224u);
                            float _15651 = mad(_15495.x, _15316, mad(_15495.y, _15445, _15495.z));
                            float _15653 = mad(_15479.x, _15316, mad(_15479.y, _15445, _15479.z));
                            float _15654 = mad(asfloat(heap_ByteAddressBuffer(_15536).Load<uint>((min(((_15570 < _15545) ? 28u : _15570), 2147483584u) >> 2u) * 4 + 0)), _15634, mad(_15620, asfloat(heap_ByteAddressBuffer(_15536).Load<uint>((min(((_15578 < _15545) ? 32u : _15578), 2147483584u) >> 2u) * 4 + 0)), asfloat(heap_ByteAddressBuffer(_15536).Load<uint>((min(((_15586 < _15545) ? 36u : _15586), 2147483584u) >> 2u) * 4 + 0))));
                            float _15655 = mad(_15511.x, _15316, mad(_15511.y, _15445, _15511.z));
                            float _15656 = mad(asfloat(heap_ByteAddressBuffer(_15536).Load<uint>((min(((_15546 < _15545) ? 16u : _15546), 2147483584u) >> 2u) * 4 + 0)), _15634, mad(_15620, asfloat(heap_ByteAddressBuffer(_15536).Load<uint>((min(((_15554 < _15545) ? 20u : _15554), 2147483584u) >> 2u) * 4 + 0)), asfloat(heap_ByteAddressBuffer(_15536).Load<uint>((min(((_15562 < _15545) ? 24u : _15562), 2147483584u) >> 2u) * 4 + 0))));
                            float _15657 = mad(asfloat(heap_ByteAddressBuffer(_15536).Load<uint>((min(((_15594 < _15545) ? 40u : _15594), 2147483584u) >> 2u) * 4 + 0)), _15634, mad(_15620, asfloat(heap_ByteAddressBuffer(_15536).Load<uint>((min(((_15602 < _15545) ? 44u : _15602), 2147483584u) >> 2u) * 4 + 0)), asfloat(heap_ByteAddressBuffer(_15536).Load<uint>((min(((_15610 < _15545) ? 48u : _15610), 2147483584u) >> 2u) * 4 + 0))));
                            precise float _15658 = _15645 * _15633;
                            float _15662 = ((_15645 == 0.0f) || (_15633 == 0.0f)) ? 0.0f : _15658;
                            float _15663 = abs(_15625.z);
                            precise float _15664 = _15651 * _15663;
                            bool _15665 = _15651 == 0.0f;
                            bool _15666 = _15663 == 0.0f;
                            float _15669 = abs(_15625.y);
                            precise float _15670 = _15651 * _15669;
                            bool _15671 = _15669 == 0.0f;
                            float _15674 = abs(_15625.w);
                            precise float _15675 = _15651 * _15674;
                            bool _15676 = _15674 == 0.0f;
                            precise float _15679 = _15653 * _15674;
                            bool _15680 = _15653 == 0.0f;
                            precise float _15683 = _15655 * _15674;
                            bool _15684 = _15655 == 0.0f;
                            precise float _15687 = _15653 * _15663;
                            precise float _15690 = (-0.0f) - ((_15665 || _15666) ? 0.0f : _15664);
                            float _15692 = abs(_15625.x);
                            precise float _15693 = _15651 * _15692;
                            bool _15694 = _15692 == 0.0f;
                            precise float _15697 = _15653 * _15669;
                            precise float _15700 = (-0.0f) - ((_15665 || _15671) ? 0.0f : _15670);
                            precise float _15702 = (-0.0f) - ((_15665 || _15676) ? 0.0f : _15675);
                            precise float _15704 = _15655 * _15663;
                            precise float _15707 = _15655 * _15669;
                            precise float _15710 = (-0.0f) - ((_15665 || _15694) ? 0.0f : _15693);
                            precise float _15712 = (-0.0f) - ((_15680 || _15666) ? 0.0f : _15687);
                            precise float _15714 = _15529 + mad(_15654, _15446, _15690);
                            precise float _15715 = (-0.0f) - ((_15680 || _15671) ? 0.0f : _15697);
                            precise float _15717 = _15653 * _15692;
                            precise float _15720 = _15529 + mad(_15654, _15446, _15700);
                            precise float _15721 = (-0.0f) - ((_15680 || _15676) ? 0.0f : _15679);
                            precise float _15723 = _15529 + mad(_15654, _15446, _15702);
                            precise float _15724 = (-0.0f) - ((_15684 || _15666) ? 0.0f : _15704);
                            precise float _15726 = (-0.0f) - ((_15684 || _15671) ? 0.0f : _15707);
                            precise float _15728 = (-0.0f) - asfloat(heap_ByteAddressBuffer(_15246).Load<uint>((min(((_15284 < _15255) ? 276u : _15284), 2147483584u) >> 2u) * 4 + 0));
                            precise float _15729 = _15728 * _15714;
                            bool _15730 = _15728 == 0.0f;
                            bool _15731 = _15714 == 0.0f;
                            precise float _15734 = _15528 + mad(_15656, _15446, _15712);
                            precise float _15735 = _15714 * _15714;
                            precise float _15737 = _15655 * _15692;
                            precise float _15740 = (-0.0f) - ((_15680 || _15694) ? 0.0f : _15717);
                            precise float _15742 = _15528 + mad(_15656, _15446, _15715);
                            precise float _15743 = _15728 * _15720;
                            bool _15744 = _15720 == 0.0f;
                            precise float _15747 = _15720 * _15720;
                            precise float _15749 = _15529 + mad(_15654, _15446, _15710);
                            precise float _15750 = (-0.0f) - ((_15684 || _15676) ? 0.0f : _15683);
                            precise float _15752 = _15728 * _15723;
                            bool _15753 = _15723 == 0.0f;
                            precise float _15756 = _15528 + mad(_15656, _15446, _15721);
                            precise float _15757 = _15723 * _15723;
                            precise float _15759 = (-0.0f) - ((_15684 || _15694) ? 0.0f : _15737);
                            precise float _15761 = _15528 + mad(_15656, _15446, _15740);
                            precise float _15762 = _15728 * _15749;
                            bool _15763 = _15749 == 0.0f;
                            precise float _15766 = _15530 + mad(_15657, _15446, _15724);
                            precise float _15767 = (-0.0f) - asfloat(heap_ByteAddressBuffer(_15246).Load<uint>((min(((_15276 < _15255) ? 272u : _15276), 2147483584u) >> 2u) * 4 + 0));
                            precise float _15770 = _15749 * _15749;
                            precise float _15772 = _15530 + mad(_15657, _15446, _15726);
                            precise float _15775 = _15530 + mad(_15657, _15446, _15750);
                            precise float _15778 = (-0.0f) - asfloat(heap_ByteAddressBuffer(_15246).Load<uint>((min(((_15292 < _15255) ? 280u : _15292), 2147483584u) >> 2u) * 4 + 0));
                            float _15779 = mad(_15778, _15766, mad(_15767, _15734, (_15730 || _15731) ? 0.0f : _15729));
                            precise float _15781 = _15530 + mad(_15657, _15446, _15759);
                            float _15784 = mad(_15778, _15772, mad(_15767, _15742, (_15730 || _15744) ? 0.0f : _15743));
                            float _15786 = mad(_15778, _15775, mad(_15767, _15756, (_15730 || _15753) ? 0.0f : _15752));
                            float _15788 = mad(_15778, _15781, mad(_15767, _15761, (_15730 || _15763) ? 0.0f : _15762));
                            precise float _15790 = (-0.0f) - _15779;
                            precise float _15792 = (-0.0f) - _15784;
                            precise float _15794 = (-0.0f) - _15786;
                            precise float _15796 = (-0.0f) - _15788;
                            float _15814 = asfloat((_15328 && (_15361 && ((0u != _15390) && (sqrt(mad(_15792, _15784, mad(_15772, _15772, mad(_15742, _15742, _15744 ? 0.0f : _15747)))) < _15662)))) ? 1065353216u : 0u);
                            precise float _15815 = _15370 * _15814;
                            float _15819 = ((_15370 == 0.0f) || (_15814 == 0.0f)) ? 0.0f : _15815;
                            float _15824 = asfloat((_15328 && (_15361 && ((0u != _15383) && (sqrt(mad(_15790, _15779, mad(_15766, _15766, mad(_15734, _15734, _15731 ? 0.0f : _15735)))) < _15662)))) ? 1065353216u : 0u);
                            precise float _15825 = _15347 * _15824;
                            float _15829 = ((_15347 == 0.0f) || (_15824 == 0.0f)) ? 0.0f : _15825;
                            float _15834 = asfloat((_15328 && (_15361 && ((0u != _15395) && (sqrt(mad(_15794, _15786, mad(_15775, _15775, mad(_15756, _15756, _15753 ? 0.0f : _15757)))) < _15662)))) ? 1065353216u : 0u);
                            precise float _15835 = _15365 * _15834;
                            float _15839 = ((_15365 == 0.0f) || (_15834 == 0.0f)) ? 0.0f : _15835;
                            float _15841 = asfloat((_15328 && (_15361 && ((0u != _15388) && (sqrt(mad(_15796, _15788, mad(_15781, _15781, mad(_15761, _15761, _15763 ? 0.0f : _15770)))) < _15662)))) ? 1065353216u : 0u);
                            precise float _15843 = _15373 * _15841;
                            float _15847 = ((_15373 == 0.0f) || (_15841 == 0.0f)) ? 0.0f : _15843;
                            precise float _15849 = mad(_15365, _15834, _15829) + mad(_15373, _15841, _15819);
                            uint _32750;
                            uint _32751;
                            uint _32752;
                            uint _32753;
                            if (9.9999997473787516355514526367188e-05f < _15849)
                            {
                                precise float _15851 = 1.0f / _15849;
                                precise float _15852 = _15851 * _15829;
                                bool _15853 = _15851 == 0.0f;
                                float _15856 = (_15853 || (_15829 == 0.0f)) ? 0.0f : _15852;
                                precise float _15857 = _15851 * _15839;
                                float _15860 = (_15853 || (_15839 == 0.0f)) ? 0.0f : _15857;
                                precise float _15861 = _15851 * _15819;
                                float _15864 = (_15853 || (_15819 == 0.0f)) ? 0.0f : _15861;
                                precise float _15865 = _15851 * _15847;
                                float _15868 = (_15853 || (_15847 == 0.0f)) ? 0.0f : _15865;
                                precise float _15870 = _15403 * _15856;
                                bool _15872 = _15856 == 0.0f;
                                precise float _15875 = _15406 * _15856;
                                _32750 = asuint(mad(float(_15388 & 255u), _15868, mad(float(_15390 & 255u), _15864, mad(float(_15395 & 255u), _15860, ((_15403 == 0.0f) || _15872) ? 0.0f : _15870))));
                                _32751 = asuint(_15868);
                                _32752 = 0u;
                                _32753 = asuint(mad((_15398 == 0.0f) ? 0.0f : _15409, _15868, mad((_15401 == 0.0f) ? 0.0f : _15419, _15864, mad((_15386 == 0.0f) ? 0.0f : _15416, _15860, ((_15406 == 0.0f) || _15872) ? 0.0f : _15875))));
                            }
                            else
                            {
                                _32750 = 1065353216u;
                                _32751 = asuint(_15847);
                                _32752 = 4294967295u;
                                _32753 = _8311;
                            }
                            _15887 = _32750;
                            _15888 = _32751;
                            _15889 = _32752;
                            _15890 = _32753;
                        }
                        bool _15891 = 4294967295u == _15889;
                        precise float _15894 = 1.0f / abs(_15148);
                        precise float _15897 = (-0.0f) - _1218;
                        _15911 = _15887;
                        _15912 = (0u != (_15891 ? ((_15891 && (abs(asfloat(_15891 ? asuint(mad(_15897, asfloat(_15891 ? asuint(_15894) : _15888), 1.0f)) : _15888)) >= asfloat(_8599))) ? uint(_15891) : 0u) : 0u)) ? 4294967295u : 0u;
                        _15913 = _15890;
                    }
                    uint _16003;
                    uint _16004;
                    if (4294967295u == _15912)
                    {
                        precise float _15917 = 1.0f / abs(asfloat(_8548));
                        float _15918 = asfloat(_8574);
                        precise float _15919 = 0.25f * _15918;
                        bool _15920 = _15918 == 0.0f;
                        precise float _15922 = 1.0f / _1218;
                        float _15923 = asfloat(_8311);
                        precise float _15927 = 1.0f / abs(asfloat(_8571));
                        precise float _15929 = (-0.0f) - abs(_15148);
                        float _15931 = asfloat(_8578);
                        precise float _15935 = 1.0f / abs(asfloat(_8566));
                        bool _15938 = 0.02500000037252902984619140625f > abs(mad(_15929, _15917, 1.0f));
                        float _15939 = asfloat(_8540);
                        bool _15944 = 0.02500000037252902984619140625f > abs(mad(_15929, _15922, 1.0f));
                        bool _15947 = 0.02500000037252902984619140625f > abs(mad(_15929, _15927, 1.0f));
                        bool _15951 = 0.02500000037252902984619140625f > abs(mad(_15929, _15935, 1.0f));
                        uint _32748;
                        uint _32749;
                        if (_15938 ? false : (_15944 ? false : (_15947 ? false : (!_15951))))
                        {
                            _32748 = 0u;
                            _32749 = asuint(mad(0.25f, _15939, mad(0.25f, _15931, mad(0.25f, _15923, _15920 ? 0.0f : _15919))));
                        }
                        else
                        {
                            float _15958 = asfloat(_15944 ? 1065353216u : 0u);
                            float _15959 = asfloat(_15938 ? 1065353216u : 0u);
                            precise float _15960 = _15958 + _15959;
                            float _15961 = asfloat(_15951 ? 1065353216u : 0u);
                            float _15962 = asfloat(_15947 ? 1065353216u : 0u);
                            precise float _15963 = _15961 + _15962;
                            precise float _15964 = _15960 + _15963;
                            precise float _15965 = 1.0f / _15964;
                            precise float _15966 = _15965 * _15959;
                            bool _15967 = _15965 == 0.0f;
                            float _15970 = (_15967 || (_15959 == 0.0f)) ? 0.0f : _15966;
                            precise float _15971 = _15965 * _15958;
                            float _15974 = (_15967 || (_15958 == 0.0f)) ? 0.0f : _15971;
                            precise float _15975 = _15965 * _15962;
                            float _15978 = (_15967 || (_15962 == 0.0f)) ? 0.0f : _15975;
                            precise float _15979 = _15965 * _15961;
                            float _15982 = (_15967 || (_15961 == 0.0f)) ? 0.0f : _15979;
                            precise float _15983 = _15918 * _15970;
                            bool _15984 = _15970 == 0.0f;
                            float _15987 = asfloat(_8586);
                            precise float _15988 = _15987 * _15970;
                            _32748 = asuint(mad(asfloat(_8581), _15982, mad(asfloat(_8582), _15978, mad(asfloat(_8576), _15974, ((_15987 == 0.0f) || _15984) ? 0.0f : _15988))));
                            _32749 = asuint(mad(_15939, _15982, mad(_15931, _15978, mad(_15923, _15974, (_15920 || _15984) ? 0.0f : _15983))));
                        }
                        _16003 = _32748;
                        _16004 = _32749;
                    }
                    else
                    {
                        _16003 = _15911;
                        _16004 = _15913;
                    }
                    uint _16007 = (0.000244140625f <= asfloat(_16004)) ? _16004 : 0u;
                    float _16013 = asfloat(_16007);
                    uint _16028;
                    uint _16029;
                    uint _16030;
                    if (countbits(WaveActiveBallot(!(asfloat(WaveReadLaneAt(_16007, firstbitlow(WaveActiveBallot(true).x))) == _16013)).x) != 0u)
                    {
                        _16028 = 0u;
                        _16029 = 0u;
                        _16030 = 0u;
                    }
                    else
                    {
                        _16028 = _15085;
                        _16029 = ((0u != _15086) && (0.0f == _16013)) ? 128u : 0u;
                        _16030 = ((0u != _15087) && (1.0f == _16013)) ? 32u : 0u;
                    }
                    precise float _16033 = 0.5f + asfloat(_16003);
                    uint _16042 = uint(_16033);
                    heap_RWTexture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((_9295 >> 2u) * 4 + 0))), NULL_SLOT))[uint2(_635, _630)] = asfloat((((15u < _16042) ? 15u : _16042) << 8u) | uint(mad(255.0f, sqrt(_16013), 0.5f))).xxxx;
                    uint _16069;
                    if (_8526)
                    {
                        _16069 = 0u;
                    }
                    else
                    {
                        bool _16056 = !(!(0.0f <= _8341));
                        uint _32747;
                        if (countbits(WaveActiveBallot(_16056).x) != 0u)
                        {
                            _32747 = (((countbits(WaveActiveBallot(_8317 ? false : _16056).x) != 0u) ? 0u : 1u) != 0u) ? 16u : 0u;
                        }
                        else
                        {
                            _32747 = 0u;
                        }
                        _16069 = _32747;
                    }
                    bool _16091 = _16028 != 0u;
                    heap_RWTexture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((_114 >> 2u) * 4 + 0))), NULL_SLOT))[uint2(_131, _134)] = asfloat(((_16029 | (_8526 ? 2u : 0u)) | _16030) | _16069).xxxx;
                    float _16095 = asfloat(_9352);
                    precise float _16096 = 0.02083333395421504974365234375f * _16095;
                    float _16103 = asfloat(_16091 ? 0u : asuint((_16095 == 0.0f) ? 0.0f : _16096));
                    heap_RWTexture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((min((((_105 + 288u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0))), NULL_SLOT))[uint2(_131, _134)] = float4(_16103, asfloat(_16091 ? 0u : 1065353216u), _16103, _16103);
                    _33061 = true;
                }
                else
                {
                    _33061 = false;
                }
                _33053 = _33052;
                _32383 = _33061;
            }
            bool _33060;
            if (_32383)
            {
                _33060 = true;
            }
            else
            {
                _33060 = false;
            }
            _33054 = _33053;
            _32381 = _33060;
        }
        else
        {
            _33054 = false;
            _32381 = true;
        }
        bool _32379;
        if (_32381)
        {
            bool _33059;
            if (_370)
            {
                _33059 = _33054;
            }
            else
            {
                uint _16128 = ((7u & (6u + _228)) << 3u) + 61552u;
                uint _16129 = ((7u & (4294967295u + _228)) << 3u) + 61552u;
                uint _16130 = ((7u & (4u + _228)) << 3u) + 61552u;
                uint _16131 = ((7u & (1u + _228)) << 3u) + 61552u;
                uint _16132 = ((7u & (3u + _228)) << 3u) + 61552u;
                uint _16133 = ((7u & (5u + _228)) << 3u) + 61552u;
                uint _16134 = ((7u & (2u + _228)) << 3u) + 61552u;
                uint _16136 = (_16131 - 61552u) >> 2u;
                uint _16140 = _72[(_16136 > 51u) ? 51u : _16136];
                uint _16143 = ((_16131 + 4u) - 61552u) >> 2u;
                uint _16147 = _72[(_16143 > 51u) ? 51u : _16143];
                uint _16149 = (_16134 - 61552u) >> 2u;
                uint _16153 = _72[(_16149 > 51u) ? 51u : _16149];
                uint _16156 = ((_16134 + 4u) - 61552u) >> 2u;
                uint _16160 = _72[(_16156 > 51u) ? 51u : _16156];
                uint _16162 = (_16132 - 61552u) >> 2u;
                uint _16166 = _72[(_16162 > 51u) ? 51u : _16162];
                uint _16169 = ((_16132 + 4u) - 61552u) >> 2u;
                uint _16173 = _72[(_16169 > 51u) ? 51u : _16169];
                uint _16176 = min(((_105 >> 5u) << 2u), 2147483584u);
                uint _16178 = (_16130 - 61552u) >> 2u;
                uint _16182 = _72[(_16178 > 51u) ? 51u : _16178];
                uint _16185 = ((_16130 + 4u) - 61552u) >> 2u;
                uint _16189 = _72[(_16185 > 51u) ? 51u : _16185];
                uint _16191 = (_16133 - 61552u) >> 2u;
                uint _16195 = _72[(_16191 > 51u) ? 51u : _16191];
                uint _16198 = ((_16133 + 4u) - 61552u) >> 2u;
                uint _16202 = _72[(_16198 > 51u) ? 51u : _16198];
                uint _16204 = (_16128 - 61552u) >> 2u;
                uint _16208 = _72[(_16204 > 51u) ? 51u : _16204];
                uint _16211 = ((_16128 + 4u) - 61552u) >> 2u;
                uint _16215 = _72[(_16211 > 51u) ? 51u : _16211];
                uint _16217 = (_16129 - 61552u) >> 2u;
                uint _16221 = _72[(_16217 > 51u) ? 51u : _16217];
                uint _16224 = ((_16129 + 4u) - 61552u) >> 2u;
                uint _16228 = _72[(_16224 > 51u) ? 51u : _16224];
                uint _16233 = asuint(asfloat(table_lists.Load<uint>((_169 >> 2u) * 4 + 0)));
                bool _16235 = (_16233 >> 31u) != 0u;
                uint _16239 = min((_16235 ? HEAP_VIEW_SLOT : _16233), NULL_SLOT);
                float _16246 = asfloat(heap_ByteAddressBuffer(_16239).Load<uint>((min(((_16235 ? (_16233 << 4u) : 0u) + 208u), 2147483584u) >> 2u) * 4 + 0));
                float _16248 = abs(_368);
                precise float _16249 = _16248 + _16248;
                bool _16250 = 0.0f > _368;
                uint _16251 = 2147483647u & _369;
                precise float _16254 = _16246 * _16249;
                bool _16256 = _16249 == 0.0f;
                float _16258 = ((_16246 == 0.0f) || _16256) ? 0.0f : _16254;
                uint _16259 = _16160 + _158;
                uint _16260 = _16173 + _158;
                uint _16261 = _16153 + _157;
                uint _16262 = _16182 + _157;
                uint _16263 = _16195 + _157;
                uint _16264 = _16215 + _158;
                uint _16265 = _16228 + _158;
                uint _16266 = _16221 + _157;
                uint _16267 = _16208 + _157;
                uint _16268 = _16166 + _157;
                uint _16269 = _16202 + _158;
                uint _16270 = _16189 + _158;
                uint _16271 = _16147 + _158;
                uint _16272 = _16140 + _157;
                uint _16622;
                if (_16250)
                {
                    float4 _16285 = heap_Texture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((min((((_105 + 256u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0))), NULL_SLOT)).Load(int3(uint2(_249, _250), 0u));
                    float _16289 = mad(_214, _16285.x, _256);
                    uint _16290 = asuint(_16289);
                    float _16291 = mad(_223, _16285.y, _257);
                    uint _16292 = asuint(_16291);
                    float _16293 = mad(_16289, 2.0f, -1.0f);
                    bool _16296 = abs(_16293) < 1.0f;
                    bool _16298 = abs(mad(_16291, 2.0f, -1.0f)) < 1.0f;
                    precise float _16299 = _16291 + _16291;
                    uint _16615;
                    if (_16296 ? (!_16298) : true)
                    {
                        _16615 = 0u;
                    }
                    else
                    {
                        precise float _16314 = 1.0f - _16299;
                        float _16315 = mad(_257, -2.0f, 1.0f);
                        uint _16320 = asuint(asfloat(table_lists.Load<uint>((_16176 >> 2u) * 4 + 0)));
                        uint _16321 = min(_16320, NULL_SLOT);
                        uint _16330 = asuint(asfloat(view_shifts.Load<uint>((min((min(_16320, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                        uint _16331 = 272u + _16330;
                        uint _16339 = 276u + _16330;
                        float _16346 = asfloat(heap_ByteAddressBuffer(_16321).Load<uint>((min(((_16339 < _16330) ? 276u : _16339), 2147483584u) >> 2u) * 4 + 0));
                        uint _16347 = 280u + _16330;
                        uint _16357 = WaveGetLaneIndex() & 4294967292u;
                        float _16366 = asfloat(QuadReadLaneAt(_16290, 0u));
                        float _16367 = asfloat(QuadReadLaneAt(_16292, 0u));
                        precise float _16372 = asfloat(QuadReadLaneAt(_16290, 1u)) - _16366;
                        precise float _16373 = asfloat(QuadReadLaneAt(_16290, 2u)) - _16366;
                        precise float _16374 = asfloat(QuadReadLaneAt(_16292, 1u)) - _16367;
                        precise float _16375 = asfloat(QuadReadLaneAt(_16292, 2u)) - _16367;
                        uint _16386 = asuint(asfloat(table_lists.Load<uint>((_169 >> 2u) * 4 + 0)));
                        bool _16388 = (_16386 >> 31u) != 0u;
                        uint _16391 = _16388 ? (_16386 << 4u) : 0u;
                        uint _16392 = min((_16388 ? HEAP_VIEW_SLOT : _16386), NULL_SLOT);
                        uint _16395 = min(_16391, 2147483584u) >> 2u;
                        float3 _16405 = asfloat(uint3(heap_ByteAddressBuffer(_16392).Load<uint>(_16395 * 4 + 0), heap_ByteAddressBuffer(_16392).Load<uint>((_16395 + 1u) * 4 + 0), heap_ByteAddressBuffer(_16392).Load<uint>((_16395 + 2u) * 4 + 0)));
                        uint _16411 = min((_16391 + 16u), 2147483584u) >> 2u;
                        float3 _16421 = asfloat(uint3(heap_ByteAddressBuffer(_16392).Load<uint>(_16411 * 4 + 0), heap_ByteAddressBuffer(_16392).Load<uint>((_16411 + 1u) * 4 + 0), heap_ByteAddressBuffer(_16392).Load<uint>((_16411 + 2u) * 4 + 0)));
                        uint _16427 = min((_16391 + 32u), 2147483584u) >> 2u;
                        float3 _16437 = asfloat(uint3(heap_ByteAddressBuffer(_16392).Load<uint>(_16427 * 4 + 0), heap_ByteAddressBuffer(_16392).Load<uint>((_16427 + 1u) * 4 + 0), heap_ByteAddressBuffer(_16392).Load<uint>((_16427 + 2u) * 4 + 0)));
                        uint _16443 = min((_16391 + 48u), 2147483584u) >> 2u;
                        float3 _16453 = asfloat(uint3(heap_ByteAddressBuffer(_16392).Load<uint>(_16443 * 4 + 0), heap_ByteAddressBuffer(_16392).Load<uint>((_16443 + 1u) * 4 + 0), heap_ByteAddressBuffer(_16392).Load<uint>((_16443 + 2u) * 4 + 0)));
                        uint _16461 = asuint(asfloat(table_lists.Load<uint>((_139 >> 2u) * 4 + 0)));
                        uint _16462 = min(_16461, NULL_SLOT);
                        uint _16471 = asuint(asfloat(view_shifts.Load<uint>((min((min(_16461, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                        uint _16472 = 16u + _16471;
                        uint _16480 = 20u + _16471;
                        uint _16488 = 24u + _16471;
                        uint _16496 = 28u + _16471;
                        uint _16504 = 32u + _16471;
                        uint _16512 = 36u + _16471;
                        uint _16520 = 40u + _16471;
                        uint _16528 = 44u + _16471;
                        uint _16536 = 48u + _16471;
                        float _16544 = mad(_256, 2.0f, -1.0f);
                        float _16550 = mad(_16421.x, _16293, mad(_16421.y, _16314, _16421.z));
                        float _16551 = mad(_16405.x, _16293, mad(_16405.y, _16314, _16405.z));
                        float _16555 = mad(_16437.x, _16293, mad(_16437.y, _16314, _16437.z));
                        float _16557 = abs(heap_Texture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((min((((_105 + 224u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0))), NULL_SLOT)).SampleGrad(_61, float2(_16289, _16291), float2(_16372, _16374), float2(_16373, _16375)).x);
                        precise float _16558 = _16550 * _16557;
                        bool _16560 = _16557 == 0.0f;
                        precise float _16563 = _16551 * _16557;
                        precise float _16567 = _16555 * _16557;
                        float _16571 = asfloat(_16251);
                        precise float _16572 = (-0.0f) - (((_16550 == 0.0f) || _16560) ? 0.0f : _16558);
                        precise float _16574 = (-0.0f) - (((_16551 == 0.0f) || _16560) ? 0.0f : _16563);
                        precise float _16576 = (-0.0f) - (((_16555 == 0.0f) || _16560) ? 0.0f : _16567);
                        precise float _16578 = _16453.y + mad(mad(asfloat(heap_ByteAddressBuffer(_16462).Load<uint>((min(((_16496 < _16471) ? 28u : _16496), 2147483584u) >> 2u) * 4 + 0)), _16544, mad(_16315, asfloat(heap_ByteAddressBuffer(_16462).Load<uint>((min(((_16504 < _16471) ? 32u : _16504), 2147483584u) >> 2u) * 4 + 0)), asfloat(heap_ByteAddressBuffer(_16462).Load<uint>((min(((_16512 < _16471) ? 36u : _16512), 2147483584u) >> 2u) * 4 + 0)))), _16571, _16572);
                        precise float _16579 = _16453.x + mad(mad(asfloat(heap_ByteAddressBuffer(_16462).Load<uint>((min(((_16472 < _16471) ? 16u : _16472), 2147483584u) >> 2u) * 4 + 0)), _16544, mad(_16315, asfloat(heap_ByteAddressBuffer(_16462).Load<uint>((min(((_16480 < _16471) ? 20u : _16480), 2147483584u) >> 2u) * 4 + 0)), asfloat(heap_ByteAddressBuffer(_16462).Load<uint>((min(((_16488 < _16471) ? 24u : _16488), 2147483584u) >> 2u) * 4 + 0)))), _16571, _16574);
                        precise float _16580 = _16453.z + mad(mad(asfloat(heap_ByteAddressBuffer(_16462).Load<uint>((min(((_16520 < _16471) ? 40u : _16520), 2147483584u) >> 2u) * 4 + 0)), _16544, mad(_16315, asfloat(heap_ByteAddressBuffer(_16462).Load<uint>((min(((_16528 < _16471) ? 44u : _16528), 2147483584u) >> 2u) * 4 + 0)), asfloat(heap_ByteAddressBuffer(_16462).Load<uint>((min(((_16536 < _16471) ? 48u : _16536), 2147483584u) >> 2u) * 4 + 0)))), _16571, _16576);
                        precise float _16581 = 1.0f / _205;
                        precise float _16582 = _16346 * _16578;
                        bool _16584 = _16578 == 0.0f;
                        precise float _16587 = _16578 * _16578;
                        precise float _16589 = (-0.0f) - asfloat(heap_ByteAddressBuffer(_16321).Load<uint>((min(((_16331 < _16330) ? 272u : _16331), 2147483584u) >> 2u) * 4 + 0));
                        precise float _16590 = (-0.0f) - (((_16346 == 0.0f) || _16584) ? 0.0f : _16582);
                        precise float _16593 = (-0.0f) - _16580;
                        float _16594 = mad(_16593, asfloat(heap_ByteAddressBuffer(_16321).Load<uint>((min(((_16347 < _16330) ? 280u : _16347), 2147483584u) >> 2u) * 4 + 0)), mad(_16579, _16589, _16590));
                        precise float _16596 = _322 * _16249;
                        float _16599 = ((_322 == 0.0f) || _16256) ? 0.0f : _16596;
                        precise float _16600 = (-0.0f) - _16594;
                        precise float _16602 = _16599 * _16581;
                        float _16606 = ((_16599 == 0.0f) || (_16581 == 0.0f)) ? 0.0f : _16602;
                        precise float _16608 = 3.0f * _16606;
                        _16615 = (_16296 && (_16298 && (sqrt(mad(_16600, _16594, mad(_16580, _16580, mad(_16579, _16579, _16584 ? 0.0f : _16587)))) > ((_16606 == 0.0f) ? 0.0f : _16608)))) ? 4294967295u : 0u;
                    }
                    _16622 = uint(countbits(WaveActiveBallot(4294967295u == _16615).x) > 16u);
                }
                else
                {
                    _16622 = 0u;
                }
                uint _16626 = min((((_164 + 1664u) >> 5u) << 2u), 2147483584u);
                uint _16638 = min((((_164 + 320u) >> 5u) << 2u), 2147483584u);
                uint _16643 = asuint(asfloat(table_lists.Load<uint>((_16638 >> 2u) * 4 + 0)));
                uint _16644 = min(_16643, NULL_SLOT);
                uint _16653 = asuint(asfloat(view_shifts.Load<uint>((min((min(_16643, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                uint _16670 = asuint(asfloat(table_lists.Load<uint>((_139 >> 2u) * 4 + 0)));
                uint _16671 = min(_16670, NULL_SLOT);
                uint _16680 = asuint(asfloat(view_shifts.Load<uint>((min((min(_16670, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                uint _16681 = 16u + _16680;
                uint _16689 = 20u + _16680;
                uint _16697 = 24u + _16680;
                uint _16705 = 28u + _16680;
                uint _16713 = 32u + _16680;
                uint _16721 = 36u + _16680;
                uint _16729 = 40u + _16680;
                float _16736 = asfloat(heap_ByteAddressBuffer(_16671).Load<uint>((min(((_16729 < _16680) ? 40u : _16729), 2147483584u) >> 2u) * 4 + 0));
                uint _16737 = 44u + _16680;
                float _16744 = asfloat(heap_ByteAddressBuffer(_16671).Load<uint>((min(((_16737 < _16680) ? 44u : _16737), 2147483584u) >> 2u) * 4 + 0));
                uint _16745 = 48u + _16680;
                float _16752 = asfloat(heap_ByteAddressBuffer(_16671).Load<uint>((min(((_16745 < _16680) ? 48u : _16745), 2147483584u) >> 2u) * 4 + 0));
                float _16753 = mad(_257, -2.0f, 1.0f);
                float _16754 = mad(_256, 2.0f, -1.0f);
                uint _16763 = asuint(asfloat(table_lists.Load<uint>((min((((_105 + 416u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                bool _16765 = (_16763 >> 31u) != 0u;
                uint _16768 = _16765 ? (_16763 << 4u) : 0u;
                uint _16769 = min((_16765 ? HEAP_VIEW_SLOT : _16763), NULL_SLOT);
                float3 _16777 = asfloat(uint3(_189, _189, heap_ByteAddressBuffer(_16769).Load<uint>(((min(_16768, 2147483584u) >> 2u) + 2u) * 4 + 0)));
                float _16778 = _16777.z;
                float4 _16779 = heap_Texture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((_16626 >> 2u) * 4 + 0))), NULL_SLOT)).Load(int3(uint2(_249, _250), 0u));
                float _16781 = _16779.y;
                float _16782 = _16779.z;
                float _16783 = _16779.w;
                float3 _16791 = asfloat(uint3(_189, _189, heap_ByteAddressBuffer(_16769).Load<uint>(((min((_16768 + 16u), 2147483584u) >> 2u) + 2u) * 4 + 0)));
                float _16792 = _16791.z;
                float4 _16793 = heap_Texture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((min((((_164 + 1376u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0))), NULL_SLOT)).Load(int3(uint2(_249, _250), 0u));
                float _16795 = _16793.x;
                uint _16796 = asuint(_16795);
                float _16797 = _16793.z;
                float _16798 = _16793.w;
                float3 _16806 = asfloat(uint3(_189, _189, heap_ByteAddressBuffer(_16769).Load<uint>(((min((_16768 + 32u), 2147483584u) >> 2u) + 2u) * 4 + 0)));
                float _16807 = _16806.z;
                float _16810 = mad(asfloat(heap_ByteAddressBuffer(_16671).Load<uint>((min(((_16681 < _16680) ? 16u : _16681), 2147483584u) >> 2u) * 4 + 0)), _16754, mad(asfloat(heap_ByteAddressBuffer(_16671).Load<uint>((min(((_16689 < _16680) ? 20u : _16689), 2147483584u) >> 2u) * 4 + 0)), _16753, asfloat(heap_ByteAddressBuffer(_16671).Load<uint>((min(((_16697 < _16680) ? 24u : _16697), 2147483584u) >> 2u) * 4 + 0))));
                float _16811 = mad(_16736, _16754, mad(_16744, _16753, _16752));
                float _16812 = asfloat(_16251);
                precise float _16813 = _16811 * _16812;
                bool _16814 = _16811 == 0.0f;
                bool _16815 = _16812 == 0.0f;
                float _16817 = (_16814 || _16815) ? 0.0f : _16813;
                precise float _16818 = 255.0f * _16781;
                precise float _16821 = 255.0f * _16782;
                precise float _16824 = 255.0f * _16783;
                float _16827 = mad(_16795, 2.0f, -1.0f);
                float _16831 = abs(_16827);
                precise float _16832 = 2.879520893096923828125f * _16831;
                float _16834 = (_16831 == 0.0f) ? 0.0f : _16832;
                uint _16836 = (uint((_16782 == 0.0f) ? 0.0f : _16821) << 8u) | uint((_16781 == 0.0f) ? 0.0f : _16818);
                float _16844 = mad(0.0004884005174972116947174072265625f, float(4095u & _16836), -1.0f);
                float _16845 = mad(0.0004884005174972116947174072265625f, float((((uint((_16783 == 0.0f) ? 0.0f : _16824) << 16u) | _16836) >> 12u) & 4095u), -1.0f);
                precise float _16847 = 1.0f - abs(_16844);
                precise float _16850 = _16847 - abs(_16845);
                uint _16851 = asuint(_16850);
                precise float _16852 = (-0.0f) - _16850;
                float _16858 = clamp(((asuint(_16852) & 2147483647u) == 0u) ? _16852 : max(_16852, _16852), 0.0f, 1.0f);
                precise float _16859 = (-0.0f) - _16858;
                precise float _16862 = ((0.0f <= _16845) ? _16859 : _16858) + _16845;
                uint _16863 = asuint(_16862);
                float _16864 = (0.0f <= _16844) ? _16859 : _16858;
                uint _16866 = 308u + _16653;
                float _16873 = asfloat(heap_ByteAddressBuffer(_16644).Load<uint>((min(((_16866 < _16653) ? 308u : _16866), 2147483584u) >> 2u) * 4 + 0));
                precise float _16875 = _16864 + _16844;
                precise float _16876 = _16862 * _16862;
                bool _16877 = _16862 == 0.0f;
                float _16879 = mad(asfloat(heap_ByteAddressBuffer(_16671).Load<uint>((min(((_16705 < _16680) ? 28u : _16705), 2147483584u) >> 2u) * 4 + 0)), _16754, mad(asfloat(heap_ByteAddressBuffer(_16671).Load<uint>((min(((_16713 < _16680) ? 32u : _16713), 2147483584u) >> 2u) * 4 + 0)), _16753, asfloat(heap_ByteAddressBuffer(_16671).Load<uint>((min(((_16721 < _16680) ? 36u : _16721), 2147483584u) >> 2u) * 4 + 0))));
                precise float _16881 = _16879 * _16812;
                bool _16882 = _16879 == 0.0f;
                float _16884 = (_16882 || _16815) ? 0.0f : _16881;
                float _16886 = rsqrt(mad(_16850, _16850, mad(_16875, _16875, _16877 ? 0.0f : _16876)));
                precise float _16887 = _16834 * _16827;
                float _16891 = ((_16834 == 0.0f) || (_16827 == 0.0f)) ? 0.0f : _16887;
                precise float _16892 = _16810 * _16812;
                bool _16893 = _16810 == 0.0f;
                float _16895 = (_16893 || _16815) ? 0.0f : _16892;
                precise float _16896 = _16873 * _16891;
                bool _16897 = _16873 == 0.0f;
                float _16900 = (_16897 || (_16891 == 0.0f)) ? 0.0f : _16896;
                precise float _16902 = _16875 * _16886;
                bool _16904 = _16886 == 0.0f;
                float _16906 = ((_16875 == 0.0f) || _16904) ? 0.0f : _16902;
                uint _16907 = asuint(_16906);
                precise float _16908 = _16862 * _16886;
                float _16910 = (_16877 || _16904) ? 0.0f : _16908;
                uint _16911 = asuint(_16910);
                precise float _16912 = _16886 * _16850;
                float _16915 = (_16904 || (_16850 == 0.0f)) ? 0.0f : _16912;
                uint _16916 = asuint(_16915);
                bool _16917 = !_16250;
                precise float _16918 = _16910 * _16879;
                bool _16919 = _16910 == 0.0f;
                precise float _16924 = _16873 * (-0.5f);
                uint _16927 = _16917 ? asuint(_16897 ? 0.0f : _16924) : asuint(_16864);
                precise float _16928 = (-0.0f) - _16810;
                precise float _16930 = (-0.0f) - asfloat(_16917 ? asuint((_16919 || _16882) ? 0.0f : _16918) : _16851);
                precise float _16934 = _16873 * 0.5f;
                uint _16937 = _16917 ? asuint(_16897 ? 0.0f : _16934) : _16851;
                precise float _16938 = (-0.0f) - _16915;
                float _16943 = asfloat(_16917 ? asuint(mad(_16938, _16811, asfloat(_16917 ? asuint(mad(_16906, _16928, _16930)) : _16863))) : _16863);
                precise float _16944 = _16943 * _16900;
                uint _16950 = _16917 ? asuint(((_16943 == 0.0f) || (_16900 == 0.0f)) ? 0.0f : _16944) : _16863;
                float _16951 = abs(_16900);
                float _16952 = asfloat(_16937);
                uint _16955 = asuint(_16951) | _16937;
                float _16962 = asfloat(_16950);
                float _16963 = asfloat(_16927);
                float _16964 = min(_16962, _16963);
                float _16981 = abs(asfloat(_16917 ? asuint(((((_16950 & 2147483647u) > 2139095040u) || ((_16927 & 2147483647u) > 2139095040u)) || ((_16937 & 2147483647u) > 2139095040u)) ? min(_16964, _16952) : max(_16964, min(max(_16962, _16963), _16952))) : _16863));
                precise float _16982 = 1.5f * _16981;
                uint _17000 = asuint(asfloat(table_lists.Load<uint>((min((((_164 + 288u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                uint _17001 = min(_17000, NULL_SLOT);
                uint _17010 = asuint(asfloat(view_shifts.Load<uint>((min((min(_17000, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                uint _17013 = min((_16768 + 528u), 2147483584u) >> 2u;
                float4 _17026 = asfloat(uint4(heap_ByteAddressBuffer(_16769).Load<uint>(_17013 * 4 + 0), heap_ByteAddressBuffer(_16769).Load<uint>((_17013 + 1u) * 4 + 0), heap_ByteAddressBuffer(_16769).Load<uint>((_17013 + 2u) * 4 + 0), heap_ByteAddressBuffer(_16769).Load<uint>((_17013 + 3u) * 4 + 0)));
                float _17027 = _17026.x;
                uint _17033 = min((_16768 + 544u), 2147483584u) >> 2u;
                float4 _17046 = asfloat(uint4(heap_ByteAddressBuffer(_16769).Load<uint>(_17033 * 4 + 0), heap_ByteAddressBuffer(_16769).Load<uint>((_17033 + 1u) * 4 + 0), heap_ByteAddressBuffer(_16769).Load<uint>((_17033 + 2u) * 4 + 0), heap_ByteAddressBuffer(_16769).Load<uint>((_17033 + 3u) * 4 + 0)));
                float _17047 = _17046.x;
                uint _17053 = min((_16768 + 560u), 2147483584u) >> 2u;
                float4 _17066 = asfloat(uint4(heap_ByteAddressBuffer(_16769).Load<uint>(_17053 * 4 + 0), heap_ByteAddressBuffer(_16769).Load<uint>((_17053 + 1u) * 4 + 0), heap_ByteAddressBuffer(_16769).Load<uint>((_17053 + 2u) * 4 + 0), heap_ByteAddressBuffer(_16769).Load<uint>((_17053 + 3u) * 4 + 0)));
                float _17067 = _17066.x;
                uint _17071 = 580u + _17010;
                uint _17079 = 584u + _17010;
                precise float _17087 = _17027 * _16895;
                bool _17089 = _16895 == 0.0f;
                precise float _17092 = _17047 * _16895;
                precise float _17096 = _17067 * _16895;
                precise float _17106 = _17026.w + mad(_17026.z, _16817, mad(_17026.y, _16884, ((_17027 == 0.0f) || _17089) ? 0.0f : _17087));
                precise float _17107 = _17046.w + mad(_17046.z, _16817, mad(_17046.y, _16884, ((_17047 == 0.0f) || _17089) ? 0.0f : _17092));
                precise float _17108 = _17066.w + mad(_17066.z, _16817, mad(_17066.y, _16884, ((_17067 == 0.0f) || _17089) ? 0.0f : _17096));
                float _17109 = mad(_17106, 2.0f, -1.0f);
                float _17111 = mad(_17107, 2.0f, -1.0f);
                uint _17117 = 2147483647u & asuint(_17109);
                uint _17118 = 2147483647u & asuint(_17111);
                uint _17158;
                uint _17159;
                uint _17160;
                uint _17161;
                if ((abs(_17109) <= 1.0f) ? (!(abs(_17111) <= 1.0f)) : true)
                {
                    _17158 = 1065353216u;
                    _17159 = 0u;
                    _17160 = 0u;
                    _17161 = 0u;
                }
                else
                {
                    float4 _17135 = heap_Texture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((min((((_164 + 1248u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0))), NULL_SLOT)).SampleLevel(_62, float2(_17106, _17107), 1.0f);
                    precise float _17152 = (-0.89999997615814208984375f) + ((((_17117 | _17118) & 2147483647u) == 0u) ? asfloat(_17117 & _17118) : max(asfloat(_17117), asfloat(_17118)));
                    precise float _17153 = 10.0f * _17152;
                    _17158 = asuint(clamp((_17152 == 0.0f) ? 0.0f : _17153, 0.0f, 1.0f));
                    _17159 = asuint(_17135.x);
                    _17160 = asuint(_17135.y);
                    _17161 = asuint(_17135.z);
                }
                precise float _17176 = (-0.0f) - asfloat(_17159);
                float _17177 = mad(asfloat(_17160), _17108, _17176);
                uint _17183 = asuint(asfloat(table_lists.Load<uint>((_169 >> 2u) * 4 + 0)));
                bool _17185 = (_17183 >> 31u) != 0u;
                uint _17189 = min((_17185 ? HEAP_VIEW_SLOT : _17183), NULL_SLOT);
                uint _17193 = min(((_17185 ? (_17183 << 4u) : 0u) + 176u), 2147483584u) >> 2u;
                float4 _17206 = asfloat(uint4(heap_ByteAddressBuffer(_17189).Load<uint>(_17193 * 4 + 0), heap_ByteAddressBuffer(_17189).Load<uint>((_17193 + 1u) * 4 + 0), heap_ByteAddressBuffer(_17189).Load<uint>((_17193 + 2u) * 4 + 0), heap_ByteAddressBuffer(_17189).Load<uint>((_17193 + 3u) * 4 + 0)));
                float _17208 = _17206.y;
                float _17210 = _17206.w;
                uint _17211 = (1u == (1u & (_346 >> 3u))) ? 1065353216u : 0u;
                float _17215 = ((asuint(_17177) & 2147483647u) == 0u) ? 0.0f : max(0.0f, _17177);
                uint _17219 = _17161 | asuint(_17215);
                float _17223 = ((_17219 & 2147483647u) == 0u) ? asfloat(_17219) : min(asfloat(_17161), _17215);
                precise float _17224 = (-1.44269502162933349609375f) * _17223;
                float4 _17227 = heap_Texture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((min((((_164 + 1888u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0))), NULL_SLOT)).Load(int3(uint2(_249, _250), 0u));
                float _17229 = _17227.x;
                uint _17230 = asuint(_17229);
                precise float _17232 = exp2((_17223 == 0.0f) ? 0.0f : _17224) + asfloat(heap_ByteAddressBuffer(_17001).Load<uint>((min(((_17079 < _17010) ? 584u : _17079), 2147483584u) >> 2u) * 4 + 0));
                float _17233 = clamp(_17232, 0.0f, 1.0f);
                precise float _17234 = asfloat(heap_ByteAddressBuffer(_17001).Load<uint>((min(((_17071 < _17010) ? 580u : _17071), 2147483584u) >> 2u) * 4 + 0)) - _17233;
                float _17236 = mad(_17234, asfloat(_17158), _17233);
                precise float _17237 = _17206.z - _17210;
                float _17238 = mad(_17237, _17236, _17210);
                float _17247 = (((_17211 | _17230) & 2147483647u) == 0u) ? asfloat(_17211 & _17230) : max(asfloat(_17211), _17229);
                bool _17248 = 0.0f < _17247;
                uint _17279;
                if (_17248)
                {
                    uint _17253 = asuint(asfloat(table_lists.Load<uint>((_169 >> 2u) * 4 + 0)));
                    bool _17255 = (_17253 >> 31u) != 0u;
                    uint _17259 = min((_17255 ? HEAP_VIEW_SLOT : _17253), NULL_SLOT);
                    uint _17263 = min(((_17255 ? (_17253 << 4u) : 0u) + 192u), 2147483584u) >> 2u;
                    float4 _17271 = asfloat(uint4(_189, _189, heap_ByteAddressBuffer(_17259).Load<uint>((_17263 + 2u) * 4 + 0), heap_ByteAddressBuffer(_17259).Load<uint>((_17263 + 3u) * 4 + 0)));
                    float _17273 = _17271.w;
                    precise float _17274 = _17271.z - _17273;
                    precise float _17275 = _17273 - _17238;
                    _17279 = asuint(mad(mad(_17274, _17236, _17275), _17247, _17238));
                }
                else
                {
                    _17279 = asuint(_17238);
                }
                float _17295 = asfloat(_17279);
                precise float _17296 = (-0.0f) - _17295;
                uint _17305 = asuint(heap_Buffer_float4(min(asuint(asfloat(table_lists.Load<uint>((min((((_164 + 576u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0))), NULL_SLOT)).Load(min((((127u & _249) | (114688u & (_226 << 11u))) | (16256u & (_250 << 7u))), 134217727u)).x);
                float _17314 = sqrt(mad(_17296, _17295, 1.0f));
                precise float _17315 = 0.5f + float(_17305 & 255u);
                precise float _17316 = 0.5f + float((_17305 >> 8u) & 255u);
                precise float _17317 = 0.5f + float((_17305 >> 16u) & 255u);
                uint _17318 = asuint(_17317);
                float _17319 = mad(0.0078125f, _17315, -1.0f);
                uint _17320 = asuint(_17319);
                float _17321 = mad(0.0078125f, _17316, -1.0f);
                precise float _17323 = 0.00390625f * _17317;
                bool _17328 = abs(_17319) > abs(_17321);
                precise float _17329 = 1.0f / _17319;
                float _17332 = asfloat(_17328 ? asuint(_17329) : _17318);
                precise float _17333 = _17321 * _17332;
                uint _17339 = _17328 ? asuint(((_17321 == 0.0f) || (_17332 == 0.0f)) ? 0.0f : _17333) : asuint(_17321);
                float _17340 = asfloat(_17339);
                precise float _17341 = 0.785398185253143310546875f * _17340;
                uint _17345 = _17328 ? asuint((_17340 == 0.0f) ? 0.0f : _17341) : _17318;
                bool _17346 = !_17328;
                precise float _17347 = 1.0f / _17340;
                float _17350 = asfloat(_17346 ? asuint(_17347) : _17345);
                precise float _17351 = _17319 * _17350;
                uint _17378 = min((((_164 + 1344u) >> 5u) << 2u), 2147483584u);
                float _17399 = asfloat(_17346 ? asuint(mad(asfloat(_17346 ? asuint(((_17319 == 0.0f) || (_17350 == 0.0f)) ? 0.0f : _17351) : _17320), -0.785398185253143310546875f, 1.57079637050628662109375f)) : _17345);
                precise float _17400 = 0.15915493667125701904296875f * _17399;
                float _17403 = asfloat(_17346 ? _17339 : _17320);
                precise float _17404 = _17403 * _17314;
                float _17408 = ((_17403 == 0.0f) || (_17314 == 0.0f)) ? 0.0f : _17404;
                precise float _17410 = (-0.0f) - trunc((_17399 == 0.0f) ? 0.0f : _17400);
                float _17411 = mad(_17399, 0.15915493667125701904296875f, _17410);
                precise float _17413 = _17411 - round(_17411);
                float _17415 = (_17411 == 0.0f) ? _17411 : _17413;
                precise float _17416 = _17415 * 6.283185482025146484375f;
                float _17418 = abs(_17415);
                float _17420 = (_17418 == 0.5f) ? 0.0f : sin(_17416);
                float4 _17421 = heap_Texture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((min((((_164 + 960u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0))), NULL_SLOT)).Load(int3(uint2(_249, _250), 0u));
                float _17423 = _17421.w;
                float4 _17428 = heap_Texture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((min((((_164 + 1088u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0))), NULL_SLOT)).Load(int3(uint2(_249, _250), 0u));
                uint _17433 = asuint(_17428.z);
                float _17434 = _17428.w;
                uint _17435 = asuint(_17434);
                float _17438 = (_17418 == 0.25f) ? 0.0f : cos(_17416);
                precise float _17439 = _17408 * _17420;
                bool _17440 = _17408 == 0.0f;
                float _17443 = (_17440 || (_17420 == 0.0f)) ? 0.0f : _17439;
                precise float _17444 = _17408 * _17438;
                float _17447 = (_17440 || (_17438 == 0.0f)) ? 0.0f : _17444;
                precise float _17448 = (-0.0f) - _17443;
                precise float _17450 = 255.0f * _16797;
                precise float _17453 = 255.0f * _16798;
                precise float _17456 = (-0.0f) - _17447;
                uint _17462 = min((((_105 + 480u) >> 5u) << 2u), 2147483584u);
                uint _17467 = asuint(asfloat(table_lists.Load<uint>((_17462 >> 2u) * 4 + 0)));
                bool _17469 = (_17467 >> 31u) != 0u;
                uint _17472 = _17469 ? (_17467 << 4u) : 0u;
                uint _17473 = min((_17469 ? HEAP_VIEW_SLOT : _17467), NULL_SLOT);
                uint _17477 = min((_17472 + 208u), 2147483584u) >> 2u;
                float3 _17487 = asfloat(uint3(heap_ByteAddressBuffer(_17473).Load<uint>(_17477 * 4 + 0), heap_ByteAddressBuffer(_17473).Load<uint>((_17477 + 1u) * 4 + 0), heap_ByteAddressBuffer(_17473).Load<uint>((_17477 + 2u) * 4 + 0)));
                uint _17493 = min((_17472 + 224u), 2147483584u) >> 2u;
                float3 _17503 = asfloat(uint3(heap_ByteAddressBuffer(_17473).Load<uint>(_17493 * 4 + 0), heap_ByteAddressBuffer(_17473).Load<uint>((_17493 + 1u) * 4 + 0), heap_ByteAddressBuffer(_17473).Load<uint>((_17493 + 2u) * 4 + 0)));
                float _17507 = sqrt(mad(_17456, _17447, mad(_17448, _17443, 1.0f)));
                precise float _17508 = _16807 * _17507;
                bool _17510 = _17507 == 0.0f;
                precise float _17513 = _16778 * _17507;
                precise float _17517 = _16792 * _17507;
                precise float _17521 = (-0.0f) - (((_16778 == 0.0f) || _17510) ? 0.0f : _17513);
                precise float _17523 = (-0.0f) - (((_16807 == 0.0f) || _17510) ? 0.0f : _17508);
                float _17526 = mad(_17503.x, _17443, mad(_17487.x, _17447, _17521));
                uint _17527 = asuint(_17526);
                float _17528 = mad(_17503.z, _17443, mad(_17487.z, _17447, _17523));
                uint _17529 = asuint(_17528);
                precise float _17530 = 255.0f * _17423;
                precise float _17533 = (-0.0f) - (((_16792 == 0.0f) || _17510) ? 0.0f : _17517);
                float _17539 = mad(_17503.y, _17443, mad(_17487.y, _17447, _17533));
                uint _17540 = asuint(_17539);
                uint _17541 = 31u & uint((_17423 == 0.0f) ? 0.0f : _17530);
                uint _17582;
                if (0u != _17541)
                {
                    uint _32746;
                    if (1u != _17541)
                    {
                        uint _32745;
                        if (2u != _17541)
                        {
                            uint _32744;
                            if (3u != _17541)
                            {
                                uint _32743;
                                if (4u != _17541)
                                {
                                    uint _32742;
                                    if (5u != _17541)
                                    {
                                        uint _32741;
                                        if (6u != _17541)
                                        {
                                            uint _32740;
                                            if (7u != _17541)
                                            {
                                                uint _32739;
                                                if (8u != _17541)
                                                {
                                                    uint _32738;
                                                    if (9u != _17541)
                                                    {
                                                        uint _32737;
                                                        if (10u != _17541)
                                                        {
                                                            uint _32736;
                                                            if (11u != _17541)
                                                            {
                                                                uint _32735;
                                                                if (12u != _17541)
                                                                {
                                                                    uint _32734;
                                                                    if (28u != _17541)
                                                                    {
                                                                        uint _32733;
                                                                        if (29u != _17541)
                                                                        {
                                                                            uint _32732;
                                                                            if (13u != _17541)
                                                                            {
                                                                                uint _32731;
                                                                                if (14u != _17541)
                                                                                {
                                                                                    uint _32730;
                                                                                    if (15u != _17541)
                                                                                    {
                                                                                        uint _32729;
                                                                                        if (16u != _17541)
                                                                                        {
                                                                                            uint _32728;
                                                                                            if (17u != _17541)
                                                                                            {
                                                                                                uint _32727;
                                                                                                if (18u != _17541)
                                                                                                {
                                                                                                    uint _32726;
                                                                                                    if (19u != _17541)
                                                                                                    {
                                                                                                        uint _32725;
                                                                                                        if (20u != _17541)
                                                                                                        {
                                                                                                            uint _32724;
                                                                                                            if (21u != _17541)
                                                                                                            {
                                                                                                                uint _32723;
                                                                                                                if (22u != _17541)
                                                                                                                {
                                                                                                                    uint _32722;
                                                                                                                    if (23u != _17541)
                                                                                                                    {
                                                                                                                        bool _17568 = 24u != _17541;
                                                                                                                        uint _17569 = _17568 ? 33280u : 32832u;
                                                                                                                        bool _17570 = 25u != _17541;
                                                                                                                        bool _17572 = _17568 && _17570;
                                                                                                                        _32722 = _17572 ? ((_17568 && (_17570 && (26u != _17541))) ? (_17572 ? ((_17568 && (_17570 && (27u == _17541))) ? 135184u : 0u) : _17569) : 135168u) : _17569;
                                                                                                                    }
                                                                                                                    else
                                                                                                                    {
                                                                                                                        _32722 = 576u;
                                                                                                                    }
                                                                                                                    _32723 = _32722;
                                                                                                                }
                                                                                                                else
                                                                                                                {
                                                                                                                    _32723 = 1570u;
                                                                                                                }
                                                                                                                _32724 = _32723;
                                                                                                            }
                                                                                                            else
                                                                                                            {
                                                                                                                _32724 = 1058u;
                                                                                                            }
                                                                                                            _32725 = _32724;
                                                                                                        }
                                                                                                        else
                                                                                                        {
                                                                                                            _32725 = 10u;
                                                                                                        }
                                                                                                        _32726 = _32725;
                                                                                                    }
                                                                                                    else
                                                                                                    {
                                                                                                        _32726 = 44u;
                                                                                                    }
                                                                                                    _32727 = _32726;
                                                                                                }
                                                                                                else
                                                                                                {
                                                                                                    _32727 = 12u;
                                                                                                }
                                                                                                _32728 = _32727;
                                                                                            }
                                                                                            else
                                                                                            {
                                                                                                _32728 = 4097u;
                                                                                            }
                                                                                            _32729 = _32728;
                                                                                        }
                                                                                        else
                                                                                        {
                                                                                            _32729 = 3u;
                                                                                        }
                                                                                        _32730 = _32729;
                                                                                    }
                                                                                    else
                                                                                    {
                                                                                        _32730 = 98305u;
                                                                                    }
                                                                                    _32731 = _32730;
                                                                                }
                                                                                else
                                                                                {
                                                                                    _32731 = 32769u;
                                                                                }
                                                                                _32732 = _32731;
                                                                            }
                                                                            else
                                                                            {
                                                                                _32732 = 5u;
                                                                            }
                                                                            _32733 = _32732;
                                                                        }
                                                                        else
                                                                        {
                                                                            _32733 = 8224u;
                                                                        }
                                                                        _32734 = _32733;
                                                                    }
                                                                    else
                                                                    {
                                                                        _32734 = 262144u;
                                                                    }
                                                                    _32735 = _32734;
                                                                }
                                                                else
                                                                {
                                                                    _32735 = 98304u;
                                                                }
                                                                _32736 = _32735;
                                                            }
                                                            else
                                                            {
                                                                _32736 = 32768u;
                                                            }
                                                            _32737 = _32736;
                                                        }
                                                        else
                                                        {
                                                            _32737 = 16384u;
                                                        }
                                                        _32738 = _32737;
                                                    }
                                                    else
                                                    {
                                                        _32738 = 512u;
                                                    }
                                                    _32739 = _32738;
                                                }
                                                else
                                                {
                                                    _32739 = 4096u;
                                                }
                                                _32740 = _32739;
                                            }
                                            else
                                            {
                                                _32740 = 8u;
                                            }
                                            _32741 = _32740;
                                        }
                                        else
                                        {
                                            _32741 = 128u;
                                        }
                                        _32742 = _32741;
                                    }
                                    else
                                    {
                                        _32742 = 16u;
                                    }
                                    _32743 = _32742;
                                }
                                else
                                {
                                    _32743 = 64u;
                                }
                                _32744 = _32743;
                            }
                            else
                            {
                                _32744 = 2u;
                            }
                            _32745 = _32744;
                        }
                        else
                        {
                            _32745 = 4u;
                        }
                        _32746 = _32745;
                    }
                    else
                    {
                        _32746 = 1u;
                    }
                    _17582 = _32746;
                }
                else
                {
                    _17582 = 0u;
                }
                uint _17587 = asuint(asfloat(table_lists.Load<uint>((_139 >> 2u) * 4 + 0)));
                uint _17588 = min(_17587, NULL_SLOT);
                uint _17597 = asuint(asfloat(view_shifts.Load<uint>((min((min(_17587, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                uint _17598 = 68u + _17597;
                float _17605 = asfloat(heap_ByteAddressBuffer(_17588).Load<uint>((min(((_17598 < _17597) ? 68u : _17598), 2147483584u) >> 2u) * 4 + 0));
                uint _17606 = 72u + _17597;
                uint _17614 = 76u + _17597;
                float _17621 = asfloat(heap_ByteAddressBuffer(_17588).Load<uint>((min(((_17614 < _17597) ? 76u : _17614), 2147483584u) >> 2u) * 4 + 0));
                uint _17622 = 80u + _17597;
                float _17629 = asfloat(heap_ByteAddressBuffer(_17588).Load<uint>((min(((_17622 < _17597) ? 80u : _17622), 2147483584u) >> 2u) * 4 + 0));
                float _17630 = float(int(_249));
                float _17631 = float(int(_250));
                uint _17637 = min(asuint(asfloat(table_lists.Load<uint>((_17378 >> 2u) * 4 + 0))), NULL_SLOT);
                precise float _17652 = _17605 + (-1.0f);
                precise float _17653 = asfloat(heap_ByteAddressBuffer(_17588).Load<uint>((min(((_17606 < _17597) ? 72u : _17606), 2147483584u) >> 2u) * 4 + 0)) + (-1.0f);
                uint _17655 = uint(int(_17653));
                uint _17656 = uint(int(_17652));
                precise float _17657 = _17630 + 0.5f;
                precise float _17658 = _17657 * 2.0f;
                uint _17659 = (_17630 == _17652) ? 4294967295u : 1u;
                uint _17662 = (int(_250) < int(0u)) ? _250 : 0u;
                uint _17664 = (int(_250) > int(0u)) ? _250 : 0u;
                uint _17666 = (int(_17664) < int(_17655)) ? _17664 : _17655;
                precise float _17669 = _17631 + 0.5f;
                precise float _17670 = _17669 * 2.0f;
                float _17671 = mad(_17658, _17621, -1.0f);
                uint _17672 = _17659 + _249;
                uint _17673 = (_17631 == _17653) ? 4294967295u : 1u;
                precise float _17675 = float(int(_17659)) * 2.0f;
                precise float _17676 = (-0.0f) - _17670;
                float _17677 = mad(_17676, _17629, 1.0f);
                uint _17679 = (int(_17672) < int(0u)) ? _17672 : 0u;
                uint _17681 = (int(_17672) > int(0u)) ? _17672 : 0u;
                uint _17683 = (int(_17681) < int(_17656)) ? _17681 : _17656;
                uint _17686 = _17673 + _250;
                uint _17688 = (int(_249) < int(0u)) ? _249 : 0u;
                uint _17690 = (int(_249) > int(0u)) ? _249 : 0u;
                uint _17692 = (int(_17690) < int(_17656)) ? _17690 : _17656;
                precise float _17696 = float(int(_17673)) * 2.0f;
                float _17697 = mad(_17621, _17675, _17671);
                uint _17700 = (int(_17686) < int(0u)) ? _17686 : 0u;
                uint _17702 = (int(_17686) > int(0u)) ? _17686 : 0u;
                uint _17704 = (int(_17702) < int(_17655)) ? _17702 : _17655;
                float4 _17715 = heap_Texture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((min((((_164 + 1152u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0))), NULL_SLOT)).Load(int3(uint2(_249, _250), 0u));
                float _17717 = _17715.x;
                float _17718 = _17715.y;
                float _17719 = _17715.z;
                uint _17721 = 8u + _17597;
                float _17728 = asfloat(heap_ByteAddressBuffer(_17588).Load<uint>((min(((_17721 < _17597) ? 8u : _17721), 2147483584u) >> 2u) * 4 + 0));
                uint _17729 = 12u + _17597;
                uint _17737 = 16u + _17597;
                float _17744 = asfloat(heap_ByteAddressBuffer(_17588).Load<uint>((min(((_17737 < _17597) ? 16u : _17737), 2147483584u) >> 2u) * 4 + 0));
                uint _17745 = 20u + _17597;
                float _17752 = asfloat(heap_ByteAddressBuffer(_17588).Load<uint>((min(((_17745 < _17597) ? 20u : _17745), 2147483584u) >> 2u) * 4 + 0));
                uint _17753 = 24u + _17597;
                float _17760 = asfloat(heap_ByteAddressBuffer(_17588).Load<uint>((min(((_17753 < _17597) ? 24u : _17753), 2147483584u) >> 2u) * 4 + 0));
                uint _17761 = 28u + _17597;
                float _17768 = asfloat(heap_ByteAddressBuffer(_17588).Load<uint>((min(((_17761 < _17597) ? 28u : _17761), 2147483584u) >> 2u) * 4 + 0));
                uint _17769 = 32u + _17597;
                float _17776 = asfloat(heap_ByteAddressBuffer(_17588).Load<uint>((min(((_17769 < _17597) ? 32u : _17769), 2147483584u) >> 2u) * 4 + 0));
                uint _17777 = 36u + _17597;
                float _17784 = asfloat(heap_ByteAddressBuffer(_17588).Load<uint>((min(((_17777 < _17597) ? 36u : _17777), 2147483584u) >> 2u) * 4 + 0));
                precise float _17786 = asfloat(heap_ByteAddressBuffer(_17588).Load<uint>((min(((_17729 < _17597) ? 12u : _17729), 2147483584u) >> 2u) * 4 + 0)) + 1.0f;
                precise float _17789 = (-0.0f) - _17696;
                float _17790 = mad(_17789, _17629, _17677);
                precise float _17792 = _17786 - asfloat(2147483647u & asuint(heap_Texture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((_17378 >> 2u) * 4 + 0))), NULL_SLOT)).Load(int3(uint2(_249, _250), 0u)).x));
                precise float _17796 = 1.0f / _17792;
                precise float _17798 = _17728 * _17796;
                bool _17799 = _17728 == 0.0f;
                float _17802 = (_17799 || (_17796 == 0.0f)) ? 0.0f : _17798;
                precise float _17803 = _17802 * _16810;
                bool _17804 = _17802 == 0.0f;
                precise float _17807 = _17802 * _16879;
                precise float _17810 = _17802 * _16811;
                precise float _17814 = _17786 - abs(heap_Texture2D_float4(_17637).Load(int3(uint2((int(_17679) > int(_17683)) ? _17679 : _17683, (int(_17662) > int(_17666)) ? _17662 : _17666), 0u)).x);
                precise float _17816 = _17786 - abs(heap_Texture2D_float4(_17637).Load(int3(uint2((int(_17688) > int(_17692)) ? _17688 : _17692, (int(_17700) > int(_17704)) ? _17700 : _17704), 0u)).x);
                precise float _17817 = 1.0f / _17814;
                precise float _17819 = 255.0f * _17717;
                precise float _17822 = 255.0f * _17718;
                precise float _17826 = 1.0f / _17816;
                precise float _17827 = 255.0f * _17719;
                precise float _17833 = _17728 * _17817;
                float _17836 = (_17799 || (_17817 == 0.0f)) ? 0.0f : _17833;
                precise float _17839 = 1.0f - _17715.w;
                uint _17840 = asuint(_17839);
                uint _17842 = (uint((_17718 == 0.0f) ? 0.0f : _17822) << 8u) | uint((_17717 == 0.0f) ? 0.0f : _17819);
                precise float _17843 = _17728 * _17826;
                float _17846 = (_17799 || (_17826 == 0.0f)) ? 0.0f : _17843;
                precise float _17847 = (-0.0f) - ((_17804 || _16814) ? 0.0f : _17810);
                float _17848 = mad(mad(_16736, _17697, mad(_16744, _17677, _16752)), _17836, _17847);
                precise float _17849 = (-0.0f) - ((_17804 || _16882) ? 0.0f : _17807);
                float _17850 = mad(mad(_17768, _17697, mad(_17776, _17677, _17784)), _17836, _17849);
                precise float _17853 = (-0.0f) - ((_17804 || _16893) ? 0.0f : _17803);
                float _17854 = mad(mad(_17744, _17671, mad(_17752, _17790, _17760)), _17846, _17853);
                float _17855 = mad(mad(_17744, _17697, mad(_17752, _17677, _17760)), _17836, _17853);
                float _17856 = mad(mad(_16736, _17671, mad(_16744, _17790, _16752)), _17846, _17847);
                float _17858 = mad(mad(_17768, _17671, mad(_17776, _17790, _17784)), _17846, _17849);
                precise float _17859 = _17854 * _17848;
                precise float _17866 = _17856 * _17850;
                precise float _17872 = (-0.0f) - (((_17854 == 0.0f) || (_17848 == 0.0f)) ? 0.0f : _17859);
                float _17873 = mad(_17856, _17855, _17872);
                precise float _17874 = _17858 * _17855;
                precise float _17879 = (-0.0f) - (((_17856 == 0.0f) || (_17850 == 0.0f)) ? 0.0f : _17866);
                float _17880 = mad(_17858, _17848, _17879);
                float _17882 = mad(0.0004884005174972116947174072265625f, float(4095u & _17842), -1.0f);
                precise float _17883 = _17873 * _17873;
                bool _17884 = _17873 == 0.0f;
                precise float _17886 = (-0.0f) - (((_17858 == 0.0f) || (_17855 == 0.0f)) ? 0.0f : _17874);
                float _17887 = mad(_17854, _17850, _17886);
                float _17889 = mad(0.0004884005174972116947174072265625f, float((((uint((_17719 == 0.0f) ? 0.0f : _17827) << 16u) | _17842) >> 12u) & 4095u), -1.0f);
                precise float _17891 = 1.0f - abs(_17882);
                precise float _17895 = _17891 - abs(_17889);
                precise float _17897 = (-0.0f) - _17895;
                float _17903 = clamp(((asuint(_17897) & 2147483647u) == 0u) ? _17897 : max(_17897, _17897), 0.0f, 1.0f);
                float _17904 = rsqrt(mad(_17887, _17887, mad(_17880, _17880, _17884 ? 0.0f : _17883)));
                precise float _17905 = (-0.0f) - _17903;
                precise float _17908 = ((0.0f <= _17889) ? _17905 : _17903) + _17889;
                float _17909 = asfloat((_17659 != _17673) ? 3212836864u : 1065353216u);
                precise float _17910 = _17904 * _17909;
                float _17914 = ((_17904 == 0.0f) || (_17909 == 0.0f)) ? 0.0f : _17910;
                precise float _17916 = _17914 * _17873;
                bool _17917 = _17914 == 0.0f;
                float _17919 = (_17917 || _17884) ? 0.0f : _17916;
                precise float _17920 = ((0.0f <= _17882) ? _17905 : _17903) + _17882;
                precise float _17921 = _17908 * _17908;
                bool _17922 = _17908 == 0.0f;
                precise float _17924 = _17914 * _17880;
                float _17927 = (_17917 || (_17880 == 0.0f)) ? 0.0f : _17924;
                precise float _17928 = _17914 * _17887;
                float _17931 = (_17917 || (_17887 == 0.0f)) ? 0.0f : _17928;
                precise float _17932 = _17919 * _17919;
                bool _17933 = _17919 == 0.0f;
                float _17939 = rsqrt(mad(_17895, _17895, mad(_17920, _17920, _17922 ? 0.0f : _17921)));
                float _17940 = rsqrt(mad(_17931, _17931, mad(_17927, _17927, _17933 ? 0.0f : _17932)));
                precise float _17942 = _17920 * _17939;
                bool _17944 = _17939 == 0.0f;
                precise float _17948 = _17908 * _17939;
                float _17950 = (_17922 || _17944) ? 0.0f : _17948;
                uint _17951 = asuint(_17950);
                precise float _17952 = _17939 * _17895;
                float _17955 = (_17944 || (_17895 == 0.0f)) ? 0.0f : _17952;
                uint _17956 = asuint(_17955);
                precise float _17957 = _17927 * _17940;
                bool _17959 = _17940 == 0.0f;
                precise float _17962 = _17919 * _17940;
                float _17964 = (_17933 || _17959) ? 0.0f : _17962;
                uint _17965 = asuint(_17964);
                precise float _17966 = _17931 * _17940;
                uint _18853;
                uint _18854;
                uint _18855;
                uint _18856;
                uint _18857;
                uint _18858;
                uint _18859;
                if (0u == (128u & _17582))
                {
                    uint _17983 = 9216u & _17582;
                    float4 _17984 = heap_Texture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((min((((_164 + 1856u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0))), NULL_SLOT)).Load(int3(uint2(_249, _250), 0u));
                    float _17986 = _17984.x;
                    float _17987 = _17984.y;
                    uint _17988 = asuint(_17987);
                    float _17989 = _17984.z;
                    float _17991 = _17984.w;
                    uint _17992 = asuint(_17991);
                    bool _17993 = 0u == _17983;
                    uint _18185;
                    uint _18186;
                    uint _18187;
                    uint _18188;
                    uint _18189;
                    uint _18190;
                    if (_17993)
                    {
                        uint _17994 = 5u & _17582;
                        uint _32698;
                        uint _32700;
                        uint _32702;
                        uint _32704;
                        uint _32706;
                        uint _32708;
                        if (5u != _17994)
                        {
                            uint _17996 = 32769u & _17582;
                            uint _17998 = 4097u & _17582;
                            bool _17999 = 32769u != _17996;
                            bool _18000 = 3u != (3u & _17582);
                            bool _18001 = 4097u != _17998;
                            uint _32697;
                            uint _32699;
                            uint _32701;
                            uint _32703;
                            uint _32705;
                            uint _32707;
                            if (_17999 ? (_18000 ? (!_18001) : true) : true)
                            {
                                _32697 = _17996;
                                _32699 = _17582;
                                _32701 = 0u;
                                _32703 = _17998;
                                _32705 = _17435;
                                _32707 = 0u;
                            }
                            else
                            {
                                uint _18005 = 12u & _17582;
                                bool _18006 = 12u == _18005;
                                uint _18078;
                                uint _18079;
                                uint _18080;
                                uint _18081;
                                if (_18006)
                                {
                                    uint _18070;
                                    uint _18071;
                                    if (1u == (1u & (_17582 >> 5u)))
                                    {
                                        precise float _18010 = 255.0f * _17989;
                                        precise float _18013 = 255.0f * _17991;
                                        uint _18017 = uint((_17991 == 0.0f) ? 0.0f : _18013);
                                        bool _18020 = 32767u < ((_18017 << 8u) + uint((_17989 == 0.0f) ? 0.0f : _18010));
                                        uint _18045;
                                        if (_18020)
                                        {
                                            uint _18025 = asuint(asfloat(table_lists.Load<uint>((_16638 >> 2u) * 4 + 0)));
                                            uint _18026 = min(_18025, NULL_SLOT);
                                            uint _18035 = asuint(asfloat(view_shifts.Load<uint>((min((min(_18025, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                                            uint _18036 = 1504u + _18035;
                                            _18045 = asuint(asfloat(heap_ByteAddressBuffer(_18026).Load<uint>((min(((_18036 < _18035) ? 1504u : _18036), 2147483584u) >> 2u) * 4 + 0)));
                                        }
                                        else
                                        {
                                            _18045 = 0u;
                                        }
                                        uint _32720;
                                        uint _32721;
                                        if (_18020)
                                        {
                                            _32720 = _18017;
                                            _32721 = _18045;
                                        }
                                        else
                                        {
                                            uint _18050 = asuint(asfloat(table_lists.Load<uint>((_16638 >> 2u) * 4 + 0)));
                                            uint _18051 = min(_18050, NULL_SLOT);
                                            uint _18060 = asuint(asfloat(view_shifts.Load<uint>((min((min(_18050, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                                            uint _18061 = 1508u + _18060;
                                            _32720 = _18017;
                                            _32721 = asuint(asfloat(heap_ByteAddressBuffer(_18051).Load<uint>((min(((_18061 < _18060) ? 1508u : _18061), 2147483584u) >> 2u) * 4 + 0)));
                                        }
                                        _18070 = _32720;
                                        _18071 = _32721;
                                    }
                                    else
                                    {
                                        _18070 = _18005;
                                        _18071 = 0u;
                                    }
                                    uint _18072 = 16u | _17582;
                                    _18078 = (_17999 && (_18000 && (_18001 && (0.0f < _17434)))) ? _18072 : _17582;
                                    _18079 = _18070;
                                    _18080 = _18072;
                                    _18081 = _18071;
                                }
                                else
                                {
                                    _18078 = _17541;
                                    _18079 = _18005;
                                    _18080 = _17998;
                                    _18081 = 0u;
                                }
                                uint _18174;
                                uint _18175;
                                uint _18176;
                                uint _18177;
                                uint _18178;
                                if (_18006)
                                {
                                    _18174 = _18078;
                                    _18175 = _18079;
                                    _18176 = _18080;
                                    _18177 = _17435;
                                    _18178 = _18081;
                                }
                                else
                                {
                                    uint _18082 = 10u & _17582;
                                    bool _18083 = 10u == _18082;
                                    uint _18084 = 16u | _17582;
                                    uint _18085 = _18083 ? _18084 : _18080;
                                    bool _18086 = 0.0f < _17434;
                                    uint _18092 = _18083 ? ((_17999 && (_18000 && (_18001 && (_18083 && _18086)))) ? _18085 : _17582) : _18078;
                                    uint _32709;
                                    uint _32710;
                                    uint _32711;
                                    uint _32712;
                                    if (_18083)
                                    {
                                        _32709 = _18092;
                                        _32710 = _18082;
                                        _32711 = _18085;
                                        _32712 = _17435;
                                    }
                                    else
                                    {
                                        uint _18167;
                                        uint _18168;
                                        uint _18169;
                                        if (32832u != (32832u & _17582))
                                        {
                                            uint _18095 = 4096u & _17582;
                                            bool _18096 = 0u == _18095;
                                            uint _18139;
                                            uint _18140;
                                            uint _18141;
                                            if (_18096)
                                            {
                                                uint _18097 = 16u & _17582;
                                                bool _18098 = 0u == _18097;
                                                uint _18112;
                                                uint _18113;
                                                uint _18114;
                                                if (_18098)
                                                {
                                                    bool _18100 = 0u == (16897u & _17582);
                                                    uint _18102 = _18100 ? _18084 : _18085;
                                                    bool _18107 = _17999 && (_18000 && (_18001 && (_18100 && ((0u != _17582) && _18086))));
                                                    _18112 = _18100 ? (_18107 ? _18102 : _17582) : _17582;
                                                    _18113 = _18100 ? (_18107 ? _17435 : 0u) : 0u;
                                                    _18114 = _18102;
                                                }
                                                else
                                                {
                                                    _18112 = _18092;
                                                    _18113 = _18097;
                                                    _18114 = _18085;
                                                }
                                                uint _32717;
                                                uint _32718;
                                                uint _32719;
                                                if (_18098)
                                                {
                                                    _32717 = _18112;
                                                    _32718 = _18113;
                                                    _32719 = _18114;
                                                }
                                                else
                                                {
                                                    bool _18115 = 27u == _18112;
                                                    precise float _18116 = 255.0f * _17434;
                                                    float _18131 = asfloat(_18115 ? asuint(float((_18115 ? (((_18115 ? uint(asfloat(_18115 ? asuint((_17434 == 0.0f) ? 0.0f : _18116) : _18112)) : _18112) >> 4u) & 15u) : _18112) & 255u)) : _18112);
                                                    precise float _18132 = 0.066666670143604278564453125f * _18131;
                                                    _32717 = _17582;
                                                    _32718 = _18115 ? asuint((_18131 == 0.0f) ? 0.0f : _18132) : _17435;
                                                    _32719 = _18114;
                                                }
                                                _18139 = _32717;
                                                _18140 = _32718;
                                                _18141 = _32719;
                                            }
                                            else
                                            {
                                                _18139 = _18092;
                                                _18140 = _18095;
                                                _18141 = _18085;
                                            }
                                            uint _32714;
                                            uint _32715;
                                            uint _32716;
                                            if (_18096)
                                            {
                                                _32714 = _18140;
                                                _32715 = _18139;
                                                _32716 = _18141;
                                            }
                                            else
                                            {
                                                uint _18142 = 131088u & _17582;
                                                bool _18143 = 131088u == _18142;
                                                precise float _18144 = 255.0f * _17434;
                                                float _18159 = asfloat(_18143 ? asuint(float((_18143 ? (((_18143 ? uint(asfloat(_18143 ? asuint((_17434 == 0.0f) ? 0.0f : _18144) : _18142)) : _18142) >> 4u) & 15u) : _18142) & 255u)) : _18142);
                                                precise float _18160 = 0.066666670143604278564453125f * _18159;
                                                _32714 = _18143 ? asuint((_18159 == 0.0f) ? 0.0f : _18160) : 0u;
                                                _32715 = _17582;
                                                _32716 = _18141;
                                            }
                                            _18167 = _32714;
                                            _18168 = _32715;
                                            _18169 = _32716;
                                        }
                                        else
                                        {
                                            _18167 = 0u;
                                            _18168 = _17582;
                                            _18169 = _18085;
                                        }
                                        _32709 = _18168;
                                        _32710 = _18167;
                                        _32711 = _18169;
                                        _32712 = _18167;
                                    }
                                    _18174 = _32709;
                                    _18175 = _32710;
                                    _18176 = _32711;
                                    _18177 = _32712;
                                    _18178 = 0u;
                                }
                                _32697 = _18175;
                                _32699 = _18174;
                                _32701 = _18177;
                                _32703 = _18176;
                                _32705 = _18177;
                                _32707 = _18178;
                            }
                            _32698 = _32697;
                            _32700 = _32699;
                            _32702 = _32701;
                            _32704 = _32703;
                            _32706 = _32705;
                            _32708 = _32707;
                        }
                        else
                        {
                            _32698 = _17994;
                            _32700 = _17582;
                            _32702 = 0u;
                            _32704 = _17433;
                            _32706 = _17435;
                            _32708 = 0u;
                        }
                        _18185 = _32698;
                        _18186 = _32700;
                        _18187 = _32702;
                        _18188 = _32704;
                        _18189 = _32706;
                        _18190 = _32708;
                    }
                    else
                    {
                        _18185 = asuint(((_17920 == 0.0f) || _17944) ? 0.0f : _17942);
                        _18186 = _17582;
                        _18187 = asuint(_17428.y);
                        _18188 = _17433;
                        _18189 = _17435;
                        _18190 = _17983;
                    }
                    uint _32648;
                    uint _32650;
                    uint _32652;
                    uint _32654;
                    uint _32656;
                    uint _32658;
                    uint _32660;
                    if (_17993)
                    {
                        _32648 = _18186;
                        _32650 = _17988;
                        _32652 = _18187;
                        _32654 = _18190;
                        _32656 = _16907;
                        _32658 = _16911;
                        _32660 = _16916;
                    }
                    else
                    {
                        uint _18204 = uint(mad(_17605, _252, _251));
                        uint _18212 = (1u << (_18204 & 31u)) & asuint(heap_Buffer_float4(min(asuint(asfloat(table_lists.Load<uint>((min((((_164 + 160u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0))), NULL_SLOT)).Load(min((_18204 >> 5u), 134217727u)).x);
                        uint _18213 = 8192u & _18186;
                        bool _18214 = 0u != _18212;
                        bool _18215 = 0u == _18213;
                        uint _18725;
                        uint _18726;
                        uint _18727;
                        uint _18728;
                        uint _18729;
                        uint _18730;
                        uint _18731;
                        uint _18732;
                        uint _18733;
                        uint _18734;
                        uint _18735;
                        uint _18736;
                        uint _18737;
                        if (_18215)
                        {
                            uint _32672;
                            uint _32673;
                            uint _32675;
                            uint _32676;
                            uint _32677;
                            uint _32678;
                            uint _32679;
                            uint _32680;
                            uint _32681;
                            uint _32682;
                            uint _32683;
                            uint _32684;
                            if (1u == (1u & (_18186 >> 10u)))
                            {
                                uint _18223 = asuint(asfloat(table_lists.Load<uint>((_16638 >> 2u) * 4 + 0)));
                                uint _18224 = min(_18223, NULL_SLOT);
                                uint _18233 = asuint(asfloat(view_shifts.Load<uint>((min((min(_18223, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                                precise float _18234 = 255.0f * _17987;
                                precise float _18237 = 255.0f * _16795;
                                precise float _18240 = 255.0f * _17986;
                                uint _18243 = uint((_17987 == 0.0f) ? 0.0f : _18234);
                                uint _18250 = ((_18243 << 8u) & 1792u) | uint((_17986 == 0.0f) ? 0.0f : _18240);
                                uint _18252 = 1500u + _18233;
                                uint _18262 = (0u == (8u & _18243)) ? asuint(_17989) : 0u;
                                bool _18263 = 2047u != _18250;
                                uint _18507;
                                uint _18508;
                                uint _18509;
                                uint _18510;
                                uint _18511;
                                uint _18512;
                                uint _18513;
                                uint _18514;
                                uint _18515;
                                uint _18516;
                                uint _18517;
                                uint _18518;
                                if (_18263)
                                {
                                    uint _18272 = asuint(asfloat(table_lists.Load<uint>((min((((_164 + 480u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                                    uint _18273 = min(_18272, NULL_SLOT);
                                    uint _18282 = asuint(asfloat(view_shifts.Load<uint>((min((min(_18272, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                                    uint _18283 = _18250 * 32u;
                                    uint _18284 = _18283 + _18282;
                                    uint _18288 = min(((_18284 < _18282) ? _18283 : _18284), 2147483584u) >> 2u;
                                    float3 _18298 = asfloat(uint3(heap_ByteAddressBuffer(_18273).Load<uint>(_18288 * 4 + 0), heap_ByteAddressBuffer(_18273).Load<uint>((_18288 + 1u) * 4 + 0), heap_ByteAddressBuffer(_18273).Load<uint>((_18288 + 2u) * 4 + 0)));
                                    float _18299 = _18298.x;
                                    float _18300 = _18298.y;
                                    float _18301 = _18298.z;
                                    uint _18302 = _18283 + 12u;
                                    uint _18303 = _18302 + _18282;
                                    uint _18307 = min(((_18303 < _18282) ? _18302 : _18303), 2147483584u) >> 2u;
                                    float3 _18317 = asfloat(uint3(heap_ByteAddressBuffer(_18273).Load<uint>(_18307 * 4 + 0), heap_ByteAddressBuffer(_18273).Load<uint>((_18307 + 1u) * 4 + 0), heap_ByteAddressBuffer(_18273).Load<uint>((_18307 + 2u) * 4 + 0)));
                                    float _18318 = _18317.x;
                                    uint _18319 = asuint(_18318);
                                    float _18320 = _18317.y;
                                    uint _18321 = asuint(_18320);
                                    float _18322 = _18317.z;
                                    uint _18323 = asuint(_18322);
                                    precise float _18324 = _18300 * _18320;
                                    bool _18325 = _18300 == 0.0f;
                                    bool _18326 = _18320 == 0.0f;
                                    precise float _18331 = (-0.0f) - mad(_18301, _18322, mad(_18299, _18318, (_18325 || _18326) ? 0.0f : _18324));
                                    float _18332 = mad(_18320, _18331, _18300);
                                    float _18333 = mad(_18318, _18331, _18299);
                                    float _18334 = mad(_18322, _18331, _18301);
                                    precise float _18335 = _18332 * _18332;
                                    bool _18336 = _18332 == 0.0f;
                                    float _18340 = rsqrt(mad(_18334, _18334, mad(_18333, _18333, _18336 ? 0.0f : _18335)));
                                    precise float _18341 = _18332 * _18340;
                                    bool _18342 = _18340 == 0.0f;
                                    float _18344 = (_18336 || _18342) ? 0.0f : _18341;
                                    uint _18345 = asuint(_18344);
                                    precise float _18346 = _18334 * _18340;
                                    float _18349 = ((_18334 == 0.0f) || _18342) ? 0.0f : _18346;
                                    uint _18350 = asuint(_18349);
                                    precise float _18351 = _18322 * _18299;
                                    precise float _18356 = _18333 * _18340;
                                    float _18359 = ((_18333 == 0.0f) || _18342) ? 0.0f : _18356;
                                    uint _18360 = asuint(_18359);
                                    precise float _18361 = _18320 * _18301;
                                    precise float _18365 = (-0.0f) - (((_18322 == 0.0f) || (_18299 == 0.0f)) ? 0.0f : _18351);
                                    float _18366 = mad(_18318, _18301, _18365);
                                    precise float _18367 = (-0.0f) - ((_18326 || (_18301 == 0.0f)) ? 0.0f : _18361);
                                    float _18368 = mad(_18322, _18300, _18367);
                                    precise float _18369 = _18318 * _18300;
                                    precise float _18373 = _18366 * _18366;
                                    bool _18374 = _18366 == 0.0f;
                                    precise float _18376 = (-0.0f) - (((_18318 == 0.0f) || _18325) ? 0.0f : _18369);
                                    float _18377 = mad(_18320, _18299, _18376);
                                    float _18380 = rsqrt(mad(_18377, _18377, mad(_18368, _18368, _18374 ? 0.0f : _18373)));
                                    precise float _18381 = _18368 * _18380;
                                    bool _18383 = _18380 == 0.0f;
                                    float _18385 = ((_18368 == 0.0f) || _18383) ? 0.0f : _18381;
                                    uint _18386 = asuint(_18385);
                                    precise float _18387 = _18366 * _18380;
                                    float _18389 = (_18374 || _18383) ? 0.0f : _18387;
                                    uint _18390 = asuint(_18389);
                                    precise float _18391 = _18377 * _18380;
                                    float _18394 = ((_18377 == 0.0f) || _18383) ? 0.0f : _18391;
                                    uint _18395 = asuint(_18394);
                                    uint _32685;
                                    uint _32686;
                                    uint _32687;
                                    uint _32688;
                                    uint _32689;
                                    uint _32690;
                                    uint _32691;
                                    uint _32692;
                                    uint _32693;
                                    uint _32694;
                                    uint _32695;
                                    uint _32696;
                                    if (1.0f > _17989)
                                    {
                                        uint _18405 = asuint(asfloat(table_lists.Load<uint>((min((((_164 + 2112u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                                        bool _18407 = (_18405 >> 31u) != 0u;
                                        uint _18411 = min((_18407 ? HEAP_VIEW_SLOT : _18405), NULL_SLOT);
                                        uint _18415 = min(((_18407 ? (_18405 << 4u) : 0u) + 48u), 2147483584u) >> 2u;
                                        float4 _18423 = asfloat(uint4(_189, _189, heap_ByteAddressBuffer(_18411).Load<uint>((_18415 + 2u) * 4 + 0), heap_ByteAddressBuffer(_18411).Load<uint>((_18415 + 3u) * 4 + 0)));
                                        float _18424 = _18423.z;
                                        float _18425 = _18423.w;
                                        precise float _18438 = 1.0f - _17989;
                                        float _18439 = asfloat(_18187);
                                        precise float _18440 = _18425 * _18439;
                                        bool _18441 = _18425 == 0.0f;
                                        float _18445 = asfloat(_18188);
                                        precise float _18446 = _18425 * _18445;
                                        float4 _18452 = heap_Texture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((min((((_164 + 704u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0))), NULL_SLOT)).SampleLevel(_63, float2((_18441 || (_18439 == 0.0f)) ? 0.0f : _18440, (_18441 || (_18445 == 0.0f)) ? 0.0f : _18446), 0.0f);
                                        float _18456 = mad(_18452.y, 2.0f, -1.0f);
                                        float _18457 = mad(_18452.x, 2.0f, -1.0f);
                                        precise float _18458 = _18424 * _18456;
                                        bool _18459 = _18424 == 0.0f;
                                        float _18462 = (_18459 || (_18456 == 0.0f)) ? 0.0f : _18458;
                                        precise float _18463 = _18424 * _18457;
                                        float _18466 = (_18459 || (_18457 == 0.0f)) ? 0.0f : _18463;
                                        precise float _18467 = _18462 * _18389;
                                        bool _18468 = _18462 == 0.0f;
                                        precise float _18472 = _18462 * _18385;
                                        precise float _18476 = _18462 * _18394;
                                        float _18483 = mad(mad(_18466, _18344, (_18468 || (_18389 == 0.0f)) ? 0.0f : _18467), _18438, _16910);
                                        float _18484 = mad(mad(_18466, _18359, (_18468 || (_18385 == 0.0f)) ? 0.0f : _18472), _18438, _16906);
                                        float _18485 = mad(mad(_18466, _18349, (_18468 || (_18394 == 0.0f)) ? 0.0f : _18476), _18438, _16915);
                                        precise float _18486 = _18483 * _18483;
                                        bool _18487 = _18483 == 0.0f;
                                        float _18491 = rsqrt(mad(_18485, _18485, mad(_18484, _18484, _18487 ? 0.0f : _18486)));
                                        precise float _18492 = _18483 * _18491;
                                        bool _18493 = _18491 == 0.0f;
                                        precise float _18497 = _18484 * _18491;
                                        precise float _18502 = _18485 * _18491;
                                        _32685 = _18360;
                                        _32686 = _18350;
                                        _32687 = _18319;
                                        _32688 = _18321;
                                        _32689 = _18323;
                                        _32690 = asuint(((_18484 == 0.0f) || _18493) ? 0.0f : _18497);
                                        _32691 = asuint((_18487 || _18493) ? 0.0f : _18492);
                                        _32692 = asuint(((_18485 == 0.0f) || _18493) ? 0.0f : _18502);
                                        _32693 = _18345;
                                        _32694 = _18386;
                                        _32695 = _18395;
                                        _32696 = _18390;
                                    }
                                    else
                                    {
                                        _32685 = _18360;
                                        _32686 = _18350;
                                        _32687 = _18319;
                                        _32688 = _18321;
                                        _32689 = _18323;
                                        _32690 = _16907;
                                        _32691 = _16911;
                                        _32692 = _16916;
                                        _32693 = _18345;
                                        _32694 = _18386;
                                        _32695 = _18395;
                                        _32696 = _18390;
                                    }
                                    _18507 = _32685;
                                    _18508 = _32686;
                                    _18509 = _32687;
                                    _18510 = _32688;
                                    _18511 = _32689;
                                    _18512 = _32690;
                                    _18513 = _32691;
                                    _18514 = _32692;
                                    _18515 = _32693;
                                    _18516 = _32694;
                                    _18517 = _32695;
                                    _18518 = _32696;
                                }
                                else
                                {
                                    _18507 = 1065353216u;
                                    _18508 = 0u;
                                    _18509 = 0u;
                                    _18510 = 0u;
                                    _18511 = 1065353216u;
                                    _18512 = _16907;
                                    _18513 = _16911;
                                    _18514 = _16916;
                                    _18515 = 0u;
                                    _18516 = 0u;
                                    _18517 = 0u;
                                    _18518 = 1065353216u;
                                }
                                float _18519 = asfloat(_18513);
                                precise float _18520 = _17950 - _18519;
                                float _18522 = asfloat(_18512);
                                precise float _18523 = asfloat(_18185) - _18522;
                                float _18524 = asfloat(_18514);
                                precise float _18525 = _17955 - _18524;
                                float _18526 = asfloat(_18262);
                                float _18528 = mad(_18520, _17839, _18519);
                                float _18529 = mad(_18523, _17839, _18522);
                                float _18530 = mad(_18525, _17839, _18524);
                                precise float _18531 = _18528 * _18528;
                                bool _18532 = _18528 == 0.0f;
                                float _18536 = rsqrt(mad(_18530, _18530, mad(_18529, _18529, _18532 ? 0.0f : _18531)));
                                precise float _18537 = _18536 * _18529;
                                bool _18538 = _18536 == 0.0f;
                                precise float _18543 = _18536 * _18528;
                                precise float _18547 = _18536 * _18530;
                                uint _18707;
                                uint _18708;
                                uint _18709;
                                uint _18710;
                                uint _18711;
                                uint _18712;
                                if ((0.01960784383118152618408203125f < _18526) ? (!_18263) : true)
                                {
                                    _18707 = _18262;
                                    _18708 = _18250;
                                    _18709 = 1u | _18186;
                                    _18710 = _16907;
                                    _18711 = _16911;
                                    _18712 = _16916;
                                }
                                else
                                {
                                    float _18556 = mad(asfloat(_18188), 2.0f, -1.0f);
                                    float _18558 = mad(asfloat(_18187), 2.0f, -1.0f);
                                    uint _18567 = asuint(asfloat(table_lists.Load<uint>((min((((_164 + 2112u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                                    bool _18569 = (_18567 >> 31u) != 0u;
                                    uint _18573 = min((_18569 ? HEAP_VIEW_SLOT : _18567), NULL_SLOT);
                                    uint _18577 = min(((_18569 ? (_18567 << 4u) : 0u) + 80u), 2147483584u) >> 2u;
                                    float3 _18587 = asfloat(uint3(heap_ByteAddressBuffer(_18573).Load<uint>(_18577 * 4 + 0), heap_ByteAddressBuffer(_18573).Load<uint>((_18577 + 1u) * 4 + 0), heap_ByteAddressBuffer(_18573).Load<uint>((_18577 + 2u) * 4 + 0)));
                                    float _18588 = _18587.x;
                                    float _18589 = _18587.y;
                                    float _18590 = _18587.z;
                                    precise float _18591 = _18556 * _18556;
                                    float _18594 = asfloat(_18515);
                                    precise float _18595 = _18594 * _18558;
                                    bool _18597 = _18558 == 0.0f;
                                    float _18600 = asfloat(_18507);
                                    precise float _18601 = _18600 * _18558;
                                    float _18607 = mad(asfloat(_18518), _18556, ((_18594 == 0.0f) || _18597) ? 0.0f : _18595);
                                    float _18608 = asfloat(_18508);
                                    precise float _18609 = _18608 * _18558;
                                    float _18614 = mad(asfloat(_18516), _18556, ((_18600 == 0.0f) || _18597) ? 0.0f : _18601);
                                    float _18615 = sqrt(mad(_18558, _18558, (_18556 == 0.0f) ? 0.0f : _18591));
                                    precise float _18616 = _18607 * _18607;
                                    float _18620 = mad(asfloat(_18517), _18556, ((_18608 == 0.0f) || _18597) ? 0.0f : _18609);
                                    precise float _18622 = _18588 * _18615;
                                    float _18629 = log2(clamp(((_18588 == 0.0f) || (_18615 == 0.0f)) ? 0.0f : _18622, 0.0f, 1.0f));
                                    float _18630 = rsqrt(mad(_18620, _18620, mad(_18614, _18614, (_18607 == 0.0f) ? 0.0f : _18616)));
                                    precise float _18631 = _18590 * _18629;
                                    precise float _18636 = (-0.0f) - _18607;
                                    float _18637 = asfloat(_18510);
                                    precise float _18638 = (-0.0f) - _18637;
                                    float _18639 = mad(_18636, _18630, _18638);
                                    precise float _18641 = (-0.0f) - _18614;
                                    float _18642 = asfloat(_18509);
                                    precise float _18643 = (-0.0f) - _18642;
                                    float _18644 = mad(_18641, _18630, _18643);
                                    precise float _18645 = (-0.0f) - _18620;
                                    float _18646 = asfloat(_18511);
                                    precise float _18647 = (-0.0f) - _18646;
                                    float _18648 = mad(_18645, _18630, _18647);
                                    precise float _18649 = _18589 * _18639;
                                    bool _18650 = _18589 == 0.0f;
                                    precise float _18655 = _18589 * _18644;
                                    precise float _18660 = _18589 * _18648;
                                    precise float _18665 = (-0.0f) - exp2(((_18590 == 0.0f) || (_18629 == 0.0f)) ? 0.0f : _18631);
                                    float _18666 = mad(_18665, (_18650 || (_18639 == 0.0f)) ? 0.0f : _18649, mad(_18589, _18639, _18637));
                                    float _18667 = mad(_18665, (_18650 || (_18644 == 0.0f)) ? 0.0f : _18655, mad(_18589, _18644, _18642));
                                    float _18668 = mad(_18665, (_18650 || (_18648 == 0.0f)) ? 0.0f : _18660, mad(_18589, _18648, _18646));
                                    precise float _18669 = _18666 * _18666;
                                    float _18674 = rsqrt(mad(_18668, _18668, mad(_18667, _18667, (_18666 == 0.0f) ? 0.0f : _18669)));
                                    precise float _18675 = (-0.0f) - _16910;
                                    precise float _18677 = (-0.0f) - _16906;
                                    float _18680 = mad(mad(_18666, _18674, _18675), _18526, _16910);
                                    float _18681 = mad(mad(_18667, _18674, _18677), _18526, _16906);
                                    float _18683 = mad(mad(_18668, _18674, _16938), _18526, _16915);
                                    precise float _18684 = _18680 * _18680;
                                    bool _18685 = _18680 == 0.0f;
                                    float _18689 = rsqrt(mad(_18683, _18683, mad(_18681, _18681, _18685 ? 0.0f : _18684)));
                                    precise float _18692 = _18681 * _18689;
                                    bool _18694 = _18689 == 0.0f;
                                    precise float _18698 = _18680 * _18689;
                                    precise float _18702 = _18683 * _18689;
                                    _18707 = asuint(_18689);
                                    _18708 = asuint(_18681);
                                    _18709 = 2053u | _18186;
                                    _18710 = asuint(((_18681 == 0.0f) || _18694) ? 0.0f : _18692);
                                    _18711 = asuint((_18685 || _18694) ? 0.0f : _18698);
                                    _18712 = asuint(((_18683 == 0.0f) || _18694) ? 0.0f : _18702);
                                }
                                _32672 = asuint((_18538 || (_18529 == 0.0f)) ? 0.0f : _18537);
                                _32673 = _18709;
                                _32675 = (uint((_16795 == 0.0f) ? 0.0f : _18237) >> 6u) & 1u;
                                _32676 = _18707;
                                _32677 = _18708;
                                _32678 = _17840;
                                _32679 = asuint(asfloat(heap_ByteAddressBuffer(_18224).Load<uint>((min(((_18252 < _18233) ? 1500u : _18252), 2147483584u) >> 2u) * 4 + 0)));
                                _32680 = asuint((_18538 || _18532) ? 0.0f : _18543);
                                _32681 = asuint((_18538 || (_18530 == 0.0f)) ? 0.0f : _18547);
                                _32682 = _18710;
                                _32683 = _18711;
                                _32684 = _18712;
                            }
                            else
                            {
                                _32672 = _18185;
                                _32673 = _18186;
                                _32675 = 0u;
                                _32676 = _16796;
                                _32677 = _17988;
                                _32678 = 0u;
                                _32679 = 0u;
                                _32680 = _17951;
                                _32681 = _17956;
                                _32682 = _16907;
                                _32683 = _16911;
                                _32684 = _16916;
                            }
                            _18725 = _32672;
                            _18726 = _32673;
                            _18727 = 0u;
                            _18728 = _32675;
                            _18729 = _32676;
                            _18730 = _32677;
                            _18731 = _32678;
                            _18732 = _32679;
                            _18733 = _32680;
                            _18734 = _32681;
                            _18735 = _32682;
                            _18736 = _32683;
                            _18737 = _32684;
                        }
                        else
                        {
                            _18725 = _18185;
                            _18726 = _18186;
                            _18727 = _18187;
                            _18728 = _18213;
                            _18729 = _16796;
                            _18730 = _17988;
                            _18731 = _18189;
                            _18732 = _18190;
                            _18733 = _17951;
                            _18734 = _17956;
                            _18735 = _16907;
                            _18736 = _16911;
                            _18737 = _16916;
                        }
                        uint _18795;
                        uint _18796;
                        uint _18797;
                        uint _18798;
                        uint _18799;
                        uint _18800;
                        uint _18801;
                        uint _18802;
                        uint _18803;
                        uint _18804;
                        uint _18805;
                        if (_18215)
                        {
                            _18795 = _18725;
                            _18796 = _18726;
                            _18797 = _18727;
                            _18798 = _18728;
                            _18799 = _18731;
                            _18800 = _18732;
                            _18801 = _18733;
                            _18802 = _18734;
                            _18803 = _18735;
                            _18804 = _18736;
                            _18805 = _18737;
                        }
                        else
                        {
                            precise float _18738 = 255.0f * _17986;
                            uint _18741 = 16u | _18726;
                            uint _18742 = uint((_17986 == 0.0f) ? 0.0f : _18738);
                            uint _18744 = 127u & _18742;
                            uint _18746 = (_18742 & 128u) | _18212;
                            bool _18747 = 0u != _18746;
                            float _18748 = asfloat(_18729);
                            precise float _18749 = 255.0f * _18748;
                            uint _18759 = _18747 ? (((_18747 ? uint(asfloat(_18747 ? asuint((_18748 == 0.0f) ? 0.0f : _18749) : _18746)) : _18746) >> 6u) & 1u) : 0u;
                            uint _32661;
                            uint _32662;
                            uint _32663;
                            uint _32664;
                            uint _32665;
                            uint _32666;
                            uint _32667;
                            uint _32668;
                            uint _32669;
                            uint _32670;
                            uint _32671;
                            if (_18214)
                            {
                                precise float _18761 = asfloat(_18733) - _16910;
                                precise float _18763 = asfloat(_18725) - _16906;
                                precise float _18765 = asfloat(_18734) - _16915;
                                float _18766 = asfloat(_18214 ? _17840 : 0u);
                                float _18767 = mad(_18766, _18761, _16910);
                                float _18768 = mad(_18766, _18763, _16906);
                                float _18769 = mad(_18766, _18765, _16915);
                                precise float _18770 = _18767 * _18767;
                                bool _18771 = _18767 == 0.0f;
                                float _18775 = rsqrt(mad(_18769, _18769, mad(_18768, _18768, _18771 ? 0.0f : _18770)));
                                precise float _18776 = _18775 * _18768;
                                bool _18777 = _18775 == 0.0f;
                                precise float _18782 = _18775 * _18767;
                                precise float _18786 = _18775 * _18769;
                                _32661 = asuint((_18777 || (_18768 == 0.0f)) ? 0.0f : _18776);
                                _32662 = _18741;
                                _32663 = _17992;
                                _32664 = _18759;
                                _32665 = _17840;
                                _32666 = _18744;
                                _32667 = asuint((_18777 || _18771) ? 0.0f : _18782);
                                _32668 = asuint((_18777 || (_18769 == 0.0f)) ? 0.0f : _18786);
                                _32669 = _16907;
                                _32670 = _16911;
                                _32671 = _16916;
                            }
                            else
                            {
                                _32661 = _18725;
                                _32662 = _18741;
                                _32663 = _17992;
                                _32664 = _18759;
                                _32665 = 0u;
                                _32666 = _18744;
                                _32667 = _18733;
                                _32668 = _18734;
                                _32669 = _16907;
                                _32670 = _16911;
                                _32671 = _16916;
                            }
                            _18795 = _32661;
                            _18796 = _32662;
                            _18797 = _32663;
                            _18798 = _32664;
                            _18799 = _32665;
                            _18800 = _32666;
                            _18801 = _32667;
                            _18802 = _32668;
                            _18803 = _32669;
                            _18804 = _32670;
                            _18805 = _32671;
                        }
                        uint _32647;
                        uint _32649;
                        uint _32651;
                        uint _32653;
                        uint _32655;
                        uint _32657;
                        uint _32659;
                        if ((0u != _18798) ? (!(0u != ((_18796 & 1024u) | _18212))) : true)
                        {
                            _32647 = _18796;
                            _32649 = _18730;
                            _32651 = _18797;
                            _32653 = _18800;
                            _32655 = _18803;
                            _32657 = _18804;
                            _32659 = _18805;
                        }
                        else
                        {
                            float _18813 = asfloat(_18804);
                            precise float _18814 = asfloat(_18801) - _18813;
                            float _18816 = asfloat(_18803);
                            precise float _18817 = asfloat(_18795) - _18816;
                            float _18818 = asfloat(_18799);
                            float _18819 = mad(_18818, _18814, _18813);
                            float _18821 = asfloat(_18805);
                            precise float _18822 = asfloat(_18802) - _18821;
                            float _18823 = mad(_18818, _18817, _18816);
                            precise float _18824 = _18819 * _18819;
                            bool _18825 = _18819 == 0.0f;
                            float _18827 = mad(_18818, _18822, _18821);
                            float _18830 = rsqrt(mad(_18827, _18827, mad(_18823, _18823, _18825 ? 0.0f : _18824)));
                            precise float _18831 = _18830 * _18823;
                            bool _18832 = _18830 == 0.0f;
                            precise float _18837 = _18830 * _18819;
                            precise float _18841 = _18830 * _18827;
                            _32647 = _18796;
                            _32649 = _18730;
                            _32651 = _18797;
                            _32653 = _18800;
                            _32655 = asuint((_18832 || (_18823 == 0.0f)) ? 0.0f : _18831);
                            _32657 = asuint((_18832 || _18825) ? 0.0f : _18837);
                            _32659 = asuint((_18832 || (_18827 == 0.0f)) ? 0.0f : _18841);
                        }
                        _32648 = _32647;
                        _32650 = _32649;
                        _32652 = _32651;
                        _32654 = _32653;
                        _32656 = _32655;
                        _32658 = _32657;
                        _32660 = _32659;
                    }
                    _18853 = _32648;
                    _18854 = _32650;
                    _18855 = _32652;
                    _18856 = _32654;
                    _18857 = _32656;
                    _18858 = _32658;
                    _18859 = _32660;
                }
                else
                {
                    _18853 = _17582;
                    _18854 = asuint(_17940);
                    _18855 = _17435;
                    _18856 = 0u;
                    _18857 = _16907;
                    _18858 = _16911;
                    _18859 = _16916;
                }
                precise float _18860 = _17206.x - _17208;
                float _18861 = mad(_18860, _17236, _17208);
                uint _18892;
                if (_17248)
                {
                    uint _18867 = asuint(asfloat(table_lists.Load<uint>((_169 >> 2u) * 4 + 0)));
                    bool _18869 = (_18867 >> 31u) != 0u;
                    uint _18873 = min((_18869 ? HEAP_VIEW_SLOT : _18867), NULL_SLOT);
                    uint _18877 = min(((_18869 ? (_18867 << 4u) : 0u) + 192u), 2147483584u) >> 2u;
                    float2 _18884 = asfloat(uint2(heap_ByteAddressBuffer(_18873).Load<uint>(_18877 * 4 + 0), heap_ByteAddressBuffer(_18873).Load<uint>((_18877 + 1u) * 4 + 0)));
                    float _18886 = _18884.y;
                    precise float _18887 = _18884.x - _18886;
                    precise float _18888 = _18886 - _18861;
                    _18892 = asuint(mad(mad(_18887, _17236, _18888), _17247, _18861));
                }
                else
                {
                    _18892 = asuint(_18861);
                }
                precise float _18893 = _17539 * _16910;
                bool _18894 = _17539 == 0.0f;
                float _18897 = asfloat(_18855);
                float _18900 = mad(_17528, _16915, mad(_17526, _16906, (_18894 || _16919) ? 0.0f : _18893));
                uint _23732;
                uint _23733;
                uint _23734;
                uint _23735;
                uint _23736;
                bool _32398;
                bool _33058;
                if (countbits(WaveActiveBallot((0.0f == _18897) ? (!(0.0f >= _18900)) : true).x) != 0u)
                {
                    uint _18919 = asuint(heap_Texture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((_291 >> 2u) * 4 + 0))), NULL_SLOT)).Load(int3(uint2(_249, _250), 0u)).y);
                    float _18920 = asfloat(_18858);
                    precise float _18921 = _17964 * _18920;
                    bool _18926 = 0.0f < _18897;
                    float _18930 = mad(((_17931 == 0.0f) || _17959) ? 0.0f : _17966, asfloat(_18859), mad(((_17927 == 0.0f) || _17959) ? 0.0f : _17957, asfloat(_18857), ((_17964 == 0.0f) || (_18920 == 0.0f)) ? 0.0f : _18921));
                    precise float _18931 = _18930 * _18930;
                    float _18933 = (_18930 == 0.0f) ? 0.0f : _18931;
                    precise float _18935 = (-0.0f) - _18933;
                    float _18937 = clamp(mad(_18935, _18933, 1.0f), 0.0f, 1.0f);
                    uint _18943 = asuint(asfloat(table_lists.Load<uint>((_17462 >> 2u) * 4 + 0)));
                    bool _18945 = (_18943 >> 31u) != 0u;
                    uint _18949 = min((_18945 ? HEAP_VIEW_SLOT : _18943), NULL_SLOT);
                    uint _18953 = min(((_18945 ? (_18943 << 4u) : 0u) + 256u), 2147483584u) >> 2u;
                    float2 _18960 = asfloat(uint2(heap_ByteAddressBuffer(_18949).Load<uint>(_18953 * 4 + 0), heap_ByteAddressBuffer(_18949).Load<uint>((_18953 + 1u) * 4 + 0)));
                    float _18961 = _18960.x;
                    uint _18963 = 7u & _18919;
                    bool _18965 = 5u != _18963;
                    bool _18969 = 1u == (3u & _18919);
                    precise float _18970 = 0.0024999999441206455230712890625f * _16812;
                    float _18973 = asfloat((_18926 && ((0u == (3104u & _18853)) && _18965)) ? 1000593162u : 981668463u);
                    float _18974 = mad((_17317 == 0.0f) ? 0.0f : _17323, _18973, _18973);
                    uint _18975 = _18969 ? 0u : asuint(_16815 ? 0.0f : _18970);
                    precise float _18976 = _18974 * _18937;
                    float _18980 = ((_18974 == 0.0f) || (_18937 == 0.0f)) ? 0.0f : _18976;
                    uint _18981 = asuint(_18980);
                    float _18989 = (((_18981 | _18975) & 2147483647u) == 0u) ? asfloat(_18981 & _18975) : max(_18980, asfloat(_18975));
                    uint _18990 = _17248 ? 16u : 32u;
                    uint _18992 = asuint(mad(_18989, _16906, _16895));
                    uint _18994 = asuint(mad(_18989, _16910, _16884));
                    uint _18996 = asuint(mad(_18989, _16915, _16817));
                    uint _19111;
                    if (_18961 <= _16812)
                    {
                        uint _19002 = asuint(asfloat(table_lists.Load<uint>((_16638 >> 2u) * 4 + 0)));
                        uint _19003 = min(_19002, NULL_SLOT);
                        uint _19012 = asuint(asfloat(view_shifts.Load<uint>((min((min(_19002, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                        uint _19013 = 1532u + _19012;
                        uint _19022 = 1536u + _19012;
                        uint _19031 = 1520u + _19012;
                        float _19042 = float(asuint(asfloat(heap_ByteAddressBuffer(_19003).Load<uint>((min(((_19013 < _19012) ? 1532u : _19013), 2147483584u) >> 2u) * 4 + 0))) + _249);
                        float _19043 = float(asuint(asfloat(heap_ByteAddressBuffer(_19003).Load<uint>((min(((_19022 < _19012) ? 1536u : _19022), 2147483584u) >> 2u) * 4 + 0))) + _250);
                        precise float _19044 = 0.3333333432674407958984375f * _19042;
                        float _19046 = (_19042 == 0.0f) ? 0.0f : _19044;
                        precise float _19047 = 0.3333333432674407958984375f * _19043;
                        float _19049 = (_19043 == 0.0f) ? 0.0f : _19047;
                        float _19050 = frac(_19046);
                        float _19052 = (_19050 >= 1.0f) ? 0.999999940395355224609375f : _19050;
                        precise float _19053 = (-0.0f) - _19046;
                        precise float _19055 = (-0.0f) - _19052;
                        float _19056 = (_19046 >= _19053) ? _19052 : _19055;
                        float _19057 = frac(_19049);
                        float _19059 = (_19057 >= 1.0f) ? 0.999999940395355224609375f : _19057;
                        precise float _19060 = (-0.0f) - _19049;
                        precise float _19062 = 3.0f * _19056;
                        precise float _19065 = (-0.0f) - _19059;
                        uint _19069 = asuint(asfloat(heap_ByteAddressBuffer(_19003).Load<uint>((min(((_19031 < _19012) ? 1520u : _19031), 2147483584u) >> 2u) * 4 + 0))) + uint(int(mad(9.0f, (_19049 >= _19060) ? _19059 : _19065, (_19056 == 0.0f) ? 0.0f : _19062)));
                        uint _19074 = uint((954437177ull * uint64_t(_19069)) >> 32ull) >> 1u;
                        uint _19077 = _19069 - ((_19074 << 3u) + _19074);
                        bool _19078 = 0u != _19077;
                        float _19092 = asfloat(_19078 ? asuint(float((_19078 ? ((407331666u >> ((_19078 ? (28u & (_19078 ? ((_19077 << 2u) + 28u) : 1063675494u)) : 1063675494u) & 31u)) & 15u) : 1063675494u) & 255u)) : 1063675494u);
                        precise float _19093 = 0.100000001490116119384765625f * _19092;
                        precise float _19098 = _18960.y - _18961;
                        precise float _19099 = _16812 - _18961;
                        precise float _19100 = 1.0f / _19098;
                        precise float _19101 = _19099 * _19100;
                        _19111 = ((asfloat(_19078 ? asuint((_19092 == 0.0f) ? 0.0f : _19093) : 1063675494u) > clamp(((_19099 == 0.0f) || (_19100 == 0.0f)) ? 0.0f : _19101, 0.0f, 1.0f)) ? 0u : 128u) | _18990;
                    }
                    else
                    {
                        _19111 = _18990;
                    }
                    bool _19112 = 0.0f > _18900;
                    uint _19256;
                    uint _19257;
                    uint _19258;
                    if (_18926 ? (_18965 ? (!_19112) : true) : true)
                    {
                        _19256 = _18992;
                        _19257 = _18994;
                        _19258 = _18996;
                    }
                    else
                    {
                        uint _19185;
                        if (0u == _18963)
                        {
                            uint _19125 = asuint(asfloat(table_lists.Load<uint>((min((((_164 + 608u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                            uint _19126 = min(_19125, NULL_SLOT);
                            uint _19135 = asuint(asfloat(view_shifts.Load<uint>((min((min(_19125, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                            uint _19137 = (((uint((_16798 == 0.0f) ? 0.0f : _17453) << 8u) | uint((_16797 == 0.0f) ? 0.0f : _17450)) * 48u) + 12u;
                            uint _19138 = _19137 + _19135;
                            uint _19155 = asuint(asfloat(table_lists.Load<uint>((min((((_164 + 96u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                            uint _19156 = min(_19155, NULL_SLOT);
                            uint _19165 = asuint(asfloat(view_shifts.Load<uint>((min((min(_19155, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                            uint _19168 = ((asuint(asfloat(heap_ByteAddressBuffer(_19126).Load<uint>((min(((_19138 < _19135) ? _19137 : _19138), 2147483584u) >> 2u) * 4 + 0))) >> 16u) * 32u) + 24u;
                            uint _19169 = _19168 + _19165;
                            _19185 = (_18926 && (_18965 && (_19112 && (1u == (1u & (asuint(asfloat(heap_ByteAddressBuffer(_19156).Load<uint>((min(((_19169 < _19165) ? _19168 : _19169), 2147483584u) >> 2u) * 4 + 0))) >> 20u)))))) ? 4294967295u : 0u;
                        }
                        else
                        {
                            _19185 = 0u;
                        }
                        uint _32644;
                        uint _32645;
                        uint _32646;
                        if (4294967295u == _19185)
                        {
                            _32644 = _18992;
                            _32645 = _18994;
                            _32646 = _18996;
                        }
                        else
                        {
                            uint _19247;
                            if (0u != _18856)
                            {
                                uint _19197 = asuint(asfloat(table_lists.Load<uint>((min((((_164 + 640u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                                uint _19198 = min(_19197, NULL_SLOT);
                                uint _19207 = asuint(asfloat(view_shifts.Load<uint>((min((min(_19197, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                                precise float _19208 = 1.0f - _18897;
                                float _19209 = log2(_19208);
                                uint _19210 = _18856 * 48u;
                                uint _19211 = _19210 + 36u;
                                uint _19212 = _19211 + _19207;
                                float _19219 = asfloat(heap_ByteAddressBuffer(_19198).Load<uint>((min(((_19212 < _19207) ? _19211 : _19212), 2147483584u) >> 2u) * 4 + 0));
                                uint _19220 = _19210 + 40u;
                                uint _19221 = _19220 + _19207;
                                float _19228 = asfloat(heap_ByteAddressBuffer(_19198).Load<uint>((min(((_19221 < _19207) ? _19220 : _19221), 2147483584u) >> 2u) * 4 + 0));
                                uint _19229 = _19210 + 44u;
                                uint _19230 = _19229 + _19207;
                                precise float _19238 = _19209 * _19219;
                                precise float _19243 = asfloat(heap_ByteAddressBuffer(_19198).Load<uint>((min(((_19230 < _19207) ? _19229 : _19230), 2147483584u) >> 2u) * 4 + 0)) - _19228;
                                _19247 = asuint(mad(exp2(((_19209 == 0.0f) || (_19219 == 0.0f)) ? 0.0f : _19238), _19243, _19228));
                            }
                            else
                            {
                                _19247 = _18969 ? 1022739087u : 1036831949u;
                            }
                            precise float _19249 = (-0.0f) - asfloat(_19247);
                            _32644 = asuint(mad(_19249, _16906, _16895));
                            _32645 = asuint(mad(_19249, _16910, _16884));
                            _32646 = asuint(mad(_19249, _16915, _16817));
                        }
                        _19256 = _32644;
                        _19257 = _32645;
                        _19258 = _32646;
                    }
                    uint _19262 = min((((_164 + 256u) >> 5u) << 2u), 2147483584u);
                    float _19263 = abs(_18900);
                    uint _19265 = asuint(_19263);
                    float _19272 = asfloat(_16917 ? asuint(mad(0.5f, asfloat(_16917 ? asuint(((_16955 & 2147483647u) == 0u) ? asfloat(_16955) : min(_16951, _16952)) : asuint(_16900)), asfloat(_16917 ? asuint((_16981 == 0.0f) ? 0.0f : _16982) : 0u))) : 0u);
                    precise float _19273 = _19272 + _16258;
                    uint _19274 = asuint(_19273);
                    precise float _19275 = 8.5f + _19272;
                    precise float _19276 = 1.0f / ((((1036831949u | _19265) & 2147483647u) == 0u) ? asfloat(1036831949u & _19265) : max(0.100000001490116119384765625f, _19263));
                    uint4 _19284 = WaveActiveBallot(true);
                    precise float _19287 = (-140.0f) + _16812;
                    uint _19288 = 516u | _19111;
                    uint _19295 = countbits((WaveGetLaneIndex() >= 32u) ? 4294967295u : ((1u << (WaveGetLaneIndex() & 31u)) - 1u));
                    precise float _19296 = 0.01666666753590106964111328125f * _19287;
                    float _19299 = clamp((_19287 == 0.0f) ? 0.0f : _19296, 0.0f, 1.0f);
                    precise float _19301 = (-2.0f) * _19299;
                    precise float _19302 = _19301 + 3.0f;
                    uint _19303 = _271 & 65535u;
                    precise float _19304 = mad(0.20000000298023223876953125f, _19276, _19275) + ((((981668463u | _19274) & 2147483647u) == 0u) ? asfloat(981668463u & _19274) : max(0.001000000047497451305389404296875f, _19273));
                    uint _19310 = uint((uint64_t(_267) | (uint64_t(_19303) << 32ull)) >> 8ull);
                    precise float _19311 = _19299 * _19299;
                    float _19313 = (_19299 == 0.0f) ? 0.0f : _19311;
                    precise float _19314 = (-5.0f) * _19313;
                    uint _19317 = WaveReadLaneAt(_19310, firstbitlow(_19284.x));
                    float _19318 = mad((_19313 == 0.0f) ? 0.0f : _19314, _19302, _19304);
                    uint64_t _19320 = uint64_t(_19317) << 8ull;
                    uint _19324 = uint(_19320) | 48u;
                    uint _19329 = min(((_19324 >> 16u) | ((uint(_19320 >> 32ull) & 255u) << 16u)), 2097151u);
                    uint _19332 = min((_19329 << 3u), 2147483584u) >> 2u;
                    float2 _19339 = asfloat(uint2(0u, 0u));
                    uint _19342 = asuint(_19339.x);
                    uint _19352 = min((_272 + _19342), NULL_SLOT);
                    uint _19361 = 1u;
                    bool _19362 = int(_19361) > int(0u);
                    uint4 _19363 = WaveActiveBallot(_19362);
                    uint _19364 = _19363.x;
                    uint _22782;
                    uint _22783;
                    uint _22784;
                    uint _22785;
                    uint _22786;
                    uint _22787;
                    uint _22788;
                    bool _32400;
                    bool _33057;
                    if (_19362)
                    {
                        // site 1 (console E 0x94c8, X 0xa3b0): the walk is a host ray query of scene0; the root load before
                        // it (header +48) is the constant 1. The header comment says what each value is.
                        {
                            float3 rq_origin = float3(asfloat(_19256), asfloat(_19257), asfloat(_19258));
                            float3 rq_direction = float3(_17526, _17539, _17528);
                            float rq_tmin = max(_19318, 0.0f);
                            float rq_tmax = asfloat(1166016512u);
                            bool rq_hit = false;
                            float rq_t = 0.0f;
                            float2 rq_bary = 0.0f.xx;
                            bool rq_front = false;
                            uint rq_count = 0u;
                            if ((rq_tmin < rq_tmax) && !isnan(_19318) && !any(isnan(rq_origin)) && !any(isnan(rq_direction)))
                            {
                                RayQuery<RAY_FLAG_ACCEPT_FIRST_HIT_AND_END_SEARCH | RAY_FLAG_SKIP_PROCEDURAL_PRIMITIVES> rq;
                                RayDesc rq_ray = { rq_origin, rq_tmin, rq_direction, rq_tmax };
                                rq.TraceRayInline(scene0, _19288, 0xA0u, rq_ray);
                                while (rq.Proceed())
                                {
                                    // the walk's stop (console 0xa2d4): the lane leaves where 65535u > its count of passes fails
                                    if (!(65535u > rq_count))
                                    {
                                        rq.Abort();
                                        break;
                                    }
                                    rq_count = rq_count + 1u;
                                    // a non-opaque candidate: the body decides; its commit ends the walk (accept-first)
                                    if ((rq.CandidateType() == CANDIDATE_NON_OPAQUE_TRIANGLE) && site1_commits(rq.CandidateTriangleRayT(),
                                        rq.CandidateInstanceID(), rq.CandidateInstanceContributionToHitGroupIndex(), rq.CandidateGeometryIndex(), _19262, _17526, _19256, _17539, _19257, _164, _17528, _19258, _64))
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
                            _22782 = rq_hit ? asuint(rq_bary.y) : 0u; // v33 BaryJ
                            _22783 = rq_hit ? asuint(rq_bary.x) : 0u; // v34 BaryI
                            _22784 = rq_hit ? asuint(rq_t) : 1166016512u; // v35 CommittedTOrEntry
                            _22785 = rq_hit ? 1u : 0u; // v36 Hit
                            _22786 = rq_hit ? 1u : 0u; // v39 Instance
                            _22787 = rq_count; // v40 count
                            _22788 = _18854; // the walk's scratch: its value at E
                            _33057 = _33054; // as at a walk left normally
                            _32400 = true; // as at a walk left normally
                        }
                    }
                    else
                    {
                        _22782 = 0u;
                        _22783 = 0u;
                        _22784 = 1166016512u;
                        _22785 = 0u;
                        _22786 = 0u;
                        _22787 = 0u;
                        _22788 = _18854;
                        _33057 = _33054;
                        _32400 = true;
                    }
                    uint _32523;
                    uint _32525;
                    uint _32527;
                    uint _32529;
                    uint _32531;
                    bool _33067;
                    if (_32400)
                    {
                        bool _22792 = 0u != _22785;
                        bool _22794 = 65534u < _22787;
                        bool _22795 = 0u != (_22792 ? ((4u > (4u & _22785)) ? 1u : 2u) : 0u);
                        uint _23066;
                        uint _23067;
                        uint _23068;
                        uint _23069;
                        uint _23070;
                        uint _23071;
                        uint _23072;
                        if (_22794 ? false : (!_22795))
                        {
                            _23066 = 3296329728u;
                            _23067 = 0u;
                            _23068 = 0u;
                            _23069 = 0u;
                            _23070 = _22785;
                            _23071 = 0u;
                            _23072 = 0u;
                        }
                        else
                        {
                            uint64_t _22802 = uint64_t(_22786 >> 3u) << 6ull;
                            uint _22803 = uint(_22802);
                            uint _22806 = _22803 + (_267 & 4294967040u);
                            bool _22807 = _22806 < _22803;
                            bool _22813 = 0u != _22786;
                            uint _22814 = 52u | _22806;
                            uint _22817 = ((((_19303 & 255u) + uint(_22802 >> 32ull)) + uint(_22794 ? _22807 : (_22795 && _22807))) & 255u) << 16u;
                            uint _22819 = min(((_22814 >> 16u) | _22817), 2097151u);
                            uint _22822 = min((_22819 << 3u), 2147483584u) >> 2u;
                            float2 _22829 = asfloat(uint2(0u, 0u));
                            uint _22832 = asuint(_22829.x);
                            uint _22842 = min((_272 + _22832), NULL_SLOT);
                            uint _22849 = rt_contribution;
                            bool _22854 = _22813 ? (!_22792) : true;
                            bool _22856 = _22794 ? _22854 : (_22795 ? _22854 : true);
                            uint _22952;
                            if (_22856)
                            {
                                _22952 = 0u;
                            }
                            else
                            {
                                uint _22857 = 60u | _22806;
                                uint _22861 = min(((_22857 >> 16u) | _22817), 2097151u);
                                uint _22864 = min((_22861 << 3u), 2147483584u) >> 2u;
                                float2 _22871 = asfloat(uint2(0u, 0u));
                                uint _22874 = asuint(_22871.x);
                                uint _22884 = min((_272 + _22874), NULL_SLOT);
                                uint _22891 = 0u;
                                uint64_t _22895 = uint64_t(_22785 >> 3u) << 6ull;
                                uint64_t _22900 = uint64_t(asuint(asfloat(_22891))) << 8ull;
                                uint _22901 = uint(_22900);
                                uint _22904 = _22901 + uint(_22895);
                                bool _22907 = _22813 && (_22792 && (_22904 < _22901));
                                uint _22913 = 48u | _22904;
                                uint _22918 = min(((_22913 >> 16u) | ((((uint(_22900 >> 32ull) + uint(_22895 >> 32ull)) + uint(_22794 ? _22907 : (_22795 && _22907))) & 255u) << 16u)), 2097151u);
                                uint _22921 = min((_22918 << 3u), 2147483584u) >> 2u;
                                float2 _22928 = asfloat(uint2(0u, 0u));
                                uint _22931 = asuint(_22928.x);
                                uint _22941 = min((_272 + _22931), NULL_SLOT);
                                _22952 = asuint(asfloat((rt_geometry << 8u))) >> 8u;
                            }
                            uint _22953 = _22952 + (16383u & asuint(asfloat(_22849)));
                            uint _32534;
                            uint _32536;
                            uint _32537;
                            uint _32538;
                            uint _32539;
                            uint _32540;
                            if (_22856)
                            {
                                _32534 = _22784;
                                _32536 = _22782;
                                _32537 = _22783;
                                _32538 = _22785;
                                _32539 = _22953;
                                _32540 = 4294967295u;
                            }
                            else
                            {
                                uint _22954 = 60u | _22806;
                                uint _22958 = min(((_22954 >> 16u) | _22817), 2097151u);
                                uint _22961 = min((_22958 << 3u), 2147483584u) >> 2u;
                                float2 _22968 = asfloat(uint2(0u, 0u));
                                uint _22971 = asuint(_22968.x);
                                uint _22981 = min((_272 + _22971), NULL_SLOT);
                                uint _22988 = 0u;
                                uint _22991 = 7u & _22785;
                                uint64_t _22993 = uint64_t(_22785 >> 3u) << 6ull;
                                uint _22998 = (_22991 << 2u) + 52u;
                                bool _23001 = _22813 && (_22792 && (2u > _22991));
                                uint _23004 = (_22794 ? _23001 : (_22795 && _23001)) ? _22998 : 52u;
                                uint _23005 = _23004 + uint(_22993);
                                bool _23008 = _22813 && (_22792 && (_23005 < _23004));
                                uint64_t _23014 = uint64_t(asuint(asfloat(_22988))) << 8ull;
                                uint _23018 = _23005 + uint(_23014);
                                bool _23021 = _22813 && (_22792 && (_23018 < _23005));
                                uint _23031 = min(((_23018 >> 16u) | (((((uint(_22993 >> 32ull) + uint(_22794 ? _23008 : (_22795 && _23008))) + uint(_23014 >> 32ull)) + uint(_22794 ? _23021 : (_22795 && _23021))) & 255u) << 16u)), 2097151u);
                                uint _23034 = min((_23031 << 3u), 2147483584u) >> 2u;
                                float2 _23041 = asfloat(uint2(0u, 0u));
                                uint _23044 = asuint(_23041.x);
                                uint _23054 = min((_272 + _23044), NULL_SLOT);
                                _32534 = _22784;
                                _32536 = _22782;
                                _32537 = _22783;
                                _32538 = _22998;
                                _32539 = _22953;
                                _32540 = asuint(asfloat(rt_primitive));
                            }
                            _23066 = _32534;
                            _23067 = 4294967295u;
                            _23068 = _32536;
                            _23069 = _32537;
                            _23070 = _32538;
                            _23071 = _32539;
                            _23072 = _32540;
                        }
                        uint _32522;
                        uint _32524;
                        uint _32526;
                        uint _32528;
                        uint _32530;
                        if (4294967295u == _23067)
                        {
                            uint _23074 = _23071 * 116u;
                            uint _23075 = _23074 + 8u;
                            uint _23080 = asuint(asfloat(table_lists.Load<uint>((_19262 >> 2u) * 4 + 0)));
                            uint _23088 = asuint(asfloat(view_shifts.Load<uint>((min((min(_23080, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                            uint _23089 = _23075 + _23088;
                            uint _23092 = min(_23080, NULL_SLOT);
                            uint _23100 = _23074 + _23088;
                            uint _23113 = asuint(asfloat(table_lists.Load<uint>((_16638 >> 2u) * 4 + 0)));
                            uint _23114 = min(_23113, NULL_SLOT);
                            uint _23123 = asuint(asfloat(view_shifts.Load<uint>((min((min(_23113, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                            uint _23124 = 1808u + _23123;
                            uint _23724;
                            if (asuint(asfloat(heap_ByteAddressBuffer(_23114).Load<uint>((min(((_23124 < _23123) ? 1808u : _23124), 2147483584u) >> 2u) * 4 + 0))) == asuint(asfloat(heap_ByteAddressBuffer(_23092).Load<uint>((min(((_23089 < _23088) ? _23075 : _23089), 2147483584u) >> 2u) * 4 + 0))))
                            {
                                uint _23134 = _23074 + 4u;
                                uint _23139 = asuint(asfloat(table_lists.Load<uint>((_19262 >> 2u) * 4 + 0)));
                                uint _23147 = asuint(asfloat(view_shifts.Load<uint>((min((min(_23139, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                                uint _23148 = _23134 + _23147;
                                uint _23151 = min(_23139, NULL_SLOT);
                                uint _32533;
                                if (0u == (8u & asuint(asfloat(heap_ByteAddressBuffer(_23151).Load<uint>((min(((_23148 < _23147) ? _23134 : _23148), 2147483584u) >> 2u) * 4 + 0)))))
                                {
                                    uint _23161 = _23074 + 20u;
                                    uint _23166 = asuint(asfloat(table_lists.Load<uint>((_19262 >> 2u) * 4 + 0)));
                                    uint _23174 = asuint(asfloat(view_shifts.Load<uint>((min((min(_23166, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                                    uint _23175 = _23161 + _23174;
                                    uint _23178 = min(_23166, NULL_SLOT);
                                    uint _23185 = asuint(asfloat(heap_ByteAddressBuffer(_23178).Load<uint>((min(((_23175 < _23174) ? _23161 : _23175), 2147483584u) >> 2u) * 4 + 0)));
                                    bool _23186 = 0u == _23185;
                                    uint _23275;
                                    uint _23276;
                                    uint _23277;
                                    uint _23278;
                                    uint _23279;
                                    uint _23280;
                                    if (_23186)
                                    {
                                        uint _23187 = _23074 + 88u;
                                        uint _23192 = asuint(asfloat(table_lists.Load<uint>((_19262 >> 2u) * 4 + 0)));
                                        uint _23200 = asuint(asfloat(view_shifts.Load<uint>((min((min(_23192, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                                        uint _23201 = _23187 + _23200;
                                        uint _23204 = min(_23192, NULL_SLOT);
                                        uint _23211 = asuint(asfloat(heap_ByteAddressBuffer(_23204).Load<uint>((min(((_23201 < _23200) ? _23187 : _23201), 2147483584u) >> 2u) * 4 + 0)));
                                        uint _23214 = _23211 >> 9u;
                                        uint _23215 = _23211 >> 18u;
                                        float _23218 = float(510u & _23211);
                                        uint _23223 = 510u & _23215;
                                        float _23225 = float(510u & _23214);
                                        float _23228 = exp2(float(int((_23211 >> 27u) - 24u)));
                                        float _23229 = asfloat((1u == (1u & _23211)) ? 3212836864u : 1065353216u);
                                        precise float _23230 = _23229 * _23218;
                                        float _23234 = ((_23229 == 0.0f) || (_23218 == 0.0f)) ? 0.0f : _23230;
                                        uint _23235 = (1u == (1u & _23214)) ? 3212836864u : 1065353216u;
                                        float _23237 = float(_23223);
                                        float _23238 = asfloat(_23235);
                                        precise float _23239 = _23238 * _23225;
                                        float _23243 = ((_23238 == 0.0f) || (_23225 == 0.0f)) ? 0.0f : _23239;
                                        precise float _23245 = _23234 * _23228;
                                        bool _23247 = _23228 == 0.0f;
                                        float _23249 = ((_23234 == 0.0f) || _23247) ? 0.0f : _23245;
                                        precise float _23250 = _23243 * _23228;
                                        float _23253 = ((_23243 == 0.0f) || _23247) ? 0.0f : _23250;
                                        float _23255 = asfloat((1u == (1u & _23215)) ? 3212836864u : 1065353216u);
                                        precise float _23256 = _23255 * _23237;
                                        float _23260 = ((_23255 == 0.0f) || (_23237 == 0.0f)) ? 0.0f : _23256;
                                        precise float _23262 = _23249 * _23249;
                                        precise float _23265 = _23260 * _23228;
                                        float _23268 = ((_23260 == 0.0f) || _23247) ? 0.0f : _23265;
                                        _23275 = asuint(clamp(sqrt(mad(_23268, _23268, mad(_23253, _23253, (_23249 == 0.0f) ? 0.0f : _23262))), 0.0f, 1.0f));
                                        _23276 = asuint(_23268);
                                        _23277 = asuint(_23253);
                                        _23278 = asuint(_23260);
                                        _23279 = _23223;
                                        _23280 = _23235;
                                    }
                                    else
                                    {
                                        _23275 = 1065353216u;
                                        _23276 = _23068;
                                        _23277 = _23069;
                                        _23278 = _23185;
                                        _23279 = _23070;
                                        _23280 = _23072;
                                    }
                                    uint _32532;
                                    if (_23186)
                                    {
                                        _32532 = _23275;
                                    }
                                    else
                                    {
                                        uint _23281 = _23074 + 12u;
                                        uint _23286 = asuint(asfloat(table_lists.Load<uint>((_19262 >> 2u) * 4 + 0)));
                                        uint _23294 = asuint(asfloat(view_shifts.Load<uint>((min((min(_23286, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                                        uint _23295 = _23281 + _23294;
                                        uint _23298 = min(_23286, NULL_SLOT);
                                        uint _23306 = _23074 + 24u;
                                        uint _23307 = _23306 + _23294;
                                        uint _23315 = asuint(asfloat(heap_ByteAddressBuffer(_23298).Load<uint>((min(((_23307 < _23294) ? _23306 : _23307), 2147483584u) >> 2u) * 4 + 0)));
                                        float _23316 = asfloat(_23277);
                                        precise float _23317 = 1.0f - _23316;
                                        float _23318 = asfloat(_23276);
                                        precise float _23319 = _23317 - _23318;
                                        uint _23320 = asuint(asfloat(heap_ByteAddressBuffer(_23298).Load<uint>((min(((_23295 < _23294) ? _23281 : _23295), 2147483584u) >> 2u) * 4 + 0))) << 5u;
                                        bool _23321 = int(0u) > int(_23315);
                                        uint _23470;
                                        uint _23471;
                                        uint _23472;
                                        uint _23473;
                                        uint _23474;
                                        if (_23321)
                                        {
                                            uint _23323 = min((_23320 >> 5u), TITLE_LIMIT);
                                            uint _23324 = min(_23323, NULL_SLOT);
                                            uint _23328 = min((min(_23323, 2097151u) << 2u), 2147483584u);
                                            uint _23335 = min(asuint(asfloat(view_shifts.Load<uint>((_23328 >> 2u) * 4 + 0))), 2147483584u) >> 2u;
                                            float2 _23342 = asfloat(uint2(heap_ByteAddressBuffer(NonUniformResourceIndex(_23324)).Load<uint>(_23335 * 4 + 0), heap_ByteAddressBuffer(NonUniformResourceIndex(_23324)).Load<uint>((_23335 + 1u) * 4 + 0)));
                                            uint _23349 = ((asuint(_23342.x) << 4u) & 2097136u) | 12u;
                                            uint _23351 = (_23280 << 2u) + _23349;
                                            uint _23356 = asuint(asfloat(view_shifts.Load<uint>((_23328 >> 2u) * 4 + 0)));
                                            uint _23357 = _23351 + _23356;
                                            uint _23365 = asuint(asfloat(heap_ByteAddressBuffer(NonUniformResourceIndex(_23324)).Load<uint>((min(((_23357 < _23356) ? _23351 : _23357), 2147483584u) >> 2u) * 4 + 0)));
                                            uint _23372 = asuint(asfloat(view_shifts.Load<uint>((_23328 >> 2u) * 4 + 0)));
                                            uint _23373 = 12u + (32752u & (_23365 >> 17u));
                                            uint _23374 = _23373 + _23372;
                                            uint _23378 = min(((_23374 < _23372) ? _23373 : _23374), 2147483584u) >> 2u;
                                            float2 _23385 = asfloat(uint2(heap_ByteAddressBuffer(NonUniformResourceIndex(_23324)).Load<uint>(_23378 * 4 + 0), heap_ByteAddressBuffer(NonUniformResourceIndex(_23324)).Load<uint>((_23378 + 1u) * 4 + 0)));
                                            uint _23399 = (_23349 + (asuint(_23342.y) << 2u)) + ((((asuint(_23385.x) << 2u) & 65536u) | (65535u & asuint(_23385.y))) << 1u);
                                            uint _23400 = _23399 + (254u & (_23365 << 1u));
                                            uint _23401 = 2147483644u & _23400;
                                            uint _23406 = asuint(asfloat(view_shifts.Load<uint>((_23328 >> 2u) * 4 + 0)));
                                            uint _23407 = _23401 + _23406;
                                            uint _23415 = asuint(asfloat(heap_ByteAddressBuffer(NonUniformResourceIndex(_23324)).Load<uint>((min(((_23407 < _23406) ? _23401 : _23407), 2147483584u) >> 2u) * 4 + 0)));
                                            uint _23421 = 1u & (_23400 >> 1u);
                                            uint _23422 = _23399 + (254u & (_23365 >> 6u));
                                            uint _23425 = 2147483644u & _23422;
                                            uint _23430 = asuint(asfloat(view_shifts.Load<uint>((_23328 >> 2u) * 4 + 0)));
                                            uint _23431 = _23425 + _23430;
                                            uint _23439 = asuint(asfloat(heap_ByteAddressBuffer(NonUniformResourceIndex(_23324)).Load<uint>((min(((_23431 < _23430) ? _23425 : _23431), 2147483584u) >> 2u) * 4 + 0)));
                                            uint _23446 = _23399 + (254u & (_23365 >> 13u));
                                            uint _23448 = 2147483644u & _23446;
                                            uint _23454 = asuint(asfloat(view_shifts.Load<uint>((_23328 >> 2u) * 4 + 0)));
                                            uint _23455 = _23448 + _23454;
                                            uint _23463 = asuint(asfloat(heap_ByteAddressBuffer(NonUniformResourceIndex(_23324)).Load<uint>((min(((_23455 < _23454) ? _23448 : _23455), 2147483584u) >> 2u) * 4 + 0)));
                                            uint _23467 = 1u & (_23446 >> 1u);
                                            _23470 = _23467;
                                            _23471 = _23421;
                                            _23472 = (1u == _23467) ? (_23463 >> 16u) : (65535u & _23463);
                                            _23473 = (1u == (1u & (_23422 >> 1u))) ? (_23439 >> 16u) : (65535u & _23439);
                                            _23474 = (1u == _23421) ? (_23415 >> 16u) : (65535u & _23415);
                                        }
                                        else
                                        {
                                            _23470 = _23320;
                                            _23471 = _23315;
                                            _23472 = _23279;
                                            _23473 = _23280;
                                            _23474 = _19258;
                                        }
                                        uint _23498;
                                        uint _23499;
                                        uint _23500;
                                        if (_23321)
                                        {
                                            _23498 = _23472;
                                            _23499 = _23473;
                                            _23500 = _23474;
                                        }
                                        else
                                        {
                                            uint _23478 = (2147483647u & _23471) + ((_23473 << 1u) + _23473);
                                            uint _23481 = min(min((_23470 >> 5u), TITLE_LIMIT), NULL_SLOT);
                                            _23498 = asuint(heap_Buffer_float4(NonUniformResourceIndex(_23481)).Load(min((2u + _23478), 134217727u)).x);
                                            _23499 = asuint(heap_Buffer_float4(NonUniformResourceIndex(_23481)).Load(min((1u + _23478), 134217727u)).x);
                                            _23500 = asuint(heap_Buffer_float4(NonUniformResourceIndex(_23481)).Load(min(_23478, 134217727u)).x);
                                        }
                                        uint _23501 = _23074 + 28u;
                                        uint _23506 = asuint(asfloat(table_lists.Load<uint>((_19262 >> 2u) * 4 + 0)));
                                        uint _23514 = asuint(asfloat(view_shifts.Load<uint>((min((min(_23506, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                                        uint _23515 = _23501 + _23514;
                                        uint _23518 = min(_23506, NULL_SLOT);
                                        uint _23521 = min(((_23515 < _23514) ? _23501 : _23515), 2147483584u) >> 2u;
                                        float2 _23528 = asfloat(uint2(heap_ByteAddressBuffer(_23518).Load<uint>(_23521 * 4 + 0), heap_ByteAddressBuffer(_23518).Load<uint>((_23521 + 1u) * 4 + 0)));
                                        uint _23530 = asuint(_23528.x);
                                        uint _23532 = asuint(_23528.y);
                                        uint _23539 = min(min(((_23278 << 5u) >> 5u), TITLE_LIMIT), NULL_SLOT);
                                        uint _23545 = asuint(heap_Buffer_float4(NonUniformResourceIndex(_23539)).Load(min((1u + ((_23500 + _23530) * _23532)), 134217727u)).x);
                                        uint _23548 = _23545 >> 9u;
                                        uint _23549 = _23545 >> 18u;
                                        float _23559 = float(510u & _23545);
                                        float _23561 = exp2(float(int((_23545 >> 27u) - 24u)));
                                        float _23563 = float(510u & _23548);
                                        float _23564 = float(510u & _23549);
                                        precise float _23566 = _23561 * _23319;
                                        float _23570 = ((_23561 == 0.0f) || (_23319 == 0.0f)) ? 0.0f : _23566;
                                        precise float _23573 = _23570 * _23559;
                                        bool _23574 = _23570 == 0.0f;
                                        float _23577 = (_23574 || (_23559 == 0.0f)) ? 0.0f : _23573;
                                        precise float _23578 = _23570 * _23563;
                                        float _23581 = (_23574 || (_23563 == 0.0f)) ? 0.0f : _23578;
                                        precise float _23583 = _23570 * _23564;
                                        float _23586 = (_23574 || (_23564 == 0.0f)) ? 0.0f : _23583;
                                        float _23587 = asfloat((1u == (1u & _23545)) ? 3212836864u : 1065353216u);
                                        precise float _23588 = _23577 * _23587;
                                        float _23593 = asfloat((1u == (1u & _23548)) ? 3212836864u : 1065353216u);
                                        precise float _23594 = _23581 * _23593;
                                        float _23599 = asfloat((1u == (1u & _23549)) ? 3212836864u : 1065353216u);
                                        precise float _23600 = _23586 * _23599;
                                        uint _23609 = asuint(heap_Buffer_float4(NonUniformResourceIndex(_23539)).Load(min((1u + ((_23499 + _23530) * _23532)), 134217727u)).x);
                                        uint _23612 = _23609 >> 18u;
                                        uint _23613 = _23609 >> 9u;
                                        float _23625 = exp2(float(int((_23609 >> 27u) - 24u)));
                                        float _23627 = float(510u & _23609);
                                        float _23628 = float(510u & _23613);
                                        float _23629 = float(510u & _23612);
                                        precise float _23631 = _23625 * _23316;
                                        float _23635 = ((_23625 == 0.0f) || (_23316 == 0.0f)) ? 0.0f : _23631;
                                        precise float _23638 = _23635 * _23627;
                                        bool _23639 = _23635 == 0.0f;
                                        precise float _23643 = _23635 * _23628;
                                        precise float _23648 = _23635 * _23629;
                                        uint _23661 = asuint(heap_Buffer_float4(NonUniformResourceIndex(_23539)).Load(min((1u + ((_23498 + _23530) * _23532)), 134217727u)).x);
                                        uint _23664 = _23661 >> 9u;
                                        uint _23665 = _23661 >> 18u;
                                        float _23668 = float(510u & _23661);
                                        float _23674 = float(510u & _23664);
                                        float _23677 = exp2(float(int((_23661 >> 27u) - 24u)));
                                        precise float _23681 = _23677 * _23318;
                                        float _23685 = ((_23677 == 0.0f) || (_23318 == 0.0f)) ? 0.0f : _23681;
                                        float _23686 = float(510u & _23665);
                                        precise float _23688 = _23685 * _23668;
                                        bool _23689 = _23685 == 0.0f;
                                        precise float _23693 = _23685 * _23674;
                                        precise float _23697 = _23685 * _23686;
                                        float _23702 = mad((_23689 || (_23668 == 0.0f)) ? 0.0f : _23688, asfloat((1u == (1u & _23661)) ? 3212836864u : 1065353216u), mad((_23639 || (_23627 == 0.0f)) ? 0.0f : _23638, asfloat((1u == (1u & _23609)) ? 3212836864u : 1065353216u), ((_23577 == 0.0f) || (_23587 == 0.0f)) ? 0.0f : _23588));
                                        float _23704 = mad((_23689 || (_23674 == 0.0f)) ? 0.0f : _23693, asfloat((1u == (1u & _23664)) ? 3212836864u : 1065353216u), mad((_23639 || (_23628 == 0.0f)) ? 0.0f : _23643, asfloat((1u == (1u & _23613)) ? 3212836864u : 1065353216u), ((_23581 == 0.0f) || (_23593 == 0.0f)) ? 0.0f : _23594));
                                        float _23706 = mad((_23689 || (_23686 == 0.0f)) ? 0.0f : _23697, asfloat((1u == (1u & _23665)) ? 3212836864u : 1065353216u), mad((_23639 || (_23629 == 0.0f)) ? 0.0f : _23648, asfloat((1u == (1u & _23612)) ? 3212836864u : 1065353216u), ((_23586 == 0.0f) || (_23599 == 0.0f)) ? 0.0f : _23600));
                                        precise float _23707 = 20.0f * _23702;
                                        float _23709 = (_23702 == 0.0f) ? 0.0f : _23707;
                                        precise float _23710 = 20.0f * _23704;
                                        float _23712 = (_23704 == 0.0f) ? 0.0f : _23710;
                                        precise float _23713 = 20.0f * _23706;
                                        float _23715 = (_23706 == 0.0f) ? 0.0f : _23713;
                                        precise float _23716 = _23709 * _23709;
                                        _32532 = asuint(clamp(sqrt(mad(_23715, _23715, mad(_23712, _23712, (_23709 == 0.0f) ? 0.0f : _23716))), 0.0f, 1.0f));
                                    }
                                    _32533 = _32532;
                                }
                                else
                                {
                                    _32533 = 1065353216u;
                                }
                                _23724 = _32533;
                            }
                            else
                            {
                                _23724 = 0u;
                            }
                            bool _23726 = 3u == (23u & asuint(asfloat(heap_ByteAddressBuffer(_23092).Load<uint>((min(((_23100 < _23088) ? _23074 : _23100), 2147483584u) >> 2u) * 4 + 0))));
                            _32522 = _23066;
                            _32524 = 0u;
                            _32526 = uint(_23726);
                            _32528 = _23726 ? 0u : _23724;
                            _32530 = _22788;
                        }
                        else
                        {
                            _32522 = _23066;
                            _32524 = 1065353216u;
                            _32526 = 0u;
                            _32528 = 0u;
                            _32530 = _22788;
                        }
                        _32523 = _32522;
                        _32525 = _32524;
                        _32527 = _32526;
                        _32529 = _32528;
                        _32531 = _32530;
                        _33067 = true;
                    }
                    else
                    {
                        _32523 = _189;
                        _32525 = _189;
                        _32527 = _189;
                        _32529 = _189;
                        _32531 = _189;
                        _33067 = false;
                    }
                    _23732 = _32523;
                    _23733 = _32525;
                    _23734 = _32527;
                    _23735 = _32529;
                    _23736 = _32531;
                    _33058 = _33057;
                    _32398 = _33067;
                }
                else
                {
                    _23732 = 0u;
                    _23733 = 0u;
                    _23734 = 0u;
                    _23735 = 0u;
                    _23736 = _18854;
                    _33058 = _33054;
                    _32398 = true;
                }
                if (_32398)
                {
                    float _23737 = asfloat(_18892);
                    precise float _23738 = 0.15915493667125701904296875f * _23737;
                    bool _23739 = 0u != _23734;
                    precise float _23741 = (-0.0f) - trunc(_23738);
                    float _23742 = mad(_23737, 0.15915493667125701904296875f, _23741);
                    uint4 _23743 = WaveActiveBallot(_23739);
                    precise float _23750 = _23742 - round(_23742);
                    float _23752 = (_23742 == 0.0f) ? _23742 : _23750;
                    precise float _23753 = _23752 * 6.283185482025146484375f;
                    float _23755 = abs(_23752);
                    precise float _23761 = 1.0f / ((_23755 == 0.25f) ? 0.0f : cos(_23753));
                    precise float _23762 = ((_23755 == 0.5f) ? 0.0f : sin(_23753)) * _23761;
                    float _23763 = asfloat(_23732);
                    precise float _23764 = _23762 * _23763;
                    float _23768 = ((_23762 == 0.0f) || (_23763 == 0.0f)) ? 0.0f : _23764;
                    uint _23769 = asuint(_23768);
                    uint _23803;
                    if (asfloat(_23735) <= ((((1028443341u | _23769) & 2147483647u) == 0u) ? asfloat(1028443341u & _23769) : max(0.0500000007450580596923828125f, _23768)))
                    {
                        uint _23783 = asuint(asfloat(table_lists.Load<uint>((_169 >> 2u) * 4 + 0)));
                        bool _23785 = (_23783 >> 31u) != 0u;
                        uint _23789 = min((_23785 ? HEAP_VIEW_SLOT : _23783), NULL_SLOT);
                        _23803 = (asuint(asfloat(uint2(_189, heap_ByteAddressBuffer(_23789).Load<uint>(((min(((_23785 ? (_23783 << 4u) : 0u) + 208u), 2147483584u) >> 2u) + 1u) * 4 + 0))).y) != 0u) ? 4294967295u : 0u;
                    }
                    else
                    {
                        _23803 = 4294967295u;
                    }
                    float4 _23812 = heap_Texture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((_16626 >> 2u) * 4 + 0))), NULL_SLOT)).Load(int3(uint2(_249, _250), 0u));
                    float _23814 = _23812.y;
                    float _23815 = _23812.z;
                    float _23816 = _23812.w;
                    uint _23821 = asuint(asfloat(table_lists.Load<uint>((_139 >> 2u) * 4 + 0)));
                    uint _23829 = asuint(asfloat(view_shifts.Load<uint>((min((min(_23821, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                    uint _23830 = 28u + _23829;
                    uint _23833 = min(_23821, NULL_SLOT);
                    uint _23836 = min(((_23830 < _23829) ? 28u : _23830), 2147483584u) >> 2u;
                    float3 _23846 = asfloat(uint3(heap_ByteAddressBuffer(_23833).Load<uint>(_23836 * 4 + 0), heap_ByteAddressBuffer(_23833).Load<uint>((_23836 + 1u) * 4 + 0), heap_ByteAddressBuffer(_23833).Load<uint>((_23836 + 2u) * 4 + 0)));
                    float _23847 = _23846.x;
                    float _23848 = _23846.y;
                    float _23849 = _23846.z;
                    uint _23850 = 16u + _23829;
                    uint _23854 = min(((_23850 < _23829) ? 16u : _23850), 2147483584u) >> 2u;
                    float3 _23864 = asfloat(uint3(heap_ByteAddressBuffer(_23833).Load<uint>(_23854 * 4 + 0), heap_ByteAddressBuffer(_23833).Load<uint>((_23854 + 1u) * 4 + 0), heap_ByteAddressBuffer(_23833).Load<uint>((_23854 + 2u) * 4 + 0)));
                    float _23865 = _23864.x;
                    uint _23866 = asuint(_23865);
                    float _23867 = _23864.y;
                    float _23868 = _23864.z;
                    uint _23869 = asuint(_23868);
                    uint _23870 = 40u + _23829;
                    uint _23874 = min(((_23870 < _23829) ? 40u : _23870), 2147483584u) >> 2u;
                    float3 _23884 = asfloat(uint3(heap_ByteAddressBuffer(_23833).Load<uint>(_23874 * 4 + 0), heap_ByteAddressBuffer(_23833).Load<uint>((_23874 + 1u) * 4 + 0), heap_ByteAddressBuffer(_23833).Load<uint>((_23874 + 2u) * 4 + 0)));
                    float _23885 = _23884.x;
                    float _23886 = _23884.y;
                    float _23887 = _23884.z;
                    precise float _23900 = 255.0f * _23814;
                    precise float _23903 = 255.0f * _23815;
                    precise float _23906 = 255.0f * _23816;
                    bool _23913 = 3u == (7u & asuint(heap_Texture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((_291 >> 2u) * 4 + 0))), NULL_SLOT)).Load(int3(uint2(_249, _250), 0u)).y));
                    uint _23915 = (uint((_23815 == 0.0f) ? 0.0f : _23903) << 8u) | uint((_23814 == 0.0f) ? 0.0f : _23900);
                    float _23923 = mad(0.0004884005174972116947174072265625f, float(4095u & _23915), -1.0f);
                    float _23924 = mad(0.0004884005174972116947174072265625f, float((((uint((_23816 == 0.0f) ? 0.0f : _23906) << 16u) | _23915) >> 12u) & 4095u), -1.0f);
                    precise float _23926 = 1.0f - abs(_23923);
                    precise float _23929 = _23926 - abs(_23924);
                    precise float _23930 = (-0.0f) - _23929;
                    float _23936 = clamp(((asuint(_23930) & 2147483647u) == 0u) ? _23930 : max(_23930, _23930), 0.0f, 1.0f);
                    precise float _23937 = (-0.0f) - _23936;
                    precise float _23940 = ((0.0f <= _23924) ? _23937 : _23936) + _23924;
                    bool _23945 = 4294967295u == _23803;
                    precise float _23946 = ((0.0f <= _23923) ? _23937 : _23936) + _23923;
                    precise float _23947 = _23940 * _23940;
                    bool _23948 = _23940 == 0.0f;
                    float _23950 = mad(_16754, _23847, mad(_16753, _23848, _23849));
                    uint _23955 = (WaveGetLaneIndex() & 3u) << 1u;
                    uint _23958 = WaveGetLaneIndex() & 4294967292u;
                    uint _23959 = _23958 | ((27u >> _23955) & 3u);
                    uint _23960 = WaveReadLaneAt(_23733, _23959);
                    float _23963 = rsqrt(mad(_23929, _23929, mad(_23946, _23946, _23948 ? 0.0f : _23947)));
                    uint _23966 = _23958 | ((177u >> _23955) & 3u);
                    uint _23967 = WaveReadLaneAt(_369, _23966);
                    precise float _23968 = _23940 * _23963;
                    bool _23969 = _23963 == 0.0f;
                    float _23971 = (_23948 || _23969) ? 0.0f : _23968;
                    precise float _23972 = _23946 * _23963;
                    uint _23976 = WaveReadLaneAt(_23733, _23966);
                    precise float _23977 = _23950 * _23971;
                    precise float _23982 = _23963 * _23929;
                    uint _23986 = WaveReadLaneAt(_369, _23959);
                    uint _23989 = _23958 | ((78u >> _23955) & 3u);
                    uint _23990 = WaveReadLaneAt(_369, _23989);
                    precise float _23992 = 1.0f / _16258;
                    uint _23994 = _23945 ? 0u : 1065353216u;
                    bool _23995 = 0.0f <= _23763;
                    uint _23996 = WaveReadLaneAt(_23733, _23989);
                    precise float _23998 = 1.0f - abs(mad(mad(_16754, _23885, mad(_16753, _23886, _23887)), (_23969 || (_23929 == 0.0f)) ? 0.0f : _23982, mad(mad(_16754, _23865, mad(_16753, _23867, _23868)), ((_23946 == 0.0f) || _23969) ? 0.0f : _23972, ((_23950 == 0.0f) || (_23971 == 0.0f)) ? 0.0f : _23977)));
                    uint _23999 = WaveReadLaneAt(_23994, _23959);
                    uint _24000 = WaveReadLaneAt(_23994, _23989);
                    precise float _24001 = _23998 * _23998;
                    float _24003 = (_23998 == 0.0f) ? 0.0f : _24001;
                    uint _24004 = WaveReadLaneAt(_23994, _23966);
                    uint _24006 = asuint(mad(_24003, 0.01500000059604644775390625f, 0.0199999995529651641845703125f));
                    precise float _24009 = _23768 * _23992;
                    uint _24014 = _23913 ? 1024416809u : _24006;
                    uint _24015 = _23913 ? 1092616192u : asuint(mad(5.0f, _24003, 1.0f));
                    uint4 _24016 = WaveActiveBallot(_23995);
                    uint _24018 = countbits(_24016.x);
                    uint _24035;
                    if (_24018 != 0u)
                    {
                        precise float _24022 = 1.0f / (((_23768 == 0.0f) || (_23992 == 0.0f)) ? 0.0f : _24009);
                        precise float _24024 = 1.0f / float(_24018 & 255u);
                        float _24027 = WaveActiveSum(asfloat(_23995 ? asuint(_24022) : 0u));
                        precise float _24028 = _24027 * _24024;
                        precise float _24033 = 1.0f / (((_24027 == 0.0f) || (_24024 == 0.0f)) ? 0.0f : _24028);
                        _24035 = asuint(_24033);
                    }
                    else
                    {
                        _24035 = 0u;
                    }
                    uint _24039 = min((((_105 + 160u) >> 5u) << 2u), 2147483584u);
                    uint _24041 = (_16250 || _23739) ? 1065353216u : 1073741824u;
                    uint _24691;
                    uint _24692;
                    uint _24693;
                    uint _24694;
                    uint _24695;
                    uint _24696;
                    if (_23945)
                    {
                        _24691 = _23866;
                        _24692 = _23869;
                        _24693 = _24006;
                        _24694 = _23736;
                        _24695 = 0u;
                        _24696 = _23733;
                    }
                    else
                    {
                        uint _24058 = asuint(asfloat(table_lists.Load<uint>((_139 >> 2u) * 4 + 0)));
                        uint _24059 = min(_24058, NULL_SLOT);
                        uint _24068 = asuint(asfloat(view_shifts.Load<uint>((min((min(_24058, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                        uint _24069 = 68u + _24068;
                        float _24076 = asfloat(heap_ByteAddressBuffer(_24059).Load<uint>((min(((_24069 < _24068) ? 68u : _24069), 2147483584u) >> 2u) * 4 + 0));
                        uint _24077 = 72u + _24068;
                        float _24084 = asfloat(heap_ByteAddressBuffer(_24059).Load<uint>((min(((_24077 < _24068) ? 72u : _24077), 2147483584u) >> 2u) * 4 + 0));
                        uint _24085 = 76u + _24068;
                        float _24092 = asfloat(heap_ByteAddressBuffer(_24059).Load<uint>((min(((_24085 < _24068) ? 76u : _24085), 2147483584u) >> 2u) * 4 + 0));
                        uint _24093 = 80u + _24068;
                        float _24100 = asfloat(heap_ByteAddressBuffer(_24059).Load<uint>((min(((_24093 < _24068) ? 80u : _24093), 2147483584u) >> 2u) * 4 + 0));
                        uint _24105 = asuint(asfloat(table_lists.Load<uint>((_16176 >> 2u) * 4 + 0)));
                        uint _24106 = min(_24105, NULL_SLOT);
                        uint _24115 = asuint(asfloat(view_shifts.Load<uint>((min((min(_24105, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                        uint _24116 = 272u + _24115;
                        uint _24124 = 276u + _24115;
                        uint _24132 = 280u + _24115;
                        float4 _24140 = heap_Texture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((min((((_105 + 256u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0))), NULL_SLOT)).Load(int3(uint2(_249, _250), 0u));
                        precise float _24144 = 1.0f / _24076;
                        precise float _24145 = 1.0f / _24084;
                        precise float _24146 = _24140.x + _253;
                        precise float _24147 = _24140.y + _255;
                        precise float _24148 = _24092 * _24146;
                        bool _24149 = _24092 == 0.0f;
                        float _24152 = (_24149 || (_24146 == 0.0f)) ? 0.0f : _24148;
                        precise float _24153 = _24100 * _24147;
                        bool _24154 = _24100 == 0.0f;
                        float _24157 = (_24154 || (_24147 == 0.0f)) ? 0.0f : _24153;
                        float _24158 = mad(_24076, _24152, -0.5f);
                        float _24159 = mad(_24084, _24157, -0.5f);
                        float _24160 = mad(_24152, 2.0f, -1.0f);
                        bool _24166 = abs(_24160) < 1.0f;
                        bool _24168 = abs(mad(_24157, 2.0f, -1.0f)) < 1.0f;
                        precise float _24169 = 1.0f + floor(_24158);
                        precise float _24170 = 1.0f + floor(_24159);
                        precise float _24171 = _24169 * _24144;
                        bool _24172 = _24169 == 0.0f;
                        precise float _24176 = _24170 * _24145;
                        bool _24177 = _24170 == 0.0f;
                        bool _24178 = _24145 == 0.0f;
                        float4 _24192 = heap_Texture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((_24039 >> 2u) * 4 + 0))), NULL_SLOT)).GatherRed(_61, float2((_24172 || (_24144 == 0.0f)) ? 0.0f : _24171, (_24177 || _24178) ? 0.0f : _24176));
                        uint _24194 = asuint(_24192.x);
                        uint _24196 = asuint(_24192.y);
                        uint _24198 = asuint(_24192.z);
                        uint _24200 = asuint(_24192.w);
                        float _24201 = frac(_24158);
                        float _24203 = (_24201 >= 1.0f) ? 0.999999940395355224609375f : _24201;
                        float _24204 = frac(_24159);
                        float _24206 = (_24204 >= 1.0f) ? 0.999999940395355224609375f : _24204;
                        precise float _24207 = 1.0f - _24203;
                        precise float _24208 = 1.0f - _24206;
                        precise float _24209 = _24206 * _24203;
                        bool _24210 = _24206 == 0.0f;
                        bool _24211 = _24203 == 0.0f;
                        float _24213 = (_24210 || _24211) ? 0.0f : _24209;
                        precise float _24214 = _24207 * _24206;
                        bool _24215 = _24207 == 0.0f;
                        float _24217 = (_24215 || _24210) ? 0.0f : _24214;
                        precise float _24218 = _24208 * _24203;
                        bool _24219 = _24208 == 0.0f;
                        float _24221 = (_24219 || _24211) ? 0.0f : _24218;
                        precise float _24222 = _24208 * _24207;
                        float _24224 = (_24219 || _24215) ? 0.0f : _24222;
                        uint _24225 = asuint(_24224);
                        float _24227 = float(_24200 & 255u);
                        float _24229 = float(_24196 & 255u);
                        float _24231 = float(_24198 & 255u);
                        float _24233 = float(_24194 & 255u);
                        uint _24235 = (_24200 >> 8u) & 15u;
                        uint _24237 = (_24198 >> 8u) & 15u;
                        precise float _24238 = 0.0039215688593685626983642578125f * _24229;
                        float _24240 = (_24229 == 0.0f) ? 0.0f : _24238;
                        precise float _24241 = 0.0039215688593685626983642578125f * _24231;
                        float _24243 = (_24231 == 0.0f) ? 0.0f : _24241;
                        uint _24245 = (_24196 >> 8u) & 15u;
                        precise float _24246 = 0.0039215688593685626983642578125f * _24227;
                        float _24248 = (_24227 == 0.0f) ? 0.0f : _24246;
                        uint _24250 = (_24194 >> 8u) & 15u;
                        precise float _24251 = 0.0039215688593685626983642578125f * _24233;
                        float _24253 = (_24233 == 0.0f) ? 0.0f : _24251;
                        float _24257 = float(_24237 & 255u);
                        precise float _24258 = _24248 * _24248;
                        float _24260 = (_24248 == 0.0f) ? 0.0f : _24258;
                        uint _24261 = asuint(_24260);
                        precise float _24264 = _24253 * _24253;
                        precise float _24269 = _24243 * _24243;
                        float _24271 = (_24243 == 0.0f) ? 0.0f : _24269;
                        precise float _24272 = _24240 * _24240;
                        uint _32511;
                        uint _32513;
                        uint _32515;
                        uint _32517;
                        uint _32519;
                        uint _32521;
                        if (_24166 ? (!_24168) : true)
                        {
                            _32511 = _23866;
                            _32513 = _23869;
                            _32515 = _24261;
                            _32517 = _24225;
                            _32519 = 1065353216u;
                            _32521 = _23733;
                        }
                        else
                        {
                            precise float _24289 = _24092 * _24169;
                            precise float _24292 = _24100 * _24170;
                            precise float _24295 = _253 + _253;
                            uint _24308 = asuint(asfloat(table_lists.Load<uint>((_139 >> 2u) * 4 + 0)));
                            uint _24309 = min(_24308, NULL_SLOT);
                            uint _24318 = asuint(asfloat(view_shifts.Load<uint>((min((min(_24308, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                            uint _24319 = 4u + _24318;
                            float _24326 = asfloat(heap_ByteAddressBuffer(_24309).Load<uint>((min(((_24319 < _24318) ? 4u : _24319), 2147483584u) >> 2u) * 4 + 0));
                            float _24328 = mad(_24295, _24092, -1.0f);
                            float4 _24331 = heap_Texture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((min((((_105 + 224u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0))), NULL_SLOT)).GatherRed(_61, float2((_24149 || _24172) ? 0.0f : _24289, (_24154 || _24177) ? 0.0f : _24292));
                            uint _24340 = asuint(asfloat(table_lists.Load<uint>((_169 >> 2u) * 4 + 0)));
                            bool _24342 = (_24340 >> 31u) != 0u;
                            uint _24345 = _24342 ? (_24340 << 4u) : 0u;
                            uint _24346 = min((_24342 ? HEAP_VIEW_SLOT : _24340), NULL_SLOT);
                            uint _24349 = min(_24345, 2147483584u) >> 2u;
                            float3 _24359 = asfloat(uint3(heap_ByteAddressBuffer(_24346).Load<uint>(_24349 * 4 + 0), heap_ByteAddressBuffer(_24346).Load<uint>((_24349 + 1u) * 4 + 0), heap_ByteAddressBuffer(_24346).Load<uint>((_24349 + 2u) * 4 + 0)));
                            uint _24365 = min((_24345 + 16u), 2147483584u) >> 2u;
                            float3 _24375 = asfloat(uint3(heap_ByteAddressBuffer(_24346).Load<uint>(_24365 * 4 + 0), heap_ByteAddressBuffer(_24346).Load<uint>((_24365 + 1u) * 4 + 0), heap_ByteAddressBuffer(_24346).Load<uint>((_24365 + 2u) * 4 + 0)));
                            uint _24381 = min((_24345 + 32u), 2147483584u) >> 2u;
                            float3 _24391 = asfloat(uint3(heap_ByteAddressBuffer(_24346).Load<uint>(_24381 * 4 + 0), heap_ByteAddressBuffer(_24346).Load<uint>((_24381 + 1u) * 4 + 0), heap_ByteAddressBuffer(_24346).Load<uint>((_24381 + 2u) * 4 + 0)));
                            uint _24397 = min((_24345 + 48u), 2147483584u) >> 2u;
                            float3 _24407 = asfloat(uint3(heap_ByteAddressBuffer(_24346).Load<uint>(_24397 * 4 + 0), heap_ByteAddressBuffer(_24346).Load<uint>((_24397 + 1u) * 4 + 0), heap_ByteAddressBuffer(_24346).Load<uint>((_24397 + 2u) * 4 + 0)));
                            float _24408 = _24407.x;
                            float _24409 = _24407.y;
                            float _24410 = _24407.z;
                            precise float _24411 = _255 + _255;
                            precise float _24412 = 1.0f - mad(_24100, _24147, _24157);
                            precise float _24413 = _24326 * _16249;
                            float _24416 = ((_24326 == 0.0f) || _16256) ? 0.0f : _24413;
                            precise float _24418 = (-0.0f) - _24411;
                            float _24419 = mad(_24418, _24100, 1.0f);
                            precise float _24421 = _24416 * _24145;
                            float _24424 = ((_24416 == 0.0f) || _24178) ? 0.0f : _24421;
                            precise float _24429 = ((((1065353216u | _24015) & 2147483647u) == 0u) ? asfloat(1065353216u & _24015) : max(1.0f, asfloat(_24015))) * asfloat(_16250 ? 1077936128u : 1099956224u);
                            float _24430 = mad(_24328, _23865, mad(_24419, _23867, _23868));
                            float _24431 = mad(_24328, _23847, mad(_24419, _23848, _23849));
                            float _24432 = mad(_24328, _23885, mad(_24419, _23886, _23887));
                            precise float _24433 = _24429 * _24424;
                            float _24437 = ((_24429 == 0.0f) || (_24424 == 0.0f)) ? 0.0f : _24433;
                            float _24442 = mad(_24375.x, _24160, mad(_24375.y, _24412, _24375.z));
                            float _24443 = mad(_24359.x, _24160, mad(_24359.y, _24412, _24359.z));
                            float _24444 = mad(_24391.x, _24160, mad(_24391.y, _24412, _24391.z));
                            float _24446 = abs(_24331.z);
                            precise float _24447 = _24442 * _24446;
                            bool _24448 = _24442 == 0.0f;
                            bool _24449 = _24446 == 0.0f;
                            float _24452 = abs(_24331.w);
                            precise float _24453 = _24442 * _24452;
                            bool _24454 = _24452 == 0.0f;
                            float _24457 = abs(_24331.x);
                            precise float _24458 = _24442 * _24457;
                            bool _24459 = _24457 == 0.0f;
                            float _24462 = abs(_24331.y);
                            precise float _24463 = _24442 * _24462;
                            bool _24464 = _24462 == 0.0f;
                            precise float _24467 = _24443 * _24446;
                            bool _24468 = _24443 == 0.0f;
                            precise float _24471 = (-0.0f) - ((_24448 || _24449) ? 0.0f : _24447);
                            precise float _24473 = _24443 * _24452;
                            precise float _24476 = _24443 * _24457;
                            precise float _24479 = _24443 * _24462;
                            precise float _24482 = (-0.0f) - ((_24448 || _24454) ? 0.0f : _24453);
                            precise float _24484 = (-0.0f) - ((_24448 || _24459) ? 0.0f : _24458);
                            precise float _24486 = (-0.0f) - ((_24448 || _24464) ? 0.0f : _24463);
                            precise float _24488 = _24444 * _24446;
                            bool _24489 = _24444 == 0.0f;
                            precise float _24492 = _24409 + mad(_24431, _16812, _24471);
                            precise float _24493 = (-0.0f) - ((_24468 || _24449) ? 0.0f : _24467);
                            precise float _24495 = _24444 * _24452;
                            precise float _24498 = _24444 * _24457;
                            precise float _24501 = (-0.0f) - ((_24468 || _24464) ? 0.0f : _24479);
                            precise float _24503 = _24409 + mad(_24431, _16812, _24486);
                            precise float _24504 = _24444 * _24462;
                            precise float _24507 = (-0.0f) - ((_24468 || _24454) ? 0.0f : _24473);
                            precise float _24509 = (-0.0f) - ((_24468 || _24459) ? 0.0f : _24476);
                            precise float _24511 = _24408 + mad(_24430, _16812, _24493);
                            precise float _24512 = _24409 + mad(_24431, _16812, _24484);
                            precise float _24513 = (-0.0f) - asfloat(heap_ByteAddressBuffer(_24106).Load<uint>((min(((_24124 < _24115) ? 276u : _24124), 2147483584u) >> 2u) * 4 + 0));
                            precise float _24514 = _24513 * _24492;
                            bool _24515 = _24513 == 0.0f;
                            bool _24516 = _24492 == 0.0f;
                            precise float _24519 = _24492 * _24492;
                            precise float _24521 = (-0.0f) - ((_24489 || _24449) ? 0.0f : _24488);
                            precise float _24523 = _24409 + mad(_24431, _16812, _24482);
                            precise float _24524 = (-0.0f) - ((_24489 || _24454) ? 0.0f : _24495);
                            precise float _24526 = (-0.0f) - ((_24489 || _24459) ? 0.0f : _24498);
                            precise float _24528 = (-0.0f) - ((_24489 || _24464) ? 0.0f : _24504);
                            precise float _24530 = _24513 * _24503;
                            bool _24531 = _24503 == 0.0f;
                            precise float _24534 = _24408 + mad(_24430, _16812, _24501);
                            precise float _24535 = _24503 * _24503;
                            precise float _24537 = _24410 + mad(_24432, _16812, _24521);
                            precise float _24538 = (-0.0f) - asfloat(heap_ByteAddressBuffer(_24106).Load<uint>((min(((_24116 < _24115) ? 272u : _24116), 2147483584u) >> 2u) * 4 + 0));
                            precise float _24541 = _24408 + mad(_24430, _16812, _24509);
                            precise float _24542 = _24513 * _24523;
                            bool _24543 = _24523 == 0.0f;
                            precise float _24546 = _24408 + mad(_24430, _16812, _24507);
                            precise float _24547 = _24523 * _24523;
                            precise float _24549 = _24410 + mad(_24432, _16812, _24526);
                            precise float _24550 = _24513 * _24512;
                            bool _24551 = _24512 == 0.0f;
                            precise float _24554 = _24512 * _24512;
                            precise float _24556 = _24410 + mad(_24432, _16812, _24528);
                            precise float _24559 = _24410 + mad(_24432, _16812, _24524);
                            precise float _24562 = (-0.0f) - asfloat(heap_ByteAddressBuffer(_24106).Load<uint>((min(((_24132 < _24115) ? 280u : _24132), 2147483584u) >> 2u) * 4 + 0));
                            float _24563 = mad(_24562, _24537, mad(_24538, _24511, (_24515 || _24516) ? 0.0f : _24514));
                            float _24567 = mad(_24562, _24556, mad(_24538, _24534, (_24515 || _24531) ? 0.0f : _24530));
                            precise float _24569 = (-0.0f) - _24563;
                            float _24570 = mad(_24569, _24563, mad(_24537, _24537, mad(_24511, _24511, _24516 ? 0.0f : _24519)));
                            uint _24571 = asuint(_24570);
                            float _24572 = mad(_24562, _24559, mad(_24538, _24546, (_24515 || _24543) ? 0.0f : _24542));
                            float _24574 = mad(_24562, _24549, mad(_24538, _24541, (_24515 || _24551) ? 0.0f : _24550));
                            precise float _24576 = (-0.0f) - _24567;
                            precise float _24579 = (-0.0f) - _24572;
                            precise float _24581 = (-0.0f) - _24574;
                            float _24583 = sqrt(mad(_24576, _24567, mad(_24556, _24556, mad(_24534, _24534, _24531 ? 0.0f : _24535))));
                            float _24603 = asfloat((_24166 && (_24168 && ((0u != _24237) && (sqrt(_24570) < _24437)))) ? 1065353216u : 0u);
                            precise float _24604 = _24221 * _24603;
                            float _24608 = ((_24221 == 0.0f) || (_24603 == 0.0f)) ? 0.0f : _24604;
                            float _24613 = asfloat((_24166 && (_24168 && ((0u != _24245) && (_24583 < _24437)))) ? 1065353216u : 0u);
                            precise float _24614 = _24213 * _24613;
                            float _24618 = ((_24213 == 0.0f) || (_24613 == 0.0f)) ? 0.0f : _24614;
                            float _24619 = asfloat((_24166 && (_24168 && ((0u != _24235) && (sqrt(mad(_24579, _24572, mad(_24559, _24559, mad(_24546, _24546, _24543 ? 0.0f : _24547)))) < _24437)))) ? 1065353216u : 0u);
                            precise float _24621 = _24224 * _24619;
                            float _24625 = ((_24224 == 0.0f) || (_24619 == 0.0f)) ? 0.0f : _24621;
                            float _24626 = asfloat((_24166 && (_24168 && ((0u != _24250) && (sqrt(mad(_24581, _24574, mad(_24549, _24549, mad(_24541, _24541, _24551 ? 0.0f : _24554)))) < _24437)))) ? 1065353216u : 0u);
                            precise float _24628 = _24217 * _24626;
                            float _24632 = ((_24217 == 0.0f) || (_24626 == 0.0f)) ? 0.0f : _24628;
                            precise float _24633 = mad(_24224, _24619, _24608) + mad(_24217, _24626, _24618);
                            uint _32510;
                            uint _32512;
                            uint _32514;
                            uint _32516;
                            uint _32518;
                            uint _32520;
                            if (9.9999997473787516355514526367188e-05f < _24633)
                            {
                                precise float _24635 = 1.0f / _24633;
                                precise float _24636 = _24635 * _24608;
                                bool _24637 = _24635 == 0.0f;
                                float _24640 = (_24637 || (_24608 == 0.0f)) ? 0.0f : _24636;
                                precise float _24641 = _24635 * _24625;
                                float _24644 = (_24637 || (_24625 == 0.0f)) ? 0.0f : _24641;
                                precise float _24645 = _24635 * _24618;
                                float _24648 = (_24637 || (_24618 == 0.0f)) ? 0.0f : _24645;
                                precise float _24649 = _24635 * _24632;
                                float _24652 = (_24637 || (_24632 == 0.0f)) ? 0.0f : _24649;
                                precise float _24654 = _24257 * _24640;
                                bool _24656 = _24640 == 0.0f;
                                precise float _24659 = _24271 * _24640;
                                float _24668 = mad((_24253 == 0.0f) ? 0.0f : _24264, _24652, mad((_24240 == 0.0f) ? 0.0f : _24272, _24648, mad(_24260, _24644, ((_24271 == 0.0f) || _24656) ? 0.0f : _24659)));
                                precise float _24669 = 1.0f + mad(float(_24250 & 255u), _24652, mad(float(_24245 & 255u), _24648, mad(float(_24235 & 255u), _24644, ((_24257 == 0.0f) || _24656) ? 0.0f : _24654)));
                                uint _24673 = asuint(_24669) | _24041;
                                float _24677 = ((_24673 & 2147483647u) == 0u) ? asfloat(_24673) : min(_24669, asfloat(_24041));
                                uint _24678 = asuint(_24677);
                                precise float _24680 = asfloat(_23733) - _24668;
                                precise float _24688 = 1.0f / ((((1065353216u | _24678) & 2147483647u) == 0u) ? asfloat(1065353216u & _24678) : max(1.0f, _24677));
                                _32510 = asuint(_24652);
                                _32512 = _24571;
                                _32514 = _24261;
                                _32516 = _24225;
                                _32518 = _24678;
                                _32520 = asuint(mad(_24688, _24680, _24668));
                            }
                            else
                            {
                                _32510 = asuint(_24583);
                                _32512 = _24571;
                                _32514 = _24261;
                                _32516 = _24225;
                                _32518 = 1065353216u;
                                _32520 = _23733;
                            }
                            _32511 = _32510;
                            _32513 = _32512;
                            _32515 = _32514;
                            _32517 = _32516;
                            _32519 = _32518;
                            _32521 = _32520;
                        }
                        _24691 = _32511;
                        _24692 = _32513;
                        _24693 = _32515;
                        _24694 = _32517;
                        _24695 = _32519;
                        _24696 = _32521;
                    }
                    uint _24700 = min((((_105 + 352u) >> 5u) << 2u), 2147483584u);
                    float _24701 = asfloat(_24695);
                    float _24702 = WaveActiveMin(_24701);
                    uint _24703 = asuint(_24702);
                    float _24712 = asfloat(_24035);
                    precise float _24713 = _24712 + _24712;
                    precise float _24715 = 1.0f / ((((_24703 | 1065353216u) & 2147483647u) == 0u) ? asfloat(_24703 & 1065353216u) : max(_24702, 1.0f));
                    precise float _24718 = 0.5f + _24701;
                    uint _24719 = (0.000244140625f <= asfloat(_24696)) ? _24696 : 0u;
                    uint _24722 = ((uint(countbits(_23743.x) != 0u) != 0u) ? ((0u != _16622) || _23945) : _23945) ? asuint(_24713) : _24035;
                    uint _24723 = uint(_24718);
                    float _24724 = asfloat(_24719);
                    uint _24726 = WaveReadLaneFirst(_24719);
                    float _24735 = (((1073741824u | _24722) & 2147483647u) == 0u) ? asfloat(1073741824u & _24722) : max(2.0f, asfloat(_24722));
                    precise float _24740 = _24715 * _24735;
                    uint4 _24748 = WaveActiveBallot(!(asfloat(_24726) == _24724));
                    bool _24754 = ((countbits(_24748.x) != 0u) ? 0u : 1u) != 0u;
                    uint _24756 = WaveReadLaneFirst(asuint(((_24715 == 0.0f) || (_24735 == 0.0f)) ? 0.0f : _24740));
                    heap_RWTexture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((_24700 >> 2u) * 4 + 0))), NULL_SLOT))[uint2(_249, _250)] = asfloat((((15u < _24723) ? 15u : _24723) << 8u) | uint(mad(255.0f, sqrt(_24724), 0.5f))).xxxx;
                    uint _24783 = asuint(asfloat(table_lists.Load<uint>((_139 >> 2u) * 4 + 0)));
                    uint _24784 = min(_24783, NULL_SLOT);
                    uint _24793 = asuint(asfloat(view_shifts.Load<uint>((min((min(_24783, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                    uint _24794 = 4u + _24793;
                    float _24801 = asfloat(heap_ByteAddressBuffer(_24784).Load<uint>((min(((_24794 < _24793) ? 4u : _24794), 2147483584u) >> 2u) * 4 + 0));
                    uint _24802 = 8u + _24793;
                    float _24809 = asfloat(heap_ByteAddressBuffer(_24784).Load<uint>((min(((_24802 < _24793) ? 8u : _24802), 2147483584u) >> 2u) * 4 + 0));
                    uint _24810 = 12u + _24793;
                    uint _24832 = asuint(heap_Texture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((_291 >> 2u) * 4 + 0))), NULL_SLOT)).Load(int3(uint2(_16272, _16271), 0u)).y);
                    precise float _24833 = asfloat(heap_ByteAddressBuffer(_24784).Load<uint>((min(((_24810 < _24793) ? 12u : _24810), 2147483584u) >> 2u) * 4 + 0)) + 1.0f;
                    precise float _24834 = _24833 - heap_Texture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((_277 >> 2u) * 4 + 0))), NULL_SLOT)).Load(int3(uint2(_16272, _16271), 0u)).x;
                    uint _24837 = 7u & _24832;
                    precise float _24838 = 1.0f / _24834;
                    uint _24839 = 1u & (_24832 >> 6u);
                    precise float _24843 = _24809 * _24838;
                    bool _24844 = _24809 == 0.0f;
                    float _24847 = (_24844 || (_24838 == 0.0f)) ? 0.0f : _24843;
                    precise float _24850 = (-0.0f) - _24847;
                    float _24851 = ((1u == (3u & _24832)) || ((2u == _24837) || (1u == _24839))) ? _24850 : _24847;
                    uint _24879;
                    uint _24880;
                    uint _24881;
                    if (_23945)
                    {
                        precise float _24853 = 1.0f / abs(_24851);
                        precise float _24854 = (-0.0f) - _16812;
                        float _24855 = mad(_24854, _24853, 1.0f);
                        uint _24856 = asuint(_24855);
                        bool _24858 = 0.0199999995529651641845703125f > abs(_24855);
                        _24879 = _24858 ? ((_24858 && ((_24858 ? ((_24858 ? ((_24858 && (0.0f > _24851)) ? 4294967295u : 0u) : 4294967295u) + uint(_24858 && (0.0f < _24851))) : 4294967295u) != (_24858 ? ((_24858 ? (_16250 ? 4294967295u : 0u) : _24856) + uint(_24858 && (0.0f < _368))) : _24856))) ? 4294967295u : 0u) : 4294967295u;
                        _24880 = 0u;
                        _24881 = _23733;
                    }
                    else
                    {
                        _24879 = _24837;
                        _24880 = _24839;
                        _24881 = _24694;
                    }
                    uint _25606;
                    uint _25607;
                    uint _25608;
                    uint _25609;
                    uint _25610;
                    uint _25611;
                    if (_23945)
                    {
                        _25606 = _24879;
                        _25607 = _24880;
                        _25608 = _24691;
                        _25609 = _24692;
                        _25610 = _24693;
                        _25611 = _24881;
                    }
                    else
                    {
                        uint _24898 = asuint(asfloat(table_lists.Load<uint>((_139 >> 2u) * 4 + 0)));
                        uint _24899 = min(_24898, NULL_SLOT);
                        uint _24908 = asuint(asfloat(view_shifts.Load<uint>((min((min(_24898, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                        uint _24909 = 68u + _24908;
                        float _24916 = asfloat(heap_ByteAddressBuffer(_24899).Load<uint>((min(((_24909 < _24908) ? 68u : _24909), 2147483584u) >> 2u) * 4 + 0));
                        uint _24917 = 72u + _24908;
                        float _24924 = asfloat(heap_ByteAddressBuffer(_24899).Load<uint>((min(((_24917 < _24908) ? 72u : _24917), 2147483584u) >> 2u) * 4 + 0));
                        uint _24925 = 76u + _24908;
                        float _24932 = asfloat(heap_ByteAddressBuffer(_24899).Load<uint>((min(((_24925 < _24908) ? 76u : _24925), 2147483584u) >> 2u) * 4 + 0));
                        uint _24933 = 80u + _24908;
                        float _24940 = asfloat(heap_ByteAddressBuffer(_24899).Load<uint>((min(((_24933 < _24908) ? 80u : _24933), 2147483584u) >> 2u) * 4 + 0));
                        uint _24945 = asuint(asfloat(table_lists.Load<uint>((_16176 >> 2u) * 4 + 0)));
                        uint _24946 = min(_24945, NULL_SLOT);
                        uint _24955 = asuint(asfloat(view_shifts.Load<uint>((min((min(_24945, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                        uint _24956 = 272u + _24955;
                        uint _24964 = 276u + _24955;
                        uint _24972 = 280u + _24955;
                        precise float _24982 = 0.5f + float(_16272);
                        precise float _24983 = 0.5f + float(_16271);
                        float4 _24984 = heap_Texture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((min((((_105 + 256u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0))), NULL_SLOT)).Load(int3(uint2(_16272, _16271), 0u));
                        precise float _24988 = 1.0f / _24916;
                        precise float _24989 = 1.0f / _24924;
                        precise float _24990 = _24984.x + _24982;
                        precise float _24991 = _24984.y + _24983;
                        precise float _24992 = _24932 * _24990;
                        bool _24993 = _24932 == 0.0f;
                        float _24996 = (_24993 || (_24990 == 0.0f)) ? 0.0f : _24992;
                        precise float _24997 = _24940 * _24991;
                        bool _24998 = _24940 == 0.0f;
                        float _25001 = (_24998 || (_24991 == 0.0f)) ? 0.0f : _24997;
                        float _25002 = mad(_24916, _24996, -0.5f);
                        float _25003 = mad(_24924, _25001, -0.5f);
                        float _25004 = mad(_24996, 2.0f, -1.0f);
                        bool _25010 = abs(_25004) < 1.0f;
                        bool _25012 = abs(mad(_25001, 2.0f, -1.0f)) < 1.0f;
                        precise float _25013 = 1.0f + floor(_25002);
                        precise float _25014 = 1.0f + floor(_25003);
                        precise float _25015 = _25013 * _24988;
                        bool _25016 = _25013 == 0.0f;
                        precise float _25020 = _25014 * _24989;
                        bool _25021 = _25014 == 0.0f;
                        bool _25022 = _24989 == 0.0f;
                        float4 _25036 = heap_Texture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((_24039 >> 2u) * 4 + 0))), NULL_SLOT)).GatherRed(_61, float2((_25016 || (_24988 == 0.0f)) ? 0.0f : _25015, (_25021 || _25022) ? 0.0f : _25020));
                        uint _25038 = asuint(_25036.x);
                        uint _25040 = asuint(_25036.y);
                        uint _25042 = asuint(_25036.z);
                        uint _25044 = asuint(_25036.w);
                        float _25045 = frac(_25002);
                        float _25047 = (_25045 >= 1.0f) ? 0.999999940395355224609375f : _25045;
                        float _25048 = frac(_25003);
                        float _25050 = (_25048 >= 1.0f) ? 0.999999940395355224609375f : _25048;
                        precise float _25051 = 1.0f - _25047;
                        precise float _25052 = 1.0f - _25050;
                        precise float _25053 = _25050 * _25047;
                        bool _25054 = _25050 == 0.0f;
                        bool _25055 = _25047 == 0.0f;
                        float _25057 = (_25054 || _25055) ? 0.0f : _25053;
                        precise float _25058 = _25052 * _25051;
                        bool _25059 = _25052 == 0.0f;
                        bool _25060 = _25051 == 0.0f;
                        float _25062 = (_25059 || _25060) ? 0.0f : _25058;
                        precise float _25063 = _25052 * _25047;
                        float _25065 = (_25059 || _25055) ? 0.0f : _25063;
                        precise float _25066 = _25051 * _25050;
                        float _25068 = (_25060 || _25054) ? 0.0f : _25066;
                        float _25070 = float(_25044 & 255u);
                        float _25072 = float(_25042 & 255u);
                        float _25074 = float(_25038 & 255u);
                        float _25076 = float(_25040 & 255u);
                        uint _25078 = (_25042 >> 8u) & 15u;
                        precise float _25079 = 0.0039215688593685626983642578125f * _25070;
                        float _25081 = (_25070 == 0.0f) ? 0.0f : _25079;
                        uint _25083 = (_25038 >> 8u) & 15u;
                        uint _25085 = (_25040 >> 8u) & 15u;
                        precise float _25086 = 0.0039215688593685626983642578125f * _25072;
                        float _25088 = (_25072 == 0.0f) ? 0.0f : _25086;
                        uint _25090 = (_25044 >> 8u) & 15u;
                        precise float _25091 = 0.0039215688593685626983642578125f * _25074;
                        float _25093 = (_25074 == 0.0f) ? 0.0f : _25091;
                        precise float _25094 = 0.0039215688593685626983642578125f * _25076;
                        float _25096 = (_25076 == 0.0f) ? 0.0f : _25094;
                        float _25098 = float(_25078 & 255u);
                        precise float _25100 = _25088 * _25088;
                        float _25102 = (_25088 == 0.0f) ? 0.0f : _25100;
                        precise float _25106 = _25093 * _25093;
                        precise float _25113 = _25081 * _25081;
                        float _25115 = (_25081 == 0.0f) ? 0.0f : _25113;
                        precise float _25117 = _25096 * _25096;
                        uint _25583;
                        uint _25584;
                        uint _25585;
                        if (_25010 ? (!_25012) : true)
                        {
                            _25583 = 1065353216u;
                            _25584 = 4294967295u;
                            _25585 = _23733;
                        }
                        else
                        {
                            precise float _25134 = _24932 * _25013;
                            precise float _25137 = _24940 * _25014;
                            precise float _25140 = _24801 + _24801;
                            precise float _25142 = _24983 + _24983;
                            precise float _25143 = 1.0f - mad(_24940, _24991, _25001);
                            float _25144 = abs(_24851);
                            precise float _25145 = _25144 * _25140;
                            float _25149 = ((_25144 == 0.0f) || (_25140 == 0.0f)) ? 0.0f : _25145;
                            uint _25158 = asuint(asfloat(table_lists.Load<uint>((_169 >> 2u) * 4 + 0)));
                            bool _25160 = (_25158 >> 31u) != 0u;
                            uint _25163 = _25160 ? (_25158 << 4u) : 0u;
                            uint _25164 = min((_25160 ? HEAP_VIEW_SLOT : _25158), NULL_SLOT);
                            uint _25167 = min(_25163, 2147483584u) >> 2u;
                            float3 _25177 = asfloat(uint3(heap_ByteAddressBuffer(_25164).Load<uint>(_25167 * 4 + 0), heap_ByteAddressBuffer(_25164).Load<uint>((_25167 + 1u) * 4 + 0), heap_ByteAddressBuffer(_25164).Load<uint>((_25167 + 2u) * 4 + 0)));
                            uint _25183 = min((_25163 + 16u), 2147483584u) >> 2u;
                            float3 _25193 = asfloat(uint3(heap_ByteAddressBuffer(_25164).Load<uint>(_25183 * 4 + 0), heap_ByteAddressBuffer(_25164).Load<uint>((_25183 + 1u) * 4 + 0), heap_ByteAddressBuffer(_25164).Load<uint>((_25183 + 2u) * 4 + 0)));
                            uint _25199 = min((_25163 + 32u), 2147483584u) >> 2u;
                            float3 _25209 = asfloat(uint3(heap_ByteAddressBuffer(_25164).Load<uint>(_25199 * 4 + 0), heap_ByteAddressBuffer(_25164).Load<uint>((_25199 + 1u) * 4 + 0), heap_ByteAddressBuffer(_25164).Load<uint>((_25199 + 2u) * 4 + 0)));
                            uint _25215 = min((_25163 + 48u), 2147483584u) >> 2u;
                            float3 _25225 = asfloat(uint3(heap_ByteAddressBuffer(_25164).Load<uint>(_25215 * 4 + 0), heap_ByteAddressBuffer(_25164).Load<uint>((_25215 + 1u) * 4 + 0), heap_ByteAddressBuffer(_25164).Load<uint>((_25215 + 2u) * 4 + 0)));
                            float _25226 = _25225.x;
                            float _25227 = _25225.y;
                            float _25228 = _25225.z;
                            uint _25233 = asuint(asfloat(table_lists.Load<uint>((_139 >> 2u) * 4 + 0)));
                            uint _25234 = min(_25233, NULL_SLOT);
                            uint _25243 = asuint(asfloat(view_shifts.Load<uint>((min((min(_25233, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                            uint _25244 = 16u + _25243;
                            uint _25252 = 20u + _25243;
                            uint _25260 = 24u + _25243;
                            uint _25268 = 28u + _25243;
                            uint _25276 = 32u + _25243;
                            uint _25284 = 36u + _25243;
                            uint _25292 = 40u + _25243;
                            uint _25300 = 44u + _25243;
                            uint _25308 = 48u + _25243;
                            precise float _25316 = _24982 + _24982;
                            precise float _25317 = (-0.0f) - _25142;
                            float _25318 = mad(_25317, _24940, 1.0f);
                            float4 _25330 = heap_Texture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((min((((_105 + 224u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0))), NULL_SLOT)).GatherRed(_61, float2((_24993 || _25016) ? 0.0f : _25134, (_24998 || _25021) ? 0.0f : _25137));
                            float _25335 = mad(_25316, _24932, -1.0f);
                            precise float _25338 = _25149 * _24989;
                            float _25341 = ((_25149 == 0.0f) || _25022) ? 0.0f : _25338;
                            float _25347 = mad(_25193.x, _25004, mad(_25193.y, _25143, _25193.z));
                            float _25348 = mad(_25177.x, _25004, mad(_25177.y, _25143, _25177.z));
                            float _25350 = mad(_25209.x, _25004, mad(_25209.y, _25143, _25209.z));
                            precise float _25352 = ((((1065353216u | _24015) & 2147483647u) == 0u) ? asfloat(1065353216u & _24015) : max(1.0f, asfloat(_24015))) * asfloat((_25010 && (_25012 && (0.0f > _24851))) ? 1077936128u : 1099956224u);
                            float _25353 = mad(asfloat(heap_ByteAddressBuffer(_25234).Load<uint>((min(((_25268 < _25243) ? 28u : _25268), 2147483584u) >> 2u) * 4 + 0)), _25335, mad(_25318, asfloat(heap_ByteAddressBuffer(_25234).Load<uint>((min(((_25276 < _25243) ? 32u : _25276), 2147483584u) >> 2u) * 4 + 0)), asfloat(heap_ByteAddressBuffer(_25234).Load<uint>((min(((_25284 < _25243) ? 36u : _25284), 2147483584u) >> 2u) * 4 + 0))));
                            float _25354 = mad(asfloat(heap_ByteAddressBuffer(_25234).Load<uint>((min(((_25244 < _25243) ? 16u : _25244), 2147483584u) >> 2u) * 4 + 0)), _25335, mad(_25318, asfloat(heap_ByteAddressBuffer(_25234).Load<uint>((min(((_25252 < _25243) ? 20u : _25252), 2147483584u) >> 2u) * 4 + 0)), asfloat(heap_ByteAddressBuffer(_25234).Load<uint>((min(((_25260 < _25243) ? 24u : _25260), 2147483584u) >> 2u) * 4 + 0))));
                            float _25355 = mad(asfloat(heap_ByteAddressBuffer(_25234).Load<uint>((min(((_25292 < _25243) ? 40u : _25292), 2147483584u) >> 2u) * 4 + 0)), _25335, mad(_25318, asfloat(heap_ByteAddressBuffer(_25234).Load<uint>((min(((_25300 < _25243) ? 44u : _25300), 2147483584u) >> 2u) * 4 + 0)), asfloat(heap_ByteAddressBuffer(_25234).Load<uint>((min(((_25308 < _25243) ? 48u : _25308), 2147483584u) >> 2u) * 4 + 0))));
                            precise float _25356 = _25352 * _25341;
                            float _25360 = ((_25352 == 0.0f) || (_25341 == 0.0f)) ? 0.0f : _25356;
                            float _25361 = abs(_25330.z);
                            precise float _25362 = _25347 * _25361;
                            bool _25363 = _25347 == 0.0f;
                            bool _25364 = _25361 == 0.0f;
                            float _25367 = abs(_25330.y);
                            precise float _25368 = _25347 * _25367;
                            bool _25369 = _25367 == 0.0f;
                            float _25372 = abs(_25330.w);
                            precise float _25373 = _25347 * _25372;
                            bool _25374 = _25372 == 0.0f;
                            precise float _25377 = _25348 * _25361;
                            bool _25378 = _25348 == 0.0f;
                            float _25381 = abs(_25330.x);
                            precise float _25382 = _25347 * _25381;
                            bool _25383 = _25381 == 0.0f;
                            precise float _25386 = (-0.0f) - ((_25363 || _25364) ? 0.0f : _25362);
                            precise float _25388 = (-0.0f) - ((_25363 || _25369) ? 0.0f : _25368);
                            precise float _25390 = _25348 * _25367;
                            precise float _25393 = _25348 * _25372;
                            precise float _25396 = (-0.0f) - ((_25363 || _25374) ? 0.0f : _25373);
                            precise float _25398 = (-0.0f) - ((_25363 || _25383) ? 0.0f : _25382);
                            precise float _25400 = _25350 * _25361;
                            bool _25401 = _25350 == 0.0f;
                            precise float _25404 = (-0.0f) - ((_25378 || _25364) ? 0.0f : _25377);
                            precise float _25406 = _25350 * _25367;
                            precise float _25409 = _25227 + mad(_25353, _25144, _25386);
                            precise float _25410 = (-0.0f) - ((_25378 || _25369) ? 0.0f : _25390);
                            precise float _25412 = _25348 * _25381;
                            precise float _25415 = _25227 + mad(_25353, _25144, _25388);
                            precise float _25416 = _25350 * _25372;
                            precise float _25419 = (-0.0f) - ((_25378 || _25374) ? 0.0f : _25393);
                            precise float _25421 = _25227 + mad(_25353, _25144, _25396);
                            precise float _25422 = (-0.0f) - ((_25401 || _25364) ? 0.0f : _25400);
                            precise float _25424 = (-0.0f) - ((_25401 || _25369) ? 0.0f : _25406);
                            precise float _25426 = (-0.0f) - asfloat(heap_ByteAddressBuffer(_24946).Load<uint>((min(((_24964 < _24955) ? 276u : _24964), 2147483584u) >> 2u) * 4 + 0));
                            precise float _25427 = _25426 * _25409;
                            bool _25428 = _25426 == 0.0f;
                            bool _25429 = _25409 == 0.0f;
                            precise float _25432 = _25226 + mad(_25354, _25144, _25404);
                            precise float _25433 = _25409 * _25409;
                            precise float _25435 = _25350 * _25381;
                            precise float _25438 = (-0.0f) - ((_25378 || _25383) ? 0.0f : _25412);
                            precise float _25440 = _25226 + mad(_25354, _25144, _25410);
                            precise float _25441 = _25426 * _25415;
                            bool _25442 = _25415 == 0.0f;
                            precise float _25445 = _25415 * _25415;
                            precise float _25447 = _25227 + mad(_25353, _25144, _25398);
                            precise float _25448 = (-0.0f) - ((_25401 || _25374) ? 0.0f : _25416);
                            precise float _25450 = _25426 * _25421;
                            bool _25451 = _25421 == 0.0f;
                            precise float _25454 = _25226 + mad(_25354, _25144, _25419);
                            precise float _25455 = _25421 * _25421;
                            precise float _25457 = (-0.0f) - ((_25401 || _25383) ? 0.0f : _25435);
                            precise float _25459 = _25226 + mad(_25354, _25144, _25438);
                            precise float _25460 = _25426 * _25447;
                            bool _25461 = _25447 == 0.0f;
                            precise float _25464 = _25447 * _25447;
                            precise float _25466 = _25228 + mad(_25355, _25144, _25422);
                            precise float _25467 = (-0.0f) - asfloat(heap_ByteAddressBuffer(_24946).Load<uint>((min(((_24956 < _24955) ? 272u : _24956), 2147483584u) >> 2u) * 4 + 0));
                            precise float _25470 = _25228 + mad(_25355, _25144, _25424);
                            precise float _25473 = _25228 + mad(_25355, _25144, _25448);
                            precise float _25476 = (-0.0f) - asfloat(heap_ByteAddressBuffer(_24946).Load<uint>((min(((_24972 < _24955) ? 280u : _24972), 2147483584u) >> 2u) * 4 + 0));
                            float _25477 = mad(_25476, _25466, mad(_25467, _25432, (_25428 || _25429) ? 0.0f : _25427));
                            precise float _25479 = _25228 + mad(_25355, _25144, _25457);
                            float _25482 = mad(_25476, _25470, mad(_25467, _25440, (_25428 || _25442) ? 0.0f : _25441));
                            float _25484 = mad(_25476, _25473, mad(_25467, _25454, (_25428 || _25451) ? 0.0f : _25450));
                            float _25486 = mad(_25476, _25479, mad(_25467, _25459, (_25428 || _25461) ? 0.0f : _25460));
                            precise float _25488 = (-0.0f) - _25477;
                            precise float _25490 = (-0.0f) - _25482;
                            precise float _25492 = (-0.0f) - _25484;
                            precise float _25494 = (-0.0f) - _25486;
                            float _25507 = asfloat((_25010 && (_25012 && ((0u != _25078) && (sqrt(mad(_25488, _25477, mad(_25466, _25466, mad(_25432, _25432, _25429 ? 0.0f : _25433)))) < _25360)))) ? 1065353216u : 0u);
                            precise float _25508 = _25065 * _25507;
                            float _25512 = ((_25065 == 0.0f) || (_25507 == 0.0f)) ? 0.0f : _25508;
                            float _25522 = asfloat((_25010 && (_25012 && ((0u != _25085) && (sqrt(mad(_25490, _25482, mad(_25470, _25470, mad(_25440, _25440, _25442 ? 0.0f : _25445)))) < _25360)))) ? 1065353216u : 0u);
                            precise float _25523 = _25057 * _25522;
                            float _25527 = ((_25057 == 0.0f) || (_25522 == 0.0f)) ? 0.0f : _25523;
                            float _25532 = asfloat((_25010 && (_25012 && ((0u != _25090) && (sqrt(mad(_25492, _25484, mad(_25473, _25473, mad(_25454, _25454, _25451 ? 0.0f : _25455)))) < _25360)))) ? 1065353216u : 0u);
                            precise float _25534 = _25062 * _25532;
                            float _25538 = ((_25062 == 0.0f) || (_25532 == 0.0f)) ? 0.0f : _25534;
                            float _25539 = asfloat((_25010 && (_25012 && ((0u != _25083) && (sqrt(mad(_25494, _25486, mad(_25479, _25479, mad(_25459, _25459, _25461 ? 0.0f : _25464)))) < _25360)))) ? 1065353216u : 0u);
                            precise float _25541 = _25068 * _25539;
                            float _25545 = ((_25068 == 0.0f) || (_25539 == 0.0f)) ? 0.0f : _25541;
                            precise float _25546 = mad(_25062, _25532, _25512) + mad(_25068, _25539, _25527);
                            uint _32507;
                            uint _32508;
                            uint _32509;
                            if (9.9999997473787516355514526367188e-05f < _25546)
                            {
                                precise float _25548 = 1.0f / _25546;
                                precise float _25549 = _25548 * _25512;
                                bool _25550 = _25548 == 0.0f;
                                float _25553 = (_25550 || (_25512 == 0.0f)) ? 0.0f : _25549;
                                precise float _25554 = _25548 * _25538;
                                float _25557 = (_25550 || (_25538 == 0.0f)) ? 0.0f : _25554;
                                precise float _25558 = _25098 * _25553;
                                bool _25560 = _25553 == 0.0f;
                                precise float _25563 = _25102 * _25553;
                                precise float _25567 = _25548 * _25527;
                                float _25570 = (_25550 || (_25527 == 0.0f)) ? 0.0f : _25567;
                                precise float _25573 = _25548 * _25545;
                                float _25576 = (_25550 || (_25545 == 0.0f)) ? 0.0f : _25573;
                                _32507 = asuint(mad(float(_25083 & 255u), _25576, mad(float(_25085 & 255u), _25570, mad(float(_25090 & 255u), _25557, ((_25098 == 0.0f) || _25560) ? 0.0f : _25558))));
                                _32508 = 0u;
                                _32509 = asuint(mad((_25093 == 0.0f) ? 0.0f : _25106, _25576, mad((_25096 == 0.0f) ? 0.0f : _25117, _25570, mad(_25115, _25557, ((_25102 == 0.0f) || _25560) ? 0.0f : _25563))));
                            }
                            else
                            {
                                _32507 = 1065353216u;
                                _32508 = 4294967295u;
                                _32509 = _23733;
                            }
                            _25583 = _32507;
                            _25584 = _32508;
                            _25585 = _32509;
                        }
                        bool _25586 = 4294967295u == _25584;
                        precise float _25589 = 1.0f / abs(_24851);
                        precise float _25592 = (-0.0f) - _16812;
                        _25606 = (0u != (_25586 ? ((_25586 && (abs(asfloat(_25586 ? asuint(mad(_25592, asfloat(_25586 ? asuint(_25589) : _25584), 1.0f)) : _25584)) >= asfloat(_24014))) ? uint(_25586) : 0u) : 0u)) ? 4294967295u : 0u;
                        _25607 = _25583;
                        _25608 = asuint(_25115);
                        _25609 = asuint(_25098);
                        _25610 = asuint(_25102);
                        _25611 = _25585;
                    }
                    uint _25701;
                    uint _25702;
                    if (4294967295u == _25606)
                    {
                        precise float _25615 = 1.0f / abs(asfloat(_23967));
                        float _25616 = asfloat(_23976);
                        precise float _25617 = 0.25f * _25616;
                        bool _25618 = _25616 == 0.0f;
                        precise float _25620 = 1.0f / _16812;
                        float _25621 = asfloat(_23733);
                        precise float _25625 = 1.0f / abs(asfloat(_23990));
                        precise float _25627 = (-0.0f) - abs(_24851);
                        float _25629 = asfloat(_23996);
                        precise float _25633 = 1.0f / abs(asfloat(_23986));
                        bool _25636 = 0.02500000037252902984619140625f > abs(mad(_25627, _25615, 1.0f));
                        float _25637 = asfloat(_23960);
                        bool _25642 = 0.02500000037252902984619140625f > abs(mad(_25627, _25620, 1.0f));
                        bool _25645 = 0.02500000037252902984619140625f > abs(mad(_25627, _25625, 1.0f));
                        bool _25649 = 0.02500000037252902984619140625f > abs(mad(_25627, _25633, 1.0f));
                        uint _32505;
                        uint _32506;
                        if (_25636 ? false : (_25642 ? false : (_25645 ? false : (!_25649))))
                        {
                            _32505 = 0u;
                            _32506 = asuint(mad(0.25f, _25637, mad(0.25f, _25629, mad(0.25f, _25621, _25618 ? 0.0f : _25617))));
                        }
                        else
                        {
                            float _25656 = asfloat(_25642 ? 1065353216u : 0u);
                            float _25657 = asfloat(_25636 ? 1065353216u : 0u);
                            precise float _25658 = _25656 + _25657;
                            float _25659 = asfloat(_25649 ? 1065353216u : 0u);
                            float _25660 = asfloat(_25645 ? 1065353216u : 0u);
                            precise float _25661 = _25659 + _25660;
                            precise float _25662 = _25658 + _25661;
                            precise float _25663 = 1.0f / _25662;
                            precise float _25664 = _25663 * _25657;
                            bool _25665 = _25663 == 0.0f;
                            float _25668 = (_25665 || (_25657 == 0.0f)) ? 0.0f : _25664;
                            precise float _25669 = _25663 * _25656;
                            float _25672 = (_25665 || (_25656 == 0.0f)) ? 0.0f : _25669;
                            precise float _25673 = _25663 * _25660;
                            float _25676 = (_25665 || (_25660 == 0.0f)) ? 0.0f : _25673;
                            precise float _25677 = _25663 * _25659;
                            float _25680 = (_25665 || (_25659 == 0.0f)) ? 0.0f : _25677;
                            precise float _25681 = _25616 * _25668;
                            bool _25682 = _25668 == 0.0f;
                            float _25685 = asfloat(_24004);
                            precise float _25686 = _25685 * _25668;
                            _32505 = asuint(mad(asfloat(_23999), _25680, mad(asfloat(_24000), _25676, mad(asfloat(_23994), _25672, ((_25685 == 0.0f) || _25682) ? 0.0f : _25686))));
                            _32506 = asuint(mad(_25637, _25680, mad(_25629, _25676, mad(_25621, _25672, (_25618 || _25682) ? 0.0f : _25681))));
                        }
                        _25701 = _32505;
                        _25702 = _32506;
                    }
                    else
                    {
                        _25701 = _25607;
                        _25702 = _25611;
                    }
                    uint _25705 = (0.000244140625f <= asfloat(_25702)) ? _25702 : 0u;
                    float _25711 = asfloat(_25705);
                    uint _25726;
                    uint _25727;
                    uint _25728;
                    if (countbits(WaveActiveBallot(!(asfloat(WaveReadLaneAt(_25705, firstbitlow(WaveActiveBallot(true).x))) == _25711)).x) != 0u)
                    {
                        _25726 = 0u;
                        _25727 = 0u;
                        _25728 = 0u;
                    }
                    else
                    {
                        _25726 = uint((0.0f == _25711) && ((0.0f == _24724) && _24754));
                        _25727 = uint((1.0f == _25711) && (_24754 && (1.0f == _24724)));
                        _25728 = uint(_24754);
                    }
                    precise float _25731 = 0.5f + asfloat(_25701);
                    uint _25740 = WaveReadLaneFirst(_25728);
                    uint _25741 = uint(_25731);
                    uint _25747 = (((15u < _25741) ? 15u : _25741) << 8u) | uint(mad(255.0f, sqrt(_25711), 0.5f));
                    heap_RWTexture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((_24700 >> 2u) * 4 + 0))), NULL_SLOT))[uint2(_16272, _16271)] = asfloat(_25747).xxxx;
                    uint _25773 = asuint(heap_Texture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((_291 >> 2u) * 4 + 0))), NULL_SLOT)).Load(int3(uint2(_16261, _16259), 0u)).y);
                    precise float _25774 = _24833 - heap_Texture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((_277 >> 2u) * 4 + 0))), NULL_SLOT)).Load(int3(uint2(_16261, _16259), 0u)).x;
                    uint _25777 = 7u & _25773;
                    precise float _25778 = 1.0f / _25774;
                    uint _25779 = 1u & (_25773 >> 6u);
                    precise float _25783 = _24809 * _25778;
                    float _25786 = (_24844 || (_25778 == 0.0f)) ? 0.0f : _25783;
                    precise float _25789 = (-0.0f) - _25786;
                    float _25790 = ((1u == (3u & _25773)) || ((2u == _25777) || (1u == _25779))) ? _25789 : _25786;
                    uint _25818;
                    uint _25819;
                    uint _25820;
                    if (_23945)
                    {
                        precise float _25792 = 1.0f / abs(_25790);
                        precise float _25793 = (-0.0f) - _16812;
                        float _25794 = mad(_25793, _25792, 1.0f);
                        uint _25795 = asuint(_25794);
                        bool _25797 = 0.0199999995529651641845703125f > abs(_25794);
                        _25818 = 0u;
                        _25819 = _25797 ? ((_25797 && ((_25797 ? ((_25797 ? ((_25797 && (0.0f > _25790)) ? 4294967295u : 0u) : _25795) + uint(_25797 && (0.0f < _25790))) : _25795) != (_25797 ? ((_25797 ? (_16250 ? 4294967295u : 0u) : 4294967295u) + uint(_25797 && (0.0f < _368))) : 4294967295u))) ? 4294967295u : 0u) : 4294967295u;
                        _25820 = _23733;
                    }
                    else
                    {
                        _25818 = _25777;
                        _25819 = _25779;
                        _25820 = _25610;
                    }
                    uint _26551;
                    uint _26552;
                    uint _26553;
                    uint _26554;
                    uint _26555;
                    uint _26556;
                    uint _26557;
                    if (_23945)
                    {
                        _26551 = _25818;
                        _26552 = _25819;
                        _26553 = _25747;
                        _26554 = _25747;
                        _26555 = _25608;
                        _26556 = _25609;
                        _26557 = _25820;
                    }
                    else
                    {
                        uint _25837 = asuint(asfloat(table_lists.Load<uint>((_139 >> 2u) * 4 + 0)));
                        uint _25838 = min(_25837, NULL_SLOT);
                        uint _25847 = asuint(asfloat(view_shifts.Load<uint>((min((min(_25837, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                        uint _25848 = 68u + _25847;
                        float _25855 = asfloat(heap_ByteAddressBuffer(_25838).Load<uint>((min(((_25848 < _25847) ? 68u : _25848), 2147483584u) >> 2u) * 4 + 0));
                        uint _25856 = 72u + _25847;
                        float _25863 = asfloat(heap_ByteAddressBuffer(_25838).Load<uint>((min(((_25856 < _25847) ? 72u : _25856), 2147483584u) >> 2u) * 4 + 0));
                        uint _25864 = 76u + _25847;
                        float _25871 = asfloat(heap_ByteAddressBuffer(_25838).Load<uint>((min(((_25864 < _25847) ? 76u : _25864), 2147483584u) >> 2u) * 4 + 0));
                        uint _25872 = 80u + _25847;
                        float _25879 = asfloat(heap_ByteAddressBuffer(_25838).Load<uint>((min(((_25872 < _25847) ? 80u : _25872), 2147483584u) >> 2u) * 4 + 0));
                        uint _25884 = asuint(asfloat(table_lists.Load<uint>((_16176 >> 2u) * 4 + 0)));
                        uint _25885 = min(_25884, NULL_SLOT);
                        uint _25894 = asuint(asfloat(view_shifts.Load<uint>((min((min(_25884, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                        uint _25895 = 272u + _25894;
                        uint _25903 = 276u + _25894;
                        uint _25911 = 280u + _25894;
                        precise float _25921 = 0.5f + float(_16261);
                        precise float _25922 = 0.5f + float(_16259);
                        float4 _25923 = heap_Texture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((min((((_105 + 256u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0))), NULL_SLOT)).Load(int3(uint2(_16261, _16259), 0u));
                        precise float _25927 = 1.0f / _25855;
                        precise float _25928 = 1.0f / _25863;
                        precise float _25929 = _25923.x + _25921;
                        precise float _25930 = _25923.y + _25922;
                        precise float _25931 = _25871 * _25929;
                        bool _25932 = _25871 == 0.0f;
                        float _25935 = (_25932 || (_25929 == 0.0f)) ? 0.0f : _25931;
                        precise float _25936 = _25879 * _25930;
                        bool _25937 = _25879 == 0.0f;
                        float _25940 = (_25937 || (_25930 == 0.0f)) ? 0.0f : _25936;
                        float _25941 = mad(_25855, _25935, -0.5f);
                        float _25942 = mad(_25863, _25940, -0.5f);
                        float _25943 = mad(_25935, 2.0f, -1.0f);
                        bool _25949 = abs(_25943) < 1.0f;
                        bool _25951 = abs(mad(_25940, 2.0f, -1.0f)) < 1.0f;
                        precise float _25952 = 1.0f + floor(_25941);
                        precise float _25953 = 1.0f + floor(_25942);
                        precise float _25954 = _25952 * _25927;
                        bool _25955 = _25952 == 0.0f;
                        precise float _25959 = _25953 * _25928;
                        bool _25960 = _25953 == 0.0f;
                        bool _25961 = _25928 == 0.0f;
                        float _25964 = frac(_25941);
                        float _25966 = (_25964 >= 1.0f) ? 0.999999940395355224609375f : _25964;
                        float4 _25978 = heap_Texture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((_24039 >> 2u) * 4 + 0))), NULL_SLOT)).GatherRed(_61, float2((_25955 || (_25927 == 0.0f)) ? 0.0f : _25954, (_25960 || _25961) ? 0.0f : _25959));
                        uint _25980 = asuint(_25978.x);
                        uint _25982 = asuint(_25978.y);
                        uint _25984 = asuint(_25978.z);
                        uint _25986 = asuint(_25978.w);
                        float _25987 = frac(_25942);
                        float _25989 = (_25987 >= 1.0f) ? 0.999999940395355224609375f : _25987;
                        precise float _25990 = 1.0f - _25966;
                        precise float _25991 = 1.0f - _25989;
                        precise float _25992 = _25989 * _25966;
                        bool _25993 = _25989 == 0.0f;
                        bool _25994 = _25966 == 0.0f;
                        float _25996 = (_25993 || _25994) ? 0.0f : _25992;
                        precise float _25998 = _25991 * _25966;
                        bool _25999 = _25991 == 0.0f;
                        float _26001 = (_25999 || _25994) ? 0.0f : _25998;
                        precise float _26003 = _25991 * _25990;
                        bool _26004 = _25990 == 0.0f;
                        float _26006 = (_25999 || _26004) ? 0.0f : _26003;
                        precise float _26007 = _25990 * _25989;
                        float _26009 = (_26004 || _25993) ? 0.0f : _26007;
                        float _26011 = float(_25986 & 255u);
                        float _26013 = float(_25984 & 255u);
                        float _26015 = float(_25980 & 255u);
                        float _26017 = float(_25982 & 255u);
                        uint _26019 = (_25984 >> 8u) & 15u;
                        precise float _26020 = 0.0039215688593685626983642578125f * _26011;
                        float _26022 = (_26011 == 0.0f) ? 0.0f : _26020;
                        uint _26024 = (_25980 >> 8u) & 15u;
                        uint _26026 = (_25982 >> 8u) & 15u;
                        precise float _26027 = 0.0039215688593685626983642578125f * _26013;
                        float _26029 = (_26013 == 0.0f) ? 0.0f : _26027;
                        uint _26031 = (_25986 >> 8u) & 15u;
                        precise float _26032 = 0.0039215688593685626983642578125f * _26015;
                        float _26034 = (_26015 == 0.0f) ? 0.0f : _26032;
                        precise float _26035 = 0.0039215688593685626983642578125f * _26017;
                        float _26037 = (_26017 == 0.0f) ? 0.0f : _26035;
                        float _26039 = float(_26019 & 255u);
                        precise float _26040 = _26029 * _26029;
                        float _26042 = (_26029 == 0.0f) ? 0.0f : _26040;
                        precise float _26045 = _26034 * _26034;
                        float _26047 = (_26034 == 0.0f) ? 0.0f : _26045;
                        precise float _26053 = _26022 * _26022;
                        precise float _26056 = _26037 * _26037;
                        float _26058 = (_26037 == 0.0f) ? 0.0f : _26056;
                        uint _26526;
                        uint _26527;
                        uint _26528;
                        uint _26529;
                        uint _26530;
                        if (_25949 ? (!_25951) : true)
                        {
                            _26526 = 1065353216u;
                            _26527 = 4294967295u;
                            _26528 = asuint(_25996);
                            _26529 = asuint(_26001);
                            _26530 = _23733;
                        }
                        else
                        {
                            precise float _26074 = _25871 * _25952;
                            precise float _26077 = _25879 * _25953;
                            precise float _26080 = _24801 + _24801;
                            precise float _26082 = _25922 + _25922;
                            precise float _26083 = 1.0f - mad(_25879, _25930, _25940);
                            float _26084 = abs(_25790);
                            precise float _26085 = _26084 * _26080;
                            float _26089 = ((_26084 == 0.0f) || (_26080 == 0.0f)) ? 0.0f : _26085;
                            uint _26098 = asuint(asfloat(table_lists.Load<uint>((_169 >> 2u) * 4 + 0)));
                            bool _26100 = (_26098 >> 31u) != 0u;
                            uint _26103 = _26100 ? (_26098 << 4u) : 0u;
                            uint _26104 = min((_26100 ? HEAP_VIEW_SLOT : _26098), NULL_SLOT);
                            uint _26107 = min(_26103, 2147483584u) >> 2u;
                            float3 _26117 = asfloat(uint3(heap_ByteAddressBuffer(_26104).Load<uint>(_26107 * 4 + 0), heap_ByteAddressBuffer(_26104).Load<uint>((_26107 + 1u) * 4 + 0), heap_ByteAddressBuffer(_26104).Load<uint>((_26107 + 2u) * 4 + 0)));
                            uint _26123 = min((_26103 + 16u), 2147483584u) >> 2u;
                            float3 _26133 = asfloat(uint3(heap_ByteAddressBuffer(_26104).Load<uint>(_26123 * 4 + 0), heap_ByteAddressBuffer(_26104).Load<uint>((_26123 + 1u) * 4 + 0), heap_ByteAddressBuffer(_26104).Load<uint>((_26123 + 2u) * 4 + 0)));
                            uint _26139 = min((_26103 + 32u), 2147483584u) >> 2u;
                            float3 _26149 = asfloat(uint3(heap_ByteAddressBuffer(_26104).Load<uint>(_26139 * 4 + 0), heap_ByteAddressBuffer(_26104).Load<uint>((_26139 + 1u) * 4 + 0), heap_ByteAddressBuffer(_26104).Load<uint>((_26139 + 2u) * 4 + 0)));
                            uint _26155 = min((_26103 + 48u), 2147483584u) >> 2u;
                            float3 _26165 = asfloat(uint3(heap_ByteAddressBuffer(_26104).Load<uint>(_26155 * 4 + 0), heap_ByteAddressBuffer(_26104).Load<uint>((_26155 + 1u) * 4 + 0), heap_ByteAddressBuffer(_26104).Load<uint>((_26155 + 2u) * 4 + 0)));
                            float _26166 = _26165.x;
                            float _26167 = _26165.y;
                            float _26168 = _26165.z;
                            uint _26173 = asuint(asfloat(table_lists.Load<uint>((_139 >> 2u) * 4 + 0)));
                            uint _26174 = min(_26173, NULL_SLOT);
                            uint _26183 = asuint(asfloat(view_shifts.Load<uint>((min((min(_26173, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                            uint _26184 = 16u + _26183;
                            uint _26192 = 20u + _26183;
                            uint _26200 = 24u + _26183;
                            uint _26208 = 28u + _26183;
                            uint _26216 = 32u + _26183;
                            uint _26224 = 36u + _26183;
                            uint _26232 = 40u + _26183;
                            uint _26240 = 44u + _26183;
                            uint _26248 = 48u + _26183;
                            precise float _26256 = _25921 + _25921;
                            precise float _26257 = (-0.0f) - _26082;
                            float _26258 = mad(_26257, _25879, 1.0f);
                            float4 _26270 = heap_Texture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((min((((_105 + 224u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0))), NULL_SLOT)).GatherRed(_61, float2((_25932 || _25955) ? 0.0f : _26074, (_25937 || _25960) ? 0.0f : _26077));
                            float _26275 = mad(_26256, _25871, -1.0f);
                            precise float _26277 = _26089 * _25928;
                            float _26280 = ((_26089 == 0.0f) || _25961) ? 0.0f : _26277;
                            float _26286 = mad(_26133.x, _25943, mad(_26133.y, _26083, _26133.z));
                            float _26287 = mad(_26117.x, _25943, mad(_26117.y, _26083, _26117.z));
                            float _26289 = mad(_26149.x, _25943, mad(_26149.y, _26083, _26149.z));
                            precise float _26291 = ((((1065353216u | _24015) & 2147483647u) == 0u) ? asfloat(1065353216u & _24015) : max(1.0f, asfloat(_24015))) * asfloat((_25949 && (_25951 && (0.0f > _25790))) ? 1077936128u : 1099956224u);
                            float _26292 = mad(asfloat(heap_ByteAddressBuffer(_26174).Load<uint>((min(((_26208 < _26183) ? 28u : _26208), 2147483584u) >> 2u) * 4 + 0)), _26275, mad(_26258, asfloat(heap_ByteAddressBuffer(_26174).Load<uint>((min(((_26216 < _26183) ? 32u : _26216), 2147483584u) >> 2u) * 4 + 0)), asfloat(heap_ByteAddressBuffer(_26174).Load<uint>((min(((_26224 < _26183) ? 36u : _26224), 2147483584u) >> 2u) * 4 + 0))));
                            float _26293 = mad(asfloat(heap_ByteAddressBuffer(_26174).Load<uint>((min(((_26184 < _26183) ? 16u : _26184), 2147483584u) >> 2u) * 4 + 0)), _26275, mad(_26258, asfloat(heap_ByteAddressBuffer(_26174).Load<uint>((min(((_26192 < _26183) ? 20u : _26192), 2147483584u) >> 2u) * 4 + 0)), asfloat(heap_ByteAddressBuffer(_26174).Load<uint>((min(((_26200 < _26183) ? 24u : _26200), 2147483584u) >> 2u) * 4 + 0))));
                            float _26294 = mad(asfloat(heap_ByteAddressBuffer(_26174).Load<uint>((min(((_26232 < _26183) ? 40u : _26232), 2147483584u) >> 2u) * 4 + 0)), _26275, mad(_26258, asfloat(heap_ByteAddressBuffer(_26174).Load<uint>((min(((_26240 < _26183) ? 44u : _26240), 2147483584u) >> 2u) * 4 + 0)), asfloat(heap_ByteAddressBuffer(_26174).Load<uint>((min(((_26248 < _26183) ? 48u : _26248), 2147483584u) >> 2u) * 4 + 0))));
                            precise float _26296 = _26291 * _26280;
                            float _26300 = ((_26291 == 0.0f) || (_26280 == 0.0f)) ? 0.0f : _26296;
                            float _26301 = abs(_26270.z);
                            precise float _26302 = _26286 * _26301;
                            bool _26303 = _26286 == 0.0f;
                            bool _26304 = _26301 == 0.0f;
                            float _26307 = abs(_26270.y);
                            precise float _26308 = _26286 * _26307;
                            bool _26309 = _26307 == 0.0f;
                            float _26312 = abs(_26270.w);
                            precise float _26313 = _26286 * _26312;
                            bool _26314 = _26312 == 0.0f;
                            precise float _26317 = _26287 * _26301;
                            bool _26318 = _26287 == 0.0f;
                            float _26321 = abs(_26270.x);
                            precise float _26322 = _26286 * _26321;
                            bool _26323 = _26321 == 0.0f;
                            precise float _26326 = (-0.0f) - ((_26303 || _26304) ? 0.0f : _26302);
                            precise float _26328 = (-0.0f) - ((_26303 || _26309) ? 0.0f : _26308);
                            precise float _26330 = _26287 * _26307;
                            precise float _26333 = _26287 * _26312;
                            precise float _26336 = (-0.0f) - ((_26303 || _26314) ? 0.0f : _26313);
                            precise float _26338 = (-0.0f) - ((_26303 || _26323) ? 0.0f : _26322);
                            precise float _26340 = _26289 * _26301;
                            bool _26341 = _26289 == 0.0f;
                            precise float _26344 = (-0.0f) - ((_26318 || _26304) ? 0.0f : _26317);
                            precise float _26346 = _26289 * _26307;
                            precise float _26349 = _26167 + mad(_26292, _26084, _26326);
                            precise float _26350 = (-0.0f) - ((_26318 || _26309) ? 0.0f : _26330);
                            precise float _26352 = _26287 * _26321;
                            precise float _26355 = _26167 + mad(_26292, _26084, _26328);
                            precise float _26356 = _26289 * _26312;
                            precise float _26359 = (-0.0f) - ((_26318 || _26314) ? 0.0f : _26333);
                            precise float _26361 = _26167 + mad(_26292, _26084, _26336);
                            precise float _26362 = (-0.0f) - ((_26341 || _26304) ? 0.0f : _26340);
                            precise float _26364 = (-0.0f) - ((_26341 || _26309) ? 0.0f : _26346);
                            precise float _26366 = (-0.0f) - asfloat(heap_ByteAddressBuffer(_25885).Load<uint>((min(((_25903 < _25894) ? 276u : _25903), 2147483584u) >> 2u) * 4 + 0));
                            precise float _26367 = _26366 * _26349;
                            bool _26368 = _26366 == 0.0f;
                            bool _26369 = _26349 == 0.0f;
                            precise float _26372 = _26166 + mad(_26293, _26084, _26344);
                            precise float _26373 = _26349 * _26349;
                            precise float _26375 = _26289 * _26321;
                            precise float _26378 = (-0.0f) - ((_26318 || _26323) ? 0.0f : _26352);
                            precise float _26380 = _26166 + mad(_26293, _26084, _26350);
                            precise float _26381 = _26366 * _26355;
                            bool _26382 = _26355 == 0.0f;
                            precise float _26385 = _26355 * _26355;
                            precise float _26387 = _26167 + mad(_26292, _26084, _26338);
                            precise float _26388 = (-0.0f) - ((_26341 || _26314) ? 0.0f : _26356);
                            precise float _26390 = _26366 * _26361;
                            bool _26391 = _26361 == 0.0f;
                            precise float _26394 = _26166 + mad(_26293, _26084, _26359);
                            precise float _26395 = _26361 * _26361;
                            precise float _26397 = (-0.0f) - ((_26341 || _26323) ? 0.0f : _26375);
                            precise float _26399 = _26166 + mad(_26293, _26084, _26378);
                            precise float _26400 = _26366 * _26387;
                            bool _26401 = _26387 == 0.0f;
                            precise float _26404 = _26387 * _26387;
                            precise float _26406 = _26168 + mad(_26294, _26084, _26362);
                            precise float _26407 = (-0.0f) - asfloat(heap_ByteAddressBuffer(_25885).Load<uint>((min(((_25895 < _25894) ? 272u : _25895), 2147483584u) >> 2u) * 4 + 0));
                            precise float _26410 = _26168 + mad(_26294, _26084, _26364);
                            precise float _26413 = _26168 + mad(_26294, _26084, _26388);
                            precise float _26416 = (-0.0f) - asfloat(heap_ByteAddressBuffer(_25885).Load<uint>((min(((_25911 < _25894) ? 280u : _25911), 2147483584u) >> 2u) * 4 + 0));
                            float _26417 = mad(_26416, _26406, mad(_26407, _26372, (_26368 || _26369) ? 0.0f : _26367));
                            precise float _26419 = _26168 + mad(_26294, _26084, _26397);
                            float _26422 = mad(_26416, _26410, mad(_26407, _26380, (_26368 || _26382) ? 0.0f : _26381));
                            float _26424 = mad(_26416, _26413, mad(_26407, _26394, (_26368 || _26391) ? 0.0f : _26390));
                            float _26426 = mad(_26416, _26419, mad(_26407, _26399, (_26368 || _26401) ? 0.0f : _26400));
                            precise float _26428 = (-0.0f) - _26417;
                            precise float _26430 = (-0.0f) - _26422;
                            precise float _26432 = (-0.0f) - _26424;
                            precise float _26434 = (-0.0f) - _26426;
                            float _26447 = asfloat((_25949 && (_25951 && ((0u != _26019) && (sqrt(mad(_26428, _26417, mad(_26406, _26406, mad(_26372, _26372, _26369 ? 0.0f : _26373)))) < _26300)))) ? 1065353216u : 0u);
                            precise float _26448 = _26001 * _26447;
                            float _26452 = ((_26001 == 0.0f) || (_26447 == 0.0f)) ? 0.0f : _26448;
                            float _26463 = asfloat((_25949 && (_25951 && ((0u != _26026) && (sqrt(mad(_26430, _26422, mad(_26410, _26410, mad(_26380, _26380, _26382 ? 0.0f : _26385)))) < _26300)))) ? 1065353216u : 0u);
                            precise float _26464 = _25996 * _26463;
                            float _26468 = ((_25996 == 0.0f) || (_26463 == 0.0f)) ? 0.0f : _26464;
                            uint _26469 = asuint(_26468);
                            float _26474 = asfloat((_25949 && (_25951 && ((0u != _26031) && (sqrt(mad(_26432, _26424, mad(_26413, _26413, mad(_26394, _26394, _26391 ? 0.0f : _26395)))) < _26300)))) ? 1065353216u : 0u);
                            precise float _26476 = _26006 * _26474;
                            float _26480 = ((_26006 == 0.0f) || (_26474 == 0.0f)) ? 0.0f : _26476;
                            float _26481 = asfloat((_25949 && (_25951 && ((0u != _26024) && (sqrt(mad(_26434, _26426, mad(_26419, _26419, mad(_26399, _26399, _26401 ? 0.0f : _26404)))) < _26300)))) ? 1065353216u : 0u);
                            precise float _26483 = _26009 * _26481;
                            float _26487 = ((_26009 == 0.0f) || (_26481 == 0.0f)) ? 0.0f : _26483;
                            precise float _26488 = mad(_26006, _26474, _26452) + mad(_26009, _26481, _26468);
                            uint _32500;
                            uint _32501;
                            uint _32502;
                            uint _32503;
                            uint _32504;
                            if (9.9999997473787516355514526367188e-05f < _26488)
                            {
                                precise float _26490 = 1.0f / _26488;
                                precise float _26491 = _26490 * _26452;
                                bool _26492 = _26490 == 0.0f;
                                float _26495 = (_26492 || (_26452 == 0.0f)) ? 0.0f : _26491;
                                precise float _26496 = _26490 * _26480;
                                float _26499 = (_26492 || (_26480 == 0.0f)) ? 0.0f : _26496;
                                precise float _26501 = _26039 * _26495;
                                bool _26503 = _26495 == 0.0f;
                                precise float _26506 = _26042 * _26495;
                                precise float _26510 = _26490 * _26468;
                                float _26513 = (_26492 || (_26468 == 0.0f)) ? 0.0f : _26510;
                                precise float _26516 = _26490 * _26487;
                                float _26519 = (_26492 || (_26487 == 0.0f)) ? 0.0f : _26516;
                                _32500 = asuint(mad(float(_26024 & 255u), _26519, mad(float(_26026 & 255u), _26513, mad(float(_26031 & 255u), _26499, ((_26039 == 0.0f) || _26503) ? 0.0f : _26501))));
                                _32501 = 0u;
                                _32502 = _26469;
                                _32503 = asuint(_26499);
                                _32504 = asuint(mad(_26047, _26519, mad(_26058, _26513, mad((_26022 == 0.0f) ? 0.0f : _26053, _26499, ((_26042 == 0.0f) || _26503) ? 0.0f : _26506))));
                            }
                            else
                            {
                                _32500 = 1065353216u;
                                _32501 = 4294967295u;
                                _32502 = _26469;
                                _32503 = asuint(_26452);
                                _32504 = _23733;
                            }
                            _26526 = _32500;
                            _26527 = _32501;
                            _26528 = _32502;
                            _26529 = _32503;
                            _26530 = _32504;
                        }
                        bool _26531 = 4294967295u == _26527;
                        precise float _26534 = 1.0f / abs(_25790);
                        precise float _26537 = (-0.0f) - _16812;
                        _26551 = _26526;
                        _26552 = (0u != (_26531 ? ((_26531 && (abs(asfloat(_26531 ? asuint(mad(_26537, asfloat(_26531 ? asuint(_26534) : _26527), 1.0f)) : _26527)) >= asfloat(_24014))) ? uint(_26531) : 0u) : 0u)) ? 4294967295u : 0u;
                        _26553 = asuint(_26047);
                        _26554 = _26528;
                        _26555 = asuint(_26058);
                        _26556 = _26529;
                        _26557 = _26530;
                    }
                    uint _26647;
                    uint _26648;
                    uint _26649;
                    if (4294967295u == _26552)
                    {
                        precise float _26561 = 1.0f / abs(asfloat(_23967));
                        float _26562 = asfloat(_23976);
                        precise float _26563 = 0.25f * _26562;
                        bool _26564 = _26562 == 0.0f;
                        precise float _26566 = 1.0f / _16812;
                        float _26567 = asfloat(_23733);
                        precise float _26571 = 1.0f / abs(asfloat(_23990));
                        precise float _26573 = (-0.0f) - abs(_25790);
                        float _26575 = asfloat(_23996);
                        precise float _26579 = 1.0f / abs(asfloat(_23986));
                        bool _26582 = 0.02500000037252902984619140625f > abs(mad(_26573, _26561, 1.0f));
                        float _26583 = asfloat(_23960);
                        bool _26588 = 0.02500000037252902984619140625f > abs(mad(_26573, _26566, 1.0f));
                        bool _26591 = 0.02500000037252902984619140625f > abs(mad(_26573, _26571, 1.0f));
                        bool _26595 = 0.02500000037252902984619140625f > abs(mad(_26573, _26579, 1.0f));
                        uint _26597 = _26595 ? 1065353216u : 0u;
                        uint _32497;
                        uint _32498;
                        uint _32499;
                        if (_26582 ? false : (_26588 ? false : (_26591 ? false : (!_26595))))
                        {
                            _32497 = 0u;
                            _32498 = _26597;
                            _32499 = asuint(mad(0.25f, _26583, mad(0.25f, _26575, mad(0.25f, _26567, _26564 ? 0.0f : _26563))));
                        }
                        else
                        {
                            float _26602 = asfloat(_26588 ? 1065353216u : 0u);
                            float _26603 = asfloat(_26582 ? 1065353216u : 0u);
                            precise float _26604 = _26602 + _26603;
                            float _26605 = asfloat(_26597);
                            float _26606 = asfloat(_26591 ? 1065353216u : 0u);
                            precise float _26607 = _26605 + _26606;
                            precise float _26608 = _26604 + _26607;
                            precise float _26609 = 1.0f / _26608;
                            precise float _26610 = _26609 * _26603;
                            bool _26611 = _26609 == 0.0f;
                            float _26614 = (_26611 || (_26603 == 0.0f)) ? 0.0f : _26610;
                            precise float _26615 = _26609 * _26602;
                            float _26618 = (_26611 || (_26602 == 0.0f)) ? 0.0f : _26615;
                            precise float _26619 = _26609 * _26606;
                            float _26622 = (_26611 || (_26606 == 0.0f)) ? 0.0f : _26619;
                            precise float _26623 = _26562 * _26614;
                            bool _26624 = _26614 == 0.0f;
                            float _26627 = asfloat(_24004);
                            precise float _26628 = _26627 * _26614;
                            precise float _26635 = _26609 * _26605;
                            float _26638 = (_26611 || (_26605 == 0.0f)) ? 0.0f : _26635;
                            _32497 = asuint(mad(asfloat(_23999), _26638, mad(asfloat(_24000), _26622, mad(asfloat(_23994), _26618, ((_26627 == 0.0f) || _26624) ? 0.0f : _26628))));
                            _32498 = _26597;
                            _32499 = asuint(mad(_26583, _26638, mad(_26575, _26622, mad(_26567, _26618, (_26564 || _26624) ? 0.0f : _26623))));
                        }
                        _26647 = _32497;
                        _26648 = _32498;
                        _26649 = _32499;
                    }
                    else
                    {
                        _26647 = _26551;
                        _26648 = _26553;
                        _26649 = _26557;
                    }
                    uint _26652 = (0.000244140625f <= asfloat(_26649)) ? _26649 : 0u;
                    float _26658 = asfloat(_26652);
                    uint _26673;
                    uint _26674;
                    uint _26675;
                    if (countbits(WaveActiveBallot(!(asfloat(WaveReadLaneAt(_26652, firstbitlow(WaveActiveBallot(true).x))) == _26658)).x) != 0u)
                    {
                        _26673 = 0u;
                        _26674 = 0u;
                        _26675 = 0u;
                    }
                    else
                    {
                        _26673 = _25740;
                        _26674 = uint((0u != _25726) && (0.0f == _26658));
                        _26675 = uint((0u != _25727) && (1.0f == _26658));
                    }
                    precise float _26678 = 0.5f + asfloat(_26647);
                    uint _26687 = uint(_26678);
                    uint _26693 = (((15u < _26687) ? 15u : _26687) << 8u) | uint(mad(255.0f, sqrt(_26658), 0.5f));
                    heap_RWTexture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((_24700 >> 2u) * 4 + 0))), NULL_SLOT))[uint2(_16261, _16259)] = asfloat(_26693).xxxx;
                    uint _26719 = asuint(heap_Texture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((_291 >> 2u) * 4 + 0))), NULL_SLOT)).Load(int3(uint2(_16268, _16260), 0u)).y);
                    precise float _26720 = _24833 - heap_Texture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((_277 >> 2u) * 4 + 0))), NULL_SLOT)).Load(int3(uint2(_16268, _16260), 0u)).x;
                    uint _26723 = 7u & _26719;
                    precise float _26724 = 1.0f / _26720;
                    uint _26725 = 1u & (_26719 >> 6u);
                    precise float _26729 = _24809 * _26724;
                    float _26732 = (_24844 || (_26724 == 0.0f)) ? 0.0f : _26729;
                    precise float _26735 = (-0.0f) - _26732;
                    float _26736 = ((1u == (3u & _26719)) || ((2u == _26723) || (1u == _26725))) ? _26735 : _26732;
                    uint _26764;
                    uint _26765;
                    uint _26766;
                    if (_23945)
                    {
                        precise float _26738 = 1.0f / abs(_26736);
                        precise float _26739 = (-0.0f) - _16812;
                        float _26740 = mad(_26739, _26738, 1.0f);
                        uint _26741 = asuint(_26740);
                        bool _26743 = 0.0199999995529651641845703125f > abs(_26740);
                        _26764 = 0u;
                        _26765 = _26743 ? ((_26743 && ((_26743 ? ((_26743 ? ((_26743 && (0.0f > _26736)) ? 4294967295u : 0u) : _26741) + uint(_26743 && (0.0f < _26736))) : _26741) != (_26743 ? ((_26743 ? (_16250 ? 4294967295u : 0u) : 4294967295u) + uint(_26743 && (0.0f < _368))) : 4294967295u))) ? 4294967295u : 0u) : 4294967295u;
                        _26766 = _23733;
                    }
                    else
                    {
                        _26764 = _26723;
                        _26765 = _26725;
                        _26766 = _26556;
                    }
                    uint _27497;
                    uint _27498;
                    uint _27499;
                    uint _27500;
                    uint _27501;
                    uint _27502;
                    uint _27503;
                    if (_23945)
                    {
                        _27497 = _26764;
                        _27498 = _26765;
                        _27499 = _26693;
                        _27500 = _26648;
                        _27501 = _26554;
                        _27502 = _26555;
                        _27503 = _26766;
                    }
                    else
                    {
                        uint _26783 = asuint(asfloat(table_lists.Load<uint>((_139 >> 2u) * 4 + 0)));
                        uint _26784 = min(_26783, NULL_SLOT);
                        uint _26793 = asuint(asfloat(view_shifts.Load<uint>((min((min(_26783, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                        uint _26794 = 68u + _26793;
                        float _26801 = asfloat(heap_ByteAddressBuffer(_26784).Load<uint>((min(((_26794 < _26793) ? 68u : _26794), 2147483584u) >> 2u) * 4 + 0));
                        uint _26802 = 72u + _26793;
                        float _26809 = asfloat(heap_ByteAddressBuffer(_26784).Load<uint>((min(((_26802 < _26793) ? 72u : _26802), 2147483584u) >> 2u) * 4 + 0));
                        uint _26810 = 76u + _26793;
                        float _26817 = asfloat(heap_ByteAddressBuffer(_26784).Load<uint>((min(((_26810 < _26793) ? 76u : _26810), 2147483584u) >> 2u) * 4 + 0));
                        uint _26818 = 80u + _26793;
                        float _26825 = asfloat(heap_ByteAddressBuffer(_26784).Load<uint>((min(((_26818 < _26793) ? 80u : _26818), 2147483584u) >> 2u) * 4 + 0));
                        uint _26830 = asuint(asfloat(table_lists.Load<uint>((_16176 >> 2u) * 4 + 0)));
                        uint _26831 = min(_26830, NULL_SLOT);
                        uint _26840 = asuint(asfloat(view_shifts.Load<uint>((min((min(_26830, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                        uint _26841 = 272u + _26840;
                        uint _26849 = 276u + _26840;
                        uint _26857 = 280u + _26840;
                        precise float _26867 = 0.5f + float(_16268);
                        precise float _26868 = 0.5f + float(_16260);
                        float4 _26869 = heap_Texture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((min((((_105 + 256u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0))), NULL_SLOT)).Load(int3(uint2(_16268, _16260), 0u));
                        precise float _26873 = 1.0f / _26801;
                        precise float _26874 = 1.0f / _26809;
                        precise float _26875 = _26869.x + _26867;
                        precise float _26876 = _26869.y + _26868;
                        precise float _26877 = _26817 * _26875;
                        bool _26878 = _26817 == 0.0f;
                        float _26881 = (_26878 || (_26875 == 0.0f)) ? 0.0f : _26877;
                        precise float _26882 = _26825 * _26876;
                        bool _26883 = _26825 == 0.0f;
                        float _26886 = (_26883 || (_26876 == 0.0f)) ? 0.0f : _26882;
                        float _26887 = mad(_26801, _26881, -0.5f);
                        float _26888 = mad(_26809, _26886, -0.5f);
                        float _26889 = mad(_26881, 2.0f, -1.0f);
                        float _26893 = frac(_26887);
                        float _26895 = (_26893 >= 1.0f) ? 0.999999940395355224609375f : _26893;
                        float _26896 = frac(_26888);
                        float _26898 = (_26896 >= 1.0f) ? 0.999999940395355224609375f : _26896;
                        bool _26900 = abs(_26889) < 1.0f;
                        precise float _26901 = 1.0f + floor(_26887);
                        precise float _26902 = 1.0f + floor(_26888);
                        precise float _26903 = 1.0f - _26895;
                        precise float _26904 = 1.0f - _26898;
                        precise float _26905 = _26898 * _26895;
                        bool _26906 = _26898 == 0.0f;
                        bool _26907 = _26895 == 0.0f;
                        float _26909 = (_26906 || _26907) ? 0.0f : _26905;
                        precise float _26911 = _26901 * _26873;
                        bool _26912 = _26901 == 0.0f;
                        precise float _26916 = _26902 * _26874;
                        bool _26917 = _26902 == 0.0f;
                        bool _26918 = _26874 == 0.0f;
                        precise float _26922 = _26904 * _26895;
                        bool _26923 = _26904 == 0.0f;
                        float _26925 = (_26923 || _26907) ? 0.0f : _26922;
                        precise float _26927 = _26903 * _26898;
                        bool _26928 = _26903 == 0.0f;
                        float _26930 = (_26928 || _26906) ? 0.0f : _26927;
                        float4 _26942 = heap_Texture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((_24039 >> 2u) * 4 + 0))), NULL_SLOT)).GatherRed(_61, float2((_26912 || (_26873 == 0.0f)) ? 0.0f : _26911, (_26917 || _26918) ? 0.0f : _26916));
                        uint _26944 = asuint(_26942.x);
                        uint _26946 = asuint(_26942.y);
                        uint _26948 = asuint(_26942.z);
                        uint _26950 = asuint(_26942.w);
                        bool _26952 = abs(mad(_26886, 2.0f, -1.0f)) < 1.0f;
                        precise float _26953 = _26904 * _26903;
                        float _26955 = (_26923 || _26928) ? 0.0f : _26953;
                        float _26957 = float(_26950 & 255u);
                        float _26959 = float(_26948 & 255u);
                        float _26961 = float(_26944 & 255u);
                        float _26963 = float(_26946 & 255u);
                        uint _26965 = (_26948 >> 8u) & 15u;
                        precise float _26966 = 0.0039215688593685626983642578125f * _26957;
                        float _26968 = (_26957 == 0.0f) ? 0.0f : _26966;
                        uint _26970 = (_26944 >> 8u) & 15u;
                        uint _26972 = (_26946 >> 8u) & 15u;
                        precise float _26973 = 0.0039215688593685626983642578125f * _26959;
                        float _26975 = (_26959 == 0.0f) ? 0.0f : _26973;
                        uint _26977 = (_26950 >> 8u) & 15u;
                        precise float _26978 = 0.0039215688593685626983642578125f * _26961;
                        float _26980 = (_26961 == 0.0f) ? 0.0f : _26978;
                        precise float _26981 = 0.0039215688593685626983642578125f * _26963;
                        float _26983 = (_26963 == 0.0f) ? 0.0f : _26981;
                        float _26985 = float(_26965 & 255u);
                        precise float _26986 = _26975 * _26975;
                        float _26988 = (_26975 == 0.0f) ? 0.0f : _26986;
                        float _26990 = float(_26977 & 255u);
                        precise float _26992 = _26980 * _26980;
                        precise float _26999 = _26968 * _26968;
                        precise float _27002 = _26983 * _26983;
                        float _27004 = (_26983 == 0.0f) ? 0.0f : _27002;
                        uint _27472;
                        uint _27473;
                        uint _27474;
                        uint _27475;
                        uint _27476;
                        if (_26900 ? (!_26952) : true)
                        {
                            _27472 = 1065353216u;
                            _27473 = 4294967295u;
                            _27474 = asuint(_26909);
                            _27475 = asuint(_26925);
                            _27476 = _23733;
                        }
                        else
                        {
                            precise float _27020 = _26817 * _26901;
                            precise float _27023 = _26825 * _26902;
                            precise float _27026 = _24801 + _24801;
                            precise float _27028 = _26868 + _26868;
                            precise float _27029 = 1.0f - mad(_26825, _26876, _26886);
                            float _27030 = abs(_26736);
                            precise float _27031 = _27030 * _27026;
                            float _27035 = ((_27030 == 0.0f) || (_27026 == 0.0f)) ? 0.0f : _27031;
                            uint _27044 = asuint(asfloat(table_lists.Load<uint>((_169 >> 2u) * 4 + 0)));
                            bool _27046 = (_27044 >> 31u) != 0u;
                            uint _27049 = _27046 ? (_27044 << 4u) : 0u;
                            uint _27050 = min((_27046 ? HEAP_VIEW_SLOT : _27044), NULL_SLOT);
                            uint _27053 = min(_27049, 2147483584u) >> 2u;
                            float3 _27063 = asfloat(uint3(heap_ByteAddressBuffer(_27050).Load<uint>(_27053 * 4 + 0), heap_ByteAddressBuffer(_27050).Load<uint>((_27053 + 1u) * 4 + 0), heap_ByteAddressBuffer(_27050).Load<uint>((_27053 + 2u) * 4 + 0)));
                            uint _27069 = min((_27049 + 16u), 2147483584u) >> 2u;
                            float3 _27079 = asfloat(uint3(heap_ByteAddressBuffer(_27050).Load<uint>(_27069 * 4 + 0), heap_ByteAddressBuffer(_27050).Load<uint>((_27069 + 1u) * 4 + 0), heap_ByteAddressBuffer(_27050).Load<uint>((_27069 + 2u) * 4 + 0)));
                            uint _27085 = min((_27049 + 32u), 2147483584u) >> 2u;
                            float3 _27095 = asfloat(uint3(heap_ByteAddressBuffer(_27050).Load<uint>(_27085 * 4 + 0), heap_ByteAddressBuffer(_27050).Load<uint>((_27085 + 1u) * 4 + 0), heap_ByteAddressBuffer(_27050).Load<uint>((_27085 + 2u) * 4 + 0)));
                            uint _27101 = min((_27049 + 48u), 2147483584u) >> 2u;
                            float3 _27111 = asfloat(uint3(heap_ByteAddressBuffer(_27050).Load<uint>(_27101 * 4 + 0), heap_ByteAddressBuffer(_27050).Load<uint>((_27101 + 1u) * 4 + 0), heap_ByteAddressBuffer(_27050).Load<uint>((_27101 + 2u) * 4 + 0)));
                            float _27112 = _27111.x;
                            float _27113 = _27111.y;
                            float _27114 = _27111.z;
                            uint _27119 = asuint(asfloat(table_lists.Load<uint>((_139 >> 2u) * 4 + 0)));
                            uint _27120 = min(_27119, NULL_SLOT);
                            uint _27129 = asuint(asfloat(view_shifts.Load<uint>((min((min(_27119, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                            uint _27130 = 16u + _27129;
                            uint _27138 = 20u + _27129;
                            uint _27146 = 24u + _27129;
                            uint _27154 = 28u + _27129;
                            uint _27162 = 32u + _27129;
                            uint _27170 = 36u + _27129;
                            uint _27178 = 40u + _27129;
                            uint _27186 = 44u + _27129;
                            uint _27194 = 48u + _27129;
                            precise float _27202 = _26867 + _26867;
                            precise float _27203 = (-0.0f) - _27028;
                            float _27204 = mad(_27203, _26825, 1.0f);
                            float4 _27216 = heap_Texture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((min((((_105 + 224u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0))), NULL_SLOT)).GatherRed(_61, float2((_26878 || _26912) ? 0.0f : _27020, (_26883 || _26917) ? 0.0f : _27023));
                            float _27221 = mad(_27202, _26817, -1.0f);
                            precise float _27223 = _27035 * _26874;
                            float _27226 = ((_27035 == 0.0f) || _26918) ? 0.0f : _27223;
                            float _27232 = mad(_27079.x, _26889, mad(_27079.y, _27029, _27079.z));
                            float _27233 = mad(_27063.x, _26889, mad(_27063.y, _27029, _27063.z));
                            float _27235 = mad(_27095.x, _26889, mad(_27095.y, _27029, _27095.z));
                            precise float _27237 = ((((1065353216u | _24015) & 2147483647u) == 0u) ? asfloat(1065353216u & _24015) : max(1.0f, asfloat(_24015))) * asfloat((_26900 && (_26952 && (0.0f > _26736))) ? 1077936128u : 1099956224u);
                            float _27238 = mad(asfloat(heap_ByteAddressBuffer(_27120).Load<uint>((min(((_27154 < _27129) ? 28u : _27154), 2147483584u) >> 2u) * 4 + 0)), _27221, mad(_27204, asfloat(heap_ByteAddressBuffer(_27120).Load<uint>((min(((_27162 < _27129) ? 32u : _27162), 2147483584u) >> 2u) * 4 + 0)), asfloat(heap_ByteAddressBuffer(_27120).Load<uint>((min(((_27170 < _27129) ? 36u : _27170), 2147483584u) >> 2u) * 4 + 0))));
                            float _27239 = mad(asfloat(heap_ByteAddressBuffer(_27120).Load<uint>((min(((_27130 < _27129) ? 16u : _27130), 2147483584u) >> 2u) * 4 + 0)), _27221, mad(_27204, asfloat(heap_ByteAddressBuffer(_27120).Load<uint>((min(((_27138 < _27129) ? 20u : _27138), 2147483584u) >> 2u) * 4 + 0)), asfloat(heap_ByteAddressBuffer(_27120).Load<uint>((min(((_27146 < _27129) ? 24u : _27146), 2147483584u) >> 2u) * 4 + 0))));
                            float _27240 = mad(asfloat(heap_ByteAddressBuffer(_27120).Load<uint>((min(((_27178 < _27129) ? 40u : _27178), 2147483584u) >> 2u) * 4 + 0)), _27221, mad(_27204, asfloat(heap_ByteAddressBuffer(_27120).Load<uint>((min(((_27186 < _27129) ? 44u : _27186), 2147483584u) >> 2u) * 4 + 0)), asfloat(heap_ByteAddressBuffer(_27120).Load<uint>((min(((_27194 < _27129) ? 48u : _27194), 2147483584u) >> 2u) * 4 + 0))));
                            precise float _27242 = _27237 * _27226;
                            float _27246 = ((_27237 == 0.0f) || (_27226 == 0.0f)) ? 0.0f : _27242;
                            float _27247 = abs(_27216.z);
                            precise float _27248 = _27232 * _27247;
                            bool _27249 = _27232 == 0.0f;
                            bool _27250 = _27247 == 0.0f;
                            float _27253 = abs(_27216.y);
                            precise float _27254 = _27232 * _27253;
                            bool _27255 = _27253 == 0.0f;
                            float _27258 = abs(_27216.w);
                            precise float _27259 = _27232 * _27258;
                            bool _27260 = _27258 == 0.0f;
                            precise float _27263 = _27233 * _27247;
                            bool _27264 = _27233 == 0.0f;
                            float _27267 = abs(_27216.x);
                            precise float _27268 = _27232 * _27267;
                            bool _27269 = _27267 == 0.0f;
                            precise float _27272 = (-0.0f) - ((_27249 || _27250) ? 0.0f : _27248);
                            precise float _27274 = (-0.0f) - ((_27249 || _27255) ? 0.0f : _27254);
                            precise float _27276 = _27233 * _27253;
                            precise float _27279 = _27233 * _27258;
                            precise float _27282 = (-0.0f) - ((_27249 || _27260) ? 0.0f : _27259);
                            precise float _27284 = (-0.0f) - ((_27249 || _27269) ? 0.0f : _27268);
                            precise float _27286 = _27235 * _27247;
                            bool _27287 = _27235 == 0.0f;
                            precise float _27290 = (-0.0f) - ((_27264 || _27250) ? 0.0f : _27263);
                            precise float _27292 = _27235 * _27253;
                            precise float _27295 = _27113 + mad(_27238, _27030, _27272);
                            precise float _27296 = (-0.0f) - ((_27264 || _27255) ? 0.0f : _27276);
                            precise float _27298 = _27233 * _27267;
                            precise float _27301 = _27113 + mad(_27238, _27030, _27274);
                            precise float _27302 = _27235 * _27258;
                            precise float _27305 = (-0.0f) - ((_27264 || _27260) ? 0.0f : _27279);
                            precise float _27307 = _27113 + mad(_27238, _27030, _27282);
                            precise float _27308 = (-0.0f) - ((_27287 || _27250) ? 0.0f : _27286);
                            precise float _27310 = (-0.0f) - ((_27287 || _27255) ? 0.0f : _27292);
                            precise float _27312 = (-0.0f) - asfloat(heap_ByteAddressBuffer(_26831).Load<uint>((min(((_26849 < _26840) ? 276u : _26849), 2147483584u) >> 2u) * 4 + 0));
                            precise float _27313 = _27312 * _27295;
                            bool _27314 = _27312 == 0.0f;
                            bool _27315 = _27295 == 0.0f;
                            precise float _27318 = _27112 + mad(_27239, _27030, _27290);
                            precise float _27319 = _27295 * _27295;
                            precise float _27321 = _27235 * _27267;
                            precise float _27324 = (-0.0f) - ((_27264 || _27269) ? 0.0f : _27298);
                            precise float _27326 = _27112 + mad(_27239, _27030, _27296);
                            precise float _27327 = _27312 * _27301;
                            bool _27328 = _27301 == 0.0f;
                            precise float _27331 = _27301 * _27301;
                            precise float _27333 = _27113 + mad(_27238, _27030, _27284);
                            precise float _27334 = (-0.0f) - ((_27287 || _27260) ? 0.0f : _27302);
                            precise float _27336 = _27312 * _27307;
                            bool _27337 = _27307 == 0.0f;
                            precise float _27340 = _27112 + mad(_27239, _27030, _27305);
                            precise float _27341 = _27307 * _27307;
                            precise float _27343 = (-0.0f) - ((_27287 || _27269) ? 0.0f : _27321);
                            precise float _27345 = _27112 + mad(_27239, _27030, _27324);
                            precise float _27346 = _27312 * _27333;
                            bool _27347 = _27333 == 0.0f;
                            precise float _27350 = _27333 * _27333;
                            precise float _27352 = _27114 + mad(_27240, _27030, _27308);
                            precise float _27353 = (-0.0f) - asfloat(heap_ByteAddressBuffer(_26831).Load<uint>((min(((_26841 < _26840) ? 272u : _26841), 2147483584u) >> 2u) * 4 + 0));
                            precise float _27356 = _27114 + mad(_27240, _27030, _27310);
                            precise float _27359 = _27114 + mad(_27240, _27030, _27334);
                            precise float _27362 = (-0.0f) - asfloat(heap_ByteAddressBuffer(_26831).Load<uint>((min(((_26857 < _26840) ? 280u : _26857), 2147483584u) >> 2u) * 4 + 0));
                            float _27363 = mad(_27362, _27352, mad(_27353, _27318, (_27314 || _27315) ? 0.0f : _27313));
                            precise float _27365 = _27114 + mad(_27240, _27030, _27343);
                            float _27368 = mad(_27362, _27356, mad(_27353, _27326, (_27314 || _27328) ? 0.0f : _27327));
                            float _27370 = mad(_27362, _27359, mad(_27353, _27340, (_27314 || _27337) ? 0.0f : _27336));
                            float _27372 = mad(_27362, _27365, mad(_27353, _27345, (_27314 || _27347) ? 0.0f : _27346));
                            precise float _27374 = (-0.0f) - _27363;
                            precise float _27376 = (-0.0f) - _27368;
                            precise float _27378 = (-0.0f) - _27370;
                            precise float _27380 = (-0.0f) - _27372;
                            float _27393 = asfloat((_26900 && (_26952 && ((0u != _26965) && (sqrt(mad(_27374, _27363, mad(_27352, _27352, mad(_27318, _27318, _27315 ? 0.0f : _27319)))) < _27246)))) ? 1065353216u : 0u);
                            precise float _27394 = _26925 * _27393;
                            float _27398 = ((_26925 == 0.0f) || (_27393 == 0.0f)) ? 0.0f : _27394;
                            float _27409 = asfloat((_26900 && (_26952 && ((0u != _26972) && (sqrt(mad(_27376, _27368, mad(_27356, _27356, mad(_27326, _27326, _27328 ? 0.0f : _27331)))) < _27246)))) ? 1065353216u : 0u);
                            precise float _27410 = _26909 * _27409;
                            float _27414 = ((_26909 == 0.0f) || (_27409 == 0.0f)) ? 0.0f : _27410;
                            uint _27415 = asuint(_27414);
                            float _27420 = asfloat((_26900 && (_26952 && ((0u != _26977) && (sqrt(mad(_27378, _27370, mad(_27359, _27359, mad(_27340, _27340, _27337 ? 0.0f : _27341)))) < _27246)))) ? 1065353216u : 0u);
                            precise float _27422 = _26955 * _27420;
                            float _27426 = ((_26955 == 0.0f) || (_27420 == 0.0f)) ? 0.0f : _27422;
                            float _27427 = asfloat((_26900 && (_26952 && ((0u != _26970) && (sqrt(mad(_27380, _27372, mad(_27365, _27365, mad(_27345, _27345, _27347 ? 0.0f : _27350)))) < _27246)))) ? 1065353216u : 0u);
                            precise float _27429 = _26930 * _27427;
                            float _27433 = ((_26930 == 0.0f) || (_27427 == 0.0f)) ? 0.0f : _27429;
                            precise float _27434 = mad(_26955, _27420, _27398) + mad(_26930, _27427, _27414);
                            uint _32492;
                            uint _32493;
                            uint _32494;
                            uint _32495;
                            uint _32496;
                            if (9.9999997473787516355514526367188e-05f < _27434)
                            {
                                precise float _27436 = 1.0f / _27434;
                                precise float _27437 = _27436 * _27398;
                                bool _27438 = _27436 == 0.0f;
                                float _27441 = (_27438 || (_27398 == 0.0f)) ? 0.0f : _27437;
                                precise float _27442 = _27436 * _27426;
                                float _27445 = (_27438 || (_27426 == 0.0f)) ? 0.0f : _27442;
                                precise float _27447 = _27436 * _27433;
                                float _27450 = (_27438 || (_27433 == 0.0f)) ? 0.0f : _27447;
                                precise float _27451 = _26985 * _27441;
                                bool _27453 = _27441 == 0.0f;
                                precise float _27456 = _26988 * _27441;
                                precise float _27460 = _27436 * _27414;
                                float _27463 = (_27438 || (_27414 == 0.0f)) ? 0.0f : _27460;
                                _32492 = asuint(mad(float(_26970 & 255u), _27450, mad(float(_26972 & 255u), _27463, mad(_26990, _27445, ((_26985 == 0.0f) || _27453) ? 0.0f : _27451))));
                                _32493 = 0u;
                                _32494 = _27415;
                                _32495 = asuint(_27445);
                                _32496 = asuint(mad((_26980 == 0.0f) ? 0.0f : _26992, _27450, mad(_27004, _27463, mad((_26968 == 0.0f) ? 0.0f : _26999, _27445, ((_26988 == 0.0f) || _27453) ? 0.0f : _27456))));
                            }
                            else
                            {
                                _32492 = 1065353216u;
                                _32493 = 4294967295u;
                                _32494 = _27415;
                                _32495 = asuint(_27398);
                                _32496 = _23733;
                            }
                            _27472 = _32492;
                            _27473 = _32493;
                            _27474 = _32494;
                            _27475 = _32495;
                            _27476 = _32496;
                        }
                        bool _27477 = 4294967295u == _27473;
                        precise float _27480 = 1.0f / abs(_26736);
                        precise float _27483 = (-0.0f) - _16812;
                        uint _27487 = _27477 ? asuint(mad(_27483, asfloat(_27477 ? asuint(_27480) : _27473), 1.0f)) : asuint(_26990);
                        _27497 = _27472;
                        _27498 = (0u != (_27477 ? ((_27477 && (abs(asfloat(_27487)) >= asfloat(_24014))) ? uint(_27477) : 0u) : 0u)) ? 4294967295u : 0u;
                        _27499 = _27487;
                        _27500 = _27474;
                        _27501 = asuint(_27004);
                        _27502 = _27475;
                        _27503 = _27476;
                    }
                    uint _27594;
                    uint _27595;
                    uint _27596;
                    if (4294967295u == _27498)
                    {
                        precise float _27505 = 1.0f / _16812;
                        float _27506 = asfloat(_23976);
                        precise float _27507 = 0.25f * _27506;
                        bool _27508 = _27506 == 0.0f;
                        precise float _27512 = 1.0f / abs(asfloat(_23967));
                        float _27513 = asfloat(_23733);
                        precise float _27517 = 1.0f / abs(asfloat(_23990));
                        precise float _27519 = (-0.0f) - abs(_26736);
                        float _27521 = asfloat(_23996);
                        precise float _27525 = 1.0f / abs(asfloat(_23986));
                        bool _27528 = 0.02500000037252902984619140625f > abs(mad(_27519, _27505, 1.0f));
                        float _27529 = asfloat(_23960);
                        bool _27534 = 0.02500000037252902984619140625f > abs(mad(_27519, _27512, 1.0f));
                        bool _27537 = 0.02500000037252902984619140625f > abs(mad(_27519, _27517, 1.0f));
                        bool _27541 = 0.02500000037252902984619140625f > abs(mad(_27519, _27525, 1.0f));
                        uint _32489;
                        uint _32490;
                        uint _32491;
                        if (_27528 ? false : (_27534 ? false : (_27537 ? false : (!_27541))))
                        {
                            _32489 = 0u;
                            _32490 = _27499;
                            _32491 = asuint(mad(0.25f, _27529, mad(0.25f, _27521, mad(0.25f, _27513, _27508 ? 0.0f : _27507))));
                        }
                        else
                        {
                            float _27548 = asfloat(_27528 ? 1065353216u : 0u);
                            float _27549 = asfloat(_27534 ? 1065353216u : 0u);
                            precise float _27550 = _27548 + _27549;
                            float _27551 = asfloat(_27541 ? 1065353216u : 0u);
                            float _27552 = asfloat(_27537 ? 1065353216u : 0u);
                            precise float _27553 = _27551 + _27552;
                            precise float _27554 = _27550 + _27553;
                            precise float _27555 = 1.0f / _27554;
                            precise float _27557 = _27555 * _27549;
                            bool _27558 = _27555 == 0.0f;
                            float _27561 = (_27558 || (_27549 == 0.0f)) ? 0.0f : _27557;
                            precise float _27562 = _27555 * _27548;
                            float _27565 = (_27558 || (_27548 == 0.0f)) ? 0.0f : _27562;
                            precise float _27566 = _27555 * _27552;
                            float _27569 = (_27558 || (_27552 == 0.0f)) ? 0.0f : _27566;
                            precise float _27570 = _27506 * _27561;
                            bool _27571 = _27561 == 0.0f;
                            float _27574 = asfloat(_24004);
                            precise float _27575 = _27574 * _27561;
                            precise float _27582 = _27555 * _27551;
                            float _27585 = (_27558 || (_27551 == 0.0f)) ? 0.0f : _27582;
                            _32489 = asuint(mad(asfloat(_23999), _27585, mad(asfloat(_24000), _27569, mad(asfloat(_23994), _27565, ((_27574 == 0.0f) || _27571) ? 0.0f : _27575))));
                            _32490 = asuint(_27555);
                            _32491 = asuint(mad(_27529, _27585, mad(_27521, _27569, mad(_27513, _27565, (_27508 || _27571) ? 0.0f : _27570))));
                        }
                        _27594 = _32489;
                        _27595 = _32490;
                        _27596 = _32491;
                    }
                    else
                    {
                        _27594 = _27497;
                        _27595 = _27499;
                        _27596 = _27503;
                    }
                    uint _27599 = (0.000244140625f <= asfloat(_27596)) ? _27596 : 0u;
                    float _27605 = asfloat(_27599);
                    uint _27620;
                    uint _27621;
                    uint _27622;
                    if (countbits(WaveActiveBallot(!(asfloat(WaveReadLaneAt(_27599, firstbitlow(WaveActiveBallot(true).x))) == _27605)).x) != 0u)
                    {
                        _27620 = 0u;
                        _27621 = 0u;
                        _27622 = 0u;
                    }
                    else
                    {
                        _27620 = _26673;
                        _27621 = uint((0u != _26674) && (0.0f == _27605));
                        _27622 = uint((0u != _26675) && (1.0f == _27605));
                    }
                    precise float _27625 = 0.5f + asfloat(_27594);
                    uint _27634 = uint(_27625);
                    heap_RWTexture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((_24700 >> 2u) * 4 + 0))), NULL_SLOT))[uint2(_16268, _16260)] = asfloat((((15u < _27634) ? 15u : _27634) << 8u) | uint(mad(255.0f, sqrt(_27605), 0.5f))).xxxx;
                    uint _27666 = asuint(heap_Texture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((_291 >> 2u) * 4 + 0))), NULL_SLOT)).Load(int3(uint2(_16262, _16270), 0u)).y);
                    precise float _27667 = _24833 - heap_Texture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((_277 >> 2u) * 4 + 0))), NULL_SLOT)).Load(int3(uint2(_16262, _16270), 0u)).x;
                    uint _27670 = 7u & _27666;
                    precise float _27671 = 1.0f / _27667;
                    uint _27672 = 1u & (_27666 >> 6u);
                    precise float _27676 = _24809 * _27671;
                    float _27679 = (_24844 || (_27671 == 0.0f)) ? 0.0f : _27676;
                    precise float _27682 = (-0.0f) - _27679;
                    float _27683 = ((1u == (3u & _27666)) || ((2u == _27670) || (1u == _27672))) ? _27682 : _27679;
                    uint _27711;
                    uint _27712;
                    uint _27713;
                    if (_23945)
                    {
                        precise float _27685 = 1.0f / abs(_27683);
                        precise float _27686 = (-0.0f) - _16812;
                        float _27687 = mad(_27686, _27685, 1.0f);
                        uint _27688 = asuint(_27687);
                        bool _27690 = 0.0199999995529651641845703125f > abs(_27687);
                        _27711 = 0u;
                        _27712 = _27690 ? ((_27690 && ((_27690 ? ((_27690 ? ((_27690 && (0.0f > _27683)) ? 4294967295u : 0u) : _27688) + uint(_27690 && (0.0f < _27683))) : _27688) != (_27690 ? ((_27690 ? (_16250 ? 4294967295u : 0u) : 4294967295u) + uint(_27690 && (0.0f < _368))) : 4294967295u))) ? 4294967295u : 0u) : 4294967295u;
                        _27713 = _23733;
                    }
                    else
                    {
                        _27711 = _27670;
                        _27712 = _27672;
                        _27713 = _27502;
                    }
                    uint _28441;
                    uint _28442;
                    uint _28443;
                    uint _28444;
                    uint _28445;
                    uint _28446;
                    if (_23945)
                    {
                        _28441 = _27711;
                        _28442 = _27712;
                        _28443 = _27595;
                        _28444 = _27500;
                        _28445 = _27501;
                        _28446 = _27713;
                    }
                    else
                    {
                        uint _27730 = asuint(asfloat(table_lists.Load<uint>((_139 >> 2u) * 4 + 0)));
                        uint _27731 = min(_27730, NULL_SLOT);
                        uint _27740 = asuint(asfloat(view_shifts.Load<uint>((min((min(_27730, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                        uint _27741 = 68u + _27740;
                        float _27748 = asfloat(heap_ByteAddressBuffer(_27731).Load<uint>((min(((_27741 < _27740) ? 68u : _27741), 2147483584u) >> 2u) * 4 + 0));
                        uint _27749 = 72u + _27740;
                        float _27756 = asfloat(heap_ByteAddressBuffer(_27731).Load<uint>((min(((_27749 < _27740) ? 72u : _27749), 2147483584u) >> 2u) * 4 + 0));
                        uint _27757 = 76u + _27740;
                        float _27764 = asfloat(heap_ByteAddressBuffer(_27731).Load<uint>((min(((_27757 < _27740) ? 76u : _27757), 2147483584u) >> 2u) * 4 + 0));
                        uint _27765 = 80u + _27740;
                        float _27772 = asfloat(heap_ByteAddressBuffer(_27731).Load<uint>((min(((_27765 < _27740) ? 80u : _27765), 2147483584u) >> 2u) * 4 + 0));
                        uint _27777 = asuint(asfloat(table_lists.Load<uint>((_16176 >> 2u) * 4 + 0)));
                        uint _27778 = min(_27777, NULL_SLOT);
                        uint _27787 = asuint(asfloat(view_shifts.Load<uint>((min((min(_27777, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                        uint _27788 = 272u + _27787;
                        uint _27796 = 276u + _27787;
                        uint _27804 = 280u + _27787;
                        precise float _27814 = 0.5f + float(_16262);
                        precise float _27815 = 0.5f + float(_16270);
                        float4 _27816 = heap_Texture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((min((((_105 + 256u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0))), NULL_SLOT)).Load(int3(uint2(_16262, _16270), 0u));
                        precise float _27820 = 1.0f / _27748;
                        precise float _27821 = 1.0f / _27756;
                        precise float _27822 = _27816.x + _27814;
                        precise float _27823 = _27816.y + _27815;
                        precise float _27824 = _27764 * _27822;
                        bool _27825 = _27764 == 0.0f;
                        float _27828 = (_27825 || (_27822 == 0.0f)) ? 0.0f : _27824;
                        precise float _27829 = _27772 * _27823;
                        bool _27830 = _27772 == 0.0f;
                        float _27833 = (_27830 || (_27823 == 0.0f)) ? 0.0f : _27829;
                        float _27834 = mad(_27748, _27828, -0.5f);
                        float _27835 = mad(_27756, _27833, -0.5f);
                        float _27836 = mad(_27828, 2.0f, -1.0f);
                        float _27841 = frac(_27834);
                        float _27843 = (_27841 >= 1.0f) ? 0.999999940395355224609375f : _27841;
                        bool _27845 = abs(mad(_27833, 2.0f, -1.0f)) < 1.0f;
                        bool _27847 = abs(_27836) < 1.0f;
                        precise float _27848 = 1.0f + floor(_27834);
                        precise float _27849 = 1.0f + floor(_27835);
                        precise float _27850 = 1.0f - _27843;
                        precise float _27851 = _27848 * _27820;
                        bool _27852 = _27848 == 0.0f;
                        precise float _27856 = _27849 * _27821;
                        bool _27857 = _27849 == 0.0f;
                        bool _27858 = _27821 == 0.0f;
                        float4 _27872 = heap_Texture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((_24039 >> 2u) * 4 + 0))), NULL_SLOT)).GatherRed(_61, float2((_27852 || (_27820 == 0.0f)) ? 0.0f : _27851, (_27857 || _27858) ? 0.0f : _27856));
                        uint _27874 = asuint(_27872.x);
                        uint _27876 = asuint(_27872.y);
                        uint _27878 = asuint(_27872.z);
                        uint _27880 = asuint(_27872.w);
                        float _27881 = frac(_27835);
                        float _27883 = (_27881 >= 1.0f) ? 0.999999940395355224609375f : _27881;
                        precise float _27884 = 1.0f - _27883;
                        precise float _27885 = _27883 * _27843;
                        bool _27886 = _27883 == 0.0f;
                        bool _27887 = _27843 == 0.0f;
                        float _27889 = (_27886 || _27887) ? 0.0f : _27885;
                        precise float _27890 = _27884 * _27843;
                        bool _27891 = _27884 == 0.0f;
                        float _27893 = (_27891 || _27887) ? 0.0f : _27890;
                        precise float _27895 = _27884 * _27850;
                        bool _27896 = _27850 == 0.0f;
                        float _27898 = (_27891 || _27896) ? 0.0f : _27895;
                        precise float _27899 = _27850 * _27883;
                        float _27901 = (_27896 || _27886) ? 0.0f : _27899;
                        float _27903 = float(_27880 & 255u);
                        float _27905 = float(_27878 & 255u);
                        float _27907 = float(_27874 & 255u);
                        float _27909 = float(_27876 & 255u);
                        uint _27911 = (_27878 >> 8u) & 15u;
                        precise float _27912 = 0.0039215688593685626983642578125f * _27903;
                        float _27914 = (_27903 == 0.0f) ? 0.0f : _27912;
                        uint _27916 = (_27874 >> 8u) & 15u;
                        uint _27918 = (_27876 >> 8u) & 15u;
                        precise float _27919 = 0.0039215688593685626983642578125f * _27905;
                        float _27921 = (_27905 == 0.0f) ? 0.0f : _27919;
                        uint _27923 = (_27880 >> 8u) & 15u;
                        precise float _27924 = 0.0039215688593685626983642578125f * _27907;
                        float _27926 = (_27907 == 0.0f) ? 0.0f : _27924;
                        precise float _27927 = 0.0039215688593685626983642578125f * _27909;
                        float _27929 = (_27909 == 0.0f) ? 0.0f : _27927;
                        float _27931 = float(_27911 & 255u);
                        precise float _27932 = _27921 * _27921;
                        float _27934 = (_27921 == 0.0f) ? 0.0f : _27932;
                        precise float _27937 = _27926 * _27926;
                        float _27939 = (_27926 == 0.0f) ? 0.0f : _27937;
                        precise float _27945 = _27914 * _27914;
                        precise float _27948 = _27929 * _27929;
                        float _27950 = (_27929 == 0.0f) ? 0.0f : _27948;
                        uint _28417;
                        uint _28418;
                        uint _28419;
                        uint _28420;
                        if (_27845 ? (!_27847) : true)
                        {
                            _28417 = 1065353216u;
                            _28418 = 4294967295u;
                            _28419 = asuint(_27893);
                            _28420 = _23733;
                        }
                        else
                        {
                            precise float _27966 = _27764 * _27848;
                            precise float _27969 = _27772 * _27849;
                            precise float _27972 = _24801 + _24801;
                            precise float _27974 = _27815 + _27815;
                            precise float _27975 = 1.0f - mad(_27772, _27823, _27833);
                            float _27976 = abs(_27683);
                            precise float _27977 = _27976 * _27972;
                            float _27981 = ((_27976 == 0.0f) || (_27972 == 0.0f)) ? 0.0f : _27977;
                            uint _27990 = asuint(asfloat(table_lists.Load<uint>((_169 >> 2u) * 4 + 0)));
                            bool _27992 = (_27990 >> 31u) != 0u;
                            uint _27995 = _27992 ? (_27990 << 4u) : 0u;
                            uint _27996 = min((_27992 ? HEAP_VIEW_SLOT : _27990), NULL_SLOT);
                            uint _27999 = min(_27995, 2147483584u) >> 2u;
                            float3 _28009 = asfloat(uint3(heap_ByteAddressBuffer(_27996).Load<uint>(_27999 * 4 + 0), heap_ByteAddressBuffer(_27996).Load<uint>((_27999 + 1u) * 4 + 0), heap_ByteAddressBuffer(_27996).Load<uint>((_27999 + 2u) * 4 + 0)));
                            uint _28015 = min((_27995 + 16u), 2147483584u) >> 2u;
                            float3 _28025 = asfloat(uint3(heap_ByteAddressBuffer(_27996).Load<uint>(_28015 * 4 + 0), heap_ByteAddressBuffer(_27996).Load<uint>((_28015 + 1u) * 4 + 0), heap_ByteAddressBuffer(_27996).Load<uint>((_28015 + 2u) * 4 + 0)));
                            uint _28031 = min((_27995 + 32u), 2147483584u) >> 2u;
                            float3 _28041 = asfloat(uint3(heap_ByteAddressBuffer(_27996).Load<uint>(_28031 * 4 + 0), heap_ByteAddressBuffer(_27996).Load<uint>((_28031 + 1u) * 4 + 0), heap_ByteAddressBuffer(_27996).Load<uint>((_28031 + 2u) * 4 + 0)));
                            uint _28047 = min((_27995 + 48u), 2147483584u) >> 2u;
                            float3 _28057 = asfloat(uint3(heap_ByteAddressBuffer(_27996).Load<uint>(_28047 * 4 + 0), heap_ByteAddressBuffer(_27996).Load<uint>((_28047 + 1u) * 4 + 0), heap_ByteAddressBuffer(_27996).Load<uint>((_28047 + 2u) * 4 + 0)));
                            float _28058 = _28057.x;
                            float _28059 = _28057.y;
                            float _28060 = _28057.z;
                            uint _28065 = asuint(asfloat(table_lists.Load<uint>((_139 >> 2u) * 4 + 0)));
                            uint _28066 = min(_28065, NULL_SLOT);
                            uint _28075 = asuint(asfloat(view_shifts.Load<uint>((min((min(_28065, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                            uint _28076 = 16u + _28075;
                            uint _28084 = 20u + _28075;
                            uint _28092 = 24u + _28075;
                            uint _28100 = 28u + _28075;
                            uint _28108 = 32u + _28075;
                            uint _28116 = 36u + _28075;
                            uint _28124 = 40u + _28075;
                            uint _28132 = 44u + _28075;
                            uint _28140 = 48u + _28075;
                            precise float _28148 = _27814 + _27814;
                            precise float _28149 = (-0.0f) - _27974;
                            float _28150 = mad(_28149, _27772, 1.0f);
                            float4 _28162 = heap_Texture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((min((((_105 + 224u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0))), NULL_SLOT)).GatherRed(_61, float2((_27825 || _27852) ? 0.0f : _27966, (_27830 || _27857) ? 0.0f : _27969));
                            float _28167 = mad(_28148, _27764, -1.0f);
                            precise float _28169 = _27981 * _27821;
                            float _28172 = ((_27981 == 0.0f) || _27858) ? 0.0f : _28169;
                            float _28178 = mad(_28025.x, _27836, mad(_28025.y, _27975, _28025.z));
                            float _28179 = mad(_28009.x, _27836, mad(_28009.y, _27975, _28009.z));
                            float _28181 = mad(_28041.x, _27836, mad(_28041.y, _27975, _28041.z));
                            precise float _28183 = ((((1065353216u | _24015) & 2147483647u) == 0u) ? asfloat(1065353216u & _24015) : max(1.0f, asfloat(_24015))) * asfloat((_27845 && (_27847 && (0.0f > _27683))) ? 1077936128u : 1099956224u);
                            float _28184 = mad(asfloat(heap_ByteAddressBuffer(_28066).Load<uint>((min(((_28100 < _28075) ? 28u : _28100), 2147483584u) >> 2u) * 4 + 0)), _28167, mad(_28150, asfloat(heap_ByteAddressBuffer(_28066).Load<uint>((min(((_28108 < _28075) ? 32u : _28108), 2147483584u) >> 2u) * 4 + 0)), asfloat(heap_ByteAddressBuffer(_28066).Load<uint>((min(((_28116 < _28075) ? 36u : _28116), 2147483584u) >> 2u) * 4 + 0))));
                            float _28185 = mad(asfloat(heap_ByteAddressBuffer(_28066).Load<uint>((min(((_28076 < _28075) ? 16u : _28076), 2147483584u) >> 2u) * 4 + 0)), _28167, mad(_28150, asfloat(heap_ByteAddressBuffer(_28066).Load<uint>((min(((_28084 < _28075) ? 20u : _28084), 2147483584u) >> 2u) * 4 + 0)), asfloat(heap_ByteAddressBuffer(_28066).Load<uint>((min(((_28092 < _28075) ? 24u : _28092), 2147483584u) >> 2u) * 4 + 0))));
                            float _28186 = mad(asfloat(heap_ByteAddressBuffer(_28066).Load<uint>((min(((_28124 < _28075) ? 40u : _28124), 2147483584u) >> 2u) * 4 + 0)), _28167, mad(_28150, asfloat(heap_ByteAddressBuffer(_28066).Load<uint>((min(((_28132 < _28075) ? 44u : _28132), 2147483584u) >> 2u) * 4 + 0)), asfloat(heap_ByteAddressBuffer(_28066).Load<uint>((min(((_28140 < _28075) ? 48u : _28140), 2147483584u) >> 2u) * 4 + 0))));
                            precise float _28188 = _28183 * _28172;
                            float _28192 = ((_28183 == 0.0f) || (_28172 == 0.0f)) ? 0.0f : _28188;
                            float _28193 = abs(_28162.z);
                            precise float _28194 = _28178 * _28193;
                            bool _28195 = _28178 == 0.0f;
                            bool _28196 = _28193 == 0.0f;
                            float _28199 = abs(_28162.y);
                            precise float _28200 = _28178 * _28199;
                            bool _28201 = _28199 == 0.0f;
                            float _28204 = abs(_28162.w);
                            precise float _28205 = _28178 * _28204;
                            bool _28206 = _28204 == 0.0f;
                            precise float _28209 = _28179 * _28193;
                            bool _28210 = _28179 == 0.0f;
                            float _28213 = abs(_28162.x);
                            precise float _28214 = _28178 * _28213;
                            bool _28215 = _28213 == 0.0f;
                            precise float _28218 = (-0.0f) - ((_28195 || _28196) ? 0.0f : _28194);
                            precise float _28220 = (-0.0f) - ((_28195 || _28201) ? 0.0f : _28200);
                            precise float _28222 = _28179 * _28199;
                            precise float _28225 = _28179 * _28204;
                            precise float _28228 = (-0.0f) - ((_28195 || _28206) ? 0.0f : _28205);
                            precise float _28230 = (-0.0f) - ((_28195 || _28215) ? 0.0f : _28214);
                            precise float _28232 = _28181 * _28193;
                            bool _28233 = _28181 == 0.0f;
                            precise float _28236 = (-0.0f) - ((_28210 || _28196) ? 0.0f : _28209);
                            precise float _28238 = _28181 * _28199;
                            precise float _28241 = _28059 + mad(_28184, _27976, _28218);
                            precise float _28242 = (-0.0f) - ((_28210 || _28201) ? 0.0f : _28222);
                            precise float _28244 = _28179 * _28213;
                            precise float _28247 = _28059 + mad(_28184, _27976, _28220);
                            precise float _28248 = _28181 * _28204;
                            precise float _28251 = (-0.0f) - ((_28210 || _28206) ? 0.0f : _28225);
                            precise float _28253 = _28059 + mad(_28184, _27976, _28228);
                            precise float _28254 = (-0.0f) - ((_28233 || _28196) ? 0.0f : _28232);
                            precise float _28256 = (-0.0f) - ((_28233 || _28201) ? 0.0f : _28238);
                            precise float _28258 = (-0.0f) - asfloat(heap_ByteAddressBuffer(_27778).Load<uint>((min(((_27796 < _27787) ? 276u : _27796), 2147483584u) >> 2u) * 4 + 0));
                            precise float _28259 = _28258 * _28241;
                            bool _28260 = _28258 == 0.0f;
                            bool _28261 = _28241 == 0.0f;
                            precise float _28264 = _28058 + mad(_28185, _27976, _28236);
                            precise float _28265 = _28241 * _28241;
                            precise float _28267 = _28181 * _28213;
                            precise float _28270 = (-0.0f) - ((_28210 || _28215) ? 0.0f : _28244);
                            precise float _28272 = _28058 + mad(_28185, _27976, _28242);
                            precise float _28273 = _28258 * _28247;
                            bool _28274 = _28247 == 0.0f;
                            precise float _28277 = _28247 * _28247;
                            precise float _28279 = _28059 + mad(_28184, _27976, _28230);
                            precise float _28280 = (-0.0f) - ((_28233 || _28206) ? 0.0f : _28248);
                            precise float _28282 = _28258 * _28253;
                            bool _28283 = _28253 == 0.0f;
                            precise float _28286 = _28058 + mad(_28185, _27976, _28251);
                            precise float _28287 = _28253 * _28253;
                            precise float _28289 = (-0.0f) - ((_28233 || _28215) ? 0.0f : _28267);
                            precise float _28291 = _28058 + mad(_28185, _27976, _28270);
                            precise float _28292 = _28258 * _28279;
                            bool _28293 = _28279 == 0.0f;
                            precise float _28296 = _28279 * _28279;
                            precise float _28298 = _28060 + mad(_28186, _27976, _28254);
                            precise float _28299 = (-0.0f) - asfloat(heap_ByteAddressBuffer(_27778).Load<uint>((min(((_27788 < _27787) ? 272u : _27788), 2147483584u) >> 2u) * 4 + 0));
                            precise float _28302 = _28060 + mad(_28186, _27976, _28256);
                            precise float _28305 = _28060 + mad(_28186, _27976, _28280);
                            precise float _28308 = (-0.0f) - asfloat(heap_ByteAddressBuffer(_27778).Load<uint>((min(((_27804 < _27787) ? 280u : _27804), 2147483584u) >> 2u) * 4 + 0));
                            float _28309 = mad(_28308, _28298, mad(_28299, _28264, (_28260 || _28261) ? 0.0f : _28259));
                            precise float _28311 = _28060 + mad(_28186, _27976, _28289);
                            float _28314 = mad(_28308, _28302, mad(_28299, _28272, (_28260 || _28274) ? 0.0f : _28273));
                            float _28316 = mad(_28308, _28305, mad(_28299, _28286, (_28260 || _28283) ? 0.0f : _28282));
                            float _28318 = mad(_28308, _28311, mad(_28299, _28291, (_28260 || _28293) ? 0.0f : _28292));
                            precise float _28320 = (-0.0f) - _28309;
                            precise float _28322 = (-0.0f) - _28314;
                            precise float _28324 = (-0.0f) - _28316;
                            precise float _28326 = (-0.0f) - _28318;
                            float _28339 = asfloat((_27845 && (_27847 && ((0u != _27911) && (sqrt(mad(_28320, _28309, mad(_28298, _28298, mad(_28264, _28264, _28261 ? 0.0f : _28265)))) < _28192)))) ? 1065353216u : 0u);
                            precise float _28340 = _27893 * _28339;
                            float _28344 = ((_27893 == 0.0f) || (_28339 == 0.0f)) ? 0.0f : _28340;
                            float _28355 = asfloat((_27845 && (_27847 && ((0u != _27918) && (sqrt(mad(_28322, _28314, mad(_28302, _28302, mad(_28272, _28272, _28274 ? 0.0f : _28277)))) < _28192)))) ? 1065353216u : 0u);
                            precise float _28356 = _27889 * _28355;
                            float _28360 = ((_27889 == 0.0f) || (_28355 == 0.0f)) ? 0.0f : _28356;
                            float _28365 = asfloat((_27845 && (_27847 && ((0u != _27923) && (sqrt(mad(_28324, _28316, mad(_28305, _28305, mad(_28286, _28286, _28283 ? 0.0f : _28287)))) < _28192)))) ? 1065353216u : 0u);
                            precise float _28367 = _27898 * _28365;
                            float _28371 = ((_27898 == 0.0f) || (_28365 == 0.0f)) ? 0.0f : _28367;
                            float _28372 = asfloat((_27845 && (_27847 && ((0u != _27916) && (sqrt(mad(_28326, _28318, mad(_28311, _28311, mad(_28291, _28291, _28293 ? 0.0f : _28296)))) < _28192)))) ? 1065353216u : 0u);
                            precise float _28374 = _27901 * _28372;
                            float _28378 = ((_27901 == 0.0f) || (_28372 == 0.0f)) ? 0.0f : _28374;
                            precise float _28379 = mad(_27898, _28365, _28344) + mad(_27901, _28372, _28360);
                            uint _32485;
                            uint _32486;
                            uint _32487;
                            uint _32488;
                            if (9.9999997473787516355514526367188e-05f < _28379)
                            {
                                precise float _28381 = 1.0f / _28379;
                                precise float _28382 = _28381 * _28344;
                                bool _28383 = _28381 == 0.0f;
                                float _28386 = (_28383 || (_28344 == 0.0f)) ? 0.0f : _28382;
                                precise float _28387 = _28381 * _28371;
                                float _28390 = (_28383 || (_28371 == 0.0f)) ? 0.0f : _28387;
                                precise float _28392 = _28381 * _28360;
                                float _28395 = (_28383 || (_28360 == 0.0f)) ? 0.0f : _28392;
                                precise float _28396 = _28381 * _28378;
                                float _28399 = (_28383 || (_28378 == 0.0f)) ? 0.0f : _28396;
                                precise float _28400 = _27931 * _28386;
                                bool _28402 = _28386 == 0.0f;
                                precise float _28405 = _27934 * _28386;
                                _32485 = asuint(mad(float(_27916 & 255u), _28399, mad(float(_27918 & 255u), _28395, mad(float(_27923 & 255u), _28390, ((_27931 == 0.0f) || _28402) ? 0.0f : _28400))));
                                _32486 = 0u;
                                _32487 = asuint(_28390);
                                _32488 = asuint(mad(_27939, _28399, mad(_27950, _28395, mad((_27914 == 0.0f) ? 0.0f : _27945, _28390, ((_27934 == 0.0f) || _28402) ? 0.0f : _28405))));
                            }
                            else
                            {
                                _32485 = 1065353216u;
                                _32486 = 4294967295u;
                                _32487 = asuint(_28344);
                                _32488 = _23733;
                            }
                            _28417 = _32485;
                            _28418 = _32486;
                            _28419 = _32487;
                            _28420 = _32488;
                        }
                        bool _28421 = 4294967295u == _28418;
                        precise float _28424 = 1.0f / abs(_27683);
                        precise float _28427 = (-0.0f) - _16812;
                        _28441 = _28417;
                        _28442 = (0u != (_28421 ? ((_28421 && (abs(asfloat(_28421 ? asuint(mad(_28427, asfloat(_28421 ? asuint(_28424) : _28418), 1.0f)) : _28418)) >= asfloat(_24014))) ? uint(_28421) : 0u) : 0u)) ? 4294967295u : 0u;
                        _28443 = asuint(_27939);
                        _28444 = asuint(_27950);
                        _28445 = _28419;
                        _28446 = _28420;
                    }
                    uint _28537;
                    uint _28538;
                    uint _28539;
                    if (4294967295u == _28442)
                    {
                        precise float _28450 = 1.0f / abs(asfloat(_23967));
                        float _28451 = asfloat(_23976);
                        precise float _28452 = 0.25f * _28451;
                        bool _28453 = _28451 == 0.0f;
                        precise float _28455 = 1.0f / _16812;
                        float _28456 = asfloat(_23733);
                        precise float _28460 = 1.0f / abs(asfloat(_23990));
                        precise float _28462 = (-0.0f) - abs(_27683);
                        float _28464 = asfloat(_23996);
                        precise float _28468 = 1.0f / abs(asfloat(_23986));
                        bool _28471 = 0.02500000037252902984619140625f > abs(mad(_28462, _28450, 1.0f));
                        float _28472 = asfloat(_23960);
                        bool _28477 = 0.02500000037252902984619140625f > abs(mad(_28462, _28455, 1.0f));
                        bool _28480 = 0.02500000037252902984619140625f > abs(mad(_28462, _28460, 1.0f));
                        bool _28484 = 0.02500000037252902984619140625f > abs(mad(_28462, _28468, 1.0f));
                        uint _32482;
                        uint _32483;
                        uint _32484;
                        if (_28471 ? false : (_28477 ? false : (_28480 ? false : (!_28484))))
                        {
                            _32482 = 0u;
                            _32483 = _28443;
                            _32484 = asuint(mad(0.25f, _28472, mad(0.25f, _28464, mad(0.25f, _28456, _28453 ? 0.0f : _28452))));
                        }
                        else
                        {
                            float _28491 = asfloat(_28477 ? 1065353216u : 0u);
                            float _28492 = asfloat(_28471 ? 1065353216u : 0u);
                            precise float _28493 = _28491 + _28492;
                            float _28494 = asfloat(_28484 ? 1065353216u : 0u);
                            float _28495 = asfloat(_28480 ? 1065353216u : 0u);
                            precise float _28496 = _28494 + _28495;
                            precise float _28498 = _28493 + _28496;
                            precise float _28499 = 1.0f / _28498;
                            precise float _28500 = _28499 * _28492;
                            bool _28501 = _28499 == 0.0f;
                            float _28504 = (_28501 || (_28492 == 0.0f)) ? 0.0f : _28500;
                            precise float _28505 = _28499 * _28491;
                            float _28508 = (_28501 || (_28491 == 0.0f)) ? 0.0f : _28505;
                            precise float _28509 = _28499 * _28495;
                            float _28512 = (_28501 || (_28495 == 0.0f)) ? 0.0f : _28509;
                            precise float _28513 = _28451 * _28504;
                            bool _28514 = _28504 == 0.0f;
                            float _28517 = asfloat(_24004);
                            precise float _28518 = _28517 * _28504;
                            precise float _28525 = _28499 * _28494;
                            float _28528 = (_28501 || (_28494 == 0.0f)) ? 0.0f : _28525;
                            _32482 = asuint(mad(asfloat(_23999), _28528, mad(asfloat(_24000), _28512, mad(asfloat(_23994), _28508, ((_28517 == 0.0f) || _28514) ? 0.0f : _28518))));
                            _32483 = asuint(_28496);
                            _32484 = asuint(mad(_28472, _28528, mad(_28464, _28512, mad(_28456, _28508, (_28453 || _28514) ? 0.0f : _28513))));
                        }
                        _28537 = _32482;
                        _28538 = _32483;
                        _28539 = _32484;
                    }
                    else
                    {
                        _28537 = _28441;
                        _28538 = _28443;
                        _28539 = _28446;
                    }
                    uint _28542 = (0.000244140625f <= asfloat(_28539)) ? _28539 : 0u;
                    float _28548 = asfloat(_28542);
                    uint _28563;
                    uint _28564;
                    uint _28565;
                    if (countbits(WaveActiveBallot(!(asfloat(WaveReadLaneAt(_28542, firstbitlow(WaveActiveBallot(true).x))) == _28548)).x) != 0u)
                    {
                        _28563 = 0u;
                        _28564 = 0u;
                        _28565 = 0u;
                    }
                    else
                    {
                        _28563 = _27620;
                        _28564 = uint((0u != _27621) && (0.0f == _28548));
                        _28565 = uint((0u != _27622) && (1.0f == _28548));
                    }
                    precise float _28568 = 0.5f + asfloat(_28537);
                    uint _28577 = uint(_28568);
                    heap_RWTexture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((_24700 >> 2u) * 4 + 0))), NULL_SLOT))[uint2(_16262, _16270)] = asfloat((((15u < _28577) ? 15u : _28577) << 8u) | uint(mad(255.0f, sqrt(_28548), 0.5f))).xxxx;
                    uint _28609 = asuint(heap_Texture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((_291 >> 2u) * 4 + 0))), NULL_SLOT)).Load(int3(uint2(_16263, _16269), 0u)).y);
                    precise float _28610 = _24833 - heap_Texture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((_277 >> 2u) * 4 + 0))), NULL_SLOT)).Load(int3(uint2(_16263, _16269), 0u)).x;
                    uint _28613 = 7u & _28609;
                    precise float _28614 = 1.0f / _28610;
                    uint _28615 = 1u & (_28609 >> 6u);
                    precise float _28619 = _24809 * _28614;
                    float _28622 = (_24844 || (_28614 == 0.0f)) ? 0.0f : _28619;
                    precise float _28625 = (-0.0f) - _28622;
                    float _28626 = ((1u == (3u & _28609)) || ((2u == _28613) || (1u == _28615))) ? _28625 : _28622;
                    uint _28654;
                    uint _28655;
                    uint _28656;
                    if (_23945)
                    {
                        precise float _28628 = 1.0f / abs(_28626);
                        precise float _28629 = (-0.0f) - _16812;
                        float _28630 = mad(_28629, _28628, 1.0f);
                        uint _28631 = asuint(_28630);
                        bool _28633 = 0.0199999995529651641845703125f > abs(_28630);
                        _28654 = 0u;
                        _28655 = _28633 ? ((_28633 && ((_28633 ? ((_28633 ? ((_28633 && (0.0f > _28626)) ? 4294967295u : 0u) : _28631) + uint(_28633 && (0.0f < _28626))) : _28631) != (_28633 ? ((_28633 ? (_16250 ? 4294967295u : 0u) : 4294967295u) + uint(_28633 && (0.0f < _368))) : 4294967295u))) ? 4294967295u : 0u) : 4294967295u;
                        _28656 = _23733;
                    }
                    else
                    {
                        _28654 = _28613;
                        _28655 = _28615;
                        _28656 = _28445;
                    }
                    uint _29385;
                    uint _29386;
                    uint _29387;
                    uint _29388;
                    uint _29389;
                    if (_23945)
                    {
                        _29385 = _28654;
                        _29386 = _28655;
                        _29387 = _28538;
                        _29388 = _28444;
                        _29389 = _28656;
                    }
                    else
                    {
                        uint _28673 = asuint(asfloat(table_lists.Load<uint>((_139 >> 2u) * 4 + 0)));
                        uint _28674 = min(_28673, NULL_SLOT);
                        uint _28683 = asuint(asfloat(view_shifts.Load<uint>((min((min(_28673, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                        uint _28684 = 68u + _28683;
                        float _28691 = asfloat(heap_ByteAddressBuffer(_28674).Load<uint>((min(((_28684 < _28683) ? 68u : _28684), 2147483584u) >> 2u) * 4 + 0));
                        uint _28692 = 72u + _28683;
                        float _28699 = asfloat(heap_ByteAddressBuffer(_28674).Load<uint>((min(((_28692 < _28683) ? 72u : _28692), 2147483584u) >> 2u) * 4 + 0));
                        uint _28700 = 76u + _28683;
                        float _28707 = asfloat(heap_ByteAddressBuffer(_28674).Load<uint>((min(((_28700 < _28683) ? 76u : _28700), 2147483584u) >> 2u) * 4 + 0));
                        uint _28708 = 80u + _28683;
                        float _28715 = asfloat(heap_ByteAddressBuffer(_28674).Load<uint>((min(((_28708 < _28683) ? 80u : _28708), 2147483584u) >> 2u) * 4 + 0));
                        uint _28720 = asuint(asfloat(table_lists.Load<uint>((_16176 >> 2u) * 4 + 0)));
                        uint _28721 = min(_28720, NULL_SLOT);
                        uint _28730 = asuint(asfloat(view_shifts.Load<uint>((min((min(_28720, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                        uint _28731 = 272u + _28730;
                        uint _28739 = 276u + _28730;
                        uint _28747 = 280u + _28730;
                        precise float _28757 = 0.5f + float(_16263);
                        precise float _28758 = 0.5f + float(_16269);
                        float4 _28759 = heap_Texture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((min((((_105 + 256u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0))), NULL_SLOT)).Load(int3(uint2(_16263, _16269), 0u));
                        precise float _28763 = 1.0f / _28691;
                        precise float _28764 = 1.0f / _28699;
                        precise float _28765 = _28759.x + _28757;
                        precise float _28766 = _28759.y + _28758;
                        precise float _28767 = _28707 * _28765;
                        bool _28768 = _28707 == 0.0f;
                        float _28771 = (_28768 || (_28765 == 0.0f)) ? 0.0f : _28767;
                        precise float _28772 = _28715 * _28766;
                        bool _28773 = _28715 == 0.0f;
                        float _28776 = (_28773 || (_28766 == 0.0f)) ? 0.0f : _28772;
                        float _28777 = mad(_28691, _28771, -0.5f);
                        float _28778 = mad(_28699, _28776, -0.5f);
                        float _28779 = mad(_28771, 2.0f, -1.0f);
                        float _28784 = frac(_28777);
                        float _28786 = (_28784 >= 1.0f) ? 0.999999940395355224609375f : _28784;
                        bool _28788 = abs(mad(_28776, 2.0f, -1.0f)) < 1.0f;
                        bool _28790 = abs(_28779) < 1.0f;
                        precise float _28791 = 1.0f + floor(_28777);
                        precise float _28792 = 1.0f + floor(_28778);
                        precise float _28793 = 1.0f - _28786;
                        precise float _28794 = _28791 * _28763;
                        bool _28795 = _28791 == 0.0f;
                        precise float _28799 = _28792 * _28764;
                        bool _28800 = _28792 == 0.0f;
                        bool _28801 = _28764 == 0.0f;
                        float4 _28815 = heap_Texture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((_24039 >> 2u) * 4 + 0))), NULL_SLOT)).GatherRed(_61, float2((_28795 || (_28763 == 0.0f)) ? 0.0f : _28794, (_28800 || _28801) ? 0.0f : _28799));
                        uint _28817 = asuint(_28815.x);
                        uint _28819 = asuint(_28815.y);
                        uint _28821 = asuint(_28815.z);
                        uint _28823 = asuint(_28815.w);
                        float _28824 = frac(_28778);
                        float _28826 = (_28824 >= 1.0f) ? 0.999999940395355224609375f : _28824;
                        precise float _28827 = 1.0f - _28826;
                        precise float _28828 = _28826 * _28786;
                        bool _28829 = _28826 == 0.0f;
                        bool _28830 = _28786 == 0.0f;
                        float _28832 = (_28829 || _28830) ? 0.0f : _28828;
                        precise float _28834 = _28827 * _28793;
                        bool _28835 = _28827 == 0.0f;
                        bool _28836 = _28793 == 0.0f;
                        float _28838 = (_28835 || _28836) ? 0.0f : _28834;
                        precise float _28839 = _28827 * _28786;
                        float _28841 = (_28835 || _28830) ? 0.0f : _28839;
                        precise float _28843 = _28793 * _28826;
                        float _28845 = (_28836 || _28829) ? 0.0f : _28843;
                        float _28847 = float(_28823 & 255u);
                        float _28849 = float(_28821 & 255u);
                        float _28851 = float(_28817 & 255u);
                        float _28853 = float(_28819 & 255u);
                        uint _28855 = (_28821 >> 8u) & 15u;
                        precise float _28856 = 0.0039215688593685626983642578125f * _28847;
                        float _28858 = (_28847 == 0.0f) ? 0.0f : _28856;
                        uint _28860 = (_28817 >> 8u) & 15u;
                        uint _28862 = (_28819 >> 8u) & 15u;
                        precise float _28863 = 0.0039215688593685626983642578125f * _28849;
                        float _28865 = (_28849 == 0.0f) ? 0.0f : _28863;
                        uint _28867 = (_28823 >> 8u) & 15u;
                        precise float _28868 = 0.0039215688593685626983642578125f * _28851;
                        float _28870 = (_28851 == 0.0f) ? 0.0f : _28868;
                        precise float _28871 = 0.0039215688593685626983642578125f * _28853;
                        float _28873 = (_28853 == 0.0f) ? 0.0f : _28871;
                        float _28875 = float(_28855 & 255u);
                        precise float _28876 = _28865 * _28865;
                        float _28878 = (_28865 == 0.0f) ? 0.0f : _28876;
                        float _28880 = float(_28867 & 255u);
                        precise float _28882 = _28870 * _28870;
                        precise float _28889 = _28858 * _28858;
                        precise float _28892 = _28873 * _28873;
                        uint _29360;
                        uint _29361;
                        uint _29362;
                        uint _29363;
                        uint _29364;
                        if (_28788 ? (!_28790) : true)
                        {
                            _29360 = 1065353216u;
                            _29361 = 4294967295u;
                            _29362 = asuint(_28832);
                            _29363 = asuint(_28841);
                            _29364 = _23733;
                        }
                        else
                        {
                            precise float _28909 = _28707 * _28791;
                            precise float _28912 = _28715 * _28792;
                            precise float _28915 = _24801 + _24801;
                            precise float _28917 = _28758 + _28758;
                            precise float _28918 = 1.0f - mad(_28715, _28766, _28776);
                            float _28919 = abs(_28626);
                            precise float _28920 = _28919 * _28915;
                            float _28924 = ((_28919 == 0.0f) || (_28915 == 0.0f)) ? 0.0f : _28920;
                            uint _28933 = asuint(asfloat(table_lists.Load<uint>((_169 >> 2u) * 4 + 0)));
                            bool _28935 = (_28933 >> 31u) != 0u;
                            uint _28938 = _28935 ? (_28933 << 4u) : 0u;
                            uint _28939 = min((_28935 ? HEAP_VIEW_SLOT : _28933), NULL_SLOT);
                            uint _28942 = min(_28938, 2147483584u) >> 2u;
                            float3 _28952 = asfloat(uint3(heap_ByteAddressBuffer(_28939).Load<uint>(_28942 * 4 + 0), heap_ByteAddressBuffer(_28939).Load<uint>((_28942 + 1u) * 4 + 0), heap_ByteAddressBuffer(_28939).Load<uint>((_28942 + 2u) * 4 + 0)));
                            uint _28958 = min((_28938 + 16u), 2147483584u) >> 2u;
                            float3 _28968 = asfloat(uint3(heap_ByteAddressBuffer(_28939).Load<uint>(_28958 * 4 + 0), heap_ByteAddressBuffer(_28939).Load<uint>((_28958 + 1u) * 4 + 0), heap_ByteAddressBuffer(_28939).Load<uint>((_28958 + 2u) * 4 + 0)));
                            uint _28974 = min((_28938 + 32u), 2147483584u) >> 2u;
                            float3 _28984 = asfloat(uint3(heap_ByteAddressBuffer(_28939).Load<uint>(_28974 * 4 + 0), heap_ByteAddressBuffer(_28939).Load<uint>((_28974 + 1u) * 4 + 0), heap_ByteAddressBuffer(_28939).Load<uint>((_28974 + 2u) * 4 + 0)));
                            uint _28990 = min((_28938 + 48u), 2147483584u) >> 2u;
                            float3 _29000 = asfloat(uint3(heap_ByteAddressBuffer(_28939).Load<uint>(_28990 * 4 + 0), heap_ByteAddressBuffer(_28939).Load<uint>((_28990 + 1u) * 4 + 0), heap_ByteAddressBuffer(_28939).Load<uint>((_28990 + 2u) * 4 + 0)));
                            float _29001 = _29000.x;
                            float _29002 = _29000.y;
                            float _29003 = _29000.z;
                            uint _29008 = asuint(asfloat(table_lists.Load<uint>((_139 >> 2u) * 4 + 0)));
                            uint _29009 = min(_29008, NULL_SLOT);
                            uint _29018 = asuint(asfloat(view_shifts.Load<uint>((min((min(_29008, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                            uint _29019 = 16u + _29018;
                            uint _29027 = 20u + _29018;
                            uint _29035 = 24u + _29018;
                            uint _29043 = 28u + _29018;
                            uint _29051 = 32u + _29018;
                            uint _29059 = 36u + _29018;
                            uint _29067 = 40u + _29018;
                            uint _29075 = 44u + _29018;
                            uint _29083 = 48u + _29018;
                            precise float _29091 = _28757 + _28757;
                            precise float _29092 = (-0.0f) - _28917;
                            float _29093 = mad(_29092, _28715, 1.0f);
                            float4 _29105 = heap_Texture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((min((((_105 + 224u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0))), NULL_SLOT)).GatherRed(_61, float2((_28768 || _28795) ? 0.0f : _28909, (_28773 || _28800) ? 0.0f : _28912));
                            float _29110 = mad(_29091, _28707, -1.0f);
                            precise float _29112 = _28924 * _28764;
                            float _29115 = ((_28924 == 0.0f) || _28801) ? 0.0f : _29112;
                            float _29121 = mad(_28968.x, _28779, mad(_28968.y, _28918, _28968.z));
                            float _29122 = mad(_28952.x, _28779, mad(_28952.y, _28918, _28952.z));
                            float _29124 = mad(_28984.x, _28779, mad(_28984.y, _28918, _28984.z));
                            precise float _29126 = ((((1065353216u | _24015) & 2147483647u) == 0u) ? asfloat(1065353216u & _24015) : max(1.0f, asfloat(_24015))) * asfloat((_28788 && (_28790 && (0.0f > _28626))) ? 1077936128u : 1099956224u);
                            float _29127 = mad(asfloat(heap_ByteAddressBuffer(_29009).Load<uint>((min(((_29043 < _29018) ? 28u : _29043), 2147483584u) >> 2u) * 4 + 0)), _29110, mad(_29093, asfloat(heap_ByteAddressBuffer(_29009).Load<uint>((min(((_29051 < _29018) ? 32u : _29051), 2147483584u) >> 2u) * 4 + 0)), asfloat(heap_ByteAddressBuffer(_29009).Load<uint>((min(((_29059 < _29018) ? 36u : _29059), 2147483584u) >> 2u) * 4 + 0))));
                            float _29128 = mad(asfloat(heap_ByteAddressBuffer(_29009).Load<uint>((min(((_29019 < _29018) ? 16u : _29019), 2147483584u) >> 2u) * 4 + 0)), _29110, mad(_29093, asfloat(heap_ByteAddressBuffer(_29009).Load<uint>((min(((_29027 < _29018) ? 20u : _29027), 2147483584u) >> 2u) * 4 + 0)), asfloat(heap_ByteAddressBuffer(_29009).Load<uint>((min(((_29035 < _29018) ? 24u : _29035), 2147483584u) >> 2u) * 4 + 0))));
                            float _29129 = mad(asfloat(heap_ByteAddressBuffer(_29009).Load<uint>((min(((_29067 < _29018) ? 40u : _29067), 2147483584u) >> 2u) * 4 + 0)), _29110, mad(_29093, asfloat(heap_ByteAddressBuffer(_29009).Load<uint>((min(((_29075 < _29018) ? 44u : _29075), 2147483584u) >> 2u) * 4 + 0)), asfloat(heap_ByteAddressBuffer(_29009).Load<uint>((min(((_29083 < _29018) ? 48u : _29083), 2147483584u) >> 2u) * 4 + 0))));
                            precise float _29131 = _29126 * _29115;
                            float _29135 = ((_29126 == 0.0f) || (_29115 == 0.0f)) ? 0.0f : _29131;
                            float _29136 = abs(_29105.z);
                            precise float _29137 = _29121 * _29136;
                            bool _29138 = _29121 == 0.0f;
                            bool _29139 = _29136 == 0.0f;
                            float _29142 = abs(_29105.y);
                            precise float _29143 = _29121 * _29142;
                            bool _29144 = _29142 == 0.0f;
                            float _29147 = abs(_29105.w);
                            precise float _29148 = _29121 * _29147;
                            bool _29149 = _29147 == 0.0f;
                            precise float _29152 = _29122 * _29136;
                            bool _29153 = _29122 == 0.0f;
                            float _29156 = abs(_29105.x);
                            precise float _29157 = _29121 * _29156;
                            bool _29158 = _29156 == 0.0f;
                            precise float _29161 = (-0.0f) - ((_29138 || _29139) ? 0.0f : _29137);
                            precise float _29163 = (-0.0f) - ((_29138 || _29144) ? 0.0f : _29143);
                            precise float _29165 = _29122 * _29142;
                            precise float _29168 = _29122 * _29147;
                            precise float _29171 = (-0.0f) - ((_29138 || _29149) ? 0.0f : _29148);
                            precise float _29173 = (-0.0f) - ((_29138 || _29158) ? 0.0f : _29157);
                            precise float _29175 = _29124 * _29136;
                            bool _29176 = _29124 == 0.0f;
                            precise float _29179 = (-0.0f) - ((_29153 || _29139) ? 0.0f : _29152);
                            precise float _29181 = _29124 * _29142;
                            precise float _29184 = _29002 + mad(_29127, _28919, _29161);
                            precise float _29185 = (-0.0f) - ((_29153 || _29144) ? 0.0f : _29165);
                            precise float _29187 = _29122 * _29156;
                            precise float _29190 = _29002 + mad(_29127, _28919, _29163);
                            precise float _29191 = _29124 * _29147;
                            precise float _29194 = (-0.0f) - ((_29153 || _29149) ? 0.0f : _29168);
                            precise float _29196 = _29002 + mad(_29127, _28919, _29171);
                            precise float _29197 = (-0.0f) - ((_29176 || _29139) ? 0.0f : _29175);
                            precise float _29199 = (-0.0f) - ((_29176 || _29144) ? 0.0f : _29181);
                            precise float _29201 = (-0.0f) - asfloat(heap_ByteAddressBuffer(_28721).Load<uint>((min(((_28739 < _28730) ? 276u : _28739), 2147483584u) >> 2u) * 4 + 0));
                            precise float _29202 = _29201 * _29184;
                            bool _29203 = _29201 == 0.0f;
                            bool _29204 = _29184 == 0.0f;
                            precise float _29207 = _29001 + mad(_29128, _28919, _29179);
                            precise float _29208 = _29184 * _29184;
                            precise float _29210 = _29124 * _29156;
                            precise float _29213 = (-0.0f) - ((_29153 || _29158) ? 0.0f : _29187);
                            precise float _29215 = _29001 + mad(_29128, _28919, _29185);
                            precise float _29216 = _29201 * _29190;
                            bool _29217 = _29190 == 0.0f;
                            precise float _29220 = _29190 * _29190;
                            precise float _29222 = _29002 + mad(_29127, _28919, _29173);
                            precise float _29223 = (-0.0f) - ((_29176 || _29149) ? 0.0f : _29191);
                            precise float _29225 = _29201 * _29196;
                            bool _29226 = _29196 == 0.0f;
                            precise float _29229 = _29001 + mad(_29128, _28919, _29194);
                            precise float _29230 = _29196 * _29196;
                            precise float _29232 = (-0.0f) - ((_29176 || _29158) ? 0.0f : _29210);
                            precise float _29234 = _29001 + mad(_29128, _28919, _29213);
                            precise float _29235 = _29201 * _29222;
                            bool _29236 = _29222 == 0.0f;
                            precise float _29239 = _29222 * _29222;
                            precise float _29241 = _29003 + mad(_29129, _28919, _29197);
                            precise float _29242 = (-0.0f) - asfloat(heap_ByteAddressBuffer(_28721).Load<uint>((min(((_28731 < _28730) ? 272u : _28731), 2147483584u) >> 2u) * 4 + 0));
                            precise float _29245 = _29003 + mad(_29129, _28919, _29199);
                            precise float _29248 = _29003 + mad(_29129, _28919, _29223);
                            precise float _29251 = (-0.0f) - asfloat(heap_ByteAddressBuffer(_28721).Load<uint>((min(((_28747 < _28730) ? 280u : _28747), 2147483584u) >> 2u) * 4 + 0));
                            float _29252 = mad(_29251, _29241, mad(_29242, _29207, (_29203 || _29204) ? 0.0f : _29202));
                            precise float _29254 = _29003 + mad(_29129, _28919, _29232);
                            float _29257 = mad(_29251, _29245, mad(_29242, _29215, (_29203 || _29217) ? 0.0f : _29216));
                            float _29259 = mad(_29251, _29248, mad(_29242, _29229, (_29203 || _29226) ? 0.0f : _29225));
                            float _29261 = mad(_29251, _29254, mad(_29242, _29234, (_29203 || _29236) ? 0.0f : _29235));
                            precise float _29263 = (-0.0f) - _29252;
                            precise float _29265 = (-0.0f) - _29257;
                            precise float _29267 = (-0.0f) - _29259;
                            precise float _29269 = (-0.0f) - _29261;
                            float _29282 = asfloat((_28788 && (_28790 && ((0u != _28855) && (sqrt(mad(_29263, _29252, mad(_29241, _29241, mad(_29207, _29207, _29204 ? 0.0f : _29208)))) < _29135)))) ? 1065353216u : 0u);
                            precise float _29283 = _28841 * _29282;
                            float _29287 = ((_28841 == 0.0f) || (_29282 == 0.0f)) ? 0.0f : _29283;
                            uint _29288 = asuint(_29287);
                            float _29298 = asfloat((_28788 && (_28790 && ((0u != _28862) && (sqrt(mad(_29265, _29257, mad(_29245, _29245, mad(_29215, _29215, _29217 ? 0.0f : _29220)))) < _29135)))) ? 1065353216u : 0u);
                            precise float _29299 = _28832 * _29298;
                            float _29303 = ((_28832 == 0.0f) || (_29298 == 0.0f)) ? 0.0f : _29299;
                            uint _29304 = asuint(_29303);
                            float _29309 = asfloat((_28788 && (_28790 && ((0u != _28867) && (sqrt(mad(_29267, _29259, mad(_29248, _29248, mad(_29229, _29229, _29226 ? 0.0f : _29230)))) < _29135)))) ? 1065353216u : 0u);
                            precise float _29311 = _28838 * _29309;
                            float _29315 = ((_28838 == 0.0f) || (_29309 == 0.0f)) ? 0.0f : _29311;
                            float _29316 = asfloat((_28788 && (_28790 && ((0u != _28860) && (sqrt(mad(_29269, _29261, mad(_29254, _29254, mad(_29234, _29234, _29236 ? 0.0f : _29239)))) < _29135)))) ? 1065353216u : 0u);
                            precise float _29318 = _28845 * _29316;
                            float _29322 = ((_28845 == 0.0f) || (_29316 == 0.0f)) ? 0.0f : _29318;
                            precise float _29323 = mad(_28838, _29309, _29287) + mad(_28845, _29316, _29303);
                            uint _32477;
                            uint _32478;
                            uint _32479;
                            uint _32480;
                            uint _32481;
                            if (9.9999997473787516355514526367188e-05f < _29323)
                            {
                                precise float _29325 = 1.0f / _29323;
                                precise float _29326 = _29325 * _29287;
                                bool _29327 = _29325 == 0.0f;
                                float _29330 = (_29327 || (_29287 == 0.0f)) ? 0.0f : _29326;
                                precise float _29331 = _29325 * _29315;
                                float _29334 = (_29327 || (_29315 == 0.0f)) ? 0.0f : _29331;
                                precise float _29335 = _29325 * _29303;
                                float _29338 = (_29327 || (_29303 == 0.0f)) ? 0.0f : _29335;
                                precise float _29339 = _29325 * _29322;
                                float _29342 = (_29327 || (_29322 == 0.0f)) ? 0.0f : _29339;
                                precise float _29343 = _28875 * _29330;
                                bool _29345 = _29330 == 0.0f;
                                precise float _29348 = _28878 * _29330;
                                _32477 = asuint(mad(float(_28860 & 255u), _29342, mad(float(_28862 & 255u), _29338, mad(_28880, _29334, ((_28875 == 0.0f) || _29345) ? 0.0f : _29343))));
                                _32478 = 0u;
                                _32479 = _29304;
                                _32480 = _29288;
                                _32481 = asuint(mad((_28870 == 0.0f) ? 0.0f : _28882, _29342, mad((_28873 == 0.0f) ? 0.0f : _28892, _29338, mad((_28858 == 0.0f) ? 0.0f : _28889, _29334, ((_28878 == 0.0f) || _29345) ? 0.0f : _29348))));
                            }
                            else
                            {
                                _32477 = 1065353216u;
                                _32478 = 4294967295u;
                                _32479 = _29304;
                                _32480 = _29288;
                                _32481 = _23733;
                            }
                            _29360 = _32477;
                            _29361 = _32478;
                            _29362 = _32479;
                            _29363 = _32480;
                            _29364 = _32481;
                        }
                        bool _29365 = 4294967295u == _29361;
                        precise float _29368 = 1.0f / abs(_28626);
                        precise float _29371 = (-0.0f) - _16812;
                        _29385 = _29360;
                        _29386 = (0u != (_29365 ? ((_29365 && (abs(asfloat(_29365 ? asuint(mad(_29371, asfloat(_29365 ? asuint(_29368) : _29361), 1.0f)) : asuint(_28880))) >= asfloat(_24014))) ? uint(_29365) : 0u) : 0u)) ? 4294967295u : 0u;
                        _29387 = _29362;
                        _29388 = _29363;
                        _29389 = _29364;
                    }
                    uint _29479;
                    uint _29480;
                    if (4294967295u == _29386)
                    {
                        precise float _29391 = 1.0f / _16812;
                        float _29392 = asfloat(_23976);
                        precise float _29393 = 0.25f * _29392;
                        bool _29394 = _29392 == 0.0f;
                        precise float _29398 = 1.0f / abs(asfloat(_23967));
                        float _29399 = asfloat(_23733);
                        precise float _29403 = 1.0f / abs(asfloat(_23990));
                        precise float _29405 = (-0.0f) - abs(_28626);
                        float _29407 = asfloat(_23996);
                        precise float _29411 = 1.0f / abs(asfloat(_23986));
                        bool _29414 = 0.02500000037252902984619140625f > abs(mad(_29405, _29391, 1.0f));
                        float _29415 = asfloat(_23960);
                        bool _29420 = 0.02500000037252902984619140625f > abs(mad(_29405, _29398, 1.0f));
                        bool _29423 = 0.02500000037252902984619140625f > abs(mad(_29405, _29403, 1.0f));
                        bool _29427 = 0.02500000037252902984619140625f > abs(mad(_29405, _29411, 1.0f));
                        uint _32475;
                        uint _32476;
                        if (_29414 ? false : (_29420 ? false : (_29423 ? false : (!_29427))))
                        {
                            _32475 = 0u;
                            _32476 = asuint(mad(0.25f, _29415, mad(0.25f, _29407, mad(0.25f, _29399, _29394 ? 0.0f : _29393))));
                        }
                        else
                        {
                            float _29434 = asfloat(_29414 ? 1065353216u : 0u);
                            float _29435 = asfloat(_29420 ? 1065353216u : 0u);
                            precise float _29436 = _29434 + _29435;
                            float _29437 = asfloat(_29427 ? 1065353216u : 0u);
                            float _29438 = asfloat(_29423 ? 1065353216u : 0u);
                            precise float _29439 = _29437 + _29438;
                            precise float _29440 = _29436 + _29439;
                            precise float _29441 = 1.0f / _29440;
                            precise float _29442 = _29441 * _29435;
                            bool _29443 = _29441 == 0.0f;
                            float _29446 = (_29443 || (_29435 == 0.0f)) ? 0.0f : _29442;
                            precise float _29447 = _29441 * _29434;
                            float _29450 = (_29443 || (_29434 == 0.0f)) ? 0.0f : _29447;
                            precise float _29451 = _29441 * _29438;
                            float _29454 = (_29443 || (_29438 == 0.0f)) ? 0.0f : _29451;
                            precise float _29455 = _29392 * _29446;
                            bool _29456 = _29446 == 0.0f;
                            float _29459 = asfloat(_24004);
                            precise float _29460 = _29459 * _29446;
                            precise float _29467 = _29441 * _29437;
                            float _29470 = (_29443 || (_29437 == 0.0f)) ? 0.0f : _29467;
                            _32475 = asuint(mad(asfloat(_23999), _29470, mad(asfloat(_24000), _29454, mad(asfloat(_23994), _29450, ((_29459 == 0.0f) || _29456) ? 0.0f : _29460))));
                            _32476 = asuint(mad(_29415, _29470, mad(_29407, _29454, mad(_29399, _29450, (_29394 || _29456) ? 0.0f : _29455))));
                        }
                        _29479 = _32475;
                        _29480 = _32476;
                    }
                    else
                    {
                        _29479 = _29385;
                        _29480 = _29389;
                    }
                    uint _29483 = (0.000244140625f <= asfloat(_29480)) ? _29480 : 0u;
                    float _29489 = asfloat(_29483);
                    uint _29504;
                    uint _29505;
                    uint _29506;
                    if (countbits(WaveActiveBallot(!(asfloat(WaveReadLaneAt(_29483, firstbitlow(WaveActiveBallot(true).x))) == _29489)).x) != 0u)
                    {
                        _29504 = 0u;
                        _29505 = 0u;
                        _29506 = 0u;
                    }
                    else
                    {
                        _29504 = _28563;
                        _29505 = uint((0u != _28564) && (0.0f == _29489));
                        _29506 = uint((0u != _28565) && (1.0f == _29489));
                    }
                    precise float _29509 = 0.5f + asfloat(_29479);
                    uint _29518 = uint(_29509);
                    heap_RWTexture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((_24700 >> 2u) * 4 + 0))), NULL_SLOT))[uint2(_16263, _16269)] = asfloat((((15u < _29518) ? 15u : _29518) << 8u) | uint(mad(255.0f, sqrt(_29489), 0.5f))).xxxx;
                    uint _29550 = asuint(heap_Texture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((_291 >> 2u) * 4 + 0))), NULL_SLOT)).Load(int3(uint2(_16267, _16264), 0u)).y);
                    precise float _29551 = _24833 - heap_Texture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((_277 >> 2u) * 4 + 0))), NULL_SLOT)).Load(int3(uint2(_16267, _16264), 0u)).x;
                    uint _29554 = 7u & _29550;
                    precise float _29555 = 1.0f / _29551;
                    uint _29556 = 1u & (_29550 >> 6u);
                    precise float _29560 = _24809 * _29555;
                    float _29563 = (_24844 || (_29555 == 0.0f)) ? 0.0f : _29560;
                    precise float _29566 = (-0.0f) - _29563;
                    float _29567 = ((1u == (3u & _29550)) || ((2u == _29554) || (1u == _29556))) ? _29566 : _29563;
                    uint _29595;
                    uint _29596;
                    uint _29597;
                    if (_23945)
                    {
                        precise float _29569 = 1.0f / abs(_29567);
                        precise float _29570 = (-0.0f) - _16812;
                        float _29571 = mad(_29570, _29569, 1.0f);
                        uint _29572 = asuint(_29571);
                        bool _29574 = 0.0199999995529651641845703125f > abs(_29571);
                        _29595 = 0u;
                        _29596 = _29574 ? ((_29574 && ((_29574 ? ((_29574 ? ((_29574 && (0.0f > _29567)) ? 4294967295u : 0u) : _29572) + uint(_29574 && (0.0f < _29567))) : _29572) != (_29574 ? ((_29574 ? (_16250 ? 4294967295u : 0u) : 4294967295u) + uint(_29574 && (0.0f < _368))) : 4294967295u))) ? 4294967295u : 0u) : 4294967295u;
                        _29597 = _23733;
                    }
                    else
                    {
                        _29595 = _29554;
                        _29596 = _29556;
                        _29597 = _29388;
                    }
                    uint _30320;
                    uint _30321;
                    uint _30322;
                    uint _30323;
                    if (_23945)
                    {
                        _30320 = _29595;
                        _30321 = _29596;
                        _30322 = _29387;
                        _30323 = _29597;
                    }
                    else
                    {
                        uint _29614 = asuint(asfloat(table_lists.Load<uint>((_139 >> 2u) * 4 + 0)));
                        uint _29615 = min(_29614, NULL_SLOT);
                        uint _29624 = asuint(asfloat(view_shifts.Load<uint>((min((min(_29614, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                        uint _29625 = 68u + _29624;
                        float _29632 = asfloat(heap_ByteAddressBuffer(_29615).Load<uint>((min(((_29625 < _29624) ? 68u : _29625), 2147483584u) >> 2u) * 4 + 0));
                        uint _29633 = 72u + _29624;
                        float _29640 = asfloat(heap_ByteAddressBuffer(_29615).Load<uint>((min(((_29633 < _29624) ? 72u : _29633), 2147483584u) >> 2u) * 4 + 0));
                        uint _29641 = 76u + _29624;
                        float _29648 = asfloat(heap_ByteAddressBuffer(_29615).Load<uint>((min(((_29641 < _29624) ? 76u : _29641), 2147483584u) >> 2u) * 4 + 0));
                        uint _29649 = 80u + _29624;
                        float _29656 = asfloat(heap_ByteAddressBuffer(_29615).Load<uint>((min(((_29649 < _29624) ? 80u : _29649), 2147483584u) >> 2u) * 4 + 0));
                        uint _29661 = asuint(asfloat(table_lists.Load<uint>((_16176 >> 2u) * 4 + 0)));
                        uint _29662 = min(_29661, NULL_SLOT);
                        uint _29671 = asuint(asfloat(view_shifts.Load<uint>((min((min(_29661, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                        uint _29672 = 272u + _29671;
                        uint _29680 = 276u + _29671;
                        uint _29688 = 280u + _29671;
                        precise float _29698 = 0.5f + float(_16267);
                        precise float _29699 = 0.5f + float(_16264);
                        float4 _29700 = heap_Texture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((min((((_105 + 256u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0))), NULL_SLOT)).Load(int3(uint2(_16267, _16264), 0u));
                        precise float _29704 = 1.0f / _29632;
                        precise float _29705 = 1.0f / _29640;
                        precise float _29706 = _29700.x + _29698;
                        precise float _29707 = _29700.y + _29699;
                        precise float _29708 = _29648 * _29706;
                        bool _29709 = _29648 == 0.0f;
                        float _29712 = (_29709 || (_29706 == 0.0f)) ? 0.0f : _29708;
                        precise float _29713 = _29656 * _29707;
                        bool _29714 = _29656 == 0.0f;
                        float _29717 = (_29714 || (_29707 == 0.0f)) ? 0.0f : _29713;
                        float _29718 = mad(_29632, _29712, -0.5f);
                        float _29719 = mad(_29640, _29717, -0.5f);
                        float _29720 = mad(_29712, 2.0f, -1.0f);
                        float _29725 = frac(_29718);
                        float _29727 = (_29725 >= 1.0f) ? 0.999999940395355224609375f : _29725;
                        bool _29729 = abs(mad(_29717, 2.0f, -1.0f)) < 1.0f;
                        bool _29731 = abs(_29720) < 1.0f;
                        precise float _29732 = 1.0f + floor(_29718);
                        precise float _29733 = 1.0f + floor(_29719);
                        precise float _29734 = 1.0f - _29727;
                        precise float _29735 = _29732 * _29704;
                        bool _29736 = _29732 == 0.0f;
                        precise float _29740 = _29733 * _29705;
                        bool _29741 = _29733 == 0.0f;
                        bool _29742 = _29705 == 0.0f;
                        float4 _29756 = heap_Texture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((_24039 >> 2u) * 4 + 0))), NULL_SLOT)).GatherRed(_61, float2((_29736 || (_29704 == 0.0f)) ? 0.0f : _29735, (_29741 || _29742) ? 0.0f : _29740));
                        uint _29758 = asuint(_29756.x);
                        uint _29760 = asuint(_29756.y);
                        uint _29762 = asuint(_29756.z);
                        uint _29764 = asuint(_29756.w);
                        float _29765 = frac(_29719);
                        float _29767 = (_29765 >= 1.0f) ? 0.999999940395355224609375f : _29765;
                        precise float _29768 = 1.0f - _29767;
                        precise float _29769 = _29767 * _29727;
                        bool _29770 = _29767 == 0.0f;
                        bool _29771 = _29727 == 0.0f;
                        float _29773 = (_29770 || _29771) ? 0.0f : _29769;
                        precise float _29774 = _29768 * _29727;
                        bool _29775 = _29768 == 0.0f;
                        float _29777 = (_29775 || _29771) ? 0.0f : _29774;
                        precise float _29778 = _29768 * _29734;
                        bool _29779 = _29734 == 0.0f;
                        float _29781 = (_29775 || _29779) ? 0.0f : _29778;
                        precise float _29782 = _29734 * _29767;
                        float _29784 = (_29779 || _29770) ? 0.0f : _29782;
                        float _29786 = float(_29764 & 255u);
                        float _29788 = float(_29762 & 255u);
                        float _29790 = float(_29758 & 255u);
                        float _29792 = float(_29760 & 255u);
                        uint _29794 = (_29762 >> 8u) & 15u;
                        precise float _29795 = 0.0039215688593685626983642578125f * _29786;
                        float _29797 = (_29786 == 0.0f) ? 0.0f : _29795;
                        uint _29799 = (_29758 >> 8u) & 15u;
                        uint _29801 = (_29760 >> 8u) & 15u;
                        precise float _29802 = 0.0039215688593685626983642578125f * _29788;
                        float _29804 = (_29788 == 0.0f) ? 0.0f : _29802;
                        uint _29806 = (_29764 >> 8u) & 15u;
                        precise float _29807 = 0.0039215688593685626983642578125f * _29790;
                        float _29809 = (_29790 == 0.0f) ? 0.0f : _29807;
                        precise float _29810 = 0.0039215688593685626983642578125f * _29792;
                        float _29812 = (_29792 == 0.0f) ? 0.0f : _29810;
                        float _29814 = float(_29794 & 255u);
                        precise float _29815 = _29804 * _29804;
                        float _29817 = (_29804 == 0.0f) ? 0.0f : _29815;
                        precise float _29820 = _29809 * _29809;
                        precise float _29827 = _29797 * _29797;
                        precise float _29830 = _29812 * _29812;
                        float _29832 = (_29812 == 0.0f) ? 0.0f : _29830;
                        uint _30297;
                        uint _30298;
                        uint _30299;
                        if (_29729 ? (!_29731) : true)
                        {
                            _30297 = 1065353216u;
                            _30298 = 4294967295u;
                            _30299 = _23733;
                        }
                        else
                        {
                            precise float _29848 = _29648 * _29732;
                            precise float _29851 = _29656 * _29733;
                            precise float _29854 = _24801 + _24801;
                            precise float _29856 = _29699 + _29699;
                            precise float _29857 = 1.0f - mad(_29656, _29707, _29717);
                            float _29858 = abs(_29567);
                            precise float _29859 = _29858 * _29854;
                            float _29863 = ((_29858 == 0.0f) || (_29854 == 0.0f)) ? 0.0f : _29859;
                            uint _29872 = asuint(asfloat(table_lists.Load<uint>((_169 >> 2u) * 4 + 0)));
                            bool _29874 = (_29872 >> 31u) != 0u;
                            uint _29877 = _29874 ? (_29872 << 4u) : 0u;
                            uint _29878 = min((_29874 ? HEAP_VIEW_SLOT : _29872), NULL_SLOT);
                            uint _29881 = min(_29877, 2147483584u) >> 2u;
                            float3 _29891 = asfloat(uint3(heap_ByteAddressBuffer(_29878).Load<uint>(_29881 * 4 + 0), heap_ByteAddressBuffer(_29878).Load<uint>((_29881 + 1u) * 4 + 0), heap_ByteAddressBuffer(_29878).Load<uint>((_29881 + 2u) * 4 + 0)));
                            uint _29897 = min((_29877 + 16u), 2147483584u) >> 2u;
                            float3 _29907 = asfloat(uint3(heap_ByteAddressBuffer(_29878).Load<uint>(_29897 * 4 + 0), heap_ByteAddressBuffer(_29878).Load<uint>((_29897 + 1u) * 4 + 0), heap_ByteAddressBuffer(_29878).Load<uint>((_29897 + 2u) * 4 + 0)));
                            uint _29913 = min((_29877 + 32u), 2147483584u) >> 2u;
                            float3 _29923 = asfloat(uint3(heap_ByteAddressBuffer(_29878).Load<uint>(_29913 * 4 + 0), heap_ByteAddressBuffer(_29878).Load<uint>((_29913 + 1u) * 4 + 0), heap_ByteAddressBuffer(_29878).Load<uint>((_29913 + 2u) * 4 + 0)));
                            uint _29929 = min((_29877 + 48u), 2147483584u) >> 2u;
                            float3 _29939 = asfloat(uint3(heap_ByteAddressBuffer(_29878).Load<uint>(_29929 * 4 + 0), heap_ByteAddressBuffer(_29878).Load<uint>((_29929 + 1u) * 4 + 0), heap_ByteAddressBuffer(_29878).Load<uint>((_29929 + 2u) * 4 + 0)));
                            float _29940 = _29939.x;
                            float _29941 = _29939.y;
                            float _29942 = _29939.z;
                            uint _29947 = asuint(asfloat(table_lists.Load<uint>((_139 >> 2u) * 4 + 0)));
                            uint _29948 = min(_29947, NULL_SLOT);
                            uint _29957 = asuint(asfloat(view_shifts.Load<uint>((min((min(_29947, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                            uint _29958 = 16u + _29957;
                            uint _29966 = 20u + _29957;
                            uint _29974 = 24u + _29957;
                            uint _29982 = 28u + _29957;
                            uint _29990 = 32u + _29957;
                            uint _29998 = 36u + _29957;
                            uint _30006 = 40u + _29957;
                            uint _30014 = 44u + _29957;
                            uint _30022 = 48u + _29957;
                            precise float _30030 = _29698 + _29698;
                            precise float _30031 = (-0.0f) - _29856;
                            float _30032 = mad(_30031, _29656, 1.0f);
                            float4 _30044 = heap_Texture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((min((((_105 + 224u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0))), NULL_SLOT)).GatherRed(_61, float2((_29709 || _29736) ? 0.0f : _29848, (_29714 || _29741) ? 0.0f : _29851));
                            float _30049 = mad(_30030, _29648, -1.0f);
                            precise float _30051 = _29863 * _29705;
                            float _30054 = ((_29863 == 0.0f) || _29742) ? 0.0f : _30051;
                            float _30060 = mad(_29907.x, _29720, mad(_29907.y, _29857, _29907.z));
                            float _30061 = mad(_29891.x, _29720, mad(_29891.y, _29857, _29891.z));
                            float _30063 = mad(_29923.x, _29720, mad(_29923.y, _29857, _29923.z));
                            precise float _30065 = ((((1065353216u | _24015) & 2147483647u) == 0u) ? asfloat(1065353216u & _24015) : max(1.0f, asfloat(_24015))) * asfloat((_29729 && (_29731 && (0.0f > _29567))) ? 1077936128u : 1099956224u);
                            float _30066 = mad(asfloat(heap_ByteAddressBuffer(_29948).Load<uint>((min(((_29982 < _29957) ? 28u : _29982), 2147483584u) >> 2u) * 4 + 0)), _30049, mad(_30032, asfloat(heap_ByteAddressBuffer(_29948).Load<uint>((min(((_29990 < _29957) ? 32u : _29990), 2147483584u) >> 2u) * 4 + 0)), asfloat(heap_ByteAddressBuffer(_29948).Load<uint>((min(((_29998 < _29957) ? 36u : _29998), 2147483584u) >> 2u) * 4 + 0))));
                            float _30067 = mad(asfloat(heap_ByteAddressBuffer(_29948).Load<uint>((min(((_29958 < _29957) ? 16u : _29958), 2147483584u) >> 2u) * 4 + 0)), _30049, mad(_30032, asfloat(heap_ByteAddressBuffer(_29948).Load<uint>((min(((_29966 < _29957) ? 20u : _29966), 2147483584u) >> 2u) * 4 + 0)), asfloat(heap_ByteAddressBuffer(_29948).Load<uint>((min(((_29974 < _29957) ? 24u : _29974), 2147483584u) >> 2u) * 4 + 0))));
                            float _30068 = mad(asfloat(heap_ByteAddressBuffer(_29948).Load<uint>((min(((_30006 < _29957) ? 40u : _30006), 2147483584u) >> 2u) * 4 + 0)), _30049, mad(_30032, asfloat(heap_ByteAddressBuffer(_29948).Load<uint>((min(((_30014 < _29957) ? 44u : _30014), 2147483584u) >> 2u) * 4 + 0)), asfloat(heap_ByteAddressBuffer(_29948).Load<uint>((min(((_30022 < _29957) ? 48u : _30022), 2147483584u) >> 2u) * 4 + 0))));
                            precise float _30070 = _30065 * _30054;
                            float _30074 = ((_30065 == 0.0f) || (_30054 == 0.0f)) ? 0.0f : _30070;
                            float _30075 = abs(_30044.z);
                            precise float _30076 = _30060 * _30075;
                            bool _30077 = _30060 == 0.0f;
                            bool _30078 = _30075 == 0.0f;
                            float _30081 = abs(_30044.y);
                            precise float _30082 = _30060 * _30081;
                            bool _30083 = _30081 == 0.0f;
                            float _30086 = abs(_30044.w);
                            precise float _30087 = _30060 * _30086;
                            bool _30088 = _30086 == 0.0f;
                            precise float _30091 = _30061 * _30075;
                            bool _30092 = _30061 == 0.0f;
                            float _30095 = abs(_30044.x);
                            precise float _30096 = _30060 * _30095;
                            bool _30097 = _30095 == 0.0f;
                            precise float _30100 = (-0.0f) - ((_30077 || _30078) ? 0.0f : _30076);
                            precise float _30102 = (-0.0f) - ((_30077 || _30083) ? 0.0f : _30082);
                            precise float _30104 = _30061 * _30081;
                            precise float _30107 = _30061 * _30086;
                            precise float _30110 = (-0.0f) - ((_30077 || _30088) ? 0.0f : _30087);
                            precise float _30112 = (-0.0f) - ((_30077 || _30097) ? 0.0f : _30096);
                            precise float _30114 = _30063 * _30075;
                            bool _30115 = _30063 == 0.0f;
                            precise float _30118 = (-0.0f) - ((_30092 || _30078) ? 0.0f : _30091);
                            precise float _30120 = _30063 * _30081;
                            precise float _30123 = _29941 + mad(_30066, _29858, _30100);
                            precise float _30124 = (-0.0f) - ((_30092 || _30083) ? 0.0f : _30104);
                            precise float _30126 = _30061 * _30095;
                            precise float _30129 = _29941 + mad(_30066, _29858, _30102);
                            precise float _30130 = _30063 * _30086;
                            precise float _30133 = (-0.0f) - ((_30092 || _30088) ? 0.0f : _30107);
                            precise float _30135 = _29941 + mad(_30066, _29858, _30110);
                            precise float _30136 = (-0.0f) - ((_30115 || _30078) ? 0.0f : _30114);
                            precise float _30138 = (-0.0f) - ((_30115 || _30083) ? 0.0f : _30120);
                            precise float _30140 = (-0.0f) - asfloat(heap_ByteAddressBuffer(_29662).Load<uint>((min(((_29680 < _29671) ? 276u : _29680), 2147483584u) >> 2u) * 4 + 0));
                            precise float _30141 = _30140 * _30123;
                            bool _30142 = _30140 == 0.0f;
                            bool _30143 = _30123 == 0.0f;
                            precise float _30146 = _29940 + mad(_30067, _29858, _30118);
                            precise float _30147 = _30123 * _30123;
                            precise float _30149 = _30063 * _30095;
                            precise float _30152 = (-0.0f) - ((_30092 || _30097) ? 0.0f : _30126);
                            precise float _30154 = _29940 + mad(_30067, _29858, _30124);
                            precise float _30155 = _30140 * _30129;
                            bool _30156 = _30129 == 0.0f;
                            precise float _30159 = _30129 * _30129;
                            precise float _30161 = _29941 + mad(_30066, _29858, _30112);
                            precise float _30162 = (-0.0f) - ((_30115 || _30088) ? 0.0f : _30130);
                            precise float _30164 = _30140 * _30135;
                            bool _30165 = _30135 == 0.0f;
                            precise float _30168 = _29940 + mad(_30067, _29858, _30133);
                            precise float _30169 = _30135 * _30135;
                            precise float _30171 = (-0.0f) - ((_30115 || _30097) ? 0.0f : _30149);
                            precise float _30173 = _29940 + mad(_30067, _29858, _30152);
                            precise float _30174 = _30140 * _30161;
                            bool _30175 = _30161 == 0.0f;
                            precise float _30178 = _30161 * _30161;
                            precise float _30180 = _29942 + mad(_30068, _29858, _30136);
                            precise float _30181 = (-0.0f) - asfloat(heap_ByteAddressBuffer(_29662).Load<uint>((min(((_29672 < _29671) ? 272u : _29672), 2147483584u) >> 2u) * 4 + 0));
                            precise float _30184 = _29942 + mad(_30068, _29858, _30138);
                            precise float _30187 = _29942 + mad(_30068, _29858, _30162);
                            precise float _30190 = (-0.0f) - asfloat(heap_ByteAddressBuffer(_29662).Load<uint>((min(((_29688 < _29671) ? 280u : _29688), 2147483584u) >> 2u) * 4 + 0));
                            float _30191 = mad(_30190, _30180, mad(_30181, _30146, (_30142 || _30143) ? 0.0f : _30141));
                            precise float _30193 = _29942 + mad(_30068, _29858, _30171);
                            float _30196 = mad(_30190, _30184, mad(_30181, _30154, (_30142 || _30156) ? 0.0f : _30155));
                            float _30198 = mad(_30190, _30187, mad(_30181, _30168, (_30142 || _30165) ? 0.0f : _30164));
                            float _30200 = mad(_30190, _30193, mad(_30181, _30173, (_30142 || _30175) ? 0.0f : _30174));
                            precise float _30202 = (-0.0f) - _30191;
                            precise float _30204 = (-0.0f) - _30196;
                            precise float _30206 = (-0.0f) - _30198;
                            precise float _30208 = (-0.0f) - _30200;
                            float _30221 = asfloat((_29729 && (_29731 && ((0u != _29794) && (sqrt(mad(_30202, _30191, mad(_30180, _30180, mad(_30146, _30146, _30143 ? 0.0f : _30147)))) < _30074)))) ? 1065353216u : 0u);
                            precise float _30222 = _29777 * _30221;
                            float _30226 = ((_29777 == 0.0f) || (_30221 == 0.0f)) ? 0.0f : _30222;
                            float _30236 = asfloat((_29729 && (_29731 && ((0u != _29801) && (sqrt(mad(_30204, _30196, mad(_30184, _30184, mad(_30154, _30154, _30156 ? 0.0f : _30159)))) < _30074)))) ? 1065353216u : 0u);
                            precise float _30237 = _29773 * _30236;
                            float _30241 = ((_29773 == 0.0f) || (_30236 == 0.0f)) ? 0.0f : _30237;
                            float _30246 = asfloat((_29729 && (_29731 && ((0u != _29806) && (sqrt(mad(_30206, _30198, mad(_30187, _30187, mad(_30168, _30168, _30165 ? 0.0f : _30169)))) < _30074)))) ? 1065353216u : 0u);
                            precise float _30248 = _29781 * _30246;
                            float _30252 = ((_29781 == 0.0f) || (_30246 == 0.0f)) ? 0.0f : _30248;
                            float _30253 = asfloat((_29729 && (_29731 && ((0u != _29799) && (sqrt(mad(_30208, _30200, mad(_30193, _30193, mad(_30173, _30173, _30175 ? 0.0f : _30178)))) < _30074)))) ? 1065353216u : 0u);
                            precise float _30255 = _29784 * _30253;
                            float _30259 = ((_29784 == 0.0f) || (_30253 == 0.0f)) ? 0.0f : _30255;
                            precise float _30260 = mad(_29781, _30246, _30226) + mad(_29784, _30253, _30241);
                            uint _32472;
                            uint _32473;
                            uint _32474;
                            if (9.9999997473787516355514526367188e-05f < _30260)
                            {
                                precise float _30262 = 1.0f / _30260;
                                precise float _30263 = _30262 * _30226;
                                bool _30264 = _30262 == 0.0f;
                                float _30267 = (_30264 || (_30226 == 0.0f)) ? 0.0f : _30263;
                                precise float _30268 = _30262 * _30252;
                                float _30271 = (_30264 || (_30252 == 0.0f)) ? 0.0f : _30268;
                                precise float _30272 = _30262 * _30241;
                                float _30275 = (_30264 || (_30241 == 0.0f)) ? 0.0f : _30272;
                                precise float _30276 = _30262 * _30259;
                                float _30279 = (_30264 || (_30259 == 0.0f)) ? 0.0f : _30276;
                                precise float _30280 = _29814 * _30267;
                                bool _30282 = _30267 == 0.0f;
                                precise float _30285 = _29817 * _30267;
                                _32472 = asuint(mad(float(_29799 & 255u), _30279, mad(float(_29801 & 255u), _30275, mad(float(_29806 & 255u), _30271, ((_29814 == 0.0f) || _30282) ? 0.0f : _30280))));
                                _32473 = 0u;
                                _32474 = asuint(mad((_29809 == 0.0f) ? 0.0f : _29820, _30279, mad(_29832, _30275, mad((_29797 == 0.0f) ? 0.0f : _29827, _30271, ((_29817 == 0.0f) || _30282) ? 0.0f : _30285))));
                            }
                            else
                            {
                                _32472 = 1065353216u;
                                _32473 = 4294967295u;
                                _32474 = _23733;
                            }
                            _30297 = _32472;
                            _30298 = _32473;
                            _30299 = _32474;
                        }
                        bool _30300 = 4294967295u == _30298;
                        precise float _30303 = 1.0f / abs(_29567);
                        precise float _30306 = (-0.0f) - _16812;
                        _30320 = _30297;
                        _30321 = (0u != (_30300 ? ((_30300 && (abs(asfloat(_30300 ? asuint(mad(_30306, asfloat(_30300 ? asuint(_30303) : _30298), 1.0f)) : _30298)) >= asfloat(_24014))) ? uint(_30300) : 0u) : 0u)) ? 4294967295u : 0u;
                        _30322 = asuint(_29832);
                        _30323 = _30299;
                    }
                    uint _30413;
                    uint _30414;
                    if (4294967295u == _30321)
                    {
                        precise float _30327 = 1.0f / abs(asfloat(_23967));
                        float _30328 = asfloat(_23976);
                        precise float _30329 = 0.25f * _30328;
                        bool _30330 = _30328 == 0.0f;
                        precise float _30332 = 1.0f / _16812;
                        float _30333 = asfloat(_23733);
                        precise float _30337 = 1.0f / abs(asfloat(_23990));
                        precise float _30339 = (-0.0f) - abs(_29567);
                        float _30341 = asfloat(_23996);
                        precise float _30345 = 1.0f / abs(asfloat(_23986));
                        bool _30348 = 0.02500000037252902984619140625f > abs(mad(_30339, _30327, 1.0f));
                        float _30349 = asfloat(_23960);
                        bool _30354 = 0.02500000037252902984619140625f > abs(mad(_30339, _30332, 1.0f));
                        bool _30357 = 0.02500000037252902984619140625f > abs(mad(_30339, _30337, 1.0f));
                        bool _30361 = 0.02500000037252902984619140625f > abs(mad(_30339, _30345, 1.0f));
                        uint _32470;
                        uint _32471;
                        if (_30348 ? false : (_30354 ? false : (_30357 ? false : (!_30361))))
                        {
                            _32470 = 0u;
                            _32471 = asuint(mad(0.25f, _30349, mad(0.25f, _30341, mad(0.25f, _30333, _30330 ? 0.0f : _30329))));
                        }
                        else
                        {
                            float _30368 = asfloat(_30354 ? 1065353216u : 0u);
                            float _30369 = asfloat(_30348 ? 1065353216u : 0u);
                            precise float _30370 = _30368 + _30369;
                            float _30371 = asfloat(_30361 ? 1065353216u : 0u);
                            float _30372 = asfloat(_30357 ? 1065353216u : 0u);
                            precise float _30373 = _30371 + _30372;
                            precise float _30374 = _30370 + _30373;
                            precise float _30375 = 1.0f / _30374;
                            precise float _30376 = _30375 * _30369;
                            bool _30377 = _30375 == 0.0f;
                            float _30380 = (_30377 || (_30369 == 0.0f)) ? 0.0f : _30376;
                            precise float _30381 = _30375 * _30368;
                            float _30384 = (_30377 || (_30368 == 0.0f)) ? 0.0f : _30381;
                            precise float _30385 = _30375 * _30372;
                            float _30388 = (_30377 || (_30372 == 0.0f)) ? 0.0f : _30385;
                            precise float _30389 = _30328 * _30380;
                            bool _30390 = _30380 == 0.0f;
                            float _30393 = asfloat(_24004);
                            precise float _30394 = _30393 * _30380;
                            precise float _30401 = _30375 * _30371;
                            float _30404 = (_30377 || (_30371 == 0.0f)) ? 0.0f : _30401;
                            _32470 = asuint(mad(asfloat(_23999), _30404, mad(asfloat(_24000), _30388, mad(asfloat(_23994), _30384, ((_30393 == 0.0f) || _30390) ? 0.0f : _30394))));
                            _32471 = asuint(mad(_30349, _30404, mad(_30341, _30388, mad(_30333, _30384, (_30330 || _30390) ? 0.0f : _30389))));
                        }
                        _30413 = _32470;
                        _30414 = _32471;
                    }
                    else
                    {
                        _30413 = _30320;
                        _30414 = _30323;
                    }
                    uint _30417 = (0.000244140625f <= asfloat(_30414)) ? _30414 : 0u;
                    float _30423 = asfloat(_30417);
                    uint _30438;
                    uint _30439;
                    uint _30440;
                    if (countbits(WaveActiveBallot(!(asfloat(WaveReadLaneAt(_30417, firstbitlow(WaveActiveBallot(true).x))) == _30423)).x) != 0u)
                    {
                        _30438 = 0u;
                        _30439 = 0u;
                        _30440 = 0u;
                    }
                    else
                    {
                        _30438 = _29504;
                        _30439 = uint((0u != _29505) && (0.0f == _30423));
                        _30440 = uint((0u != _29506) && (1.0f == _30423));
                    }
                    precise float _30443 = 0.5f + asfloat(_30413);
                    uint _30452 = uint(_30443);
                    heap_RWTexture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((_24700 >> 2u) * 4 + 0))), NULL_SLOT))[uint2(_16267, _16264)] = asfloat((((15u < _30452) ? 15u : _30452) << 8u) | uint(mad(255.0f, sqrt(_30423), 0.5f))).xxxx;
                    uint _30484 = asuint(heap_Texture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((_291 >> 2u) * 4 + 0))), NULL_SLOT)).Load(int3(uint2(_16266, _16265), 0u)).y);
                    precise float _30485 = _24833 - heap_Texture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((_277 >> 2u) * 4 + 0))), NULL_SLOT)).Load(int3(uint2(_16266, _16265), 0u)).x;
                    precise float _30489 = 1.0f / _30485;
                    uint _30490 = 1u & (_30484 >> 6u);
                    precise float _30494 = _24809 * _30489;
                    float _30497 = (_24844 || (_30489 == 0.0f)) ? 0.0f : _30494;
                    precise float _30500 = (-0.0f) - _30497;
                    float _30501 = ((1u == (3u & _30484)) || ((2u == (7u & _30484)) || (1u == _30490))) ? _30500 : _30497;
                    uint _30529;
                    uint _30530;
                    uint _30531;
                    if (_23945)
                    {
                        precise float _30503 = 1.0f / abs(_30501);
                        precise float _30504 = (-0.0f) - _16812;
                        float _30505 = mad(_30504, _30503, 1.0f);
                        bool _30508 = 0.0199999995529651641845703125f > abs(_30505);
                        _30529 = 0u;
                        _30530 = _30508 ? ((_30508 && ((_30508 ? ((_30508 ? ((_30508 && (0.0f > _30501)) ? 4294967295u : 0u) : 4294967295u) + uint(_30508 && (0.0f < _30501))) : 4294967295u) != (_30508 ? ((_30508 ? (_16250 ? 4294967295u : 0u) : asuint(_30505)) + uint(_30508 && (0.0f < _368))) : _369))) ? 4294967295u : 0u) : 4294967295u;
                        _30531 = _23733;
                    }
                    else
                    {
                        _30529 = _369;
                        _30530 = _30490;
                        _30531 = _30322;
                    }
                    uint _31253;
                    uint _31254;
                    uint _31255;
                    if (_23945)
                    {
                        _31253 = _30529;
                        _31254 = _30530;
                        _31255 = _30531;
                    }
                    else
                    {
                        uint _30548 = asuint(asfloat(table_lists.Load<uint>((_139 >> 2u) * 4 + 0)));
                        uint _30549 = min(_30548, NULL_SLOT);
                        uint _30558 = asuint(asfloat(view_shifts.Load<uint>((min((min(_30548, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                        uint _30559 = 68u + _30558;
                        float _30566 = asfloat(heap_ByteAddressBuffer(_30549).Load<uint>((min(((_30559 < _30558) ? 68u : _30559), 2147483584u) >> 2u) * 4 + 0));
                        uint _30567 = 72u + _30558;
                        float _30574 = asfloat(heap_ByteAddressBuffer(_30549).Load<uint>((min(((_30567 < _30558) ? 72u : _30567), 2147483584u) >> 2u) * 4 + 0));
                        uint _30575 = 76u + _30558;
                        float _30582 = asfloat(heap_ByteAddressBuffer(_30549).Load<uint>((min(((_30575 < _30558) ? 76u : _30575), 2147483584u) >> 2u) * 4 + 0));
                        uint _30583 = 80u + _30558;
                        float _30590 = asfloat(heap_ByteAddressBuffer(_30549).Load<uint>((min(((_30583 < _30558) ? 80u : _30583), 2147483584u) >> 2u) * 4 + 0));
                        uint _30595 = asuint(asfloat(table_lists.Load<uint>((_16176 >> 2u) * 4 + 0)));
                        uint _30596 = min(_30595, NULL_SLOT);
                        uint _30605 = asuint(asfloat(view_shifts.Load<uint>((min((min(_30595, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                        uint _30606 = 272u + _30605;
                        uint _30614 = 276u + _30605;
                        uint _30622 = 280u + _30605;
                        precise float _30632 = 0.5f + float(_16266);
                        precise float _30633 = 0.5f + float(_16265);
                        float4 _30634 = heap_Texture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((min((((_105 + 256u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0))), NULL_SLOT)).Load(int3(uint2(_16266, _16265), 0u));
                        precise float _30638 = 1.0f / _30566;
                        precise float _30639 = 1.0f / _30574;
                        precise float _30640 = _30634.x + _30632;
                        precise float _30641 = _30634.y + _30633;
                        precise float _30642 = _30582 * _30640;
                        bool _30643 = _30582 == 0.0f;
                        float _30646 = (_30643 || (_30640 == 0.0f)) ? 0.0f : _30642;
                        precise float _30647 = _30590 * _30641;
                        bool _30648 = _30590 == 0.0f;
                        float _30651 = (_30648 || (_30641 == 0.0f)) ? 0.0f : _30647;
                        float _30652 = mad(_30566, _30646, -0.5f);
                        float _30653 = mad(_30574, _30651, -0.5f);
                        float _30654 = mad(_30646, 2.0f, -1.0f);
                        bool _30660 = abs(_30654) < 1.0f;
                        bool _30662 = abs(mad(_30651, 2.0f, -1.0f)) < 1.0f;
                        precise float _30663 = 1.0f + floor(_30652);
                        precise float _30664 = 1.0f + floor(_30653);
                        precise float _30665 = _30663 * _30638;
                        bool _30666 = _30663 == 0.0f;
                        precise float _30670 = _30664 * _30639;
                        bool _30671 = _30664 == 0.0f;
                        bool _30672 = _30639 == 0.0f;
                        float _30675 = frac(_30652);
                        float _30677 = (_30675 >= 1.0f) ? 0.999999940395355224609375f : _30675;
                        float _30678 = frac(_30653);
                        float _30680 = (_30678 >= 1.0f) ? 0.999999940395355224609375f : _30678;
                        float4 _30692 = heap_Texture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((_24039 >> 2u) * 4 + 0))), NULL_SLOT)).GatherRed(_61, float2((_30666 || (_30638 == 0.0f)) ? 0.0f : _30665, (_30671 || _30672) ? 0.0f : _30670));
                        uint _30694 = asuint(_30692.x);
                        uint _30696 = asuint(_30692.y);
                        uint _30698 = asuint(_30692.z);
                        uint _30700 = asuint(_30692.w);
                        precise float _30701 = 1.0f - _30677;
                        precise float _30702 = 1.0f - _30680;
                        precise float _30703 = _30680 * _30677;
                        bool _30704 = _30680 == 0.0f;
                        bool _30705 = _30677 == 0.0f;
                        float _30707 = (_30704 || _30705) ? 0.0f : _30703;
                        precise float _30708 = _30702 * _30701;
                        bool _30709 = _30702 == 0.0f;
                        bool _30710 = _30701 == 0.0f;
                        float _30712 = (_30709 || _30710) ? 0.0f : _30708;
                        precise float _30713 = _30702 * _30677;
                        float _30715 = (_30709 || _30705) ? 0.0f : _30713;
                        precise float _30716 = _30701 * _30680;
                        float _30718 = (_30710 || _30704) ? 0.0f : _30716;
                        float _30720 = float(_30700 & 255u);
                        float _30722 = float(_30698 & 255u);
                        float _30724 = float(_30694 & 255u);
                        float _30726 = float(_30696 & 255u);
                        uint _30728 = (_30698 >> 8u) & 15u;
                        precise float _30729 = 0.0039215688593685626983642578125f * _30720;
                        float _30731 = (_30720 == 0.0f) ? 0.0f : _30729;
                        uint _30733 = (_30694 >> 8u) & 15u;
                        uint _30735 = (_30696 >> 8u) & 15u;
                        precise float _30736 = 0.0039215688593685626983642578125f * _30722;
                        float _30738 = (_30722 == 0.0f) ? 0.0f : _30736;
                        uint _30740 = (_30700 >> 8u) & 15u;
                        precise float _30741 = 0.0039215688593685626983642578125f * _30724;
                        float _30743 = (_30724 == 0.0f) ? 0.0f : _30741;
                        precise float _30744 = 0.0039215688593685626983642578125f * _30726;
                        float _30746 = (_30726 == 0.0f) ? 0.0f : _30744;
                        float _30748 = float(_30728 & 255u);
                        precise float _30749 = _30738 * _30738;
                        float _30751 = (_30738 == 0.0f) ? 0.0f : _30749;
                        precise float _30754 = _30743 * _30743;
                        precise float _30761 = _30731 * _30731;
                        precise float _30764 = _30746 * _30746;
                        uint _31230;
                        uint _31231;
                        uint _31232;
                        if (_30660 ? (!_30662) : true)
                        {
                            _31230 = 1065353216u;
                            _31231 = 4294967295u;
                            _31232 = _23733;
                        }
                        else
                        {
                            precise float _30781 = _30633 + _30633;
                            precise float _30782 = _30582 * _30663;
                            precise float _30785 = 1.0f - mad(_30590, _30641, _30651);
                            precise float _30786 = _24801 + _24801;
                            precise float _30787 = _30590 * _30664;
                            float _30792 = abs(_30501);
                            precise float _30793 = _30792 * _30786;
                            float _30797 = ((_30792 == 0.0f) || (_30786 == 0.0f)) ? 0.0f : _30793;
                            uint _30802 = asuint(asfloat(table_lists.Load<uint>((_169 >> 2u) * 4 + 0)));
                            bool _30804 = (_30802 >> 31u) != 0u;
                            uint _30807 = _30804 ? (_30802 << 4u) : 0u;
                            uint _30808 = min((_30804 ? HEAP_VIEW_SLOT : _30802), NULL_SLOT);
                            uint _30811 = min(_30807, 2147483584u) >> 2u;
                            float3 _30821 = asfloat(uint3(heap_ByteAddressBuffer(_30808).Load<uint>(_30811 * 4 + 0), heap_ByteAddressBuffer(_30808).Load<uint>((_30811 + 1u) * 4 + 0), heap_ByteAddressBuffer(_30808).Load<uint>((_30811 + 2u) * 4 + 0)));
                            uint _30827 = min((_30807 + 16u), 2147483584u) >> 2u;
                            float3 _30837 = asfloat(uint3(heap_ByteAddressBuffer(_30808).Load<uint>(_30827 * 4 + 0), heap_ByteAddressBuffer(_30808).Load<uint>((_30827 + 1u) * 4 + 0), heap_ByteAddressBuffer(_30808).Load<uint>((_30827 + 2u) * 4 + 0)));
                            uint _30843 = min((_30807 + 32u), 2147483584u) >> 2u;
                            float3 _30853 = asfloat(uint3(heap_ByteAddressBuffer(_30808).Load<uint>(_30843 * 4 + 0), heap_ByteAddressBuffer(_30808).Load<uint>((_30843 + 1u) * 4 + 0), heap_ByteAddressBuffer(_30808).Load<uint>((_30843 + 2u) * 4 + 0)));
                            uint _30859 = min((_30807 + 48u), 2147483584u) >> 2u;
                            float3 _30869 = asfloat(uint3(heap_ByteAddressBuffer(_30808).Load<uint>(_30859 * 4 + 0), heap_ByteAddressBuffer(_30808).Load<uint>((_30859 + 1u) * 4 + 0), heap_ByteAddressBuffer(_30808).Load<uint>((_30859 + 2u) * 4 + 0)));
                            float _30870 = _30869.x;
                            float _30871 = _30869.y;
                            float _30872 = _30869.z;
                            uint _30877 = asuint(asfloat(table_lists.Load<uint>((_139 >> 2u) * 4 + 0)));
                            uint _30878 = min(_30877, NULL_SLOT);
                            uint _30887 = asuint(asfloat(view_shifts.Load<uint>((min((min(_30877, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                            uint _30888 = 16u + _30887;
                            uint _30896 = 20u + _30887;
                            uint _30904 = 24u + _30887;
                            uint _30912 = 28u + _30887;
                            uint _30923 = 32u + _30887;
                            uint _30931 = 36u + _30887;
                            uint _30939 = 40u + _30887;
                            uint _30947 = 44u + _30887;
                            uint _30955 = 48u + _30887;
                            precise float _30963 = _30632 + _30632;
                            precise float _30964 = (-0.0f) - _30781;
                            float _30965 = mad(_30964, _30590, 1.0f);
                            float4 _30970 = heap_Texture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((min((((_105 + 224u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0))), NULL_SLOT)).GatherRed(_61, float2((_30643 || _30666) ? 0.0f : _30782, (_30648 || _30671) ? 0.0f : _30787));
                            float _30975 = mad(_30963, _30582, -1.0f);
                            precise float _30985 = _30797 * _30639;
                            float _30988 = ((_30797 == 0.0f) || _30672) ? 0.0f : _30985;
                            precise float _30990 = ((((1065353216u | _24015) & 2147483647u) == 0u) ? asfloat(1065353216u & _24015) : max(1.0f, asfloat(_24015))) * asfloat((_30660 && (_30662 && (0.0f > _30501))) ? 1077936128u : 1099956224u);
                            float _30996 = mad(_30837.x, _30654, mad(_30837.y, _30785, _30837.z));
                            float _30998 = mad(_30821.x, _30654, mad(_30821.y, _30785, _30821.z));
                            float _30999 = mad(asfloat(heap_ByteAddressBuffer(_30878).Load<uint>((min(((_30912 < _30887) ? 28u : _30912), 2147483584u) >> 2u) * 4 + 0)), _30975, mad(_30965, asfloat(heap_ByteAddressBuffer(_30878).Load<uint>((min(((_30923 < _30887) ? 32u : _30923), 2147483584u) >> 2u) * 4 + 0)), asfloat(heap_ByteAddressBuffer(_30878).Load<uint>((min(((_30931 < _30887) ? 36u : _30931), 2147483584u) >> 2u) * 4 + 0))));
                            float _31000 = mad(_30853.x, _30654, mad(_30853.y, _30785, _30853.z));
                            float _31001 = mad(asfloat(heap_ByteAddressBuffer(_30878).Load<uint>((min(((_30888 < _30887) ? 16u : _30888), 2147483584u) >> 2u) * 4 + 0)), _30975, mad(_30965, asfloat(heap_ByteAddressBuffer(_30878).Load<uint>((min(((_30896 < _30887) ? 20u : _30896), 2147483584u) >> 2u) * 4 + 0)), asfloat(heap_ByteAddressBuffer(_30878).Load<uint>((min(((_30904 < _30887) ? 24u : _30904), 2147483584u) >> 2u) * 4 + 0))));
                            float _31002 = mad(asfloat(heap_ByteAddressBuffer(_30878).Load<uint>((min(((_30939 < _30887) ? 40u : _30939), 2147483584u) >> 2u) * 4 + 0)), _30975, mad(_30965, asfloat(heap_ByteAddressBuffer(_30878).Load<uint>((min(((_30947 < _30887) ? 44u : _30947), 2147483584u) >> 2u) * 4 + 0)), asfloat(heap_ByteAddressBuffer(_30878).Load<uint>((min(((_30955 < _30887) ? 48u : _30955), 2147483584u) >> 2u) * 4 + 0))));
                            precise float _31003 = _30990 * _30988;
                            float _31007 = ((_30990 == 0.0f) || (_30988 == 0.0f)) ? 0.0f : _31003;
                            float _31008 = abs(_30970.z);
                            precise float _31009 = _30996 * _31008;
                            bool _31010 = _30996 == 0.0f;
                            bool _31011 = _31008 == 0.0f;
                            float _31014 = abs(_30970.y);
                            precise float _31015 = _30996 * _31014;
                            bool _31016 = _31014 == 0.0f;
                            float _31019 = abs(_30970.w);
                            precise float _31020 = _30996 * _31019;
                            bool _31021 = _31019 == 0.0f;
                            precise float _31024 = _30998 * _31019;
                            bool _31025 = _30998 == 0.0f;
                            precise float _31028 = _31000 * _31019;
                            bool _31029 = _31000 == 0.0f;
                            precise float _31032 = _30998 * _31008;
                            precise float _31035 = (-0.0f) - ((_31010 || _31011) ? 0.0f : _31009);
                            float _31037 = abs(_30970.x);
                            precise float _31038 = _30996 * _31037;
                            bool _31039 = _31037 == 0.0f;
                            precise float _31042 = _30998 * _31014;
                            precise float _31045 = (-0.0f) - ((_31010 || _31016) ? 0.0f : _31015);
                            precise float _31047 = (-0.0f) - ((_31010 || _31021) ? 0.0f : _31020);
                            precise float _31049 = _31000 * _31008;
                            precise float _31052 = _31000 * _31014;
                            precise float _31055 = (-0.0f) - ((_31010 || _31039) ? 0.0f : _31038);
                            precise float _31057 = (-0.0f) - ((_31025 || _31011) ? 0.0f : _31032);
                            precise float _31059 = _30871 + mad(_30999, _30792, _31035);
                            precise float _31060 = (-0.0f) - ((_31025 || _31016) ? 0.0f : _31042);
                            precise float _31062 = _30998 * _31037;
                            precise float _31065 = _30871 + mad(_30999, _30792, _31045);
                            precise float _31066 = (-0.0f) - ((_31025 || _31021) ? 0.0f : _31024);
                            precise float _31068 = _30871 + mad(_30999, _30792, _31047);
                            precise float _31069 = (-0.0f) - ((_31029 || _31011) ? 0.0f : _31049);
                            precise float _31071 = (-0.0f) - ((_31029 || _31016) ? 0.0f : _31052);
                            precise float _31073 = (-0.0f) - asfloat(heap_ByteAddressBuffer(_30596).Load<uint>((min(((_30614 < _30605) ? 276u : _30614), 2147483584u) >> 2u) * 4 + 0));
                            precise float _31074 = _31073 * _31059;
                            bool _31075 = _31073 == 0.0f;
                            bool _31076 = _31059 == 0.0f;
                            precise float _31079 = _30870 + mad(_31001, _30792, _31057);
                            precise float _31080 = _31059 * _31059;
                            precise float _31082 = _31000 * _31037;
                            precise float _31085 = (-0.0f) - ((_31025 || _31039) ? 0.0f : _31062);
                            precise float _31087 = _30870 + mad(_31001, _30792, _31060);
                            precise float _31088 = _31073 * _31065;
                            bool _31089 = _31065 == 0.0f;
                            precise float _31092 = _31065 * _31065;
                            precise float _31094 = _30871 + mad(_30999, _30792, _31055);
                            precise float _31095 = (-0.0f) - ((_31029 || _31021) ? 0.0f : _31028);
                            precise float _31097 = _31073 * _31068;
                            bool _31098 = _31068 == 0.0f;
                            precise float _31101 = _30870 + mad(_31001, _30792, _31066);
                            precise float _31102 = _31068 * _31068;
                            precise float _31104 = (-0.0f) - ((_31029 || _31039) ? 0.0f : _31082);
                            precise float _31106 = _30870 + mad(_31001, _30792, _31085);
                            precise float _31107 = _31073 * _31094;
                            bool _31108 = _31094 == 0.0f;
                            precise float _31111 = _30872 + mad(_31002, _30792, _31069);
                            precise float _31112 = (-0.0f) - asfloat(heap_ByteAddressBuffer(_30596).Load<uint>((min(((_30606 < _30605) ? 272u : _30606), 2147483584u) >> 2u) * 4 + 0));
                            precise float _31115 = _31094 * _31094;
                            precise float _31117 = _30872 + mad(_31002, _30792, _31071);
                            precise float _31120 = _30872 + mad(_31002, _30792, _31095);
                            precise float _31123 = (-0.0f) - asfloat(heap_ByteAddressBuffer(_30596).Load<uint>((min(((_30622 < _30605) ? 280u : _30622), 2147483584u) >> 2u) * 4 + 0));
                            float _31124 = mad(_31123, _31111, mad(_31112, _31079, (_31075 || _31076) ? 0.0f : _31074));
                            precise float _31126 = _30872 + mad(_31002, _30792, _31104);
                            float _31129 = mad(_31123, _31117, mad(_31112, _31087, (_31075 || _31089) ? 0.0f : _31088));
                            float _31131 = mad(_31123, _31120, mad(_31112, _31101, (_31075 || _31098) ? 0.0f : _31097));
                            float _31133 = mad(_31123, _31126, mad(_31112, _31106, (_31075 || _31108) ? 0.0f : _31107));
                            precise float _31135 = (-0.0f) - _31124;
                            precise float _31137 = (-0.0f) - _31129;
                            precise float _31139 = (-0.0f) - _31131;
                            precise float _31141 = (-0.0f) - _31133;
                            float _31159 = asfloat((_30660 && (_30662 && ((0u != _30735) && (sqrt(mad(_31137, _31129, mad(_31117, _31117, mad(_31087, _31087, _31089 ? 0.0f : _31092)))) < _31007)))) ? 1065353216u : 0u);
                            precise float _31160 = _30707 * _31159;
                            float _31164 = ((_30707 == 0.0f) || (_31159 == 0.0f)) ? 0.0f : _31160;
                            float _31169 = asfloat((_30660 && (_30662 && ((0u != _30728) && (sqrt(mad(_31135, _31124, mad(_31111, _31111, mad(_31079, _31079, _31076 ? 0.0f : _31080)))) < _31007)))) ? 1065353216u : 0u);
                            precise float _31170 = _30715 * _31169;
                            float _31174 = ((_30715 == 0.0f) || (_31169 == 0.0f)) ? 0.0f : _31170;
                            float _31179 = asfloat((_30660 && (_30662 && ((0u != _30740) && (sqrt(mad(_31139, _31131, mad(_31120, _31120, mad(_31101, _31101, _31098 ? 0.0f : _31102)))) < _31007)))) ? 1065353216u : 0u);
                            precise float _31180 = _30712 * _31179;
                            float _31184 = ((_30712 == 0.0f) || (_31179 == 0.0f)) ? 0.0f : _31180;
                            float _31186 = asfloat((_30660 && (_30662 && ((0u != _30733) && (sqrt(mad(_31141, _31133, mad(_31126, _31126, mad(_31106, _31106, _31108 ? 0.0f : _31115)))) < _31007)))) ? 1065353216u : 0u);
                            precise float _31188 = _30718 * _31186;
                            float _31192 = ((_30718 == 0.0f) || (_31186 == 0.0f)) ? 0.0f : _31188;
                            precise float _31193 = mad(_30712, _31179, _31174) + mad(_30718, _31186, _31164);
                            uint _32467;
                            uint _32468;
                            uint _32469;
                            if (9.9999997473787516355514526367188e-05f < _31193)
                            {
                                precise float _31195 = 1.0f / _31193;
                                precise float _31196 = _31195 * _31174;
                                bool _31197 = _31195 == 0.0f;
                                float _31200 = (_31197 || (_31174 == 0.0f)) ? 0.0f : _31196;
                                precise float _31201 = _31195 * _31184;
                                float _31204 = (_31197 || (_31184 == 0.0f)) ? 0.0f : _31201;
                                precise float _31205 = _31195 * _31164;
                                float _31208 = (_31197 || (_31164 == 0.0f)) ? 0.0f : _31205;
                                precise float _31209 = _30748 * _31200;
                                bool _31211 = _31200 == 0.0f;
                                precise float _31214 = _30751 * _31200;
                                precise float _31220 = _31195 * _31192;
                                float _31223 = (_31197 || (_31192 == 0.0f)) ? 0.0f : _31220;
                                _32467 = asuint(mad(float(_30733 & 255u), _31223, mad(float(_30735 & 255u), _31208, mad(float(_30740 & 255u), _31204, ((_30748 == 0.0f) || _31211) ? 0.0f : _31209))));
                                _32468 = 0u;
                                _32469 = asuint(mad((_30743 == 0.0f) ? 0.0f : _30754, _31223, mad((_30746 == 0.0f) ? 0.0f : _30764, _31208, mad((_30731 == 0.0f) ? 0.0f : _30761, _31204, ((_30751 == 0.0f) || _31211) ? 0.0f : _31214))));
                            }
                            else
                            {
                                _32467 = 1065353216u;
                                _32468 = 4294967295u;
                                _32469 = _23733;
                            }
                            _31230 = _32467;
                            _31231 = _32468;
                            _31232 = _32469;
                        }
                        bool _31233 = 4294967295u == _31231;
                        precise float _31236 = 1.0f / abs(_30501);
                        precise float _31239 = (-0.0f) - _16812;
                        _31253 = _31230;
                        _31254 = (0u != (_31233 ? ((_31233 && (abs(asfloat(_31233 ? asuint(mad(_31239, asfloat(_31233 ? asuint(_31236) : _31231), 1.0f)) : _31231)) >= asfloat(_24014))) ? uint(_31233) : 0u) : 0u)) ? 4294967295u : 0u;
                        _31255 = _31232;
                    }
                    uint _31345;
                    uint _31346;
                    if (4294967295u == _31254)
                    {
                        precise float _31257 = 1.0f / _16812;
                        float _31258 = asfloat(_23976);
                        precise float _31259 = 0.25f * _31258;
                        bool _31260 = _31258 == 0.0f;
                        precise float _31264 = 1.0f / abs(asfloat(_23967));
                        float _31265 = asfloat(_23733);
                        precise float _31269 = 1.0f / abs(asfloat(_23990));
                        precise float _31271 = (-0.0f) - abs(_30501);
                        float _31273 = asfloat(_23996);
                        precise float _31277 = 1.0f / abs(asfloat(_23986));
                        bool _31280 = 0.02500000037252902984619140625f > abs(mad(_31271, _31257, 1.0f));
                        float _31281 = asfloat(_23960);
                        bool _31286 = 0.02500000037252902984619140625f > abs(mad(_31271, _31264, 1.0f));
                        bool _31289 = 0.02500000037252902984619140625f > abs(mad(_31271, _31269, 1.0f));
                        bool _31293 = 0.02500000037252902984619140625f > abs(mad(_31271, _31277, 1.0f));
                        uint _32465;
                        uint _32466;
                        if (_31280 ? false : (_31286 ? false : (_31289 ? false : (!_31293))))
                        {
                            _32465 = 0u;
                            _32466 = asuint(mad(0.25f, _31281, mad(0.25f, _31273, mad(0.25f, _31265, _31260 ? 0.0f : _31259))));
                        }
                        else
                        {
                            float _31300 = asfloat(_31280 ? 1065353216u : 0u);
                            float _31301 = asfloat(_31286 ? 1065353216u : 0u);
                            precise float _31302 = _31300 + _31301;
                            float _31303 = asfloat(_31293 ? 1065353216u : 0u);
                            float _31304 = asfloat(_31289 ? 1065353216u : 0u);
                            precise float _31305 = _31303 + _31304;
                            precise float _31306 = _31302 + _31305;
                            precise float _31307 = 1.0f / _31306;
                            precise float _31308 = _31307 * _31301;
                            bool _31309 = _31307 == 0.0f;
                            float _31312 = (_31309 || (_31301 == 0.0f)) ? 0.0f : _31308;
                            precise float _31313 = _31307 * _31300;
                            float _31316 = (_31309 || (_31300 == 0.0f)) ? 0.0f : _31313;
                            precise float _31317 = _31307 * _31304;
                            float _31320 = (_31309 || (_31304 == 0.0f)) ? 0.0f : _31317;
                            precise float _31321 = _31307 * _31303;
                            float _31324 = (_31309 || (_31303 == 0.0f)) ? 0.0f : _31321;
                            precise float _31325 = _31258 * _31312;
                            bool _31326 = _31312 == 0.0f;
                            float _31329 = asfloat(_24004);
                            precise float _31330 = _31329 * _31312;
                            _32465 = asuint(mad(asfloat(_23999), _31324, mad(asfloat(_24000), _31320, mad(asfloat(_23994), _31316, ((_31329 == 0.0f) || _31326) ? 0.0f : _31330))));
                            _32466 = asuint(mad(_31281, _31324, mad(_31273, _31320, mad(_31265, _31316, (_31260 || _31326) ? 0.0f : _31325))));
                        }
                        _31345 = _32465;
                        _31346 = _32466;
                    }
                    else
                    {
                        _31345 = _31253;
                        _31346 = _31255;
                    }
                    uint _31349 = (0.000244140625f <= asfloat(_31346)) ? _31346 : 0u;
                    float _31355 = asfloat(_31349);
                    uint _31370;
                    uint _31371;
                    uint _31372;
                    if (countbits(WaveActiveBallot(!(asfloat(WaveReadLaneAt(_31349, firstbitlow(WaveActiveBallot(true).x))) == _31355)).x) != 0u)
                    {
                        _31370 = 0u;
                        _31371 = 0u;
                        _31372 = 0u;
                    }
                    else
                    {
                        _31370 = _30438;
                        _31371 = ((0u != _30439) && (0.0f == _31355)) ? 128u : 0u;
                        _31372 = ((0u != _30440) && (1.0f == _31355)) ? 32u : 0u;
                    }
                    precise float _31375 = 0.5f + asfloat(_31345);
                    uint _31384 = uint(_31375);
                    heap_RWTexture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((_24700 >> 2u) * 4 + 0))), NULL_SLOT))[uint2(_16266, _16265)] = asfloat((((15u < _31384) ? 15u : _31384) << 8u) | uint(mad(255.0f, sqrt(_31355), 0.5f))).xxxx;
                    uint _31411;
                    if (_23945)
                    {
                        _31411 = 0u;
                    }
                    else
                    {
                        bool _31398 = !(!(0.0f <= _23763));
                        uint _32464;
                        if (countbits(WaveActiveBallot(_31398).x) != 0u)
                        {
                            _32464 = (((countbits(WaveActiveBallot(_23739 ? false : _31398).x) != 0u) ? 0u : 1u) != 0u) ? 16u : 0u;
                        }
                        else
                        {
                            _32464 = 0u;
                        }
                        _31411 = _32464;
                    }
                    float _31433 = asfloat(_24756);
                    precise float _31434 = 0.02083333395421504974365234375f * _31433;
                    heap_RWTexture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((_114 >> 2u) * 4 + 0))), NULL_SLOT))[uint2(_131, _134)] = asfloat(((_31371 | (_23945 ? 2u : 0u)) | _31372) | _31411).xxxx;
                    bool _31441 = _31370 != 0u;
                    float _31444 = asfloat(_31441 ? 0u : asuint((_31433 == 0.0f) ? 0.0f : _31434));
                    heap_RWTexture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((min((((_105 + 288u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0))), NULL_SLOT))[uint2(_131, _134)] = float4(_31444, asfloat(_31441 ? 0u : 1065353216u), _31444, _31444);
                }
                _33059 = _33058;
            }
            _32379 = _33059;
        }
        else
        {
            _32379 = _33054;
        }
        if (_32379)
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
