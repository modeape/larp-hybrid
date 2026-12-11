// 9ad3577822ed8af2, compute: RTShadowTrace32TemporalHQ_OneOver4RPP.
//
// The layer's translation of the console program, its walks left in, turned into HLSL
// (bindings restored as the translation makes them), with these changes, each marked where it is:
// - each walk of the console's ray-tracing structure (`// site N`) is a host ray query of the structure view
//   the walk reads (9ad3577822ed8af2.compute.views); the root load before it (header +48) is the constant 1, so the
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
// | 0 | near | 0x1d08 | 0x2b80 | scene0 | const | _3695 (v47) | asfloat(1166016512u) | 65535u > v42 (0x2aa4) | _7091 v38 BaryI _7092 v39 BaryJ _7093 v42 count _7094 v43 Hit _7095 v44 Instance _7096 v46 CommittedTOrEntry _7097 v48 HitKind _7098 scratch _7099 scratch _7100 scratch | Contribution, Base, Geometry |
// | 1 | near | 0x2d60 | 0x3ba8 | scene0 | const | _3695 (v47) | asfloat(1166016512u) | 65535u > v42 (0x3ad4) | _10596 v38 BaryI _10597 v39 BaryJ _10598 v42 count _10599 v43 Hit _10600 v44 Instance _10601 v49 CommittedTOrEntry _10602 scratch _10603 scratch _10604 scratch _10605 scratch _10606 scratch | none |
// | 2 | far | 0x3ca0 | 0x4b70 | scene1 | _10637 (v34) | _3719 (v40) | asfloat(1166016512u) | 65535u > v42 (0x4a9c) | _40180 v38 BaryI _40182 v39 BaryJ _40184 v42 count _40186 v43 Hit _40188 v44 Instance _40190 v46 CommittedTOrEntry _40192 scratch _40194 scratch _40196 scratch _40198 scratch | Contribution, Base, Geometry, Base, Primitive |
// | 3 | near | 0x91f0 | 0xa078 | scene0 | const | _22159 (v37) | asfloat(1166016512u) | 65535u > v32 (0x9f94) | _25513 v28 BaryJ _25514 v29 BaryI _25515 v32 count _25516 v33 Hit _25517 v34 Instance _25518 v36 CommittedTOrEntry _25519 v38 HitKind _25520 scratch _25521 scratch | Contribution, Base, Geometry |
// | 4 | near | 0xa258 | 0xb0b8 | scene0 | const | _22159 (v37) | asfloat(1166016512u) | 65535u > v32 (0xafe4) | _29138 v28 BaryJ _29139 v29 BaryI _29140 v32 count _29141 v33 Hit _29142 v34 Instance _29143 v40 CommittedTOrEntry _29144 scratch _29145 scratch _29146 scratch _29147 scratch | none |
// | 5 | far | 0xb1b0 | 0xc090 | scene1 | _29175 (v24) | _22191 (v30) | asfloat(1166016512u) | 65535u > v32 (0xbfbc) | _39630 v28 BaryJ _39632 v29 BaryI _39634 v32 count _39636 v33 Hit _39638 v34 Instance _39640 v36 CommittedTOrEntry _39642 scratch _39644 scratch _39646 scratch | Contribution, Base, Geometry, Base, Primitive |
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
static bool _39349;

static const uint _71[56] = { 0u, 0u, 1u, 1u, 0u, 1u, 1u, 0u, 3212902400u, 3214868480u, 3214868480u, 3214868480u, 3214868480u, 3214868480u, 3214868480u, 3214868480u, 3214868480u, 3214868480u, 3214868480u, 3214868480u, 3214868480u, 3214868480u, 3214868480u, 3214868480u, 3214868480u, 3214868480u, 3214868480u, 3214868480u, 3214868480u, 3214868480u, 3214868480u, 3214868480u, 3214868480u, 3214868480u, 3214868480u, 3214868480u, 3214868480u, 3214868480u, 3214868480u, 3214868480u, 3214868480u, 3214868480u, 3214868480u, 3214868480u, 3214868480u, 3214868480u, 3214868480u, 3214868480u, 3214868480u, 3214868480u, 3214868480u, 3214868480u, 3214868480u, 3214868480u, 3214868480u, 3214868480u };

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

// The host top levels of the structure views (9ad3577822ed8af2.compute.views).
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

// The candidate body of site 0 (console C 0x2764 .. J 0x2964): the walk's, as the translation has it,
// with what it reads of the walk from the query (header). Arguments: a0 _3662, a1 _1913, a2 _3656, a3 _1915, a4 _3657, a5 _164, a6 _1925, a7 _3658, a8 _64.
bool site0_commits(float cand_t, uint cand_instance_id, uint cand_contribution, uint cand_geometry, uint a0, float a1, uint a2, float a3, uint a4, uint a5, float a6, uint a7, SamplerState a8)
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
    uint b4 = (16383u & asuint(asfloat(b2))) + b3;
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

// The candidate body of site 1 (console C 0x3798 .. J 0x39a4): the walk's, as the translation has it,
// with what it reads of the walk from the query (header). Arguments: a0 _3662, a1 _1913, a2 _7338, a3 _1915, a4 _7299, a5 _164, a6 _1925, a7 _7296, a8 _64.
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
    uint b4 = (16383u & asuint(asfloat(b2))) + b3;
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
        float b18 = mad(cand_t, a1, a2);
        uint b19 = asuint(asfloat(cand_instance_id));
        float b20 = mad(cand_t, a3, a4);
        uint b21 = ((b19 >> 10u) & 8191u) * 68u;
        uint b22 = b21 + 60u;
        uint b23 = b21 + 48u;
        uint b24 = asuint(asfloat(table_lists.Load<uint>((min((((a5 + 32u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
        uint b25 = min(b24, NULL_SLOT);
        uint b26 = asuint(asfloat(view_shifts.Load<uint>((min((min(b24, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
        uint b27 = b22 + b26;
        uint b28 = b23 + b26;
        float b29 = mad(cand_t, a6, a7);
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

// The candidate body of site 2 (console C 0x4758 .. J 0x496c): the walk's, as the translation has it,
// with what it reads of the walk from the query (header). Arguments: a0 _3662, a1 _1913, a2 _3656, a3 _1915, a4 _3657, a5 _164, a6 _1925, a7 _3658, a8 _64.
bool site2_commits(float cand_t, uint cand_instance_id, uint cand_contribution, uint cand_geometry, uint a0, float a1, uint a2, float a3, uint a4, uint a5, float a6, uint a7, SamplerState a8)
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
    uint b4 = (16383u & asuint(asfloat(b2))) + b3;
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

// The candidate body of site 3 (console C 0x9c54 .. J 0x9e54): the walk's, as the translation has it,
// with what it reads of the walk from the query (header). Arguments: a0 _22135, a1 _20458, a2 _22129, a3 _20460, a4 _22130, a5 _164, a6 _20470, a7 _22131, a8 _64.
bool site3_commits(float cand_t, uint cand_instance_id, uint cand_contribution, uint cand_geometry, uint a0, float a1, uint a2, float a3, uint a4, uint a5, float a6, uint a7, SamplerState a8)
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

// The candidate body of site 4 (console C 0xacb0 .. J 0xaeb4): the walk's, as the translation has it,
// with what it reads of the walk from the query (header). Arguments: a0 _22135, a1 _20458, a2 _25757, a3 _20460, a4 _25718, a5 _164, a6 _20470, a7 _25715, a8 _64.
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
        float b18 = mad(cand_t, a1, a2);
        uint b19 = asuint(asfloat(cand_instance_id));
        float b20 = mad(cand_t, a3, a4);
        uint b21 = ((b19 >> 10u) & 8191u) * 68u;
        uint b22 = b21 + 60u;
        uint b23 = b21 + 48u;
        uint b24 = asuint(asfloat(table_lists.Load<uint>((min((((a5 + 32u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
        uint b25 = min(b24, NULL_SLOT);
        uint b26 = asuint(asfloat(view_shifts.Load<uint>((min((min(b24, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
        uint b27 = b22 + b26;
        uint b28 = b23 + b26;
        float b29 = mad(cand_t, a6, a7);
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

// The candidate body of site 5 (console C 0xbc78 .. J 0xbe8c): the walk's, as the translation has it,
// with what it reads of the walk from the query (header). Arguments: a0 _22135, a1 _20458, a2 _22129, a3 _20460, a4 _22130, a5 _164, a6 _20470, a7 _22131, a8 _64.
bool site5_commits(float cand_t, uint cand_instance_id, uint cand_contribution, uint cand_geometry, uint a0, float a1, uint a2, float a3, uint a4, uint a5, float a6, uint a7, SamplerState a8)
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
    uint _231 = ((3u & _228) << 3u) + 60640u;
    uint _234 = (_231 - 60640u) >> 2u;
    uint _240 = _71[(_234 > 55u) ? 55u : _234];
    uint _243 = ((_231 + 4u) - 60640u) >> 2u;
    uint _247 = _71[(_243 > 55u) ? 55u : _243];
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
    uint _272 = _269.z;
    uint _273 = _269.w;
    if (!((0.0f > _255) || ((1.0f <= _255) || ((0.0f > _256) || (1.0f <= _256)))))
    {
        uint _278 = min((((_104 + 192u) >> 5u) << 2u), 2147483584u);
        uint _292 = min((((_164 + 800u) >> 5u) << 2u), 2147483584u);
        uint _305 = asuint(asfloat(table_lists.Load<uint>((_139 >> 2u) * 4 + 0)));
        uint _306 = min(_305, NULL_SLOT);
        uint _315 = asuint(asfloat(view_shifts.Load<uint>((min((min(_305, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
        uint _316 = 4u + _315;
        float _323 = asfloat(heap_ByteAddressBuffer(_306).Load<uint>((min(((_316 < _315) ? 4u : _316), 2147483584u) >> 2u) * 4 + 0));
        uint _324 = 8u + _315;
        float _331 = asfloat(heap_ByteAddressBuffer(_306).Load<uint>((min(((_324 < _315) ? 8u : _324), 2147483584u) >> 2u) * 4 + 0));
        uint _332 = 12u + _315;
        float4 _341 = heap_Texture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((_278 >> 2u) * 4 + 0))), NULL_SLOT)).Load(int3(uint2(_248, _249), 0u));
        float _343 = _341.x;
        uint _347 = asuint(heap_Texture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((_292 >> 2u) * 4 + 0))), NULL_SLOT)).Load(int3(uint2(_248, _249), 0u)).y);
        precise float _348 = asfloat(heap_ByteAddressBuffer(_306).Load<uint>((min(((_332 < _315) ? 12u : _332), 2147483584u) >> 2u) * 4 + 0)) + 1.0f;
        precise float _350 = _348 - _343;
        precise float _356 = 1.0f / _350;
        precise float _361 = _331 * _356;
        bool _362 = _331 == 0.0f;
        float _365 = (_362 || (_356 == 0.0f)) ? 0.0f : _361;
        precise float _368 = (-0.0f) - _365;
        float _370 = ((1u == (3u & _347)) || ((2u == (7u & _347)) || (1u == (1u & (_347 >> 6u))))) ? _368 : _365;
        uint _371 = asuint(_370);
        bool _372 = 0.0f == _343;
        uint _19099;
        uint _19100;
        bool _39336;
        bool _40727;
        if (_372)
        {
            uint _378 = min(asuint(asfloat(table_lists.Load<uint>((_278 >> 2u) * 4 + 0))), NULL_SLOT);
            uint _381 = 4294967294u & _248;
            uint _383 = 1u | _248;
            uint _384 = 4294967294u & _249;
            uint _385 = 1u | _249;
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
                _430 = asuint(_348);
            }
            uint _40109;
            uint _40111;
            bool _40726;
            bool _40746;
            if (_418)
            {
                _40109 = 0u;
                _40111 = 0u;
                _40726 = false;
                _40746 = true;
            }
            else
            {
                uint _455 = asuint(asfloat(table_lists.Load<uint>((_169 >> 2u) * 4 + 0)));
                bool _457 = (_455 >> 31u) != 0u;
                uint _461 = min((_457 ? HEAP_VIEW_SLOT : _455), NULL_SLOT);
                float _468 = asfloat(heap_ByteAddressBuffer(_461).Load<uint>((min(((_457 ? (_455 << 4u) : 0u) + 208u), 2147483584u) >> 2u) * 4 + 0));
                uint _475 = ((3u & (4294967295u + _228)) << 3u) + 60640u;
                uint _476 = ((3u & (2u + _228)) << 3u) + 60640u;
                uint _477 = ((3u & (1u + _228)) << 3u) + 60640u;
                uint _484 = asuint(heap_Texture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((_292 >> 2u) * 4 + 0))), NULL_SLOT)).Load(int3(uint2(_415, _416), 0u)).y);
                uint _486 = (_477 - 60640u) >> 2u;
                uint _490 = _71[(_486 > 55u) ? 55u : _486];
                uint _493 = ((_477 + 4u) - 60640u) >> 2u;
                uint _497 = _71[(_493 > 55u) ? 55u : _493];
                uint _499 = (_476 - 60640u) >> 2u;
                uint _503 = _71[(_499 > 55u) ? 55u : _499];
                uint _506 = ((_476 + 4u) - 60640u) >> 2u;
                uint _510 = _71[(_506 > 55u) ? 55u : _506];
                uint _512 = (_475 - 60640u) >> 2u;
                uint _516 = _71[(_512 > 55u) ? 55u : _512];
                uint _519 = ((_475 + 4u) - 60640u) >> 2u;
                uint _523 = _71[(_519 > 55u) ? 55u : _519];
                precise float _525 = asfloat(_430) - heap_Texture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((_278 >> 2u) * 4 + 0))), NULL_SLOT)).Load(int3(uint2(_415, _416), 0u)).x;
                precise float _530 = 1.0f / _525;
                float _534 = float(_416);
                float _535 = float(_415);
                precise float _538 = 0.5f + _534;
                precise float _539 = _331 * _530;
                float _542 = (_362 || (_530 == 0.0f)) ? 0.0f : _539;
                uint _543 = _516 + _157;
                precise float _544 = _223 * _538;
                float _548 = ((_223 == 0.0f) || (_538 == 0.0f)) ? 0.0f : _544;
                precise float _551 = (-0.0f) - _542;
                float _552 = ((1u == (3u & _484)) || ((2u == (7u & _484)) || (1u == (1u & (_484 >> 6u))))) ? _551 : _542;
                uint _553 = asuint(_552);
                precise float _554 = 0.5f + _535;
                uint _555 = _510 + _158;
                uint _556 = _503 + _157;
                uint _557 = _497 + _158;
                float _558 = abs(_552);
                precise float _559 = _558 + _558;
                precise float _560 = _214 * _554;
                float _564 = ((_214 == 0.0f) || (_554 == 0.0f)) ? 0.0f : _560;
                uint _565 = _523 + _158;
                bool _567 = 0.0f > _552;
                uint _568 = _490 + _157;
                precise float _569 = _468 * _559;
                bool _571 = _559 == 0.0f;
                float _573 = ((_468 == 0.0f) || _571) ? 0.0f : _569;
                uint _574 = 2147483647u & _553;
                uint _951;
                if (_567)
                {
                    float4 _589 = heap_Texture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((min((((_104 + 256u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0))), NULL_SLOT)).Load(int3(uint2(_415, _416), 0u));
                    float _593 = mad(_223, _589.y, _548);
                    uint _594 = asuint(_593);
                    float _595 = mad(_214, _589.x, _564);
                    uint _596 = asuint(_595);
                    float _600 = mad(_595, 2.0f, -1.0f);
                    bool _602 = abs(mad(_593, 2.0f, -1.0f)) < 1.0f;
                    bool _604 = abs(_600) < 1.0f;
                    precise float _605 = _593 + _593;
                    uint _944;
                    if (_602 ? (!_604) : true)
                    {
                        _944 = 0u;
                    }
                    else
                    {
                        uint _616 = asuint(asfloat(table_lists.Load<uint>((min(((_104 >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                        uint _617 = min(_616, NULL_SLOT);
                        uint _626 = asuint(asfloat(view_shifts.Load<uint>((min((min(_616, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                        precise float _640 = 1.0f - _605;
                        float _641 = mad(_548, -2.0f, 1.0f);
                        uint _645 = WaveGetLaneIndex() & 4294967292u;
                        float _655 = asfloat(QuadReadLaneAt(_596, 0u));
                        float _656 = asfloat(QuadReadLaneAt(_594, 0u));
                        precise float _661 = asfloat(QuadReadLaneAt(_596, 1u)) - _655;
                        precise float _662 = asfloat(QuadReadLaneAt(_596, 2u)) - _655;
                        precise float _663 = asfloat(QuadReadLaneAt(_594, 1u)) - _656;
                        precise float _664 = asfloat(QuadReadLaneAt(_594, 2u)) - _656;
                        uint _677 = asuint(asfloat(table_lists.Load<uint>((_169 >> 2u) * 4 + 0)));
                        bool _679 = (_677 >> 31u) != 0u;
                        uint _682 = _679 ? (_677 << 4u) : 0u;
                        uint _683 = min((_679 ? HEAP_VIEW_SLOT : _677), NULL_SLOT);
                        uint _686 = min(_682, 2147483584u) >> 2u;
                        float3 _697 = asfloat(uint3(heap_ByteAddressBuffer(_683).Load<uint>(_686 * 4 + 0), heap_ByteAddressBuffer(_683).Load<uint>((_686 + 1u) * 4 + 0), heap_ByteAddressBuffer(_683).Load<uint>((_686 + 2u) * 4 + 0)));
                        uint _704 = min((_682 + 16u), 2147483584u) >> 2u;
                        float3 _714 = asfloat(uint3(heap_ByteAddressBuffer(_683).Load<uint>(_704 * 4 + 0), heap_ByteAddressBuffer(_683).Load<uint>((_704 + 1u) * 4 + 0), heap_ByteAddressBuffer(_683).Load<uint>((_704 + 2u) * 4 + 0)));
                        uint _721 = min((_682 + 32u), 2147483584u) >> 2u;
                        float3 _731 = asfloat(uint3(heap_ByteAddressBuffer(_683).Load<uint>(_721 * 4 + 0), heap_ByteAddressBuffer(_683).Load<uint>((_721 + 1u) * 4 + 0), heap_ByteAddressBuffer(_683).Load<uint>((_721 + 2u) * 4 + 0)));
                        uint _738 = min((_682 + 48u), 2147483584u) >> 2u;
                        float3 _748 = asfloat(uint3(heap_ByteAddressBuffer(_683).Load<uint>(_738 * 4 + 0), heap_ByteAddressBuffer(_683).Load<uint>((_738 + 1u) * 4 + 0), heap_ByteAddressBuffer(_683).Load<uint>((_738 + 2u) * 4 + 0)));
                        uint _756 = asuint(asfloat(table_lists.Load<uint>((_139 >> 2u) * 4 + 0)));
                        uint _757 = min(_756, NULL_SLOT);
                        uint _766 = asuint(asfloat(view_shifts.Load<uint>((min((min(_756, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                        uint _767 = 16u + _766;
                        uint _775 = 20u + _766;
                        uint _784 = 24u + _766;
                        uint _793 = 28u + _766;
                        uint _802 = 32u + _766;
                        uint _810 = 36u + _766;
                        uint _819 = 40u + _766;
                        uint _828 = 44u + _766;
                        uint _837 = 48u + _766;
                        float _845 = mad(_564, 2.0f, -1.0f);
                        float _851 = mad(_714.x, _600, mad(_714.y, _640, _714.z));
                        uint _852 = 272u + _626;
                        uint _861 = 276u + _626;
                        float _869 = asfloat(heap_ByteAddressBuffer(_617).Load<uint>((min(((_861 < _626) ? 276u : _861), 2147483584u) >> 2u) * 4 + 0));
                        uint _870 = 280u + _626;
                        float _879 = mad(_697.x, _600, mad(_697.y, _640, _697.z));
                        float _883 = mad(_731.x, _600, mad(_731.y, _640, _731.z));
                        float _885 = abs(heap_Texture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((min((((_104 + 224u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0))), NULL_SLOT)).SampleGrad(_61, float2(_595, _593), float2(_661, _663), float2(_662, _664)).x);
                        precise float _886 = _851 * _885;
                        bool _888 = _885 == 0.0f;
                        precise float _891 = _879 * _885;
                        precise float _895 = _883 * _885;
                        float _899 = asfloat(_574);
                        precise float _900 = (-0.0f) - (((_851 == 0.0f) || _888) ? 0.0f : _886);
                        precise float _902 = (-0.0f) - (((_879 == 0.0f) || _888) ? 0.0f : _891);
                        precise float _904 = (-0.0f) - (((_883 == 0.0f) || _888) ? 0.0f : _895);
                        precise float _906 = _748.y + mad(mad(asfloat(heap_ByteAddressBuffer(_757).Load<uint>((min(((_793 < _766) ? 28u : _793), 2147483584u) >> 2u) * 4 + 0)), _845, mad(_641, asfloat(heap_ByteAddressBuffer(_757).Load<uint>((min(((_802 < _766) ? 32u : _802), 2147483584u) >> 2u) * 4 + 0)), asfloat(heap_ByteAddressBuffer(_757).Load<uint>((min(((_810 < _766) ? 36u : _810), 2147483584u) >> 2u) * 4 + 0)))), _899, _900);
                        precise float _907 = _748.x + mad(mad(asfloat(heap_ByteAddressBuffer(_757).Load<uint>((min(((_767 < _766) ? 16u : _767), 2147483584u) >> 2u) * 4 + 0)), _845, mad(_641, asfloat(heap_ByteAddressBuffer(_757).Load<uint>((min(((_775 < _766) ? 20u : _775), 2147483584u) >> 2u) * 4 + 0)), asfloat(heap_ByteAddressBuffer(_757).Load<uint>((min(((_784 < _766) ? 24u : _784), 2147483584u) >> 2u) * 4 + 0)))), _899, _902);
                        precise float _908 = _748.z + mad(mad(asfloat(heap_ByteAddressBuffer(_757).Load<uint>((min(((_819 < _766) ? 40u : _819), 2147483584u) >> 2u) * 4 + 0)), _845, mad(_641, asfloat(heap_ByteAddressBuffer(_757).Load<uint>((min(((_828 < _766) ? 44u : _828), 2147483584u) >> 2u) * 4 + 0)), asfloat(heap_ByteAddressBuffer(_757).Load<uint>((min(((_837 < _766) ? 48u : _837), 2147483584u) >> 2u) * 4 + 0)))), _899, _904);
                        precise float _909 = _869 * _906;
                        bool _911 = _906 == 0.0f;
                        precise float _914 = _906 * _906;
                        precise float _916 = (-0.0f) - asfloat(heap_ByteAddressBuffer(_617).Load<uint>((min(((_852 < _626) ? 272u : _852), 2147483584u) >> 2u) * 4 + 0));
                        precise float _917 = (-0.0f) - (((_869 == 0.0f) || _911) ? 0.0f : _909);
                        precise float _920 = 1.0f / _205;
                        precise float _921 = (-0.0f) - _908;
                        float _922 = mad(_921, asfloat(heap_ByteAddressBuffer(_617).Load<uint>((min(((_870 < _626) ? 280u : _870), 2147483584u) >> 2u) * 4 + 0)), mad(_907, _916, _917));
                        precise float _924 = _323 * _559;
                        float _927 = ((_323 == 0.0f) || _571) ? 0.0f : _924;
                        precise float _928 = (-0.0f) - _922;
                        precise float _930 = _927 * _920;
                        float _934 = ((_927 == 0.0f) || (_920 == 0.0f)) ? 0.0f : _930;
                        precise float _936 = 3.0f * _934;
                        _944 = (_602 && (_604 && (sqrt(mad(_928, _922, mad(_908, _908, mad(_907, _907, _911 ? 0.0f : _914)))) > ((_934 == 0.0f) ? 0.0f : _936)))) ? 4294967295u : 0u;
                    }
                    _951 = uint(countbits(WaveActiveBallot(4294967295u == _944).x) > 16u);
                }
                else
                {
                    _951 = 0u;
                }
                uint _956 = min((((_164 + 1664u) >> 5u) << 2u), 2147483584u);
                uint _968 = min((((_164 + 320u) >> 5u) << 2u), 2147483584u);
                uint _973 = asuint(asfloat(table_lists.Load<uint>((_968 >> 2u) * 4 + 0)));
                uint _974 = min(_973, NULL_SLOT);
                uint _983 = asuint(asfloat(view_shifts.Load<uint>((min((min(_973, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                uint _1001 = asuint(asfloat(table_lists.Load<uint>((_139 >> 2u) * 4 + 0)));
                uint _1002 = min(_1001, NULL_SLOT);
                uint _1011 = asuint(asfloat(view_shifts.Load<uint>((min((min(_1001, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                uint _1012 = 8u + _1011;
                float _1019 = asfloat(heap_ByteAddressBuffer(_1002).Load<uint>((min(((_1012 < _1011) ? 8u : _1012), 2147483584u) >> 2u) * 4 + 0));
                uint _1020 = 12u + _1011;
                uint _1028 = 16u + _1011;
                float _1035 = asfloat(heap_ByteAddressBuffer(_1002).Load<uint>((min(((_1028 < _1011) ? 16u : _1028), 2147483584u) >> 2u) * 4 + 0));
                uint _1036 = 20u + _1011;
                float _1043 = asfloat(heap_ByteAddressBuffer(_1002).Load<uint>((min(((_1036 < _1011) ? 20u : _1036), 2147483584u) >> 2u) * 4 + 0));
                uint _1044 = 24u + _1011;
                float _1051 = asfloat(heap_ByteAddressBuffer(_1002).Load<uint>((min(((_1044 < _1011) ? 24u : _1044), 2147483584u) >> 2u) * 4 + 0));
                uint _1052 = 28u + _1011;
                float _1059 = asfloat(heap_ByteAddressBuffer(_1002).Load<uint>((min(((_1052 < _1011) ? 28u : _1052), 2147483584u) >> 2u) * 4 + 0));
                uint _1060 = 32u + _1011;
                float _1067 = asfloat(heap_ByteAddressBuffer(_1002).Load<uint>((min(((_1060 < _1011) ? 32u : _1060), 2147483584u) >> 2u) * 4 + 0));
                uint _1068 = 36u + _1011;
                float _1075 = asfloat(heap_ByteAddressBuffer(_1002).Load<uint>((min(((_1068 < _1011) ? 36u : _1068), 2147483584u) >> 2u) * 4 + 0));
                uint _1076 = 40u + _1011;
                float _1083 = asfloat(heap_ByteAddressBuffer(_1002).Load<uint>((min(((_1076 < _1011) ? 40u : _1076), 2147483584u) >> 2u) * 4 + 0));
                uint _1084 = 44u + _1011;
                float _1091 = asfloat(heap_ByteAddressBuffer(_1002).Load<uint>((min(((_1084 < _1011) ? 44u : _1084), 2147483584u) >> 2u) * 4 + 0));
                uint _1092 = 48u + _1011;
                float _1099 = asfloat(heap_ByteAddressBuffer(_1002).Load<uint>((min(((_1092 < _1011) ? 48u : _1092), 2147483584u) >> 2u) * 4 + 0));
                float _1100 = mad(_548, -2.0f, 1.0f);
                float _1101 = mad(_564, 2.0f, -1.0f);
                uint _1111 = asuint(asfloat(table_lists.Load<uint>((min((((_104 + 416u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                bool _1113 = (_1111 >> 31u) != 0u;
                uint _1116 = _1113 ? (_1111 << 4u) : 0u;
                uint _1117 = min((_1113 ? HEAP_VIEW_SLOT : _1111), NULL_SLOT);
                float3 _1125 = asfloat(uint3(_189, _189, heap_ByteAddressBuffer(_1117).Load<uint>(((min(_1116, 2147483584u) >> 2u) + 2u) * 4 + 0)));
                float _1126 = _1125.z;
                float4 _1127 = heap_Texture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((_956 >> 2u) * 4 + 0))), NULL_SLOT)).Load(int3(uint2(_415, _416), 0u));
                float3 _1139 = asfloat(uint3(_189, _189, heap_ByteAddressBuffer(_1117).Load<uint>(((min((_1116 + 16u), 2147483584u) >> 2u) + 2u) * 4 + 0)));
                float _1140 = _1139.z;
                float4 _1141 = heap_Texture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((min((((_164 + 1376u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0))), NULL_SLOT)).Load(int3(uint2(_415, _416), 0u));
                uint _1144 = asuint(_1141.x);
                float3 _1154 = asfloat(uint3(_189, _189, heap_ByteAddressBuffer(_1117).Load<uint>(((min((_1116 + 32u), 2147483584u) >> 2u) + 2u) * 4 + 0)));
                float _1155 = _1154.z;
                float _1158 = mad(_1035, _1101, mad(_1043, _1100, _1051));
                float _1159 = mad(_1059, _1101, mad(_1067, _1100, _1075));
                float _1160 = asfloat(_574);
                precise float _1161 = _1158 * _1160;
                bool _1162 = _1158 == 0.0f;
                bool _1163 = _1160 == 0.0f;
                float _1165 = (_1162 || _1163) ? 0.0f : _1161;
                precise float _1166 = _1159 * _1160;
                bool _1167 = _1159 == 0.0f;
                float _1169 = (_1167 || _1163) ? 0.0f : _1166;
                precise float _1170 = 255.0f * _1127.y;
                precise float _1174 = 255.0f * _1127.z;
                precise float _1177 = 255.0f * _1127.w;
                float _1180 = mad(_1141.x, 2.0f, -1.0f);
                float _1184 = abs(_1180);
                precise float _1185 = 2.879520893096923828125f * _1184;
                float _1188 = (_1184 == 0.0f) ? 0.0f : _1185;
                uint _1190 = (uint((_1127.z == 0.0f) ? 0.0f : _1174) << 8u) | uint((_1127.y == 0.0f) ? 0.0f : _1170);
                float _1199 = mad(0.0004884005174972116947174072265625f, float(4095u & _1190), -1.0f);
                float _1201 = mad(0.0004884005174972116947174072265625f, float((((uint((_1127.w == 0.0f) ? 0.0f : _1177) << 16u) | _1190) >> 12u) & 4095u), -1.0f);
                precise float _1203 = 1.0f - abs(_1199);
                precise float _1206 = _1203 - abs(_1201);
                uint _1207 = asuint(_1206);
                precise float _1208 = (-0.0f) - _1206;
                float _1214 = clamp(((asuint(_1208) & 2147483647u) == 0u) ? _1208 : max(_1208, _1208), 0.0f, 1.0f);
                precise float _1215 = (-0.0f) - _1214;
                float _1216 = (0.0f <= _1201) ? _1215 : _1214;
                precise float _1219 = _1216 + _1201;
                uint _1220 = asuint(_1219);
                uint _1222 = 308u + _983;
                float _1230 = asfloat(heap_ByteAddressBuffer(_974).Load<uint>((min(((_1222 < _983) ? 308u : _1222), 2147483584u) >> 2u) * 4 + 0));
                precise float _1231 = ((0.0f <= _1199) ? _1215 : _1214) + _1199;
                precise float _1232 = _1219 * _1219;
                bool _1233 = _1219 == 0.0f;
                float _1237 = mad(_1083, _1101, mad(_1091, _1100, _1099));
                precise float _1239 = _1237 * _1160;
                bool _1240 = _1237 == 0.0f;
                float _1242 = (_1240 || _1163) ? 0.0f : _1239;
                float _1243 = rsqrt(mad(_1206, _1206, mad(_1231, _1231, _1233 ? 0.0f : _1232)));
                precise float _1244 = _1188 * _1180;
                float _1248 = ((_1188 == 0.0f) || (_1180 == 0.0f)) ? 0.0f : _1244;
                precise float _1249 = _1230 * _1248;
                bool _1250 = _1230 == 0.0f;
                float _1253 = (_1250 || (_1248 == 0.0f)) ? 0.0f : _1249;
                precise float _1255 = _1231 * _1243;
                bool _1257 = _1243 == 0.0f;
                float _1259 = ((_1231 == 0.0f) || _1257) ? 0.0f : _1255;
                uint _1260 = asuint(_1259);
                precise float _1261 = _1219 * _1243;
                float _1263 = (_1233 || _1257) ? 0.0f : _1261;
                uint _1264 = asuint(_1263);
                precise float _1265 = _1243 * _1206;
                float _1268 = (_1257 || (_1206 == 0.0f)) ? 0.0f : _1265;
                uint _1269 = asuint(_1268);
                bool _1270 = !_567;
                precise float _1271 = _1263 * _1159;
                bool _1272 = _1263 == 0.0f;
                precise float _1277 = _1230 * (-0.5f);
                uint _1281 = _1270 ? asuint(_1250 ? 0.0f : _1277) : asuint(_1216);
                precise float _1282 = (-0.0f) - _1158;
                precise float _1284 = (-0.0f) - asfloat(_1270 ? asuint((_1272 || _1167) ? 0.0f : _1271) : _1207);
                precise float _1288 = _1230 * 0.5f;
                uint _1291 = _1270 ? asuint(_1250 ? 0.0f : _1288) : _1207;
                precise float _1292 = (-0.0f) - _1268;
                float _1297 = asfloat(_1270 ? asuint(mad(_1292, _1237, asfloat(_1270 ? asuint(mad(_1259, _1282, _1284)) : _1220))) : _1220);
                precise float _1298 = _1297 * _1253;
                uint _1304 = _1270 ? asuint(((_1297 == 0.0f) || (_1253 == 0.0f)) ? 0.0f : _1298) : _1220;
                float _1305 = abs(_1253);
                float _1306 = asfloat(_1291);
                uint _1309 = asuint(_1305) | _1291;
                float _1316 = asfloat(_1304);
                float _1317 = asfloat(_1281);
                float _1318 = min(_1316, _1317);
                float _1336 = abs(asfloat(_1270 ? asuint(((((_1304 & 2147483647u) > 2139095040u) || ((_1281 & 2147483647u) > 2139095040u)) || ((_1291 & 2147483647u) > 2139095040u)) ? min(_1318, _1306) : max(_1318, min(max(_1316, _1317), _1306))) : _1220));
                precise float _1337 = 1.5f * _1336;
                uint _1357 = asuint(asfloat(table_lists.Load<uint>((min((((_164 + 288u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                uint _1358 = min(_1357, NULL_SLOT);
                uint _1367 = asuint(asfloat(view_shifts.Load<uint>((min((min(_1357, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                uint _1371 = min((_1116 + 528u), 2147483584u) >> 2u;
                float4 _1384 = asfloat(uint4(heap_ByteAddressBuffer(_1117).Load<uint>(_1371 * 4 + 0), heap_ByteAddressBuffer(_1117).Load<uint>((_1371 + 1u) * 4 + 0), heap_ByteAddressBuffer(_1117).Load<uint>((_1371 + 2u) * 4 + 0), heap_ByteAddressBuffer(_1117).Load<uint>((_1371 + 3u) * 4 + 0)));
                float _1385 = _1384.x;
                uint _1392 = min((_1116 + 544u), 2147483584u) >> 2u;
                float4 _1405 = asfloat(uint4(heap_ByteAddressBuffer(_1117).Load<uint>(_1392 * 4 + 0), heap_ByteAddressBuffer(_1117).Load<uint>((_1392 + 1u) * 4 + 0), heap_ByteAddressBuffer(_1117).Load<uint>((_1392 + 2u) * 4 + 0), heap_ByteAddressBuffer(_1117).Load<uint>((_1392 + 3u) * 4 + 0)));
                float _1406 = _1405.x;
                uint _1413 = min((_1116 + 560u), 2147483584u) >> 2u;
                float4 _1426 = asfloat(uint4(heap_ByteAddressBuffer(_1117).Load<uint>(_1413 * 4 + 0), heap_ByteAddressBuffer(_1117).Load<uint>((_1413 + 1u) * 4 + 0), heap_ByteAddressBuffer(_1117).Load<uint>((_1413 + 2u) * 4 + 0), heap_ByteAddressBuffer(_1117).Load<uint>((_1413 + 3u) * 4 + 0)));
                float _1427 = _1426.x;
                uint _1431 = 580u + _1367;
                uint _1440 = 584u + _1367;
                precise float _1449 = _1385 * _1165;
                bool _1451 = _1165 == 0.0f;
                precise float _1454 = _1406 * _1165;
                precise float _1458 = _1427 * _1165;
                precise float _1468 = _1384.w + mad(_1384.z, _1242, mad(_1384.y, _1169, ((_1385 == 0.0f) || _1451) ? 0.0f : _1449));
                precise float _1469 = _1405.w + mad(_1405.z, _1242, mad(_1405.y, _1169, ((_1406 == 0.0f) || _1451) ? 0.0f : _1454));
                precise float _1470 = _1426.w + mad(_1426.z, _1242, mad(_1426.y, _1169, ((_1427 == 0.0f) || _1451) ? 0.0f : _1458));
                float _1471 = mad(_1468, 2.0f, -1.0f);
                float _1473 = mad(_1469, 2.0f, -1.0f);
                uint _1479 = 2147483647u & asuint(_1471);
                uint _1480 = 2147483647u & asuint(_1473);
                uint _1523;
                uint _1524;
                uint _1525;
                uint _1526;
                if ((abs(_1471) <= 1.0f) ? (!(abs(_1473) <= 1.0f)) : true)
                {
                    _1523 = 0u;
                    _1524 = 0u;
                    _1525 = 0u;
                    _1526 = 1065353216u;
                }
                else
                {
                    float4 _1498 = heap_Texture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((min((((_164 + 1248u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0))), NULL_SLOT)).SampleLevel(_62, float2(_1468, _1469), 1.0f);
                    precise float _1515 = (-0.89999997615814208984375f) + ((((_1479 | _1480) & 2147483647u) == 0u) ? asfloat(_1479 & _1480) : max(asfloat(_1479), asfloat(_1480)));
                    precise float _1517 = 10.0f * _1515;
                    _1523 = asuint(_1498.x);
                    _1524 = asuint(_1498.y);
                    _1525 = asuint(_1498.z);
                    _1526 = asuint(clamp((_1515 == 0.0f) ? 0.0f : _1517, 0.0f, 1.0f));
                }
                precise float _1543 = (-0.0f) - asfloat(_1523);
                float _1544 = mad(asfloat(_1524), _1470, _1543);
                uint _1550 = asuint(asfloat(table_lists.Load<uint>((_169 >> 2u) * 4 + 0)));
                bool _1552 = (_1550 >> 31u) != 0u;
                uint _1556 = min((_1552 ? HEAP_VIEW_SLOT : _1550), NULL_SLOT);
                uint _1561 = min(((_1552 ? (_1550 << 4u) : 0u) + 176u), 2147483584u) >> 2u;
                float4 _1574 = asfloat(uint4(heap_ByteAddressBuffer(_1556).Load<uint>(_1561 * 4 + 0), heap_ByteAddressBuffer(_1556).Load<uint>((_1561 + 1u) * 4 + 0), heap_ByteAddressBuffer(_1556).Load<uint>((_1561 + 2u) * 4 + 0), heap_ByteAddressBuffer(_1556).Load<uint>((_1561 + 3u) * 4 + 0)));
                float _1576 = _1574.y;
                float _1578 = _1574.w;
                float _1582 = ((asuint(_1544) & 2147483647u) == 0u) ? 0.0f : max(0.0f, _1544);
                uint _1586 = _1525 | asuint(_1582);
                float _1590 = ((_1586 & 2147483647u) == 0u) ? asfloat(_1586) : min(asfloat(_1525), _1582);
                uint _1591 = (1u == (1u & (_484 >> 3u))) ? 1065353216u : 0u;
                precise float _1592 = (-1.44269502162933349609375f) * _1590;
                float4 _1596 = heap_Texture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((min((((_164 + 1888u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0))), NULL_SLOT)).Load(int3(uint2(_415, _416), 0u));
                float _1598 = _1596.x;
                uint _1599 = asuint(_1598);
                precise float _1601 = exp2((_1590 == 0.0f) ? 0.0f : _1592) + asfloat(heap_ByteAddressBuffer(_1358).Load<uint>((min(((_1440 < _1367) ? 584u : _1440), 2147483584u) >> 2u) * 4 + 0));
                float _1602 = clamp(_1601, 0.0f, 1.0f);
                precise float _1603 = asfloat(heap_ByteAddressBuffer(_1358).Load<uint>((min(((_1431 < _1367) ? 580u : _1431), 2147483584u) >> 2u) * 4 + 0)) - _1602;
                float _1605 = mad(_1603, asfloat(_1526), _1602);
                float _1613 = (((_1591 | _1599) & 2147483647u) == 0u) ? asfloat(_1591 & _1599) : max(asfloat(_1591), _1598);
                precise float _1614 = _1574.z - _1578;
                bool _1615 = 0.0f < _1613;
                float _1616 = mad(_1614, _1605, _1578);
                uint _1648;
                if (_1615)
                {
                    uint _1622 = asuint(asfloat(table_lists.Load<uint>((_169 >> 2u) * 4 + 0)));
                    bool _1624 = (_1622 >> 31u) != 0u;
                    uint _1628 = min((_1624 ? HEAP_VIEW_SLOT : _1622), NULL_SLOT);
                    uint _1632 = min(((_1624 ? (_1622 << 4u) : 0u) + 192u), 2147483584u) >> 2u;
                    float4 _1640 = asfloat(uint4(_189, _189, heap_ByteAddressBuffer(_1628).Load<uint>((_1632 + 2u) * 4 + 0), heap_ByteAddressBuffer(_1628).Load<uint>((_1632 + 3u) * 4 + 0)));
                    float _1642 = _1640.w;
                    precise float _1643 = _1640.z - _1642;
                    precise float _1644 = _1642 - _1616;
                    _1648 = asuint(mad(mad(_1643, _1605, _1644), _1613, _1616));
                }
                else
                {
                    _1648 = asuint(_1616);
                }
                float _1667 = asfloat(_1648);
                precise float _1668 = (-0.0f) - _1667;
                float _1674 = sqrt(mad(_1668, _1667, 1.0f));
                uint _1681 = asuint(heap_Buffer_float4(min(asuint(asfloat(table_lists.Load<uint>((min((((_164 + 576u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0))), NULL_SLOT)).Load(min((((127u & _415) | (114688u & (_226 << 12u))) | (16256u & (_416 << 7u))), 134217727u)).x);
                precise float _1691 = 0.5f + float(_1681 & 255u);
                precise float _1692 = 0.5f + float((_1681 >> 8u) & 255u);
                precise float _1693 = 0.5f + float((_1681 >> 16u) & 255u);
                uint _1694 = asuint(_1693);
                float _1695 = mad(0.0078125f, _1691, -1.0f);
                uint _1697 = asuint(_1695);
                float _1698 = mad(0.0078125f, _1692, -1.0f);
                precise float _1700 = 0.00390625f * _1693;
                bool _1706 = abs(_1695) > abs(_1698);
                precise float _1707 = 1.0f / _1695;
                float _1710 = asfloat(_1706 ? asuint(_1707) : _1694);
                precise float _1711 = _1698 * _1710;
                uint _1717 = _1706 ? asuint(((_1698 == 0.0f) || (_1710 == 0.0f)) ? 0.0f : _1711) : asuint(_1698);
                float _1718 = asfloat(_1717);
                precise float _1719 = 0.785398185253143310546875f * _1718;
                uint _1724 = _1706 ? asuint((_1718 == 0.0f) ? 0.0f : _1719) : _1694;
                bool _1725 = !_1706;
                precise float _1726 = 1.0f / _1718;
                float _1729 = asfloat(_1725 ? asuint(_1726) : _1724);
                precise float _1730 = _1695 * _1729;
                uint _1761 = min((((_164 + 1344u) >> 5u) << 2u), 2147483584u);
                float _1783 = asfloat(_1725 ? asuint(mad(asfloat(_1725 ? asuint(((_1695 == 0.0f) || (_1729 == 0.0f)) ? 0.0f : _1730) : _1697), -0.785398185253143310546875f, 1.57079637050628662109375f)) : _1724);
                precise float _1784 = 0.15915493667125701904296875f * _1783;
                float _1788 = asfloat(_1725 ? _1717 : _1697);
                precise float _1789 = _1788 * _1674;
                float _1793 = ((_1788 == 0.0f) || (_1674 == 0.0f)) ? 0.0f : _1789;
                precise float _1795 = (-0.0f) - trunc((_1783 == 0.0f) ? 0.0f : _1784);
                float _1796 = mad(_1783, 0.15915493667125701904296875f, _1795);
                precise float _1798 = _1796 - round(_1796);
                float _1800 = (_1796 == 0.0f) ? _1796 : _1798;
                precise float _1801 = _1800 * 6.283185482025146484375f;
                float _1804 = abs(_1800);
                float _1806 = (_1804 == 0.5f) ? 0.0f : sin(_1801);
                float4 _1807 = heap_Texture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((min((((_164 + 960u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0))), NULL_SLOT)).Load(int3(uint2(_415, _416), 0u));
                float _1809 = _1807.w;
                float4 _1814 = heap_Texture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((min((((_164 + 1088u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0))), NULL_SLOT)).Load(int3(uint2(_415, _416), 0u));
                uint _1819 = asuint(_1814.z);
                uint _1821 = asuint(_1814.w);
                float _1825 = (_1804 == 0.25f) ? 0.0f : cos(_1801);
                precise float _1826 = _1793 * _1806;
                bool _1827 = _1793 == 0.0f;
                float _1830 = (_1827 || (_1806 == 0.0f)) ? 0.0f : _1826;
                precise float _1831 = (-0.0f) - _1830;
                precise float _1833 = _1793 * _1825;
                float _1836 = (_1827 || (_1825 == 0.0f)) ? 0.0f : _1833;
                precise float _1837 = 255.0f * _1141.z;
                precise float _1840 = 255.0f * _1141.w;
                precise float _1843 = (-0.0f) - _1836;
                uint _1850 = min((((_104 + 480u) >> 5u) << 2u), 2147483584u);
                uint _1855 = asuint(asfloat(table_lists.Load<uint>((_1850 >> 2u) * 4 + 0)));
                bool _1857 = (_1855 >> 31u) != 0u;
                uint _1860 = _1857 ? (_1855 << 4u) : 0u;
                uint _1861 = min((_1857 ? HEAP_VIEW_SLOT : _1855), NULL_SLOT);
                uint _1865 = min((_1860 + 208u), 2147483584u) >> 2u;
                float3 _1875 = asfloat(uint3(heap_ByteAddressBuffer(_1861).Load<uint>(_1865 * 4 + 0), heap_ByteAddressBuffer(_1861).Load<uint>((_1865 + 1u) * 4 + 0), heap_ByteAddressBuffer(_1861).Load<uint>((_1865 + 2u) * 4 + 0)));
                uint _1881 = min((_1860 + 224u), 2147483584u) >> 2u;
                float3 _1891 = asfloat(uint3(heap_ByteAddressBuffer(_1861).Load<uint>(_1881 * 4 + 0), heap_ByteAddressBuffer(_1861).Load<uint>((_1881 + 1u) * 4 + 0), heap_ByteAddressBuffer(_1861).Load<uint>((_1881 + 2u) * 4 + 0)));
                float _1895 = sqrt(mad(_1843, _1836, mad(_1831, _1830, 1.0f)));
                precise float _1896 = _1140 * _1895;
                bool _1898 = _1895 == 0.0f;
                precise float _1901 = _1126 * _1895;
                precise float _1905 = _1155 * _1895;
                precise float _1909 = (-0.0f) - (((_1126 == 0.0f) || _1898) ? 0.0f : _1901);
                precise float _1911 = (-0.0f) - (((_1140 == 0.0f) || _1898) ? 0.0f : _1896);
                float _1913 = mad(_1891.x, _1830, mad(_1875.x, _1836, _1909));
                uint _1914 = asuint(_1913);
                float _1915 = mad(_1891.y, _1830, mad(_1875.y, _1836, _1911));
                uint _1916 = asuint(_1915);
                precise float _1917 = 255.0f * _1809;
                precise float _1920 = (-0.0f) - (((_1155 == 0.0f) || _1898) ? 0.0f : _1905);
                float _1925 = mad(_1891.z, _1830, mad(_1875.z, _1836, _1920));
                uint _1926 = asuint(_1925);
                uint _1929 = 31u & uint((_1809 == 0.0f) ? 0.0f : _1917);
                uint _1990;
                if (0u != _1929)
                {
                    uint _40709;
                    if (1u != _1929)
                    {
                        uint _40708;
                        if (2u != _1929)
                        {
                            uint _40707;
                            if (3u != _1929)
                            {
                                uint _40706;
                                if (4u != _1929)
                                {
                                    uint _40705;
                                    if (5u != _1929)
                                    {
                                        uint _40704;
                                        if (6u != _1929)
                                        {
                                            uint _40703;
                                            if (7u != _1929)
                                            {
                                                uint _40702;
                                                if (8u != _1929)
                                                {
                                                    uint _40701;
                                                    if (9u != _1929)
                                                    {
                                                        uint _40700;
                                                        if (10u != _1929)
                                                        {
                                                            uint _40699;
                                                            if (11u != _1929)
                                                            {
                                                                uint _40698;
                                                                if (12u != _1929)
                                                                {
                                                                    uint _40697;
                                                                    if (28u != _1929)
                                                                    {
                                                                        uint _40696;
                                                                        if (29u != _1929)
                                                                        {
                                                                            uint _40695;
                                                                            if (13u != _1929)
                                                                            {
                                                                                uint _40694;
                                                                                if (14u != _1929)
                                                                                {
                                                                                    uint _40693;
                                                                                    if (15u != _1929)
                                                                                    {
                                                                                        uint _40692;
                                                                                        if (16u != _1929)
                                                                                        {
                                                                                            uint _40691;
                                                                                            if (17u != _1929)
                                                                                            {
                                                                                                uint _40690;
                                                                                                if (18u != _1929)
                                                                                                {
                                                                                                    uint _40689;
                                                                                                    if (19u != _1929)
                                                                                                    {
                                                                                                        uint _40688;
                                                                                                        if (20u != _1929)
                                                                                                        {
                                                                                                            uint _40687;
                                                                                                            if (21u != _1929)
                                                                                                            {
                                                                                                                uint _40686;
                                                                                                                if (22u != _1929)
                                                                                                                {
                                                                                                                    uint _40685;
                                                                                                                    if (23u != _1929)
                                                                                                                    {
                                                                                                                        bool _1969 = 24u != _1929;
                                                                                                                        uint _1970 = _1969 ? 33280u : 32832u;
                                                                                                                        bool _1973 = 25u != _1929;
                                                                                                                        bool _1977 = _1969 && _1973;
                                                                                                                        _40685 = _1977 ? ((_1969 && (_1973 && (26u != _1929))) ? (_1977 ? ((_1969 && (_1973 && (27u == _1929))) ? 135184u : 0u) : _1970) : 135168u) : _1970;
                                                                                                                    }
                                                                                                                    else
                                                                                                                    {
                                                                                                                        _40685 = 576u;
                                                                                                                    }
                                                                                                                    _40686 = _40685;
                                                                                                                }
                                                                                                                else
                                                                                                                {
                                                                                                                    _40686 = 1570u;
                                                                                                                }
                                                                                                                _40687 = _40686;
                                                                                                            }
                                                                                                            else
                                                                                                            {
                                                                                                                _40687 = 1058u;
                                                                                                            }
                                                                                                            _40688 = _40687;
                                                                                                        }
                                                                                                        else
                                                                                                        {
                                                                                                            _40688 = 10u;
                                                                                                        }
                                                                                                        _40689 = _40688;
                                                                                                    }
                                                                                                    else
                                                                                                    {
                                                                                                        _40689 = 44u;
                                                                                                    }
                                                                                                    _40690 = _40689;
                                                                                                }
                                                                                                else
                                                                                                {
                                                                                                    _40690 = 12u;
                                                                                                }
                                                                                                _40691 = _40690;
                                                                                            }
                                                                                            else
                                                                                            {
                                                                                                _40691 = 4097u;
                                                                                            }
                                                                                            _40692 = _40691;
                                                                                        }
                                                                                        else
                                                                                        {
                                                                                            _40692 = 3u;
                                                                                        }
                                                                                        _40693 = _40692;
                                                                                    }
                                                                                    else
                                                                                    {
                                                                                        _40693 = 98305u;
                                                                                    }
                                                                                    _40694 = _40693;
                                                                                }
                                                                                else
                                                                                {
                                                                                    _40694 = 32769u;
                                                                                }
                                                                                _40695 = _40694;
                                                                            }
                                                                            else
                                                                            {
                                                                                _40695 = 5u;
                                                                            }
                                                                            _40696 = _40695;
                                                                        }
                                                                        else
                                                                        {
                                                                            _40696 = 8224u;
                                                                        }
                                                                        _40697 = _40696;
                                                                    }
                                                                    else
                                                                    {
                                                                        _40697 = 262144u;
                                                                    }
                                                                    _40698 = _40697;
                                                                }
                                                                else
                                                                {
                                                                    _40698 = 98304u;
                                                                }
                                                                _40699 = _40698;
                                                            }
                                                            else
                                                            {
                                                                _40699 = 32768u;
                                                            }
                                                            _40700 = _40699;
                                                        }
                                                        else
                                                        {
                                                            _40700 = 16384u;
                                                        }
                                                        _40701 = _40700;
                                                    }
                                                    else
                                                    {
                                                        _40701 = 512u;
                                                    }
                                                    _40702 = _40701;
                                                }
                                                else
                                                {
                                                    _40702 = 4096u;
                                                }
                                                _40703 = _40702;
                                            }
                                            else
                                            {
                                                _40703 = 8u;
                                            }
                                            _40704 = _40703;
                                        }
                                        else
                                        {
                                            _40704 = 128u;
                                        }
                                        _40705 = _40704;
                                    }
                                    else
                                    {
                                        _40705 = 16u;
                                    }
                                    _40706 = _40705;
                                }
                                else
                                {
                                    _40706 = 64u;
                                }
                                _40707 = _40706;
                            }
                            else
                            {
                                _40707 = 2u;
                            }
                            _40708 = _40707;
                        }
                        else
                        {
                            _40708 = 4u;
                        }
                        _40709 = _40708;
                    }
                    else
                    {
                        _40709 = 1u;
                    }
                    _1990 = _40709;
                }
                else
                {
                    _1990 = 0u;
                }
                uint _2008 = asuint(asfloat(table_lists.Load<uint>((_139 >> 2u) * 4 + 0)));
                uint _2009 = min(_2008, NULL_SLOT);
                uint _2018 = asuint(asfloat(view_shifts.Load<uint>((min((min(_2008, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                uint _2019 = 68u + _2018;
                float _2027 = asfloat(heap_ByteAddressBuffer(_2009).Load<uint>((min(((_2019 < _2018) ? 68u : _2019), 2147483584u) >> 2u) * 4 + 0));
                uint _2028 = 72u + _2018;
                uint _2036 = 76u + _2018;
                float _2043 = asfloat(heap_ByteAddressBuffer(_2009).Load<uint>((min(((_2036 < _2018) ? 76u : _2036), 2147483584u) >> 2u) * 4 + 0));
                uint _2044 = 80u + _2018;
                float _2051 = asfloat(heap_ByteAddressBuffer(_2009).Load<uint>((min(((_2044 < _2018) ? 80u : _2044), 2147483584u) >> 2u) * 4 + 0));
                float _2052 = float(int(_415));
                float _2053 = float(int(_416));
                uint _2059 = min(asuint(asfloat(table_lists.Load<uint>((_1761 >> 2u) * 4 + 0))), NULL_SLOT);
                precise float _2075 = asfloat(heap_ByteAddressBuffer(_1002).Load<uint>((min(((_1020 < _1011) ? 12u : _1020), 2147483584u) >> 2u) * 4 + 0)) + 1.0f;
                precise float _2077 = _2075 - asfloat(2147483647u & asuint(heap_Texture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((_1761 >> 2u) * 4 + 0))), NULL_SLOT)).Load(int3(uint2(_415, _416), 0u)).x));
                precise float _2078 = 1.0f / _2077;
                precise float _2079 = _2027 + (-1.0f);
                precise float _2080 = asfloat(heap_ByteAddressBuffer(_2009).Load<uint>((min(((_2028 < _2018) ? 72u : _2028), 2147483584u) >> 2u) * 4 + 0)) + (-1.0f);
                uint _2082 = uint(int(_2080));
                uint _2083 = uint(int(_2079));
                precise float _2084 = _1019 * _2078;
                bool _2085 = _1019 == 0.0f;
                float _2088 = (_2085 || (_2078 == 0.0f)) ? 0.0f : _2084;
                precise float _2089 = _2052 + 0.5f;
                precise float _2090 = _2089 * 2.0f;
                uint _2091 = (_2052 == _2079) ? 4294967295u : 1u;
                uint _2094 = (int(_416) < int(0u)) ? _416 : 0u;
                uint _2096 = (int(_416) > int(0u)) ? _416 : 0u;
                uint _2098 = (int(_2096) < int(_2082)) ? _2096 : _2082;
                precise float _2101 = _2053 + 0.5f;
                precise float _2102 = _2101 * 2.0f;
                float _2103 = mad(_2090, _2043, -1.0f);
                uint _2104 = _2091 + _415;
                uint _2105 = (_2053 == _2080) ? 4294967295u : 1u;
                precise float _2107 = float(int(_2091)) * 2.0f;
                precise float _2108 = (-0.0f) - _2102;
                float _2109 = mad(_2108, _2051, 1.0f);
                precise float _2110 = _2088 * _1158;
                bool _2111 = _2088 == 0.0f;
                uint _2115 = (int(_2104) < int(0u)) ? _2104 : 0u;
                uint _2117 = (int(_2104) > int(0u)) ? _2104 : 0u;
                uint _2119 = (int(_2117) < int(_2083)) ? _2117 : _2083;
                uint _2122 = _2105 + _416;
                uint _2124 = (int(_415) < int(0u)) ? _415 : 0u;
                uint _2126 = (int(_415) > int(0u)) ? _415 : 0u;
                uint _2128 = (int(_2126) < int(_2083)) ? _2126 : _2083;
                precise float _2132 = float(int(_2105)) * 2.0f;
                precise float _2133 = _2088 * _1159;
                precise float _2136 = _2088 * _1237;
                uint _2140 = (int(_2122) < int(0u)) ? _2122 : 0u;
                uint _2142 = (int(_2122) > int(0u)) ? _2122 : 0u;
                uint _2144 = (int(_2142) < int(_2082)) ? _2142 : _2082;
                float4 _2156 = heap_Texture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((min((((_164 + 1152u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0))), NULL_SLOT)).Load(int3(uint2(_415, _416), 0u));
                precise float _2162 = (-0.0f) - _2132;
                float _2163 = mad(_2162, _2051, _2109);
                float _2164 = mad(_2043, _2107, _2103);
                float _2170 = mad(_1059, _2103, mad(_1067, _2163, _1075));
                uint _2171 = asuint(_2170);
                precise float _2173 = _2075 - abs(heap_Texture2D_float4(_2059).Load(int3(uint2((int(_2115) > int(_2119)) ? _2115 : _2119, (int(_2094) > int(_2098)) ? _2094 : _2098), 0u)).x);
                precise float _2175 = _2075 - abs(heap_Texture2D_float4(_2059).Load(int3(uint2((int(_2124) > int(_2128)) ? _2124 : _2128, (int(_2140) > int(_2144)) ? _2140 : _2144), 0u)).x);
                precise float _2176 = 1.0f / _2173;
                precise float _2179 = 255.0f * _2156.x;
                precise float _2182 = 255.0f * _2156.y;
                precise float _2185 = 1.0f / _2175;
                precise float _2187 = 255.0f * _2156.z;
                precise float _2192 = _1019 * _2176;
                float _2195 = (_2085 || (_2176 == 0.0f)) ? 0.0f : _2192;
                precise float _2198 = _1019 * _2185;
                float _2201 = (_2085 || (_2185 == 0.0f)) ? 0.0f : _2198;
                precise float _2202 = (-0.0f) - ((_2111 || _1240) ? 0.0f : _2136);
                float _2203 = mad(mad(_1083, _2164, mad(_1091, _2109, _1099)), _2195, _2202);
                uint _2205 = (uint((_2156.y == 0.0f) ? 0.0f : _2182) << 8u) | uint((_2156.x == 0.0f) ? 0.0f : _2179);
                precise float _2206 = (-0.0f) - ((_2111 || _1167) ? 0.0f : _2133);
                float _2207 = mad(mad(_1059, _2164, mad(_1067, _2109, _1075)), _2195, _2206);
                precise float _2208 = (-0.0f) - ((_2111 || _1162) ? 0.0f : _2110);
                float _2209 = mad(mad(_1035, _2103, mad(_1043, _2163, _1051)), _2201, _2208);
                float _2210 = mad(mad(_1035, _2164, mad(_1043, _2109, _1051)), _2195, _2208);
                float _2211 = mad(mad(_1083, _2103, mad(_1091, _2163, _1099)), _2201, _2202);
                precise float _2215 = _2209 * _2203;
                float _2220 = mad(_2170, _2201, _2206);
                precise float _2221 = _2211 * _2207;
                precise float _2229 = (-0.0f) - (((_2209 == 0.0f) || (_2203 == 0.0f)) ? 0.0f : _2215);
                float _2230 = mad(_2211, _2210, _2229);
                precise float _2231 = _2220 * _2210;
                precise float _2236 = (-0.0f) - (((_2211 == 0.0f) || (_2207 == 0.0f)) ? 0.0f : _2221);
                float _2237 = mad(_2220, _2203, _2236);
                float _2239 = mad(0.0004884005174972116947174072265625f, float(4095u & _2205), -1.0f);
                precise float _2240 = _2230 * _2230;
                bool _2241 = _2230 == 0.0f;
                precise float _2243 = (-0.0f) - (((_2220 == 0.0f) || (_2210 == 0.0f)) ? 0.0f : _2231);
                float _2244 = mad(_2209, _2207, _2243);
                float _2247 = mad(0.0004884005174972116947174072265625f, float((((uint((_2156.z == 0.0f) ? 0.0f : _2187) << 16u) | _2205) >> 12u) & 4095u), -1.0f);
                precise float _2249 = 1.0f - abs(_2239);
                precise float _2254 = _2249 - abs(_2247);
                precise float _2256 = (-0.0f) - _2254;
                float _2262 = clamp(((asuint(_2256) & 2147483647u) == 0u) ? _2256 : max(_2256, _2256), 0.0f, 1.0f);
                float _2263 = rsqrt(mad(_2244, _2244, mad(_2237, _2237, _2241 ? 0.0f : _2240)));
                precise float _2264 = (-0.0f) - _2262;
                precise float _2267 = ((0.0f <= _2247) ? _2264 : _2262) + _2247;
                float _2268 = asfloat((_2091 != _2105) ? 3212836864u : 1065353216u);
                precise float _2269 = _2263 * _2268;
                float _2273 = ((_2263 == 0.0f) || (_2268 == 0.0f)) ? 0.0f : _2269;
                precise float _2275 = _2273 * _2230;
                bool _2276 = _2273 == 0.0f;
                float _2278 = (_2276 || _2241) ? 0.0f : _2275;
                precise float _2279 = ((0.0f <= _2239) ? _2264 : _2262) + _2239;
                precise float _2280 = _2267 * _2267;
                bool _2281 = _2267 == 0.0f;
                precise float _2283 = _2273 * _2237;
                float _2286 = (_2276 || (_2237 == 0.0f)) ? 0.0f : _2283;
                precise float _2287 = _2273 * _2244;
                float _2290 = (_2276 || (_2244 == 0.0f)) ? 0.0f : _2287;
                precise float _2291 = _2278 * _2278;
                bool _2292 = _2278 == 0.0f;
                precise float _2294 = 1.0f - _2156.w;
                uint _2295 = asuint(_2294);
                float _2300 = rsqrt(mad(_2254, _2254, mad(_2279, _2279, _2281 ? 0.0f : _2280)));
                float _2301 = rsqrt(mad(_2290, _2290, mad(_2286, _2286, _2292 ? 0.0f : _2291)));
                precise float _2302 = _2279 * _2300;
                bool _2304 = _2300 == 0.0f;
                float _2306 = ((_2279 == 0.0f) || _2304) ? 0.0f : _2302;
                uint _2307 = asuint(_2306);
                precise float _2308 = _2267 * _2300;
                precise float _2312 = _2300 * _2254;
                float _2315 = (_2304 || (_2254 == 0.0f)) ? 0.0f : _2312;
                uint _2316 = asuint(_2315);
                precise float _2317 = _2286 * _2301;
                bool _2319 = _2301 == 0.0f;
                precise float _2322 = _2278 * _2301;
                float _2324 = (_2292 || _2319) ? 0.0f : _2322;
                precise float _2325 = _2290 * _2301;
                uint _3233;
                uint _3234;
                uint _3235;
                uint _3236;
                uint _3237;
                uint _3238;
                uint _3239;
                if (0u == (128u & _1990))
                {
                    uint _2343 = 9216u & _1990;
                    float4 _2345 = heap_Texture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((min((((_164 + 1856u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0))), NULL_SLOT)).Load(int3(uint2(_415, _416), 0u));
                    uint _2348 = asuint(_2345.x);
                    bool _2354 = 0u == _2343;
                    uint _2548;
                    uint _2549;
                    uint _2550;
                    uint _2551;
                    uint _2552;
                    uint _2553;
                    if (_2354)
                    {
                        uint _2355 = 5u & _1990;
                        uint _40663;
                        uint _40665;
                        uint _40667;
                        uint _40669;
                        uint _40671;
                        uint _40673;
                        if (5u != _2355)
                        {
                            uint _2357 = 32769u & _1990;
                            uint _2359 = 4097u & _1990;
                            bool _2360 = 32769u != _2357;
                            bool _2361 = 3u != (3u & _1990);
                            bool _2362 = 4097u != _2359;
                            uint _40662;
                            uint _40664;
                            uint _40666;
                            uint _40668;
                            uint _40670;
                            uint _40672;
                            if (_2360 ? (_2361 ? (!_2362) : true) : true)
                            {
                                _40662 = _2357;
                                _40664 = _1990;
                                _40666 = 0u;
                                _40668 = _2359;
                                _40670 = 0u;
                                _40672 = _1821;
                            }
                            else
                            {
                                uint _2366 = 12u & _1990;
                                bool _2367 = 12u == _2366;
                                uint _2441;
                                uint _2442;
                                uint _2443;
                                if (_2367)
                                {
                                    uint _2434;
                                    if (1u == (1u & (_1990 >> 5u)))
                                    {
                                        precise float _2371 = 255.0f * _2345.z;
                                        precise float _2374 = 255.0f * _2345.w;
                                        bool _2381 = 32767u < ((uint((_2345.w == 0.0f) ? 0.0f : _2374) << 8u) + uint((_2345.z == 0.0f) ? 0.0f : _2371));
                                        uint _2408;
                                        if (_2381)
                                        {
                                            uint _2387 = asuint(asfloat(table_lists.Load<uint>((_968 >> 2u) * 4 + 0)));
                                            uint _2388 = min(_2387, NULL_SLOT);
                                            uint _2397 = asuint(asfloat(view_shifts.Load<uint>((min((min(_2387, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                                            uint _2398 = 1504u + _2397;
                                            _2408 = asuint(asfloat(heap_ByteAddressBuffer(_2388).Load<uint>((min(((_2398 < _2397) ? 1504u : _2398), 2147483584u) >> 2u) * 4 + 0)));
                                        }
                                        else
                                        {
                                            _2408 = 0u;
                                        }
                                        uint _40684;
                                        if (_2381)
                                        {
                                            _40684 = _2408;
                                        }
                                        else
                                        {
                                            uint _2413 = asuint(asfloat(table_lists.Load<uint>((_968 >> 2u) * 4 + 0)));
                                            uint _2414 = min(_2413, NULL_SLOT);
                                            uint _2423 = asuint(asfloat(view_shifts.Load<uint>((min((min(_2413, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                                            uint _2424 = 1508u + _2423;
                                            _40684 = asuint(asfloat(heap_ByteAddressBuffer(_2414).Load<uint>((min(((_2424 < _2423) ? 1508u : _2424), 2147483584u) >> 2u) * 4 + 0)));
                                        }
                                        _2434 = _40684;
                                    }
                                    else
                                    {
                                        _2434 = 0u;
                                    }
                                    uint _2435 = 16u | _1990;
                                    _2441 = (_2360 && (_2361 && (_2362 && (0.0f < _1814.w)))) ? _2435 : _1990;
                                    _2442 = _2435;
                                    _2443 = _2434;
                                }
                                else
                                {
                                    _2441 = _2366;
                                    _2442 = _2359;
                                    _2443 = 0u;
                                }
                                uint _2538;
                                uint _2539;
                                uint _2540;
                                uint _2541;
                                if (_2367)
                                {
                                    _2538 = _2441;
                                    _2539 = _2442;
                                    _2540 = _2443;
                                    _2541 = _1821;
                                }
                                else
                                {
                                    uint _2444 = 10u & _1990;
                                    bool _2445 = 10u == _2444;
                                    uint _2446 = 16u | _1990;
                                    uint _2447 = _2445 ? _2446 : _2442;
                                    bool _2448 = 0.0f < _1814.w;
                                    uint _40674;
                                    uint _40675;
                                    uint _40677;
                                    if (_2445)
                                    {
                                        _40674 = _2445 ? ((_2360 && (_2361 && (_2362 && (_2445 && _2448)))) ? _2447 : _1990) : _2444;
                                        _40675 = _2447;
                                        _40677 = _1821;
                                    }
                                    else
                                    {
                                        uint _2455 = 32832u & _1990;
                                        uint _2532;
                                        uint _2533;
                                        uint _2534;
                                        if (32832u != _2455)
                                        {
                                            uint _2457 = 4096u & _1990;
                                            bool _2458 = 0u == _2457;
                                            uint _2503;
                                            uint _2504;
                                            uint _2505;
                                            if (_2458)
                                            {
                                                uint _2459 = 16u & _1990;
                                                bool _2460 = 0u == _2459;
                                                uint _2475;
                                                uint _2476;
                                                uint _2477;
                                                if (_2460)
                                                {
                                                    uint _2461 = 16897u & _1990;
                                                    bool _2463 = 0u == _2461;
                                                    bool _2470 = _2360 && (_2361 && (_2362 && (_2463 && ((0u != _1990) && _2448))));
                                                    _2475 = _2463 ? (_2470 ? _1821 : 0u) : 0u;
                                                    _2476 = _2463 ? (_2470 ? (_2463 ? _2446 : _1990) : _1990) : _1990;
                                                    _2477 = _2461;
                                                }
                                                else
                                                {
                                                    _2475 = _2459;
                                                    _2476 = _2455;
                                                    _2477 = _2447;
                                                }
                                                uint _40681;
                                                uint _40682;
                                                uint _40683;
                                                if (_2460)
                                                {
                                                    _40681 = _2475;
                                                    _40682 = _2476;
                                                    _40683 = _2477;
                                                }
                                                else
                                                {
                                                    bool _2478 = 27u == _1929;
                                                    precise float _2479 = 255.0f * _1814.w;
                                                    float _2494 = asfloat(_2478 ? asuint(float((_2478 ? (((_2478 ? uint(asfloat(_2478 ? asuint((_1814.w == 0.0f) ? 0.0f : _2479) : _2475)) : _2475) >> 4u) & 15u) : _2475) & 255u)) : _2475);
                                                    precise float _2495 = 0.066666670143604278564453125f * _2494;
                                                    _40681 = _2478 ? asuint((_2494 == 0.0f) ? 0.0f : _2495) : _1821;
                                                    _40682 = _1990;
                                                    _40683 = _2477;
                                                }
                                                _2503 = _40681;
                                                _2504 = _40682;
                                                _2505 = _40683;
                                            }
                                            else
                                            {
                                                _2503 = _2457;
                                                _2504 = _2455;
                                                _2505 = _2447;
                                            }
                                            uint _40678;
                                            uint _40679;
                                            uint _40680;
                                            if (_2458)
                                            {
                                                _40678 = _2503;
                                                _40679 = _2504;
                                                _40680 = _2505;
                                            }
                                            else
                                            {
                                                bool _2508 = 131088u == (131088u & _1990);
                                                precise float _2509 = 255.0f * _1814.w;
                                                float _2524 = asfloat(_2508 ? asuint(float((_2508 ? (((_2508 ? uint(asfloat(_2508 ? asuint((_1814.w == 0.0f) ? 0.0f : _2509) : 0u)) : 0u) >> 4u) & 15u) : 0u) & 255u)) : 0u);
                                                precise float _2525 = 0.066666670143604278564453125f * _2524;
                                                _40678 = _2508 ? asuint((_2524 == 0.0f) ? 0.0f : _2525) : 0u;
                                                _40679 = _1990;
                                                _40680 = _2505;
                                            }
                                            _2532 = _40678;
                                            _2533 = _40679;
                                            _2534 = _40680;
                                        }
                                        else
                                        {
                                            _2532 = 0u;
                                            _2533 = _1990;
                                            _2534 = _2447;
                                        }
                                        _40674 = _2533;
                                        _40675 = _2534;
                                        _40677 = _2532;
                                    }
                                    _2538 = _40674;
                                    _2539 = _40675;
                                    _2540 = 0u;
                                    _2541 = _40677;
                                }
                                _40662 = _2538;
                                _40664 = _2538;
                                _40666 = _2541;
                                _40668 = _2539;
                                _40670 = _2540;
                                _40672 = _2541;
                            }
                            _40663 = _40662;
                            _40665 = _40664;
                            _40667 = _40666;
                            _40669 = _40668;
                            _40671 = _40670;
                            _40673 = _40672;
                        }
                        else
                        {
                            _40663 = _2355;
                            _40665 = _1990;
                            _40667 = 0u;
                            _40669 = _1819;
                            _40671 = 0u;
                            _40673 = _1821;
                        }
                        _2548 = _40663;
                        _2549 = _40665;
                        _2550 = _40667;
                        _2551 = _40669;
                        _2552 = _40671;
                        _2553 = _40673;
                    }
                    else
                    {
                        _2548 = asuint((_2281 || _2304) ? 0.0f : _2308);
                        _2549 = _1990;
                        _2550 = asuint(_1814.y);
                        _2551 = _1819;
                        _2552 = _2343;
                        _2553 = _1821;
                    }
                    uint _40611;
                    uint _40613;
                    uint _40615;
                    uint _40617;
                    uint _40619;
                    uint _40621;
                    uint _40623;
                    if (_2354)
                    {
                        _40611 = _2549;
                        _40613 = _2552;
                        _40615 = _2550;
                        _40617 = _1260;
                        _40619 = _1264;
                        _40621 = _1269;
                        _40623 = _2171;
                    }
                    else
                    {
                        uint _2568 = uint(mad(_2027, _534, _535));
                        uint _2576 = (1u << (_2568 & 31u)) & asuint(heap_Buffer_float4(min(asuint(asfloat(table_lists.Load<uint>((min((((_164 + 160u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0))), NULL_SLOT)).Load(min((_2568 >> 5u), 134217727u)).x);
                        uint _2577 = 8192u & _2549;
                        bool _2579 = 0u != _2576;
                        bool _2580 = 0u == _2577;
                        uint _3101;
                        uint _3102;
                        uint _3103;
                        uint _3104;
                        uint _3105;
                        uint _3106;
                        uint _3107;
                        uint _3108;
                        uint _3109;
                        uint _3110;
                        uint _3111;
                        uint _3112;
                        uint _3113;
                        uint _3114;
                        uint _3115;
                        if (_2580)
                        {
                            uint _2582 = 1u & (_2549 >> 10u);
                            uint _40635;
                            uint _40636;
                            uint _40638;
                            uint _40639;
                            uint _40640;
                            uint _40641;
                            uint _40642;
                            uint _40643;
                            uint _40644;
                            uint _40645;
                            uint _40646;
                            uint _40647;
                            uint _40648;
                            uint _40649;
                            if (1u == _2582)
                            {
                                uint _2588 = asuint(asfloat(table_lists.Load<uint>((_968 >> 2u) * 4 + 0)));
                                uint _2589 = min(_2588, NULL_SLOT);
                                uint _2598 = asuint(asfloat(view_shifts.Load<uint>((min((min(_2588, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                                precise float _2599 = 255.0f * _1141.x;
                                precise float _2602 = 255.0f * _2345.y;
                                precise float _2606 = 255.0f * _2345.x;
                                uint _2609 = uint((_2345.y == 0.0f) ? 0.0f : _2602);
                                uint _2616 = ((_2609 << 8u) & 1792u) | uint((_2345.x == 0.0f) ? 0.0f : _2606);
                                uint _2618 = 1500u + _2598;
                                uint _2629 = (0u == (8u & _2609)) ? asuint(_2345.z) : 0u;
                                bool _2630 = 2047u != _2616;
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
                                if (_2630)
                                {
                                    uint _2640 = asuint(asfloat(table_lists.Load<uint>((min((((_164 + 480u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                                    uint _2641 = min(_2640, NULL_SLOT);
                                    uint _2650 = asuint(asfloat(view_shifts.Load<uint>((min((min(_2640, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                                    uint _2651 = _2616 * 32u;
                                    uint _2652 = _2651 + _2650;
                                    uint _2656 = min(((_2652 < _2650) ? _2651 : _2652), 2147483584u) >> 2u;
                                    float3 _2666 = asfloat(uint3(heap_ByteAddressBuffer(_2641).Load<uint>(_2656 * 4 + 0), heap_ByteAddressBuffer(_2641).Load<uint>((_2656 + 1u) * 4 + 0), heap_ByteAddressBuffer(_2641).Load<uint>((_2656 + 2u) * 4 + 0)));
                                    float _2667 = _2666.x;
                                    float _2668 = _2666.y;
                                    float _2669 = _2666.z;
                                    uint _2670 = _2651 + 12u;
                                    uint _2671 = _2670 + _2650;
                                    uint _2675 = min(((_2671 < _2650) ? _2670 : _2671), 2147483584u) >> 2u;
                                    float3 _2685 = asfloat(uint3(heap_ByteAddressBuffer(_2641).Load<uint>(_2675 * 4 + 0), heap_ByteAddressBuffer(_2641).Load<uint>((_2675 + 1u) * 4 + 0), heap_ByteAddressBuffer(_2641).Load<uint>((_2675 + 2u) * 4 + 0)));
                                    float _2686 = _2685.x;
                                    uint _2687 = asuint(_2686);
                                    float _2688 = _2685.y;
                                    uint _2689 = asuint(_2688);
                                    float _2690 = _2685.z;
                                    uint _2691 = asuint(_2690);
                                    precise float _2692 = _2668 * _2688;
                                    bool _2693 = _2668 == 0.0f;
                                    bool _2694 = _2688 == 0.0f;
                                    precise float _2699 = (-0.0f) - mad(_2669, _2690, mad(_2667, _2686, (_2693 || _2694) ? 0.0f : _2692));
                                    float _2700 = mad(_2688, _2699, _2668);
                                    float _2701 = mad(_2686, _2699, _2667);
                                    float _2702 = mad(_2690, _2699, _2669);
                                    precise float _2703 = _2700 * _2700;
                                    bool _2704 = _2700 == 0.0f;
                                    float _2708 = rsqrt(mad(_2702, _2702, mad(_2701, _2701, _2704 ? 0.0f : _2703)));
                                    precise float _2709 = _2700 * _2708;
                                    bool _2710 = _2708 == 0.0f;
                                    float _2712 = (_2704 || _2710) ? 0.0f : _2709;
                                    uint _2713 = asuint(_2712);
                                    precise float _2714 = _2702 * _2708;
                                    float _2717 = ((_2702 == 0.0f) || _2710) ? 0.0f : _2714;
                                    uint _2718 = asuint(_2717);
                                    precise float _2719 = _2690 * _2667;
                                    precise float _2724 = _2701 * _2708;
                                    float _2727 = ((_2701 == 0.0f) || _2710) ? 0.0f : _2724;
                                    uint _2728 = asuint(_2727);
                                    precise float _2729 = _2688 * _2669;
                                    precise float _2733 = (-0.0f) - (((_2690 == 0.0f) || (_2667 == 0.0f)) ? 0.0f : _2719);
                                    float _2734 = mad(_2686, _2669, _2733);
                                    precise float _2735 = (-0.0f) - ((_2694 || (_2669 == 0.0f)) ? 0.0f : _2729);
                                    float _2736 = mad(_2690, _2668, _2735);
                                    precise float _2737 = _2686 * _2668;
                                    precise float _2741 = _2734 * _2734;
                                    bool _2742 = _2734 == 0.0f;
                                    precise float _2744 = (-0.0f) - (((_2686 == 0.0f) || _2693) ? 0.0f : _2737);
                                    float _2745 = mad(_2688, _2667, _2744);
                                    float _2748 = rsqrt(mad(_2745, _2745, mad(_2736, _2736, _2742 ? 0.0f : _2741)));
                                    precise float _2749 = _2736 * _2748;
                                    bool _2751 = _2748 == 0.0f;
                                    float _2753 = ((_2736 == 0.0f) || _2751) ? 0.0f : _2749;
                                    uint _2754 = asuint(_2753);
                                    precise float _2755 = _2734 * _2748;
                                    float _2757 = (_2742 || _2751) ? 0.0f : _2755;
                                    uint _2758 = asuint(_2757);
                                    precise float _2759 = _2745 * _2748;
                                    float _2762 = ((_2745 == 0.0f) || _2751) ? 0.0f : _2759;
                                    uint _2763 = asuint(_2762);
                                    uint _40650;
                                    uint _40651;
                                    uint _40652;
                                    uint _40653;
                                    uint _40654;
                                    uint _40655;
                                    uint _40656;
                                    uint _40657;
                                    uint _40658;
                                    uint _40659;
                                    uint _40660;
                                    uint _40661;
                                    if (1.0f > _2345.z)
                                    {
                                        uint _2774 = asuint(asfloat(table_lists.Load<uint>((min((((_164 + 2112u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                                        bool _2776 = (_2774 >> 31u) != 0u;
                                        uint _2780 = min((_2776 ? HEAP_VIEW_SLOT : _2774), NULL_SLOT);
                                        uint _2784 = min(((_2776 ? (_2774 << 4u) : 0u) + 48u), 2147483584u) >> 2u;
                                        float4 _2792 = asfloat(uint4(_189, _189, heap_ByteAddressBuffer(_2780).Load<uint>((_2784 + 2u) * 4 + 0), heap_ByteAddressBuffer(_2780).Load<uint>((_2784 + 3u) * 4 + 0)));
                                        float _2793 = _2792.z;
                                        float _2794 = _2792.w;
                                        precise float _2808 = 1.0f - _2345.z;
                                        float _2809 = asfloat(_2550);
                                        precise float _2810 = _2794 * _2809;
                                        bool _2811 = _2794 == 0.0f;
                                        float _2815 = asfloat(_2551);
                                        precise float _2816 = _2794 * _2815;
                                        float4 _2822 = heap_Texture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((min((((_164 + 704u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0))), NULL_SLOT)).SampleLevel(_63, float2((_2811 || (_2809 == 0.0f)) ? 0.0f : _2810, (_2811 || (_2815 == 0.0f)) ? 0.0f : _2816), 0.0f);
                                        float _2826 = mad(_2822.y, 2.0f, -1.0f);
                                        float _2827 = mad(_2822.x, 2.0f, -1.0f);
                                        precise float _2828 = _2793 * _2826;
                                        bool _2829 = _2793 == 0.0f;
                                        float _2832 = (_2829 || (_2826 == 0.0f)) ? 0.0f : _2828;
                                        precise float _2833 = _2793 * _2827;
                                        float _2836 = (_2829 || (_2827 == 0.0f)) ? 0.0f : _2833;
                                        precise float _2837 = _2832 * _2757;
                                        bool _2838 = _2832 == 0.0f;
                                        precise float _2842 = _2832 * _2753;
                                        precise float _2846 = _2832 * _2762;
                                        float _2853 = mad(mad(_2836, _2712, (_2838 || (_2757 == 0.0f)) ? 0.0f : _2837), _2808, _1263);
                                        float _2854 = mad(mad(_2836, _2727, (_2838 || (_2753 == 0.0f)) ? 0.0f : _2842), _2808, _1259);
                                        float _2855 = mad(mad(_2836, _2717, (_2838 || (_2762 == 0.0f)) ? 0.0f : _2846), _2808, _1268);
                                        precise float _2856 = _2853 * _2853;
                                        bool _2857 = _2853 == 0.0f;
                                        float _2861 = rsqrt(mad(_2855, _2855, mad(_2854, _2854, _2857 ? 0.0f : _2856)));
                                        precise float _2862 = _2853 * _2861;
                                        bool _2863 = _2861 == 0.0f;
                                        precise float _2867 = _2854 * _2861;
                                        precise float _2872 = _2855 * _2861;
                                        _40650 = _2728;
                                        _40651 = _2718;
                                        _40652 = _2713;
                                        _40653 = _2687;
                                        _40654 = _2689;
                                        _40655 = _2691;
                                        _40656 = asuint(((_2854 == 0.0f) || _2863) ? 0.0f : _2867);
                                        _40657 = asuint((_2857 || _2863) ? 0.0f : _2862);
                                        _40658 = asuint(((_2855 == 0.0f) || _2863) ? 0.0f : _2872);
                                        _40659 = _2754;
                                        _40660 = _2763;
                                        _40661 = _2758;
                                    }
                                    else
                                    {
                                        _40650 = _2728;
                                        _40651 = _2718;
                                        _40652 = _2713;
                                        _40653 = _2687;
                                        _40654 = _2689;
                                        _40655 = _2691;
                                        _40656 = _1260;
                                        _40657 = _1264;
                                        _40658 = _1269;
                                        _40659 = _2754;
                                        _40660 = _2763;
                                        _40661 = _2758;
                                    }
                                    _2877 = _40650;
                                    _2878 = _40651;
                                    _2879 = _40652;
                                    _2880 = _40653;
                                    _2881 = _40654;
                                    _2882 = _40655;
                                    _2883 = _40656;
                                    _2884 = _40657;
                                    _2885 = _40658;
                                    _2886 = _40659;
                                    _2887 = _40660;
                                    _2888 = _40661;
                                }
                                else
                                {
                                    _2877 = 1065353216u;
                                    _2878 = 0u;
                                    _2879 = 0u;
                                    _2880 = 0u;
                                    _2881 = 0u;
                                    _2882 = 1065353216u;
                                    _2883 = _1260;
                                    _2884 = _1264;
                                    _2885 = _1269;
                                    _2886 = 0u;
                                    _2887 = 0u;
                                    _2888 = 1065353216u;
                                }
                                float _2890 = asfloat(_2884);
                                precise float _2891 = asfloat(_2548) - _2890;
                                float _2892 = asfloat(_2883);
                                precise float _2893 = _2306 - _2892;
                                float _2894 = asfloat(_2885);
                                precise float _2895 = _2315 - _2894;
                                float _2896 = asfloat(_2629);
                                float _2899 = mad(_2891, _2294, _2890);
                                float _2900 = mad(_2893, _2294, _2892);
                                float _2901 = mad(_2895, _2294, _2894);
                                precise float _2903 = _2899 * _2899;
                                bool _2904 = _2899 == 0.0f;
                                float _2908 = rsqrt(mad(_2901, _2901, mad(_2900, _2900, _2904 ? 0.0f : _2903)));
                                precise float _2909 = _2908 * _2900;
                                bool _2910 = _2908 == 0.0f;
                                precise float _2915 = _2908 * _2899;
                                precise float _2919 = _2908 * _2901;
                                uint _3080;
                                uint _3081;
                                uint _3082;
                                uint _3083;
                                uint _3084;
                                uint _3085;
                                uint _3086;
                                if ((0.01960784383118152618408203125f < _2896) ? (!_2630) : true)
                                {
                                    _3080 = _2629;
                                    _3081 = _2878;
                                    _3082 = 1u | _2549;
                                    _3083 = _2880;
                                    _3084 = _1260;
                                    _3085 = _1264;
                                    _3086 = _1269;
                                }
                                else
                                {
                                    float _2927 = mad(asfloat(_2551), 2.0f, -1.0f);
                                    float _2929 = mad(asfloat(_2550), 2.0f, -1.0f);
                                    uint _2938 = asuint(asfloat(table_lists.Load<uint>((min((((_164 + 2112u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                                    bool _2940 = (_2938 >> 31u) != 0u;
                                    uint _2944 = min((_2940 ? HEAP_VIEW_SLOT : _2938), NULL_SLOT);
                                    uint _2948 = min(((_2940 ? (_2938 << 4u) : 0u) + 80u), 2147483584u) >> 2u;
                                    float3 _2958 = asfloat(uint3(heap_ByteAddressBuffer(_2944).Load<uint>(_2948 * 4 + 0), heap_ByteAddressBuffer(_2944).Load<uint>((_2948 + 1u) * 4 + 0), heap_ByteAddressBuffer(_2944).Load<uint>((_2948 + 2u) * 4 + 0)));
                                    float _2959 = _2958.x;
                                    float _2960 = _2958.y;
                                    float _2961 = _2958.z;
                                    precise float _2964 = _2927 * _2927;
                                    float _2967 = asfloat(_2879);
                                    precise float _2968 = _2967 * _2929;
                                    bool _2970 = _2929 == 0.0f;
                                    float _2973 = asfloat(_2877);
                                    precise float _2974 = _2973 * _2929;
                                    float _2980 = mad(asfloat(_2888), _2927, ((_2967 == 0.0f) || _2970) ? 0.0f : _2968);
                                    float _2981 = asfloat(_2878);
                                    precise float _2982 = _2981 * _2929;
                                    float _2987 = mad(asfloat(_2886), _2927, ((_2973 == 0.0f) || _2970) ? 0.0f : _2974);
                                    float _2988 = sqrt(mad(_2929, _2929, (_2927 == 0.0f) ? 0.0f : _2964));
                                    precise float _2989 = _2980 * _2980;
                                    float _2993 = mad(asfloat(_2887), _2927, ((_2981 == 0.0f) || _2970) ? 0.0f : _2982);
                                    precise float _2995 = _2959 * _2988;
                                    float _3002 = log2(clamp(((_2959 == 0.0f) || (_2988 == 0.0f)) ? 0.0f : _2995, 0.0f, 1.0f));
                                    float _3003 = rsqrt(mad(_2993, _2993, mad(_2987, _2987, (_2980 == 0.0f) ? 0.0f : _2989)));
                                    precise float _3004 = _2961 * _3002;
                                    precise float _3009 = (-0.0f) - _2980;
                                    float _3010 = asfloat(_2881);
                                    precise float _3011 = (-0.0f) - _3010;
                                    float _3012 = mad(_3009, _3003, _3011);
                                    precise float _3015 = (-0.0f) - _2987;
                                    float _3016 = asfloat(_2880);
                                    precise float _3017 = (-0.0f) - _3016;
                                    float _3018 = mad(_3015, _3003, _3017);
                                    precise float _3019 = (-0.0f) - _2993;
                                    float _3020 = asfloat(_2882);
                                    precise float _3021 = (-0.0f) - _3020;
                                    float _3022 = mad(_3019, _3003, _3021);
                                    precise float _3023 = _2960 * _3012;
                                    bool _3024 = _2960 == 0.0f;
                                    precise float _3029 = _2960 * _3018;
                                    precise float _3034 = _2960 * _3022;
                                    precise float _3039 = (-0.0f) - exp2(((_2961 == 0.0f) || (_3002 == 0.0f)) ? 0.0f : _3004);
                                    float _3040 = mad(_3039, (_3024 || (_3012 == 0.0f)) ? 0.0f : _3023, mad(_2960, _3012, _3010));
                                    float _3041 = mad(_3039, (_3024 || (_3018 == 0.0f)) ? 0.0f : _3029, mad(_2960, _3018, _3016));
                                    float _3043 = mad(_3039, (_3024 || (_3022 == 0.0f)) ? 0.0f : _3034, mad(_2960, _3022, _3020));
                                    precise float _3044 = _3040 * _3040;
                                    float _3049 = rsqrt(mad(_3043, _3043, mad(_3041, _3041, (_3040 == 0.0f) ? 0.0f : _3044)));
                                    precise float _3050 = (-0.0f) - _1263;
                                    precise float _3052 = (-0.0f) - _1259;
                                    float _3055 = mad(mad(_3040, _3049, _3050), _2896, _1263);
                                    float _3056 = mad(mad(_3041, _3049, _3052), _2896, _1259);
                                    float _3057 = mad(mad(_3043, _3049, _1292), _2896, _1268);
                                    precise float _3058 = _3055 * _3055;
                                    bool _3059 = _3055 == 0.0f;
                                    float _3063 = rsqrt(mad(_3057, _3057, mad(_3056, _3056, _3059 ? 0.0f : _3058)));
                                    precise float _3065 = _3056 * _3063;
                                    bool _3067 = _3063 == 0.0f;
                                    precise float _3071 = _3055 * _3063;
                                    precise float _3075 = _3057 * _3063;
                                    _3080 = asuint(_3063);
                                    _3081 = asuint(_3012);
                                    _3082 = 2053u | _2549;
                                    _3083 = asuint(_3041);
                                    _3084 = asuint(((_3056 == 0.0f) || _3067) ? 0.0f : _3065);
                                    _3085 = asuint((_3059 || _3067) ? 0.0f : _3071);
                                    _3086 = asuint(((_3057 == 0.0f) || _3067) ? 0.0f : _3075);
                                }
                                _40635 = asuint((_2910 || _2904) ? 0.0f : _2915);
                                _40636 = _3082;
                                _40638 = _3080;
                                _40639 = asuint(asfloat(heap_ByteAddressBuffer(_2589).Load<uint>((min(((_2618 < _2598) ? 1500u : _2618), 2147483584u) >> 2u) * 4 + 0)));
                                _40640 = (uint((_1141.x == 0.0f) ? 0.0f : _2599) >> 6u) & 1u;
                                _40641 = _2295;
                                _40642 = asuint((_2910 || (_2901 == 0.0f)) ? 0.0f : _2919);
                                _40643 = asuint((_2910 || (_2900 == 0.0f)) ? 0.0f : _2909);
                                _40644 = _3081;
                                _40645 = _3083;
                                _40646 = _3084;
                                _40647 = _3085;
                                _40648 = _3086;
                                _40649 = _2886;
                            }
                            else
                            {
                                _40635 = _2548;
                                _40636 = _2549;
                                _40638 = _1144;
                                _40639 = 0u;
                                _40640 = 0u;
                                _40641 = 0u;
                                _40642 = _2316;
                                _40643 = _2307;
                                _40644 = _2348;
                                _40645 = _2582;
                                _40646 = _1260;
                                _40647 = _1264;
                                _40648 = _1269;
                                _40649 = _2171;
                            }
                            _3101 = _40635;
                            _3102 = _40636;
                            _3103 = 0u;
                            _3104 = _40638;
                            _3105 = _40639;
                            _3106 = _40640;
                            _3107 = _40641;
                            _3108 = _40642;
                            _3109 = _40643;
                            _3110 = _40644;
                            _3111 = _40645;
                            _3112 = _40646;
                            _3113 = _40647;
                            _3114 = _40648;
                            _3115 = _40649;
                        }
                        else
                        {
                            _3101 = _2548;
                            _3102 = _2549;
                            _3103 = _2550;
                            _3104 = _1144;
                            _3105 = _2577;
                            _3106 = _1929;
                            _3107 = _2553;
                            _3108 = _2316;
                            _3109 = _2307;
                            _3110 = _2348;
                            _3111 = asuint(_2345.w);
                            _3112 = _1260;
                            _3113 = _1264;
                            _3114 = _1269;
                            _3115 = _2171;
                        }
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
                        uint _3184;
                        if (_2580)
                        {
                            _3174 = _3101;
                            _3175 = _3102;
                            _3176 = _3103;
                            _3177 = _3105;
                            _3178 = _3106;
                            _3179 = _3107;
                            _3180 = _3108;
                            _3181 = _3109;
                            _3182 = _3112;
                            _3183 = _3113;
                            _3184 = _3114;
                        }
                        else
                        {
                            float _3116 = asfloat(_3110);
                            precise float _3117 = 255.0f * _3116;
                            uint _3120 = 16u | _3102;
                            uint _3121 = uint((_3116 == 0.0f) ? 0.0f : _3117);
                            uint _3123 = 127u & _3121;
                            uint _3125 = (_3121 & 128u) | _2576;
                            bool _3126 = 0u != _3125;
                            float _3127 = asfloat(_3104);
                            precise float _3128 = 255.0f * _3127;
                            uint _3138 = _3126 ? (((_3126 ? uint(asfloat(_3126 ? asuint((_3127 == 0.0f) ? 0.0f : _3128) : _3125)) : _3125) >> 6u) & 1u) : 0u;
                            uint _40624;
                            uint _40625;
                            uint _40626;
                            uint _40627;
                            uint _40628;
                            uint _40629;
                            uint _40630;
                            uint _40631;
                            uint _40632;
                            uint _40633;
                            uint _40634;
                            if (_2579)
                            {
                                precise float _3140 = asfloat(_3101) - _1263;
                                precise float _3142 = asfloat(_3109) - _1259;
                                precise float _3144 = asfloat(_3108) - _1268;
                                float _3145 = asfloat(_2579 ? _2295 : 0u);
                                float _3146 = mad(_3145, _3140, _1263);
                                float _3147 = mad(_3145, _3142, _1259);
                                float _3148 = mad(_3145, _3144, _1268);
                                precise float _3149 = _3146 * _3146;
                                bool _3150 = _3146 == 0.0f;
                                float _3154 = rsqrt(mad(_3148, _3148, mad(_3147, _3147, _3150 ? 0.0f : _3149)));
                                precise float _3155 = _3154 * _3147;
                                bool _3156 = _3154 == 0.0f;
                                precise float _3161 = _3154 * _3146;
                                precise float _3165 = _3154 * _3148;
                                _40624 = asuint((_3156 || _3150) ? 0.0f : _3161);
                                _40625 = _3120;
                                _40626 = _3111;
                                _40627 = _3123;
                                _40628 = _3138;
                                _40629 = _2295;
                                _40630 = asuint((_3156 || (_3148 == 0.0f)) ? 0.0f : _3165);
                                _40631 = asuint((_3156 || (_3147 == 0.0f)) ? 0.0f : _3155);
                                _40632 = _1260;
                                _40633 = _1264;
                                _40634 = _1269;
                            }
                            else
                            {
                                _40624 = _3101;
                                _40625 = _3120;
                                _40626 = _3111;
                                _40627 = _3123;
                                _40628 = _3138;
                                _40629 = 0u;
                                _40630 = _3108;
                                _40631 = _3109;
                                _40632 = _1260;
                                _40633 = _1264;
                                _40634 = _1269;
                            }
                            _3174 = _40624;
                            _3175 = _40625;
                            _3176 = _40626;
                            _3177 = _40627;
                            _3178 = _40628;
                            _3179 = _40629;
                            _3180 = _40630;
                            _3181 = _40631;
                            _3182 = _40632;
                            _3183 = _40633;
                            _3184 = _40634;
                        }
                        uint _40610;
                        uint _40612;
                        uint _40614;
                        uint _40616;
                        uint _40618;
                        uint _40620;
                        uint _40622;
                        if ((0u != _3178) ? (!(0u != ((_3175 & 1024u) | _2576))) : true)
                        {
                            _40610 = _3175;
                            _40612 = _3177;
                            _40614 = _3176;
                            _40616 = _3182;
                            _40618 = _3183;
                            _40620 = _3184;
                            _40622 = _3115;
                        }
                        else
                        {
                            float _3193 = asfloat(_3183);
                            precise float _3194 = asfloat(_3174) - _3193;
                            float _3196 = asfloat(_3182);
                            precise float _3197 = asfloat(_3181) - _3196;
                            float _3198 = asfloat(_3179);
                            float _3199 = mad(_3198, _3194, _3193);
                            float _3201 = asfloat(_3184);
                            precise float _3202 = asfloat(_3180) - _3201;
                            float _3203 = mad(_3198, _3197, _3196);
                            precise float _3204 = _3199 * _3199;
                            bool _3205 = _3199 == 0.0f;
                            float _3207 = mad(_3198, _3202, _3201);
                            float _3210 = rsqrt(mad(_3207, _3207, mad(_3203, _3203, _3205 ? 0.0f : _3204)));
                            precise float _3211 = _3210 * _3203;
                            bool _3212 = _3210 == 0.0f;
                            precise float _3217 = _3210 * _3199;
                            precise float _3221 = _3210 * _3207;
                            _40610 = _3175;
                            _40612 = _3177;
                            _40614 = _3176;
                            _40616 = asuint((_3212 || (_3203 == 0.0f)) ? 0.0f : _3211);
                            _40618 = asuint((_3212 || _3205) ? 0.0f : _3217);
                            _40620 = asuint((_3212 || (_3207 == 0.0f)) ? 0.0f : _3221);
                            _40622 = _3115;
                        }
                        _40611 = _40610;
                        _40613 = _40612;
                        _40615 = _40614;
                        _40617 = _40616;
                        _40619 = _40618;
                        _40621 = _40620;
                        _40623 = _40622;
                    }
                    _3233 = _40611;
                    _3234 = _40613;
                    _3235 = _40615;
                    _3236 = _40617;
                    _3237 = _40619;
                    _3238 = _40621;
                    _3239 = _40623;
                }
                else
                {
                    _3233 = _1990;
                    _3234 = 0u;
                    _3235 = _1821;
                    _3236 = _1260;
                    _3237 = _1264;
                    _3238 = _1269;
                    _3239 = _2171;
                }
                precise float _3240 = _1574.x - _1576;
                float _3241 = mad(_3240, _1605, _1576);
                uint _3272;
                if (_1615)
                {
                    uint _3247 = asuint(asfloat(table_lists.Load<uint>((_169 >> 2u) * 4 + 0)));
                    bool _3249 = (_3247 >> 31u) != 0u;
                    uint _3253 = min((_3249 ? HEAP_VIEW_SLOT : _3247), NULL_SLOT);
                    uint _3257 = min(((_3249 ? (_3247 << 4u) : 0u) + 192u), 2147483584u) >> 2u;
                    float2 _3264 = asfloat(uint2(heap_ByteAddressBuffer(_3253).Load<uint>(_3257 * 4 + 0), heap_ByteAddressBuffer(_3253).Load<uint>((_3257 + 1u) * 4 + 0)));
                    float _3266 = _3264.y;
                    precise float _3267 = _3264.x - _3266;
                    precise float _3268 = _3266 - _3241;
                    _3272 = asuint(mad(mad(_3267, _1605, _3268), _1613, _3241));
                }
                else
                {
                    _3272 = asuint(_3241);
                }
                precise float _3273 = _1915 * _1263;
                bool _3274 = _1915 == 0.0f;
                float _3277 = asfloat(_3235);
                float _3280 = mad(_1925, _1268, mad(_1913, _1259, (_3274 || _1272) ? 0.0f : _3273));
                uint _15098;
                uint _15099;
                uint _15100;
                uint _15101;
                uint _15102;
                uint _15103;
                bool _39338;
                bool _40725;
                if (countbits(WaveActiveBallot((0.0f == _3277) ? (!(0.0f >= _3280)) : true).x) != 0u)
                {
                    float _3296 = asfloat(_3237);
                    precise float _3297 = _2324 * _3296;
                    bool _3304 = 0.0f < _3277;
                    float _3309 = mad(((_2290 == 0.0f) || _2319) ? 0.0f : _2325, asfloat(_3238), mad(((_2286 == 0.0f) || _2319) ? 0.0f : _2317, asfloat(_3236), ((_2324 == 0.0f) || (_3296 == 0.0f)) ? 0.0f : _3297));
                    precise float _3310 = _3309 * _3309;
                    float _3312 = (_3309 == 0.0f) ? 0.0f : _3310;
                    precise float _3313 = 0.0024999999441206455230712890625f * _1160;
                    uint _3320 = asuint(heap_Texture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((_292 >> 2u) * 4 + 0))), NULL_SLOT)).Load(int3(uint2(_415, _416), 0u)).y);
                    precise float _3321 = (-0.0f) - _3312;
                    float _3323 = clamp(mad(_3321, _3312, 1.0f), 0.0f, 1.0f);
                    uint _3328 = asuint(asfloat(table_lists.Load<uint>((_1850 >> 2u) * 4 + 0)));
                    bool _3330 = (_3328 >> 31u) != 0u;
                    uint _3334 = min((_3330 ? HEAP_VIEW_SLOT : _3328), NULL_SLOT);
                    uint _3338 = min(((_3330 ? (_3328 << 4u) : 0u) + 256u), 2147483584u) >> 2u;
                    float2 _3345 = asfloat(uint2(heap_ByteAddressBuffer(_3334).Load<uint>(_3338 * 4 + 0), heap_ByteAddressBuffer(_3334).Load<uint>((_3338 + 1u) * 4 + 0)));
                    float _3346 = _3345.x;
                    uint _3348 = 7u & _3320;
                    bool _3350 = 5u != _3348;
                    bool _3356 = 1u == (3u & _3320);
                    float _3357 = asfloat((_3304 && ((0u == (3104u & _3233)) && _3350)) ? 1000593162u : 981668463u);
                    float _3358 = mad((_1693 == 0.0f) ? 0.0f : _1700, _3357, _3357);
                    uint _3359 = _3356 ? 0u : asuint(_1163 ? 0.0f : _3313);
                    precise float _3360 = _3358 * _3323;
                    float _3364 = ((_3358 == 0.0f) || (_3323 == 0.0f)) ? 0.0f : _3360;
                    uint _3365 = asuint(_3364);
                    float _3373 = (((_3365 | _3359) & 2147483647u) == 0u) ? asfloat(_3365 & _3359) : max(_3364, asfloat(_3359));
                    uint _3375 = asuint(mad(_3373, _1259, _1165));
                    uint _3377 = asuint(mad(_3373, _1263, _1169));
                    uint _3379 = asuint(mad(_3373, _1268, _1242));
                    uint _3380 = _1615 ? 16u : 32u;
                    uint _3507;
                    if (_3346 <= _1160)
                    {
                        uint _3386 = asuint(asfloat(table_lists.Load<uint>((_968 >> 2u) * 4 + 0)));
                        uint _3387 = min(_3386, NULL_SLOT);
                        uint _3396 = asuint(asfloat(view_shifts.Load<uint>((min((min(_3386, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                        uint _3397 = 1532u + _3396;
                        uint _3407 = 1536u + _3396;
                        uint _3417 = 1520u + _3396;
                        float _3429 = float(asuint(asfloat(heap_ByteAddressBuffer(_3387).Load<uint>((min(((_3397 < _3396) ? 1532u : _3397), 2147483584u) >> 2u) * 4 + 0))) + _415);
                        float _3430 = float(asuint(asfloat(heap_ByteAddressBuffer(_3387).Load<uint>((min(((_3407 < _3396) ? 1536u : _3407), 2147483584u) >> 2u) * 4 + 0))) + _416);
                        precise float _3431 = 0.3333333432674407958984375f * _3429;
                        float _3434 = (_3429 == 0.0f) ? 0.0f : _3431;
                        precise float _3435 = 0.3333333432674407958984375f * _3430;
                        float _3437 = (_3430 == 0.0f) ? 0.0f : _3435;
                        float _3438 = frac(_3434);
                        float _3440 = (_3438 >= 1.0f) ? 0.999999940395355224609375f : _3438;
                        precise float _3442 = (-0.0f) - _3434;
                        precise float _3444 = (-0.0f) - _3440;
                        float _3445 = (_3434 >= _3442) ? _3440 : _3444;
                        float _3446 = frac(_3437);
                        float _3448 = (_3446 >= 1.0f) ? 0.999999940395355224609375f : _3446;
                        precise float _3449 = (-0.0f) - _3437;
                        precise float _3451 = 3.0f * _3445;
                        precise float _3454 = (-0.0f) - _3448;
                        uint _3459 = asuint(asfloat(heap_ByteAddressBuffer(_3387).Load<uint>((min(((_3417 < _3396) ? 1520u : _3417), 2147483584u) >> 2u) * 4 + 0))) + uint(int(mad(9.0f, (_3437 >= _3449) ? _3448 : _3454, (_3445 == 0.0f) ? 0.0f : _3451)));
                        uint _3467 = uint((954437177ull * uint64_t(_3459)) >> 32ull) >> 1u;
                        uint _3470 = _3459 - ((_3467 << 3u) + _3467);
                        bool _3471 = 0u != _3470;
                        float _3487 = asfloat(_3471 ? asuint(float((_3471 ? ((407331666u >> ((_3471 ? (28u & (_3471 ? ((_3470 << 2u) + 28u) : 1063675494u)) : 1063675494u) & 31u)) & 15u) : 1063675494u) & 255u)) : 1063675494u);
                        precise float _3488 = 0.100000001490116119384765625f * _3487;
                        precise float _3494 = _3345.y - _3346;
                        precise float _3495 = _1160 - _3346;
                        precise float _3496 = 1.0f / _3494;
                        precise float _3497 = _3495 * _3496;
                        _3507 = ((asfloat(_3471 ? asuint((_3487 == 0.0f) ? 0.0f : _3488) : 1063675494u) > clamp(((_3495 == 0.0f) || (_3496 == 0.0f)) ? 0.0f : _3497, 0.0f, 1.0f)) ? 0u : 128u) | _3380;
                    }
                    else
                    {
                        _3507 = _3380;
                    }
                    bool _3508 = 0.0f > _3280;
                    uint _3656;
                    uint _3657;
                    uint _3658;
                    if (_3304 ? (_3350 ? (!_3508) : true) : true)
                    {
                        _3656 = _3375;
                        _3657 = _3377;
                        _3658 = _3379;
                    }
                    else
                    {
                        uint _3582;
                        if (0u == _3348)
                        {
                            uint _3522 = asuint(asfloat(table_lists.Load<uint>((min((((_164 + 608u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                            uint _3523 = min(_3522, NULL_SLOT);
                            uint _3532 = asuint(asfloat(view_shifts.Load<uint>((min((min(_3522, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                            uint _3534 = (((uint((_1141.w == 0.0f) ? 0.0f : _1840) << 8u) | uint((_1141.z == 0.0f) ? 0.0f : _1837)) * 48u) + 12u;
                            uint _3535 = _3534 + _3532;
                            uint _3552 = asuint(asfloat(table_lists.Load<uint>((min((((_164 + 96u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                            uint _3553 = min(_3552, NULL_SLOT);
                            uint _3562 = asuint(asfloat(view_shifts.Load<uint>((min((min(_3552, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                            uint _3565 = ((asuint(asfloat(heap_ByteAddressBuffer(_3523).Load<uint>((min(((_3535 < _3532) ? _3534 : _3535), 2147483584u) >> 2u) * 4 + 0))) >> 16u) * 32u) + 24u;
                            uint _3566 = _3565 + _3562;
                            _3582 = (_3304 && (_3350 && (_3508 && (1u == (1u & (asuint(asfloat(heap_ByteAddressBuffer(_3553).Load<uint>((min(((_3566 < _3562) ? _3565 : _3566), 2147483584u) >> 2u) * 4 + 0))) >> 20u)))))) ? 4294967295u : 0u;
                        }
                        else
                        {
                            _3582 = 0u;
                        }
                        uint _40607;
                        uint _40608;
                        uint _40609;
                        if (4294967295u == _3582)
                        {
                            _40607 = _3375;
                            _40608 = _3377;
                            _40609 = _3379;
                        }
                        else
                        {
                            uint _3647;
                            if (0u != _3234)
                            {
                                uint _3597 = asuint(asfloat(table_lists.Load<uint>((min((((_164 + 640u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                                uint _3598 = min(_3597, NULL_SLOT);
                                uint _3607 = asuint(asfloat(view_shifts.Load<uint>((min((min(_3597, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                                precise float _3608 = 1.0f - _3277;
                                float _3609 = log2(_3608);
                                uint _3610 = _3234 * 48u;
                                uint _3611 = _3610 + 36u;
                                uint _3612 = _3611 + _3607;
                                float _3619 = asfloat(heap_ByteAddressBuffer(_3598).Load<uint>((min(((_3612 < _3607) ? _3611 : _3612), 2147483584u) >> 2u) * 4 + 0));
                                uint _3620 = _3610 + 40u;
                                uint _3621 = _3620 + _3607;
                                float _3628 = asfloat(heap_ByteAddressBuffer(_3598).Load<uint>((min(((_3621 < _3607) ? _3620 : _3621), 2147483584u) >> 2u) * 4 + 0));
                                uint _3629 = _3610 + 44u;
                                uint _3630 = _3629 + _3607;
                                precise float _3638 = _3609 * _3619;
                                precise float _3643 = asfloat(heap_ByteAddressBuffer(_3598).Load<uint>((min(((_3630 < _3607) ? _3629 : _3630), 2147483584u) >> 2u) * 4 + 0)) - _3628;
                                _3647 = asuint(mad(exp2(((_3609 == 0.0f) || (_3619 == 0.0f)) ? 0.0f : _3638), _3643, _3628));
                            }
                            else
                            {
                                _3647 = _3356 ? 1022739087u : 1036831949u;
                            }
                            precise float _3649 = (-0.0f) - asfloat(_3647);
                            _40607 = asuint(mad(_3649, _1259, _1165));
                            _40608 = asuint(mad(_3649, _1263, _1169));
                            _40609 = asuint(mad(_3649, _1268, _1242));
                        }
                        _3656 = _40607;
                        _3657 = _40608;
                        _3658 = _40609;
                    }
                    uint _3662 = min((((_164 + 256u) >> 5u) << 2u), 2147483584u);
                    float _3663 = abs(_3280);
                    uint _3665 = asuint(_3663);
                    float _3672 = asfloat(_1270 ? asuint(mad(0.5f, asfloat(_1270 ? asuint(((_1309 & 2147483647u) == 0u) ? asfloat(_1309) : min(_1305, _1306)) : asuint(_1253)), asfloat(_1270 ? asuint((_1336 == 0.0f) ? 0.0f : _1337) : 0u))) : 0u);
                    precise float _3673 = _3672 + _573;
                    uint _3674 = asuint(_3673);
                    precise float _3675 = 8.5f + _3672;
                    precise float _3677 = (-140.0f) + _1160;
                    precise float _3679 = 1.0f / ((((1036831949u | _3665) & 2147483647u) == 0u) ? asfloat(1036831949u & _3665) : max(0.100000001490116119384765625f, _3663));
                    uint4 _3680 = WaveActiveBallot(true);
                    precise float _3683 = 0.01666666753590106964111328125f * _3677;
                    float _3687 = clamp((_3677 == 0.0f) ? 0.0f : _3683, 0.0f, 1.0f);
                    float _3695 = (((981668463u | _3674) & 2147483647u) == 0u) ? asfloat(981668463u & _3674) : max(0.001000000047497451305389404296875f, _3673);
                    precise float _3696 = (-2.0f) * _3687;
                    precise float _3697 = _3696 + 3.0f;
                    precise float _3698 = _3687 * _3687;
                    float _3700 = (_3687 == 0.0f) ? 0.0f : _3698;
                    uint _3703 = _270 & 65535u;
                    precise float _3705 = (-5.0f) * _3700;
                    uint64_t _3713 = (uint64_t(_266) | (uint64_t(_3703) << 32ull)) >> 8ull;
                    uint _3715 = uint(_3713);
                    precise float _3718 = mad(0.20000000298023223876953125f, _3679, _3675) + _3695;
                    float _3719 = mad((_3700 == 0.0f) ? 0.0f : _3705, _3697, _3718);
                    uint _3720 = WaveReadLaneAt(_3715, firstbitlow(_3680.x));
                    uint _3727 = countbits((WaveGetLaneIndex() >= 32u) ? 4294967295u : ((1u << (WaveGetLaneIndex() & 31u)) - 1u));
                    uint64_t _3729 = uint64_t(_3720) << 8ull;
                    uint _3733 = uint(_3729) | 48u;
                    uint _3738 = min(((_3733 >> 16u) | ((uint(_3729 >> 32ull) & 255u) << 16u)), 2097151u);
                    uint _3741 = min((_3738 << 3u), 2147483584u) >> 2u;
                    float2 _3748 = asfloat(uint2(0u, 0u));
                    uint _3751 = asuint(_3748.x);
                    uint _3761 = min((_271 + _3751), NULL_SLOT);
                    uint _3771 = 1u;
                    bool _3772 = int(_3771) > int(0u);
                    uint4 _3773 = WaveActiveBallot(_3772);
                    uint _3774 = _3773.x;
                    uint _7091;
                    uint _7092;
                    uint _7093;
                    uint _7094;
                    uint _7095;
                    uint _7096;
                    uint _7097;
                    uint _7098;
                    uint _7099;
                    uint _7100;
                    bool _39340;
                    bool _40712;
                    if (_3772)
                    {
                        // site 0 (console E 0x1d08, X 0x2b80): the walk is a host ray query of scene0; the root load before
                        // it (header +48) is the constant 1. The header comment says what each value is.
                        {
                            float3 rq_origin = float3(asfloat(_3656), asfloat(_3657), asfloat(_3658));
                            float3 rq_direction = float3(_1913, _1915, _1925);
                            float rq_tmin = max(_3695, 0.0f);
                            float rq_tmax = asfloat(1166016512u);
                            bool rq_hit = false;
                            float rq_t = 0.0f;
                            float2 rq_bary = 0.0f.xx;
                            bool rq_front = false;
                            uint rq_count = 0u;
                            if ((rq_tmin < rq_tmax) && !isnan(_3695) && !any(isnan(rq_origin)) && !any(isnan(rq_direction)))
                            {
                                RayQuery<RAY_FLAG_ACCEPT_FIRST_HIT_AND_END_SEARCH | RAY_FLAG_SKIP_PROCEDURAL_PRIMITIVES> rq;
                                RayDesc rq_ray = { rq_origin, rq_tmin, rq_direction, rq_tmax };
                                rq.TraceRayInline(scene0, RAY_FLAG_ACCEPT_FIRST_HIT_AND_END_SEARCH | RAY_FLAG_SKIP_PROCEDURAL_PRIMITIVES, 0xE5u, rq_ray);
                                while (rq.Proceed())
                                {
                                    // the walk's stop (console 0x2aa4): the lane leaves where 65535u > its count of passes fails
                                    if (!(65535u > rq_count))
                                    {
                                        rq.Abort();
                                        break;
                                    }
                                    rq_count = rq_count + 1u;
                                    // a non-opaque candidate: the body decides; its commit ends the walk (accept-first)
                                    if ((rq.CandidateType() == CANDIDATE_NON_OPAQUE_TRIANGLE) && site0_commits(rq.CandidateTriangleRayT(),
                                        rq.CandidateInstanceID(), rq.CandidateInstanceContributionToHitGroupIndex(), rq.CandidateGeometryIndex(), _3662, _1913, _3656, _1915, _3657, _164, _1925, _3658, _64))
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
                            _7091 = rq_hit ? asuint(rq_bary.x) : 0u; // v38 BaryI
                            _7092 = rq_hit ? asuint(rq_bary.y) : 0u; // v39 BaryJ
                            _7093 = rq_count; // v42 count
                            _7094 = rq_hit ? 1u : 0u; // v43 Hit
                            _7095 = rq_hit ? 1u : 0u; // v44 Instance
                            _7096 = rq_hit ? asuint(rq_t) : 1166016512u; // v46 CommittedTOrEntry
                            _7097 = rq_hit ? (rq_front ? 254u : 255u) : 0u; // v48 HitKind
                            _7098 = _3234; // the walk's scratch: its value at E
                            _7099 = _3235; // the walk's scratch: its value at E
                            _7100 = _3239; // the walk's scratch: its value at E
                            _40712 = false; // as at a walk left normally
                            _39340 = true; // as at a walk left normally
                        }
                    }
                    else
                    {
                        _7091 = 0u;
                        _7092 = 0u;
                        _7093 = 0u;
                        _7094 = 0u;
                        _7095 = 0u;
                        _7096 = 1166016512u;
                        _7097 = 0u;
                        _7098 = _3234;
                        _7099 = _3235;
                        _7100 = _3239;
                        _40712 = false;
                        _39340 = true;
                    }
                    uint _40150;
                    uint _40154;
                    uint _40158;
                    uint _40162;
                    uint _40166;
                    uint _40170;
                    bool _40724;
                    bool _40750;
                    if (_39340)
                    {
                        uint _10620;
                        uint _10621;
                        uint _10622;
                        uint _10623;
                        uint _10624;
                        uint _10625;
                        uint _10626;
                        uint _10627;
                        uint _10628;
                        uint _10629;
                        uint _10630;
                        uint _10631;
                        uint _10632;
                        bool _39351;
                        bool _40718;
                        if (0u != _7094)
                        {
                            uint _7103 = _266 & 4294967040u;
                            uint _7104 = _3703 & 255u;
                            uint64_t _7106 = uint64_t(_7095 >> 3u) << 6ull;
                            uint _7107 = uint(_7106);
                            uint _7110 = _7107 + _7103;
                            uint _7116 = 52u | _7110;
                            uint _7119 = (((_7104 + uint(_7106 >> 32ull)) + uint(_7110 < _7107)) & 255u) << 16u;
                            uint _7121 = min(((_7116 >> 16u) | _7119), 2097151u);
                            uint _7124 = min((_7121 << 3u), 2147483584u) >> 2u;
                            float2 _7131 = asfloat(uint2(0u, 0u));
                            uint _7134 = asuint(_7131.x);
                            uint _7144 = min((_271 + _7134), NULL_SLOT);
                            uint _7151 = rt_contribution;
                            uint _7247;
                            uint _7248;
                            if (!(0u != _7095))
                            {
                                _7247 = 0u;
                                _7248 = _7098;
                            }
                            else
                            {
                                uint _7156 = 60u | _7110;
                                uint _7159 = min(((_7156 >> 16u) | _7119), 2097151u);
                                uint _7162 = min((_7159 << 3u), 2147483584u) >> 2u;
                                float2 _7169 = asfloat(uint2(0u, 0u));
                                uint _7172 = asuint(_7169.x);
                                uint _7182 = min((_271 + _7172), NULL_SLOT);
                                uint _7189 = 0u;
                                uint64_t _7194 = uint64_t(_7094 >> 3u) << 6ull;
                                uint _7197 = uint(_7194 >> 32ull);
                                uint64_t _7199 = uint64_t(asuint(asfloat(_7189))) << 8ull;
                                uint _7200 = uint(_7199);
                                uint _7203 = _7200 + uint(_7194);
                                uint _7208 = 48u | _7203;
                                uint _7213 = min(((_7208 >> 16u) | ((((uint(_7199 >> 32ull) + _7197) + uint(_7203 < _7200)) & 255u) << 16u)), 2097151u);
                                uint _7216 = min((_7213 << 3u), 2147483584u) >> 2u;
                                float2 _7223 = asfloat(uint2(0u, 0u));
                                uint _7226 = asuint(_7223.x);
                                uint _7236 = min((_271 + _7226), NULL_SLOT);
                                _7247 = asuint(asfloat((rt_geometry << 8u))) >> 8u;
                                _7248 = _7197;
                            }
                            bool _7249 = 254u != _7097;
                            float _7250 = asfloat(_7096);
                            bool _7251 = 0.4000000059604644775390625f > _7250;
                            uint _7253 = _7247 + (16383u & asuint(asfloat(_7151)));
                            uint _40323;
                            uint _40326;
                            uint _40329;
                            uint _40332;
                            uint _40335;
                            uint _40338;
                            uint _40341;
                            uint _40344;
                            uint _40347;
                            uint _40350;
                            uint _40353;
                            uint _40356;
                            uint _40359;
                            bool _40717;
                            bool _40755;
                            if (_7249 ? (!_7251) : true)
                            {
                                _40323 = _7096;
                                _40326 = _7091;
                                _40329 = _7092;
                                _40332 = _7093;
                                _40335 = _7094;
                                _40338 = _7095;
                                _40341 = _7253;
                                _40344 = _7096;
                                _40347 = _7248;
                                _40350 = _7099;
                                _40353 = _7100;
                                _40356 = 0u;
                                _40359 = 0u;
                                _40717 = _40712;
                                _40755 = true;
                            }
                            else
                            {
                                uint _7256 = _7253 * 116u;
                                uint _7261 = asuint(asfloat(table_lists.Load<uint>((_3662 >> 2u) * 4 + 0)));
                                uint _7269 = asuint(asfloat(view_shifts.Load<uint>((min((min(_7261, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                                uint _7270 = _7256 + _7269;
                                uint _7273 = min(_7261, NULL_SLOT);
                                uint _40322;
                                uint _40325;
                                uint _40328;
                                uint _40331;
                                uint _40334;
                                uint _40337;
                                uint _40340;
                                uint _40343;
                                uint _40346;
                                uint _40349;
                                uint _40352;
                                uint _40355;
                                uint _40358;
                                bool _40716;
                                bool _40754;
                                if (1u == (1u & (asuint(asfloat(heap_ByteAddressBuffer(_7273).Load<uint>((min(((_7270 < _7269) ? _7256 : _7270), 2147483584u) >> 2u) * 4 + 0))) >> 13u)))
                                {
                                    bool _7284 = _7249 && _7251;
                                    uint4 _7285 = WaveActiveBallot(_7284);
                                    uint _7288 = WaveReadLaneAt(_3715, firstbitlow(_7285.x));
                                    precise float _7289 = 0.001000000047497451305389404296875f + _7250;
                                    uint64_t _7291 = uint64_t(_7288) << 8ull;
                                    float _7296 = mad(_7289, _1925, asfloat(_3658));
                                    uint _7297 = uint(_7291) | 48u;
                                    float _7299 = mad(_7289, _1915, asfloat(_3657));
                                    uint _7304 = min(((_7297 >> 16u) | ((uint(_7291 >> 32ull) & 255u) << 16u)), 2097151u);
                                    uint _7307 = min((_7304 << 3u), 2147483584u) >> 2u;
                                    float2 _7314 = asfloat(uint2(0u, 0u));
                                    uint _7317 = asuint(_7314.x);
                                    uint _7327 = min((_271 + _7317), NULL_SLOT);
                                    uint _7336 = 1u;
                                    float _7338 = mad(_7289, _1913, asfloat(_3656));
                                    bool _7339 = int(_7336) > int(0u);
                                    uint4 _7342 = WaveActiveBallot(_7249 && (_7251 && _7339));
                                    uint _7343 = _7342.x;
                                    uint _10596;
                                    uint _10597;
                                    uint _10598;
                                    uint _10599;
                                    uint _10600;
                                    uint _10601;
                                    uint _10602;
                                    uint _10603;
                                    uint _10604;
                                    uint _10605;
                                    uint _10606;
                                    bool _39353;
                                    bool _40715;
                                    if (_7339)
                                    {
                                        // site 1 (console E 0x2d60, X 0x3ba8): the walk is a host ray query of scene0; the root load before
                                        // it (header +48) is the constant 1. The header comment says what each value is.
                                        {
                                            float3 rq_origin = float3(_7338, _7299, _7296);
                                            float3 rq_direction = float3(_1913, _1915, _1925);
                                            float rq_tmin = max(_3695, 0.0f);
                                            float rq_tmax = asfloat(1166016512u);
                                            bool rq_hit = false;
                                            float rq_t = 0.0f;
                                            float2 rq_bary = 0.0f.xx;
                                            bool rq_front = false;
                                            uint rq_count = 0u;
                                            if ((rq_tmin < rq_tmax) && !isnan(_3695) && !any(isnan(rq_origin)) && !any(isnan(rq_direction)))
                                            {
                                                RayQuery<RAY_FLAG_ACCEPT_FIRST_HIT_AND_END_SEARCH | RAY_FLAG_SKIP_PROCEDURAL_PRIMITIVES> rq;
                                                RayDesc rq_ray = { rq_origin, rq_tmin, rq_direction, rq_tmax };
                                                rq.TraceRayInline(scene0, RAY_FLAG_ACCEPT_FIRST_HIT_AND_END_SEARCH | RAY_FLAG_SKIP_PROCEDURAL_PRIMITIVES, 0xE5u, rq_ray);
                                                while (rq.Proceed())
                                                {
                                                    // the walk's stop (console 0x3ad4): the lane leaves where 65535u > its count of passes fails
                                                    if (!(65535u > rq_count))
                                                    {
                                                        rq.Abort();
                                                        break;
                                                    }
                                                    rq_count = rq_count + 1u;
                                                    // a non-opaque candidate: the body decides; its commit ends the walk (accept-first)
                                                    if ((rq.CandidateType() == CANDIDATE_NON_OPAQUE_TRIANGLE) && site1_commits(rq.CandidateTriangleRayT(),
                                                        rq.CandidateInstanceID(), rq.CandidateInstanceContributionToHitGroupIndex(), rq.CandidateGeometryIndex(), _3662, _1913, _7338, _1915, _7299, _164, _1925, _7296, _64))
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
                                            _10596 = rq_hit ? asuint(rq_bary.x) : _7091; // v38 BaryI
                                            _10597 = rq_hit ? asuint(rq_bary.y) : _7092; // v39 BaryJ
                                            _10598 = rq_count; // v42 count
                                            _10599 = rq_hit ? 1u : 0u; // v43 Hit
                                            _10600 = rq_hit ? 1u : 0u; // v44 Instance
                                            _10601 = rq_hit ? asuint(rq_t) : 1166016512u; // v49 CommittedTOrEntry
                                            _10602 = _7248; // the walk's scratch: its value at E
                                            _10603 = _7099; // the walk's scratch: its value at E
                                            _10604 = _7100; // the walk's scratch: its value at E
                                            _10605 = 0u; // the walk's scratch: its value at E
                                            _10606 = 0u; // the walk's scratch: its value at E
                                            _40715 = _40712; // as at a walk left normally
                                            _39353 = true; // as at a walk left normally
                                        }
                                    }
                                    else
                                    {
                                        _10596 = _7091;
                                        _10597 = _7092;
                                        _10598 = 0u;
                                        _10599 = 0u;
                                        _10600 = 0u;
                                        _10601 = 1166016512u;
                                        _10602 = _7248;
                                        _10603 = _7099;
                                        _10604 = _7100;
                                        _10605 = 0u;
                                        _10606 = 0u;
                                        _40715 = _40712;
                                        _39353 = true;
                                    }
                                    uint _40321;
                                    uint _40324;
                                    uint _40327;
                                    uint _40330;
                                    uint _40333;
                                    uint _40336;
                                    uint _40339;
                                    uint _40342;
                                    uint _40345;
                                    uint _40348;
                                    uint _40351;
                                    uint _40354;
                                    uint _40357;
                                    bool _40753;
                                    if (_39353)
                                    {
                                        _40321 = 3296329728u;
                                        _40324 = _10596;
                                        _40327 = _10597;
                                        _40330 = _10598;
                                        _40333 = _10599;
                                        _40336 = _10600;
                                        _40339 = _7253;
                                        _40342 = _10601;
                                        _40345 = _10602;
                                        _40348 = _10603;
                                        _40351 = _10604;
                                        _40354 = _10605;
                                        _40357 = _10606;
                                        _40753 = true;
                                    }
                                    else
                                    {
                                        _40321 = _189;
                                        _40324 = _189;
                                        _40327 = _189;
                                        _40330 = _189;
                                        _40333 = _189;
                                        _40336 = _189;
                                        _40339 = _189;
                                        _40342 = _189;
                                        _40345 = _189;
                                        _40348 = _189;
                                        _40351 = _189;
                                        _40354 = _189;
                                        _40357 = _189;
                                        _40753 = false;
                                    }
                                    _40322 = _40321;
                                    _40325 = _40324;
                                    _40328 = _40327;
                                    _40331 = _40330;
                                    _40334 = _40333;
                                    _40337 = _40336;
                                    _40340 = _40339;
                                    _40343 = _40342;
                                    _40346 = _40345;
                                    _40349 = _40348;
                                    _40352 = _40351;
                                    _40355 = _40354;
                                    _40358 = _40357;
                                    _40716 = _40715;
                                    _40754 = _40753;
                                }
                                else
                                {
                                    _40322 = _7096;
                                    _40325 = _7091;
                                    _40328 = _7092;
                                    _40331 = _7093;
                                    _40334 = _7094;
                                    _40337 = _7095;
                                    _40340 = _7253;
                                    _40343 = _7096;
                                    _40346 = _7248;
                                    _40349 = _7099;
                                    _40352 = _7100;
                                    _40355 = 0u;
                                    _40358 = 0u;
                                    _40716 = _40712;
                                    _40754 = true;
                                }
                                _40323 = _40322;
                                _40326 = _40325;
                                _40329 = _40328;
                                _40332 = _40331;
                                _40335 = _40334;
                                _40338 = _40337;
                                _40341 = _40340;
                                _40344 = _40343;
                                _40347 = _40346;
                                _40350 = _40349;
                                _40353 = _40352;
                                _40356 = _40355;
                                _40359 = _40358;
                                _40717 = _40716;
                                _40755 = _40754;
                            }
                            _10620 = _40323;
                            _10621 = _40326;
                            _10622 = _40329;
                            _10623 = _40332;
                            _10624 = _40335;
                            _10625 = _40338;
                            _10626 = _40341;
                            _10627 = _40344;
                            _10628 = _40347;
                            _10629 = _40350;
                            _10630 = _40353;
                            _10631 = _40356;
                            _10632 = _40359;
                            _40718 = _40717;
                            _39351 = _40755;
                        }
                        else
                        {
                            _10620 = 3296329728u;
                            _10621 = _7091;
                            _10622 = _7092;
                            _10623 = _7093;
                            _10624 = _7094;
                            _10625 = _7095;
                            _10626 = 0u;
                            _10627 = _7096;
                            _10628 = _7098;
                            _10629 = _7099;
                            _10630 = _7100;
                            _10631 = 0u;
                            _10632 = 0u;
                            _40718 = _40712;
                            _39351 = true;
                        }
                        uint _40149;
                        uint _40153;
                        uint _40157;
                        uint _40161;
                        uint _40165;
                        uint _40169;
                        bool _40723;
                        bool _40749;
                        if (_39351)
                        {
                            uint _14132;
                            uint _14133;
                            uint _14134;
                            uint _14135;
                            uint _14136;
                            uint _14137;
                            uint _14138;
                            uint _14139;
                            uint _14140;
                            uint _14141;
                            bool _39363;
                            bool _40722;
                            if (0u == _10624)
                            {
                                uint4 _10634 = WaveActiveBallot(true);
                                uint _10637 = 516u | _3507;
                                uint _10639 = _273 & 65535u;
                                uint64_t _10644 = (uint64_t(_272) | (uint64_t(_10639) << 32ull)) >> 8ull;
                                uint _10645 = uint(_10644);
                                uint _10647 = uint(_10644 >> 32ull);
                                uint _10648 = WaveReadLaneAt(_10645, firstbitlow(_10634.x));
                                uint64_t _10650 = uint64_t(_10648) << 8ull;
                                uint _10654 = uint(_10650) | 48u;
                                uint _10659 = min(((_10654 >> 16u) | ((uint(_10650 >> 32ull) & 255u) << 16u)), 2097151u);
                                uint _10662 = min((_10659 << 3u), 2147483584u) >> 2u;
                                float2 _10669 = asfloat(uint2(0u, 0u));
                                uint _10672 = asuint(_10669.x);
                                uint _10682 = min((_271 + _10672), NULL_SLOT);
                                uint _10691 = 1u;
                                bool _10692 = int(_10691) > int(0u);
                                uint4 _10693 = WaveActiveBallot(_10692);
                                uint _10694 = _10693.x;
                                uint _40180;
                                uint _40182;
                                uint _40184;
                                uint _40186;
                                uint _40188;
                                uint _40190;
                                uint _40192;
                                uint _40194;
                                uint _40196;
                                uint _40198;
                                bool _40721;
                                bool _40759;
                                if (_10692)
                                {
                                    // site 2 (console E 0x3ca0, X 0x4b70): the walk is a host ray query of scene1; the root load before
                                    // it (header +48) is the constant 1. The header comment says what each value is.
                                    {
                                        float3 rq_origin = float3(asfloat(_3656), asfloat(_3657), asfloat(_3658));
                                        float3 rq_direction = float3(_1913, _1915, _1925);
                                        float rq_tmin = max(_3719, 0.0f);
                                        float rq_tmax = asfloat(1166016512u);
                                        bool rq_hit = false;
                                        float rq_t = 0.0f;
                                        float2 rq_bary = 0.0f.xx;
                                        bool rq_front = false;
                                        uint rq_count = 0u;
                                        if ((rq_tmin < rq_tmax) && !isnan(_3719) && !any(isnan(rq_origin)) && !any(isnan(rq_direction)))
                                        {
                                            RayQuery<RAY_FLAG_ACCEPT_FIRST_HIT_AND_END_SEARCH | RAY_FLAG_SKIP_PROCEDURAL_PRIMITIVES> rq;
                                            RayDesc rq_ray = { rq_origin, rq_tmin, rq_direction, rq_tmax };
                                            rq.TraceRayInline(scene1, _10637, 0xA0u, rq_ray);
                                            while (rq.Proceed())
                                            {
                                                // the walk's stop (console 0x4a9c): the lane leaves where 65535u > its count of passes fails
                                                if (!(65535u > rq_count))
                                                {
                                                    rq.Abort();
                                                    break;
                                                }
                                                rq_count = rq_count + 1u;
                                                // a non-opaque candidate: the body decides; its commit ends the walk (accept-first)
                                                if ((rq.CandidateType() == CANDIDATE_NON_OPAQUE_TRIANGLE) && site2_commits(rq.CandidateTriangleRayT(),
                                                    rq.CandidateInstanceID(), rq.CandidateInstanceContributionToHitGroupIndex(), rq.CandidateGeometryIndex(), _3662, _1913, _3656, _1915, _3657, _164, _1925, _3658, _64))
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
                                        _40180 = rq_hit ? asuint(rq_bary.x) : _10621; // v38 BaryI
                                        _40182 = rq_hit ? asuint(rq_bary.y) : _10622; // v39 BaryJ
                                        _40184 = rq_count; // v42 count
                                        _40186 = rq_hit ? 1u : 0u; // v43 Hit
                                        _40188 = rq_hit ? 1u : 0u; // v44 Instance
                                        _40190 = rq_hit ? asuint(rq_t) : 1166016512u; // v46 CommittedTOrEntry
                                        _40192 = _10645; // the walk's scratch: its value at E
                                        _40194 = _10647; // the walk's scratch: its value at E
                                        _40196 = _10629; // the walk's scratch: its value at E
                                        _40198 = _10630; // the walk's scratch: its value at E
                                        _40721 = _40718; // as at a walk left normally
                                        _40759 = true; // as at a walk left normally
                                    }
                                }
                                else
                                {
                                    _40180 = _10621;
                                    _40182 = _10622;
                                    _40184 = 0u;
                                    _40186 = 0u;
                                    _40188 = 0u;
                                    _40190 = 1166016512u;
                                    _40192 = _10645;
                                    _40194 = _10647;
                                    _40196 = _10629;
                                    _40198 = _10630;
                                    _40721 = _40718;
                                    _40759 = true;
                                }
                                _14132 = _40180;
                                _14133 = _40182;
                                _14134 = _40184;
                                _14135 = _40186;
                                _14136 = _40188;
                                _14137 = _40190;
                                _14138 = _40192;
                                _14139 = _40194;
                                _14140 = _40196;
                                _14141 = _40198;
                                _40722 = _40721;
                                _39363 = _40759;
                            }
                            else
                            {
                                _14132 = _10621;
                                _14133 = _10622;
                                _14134 = _10623;
                                _14135 = _10624;
                                _14136 = _10625;
                                _14137 = _10627;
                                _14138 = _3715;
                                _14139 = uint(_3713 >> 32ull);
                                _14140 = _10629;
                                _14141 = _10630;
                                _40722 = _40718;
                                _39363 = true;
                            }
                            uint _40148;
                            uint _40152;
                            uint _40156;
                            uint _40160;
                            uint _40164;
                            uint _40168;
                            bool _40748;
                            if (_39363)
                            {
                                bool _14143 = 65534u < _14134;
                                bool _14147 = 0u != _14135;
                                bool _14149 = 0u != (_14147 ? ((4u > (4u & _14135)) ? 1u : 2u) : 0u);
                                uint _14426;
                                uint _14427;
                                uint _14428;
                                uint _14429;
                                uint _14430;
                                uint _14431;
                                if (_14143 ? false : (!_14149))
                                {
                                    _14426 = 0u;
                                    _14427 = 0u;
                                    _14428 = 0u;
                                    _14429 = _10620;
                                    _14430 = 0u;
                                    _14431 = _10626;
                                }
                                else
                                {
                                    uint64_t _14157 = (uint64_t(_14138) | (uint64_t(_14139) << 32ull)) << 8ull;
                                    uint64_t _14162 = uint64_t(_14136 >> 3u) << 6ull;
                                    uint _14163 = uint(_14162);
                                    uint _14167 = _14163 + uint(_14157);
                                    bool _14168 = _14167 < _14163;
                                    bool _14174 = 0u != _14136;
                                    uint _14175 = 52u | _14167;
                                    uint _14178 = (((uint(_14162 >> 32ull) + (255u & uint(_14157 >> 32ull))) + uint(_14143 ? _14168 : (_14149 && _14168))) & 255u) << 16u;
                                    uint _14180 = min(((_14175 >> 16u) | _14178), 2097151u);
                                    uint _14183 = min((_14180 << 3u), 2147483584u) >> 2u;
                                    float2 _14190 = asfloat(uint2(0u, 0u));
                                    uint _14193 = asuint(_14190.x);
                                    uint _14203 = min((_271 + _14193), NULL_SLOT);
                                    uint _14210 = rt_contribution;
                                    bool _14215 = _14147 ? (!_14174) : true;
                                    bool _14217 = _14143 ? _14215 : (_14149 ? _14215 : true);
                                    uint _14313;
                                    if (_14217)
                                    {
                                        _14313 = 0u;
                                    }
                                    else
                                    {
                                        uint _14218 = 60u | _14167;
                                        uint _14222 = min(((_14218 >> 16u) | _14178), 2097151u);
                                        uint _14225 = min((_14222 << 3u), 2147483584u) >> 2u;
                                        float2 _14232 = asfloat(uint2(0u, 0u));
                                        uint _14235 = asuint(_14232.x);
                                        uint _14245 = min((_271 + _14235), NULL_SLOT);
                                        uint _14252 = 0u;
                                        uint64_t _14256 = uint64_t(_14135 >> 3u) << 6ull;
                                        uint64_t _14261 = uint64_t(asuint(asfloat(_14252))) << 8ull;
                                        uint _14262 = uint(_14261);
                                        uint _14265 = _14262 + uint(_14256);
                                        bool _14268 = _14147 && (_14174 && (_14265 < _14262));
                                        uint _14274 = 48u | _14265;
                                        uint _14279 = min(((_14274 >> 16u) | ((((uint(_14261 >> 32ull) + uint(_14256 >> 32ull)) + uint(_14143 ? _14268 : (_14149 && _14268))) & 255u) << 16u)), 2097151u);
                                        uint _14282 = min((_14279 << 3u), 2147483584u) >> 2u;
                                        float2 _14289 = asfloat(uint2(0u, 0u));
                                        uint _14292 = asuint(_14289.x);
                                        uint _14302 = min((_271 + _14292), NULL_SLOT);
                                        _14313 = asuint(asfloat((rt_geometry << 8u))) >> 8u;
                                    }
                                    uint _14314 = _14313 + (16383u & asuint(asfloat(_14210)));
                                    uint _40174;
                                    uint _40175;
                                    uint _40176;
                                    uint _40177;
                                    uint _40178;
                                    if (_14217)
                                    {
                                        _40174 = _14133;
                                        _40175 = _14132;
                                        _40176 = _14137;
                                        _40177 = 4294967295u;
                                        _40178 = _14314;
                                    }
                                    else
                                    {
                                        uint _14315 = 60u | _14167;
                                        uint _14319 = min(((_14315 >> 16u) | _14178), 2097151u);
                                        uint _14322 = min((_14319 << 3u), 2147483584u) >> 2u;
                                        float2 _14329 = asfloat(uint2(0u, 0u));
                                        uint _14332 = asuint(_14329.x);
                                        uint _14342 = min((_271 + _14332), NULL_SLOT);
                                        uint _14349 = 0u;
                                        uint _14352 = 7u & _14135;
                                        uint64_t _14354 = uint64_t(_14135 >> 3u) << 6ull;
                                        bool _14362 = _14147 && (_14174 && (2u > _14352));
                                        uint _14365 = (_14143 ? _14362 : (_14149 && _14362)) ? ((_14352 << 2u) + 52u) : 52u;
                                        uint _14366 = _14365 + uint(_14354);
                                        bool _14369 = _14147 && (_14174 && (_14366 < _14365));
                                        uint64_t _14375 = uint64_t(asuint(asfloat(_14349))) << 8ull;
                                        uint _14379 = _14366 + uint(_14375);
                                        bool _14382 = _14147 && (_14174 && (_14379 < _14366));
                                        uint _14392 = min(((_14379 >> 16u) | (((((uint(_14354 >> 32ull) + uint(_14143 ? _14369 : (_14149 && _14369))) + uint(_14375 >> 32ull)) + uint(_14143 ? _14382 : (_14149 && _14382))) & 255u) << 16u)), 2097151u);
                                        uint _14395 = min((_14392 << 3u), 2147483584u) >> 2u;
                                        float2 _14402 = asfloat(uint2(0u, 0u));
                                        uint _14405 = asuint(_14402.x);
                                        uint _14415 = min((_271 + _14405), NULL_SLOT);
                                        _40174 = _14133;
                                        _40175 = _14132;
                                        _40176 = _14137;
                                        _40177 = asuint(asfloat(rt_primitive));
                                        _40178 = _14314;
                                    }
                                    _14426 = 4294967295u;
                                    _14427 = _40174;
                                    _14428 = _40175;
                                    _14429 = _40176;
                                    _14430 = _40177;
                                    _14431 = _40178;
                                }
                                uint _40147;
                                uint _40151;
                                uint _40155;
                                uint _40159;
                                uint _40163;
                                uint _40167;
                                if (4294967295u == _14426)
                                {
                                    uint _14433 = _14431 * 116u;
                                    uint _14434 = _14433 + 8u;
                                    uint _14439 = asuint(asfloat(table_lists.Load<uint>((_3662 >> 2u) * 4 + 0)));
                                    uint _14447 = asuint(asfloat(view_shifts.Load<uint>((min((min(_14439, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                                    uint _14448 = _14434 + _14447;
                                    uint _14451 = min(_14439, NULL_SLOT);
                                    uint _14459 = _14433 + _14447;
                                    uint _14472 = asuint(asfloat(table_lists.Load<uint>((_968 >> 2u) * 4 + 0)));
                                    uint _14473 = min(_14472, NULL_SLOT);
                                    uint _14482 = asuint(asfloat(view_shifts.Load<uint>((min((min(_14472, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                                    uint _14483 = 1808u + _14482;
                                    uint _15090;
                                    if (asuint(asfloat(heap_ByteAddressBuffer(_14473).Load<uint>((min(((_14483 < _14482) ? 1808u : _14483), 2147483584u) >> 2u) * 4 + 0))) == asuint(asfloat(heap_ByteAddressBuffer(_14451).Load<uint>((min(((_14448 < _14447) ? _14434 : _14448), 2147483584u) >> 2u) * 4 + 0))))
                                    {
                                        uint _14494 = _14433 + 4u;
                                        uint _14499 = asuint(asfloat(table_lists.Load<uint>((_3662 >> 2u) * 4 + 0)));
                                        uint _14507 = asuint(asfloat(view_shifts.Load<uint>((min((min(_14499, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                                        uint _14508 = _14494 + _14507;
                                        uint _14511 = min(_14499, NULL_SLOT);
                                        uint _40172;
                                        if (0u == (8u & asuint(asfloat(heap_ByteAddressBuffer(_14511).Load<uint>((min(((_14508 < _14507) ? _14494 : _14508), 2147483584u) >> 2u) * 4 + 0)))))
                                        {
                                            uint _14521 = _14433 + 20u;
                                            uint _14526 = asuint(asfloat(table_lists.Load<uint>((_3662 >> 2u) * 4 + 0)));
                                            uint _14534 = asuint(asfloat(view_shifts.Load<uint>((min((min(_14526, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                                            uint _14535 = _14521 + _14534;
                                            uint _14538 = min(_14526, NULL_SLOT);
                                            uint _14545 = asuint(asfloat(heap_ByteAddressBuffer(_14538).Load<uint>((min(((_14535 < _14534) ? _14521 : _14535), 2147483584u) >> 2u) * 4 + 0)));
                                            bool _14546 = 0u == _14545;
                                            uint _14637;
                                            uint _14638;
                                            uint _14639;
                                            uint _14640;
                                            uint _14641;
                                            if (_14546)
                                            {
                                                uint _14547 = _14433 + 88u;
                                                uint _14553 = asuint(asfloat(table_lists.Load<uint>((_3662 >> 2u) * 4 + 0)));
                                                uint _14561 = asuint(asfloat(view_shifts.Load<uint>((min((min(_14553, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                                                uint _14562 = _14547 + _14561;
                                                uint _14565 = min(_14553, NULL_SLOT);
                                                uint _14572 = asuint(asfloat(heap_ByteAddressBuffer(_14565).Load<uint>((min(((_14562 < _14561) ? _14547 : _14562), 2147483584u) >> 2u) * 4 + 0)));
                                                uint _14576 = _14572 >> 9u;
                                                uint _14577 = _14572 >> 18u;
                                                float _14580 = float(510u & _14572);
                                                float _14587 = float(510u & _14576);
                                                float _14591 = exp2(float(int((_14572 >> 27u) - 24u)));
                                                float _14592 = asfloat((1u == (1u & _14572)) ? 3212836864u : 1065353216u);
                                                precise float _14593 = _14592 * _14580;
                                                float _14597 = ((_14592 == 0.0f) || (_14580 == 0.0f)) ? 0.0f : _14593;
                                                float _14600 = float(510u & _14577);
                                                float _14601 = asfloat((1u == (1u & _14576)) ? 3212836864u : 1065353216u);
                                                precise float _14602 = _14601 * _14587;
                                                float _14606 = ((_14601 == 0.0f) || (_14587 == 0.0f)) ? 0.0f : _14602;
                                                precise float _14607 = _14597 * _14591;
                                                bool _14609 = _14591 == 0.0f;
                                                float _14611 = ((_14597 == 0.0f) || _14609) ? 0.0f : _14607;
                                                uint _14612 = (1u == (1u & _14577)) ? 3212836864u : 1065353216u;
                                                precise float _14613 = _14606 * _14591;
                                                float _14616 = ((_14606 == 0.0f) || _14609) ? 0.0f : _14613;
                                                precise float _14617 = _14611 * _14611;
                                                float _14620 = asfloat(_14612);
                                                precise float _14621 = _14620 * _14600;
                                                float _14625 = ((_14620 == 0.0f) || (_14600 == 0.0f)) ? 0.0f : _14621;
                                                precise float _14627 = _14625 * _14591;
                                                float _14630 = ((_14625 == 0.0f) || _14609) ? 0.0f : _14627;
                                                float _14632 = mad(_14630, _14630, mad(_14616, _14616, (_14611 == 0.0f) ? 0.0f : _14617));
                                                _14637 = asuint(_14632);
                                                _14638 = asuint(_14630);
                                                _14639 = asuint(clamp(sqrt(_14632), 0.0f, 1.0f));
                                                _14640 = _14612;
                                                _14641 = asuint(_14587);
                                            }
                                            else
                                            {
                                                _14637 = _14427;
                                                _14638 = _14428;
                                                _14639 = 1065353216u;
                                                _14640 = _14545;
                                                _14641 = _14430;
                                            }
                                            uint _40171;
                                            if (_14546)
                                            {
                                                _40171 = _14639;
                                            }
                                            else
                                            {
                                                uint _14642 = _14433 + 12u;
                                                uint _14647 = asuint(asfloat(table_lists.Load<uint>((_3662 >> 2u) * 4 + 0)));
                                                uint _14655 = asuint(asfloat(view_shifts.Load<uint>((min((min(_14647, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                                                uint _14656 = _14642 + _14655;
                                                uint _14659 = min(_14647, NULL_SLOT);
                                                uint _14667 = _14433 + 24u;
                                                uint _14668 = _14667 + _14655;
                                                uint _14676 = asuint(asfloat(heap_ByteAddressBuffer(_14659).Load<uint>((min(((_14668 < _14655) ? _14667 : _14668), 2147483584u) >> 2u) * 4 + 0)));
                                                float _14677 = asfloat(_14638);
                                                precise float _14678 = 1.0f - _14677;
                                                float _14680 = asfloat(_14637);
                                                precise float _14681 = _14678 - _14680;
                                                uint _14682 = asuint(asfloat(heap_ByteAddressBuffer(_14659).Load<uint>((min(((_14656 < _14655) ? _14642 : _14656), 2147483584u) >> 2u) * 4 + 0))) << 5u;
                                                bool _14683 = int(0u) > int(_14676);
                                                uint _14836;
                                                uint _14837;
                                                uint _14838;
                                                uint _14839;
                                                if (_14683)
                                                {
                                                    uint _14685 = min((_14682 >> 5u), TITLE_LIMIT);
                                                    uint _14686 = min(_14685, NULL_SLOT);
                                                    uint _14690 = min((min(_14685, 2097151u) << 2u), 2147483584u);
                                                    uint _14697 = min(asuint(asfloat(view_shifts.Load<uint>((_14690 >> 2u) * 4 + 0))), 2147483584u) >> 2u;
                                                    float2 _14704 = asfloat(uint2(heap_ByteAddressBuffer(NonUniformResourceIndex(_14686)).Load<uint>(_14697 * 4 + 0), heap_ByteAddressBuffer(NonUniformResourceIndex(_14686)).Load<uint>((_14697 + 1u) * 4 + 0)));
                                                    uint _14712 = ((asuint(_14704.x) << 4u) & 2097136u) | 12u;
                                                    uint _14714 = (_14641 << 2u) + _14712;
                                                    uint _14719 = asuint(asfloat(view_shifts.Load<uint>((_14690 >> 2u) * 4 + 0)));
                                                    uint _14720 = _14714 + _14719;
                                                    uint _14728 = asuint(asfloat(heap_ByteAddressBuffer(NonUniformResourceIndex(_14686)).Load<uint>((min(((_14720 < _14719) ? _14714 : _14720), 2147483584u) >> 2u) * 4 + 0)));
                                                    uint _14736 = asuint(asfloat(view_shifts.Load<uint>((_14690 >> 2u) * 4 + 0)));
                                                    uint _14737 = 12u + (32752u & (_14728 >> 17u));
                                                    uint _14738 = _14737 + _14736;
                                                    uint _14742 = min(((_14738 < _14736) ? _14737 : _14738), 2147483584u) >> 2u;
                                                    float2 _14749 = asfloat(uint2(heap_ByteAddressBuffer(NonUniformResourceIndex(_14686)).Load<uint>(_14742 * 4 + 0), heap_ByteAddressBuffer(NonUniformResourceIndex(_14686)).Load<uint>((_14742 + 1u) * 4 + 0)));
                                                    uint _14763 = (_14712 + (asuint(_14704.y) << 2u)) + ((((asuint(_14749.x) << 2u) & 65536u) | (65535u & asuint(_14749.y))) << 1u);
                                                    uint _14765 = _14763 + (254u & (_14728 << 1u));
                                                    uint _14766 = 2147483644u & _14765;
                                                    uint _14772 = asuint(asfloat(view_shifts.Load<uint>((_14690 >> 2u) * 4 + 0)));
                                                    uint _14773 = _14766 + _14772;
                                                    uint _14781 = asuint(asfloat(heap_ByteAddressBuffer(NonUniformResourceIndex(_14686)).Load<uint>((min(((_14773 < _14772) ? _14766 : _14773), 2147483584u) >> 2u) * 4 + 0)));
                                                    uint _14788 = _14763 + (254u & (_14728 >> 6u));
                                                    uint _14791 = 2147483644u & _14788;
                                                    uint _14796 = asuint(asfloat(view_shifts.Load<uint>((_14690 >> 2u) * 4 + 0)));
                                                    uint _14797 = _14791 + _14796;
                                                    uint _14805 = asuint(asfloat(heap_ByteAddressBuffer(NonUniformResourceIndex(_14686)).Load<uint>((min(((_14797 < _14796) ? _14791 : _14797), 2147483584u) >> 2u) * 4 + 0)));
                                                    uint _14812 = _14763 + (254u & (_14728 >> 13u));
                                                    uint _14814 = 2147483644u & _14812;
                                                    uint _14820 = asuint(asfloat(view_shifts.Load<uint>((_14690 >> 2u) * 4 + 0)));
                                                    uint _14821 = _14814 + _14820;
                                                    uint _14829 = asuint(asfloat(heap_ByteAddressBuffer(NonUniformResourceIndex(_14686)).Load<uint>((min(((_14821 < _14820) ? _14814 : _14821), 2147483584u) >> 2u) * 4 + 0)));
                                                    uint _14833 = 1u & (_14812 >> 1u);
                                                    _14836 = _14833;
                                                    _14837 = (1u == (1u & (_14765 >> 1u))) ? (_14781 >> 16u) : (65535u & _14781);
                                                    _14838 = (1u == _14833) ? (_14829 >> 16u) : (65535u & _14829);
                                                    _14839 = (1u == (1u & (_14788 >> 1u))) ? (_14805 >> 16u) : (65535u & _14805);
                                                }
                                                else
                                                {
                                                    _14836 = _14682;
                                                    _14837 = _14641;
                                                    _14838 = _14676;
                                                    _14839 = asuint(_14678);
                                                }
                                                uint _14863;
                                                uint _14864;
                                                uint _14865;
                                                if (_14683)
                                                {
                                                    _14863 = _14837;
                                                    _14864 = _14838;
                                                    _14865 = _14839;
                                                }
                                                else
                                                {
                                                    uint _14843 = (2147483647u & _14838) + ((_14837 << 1u) + _14837);
                                                    uint _14846 = min(min((_14836 >> 5u), TITLE_LIMIT), NULL_SLOT);
                                                    _14863 = asuint(heap_Buffer_float4(NonUniformResourceIndex(_14846)).Load(min(_14843, 134217727u)).x);
                                                    _14864 = asuint(heap_Buffer_float4(NonUniformResourceIndex(_14846)).Load(min((2u + _14843), 134217727u)).x);
                                                    _14865 = asuint(heap_Buffer_float4(NonUniformResourceIndex(_14846)).Load(min((1u + _14843), 134217727u)).x);
                                                }
                                                uint _14866 = _14433 + 28u;
                                                uint _14871 = asuint(asfloat(table_lists.Load<uint>((_3662 >> 2u) * 4 + 0)));
                                                uint _14879 = asuint(asfloat(view_shifts.Load<uint>((min((min(_14871, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                                                uint _14880 = _14866 + _14879;
                                                uint _14883 = min(_14871, NULL_SLOT);
                                                uint _14886 = min(((_14880 < _14879) ? _14866 : _14880), 2147483584u) >> 2u;
                                                float2 _14893 = asfloat(uint2(heap_ByteAddressBuffer(_14883).Load<uint>(_14886 * 4 + 0), heap_ByteAddressBuffer(_14883).Load<uint>((_14886 + 1u) * 4 + 0)));
                                                uint _14895 = asuint(_14893.x);
                                                uint _14897 = asuint(_14893.y);
                                                uint _14904 = min(min(((_14640 << 5u) >> 5u), TITLE_LIMIT), NULL_SLOT);
                                                uint _14910 = asuint(heap_Buffer_float4(NonUniformResourceIndex(_14904)).Load(min((1u + ((_14863 + _14895) * _14897)), 134217727u)).x);
                                                uint _14913 = _14910 >> 9u;
                                                uint _14914 = _14910 >> 18u;
                                                float _14924 = float(510u & _14910);
                                                float _14926 = exp2(float(int((_14910 >> 27u) - 24u)));
                                                float _14928 = float(510u & _14913);
                                                float _14929 = float(510u & _14914);
                                                precise float _14931 = _14926 * _14681;
                                                float _14935 = ((_14926 == 0.0f) || (_14681 == 0.0f)) ? 0.0f : _14931;
                                                precise float _14939 = _14935 * _14924;
                                                bool _14940 = _14935 == 0.0f;
                                                float _14943 = (_14940 || (_14924 == 0.0f)) ? 0.0f : _14939;
                                                precise float _14944 = _14935 * _14928;
                                                float _14947 = (_14940 || (_14928 == 0.0f)) ? 0.0f : _14944;
                                                precise float _14949 = _14935 * _14929;
                                                float _14952 = (_14940 || (_14929 == 0.0f)) ? 0.0f : _14949;
                                                float _14953 = asfloat((1u == (1u & _14910)) ? 3212836864u : 1065353216u);
                                                precise float _14954 = _14943 * _14953;
                                                float _14959 = asfloat((1u == (1u & _14913)) ? 3212836864u : 1065353216u);
                                                precise float _14960 = _14947 * _14959;
                                                float _14965 = asfloat((1u == (1u & _14914)) ? 3212836864u : 1065353216u);
                                                precise float _14966 = _14952 * _14965;
                                                uint _14974 = asuint(heap_Buffer_float4(NonUniformResourceIndex(_14904)).Load(min((1u + ((_14865 + _14895) * _14897)), 134217727u)).x);
                                                uint _14977 = _14974 >> 18u;
                                                uint _14978 = _14974 >> 9u;
                                                float _14990 = exp2(float(int((_14974 >> 27u) - 24u)));
                                                float _14992 = float(510u & _14974);
                                                float _14993 = float(510u & _14978);
                                                float _14994 = float(510u & _14977);
                                                precise float _14996 = _14990 * _14677;
                                                float _15000 = ((_14990 == 0.0f) || (_14677 == 0.0f)) ? 0.0f : _14996;
                                                precise float _15003 = _15000 * _14992;
                                                bool _15004 = _15000 == 0.0f;
                                                precise float _15008 = _15000 * _14993;
                                                precise float _15013 = _15000 * _14994;
                                                uint _15026 = asuint(heap_Buffer_float4(NonUniformResourceIndex(_14904)).Load(min((1u + ((_14864 + _14895) * _14897)), 134217727u)).x);
                                                uint _15029 = _15026 >> 9u;
                                                uint _15030 = _15026 >> 18u;
                                                float _15033 = float(510u & _15026);
                                                float _15039 = float(510u & _15029);
                                                float _15042 = exp2(float(int((_15026 >> 27u) - 24u)));
                                                precise float _15046 = _15042 * _14680;
                                                float _15050 = ((_15042 == 0.0f) || (_14680 == 0.0f)) ? 0.0f : _15046;
                                                float _15051 = float(510u & _15030);
                                                precise float _15052 = _15050 * _15033;
                                                bool _15053 = _15050 == 0.0f;
                                                precise float _15057 = _15050 * _15039;
                                                precise float _15061 = _15050 * _15051;
                                                float _15066 = mad((_15053 || (_15033 == 0.0f)) ? 0.0f : _15052, asfloat((1u == (1u & _15026)) ? 3212836864u : 1065353216u), mad((_15004 || (_14992 == 0.0f)) ? 0.0f : _15003, asfloat((1u == (1u & _14974)) ? 3212836864u : 1065353216u), ((_14943 == 0.0f) || (_14953 == 0.0f)) ? 0.0f : _14954));
                                                float _15069 = mad((_15053 || (_15039 == 0.0f)) ? 0.0f : _15057, asfloat((1u == (1u & _15029)) ? 3212836864u : 1065353216u), mad((_15004 || (_14993 == 0.0f)) ? 0.0f : _15008, asfloat((1u == (1u & _14978)) ? 3212836864u : 1065353216u), ((_14947 == 0.0f) || (_14959 == 0.0f)) ? 0.0f : _14960));
                                                precise float _15070 = 20.0f * _15066;
                                                float _15073 = (_15066 == 0.0f) ? 0.0f : _15070;
                                                float _15075 = mad((_15053 || (_15051 == 0.0f)) ? 0.0f : _15061, asfloat((1u == (1u & _15030)) ? 3212836864u : 1065353216u), mad((_15004 || (_14994 == 0.0f)) ? 0.0f : _15013, asfloat((1u == (1u & _14977)) ? 3212836864u : 1065353216u), ((_14952 == 0.0f) || (_14965 == 0.0f)) ? 0.0f : _14966));
                                                precise float _15076 = 20.0f * _15069;
                                                float _15078 = (_15069 == 0.0f) ? 0.0f : _15076;
                                                precise float _15079 = _15073 * _15073;
                                                precise float _15082 = 20.0f * _15075;
                                                float _15084 = (_15075 == 0.0f) ? 0.0f : _15082;
                                                _40171 = asuint(clamp(sqrt(mad(_15084, _15084, mad(_15078, _15078, (_15073 == 0.0f) ? 0.0f : _15079))), 0.0f, 1.0f));
                                            }
                                            _40172 = _40171;
                                        }
                                        else
                                        {
                                            _40172 = 1065353216u;
                                        }
                                        _15090 = _40172;
                                    }
                                    else
                                    {
                                        _15090 = 0u;
                                    }
                                    bool _15092 = 3u == (23u & asuint(asfloat(heap_ByteAddressBuffer(_14451).Load<uint>((min(((_14459 < _14447) ? _14433 : _14459), 2147483584u) >> 2u) * 4 + 0))));
                                    _40147 = _14429;
                                    _40151 = 0u;
                                    _40155 = _15092 ? 0u : _15090;
                                    _40159 = uint(_15092);
                                    _40163 = _14140;
                                    _40167 = _14141;
                                }
                                else
                                {
                                    _40147 = _14429;
                                    _40151 = 1065353216u;
                                    _40155 = 0u;
                                    _40159 = 0u;
                                    _40163 = _14140;
                                    _40167 = _14141;
                                }
                                _40148 = _40147;
                                _40152 = _40151;
                                _40156 = _40155;
                                _40160 = _40159;
                                _40164 = _40163;
                                _40168 = _40167;
                                _40748 = true;
                            }
                            else
                            {
                                _40148 = _189;
                                _40152 = _189;
                                _40156 = _189;
                                _40160 = _189;
                                _40164 = _189;
                                _40168 = _189;
                                _40748 = false;
                            }
                            _40149 = _40148;
                            _40153 = _40152;
                            _40157 = _40156;
                            _40161 = _40160;
                            _40165 = _40164;
                            _40169 = _40168;
                            _40723 = _40722;
                            _40749 = _40748;
                        }
                        else
                        {
                            _40149 = _189;
                            _40153 = _189;
                            _40157 = _189;
                            _40161 = _189;
                            _40165 = _189;
                            _40169 = _189;
                            _40723 = _40718;
                            _40749 = false;
                        }
                        _40150 = _40149;
                        _40154 = _40153;
                        _40158 = _40157;
                        _40162 = _40161;
                        _40166 = _40165;
                        _40170 = _40169;
                        _40724 = _40723;
                        _40750 = _40749;
                    }
                    else
                    {
                        _40150 = _189;
                        _40154 = _189;
                        _40158 = _189;
                        _40162 = _189;
                        _40166 = _189;
                        _40170 = _189;
                        _40724 = _40712;
                        _40750 = false;
                    }
                    _15098 = _40150;
                    _15099 = _40154;
                    _15100 = _40158;
                    _15101 = _40162;
                    _15102 = _40166;
                    _15103 = _40170;
                    _40725 = _40724;
                    _39338 = _40750;
                }
                else
                {
                    _15098 = 0u;
                    _15099 = 0u;
                    _15100 = 0u;
                    _15101 = 0u;
                    _15102 = _3235;
                    _15103 = _3239;
                    _40725 = false;
                    _39338 = true;
                }
                uint _40108;
                uint _40110;
                bool _40745;
                if (_39338)
                {
                    float _15104 = asfloat(_3272);
                    precise float _15105 = 0.15915493667125701904296875f * _15104;
                    bool _15106 = 0u != _15101;
                    precise float _15108 = (-0.0f) - trunc(_15105);
                    float _15109 = mad(_15104, 0.15915493667125701904296875f, _15108);
                    uint4 _15110 = WaveActiveBallot(_15106);
                    precise float _15117 = _15109 - round(_15109);
                    float _15119 = (_15109 == 0.0f) ? _15109 : _15117;
                    precise float _15120 = _15119 * 6.283185482025146484375f;
                    float _15122 = abs(_15119);
                    precise float _15128 = 1.0f / ((_15122 == 0.25f) ? 0.0f : cos(_15120));
                    precise float _15129 = ((_15122 == 0.5f) ? 0.0f : sin(_15120)) * _15128;
                    float _15130 = asfloat(_15098);
                    precise float _15131 = _15129 * _15130;
                    float _15135 = ((_15129 == 0.0f) || (_15130 == 0.0f)) ? 0.0f : _15131;
                    uint _15136 = asuint(_15135);
                    uint _15172;
                    if (asfloat(_15100) <= ((((1028443341u | _15136) & 2147483647u) == 0u) ? asfloat(1028443341u & _15136) : max(0.0500000007450580596923828125f, _15135)))
                    {
                        uint _15152 = asuint(asfloat(table_lists.Load<uint>((_169 >> 2u) * 4 + 0)));
                        bool _15154 = (_15152 >> 31u) != 0u;
                        uint _15158 = min((_15154 ? HEAP_VIEW_SLOT : _15152), NULL_SLOT);
                        _15172 = (asuint(asfloat(uint2(_189, heap_ByteAddressBuffer(_15158).Load<uint>(((min(((_15154 ? (_15152 << 4u) : 0u) + 208u), 2147483584u) >> 2u) + 1u) * 4 + 0))).y) != 0u) ? 4294967295u : 0u;
                    }
                    else
                    {
                        _15172 = 4294967295u;
                    }
                    uint _15183 = (WaveGetLaneIndex() & 3u) << 1u;
                    uint _15187 = WaveGetLaneIndex() & 4294967292u;
                    uint _15188 = _15187 | ((78u >> _15183) & 3u);
                    uint _15189 = WaveReadLaneAt(_553, _15188);
                    float4 _15190 = heap_Texture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((_956 >> 2u) * 4 + 0))), NULL_SLOT)).Load(int3(uint2(_415, _416), 0u));
                    uint _15199 = asuint(asfloat(table_lists.Load<uint>((_139 >> 2u) * 4 + 0)));
                    uint _15207 = asuint(asfloat(view_shifts.Load<uint>((min((min(_15199, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                    uint _15208 = 28u + _15207;
                    uint _15211 = min(_15199, NULL_SLOT);
                    uint _15214 = min(((_15208 < _15207) ? 28u : _15208), 2147483584u) >> 2u;
                    float3 _15224 = asfloat(uint3(heap_ByteAddressBuffer(_15211).Load<uint>(_15214 * 4 + 0), heap_ByteAddressBuffer(_15211).Load<uint>((_15214 + 1u) * 4 + 0), heap_ByteAddressBuffer(_15211).Load<uint>((_15214 + 2u) * 4 + 0)));
                    float _15225 = _15224.x;
                    float _15226 = _15224.y;
                    float _15227 = _15224.z;
                    uint _15228 = 16u + _15207;
                    uint _15232 = min(((_15228 < _15207) ? 16u : _15228), 2147483584u) >> 2u;
                    float3 _15242 = asfloat(uint3(heap_ByteAddressBuffer(_15211).Load<uint>(_15232 * 4 + 0), heap_ByteAddressBuffer(_15211).Load<uint>((_15232 + 1u) * 4 + 0), heap_ByteAddressBuffer(_15211).Load<uint>((_15232 + 2u) * 4 + 0)));
                    float _15243 = _15242.x;
                    uint _15244 = asuint(_15243);
                    float _15245 = _15242.y;
                    float _15246 = _15242.z;
                    uint _15247 = 40u + _15207;
                    uint _15251 = min(((_15247 < _15207) ? 40u : _15247), 2147483584u) >> 2u;
                    float3 _15261 = asfloat(uint3(heap_ByteAddressBuffer(_15211).Load<uint>(_15251 * 4 + 0), heap_ByteAddressBuffer(_15211).Load<uint>((_15251 + 1u) * 4 + 0), heap_ByteAddressBuffer(_15211).Load<uint>((_15251 + 2u) * 4 + 0)));
                    float _15262 = _15261.x;
                    float _15263 = _15261.y;
                    float _15264 = _15261.z;
                    precise float _15277 = 255.0f * _15190.y;
                    precise float _15280 = 255.0f * _15190.z;
                    precise float _15283 = 255.0f * _15190.w;
                    uint _15292 = (uint((_15190.z == 0.0f) ? 0.0f : _15280) << 8u) | uint((_15190.y == 0.0f) ? 0.0f : _15277);
                    float _15301 = mad(0.0004884005174972116947174072265625f, float(4095u & _15292), -1.0f);
                    bool _15302 = 3u == (7u & asuint(heap_Texture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((_292 >> 2u) * 4 + 0))), NULL_SLOT)).Load(int3(uint2(_415, _416), 0u)).y));
                    float _15303 = mad(0.0004884005174972116947174072265625f, float((((uint((_15190.w == 0.0f) ? 0.0f : _15283) << 16u) | _15292) >> 12u) & 4095u), -1.0f);
                    precise float _15305 = 1.0f - abs(_15301);
                    precise float _15308 = _15305 - abs(_15303);
                    precise float _15309 = (-0.0f) - _15308;
                    float _15315 = clamp(((asuint(_15309) & 2147483647u) == 0u) ? _15309 : max(_15309, _15309), 0.0f, 1.0f);
                    precise float _15316 = (-0.0f) - _15315;
                    precise float _15319 = ((0.0f <= _15303) ? _15316 : _15315) + _15303;
                    bool _15321 = 4294967295u == _15172;
                    precise float _15322 = _15319 * _15319;
                    bool _15323 = _15319 == 0.0f;
                    precise float _15325 = ((0.0f <= _15301) ? _15316 : _15315) + _15301;
                    float _15329 = mad(_1101, _15225, mad(_1100, _15226, _15227));
                    uint _15333 = _15187 | ((27u >> _15183) & 3u);
                    uint _15334 = WaveReadLaneAt(_15099, _15333);
                    float _15336 = rsqrt(mad(_15308, _15308, mad(_15325, _15325, _15323 ? 0.0f : _15322)));
                    uint _15340 = _15187 | ((177u >> _15183) & 3u);
                    uint _15341 = WaveReadLaneAt(_553, _15340);
                    precise float _15342 = _15319 * _15336;
                    bool _15343 = _15336 == 0.0f;
                    float _15345 = (_15323 || _15343) ? 0.0f : _15342;
                    precise float _15346 = _15325 * _15336;
                    precise float _15350 = _15329 * _15345;
                    precise float _15355 = _15336 * _15308;
                    uint _15359 = WaveReadLaneAt(_553, _15333);
                    precise float _15361 = 1.0f / _573;
                    uint _15362 = WaveReadLaneAt(_15099, _15340);
                    uint _15364 = _15321 ? 0u : 1065353216u;
                    bool _15365 = 0.0f <= _15130;
                    uint _15366 = WaveReadLaneAt(_15099, _15188);
                    precise float _15368 = 1.0f - abs(mad(mad(_1101, _15262, mad(_1100, _15263, _15264)), (_15343 || (_15308 == 0.0f)) ? 0.0f : _15355, mad(mad(_1101, _15243, mad(_1100, _15245, _15246)), ((_15325 == 0.0f) || _15343) ? 0.0f : _15346, ((_15329 == 0.0f) || (_15345 == 0.0f)) ? 0.0f : _15350)));
                    uint _15369 = WaveReadLaneAt(_15364, _15333);
                    uint _15370 = WaveReadLaneAt(_15364, _15188);
                    precise float _15371 = _15368 * _15368;
                    float _15373 = (_15368 == 0.0f) ? 0.0f : _15371;
                    uint _15374 = WaveReadLaneAt(_15364, _15340);
                    uint _15378 = asuint(mad(_15373, 0.01500000059604644775390625f, 0.0199999995529651641845703125f));
                    precise float _15382 = _15135 * _15361;
                    uint _15387 = _15302 ? 1024416809u : _15378;
                    uint _15389 = _15302 ? 1092616192u : asuint(mad(5.0f, _15373, 1.0f));
                    uint4 _15391 = WaveActiveBallot(_15365);
                    uint _15393 = countbits(_15391.x);
                    uint _15410;
                    if (_15393 != 0u)
                    {
                        precise float _15397 = 1.0f / (((_15135 == 0.0f) || (_15361 == 0.0f)) ? 0.0f : _15382);
                        precise float _15399 = 1.0f / float(_15393 & 255u);
                        float _15402 = WaveActiveSum(asfloat(_15365 ? asuint(_15397) : 0u));
                        precise float _15403 = _15402 * _15399;
                        precise float _15408 = 1.0f / (((_15402 == 0.0f) || (_15399 == 0.0f)) ? 0.0f : _15403);
                        _15410 = asuint(_15408);
                    }
                    else
                    {
                        _15410 = 0u;
                    }
                    uint _15412 = (_567 || _15106) ? 1065353216u : 1082130432u;
                    uint _16072;
                    uint _16073;
                    uint _16074;
                    uint _16075;
                    uint _16076;
                    uint _16077;
                    if (_15321)
                    {
                        _16072 = _15244;
                        _16073 = _15378;
                        _16074 = _15102;
                        _16075 = _15103;
                        _16076 = 0u;
                        _16077 = _15099;
                    }
                    else
                    {
                        uint _15430 = asuint(asfloat(table_lists.Load<uint>((_139 >> 2u) * 4 + 0)));
                        uint _15431 = min(_15430, NULL_SLOT);
                        uint _15440 = asuint(asfloat(view_shifts.Load<uint>((min((min(_15430, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                        uint _15441 = 68u + _15440;
                        float _15448 = asfloat(heap_ByteAddressBuffer(_15431).Load<uint>((min(((_15441 < _15440) ? 68u : _15441), 2147483584u) >> 2u) * 4 + 0));
                        uint _15449 = 72u + _15440;
                        float _15456 = asfloat(heap_ByteAddressBuffer(_15431).Load<uint>((min(((_15449 < _15440) ? 72u : _15449), 2147483584u) >> 2u) * 4 + 0));
                        uint _15457 = 76u + _15440;
                        float _15464 = asfloat(heap_ByteAddressBuffer(_15431).Load<uint>((min(((_15457 < _15440) ? 76u : _15457), 2147483584u) >> 2u) * 4 + 0));
                        uint _15465 = 80u + _15440;
                        float _15472 = asfloat(heap_ByteAddressBuffer(_15431).Load<uint>((min(((_15465 < _15440) ? 80u : _15465), 2147483584u) >> 2u) * 4 + 0));
                        uint _15480 = asuint(asfloat(table_lists.Load<uint>((min(((_104 >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                        uint _15481 = min(_15480, NULL_SLOT);
                        uint _15490 = asuint(asfloat(view_shifts.Load<uint>((min((min(_15480, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                        float4 _15503 = heap_Texture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((min((((_104 + 256u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0))), NULL_SLOT)).Load(int3(uint2(_415, _416), 0u));
                        uint _15507 = 272u + _15490;
                        uint _15515 = 276u + _15490;
                        uint _15523 = 280u + _15490;
                        precise float _15531 = _15503.y + _538;
                        precise float _15532 = _15503.x + _554;
                        precise float _15533 = 1.0f / _15456;
                        precise float _15534 = _15472 * _15531;
                        bool _15535 = _15472 == 0.0f;
                        float _15538 = (_15535 || (_15531 == 0.0f)) ? 0.0f : _15534;
                        precise float _15539 = _15464 * _15532;
                        bool _15540 = _15464 == 0.0f;
                        float _15543 = (_15540 || (_15532 == 0.0f)) ? 0.0f : _15539;
                        precise float _15544 = 1.0f / _15448;
                        float _15545 = mad(_15456, _15538, -0.5f);
                        float _15546 = mad(_15448, _15543, -0.5f);
                        float _15548 = mad(_15543, 2.0f, -1.0f);
                        float _15552 = frac(_15546);
                        float _15554 = (_15552 >= 1.0f) ? 0.999999940395355224609375f : _15552;
                        float _15555 = frac(_15545);
                        float _15557 = (_15555 >= 1.0f) ? 0.999999940395355224609375f : _15555;
                        bool _15559 = abs(mad(_15538, 2.0f, -1.0f)) < 1.0f;
                        precise float _15560 = 1.0f + floor(_15545);
                        precise float _15561 = 1.0f + floor(_15546);
                        precise float _15562 = 1.0f - _15554;
                        precise float _15563 = 1.0f - _15557;
                        precise float _15564 = _15557 * _15554;
                        bool _15565 = _15557 == 0.0f;
                        bool _15566 = _15554 == 0.0f;
                        float _15568 = (_15565 || _15566) ? 0.0f : _15564;
                        precise float _15569 = _15560 * _15533;
                        bool _15570 = _15560 == 0.0f;
                        bool _15571 = _15533 == 0.0f;
                        precise float _15574 = _15561 * _15544;
                        bool _15575 = _15561 == 0.0f;
                        precise float _15579 = _15562 * _15557;
                        bool _15580 = _15562 == 0.0f;
                        float _15582 = (_15580 || _15565) ? 0.0f : _15579;
                        precise float _15583 = _15563 * _15562;
                        bool _15584 = _15563 == 0.0f;
                        float _15586 = (_15584 || _15580) ? 0.0f : _15583;
                        precise float _15587 = _15563 * _15554;
                        float _15589 = (_15584 || _15566) ? 0.0f : _15587;
                        bool _15591 = abs(_15548) < 1.0f;
                        float4 _15595 = heap_Texture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((min((((_104 + 160u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0))), NULL_SLOT)).GatherRed(_61, float2((_15575 || (_15544 == 0.0f)) ? 0.0f : _15574, (_15570 || _15571) ? 0.0f : _15569));
                        uint _15597 = asuint(_15595.x);
                        uint _15599 = asuint(_15595.y);
                        uint _15601 = asuint(_15595.z);
                        uint _15603 = asuint(_15595.w);
                        float _15605 = float(_15597 & 255u);
                        float _15607 = float(_15599 & 255u);
                        float _15609 = float(_15603 & 255u);
                        float _15611 = float(_15601 & 255u);
                        uint _15613 = (_15603 >> 8u) & 15u;
                        uint _15615 = (_15597 >> 8u) & 15u;
                        uint _15617 = (_15601 >> 8u) & 15u;
                        precise float _15618 = 0.0039215688593685626983642578125f * _15609;
                        float _15621 = (_15609 == 0.0f) ? 0.0f : _15618;
                        uint _15623 = (_15599 >> 8u) & 15u;
                        precise float _15624 = 0.0039215688593685626983642578125f * _15611;
                        float _15626 = (_15611 == 0.0f) ? 0.0f : _15624;
                        precise float _15627 = 0.0039215688593685626983642578125f * _15605;
                        float _15629 = (_15605 == 0.0f) ? 0.0f : _15627;
                        precise float _15630 = 0.0039215688593685626983642578125f * _15607;
                        float _15632 = (_15607 == 0.0f) ? 0.0f : _15630;
                        precise float _15633 = _15621 * _15621;
                        float _15635 = (_15621 == 0.0f) ? 0.0f : _15633;
                        uint _15636 = asuint(_15635);
                        precise float _15639 = _15626 * _15626;
                        float _15641 = (_15626 == 0.0f) ? 0.0f : _15639;
                        precise float _15642 = _15629 * _15629;
                        float _15646 = float(_15617 & 255u);
                        float _15648 = float(_15615 & 255u);
                        uint _15649 = asuint(_15648);
                        precise float _15652 = _15632 * _15632;
                        uint _40136;
                        uint _40138;
                        uint _40140;
                        uint _40142;
                        uint _40144;
                        uint _40146;
                        if (_15559 ? (!_15591) : true)
                        {
                            _40136 = _15244;
                            _40138 = _15636;
                            _40140 = _15649;
                            _40142 = _15615;
                            _40144 = 1065353216u;
                            _40146 = _15099;
                        }
                        else
                        {
                            precise float _15669 = _15464 * _15561;
                            precise float _15672 = _15472 * _15560;
                            precise float _15675 = _554 + _554;
                            uint _15688 = asuint(asfloat(table_lists.Load<uint>((_139 >> 2u) * 4 + 0)));
                            uint _15689 = min(_15688, NULL_SLOT);
                            uint _15698 = asuint(asfloat(view_shifts.Load<uint>((min((min(_15688, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                            uint _15699 = 4u + _15698;
                            float _15706 = asfloat(heap_ByteAddressBuffer(_15689).Load<uint>((min(((_15699 < _15698) ? 4u : _15699), 2147483584u) >> 2u) * 4 + 0));
                            float _15708 = mad(_15675, _15464, -1.0f);
                            float4 _15711 = heap_Texture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((min((((_104 + 224u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0))), NULL_SLOT)).GatherRed(_61, float2((_15540 || _15575) ? 0.0f : _15669, (_15535 || _15570) ? 0.0f : _15672));
                            uint _15720 = asuint(asfloat(table_lists.Load<uint>((_169 >> 2u) * 4 + 0)));
                            bool _15722 = (_15720 >> 31u) != 0u;
                            uint _15725 = _15722 ? (_15720 << 4u) : 0u;
                            uint _15726 = min((_15722 ? HEAP_VIEW_SLOT : _15720), NULL_SLOT);
                            uint _15729 = min(_15725, 2147483584u) >> 2u;
                            float3 _15739 = asfloat(uint3(heap_ByteAddressBuffer(_15726).Load<uint>(_15729 * 4 + 0), heap_ByteAddressBuffer(_15726).Load<uint>((_15729 + 1u) * 4 + 0), heap_ByteAddressBuffer(_15726).Load<uint>((_15729 + 2u) * 4 + 0)));
                            uint _15745 = min((_15725 + 16u), 2147483584u) >> 2u;
                            float3 _15755 = asfloat(uint3(heap_ByteAddressBuffer(_15726).Load<uint>(_15745 * 4 + 0), heap_ByteAddressBuffer(_15726).Load<uint>((_15745 + 1u) * 4 + 0), heap_ByteAddressBuffer(_15726).Load<uint>((_15745 + 2u) * 4 + 0)));
                            uint _15761 = min((_15725 + 32u), 2147483584u) >> 2u;
                            float3 _15771 = asfloat(uint3(heap_ByteAddressBuffer(_15726).Load<uint>(_15761 * 4 + 0), heap_ByteAddressBuffer(_15726).Load<uint>((_15761 + 1u) * 4 + 0), heap_ByteAddressBuffer(_15726).Load<uint>((_15761 + 2u) * 4 + 0)));
                            uint _15777 = min((_15725 + 48u), 2147483584u) >> 2u;
                            float3 _15787 = asfloat(uint3(heap_ByteAddressBuffer(_15726).Load<uint>(_15777 * 4 + 0), heap_ByteAddressBuffer(_15726).Load<uint>((_15777 + 1u) * 4 + 0), heap_ByteAddressBuffer(_15726).Load<uint>((_15777 + 2u) * 4 + 0)));
                            float _15788 = _15787.x;
                            float _15789 = _15787.y;
                            float _15790 = _15787.z;
                            precise float _15791 = _538 + _538;
                            precise float _15792 = 1.0f - mad(_15472, _15531, _15538);
                            precise float _15793 = _15706 * _559;
                            float _15796 = ((_15706 == 0.0f) || _571) ? 0.0f : _15793;
                            precise float _15798 = (-0.0f) - _15791;
                            float _15799 = mad(_15798, _15472, 1.0f);
                            precise float _15803 = _15796 * _15533;
                            float _15806 = ((_15796 == 0.0f) || _15571) ? 0.0f : _15803;
                            precise float _15811 = ((((1065353216u | _15389) & 2147483647u) == 0u) ? asfloat(1065353216u & _15389) : max(1.0f, asfloat(_15389))) * asfloat(_567 ? 1077936128u : 1099956224u);
                            float _15812 = mad(_15708, _15243, mad(_15799, _15245, _15246));
                            float _15813 = mad(_15708, _15225, mad(_15799, _15226, _15227));
                            float _15814 = mad(_15708, _15262, mad(_15799, _15263, _15264));
                            precise float _15815 = _15811 * _15806;
                            float _15819 = ((_15811 == 0.0f) || (_15806 == 0.0f)) ? 0.0f : _15815;
                            float _15824 = mad(_15755.x, _15548, mad(_15755.y, _15792, _15755.z));
                            float _15825 = mad(_15739.x, _15548, mad(_15739.y, _15792, _15739.z));
                            float _15826 = mad(_15771.x, _15548, mad(_15771.y, _15792, _15771.z));
                            float _15828 = abs(_15711.z);
                            precise float _15829 = _15824 * _15828;
                            bool _15830 = _15824 == 0.0f;
                            bool _15831 = _15828 == 0.0f;
                            float _15834 = abs(_15711.w);
                            precise float _15835 = _15824 * _15834;
                            bool _15836 = _15834 == 0.0f;
                            float _15839 = abs(_15711.x);
                            precise float _15840 = _15824 * _15839;
                            bool _15841 = _15839 == 0.0f;
                            float _15844 = abs(_15711.y);
                            precise float _15845 = _15824 * _15844;
                            bool _15846 = _15844 == 0.0f;
                            precise float _15849 = _15825 * _15828;
                            bool _15850 = _15825 == 0.0f;
                            precise float _15853 = (-0.0f) - ((_15830 || _15831) ? 0.0f : _15829);
                            precise float _15855 = _15825 * _15834;
                            precise float _15858 = _15825 * _15839;
                            precise float _15861 = _15825 * _15844;
                            precise float _15864 = (-0.0f) - ((_15830 || _15836) ? 0.0f : _15835);
                            precise float _15866 = (-0.0f) - ((_15830 || _15841) ? 0.0f : _15840);
                            precise float _15868 = (-0.0f) - ((_15830 || _15846) ? 0.0f : _15845);
                            precise float _15870 = _15826 * _15828;
                            bool _15871 = _15826 == 0.0f;
                            precise float _15874 = _15789 + mad(_15813, _1160, _15853);
                            precise float _15875 = (-0.0f) - ((_15850 || _15831) ? 0.0f : _15849);
                            precise float _15877 = _15826 * _15834;
                            precise float _15880 = _15826 * _15839;
                            precise float _15883 = (-0.0f) - ((_15850 || _15846) ? 0.0f : _15861);
                            precise float _15885 = _15789 + mad(_15813, _1160, _15868);
                            precise float _15886 = _15826 * _15844;
                            precise float _15889 = (-0.0f) - ((_15850 || _15836) ? 0.0f : _15855);
                            precise float _15891 = (-0.0f) - ((_15850 || _15841) ? 0.0f : _15858);
                            precise float _15893 = _15788 + mad(_15812, _1160, _15875);
                            precise float _15894 = _15789 + mad(_15813, _1160, _15866);
                            precise float _15895 = (-0.0f) - asfloat(heap_ByteAddressBuffer(_15481).Load<uint>((min(((_15515 < _15490) ? 276u : _15515), 2147483584u) >> 2u) * 4 + 0));
                            precise float _15896 = _15895 * _15874;
                            bool _15897 = _15895 == 0.0f;
                            bool _15898 = _15874 == 0.0f;
                            precise float _15901 = _15874 * _15874;
                            precise float _15903 = (-0.0f) - ((_15871 || _15831) ? 0.0f : _15870);
                            precise float _15905 = _15789 + mad(_15813, _1160, _15864);
                            precise float _15906 = (-0.0f) - ((_15871 || _15836) ? 0.0f : _15877);
                            precise float _15908 = (-0.0f) - ((_15871 || _15841) ? 0.0f : _15880);
                            precise float _15910 = (-0.0f) - ((_15871 || _15846) ? 0.0f : _15886);
                            precise float _15912 = _15895 * _15885;
                            bool _15913 = _15885 == 0.0f;
                            precise float _15916 = _15788 + mad(_15812, _1160, _15883);
                            precise float _15917 = _15885 * _15885;
                            precise float _15919 = _15790 + mad(_15814, _1160, _15903);
                            precise float _15920 = (-0.0f) - asfloat(heap_ByteAddressBuffer(_15481).Load<uint>((min(((_15507 < _15490) ? 272u : _15507), 2147483584u) >> 2u) * 4 + 0));
                            precise float _15923 = _15788 + mad(_15812, _1160, _15891);
                            precise float _15924 = _15895 * _15905;
                            bool _15925 = _15905 == 0.0f;
                            precise float _15928 = _15788 + mad(_15812, _1160, _15889);
                            precise float _15929 = _15905 * _15905;
                            precise float _15931 = _15790 + mad(_15814, _1160, _15908);
                            precise float _15932 = _15895 * _15894;
                            bool _15933 = _15894 == 0.0f;
                            precise float _15936 = _15894 * _15894;
                            precise float _15938 = _15790 + mad(_15814, _1160, _15910);
                            precise float _15941 = _15790 + mad(_15814, _1160, _15906);
                            uint _15942 = asuint(_15941);
                            precise float _15945 = (-0.0f) - asfloat(heap_ByteAddressBuffer(_15481).Load<uint>((min(((_15523 < _15490) ? 280u : _15523), 2147483584u) >> 2u) * 4 + 0));
                            float _15946 = mad(_15945, _15919, mad(_15920, _15893, (_15897 || _15898) ? 0.0f : _15896));
                            float _15950 = mad(_15945, _15938, mad(_15920, _15916, (_15897 || _15913) ? 0.0f : _15912));
                            precise float _15952 = (-0.0f) - _15946;
                            float _15954 = mad(_15945, _15941, mad(_15920, _15928, (_15897 || _15925) ? 0.0f : _15924));
                            float _15956 = mad(_15945, _15931, mad(_15920, _15923, (_15897 || _15933) ? 0.0f : _15932));
                            precise float _15958 = (-0.0f) - _15950;
                            precise float _15961 = (-0.0f) - _15954;
                            precise float _15963 = (-0.0f) - _15956;
                            float _15984 = asfloat((_15559 && (_15591 && ((0u != _15617) && (sqrt(mad(_15952, _15946, mad(_15919, _15919, mad(_15893, _15893, _15898 ? 0.0f : _15901)))) < _15819)))) ? 1065353216u : 0u);
                            precise float _15985 = _15589 * _15984;
                            float _15989 = ((_15589 == 0.0f) || (_15984 == 0.0f)) ? 0.0f : _15985;
                            float _15994 = asfloat((_15559 && (_15591 && ((0u != _15623) && (sqrt(mad(_15958, _15950, mad(_15938, _15938, mad(_15916, _15916, _15913 ? 0.0f : _15917)))) < _15819)))) ? 1065353216u : 0u);
                            precise float _15995 = _15568 * _15994;
                            float _15999 = ((_15568 == 0.0f) || (_15994 == 0.0f)) ? 0.0f : _15995;
                            float _16000 = asfloat((_15559 && (_15591 && ((0u != _15613) && (sqrt(mad(_15961, _15954, mad(_15941, _15941, mad(_15928, _15928, _15925 ? 0.0f : _15929)))) < _15819)))) ? 1065353216u : 0u);
                            precise float _16002 = _15586 * _16000;
                            float _16006 = ((_15586 == 0.0f) || (_16000 == 0.0f)) ? 0.0f : _16002;
                            float _16007 = asfloat((_15559 && (_15591 && ((0u != _15615) && (sqrt(mad(_15963, _15956, mad(_15931, _15931, mad(_15923, _15923, _15933 ? 0.0f : _15936)))) < _15819)))) ? 1065353216u : 0u);
                            precise float _16009 = _15582 * _16007;
                            float _16013 = ((_15582 == 0.0f) || (_16007 == 0.0f)) ? 0.0f : _16009;
                            precise float _16014 = mad(_15586, _16000, _15989) + mad(_15582, _16007, _15999);
                            uint _40135;
                            uint _40137;
                            uint _40139;
                            uint _40141;
                            uint _40143;
                            uint _40145;
                            if (9.9999997473787516355514526367188e-05f < _16014)
                            {
                                precise float _16017 = 1.0f / _16014;
                                precise float _16018 = _16017 * _15989;
                                bool _16019 = _16017 == 0.0f;
                                float _16022 = (_16019 || (_15989 == 0.0f)) ? 0.0f : _16018;
                                precise float _16023 = _16017 * _16006;
                                float _16026 = (_16019 || (_16006 == 0.0f)) ? 0.0f : _16023;
                                precise float _16027 = _16017 * _15999;
                                float _16030 = (_16019 || (_15999 == 0.0f)) ? 0.0f : _16027;
                                precise float _16031 = _16017 * _16013;
                                float _16034 = (_16019 || (_16013 == 0.0f)) ? 0.0f : _16031;
                                precise float _16035 = _15646 * _16022;
                                bool _16037 = _16022 == 0.0f;
                                precise float _16040 = _15641 * _16022;
                                float _16049 = mad((_15629 == 0.0f) ? 0.0f : _15642, _16034, mad((_15632 == 0.0f) ? 0.0f : _15652, _16030, mad(_15635, _16026, ((_15641 == 0.0f) || _16037) ? 0.0f : _16040)));
                                precise float _16050 = 1.0f + mad(_15648, _16034, mad(float(_15623 & 255u), _16030, mad(float(_15613 & 255u), _16026, ((_15646 == 0.0f) || _16037) ? 0.0f : _16035)));
                                uint _16054 = asuint(_16050) | _15412;
                                float _16058 = ((_16054 & 2147483647u) == 0u) ? asfloat(_16054) : min(_16050, asfloat(_15412));
                                uint _16059 = asuint(_16058);
                                precise float _16061 = asfloat(_15099) - _16049;
                                precise float _16069 = 1.0f / ((((1065353216u | _16059) & 2147483647u) == 0u) ? asfloat(1065353216u & _16059) : max(1.0f, _16058));
                                _40135 = _15942;
                                _40137 = _15636;
                                _40139 = _15649;
                                _40141 = _15615;
                                _40143 = _16059;
                                _40145 = asuint(mad(_16069, _16061, _16049));
                            }
                            else
                            {
                                _40135 = _15942;
                                _40137 = _15636;
                                _40139 = _15649;
                                _40141 = _15615;
                                _40143 = 1065353216u;
                                _40145 = _15099;
                            }
                            _40136 = _40135;
                            _40138 = _40137;
                            _40140 = _40139;
                            _40142 = _40141;
                            _40144 = _40143;
                            _40146 = _40145;
                        }
                        _16072 = _40136;
                        _16073 = _40138;
                        _16074 = _40140;
                        _16075 = _40142;
                        _16076 = _40144;
                        _16077 = _40146;
                    }
                    uint _16082 = min((((_104 + 352u) >> 5u) << 2u), 2147483584u);
                    float _16083 = asfloat(_16076);
                    float _16084 = WaveActiveMin(_16083);
                    uint _16085 = asuint(_16084);
                    float _16094 = asfloat(_15410);
                    precise float _16095 = _16094 + _16094;
                    precise float _16097 = 1.0f / ((((_16085 | 1065353216u) & 2147483647u) == 0u) ? asfloat(_16085 & 1065353216u) : max(_16084, 1.0f));
                    precise float _16101 = 0.5f + _16083;
                    uint _16102 = (0.000244140625f <= asfloat(_16077)) ? _16077 : 0u;
                    uint _16105 = ((uint(countbits(_15110.x) != 0u) != 0u) ? ((0u != _951) || _15321) : _15321) ? asuint(_16095) : _15410;
                    uint _16106 = uint(_16101);
                    float _16107 = asfloat(_16102);
                    uint _16109 = WaveReadLaneFirst(_16102);
                    float _16119 = (((1073741824u | _16105) & 2147483647u) == 0u) ? asfloat(1073741824u & _16105) : max(2.0f, asfloat(_16105));
                    precise float _16124 = _16097 * _16119;
                    uint4 _16132 = WaveActiveBallot(!(asfloat(_16109) == _16107));
                    bool _16138 = ((countbits(_16132.x) != 0u) ? 0u : 1u) != 0u;
                    uint _16140 = WaveReadLaneFirst(asuint(((_16097 == 0.0f) || (_16119 == 0.0f)) ? 0.0f : _16124));
                    heap_RWTexture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((_16082 >> 2u) * 4 + 0))), NULL_SLOT))[uint2(_415, _416)] = asfloat((((15u < _16106) ? 15u : _16106) << 8u) | uint(mad(255.0f, sqrt(_16107), 0.5f))).xxxx;
                    uint _16175 = asuint(asfloat(table_lists.Load<uint>((_139 >> 2u) * 4 + 0)));
                    uint _16176 = min(_16175, NULL_SLOT);
                    uint _16185 = asuint(asfloat(view_shifts.Load<uint>((min((min(_16175, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                    uint _16186 = 4u + _16185;
                    float _16193 = asfloat(heap_ByteAddressBuffer(_16176).Load<uint>((min(((_16186 < _16185) ? 4u : _16186), 2147483584u) >> 2u) * 4 + 0));
                    uint _16194 = 8u + _16185;
                    float _16201 = asfloat(heap_ByteAddressBuffer(_16176).Load<uint>((min(((_16194 < _16185) ? 8u : _16194), 2147483584u) >> 2u) * 4 + 0));
                    uint _16202 = 12u + _16185;
                    uint _16216 = asuint(heap_Texture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((_292 >> 2u) * 4 + 0))), NULL_SLOT)).Load(int3(uint2(_568, _557), 0u)).y);
                    precise float _16217 = asfloat(heap_ByteAddressBuffer(_16176).Load<uint>((min(((_16202 < _16185) ? 12u : _16202), 2147483584u) >> 2u) * 4 + 0)) + 1.0f;
                    precise float _16218 = _16217 - heap_Texture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((_278 >> 2u) * 4 + 0))), NULL_SLOT)).Load(int3(uint2(_568, _557), 0u)).x;
                    uint _16221 = 7u & _16216;
                    precise float _16222 = 1.0f / _16218;
                    uint _16223 = 1u & (_16216 >> 6u);
                    precise float _16227 = _16201 * _16222;
                    bool _16228 = _16201 == 0.0f;
                    float _16231 = (_16228 || (_16222 == 0.0f)) ? 0.0f : _16227;
                    precise float _16234 = (-0.0f) - _16231;
                    float _16235 = ((1u == (3u & _16216)) || ((2u == _16221) || (1u == _16223))) ? _16234 : _16231;
                    uint _16263;
                    uint _16264;
                    uint _16265;
                    if (_15321)
                    {
                        precise float _16237 = 1.0f / abs(_16235);
                        precise float _16238 = (-0.0f) - _1160;
                        float _16239 = mad(_16238, _16237, 1.0f);
                        uint _16240 = asuint(_16239);
                        bool _16242 = 0.0199999995529651641845703125f > abs(_16239);
                        _16263 = _16242 ? ((_16242 && ((_16242 ? ((_16242 ? ((_16242 && (0.0f > _16235)) ? 4294967295u : 0u) : 4294967295u) + uint(_16242 && (0.0f < _16235))) : 4294967295u) != (_16242 ? ((_16242 ? (_567 ? 4294967295u : 0u) : _16240) + uint(_16242 && (0.0f < _552))) : _16240))) ? 4294967295u : 0u) : 4294967295u;
                        _16264 = 0u;
                        _16265 = _15099;
                    }
                    else
                    {
                        _16263 = _16221;
                        _16264 = _16223;
                        _16265 = _16074;
                    }
                    uint _17002;
                    uint _17003;
                    uint _17004;
                    uint _17005;
                    uint _17006;
                    uint _17007;
                    uint _17008;
                    if (_15321)
                    {
                        _17002 = _16263;
                        _17003 = _16264;
                        _17004 = _16072;
                        _17005 = _16073;
                        _17006 = _16265;
                        _17007 = _16075;
                        _17008 = _16076;
                    }
                    else
                    {
                        uint _16283 = asuint(asfloat(table_lists.Load<uint>((_139 >> 2u) * 4 + 0)));
                        uint _16284 = min(_16283, NULL_SLOT);
                        uint _16293 = asuint(asfloat(view_shifts.Load<uint>((min((min(_16283, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                        uint _16294 = 68u + _16293;
                        float _16301 = asfloat(heap_ByteAddressBuffer(_16284).Load<uint>((min(((_16294 < _16293) ? 68u : _16294), 2147483584u) >> 2u) * 4 + 0));
                        uint _16302 = 72u + _16293;
                        float _16309 = asfloat(heap_ByteAddressBuffer(_16284).Load<uint>((min(((_16302 < _16293) ? 72u : _16302), 2147483584u) >> 2u) * 4 + 0));
                        uint _16310 = 76u + _16293;
                        float _16317 = asfloat(heap_ByteAddressBuffer(_16284).Load<uint>((min(((_16310 < _16293) ? 76u : _16310), 2147483584u) >> 2u) * 4 + 0));
                        uint _16318 = 80u + _16293;
                        float _16325 = asfloat(heap_ByteAddressBuffer(_16284).Load<uint>((min(((_16318 < _16293) ? 80u : _16318), 2147483584u) >> 2u) * 4 + 0));
                        uint _16333 = asuint(asfloat(table_lists.Load<uint>((min(((_104 >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                        uint _16334 = min(_16333, NULL_SLOT);
                        uint _16343 = asuint(asfloat(view_shifts.Load<uint>((min((min(_16333, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                        precise float _16357 = 0.5f + float(_557);
                        precise float _16358 = 0.5f + float(_568);
                        float4 _16359 = heap_Texture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((min((((_104 + 256u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0))), NULL_SLOT)).Load(int3(uint2(_568, _557), 0u));
                        precise float _16363 = 1.0f / _16309;
                        uint _16364 = 272u + _16343;
                        uint _16372 = 276u + _16343;
                        uint _16380 = 280u + _16343;
                        precise float _16388 = _16359.x + _16358;
                        precise float _16389 = _16359.y + _16357;
                        precise float _16390 = 1.0f / _16301;
                        precise float _16391 = _16317 * _16388;
                        bool _16392 = _16317 == 0.0f;
                        float _16395 = (_16392 || (_16388 == 0.0f)) ? 0.0f : _16391;
                        precise float _16396 = _16325 * _16389;
                        bool _16397 = _16325 == 0.0f;
                        float _16400 = (_16397 || (_16389 == 0.0f)) ? 0.0f : _16396;
                        float _16401 = mad(_16301, _16395, -0.5f);
                        float _16402 = mad(_16309, _16400, -0.5f);
                        float _16403 = mad(_16395, 2.0f, -1.0f);
                        float _16408 = frac(_16401);
                        float _16410 = (_16408 >= 1.0f) ? 0.999999940395355224609375f : _16408;
                        float _16411 = frac(_16402);
                        float _16413 = (_16411 >= 1.0f) ? 0.999999940395355224609375f : _16411;
                        bool _16415 = abs(_16403) < 1.0f;
                        precise float _16416 = 1.0f + floor(_16401);
                        precise float _16417 = 1.0f + floor(_16402);
                        precise float _16418 = 1.0f - _16413;
                        precise float _16419 = _16413 * _16410;
                        bool _16420 = _16413 == 0.0f;
                        bool _16421 = _16410 == 0.0f;
                        float _16423 = (_16420 || _16421) ? 0.0f : _16419;
                        precise float _16424 = _16416 * _16390;
                        bool _16425 = _16416 == 0.0f;
                        precise float _16429 = _16417 * _16363;
                        bool _16430 = _16417 == 0.0f;
                        bool _16431 = _16363 == 0.0f;
                        precise float _16434 = _16418 * _16410;
                        bool _16435 = _16418 == 0.0f;
                        float _16437 = (_16435 || _16421) ? 0.0f : _16434;
                        float4 _16441 = heap_Texture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((min((((_104 + 160u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0))), NULL_SLOT)).GatherRed(_61, float2((_16425 || (_16390 == 0.0f)) ? 0.0f : _16424, (_16430 || _16431) ? 0.0f : _16429));
                        uint _16443 = asuint(_16441.x);
                        uint _16445 = asuint(_16441.y);
                        uint _16447 = asuint(_16441.z);
                        uint _16449 = asuint(_16441.w);
                        precise float _16450 = 1.0f - _16410;
                        bool _16452 = abs(mad(_16400, 2.0f, -1.0f)) < 1.0f;
                        precise float _16453 = _16418 * _16450;
                        bool _16454 = _16450 == 0.0f;
                        float _16456 = (_16435 || _16454) ? 0.0f : _16453;
                        precise float _16458 = _16450 * _16413;
                        float _16460 = (_16454 || _16420) ? 0.0f : _16458;
                        float _16462 = float(_16449 & 255u);
                        float _16464 = float(_16447 & 255u);
                        float _16466 = float(_16443 & 255u);
                        float _16468 = float(_16445 & 255u);
                        uint _16470 = (_16447 >> 8u) & 15u;
                        precise float _16471 = 0.0039215688593685626983642578125f * _16462;
                        float _16473 = (_16462 == 0.0f) ? 0.0f : _16471;
                        uint _16475 = (_16443 >> 8u) & 15u;
                        uint _16477 = (_16445 >> 8u) & 15u;
                        precise float _16478 = 0.0039215688593685626983642578125f * _16464;
                        float _16480 = (_16464 == 0.0f) ? 0.0f : _16478;
                        uint _16482 = (_16449 >> 8u) & 15u;
                        precise float _16483 = 0.0039215688593685626983642578125f * _16466;
                        float _16485 = (_16466 == 0.0f) ? 0.0f : _16483;
                        precise float _16486 = 0.0039215688593685626983642578125f * _16468;
                        float _16488 = (_16468 == 0.0f) ? 0.0f : _16486;
                        float _16490 = float(_16470 & 255u);
                        precise float _16491 = _16480 * _16480;
                        float _16493 = (_16480 == 0.0f) ? 0.0f : _16491;
                        precise float _16496 = _16485 * _16485;
                        precise float _16503 = _16473 * _16473;
                        precise float _16506 = _16488 * _16488;
                        float _16508 = (_16488 == 0.0f) ? 0.0f : _16506;
                        uint _16976;
                        uint _16977;
                        uint _16978;
                        uint _16979;
                        uint _16980;
                        uint _16981;
                        if (_16415 ? (!_16452) : true)
                        {
                            _16976 = 1065353216u;
                            _16977 = asuint(_16456);
                            _16978 = 4294967295u;
                            _16979 = _15099;
                            _16980 = _16449;
                            _16981 = _16076;
                        }
                        else
                        {
                            precise float _16524 = _16317 * _16416;
                            precise float _16527 = _16325 * _16417;
                            precise float _16530 = _16193 + _16193;
                            precise float _16532 = _16357 + _16357;
                            precise float _16533 = 1.0f - mad(_16325, _16389, _16400);
                            float _16534 = abs(_16235);
                            precise float _16535 = _16534 * _16530;
                            float _16539 = ((_16534 == 0.0f) || (_16530 == 0.0f)) ? 0.0f : _16535;
                            uint _16548 = asuint(asfloat(table_lists.Load<uint>((_169 >> 2u) * 4 + 0)));
                            bool _16550 = (_16548 >> 31u) != 0u;
                            uint _16553 = _16550 ? (_16548 << 4u) : 0u;
                            uint _16554 = min((_16550 ? HEAP_VIEW_SLOT : _16548), NULL_SLOT);
                            uint _16557 = min(_16553, 2147483584u) >> 2u;
                            float3 _16567 = asfloat(uint3(heap_ByteAddressBuffer(_16554).Load<uint>(_16557 * 4 + 0), heap_ByteAddressBuffer(_16554).Load<uint>((_16557 + 1u) * 4 + 0), heap_ByteAddressBuffer(_16554).Load<uint>((_16557 + 2u) * 4 + 0)));
                            uint _16573 = min((_16553 + 16u), 2147483584u) >> 2u;
                            float3 _16583 = asfloat(uint3(heap_ByteAddressBuffer(_16554).Load<uint>(_16573 * 4 + 0), heap_ByteAddressBuffer(_16554).Load<uint>((_16573 + 1u) * 4 + 0), heap_ByteAddressBuffer(_16554).Load<uint>((_16573 + 2u) * 4 + 0)));
                            uint _16589 = min((_16553 + 32u), 2147483584u) >> 2u;
                            float3 _16599 = asfloat(uint3(heap_ByteAddressBuffer(_16554).Load<uint>(_16589 * 4 + 0), heap_ByteAddressBuffer(_16554).Load<uint>((_16589 + 1u) * 4 + 0), heap_ByteAddressBuffer(_16554).Load<uint>((_16589 + 2u) * 4 + 0)));
                            uint _16605 = min((_16553 + 48u), 2147483584u) >> 2u;
                            float3 _16615 = asfloat(uint3(heap_ByteAddressBuffer(_16554).Load<uint>(_16605 * 4 + 0), heap_ByteAddressBuffer(_16554).Load<uint>((_16605 + 1u) * 4 + 0), heap_ByteAddressBuffer(_16554).Load<uint>((_16605 + 2u) * 4 + 0)));
                            float _16616 = _16615.x;
                            float _16617 = _16615.y;
                            float _16618 = _16615.z;
                            uint _16623 = asuint(asfloat(table_lists.Load<uint>((_139 >> 2u) * 4 + 0)));
                            uint _16624 = min(_16623, NULL_SLOT);
                            uint _16633 = asuint(asfloat(view_shifts.Load<uint>((min((min(_16623, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                            uint _16634 = 16u + _16633;
                            uint _16642 = 20u + _16633;
                            uint _16650 = 24u + _16633;
                            uint _16658 = 28u + _16633;
                            uint _16666 = 32u + _16633;
                            uint _16674 = 36u + _16633;
                            uint _16682 = 40u + _16633;
                            uint _16690 = 44u + _16633;
                            uint _16698 = 48u + _16633;
                            precise float _16706 = _16358 + _16358;
                            precise float _16707 = (-0.0f) - _16532;
                            float _16708 = mad(_16707, _16325, 1.0f);
                            float4 _16720 = heap_Texture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((min((((_104 + 224u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0))), NULL_SLOT)).GatherRed(_61, float2((_16392 || _16425) ? 0.0f : _16524, (_16397 || _16430) ? 0.0f : _16527));
                            float _16725 = mad(_16706, _16317, -1.0f);
                            precise float _16728 = _16539 * _16363;
                            float _16731 = ((_16539 == 0.0f) || _16431) ? 0.0f : _16728;
                            float _16737 = mad(_16583.x, _16403, mad(_16583.y, _16533, _16583.z));
                            float _16738 = mad(_16567.x, _16403, mad(_16567.y, _16533, _16567.z));
                            float _16740 = mad(_16599.x, _16403, mad(_16599.y, _16533, _16599.z));
                            precise float _16742 = ((((1065353216u | _15389) & 2147483647u) == 0u) ? asfloat(1065353216u & _15389) : max(1.0f, asfloat(_15389))) * asfloat((_16415 && (_16452 && (0.0f > _16235))) ? 1077936128u : 1099956224u);
                            float _16743 = mad(asfloat(heap_ByteAddressBuffer(_16624).Load<uint>((min(((_16658 < _16633) ? 28u : _16658), 2147483584u) >> 2u) * 4 + 0)), _16725, mad(_16708, asfloat(heap_ByteAddressBuffer(_16624).Load<uint>((min(((_16666 < _16633) ? 32u : _16666), 2147483584u) >> 2u) * 4 + 0)), asfloat(heap_ByteAddressBuffer(_16624).Load<uint>((min(((_16674 < _16633) ? 36u : _16674), 2147483584u) >> 2u) * 4 + 0))));
                            float _16744 = mad(asfloat(heap_ByteAddressBuffer(_16624).Load<uint>((min(((_16634 < _16633) ? 16u : _16634), 2147483584u) >> 2u) * 4 + 0)), _16725, mad(_16708, asfloat(heap_ByteAddressBuffer(_16624).Load<uint>((min(((_16642 < _16633) ? 20u : _16642), 2147483584u) >> 2u) * 4 + 0)), asfloat(heap_ByteAddressBuffer(_16624).Load<uint>((min(((_16650 < _16633) ? 24u : _16650), 2147483584u) >> 2u) * 4 + 0))));
                            float _16745 = mad(asfloat(heap_ByteAddressBuffer(_16624).Load<uint>((min(((_16682 < _16633) ? 40u : _16682), 2147483584u) >> 2u) * 4 + 0)), _16725, mad(_16708, asfloat(heap_ByteAddressBuffer(_16624).Load<uint>((min(((_16690 < _16633) ? 44u : _16690), 2147483584u) >> 2u) * 4 + 0)), asfloat(heap_ByteAddressBuffer(_16624).Load<uint>((min(((_16698 < _16633) ? 48u : _16698), 2147483584u) >> 2u) * 4 + 0))));
                            precise float _16746 = _16742 * _16731;
                            float _16750 = ((_16742 == 0.0f) || (_16731 == 0.0f)) ? 0.0f : _16746;
                            float _16751 = abs(_16720.z);
                            precise float _16752 = _16737 * _16751;
                            bool _16753 = _16737 == 0.0f;
                            bool _16754 = _16751 == 0.0f;
                            float _16757 = abs(_16720.y);
                            precise float _16758 = _16737 * _16757;
                            bool _16759 = _16757 == 0.0f;
                            float _16762 = abs(_16720.w);
                            precise float _16763 = _16737 * _16762;
                            bool _16764 = _16762 == 0.0f;
                            precise float _16767 = _16738 * _16751;
                            bool _16768 = _16738 == 0.0f;
                            float _16771 = abs(_16720.x);
                            precise float _16772 = _16737 * _16771;
                            bool _16773 = _16771 == 0.0f;
                            precise float _16776 = (-0.0f) - ((_16753 || _16754) ? 0.0f : _16752);
                            precise float _16778 = (-0.0f) - ((_16753 || _16759) ? 0.0f : _16758);
                            precise float _16780 = _16738 * _16757;
                            precise float _16783 = _16738 * _16762;
                            precise float _16786 = (-0.0f) - ((_16753 || _16764) ? 0.0f : _16763);
                            precise float _16788 = (-0.0f) - ((_16753 || _16773) ? 0.0f : _16772);
                            precise float _16790 = _16740 * _16751;
                            bool _16791 = _16740 == 0.0f;
                            precise float _16794 = (-0.0f) - ((_16768 || _16754) ? 0.0f : _16767);
                            precise float _16796 = _16740 * _16757;
                            precise float _16799 = _16617 + mad(_16743, _16534, _16776);
                            precise float _16800 = (-0.0f) - ((_16768 || _16759) ? 0.0f : _16780);
                            precise float _16802 = _16738 * _16771;
                            precise float _16805 = _16617 + mad(_16743, _16534, _16778);
                            precise float _16806 = _16740 * _16762;
                            precise float _16809 = (-0.0f) - ((_16768 || _16764) ? 0.0f : _16783);
                            precise float _16811 = _16617 + mad(_16743, _16534, _16786);
                            precise float _16812 = (-0.0f) - ((_16791 || _16754) ? 0.0f : _16790);
                            precise float _16814 = (-0.0f) - ((_16791 || _16759) ? 0.0f : _16796);
                            precise float _16816 = (-0.0f) - asfloat(heap_ByteAddressBuffer(_16334).Load<uint>((min(((_16372 < _16343) ? 276u : _16372), 2147483584u) >> 2u) * 4 + 0));
                            precise float _16817 = _16816 * _16799;
                            bool _16818 = _16816 == 0.0f;
                            bool _16819 = _16799 == 0.0f;
                            precise float _16822 = _16616 + mad(_16744, _16534, _16794);
                            uint _16823 = asuint(_16822);
                            precise float _16824 = _16799 * _16799;
                            precise float _16826 = _16740 * _16771;
                            precise float _16829 = (-0.0f) - ((_16768 || _16773) ? 0.0f : _16802);
                            precise float _16831 = _16616 + mad(_16744, _16534, _16800);
                            precise float _16832 = _16816 * _16805;
                            bool _16833 = _16805 == 0.0f;
                            precise float _16836 = _16805 * _16805;
                            precise float _16838 = _16617 + mad(_16743, _16534, _16788);
                            precise float _16839 = (-0.0f) - ((_16791 || _16764) ? 0.0f : _16806);
                            precise float _16841 = _16816 * _16811;
                            bool _16842 = _16811 == 0.0f;
                            precise float _16845 = _16616 + mad(_16744, _16534, _16809);
                            precise float _16846 = _16811 * _16811;
                            precise float _16848 = (-0.0f) - ((_16791 || _16773) ? 0.0f : _16826);
                            precise float _16850 = _16616 + mad(_16744, _16534, _16829);
                            precise float _16851 = _16816 * _16838;
                            bool _16852 = _16838 == 0.0f;
                            precise float _16855 = _16838 * _16838;
                            precise float _16857 = _16618 + mad(_16745, _16534, _16812);
                            precise float _16858 = (-0.0f) - asfloat(heap_ByteAddressBuffer(_16334).Load<uint>((min(((_16364 < _16343) ? 272u : _16364), 2147483584u) >> 2u) * 4 + 0));
                            precise float _16861 = _16618 + mad(_16745, _16534, _16814);
                            precise float _16864 = _16618 + mad(_16745, _16534, _16839);
                            precise float _16867 = (-0.0f) - asfloat(heap_ByteAddressBuffer(_16334).Load<uint>((min(((_16380 < _16343) ? 280u : _16380), 2147483584u) >> 2u) * 4 + 0));
                            float _16868 = mad(_16867, _16857, mad(_16858, _16822, (_16818 || _16819) ? 0.0f : _16817));
                            precise float _16870 = _16618 + mad(_16745, _16534, _16848);
                            float _16873 = mad(_16867, _16861, mad(_16858, _16831, (_16818 || _16833) ? 0.0f : _16832));
                            float _16875 = mad(_16867, _16864, mad(_16858, _16845, (_16818 || _16842) ? 0.0f : _16841));
                            uint _16876 = asuint(_16875);
                            float _16878 = mad(_16867, _16870, mad(_16858, _16850, (_16818 || _16852) ? 0.0f : _16851));
                            precise float _16880 = (-0.0f) - _16868;
                            precise float _16882 = (-0.0f) - _16873;
                            precise float _16884 = (-0.0f) - _16875;
                            precise float _16886 = (-0.0f) - _16878;
                            float _16899 = asfloat((_16415 && (_16452 && ((0u != _16470) && (sqrt(mad(_16880, _16868, mad(_16857, _16857, mad(_16822, _16822, _16819 ? 0.0f : _16824)))) < _16750)))) ? 1065353216u : 0u);
                            precise float _16900 = _16437 * _16899;
                            float _16904 = ((_16437 == 0.0f) || (_16899 == 0.0f)) ? 0.0f : _16900;
                            float _16914 = asfloat((_16415 && (_16452 && ((0u != _16477) && (sqrt(mad(_16882, _16873, mad(_16861, _16861, mad(_16831, _16831, _16833 ? 0.0f : _16836)))) < _16750)))) ? 1065353216u : 0u);
                            precise float _16915 = _16423 * _16914;
                            float _16919 = ((_16423 == 0.0f) || (_16914 == 0.0f)) ? 0.0f : _16915;
                            float _16924 = asfloat((_16415 && (_16452 && ((0u != _16482) && (sqrt(mad(_16884, _16875, mad(_16864, _16864, mad(_16845, _16845, _16842 ? 0.0f : _16846)))) < _16750)))) ? 1065353216u : 0u);
                            precise float _16926 = _16456 * _16924;
                            float _16930 = ((_16456 == 0.0f) || (_16924 == 0.0f)) ? 0.0f : _16926;
                            float _16931 = asfloat((_16415 && (_16452 && ((0u != _16475) && (sqrt(mad(_16886, _16878, mad(_16870, _16870, mad(_16850, _16850, _16852 ? 0.0f : _16855)))) < _16750)))) ? 1065353216u : 0u);
                            precise float _16933 = _16460 * _16931;
                            float _16937 = ((_16460 == 0.0f) || (_16931 == 0.0f)) ? 0.0f : _16933;
                            uint _16938 = asuint(_16937);
                            precise float _16939 = mad(_16456, _16924, _16904) + mad(_16460, _16931, _16919);
                            uint _40129;
                            uint _40130;
                            uint _40131;
                            uint _40132;
                            uint _40133;
                            uint _40134;
                            if (9.9999997473787516355514526367188e-05f < _16939)
                            {
                                precise float _16941 = 1.0f / _16939;
                                precise float _16942 = _16941 * _16904;
                                bool _16943 = _16941 == 0.0f;
                                float _16946 = (_16943 || (_16904 == 0.0f)) ? 0.0f : _16942;
                                precise float _16947 = _16941 * _16930;
                                float _16950 = (_16943 || (_16930 == 0.0f)) ? 0.0f : _16947;
                                precise float _16951 = _16941 * _16919;
                                float _16954 = (_16943 || (_16919 == 0.0f)) ? 0.0f : _16951;
                                precise float _16955 = _16490 * _16946;
                                bool _16957 = _16946 == 0.0f;
                                precise float _16960 = _16493 * _16946;
                                precise float _16966 = _16941 * _16937;
                                float _16969 = (_16943 || (_16937 == 0.0f)) ? 0.0f : _16966;
                                _40129 = asuint(mad(float(_16475 & 255u), _16969, mad(float(_16477 & 255u), _16954, mad(float(_16482 & 255u), _16950, ((_16490 == 0.0f) || _16957) ? 0.0f : _16955))));
                                _40130 = _16938;
                                _40131 = 0u;
                                _40132 = asuint(mad((_16485 == 0.0f) ? 0.0f : _16496, _16969, mad(_16508, _16954, mad((_16473 == 0.0f) ? 0.0f : _16503, _16950, ((_16493 == 0.0f) || _16957) ? 0.0f : _16960))));
                                _40133 = _16823;
                                _40134 = _16876;
                            }
                            else
                            {
                                _40129 = 1065353216u;
                                _40130 = _16938;
                                _40131 = 4294967295u;
                                _40132 = _15099;
                                _40133 = _16823;
                                _40134 = _16876;
                            }
                            _16976 = _40129;
                            _16977 = _40130;
                            _16978 = _40131;
                            _16979 = _40132;
                            _16980 = _40133;
                            _16981 = _40134;
                        }
                        bool _16982 = 4294967295u == _16978;
                        precise float _16985 = 1.0f / abs(_16235);
                        precise float _16988 = (-0.0f) - _1160;
                        _17002 = (0u != (_16982 ? ((_16982 && (abs(asfloat(_16982 ? asuint(mad(_16988, asfloat(_16982 ? asuint(_16985) : _16977), 1.0f)) : _16977)) >= asfloat(_15387))) ? uint(_16982) : 0u) : 0u)) ? 4294967295u : 0u;
                        _17003 = _16976;
                        _17004 = asuint(_16508);
                        _17005 = _16978;
                        _17006 = _16979;
                        _17007 = _16980;
                        _17008 = _16981;
                    }
                    uint _17099;
                    uint _17100;
                    if (4294967295u == _17002)
                    {
                        precise float _17012 = 1.0f / abs(asfloat(_15341));
                        float _17013 = asfloat(_15362);
                        precise float _17014 = 0.25f * _17013;
                        bool _17015 = _17013 == 0.0f;
                        precise float _17017 = 1.0f / _1160;
                        float _17018 = asfloat(_15099);
                        precise float _17022 = 1.0f / abs(asfloat(_15189));
                        precise float _17024 = (-0.0f) - abs(_16235);
                        float _17026 = asfloat(_15366);
                        precise float _17030 = 1.0f / abs(asfloat(_15359));
                        bool _17033 = 0.02500000037252902984619140625f > abs(mad(_17024, _17012, 1.0f));
                        float _17035 = asfloat(_15334);
                        bool _17040 = 0.02500000037252902984619140625f > abs(mad(_17024, _17017, 1.0f));
                        bool _17043 = 0.02500000037252902984619140625f > abs(mad(_17024, _17022, 1.0f));
                        bool _17047 = 0.02500000037252902984619140625f > abs(mad(_17024, _17030, 1.0f));
                        uint _40127;
                        uint _40128;
                        if (_17033 ? false : (_17040 ? false : (_17043 ? false : (!_17047))))
                        {
                            _40127 = 0u;
                            _40128 = asuint(mad(0.25f, _17035, mad(0.25f, _17026, mad(0.25f, _17018, _17015 ? 0.0f : _17014))));
                        }
                        else
                        {
                            float _17054 = asfloat(_17040 ? 1065353216u : 0u);
                            float _17055 = asfloat(_17033 ? 1065353216u : 0u);
                            precise float _17056 = _17054 + _17055;
                            float _17057 = asfloat(_17047 ? 1065353216u : 0u);
                            float _17058 = asfloat(_17043 ? 1065353216u : 0u);
                            precise float _17059 = _17057 + _17058;
                            precise float _17060 = _17056 + _17059;
                            precise float _17061 = 1.0f / _17060;
                            precise float _17062 = _17061 * _17055;
                            bool _17063 = _17061 == 0.0f;
                            float _17066 = (_17063 || (_17055 == 0.0f)) ? 0.0f : _17062;
                            precise float _17067 = _17061 * _17054;
                            float _17070 = (_17063 || (_17054 == 0.0f)) ? 0.0f : _17067;
                            precise float _17071 = _17061 * _17058;
                            float _17074 = (_17063 || (_17058 == 0.0f)) ? 0.0f : _17071;
                            precise float _17075 = _17013 * _17066;
                            bool _17076 = _17066 == 0.0f;
                            float _17079 = asfloat(_15374);
                            precise float _17080 = _17079 * _17066;
                            precise float _17087 = _17061 * _17057;
                            float _17090 = (_17063 || (_17057 == 0.0f)) ? 0.0f : _17087;
                            _40127 = asuint(mad(asfloat(_15369), _17090, mad(asfloat(_15370), _17074, mad(asfloat(_15364), _17070, ((_17079 == 0.0f) || _17076) ? 0.0f : _17080))));
                            _40128 = asuint(mad(_17035, _17090, mad(_17026, _17074, mad(_17018, _17070, (_17015 || _17076) ? 0.0f : _17075))));
                        }
                        _17099 = _40127;
                        _17100 = _40128;
                    }
                    else
                    {
                        _17099 = _17003;
                        _17100 = _17006;
                    }
                    uint _17103 = (0.000244140625f <= asfloat(_17100)) ? _17100 : 0u;
                    float _17109 = asfloat(_17103);
                    uint _17124;
                    uint _17125;
                    uint _17126;
                    if (countbits(WaveActiveBallot(!(asfloat(WaveReadLaneAt(_17103, firstbitlow(WaveActiveBallot(true).x))) == _17109)).x) != 0u)
                    {
                        _17124 = 0u;
                        _17125 = 0u;
                        _17126 = 0u;
                    }
                    else
                    {
                        _17124 = uint((0.0f == _17109) && ((0.0f == _16107) && _16138));
                        _17125 = uint((1.0f == _17109) && (_16138 && (1.0f == _16107)));
                        _17126 = uint(_16138);
                    }
                    precise float _17129 = 0.5f + asfloat(_17099);
                    uint _17138 = WaveReadLaneFirst(_17126);
                    uint _17139 = uint(_17129);
                    heap_RWTexture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((_16082 >> 2u) * 4 + 0))), NULL_SLOT))[uint2(_568, _557)] = asfloat((((15u < _17139) ? 15u : _17139) << 8u) | uint(mad(255.0f, sqrt(_17109), 0.5f))).xxxx;
                    uint _17171 = asuint(heap_Texture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((_292 >> 2u) * 4 + 0))), NULL_SLOT)).Load(int3(uint2(_556, _555), 0u)).y);
                    precise float _17172 = _16217 - heap_Texture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((_278 >> 2u) * 4 + 0))), NULL_SLOT)).Load(int3(uint2(_556, _555), 0u)).x;
                    uint _17175 = 7u & _17171;
                    precise float _17176 = 1.0f / _17172;
                    uint _17177 = 1u & (_17171 >> 6u);
                    precise float _17181 = _16201 * _17176;
                    float _17184 = (_16228 || (_17176 == 0.0f)) ? 0.0f : _17181;
                    precise float _17187 = (-0.0f) - _17184;
                    float _17188 = ((1u == (3u & _17171)) || ((2u == _17175) || (1u == _17177))) ? _17187 : _17184;
                    uint _17216;
                    uint _17217;
                    uint _17218;
                    if (_15321)
                    {
                        precise float _17190 = 1.0f / abs(_17188);
                        precise float _17191 = (-0.0f) - _1160;
                        float _17192 = mad(_17191, _17190, 1.0f);
                        bool _17195 = 0.0199999995529651641845703125f > abs(_17192);
                        _17216 = _17195 ? ((_17195 && ((_17195 ? ((_17195 ? ((_17195 && (0.0f > _17188)) ? 4294967295u : 0u) : 4294967295u) + uint(_17195 && (0.0f < _17188))) : 4294967295u) != (_17195 ? ((_17195 ? (_567 ? 4294967295u : 0u) : asuint(_17192)) + uint(_17195 && (0.0f < _552))) : _17126))) ? 4294967295u : 0u) : 4294967295u;
                        _17217 = 0u;
                        _17218 = _15099;
                    }
                    else
                    {
                        _17216 = _17175;
                        _17217 = _17177;
                        _17218 = _17005;
                    }
                    uint _17955;
                    uint _17956;
                    uint _17957;
                    uint _17958;
                    uint _17959;
                    uint _17960;
                    if (_15321)
                    {
                        _17955 = _17216;
                        _17956 = _17217;
                        _17957 = _17004;
                        _17958 = _17218;
                        _17959 = _17007;
                        _17960 = _17008;
                    }
                    else
                    {
                        uint _17235 = asuint(asfloat(table_lists.Load<uint>((_139 >> 2u) * 4 + 0)));
                        uint _17236 = min(_17235, NULL_SLOT);
                        uint _17245 = asuint(asfloat(view_shifts.Load<uint>((min((min(_17235, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                        uint _17246 = 68u + _17245;
                        float _17253 = asfloat(heap_ByteAddressBuffer(_17236).Load<uint>((min(((_17246 < _17245) ? 68u : _17246), 2147483584u) >> 2u) * 4 + 0));
                        uint _17254 = 72u + _17245;
                        float _17261 = asfloat(heap_ByteAddressBuffer(_17236).Load<uint>((min(((_17254 < _17245) ? 72u : _17254), 2147483584u) >> 2u) * 4 + 0));
                        uint _17262 = 76u + _17245;
                        float _17269 = asfloat(heap_ByteAddressBuffer(_17236).Load<uint>((min(((_17262 < _17245) ? 76u : _17262), 2147483584u) >> 2u) * 4 + 0));
                        uint _17270 = 80u + _17245;
                        float _17277 = asfloat(heap_ByteAddressBuffer(_17236).Load<uint>((min(((_17270 < _17245) ? 80u : _17270), 2147483584u) >> 2u) * 4 + 0));
                        uint _17285 = asuint(asfloat(table_lists.Load<uint>((min(((_104 >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                        uint _17286 = min(_17285, NULL_SLOT);
                        uint _17295 = asuint(asfloat(view_shifts.Load<uint>((min((min(_17285, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                        precise float _17310 = 0.5f + float(_556);
                        precise float _17311 = 0.5f + float(_555);
                        float4 _17312 = heap_Texture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((min((((_104 + 256u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0))), NULL_SLOT)).Load(int3(uint2(_556, _555), 0u));
                        precise float _17316 = 1.0f / _17253;
                        uint _17317 = 272u + _17295;
                        uint _17325 = 276u + _17295;
                        uint _17333 = 280u + _17295;
                        precise float _17341 = 1.0f / _17261;
                        precise float _17342 = _17312.x + _17310;
                        precise float _17343 = _17312.y + _17311;
                        precise float _17344 = _17269 * _17342;
                        bool _17345 = _17269 == 0.0f;
                        float _17348 = (_17345 || (_17342 == 0.0f)) ? 0.0f : _17344;
                        precise float _17349 = _17277 * _17343;
                        bool _17350 = _17277 == 0.0f;
                        float _17353 = (_17350 || (_17343 == 0.0f)) ? 0.0f : _17349;
                        float _17354 = mad(_17253, _17348, -0.5f);
                        float _17355 = mad(_17261, _17353, -0.5f);
                        float _17356 = mad(_17348, 2.0f, -1.0f);
                        float _17361 = frac(_17354);
                        float _17363 = (_17361 >= 1.0f) ? 0.999999940395355224609375f : _17361;
                        float _17364 = frac(_17355);
                        float _17366 = (_17364 >= 1.0f) ? 0.999999940395355224609375f : _17364;
                        bool _17368 = abs(mad(_17353, 2.0f, -1.0f)) < 1.0f;
                        precise float _17369 = 1.0f + floor(_17354);
                        precise float _17370 = 1.0f + floor(_17355);
                        bool _17372 = abs(_17356) < 1.0f;
                        precise float _17373 = _17369 * _17316;
                        bool _17374 = _17369 == 0.0f;
                        precise float _17378 = _17370 * _17341;
                        bool _17379 = _17370 == 0.0f;
                        bool _17380 = _17341 == 0.0f;
                        precise float _17383 = 1.0f - _17363;
                        float4 _17387 = heap_Texture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((min((((_104 + 160u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0))), NULL_SLOT)).GatherRed(_61, float2((_17374 || (_17316 == 0.0f)) ? 0.0f : _17373, (_17379 || _17380) ? 0.0f : _17378));
                        uint _17389 = asuint(_17387.x);
                        uint _17391 = asuint(_17387.y);
                        uint _17393 = asuint(_17387.z);
                        uint _17395 = asuint(_17387.w);
                        precise float _17396 = 1.0f - _17366;
                        precise float _17397 = _17366 * _17363;
                        bool _17398 = _17366 == 0.0f;
                        bool _17399 = _17363 == 0.0f;
                        float _17401 = (_17398 || _17399) ? 0.0f : _17397;
                        precise float _17402 = _17396 * _17383;
                        bool _17403 = _17396 == 0.0f;
                        bool _17404 = _17383 == 0.0f;
                        float _17406 = (_17403 || _17404) ? 0.0f : _17402;
                        precise float _17408 = _17396 * _17363;
                        float _17410 = (_17403 || _17399) ? 0.0f : _17408;
                        precise float _17411 = _17383 * _17366;
                        float _17413 = (_17404 || _17398) ? 0.0f : _17411;
                        float _17415 = float(_17395 & 255u);
                        float _17417 = float(_17393 & 255u);
                        float _17419 = float(_17389 & 255u);
                        float _17421 = float(_17391 & 255u);
                        uint _17423 = (_17393 >> 8u) & 15u;
                        precise float _17424 = 0.0039215688593685626983642578125f * _17415;
                        float _17426 = (_17415 == 0.0f) ? 0.0f : _17424;
                        uint _17428 = (_17389 >> 8u) & 15u;
                        uint _17430 = (_17391 >> 8u) & 15u;
                        precise float _17431 = 0.0039215688593685626983642578125f * _17417;
                        float _17433 = (_17417 == 0.0f) ? 0.0f : _17431;
                        uint _17435 = (_17395 >> 8u) & 15u;
                        precise float _17436 = 0.0039215688593685626983642578125f * _17419;
                        float _17438 = (_17419 == 0.0f) ? 0.0f : _17436;
                        precise float _17439 = 0.0039215688593685626983642578125f * _17421;
                        float _17441 = (_17421 == 0.0f) ? 0.0f : _17439;
                        float _17443 = float(_17423 & 255u);
                        precise float _17445 = _17433 * _17433;
                        float _17447 = (_17433 == 0.0f) ? 0.0f : _17445;
                        precise float _17450 = _17438 * _17438;
                        precise float _17457 = _17426 * _17426;
                        precise float _17460 = _17441 * _17441;
                        uint _17929;
                        uint _17930;
                        uint _17931;
                        uint _17932;
                        uint _17933;
                        uint _17934;
                        if (_17368 ? (!_17372) : true)
                        {
                            _17929 = 1065353216u;
                            _17930 = asuint(_17406);
                            _17931 = 4294967295u;
                            _17932 = _15099;
                            _17933 = _17007;
                            _17934 = _17008;
                        }
                        else
                        {
                            precise float _17477 = _17269 * _17369;
                            precise float _17480 = _17277 * _17370;
                            precise float _17483 = _16193 + _16193;
                            precise float _17485 = _17311 + _17311;
                            precise float _17486 = 1.0f - mad(_17277, _17343, _17353);
                            float _17487 = abs(_17188);
                            precise float _17488 = _17487 * _17483;
                            float _17492 = ((_17487 == 0.0f) || (_17483 == 0.0f)) ? 0.0f : _17488;
                            uint _17501 = asuint(asfloat(table_lists.Load<uint>((_169 >> 2u) * 4 + 0)));
                            bool _17503 = (_17501 >> 31u) != 0u;
                            uint _17506 = _17503 ? (_17501 << 4u) : 0u;
                            uint _17507 = min((_17503 ? HEAP_VIEW_SLOT : _17501), NULL_SLOT);
                            uint _17510 = min(_17506, 2147483584u) >> 2u;
                            float3 _17520 = asfloat(uint3(heap_ByteAddressBuffer(_17507).Load<uint>(_17510 * 4 + 0), heap_ByteAddressBuffer(_17507).Load<uint>((_17510 + 1u) * 4 + 0), heap_ByteAddressBuffer(_17507).Load<uint>((_17510 + 2u) * 4 + 0)));
                            uint _17526 = min((_17506 + 16u), 2147483584u) >> 2u;
                            float3 _17536 = asfloat(uint3(heap_ByteAddressBuffer(_17507).Load<uint>(_17526 * 4 + 0), heap_ByteAddressBuffer(_17507).Load<uint>((_17526 + 1u) * 4 + 0), heap_ByteAddressBuffer(_17507).Load<uint>((_17526 + 2u) * 4 + 0)));
                            uint _17542 = min((_17506 + 32u), 2147483584u) >> 2u;
                            float3 _17552 = asfloat(uint3(heap_ByteAddressBuffer(_17507).Load<uint>(_17542 * 4 + 0), heap_ByteAddressBuffer(_17507).Load<uint>((_17542 + 1u) * 4 + 0), heap_ByteAddressBuffer(_17507).Load<uint>((_17542 + 2u) * 4 + 0)));
                            uint _17558 = min((_17506 + 48u), 2147483584u) >> 2u;
                            float3 _17568 = asfloat(uint3(heap_ByteAddressBuffer(_17507).Load<uint>(_17558 * 4 + 0), heap_ByteAddressBuffer(_17507).Load<uint>((_17558 + 1u) * 4 + 0), heap_ByteAddressBuffer(_17507).Load<uint>((_17558 + 2u) * 4 + 0)));
                            float _17569 = _17568.x;
                            float _17570 = _17568.y;
                            float _17571 = _17568.z;
                            uint _17576 = asuint(asfloat(table_lists.Load<uint>((_139 >> 2u) * 4 + 0)));
                            uint _17577 = min(_17576, NULL_SLOT);
                            uint _17586 = asuint(asfloat(view_shifts.Load<uint>((min((min(_17576, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                            uint _17587 = 16u + _17586;
                            uint _17595 = 20u + _17586;
                            uint _17603 = 24u + _17586;
                            uint _17611 = 28u + _17586;
                            uint _17619 = 32u + _17586;
                            uint _17627 = 36u + _17586;
                            uint _17635 = 40u + _17586;
                            uint _17643 = 44u + _17586;
                            uint _17651 = 48u + _17586;
                            precise float _17659 = _17310 + _17310;
                            precise float _17660 = (-0.0f) - _17485;
                            float _17661 = mad(_17660, _17277, 1.0f);
                            float4 _17673 = heap_Texture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((min((((_104 + 224u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0))), NULL_SLOT)).GatherRed(_61, float2((_17345 || _17374) ? 0.0f : _17477, (_17350 || _17379) ? 0.0f : _17480));
                            float _17678 = mad(_17659, _17269, -1.0f);
                            precise float _17680 = _17492 * _17341;
                            float _17683 = ((_17492 == 0.0f) || _17380) ? 0.0f : _17680;
                            float _17689 = mad(_17536.x, _17356, mad(_17536.y, _17486, _17536.z));
                            float _17690 = mad(_17520.x, _17356, mad(_17520.y, _17486, _17520.z));
                            float _17692 = mad(_17552.x, _17356, mad(_17552.y, _17486, _17552.z));
                            precise float _17694 = ((((1065353216u | _15389) & 2147483647u) == 0u) ? asfloat(1065353216u & _15389) : max(1.0f, asfloat(_15389))) * asfloat((_17368 && (_17372 && (0.0f > _17188))) ? 1077936128u : 1099956224u);
                            float _17695 = mad(asfloat(heap_ByteAddressBuffer(_17577).Load<uint>((min(((_17611 < _17586) ? 28u : _17611), 2147483584u) >> 2u) * 4 + 0)), _17678, mad(_17661, asfloat(heap_ByteAddressBuffer(_17577).Load<uint>((min(((_17619 < _17586) ? 32u : _17619), 2147483584u) >> 2u) * 4 + 0)), asfloat(heap_ByteAddressBuffer(_17577).Load<uint>((min(((_17627 < _17586) ? 36u : _17627), 2147483584u) >> 2u) * 4 + 0))));
                            float _17696 = mad(asfloat(heap_ByteAddressBuffer(_17577).Load<uint>((min(((_17587 < _17586) ? 16u : _17587), 2147483584u) >> 2u) * 4 + 0)), _17678, mad(_17661, asfloat(heap_ByteAddressBuffer(_17577).Load<uint>((min(((_17595 < _17586) ? 20u : _17595), 2147483584u) >> 2u) * 4 + 0)), asfloat(heap_ByteAddressBuffer(_17577).Load<uint>((min(((_17603 < _17586) ? 24u : _17603), 2147483584u) >> 2u) * 4 + 0))));
                            float _17697 = mad(asfloat(heap_ByteAddressBuffer(_17577).Load<uint>((min(((_17635 < _17586) ? 40u : _17635), 2147483584u) >> 2u) * 4 + 0)), _17678, mad(_17661, asfloat(heap_ByteAddressBuffer(_17577).Load<uint>((min(((_17643 < _17586) ? 44u : _17643), 2147483584u) >> 2u) * 4 + 0)), asfloat(heap_ByteAddressBuffer(_17577).Load<uint>((min(((_17651 < _17586) ? 48u : _17651), 2147483584u) >> 2u) * 4 + 0))));
                            precise float _17699 = _17694 * _17683;
                            float _17703 = ((_17694 == 0.0f) || (_17683 == 0.0f)) ? 0.0f : _17699;
                            float _17704 = abs(_17673.z);
                            precise float _17705 = _17689 * _17704;
                            bool _17706 = _17689 == 0.0f;
                            bool _17707 = _17704 == 0.0f;
                            float _17710 = abs(_17673.y);
                            precise float _17711 = _17689 * _17710;
                            bool _17712 = _17710 == 0.0f;
                            float _17715 = abs(_17673.w);
                            precise float _17716 = _17689 * _17715;
                            bool _17717 = _17715 == 0.0f;
                            precise float _17720 = _17690 * _17704;
                            bool _17721 = _17690 == 0.0f;
                            float _17724 = abs(_17673.x);
                            precise float _17725 = _17689 * _17724;
                            bool _17726 = _17724 == 0.0f;
                            precise float _17729 = (-0.0f) - ((_17706 || _17707) ? 0.0f : _17705);
                            precise float _17731 = (-0.0f) - ((_17706 || _17712) ? 0.0f : _17711);
                            precise float _17733 = _17690 * _17710;
                            precise float _17736 = _17690 * _17715;
                            precise float _17739 = (-0.0f) - ((_17706 || _17717) ? 0.0f : _17716);
                            precise float _17741 = (-0.0f) - ((_17706 || _17726) ? 0.0f : _17725);
                            precise float _17743 = _17692 * _17704;
                            bool _17744 = _17692 == 0.0f;
                            precise float _17747 = (-0.0f) - ((_17721 || _17707) ? 0.0f : _17720);
                            precise float _17749 = _17692 * _17710;
                            precise float _17752 = _17570 + mad(_17695, _17487, _17729);
                            precise float _17753 = (-0.0f) - ((_17721 || _17712) ? 0.0f : _17733);
                            precise float _17755 = _17690 * _17724;
                            precise float _17758 = _17570 + mad(_17695, _17487, _17731);
                            precise float _17759 = _17692 * _17715;
                            precise float _17762 = (-0.0f) - ((_17721 || _17717) ? 0.0f : _17736);
                            precise float _17764 = _17570 + mad(_17695, _17487, _17739);
                            precise float _17765 = (-0.0f) - ((_17744 || _17707) ? 0.0f : _17743);
                            precise float _17767 = (-0.0f) - ((_17744 || _17712) ? 0.0f : _17749);
                            precise float _17769 = (-0.0f) - asfloat(heap_ByteAddressBuffer(_17286).Load<uint>((min(((_17325 < _17295) ? 276u : _17325), 2147483584u) >> 2u) * 4 + 0));
                            precise float _17770 = _17769 * _17752;
                            bool _17771 = _17769 == 0.0f;
                            bool _17772 = _17752 == 0.0f;
                            precise float _17775 = _17569 + mad(_17696, _17487, _17747);
                            precise float _17776 = _17752 * _17752;
                            precise float _17778 = _17692 * _17724;
                            precise float _17781 = (-0.0f) - ((_17721 || _17726) ? 0.0f : _17755);
                            precise float _17783 = _17569 + mad(_17696, _17487, _17753);
                            precise float _17784 = _17769 * _17758;
                            bool _17785 = _17758 == 0.0f;
                            precise float _17788 = _17758 * _17758;
                            precise float _17790 = _17570 + mad(_17695, _17487, _17741);
                            precise float _17791 = (-0.0f) - ((_17744 || _17717) ? 0.0f : _17759);
                            precise float _17793 = _17769 * _17764;
                            bool _17794 = _17764 == 0.0f;
                            precise float _17797 = _17569 + mad(_17696, _17487, _17762);
                            precise float _17798 = _17764 * _17764;
                            precise float _17800 = (-0.0f) - ((_17744 || _17726) ? 0.0f : _17778);
                            precise float _17802 = _17569 + mad(_17696, _17487, _17781);
                            precise float _17803 = _17769 * _17790;
                            bool _17804 = _17790 == 0.0f;
                            precise float _17807 = _17790 * _17790;
                            precise float _17809 = _17571 + mad(_17697, _17487, _17765);
                            precise float _17810 = (-0.0f) - asfloat(heap_ByteAddressBuffer(_17286).Load<uint>((min(((_17317 < _17295) ? 272u : _17317), 2147483584u) >> 2u) * 4 + 0));
                            precise float _17813 = _17571 + mad(_17697, _17487, _17767);
                            precise float _17816 = _17571 + mad(_17697, _17487, _17791);
                            precise float _17819 = (-0.0f) - asfloat(heap_ByteAddressBuffer(_17286).Load<uint>((min(((_17333 < _17295) ? 280u : _17333), 2147483584u) >> 2u) * 4 + 0));
                            float _17820 = mad(_17819, _17809, mad(_17810, _17775, (_17771 || _17772) ? 0.0f : _17770));
                            precise float _17822 = _17571 + mad(_17697, _17487, _17800);
                            float _17825 = mad(_17819, _17813, mad(_17810, _17783, (_17771 || _17785) ? 0.0f : _17784));
                            float _17827 = mad(_17819, _17816, mad(_17810, _17797, (_17771 || _17794) ? 0.0f : _17793));
                            uint _17828 = asuint(_17827);
                            float _17830 = mad(_17819, _17822, mad(_17810, _17802, (_17771 || _17804) ? 0.0f : _17803));
                            precise float _17832 = (-0.0f) - _17820;
                            precise float _17834 = (-0.0f) - _17825;
                            float _17835 = mad(_17834, _17825, mad(_17813, _17813, mad(_17783, _17783, _17785 ? 0.0f : _17788)));
                            uint _17836 = asuint(_17835);
                            precise float _17837 = (-0.0f) - _17827;
                            precise float _17839 = (-0.0f) - _17830;
                            float _17852 = asfloat((_17368 && (_17372 && ((0u != _17423) && (sqrt(mad(_17832, _17820, mad(_17809, _17809, mad(_17775, _17775, _17772 ? 0.0f : _17776)))) < _17703)))) ? 1065353216u : 0u);
                            precise float _17853 = _17410 * _17852;
                            float _17857 = ((_17410 == 0.0f) || (_17852 == 0.0f)) ? 0.0f : _17853;
                            float _17867 = asfloat((_17368 && (_17372 && ((0u != _17430) && (sqrt(_17835) < _17703)))) ? 1065353216u : 0u);
                            precise float _17868 = _17401 * _17867;
                            float _17872 = ((_17401 == 0.0f) || (_17867 == 0.0f)) ? 0.0f : _17868;
                            float _17877 = asfloat((_17368 && (_17372 && ((0u != _17435) && (sqrt(mad(_17837, _17827, mad(_17816, _17816, mad(_17797, _17797, _17794 ? 0.0f : _17798)))) < _17703)))) ? 1065353216u : 0u);
                            precise float _17879 = _17406 * _17877;
                            float _17883 = ((_17406 == 0.0f) || (_17877 == 0.0f)) ? 0.0f : _17879;
                            float _17884 = asfloat((_17368 && (_17372 && ((0u != _17428) && (sqrt(mad(_17839, _17830, mad(_17822, _17822, mad(_17802, _17802, _17804 ? 0.0f : _17807)))) < _17703)))) ? 1065353216u : 0u);
                            precise float _17886 = _17413 * _17884;
                            float _17890 = ((_17413 == 0.0f) || (_17884 == 0.0f)) ? 0.0f : _17886;
                            uint _17891 = asuint(_17890);
                            precise float _17892 = mad(_17406, _17877, _17857) + mad(_17413, _17884, _17872);
                            uint _40121;
                            uint _40122;
                            uint _40123;
                            uint _40124;
                            uint _40125;
                            uint _40126;
                            if (9.9999997473787516355514526367188e-05f < _17892)
                            {
                                precise float _17894 = 1.0f / _17892;
                                precise float _17895 = _17894 * _17857;
                                bool _17896 = _17894 == 0.0f;
                                float _17899 = (_17896 || (_17857 == 0.0f)) ? 0.0f : _17895;
                                precise float _17900 = _17894 * _17883;
                                float _17903 = (_17896 || (_17883 == 0.0f)) ? 0.0f : _17900;
                                precise float _17904 = _17894 * _17872;
                                float _17907 = (_17896 || (_17872 == 0.0f)) ? 0.0f : _17904;
                                precise float _17908 = _17443 * _17899;
                                bool _17910 = _17899 == 0.0f;
                                precise float _17913 = _17447 * _17899;
                                precise float _17919 = _17894 * _17890;
                                float _17922 = (_17896 || (_17890 == 0.0f)) ? 0.0f : _17919;
                                _40121 = asuint(mad(float(_17428 & 255u), _17922, mad(float(_17430 & 255u), _17907, mad(float(_17435 & 255u), _17903, ((_17443 == 0.0f) || _17910) ? 0.0f : _17908))));
                                _40122 = _17891;
                                _40123 = 0u;
                                _40124 = asuint(mad((_17438 == 0.0f) ? 0.0f : _17450, _17922, mad((_17441 == 0.0f) ? 0.0f : _17460, _17907, mad((_17426 == 0.0f) ? 0.0f : _17457, _17903, ((_17447 == 0.0f) || _17910) ? 0.0f : _17913))));
                                _40125 = _17828;
                                _40126 = _17836;
                            }
                            else
                            {
                                _40121 = 1065353216u;
                                _40122 = _17891;
                                _40123 = 4294967295u;
                                _40124 = _15099;
                                _40125 = _17828;
                                _40126 = _17836;
                            }
                            _17929 = _40121;
                            _17930 = _40122;
                            _17931 = _40123;
                            _17932 = _40124;
                            _17933 = _40125;
                            _17934 = _40126;
                        }
                        bool _17935 = 4294967295u == _17931;
                        precise float _17938 = 1.0f / abs(_17188);
                        precise float _17941 = (-0.0f) - _1160;
                        _17955 = (0u != (_17935 ? ((_17935 && (abs(asfloat(_17935 ? asuint(mad(_17941, asfloat(_17935 ? asuint(_17938) : _17930), 1.0f)) : _17930)) >= asfloat(_15387))) ? uint(_17935) : 0u) : 0u)) ? 4294967295u : 0u;
                        _17956 = _17929;
                        _17957 = asuint(_17443);
                        _17958 = _17932;
                        _17959 = _17933;
                        _17960 = _17934;
                    }
                    uint _18050;
                    uint _18051;
                    if (4294967295u == _17955)
                    {
                        precise float _17964 = 1.0f / abs(asfloat(_15341));
                        float _17965 = asfloat(_15362);
                        precise float _17966 = 0.25f * _17965;
                        bool _17967 = _17965 == 0.0f;
                        precise float _17969 = 1.0f / _1160;
                        float _17970 = asfloat(_15099);
                        precise float _17974 = 1.0f / abs(asfloat(_15189));
                        precise float _17976 = (-0.0f) - abs(_17188);
                        float _17978 = asfloat(_15366);
                        precise float _17982 = 1.0f / abs(asfloat(_15359));
                        bool _17985 = 0.02500000037252902984619140625f > abs(mad(_17976, _17964, 1.0f));
                        float _17986 = asfloat(_15334);
                        bool _17991 = 0.02500000037252902984619140625f > abs(mad(_17976, _17969, 1.0f));
                        bool _17994 = 0.02500000037252902984619140625f > abs(mad(_17976, _17974, 1.0f));
                        bool _17998 = 0.02500000037252902984619140625f > abs(mad(_17976, _17982, 1.0f));
                        uint _40119;
                        uint _40120;
                        if (_17985 ? false : (_17991 ? false : (_17994 ? false : (!_17998))))
                        {
                            _40119 = 0u;
                            _40120 = asuint(mad(0.25f, _17986, mad(0.25f, _17978, mad(0.25f, _17970, _17967 ? 0.0f : _17966))));
                        }
                        else
                        {
                            float _18005 = asfloat(_17991 ? 1065353216u : 0u);
                            float _18006 = asfloat(_17985 ? 1065353216u : 0u);
                            precise float _18007 = _18005 + _18006;
                            float _18008 = asfloat(_17998 ? 1065353216u : 0u);
                            float _18009 = asfloat(_17994 ? 1065353216u : 0u);
                            precise float _18010 = _18008 + _18009;
                            precise float _18011 = _18007 + _18010;
                            precise float _18012 = 1.0f / _18011;
                            precise float _18013 = _18012 * _18006;
                            bool _18014 = _18012 == 0.0f;
                            float _18017 = (_18014 || (_18006 == 0.0f)) ? 0.0f : _18013;
                            precise float _18018 = _18012 * _18005;
                            float _18021 = (_18014 || (_18005 == 0.0f)) ? 0.0f : _18018;
                            precise float _18022 = _18012 * _18009;
                            float _18025 = (_18014 || (_18009 == 0.0f)) ? 0.0f : _18022;
                            precise float _18026 = _18012 * _18008;
                            float _18029 = (_18014 || (_18008 == 0.0f)) ? 0.0f : _18026;
                            precise float _18030 = _17965 * _18017;
                            bool _18031 = _18017 == 0.0f;
                            float _18034 = asfloat(_15374);
                            precise float _18035 = _18034 * _18017;
                            _40119 = asuint(mad(asfloat(_15369), _18029, mad(asfloat(_15370), _18025, mad(asfloat(_15364), _18021, ((_18034 == 0.0f) || _18031) ? 0.0f : _18035))));
                            _40120 = asuint(mad(_17986, _18029, mad(_17978, _18025, mad(_17970, _18021, (_17967 || _18031) ? 0.0f : _18030))));
                        }
                        _18050 = _40119;
                        _18051 = _40120;
                    }
                    else
                    {
                        _18050 = _17956;
                        _18051 = _17958;
                    }
                    uint _18054 = (0.000244140625f <= asfloat(_18051)) ? _18051 : 0u;
                    float _18060 = asfloat(_18054);
                    uint _18075;
                    uint _18076;
                    uint _18077;
                    if (countbits(WaveActiveBallot(!(asfloat(WaveReadLaneAt(_18054, firstbitlow(WaveActiveBallot(true).x))) == _18060)).x) != 0u)
                    {
                        _18075 = 0u;
                        _18076 = 0u;
                        _18077 = 0u;
                    }
                    else
                    {
                        _18075 = _17138;
                        _18076 = uint((0u != _17124) && (0.0f == _18060));
                        _18077 = uint((0u != _17125) && (1.0f == _18060));
                    }
                    precise float _18080 = 0.5f + asfloat(_18050);
                    uint _18089 = uint(_18080);
                    heap_RWTexture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((_16082 >> 2u) * 4 + 0))), NULL_SLOT))[uint2(_556, _555)] = asfloat((((15u < _18089) ? 15u : _18089) << 8u) | uint(mad(255.0f, sqrt(_18060), 0.5f))).xxxx;
                    uint _18121 = asuint(heap_Texture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((_292 >> 2u) * 4 + 0))), NULL_SLOT)).Load(int3(uint2(_543, _565), 0u)).y);
                    precise float _18122 = _16217 - heap_Texture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((_278 >> 2u) * 4 + 0))), NULL_SLOT)).Load(int3(uint2(_543, _565), 0u)).x;
                    uint _18125 = 7u & _18121;
                    precise float _18126 = 1.0f / _18122;
                    precise float _18131 = _16201 * _18126;
                    float _18134 = (_16228 || (_18126 == 0.0f)) ? 0.0f : _18131;
                    precise float _18137 = (-0.0f) - _18134;
                    float _18138 = ((1u == (3u & _18121)) || ((2u == _18125) || (1u == (1u & (_18121 >> 6u))))) ? _18137 : _18134;
                    uint _18166;
                    uint _18167;
                    uint _18168;
                    if (_15321)
                    {
                        precise float _18140 = 1.0f / abs(_18138);
                        precise float _18141 = (-0.0f) - _1160;
                        float _18142 = mad(_18141, _18140, 1.0f);
                        bool _18145 = 0.0199999995529651641845703125f > abs(_18142);
                        _18166 = 0u;
                        _18167 = _18145 ? ((_18145 && ((_18145 ? ((_18145 ? ((_18145 && (0.0f > _18138)) ? 4294967295u : 0u) : 4294967295u) + uint(_18145 && (0.0f < _18138))) : 4294967295u) != (_18145 ? ((_18145 ? (_567 ? 4294967295u : 0u) : asuint(_18142)) + uint(_18145 && (0.0f < _552))) : _553))) ? 4294967295u : 0u) : 4294967295u;
                        _18168 = _15099;
                    }
                    else
                    {
                        _18166 = _553;
                        _18167 = _18125;
                        _18168 = _17957;
                    }
                    uint _18901;
                    uint _18902;
                    uint _18903;
                    if (_15321)
                    {
                        _18901 = _18166;
                        _18902 = _18167;
                        _18903 = _18168;
                    }
                    else
                    {
                        uint _18185 = asuint(asfloat(table_lists.Load<uint>((_139 >> 2u) * 4 + 0)));
                        uint _18186 = min(_18185, NULL_SLOT);
                        uint _18195 = asuint(asfloat(view_shifts.Load<uint>((min((min(_18185, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                        uint _18196 = 68u + _18195;
                        float _18203 = asfloat(heap_ByteAddressBuffer(_18186).Load<uint>((min(((_18196 < _18195) ? 68u : _18196), 2147483584u) >> 2u) * 4 + 0));
                        uint _18204 = 72u + _18195;
                        float _18211 = asfloat(heap_ByteAddressBuffer(_18186).Load<uint>((min(((_18204 < _18195) ? 72u : _18204), 2147483584u) >> 2u) * 4 + 0));
                        uint _18212 = 76u + _18195;
                        float _18219 = asfloat(heap_ByteAddressBuffer(_18186).Load<uint>((min(((_18212 < _18195) ? 76u : _18212), 2147483584u) >> 2u) * 4 + 0));
                        uint _18220 = 80u + _18195;
                        float _18227 = asfloat(heap_ByteAddressBuffer(_18186).Load<uint>((min(((_18220 < _18195) ? 80u : _18220), 2147483584u) >> 2u) * 4 + 0));
                        uint _18235 = asuint(asfloat(table_lists.Load<uint>((min(((_104 >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                        uint _18236 = min(_18235, NULL_SLOT);
                        uint _18245 = asuint(asfloat(view_shifts.Load<uint>((min((min(_18235, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                        precise float _18260 = 0.5f + float(_543);
                        precise float _18261 = 0.5f + float(_565);
                        float4 _18262 = heap_Texture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((min((((_104 + 256u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0))), NULL_SLOT)).Load(int3(uint2(_543, _565), 0u));
                        uint _18266 = 272u + _18245;
                        uint _18274 = 276u + _18245;
                        uint _18282 = 280u + _18245;
                        precise float _18290 = _18262.x + _18260;
                        precise float _18291 = _18262.y + _18261;
                        precise float _18292 = 1.0f / _18211;
                        precise float _18293 = _18219 * _18290;
                        bool _18294 = _18219 == 0.0f;
                        float _18297 = (_18294 || (_18290 == 0.0f)) ? 0.0f : _18293;
                        precise float _18298 = _18227 * _18291;
                        bool _18299 = _18227 == 0.0f;
                        float _18302 = (_18299 || (_18291 == 0.0f)) ? 0.0f : _18298;
                        precise float _18303 = 1.0f / _18203;
                        float _18304 = mad(_18203, _18297, -0.5f);
                        float _18305 = mad(_18211, _18302, -0.5f);
                        float _18306 = mad(_18297, 2.0f, -1.0f);
                        float _18311 = frac(_18304);
                        float _18313 = (_18311 >= 1.0f) ? 0.999999940395355224609375f : _18311;
                        float _18314 = frac(_18305);
                        float _18316 = (_18314 >= 1.0f) ? 0.999999940395355224609375f : _18314;
                        bool _18318 = abs(_18306) < 1.0f;
                        precise float _18319 = 1.0f + floor(_18304);
                        precise float _18320 = 1.0f + floor(_18305);
                        precise float _18321 = 1.0f - _18313;
                        precise float _18322 = _18319 * _18303;
                        bool _18323 = _18319 == 0.0f;
                        precise float _18327 = _18320 * _18292;
                        bool _18328 = _18320 == 0.0f;
                        bool _18329 = _18292 == 0.0f;
                        precise float _18332 = _18321 * _18316;
                        bool _18333 = _18321 == 0.0f;
                        bool _18334 = _18316 == 0.0f;
                        float _18336 = (_18333 || _18334) ? 0.0f : _18332;
                        float4 _18340 = heap_Texture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((min((((_104 + 160u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0))), NULL_SLOT)).GatherRed(_61, float2((_18323 || (_18303 == 0.0f)) ? 0.0f : _18322, (_18328 || _18329) ? 0.0f : _18327));
                        uint _18342 = asuint(_18340.x);
                        uint _18344 = asuint(_18340.y);
                        uint _18346 = asuint(_18340.z);
                        uint _18348 = asuint(_18340.w);
                        precise float _18349 = 1.0f - _18316;
                        precise float _18350 = _18316 * _18313;
                        bool _18351 = _18313 == 0.0f;
                        float _18353 = (_18334 || _18351) ? 0.0f : _18350;
                        bool _18355 = abs(mad(_18302, 2.0f, -1.0f)) < 1.0f;
                        precise float _18356 = _18349 * _18313;
                        bool _18357 = _18349 == 0.0f;
                        float _18359 = (_18357 || _18351) ? 0.0f : _18356;
                        precise float _18360 = _18349 * _18321;
                        float _18362 = (_18357 || _18333) ? 0.0f : _18360;
                        float _18365 = float(_18348 & 255u);
                        float _18367 = float(_18346 & 255u);
                        float _18369 = float(_18342 & 255u);
                        float _18371 = float(_18344 & 255u);
                        uint _18373 = (_18346 >> 8u) & 15u;
                        precise float _18374 = 0.0039215688593685626983642578125f * _18365;
                        float _18376 = (_18365 == 0.0f) ? 0.0f : _18374;
                        uint _18378 = (_18342 >> 8u) & 15u;
                        uint _18380 = (_18344 >> 8u) & 15u;
                        precise float _18381 = 0.0039215688593685626983642578125f * _18367;
                        float _18383 = (_18367 == 0.0f) ? 0.0f : _18381;
                        uint _18385 = (_18348 >> 8u) & 15u;
                        precise float _18386 = 0.0039215688593685626983642578125f * _18369;
                        float _18388 = (_18369 == 0.0f) ? 0.0f : _18386;
                        precise float _18389 = 0.0039215688593685626983642578125f * _18371;
                        float _18391 = (_18371 == 0.0f) ? 0.0f : _18389;
                        float _18393 = float(_18373 & 255u);
                        precise float _18394 = _18383 * _18383;
                        float _18396 = (_18383 == 0.0f) ? 0.0f : _18394;
                        precise float _18399 = _18388 * _18388;
                        precise float _18406 = _18376 * _18376;
                        precise float _18409 = _18391 * _18391;
                        uint _18877;
                        uint _18878;
                        uint _18879;
                        uint _18880;
                        if (_18318 ? (!_18355) : true)
                        {
                            _18877 = 1065353216u;
                            _18878 = asuint(_18362);
                            _18879 = 4294967295u;
                            _18880 = _15099;
                        }
                        else
                        {
                            precise float _18426 = _18219 * _18319;
                            precise float _18429 = _18227 * _18320;
                            precise float _18432 = _16193 + _16193;
                            precise float _18434 = _18261 + _18261;
                            precise float _18435 = 1.0f - mad(_18227, _18291, _18302);
                            float _18436 = abs(_18138);
                            precise float _18437 = _18436 * _18432;
                            float _18441 = ((_18436 == 0.0f) || (_18432 == 0.0f)) ? 0.0f : _18437;
                            uint _18450 = asuint(asfloat(table_lists.Load<uint>((_169 >> 2u) * 4 + 0)));
                            bool _18452 = (_18450 >> 31u) != 0u;
                            uint _18455 = _18452 ? (_18450 << 4u) : 0u;
                            uint _18456 = min((_18452 ? HEAP_VIEW_SLOT : _18450), NULL_SLOT);
                            uint _18459 = min(_18455, 2147483584u) >> 2u;
                            float3 _18469 = asfloat(uint3(heap_ByteAddressBuffer(_18456).Load<uint>(_18459 * 4 + 0), heap_ByteAddressBuffer(_18456).Load<uint>((_18459 + 1u) * 4 + 0), heap_ByteAddressBuffer(_18456).Load<uint>((_18459 + 2u) * 4 + 0)));
                            uint _18475 = min((_18455 + 16u), 2147483584u) >> 2u;
                            float3 _18485 = asfloat(uint3(heap_ByteAddressBuffer(_18456).Load<uint>(_18475 * 4 + 0), heap_ByteAddressBuffer(_18456).Load<uint>((_18475 + 1u) * 4 + 0), heap_ByteAddressBuffer(_18456).Load<uint>((_18475 + 2u) * 4 + 0)));
                            uint _18491 = min((_18455 + 32u), 2147483584u) >> 2u;
                            float3 _18501 = asfloat(uint3(heap_ByteAddressBuffer(_18456).Load<uint>(_18491 * 4 + 0), heap_ByteAddressBuffer(_18456).Load<uint>((_18491 + 1u) * 4 + 0), heap_ByteAddressBuffer(_18456).Load<uint>((_18491 + 2u) * 4 + 0)));
                            uint _18507 = min((_18455 + 48u), 2147483584u) >> 2u;
                            float3 _18517 = asfloat(uint3(heap_ByteAddressBuffer(_18456).Load<uint>(_18507 * 4 + 0), heap_ByteAddressBuffer(_18456).Load<uint>((_18507 + 1u) * 4 + 0), heap_ByteAddressBuffer(_18456).Load<uint>((_18507 + 2u) * 4 + 0)));
                            float _18518 = _18517.x;
                            float _18519 = _18517.y;
                            float _18520 = _18517.z;
                            uint _18525 = asuint(asfloat(table_lists.Load<uint>((_139 >> 2u) * 4 + 0)));
                            uint _18526 = min(_18525, NULL_SLOT);
                            uint _18535 = asuint(asfloat(view_shifts.Load<uint>((min((min(_18525, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                            uint _18536 = 16u + _18535;
                            uint _18544 = 20u + _18535;
                            uint _18552 = 24u + _18535;
                            uint _18560 = 28u + _18535;
                            uint _18568 = 32u + _18535;
                            uint _18576 = 36u + _18535;
                            uint _18584 = 40u + _18535;
                            uint _18592 = 44u + _18535;
                            uint _18600 = 48u + _18535;
                            precise float _18608 = _18260 + _18260;
                            precise float _18609 = (-0.0f) - _18434;
                            float _18610 = mad(_18609, _18227, 1.0f);
                            float4 _18615 = heap_Texture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((min((((_104 + 224u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0))), NULL_SLOT)).GatherRed(_61, float2((_18294 || _18323) ? 0.0f : _18426, (_18299 || _18328) ? 0.0f : _18429));
                            precise float _18620 = _18441 * _18292;
                            float _18623 = ((_18441 == 0.0f) || _18329) ? 0.0f : _18620;
                            float _18624 = mad(_18608, _18219, -1.0f);
                            precise float _18635 = ((((1065353216u | _15389) & 2147483647u) == 0u) ? asfloat(1065353216u & _15389) : max(1.0f, asfloat(_15389))) * asfloat((_18318 && (_18355 && (0.0f > _18138))) ? 1077936128u : 1099956224u);
                            float _18641 = mad(_18485.x, _18306, mad(_18485.y, _18435, _18485.z));
                            float _18643 = mad(_18469.x, _18306, mad(_18469.y, _18435, _18469.z));
                            float _18644 = mad(asfloat(heap_ByteAddressBuffer(_18526).Load<uint>((min(((_18560 < _18535) ? 28u : _18560), 2147483584u) >> 2u) * 4 + 0)), _18624, mad(_18610, asfloat(heap_ByteAddressBuffer(_18526).Load<uint>((min(((_18568 < _18535) ? 32u : _18568), 2147483584u) >> 2u) * 4 + 0)), asfloat(heap_ByteAddressBuffer(_18526).Load<uint>((min(((_18576 < _18535) ? 36u : _18576), 2147483584u) >> 2u) * 4 + 0))));
                            float _18645 = mad(_18501.x, _18306, mad(_18501.y, _18435, _18501.z));
                            float _18646 = mad(asfloat(heap_ByteAddressBuffer(_18526).Load<uint>((min(((_18536 < _18535) ? 16u : _18536), 2147483584u) >> 2u) * 4 + 0)), _18624, mad(_18610, asfloat(heap_ByteAddressBuffer(_18526).Load<uint>((min(((_18544 < _18535) ? 20u : _18544), 2147483584u) >> 2u) * 4 + 0)), asfloat(heap_ByteAddressBuffer(_18526).Load<uint>((min(((_18552 < _18535) ? 24u : _18552), 2147483584u) >> 2u) * 4 + 0))));
                            float _18647 = mad(asfloat(heap_ByteAddressBuffer(_18526).Load<uint>((min(((_18584 < _18535) ? 40u : _18584), 2147483584u) >> 2u) * 4 + 0)), _18624, mad(_18610, asfloat(heap_ByteAddressBuffer(_18526).Load<uint>((min(((_18592 < _18535) ? 44u : _18592), 2147483584u) >> 2u) * 4 + 0)), asfloat(heap_ByteAddressBuffer(_18526).Load<uint>((min(((_18600 < _18535) ? 48u : _18600), 2147483584u) >> 2u) * 4 + 0))));
                            precise float _18648 = _18635 * _18623;
                            float _18652 = ((_18635 == 0.0f) || (_18623 == 0.0f)) ? 0.0f : _18648;
                            float _18653 = abs(_18615.z);
                            precise float _18654 = _18641 * _18653;
                            bool _18655 = _18641 == 0.0f;
                            bool _18656 = _18653 == 0.0f;
                            float _18659 = abs(_18615.y);
                            precise float _18660 = _18641 * _18659;
                            bool _18661 = _18659 == 0.0f;
                            float _18664 = abs(_18615.w);
                            precise float _18665 = _18641 * _18664;
                            bool _18666 = _18664 == 0.0f;
                            precise float _18669 = _18643 * _18664;
                            bool _18670 = _18643 == 0.0f;
                            precise float _18673 = _18645 * _18664;
                            bool _18674 = _18645 == 0.0f;
                            precise float _18677 = _18643 * _18653;
                            precise float _18680 = (-0.0f) - ((_18655 || _18656) ? 0.0f : _18654);
                            float _18682 = abs(_18615.x);
                            precise float _18683 = _18641 * _18682;
                            bool _18684 = _18682 == 0.0f;
                            precise float _18687 = _18643 * _18659;
                            precise float _18690 = (-0.0f) - ((_18655 || _18661) ? 0.0f : _18660);
                            precise float _18692 = (-0.0f) - ((_18655 || _18666) ? 0.0f : _18665);
                            precise float _18694 = _18645 * _18653;
                            precise float _18697 = _18645 * _18659;
                            precise float _18700 = (-0.0f) - ((_18655 || _18684) ? 0.0f : _18683);
                            precise float _18702 = (-0.0f) - ((_18670 || _18656) ? 0.0f : _18677);
                            precise float _18704 = _18519 + mad(_18644, _18436, _18680);
                            precise float _18705 = (-0.0f) - ((_18670 || _18661) ? 0.0f : _18687);
                            precise float _18707 = _18643 * _18682;
                            precise float _18710 = _18519 + mad(_18644, _18436, _18690);
                            precise float _18711 = (-0.0f) - ((_18670 || _18666) ? 0.0f : _18669);
                            precise float _18713 = _18519 + mad(_18644, _18436, _18692);
                            precise float _18714 = (-0.0f) - ((_18674 || _18656) ? 0.0f : _18694);
                            precise float _18716 = (-0.0f) - ((_18674 || _18661) ? 0.0f : _18697);
                            precise float _18718 = (-0.0f) - asfloat(heap_ByteAddressBuffer(_18236).Load<uint>((min(((_18274 < _18245) ? 276u : _18274), 2147483584u) >> 2u) * 4 + 0));
                            precise float _18719 = _18718 * _18704;
                            bool _18720 = _18718 == 0.0f;
                            bool _18721 = _18704 == 0.0f;
                            precise float _18724 = _18518 + mad(_18646, _18436, _18702);
                            precise float _18725 = _18704 * _18704;
                            precise float _18727 = _18645 * _18682;
                            precise float _18730 = (-0.0f) - ((_18670 || _18684) ? 0.0f : _18707);
                            precise float _18732 = _18518 + mad(_18646, _18436, _18705);
                            precise float _18733 = _18718 * _18710;
                            bool _18734 = _18710 == 0.0f;
                            precise float _18737 = _18710 * _18710;
                            precise float _18739 = _18519 + mad(_18644, _18436, _18700);
                            precise float _18740 = (-0.0f) - ((_18674 || _18666) ? 0.0f : _18673);
                            precise float _18742 = _18718 * _18713;
                            bool _18743 = _18713 == 0.0f;
                            precise float _18746 = _18518 + mad(_18646, _18436, _18711);
                            precise float _18747 = _18713 * _18713;
                            precise float _18749 = (-0.0f) - ((_18674 || _18684) ? 0.0f : _18727);
                            precise float _18751 = _18518 + mad(_18646, _18436, _18730);
                            precise float _18752 = _18718 * _18739;
                            bool _18753 = _18739 == 0.0f;
                            precise float _18756 = _18520 + mad(_18647, _18436, _18714);
                            precise float _18757 = (-0.0f) - asfloat(heap_ByteAddressBuffer(_18236).Load<uint>((min(((_18266 < _18245) ? 272u : _18266), 2147483584u) >> 2u) * 4 + 0));
                            precise float _18760 = _18739 * _18739;
                            precise float _18762 = _18520 + mad(_18647, _18436, _18716);
                            precise float _18765 = _18520 + mad(_18647, _18436, _18740);
                            precise float _18768 = (-0.0f) - asfloat(heap_ByteAddressBuffer(_18236).Load<uint>((min(((_18282 < _18245) ? 280u : _18282), 2147483584u) >> 2u) * 4 + 0));
                            float _18769 = mad(_18768, _18756, mad(_18757, _18724, (_18720 || _18721) ? 0.0f : _18719));
                            precise float _18771 = _18520 + mad(_18647, _18436, _18749);
                            float _18774 = mad(_18768, _18762, mad(_18757, _18732, (_18720 || _18734) ? 0.0f : _18733));
                            float _18776 = mad(_18768, _18765, mad(_18757, _18746, (_18720 || _18743) ? 0.0f : _18742));
                            float _18778 = mad(_18768, _18771, mad(_18757, _18751, (_18720 || _18753) ? 0.0f : _18752));
                            precise float _18780 = (-0.0f) - _18769;
                            precise float _18782 = (-0.0f) - _18774;
                            precise float _18784 = (-0.0f) - _18776;
                            precise float _18786 = (-0.0f) - _18778;
                            float _18808 = asfloat((_18318 && (_18355 && ((0u != _18373) && (sqrt(mad(_18780, _18769, mad(_18756, _18756, mad(_18724, _18724, _18721 ? 0.0f : _18725)))) < _18652)))) ? 1065353216u : 0u);
                            precise float _18809 = _18359 * _18808;
                            float _18813 = ((_18359 == 0.0f) || (_18808 == 0.0f)) ? 0.0f : _18809;
                            float _18814 = asfloat((_18318 && (_18355 && ((0u != _18380) && (sqrt(mad(_18782, _18774, mad(_18762, _18762, mad(_18732, _18732, _18734 ? 0.0f : _18737)))) < _18652)))) ? 1065353216u : 0u);
                            precise float _18815 = _18353 * _18814;
                            float _18819 = ((_18353 == 0.0f) || (_18814 == 0.0f)) ? 0.0f : _18815;
                            float _18824 = asfloat((_18318 && (_18355 && ((0u != _18385) && (sqrt(mad(_18784, _18776, mad(_18765, _18765, mad(_18746, _18746, _18743 ? 0.0f : _18747)))) < _18652)))) ? 1065353216u : 0u);
                            precise float _18825 = _18362 * _18824;
                            float _18829 = ((_18362 == 0.0f) || (_18824 == 0.0f)) ? 0.0f : _18825;
                            float _18831 = asfloat((_18318 && (_18355 && ((0u != _18378) && (sqrt(mad(_18786, _18778, mad(_18771, _18771, mad(_18751, _18751, _18753 ? 0.0f : _18760)))) < _18652)))) ? 1065353216u : 0u);
                            precise float _18833 = _18336 * _18831;
                            float _18837 = ((_18336 == 0.0f) || (_18831 == 0.0f)) ? 0.0f : _18833;
                            precise float _18839 = mad(_18362, _18824, _18813) + mad(_18336, _18831, _18819);
                            uint _40115;
                            uint _40116;
                            uint _40117;
                            uint _40118;
                            if (9.9999997473787516355514526367188e-05f < _18839)
                            {
                                precise float _18841 = 1.0f / _18839;
                                precise float _18842 = _18841 * _18813;
                                bool _18843 = _18841 == 0.0f;
                                float _18846 = (_18843 || (_18813 == 0.0f)) ? 0.0f : _18842;
                                precise float _18847 = _18841 * _18829;
                                float _18850 = (_18843 || (_18829 == 0.0f)) ? 0.0f : _18847;
                                precise float _18851 = _18841 * _18837;
                                float _18854 = (_18843 || (_18837 == 0.0f)) ? 0.0f : _18851;
                                precise float _18856 = _18396 * _18846;
                                bool _18858 = _18846 == 0.0f;
                                precise float _18861 = _18393 * _18846;
                                precise float _18865 = _18841 * _18819;
                                float _18868 = (_18843 || (_18819 == 0.0f)) ? 0.0f : _18865;
                                _40115 = asuint(mad(float(_18378 & 255u), _18854, mad(float(_18380 & 255u), _18868, mad(float(_18385 & 255u), _18850, ((_18393 == 0.0f) || _18858) ? 0.0f : _18861))));
                                _40116 = asuint(_18854);
                                _40117 = 0u;
                                _40118 = asuint(mad((_18388 == 0.0f) ? 0.0f : _18399, _18854, mad((_18391 == 0.0f) ? 0.0f : _18409, _18868, mad((_18376 == 0.0f) ? 0.0f : _18406, _18850, ((_18396 == 0.0f) || _18858) ? 0.0f : _18856))));
                            }
                            else
                            {
                                _40115 = 1065353216u;
                                _40116 = asuint(_18837);
                                _40117 = 4294967295u;
                                _40118 = _15099;
                            }
                            _18877 = _40115;
                            _18878 = _40116;
                            _18879 = _40117;
                            _18880 = _40118;
                        }
                        bool _18881 = 4294967295u == _18879;
                        precise float _18884 = 1.0f / abs(_18138);
                        precise float _18887 = (-0.0f) - _1160;
                        _18901 = _18877;
                        _18902 = (0u != (_18881 ? ((_18881 && (abs(asfloat(_18881 ? asuint(mad(_18887, asfloat(_18881 ? asuint(_18884) : _18878), 1.0f)) : _18878)) >= asfloat(_15387))) ? uint(_18881) : 0u) : 0u)) ? 4294967295u : 0u;
                        _18903 = _18880;
                    }
                    uint _18993;
                    uint _18994;
                    if (4294967295u == _18902)
                    {
                        precise float _18907 = 1.0f / abs(asfloat(_15341));
                        float _18908 = asfloat(_15362);
                        precise float _18909 = 0.25f * _18908;
                        bool _18910 = _18908 == 0.0f;
                        precise float _18912 = 1.0f / _1160;
                        float _18913 = asfloat(_15099);
                        precise float _18917 = 1.0f / abs(asfloat(_15189));
                        precise float _18919 = (-0.0f) - abs(_18138);
                        float _18921 = asfloat(_15366);
                        precise float _18925 = 1.0f / abs(asfloat(_15359));
                        bool _18928 = 0.02500000037252902984619140625f > abs(mad(_18919, _18907, 1.0f));
                        float _18929 = asfloat(_15334);
                        bool _18934 = 0.02500000037252902984619140625f > abs(mad(_18919, _18912, 1.0f));
                        bool _18937 = 0.02500000037252902984619140625f > abs(mad(_18919, _18917, 1.0f));
                        bool _18941 = 0.02500000037252902984619140625f > abs(mad(_18919, _18925, 1.0f));
                        uint _40113;
                        uint _40114;
                        if (_18928 ? false : (_18934 ? false : (_18937 ? false : (!_18941))))
                        {
                            _40113 = 0u;
                            _40114 = asuint(mad(0.25f, _18929, mad(0.25f, _18921, mad(0.25f, _18913, _18910 ? 0.0f : _18909))));
                        }
                        else
                        {
                            float _18948 = asfloat(_18934 ? 1065353216u : 0u);
                            float _18949 = asfloat(_18928 ? 1065353216u : 0u);
                            precise float _18950 = _18948 + _18949;
                            float _18951 = asfloat(_18941 ? 1065353216u : 0u);
                            float _18952 = asfloat(_18937 ? 1065353216u : 0u);
                            precise float _18953 = _18951 + _18952;
                            precise float _18954 = _18950 + _18953;
                            precise float _18955 = 1.0f / _18954;
                            precise float _18956 = _18955 * _18949;
                            bool _18957 = _18955 == 0.0f;
                            float _18960 = (_18957 || (_18949 == 0.0f)) ? 0.0f : _18956;
                            precise float _18961 = _18955 * _18948;
                            float _18964 = (_18957 || (_18948 == 0.0f)) ? 0.0f : _18961;
                            precise float _18965 = _18955 * _18952;
                            float _18968 = (_18957 || (_18952 == 0.0f)) ? 0.0f : _18965;
                            precise float _18969 = _18955 * _18951;
                            float _18972 = (_18957 || (_18951 == 0.0f)) ? 0.0f : _18969;
                            precise float _18973 = _18908 * _18960;
                            bool _18974 = _18960 == 0.0f;
                            float _18977 = asfloat(_15374);
                            precise float _18978 = _18977 * _18960;
                            _40113 = asuint(mad(asfloat(_15369), _18972, mad(asfloat(_15370), _18968, mad(asfloat(_15364), _18964, ((_18977 == 0.0f) || _18974) ? 0.0f : _18978))));
                            _40114 = asuint(mad(_18929, _18972, mad(_18921, _18968, mad(_18913, _18964, (_18910 || _18974) ? 0.0f : _18973))));
                        }
                        _18993 = _40113;
                        _18994 = _40114;
                    }
                    else
                    {
                        _18993 = _18901;
                        _18994 = _18903;
                    }
                    uint _18997 = (0.000244140625f <= asfloat(_18994)) ? _18994 : 0u;
                    float _19003 = asfloat(_18997);
                    uint _19018;
                    uint _19019;
                    uint _19020;
                    if (countbits(WaveActiveBallot(!(asfloat(WaveReadLaneAt(_18997, firstbitlow(WaveActiveBallot(true).x))) == _19003)).x) != 0u)
                    {
                        _19018 = 0u;
                        _19019 = 0u;
                        _19020 = 0u;
                    }
                    else
                    {
                        _19018 = _18075;
                        _19019 = ((0u != _18076) && (0.0f == _19003)) ? 128u : 0u;
                        _19020 = ((0u != _18077) && (1.0f == _19003)) ? 32u : 0u;
                    }
                    precise float _19023 = 0.5f + asfloat(_18993);
                    uint _19032 = uint(_19023);
                    heap_RWTexture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((_16082 >> 2u) * 4 + 0))), NULL_SLOT))[uint2(_543, _565)] = asfloat((((15u < _19032) ? 15u : _19032) << 8u) | uint(mad(255.0f, sqrt(_19003), 0.5f))).xxxx;
                    uint _19059;
                    if (_15321)
                    {
                        _19059 = 0u;
                    }
                    else
                    {
                        bool _19046 = !(!(0.0f <= _15130));
                        uint _40112;
                        if (countbits(WaveActiveBallot(_19046).x) != 0u)
                        {
                            _40112 = (((countbits(WaveActiveBallot(_15106 ? false : _19046).x) != 0u) ? 0u : 1u) != 0u) ? 16u : 0u;
                        }
                        else
                        {
                            _40112 = 0u;
                        }
                        _19059 = _40112;
                    }
                    bool _19081 = _19018 != 0u;
                    heap_RWTexture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((_114 >> 2u) * 4 + 0))), NULL_SLOT))[uint2(_131, _134)] = asfloat(((_19019 | (_15321 ? 2u : 0u)) | _19020) | _19059).xxxx;
                    float _19085 = asfloat(_16140);
                    precise float _19086 = 0.02083333395421504974365234375f * _19085;
                    float _19093 = asfloat(_19081 ? 0u : asuint((_19085 == 0.0f) ? 0.0f : _19086));
                    heap_RWTexture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((min((((_104 + 288u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0))), NULL_SLOT))[uint2(_131, _134)] = float4(_19093, asfloat(_19081 ? 0u : 1065353216u), _19093, _19093);
                    _40108 = _17959;
                    _40110 = _17960;
                    _40745 = true;
                }
                else
                {
                    _40108 = _189;
                    _40110 = _189;
                    _40745 = false;
                }
                _40109 = _40108;
                _40111 = _40110;
                _40726 = _40725;
                _40746 = _40745;
            }
            _19099 = _40109;
            _19100 = _40111;
            _40727 = _40726;
            _39336 = _40746;
        }
        else
        {
            _19099 = 0u;
            _19100 = 0u;
            _40727 = false;
            _39336 = true;
        }
        bool _39334;
        if (_39336)
        {
            bool _40744;
            if (_372)
            {
                _40744 = _40727;
            }
            else
            {
                uint _19108 = asuint(asfloat(table_lists.Load<uint>((_169 >> 2u) * 4 + 0)));
                bool _19110 = (_19108 >> 31u) != 0u;
                uint _19114 = min((_19110 ? HEAP_VIEW_SLOT : _19108), NULL_SLOT);
                float _19121 = asfloat(heap_ByteAddressBuffer(_19114).Load<uint>((min(((_19110 ? (_19108 << 4u) : 0u) + 208u), 2147483584u) >> 2u) * 4 + 0));
                bool _19122 = 0.0f > _370;
                uint _19129 = ((3u & (1u + _228)) << 3u) + 60640u;
                uint _19130 = ((3u & (2u + _228)) << 3u) + 60640u;
                uint _19131 = ((3u & (4294967295u + _228)) << 3u) + 60640u;
                uint _19133 = (_19129 - 60640u) >> 2u;
                uint _19137 = _71[(_19133 > 55u) ? 55u : _19133];
                uint _19140 = ((_19129 + 4u) - 60640u) >> 2u;
                uint _19144 = _71[(_19140 > 55u) ? 55u : _19140];
                uint _19147 = (_19130 - 60640u) >> 2u;
                uint _19151 = _71[(_19147 > 55u) ? 55u : _19147];
                uint _19154 = ((_19130 + 4u) - 60640u) >> 2u;
                uint _19158 = _71[(_19154 > 55u) ? 55u : _19154];
                uint _19160 = (_19131 - 60640u) >> 2u;
                uint _19164 = _71[(_19160 > 55u) ? 55u : _19160];
                uint _19167 = ((_19131 + 4u) - 60640u) >> 2u;
                uint _19171 = _71[(_19167 > 55u) ? 55u : _19167];
                float _19173 = abs(_370);
                precise float _19174 = _19173 + _19173;
                uint _19175 = 2147483647u & _371;
                precise float _19177 = _19121 * _19174;
                bool _19179 = _19174 == 0.0f;
                float _19181 = ((_19121 == 0.0f) || _19179) ? 0.0f : _19177;
                uint _19182 = _19137 + _157;
                uint _19183 = _19144 + _158;
                uint _19184 = _19151 + _157;
                uint _19185 = _19158 + _158;
                uint _19186 = _19164 + _157;
                uint _19187 = _19171 + _158;
                uint _19540;
                if (_19122)
                {
                    float4 _19200 = heap_Texture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((min((((_104 + 256u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0))), NULL_SLOT)).Load(int3(uint2(_248, _249), 0u));
                    float _19204 = mad(_214, _19200.x, _255);
                    uint _19205 = asuint(_19204);
                    float _19206 = mad(_223, _19200.y, _256);
                    uint _19207 = asuint(_19206);
                    float _19208 = mad(_19204, 2.0f, -1.0f);
                    bool _19211 = abs(_19208) < 1.0f;
                    bool _19213 = abs(mad(_19206, 2.0f, -1.0f)) < 1.0f;
                    precise float _19214 = _19206 + _19206;
                    uint _19533;
                    if (_19211 ? (!_19213) : true)
                    {
                        _19533 = 0u;
                    }
                    else
                    {
                        uint _19224 = asuint(asfloat(table_lists.Load<uint>((min(((_104 >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                        uint _19225 = min(_19224, NULL_SLOT);
                        uint _19234 = asuint(asfloat(view_shifts.Load<uint>((min((min(_19224, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                        precise float _19247 = 1.0f - _19214;
                        float _19248 = mad(_256, -2.0f, 1.0f);
                        uint _19251 = WaveGetLaneIndex() & 4294967292u;
                        float _19260 = asfloat(QuadReadLaneAt(_19205, 0u));
                        float _19261 = asfloat(QuadReadLaneAt(_19207, 0u));
                        precise float _19266 = asfloat(QuadReadLaneAt(_19205, 1u)) - _19260;
                        precise float _19267 = asfloat(QuadReadLaneAt(_19205, 2u)) - _19260;
                        precise float _19268 = asfloat(QuadReadLaneAt(_19207, 1u)) - _19261;
                        precise float _19269 = asfloat(QuadReadLaneAt(_19207, 2u)) - _19261;
                        uint _19280 = asuint(asfloat(table_lists.Load<uint>((_169 >> 2u) * 4 + 0)));
                        bool _19282 = (_19280 >> 31u) != 0u;
                        uint _19285 = _19282 ? (_19280 << 4u) : 0u;
                        uint _19286 = min((_19282 ? HEAP_VIEW_SLOT : _19280), NULL_SLOT);
                        uint _19289 = min(_19285, 2147483584u) >> 2u;
                        float3 _19299 = asfloat(uint3(heap_ByteAddressBuffer(_19286).Load<uint>(_19289 * 4 + 0), heap_ByteAddressBuffer(_19286).Load<uint>((_19289 + 1u) * 4 + 0), heap_ByteAddressBuffer(_19286).Load<uint>((_19289 + 2u) * 4 + 0)));
                        uint _19305 = min((_19285 + 16u), 2147483584u) >> 2u;
                        float3 _19315 = asfloat(uint3(heap_ByteAddressBuffer(_19286).Load<uint>(_19305 * 4 + 0), heap_ByteAddressBuffer(_19286).Load<uint>((_19305 + 1u) * 4 + 0), heap_ByteAddressBuffer(_19286).Load<uint>((_19305 + 2u) * 4 + 0)));
                        uint _19321 = min((_19285 + 32u), 2147483584u) >> 2u;
                        float3 _19331 = asfloat(uint3(heap_ByteAddressBuffer(_19286).Load<uint>(_19321 * 4 + 0), heap_ByteAddressBuffer(_19286).Load<uint>((_19321 + 1u) * 4 + 0), heap_ByteAddressBuffer(_19286).Load<uint>((_19321 + 2u) * 4 + 0)));
                        uint _19337 = min((_19285 + 48u), 2147483584u) >> 2u;
                        float3 _19347 = asfloat(uint3(heap_ByteAddressBuffer(_19286).Load<uint>(_19337 * 4 + 0), heap_ByteAddressBuffer(_19286).Load<uint>((_19337 + 1u) * 4 + 0), heap_ByteAddressBuffer(_19286).Load<uint>((_19337 + 2u) * 4 + 0)));
                        uint _19355 = asuint(asfloat(table_lists.Load<uint>((_139 >> 2u) * 4 + 0)));
                        uint _19356 = min(_19355, NULL_SLOT);
                        uint _19365 = asuint(asfloat(view_shifts.Load<uint>((min((min(_19355, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                        uint _19366 = 16u + _19365;
                        uint _19374 = 20u + _19365;
                        uint _19382 = 24u + _19365;
                        uint _19390 = 28u + _19365;
                        uint _19398 = 32u + _19365;
                        uint _19406 = 36u + _19365;
                        uint _19414 = 40u + _19365;
                        uint _19422 = 44u + _19365;
                        uint _19430 = 48u + _19365;
                        float _19438 = mad(_255, 2.0f, -1.0f);
                        float _19444 = mad(_19315.x, _19208, mad(_19315.y, _19247, _19315.z));
                        uint _19445 = 272u + _19234;
                        uint _19453 = 276u + _19234;
                        float _19460 = asfloat(heap_ByteAddressBuffer(_19225).Load<uint>((min(((_19453 < _19234) ? 276u : _19453), 2147483584u) >> 2u) * 4 + 0));
                        uint _19461 = 280u + _19234;
                        float _19469 = mad(_19299.x, _19208, mad(_19299.y, _19247, _19299.z));
                        float _19472 = mad(_19331.x, _19208, mad(_19331.y, _19247, _19331.z));
                        float _19475 = abs(heap_Texture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((min((((_104 + 224u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0))), NULL_SLOT)).SampleGrad(_61, float2(_19204, _19206), float2(_19266, _19268), float2(_19267, _19269)).x);
                        precise float _19476 = _19444 * _19475;
                        bool _19478 = _19475 == 0.0f;
                        precise float _19481 = _19469 * _19475;
                        precise float _19485 = _19472 * _19475;
                        float _19489 = asfloat(_19175);
                        precise float _19490 = (-0.0f) - (((_19444 == 0.0f) || _19478) ? 0.0f : _19476);
                        precise float _19492 = (-0.0f) - (((_19469 == 0.0f) || _19478) ? 0.0f : _19481);
                        precise float _19494 = (-0.0f) - (((_19472 == 0.0f) || _19478) ? 0.0f : _19485);
                        precise float _19496 = _19347.y + mad(mad(asfloat(heap_ByteAddressBuffer(_19356).Load<uint>((min(((_19390 < _19365) ? 28u : _19390), 2147483584u) >> 2u) * 4 + 0)), _19438, mad(_19248, asfloat(heap_ByteAddressBuffer(_19356).Load<uint>((min(((_19398 < _19365) ? 32u : _19398), 2147483584u) >> 2u) * 4 + 0)), asfloat(heap_ByteAddressBuffer(_19356).Load<uint>((min(((_19406 < _19365) ? 36u : _19406), 2147483584u) >> 2u) * 4 + 0)))), _19489, _19490);
                        precise float _19497 = _19347.x + mad(mad(asfloat(heap_ByteAddressBuffer(_19356).Load<uint>((min(((_19366 < _19365) ? 16u : _19366), 2147483584u) >> 2u) * 4 + 0)), _19438, mad(_19248, asfloat(heap_ByteAddressBuffer(_19356).Load<uint>((min(((_19374 < _19365) ? 20u : _19374), 2147483584u) >> 2u) * 4 + 0)), asfloat(heap_ByteAddressBuffer(_19356).Load<uint>((min(((_19382 < _19365) ? 24u : _19382), 2147483584u) >> 2u) * 4 + 0)))), _19489, _19492);
                        precise float _19498 = _19347.z + mad(mad(asfloat(heap_ByteAddressBuffer(_19356).Load<uint>((min(((_19414 < _19365) ? 40u : _19414), 2147483584u) >> 2u) * 4 + 0)), _19438, mad(_19248, asfloat(heap_ByteAddressBuffer(_19356).Load<uint>((min(((_19422 < _19365) ? 44u : _19422), 2147483584u) >> 2u) * 4 + 0)), asfloat(heap_ByteAddressBuffer(_19356).Load<uint>((min(((_19430 < _19365) ? 48u : _19430), 2147483584u) >> 2u) * 4 + 0)))), _19489, _19494);
                        precise float _19499 = 1.0f / _205;
                        precise float _19500 = _19460 * _19496;
                        bool _19502 = _19496 == 0.0f;
                        precise float _19505 = _19496 * _19496;
                        precise float _19507 = (-0.0f) - asfloat(heap_ByteAddressBuffer(_19225).Load<uint>((min(((_19445 < _19234) ? 272u : _19445), 2147483584u) >> 2u) * 4 + 0));
                        precise float _19508 = (-0.0f) - (((_19460 == 0.0f) || _19502) ? 0.0f : _19500);
                        precise float _19511 = (-0.0f) - _19498;
                        float _19512 = mad(_19511, asfloat(heap_ByteAddressBuffer(_19225).Load<uint>((min(((_19461 < _19234) ? 280u : _19461), 2147483584u) >> 2u) * 4 + 0)), mad(_19497, _19507, _19508));
                        precise float _19514 = _323 * _19174;
                        float _19517 = ((_323 == 0.0f) || _19179) ? 0.0f : _19514;
                        precise float _19518 = (-0.0f) - _19512;
                        precise float _19520 = _19517 * _19499;
                        float _19524 = ((_19517 == 0.0f) || (_19499 == 0.0f)) ? 0.0f : _19520;
                        precise float _19526 = 3.0f * _19524;
                        _19533 = (_19211 && (_19213 && (sqrt(mad(_19518, _19512, mad(_19498, _19498, mad(_19497, _19497, _19502 ? 0.0f : _19505)))) > ((_19524 == 0.0f) ? 0.0f : _19526)))) ? 4294967295u : 0u;
                    }
                    _19540 = uint(countbits(WaveActiveBallot(4294967295u == _19533).x) > 16u);
                }
                else
                {
                    _19540 = 0u;
                }
                uint _19544 = min((((_164 + 1664u) >> 5u) << 2u), 2147483584u);
                uint _19556 = min((((_164 + 320u) >> 5u) << 2u), 2147483584u);
                uint _19561 = asuint(asfloat(table_lists.Load<uint>((_19556 >> 2u) * 4 + 0)));
                uint _19562 = min(_19561, NULL_SLOT);
                uint _19571 = asuint(asfloat(view_shifts.Load<uint>((min((min(_19561, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                uint _19588 = asuint(asfloat(table_lists.Load<uint>((_139 >> 2u) * 4 + 0)));
                uint _19589 = min(_19588, NULL_SLOT);
                uint _19598 = asuint(asfloat(view_shifts.Load<uint>((min((min(_19588, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                uint _19599 = 8u + _19598;
                float _19606 = asfloat(heap_ByteAddressBuffer(_19589).Load<uint>((min(((_19599 < _19598) ? 8u : _19599), 2147483584u) >> 2u) * 4 + 0));
                uint _19607 = 12u + _19598;
                uint _19615 = 16u + _19598;
                float _19622 = asfloat(heap_ByteAddressBuffer(_19589).Load<uint>((min(((_19615 < _19598) ? 16u : _19615), 2147483584u) >> 2u) * 4 + 0));
                uint _19623 = 20u + _19598;
                float _19630 = asfloat(heap_ByteAddressBuffer(_19589).Load<uint>((min(((_19623 < _19598) ? 20u : _19623), 2147483584u) >> 2u) * 4 + 0));
                uint _19631 = 24u + _19598;
                float _19638 = asfloat(heap_ByteAddressBuffer(_19589).Load<uint>((min(((_19631 < _19598) ? 24u : _19631), 2147483584u) >> 2u) * 4 + 0));
                uint _19639 = 28u + _19598;
                float _19646 = asfloat(heap_ByteAddressBuffer(_19589).Load<uint>((min(((_19639 < _19598) ? 28u : _19639), 2147483584u) >> 2u) * 4 + 0));
                uint _19647 = 32u + _19598;
                float _19654 = asfloat(heap_ByteAddressBuffer(_19589).Load<uint>((min(((_19647 < _19598) ? 32u : _19647), 2147483584u) >> 2u) * 4 + 0));
                uint _19655 = 36u + _19598;
                float _19662 = asfloat(heap_ByteAddressBuffer(_19589).Load<uint>((min(((_19655 < _19598) ? 36u : _19655), 2147483584u) >> 2u) * 4 + 0));
                uint _19663 = 40u + _19598;
                float _19670 = asfloat(heap_ByteAddressBuffer(_19589).Load<uint>((min(((_19663 < _19598) ? 40u : _19663), 2147483584u) >> 2u) * 4 + 0));
                uint _19671 = 44u + _19598;
                float _19678 = asfloat(heap_ByteAddressBuffer(_19589).Load<uint>((min(((_19671 < _19598) ? 44u : _19671), 2147483584u) >> 2u) * 4 + 0));
                uint _19679 = 48u + _19598;
                float _19686 = asfloat(heap_ByteAddressBuffer(_19589).Load<uint>((min(((_19679 < _19598) ? 48u : _19679), 2147483584u) >> 2u) * 4 + 0));
                float _19687 = mad(_256, -2.0f, 1.0f);
                float _19688 = mad(_255, 2.0f, -1.0f);
                uint _19697 = asuint(asfloat(table_lists.Load<uint>((min((((_104 + 416u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                bool _19699 = (_19697 >> 31u) != 0u;
                uint _19702 = _19699 ? (_19697 << 4u) : 0u;
                uint _19703 = min((_19699 ? HEAP_VIEW_SLOT : _19697), NULL_SLOT);
                float3 _19711 = asfloat(uint3(_189, _189, heap_ByteAddressBuffer(_19703).Load<uint>(((min(_19702, 2147483584u) >> 2u) + 2u) * 4 + 0)));
                float _19712 = _19711.z;
                float4 _19713 = heap_Texture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((_19544 >> 2u) * 4 + 0))), NULL_SLOT)).Load(int3(uint2(_248, _249), 0u));
                float _19715 = _19713.y;
                float _19716 = _19713.z;
                float _19717 = _19713.w;
                float3 _19725 = asfloat(uint3(_189, _189, heap_ByteAddressBuffer(_19703).Load<uint>(((min((_19702 + 16u), 2147483584u) >> 2u) + 2u) * 4 + 0)));
                float _19726 = _19725.z;
                float4 _19727 = heap_Texture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((min((((_164 + 1376u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0))), NULL_SLOT)).Load(int3(uint2(_248, _249), 0u));
                float _19729 = _19727.x;
                uint _19730 = asuint(_19729);
                float _19731 = _19727.z;
                float _19732 = _19727.w;
                float3 _19740 = asfloat(uint3(_189, _189, heap_ByteAddressBuffer(_19703).Load<uint>(((min((_19702 + 32u), 2147483584u) >> 2u) + 2u) * 4 + 0)));
                float _19741 = _19740.z;
                float _19744 = mad(_19622, _19688, mad(_19630, _19687, _19638));
                float _19745 = mad(_19646, _19688, mad(_19654, _19687, _19662));
                float _19746 = asfloat(_19175);
                precise float _19747 = _19744 * _19746;
                bool _19748 = _19744 == 0.0f;
                bool _19749 = _19746 == 0.0f;
                float _19751 = (_19748 || _19749) ? 0.0f : _19747;
                precise float _19752 = _19745 * _19746;
                bool _19753 = _19745 == 0.0f;
                float _19755 = (_19753 || _19749) ? 0.0f : _19752;
                precise float _19756 = 255.0f * _19715;
                precise float _19759 = 255.0f * _19716;
                precise float _19762 = 255.0f * _19717;
                float _19765 = mad(_19729, 2.0f, -1.0f);
                float _19769 = abs(_19765);
                precise float _19770 = 2.879520893096923828125f * _19769;
                float _19772 = (_19769 == 0.0f) ? 0.0f : _19770;
                uint _19774 = (uint((_19716 == 0.0f) ? 0.0f : _19759) << 8u) | uint((_19715 == 0.0f) ? 0.0f : _19756);
                float _19782 = mad(0.0004884005174972116947174072265625f, float(4095u & _19774), -1.0f);
                float _19783 = mad(0.0004884005174972116947174072265625f, float((((uint((_19717 == 0.0f) ? 0.0f : _19762) << 16u) | _19774) >> 12u) & 4095u), -1.0f);
                precise float _19785 = 1.0f - abs(_19782);
                precise float _19788 = _19785 - abs(_19783);
                uint _19789 = asuint(_19788);
                precise float _19790 = (-0.0f) - _19788;
                float _19796 = clamp(((asuint(_19790) & 2147483647u) == 0u) ? _19790 : max(_19790, _19790), 0.0f, 1.0f);
                precise float _19797 = (-0.0f) - _19796;
                float _19798 = (0.0f <= _19783) ? _19797 : _19796;
                precise float _19801 = _19798 + _19783;
                uint _19802 = asuint(_19801);
                uint _19804 = 308u + _19571;
                float _19811 = asfloat(heap_ByteAddressBuffer(_19562).Load<uint>((min(((_19804 < _19571) ? 308u : _19804), 2147483584u) >> 2u) * 4 + 0));
                precise float _19812 = ((0.0f <= _19782) ? _19797 : _19796) + _19782;
                precise float _19813 = _19801 * _19801;
                bool _19814 = _19801 == 0.0f;
                float _19818 = mad(_19670, _19688, mad(_19678, _19687, _19686));
                precise float _19820 = _19818 * _19746;
                bool _19821 = _19818 == 0.0f;
                float _19823 = (_19821 || _19749) ? 0.0f : _19820;
                float _19824 = rsqrt(mad(_19788, _19788, mad(_19812, _19812, _19814 ? 0.0f : _19813)));
                precise float _19825 = _19772 * _19765;
                float _19829 = ((_19772 == 0.0f) || (_19765 == 0.0f)) ? 0.0f : _19825;
                precise float _19830 = _19811 * _19829;
                bool _19831 = _19811 == 0.0f;
                float _19834 = (_19831 || (_19829 == 0.0f)) ? 0.0f : _19830;
                precise float _19835 = _19812 * _19824;
                bool _19837 = _19824 == 0.0f;
                float _19839 = ((_19812 == 0.0f) || _19837) ? 0.0f : _19835;
                uint _19840 = asuint(_19839);
                precise float _19841 = _19801 * _19824;
                float _19843 = (_19814 || _19837) ? 0.0f : _19841;
                uint _19844 = asuint(_19843);
                precise float _19845 = _19824 * _19788;
                float _19848 = (_19837 || (_19788 == 0.0f)) ? 0.0f : _19845;
                uint _19849 = asuint(_19848);
                bool _19850 = !_19122;
                precise float _19851 = _19843 * _19745;
                bool _19852 = _19843 == 0.0f;
                precise float _19857 = _19811 * 0.5f;
                uint _19860 = _19850 ? asuint(_19831 ? 0.0f : _19857) : _19789;
                precise float _19861 = _19811 * (-0.5f);
                uint _19864 = _19850 ? asuint(_19831 ? 0.0f : _19861) : asuint(_19798);
                precise float _19865 = (-0.0f) - _19744;
                precise float _19867 = (-0.0f) - asfloat(_19850 ? asuint((_19852 || _19753) ? 0.0f : _19851) : _19802);
                precise float _19871 = (-0.0f) - _19848;
                float _19876 = asfloat(_19850 ? asuint(mad(_19871, _19818, asfloat(_19850 ? asuint(mad(_19839, _19865, _19867)) : _19802))) : _19802);
                precise float _19877 = _19876 * _19834;
                uint _19883 = _19850 ? asuint(((_19876 == 0.0f) || (_19834 == 0.0f)) ? 0.0f : _19877) : _19802;
                float _19884 = asfloat(_19883);
                float _19885 = asfloat(_19864);
                float _19886 = asfloat(_19860);
                float _19887 = min(_19884, _19885);
                float _19903 = abs(_19834);
                uint _19906 = asuint(_19903) | _19860;
                float _19914 = abs(asfloat(_19850 ? asuint(((((_19883 & 2147483647u) > 2139095040u) || ((_19864 & 2147483647u) > 2139095040u)) || ((_19860 & 2147483647u) > 2139095040u)) ? min(_19887, _19886) : max(_19887, min(max(_19884, _19885), _19886))) : _19802));
                precise float _19915 = 1.5f * _19914;
                uint _19933 = asuint(asfloat(table_lists.Load<uint>((min((((_164 + 288u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                uint _19934 = min(_19933, NULL_SLOT);
                uint _19943 = asuint(asfloat(view_shifts.Load<uint>((min((min(_19933, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                uint _19946 = min((_19702 + 528u), 2147483584u) >> 2u;
                float4 _19959 = asfloat(uint4(heap_ByteAddressBuffer(_19703).Load<uint>(_19946 * 4 + 0), heap_ByteAddressBuffer(_19703).Load<uint>((_19946 + 1u) * 4 + 0), heap_ByteAddressBuffer(_19703).Load<uint>((_19946 + 2u) * 4 + 0), heap_ByteAddressBuffer(_19703).Load<uint>((_19946 + 3u) * 4 + 0)));
                float _19960 = _19959.x;
                uint _19966 = min((_19702 + 544u), 2147483584u) >> 2u;
                float4 _19979 = asfloat(uint4(heap_ByteAddressBuffer(_19703).Load<uint>(_19966 * 4 + 0), heap_ByteAddressBuffer(_19703).Load<uint>((_19966 + 1u) * 4 + 0), heap_ByteAddressBuffer(_19703).Load<uint>((_19966 + 2u) * 4 + 0), heap_ByteAddressBuffer(_19703).Load<uint>((_19966 + 3u) * 4 + 0)));
                float _19980 = _19979.x;
                uint _19986 = min((_19702 + 560u), 2147483584u) >> 2u;
                float4 _19999 = asfloat(uint4(heap_ByteAddressBuffer(_19703).Load<uint>(_19986 * 4 + 0), heap_ByteAddressBuffer(_19703).Load<uint>((_19986 + 1u) * 4 + 0), heap_ByteAddressBuffer(_19703).Load<uint>((_19986 + 2u) * 4 + 0), heap_ByteAddressBuffer(_19703).Load<uint>((_19986 + 3u) * 4 + 0)));
                float _20000 = _19999.x;
                uint _20004 = 580u + _19943;
                uint _20012 = 584u + _19943;
                precise float _20020 = _19960 * _19751;
                bool _20022 = _19751 == 0.0f;
                precise float _20025 = _19980 * _19751;
                precise float _20029 = _20000 * _19751;
                precise float _20039 = _19959.w + mad(_19959.z, _19823, mad(_19959.y, _19755, ((_19960 == 0.0f) || _20022) ? 0.0f : _20020));
                precise float _20040 = _19979.w + mad(_19979.z, _19823, mad(_19979.y, _19755, ((_19980 == 0.0f) || _20022) ? 0.0f : _20025));
                precise float _20041 = _19999.w + mad(_19999.z, _19823, mad(_19999.y, _19755, ((_20000 == 0.0f) || _20022) ? 0.0f : _20029));
                float _20042 = mad(_20039, 2.0f, -1.0f);
                float _20044 = mad(_20040, 2.0f, -1.0f);
                uint _20050 = 2147483647u & asuint(_20042);
                uint _20051 = 2147483647u & asuint(_20044);
                uint _20091;
                uint _20092;
                uint _20093;
                uint _20094;
                if ((abs(_20042) <= 1.0f) ? (!(abs(_20044) <= 1.0f)) : true)
                {
                    _20091 = 0u;
                    _20092 = 0u;
                    _20093 = 0u;
                    _20094 = 1065353216u;
                }
                else
                {
                    precise float _20075 = (-0.89999997615814208984375f) + ((((_20050 | _20051) & 2147483647u) == 0u) ? asfloat(_20050 & _20051) : max(asfloat(_20050), asfloat(_20051)));
                    precise float _20076 = 10.0f * _20075;
                    float4 _20083 = heap_Texture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((min((((_164 + 1248u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0))), NULL_SLOT)).SampleLevel(_62, float2(_20039, _20040), 1.0f);
                    _20091 = asuint(_20083.x);
                    _20092 = asuint(_20083.y);
                    _20093 = asuint(_20083.z);
                    _20094 = asuint(clamp((_20075 == 0.0f) ? 0.0f : _20076, 0.0f, 1.0f));
                }
                precise float _20109 = (-0.0f) - asfloat(_20091);
                float _20110 = mad(asfloat(_20092), _20041, _20109);
                uint _20116 = asuint(asfloat(table_lists.Load<uint>((_169 >> 2u) * 4 + 0)));
                bool _20118 = (_20116 >> 31u) != 0u;
                uint _20122 = min((_20118 ? HEAP_VIEW_SLOT : _20116), NULL_SLOT);
                uint _20126 = min(((_20118 ? (_20116 << 4u) : 0u) + 176u), 2147483584u) >> 2u;
                float4 _20139 = asfloat(uint4(heap_ByteAddressBuffer(_20122).Load<uint>(_20126 * 4 + 0), heap_ByteAddressBuffer(_20122).Load<uint>((_20126 + 1u) * 4 + 0), heap_ByteAddressBuffer(_20122).Load<uint>((_20126 + 2u) * 4 + 0), heap_ByteAddressBuffer(_20122).Load<uint>((_20126 + 3u) * 4 + 0)));
                float _20141 = _20139.y;
                float _20143 = _20139.w;
                uint _20144 = (1u == (1u & (_347 >> 3u))) ? 1065353216u : 0u;
                float _20148 = ((asuint(_20110) & 2147483647u) == 0u) ? 0.0f : max(0.0f, _20110);
                uint _20152 = _20093 | asuint(_20148);
                float _20156 = ((_20152 & 2147483647u) == 0u) ? asfloat(_20152) : min(asfloat(_20093), _20148);
                precise float _20157 = (-1.44269502162933349609375f) * _20156;
                float4 _20160 = heap_Texture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((min((((_164 + 1888u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0))), NULL_SLOT)).Load(int3(uint2(_248, _249), 0u));
                float _20162 = _20160.x;
                uint _20163 = asuint(_20162);
                precise float _20165 = exp2((_20156 == 0.0f) ? 0.0f : _20157) + asfloat(heap_ByteAddressBuffer(_19934).Load<uint>((min(((_20012 < _19943) ? 584u : _20012), 2147483584u) >> 2u) * 4 + 0));
                float _20166 = clamp(_20165, 0.0f, 1.0f);
                precise float _20167 = asfloat(heap_ByteAddressBuffer(_19934).Load<uint>((min(((_20004 < _19943) ? 580u : _20004), 2147483584u) >> 2u) * 4 + 0)) - _20166;
                float _20169 = mad(_20167, asfloat(_20094), _20166);
                precise float _20170 = _20139.z - _20143;
                float _20171 = mad(_20170, _20169, _20143);
                float _20180 = (((_20144 | _20163) & 2147483647u) == 0u) ? asfloat(_20144 & _20163) : max(asfloat(_20144), _20162);
                bool _20181 = 0.0f < _20180;
                uint _20212;
                if (_20181)
                {
                    uint _20186 = asuint(asfloat(table_lists.Load<uint>((_169 >> 2u) * 4 + 0)));
                    bool _20188 = (_20186 >> 31u) != 0u;
                    uint _20192 = min((_20188 ? HEAP_VIEW_SLOT : _20186), NULL_SLOT);
                    uint _20196 = min(((_20188 ? (_20186 << 4u) : 0u) + 192u), 2147483584u) >> 2u;
                    float4 _20204 = asfloat(uint4(_189, _189, heap_ByteAddressBuffer(_20192).Load<uint>((_20196 + 2u) * 4 + 0), heap_ByteAddressBuffer(_20192).Load<uint>((_20196 + 3u) * 4 + 0)));
                    float _20206 = _20204.w;
                    precise float _20207 = _20204.z - _20206;
                    precise float _20208 = _20206 - _20171;
                    _20212 = asuint(mad(mad(_20207, _20169, _20208), _20180, _20171));
                }
                else
                {
                    _20212 = asuint(_20171);
                }
                float _20228 = asfloat(_20212);
                precise float _20229 = (-0.0f) - _20228;
                uint _20238 = asuint(heap_Buffer_float4(min(asuint(asfloat(table_lists.Load<uint>((min((((_164 + 576u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0))), NULL_SLOT)).Load(min((((127u & _248) | (114688u & (_226 << 12u))) | (16256u & (_249 << 7u))), 134217727u)).x);
                float _20246 = float((_20238 >> 16u) & 255u);
                uint _20247 = asuint(_20246);
                float _20248 = sqrt(mad(_20229, _20228, 1.0f));
                precise float _20249 = 0.5f + float(_20238 & 255u);
                precise float _20250 = 0.5f + float((_20238 >> 8u) & 255u);
                precise float _20251 = 0.5f + _20246;
                float _20252 = mad(0.0078125f, _20249, -1.0f);
                uint _20253 = asuint(_20252);
                float _20254 = mad(0.0078125f, _20250, -1.0f);
                precise float _20256 = 0.00390625f * _20251;
                bool _20261 = abs(_20252) > abs(_20254);
                precise float _20262 = 1.0f / _20252;
                float _20265 = asfloat(_20261 ? asuint(_20262) : _20247);
                precise float _20266 = _20254 * _20265;
                uint _20272 = _20261 ? asuint(((_20254 == 0.0f) || (_20265 == 0.0f)) ? 0.0f : _20266) : asuint(_20254);
                float _20273 = asfloat(_20272);
                precise float _20274 = 0.785398185253143310546875f * _20273;
                uint _20278 = _20261 ? asuint((_20273 == 0.0f) ? 0.0f : _20274) : _20247;
                bool _20279 = !_20261;
                precise float _20280 = 1.0f / _20273;
                float _20283 = asfloat(_20279 ? asuint(_20280) : _20278);
                precise float _20284 = _20252 * _20283;
                uint _20311 = min((((_164 + 1344u) >> 5u) << 2u), 2147483584u);
                float _20332 = asfloat(_20279 ? asuint(mad(asfloat(_20279 ? asuint(((_20252 == 0.0f) || (_20283 == 0.0f)) ? 0.0f : _20284) : _20253), -0.785398185253143310546875f, 1.57079637050628662109375f)) : _20278);
                precise float _20333 = 0.15915493667125701904296875f * _20332;
                float _20336 = asfloat(_20279 ? _20272 : _20253);
                precise float _20337 = _20336 * _20248;
                float _20341 = ((_20336 == 0.0f) || (_20248 == 0.0f)) ? 0.0f : _20337;
                precise float _20342 = 255.0f * _19731;
                precise float _20345 = 255.0f * _19732;
                precise float _20350 = (-0.0f) - trunc((_20332 == 0.0f) ? 0.0f : _20333);
                float _20351 = mad(_20332, 0.15915493667125701904296875f, _20350);
                precise float _20353 = _20351 - round(_20351);
                float _20355 = (_20351 == 0.0f) ? _20351 : _20353;
                precise float _20356 = _20355 * 6.283185482025146484375f;
                float _20358 = abs(_20355);
                float _20360 = (_20358 == 0.5f) ? 0.0f : sin(_20356);
                float4 _20361 = heap_Texture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((min((((_164 + 960u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0))), NULL_SLOT)).Load(int3(uint2(_248, _249), 0u));
                float _20363 = _20361.w;
                float4 _20368 = heap_Texture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((min((((_164 + 1088u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0))), NULL_SLOT)).Load(int3(uint2(_248, _249), 0u));
                uint _20373 = asuint(_20368.z);
                float _20374 = _20368.w;
                uint _20375 = asuint(_20374);
                float _20378 = (_20358 == 0.25f) ? 0.0f : cos(_20356);
                precise float _20379 = _20341 * _20360;
                bool _20380 = _20341 == 0.0f;
                float _20383 = (_20380 || (_20360 == 0.0f)) ? 0.0f : _20379;
                precise float _20384 = _20341 * _20378;
                float _20387 = (_20380 || (_20378 == 0.0f)) ? 0.0f : _20384;
                precise float _20388 = (-0.0f) - _20383;
                precise float _20390 = (-0.0f) - _20387;
                uint _20395 = min((((_104 + 480u) >> 5u) << 2u), 2147483584u);
                uint _20400 = asuint(asfloat(table_lists.Load<uint>((_20395 >> 2u) * 4 + 0)));
                bool _20402 = (_20400 >> 31u) != 0u;
                uint _20405 = _20402 ? (_20400 << 4u) : 0u;
                uint _20406 = min((_20402 ? HEAP_VIEW_SLOT : _20400), NULL_SLOT);
                uint _20410 = min((_20405 + 208u), 2147483584u) >> 2u;
                float3 _20420 = asfloat(uint3(heap_ByteAddressBuffer(_20406).Load<uint>(_20410 * 4 + 0), heap_ByteAddressBuffer(_20406).Load<uint>((_20410 + 1u) * 4 + 0), heap_ByteAddressBuffer(_20406).Load<uint>((_20410 + 2u) * 4 + 0)));
                uint _20426 = min((_20405 + 224u), 2147483584u) >> 2u;
                float3 _20436 = asfloat(uint3(heap_ByteAddressBuffer(_20406).Load<uint>(_20426 * 4 + 0), heap_ByteAddressBuffer(_20406).Load<uint>((_20426 + 1u) * 4 + 0), heap_ByteAddressBuffer(_20406).Load<uint>((_20426 + 2u) * 4 + 0)));
                float _20440 = sqrt(mad(_20390, _20387, mad(_20388, _20383, 1.0f)));
                precise float _20441 = _19726 * _20440;
                bool _20443 = _20440 == 0.0f;
                precise float _20446 = _19712 * _20440;
                precise float _20450 = _19741 * _20440;
                precise float _20454 = (-0.0f) - (((_19712 == 0.0f) || _20443) ? 0.0f : _20446);
                precise float _20456 = (-0.0f) - (((_19726 == 0.0f) || _20443) ? 0.0f : _20441);
                float _20458 = mad(_20436.x, _20383, mad(_20420.x, _20387, _20454));
                uint _20459 = asuint(_20458);
                float _20460 = mad(_20436.y, _20383, mad(_20420.y, _20387, _20456));
                uint _20461 = asuint(_20460);
                precise float _20462 = 255.0f * _20363;
                precise float _20465 = (-0.0f) - (((_19741 == 0.0f) || _20443) ? 0.0f : _20450);
                float _20470 = mad(_20436.z, _20383, mad(_20420.z, _20387, _20465));
                uint _20471 = asuint(_20470);
                uint _20474 = 31u & uint((_20363 == 0.0f) ? 0.0f : _20462);
                uint _20515;
                if (0u != _20474)
                {
                    uint _40107;
                    if (1u != _20474)
                    {
                        uint _40106;
                        if (2u != _20474)
                        {
                            uint _40105;
                            if (3u != _20474)
                            {
                                uint _40104;
                                if (4u != _20474)
                                {
                                    uint _40103;
                                    if (5u != _20474)
                                    {
                                        uint _40102;
                                        if (6u != _20474)
                                        {
                                            uint _40101;
                                            if (7u != _20474)
                                            {
                                                uint _40100;
                                                if (8u != _20474)
                                                {
                                                    uint _40099;
                                                    if (9u != _20474)
                                                    {
                                                        uint _40098;
                                                        if (10u != _20474)
                                                        {
                                                            uint _40097;
                                                            if (11u != _20474)
                                                            {
                                                                uint _40096;
                                                                if (12u != _20474)
                                                                {
                                                                    uint _40095;
                                                                    if (28u != _20474)
                                                                    {
                                                                        uint _40094;
                                                                        if (29u != _20474)
                                                                        {
                                                                            uint _40093;
                                                                            if (13u != _20474)
                                                                            {
                                                                                uint _40092;
                                                                                if (14u != _20474)
                                                                                {
                                                                                    uint _40091;
                                                                                    if (15u != _20474)
                                                                                    {
                                                                                        uint _40090;
                                                                                        if (16u != _20474)
                                                                                        {
                                                                                            uint _40089;
                                                                                            if (17u != _20474)
                                                                                            {
                                                                                                uint _40088;
                                                                                                if (18u != _20474)
                                                                                                {
                                                                                                    uint _40087;
                                                                                                    if (19u != _20474)
                                                                                                    {
                                                                                                        uint _40086;
                                                                                                        if (20u != _20474)
                                                                                                        {
                                                                                                            uint _40085;
                                                                                                            if (21u != _20474)
                                                                                                            {
                                                                                                                uint _40084;
                                                                                                                if (22u != _20474)
                                                                                                                {
                                                                                                                    uint _40083;
                                                                                                                    if (23u != _20474)
                                                                                                                    {
                                                                                                                        bool _20501 = 24u != _20474;
                                                                                                                        uint _20502 = _20501 ? 33280u : 32832u;
                                                                                                                        bool _20503 = 25u != _20474;
                                                                                                                        bool _20505 = _20501 && _20503;
                                                                                                                        _40083 = _20505 ? ((_20501 && (_20503 && (26u != _20474))) ? (_20505 ? ((_20501 && (_20503 && (27u == _20474))) ? 135184u : 0u) : _20502) : 135168u) : _20502;
                                                                                                                    }
                                                                                                                    else
                                                                                                                    {
                                                                                                                        _40083 = 576u;
                                                                                                                    }
                                                                                                                    _40084 = _40083;
                                                                                                                }
                                                                                                                else
                                                                                                                {
                                                                                                                    _40084 = 1570u;
                                                                                                                }
                                                                                                                _40085 = _40084;
                                                                                                            }
                                                                                                            else
                                                                                                            {
                                                                                                                _40085 = 1058u;
                                                                                                            }
                                                                                                            _40086 = _40085;
                                                                                                        }
                                                                                                        else
                                                                                                        {
                                                                                                            _40086 = 10u;
                                                                                                        }
                                                                                                        _40087 = _40086;
                                                                                                    }
                                                                                                    else
                                                                                                    {
                                                                                                        _40087 = 44u;
                                                                                                    }
                                                                                                    _40088 = _40087;
                                                                                                }
                                                                                                else
                                                                                                {
                                                                                                    _40088 = 12u;
                                                                                                }
                                                                                                _40089 = _40088;
                                                                                            }
                                                                                            else
                                                                                            {
                                                                                                _40089 = 4097u;
                                                                                            }
                                                                                            _40090 = _40089;
                                                                                        }
                                                                                        else
                                                                                        {
                                                                                            _40090 = 3u;
                                                                                        }
                                                                                        _40091 = _40090;
                                                                                    }
                                                                                    else
                                                                                    {
                                                                                        _40091 = 98305u;
                                                                                    }
                                                                                    _40092 = _40091;
                                                                                }
                                                                                else
                                                                                {
                                                                                    _40092 = 32769u;
                                                                                }
                                                                                _40093 = _40092;
                                                                            }
                                                                            else
                                                                            {
                                                                                _40093 = 5u;
                                                                            }
                                                                            _40094 = _40093;
                                                                        }
                                                                        else
                                                                        {
                                                                            _40094 = 8224u;
                                                                        }
                                                                        _40095 = _40094;
                                                                    }
                                                                    else
                                                                    {
                                                                        _40095 = 262144u;
                                                                    }
                                                                    _40096 = _40095;
                                                                }
                                                                else
                                                                {
                                                                    _40096 = 98304u;
                                                                }
                                                                _40097 = _40096;
                                                            }
                                                            else
                                                            {
                                                                _40097 = 32768u;
                                                            }
                                                            _40098 = _40097;
                                                        }
                                                        else
                                                        {
                                                            _40098 = 16384u;
                                                        }
                                                        _40099 = _40098;
                                                    }
                                                    else
                                                    {
                                                        _40099 = 512u;
                                                    }
                                                    _40100 = _40099;
                                                }
                                                else
                                                {
                                                    _40100 = 4096u;
                                                }
                                                _40101 = _40100;
                                            }
                                            else
                                            {
                                                _40101 = 8u;
                                            }
                                            _40102 = _40101;
                                        }
                                        else
                                        {
                                            _40102 = 128u;
                                        }
                                        _40103 = _40102;
                                    }
                                    else
                                    {
                                        _40103 = 16u;
                                    }
                                    _40104 = _40103;
                                }
                                else
                                {
                                    _40104 = 64u;
                                }
                                _40105 = _40104;
                            }
                            else
                            {
                                _40105 = 2u;
                            }
                            _40106 = _40105;
                        }
                        else
                        {
                            _40106 = 4u;
                        }
                        _40107 = _40106;
                    }
                    else
                    {
                        _40107 = 1u;
                    }
                    _20515 = _40107;
                }
                else
                {
                    _20515 = 0u;
                }
                uint _20520 = asuint(asfloat(table_lists.Load<uint>((_139 >> 2u) * 4 + 0)));
                uint _20521 = min(_20520, NULL_SLOT);
                uint _20530 = asuint(asfloat(view_shifts.Load<uint>((min((min(_20520, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                uint _20531 = 68u + _20530;
                float _20538 = asfloat(heap_ByteAddressBuffer(_20521).Load<uint>((min(((_20531 < _20530) ? 68u : _20531), 2147483584u) >> 2u) * 4 + 0));
                uint _20539 = 72u + _20530;
                uint _20547 = 76u + _20530;
                float _20554 = asfloat(heap_ByteAddressBuffer(_20521).Load<uint>((min(((_20547 < _20530) ? 76u : _20547), 2147483584u) >> 2u) * 4 + 0));
                uint _20555 = 80u + _20530;
                float _20562 = asfloat(heap_ByteAddressBuffer(_20521).Load<uint>((min(((_20555 < _20530) ? 80u : _20555), 2147483584u) >> 2u) * 4 + 0));
                float _20563 = float(int(_248));
                float _20564 = float(int(_249));
                uint _20570 = min(asuint(asfloat(table_lists.Load<uint>((_20311 >> 2u) * 4 + 0))), NULL_SLOT);
                precise float _20585 = asfloat(heap_ByteAddressBuffer(_19589).Load<uint>((min(((_19607 < _19598) ? 12u : _19607), 2147483584u) >> 2u) * 4 + 0)) + 1.0f;
                precise float _20587 = _20585 - asfloat(2147483647u & asuint(heap_Texture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((_20311 >> 2u) * 4 + 0))), NULL_SLOT)).Load(int3(uint2(_248, _249), 0u)).x));
                precise float _20588 = 1.0f / _20587;
                precise float _20589 = _20538 + (-1.0f);
                precise float _20590 = asfloat(heap_ByteAddressBuffer(_20521).Load<uint>((min(((_20539 < _20530) ? 72u : _20539), 2147483584u) >> 2u) * 4 + 0)) + (-1.0f);
                uint _20592 = uint(int(_20590));
                uint _20593 = uint(int(_20589));
                precise float _20594 = _19606 * _20588;
                bool _20595 = _19606 == 0.0f;
                float _20598 = (_20595 || (_20588 == 0.0f)) ? 0.0f : _20594;
                precise float _20599 = _20563 + 0.5f;
                precise float _20600 = _20599 * 2.0f;
                uint _20601 = (_20563 == _20589) ? 4294967295u : 1u;
                uint _20604 = (int(_249) < int(0u)) ? _249 : 0u;
                uint _20606 = (int(_249) > int(0u)) ? _249 : 0u;
                uint _20608 = (int(_20606) < int(_20592)) ? _20606 : _20592;
                precise float _20611 = _20564 + 0.5f;
                precise float _20612 = _20611 * 2.0f;
                float _20613 = mad(_20600, _20554, -1.0f);
                uint _20614 = _20601 + _248;
                uint _20615 = (_20564 == _20590) ? 4294967295u : 1u;
                precise float _20617 = float(int(_20601)) * 2.0f;
                precise float _20618 = (-0.0f) - _20612;
                float _20619 = mad(_20618, _20562, 1.0f);
                precise float _20620 = _20598 * _19744;
                bool _20621 = _20598 == 0.0f;
                uint _20625 = (int(_20614) < int(0u)) ? _20614 : 0u;
                uint _20627 = (int(_20614) > int(0u)) ? _20614 : 0u;
                uint _20629 = (int(_20627) < int(_20593)) ? _20627 : _20593;
                uint _20632 = _20615 + _249;
                uint _20634 = (int(_248) < int(0u)) ? _248 : 0u;
                uint _20636 = (int(_248) > int(0u)) ? _248 : 0u;
                uint _20638 = (int(_20636) < int(_20593)) ? _20636 : _20593;
                precise float _20642 = float(int(_20615)) * 2.0f;
                precise float _20643 = _20598 * _19745;
                precise float _20646 = _20598 * _19818;
                uint _20650 = (int(_20632) < int(0u)) ? _20632 : 0u;
                uint _20652 = (int(_20632) > int(0u)) ? _20632 : 0u;
                uint _20654 = (int(_20652) < int(_20592)) ? _20652 : _20592;
                float4 _20666 = heap_Texture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((min((((_164 + 1152u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0))), NULL_SLOT)).Load(int3(uint2(_248, _249), 0u));
                float _20668 = _20666.x;
                float _20669 = _20666.y;
                float _20670 = _20666.z;
                precise float _20672 = (-0.0f) - _20642;
                float _20673 = mad(_20672, _20562, _20619);
                float _20674 = mad(_20554, _20617, _20613);
                precise float _20683 = _20585 - abs(heap_Texture2D_float4(_20570).Load(int3(uint2((int(_20625) > int(_20629)) ? _20625 : _20629, (int(_20604) > int(_20608)) ? _20604 : _20608), 0u)).x);
                precise float _20685 = _20585 - abs(heap_Texture2D_float4(_20570).Load(int3(uint2((int(_20634) > int(_20638)) ? _20634 : _20638, (int(_20650) > int(_20654)) ? _20650 : _20654), 0u)).x);
                precise float _20686 = 1.0f / _20683;
                precise float _20689 = 255.0f * _20668;
                precise float _20692 = 255.0f * _20669;
                precise float _20695 = 1.0f / _20685;
                precise float _20697 = 255.0f * _20670;
                precise float _20702 = _19606 * _20686;
                float _20705 = (_20595 || (_20686 == 0.0f)) ? 0.0f : _20702;
                precise float _20708 = _19606 * _20695;
                float _20711 = (_20595 || (_20695 == 0.0f)) ? 0.0f : _20708;
                precise float _20712 = (-0.0f) - ((_20621 || _19821) ? 0.0f : _20646);
                float _20713 = mad(mad(_19670, _20674, mad(_19678, _20619, _19686)), _20705, _20712);
                uint _20715 = (uint((_20669 == 0.0f) ? 0.0f : _20692) << 8u) | uint((_20668 == 0.0f) ? 0.0f : _20689);
                precise float _20716 = (-0.0f) - ((_20621 || _19753) ? 0.0f : _20643);
                float _20717 = mad(mad(_19646, _20674, mad(_19654, _20619, _19662)), _20705, _20716);
                precise float _20718 = (-0.0f) - ((_20621 || _19748) ? 0.0f : _20620);
                float _20719 = mad(mad(_19622, _20613, mad(_19630, _20673, _19638)), _20711, _20718);
                float _20720 = mad(mad(_19622, _20674, mad(_19630, _20619, _19638)), _20705, _20718);
                float _20721 = mad(mad(_19670, _20613, mad(_19678, _20673, _19686)), _20711, _20712);
                float _20724 = mad(mad(_19646, _20613, mad(_19654, _20673, _19662)), _20711, _20716);
                precise float _20725 = _20719 * _20713;
                precise float _20731 = _20721 * _20717;
                precise float _20738 = (-0.0f) - (((_20719 == 0.0f) || (_20713 == 0.0f)) ? 0.0f : _20725);
                float _20739 = mad(_20721, _20720, _20738);
                precise float _20740 = _20724 * _20720;
                precise float _20746 = (-0.0f) - (((_20721 == 0.0f) || (_20717 == 0.0f)) ? 0.0f : _20731);
                float _20747 = mad(_20724, _20713, _20746);
                precise float _20749 = _20739 * _20739;
                bool _20750 = _20739 == 0.0f;
                precise float _20752 = (-0.0f) - (((_20724 == 0.0f) || (_20720 == 0.0f)) ? 0.0f : _20740);
                float _20753 = mad(_20719, _20717, _20752);
                float _20754 = mad(0.0004884005174972116947174072265625f, float(4095u & _20715), -1.0f);
                float _20755 = mad(0.0004884005174972116947174072265625f, float((((uint((_20670 == 0.0f) ? 0.0f : _20697) << 16u) | _20715) >> 12u) & 4095u), -1.0f);
                precise float _20758 = 1.0f - abs(_20754);
                precise float _20762 = _20758 - abs(_20755);
                float _20763 = rsqrt(mad(_20753, _20753, mad(_20747, _20747, _20750 ? 0.0f : _20749)));
                precise float _20764 = (-0.0f) - _20762;
                float _20770 = clamp(((asuint(_20764) & 2147483647u) == 0u) ? _20764 : max(_20764, _20764), 0.0f, 1.0f);
                precise float _20771 = (-0.0f) - _20770;
                float _20774 = asfloat((_20601 != _20615) ? 3212836864u : 1065353216u);
                precise float _20775 = _20763 * _20774;
                float _20779 = ((_20763 == 0.0f) || (_20774 == 0.0f)) ? 0.0f : _20775;
                precise float _20780 = ((0.0f <= _20755) ? _20771 : _20770) + _20755;
                precise float _20782 = _20779 * _20739;
                bool _20783 = _20779 == 0.0f;
                float _20785 = (_20783 || _20750) ? 0.0f : _20782;
                precise float _20786 = _20779 * _20747;
                float _20789 = (_20783 || (_20747 == 0.0f)) ? 0.0f : _20786;
                precise float _20791 = _20779 * _20753;
                float _20794 = (_20783 || (_20753 == 0.0f)) ? 0.0f : _20791;
                precise float _20795 = ((0.0f <= _20754) ? _20771 : _20770) + _20754;
                precise float _20796 = _20780 * _20780;
                bool _20797 = _20780 == 0.0f;
                precise float _20799 = _20785 * _20785;
                bool _20800 = _20785 == 0.0f;
                precise float _20802 = 1.0f - _20666.w;
                uint _20803 = asuint(_20802);
                float _20808 = rsqrt(mad(_20762, _20762, mad(_20795, _20795, _20797 ? 0.0f : _20796)));
                float _20809 = rsqrt(mad(_20794, _20794, mad(_20789, _20789, _20800 ? 0.0f : _20799)));
                precise float _20812 = _20780 * _20808;
                bool _20813 = _20808 == 0.0f;
                float _20815 = (_20797 || _20813) ? 0.0f : _20812;
                uint _20816 = asuint(_20815);
                precise float _20817 = _20808 * _20762;
                float _20820 = (_20813 || (_20762 == 0.0f)) ? 0.0f : _20817;
                uint _20821 = asuint(_20820);
                precise float _20822 = _20795 * _20808;
                precise float _20827 = _20789 * _20809;
                bool _20829 = _20809 == 0.0f;
                precise float _20832 = _20785 * _20809;
                float _20834 = (_20800 || _20829) ? 0.0f : _20832;
                precise float _20835 = _20794 * _20809;
                uint _21725;
                uint _21726;
                uint _21727;
                uint _21728;
                uint _21729;
                uint _21730;
                uint _21731;
                uint _21732;
                if (0u == (128u & _20515))
                {
                    uint _20852 = 9216u & _20515;
                    float4 _20853 = heap_Texture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((min((((_164 + 1856u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0))), NULL_SLOT)).Load(int3(uint2(_248, _249), 0u));
                    float _20855 = _20853.x;
                    uint _20856 = asuint(_20855);
                    float _20857 = _20853.y;
                    float _20858 = _20853.z;
                    uint _20859 = asuint(_20858);
                    float _20860 = _20853.w;
                    uint _20861 = asuint(_20860);
                    bool _20862 = 0u == _20852;
                    uint _21051;
                    uint _21052;
                    uint _21053;
                    uint _21054;
                    uint _21055;
                    uint _21056;
                    if (_20862)
                    {
                        uint _20863 = 5u & _20515;
                        uint _40060;
                        uint _40062;
                        uint _40064;
                        uint _40066;
                        uint _40068;
                        uint _40070;
                        if (5u != _20863)
                        {
                            uint _20865 = 32769u & _20515;
                            uint _20867 = 4097u & _20515;
                            bool _20868 = 32769u != _20865;
                            bool _20869 = 3u != (3u & _20515);
                            bool _20870 = 4097u != _20867;
                            uint _40059;
                            uint _40061;
                            uint _40063;
                            uint _40065;
                            uint _40067;
                            uint _40069;
                            if (_20868 ? (_20869 ? (!_20870) : true) : true)
                            {
                                _40059 = _20865;
                                _40061 = _20515;
                                _40063 = 0u;
                                _40065 = _20867;
                                _40067 = _19730;
                                _40069 = 0u;
                            }
                            else
                            {
                                uint _20874 = 12u & _20515;
                                bool _20875 = 12u == _20874;
                                uint _20946;
                                uint _20947;
                                uint _20948;
                                if (_20875)
                                {
                                    uint _20939;
                                    if (1u == (1u & (_20515 >> 5u)))
                                    {
                                        precise float _20879 = 255.0f * _20858;
                                        precise float _20882 = 255.0f * _20860;
                                        bool _20889 = 32767u < ((uint((_20860 == 0.0f) ? 0.0f : _20882) << 8u) + uint((_20858 == 0.0f) ? 0.0f : _20879));
                                        uint _20914;
                                        if (_20889)
                                        {
                                            uint _20894 = asuint(asfloat(table_lists.Load<uint>((_19556 >> 2u) * 4 + 0)));
                                            uint _20895 = min(_20894, NULL_SLOT);
                                            uint _20904 = asuint(asfloat(view_shifts.Load<uint>((min((min(_20894, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                                            uint _20905 = 1504u + _20904;
                                            _20914 = asuint(asfloat(heap_ByteAddressBuffer(_20895).Load<uint>((min(((_20905 < _20904) ? 1504u : _20905), 2147483584u) >> 2u) * 4 + 0)));
                                        }
                                        else
                                        {
                                            _20914 = 0u;
                                        }
                                        uint _40082;
                                        if (_20889)
                                        {
                                            _40082 = _20914;
                                        }
                                        else
                                        {
                                            uint _20919 = asuint(asfloat(table_lists.Load<uint>((_19556 >> 2u) * 4 + 0)));
                                            uint _20920 = min(_20919, NULL_SLOT);
                                            uint _20929 = asuint(asfloat(view_shifts.Load<uint>((min((min(_20919, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                                            uint _20930 = 1508u + _20929;
                                            _40082 = asuint(asfloat(heap_ByteAddressBuffer(_20920).Load<uint>((min(((_20930 < _20929) ? 1508u : _20930), 2147483584u) >> 2u) * 4 + 0)));
                                        }
                                        _20939 = _40082;
                                    }
                                    else
                                    {
                                        _20939 = 0u;
                                    }
                                    uint _20940 = 16u | _20515;
                                    _20946 = (_20868 && (_20869 && (_20870 && (0.0f < _20374)))) ? _20940 : _20515;
                                    _20947 = _20940;
                                    _20948 = _20939;
                                }
                                else
                                {
                                    _20946 = _20874;
                                    _20947 = _19730;
                                    _20948 = 0u;
                                }
                                uint _21040;
                                uint _21041;
                                uint _21042;
                                uint _21043;
                                uint _21044;
                                if (_20875)
                                {
                                    _21040 = _20946;
                                    _21041 = _20867;
                                    _21042 = _20947;
                                    _21043 = _20375;
                                    _21044 = _20948;
                                }
                                else
                                {
                                    uint _20949 = 10u & _20515;
                                    bool _20950 = 10u == _20949;
                                    uint _20951 = 16u | _20515;
                                    uint _20952 = _20950 ? _20951 : _20947;
                                    bool _20953 = 0.0f < _20374;
                                    uint _40071;
                                    uint _40072;
                                    uint _40073;
                                    uint _40074;
                                    if (_20950)
                                    {
                                        _40071 = _20950 ? ((_20868 && (_20869 && (_20870 && (_20950 && _20953)))) ? _20952 : _20515) : _20949;
                                        _40072 = _20867;
                                        _40073 = _20952;
                                        _40074 = _20375;
                                    }
                                    else
                                    {
                                        uint _20960 = 32832u & _20515;
                                        uint _21034;
                                        uint _21035;
                                        uint _21036;
                                        if (32832u != _20960)
                                        {
                                            uint _20962 = 4096u & _20515;
                                            bool _20963 = 0u == _20962;
                                            uint _21006;
                                            uint _21007;
                                            uint _21008;
                                            if (_20963)
                                            {
                                                uint _20964 = 16u & _20515;
                                                bool _20965 = 0u == _20964;
                                                uint _20979;
                                                uint _20980;
                                                uint _20981;
                                                if (_20965)
                                                {
                                                    uint _20966 = 16897u & _20515;
                                                    bool _20967 = 0u == _20966;
                                                    bool _20974 = _20868 && (_20869 && (_20870 && (_20967 && ((0u != _20515) && _20953))));
                                                    _20979 = _20967 ? (_20974 ? _20375 : 0u) : 0u;
                                                    _20980 = _20967 ? (_20974 ? (_20967 ? _20951 : _20515) : _20515) : _20515;
                                                    _20981 = _20966;
                                                }
                                                else
                                                {
                                                    _20979 = _20964;
                                                    _20980 = _20960;
                                                    _20981 = _20867;
                                                }
                                                uint _40079;
                                                uint _40080;
                                                uint _40081;
                                                if (_20965)
                                                {
                                                    _40079 = _20979;
                                                    _40080 = _20980;
                                                    _40081 = _20981;
                                                }
                                                else
                                                {
                                                    bool _20982 = 27u == _20474;
                                                    precise float _20983 = 255.0f * _20374;
                                                    float _20998 = asfloat(_20982 ? asuint(float((_20982 ? (((_20982 ? uint(asfloat(_20982 ? asuint((_20374 == 0.0f) ? 0.0f : _20983) : _20979)) : _20979) >> 4u) & 15u) : _20979) & 255u)) : _20979);
                                                    precise float _20999 = 0.066666670143604278564453125f * _20998;
                                                    _40079 = _20982 ? asuint((_20998 == 0.0f) ? 0.0f : _20999) : _20375;
                                                    _40080 = _20515;
                                                    _40081 = _20981;
                                                }
                                                _21006 = _40079;
                                                _21007 = _40080;
                                                _21008 = _40081;
                                            }
                                            else
                                            {
                                                _21006 = _20962;
                                                _21007 = _20960;
                                                _21008 = _20867;
                                            }
                                            uint _40076;
                                            uint _40077;
                                            uint _40078;
                                            if (_20963)
                                            {
                                                _40076 = _21006;
                                                _40077 = _21007;
                                                _40078 = _21008;
                                            }
                                            else
                                            {
                                                bool _21010 = 131088u == (131088u & _20515);
                                                precise float _21011 = 255.0f * _20374;
                                                float _21026 = asfloat(_21010 ? asuint(float((_21010 ? (((_21010 ? uint(asfloat(_21010 ? asuint((_20374 == 0.0f) ? 0.0f : _21011) : 0u)) : 0u) >> 4u) & 15u) : 0u) & 255u)) : 0u);
                                                precise float _21027 = 0.066666670143604278564453125f * _21026;
                                                _40076 = _21010 ? asuint((_21026 == 0.0f) ? 0.0f : _21027) : 0u;
                                                _40077 = _20515;
                                                _40078 = _21008;
                                            }
                                            _21034 = _40076;
                                            _21035 = _40077;
                                            _21036 = _40078;
                                        }
                                        else
                                        {
                                            _21034 = 0u;
                                            _21035 = _20515;
                                            _21036 = _20867;
                                        }
                                        _40071 = _21035;
                                        _40072 = _21036;
                                        _40073 = _20952;
                                        _40074 = _21034;
                                    }
                                    _21040 = _40071;
                                    _21041 = _40072;
                                    _21042 = _40073;
                                    _21043 = _40074;
                                    _21044 = 0u;
                                }
                                _40059 = _21040;
                                _40061 = _21040;
                                _40063 = _21043;
                                _40065 = _21041;
                                _40067 = _21042;
                                _40069 = _21044;
                            }
                            _40060 = _40059;
                            _40062 = _40061;
                            _40064 = _40063;
                            _40066 = _40065;
                            _40068 = _40067;
                            _40070 = _40069;
                        }
                        else
                        {
                            _40060 = _20863;
                            _40062 = _20515;
                            _40064 = 0u;
                            _40066 = _20373;
                            _40068 = _19730;
                            _40070 = 0u;
                        }
                        _21051 = _40060;
                        _21052 = _40062;
                        _21053 = _40064;
                        _21054 = _40066;
                        _21055 = _40068;
                        _21056 = _40070;
                    }
                    else
                    {
                        _21051 = asuint(((_20795 == 0.0f) || _20813) ? 0.0f : _20822);
                        _21052 = _20515;
                        _21053 = asuint(_20368.y);
                        _21054 = _20373;
                        _21055 = _19730;
                        _21056 = _20852;
                    }
                    uint _40006;
                    uint _40008;
                    uint _40010;
                    uint _40012;
                    uint _40014;
                    uint _40016;
                    uint _40018;
                    uint _40020;
                    if (_20862)
                    {
                        _40006 = _21052;
                        _40008 = _20856;
                        _40010 = _20859;
                        _40012 = _21053;
                        _40014 = _21056;
                        _40016 = _19840;
                        _40018 = _19844;
                        _40020 = _19849;
                    }
                    else
                    {
                        uint _21070 = uint(mad(_20538, _251, _250));
                        uint _21077 = asuint(heap_Buffer_float4(min(asuint(asfloat(table_lists.Load<uint>((min((((_164 + 160u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0))), NULL_SLOT)).Load(min((_21070 >> 5u), 134217727u)).x);
                        uint _21078 = 8192u & _21052;
                        uint _21079 = (1u << (_21070 & 31u)) & _21077;
                        bool _21080 = 0u != _21079;
                        bool _21081 = 0u == _21078;
                        uint _21590;
                        uint _21591;
                        uint _21592;
                        uint _21593;
                        uint _21594;
                        uint _21595;
                        uint _21596;
                        uint _21597;
                        uint _21598;
                        uint _21599;
                        uint _21600;
                        uint _21601;
                        uint _21602;
                        if (_21081)
                        {
                            uint _40034;
                            uint _40035;
                            uint _40037;
                            uint _40038;
                            uint _40039;
                            uint _40040;
                            uint _40041;
                            uint _40042;
                            uint _40043;
                            uint _40044;
                            uint _40045;
                            uint _40046;
                            if (1u == (1u & (_21052 >> 10u)))
                            {
                                uint _21089 = asuint(asfloat(table_lists.Load<uint>((_19556 >> 2u) * 4 + 0)));
                                uint _21090 = min(_21089, NULL_SLOT);
                                uint _21099 = asuint(asfloat(view_shifts.Load<uint>((min((min(_21089, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                                float _21100 = asfloat(_21055);
                                precise float _21101 = 255.0f * _21100;
                                precise float _21104 = 255.0f * _20857;
                                precise float _21108 = 255.0f * _20855;
                                uint _21111 = uint((_20857 == 0.0f) ? 0.0f : _21104);
                                uint _21117 = ((_21111 << 8u) & 1792u) | uint((_20855 == 0.0f) ? 0.0f : _21108);
                                uint _21119 = 1500u + _21099;
                                uint _21129 = (0u == (8u & _21111)) ? _20859 : 0u;
                                bool _21130 = 2047u != _21117;
                                uint _21374;
                                uint _21375;
                                uint _21376;
                                uint _21377;
                                uint _21378;
                                uint _21379;
                                uint _21380;
                                uint _21381;
                                uint _21382;
                                uint _21383;
                                uint _21384;
                                uint _21385;
                                if (_21130)
                                {
                                    uint _21139 = asuint(asfloat(table_lists.Load<uint>((min((((_164 + 480u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                                    uint _21140 = min(_21139, NULL_SLOT);
                                    uint _21149 = asuint(asfloat(view_shifts.Load<uint>((min((min(_21139, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                                    uint _21150 = _21117 * 32u;
                                    uint _21151 = _21150 + _21149;
                                    uint _21155 = min(((_21151 < _21149) ? _21150 : _21151), 2147483584u) >> 2u;
                                    float3 _21165 = asfloat(uint3(heap_ByteAddressBuffer(_21140).Load<uint>(_21155 * 4 + 0), heap_ByteAddressBuffer(_21140).Load<uint>((_21155 + 1u) * 4 + 0), heap_ByteAddressBuffer(_21140).Load<uint>((_21155 + 2u) * 4 + 0)));
                                    float _21166 = _21165.x;
                                    float _21167 = _21165.y;
                                    float _21168 = _21165.z;
                                    uint _21169 = _21150 + 12u;
                                    uint _21170 = _21169 + _21149;
                                    uint _21174 = min(((_21170 < _21149) ? _21169 : _21170), 2147483584u) >> 2u;
                                    float3 _21184 = asfloat(uint3(heap_ByteAddressBuffer(_21140).Load<uint>(_21174 * 4 + 0), heap_ByteAddressBuffer(_21140).Load<uint>((_21174 + 1u) * 4 + 0), heap_ByteAddressBuffer(_21140).Load<uint>((_21174 + 2u) * 4 + 0)));
                                    float _21185 = _21184.x;
                                    uint _21186 = asuint(_21185);
                                    float _21187 = _21184.y;
                                    uint _21188 = asuint(_21187);
                                    float _21189 = _21184.z;
                                    uint _21190 = asuint(_21189);
                                    precise float _21191 = _21167 * _21187;
                                    bool _21192 = _21167 == 0.0f;
                                    bool _21193 = _21187 == 0.0f;
                                    precise float _21198 = (-0.0f) - mad(_21168, _21189, mad(_21166, _21185, (_21192 || _21193) ? 0.0f : _21191));
                                    float _21199 = mad(_21187, _21198, _21167);
                                    float _21200 = mad(_21185, _21198, _21166);
                                    float _21201 = mad(_21189, _21198, _21168);
                                    precise float _21202 = _21199 * _21199;
                                    bool _21203 = _21199 == 0.0f;
                                    float _21207 = rsqrt(mad(_21201, _21201, mad(_21200, _21200, _21203 ? 0.0f : _21202)));
                                    precise float _21208 = _21199 * _21207;
                                    bool _21209 = _21207 == 0.0f;
                                    float _21211 = (_21203 || _21209) ? 0.0f : _21208;
                                    uint _21212 = asuint(_21211);
                                    precise float _21213 = _21201 * _21207;
                                    float _21216 = ((_21201 == 0.0f) || _21209) ? 0.0f : _21213;
                                    uint _21217 = asuint(_21216);
                                    precise float _21218 = _21189 * _21166;
                                    precise float _21223 = _21200 * _21207;
                                    float _21226 = ((_21200 == 0.0f) || _21209) ? 0.0f : _21223;
                                    uint _21227 = asuint(_21226);
                                    precise float _21228 = _21187 * _21168;
                                    precise float _21232 = (-0.0f) - (((_21189 == 0.0f) || (_21166 == 0.0f)) ? 0.0f : _21218);
                                    float _21233 = mad(_21185, _21168, _21232);
                                    precise float _21234 = (-0.0f) - ((_21193 || (_21168 == 0.0f)) ? 0.0f : _21228);
                                    float _21235 = mad(_21189, _21167, _21234);
                                    precise float _21236 = _21185 * _21167;
                                    precise float _21240 = _21233 * _21233;
                                    bool _21241 = _21233 == 0.0f;
                                    precise float _21243 = (-0.0f) - (((_21185 == 0.0f) || _21192) ? 0.0f : _21236);
                                    float _21244 = mad(_21187, _21166, _21243);
                                    float _21247 = rsqrt(mad(_21244, _21244, mad(_21235, _21235, _21241 ? 0.0f : _21240)));
                                    precise float _21248 = _21235 * _21247;
                                    bool _21250 = _21247 == 0.0f;
                                    float _21252 = ((_21235 == 0.0f) || _21250) ? 0.0f : _21248;
                                    uint _21253 = asuint(_21252);
                                    precise float _21254 = _21233 * _21247;
                                    float _21256 = (_21241 || _21250) ? 0.0f : _21254;
                                    uint _21257 = asuint(_21256);
                                    precise float _21258 = _21244 * _21247;
                                    float _21261 = ((_21244 == 0.0f) || _21250) ? 0.0f : _21258;
                                    uint _21262 = asuint(_21261);
                                    uint _40047;
                                    uint _40048;
                                    uint _40049;
                                    uint _40050;
                                    uint _40051;
                                    uint _40052;
                                    uint _40053;
                                    uint _40054;
                                    uint _40055;
                                    uint _40056;
                                    uint _40057;
                                    uint _40058;
                                    if (1.0f > _20858)
                                    {
                                        uint _21272 = asuint(asfloat(table_lists.Load<uint>((min((((_164 + 2112u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                                        bool _21274 = (_21272 >> 31u) != 0u;
                                        uint _21278 = min((_21274 ? HEAP_VIEW_SLOT : _21272), NULL_SLOT);
                                        uint _21282 = min(((_21274 ? (_21272 << 4u) : 0u) + 48u), 2147483584u) >> 2u;
                                        float4 _21290 = asfloat(uint4(_189, _189, heap_ByteAddressBuffer(_21278).Load<uint>((_21282 + 2u) * 4 + 0), heap_ByteAddressBuffer(_21278).Load<uint>((_21282 + 3u) * 4 + 0)));
                                        float _21291 = _21290.z;
                                        float _21292 = _21290.w;
                                        precise float _21305 = 1.0f - _20858;
                                        float _21306 = asfloat(_21053);
                                        precise float _21307 = _21292 * _21306;
                                        bool _21308 = _21292 == 0.0f;
                                        float _21312 = asfloat(_21054);
                                        precise float _21313 = _21292 * _21312;
                                        float4 _21319 = heap_Texture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((min((((_164 + 704u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0))), NULL_SLOT)).SampleLevel(_63, float2((_21308 || (_21306 == 0.0f)) ? 0.0f : _21307, (_21308 || (_21312 == 0.0f)) ? 0.0f : _21313), 0.0f);
                                        float _21323 = mad(_21319.y, 2.0f, -1.0f);
                                        float _21324 = mad(_21319.x, 2.0f, -1.0f);
                                        precise float _21325 = _21291 * _21323;
                                        bool _21326 = _21291 == 0.0f;
                                        float _21329 = (_21326 || (_21323 == 0.0f)) ? 0.0f : _21325;
                                        precise float _21330 = _21291 * _21324;
                                        float _21333 = (_21326 || (_21324 == 0.0f)) ? 0.0f : _21330;
                                        precise float _21334 = _21329 * _21256;
                                        bool _21335 = _21329 == 0.0f;
                                        precise float _21339 = _21329 * _21252;
                                        precise float _21343 = _21329 * _21261;
                                        float _21350 = mad(mad(_21333, _21211, (_21335 || (_21256 == 0.0f)) ? 0.0f : _21334), _21305, _19843);
                                        float _21351 = mad(mad(_21333, _21226, (_21335 || (_21252 == 0.0f)) ? 0.0f : _21339), _21305, _19839);
                                        float _21352 = mad(mad(_21333, _21216, (_21335 || (_21261 == 0.0f)) ? 0.0f : _21343), _21305, _19848);
                                        precise float _21353 = _21350 * _21350;
                                        bool _21354 = _21350 == 0.0f;
                                        float _21358 = rsqrt(mad(_21352, _21352, mad(_21351, _21351, _21354 ? 0.0f : _21353)));
                                        precise float _21359 = _21350 * _21358;
                                        bool _21360 = _21358 == 0.0f;
                                        precise float _21364 = _21351 * _21358;
                                        precise float _21369 = _21352 * _21358;
                                        _40047 = _21227;
                                        _40048 = _21217;
                                        _40049 = _21186;
                                        _40050 = _21188;
                                        _40051 = _21190;
                                        _40052 = asuint(((_21351 == 0.0f) || _21360) ? 0.0f : _21364);
                                        _40053 = asuint((_21354 || _21360) ? 0.0f : _21359);
                                        _40054 = asuint(((_21352 == 0.0f) || _21360) ? 0.0f : _21369);
                                        _40055 = _21212;
                                        _40056 = _21253;
                                        _40057 = _21262;
                                        _40058 = _21257;
                                    }
                                    else
                                    {
                                        _40047 = _21227;
                                        _40048 = _21217;
                                        _40049 = _21186;
                                        _40050 = _21188;
                                        _40051 = _21190;
                                        _40052 = _19840;
                                        _40053 = _19844;
                                        _40054 = _19849;
                                        _40055 = _21212;
                                        _40056 = _21253;
                                        _40057 = _21262;
                                        _40058 = _21257;
                                    }
                                    _21374 = _40047;
                                    _21375 = _40048;
                                    _21376 = _40049;
                                    _21377 = _40050;
                                    _21378 = _40051;
                                    _21379 = _40052;
                                    _21380 = _40053;
                                    _21381 = _40054;
                                    _21382 = _40055;
                                    _21383 = _40056;
                                    _21384 = _40057;
                                    _21385 = _40058;
                                }
                                else
                                {
                                    _21374 = 1065353216u;
                                    _21375 = 0u;
                                    _21376 = 0u;
                                    _21377 = 0u;
                                    _21378 = 1065353216u;
                                    _21379 = _19840;
                                    _21380 = _19844;
                                    _21381 = _19849;
                                    _21382 = 0u;
                                    _21383 = 0u;
                                    _21384 = 0u;
                                    _21385 = 1065353216u;
                                }
                                float _21386 = asfloat(_21380);
                                precise float _21387 = _20815 - _21386;
                                float _21389 = asfloat(_21379);
                                precise float _21390 = asfloat(_21051) - _21389;
                                float _21391 = asfloat(_21381);
                                precise float _21392 = _20820 - _21391;
                                float _21393 = asfloat(_21129);
                                float _21395 = mad(_21387, _20802, _21386);
                                float _21396 = mad(_21390, _20802, _21389);
                                float _21397 = mad(_21392, _20802, _21391);
                                precise float _21398 = _21395 * _21395;
                                bool _21399 = _21395 == 0.0f;
                                float _21403 = rsqrt(mad(_21397, _21397, mad(_21396, _21396, _21399 ? 0.0f : _21398)));
                                precise float _21404 = _21403 * _21396;
                                bool _21405 = _21403 == 0.0f;
                                precise float _21410 = _21403 * _21395;
                                precise float _21414 = _21403 * _21397;
                                uint _21573;
                                uint _21574;
                                uint _21575;
                                uint _21576;
                                uint _21577;
                                if ((0.01960784383118152618408203125f < _21393) ? (!_21130) : true)
                                {
                                    _21573 = _21129;
                                    _21574 = 1u | _21052;
                                    _21575 = _19840;
                                    _21576 = _19844;
                                    _21577 = _19849;
                                }
                                else
                                {
                                    float _21423 = mad(asfloat(_21054), 2.0f, -1.0f);
                                    float _21425 = mad(asfloat(_21053), 2.0f, -1.0f);
                                    uint _21434 = asuint(asfloat(table_lists.Load<uint>((min((((_164 + 2112u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                                    bool _21436 = (_21434 >> 31u) != 0u;
                                    uint _21440 = min((_21436 ? HEAP_VIEW_SLOT : _21434), NULL_SLOT);
                                    uint _21444 = min(((_21436 ? (_21434 << 4u) : 0u) + 80u), 2147483584u) >> 2u;
                                    float3 _21454 = asfloat(uint3(heap_ByteAddressBuffer(_21440).Load<uint>(_21444 * 4 + 0), heap_ByteAddressBuffer(_21440).Load<uint>((_21444 + 1u) * 4 + 0), heap_ByteAddressBuffer(_21440).Load<uint>((_21444 + 2u) * 4 + 0)));
                                    float _21455 = _21454.x;
                                    float _21456 = _21454.y;
                                    float _21457 = _21454.z;
                                    precise float _21458 = _21423 * _21423;
                                    float _21461 = asfloat(_21382);
                                    precise float _21462 = _21461 * _21425;
                                    bool _21464 = _21425 == 0.0f;
                                    float _21467 = asfloat(_21374);
                                    precise float _21468 = _21467 * _21425;
                                    float _21474 = mad(asfloat(_21385), _21423, ((_21461 == 0.0f) || _21464) ? 0.0f : _21462);
                                    float _21475 = asfloat(_21375);
                                    precise float _21476 = _21475 * _21425;
                                    float _21481 = mad(asfloat(_21383), _21423, ((_21467 == 0.0f) || _21464) ? 0.0f : _21468);
                                    float _21482 = sqrt(mad(_21425, _21425, (_21423 == 0.0f) ? 0.0f : _21458));
                                    precise float _21483 = _21474 * _21474;
                                    float _21487 = mad(asfloat(_21384), _21423, ((_21475 == 0.0f) || _21464) ? 0.0f : _21476);
                                    precise float _21489 = _21455 * _21482;
                                    float _21496 = log2(clamp(((_21455 == 0.0f) || (_21482 == 0.0f)) ? 0.0f : _21489, 0.0f, 1.0f));
                                    float _21497 = rsqrt(mad(_21487, _21487, mad(_21481, _21481, (_21474 == 0.0f) ? 0.0f : _21483)));
                                    precise float _21498 = _21457 * _21496;
                                    precise float _21503 = (-0.0f) - _21474;
                                    float _21504 = asfloat(_21377);
                                    precise float _21505 = (-0.0f) - _21504;
                                    float _21506 = mad(_21503, _21497, _21505);
                                    precise float _21508 = (-0.0f) - _21481;
                                    float _21509 = asfloat(_21376);
                                    precise float _21510 = (-0.0f) - _21509;
                                    float _21511 = mad(_21508, _21497, _21510);
                                    precise float _21512 = (-0.0f) - _21487;
                                    float _21513 = asfloat(_21378);
                                    precise float _21514 = (-0.0f) - _21513;
                                    float _21515 = mad(_21512, _21497, _21514);
                                    precise float _21516 = _21456 * _21506;
                                    bool _21517 = _21456 == 0.0f;
                                    precise float _21522 = _21456 * _21511;
                                    precise float _21527 = _21456 * _21515;
                                    precise float _21532 = (-0.0f) - exp2(((_21457 == 0.0f) || (_21496 == 0.0f)) ? 0.0f : _21498);
                                    float _21533 = mad(_21532, (_21517 || (_21506 == 0.0f)) ? 0.0f : _21516, mad(_21456, _21506, _21504));
                                    float _21534 = mad(_21532, (_21517 || (_21511 == 0.0f)) ? 0.0f : _21522, mad(_21456, _21511, _21509));
                                    float _21535 = mad(_21532, (_21517 || (_21515 == 0.0f)) ? 0.0f : _21527, mad(_21456, _21515, _21513));
                                    precise float _21536 = _21533 * _21533;
                                    float _21541 = rsqrt(mad(_21535, _21535, mad(_21534, _21534, (_21533 == 0.0f) ? 0.0f : _21536)));
                                    precise float _21542 = (-0.0f) - _19843;
                                    precise float _21544 = (-0.0f) - _19839;
                                    float _21546 = mad(mad(_21533, _21541, _21542), _21393, _19843);
                                    float _21548 = mad(mad(_21534, _21541, _21544), _21393, _19839);
                                    precise float _21549 = _21546 * _21546;
                                    bool _21550 = _21546 == 0.0f;
                                    float _21552 = mad(mad(_21535, _21541, _19871), _21393, _19848);
                                    float _21555 = rsqrt(mad(_21552, _21552, mad(_21548, _21548, _21550 ? 0.0f : _21549)));
                                    precise float _21558 = _21548 * _21555;
                                    bool _21560 = _21555 == 0.0f;
                                    precise float _21564 = _21546 * _21555;
                                    precise float _21568 = _21552 * _21555;
                                    _21573 = asuint(_21555);
                                    _21574 = 2053u | _21052;
                                    _21575 = asuint(((_21548 == 0.0f) || _21560) ? 0.0f : _21558);
                                    _21576 = asuint((_21550 || _21560) ? 0.0f : _21564);
                                    _21577 = asuint(((_21552 == 0.0f) || _21560) ? 0.0f : _21568);
                                }
                                _40034 = asuint((_21405 || (_21396 == 0.0f)) ? 0.0f : _21404);
                                _40035 = _21574;
                                _40037 = _21573;
                                _40038 = _21574;
                                _40039 = (uint((_21100 == 0.0f) ? 0.0f : _21101) >> 6u) & 1u;
                                _40040 = _20803;
                                _40041 = asuint(asfloat(heap_ByteAddressBuffer(_21090).Load<uint>((min(((_21119 < _21099) ? 1500u : _21119), 2147483584u) >> 2u) * 4 + 0)));
                                _40042 = asuint((_21405 || _21399) ? 0.0f : _21410);
                                _40043 = asuint((_21405 || (_21397 == 0.0f)) ? 0.0f : _21414);
                                _40044 = _21575;
                                _40045 = _21576;
                                _40046 = _21577;
                            }
                            else
                            {
                                _40034 = _21051;
                                _40035 = _21052;
                                _40037 = _21055;
                                _40038 = _20859;
                                _40039 = 0u;
                                _40040 = 0u;
                                _40041 = 0u;
                                _40042 = _20816;
                                _40043 = _20821;
                                _40044 = _19840;
                                _40045 = _19844;
                                _40046 = _19849;
                            }
                            _21590 = _40034;
                            _21591 = _40035;
                            _21592 = 0u;
                            _21593 = _40037;
                            _21594 = _40038;
                            _21595 = _40039;
                            _21596 = _40040;
                            _21597 = _40041;
                            _21598 = _40042;
                            _21599 = _40043;
                            _21600 = _40044;
                            _21601 = _40045;
                            _21602 = _40046;
                        }
                        else
                        {
                            _21590 = _21051;
                            _21591 = _21052;
                            _21592 = _21053;
                            _21593 = _21055;
                            _21594 = _20859;
                            _21595 = _21078;
                            _21596 = _21077;
                            _21597 = _21056;
                            _21598 = _20816;
                            _21599 = _20821;
                            _21600 = _19840;
                            _21601 = _19844;
                            _21602 = _19849;
                        }
                        uint _21664;
                        uint _21665;
                        uint _21666;
                        uint _21667;
                        uint _21668;
                        uint _21669;
                        uint _21670;
                        uint _21671;
                        uint _21672;
                        uint _21673;
                        uint _21674;
                        uint _21675;
                        uint _21676;
                        if (_21081)
                        {
                            _21664 = _21590;
                            _21665 = _21591;
                            _21666 = _21592;
                            _21667 = _20856;
                            _21668 = _21594;
                            _21669 = _21595;
                            _21670 = _21596;
                            _21671 = _21597;
                            _21672 = _21598;
                            _21673 = _21599;
                            _21674 = _21600;
                            _21675 = _21601;
                            _21676 = _21602;
                        }
                        else
                        {
                            precise float _21603 = 255.0f * _20855;
                            uint _21606 = 16u | _21591;
                            uint _21607 = uint((_20855 == 0.0f) ? 0.0f : _21603);
                            uint _21609 = 127u & _21607;
                            uint _21611 = (_21607 & 128u) | _21079;
                            bool _21612 = 0u != _21611;
                            float _21613 = asfloat(_21593);
                            precise float _21614 = 255.0f * _21613;
                            uint _21624 = _21612 ? (((_21612 ? uint(asfloat(_21612 ? asuint((_21613 == 0.0f) ? 0.0f : _21614) : _21611)) : _21611) >> 6u) & 1u) : 0u;
                            uint _40021;
                            uint _40022;
                            uint _40023;
                            uint _40024;
                            uint _40025;
                            uint _40026;
                            uint _40027;
                            uint _40028;
                            uint _40029;
                            uint _40030;
                            uint _40031;
                            uint _40032;
                            uint _40033;
                            if (_21080)
                            {
                                precise float _21626 = asfloat(_21598) - _19843;
                                precise float _21628 = asfloat(_21590) - _19839;
                                float _21629 = asfloat(_21080 ? _20803 : 0u);
                                float _21630 = mad(_21629, _21626, _19843);
                                precise float _21632 = asfloat(_21599) - _19848;
                                float _21633 = mad(_21629, _21628, _19839);
                                precise float _21635 = _21630 * _21630;
                                bool _21636 = _21630 == 0.0f;
                                float _21638 = mad(_21629, _21632, _19848);
                                float _21640 = mad(_21638, _21638, mad(_21633, _21633, _21636 ? 0.0f : _21635));
                                float _21642 = rsqrt(_21640);
                                precise float _21643 = _21642 * _21633;
                                bool _21644 = _21642 == 0.0f;
                                precise float _21649 = _21642 * _21630;
                                precise float _21653 = _21642 * _21638;
                                _40021 = asuint((_21644 || (_21633 == 0.0f)) ? 0.0f : _21643);
                                _40022 = _21606;
                                _40023 = _20861;
                                _40024 = asuint(_21640);
                                _40025 = asuint(_21633);
                                _40026 = _21624;
                                _40027 = _20803;
                                _40028 = _21609;
                                _40029 = asuint((_21644 || _21636) ? 0.0f : _21649);
                                _40030 = asuint((_21644 || (_21638 == 0.0f)) ? 0.0f : _21653);
                                _40031 = _19840;
                                _40032 = _19844;
                                _40033 = _19849;
                            }
                            else
                            {
                                _40021 = _21590;
                                _40022 = _21606;
                                _40023 = _20861;
                                _40024 = _20856;
                                _40025 = _21594;
                                _40026 = _21624;
                                _40027 = 0u;
                                _40028 = _21609;
                                _40029 = _21598;
                                _40030 = _21599;
                                _40031 = _19840;
                                _40032 = _19844;
                                _40033 = _19849;
                            }
                            _21664 = _40021;
                            _21665 = _40022;
                            _21666 = _40023;
                            _21667 = _40024;
                            _21668 = _40025;
                            _21669 = _40026;
                            _21670 = _40027;
                            _21671 = _40028;
                            _21672 = _40029;
                            _21673 = _40030;
                            _21674 = _40031;
                            _21675 = _40032;
                            _21676 = _40033;
                        }
                        uint _40005;
                        uint _40007;
                        uint _40009;
                        uint _40011;
                        uint _40013;
                        uint _40015;
                        uint _40017;
                        uint _40019;
                        if ((0u != _21669) ? (!(0u != ((_21665 & 1024u) | _21079))) : true)
                        {
                            _40005 = _21665;
                            _40007 = _21667;
                            _40009 = _21668;
                            _40011 = _21666;
                            _40013 = _21671;
                            _40015 = _21674;
                            _40017 = _21675;
                            _40019 = _21676;
                        }
                        else
                        {
                            float _21684 = asfloat(_21675);
                            precise float _21685 = asfloat(_21672) - _21684;
                            float _21687 = asfloat(_21674);
                            precise float _21688 = asfloat(_21664) - _21687;
                            float _21690 = asfloat(_21676);
                            precise float _21691 = asfloat(_21673) - _21690;
                            float _21692 = asfloat(_21670);
                            float _21693 = mad(_21692, _21685, _21684);
                            float _21694 = mad(_21692, _21688, _21687);
                            float _21695 = mad(_21692, _21691, _21690);
                            precise float _21696 = _21693 * _21693;
                            bool _21697 = _21693 == 0.0f;
                            float _21701 = rsqrt(mad(_21695, _21695, mad(_21694, _21694, _21697 ? 0.0f : _21696)));
                            precise float _21702 = _21701 * _21694;
                            bool _21703 = _21701 == 0.0f;
                            precise float _21708 = _21701 * _21693;
                            precise float _21712 = _21701 * _21695;
                            _40005 = _21665;
                            _40007 = _21667;
                            _40009 = _21668;
                            _40011 = _21666;
                            _40013 = _21671;
                            _40015 = asuint((_21703 || (_21694 == 0.0f)) ? 0.0f : _21702);
                            _40017 = asuint((_21703 || _21697) ? 0.0f : _21708);
                            _40019 = asuint((_21703 || (_21695 == 0.0f)) ? 0.0f : _21712);
                        }
                        _40006 = _40005;
                        _40008 = _40007;
                        _40010 = _40009;
                        _40012 = _40011;
                        _40014 = _40013;
                        _40016 = _40015;
                        _40018 = _40017;
                        _40020 = _40019;
                    }
                    _21725 = _40006;
                    _21726 = _40008;
                    _21727 = _40010;
                    _21728 = _40012;
                    _21729 = _40014;
                    _21730 = _40016;
                    _21731 = _40018;
                    _21732 = _40020;
                }
                else
                {
                    _21725 = _20515;
                    _21726 = asuint(_20789);
                    _21727 = asuint(_20809);
                    _21728 = _20375;
                    _21729 = 0u;
                    _21730 = _19840;
                    _21731 = _19844;
                    _21732 = _19849;
                }
                precise float _21733 = _20139.x - _20141;
                float _21734 = mad(_21733, _20169, _20141);
                uint _21765;
                if (_20181)
                {
                    uint _21740 = asuint(asfloat(table_lists.Load<uint>((_169 >> 2u) * 4 + 0)));
                    bool _21742 = (_21740 >> 31u) != 0u;
                    uint _21746 = min((_21742 ? HEAP_VIEW_SLOT : _21740), NULL_SLOT);
                    uint _21750 = min(((_21742 ? (_21740 << 4u) : 0u) + 192u), 2147483584u) >> 2u;
                    float2 _21757 = asfloat(uint2(heap_ByteAddressBuffer(_21746).Load<uint>(_21750 * 4 + 0), heap_ByteAddressBuffer(_21746).Load<uint>((_21750 + 1u) * 4 + 0)));
                    float _21759 = _21757.y;
                    precise float _21760 = _21757.x - _21759;
                    precise float _21761 = _21759 - _21734;
                    _21765 = asuint(mad(mad(_21760, _20169, _21761), _20180, _21734));
                }
                else
                {
                    _21765 = asuint(_21734);
                }
                precise float _21766 = _20460 * _19843;
                bool _21767 = _20460 == 0.0f;
                float _21770 = asfloat(_21728);
                float _21773 = mad(_20470, _19848, mad(_20458, _19839, (_21767 || _19852) ? 0.0f : _21766));
                uint _33619;
                uint _33620;
                uint _33621;
                uint _33622;
                uint _33623;
                bool _39373;
                bool _40743;
                if (countbits(WaveActiveBallot((0.0f == _21770) ? (!(0.0f >= _21773)) : true).x) != 0u)
                {
                    float _21789 = asfloat(_21731);
                    precise float _21790 = _20834 * _21789;
                    bool _21796 = 0.0f < _21770;
                    precise float _21797 = 0.0024999999441206455230712890625f * _19746;
                    float _21804 = mad(((_20794 == 0.0f) || _20829) ? 0.0f : _20835, asfloat(_21732), mad(((_20789 == 0.0f) || _20829) ? 0.0f : _20827, asfloat(_21730), ((_20834 == 0.0f) || (_21789 == 0.0f)) ? 0.0f : _21790));
                    precise float _21805 = _21804 * _21804;
                    float _21807 = (_21804 == 0.0f) ? 0.0f : _21805;
                    uint _21811 = asuint(heap_Texture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((_292 >> 2u) * 4 + 0))), NULL_SLOT)).Load(int3(uint2(_248, _249), 0u)).y);
                    precise float _21812 = (-0.0f) - _21807;
                    float _21814 = clamp(mad(_21812, _21807, 1.0f), 0.0f, 1.0f);
                    uint _21819 = asuint(asfloat(table_lists.Load<uint>((_20395 >> 2u) * 4 + 0)));
                    bool _21821 = (_21819 >> 31u) != 0u;
                    uint _21825 = min((_21821 ? HEAP_VIEW_SLOT : _21819), NULL_SLOT);
                    uint _21829 = min(((_21821 ? (_21819 << 4u) : 0u) + 256u), 2147483584u) >> 2u;
                    float2 _21836 = asfloat(uint2(heap_ByteAddressBuffer(_21825).Load<uint>(_21829 * 4 + 0), heap_ByteAddressBuffer(_21825).Load<uint>((_21829 + 1u) * 4 + 0)));
                    float _21837 = _21836.x;
                    uint _21839 = 7u & _21811;
                    bool _21841 = 5u != _21839;
                    bool _21845 = 1u == (3u & _21811);
                    float _21846 = asfloat((_21796 && ((0u == (3104u & _21725)) && _21841)) ? 1000593162u : 981668463u);
                    float _21847 = mad((_20251 == 0.0f) ? 0.0f : _20256, _21846, _21846);
                    uint _21848 = _21845 ? 0u : asuint(_19749 ? 0.0f : _21797);
                    precise float _21849 = _21847 * _21814;
                    float _21853 = ((_21847 == 0.0f) || (_21814 == 0.0f)) ? 0.0f : _21849;
                    uint _21854 = asuint(_21853);
                    float _21862 = (((_21854 | _21848) & 2147483647u) == 0u) ? asfloat(_21854 & _21848) : max(_21853, asfloat(_21848));
                    uint _21864 = asuint(mad(_21862, _19839, _19751));
                    uint _21866 = asuint(mad(_21862, _19843, _19755));
                    uint _21868 = asuint(mad(_21862, _19848, _19823));
                    uint _21869 = _20181 ? 16u : 32u;
                    uint _21984;
                    if (_21837 <= _19746)
                    {
                        uint _21875 = asuint(asfloat(table_lists.Load<uint>((_19556 >> 2u) * 4 + 0)));
                        uint _21876 = min(_21875, NULL_SLOT);
                        uint _21885 = asuint(asfloat(view_shifts.Load<uint>((min((min(_21875, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                        uint _21886 = 1532u + _21885;
                        uint _21895 = 1536u + _21885;
                        uint _21904 = 1520u + _21885;
                        float _21915 = float(asuint(asfloat(heap_ByteAddressBuffer(_21876).Load<uint>((min(((_21886 < _21885) ? 1532u : _21886), 2147483584u) >> 2u) * 4 + 0))) + _248);
                        float _21916 = float(asuint(asfloat(heap_ByteAddressBuffer(_21876).Load<uint>((min(((_21895 < _21885) ? 1536u : _21895), 2147483584u) >> 2u) * 4 + 0))) + _249);
                        precise float _21917 = 0.3333333432674407958984375f * _21915;
                        float _21919 = (_21915 == 0.0f) ? 0.0f : _21917;
                        precise float _21920 = 0.3333333432674407958984375f * _21916;
                        float _21922 = (_21916 == 0.0f) ? 0.0f : _21920;
                        float _21923 = frac(_21919);
                        float _21925 = (_21923 >= 1.0f) ? 0.999999940395355224609375f : _21923;
                        precise float _21926 = (-0.0f) - _21919;
                        precise float _21928 = (-0.0f) - _21925;
                        float _21929 = (_21919 >= _21926) ? _21925 : _21928;
                        float _21930 = frac(_21922);
                        float _21932 = (_21930 >= 1.0f) ? 0.999999940395355224609375f : _21930;
                        precise float _21933 = (-0.0f) - _21922;
                        precise float _21935 = 3.0f * _21929;
                        precise float _21938 = (-0.0f) - _21932;
                        uint _21942 = asuint(asfloat(heap_ByteAddressBuffer(_21876).Load<uint>((min(((_21904 < _21885) ? 1520u : _21904), 2147483584u) >> 2u) * 4 + 0))) + uint(int(mad(9.0f, (_21922 >= _21933) ? _21932 : _21938, (_21929 == 0.0f) ? 0.0f : _21935)));
                        uint _21947 = uint((954437177ull * uint64_t(_21942)) >> 32ull) >> 1u;
                        uint _21950 = _21942 - ((_21947 << 3u) + _21947);
                        bool _21951 = 0u != _21950;
                        float _21965 = asfloat(_21951 ? asuint(float((_21951 ? ((407331666u >> ((_21951 ? (28u & (_21951 ? ((_21950 << 2u) + 28u) : 1063675494u)) : 1063675494u) & 31u)) & 15u) : 1063675494u) & 255u)) : 1063675494u);
                        precise float _21966 = 0.100000001490116119384765625f * _21965;
                        precise float _21971 = _21836.y - _21837;
                        precise float _21972 = _19746 - _21837;
                        precise float _21973 = 1.0f / _21971;
                        precise float _21974 = _21972 * _21973;
                        _21984 = ((asfloat(_21951 ? asuint((_21965 == 0.0f) ? 0.0f : _21966) : 1063675494u) > clamp(((_21972 == 0.0f) || (_21973 == 0.0f)) ? 0.0f : _21974, 0.0f, 1.0f)) ? 0u : 128u) | _21869;
                    }
                    else
                    {
                        _21984 = _21869;
                    }
                    bool _21985 = 0.0f > _21773;
                    uint _22129;
                    uint _22130;
                    uint _22131;
                    if (_21796 ? (_21841 ? (!_21985) : true) : true)
                    {
                        _22129 = _21864;
                        _22130 = _21866;
                        _22131 = _21868;
                    }
                    else
                    {
                        uint _22058;
                        if (0u == _21839)
                        {
                            uint _21998 = asuint(asfloat(table_lists.Load<uint>((min((((_164 + 608u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                            uint _21999 = min(_21998, NULL_SLOT);
                            uint _22008 = asuint(asfloat(view_shifts.Load<uint>((min((min(_21998, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                            uint _22010 = (((uint((_19732 == 0.0f) ? 0.0f : _20345) << 8u) | uint((_19731 == 0.0f) ? 0.0f : _20342)) * 48u) + 12u;
                            uint _22011 = _22010 + _22008;
                            uint _22028 = asuint(asfloat(table_lists.Load<uint>((min((((_164 + 96u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                            uint _22029 = min(_22028, NULL_SLOT);
                            uint _22038 = asuint(asfloat(view_shifts.Load<uint>((min((min(_22028, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                            uint _22041 = ((asuint(asfloat(heap_ByteAddressBuffer(_21999).Load<uint>((min(((_22011 < _22008) ? _22010 : _22011), 2147483584u) >> 2u) * 4 + 0))) >> 16u) * 32u) + 24u;
                            uint _22042 = _22041 + _22038;
                            _22058 = (_21796 && (_21841 && (_21985 && (1u == (1u & (asuint(asfloat(heap_ByteAddressBuffer(_22029).Load<uint>((min(((_22042 < _22038) ? _22041 : _22042), 2147483584u) >> 2u) * 4 + 0))) >> 20u)))))) ? 4294967295u : 0u;
                        }
                        else
                        {
                            _22058 = 0u;
                        }
                        uint _40002;
                        uint _40003;
                        uint _40004;
                        if (4294967295u == _22058)
                        {
                            _40002 = _21864;
                            _40003 = _21866;
                            _40004 = _21868;
                        }
                        else
                        {
                            uint _22120;
                            if (0u != _21729)
                            {
                                uint _22070 = asuint(asfloat(table_lists.Load<uint>((min((((_164 + 640u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                                uint _22071 = min(_22070, NULL_SLOT);
                                uint _22080 = asuint(asfloat(view_shifts.Load<uint>((min((min(_22070, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                                precise float _22081 = 1.0f - _21770;
                                float _22082 = log2(_22081);
                                uint _22083 = _21729 * 48u;
                                uint _22084 = _22083 + 36u;
                                uint _22085 = _22084 + _22080;
                                float _22092 = asfloat(heap_ByteAddressBuffer(_22071).Load<uint>((min(((_22085 < _22080) ? _22084 : _22085), 2147483584u) >> 2u) * 4 + 0));
                                uint _22093 = _22083 + 40u;
                                uint _22094 = _22093 + _22080;
                                float _22101 = asfloat(heap_ByteAddressBuffer(_22071).Load<uint>((min(((_22094 < _22080) ? _22093 : _22094), 2147483584u) >> 2u) * 4 + 0));
                                uint _22102 = _22083 + 44u;
                                uint _22103 = _22102 + _22080;
                                precise float _22111 = _22082 * _22092;
                                precise float _22116 = asfloat(heap_ByteAddressBuffer(_22071).Load<uint>((min(((_22103 < _22080) ? _22102 : _22103), 2147483584u) >> 2u) * 4 + 0)) - _22101;
                                _22120 = asuint(mad(exp2(((_22082 == 0.0f) || (_22092 == 0.0f)) ? 0.0f : _22111), _22116, _22101));
                            }
                            else
                            {
                                _22120 = _21845 ? 1022739087u : 1036831949u;
                            }
                            precise float _22122 = (-0.0f) - asfloat(_22120);
                            _40002 = asuint(mad(_22122, _19839, _19751));
                            _40003 = asuint(mad(_22122, _19843, _19755));
                            _40004 = asuint(mad(_22122, _19848, _19823));
                        }
                        _22129 = _40002;
                        _22130 = _40003;
                        _22131 = _40004;
                    }
                    uint _22135 = min((((_164 + 256u) >> 5u) << 2u), 2147483584u);
                    float _22136 = abs(_21773);
                    uint _22138 = asuint(_22136);
                    float _22145 = asfloat(_19850 ? asuint(mad(0.5f, asfloat(_19850 ? asuint(((_19906 & 2147483647u) == 0u) ? asfloat(_19906) : min(_19903, _19886)) : _19789), asfloat(_19850 ? asuint((_19914 == 0.0f) ? 0.0f : _19915) : 0u))) : 0u);
                    precise float _22146 = _22145 + _19181;
                    uint _22147 = asuint(_22146);
                    precise float _22148 = 8.5f + _22145;
                    precise float _22149 = 1.0f / ((((1036831949u | _22138) & 2147483647u) == 0u) ? asfloat(1036831949u & _22138) : max(0.100000001490116119384765625f, _22136));
                    uint4 _22150 = WaveActiveBallot(true);
                    float _22159 = (((981668463u | _22147) & 2147483647u) == 0u) ? asfloat(981668463u & _22147) : max(0.001000000047497451305389404296875f, _22146);
                    precise float _22160 = (-140.0f) + _19746;
                    precise float _22161 = 0.01666666753590106964111328125f * _22160;
                    float _22164 = clamp((_22160 == 0.0f) ? 0.0f : _22161, 0.0f, 1.0f);
                    precise float _22166 = (-2.0f) * _22164;
                    precise float _22167 = _22166 + 3.0f;
                    uint _22168 = _270 & 65535u;
                    precise float _22169 = mad(0.20000000298023223876953125f, _22149, _22148) + _22159;
                    uint64_t _22174 = (uint64_t(_266) | (uint64_t(_22168) << 32ull)) >> 8ull;
                    uint _22175 = uint(_22174);
                    precise float _22178 = _22164 * _22164;
                    float _22180 = (_22164 == 0.0f) ? 0.0f : _22178;
                    uint _22181 = WaveReadLaneAt(_22175, firstbitlow(_22150.x));
                    precise float _22182 = (-5.0f) * _22180;
                    uint64_t _22187 = uint64_t(_22181) << 8ull;
                    float _22191 = mad((_22180 == 0.0f) ? 0.0f : _22182, _22167, _22169);
                    uint _22192 = uint(_22187) | 48u;
                    uint _22198 = countbits((WaveGetLaneIndex() >= 32u) ? 4294967295u : ((1u << (WaveGetLaneIndex() & 31u)) - 1u));
                    uint _22203 = min(((_22192 >> 16u) | ((uint(_22187 >> 32ull) & 255u) << 16u)), 2097151u);
                    uint _22206 = min((_22203 << 3u), 2147483584u) >> 2u;
                    float2 _22213 = asfloat(uint2(0u, 0u));
                    uint _22216 = asuint(_22213.x);
                    uint _22226 = min((_271 + _22216), NULL_SLOT);
                    uint _22235 = 1u;
                    bool _22236 = int(_22235) > int(0u);
                    uint4 _22237 = WaveActiveBallot(_22236);
                    uint _22238 = _22237.x;
                    uint _25513;
                    uint _25514;
                    uint _25515;
                    uint _25516;
                    uint _25517;
                    uint _25518;
                    uint _25519;
                    uint _25520;
                    uint _25521;
                    bool _39375;
                    bool _40730;
                    if (_22236)
                    {
                        // site 3 (console E 0x91f0, X 0xa078): the walk is a host ray query of scene0; the root load before
                        // it (header +48) is the constant 1. The header comment says what each value is.
                        {
                            float3 rq_origin = float3(asfloat(_22129), asfloat(_22130), asfloat(_22131));
                            float3 rq_direction = float3(_20458, _20460, _20470);
                            float rq_tmin = max(_22159, 0.0f);
                            float rq_tmax = asfloat(1166016512u);
                            bool rq_hit = false;
                            float rq_t = 0.0f;
                            float2 rq_bary = 0.0f.xx;
                            bool rq_front = false;
                            uint rq_count = 0u;
                            if ((rq_tmin < rq_tmax) && !isnan(_22159) && !any(isnan(rq_origin)) && !any(isnan(rq_direction)))
                            {
                                RayQuery<RAY_FLAG_ACCEPT_FIRST_HIT_AND_END_SEARCH | RAY_FLAG_SKIP_PROCEDURAL_PRIMITIVES> rq;
                                RayDesc rq_ray = { rq_origin, rq_tmin, rq_direction, rq_tmax };
                                rq.TraceRayInline(scene0, RAY_FLAG_ACCEPT_FIRST_HIT_AND_END_SEARCH | RAY_FLAG_SKIP_PROCEDURAL_PRIMITIVES, 0xE5u, rq_ray);
                                while (rq.Proceed())
                                {
                                    // the walk's stop (console 0x9f94): the lane leaves where 65535u > its count of passes fails
                                    if (!(65535u > rq_count))
                                    {
                                        rq.Abort();
                                        break;
                                    }
                                    rq_count = rq_count + 1u;
                                    // a non-opaque candidate: the body decides; its commit ends the walk (accept-first)
                                    if ((rq.CandidateType() == CANDIDATE_NON_OPAQUE_TRIANGLE) && site3_commits(rq.CandidateTriangleRayT(),
                                        rq.CandidateInstanceID(), rq.CandidateInstanceContributionToHitGroupIndex(), rq.CandidateGeometryIndex(), _22135, _20458, _22129, _20460, _22130, _164, _20470, _22131, _64))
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
                            _25513 = rq_hit ? asuint(rq_bary.y) : 0u; // v28 BaryJ
                            _25514 = rq_hit ? asuint(rq_bary.x) : 0u; // v29 BaryI
                            _25515 = rq_count; // v32 count
                            _25516 = rq_hit ? 1u : 0u; // v33 Hit
                            _25517 = rq_hit ? 1u : 0u; // v34 Instance
                            _25518 = rq_hit ? asuint(rq_t) : 1166016512u; // v36 CommittedTOrEntry
                            _25519 = rq_hit ? (rq_front ? 254u : 255u) : 0u; // v38 HitKind
                            _25520 = _21726; // the walk's scratch: its value at E
                            _25521 = _21727; // the walk's scratch: its value at E
                            _40730 = _40727; // as at a walk left normally
                            _39375 = true; // as at a walk left normally
                        }
                    }
                    else
                    {
                        _25513 = 0u;
                        _25514 = 0u;
                        _25515 = 0u;
                        _25516 = 0u;
                        _25517 = 0u;
                        _25518 = 1166016512u;
                        _25519 = 0u;
                        _25520 = _21726;
                        _25521 = _21727;
                        _40730 = _40727;
                        _39375 = true;
                    }
                    uint _39604;
                    uint _39608;
                    uint _39612;
                    uint _39616;
                    uint _39620;
                    bool _40742;
                    bool _40764;
                    if (_39375)
                    {
                        uint _29159;
                        uint _29160;
                        uint _29161;
                        uint _29162;
                        uint _29163;
                        uint _29164;
                        uint _29165;
                        uint _29166;
                        uint _29167;
                        uint _29168;
                        uint _29169;
                        uint _29170;
                        bool _39391;
                        bool _40736;
                        if (0u != _25516)
                        {
                            uint _25524 = _266 & 4294967040u;
                            uint _25525 = _22168 & 255u;
                            uint64_t _25527 = uint64_t(_25517 >> 3u) << 6ull;
                            uint _25528 = uint(_25527);
                            uint _25531 = _25528 + _25524;
                            uint _25537 = 52u | _25531;
                            uint _25540 = (((_25525 + uint(_25527 >> 32ull)) + uint(_25531 < _25528)) & 255u) << 16u;
                            uint _25542 = min(((_25537 >> 16u) | _25540), 2097151u);
                            uint _25545 = min((_25542 << 3u), 2147483584u) >> 2u;
                            float2 _25552 = asfloat(uint2(0u, 0u));
                            uint _25555 = asuint(_25552.x);
                            uint _25565 = min((_271 + _25555), NULL_SLOT);
                            uint _25572 = rt_contribution;
                            uint _25668;
                            if (!(0u != _25517))
                            {
                                _25668 = 0u;
                            }
                            else
                            {
                                uint _25577 = 60u | _25531;
                                uint _25580 = min(((_25577 >> 16u) | _25540), 2097151u);
                                uint _25583 = min((_25580 << 3u), 2147483584u) >> 2u;
                                float2 _25590 = asfloat(uint2(0u, 0u));
                                uint _25593 = asuint(_25590.x);
                                uint _25603 = min((_271 + _25593), NULL_SLOT);
                                uint _25610 = 0u;
                                uint64_t _25615 = uint64_t(_25516 >> 3u) << 6ull;
                                uint64_t _25620 = uint64_t(asuint(asfloat(_25610))) << 8ull;
                                uint _25621 = uint(_25620);
                                uint _25624 = _25621 + uint(_25615);
                                uint _25629 = 48u | _25624;
                                uint _25634 = min(((_25629 >> 16u) | ((((uint(_25620 >> 32ull) + uint(_25615 >> 32ull)) + uint(_25624 < _25621)) & 255u) << 16u)), 2097151u);
                                uint _25637 = min((_25634 << 3u), 2147483584u) >> 2u;
                                float2 _25644 = asfloat(uint2(0u, 0u));
                                uint _25647 = asuint(_25644.x);
                                uint _25657 = min((_271 + _25647), NULL_SLOT);
                                _25668 = asuint(asfloat((rt_geometry << 8u))) >> 8u;
                            }
                            bool _25669 = 254u != _25519;
                            float _25670 = asfloat(_25518);
                            bool _25671 = 0.4000000059604644775390625f > _25670;
                            uint _25672 = _25668 + (16383u & asuint(asfloat(_25572)));
                            uint _39750;
                            uint _39753;
                            uint _39756;
                            uint _39759;
                            uint _39762;
                            uint _39765;
                            uint _39768;
                            uint _39771;
                            uint _39774;
                            uint _39777;
                            uint _39780;
                            uint _39783;
                            bool _40735;
                            bool _40770;
                            if (_25669 ? (!_25671) : true)
                            {
                                _39750 = _25518;
                                _39753 = _25513;
                                _39756 = _25514;
                                _39759 = _25515;
                                _39762 = _25516;
                                _39765 = _25517;
                                _39768 = _25672;
                                _39771 = _25518;
                                _39774 = _25668;
                                _39777 = _25521;
                                _39780 = _19099;
                                _39783 = _19100;
                                _40735 = _40730;
                                _40770 = true;
                            }
                            else
                            {
                                uint _25675 = _25672 * 116u;
                                uint _25680 = asuint(asfloat(table_lists.Load<uint>((_22135 >> 2u) * 4 + 0)));
                                uint _25688 = asuint(asfloat(view_shifts.Load<uint>((min((min(_25680, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                                uint _25689 = _25675 + _25688;
                                uint _25692 = min(_25680, NULL_SLOT);
                                uint _39749;
                                uint _39752;
                                uint _39755;
                                uint _39758;
                                uint _39761;
                                uint _39764;
                                uint _39767;
                                uint _39770;
                                uint _39773;
                                uint _39776;
                                uint _39779;
                                uint _39782;
                                bool _40734;
                                bool _40769;
                                if (1u == (1u & (asuint(asfloat(heap_ByteAddressBuffer(_25692).Load<uint>((min(((_25689 < _25688) ? _25675 : _25689), 2147483584u) >> 2u) * 4 + 0))) >> 13u)))
                                {
                                    bool _25703 = _25669 && _25671;
                                    uint4 _25704 = WaveActiveBallot(_25703);
                                    uint _25707 = WaveReadLaneAt(_22175, firstbitlow(_25704.x));
                                    precise float _25708 = 0.001000000047497451305389404296875f + _25670;
                                    uint64_t _25710 = uint64_t(_25707) << 8ull;
                                    float _25715 = mad(_25708, _20470, asfloat(_22131));
                                    uint _25716 = uint(_25710) | 48u;
                                    float _25718 = mad(_25708, _20460, asfloat(_22130));
                                    uint _25723 = min(((_25716 >> 16u) | ((uint(_25710 >> 32ull) & 255u) << 16u)), 2097151u);
                                    uint _25726 = min((_25723 << 3u), 2147483584u) >> 2u;
                                    float2 _25733 = asfloat(uint2(0u, 0u));
                                    uint _25736 = asuint(_25733.x);
                                    uint _25746 = min((_271 + _25736), NULL_SLOT);
                                    uint _25755 = 1u;
                                    float _25757 = mad(_25708, _20458, asfloat(_22129));
                                    bool _25758 = int(_25755) > int(0u);
                                    uint4 _25761 = WaveActiveBallot(_25669 && (_25671 && _25758));
                                    uint _25762 = _25761.x;
                                    uint _29138;
                                    uint _29139;
                                    uint _29140;
                                    uint _29141;
                                    uint _29142;
                                    uint _29143;
                                    uint _29144;
                                    uint _29145;
                                    uint _29146;
                                    uint _29147;
                                    bool _39393;
                                    bool _40733;
                                    if (_25758)
                                    {
                                        // site 4 (console E 0xa258, X 0xb0b8): the walk is a host ray query of scene0; the root load before
                                        // it (header +48) is the constant 1. The header comment says what each value is.
                                        {
                                            float3 rq_origin = float3(_25757, _25718, _25715);
                                            float3 rq_direction = float3(_20458, _20460, _20470);
                                            float rq_tmin = max(_22159, 0.0f);
                                            float rq_tmax = asfloat(1166016512u);
                                            bool rq_hit = false;
                                            float rq_t = 0.0f;
                                            float2 rq_bary = 0.0f.xx;
                                            bool rq_front = false;
                                            uint rq_count = 0u;
                                            if ((rq_tmin < rq_tmax) && !isnan(_22159) && !any(isnan(rq_origin)) && !any(isnan(rq_direction)))
                                            {
                                                RayQuery<RAY_FLAG_ACCEPT_FIRST_HIT_AND_END_SEARCH | RAY_FLAG_SKIP_PROCEDURAL_PRIMITIVES> rq;
                                                RayDesc rq_ray = { rq_origin, rq_tmin, rq_direction, rq_tmax };
                                                rq.TraceRayInline(scene0, RAY_FLAG_ACCEPT_FIRST_HIT_AND_END_SEARCH | RAY_FLAG_SKIP_PROCEDURAL_PRIMITIVES, 0xE5u, rq_ray);
                                                while (rq.Proceed())
                                                {
                                                    // the walk's stop (console 0xafe4): the lane leaves where 65535u > its count of passes fails
                                                    if (!(65535u > rq_count))
                                                    {
                                                        rq.Abort();
                                                        break;
                                                    }
                                                    rq_count = rq_count + 1u;
                                                    // a non-opaque candidate: the body decides; its commit ends the walk (accept-first)
                                                    if ((rq.CandidateType() == CANDIDATE_NON_OPAQUE_TRIANGLE) && site4_commits(rq.CandidateTriangleRayT(),
                                                        rq.CandidateInstanceID(), rq.CandidateInstanceContributionToHitGroupIndex(), rq.CandidateGeometryIndex(), _22135, _20458, _25757, _20460, _25718, _164, _20470, _25715, _64))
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
                                            _29138 = rq_hit ? asuint(rq_bary.y) : _25513; // v28 BaryJ
                                            _29139 = rq_hit ? asuint(rq_bary.x) : _25514; // v29 BaryI
                                            _29140 = rq_count; // v32 count
                                            _29141 = rq_hit ? 1u : 0u; // v33 Hit
                                            _29142 = rq_hit ? 1u : 0u; // v34 Instance
                                            _29143 = rq_hit ? asuint(rq_t) : 1166016512u; // v40 CommittedTOrEntry
                                            _29144 = _25668; // the walk's scratch: its value at E
                                            _29145 = _25521; // the walk's scratch: its value at E
                                            _29146 = _19099; // the walk's scratch: its value at E
                                            _29147 = _19100; // the walk's scratch: its value at E
                                            _40733 = _40730; // as at a walk left normally
                                            _39393 = true; // as at a walk left normally
                                        }
                                    }
                                    else
                                    {
                                        _29138 = _25513;
                                        _29139 = _25514;
                                        _29140 = 0u;
                                        _29141 = 0u;
                                        _29142 = 0u;
                                        _29143 = 1166016512u;
                                        _29144 = _25668;
                                        _29145 = _25521;
                                        _29146 = _19099;
                                        _29147 = _19100;
                                        _40733 = _40730;
                                        _39393 = true;
                                    }
                                    uint _39748;
                                    uint _39751;
                                    uint _39754;
                                    uint _39757;
                                    uint _39760;
                                    uint _39763;
                                    uint _39766;
                                    uint _39769;
                                    uint _39772;
                                    uint _39775;
                                    uint _39778;
                                    uint _39781;
                                    bool _40768;
                                    if (_39393)
                                    {
                                        _39748 = 3296329728u;
                                        _39751 = _29138;
                                        _39754 = _29139;
                                        _39757 = _29140;
                                        _39760 = _29141;
                                        _39763 = _29142;
                                        _39766 = _25672;
                                        _39769 = _29143;
                                        _39772 = _29144;
                                        _39775 = _29145;
                                        _39778 = _29146;
                                        _39781 = _29147;
                                        _40768 = true;
                                    }
                                    else
                                    {
                                        _39748 = _189;
                                        _39751 = _189;
                                        _39754 = _189;
                                        _39757 = _189;
                                        _39760 = _189;
                                        _39763 = _189;
                                        _39766 = _189;
                                        _39769 = _189;
                                        _39772 = _189;
                                        _39775 = _189;
                                        _39778 = _189;
                                        _39781 = _189;
                                        _40768 = false;
                                    }
                                    _39749 = _39748;
                                    _39752 = _39751;
                                    _39755 = _39754;
                                    _39758 = _39757;
                                    _39761 = _39760;
                                    _39764 = _39763;
                                    _39767 = _39766;
                                    _39770 = _39769;
                                    _39773 = _39772;
                                    _39776 = _39775;
                                    _39779 = _39778;
                                    _39782 = _39781;
                                    _40734 = _40733;
                                    _40769 = _40768;
                                }
                                else
                                {
                                    _39749 = _25518;
                                    _39752 = _25513;
                                    _39755 = _25514;
                                    _39758 = _25515;
                                    _39761 = _25516;
                                    _39764 = _25517;
                                    _39767 = _25672;
                                    _39770 = _25518;
                                    _39773 = _25668;
                                    _39776 = _25521;
                                    _39779 = _19099;
                                    _39782 = _19100;
                                    _40734 = _40730;
                                    _40769 = true;
                                }
                                _39750 = _39749;
                                _39753 = _39752;
                                _39756 = _39755;
                                _39759 = _39758;
                                _39762 = _39761;
                                _39765 = _39764;
                                _39768 = _39767;
                                _39771 = _39770;
                                _39774 = _39773;
                                _39777 = _39776;
                                _39780 = _39779;
                                _39783 = _39782;
                                _40735 = _40734;
                                _40770 = _40769;
                            }
                            _29159 = _39750;
                            _29160 = _39753;
                            _29161 = _39756;
                            _29162 = _39759;
                            _29163 = _39762;
                            _29164 = _39765;
                            _29165 = _39768;
                            _29166 = _39771;
                            _29167 = _39774;
                            _29168 = _39777;
                            _29169 = _39780;
                            _29170 = _39783;
                            _40736 = _40735;
                            _39391 = _40770;
                        }
                        else
                        {
                            _29159 = 3296329728u;
                            _29160 = _25513;
                            _29161 = _25514;
                            _29162 = _25515;
                            _29163 = _25516;
                            _29164 = _25517;
                            _29165 = 0u;
                            _29166 = _25518;
                            _29167 = _25520;
                            _29168 = _25521;
                            _29169 = _19099;
                            _29170 = _19100;
                            _40736 = _40730;
                            _39391 = true;
                        }
                        uint _39603;
                        uint _39607;
                        uint _39611;
                        uint _39615;
                        uint _39619;
                        bool _40741;
                        bool _40763;
                        if (_39391)
                        {
                            uint _32666;
                            uint _32667;
                            uint _32668;
                            uint _32669;
                            uint _32670;
                            uint _32671;
                            uint _32672;
                            uint _32673;
                            uint _32674;
                            bool _39403;
                            bool _40740;
                            if (0u == _29163)
                            {
                                uint4 _29172 = WaveActiveBallot(true);
                                uint _29175 = 516u | _21984;
                                uint _29176 = _273 & 65535u;
                                uint64_t _29181 = (uint64_t(_272) | (uint64_t(_29176) << 32ull)) >> 8ull;
                                uint _29182 = uint(_29181);
                                uint _29184 = uint(_29181 >> 32ull);
                                uint _29185 = WaveReadLaneAt(_29182, firstbitlow(_29172.x));
                                uint64_t _29187 = uint64_t(_29185) << 8ull;
                                uint _29191 = uint(_29187) | 48u;
                                uint _29196 = min(((_29191 >> 16u) | ((uint(_29187 >> 32ull) & 255u) << 16u)), 2097151u);
                                uint _29199 = min((_29196 << 3u), 2147483584u) >> 2u;
                                float2 _29206 = asfloat(uint2(0u, 0u));
                                uint _29209 = asuint(_29206.x);
                                uint _29219 = min((_271 + _29209), NULL_SLOT);
                                uint _29228 = 1u;
                                bool _29229 = int(_29228) > int(0u);
                                uint4 _29230 = WaveActiveBallot(_29229);
                                uint _29231 = _29230.x;
                                uint _39630;
                                uint _39632;
                                uint _39634;
                                uint _39636;
                                uint _39638;
                                uint _39640;
                                uint _39642;
                                uint _39644;
                                uint _39646;
                                bool _40739;
                                bool _40774;
                                if (_29229)
                                {
                                    // site 5 (console E 0xb1b0, X 0xc090): the walk is a host ray query of scene1; the root load before
                                    // it (header +48) is the constant 1. The header comment says what each value is.
                                    {
                                        float3 rq_origin = float3(asfloat(_22129), asfloat(_22130), asfloat(_22131));
                                        float3 rq_direction = float3(_20458, _20460, _20470);
                                        float rq_tmin = max(_22191, 0.0f);
                                        float rq_tmax = asfloat(1166016512u);
                                        bool rq_hit = false;
                                        float rq_t = 0.0f;
                                        float2 rq_bary = 0.0f.xx;
                                        bool rq_front = false;
                                        uint rq_count = 0u;
                                        if ((rq_tmin < rq_tmax) && !isnan(_22191) && !any(isnan(rq_origin)) && !any(isnan(rq_direction)))
                                        {
                                            RayQuery<RAY_FLAG_ACCEPT_FIRST_HIT_AND_END_SEARCH | RAY_FLAG_SKIP_PROCEDURAL_PRIMITIVES> rq;
                                            RayDesc rq_ray = { rq_origin, rq_tmin, rq_direction, rq_tmax };
                                            rq.TraceRayInline(scene1, _29175, 0xA0u, rq_ray);
                                            while (rq.Proceed())
                                            {
                                                // the walk's stop (console 0xbfbc): the lane leaves where 65535u > its count of passes fails
                                                if (!(65535u > rq_count))
                                                {
                                                    rq.Abort();
                                                    break;
                                                }
                                                rq_count = rq_count + 1u;
                                                // a non-opaque candidate: the body decides; its commit ends the walk (accept-first)
                                                if ((rq.CandidateType() == CANDIDATE_NON_OPAQUE_TRIANGLE) && site5_commits(rq.CandidateTriangleRayT(),
                                                    rq.CandidateInstanceID(), rq.CandidateInstanceContributionToHitGroupIndex(), rq.CandidateGeometryIndex(), _22135, _20458, _22129, _20460, _22130, _164, _20470, _22131, _64))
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
                                        _39630 = rq_hit ? asuint(rq_bary.y) : _29160; // v28 BaryJ
                                        _39632 = rq_hit ? asuint(rq_bary.x) : _29161; // v29 BaryI
                                        _39634 = rq_count; // v32 count
                                        _39636 = rq_hit ? 1u : 0u; // v33 Hit
                                        _39638 = rq_hit ? 1u : 0u; // v34 Instance
                                        _39640 = rq_hit ? asuint(rq_t) : 1166016512u; // v36 CommittedTOrEntry
                                        _39642 = _29182; // the walk's scratch: its value at E
                                        _39644 = _29184; // the walk's scratch: its value at E
                                        _39646 = _29168; // the walk's scratch: its value at E
                                        _40739 = _40736; // as at a walk left normally
                                        _40774 = true; // as at a walk left normally
                                    }
                                }
                                else
                                {
                                    _39630 = _29160;
                                    _39632 = _29161;
                                    _39634 = 0u;
                                    _39636 = 0u;
                                    _39638 = 0u;
                                    _39640 = 1166016512u;
                                    _39642 = _29182;
                                    _39644 = _29184;
                                    _39646 = _29168;
                                    _40739 = _40736;
                                    _40774 = true;
                                }
                                _32666 = _39630;
                                _32667 = _39632;
                                _32668 = _39634;
                                _32669 = _39636;
                                _32670 = _39638;
                                _32671 = _39640;
                                _32672 = _39642;
                                _32673 = _39644;
                                _32674 = _39646;
                                _40740 = _40739;
                                _39403 = _40774;
                            }
                            else
                            {
                                _32666 = _29160;
                                _32667 = _29161;
                                _32668 = _29162;
                                _32669 = _29163;
                                _32670 = _29164;
                                _32671 = _29166;
                                _32672 = _22175;
                                _32673 = uint(_22174 >> 32ull);
                                _32674 = _29168;
                                _40740 = _40736;
                                _39403 = true;
                            }
                            uint _39602;
                            uint _39606;
                            uint _39610;
                            uint _39614;
                            uint _39618;
                            bool _40762;
                            if (_39403)
                            {
                                bool _32676 = 65534u < _32668;
                                bool _32679 = 0u != _32669;
                                bool _32681 = 0u != (_32679 ? ((4u > (4u & _32669)) ? 1u : 2u) : 0u);
                                uint _32958;
                                uint _32959;
                                uint _32960;
                                uint _32961;
                                uint _32962;
                                uint _32963;
                                if (_32676 ? false : (!_32681))
                                {
                                    _32958 = 0u;
                                    _32959 = 0u;
                                    _32960 = _29159;
                                    _32961 = 0u;
                                    _32962 = _29165;
                                    _32963 = 0u;
                                }
                                else
                                {
                                    uint64_t _32689 = (uint64_t(_32672) | (uint64_t(_32673) << 32ull)) << 8ull;
                                    uint64_t _32694 = uint64_t(_32670 >> 3u) << 6ull;
                                    uint _32695 = uint(_32694);
                                    uint _32699 = _32695 + uint(_32689);
                                    bool _32700 = _32699 < _32695;
                                    bool _32706 = 0u != _32670;
                                    uint _32707 = 52u | _32699;
                                    uint _32710 = (((uint(_32694 >> 32ull) + (255u & uint(_32689 >> 32ull))) + uint(_32676 ? _32700 : (_32681 && _32700))) & 255u) << 16u;
                                    uint _32712 = min(((_32707 >> 16u) | _32710), 2097151u);
                                    uint _32715 = min((_32712 << 3u), 2147483584u) >> 2u;
                                    float2 _32722 = asfloat(uint2(0u, 0u));
                                    uint _32725 = asuint(_32722.x);
                                    uint _32735 = min((_271 + _32725), NULL_SLOT);
                                    uint _32742 = rt_contribution;
                                    bool _32747 = _32679 ? (!_32706) : true;
                                    bool _32749 = _32676 ? _32747 : (_32681 ? _32747 : true);
                                    uint _32845;
                                    if (_32749)
                                    {
                                        _32845 = 0u;
                                    }
                                    else
                                    {
                                        uint _32750 = 60u | _32699;
                                        uint _32754 = min(((_32750 >> 16u) | _32710), 2097151u);
                                        uint _32757 = min((_32754 << 3u), 2147483584u) >> 2u;
                                        float2 _32764 = asfloat(uint2(0u, 0u));
                                        uint _32767 = asuint(_32764.x);
                                        uint _32777 = min((_271 + _32767), NULL_SLOT);
                                        uint _32784 = 0u;
                                        uint64_t _32788 = uint64_t(_32669 >> 3u) << 6ull;
                                        uint64_t _32793 = uint64_t(asuint(asfloat(_32784))) << 8ull;
                                        uint _32794 = uint(_32793);
                                        uint _32797 = _32794 + uint(_32788);
                                        bool _32800 = _32679 && (_32706 && (_32797 < _32794));
                                        uint _32806 = 48u | _32797;
                                        uint _32811 = min(((_32806 >> 16u) | ((((uint(_32793 >> 32ull) + uint(_32788 >> 32ull)) + uint(_32676 ? _32800 : (_32681 && _32800))) & 255u) << 16u)), 2097151u);
                                        uint _32814 = min((_32811 << 3u), 2147483584u) >> 2u;
                                        float2 _32821 = asfloat(uint2(0u, 0u));
                                        uint _32824 = asuint(_32821.x);
                                        uint _32834 = min((_271 + _32824), NULL_SLOT);
                                        _32845 = asuint(asfloat((rt_geometry << 8u))) >> 8u;
                                    }
                                    uint _32846 = _32845 + (16383u & asuint(asfloat(_32742)));
                                    uint _39624;
                                    uint _39625;
                                    uint _39626;
                                    uint _39627;
                                    uint _39628;
                                    if (_32749)
                                    {
                                        _39624 = _32667;
                                        _39625 = _32671;
                                        _39626 = 4294967295u;
                                        _39627 = _32846;
                                        _39628 = _32666;
                                    }
                                    else
                                    {
                                        uint _32847 = 60u | _32699;
                                        uint _32848 = 7u & _32669;
                                        uint _32852 = min(((_32847 >> 16u) | _32710), 2097151u);
                                        uint _32855 = min((_32852 << 3u), 2147483584u) >> 2u;
                                        float2 _32862 = asfloat(uint2(0u, 0u));
                                        uint _32865 = asuint(_32862.x);
                                        uint _32875 = min((_271 + _32865), NULL_SLOT);
                                        uint _32882 = 0u;
                                        uint64_t _32889 = uint64_t(_32669 >> 3u) << 6ull;
                                        bool _32894 = _32679 && (_32706 && (2u > _32848));
                                        uint _32897 = (_32676 ? _32894 : (_32681 && _32894)) ? ((_32848 << 2u) + 52u) : 52u;
                                        uint _32898 = _32897 + uint(_32889);
                                        bool _32901 = _32679 && (_32706 && (_32898 < _32897));
                                        uint64_t _32907 = uint64_t(asuint(asfloat(_32882))) << 8ull;
                                        uint _32911 = _32898 + uint(_32907);
                                        bool _32914 = _32679 && (_32706 && (_32911 < _32898));
                                        uint _32924 = min(((_32911 >> 16u) | (((((uint(_32889 >> 32ull) + uint(_32676 ? _32901 : (_32681 && _32901))) + uint(_32907 >> 32ull)) + uint(_32676 ? _32914 : (_32681 && _32914))) & 255u) << 16u)), 2097151u);
                                        uint _32927 = min((_32924 << 3u), 2147483584u) >> 2u;
                                        float2 _32934 = asfloat(uint2(0u, 0u));
                                        uint _32937 = asuint(_32934.x);
                                        uint _32947 = min((_271 + _32937), NULL_SLOT);
                                        _39624 = _32667;
                                        _39625 = _32671;
                                        _39626 = asuint(asfloat(rt_primitive));
                                        _39627 = _32846;
                                        _39628 = _32666;
                                    }
                                    _32958 = 4294967295u;
                                    _32959 = _39624;
                                    _32960 = _39625;
                                    _32961 = _39626;
                                    _32962 = _39627;
                                    _32963 = _39628;
                                }
                                uint _39601;
                                uint _39605;
                                uint _39609;
                                uint _39613;
                                uint _39617;
                                if (4294967295u == _32958)
                                {
                                    uint _32965 = _32962 * 116u;
                                    uint _32966 = _32965 + 8u;
                                    uint _32971 = asuint(asfloat(table_lists.Load<uint>((_22135 >> 2u) * 4 + 0)));
                                    uint _32979 = asuint(asfloat(view_shifts.Load<uint>((min((min(_32971, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                                    uint _32980 = _32966 + _32979;
                                    uint _32983 = min(_32971, NULL_SLOT);
                                    uint _32991 = _32965 + _32979;
                                    uint _33004 = asuint(asfloat(table_lists.Load<uint>((_19556 >> 2u) * 4 + 0)));
                                    uint _33005 = min(_33004, NULL_SLOT);
                                    uint _33014 = asuint(asfloat(view_shifts.Load<uint>((min((min(_33004, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                                    uint _33015 = 1808u + _33014;
                                    uint _33611;
                                    if (asuint(asfloat(heap_ByteAddressBuffer(_33005).Load<uint>((min(((_33015 < _33014) ? 1808u : _33015), 2147483584u) >> 2u) * 4 + 0))) == asuint(asfloat(heap_ByteAddressBuffer(_32983).Load<uint>((min(((_32980 < _32979) ? _32966 : _32980), 2147483584u) >> 2u) * 4 + 0))))
                                    {
                                        uint _33025 = _32965 + 4u;
                                        uint _33030 = asuint(asfloat(table_lists.Load<uint>((_22135 >> 2u) * 4 + 0)));
                                        uint _33038 = asuint(asfloat(view_shifts.Load<uint>((min((min(_33030, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                                        uint _33039 = _33025 + _33038;
                                        uint _33042 = min(_33030, NULL_SLOT);
                                        uint _39622;
                                        if (0u == (8u & asuint(asfloat(heap_ByteAddressBuffer(_33042).Load<uint>((min(((_33039 < _33038) ? _33025 : _33039), 2147483584u) >> 2u) * 4 + 0)))))
                                        {
                                            uint _33052 = _32965 + 20u;
                                            uint _33057 = asuint(asfloat(table_lists.Load<uint>((_22135 >> 2u) * 4 + 0)));
                                            uint _33065 = asuint(asfloat(view_shifts.Load<uint>((min((min(_33057, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                                            uint _33066 = _33052 + _33065;
                                            uint _33069 = min(_33057, NULL_SLOT);
                                            uint _33076 = asuint(asfloat(heap_ByteAddressBuffer(_33069).Load<uint>((min(((_33066 < _33065) ? _33052 : _33066), 2147483584u) >> 2u) * 4 + 0)));
                                            bool _33077 = 0u == _33076;
                                            uint _33165;
                                            uint _33166;
                                            uint _33167;
                                            uint _33168;
                                            if (_33077)
                                            {
                                                uint _33078 = _32965 + 88u;
                                                uint _33083 = asuint(asfloat(table_lists.Load<uint>((_22135 >> 2u) * 4 + 0)));
                                                uint _33091 = asuint(asfloat(view_shifts.Load<uint>((min((min(_33083, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                                                uint _33092 = _33078 + _33091;
                                                uint _33095 = min(_33083, NULL_SLOT);
                                                uint _33102 = asuint(asfloat(heap_ByteAddressBuffer(_33095).Load<uint>((min(((_33092 < _33091) ? _33078 : _33092), 2147483584u) >> 2u) * 4 + 0)));
                                                uint _33105 = _33102 >> 9u;
                                                uint _33106 = _33102 >> 18u;
                                                float _33109 = float(510u & _33102);
                                                float _33116 = float(510u & _33105);
                                                float _33119 = exp2(float(int((_33102 >> 27u) - 24u)));
                                                float _33120 = asfloat((1u == (1u & _33102)) ? 3212836864u : 1065353216u);
                                                precise float _33121 = _33120 * _33109;
                                                float _33125 = ((_33120 == 0.0f) || (_33109 == 0.0f)) ? 0.0f : _33121;
                                                float _33128 = float(510u & _33106);
                                                float _33129 = asfloat((1u == (1u & _33105)) ? 3212836864u : 1065353216u);
                                                precise float _33130 = _33129 * _33116;
                                                float _33134 = ((_33129 == 0.0f) || (_33116 == 0.0f)) ? 0.0f : _33130;
                                                precise float _33135 = _33125 * _33119;
                                                bool _33137 = _33119 == 0.0f;
                                                float _33139 = ((_33125 == 0.0f) || _33137) ? 0.0f : _33135;
                                                uint _33140 = (1u == (1u & _33106)) ? 3212836864u : 1065353216u;
                                                precise float _33141 = _33134 * _33119;
                                                float _33144 = ((_33134 == 0.0f) || _33137) ? 0.0f : _33141;
                                                precise float _33145 = _33139 * _33139;
                                                float _33148 = asfloat(_33140);
                                                precise float _33149 = _33148 * _33128;
                                                float _33153 = ((_33148 == 0.0f) || (_33128 == 0.0f)) ? 0.0f : _33149;
                                                precise float _33156 = _33153 * _33119;
                                                float _33159 = ((_33153 == 0.0f) || _33137) ? 0.0f : _33156;
                                                _33165 = asuint(_33159);
                                                _33166 = asuint(clamp(sqrt(mad(_33159, _33159, mad(_33144, _33144, (_33139 == 0.0f) ? 0.0f : _33145))), 0.0f, 1.0f));
                                                _33167 = _33140;
                                                _33168 = asuint(_33153);
                                            }
                                            else
                                            {
                                                _33165 = _32959;
                                                _33166 = 1065353216u;
                                                _33167 = _33076;
                                                _33168 = _32961;
                                            }
                                            uint _39621;
                                            if (_33077)
                                            {
                                                _39621 = _33166;
                                            }
                                            else
                                            {
                                                uint _33169 = _32965 + 12u;
                                                uint _33174 = asuint(asfloat(table_lists.Load<uint>((_22135 >> 2u) * 4 + 0)));
                                                uint _33182 = asuint(asfloat(view_shifts.Load<uint>((min((min(_33174, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                                                uint _33183 = _33169 + _33182;
                                                uint _33186 = min(_33174, NULL_SLOT);
                                                uint _33194 = _32965 + 24u;
                                                uint _33195 = _33194 + _33182;
                                                uint _33203 = asuint(asfloat(heap_ByteAddressBuffer(_33186).Load<uint>((min(((_33195 < _33182) ? _33194 : _33195), 2147483584u) >> 2u) * 4 + 0)));
                                                float _33204 = asfloat(_33165);
                                                precise float _33205 = 1.0f - _33204;
                                                float _33206 = asfloat(_32963);
                                                precise float _33207 = _33205 - _33206;
                                                uint _33208 = asuint(asfloat(heap_ByteAddressBuffer(_33186).Load<uint>((min(((_33183 < _33182) ? _33169 : _33183), 2147483584u) >> 2u) * 4 + 0))) << 5u;
                                                bool _33209 = int(0u) > int(_33203);
                                                uint _33358;
                                                uint _33359;
                                                uint _33360;
                                                uint _33361;
                                                if (_33209)
                                                {
                                                    uint _33211 = min((_33208 >> 5u), TITLE_LIMIT);
                                                    uint _33212 = min(_33211, NULL_SLOT);
                                                    uint _33216 = min((min(_33211, 2097151u) << 2u), 2147483584u);
                                                    uint _33223 = min(asuint(asfloat(view_shifts.Load<uint>((_33216 >> 2u) * 4 + 0))), 2147483584u) >> 2u;
                                                    float2 _33230 = asfloat(uint2(heap_ByteAddressBuffer(NonUniformResourceIndex(_33212)).Load<uint>(_33223 * 4 + 0), heap_ByteAddressBuffer(NonUniformResourceIndex(_33212)).Load<uint>((_33223 + 1u) * 4 + 0)));
                                                    uint _33237 = ((asuint(_33230.x) << 4u) & 2097136u) | 12u;
                                                    uint _33239 = (_33168 << 2u) + _33237;
                                                    uint _33244 = asuint(asfloat(view_shifts.Load<uint>((_33216 >> 2u) * 4 + 0)));
                                                    uint _33245 = _33239 + _33244;
                                                    uint _33253 = asuint(asfloat(heap_ByteAddressBuffer(NonUniformResourceIndex(_33212)).Load<uint>((min(((_33245 < _33244) ? _33239 : _33245), 2147483584u) >> 2u) * 4 + 0)));
                                                    uint _33260 = asuint(asfloat(view_shifts.Load<uint>((_33216 >> 2u) * 4 + 0)));
                                                    uint _33261 = 12u + (32752u & (_33253 >> 17u));
                                                    uint _33262 = _33261 + _33260;
                                                    uint _33266 = min(((_33262 < _33260) ? _33261 : _33262), 2147483584u) >> 2u;
                                                    float2 _33273 = asfloat(uint2(heap_ByteAddressBuffer(NonUniformResourceIndex(_33212)).Load<uint>(_33266 * 4 + 0), heap_ByteAddressBuffer(NonUniformResourceIndex(_33212)).Load<uint>((_33266 + 1u) * 4 + 0)));
                                                    uint _33286 = (_33237 + (asuint(_33230.y) << 2u)) + ((((asuint(_33273.x) << 2u) & 65536u) | (65535u & asuint(_33273.y))) << 1u);
                                                    uint _33288 = _33286 + (254u & (_33253 << 1u));
                                                    uint _33289 = 2147483644u & _33288;
                                                    uint _33294 = asuint(asfloat(view_shifts.Load<uint>((_33216 >> 2u) * 4 + 0)));
                                                    uint _33295 = _33289 + _33294;
                                                    uint _33303 = asuint(asfloat(heap_ByteAddressBuffer(NonUniformResourceIndex(_33212)).Load<uint>((min(((_33295 < _33294) ? _33289 : _33295), 2147483584u) >> 2u) * 4 + 0)));
                                                    uint _33310 = _33286 + (254u & (_33253 >> 6u));
                                                    uint _33313 = 2147483644u & _33310;
                                                    uint _33318 = asuint(asfloat(view_shifts.Load<uint>((_33216 >> 2u) * 4 + 0)));
                                                    uint _33319 = _33313 + _33318;
                                                    uint _33327 = asuint(asfloat(heap_ByteAddressBuffer(NonUniformResourceIndex(_33212)).Load<uint>((min(((_33319 < _33318) ? _33313 : _33319), 2147483584u) >> 2u) * 4 + 0)));
                                                    uint _33334 = _33286 + (254u & (_33253 >> 13u));
                                                    uint _33336 = 2147483644u & _33334;
                                                    uint _33342 = asuint(asfloat(view_shifts.Load<uint>((_33216 >> 2u) * 4 + 0)));
                                                    uint _33343 = _33336 + _33342;
                                                    uint _33351 = asuint(asfloat(heap_ByteAddressBuffer(NonUniformResourceIndex(_33212)).Load<uint>((min(((_33343 < _33342) ? _33336 : _33343), 2147483584u) >> 2u) * 4 + 0)));
                                                    uint _33355 = 1u & (_33334 >> 1u);
                                                    _33358 = _33355;
                                                    _33359 = (1u == (1u & (_33288 >> 1u))) ? (_33303 >> 16u) : (65535u & _33303);
                                                    _33360 = (1u == _33355) ? (_33351 >> 16u) : (65535u & _33351);
                                                    _33361 = (1u == (1u & (_33310 >> 1u))) ? (_33327 >> 16u) : (65535u & _33327);
                                                }
                                                else
                                                {
                                                    _33358 = _33208;
                                                    _33359 = _33168;
                                                    _33360 = _33203;
                                                    _33361 = _32667;
                                                }
                                                uint _33385;
                                                uint _33386;
                                                uint _33387;
                                                if (_33209)
                                                {
                                                    _33385 = _33359;
                                                    _33386 = _33360;
                                                    _33387 = _33361;
                                                }
                                                else
                                                {
                                                    uint _33365 = (2147483647u & _33360) + ((_33359 << 1u) + _33359);
                                                    uint _33368 = min(min((_33358 >> 5u), TITLE_LIMIT), NULL_SLOT);
                                                    _33385 = asuint(heap_Buffer_float4(NonUniformResourceIndex(_33368)).Load(min(_33365, 134217727u)).x);
                                                    _33386 = asuint(heap_Buffer_float4(NonUniformResourceIndex(_33368)).Load(min((2u + _33365), 134217727u)).x);
                                                    _33387 = asuint(heap_Buffer_float4(NonUniformResourceIndex(_33368)).Load(min((1u + _33365), 134217727u)).x);
                                                }
                                                uint _33388 = _32965 + 28u;
                                                uint _33393 = asuint(asfloat(table_lists.Load<uint>((_22135 >> 2u) * 4 + 0)));
                                                uint _33401 = asuint(asfloat(view_shifts.Load<uint>((min((min(_33393, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                                                uint _33402 = _33388 + _33401;
                                                uint _33405 = min(_33393, NULL_SLOT);
                                                uint _33408 = min(((_33402 < _33401) ? _33388 : _33402), 2147483584u) >> 2u;
                                                float2 _33415 = asfloat(uint2(heap_ByteAddressBuffer(_33405).Load<uint>(_33408 * 4 + 0), heap_ByteAddressBuffer(_33405).Load<uint>((_33408 + 1u) * 4 + 0)));
                                                uint _33417 = asuint(_33415.x);
                                                uint _33419 = asuint(_33415.y);
                                                uint _33426 = min(min(((_33167 << 5u) >> 5u), TITLE_LIMIT), NULL_SLOT);
                                                uint _33432 = asuint(heap_Buffer_float4(NonUniformResourceIndex(_33426)).Load(min((1u + ((_33385 + _33417) * _33419)), 134217727u)).x);
                                                uint _33435 = _33432 >> 9u;
                                                uint _33436 = _33432 >> 18u;
                                                float _33446 = float(510u & _33432);
                                                float _33448 = exp2(float(int((_33432 >> 27u) - 24u)));
                                                float _33450 = float(510u & _33435);
                                                float _33451 = float(510u & _33436);
                                                precise float _33453 = _33448 * _33207;
                                                float _33457 = ((_33448 == 0.0f) || (_33207 == 0.0f)) ? 0.0f : _33453;
                                                precise float _33461 = _33457 * _33446;
                                                bool _33462 = _33457 == 0.0f;
                                                float _33465 = (_33462 || (_33446 == 0.0f)) ? 0.0f : _33461;
                                                precise float _33466 = _33457 * _33450;
                                                float _33469 = (_33462 || (_33450 == 0.0f)) ? 0.0f : _33466;
                                                precise float _33471 = _33457 * _33451;
                                                float _33474 = (_33462 || (_33451 == 0.0f)) ? 0.0f : _33471;
                                                float _33475 = asfloat((1u == (1u & _33432)) ? 3212836864u : 1065353216u);
                                                precise float _33476 = _33465 * _33475;
                                                float _33481 = asfloat((1u == (1u & _33435)) ? 3212836864u : 1065353216u);
                                                precise float _33482 = _33469 * _33481;
                                                float _33487 = asfloat((1u == (1u & _33436)) ? 3212836864u : 1065353216u);
                                                precise float _33488 = _33474 * _33487;
                                                uint _33496 = asuint(heap_Buffer_float4(NonUniformResourceIndex(_33426)).Load(min((1u + ((_33387 + _33417) * _33419)), 134217727u)).x);
                                                uint _33499 = _33496 >> 18u;
                                                uint _33500 = _33496 >> 9u;
                                                float _33512 = exp2(float(int((_33496 >> 27u) - 24u)));
                                                float _33514 = float(510u & _33496);
                                                float _33515 = float(510u & _33500);
                                                float _33516 = float(510u & _33499);
                                                precise float _33520 = _33512 * _33204;
                                                float _33524 = ((_33512 == 0.0f) || (_33204 == 0.0f)) ? 0.0f : _33520;
                                                precise float _33526 = _33524 * _33514;
                                                bool _33527 = _33524 == 0.0f;
                                                precise float _33531 = _33524 * _33515;
                                                precise float _33535 = _33524 * _33516;
                                                uint _33548 = asuint(heap_Buffer_float4(NonUniformResourceIndex(_33426)).Load(min((1u + ((_33386 + _33417) * _33419)), 134217727u)).x);
                                                uint _33551 = _33548 >> 9u;
                                                uint _33552 = _33548 >> 18u;
                                                float _33555 = float(510u & _33548);
                                                float _33561 = float(510u & _33551);
                                                float _33564 = exp2(float(int((_33548 >> 27u) - 24u)));
                                                precise float _33568 = _33564 * _33206;
                                                float _33572 = ((_33564 == 0.0f) || (_33206 == 0.0f)) ? 0.0f : _33568;
                                                float _33573 = float(510u & _33552);
                                                precise float _33574 = _33572 * _33555;
                                                bool _33575 = _33572 == 0.0f;
                                                precise float _33579 = _33572 * _33561;
                                                precise float _33583 = _33572 * _33573;
                                                float _33588 = mad((_33575 || (_33555 == 0.0f)) ? 0.0f : _33574, asfloat((1u == (1u & _33548)) ? 3212836864u : 1065353216u), mad((_33527 || (_33514 == 0.0f)) ? 0.0f : _33526, asfloat((1u == (1u & _33496)) ? 3212836864u : 1065353216u), ((_33465 == 0.0f) || (_33475 == 0.0f)) ? 0.0f : _33476));
                                                float _33591 = mad((_33575 || (_33561 == 0.0f)) ? 0.0f : _33579, asfloat((1u == (1u & _33551)) ? 3212836864u : 1065353216u), mad((_33527 || (_33515 == 0.0f)) ? 0.0f : _33531, asfloat((1u == (1u & _33500)) ? 3212836864u : 1065353216u), ((_33469 == 0.0f) || (_33481 == 0.0f)) ? 0.0f : _33482));
                                                precise float _33592 = 20.0f * _33588;
                                                float _33594 = (_33588 == 0.0f) ? 0.0f : _33592;
                                                float _33596 = mad((_33575 || (_33573 == 0.0f)) ? 0.0f : _33583, asfloat((1u == (1u & _33552)) ? 3212836864u : 1065353216u), mad((_33527 || (_33516 == 0.0f)) ? 0.0f : _33535, asfloat((1u == (1u & _33499)) ? 3212836864u : 1065353216u), ((_33474 == 0.0f) || (_33487 == 0.0f)) ? 0.0f : _33488));
                                                precise float _33597 = 20.0f * _33591;
                                                float _33599 = (_33591 == 0.0f) ? 0.0f : _33597;
                                                precise float _33600 = _33594 * _33594;
                                                precise float _33603 = 20.0f * _33596;
                                                float _33605 = (_33596 == 0.0f) ? 0.0f : _33603;
                                                _39621 = asuint(clamp(sqrt(mad(_33605, _33605, mad(_33599, _33599, (_33594 == 0.0f) ? 0.0f : _33600))), 0.0f, 1.0f));
                                            }
                                            _39622 = _39621;
                                        }
                                        else
                                        {
                                            _39622 = 1065353216u;
                                        }
                                        _33611 = _39622;
                                    }
                                    else
                                    {
                                        _33611 = 0u;
                                    }
                                    bool _33613 = 3u == (23u & asuint(asfloat(heap_ByteAddressBuffer(_32983).Load<uint>((min(((_32991 < _32979) ? _32965 : _32991), 2147483584u) >> 2u) * 4 + 0))));
                                    _39601 = _32960;
                                    _39605 = 0u;
                                    _39609 = _33613 ? 0u : _33611;
                                    _39613 = uint(_33613);
                                    _39617 = _32674;
                                }
                                else
                                {
                                    _39601 = _32960;
                                    _39605 = 1065353216u;
                                    _39609 = 0u;
                                    _39613 = 0u;
                                    _39617 = _32674;
                                }
                                _39602 = _39601;
                                _39606 = _39605;
                                _39610 = _39609;
                                _39614 = _39613;
                                _39618 = _39617;
                                _40762 = true;
                            }
                            else
                            {
                                _39602 = _189;
                                _39606 = _189;
                                _39610 = _189;
                                _39614 = _189;
                                _39618 = _189;
                                _40762 = false;
                            }
                            _39603 = _39602;
                            _39607 = _39606;
                            _39611 = _39610;
                            _39615 = _39614;
                            _39619 = _39618;
                            _40741 = _40740;
                            _40763 = _40762;
                        }
                        else
                        {
                            _39603 = _189;
                            _39607 = _189;
                            _39611 = _189;
                            _39615 = _189;
                            _39619 = _189;
                            _40741 = _40736;
                            _40763 = false;
                        }
                        _39604 = _39603;
                        _39608 = _39607;
                        _39612 = _39611;
                        _39616 = _39615;
                        _39620 = _39619;
                        _40742 = _40741;
                        _40764 = _40763;
                    }
                    else
                    {
                        _39604 = _189;
                        _39608 = _189;
                        _39612 = _189;
                        _39616 = _189;
                        _39620 = _189;
                        _40742 = _40730;
                        _40764 = false;
                    }
                    _33619 = _39604;
                    _33620 = _39608;
                    _33621 = _39612;
                    _33622 = _39616;
                    _33623 = _39620;
                    _40743 = _40742;
                    _39373 = _40764;
                }
                else
                {
                    _33619 = 0u;
                    _33620 = 0u;
                    _33621 = 0u;
                    _33622 = 0u;
                    _33623 = _21727;
                    _40743 = _40727;
                    _39373 = true;
                }
                if (_39373)
                {
                    float _33624 = asfloat(_21765);
                    precise float _33625 = 0.15915493667125701904296875f * _33624;
                    bool _33626 = 0u != _33622;
                    precise float _33628 = (-0.0f) - trunc(_33625);
                    float _33629 = mad(_33624, 0.15915493667125701904296875f, _33628);
                    uint4 _33630 = WaveActiveBallot(_33626);
                    precise float _33637 = _33629 - round(_33629);
                    float _33639 = (_33629 == 0.0f) ? _33629 : _33637;
                    precise float _33640 = _33639 * 6.283185482025146484375f;
                    float _33642 = abs(_33639);
                    precise float _33648 = 1.0f / ((_33642 == 0.25f) ? 0.0f : cos(_33640));
                    precise float _33649 = ((_33642 == 0.5f) ? 0.0f : sin(_33640)) * _33648;
                    float _33650 = asfloat(_33619);
                    precise float _33651 = _33649 * _33650;
                    float _33655 = ((_33649 == 0.0f) || (_33650 == 0.0f)) ? 0.0f : _33651;
                    uint _33656 = asuint(_33655);
                    uint _33690;
                    if (asfloat(_33621) <= ((((1028443341u | _33656) & 2147483647u) == 0u) ? asfloat(1028443341u & _33656) : max(0.0500000007450580596923828125f, _33655)))
                    {
                        uint _33670 = asuint(asfloat(table_lists.Load<uint>((_169 >> 2u) * 4 + 0)));
                        bool _33672 = (_33670 >> 31u) != 0u;
                        uint _33676 = min((_33672 ? HEAP_VIEW_SLOT : _33670), NULL_SLOT);
                        _33690 = (asuint(asfloat(uint2(_189, heap_ByteAddressBuffer(_33676).Load<uint>(((min(((_33672 ? (_33670 << 4u) : 0u) + 208u), 2147483584u) >> 2u) + 1u) * 4 + 0))).y) != 0u) ? 4294967295u : 0u;
                    }
                    else
                    {
                        _33690 = 4294967295u;
                    }
                    float4 _33699 = heap_Texture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((_19544 >> 2u) * 4 + 0))), NULL_SLOT)).Load(int3(uint2(_248, _249), 0u));
                    float _33701 = _33699.y;
                    float _33702 = _33699.z;
                    float _33703 = _33699.w;
                    uint _33708 = asuint(asfloat(table_lists.Load<uint>((_139 >> 2u) * 4 + 0)));
                    uint _33716 = asuint(asfloat(view_shifts.Load<uint>((min((min(_33708, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                    uint _33717 = 28u + _33716;
                    uint _33720 = min(_33708, NULL_SLOT);
                    uint _33723 = min(((_33717 < _33716) ? 28u : _33717), 2147483584u) >> 2u;
                    float3 _33733 = asfloat(uint3(heap_ByteAddressBuffer(_33720).Load<uint>(_33723 * 4 + 0), heap_ByteAddressBuffer(_33720).Load<uint>((_33723 + 1u) * 4 + 0), heap_ByteAddressBuffer(_33720).Load<uint>((_33723 + 2u) * 4 + 0)));
                    float _33734 = _33733.x;
                    float _33735 = _33733.y;
                    float _33736 = _33733.z;
                    uint _33737 = 16u + _33716;
                    uint _33741 = min(((_33737 < _33716) ? 16u : _33737), 2147483584u) >> 2u;
                    float3 _33751 = asfloat(uint3(heap_ByteAddressBuffer(_33720).Load<uint>(_33741 * 4 + 0), heap_ByteAddressBuffer(_33720).Load<uint>((_33741 + 1u) * 4 + 0), heap_ByteAddressBuffer(_33720).Load<uint>((_33741 + 2u) * 4 + 0)));
                    float _33752 = _33751.x;
                    uint _33753 = asuint(_33752);
                    float _33754 = _33751.y;
                    float _33755 = _33751.z;
                    uint _33756 = 40u + _33716;
                    uint _33760 = min(((_33756 < _33716) ? 40u : _33756), 2147483584u) >> 2u;
                    float3 _33770 = asfloat(uint3(heap_ByteAddressBuffer(_33720).Load<uint>(_33760 * 4 + 0), heap_ByteAddressBuffer(_33720).Load<uint>((_33760 + 1u) * 4 + 0), heap_ByteAddressBuffer(_33720).Load<uint>((_33760 + 2u) * 4 + 0)));
                    float _33771 = _33770.x;
                    float _33772 = _33770.y;
                    float _33773 = _33770.z;
                    precise float _33786 = 255.0f * _33701;
                    precise float _33789 = 255.0f * _33702;
                    precise float _33792 = 255.0f * _33703;
                    uint _33803 = (uint((_33702 == 0.0f) ? 0.0f : _33789) << 8u) | uint((_33701 == 0.0f) ? 0.0f : _33786);
                    float _33812 = mad(0.0004884005174972116947174072265625f, float(4095u & _33803), -1.0f);
                    bool _33813 = 3u == (7u & asuint(heap_Texture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((_292 >> 2u) * 4 + 0))), NULL_SLOT)).Load(int3(uint2(_248, _249), 0u)).y));
                    float _33814 = mad(0.0004884005174972116947174072265625f, float((((uint((_33703 == 0.0f) ? 0.0f : _33792) << 16u) | _33803) >> 12u) & 4095u), -1.0f);
                    precise float _33816 = 1.0f - abs(_33812);
                    precise float _33819 = _33816 - abs(_33814);
                    precise float _33820 = (-0.0f) - _33819;
                    float _33826 = clamp(((asuint(_33820) & 2147483647u) == 0u) ? _33820 : max(_33820, _33820), 0.0f, 1.0f);
                    precise float _33827 = (-0.0f) - _33826;
                    precise float _33830 = ((0.0f <= _33814) ? _33827 : _33826) + _33814;
                    bool _33832 = 4294967295u == _33690;
                    precise float _33833 = _33830 * _33830;
                    bool _33834 = _33830 == 0.0f;
                    precise float _33836 = ((0.0f <= _33812) ? _33827 : _33826) + _33812;
                    uint _33840 = (WaveGetLaneIndex() & 3u) << 1u;
                    uint _33843 = WaveGetLaneIndex() & 4294967292u;
                    uint _33844 = _33843 | ((177u >> _33840) & 3u);
                    uint _33845 = WaveReadLaneAt(_33620, _33844);
                    uint _33848 = _33843 | ((78u >> _33840) & 3u);
                    uint _33849 = WaveReadLaneAt(_33620, _33848);
                    float _33851 = mad(_19688, _33734, mad(_19687, _33735, _33736));
                    uint _33854 = _33843 | ((27u >> _33840) & 3u);
                    uint _33855 = WaveReadLaneAt(_33620, _33854);
                    float _33857 = rsqrt(mad(_33819, _33819, mad(_33836, _33836, _33834 ? 0.0f : _33833)));
                    uint _33858 = WaveReadLaneAt(_371, _33844);
                    precise float _33859 = _33830 * _33857;
                    bool _33860 = _33857 == 0.0f;
                    float _33862 = (_33834 || _33860) ? 0.0f : _33859;
                    precise float _33863 = _33836 * _33857;
                    precise float _33867 = _33851 * _33862;
                    precise float _33872 = _33857 * _33819;
                    uint _33876 = WaveReadLaneAt(_371, _33854);
                    uint _33877 = WaveReadLaneAt(_371, _33848);
                    precise float _33879 = 1.0f / _19181;
                    uint _33881 = _33832 ? 0u : 1065353216u;
                    bool _33882 = 0.0f <= _33650;
                    precise float _33884 = 1.0f - abs(mad(mad(_19688, _33771, mad(_19687, _33772, _33773)), (_33860 || (_33819 == 0.0f)) ? 0.0f : _33872, mad(mad(_19688, _33752, mad(_19687, _33754, _33755)), ((_33836 == 0.0f) || _33860) ? 0.0f : _33863, ((_33851 == 0.0f) || (_33862 == 0.0f)) ? 0.0f : _33867)));
                    uint _33885 = WaveReadLaneAt(_33881, _33854);
                    uint _33886 = WaveReadLaneAt(_33881, _33848);
                    precise float _33887 = _33884 * _33884;
                    float _33889 = (_33884 == 0.0f) ? 0.0f : _33887;
                    uint _33890 = WaveReadLaneAt(_33881, _33844);
                    uint _33892 = asuint(mad(_33889, 0.01500000059604644775390625f, 0.0199999995529651641845703125f));
                    precise float _33895 = _33655 * _33879;
                    uint _33900 = _33813 ? 1024416809u : _33892;
                    uint _33901 = _33813 ? 1092616192u : asuint(mad(5.0f, _33889, 1.0f));
                    uint4 _33902 = WaveActiveBallot(_33882);
                    uint _33904 = countbits(_33902.x);
                    uint _33921;
                    if (_33904 != 0u)
                    {
                        precise float _33908 = 1.0f / (((_33655 == 0.0f) || (_33879 == 0.0f)) ? 0.0f : _33895);
                        precise float _33910 = 1.0f / float(_33904 & 255u);
                        float _33913 = WaveActiveSum(asfloat(_33882 ? asuint(_33908) : 0u));
                        precise float _33914 = _33913 * _33910;
                        precise float _33919 = 1.0f / (((_33913 == 0.0f) || (_33910 == 0.0f)) ? 0.0f : _33914);
                        _33921 = asuint(_33919);
                    }
                    else
                    {
                        _33921 = 0u;
                    }
                    uint _33923 = (_19122 || _33626) ? 1065353216u : 1082130432u;
                    uint _34579;
                    uint _34580;
                    uint _34581;
                    uint _34582;
                    uint _34583;
                    if (_33832)
                    {
                        _34579 = _33753;
                        _34580 = _33892;
                        _34581 = _33623;
                        _34582 = 0u;
                        _34583 = _33620;
                    }
                    else
                    {
                        uint _33940 = asuint(asfloat(table_lists.Load<uint>((_139 >> 2u) * 4 + 0)));
                        uint _33941 = min(_33940, NULL_SLOT);
                        uint _33950 = asuint(asfloat(view_shifts.Load<uint>((min((min(_33940, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                        uint _33951 = 68u + _33950;
                        float _33958 = asfloat(heap_ByteAddressBuffer(_33941).Load<uint>((min(((_33951 < _33950) ? 68u : _33951), 2147483584u) >> 2u) * 4 + 0));
                        uint _33959 = 72u + _33950;
                        float _33966 = asfloat(heap_ByteAddressBuffer(_33941).Load<uint>((min(((_33959 < _33950) ? 72u : _33959), 2147483584u) >> 2u) * 4 + 0));
                        uint _33967 = 76u + _33950;
                        float _33974 = asfloat(heap_ByteAddressBuffer(_33941).Load<uint>((min(((_33967 < _33950) ? 76u : _33967), 2147483584u) >> 2u) * 4 + 0));
                        uint _33975 = 80u + _33950;
                        float _33982 = asfloat(heap_ByteAddressBuffer(_33941).Load<uint>((min(((_33975 < _33950) ? 80u : _33975), 2147483584u) >> 2u) * 4 + 0));
                        uint _33990 = asuint(asfloat(table_lists.Load<uint>((min(((_104 >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                        uint _33991 = min(_33990, NULL_SLOT);
                        uint _34000 = asuint(asfloat(view_shifts.Load<uint>((min((min(_33990, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                        float4 _34013 = heap_Texture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((min((((_104 + 256u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0))), NULL_SLOT)).Load(int3(uint2(_248, _249), 0u));
                        precise float _34017 = 1.0f / _33958;
                        uint _34018 = 272u + _34000;
                        uint _34026 = 276u + _34000;
                        uint _34034 = 280u + _34000;
                        precise float _34042 = 1.0f / _33966;
                        precise float _34043 = _34013.x + _252;
                        precise float _34044 = _34013.y + _254;
                        precise float _34045 = _33974 * _34043;
                        bool _34046 = _33974 == 0.0f;
                        float _34049 = (_34046 || (_34043 == 0.0f)) ? 0.0f : _34045;
                        precise float _34050 = _33982 * _34044;
                        bool _34051 = _33982 == 0.0f;
                        float _34054 = (_34051 || (_34044 == 0.0f)) ? 0.0f : _34050;
                        float _34055 = mad(_33958, _34049, -0.5f);
                        float _34056 = mad(_33966, _34054, -0.5f);
                        float _34057 = mad(_34049, 2.0f, -1.0f);
                        float _34062 = frac(_34055);
                        float _34064 = (_34062 >= 1.0f) ? 0.999999940395355224609375f : _34062;
                        float _34065 = frac(_34056);
                        float _34067 = (_34065 >= 1.0f) ? 0.999999940395355224609375f : _34065;
                        bool _34069 = abs(mad(_34054, 2.0f, -1.0f)) < 1.0f;
                        precise float _34070 = 1.0f + floor(_34055);
                        precise float _34071 = 1.0f + floor(_34056);
                        bool _34073 = abs(_34057) < 1.0f;
                        precise float _34074 = _34067 * _34064;
                        bool _34075 = _34067 == 0.0f;
                        bool _34076 = _34064 == 0.0f;
                        float _34078 = (_34075 || _34076) ? 0.0f : _34074;
                        precise float _34079 = _34070 * _34017;
                        bool _34080 = _34070 == 0.0f;
                        precise float _34084 = _34071 * _34042;
                        bool _34085 = _34071 == 0.0f;
                        bool _34086 = _34042 == 0.0f;
                        float4 _34092 = heap_Texture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((min((((_104 + 160u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0))), NULL_SLOT)).GatherRed(_61, float2((_34080 || (_34017 == 0.0f)) ? 0.0f : _34079, (_34085 || _34086) ? 0.0f : _34084));
                        uint _34094 = asuint(_34092.x);
                        uint _34096 = asuint(_34092.y);
                        uint _34098 = asuint(_34092.z);
                        uint _34100 = asuint(_34092.w);
                        precise float _34101 = 1.0f - _34067;
                        precise float _34102 = 1.0f - _34064;
                        precise float _34103 = _34101 * _34064;
                        bool _34104 = _34101 == 0.0f;
                        float _34106 = (_34104 || _34076) ? 0.0f : _34103;
                        precise float _34107 = _34101 * _34102;
                        bool _34108 = _34102 == 0.0f;
                        float _34110 = (_34104 || _34108) ? 0.0f : _34107;
                        uint _34111 = asuint(_34110);
                        precise float _34112 = _34102 * _34067;
                        float _34114 = (_34108 || _34075) ? 0.0f : _34112;
                        float _34116 = float(_34100 & 255u);
                        float _34118 = float(_34096 & 255u);
                        float _34120 = float(_34098 & 255u);
                        float _34122 = float(_34094 & 255u);
                        uint _34124 = (_34100 >> 8u) & 15u;
                        uint _34126 = (_34098 >> 8u) & 15u;
                        precise float _34127 = 0.0039215688593685626983642578125f * _34118;
                        float _34129 = (_34118 == 0.0f) ? 0.0f : _34127;
                        precise float _34130 = 0.0039215688593685626983642578125f * _34120;
                        float _34132 = (_34120 == 0.0f) ? 0.0f : _34130;
                        uint _34134 = (_34096 >> 8u) & 15u;
                        precise float _34135 = 0.0039215688593685626983642578125f * _34116;
                        float _34137 = (_34116 == 0.0f) ? 0.0f : _34135;
                        uint _34139 = (_34094 >> 8u) & 15u;
                        precise float _34140 = 0.0039215688593685626983642578125f * _34122;
                        float _34142 = (_34122 == 0.0f) ? 0.0f : _34140;
                        float _34146 = float(_34126 & 255u);
                        precise float _34147 = _34137 * _34137;
                        float _34149 = (_34137 == 0.0f) ? 0.0f : _34147;
                        uint _34150 = asuint(_34149);
                        precise float _34153 = _34142 * _34142;
                        precise float _34158 = _34132 * _34132;
                        float _34160 = (_34132 == 0.0f) ? 0.0f : _34158;
                        precise float _34161 = _34129 * _34129;
                        uint _39592;
                        uint _39594;
                        uint _39596;
                        uint _39598;
                        uint _39600;
                        if (_34069 ? (!_34073) : true)
                        {
                            _39592 = _33753;
                            _39594 = _34150;
                            _39596 = _34111;
                            _39598 = 1065353216u;
                            _39600 = _33620;
                        }
                        else
                        {
                            precise float _34178 = _33974 * _34070;
                            precise float _34181 = _33982 * _34071;
                            precise float _34184 = _252 + _252;
                            uint _34197 = asuint(asfloat(table_lists.Load<uint>((_139 >> 2u) * 4 + 0)));
                            uint _34198 = min(_34197, NULL_SLOT);
                            uint _34207 = asuint(asfloat(view_shifts.Load<uint>((min((min(_34197, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                            uint _34208 = 4u + _34207;
                            float _34215 = asfloat(heap_ByteAddressBuffer(_34198).Load<uint>((min(((_34208 < _34207) ? 4u : _34208), 2147483584u) >> 2u) * 4 + 0));
                            float _34217 = mad(_34184, _33974, -1.0f);
                            float4 _34221 = heap_Texture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((min((((_104 + 224u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0))), NULL_SLOT)).GatherRed(_61, float2((_34046 || _34080) ? 0.0f : _34178, (_34051 || _34085) ? 0.0f : _34181));
                            uint _34230 = asuint(asfloat(table_lists.Load<uint>((_169 >> 2u) * 4 + 0)));
                            bool _34232 = (_34230 >> 31u) != 0u;
                            uint _34235 = _34232 ? (_34230 << 4u) : 0u;
                            uint _34236 = min((_34232 ? HEAP_VIEW_SLOT : _34230), NULL_SLOT);
                            uint _34239 = min(_34235, 2147483584u) >> 2u;
                            float3 _34249 = asfloat(uint3(heap_ByteAddressBuffer(_34236).Load<uint>(_34239 * 4 + 0), heap_ByteAddressBuffer(_34236).Load<uint>((_34239 + 1u) * 4 + 0), heap_ByteAddressBuffer(_34236).Load<uint>((_34239 + 2u) * 4 + 0)));
                            uint _34255 = min((_34235 + 16u), 2147483584u) >> 2u;
                            float3 _34265 = asfloat(uint3(heap_ByteAddressBuffer(_34236).Load<uint>(_34255 * 4 + 0), heap_ByteAddressBuffer(_34236).Load<uint>((_34255 + 1u) * 4 + 0), heap_ByteAddressBuffer(_34236).Load<uint>((_34255 + 2u) * 4 + 0)));
                            uint _34271 = min((_34235 + 32u), 2147483584u) >> 2u;
                            float3 _34281 = asfloat(uint3(heap_ByteAddressBuffer(_34236).Load<uint>(_34271 * 4 + 0), heap_ByteAddressBuffer(_34236).Load<uint>((_34271 + 1u) * 4 + 0), heap_ByteAddressBuffer(_34236).Load<uint>((_34271 + 2u) * 4 + 0)));
                            uint _34287 = min((_34235 + 48u), 2147483584u) >> 2u;
                            float3 _34297 = asfloat(uint3(heap_ByteAddressBuffer(_34236).Load<uint>(_34287 * 4 + 0), heap_ByteAddressBuffer(_34236).Load<uint>((_34287 + 1u) * 4 + 0), heap_ByteAddressBuffer(_34236).Load<uint>((_34287 + 2u) * 4 + 0)));
                            float _34298 = _34297.x;
                            float _34299 = _34297.y;
                            float _34300 = _34297.z;
                            precise float _34301 = _254 + _254;
                            precise float _34302 = 1.0f - mad(_33982, _34044, _34054);
                            precise float _34303 = _34215 * _19174;
                            float _34306 = ((_34215 == 0.0f) || _19179) ? 0.0f : _34303;
                            precise float _34308 = (-0.0f) - _34301;
                            float _34309 = mad(_34308, _33982, 1.0f);
                            precise float _34311 = _34306 * _34042;
                            float _34314 = ((_34306 == 0.0f) || _34086) ? 0.0f : _34311;
                            precise float _34319 = ((((1065353216u | _33901) & 2147483647u) == 0u) ? asfloat(1065353216u & _33901) : max(1.0f, asfloat(_33901))) * asfloat(_19122 ? 1077936128u : 1099956224u);
                            float _34320 = mad(_34217, _33752, mad(_34309, _33754, _33755));
                            float _34321 = mad(_34217, _33734, mad(_34309, _33735, _33736));
                            float _34322 = mad(_34217, _33771, mad(_34309, _33772, _33773));
                            precise float _34323 = _34319 * _34314;
                            float _34327 = ((_34319 == 0.0f) || (_34314 == 0.0f)) ? 0.0f : _34323;
                            float _34331 = mad(_34265.x, _34057, mad(_34265.y, _34302, _34265.z));
                            float _34332 = mad(_34249.x, _34057, mad(_34249.y, _34302, _34249.z));
                            float _34333 = mad(_34281.x, _34057, mad(_34281.y, _34302, _34281.z));
                            float _34335 = abs(_34221.z);
                            precise float _34336 = _34331 * _34335;
                            bool _34337 = _34331 == 0.0f;
                            bool _34338 = _34335 == 0.0f;
                            float _34341 = abs(_34221.w);
                            precise float _34342 = _34331 * _34341;
                            bool _34343 = _34341 == 0.0f;
                            float _34346 = abs(_34221.x);
                            precise float _34347 = _34331 * _34346;
                            bool _34348 = _34346 == 0.0f;
                            float _34351 = abs(_34221.y);
                            precise float _34352 = _34331 * _34351;
                            bool _34353 = _34351 == 0.0f;
                            precise float _34356 = _34332 * _34335;
                            bool _34357 = _34332 == 0.0f;
                            precise float _34360 = (-0.0f) - ((_34337 || _34338) ? 0.0f : _34336);
                            precise float _34362 = _34332 * _34341;
                            precise float _34365 = _34332 * _34346;
                            precise float _34368 = _34332 * _34351;
                            precise float _34371 = (-0.0f) - ((_34337 || _34343) ? 0.0f : _34342);
                            precise float _34373 = (-0.0f) - ((_34337 || _34348) ? 0.0f : _34347);
                            precise float _34375 = (-0.0f) - ((_34337 || _34353) ? 0.0f : _34352);
                            precise float _34377 = _34333 * _34335;
                            bool _34378 = _34333 == 0.0f;
                            precise float _34381 = _34299 + mad(_34321, _19746, _34360);
                            precise float _34382 = (-0.0f) - ((_34357 || _34338) ? 0.0f : _34356);
                            precise float _34384 = _34333 * _34341;
                            precise float _34387 = _34333 * _34346;
                            precise float _34390 = (-0.0f) - ((_34357 || _34353) ? 0.0f : _34368);
                            precise float _34392 = _34299 + mad(_34321, _19746, _34375);
                            precise float _34393 = _34333 * _34351;
                            precise float _34396 = (-0.0f) - ((_34357 || _34343) ? 0.0f : _34362);
                            precise float _34398 = (-0.0f) - ((_34357 || _34348) ? 0.0f : _34365);
                            precise float _34400 = _34298 + mad(_34320, _19746, _34382);
                            precise float _34401 = _34299 + mad(_34321, _19746, _34373);
                            precise float _34402 = (-0.0f) - asfloat(heap_ByteAddressBuffer(_33991).Load<uint>((min(((_34026 < _34000) ? 276u : _34026), 2147483584u) >> 2u) * 4 + 0));
                            precise float _34403 = _34402 * _34381;
                            bool _34404 = _34402 == 0.0f;
                            bool _34405 = _34381 == 0.0f;
                            precise float _34408 = _34381 * _34381;
                            precise float _34410 = (-0.0f) - ((_34378 || _34338) ? 0.0f : _34377);
                            precise float _34412 = _34299 + mad(_34321, _19746, _34371);
                            precise float _34413 = (-0.0f) - ((_34378 || _34343) ? 0.0f : _34384);
                            precise float _34415 = (-0.0f) - ((_34378 || _34348) ? 0.0f : _34387);
                            precise float _34417 = (-0.0f) - ((_34378 || _34353) ? 0.0f : _34393);
                            precise float _34419 = _34402 * _34392;
                            bool _34420 = _34392 == 0.0f;
                            precise float _34423 = _34298 + mad(_34320, _19746, _34390);
                            precise float _34424 = _34392 * _34392;
                            precise float _34426 = _34300 + mad(_34322, _19746, _34410);
                            precise float _34427 = (-0.0f) - asfloat(heap_ByteAddressBuffer(_33991).Load<uint>((min(((_34018 < _34000) ? 272u : _34018), 2147483584u) >> 2u) * 4 + 0));
                            precise float _34430 = _34298 + mad(_34320, _19746, _34398);
                            precise float _34431 = _34402 * _34412;
                            bool _34432 = _34412 == 0.0f;
                            precise float _34435 = _34298 + mad(_34320, _19746, _34396);
                            precise float _34436 = _34412 * _34412;
                            precise float _34438 = _34300 + mad(_34322, _19746, _34415);
                            precise float _34439 = _34402 * _34401;
                            bool _34440 = _34401 == 0.0f;
                            precise float _34443 = _34401 * _34401;
                            precise float _34445 = _34300 + mad(_34322, _19746, _34417);
                            precise float _34448 = _34300 + mad(_34322, _19746, _34413);
                            precise float _34451 = (-0.0f) - asfloat(heap_ByteAddressBuffer(_33991).Load<uint>((min(((_34034 < _34000) ? 280u : _34034), 2147483584u) >> 2u) * 4 + 0));
                            float _34452 = mad(_34451, _34426, mad(_34427, _34400, (_34404 || _34405) ? 0.0f : _34403));
                            float _34456 = mad(_34451, _34445, mad(_34427, _34423, (_34404 || _34420) ? 0.0f : _34419));
                            precise float _34458 = (-0.0f) - _34452;
                            float _34460 = mad(_34451, _34448, mad(_34427, _34435, (_34404 || _34432) ? 0.0f : _34431));
                            float _34462 = mad(_34451, _34438, mad(_34427, _34430, (_34404 || _34440) ? 0.0f : _34439));
                            precise float _34464 = (-0.0f) - _34456;
                            precise float _34467 = (-0.0f) - _34460;
                            precise float _34469 = (-0.0f) - _34462;
                            float _34471 = sqrt(mad(_34464, _34456, mad(_34445, _34445, mad(_34423, _34423, _34420 ? 0.0f : _34424))));
                            float _34491 = asfloat((_34069 && (_34073 && ((0u != _34126) && (sqrt(mad(_34458, _34452, mad(_34426, _34426, mad(_34400, _34400, _34405 ? 0.0f : _34408)))) < _34327)))) ? 1065353216u : 0u);
                            precise float _34492 = _34106 * _34491;
                            float _34496 = ((_34106 == 0.0f) || (_34491 == 0.0f)) ? 0.0f : _34492;
                            float _34501 = asfloat((_34069 && (_34073 && ((0u != _34134) && (_34471 < _34327)))) ? 1065353216u : 0u);
                            precise float _34502 = _34078 * _34501;
                            float _34506 = ((_34078 == 0.0f) || (_34501 == 0.0f)) ? 0.0f : _34502;
                            float _34507 = asfloat((_34069 && (_34073 && ((0u != _34124) && (sqrt(mad(_34467, _34460, mad(_34448, _34448, mad(_34435, _34435, _34432 ? 0.0f : _34436)))) < _34327)))) ? 1065353216u : 0u);
                            precise float _34509 = _34110 * _34507;
                            float _34513 = ((_34110 == 0.0f) || (_34507 == 0.0f)) ? 0.0f : _34509;
                            float _34514 = asfloat((_34069 && (_34073 && ((0u != _34139) && (sqrt(mad(_34469, _34462, mad(_34438, _34438, mad(_34430, _34430, _34440 ? 0.0f : _34443)))) < _34327)))) ? 1065353216u : 0u);
                            precise float _34516 = _34114 * _34514;
                            float _34520 = ((_34114 == 0.0f) || (_34514 == 0.0f)) ? 0.0f : _34516;
                            precise float _34521 = mad(_34110, _34507, _34496) + mad(_34114, _34514, _34506);
                            uint _39591;
                            uint _39593;
                            uint _39595;
                            uint _39597;
                            uint _39599;
                            if (9.9999997473787516355514526367188e-05f < _34521)
                            {
                                precise float _34523 = 1.0f / _34521;
                                precise float _34524 = _34523 * _34496;
                                bool _34525 = _34523 == 0.0f;
                                float _34528 = (_34525 || (_34496 == 0.0f)) ? 0.0f : _34524;
                                precise float _34529 = _34523 * _34513;
                                float _34532 = (_34525 || (_34513 == 0.0f)) ? 0.0f : _34529;
                                precise float _34533 = _34523 * _34506;
                                float _34536 = (_34525 || (_34506 == 0.0f)) ? 0.0f : _34533;
                                precise float _34537 = _34523 * _34520;
                                float _34540 = (_34525 || (_34520 == 0.0f)) ? 0.0f : _34537;
                                precise float _34542 = _34146 * _34528;
                                bool _34544 = _34528 == 0.0f;
                                precise float _34547 = _34160 * _34528;
                                float _34556 = mad((_34142 == 0.0f) ? 0.0f : _34153, _34540, mad((_34129 == 0.0f) ? 0.0f : _34161, _34536, mad(_34149, _34532, ((_34160 == 0.0f) || _34544) ? 0.0f : _34547)));
                                precise float _34557 = 1.0f + mad(float(_34139 & 255u), _34540, mad(float(_34134 & 255u), _34536, mad(float(_34124 & 255u), _34532, ((_34146 == 0.0f) || _34544) ? 0.0f : _34542)));
                                uint _34561 = asuint(_34557) | _33923;
                                float _34565 = ((_34561 & 2147483647u) == 0u) ? asfloat(_34561) : min(_34557, asfloat(_33923));
                                uint _34566 = asuint(_34565);
                                precise float _34568 = asfloat(_33620) - _34556;
                                precise float _34576 = 1.0f / ((((1065353216u | _34566) & 2147483647u) == 0u) ? asfloat(1065353216u & _34566) : max(1.0f, _34565));
                                _39591 = asuint(_34540);
                                _39593 = _34150;
                                _39595 = _34111;
                                _39597 = _34566;
                                _39599 = asuint(mad(_34576, _34568, _34556));
                            }
                            else
                            {
                                _39591 = asuint(_34471);
                                _39593 = _34150;
                                _39595 = _34111;
                                _39597 = 1065353216u;
                                _39599 = _33620;
                            }
                            _39592 = _39591;
                            _39594 = _39593;
                            _39596 = _39595;
                            _39598 = _39597;
                            _39600 = _39599;
                        }
                        _34579 = _39592;
                        _34580 = _39594;
                        _34581 = _39596;
                        _34582 = _39598;
                        _34583 = _39600;
                    }
                    uint _34587 = min((((_104 + 352u) >> 5u) << 2u), 2147483584u);
                    float _34588 = asfloat(_34582);
                    float _34589 = WaveActiveMin(_34588);
                    uint _34590 = asuint(_34589);
                    float _34599 = asfloat(_33921);
                    precise float _34600 = _34599 + _34599;
                    precise float _34602 = 1.0f / ((((_34590 | 1065353216u) & 2147483647u) == 0u) ? asfloat(_34590 & 1065353216u) : max(_34589, 1.0f));
                    precise float _34605 = 0.5f + _34588;
                    uint _34606 = (0.000244140625f <= asfloat(_34583)) ? _34583 : 0u;
                    uint _34609 = ((uint(countbits(_33630.x) != 0u) != 0u) ? ((0u != _19540) || _33832) : _33832) ? asuint(_34600) : _33921;
                    uint _34610 = uint(_34605);
                    float _34611 = asfloat(_34606);
                    uint _34613 = WaveReadLaneFirst(_34606);
                    float _34622 = (((1073741824u | _34609) & 2147483647u) == 0u) ? asfloat(1073741824u & _34609) : max(2.0f, asfloat(_34609));
                    precise float _34627 = _34602 * _34622;
                    uint4 _34635 = WaveActiveBallot(!(asfloat(_34613) == _34611));
                    bool _34641 = ((countbits(_34635.x) != 0u) ? 0u : 1u) != 0u;
                    uint _34643 = WaveReadLaneFirst(asuint(((_34602 == 0.0f) || (_34622 == 0.0f)) ? 0.0f : _34627));
                    heap_RWTexture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((_34587 >> 2u) * 4 + 0))), NULL_SLOT))[uint2(_248, _249)] = asfloat((((15u < _34610) ? 15u : _34610) << 8u) | uint(mad(255.0f, sqrt(_34611), 0.5f))).xxxx;
                    uint _34678 = asuint(asfloat(table_lists.Load<uint>((_139 >> 2u) * 4 + 0)));
                    uint _34679 = min(_34678, NULL_SLOT);
                    uint _34688 = asuint(asfloat(view_shifts.Load<uint>((min((min(_34678, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                    uint _34689 = 4u + _34688;
                    float _34696 = asfloat(heap_ByteAddressBuffer(_34679).Load<uint>((min(((_34689 < _34688) ? 4u : _34689), 2147483584u) >> 2u) * 4 + 0));
                    uint _34697 = 8u + _34688;
                    float _34704 = asfloat(heap_ByteAddressBuffer(_34679).Load<uint>((min(((_34697 < _34688) ? 8u : _34697), 2147483584u) >> 2u) * 4 + 0));
                    uint _34705 = 12u + _34688;
                    uint _34719 = asuint(heap_Texture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((_292 >> 2u) * 4 + 0))), NULL_SLOT)).Load(int3(uint2(_19182, _19183), 0u)).y);
                    precise float _34720 = asfloat(heap_ByteAddressBuffer(_34679).Load<uint>((min(((_34705 < _34688) ? 12u : _34705), 2147483584u) >> 2u) * 4 + 0)) + 1.0f;
                    precise float _34721 = _34720 - heap_Texture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((_278 >> 2u) * 4 + 0))), NULL_SLOT)).Load(int3(uint2(_19182, _19183), 0u)).x;
                    uint _34724 = 7u & _34719;
                    precise float _34725 = 1.0f / _34721;
                    uint _34726 = 1u & (_34719 >> 6u);
                    precise float _34730 = _34704 * _34725;
                    bool _34731 = _34704 == 0.0f;
                    float _34734 = (_34731 || (_34725 == 0.0f)) ? 0.0f : _34730;
                    precise float _34737 = (-0.0f) - _34734;
                    float _34738 = ((1u == (3u & _34719)) || ((2u == _34724) || (1u == _34726))) ? _34737 : _34734;
                    uint _34766;
                    uint _34767;
                    uint _34768;
                    if (_33832)
                    {
                        precise float _34740 = 1.0f / abs(_34738);
                        precise float _34741 = (-0.0f) - _19746;
                        float _34742 = mad(_34741, _34740, 1.0f);
                        uint _34743 = asuint(_34742);
                        bool _34745 = 0.0199999995529651641845703125f > abs(_34742);
                        _34766 = _34745 ? ((_34745 && ((_34745 ? ((_34745 ? ((_34745 && (0.0f > _34738)) ? 4294967295u : 0u) : 4294967295u) + uint(_34745 && (0.0f < _34738))) : 4294967295u) != (_34745 ? ((_34745 ? (_19122 ? 4294967295u : 0u) : _34743) + uint(_34745 && (0.0f < _370))) : _34743))) ? 4294967295u : 0u) : 4294967295u;
                        _34767 = 0u;
                        _34768 = _33620;
                    }
                    else
                    {
                        _34766 = _34724;
                        _34767 = _34726;
                        _34768 = _34581;
                    }
                    uint _35502;
                    uint _35503;
                    uint _35504;
                    uint _35505;
                    uint _35506;
                    if (_33832)
                    {
                        _35502 = _34766;
                        _35503 = _34767;
                        _35504 = _34579;
                        _35505 = _34580;
                        _35506 = _34768;
                    }
                    else
                    {
                        uint _34786 = asuint(asfloat(table_lists.Load<uint>((_139 >> 2u) * 4 + 0)));
                        uint _34787 = min(_34786, NULL_SLOT);
                        uint _34796 = asuint(asfloat(view_shifts.Load<uint>((min((min(_34786, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                        uint _34797 = 68u + _34796;
                        float _34804 = asfloat(heap_ByteAddressBuffer(_34787).Load<uint>((min(((_34797 < _34796) ? 68u : _34797), 2147483584u) >> 2u) * 4 + 0));
                        uint _34805 = 72u + _34796;
                        float _34812 = asfloat(heap_ByteAddressBuffer(_34787).Load<uint>((min(((_34805 < _34796) ? 72u : _34805), 2147483584u) >> 2u) * 4 + 0));
                        uint _34813 = 76u + _34796;
                        float _34820 = asfloat(heap_ByteAddressBuffer(_34787).Load<uint>((min(((_34813 < _34796) ? 76u : _34813), 2147483584u) >> 2u) * 4 + 0));
                        uint _34821 = 80u + _34796;
                        float _34828 = asfloat(heap_ByteAddressBuffer(_34787).Load<uint>((min(((_34821 < _34796) ? 80u : _34821), 2147483584u) >> 2u) * 4 + 0));
                        uint _34836 = asuint(asfloat(table_lists.Load<uint>((min(((_104 >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                        uint _34837 = min(_34836, NULL_SLOT);
                        uint _34846 = asuint(asfloat(view_shifts.Load<uint>((min((min(_34836, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                        precise float _34860 = 0.5f + float(_19183);
                        precise float _34861 = 0.5f + float(_19182);
                        float4 _34862 = heap_Texture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((min((((_104 + 256u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0))), NULL_SLOT)).Load(int3(uint2(_19182, _19183), 0u));
                        precise float _34866 = 1.0f / _34804;
                        uint _34867 = 272u + _34846;
                        uint _34875 = 276u + _34846;
                        uint _34883 = 280u + _34846;
                        precise float _34891 = 1.0f / _34812;
                        precise float _34892 = _34862.x + _34861;
                        precise float _34893 = _34862.y + _34860;
                        precise float _34894 = _34820 * _34892;
                        bool _34895 = _34820 == 0.0f;
                        float _34898 = (_34895 || (_34892 == 0.0f)) ? 0.0f : _34894;
                        precise float _34899 = _34828 * _34893;
                        bool _34900 = _34828 == 0.0f;
                        float _34903 = (_34900 || (_34893 == 0.0f)) ? 0.0f : _34899;
                        float _34904 = mad(_34804, _34898, -0.5f);
                        float _34905 = mad(_34812, _34903, -0.5f);
                        float _34906 = mad(_34898, 2.0f, -1.0f);
                        float _34911 = frac(_34905);
                        float _34913 = (_34911 >= 1.0f) ? 0.999999940395355224609375f : _34911;
                        float _34914 = frac(_34904);
                        float _34916 = (_34914 >= 1.0f) ? 0.999999940395355224609375f : _34914;
                        bool _34918 = abs(mad(_34903, 2.0f, -1.0f)) < 1.0f;
                        precise float _34919 = 1.0f + floor(_34904);
                        precise float _34920 = 1.0f + floor(_34905);
                        precise float _34921 = 1.0f - _34913;
                        bool _34923 = abs(_34906) < 1.0f;
                        precise float _34924 = _34919 * _34866;
                        bool _34925 = _34919 == 0.0f;
                        precise float _34929 = _34920 * _34891;
                        bool _34930 = _34920 == 0.0f;
                        bool _34931 = _34891 == 0.0f;
                        precise float _34934 = 1.0f - _34916;
                        precise float _34935 = _34921 * _34916;
                        bool _34936 = _34921 == 0.0f;
                        bool _34937 = _34916 == 0.0f;
                        float _34939 = (_34936 || _34937) ? 0.0f : _34935;
                        float4 _34943 = heap_Texture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((min((((_104 + 160u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0))), NULL_SLOT)).GatherRed(_61, float2((_34925 || (_34866 == 0.0f)) ? 0.0f : _34924, (_34930 || _34931) ? 0.0f : _34929));
                        uint _34945 = asuint(_34943.x);
                        uint _34947 = asuint(_34943.y);
                        uint _34949 = asuint(_34943.z);
                        uint _34951 = asuint(_34943.w);
                        precise float _34952 = _34913 * _34916;
                        bool _34953 = _34913 == 0.0f;
                        float _34955 = (_34953 || _34937) ? 0.0f : _34952;
                        precise float _34956 = _34921 * _34934;
                        bool _34957 = _34934 == 0.0f;
                        float _34959 = (_34936 || _34957) ? 0.0f : _34956;
                        precise float _34961 = _34934 * _34913;
                        float _34963 = (_34957 || _34953) ? 0.0f : _34961;
                        float _34965 = float(_34951 & 255u);
                        float _34967 = float(_34949 & 255u);
                        float _34969 = float(_34945 & 255u);
                        float _34971 = float(_34947 & 255u);
                        uint _34973 = (_34949 >> 8u) & 15u;
                        precise float _34974 = 0.0039215688593685626983642578125f * _34965;
                        float _34976 = (_34965 == 0.0f) ? 0.0f : _34974;
                        uint _34978 = (_34945 >> 8u) & 15u;
                        uint _34980 = (_34947 >> 8u) & 15u;
                        precise float _34981 = 0.0039215688593685626983642578125f * _34967;
                        float _34983 = (_34967 == 0.0f) ? 0.0f : _34981;
                        uint _34985 = (_34951 >> 8u) & 15u;
                        precise float _34986 = 0.0039215688593685626983642578125f * _34969;
                        float _34988 = (_34969 == 0.0f) ? 0.0f : _34986;
                        precise float _34989 = 0.0039215688593685626983642578125f * _34971;
                        float _34991 = (_34971 == 0.0f) ? 0.0f : _34989;
                        float _34993 = float(_34973 & 255u);
                        precise float _34994 = _34983 * _34983;
                        float _34996 = (_34983 == 0.0f) ? 0.0f : _34994;
                        precise float _34999 = _34988 * _34988;
                        float _35001 = (_34988 == 0.0f) ? 0.0f : _34999;
                        precise float _35007 = _34976 * _34976;
                        precise float _35010 = _34991 * _34991;
                        float _35012 = (_34991 == 0.0f) ? 0.0f : _35010;
                        uint _35478;
                        uint _35479;
                        uint _35480;
                        uint _35481;
                        if (_34918 ? (!_34923) : true)
                        {
                            _35478 = 1065353216u;
                            _35479 = asuint(_34959);
                            _35480 = 4294967295u;
                            _35481 = _33620;
                        }
                        else
                        {
                            precise float _35028 = _34820 * _34919;
                            precise float _35031 = _34828 * _34920;
                            precise float _35034 = _34696 + _34696;
                            precise float _35036 = _34860 + _34860;
                            precise float _35037 = 1.0f - mad(_34828, _34893, _34903);
                            float _35038 = abs(_34738);
                            precise float _35039 = _35038 * _35034;
                            float _35043 = ((_35038 == 0.0f) || (_35034 == 0.0f)) ? 0.0f : _35039;
                            uint _35052 = asuint(asfloat(table_lists.Load<uint>((_169 >> 2u) * 4 + 0)));
                            bool _35054 = (_35052 >> 31u) != 0u;
                            uint _35057 = _35054 ? (_35052 << 4u) : 0u;
                            uint _35058 = min((_35054 ? HEAP_VIEW_SLOT : _35052), NULL_SLOT);
                            uint _35061 = min(_35057, 2147483584u) >> 2u;
                            float3 _35071 = asfloat(uint3(heap_ByteAddressBuffer(_35058).Load<uint>(_35061 * 4 + 0), heap_ByteAddressBuffer(_35058).Load<uint>((_35061 + 1u) * 4 + 0), heap_ByteAddressBuffer(_35058).Load<uint>((_35061 + 2u) * 4 + 0)));
                            uint _35077 = min((_35057 + 16u), 2147483584u) >> 2u;
                            float3 _35087 = asfloat(uint3(heap_ByteAddressBuffer(_35058).Load<uint>(_35077 * 4 + 0), heap_ByteAddressBuffer(_35058).Load<uint>((_35077 + 1u) * 4 + 0), heap_ByteAddressBuffer(_35058).Load<uint>((_35077 + 2u) * 4 + 0)));
                            uint _35093 = min((_35057 + 32u), 2147483584u) >> 2u;
                            float3 _35103 = asfloat(uint3(heap_ByteAddressBuffer(_35058).Load<uint>(_35093 * 4 + 0), heap_ByteAddressBuffer(_35058).Load<uint>((_35093 + 1u) * 4 + 0), heap_ByteAddressBuffer(_35058).Load<uint>((_35093 + 2u) * 4 + 0)));
                            uint _35109 = min((_35057 + 48u), 2147483584u) >> 2u;
                            float3 _35119 = asfloat(uint3(heap_ByteAddressBuffer(_35058).Load<uint>(_35109 * 4 + 0), heap_ByteAddressBuffer(_35058).Load<uint>((_35109 + 1u) * 4 + 0), heap_ByteAddressBuffer(_35058).Load<uint>((_35109 + 2u) * 4 + 0)));
                            float _35120 = _35119.x;
                            float _35121 = _35119.y;
                            float _35122 = _35119.z;
                            uint _35127 = asuint(asfloat(table_lists.Load<uint>((_139 >> 2u) * 4 + 0)));
                            uint _35128 = min(_35127, NULL_SLOT);
                            uint _35137 = asuint(asfloat(view_shifts.Load<uint>((min((min(_35127, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                            uint _35138 = 16u + _35137;
                            uint _35146 = 20u + _35137;
                            uint _35154 = 24u + _35137;
                            uint _35162 = 28u + _35137;
                            uint _35170 = 32u + _35137;
                            uint _35178 = 36u + _35137;
                            uint _35186 = 40u + _35137;
                            uint _35194 = 44u + _35137;
                            uint _35202 = 48u + _35137;
                            precise float _35210 = _34861 + _34861;
                            precise float _35211 = (-0.0f) - _35036;
                            float _35212 = mad(_35211, _34828, 1.0f);
                            float4 _35224 = heap_Texture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((min((((_104 + 224u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0))), NULL_SLOT)).GatherRed(_61, float2((_34895 || _34925) ? 0.0f : _35028, (_34900 || _34930) ? 0.0f : _35031));
                            float _35229 = mad(_35210, _34820, -1.0f);
                            precise float _35231 = _35043 * _34891;
                            float _35234 = ((_35043 == 0.0f) || _34931) ? 0.0f : _35231;
                            float _35240 = mad(_35087.x, _34906, mad(_35087.y, _35037, _35087.z));
                            float _35241 = mad(_35071.x, _34906, mad(_35071.y, _35037, _35071.z));
                            float _35243 = mad(_35103.x, _34906, mad(_35103.y, _35037, _35103.z));
                            precise float _35245 = ((((1065353216u | _33901) & 2147483647u) == 0u) ? asfloat(1065353216u & _33901) : max(1.0f, asfloat(_33901))) * asfloat((_34918 && (_34923 && (0.0f > _34738))) ? 1077936128u : 1099956224u);
                            float _35246 = mad(asfloat(heap_ByteAddressBuffer(_35128).Load<uint>((min(((_35162 < _35137) ? 28u : _35162), 2147483584u) >> 2u) * 4 + 0)), _35229, mad(_35212, asfloat(heap_ByteAddressBuffer(_35128).Load<uint>((min(((_35170 < _35137) ? 32u : _35170), 2147483584u) >> 2u) * 4 + 0)), asfloat(heap_ByteAddressBuffer(_35128).Load<uint>((min(((_35178 < _35137) ? 36u : _35178), 2147483584u) >> 2u) * 4 + 0))));
                            float _35247 = mad(asfloat(heap_ByteAddressBuffer(_35128).Load<uint>((min(((_35138 < _35137) ? 16u : _35138), 2147483584u) >> 2u) * 4 + 0)), _35229, mad(_35212, asfloat(heap_ByteAddressBuffer(_35128).Load<uint>((min(((_35146 < _35137) ? 20u : _35146), 2147483584u) >> 2u) * 4 + 0)), asfloat(heap_ByteAddressBuffer(_35128).Load<uint>((min(((_35154 < _35137) ? 24u : _35154), 2147483584u) >> 2u) * 4 + 0))));
                            float _35248 = mad(asfloat(heap_ByteAddressBuffer(_35128).Load<uint>((min(((_35186 < _35137) ? 40u : _35186), 2147483584u) >> 2u) * 4 + 0)), _35229, mad(_35212, asfloat(heap_ByteAddressBuffer(_35128).Load<uint>((min(((_35194 < _35137) ? 44u : _35194), 2147483584u) >> 2u) * 4 + 0)), asfloat(heap_ByteAddressBuffer(_35128).Load<uint>((min(((_35202 < _35137) ? 48u : _35202), 2147483584u) >> 2u) * 4 + 0))));
                            precise float _35250 = _35245 * _35234;
                            float _35254 = ((_35245 == 0.0f) || (_35234 == 0.0f)) ? 0.0f : _35250;
                            float _35255 = abs(_35224.z);
                            precise float _35256 = _35240 * _35255;
                            bool _35257 = _35240 == 0.0f;
                            bool _35258 = _35255 == 0.0f;
                            float _35261 = abs(_35224.y);
                            precise float _35262 = _35240 * _35261;
                            bool _35263 = _35261 == 0.0f;
                            float _35266 = abs(_35224.w);
                            precise float _35267 = _35240 * _35266;
                            bool _35268 = _35266 == 0.0f;
                            precise float _35271 = _35241 * _35255;
                            bool _35272 = _35241 == 0.0f;
                            float _35275 = abs(_35224.x);
                            precise float _35276 = _35240 * _35275;
                            bool _35277 = _35275 == 0.0f;
                            precise float _35280 = (-0.0f) - ((_35257 || _35258) ? 0.0f : _35256);
                            precise float _35282 = (-0.0f) - ((_35257 || _35263) ? 0.0f : _35262);
                            precise float _35284 = _35241 * _35261;
                            precise float _35287 = _35241 * _35266;
                            precise float _35290 = (-0.0f) - ((_35257 || _35268) ? 0.0f : _35267);
                            precise float _35292 = (-0.0f) - ((_35257 || _35277) ? 0.0f : _35276);
                            precise float _35294 = _35243 * _35255;
                            bool _35295 = _35243 == 0.0f;
                            precise float _35298 = (-0.0f) - ((_35272 || _35258) ? 0.0f : _35271);
                            precise float _35300 = _35243 * _35261;
                            precise float _35303 = _35121 + mad(_35246, _35038, _35280);
                            precise float _35304 = (-0.0f) - ((_35272 || _35263) ? 0.0f : _35284);
                            precise float _35306 = _35241 * _35275;
                            precise float _35309 = _35121 + mad(_35246, _35038, _35282);
                            precise float _35310 = _35243 * _35266;
                            precise float _35313 = (-0.0f) - ((_35272 || _35268) ? 0.0f : _35287);
                            precise float _35315 = _35121 + mad(_35246, _35038, _35290);
                            precise float _35316 = (-0.0f) - ((_35295 || _35258) ? 0.0f : _35294);
                            precise float _35318 = (-0.0f) - ((_35295 || _35263) ? 0.0f : _35300);
                            precise float _35320 = (-0.0f) - asfloat(heap_ByteAddressBuffer(_34837).Load<uint>((min(((_34875 < _34846) ? 276u : _34875), 2147483584u) >> 2u) * 4 + 0));
                            precise float _35321 = _35320 * _35303;
                            bool _35322 = _35320 == 0.0f;
                            bool _35323 = _35303 == 0.0f;
                            precise float _35326 = _35120 + mad(_35247, _35038, _35298);
                            precise float _35327 = _35303 * _35303;
                            precise float _35329 = _35243 * _35275;
                            precise float _35332 = (-0.0f) - ((_35272 || _35277) ? 0.0f : _35306);
                            precise float _35334 = _35120 + mad(_35247, _35038, _35304);
                            precise float _35335 = _35320 * _35309;
                            bool _35336 = _35309 == 0.0f;
                            precise float _35339 = _35309 * _35309;
                            precise float _35341 = _35121 + mad(_35246, _35038, _35292);
                            precise float _35342 = (-0.0f) - ((_35295 || _35268) ? 0.0f : _35310);
                            precise float _35344 = _35320 * _35315;
                            bool _35345 = _35315 == 0.0f;
                            precise float _35348 = _35120 + mad(_35247, _35038, _35313);
                            precise float _35349 = _35315 * _35315;
                            precise float _35351 = (-0.0f) - ((_35295 || _35277) ? 0.0f : _35329);
                            precise float _35353 = _35120 + mad(_35247, _35038, _35332);
                            precise float _35354 = _35320 * _35341;
                            bool _35355 = _35341 == 0.0f;
                            precise float _35358 = _35341 * _35341;
                            precise float _35360 = _35122 + mad(_35248, _35038, _35316);
                            precise float _35361 = (-0.0f) - asfloat(heap_ByteAddressBuffer(_34837).Load<uint>((min(((_34867 < _34846) ? 272u : _34867), 2147483584u) >> 2u) * 4 + 0));
                            precise float _35364 = _35122 + mad(_35248, _35038, _35318);
                            precise float _35367 = _35122 + mad(_35248, _35038, _35342);
                            precise float _35370 = (-0.0f) - asfloat(heap_ByteAddressBuffer(_34837).Load<uint>((min(((_34883 < _34846) ? 280u : _34883), 2147483584u) >> 2u) * 4 + 0));
                            float _35371 = mad(_35370, _35360, mad(_35361, _35326, (_35322 || _35323) ? 0.0f : _35321));
                            precise float _35373 = _35122 + mad(_35248, _35038, _35351);
                            float _35376 = mad(_35370, _35364, mad(_35361, _35334, (_35322 || _35336) ? 0.0f : _35335));
                            float _35378 = mad(_35370, _35367, mad(_35361, _35348, (_35322 || _35345) ? 0.0f : _35344));
                            float _35380 = mad(_35370, _35373, mad(_35361, _35353, (_35322 || _35355) ? 0.0f : _35354));
                            precise float _35382 = (-0.0f) - _35371;
                            precise float _35384 = (-0.0f) - _35376;
                            precise float _35386 = (-0.0f) - _35378;
                            precise float _35388 = (-0.0f) - _35380;
                            float _35401 = asfloat((_34918 && (_34923 && ((0u != _34973) && (sqrt(mad(_35382, _35371, mad(_35360, _35360, mad(_35326, _35326, _35323 ? 0.0f : _35327)))) < _35254)))) ? 1065353216u : 0u);
                            precise float _35402 = _34939 * _35401;
                            float _35406 = ((_34939 == 0.0f) || (_35401 == 0.0f)) ? 0.0f : _35402;
                            float _35416 = asfloat((_34918 && (_34923 && ((0u != _34980) && (sqrt(mad(_35384, _35376, mad(_35364, _35364, mad(_35334, _35334, _35336 ? 0.0f : _35339)))) < _35254)))) ? 1065353216u : 0u);
                            precise float _35417 = _34955 * _35416;
                            float _35421 = ((_34955 == 0.0f) || (_35416 == 0.0f)) ? 0.0f : _35417;
                            float _35426 = asfloat((_34918 && (_34923 && ((0u != _34985) && (sqrt(mad(_35386, _35378, mad(_35367, _35367, mad(_35348, _35348, _35345 ? 0.0f : _35349)))) < _35254)))) ? 1065353216u : 0u);
                            precise float _35428 = _34959 * _35426;
                            float _35432 = ((_34959 == 0.0f) || (_35426 == 0.0f)) ? 0.0f : _35428;
                            float _35433 = asfloat((_34918 && (_34923 && ((0u != _34978) && (sqrt(mad(_35388, _35380, mad(_35373, _35373, mad(_35353, _35353, _35355 ? 0.0f : _35358)))) < _35254)))) ? 1065353216u : 0u);
                            precise float _35435 = _34963 * _35433;
                            float _35439 = ((_34963 == 0.0f) || (_35433 == 0.0f)) ? 0.0f : _35435;
                            uint _35440 = asuint(_35439);
                            precise float _35441 = mad(_34959, _35426, _35406) + mad(_34963, _35433, _35421);
                            uint _39587;
                            uint _39588;
                            uint _39589;
                            uint _39590;
                            if (9.9999997473787516355514526367188e-05f < _35441)
                            {
                                precise float _35443 = 1.0f / _35441;
                                precise float _35444 = _35443 * _35406;
                                bool _35445 = _35443 == 0.0f;
                                float _35448 = (_35445 || (_35406 == 0.0f)) ? 0.0f : _35444;
                                precise float _35449 = _35443 * _35432;
                                float _35452 = (_35445 || (_35432 == 0.0f)) ? 0.0f : _35449;
                                precise float _35453 = _35443 * _35421;
                                float _35456 = (_35445 || (_35421 == 0.0f)) ? 0.0f : _35453;
                                precise float _35457 = _34993 * _35448;
                                bool _35459 = _35448 == 0.0f;
                                precise float _35462 = _34996 * _35448;
                                precise float _35468 = _35443 * _35439;
                                float _35471 = (_35445 || (_35439 == 0.0f)) ? 0.0f : _35468;
                                _39587 = asuint(mad(float(_34978 & 255u), _35471, mad(float(_34980 & 255u), _35456, mad(float(_34985 & 255u), _35452, ((_34993 == 0.0f) || _35459) ? 0.0f : _35457))));
                                _39588 = _35440;
                                _39589 = 0u;
                                _39590 = asuint(mad(_35001, _35471, mad(_35012, _35456, mad((_34976 == 0.0f) ? 0.0f : _35007, _35452, ((_34996 == 0.0f) || _35459) ? 0.0f : _35462))));
                            }
                            else
                            {
                                _39587 = 1065353216u;
                                _39588 = _35440;
                                _39589 = 4294967295u;
                                _39590 = _33620;
                            }
                            _35478 = _39587;
                            _35479 = _39588;
                            _35480 = _39589;
                            _35481 = _39590;
                        }
                        bool _35482 = 4294967295u == _35480;
                        precise float _35485 = 1.0f / abs(_34738);
                        precise float _35488 = (-0.0f) - _19746;
                        _35502 = (0u != (_35482 ? ((_35482 && (abs(asfloat(_35482 ? asuint(mad(_35488, asfloat(_35482 ? asuint(_35485) : asuint(_35001)), 1.0f)) : _35479)) >= asfloat(_33900))) ? uint(_35482) : 0u) : 0u)) ? 4294967295u : 0u;
                        _35503 = _35478;
                        _35504 = asuint(_35012);
                        _35505 = _35480;
                        _35506 = _35481;
                    }
                    uint _35596;
                    uint _35597;
                    if (4294967295u == _35502)
                    {
                        precise float _35510 = 1.0f / abs(asfloat(_33858));
                        float _35511 = asfloat(_33845);
                        precise float _35512 = 0.25f * _35511;
                        bool _35513 = _35511 == 0.0f;
                        precise float _35515 = 1.0f / _19746;
                        float _35516 = asfloat(_33620);
                        precise float _35520 = 1.0f / abs(asfloat(_33877));
                        precise float _35522 = (-0.0f) - abs(_34738);
                        float _35524 = asfloat(_33849);
                        precise float _35528 = 1.0f / abs(asfloat(_33876));
                        bool _35531 = 0.02500000037252902984619140625f > abs(mad(_35522, _35510, 1.0f));
                        float _35532 = asfloat(_33855);
                        bool _35537 = 0.02500000037252902984619140625f > abs(mad(_35522, _35515, 1.0f));
                        bool _35540 = 0.02500000037252902984619140625f > abs(mad(_35522, _35520, 1.0f));
                        bool _35544 = 0.02500000037252902984619140625f > abs(mad(_35522, _35528, 1.0f));
                        uint _39585;
                        uint _39586;
                        if (_35531 ? false : (_35537 ? false : (_35540 ? false : (!_35544))))
                        {
                            _39585 = 0u;
                            _39586 = asuint(mad(0.25f, _35532, mad(0.25f, _35524, mad(0.25f, _35516, _35513 ? 0.0f : _35512))));
                        }
                        else
                        {
                            float _35551 = asfloat(_35537 ? 1065353216u : 0u);
                            float _35552 = asfloat(_35531 ? 1065353216u : 0u);
                            precise float _35553 = _35551 + _35552;
                            float _35554 = asfloat(_35544 ? 1065353216u : 0u);
                            float _35555 = asfloat(_35540 ? 1065353216u : 0u);
                            precise float _35556 = _35554 + _35555;
                            precise float _35557 = _35553 + _35556;
                            precise float _35558 = 1.0f / _35557;
                            precise float _35559 = _35558 * _35552;
                            bool _35560 = _35558 == 0.0f;
                            float _35563 = (_35560 || (_35552 == 0.0f)) ? 0.0f : _35559;
                            precise float _35564 = _35558 * _35551;
                            float _35567 = (_35560 || (_35551 == 0.0f)) ? 0.0f : _35564;
                            precise float _35568 = _35558 * _35555;
                            float _35571 = (_35560 || (_35555 == 0.0f)) ? 0.0f : _35568;
                            precise float _35572 = _35558 * _35554;
                            float _35575 = (_35560 || (_35554 == 0.0f)) ? 0.0f : _35572;
                            precise float _35576 = _35511 * _35563;
                            bool _35577 = _35563 == 0.0f;
                            float _35580 = asfloat(_33890);
                            precise float _35581 = _35580 * _35563;
                            _39585 = asuint(mad(asfloat(_33885), _35575, mad(asfloat(_33886), _35571, mad(asfloat(_33881), _35567, ((_35580 == 0.0f) || _35577) ? 0.0f : _35581))));
                            _39586 = asuint(mad(_35532, _35575, mad(_35524, _35571, mad(_35516, _35567, (_35513 || _35577) ? 0.0f : _35576))));
                        }
                        _35596 = _39585;
                        _35597 = _39586;
                    }
                    else
                    {
                        _35596 = _35503;
                        _35597 = _35506;
                    }
                    uint _35600 = (0.000244140625f <= asfloat(_35597)) ? _35597 : 0u;
                    float _35606 = asfloat(_35600);
                    uint _35621;
                    uint _35622;
                    uint _35623;
                    if (countbits(WaveActiveBallot(!(asfloat(WaveReadLaneAt(_35600, firstbitlow(WaveActiveBallot(true).x))) == _35606)).x) != 0u)
                    {
                        _35621 = 0u;
                        _35622 = 0u;
                        _35623 = 0u;
                    }
                    else
                    {
                        _35621 = uint((0.0f == _35606) && ((0.0f == _34611) && _34641));
                        _35622 = uint((1.0f == _35606) && (_34641 && (1.0f == _34611)));
                        _35623 = uint(_34641);
                    }
                    precise float _35626 = 0.5f + asfloat(_35596);
                    uint _35627 = WaveReadLaneFirst(_35623);
                    uint _35628 = uint(_35626);
                    heap_RWTexture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((_34587 >> 2u) * 4 + 0))), NULL_SLOT))[uint2(_19182, _19183)] = asfloat((((15u < _35628) ? 15u : _35628) << 8u) | uint(mad(255.0f, sqrt(_35606), 0.5f))).xxxx;
                    uint _35668 = asuint(heap_Texture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((_292 >> 2u) * 4 + 0))), NULL_SLOT)).Load(int3(uint2(_19184, _19185), 0u)).y);
                    precise float _35669 = _34720 - heap_Texture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((_278 >> 2u) * 4 + 0))), NULL_SLOT)).Load(int3(uint2(_19184, _19185), 0u)).x;
                    uint _35672 = 7u & _35668;
                    precise float _35673 = 1.0f / _35669;
                    uint _35674 = 1u & (_35668 >> 6u);
                    precise float _35678 = _34704 * _35673;
                    float _35681 = (_34731 || (_35673 == 0.0f)) ? 0.0f : _35678;
                    precise float _35684 = (-0.0f) - _35681;
                    float _35685 = ((1u == (3u & _35668)) || ((2u == _35672) || (1u == _35674))) ? _35684 : _35681;
                    uint _35713;
                    uint _35714;
                    uint _35715;
                    if (_33832)
                    {
                        precise float _35687 = 1.0f / abs(_35685);
                        precise float _35688 = (-0.0f) - _19746;
                        float _35689 = mad(_35688, _35687, 1.0f);
                        uint _35690 = asuint(_35689);
                        bool _35692 = 0.0199999995529651641845703125f > abs(_35689);
                        _35713 = 0u;
                        _35714 = _35692 ? ((_35692 && ((_35692 ? ((_35692 ? ((_35692 && (0.0f > _35685)) ? 4294967295u : 0u) : _35690) + uint(_35692 && (0.0f < _35685))) : _35690) != (_35692 ? ((_35692 ? (_19122 ? 4294967295u : 0u) : 4294967295u) + uint(_35692 && (0.0f < _370))) : 4294967295u))) ? 4294967295u : 0u) : 4294967295u;
                        _35715 = _33620;
                    }
                    else
                    {
                        _35713 = _35672;
                        _35714 = _35674;
                        _35715 = _35505;
                    }
                    uint _36448;
                    uint _36449;
                    uint _36450;
                    uint _36451;
                    if (_33832)
                    {
                        _36448 = _35713;
                        _36449 = _35714;
                        _36450 = _35504;
                        _36451 = _35715;
                    }
                    else
                    {
                        uint _35732 = asuint(asfloat(table_lists.Load<uint>((_139 >> 2u) * 4 + 0)));
                        uint _35733 = min(_35732, NULL_SLOT);
                        uint _35742 = asuint(asfloat(view_shifts.Load<uint>((min((min(_35732, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                        uint _35743 = 68u + _35742;
                        float _35750 = asfloat(heap_ByteAddressBuffer(_35733).Load<uint>((min(((_35743 < _35742) ? 68u : _35743), 2147483584u) >> 2u) * 4 + 0));
                        uint _35751 = 72u + _35742;
                        float _35758 = asfloat(heap_ByteAddressBuffer(_35733).Load<uint>((min(((_35751 < _35742) ? 72u : _35751), 2147483584u) >> 2u) * 4 + 0));
                        uint _35759 = 76u + _35742;
                        float _35766 = asfloat(heap_ByteAddressBuffer(_35733).Load<uint>((min(((_35759 < _35742) ? 76u : _35759), 2147483584u) >> 2u) * 4 + 0));
                        uint _35767 = 80u + _35742;
                        float _35774 = asfloat(heap_ByteAddressBuffer(_35733).Load<uint>((min(((_35767 < _35742) ? 80u : _35767), 2147483584u) >> 2u) * 4 + 0));
                        uint _35782 = asuint(asfloat(table_lists.Load<uint>((min(((_104 >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                        uint _35783 = min(_35782, NULL_SLOT);
                        uint _35792 = asuint(asfloat(view_shifts.Load<uint>((min((min(_35782, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                        precise float _35807 = 0.5f + float(_19184);
                        precise float _35808 = 0.5f + float(_19185);
                        float4 _35809 = heap_Texture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((min((((_104 + 256u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0))), NULL_SLOT)).Load(int3(uint2(_19184, _19185), 0u));
                        precise float _35813 = 1.0f / _35758;
                        uint _35814 = 272u + _35792;
                        uint _35822 = 276u + _35792;
                        uint _35830 = 280u + _35792;
                        precise float _35838 = _35809.x + _35807;
                        precise float _35839 = _35809.y + _35808;
                        precise float _35840 = _35766 * _35838;
                        bool _35841 = _35766 == 0.0f;
                        float _35844 = (_35841 || (_35838 == 0.0f)) ? 0.0f : _35840;
                        precise float _35845 = _35774 * _35839;
                        bool _35846 = _35774 == 0.0f;
                        float _35849 = (_35846 || (_35839 == 0.0f)) ? 0.0f : _35845;
                        precise float _35850 = 1.0f / _35750;
                        float _35851 = mad(_35750, _35844, -0.5f);
                        float _35852 = mad(_35758, _35849, -0.5f);
                        float _35853 = mad(_35844, 2.0f, -1.0f);
                        float _35858 = frac(_35852);
                        float _35860 = (_35858 >= 1.0f) ? 0.999999940395355224609375f : _35858;
                        float _35861 = frac(_35851);
                        float _35863 = (_35861 >= 1.0f) ? 0.999999940395355224609375f : _35861;
                        bool _35865 = abs(mad(_35849, 2.0f, -1.0f)) < 1.0f;
                        precise float _35866 = 1.0f + floor(_35851);
                        precise float _35867 = 1.0f + floor(_35852);
                        precise float _35868 = 1.0f - _35860;
                        bool _35870 = abs(_35853) < 1.0f;
                        precise float _35871 = _35866 * _35850;
                        bool _35872 = _35866 == 0.0f;
                        precise float _35876 = _35867 * _35813;
                        bool _35877 = _35867 == 0.0f;
                        bool _35878 = _35813 == 0.0f;
                        precise float _35881 = 1.0f - _35863;
                        precise float _35882 = _35868 * _35863;
                        bool _35883 = _35868 == 0.0f;
                        bool _35884 = _35863 == 0.0f;
                        float _35886 = (_35883 || _35884) ? 0.0f : _35882;
                        float4 _35890 = heap_Texture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((min((((_104 + 160u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0))), NULL_SLOT)).GatherRed(_61, float2((_35872 || (_35850 == 0.0f)) ? 0.0f : _35871, (_35877 || _35878) ? 0.0f : _35876));
                        uint _35892 = asuint(_35890.x);
                        uint _35894 = asuint(_35890.y);
                        uint _35896 = asuint(_35890.z);
                        uint _35898 = asuint(_35890.w);
                        precise float _35899 = _35860 * _35863;
                        bool _35900 = _35860 == 0.0f;
                        float _35902 = (_35900 || _35884) ? 0.0f : _35899;
                        precise float _35903 = _35868 * _35881;
                        bool _35904 = _35881 == 0.0f;
                        float _35906 = (_35883 || _35904) ? 0.0f : _35903;
                        precise float _35908 = _35881 * _35860;
                        float _35910 = (_35904 || _35900) ? 0.0f : _35908;
                        float _35912 = float(_35898 & 255u);
                        float _35914 = float(_35896 & 255u);
                        float _35916 = float(_35892 & 255u);
                        float _35918 = float(_35894 & 255u);
                        uint _35920 = (_35896 >> 8u) & 15u;
                        precise float _35921 = 0.0039215688593685626983642578125f * _35912;
                        float _35923 = (_35912 == 0.0f) ? 0.0f : _35921;
                        uint _35925 = (_35892 >> 8u) & 15u;
                        uint _35927 = (_35894 >> 8u) & 15u;
                        precise float _35928 = 0.0039215688593685626983642578125f * _35914;
                        float _35930 = (_35914 == 0.0f) ? 0.0f : _35928;
                        uint _35932 = (_35898 >> 8u) & 15u;
                        precise float _35933 = 0.0039215688593685626983642578125f * _35916;
                        float _35935 = (_35916 == 0.0f) ? 0.0f : _35933;
                        precise float _35936 = 0.0039215688593685626983642578125f * _35918;
                        float _35938 = (_35918 == 0.0f) ? 0.0f : _35936;
                        float _35940 = float(_35920 & 255u);
                        precise float _35942 = _35930 * _35930;
                        float _35944 = (_35930 == 0.0f) ? 0.0f : _35942;
                        precise float _35947 = _35935 * _35935;
                        precise float _35954 = _35923 * _35923;
                        precise float _35957 = _35938 * _35938;
                        uint _36424;
                        uint _36425;
                        uint _36426;
                        uint _36427;
                        if (_35865 ? (!_35870) : true)
                        {
                            _36424 = 1065353216u;
                            _36425 = asuint(_35906);
                            _36426 = 4294967295u;
                            _36427 = _33620;
                        }
                        else
                        {
                            precise float _35974 = _35766 * _35866;
                            precise float _35977 = _35774 * _35867;
                            precise float _35980 = _34696 + _34696;
                            precise float _35982 = _35808 + _35808;
                            precise float _35983 = 1.0f - mad(_35774, _35839, _35849);
                            float _35984 = abs(_35685);
                            precise float _35985 = _35984 * _35980;
                            float _35989 = ((_35984 == 0.0f) || (_35980 == 0.0f)) ? 0.0f : _35985;
                            uint _35998 = asuint(asfloat(table_lists.Load<uint>((_169 >> 2u) * 4 + 0)));
                            bool _36000 = (_35998 >> 31u) != 0u;
                            uint _36003 = _36000 ? (_35998 << 4u) : 0u;
                            uint _36004 = min((_36000 ? HEAP_VIEW_SLOT : _35998), NULL_SLOT);
                            uint _36007 = min(_36003, 2147483584u) >> 2u;
                            float3 _36017 = asfloat(uint3(heap_ByteAddressBuffer(_36004).Load<uint>(_36007 * 4 + 0), heap_ByteAddressBuffer(_36004).Load<uint>((_36007 + 1u) * 4 + 0), heap_ByteAddressBuffer(_36004).Load<uint>((_36007 + 2u) * 4 + 0)));
                            uint _36023 = min((_36003 + 16u), 2147483584u) >> 2u;
                            float3 _36033 = asfloat(uint3(heap_ByteAddressBuffer(_36004).Load<uint>(_36023 * 4 + 0), heap_ByteAddressBuffer(_36004).Load<uint>((_36023 + 1u) * 4 + 0), heap_ByteAddressBuffer(_36004).Load<uint>((_36023 + 2u) * 4 + 0)));
                            uint _36039 = min((_36003 + 32u), 2147483584u) >> 2u;
                            float3 _36049 = asfloat(uint3(heap_ByteAddressBuffer(_36004).Load<uint>(_36039 * 4 + 0), heap_ByteAddressBuffer(_36004).Load<uint>((_36039 + 1u) * 4 + 0), heap_ByteAddressBuffer(_36004).Load<uint>((_36039 + 2u) * 4 + 0)));
                            uint _36055 = min((_36003 + 48u), 2147483584u) >> 2u;
                            float3 _36065 = asfloat(uint3(heap_ByteAddressBuffer(_36004).Load<uint>(_36055 * 4 + 0), heap_ByteAddressBuffer(_36004).Load<uint>((_36055 + 1u) * 4 + 0), heap_ByteAddressBuffer(_36004).Load<uint>((_36055 + 2u) * 4 + 0)));
                            float _36066 = _36065.x;
                            float _36067 = _36065.y;
                            float _36068 = _36065.z;
                            uint _36073 = asuint(asfloat(table_lists.Load<uint>((_139 >> 2u) * 4 + 0)));
                            uint _36074 = min(_36073, NULL_SLOT);
                            uint _36083 = asuint(asfloat(view_shifts.Load<uint>((min((min(_36073, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                            uint _36084 = 16u + _36083;
                            uint _36092 = 20u + _36083;
                            uint _36100 = 24u + _36083;
                            uint _36108 = 28u + _36083;
                            uint _36116 = 32u + _36083;
                            uint _36124 = 36u + _36083;
                            uint _36132 = 40u + _36083;
                            uint _36140 = 44u + _36083;
                            uint _36148 = 48u + _36083;
                            precise float _36156 = _35807 + _35807;
                            precise float _36157 = (-0.0f) - _35982;
                            float _36158 = mad(_36157, _35774, 1.0f);
                            float4 _36170 = heap_Texture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((min((((_104 + 224u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0))), NULL_SLOT)).GatherRed(_61, float2((_35841 || _35872) ? 0.0f : _35974, (_35846 || _35877) ? 0.0f : _35977));
                            float _36175 = mad(_36156, _35766, -1.0f);
                            precise float _36178 = _35989 * _35813;
                            float _36181 = ((_35989 == 0.0f) || _35878) ? 0.0f : _36178;
                            float _36187 = mad(_36033.x, _35853, mad(_36033.y, _35983, _36033.z));
                            float _36188 = mad(_36017.x, _35853, mad(_36017.y, _35983, _36017.z));
                            float _36190 = mad(_36049.x, _35853, mad(_36049.y, _35983, _36049.z));
                            precise float _36192 = ((((1065353216u | _33901) & 2147483647u) == 0u) ? asfloat(1065353216u & _33901) : max(1.0f, asfloat(_33901))) * asfloat((_35865 && (_35870 && (0.0f > _35685))) ? 1077936128u : 1099956224u);
                            float _36193 = mad(asfloat(heap_ByteAddressBuffer(_36074).Load<uint>((min(((_36108 < _36083) ? 28u : _36108), 2147483584u) >> 2u) * 4 + 0)), _36175, mad(_36158, asfloat(heap_ByteAddressBuffer(_36074).Load<uint>((min(((_36116 < _36083) ? 32u : _36116), 2147483584u) >> 2u) * 4 + 0)), asfloat(heap_ByteAddressBuffer(_36074).Load<uint>((min(((_36124 < _36083) ? 36u : _36124), 2147483584u) >> 2u) * 4 + 0))));
                            float _36194 = mad(asfloat(heap_ByteAddressBuffer(_36074).Load<uint>((min(((_36084 < _36083) ? 16u : _36084), 2147483584u) >> 2u) * 4 + 0)), _36175, mad(_36158, asfloat(heap_ByteAddressBuffer(_36074).Load<uint>((min(((_36092 < _36083) ? 20u : _36092), 2147483584u) >> 2u) * 4 + 0)), asfloat(heap_ByteAddressBuffer(_36074).Load<uint>((min(((_36100 < _36083) ? 24u : _36100), 2147483584u) >> 2u) * 4 + 0))));
                            float _36195 = mad(asfloat(heap_ByteAddressBuffer(_36074).Load<uint>((min(((_36132 < _36083) ? 40u : _36132), 2147483584u) >> 2u) * 4 + 0)), _36175, mad(_36158, asfloat(heap_ByteAddressBuffer(_36074).Load<uint>((min(((_36140 < _36083) ? 44u : _36140), 2147483584u) >> 2u) * 4 + 0)), asfloat(heap_ByteAddressBuffer(_36074).Load<uint>((min(((_36148 < _36083) ? 48u : _36148), 2147483584u) >> 2u) * 4 + 0))));
                            precise float _36196 = _36192 * _36181;
                            float _36200 = ((_36192 == 0.0f) || (_36181 == 0.0f)) ? 0.0f : _36196;
                            float _36201 = abs(_36170.z);
                            precise float _36202 = _36187 * _36201;
                            bool _36203 = _36187 == 0.0f;
                            bool _36204 = _36201 == 0.0f;
                            float _36207 = abs(_36170.y);
                            precise float _36208 = _36187 * _36207;
                            bool _36209 = _36207 == 0.0f;
                            float _36212 = abs(_36170.w);
                            precise float _36213 = _36187 * _36212;
                            bool _36214 = _36212 == 0.0f;
                            precise float _36217 = _36188 * _36201;
                            bool _36218 = _36188 == 0.0f;
                            float _36221 = abs(_36170.x);
                            precise float _36222 = _36187 * _36221;
                            bool _36223 = _36221 == 0.0f;
                            precise float _36226 = (-0.0f) - ((_36203 || _36204) ? 0.0f : _36202);
                            precise float _36228 = (-0.0f) - ((_36203 || _36209) ? 0.0f : _36208);
                            precise float _36230 = _36188 * _36207;
                            precise float _36233 = _36188 * _36212;
                            precise float _36236 = (-0.0f) - ((_36203 || _36214) ? 0.0f : _36213);
                            precise float _36238 = (-0.0f) - ((_36203 || _36223) ? 0.0f : _36222);
                            precise float _36240 = _36190 * _36201;
                            bool _36241 = _36190 == 0.0f;
                            precise float _36244 = (-0.0f) - ((_36218 || _36204) ? 0.0f : _36217);
                            precise float _36246 = _36190 * _36207;
                            precise float _36249 = _36067 + mad(_36193, _35984, _36226);
                            precise float _36250 = (-0.0f) - ((_36218 || _36209) ? 0.0f : _36230);
                            precise float _36252 = _36188 * _36221;
                            precise float _36255 = _36067 + mad(_36193, _35984, _36228);
                            precise float _36256 = _36190 * _36212;
                            precise float _36259 = (-0.0f) - ((_36218 || _36214) ? 0.0f : _36233);
                            precise float _36261 = _36067 + mad(_36193, _35984, _36236);
                            precise float _36262 = (-0.0f) - ((_36241 || _36204) ? 0.0f : _36240);
                            precise float _36264 = (-0.0f) - ((_36241 || _36209) ? 0.0f : _36246);
                            precise float _36266 = (-0.0f) - asfloat(heap_ByteAddressBuffer(_35783).Load<uint>((min(((_35822 < _35792) ? 276u : _35822), 2147483584u) >> 2u) * 4 + 0));
                            precise float _36267 = _36266 * _36249;
                            bool _36268 = _36266 == 0.0f;
                            bool _36269 = _36249 == 0.0f;
                            precise float _36272 = _36066 + mad(_36194, _35984, _36244);
                            precise float _36273 = _36249 * _36249;
                            precise float _36275 = _36190 * _36221;
                            precise float _36278 = (-0.0f) - ((_36218 || _36223) ? 0.0f : _36252);
                            precise float _36280 = _36066 + mad(_36194, _35984, _36250);
                            precise float _36281 = _36266 * _36255;
                            bool _36282 = _36255 == 0.0f;
                            precise float _36285 = _36255 * _36255;
                            precise float _36287 = _36067 + mad(_36193, _35984, _36238);
                            precise float _36288 = (-0.0f) - ((_36241 || _36214) ? 0.0f : _36256);
                            precise float _36290 = _36266 * _36261;
                            bool _36291 = _36261 == 0.0f;
                            precise float _36294 = _36066 + mad(_36194, _35984, _36259);
                            precise float _36295 = _36261 * _36261;
                            precise float _36297 = (-0.0f) - ((_36241 || _36223) ? 0.0f : _36275);
                            precise float _36299 = _36066 + mad(_36194, _35984, _36278);
                            precise float _36300 = _36266 * _36287;
                            bool _36301 = _36287 == 0.0f;
                            precise float _36304 = _36287 * _36287;
                            precise float _36306 = _36068 + mad(_36195, _35984, _36262);
                            precise float _36307 = (-0.0f) - asfloat(heap_ByteAddressBuffer(_35783).Load<uint>((min(((_35814 < _35792) ? 272u : _35814), 2147483584u) >> 2u) * 4 + 0));
                            precise float _36310 = _36068 + mad(_36195, _35984, _36264);
                            precise float _36313 = _36068 + mad(_36195, _35984, _36288);
                            precise float _36316 = (-0.0f) - asfloat(heap_ByteAddressBuffer(_35783).Load<uint>((min(((_35830 < _35792) ? 280u : _35830), 2147483584u) >> 2u) * 4 + 0));
                            float _36317 = mad(_36316, _36306, mad(_36307, _36272, (_36268 || _36269) ? 0.0f : _36267));
                            precise float _36319 = _36068 + mad(_36195, _35984, _36297);
                            float _36322 = mad(_36316, _36310, mad(_36307, _36280, (_36268 || _36282) ? 0.0f : _36281));
                            float _36324 = mad(_36316, _36313, mad(_36307, _36294, (_36268 || _36291) ? 0.0f : _36290));
                            float _36326 = mad(_36316, _36319, mad(_36307, _36299, (_36268 || _36301) ? 0.0f : _36300));
                            precise float _36328 = (-0.0f) - _36317;
                            precise float _36330 = (-0.0f) - _36322;
                            precise float _36332 = (-0.0f) - _36324;
                            precise float _36334 = (-0.0f) - _36326;
                            float _36347 = asfloat((_35865 && (_35870 && ((0u != _35920) && (sqrt(mad(_36328, _36317, mad(_36306, _36306, mad(_36272, _36272, _36269 ? 0.0f : _36273)))) < _36200)))) ? 1065353216u : 0u);
                            precise float _36348 = _35886 * _36347;
                            float _36352 = ((_35886 == 0.0f) || (_36347 == 0.0f)) ? 0.0f : _36348;
                            float _36362 = asfloat((_35865 && (_35870 && ((0u != _35927) && (sqrt(mad(_36330, _36322, mad(_36310, _36310, mad(_36280, _36280, _36282 ? 0.0f : _36285)))) < _36200)))) ? 1065353216u : 0u);
                            precise float _36363 = _35902 * _36362;
                            float _36367 = ((_35902 == 0.0f) || (_36362 == 0.0f)) ? 0.0f : _36363;
                            float _36372 = asfloat((_35865 && (_35870 && ((0u != _35932) && (sqrt(mad(_36332, _36324, mad(_36313, _36313, mad(_36294, _36294, _36291 ? 0.0f : _36295)))) < _36200)))) ? 1065353216u : 0u);
                            precise float _36374 = _35906 * _36372;
                            float _36378 = ((_35906 == 0.0f) || (_36372 == 0.0f)) ? 0.0f : _36374;
                            float _36379 = asfloat((_35865 && (_35870 && ((0u != _35925) && (sqrt(mad(_36334, _36326, mad(_36319, _36319, mad(_36299, _36299, _36301 ? 0.0f : _36304)))) < _36200)))) ? 1065353216u : 0u);
                            precise float _36381 = _35910 * _36379;
                            float _36385 = ((_35910 == 0.0f) || (_36379 == 0.0f)) ? 0.0f : _36381;
                            uint _36386 = asuint(_36385);
                            precise float _36387 = mad(_35906, _36372, _36352) + mad(_35910, _36379, _36367);
                            uint _39581;
                            uint _39582;
                            uint _39583;
                            uint _39584;
                            if (9.9999997473787516355514526367188e-05f < _36387)
                            {
                                precise float _36389 = 1.0f / _36387;
                                precise float _36390 = _36389 * _36352;
                                bool _36391 = _36389 == 0.0f;
                                float _36394 = (_36391 || (_36352 == 0.0f)) ? 0.0f : _36390;
                                precise float _36395 = _36389 * _36378;
                                float _36398 = (_36391 || (_36378 == 0.0f)) ? 0.0f : _36395;
                                precise float _36399 = _36389 * _36367;
                                float _36402 = (_36391 || (_36367 == 0.0f)) ? 0.0f : _36399;
                                precise float _36403 = _35940 * _36394;
                                bool _36405 = _36394 == 0.0f;
                                precise float _36408 = _35944 * _36394;
                                precise float _36414 = _36389 * _36385;
                                float _36417 = (_36391 || (_36385 == 0.0f)) ? 0.0f : _36414;
                                _39581 = asuint(mad(float(_35925 & 255u), _36417, mad(float(_35927 & 255u), _36402, mad(float(_35932 & 255u), _36398, ((_35940 == 0.0f) || _36405) ? 0.0f : _36403))));
                                _39582 = _36386;
                                _39583 = 0u;
                                _39584 = asuint(mad((_35935 == 0.0f) ? 0.0f : _35947, _36417, mad((_35938 == 0.0f) ? 0.0f : _35957, _36402, mad((_35923 == 0.0f) ? 0.0f : _35954, _36398, ((_35944 == 0.0f) || _36405) ? 0.0f : _36408))));
                            }
                            else
                            {
                                _39581 = 1065353216u;
                                _39582 = _36386;
                                _39583 = 4294967295u;
                                _39584 = _33620;
                            }
                            _36424 = _39581;
                            _36425 = _39582;
                            _36426 = _39583;
                            _36427 = _39584;
                        }
                        bool _36428 = 4294967295u == _36426;
                        precise float _36431 = 1.0f / abs(_35685);
                        precise float _36434 = (-0.0f) - _19746;
                        _36448 = _36424;
                        _36449 = (0u != (_36428 ? ((_36428 && (abs(asfloat(_36428 ? asuint(mad(_36434, asfloat(_36428 ? asuint(_36431) : _36425), 1.0f)) : _36425)) >= asfloat(_33900))) ? uint(_36428) : 0u) : 0u)) ? 4294967295u : 0u;
                        _36450 = asuint(_35940);
                        _36451 = _36427;
                    }
                    uint _36541;
                    uint _36542;
                    if (4294967295u == _36449)
                    {
                        precise float _36455 = 1.0f / abs(asfloat(_33858));
                        float _36456 = asfloat(_33845);
                        precise float _36457 = 0.25f * _36456;
                        bool _36458 = _36456 == 0.0f;
                        precise float _36460 = 1.0f / _19746;
                        float _36461 = asfloat(_33620);
                        precise float _36465 = 1.0f / abs(asfloat(_33877));
                        precise float _36467 = (-0.0f) - abs(_35685);
                        float _36469 = asfloat(_33849);
                        precise float _36473 = 1.0f / abs(asfloat(_33876));
                        bool _36476 = 0.02500000037252902984619140625f > abs(mad(_36467, _36455, 1.0f));
                        float _36477 = asfloat(_33855);
                        bool _36482 = 0.02500000037252902984619140625f > abs(mad(_36467, _36460, 1.0f));
                        bool _36485 = 0.02500000037252902984619140625f > abs(mad(_36467, _36465, 1.0f));
                        bool _36489 = 0.02500000037252902984619140625f > abs(mad(_36467, _36473, 1.0f));
                        uint _39579;
                        uint _39580;
                        if (_36476 ? false : (_36482 ? false : (_36485 ? false : (!_36489))))
                        {
                            _39579 = 0u;
                            _39580 = asuint(mad(0.25f, _36477, mad(0.25f, _36469, mad(0.25f, _36461, _36458 ? 0.0f : _36457))));
                        }
                        else
                        {
                            float _36496 = asfloat(_36482 ? 1065353216u : 0u);
                            float _36497 = asfloat(_36476 ? 1065353216u : 0u);
                            precise float _36498 = _36496 + _36497;
                            float _36499 = asfloat(_36489 ? 1065353216u : 0u);
                            float _36500 = asfloat(_36485 ? 1065353216u : 0u);
                            precise float _36501 = _36499 + _36500;
                            precise float _36502 = _36498 + _36501;
                            precise float _36503 = 1.0f / _36502;
                            precise float _36504 = _36503 * _36497;
                            bool _36505 = _36503 == 0.0f;
                            float _36508 = (_36505 || (_36497 == 0.0f)) ? 0.0f : _36504;
                            precise float _36509 = _36503 * _36496;
                            float _36512 = (_36505 || (_36496 == 0.0f)) ? 0.0f : _36509;
                            precise float _36513 = _36503 * _36500;
                            float _36516 = (_36505 || (_36500 == 0.0f)) ? 0.0f : _36513;
                            precise float _36517 = _36456 * _36508;
                            bool _36518 = _36508 == 0.0f;
                            float _36521 = asfloat(_33890);
                            precise float _36522 = _36521 * _36508;
                            precise float _36529 = _36503 * _36499;
                            float _36532 = (_36505 || (_36499 == 0.0f)) ? 0.0f : _36529;
                            _39579 = asuint(mad(asfloat(_33885), _36532, mad(asfloat(_33886), _36516, mad(asfloat(_33881), _36512, ((_36521 == 0.0f) || _36518) ? 0.0f : _36522))));
                            _39580 = asuint(mad(_36477, _36532, mad(_36469, _36516, mad(_36461, _36512, (_36458 || _36518) ? 0.0f : _36517))));
                        }
                        _36541 = _39579;
                        _36542 = _39580;
                    }
                    else
                    {
                        _36541 = _36448;
                        _36542 = _36451;
                    }
                    uint _36545 = (0.000244140625f <= asfloat(_36542)) ? _36542 : 0u;
                    float _36551 = asfloat(_36545);
                    uint _36566;
                    uint _36567;
                    uint _36568;
                    if (countbits(WaveActiveBallot(!(asfloat(WaveReadLaneAt(_36545, firstbitlow(WaveActiveBallot(true).x))) == _36551)).x) != 0u)
                    {
                        _36566 = 0u;
                        _36567 = 0u;
                        _36568 = 0u;
                    }
                    else
                    {
                        _36566 = _35627;
                        _36567 = uint((0u != _35621) && (0.0f == _36551));
                        _36568 = uint((0u != _35622) && (1.0f == _36551));
                    }
                    precise float _36571 = 0.5f + asfloat(_36541);
                    uint _36572 = uint(_36571);
                    heap_RWTexture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((_34587 >> 2u) * 4 + 0))), NULL_SLOT))[uint2(_19184, _19185)] = asfloat((((15u < _36572) ? 15u : _36572) << 8u) | uint(mad(255.0f, sqrt(_36551), 0.5f))).xxxx;
                    uint _36612 = asuint(heap_Texture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((_292 >> 2u) * 4 + 0))), NULL_SLOT)).Load(int3(uint2(_19186, _19187), 0u)).y);
                    precise float _36613 = _34720 - heap_Texture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((_278 >> 2u) * 4 + 0))), NULL_SLOT)).Load(int3(uint2(_19186, _19187), 0u)).x;
                    precise float _36617 = 1.0f / _36613;
                    uint _36618 = 1u & (_36612 >> 6u);
                    precise float _36622 = _34704 * _36617;
                    float _36625 = (_34731 || (_36617 == 0.0f)) ? 0.0f : _36622;
                    precise float _36628 = (-0.0f) - _36625;
                    float _36629 = ((1u == (3u & _36612)) || ((2u == (7u & _36612)) || (1u == _36618))) ? _36628 : _36625;
                    uint _36657;
                    uint _36658;
                    uint _36659;
                    if (_33832)
                    {
                        precise float _36631 = 1.0f / abs(_36629);
                        precise float _36632 = (-0.0f) - _19746;
                        float _36633 = mad(_36632, _36631, 1.0f);
                        bool _36636 = 0.0199999995529651641845703125f > abs(_36633);
                        _36657 = 0u;
                        _36658 = _36636 ? ((_36636 && ((_36636 ? ((_36636 ? ((_36636 && (0.0f > _36629)) ? 4294967295u : 0u) : 4294967295u) + uint(_36636 && (0.0f < _36629))) : 4294967295u) != (_36636 ? ((_36636 ? (_19122 ? 4294967295u : 0u) : asuint(_36633)) + uint(_36636 && (0.0f < _370))) : _371))) ? 4294967295u : 0u) : 4294967295u;
                        _36659 = _33620;
                    }
                    else
                    {
                        _36657 = _371;
                        _36658 = _36618;
                        _36659 = _36450;
                    }
                    uint _37392;
                    uint _37393;
                    uint _37394;
                    if (_33832)
                    {
                        _37392 = _36657;
                        _37393 = _36658;
                        _37394 = _36659;
                    }
                    else
                    {
                        uint _36676 = asuint(asfloat(table_lists.Load<uint>((_139 >> 2u) * 4 + 0)));
                        uint _36677 = min(_36676, NULL_SLOT);
                        uint _36686 = asuint(asfloat(view_shifts.Load<uint>((min((min(_36676, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                        uint _36687 = 68u + _36686;
                        float _36694 = asfloat(heap_ByteAddressBuffer(_36677).Load<uint>((min(((_36687 < _36686) ? 68u : _36687), 2147483584u) >> 2u) * 4 + 0));
                        uint _36695 = 72u + _36686;
                        float _36702 = asfloat(heap_ByteAddressBuffer(_36677).Load<uint>((min(((_36695 < _36686) ? 72u : _36695), 2147483584u) >> 2u) * 4 + 0));
                        uint _36703 = 76u + _36686;
                        float _36710 = asfloat(heap_ByteAddressBuffer(_36677).Load<uint>((min(((_36703 < _36686) ? 76u : _36703), 2147483584u) >> 2u) * 4 + 0));
                        uint _36711 = 80u + _36686;
                        float _36718 = asfloat(heap_ByteAddressBuffer(_36677).Load<uint>((min(((_36711 < _36686) ? 80u : _36711), 2147483584u) >> 2u) * 4 + 0));
                        uint _36726 = asuint(asfloat(table_lists.Load<uint>((min(((_104 >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                        uint _36727 = min(_36726, NULL_SLOT);
                        uint _36736 = asuint(asfloat(view_shifts.Load<uint>((min((min(_36726, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                        precise float _36751 = 0.5f + float(_19186);
                        precise float _36752 = 0.5f + float(_19187);
                        float4 _36753 = heap_Texture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((min((((_104 + 256u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0))), NULL_SLOT)).Load(int3(uint2(_19186, _19187), 0u));
                        precise float _36757 = 1.0f / _36702;
                        uint _36758 = 272u + _36736;
                        uint _36766 = 276u + _36736;
                        uint _36774 = 280u + _36736;
                        precise float _36782 = _36753.x + _36751;
                        precise float _36783 = _36753.y + _36752;
                        precise float _36784 = _36710 * _36782;
                        bool _36785 = _36710 == 0.0f;
                        float _36788 = (_36785 || (_36782 == 0.0f)) ? 0.0f : _36784;
                        precise float _36789 = _36718 * _36783;
                        bool _36790 = _36718 == 0.0f;
                        float _36793 = (_36790 || (_36783 == 0.0f)) ? 0.0f : _36789;
                        precise float _36794 = 1.0f / _36694;
                        float _36795 = mad(_36694, _36788, -0.5f);
                        float _36796 = mad(_36702, _36793, -0.5f);
                        float _36797 = mad(_36788, 2.0f, -1.0f);
                        float _36802 = frac(_36796);
                        float _36804 = (_36802 >= 1.0f) ? 0.999999940395355224609375f : _36802;
                        float _36805 = frac(_36795);
                        float _36807 = (_36805 >= 1.0f) ? 0.999999940395355224609375f : _36805;
                        precise float _36808 = 1.0f + floor(_36795);
                        precise float _36809 = 1.0f + floor(_36796);
                        precise float _36810 = 1.0f - _36804;
                        precise float _36811 = _36808 * _36794;
                        bool _36812 = _36808 == 0.0f;
                        precise float _36816 = _36809 * _36757;
                        bool _36817 = _36809 == 0.0f;
                        bool _36818 = _36757 == 0.0f;
                        precise float _36821 = 1.0f - _36807;
                        precise float _36822 = _36810 * _36807;
                        bool _36823 = _36810 == 0.0f;
                        bool _36824 = _36807 == 0.0f;
                        float _36826 = (_36823 || _36824) ? 0.0f : _36822;
                        float4 _36830 = heap_Texture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((min((((_104 + 160u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0))), NULL_SLOT)).GatherRed(_61, float2((_36812 || (_36794 == 0.0f)) ? 0.0f : _36811, (_36817 || _36818) ? 0.0f : _36816));
                        uint _36832 = asuint(_36830.x);
                        uint _36834 = asuint(_36830.y);
                        uint _36836 = asuint(_36830.z);
                        uint _36838 = asuint(_36830.w);
                        bool _36840 = abs(mad(_36793, 2.0f, -1.0f)) < 1.0f;
                        precise float _36841 = _36804 * _36807;
                        bool _36842 = _36804 == 0.0f;
                        float _36844 = (_36842 || _36824) ? 0.0f : _36841;
                        precise float _36845 = _36810 * _36821;
                        bool _36846 = _36821 == 0.0f;
                        float _36848 = (_36823 || _36846) ? 0.0f : _36845;
                        precise float _36850 = _36821 * _36804;
                        float _36852 = (_36846 || _36842) ? 0.0f : _36850;
                        bool _36854 = abs(_36797) < 1.0f;
                        float _36856 = float(_36838 & 255u);
                        float _36858 = float(_36836 & 255u);
                        float _36860 = float(_36832 & 255u);
                        float _36862 = float(_36834 & 255u);
                        uint _36864 = (_36836 >> 8u) & 15u;
                        precise float _36865 = 0.0039215688593685626983642578125f * _36856;
                        float _36867 = (_36856 == 0.0f) ? 0.0f : _36865;
                        uint _36869 = (_36832 >> 8u) & 15u;
                        uint _36871 = (_36834 >> 8u) & 15u;
                        precise float _36872 = 0.0039215688593685626983642578125f * _36858;
                        float _36874 = (_36858 == 0.0f) ? 0.0f : _36872;
                        uint _36876 = (_36838 >> 8u) & 15u;
                        precise float _36877 = 0.0039215688593685626983642578125f * _36860;
                        float _36879 = (_36860 == 0.0f) ? 0.0f : _36877;
                        precise float _36880 = 0.0039215688593685626983642578125f * _36862;
                        float _36882 = (_36862 == 0.0f) ? 0.0f : _36880;
                        float _36884 = float(_36864 & 255u);
                        precise float _36885 = _36874 * _36874;
                        float _36887 = (_36874 == 0.0f) ? 0.0f : _36885;
                        precise float _36890 = _36879 * _36879;
                        precise float _36897 = _36867 * _36867;
                        precise float _36900 = _36882 * _36882;
                        uint _37368;
                        uint _37369;
                        uint _37370;
                        uint _37371;
                        if (_36840 ? (!_36854) : true)
                        {
                            _37368 = 1065353216u;
                            _37369 = asuint(_36848);
                            _37370 = 4294967295u;
                            _37371 = _33620;
                        }
                        else
                        {
                            precise float _36917 = _36752 + _36752;
                            precise float _36918 = _36710 * _36808;
                            precise float _36921 = 1.0f - mad(_36718, _36783, _36793);
                            precise float _36922 = _34696 + _34696;
                            precise float _36923 = _36718 * _36809;
                            float _36928 = abs(_36629);
                            precise float _36929 = _36928 * _36922;
                            float _36933 = ((_36928 == 0.0f) || (_36922 == 0.0f)) ? 0.0f : _36929;
                            uint _36938 = asuint(asfloat(table_lists.Load<uint>((_169 >> 2u) * 4 + 0)));
                            bool _36940 = (_36938 >> 31u) != 0u;
                            uint _36943 = _36940 ? (_36938 << 4u) : 0u;
                            uint _36944 = min((_36940 ? HEAP_VIEW_SLOT : _36938), NULL_SLOT);
                            uint _36947 = min(_36943, 2147483584u) >> 2u;
                            float3 _36957 = asfloat(uint3(heap_ByteAddressBuffer(_36944).Load<uint>(_36947 * 4 + 0), heap_ByteAddressBuffer(_36944).Load<uint>((_36947 + 1u) * 4 + 0), heap_ByteAddressBuffer(_36944).Load<uint>((_36947 + 2u) * 4 + 0)));
                            uint _36963 = min((_36943 + 16u), 2147483584u) >> 2u;
                            float3 _36973 = asfloat(uint3(heap_ByteAddressBuffer(_36944).Load<uint>(_36963 * 4 + 0), heap_ByteAddressBuffer(_36944).Load<uint>((_36963 + 1u) * 4 + 0), heap_ByteAddressBuffer(_36944).Load<uint>((_36963 + 2u) * 4 + 0)));
                            uint _36979 = min((_36943 + 32u), 2147483584u) >> 2u;
                            float3 _36989 = asfloat(uint3(heap_ByteAddressBuffer(_36944).Load<uint>(_36979 * 4 + 0), heap_ByteAddressBuffer(_36944).Load<uint>((_36979 + 1u) * 4 + 0), heap_ByteAddressBuffer(_36944).Load<uint>((_36979 + 2u) * 4 + 0)));
                            uint _36995 = min((_36943 + 48u), 2147483584u) >> 2u;
                            float3 _37005 = asfloat(uint3(heap_ByteAddressBuffer(_36944).Load<uint>(_36995 * 4 + 0), heap_ByteAddressBuffer(_36944).Load<uint>((_36995 + 1u) * 4 + 0), heap_ByteAddressBuffer(_36944).Load<uint>((_36995 + 2u) * 4 + 0)));
                            float _37006 = _37005.x;
                            float _37007 = _37005.y;
                            float _37008 = _37005.z;
                            uint _37013 = asuint(asfloat(table_lists.Load<uint>((_139 >> 2u) * 4 + 0)));
                            uint _37014 = min(_37013, NULL_SLOT);
                            uint _37023 = asuint(asfloat(view_shifts.Load<uint>((min((min(_37013, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                            uint _37024 = 16u + _37023;
                            uint _37032 = 20u + _37023;
                            uint _37040 = 24u + _37023;
                            uint _37048 = 28u + _37023;
                            uint _37059 = 32u + _37023;
                            uint _37067 = 36u + _37023;
                            uint _37075 = 40u + _37023;
                            uint _37083 = 44u + _37023;
                            uint _37091 = 48u + _37023;
                            precise float _37099 = _36751 + _36751;
                            precise float _37100 = (-0.0f) - _36917;
                            float _37101 = mad(_37100, _36718, 1.0f);
                            float4 _37113 = heap_Texture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((min((((_104 + 224u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0))), NULL_SLOT)).GatherRed(_61, float2((_36785 || _36812) ? 0.0f : _36918, (_36790 || _36817) ? 0.0f : _36923));
                            float _37118 = mad(_37099, _36710, -1.0f);
                            precise float _37121 = _36933 * _36757;
                            float _37124 = ((_36933 == 0.0f) || _36818) ? 0.0f : _37121;
                            float _37130 = mad(_36973.x, _36797, mad(_36973.y, _36921, _36973.z));
                            float _37132 = mad(_36957.x, _36797, mad(_36957.y, _36921, _36957.z));
                            float _37133 = mad(asfloat(heap_ByteAddressBuffer(_37014).Load<uint>((min(((_37048 < _37023) ? 28u : _37048), 2147483584u) >> 2u) * 4 + 0)), _37118, mad(_37101, asfloat(heap_ByteAddressBuffer(_37014).Load<uint>((min(((_37059 < _37023) ? 32u : _37059), 2147483584u) >> 2u) * 4 + 0)), asfloat(heap_ByteAddressBuffer(_37014).Load<uint>((min(((_37067 < _37023) ? 36u : _37067), 2147483584u) >> 2u) * 4 + 0))));
                            float _37134 = mad(_36989.x, _36797, mad(_36989.y, _36921, _36989.z));
                            precise float _37136 = ((((1065353216u | _33901) & 2147483647u) == 0u) ? asfloat(1065353216u & _33901) : max(1.0f, asfloat(_33901))) * asfloat((_36840 && (_36854 && (0.0f > _36629))) ? 1077936128u : 1099956224u);
                            float _37137 = mad(asfloat(heap_ByteAddressBuffer(_37014).Load<uint>((min(((_37024 < _37023) ? 16u : _37024), 2147483584u) >> 2u) * 4 + 0)), _37118, mad(_37101, asfloat(heap_ByteAddressBuffer(_37014).Load<uint>((min(((_37032 < _37023) ? 20u : _37032), 2147483584u) >> 2u) * 4 + 0)), asfloat(heap_ByteAddressBuffer(_37014).Load<uint>((min(((_37040 < _37023) ? 24u : _37040), 2147483584u) >> 2u) * 4 + 0))));
                            float _37138 = mad(asfloat(heap_ByteAddressBuffer(_37014).Load<uint>((min(((_37075 < _37023) ? 40u : _37075), 2147483584u) >> 2u) * 4 + 0)), _37118, mad(_37101, asfloat(heap_ByteAddressBuffer(_37014).Load<uint>((min(((_37083 < _37023) ? 44u : _37083), 2147483584u) >> 2u) * 4 + 0)), asfloat(heap_ByteAddressBuffer(_37014).Load<uint>((min(((_37091 < _37023) ? 48u : _37091), 2147483584u) >> 2u) * 4 + 0))));
                            precise float _37139 = _37136 * _37124;
                            float _37143 = ((_37136 == 0.0f) || (_37124 == 0.0f)) ? 0.0f : _37139;
                            float _37144 = abs(_37113.z);
                            precise float _37145 = _37130 * _37144;
                            bool _37146 = _37130 == 0.0f;
                            bool _37147 = _37144 == 0.0f;
                            float _37150 = abs(_37113.y);
                            precise float _37151 = _37130 * _37150;
                            bool _37152 = _37150 == 0.0f;
                            float _37155 = abs(_37113.w);
                            precise float _37156 = _37130 * _37155;
                            bool _37157 = _37155 == 0.0f;
                            precise float _37160 = _37132 * _37155;
                            bool _37161 = _37132 == 0.0f;
                            precise float _37164 = _37134 * _37155;
                            bool _37165 = _37134 == 0.0f;
                            precise float _37168 = _37132 * _37144;
                            precise float _37171 = (-0.0f) - ((_37146 || _37147) ? 0.0f : _37145);
                            float _37173 = abs(_37113.x);
                            precise float _37174 = _37130 * _37173;
                            bool _37175 = _37173 == 0.0f;
                            precise float _37178 = _37132 * _37150;
                            precise float _37181 = (-0.0f) - ((_37146 || _37152) ? 0.0f : _37151);
                            precise float _37183 = (-0.0f) - ((_37146 || _37157) ? 0.0f : _37156);
                            precise float _37185 = _37134 * _37144;
                            precise float _37188 = _37134 * _37150;
                            precise float _37191 = (-0.0f) - ((_37146 || _37175) ? 0.0f : _37174);
                            precise float _37193 = (-0.0f) - ((_37161 || _37147) ? 0.0f : _37168);
                            precise float _37195 = _37007 + mad(_37133, _36928, _37171);
                            precise float _37196 = (-0.0f) - ((_37161 || _37152) ? 0.0f : _37178);
                            precise float _37198 = _37132 * _37173;
                            precise float _37201 = _37007 + mad(_37133, _36928, _37181);
                            precise float _37202 = (-0.0f) - ((_37161 || _37157) ? 0.0f : _37160);
                            precise float _37204 = _37007 + mad(_37133, _36928, _37183);
                            precise float _37205 = (-0.0f) - ((_37165 || _37147) ? 0.0f : _37185);
                            precise float _37207 = (-0.0f) - ((_37165 || _37152) ? 0.0f : _37188);
                            precise float _37209 = (-0.0f) - asfloat(heap_ByteAddressBuffer(_36727).Load<uint>((min(((_36766 < _36736) ? 276u : _36766), 2147483584u) >> 2u) * 4 + 0));
                            precise float _37210 = _37209 * _37195;
                            bool _37211 = _37209 == 0.0f;
                            bool _37212 = _37195 == 0.0f;
                            precise float _37215 = _37006 + mad(_37137, _36928, _37193);
                            precise float _37216 = _37195 * _37195;
                            precise float _37218 = _37134 * _37173;
                            precise float _37221 = (-0.0f) - ((_37161 || _37175) ? 0.0f : _37198);
                            precise float _37223 = _37006 + mad(_37137, _36928, _37196);
                            precise float _37224 = _37209 * _37201;
                            bool _37225 = _37201 == 0.0f;
                            precise float _37228 = _37201 * _37201;
                            precise float _37230 = _37007 + mad(_37133, _36928, _37191);
                            precise float _37231 = (-0.0f) - ((_37165 || _37157) ? 0.0f : _37164);
                            precise float _37233 = _37209 * _37204;
                            bool _37234 = _37204 == 0.0f;
                            precise float _37237 = _37006 + mad(_37137, _36928, _37202);
                            precise float _37238 = _37204 * _37204;
                            precise float _37240 = (-0.0f) - ((_37165 || _37175) ? 0.0f : _37218);
                            precise float _37242 = _37006 + mad(_37137, _36928, _37221);
                            precise float _37243 = _37209 * _37230;
                            bool _37244 = _37230 == 0.0f;
                            precise float _37247 = _37008 + mad(_37138, _36928, _37205);
                            precise float _37248 = (-0.0f) - asfloat(heap_ByteAddressBuffer(_36727).Load<uint>((min(((_36758 < _36736) ? 272u : _36758), 2147483584u) >> 2u) * 4 + 0));
                            precise float _37251 = _37230 * _37230;
                            precise float _37253 = _37008 + mad(_37138, _36928, _37207);
                            precise float _37256 = _37008 + mad(_37138, _36928, _37231);
                            precise float _37259 = (-0.0f) - asfloat(heap_ByteAddressBuffer(_36727).Load<uint>((min(((_36774 < _36736) ? 280u : _36774), 2147483584u) >> 2u) * 4 + 0));
                            float _37260 = mad(_37259, _37247, mad(_37248, _37215, (_37211 || _37212) ? 0.0f : _37210));
                            precise float _37262 = _37008 + mad(_37138, _36928, _37240);
                            float _37265 = mad(_37259, _37253, mad(_37248, _37223, (_37211 || _37225) ? 0.0f : _37224));
                            float _37267 = mad(_37259, _37256, mad(_37248, _37237, (_37211 || _37234) ? 0.0f : _37233));
                            float _37269 = mad(_37259, _37262, mad(_37248, _37242, (_37211 || _37244) ? 0.0f : _37243));
                            precise float _37271 = (-0.0f) - _37260;
                            precise float _37273 = (-0.0f) - _37265;
                            precise float _37275 = (-0.0f) - _37267;
                            precise float _37277 = (-0.0f) - _37269;
                            float _37299 = asfloat((_36840 && (_36854 && ((0u != _36864) && (sqrt(mad(_37271, _37260, mad(_37247, _37247, mad(_37215, _37215, _37212 ? 0.0f : _37216)))) < _37143)))) ? 1065353216u : 0u);
                            precise float _37300 = _36826 * _37299;
                            float _37304 = ((_36826 == 0.0f) || (_37299 == 0.0f)) ? 0.0f : _37300;
                            float _37305 = asfloat((_36840 && (_36854 && ((0u != _36871) && (sqrt(mad(_37273, _37265, mad(_37253, _37253, mad(_37223, _37223, _37225 ? 0.0f : _37228)))) < _37143)))) ? 1065353216u : 0u);
                            precise float _37306 = _36844 * _37305;
                            float _37310 = ((_36844 == 0.0f) || (_37305 == 0.0f)) ? 0.0f : _37306;
                            float _37315 = asfloat((_36840 && (_36854 && ((0u != _36876) && (sqrt(mad(_37275, _37267, mad(_37256, _37256, mad(_37237, _37237, _37234 ? 0.0f : _37238)))) < _37143)))) ? 1065353216u : 0u);
                            precise float _37316 = _36848 * _37315;
                            float _37320 = ((_36848 == 0.0f) || (_37315 == 0.0f)) ? 0.0f : _37316;
                            float _37322 = asfloat((_36840 && (_36854 && ((0u != _36869) && (sqrt(mad(_37277, _37269, mad(_37262, _37262, mad(_37242, _37242, _37244 ? 0.0f : _37251)))) < _37143)))) ? 1065353216u : 0u);
                            precise float _37324 = _36852 * _37322;
                            float _37328 = ((_36852 == 0.0f) || (_37322 == 0.0f)) ? 0.0f : _37324;
                            precise float _37330 = mad(_36848, _37315, _37304) + mad(_36852, _37322, _37310);
                            uint _39575;
                            uint _39576;
                            uint _39577;
                            uint _39578;
                            if (9.9999997473787516355514526367188e-05f < _37330)
                            {
                                precise float _37332 = 1.0f / _37330;
                                precise float _37333 = _37332 * _37304;
                                bool _37334 = _37332 == 0.0f;
                                float _37337 = (_37334 || (_37304 == 0.0f)) ? 0.0f : _37333;
                                precise float _37338 = _37332 * _37320;
                                float _37341 = (_37334 || (_37320 == 0.0f)) ? 0.0f : _37338;
                                precise float _37342 = _37332 * _37310;
                                float _37345 = (_37334 || (_37310 == 0.0f)) ? 0.0f : _37342;
                                precise float _37346 = _37332 * _37328;
                                float _37349 = (_37334 || (_37328 == 0.0f)) ? 0.0f : _37346;
                                precise float _37351 = _36884 * _37337;
                                bool _37353 = _37337 == 0.0f;
                                precise float _37356 = _36887 * _37337;
                                _39575 = asuint(mad(float(_36869 & 255u), _37349, mad(float(_36871 & 255u), _37345, mad(float(_36876 & 255u), _37341, ((_36884 == 0.0f) || _37353) ? 0.0f : _37351))));
                                _39576 = asuint(_37349);
                                _39577 = 0u;
                                _39578 = asuint(mad((_36879 == 0.0f) ? 0.0f : _36890, _37349, mad((_36882 == 0.0f) ? 0.0f : _36900, _37345, mad((_36867 == 0.0f) ? 0.0f : _36897, _37341, ((_36887 == 0.0f) || _37353) ? 0.0f : _37356))));
                            }
                            else
                            {
                                _39575 = 1065353216u;
                                _39576 = asuint(_37328);
                                _39577 = 4294967295u;
                                _39578 = _33620;
                            }
                            _37368 = _39575;
                            _37369 = _39576;
                            _37370 = _39577;
                            _37371 = _39578;
                        }
                        bool _37372 = 4294967295u == _37370;
                        precise float _37375 = 1.0f / abs(_36629);
                        precise float _37378 = (-0.0f) - _19746;
                        _37392 = _37368;
                        _37393 = (0u != (_37372 ? ((_37372 && (abs(asfloat(_37372 ? asuint(mad(_37378, asfloat(_37372 ? asuint(_37375) : _37369), 1.0f)) : _37369)) >= asfloat(_33900))) ? uint(_37372) : 0u) : 0u)) ? 4294967295u : 0u;
                        _37394 = _37371;
                    }
                    uint _37484;
                    uint _37485;
                    if (4294967295u == _37393)
                    {
                        precise float _37398 = 1.0f / abs(asfloat(_33858));
                        float _37399 = asfloat(_33845);
                        precise float _37400 = 0.25f * _37399;
                        bool _37401 = _37399 == 0.0f;
                        precise float _37403 = 1.0f / _19746;
                        float _37404 = asfloat(_33620);
                        precise float _37408 = 1.0f / abs(asfloat(_33877));
                        precise float _37410 = (-0.0f) - abs(_36629);
                        float _37412 = asfloat(_33849);
                        precise float _37416 = 1.0f / abs(asfloat(_33876));
                        bool _37419 = 0.02500000037252902984619140625f > abs(mad(_37410, _37398, 1.0f));
                        float _37420 = asfloat(_33855);
                        bool _37425 = 0.02500000037252902984619140625f > abs(mad(_37410, _37403, 1.0f));
                        bool _37428 = 0.02500000037252902984619140625f > abs(mad(_37410, _37408, 1.0f));
                        bool _37432 = 0.02500000037252902984619140625f > abs(mad(_37410, _37416, 1.0f));
                        uint _39573;
                        uint _39574;
                        if (_37419 ? false : (_37425 ? false : (_37428 ? false : (!_37432))))
                        {
                            _39573 = 0u;
                            _39574 = asuint(mad(0.25f, _37420, mad(0.25f, _37412, mad(0.25f, _37404, _37401 ? 0.0f : _37400))));
                        }
                        else
                        {
                            float _37439 = asfloat(_37425 ? 1065353216u : 0u);
                            float _37440 = asfloat(_37419 ? 1065353216u : 0u);
                            precise float _37441 = _37439 + _37440;
                            float _37442 = asfloat(_37432 ? 1065353216u : 0u);
                            float _37443 = asfloat(_37428 ? 1065353216u : 0u);
                            precise float _37444 = _37442 + _37443;
                            precise float _37445 = _37441 + _37444;
                            precise float _37446 = 1.0f / _37445;
                            precise float _37447 = _37446 * _37440;
                            bool _37448 = _37446 == 0.0f;
                            float _37451 = (_37448 || (_37440 == 0.0f)) ? 0.0f : _37447;
                            precise float _37452 = _37446 * _37439;
                            float _37455 = (_37448 || (_37439 == 0.0f)) ? 0.0f : _37452;
                            precise float _37456 = _37446 * _37443;
                            float _37459 = (_37448 || (_37443 == 0.0f)) ? 0.0f : _37456;
                            precise float _37460 = _37446 * _37442;
                            float _37463 = (_37448 || (_37442 == 0.0f)) ? 0.0f : _37460;
                            precise float _37464 = _37399 * _37451;
                            bool _37465 = _37451 == 0.0f;
                            float _37468 = asfloat(_33890);
                            precise float _37469 = _37468 * _37451;
                            _39573 = asuint(mad(asfloat(_33885), _37463, mad(asfloat(_33886), _37459, mad(asfloat(_33881), _37455, ((_37468 == 0.0f) || _37465) ? 0.0f : _37469))));
                            _39574 = asuint(mad(_37420, _37463, mad(_37412, _37459, mad(_37404, _37455, (_37401 || _37465) ? 0.0f : _37464))));
                        }
                        _37484 = _39573;
                        _37485 = _39574;
                    }
                    else
                    {
                        _37484 = _37392;
                        _37485 = _37394;
                    }
                    uint _37488 = (0.000244140625f <= asfloat(_37485)) ? _37485 : 0u;
                    float _37494 = asfloat(_37488);
                    uint _37509;
                    uint _37510;
                    uint _37511;
                    if (countbits(WaveActiveBallot(!(asfloat(WaveReadLaneAt(_37488, firstbitlow(WaveActiveBallot(true).x))) == _37494)).x) != 0u)
                    {
                        _37509 = 0u;
                        _37510 = 0u;
                        _37511 = 0u;
                    }
                    else
                    {
                        _37509 = _36566;
                        _37510 = ((0u != _36567) && (0.0f == _37494)) ? 128u : 0u;
                        _37511 = ((0u != _36568) && (1.0f == _37494)) ? 32u : 0u;
                    }
                    precise float _37514 = 0.5f + asfloat(_37484);
                    uint _37515 = uint(_37514);
                    heap_RWTexture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((_34587 >> 2u) * 4 + 0))), NULL_SLOT))[uint2(_19186, _19187)] = asfloat((((15u < _37515) ? 15u : _37515) << 8u) | uint(mad(255.0f, sqrt(_37494), 0.5f))).xxxx;
                    uint _37550;
                    if (_33832)
                    {
                        _37550 = 0u;
                    }
                    else
                    {
                        bool _37537 = !(!(0.0f <= _33650));
                        uint _39572;
                        if (countbits(WaveActiveBallot(_37537).x) != 0u)
                        {
                            _39572 = (((countbits(WaveActiveBallot(_33626 ? false : _37537).x) != 0u) ? 0u : 1u) != 0u) ? 16u : 0u;
                        }
                        else
                        {
                            _39572 = 0u;
                        }
                        _37550 = _39572;
                    }
                    float _37572 = asfloat(_34643);
                    precise float _37573 = 0.02083333395421504974365234375f * _37572;
                    heap_RWTexture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((_114 >> 2u) * 4 + 0))), NULL_SLOT))[uint2(_131, _134)] = asfloat(((_37510 | (_33832 ? 2u : 0u)) | _37511) | _37550).xxxx;
                    bool _37580 = _37509 != 0u;
                    float _37583 = asfloat(_37580 ? 0u : asuint((_37572 == 0.0f) ? 0.0f : _37573));
                    heap_RWTexture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((min((((_104 + 288u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0))), NULL_SLOT))[uint2(_131, _134)] = float4(_37583, asfloat(_37580 ? 0u : 1065353216u), _37583, _37583);
                }
                _40744 = _40743;
            }
            _39334 = _40744;
        }
        else
        {
            _39334 = _40727;
        }
        if (_39334)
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
