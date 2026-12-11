// d50c03da6d935d87, compute: RTShadowTrace32TemporalHQ_OneOver8RPP.
//
// The layer's translation of the console program, its walks left in, turned into HLSL
// (bindings restored as the translation makes them), with these changes, each marked where it is:
// - each walk of the console's ray-tracing structure (`// site N`) is a host ray query of the structure view
//   the walk reads (d50c03da6d935d87.compute.views); the root load before it (header +48) is the constant 1, so the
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
// | 0 | near | 0x1da8 | 0x2c58 | scene0 | const | _3783 (v55) | asfloat(1166016512u) | 65535u > v50 (0x2b7c) | _7164 v46 BaryJ _7165 v48 BaryI _7166 v50 count _7167 v51 Hit _7168 v52 Instance _7169 v54 CommittedTOrEntry _7170 v56 HitKind _7171 scratch _7172 scratch _7173 scratch | Contribution, Base, Geometry |
// | 1 | near | 0x2e48 | 0x3cd0 | scene0 | const | _3783 (v55) | asfloat(1166016512u) | 65535u > v50 (0x3bfc) | _10803 v46 BaryJ _10804 v48 BaryI _10805 v50 count _10806 v51 Hit _10807 v52 Instance _10808 v58 CommittedTOrEntry _10809 scratch _10810 scratch _10811 scratch _10812 scratch _10813 scratch | none |
// | 2 | far | 0x3dc8 | 0x4cc0 | scene1 | _10844 (v42) | _3788 (v47) | asfloat(1166016512u) | 65535u > v50 (0x4bec) | _48389 v46 BaryJ _48391 v48 BaryI _48393 v50 count _48395 v51 Hit _48397 v52 Instance _48399 v54 CommittedTOrEntry _48401 scratch _48403 scratch _48405 scratch _48407 scratch | Contribution, Base, Geometry, Base, Primitive |
// | 3 | near | 0xb528 | 0xc3e8 | scene0 | const | _26312 (v45) | asfloat(1166016512u) | 65535u > v40 (0xc304) | _29665 v36 BaryI _29666 v37 BaryJ _29667 v40 count _29668 v41 Hit _29669 v42 Instance _29670 v44 CommittedTOrEntry _29671 v46 HitKind _29672 scratch _29673 scratch | Contribution, Base, Geometry |
// | 4 | near | 0xc5d8 | 0xd460 | scene0 | const | _26312 (v45) | asfloat(1166016512u) | 65535u > v40 (0xd38c) | _33295 v36 BaryI _33296 v37 BaryJ _33297 v40 count _33298 v41 Hit _33299 v42 Instance _33300 v46 CommittedTOrEntry _33301 scratch _33302 scratch _33303 scratch _33304 scratch | none |
// | 5 | far | 0xd558 | 0xe460 | scene1 | _33332 (v32) | _26332 (v38) | asfloat(1166016512u) | 65535u > v40 (0xe38c) | _47811 v36 BaryI _47813 v37 BaryJ _47815 v40 count _47817 v41 Hit _47819 v42 Instance _47821 v44 CommittedTOrEntry _47823 scratch _47825 scratch _47827 scratch | Contribution, Base, Geometry, Base, Primitive |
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
static bool _47496;

static const uint _72[60] = { 0u, 0u, 0u, 2u, 1u, 1u, 1u, 3u, 0u, 1u, 0u, 3u, 1u, 0u, 1u, 2u, 3212902400u, 3214868480u, 3214868480u, 3214868480u, 3214868480u, 3214868480u, 3214868480u, 3214868480u, 3214868480u, 3214868480u, 3214868480u, 3214868480u, 3214868480u, 3214868480u, 3214868480u, 3214868480u, 3214868480u, 3214868480u, 3214868480u, 3214868480u, 3214868480u, 3214868480u, 3214868480u, 3214868480u, 3214868480u, 3214868480u, 3214868480u, 3214868480u, 3214868480u, 3214868480u, 3214868480u, 3214868480u, 3214868480u, 3214868480u, 3214868480u, 3214868480u, 3214868480u, 3214868480u, 3214868480u, 3214868480u, 3214868480u, 3214868480u, 3214868480u, 3214868480u };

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

// The host top levels of the structure views (d50c03da6d935d87.compute.views).
RaytracingAccelerationStructure scene0 : register(t248, space1); // table at root parameter 1, dword 16 (+0x40): sites 0, 1, 3, 4
RaytracingAccelerationStructure scene1 : register(t249, space1); // table at root parameter 1, dword 8 (+0x20): sites 2, 5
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

// The candidate body of site 0 (console C 0x2804 .. J 0x2a3c): the walk's, as the translation has it,
// with what it reads of the walk from the query (header). Arguments: a0 _164, a1 _1992, a2 _3729, a3 _1990, a4 _3728, a5 _2002, a6 _3730, a7 _64.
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

// The candidate body of site 1 (console C 0x38a0 .. J 0x3acc): the walk's, as the translation has it,
// with what it reads of the walk from the query (header). Arguments: a0 _7332, a1 _1992, a2 _7376, a3 _1990, a4 _7415, a5 _164, a6 _2002, a7 _7373, a8 _64.
bool site1_commits(float cand_t, uint cand_instance_id, uint cand_contribution, uint cand_geometry, uint a0, float a1, float a2, float a3, float a4, uint a5, float a6, float a7, SamplerState a8)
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
        float b21 = mad(cand_t, a1, a2);
        float b22 = mad(cand_t, a3, a4);
        uint b23 = (b12 * 116u) + 84u;
        uint b24 = b23 + b20;
        uint b25 = asuint(asfloat(cand_instance_id));
        uint b26 = ((b25 >> 10u) & 8191u) * 68u;
        uint b27 = b26 + 48u;
        uint b28 = asuint(asfloat(table_lists.Load<uint>((min((((a5 + 32u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
        uint b29 = min(b28, NULL_SLOT);
        uint b30 = asuint(asfloat(view_shifts.Load<uint>((min((min(b28, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
        uint b31 = b26 + 60u;
        uint b32 = b27 + b30;
        uint b33 = b31 + b30;
        float b34 = mad(cand_t, a6, a7);
        uint b35 = ((asuint(asfloat(heap_ByteAddressBuffer(b29).Load<uint>((min(((b33 < b30) ? b31 : b33), 2147483584u) >> 2u) * 4 + 0))) >> 16u) + (1023u & b25)) << 5u;
        uint b36 = asuint(asfloat(table_lists.Load<uint>((min((((a5 + 672u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
        uint b37 = min(b36, NULL_SLOT);
        uint b38 = asuint(asfloat(view_shifts.Load<uint>((min((min(b36, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
        uint b39 = b35 + b38;
        uint b40 = b35 + 4u;
        uint b41 = b40 + b38;
        uint b42 = b35 + 8u;
        uint b43 = b42 + b38;
        uint b44 = b35 + 12u;
        uint b45 = b44 + b38;
        uint b46 = b35 + 16u;
        uint b47 = b46 + b38;
        uint b48 = b35 + 20u;
        uint b49 = b48 + b38;
        uint b50 = b35 + 24u;
        uint b51 = b50 + b38;
        uint b52 = b35 + 28u;
        uint b53 = b52 + b38;
        float4 b54 = heap_Texture2D_float4(NonUniformResourceIndex(min(min(((asuint(asfloat(heap_ByteAddressBuffer(b29).Load<uint>((min(((b32 < b30) ? b27 : b32), 2147483584u) >> 2u) * 4 + 0))) << 5u) >> 5u), TITLE_LIMIT), NULL_SLOT))).SampleLevel(a8, float2(mad(asfloat(heap_ByteAddressBuffer(b37).Load<uint>((min(((b39 < b38) ? b35 : b39), 2147483584u) >> 2u) * 4 + 0)), b22, mad(asfloat(heap_ByteAddressBuffer(b37).Load<uint>((min(((b41 < b38) ? b40 : b41), 2147483584u) >> 2u) * 4 + 0)), b21, mad(asfloat(heap_ByteAddressBuffer(b37).Load<uint>((min(((b43 < b38) ? b42 : b43), 2147483584u) >> 2u) * 4 + 0)), b34, asfloat(heap_ByteAddressBuffer(b37).Load<uint>((min(((b45 < b38) ? b44 : b45), 2147483584u) >> 2u) * 4 + 0))))), mad(asfloat(heap_ByteAddressBuffer(b37).Load<uint>((min(((b47 < b38) ? b46 : b47), 2147483584u) >> 2u) * 4 + 0)), b22, mad(asfloat(heap_ByteAddressBuffer(b37).Load<uint>((min(((b49 < b38) ? b48 : b49), 2147483584u) >> 2u) * 4 + 0)), b21, mad(asfloat(heap_ByteAddressBuffer(b37).Load<uint>((min(((b51 < b38) ? b50 : b51), 2147483584u) >> 2u) * 4 + 0)), b34, asfloat(heap_ByteAddressBuffer(b37).Load<uint>((min(((b53 < b38) ? b52 : b53), 2147483584u) >> 2u) * 4 + 0)))))), 0.0f);
        uint b55 = asuint(b54.x);
        uint b65 = asuint(b54.y);
        uint b75 = ((uint(asuint16(float16_t(asfloat(b55)))) | (uint(asuint16(float16_t(asfloat(b65)))) << 16u)) >> 16u) & 65535u;
        b17 = (true && (true && (true && (spvUnpackHalf2x16(b75).x >= asfloat(heap_ByteAddressBuffer(b19).Load<uint>((min(((b24 < b20) ? b23 : b24), 2147483584u) >> 2u) * 4 + 0)))))) ? 4294967295u : 0u;
    }
    return 4294967295u == b17;
}

// The candidate body of site 2 (console C 0x4880 .. J 0x4abc): the walk's, as the translation has it,
// with what it reads of the walk from the query (header). Arguments: a0 _164, a1 _1992, a2 _3729, a3 _1990, a4 _3728, a5 _2002, a6 _3730, a7 _64.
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

// The candidate body of site 3 (console C 0xbf8c .. J 0xc1c4): the walk's, as the translation has it,
// with what it reads of the walk from the query (header). Arguments: a0 _164, a1 _24553, a2 _26283, a3 _24562, a4 _26282, a5 _24551, a6 _26281, a7 _64.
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
        float b22 = mad(cand_t, a1, asfloat(a2));
        float b23 = mad(cand_t, a3, asfloat(a4));
        uint b24 = (b13 * 116u) + 84u;
        uint b25 = b24 + b21;
        uint b26 = asuint(asfloat(cand_instance_id));
        float b27 = mad(cand_t, a5, asfloat(a6));
        uint b28 = ((b26 >> 10u) & 8191u) * 68u;
        uint b29 = b28 + 48u;
        uint b30 = asuint(asfloat(table_lists.Load<uint>((min((((a0 + 32u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
        uint b31 = min(b30, NULL_SLOT);
        uint b32 = asuint(asfloat(view_shifts.Load<uint>((min((min(b30, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
        uint b33 = b28 + 60u;
        uint b34 = b29 + b32;
        uint b35 = b33 + b32;
        uint b36 = ((asuint(asfloat(heap_ByteAddressBuffer(b31).Load<uint>((min(((b35 < b32) ? b33 : b35), 2147483584u) >> 2u) * 4 + 0))) >> 16u) + (1023u & b26)) << 5u;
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
        float4 b55 = heap_Texture2D_float4(NonUniformResourceIndex(min(min(((asuint(asfloat(heap_ByteAddressBuffer(b31).Load<uint>((min(((b34 < b32) ? b29 : b34), 2147483584u) >> 2u) * 4 + 0))) << 5u) >> 5u), TITLE_LIMIT), NULL_SLOT))).SampleLevel(a7, float2(mad(asfloat(heap_ByteAddressBuffer(b38).Load<uint>((min(((b40 < b39) ? b36 : b40), 2147483584u) >> 2u) * 4 + 0)), b27, mad(asfloat(heap_ByteAddressBuffer(b38).Load<uint>((min(((b42 < b39) ? b41 : b42), 2147483584u) >> 2u) * 4 + 0)), b23, mad(asfloat(heap_ByteAddressBuffer(b38).Load<uint>((min(((b44 < b39) ? b43 : b44), 2147483584u) >> 2u) * 4 + 0)), b22, asfloat(heap_ByteAddressBuffer(b38).Load<uint>((min(((b46 < b39) ? b45 : b46), 2147483584u) >> 2u) * 4 + 0))))), mad(asfloat(heap_ByteAddressBuffer(b38).Load<uint>((min(((b48 < b39) ? b47 : b48), 2147483584u) >> 2u) * 4 + 0)), b27, mad(asfloat(heap_ByteAddressBuffer(b38).Load<uint>((min(((b50 < b39) ? b49 : b50), 2147483584u) >> 2u) * 4 + 0)), b23, mad(asfloat(heap_ByteAddressBuffer(b38).Load<uint>((min(((b52 < b39) ? b51 : b52), 2147483584u) >> 2u) * 4 + 0)), b22, asfloat(heap_ByteAddressBuffer(b38).Load<uint>((min(((b54 < b39) ? b53 : b54), 2147483584u) >> 2u) * 4 + 0)))))), 0.0f);
        uint b56 = asuint(b55.x);
        uint b66 = asuint(b55.y);
        uint b76 = ((uint(asuint16(float16_t(asfloat(b56)))) | (uint(asuint16(float16_t(asfloat(b66)))) << 16u)) >> 16u) & 65535u;
        b18 = (true && (true && (true && (spvUnpackHalf2x16(b76).x >= asfloat(heap_ByteAddressBuffer(b20).Load<uint>((min(((b25 < b21) ? b24 : b25), 2147483584u) >> 2u) * 4 + 0)))))) ? 4294967295u : 0u;
    }
    return 4294967295u == b18;
}

// The candidate body of site 4 (console C 0xd030 .. J 0xd25c): the walk's, as the translation has it,
// with what it reads of the walk from the query (header). Arguments: a0 _29831, a1 _24553, a2 _29872, a3 _24562, a4 _29875, a5 _24551, a6 _29914, a7 _164, a8 _64.
bool site4_commits(float cand_t, uint cand_instance_id, uint cand_contribution, uint cand_geometry, uint a0, float a1, float a2, float a3, float a4, float a5, float a6, uint a7, SamplerState a8)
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
        float b21 = mad(cand_t, a1, a2);
        float b22 = mad(cand_t, a3, a4);
        uint b23 = (b12 * 116u) + 84u;
        uint b24 = b23 + b20;
        uint b25 = asuint(asfloat(cand_instance_id));
        float b26 = mad(cand_t, a5, a6);
        uint b27 = ((b25 >> 10u) & 8191u) * 68u;
        uint b28 = b27 + 48u;
        uint b29 = asuint(asfloat(table_lists.Load<uint>((min((((a7 + 32u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
        uint b30 = min(b29, NULL_SLOT);
        uint b31 = asuint(asfloat(view_shifts.Load<uint>((min((min(b29, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
        uint b32 = b27 + 60u;
        uint b33 = b28 + b31;
        uint b34 = b32 + b31;
        uint b35 = ((asuint(asfloat(heap_ByteAddressBuffer(b30).Load<uint>((min(((b34 < b31) ? b32 : b34), 2147483584u) >> 2u) * 4 + 0))) >> 16u) + (1023u & b25)) << 5u;
        uint b36 = asuint(asfloat(table_lists.Load<uint>((min((((a7 + 672u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
        uint b37 = min(b36, NULL_SLOT);
        uint b38 = asuint(asfloat(view_shifts.Load<uint>((min((min(b36, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
        uint b39 = b35 + b38;
        uint b40 = b35 + 4u;
        uint b41 = b40 + b38;
        uint b42 = b35 + 8u;
        uint b43 = b42 + b38;
        uint b44 = b35 + 12u;
        uint b45 = b44 + b38;
        uint b46 = b35 + 16u;
        uint b47 = b46 + b38;
        uint b48 = b35 + 20u;
        uint b49 = b48 + b38;
        uint b50 = b35 + 24u;
        uint b51 = b50 + b38;
        uint b52 = b35 + 28u;
        uint b53 = b52 + b38;
        float4 b54 = heap_Texture2D_float4(NonUniformResourceIndex(min(min(((asuint(asfloat(heap_ByteAddressBuffer(b30).Load<uint>((min(((b33 < b31) ? b28 : b33), 2147483584u) >> 2u) * 4 + 0))) << 5u) >> 5u), TITLE_LIMIT), NULL_SLOT))).SampleLevel(a8, float2(mad(asfloat(heap_ByteAddressBuffer(b37).Load<uint>((min(((b39 < b38) ? b35 : b39), 2147483584u) >> 2u) * 4 + 0)), b26, mad(asfloat(heap_ByteAddressBuffer(b37).Load<uint>((min(((b41 < b38) ? b40 : b41), 2147483584u) >> 2u) * 4 + 0)), b22, mad(asfloat(heap_ByteAddressBuffer(b37).Load<uint>((min(((b43 < b38) ? b42 : b43), 2147483584u) >> 2u) * 4 + 0)), b21, asfloat(heap_ByteAddressBuffer(b37).Load<uint>((min(((b45 < b38) ? b44 : b45), 2147483584u) >> 2u) * 4 + 0))))), mad(asfloat(heap_ByteAddressBuffer(b37).Load<uint>((min(((b47 < b38) ? b46 : b47), 2147483584u) >> 2u) * 4 + 0)), b26, mad(asfloat(heap_ByteAddressBuffer(b37).Load<uint>((min(((b49 < b38) ? b48 : b49), 2147483584u) >> 2u) * 4 + 0)), b22, mad(asfloat(heap_ByteAddressBuffer(b37).Load<uint>((min(((b51 < b38) ? b50 : b51), 2147483584u) >> 2u) * 4 + 0)), b21, asfloat(heap_ByteAddressBuffer(b37).Load<uint>((min(((b53 < b38) ? b52 : b53), 2147483584u) >> 2u) * 4 + 0)))))), 0.0f);
        uint b55 = asuint(b54.x);
        uint b65 = asuint(b54.y);
        uint b75 = ((uint(asuint16(float16_t(asfloat(b55)))) | (uint(asuint16(float16_t(asfloat(b65)))) << 16u)) >> 16u) & 65535u;
        b17 = (true && (true && (true && (spvUnpackHalf2x16(b75).x >= asfloat(heap_ByteAddressBuffer(b19).Load<uint>((min(((b24 < b20) ? b23 : b24), 2147483584u) >> 2u) * 4 + 0)))))) ? 4294967295u : 0u;
    }
    return 4294967295u == b17;
}

// The candidate body of site 5 (console C 0xe020 .. J 0xe25c): the walk's, as the translation has it,
// with what it reads of the walk from the query (header). Arguments: a0 _164, a1 _24553, a2 _26283, a3 _24562, a4 _26282, a5 _24551, a6 _26281, a7 _64.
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
        float b22 = mad(cand_t, a1, asfloat(a2));
        float b23 = mad(cand_t, a3, asfloat(a4));
        uint b24 = (b13 * 116u) + 84u;
        uint b25 = b24 + b21;
        uint b26 = asuint(asfloat(cand_instance_id));
        float b27 = mad(cand_t, a5, asfloat(a6));
        uint b28 = ((b26 >> 10u) & 8191u) * 68u;
        uint b29 = b28 + 48u;
        uint b30 = asuint(asfloat(table_lists.Load<uint>((min((((a0 + 32u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
        uint b31 = min(b30, NULL_SLOT);
        uint b32 = asuint(asfloat(view_shifts.Load<uint>((min((min(b30, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
        uint b33 = b28 + 60u;
        uint b34 = b29 + b32;
        uint b35 = b33 + b32;
        uint b36 = ((asuint(asfloat(heap_ByteAddressBuffer(b31).Load<uint>((min(((b35 < b32) ? b33 : b35), 2147483584u) >> 2u) * 4 + 0))) >> 16u) + (1023u & b26)) << 5u;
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
        float4 b55 = heap_Texture2D_float4(NonUniformResourceIndex(min(min(((asuint(asfloat(heap_ByteAddressBuffer(b31).Load<uint>((min(((b34 < b32) ? b29 : b34), 2147483584u) >> 2u) * 4 + 0))) << 5u) >> 5u), TITLE_LIMIT), NULL_SLOT))).SampleLevel(a7, float2(mad(asfloat(heap_ByteAddressBuffer(b38).Load<uint>((min(((b40 < b39) ? b36 : b40), 2147483584u) >> 2u) * 4 + 0)), b27, mad(asfloat(heap_ByteAddressBuffer(b38).Load<uint>((min(((b42 < b39) ? b41 : b42), 2147483584u) >> 2u) * 4 + 0)), b23, mad(asfloat(heap_ByteAddressBuffer(b38).Load<uint>((min(((b44 < b39) ? b43 : b44), 2147483584u) >> 2u) * 4 + 0)), b22, asfloat(heap_ByteAddressBuffer(b38).Load<uint>((min(((b46 < b39) ? b45 : b46), 2147483584u) >> 2u) * 4 + 0))))), mad(asfloat(heap_ByteAddressBuffer(b38).Load<uint>((min(((b48 < b39) ? b47 : b48), 2147483584u) >> 2u) * 4 + 0)), b27, mad(asfloat(heap_ByteAddressBuffer(b38).Load<uint>((min(((b50 < b39) ? b49 : b50), 2147483584u) >> 2u) * 4 + 0)), b23, mad(asfloat(heap_ByteAddressBuffer(b38).Load<uint>((min(((b52 < b39) ? b51 : b52), 2147483584u) >> 2u) * 4 + 0)), b22, asfloat(heap_ByteAddressBuffer(b38).Load<uint>((min(((b54 < b39) ? b53 : b54), 2147483584u) >> 2u) * 4 + 0)))))), 0.0f);
        uint b56 = asuint(b55.x);
        uint b66 = asuint(b55.y);
        uint b76 = ((uint(asuint16(float16_t(asfloat(b56)))) | (uint(asuint16(float16_t(asfloat(b66)))) << 16u)) >> 16u) & 65535u;
        b18 = (true && (true && (true && (spvUnpackHalf2x16(b76).x >= asfloat(heap_ByteAddressBuffer(b20).Load<uint>((min(((b25 < b21) ? b24 : b25), 2147483584u) >> 2u) * 4 + 0)))))) ? 4294967295u : 0u;
    }
    return 4294967295u == b18;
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
    uint _232 = ((7u & _228) << 3u) + 78224u;
    uint _235 = (_232 - 78224u) >> 2u;
    uint _241 = _72[(_235 > 59u) ? 59u : _235];
    uint _244 = ((_232 + 4u) - 78224u) >> 2u;
    uint _248 = _72[(_244 > 59u) ? 59u : _244];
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
    uint _273 = _270.z;
    uint _274 = _270.w;
    if (!((0.0f > _256) || ((1.0f <= _256) || ((0.0f > _257) || (1.0f <= _257)))))
    {
        uint _279 = min((((_105 + 192u) >> 5u) << 2u), 2147483584u);
        uint _293 = min((((_164 + 800u) >> 5u) << 2u), 2147483584u);
        uint _306 = asuint(asfloat(table_lists.Load<uint>((_139 >> 2u) * 4 + 0)));
        uint _307 = min(_306, NULL_SLOT);
        uint _316 = asuint(asfloat(view_shifts.Load<uint>((min((min(_306, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
        uint _317 = 4u + _316;
        float _324 = asfloat(heap_ByteAddressBuffer(_307).Load<uint>((min(((_317 < _316) ? 4u : _317), 2147483584u) >> 2u) * 4 + 0));
        uint _325 = 8u + _316;
        float _332 = asfloat(heap_ByteAddressBuffer(_307).Load<uint>((min(((_325 < _316) ? 8u : _325), 2147483584u) >> 2u) * 4 + 0));
        uint _333 = 12u + _316;
        float4 _342 = heap_Texture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((_279 >> 2u) * 4 + 0))), NULL_SLOT)).Load(int3(uint2(_249, _250), 0u));
        float _344 = _342.x;
        uint _348 = asuint(heap_Texture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((_293 >> 2u) * 4 + 0))), NULL_SLOT)).Load(int3(uint2(_249, _250), 0u)).y);
        precise float _349 = asfloat(heap_ByteAddressBuffer(_307).Load<uint>((min(((_333 < _316) ? 12u : _333), 2147483584u) >> 2u) * 4 + 0)) + 1.0f;
        precise float _351 = _349 - _344;
        precise float _356 = 1.0f / _351;
        precise float _361 = _332 * _356;
        bool _362 = _332 == 0.0f;
        float _365 = (_362 || (_356 == 0.0f)) ? 0.0f : _361;
        precise float _368 = (-0.0f) - _365;
        float _370 = ((1u == (3u & _348)) || ((2u == (7u & _348)) || (1u == (1u & (_348 >> 6u))))) ? _368 : _365;
        uint _371 = asuint(_370);
        bool _372 = 0.0f == _344;
        uint _23130;
        uint _23131;
        bool _47483;
        bool _48937;
        if (_372)
        {
            uint _378 = min(asuint(asfloat(table_lists.Load<uint>((_279 >> 2u) * 4 + 0))), NULL_SLOT);
            uint _381 = 4294967294u & _249;
            uint _383 = 1u | _249;
            uint _384 = 4294967294u & _250;
            uint _385 = 1u | _250;
            float4 _386 = heap_Texture2D_float4(_378).Load(int3(uint2(_383, _384), 0u));
            float _388 = _386.x;
            float4 _390 = heap_Texture2D_float4(_378).Load(int3(uint2(_381, _384), 0u));
            float _392 = _390.x;
            float4 _394 = heap_Texture2D_float4(_378).Load(int3(uint2(_381, _385), 0u));
            float _396 = _394.x;
            float4 _398 = heap_Texture2D_float4(_378).Load(int3(uint2(_383, _385), 0u));
            float _400 = _398.x;
            bool _402 = _388 > _392;
            uint _403 = _402 ? asuint(_388) : asuint(_392);
            bool _406 = _396 > asfloat(_403);
            uint _407 = _406 ? asuint(_396) : _403;
            bool _410 = _400 > asfloat(_407);
            uint _411 = _410 ? 3u : (_406 ? 2u : uint(_402));
            uint _415 = (_411 & 1u) | _381;
            uint _416 = (_411 >> 1u) | _384;
            bool _418 = 0.0f == asfloat(_410 ? asuint(_400) : _407);
            uint _430;
            if (_418)
            {
                heap_RWTexture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((_114 >> 2u) * 4 + 0))), NULL_SLOT))[uint2(_131, _134)] = 0.0f.xxxx;
                _430 = 0u;
            }
            else
            {
                _430 = asuint(_349);
            }
            uint _48287;
            uint _48289;
            bool _48936;
            bool _48956;
            if (_418)
            {
                _48287 = 0u;
                _48289 = 0u;
                _48936 = false;
                _48956 = true;
            }
            else
            {
                uint _472 = asuint(heap_Texture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((_293 >> 2u) * 4 + 0))), NULL_SLOT)).Load(int3(uint2(_415, _416), 0u)).y);
                uint _476 = ((7u & (3u + _228)) << 3u) + 78224u;
                uint _477 = ((7u & (5u + _228)) << 3u) + 78224u;
                uint _478 = ((7u & (4294967295u + _228)) << 3u) + 78224u;
                uint _479 = ((7u & (6u + _228)) << 3u) + 78224u;
                uint _480 = ((7u & (1u + _228)) << 3u) + 78224u;
                uint _481 = ((7u & (4u + _228)) << 3u) + 78224u;
                uint _482 = ((7u & (2u + _228)) << 3u) + 78224u;
                uint _487 = asuint(asfloat(table_lists.Load<uint>((_169 >> 2u) * 4 + 0)));
                bool _489 = (_487 >> 31u) != 0u;
                uint _493 = min((_489 ? HEAP_VIEW_SLOT : _487), NULL_SLOT);
                float _500 = asfloat(heap_ByteAddressBuffer(_493).Load<uint>((min(((_489 ? (_487 << 4u) : 0u) + 208u), 2147483584u) >> 2u) * 4 + 0));
                uint _502 = (_480 - 78224u) >> 2u;
                uint _506 = _72[(_502 > 59u) ? 59u : _502];
                uint _509 = ((_480 + 4u) - 78224u) >> 2u;
                uint _513 = _72[(_509 > 59u) ? 59u : _509];
                uint _515 = (_482 - 78224u) >> 2u;
                uint _519 = _72[(_515 > 59u) ? 59u : _515];
                uint _522 = ((_482 + 4u) - 78224u) >> 2u;
                uint _526 = _72[(_522 > 59u) ? 59u : _522];
                uint _528 = (_476 - 78224u) >> 2u;
                uint _532 = _72[(_528 > 59u) ? 59u : _528];
                uint _535 = ((_476 + 4u) - 78224u) >> 2u;
                uint _539 = _72[(_535 > 59u) ? 59u : _535];
                uint _541 = (_481 - 78224u) >> 2u;
                uint _545 = _72[(_541 > 59u) ? 59u : _541];
                uint _548 = ((_481 + 4u) - 78224u) >> 2u;
                uint _552 = _72[(_548 > 59u) ? 59u : _548];
                uint _554 = (_477 - 78224u) >> 2u;
                uint _558 = _72[(_554 > 59u) ? 59u : _554];
                uint _561 = ((_477 + 4u) - 78224u) >> 2u;
                uint _565 = _72[(_561 > 59u) ? 59u : _561];
                uint _567 = (_479 - 78224u) >> 2u;
                uint _571 = _72[(_567 > 59u) ? 59u : _567];
                uint _574 = ((_479 + 4u) - 78224u) >> 2u;
                uint _578 = _72[(_574 > 59u) ? 59u : _574];
                uint _580 = (_478 - 78224u) >> 2u;
                uint _584 = _72[(_580 > 59u) ? 59u : _580];
                uint _587 = ((_478 + 4u) - 78224u) >> 2u;
                uint _591 = _72[(_587 > 59u) ? 59u : _587];
                precise float _593 = asfloat(_430) - heap_Texture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((_279 >> 2u) * 4 + 0))), NULL_SLOT)).Load(int3(uint2(_415, _416), 0u)).x;
                precise float _598 = 1.0f / _593;
                float _602 = float(_416);
                float _603 = float(_415);
                precise float _606 = 0.5f + _602;
                precise float _607 = _332 * _598;
                float _610 = (_362 || (_598 == 0.0f)) ? 0.0f : _607;
                precise float _611 = _223 * _606;
                float _615 = ((_223 == 0.0f) || (_606 == 0.0f)) ? 0.0f : _611;
                precise float _618 = (-0.0f) - _610;
                float _619 = ((1u == (3u & _472)) || ((2u == (7u & _472)) || (1u == (1u & (_472 >> 6u))))) ? _618 : _610;
                uint _620 = asuint(_619);
                precise float _621 = 0.5f + _603;
                uint _623 = _513 + _158;
                uint _624 = _526 + _158;
                float _625 = abs(_619);
                precise float _626 = _625 + _625;
                precise float _627 = _214 * _621;
                float _631 = ((_214 == 0.0f) || (_621 == 0.0f)) ? 0.0f : _627;
                bool _632 = 0.0f > _619;
                uint _633 = _578 + _158;
                uint _634 = _591 + _158;
                uint _635 = _565 + _158;
                uint _636 = _584 + _157;
                uint _637 = _571 + _157;
                uint _638 = _558 + _157;
                uint _639 = _552 + _158;
                uint _640 = _545 + _157;
                uint _641 = _539 + _158;
                uint _642 = _532 + _157;
                uint _643 = _519 + _157;
                uint _644 = _506 + _157;
                precise float _645 = _500 * _626;
                bool _647 = _626 == 0.0f;
                float _649 = ((_500 == 0.0f) || _647) ? 0.0f : _645;
                uint _650 = 2147483647u & _620;
                uint _1027;
                if (_632)
                {
                    float4 _665 = heap_Texture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((min((((_105 + 256u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0))), NULL_SLOT)).Load(int3(uint2(_415, _416), 0u));
                    float _669 = mad(_223, _665.y, _615);
                    uint _670 = asuint(_669);
                    float _671 = mad(_214, _665.x, _631);
                    uint _672 = asuint(_671);
                    float _676 = mad(_671, 2.0f, -1.0f);
                    bool _678 = abs(mad(_669, 2.0f, -1.0f)) < 1.0f;
                    bool _680 = abs(_676) < 1.0f;
                    precise float _681 = _669 + _669;
                    uint _1020;
                    if (_678 ? (!_680) : true)
                    {
                        _1020 = 0u;
                    }
                    else
                    {
                        uint _692 = asuint(asfloat(table_lists.Load<uint>((min(((_105 >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                        uint _693 = min(_692, NULL_SLOT);
                        uint _702 = asuint(asfloat(view_shifts.Load<uint>((min((min(_692, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                        precise float _716 = 1.0f - _681;
                        float _717 = mad(_615, -2.0f, 1.0f);
                        uint _721 = WaveGetLaneIndex() & 4294967292u;
                        float _731 = asfloat(QuadReadLaneAt(_672, 0u));
                        float _732 = asfloat(QuadReadLaneAt(_670, 0u));
                        precise float _737 = asfloat(QuadReadLaneAt(_672, 1u)) - _731;
                        precise float _738 = asfloat(QuadReadLaneAt(_672, 2u)) - _731;
                        precise float _739 = asfloat(QuadReadLaneAt(_670, 1u)) - _732;
                        precise float _740 = asfloat(QuadReadLaneAt(_670, 2u)) - _732;
                        uint _753 = asuint(asfloat(table_lists.Load<uint>((_169 >> 2u) * 4 + 0)));
                        bool _755 = (_753 >> 31u) != 0u;
                        uint _758 = _755 ? (_753 << 4u) : 0u;
                        uint _759 = min((_755 ? HEAP_VIEW_SLOT : _753), NULL_SLOT);
                        uint _762 = min(_758, 2147483584u) >> 2u;
                        float3 _773 = asfloat(uint3(heap_ByteAddressBuffer(_759).Load<uint>(_762 * 4 + 0), heap_ByteAddressBuffer(_759).Load<uint>((_762 + 1u) * 4 + 0), heap_ByteAddressBuffer(_759).Load<uint>((_762 + 2u) * 4 + 0)));
                        uint _780 = min((_758 + 16u), 2147483584u) >> 2u;
                        float3 _790 = asfloat(uint3(heap_ByteAddressBuffer(_759).Load<uint>(_780 * 4 + 0), heap_ByteAddressBuffer(_759).Load<uint>((_780 + 1u) * 4 + 0), heap_ByteAddressBuffer(_759).Load<uint>((_780 + 2u) * 4 + 0)));
                        uint _797 = min((_758 + 32u), 2147483584u) >> 2u;
                        float3 _807 = asfloat(uint3(heap_ByteAddressBuffer(_759).Load<uint>(_797 * 4 + 0), heap_ByteAddressBuffer(_759).Load<uint>((_797 + 1u) * 4 + 0), heap_ByteAddressBuffer(_759).Load<uint>((_797 + 2u) * 4 + 0)));
                        uint _814 = min((_758 + 48u), 2147483584u) >> 2u;
                        float3 _824 = asfloat(uint3(heap_ByteAddressBuffer(_759).Load<uint>(_814 * 4 + 0), heap_ByteAddressBuffer(_759).Load<uint>((_814 + 1u) * 4 + 0), heap_ByteAddressBuffer(_759).Load<uint>((_814 + 2u) * 4 + 0)));
                        uint _832 = asuint(asfloat(table_lists.Load<uint>((_139 >> 2u) * 4 + 0)));
                        uint _833 = min(_832, NULL_SLOT);
                        uint _842 = asuint(asfloat(view_shifts.Load<uint>((min((min(_832, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                        uint _843 = 16u + _842;
                        uint _851 = 20u + _842;
                        uint _860 = 24u + _842;
                        uint _869 = 28u + _842;
                        uint _878 = 32u + _842;
                        uint _886 = 36u + _842;
                        uint _895 = 40u + _842;
                        uint _904 = 44u + _842;
                        uint _913 = 48u + _842;
                        float _921 = mad(_631, 2.0f, -1.0f);
                        float _927 = mad(_790.x, _676, mad(_790.y, _716, _790.z));
                        uint _928 = 272u + _702;
                        uint _937 = 276u + _702;
                        float _945 = asfloat(heap_ByteAddressBuffer(_693).Load<uint>((min(((_937 < _702) ? 276u : _937), 2147483584u) >> 2u) * 4 + 0));
                        uint _946 = 280u + _702;
                        float _956 = mad(_773.x, _676, mad(_773.y, _716, _773.z));
                        float _958 = mad(_807.x, _676, mad(_807.y, _716, _807.z));
                        float _961 = abs(heap_Texture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((min((((_105 + 224u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0))), NULL_SLOT)).SampleGrad(_61, float2(_671, _669), float2(_737, _739), float2(_738, _740)).x);
                        precise float _962 = _927 * _961;
                        bool _964 = _961 == 0.0f;
                        precise float _967 = _956 * _961;
                        precise float _971 = _958 * _961;
                        float _975 = asfloat(_650);
                        precise float _976 = (-0.0f) - (((_927 == 0.0f) || _964) ? 0.0f : _962);
                        precise float _978 = (-0.0f) - (((_956 == 0.0f) || _964) ? 0.0f : _967);
                        precise float _980 = (-0.0f) - (((_958 == 0.0f) || _964) ? 0.0f : _971);
                        precise float _982 = _824.y + mad(mad(asfloat(heap_ByteAddressBuffer(_833).Load<uint>((min(((_869 < _842) ? 28u : _869), 2147483584u) >> 2u) * 4 + 0)), _921, mad(_717, asfloat(heap_ByteAddressBuffer(_833).Load<uint>((min(((_878 < _842) ? 32u : _878), 2147483584u) >> 2u) * 4 + 0)), asfloat(heap_ByteAddressBuffer(_833).Load<uint>((min(((_886 < _842) ? 36u : _886), 2147483584u) >> 2u) * 4 + 0)))), _975, _976);
                        precise float _983 = _824.x + mad(mad(asfloat(heap_ByteAddressBuffer(_833).Load<uint>((min(((_843 < _842) ? 16u : _843), 2147483584u) >> 2u) * 4 + 0)), _921, mad(_717, asfloat(heap_ByteAddressBuffer(_833).Load<uint>((min(((_851 < _842) ? 20u : _851), 2147483584u) >> 2u) * 4 + 0)), asfloat(heap_ByteAddressBuffer(_833).Load<uint>((min(((_860 < _842) ? 24u : _860), 2147483584u) >> 2u) * 4 + 0)))), _975, _978);
                        precise float _984 = _824.z + mad(mad(asfloat(heap_ByteAddressBuffer(_833).Load<uint>((min(((_895 < _842) ? 40u : _895), 2147483584u) >> 2u) * 4 + 0)), _921, mad(_717, asfloat(heap_ByteAddressBuffer(_833).Load<uint>((min(((_904 < _842) ? 44u : _904), 2147483584u) >> 2u) * 4 + 0)), asfloat(heap_ByteAddressBuffer(_833).Load<uint>((min(((_913 < _842) ? 48u : _913), 2147483584u) >> 2u) * 4 + 0)))), _975, _980);
                        precise float _985 = _945 * _982;
                        bool _987 = _982 == 0.0f;
                        precise float _990 = _982 * _982;
                        precise float _992 = (-0.0f) - asfloat(heap_ByteAddressBuffer(_693).Load<uint>((min(((_928 < _702) ? 272u : _928), 2147483584u) >> 2u) * 4 + 0));
                        precise float _993 = (-0.0f) - (((_945 == 0.0f) || _987) ? 0.0f : _985);
                        precise float _996 = 1.0f / _205;
                        precise float _997 = (-0.0f) - _984;
                        float _998 = mad(_997, asfloat(heap_ByteAddressBuffer(_693).Load<uint>((min(((_946 < _702) ? 280u : _946), 2147483584u) >> 2u) * 4 + 0)), mad(_983, _992, _993));
                        precise float _1000 = _324 * _626;
                        float _1003 = ((_324 == 0.0f) || _647) ? 0.0f : _1000;
                        precise float _1004 = (-0.0f) - _998;
                        precise float _1006 = _1003 * _996;
                        float _1010 = ((_1003 == 0.0f) || (_996 == 0.0f)) ? 0.0f : _1006;
                        precise float _1012 = 3.0f * _1010;
                        _1020 = (_678 && (_680 && (sqrt(mad(_1004, _998, mad(_984, _984, mad(_983, _983, _987 ? 0.0f : _990)))) > ((_1010 == 0.0f) ? 0.0f : _1012)))) ? 4294967295u : 0u;
                    }
                    _1027 = uint(countbits(WaveActiveBallot(4294967295u == _1020).x) > 16u);
                }
                else
                {
                    _1027 = 0u;
                }
                uint _1032 = min((((_164 + 1664u) >> 5u) << 2u), 2147483584u);
                uint _1044 = min((((_164 + 320u) >> 5u) << 2u), 2147483584u);
                uint _1049 = asuint(asfloat(table_lists.Load<uint>((_1044 >> 2u) * 4 + 0)));
                uint _1050 = min(_1049, NULL_SLOT);
                uint _1059 = asuint(asfloat(view_shifts.Load<uint>((min((min(_1049, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                uint _1077 = asuint(asfloat(table_lists.Load<uint>((_139 >> 2u) * 4 + 0)));
                uint _1078 = min(_1077, NULL_SLOT);
                uint _1087 = asuint(asfloat(view_shifts.Load<uint>((min((min(_1077, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                uint _1088 = 8u + _1087;
                float _1095 = asfloat(heap_ByteAddressBuffer(_1078).Load<uint>((min(((_1088 < _1087) ? 8u : _1088), 2147483584u) >> 2u) * 4 + 0));
                uint _1096 = 12u + _1087;
                uint _1104 = 16u + _1087;
                float _1111 = asfloat(heap_ByteAddressBuffer(_1078).Load<uint>((min(((_1104 < _1087) ? 16u : _1104), 2147483584u) >> 2u) * 4 + 0));
                uint _1112 = 20u + _1087;
                float _1119 = asfloat(heap_ByteAddressBuffer(_1078).Load<uint>((min(((_1112 < _1087) ? 20u : _1112), 2147483584u) >> 2u) * 4 + 0));
                uint _1120 = 24u + _1087;
                float _1127 = asfloat(heap_ByteAddressBuffer(_1078).Load<uint>((min(((_1120 < _1087) ? 24u : _1120), 2147483584u) >> 2u) * 4 + 0));
                uint _1128 = 28u + _1087;
                float _1135 = asfloat(heap_ByteAddressBuffer(_1078).Load<uint>((min(((_1128 < _1087) ? 28u : _1128), 2147483584u) >> 2u) * 4 + 0));
                uint _1136 = 32u + _1087;
                float _1143 = asfloat(heap_ByteAddressBuffer(_1078).Load<uint>((min(((_1136 < _1087) ? 32u : _1136), 2147483584u) >> 2u) * 4 + 0));
                uint _1144 = 36u + _1087;
                float _1151 = asfloat(heap_ByteAddressBuffer(_1078).Load<uint>((min(((_1144 < _1087) ? 36u : _1144), 2147483584u) >> 2u) * 4 + 0));
                uint _1152 = 40u + _1087;
                float _1159 = asfloat(heap_ByteAddressBuffer(_1078).Load<uint>((min(((_1152 < _1087) ? 40u : _1152), 2147483584u) >> 2u) * 4 + 0));
                uint _1160 = 44u + _1087;
                float _1167 = asfloat(heap_ByteAddressBuffer(_1078).Load<uint>((min(((_1160 < _1087) ? 44u : _1160), 2147483584u) >> 2u) * 4 + 0));
                uint _1168 = 48u + _1087;
                float _1175 = asfloat(heap_ByteAddressBuffer(_1078).Load<uint>((min(((_1168 < _1087) ? 48u : _1168), 2147483584u) >> 2u) * 4 + 0));
                float _1176 = mad(_615, -2.0f, 1.0f);
                float _1177 = mad(_631, 2.0f, -1.0f);
                uint _1187 = asuint(asfloat(table_lists.Load<uint>((min((((_105 + 416u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                bool _1189 = (_1187 >> 31u) != 0u;
                uint _1192 = _1189 ? (_1187 << 4u) : 0u;
                uint _1193 = min((_1189 ? HEAP_VIEW_SLOT : _1187), NULL_SLOT);
                float3 _1201 = asfloat(uint3(_189, _189, heap_ByteAddressBuffer(_1193).Load<uint>(((min(_1192, 2147483584u) >> 2u) + 2u) * 4 + 0)));
                float _1202 = _1201.z;
                float4 _1203 = heap_Texture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((_1032 >> 2u) * 4 + 0))), NULL_SLOT)).Load(int3(uint2(_415, _416), 0u));
                float3 _1215 = asfloat(uint3(_189, _189, heap_ByteAddressBuffer(_1193).Load<uint>(((min((_1192 + 16u), 2147483584u) >> 2u) + 2u) * 4 + 0)));
                float _1216 = _1215.z;
                float4 _1217 = heap_Texture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((min((((_164 + 1376u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0))), NULL_SLOT)).Load(int3(uint2(_415, _416), 0u));
                uint _1220 = asuint(_1217.x);
                float3 _1230 = asfloat(uint3(_189, _189, heap_ByteAddressBuffer(_1193).Load<uint>(((min((_1192 + 32u), 2147483584u) >> 2u) + 2u) * 4 + 0)));
                float _1231 = _1230.z;
                float _1234 = mad(_1111, _1177, mad(_1119, _1176, _1127));
                float _1235 = mad(_1135, _1177, mad(_1143, _1176, _1151));
                float _1236 = asfloat(_650);
                precise float _1237 = _1234 * _1236;
                bool _1238 = _1234 == 0.0f;
                bool _1239 = _1236 == 0.0f;
                float _1241 = (_1238 || _1239) ? 0.0f : _1237;
                precise float _1242 = _1235 * _1236;
                bool _1243 = _1235 == 0.0f;
                float _1245 = (_1243 || _1239) ? 0.0f : _1242;
                precise float _1246 = 255.0f * _1203.y;
                precise float _1250 = 255.0f * _1203.z;
                precise float _1253 = 255.0f * _1203.w;
                float _1256 = mad(_1217.x, 2.0f, -1.0f);
                float _1260 = abs(_1256);
                precise float _1261 = 2.879520893096923828125f * _1260;
                float _1264 = (_1260 == 0.0f) ? 0.0f : _1261;
                uint _1266 = (uint((_1203.z == 0.0f) ? 0.0f : _1250) << 8u) | uint((_1203.y == 0.0f) ? 0.0f : _1246);
                float _1275 = mad(0.0004884005174972116947174072265625f, float(4095u & _1266), -1.0f);
                float _1277 = mad(0.0004884005174972116947174072265625f, float((((uint((_1203.w == 0.0f) ? 0.0f : _1253) << 16u) | _1266) >> 12u) & 4095u), -1.0f);
                precise float _1279 = 1.0f - abs(_1275);
                precise float _1282 = _1279 - abs(_1277);
                uint _1283 = asuint(_1282);
                precise float _1284 = (-0.0f) - _1282;
                float _1290 = clamp(((asuint(_1284) & 2147483647u) == 0u) ? _1284 : max(_1284, _1284), 0.0f, 1.0f);
                precise float _1291 = (-0.0f) - _1290;
                precise float _1294 = ((0.0f <= _1277) ? _1291 : _1290) + _1277;
                uint _1295 = asuint(_1294);
                float _1296 = (0.0f <= _1275) ? _1291 : _1290;
                uint _1298 = 308u + _1059;
                float _1306 = asfloat(heap_ByteAddressBuffer(_1050).Load<uint>((min(((_1298 < _1059) ? 308u : _1298), 2147483584u) >> 2u) * 4 + 0));
                precise float _1308 = _1296 + _1275;
                precise float _1309 = _1294 * _1294;
                bool _1310 = _1294 == 0.0f;
                float _1312 = mad(_1159, _1177, mad(_1167, _1176, _1175));
                precise float _1314 = _1312 * _1236;
                bool _1315 = _1312 == 0.0f;
                float _1317 = (_1315 || _1239) ? 0.0f : _1314;
                float _1319 = rsqrt(mad(_1282, _1282, mad(_1308, _1308, _1310 ? 0.0f : _1309)));
                precise float _1320 = _1264 * _1256;
                float _1324 = ((_1264 == 0.0f) || (_1256 == 0.0f)) ? 0.0f : _1320;
                precise float _1325 = _1306 * _1324;
                bool _1326 = _1306 == 0.0f;
                float _1329 = (_1326 || (_1324 == 0.0f)) ? 0.0f : _1325;
                precise float _1331 = _1308 * _1319;
                bool _1333 = _1319 == 0.0f;
                float _1335 = ((_1308 == 0.0f) || _1333) ? 0.0f : _1331;
                uint _1336 = asuint(_1335);
                precise float _1337 = _1294 * _1319;
                float _1339 = (_1310 || _1333) ? 0.0f : _1337;
                uint _1340 = asuint(_1339);
                precise float _1341 = _1319 * _1282;
                float _1344 = (_1333 || (_1282 == 0.0f)) ? 0.0f : _1341;
                uint _1345 = asuint(_1344);
                bool _1346 = !_632;
                precise float _1347 = _1339 * _1235;
                bool _1348 = _1339 == 0.0f;
                precise float _1353 = _1306 * (-0.5f);
                uint _1357 = _1346 ? asuint(_1326 ? 0.0f : _1353) : asuint(_1296);
                precise float _1358 = (-0.0f) - _1234;
                precise float _1360 = (-0.0f) - asfloat(_1346 ? asuint((_1348 || _1243) ? 0.0f : _1347) : _1283);
                precise float _1364 = _1306 * 0.5f;
                uint _1367 = _1346 ? asuint(_1326 ? 0.0f : _1364) : _1283;
                precise float _1368 = (-0.0f) - _1344;
                float _1373 = asfloat(_1346 ? asuint(mad(_1368, _1312, asfloat(_1346 ? asuint(mad(_1335, _1358, _1360)) : _1295))) : _1295);
                precise float _1374 = _1373 * _1329;
                uint _1380 = _1346 ? asuint(((_1373 == 0.0f) || (_1329 == 0.0f)) ? 0.0f : _1374) : _1295;
                float _1381 = abs(_1329);
                float _1382 = asfloat(_1367);
                uint _1385 = asuint(_1381) | _1367;
                float _1392 = asfloat(_1380);
                float _1393 = asfloat(_1357);
                float _1394 = min(_1392, _1393);
                float _1412 = abs(asfloat(_1346 ? asuint(((((_1380 & 2147483647u) > 2139095040u) || ((_1357 & 2147483647u) > 2139095040u)) || ((_1367 & 2147483647u) > 2139095040u)) ? min(_1394, _1382) : max(_1394, min(max(_1392, _1393), _1382))) : _1295));
                precise float _1413 = 1.5f * _1412;
                uint _1433 = asuint(asfloat(table_lists.Load<uint>((min((((_164 + 288u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                uint _1434 = min(_1433, NULL_SLOT);
                uint _1443 = asuint(asfloat(view_shifts.Load<uint>((min((min(_1433, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                uint _1447 = min((_1192 + 528u), 2147483584u) >> 2u;
                float4 _1460 = asfloat(uint4(heap_ByteAddressBuffer(_1193).Load<uint>(_1447 * 4 + 0), heap_ByteAddressBuffer(_1193).Load<uint>((_1447 + 1u) * 4 + 0), heap_ByteAddressBuffer(_1193).Load<uint>((_1447 + 2u) * 4 + 0), heap_ByteAddressBuffer(_1193).Load<uint>((_1447 + 3u) * 4 + 0)));
                float _1461 = _1460.x;
                uint _1468 = min((_1192 + 544u), 2147483584u) >> 2u;
                float4 _1481 = asfloat(uint4(heap_ByteAddressBuffer(_1193).Load<uint>(_1468 * 4 + 0), heap_ByteAddressBuffer(_1193).Load<uint>((_1468 + 1u) * 4 + 0), heap_ByteAddressBuffer(_1193).Load<uint>((_1468 + 2u) * 4 + 0), heap_ByteAddressBuffer(_1193).Load<uint>((_1468 + 3u) * 4 + 0)));
                float _1482 = _1481.x;
                uint _1489 = min((_1192 + 560u), 2147483584u) >> 2u;
                float4 _1502 = asfloat(uint4(heap_ByteAddressBuffer(_1193).Load<uint>(_1489 * 4 + 0), heap_ByteAddressBuffer(_1193).Load<uint>((_1489 + 1u) * 4 + 0), heap_ByteAddressBuffer(_1193).Load<uint>((_1489 + 2u) * 4 + 0), heap_ByteAddressBuffer(_1193).Load<uint>((_1489 + 3u) * 4 + 0)));
                float _1503 = _1502.x;
                uint _1507 = 580u + _1443;
                uint _1516 = 584u + _1443;
                precise float _1525 = _1461 * _1241;
                bool _1527 = _1241 == 0.0f;
                precise float _1530 = _1482 * _1241;
                precise float _1534 = _1503 * _1241;
                precise float _1544 = _1460.w + mad(_1460.z, _1317, mad(_1460.y, _1245, ((_1461 == 0.0f) || _1527) ? 0.0f : _1525));
                precise float _1545 = _1481.w + mad(_1481.z, _1317, mad(_1481.y, _1245, ((_1482 == 0.0f) || _1527) ? 0.0f : _1530));
                precise float _1546 = _1502.w + mad(_1502.z, _1317, mad(_1502.y, _1245, ((_1503 == 0.0f) || _1527) ? 0.0f : _1534));
                float _1547 = mad(_1544, 2.0f, -1.0f);
                float _1549 = mad(_1545, 2.0f, -1.0f);
                uint _1555 = 2147483647u & asuint(_1547);
                uint _1556 = 2147483647u & asuint(_1549);
                uint _1599;
                uint _1600;
                uint _1601;
                uint _1602;
                if ((abs(_1547) <= 1.0f) ? (!(abs(_1549) <= 1.0f)) : true)
                {
                    _1599 = 0u;
                    _1600 = 0u;
                    _1601 = 0u;
                    _1602 = 1065353216u;
                }
                else
                {
                    float4 _1574 = heap_Texture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((min((((_164 + 1248u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0))), NULL_SLOT)).SampleLevel(_62, float2(_1544, _1545), 1.0f);
                    precise float _1591 = (-0.89999997615814208984375f) + ((((_1555 | _1556) & 2147483647u) == 0u) ? asfloat(_1555 & _1556) : max(asfloat(_1555), asfloat(_1556)));
                    precise float _1593 = 10.0f * _1591;
                    _1599 = asuint(_1574.x);
                    _1600 = asuint(_1574.y);
                    _1601 = asuint(_1574.z);
                    _1602 = asuint(clamp((_1591 == 0.0f) ? 0.0f : _1593, 0.0f, 1.0f));
                }
                precise float _1619 = (-0.0f) - asfloat(_1599);
                float _1620 = mad(asfloat(_1600), _1546, _1619);
                uint _1626 = asuint(asfloat(table_lists.Load<uint>((_169 >> 2u) * 4 + 0)));
                bool _1628 = (_1626 >> 31u) != 0u;
                uint _1632 = min((_1628 ? HEAP_VIEW_SLOT : _1626), NULL_SLOT);
                uint _1637 = min(((_1628 ? (_1626 << 4u) : 0u) + 176u), 2147483584u) >> 2u;
                float4 _1650 = asfloat(uint4(heap_ByteAddressBuffer(_1632).Load<uint>(_1637 * 4 + 0), heap_ByteAddressBuffer(_1632).Load<uint>((_1637 + 1u) * 4 + 0), heap_ByteAddressBuffer(_1632).Load<uint>((_1637 + 2u) * 4 + 0), heap_ByteAddressBuffer(_1632).Load<uint>((_1637 + 3u) * 4 + 0)));
                float _1652 = _1650.y;
                float _1654 = _1650.w;
                float _1658 = ((asuint(_1620) & 2147483647u) == 0u) ? 0.0f : max(0.0f, _1620);
                uint _1662 = _1601 | asuint(_1658);
                float _1666 = ((_1662 & 2147483647u) == 0u) ? asfloat(_1662) : min(asfloat(_1601), _1658);
                uint _1667 = (1u == (1u & (_472 >> 3u))) ? 1065353216u : 0u;
                precise float _1668 = (-1.44269502162933349609375f) * _1666;
                float4 _1672 = heap_Texture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((min((((_164 + 1888u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0))), NULL_SLOT)).Load(int3(uint2(_415, _416), 0u));
                float _1674 = _1672.x;
                uint _1675 = asuint(_1674);
                precise float _1677 = exp2((_1666 == 0.0f) ? 0.0f : _1668) + asfloat(heap_ByteAddressBuffer(_1434).Load<uint>((min(((_1516 < _1443) ? 584u : _1516), 2147483584u) >> 2u) * 4 + 0));
                float _1678 = clamp(_1677, 0.0f, 1.0f);
                precise float _1679 = asfloat(heap_ByteAddressBuffer(_1434).Load<uint>((min(((_1507 < _1443) ? 580u : _1507), 2147483584u) >> 2u) * 4 + 0)) - _1678;
                float _1681 = mad(_1679, asfloat(_1602), _1678);
                precise float _1682 = _1650.z - _1654;
                float _1683 = mad(_1682, _1681, _1654);
                float _1692 = (((_1667 | _1675) & 2147483647u) == 0u) ? asfloat(_1667 & _1675) : max(asfloat(_1667), _1674);
                bool _1693 = 0.0f < _1692;
                uint _1724;
                if (_1693)
                {
                    uint _1698 = asuint(asfloat(table_lists.Load<uint>((_169 >> 2u) * 4 + 0)));
                    bool _1700 = (_1698 >> 31u) != 0u;
                    uint _1704 = min((_1700 ? HEAP_VIEW_SLOT : _1698), NULL_SLOT);
                    uint _1708 = min(((_1700 ? (_1698 << 4u) : 0u) + 192u), 2147483584u) >> 2u;
                    float4 _1716 = asfloat(uint4(_189, _189, heap_ByteAddressBuffer(_1704).Load<uint>((_1708 + 2u) * 4 + 0), heap_ByteAddressBuffer(_1704).Load<uint>((_1708 + 3u) * 4 + 0)));
                    float _1718 = _1716.w;
                    precise float _1719 = _1716.z - _1718;
                    precise float _1720 = _1718 - _1683;
                    _1724 = asuint(mad(mad(_1719, _1681, _1720), _1692, _1683));
                }
                else
                {
                    _1724 = asuint(_1683);
                }
                float _1744 = asfloat(_1724);
                precise float _1745 = (-0.0f) - _1744;
                float _1751 = sqrt(mad(_1745, _1744, 1.0f));
                uint _1758 = asuint(heap_Buffer_float4(min(asuint(asfloat(table_lists.Load<uint>((min((((_164 + 576u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0))), NULL_SLOT)).Load(min((((127u & _415) | (114688u & (_226 << 11u))) | (16256u & (_416 << 7u))), 134217727u)).x);
                precise float _1768 = 0.5f + float(_1758 & 255u);
                precise float _1769 = 0.5f + float((_1758 >> 8u) & 255u);
                precise float _1770 = 0.5f + float((_1758 >> 16u) & 255u);
                uint _1771 = asuint(_1770);
                float _1772 = mad(0.0078125f, _1768, -1.0f);
                uint _1774 = asuint(_1772);
                float _1775 = mad(0.0078125f, _1769, -1.0f);
                precise float _1777 = 0.00390625f * _1770;
                bool _1783 = abs(_1772) > abs(_1775);
                precise float _1784 = 1.0f / _1772;
                float _1787 = asfloat(_1783 ? asuint(_1784) : _1771);
                precise float _1788 = _1775 * _1787;
                uint _1794 = _1783 ? asuint(((_1775 == 0.0f) || (_1787 == 0.0f)) ? 0.0f : _1788) : asuint(_1775);
                float _1795 = asfloat(_1794);
                precise float _1796 = 0.785398185253143310546875f * _1795;
                uint _1801 = _1783 ? asuint((_1795 == 0.0f) ? 0.0f : _1796) : _1771;
                bool _1802 = !_1783;
                precise float _1803 = 1.0f / _1795;
                float _1806 = asfloat(_1802 ? asuint(_1803) : _1801);
                precise float _1807 = _1772 * _1806;
                uint _1838 = min((((_164 + 1344u) >> 5u) << 2u), 2147483584u);
                float _1860 = asfloat(_1802 ? asuint(mad(asfloat(_1802 ? asuint(((_1772 == 0.0f) || (_1806 == 0.0f)) ? 0.0f : _1807) : _1774), -0.785398185253143310546875f, 1.57079637050628662109375f)) : _1801);
                precise float _1861 = 0.15915493667125701904296875f * _1860;
                float _1865 = asfloat(_1802 ? _1794 : _1774);
                precise float _1866 = _1865 * _1751;
                float _1870 = ((_1865 == 0.0f) || (_1751 == 0.0f)) ? 0.0f : _1866;
                precise float _1871 = 255.0f * _1217.z;
                precise float _1874 = 255.0f * _1217.w;
                precise float _1879 = (-0.0f) - trunc((_1860 == 0.0f) ? 0.0f : _1861);
                float _1880 = mad(_1860, 0.15915493667125701904296875f, _1879);
                precise float _1882 = _1880 - round(_1880);
                float _1884 = (_1880 == 0.0f) ? _1880 : _1882;
                precise float _1885 = _1884 * 6.283185482025146484375f;
                float _1888 = abs(_1884);
                float _1890 = (_1888 == 0.5f) ? 0.0f : sin(_1885);
                float4 _1891 = heap_Texture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((min((((_164 + 960u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0))), NULL_SLOT)).Load(int3(uint2(_415, _416), 0u));
                float _1893 = _1891.w;
                float4 _1898 = heap_Texture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((min((((_164 + 1088u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0))), NULL_SLOT)).Load(int3(uint2(_415, _416), 0u));
                uint _1903 = asuint(_1898.z);
                uint _1905 = asuint(_1898.w);
                float _1909 = (_1888 == 0.25f) ? 0.0f : cos(_1885);
                precise float _1910 = _1870 * _1890;
                bool _1911 = _1870 == 0.0f;
                float _1914 = (_1911 || (_1890 == 0.0f)) ? 0.0f : _1910;
                precise float _1915 = _1870 * _1909;
                float _1918 = (_1911 || (_1909 == 0.0f)) ? 0.0f : _1915;
                precise float _1919 = (-0.0f) - _1914;
                precise float _1921 = (-0.0f) - _1918;
                uint _1927 = min((((_105 + 480u) >> 5u) << 2u), 2147483584u);
                uint _1932 = asuint(asfloat(table_lists.Load<uint>((_1927 >> 2u) * 4 + 0)));
                bool _1934 = (_1932 >> 31u) != 0u;
                uint _1937 = _1934 ? (_1932 << 4u) : 0u;
                uint _1938 = min((_1934 ? HEAP_VIEW_SLOT : _1932), NULL_SLOT);
                uint _1942 = min((_1937 + 208u), 2147483584u) >> 2u;
                float3 _1952 = asfloat(uint3(heap_ByteAddressBuffer(_1938).Load<uint>(_1942 * 4 + 0), heap_ByteAddressBuffer(_1938).Load<uint>((_1942 + 1u) * 4 + 0), heap_ByteAddressBuffer(_1938).Load<uint>((_1942 + 2u) * 4 + 0)));
                uint _1958 = min((_1937 + 224u), 2147483584u) >> 2u;
                float3 _1968 = asfloat(uint3(heap_ByteAddressBuffer(_1938).Load<uint>(_1958 * 4 + 0), heap_ByteAddressBuffer(_1938).Load<uint>((_1958 + 1u) * 4 + 0), heap_ByteAddressBuffer(_1938).Load<uint>((_1958 + 2u) * 4 + 0)));
                float _1972 = sqrt(mad(_1921, _1918, mad(_1919, _1914, 1.0f)));
                precise float _1973 = _1216 * _1972;
                bool _1975 = _1972 == 0.0f;
                precise float _1978 = _1202 * _1972;
                precise float _1982 = _1231 * _1972;
                precise float _1986 = (-0.0f) - (((_1202 == 0.0f) || _1975) ? 0.0f : _1978);
                precise float _1988 = (-0.0f) - (((_1216 == 0.0f) || _1975) ? 0.0f : _1973);
                float _1990 = mad(_1968.x, _1914, mad(_1952.x, _1918, _1986));
                uint _1991 = asuint(_1990);
                float _1992 = mad(_1968.y, _1914, mad(_1952.y, _1918, _1988));
                uint _1993 = asuint(_1992);
                precise float _1994 = 255.0f * _1893;
                precise float _1997 = (-0.0f) - (((_1231 == 0.0f) || _1975) ? 0.0f : _1982);
                float _2002 = mad(_1968.z, _1914, mad(_1952.z, _1918, _1997));
                uint _2003 = asuint(_2002);
                uint _2006 = 31u & uint((_1893 == 0.0f) ? 0.0f : _1994);
                uint _2066;
                if (0u != _2006)
                {
                    uint _48919;
                    if (1u != _2006)
                    {
                        uint _48918;
                        if (2u != _2006)
                        {
                            uint _48917;
                            if (3u != _2006)
                            {
                                uint _48916;
                                if (4u != _2006)
                                {
                                    uint _48915;
                                    if (5u != _2006)
                                    {
                                        uint _48914;
                                        if (6u != _2006)
                                        {
                                            uint _48913;
                                            if (7u != _2006)
                                            {
                                                uint _48912;
                                                if (8u != _2006)
                                                {
                                                    uint _48911;
                                                    if (9u != _2006)
                                                    {
                                                        uint _48910;
                                                        if (10u != _2006)
                                                        {
                                                            uint _48909;
                                                            if (11u != _2006)
                                                            {
                                                                uint _48908;
                                                                if (12u != _2006)
                                                                {
                                                                    uint _48907;
                                                                    if (28u != _2006)
                                                                    {
                                                                        uint _48906;
                                                                        if (29u != _2006)
                                                                        {
                                                                            uint _48905;
                                                                            if (13u != _2006)
                                                                            {
                                                                                uint _48904;
                                                                                if (14u != _2006)
                                                                                {
                                                                                    uint _48903;
                                                                                    if (15u != _2006)
                                                                                    {
                                                                                        uint _48902;
                                                                                        if (16u != _2006)
                                                                                        {
                                                                                            uint _48901;
                                                                                            if (17u != _2006)
                                                                                            {
                                                                                                uint _48900;
                                                                                                if (18u != _2006)
                                                                                                {
                                                                                                    uint _48899;
                                                                                                    if (19u != _2006)
                                                                                                    {
                                                                                                        uint _48898;
                                                                                                        if (20u != _2006)
                                                                                                        {
                                                                                                            uint _48897;
                                                                                                            if (21u != _2006)
                                                                                                            {
                                                                                                                uint _48896;
                                                                                                                if (22u != _2006)
                                                                                                                {
                                                                                                                    uint _48895;
                                                                                                                    if (23u != _2006)
                                                                                                                    {
                                                                                                                        bool _2045 = 24u != _2006;
                                                                                                                        uint _2046 = _2045 ? 33280u : 32832u;
                                                                                                                        bool _2049 = 25u != _2006;
                                                                                                                        bool _2053 = _2045 && _2049;
                                                                                                                        _48895 = _2053 ? ((_2045 && (_2049 && (26u != _2006))) ? (_2053 ? ((_2045 && (_2049 && (27u == _2006))) ? 135184u : 0u) : _2046) : 135168u) : _2046;
                                                                                                                    }
                                                                                                                    else
                                                                                                                    {
                                                                                                                        _48895 = 576u;
                                                                                                                    }
                                                                                                                    _48896 = _48895;
                                                                                                                }
                                                                                                                else
                                                                                                                {
                                                                                                                    _48896 = 1570u;
                                                                                                                }
                                                                                                                _48897 = _48896;
                                                                                                            }
                                                                                                            else
                                                                                                            {
                                                                                                                _48897 = 1058u;
                                                                                                            }
                                                                                                            _48898 = _48897;
                                                                                                        }
                                                                                                        else
                                                                                                        {
                                                                                                            _48898 = 10u;
                                                                                                        }
                                                                                                        _48899 = _48898;
                                                                                                    }
                                                                                                    else
                                                                                                    {
                                                                                                        _48899 = 44u;
                                                                                                    }
                                                                                                    _48900 = _48899;
                                                                                                }
                                                                                                else
                                                                                                {
                                                                                                    _48900 = 12u;
                                                                                                }
                                                                                                _48901 = _48900;
                                                                                            }
                                                                                            else
                                                                                            {
                                                                                                _48901 = 4097u;
                                                                                            }
                                                                                            _48902 = _48901;
                                                                                        }
                                                                                        else
                                                                                        {
                                                                                            _48902 = 3u;
                                                                                        }
                                                                                        _48903 = _48902;
                                                                                    }
                                                                                    else
                                                                                    {
                                                                                        _48903 = 98305u;
                                                                                    }
                                                                                    _48904 = _48903;
                                                                                }
                                                                                else
                                                                                {
                                                                                    _48904 = 32769u;
                                                                                }
                                                                                _48905 = _48904;
                                                                            }
                                                                            else
                                                                            {
                                                                                _48905 = 5u;
                                                                            }
                                                                            _48906 = _48905;
                                                                        }
                                                                        else
                                                                        {
                                                                            _48906 = 8224u;
                                                                        }
                                                                        _48907 = _48906;
                                                                    }
                                                                    else
                                                                    {
                                                                        _48907 = 262144u;
                                                                    }
                                                                    _48908 = _48907;
                                                                }
                                                                else
                                                                {
                                                                    _48908 = 98304u;
                                                                }
                                                                _48909 = _48908;
                                                            }
                                                            else
                                                            {
                                                                _48909 = 32768u;
                                                            }
                                                            _48910 = _48909;
                                                        }
                                                        else
                                                        {
                                                            _48910 = 16384u;
                                                        }
                                                        _48911 = _48910;
                                                    }
                                                    else
                                                    {
                                                        _48911 = 512u;
                                                    }
                                                    _48912 = _48911;
                                                }
                                                else
                                                {
                                                    _48912 = 4096u;
                                                }
                                                _48913 = _48912;
                                            }
                                            else
                                            {
                                                _48913 = 8u;
                                            }
                                            _48914 = _48913;
                                        }
                                        else
                                        {
                                            _48914 = 128u;
                                        }
                                        _48915 = _48914;
                                    }
                                    else
                                    {
                                        _48915 = 16u;
                                    }
                                    _48916 = _48915;
                                }
                                else
                                {
                                    _48916 = 64u;
                                }
                                _48917 = _48916;
                            }
                            else
                            {
                                _48917 = 2u;
                            }
                            _48918 = _48917;
                        }
                        else
                        {
                            _48918 = 4u;
                        }
                        _48919 = _48918;
                    }
                    else
                    {
                        _48919 = 1u;
                    }
                    _2066 = _48919;
                }
                else
                {
                    _2066 = 0u;
                }
                uint _2084 = asuint(asfloat(table_lists.Load<uint>((_139 >> 2u) * 4 + 0)));
                uint _2085 = min(_2084, NULL_SLOT);
                uint _2094 = asuint(asfloat(view_shifts.Load<uint>((min((min(_2084, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                uint _2095 = 68u + _2094;
                float _2103 = asfloat(heap_ByteAddressBuffer(_2085).Load<uint>((min(((_2095 < _2094) ? 68u : _2095), 2147483584u) >> 2u) * 4 + 0));
                uint _2104 = 72u + _2094;
                uint _2112 = 76u + _2094;
                float _2119 = asfloat(heap_ByteAddressBuffer(_2085).Load<uint>((min(((_2112 < _2094) ? 76u : _2112), 2147483584u) >> 2u) * 4 + 0));
                uint _2120 = 80u + _2094;
                float _2127 = asfloat(heap_ByteAddressBuffer(_2085).Load<uint>((min(((_2120 < _2094) ? 80u : _2120), 2147483584u) >> 2u) * 4 + 0));
                float _2128 = float(int(_415));
                float _2129 = float(int(_416));
                uint _2135 = min(asuint(asfloat(table_lists.Load<uint>((_1838 >> 2u) * 4 + 0))), NULL_SLOT);
                precise float _2151 = asfloat(heap_ByteAddressBuffer(_1078).Load<uint>((min(((_1096 < _1087) ? 12u : _1096), 2147483584u) >> 2u) * 4 + 0)) + 1.0f;
                precise float _2153 = _2151 - asfloat(2147483647u & asuint(heap_Texture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((_1838 >> 2u) * 4 + 0))), NULL_SLOT)).Load(int3(uint2(_415, _416), 0u)).x));
                precise float _2154 = 1.0f / _2153;
                precise float _2155 = _2103 + (-1.0f);
                precise float _2156 = asfloat(heap_ByteAddressBuffer(_2085).Load<uint>((min(((_2104 < _2094) ? 72u : _2104), 2147483584u) >> 2u) * 4 + 0)) + (-1.0f);
                uint _2158 = uint(int(_2156));
                uint _2159 = uint(int(_2155));
                precise float _2160 = _1095 * _2154;
                bool _2161 = _1095 == 0.0f;
                float _2164 = (_2161 || (_2154 == 0.0f)) ? 0.0f : _2160;
                precise float _2165 = _2128 + 0.5f;
                precise float _2166 = _2165 * 2.0f;
                uint _2167 = (_2128 == _2155) ? 4294967295u : 1u;
                uint _2170 = (int(_416) < int(0u)) ? _416 : 0u;
                uint _2172 = (int(_416) > int(0u)) ? _416 : 0u;
                uint _2174 = (int(_2172) < int(_2158)) ? _2172 : _2158;
                precise float _2177 = _2129 + 0.5f;
                precise float _2178 = _2177 * 2.0f;
                float _2179 = mad(_2166, _2119, -1.0f);
                uint _2180 = _2167 + _415;
                uint _2181 = (_2129 == _2156) ? 4294967295u : 1u;
                precise float _2183 = float(int(_2167)) * 2.0f;
                precise float _2184 = (-0.0f) - _2178;
                float _2185 = mad(_2184, _2127, 1.0f);
                precise float _2186 = _2164 * _1234;
                bool _2187 = _2164 == 0.0f;
                uint _2191 = (int(_2180) < int(0u)) ? _2180 : 0u;
                uint _2193 = (int(_2180) > int(0u)) ? _2180 : 0u;
                uint _2195 = (int(_2193) < int(_2159)) ? _2193 : _2159;
                uint _2198 = _2181 + _416;
                uint _2200 = (int(_415) < int(0u)) ? _415 : 0u;
                uint _2202 = (int(_415) > int(0u)) ? _415 : 0u;
                uint _2204 = (int(_2202) < int(_2159)) ? _2202 : _2159;
                precise float _2208 = float(int(_2181)) * 2.0f;
                precise float _2209 = _2164 * _1235;
                precise float _2212 = _2164 * _1312;
                uint _2216 = (int(_2198) < int(0u)) ? _2198 : 0u;
                uint _2218 = (int(_2198) > int(0u)) ? _2198 : 0u;
                uint _2220 = (int(_2218) < int(_2158)) ? _2218 : _2158;
                float4 _2232 = heap_Texture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((min((((_164 + 1152u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0))), NULL_SLOT)).Load(int3(uint2(_415, _416), 0u));
                precise float _2238 = (-0.0f) - _2208;
                float _2239 = mad(_2238, _2127, _2185);
                float _2240 = mad(_2119, _2183, _2179);
                precise float _2250 = _2151 - abs(heap_Texture2D_float4(_2135).Load(int3(uint2((int(_2191) > int(_2195)) ? _2191 : _2195, (int(_2170) > int(_2174)) ? _2170 : _2174), 0u)).x);
                precise float _2252 = _2151 - abs(heap_Texture2D_float4(_2135).Load(int3(uint2((int(_2200) > int(_2204)) ? _2200 : _2204, (int(_2216) > int(_2220)) ? _2216 : _2220), 0u)).x);
                precise float _2253 = 1.0f / _2250;
                precise float _2256 = 255.0f * _2232.x;
                precise float _2259 = 255.0f * _2232.y;
                precise float _2262 = 1.0f / _2252;
                precise float _2264 = 255.0f * _2232.z;
                precise float _2269 = _1095 * _2253;
                float _2272 = (_2161 || (_2253 == 0.0f)) ? 0.0f : _2269;
                precise float _2275 = 1.0f - _2232.w;
                uint _2276 = asuint(_2275);
                precise float _2277 = _1095 * _2262;
                float _2280 = (_2161 || (_2262 == 0.0f)) ? 0.0f : _2277;
                precise float _2281 = (-0.0f) - ((_2187 || _1315) ? 0.0f : _2212);
                float _2282 = mad(mad(_1159, _2240, mad(_1167, _2185, _1175)), _2272, _2281);
                uint _2284 = (uint((_2232.y == 0.0f) ? 0.0f : _2259) << 8u) | uint((_2232.x == 0.0f) ? 0.0f : _2256);
                precise float _2285 = (-0.0f) - ((_2187 || _1243) ? 0.0f : _2209);
                float _2286 = mad(mad(_1135, _2240, mad(_1143, _2185, _1151)), _2272, _2285);
                precise float _2287 = (-0.0f) - ((_2187 || _1238) ? 0.0f : _2186);
                float _2288 = mad(mad(_1111, _2179, mad(_1119, _2239, _1127)), _2280, _2287);
                float _2289 = mad(mad(_1111, _2240, mad(_1119, _2185, _1127)), _2272, _2287);
                float _2290 = mad(mad(_1159, _2179, mad(_1167, _2239, _1175)), _2280, _2281);
                float _2293 = mad(mad(_1135, _2179, mad(_1143, _2239, _1151)), _2280, _2285);
                precise float _2294 = _2288 * _2282;
                precise float _2300 = _2290 * _2286;
                precise float _2307 = (-0.0f) - (((_2288 == 0.0f) || (_2282 == 0.0f)) ? 0.0f : _2294);
                float _2308 = mad(_2290, _2289, _2307);
                precise float _2309 = _2293 * _2289;
                precise float _2315 = (-0.0f) - (((_2290 == 0.0f) || (_2286 == 0.0f)) ? 0.0f : _2300);
                float _2316 = mad(_2293, _2282, _2315);
                precise float _2318 = _2308 * _2308;
                bool _2319 = _2308 == 0.0f;
                precise float _2321 = (-0.0f) - (((_2293 == 0.0f) || (_2289 == 0.0f)) ? 0.0f : _2309);
                float _2322 = mad(_2288, _2286, _2321);
                float _2323 = mad(0.0004884005174972116947174072265625f, float(4095u & _2284), -1.0f);
                float _2324 = mad(0.0004884005174972116947174072265625f, float((((uint((_2232.z == 0.0f) ? 0.0f : _2264) << 16u) | _2284) >> 12u) & 4095u), -1.0f);
                precise float _2327 = 1.0f - abs(_2323);
                precise float _2331 = _2327 - abs(_2324);
                float _2332 = rsqrt(mad(_2322, _2322, mad(_2316, _2316, _2319 ? 0.0f : _2318)));
                precise float _2333 = (-0.0f) - _2331;
                float _2339 = clamp(((asuint(_2333) & 2147483647u) == 0u) ? _2333 : max(_2333, _2333), 0.0f, 1.0f);
                precise float _2340 = (-0.0f) - _2339;
                float _2343 = asfloat((_2167 != _2181) ? 3212836864u : 1065353216u);
                precise float _2344 = _2332 * _2343;
                float _2348 = ((_2332 == 0.0f) || (_2343 == 0.0f)) ? 0.0f : _2344;
                precise float _2349 = ((0.0f <= _2324) ? _2340 : _2339) + _2324;
                precise float _2351 = _2348 * _2308;
                bool _2352 = _2348 == 0.0f;
                float _2354 = (_2352 || _2319) ? 0.0f : _2351;
                precise float _2355 = _2348 * _2316;
                float _2358 = (_2352 || (_2316 == 0.0f)) ? 0.0f : _2355;
                precise float _2360 = _2348 * _2322;
                float _2363 = (_2352 || (_2322 == 0.0f)) ? 0.0f : _2360;
                precise float _2364 = ((0.0f <= _2323) ? _2340 : _2339) + _2323;
                precise float _2365 = _2349 * _2349;
                bool _2366 = _2349 == 0.0f;
                precise float _2368 = _2354 * _2354;
                bool _2369 = _2354 == 0.0f;
                float _2375 = rsqrt(mad(_2331, _2331, mad(_2364, _2364, _2366 ? 0.0f : _2365)));
                float _2376 = rsqrt(mad(_2363, _2363, mad(_2358, _2358, _2369 ? 0.0f : _2368)));
                precise float _2379 = _2349 * _2375;
                bool _2380 = _2375 == 0.0f;
                float _2382 = (_2366 || _2380) ? 0.0f : _2379;
                uint _2383 = asuint(_2382);
                precise float _2384 = _2375 * _2331;
                float _2387 = (_2380 || (_2331 == 0.0f)) ? 0.0f : _2384;
                uint _2388 = asuint(_2387);
                precise float _2389 = _2364 * _2375;
                precise float _2394 = _2358 * _2376;
                bool _2396 = _2376 == 0.0f;
                precise float _2399 = _2354 * _2376;
                float _2401 = (_2369 || _2396) ? 0.0f : _2399;
                precise float _2402 = _2363 * _2376;
                uint _3304;
                uint _3305;
                uint _3306;
                uint _3307;
                uint _3308;
                uint _3309;
                uint _3310;
                uint _3311;
                if (0u == (128u & _2066))
                {
                    uint _2420 = 9216u & _2066;
                    float4 _2422 = heap_Texture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((min((((_164 + 1856u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0))), NULL_SLOT)).Load(int3(uint2(_415, _416), 0u));
                    uint _2425 = asuint(_2422.x);
                    uint _2428 = asuint(_2422.z);
                    uint _2430 = asuint(_2422.w);
                    bool _2431 = 0u == _2420;
                    uint _2624;
                    uint _2625;
                    uint _2626;
                    uint _2627;
                    uint _2628;
                    uint _2629;
                    if (_2431)
                    {
                        uint _2432 = 5u & _2066;
                        uint _48873;
                        uint _48875;
                        uint _48877;
                        uint _48879;
                        uint _48881;
                        uint _48883;
                        if (5u != _2432)
                        {
                            uint _2434 = 32769u & _2066;
                            uint _2436 = 4097u & _2066;
                            bool _2437 = 32769u != _2434;
                            bool _2438 = 3u != (3u & _2066);
                            bool _2439 = 4097u != _2436;
                            uint _48872;
                            uint _48874;
                            uint _48876;
                            uint _48878;
                            uint _48880;
                            uint _48882;
                            if (_2437 ? (_2438 ? (!_2439) : true) : true)
                            {
                                _48872 = _2434;
                                _48874 = _2066;
                                _48876 = 0u;
                                _48878 = _2436;
                                _48880 = _1905;
                                _48882 = 0u;
                            }
                            else
                            {
                                uint _2443 = 12u & _2066;
                                bool _2444 = 12u == _2443;
                                uint _2518;
                                uint _2519;
                                if (_2444)
                                {
                                    uint _2511;
                                    if (1u == (1u & (_2066 >> 5u)))
                                    {
                                        precise float _2448 = 255.0f * _2422.z;
                                        precise float _2451 = 255.0f * _2422.w;
                                        bool _2458 = 32767u < ((uint((_2422.w == 0.0f) ? 0.0f : _2451) << 8u) + uint((_2422.z == 0.0f) ? 0.0f : _2448));
                                        uint _2485;
                                        if (_2458)
                                        {
                                            uint _2464 = asuint(asfloat(table_lists.Load<uint>((_1044 >> 2u) * 4 + 0)));
                                            uint _2465 = min(_2464, NULL_SLOT);
                                            uint _2474 = asuint(asfloat(view_shifts.Load<uint>((min((min(_2464, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                                            uint _2475 = 1504u + _2474;
                                            _2485 = asuint(asfloat(heap_ByteAddressBuffer(_2465).Load<uint>((min(((_2475 < _2474) ? 1504u : _2475), 2147483584u) >> 2u) * 4 + 0)));
                                        }
                                        else
                                        {
                                            _2485 = 0u;
                                        }
                                        uint _48894;
                                        if (_2458)
                                        {
                                            _48894 = _2485;
                                        }
                                        else
                                        {
                                            uint _2490 = asuint(asfloat(table_lists.Load<uint>((_1044 >> 2u) * 4 + 0)));
                                            uint _2491 = min(_2490, NULL_SLOT);
                                            uint _2500 = asuint(asfloat(view_shifts.Load<uint>((min((min(_2490, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                                            uint _2501 = 1508u + _2500;
                                            _48894 = asuint(asfloat(heap_ByteAddressBuffer(_2491).Load<uint>((min(((_2501 < _2500) ? 1508u : _2501), 2147483584u) >> 2u) * 4 + 0)));
                                        }
                                        _2511 = _48894;
                                    }
                                    else
                                    {
                                        _2511 = 0u;
                                    }
                                    _2518 = (_2437 && (_2438 && (_2439 && (0.0f < _1898.w)))) ? (16u | _2066) : _2066;
                                    _2519 = _2511;
                                }
                                else
                                {
                                    _2518 = _2443;
                                    _2519 = 0u;
                                }
                                uint _2614;
                                uint _2615;
                                uint _2616;
                                uint _2617;
                                if (_2444)
                                {
                                    _2614 = _2518;
                                    _2615 = _2436;
                                    _2616 = _1905;
                                    _2617 = _2519;
                                }
                                else
                                {
                                    uint _2520 = 10u & _2066;
                                    bool _2521 = 10u == _2520;
                                    uint _2522 = 16u | _2066;
                                    bool _2524 = 0.0f < _1898.w;
                                    uint _48884;
                                    uint _48885;
                                    uint _48886;
                                    if (_2521)
                                    {
                                        _48884 = _2521 ? ((_2437 && (_2438 && (_2439 && (_2521 && _2524)))) ? (_2521 ? _2522 : _2520) : _2066) : _2520;
                                        _48885 = _2436;
                                        _48886 = _1905;
                                    }
                                    else
                                    {
                                        uint _2531 = 32832u & _2066;
                                        uint _2608;
                                        uint _2609;
                                        uint _2610;
                                        if (32832u != _2531)
                                        {
                                            uint _2533 = 4096u & _2066;
                                            bool _2534 = 0u == _2533;
                                            uint _2579;
                                            uint _2580;
                                            uint _2581;
                                            if (_2534)
                                            {
                                                uint _2535 = 16u & _2066;
                                                bool _2536 = 0u == _2535;
                                                uint _2551;
                                                uint _2552;
                                                uint _2553;
                                                if (_2536)
                                                {
                                                    uint _2537 = 16897u & _2066;
                                                    bool _2539 = 0u == _2537;
                                                    bool _2546 = _2437 && (_2438 && (_2439 && (_2539 && ((0u != _2066) && _2524))));
                                                    _2551 = _2539 ? (_2546 ? _1905 : 0u) : 0u;
                                                    _2552 = _2539 ? (_2546 ? (_2539 ? _2522 : _2066) : _2066) : _2066;
                                                    _2553 = _2537;
                                                }
                                                else
                                                {
                                                    _2551 = _2535;
                                                    _2552 = _2531;
                                                    _2553 = _2436;
                                                }
                                                uint _48891;
                                                uint _48892;
                                                uint _48893;
                                                if (_2536)
                                                {
                                                    _48891 = _2551;
                                                    _48892 = _2552;
                                                    _48893 = _2553;
                                                }
                                                else
                                                {
                                                    bool _2554 = 27u == _2006;
                                                    precise float _2555 = 255.0f * _1898.w;
                                                    float _2570 = asfloat(_2554 ? asuint(float((_2554 ? (((_2554 ? uint(asfloat(_2554 ? asuint((_1898.w == 0.0f) ? 0.0f : _2555) : _2551)) : _2551) >> 4u) & 15u) : _2551) & 255u)) : _2551);
                                                    precise float _2571 = 0.066666670143604278564453125f * _2570;
                                                    _48891 = _2554 ? asuint((_2570 == 0.0f) ? 0.0f : _2571) : _1905;
                                                    _48892 = _2066;
                                                    _48893 = _2553;
                                                }
                                                _2579 = _48891;
                                                _2580 = _48892;
                                                _2581 = _48893;
                                            }
                                            else
                                            {
                                                _2579 = _2533;
                                                _2580 = _2531;
                                                _2581 = _2436;
                                            }
                                            uint _48888;
                                            uint _48889;
                                            uint _48890;
                                            if (_2534)
                                            {
                                                _48888 = _2579;
                                                _48889 = _2580;
                                                _48890 = _2581;
                                            }
                                            else
                                            {
                                                bool _2584 = 131088u == (131088u & _2066);
                                                precise float _2585 = 255.0f * _1898.w;
                                                float _2600 = asfloat(_2584 ? asuint(float((_2584 ? (((_2584 ? uint(asfloat(_2584 ? asuint((_1898.w == 0.0f) ? 0.0f : _2585) : 0u)) : 0u) >> 4u) & 15u) : 0u) & 255u)) : 0u);
                                                precise float _2601 = 0.066666670143604278564453125f * _2600;
                                                _48888 = _2584 ? asuint((_2600 == 0.0f) ? 0.0f : _2601) : 0u;
                                                _48889 = _2066;
                                                _48890 = _2581;
                                            }
                                            _2608 = _48888;
                                            _2609 = _48889;
                                            _2610 = _48890;
                                        }
                                        else
                                        {
                                            _2608 = 0u;
                                            _2609 = _2066;
                                            _2610 = _2436;
                                        }
                                        _48884 = _2609;
                                        _48885 = _2610;
                                        _48886 = _2608;
                                    }
                                    _2614 = _48884;
                                    _2615 = _48885;
                                    _2616 = _48886;
                                    _2617 = 0u;
                                }
                                _48872 = _2614;
                                _48874 = _2614;
                                _48876 = _2616;
                                _48878 = _2615;
                                _48880 = _2616;
                                _48882 = _2617;
                            }
                            _48873 = _48872;
                            _48875 = _48874;
                            _48877 = _48876;
                            _48879 = _48878;
                            _48881 = _48880;
                            _48883 = _48882;
                        }
                        else
                        {
                            _48873 = _2432;
                            _48875 = _2066;
                            _48877 = 0u;
                            _48879 = _1903;
                            _48881 = _1905;
                            _48883 = 0u;
                        }
                        _2624 = _48873;
                        _2625 = _48875;
                        _2626 = _48877;
                        _2627 = _48879;
                        _2628 = _48881;
                        _2629 = _48883;
                    }
                    else
                    {
                        _2624 = asuint(((_2364 == 0.0f) || _2380) ? 0.0f : _2389);
                        _2625 = _2066;
                        _2626 = asuint(_1898.y);
                        _2627 = _1903;
                        _2628 = _1905;
                        _2629 = _2420;
                    }
                    uint _48820;
                    uint _48822;
                    uint _48824;
                    uint _48826;
                    uint _48828;
                    uint _48830;
                    uint _48832;
                    uint _48834;
                    if (_2431)
                    {
                        _48820 = _2625;
                        _48822 = _2425;
                        _48824 = _2428;
                        _48826 = _2626;
                        _48828 = _2629;
                        _48830 = _1336;
                        _48832 = _1340;
                        _48834 = _1345;
                    }
                    else
                    {
                        uint _2644 = uint(mad(_2103, _602, _603));
                        uint _2652 = (1u << (_2644 & 31u)) & asuint(heap_Buffer_float4(min(asuint(asfloat(table_lists.Load<uint>((min((((_164 + 160u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0))), NULL_SLOT)).Load(min((_2644 >> 5u), 134217727u)).x);
                        uint _2653 = 8192u & _2625;
                        bool _2655 = 0u != _2652;
                        bool _2656 = 0u == _2653;
                        uint _3171;
                        uint _3172;
                        uint _3173;
                        uint _3174;
                        uint _3175;
                        uint _3176;
                        uint _3177;
                        uint _3178;
                        uint _3179;
                        uint _3180;
                        uint _3181;
                        uint _3182;
                        uint _3183;
                        if (_2656)
                        {
                            uint _48847;
                            uint _48848;
                            uint _48850;
                            uint _48851;
                            uint _48852;
                            uint _48853;
                            uint _48854;
                            uint _48855;
                            uint _48856;
                            uint _48857;
                            uint _48858;
                            uint _48859;
                            if (1u == (1u & (_2625 >> 10u)))
                            {
                                uint _2664 = asuint(asfloat(table_lists.Load<uint>((_1044 >> 2u) * 4 + 0)));
                                uint _2665 = min(_2664, NULL_SLOT);
                                uint _2674 = asuint(asfloat(view_shifts.Load<uint>((min((min(_2664, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                                precise float _2675 = 255.0f * _1217.x;
                                precise float _2678 = 255.0f * _2422.y;
                                precise float _2682 = 255.0f * _2422.x;
                                uint _2685 = uint((_2422.y == 0.0f) ? 0.0f : _2678);
                                uint _2692 = ((_2685 << 8u) & 1792u) | uint((_2422.x == 0.0f) ? 0.0f : _2682);
                                uint _2694 = 1500u + _2674;
                                uint _2705 = (0u == (8u & _2685)) ? _2428 : 0u;
                                bool _2706 = 2047u != _2692;
                                uint _2953;
                                uint _2954;
                                uint _2955;
                                uint _2956;
                                uint _2957;
                                uint _2958;
                                uint _2959;
                                uint _2960;
                                uint _2961;
                                uint _2962;
                                uint _2963;
                                uint _2964;
                                if (_2706)
                                {
                                    uint _2716 = asuint(asfloat(table_lists.Load<uint>((min((((_164 + 480u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                                    uint _2717 = min(_2716, NULL_SLOT);
                                    uint _2726 = asuint(asfloat(view_shifts.Load<uint>((min((min(_2716, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                                    uint _2727 = _2692 * 32u;
                                    uint _2728 = _2727 + _2726;
                                    uint _2732 = min(((_2728 < _2726) ? _2727 : _2728), 2147483584u) >> 2u;
                                    float3 _2742 = asfloat(uint3(heap_ByteAddressBuffer(_2717).Load<uint>(_2732 * 4 + 0), heap_ByteAddressBuffer(_2717).Load<uint>((_2732 + 1u) * 4 + 0), heap_ByteAddressBuffer(_2717).Load<uint>((_2732 + 2u) * 4 + 0)));
                                    float _2743 = _2742.x;
                                    float _2744 = _2742.y;
                                    float _2745 = _2742.z;
                                    uint _2746 = _2727 + 12u;
                                    uint _2747 = _2746 + _2726;
                                    uint _2751 = min(((_2747 < _2726) ? _2746 : _2747), 2147483584u) >> 2u;
                                    float3 _2761 = asfloat(uint3(heap_ByteAddressBuffer(_2717).Load<uint>(_2751 * 4 + 0), heap_ByteAddressBuffer(_2717).Load<uint>((_2751 + 1u) * 4 + 0), heap_ByteAddressBuffer(_2717).Load<uint>((_2751 + 2u) * 4 + 0)));
                                    float _2762 = _2761.x;
                                    uint _2763 = asuint(_2762);
                                    float _2764 = _2761.y;
                                    uint _2765 = asuint(_2764);
                                    float _2766 = _2761.z;
                                    uint _2767 = asuint(_2766);
                                    precise float _2768 = _2744 * _2764;
                                    bool _2769 = _2744 == 0.0f;
                                    bool _2770 = _2764 == 0.0f;
                                    precise float _2775 = (-0.0f) - mad(_2745, _2766, mad(_2743, _2762, (_2769 || _2770) ? 0.0f : _2768));
                                    float _2776 = mad(_2764, _2775, _2744);
                                    float _2777 = mad(_2762, _2775, _2743);
                                    float _2778 = mad(_2766, _2775, _2745);
                                    precise float _2779 = _2776 * _2776;
                                    bool _2780 = _2776 == 0.0f;
                                    float _2784 = rsqrt(mad(_2778, _2778, mad(_2777, _2777, _2780 ? 0.0f : _2779)));
                                    precise float _2785 = _2776 * _2784;
                                    bool _2786 = _2784 == 0.0f;
                                    float _2788 = (_2780 || _2786) ? 0.0f : _2785;
                                    uint _2789 = asuint(_2788);
                                    precise float _2790 = _2778 * _2784;
                                    float _2793 = ((_2778 == 0.0f) || _2786) ? 0.0f : _2790;
                                    uint _2794 = asuint(_2793);
                                    precise float _2795 = _2766 * _2743;
                                    precise float _2800 = _2777 * _2784;
                                    float _2803 = ((_2777 == 0.0f) || _2786) ? 0.0f : _2800;
                                    uint _2804 = asuint(_2803);
                                    precise float _2805 = _2764 * _2745;
                                    precise float _2809 = (-0.0f) - (((_2766 == 0.0f) || (_2743 == 0.0f)) ? 0.0f : _2795);
                                    float _2810 = mad(_2762, _2745, _2809);
                                    precise float _2811 = (-0.0f) - ((_2770 || (_2745 == 0.0f)) ? 0.0f : _2805);
                                    float _2812 = mad(_2766, _2744, _2811);
                                    precise float _2813 = _2762 * _2744;
                                    precise float _2817 = _2810 * _2810;
                                    bool _2818 = _2810 == 0.0f;
                                    precise float _2820 = (-0.0f) - (((_2762 == 0.0f) || _2769) ? 0.0f : _2813);
                                    float _2821 = mad(_2764, _2743, _2820);
                                    float _2824 = rsqrt(mad(_2821, _2821, mad(_2812, _2812, _2818 ? 0.0f : _2817)));
                                    precise float _2825 = _2812 * _2824;
                                    bool _2827 = _2824 == 0.0f;
                                    float _2829 = ((_2812 == 0.0f) || _2827) ? 0.0f : _2825;
                                    uint _2830 = asuint(_2829);
                                    precise float _2831 = _2810 * _2824;
                                    float _2833 = (_2818 || _2827) ? 0.0f : _2831;
                                    uint _2834 = asuint(_2833);
                                    precise float _2835 = _2821 * _2824;
                                    float _2838 = ((_2821 == 0.0f) || _2827) ? 0.0f : _2835;
                                    uint _2839 = asuint(_2838);
                                    uint _48860;
                                    uint _48861;
                                    uint _48862;
                                    uint _48863;
                                    uint _48864;
                                    uint _48865;
                                    uint _48866;
                                    uint _48867;
                                    uint _48868;
                                    uint _48869;
                                    uint _48870;
                                    uint _48871;
                                    if (1.0f > _2422.z)
                                    {
                                        uint _2850 = asuint(asfloat(table_lists.Load<uint>((min((((_164 + 2112u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                                        bool _2852 = (_2850 >> 31u) != 0u;
                                        uint _2856 = min((_2852 ? HEAP_VIEW_SLOT : _2850), NULL_SLOT);
                                        uint _2860 = min(((_2852 ? (_2850 << 4u) : 0u) + 48u), 2147483584u) >> 2u;
                                        float4 _2868 = asfloat(uint4(_189, _189, heap_ByteAddressBuffer(_2856).Load<uint>((_2860 + 2u) * 4 + 0), heap_ByteAddressBuffer(_2856).Load<uint>((_2860 + 3u) * 4 + 0)));
                                        float _2869 = _2868.z;
                                        float _2870 = _2868.w;
                                        precise float _2884 = 1.0f - _2422.z;
                                        float _2885 = asfloat(_2626);
                                        precise float _2886 = _2870 * _2885;
                                        bool _2887 = _2870 == 0.0f;
                                        float _2891 = asfloat(_2627);
                                        precise float _2892 = _2870 * _2891;
                                        float4 _2898 = heap_Texture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((min((((_164 + 704u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0))), NULL_SLOT)).SampleLevel(_63, float2((_2887 || (_2885 == 0.0f)) ? 0.0f : _2886, (_2887 || (_2891 == 0.0f)) ? 0.0f : _2892), 0.0f);
                                        float _2902 = mad(_2898.y, 2.0f, -1.0f);
                                        float _2903 = mad(_2898.x, 2.0f, -1.0f);
                                        precise float _2904 = _2869 * _2902;
                                        bool _2905 = _2869 == 0.0f;
                                        float _2908 = (_2905 || (_2902 == 0.0f)) ? 0.0f : _2904;
                                        precise float _2909 = _2869 * _2903;
                                        float _2912 = (_2905 || (_2903 == 0.0f)) ? 0.0f : _2909;
                                        precise float _2913 = _2908 * _2833;
                                        bool _2914 = _2908 == 0.0f;
                                        precise float _2918 = _2908 * _2829;
                                        precise float _2922 = _2908 * _2838;
                                        float _2929 = mad(mad(_2912, _2788, (_2914 || (_2833 == 0.0f)) ? 0.0f : _2913), _2884, _1339);
                                        float _2930 = mad(mad(_2912, _2803, (_2914 || (_2829 == 0.0f)) ? 0.0f : _2918), _2884, _1335);
                                        float _2931 = mad(mad(_2912, _2793, (_2914 || (_2838 == 0.0f)) ? 0.0f : _2922), _2884, _1344);
                                        precise float _2932 = _2929 * _2929;
                                        bool _2933 = _2929 == 0.0f;
                                        float _2937 = rsqrt(mad(_2931, _2931, mad(_2930, _2930, _2933 ? 0.0f : _2932)));
                                        precise float _2938 = _2929 * _2937;
                                        bool _2939 = _2937 == 0.0f;
                                        precise float _2943 = _2930 * _2937;
                                        precise float _2948 = _2931 * _2937;
                                        _48860 = _2804;
                                        _48861 = _2794;
                                        _48862 = _2763;
                                        _48863 = _2765;
                                        _48864 = _2767;
                                        _48865 = asuint(((_2930 == 0.0f) || _2939) ? 0.0f : _2943);
                                        _48866 = asuint((_2933 || _2939) ? 0.0f : _2938);
                                        _48867 = asuint(((_2931 == 0.0f) || _2939) ? 0.0f : _2948);
                                        _48868 = _2789;
                                        _48869 = _2830;
                                        _48870 = _2839;
                                        _48871 = _2834;
                                    }
                                    else
                                    {
                                        _48860 = _2804;
                                        _48861 = _2794;
                                        _48862 = _2763;
                                        _48863 = _2765;
                                        _48864 = _2767;
                                        _48865 = _1336;
                                        _48866 = _1340;
                                        _48867 = _1345;
                                        _48868 = _2789;
                                        _48869 = _2830;
                                        _48870 = _2839;
                                        _48871 = _2834;
                                    }
                                    _2953 = _48860;
                                    _2954 = _48861;
                                    _2955 = _48862;
                                    _2956 = _48863;
                                    _2957 = _48864;
                                    _2958 = _48865;
                                    _2959 = _48866;
                                    _2960 = _48867;
                                    _2961 = _48868;
                                    _2962 = _48869;
                                    _2963 = _48870;
                                    _2964 = _48871;
                                }
                                else
                                {
                                    _2953 = 1065353216u;
                                    _2954 = 0u;
                                    _2955 = 0u;
                                    _2956 = 0u;
                                    _2957 = 1065353216u;
                                    _2958 = _1336;
                                    _2959 = _1340;
                                    _2960 = _1345;
                                    _2961 = 0u;
                                    _2962 = 0u;
                                    _2963 = 0u;
                                    _2964 = 1065353216u;
                                }
                                float _2965 = asfloat(_2959);
                                precise float _2966 = _2382 - _2965;
                                float _2968 = asfloat(_2958);
                                precise float _2969 = asfloat(_2624) - _2968;
                                float _2970 = asfloat(_2960);
                                precise float _2971 = _2387 - _2970;
                                float _2972 = asfloat(_2705);
                                float _2975 = mad(_2966, _2275, _2965);
                                float _2976 = mad(_2969, _2275, _2968);
                                float _2977 = mad(_2971, _2275, _2970);
                                precise float _2978 = _2975 * _2975;
                                bool _2979 = _2975 == 0.0f;
                                float _2983 = rsqrt(mad(_2977, _2977, mad(_2976, _2976, _2979 ? 0.0f : _2978)));
                                precise float _2984 = _2983 * _2976;
                                bool _2985 = _2983 == 0.0f;
                                precise float _2990 = _2983 * _2975;
                                precise float _2994 = _2983 * _2977;
                                uint _3154;
                                uint _3155;
                                uint _3156;
                                uint _3157;
                                uint _3158;
                                if ((0.01960784383118152618408203125f < _2972) ? (!_2706) : true)
                                {
                                    _3154 = _2705;
                                    _3155 = 1u | _2625;
                                    _3156 = _1336;
                                    _3157 = _1340;
                                    _3158 = _1345;
                                }
                                else
                                {
                                    float _3003 = mad(asfloat(_2627), 2.0f, -1.0f);
                                    float _3005 = mad(asfloat(_2626), 2.0f, -1.0f);
                                    uint _3014 = asuint(asfloat(table_lists.Load<uint>((min((((_164 + 2112u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                                    bool _3016 = (_3014 >> 31u) != 0u;
                                    uint _3020 = min((_3016 ? HEAP_VIEW_SLOT : _3014), NULL_SLOT);
                                    uint _3024 = min(((_3016 ? (_3014 << 4u) : 0u) + 80u), 2147483584u) >> 2u;
                                    float3 _3034 = asfloat(uint3(heap_ByteAddressBuffer(_3020).Load<uint>(_3024 * 4 + 0), heap_ByteAddressBuffer(_3020).Load<uint>((_3024 + 1u) * 4 + 0), heap_ByteAddressBuffer(_3020).Load<uint>((_3024 + 2u) * 4 + 0)));
                                    float _3035 = _3034.x;
                                    float _3036 = _3034.y;
                                    float _3037 = _3034.z;
                                    precise float _3038 = _3003 * _3003;
                                    float _3041 = asfloat(_2961);
                                    precise float _3042 = _3041 * _3005;
                                    bool _3044 = _3005 == 0.0f;
                                    float _3047 = asfloat(_2953);
                                    precise float _3048 = _3047 * _3005;
                                    float _3054 = mad(asfloat(_2964), _3003, ((_3041 == 0.0f) || _3044) ? 0.0f : _3042);
                                    float _3055 = asfloat(_2954);
                                    precise float _3056 = _3055 * _3005;
                                    float _3061 = mad(asfloat(_2962), _3003, ((_3047 == 0.0f) || _3044) ? 0.0f : _3048);
                                    float _3062 = sqrt(mad(_3005, _3005, (_3003 == 0.0f) ? 0.0f : _3038));
                                    precise float _3063 = _3054 * _3054;
                                    float _3067 = mad(asfloat(_2963), _3003, ((_3055 == 0.0f) || _3044) ? 0.0f : _3056);
                                    precise float _3069 = _3035 * _3062;
                                    float _3076 = log2(clamp(((_3035 == 0.0f) || (_3062 == 0.0f)) ? 0.0f : _3069, 0.0f, 1.0f));
                                    float _3077 = rsqrt(mad(_3067, _3067, mad(_3061, _3061, (_3054 == 0.0f) ? 0.0f : _3063)));
                                    precise float _3078 = _3037 * _3076;
                                    precise float _3083 = (-0.0f) - _3054;
                                    float _3084 = asfloat(_2956);
                                    precise float _3085 = (-0.0f) - _3084;
                                    float _3086 = mad(_3083, _3077, _3085);
                                    precise float _3088 = (-0.0f) - _3061;
                                    float _3089 = asfloat(_2955);
                                    precise float _3090 = (-0.0f) - _3089;
                                    float _3091 = mad(_3088, _3077, _3090);
                                    precise float _3092 = (-0.0f) - _3067;
                                    float _3093 = asfloat(_2957);
                                    precise float _3094 = (-0.0f) - _3093;
                                    float _3095 = mad(_3092, _3077, _3094);
                                    precise float _3096 = _3036 * _3086;
                                    bool _3097 = _3036 == 0.0f;
                                    precise float _3102 = _3036 * _3091;
                                    precise float _3107 = _3036 * _3095;
                                    precise float _3112 = (-0.0f) - exp2(((_3037 == 0.0f) || (_3076 == 0.0f)) ? 0.0f : _3078);
                                    float _3113 = mad(_3112, (_3097 || (_3086 == 0.0f)) ? 0.0f : _3096, mad(_3036, _3086, _3084));
                                    float _3114 = mad(_3112, (_3097 || (_3091 == 0.0f)) ? 0.0f : _3102, mad(_3036, _3091, _3089));
                                    float _3115 = mad(_3112, (_3097 || (_3095 == 0.0f)) ? 0.0f : _3107, mad(_3036, _3095, _3093));
                                    precise float _3116 = _3113 * _3113;
                                    float _3121 = rsqrt(mad(_3115, _3115, mad(_3114, _3114, (_3113 == 0.0f) ? 0.0f : _3116)));
                                    precise float _3122 = (-0.0f) - _1339;
                                    precise float _3124 = (-0.0f) - _1335;
                                    float _3127 = mad(mad(_3113, _3121, _3122), _2972, _1339);
                                    float _3128 = mad(mad(_3114, _3121, _3124), _2972, _1335);
                                    float _3129 = mad(mad(_3115, _3121, _1368), _2972, _1344);
                                    precise float _3130 = _3127 * _3127;
                                    bool _3131 = _3127 == 0.0f;
                                    float _3135 = rsqrt(mad(_3129, _3129, mad(_3128, _3128, _3131 ? 0.0f : _3130)));
                                    precise float _3139 = _3128 * _3135;
                                    bool _3141 = _3135 == 0.0f;
                                    precise float _3145 = _3127 * _3135;
                                    precise float _3149 = _3129 * _3135;
                                    _3154 = asuint(_3135);
                                    _3155 = 2053u | _2625;
                                    _3156 = asuint(((_3128 == 0.0f) || _3141) ? 0.0f : _3139);
                                    _3157 = asuint((_3131 || _3141) ? 0.0f : _3145);
                                    _3158 = asuint(((_3129 == 0.0f) || _3141) ? 0.0f : _3149);
                                }
                                _48847 = asuint((_2985 || (_2976 == 0.0f)) ? 0.0f : _2984);
                                _48848 = _3155;
                                _48850 = _3154;
                                _48851 = _3155;
                                _48852 = (uint((_1217.x == 0.0f) ? 0.0f : _2675) >> 6u) & 1u;
                                _48853 = _2276;
                                _48854 = asuint(asfloat(heap_ByteAddressBuffer(_2665).Load<uint>((min(((_2694 < _2674) ? 1500u : _2694), 2147483584u) >> 2u) * 4 + 0)));
                                _48855 = asuint((_2985 || _2979) ? 0.0f : _2990);
                                _48856 = asuint((_2985 || (_2977 == 0.0f)) ? 0.0f : _2994);
                                _48857 = _3156;
                                _48858 = _3157;
                                _48859 = _3158;
                            }
                            else
                            {
                                _48847 = _2624;
                                _48848 = _2625;
                                _48850 = _1220;
                                _48851 = _2428;
                                _48852 = 0u;
                                _48853 = 0u;
                                _48854 = 0u;
                                _48855 = _2383;
                                _48856 = _2388;
                                _48857 = _1336;
                                _48858 = _1340;
                                _48859 = _1345;
                            }
                            _3171 = _48847;
                            _3172 = _48848;
                            _3173 = 0u;
                            _3174 = _48850;
                            _3175 = _48851;
                            _3176 = _48852;
                            _3177 = _48853;
                            _3178 = _48854;
                            _3179 = _48855;
                            _3180 = _48856;
                            _3181 = _48857;
                            _3182 = _48858;
                            _3183 = _48859;
                        }
                        else
                        {
                            _3171 = _2624;
                            _3172 = _2625;
                            _3173 = _2626;
                            _3174 = _1220;
                            _3175 = _2428;
                            _3176 = _2653;
                            _3177 = _2628;
                            _3178 = _2629;
                            _3179 = _2383;
                            _3180 = _2388;
                            _3181 = _1336;
                            _3182 = _1340;
                            _3183 = _1345;
                        }
                        uint _3243;
                        uint _3244;
                        uint _3245;
                        uint _3246;
                        uint _3247;
                        uint _3248;
                        uint _3249;
                        uint _3250;
                        uint _3251;
                        uint _3252;
                        uint _3253;
                        uint _3254;
                        if (_2656)
                        {
                            _3243 = _3171;
                            _3244 = _3172;
                            _3245 = _3173;
                            _3246 = _2425;
                            _3247 = _3176;
                            _3248 = _3177;
                            _3249 = _3178;
                            _3250 = _3179;
                            _3251 = _3180;
                            _3252 = _3181;
                            _3253 = _3182;
                            _3254 = _3183;
                        }
                        else
                        {
                            precise float _3184 = 255.0f * _2422.x;
                            uint _3187 = 16u | _3172;
                            uint _3188 = uint((_2422.x == 0.0f) ? 0.0f : _3184);
                            uint _3190 = 127u & _3188;
                            uint _3192 = (_3188 & 128u) | _2652;
                            bool _3193 = 0u != _3192;
                            float _3194 = asfloat(_3174);
                            precise float _3195 = 255.0f * _3194;
                            uint _3205 = _3193 ? (((_3193 ? uint(asfloat(_3193 ? asuint((_3194 == 0.0f) ? 0.0f : _3195) : _3192)) : _3192) >> 6u) & 1u) : 0u;
                            uint _48835;
                            uint _48836;
                            uint _48837;
                            uint _48838;
                            uint _48839;
                            uint _48840;
                            uint _48841;
                            uint _48842;
                            uint _48843;
                            uint _48844;
                            uint _48845;
                            uint _48846;
                            if (_2655)
                            {
                                precise float _3207 = asfloat(_3179) - _1339;
                                precise float _3209 = asfloat(_3171) - _1335;
                                precise float _3211 = asfloat(_3180) - _1344;
                                float _3212 = asfloat(_2655 ? _2276 : 0u);
                                float _3213 = mad(_3212, _3207, _1339);
                                float _3214 = mad(_3212, _3209, _1335);
                                float _3215 = mad(_3212, _3211, _1344);
                                precise float _3216 = _3213 * _3213;
                                bool _3217 = _3213 == 0.0f;
                                float _3220 = mad(_3215, _3215, mad(_3214, _3214, _3217 ? 0.0f : _3216));
                                float _3222 = rsqrt(_3220);
                                precise float _3223 = _3222 * _3214;
                                bool _3224 = _3222 == 0.0f;
                                precise float _3229 = _3222 * _3213;
                                precise float _3233 = _3222 * _3215;
                                _48835 = asuint((_3224 || (_3214 == 0.0f)) ? 0.0f : _3223);
                                _48836 = _3187;
                                _48837 = _2430;
                                _48838 = asuint(_3220);
                                _48839 = _3205;
                                _48840 = _2276;
                                _48841 = _3190;
                                _48842 = asuint((_3224 || _3217) ? 0.0f : _3229);
                                _48843 = asuint((_3224 || (_3215 == 0.0f)) ? 0.0f : _3233);
                                _48844 = _1336;
                                _48845 = _1340;
                                _48846 = _1345;
                            }
                            else
                            {
                                _48835 = _3171;
                                _48836 = _3187;
                                _48837 = _2430;
                                _48838 = _2425;
                                _48839 = _3205;
                                _48840 = 0u;
                                _48841 = _3190;
                                _48842 = _3179;
                                _48843 = _3180;
                                _48844 = _1336;
                                _48845 = _1340;
                                _48846 = _1345;
                            }
                            _3243 = _48835;
                            _3244 = _48836;
                            _3245 = _48837;
                            _3246 = _48838;
                            _3247 = _48839;
                            _3248 = _48840;
                            _3249 = _48841;
                            _3250 = _48842;
                            _3251 = _48843;
                            _3252 = _48844;
                            _3253 = _48845;
                            _3254 = _48846;
                        }
                        uint _48819;
                        uint _48821;
                        uint _48823;
                        uint _48825;
                        uint _48827;
                        uint _48829;
                        uint _48831;
                        uint _48833;
                        if ((0u != _3247) ? (!(0u != ((_3244 & 1024u) | _2652))) : true)
                        {
                            _48819 = _3244;
                            _48821 = _3246;
                            _48823 = _3175;
                            _48825 = _3245;
                            _48827 = _3249;
                            _48829 = _3252;
                            _48831 = _3253;
                            _48833 = _3254;
                        }
                        else
                        {
                            float _3263 = asfloat(_3253);
                            precise float _3264 = asfloat(_3250) - _3263;
                            float _3266 = asfloat(_3252);
                            precise float _3267 = asfloat(_3243) - _3266;
                            float _3268 = asfloat(_3248);
                            float _3269 = mad(_3268, _3264, _3263);
                            float _3271 = asfloat(_3254);
                            precise float _3272 = asfloat(_3251) - _3271;
                            float _3273 = mad(_3268, _3267, _3266);
                            precise float _3274 = _3269 * _3269;
                            bool _3275 = _3269 == 0.0f;
                            float _3277 = mad(_3268, _3272, _3271);
                            float _3280 = rsqrt(mad(_3277, _3277, mad(_3273, _3273, _3275 ? 0.0f : _3274)));
                            precise float _3281 = _3280 * _3273;
                            bool _3282 = _3280 == 0.0f;
                            precise float _3287 = _3280 * _3269;
                            precise float _3291 = _3280 * _3277;
                            _48819 = _3244;
                            _48821 = _3246;
                            _48823 = _3175;
                            _48825 = _3245;
                            _48827 = _3249;
                            _48829 = asuint((_3282 || (_3273 == 0.0f)) ? 0.0f : _3281);
                            _48831 = asuint((_3282 || _3275) ? 0.0f : _3287);
                            _48833 = asuint((_3282 || (_3277 == 0.0f)) ? 0.0f : _3291);
                        }
                        _48820 = _48819;
                        _48822 = _48821;
                        _48824 = _48823;
                        _48826 = _48825;
                        _48828 = _48827;
                        _48830 = _48829;
                        _48832 = _48831;
                        _48834 = _48833;
                    }
                    _3304 = _48820;
                    _3305 = _48822;
                    _3306 = _48824;
                    _3307 = _48826;
                    _3308 = _48828;
                    _3309 = _48830;
                    _3310 = _48832;
                    _3311 = _48834;
                }
                else
                {
                    _3304 = _2066;
                    _3305 = asuint(_2358);
                    _3306 = asuint(_2376);
                    _3307 = _1905;
                    _3308 = 0u;
                    _3309 = _1336;
                    _3310 = _1340;
                    _3311 = _1345;
                }
                precise float _3312 = _1650.x - _1652;
                float _3313 = mad(_3312, _1681, _1652);
                uint _3344;
                if (_1693)
                {
                    uint _3319 = asuint(asfloat(table_lists.Load<uint>((_169 >> 2u) * 4 + 0)));
                    bool _3321 = (_3319 >> 31u) != 0u;
                    uint _3325 = min((_3321 ? HEAP_VIEW_SLOT : _3319), NULL_SLOT);
                    uint _3329 = min(((_3321 ? (_3319 << 4u) : 0u) + 192u), 2147483584u) >> 2u;
                    float2 _3336 = asfloat(uint2(heap_ByteAddressBuffer(_3325).Load<uint>(_3329 * 4 + 0), heap_ByteAddressBuffer(_3325).Load<uint>((_3329 + 1u) * 4 + 0)));
                    float _3338 = _3336.y;
                    precise float _3339 = _3336.x - _3338;
                    precise float _3340 = _3338 - _3313;
                    _3344 = asuint(mad(mad(_3339, _1681, _3340), _1692, _3313));
                }
                else
                {
                    _3344 = asuint(_3313);
                }
                precise float _3345 = _1992 * _1339;
                bool _3346 = _1992 == 0.0f;
                float _3349 = asfloat(_3307);
                float _3352 = mad(_2002, _1344, mad(_1990, _1335, (_3346 || _1348) ? 0.0f : _3345));
                uint _15313;
                uint _15314;
                uint _15315;
                uint _15316;
                uint _15317;
                uint _15318;
                bool _47485;
                bool _48935;
                if (countbits(WaveActiveBallot((0.0f == _3349) ? (!(0.0f >= _3352)) : true).x) != 0u)
                {
                    float _3368 = asfloat(_3310);
                    precise float _3369 = _2401 * _3368;
                    bool _3376 = 0.0f < _3349;
                    float _3381 = mad(((_2363 == 0.0f) || _2396) ? 0.0f : _2402, asfloat(_3311), mad(((_2358 == 0.0f) || _2396) ? 0.0f : _2394, asfloat(_3309), ((_2401 == 0.0f) || (_3368 == 0.0f)) ? 0.0f : _3369));
                    precise float _3382 = _3381 * _3381;
                    float _3384 = (_3381 == 0.0f) ? 0.0f : _3382;
                    precise float _3385 = 0.0024999999441206455230712890625f * _1236;
                    uint _3392 = asuint(heap_Texture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((_293 >> 2u) * 4 + 0))), NULL_SLOT)).Load(int3(uint2(_415, _416), 0u)).y);
                    precise float _3393 = (-0.0f) - _3384;
                    float _3395 = clamp(mad(_3393, _3384, 1.0f), 0.0f, 1.0f);
                    uint _3400 = asuint(asfloat(table_lists.Load<uint>((_1927 >> 2u) * 4 + 0)));
                    bool _3402 = (_3400 >> 31u) != 0u;
                    uint _3406 = min((_3402 ? HEAP_VIEW_SLOT : _3400), NULL_SLOT);
                    uint _3410 = min(((_3402 ? (_3400 << 4u) : 0u) + 256u), 2147483584u) >> 2u;
                    float2 _3417 = asfloat(uint2(heap_ByteAddressBuffer(_3406).Load<uint>(_3410 * 4 + 0), heap_ByteAddressBuffer(_3406).Load<uint>((_3410 + 1u) * 4 + 0)));
                    float _3418 = _3417.x;
                    uint _3420 = 7u & _3392;
                    bool _3422 = 5u != _3420;
                    bool _3428 = 1u == (3u & _3392);
                    float _3429 = asfloat((_3376 && ((0u == (3104u & _3304)) && _3422)) ? 1000593162u : 981668463u);
                    float _3430 = mad((_1770 == 0.0f) ? 0.0f : _1777, _3429, _3429);
                    uint _3431 = _3428 ? 0u : asuint(_1239 ? 0.0f : _3385);
                    precise float _3432 = _3430 * _3395;
                    float _3436 = ((_3430 == 0.0f) || (_3395 == 0.0f)) ? 0.0f : _3432;
                    uint _3437 = asuint(_3436);
                    float _3445 = (((_3437 | _3431) & 2147483647u) == 0u) ? asfloat(_3437 & _3431) : max(_3436, asfloat(_3431));
                    uint _3447 = asuint(mad(_3445, _1335, _1241));
                    uint _3449 = asuint(mad(_3445, _1339, _1245));
                    uint _3451 = asuint(mad(_3445, _1344, _1317));
                    uint _3452 = _1693 ? 16u : 32u;
                    uint _3579;
                    if (_3418 <= _1236)
                    {
                        uint _3458 = asuint(asfloat(table_lists.Load<uint>((_1044 >> 2u) * 4 + 0)));
                        uint _3459 = min(_3458, NULL_SLOT);
                        uint _3468 = asuint(asfloat(view_shifts.Load<uint>((min((min(_3458, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                        uint _3469 = 1532u + _3468;
                        uint _3479 = 1536u + _3468;
                        uint _3489 = 1520u + _3468;
                        float _3501 = float(asuint(asfloat(heap_ByteAddressBuffer(_3459).Load<uint>((min(((_3469 < _3468) ? 1532u : _3469), 2147483584u) >> 2u) * 4 + 0))) + _415);
                        float _3502 = float(asuint(asfloat(heap_ByteAddressBuffer(_3459).Load<uint>((min(((_3479 < _3468) ? 1536u : _3479), 2147483584u) >> 2u) * 4 + 0))) + _416);
                        precise float _3503 = 0.3333333432674407958984375f * _3501;
                        float _3506 = (_3501 == 0.0f) ? 0.0f : _3503;
                        precise float _3507 = 0.3333333432674407958984375f * _3502;
                        float _3509 = (_3502 == 0.0f) ? 0.0f : _3507;
                        float _3510 = frac(_3506);
                        float _3512 = (_3510 >= 1.0f) ? 0.999999940395355224609375f : _3510;
                        precise float _3514 = (-0.0f) - _3506;
                        precise float _3516 = (-0.0f) - _3512;
                        float _3517 = (_3506 >= _3514) ? _3512 : _3516;
                        float _3518 = frac(_3509);
                        float _3520 = (_3518 >= 1.0f) ? 0.999999940395355224609375f : _3518;
                        precise float _3521 = (-0.0f) - _3509;
                        precise float _3523 = 3.0f * _3517;
                        precise float _3526 = (-0.0f) - _3520;
                        uint _3531 = asuint(asfloat(heap_ByteAddressBuffer(_3459).Load<uint>((min(((_3489 < _3468) ? 1520u : _3489), 2147483584u) >> 2u) * 4 + 0))) + uint(int(mad(9.0f, (_3509 >= _3521) ? _3520 : _3526, (_3517 == 0.0f) ? 0.0f : _3523)));
                        uint _3539 = uint((954437177ull * uint64_t(_3531)) >> 32ull) >> 1u;
                        uint _3542 = _3531 - ((_3539 << 3u) + _3539);
                        bool _3543 = 0u != _3542;
                        float _3559 = asfloat(_3543 ? asuint(float((_3543 ? ((407331666u >> ((_3543 ? (28u & (_3543 ? ((_3542 << 2u) + 28u) : 1063675494u)) : 1063675494u) & 31u)) & 15u) : 1063675494u) & 255u)) : 1063675494u);
                        precise float _3560 = 0.100000001490116119384765625f * _3559;
                        precise float _3566 = _3417.y - _3418;
                        precise float _3567 = _1236 - _3418;
                        precise float _3568 = 1.0f / _3566;
                        precise float _3569 = _3567 * _3568;
                        _3579 = ((asfloat(_3543 ? asuint((_3559 == 0.0f) ? 0.0f : _3560) : 1063675494u) > clamp(((_3567 == 0.0f) || (_3568 == 0.0f)) ? 0.0f : _3569, 0.0f, 1.0f)) ? 0u : 128u) | _3452;
                    }
                    else
                    {
                        _3579 = _3452;
                    }
                    bool _3580 = 0.0f > _3352;
                    uint _3728;
                    uint _3729;
                    uint _3730;
                    if (_3376 ? (_3422 ? (!_3580) : true) : true)
                    {
                        _3728 = _3447;
                        _3729 = _3449;
                        _3730 = _3451;
                    }
                    else
                    {
                        uint _3654;
                        if (0u == _3420)
                        {
                            uint _3594 = asuint(asfloat(table_lists.Load<uint>((min((((_164 + 608u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                            uint _3595 = min(_3594, NULL_SLOT);
                            uint _3604 = asuint(asfloat(view_shifts.Load<uint>((min((min(_3594, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                            uint _3606 = (((uint((_1217.w == 0.0f) ? 0.0f : _1874) << 8u) | uint((_1217.z == 0.0f) ? 0.0f : _1871)) * 48u) + 12u;
                            uint _3607 = _3606 + _3604;
                            uint _3624 = asuint(asfloat(table_lists.Load<uint>((min((((_164 + 96u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                            uint _3625 = min(_3624, NULL_SLOT);
                            uint _3634 = asuint(asfloat(view_shifts.Load<uint>((min((min(_3624, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                            uint _3637 = ((asuint(asfloat(heap_ByteAddressBuffer(_3595).Load<uint>((min(((_3607 < _3604) ? _3606 : _3607), 2147483584u) >> 2u) * 4 + 0))) >> 16u) * 32u) + 24u;
                            uint _3638 = _3637 + _3634;
                            _3654 = (_3376 && (_3422 && (_3580 && (1u == (1u & (asuint(asfloat(heap_ByteAddressBuffer(_3625).Load<uint>((min(((_3638 < _3634) ? _3637 : _3638), 2147483584u) >> 2u) * 4 + 0))) >> 20u)))))) ? 4294967295u : 0u;
                        }
                        else
                        {
                            _3654 = 0u;
                        }
                        uint _48816;
                        uint _48817;
                        uint _48818;
                        if (4294967295u == _3654)
                        {
                            _48816 = _3447;
                            _48817 = _3449;
                            _48818 = _3451;
                        }
                        else
                        {
                            uint _3719;
                            if (0u != _3308)
                            {
                                uint _3669 = asuint(asfloat(table_lists.Load<uint>((min((((_164 + 640u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                                uint _3670 = min(_3669, NULL_SLOT);
                                uint _3679 = asuint(asfloat(view_shifts.Load<uint>((min((min(_3669, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                                precise float _3680 = 1.0f - _3349;
                                float _3681 = log2(_3680);
                                uint _3682 = _3308 * 48u;
                                uint _3683 = _3682 + 36u;
                                uint _3684 = _3683 + _3679;
                                float _3691 = asfloat(heap_ByteAddressBuffer(_3670).Load<uint>((min(((_3684 < _3679) ? _3683 : _3684), 2147483584u) >> 2u) * 4 + 0));
                                uint _3692 = _3682 + 40u;
                                uint _3693 = _3692 + _3679;
                                float _3700 = asfloat(heap_ByteAddressBuffer(_3670).Load<uint>((min(((_3693 < _3679) ? _3692 : _3693), 2147483584u) >> 2u) * 4 + 0));
                                uint _3701 = _3682 + 44u;
                                uint _3702 = _3701 + _3679;
                                precise float _3710 = _3681 * _3691;
                                precise float _3715 = asfloat(heap_ByteAddressBuffer(_3670).Load<uint>((min(((_3702 < _3679) ? _3701 : _3702), 2147483584u) >> 2u) * 4 + 0)) - _3700;
                                _3719 = asuint(mad(exp2(((_3681 == 0.0f) || (_3691 == 0.0f)) ? 0.0f : _3710), _3715, _3700));
                            }
                            else
                            {
                                _3719 = _3428 ? 1022739087u : 1036831949u;
                            }
                            precise float _3721 = (-0.0f) - asfloat(_3719);
                            _48816 = asuint(mad(_3721, _1335, _1241));
                            _48817 = asuint(mad(_3721, _1339, _1245));
                            _48818 = asuint(mad(_3721, _1344, _1317));
                        }
                        _3728 = _48816;
                        _3729 = _48817;
                        _3730 = _48818;
                    }
                    precise float _3731 = (-140.0f) + _1236;
                    float _3733 = abs(_3352);
                    uint _3735 = asuint(_3733);
                    uint4 _3742 = WaveActiveBallot(true);
                    precise float _3745 = 0.01666666753590106964111328125f * _3731;
                    float _3749 = clamp((_3731 == 0.0f) ? 0.0f : _3745, 0.0f, 1.0f);
                    precise float _3750 = 1.0f / ((((1036831949u | _3735) & 2147483647u) == 0u) ? asfloat(1036831949u & _3735) : max(0.100000001490116119384765625f, _3733));
                    precise float _3751 = (-2.0f) * _3749;
                    precise float _3752 = _3751 + 3.0f;
                    precise float _3753 = _3749 * _3749;
                    float _3755 = (_3749 == 0.0f) ? 0.0f : _3753;
                    precise float _3756 = (-5.0f) * _3755;
                    float _3760 = asfloat(_1346 ? asuint(mad(0.5f, asfloat(_1346 ? asuint(((_1385 & 2147483647u) == 0u) ? asfloat(_1385) : min(_1381, _1382)) : asuint(_1329)), asfloat(_1346 ? asuint((_1412 == 0.0f) ? 0.0f : _1413) : 0u))) : 0u);
                    precise float _3761 = _3760 + _649;
                    uint _3762 = asuint(_3761);
                    precise float _3763 = 8.5f + _3760;
                    uint _3765 = _271 & 65535u;
                    uint64_t _3771 = (uint64_t(_267) | (uint64_t(_3765) << 32ull)) >> 8ull;
                    uint _3773 = uint(_3771);
                    float _3783 = (((981668463u | _3762) & 2147483647u) == 0u) ? asfloat(981668463u & _3762) : max(0.001000000047497451305389404296875f, _3761);
                    precise float _3786 = mad(0.20000000298023223876953125f, _3750, _3763) + _3783;
                    uint _3787 = WaveReadLaneAt(_3773, firstbitlow(_3742.x));
                    float _3788 = mad((_3755 == 0.0f) ? 0.0f : _3756, _3752, _3786);
                    uint64_t _3791 = uint64_t(_3787) << 8ull;
                    uint _3795 = uint(_3791) | 48u;
                    uint _3802 = countbits((WaveGetLaneIndex() >= 32u) ? 4294967295u : ((1u << (WaveGetLaneIndex() & 31u)) - 1u));
                    uint _3807 = min(((_3795 >> 16u) | ((uint(_3791 >> 32ull) & 255u) << 16u)), 2097151u);
                    uint _3810 = min((_3807 << 3u), 2147483584u) >> 2u;
                    float2 _3817 = asfloat(uint2(0u, 0u));
                    uint _3820 = asuint(_3817.x);
                    uint _3830 = min((_272 + _3820), NULL_SLOT);
                    uint _3840 = 1u;
                    bool _3841 = int(_3840) > int(0u);
                    uint4 _3842 = WaveActiveBallot(_3841);
                    uint _3843 = _3842.x;
                    uint _7164;
                    uint _7165;
                    uint _7166;
                    uint _7167;
                    uint _7168;
                    uint _7169;
                    uint _7170;
                    uint _7171;
                    uint _7172;
                    uint _7173;
                    bool _47487;
                    bool _48922;
                    if (_3841)
                    {
                        // site 0 (console E 0x1da8, X 0x2c58): the walk is a host ray query of scene0; the root load before
                        // it (header +48) is the constant 1. The header comment says what each value is.
                        {
                            float3 rq_origin = float3(asfloat(_3728), asfloat(_3729), asfloat(_3730));
                            float3 rq_direction = float3(_1990, _1992, _2002);
                            float rq_tmin = max(_3783, 0.0f);
                            float rq_tmax = asfloat(1166016512u);
                            bool rq_hit = false;
                            float rq_t = 0.0f;
                            float2 rq_bary = 0.0f.xx;
                            bool rq_front = false;
                            uint rq_count = 0u;
                            if ((rq_tmin < rq_tmax) && !isnan(_3783) && !any(isnan(rq_origin)) && !any(isnan(rq_direction)))
                            {
                                RayQuery<RAY_FLAG_ACCEPT_FIRST_HIT_AND_END_SEARCH | RAY_FLAG_SKIP_PROCEDURAL_PRIMITIVES> rq;
                                RayDesc rq_ray = { rq_origin, rq_tmin, rq_direction, rq_tmax };
                                rq.TraceRayInline(scene0, RAY_FLAG_ACCEPT_FIRST_HIT_AND_END_SEARCH | RAY_FLAG_SKIP_PROCEDURAL_PRIMITIVES, 0xE5u, rq_ray);
                                while (rq.Proceed())
                                {
                                    // the walk's stop (console 0x2b7c): the lane leaves where 65535u > its count of passes fails
                                    if (!(65535u > rq_count))
                                    {
                                        rq.Abort();
                                        break;
                                    }
                                    rq_count = rq_count + 1u;
                                    // a non-opaque candidate: the body decides; its commit ends the walk (accept-first)
                                    if ((rq.CandidateType() == CANDIDATE_NON_OPAQUE_TRIANGLE) && site0_commits(rq.CandidateTriangleRayT(),
                                        rq.CandidateInstanceID(), rq.CandidateInstanceContributionToHitGroupIndex(), rq.CandidateGeometryIndex(), _164, _1992, _3729, _1990, _3728, _2002, _3730, _64))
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
                            _7164 = rq_hit ? asuint(rq_bary.y) : 0u; // v46 BaryJ
                            _7165 = rq_hit ? asuint(rq_bary.x) : 0u; // v48 BaryI
                            _7166 = rq_count; // v50 count
                            _7167 = rq_hit ? 1u : 0u; // v51 Hit
                            _7168 = rq_hit ? 1u : 0u; // v52 Instance
                            _7169 = rq_hit ? asuint(rq_t) : 1166016512u; // v54 CommittedTOrEntry
                            _7170 = rq_hit ? (rq_front ? 254u : 255u) : 0u; // v56 HitKind
                            _7171 = _3305; // the walk's scratch: its value at E
                            _7172 = _3306; // the walk's scratch: its value at E
                            _7173 = _3311; // the walk's scratch: its value at E
                            _48922 = false; // as at a walk left normally
                            _47487 = true; // as at a walk left normally
                        }
                    }
                    else
                    {
                        _7164 = 0u;
                        _7165 = 0u;
                        _7166 = 0u;
                        _7167 = 0u;
                        _7168 = 0u;
                        _7169 = 1166016512u;
                        _7170 = 0u;
                        _7171 = _3305;
                        _7172 = _3306;
                        _7173 = _3311;
                        _48922 = false;
                        _47487 = true;
                    }
                    uint _48359;
                    uint _48363;
                    uint _48367;
                    uint _48371;
                    uint _48375;
                    uint _48379;
                    bool _48934;
                    bool _48960;
                    if (_47487)
                    {
                        uint _10827;
                        uint _10828;
                        uint _10829;
                        uint _10830;
                        uint _10831;
                        uint _10832;
                        uint _10833;
                        uint _10834;
                        uint _10835;
                        uint _10836;
                        uint _10837;
                        uint _10838;
                        uint _10839;
                        bool _47498;
                        bool _48928;
                        if (0u != _7167)
                        {
                            uint _7176 = _267 & 4294967040u;
                            uint _7177 = _3765 & 255u;
                            uint64_t _7179 = uint64_t(_7168 >> 3u) << 6ull;
                            uint _7180 = uint(_7179);
                            uint _7183 = _7180 + _7176;
                            uint _7189 = 52u | _7183;
                            uint _7192 = (((_7177 + uint(_7179 >> 32ull)) + uint(_7183 < _7180)) & 255u) << 16u;
                            uint _7194 = min(((_7189 >> 16u) | _7192), 2097151u);
                            uint _7197 = min((_7194 << 3u), 2147483584u) >> 2u;
                            float2 _7204 = asfloat(uint2(0u, 0u));
                            uint _7207 = asuint(_7204.x);
                            uint _7217 = min((_272 + _7207), NULL_SLOT);
                            uint _7224 = rt_contribution;
                            uint _7320;
                            uint _7321;
                            if (!(0u != _7168))
                            {
                                _7320 = 0u;
                                _7321 = _7171;
                            }
                            else
                            {
                                uint _7229 = 60u | _7183;
                                uint _7232 = min(((_7229 >> 16u) | _7192), 2097151u);
                                uint _7235 = min((_7232 << 3u), 2147483584u) >> 2u;
                                float2 _7242 = asfloat(uint2(0u, 0u));
                                uint _7245 = asuint(_7242.x);
                                uint _7255 = min((_272 + _7245), NULL_SLOT);
                                uint _7262 = 0u;
                                uint64_t _7267 = uint64_t(_7167 >> 3u) << 6ull;
                                uint _7270 = uint(_7267 >> 32ull);
                                uint64_t _7272 = uint64_t(asuint(asfloat(_7262))) << 8ull;
                                uint _7273 = uint(_7272);
                                uint _7276 = _7273 + uint(_7267);
                                uint _7281 = 48u | _7276;
                                uint _7286 = min(((_7281 >> 16u) | ((((uint(_7272 >> 32ull) + _7270) + uint(_7276 < _7273)) & 255u) << 16u)), 2097151u);
                                uint _7289 = min((_7286 << 3u), 2147483584u) >> 2u;
                                float2 _7296 = asfloat(uint2(0u, 0u));
                                uint _7299 = asuint(_7296.x);
                                uint _7309 = min((_272 + _7299), NULL_SLOT);
                                _7320 = asuint(asfloat((rt_geometry << 8u))) >> 8u;
                                _7321 = _7270;
                            }
                            bool _7322 = 254u != _7170;
                            float _7323 = asfloat(_7169);
                            bool _7324 = 0.4000000059604644775390625f > _7323;
                            uint _7326 = _7320 + (16383u & asuint(asfloat(_7224)));
                            uint _48532;
                            uint _48535;
                            uint _48538;
                            uint _48541;
                            uint _48544;
                            uint _48547;
                            uint _48550;
                            uint _48553;
                            uint _48556;
                            uint _48559;
                            uint _48562;
                            uint _48565;
                            uint _48568;
                            bool _48927;
                            bool _48965;
                            if (_7322 ? (!_7324) : true)
                            {
                                _48532 = _7169;
                                _48535 = _7164;
                                _48538 = _7165;
                                _48541 = _7166;
                                _48544 = _7167;
                                _48547 = _7168;
                                _48550 = _7326;
                                _48553 = _7169;
                                _48556 = _7321;
                                _48559 = _7172;
                                _48562 = _7173;
                                _48565 = 0u;
                                _48568 = 0u;
                                _48927 = _48922;
                                _48965 = true;
                            }
                            else
                            {
                                uint _7332 = min((((_164 + 256u) >> 5u) << 2u), 2147483584u);
                                uint _7337 = asuint(asfloat(table_lists.Load<uint>((_7332 >> 2u) * 4 + 0)));
                                uint _7338 = min(_7337, NULL_SLOT);
                                uint _7347 = asuint(asfloat(view_shifts.Load<uint>((min((min(_7337, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                                uint _7348 = _7326 * 116u;
                                uint _7349 = _7348 + _7347;
                                uint _48531;
                                uint _48534;
                                uint _48537;
                                uint _48540;
                                uint _48543;
                                uint _48546;
                                uint _48549;
                                uint _48552;
                                uint _48555;
                                uint _48558;
                                uint _48561;
                                uint _48564;
                                uint _48567;
                                bool _48926;
                                bool _48964;
                                if (1u == (1u & (asuint(asfloat(heap_ByteAddressBuffer(_7338).Load<uint>((min(((_7349 < _7347) ? _7348 : _7349), 2147483584u) >> 2u) * 4 + 0))) >> 13u)))
                                {
                                    bool _7361 = _7322 && _7324;
                                    uint4 _7362 = WaveActiveBallot(_7361);
                                    uint _7365 = WaveReadLaneAt(_3773, firstbitlow(_7362.x));
                                    precise float _7366 = 0.001000000047497451305389404296875f + _7323;
                                    uint64_t _7368 = uint64_t(_7365) << 8ull;
                                    float _7373 = mad(_7366, _2002, asfloat(_3730));
                                    uint _7374 = uint(_7368) | 48u;
                                    float _7376 = mad(_7366, _1992, asfloat(_3729));
                                    uint _7381 = min(((_7374 >> 16u) | ((uint(_7368 >> 32ull) & 255u) << 16u)), 2097151u);
                                    uint _7384 = min((_7381 << 3u), 2147483584u) >> 2u;
                                    float2 _7391 = asfloat(uint2(0u, 0u));
                                    uint _7394 = asuint(_7391.x);
                                    uint _7404 = min((_272 + _7394), NULL_SLOT);
                                    uint _7413 = 1u;
                                    float _7415 = mad(_7366, _1990, asfloat(_3728));
                                    bool _7416 = int(_7413) > int(0u);
                                    uint4 _7419 = WaveActiveBallot(_7322 && (_7324 && _7416));
                                    uint _7420 = _7419.x;
                                    uint _10803;
                                    uint _10804;
                                    uint _10805;
                                    uint _10806;
                                    uint _10807;
                                    uint _10808;
                                    uint _10809;
                                    uint _10810;
                                    uint _10811;
                                    uint _10812;
                                    uint _10813;
                                    bool _47500;
                                    bool _48925;
                                    if (_7416)
                                    {
                                        // site 1 (console E 0x2e48, X 0x3cd0): the walk is a host ray query of scene0; the root load before
                                        // it (header +48) is the constant 1. The header comment says what each value is.
                                        {
                                            float3 rq_origin = float3(_7415, _7376, _7373);
                                            float3 rq_direction = float3(_1990, _1992, _2002);
                                            float rq_tmin = max(_3783, 0.0f);
                                            float rq_tmax = asfloat(1166016512u);
                                            bool rq_hit = false;
                                            float rq_t = 0.0f;
                                            float2 rq_bary = 0.0f.xx;
                                            bool rq_front = false;
                                            uint rq_count = 0u;
                                            if ((rq_tmin < rq_tmax) && !isnan(_3783) && !any(isnan(rq_origin)) && !any(isnan(rq_direction)))
                                            {
                                                RayQuery<RAY_FLAG_ACCEPT_FIRST_HIT_AND_END_SEARCH | RAY_FLAG_SKIP_PROCEDURAL_PRIMITIVES> rq;
                                                RayDesc rq_ray = { rq_origin, rq_tmin, rq_direction, rq_tmax };
                                                rq.TraceRayInline(scene0, RAY_FLAG_ACCEPT_FIRST_HIT_AND_END_SEARCH | RAY_FLAG_SKIP_PROCEDURAL_PRIMITIVES, 0xE5u, rq_ray);
                                                while (rq.Proceed())
                                                {
                                                    // the walk's stop (console 0x3bfc): the lane leaves where 65535u > its count of passes fails
                                                    if (!(65535u > rq_count))
                                                    {
                                                        rq.Abort();
                                                        break;
                                                    }
                                                    rq_count = rq_count + 1u;
                                                    // a non-opaque candidate: the body decides; its commit ends the walk (accept-first)
                                                    if ((rq.CandidateType() == CANDIDATE_NON_OPAQUE_TRIANGLE) && site1_commits(rq.CandidateTriangleRayT(),
                                                        rq.CandidateInstanceID(), rq.CandidateInstanceContributionToHitGroupIndex(), rq.CandidateGeometryIndex(), _7332, _1992, _7376, _1990, _7415, _164, _2002, _7373, _64))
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
                                            _10803 = rq_hit ? asuint(rq_bary.y) : _7164; // v46 BaryJ
                                            _10804 = rq_hit ? asuint(rq_bary.x) : _7165; // v48 BaryI
                                            _10805 = rq_count; // v50 count
                                            _10806 = rq_hit ? 1u : 0u; // v51 Hit
                                            _10807 = rq_hit ? 1u : 0u; // v52 Instance
                                            _10808 = rq_hit ? asuint(rq_t) : 1166016512u; // v58 CommittedTOrEntry
                                            _10809 = _7321; // the walk's scratch: its value at E
                                            _10810 = _7172; // the walk's scratch: its value at E
                                            _10811 = _7173; // the walk's scratch: its value at E
                                            _10812 = 0u; // the walk's scratch: its value at E
                                            _10813 = 0u; // the walk's scratch: its value at E
                                            _48925 = _48922; // as at a walk left normally
                                            _47500 = true; // as at a walk left normally
                                        }
                                    }
                                    else
                                    {
                                        _10803 = _7164;
                                        _10804 = _7165;
                                        _10805 = 0u;
                                        _10806 = 0u;
                                        _10807 = 0u;
                                        _10808 = 1166016512u;
                                        _10809 = _7321;
                                        _10810 = _7172;
                                        _10811 = _7173;
                                        _10812 = 0u;
                                        _10813 = 0u;
                                        _48925 = _48922;
                                        _47500 = true;
                                    }
                                    uint _48530;
                                    uint _48533;
                                    uint _48536;
                                    uint _48539;
                                    uint _48542;
                                    uint _48545;
                                    uint _48548;
                                    uint _48551;
                                    uint _48554;
                                    uint _48557;
                                    uint _48560;
                                    uint _48563;
                                    uint _48566;
                                    bool _48963;
                                    if (_47500)
                                    {
                                        _48530 = 3296329728u;
                                        _48533 = _10803;
                                        _48536 = _10804;
                                        _48539 = _10805;
                                        _48542 = _10806;
                                        _48545 = _10807;
                                        _48548 = _7326;
                                        _48551 = _10808;
                                        _48554 = _10809;
                                        _48557 = _10810;
                                        _48560 = _10811;
                                        _48563 = _10812;
                                        _48566 = _10813;
                                        _48963 = true;
                                    }
                                    else
                                    {
                                        _48530 = _189;
                                        _48533 = _189;
                                        _48536 = _189;
                                        _48539 = _189;
                                        _48542 = _189;
                                        _48545 = _189;
                                        _48548 = _189;
                                        _48551 = _189;
                                        _48554 = _189;
                                        _48557 = _189;
                                        _48560 = _189;
                                        _48563 = _189;
                                        _48566 = _189;
                                        _48963 = false;
                                    }
                                    _48531 = _48530;
                                    _48534 = _48533;
                                    _48537 = _48536;
                                    _48540 = _48539;
                                    _48543 = _48542;
                                    _48546 = _48545;
                                    _48549 = _48548;
                                    _48552 = _48551;
                                    _48555 = _48554;
                                    _48558 = _48557;
                                    _48561 = _48560;
                                    _48564 = _48563;
                                    _48567 = _48566;
                                    _48926 = _48925;
                                    _48964 = _48963;
                                }
                                else
                                {
                                    _48531 = _7169;
                                    _48534 = _7164;
                                    _48537 = _7165;
                                    _48540 = _7166;
                                    _48543 = _7167;
                                    _48546 = _7168;
                                    _48549 = _7326;
                                    _48552 = _7169;
                                    _48555 = _7321;
                                    _48558 = _7172;
                                    _48561 = _7173;
                                    _48564 = 0u;
                                    _48567 = 0u;
                                    _48926 = _48922;
                                    _48964 = true;
                                }
                                _48532 = _48531;
                                _48535 = _48534;
                                _48538 = _48537;
                                _48541 = _48540;
                                _48544 = _48543;
                                _48547 = _48546;
                                _48550 = _48549;
                                _48553 = _48552;
                                _48556 = _48555;
                                _48559 = _48558;
                                _48562 = _48561;
                                _48565 = _48564;
                                _48568 = _48567;
                                _48927 = _48926;
                                _48965 = _48964;
                            }
                            _10827 = _48532;
                            _10828 = _48535;
                            _10829 = _48538;
                            _10830 = _48541;
                            _10831 = _48544;
                            _10832 = _48547;
                            _10833 = _48550;
                            _10834 = _48553;
                            _10835 = _48556;
                            _10836 = _48559;
                            _10837 = _48562;
                            _10838 = _48565;
                            _10839 = _48568;
                            _48928 = _48927;
                            _47498 = _48965;
                        }
                        else
                        {
                            _10827 = 3296329728u;
                            _10828 = _7164;
                            _10829 = _7165;
                            _10830 = _7166;
                            _10831 = _7167;
                            _10832 = _7168;
                            _10833 = 0u;
                            _10834 = _7169;
                            _10835 = _7171;
                            _10836 = _7172;
                            _10837 = _7173;
                            _10838 = 0u;
                            _10839 = 0u;
                            _48928 = _48922;
                            _47498 = true;
                        }
                        uint _48358;
                        uint _48362;
                        uint _48366;
                        uint _48370;
                        uint _48374;
                        uint _48378;
                        bool _48933;
                        bool _48959;
                        if (_47498)
                        {
                            uint _14343;
                            uint _14344;
                            uint _14345;
                            uint _14346;
                            uint _14347;
                            uint _14348;
                            uint _14349;
                            uint _14350;
                            uint _14351;
                            uint _14352;
                            bool _47510;
                            bool _48932;
                            if (0u == _10831)
                            {
                                uint4 _10841 = WaveActiveBallot(true);
                                uint _10844 = 516u | _3579;
                                uint _10846 = _274 & 65535u;
                                uint64_t _10851 = (uint64_t(_273) | (uint64_t(_10846) << 32ull)) >> 8ull;
                                uint _10852 = uint(_10851);
                                uint _10854 = uint(_10851 >> 32ull);
                                uint _10855 = WaveReadLaneAt(_10852, firstbitlow(_10841.x));
                                uint64_t _10857 = uint64_t(_10855) << 8ull;
                                uint _10861 = uint(_10857) | 48u;
                                uint _10866 = min(((_10861 >> 16u) | ((uint(_10857 >> 32ull) & 255u) << 16u)), 2097151u);
                                uint _10869 = min((_10866 << 3u), 2147483584u) >> 2u;
                                float2 _10876 = asfloat(uint2(0u, 0u));
                                uint _10879 = asuint(_10876.x);
                                uint _10889 = min((_272 + _10879), NULL_SLOT);
                                uint _10898 = 1u;
                                bool _10899 = int(_10898) > int(0u);
                                uint4 _10900 = WaveActiveBallot(_10899);
                                uint _10901 = _10900.x;
                                uint _48389;
                                uint _48391;
                                uint _48393;
                                uint _48395;
                                uint _48397;
                                uint _48399;
                                uint _48401;
                                uint _48403;
                                uint _48405;
                                uint _48407;
                                bool _48931;
                                bool _48969;
                                if (_10899)
                                {
                                    // site 2 (console E 0x3dc8, X 0x4cc0): the walk is a host ray query of scene1; the root load before
                                    // it (header +48) is the constant 1. The header comment says what each value is.
                                    {
                                        float3 rq_origin = float3(asfloat(_3728), asfloat(_3729), asfloat(_3730));
                                        float3 rq_direction = float3(_1990, _1992, _2002);
                                        float rq_tmin = max(_3788, 0.0f);
                                        float rq_tmax = asfloat(1166016512u);
                                        bool rq_hit = false;
                                        float rq_t = 0.0f;
                                        float2 rq_bary = 0.0f.xx;
                                        bool rq_front = false;
                                        uint rq_count = 0u;
                                        if ((rq_tmin < rq_tmax) && !isnan(_3788) && !any(isnan(rq_origin)) && !any(isnan(rq_direction)))
                                        {
                                            RayQuery<RAY_FLAG_ACCEPT_FIRST_HIT_AND_END_SEARCH | RAY_FLAG_SKIP_PROCEDURAL_PRIMITIVES> rq;
                                            RayDesc rq_ray = { rq_origin, rq_tmin, rq_direction, rq_tmax };
                                            rq.TraceRayInline(scene1, _10844, 0xA0u, rq_ray);
                                            while (rq.Proceed())
                                            {
                                                // the walk's stop (console 0x4bec): the lane leaves where 65535u > its count of passes fails
                                                if (!(65535u > rq_count))
                                                {
                                                    rq.Abort();
                                                    break;
                                                }
                                                rq_count = rq_count + 1u;
                                                // a non-opaque candidate: the body decides; its commit ends the walk (accept-first)
                                                if ((rq.CandidateType() == CANDIDATE_NON_OPAQUE_TRIANGLE) && site2_commits(rq.CandidateTriangleRayT(),
                                                    rq.CandidateInstanceID(), rq.CandidateInstanceContributionToHitGroupIndex(), rq.CandidateGeometryIndex(), _164, _1992, _3729, _1990, _3728, _2002, _3730, _64))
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
                                        _48389 = rq_hit ? asuint(rq_bary.y) : _10828; // v46 BaryJ
                                        _48391 = rq_hit ? asuint(rq_bary.x) : _10829; // v48 BaryI
                                        _48393 = rq_count; // v50 count
                                        _48395 = rq_hit ? 1u : 0u; // v51 Hit
                                        _48397 = rq_hit ? 1u : 0u; // v52 Instance
                                        _48399 = rq_hit ? asuint(rq_t) : 1166016512u; // v54 CommittedTOrEntry
                                        _48401 = _10852; // the walk's scratch: its value at E
                                        _48403 = _10854; // the walk's scratch: its value at E
                                        _48405 = _10836; // the walk's scratch: its value at E
                                        _48407 = _10837; // the walk's scratch: its value at E
                                        _48931 = _48928; // as at a walk left normally
                                        _48969 = true; // as at a walk left normally
                                    }
                                }
                                else
                                {
                                    _48389 = _10828;
                                    _48391 = _10829;
                                    _48393 = 0u;
                                    _48395 = 0u;
                                    _48397 = 0u;
                                    _48399 = 1166016512u;
                                    _48401 = _10852;
                                    _48403 = _10854;
                                    _48405 = _10836;
                                    _48407 = _10837;
                                    _48931 = _48928;
                                    _48969 = true;
                                }
                                _14343 = _48389;
                                _14344 = _48391;
                                _14345 = _48393;
                                _14346 = _48395;
                                _14347 = _48397;
                                _14348 = _48399;
                                _14349 = _48401;
                                _14350 = _48403;
                                _14351 = _48405;
                                _14352 = _48407;
                                _48932 = _48931;
                                _47510 = _48969;
                            }
                            else
                            {
                                _14343 = _10828;
                                _14344 = _10829;
                                _14345 = _10830;
                                _14346 = _10831;
                                _14347 = _10832;
                                _14348 = _10834;
                                _14349 = _3773;
                                _14350 = uint(_3771 >> 32ull);
                                _14351 = _10836;
                                _14352 = _10837;
                                _48932 = _48928;
                                _47510 = true;
                            }
                            uint _48357;
                            uint _48361;
                            uint _48365;
                            uint _48369;
                            uint _48373;
                            uint _48377;
                            bool _48958;
                            if (_47510)
                            {
                                bool _14354 = 65534u < _14345;
                                bool _14358 = 0u != _14346;
                                bool _14360 = 0u != (_14358 ? ((4u > (4u & _14346)) ? 1u : 2u) : 0u);
                                uint _14637;
                                uint _14638;
                                uint _14639;
                                uint _14640;
                                uint _14641;
                                uint _14642;
                                if (_14354 ? false : (!_14360))
                                {
                                    _14637 = _10827;
                                    _14638 = 0u;
                                    _14639 = 0u;
                                    _14640 = 0u;
                                    _14641 = 0u;
                                    _14642 = _10833;
                                }
                                else
                                {
                                    uint64_t _14368 = (uint64_t(_14349) | (uint64_t(_14350) << 32ull)) << 8ull;
                                    uint64_t _14373 = uint64_t(_14347 >> 3u) << 6ull;
                                    uint _14374 = uint(_14373);
                                    uint _14378 = _14374 + uint(_14368);
                                    bool _14379 = _14378 < _14374;
                                    bool _14385 = 0u != _14347;
                                    uint _14386 = 52u | _14378;
                                    uint _14389 = (((uint(_14373 >> 32ull) + (255u & uint(_14368 >> 32ull))) + uint(_14354 ? _14379 : (_14360 && _14379))) & 255u) << 16u;
                                    uint _14391 = min(((_14386 >> 16u) | _14389), 2097151u);
                                    uint _14394 = min((_14391 << 3u), 2147483584u) >> 2u;
                                    float2 _14401 = asfloat(uint2(0u, 0u));
                                    uint _14404 = asuint(_14401.x);
                                    uint _14414 = min((_272 + _14404), NULL_SLOT);
                                    uint _14421 = rt_contribution;
                                    bool _14426 = _14358 ? (!_14385) : true;
                                    bool _14428 = _14354 ? _14426 : (_14360 ? _14426 : true);
                                    uint _14524;
                                    if (_14428)
                                    {
                                        _14524 = 0u;
                                    }
                                    else
                                    {
                                        uint _14429 = 60u | _14378;
                                        uint _14433 = min(((_14429 >> 16u) | _14389), 2097151u);
                                        uint _14436 = min((_14433 << 3u), 2147483584u) >> 2u;
                                        float2 _14443 = asfloat(uint2(0u, 0u));
                                        uint _14446 = asuint(_14443.x);
                                        uint _14456 = min((_272 + _14446), NULL_SLOT);
                                        uint _14463 = 0u;
                                        uint64_t _14467 = uint64_t(_14346 >> 3u) << 6ull;
                                        uint64_t _14472 = uint64_t(asuint(asfloat(_14463))) << 8ull;
                                        uint _14473 = uint(_14472);
                                        uint _14476 = _14473 + uint(_14467);
                                        bool _14479 = _14358 && (_14385 && (_14476 < _14473));
                                        uint _14485 = 48u | _14476;
                                        uint _14490 = min(((_14485 >> 16u) | ((((uint(_14472 >> 32ull) + uint(_14467 >> 32ull)) + uint(_14354 ? _14479 : (_14360 && _14479))) & 255u) << 16u)), 2097151u);
                                        uint _14493 = min((_14490 << 3u), 2147483584u) >> 2u;
                                        float2 _14500 = asfloat(uint2(0u, 0u));
                                        uint _14503 = asuint(_14500.x);
                                        uint _14513 = min((_272 + _14503), NULL_SLOT);
                                        _14524 = asuint(asfloat((rt_geometry << 8u))) >> 8u;
                                    }
                                    uint _14525 = _14524 + (16383u & asuint(asfloat(_14421)));
                                    uint _48382;
                                    uint _48384;
                                    uint _48385;
                                    uint _48386;
                                    uint _48387;
                                    if (_14428)
                                    {
                                        _48382 = _14348;
                                        _48384 = _14343;
                                        _48385 = _14344;
                                        _48386 = 4294967295u;
                                        _48387 = _14525;
                                    }
                                    else
                                    {
                                        uint _14526 = 60u | _14378;
                                        uint _14527 = 7u & _14346;
                                        uint _14530 = min(((_14526 >> 16u) | _14389), 2097151u);
                                        uint _14533 = min((_14530 << 3u), 2147483584u) >> 2u;
                                        float2 _14540 = asfloat(uint2(0u, 0u));
                                        uint _14543 = asuint(_14540.x);
                                        uint _14553 = min((_272 + _14543), NULL_SLOT);
                                        uint _14560 = 0u;
                                        uint64_t _14568 = uint64_t(_14346 >> 3u) << 6ull;
                                        bool _14573 = _14358 && (_14385 && (2u > _14527));
                                        uint _14576 = (_14354 ? _14573 : (_14360 && _14573)) ? ((_14527 << 2u) + 52u) : 52u;
                                        uint _14577 = _14576 + uint(_14568);
                                        bool _14580 = _14358 && (_14385 && (_14577 < _14576));
                                        uint64_t _14586 = uint64_t(asuint(asfloat(_14560))) << 8ull;
                                        uint _14590 = _14577 + uint(_14586);
                                        bool _14593 = _14358 && (_14385 && (_14590 < _14577));
                                        uint _14603 = min(((_14590 >> 16u) | (((((uint(_14568 >> 32ull) + uint(_14354 ? _14580 : (_14360 && _14580))) + uint(_14586 >> 32ull)) + uint(_14354 ? _14593 : (_14360 && _14593))) & 255u) << 16u)), 2097151u);
                                        uint _14606 = min((_14603 << 3u), 2147483584u) >> 2u;
                                        float2 _14613 = asfloat(uint2(0u, 0u));
                                        uint _14616 = asuint(_14613.x);
                                        uint _14626 = min((_272 + _14616), NULL_SLOT);
                                        _48382 = _14348;
                                        _48384 = _14343;
                                        _48385 = _14344;
                                        _48386 = asuint(asfloat(rt_primitive));
                                        _48387 = _14525;
                                    }
                                    _14637 = _48382;
                                    _14638 = 4294967295u;
                                    _14639 = _48384;
                                    _14640 = _48385;
                                    _14641 = _48386;
                                    _14642 = _48387;
                                }
                                uint _48356;
                                uint _48360;
                                uint _48364;
                                uint _48368;
                                uint _48372;
                                uint _48376;
                                if (4294967295u == _14638)
                                {
                                    uint _14647 = min((((_164 + 256u) >> 5u) << 2u), 2147483584u);
                                    uint _14652 = asuint(asfloat(table_lists.Load<uint>((_14647 >> 2u) * 4 + 0)));
                                    uint _14653 = min(_14652, NULL_SLOT);
                                    uint _14662 = asuint(asfloat(view_shifts.Load<uint>((min((min(_14652, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                                    uint _14667 = asuint(asfloat(table_lists.Load<uint>((_1044 >> 2u) * 4 + 0)));
                                    uint _14668 = min(_14667, NULL_SLOT);
                                    uint _14677 = asuint(asfloat(view_shifts.Load<uint>((min((min(_14667, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                                    uint _14678 = _14642 * 116u;
                                    uint _14679 = _14678 + 8u;
                                    uint _14680 = _14679 + _14662;
                                    uint _14689 = _14678 + _14662;
                                    uint _14698 = 1808u + _14677;
                                    uint _15305;
                                    if (asuint(asfloat(heap_ByteAddressBuffer(_14668).Load<uint>((min(((_14698 < _14677) ? 1808u : _14698), 2147483584u) >> 2u) * 4 + 0))) == asuint(asfloat(heap_ByteAddressBuffer(_14653).Load<uint>((min(((_14680 < _14662) ? _14679 : _14680), 2147483584u) >> 2u) * 4 + 0))))
                                    {
                                        uint _14713 = asuint(asfloat(table_lists.Load<uint>((_14647 >> 2u) * 4 + 0)));
                                        uint _14714 = min(_14713, NULL_SLOT);
                                        uint _14723 = asuint(asfloat(view_shifts.Load<uint>((min((min(_14713, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                                        uint _14724 = _14678 + 4u;
                                        uint _14725 = _14724 + _14723;
                                        uint _48381;
                                        if (0u == (8u & asuint(asfloat(heap_ByteAddressBuffer(_14714).Load<uint>((min(((_14725 < _14723) ? _14724 : _14725), 2147483584u) >> 2u) * 4 + 0)))))
                                        {
                                            uint _14740 = asuint(asfloat(table_lists.Load<uint>((_14647 >> 2u) * 4 + 0)));
                                            uint _14741 = min(_14740, NULL_SLOT);
                                            uint _14750 = asuint(asfloat(view_shifts.Load<uint>((min((min(_14740, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                                            uint _14751 = _14678 + 20u;
                                            uint _14752 = _14751 + _14750;
                                            uint _14760 = asuint(asfloat(heap_ByteAddressBuffer(_14741).Load<uint>((min(((_14752 < _14750) ? _14751 : _14752), 2147483584u) >> 2u) * 4 + 0)));
                                            bool _14761 = 0u == _14760;
                                            uint _14853;
                                            uint _14854;
                                            uint _14855;
                                            uint _14856;
                                            uint _14857;
                                            if (_14761)
                                            {
                                                uint _14766 = asuint(asfloat(table_lists.Load<uint>((_14647 >> 2u) * 4 + 0)));
                                                uint _14767 = min(_14766, NULL_SLOT);
                                                uint _14776 = asuint(asfloat(view_shifts.Load<uint>((min((min(_14766, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                                                uint _14777 = _14678 + 88u;
                                                uint _14779 = _14777 + _14776;
                                                uint _14787 = asuint(asfloat(heap_ByteAddressBuffer(_14767).Load<uint>((min(((_14779 < _14776) ? _14777 : _14779), 2147483584u) >> 2u) * 4 + 0)));
                                                uint _14791 = _14787 >> 9u;
                                                uint _14792 = _14787 >> 18u;
                                                float _14795 = float(510u & _14787);
                                                float _14802 = float(510u & _14791);
                                                float _14806 = exp2(float(int((_14787 >> 27u) - 24u)));
                                                float _14807 = asfloat((1u == (1u & _14787)) ? 3212836864u : 1065353216u);
                                                precise float _14808 = _14807 * _14795;
                                                float _14812 = ((_14807 == 0.0f) || (_14795 == 0.0f)) ? 0.0f : _14808;
                                                float _14815 = float(510u & _14792);
                                                float _14816 = asfloat((1u == (1u & _14791)) ? 3212836864u : 1065353216u);
                                                precise float _14817 = _14816 * _14802;
                                                float _14821 = ((_14816 == 0.0f) || (_14802 == 0.0f)) ? 0.0f : _14817;
                                                precise float _14823 = _14812 * _14806;
                                                bool _14825 = _14806 == 0.0f;
                                                float _14827 = ((_14812 == 0.0f) || _14825) ? 0.0f : _14823;
                                                precise float _14828 = _14821 * _14806;
                                                float _14831 = ((_14821 == 0.0f) || _14825) ? 0.0f : _14828;
                                                float _14832 = asfloat((1u == (1u & _14792)) ? 3212836864u : 1065353216u);
                                                precise float _14833 = _14832 * _14815;
                                                float _14837 = ((_14832 == 0.0f) || (_14815 == 0.0f)) ? 0.0f : _14833;
                                                precise float _14839 = _14827 * _14827;
                                                precise float _14842 = _14837 * _14806;
                                                float _14845 = ((_14837 == 0.0f) || _14825) ? 0.0f : _14842;
                                                float _14848 = mad(_14845, _14845, mad(_14831, _14831, (_14827 == 0.0f) ? 0.0f : _14839));
                                                _14853 = asuint(_14848);
                                                _14854 = asuint(_14845);
                                                _14855 = asuint(clamp(sqrt(_14848), 0.0f, 1.0f));
                                                _14856 = asuint(_14837);
                                                _14857 = asuint(_14802);
                                            }
                                            else
                                            {
                                                _14853 = _14639;
                                                _14854 = _14640;
                                                _14855 = 1065353216u;
                                                _14856 = _14760;
                                                _14857 = _14641;
                                            }
                                            uint _48380;
                                            if (_14761)
                                            {
                                                _48380 = _14855;
                                            }
                                            else
                                            {
                                                uint _14862 = asuint(asfloat(table_lists.Load<uint>((_14647 >> 2u) * 4 + 0)));
                                                uint _14863 = min(_14862, NULL_SLOT);
                                                uint _14872 = asuint(asfloat(view_shifts.Load<uint>((min((min(_14862, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                                                float _14873 = asfloat(_14854);
                                                precise float _14874 = 1.0f - _14873;
                                                float _14875 = asfloat(_14853);
                                                precise float _14876 = _14874 - _14875;
                                                uint _14877 = _14678 + 12u;
                                                uint _14878 = _14877 + _14872;
                                                uint _14887 = _14678 + 24u;
                                                uint _14888 = _14887 + _14872;
                                                uint _14896 = asuint(asfloat(heap_ByteAddressBuffer(_14863).Load<uint>((min(((_14888 < _14872) ? _14887 : _14888), 2147483584u) >> 2u) * 4 + 0)));
                                                uint _14897 = asuint(asfloat(heap_ByteAddressBuffer(_14863).Load<uint>((min(((_14878 < _14872) ? _14877 : _14878), 2147483584u) >> 2u) * 4 + 0))) << 5u;
                                                bool _14898 = int(0u) > int(_14896);
                                                uint _15051;
                                                uint _15052;
                                                uint _15053;
                                                uint _15054;
                                                if (_14898)
                                                {
                                                    uint _14900 = min((_14897 >> 5u), TITLE_LIMIT);
                                                    uint _14901 = min(_14900, NULL_SLOT);
                                                    uint _14905 = min((min(_14900, 2097151u) << 2u), 2147483584u);
                                                    uint _14912 = min(asuint(asfloat(view_shifts.Load<uint>((_14905 >> 2u) * 4 + 0))), 2147483584u) >> 2u;
                                                    float2 _14919 = asfloat(uint2(heap_ByteAddressBuffer(NonUniformResourceIndex(_14901)).Load<uint>(_14912 * 4 + 0), heap_ByteAddressBuffer(NonUniformResourceIndex(_14901)).Load<uint>((_14912 + 1u) * 4 + 0)));
                                                    uint _14927 = ((asuint(_14919.x) << 4u) & 2097136u) | 12u;
                                                    uint _14929 = (_14857 << 2u) + _14927;
                                                    uint _14934 = asuint(asfloat(view_shifts.Load<uint>((_14905 >> 2u) * 4 + 0)));
                                                    uint _14935 = _14929 + _14934;
                                                    uint _14943 = asuint(asfloat(heap_ByteAddressBuffer(NonUniformResourceIndex(_14901)).Load<uint>((min(((_14935 < _14934) ? _14929 : _14935), 2147483584u) >> 2u) * 4 + 0)));
                                                    uint _14951 = asuint(asfloat(view_shifts.Load<uint>((_14905 >> 2u) * 4 + 0)));
                                                    uint _14952 = 12u + (32752u & (_14943 >> 17u));
                                                    uint _14953 = _14952 + _14951;
                                                    uint _14957 = min(((_14953 < _14951) ? _14952 : _14953), 2147483584u) >> 2u;
                                                    float2 _14964 = asfloat(uint2(heap_ByteAddressBuffer(NonUniformResourceIndex(_14901)).Load<uint>(_14957 * 4 + 0), heap_ByteAddressBuffer(NonUniformResourceIndex(_14901)).Load<uint>((_14957 + 1u) * 4 + 0)));
                                                    uint _14978 = (_14927 + (asuint(_14919.y) << 2u)) + ((((asuint(_14964.x) << 2u) & 65536u) | (65535u & asuint(_14964.y))) << 1u);
                                                    uint _14980 = _14978 + (254u & (_14943 << 1u));
                                                    uint _14981 = 2147483644u & _14980;
                                                    uint _14987 = asuint(asfloat(view_shifts.Load<uint>((_14905 >> 2u) * 4 + 0)));
                                                    uint _14988 = _14981 + _14987;
                                                    uint _14996 = asuint(asfloat(heap_ByteAddressBuffer(NonUniformResourceIndex(_14901)).Load<uint>((min(((_14988 < _14987) ? _14981 : _14988), 2147483584u) >> 2u) * 4 + 0)));
                                                    uint _15003 = _14978 + (254u & (_14943 >> 6u));
                                                    uint _15006 = 2147483644u & _15003;
                                                    uint _15011 = asuint(asfloat(view_shifts.Load<uint>((_14905 >> 2u) * 4 + 0)));
                                                    uint _15012 = _15006 + _15011;
                                                    uint _15020 = asuint(asfloat(heap_ByteAddressBuffer(NonUniformResourceIndex(_14901)).Load<uint>((min(((_15012 < _15011) ? _15006 : _15012), 2147483584u) >> 2u) * 4 + 0)));
                                                    uint _15027 = _14978 + (254u & (_14943 >> 13u));
                                                    uint _15029 = 2147483644u & _15027;
                                                    uint _15035 = asuint(asfloat(view_shifts.Load<uint>((_14905 >> 2u) * 4 + 0)));
                                                    uint _15036 = _15029 + _15035;
                                                    uint _15044 = asuint(asfloat(heap_ByteAddressBuffer(NonUniformResourceIndex(_14901)).Load<uint>((min(((_15036 < _15035) ? _15029 : _15036), 2147483584u) >> 2u) * 4 + 0)));
                                                    uint _15048 = 1u & (_15027 >> 1u);
                                                    _15051 = _15048;
                                                    _15052 = (1u == (1u & (_14980 >> 1u))) ? (_14996 >> 16u) : (65535u & _14996);
                                                    _15053 = (1u == _15048) ? (_15044 >> 16u) : (65535u & _15044);
                                                    _15054 = (1u == (1u & (_15003 >> 1u))) ? (_15020 >> 16u) : (65535u & _15020);
                                                }
                                                else
                                                {
                                                    _15051 = _14897;
                                                    _15052 = _14857;
                                                    _15053 = _14896;
                                                    _15054 = asuint(_3788);
                                                }
                                                uint _15078;
                                                uint _15079;
                                                uint _15080;
                                                if (_14898)
                                                {
                                                    _15078 = _15052;
                                                    _15079 = _15053;
                                                    _15080 = _15054;
                                                }
                                                else
                                                {
                                                    uint _15058 = (2147483647u & _15053) + ((_15052 << 1u) + _15052);
                                                    uint _15061 = min(min((_15051 >> 5u), TITLE_LIMIT), NULL_SLOT);
                                                    _15078 = asuint(heap_Buffer_float4(NonUniformResourceIndex(_15061)).Load(min(_15058, 134217727u)).x);
                                                    _15079 = asuint(heap_Buffer_float4(NonUniformResourceIndex(_15061)).Load(min((2u + _15058), 134217727u)).x);
                                                    _15080 = asuint(heap_Buffer_float4(NonUniformResourceIndex(_15061)).Load(min((1u + _15058), 134217727u)).x);
                                                }
                                                uint _15085 = asuint(asfloat(table_lists.Load<uint>((_14647 >> 2u) * 4 + 0)));
                                                uint _15086 = min(_15085, NULL_SLOT);
                                                uint _15095 = asuint(asfloat(view_shifts.Load<uint>((min((min(_15085, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                                                uint _15097 = _14678 + 28u;
                                                uint _15098 = _15097 + _15095;
                                                uint _15102 = min(((_15098 < _15095) ? _15097 : _15098), 2147483584u) >> 2u;
                                                float2 _15109 = asfloat(uint2(heap_ByteAddressBuffer(_15086).Load<uint>(_15102 * 4 + 0), heap_ByteAddressBuffer(_15086).Load<uint>((_15102 + 1u) * 4 + 0)));
                                                uint _15111 = asuint(_15109.x);
                                                uint _15113 = asuint(_15109.y);
                                                uint _15119 = min(min(((_14856 << 5u) >> 5u), TITLE_LIMIT), NULL_SLOT);
                                                uint _15125 = asuint(heap_Buffer_float4(NonUniformResourceIndex(_15119)).Load(min((1u + ((_15078 + _15111) * _15113)), 134217727u)).x);
                                                uint _15128 = _15125 >> 9u;
                                                uint _15129 = _15125 >> 18u;
                                                float _15139 = float(510u & _15125);
                                                float _15141 = exp2(float(int((_15125 >> 27u) - 24u)));
                                                float _15143 = float(510u & _15128);
                                                float _15144 = float(510u & _15129);
                                                precise float _15146 = _15141 * _14876;
                                                float _15150 = ((_15141 == 0.0f) || (_14876 == 0.0f)) ? 0.0f : _15146;
                                                precise float _15154 = _15150 * _15139;
                                                bool _15155 = _15150 == 0.0f;
                                                float _15158 = (_15155 || (_15139 == 0.0f)) ? 0.0f : _15154;
                                                precise float _15159 = _15150 * _15143;
                                                float _15162 = (_15155 || (_15143 == 0.0f)) ? 0.0f : _15159;
                                                precise float _15164 = _15150 * _15144;
                                                float _15167 = (_15155 || (_15144 == 0.0f)) ? 0.0f : _15164;
                                                float _15168 = asfloat((1u == (1u & _15125)) ? 3212836864u : 1065353216u);
                                                precise float _15169 = _15158 * _15168;
                                                float _15174 = asfloat((1u == (1u & _15128)) ? 3212836864u : 1065353216u);
                                                precise float _15175 = _15162 * _15174;
                                                float _15180 = asfloat((1u == (1u & _15129)) ? 3212836864u : 1065353216u);
                                                precise float _15181 = _15167 * _15180;
                                                uint _15189 = asuint(heap_Buffer_float4(NonUniformResourceIndex(_15119)).Load(min((1u + ((_15080 + _15111) * _15113)), 134217727u)).x);
                                                uint _15192 = _15189 >> 18u;
                                                uint _15193 = _15189 >> 9u;
                                                float _15205 = exp2(float(int((_15189 >> 27u) - 24u)));
                                                float _15207 = float(510u & _15189);
                                                float _15208 = float(510u & _15193);
                                                float _15209 = float(510u & _15192);
                                                precise float _15211 = _15205 * _14873;
                                                float _15215 = ((_15205 == 0.0f) || (_14873 == 0.0f)) ? 0.0f : _15211;
                                                precise float _15218 = _15215 * _15207;
                                                bool _15219 = _15215 == 0.0f;
                                                precise float _15223 = _15215 * _15208;
                                                precise float _15228 = _15215 * _15209;
                                                uint _15241 = asuint(heap_Buffer_float4(NonUniformResourceIndex(_15119)).Load(min((1u + ((_15079 + _15111) * _15113)), 134217727u)).x);
                                                uint _15244 = _15241 >> 9u;
                                                uint _15245 = _15241 >> 18u;
                                                float _15248 = float(510u & _15241);
                                                float _15254 = float(510u & _15244);
                                                float _15257 = exp2(float(int((_15241 >> 27u) - 24u)));
                                                precise float _15261 = _15257 * _14875;
                                                float _15265 = ((_15257 == 0.0f) || (_14875 == 0.0f)) ? 0.0f : _15261;
                                                float _15266 = float(510u & _15245);
                                                precise float _15267 = _15265 * _15248;
                                                bool _15268 = _15265 == 0.0f;
                                                precise float _15272 = _15265 * _15254;
                                                precise float _15276 = _15265 * _15266;
                                                float _15281 = mad((_15268 || (_15248 == 0.0f)) ? 0.0f : _15267, asfloat((1u == (1u & _15241)) ? 3212836864u : 1065353216u), mad((_15219 || (_15207 == 0.0f)) ? 0.0f : _15218, asfloat((1u == (1u & _15189)) ? 3212836864u : 1065353216u), ((_15158 == 0.0f) || (_15168 == 0.0f)) ? 0.0f : _15169));
                                                float _15284 = mad((_15268 || (_15254 == 0.0f)) ? 0.0f : _15272, asfloat((1u == (1u & _15244)) ? 3212836864u : 1065353216u), mad((_15219 || (_15208 == 0.0f)) ? 0.0f : _15223, asfloat((1u == (1u & _15193)) ? 3212836864u : 1065353216u), ((_15162 == 0.0f) || (_15174 == 0.0f)) ? 0.0f : _15175));
                                                precise float _15285 = 20.0f * _15281;
                                                float _15288 = (_15281 == 0.0f) ? 0.0f : _15285;
                                                float _15290 = mad((_15268 || (_15266 == 0.0f)) ? 0.0f : _15276, asfloat((1u == (1u & _15245)) ? 3212836864u : 1065353216u), mad((_15219 || (_15209 == 0.0f)) ? 0.0f : _15228, asfloat((1u == (1u & _15192)) ? 3212836864u : 1065353216u), ((_15167 == 0.0f) || (_15180 == 0.0f)) ? 0.0f : _15181));
                                                precise float _15291 = 20.0f * _15284;
                                                float _15293 = (_15284 == 0.0f) ? 0.0f : _15291;
                                                precise float _15294 = _15288 * _15288;
                                                precise float _15297 = 20.0f * _15290;
                                                float _15299 = (_15290 == 0.0f) ? 0.0f : _15297;
                                                _48380 = asuint(clamp(sqrt(mad(_15299, _15299, mad(_15293, _15293, (_15288 == 0.0f) ? 0.0f : _15294))), 0.0f, 1.0f));
                                            }
                                            _48381 = _48380;
                                        }
                                        else
                                        {
                                            _48381 = 1065353216u;
                                        }
                                        _15305 = _48381;
                                    }
                                    else
                                    {
                                        _15305 = 0u;
                                    }
                                    bool _15307 = 3u == (23u & asuint(asfloat(heap_ByteAddressBuffer(_14653).Load<uint>((min(((_14689 < _14662) ? _14678 : _14689), 2147483584u) >> 2u) * 4 + 0))));
                                    _48356 = _14637;
                                    _48360 = 0u;
                                    _48364 = _15307 ? 0u : _15305;
                                    _48368 = uint(_15307);
                                    _48372 = _14351;
                                    _48376 = _14352;
                                }
                                else
                                {
                                    _48356 = _14637;
                                    _48360 = 1065353216u;
                                    _48364 = 0u;
                                    _48368 = 0u;
                                    _48372 = _14351;
                                    _48376 = _14352;
                                }
                                _48357 = _48356;
                                _48361 = _48360;
                                _48365 = _48364;
                                _48369 = _48368;
                                _48373 = _48372;
                                _48377 = _48376;
                                _48958 = true;
                            }
                            else
                            {
                                _48357 = _189;
                                _48361 = _189;
                                _48365 = _189;
                                _48369 = _189;
                                _48373 = _189;
                                _48377 = _189;
                                _48958 = false;
                            }
                            _48358 = _48357;
                            _48362 = _48361;
                            _48366 = _48365;
                            _48370 = _48369;
                            _48374 = _48373;
                            _48378 = _48377;
                            _48933 = _48932;
                            _48959 = _48958;
                        }
                        else
                        {
                            _48358 = _189;
                            _48362 = _189;
                            _48366 = _189;
                            _48370 = _189;
                            _48374 = _189;
                            _48378 = _189;
                            _48933 = _48928;
                            _48959 = false;
                        }
                        _48359 = _48358;
                        _48363 = _48362;
                        _48367 = _48366;
                        _48371 = _48370;
                        _48375 = _48374;
                        _48379 = _48378;
                        _48934 = _48933;
                        _48960 = _48959;
                    }
                    else
                    {
                        _48359 = _189;
                        _48363 = _189;
                        _48367 = _189;
                        _48371 = _189;
                        _48375 = _189;
                        _48379 = _189;
                        _48934 = _48922;
                        _48960 = false;
                    }
                    _15313 = _48359;
                    _15314 = _48363;
                    _15315 = _48367;
                    _15316 = _48371;
                    _15317 = _48375;
                    _15318 = _48379;
                    _48935 = _48934;
                    _47485 = _48960;
                }
                else
                {
                    _15313 = 0u;
                    _15314 = 0u;
                    _15315 = 0u;
                    _15316 = 0u;
                    _15317 = _3306;
                    _15318 = _3311;
                    _48935 = false;
                    _47485 = true;
                }
                uint _48286;
                uint _48288;
                bool _48955;
                if (_47485)
                {
                    float _15319 = asfloat(_3344);
                    precise float _15320 = 0.15915493667125701904296875f * _15319;
                    bool _15321 = 0u != _15316;
                    precise float _15323 = (-0.0f) - trunc(_15320);
                    float _15324 = mad(_15319, 0.15915493667125701904296875f, _15323);
                    uint4 _15325 = WaveActiveBallot(_15321);
                    precise float _15332 = _15324 - round(_15324);
                    float _15334 = (_15324 == 0.0f) ? _15324 : _15332;
                    precise float _15335 = _15334 * 6.283185482025146484375f;
                    float _15337 = abs(_15334);
                    precise float _15343 = 1.0f / ((_15337 == 0.25f) ? 0.0f : cos(_15335));
                    precise float _15344 = ((_15337 == 0.5f) ? 0.0f : sin(_15335)) * _15343;
                    float _15345 = asfloat(_15313);
                    precise float _15346 = _15344 * _15345;
                    float _15350 = ((_15344 == 0.0f) || (_15345 == 0.0f)) ? 0.0f : _15346;
                    uint _15351 = asuint(_15350);
                    uint _15387;
                    if (asfloat(_15315) <= ((((1028443341u | _15351) & 2147483647u) == 0u) ? asfloat(1028443341u & _15351) : max(0.0500000007450580596923828125f, _15350)))
                    {
                        uint _15367 = asuint(asfloat(table_lists.Load<uint>((_169 >> 2u) * 4 + 0)));
                        bool _15369 = (_15367 >> 31u) != 0u;
                        uint _15373 = min((_15369 ? HEAP_VIEW_SLOT : _15367), NULL_SLOT);
                        _15387 = (asuint(asfloat(uint2(_189, heap_ByteAddressBuffer(_15373).Load<uint>(((min(((_15369 ? (_15367 << 4u) : 0u) + 208u), 2147483584u) >> 2u) + 1u) * 4 + 0))).y) != 0u) ? 4294967295u : 0u;
                    }
                    else
                    {
                        _15387 = 4294967295u;
                    }
                    float4 _15396 = heap_Texture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((_1032 >> 2u) * 4 + 0))), NULL_SLOT)).Load(int3(uint2(_415, _416), 0u));
                    uint _15405 = asuint(asfloat(table_lists.Load<uint>((_139 >> 2u) * 4 + 0)));
                    uint _15413 = asuint(asfloat(view_shifts.Load<uint>((min((min(_15405, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                    uint _15414 = 28u + _15413;
                    uint _15417 = min(_15405, NULL_SLOT);
                    uint _15420 = min(((_15414 < _15413) ? 28u : _15414), 2147483584u) >> 2u;
                    float3 _15430 = asfloat(uint3(heap_ByteAddressBuffer(_15417).Load<uint>(_15420 * 4 + 0), heap_ByteAddressBuffer(_15417).Load<uint>((_15420 + 1u) * 4 + 0), heap_ByteAddressBuffer(_15417).Load<uint>((_15420 + 2u) * 4 + 0)));
                    float _15431 = _15430.x;
                    float _15432 = _15430.y;
                    float _15433 = _15430.z;
                    uint _15434 = 16u + _15413;
                    uint _15438 = min(((_15434 < _15413) ? 16u : _15434), 2147483584u) >> 2u;
                    float3 _15448 = asfloat(uint3(heap_ByteAddressBuffer(_15417).Load<uint>(_15438 * 4 + 0), heap_ByteAddressBuffer(_15417).Load<uint>((_15438 + 1u) * 4 + 0), heap_ByteAddressBuffer(_15417).Load<uint>((_15438 + 2u) * 4 + 0)));
                    float _15449 = _15448.x;
                    uint _15450 = asuint(_15449);
                    float _15451 = _15448.y;
                    float _15452 = _15448.z;
                    uint _15453 = asuint(_15452);
                    uint _15454 = 40u + _15413;
                    uint _15458 = min(((_15454 < _15413) ? 40u : _15454), 2147483584u) >> 2u;
                    float3 _15468 = asfloat(uint3(heap_ByteAddressBuffer(_15417).Load<uint>(_15458 * 4 + 0), heap_ByteAddressBuffer(_15417).Load<uint>((_15458 + 1u) * 4 + 0), heap_ByteAddressBuffer(_15417).Load<uint>((_15458 + 2u) * 4 + 0)));
                    float _15469 = _15468.x;
                    float _15470 = _15468.y;
                    float _15471 = _15468.z;
                    precise float _15484 = 255.0f * _15396.y;
                    precise float _15487 = 255.0f * _15396.z;
                    precise float _15490 = 255.0f * _15396.w;
                    uint _15499 = (uint((_15396.z == 0.0f) ? 0.0f : _15487) << 8u) | uint((_15396.y == 0.0f) ? 0.0f : _15484);
                    float _15508 = mad(0.0004884005174972116947174072265625f, float(4095u & _15499), -1.0f);
                    bool _15509 = 3u == (7u & asuint(heap_Texture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((_293 >> 2u) * 4 + 0))), NULL_SLOT)).Load(int3(uint2(_415, _416), 0u)).y));
                    float _15510 = mad(0.0004884005174972116947174072265625f, float((((uint((_15396.w == 0.0f) ? 0.0f : _15490) << 16u) | _15499) >> 12u) & 4095u), -1.0f);
                    precise float _15512 = 1.0f - abs(_15508);
                    precise float _15515 = _15512 - abs(_15510);
                    precise float _15516 = (-0.0f) - _15515;
                    float _15522 = clamp(((asuint(_15516) & 2147483647u) == 0u) ? _15516 : max(_15516, _15516), 0.0f, 1.0f);
                    precise float _15523 = (-0.0f) - _15522;
                    precise float _15526 = ((0.0f <= _15510) ? _15523 : _15522) + _15510;
                    bool _15530 = 4294967295u == _15387;
                    precise float _15531 = ((0.0f <= _15508) ? _15523 : _15522) + _15508;
                    precise float _15532 = _15526 * _15526;
                    bool _15533 = _15526 == 0.0f;
                    float _15535 = mad(_1177, _15431, mad(_1176, _15432, _15433));
                    uint _15539 = (WaveGetLaneIndex() & 3u) << 1u;
                    uint _15542 = WaveGetLaneIndex() & 4294967292u;
                    uint _15543 = _15542 | ((27u >> _15539) & 3u);
                    uint _15544 = WaveReadLaneAt(_15314, _15543);
                    float _15547 = rsqrt(mad(_15515, _15515, mad(_15531, _15531, _15533 ? 0.0f : _15532)));
                    uint _15548 = WaveReadLaneAt(_620, _15543);
                    precise float _15549 = _15526 * _15547;
                    bool _15550 = _15547 == 0.0f;
                    float _15552 = (_15533 || _15550) ? 0.0f : _15549;
                    precise float _15553 = _15531 * _15547;
                    precise float _15557 = _15547 * _15515;
                    uint _15564 = _15542 | ((78u >> _15539) & 3u);
                    uint _15565 = WaveReadLaneAt(_620, _15564);
                    precise float _15566 = _15535 * _15552;
                    uint _15571 = _15530 ? 0u : 1065353216u;
                    bool _15572 = 0.0f <= _15345;
                    uint _15576 = _15542 | ((177u >> _15539) & 3u);
                    uint _15577 = WaveReadLaneAt(_620, _15576);
                    precise float _15579 = 1.0f / _649;
                    uint _15580 = WaveReadLaneAt(_15314, _15576);
                    uint _15581 = WaveReadLaneAt(_15571, _15543);
                    uint _15583 = WaveReadLaneAt(_15314, _15564);
                    uint _15584 = WaveReadLaneAt(_15571, _15564);
                    precise float _15586 = 1.0f - abs(mad(mad(_1177, _15469, mad(_1176, _15470, _15471)), (_15550 || (_15515 == 0.0f)) ? 0.0f : _15557, mad(mad(_1177, _15449, mad(_1176, _15451, _15452)), ((_15531 == 0.0f) || _15550) ? 0.0f : _15553, ((_15535 == 0.0f) || (_15552 == 0.0f)) ? 0.0f : _15566)));
                    precise float _15587 = _15586 * _15586;
                    float _15589 = (_15586 == 0.0f) ? 0.0f : _15587;
                    uint _15590 = WaveReadLaneAt(_15571, _15576);
                    uint _15594 = asuint(mad(_15589, 0.01500000059604644775390625f, 0.0199999995529651641845703125f));
                    precise float _15598 = _15350 * _15579;
                    uint _15603 = _15509 ? 1024416809u : _15594;
                    uint _15605 = _15509 ? 1092616192u : asuint(mad(5.0f, _15589, 1.0f));
                    uint4 _15607 = WaveActiveBallot(_15572);
                    uint _15609 = countbits(_15607.x);
                    uint _15626;
                    if (_15609 != 0u)
                    {
                        precise float _15613 = 1.0f / (((_15350 == 0.0f) || (_15579 == 0.0f)) ? 0.0f : _15598);
                        precise float _15615 = 1.0f / float(_15609 & 255u);
                        float _15618 = WaveActiveSum(asfloat(_15572 ? asuint(_15613) : 0u));
                        precise float _15619 = _15618 * _15615;
                        precise float _15624 = 1.0f / (((_15618 == 0.0f) || (_15615 == 0.0f)) ? 0.0f : _15619);
                        _15626 = asuint(_15624);
                    }
                    else
                    {
                        _15626 = 0u;
                    }
                    uint _15628 = (_632 || _15321) ? 1065353216u : 1073741824u;
                    uint _16289;
                    uint _16290;
                    uint _16291;
                    uint _16292;
                    uint _16293;
                    uint _16294;
                    uint _16295;
                    if (_15530)
                    {
                        _16289 = _15450;
                        _16290 = _15453;
                        _16291 = _15594;
                        _16292 = _15317;
                        _16293 = _15318;
                        _16294 = 0u;
                        _16295 = _15314;
                    }
                    else
                    {
                        uint _15646 = asuint(asfloat(table_lists.Load<uint>((_139 >> 2u) * 4 + 0)));
                        uint _15647 = min(_15646, NULL_SLOT);
                        uint _15656 = asuint(asfloat(view_shifts.Load<uint>((min((min(_15646, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                        uint _15657 = 68u + _15656;
                        float _15664 = asfloat(heap_ByteAddressBuffer(_15647).Load<uint>((min(((_15657 < _15656) ? 68u : _15657), 2147483584u) >> 2u) * 4 + 0));
                        uint _15665 = 72u + _15656;
                        float _15672 = asfloat(heap_ByteAddressBuffer(_15647).Load<uint>((min(((_15665 < _15656) ? 72u : _15665), 2147483584u) >> 2u) * 4 + 0));
                        uint _15673 = 76u + _15656;
                        float _15680 = asfloat(heap_ByteAddressBuffer(_15647).Load<uint>((min(((_15673 < _15656) ? 76u : _15673), 2147483584u) >> 2u) * 4 + 0));
                        uint _15681 = 80u + _15656;
                        float _15688 = asfloat(heap_ByteAddressBuffer(_15647).Load<uint>((min(((_15681 < _15656) ? 80u : _15681), 2147483584u) >> 2u) * 4 + 0));
                        uint _15696 = asuint(asfloat(table_lists.Load<uint>((min(((_105 >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                        uint _15697 = min(_15696, NULL_SLOT);
                        uint _15706 = asuint(asfloat(view_shifts.Load<uint>((min((min(_15696, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                        float4 _15719 = heap_Texture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((min((((_105 + 256u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0))), NULL_SLOT)).Load(int3(uint2(_415, _416), 0u));
                        uint _15723 = 272u + _15706;
                        uint _15731 = 276u + _15706;
                        uint _15739 = 280u + _15706;
                        precise float _15747 = _15719.y + _606;
                        precise float _15748 = _15719.x + _621;
                        precise float _15749 = 1.0f / _15672;
                        precise float _15750 = _15688 * _15747;
                        bool _15751 = _15688 == 0.0f;
                        float _15754 = (_15751 || (_15747 == 0.0f)) ? 0.0f : _15750;
                        precise float _15755 = _15680 * _15748;
                        bool _15756 = _15680 == 0.0f;
                        float _15759 = (_15756 || (_15748 == 0.0f)) ? 0.0f : _15755;
                        precise float _15760 = 1.0f / _15664;
                        float _15761 = mad(_15672, _15754, -0.5f);
                        float _15762 = mad(_15664, _15759, -0.5f);
                        float _15764 = mad(_15759, 2.0f, -1.0f);
                        float _15768 = frac(_15762);
                        float _15770 = (_15768 >= 1.0f) ? 0.999999940395355224609375f : _15768;
                        float _15771 = frac(_15761);
                        float _15773 = (_15771 >= 1.0f) ? 0.999999940395355224609375f : _15771;
                        bool _15775 = abs(mad(_15754, 2.0f, -1.0f)) < 1.0f;
                        precise float _15776 = 1.0f + floor(_15761);
                        precise float _15777 = 1.0f + floor(_15762);
                        precise float _15778 = 1.0f - _15770;
                        precise float _15779 = 1.0f - _15773;
                        precise float _15780 = _15773 * _15770;
                        bool _15781 = _15773 == 0.0f;
                        bool _15782 = _15770 == 0.0f;
                        float _15784 = (_15781 || _15782) ? 0.0f : _15780;
                        precise float _15785 = _15776 * _15749;
                        bool _15786 = _15776 == 0.0f;
                        bool _15787 = _15749 == 0.0f;
                        precise float _15790 = _15777 * _15760;
                        bool _15791 = _15777 == 0.0f;
                        precise float _15795 = _15778 * _15773;
                        bool _15796 = _15778 == 0.0f;
                        float _15798 = (_15796 || _15781) ? 0.0f : _15795;
                        precise float _15799 = _15779 * _15778;
                        bool _15800 = _15779 == 0.0f;
                        float _15802 = (_15800 || _15796) ? 0.0f : _15799;
                        precise float _15803 = _15779 * _15770;
                        float _15805 = (_15800 || _15782) ? 0.0f : _15803;
                        bool _15807 = abs(_15764) < 1.0f;
                        float4 _15811 = heap_Texture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((min((((_105 + 160u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0))), NULL_SLOT)).GatherRed(_61, float2((_15791 || (_15760 == 0.0f)) ? 0.0f : _15790, (_15786 || _15787) ? 0.0f : _15785));
                        uint _15813 = asuint(_15811.x);
                        uint _15815 = asuint(_15811.y);
                        uint _15817 = asuint(_15811.z);
                        uint _15819 = asuint(_15811.w);
                        float _15821 = float(_15813 & 255u);
                        float _15823 = float(_15815 & 255u);
                        float _15825 = float(_15819 & 255u);
                        float _15827 = float(_15817 & 255u);
                        uint _15829 = (_15819 >> 8u) & 15u;
                        uint _15831 = (_15813 >> 8u) & 15u;
                        uint _15833 = (_15817 >> 8u) & 15u;
                        precise float _15834 = 0.0039215688593685626983642578125f * _15825;
                        float _15837 = (_15825 == 0.0f) ? 0.0f : _15834;
                        uint _15839 = (_15815 >> 8u) & 15u;
                        precise float _15840 = 0.0039215688593685626983642578125f * _15827;
                        float _15842 = (_15827 == 0.0f) ? 0.0f : _15840;
                        precise float _15843 = 0.0039215688593685626983642578125f * _15821;
                        float _15845 = (_15821 == 0.0f) ? 0.0f : _15843;
                        precise float _15846 = 0.0039215688593685626983642578125f * _15823;
                        float _15848 = (_15823 == 0.0f) ? 0.0f : _15846;
                        precise float _15849 = _15837 * _15837;
                        float _15851 = (_15837 == 0.0f) ? 0.0f : _15849;
                        uint _15852 = asuint(_15851);
                        precise float _15855 = _15842 * _15842;
                        float _15857 = (_15842 == 0.0f) ? 0.0f : _15855;
                        precise float _15858 = _15845 * _15845;
                        float _15862 = float(_15833 & 255u);
                        float _15864 = float(_15831 & 255u);
                        uint _15865 = asuint(_15864);
                        precise float _15868 = _15848 * _15848;
                        uint _48343;
                        uint _48345;
                        uint _48347;
                        uint _48349;
                        uint _48351;
                        uint _48353;
                        uint _48355;
                        if (_15775 ? (!_15807) : true)
                        {
                            _48343 = _15450;
                            _48345 = _15453;
                            _48347 = _15852;
                            _48349 = _15865;
                            _48351 = _15831;
                            _48353 = 1065353216u;
                            _48355 = _15314;
                        }
                        else
                        {
                            precise float _15885 = _15680 * _15777;
                            precise float _15888 = _15688 * _15776;
                            precise float _15891 = _621 + _621;
                            uint _15904 = asuint(asfloat(table_lists.Load<uint>((_139 >> 2u) * 4 + 0)));
                            uint _15905 = min(_15904, NULL_SLOT);
                            uint _15914 = asuint(asfloat(view_shifts.Load<uint>((min((min(_15904, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                            uint _15915 = 4u + _15914;
                            float _15922 = asfloat(heap_ByteAddressBuffer(_15905).Load<uint>((min(((_15915 < _15914) ? 4u : _15915), 2147483584u) >> 2u) * 4 + 0));
                            float _15924 = mad(_15891, _15680, -1.0f);
                            float4 _15927 = heap_Texture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((min((((_105 + 224u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0))), NULL_SLOT)).GatherRed(_61, float2((_15756 || _15791) ? 0.0f : _15885, (_15751 || _15786) ? 0.0f : _15888));
                            uint _15936 = asuint(asfloat(table_lists.Load<uint>((_169 >> 2u) * 4 + 0)));
                            bool _15938 = (_15936 >> 31u) != 0u;
                            uint _15941 = _15938 ? (_15936 << 4u) : 0u;
                            uint _15942 = min((_15938 ? HEAP_VIEW_SLOT : _15936), NULL_SLOT);
                            uint _15945 = min(_15941, 2147483584u) >> 2u;
                            float3 _15955 = asfloat(uint3(heap_ByteAddressBuffer(_15942).Load<uint>(_15945 * 4 + 0), heap_ByteAddressBuffer(_15942).Load<uint>((_15945 + 1u) * 4 + 0), heap_ByteAddressBuffer(_15942).Load<uint>((_15945 + 2u) * 4 + 0)));
                            uint _15961 = min((_15941 + 16u), 2147483584u) >> 2u;
                            float3 _15971 = asfloat(uint3(heap_ByteAddressBuffer(_15942).Load<uint>(_15961 * 4 + 0), heap_ByteAddressBuffer(_15942).Load<uint>((_15961 + 1u) * 4 + 0), heap_ByteAddressBuffer(_15942).Load<uint>((_15961 + 2u) * 4 + 0)));
                            uint _15977 = min((_15941 + 32u), 2147483584u) >> 2u;
                            float3 _15987 = asfloat(uint3(heap_ByteAddressBuffer(_15942).Load<uint>(_15977 * 4 + 0), heap_ByteAddressBuffer(_15942).Load<uint>((_15977 + 1u) * 4 + 0), heap_ByteAddressBuffer(_15942).Load<uint>((_15977 + 2u) * 4 + 0)));
                            uint _15993 = min((_15941 + 48u), 2147483584u) >> 2u;
                            float3 _16003 = asfloat(uint3(heap_ByteAddressBuffer(_15942).Load<uint>(_15993 * 4 + 0), heap_ByteAddressBuffer(_15942).Load<uint>((_15993 + 1u) * 4 + 0), heap_ByteAddressBuffer(_15942).Load<uint>((_15993 + 2u) * 4 + 0)));
                            float _16004 = _16003.x;
                            float _16005 = _16003.y;
                            float _16006 = _16003.z;
                            precise float _16007 = _606 + _606;
                            precise float _16008 = 1.0f - mad(_15688, _15747, _15754);
                            precise float _16009 = _15922 * _626;
                            float _16012 = ((_15922 == 0.0f) || _647) ? 0.0f : _16009;
                            precise float _16014 = (-0.0f) - _16007;
                            float _16015 = mad(_16014, _15688, 1.0f);
                            precise float _16019 = _16012 * _15749;
                            float _16022 = ((_16012 == 0.0f) || _15787) ? 0.0f : _16019;
                            precise float _16027 = ((((1065353216u | _15605) & 2147483647u) == 0u) ? asfloat(1065353216u & _15605) : max(1.0f, asfloat(_15605))) * asfloat(_632 ? 1077936128u : 1099956224u);
                            float _16028 = mad(_15924, _15449, mad(_16015, _15451, _15452));
                            float _16029 = mad(_15924, _15431, mad(_16015, _15432, _15433));
                            float _16030 = mad(_15924, _15469, mad(_16015, _15470, _15471));
                            precise float _16031 = _16027 * _16022;
                            float _16035 = ((_16027 == 0.0f) || (_16022 == 0.0f)) ? 0.0f : _16031;
                            float _16040 = mad(_15971.x, _15764, mad(_15971.y, _16008, _15971.z));
                            float _16041 = mad(_15955.x, _15764, mad(_15955.y, _16008, _15955.z));
                            float _16042 = mad(_15987.x, _15764, mad(_15987.y, _16008, _15987.z));
                            float _16044 = abs(_15927.z);
                            precise float _16045 = _16040 * _16044;
                            bool _16046 = _16040 == 0.0f;
                            bool _16047 = _16044 == 0.0f;
                            float _16050 = abs(_15927.w);
                            precise float _16051 = _16040 * _16050;
                            bool _16052 = _16050 == 0.0f;
                            float _16055 = abs(_15927.x);
                            precise float _16056 = _16040 * _16055;
                            bool _16057 = _16055 == 0.0f;
                            float _16060 = abs(_15927.y);
                            precise float _16061 = _16040 * _16060;
                            bool _16062 = _16060 == 0.0f;
                            precise float _16065 = _16041 * _16044;
                            bool _16066 = _16041 == 0.0f;
                            precise float _16069 = (-0.0f) - ((_16046 || _16047) ? 0.0f : _16045);
                            precise float _16071 = _16041 * _16050;
                            precise float _16074 = _16041 * _16055;
                            precise float _16077 = _16041 * _16060;
                            precise float _16080 = (-0.0f) - ((_16046 || _16052) ? 0.0f : _16051);
                            precise float _16082 = (-0.0f) - ((_16046 || _16057) ? 0.0f : _16056);
                            precise float _16084 = (-0.0f) - ((_16046 || _16062) ? 0.0f : _16061);
                            precise float _16086 = _16042 * _16044;
                            bool _16087 = _16042 == 0.0f;
                            precise float _16090 = _16005 + mad(_16029, _1236, _16069);
                            precise float _16091 = (-0.0f) - ((_16066 || _16047) ? 0.0f : _16065);
                            precise float _16093 = _16042 * _16050;
                            precise float _16096 = _16042 * _16055;
                            precise float _16099 = (-0.0f) - ((_16066 || _16062) ? 0.0f : _16077);
                            precise float _16101 = _16005 + mad(_16029, _1236, _16084);
                            precise float _16102 = _16042 * _16060;
                            precise float _16105 = (-0.0f) - ((_16066 || _16052) ? 0.0f : _16071);
                            precise float _16107 = (-0.0f) - ((_16066 || _16057) ? 0.0f : _16074);
                            precise float _16109 = _16004 + mad(_16028, _1236, _16091);
                            precise float _16110 = _16005 + mad(_16029, _1236, _16082);
                            precise float _16111 = (-0.0f) - asfloat(heap_ByteAddressBuffer(_15697).Load<uint>((min(((_15731 < _15706) ? 276u : _15731), 2147483584u) >> 2u) * 4 + 0));
                            precise float _16112 = _16111 * _16090;
                            bool _16113 = _16111 == 0.0f;
                            bool _16114 = _16090 == 0.0f;
                            precise float _16117 = _16090 * _16090;
                            precise float _16119 = (-0.0f) - ((_16087 || _16047) ? 0.0f : _16086);
                            precise float _16121 = _16005 + mad(_16029, _1236, _16080);
                            precise float _16122 = (-0.0f) - ((_16087 || _16052) ? 0.0f : _16093);
                            precise float _16124 = (-0.0f) - ((_16087 || _16057) ? 0.0f : _16096);
                            precise float _16126 = (-0.0f) - ((_16087 || _16062) ? 0.0f : _16102);
                            precise float _16128 = _16111 * _16101;
                            bool _16129 = _16101 == 0.0f;
                            precise float _16132 = _16004 + mad(_16028, _1236, _16099);
                            precise float _16133 = _16101 * _16101;
                            precise float _16135 = _16006 + mad(_16030, _1236, _16119);
                            precise float _16136 = (-0.0f) - asfloat(heap_ByteAddressBuffer(_15697).Load<uint>((min(((_15723 < _15706) ? 272u : _15723), 2147483584u) >> 2u) * 4 + 0));
                            precise float _16139 = _16004 + mad(_16028, _1236, _16107);
                            precise float _16140 = _16111 * _16121;
                            bool _16141 = _16121 == 0.0f;
                            precise float _16144 = _16004 + mad(_16028, _1236, _16105);
                            precise float _16145 = _16121 * _16121;
                            precise float _16147 = _16006 + mad(_16030, _1236, _16124);
                            precise float _16148 = _16111 * _16110;
                            bool _16149 = _16110 == 0.0f;
                            precise float _16152 = _16110 * _16110;
                            precise float _16154 = _16006 + mad(_16030, _1236, _16126);
                            precise float _16157 = _16006 + mad(_16030, _1236, _16122);
                            uint _16158 = asuint(_16157);
                            precise float _16161 = (-0.0f) - asfloat(heap_ByteAddressBuffer(_15697).Load<uint>((min(((_15739 < _15706) ? 280u : _15739), 2147483584u) >> 2u) * 4 + 0));
                            float _16162 = mad(_16161, _16135, mad(_16136, _16109, (_16113 || _16114) ? 0.0f : _16112));
                            float _16166 = mad(_16161, _16154, mad(_16136, _16132, (_16113 || _16129) ? 0.0f : _16128));
                            precise float _16168 = (-0.0f) - _16162;
                            float _16169 = mad(_16168, _16162, mad(_16135, _16135, mad(_16109, _16109, _16114 ? 0.0f : _16117)));
                            uint _16170 = asuint(_16169);
                            float _16171 = mad(_16161, _16157, mad(_16136, _16144, (_16113 || _16141) ? 0.0f : _16140));
                            float _16173 = mad(_16161, _16147, mad(_16136, _16139, (_16113 || _16149) ? 0.0f : _16148));
                            precise float _16175 = (-0.0f) - _16166;
                            precise float _16178 = (-0.0f) - _16171;
                            precise float _16180 = (-0.0f) - _16173;
                            float _16201 = asfloat((_15775 && (_15807 && ((0u != _15833) && (sqrt(_16169) < _16035)))) ? 1065353216u : 0u);
                            precise float _16202 = _15805 * _16201;
                            float _16206 = ((_15805 == 0.0f) || (_16201 == 0.0f)) ? 0.0f : _16202;
                            float _16211 = asfloat((_15775 && (_15807 && ((0u != _15839) && (sqrt(mad(_16175, _16166, mad(_16154, _16154, mad(_16132, _16132, _16129 ? 0.0f : _16133)))) < _16035)))) ? 1065353216u : 0u);
                            precise float _16212 = _15784 * _16211;
                            float _16216 = ((_15784 == 0.0f) || (_16211 == 0.0f)) ? 0.0f : _16212;
                            float _16217 = asfloat((_15775 && (_15807 && ((0u != _15829) && (sqrt(mad(_16178, _16171, mad(_16157, _16157, mad(_16144, _16144, _16141 ? 0.0f : _16145)))) < _16035)))) ? 1065353216u : 0u);
                            precise float _16219 = _15802 * _16217;
                            float _16223 = ((_15802 == 0.0f) || (_16217 == 0.0f)) ? 0.0f : _16219;
                            float _16224 = asfloat((_15775 && (_15807 && ((0u != _15831) && (sqrt(mad(_16180, _16173, mad(_16147, _16147, mad(_16139, _16139, _16149 ? 0.0f : _16152)))) < _16035)))) ? 1065353216u : 0u);
                            precise float _16226 = _15798 * _16224;
                            float _16230 = ((_15798 == 0.0f) || (_16224 == 0.0f)) ? 0.0f : _16226;
                            precise float _16231 = mad(_15802, _16217, _16206) + mad(_15798, _16224, _16216);
                            uint _48342;
                            uint _48344;
                            uint _48346;
                            uint _48348;
                            uint _48350;
                            uint _48352;
                            uint _48354;
                            if (9.9999997473787516355514526367188e-05f < _16231)
                            {
                                precise float _16234 = 1.0f / _16231;
                                precise float _16235 = _16234 * _16206;
                                bool _16236 = _16234 == 0.0f;
                                float _16239 = (_16236 || (_16206 == 0.0f)) ? 0.0f : _16235;
                                precise float _16240 = _16234 * _16223;
                                float _16243 = (_16236 || (_16223 == 0.0f)) ? 0.0f : _16240;
                                precise float _16244 = _16234 * _16216;
                                float _16247 = (_16236 || (_16216 == 0.0f)) ? 0.0f : _16244;
                                precise float _16248 = _16234 * _16230;
                                float _16251 = (_16236 || (_16230 == 0.0f)) ? 0.0f : _16248;
                                precise float _16252 = _15862 * _16239;
                                bool _16254 = _16239 == 0.0f;
                                precise float _16257 = _15857 * _16239;
                                float _16266 = mad((_15845 == 0.0f) ? 0.0f : _15858, _16251, mad((_15848 == 0.0f) ? 0.0f : _15868, _16247, mad(_15851, _16243, ((_15857 == 0.0f) || _16254) ? 0.0f : _16257)));
                                precise float _16267 = 1.0f + mad(_15864, _16251, mad(float(_15839 & 255u), _16247, mad(float(_15829 & 255u), _16243, ((_15862 == 0.0f) || _16254) ? 0.0f : _16252)));
                                uint _16271 = asuint(_16267) | _15628;
                                float _16275 = ((_16271 & 2147483647u) == 0u) ? asfloat(_16271) : min(_16267, asfloat(_15628));
                                uint _16276 = asuint(_16275);
                                precise float _16278 = asfloat(_15314) - _16266;
                                precise float _16286 = 1.0f / ((((1065353216u | _16276) & 2147483647u) == 0u) ? asfloat(1065353216u & _16276) : max(1.0f, _16275));
                                _48342 = _16158;
                                _48344 = _16170;
                                _48346 = _15852;
                                _48348 = _15865;
                                _48350 = _15831;
                                _48352 = _16276;
                                _48354 = asuint(mad(_16286, _16278, _16266));
                            }
                            else
                            {
                                _48342 = _16158;
                                _48344 = _16170;
                                _48346 = _15852;
                                _48348 = _15865;
                                _48350 = _15831;
                                _48352 = 1065353216u;
                                _48354 = _15314;
                            }
                            _48343 = _48342;
                            _48345 = _48344;
                            _48347 = _48346;
                            _48349 = _48348;
                            _48351 = _48350;
                            _48353 = _48352;
                            _48355 = _48354;
                        }
                        _16289 = _48343;
                        _16290 = _48345;
                        _16291 = _48347;
                        _16292 = _48349;
                        _16293 = _48351;
                        _16294 = _48353;
                        _16295 = _48355;
                    }
                    uint _16300 = min((((_105 + 352u) >> 5u) << 2u), 2147483584u);
                    float _16301 = asfloat(_16294);
                    float _16302 = WaveActiveMin(_16301);
                    uint _16303 = asuint(_16302);
                    float _16312 = asfloat(_15626);
                    precise float _16313 = _16312 + _16312;
                    precise float _16315 = 1.0f / ((((_16303 | 1065353216u) & 2147483647u) == 0u) ? asfloat(_16303 & 1065353216u) : max(_16302, 1.0f));
                    precise float _16319 = 0.5f + _16301;
                    uint _16320 = (0.000244140625f <= asfloat(_16295)) ? _16295 : 0u;
                    uint _16323 = ((uint(countbits(_15325.x) != 0u) != 0u) ? ((0u != _1027) || _15530) : _15530) ? asuint(_16313) : _15626;
                    uint _16324 = uint(_16319);
                    float _16325 = asfloat(_16320);
                    uint _16327 = WaveReadLaneFirst(_16320);
                    float _16336 = (((1073741824u | _16323) & 2147483647u) == 0u) ? asfloat(1073741824u & _16323) : max(2.0f, asfloat(_16323));
                    precise float _16341 = _16315 * _16336;
                    uint4 _16349 = WaveActiveBallot(!(asfloat(_16327) == _16325));
                    bool _16355 = ((countbits(_16349.x) != 0u) ? 0u : 1u) != 0u;
                    uint _16357 = WaveReadLaneFirst(asuint(((_16315 == 0.0f) || (_16336 == 0.0f)) ? 0.0f : _16341));
                    heap_RWTexture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((_16300 >> 2u) * 4 + 0))), NULL_SLOT))[uint2(_415, _416)] = asfloat((((15u < _16324) ? 15u : _16324) << 8u) | uint(mad(255.0f, sqrt(_16325), 0.5f))).xxxx;
                    uint _16392 = asuint(asfloat(table_lists.Load<uint>((_139 >> 2u) * 4 + 0)));
                    uint _16393 = min(_16392, NULL_SLOT);
                    uint _16402 = asuint(asfloat(view_shifts.Load<uint>((min((min(_16392, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                    uint _16403 = 4u + _16402;
                    float _16410 = asfloat(heap_ByteAddressBuffer(_16393).Load<uint>((min(((_16403 < _16402) ? 4u : _16403), 2147483584u) >> 2u) * 4 + 0));
                    uint _16411 = 8u + _16402;
                    float _16418 = asfloat(heap_ByteAddressBuffer(_16393).Load<uint>((min(((_16411 < _16402) ? 8u : _16411), 2147483584u) >> 2u) * 4 + 0));
                    uint _16419 = 12u + _16402;
                    uint _16433 = asuint(heap_Texture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((_293 >> 2u) * 4 + 0))), NULL_SLOT)).Load(int3(uint2(_644, _623), 0u)).y);
                    precise float _16434 = asfloat(heap_ByteAddressBuffer(_16393).Load<uint>((min(((_16419 < _16402) ? 12u : _16419), 2147483584u) >> 2u) * 4 + 0)) + 1.0f;
                    precise float _16435 = _16434 - heap_Texture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((_279 >> 2u) * 4 + 0))), NULL_SLOT)).Load(int3(uint2(_644, _623), 0u)).x;
                    uint _16438 = 7u & _16433;
                    precise float _16439 = 1.0f / _16435;
                    uint _16440 = 1u & (_16433 >> 6u);
                    precise float _16444 = _16418 * _16439;
                    bool _16445 = _16418 == 0.0f;
                    float _16448 = (_16445 || (_16439 == 0.0f)) ? 0.0f : _16444;
                    precise float _16451 = (-0.0f) - _16448;
                    float _16452 = ((1u == (3u & _16433)) || ((2u == _16438) || (1u == _16440))) ? _16451 : _16448;
                    uint _16480;
                    uint _16481;
                    uint _16482;
                    if (_15530)
                    {
                        precise float _16454 = 1.0f / abs(_16452);
                        precise float _16455 = (-0.0f) - _1236;
                        float _16456 = mad(_16455, _16454, 1.0f);
                        uint _16457 = asuint(_16456);
                        bool _16459 = 0.0199999995529651641845703125f > abs(_16456);
                        _16480 = _16459 ? ((_16459 && ((_16459 ? ((_16459 ? ((_16459 && (0.0f > _16452)) ? 4294967295u : 0u) : 4294967295u) + uint(_16459 && (0.0f < _16452))) : 4294967295u) != (_16459 ? ((_16459 ? (_632 ? 4294967295u : 0u) : _16457) + uint(_16459 && (0.0f < _619))) : _16457))) ? 4294967295u : 0u) : 4294967295u;
                        _16481 = 0u;
                        _16482 = _15314;
                    }
                    else
                    {
                        _16480 = _16438;
                        _16481 = _16440;
                        _16482 = _16292;
                    }
                    uint _17224;
                    uint _17225;
                    uint _17226;
                    uint _17227;
                    uint _17228;
                    uint _17229;
                    uint _17230;
                    uint _17231;
                    if (_15530)
                    {
                        _17224 = _16480;
                        _17225 = _16481;
                        _17226 = _16289;
                        _17227 = _16290;
                        _17228 = _16291;
                        _17229 = _16482;
                        _17230 = _16293;
                        _17231 = _16294;
                    }
                    else
                    {
                        uint _16500 = asuint(asfloat(table_lists.Load<uint>((_139 >> 2u) * 4 + 0)));
                        uint _16501 = min(_16500, NULL_SLOT);
                        uint _16510 = asuint(asfloat(view_shifts.Load<uint>((min((min(_16500, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                        uint _16511 = 68u + _16510;
                        float _16518 = asfloat(heap_ByteAddressBuffer(_16501).Load<uint>((min(((_16511 < _16510) ? 68u : _16511), 2147483584u) >> 2u) * 4 + 0));
                        uint _16519 = 72u + _16510;
                        float _16526 = asfloat(heap_ByteAddressBuffer(_16501).Load<uint>((min(((_16519 < _16510) ? 72u : _16519), 2147483584u) >> 2u) * 4 + 0));
                        uint _16527 = 76u + _16510;
                        float _16534 = asfloat(heap_ByteAddressBuffer(_16501).Load<uint>((min(((_16527 < _16510) ? 76u : _16527), 2147483584u) >> 2u) * 4 + 0));
                        uint _16535 = 80u + _16510;
                        float _16542 = asfloat(heap_ByteAddressBuffer(_16501).Load<uint>((min(((_16535 < _16510) ? 80u : _16535), 2147483584u) >> 2u) * 4 + 0));
                        uint _16550 = asuint(asfloat(table_lists.Load<uint>((min(((_105 >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                        uint _16551 = min(_16550, NULL_SLOT);
                        uint _16560 = asuint(asfloat(view_shifts.Load<uint>((min((min(_16550, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                        precise float _16574 = 0.5f + float(_623);
                        precise float _16575 = 0.5f + float(_644);
                        float4 _16576 = heap_Texture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((min((((_105 + 256u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0))), NULL_SLOT)).Load(int3(uint2(_644, _623), 0u));
                        precise float _16580 = 1.0f / _16526;
                        uint _16581 = 272u + _16560;
                        uint _16589 = 276u + _16560;
                        uint _16597 = 280u + _16560;
                        precise float _16605 = _16576.x + _16575;
                        precise float _16606 = _16576.y + _16574;
                        precise float _16607 = 1.0f / _16518;
                        precise float _16608 = _16534 * _16605;
                        bool _16609 = _16534 == 0.0f;
                        float _16612 = (_16609 || (_16605 == 0.0f)) ? 0.0f : _16608;
                        precise float _16613 = _16542 * _16606;
                        bool _16614 = _16542 == 0.0f;
                        float _16617 = (_16614 || (_16606 == 0.0f)) ? 0.0f : _16613;
                        float _16618 = mad(_16518, _16612, -0.5f);
                        float _16619 = mad(_16526, _16617, -0.5f);
                        float _16620 = mad(_16612, 2.0f, -1.0f);
                        float _16625 = frac(_16618);
                        float _16627 = (_16625 >= 1.0f) ? 0.999999940395355224609375f : _16625;
                        float _16628 = frac(_16619);
                        float _16630 = (_16628 >= 1.0f) ? 0.999999940395355224609375f : _16628;
                        bool _16632 = abs(_16620) < 1.0f;
                        precise float _16633 = 1.0f + floor(_16618);
                        precise float _16634 = 1.0f + floor(_16619);
                        precise float _16635 = 1.0f - _16630;
                        precise float _16636 = _16630 * _16627;
                        bool _16637 = _16630 == 0.0f;
                        bool _16638 = _16627 == 0.0f;
                        float _16640 = (_16637 || _16638) ? 0.0f : _16636;
                        precise float _16641 = _16633 * _16607;
                        bool _16642 = _16633 == 0.0f;
                        precise float _16646 = _16634 * _16580;
                        bool _16647 = _16634 == 0.0f;
                        bool _16648 = _16580 == 0.0f;
                        precise float _16651 = _16635 * _16627;
                        bool _16652 = _16635 == 0.0f;
                        float _16654 = (_16652 || _16638) ? 0.0f : _16651;
                        float4 _16659 = heap_Texture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((min((((_105 + 160u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0))), NULL_SLOT)).GatherRed(_61, float2((_16642 || (_16607 == 0.0f)) ? 0.0f : _16641, (_16647 || _16648) ? 0.0f : _16646));
                        uint _16661 = asuint(_16659.x);
                        uint _16663 = asuint(_16659.y);
                        uint _16665 = asuint(_16659.z);
                        uint _16667 = asuint(_16659.w);
                        precise float _16668 = 1.0f - _16627;
                        bool _16670 = abs(mad(_16617, 2.0f, -1.0f)) < 1.0f;
                        precise float _16671 = _16635 * _16668;
                        bool _16672 = _16668 == 0.0f;
                        float _16674 = (_16652 || _16672) ? 0.0f : _16671;
                        precise float _16676 = _16668 * _16630;
                        float _16678 = (_16672 || _16637) ? 0.0f : _16676;
                        float _16680 = float(_16667 & 255u);
                        float _16682 = float(_16665 & 255u);
                        float _16684 = float(_16661 & 255u);
                        float _16686 = float(_16663 & 255u);
                        uint _16688 = (_16665 >> 8u) & 15u;
                        precise float _16689 = 0.0039215688593685626983642578125f * _16680;
                        float _16691 = (_16680 == 0.0f) ? 0.0f : _16689;
                        uint _16693 = (_16661 >> 8u) & 15u;
                        uint _16695 = (_16663 >> 8u) & 15u;
                        precise float _16696 = 0.0039215688593685626983642578125f * _16682;
                        float _16698 = (_16682 == 0.0f) ? 0.0f : _16696;
                        uint _16700 = (_16667 >> 8u) & 15u;
                        precise float _16701 = 0.0039215688593685626983642578125f * _16684;
                        float _16703 = (_16684 == 0.0f) ? 0.0f : _16701;
                        precise float _16704 = 0.0039215688593685626983642578125f * _16686;
                        float _16706 = (_16686 == 0.0f) ? 0.0f : _16704;
                        float _16708 = float(_16688 & 255u);
                        precise float _16709 = _16698 * _16698;
                        float _16711 = (_16698 == 0.0f) ? 0.0f : _16709;
                        precise float _16714 = _16703 * _16703;
                        precise float _16721 = _16691 * _16691;
                        precise float _16724 = _16706 * _16706;
                        float _16726 = (_16706 == 0.0f) ? 0.0f : _16724;
                        uint _17197;
                        uint _17198;
                        uint _17199;
                        uint _17200;
                        uint _17201;
                        uint _17202;
                        uint _17203;
                        if (_16632 ? (!_16670) : true)
                        {
                            _17197 = 1065353216u;
                            _17198 = asuint(_16674);
                            _17199 = asuint(_16654);
                            _17200 = 4294967295u;
                            _17201 = _15314;
                            _17202 = _16667;
                            _17203 = _16294;
                        }
                        else
                        {
                            precise float _16742 = _16534 * _16633;
                            precise float _16745 = _16542 * _16634;
                            precise float _16748 = _16410 + _16410;
                            precise float _16750 = _16574 + _16574;
                            precise float _16751 = 1.0f - mad(_16542, _16606, _16617);
                            float _16752 = abs(_16452);
                            precise float _16753 = _16752 * _16748;
                            float _16757 = ((_16752 == 0.0f) || (_16748 == 0.0f)) ? 0.0f : _16753;
                            uint _16766 = asuint(asfloat(table_lists.Load<uint>((_169 >> 2u) * 4 + 0)));
                            bool _16768 = (_16766 >> 31u) != 0u;
                            uint _16771 = _16768 ? (_16766 << 4u) : 0u;
                            uint _16772 = min((_16768 ? HEAP_VIEW_SLOT : _16766), NULL_SLOT);
                            uint _16775 = min(_16771, 2147483584u) >> 2u;
                            float3 _16785 = asfloat(uint3(heap_ByteAddressBuffer(_16772).Load<uint>(_16775 * 4 + 0), heap_ByteAddressBuffer(_16772).Load<uint>((_16775 + 1u) * 4 + 0), heap_ByteAddressBuffer(_16772).Load<uint>((_16775 + 2u) * 4 + 0)));
                            uint _16791 = min((_16771 + 16u), 2147483584u) >> 2u;
                            float3 _16801 = asfloat(uint3(heap_ByteAddressBuffer(_16772).Load<uint>(_16791 * 4 + 0), heap_ByteAddressBuffer(_16772).Load<uint>((_16791 + 1u) * 4 + 0), heap_ByteAddressBuffer(_16772).Load<uint>((_16791 + 2u) * 4 + 0)));
                            uint _16807 = min((_16771 + 32u), 2147483584u) >> 2u;
                            float3 _16817 = asfloat(uint3(heap_ByteAddressBuffer(_16772).Load<uint>(_16807 * 4 + 0), heap_ByteAddressBuffer(_16772).Load<uint>((_16807 + 1u) * 4 + 0), heap_ByteAddressBuffer(_16772).Load<uint>((_16807 + 2u) * 4 + 0)));
                            uint _16823 = min((_16771 + 48u), 2147483584u) >> 2u;
                            float3 _16833 = asfloat(uint3(heap_ByteAddressBuffer(_16772).Load<uint>(_16823 * 4 + 0), heap_ByteAddressBuffer(_16772).Load<uint>((_16823 + 1u) * 4 + 0), heap_ByteAddressBuffer(_16772).Load<uint>((_16823 + 2u) * 4 + 0)));
                            float _16834 = _16833.x;
                            float _16835 = _16833.y;
                            float _16836 = _16833.z;
                            uint _16841 = asuint(asfloat(table_lists.Load<uint>((_139 >> 2u) * 4 + 0)));
                            uint _16842 = min(_16841, NULL_SLOT);
                            uint _16851 = asuint(asfloat(view_shifts.Load<uint>((min((min(_16841, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                            uint _16852 = 16u + _16851;
                            uint _16860 = 20u + _16851;
                            uint _16868 = 24u + _16851;
                            uint _16876 = 28u + _16851;
                            uint _16884 = 32u + _16851;
                            uint _16892 = 36u + _16851;
                            uint _16900 = 40u + _16851;
                            uint _16908 = 44u + _16851;
                            uint _16916 = 48u + _16851;
                            precise float _16924 = _16575 + _16575;
                            precise float _16925 = (-0.0f) - _16750;
                            float _16926 = mad(_16925, _16542, 1.0f);
                            float4 _16938 = heap_Texture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((min((((_105 + 224u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0))), NULL_SLOT)).GatherRed(_61, float2((_16609 || _16642) ? 0.0f : _16742, (_16614 || _16647) ? 0.0f : _16745));
                            float _16943 = mad(_16924, _16534, -1.0f);
                            precise float _16946 = _16757 * _16580;
                            float _16949 = ((_16757 == 0.0f) || _16648) ? 0.0f : _16946;
                            float _16955 = mad(_16801.x, _16620, mad(_16801.y, _16751, _16801.z));
                            float _16956 = mad(_16785.x, _16620, mad(_16785.y, _16751, _16785.z));
                            float _16958 = mad(_16817.x, _16620, mad(_16817.y, _16751, _16817.z));
                            precise float _16960 = ((((1065353216u | _15605) & 2147483647u) == 0u) ? asfloat(1065353216u & _15605) : max(1.0f, asfloat(_15605))) * asfloat((_16632 && (_16670 && (0.0f > _16452))) ? 1077936128u : 1099956224u);
                            float _16961 = mad(asfloat(heap_ByteAddressBuffer(_16842).Load<uint>((min(((_16876 < _16851) ? 28u : _16876), 2147483584u) >> 2u) * 4 + 0)), _16943, mad(_16926, asfloat(heap_ByteAddressBuffer(_16842).Load<uint>((min(((_16884 < _16851) ? 32u : _16884), 2147483584u) >> 2u) * 4 + 0)), asfloat(heap_ByteAddressBuffer(_16842).Load<uint>((min(((_16892 < _16851) ? 36u : _16892), 2147483584u) >> 2u) * 4 + 0))));
                            float _16962 = mad(asfloat(heap_ByteAddressBuffer(_16842).Load<uint>((min(((_16852 < _16851) ? 16u : _16852), 2147483584u) >> 2u) * 4 + 0)), _16943, mad(_16926, asfloat(heap_ByteAddressBuffer(_16842).Load<uint>((min(((_16860 < _16851) ? 20u : _16860), 2147483584u) >> 2u) * 4 + 0)), asfloat(heap_ByteAddressBuffer(_16842).Load<uint>((min(((_16868 < _16851) ? 24u : _16868), 2147483584u) >> 2u) * 4 + 0))));
                            float _16963 = mad(asfloat(heap_ByteAddressBuffer(_16842).Load<uint>((min(((_16900 < _16851) ? 40u : _16900), 2147483584u) >> 2u) * 4 + 0)), _16943, mad(_16926, asfloat(heap_ByteAddressBuffer(_16842).Load<uint>((min(((_16908 < _16851) ? 44u : _16908), 2147483584u) >> 2u) * 4 + 0)), asfloat(heap_ByteAddressBuffer(_16842).Load<uint>((min(((_16916 < _16851) ? 48u : _16916), 2147483584u) >> 2u) * 4 + 0))));
                            precise float _16964 = _16960 * _16949;
                            float _16968 = ((_16960 == 0.0f) || (_16949 == 0.0f)) ? 0.0f : _16964;
                            float _16969 = abs(_16938.z);
                            precise float _16970 = _16955 * _16969;
                            bool _16971 = _16955 == 0.0f;
                            bool _16972 = _16969 == 0.0f;
                            float _16975 = abs(_16938.y);
                            precise float _16976 = _16955 * _16975;
                            bool _16977 = _16975 == 0.0f;
                            float _16980 = abs(_16938.w);
                            precise float _16981 = _16955 * _16980;
                            bool _16982 = _16980 == 0.0f;
                            precise float _16985 = _16956 * _16969;
                            bool _16986 = _16956 == 0.0f;
                            float _16989 = abs(_16938.x);
                            precise float _16990 = _16955 * _16989;
                            bool _16991 = _16989 == 0.0f;
                            precise float _16994 = (-0.0f) - ((_16971 || _16972) ? 0.0f : _16970);
                            precise float _16996 = (-0.0f) - ((_16971 || _16977) ? 0.0f : _16976);
                            precise float _16998 = _16956 * _16975;
                            precise float _17001 = _16956 * _16980;
                            precise float _17004 = (-0.0f) - ((_16971 || _16982) ? 0.0f : _16981);
                            precise float _17006 = (-0.0f) - ((_16971 || _16991) ? 0.0f : _16990);
                            precise float _17008 = _16958 * _16969;
                            bool _17009 = _16958 == 0.0f;
                            precise float _17012 = (-0.0f) - ((_16986 || _16972) ? 0.0f : _16985);
                            precise float _17014 = _16958 * _16975;
                            precise float _17017 = _16835 + mad(_16961, _16752, _16994);
                            precise float _17018 = (-0.0f) - ((_16986 || _16977) ? 0.0f : _16998);
                            precise float _17020 = _16956 * _16989;
                            precise float _17023 = _16835 + mad(_16961, _16752, _16996);
                            precise float _17024 = _16958 * _16980;
                            precise float _17027 = (-0.0f) - ((_16986 || _16982) ? 0.0f : _17001);
                            precise float _17029 = _16835 + mad(_16961, _16752, _17004);
                            precise float _17030 = (-0.0f) - ((_17009 || _16972) ? 0.0f : _17008);
                            precise float _17032 = (-0.0f) - ((_17009 || _16977) ? 0.0f : _17014);
                            precise float _17034 = (-0.0f) - asfloat(heap_ByteAddressBuffer(_16551).Load<uint>((min(((_16589 < _16560) ? 276u : _16589), 2147483584u) >> 2u) * 4 + 0));
                            precise float _17035 = _17034 * _17017;
                            bool _17036 = _17034 == 0.0f;
                            bool _17037 = _17017 == 0.0f;
                            precise float _17040 = _16834 + mad(_16962, _16752, _17012);
                            uint _17041 = asuint(_17040);
                            precise float _17042 = _17017 * _17017;
                            precise float _17044 = _16958 * _16989;
                            precise float _17047 = (-0.0f) - ((_16986 || _16991) ? 0.0f : _17020);
                            precise float _17049 = _16834 + mad(_16962, _16752, _17018);
                            precise float _17050 = _17034 * _17023;
                            bool _17051 = _17023 == 0.0f;
                            precise float _17054 = _17023 * _17023;
                            precise float _17056 = _16835 + mad(_16961, _16752, _17006);
                            precise float _17057 = (-0.0f) - ((_17009 || _16982) ? 0.0f : _17024);
                            precise float _17059 = _17034 * _17029;
                            bool _17060 = _17029 == 0.0f;
                            precise float _17063 = _16834 + mad(_16962, _16752, _17027);
                            precise float _17064 = _17029 * _17029;
                            precise float _17066 = (-0.0f) - ((_17009 || _16991) ? 0.0f : _17044);
                            precise float _17068 = _16834 + mad(_16962, _16752, _17047);
                            precise float _17069 = _17034 * _17056;
                            bool _17070 = _17056 == 0.0f;
                            precise float _17073 = _17056 * _17056;
                            precise float _17075 = _16836 + mad(_16963, _16752, _17030);
                            precise float _17076 = (-0.0f) - asfloat(heap_ByteAddressBuffer(_16551).Load<uint>((min(((_16581 < _16560) ? 272u : _16581), 2147483584u) >> 2u) * 4 + 0));
                            precise float _17079 = _16836 + mad(_16963, _16752, _17032);
                            precise float _17082 = _16836 + mad(_16963, _16752, _17057);
                            precise float _17085 = (-0.0f) - asfloat(heap_ByteAddressBuffer(_16551).Load<uint>((min(((_16597 < _16560) ? 280u : _16597), 2147483584u) >> 2u) * 4 + 0));
                            float _17086 = mad(_17085, _17075, mad(_17076, _17040, (_17036 || _17037) ? 0.0f : _17035));
                            precise float _17088 = _16836 + mad(_16963, _16752, _17066);
                            float _17091 = mad(_17085, _17079, mad(_17076, _17049, (_17036 || _17051) ? 0.0f : _17050));
                            float _17093 = mad(_17085, _17082, mad(_17076, _17063, (_17036 || _17060) ? 0.0f : _17059));
                            uint _17094 = asuint(_17093);
                            float _17096 = mad(_17085, _17088, mad(_17076, _17068, (_17036 || _17070) ? 0.0f : _17069));
                            precise float _17098 = (-0.0f) - _17086;
                            precise float _17100 = (-0.0f) - _17091;
                            precise float _17102 = (-0.0f) - _17093;
                            precise float _17104 = (-0.0f) - _17096;
                            float _17117 = asfloat((_16632 && (_16670 && ((0u != _16688) && (sqrt(mad(_17098, _17086, mad(_17075, _17075, mad(_17040, _17040, _17037 ? 0.0f : _17042)))) < _16968)))) ? 1065353216u : 0u);
                            precise float _17118 = _16654 * _17117;
                            float _17122 = ((_16654 == 0.0f) || (_17117 == 0.0f)) ? 0.0f : _17118;
                            float _17133 = asfloat((_16632 && (_16670 && ((0u != _16695) && (sqrt(mad(_17100, _17091, mad(_17079, _17079, mad(_17049, _17049, _17051 ? 0.0f : _17054)))) < _16968)))) ? 1065353216u : 0u);
                            precise float _17134 = _16640 * _17133;
                            float _17138 = ((_16640 == 0.0f) || (_17133 == 0.0f)) ? 0.0f : _17134;
                            float _17143 = asfloat((_16632 && (_16670 && ((0u != _16700) && (sqrt(mad(_17102, _17093, mad(_17082, _17082, mad(_17063, _17063, _17060 ? 0.0f : _17064)))) < _16968)))) ? 1065353216u : 0u);
                            precise float _17145 = _16674 * _17143;
                            float _17149 = ((_16674 == 0.0f) || (_17143 == 0.0f)) ? 0.0f : _17145;
                            float _17150 = asfloat((_16632 && (_16670 && ((0u != _16693) && (sqrt(mad(_17104, _17096, mad(_17088, _17088, mad(_17068, _17068, _17070 ? 0.0f : _17073)))) < _16968)))) ? 1065353216u : 0u);
                            precise float _17152 = _16678 * _17150;
                            float _17156 = ((_16678 == 0.0f) || (_17150 == 0.0f)) ? 0.0f : _17152;
                            precise float _17158 = mad(_16674, _17143, _17122) + mad(_16678, _17150, _17138);
                            uint _48335;
                            uint _48336;
                            uint _48337;
                            uint _48338;
                            uint _48339;
                            uint _48340;
                            uint _48341;
                            if (9.9999997473787516355514526367188e-05f < _17158)
                            {
                                precise float _17160 = 1.0f / _17158;
                                precise float _17161 = _17160 * _17122;
                                bool _17162 = _17160 == 0.0f;
                                float _17165 = (_17162 || (_17122 == 0.0f)) ? 0.0f : _17161;
                                precise float _17167 = _17160 * _17149;
                                float _17170 = (_17162 || (_17149 == 0.0f)) ? 0.0f : _17167;
                                precise float _17171 = _17160 * _17138;
                                float _17174 = (_17162 || (_17138 == 0.0f)) ? 0.0f : _17171;
                                precise float _17175 = _17160 * _17156;
                                float _17178 = (_17162 || (_17156 == 0.0f)) ? 0.0f : _17175;
                                precise float _17180 = _16708 * _17165;
                                bool _17182 = _17165 == 0.0f;
                                precise float _17185 = _16711 * _17165;
                                _48335 = asuint(mad(float(_16693 & 255u), _17178, mad(float(_16695 & 255u), _17174, mad(float(_16700 & 255u), _17170, ((_16708 == 0.0f) || _17182) ? 0.0f : _17180))));
                                _48336 = asuint(_17178);
                                _48337 = asuint(_17165);
                                _48338 = 0u;
                                _48339 = asuint(mad((_16703 == 0.0f) ? 0.0f : _16714, _17178, mad(_16726, _17174, mad((_16691 == 0.0f) ? 0.0f : _16721, _17170, ((_16711 == 0.0f) || _17182) ? 0.0f : _17185))));
                                _48340 = _17041;
                                _48341 = _17094;
                            }
                            else
                            {
                                _48335 = 1065353216u;
                                _48336 = asuint(_17156);
                                _48337 = asuint(_17122);
                                _48338 = 4294967295u;
                                _48339 = _15314;
                                _48340 = _17041;
                                _48341 = _17094;
                            }
                            _17197 = _48335;
                            _17198 = _48336;
                            _17199 = _48337;
                            _17200 = _48338;
                            _17201 = _48339;
                            _17202 = _48340;
                            _17203 = _48341;
                        }
                        bool _17204 = 4294967295u == _17200;
                        precise float _17207 = 1.0f / abs(_16452);
                        precise float _17210 = (-0.0f) - _1236;
                        _17224 = (0u != (_17204 ? ((_17204 && (abs(asfloat(_17204 ? asuint(mad(_17210, asfloat(_17204 ? asuint(_17207) : _17198), 1.0f)) : _17198)) >= asfloat(_15603))) ? uint(_17204) : 0u) : 0u)) ? 4294967295u : 0u;
                        _17225 = _17197;
                        _17226 = asuint(_16726);
                        _17227 = _17199;
                        _17228 = _17200;
                        _17229 = _17201;
                        _17230 = _17202;
                        _17231 = _17203;
                    }
                    uint _17322;
                    uint _17323;
                    if (4294967295u == _17224)
                    {
                        precise float _17235 = 1.0f / abs(asfloat(_15577));
                        float _17236 = asfloat(_15580);
                        precise float _17237 = 0.25f * _17236;
                        bool _17238 = _17236 == 0.0f;
                        precise float _17240 = 1.0f / _1236;
                        float _17241 = asfloat(_15314);
                        precise float _17245 = 1.0f / abs(asfloat(_15565));
                        precise float _17247 = (-0.0f) - abs(_16452);
                        float _17249 = asfloat(_15583);
                        precise float _17253 = 1.0f / abs(asfloat(_15548));
                        bool _17256 = 0.02500000037252902984619140625f > abs(mad(_17247, _17235, 1.0f));
                        float _17258 = asfloat(_15544);
                        bool _17263 = 0.02500000037252902984619140625f > abs(mad(_17247, _17240, 1.0f));
                        bool _17266 = 0.02500000037252902984619140625f > abs(mad(_17247, _17245, 1.0f));
                        bool _17270 = 0.02500000037252902984619140625f > abs(mad(_17247, _17253, 1.0f));
                        uint _48333;
                        uint _48334;
                        if (_17256 ? false : (_17263 ? false : (_17266 ? false : (!_17270))))
                        {
                            _48333 = 0u;
                            _48334 = asuint(mad(0.25f, _17258, mad(0.25f, _17249, mad(0.25f, _17241, _17238 ? 0.0f : _17237))));
                        }
                        else
                        {
                            float _17277 = asfloat(_17263 ? 1065353216u : 0u);
                            float _17278 = asfloat(_17256 ? 1065353216u : 0u);
                            precise float _17279 = _17277 + _17278;
                            float _17280 = asfloat(_17270 ? 1065353216u : 0u);
                            float _17281 = asfloat(_17266 ? 1065353216u : 0u);
                            precise float _17282 = _17280 + _17281;
                            precise float _17283 = _17279 + _17282;
                            precise float _17284 = 1.0f / _17283;
                            precise float _17285 = _17284 * _17278;
                            bool _17286 = _17284 == 0.0f;
                            float _17289 = (_17286 || (_17278 == 0.0f)) ? 0.0f : _17285;
                            precise float _17290 = _17284 * _17277;
                            float _17293 = (_17286 || (_17277 == 0.0f)) ? 0.0f : _17290;
                            precise float _17294 = _17284 * _17281;
                            float _17297 = (_17286 || (_17281 == 0.0f)) ? 0.0f : _17294;
                            precise float _17298 = _17284 * _17280;
                            float _17301 = (_17286 || (_17280 == 0.0f)) ? 0.0f : _17298;
                            precise float _17302 = _17236 * _17289;
                            bool _17303 = _17289 == 0.0f;
                            float _17306 = asfloat(_15590);
                            precise float _17307 = _17306 * _17289;
                            _48333 = asuint(mad(asfloat(_15581), _17301, mad(asfloat(_15584), _17297, mad(asfloat(_15571), _17293, ((_17306 == 0.0f) || _17303) ? 0.0f : _17307))));
                            _48334 = asuint(mad(_17258, _17301, mad(_17249, _17297, mad(_17241, _17293, (_17238 || _17303) ? 0.0f : _17302))));
                        }
                        _17322 = _48333;
                        _17323 = _48334;
                    }
                    else
                    {
                        _17322 = _17225;
                        _17323 = _17229;
                    }
                    uint _17326 = (0.000244140625f <= asfloat(_17323)) ? _17323 : 0u;
                    float _17332 = asfloat(_17326);
                    uint _17347;
                    uint _17348;
                    uint _17349;
                    if (countbits(WaveActiveBallot(!(asfloat(WaveReadLaneAt(_17326, firstbitlow(WaveActiveBallot(true).x))) == _17332)).x) != 0u)
                    {
                        _17347 = 0u;
                        _17348 = 0u;
                        _17349 = 0u;
                    }
                    else
                    {
                        _17347 = uint((0.0f == _17332) && ((0.0f == _16325) && _16355));
                        _17348 = uint((1.0f == _17332) && (_16355 && (1.0f == _16325)));
                        _17349 = uint(_16355);
                    }
                    precise float _17352 = 0.5f + asfloat(_17322);
                    uint _17361 = WaveReadLaneFirst(_17349);
                    uint _17362 = uint(_17352);
                    uint _17368 = (((15u < _17362) ? 15u : _17362) << 8u) | uint(mad(255.0f, sqrt(_17332), 0.5f));
                    heap_RWTexture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((_16300 >> 2u) * 4 + 0))), NULL_SLOT))[uint2(_644, _623)] = asfloat(_17368).xxxx;
                    uint _17394 = asuint(heap_Texture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((_293 >> 2u) * 4 + 0))), NULL_SLOT)).Load(int3(uint2(_643, _624), 0u)).y);
                    precise float _17395 = _16434 - heap_Texture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((_279 >> 2u) * 4 + 0))), NULL_SLOT)).Load(int3(uint2(_643, _624), 0u)).x;
                    uint _17398 = 7u & _17394;
                    precise float _17399 = 1.0f / _17395;
                    uint _17400 = 1u & (_17394 >> 6u);
                    precise float _17404 = _16418 * _17399;
                    float _17407 = (_16445 || (_17399 == 0.0f)) ? 0.0f : _17404;
                    precise float _17410 = (-0.0f) - _17407;
                    float _17411 = ((1u == (3u & _17394)) || ((2u == _17398) || (1u == _17400))) ? _17410 : _17407;
                    uint _17439;
                    uint _17440;
                    uint _17441;
                    if (_15530)
                    {
                        precise float _17413 = 1.0f / abs(_17411);
                        precise float _17414 = (-0.0f) - _1236;
                        float _17415 = mad(_17414, _17413, 1.0f);
                        uint _17416 = asuint(_17415);
                        bool _17418 = 0.0199999995529651641845703125f > abs(_17415);
                        _17439 = _17418 ? ((_17418 && ((_17418 ? ((_17418 ? ((_17418 && (0.0f > _17411)) ? 4294967295u : 0u) : 4294967295u) + uint(_17418 && (0.0f < _17411))) : 4294967295u) != (_17418 ? ((_17418 ? (_632 ? 4294967295u : 0u) : _17416) + uint(_17418 && (0.0f < _619))) : _17416))) ? 4294967295u : 0u) : 4294967295u;
                        _17440 = 0u;
                        _17441 = _15314;
                    }
                    else
                    {
                        _17439 = _17398;
                        _17440 = _17400;
                        _17441 = _17228;
                    }
                    uint _18185;
                    uint _18186;
                    uint _18187;
                    uint _18188;
                    uint _18189;
                    uint _18190;
                    uint _18191;
                    uint _18192;
                    uint _18193;
                    if (_15530)
                    {
                        _18185 = _17439;
                        _18186 = _17440;
                        _18187 = _17368;
                        _18188 = _17368;
                        _18189 = _17226;
                        _18190 = _17227;
                        _18191 = _17441;
                        _18192 = _17230;
                        _18193 = _17231;
                    }
                    else
                    {
                        uint _17458 = asuint(asfloat(table_lists.Load<uint>((_139 >> 2u) * 4 + 0)));
                        uint _17459 = min(_17458, NULL_SLOT);
                        uint _17468 = asuint(asfloat(view_shifts.Load<uint>((min((min(_17458, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                        uint _17469 = 68u + _17468;
                        float _17476 = asfloat(heap_ByteAddressBuffer(_17459).Load<uint>((min(((_17469 < _17468) ? 68u : _17469), 2147483584u) >> 2u) * 4 + 0));
                        uint _17477 = 72u + _17468;
                        float _17484 = asfloat(heap_ByteAddressBuffer(_17459).Load<uint>((min(((_17477 < _17468) ? 72u : _17477), 2147483584u) >> 2u) * 4 + 0));
                        uint _17485 = 76u + _17468;
                        float _17492 = asfloat(heap_ByteAddressBuffer(_17459).Load<uint>((min(((_17485 < _17468) ? 76u : _17485), 2147483584u) >> 2u) * 4 + 0));
                        uint _17493 = 80u + _17468;
                        float _17500 = asfloat(heap_ByteAddressBuffer(_17459).Load<uint>((min(((_17493 < _17468) ? 80u : _17493), 2147483584u) >> 2u) * 4 + 0));
                        uint _17508 = asuint(asfloat(table_lists.Load<uint>((min(((_105 >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                        uint _17509 = min(_17508, NULL_SLOT);
                        uint _17518 = asuint(asfloat(view_shifts.Load<uint>((min((min(_17508, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                        precise float _17533 = 0.5f + float(_643);
                        precise float _17534 = 0.5f + float(_624);
                        float4 _17535 = heap_Texture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((min((((_105 + 256u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0))), NULL_SLOT)).Load(int3(uint2(_643, _624), 0u));
                        precise float _17539 = 1.0f / _17476;
                        uint _17540 = 272u + _17518;
                        uint _17548 = 276u + _17518;
                        uint _17556 = 280u + _17518;
                        precise float _17564 = 1.0f / _17484;
                        precise float _17565 = _17535.x + _17533;
                        precise float _17566 = _17535.y + _17534;
                        precise float _17567 = _17492 * _17565;
                        bool _17568 = _17492 == 0.0f;
                        float _17571 = (_17568 || (_17565 == 0.0f)) ? 0.0f : _17567;
                        precise float _17572 = _17500 * _17566;
                        bool _17573 = _17500 == 0.0f;
                        float _17576 = (_17573 || (_17566 == 0.0f)) ? 0.0f : _17572;
                        float _17577 = mad(_17476, _17571, -0.5f);
                        float _17578 = mad(_17484, _17576, -0.5f);
                        float _17579 = mad(_17571, 2.0f, -1.0f);
                        float _17584 = frac(_17577);
                        float _17586 = (_17584 >= 1.0f) ? 0.999999940395355224609375f : _17584;
                        float _17587 = frac(_17578);
                        float _17589 = (_17587 >= 1.0f) ? 0.999999940395355224609375f : _17587;
                        bool _17591 = abs(mad(_17576, 2.0f, -1.0f)) < 1.0f;
                        precise float _17592 = 1.0f + floor(_17577);
                        precise float _17593 = 1.0f + floor(_17578);
                        bool _17595 = abs(_17579) < 1.0f;
                        precise float _17596 = 1.0f - _17589;
                        precise float _17597 = _17589 * _17586;
                        bool _17598 = _17589 == 0.0f;
                        bool _17599 = _17586 == 0.0f;
                        float _17601 = (_17598 || _17599) ? 0.0f : _17597;
                        precise float _17602 = _17592 * _17539;
                        bool _17603 = _17592 == 0.0f;
                        precise float _17607 = _17593 * _17564;
                        bool _17608 = _17593 == 0.0f;
                        bool _17609 = _17564 == 0.0f;
                        precise float _17612 = _17596 * _17586;
                        bool _17613 = _17596 == 0.0f;
                        float _17615 = (_17613 || _17599) ? 0.0f : _17612;
                        float4 _17619 = heap_Texture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((min((((_105 + 160u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0))), NULL_SLOT)).GatherRed(_61, float2((_17603 || (_17539 == 0.0f)) ? 0.0f : _17602, (_17608 || _17609) ? 0.0f : _17607));
                        uint _17621 = asuint(_17619.x);
                        uint _17623 = asuint(_17619.y);
                        uint _17625 = asuint(_17619.z);
                        uint _17627 = asuint(_17619.w);
                        precise float _17628 = 1.0f - _17586;
                        precise float _17629 = _17596 * _17628;
                        bool _17630 = _17628 == 0.0f;
                        float _17632 = (_17613 || _17630) ? 0.0f : _17629;
                        precise float _17634 = _17628 * _17589;
                        float _17636 = (_17630 || _17598) ? 0.0f : _17634;
                        float _17639 = float(_17627 & 255u);
                        float _17641 = float(_17625 & 255u);
                        float _17643 = float(_17621 & 255u);
                        float _17645 = float(_17623 & 255u);
                        uint _17647 = (_17625 >> 8u) & 15u;
                        precise float _17648 = 0.0039215688593685626983642578125f * _17639;
                        float _17650 = (_17639 == 0.0f) ? 0.0f : _17648;
                        uint _17652 = (_17621 >> 8u) & 15u;
                        uint _17654 = (_17623 >> 8u) & 15u;
                        precise float _17655 = 0.0039215688593685626983642578125f * _17641;
                        float _17657 = (_17641 == 0.0f) ? 0.0f : _17655;
                        uint _17659 = (_17627 >> 8u) & 15u;
                        precise float _17660 = 0.0039215688593685626983642578125f * _17643;
                        float _17662 = (_17643 == 0.0f) ? 0.0f : _17660;
                        precise float _17663 = 0.0039215688593685626983642578125f * _17645;
                        float _17665 = (_17645 == 0.0f) ? 0.0f : _17663;
                        float _17667 = float(_17647 & 255u);
                        precise float _17669 = _17657 * _17657;
                        float _17671 = (_17657 == 0.0f) ? 0.0f : _17669;
                        precise float _17675 = _17662 * _17662;
                        precise float _17682 = _17650 * _17650;
                        float _17684 = (_17650 == 0.0f) ? 0.0f : _17682;
                        precise float _17686 = _17665 * _17665;
                        uint _18158;
                        uint _18159;
                        uint _18160;
                        uint _18161;
                        uint _18162;
                        uint _18163;
                        uint _18164;
                        if (_17591 ? (!_17595) : true)
                        {
                            _18158 = 1065353216u;
                            _18159 = asuint(_17632);
                            _18160 = asuint(_17636);
                            _18161 = 4294967295u;
                            _18162 = _15314;
                            _18163 = _17230;
                            _18164 = _17231;
                        }
                        else
                        {
                            precise float _17703 = _17492 * _17592;
                            precise float _17706 = _17500 * _17593;
                            precise float _17709 = _16410 + _16410;
                            precise float _17711 = _17534 + _17534;
                            precise float _17712 = 1.0f - mad(_17500, _17566, _17576);
                            float _17713 = abs(_17411);
                            precise float _17714 = _17713 * _17709;
                            float _17718 = ((_17713 == 0.0f) || (_17709 == 0.0f)) ? 0.0f : _17714;
                            uint _17727 = asuint(asfloat(table_lists.Load<uint>((_169 >> 2u) * 4 + 0)));
                            bool _17729 = (_17727 >> 31u) != 0u;
                            uint _17732 = _17729 ? (_17727 << 4u) : 0u;
                            uint _17733 = min((_17729 ? HEAP_VIEW_SLOT : _17727), NULL_SLOT);
                            uint _17736 = min(_17732, 2147483584u) >> 2u;
                            float3 _17746 = asfloat(uint3(heap_ByteAddressBuffer(_17733).Load<uint>(_17736 * 4 + 0), heap_ByteAddressBuffer(_17733).Load<uint>((_17736 + 1u) * 4 + 0), heap_ByteAddressBuffer(_17733).Load<uint>((_17736 + 2u) * 4 + 0)));
                            uint _17752 = min((_17732 + 16u), 2147483584u) >> 2u;
                            float3 _17762 = asfloat(uint3(heap_ByteAddressBuffer(_17733).Load<uint>(_17752 * 4 + 0), heap_ByteAddressBuffer(_17733).Load<uint>((_17752 + 1u) * 4 + 0), heap_ByteAddressBuffer(_17733).Load<uint>((_17752 + 2u) * 4 + 0)));
                            uint _17768 = min((_17732 + 32u), 2147483584u) >> 2u;
                            float3 _17778 = asfloat(uint3(heap_ByteAddressBuffer(_17733).Load<uint>(_17768 * 4 + 0), heap_ByteAddressBuffer(_17733).Load<uint>((_17768 + 1u) * 4 + 0), heap_ByteAddressBuffer(_17733).Load<uint>((_17768 + 2u) * 4 + 0)));
                            uint _17784 = min((_17732 + 48u), 2147483584u) >> 2u;
                            float3 _17794 = asfloat(uint3(heap_ByteAddressBuffer(_17733).Load<uint>(_17784 * 4 + 0), heap_ByteAddressBuffer(_17733).Load<uint>((_17784 + 1u) * 4 + 0), heap_ByteAddressBuffer(_17733).Load<uint>((_17784 + 2u) * 4 + 0)));
                            float _17795 = _17794.x;
                            float _17796 = _17794.y;
                            float _17797 = _17794.z;
                            uint _17802 = asuint(asfloat(table_lists.Load<uint>((_139 >> 2u) * 4 + 0)));
                            uint _17803 = min(_17802, NULL_SLOT);
                            uint _17812 = asuint(asfloat(view_shifts.Load<uint>((min((min(_17802, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                            uint _17813 = 16u + _17812;
                            uint _17821 = 20u + _17812;
                            uint _17829 = 24u + _17812;
                            uint _17837 = 28u + _17812;
                            uint _17845 = 32u + _17812;
                            uint _17853 = 36u + _17812;
                            uint _17861 = 40u + _17812;
                            uint _17869 = 44u + _17812;
                            uint _17877 = 48u + _17812;
                            precise float _17885 = _17533 + _17533;
                            precise float _17886 = (-0.0f) - _17711;
                            float _17887 = mad(_17886, _17500, 1.0f);
                            float4 _17899 = heap_Texture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((min((((_105 + 224u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0))), NULL_SLOT)).GatherRed(_61, float2((_17568 || _17603) ? 0.0f : _17703, (_17573 || _17608) ? 0.0f : _17706));
                            float _17904 = mad(_17885, _17492, -1.0f);
                            precise float _17906 = _17718 * _17564;
                            float _17909 = ((_17718 == 0.0f) || _17609) ? 0.0f : _17906;
                            float _17915 = mad(_17762.x, _17579, mad(_17762.y, _17712, _17762.z));
                            float _17916 = mad(_17746.x, _17579, mad(_17746.y, _17712, _17746.z));
                            float _17918 = mad(_17778.x, _17579, mad(_17778.y, _17712, _17778.z));
                            precise float _17920 = ((((1065353216u | _15605) & 2147483647u) == 0u) ? asfloat(1065353216u & _15605) : max(1.0f, asfloat(_15605))) * asfloat((_17591 && (_17595 && (0.0f > _17411))) ? 1077936128u : 1099956224u);
                            float _17921 = mad(asfloat(heap_ByteAddressBuffer(_17803).Load<uint>((min(((_17837 < _17812) ? 28u : _17837), 2147483584u) >> 2u) * 4 + 0)), _17904, mad(_17887, asfloat(heap_ByteAddressBuffer(_17803).Load<uint>((min(((_17845 < _17812) ? 32u : _17845), 2147483584u) >> 2u) * 4 + 0)), asfloat(heap_ByteAddressBuffer(_17803).Load<uint>((min(((_17853 < _17812) ? 36u : _17853), 2147483584u) >> 2u) * 4 + 0))));
                            float _17922 = mad(asfloat(heap_ByteAddressBuffer(_17803).Load<uint>((min(((_17813 < _17812) ? 16u : _17813), 2147483584u) >> 2u) * 4 + 0)), _17904, mad(_17887, asfloat(heap_ByteAddressBuffer(_17803).Load<uint>((min(((_17821 < _17812) ? 20u : _17821), 2147483584u) >> 2u) * 4 + 0)), asfloat(heap_ByteAddressBuffer(_17803).Load<uint>((min(((_17829 < _17812) ? 24u : _17829), 2147483584u) >> 2u) * 4 + 0))));
                            float _17923 = mad(asfloat(heap_ByteAddressBuffer(_17803).Load<uint>((min(((_17861 < _17812) ? 40u : _17861), 2147483584u) >> 2u) * 4 + 0)), _17904, mad(_17887, asfloat(heap_ByteAddressBuffer(_17803).Load<uint>((min(((_17869 < _17812) ? 44u : _17869), 2147483584u) >> 2u) * 4 + 0)), asfloat(heap_ByteAddressBuffer(_17803).Load<uint>((min(((_17877 < _17812) ? 48u : _17877), 2147483584u) >> 2u) * 4 + 0))));
                            precise float _17925 = _17920 * _17909;
                            float _17929 = ((_17920 == 0.0f) || (_17909 == 0.0f)) ? 0.0f : _17925;
                            float _17930 = abs(_17899.z);
                            precise float _17931 = _17915 * _17930;
                            bool _17932 = _17915 == 0.0f;
                            bool _17933 = _17930 == 0.0f;
                            float _17936 = abs(_17899.y);
                            precise float _17937 = _17915 * _17936;
                            bool _17938 = _17936 == 0.0f;
                            float _17941 = abs(_17899.w);
                            precise float _17942 = _17915 * _17941;
                            bool _17943 = _17941 == 0.0f;
                            precise float _17946 = _17916 * _17930;
                            bool _17947 = _17916 == 0.0f;
                            float _17950 = abs(_17899.x);
                            precise float _17951 = _17915 * _17950;
                            bool _17952 = _17950 == 0.0f;
                            precise float _17955 = (-0.0f) - ((_17932 || _17933) ? 0.0f : _17931);
                            precise float _17957 = (-0.0f) - ((_17932 || _17938) ? 0.0f : _17937);
                            precise float _17959 = _17916 * _17936;
                            precise float _17962 = _17916 * _17941;
                            precise float _17965 = (-0.0f) - ((_17932 || _17943) ? 0.0f : _17942);
                            precise float _17967 = (-0.0f) - ((_17932 || _17952) ? 0.0f : _17951);
                            precise float _17969 = _17918 * _17930;
                            bool _17970 = _17918 == 0.0f;
                            precise float _17973 = (-0.0f) - ((_17947 || _17933) ? 0.0f : _17946);
                            precise float _17975 = _17918 * _17936;
                            precise float _17978 = _17796 + mad(_17921, _17713, _17955);
                            precise float _17979 = (-0.0f) - ((_17947 || _17938) ? 0.0f : _17959);
                            precise float _17981 = _17916 * _17950;
                            precise float _17984 = _17796 + mad(_17921, _17713, _17957);
                            precise float _17985 = _17918 * _17941;
                            precise float _17988 = (-0.0f) - ((_17947 || _17943) ? 0.0f : _17962);
                            precise float _17990 = _17796 + mad(_17921, _17713, _17965);
                            precise float _17991 = (-0.0f) - ((_17970 || _17933) ? 0.0f : _17969);
                            precise float _17993 = (-0.0f) - ((_17970 || _17938) ? 0.0f : _17975);
                            precise float _17995 = (-0.0f) - asfloat(heap_ByteAddressBuffer(_17509).Load<uint>((min(((_17548 < _17518) ? 276u : _17548), 2147483584u) >> 2u) * 4 + 0));
                            precise float _17996 = _17995 * _17978;
                            bool _17997 = _17995 == 0.0f;
                            bool _17998 = _17978 == 0.0f;
                            precise float _18001 = _17795 + mad(_17922, _17713, _17973);
                            precise float _18002 = _17978 * _17978;
                            precise float _18004 = _17918 * _17950;
                            precise float _18007 = (-0.0f) - ((_17947 || _17952) ? 0.0f : _17981);
                            precise float _18009 = _17795 + mad(_17922, _17713, _17979);
                            precise float _18010 = _17995 * _17984;
                            bool _18011 = _17984 == 0.0f;
                            precise float _18014 = _17984 * _17984;
                            precise float _18016 = _17796 + mad(_17921, _17713, _17967);
                            precise float _18017 = (-0.0f) - ((_17970 || _17943) ? 0.0f : _17985);
                            precise float _18019 = _17995 * _17990;
                            bool _18020 = _17990 == 0.0f;
                            precise float _18023 = _17795 + mad(_17922, _17713, _17988);
                            precise float _18024 = _17990 * _17990;
                            precise float _18026 = (-0.0f) - ((_17970 || _17952) ? 0.0f : _18004);
                            precise float _18028 = _17795 + mad(_17922, _17713, _18007);
                            precise float _18029 = _17995 * _18016;
                            bool _18030 = _18016 == 0.0f;
                            precise float _18033 = _18016 * _18016;
                            precise float _18035 = _17797 + mad(_17923, _17713, _17991);
                            precise float _18036 = (-0.0f) - asfloat(heap_ByteAddressBuffer(_17509).Load<uint>((min(((_17540 < _17518) ? 272u : _17540), 2147483584u) >> 2u) * 4 + 0));
                            precise float _18039 = _17797 + mad(_17923, _17713, _17993);
                            precise float _18042 = _17797 + mad(_17923, _17713, _18017);
                            precise float _18045 = (-0.0f) - asfloat(heap_ByteAddressBuffer(_17509).Load<uint>((min(((_17556 < _17518) ? 280u : _17556), 2147483584u) >> 2u) * 4 + 0));
                            float _18046 = mad(_18045, _18035, mad(_18036, _18001, (_17997 || _17998) ? 0.0f : _17996));
                            precise float _18048 = _17797 + mad(_17923, _17713, _18026);
                            float _18051 = mad(_18045, _18039, mad(_18036, _18009, (_17997 || _18011) ? 0.0f : _18010));
                            float _18053 = mad(_18045, _18042, mad(_18036, _18023, (_17997 || _18020) ? 0.0f : _18019));
                            uint _18054 = asuint(_18053);
                            float _18056 = mad(_18045, _18048, mad(_18036, _18028, (_17997 || _18030) ? 0.0f : _18029));
                            precise float _18058 = (-0.0f) - _18046;
                            precise float _18060 = (-0.0f) - _18051;
                            float _18061 = mad(_18060, _18051, mad(_18039, _18039, mad(_18009, _18009, _18011 ? 0.0f : _18014)));
                            uint _18062 = asuint(_18061);
                            precise float _18063 = (-0.0f) - _18053;
                            precise float _18065 = (-0.0f) - _18056;
                            float _18078 = asfloat((_17591 && (_17595 && ((0u != _17647) && (sqrt(mad(_18058, _18046, mad(_18035, _18035, mad(_18001, _18001, _17998 ? 0.0f : _18002)))) < _17929)))) ? 1065353216u : 0u);
                            precise float _18079 = _17615 * _18078;
                            float _18083 = ((_17615 == 0.0f) || (_18078 == 0.0f)) ? 0.0f : _18079;
                            float _18093 = asfloat((_17591 && (_17595 && ((0u != _17654) && (sqrt(_18061) < _17929)))) ? 1065353216u : 0u);
                            precise float _18094 = _17601 * _18093;
                            float _18098 = ((_17601 == 0.0f) || (_18093 == 0.0f)) ? 0.0f : _18094;
                            float _18103 = asfloat((_17591 && (_17595 && ((0u != _17659) && (sqrt(mad(_18063, _18053, mad(_18042, _18042, mad(_18023, _18023, _18020 ? 0.0f : _18024)))) < _17929)))) ? 1065353216u : 0u);
                            precise float _18105 = _17632 * _18103;
                            float _18109 = ((_17632 == 0.0f) || (_18103 == 0.0f)) ? 0.0f : _18105;
                            float _18110 = asfloat((_17591 && (_17595 && ((0u != _17652) && (sqrt(mad(_18065, _18056, mad(_18048, _18048, mad(_18028, _18028, _18030 ? 0.0f : _18033)))) < _17929)))) ? 1065353216u : 0u);
                            precise float _18112 = _17636 * _18110;
                            float _18116 = ((_17636 == 0.0f) || (_18110 == 0.0f)) ? 0.0f : _18112;
                            precise float _18118 = mad(_17632, _18103, _18083) + mad(_17636, _18110, _18098);
                            uint _48326;
                            uint _48327;
                            uint _48328;
                            uint _48329;
                            uint _48330;
                            uint _48331;
                            uint _48332;
                            if (9.9999997473787516355514526367188e-05f < _18118)
                            {
                                precise float _18121 = 1.0f / _18118;
                                precise float _18123 = _18121 * _18083;
                                bool _18124 = _18121 == 0.0f;
                                float _18127 = (_18124 || (_18083 == 0.0f)) ? 0.0f : _18123;
                                precise float _18128 = _18121 * _18109;
                                float _18131 = (_18124 || (_18109 == 0.0f)) ? 0.0f : _18128;
                                precise float _18132 = _18121 * _18098;
                                float _18135 = (_18124 || (_18098 == 0.0f)) ? 0.0f : _18132;
                                precise float _18136 = _18121 * _18116;
                                float _18139 = (_18124 || (_18116 == 0.0f)) ? 0.0f : _18136;
                                precise float _18141 = _17667 * _18127;
                                bool _18143 = _18127 == 0.0f;
                                precise float _18146 = _17671 * _18127;
                                _48326 = asuint(mad(float(_17652 & 255u), _18139, mad(float(_17654 & 255u), _18135, mad(float(_17659 & 255u), _18131, ((_17667 == 0.0f) || _18143) ? 0.0f : _18141))));
                                _48327 = asuint(_18139);
                                _48328 = asuint(_18121);
                                _48329 = 0u;
                                _48330 = asuint(mad((_17662 == 0.0f) ? 0.0f : _17675, _18139, mad((_17665 == 0.0f) ? 0.0f : _17686, _18135, mad(_17684, _18131, ((_17671 == 0.0f) || _18143) ? 0.0f : _18146))));
                                _48331 = _18054;
                                _48332 = _18062;
                            }
                            else
                            {
                                _48326 = 1065353216u;
                                _48327 = asuint(_18116);
                                _48328 = asuint(_18118);
                                _48329 = 4294967295u;
                                _48330 = _15314;
                                _48331 = _18054;
                                _48332 = _18062;
                            }
                            _18158 = _48326;
                            _18159 = _48327;
                            _18160 = _48328;
                            _18161 = _48329;
                            _18162 = _48330;
                            _18163 = _48331;
                            _18164 = _48332;
                        }
                        bool _18165 = 4294967295u == _18161;
                        precise float _18168 = 1.0f / abs(_17411);
                        precise float _18171 = (-0.0f) - _1236;
                        _18185 = (0u != (_18165 ? ((_18165 && (abs(asfloat(_18165 ? asuint(mad(_18171, asfloat(_18165 ? asuint(_18168) : _18159), 1.0f)) : _18159)) >= asfloat(_15603))) ? uint(_18165) : 0u) : 0u)) ? 4294967295u : 0u;
                        _18186 = _18158;
                        _18187 = _18160;
                        _18188 = asuint(_17684);
                        _18189 = asuint(_17667);
                        _18190 = asuint(_17671);
                        _18191 = _18162;
                        _18192 = _18163;
                        _18193 = _18164;
                    }
                    uint _18283;
                    uint _18284;
                    if (4294967295u == _18185)
                    {
                        precise float _18197 = 1.0f / abs(asfloat(_15577));
                        float _18198 = asfloat(_15580);
                        precise float _18199 = 0.25f * _18198;
                        bool _18200 = _18198 == 0.0f;
                        precise float _18202 = 1.0f / _1236;
                        float _18203 = asfloat(_15314);
                        precise float _18207 = 1.0f / abs(asfloat(_15565));
                        precise float _18209 = (-0.0f) - abs(_17411);
                        float _18211 = asfloat(_15583);
                        precise float _18215 = 1.0f / abs(asfloat(_15548));
                        bool _18218 = 0.02500000037252902984619140625f > abs(mad(_18209, _18197, 1.0f));
                        float _18219 = asfloat(_15544);
                        bool _18224 = 0.02500000037252902984619140625f > abs(mad(_18209, _18202, 1.0f));
                        bool _18227 = 0.02500000037252902984619140625f > abs(mad(_18209, _18207, 1.0f));
                        bool _18231 = 0.02500000037252902984619140625f > abs(mad(_18209, _18215, 1.0f));
                        uint _48324;
                        uint _48325;
                        if (_18218 ? false : (_18224 ? false : (_18227 ? false : (!_18231))))
                        {
                            _48324 = 0u;
                            _48325 = asuint(mad(0.25f, _18219, mad(0.25f, _18211, mad(0.25f, _18203, _18200 ? 0.0f : _18199))));
                        }
                        else
                        {
                            float _18238 = asfloat(_18224 ? 1065353216u : 0u);
                            float _18239 = asfloat(_18218 ? 1065353216u : 0u);
                            precise float _18240 = _18238 + _18239;
                            float _18241 = asfloat(_18231 ? 1065353216u : 0u);
                            float _18242 = asfloat(_18227 ? 1065353216u : 0u);
                            precise float _18243 = _18241 + _18242;
                            precise float _18244 = _18240 + _18243;
                            precise float _18245 = 1.0f / _18244;
                            precise float _18246 = _18245 * _18239;
                            bool _18247 = _18245 == 0.0f;
                            float _18250 = (_18247 || (_18239 == 0.0f)) ? 0.0f : _18246;
                            precise float _18251 = _18245 * _18238;
                            float _18254 = (_18247 || (_18238 == 0.0f)) ? 0.0f : _18251;
                            precise float _18255 = _18245 * _18242;
                            float _18258 = (_18247 || (_18242 == 0.0f)) ? 0.0f : _18255;
                            precise float _18259 = _18245 * _18241;
                            float _18262 = (_18247 || (_18241 == 0.0f)) ? 0.0f : _18259;
                            precise float _18263 = _18198 * _18250;
                            bool _18264 = _18250 == 0.0f;
                            float _18267 = asfloat(_15590);
                            precise float _18268 = _18267 * _18250;
                            _48324 = asuint(mad(asfloat(_15581), _18262, mad(asfloat(_15584), _18258, mad(asfloat(_15571), _18254, ((_18267 == 0.0f) || _18264) ? 0.0f : _18268))));
                            _48325 = asuint(mad(_18219, _18262, mad(_18211, _18258, mad(_18203, _18254, (_18200 || _18264) ? 0.0f : _18263))));
                        }
                        _18283 = _48324;
                        _18284 = _48325;
                    }
                    else
                    {
                        _18283 = _18186;
                        _18284 = _18191;
                    }
                    uint _18287 = (0.000244140625f <= asfloat(_18284)) ? _18284 : 0u;
                    float _18293 = asfloat(_18287);
                    uint _18308;
                    uint _18309;
                    uint _18310;
                    if (countbits(WaveActiveBallot(!(asfloat(WaveReadLaneAt(_18287, firstbitlow(WaveActiveBallot(true).x))) == _18293)).x) != 0u)
                    {
                        _18308 = 0u;
                        _18309 = 0u;
                        _18310 = 0u;
                    }
                    else
                    {
                        _18308 = _17361;
                        _18309 = uint((0u != _17347) && (0.0f == _18293));
                        _18310 = uint((0u != _17348) && (1.0f == _18293));
                    }
                    precise float _18313 = 0.5f + asfloat(_18283);
                    uint _18322 = uint(_18313);
                    heap_RWTexture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((_16300 >> 2u) * 4 + 0))), NULL_SLOT))[uint2(_643, _624)] = asfloat((((15u < _18322) ? 15u : _18322) << 8u) | uint(mad(255.0f, sqrt(_18293), 0.5f))).xxxx;
                    uint _18354 = asuint(heap_Texture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((_293 >> 2u) * 4 + 0))), NULL_SLOT)).Load(int3(uint2(_642, _641), 0u)).y);
                    precise float _18355 = _16434 - heap_Texture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((_279 >> 2u) * 4 + 0))), NULL_SLOT)).Load(int3(uint2(_642, _641), 0u)).x;
                    uint _18358 = 7u & _18354;
                    precise float _18359 = 1.0f / _18355;
                    uint _18360 = 1u & (_18354 >> 6u);
                    precise float _18364 = _16418 * _18359;
                    float _18367 = (_16445 || (_18359 == 0.0f)) ? 0.0f : _18364;
                    precise float _18370 = (-0.0f) - _18367;
                    float _18371 = ((1u == (3u & _18354)) || ((2u == _18358) || (1u == _18360))) ? _18370 : _18367;
                    uint _18399;
                    uint _18400;
                    uint _18401;
                    if (_15530)
                    {
                        precise float _18373 = 1.0f / abs(_18371);
                        precise float _18374 = (-0.0f) - _1236;
                        float _18375 = mad(_18374, _18373, 1.0f);
                        bool _18378 = 0.0199999995529651641845703125f > abs(_18375);
                        _18399 = _18378 ? ((_18378 && ((_18378 ? ((_18378 ? ((_18378 && (0.0f > _18371)) ? 4294967295u : 0u) : 4294967295u) + uint(_18378 && (0.0f < _18371))) : 4294967295u) != (_18378 ? ((_18378 ? (_632 ? 4294967295u : 0u) : asuint(_18375)) + uint(_18378 && (0.0f < _619))) : _18283))) ? 4294967295u : 0u) : 4294967295u;
                        _18400 = 0u;
                        _18401 = _15314;
                    }
                    else
                    {
                        _18399 = _18358;
                        _18400 = _18360;
                        _18401 = _18190;
                    }
                    uint _19142;
                    uint _19143;
                    uint _19144;
                    uint _19145;
                    uint _19146;
                    uint _19147;
                    uint _19148;
                    uint _19149;
                    if (_15530)
                    {
                        _19142 = _18399;
                        _19143 = _18400;
                        _19144 = _18187;
                        _19145 = _18188;
                        _19146 = _18189;
                        _19147 = _18401;
                        _19148 = _18192;
                        _19149 = _18193;
                    }
                    else
                    {
                        uint _18419 = asuint(asfloat(table_lists.Load<uint>((_139 >> 2u) * 4 + 0)));
                        uint _18420 = min(_18419, NULL_SLOT);
                        uint _18429 = asuint(asfloat(view_shifts.Load<uint>((min((min(_18419, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                        uint _18430 = 68u + _18429;
                        float _18437 = asfloat(heap_ByteAddressBuffer(_18420).Load<uint>((min(((_18430 < _18429) ? 68u : _18430), 2147483584u) >> 2u) * 4 + 0));
                        uint _18438 = 72u + _18429;
                        float _18445 = asfloat(heap_ByteAddressBuffer(_18420).Load<uint>((min(((_18438 < _18429) ? 72u : _18438), 2147483584u) >> 2u) * 4 + 0));
                        uint _18446 = 76u + _18429;
                        float _18453 = asfloat(heap_ByteAddressBuffer(_18420).Load<uint>((min(((_18446 < _18429) ? 76u : _18446), 2147483584u) >> 2u) * 4 + 0));
                        uint _18454 = 80u + _18429;
                        float _18461 = asfloat(heap_ByteAddressBuffer(_18420).Load<uint>((min(((_18454 < _18429) ? 80u : _18454), 2147483584u) >> 2u) * 4 + 0));
                        uint _18469 = asuint(asfloat(table_lists.Load<uint>((min(((_105 >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                        uint _18470 = min(_18469, NULL_SLOT);
                        uint _18479 = asuint(asfloat(view_shifts.Load<uint>((min((min(_18469, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                        precise float _18493 = 0.5f + float(_641);
                        precise float _18494 = 0.5f + float(_642);
                        float4 _18495 = heap_Texture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((min((((_105 + 256u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0))), NULL_SLOT)).Load(int3(uint2(_642, _641), 0u));
                        precise float _18499 = 1.0f / _18445;
                        uint _18500 = 272u + _18479;
                        uint _18508 = 276u + _18479;
                        uint _18516 = 280u + _18479;
                        precise float _18524 = _18495.x + _18494;
                        precise float _18525 = _18495.y + _18493;
                        precise float _18526 = 1.0f / _18437;
                        precise float _18527 = _18453 * _18524;
                        bool _18528 = _18453 == 0.0f;
                        float _18531 = (_18528 || (_18524 == 0.0f)) ? 0.0f : _18527;
                        precise float _18532 = _18461 * _18525;
                        bool _18533 = _18461 == 0.0f;
                        float _18536 = (_18533 || (_18525 == 0.0f)) ? 0.0f : _18532;
                        float _18537 = mad(_18437, _18531, -0.5f);
                        float _18538 = mad(_18445, _18536, -0.5f);
                        float _18539 = mad(_18531, 2.0f, -1.0f);
                        float _18544 = frac(_18537);
                        float _18546 = (_18544 >= 1.0f) ? 0.999999940395355224609375f : _18544;
                        float _18547 = frac(_18538);
                        float _18549 = (_18547 >= 1.0f) ? 0.999999940395355224609375f : _18547;
                        bool _18551 = abs(mad(_18536, 2.0f, -1.0f)) < 1.0f;
                        precise float _18552 = 1.0f + floor(_18537);
                        precise float _18553 = 1.0f + floor(_18538);
                        bool _18555 = abs(_18539) < 1.0f;
                        precise float _18556 = 1.0f - _18549;
                        precise float _18557 = _18549 * _18546;
                        bool _18558 = _18549 == 0.0f;
                        bool _18559 = _18546 == 0.0f;
                        float _18561 = (_18558 || _18559) ? 0.0f : _18557;
                        precise float _18562 = _18552 * _18526;
                        bool _18563 = _18552 == 0.0f;
                        precise float _18567 = _18553 * _18499;
                        bool _18568 = _18553 == 0.0f;
                        bool _18569 = _18499 == 0.0f;
                        precise float _18572 = _18556 * _18546;
                        bool _18573 = _18556 == 0.0f;
                        float _18575 = (_18573 || _18559) ? 0.0f : _18572;
                        float4 _18579 = heap_Texture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((min((((_105 + 160u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0))), NULL_SLOT)).GatherRed(_61, float2((_18563 || (_18526 == 0.0f)) ? 0.0f : _18562, (_18568 || _18569) ? 0.0f : _18567));
                        uint _18581 = asuint(_18579.x);
                        uint _18583 = asuint(_18579.y);
                        uint _18585 = asuint(_18579.z);
                        uint _18587 = asuint(_18579.w);
                        precise float _18588 = 1.0f - _18546;
                        precise float _18589 = _18556 * _18588;
                        bool _18590 = _18588 == 0.0f;
                        float _18592 = (_18573 || _18590) ? 0.0f : _18589;
                        precise float _18594 = _18588 * _18549;
                        float _18596 = (_18590 || _18558) ? 0.0f : _18594;
                        float _18598 = float(_18587 & 255u);
                        float _18600 = float(_18585 & 255u);
                        float _18602 = float(_18581 & 255u);
                        float _18604 = float(_18583 & 255u);
                        uint _18606 = (_18585 >> 8u) & 15u;
                        precise float _18607 = 0.0039215688593685626983642578125f * _18598;
                        float _18609 = (_18598 == 0.0f) ? 0.0f : _18607;
                        uint _18611 = (_18581 >> 8u) & 15u;
                        uint _18613 = (_18583 >> 8u) & 15u;
                        precise float _18614 = 0.0039215688593685626983642578125f * _18600;
                        float _18616 = (_18600 == 0.0f) ? 0.0f : _18614;
                        uint _18618 = (_18587 >> 8u) & 15u;
                        precise float _18619 = 0.0039215688593685626983642578125f * _18602;
                        float _18621 = (_18602 == 0.0f) ? 0.0f : _18619;
                        precise float _18622 = 0.0039215688593685626983642578125f * _18604;
                        float _18624 = (_18604 == 0.0f) ? 0.0f : _18622;
                        float _18626 = float(_18606 & 255u);
                        precise float _18628 = _18616 * _18616;
                        float _18630 = (_18616 == 0.0f) ? 0.0f : _18628;
                        float _18633 = float(_18618 & 255u);
                        precise float _18635 = _18621 * _18621;
                        precise float _18642 = _18609 * _18609;
                        float _18644 = (_18609 == 0.0f) ? 0.0f : _18642;
                        precise float _18646 = _18624 * _18624;
                        uint _19116;
                        uint _19117;
                        uint _19118;
                        uint _19119;
                        uint _19120;
                        uint _19121;
                        if (_18551 ? (!_18555) : true)
                        {
                            _19116 = 1065353216u;
                            _19117 = asuint(_18592);
                            _19118 = 4294967295u;
                            _19119 = _15314;
                            _19120 = _18192;
                            _19121 = _18193;
                        }
                        else
                        {
                            precise float _18663 = _18453 * _18552;
                            precise float _18666 = _18461 * _18553;
                            precise float _18669 = _16410 + _16410;
                            precise float _18671 = _18493 + _18493;
                            precise float _18672 = 1.0f - mad(_18461, _18525, _18536);
                            float _18673 = abs(_18371);
                            precise float _18674 = _18673 * _18669;
                            float _18678 = ((_18673 == 0.0f) || (_18669 == 0.0f)) ? 0.0f : _18674;
                            uint _18687 = asuint(asfloat(table_lists.Load<uint>((_169 >> 2u) * 4 + 0)));
                            bool _18689 = (_18687 >> 31u) != 0u;
                            uint _18692 = _18689 ? (_18687 << 4u) : 0u;
                            uint _18693 = min((_18689 ? HEAP_VIEW_SLOT : _18687), NULL_SLOT);
                            uint _18696 = min(_18692, 2147483584u) >> 2u;
                            float3 _18706 = asfloat(uint3(heap_ByteAddressBuffer(_18693).Load<uint>(_18696 * 4 + 0), heap_ByteAddressBuffer(_18693).Load<uint>((_18696 + 1u) * 4 + 0), heap_ByteAddressBuffer(_18693).Load<uint>((_18696 + 2u) * 4 + 0)));
                            uint _18712 = min((_18692 + 16u), 2147483584u) >> 2u;
                            float3 _18722 = asfloat(uint3(heap_ByteAddressBuffer(_18693).Load<uint>(_18712 * 4 + 0), heap_ByteAddressBuffer(_18693).Load<uint>((_18712 + 1u) * 4 + 0), heap_ByteAddressBuffer(_18693).Load<uint>((_18712 + 2u) * 4 + 0)));
                            uint _18728 = min((_18692 + 32u), 2147483584u) >> 2u;
                            float3 _18738 = asfloat(uint3(heap_ByteAddressBuffer(_18693).Load<uint>(_18728 * 4 + 0), heap_ByteAddressBuffer(_18693).Load<uint>((_18728 + 1u) * 4 + 0), heap_ByteAddressBuffer(_18693).Load<uint>((_18728 + 2u) * 4 + 0)));
                            uint _18744 = min((_18692 + 48u), 2147483584u) >> 2u;
                            float3 _18754 = asfloat(uint3(heap_ByteAddressBuffer(_18693).Load<uint>(_18744 * 4 + 0), heap_ByteAddressBuffer(_18693).Load<uint>((_18744 + 1u) * 4 + 0), heap_ByteAddressBuffer(_18693).Load<uint>((_18744 + 2u) * 4 + 0)));
                            float _18755 = _18754.x;
                            float _18756 = _18754.y;
                            float _18757 = _18754.z;
                            uint _18762 = asuint(asfloat(table_lists.Load<uint>((_139 >> 2u) * 4 + 0)));
                            uint _18763 = min(_18762, NULL_SLOT);
                            uint _18772 = asuint(asfloat(view_shifts.Load<uint>((min((min(_18762, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                            uint _18773 = 16u + _18772;
                            uint _18781 = 20u + _18772;
                            uint _18789 = 24u + _18772;
                            uint _18797 = 28u + _18772;
                            uint _18805 = 32u + _18772;
                            uint _18813 = 36u + _18772;
                            uint _18821 = 40u + _18772;
                            uint _18829 = 44u + _18772;
                            uint _18837 = 48u + _18772;
                            precise float _18845 = _18494 + _18494;
                            precise float _18846 = (-0.0f) - _18671;
                            float _18847 = mad(_18846, _18461, 1.0f);
                            float4 _18859 = heap_Texture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((min((((_105 + 224u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0))), NULL_SLOT)).GatherRed(_61, float2((_18528 || _18563) ? 0.0f : _18663, (_18533 || _18568) ? 0.0f : _18666));
                            float _18864 = mad(_18845, _18453, -1.0f);
                            precise float _18866 = _18678 * _18499;
                            float _18869 = ((_18678 == 0.0f) || _18569) ? 0.0f : _18866;
                            float _18875 = mad(_18722.x, _18539, mad(_18722.y, _18672, _18722.z));
                            float _18876 = mad(_18706.x, _18539, mad(_18706.y, _18672, _18706.z));
                            float _18878 = mad(_18738.x, _18539, mad(_18738.y, _18672, _18738.z));
                            precise float _18880 = ((((1065353216u | _15605) & 2147483647u) == 0u) ? asfloat(1065353216u & _15605) : max(1.0f, asfloat(_15605))) * asfloat((_18551 && (_18555 && (0.0f > _18371))) ? 1077936128u : 1099956224u);
                            float _18881 = mad(asfloat(heap_ByteAddressBuffer(_18763).Load<uint>((min(((_18797 < _18772) ? 28u : _18797), 2147483584u) >> 2u) * 4 + 0)), _18864, mad(_18847, asfloat(heap_ByteAddressBuffer(_18763).Load<uint>((min(((_18805 < _18772) ? 32u : _18805), 2147483584u) >> 2u) * 4 + 0)), asfloat(heap_ByteAddressBuffer(_18763).Load<uint>((min(((_18813 < _18772) ? 36u : _18813), 2147483584u) >> 2u) * 4 + 0))));
                            float _18882 = mad(asfloat(heap_ByteAddressBuffer(_18763).Load<uint>((min(((_18773 < _18772) ? 16u : _18773), 2147483584u) >> 2u) * 4 + 0)), _18864, mad(_18847, asfloat(heap_ByteAddressBuffer(_18763).Load<uint>((min(((_18781 < _18772) ? 20u : _18781), 2147483584u) >> 2u) * 4 + 0)), asfloat(heap_ByteAddressBuffer(_18763).Load<uint>((min(((_18789 < _18772) ? 24u : _18789), 2147483584u) >> 2u) * 4 + 0))));
                            float _18883 = mad(asfloat(heap_ByteAddressBuffer(_18763).Load<uint>((min(((_18821 < _18772) ? 40u : _18821), 2147483584u) >> 2u) * 4 + 0)), _18864, mad(_18847, asfloat(heap_ByteAddressBuffer(_18763).Load<uint>((min(((_18829 < _18772) ? 44u : _18829), 2147483584u) >> 2u) * 4 + 0)), asfloat(heap_ByteAddressBuffer(_18763).Load<uint>((min(((_18837 < _18772) ? 48u : _18837), 2147483584u) >> 2u) * 4 + 0))));
                            precise float _18885 = _18880 * _18869;
                            float _18889 = ((_18880 == 0.0f) || (_18869 == 0.0f)) ? 0.0f : _18885;
                            float _18890 = abs(_18859.z);
                            precise float _18891 = _18875 * _18890;
                            bool _18892 = _18875 == 0.0f;
                            bool _18893 = _18890 == 0.0f;
                            float _18896 = abs(_18859.y);
                            precise float _18897 = _18875 * _18896;
                            bool _18898 = _18896 == 0.0f;
                            float _18901 = abs(_18859.w);
                            precise float _18902 = _18875 * _18901;
                            bool _18903 = _18901 == 0.0f;
                            precise float _18906 = _18876 * _18890;
                            bool _18907 = _18876 == 0.0f;
                            float _18910 = abs(_18859.x);
                            precise float _18911 = _18875 * _18910;
                            bool _18912 = _18910 == 0.0f;
                            precise float _18915 = (-0.0f) - ((_18892 || _18893) ? 0.0f : _18891);
                            precise float _18917 = (-0.0f) - ((_18892 || _18898) ? 0.0f : _18897);
                            precise float _18919 = _18876 * _18896;
                            precise float _18922 = _18876 * _18901;
                            precise float _18925 = (-0.0f) - ((_18892 || _18903) ? 0.0f : _18902);
                            precise float _18927 = (-0.0f) - ((_18892 || _18912) ? 0.0f : _18911);
                            precise float _18929 = _18878 * _18890;
                            bool _18930 = _18878 == 0.0f;
                            precise float _18933 = (-0.0f) - ((_18907 || _18893) ? 0.0f : _18906);
                            precise float _18935 = _18878 * _18896;
                            precise float _18938 = _18756 + mad(_18881, _18673, _18915);
                            precise float _18939 = (-0.0f) - ((_18907 || _18898) ? 0.0f : _18919);
                            precise float _18941 = _18876 * _18910;
                            precise float _18944 = _18756 + mad(_18881, _18673, _18917);
                            uint _18945 = asuint(_18944);
                            precise float _18946 = _18878 * _18901;
                            precise float _18949 = (-0.0f) - ((_18907 || _18903) ? 0.0f : _18922);
                            precise float _18951 = _18756 + mad(_18881, _18673, _18925);
                            precise float _18952 = (-0.0f) - ((_18930 || _18893) ? 0.0f : _18929);
                            precise float _18954 = (-0.0f) - ((_18930 || _18898) ? 0.0f : _18935);
                            precise float _18956 = (-0.0f) - asfloat(heap_ByteAddressBuffer(_18470).Load<uint>((min(((_18508 < _18479) ? 276u : _18508), 2147483584u) >> 2u) * 4 + 0));
                            precise float _18957 = _18956 * _18938;
                            bool _18958 = _18956 == 0.0f;
                            bool _18959 = _18938 == 0.0f;
                            precise float _18962 = _18755 + mad(_18882, _18673, _18933);
                            precise float _18963 = _18938 * _18938;
                            precise float _18965 = _18878 * _18910;
                            precise float _18968 = (-0.0f) - ((_18907 || _18912) ? 0.0f : _18941);
                            precise float _18970 = _18755 + mad(_18882, _18673, _18939);
                            precise float _18971 = _18956 * _18944;
                            bool _18972 = _18944 == 0.0f;
                            precise float _18975 = _18944 * _18944;
                            precise float _18977 = _18756 + mad(_18881, _18673, _18927);
                            precise float _18978 = (-0.0f) - ((_18930 || _18903) ? 0.0f : _18946);
                            precise float _18980 = _18956 * _18951;
                            bool _18981 = _18951 == 0.0f;
                            precise float _18984 = _18755 + mad(_18882, _18673, _18949);
                            precise float _18985 = _18951 * _18951;
                            precise float _18987 = (-0.0f) - ((_18930 || _18912) ? 0.0f : _18965);
                            precise float _18989 = _18755 + mad(_18882, _18673, _18968);
                            precise float _18990 = _18956 * _18977;
                            bool _18991 = _18977 == 0.0f;
                            precise float _18994 = _18977 * _18977;
                            precise float _18996 = _18757 + mad(_18883, _18673, _18952);
                            precise float _18997 = (-0.0f) - asfloat(heap_ByteAddressBuffer(_18470).Load<uint>((min(((_18500 < _18479) ? 272u : _18500), 2147483584u) >> 2u) * 4 + 0));
                            precise float _19000 = _18757 + mad(_18883, _18673, _18954);
                            precise float _19003 = _18757 + mad(_18883, _18673, _18978);
                            precise float _19006 = (-0.0f) - asfloat(heap_ByteAddressBuffer(_18470).Load<uint>((min(((_18516 < _18479) ? 280u : _18516), 2147483584u) >> 2u) * 4 + 0));
                            float _19007 = mad(_19006, _18996, mad(_18997, _18962, (_18958 || _18959) ? 0.0f : _18957));
                            uint _19008 = asuint(_19007);
                            precise float _19010 = _18757 + mad(_18883, _18673, _18987);
                            float _19013 = mad(_19006, _19000, mad(_18997, _18970, (_18958 || _18972) ? 0.0f : _18971));
                            float _19015 = mad(_19006, _19003, mad(_18997, _18984, (_18958 || _18981) ? 0.0f : _18980));
                            float _19017 = mad(_19006, _19010, mad(_18997, _18989, (_18958 || _18991) ? 0.0f : _18990));
                            precise float _19019 = (-0.0f) - _19007;
                            precise float _19021 = (-0.0f) - _19013;
                            precise float _19023 = (-0.0f) - _19015;
                            precise float _19025 = (-0.0f) - _19017;
                            float _19038 = asfloat((_18551 && (_18555 && ((0u != _18606) && (sqrt(mad(_19019, _19007, mad(_18996, _18996, mad(_18962, _18962, _18959 ? 0.0f : _18963)))) < _18889)))) ? 1065353216u : 0u);
                            precise float _19039 = _18575 * _19038;
                            float _19043 = ((_18575 == 0.0f) || (_19038 == 0.0f)) ? 0.0f : _19039;
                            float _19053 = asfloat((_18551 && (_18555 && ((0u != _18613) && (sqrt(mad(_19021, _19013, mad(_19000, _19000, mad(_18970, _18970, _18972 ? 0.0f : _18975)))) < _18889)))) ? 1065353216u : 0u);
                            precise float _19054 = _18561 * _19053;
                            float _19058 = ((_18561 == 0.0f) || (_19053 == 0.0f)) ? 0.0f : _19054;
                            float _19063 = asfloat((_18551 && (_18555 && ((0u != _18618) && (sqrt(mad(_19023, _19015, mad(_19003, _19003, mad(_18984, _18984, _18981 ? 0.0f : _18985)))) < _18889)))) ? 1065353216u : 0u);
                            precise float _19065 = _18592 * _19063;
                            float _19069 = ((_18592 == 0.0f) || (_19063 == 0.0f)) ? 0.0f : _19065;
                            float _19070 = asfloat((_18551 && (_18555 && ((0u != _18611) && (sqrt(mad(_19025, _19017, mad(_19010, _19010, mad(_18989, _18989, _18991 ? 0.0f : _18994)))) < _18889)))) ? 1065353216u : 0u);
                            precise float _19072 = _18596 * _19070;
                            float _19076 = ((_18596 == 0.0f) || (_19070 == 0.0f)) ? 0.0f : _19072;
                            precise float _19078 = mad(_18592, _19063, _19043) + mad(_18596, _19070, _19058);
                            uint _48318;
                            uint _48319;
                            uint _48320;
                            uint _48321;
                            uint _48322;
                            uint _48323;
                            if (9.9999997473787516355514526367188e-05f < _19078)
                            {
                                precise float _19080 = 1.0f / _19078;
                                precise float _19081 = _19080 * _19043;
                                bool _19082 = _19080 == 0.0f;
                                float _19085 = (_19082 || (_19043 == 0.0f)) ? 0.0f : _19081;
                                precise float _19086 = _19080 * _19069;
                                float _19089 = (_19082 || (_19069 == 0.0f)) ? 0.0f : _19086;
                                precise float _19090 = _19080 * _19058;
                                float _19093 = (_19082 || (_19058 == 0.0f)) ? 0.0f : _19090;
                                precise float _19094 = _19080 * _19076;
                                float _19097 = (_19082 || (_19076 == 0.0f)) ? 0.0f : _19094;
                                precise float _19099 = _18626 * _19085;
                                bool _19101 = _19085 == 0.0f;
                                precise float _19104 = _18630 * _19085;
                                _48318 = asuint(mad(float(_18611 & 255u), _19097, mad(float(_18613 & 255u), _19093, mad(_18633, _19089, ((_18626 == 0.0f) || _19101) ? 0.0f : _19099))));
                                _48319 = asuint(_19097);
                                _48320 = 0u;
                                _48321 = asuint(mad((_18621 == 0.0f) ? 0.0f : _18635, _19097, mad((_18624 == 0.0f) ? 0.0f : _18646, _19093, mad(_18644, _19089, ((_18630 == 0.0f) || _19101) ? 0.0f : _19104))));
                                _48322 = _18945;
                                _48323 = _19008;
                            }
                            else
                            {
                                _48318 = 1065353216u;
                                _48319 = asuint(_19076);
                                _48320 = 4294967295u;
                                _48321 = _15314;
                                _48322 = _18945;
                                _48323 = _19008;
                            }
                            _19116 = _48318;
                            _19117 = _48319;
                            _19118 = _48320;
                            _19119 = _48321;
                            _19120 = _48322;
                            _19121 = _48323;
                        }
                        bool _19122 = 4294967295u == _19118;
                        precise float _19125 = 1.0f / abs(_18371);
                        precise float _19128 = (-0.0f) - _1236;
                        _19142 = (0u != (_19122 ? ((_19122 && (abs(asfloat(_19122 ? asuint(mad(_19128, asfloat(_19122 ? asuint(_19125) : asuint(_18633)), 1.0f)) : _19117)) >= asfloat(_15603))) ? uint(_19122) : 0u) : 0u)) ? 4294967295u : 0u;
                        _19143 = _19116;
                        _19144 = asuint(_18644);
                        _19145 = asuint(_18626);
                        _19146 = asuint(_18630);
                        _19147 = _19119;
                        _19148 = _19120;
                        _19149 = _19121;
                    }
                    uint _19239;
                    uint _19240;
                    if (4294967295u == _19142)
                    {
                        precise float _19153 = 1.0f / abs(asfloat(_15577));
                        float _19154 = asfloat(_15580);
                        precise float _19155 = 0.25f * _19154;
                        bool _19156 = _19154 == 0.0f;
                        precise float _19158 = 1.0f / _1236;
                        float _19159 = asfloat(_15314);
                        precise float _19163 = 1.0f / abs(asfloat(_15565));
                        precise float _19165 = (-0.0f) - abs(_18371);
                        float _19167 = asfloat(_15583);
                        precise float _19171 = 1.0f / abs(asfloat(_15548));
                        bool _19174 = 0.02500000037252902984619140625f > abs(mad(_19165, _19153, 1.0f));
                        float _19175 = asfloat(_15544);
                        bool _19180 = 0.02500000037252902984619140625f > abs(mad(_19165, _19158, 1.0f));
                        bool _19183 = 0.02500000037252902984619140625f > abs(mad(_19165, _19163, 1.0f));
                        bool _19187 = 0.02500000037252902984619140625f > abs(mad(_19165, _19171, 1.0f));
                        uint _48316;
                        uint _48317;
                        if (_19174 ? false : (_19180 ? false : (_19183 ? false : (!_19187))))
                        {
                            _48316 = 0u;
                            _48317 = asuint(mad(0.25f, _19175, mad(0.25f, _19167, mad(0.25f, _19159, _19156 ? 0.0f : _19155))));
                        }
                        else
                        {
                            float _19194 = asfloat(_19180 ? 1065353216u : 0u);
                            float _19195 = asfloat(_19174 ? 1065353216u : 0u);
                            precise float _19196 = _19194 + _19195;
                            float _19197 = asfloat(_19187 ? 1065353216u : 0u);
                            float _19198 = asfloat(_19183 ? 1065353216u : 0u);
                            precise float _19199 = _19197 + _19198;
                            precise float _19200 = _19196 + _19199;
                            precise float _19201 = 1.0f / _19200;
                            precise float _19202 = _19201 * _19195;
                            bool _19203 = _19201 == 0.0f;
                            float _19206 = (_19203 || (_19195 == 0.0f)) ? 0.0f : _19202;
                            precise float _19207 = _19201 * _19194;
                            float _19210 = (_19203 || (_19194 == 0.0f)) ? 0.0f : _19207;
                            precise float _19211 = _19201 * _19198;
                            float _19214 = (_19203 || (_19198 == 0.0f)) ? 0.0f : _19211;
                            precise float _19215 = _19154 * _19206;
                            bool _19216 = _19206 == 0.0f;
                            float _19219 = asfloat(_15590);
                            precise float _19220 = _19219 * _19206;
                            precise float _19227 = _19201 * _19197;
                            float _19230 = (_19203 || (_19197 == 0.0f)) ? 0.0f : _19227;
                            _48316 = asuint(mad(asfloat(_15581), _19230, mad(asfloat(_15584), _19214, mad(asfloat(_15571), _19210, ((_19219 == 0.0f) || _19216) ? 0.0f : _19220))));
                            _48317 = asuint(mad(_19175, _19230, mad(_19167, _19214, mad(_19159, _19210, (_19156 || _19216) ? 0.0f : _19215))));
                        }
                        _19239 = _48316;
                        _19240 = _48317;
                    }
                    else
                    {
                        _19239 = _19143;
                        _19240 = _19147;
                    }
                    uint _19243 = (0.000244140625f <= asfloat(_19240)) ? _19240 : 0u;
                    float _19249 = asfloat(_19243);
                    uint _19264;
                    uint _19265;
                    uint _19266;
                    if (countbits(WaveActiveBallot(!(asfloat(WaveReadLaneAt(_19243, firstbitlow(WaveActiveBallot(true).x))) == _19249)).x) != 0u)
                    {
                        _19264 = 0u;
                        _19265 = 0u;
                        _19266 = 0u;
                    }
                    else
                    {
                        _19264 = _18308;
                        _19265 = uint((0u != _18309) && (0.0f == _19249));
                        _19266 = uint((0u != _18310) && (1.0f == _19249));
                    }
                    precise float _19269 = 0.5f + asfloat(_19239);
                    uint _19278 = uint(_19269);
                    uint _19284 = (((15u < _19278) ? 15u : _19278) << 8u) | uint(mad(255.0f, sqrt(_19249), 0.5f));
                    heap_RWTexture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((_16300 >> 2u) * 4 + 0))), NULL_SLOT))[uint2(_642, _641)] = asfloat(_19284).xxxx;
                    uint _19310 = asuint(heap_Texture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((_293 >> 2u) * 4 + 0))), NULL_SLOT)).Load(int3(uint2(_640, _639), 0u)).y);
                    precise float _19311 = _16434 - heap_Texture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((_279 >> 2u) * 4 + 0))), NULL_SLOT)).Load(int3(uint2(_640, _639), 0u)).x;
                    uint _19314 = 7u & _19310;
                    precise float _19315 = 1.0f / _19311;
                    uint _19316 = 1u & (_19310 >> 6u);
                    precise float _19320 = _16418 * _19315;
                    float _19323 = (_16445 || (_19315 == 0.0f)) ? 0.0f : _19320;
                    precise float _19326 = (-0.0f) - _19323;
                    float _19327 = ((1u == (3u & _19310)) || ((2u == _19314) || (1u == _19316))) ? _19326 : _19323;
                    uint _19355;
                    uint _19356;
                    uint _19357;
                    if (_15530)
                    {
                        precise float _19329 = 1.0f / abs(_19327);
                        precise float _19330 = (-0.0f) - _1236;
                        float _19331 = mad(_19330, _19329, 1.0f);
                        uint _19332 = asuint(_19331);
                        bool _19334 = 0.0199999995529651641845703125f > abs(_19331);
                        _19355 = _19334 ? ((_19334 && ((_19334 ? ((_19334 ? ((_19334 && (0.0f > _19327)) ? 4294967295u : 0u) : 4294967295u) + uint(_19334 && (0.0f < _19327))) : 4294967295u) != (_19334 ? ((_19334 ? (_632 ? 4294967295u : 0u) : _19332) + uint(_19334 && (0.0f < _619))) : _19332))) ? 4294967295u : 0u) : 4294967295u;
                        _19356 = 0u;
                        _19357 = _15314;
                    }
                    else
                    {
                        _19355 = _19314;
                        _19356 = _19316;
                        _19357 = _19146;
                    }
                    uint _20095;
                    uint _20096;
                    uint _20097;
                    uint _20098;
                    uint _20099;
                    uint _20100;
                    if (_15530)
                    {
                        _20095 = _19355;
                        _20096 = _19356;
                        _20097 = _19284;
                        _20098 = _19144;
                        _20099 = _19145;
                        _20100 = _19357;
                    }
                    else
                    {
                        uint _19375 = asuint(asfloat(table_lists.Load<uint>((_139 >> 2u) * 4 + 0)));
                        uint _19376 = min(_19375, NULL_SLOT);
                        uint _19385 = asuint(asfloat(view_shifts.Load<uint>((min((min(_19375, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                        uint _19386 = 68u + _19385;
                        float _19393 = asfloat(heap_ByteAddressBuffer(_19376).Load<uint>((min(((_19386 < _19385) ? 68u : _19386), 2147483584u) >> 2u) * 4 + 0));
                        uint _19394 = 72u + _19385;
                        float _19401 = asfloat(heap_ByteAddressBuffer(_19376).Load<uint>((min(((_19394 < _19385) ? 72u : _19394), 2147483584u) >> 2u) * 4 + 0));
                        uint _19402 = 76u + _19385;
                        float _19409 = asfloat(heap_ByteAddressBuffer(_19376).Load<uint>((min(((_19402 < _19385) ? 76u : _19402), 2147483584u) >> 2u) * 4 + 0));
                        uint _19410 = 80u + _19385;
                        float _19417 = asfloat(heap_ByteAddressBuffer(_19376).Load<uint>((min(((_19410 < _19385) ? 80u : _19410), 2147483584u) >> 2u) * 4 + 0));
                        uint _19425 = asuint(asfloat(table_lists.Load<uint>((min(((_105 >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                        uint _19426 = min(_19425, NULL_SLOT);
                        uint _19435 = asuint(asfloat(view_shifts.Load<uint>((min((min(_19425, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                        precise float _19449 = 0.5f + float(_639);
                        precise float _19450 = 0.5f + float(_640);
                        float4 _19451 = heap_Texture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((min((((_105 + 256u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0))), NULL_SLOT)).Load(int3(uint2(_640, _639), 0u));
                        precise float _19455 = 1.0f / _19401;
                        uint _19456 = 272u + _19435;
                        uint _19464 = 276u + _19435;
                        uint _19472 = 280u + _19435;
                        precise float _19480 = _19451.x + _19450;
                        precise float _19481 = _19451.y + _19449;
                        precise float _19482 = 1.0f / _19393;
                        precise float _19483 = _19409 * _19480;
                        bool _19484 = _19409 == 0.0f;
                        float _19487 = (_19484 || (_19480 == 0.0f)) ? 0.0f : _19483;
                        precise float _19488 = _19417 * _19481;
                        bool _19489 = _19417 == 0.0f;
                        float _19492 = (_19489 || (_19481 == 0.0f)) ? 0.0f : _19488;
                        float _19493 = mad(_19393, _19487, -0.5f);
                        float _19494 = mad(_19401, _19492, -0.5f);
                        float _19495 = mad(_19487, 2.0f, -1.0f);
                        float _19500 = frac(_19493);
                        float _19502 = (_19500 >= 1.0f) ? 0.999999940395355224609375f : _19500;
                        float _19503 = frac(_19494);
                        float _19505 = (_19503 >= 1.0f) ? 0.999999940395355224609375f : _19503;
                        bool _19507 = abs(mad(_19492, 2.0f, -1.0f)) < 1.0f;
                        precise float _19508 = 1.0f + floor(_19493);
                        precise float _19509 = 1.0f + floor(_19494);
                        bool _19511 = abs(_19495) < 1.0f;
                        precise float _19512 = 1.0f - _19505;
                        precise float _19513 = _19505 * _19502;
                        bool _19514 = _19505 == 0.0f;
                        bool _19515 = _19502 == 0.0f;
                        float _19517 = (_19514 || _19515) ? 0.0f : _19513;
                        precise float _19518 = _19508 * _19482;
                        bool _19519 = _19508 == 0.0f;
                        precise float _19523 = _19509 * _19455;
                        bool _19524 = _19509 == 0.0f;
                        bool _19525 = _19455 == 0.0f;
                        precise float _19528 = _19512 * _19502;
                        bool _19529 = _19512 == 0.0f;
                        float _19531 = (_19529 || _19515) ? 0.0f : _19528;
                        float4 _19535 = heap_Texture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((min((((_105 + 160u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0))), NULL_SLOT)).GatherRed(_61, float2((_19519 || (_19482 == 0.0f)) ? 0.0f : _19518, (_19524 || _19525) ? 0.0f : _19523));
                        uint _19537 = asuint(_19535.x);
                        uint _19539 = asuint(_19535.y);
                        uint _19541 = asuint(_19535.z);
                        uint _19543 = asuint(_19535.w);
                        precise float _19544 = 1.0f - _19502;
                        precise float _19545 = _19512 * _19544;
                        bool _19546 = _19544 == 0.0f;
                        float _19548 = (_19529 || _19546) ? 0.0f : _19545;
                        precise float _19550 = _19544 * _19505;
                        float _19552 = (_19546 || _19514) ? 0.0f : _19550;
                        float _19555 = float(_19543 & 255u);
                        float _19557 = float(_19541 & 255u);
                        float _19559 = float(_19537 & 255u);
                        float _19561 = float(_19539 & 255u);
                        uint _19563 = (_19541 >> 8u) & 15u;
                        precise float _19564 = 0.0039215688593685626983642578125f * _19555;
                        float _19566 = (_19555 == 0.0f) ? 0.0f : _19564;
                        uint _19568 = (_19537 >> 8u) & 15u;
                        uint _19570 = (_19539 >> 8u) & 15u;
                        precise float _19571 = 0.0039215688593685626983642578125f * _19557;
                        float _19573 = (_19557 == 0.0f) ? 0.0f : _19571;
                        uint _19575 = (_19543 >> 8u) & 15u;
                        precise float _19576 = 0.0039215688593685626983642578125f * _19559;
                        float _19578 = (_19559 == 0.0f) ? 0.0f : _19576;
                        precise float _19579 = 0.0039215688593685626983642578125f * _19561;
                        float _19581 = (_19561 == 0.0f) ? 0.0f : _19579;
                        float _19583 = float(_19563 & 255u);
                        precise float _19585 = _19573 * _19573;
                        float _19587 = (_19573 == 0.0f) ? 0.0f : _19585;
                        precise float _19591 = _19578 * _19578;
                        precise float _19598 = _19566 * _19566;
                        precise float _19601 = _19581 * _19581;
                        uint _20070;
                        uint _20071;
                        uint _20072;
                        uint _20073;
                        uint _20074;
                        if (_19507 ? (!_19511) : true)
                        {
                            _20070 = 1065353216u;
                            _20071 = asuint(_19548);
                            _20072 = asuint(_19552);
                            _20073 = 4294967295u;
                            _20074 = _15314;
                        }
                        else
                        {
                            precise float _19618 = _19409 * _19508;
                            precise float _19621 = _19417 * _19509;
                            precise float _19624 = _16410 + _16410;
                            precise float _19626 = _19449 + _19449;
                            precise float _19627 = 1.0f - mad(_19417, _19481, _19492);
                            float _19628 = abs(_19327);
                            precise float _19629 = _19628 * _19624;
                            float _19633 = ((_19628 == 0.0f) || (_19624 == 0.0f)) ? 0.0f : _19629;
                            uint _19642 = asuint(asfloat(table_lists.Load<uint>((_169 >> 2u) * 4 + 0)));
                            bool _19644 = (_19642 >> 31u) != 0u;
                            uint _19647 = _19644 ? (_19642 << 4u) : 0u;
                            uint _19648 = min((_19644 ? HEAP_VIEW_SLOT : _19642), NULL_SLOT);
                            uint _19651 = min(_19647, 2147483584u) >> 2u;
                            float3 _19661 = asfloat(uint3(heap_ByteAddressBuffer(_19648).Load<uint>(_19651 * 4 + 0), heap_ByteAddressBuffer(_19648).Load<uint>((_19651 + 1u) * 4 + 0), heap_ByteAddressBuffer(_19648).Load<uint>((_19651 + 2u) * 4 + 0)));
                            uint _19667 = min((_19647 + 16u), 2147483584u) >> 2u;
                            float3 _19677 = asfloat(uint3(heap_ByteAddressBuffer(_19648).Load<uint>(_19667 * 4 + 0), heap_ByteAddressBuffer(_19648).Load<uint>((_19667 + 1u) * 4 + 0), heap_ByteAddressBuffer(_19648).Load<uint>((_19667 + 2u) * 4 + 0)));
                            uint _19683 = min((_19647 + 32u), 2147483584u) >> 2u;
                            float3 _19693 = asfloat(uint3(heap_ByteAddressBuffer(_19648).Load<uint>(_19683 * 4 + 0), heap_ByteAddressBuffer(_19648).Load<uint>((_19683 + 1u) * 4 + 0), heap_ByteAddressBuffer(_19648).Load<uint>((_19683 + 2u) * 4 + 0)));
                            uint _19699 = min((_19647 + 48u), 2147483584u) >> 2u;
                            float3 _19709 = asfloat(uint3(heap_ByteAddressBuffer(_19648).Load<uint>(_19699 * 4 + 0), heap_ByteAddressBuffer(_19648).Load<uint>((_19699 + 1u) * 4 + 0), heap_ByteAddressBuffer(_19648).Load<uint>((_19699 + 2u) * 4 + 0)));
                            float _19710 = _19709.x;
                            float _19711 = _19709.y;
                            float _19712 = _19709.z;
                            uint _19717 = asuint(asfloat(table_lists.Load<uint>((_139 >> 2u) * 4 + 0)));
                            uint _19718 = min(_19717, NULL_SLOT);
                            uint _19727 = asuint(asfloat(view_shifts.Load<uint>((min((min(_19717, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                            uint _19728 = 16u + _19727;
                            uint _19736 = 20u + _19727;
                            uint _19744 = 24u + _19727;
                            uint _19752 = 28u + _19727;
                            uint _19760 = 32u + _19727;
                            uint _19768 = 36u + _19727;
                            uint _19776 = 40u + _19727;
                            uint _19784 = 44u + _19727;
                            uint _19792 = 48u + _19727;
                            precise float _19800 = _19450 + _19450;
                            precise float _19801 = (-0.0f) - _19626;
                            float _19802 = mad(_19801, _19417, 1.0f);
                            float4 _19814 = heap_Texture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((min((((_105 + 224u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0))), NULL_SLOT)).GatherRed(_61, float2((_19484 || _19519) ? 0.0f : _19618, (_19489 || _19524) ? 0.0f : _19621));
                            float _19819 = mad(_19800, _19409, -1.0f);
                            precise float _19821 = _19633 * _19455;
                            float _19824 = ((_19633 == 0.0f) || _19525) ? 0.0f : _19821;
                            float _19830 = mad(_19677.x, _19495, mad(_19677.y, _19627, _19677.z));
                            float _19831 = mad(_19661.x, _19495, mad(_19661.y, _19627, _19661.z));
                            float _19833 = mad(_19693.x, _19495, mad(_19693.y, _19627, _19693.z));
                            precise float _19835 = ((((1065353216u | _15605) & 2147483647u) == 0u) ? asfloat(1065353216u & _15605) : max(1.0f, asfloat(_15605))) * asfloat((_19507 && (_19511 && (0.0f > _19327))) ? 1077936128u : 1099956224u);
                            float _19836 = mad(asfloat(heap_ByteAddressBuffer(_19718).Load<uint>((min(((_19752 < _19727) ? 28u : _19752), 2147483584u) >> 2u) * 4 + 0)), _19819, mad(_19802, asfloat(heap_ByteAddressBuffer(_19718).Load<uint>((min(((_19760 < _19727) ? 32u : _19760), 2147483584u) >> 2u) * 4 + 0)), asfloat(heap_ByteAddressBuffer(_19718).Load<uint>((min(((_19768 < _19727) ? 36u : _19768), 2147483584u) >> 2u) * 4 + 0))));
                            float _19837 = mad(asfloat(heap_ByteAddressBuffer(_19718).Load<uint>((min(((_19728 < _19727) ? 16u : _19728), 2147483584u) >> 2u) * 4 + 0)), _19819, mad(_19802, asfloat(heap_ByteAddressBuffer(_19718).Load<uint>((min(((_19736 < _19727) ? 20u : _19736), 2147483584u) >> 2u) * 4 + 0)), asfloat(heap_ByteAddressBuffer(_19718).Load<uint>((min(((_19744 < _19727) ? 24u : _19744), 2147483584u) >> 2u) * 4 + 0))));
                            float _19838 = mad(asfloat(heap_ByteAddressBuffer(_19718).Load<uint>((min(((_19776 < _19727) ? 40u : _19776), 2147483584u) >> 2u) * 4 + 0)), _19819, mad(_19802, asfloat(heap_ByteAddressBuffer(_19718).Load<uint>((min(((_19784 < _19727) ? 44u : _19784), 2147483584u) >> 2u) * 4 + 0)), asfloat(heap_ByteAddressBuffer(_19718).Load<uint>((min(((_19792 < _19727) ? 48u : _19792), 2147483584u) >> 2u) * 4 + 0))));
                            precise float _19840 = _19835 * _19824;
                            float _19844 = ((_19835 == 0.0f) || (_19824 == 0.0f)) ? 0.0f : _19840;
                            float _19845 = abs(_19814.z);
                            precise float _19846 = _19830 * _19845;
                            bool _19847 = _19830 == 0.0f;
                            bool _19848 = _19845 == 0.0f;
                            float _19851 = abs(_19814.y);
                            precise float _19852 = _19830 * _19851;
                            bool _19853 = _19851 == 0.0f;
                            float _19856 = abs(_19814.w);
                            precise float _19857 = _19830 * _19856;
                            bool _19858 = _19856 == 0.0f;
                            precise float _19861 = _19831 * _19845;
                            bool _19862 = _19831 == 0.0f;
                            float _19865 = abs(_19814.x);
                            precise float _19866 = _19830 * _19865;
                            bool _19867 = _19865 == 0.0f;
                            precise float _19870 = (-0.0f) - ((_19847 || _19848) ? 0.0f : _19846);
                            precise float _19872 = (-0.0f) - ((_19847 || _19853) ? 0.0f : _19852);
                            precise float _19874 = _19831 * _19851;
                            precise float _19877 = _19831 * _19856;
                            precise float _19880 = (-0.0f) - ((_19847 || _19858) ? 0.0f : _19857);
                            precise float _19882 = (-0.0f) - ((_19847 || _19867) ? 0.0f : _19866);
                            precise float _19884 = _19833 * _19845;
                            bool _19885 = _19833 == 0.0f;
                            precise float _19888 = (-0.0f) - ((_19862 || _19848) ? 0.0f : _19861);
                            precise float _19890 = _19833 * _19851;
                            precise float _19893 = _19711 + mad(_19836, _19628, _19870);
                            precise float _19894 = (-0.0f) - ((_19862 || _19853) ? 0.0f : _19874);
                            precise float _19896 = _19831 * _19865;
                            precise float _19899 = _19711 + mad(_19836, _19628, _19872);
                            precise float _19900 = _19833 * _19856;
                            precise float _19903 = (-0.0f) - ((_19862 || _19858) ? 0.0f : _19877);
                            precise float _19905 = _19711 + mad(_19836, _19628, _19880);
                            precise float _19906 = (-0.0f) - ((_19885 || _19848) ? 0.0f : _19884);
                            precise float _19908 = (-0.0f) - ((_19885 || _19853) ? 0.0f : _19890);
                            precise float _19910 = (-0.0f) - asfloat(heap_ByteAddressBuffer(_19426).Load<uint>((min(((_19464 < _19435) ? 276u : _19464), 2147483584u) >> 2u) * 4 + 0));
                            precise float _19911 = _19910 * _19893;
                            bool _19912 = _19910 == 0.0f;
                            bool _19913 = _19893 == 0.0f;
                            precise float _19916 = _19710 + mad(_19837, _19628, _19888);
                            precise float _19917 = _19893 * _19893;
                            precise float _19919 = _19833 * _19865;
                            precise float _19922 = (-0.0f) - ((_19862 || _19867) ? 0.0f : _19896);
                            precise float _19924 = _19710 + mad(_19837, _19628, _19894);
                            precise float _19925 = _19910 * _19899;
                            bool _19926 = _19899 == 0.0f;
                            precise float _19929 = _19899 * _19899;
                            precise float _19931 = _19711 + mad(_19836, _19628, _19882);
                            precise float _19932 = (-0.0f) - ((_19885 || _19858) ? 0.0f : _19900);
                            precise float _19934 = _19910 * _19905;
                            bool _19935 = _19905 == 0.0f;
                            precise float _19938 = _19710 + mad(_19837, _19628, _19903);
                            precise float _19939 = _19905 * _19905;
                            precise float _19941 = (-0.0f) - ((_19885 || _19867) ? 0.0f : _19919);
                            precise float _19943 = _19710 + mad(_19837, _19628, _19922);
                            precise float _19944 = _19910 * _19931;
                            bool _19945 = _19931 == 0.0f;
                            precise float _19948 = _19931 * _19931;
                            precise float _19950 = _19712 + mad(_19838, _19628, _19906);
                            precise float _19951 = (-0.0f) - asfloat(heap_ByteAddressBuffer(_19426).Load<uint>((min(((_19456 < _19435) ? 272u : _19456), 2147483584u) >> 2u) * 4 + 0));
                            precise float _19954 = _19712 + mad(_19838, _19628, _19908);
                            precise float _19957 = _19712 + mad(_19838, _19628, _19932);
                            precise float _19960 = (-0.0f) - asfloat(heap_ByteAddressBuffer(_19426).Load<uint>((min(((_19472 < _19435) ? 280u : _19472), 2147483584u) >> 2u) * 4 + 0));
                            float _19961 = mad(_19960, _19950, mad(_19951, _19916, (_19912 || _19913) ? 0.0f : _19911));
                            precise float _19963 = _19712 + mad(_19838, _19628, _19941);
                            float _19966 = mad(_19960, _19954, mad(_19951, _19924, (_19912 || _19926) ? 0.0f : _19925));
                            float _19968 = mad(_19960, _19957, mad(_19951, _19938, (_19912 || _19935) ? 0.0f : _19934));
                            float _19970 = mad(_19960, _19963, mad(_19951, _19943, (_19912 || _19945) ? 0.0f : _19944));
                            precise float _19972 = (-0.0f) - _19961;
                            precise float _19974 = (-0.0f) - _19966;
                            precise float _19976 = (-0.0f) - _19968;
                            precise float _19978 = (-0.0f) - _19970;
                            float _19991 = asfloat((_19507 && (_19511 && ((0u != _19563) && (sqrt(mad(_19972, _19961, mad(_19950, _19950, mad(_19916, _19916, _19913 ? 0.0f : _19917)))) < _19844)))) ? 1065353216u : 0u);
                            precise float _19992 = _19531 * _19991;
                            float _19996 = ((_19531 == 0.0f) || (_19991 == 0.0f)) ? 0.0f : _19992;
                            float _20006 = asfloat((_19507 && (_19511 && ((0u != _19570) && (sqrt(mad(_19974, _19966, mad(_19954, _19954, mad(_19924, _19924, _19926 ? 0.0f : _19929)))) < _19844)))) ? 1065353216u : 0u);
                            precise float _20007 = _19517 * _20006;
                            float _20011 = ((_19517 == 0.0f) || (_20006 == 0.0f)) ? 0.0f : _20007;
                            float _20016 = asfloat((_19507 && (_19511 && ((0u != _19575) && (sqrt(mad(_19976, _19968, mad(_19957, _19957, mad(_19938, _19938, _19935 ? 0.0f : _19939)))) < _19844)))) ? 1065353216u : 0u);
                            precise float _20018 = _19548 * _20016;
                            float _20022 = ((_19548 == 0.0f) || (_20016 == 0.0f)) ? 0.0f : _20018;
                            float _20023 = asfloat((_19507 && (_19511 && ((0u != _19568) && (sqrt(mad(_19978, _19970, mad(_19963, _19963, mad(_19943, _19943, _19945 ? 0.0f : _19948)))) < _19844)))) ? 1065353216u : 0u);
                            precise float _20025 = _19552 * _20023;
                            float _20029 = ((_19552 == 0.0f) || (_20023 == 0.0f)) ? 0.0f : _20025;
                            uint _20030 = asuint(_20029);
                            precise float _20031 = mad(_19548, _20016, _19996) + mad(_19552, _20023, _20011);
                            uint _48311;
                            uint _48312;
                            uint _48313;
                            uint _48314;
                            uint _48315;
                            if (9.9999997473787516355514526367188e-05f < _20031)
                            {
                                precise float _20034 = 1.0f / _20031;
                                precise float _20036 = _20034 * _19996;
                                bool _20037 = _20034 == 0.0f;
                                float _20040 = (_20037 || (_19996 == 0.0f)) ? 0.0f : _20036;
                                precise float _20041 = _20034 * _20022;
                                float _20044 = (_20037 || (_20022 == 0.0f)) ? 0.0f : _20041;
                                precise float _20045 = _20034 * _20011;
                                float _20048 = (_20037 || (_20011 == 0.0f)) ? 0.0f : _20045;
                                precise float _20049 = _19583 * _20040;
                                bool _20051 = _20040 == 0.0f;
                                precise float _20054 = _19587 * _20040;
                                precise float _20060 = _20034 * _20029;
                                float _20063 = (_20037 || (_20029 == 0.0f)) ? 0.0f : _20060;
                                _48311 = asuint(mad(float(_19568 & 255u), _20063, mad(float(_19570 & 255u), _20048, mad(float(_19575 & 255u), _20044, ((_19583 == 0.0f) || _20051) ? 0.0f : _20049))));
                                _48312 = _20030;
                                _48313 = asuint(_20034);
                                _48314 = 0u;
                                _48315 = asuint(mad((_19578 == 0.0f) ? 0.0f : _19591, _20063, mad((_19581 == 0.0f) ? 0.0f : _19601, _20048, mad((_19566 == 0.0f) ? 0.0f : _19598, _20044, ((_19587 == 0.0f) || _20051) ? 0.0f : _20054))));
                            }
                            else
                            {
                                _48311 = 1065353216u;
                                _48312 = _20030;
                                _48313 = asuint(_20031);
                                _48314 = 4294967295u;
                                _48315 = _15314;
                            }
                            _20070 = _48311;
                            _20071 = _48312;
                            _20072 = _48313;
                            _20073 = _48314;
                            _20074 = _48315;
                        }
                        bool _20075 = 4294967295u == _20073;
                        precise float _20078 = 1.0f / abs(_19327);
                        precise float _20081 = (-0.0f) - _1236;
                        _20095 = (0u != (_20075 ? ((_20075 && (abs(asfloat(_20075 ? asuint(mad(_20081, asfloat(_20075 ? asuint(_20078) : _20071), 1.0f)) : _20071)) >= asfloat(_15603))) ? uint(_20075) : 0u) : 0u)) ? 4294967295u : 0u;
                        _20096 = _20070;
                        _20097 = _20072;
                        _20098 = asuint(_19583);
                        _20099 = asuint(_19587);
                        _20100 = _20074;
                    }
                    uint _20190;
                    uint _20191;
                    if (4294967295u == _20095)
                    {
                        precise float _20104 = 1.0f / abs(asfloat(_15577));
                        float _20105 = asfloat(_15580);
                        precise float _20106 = 0.25f * _20105;
                        bool _20107 = _20105 == 0.0f;
                        precise float _20109 = 1.0f / _1236;
                        float _20110 = asfloat(_15314);
                        precise float _20114 = 1.0f / abs(asfloat(_15565));
                        precise float _20116 = (-0.0f) - abs(_19327);
                        float _20118 = asfloat(_15583);
                        precise float _20122 = 1.0f / abs(asfloat(_15548));
                        bool _20125 = 0.02500000037252902984619140625f > abs(mad(_20116, _20104, 1.0f));
                        float _20126 = asfloat(_15544);
                        bool _20131 = 0.02500000037252902984619140625f > abs(mad(_20116, _20109, 1.0f));
                        bool _20134 = 0.02500000037252902984619140625f > abs(mad(_20116, _20114, 1.0f));
                        bool _20138 = 0.02500000037252902984619140625f > abs(mad(_20116, _20122, 1.0f));
                        uint _48309;
                        uint _48310;
                        if (_20125 ? false : (_20131 ? false : (_20134 ? false : (!_20138))))
                        {
                            _48309 = 0u;
                            _48310 = asuint(mad(0.25f, _20126, mad(0.25f, _20118, mad(0.25f, _20110, _20107 ? 0.0f : _20106))));
                        }
                        else
                        {
                            float _20145 = asfloat(_20131 ? 1065353216u : 0u);
                            float _20146 = asfloat(_20125 ? 1065353216u : 0u);
                            precise float _20147 = _20145 + _20146;
                            float _20148 = asfloat(_20138 ? 1065353216u : 0u);
                            float _20149 = asfloat(_20134 ? 1065353216u : 0u);
                            precise float _20150 = _20148 + _20149;
                            precise float _20151 = _20147 + _20150;
                            precise float _20152 = 1.0f / _20151;
                            precise float _20153 = _20152 * _20146;
                            bool _20154 = _20152 == 0.0f;
                            float _20157 = (_20154 || (_20146 == 0.0f)) ? 0.0f : _20153;
                            precise float _20158 = _20152 * _20145;
                            float _20161 = (_20154 || (_20145 == 0.0f)) ? 0.0f : _20158;
                            precise float _20162 = _20152 * _20149;
                            float _20165 = (_20154 || (_20149 == 0.0f)) ? 0.0f : _20162;
                            precise float _20166 = _20152 * _20148;
                            float _20169 = (_20154 || (_20148 == 0.0f)) ? 0.0f : _20166;
                            precise float _20170 = _20105 * _20157;
                            bool _20171 = _20157 == 0.0f;
                            float _20174 = asfloat(_15590);
                            precise float _20175 = _20174 * _20157;
                            _48309 = asuint(mad(asfloat(_15581), _20169, mad(asfloat(_15584), _20165, mad(asfloat(_15571), _20161, ((_20174 == 0.0f) || _20171) ? 0.0f : _20175))));
                            _48310 = asuint(mad(_20126, _20169, mad(_20118, _20165, mad(_20110, _20161, (_20107 || _20171) ? 0.0f : _20170))));
                        }
                        _20190 = _48309;
                        _20191 = _48310;
                    }
                    else
                    {
                        _20190 = _20096;
                        _20191 = _20100;
                    }
                    uint _20194 = (0.000244140625f <= asfloat(_20191)) ? _20191 : 0u;
                    float _20200 = asfloat(_20194);
                    uint _20215;
                    uint _20216;
                    uint _20217;
                    if (countbits(WaveActiveBallot(!(asfloat(WaveReadLaneAt(_20194, firstbitlow(WaveActiveBallot(true).x))) == _20200)).x) != 0u)
                    {
                        _20215 = 0u;
                        _20216 = 0u;
                        _20217 = 0u;
                    }
                    else
                    {
                        _20215 = _19264;
                        _20216 = uint((0u != _19265) && (0.0f == _20200));
                        _20217 = uint((0u != _19266) && (1.0f == _20200));
                    }
                    precise float _20220 = 0.5f + asfloat(_20190);
                    uint _20229 = uint(_20220);
                    heap_RWTexture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((_16300 >> 2u) * 4 + 0))), NULL_SLOT))[uint2(_640, _639)] = asfloat((((15u < _20229) ? 15u : _20229) << 8u) | uint(mad(255.0f, sqrt(_20200), 0.5f))).xxxx;
                    uint _20261 = asuint(heap_Texture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((_293 >> 2u) * 4 + 0))), NULL_SLOT)).Load(int3(uint2(_638, _635), 0u)).y);
                    precise float _20262 = _16434 - heap_Texture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((_279 >> 2u) * 4 + 0))), NULL_SLOT)).Load(int3(uint2(_638, _635), 0u)).x;
                    uint _20265 = 7u & _20261;
                    precise float _20266 = 1.0f / _20262;
                    uint _20267 = 1u & (_20261 >> 6u);
                    precise float _20271 = _16418 * _20266;
                    float _20274 = (_16445 || (_20266 == 0.0f)) ? 0.0f : _20271;
                    precise float _20277 = (-0.0f) - _20274;
                    float _20278 = ((1u == (3u & _20261)) || ((2u == _20265) || (1u == _20267))) ? _20277 : _20274;
                    uint _20306;
                    uint _20307;
                    uint _20308;
                    if (_15530)
                    {
                        precise float _20280 = 1.0f / abs(_20278);
                        precise float _20281 = (-0.0f) - _1236;
                        float _20282 = mad(_20281, _20280, 1.0f);
                        uint _20283 = asuint(_20282);
                        bool _20285 = 0.0199999995529651641845703125f > abs(_20282);
                        _20306 = _20285 ? ((_20285 && ((_20285 ? ((_20285 ? ((_20285 && (0.0f > _20278)) ? 4294967295u : 0u) : 4294967295u) + uint(_20285 && (0.0f < _20278))) : 4294967295u) != (_20285 ? ((_20285 ? (_632 ? 4294967295u : 0u) : _20283) + uint(_20285 && (0.0f < _619))) : _20283))) ? 4294967295u : 0u) : 4294967295u;
                        _20307 = 0u;
                        _20308 = _15314;
                    }
                    else
                    {
                        _20306 = _20265;
                        _20307 = _20267;
                        _20308 = _20099;
                    }
                    uint _21043;
                    uint _21044;
                    uint _21045;
                    uint _21046;
                    uint _21047;
                    if (_15530)
                    {
                        _21043 = _20306;
                        _21044 = _20307;
                        _21045 = _20097;
                        _21046 = _20098;
                        _21047 = _20308;
                    }
                    else
                    {
                        uint _20326 = asuint(asfloat(table_lists.Load<uint>((_139 >> 2u) * 4 + 0)));
                        uint _20327 = min(_20326, NULL_SLOT);
                        uint _20336 = asuint(asfloat(view_shifts.Load<uint>((min((min(_20326, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                        uint _20337 = 68u + _20336;
                        float _20344 = asfloat(heap_ByteAddressBuffer(_20327).Load<uint>((min(((_20337 < _20336) ? 68u : _20337), 2147483584u) >> 2u) * 4 + 0));
                        uint _20345 = 72u + _20336;
                        float _20352 = asfloat(heap_ByteAddressBuffer(_20327).Load<uint>((min(((_20345 < _20336) ? 72u : _20345), 2147483584u) >> 2u) * 4 + 0));
                        uint _20353 = 76u + _20336;
                        float _20360 = asfloat(heap_ByteAddressBuffer(_20327).Load<uint>((min(((_20353 < _20336) ? 76u : _20353), 2147483584u) >> 2u) * 4 + 0));
                        uint _20361 = 80u + _20336;
                        float _20368 = asfloat(heap_ByteAddressBuffer(_20327).Load<uint>((min(((_20361 < _20336) ? 80u : _20361), 2147483584u) >> 2u) * 4 + 0));
                        uint _20376 = asuint(asfloat(table_lists.Load<uint>((min(((_105 >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                        uint _20377 = min(_20376, NULL_SLOT);
                        uint _20386 = asuint(asfloat(view_shifts.Load<uint>((min((min(_20376, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                        precise float _20400 = 0.5f + float(_635);
                        precise float _20401 = 0.5f + float(_638);
                        float4 _20402 = heap_Texture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((min((((_105 + 256u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0))), NULL_SLOT)).Load(int3(uint2(_638, _635), 0u));
                        precise float _20406 = 1.0f / _20352;
                        uint _20407 = 272u + _20386;
                        uint _20415 = 276u + _20386;
                        uint _20423 = 280u + _20386;
                        precise float _20431 = _20402.x + _20401;
                        precise float _20432 = _20402.y + _20400;
                        precise float _20433 = 1.0f / _20344;
                        precise float _20434 = _20360 * _20431;
                        bool _20435 = _20360 == 0.0f;
                        float _20438 = (_20435 || (_20431 == 0.0f)) ? 0.0f : _20434;
                        precise float _20439 = _20368 * _20432;
                        bool _20440 = _20368 == 0.0f;
                        float _20443 = (_20440 || (_20432 == 0.0f)) ? 0.0f : _20439;
                        float _20444 = mad(_20344, _20438, -0.5f);
                        float _20445 = mad(_20352, _20443, -0.5f);
                        float _20446 = mad(_20438, 2.0f, -1.0f);
                        float _20451 = frac(_20444);
                        float _20453 = (_20451 >= 1.0f) ? 0.999999940395355224609375f : _20451;
                        float _20454 = frac(_20445);
                        float _20456 = (_20454 >= 1.0f) ? 0.999999940395355224609375f : _20454;
                        bool _20458 = abs(mad(_20443, 2.0f, -1.0f)) < 1.0f;
                        precise float _20459 = 1.0f + floor(_20444);
                        precise float _20460 = 1.0f + floor(_20445);
                        bool _20462 = abs(_20446) < 1.0f;
                        precise float _20463 = 1.0f - _20456;
                        precise float _20464 = _20456 * _20453;
                        bool _20465 = _20456 == 0.0f;
                        bool _20466 = _20453 == 0.0f;
                        float _20468 = (_20465 || _20466) ? 0.0f : _20464;
                        precise float _20469 = _20459 * _20433;
                        bool _20470 = _20459 == 0.0f;
                        precise float _20474 = _20460 * _20406;
                        bool _20475 = _20460 == 0.0f;
                        bool _20476 = _20406 == 0.0f;
                        precise float _20479 = _20463 * _20453;
                        bool _20480 = _20463 == 0.0f;
                        float _20482 = (_20480 || _20466) ? 0.0f : _20479;
                        float4 _20486 = heap_Texture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((min((((_105 + 160u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0))), NULL_SLOT)).GatherRed(_61, float2((_20470 || (_20433 == 0.0f)) ? 0.0f : _20469, (_20475 || _20476) ? 0.0f : _20474));
                        uint _20488 = asuint(_20486.x);
                        uint _20490 = asuint(_20486.y);
                        uint _20492 = asuint(_20486.z);
                        uint _20494 = asuint(_20486.w);
                        precise float _20495 = 1.0f - _20453;
                        precise float _20496 = _20463 * _20495;
                        bool _20497 = _20495 == 0.0f;
                        float _20499 = (_20480 || _20497) ? 0.0f : _20496;
                        precise float _20501 = _20495 * _20456;
                        float _20503 = (_20497 || _20465) ? 0.0f : _20501;
                        float _20505 = float(_20494 & 255u);
                        float _20507 = float(_20492 & 255u);
                        float _20509 = float(_20488 & 255u);
                        float _20511 = float(_20490 & 255u);
                        uint _20513 = (_20492 >> 8u) & 15u;
                        precise float _20514 = 0.0039215688593685626983642578125f * _20505;
                        float _20516 = (_20505 == 0.0f) ? 0.0f : _20514;
                        uint _20518 = (_20488 >> 8u) & 15u;
                        uint _20520 = (_20490 >> 8u) & 15u;
                        precise float _20521 = 0.0039215688593685626983642578125f * _20507;
                        float _20523 = (_20507 == 0.0f) ? 0.0f : _20521;
                        uint _20525 = (_20494 >> 8u) & 15u;
                        precise float _20526 = 0.0039215688593685626983642578125f * _20509;
                        float _20528 = (_20509 == 0.0f) ? 0.0f : _20526;
                        precise float _20529 = 0.0039215688593685626983642578125f * _20511;
                        float _20531 = (_20511 == 0.0f) ? 0.0f : _20529;
                        float _20533 = float(_20513 & 255u);
                        precise float _20534 = _20523 * _20523;
                        float _20536 = (_20523 == 0.0f) ? 0.0f : _20534;
                        precise float _20540 = _20528 * _20528;
                        float _20546 = float(_20520 & 255u);
                        precise float _20548 = _20516 * _20516;
                        float _20550 = (_20516 == 0.0f) ? 0.0f : _20548;
                        precise float _20552 = _20531 * _20531;
                        uint _21019;
                        uint _21020;
                        uint _21021;
                        uint _21022;
                        if (_20458 ? (!_20462) : true)
                        {
                            _21019 = 1065353216u;
                            _21020 = asuint(_20499);
                            _21021 = 4294967295u;
                            _21022 = _15314;
                        }
                        else
                        {
                            precise float _20569 = _20360 * _20459;
                            precise float _20572 = _20368 * _20460;
                            precise float _20575 = _16410 + _16410;
                            precise float _20577 = _20400 + _20400;
                            precise float _20578 = 1.0f - mad(_20368, _20432, _20443);
                            float _20579 = abs(_20278);
                            precise float _20580 = _20579 * _20575;
                            float _20584 = ((_20579 == 0.0f) || (_20575 == 0.0f)) ? 0.0f : _20580;
                            uint _20593 = asuint(asfloat(table_lists.Load<uint>((_169 >> 2u) * 4 + 0)));
                            bool _20595 = (_20593 >> 31u) != 0u;
                            uint _20598 = _20595 ? (_20593 << 4u) : 0u;
                            uint _20599 = min((_20595 ? HEAP_VIEW_SLOT : _20593), NULL_SLOT);
                            uint _20602 = min(_20598, 2147483584u) >> 2u;
                            float3 _20612 = asfloat(uint3(heap_ByteAddressBuffer(_20599).Load<uint>(_20602 * 4 + 0), heap_ByteAddressBuffer(_20599).Load<uint>((_20602 + 1u) * 4 + 0), heap_ByteAddressBuffer(_20599).Load<uint>((_20602 + 2u) * 4 + 0)));
                            uint _20618 = min((_20598 + 16u), 2147483584u) >> 2u;
                            float3 _20628 = asfloat(uint3(heap_ByteAddressBuffer(_20599).Load<uint>(_20618 * 4 + 0), heap_ByteAddressBuffer(_20599).Load<uint>((_20618 + 1u) * 4 + 0), heap_ByteAddressBuffer(_20599).Load<uint>((_20618 + 2u) * 4 + 0)));
                            uint _20634 = min((_20598 + 32u), 2147483584u) >> 2u;
                            float3 _20644 = asfloat(uint3(heap_ByteAddressBuffer(_20599).Load<uint>(_20634 * 4 + 0), heap_ByteAddressBuffer(_20599).Load<uint>((_20634 + 1u) * 4 + 0), heap_ByteAddressBuffer(_20599).Load<uint>((_20634 + 2u) * 4 + 0)));
                            uint _20650 = min((_20598 + 48u), 2147483584u) >> 2u;
                            float3 _20660 = asfloat(uint3(heap_ByteAddressBuffer(_20599).Load<uint>(_20650 * 4 + 0), heap_ByteAddressBuffer(_20599).Load<uint>((_20650 + 1u) * 4 + 0), heap_ByteAddressBuffer(_20599).Load<uint>((_20650 + 2u) * 4 + 0)));
                            float _20661 = _20660.x;
                            float _20662 = _20660.y;
                            float _20663 = _20660.z;
                            uint _20668 = asuint(asfloat(table_lists.Load<uint>((_139 >> 2u) * 4 + 0)));
                            uint _20669 = min(_20668, NULL_SLOT);
                            uint _20678 = asuint(asfloat(view_shifts.Load<uint>((min((min(_20668, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                            uint _20679 = 16u + _20678;
                            uint _20687 = 20u + _20678;
                            uint _20695 = 24u + _20678;
                            uint _20703 = 28u + _20678;
                            uint _20711 = 32u + _20678;
                            uint _20719 = 36u + _20678;
                            uint _20727 = 40u + _20678;
                            uint _20735 = 44u + _20678;
                            uint _20743 = 48u + _20678;
                            precise float _20751 = _20401 + _20401;
                            precise float _20752 = (-0.0f) - _20577;
                            float _20753 = mad(_20752, _20368, 1.0f);
                            float4 _20765 = heap_Texture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((min((((_105 + 224u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0))), NULL_SLOT)).GatherRed(_61, float2((_20435 || _20470) ? 0.0f : _20569, (_20440 || _20475) ? 0.0f : _20572));
                            float _20770 = mad(_20751, _20360, -1.0f);
                            precise float _20772 = _20584 * _20406;
                            float _20775 = ((_20584 == 0.0f) || _20476) ? 0.0f : _20772;
                            float _20781 = mad(_20628.x, _20446, mad(_20628.y, _20578, _20628.z));
                            float _20782 = mad(_20612.x, _20446, mad(_20612.y, _20578, _20612.z));
                            float _20784 = mad(_20644.x, _20446, mad(_20644.y, _20578, _20644.z));
                            precise float _20786 = ((((1065353216u | _15605) & 2147483647u) == 0u) ? asfloat(1065353216u & _15605) : max(1.0f, asfloat(_15605))) * asfloat((_20458 && (_20462 && (0.0f > _20278))) ? 1077936128u : 1099956224u);
                            float _20787 = mad(asfloat(heap_ByteAddressBuffer(_20669).Load<uint>((min(((_20703 < _20678) ? 28u : _20703), 2147483584u) >> 2u) * 4 + 0)), _20770, mad(_20753, asfloat(heap_ByteAddressBuffer(_20669).Load<uint>((min(((_20711 < _20678) ? 32u : _20711), 2147483584u) >> 2u) * 4 + 0)), asfloat(heap_ByteAddressBuffer(_20669).Load<uint>((min(((_20719 < _20678) ? 36u : _20719), 2147483584u) >> 2u) * 4 + 0))));
                            float _20788 = mad(asfloat(heap_ByteAddressBuffer(_20669).Load<uint>((min(((_20679 < _20678) ? 16u : _20679), 2147483584u) >> 2u) * 4 + 0)), _20770, mad(_20753, asfloat(heap_ByteAddressBuffer(_20669).Load<uint>((min(((_20687 < _20678) ? 20u : _20687), 2147483584u) >> 2u) * 4 + 0)), asfloat(heap_ByteAddressBuffer(_20669).Load<uint>((min(((_20695 < _20678) ? 24u : _20695), 2147483584u) >> 2u) * 4 + 0))));
                            float _20789 = mad(asfloat(heap_ByteAddressBuffer(_20669).Load<uint>((min(((_20727 < _20678) ? 40u : _20727), 2147483584u) >> 2u) * 4 + 0)), _20770, mad(_20753, asfloat(heap_ByteAddressBuffer(_20669).Load<uint>((min(((_20735 < _20678) ? 44u : _20735), 2147483584u) >> 2u) * 4 + 0)), asfloat(heap_ByteAddressBuffer(_20669).Load<uint>((min(((_20743 < _20678) ? 48u : _20743), 2147483584u) >> 2u) * 4 + 0))));
                            precise float _20791 = _20786 * _20775;
                            float _20795 = ((_20786 == 0.0f) || (_20775 == 0.0f)) ? 0.0f : _20791;
                            float _20796 = abs(_20765.z);
                            precise float _20797 = _20781 * _20796;
                            bool _20798 = _20781 == 0.0f;
                            bool _20799 = _20796 == 0.0f;
                            float _20802 = abs(_20765.y);
                            precise float _20803 = _20781 * _20802;
                            bool _20804 = _20802 == 0.0f;
                            float _20807 = abs(_20765.w);
                            precise float _20808 = _20781 * _20807;
                            bool _20809 = _20807 == 0.0f;
                            precise float _20812 = _20782 * _20796;
                            bool _20813 = _20782 == 0.0f;
                            float _20816 = abs(_20765.x);
                            precise float _20817 = _20781 * _20816;
                            bool _20818 = _20816 == 0.0f;
                            precise float _20821 = (-0.0f) - ((_20798 || _20799) ? 0.0f : _20797);
                            precise float _20823 = (-0.0f) - ((_20798 || _20804) ? 0.0f : _20803);
                            precise float _20825 = _20782 * _20802;
                            precise float _20828 = _20782 * _20807;
                            precise float _20831 = (-0.0f) - ((_20798 || _20809) ? 0.0f : _20808);
                            precise float _20833 = (-0.0f) - ((_20798 || _20818) ? 0.0f : _20817);
                            precise float _20835 = _20784 * _20796;
                            bool _20836 = _20784 == 0.0f;
                            precise float _20839 = (-0.0f) - ((_20813 || _20799) ? 0.0f : _20812);
                            precise float _20841 = _20784 * _20802;
                            precise float _20844 = _20662 + mad(_20787, _20579, _20821);
                            precise float _20845 = (-0.0f) - ((_20813 || _20804) ? 0.0f : _20825);
                            precise float _20847 = _20782 * _20816;
                            precise float _20850 = _20662 + mad(_20787, _20579, _20823);
                            precise float _20851 = _20784 * _20807;
                            precise float _20854 = (-0.0f) - ((_20813 || _20809) ? 0.0f : _20828);
                            precise float _20856 = _20662 + mad(_20787, _20579, _20831);
                            precise float _20857 = (-0.0f) - ((_20836 || _20799) ? 0.0f : _20835);
                            precise float _20859 = (-0.0f) - ((_20836 || _20804) ? 0.0f : _20841);
                            precise float _20861 = (-0.0f) - asfloat(heap_ByteAddressBuffer(_20377).Load<uint>((min(((_20415 < _20386) ? 276u : _20415), 2147483584u) >> 2u) * 4 + 0));
                            precise float _20862 = _20861 * _20844;
                            bool _20863 = _20861 == 0.0f;
                            bool _20864 = _20844 == 0.0f;
                            precise float _20867 = _20661 + mad(_20788, _20579, _20839);
                            precise float _20868 = _20844 * _20844;
                            precise float _20870 = _20784 * _20816;
                            precise float _20873 = (-0.0f) - ((_20813 || _20818) ? 0.0f : _20847);
                            precise float _20875 = _20661 + mad(_20788, _20579, _20845);
                            precise float _20876 = _20861 * _20850;
                            bool _20877 = _20850 == 0.0f;
                            precise float _20880 = _20850 * _20850;
                            precise float _20882 = _20662 + mad(_20787, _20579, _20833);
                            precise float _20883 = (-0.0f) - ((_20836 || _20809) ? 0.0f : _20851);
                            precise float _20885 = _20861 * _20856;
                            bool _20886 = _20856 == 0.0f;
                            precise float _20889 = _20661 + mad(_20788, _20579, _20854);
                            precise float _20890 = _20856 * _20856;
                            precise float _20892 = (-0.0f) - ((_20836 || _20818) ? 0.0f : _20870);
                            precise float _20894 = _20661 + mad(_20788, _20579, _20873);
                            precise float _20895 = _20861 * _20882;
                            bool _20896 = _20882 == 0.0f;
                            precise float _20899 = _20882 * _20882;
                            precise float _20901 = _20663 + mad(_20789, _20579, _20857);
                            precise float _20902 = (-0.0f) - asfloat(heap_ByteAddressBuffer(_20377).Load<uint>((min(((_20407 < _20386) ? 272u : _20407), 2147483584u) >> 2u) * 4 + 0));
                            precise float _20905 = _20663 + mad(_20789, _20579, _20859);
                            precise float _20908 = _20663 + mad(_20789, _20579, _20883);
                            precise float _20911 = (-0.0f) - asfloat(heap_ByteAddressBuffer(_20377).Load<uint>((min(((_20423 < _20386) ? 280u : _20423), 2147483584u) >> 2u) * 4 + 0));
                            float _20912 = mad(_20911, _20901, mad(_20902, _20867, (_20863 || _20864) ? 0.0f : _20862));
                            precise float _20914 = _20663 + mad(_20789, _20579, _20892);
                            float _20917 = mad(_20911, _20905, mad(_20902, _20875, (_20863 || _20877) ? 0.0f : _20876));
                            float _20919 = mad(_20911, _20908, mad(_20902, _20889, (_20863 || _20886) ? 0.0f : _20885));
                            float _20921 = mad(_20911, _20914, mad(_20902, _20894, (_20863 || _20896) ? 0.0f : _20895));
                            precise float _20923 = (-0.0f) - _20912;
                            precise float _20925 = (-0.0f) - _20917;
                            precise float _20927 = (-0.0f) - _20919;
                            precise float _20929 = (-0.0f) - _20921;
                            float _20942 = asfloat((_20458 && (_20462 && ((0u != _20513) && (sqrt(mad(_20923, _20912, mad(_20901, _20901, mad(_20867, _20867, _20864 ? 0.0f : _20868)))) < _20795)))) ? 1065353216u : 0u);
                            precise float _20943 = _20482 * _20942;
                            float _20947 = ((_20482 == 0.0f) || (_20942 == 0.0f)) ? 0.0f : _20943;
                            float _20957 = asfloat((_20458 && (_20462 && ((0u != _20520) && (sqrt(mad(_20925, _20917, mad(_20905, _20905, mad(_20875, _20875, _20877 ? 0.0f : _20880)))) < _20795)))) ? 1065353216u : 0u);
                            precise float _20958 = _20468 * _20957;
                            float _20962 = ((_20468 == 0.0f) || (_20957 == 0.0f)) ? 0.0f : _20958;
                            float _20967 = asfloat((_20458 && (_20462 && ((0u != _20525) && (sqrt(mad(_20927, _20919, mad(_20908, _20908, mad(_20889, _20889, _20886 ? 0.0f : _20890)))) < _20795)))) ? 1065353216u : 0u);
                            precise float _20969 = _20499 * _20967;
                            float _20973 = ((_20499 == 0.0f) || (_20967 == 0.0f)) ? 0.0f : _20969;
                            float _20974 = asfloat((_20458 && (_20462 && ((0u != _20518) && (sqrt(mad(_20929, _20921, mad(_20914, _20914, mad(_20894, _20894, _20896 ? 0.0f : _20899)))) < _20795)))) ? 1065353216u : 0u);
                            precise float _20976 = _20503 * _20974;
                            float _20980 = ((_20503 == 0.0f) || (_20974 == 0.0f)) ? 0.0f : _20976;
                            uint _20981 = asuint(_20980);
                            precise float _20982 = mad(_20499, _20967, _20947) + mad(_20503, _20974, _20962);
                            uint _48305;
                            uint _48306;
                            uint _48307;
                            uint _48308;
                            if (9.9999997473787516355514526367188e-05f < _20982)
                            {
                                precise float _20984 = 1.0f / _20982;
                                precise float _20985 = _20984 * _20947;
                                bool _20986 = _20984 == 0.0f;
                                float _20989 = (_20986 || (_20947 == 0.0f)) ? 0.0f : _20985;
                                precise float _20990 = _20984 * _20973;
                                float _20993 = (_20986 || (_20973 == 0.0f)) ? 0.0f : _20990;
                                precise float _20994 = _20984 * _20962;
                                float _20997 = (_20986 || (_20962 == 0.0f)) ? 0.0f : _20994;
                                precise float _20998 = _20533 * _20989;
                                bool _21000 = _20989 == 0.0f;
                                precise float _21003 = _20536 * _20989;
                                precise float _21009 = _20984 * _20980;
                                float _21012 = (_20986 || (_20980 == 0.0f)) ? 0.0f : _21009;
                                _48305 = asuint(mad(float(_20518 & 255u), _21012, mad(_20546, _20997, mad(float(_20525 & 255u), _20993, ((_20533 == 0.0f) || _21000) ? 0.0f : _20998))));
                                _48306 = _20981;
                                _48307 = 0u;
                                _48308 = asuint(mad((_20528 == 0.0f) ? 0.0f : _20540, _21012, mad((_20531 == 0.0f) ? 0.0f : _20552, _20997, mad(_20550, _20993, ((_20536 == 0.0f) || _21000) ? 0.0f : _21003))));
                            }
                            else
                            {
                                _48305 = 1065353216u;
                                _48306 = _20981;
                                _48307 = 4294967295u;
                                _48308 = _15314;
                            }
                            _21019 = _48305;
                            _21020 = _48306;
                            _21021 = _48307;
                            _21022 = _48308;
                        }
                        bool _21023 = 4294967295u == _21021;
                        precise float _21026 = 1.0f / abs(_20278);
                        precise float _21029 = (-0.0f) - _1236;
                        _21043 = (0u != (_21023 ? ((_21023 && (abs(asfloat(_21023 ? asuint(mad(_21029, asfloat(_21023 ? asuint(_21026) : _21020), 1.0f)) : asuint(_20546))) >= asfloat(_15603))) ? uint(_21023) : 0u) : 0u)) ? 4294967295u : 0u;
                        _21044 = _21019;
                        _21045 = asuint(_20550);
                        _21046 = asuint(_20536);
                        _21047 = _21022;
                    }
                    uint _21137;
                    uint _21138;
                    if (4294967295u == _21043)
                    {
                        precise float _21051 = 1.0f / abs(asfloat(_15577));
                        float _21052 = asfloat(_15580);
                        precise float _21053 = 0.25f * _21052;
                        bool _21054 = _21052 == 0.0f;
                        precise float _21056 = 1.0f / _1236;
                        float _21057 = asfloat(_15314);
                        precise float _21061 = 1.0f / abs(asfloat(_15565));
                        precise float _21063 = (-0.0f) - abs(_20278);
                        float _21065 = asfloat(_15583);
                        precise float _21069 = 1.0f / abs(asfloat(_15548));
                        bool _21072 = 0.02500000037252902984619140625f > abs(mad(_21063, _21051, 1.0f));
                        float _21073 = asfloat(_15544);
                        bool _21078 = 0.02500000037252902984619140625f > abs(mad(_21063, _21056, 1.0f));
                        bool _21081 = 0.02500000037252902984619140625f > abs(mad(_21063, _21061, 1.0f));
                        bool _21085 = 0.02500000037252902984619140625f > abs(mad(_21063, _21069, 1.0f));
                        uint _48303;
                        uint _48304;
                        if (_21072 ? false : (_21078 ? false : (_21081 ? false : (!_21085))))
                        {
                            _48303 = 0u;
                            _48304 = asuint(mad(0.25f, _21073, mad(0.25f, _21065, mad(0.25f, _21057, _21054 ? 0.0f : _21053))));
                        }
                        else
                        {
                            float _21092 = asfloat(_21078 ? 1065353216u : 0u);
                            float _21093 = asfloat(_21072 ? 1065353216u : 0u);
                            precise float _21094 = _21092 + _21093;
                            float _21095 = asfloat(_21085 ? 1065353216u : 0u);
                            float _21096 = asfloat(_21081 ? 1065353216u : 0u);
                            precise float _21097 = _21095 + _21096;
                            precise float _21098 = _21094 + _21097;
                            precise float _21099 = 1.0f / _21098;
                            precise float _21100 = _21099 * _21093;
                            bool _21101 = _21099 == 0.0f;
                            float _21104 = (_21101 || (_21093 == 0.0f)) ? 0.0f : _21100;
                            precise float _21105 = _21099 * _21092;
                            float _21108 = (_21101 || (_21092 == 0.0f)) ? 0.0f : _21105;
                            precise float _21109 = _21099 * _21096;
                            float _21112 = (_21101 || (_21096 == 0.0f)) ? 0.0f : _21109;
                            precise float _21113 = _21099 * _21095;
                            float _21116 = (_21101 || (_21095 == 0.0f)) ? 0.0f : _21113;
                            precise float _21117 = _21052 * _21104;
                            bool _21118 = _21104 == 0.0f;
                            float _21121 = asfloat(_15590);
                            precise float _21122 = _21121 * _21104;
                            _48303 = asuint(mad(asfloat(_15581), _21116, mad(asfloat(_15584), _21112, mad(asfloat(_15571), _21108, ((_21121 == 0.0f) || _21118) ? 0.0f : _21122))));
                            _48304 = asuint(mad(_21073, _21116, mad(_21065, _21112, mad(_21057, _21108, (_21054 || _21118) ? 0.0f : _21117))));
                        }
                        _21137 = _48303;
                        _21138 = _48304;
                    }
                    else
                    {
                        _21137 = _21044;
                        _21138 = _21047;
                    }
                    uint _21141 = (0.000244140625f <= asfloat(_21138)) ? _21138 : 0u;
                    float _21147 = asfloat(_21141);
                    uint _21162;
                    uint _21163;
                    uint _21164;
                    if (countbits(WaveActiveBallot(!(asfloat(WaveReadLaneAt(_21141, firstbitlow(WaveActiveBallot(true).x))) == _21147)).x) != 0u)
                    {
                        _21162 = 0u;
                        _21163 = 0u;
                        _21164 = 0u;
                    }
                    else
                    {
                        _21162 = _20215;
                        _21163 = uint((0u != _20216) && (0.0f == _21147));
                        _21164 = uint((0u != _20217) && (1.0f == _21147));
                    }
                    precise float _21167 = 0.5f + asfloat(_21137);
                    uint _21176 = uint(_21167);
                    heap_RWTexture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((_16300 >> 2u) * 4 + 0))), NULL_SLOT))[uint2(_638, _635)] = asfloat((((15u < _21176) ? 15u : _21176) << 8u) | uint(mad(255.0f, sqrt(_21147), 0.5f))).xxxx;
                    uint _21208 = asuint(heap_Texture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((_293 >> 2u) * 4 + 0))), NULL_SLOT)).Load(int3(uint2(_637, _633), 0u)).y);
                    precise float _21209 = _16434 - heap_Texture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((_279 >> 2u) * 4 + 0))), NULL_SLOT)).Load(int3(uint2(_637, _633), 0u)).x;
                    uint _21212 = 7u & _21208;
                    precise float _21213 = 1.0f / _21209;
                    uint _21214 = 1u & (_21208 >> 6u);
                    precise float _21218 = _16418 * _21213;
                    float _21221 = (_16445 || (_21213 == 0.0f)) ? 0.0f : _21218;
                    precise float _21224 = (-0.0f) - _21221;
                    float _21225 = ((1u == (3u & _21208)) || ((2u == _21212) || (1u == _21214))) ? _21224 : _21221;
                    uint _21253;
                    uint _21254;
                    uint _21255;
                    if (_15530)
                    {
                        precise float _21227 = 1.0f / abs(_21225);
                        precise float _21228 = (-0.0f) - _1236;
                        float _21229 = mad(_21228, _21227, 1.0f);
                        uint _21230 = asuint(_21229);
                        bool _21232 = 0.0199999995529651641845703125f > abs(_21229);
                        _21253 = _21232 ? ((_21232 && ((_21232 ? ((_21232 ? ((_21232 && (0.0f > _21225)) ? 4294967295u : 0u) : 4294967295u) + uint(_21232 && (0.0f < _21225))) : 4294967295u) != (_21232 ? ((_21232 ? (_632 ? 4294967295u : 0u) : _21230) + uint(_21232 && (0.0f < _619))) : _21230))) ? 4294967295u : 0u) : 4294967295u;
                        _21254 = 0u;
                        _21255 = _15314;
                    }
                    else
                    {
                        _21253 = _21212;
                        _21254 = _21214;
                        _21255 = _21046;
                    }
                    uint _21988;
                    uint _21989;
                    uint _21990;
                    uint _21991;
                    if (_15530)
                    {
                        _21988 = _21253;
                        _21989 = _21254;
                        _21990 = _21045;
                        _21991 = _21255;
                    }
                    else
                    {
                        uint _21273 = asuint(asfloat(table_lists.Load<uint>((_139 >> 2u) * 4 + 0)));
                        uint _21274 = min(_21273, NULL_SLOT);
                        uint _21283 = asuint(asfloat(view_shifts.Load<uint>((min((min(_21273, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                        uint _21284 = 68u + _21283;
                        float _21291 = asfloat(heap_ByteAddressBuffer(_21274).Load<uint>((min(((_21284 < _21283) ? 68u : _21284), 2147483584u) >> 2u) * 4 + 0));
                        uint _21292 = 72u + _21283;
                        float _21299 = asfloat(heap_ByteAddressBuffer(_21274).Load<uint>((min(((_21292 < _21283) ? 72u : _21292), 2147483584u) >> 2u) * 4 + 0));
                        uint _21300 = 76u + _21283;
                        float _21307 = asfloat(heap_ByteAddressBuffer(_21274).Load<uint>((min(((_21300 < _21283) ? 76u : _21300), 2147483584u) >> 2u) * 4 + 0));
                        uint _21308 = 80u + _21283;
                        float _21315 = asfloat(heap_ByteAddressBuffer(_21274).Load<uint>((min(((_21308 < _21283) ? 80u : _21308), 2147483584u) >> 2u) * 4 + 0));
                        uint _21323 = asuint(asfloat(table_lists.Load<uint>((min(((_105 >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                        uint _21324 = min(_21323, NULL_SLOT);
                        uint _21333 = asuint(asfloat(view_shifts.Load<uint>((min((min(_21323, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                        precise float _21347 = 0.5f + float(_633);
                        precise float _21348 = 0.5f + float(_637);
                        float4 _21349 = heap_Texture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((min((((_105 + 256u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0))), NULL_SLOT)).Load(int3(uint2(_637, _633), 0u));
                        precise float _21353 = 1.0f / _21291;
                        uint _21354 = 272u + _21333;
                        uint _21362 = 276u + _21333;
                        uint _21370 = 280u + _21333;
                        precise float _21378 = 1.0f / _21299;
                        precise float _21379 = _21349.x + _21348;
                        precise float _21380 = _21349.y + _21347;
                        precise float _21381 = _21307 * _21379;
                        bool _21382 = _21307 == 0.0f;
                        float _21385 = (_21382 || (_21379 == 0.0f)) ? 0.0f : _21381;
                        precise float _21386 = _21315 * _21380;
                        bool _21387 = _21315 == 0.0f;
                        float _21390 = (_21387 || (_21380 == 0.0f)) ? 0.0f : _21386;
                        float _21391 = mad(_21291, _21385, -0.5f);
                        float _21392 = mad(_21299, _21390, -0.5f);
                        float _21393 = mad(_21385, 2.0f, -1.0f);
                        float _21398 = frac(_21391);
                        float _21400 = (_21398 >= 1.0f) ? 0.999999940395355224609375f : _21398;
                        float _21401 = frac(_21392);
                        float _21403 = (_21401 >= 1.0f) ? 0.999999940395355224609375f : _21401;
                        bool _21405 = abs(mad(_21390, 2.0f, -1.0f)) < 1.0f;
                        precise float _21406 = 1.0f + floor(_21391);
                        precise float _21407 = 1.0f + floor(_21392);
                        bool _21409 = abs(_21393) < 1.0f;
                        precise float _21410 = _21406 * _21353;
                        bool _21411 = _21406 == 0.0f;
                        precise float _21415 = _21407 * _21378;
                        bool _21416 = _21407 == 0.0f;
                        bool _21417 = _21378 == 0.0f;
                        precise float _21420 = 1.0f - _21400;
                        float4 _21424 = heap_Texture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((min((((_105 + 160u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0))), NULL_SLOT)).GatherRed(_61, float2((_21411 || (_21353 == 0.0f)) ? 0.0f : _21410, (_21416 || _21417) ? 0.0f : _21415));
                        uint _21426 = asuint(_21424.x);
                        uint _21428 = asuint(_21424.y);
                        uint _21430 = asuint(_21424.z);
                        uint _21432 = asuint(_21424.w);
                        precise float _21433 = 1.0f - _21403;
                        precise float _21434 = _21403 * _21400;
                        bool _21435 = _21403 == 0.0f;
                        bool _21436 = _21400 == 0.0f;
                        float _21438 = (_21435 || _21436) ? 0.0f : _21434;
                        precise float _21439 = _21433 * _21420;
                        bool _21440 = _21433 == 0.0f;
                        bool _21441 = _21420 == 0.0f;
                        float _21443 = (_21440 || _21441) ? 0.0f : _21439;
                        precise float _21445 = _21433 * _21400;
                        float _21447 = (_21440 || _21436) ? 0.0f : _21445;
                        precise float _21448 = _21420 * _21403;
                        float _21450 = (_21441 || _21435) ? 0.0f : _21448;
                        float _21452 = float(_21432 & 255u);
                        float _21454 = float(_21430 & 255u);
                        float _21456 = float(_21426 & 255u);
                        float _21458 = float(_21428 & 255u);
                        uint _21460 = (_21430 >> 8u) & 15u;
                        precise float _21461 = 0.0039215688593685626983642578125f * _21452;
                        float _21463 = (_21452 == 0.0f) ? 0.0f : _21461;
                        uint _21465 = (_21426 >> 8u) & 15u;
                        uint _21467 = (_21428 >> 8u) & 15u;
                        precise float _21468 = 0.0039215688593685626983642578125f * _21454;
                        float _21470 = (_21454 == 0.0f) ? 0.0f : _21468;
                        uint _21472 = (_21432 >> 8u) & 15u;
                        precise float _21473 = 0.0039215688593685626983642578125f * _21456;
                        float _21475 = (_21456 == 0.0f) ? 0.0f : _21473;
                        precise float _21476 = 0.0039215688593685626983642578125f * _21458;
                        float _21478 = (_21458 == 0.0f) ? 0.0f : _21476;
                        float _21480 = float(_21460 & 255u);
                        precise float _21482 = _21470 * _21470;
                        float _21484 = (_21470 == 0.0f) ? 0.0f : _21482;
                        precise float _21487 = _21475 * _21475;
                        precise float _21494 = _21463 * _21463;
                        precise float _21497 = _21478 * _21478;
                        uint _21964;
                        uint _21965;
                        uint _21966;
                        uint _21967;
                        if (_21405 ? (!_21409) : true)
                        {
                            _21964 = 1065353216u;
                            _21965 = asuint(_21443);
                            _21966 = 4294967295u;
                            _21967 = _15314;
                        }
                        else
                        {
                            precise float _21514 = _21307 * _21406;
                            precise float _21517 = _21315 * _21407;
                            precise float _21520 = _16410 + _16410;
                            precise float _21522 = _21347 + _21347;
                            precise float _21523 = 1.0f - mad(_21315, _21380, _21390);
                            float _21524 = abs(_21225);
                            precise float _21525 = _21524 * _21520;
                            float _21529 = ((_21524 == 0.0f) || (_21520 == 0.0f)) ? 0.0f : _21525;
                            uint _21538 = asuint(asfloat(table_lists.Load<uint>((_169 >> 2u) * 4 + 0)));
                            bool _21540 = (_21538 >> 31u) != 0u;
                            uint _21543 = _21540 ? (_21538 << 4u) : 0u;
                            uint _21544 = min((_21540 ? HEAP_VIEW_SLOT : _21538), NULL_SLOT);
                            uint _21547 = min(_21543, 2147483584u) >> 2u;
                            float3 _21557 = asfloat(uint3(heap_ByteAddressBuffer(_21544).Load<uint>(_21547 * 4 + 0), heap_ByteAddressBuffer(_21544).Load<uint>((_21547 + 1u) * 4 + 0), heap_ByteAddressBuffer(_21544).Load<uint>((_21547 + 2u) * 4 + 0)));
                            uint _21563 = min((_21543 + 16u), 2147483584u) >> 2u;
                            float3 _21573 = asfloat(uint3(heap_ByteAddressBuffer(_21544).Load<uint>(_21563 * 4 + 0), heap_ByteAddressBuffer(_21544).Load<uint>((_21563 + 1u) * 4 + 0), heap_ByteAddressBuffer(_21544).Load<uint>((_21563 + 2u) * 4 + 0)));
                            uint _21579 = min((_21543 + 32u), 2147483584u) >> 2u;
                            float3 _21589 = asfloat(uint3(heap_ByteAddressBuffer(_21544).Load<uint>(_21579 * 4 + 0), heap_ByteAddressBuffer(_21544).Load<uint>((_21579 + 1u) * 4 + 0), heap_ByteAddressBuffer(_21544).Load<uint>((_21579 + 2u) * 4 + 0)));
                            uint _21595 = min((_21543 + 48u), 2147483584u) >> 2u;
                            float3 _21605 = asfloat(uint3(heap_ByteAddressBuffer(_21544).Load<uint>(_21595 * 4 + 0), heap_ByteAddressBuffer(_21544).Load<uint>((_21595 + 1u) * 4 + 0), heap_ByteAddressBuffer(_21544).Load<uint>((_21595 + 2u) * 4 + 0)));
                            float _21606 = _21605.x;
                            float _21607 = _21605.y;
                            float _21608 = _21605.z;
                            uint _21613 = asuint(asfloat(table_lists.Load<uint>((_139 >> 2u) * 4 + 0)));
                            uint _21614 = min(_21613, NULL_SLOT);
                            uint _21623 = asuint(asfloat(view_shifts.Load<uint>((min((min(_21613, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                            uint _21624 = 16u + _21623;
                            uint _21632 = 20u + _21623;
                            uint _21640 = 24u + _21623;
                            uint _21648 = 28u + _21623;
                            uint _21656 = 32u + _21623;
                            uint _21664 = 36u + _21623;
                            uint _21672 = 40u + _21623;
                            uint _21680 = 44u + _21623;
                            uint _21688 = 48u + _21623;
                            precise float _21696 = _21348 + _21348;
                            precise float _21697 = (-0.0f) - _21522;
                            float _21698 = mad(_21697, _21315, 1.0f);
                            float4 _21710 = heap_Texture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((min((((_105 + 224u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0))), NULL_SLOT)).GatherRed(_61, float2((_21382 || _21411) ? 0.0f : _21514, (_21387 || _21416) ? 0.0f : _21517));
                            float _21715 = mad(_21696, _21307, -1.0f);
                            precise float _21717 = _21529 * _21378;
                            float _21720 = ((_21529 == 0.0f) || _21417) ? 0.0f : _21717;
                            float _21726 = mad(_21573.x, _21393, mad(_21573.y, _21523, _21573.z));
                            float _21727 = mad(_21557.x, _21393, mad(_21557.y, _21523, _21557.z));
                            float _21729 = mad(_21589.x, _21393, mad(_21589.y, _21523, _21589.z));
                            precise float _21731 = ((((1065353216u | _15605) & 2147483647u) == 0u) ? asfloat(1065353216u & _15605) : max(1.0f, asfloat(_15605))) * asfloat((_21405 && (_21409 && (0.0f > _21225))) ? 1077936128u : 1099956224u);
                            float _21732 = mad(asfloat(heap_ByteAddressBuffer(_21614).Load<uint>((min(((_21648 < _21623) ? 28u : _21648), 2147483584u) >> 2u) * 4 + 0)), _21715, mad(_21698, asfloat(heap_ByteAddressBuffer(_21614).Load<uint>((min(((_21656 < _21623) ? 32u : _21656), 2147483584u) >> 2u) * 4 + 0)), asfloat(heap_ByteAddressBuffer(_21614).Load<uint>((min(((_21664 < _21623) ? 36u : _21664), 2147483584u) >> 2u) * 4 + 0))));
                            float _21733 = mad(asfloat(heap_ByteAddressBuffer(_21614).Load<uint>((min(((_21624 < _21623) ? 16u : _21624), 2147483584u) >> 2u) * 4 + 0)), _21715, mad(_21698, asfloat(heap_ByteAddressBuffer(_21614).Load<uint>((min(((_21632 < _21623) ? 20u : _21632), 2147483584u) >> 2u) * 4 + 0)), asfloat(heap_ByteAddressBuffer(_21614).Load<uint>((min(((_21640 < _21623) ? 24u : _21640), 2147483584u) >> 2u) * 4 + 0))));
                            float _21734 = mad(asfloat(heap_ByteAddressBuffer(_21614).Load<uint>((min(((_21672 < _21623) ? 40u : _21672), 2147483584u) >> 2u) * 4 + 0)), _21715, mad(_21698, asfloat(heap_ByteAddressBuffer(_21614).Load<uint>((min(((_21680 < _21623) ? 44u : _21680), 2147483584u) >> 2u) * 4 + 0)), asfloat(heap_ByteAddressBuffer(_21614).Load<uint>((min(((_21688 < _21623) ? 48u : _21688), 2147483584u) >> 2u) * 4 + 0))));
                            precise float _21736 = _21731 * _21720;
                            float _21740 = ((_21731 == 0.0f) || (_21720 == 0.0f)) ? 0.0f : _21736;
                            float _21741 = abs(_21710.z);
                            precise float _21742 = _21726 * _21741;
                            bool _21743 = _21726 == 0.0f;
                            bool _21744 = _21741 == 0.0f;
                            float _21747 = abs(_21710.y);
                            precise float _21748 = _21726 * _21747;
                            bool _21749 = _21747 == 0.0f;
                            float _21752 = abs(_21710.w);
                            precise float _21753 = _21726 * _21752;
                            bool _21754 = _21752 == 0.0f;
                            precise float _21757 = _21727 * _21741;
                            bool _21758 = _21727 == 0.0f;
                            float _21761 = abs(_21710.x);
                            precise float _21762 = _21726 * _21761;
                            bool _21763 = _21761 == 0.0f;
                            precise float _21766 = (-0.0f) - ((_21743 || _21744) ? 0.0f : _21742);
                            precise float _21768 = (-0.0f) - ((_21743 || _21749) ? 0.0f : _21748);
                            precise float _21770 = _21727 * _21747;
                            precise float _21773 = _21727 * _21752;
                            precise float _21776 = (-0.0f) - ((_21743 || _21754) ? 0.0f : _21753);
                            precise float _21778 = (-0.0f) - ((_21743 || _21763) ? 0.0f : _21762);
                            precise float _21780 = _21729 * _21741;
                            bool _21781 = _21729 == 0.0f;
                            precise float _21784 = (-0.0f) - ((_21758 || _21744) ? 0.0f : _21757);
                            precise float _21786 = _21729 * _21747;
                            precise float _21789 = _21607 + mad(_21732, _21524, _21766);
                            precise float _21790 = (-0.0f) - ((_21758 || _21749) ? 0.0f : _21770);
                            precise float _21792 = _21727 * _21761;
                            precise float _21795 = _21607 + mad(_21732, _21524, _21768);
                            precise float _21796 = _21729 * _21752;
                            precise float _21799 = (-0.0f) - ((_21758 || _21754) ? 0.0f : _21773);
                            precise float _21801 = _21607 + mad(_21732, _21524, _21776);
                            precise float _21802 = (-0.0f) - ((_21781 || _21744) ? 0.0f : _21780);
                            precise float _21804 = (-0.0f) - ((_21781 || _21749) ? 0.0f : _21786);
                            precise float _21806 = (-0.0f) - asfloat(heap_ByteAddressBuffer(_21324).Load<uint>((min(((_21362 < _21333) ? 276u : _21362), 2147483584u) >> 2u) * 4 + 0));
                            precise float _21807 = _21806 * _21789;
                            bool _21808 = _21806 == 0.0f;
                            bool _21809 = _21789 == 0.0f;
                            precise float _21812 = _21606 + mad(_21733, _21524, _21784);
                            precise float _21813 = _21789 * _21789;
                            precise float _21815 = _21729 * _21761;
                            precise float _21818 = (-0.0f) - ((_21758 || _21763) ? 0.0f : _21792);
                            precise float _21820 = _21606 + mad(_21733, _21524, _21790);
                            precise float _21821 = _21806 * _21795;
                            bool _21822 = _21795 == 0.0f;
                            precise float _21825 = _21795 * _21795;
                            precise float _21827 = _21607 + mad(_21732, _21524, _21778);
                            precise float _21828 = (-0.0f) - ((_21781 || _21754) ? 0.0f : _21796);
                            precise float _21830 = _21806 * _21801;
                            bool _21831 = _21801 == 0.0f;
                            precise float _21834 = _21606 + mad(_21733, _21524, _21799);
                            precise float _21835 = _21801 * _21801;
                            precise float _21837 = (-0.0f) - ((_21781 || _21763) ? 0.0f : _21815);
                            precise float _21839 = _21606 + mad(_21733, _21524, _21818);
                            precise float _21840 = _21806 * _21827;
                            bool _21841 = _21827 == 0.0f;
                            precise float _21844 = _21827 * _21827;
                            precise float _21846 = _21608 + mad(_21734, _21524, _21802);
                            precise float _21847 = (-0.0f) - asfloat(heap_ByteAddressBuffer(_21324).Load<uint>((min(((_21354 < _21333) ? 272u : _21354), 2147483584u) >> 2u) * 4 + 0));
                            precise float _21850 = _21608 + mad(_21734, _21524, _21804);
                            precise float _21853 = _21608 + mad(_21734, _21524, _21828);
                            precise float _21856 = (-0.0f) - asfloat(heap_ByteAddressBuffer(_21324).Load<uint>((min(((_21370 < _21333) ? 280u : _21370), 2147483584u) >> 2u) * 4 + 0));
                            float _21857 = mad(_21856, _21846, mad(_21847, _21812, (_21808 || _21809) ? 0.0f : _21807));
                            precise float _21859 = _21608 + mad(_21734, _21524, _21837);
                            float _21862 = mad(_21856, _21850, mad(_21847, _21820, (_21808 || _21822) ? 0.0f : _21821));
                            float _21864 = mad(_21856, _21853, mad(_21847, _21834, (_21808 || _21831) ? 0.0f : _21830));
                            float _21866 = mad(_21856, _21859, mad(_21847, _21839, (_21808 || _21841) ? 0.0f : _21840));
                            precise float _21868 = (-0.0f) - _21857;
                            precise float _21870 = (-0.0f) - _21862;
                            precise float _21872 = (-0.0f) - _21864;
                            precise float _21874 = (-0.0f) - _21866;
                            float _21887 = asfloat((_21405 && (_21409 && ((0u != _21460) && (sqrt(mad(_21868, _21857, mad(_21846, _21846, mad(_21812, _21812, _21809 ? 0.0f : _21813)))) < _21740)))) ? 1065353216u : 0u);
                            precise float _21888 = _21447 * _21887;
                            float _21892 = ((_21447 == 0.0f) || (_21887 == 0.0f)) ? 0.0f : _21888;
                            float _21902 = asfloat((_21405 && (_21409 && ((0u != _21467) && (sqrt(mad(_21870, _21862, mad(_21850, _21850, mad(_21820, _21820, _21822 ? 0.0f : _21825)))) < _21740)))) ? 1065353216u : 0u);
                            precise float _21903 = _21438 * _21902;
                            float _21907 = ((_21438 == 0.0f) || (_21902 == 0.0f)) ? 0.0f : _21903;
                            float _21912 = asfloat((_21405 && (_21409 && ((0u != _21472) && (sqrt(mad(_21872, _21864, mad(_21853, _21853, mad(_21834, _21834, _21831 ? 0.0f : _21835)))) < _21740)))) ? 1065353216u : 0u);
                            precise float _21914 = _21443 * _21912;
                            float _21918 = ((_21443 == 0.0f) || (_21912 == 0.0f)) ? 0.0f : _21914;
                            float _21919 = asfloat((_21405 && (_21409 && ((0u != _21465) && (sqrt(mad(_21874, _21866, mad(_21859, _21859, mad(_21839, _21839, _21841 ? 0.0f : _21844)))) < _21740)))) ? 1065353216u : 0u);
                            precise float _21921 = _21450 * _21919;
                            float _21925 = ((_21450 == 0.0f) || (_21919 == 0.0f)) ? 0.0f : _21921;
                            uint _21926 = asuint(_21925);
                            precise float _21927 = mad(_21443, _21912, _21892) + mad(_21450, _21919, _21907);
                            uint _48299;
                            uint _48300;
                            uint _48301;
                            uint _48302;
                            if (9.9999997473787516355514526367188e-05f < _21927)
                            {
                                precise float _21929 = 1.0f / _21927;
                                precise float _21930 = _21929 * _21892;
                                bool _21931 = _21929 == 0.0f;
                                float _21934 = (_21931 || (_21892 == 0.0f)) ? 0.0f : _21930;
                                precise float _21935 = _21929 * _21918;
                                float _21938 = (_21931 || (_21918 == 0.0f)) ? 0.0f : _21935;
                                precise float _21939 = _21929 * _21907;
                                float _21942 = (_21931 || (_21907 == 0.0f)) ? 0.0f : _21939;
                                precise float _21943 = _21480 * _21934;
                                bool _21945 = _21934 == 0.0f;
                                precise float _21948 = _21484 * _21934;
                                precise float _21954 = _21929 * _21925;
                                float _21957 = (_21931 || (_21925 == 0.0f)) ? 0.0f : _21954;
                                _48299 = asuint(mad(float(_21465 & 255u), _21957, mad(float(_21467 & 255u), _21942, mad(float(_21472 & 255u), _21938, ((_21480 == 0.0f) || _21945) ? 0.0f : _21943))));
                                _48300 = _21926;
                                _48301 = 0u;
                                _48302 = asuint(mad((_21475 == 0.0f) ? 0.0f : _21487, _21957, mad((_21478 == 0.0f) ? 0.0f : _21497, _21942, mad((_21463 == 0.0f) ? 0.0f : _21494, _21938, ((_21484 == 0.0f) || _21945) ? 0.0f : _21948))));
                            }
                            else
                            {
                                _48299 = 1065353216u;
                                _48300 = _21926;
                                _48301 = 4294967295u;
                                _48302 = _15314;
                            }
                            _21964 = _48299;
                            _21965 = _48300;
                            _21966 = _48301;
                            _21967 = _48302;
                        }
                        bool _21968 = 4294967295u == _21966;
                        precise float _21971 = 1.0f / abs(_21225);
                        precise float _21974 = (-0.0f) - _1236;
                        _21988 = (0u != (_21968 ? ((_21968 && (abs(asfloat(_21968 ? asuint(mad(_21974, asfloat(_21968 ? asuint(_21971) : _21965), 1.0f)) : _21965)) >= asfloat(_15603))) ? uint(_21968) : 0u) : 0u)) ? 4294967295u : 0u;
                        _21989 = _21964;
                        _21990 = asuint(_21480);
                        _21991 = _21967;
                    }
                    uint _22081;
                    uint _22082;
                    if (4294967295u == _21988)
                    {
                        precise float _21995 = 1.0f / abs(asfloat(_15577));
                        float _21996 = asfloat(_15580);
                        precise float _21997 = 0.25f * _21996;
                        bool _21998 = _21996 == 0.0f;
                        precise float _22000 = 1.0f / _1236;
                        float _22001 = asfloat(_15314);
                        precise float _22005 = 1.0f / abs(asfloat(_15565));
                        precise float _22007 = (-0.0f) - abs(_21225);
                        float _22009 = asfloat(_15583);
                        precise float _22013 = 1.0f / abs(asfloat(_15548));
                        bool _22016 = 0.02500000037252902984619140625f > abs(mad(_22007, _21995, 1.0f));
                        float _22017 = asfloat(_15544);
                        bool _22022 = 0.02500000037252902984619140625f > abs(mad(_22007, _22000, 1.0f));
                        bool _22025 = 0.02500000037252902984619140625f > abs(mad(_22007, _22005, 1.0f));
                        bool _22029 = 0.02500000037252902984619140625f > abs(mad(_22007, _22013, 1.0f));
                        uint _48297;
                        uint _48298;
                        if (_22016 ? false : (_22022 ? false : (_22025 ? false : (!_22029))))
                        {
                            _48297 = 0u;
                            _48298 = asuint(mad(0.25f, _22017, mad(0.25f, _22009, mad(0.25f, _22001, _21998 ? 0.0f : _21997))));
                        }
                        else
                        {
                            float _22036 = asfloat(_22022 ? 1065353216u : 0u);
                            float _22037 = asfloat(_22016 ? 1065353216u : 0u);
                            precise float _22038 = _22036 + _22037;
                            float _22039 = asfloat(_22029 ? 1065353216u : 0u);
                            float _22040 = asfloat(_22025 ? 1065353216u : 0u);
                            precise float _22041 = _22039 + _22040;
                            precise float _22042 = _22038 + _22041;
                            precise float _22043 = 1.0f / _22042;
                            precise float _22044 = _22043 * _22037;
                            bool _22045 = _22043 == 0.0f;
                            float _22048 = (_22045 || (_22037 == 0.0f)) ? 0.0f : _22044;
                            precise float _22049 = _22043 * _22036;
                            float _22052 = (_22045 || (_22036 == 0.0f)) ? 0.0f : _22049;
                            precise float _22053 = _22043 * _22040;
                            float _22056 = (_22045 || (_22040 == 0.0f)) ? 0.0f : _22053;
                            precise float _22057 = _22043 * _22039;
                            float _22060 = (_22045 || (_22039 == 0.0f)) ? 0.0f : _22057;
                            precise float _22061 = _21996 * _22048;
                            bool _22062 = _22048 == 0.0f;
                            float _22065 = asfloat(_15590);
                            precise float _22066 = _22065 * _22048;
                            _48297 = asuint(mad(asfloat(_15581), _22060, mad(asfloat(_15584), _22056, mad(asfloat(_15571), _22052, ((_22065 == 0.0f) || _22062) ? 0.0f : _22066))));
                            _48298 = asuint(mad(_22017, _22060, mad(_22009, _22056, mad(_22001, _22052, (_21998 || _22062) ? 0.0f : _22061))));
                        }
                        _22081 = _48297;
                        _22082 = _48298;
                    }
                    else
                    {
                        _22081 = _21989;
                        _22082 = _21991;
                    }
                    uint _22085 = (0.000244140625f <= asfloat(_22082)) ? _22082 : 0u;
                    float _22091 = asfloat(_22085);
                    uint _22106;
                    uint _22107;
                    uint _22108;
                    if (countbits(WaveActiveBallot(!(asfloat(WaveReadLaneAt(_22085, firstbitlow(WaveActiveBallot(true).x))) == _22091)).x) != 0u)
                    {
                        _22106 = 0u;
                        _22107 = 0u;
                        _22108 = 0u;
                    }
                    else
                    {
                        _22106 = _21162;
                        _22107 = uint((0u != _21163) && (0.0f == _22091));
                        _22108 = uint((0u != _21164) && (1.0f == _22091));
                    }
                    precise float _22111 = 0.5f + asfloat(_22081);
                    uint _22120 = uint(_22111);
                    heap_RWTexture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((_16300 >> 2u) * 4 + 0))), NULL_SLOT))[uint2(_637, _633)] = asfloat((((15u < _22120) ? 15u : _22120) << 8u) | uint(mad(255.0f, sqrt(_22091), 0.5f))).xxxx;
                    uint _22152 = asuint(heap_Texture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((_293 >> 2u) * 4 + 0))), NULL_SLOT)).Load(int3(uint2(_636, _634), 0u)).y);
                    precise float _22153 = _16434 - heap_Texture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((_279 >> 2u) * 4 + 0))), NULL_SLOT)).Load(int3(uint2(_636, _634), 0u)).x;
                    uint _22156 = 7u & _22152;
                    precise float _22157 = 1.0f / _22153;
                    precise float _22162 = _16418 * _22157;
                    float _22165 = (_16445 || (_22157 == 0.0f)) ? 0.0f : _22162;
                    precise float _22168 = (-0.0f) - _22165;
                    float _22169 = ((1u == (3u & _22152)) || ((2u == _22156) || (1u == (1u & (_22152 >> 6u))))) ? _22168 : _22165;
                    uint _22197;
                    uint _22198;
                    uint _22199;
                    if (_15530)
                    {
                        precise float _22171 = 1.0f / abs(_22169);
                        precise float _22172 = (-0.0f) - _1236;
                        float _22173 = mad(_22172, _22171, 1.0f);
                        bool _22176 = 0.0199999995529651641845703125f > abs(_22173);
                        _22197 = 0u;
                        _22198 = _22176 ? ((_22176 && ((_22176 ? ((_22176 ? ((_22176 && (0.0f > _22169)) ? 4294967295u : 0u) : 4294967295u) + uint(_22176 && (0.0f < _22169))) : 4294967295u) != (_22176 ? ((_22176 ? (_632 ? 4294967295u : 0u) : asuint(_22173)) + uint(_22176 && (0.0f < _619))) : _620))) ? 4294967295u : 0u) : 4294967295u;
                        _22199 = _15314;
                    }
                    else
                    {
                        _22197 = _620;
                        _22198 = _22156;
                        _22199 = _21990;
                    }
                    uint _22932;
                    uint _22933;
                    uint _22934;
                    if (_15530)
                    {
                        _22932 = _22197;
                        _22933 = _22198;
                        _22934 = _22199;
                    }
                    else
                    {
                        uint _22216 = asuint(asfloat(table_lists.Load<uint>((_139 >> 2u) * 4 + 0)));
                        uint _22217 = min(_22216, NULL_SLOT);
                        uint _22226 = asuint(asfloat(view_shifts.Load<uint>((min((min(_22216, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                        uint _22227 = 68u + _22226;
                        float _22234 = asfloat(heap_ByteAddressBuffer(_22217).Load<uint>((min(((_22227 < _22226) ? 68u : _22227), 2147483584u) >> 2u) * 4 + 0));
                        uint _22235 = 72u + _22226;
                        float _22242 = asfloat(heap_ByteAddressBuffer(_22217).Load<uint>((min(((_22235 < _22226) ? 72u : _22235), 2147483584u) >> 2u) * 4 + 0));
                        uint _22243 = 76u + _22226;
                        float _22250 = asfloat(heap_ByteAddressBuffer(_22217).Load<uint>((min(((_22243 < _22226) ? 76u : _22243), 2147483584u) >> 2u) * 4 + 0));
                        uint _22251 = 80u + _22226;
                        float _22258 = asfloat(heap_ByteAddressBuffer(_22217).Load<uint>((min(((_22251 < _22226) ? 80u : _22251), 2147483584u) >> 2u) * 4 + 0));
                        uint _22266 = asuint(asfloat(table_lists.Load<uint>((min(((_105 >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                        uint _22267 = min(_22266, NULL_SLOT);
                        uint _22276 = asuint(asfloat(view_shifts.Load<uint>((min((min(_22266, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                        precise float _22291 = 0.5f + float(_636);
                        precise float _22292 = 0.5f + float(_634);
                        float4 _22293 = heap_Texture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((min((((_105 + 256u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0))), NULL_SLOT)).Load(int3(uint2(_636, _634), 0u));
                        uint _22297 = 272u + _22276;
                        uint _22305 = 276u + _22276;
                        uint _22313 = 280u + _22276;
                        precise float _22321 = _22293.y + _22292;
                        precise float _22322 = _22293.x + _22291;
                        precise float _22323 = 1.0f / _22242;
                        precise float _22324 = _22258 * _22321;
                        bool _22325 = _22258 == 0.0f;
                        float _22328 = (_22325 || (_22321 == 0.0f)) ? 0.0f : _22324;
                        precise float _22329 = _22250 * _22322;
                        bool _22330 = _22250 == 0.0f;
                        float _22333 = (_22330 || (_22322 == 0.0f)) ? 0.0f : _22329;
                        precise float _22334 = 1.0f / _22234;
                        float _22335 = mad(_22242, _22328, -0.5f);
                        float _22336 = mad(_22234, _22333, -0.5f);
                        float _22337 = mad(_22333, 2.0f, -1.0f);
                        float _22342 = frac(_22335);
                        float _22344 = (_22342 >= 1.0f) ? 0.999999940395355224609375f : _22342;
                        float _22345 = frac(_22336);
                        float _22347 = (_22345 >= 1.0f) ? 0.999999940395355224609375f : _22345;
                        bool _22349 = abs(_22337) < 1.0f;
                        precise float _22350 = 1.0f + floor(_22335);
                        precise float _22351 = 1.0f + floor(_22336);
                        precise float _22352 = 1.0f - _22344;
                        precise float _22353 = _22350 * _22323;
                        bool _22354 = _22350 == 0.0f;
                        bool _22355 = _22323 == 0.0f;
                        precise float _22358 = _22351 * _22334;
                        bool _22359 = _22351 == 0.0f;
                        precise float _22363 = 1.0f - _22347;
                        precise float _22364 = _22352 * _22347;
                        bool _22365 = _22352 == 0.0f;
                        bool _22366 = _22347 == 0.0f;
                        float _22368 = (_22365 || _22366) ? 0.0f : _22364;
                        float4 _22372 = heap_Texture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((min((((_105 + 160u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0))), NULL_SLOT)).GatherRed(_61, float2((_22359 || (_22334 == 0.0f)) ? 0.0f : _22358, (_22354 || _22355) ? 0.0f : _22353));
                        uint _22374 = asuint(_22372.x);
                        uint _22376 = asuint(_22372.y);
                        uint _22378 = asuint(_22372.z);
                        uint _22380 = asuint(_22372.w);
                        bool _22382 = abs(mad(_22328, 2.0f, -1.0f)) < 1.0f;
                        precise float _22383 = _22352 * _22363;
                        bool _22384 = _22363 == 0.0f;
                        float _22386 = (_22365 || _22384) ? 0.0f : _22383;
                        precise float _22388 = _22344 * _22347;
                        bool _22389 = _22344 == 0.0f;
                        float _22391 = (_22389 || _22366) ? 0.0f : _22388;
                        precise float _22392 = _22363 * _22344;
                        float _22394 = (_22384 || _22389) ? 0.0f : _22392;
                        float _22396 = float(_22380 & 255u);
                        float _22398 = float(_22378 & 255u);
                        float _22400 = float(_22374 & 255u);
                        float _22402 = float(_22376 & 255u);
                        uint _22404 = (_22378 >> 8u) & 15u;
                        precise float _22405 = 0.0039215688593685626983642578125f * _22396;
                        float _22407 = (_22396 == 0.0f) ? 0.0f : _22405;
                        uint _22409 = (_22374 >> 8u) & 15u;
                        uint _22411 = (_22376 >> 8u) & 15u;
                        precise float _22412 = 0.0039215688593685626983642578125f * _22398;
                        float _22414 = (_22398 == 0.0f) ? 0.0f : _22412;
                        uint _22416 = (_22380 >> 8u) & 15u;
                        precise float _22417 = 0.0039215688593685626983642578125f * _22400;
                        float _22419 = (_22400 == 0.0f) ? 0.0f : _22417;
                        precise float _22420 = 0.0039215688593685626983642578125f * _22402;
                        float _22422 = (_22402 == 0.0f) ? 0.0f : _22420;
                        float _22424 = float(_22404 & 255u);
                        precise float _22425 = _22414 * _22414;
                        float _22427 = (_22414 == 0.0f) ? 0.0f : _22425;
                        precise float _22430 = _22419 * _22419;
                        precise float _22437 = _22407 * _22407;
                        precise float _22440 = _22422 * _22422;
                        uint _22908;
                        uint _22909;
                        uint _22910;
                        uint _22911;
                        if (_22349 ? (!_22382) : true)
                        {
                            _22908 = 1065353216u;
                            _22909 = asuint(_22386);
                            _22910 = 4294967295u;
                            _22911 = _15314;
                        }
                        else
                        {
                            precise float _22457 = _22250 * _22351;
                            precise float _22460 = _22258 * _22350;
                            precise float _22463 = _16410 + _16410;
                            precise float _22465 = _22292 + _22292;
                            precise float _22466 = 1.0f - mad(_22258, _22321, _22328);
                            float _22467 = abs(_22169);
                            precise float _22468 = _22467 * _22463;
                            float _22472 = ((_22467 == 0.0f) || (_22463 == 0.0f)) ? 0.0f : _22468;
                            uint _22481 = asuint(asfloat(table_lists.Load<uint>((_169 >> 2u) * 4 + 0)));
                            bool _22483 = (_22481 >> 31u) != 0u;
                            uint _22486 = _22483 ? (_22481 << 4u) : 0u;
                            uint _22487 = min((_22483 ? HEAP_VIEW_SLOT : _22481), NULL_SLOT);
                            uint _22490 = min(_22486, 2147483584u) >> 2u;
                            float3 _22500 = asfloat(uint3(heap_ByteAddressBuffer(_22487).Load<uint>(_22490 * 4 + 0), heap_ByteAddressBuffer(_22487).Load<uint>((_22490 + 1u) * 4 + 0), heap_ByteAddressBuffer(_22487).Load<uint>((_22490 + 2u) * 4 + 0)));
                            uint _22506 = min((_22486 + 16u), 2147483584u) >> 2u;
                            float3 _22516 = asfloat(uint3(heap_ByteAddressBuffer(_22487).Load<uint>(_22506 * 4 + 0), heap_ByteAddressBuffer(_22487).Load<uint>((_22506 + 1u) * 4 + 0), heap_ByteAddressBuffer(_22487).Load<uint>((_22506 + 2u) * 4 + 0)));
                            uint _22522 = min((_22486 + 32u), 2147483584u) >> 2u;
                            float3 _22532 = asfloat(uint3(heap_ByteAddressBuffer(_22487).Load<uint>(_22522 * 4 + 0), heap_ByteAddressBuffer(_22487).Load<uint>((_22522 + 1u) * 4 + 0), heap_ByteAddressBuffer(_22487).Load<uint>((_22522 + 2u) * 4 + 0)));
                            uint _22538 = min((_22486 + 48u), 2147483584u) >> 2u;
                            float3 _22548 = asfloat(uint3(heap_ByteAddressBuffer(_22487).Load<uint>(_22538 * 4 + 0), heap_ByteAddressBuffer(_22487).Load<uint>((_22538 + 1u) * 4 + 0), heap_ByteAddressBuffer(_22487).Load<uint>((_22538 + 2u) * 4 + 0)));
                            float _22549 = _22548.x;
                            float _22550 = _22548.y;
                            float _22551 = _22548.z;
                            uint _22556 = asuint(asfloat(table_lists.Load<uint>((_139 >> 2u) * 4 + 0)));
                            uint _22557 = min(_22556, NULL_SLOT);
                            uint _22566 = asuint(asfloat(view_shifts.Load<uint>((min((min(_22556, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                            uint _22567 = 16u + _22566;
                            uint _22575 = 20u + _22566;
                            uint _22583 = 24u + _22566;
                            uint _22591 = 28u + _22566;
                            uint _22599 = 32u + _22566;
                            uint _22607 = 36u + _22566;
                            uint _22615 = 40u + _22566;
                            uint _22623 = 44u + _22566;
                            uint _22631 = 48u + _22566;
                            precise float _22639 = _22291 + _22291;
                            precise float _22640 = (-0.0f) - _22465;
                            float _22641 = mad(_22640, _22258, 1.0f);
                            float4 _22646 = heap_Texture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((min((((_105 + 224u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0))), NULL_SLOT)).GatherRed(_61, float2((_22330 || _22359) ? 0.0f : _22457, (_22325 || _22354) ? 0.0f : _22460));
                            precise float _22651 = _22472 * _22323;
                            float _22654 = ((_22472 == 0.0f) || _22355) ? 0.0f : _22651;
                            float _22655 = mad(_22639, _22250, -1.0f);
                            precise float _22666 = ((((1065353216u | _15605) & 2147483647u) == 0u) ? asfloat(1065353216u & _15605) : max(1.0f, asfloat(_15605))) * asfloat((_22349 && (_22382 && (0.0f > _22169))) ? 1077936128u : 1099956224u);
                            float _22672 = mad(_22516.x, _22337, mad(_22516.y, _22466, _22516.z));
                            float _22674 = mad(_22500.x, _22337, mad(_22500.y, _22466, _22500.z));
                            float _22675 = mad(asfloat(heap_ByteAddressBuffer(_22557).Load<uint>((min(((_22591 < _22566) ? 28u : _22591), 2147483584u) >> 2u) * 4 + 0)), _22655, mad(_22641, asfloat(heap_ByteAddressBuffer(_22557).Load<uint>((min(((_22599 < _22566) ? 32u : _22599), 2147483584u) >> 2u) * 4 + 0)), asfloat(heap_ByteAddressBuffer(_22557).Load<uint>((min(((_22607 < _22566) ? 36u : _22607), 2147483584u) >> 2u) * 4 + 0))));
                            float _22676 = mad(_22532.x, _22337, mad(_22532.y, _22466, _22532.z));
                            float _22677 = mad(asfloat(heap_ByteAddressBuffer(_22557).Load<uint>((min(((_22567 < _22566) ? 16u : _22567), 2147483584u) >> 2u) * 4 + 0)), _22655, mad(_22641, asfloat(heap_ByteAddressBuffer(_22557).Load<uint>((min(((_22575 < _22566) ? 20u : _22575), 2147483584u) >> 2u) * 4 + 0)), asfloat(heap_ByteAddressBuffer(_22557).Load<uint>((min(((_22583 < _22566) ? 24u : _22583), 2147483584u) >> 2u) * 4 + 0))));
                            float _22678 = mad(asfloat(heap_ByteAddressBuffer(_22557).Load<uint>((min(((_22615 < _22566) ? 40u : _22615), 2147483584u) >> 2u) * 4 + 0)), _22655, mad(_22641, asfloat(heap_ByteAddressBuffer(_22557).Load<uint>((min(((_22623 < _22566) ? 44u : _22623), 2147483584u) >> 2u) * 4 + 0)), asfloat(heap_ByteAddressBuffer(_22557).Load<uint>((min(((_22631 < _22566) ? 48u : _22631), 2147483584u) >> 2u) * 4 + 0))));
                            precise float _22679 = _22666 * _22654;
                            float _22683 = ((_22666 == 0.0f) || (_22654 == 0.0f)) ? 0.0f : _22679;
                            float _22684 = abs(_22646.z);
                            precise float _22685 = _22672 * _22684;
                            bool _22686 = _22672 == 0.0f;
                            bool _22687 = _22684 == 0.0f;
                            float _22690 = abs(_22646.y);
                            precise float _22691 = _22672 * _22690;
                            bool _22692 = _22690 == 0.0f;
                            float _22695 = abs(_22646.w);
                            precise float _22696 = _22672 * _22695;
                            bool _22697 = _22695 == 0.0f;
                            precise float _22700 = _22674 * _22695;
                            bool _22701 = _22674 == 0.0f;
                            precise float _22704 = _22676 * _22695;
                            bool _22705 = _22676 == 0.0f;
                            precise float _22708 = _22674 * _22684;
                            precise float _22711 = (-0.0f) - ((_22686 || _22687) ? 0.0f : _22685);
                            float _22713 = abs(_22646.x);
                            precise float _22714 = _22672 * _22713;
                            bool _22715 = _22713 == 0.0f;
                            precise float _22718 = _22674 * _22690;
                            precise float _22721 = (-0.0f) - ((_22686 || _22692) ? 0.0f : _22691);
                            precise float _22723 = (-0.0f) - ((_22686 || _22697) ? 0.0f : _22696);
                            precise float _22725 = _22676 * _22684;
                            precise float _22728 = _22676 * _22690;
                            precise float _22731 = (-0.0f) - ((_22686 || _22715) ? 0.0f : _22714);
                            precise float _22733 = (-0.0f) - ((_22701 || _22687) ? 0.0f : _22708);
                            precise float _22735 = _22550 + mad(_22675, _22467, _22711);
                            precise float _22736 = (-0.0f) - ((_22701 || _22692) ? 0.0f : _22718);
                            precise float _22738 = _22674 * _22713;
                            precise float _22741 = _22550 + mad(_22675, _22467, _22721);
                            precise float _22742 = (-0.0f) - ((_22701 || _22697) ? 0.0f : _22700);
                            precise float _22744 = _22550 + mad(_22675, _22467, _22723);
                            precise float _22745 = (-0.0f) - ((_22705 || _22687) ? 0.0f : _22725);
                            precise float _22747 = (-0.0f) - ((_22705 || _22692) ? 0.0f : _22728);
                            precise float _22749 = (-0.0f) - asfloat(heap_ByteAddressBuffer(_22267).Load<uint>((min(((_22305 < _22276) ? 276u : _22305), 2147483584u) >> 2u) * 4 + 0));
                            precise float _22750 = _22749 * _22735;
                            bool _22751 = _22749 == 0.0f;
                            bool _22752 = _22735 == 0.0f;
                            precise float _22755 = _22549 + mad(_22677, _22467, _22733);
                            precise float _22756 = _22735 * _22735;
                            precise float _22758 = _22676 * _22713;
                            precise float _22761 = (-0.0f) - ((_22701 || _22715) ? 0.0f : _22738);
                            precise float _22763 = _22549 + mad(_22677, _22467, _22736);
                            precise float _22764 = _22749 * _22741;
                            bool _22765 = _22741 == 0.0f;
                            precise float _22768 = _22741 * _22741;
                            precise float _22770 = _22550 + mad(_22675, _22467, _22731);
                            precise float _22771 = (-0.0f) - ((_22705 || _22697) ? 0.0f : _22704);
                            precise float _22773 = _22749 * _22744;
                            bool _22774 = _22744 == 0.0f;
                            precise float _22777 = _22549 + mad(_22677, _22467, _22742);
                            precise float _22778 = _22744 * _22744;
                            precise float _22780 = (-0.0f) - ((_22705 || _22715) ? 0.0f : _22758);
                            precise float _22782 = _22549 + mad(_22677, _22467, _22761);
                            precise float _22783 = _22749 * _22770;
                            bool _22784 = _22770 == 0.0f;
                            precise float _22787 = _22551 + mad(_22678, _22467, _22745);
                            precise float _22788 = (-0.0f) - asfloat(heap_ByteAddressBuffer(_22267).Load<uint>((min(((_22297 < _22276) ? 272u : _22297), 2147483584u) >> 2u) * 4 + 0));
                            precise float _22791 = _22770 * _22770;
                            precise float _22793 = _22551 + mad(_22678, _22467, _22747);
                            precise float _22796 = _22551 + mad(_22678, _22467, _22771);
                            precise float _22799 = (-0.0f) - asfloat(heap_ByteAddressBuffer(_22267).Load<uint>((min(((_22313 < _22276) ? 280u : _22313), 2147483584u) >> 2u) * 4 + 0));
                            float _22800 = mad(_22799, _22787, mad(_22788, _22755, (_22751 || _22752) ? 0.0f : _22750));
                            precise float _22802 = _22551 + mad(_22678, _22467, _22780);
                            float _22805 = mad(_22799, _22793, mad(_22788, _22763, (_22751 || _22765) ? 0.0f : _22764));
                            float _22807 = mad(_22799, _22796, mad(_22788, _22777, (_22751 || _22774) ? 0.0f : _22773));
                            float _22809 = mad(_22799, _22802, mad(_22788, _22782, (_22751 || _22784) ? 0.0f : _22783));
                            precise float _22811 = (-0.0f) - _22800;
                            precise float _22813 = (-0.0f) - _22805;
                            precise float _22815 = (-0.0f) - _22807;
                            precise float _22817 = (-0.0f) - _22809;
                            float _22835 = asfloat((_22349 && (_22382 && ((0u != _22411) && (sqrt(mad(_22813, _22805, mad(_22793, _22793, mad(_22763, _22763, _22765 ? 0.0f : _22768)))) < _22683)))) ? 1065353216u : 0u);
                            precise float _22836 = _22391 * _22835;
                            float _22840 = ((_22391 == 0.0f) || (_22835 == 0.0f)) ? 0.0f : _22836;
                            float _22845 = asfloat((_22349 && (_22382 && ((0u != _22404) && (sqrt(mad(_22811, _22800, mad(_22787, _22787, mad(_22755, _22755, _22752 ? 0.0f : _22756)))) < _22683)))) ? 1065353216u : 0u);
                            precise float _22846 = _22368 * _22845;
                            float _22850 = ((_22368 == 0.0f) || (_22845 == 0.0f)) ? 0.0f : _22846;
                            float _22855 = asfloat((_22349 && (_22382 && ((0u != _22416) && (sqrt(mad(_22815, _22807, mad(_22796, _22796, mad(_22777, _22777, _22774 ? 0.0f : _22778)))) < _22683)))) ? 1065353216u : 0u);
                            precise float _22856 = _22386 * _22855;
                            float _22860 = ((_22386 == 0.0f) || (_22855 == 0.0f)) ? 0.0f : _22856;
                            float _22862 = asfloat((_22349 && (_22382 && ((0u != _22409) && (sqrt(mad(_22817, _22809, mad(_22802, _22802, mad(_22782, _22782, _22784 ? 0.0f : _22791)))) < _22683)))) ? 1065353216u : 0u);
                            precise float _22864 = _22394 * _22862;
                            float _22868 = ((_22394 == 0.0f) || (_22862 == 0.0f)) ? 0.0f : _22864;
                            precise float _22870 = mad(_22386, _22855, _22850) + mad(_22394, _22862, _22840);
                            uint _48293;
                            uint _48294;
                            uint _48295;
                            uint _48296;
                            if (9.9999997473787516355514526367188e-05f < _22870)
                            {
                                precise float _22872 = 1.0f / _22870;
                                precise float _22873 = _22872 * _22850;
                                bool _22874 = _22872 == 0.0f;
                                float _22877 = (_22874 || (_22850 == 0.0f)) ? 0.0f : _22873;
                                precise float _22878 = _22872 * _22860;
                                float _22881 = (_22874 || (_22860 == 0.0f)) ? 0.0f : _22878;
                                precise float _22882 = _22872 * _22840;
                                float _22885 = (_22874 || (_22840 == 0.0f)) ? 0.0f : _22882;
                                precise float _22886 = _22872 * _22868;
                                float _22889 = (_22874 || (_22868 == 0.0f)) ? 0.0f : _22886;
                                precise float _22891 = _22424 * _22877;
                                bool _22893 = _22877 == 0.0f;
                                precise float _22896 = _22427 * _22877;
                                _48293 = asuint(mad(float(_22409 & 255u), _22889, mad(float(_22411 & 255u), _22885, mad(float(_22416 & 255u), _22881, ((_22424 == 0.0f) || _22893) ? 0.0f : _22891))));
                                _48294 = asuint(_22889);
                                _48295 = 0u;
                                _48296 = asuint(mad((_22419 == 0.0f) ? 0.0f : _22430, _22889, mad((_22422 == 0.0f) ? 0.0f : _22440, _22885, mad((_22407 == 0.0f) ? 0.0f : _22437, _22881, ((_22427 == 0.0f) || _22893) ? 0.0f : _22896))));
                            }
                            else
                            {
                                _48293 = 1065353216u;
                                _48294 = asuint(_22868);
                                _48295 = 4294967295u;
                                _48296 = _15314;
                            }
                            _22908 = _48293;
                            _22909 = _48294;
                            _22910 = _48295;
                            _22911 = _48296;
                        }
                        bool _22912 = 4294967295u == _22910;
                        precise float _22915 = 1.0f / abs(_22169);
                        precise float _22918 = (-0.0f) - _1236;
                        _22932 = _22908;
                        _22933 = (0u != (_22912 ? ((_22912 && (abs(asfloat(_22912 ? asuint(mad(_22918, asfloat(_22912 ? asuint(_22915) : _22909), 1.0f)) : _22909)) >= asfloat(_15603))) ? uint(_22912) : 0u) : 0u)) ? 4294967295u : 0u;
                        _22934 = _22911;
                    }
                    uint _23024;
                    uint _23025;
                    if (4294967295u == _22933)
                    {
                        precise float _22938 = 1.0f / abs(asfloat(_15577));
                        float _22939 = asfloat(_15580);
                        precise float _22940 = 0.25f * _22939;
                        bool _22941 = _22939 == 0.0f;
                        precise float _22943 = 1.0f / _1236;
                        float _22944 = asfloat(_15314);
                        precise float _22948 = 1.0f / abs(asfloat(_15565));
                        precise float _22950 = (-0.0f) - abs(_22169);
                        float _22952 = asfloat(_15583);
                        precise float _22956 = 1.0f / abs(asfloat(_15548));
                        bool _22959 = 0.02500000037252902984619140625f > abs(mad(_22950, _22938, 1.0f));
                        float _22960 = asfloat(_15544);
                        bool _22965 = 0.02500000037252902984619140625f > abs(mad(_22950, _22943, 1.0f));
                        bool _22968 = 0.02500000037252902984619140625f > abs(mad(_22950, _22948, 1.0f));
                        bool _22972 = 0.02500000037252902984619140625f > abs(mad(_22950, _22956, 1.0f));
                        uint _48291;
                        uint _48292;
                        if (_22959 ? false : (_22965 ? false : (_22968 ? false : (!_22972))))
                        {
                            _48291 = 0u;
                            _48292 = asuint(mad(0.25f, _22960, mad(0.25f, _22952, mad(0.25f, _22944, _22941 ? 0.0f : _22940))));
                        }
                        else
                        {
                            float _22979 = asfloat(_22965 ? 1065353216u : 0u);
                            float _22980 = asfloat(_22959 ? 1065353216u : 0u);
                            precise float _22981 = _22979 + _22980;
                            float _22982 = asfloat(_22972 ? 1065353216u : 0u);
                            float _22983 = asfloat(_22968 ? 1065353216u : 0u);
                            precise float _22984 = _22982 + _22983;
                            precise float _22985 = _22981 + _22984;
                            precise float _22986 = 1.0f / _22985;
                            precise float _22987 = _22986 * _22980;
                            bool _22988 = _22986 == 0.0f;
                            float _22991 = (_22988 || (_22980 == 0.0f)) ? 0.0f : _22987;
                            precise float _22992 = _22986 * _22979;
                            float _22995 = (_22988 || (_22979 == 0.0f)) ? 0.0f : _22992;
                            precise float _22996 = _22986 * _22983;
                            float _22999 = (_22988 || (_22983 == 0.0f)) ? 0.0f : _22996;
                            precise float _23000 = _22986 * _22982;
                            float _23003 = (_22988 || (_22982 == 0.0f)) ? 0.0f : _23000;
                            precise float _23004 = _22939 * _22991;
                            bool _23005 = _22991 == 0.0f;
                            float _23008 = asfloat(_15590);
                            precise float _23009 = _23008 * _22991;
                            _48291 = asuint(mad(asfloat(_15581), _23003, mad(asfloat(_15584), _22999, mad(asfloat(_15571), _22995, ((_23008 == 0.0f) || _23005) ? 0.0f : _23009))));
                            _48292 = asuint(mad(_22960, _23003, mad(_22952, _22999, mad(_22944, _22995, (_22941 || _23005) ? 0.0f : _23004))));
                        }
                        _23024 = _48291;
                        _23025 = _48292;
                    }
                    else
                    {
                        _23024 = _22932;
                        _23025 = _22934;
                    }
                    uint _23028 = (0.000244140625f <= asfloat(_23025)) ? _23025 : 0u;
                    float _23034 = asfloat(_23028);
                    uint _23049;
                    uint _23050;
                    uint _23051;
                    if (countbits(WaveActiveBallot(!(asfloat(WaveReadLaneAt(_23028, firstbitlow(WaveActiveBallot(true).x))) == _23034)).x) != 0u)
                    {
                        _23049 = 0u;
                        _23050 = 0u;
                        _23051 = 0u;
                    }
                    else
                    {
                        _23049 = _22106;
                        _23050 = ((0u != _22107) && (0.0f == _23034)) ? 128u : 0u;
                        _23051 = ((0u != _22108) && (1.0f == _23034)) ? 32u : 0u;
                    }
                    precise float _23054 = 0.5f + asfloat(_23024);
                    uint _23063 = uint(_23054);
                    heap_RWTexture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((_16300 >> 2u) * 4 + 0))), NULL_SLOT))[uint2(_636, _634)] = asfloat((((15u < _23063) ? 15u : _23063) << 8u) | uint(mad(255.0f, sqrt(_23034), 0.5f))).xxxx;
                    uint _23090;
                    if (_15530)
                    {
                        _23090 = 0u;
                    }
                    else
                    {
                        bool _23077 = !(!(0.0f <= _15345));
                        uint _48290;
                        if (countbits(WaveActiveBallot(_23077).x) != 0u)
                        {
                            _48290 = (((countbits(WaveActiveBallot(_15321 ? false : _23077).x) != 0u) ? 0u : 1u) != 0u) ? 16u : 0u;
                        }
                        else
                        {
                            _48290 = 0u;
                        }
                        _23090 = _48290;
                    }
                    bool _23112 = _23049 != 0u;
                    heap_RWTexture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((_114 >> 2u) * 4 + 0))), NULL_SLOT))[uint2(_131, _134)] = asfloat(((_23050 | (_15530 ? 2u : 0u)) | _23051) | _23090).xxxx;
                    float _23116 = asfloat(_16357);
                    precise float _23117 = 0.02083333395421504974365234375f * _23116;
                    float _23124 = asfloat(_23112 ? 0u : asuint((_23116 == 0.0f) ? 0.0f : _23117));
                    heap_RWTexture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((min((((_105 + 288u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0))), NULL_SLOT))[uint2(_131, _134)] = float4(_23124, asfloat(_23112 ? 0u : 1065353216u), _23124, _23124);
                    _48286 = _19148;
                    _48288 = _19149;
                    _48955 = true;
                }
                else
                {
                    _48286 = _189;
                    _48288 = _189;
                    _48955 = false;
                }
                _48287 = _48286;
                _48289 = _48288;
                _48936 = _48935;
                _48956 = _48955;
            }
            _23130 = _48287;
            _23131 = _48289;
            _48937 = _48936;
            _47483 = _48956;
        }
        else
        {
            _23130 = 0u;
            _23131 = 0u;
            _48937 = false;
            _47483 = true;
        }
        bool _47481;
        if (_47483)
        {
            bool _48954;
            if (_372)
            {
                _48954 = _48937;
            }
            else
            {
                uint _23153 = ((7u & (6u + _228)) << 3u) + 78224u;
                uint _23154 = ((7u & (4294967295u + _228)) << 3u) + 78224u;
                uint _23155 = ((7u & (4u + _228)) << 3u) + 78224u;
                uint _23156 = ((7u & (1u + _228)) << 3u) + 78224u;
                uint _23157 = ((7u & (3u + _228)) << 3u) + 78224u;
                uint _23158 = ((7u & (5u + _228)) << 3u) + 78224u;
                uint _23159 = ((7u & (2u + _228)) << 3u) + 78224u;
                uint _23161 = (_23156 - 78224u) >> 2u;
                uint _23165 = _72[(_23161 > 59u) ? 59u : _23161];
                uint _23168 = ((_23156 + 4u) - 78224u) >> 2u;
                uint _23172 = _72[(_23168 > 59u) ? 59u : _23168];
                uint _23174 = (_23159 - 78224u) >> 2u;
                uint _23178 = _72[(_23174 > 59u) ? 59u : _23174];
                uint _23181 = ((_23159 + 4u) - 78224u) >> 2u;
                uint _23185 = _72[(_23181 > 59u) ? 59u : _23181];
                uint _23187 = (_23157 - 78224u) >> 2u;
                uint _23191 = _72[(_23187 > 59u) ? 59u : _23187];
                uint _23194 = ((_23157 + 4u) - 78224u) >> 2u;
                uint _23198 = _72[(_23194 > 59u) ? 59u : _23194];
                uint _23203 = asuint(asfloat(table_lists.Load<uint>((_169 >> 2u) * 4 + 0)));
                bool _23205 = (_23203 >> 31u) != 0u;
                uint _23209 = min((_23205 ? HEAP_VIEW_SLOT : _23203), NULL_SLOT);
                float _23216 = asfloat(heap_ByteAddressBuffer(_23209).Load<uint>((min(((_23205 ? (_23203 << 4u) : 0u) + 208u), 2147483584u) >> 2u) * 4 + 0));
                uint _23218 = (_23155 - 78224u) >> 2u;
                uint _23222 = _72[(_23218 > 59u) ? 59u : _23218];
                uint _23225 = ((_23155 + 4u) - 78224u) >> 2u;
                uint _23229 = _72[(_23225 > 59u) ? 59u : _23225];
                uint _23231 = (_23158 - 78224u) >> 2u;
                uint _23235 = _72[(_23231 > 59u) ? 59u : _23231];
                uint _23238 = ((_23158 + 4u) - 78224u) >> 2u;
                uint _23242 = _72[(_23238 > 59u) ? 59u : _23238];
                uint _23244 = (_23153 - 78224u) >> 2u;
                uint _23248 = _72[(_23244 > 59u) ? 59u : _23244];
                uint _23251 = ((_23153 + 4u) - 78224u) >> 2u;
                uint _23255 = _72[(_23251 > 59u) ? 59u : _23251];
                uint _23257 = (_23154 - 78224u) >> 2u;
                uint _23261 = _72[(_23257 > 59u) ? 59u : _23257];
                uint _23264 = ((_23154 + 4u) - 78224u) >> 2u;
                uint _23268 = _72[(_23264 > 59u) ? 59u : _23264];
                float _23270 = abs(_370);
                precise float _23271 = _23270 + _23270;
                bool _23272 = 0.0f > _370;
                uint _23273 = 2147483647u & _371;
                precise float _23276 = _23216 * _23271;
                bool _23278 = _23271 == 0.0f;
                float _23280 = ((_23216 == 0.0f) || _23278) ? 0.0f : _23276;
                uint _23281 = _23185 + _158;
                uint _23282 = _23198 + _158;
                uint _23283 = _23178 + _157;
                uint _23284 = _23222 + _157;
                uint _23285 = _23235 + _157;
                uint _23286 = _23255 + _158;
                uint _23287 = _23268 + _158;
                uint _23288 = _23261 + _157;
                uint _23289 = _23248 + _157;
                uint _23290 = _23191 + _157;
                uint _23291 = _23242 + _158;
                uint _23292 = _23229 + _158;
                uint _23293 = _23172 + _158;
                uint _23294 = _23165 + _157;
                uint _23647;
                if (_23272)
                {
                    float4 _23307 = heap_Texture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((min((((_105 + 256u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0))), NULL_SLOT)).Load(int3(uint2(_249, _250), 0u));
                    float _23311 = mad(_214, _23307.x, _256);
                    uint _23312 = asuint(_23311);
                    float _23313 = mad(_223, _23307.y, _257);
                    uint _23314 = asuint(_23313);
                    float _23315 = mad(_23311, 2.0f, -1.0f);
                    bool _23318 = abs(_23315) < 1.0f;
                    bool _23320 = abs(mad(_23313, 2.0f, -1.0f)) < 1.0f;
                    precise float _23321 = _23313 + _23313;
                    uint _23640;
                    if (_23318 ? (!_23320) : true)
                    {
                        _23640 = 0u;
                    }
                    else
                    {
                        uint _23331 = asuint(asfloat(table_lists.Load<uint>((min(((_105 >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                        uint _23332 = min(_23331, NULL_SLOT);
                        uint _23341 = asuint(asfloat(view_shifts.Load<uint>((min((min(_23331, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                        precise float _23354 = 1.0f - _23321;
                        float _23355 = mad(_257, -2.0f, 1.0f);
                        uint _23358 = WaveGetLaneIndex() & 4294967292u;
                        float _23367 = asfloat(QuadReadLaneAt(_23312, 0u));
                        float _23368 = asfloat(QuadReadLaneAt(_23314, 0u));
                        precise float _23373 = asfloat(QuadReadLaneAt(_23312, 1u)) - _23367;
                        precise float _23374 = asfloat(QuadReadLaneAt(_23312, 2u)) - _23367;
                        precise float _23375 = asfloat(QuadReadLaneAt(_23314, 1u)) - _23368;
                        precise float _23376 = asfloat(QuadReadLaneAt(_23314, 2u)) - _23368;
                        uint _23387 = asuint(asfloat(table_lists.Load<uint>((_169 >> 2u) * 4 + 0)));
                        bool _23389 = (_23387 >> 31u) != 0u;
                        uint _23392 = _23389 ? (_23387 << 4u) : 0u;
                        uint _23393 = min((_23389 ? HEAP_VIEW_SLOT : _23387), NULL_SLOT);
                        uint _23396 = min(_23392, 2147483584u) >> 2u;
                        float3 _23406 = asfloat(uint3(heap_ByteAddressBuffer(_23393).Load<uint>(_23396 * 4 + 0), heap_ByteAddressBuffer(_23393).Load<uint>((_23396 + 1u) * 4 + 0), heap_ByteAddressBuffer(_23393).Load<uint>((_23396 + 2u) * 4 + 0)));
                        uint _23412 = min((_23392 + 16u), 2147483584u) >> 2u;
                        float3 _23422 = asfloat(uint3(heap_ByteAddressBuffer(_23393).Load<uint>(_23412 * 4 + 0), heap_ByteAddressBuffer(_23393).Load<uint>((_23412 + 1u) * 4 + 0), heap_ByteAddressBuffer(_23393).Load<uint>((_23412 + 2u) * 4 + 0)));
                        uint _23428 = min((_23392 + 32u), 2147483584u) >> 2u;
                        float3 _23438 = asfloat(uint3(heap_ByteAddressBuffer(_23393).Load<uint>(_23428 * 4 + 0), heap_ByteAddressBuffer(_23393).Load<uint>((_23428 + 1u) * 4 + 0), heap_ByteAddressBuffer(_23393).Load<uint>((_23428 + 2u) * 4 + 0)));
                        uint _23444 = min((_23392 + 48u), 2147483584u) >> 2u;
                        float3 _23454 = asfloat(uint3(heap_ByteAddressBuffer(_23393).Load<uint>(_23444 * 4 + 0), heap_ByteAddressBuffer(_23393).Load<uint>((_23444 + 1u) * 4 + 0), heap_ByteAddressBuffer(_23393).Load<uint>((_23444 + 2u) * 4 + 0)));
                        uint _23462 = asuint(asfloat(table_lists.Load<uint>((_139 >> 2u) * 4 + 0)));
                        uint _23463 = min(_23462, NULL_SLOT);
                        uint _23472 = asuint(asfloat(view_shifts.Load<uint>((min((min(_23462, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                        uint _23473 = 16u + _23472;
                        uint _23481 = 20u + _23472;
                        uint _23489 = 24u + _23472;
                        uint _23497 = 28u + _23472;
                        uint _23505 = 32u + _23472;
                        uint _23513 = 36u + _23472;
                        uint _23521 = 40u + _23472;
                        uint _23529 = 44u + _23472;
                        uint _23537 = 48u + _23472;
                        float _23545 = mad(_256, 2.0f, -1.0f);
                        float _23551 = mad(_23422.x, _23315, mad(_23422.y, _23354, _23422.z));
                        uint _23552 = 272u + _23341;
                        uint _23560 = 276u + _23341;
                        float _23567 = asfloat(heap_ByteAddressBuffer(_23332).Load<uint>((min(((_23560 < _23341) ? 276u : _23560), 2147483584u) >> 2u) * 4 + 0));
                        uint _23568 = 280u + _23341;
                        float _23576 = mad(_23406.x, _23315, mad(_23406.y, _23354, _23406.z));
                        float _23580 = mad(_23438.x, _23315, mad(_23438.y, _23354, _23438.z));
                        float _23582 = abs(heap_Texture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((min((((_105 + 224u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0))), NULL_SLOT)).SampleGrad(_61, float2(_23311, _23313), float2(_23373, _23375), float2(_23374, _23376)).x);
                        precise float _23583 = _23551 * _23582;
                        bool _23585 = _23582 == 0.0f;
                        precise float _23588 = _23576 * _23582;
                        precise float _23592 = _23580 * _23582;
                        float _23596 = asfloat(_23273);
                        precise float _23597 = (-0.0f) - (((_23551 == 0.0f) || _23585) ? 0.0f : _23583);
                        precise float _23599 = (-0.0f) - (((_23576 == 0.0f) || _23585) ? 0.0f : _23588);
                        precise float _23601 = (-0.0f) - (((_23580 == 0.0f) || _23585) ? 0.0f : _23592);
                        precise float _23603 = _23454.y + mad(mad(asfloat(heap_ByteAddressBuffer(_23463).Load<uint>((min(((_23497 < _23472) ? 28u : _23497), 2147483584u) >> 2u) * 4 + 0)), _23545, mad(_23355, asfloat(heap_ByteAddressBuffer(_23463).Load<uint>((min(((_23505 < _23472) ? 32u : _23505), 2147483584u) >> 2u) * 4 + 0)), asfloat(heap_ByteAddressBuffer(_23463).Load<uint>((min(((_23513 < _23472) ? 36u : _23513), 2147483584u) >> 2u) * 4 + 0)))), _23596, _23597);
                        precise float _23604 = _23454.x + mad(mad(asfloat(heap_ByteAddressBuffer(_23463).Load<uint>((min(((_23473 < _23472) ? 16u : _23473), 2147483584u) >> 2u) * 4 + 0)), _23545, mad(_23355, asfloat(heap_ByteAddressBuffer(_23463).Load<uint>((min(((_23481 < _23472) ? 20u : _23481), 2147483584u) >> 2u) * 4 + 0)), asfloat(heap_ByteAddressBuffer(_23463).Load<uint>((min(((_23489 < _23472) ? 24u : _23489), 2147483584u) >> 2u) * 4 + 0)))), _23596, _23599);
                        precise float _23605 = _23454.z + mad(mad(asfloat(heap_ByteAddressBuffer(_23463).Load<uint>((min(((_23521 < _23472) ? 40u : _23521), 2147483584u) >> 2u) * 4 + 0)), _23545, mad(_23355, asfloat(heap_ByteAddressBuffer(_23463).Load<uint>((min(((_23529 < _23472) ? 44u : _23529), 2147483584u) >> 2u) * 4 + 0)), asfloat(heap_ByteAddressBuffer(_23463).Load<uint>((min(((_23537 < _23472) ? 48u : _23537), 2147483584u) >> 2u) * 4 + 0)))), _23596, _23601);
                        precise float _23606 = 1.0f / _205;
                        precise float _23607 = _23567 * _23603;
                        bool _23609 = _23603 == 0.0f;
                        precise float _23612 = _23603 * _23603;
                        precise float _23614 = (-0.0f) - asfloat(heap_ByteAddressBuffer(_23332).Load<uint>((min(((_23552 < _23341) ? 272u : _23552), 2147483584u) >> 2u) * 4 + 0));
                        precise float _23615 = (-0.0f) - (((_23567 == 0.0f) || _23609) ? 0.0f : _23607);
                        precise float _23618 = (-0.0f) - _23605;
                        float _23619 = mad(_23618, asfloat(heap_ByteAddressBuffer(_23332).Load<uint>((min(((_23568 < _23341) ? 280u : _23568), 2147483584u) >> 2u) * 4 + 0)), mad(_23604, _23614, _23615));
                        precise float _23621 = _324 * _23271;
                        float _23624 = ((_324 == 0.0f) || _23278) ? 0.0f : _23621;
                        precise float _23625 = (-0.0f) - _23619;
                        precise float _23627 = _23624 * _23606;
                        float _23631 = ((_23624 == 0.0f) || (_23606 == 0.0f)) ? 0.0f : _23627;
                        precise float _23633 = 3.0f * _23631;
                        _23640 = (_23318 && (_23320 && (sqrt(mad(_23625, _23619, mad(_23605, _23605, mad(_23604, _23604, _23609 ? 0.0f : _23612)))) > ((_23631 == 0.0f) ? 0.0f : _23633)))) ? 4294967295u : 0u;
                    }
                    _23647 = uint(countbits(WaveActiveBallot(4294967295u == _23640).x) > 16u);
                }
                else
                {
                    _23647 = 0u;
                }
                uint _23651 = min((((_164 + 1664u) >> 5u) << 2u), 2147483584u);
                uint _23663 = min((((_164 + 320u) >> 5u) << 2u), 2147483584u);
                uint _23668 = asuint(asfloat(table_lists.Load<uint>((_23663 >> 2u) * 4 + 0)));
                uint _23669 = min(_23668, NULL_SLOT);
                uint _23678 = asuint(asfloat(view_shifts.Load<uint>((min((min(_23668, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                uint _23695 = asuint(asfloat(table_lists.Load<uint>((_139 >> 2u) * 4 + 0)));
                uint _23696 = min(_23695, NULL_SLOT);
                uint _23705 = asuint(asfloat(view_shifts.Load<uint>((min((min(_23695, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                uint _23706 = 16u + _23705;
                uint _23714 = 20u + _23705;
                uint _23722 = 24u + _23705;
                uint _23730 = 28u + _23705;
                uint _23738 = 32u + _23705;
                uint _23746 = 36u + _23705;
                uint _23754 = 40u + _23705;
                float _23761 = asfloat(heap_ByteAddressBuffer(_23696).Load<uint>((min(((_23754 < _23705) ? 40u : _23754), 2147483584u) >> 2u) * 4 + 0));
                uint _23762 = 44u + _23705;
                float _23769 = asfloat(heap_ByteAddressBuffer(_23696).Load<uint>((min(((_23762 < _23705) ? 44u : _23762), 2147483584u) >> 2u) * 4 + 0));
                uint _23770 = 48u + _23705;
                float _23777 = asfloat(heap_ByteAddressBuffer(_23696).Load<uint>((min(((_23770 < _23705) ? 48u : _23770), 2147483584u) >> 2u) * 4 + 0));
                float _23778 = mad(_257, -2.0f, 1.0f);
                float _23779 = mad(_256, 2.0f, -1.0f);
                uint _23788 = asuint(asfloat(table_lists.Load<uint>((min((((_105 + 416u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                bool _23790 = (_23788 >> 31u) != 0u;
                uint _23793 = _23790 ? (_23788 << 4u) : 0u;
                uint _23794 = min((_23790 ? HEAP_VIEW_SLOT : _23788), NULL_SLOT);
                float3 _23802 = asfloat(uint3(_189, _189, heap_ByteAddressBuffer(_23794).Load<uint>(((min(_23793, 2147483584u) >> 2u) + 2u) * 4 + 0)));
                float _23803 = _23802.z;
                float4 _23804 = heap_Texture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((_23651 >> 2u) * 4 + 0))), NULL_SLOT)).Load(int3(uint2(_249, _250), 0u));
                float _23806 = _23804.y;
                float _23807 = _23804.z;
                float _23808 = _23804.w;
                float3 _23816 = asfloat(uint3(_189, _189, heap_ByteAddressBuffer(_23794).Load<uint>(((min((_23793 + 16u), 2147483584u) >> 2u) + 2u) * 4 + 0)));
                float _23817 = _23816.z;
                float4 _23818 = heap_Texture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((min((((_164 + 1376u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0))), NULL_SLOT)).Load(int3(uint2(_249, _250), 0u));
                float _23820 = _23818.x;
                uint _23821 = asuint(_23820);
                float _23822 = _23818.z;
                float _23823 = _23818.w;
                float3 _23831 = asfloat(uint3(_189, _189, heap_ByteAddressBuffer(_23794).Load<uint>(((min((_23793 + 32u), 2147483584u) >> 2u) + 2u) * 4 + 0)));
                float _23832 = _23831.z;
                float _23835 = mad(asfloat(heap_ByteAddressBuffer(_23696).Load<uint>((min(((_23706 < _23705) ? 16u : _23706), 2147483584u) >> 2u) * 4 + 0)), _23779, mad(asfloat(heap_ByteAddressBuffer(_23696).Load<uint>((min(((_23714 < _23705) ? 20u : _23714), 2147483584u) >> 2u) * 4 + 0)), _23778, asfloat(heap_ByteAddressBuffer(_23696).Load<uint>((min(((_23722 < _23705) ? 24u : _23722), 2147483584u) >> 2u) * 4 + 0))));
                float _23836 = mad(_23761, _23779, mad(_23769, _23778, _23777));
                float _23837 = asfloat(_23273);
                precise float _23838 = _23835 * _23837;
                bool _23839 = _23835 == 0.0f;
                bool _23840 = _23837 == 0.0f;
                float _23842 = (_23839 || _23840) ? 0.0f : _23838;
                precise float _23843 = _23836 * _23837;
                bool _23844 = _23836 == 0.0f;
                float _23846 = (_23844 || _23840) ? 0.0f : _23843;
                precise float _23847 = 255.0f * _23806;
                precise float _23850 = 255.0f * _23807;
                precise float _23853 = 255.0f * _23808;
                float _23856 = mad(_23820, 2.0f, -1.0f);
                float _23860 = abs(_23856);
                precise float _23861 = 2.879520893096923828125f * _23860;
                float _23863 = (_23860 == 0.0f) ? 0.0f : _23861;
                uint _23865 = (uint((_23807 == 0.0f) ? 0.0f : _23850) << 8u) | uint((_23806 == 0.0f) ? 0.0f : _23847);
                float _23873 = mad(0.0004884005174972116947174072265625f, float(4095u & _23865), -1.0f);
                float _23874 = mad(0.0004884005174972116947174072265625f, float((((uint((_23808 == 0.0f) ? 0.0f : _23853) << 16u) | _23865) >> 12u) & 4095u), -1.0f);
                precise float _23876 = 1.0f - abs(_23873);
                precise float _23879 = _23876 - abs(_23874);
                precise float _23881 = (-0.0f) - _23879;
                float _23887 = clamp(((asuint(_23881) & 2147483647u) == 0u) ? _23881 : max(_23881, _23881), 0.0f, 1.0f);
                precise float _23888 = (-0.0f) - _23887;
                float _23889 = (0.0f <= _23874) ? _23888 : _23887;
                precise float _23892 = _23889 + _23874;
                uint _23893 = asuint(_23892);
                uint _23895 = 308u + _23678;
                float _23902 = asfloat(heap_ByteAddressBuffer(_23669).Load<uint>((min(((_23895 < _23678) ? 308u : _23895), 2147483584u) >> 2u) * 4 + 0));
                precise float _23903 = ((0.0f <= _23873) ? _23888 : _23887) + _23873;
                precise float _23904 = _23892 * _23892;
                bool _23905 = _23892 == 0.0f;
                float _23909 = mad(asfloat(heap_ByteAddressBuffer(_23696).Load<uint>((min(((_23730 < _23705) ? 28u : _23730), 2147483584u) >> 2u) * 4 + 0)), _23779, mad(asfloat(heap_ByteAddressBuffer(_23696).Load<uint>((min(((_23738 < _23705) ? 32u : _23738), 2147483584u) >> 2u) * 4 + 0)), _23778, asfloat(heap_ByteAddressBuffer(_23696).Load<uint>((min(((_23746 < _23705) ? 36u : _23746), 2147483584u) >> 2u) * 4 + 0))));
                precise float _23911 = _23909 * _23837;
                bool _23912 = _23909 == 0.0f;
                float _23914 = (_23912 || _23840) ? 0.0f : _23911;
                float _23915 = rsqrt(mad(_23879, _23879, mad(_23903, _23903, _23905 ? 0.0f : _23904)));
                precise float _23917 = _23863 * _23856;
                float _23921 = ((_23863 == 0.0f) || (_23856 == 0.0f)) ? 0.0f : _23917;
                precise float _23922 = _23902 * _23921;
                bool _23923 = _23902 == 0.0f;
                float _23926 = (_23923 || (_23921 == 0.0f)) ? 0.0f : _23922;
                precise float _23927 = _23903 * _23915;
                bool _23929 = _23915 == 0.0f;
                float _23931 = ((_23903 == 0.0f) || _23929) ? 0.0f : _23927;
                uint _23932 = asuint(_23931);
                precise float _23933 = _23892 * _23915;
                float _23935 = (_23905 || _23929) ? 0.0f : _23933;
                uint _23936 = asuint(_23935);
                precise float _23937 = _23915 * _23879;
                float _23940 = (_23929 || (_23879 == 0.0f)) ? 0.0f : _23937;
                uint _23941 = asuint(_23940);
                bool _23942 = !_23272;
                precise float _23943 = _23935 * _23909;
                bool _23944 = _23935 == 0.0f;
                precise float _23949 = _23902 * 0.5f;
                uint _23952 = _23942 ? asuint(_23923 ? 0.0f : _23949) : asuint(_23879);
                precise float _23953 = _23902 * (-0.5f);
                uint _23956 = _23942 ? asuint(_23923 ? 0.0f : _23953) : asuint(_23889);
                precise float _23957 = (-0.0f) - _23835;
                precise float _23959 = (-0.0f) - asfloat(_23942 ? asuint((_23944 || _23912) ? 0.0f : _23943) : _23893);
                float _23963 = abs(_23926);
                float _23964 = asfloat(_23952);
                uint _23967 = asuint(_23963) | _23952;
                precise float _23974 = (-0.0f) - _23940;
                float _23979 = asfloat(_23942 ? asuint(mad(_23974, _23836, asfloat(_23942 ? asuint(mad(_23931, _23957, _23959)) : _23893))) : _23893);
                precise float _23980 = _23979 * _23926;
                uint _23986 = _23942 ? asuint(((_23979 == 0.0f) || (_23926 == 0.0f)) ? 0.0f : _23980) : _23893;
                float _23987 = asfloat(_23986);
                float _23988 = asfloat(_23956);
                float _23989 = min(_23987, _23988);
                float _24006 = abs(asfloat(_23942 ? asuint(((((_23986 & 2147483647u) > 2139095040u) || ((_23956 & 2147483647u) > 2139095040u)) || ((_23952 & 2147483647u) > 2139095040u)) ? min(_23989, _23964) : max(_23989, min(max(_23987, _23988), _23964))) : _23893));
                precise float _24007 = 1.5f * _24006;
                uint _24025 = asuint(asfloat(table_lists.Load<uint>((min((((_164 + 288u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                uint _24026 = min(_24025, NULL_SLOT);
                uint _24035 = asuint(asfloat(view_shifts.Load<uint>((min((min(_24025, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                uint _24038 = min((_23793 + 528u), 2147483584u) >> 2u;
                float4 _24051 = asfloat(uint4(heap_ByteAddressBuffer(_23794).Load<uint>(_24038 * 4 + 0), heap_ByteAddressBuffer(_23794).Load<uint>((_24038 + 1u) * 4 + 0), heap_ByteAddressBuffer(_23794).Load<uint>((_24038 + 2u) * 4 + 0), heap_ByteAddressBuffer(_23794).Load<uint>((_24038 + 3u) * 4 + 0)));
                float _24052 = _24051.x;
                uint _24058 = min((_23793 + 544u), 2147483584u) >> 2u;
                float4 _24071 = asfloat(uint4(heap_ByteAddressBuffer(_23794).Load<uint>(_24058 * 4 + 0), heap_ByteAddressBuffer(_23794).Load<uint>((_24058 + 1u) * 4 + 0), heap_ByteAddressBuffer(_23794).Load<uint>((_24058 + 2u) * 4 + 0), heap_ByteAddressBuffer(_23794).Load<uint>((_24058 + 3u) * 4 + 0)));
                float _24072 = _24071.x;
                uint _24078 = min((_23793 + 560u), 2147483584u) >> 2u;
                float4 _24091 = asfloat(uint4(heap_ByteAddressBuffer(_23794).Load<uint>(_24078 * 4 + 0), heap_ByteAddressBuffer(_23794).Load<uint>((_24078 + 1u) * 4 + 0), heap_ByteAddressBuffer(_23794).Load<uint>((_24078 + 2u) * 4 + 0), heap_ByteAddressBuffer(_23794).Load<uint>((_24078 + 3u) * 4 + 0)));
                float _24092 = _24091.x;
                uint _24096 = 580u + _24035;
                uint _24104 = 584u + _24035;
                precise float _24112 = _24052 * _23842;
                bool _24114 = _23842 == 0.0f;
                precise float _24117 = _24072 * _23842;
                precise float _24121 = _24092 * _23842;
                precise float _24131 = _24051.w + mad(_24051.z, _23846, mad(_24051.y, _23914, ((_24052 == 0.0f) || _24114) ? 0.0f : _24112));
                precise float _24132 = _24071.w + mad(_24071.z, _23846, mad(_24071.y, _23914, ((_24072 == 0.0f) || _24114) ? 0.0f : _24117));
                precise float _24133 = _24091.w + mad(_24091.z, _23846, mad(_24091.y, _23914, ((_24092 == 0.0f) || _24114) ? 0.0f : _24121));
                float _24134 = mad(_24131, 2.0f, -1.0f);
                float _24136 = mad(_24132, 2.0f, -1.0f);
                uint _24142 = 2147483647u & asuint(_24134);
                uint _24143 = 2147483647u & asuint(_24136);
                uint _24183;
                uint _24184;
                uint _24185;
                uint _24186;
                if ((abs(_24134) <= 1.0f) ? (!(abs(_24136) <= 1.0f)) : true)
                {
                    _24183 = 0u;
                    _24184 = 0u;
                    _24185 = 0u;
                    _24186 = 1065353216u;
                }
                else
                {
                    float4 _24160 = heap_Texture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((min((((_164 + 1248u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0))), NULL_SLOT)).SampleLevel(_62, float2(_24131, _24132), 1.0f);
                    precise float _24177 = (-0.89999997615814208984375f) + ((((_24142 | _24143) & 2147483647u) == 0u) ? asfloat(_24142 & _24143) : max(asfloat(_24142), asfloat(_24143)));
                    precise float _24178 = 10.0f * _24177;
                    _24183 = asuint(_24160.x);
                    _24184 = asuint(_24160.y);
                    _24185 = asuint(_24160.z);
                    _24186 = asuint(clamp((_24177 == 0.0f) ? 0.0f : _24178, 0.0f, 1.0f));
                }
                precise float _24201 = (-0.0f) - asfloat(_24183);
                float _24202 = mad(asfloat(_24184), _24133, _24201);
                uint _24208 = asuint(asfloat(table_lists.Load<uint>((_169 >> 2u) * 4 + 0)));
                bool _24210 = (_24208 >> 31u) != 0u;
                uint _24214 = min((_24210 ? HEAP_VIEW_SLOT : _24208), NULL_SLOT);
                uint _24218 = min(((_24210 ? (_24208 << 4u) : 0u) + 176u), 2147483584u) >> 2u;
                float4 _24231 = asfloat(uint4(heap_ByteAddressBuffer(_24214).Load<uint>(_24218 * 4 + 0), heap_ByteAddressBuffer(_24214).Load<uint>((_24218 + 1u) * 4 + 0), heap_ByteAddressBuffer(_24214).Load<uint>((_24218 + 2u) * 4 + 0), heap_ByteAddressBuffer(_24214).Load<uint>((_24218 + 3u) * 4 + 0)));
                float _24233 = _24231.y;
                float _24235 = _24231.w;
                uint _24236 = (1u == (1u & (_348 >> 3u))) ? 1065353216u : 0u;
                float _24240 = ((asuint(_24202) & 2147483647u) == 0u) ? 0.0f : max(0.0f, _24202);
                uint _24244 = _24185 | asuint(_24240);
                float _24248 = ((_24244 & 2147483647u) == 0u) ? asfloat(_24244) : min(asfloat(_24185), _24240);
                precise float _24249 = (-1.44269502162933349609375f) * _24248;
                float4 _24252 = heap_Texture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((min((((_164 + 1888u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0))), NULL_SLOT)).Load(int3(uint2(_249, _250), 0u));
                float _24254 = _24252.x;
                uint _24255 = asuint(_24254);
                precise float _24257 = exp2((_24248 == 0.0f) ? 0.0f : _24249) + asfloat(heap_ByteAddressBuffer(_24026).Load<uint>((min(((_24104 < _24035) ? 584u : _24104), 2147483584u) >> 2u) * 4 + 0));
                float _24258 = clamp(_24257, 0.0f, 1.0f);
                precise float _24259 = asfloat(heap_ByteAddressBuffer(_24026).Load<uint>((min(((_24096 < _24035) ? 580u : _24096), 2147483584u) >> 2u) * 4 + 0)) - _24258;
                float _24261 = mad(_24259, asfloat(_24186), _24258);
                precise float _24262 = _24231.z - _24235;
                float _24263 = mad(_24262, _24261, _24235);
                float _24272 = (((_24236 | _24255) & 2147483647u) == 0u) ? asfloat(_24236 & _24255) : max(asfloat(_24236), _24254);
                bool _24273 = 0.0f < _24272;
                uint _24304;
                if (_24273)
                {
                    uint _24278 = asuint(asfloat(table_lists.Load<uint>((_169 >> 2u) * 4 + 0)));
                    bool _24280 = (_24278 >> 31u) != 0u;
                    uint _24284 = min((_24280 ? HEAP_VIEW_SLOT : _24278), NULL_SLOT);
                    uint _24288 = min(((_24280 ? (_24278 << 4u) : 0u) + 192u), 2147483584u) >> 2u;
                    float4 _24296 = asfloat(uint4(_189, _189, heap_ByteAddressBuffer(_24284).Load<uint>((_24288 + 2u) * 4 + 0), heap_ByteAddressBuffer(_24284).Load<uint>((_24288 + 3u) * 4 + 0)));
                    float _24298 = _24296.w;
                    precise float _24299 = _24296.z - _24298;
                    precise float _24300 = _24298 - _24263;
                    _24304 = asuint(mad(mad(_24299, _24261, _24300), _24272, _24263));
                }
                else
                {
                    _24304 = asuint(_24263);
                }
                float _24320 = asfloat(_24304);
                precise float _24321 = (-0.0f) - _24320;
                uint _24330 = asuint(heap_Buffer_float4(min(asuint(asfloat(table_lists.Load<uint>((min((((_164 + 576u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0))), NULL_SLOT)).Load(min((((127u & _249) | (114688u & (_226 << 11u))) | (16256u & (_250 << 7u))), 134217727u)).x);
                float _24339 = sqrt(mad(_24321, _24320, 1.0f));
                precise float _24340 = 0.5f + float(_24330 & 255u);
                precise float _24341 = 0.5f + float((_24330 >> 8u) & 255u);
                precise float _24342 = 0.5f + float((_24330 >> 16u) & 255u);
                uint _24343 = asuint(_24342);
                float _24344 = mad(0.0078125f, _24340, -1.0f);
                uint _24345 = asuint(_24344);
                float _24346 = mad(0.0078125f, _24341, -1.0f);
                precise float _24348 = 0.00390625f * _24342;
                bool _24353 = abs(_24344) > abs(_24346);
                precise float _24354 = 1.0f / _24344;
                float _24357 = asfloat(_24353 ? asuint(_24354) : _24343);
                precise float _24358 = _24346 * _24357;
                uint _24364 = _24353 ? asuint(((_24346 == 0.0f) || (_24357 == 0.0f)) ? 0.0f : _24358) : asuint(_24346);
                float _24365 = asfloat(_24364);
                precise float _24366 = 0.785398185253143310546875f * _24365;
                uint _24370 = _24353 ? asuint((_24365 == 0.0f) ? 0.0f : _24366) : _24343;
                bool _24371 = !_24353;
                precise float _24372 = 1.0f / _24365;
                float _24375 = asfloat(_24371 ? asuint(_24372) : _24370);
                precise float _24376 = _24344 * _24375;
                uint _24403 = min((((_164 + 1344u) >> 5u) << 2u), 2147483584u);
                float _24424 = asfloat(_24371 ? asuint(mad(asfloat(_24371 ? asuint(((_24344 == 0.0f) || (_24375 == 0.0f)) ? 0.0f : _24376) : _24345), -0.785398185253143310546875f, 1.57079637050628662109375f)) : _24370);
                precise float _24425 = 0.15915493667125701904296875f * _24424;
                float _24428 = asfloat(_24371 ? _24364 : _24345);
                precise float _24429 = _24428 * _24339;
                float _24433 = ((_24428 == 0.0f) || (_24339 == 0.0f)) ? 0.0f : _24429;
                precise float _24435 = (-0.0f) - trunc((_24424 == 0.0f) ? 0.0f : _24425);
                float _24436 = mad(_24424, 0.15915493667125701904296875f, _24435);
                precise float _24438 = _24436 - round(_24436);
                float _24440 = (_24436 == 0.0f) ? _24436 : _24438;
                precise float _24441 = _24440 * 6.283185482025146484375f;
                float _24443 = abs(_24440);
                float _24445 = (_24443 == 0.5f) ? 0.0f : sin(_24441);
                float4 _24446 = heap_Texture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((min((((_164 + 960u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0))), NULL_SLOT)).Load(int3(uint2(_249, _250), 0u));
                float _24448 = _24446.w;
                float4 _24453 = heap_Texture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((min((((_164 + 1088u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0))), NULL_SLOT)).Load(int3(uint2(_249, _250), 0u));
                uint _24458 = asuint(_24453.z);
                float _24459 = _24453.w;
                uint _24460 = asuint(_24459);
                float _24463 = (_24443 == 0.25f) ? 0.0f : cos(_24441);
                precise float _24464 = _24433 * _24445;
                bool _24465 = _24433 == 0.0f;
                float _24468 = (_24465 || (_24445 == 0.0f)) ? 0.0f : _24464;
                precise float _24469 = _24433 * _24463;
                float _24472 = (_24465 || (_24463 == 0.0f)) ? 0.0f : _24469;
                precise float _24473 = (-0.0f) - _24468;
                precise float _24475 = 255.0f * _23822;
                precise float _24478 = 255.0f * _23823;
                precise float _24481 = (-0.0f) - _24472;
                uint _24487 = min((((_105 + 480u) >> 5u) << 2u), 2147483584u);
                uint _24492 = asuint(asfloat(table_lists.Load<uint>((_24487 >> 2u) * 4 + 0)));
                bool _24494 = (_24492 >> 31u) != 0u;
                uint _24497 = _24494 ? (_24492 << 4u) : 0u;
                uint _24498 = min((_24494 ? HEAP_VIEW_SLOT : _24492), NULL_SLOT);
                uint _24502 = min((_24497 + 208u), 2147483584u) >> 2u;
                float3 _24512 = asfloat(uint3(heap_ByteAddressBuffer(_24498).Load<uint>(_24502 * 4 + 0), heap_ByteAddressBuffer(_24498).Load<uint>((_24502 + 1u) * 4 + 0), heap_ByteAddressBuffer(_24498).Load<uint>((_24502 + 2u) * 4 + 0)));
                uint _24518 = min((_24497 + 224u), 2147483584u) >> 2u;
                float3 _24528 = asfloat(uint3(heap_ByteAddressBuffer(_24498).Load<uint>(_24518 * 4 + 0), heap_ByteAddressBuffer(_24498).Load<uint>((_24518 + 1u) * 4 + 0), heap_ByteAddressBuffer(_24498).Load<uint>((_24518 + 2u) * 4 + 0)));
                float _24532 = sqrt(mad(_24481, _24472, mad(_24473, _24468, 1.0f)));
                precise float _24533 = _23832 * _24532;
                bool _24535 = _24532 == 0.0f;
                precise float _24538 = _23803 * _24532;
                precise float _24542 = _23817 * _24532;
                precise float _24546 = (-0.0f) - (((_23803 == 0.0f) || _24535) ? 0.0f : _24538);
                precise float _24548 = (-0.0f) - (((_23832 == 0.0f) || _24535) ? 0.0f : _24533);
                float _24551 = mad(_24528.x, _24468, mad(_24512.x, _24472, _24546));
                uint _24552 = asuint(_24551);
                float _24553 = mad(_24528.z, _24468, mad(_24512.z, _24472, _24548));
                uint _24554 = asuint(_24553);
                precise float _24555 = 255.0f * _24448;
                precise float _24558 = (-0.0f) - (((_23817 == 0.0f) || _24535) ? 0.0f : _24542);
                float _24562 = mad(_24528.y, _24468, mad(_24512.y, _24472, _24558));
                uint _24563 = asuint(_24562);
                uint _24566 = 31u & uint((_24448 == 0.0f) ? 0.0f : _24555);
                uint _24607;
                if (0u != _24566)
                {
                    uint _48285;
                    if (1u != _24566)
                    {
                        uint _48284;
                        if (2u != _24566)
                        {
                            uint _48283;
                            if (3u != _24566)
                            {
                                uint _48282;
                                if (4u != _24566)
                                {
                                    uint _48281;
                                    if (5u != _24566)
                                    {
                                        uint _48280;
                                        if (6u != _24566)
                                        {
                                            uint _48279;
                                            if (7u != _24566)
                                            {
                                                uint _48278;
                                                if (8u != _24566)
                                                {
                                                    uint _48277;
                                                    if (9u != _24566)
                                                    {
                                                        uint _48276;
                                                        if (10u != _24566)
                                                        {
                                                            uint _48275;
                                                            if (11u != _24566)
                                                            {
                                                                uint _48274;
                                                                if (12u != _24566)
                                                                {
                                                                    uint _48273;
                                                                    if (28u != _24566)
                                                                    {
                                                                        uint _48272;
                                                                        if (29u != _24566)
                                                                        {
                                                                            uint _48271;
                                                                            if (13u != _24566)
                                                                            {
                                                                                uint _48270;
                                                                                if (14u != _24566)
                                                                                {
                                                                                    uint _48269;
                                                                                    if (15u != _24566)
                                                                                    {
                                                                                        uint _48268;
                                                                                        if (16u != _24566)
                                                                                        {
                                                                                            uint _48267;
                                                                                            if (17u != _24566)
                                                                                            {
                                                                                                uint _48266;
                                                                                                if (18u != _24566)
                                                                                                {
                                                                                                    uint _48265;
                                                                                                    if (19u != _24566)
                                                                                                    {
                                                                                                        uint _48264;
                                                                                                        if (20u != _24566)
                                                                                                        {
                                                                                                            uint _48263;
                                                                                                            if (21u != _24566)
                                                                                                            {
                                                                                                                uint _48262;
                                                                                                                if (22u != _24566)
                                                                                                                {
                                                                                                                    uint _48261;
                                                                                                                    if (23u != _24566)
                                                                                                                    {
                                                                                                                        bool _24593 = 24u != _24566;
                                                                                                                        uint _24594 = _24593 ? 33280u : 32832u;
                                                                                                                        bool _24595 = 25u != _24566;
                                                                                                                        bool _24597 = _24593 && _24595;
                                                                                                                        _48261 = _24597 ? ((_24593 && (_24595 && (26u != _24566))) ? (_24597 ? ((_24593 && (_24595 && (27u == _24566))) ? 135184u : 0u) : _24594) : 135168u) : _24594;
                                                                                                                    }
                                                                                                                    else
                                                                                                                    {
                                                                                                                        _48261 = 576u;
                                                                                                                    }
                                                                                                                    _48262 = _48261;
                                                                                                                }
                                                                                                                else
                                                                                                                {
                                                                                                                    _48262 = 1570u;
                                                                                                                }
                                                                                                                _48263 = _48262;
                                                                                                            }
                                                                                                            else
                                                                                                            {
                                                                                                                _48263 = 1058u;
                                                                                                            }
                                                                                                            _48264 = _48263;
                                                                                                        }
                                                                                                        else
                                                                                                        {
                                                                                                            _48264 = 10u;
                                                                                                        }
                                                                                                        _48265 = _48264;
                                                                                                    }
                                                                                                    else
                                                                                                    {
                                                                                                        _48265 = 44u;
                                                                                                    }
                                                                                                    _48266 = _48265;
                                                                                                }
                                                                                                else
                                                                                                {
                                                                                                    _48266 = 12u;
                                                                                                }
                                                                                                _48267 = _48266;
                                                                                            }
                                                                                            else
                                                                                            {
                                                                                                _48267 = 4097u;
                                                                                            }
                                                                                            _48268 = _48267;
                                                                                        }
                                                                                        else
                                                                                        {
                                                                                            _48268 = 3u;
                                                                                        }
                                                                                        _48269 = _48268;
                                                                                    }
                                                                                    else
                                                                                    {
                                                                                        _48269 = 98305u;
                                                                                    }
                                                                                    _48270 = _48269;
                                                                                }
                                                                                else
                                                                                {
                                                                                    _48270 = 32769u;
                                                                                }
                                                                                _48271 = _48270;
                                                                            }
                                                                            else
                                                                            {
                                                                                _48271 = 5u;
                                                                            }
                                                                            _48272 = _48271;
                                                                        }
                                                                        else
                                                                        {
                                                                            _48272 = 8224u;
                                                                        }
                                                                        _48273 = _48272;
                                                                    }
                                                                    else
                                                                    {
                                                                        _48273 = 262144u;
                                                                    }
                                                                    _48274 = _48273;
                                                                }
                                                                else
                                                                {
                                                                    _48274 = 98304u;
                                                                }
                                                                _48275 = _48274;
                                                            }
                                                            else
                                                            {
                                                                _48275 = 32768u;
                                                            }
                                                            _48276 = _48275;
                                                        }
                                                        else
                                                        {
                                                            _48276 = 16384u;
                                                        }
                                                        _48277 = _48276;
                                                    }
                                                    else
                                                    {
                                                        _48277 = 512u;
                                                    }
                                                    _48278 = _48277;
                                                }
                                                else
                                                {
                                                    _48278 = 4096u;
                                                }
                                                _48279 = _48278;
                                            }
                                            else
                                            {
                                                _48279 = 8u;
                                            }
                                            _48280 = _48279;
                                        }
                                        else
                                        {
                                            _48280 = 128u;
                                        }
                                        _48281 = _48280;
                                    }
                                    else
                                    {
                                        _48281 = 16u;
                                    }
                                    _48282 = _48281;
                                }
                                else
                                {
                                    _48282 = 64u;
                                }
                                _48283 = _48282;
                            }
                            else
                            {
                                _48283 = 2u;
                            }
                            _48284 = _48283;
                        }
                        else
                        {
                            _48284 = 4u;
                        }
                        _48285 = _48284;
                    }
                    else
                    {
                        _48285 = 1u;
                    }
                    _24607 = _48285;
                }
                else
                {
                    _24607 = 0u;
                }
                uint _24612 = asuint(asfloat(table_lists.Load<uint>((_139 >> 2u) * 4 + 0)));
                uint _24613 = min(_24612, NULL_SLOT);
                uint _24622 = asuint(asfloat(view_shifts.Load<uint>((min((min(_24612, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                uint _24623 = 68u + _24622;
                float _24630 = asfloat(heap_ByteAddressBuffer(_24613).Load<uint>((min(((_24623 < _24622) ? 68u : _24623), 2147483584u) >> 2u) * 4 + 0));
                uint _24631 = 72u + _24622;
                uint _24639 = 76u + _24622;
                float _24646 = asfloat(heap_ByteAddressBuffer(_24613).Load<uint>((min(((_24639 < _24622) ? 76u : _24639), 2147483584u) >> 2u) * 4 + 0));
                uint _24647 = 80u + _24622;
                float _24654 = asfloat(heap_ByteAddressBuffer(_24613).Load<uint>((min(((_24647 < _24622) ? 80u : _24647), 2147483584u) >> 2u) * 4 + 0));
                float _24655 = float(int(_249));
                float _24656 = float(int(_250));
                uint _24662 = min(asuint(asfloat(table_lists.Load<uint>((_24403 >> 2u) * 4 + 0))), NULL_SLOT);
                precise float _24677 = _24630 + (-1.0f);
                precise float _24678 = asfloat(heap_ByteAddressBuffer(_24613).Load<uint>((min(((_24631 < _24622) ? 72u : _24631), 2147483584u) >> 2u) * 4 + 0)) + (-1.0f);
                uint _24680 = uint(int(_24678));
                uint _24681 = uint(int(_24677));
                precise float _24682 = _24655 + 0.5f;
                precise float _24683 = _24682 * 2.0f;
                uint _24684 = (_24655 == _24677) ? 4294967295u : 1u;
                uint _24687 = (int(_250) < int(0u)) ? _250 : 0u;
                uint _24689 = (int(_250) > int(0u)) ? _250 : 0u;
                uint _24691 = (int(_24689) < int(_24680)) ? _24689 : _24680;
                precise float _24694 = _24656 + 0.5f;
                precise float _24695 = _24694 * 2.0f;
                float _24696 = mad(_24683, _24646, -1.0f);
                uint _24697 = _24684 + _249;
                uint _24698 = (_24656 == _24678) ? 4294967295u : 1u;
                precise float _24700 = float(int(_24684)) * 2.0f;
                precise float _24701 = (-0.0f) - _24695;
                float _24702 = mad(_24701, _24654, 1.0f);
                uint _24704 = (int(_24697) < int(0u)) ? _24697 : 0u;
                uint _24706 = (int(_24697) > int(0u)) ? _24697 : 0u;
                uint _24708 = (int(_24706) < int(_24681)) ? _24706 : _24681;
                uint _24711 = _24698 + _250;
                uint _24713 = (int(_249) < int(0u)) ? _249 : 0u;
                uint _24715 = (int(_249) > int(0u)) ? _249 : 0u;
                uint _24717 = (int(_24715) < int(_24681)) ? _24715 : _24681;
                precise float _24721 = float(int(_24698)) * 2.0f;
                float _24722 = mad(_24646, _24700, _24696);
                uint _24725 = (int(_24711) < int(0u)) ? _24711 : 0u;
                uint _24727 = (int(_24711) > int(0u)) ? _24711 : 0u;
                uint _24729 = (int(_24727) < int(_24680)) ? _24727 : _24680;
                float4 _24740 = heap_Texture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((min((((_164 + 1152u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0))), NULL_SLOT)).Load(int3(uint2(_249, _250), 0u));
                float _24742 = _24740.x;
                float _24743 = _24740.y;
                float _24744 = _24740.z;
                uint _24746 = 8u + _24622;
                float _24753 = asfloat(heap_ByteAddressBuffer(_24613).Load<uint>((min(((_24746 < _24622) ? 8u : _24746), 2147483584u) >> 2u) * 4 + 0));
                uint _24754 = 12u + _24622;
                uint _24762 = 16u + _24622;
                float _24769 = asfloat(heap_ByteAddressBuffer(_24613).Load<uint>((min(((_24762 < _24622) ? 16u : _24762), 2147483584u) >> 2u) * 4 + 0));
                uint _24770 = 20u + _24622;
                float _24777 = asfloat(heap_ByteAddressBuffer(_24613).Load<uint>((min(((_24770 < _24622) ? 20u : _24770), 2147483584u) >> 2u) * 4 + 0));
                uint _24778 = 24u + _24622;
                float _24785 = asfloat(heap_ByteAddressBuffer(_24613).Load<uint>((min(((_24778 < _24622) ? 24u : _24778), 2147483584u) >> 2u) * 4 + 0));
                uint _24786 = 28u + _24622;
                float _24793 = asfloat(heap_ByteAddressBuffer(_24613).Load<uint>((min(((_24786 < _24622) ? 28u : _24786), 2147483584u) >> 2u) * 4 + 0));
                uint _24794 = 32u + _24622;
                float _24801 = asfloat(heap_ByteAddressBuffer(_24613).Load<uint>((min(((_24794 < _24622) ? 32u : _24794), 2147483584u) >> 2u) * 4 + 0));
                uint _24802 = 36u + _24622;
                float _24809 = asfloat(heap_ByteAddressBuffer(_24613).Load<uint>((min(((_24802 < _24622) ? 36u : _24802), 2147483584u) >> 2u) * 4 + 0));
                precise float _24811 = asfloat(heap_ByteAddressBuffer(_24613).Load<uint>((min(((_24754 < _24622) ? 12u : _24754), 2147483584u) >> 2u) * 4 + 0)) + 1.0f;
                precise float _24814 = (-0.0f) - _24721;
                float _24815 = mad(_24814, _24654, _24702);
                precise float _24817 = _24811 - asfloat(2147483647u & asuint(heap_Texture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((_24403 >> 2u) * 4 + 0))), NULL_SLOT)).Load(int3(uint2(_249, _250), 0u)).x));
                precise float _24821 = 1.0f / _24817;
                precise float _24823 = _24753 * _24821;
                bool _24824 = _24753 == 0.0f;
                float _24827 = (_24824 || (_24821 == 0.0f)) ? 0.0f : _24823;
                precise float _24828 = _24827 * _23835;
                bool _24829 = _24827 == 0.0f;
                precise float _24832 = _24827 * _23909;
                precise float _24835 = _24827 * _23836;
                precise float _24839 = _24811 - abs(heap_Texture2D_float4(_24662).Load(int3(uint2((int(_24704) > int(_24708)) ? _24704 : _24708, (int(_24687) > int(_24691)) ? _24687 : _24691), 0u)).x);
                precise float _24841 = _24811 - abs(heap_Texture2D_float4(_24662).Load(int3(uint2((int(_24713) > int(_24717)) ? _24713 : _24717, (int(_24725) > int(_24729)) ? _24725 : _24729), 0u)).x);
                precise float _24842 = 1.0f / _24839;
                precise float _24844 = 255.0f * _24742;
                precise float _24847 = 255.0f * _24743;
                precise float _24851 = 1.0f / _24841;
                precise float _24852 = 255.0f * _24744;
                precise float _24858 = _24753 * _24842;
                float _24861 = (_24824 || (_24842 == 0.0f)) ? 0.0f : _24858;
                precise float _24864 = 1.0f - _24740.w;
                uint _24865 = asuint(_24864);
                uint _24867 = (uint((_24743 == 0.0f) ? 0.0f : _24847) << 8u) | uint((_24742 == 0.0f) ? 0.0f : _24844);
                precise float _24868 = _24753 * _24851;
                float _24871 = (_24824 || (_24851 == 0.0f)) ? 0.0f : _24868;
                precise float _24872 = (-0.0f) - ((_24829 || _23844) ? 0.0f : _24835);
                float _24873 = mad(mad(_23761, _24722, mad(_23769, _24702, _23777)), _24861, _24872);
                precise float _24874 = (-0.0f) - ((_24829 || _23912) ? 0.0f : _24832);
                float _24875 = mad(mad(_24793, _24722, mad(_24801, _24702, _24809)), _24861, _24874);
                precise float _24878 = (-0.0f) - ((_24829 || _23839) ? 0.0f : _24828);
                float _24879 = mad(mad(_24769, _24696, mad(_24777, _24815, _24785)), _24871, _24878);
                float _24880 = mad(mad(_24769, _24722, mad(_24777, _24702, _24785)), _24861, _24878);
                float _24881 = mad(mad(_23761, _24696, mad(_23769, _24815, _23777)), _24871, _24872);
                float _24883 = mad(mad(_24793, _24696, mad(_24801, _24815, _24809)), _24871, _24874);
                precise float _24884 = _24879 * _24873;
                precise float _24891 = _24881 * _24875;
                precise float _24897 = (-0.0f) - (((_24879 == 0.0f) || (_24873 == 0.0f)) ? 0.0f : _24884);
                float _24898 = mad(_24881, _24880, _24897);
                precise float _24899 = _24883 * _24880;
                precise float _24904 = (-0.0f) - (((_24881 == 0.0f) || (_24875 == 0.0f)) ? 0.0f : _24891);
                float _24905 = mad(_24883, _24873, _24904);
                float _24907 = mad(0.0004884005174972116947174072265625f, float(4095u & _24867), -1.0f);
                precise float _24908 = _24898 * _24898;
                bool _24909 = _24898 == 0.0f;
                precise float _24911 = (-0.0f) - (((_24883 == 0.0f) || (_24880 == 0.0f)) ? 0.0f : _24899);
                float _24912 = mad(_24879, _24875, _24911);
                float _24914 = mad(0.0004884005174972116947174072265625f, float((((uint((_24744 == 0.0f) ? 0.0f : _24852) << 16u) | _24867) >> 12u) & 4095u), -1.0f);
                precise float _24916 = 1.0f - abs(_24907);
                precise float _24920 = _24916 - abs(_24914);
                precise float _24922 = (-0.0f) - _24920;
                float _24928 = clamp(((asuint(_24922) & 2147483647u) == 0u) ? _24922 : max(_24922, _24922), 0.0f, 1.0f);
                float _24929 = rsqrt(mad(_24912, _24912, mad(_24905, _24905, _24909 ? 0.0f : _24908)));
                precise float _24930 = (-0.0f) - _24928;
                precise float _24933 = ((0.0f <= _24914) ? _24930 : _24928) + _24914;
                float _24934 = asfloat((_24684 != _24698) ? 3212836864u : 1065353216u);
                precise float _24935 = _24929 * _24934;
                float _24939 = ((_24929 == 0.0f) || (_24934 == 0.0f)) ? 0.0f : _24935;
                precise float _24941 = _24939 * _24898;
                bool _24942 = _24939 == 0.0f;
                float _24944 = (_24942 || _24909) ? 0.0f : _24941;
                precise float _24945 = ((0.0f <= _24907) ? _24930 : _24928) + _24907;
                precise float _24946 = _24933 * _24933;
                bool _24947 = _24933 == 0.0f;
                precise float _24949 = _24939 * _24905;
                float _24952 = (_24942 || (_24905 == 0.0f)) ? 0.0f : _24949;
                precise float _24953 = _24939 * _24912;
                float _24956 = (_24942 || (_24912 == 0.0f)) ? 0.0f : _24953;
                precise float _24957 = _24944 * _24944;
                bool _24958 = _24944 == 0.0f;
                float _24964 = rsqrt(mad(_24920, _24920, mad(_24945, _24945, _24947 ? 0.0f : _24946)));
                float _24966 = rsqrt(mad(_24956, _24956, mad(_24952, _24952, _24958 ? 0.0f : _24957)));
                precise float _24967 = _24945 * _24964;
                bool _24969 = _24964 == 0.0f;
                precise float _24973 = _24933 * _24964;
                float _24975 = (_24947 || _24969) ? 0.0f : _24973;
                uint _24976 = asuint(_24975);
                precise float _24977 = _24964 * _24920;
                float _24980 = (_24969 || (_24920 == 0.0f)) ? 0.0f : _24977;
                uint _24981 = asuint(_24980);
                precise float _24982 = _24944 * _24966;
                bool _24983 = _24966 == 0.0f;
                float _24985 = (_24958 || _24983) ? 0.0f : _24982;
                uint _24986 = asuint(_24985);
                precise float _24987 = _24952 * _24966;
                precise float _24991 = _24956 * _24966;
                uint _25878;
                uint _25879;
                uint _25880;
                uint _25881;
                uint _25882;
                uint _25883;
                uint _25884;
                if (0u == (128u & _24607))
                {
                    uint _25008 = 9216u & _24607;
                    float4 _25009 = heap_Texture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((min((((_164 + 1856u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0))), NULL_SLOT)).Load(int3(uint2(_249, _250), 0u));
                    float _25011 = _25009.x;
                    float _25012 = _25009.y;
                    uint _25013 = asuint(_25012);
                    float _25014 = _25009.z;
                    float _25016 = _25009.w;
                    uint _25017 = asuint(_25016);
                    bool _25018 = 0u == _25008;
                    uint _25210;
                    uint _25211;
                    uint _25212;
                    uint _25213;
                    uint _25214;
                    uint _25215;
                    if (_25018)
                    {
                        uint _25019 = 5u & _24607;
                        uint _48237;
                        uint _48239;
                        uint _48241;
                        uint _48243;
                        uint _48245;
                        uint _48247;
                        if (5u != _25019)
                        {
                            uint _25021 = 32769u & _24607;
                            uint _25023 = 4097u & _24607;
                            bool _25024 = 32769u != _25021;
                            bool _25025 = 3u != (3u & _24607);
                            bool _25026 = 4097u != _25023;
                            uint _48236;
                            uint _48238;
                            uint _48240;
                            uint _48242;
                            uint _48244;
                            uint _48246;
                            if (_25024 ? (_25025 ? (!_25026) : true) : true)
                            {
                                _48236 = _25021;
                                _48238 = _24607;
                                _48240 = 0u;
                                _48242 = _25023;
                                _48244 = _24460;
                                _48246 = 0u;
                            }
                            else
                            {
                                uint _25030 = 12u & _24607;
                                bool _25031 = 12u == _25030;
                                uint _25103;
                                uint _25104;
                                uint _25105;
                                uint _25106;
                                if (_25031)
                                {
                                    uint _25095;
                                    uint _25096;
                                    if (1u == (1u & (_24607 >> 5u)))
                                    {
                                        precise float _25035 = 255.0f * _25016;
                                        precise float _25038 = 255.0f * _25014;
                                        uint _25041 = uint((_25016 == 0.0f) ? 0.0f : _25035);
                                        bool _25045 = 32767u < ((_25041 << 8u) + uint((_25014 == 0.0f) ? 0.0f : _25038));
                                        uint _25070;
                                        if (_25045)
                                        {
                                            uint _25050 = asuint(asfloat(table_lists.Load<uint>((_23663 >> 2u) * 4 + 0)));
                                            uint _25051 = min(_25050, NULL_SLOT);
                                            uint _25060 = asuint(asfloat(view_shifts.Load<uint>((min((min(_25050, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                                            uint _25061 = 1504u + _25060;
                                            _25070 = asuint(asfloat(heap_ByteAddressBuffer(_25051).Load<uint>((min(((_25061 < _25060) ? 1504u : _25061), 2147483584u) >> 2u) * 4 + 0)));
                                        }
                                        else
                                        {
                                            _25070 = 0u;
                                        }
                                        uint _48259;
                                        uint _48260;
                                        if (_25045)
                                        {
                                            _48259 = _25041;
                                            _48260 = _25070;
                                        }
                                        else
                                        {
                                            uint _25075 = asuint(asfloat(table_lists.Load<uint>((_23663 >> 2u) * 4 + 0)));
                                            uint _25076 = min(_25075, NULL_SLOT);
                                            uint _25085 = asuint(asfloat(view_shifts.Load<uint>((min((min(_25075, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                                            uint _25086 = 1508u + _25085;
                                            _48259 = _25041;
                                            _48260 = asuint(asfloat(heap_ByteAddressBuffer(_25076).Load<uint>((min(((_25086 < _25085) ? 1508u : _25086), 2147483584u) >> 2u) * 4 + 0)));
                                        }
                                        _25095 = _48259;
                                        _25096 = _48260;
                                    }
                                    else
                                    {
                                        _25095 = _25030;
                                        _25096 = 0u;
                                    }
                                    uint _25097 = 16u | _24607;
                                    _25103 = (_25024 && (_25025 && (_25026 && (0.0f < _24459)))) ? _25097 : _24607;
                                    _25104 = _25095;
                                    _25105 = _25097;
                                    _25106 = _25096;
                                }
                                else
                                {
                                    _25103 = _24566;
                                    _25104 = _25030;
                                    _25105 = _25023;
                                    _25106 = 0u;
                                }
                                uint _25199;
                                uint _25200;
                                uint _25201;
                                uint _25202;
                                uint _25203;
                                if (_25031)
                                {
                                    _25199 = _25103;
                                    _25200 = _25104;
                                    _25201 = _25105;
                                    _25202 = _24460;
                                    _25203 = _25106;
                                }
                                else
                                {
                                    uint _25107 = 10u & _24607;
                                    bool _25108 = 10u == _25107;
                                    uint _25109 = 16u | _24607;
                                    uint _25110 = _25108 ? _25109 : _25105;
                                    bool _25111 = 0.0f < _24459;
                                    uint _25117 = _25108 ? ((_25024 && (_25025 && (_25026 && (_25108 && _25111)))) ? _25110 : _24607) : _25103;
                                    uint _48248;
                                    uint _48249;
                                    uint _48250;
                                    uint _48251;
                                    if (_25108)
                                    {
                                        _48248 = _25117;
                                        _48249 = _25107;
                                        _48250 = _25110;
                                        _48251 = _24460;
                                    }
                                    else
                                    {
                                        uint _25192;
                                        uint _25193;
                                        uint _25194;
                                        if (32832u != (32832u & _24607))
                                        {
                                            uint _25120 = 4096u & _24607;
                                            bool _25121 = 0u == _25120;
                                            uint _25164;
                                            uint _25165;
                                            uint _25166;
                                            if (_25121)
                                            {
                                                uint _25122 = 16u & _24607;
                                                bool _25123 = 0u == _25122;
                                                uint _25137;
                                                uint _25138;
                                                uint _25139;
                                                if (_25123)
                                                {
                                                    bool _25125 = 0u == (16897u & _24607);
                                                    uint _25127 = _25125 ? _25109 : _25110;
                                                    bool _25132 = _25024 && (_25025 && (_25026 && (_25125 && ((0u != _24607) && _25111))));
                                                    _25137 = _25125 ? (_25132 ? _25127 : _24607) : _24607;
                                                    _25138 = _25125 ? (_25132 ? _24460 : 0u) : 0u;
                                                    _25139 = _25127;
                                                }
                                                else
                                                {
                                                    _25137 = _25117;
                                                    _25138 = _25122;
                                                    _25139 = _25110;
                                                }
                                                uint _48256;
                                                uint _48257;
                                                uint _48258;
                                                if (_25123)
                                                {
                                                    _48256 = _25137;
                                                    _48257 = _25138;
                                                    _48258 = _25139;
                                                }
                                                else
                                                {
                                                    bool _25140 = 27u == _25137;
                                                    precise float _25141 = 255.0f * _24459;
                                                    float _25156 = asfloat(_25140 ? asuint(float((_25140 ? (((_25140 ? uint(asfloat(_25140 ? asuint((_24459 == 0.0f) ? 0.0f : _25141) : _25137)) : _25137) >> 4u) & 15u) : _25137) & 255u)) : _25137);
                                                    precise float _25157 = 0.066666670143604278564453125f * _25156;
                                                    _48256 = _24607;
                                                    _48257 = _25140 ? asuint((_25156 == 0.0f) ? 0.0f : _25157) : _24460;
                                                    _48258 = _25139;
                                                }
                                                _25164 = _48256;
                                                _25165 = _48257;
                                                _25166 = _48258;
                                            }
                                            else
                                            {
                                                _25164 = _25117;
                                                _25165 = _25120;
                                                _25166 = _25110;
                                            }
                                            uint _48253;
                                            uint _48254;
                                            uint _48255;
                                            if (_25121)
                                            {
                                                _48253 = _25165;
                                                _48254 = _25164;
                                                _48255 = _25166;
                                            }
                                            else
                                            {
                                                uint _25167 = 131088u & _24607;
                                                bool _25168 = 131088u == _25167;
                                                precise float _25169 = 255.0f * _24459;
                                                float _25184 = asfloat(_25168 ? asuint(float((_25168 ? (((_25168 ? uint(asfloat(_25168 ? asuint((_24459 == 0.0f) ? 0.0f : _25169) : _25167)) : _25167) >> 4u) & 15u) : _25167) & 255u)) : _25167);
                                                precise float _25185 = 0.066666670143604278564453125f * _25184;
                                                _48253 = _25168 ? asuint((_25184 == 0.0f) ? 0.0f : _25185) : 0u;
                                                _48254 = _24607;
                                                _48255 = _25166;
                                            }
                                            _25192 = _48253;
                                            _25193 = _48254;
                                            _25194 = _48255;
                                        }
                                        else
                                        {
                                            _25192 = 0u;
                                            _25193 = _24607;
                                            _25194 = _25110;
                                        }
                                        _48248 = _25193;
                                        _48249 = _25192;
                                        _48250 = _25194;
                                        _48251 = _25192;
                                    }
                                    _25199 = _48248;
                                    _25200 = _48249;
                                    _25201 = _48250;
                                    _25202 = _48251;
                                    _25203 = 0u;
                                }
                                _48236 = _25200;
                                _48238 = _25199;
                                _48240 = _25202;
                                _48242 = _25201;
                                _48244 = _25202;
                                _48246 = _25203;
                            }
                            _48237 = _48236;
                            _48239 = _48238;
                            _48241 = _48240;
                            _48243 = _48242;
                            _48245 = _48244;
                            _48247 = _48246;
                        }
                        else
                        {
                            _48237 = _25019;
                            _48239 = _24607;
                            _48241 = 0u;
                            _48243 = _24458;
                            _48245 = _24460;
                            _48247 = 0u;
                        }
                        _25210 = _48237;
                        _25211 = _48239;
                        _25212 = _48241;
                        _25213 = _48243;
                        _25214 = _48245;
                        _25215 = _48247;
                    }
                    else
                    {
                        _25210 = asuint(((_24945 == 0.0f) || _24969) ? 0.0f : _24967);
                        _25211 = _24607;
                        _25212 = asuint(_24453.y);
                        _25213 = _24458;
                        _25214 = _24460;
                        _25215 = _25008;
                    }
                    uint _48187;
                    uint _48189;
                    uint _48191;
                    uint _48193;
                    uint _48195;
                    uint _48197;
                    uint _48199;
                    if (_25018)
                    {
                        _48187 = _25211;
                        _48189 = _25013;
                        _48191 = _25212;
                        _48193 = _25215;
                        _48195 = _23932;
                        _48197 = _23936;
                        _48199 = _23941;
                    }
                    else
                    {
                        uint _25229 = uint(mad(_24630, _252, _251));
                        uint _25237 = (1u << (_25229 & 31u)) & asuint(heap_Buffer_float4(min(asuint(asfloat(table_lists.Load<uint>((min((((_164 + 160u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0))), NULL_SLOT)).Load(min((_25229 >> 5u), 134217727u)).x);
                        uint _25238 = 8192u & _25211;
                        bool _25239 = 0u != _25237;
                        bool _25240 = 0u == _25238;
                        uint _25750;
                        uint _25751;
                        uint _25752;
                        uint _25753;
                        uint _25754;
                        uint _25755;
                        uint _25756;
                        uint _25757;
                        uint _25758;
                        uint _25759;
                        uint _25760;
                        uint _25761;
                        uint _25762;
                        if (_25240)
                        {
                            uint _48211;
                            uint _48212;
                            uint _48214;
                            uint _48215;
                            uint _48216;
                            uint _48217;
                            uint _48218;
                            uint _48219;
                            uint _48220;
                            uint _48221;
                            uint _48222;
                            uint _48223;
                            if (1u == (1u & (_25211 >> 10u)))
                            {
                                uint _25248 = asuint(asfloat(table_lists.Load<uint>((_23663 >> 2u) * 4 + 0)));
                                uint _25249 = min(_25248, NULL_SLOT);
                                uint _25258 = asuint(asfloat(view_shifts.Load<uint>((min((min(_25248, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                                precise float _25259 = 255.0f * _25012;
                                precise float _25262 = 255.0f * _23820;
                                precise float _25265 = 255.0f * _25011;
                                uint _25268 = uint((_25012 == 0.0f) ? 0.0f : _25259);
                                uint _25275 = ((_25268 << 8u) & 1792u) | uint((_25011 == 0.0f) ? 0.0f : _25265);
                                uint _25277 = 1500u + _25258;
                                uint _25287 = (0u == (8u & _25268)) ? asuint(_25014) : 0u;
                                bool _25288 = 2047u != _25275;
                                uint _25532;
                                uint _25533;
                                uint _25534;
                                uint _25535;
                                uint _25536;
                                uint _25537;
                                uint _25538;
                                uint _25539;
                                uint _25540;
                                uint _25541;
                                uint _25542;
                                uint _25543;
                                if (_25288)
                                {
                                    uint _25297 = asuint(asfloat(table_lists.Load<uint>((min((((_164 + 480u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                                    uint _25298 = min(_25297, NULL_SLOT);
                                    uint _25307 = asuint(asfloat(view_shifts.Load<uint>((min((min(_25297, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                                    uint _25308 = _25275 * 32u;
                                    uint _25309 = _25308 + _25307;
                                    uint _25313 = min(((_25309 < _25307) ? _25308 : _25309), 2147483584u) >> 2u;
                                    float3 _25323 = asfloat(uint3(heap_ByteAddressBuffer(_25298).Load<uint>(_25313 * 4 + 0), heap_ByteAddressBuffer(_25298).Load<uint>((_25313 + 1u) * 4 + 0), heap_ByteAddressBuffer(_25298).Load<uint>((_25313 + 2u) * 4 + 0)));
                                    float _25324 = _25323.x;
                                    float _25325 = _25323.y;
                                    float _25326 = _25323.z;
                                    uint _25327 = _25308 + 12u;
                                    uint _25328 = _25327 + _25307;
                                    uint _25332 = min(((_25328 < _25307) ? _25327 : _25328), 2147483584u) >> 2u;
                                    float3 _25342 = asfloat(uint3(heap_ByteAddressBuffer(_25298).Load<uint>(_25332 * 4 + 0), heap_ByteAddressBuffer(_25298).Load<uint>((_25332 + 1u) * 4 + 0), heap_ByteAddressBuffer(_25298).Load<uint>((_25332 + 2u) * 4 + 0)));
                                    float _25343 = _25342.x;
                                    uint _25344 = asuint(_25343);
                                    float _25345 = _25342.y;
                                    uint _25346 = asuint(_25345);
                                    float _25347 = _25342.z;
                                    uint _25348 = asuint(_25347);
                                    precise float _25349 = _25325 * _25345;
                                    bool _25350 = _25325 == 0.0f;
                                    bool _25351 = _25345 == 0.0f;
                                    precise float _25356 = (-0.0f) - mad(_25326, _25347, mad(_25324, _25343, (_25350 || _25351) ? 0.0f : _25349));
                                    float _25357 = mad(_25345, _25356, _25325);
                                    float _25358 = mad(_25343, _25356, _25324);
                                    float _25359 = mad(_25347, _25356, _25326);
                                    precise float _25360 = _25357 * _25357;
                                    bool _25361 = _25357 == 0.0f;
                                    float _25365 = rsqrt(mad(_25359, _25359, mad(_25358, _25358, _25361 ? 0.0f : _25360)));
                                    precise float _25366 = _25357 * _25365;
                                    bool _25367 = _25365 == 0.0f;
                                    float _25369 = (_25361 || _25367) ? 0.0f : _25366;
                                    uint _25370 = asuint(_25369);
                                    precise float _25371 = _25359 * _25365;
                                    float _25374 = ((_25359 == 0.0f) || _25367) ? 0.0f : _25371;
                                    uint _25375 = asuint(_25374);
                                    precise float _25376 = _25347 * _25324;
                                    precise float _25381 = _25358 * _25365;
                                    float _25384 = ((_25358 == 0.0f) || _25367) ? 0.0f : _25381;
                                    uint _25385 = asuint(_25384);
                                    precise float _25386 = _25345 * _25326;
                                    precise float _25390 = (-0.0f) - (((_25347 == 0.0f) || (_25324 == 0.0f)) ? 0.0f : _25376);
                                    float _25391 = mad(_25343, _25326, _25390);
                                    precise float _25392 = (-0.0f) - ((_25351 || (_25326 == 0.0f)) ? 0.0f : _25386);
                                    float _25393 = mad(_25347, _25325, _25392);
                                    precise float _25394 = _25343 * _25325;
                                    precise float _25398 = _25391 * _25391;
                                    bool _25399 = _25391 == 0.0f;
                                    precise float _25401 = (-0.0f) - (((_25343 == 0.0f) || _25350) ? 0.0f : _25394);
                                    float _25402 = mad(_25345, _25324, _25401);
                                    float _25405 = rsqrt(mad(_25402, _25402, mad(_25393, _25393, _25399 ? 0.0f : _25398)));
                                    precise float _25406 = _25393 * _25405;
                                    bool _25408 = _25405 == 0.0f;
                                    float _25410 = ((_25393 == 0.0f) || _25408) ? 0.0f : _25406;
                                    uint _25411 = asuint(_25410);
                                    precise float _25412 = _25391 * _25405;
                                    float _25414 = (_25399 || _25408) ? 0.0f : _25412;
                                    uint _25415 = asuint(_25414);
                                    precise float _25416 = _25402 * _25405;
                                    float _25419 = ((_25402 == 0.0f) || _25408) ? 0.0f : _25416;
                                    uint _25420 = asuint(_25419);
                                    uint _48224;
                                    uint _48225;
                                    uint _48226;
                                    uint _48227;
                                    uint _48228;
                                    uint _48229;
                                    uint _48230;
                                    uint _48231;
                                    uint _48232;
                                    uint _48233;
                                    uint _48234;
                                    uint _48235;
                                    if (1.0f > _25014)
                                    {
                                        uint _25430 = asuint(asfloat(table_lists.Load<uint>((min((((_164 + 2112u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                                        bool _25432 = (_25430 >> 31u) != 0u;
                                        uint _25436 = min((_25432 ? HEAP_VIEW_SLOT : _25430), NULL_SLOT);
                                        uint _25440 = min(((_25432 ? (_25430 << 4u) : 0u) + 48u), 2147483584u) >> 2u;
                                        float4 _25448 = asfloat(uint4(_189, _189, heap_ByteAddressBuffer(_25436).Load<uint>((_25440 + 2u) * 4 + 0), heap_ByteAddressBuffer(_25436).Load<uint>((_25440 + 3u) * 4 + 0)));
                                        float _25449 = _25448.z;
                                        float _25450 = _25448.w;
                                        precise float _25463 = 1.0f - _25014;
                                        float _25464 = asfloat(_25212);
                                        precise float _25465 = _25450 * _25464;
                                        bool _25466 = _25450 == 0.0f;
                                        float _25470 = asfloat(_25213);
                                        precise float _25471 = _25450 * _25470;
                                        float4 _25477 = heap_Texture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((min((((_164 + 704u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0))), NULL_SLOT)).SampleLevel(_63, float2((_25466 || (_25464 == 0.0f)) ? 0.0f : _25465, (_25466 || (_25470 == 0.0f)) ? 0.0f : _25471), 0.0f);
                                        float _25481 = mad(_25477.y, 2.0f, -1.0f);
                                        float _25482 = mad(_25477.x, 2.0f, -1.0f);
                                        precise float _25483 = _25449 * _25481;
                                        bool _25484 = _25449 == 0.0f;
                                        float _25487 = (_25484 || (_25481 == 0.0f)) ? 0.0f : _25483;
                                        precise float _25488 = _25449 * _25482;
                                        float _25491 = (_25484 || (_25482 == 0.0f)) ? 0.0f : _25488;
                                        precise float _25492 = _25487 * _25414;
                                        bool _25493 = _25487 == 0.0f;
                                        precise float _25497 = _25487 * _25410;
                                        precise float _25501 = _25487 * _25419;
                                        float _25508 = mad(mad(_25491, _25369, (_25493 || (_25414 == 0.0f)) ? 0.0f : _25492), _25463, _23935);
                                        float _25509 = mad(mad(_25491, _25384, (_25493 || (_25410 == 0.0f)) ? 0.0f : _25497), _25463, _23931);
                                        float _25510 = mad(mad(_25491, _25374, (_25493 || (_25419 == 0.0f)) ? 0.0f : _25501), _25463, _23940);
                                        precise float _25511 = _25508 * _25508;
                                        bool _25512 = _25508 == 0.0f;
                                        float _25516 = rsqrt(mad(_25510, _25510, mad(_25509, _25509, _25512 ? 0.0f : _25511)));
                                        precise float _25517 = _25508 * _25516;
                                        bool _25518 = _25516 == 0.0f;
                                        precise float _25522 = _25509 * _25516;
                                        precise float _25527 = _25510 * _25516;
                                        _48224 = _25385;
                                        _48225 = _25375;
                                        _48226 = _25344;
                                        _48227 = _25346;
                                        _48228 = _25348;
                                        _48229 = asuint(((_25509 == 0.0f) || _25518) ? 0.0f : _25522);
                                        _48230 = asuint((_25512 || _25518) ? 0.0f : _25517);
                                        _48231 = asuint(((_25510 == 0.0f) || _25518) ? 0.0f : _25527);
                                        _48232 = _25370;
                                        _48233 = _25411;
                                        _48234 = _25420;
                                        _48235 = _25415;
                                    }
                                    else
                                    {
                                        _48224 = _25385;
                                        _48225 = _25375;
                                        _48226 = _25344;
                                        _48227 = _25346;
                                        _48228 = _25348;
                                        _48229 = _23932;
                                        _48230 = _23936;
                                        _48231 = _23941;
                                        _48232 = _25370;
                                        _48233 = _25411;
                                        _48234 = _25420;
                                        _48235 = _25415;
                                    }
                                    _25532 = _48224;
                                    _25533 = _48225;
                                    _25534 = _48226;
                                    _25535 = _48227;
                                    _25536 = _48228;
                                    _25537 = _48229;
                                    _25538 = _48230;
                                    _25539 = _48231;
                                    _25540 = _48232;
                                    _25541 = _48233;
                                    _25542 = _48234;
                                    _25543 = _48235;
                                }
                                else
                                {
                                    _25532 = 1065353216u;
                                    _25533 = 0u;
                                    _25534 = 0u;
                                    _25535 = 0u;
                                    _25536 = 1065353216u;
                                    _25537 = _23932;
                                    _25538 = _23936;
                                    _25539 = _23941;
                                    _25540 = 0u;
                                    _25541 = 0u;
                                    _25542 = 0u;
                                    _25543 = 1065353216u;
                                }
                                float _25544 = asfloat(_25538);
                                precise float _25545 = _24975 - _25544;
                                float _25547 = asfloat(_25537);
                                precise float _25548 = asfloat(_25210) - _25547;
                                float _25549 = asfloat(_25539);
                                precise float _25550 = _24980 - _25549;
                                float _25551 = asfloat(_25287);
                                float _25553 = mad(_25545, _24864, _25544);
                                float _25554 = mad(_25548, _24864, _25547);
                                float _25555 = mad(_25550, _24864, _25549);
                                precise float _25556 = _25553 * _25553;
                                bool _25557 = _25553 == 0.0f;
                                float _25561 = rsqrt(mad(_25555, _25555, mad(_25554, _25554, _25557 ? 0.0f : _25556)));
                                precise float _25562 = _25561 * _25554;
                                bool _25563 = _25561 == 0.0f;
                                precise float _25568 = _25561 * _25553;
                                precise float _25572 = _25561 * _25555;
                                uint _25732;
                                uint _25733;
                                uint _25734;
                                uint _25735;
                                uint _25736;
                                uint _25737;
                                if ((0.01960784383118152618408203125f < _25551) ? (!_25288) : true)
                                {
                                    _25732 = _25287;
                                    _25733 = _25275;
                                    _25734 = 1u | _25211;
                                    _25735 = _23932;
                                    _25736 = _23936;
                                    _25737 = _23941;
                                }
                                else
                                {
                                    float _25581 = mad(asfloat(_25213), 2.0f, -1.0f);
                                    float _25583 = mad(asfloat(_25212), 2.0f, -1.0f);
                                    uint _25592 = asuint(asfloat(table_lists.Load<uint>((min((((_164 + 2112u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                                    bool _25594 = (_25592 >> 31u) != 0u;
                                    uint _25598 = min((_25594 ? HEAP_VIEW_SLOT : _25592), NULL_SLOT);
                                    uint _25602 = min(((_25594 ? (_25592 << 4u) : 0u) + 80u), 2147483584u) >> 2u;
                                    float3 _25612 = asfloat(uint3(heap_ByteAddressBuffer(_25598).Load<uint>(_25602 * 4 + 0), heap_ByteAddressBuffer(_25598).Load<uint>((_25602 + 1u) * 4 + 0), heap_ByteAddressBuffer(_25598).Load<uint>((_25602 + 2u) * 4 + 0)));
                                    float _25613 = _25612.x;
                                    float _25614 = _25612.y;
                                    float _25615 = _25612.z;
                                    precise float _25616 = _25581 * _25581;
                                    float _25619 = asfloat(_25540);
                                    precise float _25620 = _25619 * _25583;
                                    bool _25622 = _25583 == 0.0f;
                                    float _25625 = asfloat(_25532);
                                    precise float _25626 = _25625 * _25583;
                                    float _25632 = mad(asfloat(_25543), _25581, ((_25619 == 0.0f) || _25622) ? 0.0f : _25620);
                                    float _25633 = asfloat(_25533);
                                    precise float _25634 = _25633 * _25583;
                                    float _25639 = mad(asfloat(_25541), _25581, ((_25625 == 0.0f) || _25622) ? 0.0f : _25626);
                                    float _25640 = sqrt(mad(_25583, _25583, (_25581 == 0.0f) ? 0.0f : _25616));
                                    precise float _25641 = _25632 * _25632;
                                    float _25645 = mad(asfloat(_25542), _25581, ((_25633 == 0.0f) || _25622) ? 0.0f : _25634);
                                    precise float _25647 = _25613 * _25640;
                                    float _25654 = log2(clamp(((_25613 == 0.0f) || (_25640 == 0.0f)) ? 0.0f : _25647, 0.0f, 1.0f));
                                    float _25655 = rsqrt(mad(_25645, _25645, mad(_25639, _25639, (_25632 == 0.0f) ? 0.0f : _25641)));
                                    precise float _25656 = _25615 * _25654;
                                    precise float _25661 = (-0.0f) - _25632;
                                    float _25662 = asfloat(_25535);
                                    precise float _25663 = (-0.0f) - _25662;
                                    float _25664 = mad(_25661, _25655, _25663);
                                    precise float _25666 = (-0.0f) - _25639;
                                    float _25667 = asfloat(_25534);
                                    precise float _25668 = (-0.0f) - _25667;
                                    float _25669 = mad(_25666, _25655, _25668);
                                    precise float _25670 = (-0.0f) - _25645;
                                    float _25671 = asfloat(_25536);
                                    precise float _25672 = (-0.0f) - _25671;
                                    float _25673 = mad(_25670, _25655, _25672);
                                    precise float _25674 = _25614 * _25664;
                                    bool _25675 = _25614 == 0.0f;
                                    precise float _25680 = _25614 * _25669;
                                    precise float _25685 = _25614 * _25673;
                                    precise float _25690 = (-0.0f) - exp2(((_25615 == 0.0f) || (_25654 == 0.0f)) ? 0.0f : _25656);
                                    float _25691 = mad(_25690, (_25675 || (_25664 == 0.0f)) ? 0.0f : _25674, mad(_25614, _25664, _25662));
                                    float _25692 = mad(_25690, (_25675 || (_25669 == 0.0f)) ? 0.0f : _25680, mad(_25614, _25669, _25667));
                                    float _25693 = mad(_25690, (_25675 || (_25673 == 0.0f)) ? 0.0f : _25685, mad(_25614, _25673, _25671));
                                    precise float _25694 = _25691 * _25691;
                                    float _25699 = rsqrt(mad(_25693, _25693, mad(_25692, _25692, (_25691 == 0.0f) ? 0.0f : _25694)));
                                    precise float _25700 = (-0.0f) - _23935;
                                    precise float _25702 = (-0.0f) - _23931;
                                    float _25705 = mad(mad(_25691, _25699, _25700), _25551, _23935);
                                    float _25706 = mad(mad(_25692, _25699, _25702), _25551, _23931);
                                    float _25708 = mad(mad(_25693, _25699, _23974), _25551, _23940);
                                    precise float _25709 = _25705 * _25705;
                                    bool _25710 = _25705 == 0.0f;
                                    float _25714 = rsqrt(mad(_25708, _25708, mad(_25706, _25706, _25710 ? 0.0f : _25709)));
                                    precise float _25717 = _25706 * _25714;
                                    bool _25719 = _25714 == 0.0f;
                                    precise float _25723 = _25705 * _25714;
                                    precise float _25727 = _25708 * _25714;
                                    _25732 = asuint(_25714);
                                    _25733 = asuint(_25706);
                                    _25734 = 2053u | _25211;
                                    _25735 = asuint(((_25706 == 0.0f) || _25719) ? 0.0f : _25717);
                                    _25736 = asuint((_25710 || _25719) ? 0.0f : _25723);
                                    _25737 = asuint(((_25708 == 0.0f) || _25719) ? 0.0f : _25727);
                                }
                                _48211 = asuint((_25563 || (_25554 == 0.0f)) ? 0.0f : _25562);
                                _48212 = _25734;
                                _48214 = (uint((_23820 == 0.0f) ? 0.0f : _25262) >> 6u) & 1u;
                                _48215 = _25732;
                                _48216 = _25733;
                                _48217 = _24865;
                                _48218 = asuint(asfloat(heap_ByteAddressBuffer(_25249).Load<uint>((min(((_25277 < _25258) ? 1500u : _25277), 2147483584u) >> 2u) * 4 + 0)));
                                _48219 = asuint((_25563 || _25557) ? 0.0f : _25568);
                                _48220 = asuint((_25563 || (_25555 == 0.0f)) ? 0.0f : _25572);
                                _48221 = _25735;
                                _48222 = _25736;
                                _48223 = _25737;
                            }
                            else
                            {
                                _48211 = _25210;
                                _48212 = _25211;
                                _48214 = 0u;
                                _48215 = _23821;
                                _48216 = _25013;
                                _48217 = 0u;
                                _48218 = 0u;
                                _48219 = _24976;
                                _48220 = _24981;
                                _48221 = _23932;
                                _48222 = _23936;
                                _48223 = _23941;
                            }
                            _25750 = _48211;
                            _25751 = _48212;
                            _25752 = 0u;
                            _25753 = _48214;
                            _25754 = _48215;
                            _25755 = _48216;
                            _25756 = _48217;
                            _25757 = _48218;
                            _25758 = _48219;
                            _25759 = _48220;
                            _25760 = _48221;
                            _25761 = _48222;
                            _25762 = _48223;
                        }
                        else
                        {
                            _25750 = _25210;
                            _25751 = _25211;
                            _25752 = _25212;
                            _25753 = _25238;
                            _25754 = _23821;
                            _25755 = _25013;
                            _25756 = _25214;
                            _25757 = _25215;
                            _25758 = _24976;
                            _25759 = _24981;
                            _25760 = _23932;
                            _25761 = _23936;
                            _25762 = _23941;
                        }
                        uint _25820;
                        uint _25821;
                        uint _25822;
                        uint _25823;
                        uint _25824;
                        uint _25825;
                        uint _25826;
                        uint _25827;
                        uint _25828;
                        uint _25829;
                        uint _25830;
                        if (_25240)
                        {
                            _25820 = _25750;
                            _25821 = _25751;
                            _25822 = _25752;
                            _25823 = _25753;
                            _25824 = _25756;
                            _25825 = _25757;
                            _25826 = _25758;
                            _25827 = _25759;
                            _25828 = _25760;
                            _25829 = _25761;
                            _25830 = _25762;
                        }
                        else
                        {
                            precise float _25763 = 255.0f * _25011;
                            uint _25766 = 16u | _25751;
                            uint _25767 = uint((_25011 == 0.0f) ? 0.0f : _25763);
                            uint _25769 = 127u & _25767;
                            uint _25771 = (_25767 & 128u) | _25237;
                            bool _25772 = 0u != _25771;
                            float _25773 = asfloat(_25754);
                            precise float _25774 = 255.0f * _25773;
                            uint _25784 = _25772 ? (((_25772 ? uint(asfloat(_25772 ? asuint((_25773 == 0.0f) ? 0.0f : _25774) : _25771)) : _25771) >> 6u) & 1u) : 0u;
                            uint _48200;
                            uint _48201;
                            uint _48202;
                            uint _48203;
                            uint _48204;
                            uint _48205;
                            uint _48206;
                            uint _48207;
                            uint _48208;
                            uint _48209;
                            uint _48210;
                            if (_25239)
                            {
                                precise float _25786 = asfloat(_25758) - _23935;
                                precise float _25788 = asfloat(_25750) - _23931;
                                float _25789 = asfloat(_25239 ? _24865 : 0u);
                                float _25790 = mad(_25789, _25786, _23935);
                                precise float _25792 = asfloat(_25759) - _23940;
                                float _25793 = mad(_25789, _25788, _23931);
                                precise float _25794 = _25790 * _25790;
                                bool _25795 = _25790 == 0.0f;
                                float _25797 = mad(_25789, _25792, _23940);
                                float _25800 = rsqrt(mad(_25797, _25797, mad(_25793, _25793, _25795 ? 0.0f : _25794)));
                                precise float _25801 = _25800 * _25793;
                                bool _25802 = _25800 == 0.0f;
                                precise float _25807 = _25800 * _25790;
                                precise float _25811 = _25800 * _25797;
                                _48200 = asuint((_25802 || (_25793 == 0.0f)) ? 0.0f : _25801);
                                _48201 = _25766;
                                _48202 = _25017;
                                _48203 = _25784;
                                _48204 = _24865;
                                _48205 = _25769;
                                _48206 = asuint((_25802 || _25795) ? 0.0f : _25807);
                                _48207 = asuint((_25802 || (_25797 == 0.0f)) ? 0.0f : _25811);
                                _48208 = _23932;
                                _48209 = _23936;
                                _48210 = _23941;
                            }
                            else
                            {
                                _48200 = _25750;
                                _48201 = _25766;
                                _48202 = _25017;
                                _48203 = _25784;
                                _48204 = 0u;
                                _48205 = _25769;
                                _48206 = _25758;
                                _48207 = _25759;
                                _48208 = _23932;
                                _48209 = _23936;
                                _48210 = _23941;
                            }
                            _25820 = _48200;
                            _25821 = _48201;
                            _25822 = _48202;
                            _25823 = _48203;
                            _25824 = _48204;
                            _25825 = _48205;
                            _25826 = _48206;
                            _25827 = _48207;
                            _25828 = _48208;
                            _25829 = _48209;
                            _25830 = _48210;
                        }
                        uint _48186;
                        uint _48188;
                        uint _48190;
                        uint _48192;
                        uint _48194;
                        uint _48196;
                        uint _48198;
                        if ((0u != _25823) ? (!(0u != ((_25821 & 1024u) | _25237))) : true)
                        {
                            _48186 = _25821;
                            _48188 = _25755;
                            _48190 = _25822;
                            _48192 = _25825;
                            _48194 = _25828;
                            _48196 = _25829;
                            _48198 = _25830;
                        }
                        else
                        {
                            float _25838 = asfloat(_25829);
                            precise float _25839 = asfloat(_25826) - _25838;
                            float _25841 = asfloat(_25828);
                            precise float _25842 = asfloat(_25820) - _25841;
                            float _25843 = asfloat(_25824);
                            float _25844 = mad(_25843, _25839, _25838);
                            float _25846 = asfloat(_25830);
                            precise float _25847 = asfloat(_25827) - _25846;
                            float _25848 = mad(_25843, _25842, _25841);
                            precise float _25849 = _25844 * _25844;
                            bool _25850 = _25844 == 0.0f;
                            float _25852 = mad(_25843, _25847, _25846);
                            float _25855 = rsqrt(mad(_25852, _25852, mad(_25848, _25848, _25850 ? 0.0f : _25849)));
                            precise float _25856 = _25855 * _25848;
                            bool _25857 = _25855 == 0.0f;
                            precise float _25862 = _25855 * _25844;
                            precise float _25866 = _25855 * _25852;
                            _48186 = _25821;
                            _48188 = _25755;
                            _48190 = _25822;
                            _48192 = _25825;
                            _48194 = asuint((_25857 || (_25848 == 0.0f)) ? 0.0f : _25856);
                            _48196 = asuint((_25857 || _25850) ? 0.0f : _25862);
                            _48198 = asuint((_25857 || (_25852 == 0.0f)) ? 0.0f : _25866);
                        }
                        _48187 = _48186;
                        _48189 = _48188;
                        _48191 = _48190;
                        _48193 = _48192;
                        _48195 = _48194;
                        _48197 = _48196;
                        _48199 = _48198;
                    }
                    _25878 = _48187;
                    _25879 = _48189;
                    _25880 = _48191;
                    _25881 = _48193;
                    _25882 = _48195;
                    _25883 = _48197;
                    _25884 = _48199;
                }
                else
                {
                    _25878 = _24607;
                    _25879 = asuint(_24964);
                    _25880 = _24460;
                    _25881 = 0u;
                    _25882 = _23932;
                    _25883 = _23936;
                    _25884 = _23941;
                }
                precise float _25885 = _24231.x - _24233;
                float _25886 = mad(_25885, _24261, _24233);
                uint _25917;
                if (_24273)
                {
                    uint _25892 = asuint(asfloat(table_lists.Load<uint>((_169 >> 2u) * 4 + 0)));
                    bool _25894 = (_25892 >> 31u) != 0u;
                    uint _25898 = min((_25894 ? HEAP_VIEW_SLOT : _25892), NULL_SLOT);
                    uint _25902 = min(((_25894 ? (_25892 << 4u) : 0u) + 192u), 2147483584u) >> 2u;
                    float2 _25909 = asfloat(uint2(heap_ByteAddressBuffer(_25898).Load<uint>(_25902 * 4 + 0), heap_ByteAddressBuffer(_25898).Load<uint>((_25902 + 1u) * 4 + 0)));
                    float _25911 = _25909.y;
                    precise float _25912 = _25909.x - _25911;
                    precise float _25913 = _25911 - _25886;
                    _25917 = asuint(mad(mad(_25912, _24261, _25913), _24272, _25886));
                }
                else
                {
                    _25917 = asuint(_25886);
                }
                precise float _25918 = _24562 * _23935;
                bool _25919 = _24562 == 0.0f;
                float _25922 = asfloat(_25880);
                float _25925 = mad(_24553, _23940, mad(_24551, _23931, (_25919 || _23944) ? 0.0f : _25918));
                uint _37787;
                uint _37788;
                uint _37789;
                uint _37790;
                uint _37791;
                bool _47520;
                bool _48953;
                if (countbits(WaveActiveBallot((0.0f == _25922) ? (!(0.0f >= _25925)) : true).x) != 0u)
                {
                    float _25941 = asfloat(_25883);
                    precise float _25942 = _24985 * _25941;
                    bool _25948 = 0.0f < _25922;
                    precise float _25949 = 0.0024999999441206455230712890625f * _23837;
                    float _25956 = mad(((_24956 == 0.0f) || _24983) ? 0.0f : _24991, asfloat(_25884), mad(((_24952 == 0.0f) || _24983) ? 0.0f : _24987, asfloat(_25882), ((_24985 == 0.0f) || (_25941 == 0.0f)) ? 0.0f : _25942));
                    precise float _25957 = _25956 * _25956;
                    float _25959 = (_25956 == 0.0f) ? 0.0f : _25957;
                    uint _25963 = asuint(heap_Texture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((_293 >> 2u) * 4 + 0))), NULL_SLOT)).Load(int3(uint2(_249, _250), 0u)).y);
                    precise float _25964 = (-0.0f) - _25959;
                    float _25966 = clamp(mad(_25964, _25959, 1.0f), 0.0f, 1.0f);
                    uint _25971 = asuint(asfloat(table_lists.Load<uint>((_24487 >> 2u) * 4 + 0)));
                    bool _25973 = (_25971 >> 31u) != 0u;
                    uint _25977 = min((_25973 ? HEAP_VIEW_SLOT : _25971), NULL_SLOT);
                    uint _25981 = min(((_25973 ? (_25971 << 4u) : 0u) + 256u), 2147483584u) >> 2u;
                    float2 _25988 = asfloat(uint2(heap_ByteAddressBuffer(_25977).Load<uint>(_25981 * 4 + 0), heap_ByteAddressBuffer(_25977).Load<uint>((_25981 + 1u) * 4 + 0)));
                    float _25989 = _25988.x;
                    uint _25991 = 7u & _25963;
                    bool _25993 = 5u != _25991;
                    bool _25997 = 1u == (3u & _25963);
                    float _25998 = asfloat((_25948 && ((0u == (3104u & _25878)) && _25993)) ? 1000593162u : 981668463u);
                    float _25999 = mad((_24342 == 0.0f) ? 0.0f : _24348, _25998, _25998);
                    uint _26000 = _25997 ? 0u : asuint(_23840 ? 0.0f : _25949);
                    precise float _26001 = _25999 * _25966;
                    float _26005 = ((_25999 == 0.0f) || (_25966 == 0.0f)) ? 0.0f : _26001;
                    uint _26006 = asuint(_26005);
                    float _26014 = (((_26006 | _26000) & 2147483647u) == 0u) ? asfloat(_26006 & _26000) : max(_26005, asfloat(_26000));
                    uint _26016 = asuint(mad(_26014, _23931, _23842));
                    uint _26018 = asuint(mad(_26014, _23935, _23914));
                    uint _26020 = asuint(mad(_26014, _23940, _23846));
                    uint _26021 = _24273 ? 16u : 32u;
                    uint _26136;
                    if (_25989 <= _23837)
                    {
                        uint _26027 = asuint(asfloat(table_lists.Load<uint>((_23663 >> 2u) * 4 + 0)));
                        uint _26028 = min(_26027, NULL_SLOT);
                        uint _26037 = asuint(asfloat(view_shifts.Load<uint>((min((min(_26027, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                        uint _26038 = 1532u + _26037;
                        uint _26047 = 1536u + _26037;
                        uint _26056 = 1520u + _26037;
                        float _26067 = float(asuint(asfloat(heap_ByteAddressBuffer(_26028).Load<uint>((min(((_26038 < _26037) ? 1532u : _26038), 2147483584u) >> 2u) * 4 + 0))) + _249);
                        float _26068 = float(asuint(asfloat(heap_ByteAddressBuffer(_26028).Load<uint>((min(((_26047 < _26037) ? 1536u : _26047), 2147483584u) >> 2u) * 4 + 0))) + _250);
                        precise float _26069 = 0.3333333432674407958984375f * _26067;
                        float _26071 = (_26067 == 0.0f) ? 0.0f : _26069;
                        precise float _26072 = 0.3333333432674407958984375f * _26068;
                        float _26074 = (_26068 == 0.0f) ? 0.0f : _26072;
                        float _26075 = frac(_26071);
                        float _26077 = (_26075 >= 1.0f) ? 0.999999940395355224609375f : _26075;
                        precise float _26078 = (-0.0f) - _26071;
                        precise float _26080 = (-0.0f) - _26077;
                        float _26081 = (_26071 >= _26078) ? _26077 : _26080;
                        float _26082 = frac(_26074);
                        float _26084 = (_26082 >= 1.0f) ? 0.999999940395355224609375f : _26082;
                        precise float _26085 = (-0.0f) - _26074;
                        precise float _26087 = 3.0f * _26081;
                        precise float _26090 = (-0.0f) - _26084;
                        uint _26094 = asuint(asfloat(heap_ByteAddressBuffer(_26028).Load<uint>((min(((_26056 < _26037) ? 1520u : _26056), 2147483584u) >> 2u) * 4 + 0))) + uint(int(mad(9.0f, (_26074 >= _26085) ? _26084 : _26090, (_26081 == 0.0f) ? 0.0f : _26087)));
                        uint _26099 = uint((954437177ull * uint64_t(_26094)) >> 32ull) >> 1u;
                        uint _26102 = _26094 - ((_26099 << 3u) + _26099);
                        bool _26103 = 0u != _26102;
                        float _26117 = asfloat(_26103 ? asuint(float((_26103 ? ((407331666u >> ((_26103 ? (28u & (_26103 ? ((_26102 << 2u) + 28u) : 1063675494u)) : 1063675494u) & 31u)) & 15u) : 1063675494u) & 255u)) : 1063675494u);
                        precise float _26118 = 0.100000001490116119384765625f * _26117;
                        precise float _26123 = _25988.y - _25989;
                        precise float _26124 = _23837 - _25989;
                        precise float _26125 = 1.0f / _26123;
                        precise float _26126 = _26124 * _26125;
                        _26136 = ((asfloat(_26103 ? asuint((_26117 == 0.0f) ? 0.0f : _26118) : 1063675494u) > clamp(((_26124 == 0.0f) || (_26125 == 0.0f)) ? 0.0f : _26126, 0.0f, 1.0f)) ? 0u : 128u) | _26021;
                    }
                    else
                    {
                        _26136 = _26021;
                    }
                    bool _26137 = 0.0f > _25925;
                    uint _26281;
                    uint _26282;
                    uint _26283;
                    if (_25948 ? (_25993 ? (!_26137) : true) : true)
                    {
                        _26281 = _26016;
                        _26282 = _26018;
                        _26283 = _26020;
                    }
                    else
                    {
                        uint _26210;
                        if (0u == _25991)
                        {
                            uint _26150 = asuint(asfloat(table_lists.Load<uint>((min((((_164 + 608u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                            uint _26151 = min(_26150, NULL_SLOT);
                            uint _26160 = asuint(asfloat(view_shifts.Load<uint>((min((min(_26150, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                            uint _26162 = (((uint((_23823 == 0.0f) ? 0.0f : _24478) << 8u) | uint((_23822 == 0.0f) ? 0.0f : _24475)) * 48u) + 12u;
                            uint _26163 = _26162 + _26160;
                            uint _26180 = asuint(asfloat(table_lists.Load<uint>((min((((_164 + 96u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                            uint _26181 = min(_26180, NULL_SLOT);
                            uint _26190 = asuint(asfloat(view_shifts.Load<uint>((min((min(_26180, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                            uint _26193 = ((asuint(asfloat(heap_ByteAddressBuffer(_26151).Load<uint>((min(((_26163 < _26160) ? _26162 : _26163), 2147483584u) >> 2u) * 4 + 0))) >> 16u) * 32u) + 24u;
                            uint _26194 = _26193 + _26190;
                            _26210 = (_25948 && (_25993 && (_26137 && (1u == (1u & (asuint(asfloat(heap_ByteAddressBuffer(_26181).Load<uint>((min(((_26194 < _26190) ? _26193 : _26194), 2147483584u) >> 2u) * 4 + 0))) >> 20u)))))) ? 4294967295u : 0u;
                        }
                        else
                        {
                            _26210 = 0u;
                        }
                        uint _48183;
                        uint _48184;
                        uint _48185;
                        if (4294967295u == _26210)
                        {
                            _48183 = _26016;
                            _48184 = _26018;
                            _48185 = _26020;
                        }
                        else
                        {
                            uint _26272;
                            if (0u != _25881)
                            {
                                uint _26222 = asuint(asfloat(table_lists.Load<uint>((min((((_164 + 640u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                                uint _26223 = min(_26222, NULL_SLOT);
                                uint _26232 = asuint(asfloat(view_shifts.Load<uint>((min((min(_26222, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                                precise float _26233 = 1.0f - _25922;
                                float _26234 = log2(_26233);
                                uint _26235 = _25881 * 48u;
                                uint _26236 = _26235 + 36u;
                                uint _26237 = _26236 + _26232;
                                float _26244 = asfloat(heap_ByteAddressBuffer(_26223).Load<uint>((min(((_26237 < _26232) ? _26236 : _26237), 2147483584u) >> 2u) * 4 + 0));
                                uint _26245 = _26235 + 40u;
                                uint _26246 = _26245 + _26232;
                                float _26253 = asfloat(heap_ByteAddressBuffer(_26223).Load<uint>((min(((_26246 < _26232) ? _26245 : _26246), 2147483584u) >> 2u) * 4 + 0));
                                uint _26254 = _26235 + 44u;
                                uint _26255 = _26254 + _26232;
                                precise float _26263 = _26234 * _26244;
                                precise float _26268 = asfloat(heap_ByteAddressBuffer(_26223).Load<uint>((min(((_26255 < _26232) ? _26254 : _26255), 2147483584u) >> 2u) * 4 + 0)) - _26253;
                                _26272 = asuint(mad(exp2(((_26234 == 0.0f) || (_26244 == 0.0f)) ? 0.0f : _26263), _26268, _26253));
                            }
                            else
                            {
                                _26272 = _25997 ? 1022739087u : 1036831949u;
                            }
                            precise float _26274 = (-0.0f) - asfloat(_26272);
                            _48183 = asuint(mad(_26274, _23931, _23842));
                            _48184 = asuint(mad(_26274, _23935, _23914));
                            _48185 = asuint(mad(_26274, _23940, _23846));
                        }
                        _26281 = _48183;
                        _26282 = _48184;
                        _26283 = _48185;
                    }
                    float _26284 = abs(_25925);
                    uint _26286 = asuint(_26284);
                    float _26293 = asfloat(_23942 ? asuint(mad(0.5f, asfloat(_23942 ? asuint(((_23967 & 2147483647u) == 0u) ? asfloat(_23967) : min(_23963, _23964)) : asuint(_23915)), asfloat(_23942 ? asuint((_24006 == 0.0f) ? 0.0f : _24007) : 0u))) : 0u);
                    precise float _26294 = _26293 + _23280;
                    uint _26295 = asuint(_26294);
                    precise float _26296 = 8.5f + _26293;
                    precise float _26297 = (-140.0f) + _23837;
                    precise float _26298 = 1.0f / ((((1036831949u | _26286) & 2147483647u) == 0u) ? asfloat(1036831949u & _26286) : max(0.100000001490116119384765625f, _26284));
                    uint4 _26299 = WaveActiveBallot(true);
                    precise float _26302 = 0.01666666753590106964111328125f * _26297;
                    float _26305 = clamp((_26297 == 0.0f) ? 0.0f : _26302, 0.0f, 1.0f);
                    float _26312 = (((981668463u | _26295) & 2147483647u) == 0u) ? asfloat(981668463u & _26295) : max(0.001000000047497451305389404296875f, _26294);
                    precise float _26313 = (-2.0f) * _26305;
                    precise float _26314 = _26313 + 3.0f;
                    precise float _26315 = _26305 * _26305;
                    float _26317 = (_26305 == 0.0f) ? 0.0f : _26315;
                    uint _26319 = _271 & 65535u;
                    precise float _26320 = (-5.0f) * _26317;
                    uint64_t _26327 = (uint64_t(_267) | (uint64_t(_26319) << 32ull)) >> 8ull;
                    uint _26328 = uint(_26327);
                    precise float _26331 = mad(0.20000000298023223876953125f, _26298, _26296) + _26312;
                    float _26332 = mad((_26317 == 0.0f) ? 0.0f : _26320, _26314, _26331);
                    uint _26333 = WaveReadLaneAt(_26328, firstbitlow(_26299.x));
                    uint _26340 = countbits((WaveGetLaneIndex() >= 32u) ? 4294967295u : ((1u << (WaveGetLaneIndex() & 31u)) - 1u));
                    uint64_t _26342 = uint64_t(_26333) << 8ull;
                    uint _26346 = uint(_26342) | 48u;
                    uint _26351 = min(((_26346 >> 16u) | ((uint(_26342 >> 32ull) & 255u) << 16u)), 2097151u);
                    uint _26354 = min((_26351 << 3u), 2147483584u) >> 2u;
                    float2 _26361 = asfloat(uint2(0u, 0u));
                    uint _26364 = asuint(_26361.x);
                    uint _26374 = min((_272 + _26364), NULL_SLOT);
                    uint _26383 = 1u;
                    bool _26384 = int(_26383) > int(0u);
                    uint4 _26385 = WaveActiveBallot(_26384);
                    uint _26386 = _26385.x;
                    uint _29665;
                    uint _29666;
                    uint _29667;
                    uint _29668;
                    uint _29669;
                    uint _29670;
                    uint _29671;
                    uint _29672;
                    uint _29673;
                    bool _47522;
                    bool _48940;
                    if (_26384)
                    {
                        // site 3 (console E 0xb528, X 0xc3e8): the walk is a host ray query of scene0; the root load before
                        // it (header +48) is the constant 1. The header comment says what each value is.
                        {
                            float3 rq_origin = float3(asfloat(_26281), asfloat(_26282), asfloat(_26283));
                            float3 rq_direction = float3(_24551, _24562, _24553);
                            float rq_tmin = max(_26312, 0.0f);
                            float rq_tmax = asfloat(1166016512u);
                            bool rq_hit = false;
                            float rq_t = 0.0f;
                            float2 rq_bary = 0.0f.xx;
                            bool rq_front = false;
                            uint rq_count = 0u;
                            if ((rq_tmin < rq_tmax) && !isnan(_26312) && !any(isnan(rq_origin)) && !any(isnan(rq_direction)))
                            {
                                RayQuery<RAY_FLAG_ACCEPT_FIRST_HIT_AND_END_SEARCH | RAY_FLAG_SKIP_PROCEDURAL_PRIMITIVES> rq;
                                RayDesc rq_ray = { rq_origin, rq_tmin, rq_direction, rq_tmax };
                                rq.TraceRayInline(scene0, RAY_FLAG_ACCEPT_FIRST_HIT_AND_END_SEARCH | RAY_FLAG_SKIP_PROCEDURAL_PRIMITIVES, 0xE5u, rq_ray);
                                while (rq.Proceed())
                                {
                                    // the walk's stop (console 0xc304): the lane leaves where 65535u > its count of passes fails
                                    if (!(65535u > rq_count))
                                    {
                                        rq.Abort();
                                        break;
                                    }
                                    rq_count = rq_count + 1u;
                                    // a non-opaque candidate: the body decides; its commit ends the walk (accept-first)
                                    if ((rq.CandidateType() == CANDIDATE_NON_OPAQUE_TRIANGLE) && site3_commits(rq.CandidateTriangleRayT(),
                                        rq.CandidateInstanceID(), rq.CandidateInstanceContributionToHitGroupIndex(), rq.CandidateGeometryIndex(), _164, _24553, _26283, _24562, _26282, _24551, _26281, _64))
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
                            _29665 = rq_hit ? asuint(rq_bary.x) : 0u; // v36 BaryI
                            _29666 = rq_hit ? asuint(rq_bary.y) : 0u; // v37 BaryJ
                            _29667 = rq_count; // v40 count
                            _29668 = rq_hit ? 1u : 0u; // v41 Hit
                            _29669 = rq_hit ? 1u : 0u; // v42 Instance
                            _29670 = rq_hit ? asuint(rq_t) : 1166016512u; // v44 CommittedTOrEntry
                            _29671 = rq_hit ? (rq_front ? 254u : 255u) : 0u; // v46 HitKind
                            _29672 = _24986; // the walk's scratch: its value at E
                            _29673 = _25879; // the walk's scratch: its value at E
                            _48940 = _48937; // as at a walk left normally
                            _47522 = true; // as at a walk left normally
                        }
                    }
                    else
                    {
                        _29665 = 0u;
                        _29666 = 0u;
                        _29667 = 0u;
                        _29668 = 0u;
                        _29669 = 0u;
                        _29670 = 1166016512u;
                        _29671 = 0u;
                        _29672 = _24986;
                        _29673 = _25879;
                        _48940 = _48937;
                        _47522 = true;
                    }
                    uint _47785;
                    uint _47789;
                    uint _47793;
                    uint _47797;
                    uint _47801;
                    bool _48952;
                    bool _48974;
                    if (_47522)
                    {
                        uint _33316;
                        uint _33317;
                        uint _33318;
                        uint _33319;
                        uint _33320;
                        uint _33321;
                        uint _33322;
                        uint _33323;
                        uint _33324;
                        uint _33325;
                        uint _33326;
                        uint _33327;
                        bool _47538;
                        bool _48946;
                        if (0u != _29668)
                        {
                            uint _29676 = _267 & 4294967040u;
                            uint _29677 = _26319 & 255u;
                            uint64_t _29679 = uint64_t(_29669 >> 3u) << 6ull;
                            uint _29680 = uint(_29679);
                            uint _29683 = _29680 + _29676;
                            uint _29689 = 52u | _29683;
                            uint _29692 = (((_29677 + uint(_29679 >> 32ull)) + uint(_29683 < _29680)) & 255u) << 16u;
                            uint _29694 = min(((_29689 >> 16u) | _29692), 2097151u);
                            uint _29697 = min((_29694 << 3u), 2147483584u) >> 2u;
                            float2 _29704 = asfloat(uint2(0u, 0u));
                            uint _29707 = asuint(_29704.x);
                            uint _29717 = min((_272 + _29707), NULL_SLOT);
                            uint _29724 = rt_contribution;
                            uint _29820;
                            uint _29821;
                            if (!(0u != _29669))
                            {
                                _29820 = 0u;
                                _29821 = _29672;
                            }
                            else
                            {
                                uint _29729 = 60u | _29683;
                                uint _29732 = min(((_29729 >> 16u) | _29692), 2097151u);
                                uint _29735 = min((_29732 << 3u), 2147483584u) >> 2u;
                                float2 _29742 = asfloat(uint2(0u, 0u));
                                uint _29745 = asuint(_29742.x);
                                uint _29755 = min((_272 + _29745), NULL_SLOT);
                                uint _29762 = 0u;
                                uint64_t _29767 = uint64_t(_29668 >> 3u) << 6ull;
                                uint _29770 = uint(_29767 >> 32ull);
                                uint64_t _29772 = uint64_t(asuint(asfloat(_29762))) << 8ull;
                                uint _29773 = uint(_29772);
                                uint _29776 = _29773 + uint(_29767);
                                uint _29781 = 48u | _29776;
                                uint _29786 = min(((_29781 >> 16u) | ((((uint(_29772 >> 32ull) + _29770) + uint(_29776 < _29773)) & 255u) << 16u)), 2097151u);
                                uint _29789 = min((_29786 << 3u), 2147483584u) >> 2u;
                                float2 _29796 = asfloat(uint2(0u, 0u));
                                uint _29799 = asuint(_29796.x);
                                uint _29809 = min((_272 + _29799), NULL_SLOT);
                                _29820 = asuint(asfloat((rt_geometry << 8u))) >> 8u;
                                _29821 = _29770;
                            }
                            bool _29822 = 254u != _29671;
                            float _29823 = asfloat(_29670);
                            bool _29824 = 0.4000000059604644775390625f > _29823;
                            uint _29825 = _29820 + (16383u & asuint(asfloat(_29724)));
                            uint _47931;
                            uint _47934;
                            uint _47937;
                            uint _47940;
                            uint _47943;
                            uint _47946;
                            uint _47949;
                            uint _47952;
                            uint _47955;
                            uint _47958;
                            uint _47961;
                            uint _47964;
                            bool _48945;
                            bool _48980;
                            if (_29822 ? (!_29824) : true)
                            {
                                _47931 = _29670;
                                _47934 = _29665;
                                _47937 = _29666;
                                _47940 = _29667;
                                _47943 = _29668;
                                _47946 = _29669;
                                _47949 = _29825;
                                _47952 = _29670;
                                _47955 = _29821;
                                _47958 = _29673;
                                _47961 = _23130;
                                _47964 = _23131;
                                _48945 = _48940;
                                _48980 = true;
                            }
                            else
                            {
                                uint _29831 = min((((_164 + 256u) >> 5u) << 2u), 2147483584u);
                                uint _29836 = asuint(asfloat(table_lists.Load<uint>((_29831 >> 2u) * 4 + 0)));
                                uint _29837 = min(_29836, NULL_SLOT);
                                uint _29846 = asuint(asfloat(view_shifts.Load<uint>((min((min(_29836, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                                uint _29847 = _29825 * 116u;
                                uint _29848 = _29847 + _29846;
                                uint _47930;
                                uint _47933;
                                uint _47936;
                                uint _47939;
                                uint _47942;
                                uint _47945;
                                uint _47948;
                                uint _47951;
                                uint _47954;
                                uint _47957;
                                uint _47960;
                                uint _47963;
                                bool _48944;
                                bool _48979;
                                if (1u == (1u & (asuint(asfloat(heap_ByteAddressBuffer(_29837).Load<uint>((min(((_29848 < _29846) ? _29847 : _29848), 2147483584u) >> 2u) * 4 + 0))) >> 13u)))
                                {
                                    bool _29860 = _29822 && _29824;
                                    uint4 _29861 = WaveActiveBallot(_29860);
                                    uint _29864 = WaveReadLaneAt(_26328, firstbitlow(_29861.x));
                                    precise float _29865 = 0.001000000047497451305389404296875f + _29823;
                                    uint64_t _29867 = uint64_t(_29864) << 8ull;
                                    float _29872 = mad(_29865, _24553, asfloat(_26283));
                                    uint _29873 = uint(_29867) | 48u;
                                    float _29875 = mad(_29865, _24562, asfloat(_26282));
                                    uint _29880 = min(((_29873 >> 16u) | ((uint(_29867 >> 32ull) & 255u) << 16u)), 2097151u);
                                    uint _29883 = min((_29880 << 3u), 2147483584u) >> 2u;
                                    float2 _29890 = asfloat(uint2(0u, 0u));
                                    uint _29893 = asuint(_29890.x);
                                    uint _29903 = min((_272 + _29893), NULL_SLOT);
                                    uint _29912 = 1u;
                                    float _29914 = mad(_29865, _24551, asfloat(_26281));
                                    bool _29915 = int(_29912) > int(0u);
                                    uint4 _29918 = WaveActiveBallot(_29822 && (_29824 && _29915));
                                    uint _29919 = _29918.x;
                                    uint _33295;
                                    uint _33296;
                                    uint _33297;
                                    uint _33298;
                                    uint _33299;
                                    uint _33300;
                                    uint _33301;
                                    uint _33302;
                                    uint _33303;
                                    uint _33304;
                                    bool _47540;
                                    bool _48943;
                                    if (_29915)
                                    {
                                        // site 4 (console E 0xc5d8, X 0xd460): the walk is a host ray query of scene0; the root load before
                                        // it (header +48) is the constant 1. The header comment says what each value is.
                                        {
                                            float3 rq_origin = float3(_29914, _29875, _29872);
                                            float3 rq_direction = float3(_24551, _24562, _24553);
                                            float rq_tmin = max(_26312, 0.0f);
                                            float rq_tmax = asfloat(1166016512u);
                                            bool rq_hit = false;
                                            float rq_t = 0.0f;
                                            float2 rq_bary = 0.0f.xx;
                                            bool rq_front = false;
                                            uint rq_count = 0u;
                                            if ((rq_tmin < rq_tmax) && !isnan(_26312) && !any(isnan(rq_origin)) && !any(isnan(rq_direction)))
                                            {
                                                RayQuery<RAY_FLAG_ACCEPT_FIRST_HIT_AND_END_SEARCH | RAY_FLAG_SKIP_PROCEDURAL_PRIMITIVES> rq;
                                                RayDesc rq_ray = { rq_origin, rq_tmin, rq_direction, rq_tmax };
                                                rq.TraceRayInline(scene0, RAY_FLAG_ACCEPT_FIRST_HIT_AND_END_SEARCH | RAY_FLAG_SKIP_PROCEDURAL_PRIMITIVES, 0xE5u, rq_ray);
                                                while (rq.Proceed())
                                                {
                                                    // the walk's stop (console 0xd38c): the lane leaves where 65535u > its count of passes fails
                                                    if (!(65535u > rq_count))
                                                    {
                                                        rq.Abort();
                                                        break;
                                                    }
                                                    rq_count = rq_count + 1u;
                                                    // a non-opaque candidate: the body decides; its commit ends the walk (accept-first)
                                                    if ((rq.CandidateType() == CANDIDATE_NON_OPAQUE_TRIANGLE) && site4_commits(rq.CandidateTriangleRayT(),
                                                        rq.CandidateInstanceID(), rq.CandidateInstanceContributionToHitGroupIndex(), rq.CandidateGeometryIndex(), _29831, _24553, _29872, _24562, _29875, _24551, _29914, _164, _64))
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
                                            _33295 = rq_hit ? asuint(rq_bary.x) : _29665; // v36 BaryI
                                            _33296 = rq_hit ? asuint(rq_bary.y) : _29666; // v37 BaryJ
                                            _33297 = rq_count; // v40 count
                                            _33298 = rq_hit ? 1u : 0u; // v41 Hit
                                            _33299 = rq_hit ? 1u : 0u; // v42 Instance
                                            _33300 = rq_hit ? asuint(rq_t) : 1166016512u; // v46 CommittedTOrEntry
                                            _33301 = _29821; // the walk's scratch: its value at E
                                            _33302 = _29673; // the walk's scratch: its value at E
                                            _33303 = _23130; // the walk's scratch: its value at E
                                            _33304 = _23131; // the walk's scratch: its value at E
                                            _48943 = _48940; // as at a walk left normally
                                            _47540 = true; // as at a walk left normally
                                        }
                                    }
                                    else
                                    {
                                        _33295 = _29665;
                                        _33296 = _29666;
                                        _33297 = 0u;
                                        _33298 = 0u;
                                        _33299 = 0u;
                                        _33300 = 1166016512u;
                                        _33301 = _29821;
                                        _33302 = _29673;
                                        _33303 = _23130;
                                        _33304 = _23131;
                                        _48943 = _48940;
                                        _47540 = true;
                                    }
                                    uint _47929;
                                    uint _47932;
                                    uint _47935;
                                    uint _47938;
                                    uint _47941;
                                    uint _47944;
                                    uint _47947;
                                    uint _47950;
                                    uint _47953;
                                    uint _47956;
                                    uint _47959;
                                    uint _47962;
                                    bool _48978;
                                    if (_47540)
                                    {
                                        _47929 = 3296329728u;
                                        _47932 = _33295;
                                        _47935 = _33296;
                                        _47938 = _33297;
                                        _47941 = _33298;
                                        _47944 = _33299;
                                        _47947 = _29825;
                                        _47950 = _33300;
                                        _47953 = _33301;
                                        _47956 = _33302;
                                        _47959 = _33303;
                                        _47962 = _33304;
                                        _48978 = true;
                                    }
                                    else
                                    {
                                        _47929 = _189;
                                        _47932 = _189;
                                        _47935 = _189;
                                        _47938 = _189;
                                        _47941 = _189;
                                        _47944 = _189;
                                        _47947 = _189;
                                        _47950 = _189;
                                        _47953 = _189;
                                        _47956 = _189;
                                        _47959 = _189;
                                        _47962 = _189;
                                        _48978 = false;
                                    }
                                    _47930 = _47929;
                                    _47933 = _47932;
                                    _47936 = _47935;
                                    _47939 = _47938;
                                    _47942 = _47941;
                                    _47945 = _47944;
                                    _47948 = _47947;
                                    _47951 = _47950;
                                    _47954 = _47953;
                                    _47957 = _47956;
                                    _47960 = _47959;
                                    _47963 = _47962;
                                    _48944 = _48943;
                                    _48979 = _48978;
                                }
                                else
                                {
                                    _47930 = _29670;
                                    _47933 = _29665;
                                    _47936 = _29666;
                                    _47939 = _29667;
                                    _47942 = _29668;
                                    _47945 = _29669;
                                    _47948 = _29825;
                                    _47951 = _29670;
                                    _47954 = _29821;
                                    _47957 = _29673;
                                    _47960 = _23130;
                                    _47963 = _23131;
                                    _48944 = _48940;
                                    _48979 = true;
                                }
                                _47931 = _47930;
                                _47934 = _47933;
                                _47937 = _47936;
                                _47940 = _47939;
                                _47943 = _47942;
                                _47946 = _47945;
                                _47949 = _47948;
                                _47952 = _47951;
                                _47955 = _47954;
                                _47958 = _47957;
                                _47961 = _47960;
                                _47964 = _47963;
                                _48945 = _48944;
                                _48980 = _48979;
                            }
                            _33316 = _47931;
                            _33317 = _47934;
                            _33318 = _47937;
                            _33319 = _47940;
                            _33320 = _47943;
                            _33321 = _47946;
                            _33322 = _47949;
                            _33323 = _47952;
                            _33324 = _47955;
                            _33325 = _47958;
                            _33326 = _47961;
                            _33327 = _47964;
                            _48946 = _48945;
                            _47538 = _48980;
                        }
                        else
                        {
                            _33316 = 3296329728u;
                            _33317 = _29665;
                            _33318 = _29666;
                            _33319 = _29667;
                            _33320 = _29668;
                            _33321 = _29669;
                            _33322 = 0u;
                            _33323 = _29670;
                            _33324 = _29672;
                            _33325 = _29673;
                            _33326 = _23130;
                            _33327 = _23131;
                            _48946 = _48940;
                            _47538 = true;
                        }
                        uint _47784;
                        uint _47788;
                        uint _47792;
                        uint _47796;
                        uint _47800;
                        bool _48951;
                        bool _48973;
                        if (_47538)
                        {
                            uint _36827;
                            uint _36828;
                            uint _36829;
                            uint _36830;
                            uint _36831;
                            uint _36832;
                            uint _36833;
                            uint _36834;
                            uint _36835;
                            bool _47550;
                            bool _48950;
                            if (0u == _33320)
                            {
                                uint4 _33329 = WaveActiveBallot(true);
                                uint _33332 = 516u | _26136;
                                uint _33333 = _274 & 65535u;
                                uint64_t _33338 = (uint64_t(_273) | (uint64_t(_33333) << 32ull)) >> 8ull;
                                uint _33339 = uint(_33338);
                                uint _33341 = uint(_33338 >> 32ull);
                                uint _33342 = WaveReadLaneAt(_33339, firstbitlow(_33329.x));
                                uint64_t _33344 = uint64_t(_33342) << 8ull;
                                uint _33348 = uint(_33344) | 48u;
                                uint _33353 = min(((_33348 >> 16u) | ((uint(_33344 >> 32ull) & 255u) << 16u)), 2097151u);
                                uint _33356 = min((_33353 << 3u), 2147483584u) >> 2u;
                                float2 _33363 = asfloat(uint2(0u, 0u));
                                uint _33366 = asuint(_33363.x);
                                uint _33376 = min((_272 + _33366), NULL_SLOT);
                                uint _33385 = 1u;
                                bool _33386 = int(_33385) > int(0u);
                                uint4 _33387 = WaveActiveBallot(_33386);
                                uint _33388 = _33387.x;
                                uint _47811;
                                uint _47813;
                                uint _47815;
                                uint _47817;
                                uint _47819;
                                uint _47821;
                                uint _47823;
                                uint _47825;
                                uint _47827;
                                bool _48949;
                                bool _48984;
                                if (_33386)
                                {
                                    // site 5 (console E 0xd558, X 0xe460): the walk is a host ray query of scene1; the root load before
                                    // it (header +48) is the constant 1. The header comment says what each value is.
                                    {
                                        float3 rq_origin = float3(asfloat(_26281), asfloat(_26282), asfloat(_26283));
                                        float3 rq_direction = float3(_24551, _24562, _24553);
                                        float rq_tmin = max(_26332, 0.0f);
                                        float rq_tmax = asfloat(1166016512u);
                                        bool rq_hit = false;
                                        float rq_t = 0.0f;
                                        float2 rq_bary = 0.0f.xx;
                                        bool rq_front = false;
                                        uint rq_count = 0u;
                                        if ((rq_tmin < rq_tmax) && !isnan(_26332) && !any(isnan(rq_origin)) && !any(isnan(rq_direction)))
                                        {
                                            RayQuery<RAY_FLAG_ACCEPT_FIRST_HIT_AND_END_SEARCH | RAY_FLAG_SKIP_PROCEDURAL_PRIMITIVES> rq;
                                            RayDesc rq_ray = { rq_origin, rq_tmin, rq_direction, rq_tmax };
                                            rq.TraceRayInline(scene1, _33332, 0xA0u, rq_ray);
                                            while (rq.Proceed())
                                            {
                                                // the walk's stop (console 0xe38c): the lane leaves where 65535u > its count of passes fails
                                                if (!(65535u > rq_count))
                                                {
                                                    rq.Abort();
                                                    break;
                                                }
                                                rq_count = rq_count + 1u;
                                                // a non-opaque candidate: the body decides; its commit ends the walk (accept-first)
                                                if ((rq.CandidateType() == CANDIDATE_NON_OPAQUE_TRIANGLE) && site5_commits(rq.CandidateTriangleRayT(),
                                                    rq.CandidateInstanceID(), rq.CandidateInstanceContributionToHitGroupIndex(), rq.CandidateGeometryIndex(), _164, _24553, _26283, _24562, _26282, _24551, _26281, _64))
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
                                        _47811 = rq_hit ? asuint(rq_bary.x) : _33317; // v36 BaryI
                                        _47813 = rq_hit ? asuint(rq_bary.y) : _33318; // v37 BaryJ
                                        _47815 = rq_count; // v40 count
                                        _47817 = rq_hit ? 1u : 0u; // v41 Hit
                                        _47819 = rq_hit ? 1u : 0u; // v42 Instance
                                        _47821 = rq_hit ? asuint(rq_t) : 1166016512u; // v44 CommittedTOrEntry
                                        _47823 = _33339; // the walk's scratch: its value at E
                                        _47825 = _33341; // the walk's scratch: its value at E
                                        _47827 = _33325; // the walk's scratch: its value at E
                                        _48949 = _48946; // as at a walk left normally
                                        _48984 = true; // as at a walk left normally
                                    }
                                }
                                else
                                {
                                    _47811 = _33317;
                                    _47813 = _33318;
                                    _47815 = 0u;
                                    _47817 = 0u;
                                    _47819 = 0u;
                                    _47821 = 1166016512u;
                                    _47823 = _33339;
                                    _47825 = _33341;
                                    _47827 = _33325;
                                    _48949 = _48946;
                                    _48984 = true;
                                }
                                _36827 = _47811;
                                _36828 = _47813;
                                _36829 = _47815;
                                _36830 = _47817;
                                _36831 = _47819;
                                _36832 = _47821;
                                _36833 = _47823;
                                _36834 = _47825;
                                _36835 = _47827;
                                _48950 = _48949;
                                _47550 = _48984;
                            }
                            else
                            {
                                _36827 = _33317;
                                _36828 = _33318;
                                _36829 = _33319;
                                _36830 = _33320;
                                _36831 = _33321;
                                _36832 = _33323;
                                _36833 = _26328;
                                _36834 = uint(_26327 >> 32ull);
                                _36835 = _33325;
                                _48950 = _48946;
                                _47550 = true;
                            }
                            uint _47783;
                            uint _47787;
                            uint _47791;
                            uint _47795;
                            uint _47799;
                            bool _48972;
                            if (_47550)
                            {
                                bool _36837 = 65534u < _36829;
                                bool _36840 = 0u != _36830;
                                bool _36842 = 0u != (_36840 ? ((4u > (4u & _36830)) ? 1u : 2u) : 0u);
                                uint _37119;
                                uint _37120;
                                uint _37121;
                                uint _37122;
                                uint _37123;
                                uint _37124;
                                if (_36837 ? false : (!_36842))
                                {
                                    _37119 = _33316;
                                    _37120 = 0u;
                                    _37121 = 0u;
                                    _37122 = 0u;
                                    _37123 = 0u;
                                    _37124 = _33322;
                                }
                                else
                                {
                                    uint64_t _36850 = (uint64_t(_36833) | (uint64_t(_36834) << 32ull)) << 8ull;
                                    uint64_t _36855 = uint64_t(_36831 >> 3u) << 6ull;
                                    uint _36856 = uint(_36855);
                                    uint _36860 = _36856 + uint(_36850);
                                    bool _36861 = _36860 < _36856;
                                    bool _36867 = 0u != _36831;
                                    uint _36868 = 52u | _36860;
                                    uint _36871 = (((uint(_36855 >> 32ull) + (255u & uint(_36850 >> 32ull))) + uint(_36837 ? _36861 : (_36842 && _36861))) & 255u) << 16u;
                                    uint _36873 = min(((_36868 >> 16u) | _36871), 2097151u);
                                    uint _36876 = min((_36873 << 3u), 2147483584u) >> 2u;
                                    float2 _36883 = asfloat(uint2(0u, 0u));
                                    uint _36886 = asuint(_36883.x);
                                    uint _36896 = min((_272 + _36886), NULL_SLOT);
                                    uint _36903 = rt_contribution;
                                    bool _36908 = _36840 ? (!_36867) : true;
                                    bool _36910 = _36837 ? _36908 : (_36842 ? _36908 : true);
                                    uint _37006;
                                    if (_36910)
                                    {
                                        _37006 = 0u;
                                    }
                                    else
                                    {
                                        uint _36911 = 60u | _36860;
                                        uint _36915 = min(((_36911 >> 16u) | _36871), 2097151u);
                                        uint _36918 = min((_36915 << 3u), 2147483584u) >> 2u;
                                        float2 _36925 = asfloat(uint2(0u, 0u));
                                        uint _36928 = asuint(_36925.x);
                                        uint _36938 = min((_272 + _36928), NULL_SLOT);
                                        uint _36945 = 0u;
                                        uint64_t _36949 = uint64_t(_36830 >> 3u) << 6ull;
                                        uint64_t _36954 = uint64_t(asuint(asfloat(_36945))) << 8ull;
                                        uint _36955 = uint(_36954);
                                        uint _36958 = _36955 + uint(_36949);
                                        bool _36961 = _36840 && (_36867 && (_36958 < _36955));
                                        uint _36967 = 48u | _36958;
                                        uint _36972 = min(((_36967 >> 16u) | ((((uint(_36954 >> 32ull) + uint(_36949 >> 32ull)) + uint(_36837 ? _36961 : (_36842 && _36961))) & 255u) << 16u)), 2097151u);
                                        uint _36975 = min((_36972 << 3u), 2147483584u) >> 2u;
                                        float2 _36982 = asfloat(uint2(0u, 0u));
                                        uint _36985 = asuint(_36982.x);
                                        uint _36995 = min((_272 + _36985), NULL_SLOT);
                                        _37006 = asuint(asfloat((rt_geometry << 8u))) >> 8u;
                                    }
                                    uint _37007 = _37006 + (16383u & asuint(asfloat(_36903)));
                                    uint _47804;
                                    uint _47806;
                                    uint _47807;
                                    uint _47808;
                                    uint _47809;
                                    if (_36910)
                                    {
                                        _47804 = _36832;
                                        _47806 = _36828;
                                        _47807 = _36827;
                                        _47808 = 4294967295u;
                                        _47809 = _37007;
                                    }
                                    else
                                    {
                                        uint _37008 = 60u | _36860;
                                        uint _37009 = 7u & _36830;
                                        uint _37013 = min(((_37008 >> 16u) | _36871), 2097151u);
                                        uint _37016 = min((_37013 << 3u), 2147483584u) >> 2u;
                                        float2 _37023 = asfloat(uint2(0u, 0u));
                                        uint _37026 = asuint(_37023.x);
                                        uint _37036 = min((_272 + _37026), NULL_SLOT);
                                        uint _37043 = 0u;
                                        uint64_t _37050 = uint64_t(_36830 >> 3u) << 6ull;
                                        bool _37055 = _36840 && (_36867 && (2u > _37009));
                                        uint _37058 = (_36837 ? _37055 : (_36842 && _37055)) ? ((_37009 << 2u) + 52u) : 52u;
                                        uint _37059 = _37058 + uint(_37050);
                                        bool _37062 = _36840 && (_36867 && (_37059 < _37058));
                                        uint64_t _37068 = uint64_t(asuint(asfloat(_37043))) << 8ull;
                                        uint _37072 = _37059 + uint(_37068);
                                        bool _37075 = _36840 && (_36867 && (_37072 < _37059));
                                        uint _37085 = min(((_37072 >> 16u) | (((((uint(_37050 >> 32ull) + uint(_36837 ? _37062 : (_36842 && _37062))) + uint(_37068 >> 32ull)) + uint(_36837 ? _37075 : (_36842 && _37075))) & 255u) << 16u)), 2097151u);
                                        uint _37088 = min((_37085 << 3u), 2147483584u) >> 2u;
                                        float2 _37095 = asfloat(uint2(0u, 0u));
                                        uint _37098 = asuint(_37095.x);
                                        uint _37108 = min((_272 + _37098), NULL_SLOT);
                                        _47804 = _36832;
                                        _47806 = _36828;
                                        _47807 = _36827;
                                        _47808 = asuint(asfloat(rt_primitive));
                                        _47809 = _37007;
                                    }
                                    _37119 = _47804;
                                    _37120 = 4294967295u;
                                    _37121 = _47806;
                                    _37122 = _47807;
                                    _37123 = _47808;
                                    _37124 = _47809;
                                }
                                uint _47782;
                                uint _47786;
                                uint _47790;
                                uint _47794;
                                uint _47798;
                                if (4294967295u == _37120)
                                {
                                    uint _37129 = min((((_164 + 256u) >> 5u) << 2u), 2147483584u);
                                    uint _37134 = asuint(asfloat(table_lists.Load<uint>((_37129 >> 2u) * 4 + 0)));
                                    uint _37135 = min(_37134, NULL_SLOT);
                                    uint _37144 = asuint(asfloat(view_shifts.Load<uint>((min((min(_37134, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                                    uint _37149 = asuint(asfloat(table_lists.Load<uint>((_23663 >> 2u) * 4 + 0)));
                                    uint _37150 = min(_37149, NULL_SLOT);
                                    uint _37159 = asuint(asfloat(view_shifts.Load<uint>((min((min(_37149, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                                    uint _37160 = _37124 * 116u;
                                    uint _37161 = _37160 + 8u;
                                    uint _37162 = _37161 + _37144;
                                    uint _37171 = _37160 + _37144;
                                    uint _37180 = 1808u + _37159;
                                    uint _37779;
                                    if (asuint(asfloat(heap_ByteAddressBuffer(_37150).Load<uint>((min(((_37180 < _37159) ? 1808u : _37180), 2147483584u) >> 2u) * 4 + 0))) == asuint(asfloat(heap_ByteAddressBuffer(_37135).Load<uint>((min(((_37162 < _37144) ? _37161 : _37162), 2147483584u) >> 2u) * 4 + 0))))
                                    {
                                        uint _37194 = asuint(asfloat(table_lists.Load<uint>((_37129 >> 2u) * 4 + 0)));
                                        uint _37195 = min(_37194, NULL_SLOT);
                                        uint _37204 = asuint(asfloat(view_shifts.Load<uint>((min((min(_37194, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                                        uint _37205 = _37160 + 4u;
                                        uint _37206 = _37205 + _37204;
                                        uint _47803;
                                        if (0u == (8u & asuint(asfloat(heap_ByteAddressBuffer(_37195).Load<uint>((min(((_37206 < _37204) ? _37205 : _37206), 2147483584u) >> 2u) * 4 + 0)))))
                                        {
                                            uint _37221 = asuint(asfloat(table_lists.Load<uint>((_37129 >> 2u) * 4 + 0)));
                                            uint _37222 = min(_37221, NULL_SLOT);
                                            uint _37231 = asuint(asfloat(view_shifts.Load<uint>((min((min(_37221, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                                            uint _37232 = _37160 + 20u;
                                            uint _37233 = _37232 + _37231;
                                            uint _37241 = asuint(asfloat(heap_ByteAddressBuffer(_37222).Load<uint>((min(((_37233 < _37231) ? _37232 : _37233), 2147483584u) >> 2u) * 4 + 0)));
                                            bool _37242 = 0u == _37241;
                                            uint _37332;
                                            uint _37333;
                                            uint _37334;
                                            uint _37335;
                                            uint _37336;
                                            if (_37242)
                                            {
                                                uint _37247 = asuint(asfloat(table_lists.Load<uint>((_37129 >> 2u) * 4 + 0)));
                                                uint _37248 = min(_37247, NULL_SLOT);
                                                uint _37257 = asuint(asfloat(view_shifts.Load<uint>((min((min(_37247, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                                                uint _37258 = _37160 + 88u;
                                                uint _37259 = _37258 + _37257;
                                                uint _37267 = asuint(asfloat(heap_ByteAddressBuffer(_37248).Load<uint>((min(((_37259 < _37257) ? _37258 : _37259), 2147483584u) >> 2u) * 4 + 0)));
                                                uint _37270 = _37267 >> 9u;
                                                uint _37271 = _37267 >> 18u;
                                                float _37274 = float(510u & _37267);
                                                float _37281 = float(510u & _37270);
                                                float _37285 = exp2(float(int((_37267 >> 27u) - 24u)));
                                                float _37286 = asfloat((1u == (1u & _37267)) ? 3212836864u : 1065353216u);
                                                precise float _37287 = _37286 * _37274;
                                                float _37291 = ((_37286 == 0.0f) || (_37274 == 0.0f)) ? 0.0f : _37287;
                                                float _37294 = float(510u & _37271);
                                                float _37295 = asfloat((1u == (1u & _37270)) ? 3212836864u : 1065353216u);
                                                precise float _37296 = _37295 * _37281;
                                                float _37300 = ((_37295 == 0.0f) || (_37281 == 0.0f)) ? 0.0f : _37296;
                                                precise float _37302 = _37291 * _37285;
                                                bool _37304 = _37285 == 0.0f;
                                                float _37306 = ((_37291 == 0.0f) || _37304) ? 0.0f : _37302;
                                                precise float _37307 = _37300 * _37285;
                                                float _37310 = ((_37300 == 0.0f) || _37304) ? 0.0f : _37307;
                                                float _37311 = asfloat((1u == (1u & _37271)) ? 3212836864u : 1065353216u);
                                                precise float _37312 = _37311 * _37294;
                                                float _37316 = ((_37311 == 0.0f) || (_37294 == 0.0f)) ? 0.0f : _37312;
                                                precise float _37318 = _37306 * _37306;
                                                precise float _37321 = _37316 * _37285;
                                                float _37324 = ((_37316 == 0.0f) || _37304) ? 0.0f : _37321;
                                                float _37327 = mad(_37324, _37324, mad(_37310, _37310, (_37306 == 0.0f) ? 0.0f : _37318));
                                                _37332 = asuint(_37327);
                                                _37333 = asuint(_37324);
                                                _37334 = asuint(clamp(sqrt(_37327), 0.0f, 1.0f));
                                                _37335 = asuint(_37316);
                                                _37336 = asuint(_37281);
                                            }
                                            else
                                            {
                                                _37332 = _37121;
                                                _37333 = _37122;
                                                _37334 = 1065353216u;
                                                _37335 = _37241;
                                                _37336 = _37123;
                                            }
                                            uint _47802;
                                            if (_37242)
                                            {
                                                _47802 = _37334;
                                            }
                                            else
                                            {
                                                uint _37341 = asuint(asfloat(table_lists.Load<uint>((_37129 >> 2u) * 4 + 0)));
                                                uint _37342 = min(_37341, NULL_SLOT);
                                                uint _37351 = asuint(asfloat(view_shifts.Load<uint>((min((min(_37341, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                                                float _37352 = asfloat(_37333);
                                                precise float _37353 = 1.0f - _37352;
                                                float _37354 = asfloat(_37332);
                                                precise float _37355 = _37353 - _37354;
                                                uint _37356 = _37160 + 12u;
                                                uint _37357 = _37356 + _37351;
                                                uint _37366 = _37160 + 24u;
                                                uint _37367 = _37366 + _37351;
                                                uint _37375 = asuint(asfloat(heap_ByteAddressBuffer(_37342).Load<uint>((min(((_37367 < _37351) ? _37366 : _37367), 2147483584u) >> 2u) * 4 + 0)));
                                                uint _37376 = asuint(asfloat(heap_ByteAddressBuffer(_37342).Load<uint>((min(((_37357 < _37351) ? _37356 : _37357), 2147483584u) >> 2u) * 4 + 0))) << 5u;
                                                bool _37377 = int(0u) > int(_37375);
                                                uint _37526;
                                                uint _37527;
                                                uint _37528;
                                                uint _37529;
                                                if (_37377)
                                                {
                                                    uint _37379 = min((_37376 >> 5u), TITLE_LIMIT);
                                                    uint _37380 = min(_37379, NULL_SLOT);
                                                    uint _37384 = min((min(_37379, 2097151u) << 2u), 2147483584u);
                                                    uint _37391 = min(asuint(asfloat(view_shifts.Load<uint>((_37384 >> 2u) * 4 + 0))), 2147483584u) >> 2u;
                                                    float2 _37398 = asfloat(uint2(heap_ByteAddressBuffer(NonUniformResourceIndex(_37380)).Load<uint>(_37391 * 4 + 0), heap_ByteAddressBuffer(NonUniformResourceIndex(_37380)).Load<uint>((_37391 + 1u) * 4 + 0)));
                                                    uint _37405 = ((asuint(_37398.x) << 4u) & 2097136u) | 12u;
                                                    uint _37407 = (_37336 << 2u) + _37405;
                                                    uint _37412 = asuint(asfloat(view_shifts.Load<uint>((_37384 >> 2u) * 4 + 0)));
                                                    uint _37413 = _37407 + _37412;
                                                    uint _37421 = asuint(asfloat(heap_ByteAddressBuffer(NonUniformResourceIndex(_37380)).Load<uint>((min(((_37413 < _37412) ? _37407 : _37413), 2147483584u) >> 2u) * 4 + 0)));
                                                    uint _37428 = asuint(asfloat(view_shifts.Load<uint>((_37384 >> 2u) * 4 + 0)));
                                                    uint _37429 = 12u + (32752u & (_37421 >> 17u));
                                                    uint _37430 = _37429 + _37428;
                                                    uint _37434 = min(((_37430 < _37428) ? _37429 : _37430), 2147483584u) >> 2u;
                                                    float2 _37441 = asfloat(uint2(heap_ByteAddressBuffer(NonUniformResourceIndex(_37380)).Load<uint>(_37434 * 4 + 0), heap_ByteAddressBuffer(NonUniformResourceIndex(_37380)).Load<uint>((_37434 + 1u) * 4 + 0)));
                                                    uint _37454 = (_37405 + (asuint(_37398.y) << 2u)) + ((((asuint(_37441.x) << 2u) & 65536u) | (65535u & asuint(_37441.y))) << 1u);
                                                    uint _37456 = _37454 + (254u & (_37421 << 1u));
                                                    uint _37457 = 2147483644u & _37456;
                                                    uint _37462 = asuint(asfloat(view_shifts.Load<uint>((_37384 >> 2u) * 4 + 0)));
                                                    uint _37463 = _37457 + _37462;
                                                    uint _37471 = asuint(asfloat(heap_ByteAddressBuffer(NonUniformResourceIndex(_37380)).Load<uint>((min(((_37463 < _37462) ? _37457 : _37463), 2147483584u) >> 2u) * 4 + 0)));
                                                    uint _37478 = _37454 + (254u & (_37421 >> 6u));
                                                    uint _37481 = 2147483644u & _37478;
                                                    uint _37486 = asuint(asfloat(view_shifts.Load<uint>((_37384 >> 2u) * 4 + 0)));
                                                    uint _37487 = _37481 + _37486;
                                                    uint _37495 = asuint(asfloat(heap_ByteAddressBuffer(NonUniformResourceIndex(_37380)).Load<uint>((min(((_37487 < _37486) ? _37481 : _37487), 2147483584u) >> 2u) * 4 + 0)));
                                                    uint _37502 = _37454 + (254u & (_37421 >> 13u));
                                                    uint _37504 = 2147483644u & _37502;
                                                    uint _37510 = asuint(asfloat(view_shifts.Load<uint>((_37384 >> 2u) * 4 + 0)));
                                                    uint _37511 = _37504 + _37510;
                                                    uint _37519 = asuint(asfloat(heap_ByteAddressBuffer(NonUniformResourceIndex(_37380)).Load<uint>((min(((_37511 < _37510) ? _37504 : _37511), 2147483584u) >> 2u) * 4 + 0)));
                                                    uint _37523 = 1u & (_37502 >> 1u);
                                                    _37526 = _37523;
                                                    _37527 = (1u == (1u & (_37456 >> 1u))) ? (_37471 >> 16u) : (65535u & _37471);
                                                    _37528 = (1u == _37523) ? (_37519 >> 16u) : (65535u & _37519);
                                                    _37529 = (1u == (1u & (_37478 >> 1u))) ? (_37495 >> 16u) : (65535u & _37495);
                                                }
                                                else
                                                {
                                                    _37526 = _37376;
                                                    _37527 = _37336;
                                                    _37528 = _37375;
                                                    _37529 = _36828;
                                                }
                                                uint _37553;
                                                uint _37554;
                                                uint _37555;
                                                if (_37377)
                                                {
                                                    _37553 = _37527;
                                                    _37554 = _37528;
                                                    _37555 = _37529;
                                                }
                                                else
                                                {
                                                    uint _37533 = (2147483647u & _37528) + ((_37527 << 1u) + _37527);
                                                    uint _37536 = min(min((_37526 >> 5u), TITLE_LIMIT), NULL_SLOT);
                                                    _37553 = asuint(heap_Buffer_float4(NonUniformResourceIndex(_37536)).Load(min(_37533, 134217727u)).x);
                                                    _37554 = asuint(heap_Buffer_float4(NonUniformResourceIndex(_37536)).Load(min((2u + _37533), 134217727u)).x);
                                                    _37555 = asuint(heap_Buffer_float4(NonUniformResourceIndex(_37536)).Load(min((1u + _37533), 134217727u)).x);
                                                }
                                                uint _37560 = asuint(asfloat(table_lists.Load<uint>((_37129 >> 2u) * 4 + 0)));
                                                uint _37561 = min(_37560, NULL_SLOT);
                                                uint _37570 = asuint(asfloat(view_shifts.Load<uint>((min((min(_37560, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                                                uint _37572 = _37160 + 28u;
                                                uint _37573 = _37572 + _37570;
                                                uint _37577 = min(((_37573 < _37570) ? _37572 : _37573), 2147483584u) >> 2u;
                                                float2 _37584 = asfloat(uint2(heap_ByteAddressBuffer(_37561).Load<uint>(_37577 * 4 + 0), heap_ByteAddressBuffer(_37561).Load<uint>((_37577 + 1u) * 4 + 0)));
                                                uint _37586 = asuint(_37584.x);
                                                uint _37588 = asuint(_37584.y);
                                                uint _37594 = min(min(((_37335 << 5u) >> 5u), TITLE_LIMIT), NULL_SLOT);
                                                uint _37600 = asuint(heap_Buffer_float4(NonUniformResourceIndex(_37594)).Load(min((1u + ((_37553 + _37586) * _37588)), 134217727u)).x);
                                                uint _37603 = _37600 >> 9u;
                                                uint _37604 = _37600 >> 18u;
                                                float _37614 = float(510u & _37600);
                                                float _37616 = exp2(float(int((_37600 >> 27u) - 24u)));
                                                float _37618 = float(510u & _37603);
                                                float _37619 = float(510u & _37604);
                                                precise float _37621 = _37616 * _37355;
                                                float _37625 = ((_37616 == 0.0f) || (_37355 == 0.0f)) ? 0.0f : _37621;
                                                precise float _37629 = _37625 * _37614;
                                                bool _37630 = _37625 == 0.0f;
                                                float _37633 = (_37630 || (_37614 == 0.0f)) ? 0.0f : _37629;
                                                precise float _37634 = _37625 * _37618;
                                                float _37637 = (_37630 || (_37618 == 0.0f)) ? 0.0f : _37634;
                                                precise float _37639 = _37625 * _37619;
                                                float _37642 = (_37630 || (_37619 == 0.0f)) ? 0.0f : _37639;
                                                float _37643 = asfloat((1u == (1u & _37600)) ? 3212836864u : 1065353216u);
                                                precise float _37644 = _37633 * _37643;
                                                float _37649 = asfloat((1u == (1u & _37603)) ? 3212836864u : 1065353216u);
                                                precise float _37650 = _37637 * _37649;
                                                float _37655 = asfloat((1u == (1u & _37604)) ? 3212836864u : 1065353216u);
                                                precise float _37656 = _37642 * _37655;
                                                uint _37664 = asuint(heap_Buffer_float4(NonUniformResourceIndex(_37594)).Load(min((1u + ((_37555 + _37586) * _37588)), 134217727u)).x);
                                                uint _37667 = _37664 >> 18u;
                                                uint _37668 = _37664 >> 9u;
                                                float _37680 = exp2(float(int((_37664 >> 27u) - 24u)));
                                                float _37682 = float(510u & _37664);
                                                float _37683 = float(510u & _37668);
                                                float _37684 = float(510u & _37667);
                                                precise float _37686 = _37680 * _37352;
                                                float _37690 = ((_37680 == 0.0f) || (_37352 == 0.0f)) ? 0.0f : _37686;
                                                precise float _37693 = _37690 * _37682;
                                                bool _37694 = _37690 == 0.0f;
                                                precise float _37698 = _37690 * _37683;
                                                precise float _37703 = _37690 * _37684;
                                                uint _37716 = asuint(heap_Buffer_float4(NonUniformResourceIndex(_37594)).Load(min((1u + ((_37554 + _37586) * _37588)), 134217727u)).x);
                                                uint _37719 = _37716 >> 9u;
                                                uint _37720 = _37716 >> 18u;
                                                float _37723 = float(510u & _37716);
                                                float _37729 = float(510u & _37719);
                                                float _37732 = exp2(float(int((_37716 >> 27u) - 24u)));
                                                float _37734 = float(510u & _37720);
                                                precise float _37737 = _37732 * _37354;
                                                float _37741 = ((_37732 == 0.0f) || (_37354 == 0.0f)) ? 0.0f : _37737;
                                                precise float _37742 = _37741 * _37723;
                                                bool _37743 = _37741 == 0.0f;
                                                precise float _37747 = _37741 * _37729;
                                                precise float _37751 = _37741 * _37734;
                                                float _37756 = mad((_37743 || (_37723 == 0.0f)) ? 0.0f : _37742, asfloat((1u == (1u & _37716)) ? 3212836864u : 1065353216u), mad((_37694 || (_37682 == 0.0f)) ? 0.0f : _37693, asfloat((1u == (1u & _37664)) ? 3212836864u : 1065353216u), ((_37633 == 0.0f) || (_37643 == 0.0f)) ? 0.0f : _37644));
                                                float _37759 = mad((_37743 || (_37729 == 0.0f)) ? 0.0f : _37747, asfloat((1u == (1u & _37719)) ? 3212836864u : 1065353216u), mad((_37694 || (_37683 == 0.0f)) ? 0.0f : _37698, asfloat((1u == (1u & _37668)) ? 3212836864u : 1065353216u), ((_37637 == 0.0f) || (_37649 == 0.0f)) ? 0.0f : _37650));
                                                precise float _37760 = 20.0f * _37756;
                                                float _37762 = (_37756 == 0.0f) ? 0.0f : _37760;
                                                float _37764 = mad((_37743 || (_37734 == 0.0f)) ? 0.0f : _37751, asfloat((1u == (1u & _37720)) ? 3212836864u : 1065353216u), mad((_37694 || (_37684 == 0.0f)) ? 0.0f : _37703, asfloat((1u == (1u & _37667)) ? 3212836864u : 1065353216u), ((_37642 == 0.0f) || (_37655 == 0.0f)) ? 0.0f : _37656));
                                                precise float _37765 = 20.0f * _37759;
                                                float _37767 = (_37759 == 0.0f) ? 0.0f : _37765;
                                                precise float _37768 = _37762 * _37762;
                                                precise float _37771 = 20.0f * _37764;
                                                float _37773 = (_37764 == 0.0f) ? 0.0f : _37771;
                                                _47802 = asuint(clamp(sqrt(mad(_37773, _37773, mad(_37767, _37767, (_37762 == 0.0f) ? 0.0f : _37768))), 0.0f, 1.0f));
                                            }
                                            _47803 = _47802;
                                        }
                                        else
                                        {
                                            _47803 = 1065353216u;
                                        }
                                        _37779 = _47803;
                                    }
                                    else
                                    {
                                        _37779 = 0u;
                                    }
                                    bool _37781 = 3u == (23u & asuint(asfloat(heap_ByteAddressBuffer(_37135).Load<uint>((min(((_37171 < _37144) ? _37160 : _37171), 2147483584u) >> 2u) * 4 + 0))));
                                    _47782 = _37119;
                                    _47786 = 0u;
                                    _47790 = _37781 ? 0u : _37779;
                                    _47794 = uint(_37781);
                                    _47798 = _36835;
                                }
                                else
                                {
                                    _47782 = _37119;
                                    _47786 = 1065353216u;
                                    _47790 = 0u;
                                    _47794 = 0u;
                                    _47798 = _36835;
                                }
                                _47783 = _47782;
                                _47787 = _47786;
                                _47791 = _47790;
                                _47795 = _47794;
                                _47799 = _47798;
                                _48972 = true;
                            }
                            else
                            {
                                _47783 = _189;
                                _47787 = _189;
                                _47791 = _189;
                                _47795 = _189;
                                _47799 = _189;
                                _48972 = false;
                            }
                            _47784 = _47783;
                            _47788 = _47787;
                            _47792 = _47791;
                            _47796 = _47795;
                            _47800 = _47799;
                            _48951 = _48950;
                            _48973 = _48972;
                        }
                        else
                        {
                            _47784 = _189;
                            _47788 = _189;
                            _47792 = _189;
                            _47796 = _189;
                            _47800 = _189;
                            _48951 = _48946;
                            _48973 = false;
                        }
                        _47785 = _47784;
                        _47789 = _47788;
                        _47793 = _47792;
                        _47797 = _47796;
                        _47801 = _47800;
                        _48952 = _48951;
                        _48974 = _48973;
                    }
                    else
                    {
                        _47785 = _189;
                        _47789 = _189;
                        _47793 = _189;
                        _47797 = _189;
                        _47801 = _189;
                        _48952 = _48940;
                        _48974 = false;
                    }
                    _37787 = _47785;
                    _37788 = _47789;
                    _37789 = _47793;
                    _37790 = _47797;
                    _37791 = _47801;
                    _48953 = _48952;
                    _47520 = _48974;
                }
                else
                {
                    _37787 = 0u;
                    _37788 = 0u;
                    _37789 = 0u;
                    _37790 = 0u;
                    _37791 = _25879;
                    _48953 = _48937;
                    _47520 = true;
                }
                if (_47520)
                {
                    float _37792 = asfloat(_25917);
                    precise float _37793 = 0.15915493667125701904296875f * _37792;
                    bool _37794 = 0u != _37790;
                    precise float _37796 = (-0.0f) - trunc(_37793);
                    float _37797 = mad(_37792, 0.15915493667125701904296875f, _37796);
                    uint4 _37798 = WaveActiveBallot(_37794);
                    precise float _37805 = _37797 - round(_37797);
                    float _37807 = (_37797 == 0.0f) ? _37797 : _37805;
                    precise float _37808 = _37807 * 6.283185482025146484375f;
                    float _37810 = abs(_37807);
                    precise float _37816 = 1.0f / ((_37810 == 0.25f) ? 0.0f : cos(_37808));
                    precise float _37817 = ((_37810 == 0.5f) ? 0.0f : sin(_37808)) * _37816;
                    float _37818 = asfloat(_37787);
                    precise float _37819 = _37817 * _37818;
                    float _37823 = ((_37817 == 0.0f) || (_37818 == 0.0f)) ? 0.0f : _37819;
                    uint _37824 = asuint(_37823);
                    uint _37858;
                    if (asfloat(_37789) <= ((((1028443341u | _37824) & 2147483647u) == 0u) ? asfloat(1028443341u & _37824) : max(0.0500000007450580596923828125f, _37823)))
                    {
                        uint _37838 = asuint(asfloat(table_lists.Load<uint>((_169 >> 2u) * 4 + 0)));
                        bool _37840 = (_37838 >> 31u) != 0u;
                        uint _37844 = min((_37840 ? HEAP_VIEW_SLOT : _37838), NULL_SLOT);
                        _37858 = (asuint(asfloat(uint2(_189, heap_ByteAddressBuffer(_37844).Load<uint>(((min(((_37840 ? (_37838 << 4u) : 0u) + 208u), 2147483584u) >> 2u) + 1u) * 4 + 0))).y) != 0u) ? 4294967295u : 0u;
                    }
                    else
                    {
                        _37858 = 4294967295u;
                    }
                    float4 _37867 = heap_Texture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((_23651 >> 2u) * 4 + 0))), NULL_SLOT)).Load(int3(uint2(_249, _250), 0u));
                    float _37869 = _37867.y;
                    float _37870 = _37867.z;
                    float _37871 = _37867.w;
                    uint _37876 = asuint(asfloat(table_lists.Load<uint>((_139 >> 2u) * 4 + 0)));
                    uint _37884 = asuint(asfloat(view_shifts.Load<uint>((min((min(_37876, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                    uint _37885 = 28u + _37884;
                    uint _37888 = min(_37876, NULL_SLOT);
                    uint _37891 = min(((_37885 < _37884) ? 28u : _37885), 2147483584u) >> 2u;
                    float3 _37901 = asfloat(uint3(heap_ByteAddressBuffer(_37888).Load<uint>(_37891 * 4 + 0), heap_ByteAddressBuffer(_37888).Load<uint>((_37891 + 1u) * 4 + 0), heap_ByteAddressBuffer(_37888).Load<uint>((_37891 + 2u) * 4 + 0)));
                    float _37902 = _37901.x;
                    float _37903 = _37901.y;
                    float _37904 = _37901.z;
                    uint _37905 = 16u + _37884;
                    uint _37909 = min(((_37905 < _37884) ? 16u : _37905), 2147483584u) >> 2u;
                    float3 _37919 = asfloat(uint3(heap_ByteAddressBuffer(_37888).Load<uint>(_37909 * 4 + 0), heap_ByteAddressBuffer(_37888).Load<uint>((_37909 + 1u) * 4 + 0), heap_ByteAddressBuffer(_37888).Load<uint>((_37909 + 2u) * 4 + 0)));
                    float _37920 = _37919.x;
                    uint _37921 = asuint(_37920);
                    float _37922 = _37919.y;
                    float _37923 = _37919.z;
                    uint _37924 = asuint(_37923);
                    uint _37925 = 40u + _37884;
                    uint _37929 = min(((_37925 < _37884) ? 40u : _37925), 2147483584u) >> 2u;
                    float3 _37939 = asfloat(uint3(heap_ByteAddressBuffer(_37888).Load<uint>(_37929 * 4 + 0), heap_ByteAddressBuffer(_37888).Load<uint>((_37929 + 1u) * 4 + 0), heap_ByteAddressBuffer(_37888).Load<uint>((_37929 + 2u) * 4 + 0)));
                    float _37940 = _37939.x;
                    float _37941 = _37939.y;
                    float _37942 = _37939.z;
                    precise float _37955 = 255.0f * _37869;
                    precise float _37958 = 255.0f * _37870;
                    precise float _37961 = 255.0f * _37871;
                    uint _37972 = (uint((_37870 == 0.0f) ? 0.0f : _37958) << 8u) | uint((_37869 == 0.0f) ? 0.0f : _37955);
                    float _37981 = mad(0.0004884005174972116947174072265625f, float(4095u & _37972), -1.0f);
                    bool _37982 = 3u == (7u & asuint(heap_Texture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((_293 >> 2u) * 4 + 0))), NULL_SLOT)).Load(int3(uint2(_249, _250), 0u)).y));
                    float _37983 = mad(0.0004884005174972116947174072265625f, float((((uint((_37871 == 0.0f) ? 0.0f : _37961) << 16u) | _37972) >> 12u) & 4095u), -1.0f);
                    precise float _37985 = 1.0f - abs(_37981);
                    precise float _37988 = _37985 - abs(_37983);
                    precise float _37989 = (-0.0f) - _37988;
                    float _37995 = clamp(((asuint(_37989) & 2147483647u) == 0u) ? _37989 : max(_37989, _37989), 0.0f, 1.0f);
                    precise float _37996 = (-0.0f) - _37995;
                    precise float _37999 = ((0.0f <= _37983) ? _37996 : _37995) + _37983;
                    bool _38002 = 4294967295u == _37858;
                    uint _38005 = (WaveGetLaneIndex() & 3u) << 1u;
                    uint _38008 = WaveGetLaneIndex() & 4294967292u;
                    uint _38009 = _38008 | ((78u >> _38005) & 3u);
                    uint _38010 = WaveReadLaneAt(_37788, _38009);
                    precise float _38011 = ((0.0f <= _37981) ? _37996 : _37995) + _37981;
                    precise float _38012 = _37999 * _37999;
                    bool _38013 = _37999 == 0.0f;
                    float _38015 = mad(_23779, _37902, mad(_23778, _37903, _37904));
                    uint _38018 = _38008 | ((27u >> _38005) & 3u);
                    uint _38019 = WaveReadLaneAt(_37788, _38018);
                    float _38022 = rsqrt(mad(_37988, _37988, mad(_38011, _38011, _38013 ? 0.0f : _38012)));
                    uint _38023 = WaveReadLaneAt(_371, _38018);
                    precise float _38024 = _37999 * _38022;
                    bool _38025 = _38022 == 0.0f;
                    float _38027 = (_38013 || _38025) ? 0.0f : _38024;
                    precise float _38028 = _38011 * _38022;
                    precise float _38032 = _38015 * _38027;
                    precise float _38037 = _38022 * _37988;
                    uint _38043 = _38008 | ((177u >> _38005) & 3u);
                    uint _38044 = WaveReadLaneAt(_371, _38043);
                    uint _38045 = WaveReadLaneAt(_371, _38009);
                    precise float _38047 = 1.0f / _23280;
                    uint _38048 = WaveReadLaneAt(_37788, _38043);
                    uint _38050 = _38002 ? 0u : 1065353216u;
                    bool _38051 = 0.0f <= _37818;
                    precise float _38053 = 1.0f - abs(mad(mad(_23779, _37940, mad(_23778, _37941, _37942)), (_38025 || (_37988 == 0.0f)) ? 0.0f : _38037, mad(mad(_23779, _37920, mad(_23778, _37922, _37923)), ((_38011 == 0.0f) || _38025) ? 0.0f : _38028, ((_38015 == 0.0f) || (_38027 == 0.0f)) ? 0.0f : _38032)));
                    uint _38054 = WaveReadLaneAt(_38050, _38018);
                    uint _38055 = WaveReadLaneAt(_38050, _38009);
                    precise float _38056 = _38053 * _38053;
                    float _38058 = (_38053 == 0.0f) ? 0.0f : _38056;
                    uint _38059 = WaveReadLaneAt(_38050, _38043);
                    uint _38061 = asuint(mad(_38058, 0.01500000059604644775390625f, 0.0199999995529651641845703125f));
                    precise float _38064 = _37823 * _38047;
                    uint _38069 = _37982 ? 1024416809u : _38061;
                    uint _38070 = _37982 ? 1092616192u : asuint(mad(5.0f, _38058, 1.0f));
                    uint4 _38071 = WaveActiveBallot(_38051);
                    uint _38073 = countbits(_38071.x);
                    uint _38090;
                    if (_38073 != 0u)
                    {
                        precise float _38077 = 1.0f / (((_37823 == 0.0f) || (_38047 == 0.0f)) ? 0.0f : _38064);
                        precise float _38079 = 1.0f / float(_38073 & 255u);
                        float _38082 = WaveActiveSum(asfloat(_38051 ? asuint(_38077) : 0u));
                        precise float _38083 = _38082 * _38079;
                        precise float _38088 = 1.0f / (((_38082 == 0.0f) || (_38079 == 0.0f)) ? 0.0f : _38083);
                        _38090 = asuint(_38088);
                    }
                    else
                    {
                        _38090 = 0u;
                    }
                    uint _38092 = (_23272 || _37794) ? 1065353216u : 1073741824u;
                    uint _38749;
                    uint _38750;
                    uint _38751;
                    uint _38752;
                    uint _38753;
                    uint _38754;
                    if (_38002)
                    {
                        _38749 = _37921;
                        _38750 = _37924;
                        _38751 = _38061;
                        _38752 = _37791;
                        _38753 = 0u;
                        _38754 = _37788;
                    }
                    else
                    {
                        uint _38109 = asuint(asfloat(table_lists.Load<uint>((_139 >> 2u) * 4 + 0)));
                        uint _38110 = min(_38109, NULL_SLOT);
                        uint _38119 = asuint(asfloat(view_shifts.Load<uint>((min((min(_38109, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                        uint _38120 = 68u + _38119;
                        float _38127 = asfloat(heap_ByteAddressBuffer(_38110).Load<uint>((min(((_38120 < _38119) ? 68u : _38120), 2147483584u) >> 2u) * 4 + 0));
                        uint _38128 = 72u + _38119;
                        float _38135 = asfloat(heap_ByteAddressBuffer(_38110).Load<uint>((min(((_38128 < _38119) ? 72u : _38128), 2147483584u) >> 2u) * 4 + 0));
                        uint _38136 = 76u + _38119;
                        float _38143 = asfloat(heap_ByteAddressBuffer(_38110).Load<uint>((min(((_38136 < _38119) ? 76u : _38136), 2147483584u) >> 2u) * 4 + 0));
                        uint _38144 = 80u + _38119;
                        float _38151 = asfloat(heap_ByteAddressBuffer(_38110).Load<uint>((min(((_38144 < _38119) ? 80u : _38144), 2147483584u) >> 2u) * 4 + 0));
                        uint _38159 = asuint(asfloat(table_lists.Load<uint>((min(((_105 >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                        uint _38160 = min(_38159, NULL_SLOT);
                        uint _38169 = asuint(asfloat(view_shifts.Load<uint>((min((min(_38159, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                        float4 _38182 = heap_Texture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((min((((_105 + 256u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0))), NULL_SLOT)).Load(int3(uint2(_249, _250), 0u));
                        precise float _38186 = 1.0f / _38127;
                        uint _38187 = 272u + _38169;
                        uint _38195 = 276u + _38169;
                        uint _38203 = 280u + _38169;
                        precise float _38211 = 1.0f / _38135;
                        precise float _38212 = _38182.x + _253;
                        precise float _38213 = _38182.y + _255;
                        precise float _38214 = _38143 * _38212;
                        bool _38215 = _38143 == 0.0f;
                        float _38218 = (_38215 || (_38212 == 0.0f)) ? 0.0f : _38214;
                        precise float _38219 = _38151 * _38213;
                        bool _38220 = _38151 == 0.0f;
                        float _38223 = (_38220 || (_38213 == 0.0f)) ? 0.0f : _38219;
                        float _38224 = mad(_38127, _38218, -0.5f);
                        float _38225 = mad(_38135, _38223, -0.5f);
                        float _38226 = mad(_38218, 2.0f, -1.0f);
                        float _38231 = frac(_38224);
                        float _38233 = (_38231 >= 1.0f) ? 0.999999940395355224609375f : _38231;
                        float _38234 = frac(_38225);
                        float _38236 = (_38234 >= 1.0f) ? 0.999999940395355224609375f : _38234;
                        bool _38238 = abs(mad(_38223, 2.0f, -1.0f)) < 1.0f;
                        precise float _38239 = 1.0f + floor(_38224);
                        precise float _38240 = 1.0f + floor(_38225);
                        bool _38242 = abs(_38226) < 1.0f;
                        precise float _38243 = _38236 * _38233;
                        bool _38244 = _38236 == 0.0f;
                        bool _38245 = _38233 == 0.0f;
                        float _38247 = (_38244 || _38245) ? 0.0f : _38243;
                        precise float _38248 = _38239 * _38186;
                        bool _38249 = _38239 == 0.0f;
                        precise float _38253 = _38240 * _38211;
                        bool _38254 = _38240 == 0.0f;
                        bool _38255 = _38211 == 0.0f;
                        float4 _38261 = heap_Texture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((min((((_105 + 160u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0))), NULL_SLOT)).GatherRed(_61, float2((_38249 || (_38186 == 0.0f)) ? 0.0f : _38248, (_38254 || _38255) ? 0.0f : _38253));
                        uint _38263 = asuint(_38261.x);
                        uint _38265 = asuint(_38261.y);
                        uint _38267 = asuint(_38261.z);
                        uint _38269 = asuint(_38261.w);
                        precise float _38270 = 1.0f - _38236;
                        precise float _38271 = 1.0f - _38233;
                        precise float _38272 = _38270 * _38233;
                        bool _38273 = _38270 == 0.0f;
                        float _38275 = (_38273 || _38245) ? 0.0f : _38272;
                        precise float _38276 = _38270 * _38271;
                        bool _38277 = _38271 == 0.0f;
                        float _38279 = (_38273 || _38277) ? 0.0f : _38276;
                        uint _38280 = asuint(_38279);
                        precise float _38281 = _38271 * _38236;
                        float _38283 = (_38277 || _38244) ? 0.0f : _38281;
                        float _38285 = float(_38269 & 255u);
                        float _38287 = float(_38265 & 255u);
                        float _38289 = float(_38267 & 255u);
                        float _38291 = float(_38263 & 255u);
                        uint _38293 = (_38269 >> 8u) & 15u;
                        uint _38295 = (_38267 >> 8u) & 15u;
                        precise float _38296 = 0.0039215688593685626983642578125f * _38287;
                        float _38298 = (_38287 == 0.0f) ? 0.0f : _38296;
                        precise float _38299 = 0.0039215688593685626983642578125f * _38289;
                        float _38301 = (_38289 == 0.0f) ? 0.0f : _38299;
                        uint _38303 = (_38265 >> 8u) & 15u;
                        precise float _38304 = 0.0039215688593685626983642578125f * _38285;
                        float _38306 = (_38285 == 0.0f) ? 0.0f : _38304;
                        uint _38308 = (_38263 >> 8u) & 15u;
                        precise float _38309 = 0.0039215688593685626983642578125f * _38291;
                        float _38311 = (_38291 == 0.0f) ? 0.0f : _38309;
                        float _38315 = float(_38295 & 255u);
                        precise float _38316 = _38306 * _38306;
                        float _38318 = (_38306 == 0.0f) ? 0.0f : _38316;
                        uint _38319 = asuint(_38318);
                        precise float _38322 = _38311 * _38311;
                        precise float _38327 = _38301 * _38301;
                        float _38329 = (_38301 == 0.0f) ? 0.0f : _38327;
                        precise float _38330 = _38298 * _38298;
                        uint _47771;
                        uint _47773;
                        uint _47775;
                        uint _47777;
                        uint _47779;
                        uint _47781;
                        if (_38238 ? (!_38242) : true)
                        {
                            _47771 = _37921;
                            _47773 = _37924;
                            _47775 = _38319;
                            _47777 = _38280;
                            _47779 = 1065353216u;
                            _47781 = _37788;
                        }
                        else
                        {
                            precise float _38347 = _38143 * _38239;
                            precise float _38350 = _38151 * _38240;
                            precise float _38353 = _253 + _253;
                            uint _38366 = asuint(asfloat(table_lists.Load<uint>((_139 >> 2u) * 4 + 0)));
                            uint _38367 = min(_38366, NULL_SLOT);
                            uint _38376 = asuint(asfloat(view_shifts.Load<uint>((min((min(_38366, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                            uint _38377 = 4u + _38376;
                            float _38384 = asfloat(heap_ByteAddressBuffer(_38367).Load<uint>((min(((_38377 < _38376) ? 4u : _38377), 2147483584u) >> 2u) * 4 + 0));
                            float _38386 = mad(_38353, _38143, -1.0f);
                            float4 _38390 = heap_Texture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((min((((_105 + 224u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0))), NULL_SLOT)).GatherRed(_61, float2((_38215 || _38249) ? 0.0f : _38347, (_38220 || _38254) ? 0.0f : _38350));
                            uint _38399 = asuint(asfloat(table_lists.Load<uint>((_169 >> 2u) * 4 + 0)));
                            bool _38401 = (_38399 >> 31u) != 0u;
                            uint _38404 = _38401 ? (_38399 << 4u) : 0u;
                            uint _38405 = min((_38401 ? HEAP_VIEW_SLOT : _38399), NULL_SLOT);
                            uint _38408 = min(_38404, 2147483584u) >> 2u;
                            float3 _38418 = asfloat(uint3(heap_ByteAddressBuffer(_38405).Load<uint>(_38408 * 4 + 0), heap_ByteAddressBuffer(_38405).Load<uint>((_38408 + 1u) * 4 + 0), heap_ByteAddressBuffer(_38405).Load<uint>((_38408 + 2u) * 4 + 0)));
                            uint _38424 = min((_38404 + 16u), 2147483584u) >> 2u;
                            float3 _38434 = asfloat(uint3(heap_ByteAddressBuffer(_38405).Load<uint>(_38424 * 4 + 0), heap_ByteAddressBuffer(_38405).Load<uint>((_38424 + 1u) * 4 + 0), heap_ByteAddressBuffer(_38405).Load<uint>((_38424 + 2u) * 4 + 0)));
                            uint _38440 = min((_38404 + 32u), 2147483584u) >> 2u;
                            float3 _38450 = asfloat(uint3(heap_ByteAddressBuffer(_38405).Load<uint>(_38440 * 4 + 0), heap_ByteAddressBuffer(_38405).Load<uint>((_38440 + 1u) * 4 + 0), heap_ByteAddressBuffer(_38405).Load<uint>((_38440 + 2u) * 4 + 0)));
                            uint _38456 = min((_38404 + 48u), 2147483584u) >> 2u;
                            float3 _38466 = asfloat(uint3(heap_ByteAddressBuffer(_38405).Load<uint>(_38456 * 4 + 0), heap_ByteAddressBuffer(_38405).Load<uint>((_38456 + 1u) * 4 + 0), heap_ByteAddressBuffer(_38405).Load<uint>((_38456 + 2u) * 4 + 0)));
                            float _38467 = _38466.x;
                            float _38468 = _38466.y;
                            float _38469 = _38466.z;
                            precise float _38470 = _255 + _255;
                            precise float _38471 = 1.0f - mad(_38151, _38213, _38223);
                            precise float _38472 = _38384 * _23271;
                            float _38475 = ((_38384 == 0.0f) || _23278) ? 0.0f : _38472;
                            precise float _38477 = (-0.0f) - _38470;
                            float _38478 = mad(_38477, _38151, 1.0f);
                            precise float _38480 = _38475 * _38211;
                            float _38483 = ((_38475 == 0.0f) || _38255) ? 0.0f : _38480;
                            precise float _38488 = ((((1065353216u | _38070) & 2147483647u) == 0u) ? asfloat(1065353216u & _38070) : max(1.0f, asfloat(_38070))) * asfloat(_23272 ? 1077936128u : 1099956224u);
                            float _38489 = mad(_38386, _37920, mad(_38478, _37922, _37923));
                            float _38490 = mad(_38386, _37902, mad(_38478, _37903, _37904));
                            float _38491 = mad(_38386, _37940, mad(_38478, _37941, _37942));
                            precise float _38492 = _38488 * _38483;
                            float _38496 = ((_38488 == 0.0f) || (_38483 == 0.0f)) ? 0.0f : _38492;
                            float _38500 = mad(_38434.x, _38226, mad(_38434.y, _38471, _38434.z));
                            float _38501 = mad(_38418.x, _38226, mad(_38418.y, _38471, _38418.z));
                            float _38502 = mad(_38450.x, _38226, mad(_38450.y, _38471, _38450.z));
                            float _38504 = abs(_38390.z);
                            precise float _38505 = _38500 * _38504;
                            bool _38506 = _38500 == 0.0f;
                            bool _38507 = _38504 == 0.0f;
                            float _38510 = abs(_38390.w);
                            precise float _38511 = _38500 * _38510;
                            bool _38512 = _38510 == 0.0f;
                            float _38515 = abs(_38390.x);
                            precise float _38516 = _38500 * _38515;
                            bool _38517 = _38515 == 0.0f;
                            float _38520 = abs(_38390.y);
                            precise float _38521 = _38500 * _38520;
                            bool _38522 = _38520 == 0.0f;
                            precise float _38525 = _38501 * _38504;
                            bool _38526 = _38501 == 0.0f;
                            precise float _38529 = (-0.0f) - ((_38506 || _38507) ? 0.0f : _38505);
                            precise float _38531 = _38501 * _38510;
                            precise float _38534 = _38501 * _38515;
                            precise float _38537 = _38501 * _38520;
                            precise float _38540 = (-0.0f) - ((_38506 || _38512) ? 0.0f : _38511);
                            precise float _38542 = (-0.0f) - ((_38506 || _38517) ? 0.0f : _38516);
                            precise float _38544 = (-0.0f) - ((_38506 || _38522) ? 0.0f : _38521);
                            precise float _38546 = _38502 * _38504;
                            bool _38547 = _38502 == 0.0f;
                            precise float _38550 = _38468 + mad(_38490, _23837, _38529);
                            precise float _38551 = (-0.0f) - ((_38526 || _38507) ? 0.0f : _38525);
                            precise float _38553 = _38502 * _38510;
                            precise float _38556 = _38502 * _38515;
                            precise float _38559 = (-0.0f) - ((_38526 || _38522) ? 0.0f : _38537);
                            precise float _38561 = _38468 + mad(_38490, _23837, _38544);
                            precise float _38562 = _38502 * _38520;
                            precise float _38565 = (-0.0f) - ((_38526 || _38512) ? 0.0f : _38531);
                            precise float _38567 = (-0.0f) - ((_38526 || _38517) ? 0.0f : _38534);
                            precise float _38569 = _38467 + mad(_38489, _23837, _38551);
                            precise float _38570 = _38468 + mad(_38490, _23837, _38542);
                            precise float _38571 = (-0.0f) - asfloat(heap_ByteAddressBuffer(_38160).Load<uint>((min(((_38195 < _38169) ? 276u : _38195), 2147483584u) >> 2u) * 4 + 0));
                            precise float _38572 = _38571 * _38550;
                            bool _38573 = _38571 == 0.0f;
                            bool _38574 = _38550 == 0.0f;
                            precise float _38577 = _38550 * _38550;
                            precise float _38579 = (-0.0f) - ((_38547 || _38507) ? 0.0f : _38546);
                            precise float _38581 = _38468 + mad(_38490, _23837, _38540);
                            precise float _38582 = (-0.0f) - ((_38547 || _38512) ? 0.0f : _38553);
                            precise float _38584 = (-0.0f) - ((_38547 || _38517) ? 0.0f : _38556);
                            precise float _38586 = (-0.0f) - ((_38547 || _38522) ? 0.0f : _38562);
                            precise float _38588 = _38571 * _38561;
                            bool _38589 = _38561 == 0.0f;
                            precise float _38592 = _38467 + mad(_38489, _23837, _38559);
                            precise float _38593 = _38561 * _38561;
                            precise float _38595 = _38469 + mad(_38491, _23837, _38579);
                            precise float _38596 = (-0.0f) - asfloat(heap_ByteAddressBuffer(_38160).Load<uint>((min(((_38187 < _38169) ? 272u : _38187), 2147483584u) >> 2u) * 4 + 0));
                            precise float _38599 = _38467 + mad(_38489, _23837, _38567);
                            precise float _38600 = _38571 * _38581;
                            bool _38601 = _38581 == 0.0f;
                            precise float _38604 = _38467 + mad(_38489, _23837, _38565);
                            precise float _38605 = _38581 * _38581;
                            precise float _38607 = _38469 + mad(_38491, _23837, _38584);
                            precise float _38608 = _38571 * _38570;
                            bool _38609 = _38570 == 0.0f;
                            precise float _38612 = _38570 * _38570;
                            precise float _38614 = _38469 + mad(_38491, _23837, _38586);
                            precise float _38617 = _38469 + mad(_38491, _23837, _38582);
                            precise float _38620 = (-0.0f) - asfloat(heap_ByteAddressBuffer(_38160).Load<uint>((min(((_38203 < _38169) ? 280u : _38203), 2147483584u) >> 2u) * 4 + 0));
                            float _38621 = mad(_38620, _38595, mad(_38596, _38569, (_38573 || _38574) ? 0.0f : _38572));
                            float _38625 = mad(_38620, _38614, mad(_38596, _38592, (_38573 || _38589) ? 0.0f : _38588));
                            precise float _38627 = (-0.0f) - _38621;
                            float _38628 = mad(_38627, _38621, mad(_38595, _38595, mad(_38569, _38569, _38574 ? 0.0f : _38577)));
                            uint _38629 = asuint(_38628);
                            float _38630 = mad(_38620, _38617, mad(_38596, _38604, (_38573 || _38601) ? 0.0f : _38600));
                            float _38632 = mad(_38620, _38607, mad(_38596, _38599, (_38573 || _38609) ? 0.0f : _38608));
                            precise float _38634 = (-0.0f) - _38625;
                            precise float _38637 = (-0.0f) - _38630;
                            precise float _38639 = (-0.0f) - _38632;
                            float _38641 = sqrt(mad(_38634, _38625, mad(_38614, _38614, mad(_38592, _38592, _38589 ? 0.0f : _38593))));
                            float _38661 = asfloat((_38238 && (_38242 && ((0u != _38295) && (sqrt(_38628) < _38496)))) ? 1065353216u : 0u);
                            precise float _38662 = _38275 * _38661;
                            float _38666 = ((_38275 == 0.0f) || (_38661 == 0.0f)) ? 0.0f : _38662;
                            float _38671 = asfloat((_38238 && (_38242 && ((0u != _38303) && (_38641 < _38496)))) ? 1065353216u : 0u);
                            precise float _38672 = _38247 * _38671;
                            float _38676 = ((_38247 == 0.0f) || (_38671 == 0.0f)) ? 0.0f : _38672;
                            float _38677 = asfloat((_38238 && (_38242 && ((0u != _38293) && (sqrt(mad(_38637, _38630, mad(_38617, _38617, mad(_38604, _38604, _38601 ? 0.0f : _38605)))) < _38496)))) ? 1065353216u : 0u);
                            precise float _38679 = _38279 * _38677;
                            float _38683 = ((_38279 == 0.0f) || (_38677 == 0.0f)) ? 0.0f : _38679;
                            float _38684 = asfloat((_38238 && (_38242 && ((0u != _38308) && (sqrt(mad(_38639, _38632, mad(_38607, _38607, mad(_38599, _38599, _38609 ? 0.0f : _38612)))) < _38496)))) ? 1065353216u : 0u);
                            precise float _38686 = _38283 * _38684;
                            float _38690 = ((_38283 == 0.0f) || (_38684 == 0.0f)) ? 0.0f : _38686;
                            precise float _38691 = mad(_38279, _38677, _38666) + mad(_38283, _38684, _38676);
                            uint _47770;
                            uint _47772;
                            uint _47774;
                            uint _47776;
                            uint _47778;
                            uint _47780;
                            if (9.9999997473787516355514526367188e-05f < _38691)
                            {
                                precise float _38693 = 1.0f / _38691;
                                precise float _38694 = _38693 * _38666;
                                bool _38695 = _38693 == 0.0f;
                                float _38698 = (_38695 || (_38666 == 0.0f)) ? 0.0f : _38694;
                                precise float _38699 = _38693 * _38683;
                                float _38702 = (_38695 || (_38683 == 0.0f)) ? 0.0f : _38699;
                                precise float _38703 = _38693 * _38676;
                                float _38706 = (_38695 || (_38676 == 0.0f)) ? 0.0f : _38703;
                                precise float _38707 = _38693 * _38690;
                                float _38710 = (_38695 || (_38690 == 0.0f)) ? 0.0f : _38707;
                                precise float _38712 = _38315 * _38698;
                                bool _38714 = _38698 == 0.0f;
                                precise float _38717 = _38329 * _38698;
                                float _38726 = mad((_38311 == 0.0f) ? 0.0f : _38322, _38710, mad((_38298 == 0.0f) ? 0.0f : _38330, _38706, mad(_38318, _38702, ((_38329 == 0.0f) || _38714) ? 0.0f : _38717)));
                                precise float _38727 = 1.0f + mad(float(_38308 & 255u), _38710, mad(float(_38303 & 255u), _38706, mad(float(_38293 & 255u), _38702, ((_38315 == 0.0f) || _38714) ? 0.0f : _38712)));
                                uint _38731 = asuint(_38727) | _38092;
                                float _38735 = ((_38731 & 2147483647u) == 0u) ? asfloat(_38731) : min(_38727, asfloat(_38092));
                                uint _38736 = asuint(_38735);
                                precise float _38738 = asfloat(_37788) - _38726;
                                precise float _38746 = 1.0f / ((((1065353216u | _38736) & 2147483647u) == 0u) ? asfloat(1065353216u & _38736) : max(1.0f, _38735));
                                _47770 = asuint(_38710);
                                _47772 = _38629;
                                _47774 = _38319;
                                _47776 = _38280;
                                _47778 = _38736;
                                _47780 = asuint(mad(_38746, _38738, _38726));
                            }
                            else
                            {
                                _47770 = asuint(_38641);
                                _47772 = _38629;
                                _47774 = _38319;
                                _47776 = _38280;
                                _47778 = 1065353216u;
                                _47780 = _37788;
                            }
                            _47771 = _47770;
                            _47773 = _47772;
                            _47775 = _47774;
                            _47777 = _47776;
                            _47779 = _47778;
                            _47781 = _47780;
                        }
                        _38749 = _47771;
                        _38750 = _47773;
                        _38751 = _47775;
                        _38752 = _47777;
                        _38753 = _47779;
                        _38754 = _47781;
                    }
                    uint _38758 = min((((_105 + 352u) >> 5u) << 2u), 2147483584u);
                    float _38759 = asfloat(_38753);
                    float _38760 = WaveActiveMin(_38759);
                    uint _38761 = asuint(_38760);
                    float _38770 = asfloat(_38090);
                    precise float _38771 = _38770 + _38770;
                    precise float _38773 = 1.0f / ((((_38761 | 1065353216u) & 2147483647u) == 0u) ? asfloat(_38761 & 1065353216u) : max(_38760, 1.0f));
                    precise float _38776 = 0.5f + _38759;
                    uint _38777 = (0.000244140625f <= asfloat(_38754)) ? _38754 : 0u;
                    uint _38780 = ((uint(countbits(_37798.x) != 0u) != 0u) ? ((0u != _23647) || _38002) : _38002) ? asuint(_38771) : _38090;
                    uint _38781 = uint(_38776);
                    float _38782 = asfloat(_38777);
                    uint _38784 = WaveReadLaneFirst(_38777);
                    float _38793 = (((1073741824u | _38780) & 2147483647u) == 0u) ? asfloat(1073741824u & _38780) : max(2.0f, asfloat(_38780));
                    precise float _38798 = _38773 * _38793;
                    uint4 _38806 = WaveActiveBallot(!(asfloat(_38784) == _38782));
                    bool _38812 = ((countbits(_38806.x) != 0u) ? 0u : 1u) != 0u;
                    uint _38814 = WaveReadLaneFirst(asuint(((_38773 == 0.0f) || (_38793 == 0.0f)) ? 0.0f : _38798));
                    heap_RWTexture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((_38758 >> 2u) * 4 + 0))), NULL_SLOT))[uint2(_249, _250)] = asfloat((((15u < _38781) ? 15u : _38781) << 8u) | uint(mad(255.0f, sqrt(_38782), 0.5f))).xxxx;
                    uint _38849 = asuint(asfloat(table_lists.Load<uint>((_139 >> 2u) * 4 + 0)));
                    uint _38850 = min(_38849, NULL_SLOT);
                    uint _38859 = asuint(asfloat(view_shifts.Load<uint>((min((min(_38849, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                    uint _38860 = 4u + _38859;
                    float _38867 = asfloat(heap_ByteAddressBuffer(_38850).Load<uint>((min(((_38860 < _38859) ? 4u : _38860), 2147483584u) >> 2u) * 4 + 0));
                    uint _38868 = 8u + _38859;
                    float _38875 = asfloat(heap_ByteAddressBuffer(_38850).Load<uint>((min(((_38868 < _38859) ? 8u : _38868), 2147483584u) >> 2u) * 4 + 0));
                    uint _38876 = 12u + _38859;
                    uint _38890 = asuint(heap_Texture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((_293 >> 2u) * 4 + 0))), NULL_SLOT)).Load(int3(uint2(_23294, _23293), 0u)).y);
                    precise float _38891 = asfloat(heap_ByteAddressBuffer(_38850).Load<uint>((min(((_38876 < _38859) ? 12u : _38876), 2147483584u) >> 2u) * 4 + 0)) + 1.0f;
                    precise float _38892 = _38891 - heap_Texture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((_279 >> 2u) * 4 + 0))), NULL_SLOT)).Load(int3(uint2(_23294, _23293), 0u)).x;
                    uint _38895 = 7u & _38890;
                    precise float _38896 = 1.0f / _38892;
                    uint _38897 = 1u & (_38890 >> 6u);
                    precise float _38901 = _38875 * _38896;
                    bool _38902 = _38875 == 0.0f;
                    float _38905 = (_38902 || (_38896 == 0.0f)) ? 0.0f : _38901;
                    precise float _38908 = (-0.0f) - _38905;
                    float _38909 = ((1u == (3u & _38890)) || ((2u == _38895) || (1u == _38897))) ? _38908 : _38905;
                    uint _38937;
                    uint _38938;
                    uint _38939;
                    if (_38002)
                    {
                        precise float _38911 = 1.0f / abs(_38909);
                        precise float _38912 = (-0.0f) - _23837;
                        float _38913 = mad(_38912, _38911, 1.0f);
                        uint _38914 = asuint(_38913);
                        bool _38916 = 0.0199999995529651641845703125f > abs(_38913);
                        _38937 = _38916 ? ((_38916 && ((_38916 ? ((_38916 ? ((_38916 && (0.0f > _38909)) ? 4294967295u : 0u) : 4294967295u) + uint(_38916 && (0.0f < _38909))) : 4294967295u) != (_38916 ? ((_38916 ? (_23272 ? 4294967295u : 0u) : _38914) + uint(_38916 && (0.0f < _370))) : _38914))) ? 4294967295u : 0u) : 4294967295u;
                        _38938 = 0u;
                        _38939 = _37788;
                    }
                    else
                    {
                        _38937 = _38895;
                        _38938 = _38897;
                        _38939 = _38752;
                    }
                    uint _39676;
                    uint _39677;
                    uint _39678;
                    uint _39679;
                    uint _39680;
                    uint _39681;
                    if (_38002)
                    {
                        _39676 = _38937;
                        _39677 = _38938;
                        _39678 = _38749;
                        _39679 = _38750;
                        _39680 = _38751;
                        _39681 = _38939;
                    }
                    else
                    {
                        uint _38957 = asuint(asfloat(table_lists.Load<uint>((_139 >> 2u) * 4 + 0)));
                        uint _38958 = min(_38957, NULL_SLOT);
                        uint _38967 = asuint(asfloat(view_shifts.Load<uint>((min((min(_38957, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                        uint _38968 = 68u + _38967;
                        float _38975 = asfloat(heap_ByteAddressBuffer(_38958).Load<uint>((min(((_38968 < _38967) ? 68u : _38968), 2147483584u) >> 2u) * 4 + 0));
                        uint _38976 = 72u + _38967;
                        float _38983 = asfloat(heap_ByteAddressBuffer(_38958).Load<uint>((min(((_38976 < _38967) ? 72u : _38976), 2147483584u) >> 2u) * 4 + 0));
                        uint _38984 = 76u + _38967;
                        float _38991 = asfloat(heap_ByteAddressBuffer(_38958).Load<uint>((min(((_38984 < _38967) ? 76u : _38984), 2147483584u) >> 2u) * 4 + 0));
                        uint _38992 = 80u + _38967;
                        float _38999 = asfloat(heap_ByteAddressBuffer(_38958).Load<uint>((min(((_38992 < _38967) ? 80u : _38992), 2147483584u) >> 2u) * 4 + 0));
                        uint _39007 = asuint(asfloat(table_lists.Load<uint>((min(((_105 >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                        uint _39008 = min(_39007, NULL_SLOT);
                        uint _39017 = asuint(asfloat(view_shifts.Load<uint>((min((min(_39007, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                        precise float _39031 = 0.5f + float(_23293);
                        precise float _39032 = 0.5f + float(_23294);
                        float4 _39033 = heap_Texture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((min((((_105 + 256u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0))), NULL_SLOT)).Load(int3(uint2(_23294, _23293), 0u));
                        precise float _39037 = 1.0f / _38983;
                        uint _39038 = 272u + _39017;
                        uint _39046 = 276u + _39017;
                        uint _39054 = 280u + _39017;
                        precise float _39062 = _39033.x + _39032;
                        precise float _39063 = _39033.y + _39031;
                        precise float _39064 = 1.0f / _38975;
                        precise float _39065 = _38991 * _39062;
                        bool _39066 = _38991 == 0.0f;
                        float _39069 = (_39066 || (_39062 == 0.0f)) ? 0.0f : _39065;
                        precise float _39070 = _38999 * _39063;
                        bool _39071 = _38999 == 0.0f;
                        float _39074 = (_39071 || (_39063 == 0.0f)) ? 0.0f : _39070;
                        float _39075 = mad(_38975, _39069, -0.5f);
                        float _39076 = mad(_38983, _39074, -0.5f);
                        float _39077 = mad(_39069, 2.0f, -1.0f);
                        float _39082 = frac(_39076);
                        float _39084 = (_39082 >= 1.0f) ? 0.999999940395355224609375f : _39082;
                        float _39085 = frac(_39075);
                        float _39087 = (_39085 >= 1.0f) ? 0.999999940395355224609375f : _39085;
                        bool _39089 = abs(mad(_39074, 2.0f, -1.0f)) < 1.0f;
                        precise float _39090 = 1.0f + floor(_39075);
                        precise float _39091 = 1.0f + floor(_39076);
                        precise float _39092 = 1.0f - _39084;
                        bool _39094 = abs(_39077) < 1.0f;
                        precise float _39095 = _39090 * _39064;
                        bool _39096 = _39090 == 0.0f;
                        precise float _39100 = _39091 * _39037;
                        bool _39101 = _39091 == 0.0f;
                        bool _39102 = _39037 == 0.0f;
                        precise float _39105 = 1.0f - _39087;
                        precise float _39106 = _39092 * _39087;
                        bool _39107 = _39092 == 0.0f;
                        bool _39108 = _39087 == 0.0f;
                        float _39110 = (_39107 || _39108) ? 0.0f : _39106;
                        float4 _39115 = heap_Texture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((min((((_105 + 160u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0))), NULL_SLOT)).GatherRed(_61, float2((_39096 || (_39064 == 0.0f)) ? 0.0f : _39095, (_39101 || _39102) ? 0.0f : _39100));
                        uint _39117 = asuint(_39115.x);
                        uint _39119 = asuint(_39115.y);
                        uint _39121 = asuint(_39115.z);
                        uint _39123 = asuint(_39115.w);
                        precise float _39124 = _39084 * _39087;
                        bool _39125 = _39084 == 0.0f;
                        float _39127 = (_39125 || _39108) ? 0.0f : _39124;
                        precise float _39128 = _39092 * _39105;
                        bool _39129 = _39105 == 0.0f;
                        float _39131 = (_39107 || _39129) ? 0.0f : _39128;
                        precise float _39133 = _39105 * _39084;
                        float _39135 = (_39129 || _39125) ? 0.0f : _39133;
                        float _39137 = float(_39123 & 255u);
                        float _39139 = float(_39121 & 255u);
                        float _39141 = float(_39117 & 255u);
                        float _39143 = float(_39119 & 255u);
                        uint _39145 = (_39121 >> 8u) & 15u;
                        precise float _39146 = 0.0039215688593685626983642578125f * _39137;
                        float _39148 = (_39137 == 0.0f) ? 0.0f : _39146;
                        uint _39150 = (_39117 >> 8u) & 15u;
                        uint _39152 = (_39119 >> 8u) & 15u;
                        precise float _39153 = 0.0039215688593685626983642578125f * _39139;
                        float _39155 = (_39139 == 0.0f) ? 0.0f : _39153;
                        uint _39157 = (_39123 >> 8u) & 15u;
                        precise float _39158 = 0.0039215688593685626983642578125f * _39141;
                        float _39160 = (_39141 == 0.0f) ? 0.0f : _39158;
                        precise float _39161 = 0.0039215688593685626983642578125f * _39143;
                        float _39163 = (_39143 == 0.0f) ? 0.0f : _39161;
                        float _39165 = float(_39145 & 255u);
                        precise float _39166 = _39155 * _39155;
                        float _39168 = (_39155 == 0.0f) ? 0.0f : _39166;
                        precise float _39171 = _39160 * _39160;
                        precise float _39178 = _39148 * _39148;
                        precise float _39181 = _39163 * _39163;
                        float _39183 = (_39163 == 0.0f) ? 0.0f : _39181;
                        uint _39651;
                        uint _39652;
                        uint _39653;
                        uint _39654;
                        uint _39655;
                        if (_39089 ? (!_39094) : true)
                        {
                            _39651 = 1065353216u;
                            _39652 = asuint(_39131);
                            _39653 = asuint(_39110);
                            _39654 = 4294967295u;
                            _39655 = _37788;
                        }
                        else
                        {
                            precise float _39199 = _38991 * _39090;
                            precise float _39202 = _38999 * _39091;
                            precise float _39205 = _38867 + _38867;
                            precise float _39207 = _39031 + _39031;
                            precise float _39208 = 1.0f - mad(_38999, _39063, _39074);
                            float _39209 = abs(_38909);
                            precise float _39210 = _39209 * _39205;
                            float _39214 = ((_39209 == 0.0f) || (_39205 == 0.0f)) ? 0.0f : _39210;
                            uint _39223 = asuint(asfloat(table_lists.Load<uint>((_169 >> 2u) * 4 + 0)));
                            bool _39225 = (_39223 >> 31u) != 0u;
                            uint _39228 = _39225 ? (_39223 << 4u) : 0u;
                            uint _39229 = min((_39225 ? HEAP_VIEW_SLOT : _39223), NULL_SLOT);
                            uint _39232 = min(_39228, 2147483584u) >> 2u;
                            float3 _39242 = asfloat(uint3(heap_ByteAddressBuffer(_39229).Load<uint>(_39232 * 4 + 0), heap_ByteAddressBuffer(_39229).Load<uint>((_39232 + 1u) * 4 + 0), heap_ByteAddressBuffer(_39229).Load<uint>((_39232 + 2u) * 4 + 0)));
                            uint _39248 = min((_39228 + 16u), 2147483584u) >> 2u;
                            float3 _39258 = asfloat(uint3(heap_ByteAddressBuffer(_39229).Load<uint>(_39248 * 4 + 0), heap_ByteAddressBuffer(_39229).Load<uint>((_39248 + 1u) * 4 + 0), heap_ByteAddressBuffer(_39229).Load<uint>((_39248 + 2u) * 4 + 0)));
                            uint _39264 = min((_39228 + 32u), 2147483584u) >> 2u;
                            float3 _39274 = asfloat(uint3(heap_ByteAddressBuffer(_39229).Load<uint>(_39264 * 4 + 0), heap_ByteAddressBuffer(_39229).Load<uint>((_39264 + 1u) * 4 + 0), heap_ByteAddressBuffer(_39229).Load<uint>((_39264 + 2u) * 4 + 0)));
                            uint _39280 = min((_39228 + 48u), 2147483584u) >> 2u;
                            float3 _39290 = asfloat(uint3(heap_ByteAddressBuffer(_39229).Load<uint>(_39280 * 4 + 0), heap_ByteAddressBuffer(_39229).Load<uint>((_39280 + 1u) * 4 + 0), heap_ByteAddressBuffer(_39229).Load<uint>((_39280 + 2u) * 4 + 0)));
                            float _39291 = _39290.x;
                            float _39292 = _39290.y;
                            float _39293 = _39290.z;
                            uint _39298 = asuint(asfloat(table_lists.Load<uint>((_139 >> 2u) * 4 + 0)));
                            uint _39299 = min(_39298, NULL_SLOT);
                            uint _39308 = asuint(asfloat(view_shifts.Load<uint>((min((min(_39298, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                            uint _39309 = 16u + _39308;
                            uint _39317 = 20u + _39308;
                            uint _39325 = 24u + _39308;
                            uint _39333 = 28u + _39308;
                            uint _39341 = 32u + _39308;
                            uint _39349 = 36u + _39308;
                            uint _39357 = 40u + _39308;
                            uint _39365 = 44u + _39308;
                            uint _39373 = 48u + _39308;
                            precise float _39381 = _39032 + _39032;
                            precise float _39382 = (-0.0f) - _39207;
                            float _39383 = mad(_39382, _38999, 1.0f);
                            float4 _39395 = heap_Texture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((min((((_105 + 224u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0))), NULL_SLOT)).GatherRed(_61, float2((_39066 || _39096) ? 0.0f : _39199, (_39071 || _39101) ? 0.0f : _39202));
                            float _39400 = mad(_39381, _38991, -1.0f);
                            precise float _39402 = _39214 * _39037;
                            float _39405 = ((_39214 == 0.0f) || _39102) ? 0.0f : _39402;
                            float _39411 = mad(_39258.x, _39077, mad(_39258.y, _39208, _39258.z));
                            float _39412 = mad(_39242.x, _39077, mad(_39242.y, _39208, _39242.z));
                            float _39414 = mad(_39274.x, _39077, mad(_39274.y, _39208, _39274.z));
                            precise float _39416 = ((((1065353216u | _38070) & 2147483647u) == 0u) ? asfloat(1065353216u & _38070) : max(1.0f, asfloat(_38070))) * asfloat((_39089 && (_39094 && (0.0f > _38909))) ? 1077936128u : 1099956224u);
                            float _39417 = mad(asfloat(heap_ByteAddressBuffer(_39299).Load<uint>((min(((_39333 < _39308) ? 28u : _39333), 2147483584u) >> 2u) * 4 + 0)), _39400, mad(_39383, asfloat(heap_ByteAddressBuffer(_39299).Load<uint>((min(((_39341 < _39308) ? 32u : _39341), 2147483584u) >> 2u) * 4 + 0)), asfloat(heap_ByteAddressBuffer(_39299).Load<uint>((min(((_39349 < _39308) ? 36u : _39349), 2147483584u) >> 2u) * 4 + 0))));
                            float _39418 = mad(asfloat(heap_ByteAddressBuffer(_39299).Load<uint>((min(((_39309 < _39308) ? 16u : _39309), 2147483584u) >> 2u) * 4 + 0)), _39400, mad(_39383, asfloat(heap_ByteAddressBuffer(_39299).Load<uint>((min(((_39317 < _39308) ? 20u : _39317), 2147483584u) >> 2u) * 4 + 0)), asfloat(heap_ByteAddressBuffer(_39299).Load<uint>((min(((_39325 < _39308) ? 24u : _39325), 2147483584u) >> 2u) * 4 + 0))));
                            float _39419 = mad(asfloat(heap_ByteAddressBuffer(_39299).Load<uint>((min(((_39357 < _39308) ? 40u : _39357), 2147483584u) >> 2u) * 4 + 0)), _39400, mad(_39383, asfloat(heap_ByteAddressBuffer(_39299).Load<uint>((min(((_39365 < _39308) ? 44u : _39365), 2147483584u) >> 2u) * 4 + 0)), asfloat(heap_ByteAddressBuffer(_39299).Load<uint>((min(((_39373 < _39308) ? 48u : _39373), 2147483584u) >> 2u) * 4 + 0))));
                            precise float _39421 = _39416 * _39405;
                            float _39425 = ((_39416 == 0.0f) || (_39405 == 0.0f)) ? 0.0f : _39421;
                            float _39426 = abs(_39395.z);
                            precise float _39427 = _39411 * _39426;
                            bool _39428 = _39411 == 0.0f;
                            bool _39429 = _39426 == 0.0f;
                            float _39432 = abs(_39395.y);
                            precise float _39433 = _39411 * _39432;
                            bool _39434 = _39432 == 0.0f;
                            float _39437 = abs(_39395.w);
                            precise float _39438 = _39411 * _39437;
                            bool _39439 = _39437 == 0.0f;
                            precise float _39442 = _39412 * _39426;
                            bool _39443 = _39412 == 0.0f;
                            float _39446 = abs(_39395.x);
                            precise float _39447 = _39411 * _39446;
                            bool _39448 = _39446 == 0.0f;
                            precise float _39451 = (-0.0f) - ((_39428 || _39429) ? 0.0f : _39427);
                            precise float _39453 = (-0.0f) - ((_39428 || _39434) ? 0.0f : _39433);
                            precise float _39455 = _39412 * _39432;
                            precise float _39458 = _39412 * _39437;
                            precise float _39461 = (-0.0f) - ((_39428 || _39439) ? 0.0f : _39438);
                            precise float _39463 = (-0.0f) - ((_39428 || _39448) ? 0.0f : _39447);
                            precise float _39465 = _39414 * _39426;
                            bool _39466 = _39414 == 0.0f;
                            precise float _39469 = (-0.0f) - ((_39443 || _39429) ? 0.0f : _39442);
                            precise float _39471 = _39414 * _39432;
                            precise float _39474 = _39292 + mad(_39417, _39209, _39451);
                            precise float _39475 = (-0.0f) - ((_39443 || _39434) ? 0.0f : _39455);
                            precise float _39477 = _39412 * _39446;
                            precise float _39480 = _39292 + mad(_39417, _39209, _39453);
                            precise float _39481 = _39414 * _39437;
                            precise float _39484 = (-0.0f) - ((_39443 || _39439) ? 0.0f : _39458);
                            precise float _39486 = _39292 + mad(_39417, _39209, _39461);
                            precise float _39487 = (-0.0f) - ((_39466 || _39429) ? 0.0f : _39465);
                            precise float _39489 = (-0.0f) - ((_39466 || _39434) ? 0.0f : _39471);
                            precise float _39491 = (-0.0f) - asfloat(heap_ByteAddressBuffer(_39008).Load<uint>((min(((_39046 < _39017) ? 276u : _39046), 2147483584u) >> 2u) * 4 + 0));
                            precise float _39492 = _39491 * _39474;
                            bool _39493 = _39491 == 0.0f;
                            bool _39494 = _39474 == 0.0f;
                            precise float _39497 = _39291 + mad(_39418, _39209, _39469);
                            precise float _39498 = _39474 * _39474;
                            precise float _39500 = _39414 * _39446;
                            precise float _39503 = (-0.0f) - ((_39443 || _39448) ? 0.0f : _39477);
                            precise float _39505 = _39291 + mad(_39418, _39209, _39475);
                            precise float _39506 = _39491 * _39480;
                            bool _39507 = _39480 == 0.0f;
                            precise float _39510 = _39480 * _39480;
                            precise float _39512 = _39292 + mad(_39417, _39209, _39463);
                            precise float _39513 = (-0.0f) - ((_39466 || _39439) ? 0.0f : _39481);
                            precise float _39515 = _39491 * _39486;
                            bool _39516 = _39486 == 0.0f;
                            precise float _39519 = _39291 + mad(_39418, _39209, _39484);
                            precise float _39520 = _39486 * _39486;
                            precise float _39522 = (-0.0f) - ((_39466 || _39448) ? 0.0f : _39500);
                            precise float _39524 = _39291 + mad(_39418, _39209, _39503);
                            precise float _39525 = _39491 * _39512;
                            bool _39526 = _39512 == 0.0f;
                            precise float _39529 = _39512 * _39512;
                            precise float _39531 = _39293 + mad(_39419, _39209, _39487);
                            precise float _39532 = (-0.0f) - asfloat(heap_ByteAddressBuffer(_39008).Load<uint>((min(((_39038 < _39017) ? 272u : _39038), 2147483584u) >> 2u) * 4 + 0));
                            precise float _39535 = _39293 + mad(_39419, _39209, _39489);
                            precise float _39538 = _39293 + mad(_39419, _39209, _39513);
                            precise float _39541 = (-0.0f) - asfloat(heap_ByteAddressBuffer(_39008).Load<uint>((min(((_39054 < _39017) ? 280u : _39054), 2147483584u) >> 2u) * 4 + 0));
                            float _39542 = mad(_39541, _39531, mad(_39532, _39497, (_39493 || _39494) ? 0.0f : _39492));
                            precise float _39544 = _39293 + mad(_39419, _39209, _39522);
                            float _39547 = mad(_39541, _39535, mad(_39532, _39505, (_39493 || _39507) ? 0.0f : _39506));
                            float _39549 = mad(_39541, _39538, mad(_39532, _39519, (_39493 || _39516) ? 0.0f : _39515));
                            float _39551 = mad(_39541, _39544, mad(_39532, _39524, (_39493 || _39526) ? 0.0f : _39525));
                            precise float _39553 = (-0.0f) - _39542;
                            precise float _39555 = (-0.0f) - _39547;
                            precise float _39557 = (-0.0f) - _39549;
                            precise float _39559 = (-0.0f) - _39551;
                            float _39572 = asfloat((_39089 && (_39094 && ((0u != _39145) && (sqrt(mad(_39553, _39542, mad(_39531, _39531, mad(_39497, _39497, _39494 ? 0.0f : _39498)))) < _39425)))) ? 1065353216u : 0u);
                            precise float _39573 = _39110 * _39572;
                            float _39577 = ((_39110 == 0.0f) || (_39572 == 0.0f)) ? 0.0f : _39573;
                            float _39588 = asfloat((_39089 && (_39094 && ((0u != _39152) && (sqrt(mad(_39555, _39547, mad(_39535, _39535, mad(_39505, _39505, _39507 ? 0.0f : _39510)))) < _39425)))) ? 1065353216u : 0u);
                            precise float _39589 = _39127 * _39588;
                            float _39593 = ((_39127 == 0.0f) || (_39588 == 0.0f)) ? 0.0f : _39589;
                            float _39598 = asfloat((_39089 && (_39094 && ((0u != _39157) && (sqrt(mad(_39557, _39549, mad(_39538, _39538, mad(_39519, _39519, _39516 ? 0.0f : _39520)))) < _39425)))) ? 1065353216u : 0u);
                            precise float _39600 = _39131 * _39598;
                            float _39604 = ((_39131 == 0.0f) || (_39598 == 0.0f)) ? 0.0f : _39600;
                            float _39605 = asfloat((_39089 && (_39094 && ((0u != _39150) && (sqrt(mad(_39559, _39551, mad(_39544, _39544, mad(_39524, _39524, _39526 ? 0.0f : _39529)))) < _39425)))) ? 1065353216u : 0u);
                            precise float _39607 = _39135 * _39605;
                            float _39611 = ((_39135 == 0.0f) || (_39605 == 0.0f)) ? 0.0f : _39607;
                            uint _39612 = asuint(_39611);
                            precise float _39613 = mad(_39131, _39598, _39577) + mad(_39135, _39605, _39593);
                            uint _47765;
                            uint _47766;
                            uint _47767;
                            uint _47768;
                            uint _47769;
                            if (9.9999997473787516355514526367188e-05f < _39613)
                            {
                                precise float _39615 = 1.0f / _39613;
                                precise float _39616 = _39615 * _39577;
                                bool _39617 = _39615 == 0.0f;
                                float _39620 = (_39617 || (_39577 == 0.0f)) ? 0.0f : _39616;
                                precise float _39622 = _39615 * _39604;
                                float _39625 = (_39617 || (_39604 == 0.0f)) ? 0.0f : _39622;
                                precise float _39626 = _39615 * _39593;
                                float _39629 = (_39617 || (_39593 == 0.0f)) ? 0.0f : _39626;
                                precise float _39630 = _39165 * _39620;
                                bool _39632 = _39620 == 0.0f;
                                precise float _39635 = _39168 * _39620;
                                precise float _39641 = _39615 * _39611;
                                float _39644 = (_39617 || (_39611 == 0.0f)) ? 0.0f : _39641;
                                _47765 = asuint(mad(float(_39150 & 255u), _39644, mad(float(_39152 & 255u), _39629, mad(float(_39157 & 255u), _39625, ((_39165 == 0.0f) || _39632) ? 0.0f : _39630))));
                                _47766 = _39612;
                                _47767 = asuint(_39620);
                                _47768 = 0u;
                                _47769 = asuint(mad((_39160 == 0.0f) ? 0.0f : _39171, _39644, mad(_39183, _39629, mad((_39148 == 0.0f) ? 0.0f : _39178, _39625, ((_39168 == 0.0f) || _39632) ? 0.0f : _39635))));
                            }
                            else
                            {
                                _47765 = 1065353216u;
                                _47766 = _39612;
                                _47767 = asuint(_39577);
                                _47768 = 4294967295u;
                                _47769 = _37788;
                            }
                            _39651 = _47765;
                            _39652 = _47766;
                            _39653 = _47767;
                            _39654 = _47768;
                            _39655 = _47769;
                        }
                        bool _39656 = 4294967295u == _39654;
                        precise float _39659 = 1.0f / abs(_38909);
                        precise float _39662 = (-0.0f) - _23837;
                        _39676 = (0u != (_39656 ? ((_39656 && (abs(asfloat(_39656 ? asuint(mad(_39662, asfloat(_39656 ? asuint(_39659) : _39652), 1.0f)) : _39652)) >= asfloat(_38069))) ? uint(_39656) : 0u) : 0u)) ? 4294967295u : 0u;
                        _39677 = _39651;
                        _39678 = asuint(_39183);
                        _39679 = _39653;
                        _39680 = _39654;
                        _39681 = _39655;
                    }
                    uint _39771;
                    uint _39772;
                    if (4294967295u == _39676)
                    {
                        precise float _39685 = 1.0f / abs(asfloat(_38044));
                        float _39686 = asfloat(_38048);
                        precise float _39687 = 0.25f * _39686;
                        bool _39688 = _39686 == 0.0f;
                        precise float _39690 = 1.0f / _23837;
                        float _39691 = asfloat(_37788);
                        precise float _39695 = 1.0f / abs(asfloat(_38045));
                        precise float _39697 = (-0.0f) - abs(_38909);
                        float _39699 = asfloat(_38010);
                        precise float _39703 = 1.0f / abs(asfloat(_38023));
                        bool _39706 = 0.02500000037252902984619140625f > abs(mad(_39697, _39685, 1.0f));
                        float _39707 = asfloat(_38019);
                        bool _39712 = 0.02500000037252902984619140625f > abs(mad(_39697, _39690, 1.0f));
                        bool _39715 = 0.02500000037252902984619140625f > abs(mad(_39697, _39695, 1.0f));
                        bool _39719 = 0.02500000037252902984619140625f > abs(mad(_39697, _39703, 1.0f));
                        uint _47763;
                        uint _47764;
                        if (_39706 ? false : (_39712 ? false : (_39715 ? false : (!_39719))))
                        {
                            _47763 = 0u;
                            _47764 = asuint(mad(0.25f, _39707, mad(0.25f, _39699, mad(0.25f, _39691, _39688 ? 0.0f : _39687))));
                        }
                        else
                        {
                            float _39726 = asfloat(_39712 ? 1065353216u : 0u);
                            float _39727 = asfloat(_39706 ? 1065353216u : 0u);
                            precise float _39728 = _39726 + _39727;
                            float _39729 = asfloat(_39719 ? 1065353216u : 0u);
                            float _39730 = asfloat(_39715 ? 1065353216u : 0u);
                            precise float _39731 = _39729 + _39730;
                            precise float _39732 = _39728 + _39731;
                            precise float _39733 = 1.0f / _39732;
                            precise float _39734 = _39733 * _39727;
                            bool _39735 = _39733 == 0.0f;
                            float _39738 = (_39735 || (_39727 == 0.0f)) ? 0.0f : _39734;
                            precise float _39739 = _39733 * _39726;
                            float _39742 = (_39735 || (_39726 == 0.0f)) ? 0.0f : _39739;
                            precise float _39743 = _39733 * _39730;
                            float _39746 = (_39735 || (_39730 == 0.0f)) ? 0.0f : _39743;
                            precise float _39747 = _39733 * _39729;
                            float _39750 = (_39735 || (_39729 == 0.0f)) ? 0.0f : _39747;
                            precise float _39751 = _39686 * _39738;
                            bool _39752 = _39738 == 0.0f;
                            float _39755 = asfloat(_38059);
                            precise float _39756 = _39755 * _39738;
                            _47763 = asuint(mad(asfloat(_38054), _39750, mad(asfloat(_38055), _39746, mad(asfloat(_38050), _39742, ((_39755 == 0.0f) || _39752) ? 0.0f : _39756))));
                            _47764 = asuint(mad(_39707, _39750, mad(_39699, _39746, mad(_39691, _39742, (_39688 || _39752) ? 0.0f : _39751))));
                        }
                        _39771 = _47763;
                        _39772 = _47764;
                    }
                    else
                    {
                        _39771 = _39677;
                        _39772 = _39681;
                    }
                    uint _39775 = (0.000244140625f <= asfloat(_39772)) ? _39772 : 0u;
                    float _39781 = asfloat(_39775);
                    uint _39796;
                    uint _39797;
                    uint _39798;
                    if (countbits(WaveActiveBallot(!(asfloat(WaveReadLaneAt(_39775, firstbitlow(WaveActiveBallot(true).x))) == _39781)).x) != 0u)
                    {
                        _39796 = 0u;
                        _39797 = 0u;
                        _39798 = 0u;
                    }
                    else
                    {
                        _39796 = uint((0.0f == _39781) && ((0.0f == _38782) && _38812));
                        _39797 = uint((1.0f == _39781) && (_38812 && (1.0f == _38782)));
                        _39798 = uint(_38812);
                    }
                    precise float _39801 = 0.5f + asfloat(_39771);
                    uint _39802 = WaveReadLaneFirst(_39798);
                    uint _39803 = uint(_39801);
                    uint _39809 = (((15u < _39803) ? 15u : _39803) << 8u) | uint(mad(255.0f, sqrt(_39781), 0.5f));
                    heap_RWTexture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((_38758 >> 2u) * 4 + 0))), NULL_SLOT))[uint2(_23294, _23293)] = asfloat(_39809).xxxx;
                    uint _39843 = asuint(heap_Texture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((_293 >> 2u) * 4 + 0))), NULL_SLOT)).Load(int3(uint2(_23283, _23281), 0u)).y);
                    precise float _39844 = _38891 - heap_Texture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((_279 >> 2u) * 4 + 0))), NULL_SLOT)).Load(int3(uint2(_23283, _23281), 0u)).x;
                    uint _39847 = 7u & _39843;
                    precise float _39848 = 1.0f / _39844;
                    uint _39849 = 1u & (_39843 >> 6u);
                    precise float _39853 = _38875 * _39848;
                    float _39856 = (_38902 || (_39848 == 0.0f)) ? 0.0f : _39853;
                    precise float _39859 = (-0.0f) - _39856;
                    float _39860 = ((1u == (3u & _39843)) || ((2u == _39847) || (1u == _39849))) ? _39859 : _39856;
                    uint _39888;
                    uint _39889;
                    uint _39890;
                    if (_38002)
                    {
                        precise float _39862 = 1.0f / abs(_39860);
                        precise float _39863 = (-0.0f) - _23837;
                        float _39864 = mad(_39863, _39862, 1.0f);
                        uint _39865 = asuint(_39864);
                        bool _39867 = 0.0199999995529651641845703125f > abs(_39864);
                        _39888 = 0u;
                        _39889 = _39867 ? ((_39867 && ((_39867 ? ((_39867 ? ((_39867 && (0.0f > _39860)) ? 4294967295u : 0u) : _39865) + uint(_39867 && (0.0f < _39860))) : _39865) != (_39867 ? ((_39867 ? (_23272 ? 4294967295u : 0u) : 4294967295u) + uint(_39867 && (0.0f < _370))) : 4294967295u))) ? 4294967295u : 0u) : 4294967295u;
                        _39890 = _37788;
                    }
                    else
                    {
                        _39888 = _39847;
                        _39889 = _39849;
                        _39890 = _39680;
                    }
                    uint _40631;
                    uint _40632;
                    uint _40633;
                    uint _40634;
                    uint _40635;
                    uint _40636;
                    uint _40637;
                    if (_38002)
                    {
                        _40631 = _39888;
                        _40632 = _39889;
                        _40633 = _39809;
                        _40634 = _39809;
                        _40635 = _39678;
                        _40636 = _39679;
                        _40637 = _39890;
                    }
                    else
                    {
                        uint _39907 = asuint(asfloat(table_lists.Load<uint>((_139 >> 2u) * 4 + 0)));
                        uint _39908 = min(_39907, NULL_SLOT);
                        uint _39917 = asuint(asfloat(view_shifts.Load<uint>((min((min(_39907, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                        uint _39918 = 68u + _39917;
                        float _39925 = asfloat(heap_ByteAddressBuffer(_39908).Load<uint>((min(((_39918 < _39917) ? 68u : _39918), 2147483584u) >> 2u) * 4 + 0));
                        uint _39926 = 72u + _39917;
                        float _39933 = asfloat(heap_ByteAddressBuffer(_39908).Load<uint>((min(((_39926 < _39917) ? 72u : _39926), 2147483584u) >> 2u) * 4 + 0));
                        uint _39934 = 76u + _39917;
                        float _39941 = asfloat(heap_ByteAddressBuffer(_39908).Load<uint>((min(((_39934 < _39917) ? 76u : _39934), 2147483584u) >> 2u) * 4 + 0));
                        uint _39942 = 80u + _39917;
                        float _39949 = asfloat(heap_ByteAddressBuffer(_39908).Load<uint>((min(((_39942 < _39917) ? 80u : _39942), 2147483584u) >> 2u) * 4 + 0));
                        uint _39957 = asuint(asfloat(table_lists.Load<uint>((min(((_105 >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                        uint _39958 = min(_39957, NULL_SLOT);
                        uint _39967 = asuint(asfloat(view_shifts.Load<uint>((min((min(_39957, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                        precise float _39982 = 0.5f + float(_23283);
                        precise float _39983 = 0.5f + float(_23281);
                        float4 _39984 = heap_Texture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((min((((_105 + 256u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0))), NULL_SLOT)).Load(int3(uint2(_23283, _23281), 0u));
                        precise float _39988 = 1.0f / _39933;
                        uint _39989 = 272u + _39967;
                        uint _39997 = 276u + _39967;
                        uint _40005 = 280u + _39967;
                        precise float _40013 = _39984.x + _39982;
                        precise float _40014 = _39984.y + _39983;
                        precise float _40015 = _39941 * _40013;
                        bool _40016 = _39941 == 0.0f;
                        float _40019 = (_40016 || (_40013 == 0.0f)) ? 0.0f : _40015;
                        precise float _40020 = _39949 * _40014;
                        bool _40021 = _39949 == 0.0f;
                        float _40024 = (_40021 || (_40014 == 0.0f)) ? 0.0f : _40020;
                        precise float _40025 = 1.0f / _39925;
                        float _40026 = mad(_39925, _40019, -0.5f);
                        float _40027 = mad(_39933, _40024, -0.5f);
                        float _40028 = mad(_40019, 2.0f, -1.0f);
                        float _40033 = frac(_40027);
                        float _40035 = (_40033 >= 1.0f) ? 0.999999940395355224609375f : _40033;
                        float _40036 = frac(_40026);
                        float _40038 = (_40036 >= 1.0f) ? 0.999999940395355224609375f : _40036;
                        bool _40040 = abs(mad(_40024, 2.0f, -1.0f)) < 1.0f;
                        precise float _40041 = 1.0f + floor(_40026);
                        precise float _40042 = 1.0f + floor(_40027);
                        precise float _40043 = 1.0f - _40035;
                        bool _40045 = abs(_40028) < 1.0f;
                        precise float _40046 = _40041 * _40025;
                        bool _40047 = _40041 == 0.0f;
                        precise float _40051 = _40042 * _39988;
                        bool _40052 = _40042 == 0.0f;
                        bool _40053 = _39988 == 0.0f;
                        precise float _40056 = 1.0f - _40038;
                        precise float _40057 = _40043 * _40038;
                        bool _40058 = _40043 == 0.0f;
                        bool _40059 = _40038 == 0.0f;
                        float _40061 = (_40058 || _40059) ? 0.0f : _40057;
                        float4 _40065 = heap_Texture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((min((((_105 + 160u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0))), NULL_SLOT)).GatherRed(_61, float2((_40047 || (_40025 == 0.0f)) ? 0.0f : _40046, (_40052 || _40053) ? 0.0f : _40051));
                        uint _40067 = asuint(_40065.x);
                        uint _40069 = asuint(_40065.y);
                        uint _40071 = asuint(_40065.z);
                        uint _40073 = asuint(_40065.w);
                        precise float _40074 = _40035 * _40038;
                        bool _40075 = _40035 == 0.0f;
                        float _40077 = (_40075 || _40059) ? 0.0f : _40074;
                        precise float _40078 = _40043 * _40056;
                        bool _40079 = _40056 == 0.0f;
                        float _40081 = (_40058 || _40079) ? 0.0f : _40078;
                        precise float _40083 = _40056 * _40035;
                        float _40085 = (_40079 || _40075) ? 0.0f : _40083;
                        float _40088 = float(_40073 & 255u);
                        float _40090 = float(_40071 & 255u);
                        float _40092 = float(_40067 & 255u);
                        float _40094 = float(_40069 & 255u);
                        uint _40096 = (_40071 >> 8u) & 15u;
                        precise float _40097 = 0.0039215688593685626983642578125f * _40088;
                        float _40099 = (_40088 == 0.0f) ? 0.0f : _40097;
                        uint _40101 = (_40067 >> 8u) & 15u;
                        uint _40103 = (_40069 >> 8u) & 15u;
                        precise float _40104 = 0.0039215688593685626983642578125f * _40090;
                        float _40106 = (_40090 == 0.0f) ? 0.0f : _40104;
                        uint _40108 = (_40073 >> 8u) & 15u;
                        precise float _40109 = 0.0039215688593685626983642578125f * _40092;
                        float _40111 = (_40092 == 0.0f) ? 0.0f : _40109;
                        precise float _40112 = 0.0039215688593685626983642578125f * _40094;
                        float _40114 = (_40094 == 0.0f) ? 0.0f : _40112;
                        float _40116 = float(_40096 & 255u);
                        precise float _40118 = _40106 * _40106;
                        float _40120 = (_40106 == 0.0f) ? 0.0f : _40118;
                        precise float _40124 = _40111 * _40111;
                        precise float _40131 = _40099 * _40099;
                        float _40133 = (_40099 == 0.0f) ? 0.0f : _40131;
                        uint _40134 = asuint(_40133);
                        precise float _40135 = _40114 * _40114;
                        uint _40605;
                        uint _40606;
                        uint _40607;
                        uint _40608;
                        uint _40609;
                        uint _40610;
                        if (_40040 ? (!_40045) : true)
                        {
                            _40605 = 1065353216u;
                            _40606 = asuint(_40081);
                            _40607 = asuint(_40085);
                            _40608 = _40134;
                            _40609 = 4294967295u;
                            _40610 = _37788;
                        }
                        else
                        {
                            precise float _40152 = _39941 * _40041;
                            precise float _40155 = _39949 * _40042;
                            precise float _40158 = _38867 + _38867;
                            precise float _40160 = _39983 + _39983;
                            precise float _40161 = 1.0f - mad(_39949, _40014, _40024);
                            float _40162 = abs(_39860);
                            precise float _40163 = _40162 * _40158;
                            float _40167 = ((_40162 == 0.0f) || (_40158 == 0.0f)) ? 0.0f : _40163;
                            uint _40176 = asuint(asfloat(table_lists.Load<uint>((_169 >> 2u) * 4 + 0)));
                            bool _40178 = (_40176 >> 31u) != 0u;
                            uint _40181 = _40178 ? (_40176 << 4u) : 0u;
                            uint _40182 = min((_40178 ? HEAP_VIEW_SLOT : _40176), NULL_SLOT);
                            uint _40185 = min(_40181, 2147483584u) >> 2u;
                            float3 _40195 = asfloat(uint3(heap_ByteAddressBuffer(_40182).Load<uint>(_40185 * 4 + 0), heap_ByteAddressBuffer(_40182).Load<uint>((_40185 + 1u) * 4 + 0), heap_ByteAddressBuffer(_40182).Load<uint>((_40185 + 2u) * 4 + 0)));
                            uint _40201 = min((_40181 + 16u), 2147483584u) >> 2u;
                            float3 _40211 = asfloat(uint3(heap_ByteAddressBuffer(_40182).Load<uint>(_40201 * 4 + 0), heap_ByteAddressBuffer(_40182).Load<uint>((_40201 + 1u) * 4 + 0), heap_ByteAddressBuffer(_40182).Load<uint>((_40201 + 2u) * 4 + 0)));
                            uint _40217 = min((_40181 + 32u), 2147483584u) >> 2u;
                            float3 _40227 = asfloat(uint3(heap_ByteAddressBuffer(_40182).Load<uint>(_40217 * 4 + 0), heap_ByteAddressBuffer(_40182).Load<uint>((_40217 + 1u) * 4 + 0), heap_ByteAddressBuffer(_40182).Load<uint>((_40217 + 2u) * 4 + 0)));
                            uint _40233 = min((_40181 + 48u), 2147483584u) >> 2u;
                            float3 _40243 = asfloat(uint3(heap_ByteAddressBuffer(_40182).Load<uint>(_40233 * 4 + 0), heap_ByteAddressBuffer(_40182).Load<uint>((_40233 + 1u) * 4 + 0), heap_ByteAddressBuffer(_40182).Load<uint>((_40233 + 2u) * 4 + 0)));
                            float _40244 = _40243.x;
                            float _40245 = _40243.y;
                            float _40246 = _40243.z;
                            uint _40251 = asuint(asfloat(table_lists.Load<uint>((_139 >> 2u) * 4 + 0)));
                            uint _40252 = min(_40251, NULL_SLOT);
                            uint _40261 = asuint(asfloat(view_shifts.Load<uint>((min((min(_40251, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                            uint _40262 = 16u + _40261;
                            uint _40270 = 20u + _40261;
                            uint _40278 = 24u + _40261;
                            uint _40286 = 28u + _40261;
                            uint _40294 = 32u + _40261;
                            uint _40302 = 36u + _40261;
                            uint _40310 = 40u + _40261;
                            uint _40318 = 44u + _40261;
                            uint _40326 = 48u + _40261;
                            precise float _40334 = _39982 + _39982;
                            precise float _40335 = (-0.0f) - _40160;
                            float _40336 = mad(_40335, _39949, 1.0f);
                            float4 _40348 = heap_Texture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((min((((_105 + 224u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0))), NULL_SLOT)).GatherRed(_61, float2((_40016 || _40047) ? 0.0f : _40152, (_40021 || _40052) ? 0.0f : _40155));
                            float _40353 = mad(_40334, _39941, -1.0f);
                            precise float _40356 = _40167 * _39988;
                            float _40359 = ((_40167 == 0.0f) || _40053) ? 0.0f : _40356;
                            float _40365 = mad(_40211.x, _40028, mad(_40211.y, _40161, _40211.z));
                            float _40366 = mad(_40195.x, _40028, mad(_40195.y, _40161, _40195.z));
                            float _40368 = mad(_40227.x, _40028, mad(_40227.y, _40161, _40227.z));
                            precise float _40370 = ((((1065353216u | _38070) & 2147483647u) == 0u) ? asfloat(1065353216u & _38070) : max(1.0f, asfloat(_38070))) * asfloat((_40040 && (_40045 && (0.0f > _39860))) ? 1077936128u : 1099956224u);
                            float _40371 = mad(asfloat(heap_ByteAddressBuffer(_40252).Load<uint>((min(((_40286 < _40261) ? 28u : _40286), 2147483584u) >> 2u) * 4 + 0)), _40353, mad(_40336, asfloat(heap_ByteAddressBuffer(_40252).Load<uint>((min(((_40294 < _40261) ? 32u : _40294), 2147483584u) >> 2u) * 4 + 0)), asfloat(heap_ByteAddressBuffer(_40252).Load<uint>((min(((_40302 < _40261) ? 36u : _40302), 2147483584u) >> 2u) * 4 + 0))));
                            float _40372 = mad(asfloat(heap_ByteAddressBuffer(_40252).Load<uint>((min(((_40262 < _40261) ? 16u : _40262), 2147483584u) >> 2u) * 4 + 0)), _40353, mad(_40336, asfloat(heap_ByteAddressBuffer(_40252).Load<uint>((min(((_40270 < _40261) ? 20u : _40270), 2147483584u) >> 2u) * 4 + 0)), asfloat(heap_ByteAddressBuffer(_40252).Load<uint>((min(((_40278 < _40261) ? 24u : _40278), 2147483584u) >> 2u) * 4 + 0))));
                            float _40373 = mad(asfloat(heap_ByteAddressBuffer(_40252).Load<uint>((min(((_40310 < _40261) ? 40u : _40310), 2147483584u) >> 2u) * 4 + 0)), _40353, mad(_40336, asfloat(heap_ByteAddressBuffer(_40252).Load<uint>((min(((_40318 < _40261) ? 44u : _40318), 2147483584u) >> 2u) * 4 + 0)), asfloat(heap_ByteAddressBuffer(_40252).Load<uint>((min(((_40326 < _40261) ? 48u : _40326), 2147483584u) >> 2u) * 4 + 0))));
                            precise float _40374 = _40370 * _40359;
                            float _40378 = ((_40370 == 0.0f) || (_40359 == 0.0f)) ? 0.0f : _40374;
                            float _40379 = abs(_40348.z);
                            precise float _40380 = _40365 * _40379;
                            bool _40381 = _40365 == 0.0f;
                            bool _40382 = _40379 == 0.0f;
                            float _40385 = abs(_40348.y);
                            precise float _40386 = _40365 * _40385;
                            bool _40387 = _40385 == 0.0f;
                            float _40390 = abs(_40348.w);
                            precise float _40391 = _40365 * _40390;
                            bool _40392 = _40390 == 0.0f;
                            precise float _40395 = _40366 * _40379;
                            bool _40396 = _40366 == 0.0f;
                            float _40399 = abs(_40348.x);
                            precise float _40400 = _40365 * _40399;
                            bool _40401 = _40399 == 0.0f;
                            precise float _40404 = (-0.0f) - ((_40381 || _40382) ? 0.0f : _40380);
                            precise float _40406 = (-0.0f) - ((_40381 || _40387) ? 0.0f : _40386);
                            precise float _40408 = _40366 * _40385;
                            precise float _40411 = _40366 * _40390;
                            precise float _40414 = (-0.0f) - ((_40381 || _40392) ? 0.0f : _40391);
                            precise float _40416 = (-0.0f) - ((_40381 || _40401) ? 0.0f : _40400);
                            precise float _40418 = _40368 * _40379;
                            bool _40419 = _40368 == 0.0f;
                            precise float _40422 = (-0.0f) - ((_40396 || _40382) ? 0.0f : _40395);
                            precise float _40424 = _40368 * _40385;
                            precise float _40427 = _40245 + mad(_40371, _40162, _40404);
                            precise float _40428 = (-0.0f) - ((_40396 || _40387) ? 0.0f : _40408);
                            precise float _40430 = _40366 * _40399;
                            precise float _40433 = _40245 + mad(_40371, _40162, _40406);
                            precise float _40434 = _40368 * _40390;
                            precise float _40437 = (-0.0f) - ((_40396 || _40392) ? 0.0f : _40411);
                            precise float _40439 = _40245 + mad(_40371, _40162, _40414);
                            precise float _40440 = (-0.0f) - ((_40419 || _40382) ? 0.0f : _40418);
                            precise float _40442 = (-0.0f) - ((_40419 || _40387) ? 0.0f : _40424);
                            precise float _40444 = (-0.0f) - asfloat(heap_ByteAddressBuffer(_39958).Load<uint>((min(((_39997 < _39967) ? 276u : _39997), 2147483584u) >> 2u) * 4 + 0));
                            precise float _40445 = _40444 * _40427;
                            bool _40446 = _40444 == 0.0f;
                            bool _40447 = _40427 == 0.0f;
                            precise float _40450 = _40244 + mad(_40372, _40162, _40422);
                            precise float _40451 = _40427 * _40427;
                            precise float _40453 = _40368 * _40399;
                            precise float _40456 = (-0.0f) - ((_40396 || _40401) ? 0.0f : _40430);
                            precise float _40458 = _40244 + mad(_40372, _40162, _40428);
                            precise float _40459 = _40444 * _40433;
                            bool _40460 = _40433 == 0.0f;
                            precise float _40463 = _40433 * _40433;
                            precise float _40465 = _40245 + mad(_40371, _40162, _40416);
                            precise float _40466 = (-0.0f) - ((_40419 || _40392) ? 0.0f : _40434);
                            precise float _40468 = _40444 * _40439;
                            bool _40469 = _40439 == 0.0f;
                            precise float _40472 = _40244 + mad(_40372, _40162, _40437);
                            precise float _40473 = _40439 * _40439;
                            precise float _40475 = (-0.0f) - ((_40419 || _40401) ? 0.0f : _40453);
                            precise float _40477 = _40244 + mad(_40372, _40162, _40456);
                            precise float _40478 = _40444 * _40465;
                            bool _40479 = _40465 == 0.0f;
                            precise float _40482 = _40465 * _40465;
                            precise float _40484 = _40246 + mad(_40373, _40162, _40440);
                            precise float _40485 = (-0.0f) - asfloat(heap_ByteAddressBuffer(_39958).Load<uint>((min(((_39989 < _39967) ? 272u : _39989), 2147483584u) >> 2u) * 4 + 0));
                            precise float _40488 = _40246 + mad(_40373, _40162, _40442);
                            precise float _40491 = _40246 + mad(_40373, _40162, _40466);
                            precise float _40494 = (-0.0f) - asfloat(heap_ByteAddressBuffer(_39958).Load<uint>((min(((_40005 < _39967) ? 280u : _40005), 2147483584u) >> 2u) * 4 + 0));
                            float _40495 = mad(_40494, _40484, mad(_40485, _40450, (_40446 || _40447) ? 0.0f : _40445));
                            precise float _40497 = _40246 + mad(_40373, _40162, _40475);
                            float _40500 = mad(_40494, _40488, mad(_40485, _40458, (_40446 || _40460) ? 0.0f : _40459));
                            float _40502 = mad(_40494, _40491, mad(_40485, _40472, (_40446 || _40469) ? 0.0f : _40468));
                            float _40504 = mad(_40494, _40497, mad(_40485, _40477, (_40446 || _40479) ? 0.0f : _40478));
                            precise float _40506 = (-0.0f) - _40495;
                            precise float _40508 = (-0.0f) - _40500;
                            precise float _40510 = (-0.0f) - _40502;
                            precise float _40512 = (-0.0f) - _40504;
                            float _40525 = asfloat((_40040 && (_40045 && ((0u != _40096) && (sqrt(mad(_40506, _40495, mad(_40484, _40484, mad(_40450, _40450, _40447 ? 0.0f : _40451)))) < _40378)))) ? 1065353216u : 0u);
                            precise float _40526 = _40061 * _40525;
                            float _40530 = ((_40061 == 0.0f) || (_40525 == 0.0f)) ? 0.0f : _40526;
                            float _40540 = asfloat((_40040 && (_40045 && ((0u != _40103) && (sqrt(mad(_40508, _40500, mad(_40488, _40488, mad(_40458, _40458, _40460 ? 0.0f : _40463)))) < _40378)))) ? 1065353216u : 0u);
                            precise float _40541 = _40077 * _40540;
                            float _40545 = ((_40077 == 0.0f) || (_40540 == 0.0f)) ? 0.0f : _40541;
                            float _40550 = asfloat((_40040 && (_40045 && ((0u != _40108) && (sqrt(mad(_40510, _40502, mad(_40491, _40491, mad(_40472, _40472, _40469 ? 0.0f : _40473)))) < _40378)))) ? 1065353216u : 0u);
                            precise float _40552 = _40081 * _40550;
                            float _40556 = ((_40081 == 0.0f) || (_40550 == 0.0f)) ? 0.0f : _40552;
                            float _40557 = asfloat((_40040 && (_40045 && ((0u != _40101) && (sqrt(mad(_40512, _40504, mad(_40497, _40497, mad(_40477, _40477, _40479 ? 0.0f : _40482)))) < _40378)))) ? 1065353216u : 0u);
                            precise float _40559 = _40085 * _40557;
                            float _40563 = ((_40085 == 0.0f) || (_40557 == 0.0f)) ? 0.0f : _40559;
                            uint _40564 = asuint(_40563);
                            precise float _40565 = mad(_40081, _40550, _40530) + mad(_40085, _40557, _40545);
                            uint _47757;
                            uint _47758;
                            uint _47759;
                            uint _47760;
                            uint _47761;
                            uint _47762;
                            if (9.9999997473787516355514526367188e-05f < _40565)
                            {
                                precise float _40568 = 1.0f / _40565;
                                precise float _40570 = _40568 * _40530;
                                bool _40571 = _40568 == 0.0f;
                                float _40574 = (_40571 || (_40530 == 0.0f)) ? 0.0f : _40570;
                                precise float _40575 = _40568 * _40556;
                                float _40578 = (_40571 || (_40556 == 0.0f)) ? 0.0f : _40575;
                                precise float _40579 = _40568 * _40545;
                                float _40582 = (_40571 || (_40545 == 0.0f)) ? 0.0f : _40579;
                                precise float _40583 = _40116 * _40574;
                                bool _40585 = _40574 == 0.0f;
                                precise float _40588 = _40120 * _40574;
                                precise float _40594 = _40568 * _40563;
                                float _40597 = (_40571 || (_40563 == 0.0f)) ? 0.0f : _40594;
                                _47757 = asuint(mad(float(_40101 & 255u), _40597, mad(float(_40103 & 255u), _40582, mad(float(_40108 & 255u), _40578, ((_40116 == 0.0f) || _40585) ? 0.0f : _40583))));
                                _47758 = _40564;
                                _47759 = asuint(_40568);
                                _47760 = asuint(_40597);
                                _47761 = 0u;
                                _47762 = asuint(mad((_40111 == 0.0f) ? 0.0f : _40124, _40597, mad((_40114 == 0.0f) ? 0.0f : _40135, _40582, mad(_40133, _40578, ((_40120 == 0.0f) || _40585) ? 0.0f : _40588))));
                            }
                            else
                            {
                                _47757 = 1065353216u;
                                _47758 = _40564;
                                _47759 = asuint(_40565);
                                _47760 = _40134;
                                _47761 = 4294967295u;
                                _47762 = _37788;
                            }
                            _40605 = _47757;
                            _40606 = _47758;
                            _40607 = _47759;
                            _40608 = _47760;
                            _40609 = _47761;
                            _40610 = _47762;
                        }
                        bool _40611 = 4294967295u == _40609;
                        precise float _40614 = 1.0f / abs(_39860);
                        precise float _40617 = (-0.0f) - _23837;
                        _40631 = _40605;
                        _40632 = (0u != (_40611 ? ((_40611 && (abs(asfloat(_40611 ? asuint(mad(_40617, asfloat(_40611 ? asuint(_40614) : _40606), 1.0f)) : _40606)) >= asfloat(_38069))) ? uint(_40611) : 0u) : 0u)) ? 4294967295u : 0u;
                        _40633 = _40607;
                        _40634 = _40608;
                        _40635 = asuint(_40116);
                        _40636 = asuint(_40120);
                        _40637 = _40610;
                    }
                    uint _40728;
                    uint _40729;
                    uint _40730;
                    uint _40731;
                    if (4294967295u == _40632)
                    {
                        precise float _40641 = 1.0f / abs(asfloat(_38044));
                        float _40642 = asfloat(_38048);
                        precise float _40643 = 0.25f * _40642;
                        bool _40644 = _40642 == 0.0f;
                        precise float _40646 = 1.0f / _23837;
                        float _40647 = asfloat(_37788);
                        precise float _40651 = 1.0f / abs(asfloat(_38045));
                        precise float _40653 = (-0.0f) - abs(_39860);
                        float _40655 = asfloat(_38010);
                        precise float _40659 = 1.0f / abs(asfloat(_38023));
                        bool _40662 = 0.02500000037252902984619140625f > abs(mad(_40653, _40641, 1.0f));
                        float _40663 = asfloat(_38019);
                        bool _40668 = 0.02500000037252902984619140625f > abs(mad(_40653, _40646, 1.0f));
                        bool _40671 = 0.02500000037252902984619140625f > abs(mad(_40653, _40651, 1.0f));
                        bool _40675 = 0.02500000037252902984619140625f > abs(mad(_40653, _40659, 1.0f));
                        uint _40677 = _40675 ? 1065353216u : 0u;
                        uint _47753;
                        uint _47754;
                        uint _47755;
                        uint _47756;
                        if (_40662 ? false : (_40668 ? false : (_40671 ? false : (!_40675))))
                        {
                            _47753 = 0u;
                            _47754 = _40677;
                            _47755 = _40634;
                            _47756 = asuint(mad(0.25f, _40663, mad(0.25f, _40655, mad(0.25f, _40647, _40644 ? 0.0f : _40643))));
                        }
                        else
                        {
                            float _40682 = asfloat(_40668 ? 1065353216u : 0u);
                            float _40683 = asfloat(_40662 ? 1065353216u : 0u);
                            precise float _40684 = _40682 + _40683;
                            float _40685 = asfloat(_40677);
                            float _40686 = asfloat(_40671 ? 1065353216u : 0u);
                            precise float _40687 = _40685 + _40686;
                            precise float _40688 = _40684 + _40687;
                            precise float _40689 = 1.0f / _40688;
                            precise float _40690 = _40689 * _40683;
                            bool _40691 = _40689 == 0.0f;
                            float _40694 = (_40691 || (_40683 == 0.0f)) ? 0.0f : _40690;
                            precise float _40695 = _40689 * _40682;
                            float _40698 = (_40691 || (_40682 == 0.0f)) ? 0.0f : _40695;
                            precise float _40700 = _40689 * _40686;
                            float _40703 = (_40691 || (_40686 == 0.0f)) ? 0.0f : _40700;
                            precise float _40704 = _40642 * _40694;
                            bool _40705 = _40694 == 0.0f;
                            float _40708 = asfloat(_38059);
                            precise float _40709 = _40708 * _40694;
                            precise float _40713 = _40689 * _40685;
                            float _40716 = (_40691 || (_40685 == 0.0f)) ? 0.0f : _40713;
                            _47753 = asuint(mad(asfloat(_38054), _40716, mad(asfloat(_38055), _40703, mad(asfloat(_38050), _40698, ((_40708 == 0.0f) || _40705) ? 0.0f : _40709))));
                            _47754 = _40677;
                            _47755 = asuint(_40698);
                            _47756 = asuint(mad(_40663, _40716, mad(_40655, _40703, mad(_40647, _40698, (_40644 || _40705) ? 0.0f : _40704))));
                        }
                        _40728 = _47753;
                        _40729 = _47754;
                        _40730 = _47755;
                        _40731 = _47756;
                    }
                    else
                    {
                        _40728 = _40631;
                        _40729 = _40633;
                        _40730 = _40634;
                        _40731 = _40637;
                    }
                    uint _40734 = (0.000244140625f <= asfloat(_40731)) ? _40731 : 0u;
                    float _40740 = asfloat(_40734);
                    uint _40755;
                    uint _40756;
                    uint _40757;
                    if (countbits(WaveActiveBallot(!(asfloat(WaveReadLaneAt(_40734, firstbitlow(WaveActiveBallot(true).x))) == _40740)).x) != 0u)
                    {
                        _40755 = 0u;
                        _40756 = 0u;
                        _40757 = 0u;
                    }
                    else
                    {
                        _40755 = _39802;
                        _40756 = uint((0u != _39796) && (0.0f == _40740));
                        _40757 = uint((0u != _39797) && (1.0f == _40740));
                    }
                    precise float _40760 = 0.5f + asfloat(_40728);
                    uint _40761 = uint(_40760);
                    uint _40767 = (((15u < _40761) ? 15u : _40761) << 8u) | uint(mad(255.0f, sqrt(_40740), 0.5f));
                    heap_RWTexture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((_38758 >> 2u) * 4 + 0))), NULL_SLOT))[uint2(_23283, _23281)] = asfloat(_40767).xxxx;
                    uint _40801 = asuint(heap_Texture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((_293 >> 2u) * 4 + 0))), NULL_SLOT)).Load(int3(uint2(_23290, _23282), 0u)).y);
                    precise float _40802 = _38891 - heap_Texture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((_279 >> 2u) * 4 + 0))), NULL_SLOT)).Load(int3(uint2(_23290, _23282), 0u)).x;
                    uint _40805 = 7u & _40801;
                    precise float _40806 = 1.0f / _40802;
                    uint _40807 = 1u & (_40801 >> 6u);
                    precise float _40811 = _38875 * _40806;
                    float _40814 = (_38902 || (_40806 == 0.0f)) ? 0.0f : _40811;
                    precise float _40817 = (-0.0f) - _40814;
                    float _40818 = ((1u == (3u & _40801)) || ((2u == _40805) || (1u == _40807))) ? _40817 : _40814;
                    uint _40846;
                    uint _40847;
                    uint _40848;
                    if (_38002)
                    {
                        precise float _40820 = 1.0f / abs(_40818);
                        precise float _40821 = (-0.0f) - _23837;
                        float _40822 = mad(_40821, _40820, 1.0f);
                        uint _40823 = asuint(_40822);
                        bool _40825 = 0.0199999995529651641845703125f > abs(_40822);
                        _40846 = 0u;
                        _40847 = _40825 ? ((_40825 && ((_40825 ? ((_40825 ? ((_40825 && (0.0f > _40818)) ? 4294967295u : 0u) : _40823) + uint(_40825 && (0.0f < _40818))) : _40823) != (_40825 ? ((_40825 ? (_23272 ? 4294967295u : 0u) : 4294967295u) + uint(_40825 && (0.0f < _370))) : 4294967295u))) ? 4294967295u : 0u) : 4294967295u;
                        _40848 = _37788;
                    }
                    else
                    {
                        _40846 = _40805;
                        _40847 = _40807;
                        _40848 = _40636;
                    }
                    uint _41584;
                    uint _41585;
                    uint _41586;
                    uint _41587;
                    uint _41588;
                    uint _41589;
                    uint _41590;
                    if (_38002)
                    {
                        _41584 = _40846;
                        _41585 = _40847;
                        _41586 = _40767;
                        _41587 = _40729;
                        _41588 = _40730;
                        _41589 = _40635;
                        _41590 = _40848;
                    }
                    else
                    {
                        uint _40865 = asuint(asfloat(table_lists.Load<uint>((_139 >> 2u) * 4 + 0)));
                        uint _40866 = min(_40865, NULL_SLOT);
                        uint _40875 = asuint(asfloat(view_shifts.Load<uint>((min((min(_40865, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                        uint _40876 = 68u + _40875;
                        float _40883 = asfloat(heap_ByteAddressBuffer(_40866).Load<uint>((min(((_40876 < _40875) ? 68u : _40876), 2147483584u) >> 2u) * 4 + 0));
                        uint _40884 = 72u + _40875;
                        float _40891 = asfloat(heap_ByteAddressBuffer(_40866).Load<uint>((min(((_40884 < _40875) ? 72u : _40884), 2147483584u) >> 2u) * 4 + 0));
                        uint _40892 = 76u + _40875;
                        float _40899 = asfloat(heap_ByteAddressBuffer(_40866).Load<uint>((min(((_40892 < _40875) ? 76u : _40892), 2147483584u) >> 2u) * 4 + 0));
                        uint _40900 = 80u + _40875;
                        float _40907 = asfloat(heap_ByteAddressBuffer(_40866).Load<uint>((min(((_40900 < _40875) ? 80u : _40900), 2147483584u) >> 2u) * 4 + 0));
                        uint _40915 = asuint(asfloat(table_lists.Load<uint>((min(((_105 >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                        uint _40916 = min(_40915, NULL_SLOT);
                        uint _40925 = asuint(asfloat(view_shifts.Load<uint>((min((min(_40915, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                        precise float _40940 = 0.5f + float(_23290);
                        precise float _40941 = 0.5f + float(_23282);
                        float4 _40942 = heap_Texture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((min((((_105 + 256u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0))), NULL_SLOT)).Load(int3(uint2(_23290, _23282), 0u));
                        precise float _40946 = 1.0f / _40891;
                        uint _40947 = 272u + _40925;
                        uint _40955 = 276u + _40925;
                        uint _40963 = 280u + _40925;
                        precise float _40971 = _40942.x + _40940;
                        precise float _40972 = _40942.y + _40941;
                        precise float _40973 = _40899 * _40971;
                        bool _40974 = _40899 == 0.0f;
                        float _40977 = (_40974 || (_40971 == 0.0f)) ? 0.0f : _40973;
                        precise float _40978 = _40907 * _40972;
                        bool _40979 = _40907 == 0.0f;
                        float _40982 = (_40979 || (_40972 == 0.0f)) ? 0.0f : _40978;
                        precise float _40983 = 1.0f / _40883;
                        float _40984 = mad(_40883, _40977, -0.5f);
                        float _40985 = mad(_40891, _40982, -0.5f);
                        float _40986 = mad(_40977, 2.0f, -1.0f);
                        float _40991 = frac(_40985);
                        float _40993 = (_40991 >= 1.0f) ? 0.999999940395355224609375f : _40991;
                        float _40994 = frac(_40984);
                        float _40996 = (_40994 >= 1.0f) ? 0.999999940395355224609375f : _40994;
                        bool _40998 = abs(mad(_40982, 2.0f, -1.0f)) < 1.0f;
                        precise float _40999 = 1.0f + floor(_40984);
                        precise float _41000 = 1.0f + floor(_40985);
                        precise float _41001 = 1.0f - _40993;
                        bool _41003 = abs(_40986) < 1.0f;
                        precise float _41004 = _40999 * _40983;
                        bool _41005 = _40999 == 0.0f;
                        precise float _41009 = _41000 * _40946;
                        bool _41010 = _41000 == 0.0f;
                        bool _41011 = _40946 == 0.0f;
                        precise float _41014 = 1.0f - _40996;
                        float4 _41018 = heap_Texture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((min((((_105 + 160u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0))), NULL_SLOT)).GatherRed(_61, float2((_41005 || (_40983 == 0.0f)) ? 0.0f : _41004, (_41010 || _41011) ? 0.0f : _41009));
                        uint _41020 = asuint(_41018.x);
                        uint _41022 = asuint(_41018.y);
                        uint _41024 = asuint(_41018.z);
                        uint _41026 = asuint(_41018.w);
                        precise float _41027 = _41001 * _41014;
                        bool _41028 = _41001 == 0.0f;
                        bool _41029 = _41014 == 0.0f;
                        float _41031 = (_41028 || _41029) ? 0.0f : _41027;
                        precise float _41033 = _40993 * _40996;
                        bool _41034 = _40993 == 0.0f;
                        bool _41035 = _40996 == 0.0f;
                        float _41037 = (_41034 || _41035) ? 0.0f : _41033;
                        precise float _41038 = _41001 * _40996;
                        float _41040 = (_41028 || _41035) ? 0.0f : _41038;
                        precise float _41041 = _41014 * _40993;
                        float _41043 = (_41029 || _41034) ? 0.0f : _41041;
                        float _41045 = float(_41026 & 255u);
                        float _41047 = float(_41024 & 255u);
                        float _41049 = float(_41020 & 255u);
                        float _41051 = float(_41022 & 255u);
                        uint _41053 = (_41024 >> 8u) & 15u;
                        precise float _41054 = 0.0039215688593685626983642578125f * _41045;
                        float _41056 = (_41045 == 0.0f) ? 0.0f : _41054;
                        uint _41058 = (_41020 >> 8u) & 15u;
                        uint _41060 = (_41022 >> 8u) & 15u;
                        precise float _41061 = 0.0039215688593685626983642578125f * _41047;
                        float _41063 = (_41047 == 0.0f) ? 0.0f : _41061;
                        uint _41065 = (_41026 >> 8u) & 15u;
                        precise float _41066 = 0.0039215688593685626983642578125f * _41049;
                        float _41068 = (_41049 == 0.0f) ? 0.0f : _41066;
                        precise float _41069 = 0.0039215688593685626983642578125f * _41051;
                        float _41071 = (_41051 == 0.0f) ? 0.0f : _41069;
                        float _41073 = float(_41053 & 255u);
                        precise float _41075 = _41063 * _41063;
                        float _41077 = (_41063 == 0.0f) ? 0.0f : _41075;
                        precise float _41081 = _41068 * _41068;
                        float _41087 = float(_41060 & 255u);
                        precise float _41089 = _41056 * _41056;
                        float _41091 = (_41056 == 0.0f) ? 0.0f : _41089;
                        precise float _41093 = _41071 * _41071;
                        uint _41560;
                        uint _41561;
                        uint _41562;
                        uint _41563;
                        if (_40998 ? (!_41003) : true)
                        {
                            _41560 = 1065353216u;
                            _41561 = asuint(_41031);
                            _41562 = 4294967295u;
                            _41563 = _37788;
                        }
                        else
                        {
                            precise float _41110 = _40899 * _40999;
                            precise float _41113 = _40907 * _41000;
                            precise float _41116 = _38867 + _38867;
                            precise float _41118 = _40941 + _40941;
                            precise float _41119 = 1.0f - mad(_40907, _40972, _40982);
                            float _41120 = abs(_40818);
                            precise float _41121 = _41120 * _41116;
                            float _41125 = ((_41120 == 0.0f) || (_41116 == 0.0f)) ? 0.0f : _41121;
                            uint _41134 = asuint(asfloat(table_lists.Load<uint>((_169 >> 2u) * 4 + 0)));
                            bool _41136 = (_41134 >> 31u) != 0u;
                            uint _41139 = _41136 ? (_41134 << 4u) : 0u;
                            uint _41140 = min((_41136 ? HEAP_VIEW_SLOT : _41134), NULL_SLOT);
                            uint _41143 = min(_41139, 2147483584u) >> 2u;
                            float3 _41153 = asfloat(uint3(heap_ByteAddressBuffer(_41140).Load<uint>(_41143 * 4 + 0), heap_ByteAddressBuffer(_41140).Load<uint>((_41143 + 1u) * 4 + 0), heap_ByteAddressBuffer(_41140).Load<uint>((_41143 + 2u) * 4 + 0)));
                            uint _41159 = min((_41139 + 16u), 2147483584u) >> 2u;
                            float3 _41169 = asfloat(uint3(heap_ByteAddressBuffer(_41140).Load<uint>(_41159 * 4 + 0), heap_ByteAddressBuffer(_41140).Load<uint>((_41159 + 1u) * 4 + 0), heap_ByteAddressBuffer(_41140).Load<uint>((_41159 + 2u) * 4 + 0)));
                            uint _41175 = min((_41139 + 32u), 2147483584u) >> 2u;
                            float3 _41185 = asfloat(uint3(heap_ByteAddressBuffer(_41140).Load<uint>(_41175 * 4 + 0), heap_ByteAddressBuffer(_41140).Load<uint>((_41175 + 1u) * 4 + 0), heap_ByteAddressBuffer(_41140).Load<uint>((_41175 + 2u) * 4 + 0)));
                            uint _41191 = min((_41139 + 48u), 2147483584u) >> 2u;
                            float3 _41201 = asfloat(uint3(heap_ByteAddressBuffer(_41140).Load<uint>(_41191 * 4 + 0), heap_ByteAddressBuffer(_41140).Load<uint>((_41191 + 1u) * 4 + 0), heap_ByteAddressBuffer(_41140).Load<uint>((_41191 + 2u) * 4 + 0)));
                            float _41202 = _41201.x;
                            float _41203 = _41201.y;
                            float _41204 = _41201.z;
                            uint _41209 = asuint(asfloat(table_lists.Load<uint>((_139 >> 2u) * 4 + 0)));
                            uint _41210 = min(_41209, NULL_SLOT);
                            uint _41219 = asuint(asfloat(view_shifts.Load<uint>((min((min(_41209, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                            uint _41220 = 16u + _41219;
                            uint _41228 = 20u + _41219;
                            uint _41236 = 24u + _41219;
                            uint _41244 = 28u + _41219;
                            uint _41252 = 32u + _41219;
                            uint _41260 = 36u + _41219;
                            uint _41268 = 40u + _41219;
                            uint _41276 = 44u + _41219;
                            uint _41284 = 48u + _41219;
                            precise float _41292 = _40940 + _40940;
                            precise float _41293 = (-0.0f) - _41118;
                            float _41294 = mad(_41293, _40907, 1.0f);
                            float4 _41306 = heap_Texture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((min((((_105 + 224u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0))), NULL_SLOT)).GatherRed(_61, float2((_40974 || _41005) ? 0.0f : _41110, (_40979 || _41010) ? 0.0f : _41113));
                            float _41311 = mad(_41292, _40899, -1.0f);
                            precise float _41314 = _41125 * _40946;
                            float _41317 = ((_41125 == 0.0f) || _41011) ? 0.0f : _41314;
                            float _41323 = mad(_41169.x, _40986, mad(_41169.y, _41119, _41169.z));
                            float _41324 = mad(_41153.x, _40986, mad(_41153.y, _41119, _41153.z));
                            float _41326 = mad(_41185.x, _40986, mad(_41185.y, _41119, _41185.z));
                            precise float _41328 = ((((1065353216u | _38070) & 2147483647u) == 0u) ? asfloat(1065353216u & _38070) : max(1.0f, asfloat(_38070))) * asfloat((_40998 && (_41003 && (0.0f > _40818))) ? 1077936128u : 1099956224u);
                            float _41329 = mad(asfloat(heap_ByteAddressBuffer(_41210).Load<uint>((min(((_41244 < _41219) ? 28u : _41244), 2147483584u) >> 2u) * 4 + 0)), _41311, mad(_41294, asfloat(heap_ByteAddressBuffer(_41210).Load<uint>((min(((_41252 < _41219) ? 32u : _41252), 2147483584u) >> 2u) * 4 + 0)), asfloat(heap_ByteAddressBuffer(_41210).Load<uint>((min(((_41260 < _41219) ? 36u : _41260), 2147483584u) >> 2u) * 4 + 0))));
                            float _41330 = mad(asfloat(heap_ByteAddressBuffer(_41210).Load<uint>((min(((_41220 < _41219) ? 16u : _41220), 2147483584u) >> 2u) * 4 + 0)), _41311, mad(_41294, asfloat(heap_ByteAddressBuffer(_41210).Load<uint>((min(((_41228 < _41219) ? 20u : _41228), 2147483584u) >> 2u) * 4 + 0)), asfloat(heap_ByteAddressBuffer(_41210).Load<uint>((min(((_41236 < _41219) ? 24u : _41236), 2147483584u) >> 2u) * 4 + 0))));
                            float _41331 = mad(asfloat(heap_ByteAddressBuffer(_41210).Load<uint>((min(((_41268 < _41219) ? 40u : _41268), 2147483584u) >> 2u) * 4 + 0)), _41311, mad(_41294, asfloat(heap_ByteAddressBuffer(_41210).Load<uint>((min(((_41276 < _41219) ? 44u : _41276), 2147483584u) >> 2u) * 4 + 0)), asfloat(heap_ByteAddressBuffer(_41210).Load<uint>((min(((_41284 < _41219) ? 48u : _41284), 2147483584u) >> 2u) * 4 + 0))));
                            precise float _41332 = _41328 * _41317;
                            float _41336 = ((_41328 == 0.0f) || (_41317 == 0.0f)) ? 0.0f : _41332;
                            float _41337 = abs(_41306.z);
                            precise float _41338 = _41323 * _41337;
                            bool _41339 = _41323 == 0.0f;
                            bool _41340 = _41337 == 0.0f;
                            float _41343 = abs(_41306.y);
                            precise float _41344 = _41323 * _41343;
                            bool _41345 = _41343 == 0.0f;
                            float _41348 = abs(_41306.w);
                            precise float _41349 = _41323 * _41348;
                            bool _41350 = _41348 == 0.0f;
                            precise float _41353 = _41324 * _41337;
                            bool _41354 = _41324 == 0.0f;
                            float _41357 = abs(_41306.x);
                            precise float _41358 = _41323 * _41357;
                            bool _41359 = _41357 == 0.0f;
                            precise float _41362 = (-0.0f) - ((_41339 || _41340) ? 0.0f : _41338);
                            precise float _41364 = (-0.0f) - ((_41339 || _41345) ? 0.0f : _41344);
                            precise float _41366 = _41324 * _41343;
                            precise float _41369 = _41324 * _41348;
                            precise float _41372 = (-0.0f) - ((_41339 || _41350) ? 0.0f : _41349);
                            precise float _41374 = (-0.0f) - ((_41339 || _41359) ? 0.0f : _41358);
                            precise float _41376 = _41326 * _41337;
                            bool _41377 = _41326 == 0.0f;
                            precise float _41380 = (-0.0f) - ((_41354 || _41340) ? 0.0f : _41353);
                            precise float _41382 = _41326 * _41343;
                            precise float _41385 = _41203 + mad(_41329, _41120, _41362);
                            precise float _41386 = (-0.0f) - ((_41354 || _41345) ? 0.0f : _41366);
                            precise float _41388 = _41324 * _41357;
                            precise float _41391 = _41203 + mad(_41329, _41120, _41364);
                            precise float _41392 = _41326 * _41348;
                            precise float _41395 = (-0.0f) - ((_41354 || _41350) ? 0.0f : _41369);
                            precise float _41397 = _41203 + mad(_41329, _41120, _41372);
                            precise float _41398 = (-0.0f) - ((_41377 || _41340) ? 0.0f : _41376);
                            precise float _41400 = (-0.0f) - ((_41377 || _41345) ? 0.0f : _41382);
                            precise float _41402 = (-0.0f) - asfloat(heap_ByteAddressBuffer(_40916).Load<uint>((min(((_40955 < _40925) ? 276u : _40955), 2147483584u) >> 2u) * 4 + 0));
                            precise float _41403 = _41402 * _41385;
                            bool _41404 = _41402 == 0.0f;
                            bool _41405 = _41385 == 0.0f;
                            precise float _41408 = _41202 + mad(_41330, _41120, _41380);
                            precise float _41409 = _41385 * _41385;
                            precise float _41411 = _41326 * _41357;
                            precise float _41414 = (-0.0f) - ((_41354 || _41359) ? 0.0f : _41388);
                            precise float _41416 = _41202 + mad(_41330, _41120, _41386);
                            precise float _41417 = _41402 * _41391;
                            bool _41418 = _41391 == 0.0f;
                            precise float _41421 = _41391 * _41391;
                            precise float _41423 = _41203 + mad(_41329, _41120, _41374);
                            precise float _41424 = (-0.0f) - ((_41377 || _41350) ? 0.0f : _41392);
                            precise float _41426 = _41402 * _41397;
                            bool _41427 = _41397 == 0.0f;
                            precise float _41430 = _41202 + mad(_41330, _41120, _41395);
                            precise float _41431 = _41397 * _41397;
                            precise float _41433 = (-0.0f) - ((_41377 || _41359) ? 0.0f : _41411);
                            precise float _41435 = _41202 + mad(_41330, _41120, _41414);
                            precise float _41436 = _41402 * _41423;
                            bool _41437 = _41423 == 0.0f;
                            precise float _41440 = _41423 * _41423;
                            precise float _41442 = _41204 + mad(_41331, _41120, _41398);
                            precise float _41443 = (-0.0f) - asfloat(heap_ByteAddressBuffer(_40916).Load<uint>((min(((_40947 < _40925) ? 272u : _40947), 2147483584u) >> 2u) * 4 + 0));
                            precise float _41446 = _41204 + mad(_41331, _41120, _41400);
                            precise float _41449 = _41204 + mad(_41331, _41120, _41424);
                            precise float _41452 = (-0.0f) - asfloat(heap_ByteAddressBuffer(_40916).Load<uint>((min(((_40963 < _40925) ? 280u : _40963), 2147483584u) >> 2u) * 4 + 0));
                            float _41453 = mad(_41452, _41442, mad(_41443, _41408, (_41404 || _41405) ? 0.0f : _41403));
                            precise float _41455 = _41204 + mad(_41331, _41120, _41433);
                            float _41458 = mad(_41452, _41446, mad(_41443, _41416, (_41404 || _41418) ? 0.0f : _41417));
                            float _41460 = mad(_41452, _41449, mad(_41443, _41430, (_41404 || _41427) ? 0.0f : _41426));
                            float _41462 = mad(_41452, _41455, mad(_41443, _41435, (_41404 || _41437) ? 0.0f : _41436));
                            precise float _41464 = (-0.0f) - _41453;
                            precise float _41466 = (-0.0f) - _41458;
                            precise float _41468 = (-0.0f) - _41460;
                            precise float _41470 = (-0.0f) - _41462;
                            float _41483 = asfloat((_40998 && (_41003 && ((0u != _41053) && (sqrt(mad(_41464, _41453, mad(_41442, _41442, mad(_41408, _41408, _41405 ? 0.0f : _41409)))) < _41336)))) ? 1065353216u : 0u);
                            precise float _41484 = _41040 * _41483;
                            float _41488 = ((_41040 == 0.0f) || (_41483 == 0.0f)) ? 0.0f : _41484;
                            float _41498 = asfloat((_40998 && (_41003 && ((0u != _41060) && (sqrt(mad(_41466, _41458, mad(_41446, _41446, mad(_41416, _41416, _41418 ? 0.0f : _41421)))) < _41336)))) ? 1065353216u : 0u);
                            precise float _41499 = _41037 * _41498;
                            float _41503 = ((_41037 == 0.0f) || (_41498 == 0.0f)) ? 0.0f : _41499;
                            float _41508 = asfloat((_40998 && (_41003 && ((0u != _41065) && (sqrt(mad(_41468, _41460, mad(_41449, _41449, mad(_41430, _41430, _41427 ? 0.0f : _41431)))) < _41336)))) ? 1065353216u : 0u);
                            precise float _41510 = _41031 * _41508;
                            float _41514 = ((_41031 == 0.0f) || (_41508 == 0.0f)) ? 0.0f : _41510;
                            float _41515 = asfloat((_40998 && (_41003 && ((0u != _41058) && (sqrt(mad(_41470, _41462, mad(_41455, _41455, mad(_41435, _41435, _41437 ? 0.0f : _41440)))) < _41336)))) ? 1065353216u : 0u);
                            precise float _41517 = _41043 * _41515;
                            float _41521 = ((_41043 == 0.0f) || (_41515 == 0.0f)) ? 0.0f : _41517;
                            uint _41522 = asuint(_41521);
                            precise float _41523 = mad(_41031, _41508, _41488) + mad(_41043, _41515, _41503);
                            uint _47749;
                            uint _47750;
                            uint _47751;
                            uint _47752;
                            if (9.9999997473787516355514526367188e-05f < _41523)
                            {
                                precise float _41525 = 1.0f / _41523;
                                precise float _41526 = _41525 * _41488;
                                bool _41527 = _41525 == 0.0f;
                                float _41530 = (_41527 || (_41488 == 0.0f)) ? 0.0f : _41526;
                                precise float _41531 = _41525 * _41514;
                                float _41534 = (_41527 || (_41514 == 0.0f)) ? 0.0f : _41531;
                                precise float _41535 = _41525 * _41503;
                                float _41538 = (_41527 || (_41503 == 0.0f)) ? 0.0f : _41535;
                                precise float _41539 = _41073 * _41530;
                                bool _41541 = _41530 == 0.0f;
                                precise float _41544 = _41077 * _41530;
                                precise float _41550 = _41525 * _41521;
                                float _41553 = (_41527 || (_41521 == 0.0f)) ? 0.0f : _41550;
                                _47749 = asuint(mad(float(_41058 & 255u), _41553, mad(_41087, _41538, mad(float(_41065 & 255u), _41534, ((_41073 == 0.0f) || _41541) ? 0.0f : _41539))));
                                _47750 = _41522;
                                _47751 = 0u;
                                _47752 = asuint(mad((_41068 == 0.0f) ? 0.0f : _41081, _41553, mad((_41071 == 0.0f) ? 0.0f : _41093, _41538, mad(_41091, _41534, ((_41077 == 0.0f) || _41541) ? 0.0f : _41544))));
                            }
                            else
                            {
                                _47749 = 1065353216u;
                                _47750 = _41522;
                                _47751 = 4294967295u;
                                _47752 = _37788;
                            }
                            _41560 = _47749;
                            _41561 = _47750;
                            _41562 = _47751;
                            _41563 = _47752;
                        }
                        bool _41564 = 4294967295u == _41562;
                        precise float _41567 = 1.0f / abs(_40818);
                        precise float _41570 = (-0.0f) - _23837;
                        uint _41574 = _41564 ? asuint(mad(_41570, asfloat(_41564 ? asuint(_41567) : _41561), 1.0f)) : asuint(_41087);
                        _41584 = _41560;
                        _41585 = (0u != (_41564 ? ((_41564 && (abs(asfloat(_41574)) >= asfloat(_38069))) ? uint(_41564) : 0u) : 0u)) ? 4294967295u : 0u;
                        _41586 = _41574;
                        _41587 = asuint(_41091);
                        _41588 = asuint(_41073);
                        _41589 = asuint(_41077);
                        _41590 = _41563;
                    }
                    uint _41681;
                    uint _41682;
                    uint _41683;
                    if (4294967295u == _41585)
                    {
                        precise float _41592 = 1.0f / _23837;
                        float _41593 = asfloat(_38048);
                        precise float _41594 = 0.25f * _41593;
                        bool _41595 = _41593 == 0.0f;
                        precise float _41599 = 1.0f / abs(asfloat(_38044));
                        float _41600 = asfloat(_37788);
                        precise float _41604 = 1.0f / abs(asfloat(_38045));
                        precise float _41606 = (-0.0f) - abs(_40818);
                        float _41608 = asfloat(_38010);
                        precise float _41612 = 1.0f / abs(asfloat(_38023));
                        bool _41615 = 0.02500000037252902984619140625f > abs(mad(_41606, _41592, 1.0f));
                        float _41616 = asfloat(_38019);
                        bool _41621 = 0.02500000037252902984619140625f > abs(mad(_41606, _41599, 1.0f));
                        bool _41624 = 0.02500000037252902984619140625f > abs(mad(_41606, _41604, 1.0f));
                        bool _41628 = 0.02500000037252902984619140625f > abs(mad(_41606, _41612, 1.0f));
                        uint _47746;
                        uint _47747;
                        uint _47748;
                        if (_41615 ? false : (_41621 ? false : (_41624 ? false : (!_41628))))
                        {
                            _47746 = 0u;
                            _47747 = _41586;
                            _47748 = asuint(mad(0.25f, _41616, mad(0.25f, _41608, mad(0.25f, _41600, _41595 ? 0.0f : _41594))));
                        }
                        else
                        {
                            float _41635 = asfloat(_41615 ? 1065353216u : 0u);
                            float _41636 = asfloat(_41621 ? 1065353216u : 0u);
                            precise float _41637 = _41635 + _41636;
                            float _41638 = asfloat(_41628 ? 1065353216u : 0u);
                            float _41639 = asfloat(_41624 ? 1065353216u : 0u);
                            precise float _41640 = _41638 + _41639;
                            precise float _41641 = _41637 + _41640;
                            precise float _41642 = 1.0f / _41641;
                            precise float _41644 = _41642 * _41636;
                            bool _41645 = _41642 == 0.0f;
                            float _41648 = (_41645 || (_41636 == 0.0f)) ? 0.0f : _41644;
                            precise float _41649 = _41642 * _41635;
                            float _41652 = (_41645 || (_41635 == 0.0f)) ? 0.0f : _41649;
                            precise float _41653 = _41642 * _41639;
                            float _41656 = (_41645 || (_41639 == 0.0f)) ? 0.0f : _41653;
                            precise float _41657 = _41593 * _41648;
                            bool _41658 = _41648 == 0.0f;
                            float _41661 = asfloat(_38059);
                            precise float _41662 = _41661 * _41648;
                            precise float _41666 = _41642 * _41638;
                            float _41669 = (_41645 || (_41638 == 0.0f)) ? 0.0f : _41666;
                            _47746 = asuint(mad(asfloat(_38054), _41669, mad(asfloat(_38055), _41656, mad(asfloat(_38050), _41652, ((_41661 == 0.0f) || _41658) ? 0.0f : _41662))));
                            _47747 = asuint(_41642);
                            _47748 = asuint(mad(_41616, _41669, mad(_41608, _41656, mad(_41600, _41652, (_41595 || _41658) ? 0.0f : _41657))));
                        }
                        _41681 = _47746;
                        _41682 = _47747;
                        _41683 = _47748;
                    }
                    else
                    {
                        _41681 = _41584;
                        _41682 = _41586;
                        _41683 = _41590;
                    }
                    uint _41686 = (0.000244140625f <= asfloat(_41683)) ? _41683 : 0u;
                    float _41692 = asfloat(_41686);
                    uint _41707;
                    uint _41708;
                    uint _41709;
                    if (countbits(WaveActiveBallot(!(asfloat(WaveReadLaneAt(_41686, firstbitlow(WaveActiveBallot(true).x))) == _41692)).x) != 0u)
                    {
                        _41707 = 0u;
                        _41708 = 0u;
                        _41709 = 0u;
                    }
                    else
                    {
                        _41707 = _40755;
                        _41708 = uint((0u != _40756) && (0.0f == _41692));
                        _41709 = uint((0u != _40757) && (1.0f == _41692));
                    }
                    precise float _41712 = 0.5f + asfloat(_41681);
                    uint _41713 = uint(_41712);
                    heap_RWTexture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((_38758 >> 2u) * 4 + 0))), NULL_SLOT))[uint2(_23290, _23282)] = asfloat((((15u < _41713) ? 15u : _41713) << 8u) | uint(mad(255.0f, sqrt(_41692), 0.5f))).xxxx;
                    uint _41753 = asuint(heap_Texture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((_293 >> 2u) * 4 + 0))), NULL_SLOT)).Load(int3(uint2(_23284, _23292), 0u)).y);
                    precise float _41754 = _38891 - heap_Texture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((_279 >> 2u) * 4 + 0))), NULL_SLOT)).Load(int3(uint2(_23284, _23292), 0u)).x;
                    uint _41757 = 7u & _41753;
                    precise float _41758 = 1.0f / _41754;
                    uint _41759 = 1u & (_41753 >> 6u);
                    precise float _41763 = _38875 * _41758;
                    float _41766 = (_38902 || (_41758 == 0.0f)) ? 0.0f : _41763;
                    precise float _41769 = (-0.0f) - _41766;
                    float _41770 = ((1u == (3u & _41753)) || ((2u == _41757) || (1u == _41759))) ? _41769 : _41766;
                    uint _41798;
                    uint _41799;
                    uint _41800;
                    if (_38002)
                    {
                        precise float _41772 = 1.0f / abs(_41770);
                        precise float _41773 = (-0.0f) - _23837;
                        float _41774 = mad(_41773, _41772, 1.0f);
                        uint _41775 = asuint(_41774);
                        bool _41777 = 0.0199999995529651641845703125f > abs(_41774);
                        _41798 = 0u;
                        _41799 = _41777 ? ((_41777 && ((_41777 ? ((_41777 ? ((_41777 && (0.0f > _41770)) ? 4294967295u : 0u) : _41775) + uint(_41777 && (0.0f < _41770))) : _41775) != (_41777 ? ((_41777 ? (_23272 ? 4294967295u : 0u) : 4294967295u) + uint(_41777 && (0.0f < _370))) : 4294967295u))) ? 4294967295u : 0u) : 4294967295u;
                        _41800 = _37788;
                    }
                    else
                    {
                        _41798 = _41757;
                        _41799 = _41759;
                        _41800 = _41589;
                    }
                    uint _42538;
                    uint _42539;
                    uint _42540;
                    uint _42541;
                    uint _42542;
                    uint _42543;
                    if (_38002)
                    {
                        _42538 = _41798;
                        _42539 = _41799;
                        _42540 = _41682;
                        _42541 = _41587;
                        _42542 = _41588;
                        _42543 = _41800;
                    }
                    else
                    {
                        uint _41818 = asuint(asfloat(table_lists.Load<uint>((_139 >> 2u) * 4 + 0)));
                        uint _41819 = min(_41818, NULL_SLOT);
                        uint _41828 = asuint(asfloat(view_shifts.Load<uint>((min((min(_41818, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                        uint _41829 = 68u + _41828;
                        float _41836 = asfloat(heap_ByteAddressBuffer(_41819).Load<uint>((min(((_41829 < _41828) ? 68u : _41829), 2147483584u) >> 2u) * 4 + 0));
                        uint _41837 = 72u + _41828;
                        float _41844 = asfloat(heap_ByteAddressBuffer(_41819).Load<uint>((min(((_41837 < _41828) ? 72u : _41837), 2147483584u) >> 2u) * 4 + 0));
                        uint _41845 = 76u + _41828;
                        float _41852 = asfloat(heap_ByteAddressBuffer(_41819).Load<uint>((min(((_41845 < _41828) ? 76u : _41845), 2147483584u) >> 2u) * 4 + 0));
                        uint _41853 = 80u + _41828;
                        float _41860 = asfloat(heap_ByteAddressBuffer(_41819).Load<uint>((min(((_41853 < _41828) ? 80u : _41853), 2147483584u) >> 2u) * 4 + 0));
                        uint _41868 = asuint(asfloat(table_lists.Load<uint>((min(((_105 >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                        uint _41869 = min(_41868, NULL_SLOT);
                        uint _41878 = asuint(asfloat(view_shifts.Load<uint>((min((min(_41868, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                        precise float _41892 = 0.5f + float(_23292);
                        precise float _41893 = 0.5f + float(_23284);
                        float4 _41894 = heap_Texture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((min((((_105 + 256u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0))), NULL_SLOT)).Load(int3(uint2(_23284, _23292), 0u));
                        precise float _41898 = 1.0f / _41844;
                        uint _41899 = 272u + _41878;
                        uint _41907 = 276u + _41878;
                        uint _41915 = 280u + _41878;
                        precise float _41923 = _41894.x + _41893;
                        precise float _41924 = _41894.y + _41892;
                        precise float _41925 = _41852 * _41923;
                        bool _41926 = _41852 == 0.0f;
                        float _41929 = (_41926 || (_41923 == 0.0f)) ? 0.0f : _41925;
                        precise float _41930 = _41860 * _41924;
                        bool _41931 = _41860 == 0.0f;
                        float _41934 = (_41931 || (_41924 == 0.0f)) ? 0.0f : _41930;
                        precise float _41935 = 1.0f / _41836;
                        float _41936 = mad(_41836, _41929, -0.5f);
                        float _41937 = mad(_41844, _41934, -0.5f);
                        float _41938 = mad(_41929, 2.0f, -1.0f);
                        float _41943 = frac(_41937);
                        float _41945 = (_41943 >= 1.0f) ? 0.999999940395355224609375f : _41943;
                        float _41946 = frac(_41936);
                        float _41948 = (_41946 >= 1.0f) ? 0.999999940395355224609375f : _41946;
                        bool _41950 = abs(mad(_41934, 2.0f, -1.0f)) < 1.0f;
                        precise float _41951 = 1.0f + floor(_41936);
                        precise float _41952 = 1.0f + floor(_41937);
                        precise float _41953 = 1.0f - _41945;
                        bool _41955 = abs(_41938) < 1.0f;
                        precise float _41956 = _41951 * _41935;
                        bool _41957 = _41951 == 0.0f;
                        precise float _41961 = _41952 * _41898;
                        bool _41962 = _41952 == 0.0f;
                        bool _41963 = _41898 == 0.0f;
                        precise float _41966 = 1.0f - _41948;
                        precise float _41967 = _41953 * _41948;
                        bool _41968 = _41953 == 0.0f;
                        bool _41969 = _41948 == 0.0f;
                        float _41971 = (_41968 || _41969) ? 0.0f : _41967;
                        float4 _41975 = heap_Texture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((min((((_105 + 160u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0))), NULL_SLOT)).GatherRed(_61, float2((_41957 || (_41935 == 0.0f)) ? 0.0f : _41956, (_41962 || _41963) ? 0.0f : _41961));
                        uint _41977 = asuint(_41975.x);
                        uint _41979 = asuint(_41975.y);
                        uint _41981 = asuint(_41975.z);
                        uint _41983 = asuint(_41975.w);
                        precise float _41984 = _41945 * _41948;
                        bool _41985 = _41945 == 0.0f;
                        float _41987 = (_41985 || _41969) ? 0.0f : _41984;
                        precise float _41988 = _41953 * _41966;
                        bool _41989 = _41966 == 0.0f;
                        float _41991 = (_41968 || _41989) ? 0.0f : _41988;
                        precise float _41993 = _41966 * _41945;
                        float _41995 = (_41989 || _41985) ? 0.0f : _41993;
                        float _41998 = float(_41983 & 255u);
                        float _42000 = float(_41981 & 255u);
                        float _42002 = float(_41977 & 255u);
                        float _42004 = float(_41979 & 255u);
                        uint _42006 = (_41981 >> 8u) & 15u;
                        precise float _42007 = 0.0039215688593685626983642578125f * _41998;
                        float _42009 = (_41998 == 0.0f) ? 0.0f : _42007;
                        uint _42011 = (_41977 >> 8u) & 15u;
                        uint _42013 = (_41979 >> 8u) & 15u;
                        precise float _42014 = 0.0039215688593685626983642578125f * _42000;
                        float _42016 = (_42000 == 0.0f) ? 0.0f : _42014;
                        uint _42018 = (_41983 >> 8u) & 15u;
                        precise float _42019 = 0.0039215688593685626983642578125f * _42002;
                        float _42021 = (_42002 == 0.0f) ? 0.0f : _42019;
                        precise float _42022 = 0.0039215688593685626983642578125f * _42004;
                        float _42024 = (_42004 == 0.0f) ? 0.0f : _42022;
                        float _42026 = float(_42006 & 255u);
                        precise float _42028 = _42016 * _42016;
                        float _42030 = (_42016 == 0.0f) ? 0.0f : _42028;
                        precise float _42034 = _42021 * _42021;
                        precise float _42041 = _42009 * _42009;
                        precise float _42044 = _42024 * _42024;
                        uint _42513;
                        uint _42514;
                        uint _42515;
                        uint _42516;
                        uint _42517;
                        if (_41950 ? (!_41955) : true)
                        {
                            _42513 = 1065353216u;
                            _42514 = asuint(_41991);
                            _42515 = asuint(_41995);
                            _42516 = 4294967295u;
                            _42517 = _37788;
                        }
                        else
                        {
                            precise float _42061 = _41852 * _41951;
                            precise float _42064 = _41860 * _41952;
                            precise float _42067 = _38867 + _38867;
                            precise float _42069 = _41892 + _41892;
                            precise float _42070 = 1.0f - mad(_41860, _41924, _41934);
                            float _42071 = abs(_41770);
                            precise float _42072 = _42071 * _42067;
                            float _42076 = ((_42071 == 0.0f) || (_42067 == 0.0f)) ? 0.0f : _42072;
                            uint _42085 = asuint(asfloat(table_lists.Load<uint>((_169 >> 2u) * 4 + 0)));
                            bool _42087 = (_42085 >> 31u) != 0u;
                            uint _42090 = _42087 ? (_42085 << 4u) : 0u;
                            uint _42091 = min((_42087 ? HEAP_VIEW_SLOT : _42085), NULL_SLOT);
                            uint _42094 = min(_42090, 2147483584u) >> 2u;
                            float3 _42104 = asfloat(uint3(heap_ByteAddressBuffer(_42091).Load<uint>(_42094 * 4 + 0), heap_ByteAddressBuffer(_42091).Load<uint>((_42094 + 1u) * 4 + 0), heap_ByteAddressBuffer(_42091).Load<uint>((_42094 + 2u) * 4 + 0)));
                            uint _42110 = min((_42090 + 16u), 2147483584u) >> 2u;
                            float3 _42120 = asfloat(uint3(heap_ByteAddressBuffer(_42091).Load<uint>(_42110 * 4 + 0), heap_ByteAddressBuffer(_42091).Load<uint>((_42110 + 1u) * 4 + 0), heap_ByteAddressBuffer(_42091).Load<uint>((_42110 + 2u) * 4 + 0)));
                            uint _42126 = min((_42090 + 32u), 2147483584u) >> 2u;
                            float3 _42136 = asfloat(uint3(heap_ByteAddressBuffer(_42091).Load<uint>(_42126 * 4 + 0), heap_ByteAddressBuffer(_42091).Load<uint>((_42126 + 1u) * 4 + 0), heap_ByteAddressBuffer(_42091).Load<uint>((_42126 + 2u) * 4 + 0)));
                            uint _42142 = min((_42090 + 48u), 2147483584u) >> 2u;
                            float3 _42152 = asfloat(uint3(heap_ByteAddressBuffer(_42091).Load<uint>(_42142 * 4 + 0), heap_ByteAddressBuffer(_42091).Load<uint>((_42142 + 1u) * 4 + 0), heap_ByteAddressBuffer(_42091).Load<uint>((_42142 + 2u) * 4 + 0)));
                            float _42153 = _42152.x;
                            float _42154 = _42152.y;
                            float _42155 = _42152.z;
                            uint _42160 = asuint(asfloat(table_lists.Load<uint>((_139 >> 2u) * 4 + 0)));
                            uint _42161 = min(_42160, NULL_SLOT);
                            uint _42170 = asuint(asfloat(view_shifts.Load<uint>((min((min(_42160, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                            uint _42171 = 16u + _42170;
                            uint _42179 = 20u + _42170;
                            uint _42187 = 24u + _42170;
                            uint _42195 = 28u + _42170;
                            uint _42203 = 32u + _42170;
                            uint _42211 = 36u + _42170;
                            uint _42219 = 40u + _42170;
                            uint _42227 = 44u + _42170;
                            uint _42235 = 48u + _42170;
                            precise float _42243 = _41893 + _41893;
                            precise float _42244 = (-0.0f) - _42069;
                            float _42245 = mad(_42244, _41860, 1.0f);
                            float4 _42257 = heap_Texture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((min((((_105 + 224u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0))), NULL_SLOT)).GatherRed(_61, float2((_41926 || _41957) ? 0.0f : _42061, (_41931 || _41962) ? 0.0f : _42064));
                            float _42262 = mad(_42243, _41852, -1.0f);
                            precise float _42265 = _42076 * _41898;
                            float _42268 = ((_42076 == 0.0f) || _41963) ? 0.0f : _42265;
                            float _42274 = mad(_42120.x, _41938, mad(_42120.y, _42070, _42120.z));
                            float _42275 = mad(_42104.x, _41938, mad(_42104.y, _42070, _42104.z));
                            float _42277 = mad(_42136.x, _41938, mad(_42136.y, _42070, _42136.z));
                            precise float _42279 = ((((1065353216u | _38070) & 2147483647u) == 0u) ? asfloat(1065353216u & _38070) : max(1.0f, asfloat(_38070))) * asfloat((_41950 && (_41955 && (0.0f > _41770))) ? 1077936128u : 1099956224u);
                            float _42280 = mad(asfloat(heap_ByteAddressBuffer(_42161).Load<uint>((min(((_42195 < _42170) ? 28u : _42195), 2147483584u) >> 2u) * 4 + 0)), _42262, mad(_42245, asfloat(heap_ByteAddressBuffer(_42161).Load<uint>((min(((_42203 < _42170) ? 32u : _42203), 2147483584u) >> 2u) * 4 + 0)), asfloat(heap_ByteAddressBuffer(_42161).Load<uint>((min(((_42211 < _42170) ? 36u : _42211), 2147483584u) >> 2u) * 4 + 0))));
                            float _42281 = mad(asfloat(heap_ByteAddressBuffer(_42161).Load<uint>((min(((_42171 < _42170) ? 16u : _42171), 2147483584u) >> 2u) * 4 + 0)), _42262, mad(_42245, asfloat(heap_ByteAddressBuffer(_42161).Load<uint>((min(((_42179 < _42170) ? 20u : _42179), 2147483584u) >> 2u) * 4 + 0)), asfloat(heap_ByteAddressBuffer(_42161).Load<uint>((min(((_42187 < _42170) ? 24u : _42187), 2147483584u) >> 2u) * 4 + 0))));
                            float _42282 = mad(asfloat(heap_ByteAddressBuffer(_42161).Load<uint>((min(((_42219 < _42170) ? 40u : _42219), 2147483584u) >> 2u) * 4 + 0)), _42262, mad(_42245, asfloat(heap_ByteAddressBuffer(_42161).Load<uint>((min(((_42227 < _42170) ? 44u : _42227), 2147483584u) >> 2u) * 4 + 0)), asfloat(heap_ByteAddressBuffer(_42161).Load<uint>((min(((_42235 < _42170) ? 48u : _42235), 2147483584u) >> 2u) * 4 + 0))));
                            precise float _42283 = _42279 * _42268;
                            float _42287 = ((_42279 == 0.0f) || (_42268 == 0.0f)) ? 0.0f : _42283;
                            float _42288 = abs(_42257.z);
                            precise float _42289 = _42274 * _42288;
                            bool _42290 = _42274 == 0.0f;
                            bool _42291 = _42288 == 0.0f;
                            float _42294 = abs(_42257.y);
                            precise float _42295 = _42274 * _42294;
                            bool _42296 = _42294 == 0.0f;
                            float _42299 = abs(_42257.w);
                            precise float _42300 = _42274 * _42299;
                            bool _42301 = _42299 == 0.0f;
                            precise float _42304 = _42275 * _42288;
                            bool _42305 = _42275 == 0.0f;
                            float _42308 = abs(_42257.x);
                            precise float _42309 = _42274 * _42308;
                            bool _42310 = _42308 == 0.0f;
                            precise float _42313 = (-0.0f) - ((_42290 || _42291) ? 0.0f : _42289);
                            precise float _42315 = (-0.0f) - ((_42290 || _42296) ? 0.0f : _42295);
                            precise float _42317 = _42275 * _42294;
                            precise float _42320 = _42275 * _42299;
                            precise float _42323 = (-0.0f) - ((_42290 || _42301) ? 0.0f : _42300);
                            precise float _42325 = (-0.0f) - ((_42290 || _42310) ? 0.0f : _42309);
                            precise float _42327 = _42277 * _42288;
                            bool _42328 = _42277 == 0.0f;
                            precise float _42331 = (-0.0f) - ((_42305 || _42291) ? 0.0f : _42304);
                            precise float _42333 = _42277 * _42294;
                            precise float _42336 = _42154 + mad(_42280, _42071, _42313);
                            precise float _42337 = (-0.0f) - ((_42305 || _42296) ? 0.0f : _42317);
                            precise float _42339 = _42275 * _42308;
                            precise float _42342 = _42154 + mad(_42280, _42071, _42315);
                            precise float _42343 = _42277 * _42299;
                            precise float _42346 = (-0.0f) - ((_42305 || _42301) ? 0.0f : _42320);
                            precise float _42348 = _42154 + mad(_42280, _42071, _42323);
                            precise float _42349 = (-0.0f) - ((_42328 || _42291) ? 0.0f : _42327);
                            precise float _42351 = (-0.0f) - ((_42328 || _42296) ? 0.0f : _42333);
                            precise float _42353 = (-0.0f) - asfloat(heap_ByteAddressBuffer(_41869).Load<uint>((min(((_41907 < _41878) ? 276u : _41907), 2147483584u) >> 2u) * 4 + 0));
                            precise float _42354 = _42353 * _42336;
                            bool _42355 = _42353 == 0.0f;
                            bool _42356 = _42336 == 0.0f;
                            precise float _42359 = _42153 + mad(_42281, _42071, _42331);
                            precise float _42360 = _42336 * _42336;
                            precise float _42362 = _42277 * _42308;
                            precise float _42365 = (-0.0f) - ((_42305 || _42310) ? 0.0f : _42339);
                            precise float _42367 = _42153 + mad(_42281, _42071, _42337);
                            precise float _42368 = _42353 * _42342;
                            bool _42369 = _42342 == 0.0f;
                            precise float _42372 = _42342 * _42342;
                            precise float _42374 = _42154 + mad(_42280, _42071, _42325);
                            precise float _42375 = (-0.0f) - ((_42328 || _42301) ? 0.0f : _42343);
                            precise float _42377 = _42353 * _42348;
                            bool _42378 = _42348 == 0.0f;
                            precise float _42381 = _42153 + mad(_42281, _42071, _42346);
                            precise float _42382 = _42348 * _42348;
                            precise float _42384 = (-0.0f) - ((_42328 || _42310) ? 0.0f : _42362);
                            precise float _42386 = _42153 + mad(_42281, _42071, _42365);
                            precise float _42387 = _42353 * _42374;
                            bool _42388 = _42374 == 0.0f;
                            precise float _42391 = _42374 * _42374;
                            precise float _42393 = _42155 + mad(_42282, _42071, _42349);
                            precise float _42394 = (-0.0f) - asfloat(heap_ByteAddressBuffer(_41869).Load<uint>((min(((_41899 < _41878) ? 272u : _41899), 2147483584u) >> 2u) * 4 + 0));
                            precise float _42397 = _42155 + mad(_42282, _42071, _42351);
                            precise float _42400 = _42155 + mad(_42282, _42071, _42375);
                            precise float _42403 = (-0.0f) - asfloat(heap_ByteAddressBuffer(_41869).Load<uint>((min(((_41915 < _41878) ? 280u : _41915), 2147483584u) >> 2u) * 4 + 0));
                            float _42404 = mad(_42403, _42393, mad(_42394, _42359, (_42355 || _42356) ? 0.0f : _42354));
                            precise float _42406 = _42155 + mad(_42282, _42071, _42384);
                            float _42409 = mad(_42403, _42397, mad(_42394, _42367, (_42355 || _42369) ? 0.0f : _42368));
                            float _42411 = mad(_42403, _42400, mad(_42394, _42381, (_42355 || _42378) ? 0.0f : _42377));
                            float _42413 = mad(_42403, _42406, mad(_42394, _42386, (_42355 || _42388) ? 0.0f : _42387));
                            precise float _42415 = (-0.0f) - _42404;
                            precise float _42417 = (-0.0f) - _42409;
                            precise float _42419 = (-0.0f) - _42411;
                            precise float _42421 = (-0.0f) - _42413;
                            float _42434 = asfloat((_41950 && (_41955 && ((0u != _42006) && (sqrt(mad(_42415, _42404, mad(_42393, _42393, mad(_42359, _42359, _42356 ? 0.0f : _42360)))) < _42287)))) ? 1065353216u : 0u);
                            precise float _42435 = _41971 * _42434;
                            float _42439 = ((_41971 == 0.0f) || (_42434 == 0.0f)) ? 0.0f : _42435;
                            float _42449 = asfloat((_41950 && (_41955 && ((0u != _42013) && (sqrt(mad(_42417, _42409, mad(_42397, _42397, mad(_42367, _42367, _42369 ? 0.0f : _42372)))) < _42287)))) ? 1065353216u : 0u);
                            precise float _42450 = _41987 * _42449;
                            float _42454 = ((_41987 == 0.0f) || (_42449 == 0.0f)) ? 0.0f : _42450;
                            float _42459 = asfloat((_41950 && (_41955 && ((0u != _42018) && (sqrt(mad(_42419, _42411, mad(_42400, _42400, mad(_42381, _42381, _42378 ? 0.0f : _42382)))) < _42287)))) ? 1065353216u : 0u);
                            precise float _42461 = _41991 * _42459;
                            float _42465 = ((_41991 == 0.0f) || (_42459 == 0.0f)) ? 0.0f : _42461;
                            float _42466 = asfloat((_41950 && (_41955 && ((0u != _42011) && (sqrt(mad(_42421, _42413, mad(_42406, _42406, mad(_42386, _42386, _42388 ? 0.0f : _42391)))) < _42287)))) ? 1065353216u : 0u);
                            precise float _42468 = _41995 * _42466;
                            float _42472 = ((_41995 == 0.0f) || (_42466 == 0.0f)) ? 0.0f : _42468;
                            uint _42473 = asuint(_42472);
                            precise float _42474 = mad(_41991, _42459, _42439) + mad(_41995, _42466, _42454);
                            uint _47741;
                            uint _47742;
                            uint _47743;
                            uint _47744;
                            uint _47745;
                            if (9.9999997473787516355514526367188e-05f < _42474)
                            {
                                precise float _42477 = 1.0f / _42474;
                                precise float _42479 = _42477 * _42439;
                                bool _42480 = _42477 == 0.0f;
                                float _42483 = (_42480 || (_42439 == 0.0f)) ? 0.0f : _42479;
                                precise float _42484 = _42477 * _42465;
                                float _42487 = (_42480 || (_42465 == 0.0f)) ? 0.0f : _42484;
                                precise float _42488 = _42477 * _42454;
                                float _42491 = (_42480 || (_42454 == 0.0f)) ? 0.0f : _42488;
                                precise float _42492 = _42026 * _42483;
                                bool _42494 = _42483 == 0.0f;
                                precise float _42497 = _42030 * _42483;
                                precise float _42503 = _42477 * _42472;
                                float _42506 = (_42480 || (_42472 == 0.0f)) ? 0.0f : _42503;
                                _47741 = asuint(mad(float(_42011 & 255u), _42506, mad(float(_42013 & 255u), _42491, mad(float(_42018 & 255u), _42487, ((_42026 == 0.0f) || _42494) ? 0.0f : _42492))));
                                _47742 = _42473;
                                _47743 = asuint(_42477);
                                _47744 = 0u;
                                _47745 = asuint(mad((_42021 == 0.0f) ? 0.0f : _42034, _42506, mad((_42024 == 0.0f) ? 0.0f : _42044, _42491, mad((_42009 == 0.0f) ? 0.0f : _42041, _42487, ((_42030 == 0.0f) || _42494) ? 0.0f : _42497))));
                            }
                            else
                            {
                                _47741 = 1065353216u;
                                _47742 = _42473;
                                _47743 = asuint(_42474);
                                _47744 = 4294967295u;
                                _47745 = _37788;
                            }
                            _42513 = _47741;
                            _42514 = _47742;
                            _42515 = _47743;
                            _42516 = _47744;
                            _42517 = _47745;
                        }
                        bool _42518 = 4294967295u == _42516;
                        precise float _42521 = 1.0f / abs(_41770);
                        precise float _42524 = (-0.0f) - _23837;
                        _42538 = _42513;
                        _42539 = (0u != (_42518 ? ((_42518 && (abs(asfloat(_42518 ? asuint(mad(_42524, asfloat(_42518 ? asuint(_42521) : _42514), 1.0f)) : _42514)) >= asfloat(_38069))) ? uint(_42518) : 0u) : 0u)) ? 4294967295u : 0u;
                        _42540 = _42515;
                        _42541 = asuint(_42026);
                        _42542 = asuint(_42030);
                        _42543 = _42517;
                    }
                    uint _42634;
                    uint _42635;
                    uint _42636;
                    if (4294967295u == _42539)
                    {
                        precise float _42547 = 1.0f / abs(asfloat(_38044));
                        float _42548 = asfloat(_38048);
                        precise float _42549 = 0.25f * _42548;
                        bool _42550 = _42548 == 0.0f;
                        precise float _42552 = 1.0f / _23837;
                        float _42553 = asfloat(_37788);
                        precise float _42557 = 1.0f / abs(asfloat(_38045));
                        precise float _42559 = (-0.0f) - abs(_41770);
                        float _42561 = asfloat(_38010);
                        precise float _42565 = 1.0f / abs(asfloat(_38023));
                        bool _42568 = 0.02500000037252902984619140625f > abs(mad(_42559, _42547, 1.0f));
                        float _42569 = asfloat(_38019);
                        bool _42574 = 0.02500000037252902984619140625f > abs(mad(_42559, _42552, 1.0f));
                        bool _42577 = 0.02500000037252902984619140625f > abs(mad(_42559, _42557, 1.0f));
                        bool _42581 = 0.02500000037252902984619140625f > abs(mad(_42559, _42565, 1.0f));
                        uint _47738;
                        uint _47739;
                        uint _47740;
                        if (_42568 ? false : (_42574 ? false : (_42577 ? false : (!_42581))))
                        {
                            _47738 = 0u;
                            _47739 = _42540;
                            _47740 = asuint(mad(0.25f, _42569, mad(0.25f, _42561, mad(0.25f, _42553, _42550 ? 0.0f : _42549))));
                        }
                        else
                        {
                            float _42588 = asfloat(_42574 ? 1065353216u : 0u);
                            float _42589 = asfloat(_42568 ? 1065353216u : 0u);
                            precise float _42590 = _42588 + _42589;
                            float _42591 = asfloat(_42581 ? 1065353216u : 0u);
                            float _42592 = asfloat(_42577 ? 1065353216u : 0u);
                            precise float _42593 = _42591 + _42592;
                            precise float _42595 = _42590 + _42593;
                            precise float _42596 = 1.0f / _42595;
                            precise float _42597 = _42596 * _42589;
                            bool _42598 = _42596 == 0.0f;
                            float _42601 = (_42598 || (_42589 == 0.0f)) ? 0.0f : _42597;
                            precise float _42602 = _42596 * _42588;
                            float _42605 = (_42598 || (_42588 == 0.0f)) ? 0.0f : _42602;
                            precise float _42606 = _42596 * _42592;
                            float _42609 = (_42598 || (_42592 == 0.0f)) ? 0.0f : _42606;
                            precise float _42610 = _42548 * _42601;
                            bool _42611 = _42601 == 0.0f;
                            float _42614 = asfloat(_38059);
                            precise float _42615 = _42614 * _42601;
                            precise float _42619 = _42596 * _42591;
                            float _42622 = (_42598 || (_42591 == 0.0f)) ? 0.0f : _42619;
                            _47738 = asuint(mad(asfloat(_38054), _42622, mad(asfloat(_38055), _42609, mad(asfloat(_38050), _42605, ((_42614 == 0.0f) || _42611) ? 0.0f : _42615))));
                            _47739 = asuint(_42593);
                            _47740 = asuint(mad(_42569, _42622, mad(_42561, _42609, mad(_42553, _42605, (_42550 || _42611) ? 0.0f : _42610))));
                        }
                        _42634 = _47738;
                        _42635 = _47739;
                        _42636 = _47740;
                    }
                    else
                    {
                        _42634 = _42538;
                        _42635 = _42540;
                        _42636 = _42543;
                    }
                    uint _42639 = (0.000244140625f <= asfloat(_42636)) ? _42636 : 0u;
                    float _42645 = asfloat(_42639);
                    uint _42660;
                    uint _42661;
                    uint _42662;
                    if (countbits(WaveActiveBallot(!(asfloat(WaveReadLaneAt(_42639, firstbitlow(WaveActiveBallot(true).x))) == _42645)).x) != 0u)
                    {
                        _42660 = 0u;
                        _42661 = 0u;
                        _42662 = 0u;
                    }
                    else
                    {
                        _42660 = _41707;
                        _42661 = uint((0u != _41708) && (0.0f == _42645));
                        _42662 = uint((0u != _41709) && (1.0f == _42645));
                    }
                    precise float _42665 = 0.5f + asfloat(_42634);
                    uint _42666 = uint(_42665);
                    heap_RWTexture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((_38758 >> 2u) * 4 + 0))), NULL_SLOT))[uint2(_23284, _23292)] = asfloat((((15u < _42666) ? 15u : _42666) << 8u) | uint(mad(255.0f, sqrt(_42645), 0.5f))).xxxx;
                    uint _42706 = asuint(heap_Texture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((_293 >> 2u) * 4 + 0))), NULL_SLOT)).Load(int3(uint2(_23285, _23291), 0u)).y);
                    precise float _42707 = _38891 - heap_Texture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((_279 >> 2u) * 4 + 0))), NULL_SLOT)).Load(int3(uint2(_23285, _23291), 0u)).x;
                    uint _42710 = 7u & _42706;
                    precise float _42711 = 1.0f / _42707;
                    uint _42712 = 1u & (_42706 >> 6u);
                    precise float _42716 = _38875 * _42711;
                    float _42719 = (_38902 || (_42711 == 0.0f)) ? 0.0f : _42716;
                    precise float _42722 = (-0.0f) - _42719;
                    float _42723 = ((1u == (3u & _42706)) || ((2u == _42710) || (1u == _42712))) ? _42722 : _42719;
                    uint _42751;
                    uint _42752;
                    uint _42753;
                    if (_38002)
                    {
                        precise float _42725 = 1.0f / abs(_42723);
                        precise float _42726 = (-0.0f) - _23837;
                        float _42727 = mad(_42726, _42725, 1.0f);
                        uint _42728 = asuint(_42727);
                        bool _42730 = 0.0199999995529651641845703125f > abs(_42727);
                        _42751 = 0u;
                        _42752 = _42730 ? ((_42730 && ((_42730 ? ((_42730 ? ((_42730 && (0.0f > _42723)) ? 4294967295u : 0u) : _42728) + uint(_42730 && (0.0f < _42723))) : _42728) != (_42730 ? ((_42730 ? (_23272 ? 4294967295u : 0u) : 4294967295u) + uint(_42730 && (0.0f < _370))) : 4294967295u))) ? 4294967295u : 0u) : 4294967295u;
                        _42753 = _37788;
                    }
                    else
                    {
                        _42751 = _42710;
                        _42752 = _42712;
                        _42753 = _42542;
                    }
                    uint _43488;
                    uint _43489;
                    uint _43490;
                    uint _43491;
                    uint _43492;
                    if (_38002)
                    {
                        _43488 = _42751;
                        _43489 = _42752;
                        _43490 = _42635;
                        _43491 = _42541;
                        _43492 = _42753;
                    }
                    else
                    {
                        uint _42770 = asuint(asfloat(table_lists.Load<uint>((_139 >> 2u) * 4 + 0)));
                        uint _42771 = min(_42770, NULL_SLOT);
                        uint _42780 = asuint(asfloat(view_shifts.Load<uint>((min((min(_42770, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                        uint _42781 = 68u + _42780;
                        float _42788 = asfloat(heap_ByteAddressBuffer(_42771).Load<uint>((min(((_42781 < _42780) ? 68u : _42781), 2147483584u) >> 2u) * 4 + 0));
                        uint _42789 = 72u + _42780;
                        float _42796 = asfloat(heap_ByteAddressBuffer(_42771).Load<uint>((min(((_42789 < _42780) ? 72u : _42789), 2147483584u) >> 2u) * 4 + 0));
                        uint _42797 = 76u + _42780;
                        float _42804 = asfloat(heap_ByteAddressBuffer(_42771).Load<uint>((min(((_42797 < _42780) ? 76u : _42797), 2147483584u) >> 2u) * 4 + 0));
                        uint _42805 = 80u + _42780;
                        float _42812 = asfloat(heap_ByteAddressBuffer(_42771).Load<uint>((min(((_42805 < _42780) ? 80u : _42805), 2147483584u) >> 2u) * 4 + 0));
                        uint _42820 = asuint(asfloat(table_lists.Load<uint>((min(((_105 >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                        uint _42821 = min(_42820, NULL_SLOT);
                        uint _42830 = asuint(asfloat(view_shifts.Load<uint>((min((min(_42820, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                        precise float _42845 = 0.5f + float(_23285);
                        precise float _42846 = 0.5f + float(_23291);
                        float4 _42847 = heap_Texture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((min((((_105 + 256u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0))), NULL_SLOT)).Load(int3(uint2(_23285, _23291), 0u));
                        precise float _42851 = 1.0f / _42796;
                        uint _42852 = 272u + _42830;
                        uint _42860 = 276u + _42830;
                        uint _42868 = 280u + _42830;
                        precise float _42876 = _42847.x + _42845;
                        precise float _42877 = _42847.y + _42846;
                        precise float _42878 = _42804 * _42876;
                        bool _42879 = _42804 == 0.0f;
                        float _42882 = (_42879 || (_42876 == 0.0f)) ? 0.0f : _42878;
                        precise float _42883 = _42812 * _42877;
                        bool _42884 = _42812 == 0.0f;
                        float _42887 = (_42884 || (_42877 == 0.0f)) ? 0.0f : _42883;
                        precise float _42888 = 1.0f / _42788;
                        float _42889 = mad(_42788, _42882, -0.5f);
                        float _42890 = mad(_42796, _42887, -0.5f);
                        float _42891 = mad(_42882, 2.0f, -1.0f);
                        float _42896 = frac(_42890);
                        float _42898 = (_42896 >= 1.0f) ? 0.999999940395355224609375f : _42896;
                        float _42899 = frac(_42889);
                        float _42901 = (_42899 >= 1.0f) ? 0.999999940395355224609375f : _42899;
                        bool _42903 = abs(mad(_42887, 2.0f, -1.0f)) < 1.0f;
                        precise float _42904 = 1.0f + floor(_42889);
                        precise float _42905 = 1.0f + floor(_42890);
                        precise float _42906 = 1.0f - _42898;
                        precise float _42907 = _42898 * _42901;
                        bool _42908 = _42898 == 0.0f;
                        bool _42909 = _42901 == 0.0f;
                        float _42911 = (_42908 || _42909) ? 0.0f : _42907;
                        bool _42913 = abs(_42891) < 1.0f;
                        precise float _42914 = _42904 * _42888;
                        bool _42915 = _42904 == 0.0f;
                        precise float _42919 = _42905 * _42851;
                        bool _42920 = _42905 == 0.0f;
                        bool _42921 = _42851 == 0.0f;
                        precise float _42924 = 1.0f - _42901;
                        float4 _42928 = heap_Texture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((min((((_105 + 160u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0))), NULL_SLOT)).GatherRed(_61, float2((_42915 || (_42888 == 0.0f)) ? 0.0f : _42914, (_42920 || _42921) ? 0.0f : _42919));
                        uint _42930 = asuint(_42928.x);
                        uint _42932 = asuint(_42928.y);
                        uint _42934 = asuint(_42928.z);
                        uint _42936 = asuint(_42928.w);
                        precise float _42937 = _42906 * _42924;
                        bool _42938 = _42906 == 0.0f;
                        bool _42939 = _42924 == 0.0f;
                        float _42941 = (_42938 || _42939) ? 0.0f : _42937;
                        precise float _42943 = _42906 * _42901;
                        float _42945 = (_42938 || _42909) ? 0.0f : _42943;
                        precise float _42946 = _42924 * _42898;
                        float _42948 = (_42939 || _42908) ? 0.0f : _42946;
                        float _42950 = float(_42936 & 255u);
                        float _42952 = float(_42934 & 255u);
                        float _42954 = float(_42930 & 255u);
                        float _42956 = float(_42932 & 255u);
                        uint _42958 = (_42934 >> 8u) & 15u;
                        precise float _42959 = 0.0039215688593685626983642578125f * _42950;
                        float _42961 = (_42950 == 0.0f) ? 0.0f : _42959;
                        uint _42963 = (_42930 >> 8u) & 15u;
                        uint _42965 = (_42932 >> 8u) & 15u;
                        precise float _42966 = 0.0039215688593685626983642578125f * _42952;
                        float _42968 = (_42952 == 0.0f) ? 0.0f : _42966;
                        uint _42970 = (_42936 >> 8u) & 15u;
                        precise float _42971 = 0.0039215688593685626983642578125f * _42954;
                        float _42973 = (_42954 == 0.0f) ? 0.0f : _42971;
                        precise float _42974 = 0.0039215688593685626983642578125f * _42956;
                        float _42976 = (_42956 == 0.0f) ? 0.0f : _42974;
                        float _42978 = float(_42958 & 255u);
                        precise float _42979 = _42968 * _42968;
                        float _42981 = (_42968 == 0.0f) ? 0.0f : _42979;
                        precise float _42985 = _42973 * _42973;
                        float _42991 = float(_42965 & 255u);
                        precise float _42993 = _42961 * _42961;
                        float _42995 = (_42961 == 0.0f) ? 0.0f : _42993;
                        precise float _42997 = _42976 * _42976;
                        uint _43464;
                        uint _43465;
                        uint _43466;
                        uint _43467;
                        if (_42903 ? (!_42913) : true)
                        {
                            _43464 = 1065353216u;
                            _43465 = asuint(_42941);
                            _43466 = 4294967295u;
                            _43467 = _37788;
                        }
                        else
                        {
                            precise float _43014 = _42804 * _42904;
                            precise float _43017 = _42812 * _42905;
                            precise float _43020 = _38867 + _38867;
                            precise float _43022 = _42846 + _42846;
                            precise float _43023 = 1.0f - mad(_42812, _42877, _42887);
                            float _43024 = abs(_42723);
                            precise float _43025 = _43024 * _43020;
                            float _43029 = ((_43024 == 0.0f) || (_43020 == 0.0f)) ? 0.0f : _43025;
                            uint _43038 = asuint(asfloat(table_lists.Load<uint>((_169 >> 2u) * 4 + 0)));
                            bool _43040 = (_43038 >> 31u) != 0u;
                            uint _43043 = _43040 ? (_43038 << 4u) : 0u;
                            uint _43044 = min((_43040 ? HEAP_VIEW_SLOT : _43038), NULL_SLOT);
                            uint _43047 = min(_43043, 2147483584u) >> 2u;
                            float3 _43057 = asfloat(uint3(heap_ByteAddressBuffer(_43044).Load<uint>(_43047 * 4 + 0), heap_ByteAddressBuffer(_43044).Load<uint>((_43047 + 1u) * 4 + 0), heap_ByteAddressBuffer(_43044).Load<uint>((_43047 + 2u) * 4 + 0)));
                            uint _43063 = min((_43043 + 16u), 2147483584u) >> 2u;
                            float3 _43073 = asfloat(uint3(heap_ByteAddressBuffer(_43044).Load<uint>(_43063 * 4 + 0), heap_ByteAddressBuffer(_43044).Load<uint>((_43063 + 1u) * 4 + 0), heap_ByteAddressBuffer(_43044).Load<uint>((_43063 + 2u) * 4 + 0)));
                            uint _43079 = min((_43043 + 32u), 2147483584u) >> 2u;
                            float3 _43089 = asfloat(uint3(heap_ByteAddressBuffer(_43044).Load<uint>(_43079 * 4 + 0), heap_ByteAddressBuffer(_43044).Load<uint>((_43079 + 1u) * 4 + 0), heap_ByteAddressBuffer(_43044).Load<uint>((_43079 + 2u) * 4 + 0)));
                            uint _43095 = min((_43043 + 48u), 2147483584u) >> 2u;
                            float3 _43105 = asfloat(uint3(heap_ByteAddressBuffer(_43044).Load<uint>(_43095 * 4 + 0), heap_ByteAddressBuffer(_43044).Load<uint>((_43095 + 1u) * 4 + 0), heap_ByteAddressBuffer(_43044).Load<uint>((_43095 + 2u) * 4 + 0)));
                            float _43106 = _43105.x;
                            float _43107 = _43105.y;
                            float _43108 = _43105.z;
                            uint _43113 = asuint(asfloat(table_lists.Load<uint>((_139 >> 2u) * 4 + 0)));
                            uint _43114 = min(_43113, NULL_SLOT);
                            uint _43123 = asuint(asfloat(view_shifts.Load<uint>((min((min(_43113, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                            uint _43124 = 16u + _43123;
                            uint _43132 = 20u + _43123;
                            uint _43140 = 24u + _43123;
                            uint _43148 = 28u + _43123;
                            uint _43156 = 32u + _43123;
                            uint _43164 = 36u + _43123;
                            uint _43172 = 40u + _43123;
                            uint _43180 = 44u + _43123;
                            uint _43188 = 48u + _43123;
                            precise float _43196 = _42845 + _42845;
                            precise float _43197 = (-0.0f) - _43022;
                            float _43198 = mad(_43197, _42812, 1.0f);
                            float4 _43210 = heap_Texture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((min((((_105 + 224u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0))), NULL_SLOT)).GatherRed(_61, float2((_42879 || _42915) ? 0.0f : _43014, (_42884 || _42920) ? 0.0f : _43017));
                            float _43215 = mad(_43196, _42804, -1.0f);
                            precise float _43218 = _43029 * _42851;
                            float _43221 = ((_43029 == 0.0f) || _42921) ? 0.0f : _43218;
                            float _43227 = mad(_43073.x, _42891, mad(_43073.y, _43023, _43073.z));
                            float _43228 = mad(_43057.x, _42891, mad(_43057.y, _43023, _43057.z));
                            float _43230 = mad(_43089.x, _42891, mad(_43089.y, _43023, _43089.z));
                            precise float _43232 = ((((1065353216u | _38070) & 2147483647u) == 0u) ? asfloat(1065353216u & _38070) : max(1.0f, asfloat(_38070))) * asfloat((_42903 && (_42913 && (0.0f > _42723))) ? 1077936128u : 1099956224u);
                            float _43233 = mad(asfloat(heap_ByteAddressBuffer(_43114).Load<uint>((min(((_43148 < _43123) ? 28u : _43148), 2147483584u) >> 2u) * 4 + 0)), _43215, mad(_43198, asfloat(heap_ByteAddressBuffer(_43114).Load<uint>((min(((_43156 < _43123) ? 32u : _43156), 2147483584u) >> 2u) * 4 + 0)), asfloat(heap_ByteAddressBuffer(_43114).Load<uint>((min(((_43164 < _43123) ? 36u : _43164), 2147483584u) >> 2u) * 4 + 0))));
                            float _43234 = mad(asfloat(heap_ByteAddressBuffer(_43114).Load<uint>((min(((_43124 < _43123) ? 16u : _43124), 2147483584u) >> 2u) * 4 + 0)), _43215, mad(_43198, asfloat(heap_ByteAddressBuffer(_43114).Load<uint>((min(((_43132 < _43123) ? 20u : _43132), 2147483584u) >> 2u) * 4 + 0)), asfloat(heap_ByteAddressBuffer(_43114).Load<uint>((min(((_43140 < _43123) ? 24u : _43140), 2147483584u) >> 2u) * 4 + 0))));
                            float _43235 = mad(asfloat(heap_ByteAddressBuffer(_43114).Load<uint>((min(((_43172 < _43123) ? 40u : _43172), 2147483584u) >> 2u) * 4 + 0)), _43215, mad(_43198, asfloat(heap_ByteAddressBuffer(_43114).Load<uint>((min(((_43180 < _43123) ? 44u : _43180), 2147483584u) >> 2u) * 4 + 0)), asfloat(heap_ByteAddressBuffer(_43114).Load<uint>((min(((_43188 < _43123) ? 48u : _43188), 2147483584u) >> 2u) * 4 + 0))));
                            precise float _43236 = _43232 * _43221;
                            float _43240 = ((_43232 == 0.0f) || (_43221 == 0.0f)) ? 0.0f : _43236;
                            float _43241 = abs(_43210.z);
                            precise float _43242 = _43227 * _43241;
                            bool _43243 = _43227 == 0.0f;
                            bool _43244 = _43241 == 0.0f;
                            float _43247 = abs(_43210.y);
                            precise float _43248 = _43227 * _43247;
                            bool _43249 = _43247 == 0.0f;
                            float _43252 = abs(_43210.w);
                            precise float _43253 = _43227 * _43252;
                            bool _43254 = _43252 == 0.0f;
                            precise float _43257 = _43228 * _43241;
                            bool _43258 = _43228 == 0.0f;
                            float _43261 = abs(_43210.x);
                            precise float _43262 = _43227 * _43261;
                            bool _43263 = _43261 == 0.0f;
                            precise float _43266 = (-0.0f) - ((_43243 || _43244) ? 0.0f : _43242);
                            precise float _43268 = (-0.0f) - ((_43243 || _43249) ? 0.0f : _43248);
                            precise float _43270 = _43228 * _43247;
                            precise float _43273 = _43228 * _43252;
                            precise float _43276 = (-0.0f) - ((_43243 || _43254) ? 0.0f : _43253);
                            precise float _43278 = (-0.0f) - ((_43243 || _43263) ? 0.0f : _43262);
                            precise float _43280 = _43230 * _43241;
                            bool _43281 = _43230 == 0.0f;
                            precise float _43284 = (-0.0f) - ((_43258 || _43244) ? 0.0f : _43257);
                            precise float _43286 = _43230 * _43247;
                            precise float _43289 = _43107 + mad(_43233, _43024, _43266);
                            precise float _43290 = (-0.0f) - ((_43258 || _43249) ? 0.0f : _43270);
                            precise float _43292 = _43228 * _43261;
                            precise float _43295 = _43107 + mad(_43233, _43024, _43268);
                            precise float _43296 = _43230 * _43252;
                            precise float _43299 = (-0.0f) - ((_43258 || _43254) ? 0.0f : _43273);
                            precise float _43301 = _43107 + mad(_43233, _43024, _43276);
                            precise float _43302 = (-0.0f) - ((_43281 || _43244) ? 0.0f : _43280);
                            precise float _43304 = (-0.0f) - ((_43281 || _43249) ? 0.0f : _43286);
                            precise float _43306 = (-0.0f) - asfloat(heap_ByteAddressBuffer(_42821).Load<uint>((min(((_42860 < _42830) ? 276u : _42860), 2147483584u) >> 2u) * 4 + 0));
                            precise float _43307 = _43306 * _43289;
                            bool _43308 = _43306 == 0.0f;
                            bool _43309 = _43289 == 0.0f;
                            precise float _43312 = _43106 + mad(_43234, _43024, _43284);
                            precise float _43313 = _43289 * _43289;
                            precise float _43315 = _43230 * _43261;
                            precise float _43318 = (-0.0f) - ((_43258 || _43263) ? 0.0f : _43292);
                            precise float _43320 = _43106 + mad(_43234, _43024, _43290);
                            precise float _43321 = _43306 * _43295;
                            bool _43322 = _43295 == 0.0f;
                            precise float _43325 = _43295 * _43295;
                            precise float _43327 = _43107 + mad(_43233, _43024, _43278);
                            precise float _43328 = (-0.0f) - ((_43281 || _43254) ? 0.0f : _43296);
                            precise float _43330 = _43306 * _43301;
                            bool _43331 = _43301 == 0.0f;
                            precise float _43334 = _43106 + mad(_43234, _43024, _43299);
                            precise float _43335 = _43301 * _43301;
                            precise float _43337 = (-0.0f) - ((_43281 || _43263) ? 0.0f : _43315);
                            precise float _43339 = _43106 + mad(_43234, _43024, _43318);
                            precise float _43340 = _43306 * _43327;
                            bool _43341 = _43327 == 0.0f;
                            precise float _43344 = _43327 * _43327;
                            precise float _43346 = _43108 + mad(_43235, _43024, _43302);
                            precise float _43347 = (-0.0f) - asfloat(heap_ByteAddressBuffer(_42821).Load<uint>((min(((_42852 < _42830) ? 272u : _42852), 2147483584u) >> 2u) * 4 + 0));
                            precise float _43350 = _43108 + mad(_43235, _43024, _43304);
                            precise float _43353 = _43108 + mad(_43235, _43024, _43328);
                            precise float _43356 = (-0.0f) - asfloat(heap_ByteAddressBuffer(_42821).Load<uint>((min(((_42868 < _42830) ? 280u : _42868), 2147483584u) >> 2u) * 4 + 0));
                            float _43357 = mad(_43356, _43346, mad(_43347, _43312, (_43308 || _43309) ? 0.0f : _43307));
                            precise float _43359 = _43108 + mad(_43235, _43024, _43337);
                            float _43362 = mad(_43356, _43350, mad(_43347, _43320, (_43308 || _43322) ? 0.0f : _43321));
                            float _43364 = mad(_43356, _43353, mad(_43347, _43334, (_43308 || _43331) ? 0.0f : _43330));
                            float _43366 = mad(_43356, _43359, mad(_43347, _43339, (_43308 || _43341) ? 0.0f : _43340));
                            precise float _43368 = (-0.0f) - _43357;
                            precise float _43370 = (-0.0f) - _43362;
                            precise float _43372 = (-0.0f) - _43364;
                            precise float _43374 = (-0.0f) - _43366;
                            float _43387 = asfloat((_42903 && (_42913 && ((0u != _42958) && (sqrt(mad(_43368, _43357, mad(_43346, _43346, mad(_43312, _43312, _43309 ? 0.0f : _43313)))) < _43240)))) ? 1065353216u : 0u);
                            precise float _43388 = _42945 * _43387;
                            float _43392 = ((_42945 == 0.0f) || (_43387 == 0.0f)) ? 0.0f : _43388;
                            float _43402 = asfloat((_42903 && (_42913 && ((0u != _42965) && (sqrt(mad(_43370, _43362, mad(_43350, _43350, mad(_43320, _43320, _43322 ? 0.0f : _43325)))) < _43240)))) ? 1065353216u : 0u);
                            precise float _43403 = _42911 * _43402;
                            float _43407 = ((_42911 == 0.0f) || (_43402 == 0.0f)) ? 0.0f : _43403;
                            float _43412 = asfloat((_42903 && (_42913 && ((0u != _42970) && (sqrt(mad(_43372, _43364, mad(_43353, _43353, mad(_43334, _43334, _43331 ? 0.0f : _43335)))) < _43240)))) ? 1065353216u : 0u);
                            precise float _43414 = _42941 * _43412;
                            float _43418 = ((_42941 == 0.0f) || (_43412 == 0.0f)) ? 0.0f : _43414;
                            float _43419 = asfloat((_42903 && (_42913 && ((0u != _42963) && (sqrt(mad(_43374, _43366, mad(_43359, _43359, mad(_43339, _43339, _43341 ? 0.0f : _43344)))) < _43240)))) ? 1065353216u : 0u);
                            precise float _43421 = _42948 * _43419;
                            float _43425 = ((_42948 == 0.0f) || (_43419 == 0.0f)) ? 0.0f : _43421;
                            uint _43426 = asuint(_43425);
                            precise float _43427 = mad(_42941, _43412, _43392) + mad(_42948, _43419, _43407);
                            uint _47734;
                            uint _47735;
                            uint _47736;
                            uint _47737;
                            if (9.9999997473787516355514526367188e-05f < _43427)
                            {
                                precise float _43429 = 1.0f / _43427;
                                precise float _43430 = _43429 * _43392;
                                bool _43431 = _43429 == 0.0f;
                                float _43434 = (_43431 || (_43392 == 0.0f)) ? 0.0f : _43430;
                                precise float _43435 = _43429 * _43418;
                                float _43438 = (_43431 || (_43418 == 0.0f)) ? 0.0f : _43435;
                                precise float _43439 = _43429 * _43407;
                                float _43442 = (_43431 || (_43407 == 0.0f)) ? 0.0f : _43439;
                                precise float _43443 = _42978 * _43434;
                                bool _43445 = _43434 == 0.0f;
                                precise float _43448 = _42981 * _43434;
                                precise float _43454 = _43429 * _43425;
                                float _43457 = (_43431 || (_43425 == 0.0f)) ? 0.0f : _43454;
                                _47734 = asuint(mad(float(_42963 & 255u), _43457, mad(_42991, _43442, mad(float(_42970 & 255u), _43438, ((_42978 == 0.0f) || _43445) ? 0.0f : _43443))));
                                _47735 = _43426;
                                _47736 = 0u;
                                _47737 = asuint(mad((_42973 == 0.0f) ? 0.0f : _42985, _43457, mad((_42976 == 0.0f) ? 0.0f : _42997, _43442, mad(_42995, _43438, ((_42981 == 0.0f) || _43445) ? 0.0f : _43448))));
                            }
                            else
                            {
                                _47734 = 1065353216u;
                                _47735 = _43426;
                                _47736 = 4294967295u;
                                _47737 = _37788;
                            }
                            _43464 = _47734;
                            _43465 = _47735;
                            _43466 = _47736;
                            _43467 = _47737;
                        }
                        bool _43468 = 4294967295u == _43466;
                        precise float _43471 = 1.0f / abs(_42723);
                        precise float _43474 = (-0.0f) - _23837;
                        _43488 = _43464;
                        _43489 = (0u != (_43468 ? ((_43468 && (abs(asfloat(_43468 ? asuint(mad(_43474, asfloat(_43468 ? asuint(_43471) : _43465), 1.0f)) : asuint(_42991))) >= asfloat(_38069))) ? uint(_43468) : 0u) : 0u)) ? 4294967295u : 0u;
                        _43490 = asuint(_42995);
                        _43491 = asuint(_42981);
                        _43492 = _43467;
                    }
                    uint _43582;
                    uint _43583;
                    if (4294967295u == _43489)
                    {
                        precise float _43494 = 1.0f / _23837;
                        float _43495 = asfloat(_38048);
                        precise float _43496 = 0.25f * _43495;
                        bool _43497 = _43495 == 0.0f;
                        precise float _43501 = 1.0f / abs(asfloat(_38044));
                        float _43502 = asfloat(_37788);
                        precise float _43506 = 1.0f / abs(asfloat(_38045));
                        precise float _43508 = (-0.0f) - abs(_42723);
                        float _43510 = asfloat(_38010);
                        precise float _43514 = 1.0f / abs(asfloat(_38023));
                        bool _43517 = 0.02500000037252902984619140625f > abs(mad(_43508, _43494, 1.0f));
                        float _43518 = asfloat(_38019);
                        bool _43523 = 0.02500000037252902984619140625f > abs(mad(_43508, _43501, 1.0f));
                        bool _43526 = 0.02500000037252902984619140625f > abs(mad(_43508, _43506, 1.0f));
                        bool _43530 = 0.02500000037252902984619140625f > abs(mad(_43508, _43514, 1.0f));
                        uint _47732;
                        uint _47733;
                        if (_43517 ? false : (_43523 ? false : (_43526 ? false : (!_43530))))
                        {
                            _47732 = 0u;
                            _47733 = asuint(mad(0.25f, _43518, mad(0.25f, _43510, mad(0.25f, _43502, _43497 ? 0.0f : _43496))));
                        }
                        else
                        {
                            float _43537 = asfloat(_43517 ? 1065353216u : 0u);
                            float _43538 = asfloat(_43523 ? 1065353216u : 0u);
                            precise float _43539 = _43537 + _43538;
                            float _43540 = asfloat(_43530 ? 1065353216u : 0u);
                            float _43541 = asfloat(_43526 ? 1065353216u : 0u);
                            precise float _43542 = _43540 + _43541;
                            precise float _43543 = _43539 + _43542;
                            precise float _43544 = 1.0f / _43543;
                            precise float _43545 = _43544 * _43538;
                            bool _43546 = _43544 == 0.0f;
                            float _43549 = (_43546 || (_43538 == 0.0f)) ? 0.0f : _43545;
                            precise float _43550 = _43544 * _43537;
                            float _43553 = (_43546 || (_43537 == 0.0f)) ? 0.0f : _43550;
                            precise float _43554 = _43544 * _43541;
                            float _43557 = (_43546 || (_43541 == 0.0f)) ? 0.0f : _43554;
                            precise float _43558 = _43495 * _43549;
                            bool _43559 = _43549 == 0.0f;
                            float _43562 = asfloat(_38059);
                            precise float _43563 = _43562 * _43549;
                            precise float _43567 = _43544 * _43540;
                            float _43570 = (_43546 || (_43540 == 0.0f)) ? 0.0f : _43567;
                            _47732 = asuint(mad(asfloat(_38054), _43570, mad(asfloat(_38055), _43557, mad(asfloat(_38050), _43553, ((_43562 == 0.0f) || _43559) ? 0.0f : _43563))));
                            _47733 = asuint(mad(_43518, _43570, mad(_43510, _43557, mad(_43502, _43553, (_43497 || _43559) ? 0.0f : _43558))));
                        }
                        _43582 = _47732;
                        _43583 = _47733;
                    }
                    else
                    {
                        _43582 = _43488;
                        _43583 = _43492;
                    }
                    uint _43586 = (0.000244140625f <= asfloat(_43583)) ? _43583 : 0u;
                    float _43592 = asfloat(_43586);
                    uint _43607;
                    uint _43608;
                    uint _43609;
                    if (countbits(WaveActiveBallot(!(asfloat(WaveReadLaneAt(_43586, firstbitlow(WaveActiveBallot(true).x))) == _43592)).x) != 0u)
                    {
                        _43607 = 0u;
                        _43608 = 0u;
                        _43609 = 0u;
                    }
                    else
                    {
                        _43607 = _42660;
                        _43608 = uint((0u != _42661) && (0.0f == _43592));
                        _43609 = uint((0u != _42662) && (1.0f == _43592));
                    }
                    precise float _43612 = 0.5f + asfloat(_43582);
                    uint _43613 = uint(_43612);
                    heap_RWTexture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((_38758 >> 2u) * 4 + 0))), NULL_SLOT))[uint2(_23285, _23291)] = asfloat((((15u < _43613) ? 15u : _43613) << 8u) | uint(mad(255.0f, sqrt(_43592), 0.5f))).xxxx;
                    uint _43653 = asuint(heap_Texture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((_293 >> 2u) * 4 + 0))), NULL_SLOT)).Load(int3(uint2(_23289, _23286), 0u)).y);
                    precise float _43654 = _38891 - heap_Texture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((_279 >> 2u) * 4 + 0))), NULL_SLOT)).Load(int3(uint2(_23289, _23286), 0u)).x;
                    uint _43657 = 7u & _43653;
                    precise float _43658 = 1.0f / _43654;
                    uint _43659 = 1u & (_43653 >> 6u);
                    precise float _43663 = _38875 * _43658;
                    float _43666 = (_38902 || (_43658 == 0.0f)) ? 0.0f : _43663;
                    precise float _43669 = (-0.0f) - _43666;
                    float _43670 = ((1u == (3u & _43653)) || ((2u == _43657) || (1u == _43659))) ? _43669 : _43666;
                    uint _43698;
                    uint _43699;
                    uint _43700;
                    if (_38002)
                    {
                        precise float _43672 = 1.0f / abs(_43670);
                        precise float _43673 = (-0.0f) - _23837;
                        float _43674 = mad(_43673, _43672, 1.0f);
                        uint _43675 = asuint(_43674);
                        bool _43677 = 0.0199999995529651641845703125f > abs(_43674);
                        _43698 = 0u;
                        _43699 = _43677 ? ((_43677 && ((_43677 ? ((_43677 ? ((_43677 && (0.0f > _43670)) ? 4294967295u : 0u) : _43675) + uint(_43677 && (0.0f < _43670))) : _43675) != (_43677 ? ((_43677 ? (_23272 ? 4294967295u : 0u) : 4294967295u) + uint(_43677 && (0.0f < _370))) : 4294967295u))) ? 4294967295u : 0u) : 4294967295u;
                        _43700 = _37788;
                    }
                    else
                    {
                        _43698 = _43657;
                        _43699 = _43659;
                        _43700 = _43491;
                    }
                    uint _44433;
                    uint _44434;
                    uint _44435;
                    uint _44436;
                    if (_38002)
                    {
                        _44433 = _43698;
                        _44434 = _43699;
                        _44435 = _43490;
                        _44436 = _43700;
                    }
                    else
                    {
                        uint _43718 = asuint(asfloat(table_lists.Load<uint>((_139 >> 2u) * 4 + 0)));
                        uint _43719 = min(_43718, NULL_SLOT);
                        uint _43728 = asuint(asfloat(view_shifts.Load<uint>((min((min(_43718, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                        uint _43729 = 68u + _43728;
                        float _43736 = asfloat(heap_ByteAddressBuffer(_43719).Load<uint>((min(((_43729 < _43728) ? 68u : _43729), 2147483584u) >> 2u) * 4 + 0));
                        uint _43737 = 72u + _43728;
                        float _43744 = asfloat(heap_ByteAddressBuffer(_43719).Load<uint>((min(((_43737 < _43728) ? 72u : _43737), 2147483584u) >> 2u) * 4 + 0));
                        uint _43745 = 76u + _43728;
                        float _43752 = asfloat(heap_ByteAddressBuffer(_43719).Load<uint>((min(((_43745 < _43728) ? 76u : _43745), 2147483584u) >> 2u) * 4 + 0));
                        uint _43753 = 80u + _43728;
                        float _43760 = asfloat(heap_ByteAddressBuffer(_43719).Load<uint>((min(((_43753 < _43728) ? 80u : _43753), 2147483584u) >> 2u) * 4 + 0));
                        uint _43768 = asuint(asfloat(table_lists.Load<uint>((min(((_105 >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                        uint _43769 = min(_43768, NULL_SLOT);
                        uint _43778 = asuint(asfloat(view_shifts.Load<uint>((min((min(_43768, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                        precise float _43792 = 0.5f + float(_23286);
                        precise float _43793 = 0.5f + float(_23289);
                        float4 _43794 = heap_Texture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((min((((_105 + 256u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0))), NULL_SLOT)).Load(int3(uint2(_23289, _23286), 0u));
                        precise float _43798 = 1.0f / _43744;
                        uint _43799 = 272u + _43778;
                        uint _43807 = 276u + _43778;
                        uint _43815 = 280u + _43778;
                        precise float _43823 = _43794.x + _43793;
                        precise float _43824 = _43794.y + _43792;
                        precise float _43825 = _43752 * _43823;
                        bool _43826 = _43752 == 0.0f;
                        float _43829 = (_43826 || (_43823 == 0.0f)) ? 0.0f : _43825;
                        precise float _43830 = _43760 * _43824;
                        bool _43831 = _43760 == 0.0f;
                        float _43834 = (_43831 || (_43824 == 0.0f)) ? 0.0f : _43830;
                        precise float _43835 = 1.0f / _43736;
                        float _43836 = mad(_43736, _43829, -0.5f);
                        float _43837 = mad(_43744, _43834, -0.5f);
                        float _43838 = mad(_43829, 2.0f, -1.0f);
                        float _43843 = frac(_43837);
                        float _43845 = (_43843 >= 1.0f) ? 0.999999940395355224609375f : _43843;
                        float _43846 = frac(_43836);
                        float _43848 = (_43846 >= 1.0f) ? 0.999999940395355224609375f : _43846;
                        bool _43850 = abs(mad(_43834, 2.0f, -1.0f)) < 1.0f;
                        precise float _43851 = 1.0f + floor(_43836);
                        precise float _43852 = 1.0f + floor(_43837);
                        precise float _43853 = 1.0f - _43845;
                        bool _43855 = abs(_43838) < 1.0f;
                        precise float _43856 = _43851 * _43835;
                        bool _43857 = _43851 == 0.0f;
                        precise float _43861 = _43852 * _43798;
                        bool _43862 = _43852 == 0.0f;
                        bool _43863 = _43798 == 0.0f;
                        precise float _43866 = 1.0f - _43848;
                        precise float _43867 = _43853 * _43848;
                        bool _43868 = _43853 == 0.0f;
                        bool _43869 = _43848 == 0.0f;
                        float _43871 = (_43868 || _43869) ? 0.0f : _43867;
                        float4 _43875 = heap_Texture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((min((((_105 + 160u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0))), NULL_SLOT)).GatherRed(_61, float2((_43857 || (_43835 == 0.0f)) ? 0.0f : _43856, (_43862 || _43863) ? 0.0f : _43861));
                        uint _43877 = asuint(_43875.x);
                        uint _43879 = asuint(_43875.y);
                        uint _43881 = asuint(_43875.z);
                        uint _43883 = asuint(_43875.w);
                        precise float _43884 = _43845 * _43848;
                        bool _43885 = _43845 == 0.0f;
                        float _43887 = (_43885 || _43869) ? 0.0f : _43884;
                        precise float _43888 = _43853 * _43866;
                        bool _43889 = _43866 == 0.0f;
                        float _43891 = (_43868 || _43889) ? 0.0f : _43888;
                        precise float _43893 = _43866 * _43845;
                        float _43895 = (_43889 || _43885) ? 0.0f : _43893;
                        float _43897 = float(_43883 & 255u);
                        float _43899 = float(_43881 & 255u);
                        float _43901 = float(_43877 & 255u);
                        float _43903 = float(_43879 & 255u);
                        uint _43905 = (_43881 >> 8u) & 15u;
                        precise float _43906 = 0.0039215688593685626983642578125f * _43897;
                        float _43908 = (_43897 == 0.0f) ? 0.0f : _43906;
                        uint _43910 = (_43877 >> 8u) & 15u;
                        uint _43912 = (_43879 >> 8u) & 15u;
                        precise float _43913 = 0.0039215688593685626983642578125f * _43899;
                        float _43915 = (_43899 == 0.0f) ? 0.0f : _43913;
                        uint _43917 = (_43883 >> 8u) & 15u;
                        precise float _43918 = 0.0039215688593685626983642578125f * _43901;
                        float _43920 = (_43901 == 0.0f) ? 0.0f : _43918;
                        precise float _43921 = 0.0039215688593685626983642578125f * _43903;
                        float _43923 = (_43903 == 0.0f) ? 0.0f : _43921;
                        float _43925 = float(_43905 & 255u);
                        precise float _43927 = _43915 * _43915;
                        float _43929 = (_43915 == 0.0f) ? 0.0f : _43927;
                        precise float _43932 = _43920 * _43920;
                        precise float _43939 = _43908 * _43908;
                        precise float _43942 = _43923 * _43923;
                        uint _44409;
                        uint _44410;
                        uint _44411;
                        uint _44412;
                        if (_43850 ? (!_43855) : true)
                        {
                            _44409 = 1065353216u;
                            _44410 = asuint(_43891);
                            _44411 = 4294967295u;
                            _44412 = _37788;
                        }
                        else
                        {
                            precise float _43959 = _43752 * _43851;
                            precise float _43962 = _43760 * _43852;
                            precise float _43965 = _38867 + _38867;
                            precise float _43967 = _43792 + _43792;
                            precise float _43968 = 1.0f - mad(_43760, _43824, _43834);
                            float _43969 = abs(_43670);
                            precise float _43970 = _43969 * _43965;
                            float _43974 = ((_43969 == 0.0f) || (_43965 == 0.0f)) ? 0.0f : _43970;
                            uint _43983 = asuint(asfloat(table_lists.Load<uint>((_169 >> 2u) * 4 + 0)));
                            bool _43985 = (_43983 >> 31u) != 0u;
                            uint _43988 = _43985 ? (_43983 << 4u) : 0u;
                            uint _43989 = min((_43985 ? HEAP_VIEW_SLOT : _43983), NULL_SLOT);
                            uint _43992 = min(_43988, 2147483584u) >> 2u;
                            float3 _44002 = asfloat(uint3(heap_ByteAddressBuffer(_43989).Load<uint>(_43992 * 4 + 0), heap_ByteAddressBuffer(_43989).Load<uint>((_43992 + 1u) * 4 + 0), heap_ByteAddressBuffer(_43989).Load<uint>((_43992 + 2u) * 4 + 0)));
                            uint _44008 = min((_43988 + 16u), 2147483584u) >> 2u;
                            float3 _44018 = asfloat(uint3(heap_ByteAddressBuffer(_43989).Load<uint>(_44008 * 4 + 0), heap_ByteAddressBuffer(_43989).Load<uint>((_44008 + 1u) * 4 + 0), heap_ByteAddressBuffer(_43989).Load<uint>((_44008 + 2u) * 4 + 0)));
                            uint _44024 = min((_43988 + 32u), 2147483584u) >> 2u;
                            float3 _44034 = asfloat(uint3(heap_ByteAddressBuffer(_43989).Load<uint>(_44024 * 4 + 0), heap_ByteAddressBuffer(_43989).Load<uint>((_44024 + 1u) * 4 + 0), heap_ByteAddressBuffer(_43989).Load<uint>((_44024 + 2u) * 4 + 0)));
                            uint _44040 = min((_43988 + 48u), 2147483584u) >> 2u;
                            float3 _44050 = asfloat(uint3(heap_ByteAddressBuffer(_43989).Load<uint>(_44040 * 4 + 0), heap_ByteAddressBuffer(_43989).Load<uint>((_44040 + 1u) * 4 + 0), heap_ByteAddressBuffer(_43989).Load<uint>((_44040 + 2u) * 4 + 0)));
                            float _44051 = _44050.x;
                            float _44052 = _44050.y;
                            float _44053 = _44050.z;
                            uint _44058 = asuint(asfloat(table_lists.Load<uint>((_139 >> 2u) * 4 + 0)));
                            uint _44059 = min(_44058, NULL_SLOT);
                            uint _44068 = asuint(asfloat(view_shifts.Load<uint>((min((min(_44058, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                            uint _44069 = 16u + _44068;
                            uint _44077 = 20u + _44068;
                            uint _44085 = 24u + _44068;
                            uint _44093 = 28u + _44068;
                            uint _44101 = 32u + _44068;
                            uint _44109 = 36u + _44068;
                            uint _44117 = 40u + _44068;
                            uint _44125 = 44u + _44068;
                            uint _44133 = 48u + _44068;
                            precise float _44141 = _43793 + _43793;
                            precise float _44142 = (-0.0f) - _43967;
                            float _44143 = mad(_44142, _43760, 1.0f);
                            float4 _44155 = heap_Texture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((min((((_105 + 224u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0))), NULL_SLOT)).GatherRed(_61, float2((_43826 || _43857) ? 0.0f : _43959, (_43831 || _43862) ? 0.0f : _43962));
                            float _44160 = mad(_44141, _43752, -1.0f);
                            precise float _44163 = _43974 * _43798;
                            float _44166 = ((_43974 == 0.0f) || _43863) ? 0.0f : _44163;
                            float _44172 = mad(_44018.x, _43838, mad(_44018.y, _43968, _44018.z));
                            float _44173 = mad(_44002.x, _43838, mad(_44002.y, _43968, _44002.z));
                            float _44175 = mad(_44034.x, _43838, mad(_44034.y, _43968, _44034.z));
                            precise float _44177 = ((((1065353216u | _38070) & 2147483647u) == 0u) ? asfloat(1065353216u & _38070) : max(1.0f, asfloat(_38070))) * asfloat((_43850 && (_43855 && (0.0f > _43670))) ? 1077936128u : 1099956224u);
                            float _44178 = mad(asfloat(heap_ByteAddressBuffer(_44059).Load<uint>((min(((_44093 < _44068) ? 28u : _44093), 2147483584u) >> 2u) * 4 + 0)), _44160, mad(_44143, asfloat(heap_ByteAddressBuffer(_44059).Load<uint>((min(((_44101 < _44068) ? 32u : _44101), 2147483584u) >> 2u) * 4 + 0)), asfloat(heap_ByteAddressBuffer(_44059).Load<uint>((min(((_44109 < _44068) ? 36u : _44109), 2147483584u) >> 2u) * 4 + 0))));
                            float _44179 = mad(asfloat(heap_ByteAddressBuffer(_44059).Load<uint>((min(((_44069 < _44068) ? 16u : _44069), 2147483584u) >> 2u) * 4 + 0)), _44160, mad(_44143, asfloat(heap_ByteAddressBuffer(_44059).Load<uint>((min(((_44077 < _44068) ? 20u : _44077), 2147483584u) >> 2u) * 4 + 0)), asfloat(heap_ByteAddressBuffer(_44059).Load<uint>((min(((_44085 < _44068) ? 24u : _44085), 2147483584u) >> 2u) * 4 + 0))));
                            float _44180 = mad(asfloat(heap_ByteAddressBuffer(_44059).Load<uint>((min(((_44117 < _44068) ? 40u : _44117), 2147483584u) >> 2u) * 4 + 0)), _44160, mad(_44143, asfloat(heap_ByteAddressBuffer(_44059).Load<uint>((min(((_44125 < _44068) ? 44u : _44125), 2147483584u) >> 2u) * 4 + 0)), asfloat(heap_ByteAddressBuffer(_44059).Load<uint>((min(((_44133 < _44068) ? 48u : _44133), 2147483584u) >> 2u) * 4 + 0))));
                            precise float _44181 = _44177 * _44166;
                            float _44185 = ((_44177 == 0.0f) || (_44166 == 0.0f)) ? 0.0f : _44181;
                            float _44186 = abs(_44155.z);
                            precise float _44187 = _44172 * _44186;
                            bool _44188 = _44172 == 0.0f;
                            bool _44189 = _44186 == 0.0f;
                            float _44192 = abs(_44155.y);
                            precise float _44193 = _44172 * _44192;
                            bool _44194 = _44192 == 0.0f;
                            float _44197 = abs(_44155.w);
                            precise float _44198 = _44172 * _44197;
                            bool _44199 = _44197 == 0.0f;
                            precise float _44202 = _44173 * _44186;
                            bool _44203 = _44173 == 0.0f;
                            float _44206 = abs(_44155.x);
                            precise float _44207 = _44172 * _44206;
                            bool _44208 = _44206 == 0.0f;
                            precise float _44211 = (-0.0f) - ((_44188 || _44189) ? 0.0f : _44187);
                            precise float _44213 = (-0.0f) - ((_44188 || _44194) ? 0.0f : _44193);
                            precise float _44215 = _44173 * _44192;
                            precise float _44218 = _44173 * _44197;
                            precise float _44221 = (-0.0f) - ((_44188 || _44199) ? 0.0f : _44198);
                            precise float _44223 = (-0.0f) - ((_44188 || _44208) ? 0.0f : _44207);
                            precise float _44225 = _44175 * _44186;
                            bool _44226 = _44175 == 0.0f;
                            precise float _44229 = (-0.0f) - ((_44203 || _44189) ? 0.0f : _44202);
                            precise float _44231 = _44175 * _44192;
                            precise float _44234 = _44052 + mad(_44178, _43969, _44211);
                            precise float _44235 = (-0.0f) - ((_44203 || _44194) ? 0.0f : _44215);
                            precise float _44237 = _44173 * _44206;
                            precise float _44240 = _44052 + mad(_44178, _43969, _44213);
                            precise float _44241 = _44175 * _44197;
                            precise float _44244 = (-0.0f) - ((_44203 || _44199) ? 0.0f : _44218);
                            precise float _44246 = _44052 + mad(_44178, _43969, _44221);
                            precise float _44247 = (-0.0f) - ((_44226 || _44189) ? 0.0f : _44225);
                            precise float _44249 = (-0.0f) - ((_44226 || _44194) ? 0.0f : _44231);
                            precise float _44251 = (-0.0f) - asfloat(heap_ByteAddressBuffer(_43769).Load<uint>((min(((_43807 < _43778) ? 276u : _43807), 2147483584u) >> 2u) * 4 + 0));
                            precise float _44252 = _44251 * _44234;
                            bool _44253 = _44251 == 0.0f;
                            bool _44254 = _44234 == 0.0f;
                            precise float _44257 = _44051 + mad(_44179, _43969, _44229);
                            precise float _44258 = _44234 * _44234;
                            precise float _44260 = _44175 * _44206;
                            precise float _44263 = (-0.0f) - ((_44203 || _44208) ? 0.0f : _44237);
                            precise float _44265 = _44051 + mad(_44179, _43969, _44235);
                            precise float _44266 = _44251 * _44240;
                            bool _44267 = _44240 == 0.0f;
                            precise float _44270 = _44240 * _44240;
                            precise float _44272 = _44052 + mad(_44178, _43969, _44223);
                            precise float _44273 = (-0.0f) - ((_44226 || _44199) ? 0.0f : _44241);
                            precise float _44275 = _44251 * _44246;
                            bool _44276 = _44246 == 0.0f;
                            precise float _44279 = _44051 + mad(_44179, _43969, _44244);
                            precise float _44280 = _44246 * _44246;
                            precise float _44282 = (-0.0f) - ((_44226 || _44208) ? 0.0f : _44260);
                            precise float _44284 = _44051 + mad(_44179, _43969, _44263);
                            precise float _44285 = _44251 * _44272;
                            bool _44286 = _44272 == 0.0f;
                            precise float _44289 = _44272 * _44272;
                            precise float _44291 = _44053 + mad(_44180, _43969, _44247);
                            precise float _44292 = (-0.0f) - asfloat(heap_ByteAddressBuffer(_43769).Load<uint>((min(((_43799 < _43778) ? 272u : _43799), 2147483584u) >> 2u) * 4 + 0));
                            precise float _44295 = _44053 + mad(_44180, _43969, _44249);
                            precise float _44298 = _44053 + mad(_44180, _43969, _44273);
                            precise float _44301 = (-0.0f) - asfloat(heap_ByteAddressBuffer(_43769).Load<uint>((min(((_43815 < _43778) ? 280u : _43815), 2147483584u) >> 2u) * 4 + 0));
                            float _44302 = mad(_44301, _44291, mad(_44292, _44257, (_44253 || _44254) ? 0.0f : _44252));
                            precise float _44304 = _44053 + mad(_44180, _43969, _44282);
                            float _44307 = mad(_44301, _44295, mad(_44292, _44265, (_44253 || _44267) ? 0.0f : _44266));
                            float _44309 = mad(_44301, _44298, mad(_44292, _44279, (_44253 || _44276) ? 0.0f : _44275));
                            float _44311 = mad(_44301, _44304, mad(_44292, _44284, (_44253 || _44286) ? 0.0f : _44285));
                            precise float _44313 = (-0.0f) - _44302;
                            precise float _44315 = (-0.0f) - _44307;
                            precise float _44317 = (-0.0f) - _44309;
                            precise float _44319 = (-0.0f) - _44311;
                            float _44332 = asfloat((_43850 && (_43855 && ((0u != _43905) && (sqrt(mad(_44313, _44302, mad(_44291, _44291, mad(_44257, _44257, _44254 ? 0.0f : _44258)))) < _44185)))) ? 1065353216u : 0u);
                            precise float _44333 = _43871 * _44332;
                            float _44337 = ((_43871 == 0.0f) || (_44332 == 0.0f)) ? 0.0f : _44333;
                            float _44347 = asfloat((_43850 && (_43855 && ((0u != _43912) && (sqrt(mad(_44315, _44307, mad(_44295, _44295, mad(_44265, _44265, _44267 ? 0.0f : _44270)))) < _44185)))) ? 1065353216u : 0u);
                            precise float _44348 = _43887 * _44347;
                            float _44352 = ((_43887 == 0.0f) || (_44347 == 0.0f)) ? 0.0f : _44348;
                            float _44357 = asfloat((_43850 && (_43855 && ((0u != _43917) && (sqrt(mad(_44317, _44309, mad(_44298, _44298, mad(_44279, _44279, _44276 ? 0.0f : _44280)))) < _44185)))) ? 1065353216u : 0u);
                            precise float _44359 = _43891 * _44357;
                            float _44363 = ((_43891 == 0.0f) || (_44357 == 0.0f)) ? 0.0f : _44359;
                            float _44364 = asfloat((_43850 && (_43855 && ((0u != _43910) && (sqrt(mad(_44319, _44311, mad(_44304, _44304, mad(_44284, _44284, _44286 ? 0.0f : _44289)))) < _44185)))) ? 1065353216u : 0u);
                            precise float _44366 = _43895 * _44364;
                            float _44370 = ((_43895 == 0.0f) || (_44364 == 0.0f)) ? 0.0f : _44366;
                            uint _44371 = asuint(_44370);
                            precise float _44372 = mad(_43891, _44357, _44337) + mad(_43895, _44364, _44352);
                            uint _47728;
                            uint _47729;
                            uint _47730;
                            uint _47731;
                            if (9.9999997473787516355514526367188e-05f < _44372)
                            {
                                precise float _44374 = 1.0f / _44372;
                                precise float _44375 = _44374 * _44337;
                                bool _44376 = _44374 == 0.0f;
                                float _44379 = (_44376 || (_44337 == 0.0f)) ? 0.0f : _44375;
                                precise float _44380 = _44374 * _44363;
                                float _44383 = (_44376 || (_44363 == 0.0f)) ? 0.0f : _44380;
                                precise float _44384 = _44374 * _44352;
                                float _44387 = (_44376 || (_44352 == 0.0f)) ? 0.0f : _44384;
                                precise float _44388 = _43925 * _44379;
                                bool _44390 = _44379 == 0.0f;
                                precise float _44393 = _43929 * _44379;
                                precise float _44399 = _44374 * _44370;
                                float _44402 = (_44376 || (_44370 == 0.0f)) ? 0.0f : _44399;
                                _47728 = asuint(mad(float(_43910 & 255u), _44402, mad(float(_43912 & 255u), _44387, mad(float(_43917 & 255u), _44383, ((_43925 == 0.0f) || _44390) ? 0.0f : _44388))));
                                _47729 = _44371;
                                _47730 = 0u;
                                _47731 = asuint(mad((_43920 == 0.0f) ? 0.0f : _43932, _44402, mad((_43923 == 0.0f) ? 0.0f : _43942, _44387, mad((_43908 == 0.0f) ? 0.0f : _43939, _44383, ((_43929 == 0.0f) || _44390) ? 0.0f : _44393))));
                            }
                            else
                            {
                                _47728 = 1065353216u;
                                _47729 = _44371;
                                _47730 = 4294967295u;
                                _47731 = _37788;
                            }
                            _44409 = _47728;
                            _44410 = _47729;
                            _44411 = _47730;
                            _44412 = _47731;
                        }
                        bool _44413 = 4294967295u == _44411;
                        precise float _44416 = 1.0f / abs(_43670);
                        precise float _44419 = (-0.0f) - _23837;
                        _44433 = _44409;
                        _44434 = (0u != (_44413 ? ((_44413 && (abs(asfloat(_44413 ? asuint(mad(_44419, asfloat(_44413 ? asuint(_44416) : _44410), 1.0f)) : _44410)) >= asfloat(_38069))) ? uint(_44413) : 0u) : 0u)) ? 4294967295u : 0u;
                        _44435 = asuint(_43925);
                        _44436 = _44412;
                    }
                    uint _44526;
                    uint _44527;
                    if (4294967295u == _44434)
                    {
                        precise float _44440 = 1.0f / abs(asfloat(_38044));
                        float _44441 = asfloat(_38048);
                        precise float _44442 = 0.25f * _44441;
                        bool _44443 = _44441 == 0.0f;
                        precise float _44445 = 1.0f / _23837;
                        float _44446 = asfloat(_37788);
                        precise float _44450 = 1.0f / abs(asfloat(_38045));
                        precise float _44452 = (-0.0f) - abs(_43670);
                        float _44454 = asfloat(_38010);
                        precise float _44458 = 1.0f / abs(asfloat(_38023));
                        bool _44461 = 0.02500000037252902984619140625f > abs(mad(_44452, _44440, 1.0f));
                        float _44462 = asfloat(_38019);
                        bool _44467 = 0.02500000037252902984619140625f > abs(mad(_44452, _44445, 1.0f));
                        bool _44470 = 0.02500000037252902984619140625f > abs(mad(_44452, _44450, 1.0f));
                        bool _44474 = 0.02500000037252902984619140625f > abs(mad(_44452, _44458, 1.0f));
                        uint _47726;
                        uint _47727;
                        if (_44461 ? false : (_44467 ? false : (_44470 ? false : (!_44474))))
                        {
                            _47726 = 0u;
                            _47727 = asuint(mad(0.25f, _44462, mad(0.25f, _44454, mad(0.25f, _44446, _44443 ? 0.0f : _44442))));
                        }
                        else
                        {
                            float _44481 = asfloat(_44467 ? 1065353216u : 0u);
                            float _44482 = asfloat(_44461 ? 1065353216u : 0u);
                            precise float _44483 = _44481 + _44482;
                            float _44484 = asfloat(_44474 ? 1065353216u : 0u);
                            float _44485 = asfloat(_44470 ? 1065353216u : 0u);
                            precise float _44486 = _44484 + _44485;
                            precise float _44487 = _44483 + _44486;
                            precise float _44488 = 1.0f / _44487;
                            precise float _44489 = _44488 * _44482;
                            bool _44490 = _44488 == 0.0f;
                            float _44493 = (_44490 || (_44482 == 0.0f)) ? 0.0f : _44489;
                            precise float _44494 = _44488 * _44481;
                            float _44497 = (_44490 || (_44481 == 0.0f)) ? 0.0f : _44494;
                            precise float _44498 = _44488 * _44485;
                            float _44501 = (_44490 || (_44485 == 0.0f)) ? 0.0f : _44498;
                            precise float _44502 = _44441 * _44493;
                            bool _44503 = _44493 == 0.0f;
                            float _44506 = asfloat(_38059);
                            precise float _44507 = _44506 * _44493;
                            precise float _44511 = _44488 * _44484;
                            float _44514 = (_44490 || (_44484 == 0.0f)) ? 0.0f : _44511;
                            _47726 = asuint(mad(asfloat(_38054), _44514, mad(asfloat(_38055), _44501, mad(asfloat(_38050), _44497, ((_44506 == 0.0f) || _44503) ? 0.0f : _44507))));
                            _47727 = asuint(mad(_44462, _44514, mad(_44454, _44501, mad(_44446, _44497, (_44443 || _44503) ? 0.0f : _44502))));
                        }
                        _44526 = _47726;
                        _44527 = _47727;
                    }
                    else
                    {
                        _44526 = _44433;
                        _44527 = _44436;
                    }
                    uint _44530 = (0.000244140625f <= asfloat(_44527)) ? _44527 : 0u;
                    float _44536 = asfloat(_44530);
                    uint _44551;
                    uint _44552;
                    uint _44553;
                    if (countbits(WaveActiveBallot(!(asfloat(WaveReadLaneAt(_44530, firstbitlow(WaveActiveBallot(true).x))) == _44536)).x) != 0u)
                    {
                        _44551 = 0u;
                        _44552 = 0u;
                        _44553 = 0u;
                    }
                    else
                    {
                        _44551 = _43607;
                        _44552 = uint((0u != _43608) && (0.0f == _44536));
                        _44553 = uint((0u != _43609) && (1.0f == _44536));
                    }
                    precise float _44556 = 0.5f + asfloat(_44526);
                    uint _44557 = uint(_44556);
                    heap_RWTexture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((_38758 >> 2u) * 4 + 0))), NULL_SLOT))[uint2(_23289, _23286)] = asfloat((((15u < _44557) ? 15u : _44557) << 8u) | uint(mad(255.0f, sqrt(_44536), 0.5f))).xxxx;
                    uint _44597 = asuint(heap_Texture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((_293 >> 2u) * 4 + 0))), NULL_SLOT)).Load(int3(uint2(_23288, _23287), 0u)).y);
                    precise float _44598 = _38891 - heap_Texture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((_279 >> 2u) * 4 + 0))), NULL_SLOT)).Load(int3(uint2(_23288, _23287), 0u)).x;
                    precise float _44602 = 1.0f / _44598;
                    uint _44603 = 1u & (_44597 >> 6u);
                    precise float _44607 = _38875 * _44602;
                    float _44610 = (_38902 || (_44602 == 0.0f)) ? 0.0f : _44607;
                    precise float _44613 = (-0.0f) - _44610;
                    float _44614 = ((1u == (3u & _44597)) || ((2u == (7u & _44597)) || (1u == _44603))) ? _44613 : _44610;
                    uint _44642;
                    uint _44643;
                    uint _44644;
                    if (_38002)
                    {
                        precise float _44616 = 1.0f / abs(_44614);
                        precise float _44617 = (-0.0f) - _23837;
                        float _44618 = mad(_44617, _44616, 1.0f);
                        bool _44621 = 0.0199999995529651641845703125f > abs(_44618);
                        _44642 = 0u;
                        _44643 = _44621 ? ((_44621 && ((_44621 ? ((_44621 ? ((_44621 && (0.0f > _44614)) ? 4294967295u : 0u) : 4294967295u) + uint(_44621 && (0.0f < _44614))) : 4294967295u) != (_44621 ? ((_44621 ? (_23272 ? 4294967295u : 0u) : asuint(_44618)) + uint(_44621 && (0.0f < _370))) : _371))) ? 4294967295u : 0u) : 4294967295u;
                        _44644 = _37788;
                    }
                    else
                    {
                        _44642 = _371;
                        _44643 = _44603;
                        _44644 = _44435;
                    }
                    uint _45376;
                    uint _45377;
                    uint _45378;
                    if (_38002)
                    {
                        _45376 = _44642;
                        _45377 = _44643;
                        _45378 = _44644;
                    }
                    else
                    {
                        uint _44661 = asuint(asfloat(table_lists.Load<uint>((_139 >> 2u) * 4 + 0)));
                        uint _44662 = min(_44661, NULL_SLOT);
                        uint _44671 = asuint(asfloat(view_shifts.Load<uint>((min((min(_44661, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                        uint _44672 = 68u + _44671;
                        float _44679 = asfloat(heap_ByteAddressBuffer(_44662).Load<uint>((min(((_44672 < _44671) ? 68u : _44672), 2147483584u) >> 2u) * 4 + 0));
                        uint _44680 = 72u + _44671;
                        float _44687 = asfloat(heap_ByteAddressBuffer(_44662).Load<uint>((min(((_44680 < _44671) ? 72u : _44680), 2147483584u) >> 2u) * 4 + 0));
                        uint _44688 = 76u + _44671;
                        float _44695 = asfloat(heap_ByteAddressBuffer(_44662).Load<uint>((min(((_44688 < _44671) ? 76u : _44688), 2147483584u) >> 2u) * 4 + 0));
                        uint _44696 = 80u + _44671;
                        float _44703 = asfloat(heap_ByteAddressBuffer(_44662).Load<uint>((min(((_44696 < _44671) ? 80u : _44696), 2147483584u) >> 2u) * 4 + 0));
                        uint _44711 = asuint(asfloat(table_lists.Load<uint>((min(((_105 >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                        uint _44712 = min(_44711, NULL_SLOT);
                        uint _44721 = asuint(asfloat(view_shifts.Load<uint>((min((min(_44711, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                        precise float _44736 = 0.5f + float(_23288);
                        precise float _44737 = 0.5f + float(_23287);
                        float4 _44738 = heap_Texture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((min((((_105 + 256u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0))), NULL_SLOT)).Load(int3(uint2(_23288, _23287), 0u));
                        precise float _44742 = 1.0f / _44687;
                        uint _44743 = 272u + _44721;
                        uint _44751 = 276u + _44721;
                        uint _44759 = 280u + _44721;
                        precise float _44767 = _44738.x + _44736;
                        precise float _44768 = _44738.y + _44737;
                        precise float _44769 = _44695 * _44767;
                        bool _44770 = _44695 == 0.0f;
                        float _44773 = (_44770 || (_44767 == 0.0f)) ? 0.0f : _44769;
                        precise float _44774 = _44703 * _44768;
                        bool _44775 = _44703 == 0.0f;
                        float _44778 = (_44775 || (_44768 == 0.0f)) ? 0.0f : _44774;
                        precise float _44779 = 1.0f / _44679;
                        float _44780 = mad(_44679, _44773, -0.5f);
                        float _44781 = mad(_44687, _44778, -0.5f);
                        float _44782 = mad(_44773, 2.0f, -1.0f);
                        float _44787 = frac(_44781);
                        float _44789 = (_44787 >= 1.0f) ? 0.999999940395355224609375f : _44787;
                        float _44790 = frac(_44780);
                        float _44792 = (_44790 >= 1.0f) ? 0.999999940395355224609375f : _44790;
                        precise float _44793 = 1.0f + floor(_44780);
                        precise float _44794 = 1.0f + floor(_44781);
                        precise float _44795 = 1.0f - _44789;
                        precise float _44796 = _44793 * _44779;
                        bool _44797 = _44793 == 0.0f;
                        precise float _44801 = _44794 * _44742;
                        bool _44802 = _44794 == 0.0f;
                        bool _44803 = _44742 == 0.0f;
                        precise float _44806 = 1.0f - _44792;
                        precise float _44807 = _44795 * _44792;
                        bool _44808 = _44795 == 0.0f;
                        bool _44809 = _44792 == 0.0f;
                        float _44811 = (_44808 || _44809) ? 0.0f : _44807;
                        float4 _44815 = heap_Texture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((min((((_105 + 160u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0))), NULL_SLOT)).GatherRed(_61, float2((_44797 || (_44779 == 0.0f)) ? 0.0f : _44796, (_44802 || _44803) ? 0.0f : _44801));
                        uint _44817 = asuint(_44815.x);
                        uint _44819 = asuint(_44815.y);
                        uint _44821 = asuint(_44815.z);
                        uint _44823 = asuint(_44815.w);
                        bool _44825 = abs(mad(_44778, 2.0f, -1.0f)) < 1.0f;
                        precise float _44826 = _44789 * _44792;
                        bool _44827 = _44789 == 0.0f;
                        float _44829 = (_44827 || _44809) ? 0.0f : _44826;
                        precise float _44830 = _44795 * _44806;
                        bool _44831 = _44806 == 0.0f;
                        float _44833 = (_44808 || _44831) ? 0.0f : _44830;
                        precise float _44835 = _44806 * _44789;
                        float _44837 = (_44831 || _44827) ? 0.0f : _44835;
                        bool _44839 = abs(_44782) < 1.0f;
                        float _44841 = float(_44823 & 255u);
                        float _44843 = float(_44821 & 255u);
                        float _44845 = float(_44817 & 255u);
                        float _44847 = float(_44819 & 255u);
                        uint _44849 = (_44821 >> 8u) & 15u;
                        precise float _44850 = 0.0039215688593685626983642578125f * _44841;
                        float _44852 = (_44841 == 0.0f) ? 0.0f : _44850;
                        uint _44854 = (_44817 >> 8u) & 15u;
                        uint _44856 = (_44819 >> 8u) & 15u;
                        precise float _44857 = 0.0039215688593685626983642578125f * _44843;
                        float _44859 = (_44843 == 0.0f) ? 0.0f : _44857;
                        uint _44861 = (_44823 >> 8u) & 15u;
                        precise float _44862 = 0.0039215688593685626983642578125f * _44845;
                        float _44864 = (_44845 == 0.0f) ? 0.0f : _44862;
                        precise float _44865 = 0.0039215688593685626983642578125f * _44847;
                        float _44867 = (_44847 == 0.0f) ? 0.0f : _44865;
                        float _44869 = float(_44849 & 255u);
                        precise float _44870 = _44859 * _44859;
                        float _44872 = (_44859 == 0.0f) ? 0.0f : _44870;
                        precise float _44875 = _44864 * _44864;
                        precise float _44882 = _44852 * _44852;
                        precise float _44885 = _44867 * _44867;
                        uint _45352;
                        uint _45353;
                        uint _45354;
                        uint _45355;
                        if (_44825 ? (!_44839) : true)
                        {
                            _45352 = 1065353216u;
                            _45353 = asuint(_44833);
                            _45354 = 4294967295u;
                            _45355 = _37788;
                        }
                        else
                        {
                            precise float _44902 = _44737 + _44737;
                            precise float _44903 = _44695 * _44793;
                            precise float _44906 = 1.0f - mad(_44703, _44768, _44778);
                            precise float _44907 = _38867 + _38867;
                            precise float _44908 = _44703 * _44794;
                            float _44913 = abs(_44614);
                            precise float _44914 = _44913 * _44907;
                            float _44918 = ((_44913 == 0.0f) || (_44907 == 0.0f)) ? 0.0f : _44914;
                            uint _44923 = asuint(asfloat(table_lists.Load<uint>((_169 >> 2u) * 4 + 0)));
                            bool _44925 = (_44923 >> 31u) != 0u;
                            uint _44928 = _44925 ? (_44923 << 4u) : 0u;
                            uint _44929 = min((_44925 ? HEAP_VIEW_SLOT : _44923), NULL_SLOT);
                            uint _44932 = min(_44928, 2147483584u) >> 2u;
                            float3 _44942 = asfloat(uint3(heap_ByteAddressBuffer(_44929).Load<uint>(_44932 * 4 + 0), heap_ByteAddressBuffer(_44929).Load<uint>((_44932 + 1u) * 4 + 0), heap_ByteAddressBuffer(_44929).Load<uint>((_44932 + 2u) * 4 + 0)));
                            uint _44948 = min((_44928 + 16u), 2147483584u) >> 2u;
                            float3 _44958 = asfloat(uint3(heap_ByteAddressBuffer(_44929).Load<uint>(_44948 * 4 + 0), heap_ByteAddressBuffer(_44929).Load<uint>((_44948 + 1u) * 4 + 0), heap_ByteAddressBuffer(_44929).Load<uint>((_44948 + 2u) * 4 + 0)));
                            uint _44964 = min((_44928 + 32u), 2147483584u) >> 2u;
                            float3 _44974 = asfloat(uint3(heap_ByteAddressBuffer(_44929).Load<uint>(_44964 * 4 + 0), heap_ByteAddressBuffer(_44929).Load<uint>((_44964 + 1u) * 4 + 0), heap_ByteAddressBuffer(_44929).Load<uint>((_44964 + 2u) * 4 + 0)));
                            uint _44980 = min((_44928 + 48u), 2147483584u) >> 2u;
                            float3 _44990 = asfloat(uint3(heap_ByteAddressBuffer(_44929).Load<uint>(_44980 * 4 + 0), heap_ByteAddressBuffer(_44929).Load<uint>((_44980 + 1u) * 4 + 0), heap_ByteAddressBuffer(_44929).Load<uint>((_44980 + 2u) * 4 + 0)));
                            float _44991 = _44990.x;
                            float _44992 = _44990.y;
                            float _44993 = _44990.z;
                            uint _44998 = asuint(asfloat(table_lists.Load<uint>((_139 >> 2u) * 4 + 0)));
                            uint _44999 = min(_44998, NULL_SLOT);
                            uint _45008 = asuint(asfloat(view_shifts.Load<uint>((min((min(_44998, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                            uint _45009 = 16u + _45008;
                            uint _45017 = 20u + _45008;
                            uint _45025 = 24u + _45008;
                            uint _45033 = 28u + _45008;
                            uint _45044 = 32u + _45008;
                            uint _45052 = 36u + _45008;
                            uint _45060 = 40u + _45008;
                            uint _45068 = 44u + _45008;
                            uint _45076 = 48u + _45008;
                            precise float _45084 = _44736 + _44736;
                            precise float _45085 = (-0.0f) - _44902;
                            float _45086 = mad(_45085, _44703, 1.0f);
                            float4 _45098 = heap_Texture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((min((((_105 + 224u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0))), NULL_SLOT)).GatherRed(_61, float2((_44770 || _44797) ? 0.0f : _44903, (_44775 || _44802) ? 0.0f : _44908));
                            float _45103 = mad(_45084, _44695, -1.0f);
                            precise float _45106 = _44918 * _44742;
                            float _45109 = ((_44918 == 0.0f) || _44803) ? 0.0f : _45106;
                            float _45115 = mad(_44958.x, _44782, mad(_44958.y, _44906, _44958.z));
                            float _45117 = mad(_44942.x, _44782, mad(_44942.y, _44906, _44942.z));
                            float _45118 = mad(asfloat(heap_ByteAddressBuffer(_44999).Load<uint>((min(((_45033 < _45008) ? 28u : _45033), 2147483584u) >> 2u) * 4 + 0)), _45103, mad(_45086, asfloat(heap_ByteAddressBuffer(_44999).Load<uint>((min(((_45044 < _45008) ? 32u : _45044), 2147483584u) >> 2u) * 4 + 0)), asfloat(heap_ByteAddressBuffer(_44999).Load<uint>((min(((_45052 < _45008) ? 36u : _45052), 2147483584u) >> 2u) * 4 + 0))));
                            float _45119 = mad(_44974.x, _44782, mad(_44974.y, _44906, _44974.z));
                            precise float _45121 = ((((1065353216u | _38070) & 2147483647u) == 0u) ? asfloat(1065353216u & _38070) : max(1.0f, asfloat(_38070))) * asfloat((_44825 && (_44839 && (0.0f > _44614))) ? 1077936128u : 1099956224u);
                            float _45122 = mad(asfloat(heap_ByteAddressBuffer(_44999).Load<uint>((min(((_45009 < _45008) ? 16u : _45009), 2147483584u) >> 2u) * 4 + 0)), _45103, mad(_45086, asfloat(heap_ByteAddressBuffer(_44999).Load<uint>((min(((_45017 < _45008) ? 20u : _45017), 2147483584u) >> 2u) * 4 + 0)), asfloat(heap_ByteAddressBuffer(_44999).Load<uint>((min(((_45025 < _45008) ? 24u : _45025), 2147483584u) >> 2u) * 4 + 0))));
                            float _45123 = mad(asfloat(heap_ByteAddressBuffer(_44999).Load<uint>((min(((_45060 < _45008) ? 40u : _45060), 2147483584u) >> 2u) * 4 + 0)), _45103, mad(_45086, asfloat(heap_ByteAddressBuffer(_44999).Load<uint>((min(((_45068 < _45008) ? 44u : _45068), 2147483584u) >> 2u) * 4 + 0)), asfloat(heap_ByteAddressBuffer(_44999).Load<uint>((min(((_45076 < _45008) ? 48u : _45076), 2147483584u) >> 2u) * 4 + 0))));
                            precise float _45124 = _45121 * _45109;
                            float _45128 = ((_45121 == 0.0f) || (_45109 == 0.0f)) ? 0.0f : _45124;
                            float _45129 = abs(_45098.z);
                            precise float _45130 = _45115 * _45129;
                            bool _45131 = _45115 == 0.0f;
                            bool _45132 = _45129 == 0.0f;
                            float _45135 = abs(_45098.y);
                            precise float _45136 = _45115 * _45135;
                            bool _45137 = _45135 == 0.0f;
                            float _45140 = abs(_45098.w);
                            precise float _45141 = _45115 * _45140;
                            bool _45142 = _45140 == 0.0f;
                            precise float _45145 = _45117 * _45140;
                            bool _45146 = _45117 == 0.0f;
                            precise float _45149 = _45119 * _45140;
                            bool _45150 = _45119 == 0.0f;
                            precise float _45153 = _45117 * _45129;
                            precise float _45156 = (-0.0f) - ((_45131 || _45132) ? 0.0f : _45130);
                            float _45158 = abs(_45098.x);
                            precise float _45159 = _45115 * _45158;
                            bool _45160 = _45158 == 0.0f;
                            precise float _45163 = _45117 * _45135;
                            precise float _45166 = (-0.0f) - ((_45131 || _45137) ? 0.0f : _45136);
                            precise float _45168 = (-0.0f) - ((_45131 || _45142) ? 0.0f : _45141);
                            precise float _45170 = _45119 * _45129;
                            precise float _45173 = _45119 * _45135;
                            precise float _45176 = (-0.0f) - ((_45131 || _45160) ? 0.0f : _45159);
                            precise float _45178 = (-0.0f) - ((_45146 || _45132) ? 0.0f : _45153);
                            precise float _45180 = _44992 + mad(_45118, _44913, _45156);
                            precise float _45181 = (-0.0f) - ((_45146 || _45137) ? 0.0f : _45163);
                            precise float _45183 = _45117 * _45158;
                            precise float _45186 = _44992 + mad(_45118, _44913, _45166);
                            precise float _45187 = (-0.0f) - ((_45146 || _45142) ? 0.0f : _45145);
                            precise float _45189 = _44992 + mad(_45118, _44913, _45168);
                            precise float _45190 = (-0.0f) - ((_45150 || _45132) ? 0.0f : _45170);
                            precise float _45192 = (-0.0f) - ((_45150 || _45137) ? 0.0f : _45173);
                            precise float _45194 = (-0.0f) - asfloat(heap_ByteAddressBuffer(_44712).Load<uint>((min(((_44751 < _44721) ? 276u : _44751), 2147483584u) >> 2u) * 4 + 0));
                            precise float _45195 = _45194 * _45180;
                            bool _45196 = _45194 == 0.0f;
                            bool _45197 = _45180 == 0.0f;
                            precise float _45200 = _44991 + mad(_45122, _44913, _45178);
                            precise float _45201 = _45180 * _45180;
                            precise float _45203 = _45119 * _45158;
                            precise float _45206 = (-0.0f) - ((_45146 || _45160) ? 0.0f : _45183);
                            precise float _45208 = _44991 + mad(_45122, _44913, _45181);
                            precise float _45209 = _45194 * _45186;
                            bool _45210 = _45186 == 0.0f;
                            precise float _45213 = _45186 * _45186;
                            precise float _45215 = _44992 + mad(_45118, _44913, _45176);
                            precise float _45216 = (-0.0f) - ((_45150 || _45142) ? 0.0f : _45149);
                            precise float _45218 = _45194 * _45189;
                            bool _45219 = _45189 == 0.0f;
                            precise float _45222 = _44991 + mad(_45122, _44913, _45187);
                            precise float _45223 = _45189 * _45189;
                            precise float _45225 = (-0.0f) - ((_45150 || _45160) ? 0.0f : _45203);
                            precise float _45227 = _44991 + mad(_45122, _44913, _45206);
                            precise float _45228 = _45194 * _45215;
                            bool _45229 = _45215 == 0.0f;
                            precise float _45232 = _44993 + mad(_45123, _44913, _45190);
                            precise float _45233 = (-0.0f) - asfloat(heap_ByteAddressBuffer(_44712).Load<uint>((min(((_44743 < _44721) ? 272u : _44743), 2147483584u) >> 2u) * 4 + 0));
                            precise float _45236 = _45215 * _45215;
                            precise float _45238 = _44993 + mad(_45123, _44913, _45192);
                            precise float _45241 = _44993 + mad(_45123, _44913, _45216);
                            precise float _45244 = (-0.0f) - asfloat(heap_ByteAddressBuffer(_44712).Load<uint>((min(((_44759 < _44721) ? 280u : _44759), 2147483584u) >> 2u) * 4 + 0));
                            float _45245 = mad(_45244, _45232, mad(_45233, _45200, (_45196 || _45197) ? 0.0f : _45195));
                            precise float _45247 = _44993 + mad(_45123, _44913, _45225);
                            float _45250 = mad(_45244, _45238, mad(_45233, _45208, (_45196 || _45210) ? 0.0f : _45209));
                            float _45252 = mad(_45244, _45241, mad(_45233, _45222, (_45196 || _45219) ? 0.0f : _45218));
                            float _45254 = mad(_45244, _45247, mad(_45233, _45227, (_45196 || _45229) ? 0.0f : _45228));
                            precise float _45256 = (-0.0f) - _45245;
                            precise float _45258 = (-0.0f) - _45250;
                            precise float _45260 = (-0.0f) - _45252;
                            precise float _45262 = (-0.0f) - _45254;
                            float _45280 = asfloat((_44825 && (_44839 && ((0u != _44856) && (sqrt(mad(_45258, _45250, mad(_45238, _45238, mad(_45208, _45208, _45210 ? 0.0f : _45213)))) < _45128)))) ? 1065353216u : 0u);
                            precise float _45281 = _44829 * _45280;
                            float _45285 = ((_44829 == 0.0f) || (_45280 == 0.0f)) ? 0.0f : _45281;
                            float _45290 = asfloat((_44825 && (_44839 && ((0u != _44849) && (sqrt(mad(_45256, _45245, mad(_45232, _45232, mad(_45200, _45200, _45197 ? 0.0f : _45201)))) < _45128)))) ? 1065353216u : 0u);
                            precise float _45291 = _44811 * _45290;
                            float _45295 = ((_44811 == 0.0f) || (_45290 == 0.0f)) ? 0.0f : _45291;
                            float _45300 = asfloat((_44825 && (_44839 && ((0u != _44861) && (sqrt(mad(_45260, _45252, mad(_45241, _45241, mad(_45222, _45222, _45219 ? 0.0f : _45223)))) < _45128)))) ? 1065353216u : 0u);
                            precise float _45301 = _44833 * _45300;
                            float _45305 = ((_44833 == 0.0f) || (_45300 == 0.0f)) ? 0.0f : _45301;
                            float _45307 = asfloat((_44825 && (_44839 && ((0u != _44854) && (sqrt(mad(_45262, _45254, mad(_45247, _45247, mad(_45227, _45227, _45229 ? 0.0f : _45236)))) < _45128)))) ? 1065353216u : 0u);
                            precise float _45309 = _44837 * _45307;
                            float _45313 = ((_44837 == 0.0f) || (_45307 == 0.0f)) ? 0.0f : _45309;
                            uint _45314 = asuint(_45313);
                            precise float _45315 = mad(_44833, _45300, _45295) + mad(_44837, _45307, _45285);
                            uint _47722;
                            uint _47723;
                            uint _47724;
                            uint _47725;
                            if (9.9999997473787516355514526367188e-05f < _45315)
                            {
                                precise float _45317 = 1.0f / _45315;
                                precise float _45318 = _45317 * _45295;
                                bool _45319 = _45317 == 0.0f;
                                float _45322 = (_45319 || (_45295 == 0.0f)) ? 0.0f : _45318;
                                precise float _45323 = _45317 * _45305;
                                float _45326 = (_45319 || (_45305 == 0.0f)) ? 0.0f : _45323;
                                precise float _45327 = _45317 * _45285;
                                float _45330 = (_45319 || (_45285 == 0.0f)) ? 0.0f : _45327;
                                precise float _45331 = _44869 * _45322;
                                bool _45333 = _45322 == 0.0f;
                                precise float _45336 = _44872 * _45322;
                                precise float _45342 = _45317 * _45313;
                                float _45345 = (_45319 || (_45313 == 0.0f)) ? 0.0f : _45342;
                                _47722 = asuint(mad(float(_44854 & 255u), _45345, mad(float(_44856 & 255u), _45330, mad(float(_44861 & 255u), _45326, ((_44869 == 0.0f) || _45333) ? 0.0f : _45331))));
                                _47723 = _45314;
                                _47724 = 0u;
                                _47725 = asuint(mad((_44864 == 0.0f) ? 0.0f : _44875, _45345, mad((_44867 == 0.0f) ? 0.0f : _44885, _45330, mad((_44852 == 0.0f) ? 0.0f : _44882, _45326, ((_44872 == 0.0f) || _45333) ? 0.0f : _45336))));
                            }
                            else
                            {
                                _47722 = 1065353216u;
                                _47723 = _45314;
                                _47724 = 4294967295u;
                                _47725 = _37788;
                            }
                            _45352 = _47722;
                            _45353 = _47723;
                            _45354 = _47724;
                            _45355 = _47725;
                        }
                        bool _45356 = 4294967295u == _45354;
                        precise float _45359 = 1.0f / abs(_44614);
                        precise float _45362 = (-0.0f) - _23837;
                        _45376 = _45352;
                        _45377 = (0u != (_45356 ? ((_45356 && (abs(asfloat(_45356 ? asuint(mad(_45362, asfloat(_45356 ? asuint(_45359) : _45353), 1.0f)) : _45353)) >= asfloat(_38069))) ? uint(_45356) : 0u) : 0u)) ? 4294967295u : 0u;
                        _45378 = _45355;
                    }
                    uint _45468;
                    uint _45469;
                    if (4294967295u == _45377)
                    {
                        precise float _45380 = 1.0f / _23837;
                        float _45381 = asfloat(_38048);
                        precise float _45382 = 0.25f * _45381;
                        bool _45383 = _45381 == 0.0f;
                        precise float _45387 = 1.0f / abs(asfloat(_38044));
                        float _45388 = asfloat(_37788);
                        precise float _45392 = 1.0f / abs(asfloat(_38045));
                        precise float _45394 = (-0.0f) - abs(_44614);
                        float _45396 = asfloat(_38010);
                        precise float _45400 = 1.0f / abs(asfloat(_38023));
                        bool _45403 = 0.02500000037252902984619140625f > abs(mad(_45394, _45380, 1.0f));
                        float _45404 = asfloat(_38019);
                        bool _45409 = 0.02500000037252902984619140625f > abs(mad(_45394, _45387, 1.0f));
                        bool _45412 = 0.02500000037252902984619140625f > abs(mad(_45394, _45392, 1.0f));
                        bool _45416 = 0.02500000037252902984619140625f > abs(mad(_45394, _45400, 1.0f));
                        uint _47720;
                        uint _47721;
                        if (_45403 ? false : (_45409 ? false : (_45412 ? false : (!_45416))))
                        {
                            _47720 = 0u;
                            _47721 = asuint(mad(0.25f, _45404, mad(0.25f, _45396, mad(0.25f, _45388, _45383 ? 0.0f : _45382))));
                        }
                        else
                        {
                            float _45423 = asfloat(_45403 ? 1065353216u : 0u);
                            float _45424 = asfloat(_45409 ? 1065353216u : 0u);
                            precise float _45425 = _45423 + _45424;
                            float _45426 = asfloat(_45416 ? 1065353216u : 0u);
                            float _45427 = asfloat(_45412 ? 1065353216u : 0u);
                            precise float _45428 = _45426 + _45427;
                            precise float _45429 = _45425 + _45428;
                            precise float _45430 = 1.0f / _45429;
                            precise float _45431 = _45430 * _45424;
                            bool _45432 = _45430 == 0.0f;
                            float _45435 = (_45432 || (_45424 == 0.0f)) ? 0.0f : _45431;
                            precise float _45436 = _45430 * _45423;
                            float _45439 = (_45432 || (_45423 == 0.0f)) ? 0.0f : _45436;
                            precise float _45440 = _45430 * _45427;
                            float _45443 = (_45432 || (_45427 == 0.0f)) ? 0.0f : _45440;
                            precise float _45444 = _45430 * _45426;
                            float _45447 = (_45432 || (_45426 == 0.0f)) ? 0.0f : _45444;
                            precise float _45448 = _45381 * _45435;
                            bool _45449 = _45435 == 0.0f;
                            float _45452 = asfloat(_38059);
                            precise float _45453 = _45452 * _45435;
                            _47720 = asuint(mad(asfloat(_38054), _45447, mad(asfloat(_38055), _45443, mad(asfloat(_38050), _45439, ((_45452 == 0.0f) || _45449) ? 0.0f : _45453))));
                            _47721 = asuint(mad(_45404, _45447, mad(_45396, _45443, mad(_45388, _45439, (_45383 || _45449) ? 0.0f : _45448))));
                        }
                        _45468 = _47720;
                        _45469 = _47721;
                    }
                    else
                    {
                        _45468 = _45376;
                        _45469 = _45378;
                    }
                    uint _45472 = (0.000244140625f <= asfloat(_45469)) ? _45469 : 0u;
                    float _45478 = asfloat(_45472);
                    uint _45493;
                    uint _45494;
                    uint _45495;
                    if (countbits(WaveActiveBallot(!(asfloat(WaveReadLaneAt(_45472, firstbitlow(WaveActiveBallot(true).x))) == _45478)).x) != 0u)
                    {
                        _45493 = 0u;
                        _45494 = 0u;
                        _45495 = 0u;
                    }
                    else
                    {
                        _45493 = _44551;
                        _45494 = ((0u != _44552) && (0.0f == _45478)) ? 128u : 0u;
                        _45495 = ((0u != _44553) && (1.0f == _45478)) ? 32u : 0u;
                    }
                    precise float _45498 = 0.5f + asfloat(_45468);
                    uint _45499 = uint(_45498);
                    heap_RWTexture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((_38758 >> 2u) * 4 + 0))), NULL_SLOT))[uint2(_23288, _23287)] = asfloat((((15u < _45499) ? 15u : _45499) << 8u) | uint(mad(255.0f, sqrt(_45478), 0.5f))).xxxx;
                    uint _45534;
                    if (_38002)
                    {
                        _45534 = 0u;
                    }
                    else
                    {
                        bool _45521 = !(!(0.0f <= _37818));
                        uint _47719;
                        if (countbits(WaveActiveBallot(_45521).x) != 0u)
                        {
                            _47719 = (((countbits(WaveActiveBallot(_37794 ? false : _45521).x) != 0u) ? 0u : 1u) != 0u) ? 16u : 0u;
                        }
                        else
                        {
                            _47719 = 0u;
                        }
                        _45534 = _47719;
                    }
                    float _45556 = asfloat(_38814);
                    precise float _45557 = 0.02083333395421504974365234375f * _45556;
                    heap_RWTexture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((_114 >> 2u) * 4 + 0))), NULL_SLOT))[uint2(_131, _134)] = asfloat(((_45494 | (_38002 ? 2u : 0u)) | _45495) | _45534).xxxx;
                    bool _45564 = _45493 != 0u;
                    float _45567 = asfloat(_45564 ? 0u : asuint((_45556 == 0.0f) ? 0.0f : _45557));
                    heap_RWTexture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((min((((_105 + 288u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0))), NULL_SLOT))[uint2(_131, _134)] = float4(_45567, asfloat(_45564 ? 0u : 1065353216u), _45567, _45567);
                }
                _48954 = _48953;
            }
            _47481 = _48954;
        }
        else
        {
            _47481 = _48937;
        }
        if (_47481)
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
