// a96bb7e19625fc8d, compute: RTShadowTrace32TemporalHQ_OneOver2RPPFarOnly.
//
// The layer's translation of the console program, its walks left in, turned into HLSL
// (bindings restored as the translation makes them), with these changes, each marked where it is:
// - each walk of the console's ray-tracing structure (`// site N`) is a host ray query of the structure view
//   the walk reads (a96bb7e19625fc8d.compute.views); the root load before it (header +48) is the constant 1, so the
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
// | 0 | far | 0x1e08 | 0x2d18 | scene0 | _3492 (v24) | _3567 (v42) | asfloat(1166016512u) | 65535u > v41 (0x2c3c) | _7078 v25 BaryJ _7079 v26 BaryI _7080 v31 CommittedTOrEntry _7081 v32 Hit _7082 v35 Instance _7083 v41 count | Contribution, Base, Geometry, Base, Primitive |
// | 1 | far | 0x4fa0 | 0x5ea0 | scene0 | _10876 (v49) | _10897 (v45) | asfloat(1166016512u) | 65535u > v40 (0x5dcc) | _14327 v25 BaryJ _14328 v26 BaryI _14329 v38 CommittedTOrEntry _14330 v39 Hit _14331 v40 count _14332 v42 Instance | Contribution, Base, Geometry, Base, Primitive |
// | 2 | far | 0x9598 | 0xa4b8 | scene0 | _20308 (v8) | _20377 (v32) | asfloat(1166016512u) | 65535u > v31 (0xa3dc) | _23852 v15 BaryJ _23853 v16 BaryI _23854 v21 CommittedTOrEntry _23855 v22 Hit _23856 v24 Instance _23857 v31 count | Contribution, Base, Geometry, Base, Primitive |
// | 3 | far | 0xc740 | 0xd650 | scene0 | _27633 (v39) | _27654 (v35) | asfloat(1166016512u) | 65535u > v30 (0xd57c) | _31088 v15 BaryJ _31089 v16 BaryI _31090 v28 CommittedTOrEntry _31091 v29 Hit _31092 v30 count _31093 v31 Instance | Contribution, Base, Geometry, Base, Primitive |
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

static uint _186;
static bool _35509;

static const uint _71[46] = { 0u, 0u, 0u, 1u, 3212902400u, 3214868480u, 3214868480u, 3214868480u, 3214868480u, 3214868480u, 3214868480u, 3214868480u, 3214868480u, 3214868480u, 3214868480u, 3214868480u, 3214868480u, 3214868480u, 3214868480u, 3214868480u, 3214868480u, 3214868480u, 3214868480u, 3214868480u, 3214868480u, 3214868480u, 3214868480u, 3214868480u, 3214868480u, 3214868480u, 3214868480u, 3214868480u, 3214868480u, 3214868480u, 3214868480u, 3214868480u, 3214868480u, 3214868480u, 3214868480u, 3214868480u, 3214868480u, 3214868480u, 3214868480u, 3214868480u, 3214868480u, 3214868480u };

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

// The host top levels of the structure views (a96bb7e19625fc8d.compute.views).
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

// The candidate body of site 0 (console C 0x28c8 .. J 0x2b0c): the walk's, as the translation has it,
// with what it reads of the walk from the query (header). Arguments: a0 _161, a1 _1813, a2 _3460, a3 _1820, a4 _3461, a5 _1809, a6 _3459, a7 _64.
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

// The candidate body of site 1 (console C 0x5a58 .. J 0x5c9c): the walk's, as the translation has it,
// with what it reads of the walk from the query (header). Arguments: a0 _161, a1 _8962, a2 _10794, a3 _8971, a4 _10796, a5 _8965, a6 _10795, a7 _64.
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

// The candidate body of site 2 (console C 0xa068 .. J 0xa2ac): the walk's, as the translation has it,
// with what it reads of the walk from the query (header). Arguments: a0 _161, a1 _18700, a2 _20280, a3 _18707, a4 _20281, a5 _18696, a6 _20279, a7 _64.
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

// The candidate body of site 3 (console C 0xd208 .. J 0xd44c): the walk's, as the translation has it,
// with what it reads of the walk from the query (header). Arguments: a0 _161, a1 _25723, a2 _27552, a3 _25729, a4 _27553, a5 _25720, a6 _27551, a7 _64.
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
    uint _88 = WaveReadLaneFirst(gl_LocalInvocationIndex);
    uint _93 = (_88 & 4294967264u) + WaveGetLaneIndex();
    uint _94 = _93 % 8u;
    uint4 _103 = asuint(_58_m0[1u]);
    uint _104 = _103.y;
    uint _107 = (gl_WorkGroupID.y << 2u) + ((_93 / 8u) % 4u);
    uint _114 = min((((_104 + 320u) >> 5u) << 2u), 2147483584u);
    uint _128 = (gl_WorkGroupID.x << 3u) + _94;
    uint _130 = (_107 >> 2u) & 536870911u;
    uint _132 = _128 >> 3u;
    uint _137 = min((((_104 + 96u) >> 5u) << 2u), 2147483584u);
    uint _142 = asuint(asfloat(table_lists.Load<uint>((_137 >> 2u) * 4 + 0)));
    uint _143 = min(_142, NULL_SLOT);
    uint _154 = asuint(asfloat(view_shifts.Load<uint>((min((min(_142, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
    uint _155 = _107 << 1u;
    float4 _156 = heap_RWTexture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((_114 >> 2u) * 4 + 0))), NULL_SLOT))[uint2(_132, _130)].xxxx;
    uint _161 = _103.x;
    uint _166 = min((((_161 + 2240u) >> 5u) << 2u), 2147483584u);
    uint _171 = asuint(asfloat(table_lists.Load<uint>((_166 >> 2u) * 4 + 0)));
    bool _175 = (_171 >> 31u) != 0u;
    uint _180 = min((_175 ? HEAP_VIEW_SLOT : _171), NULL_SLOT);
    uint _194 = 72u + _154;
    float _202 = asfloat(heap_ByteAddressBuffer(_143).Load<uint>((min(((_194 < _154) ? 72u : _194), 2147483584u) >> 2u) * 4 + 0));
    uint _203 = 76u + _154;
    float _211 = asfloat(heap_ByteAddressBuffer(_143).Load<uint>((min(((_203 < _154) ? 76u : _203), 2147483584u) >> 2u) * 4 + 0));
    uint _212 = 80u + _154;
    float _220 = asfloat(heap_ByteAddressBuffer(_143).Load<uint>((min(((_212 < _154) ? 80u : _212), 2147483584u) >> 2u) * 4 + 0));
    bool _223 = 1u == (1u & (asuint(_156.x) >> 1u));
    uint _224 = _223 ? 0u : asuint(asfloat(uint4(_186, _186, _186, heap_ByteAddressBuffer(_180).Load<uint>(((min(((_175 ? (_171 << 4u) : 0u) + 208u), 2147483584u) >> 2u) + 3u) * 4 + 0))).w);
    uint _226 = 1u & (_224 + _94);
    uint _228 = (_226 << 3u) + 62088u;
    uint _231 = (_228 - 62088u) >> 2u;
    uint _237 = _71[(_231 > 45u) ? 45u : _231];
    uint _240 = ((_228 + 4u) - 62088u) >> 2u;
    uint _244 = _71[(_240 > 45u) ? 45u : _240];
    uint _245 = _237 + _128;
    uint _246 = _244 + _155;
    float _247 = float(_245);
    float _248 = float(_246);
    precise float _249 = 0.5f + _247;
    precise float _251 = 0.5f + _248;
    precise float _252 = _211 * _249;
    precise float _253 = _220 * _251;
    uint _263 = _103.w;
    uint4 _266 = asuint(_58_m0[2u]);
    uint _267 = _266.x;
    uint _268 = _266.y;
    if (!((0.0f > _252) || ((1.0f <= _252) || ((0.0f > _253) || (1.0f <= _253)))))
    {
        uint _273 = min((((_104 + 192u) >> 5u) << 2u), 2147483584u);
        uint _287 = min((((_161 + 800u) >> 5u) << 2u), 2147483584u);
        uint _300 = asuint(asfloat(table_lists.Load<uint>((_137 >> 2u) * 4 + 0)));
        uint _301 = min(_300, NULL_SLOT);
        uint _310 = asuint(asfloat(view_shifts.Load<uint>((min((min(_300, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
        uint _311 = 4u + _310;
        float _318 = asfloat(heap_ByteAddressBuffer(_301).Load<uint>((min(((_311 < _310) ? 4u : _311), 2147483584u) >> 2u) * 4 + 0));
        uint _319 = 8u + _310;
        float _326 = asfloat(heap_ByteAddressBuffer(_301).Load<uint>((min(((_319 < _310) ? 8u : _319), 2147483584u) >> 2u) * 4 + 0));
        uint _327 = 12u + _310;
        float4 _336 = heap_Texture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((_273 >> 2u) * 4 + 0))), NULL_SLOT)).Load(int3(uint2(_245, _246), 0u));
        float _338 = _336.x;
        uint _342 = asuint(heap_Texture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((_287 >> 2u) * 4 + 0))), NULL_SLOT)).Load(int3(uint2(_245, _246), 0u)).y);
        precise float _343 = asfloat(heap_ByteAddressBuffer(_301).Load<uint>((min(((_327 < _310) ? 12u : _327), 2147483584u) >> 2u) * 4 + 0)) + 1.0f;
        precise float _344 = _343 - _338;
        precise float _350 = 1.0f / _344;
        precise float _355 = _326 * _350;
        precise float _358 = (-0.0f) - _355;
        float _360 = ((1u == (3u & _342)) || ((2u == (7u & _342)) || (1u == (1u & (_342 >> 6u))))) ? _358 : _355;
        uint _361 = asuint(_360);
        bool _362 = 0.0f == _338;
        bool _35494;
        bool _36591;
        if (_362)
        {
            uint _368 = min(asuint(asfloat(table_lists.Load<uint>((_273 >> 2u) * 4 + 0))), NULL_SLOT);
            uint _371 = 4294967294u & _245;
            uint _373 = 1u | _245;
            uint _374 = 4294967294u & _246;
            uint _375 = 1u | _246;
            float4 _376 = heap_Texture2D_float4(_368).Load(int3(uint2(_373, _374), 0u));
            float _378 = _376.x;
            float4 _380 = heap_Texture2D_float4(_368).Load(int3(uint2(_371, _374), 0u));
            float _382 = _380.x;
            float4 _384 = heap_Texture2D_float4(_368).Load(int3(uint2(_371, _375), 0u));
            float _386 = _384.x;
            float4 _388 = heap_Texture2D_float4(_368).Load(int3(uint2(_373, _375), 0u));
            float _390 = _388.x;
            bool _392 = _378 > _382;
            uint _393 = _392 ? asuint(_378) : asuint(_382);
            bool _396 = _386 > asfloat(_393);
            uint _397 = _396 ? asuint(_386) : _393;
            bool _400 = _390 > asfloat(_397);
            uint _401 = _400 ? 3u : (_396 ? 2u : uint(_392));
            uint _405 = (_401 & 1u) | _371;
            uint _406 = (_401 >> 1u) | _374;
            bool _408 = 0.0f == asfloat(_400 ? asuint(_390) : _397);
            if (_408)
            {
                heap_RWTexture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((_114 >> 2u) * 4 + 0))), NULL_SLOT))[uint2(_132, _130)] = 0.0f.xxxx;
            }
            bool _35496;
            bool _36590;
            if (_408)
            {
                _36590 = false;
                _35496 = true;
            }
            else
            {
                float _436 = float(_406);
                float _437 = float(_405);
                precise float _439 = 0.5f + _436;
                precise float _440 = 0.5f + _437;
                precise float _442 = _220 * _439;
                precise float _443 = _211 * _440;
                uint _444 = ((1u ^ _226) << 3u) + 62088u;
                uint _449 = asuint(asfloat(table_lists.Load<uint>((_166 >> 2u) * 4 + 0)));
                bool _451 = (_449 >> 31u) != 0u;
                uint _455 = min((_451 ? HEAP_VIEW_SLOT : _449), NULL_SLOT);
                float _462 = asfloat(heap_ByteAddressBuffer(_455).Load<uint>((min(((_451 ? (_449 << 4u) : 0u) + 208u), 2147483584u) >> 2u) * 4 + 0));
                uint _469 = asuint(heap_Texture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((_287 >> 2u) * 4 + 0))), NULL_SLOT)).Load(int3(uint2(_405, _406), 0u)).y);
                uint _471 = (_444 - 62088u) >> 2u;
                uint _475 = _71[(_471 > 45u) ? 45u : _471];
                uint _478 = ((_444 + 4u) - 62088u) >> 2u;
                uint _482 = _71[(_478 > 45u) ? 45u : _478];
                precise float _483 = _343 - heap_Texture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((_273 >> 2u) * 4 + 0))), NULL_SLOT)).Load(int3(uint2(_405, _406), 0u)).x;
                precise float _488 = 1.0f / _483;
                precise float _494 = _326 * _488;
                precise float _497 = (-0.0f) - _494;
                float _498 = ((1u == (3u & _469)) || ((2u == (7u & _469)) || (1u == (1u & (_469 >> 6u))))) ? _497 : _494;
                uint _499 = asuint(_498);
                uint _500 = _475 + _128;
                uint _501 = _482 + _155;
                precise float _504 = abs(_498) * _462;
                uint _505 = 2147483647u & _499;
                bool _507 = 0.0f > _498;
                precise float _508 = _504 + _504;
                uint _890;
                uint _891;
                if (_507)
                {
                    float4 _522 = heap_Texture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((min((((_104 + 256u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0))), NULL_SLOT)).Load(int3(uint2(_405, _406), 0u));
                    precise float _526 = _211 * _522.x;
                    precise float _527 = _526 + _443;
                    uint _528 = asuint(_527);
                    precise float _529 = _220 * _522.y;
                    precise float _530 = _529 + _442;
                    uint _531 = asuint(_530);
                    precise float _532 = _527 * 2.0f;
                    precise float _534 = _532 + (-1.0f);
                    precise float _536 = _530 * 2.0f;
                    precise float _537 = _536 + (-1.0f);
                    bool _539 = abs(_534) < 1.0f;
                    bool _541 = abs(_537) < 1.0f;
                    precise float _542 = _530 + _530;
                    uint _882;
                    if (_539 ? (!_541) : true)
                    {
                        _882 = 0u;
                    }
                    else
                    {
                        uint _550 = asuint(asfloat(table_lists.Load<uint>((_137 >> 2u) * 4 + 0)));
                        uint _551 = min(_550, NULL_SLOT);
                        uint _560 = asuint(asfloat(view_shifts.Load<uint>((min((min(_550, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                        uint _581 = asuint(asfloat(table_lists.Load<uint>((min(((_104 >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                        uint _582 = min(_581, NULL_SLOT);
                        uint _591 = asuint(asfloat(view_shifts.Load<uint>((min((min(_581, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                        precise float _592 = 1.0f - _542;
                        precise float _593 = _442 * (-2.0f);
                        precise float _595 = _593 + 1.0f;
                        precise float _596 = _443 * 2.0f;
                        precise float _597 = _596 + (-1.0f);
                        float _598 = asfloat(_505);
                        precise float _599 = _598 + _598;
                        uint _600 = 16u + _560;
                        uint _609 = 20u + _560;
                        uint _618 = 24u + _560;
                        uint _627 = 28u + _560;
                        uint _638 = WaveGetLaneIndex() & 4294967292u;
                        float _648 = asfloat(QuadReadLaneAt(_528, 0u));
                        float _649 = asfloat(QuadReadLaneAt(_531, 0u));
                        precise float _654 = asfloat(QuadReadLaneAt(_528, 1u)) - _648;
                        precise float _655 = asfloat(QuadReadLaneAt(_528, 2u)) - _648;
                        precise float _656 = asfloat(QuadReadLaneAt(_531, 1u)) - _649;
                        precise float _657 = asfloat(QuadReadLaneAt(_531, 2u)) - _649;
                        uint _666 = 32u + _560;
                        uint _675 = 36u + _560;
                        uint _684 = 40u + _560;
                        uint _697 = asuint(asfloat(table_lists.Load<uint>((_166 >> 2u) * 4 + 0)));
                        bool _699 = (_697 >> 31u) != 0u;
                        uint _702 = _699 ? (_697 << 4u) : 0u;
                        uint _703 = min((_699 ? HEAP_VIEW_SLOT : _697), NULL_SLOT);
                        uint _706 = min(_702, 2147483584u) >> 2u;
                        float3 _717 = asfloat(uint3(heap_ByteAddressBuffer(_703).Load<uint>(_706 * 4 + 0), heap_ByteAddressBuffer(_703).Load<uint>((_706 + 1u) * 4 + 0), heap_ByteAddressBuffer(_703).Load<uint>((_706 + 2u) * 4 + 0)));
                        uint _723 = min((_702 + 16u), 2147483584u) >> 2u;
                        float3 _733 = asfloat(uint3(heap_ByteAddressBuffer(_703).Load<uint>(_723 * 4 + 0), heap_ByteAddressBuffer(_703).Load<uint>((_723 + 1u) * 4 + 0), heap_ByteAddressBuffer(_703).Load<uint>((_723 + 2u) * 4 + 0)));
                        uint _739 = min((_702 + 32u), 2147483584u) >> 2u;
                        float3 _749 = asfloat(uint3(heap_ByteAddressBuffer(_703).Load<uint>(_739 * 4 + 0), heap_ByteAddressBuffer(_703).Load<uint>((_739 + 1u) * 4 + 0), heap_ByteAddressBuffer(_703).Load<uint>((_739 + 2u) * 4 + 0)));
                        uint _756 = min((_702 + 48u), 2147483584u) >> 2u;
                        float3 _766 = asfloat(uint3(heap_ByteAddressBuffer(_703).Load<uint>(_756 * 4 + 0), heap_ByteAddressBuffer(_703).Load<uint>((_756 + 1u) * 4 + 0), heap_ByteAddressBuffer(_703).Load<uint>((_756 + 2u) * 4 + 0)));
                        uint _770 = 44u + _560;
                        uint _779 = 48u + _560;
                        uint _787 = 272u + _591;
                        uint _796 = 276u + _591;
                        uint _805 = 280u + _591;
                        precise float _814 = asfloat(heap_ByteAddressBuffer(_551).Load<uint>((min(((_609 < _560) ? 20u : _609), 2147483584u) >> 2u) * 4 + 0)) * _595;
                        precise float _815 = asfloat(heap_ByteAddressBuffer(_551).Load<uint>((min(((_666 < _560) ? 32u : _666), 2147483584u) >> 2u) * 4 + 0)) * _595;
                        precise float _816 = asfloat(heap_ByteAddressBuffer(_551).Load<uint>((min(((_600 < _560) ? 16u : _600), 2147483584u) >> 2u) * 4 + 0)) * _597;
                        precise float _817 = _816 + _814;
                        precise float _818 = _733.y * _592;
                        precise float _819 = _717.y * _592;
                        precise float _820 = _749.y * _592;
                        precise float _821 = asfloat(heap_ByteAddressBuffer(_551).Load<uint>((min(((_627 < _560) ? 28u : _627), 2147483584u) >> 2u) * 4 + 0)) * _597;
                        precise float _822 = _821 + _815;
                        precise float _823 = asfloat(heap_ByteAddressBuffer(_551).Load<uint>((min(((_770 < _560) ? 44u : _770), 2147483584u) >> 2u) * 4 + 0)) * _595;
                        precise float _824 = _733.x * _534;
                        precise float _825 = _824 + _818;
                        precise float _826 = _717.x * _534;
                        precise float _827 = _826 + _819;
                        precise float _828 = _749.x * _534;
                        precise float _829 = _828 + _820;
                        precise float _830 = asfloat(heap_ByteAddressBuffer(_551).Load<uint>((min(((_675 < _560) ? 36u : _675), 2147483584u) >> 2u) * 4 + 0)) + _822;
                        precise float _831 = asfloat(heap_ByteAddressBuffer(_551).Load<uint>((min(((_684 < _560) ? 40u : _684), 2147483584u) >> 2u) * 4 + 0)) * _597;
                        precise float _832 = _831 + _823;
                        precise float _833 = _733.z + _825;
                        precise float _834 = _717.z + _827;
                        precise float _835 = asfloat(heap_ByteAddressBuffer(_551).Load<uint>((min(((_618 < _560) ? 24u : _618), 2147483584u) >> 2u) * 4 + 0)) + _817;
                        precise float _836 = _749.z + _829;
                        float _837 = abs(heap_Texture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((min((((_104 + 224u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0))), NULL_SLOT)).SampleGrad(_61, float2(_527, _530), float2(_654, _656), float2(_655, _657)).x);
                        precise float _838 = _837 * _833;
                        precise float _839 = _837 * _834;
                        precise float _840 = _837 * _836;
                        precise float _841 = (-0.0f) - _838;
                        precise float _842 = _598 * _830;
                        precise float _843 = _842 + _841;
                        precise float _844 = asfloat(heap_ByteAddressBuffer(_551).Load<uint>((min(((_779 < _560) ? 48u : _779), 2147483584u) >> 2u) * 4 + 0)) + _832;
                        precise float _845 = (-0.0f) - _839;
                        precise float _846 = _598 * _835;
                        precise float _847 = _846 + _845;
                        precise float _848 = 1.0f / _202;
                        precise float _849 = _766.y + _843;
                        precise float _850 = (-0.0f) - _840;
                        precise float _851 = _598 * _844;
                        precise float _852 = _851 + _850;
                        precise float _853 = _766.x + _847;
                        precise float _854 = asfloat(heap_ByteAddressBuffer(_582).Load<uint>((min(((_796 < _591) ? 276u : _796), 2147483584u) >> 2u) * 4 + 0)) * _849;
                        precise float _855 = _849 * _849;
                        precise float _856 = _766.z + _852;
                        precise float _857 = (-0.0f) - asfloat(heap_ByteAddressBuffer(_582).Load<uint>((min(((_787 < _591) ? 272u : _787), 2147483584u) >> 2u) * 4 + 0));
                        precise float _858 = (-0.0f) - _854;
                        precise float _859 = _853 * _857;
                        precise float _860 = _859 + _858;
                        precise float _861 = _853 * _853;
                        precise float _862 = _861 + _855;
                        precise float _863 = _318 * _599;
                        precise float _864 = (-0.0f) - _856;
                        precise float _865 = asfloat(heap_ByteAddressBuffer(_582).Load<uint>((min(((_805 < _591) ? 280u : _805), 2147483584u) >> 2u) * 4 + 0)) * _864;
                        precise float _866 = _865 + _860;
                        precise float _867 = _856 * _856;
                        precise float _868 = _867 + _862;
                        precise float _869 = _863 * _848;
                        precise float _870 = (-0.0f) - _866;
                        precise float _871 = _866 * _870;
                        precise float _872 = _871 + _868;
                        precise float _873 = _869 + _869;
                        precise float _875 = 1.5f * _873;
                        _882 = (_539 && (_541 && (sqrt(_872) > _875))) ? 4294967295u : 0u;
                    }
                    bool _887 = countbits(WaveActiveBallot(4294967295u == _882).x) > 16u;
                    _890 = uint(_887);
                    _891 = _887 ? 1u : 2u;
                }
                else
                {
                    _890 = 0u;
                    _891 = 2u;
                }
                uint _896 = min((((_161 + 1664u) >> 5u) << 2u), 2147483584u);
                uint _910 = asuint(asfloat(table_lists.Load<uint>((_137 >> 2u) * 4 + 0)));
                uint _911 = min(_910, NULL_SLOT);
                uint _920 = asuint(asfloat(view_shifts.Load<uint>((min((min(_910, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                precise float _921 = _442 * (-2.0f);
                precise float _922 = _921 + 1.0f;
                precise float _923 = _443 * 2.0f;
                precise float _924 = _923 + (-1.0f);
                precise float _925 = 1.0f / float(_891);
                float4 _926 = heap_Texture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((_896 >> 2u) * 4 + 0))), NULL_SLOT)).Load(int3(uint2(_405, _406), 0u));
                uint _934 = min((((_161 + 320u) >> 5u) << 2u), 2147483584u);
                uint _939 = asuint(asfloat(table_lists.Load<uint>((_934 >> 2u) * 4 + 0)));
                uint _940 = min(_939, NULL_SLOT);
                uint _949 = asuint(asfloat(view_shifts.Load<uint>((min((min(_939, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                uint _954 = min((((_161 + 1376u) >> 5u) << 2u), 2147483584u);
                uint _967 = min((((_104 + 416u) >> 5u) << 2u), 2147483584u);
                uint _972 = asuint(asfloat(table_lists.Load<uint>((_967 >> 2u) * 4 + 0)));
                bool _974 = (_972 >> 31u) != 0u;
                uint _977 = _974 ? (_972 << 4u) : 0u;
                uint _978 = min((_974 ? HEAP_VIEW_SLOT : _972), NULL_SLOT);
                uint _1006 = 308u + _949;
                float _1014 = asfloat(heap_ByteAddressBuffer(_940).Load<uint>((min(((_1006 < _949) ? 308u : _1006), 2147483584u) >> 2u) * 4 + 0));
                float4 _1015 = heap_Texture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((_954 >> 2u) * 4 + 0))), NULL_SLOT)).Load(int3(uint2(_405, _406), 0u));
                float _1017 = _1015.x;
                uint _1018 = asuint(_1017);
                uint _1021 = 40u + _920;
                float _1028 = asfloat(heap_ByteAddressBuffer(_911).Load<uint>((min(((_1021 < _920) ? 40u : _1021), 2147483584u) >> 2u) * 4 + 0));
                uint _1029 = 44u + _920;
                float _1036 = asfloat(heap_ByteAddressBuffer(_911).Load<uint>((min(((_1029 < _920) ? 44u : _1029), 2147483584u) >> 2u) * 4 + 0));
                uint _1037 = 48u + _920;
                float _1044 = asfloat(heap_ByteAddressBuffer(_911).Load<uint>((min(((_1037 < _920) ? 48u : _1037), 2147483584u) >> 2u) * 4 + 0));
                uint _1045 = 16u + _920;
                uint _1053 = 20u + _920;
                uint _1061 = 24u + _920;
                uint _1069 = 28u + _920;
                uint _1077 = 32u + _920;
                uint _1085 = 36u + _920;
                precise float _1093 = _1036 * _922;
                precise float _1094 = asfloat(heap_ByteAddressBuffer(_911).Load<uint>((min(((_1053 < _920) ? 20u : _1053), 2147483584u) >> 2u) * 4 + 0)) * _922;
                precise float _1095 = _1028 * _924;
                precise float _1096 = _1095 + _1093;
                precise float _1097 = asfloat(heap_ByteAddressBuffer(_911).Load<uint>((min(((_1045 < _920) ? 16u : _1045), 2147483584u) >> 2u) * 4 + 0)) * _924;
                precise float _1098 = _1097 + _1094;
                precise float _1099 = _1044 + _1096;
                precise float _1100 = asfloat(heap_ByteAddressBuffer(_911).Load<uint>((min(((_1061 < _920) ? 24u : _1061), 2147483584u) >> 2u) * 4 + 0)) + _1098;
                float _1101 = asfloat(_505);
                precise float _1102 = _1101 * _1100;
                precise float _1103 = _1102 + 0.0f;
                precise float _1104 = 255.0f * _926.y;
                precise float _1106 = 255.0f * _926.z;
                precise float _1107 = 255.0f * _926.w;
                uint _1111 = (uint(_1106) << 8u) | uint(_1104);
                precise float _1113 = 4294966784.0f * _925;
                uint _1122 = uint((_925 == 0.0f) ? 0.0f : _1113);
                precise float _1127 = _1017 * 2.0f;
                precise float _1128 = _1127 + (-1.0f);
                precise float _1130 = 0.00024420025874860584735870361328125f * float(4095u & _1111);
                precise float _1133 = abs(_1128) * _1128;
                precise float _1134 = 0.00024420025874860584735870361328125f * float((((uint(_1107) << 16u) | _1111) >> 12u) & 4095u);
                precise float _1135 = _1130 * 2.0f;
                precise float _1136 = _1135 + (-1.0f);
                precise float _1144 = _1134 * 2.0f;
                precise float _1145 = _1144 + (-1.0f);
                precise float _1147 = 1.0f - abs(_1136);
                precise float _1150 = _1147 - abs(_1145);
                uint _1156 = uint((uint64_t(_224) * uint64_t(_1122 + uint((uint64_t(_1122) * uint64_t((-_891) * _1122)) >> 32ull))) >> 32ull);
                precise float _1157 = (-0.0f) - _1150;
                float _1163 = clamp(((asuint(_1157) & 2147483647u) == 0u) ? _1157 : max(_1157, _1157), 0.0f, 1.0f);
                precise float _1164 = (-0.0f) - _1163;
                precise float _1169 = _1145 + ((0.0f <= _1145) ? _1164 : _1163);
                precise float _1171 = asfloat(heap_ByteAddressBuffer(_911).Load<uint>((min(((_1077 < _920) ? 32u : _1077), 2147483584u) >> 2u) * 4 + 0)) * _922;
                uint _1172 = _224 - (_1156 * _891);
                precise float _1173 = _1136 + ((0.0f <= _1136) ? _1164 : _1163);
                precise float _1174 = _1169 * _1169;
                precise float _1175 = asfloat(heap_ByteAddressBuffer(_911).Load<uint>((min(((_1069 < _920) ? 28u : _1069), 2147483584u) >> 2u) * 4 + 0)) * _924;
                precise float _1176 = _1175 + _1171;
                precise float _1177 = _1014 * 0.5f;
                uint _1178 = asuint(_1177);
                bool _1179 = _1172 >= _891;
                precise float _1180 = _1173 * _1173;
                precise float _1181 = _1180 + _1174;
                precise float _1182 = asfloat(heap_ByteAddressBuffer(_911).Load<uint>((min(((_1085 < _920) ? 36u : _1085), 2147483584u) >> 2u) * 4 + 0)) + _1176;
                precise float _1183 = 5.75904178619384765625f * _1177;
                uint _1185 = _1179 ? (1u + _1156) : _1156;
                precise float _1187 = _1150 * _1150;
                precise float _1188 = _1187 + _1181;
                precise float _1189 = _1101 * _1182;
                precise float _1190 = _1189 + 0.0f;
                precise float _1191 = _1133 * _1183;
                float _1192 = rsqrt(_1188);
                precise float _1196 = _1101 * _1099;
                precise float _1197 = _1196 + 0.0f;
                precise float _1198 = _1169 * _1192;
                uint _1199 = asuint(_1198);
                precise float _1201 = _1150 * _1192;
                uint _1202 = asuint(_1201);
                precise float _1203 = _1173 * _1192;
                uint _1204 = asuint(_1203);
                bool _1205 = !_507;
                precise float _1206 = _1198 * _1182;
                float _1209 = abs(_1191);
                uint _1212 = asuint(_1209) | _1178;
                precise float _1219 = (-0.0f) - _1100;
                precise float _1221 = (-0.0f) - asfloat(_1205 ? asuint(_1206) : 0u);
                precise float _1222 = _1203 * _1219;
                precise float _1223 = _1222 + _1221;
                precise float _1227 = 0.5f * asfloat(_1205 ? asuint(((_1212 & 2147483647u) == 0u) ? asfloat(_1212) : min(_1209, _1177)) : _891);
                precise float _1230 = (-0.0f) - _1201;
                precise float _1232 = _1230 * _1099;
                precise float _1233 = _1232 + asfloat(_1205 ? asuint(_1223) : _1172);
                precise float _1236 = _1014 * (-0.5f);
                uint _1239 = _1205 ? asuint(_1236) : _1172;
                precise float _1241 = _1191 * asfloat(_1205 ? asuint(_1233) : 0u);
                uint _1243 = _1205 ? asuint(_1241) : 0u;
                float _1244 = asfloat(_1243);
                float _1245 = asfloat(_1239);
                float _1246 = min(_1244, _1245);
                precise float _1266 = 1.5f * abs(asfloat(_1205 ? asuint(((((_1243 & 2147483647u) > 2139095040u) || ((_1239 & 2147483647u) > 2139095040u)) || ((_1178 & 2147483647u) > 2139095040u)) ? min(_1246, _1177) : max(_1246, min(max(_1244, _1245), _1177))) : 0u));
                precise float _1267 = _1266 + asfloat(_1205 ? asuint(_1227) : _891);
                uint _1274 = min((((_161 + 288u) >> 5u) << 2u), 2147483584u);
                uint _1279 = asuint(asfloat(table_lists.Load<uint>((_1274 >> 2u) * 4 + 0)));
                uint _1280 = min(_1279, NULL_SLOT);
                uint _1289 = asuint(asfloat(view_shifts.Load<uint>((min((min(_1279, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                uint _1293 = min((_977 + 528u), 2147483584u) >> 2u;
                float4 _1306 = asfloat(uint4(heap_ByteAddressBuffer(_978).Load<uint>(_1293 * 4 + 0), heap_ByteAddressBuffer(_978).Load<uint>((_1293 + 1u) * 4 + 0), heap_ByteAddressBuffer(_978).Load<uint>((_1293 + 2u) * 4 + 0), heap_ByteAddressBuffer(_978).Load<uint>((_1293 + 3u) * 4 + 0)));
                uint _1314 = min((_977 + 544u), 2147483584u) >> 2u;
                float4 _1327 = asfloat(uint4(heap_ByteAddressBuffer(_978).Load<uint>(_1314 * 4 + 0), heap_ByteAddressBuffer(_978).Load<uint>((_1314 + 1u) * 4 + 0), heap_ByteAddressBuffer(_978).Load<uint>((_1314 + 2u) * 4 + 0), heap_ByteAddressBuffer(_978).Load<uint>((_1314 + 3u) * 4 + 0)));
                uint _1335 = min((_977 + 560u), 2147483584u) >> 2u;
                float4 _1348 = asfloat(uint4(heap_ByteAddressBuffer(_978).Load<uint>(_1335 * 4 + 0), heap_ByteAddressBuffer(_978).Load<uint>((_1335 + 1u) * 4 + 0), heap_ByteAddressBuffer(_978).Load<uint>((_1335 + 2u) * 4 + 0), heap_ByteAddressBuffer(_978).Load<uint>((_1335 + 3u) * 4 + 0)));
                float _1349 = _1348.x;
                float _1350 = _1348.y;
                float _1351 = _1348.z;
                float _1352 = _1348.w;
                uint _1353 = 580u + _1289;
                uint _1362 = 584u + _1289;
                precise float _1371 = _1306.x * _1103;
                precise float _1372 = _1327.x * _1103;
                precise float _1373 = _1349 * _1103;
                precise float _1374 = _1306.y * _1190;
                precise float _1375 = _1374 + _1371;
                precise float _1376 = _1327.y * _1190;
                precise float _1377 = _1376 + _1372;
                precise float _1378 = _1350 * _1190;
                precise float _1379 = _1378 + _1373;
                precise float _1380 = _1306.z * _1197;
                precise float _1381 = _1380 + _1375;
                precise float _1382 = _1327.z * _1197;
                precise float _1383 = _1382 + _1377;
                precise float _1384 = _1351 * _1197;
                precise float _1385 = _1384 + _1379;
                precise float _1386 = _1306.w + _1381;
                precise float _1387 = _1327.w + _1383;
                precise float _1388 = _1352 + _1385;
                precise float _1389 = _1386 * 2.0f;
                precise float _1390 = _1389 + (-1.0f);
                precise float _1392 = _1387 * 2.0f;
                precise float _1393 = _1392 + (-1.0f);
                uint _1399 = 2147483647u & asuint(_1393);
                uint _1400 = 2147483647u & asuint(_1390);
                uint _1441;
                uint _1442;
                uint _1443;
                uint _1444;
                if ((!(abs(_1390) > 1.0f)) ? (!(!(abs(_1393) > 1.0f))) : true)
                {
                    _1441 = 0u;
                    _1442 = 0u;
                    _1443 = 0u;
                    _1444 = 1065353216u;
                }
                else
                {
                    float4 _1418 = heap_Texture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((min((((_161 + 1248u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0))), NULL_SLOT)).SampleLevel(_62, float2(_1386, _1387), 1.0f);
                    precise float _1435 = (-0.89999997615814208984375f) + ((((_1400 | _1399) & 2147483647u) == 0u) ? asfloat(_1400 & _1399) : max(asfloat(_1400), asfloat(_1399)));
                    precise float _1437 = 10.0f * _1435;
                    _1441 = asuint(_1418.x);
                    _1442 = asuint(_1418.y);
                    _1443 = asuint(_1418.z);
                    _1444 = asuint(clamp(_1437, 0.0f, 1.0f));
                }
                uint _1450 = min((((_161 + 1888u) >> 5u) << 2u), 2147483584u);
                precise float _1461 = (-0.0f) - asfloat(_1441);
                precise float _1462 = _1388 * asfloat(_1442);
                precise float _1463 = _1462 + _1461;
                float _1468 = ((asuint(_1463) & 2147483647u) == 0u) ? 0.0f : max(0.0f, _1463);
                uint _1472 = _1443 | asuint(_1468);
                uint _1477 = (1u == (1u & (_469 >> 3u))) ? 1065353216u : 0u;
                precise float _1478 = (-1.44269502162933349609375f) * (((_1472 & 2147483647u) == 0u) ? asfloat(_1472) : min(asfloat(_1443), _1468));
                float4 _1480 = heap_Texture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((_1450 >> 2u) * 4 + 0))), NULL_SLOT)).Load(int3(uint2(_405, _406), 0u));
                float _1482 = _1480.x;
                uint _1483 = asuint(_1482);
                precise float _1485 = asfloat(heap_ByteAddressBuffer(_1280).Load<uint>((min(((_1362 < _1289) ? 584u : _1362), 2147483584u) >> 2u) * 4 + 0)) + exp2(_1478);
                float _1486 = clamp(_1485, 0.0f, 1.0f);
                precise float _1487 = asfloat(heap_ByteAddressBuffer(_1280).Load<uint>((min(((_1353 < _1289) ? 580u : _1353), 2147483584u) >> 2u) * 4 + 0)) - _1486;
                uint _1492 = asuint(asfloat(table_lists.Load<uint>((_166 >> 2u) * 4 + 0)));
                bool _1494 = (_1492 >> 31u) != 0u;
                uint _1498 = min((_1494 ? HEAP_VIEW_SLOT : _1492), NULL_SLOT);
                uint _1503 = min(((_1494 ? (_1492 << 4u) : 0u) + 176u), 2147483584u) >> 2u;
                float4 _1516 = asfloat(uint4(heap_ByteAddressBuffer(_1498).Load<uint>(_1503 * 4 + 0), heap_ByteAddressBuffer(_1498).Load<uint>((_1503 + 1u) * 4 + 0), heap_ByteAddressBuffer(_1498).Load<uint>((_1503 + 2u) * 4 + 0), heap_ByteAddressBuffer(_1498).Load<uint>((_1503 + 3u) * 4 + 0)));
                float _1518 = _1516.y;
                float _1520 = _1516.w;
                precise float _1522 = asfloat(_1444) * _1487;
                precise float _1523 = _1522 + _1486;
                precise float _1524 = _1516.z - _1520;
                precise float _1526 = _1523 * _1524;
                precise float _1527 = _1526 + _1520;
                float _1536 = (((_1477 | _1483) & 2147483647u) == 0u) ? asfloat(_1477 & _1483) : max(asfloat(_1477), _1482);
                bool _1537 = 0.0f < _1536;
                uint _1570;
                if (_1537)
                {
                    uint _1542 = asuint(asfloat(table_lists.Load<uint>((_166 >> 2u) * 4 + 0)));
                    bool _1544 = (_1542 >> 31u) != 0u;
                    uint _1548 = min((_1544 ? HEAP_VIEW_SLOT : _1542), NULL_SLOT);
                    uint _1552 = min(((_1544 ? (_1542 << 4u) : 0u) + 192u), 2147483584u) >> 2u;
                    float4 _1560 = asfloat(uint4(_186, _186, heap_ByteAddressBuffer(_1548).Load<uint>((_1552 + 2u) * 4 + 0), heap_ByteAddressBuffer(_1548).Load<uint>((_1552 + 3u) * 4 + 0)));
                    float _1562 = _1560.w;
                    precise float _1563 = _1560.z - _1562;
                    precise float _1564 = _1523 * _1563;
                    precise float _1565 = _1564 + _1562;
                    precise float _1566 = _1565 - _1527;
                    precise float _1567 = _1536 * _1566;
                    precise float _1568 = _1567 + _1527;
                    _1570 = asuint(_1568);
                }
                else
                {
                    _1570 = asuint(_1527);
                }
                uint _1575 = min((((_161 + 576u) >> 5u) << 2u), 2147483584u);
                float _1590 = asfloat(_1570);
                precise float _1591 = (-0.0f) - _1590;
                precise float _1592 = _1591 * _1590;
                precise float _1593 = _1592 + 1.0f;
                uint _1594 = 114688u & ((((_1179 ? (_1172 - _891) : _1172) >= _891) ? (1u + _1185) : _1185) << 14u);
                uint _1604 = asuint(heap_Buffer_float4(min(asuint(asfloat(table_lists.Load<uint>((_1575 >> 2u) * 4 + 0))), NULL_SLOT)).Load(min((((16256u & (_406 << 7u)) | (127u & _405)) | _1594), 134217727u)).x);
                float _1614 = sqrt(_1593);
                precise float _1615 = 0.5f + float(_1604 & 255u);
                precise float _1616 = 0.5f + float((_1604 >> 8u) & 255u);
                precise float _1617 = 0.00390625f * _1615;
                precise float _1619 = 0.00390625f * _1616;
                precise float _1620 = 0.5f + float((_1604 >> 16u) & 255u);
                precise float _1622 = _1617 * 2.0f;
                precise float _1623 = _1622 + (-1.0f);
                uint _1624 = asuint(_1623);
                precise float _1625 = _1619 * 2.0f;
                precise float _1626 = _1625 + (-1.0f);
                precise float _1628 = 0.00390625f * _1620;
                bool _1631 = abs(_1623) > abs(_1626);
                precise float _1632 = 1.0f / _1623;
                precise float _1636 = _1626 * asfloat(_1631 ? asuint(_1632) : asuint(_1524));
                uint _1638 = _1631 ? asuint(_1636) : asuint(_1626);
                float _1639 = asfloat(_1638);
                precise float _1640 = 0.785398185253143310546875f * _1639;
                uint _1643 = _1631 ? asuint(_1640) : asuint(_1620);
                bool _1644 = !_1631;
                precise float _1645 = 1.0f / _1639;
                precise float _1649 = _1623 * asfloat(_1644 ? asuint(_1645) : _1643);
                precise float _1653 = asfloat(_1644 ? asuint(_1649) : _1624) * (-0.785398185253143310546875f);
                precise float _1655 = _1653 + 1.57079637050628662109375f;
                uint _1664 = min((((_161 + 960u) >> 5u) << 2u), 2147483584u);
                uint _1677 = min((((_161 + 1344u) >> 5u) << 2u), 2147483584u);
                uint _1690 = min((((_161 + 1088u) >> 5u) << 2u), 2147483584u);
                float _1699 = asfloat(_1644 ? asuint(_1655) : _1643);
                precise float _1700 = 0.15915493667125701904296875f * _1699;
                precise float _1702 = 255.0f * _1015.w;
                precise float _1703 = 255.0f * _1015.z;
                precise float _1707 = (-0.0f) - trunc(_1700);
                precise float _1708 = _1699 * 0.15915493667125701904296875f;
                precise float _1709 = _1708 + _1707;
                precise float _1711 = _1709 - round(_1709);
                float _1713 = (_1709 == 0.0f) ? _1709 : _1711;
                precise float _1714 = _1713 * 6.283185482025146484375f;
                float _1717 = abs(_1713);
                float4 _1727 = heap_Texture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((_1690 >> 2u) * 4 + 0))), NULL_SLOT)).Load(int3(uint2(_405, _406), 0u));
                uint _1732 = asuint(_1727.z);
                float _1733 = _1727.w;
                uint _1734 = asuint(_1733);
                uint _1743 = min((((_104 + 480u) >> 5u) << 2u), 2147483584u);
                uint _1748 = asuint(asfloat(table_lists.Load<uint>((_1743 >> 2u) * 4 + 0)));
                bool _1750 = (_1748 >> 31u) != 0u;
                uint _1753 = _1750 ? (_1748 << 4u) : 0u;
                uint _1754 = min((_1750 ? HEAP_VIEW_SLOT : _1748), NULL_SLOT);
                uint _1758 = min((_1753 + 208u), 2147483584u) >> 2u;
                float3 _1768 = asfloat(uint3(heap_ByteAddressBuffer(_1754).Load<uint>(_1758 * 4 + 0), heap_ByteAddressBuffer(_1754).Load<uint>((_1758 + 1u) * 4 + 0), heap_ByteAddressBuffer(_1754).Load<uint>((_1758 + 2u) * 4 + 0)));
                uint _1774 = min((_1753 + 224u), 2147483584u) >> 2u;
                float3 _1784 = asfloat(uint3(heap_ByteAddressBuffer(_1754).Load<uint>(_1774 * 4 + 0), heap_ByteAddressBuffer(_1754).Load<uint>((_1774 + 1u) * 4 + 0), heap_ByteAddressBuffer(_1754).Load<uint>((_1774 + 2u) * 4 + 0)));
                float _1788 = asfloat(_1644 ? _1638 : _1624);
                precise float _1789 = _1788 * ((_1717 == 0.5f) ? 0.0f : sin(_1714));
                precise float _1790 = _1788 * ((_1717 == 0.25f) ? 0.0f : cos(_1714));
                precise float _1791 = _1614 * _1789;
                precise float _1792 = _1614 * _1790;
                precise float _1793 = _1791 * _1791;
                precise float _1794 = _1792 * _1792;
                precise float _1795 = _1794 + _1793;
                precise float _1796 = _1784.x * _1791;
                precise float _1797 = 1.0f - _1795;
                precise float _1798 = _1768.x * _1792;
                precise float _1799 = _1798 + _1796;
                float _1800 = sqrt(_1797);
                precise float _1801 = _1784.y * _1791;
                precise float _1802 = _1784.z * _1791;
                precise float _1803 = _1768.y * _1792;
                precise float _1804 = _1803 + _1801;
                precise float _1805 = _1768.z * _1792;
                precise float _1806 = _1805 + _1802;
                precise float _1807 = (-0.0f) - asfloat(uint3(_186, _186, heap_ByteAddressBuffer(_978).Load<uint>(((min(_977, 2147483584u) >> 2u) + 2u) * 4 + 0))).z;
                precise float _1808 = _1807 * _1800;
                precise float _1809 = _1808 + _1799;
                uint _1810 = asuint(_1809);
                precise float _1811 = (-0.0f) - asfloat(uint3(_186, _186, heap_ByteAddressBuffer(_978).Load<uint>(((min((_977 + 16u), 2147483584u) >> 2u) + 2u) * 4 + 0))).z;
                precise float _1812 = _1800 * _1811;
                precise float _1813 = _1812 + _1804;
                uint _1814 = asuint(_1813);
                precise float _1815 = 255.0f * heap_Texture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((_1664 >> 2u) * 4 + 0))), NULL_SLOT)).Load(int3(uint2(_405, _406), 0u)).w;
                precise float _1818 = (-0.0f) - asfloat(uint3(_186, _186, heap_ByteAddressBuffer(_978).Load<uint>(((min((_977 + 32u), 2147483584u) >> 2u) + 2u) * 4 + 0))).z;
                precise float _1819 = _1818 * _1800;
                precise float _1820 = _1819 + _1806;
                uint _1821 = asuint(_1820);
                uint _1824 = 31u & uint(_1815);
                uint _1884;
                if (0u != _1824)
                {
                    uint _36579;
                    if (1u != _1824)
                    {
                        uint _36578;
                        if (2u != _1824)
                        {
                            uint _36577;
                            if (3u != _1824)
                            {
                                uint _36576;
                                if (4u != _1824)
                                {
                                    uint _36575;
                                    if (5u != _1824)
                                    {
                                        uint _36574;
                                        if (6u != _1824)
                                        {
                                            uint _36573;
                                            if (7u != _1824)
                                            {
                                                uint _36572;
                                                if (8u != _1824)
                                                {
                                                    uint _36571;
                                                    if (9u != _1824)
                                                    {
                                                        uint _36570;
                                                        if (10u != _1824)
                                                        {
                                                            uint _36569;
                                                            if (11u != _1824)
                                                            {
                                                                uint _36568;
                                                                if (12u != _1824)
                                                                {
                                                                    uint _36567;
                                                                    if (28u != _1824)
                                                                    {
                                                                        uint _36566;
                                                                        if (29u != _1824)
                                                                        {
                                                                            uint _36565;
                                                                            if (13u != _1824)
                                                                            {
                                                                                uint _36564;
                                                                                if (14u != _1824)
                                                                                {
                                                                                    uint _36563;
                                                                                    if (15u != _1824)
                                                                                    {
                                                                                        uint _36562;
                                                                                        if (16u != _1824)
                                                                                        {
                                                                                            uint _36561;
                                                                                            if (17u != _1824)
                                                                                            {
                                                                                                uint _36560;
                                                                                                if (18u != _1824)
                                                                                                {
                                                                                                    uint _36559;
                                                                                                    if (19u != _1824)
                                                                                                    {
                                                                                                        uint _36558;
                                                                                                        if (20u != _1824)
                                                                                                        {
                                                                                                            uint _36557;
                                                                                                            if (21u != _1824)
                                                                                                            {
                                                                                                                uint _36556;
                                                                                                                if (22u != _1824)
                                                                                                                {
                                                                                                                    uint _36555;
                                                                                                                    if (23u != _1824)
                                                                                                                    {
                                                                                                                        bool _1863 = 24u != _1824;
                                                                                                                        uint _1864 = _1863 ? 33280u : 32832u;
                                                                                                                        bool _1867 = 25u != _1824;
                                                                                                                        bool _1871 = _1863 && _1867;
                                                                                                                        _36555 = _1871 ? ((_1863 && (_1867 && (26u != _1824))) ? (_1871 ? ((_1863 && (_1867 && (27u == _1824))) ? 135184u : 0u) : _1864) : 135168u) : _1864;
                                                                                                                    }
                                                                                                                    else
                                                                                                                    {
                                                                                                                        _36555 = 576u;
                                                                                                                    }
                                                                                                                    _36556 = _36555;
                                                                                                                }
                                                                                                                else
                                                                                                                {
                                                                                                                    _36556 = 1570u;
                                                                                                                }
                                                                                                                _36557 = _36556;
                                                                                                            }
                                                                                                            else
                                                                                                            {
                                                                                                                _36557 = 1058u;
                                                                                                            }
                                                                                                            _36558 = _36557;
                                                                                                        }
                                                                                                        else
                                                                                                        {
                                                                                                            _36558 = 10u;
                                                                                                        }
                                                                                                        _36559 = _36558;
                                                                                                    }
                                                                                                    else
                                                                                                    {
                                                                                                        _36559 = 44u;
                                                                                                    }
                                                                                                    _36560 = _36559;
                                                                                                }
                                                                                                else
                                                                                                {
                                                                                                    _36560 = 12u;
                                                                                                }
                                                                                                _36561 = _36560;
                                                                                            }
                                                                                            else
                                                                                            {
                                                                                                _36561 = 4097u;
                                                                                            }
                                                                                            _36562 = _36561;
                                                                                        }
                                                                                        else
                                                                                        {
                                                                                            _36562 = 3u;
                                                                                        }
                                                                                        _36563 = _36562;
                                                                                    }
                                                                                    else
                                                                                    {
                                                                                        _36563 = 98305u;
                                                                                    }
                                                                                    _36564 = _36563;
                                                                                }
                                                                                else
                                                                                {
                                                                                    _36564 = 32769u;
                                                                                }
                                                                                _36565 = _36564;
                                                                            }
                                                                            else
                                                                            {
                                                                                _36565 = 5u;
                                                                            }
                                                                            _36566 = _36565;
                                                                        }
                                                                        else
                                                                        {
                                                                            _36566 = 8224u;
                                                                        }
                                                                        _36567 = _36566;
                                                                    }
                                                                    else
                                                                    {
                                                                        _36567 = 262144u;
                                                                    }
                                                                    _36568 = _36567;
                                                                }
                                                                else
                                                                {
                                                                    _36568 = 98304u;
                                                                }
                                                                _36569 = _36568;
                                                            }
                                                            else
                                                            {
                                                                _36569 = 32768u;
                                                            }
                                                            _36570 = _36569;
                                                        }
                                                        else
                                                        {
                                                            _36570 = 16384u;
                                                        }
                                                        _36571 = _36570;
                                                    }
                                                    else
                                                    {
                                                        _36571 = 512u;
                                                    }
                                                    _36572 = _36571;
                                                }
                                                else
                                                {
                                                    _36572 = 4096u;
                                                }
                                                _36573 = _36572;
                                            }
                                            else
                                            {
                                                _36573 = 8u;
                                            }
                                            _36574 = _36573;
                                        }
                                        else
                                        {
                                            _36574 = 128u;
                                        }
                                        _36575 = _36574;
                                    }
                                    else
                                    {
                                        _36575 = 16u;
                                    }
                                    _36576 = _36575;
                                }
                                else
                                {
                                    _36576 = 64u;
                                }
                                _36577 = _36576;
                            }
                            else
                            {
                                _36577 = 2u;
                            }
                            _36578 = _36577;
                        }
                        else
                        {
                            _36578 = 4u;
                        }
                        _36579 = _36578;
                    }
                    else
                    {
                        _36579 = 1u;
                    }
                    _1884 = _36579;
                }
                else
                {
                    _1884 = 0u;
                }
                uint _1902 = asuint(asfloat(table_lists.Load<uint>((_137 >> 2u) * 4 + 0)));
                uint _1903 = min(_1902, NULL_SLOT);
                uint _1912 = asuint(asfloat(view_shifts.Load<uint>((min((min(_1902, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                float _1913 = float(int(_405));
                float _1914 = float(int(_406));
                uint _1920 = min(asuint(asfloat(table_lists.Load<uint>((_1677 >> 2u) * 4 + 0))), NULL_SLOT);
                uint _1923 = 68u + _1912;
                float _1931 = asfloat(heap_ByteAddressBuffer(_1903).Load<uint>((min(((_1923 < _1912) ? 68u : _1923), 2147483584u) >> 2u) * 4 + 0));
                uint _1932 = 72u + _1912;
                uint _1940 = 76u + _1912;
                float _1947 = asfloat(heap_ByteAddressBuffer(_1903).Load<uint>((min(((_1940 < _1912) ? 76u : _1940), 2147483584u) >> 2u) * 4 + 0));
                uint _1948 = 80u + _1912;
                float _1955 = asfloat(heap_ByteAddressBuffer(_1903).Load<uint>((min(((_1948 < _1912) ? 80u : _1948), 2147483584u) >> 2u) * 4 + 0));
                uint _1960 = min((((_161 + 1152u) >> 5u) << 2u), 2147483584u);
                precise float _1969 = _1931 + (-1.0f);
                precise float _1970 = asfloat(heap_ByteAddressBuffer(_1903).Load<uint>((min(((_1932 < _1912) ? 72u : _1932), 2147483584u) >> 2u) * 4 + 0)) + (-1.0f);
                uint _1972 = uint(int(_1970));
                uint _1973 = uint(int(_1969));
                precise float _1974 = 0.5f + _1913;
                uint _1975 = (_1913 == _1969) ? 4294967295u : 1u;
                uint _1978 = (int(_406) < int(0u)) ? _406 : 0u;
                uint _1980 = (int(_406) > int(0u)) ? _406 : 0u;
                uint _1982 = (int(_1980) < int(_1972)) ? _1980 : _1972;
                precise float _1985 = 0.5f + _1914;
                precise float _1986 = _1947 * _1974;
                uint _1987 = _1975 + _405;
                uint _1988 = (_1914 == _1970) ? 4294967295u : 1u;
                float _1989 = float(int(_1975));
                precise float _1990 = _1955 * _1985;
                precise float _1991 = _1986 * 2.0f;
                precise float _1992 = _1991 + (-1.0f);
                uint _1994 = (int(_1987) < int(0u)) ? _1987 : 0u;
                uint _1996 = (int(_1987) > int(0u)) ? _1987 : 0u;
                uint _1998 = (int(_1996) < int(_1973)) ? _1996 : _1973;
                uint _2001 = _1988 + _406;
                uint _2003 = (int(_405) < int(0u)) ? _405 : 0u;
                uint _2005 = (int(_405) > int(0u)) ? _405 : 0u;
                uint _2007 = (int(_2005) < int(_1973)) ? _2005 : _1973;
                float _2010 = float(int(_1988));
                precise float _2011 = _1990 * (-2.0f);
                precise float _2012 = _2011 + 1.0f;
                precise float _2013 = _1989 + _1989;
                uint _2015 = (int(_2001) < int(0u)) ? _2001 : 0u;
                uint _2017 = (int(_2001) > int(0u)) ? _2001 : 0u;
                uint _2019 = (int(_2017) < int(_1972)) ? _2017 : _1972;
                precise float _2025 = 0.0f * _1955;
                precise float _2026 = _2025 + _2012;
                precise float _2027 = _1947 * _2013;
                precise float _2028 = _2027 + _1992;
                float4 _2032 = heap_Texture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((_1960 >> 2u) * 4 + 0))), NULL_SLOT)).Load(int3(uint2(_405, _406), 0u));
                uint _2038 = 8u + _1912;
                float _2045 = asfloat(heap_ByteAddressBuffer(_1903).Load<uint>((min(((_2038 < _1912) ? 8u : _2038), 2147483584u) >> 2u) * 4 + 0));
                uint _2046 = 12u + _1912;
                uint _2054 = 16u + _1912;
                float _2061 = asfloat(heap_ByteAddressBuffer(_1903).Load<uint>((min(((_2054 < _1912) ? 16u : _2054), 2147483584u) >> 2u) * 4 + 0));
                uint _2062 = 20u + _1912;
                float _2069 = asfloat(heap_ByteAddressBuffer(_1903).Load<uint>((min(((_2062 < _1912) ? 20u : _2062), 2147483584u) >> 2u) * 4 + 0));
                uint _2070 = 24u + _1912;
                float _2077 = asfloat(heap_ByteAddressBuffer(_1903).Load<uint>((min(((_2070 < _1912) ? 24u : _2070), 2147483584u) >> 2u) * 4 + 0));
                uint _2078 = 28u + _1912;
                float _2085 = asfloat(heap_ByteAddressBuffer(_1903).Load<uint>((min(((_2078 < _1912) ? 28u : _2078), 2147483584u) >> 2u) * 4 + 0));
                uint _2086 = 32u + _1912;
                float _2093 = asfloat(heap_ByteAddressBuffer(_1903).Load<uint>((min(((_2086 < _1912) ? 32u : _2086), 2147483584u) >> 2u) * 4 + 0));
                uint _2094 = 36u + _1912;
                float _2101 = asfloat(heap_ByteAddressBuffer(_1903).Load<uint>((min(((_2094 < _1912) ? 36u : _2094), 2147483584u) >> 2u) * 4 + 0));
                precise float _2102 = (-0.0f) - _1947;
                precise float _2103 = 0.0f * _2102;
                precise float _2104 = _2103 + _1992;
                precise float _2105 = asfloat(heap_ByteAddressBuffer(_1903).Load<uint>((min(((_2046 < _1912) ? 12u : _2046), 2147483584u) >> 2u) * 4 + 0)) + 1.0f;
                precise float _2106 = _2093 * _2026;
                precise float _2108 = _2105 - asfloat(2147483647u & asuint(heap_Texture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((_1677 >> 2u) * 4 + 0))), NULL_SLOT)).Load(int3(uint2(_405, _406), 0u)).x));
                precise float _2109 = _2085 * _2028;
                precise float _2110 = _2109 + _2106;
                precise float _2111 = 1.0f / _2108;
                precise float _2112 = _2101 + _2110;
                precise float _2113 = _2045 * _2111;
                precise float _2114 = _1100 * _2113;
                precise float _2115 = _2114 + 0.0f;
                precise float _2116 = _1182 * _2113;
                precise float _2117 = _2116 + 0.0f;
                precise float _2118 = _1099 * _2113;
                precise float _2119 = _2118 + 0.0f;
                precise float _2120 = _2010 + _2010;
                precise float _2121 = _2069 * _2026;
                precise float _2122 = _1036 * _2026;
                precise float _2123 = (-0.0f) - _2120;
                precise float _2124 = _2123 * _1955;
                precise float _2125 = _2124 + _2012;
                precise float _2126 = _2061 * _2028;
                precise float _2127 = _2126 + _2121;
                precise float _2128 = _1028 * _2028;
                precise float _2129 = _2128 + _2122;
                precise float _2130 = _2069 * _2125;
                precise float _2131 = _2093 * _2125;
                precise float _2132 = _1036 * _2125;
                precise float _2133 = _1044 + _2129;
                precise float _2134 = _2077 + _2127;
                precise float _2135 = _2061 * _2104;
                precise float _2136 = _2135 + _2130;
                precise float _2137 = _2085 * _2104;
                precise float _2138 = _2137 + _2131;
                precise float _2139 = _1028 * _2104;
                precise float _2140 = _2139 + _2132;
                precise float _2141 = _2077 + _2136;
                precise float _2142 = _1044 + _2140;
                precise float _2144 = _2105 - abs(heap_Texture2D_float4(_1920).Load(int3(uint2((int(_1994) > int(_1998)) ? _1994 : _1998, (int(_1978) > int(_1982)) ? _1978 : _1982), 0u)).x);
                precise float _2146 = _2105 - abs(heap_Texture2D_float4(_1920).Load(int3(uint2((int(_2003) > int(_2007)) ? _2003 : _2007, (int(_2015) > int(_2019)) ? _2015 : _2019), 0u)).x);
                precise float _2147 = 255.0f * _2032.x;
                precise float _2148 = 255.0f * _2032.y;
                precise float _2149 = 1.0f / _2144;
                precise float _2150 = 255.0f * _2032.z;
                precise float _2153 = 1.0f / _2146;
                precise float _2155 = _2101 + _2138;
                uint _2157 = (uint(_2148) << 8u) | uint(_2147);
                precise float _2158 = _2045 * _2149;
                precise float _2161 = _2045 * _2153;
                precise float _2162 = (-0.0f) - _2119;
                precise float _2163 = _2158 * _2133;
                precise float _2164 = _2163 + _2162;
                precise float _2168 = (-0.0f) - _2115;
                precise float _2169 = _2161 * _2141;
                precise float _2170 = _2169 + _2168;
                precise float _2171 = _2158 * _2134;
                precise float _2172 = _2171 + _2168;
                precise float _2173 = (-0.0f) - _2117;
                precise float _2174 = _2158 * _2112;
                precise float _2175 = _2174 + _2173;
                precise float _2176 = _2161 * _2142;
                precise float _2177 = _2176 + _2162;
                precise float _2179 = _2164 * _2170;
                precise float _2180 = _2161 * _2155;
                precise float _2181 = _2180 + _2173;
                precise float _2182 = _2175 * _2177;
                precise float _2183 = 1.0f - _2032.w;
                uint _2184 = asuint(_2183);
                precise float _2185 = (-0.0f) - _2179;
                precise float _2186 = _2172 * _2177;
                precise float _2187 = _2186 + _2185;
                precise float _2189 = 0.00024420025874860584735870361328125f * float(4095u & _2157);
                precise float _2190 = _2172 * _2181;
                precise float _2191 = (-0.0f) - _2182;
                precise float _2192 = _2164 * _2181;
                precise float _2193 = _2192 + _2191;
                precise float _2194 = _2187 * _2187;
                precise float _2195 = 0.00024420025874860584735870361328125f * float((((uint(_2150) << 16u) | _2157) >> 12u) & 4095u);
                precise float _2196 = _2189 * 2.0f;
                precise float _2197 = _2196 + (-1.0f);
                precise float _2198 = (-0.0f) - _2190;
                precise float _2199 = _2175 * _2170;
                precise float _2200 = _2199 + _2198;
                precise float _2202 = _2193 * _2193;
                precise float _2203 = _2202 + _2194;
                precise float _2204 = _2195 * 2.0f;
                precise float _2205 = _2204 + (-1.0f);
                precise float _2207 = 1.0f - abs(_2197);
                precise float _2208 = _2200 * _2200;
                precise float _2209 = _2208 + _2203;
                precise float _2212 = _2207 - abs(_2205);
                float _2214 = rsqrt(_2209);
                precise float _2215 = (-0.0f) - _2212;
                float _2221 = clamp(((asuint(_2215) & 2147483647u) == 0u) ? _2215 : max(_2215, _2215), 0.0f, 1.0f);
                precise float _2222 = (-0.0f) - _2221;
                precise float _2225 = _2214 * _2187;
                precise float _2226 = _2214 * _2193;
                precise float _2227 = _2205 + ((0.0f <= _2205) ? _2222 : _2221);
                precise float _2231 = _2214 * _2200;
                float _2232 = asfloat((_1975 != _1988) ? 3212836864u : 1065353216u);
                precise float _2233 = _2232 * _2225;
                precise float _2235 = _2232 * _2226;
                precise float _2236 = _2232 * _2231;
                precise float _2237 = _2233 * _2233;
                precise float _2238 = _2197 + ((0.0f <= _2197) ? _2222 : _2221);
                precise float _2239 = _2227 * _2227;
                precise float _2240 = _2235 * _2235;
                precise float _2241 = _2240 + _2237;
                precise float _2242 = _2238 * _2238;
                precise float _2243 = _2242 + _2239;
                precise float _2244 = _2236 * _2236;
                precise float _2245 = _2244 + _2241;
                precise float _2246 = _2212 * _2212;
                precise float _2247 = _2246 + _2243;
                float _2248 = rsqrt(_2245);
                float _2249 = rsqrt(_2247);
                precise float _2250 = _2227 * _2249;
                uint _2251 = asuint(_2250);
                precise float _2252 = _2248 * _2233;
                precise float _2253 = _2238 * _2249;
                uint _2254 = asuint(_2253);
                precise float _2255 = _2212 * _2249;
                precise float _2257 = _2248 * _2235;
                precise float _2258 = _2248 * _2236;
                uint _3047;
                uint _3048;
                uint _3049;
                uint _3050;
                uint _3051;
                uint _3052;
                uint _3053;
                if (0u == (128u & _1884))
                {
                    uint _2273 = 9216u & _1884;
                    float4 _2275 = heap_Texture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((min((((_161 + 1856u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0))), NULL_SLOT)).Load(int3(uint2(_405, _406), 0u));
                    float _2277 = _2275.x;
                    uint _2278 = asuint(_2277);
                    float _2280 = _2275.z;
                    float _2282 = _2275.w;
                    uint _2283 = asuint(_2282);
                    bool _2284 = 0u == _2273;
                    uint _2465;
                    uint _2466;
                    uint _2467;
                    uint _2468;
                    uint _2469;
                    uint _2470;
                    if (_2284)
                    {
                        uint _2285 = 5u & _1884;
                        uint _36533;
                        uint _36535;
                        uint _36537;
                        uint _36539;
                        uint _36541;
                        uint _36543;
                        if (5u != _2285)
                        {
                            uint _2287 = 32769u & _1884;
                            uint _2289 = 4097u & _1884;
                            bool _2290 = 32769u != _2287;
                            bool _2291 = 3u != (3u & _1884);
                            bool _2292 = 4097u != _2289;
                            uint _36532;
                            uint _36534;
                            uint _36536;
                            uint _36538;
                            uint _36540;
                            uint _36542;
                            if (_2290 ? (_2291 ? (!_2292) : true) : true)
                            {
                                _36532 = _2287;
                                _36534 = _1884;
                                _36536 = 0u;
                                _36538 = _2289;
                                _36540 = _1734;
                                _36542 = 0u;
                            }
                            else
                            {
                                uint _2296 = 12u & _1884;
                                bool _2297 = 12u == _2296;
                                uint _2367;
                                uint _2368;
                                if (_2297)
                                {
                                    uint _2360;
                                    if (1u == (1u & (_1884 >> 5u)))
                                    {
                                        precise float _2301 = 255.0f * _2280;
                                        precise float _2302 = 255.0f * _2282;
                                        bool _2307 = 32767u < ((uint(_2302) << 8u) + uint(_2301));
                                        uint _2334;
                                        if (_2307)
                                        {
                                            uint _2313 = asuint(asfloat(table_lists.Load<uint>((_934 >> 2u) * 4 + 0)));
                                            uint _2314 = min(_2313, NULL_SLOT);
                                            uint _2323 = asuint(asfloat(view_shifts.Load<uint>((min((min(_2313, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                                            uint _2324 = 1504u + _2323;
                                            _2334 = asuint(asfloat(heap_ByteAddressBuffer(_2314).Load<uint>((min(((_2324 < _2323) ? 1504u : _2324), 2147483584u) >> 2u) * 4 + 0)));
                                        }
                                        else
                                        {
                                            _2334 = 0u;
                                        }
                                        uint _36554;
                                        if (_2307)
                                        {
                                            _36554 = _2334;
                                        }
                                        else
                                        {
                                            uint _2339 = asuint(asfloat(table_lists.Load<uint>((_934 >> 2u) * 4 + 0)));
                                            uint _2340 = min(_2339, NULL_SLOT);
                                            uint _2349 = asuint(asfloat(view_shifts.Load<uint>((min((min(_2339, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                                            uint _2350 = 1508u + _2349;
                                            _36554 = asuint(asfloat(heap_ByteAddressBuffer(_2340).Load<uint>((min(((_2350 < _2349) ? 1508u : _2350), 2147483584u) >> 2u) * 4 + 0)));
                                        }
                                        _2360 = _36554;
                                    }
                                    else
                                    {
                                        _2360 = 0u;
                                    }
                                    _2367 = (_2290 && (_2291 && (_2292 && (0.0f < _1733)))) ? (16u | _1884) : _1884;
                                    _2368 = _2360;
                                }
                                else
                                {
                                    _2367 = _2296;
                                    _2368 = 0u;
                                }
                                uint _2455;
                                uint _2456;
                                uint _2457;
                                uint _2458;
                                if (_2297)
                                {
                                    _2455 = _2367;
                                    _2456 = _2289;
                                    _2457 = _1734;
                                    _2458 = _2368;
                                }
                                else
                                {
                                    uint _2369 = 10u & _1884;
                                    bool _2370 = 10u == _2369;
                                    uint _2371 = 16u | _1884;
                                    bool _2373 = 0.0f < _1733;
                                    uint _36544;
                                    uint _36545;
                                    uint _36546;
                                    if (_2370)
                                    {
                                        _36544 = _2370 ? ((_2290 && (_2291 && (_2292 && (_2370 && _2373)))) ? (_2370 ? _2371 : _2369) : _1884) : _2369;
                                        _36545 = _2289;
                                        _36546 = _1734;
                                    }
                                    else
                                    {
                                        uint _2380 = 32832u & _1884;
                                        uint _2449;
                                        uint _2450;
                                        uint _2451;
                                        if (32832u != _2380)
                                        {
                                            uint _2382 = 4096u & _1884;
                                            bool _2383 = 0u == _2382;
                                            uint _2424;
                                            uint _2425;
                                            uint _2426;
                                            if (_2383)
                                            {
                                                uint _2384 = 16u & _1884;
                                                bool _2385 = 0u == _2384;
                                                uint _2400;
                                                uint _2401;
                                                uint _2402;
                                                if (_2385)
                                                {
                                                    uint _2386 = 16897u & _1884;
                                                    bool _2388 = 0u == _2386;
                                                    bool _2395 = _2290 && (_2291 && (_2292 && (_2388 && ((0u != _1884) && _2373))));
                                                    _2400 = _2388 ? (_2395 ? _1734 : 0u) : 0u;
                                                    _2401 = _2388 ? (_2395 ? (_2388 ? _2371 : _1884) : _1884) : _1884;
                                                    _2402 = _2386;
                                                }
                                                else
                                                {
                                                    _2400 = _2384;
                                                    _2401 = _2380;
                                                    _2402 = _2289;
                                                }
                                                uint _36551;
                                                uint _36552;
                                                uint _36553;
                                                if (_2385)
                                                {
                                                    _36551 = _2400;
                                                    _36552 = _2401;
                                                    _36553 = _2402;
                                                }
                                                else
                                                {
                                                    bool _2403 = 27u == _1824;
                                                    precise float _2404 = 255.0f * _1733;
                                                    precise float _2418 = 0.066666670143604278564453125f * asfloat(_2403 ? asuint(float((_2403 ? (((_2403 ? uint(asfloat(_2403 ? asuint(_2404) : _2400)) : _2400) >> 4u) & 15u) : _2400) & 255u)) : _2400);
                                                    _36551 = _2403 ? asuint(_2418) : _1734;
                                                    _36552 = _1884;
                                                    _36553 = _2402;
                                                }
                                                _2424 = _36551;
                                                _2425 = _36552;
                                                _2426 = _36553;
                                            }
                                            else
                                            {
                                                _2424 = _2382;
                                                _2425 = _2380;
                                                _2426 = _2289;
                                            }
                                            uint _36548;
                                            uint _36549;
                                            uint _36550;
                                            if (_2383)
                                            {
                                                _36548 = _2424;
                                                _36549 = _2425;
                                                _36550 = _2426;
                                            }
                                            else
                                            {
                                                bool _2429 = 131088u == (131088u & _1884);
                                                precise float _2430 = 255.0f * _1733;
                                                precise float _2444 = 0.066666670143604278564453125f * asfloat(_2429 ? asuint(float((_2429 ? (((_2429 ? uint(asfloat(_2429 ? asuint(_2430) : 0u)) : 0u) >> 4u) & 15u) : 0u) & 255u)) : 0u);
                                                _36548 = _2429 ? asuint(_2444) : 0u;
                                                _36549 = _1884;
                                                _36550 = _2426;
                                            }
                                            _2449 = _36548;
                                            _2450 = _36549;
                                            _2451 = _36550;
                                        }
                                        else
                                        {
                                            _2449 = 0u;
                                            _2450 = _1884;
                                            _2451 = _2289;
                                        }
                                        _36544 = _2450;
                                        _36545 = _2451;
                                        _36546 = _2449;
                                    }
                                    _2455 = _36544;
                                    _2456 = _36545;
                                    _2457 = _36546;
                                    _2458 = 0u;
                                }
                                _36532 = _2455;
                                _36534 = _2455;
                                _36536 = _2457;
                                _36538 = _2456;
                                _36540 = _2457;
                                _36542 = _2458;
                            }
                            _36533 = _36532;
                            _36535 = _36534;
                            _36537 = _36536;
                            _36539 = _36538;
                            _36541 = _36540;
                            _36543 = _36542;
                        }
                        else
                        {
                            _36533 = _2285;
                            _36535 = _1884;
                            _36537 = 0u;
                            _36539 = _1732;
                            _36541 = _1734;
                            _36543 = 0u;
                        }
                        _2465 = _36533;
                        _2466 = _36535;
                        _2467 = _36537;
                        _2468 = _36539;
                        _2469 = _36541;
                        _2470 = _36543;
                    }
                    else
                    {
                        _2465 = asuint(_2255);
                        _2466 = _1884;
                        _2467 = asuint(_1727.y);
                        _2468 = _1732;
                        _2469 = _1734;
                        _2470 = _2273;
                    }
                    uint _36483;
                    uint _36485;
                    uint _36487;
                    uint _36489;
                    uint _36491;
                    uint _36493;
                    uint _36495;
                    if (_2284)
                    {
                        _36483 = _2466;
                        _36485 = _2278;
                        _36487 = _2467;
                        _36489 = _2470;
                        _36491 = _1204;
                        _36493 = _1199;
                        _36495 = _1202;
                    }
                    else
                    {
                        precise float _2484 = _1931 * _436;
                        precise float _2485 = _2484 + _437;
                        uint _2486 = uint(_2485);
                        uint _2494 = (1u << (_2486 & 31u)) & asuint(heap_Buffer_float4(min(asuint(asfloat(table_lists.Load<uint>((min((((_161 + 160u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0))), NULL_SLOT)).Load(min((_2486 >> 5u), 134217727u)).x);
                        uint _2495 = 8192u & _2466;
                        bool _2497 = 0u != _2494;
                        bool _2498 = 0u == _2495;
                        uint _2932;
                        uint _2933;
                        uint _2934;
                        uint _2935;
                        uint _2936;
                        uint _2937;
                        uint _2938;
                        uint _2939;
                        uint _2940;
                        uint _2941;
                        uint _2942;
                        uint _2943;
                        if (_2498)
                        {
                            uint _36508;
                            uint _36509;
                            uint _36511;
                            uint _36512;
                            uint _36513;
                            uint _36514;
                            uint _36515;
                            uint _36516;
                            uint _36517;
                            uint _36518;
                            uint _36519;
                            if (1u == (1u & (_2466 >> 10u)))
                            {
                                uint _2506 = asuint(asfloat(table_lists.Load<uint>((_934 >> 2u) * 4 + 0)));
                                uint _2507 = min(_2506, NULL_SLOT);
                                uint _2516 = asuint(asfloat(view_shifts.Load<uint>((min((min(_2506, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                                precise float _2517 = 255.0f * _2275.y;
                                precise float _2518 = 255.0f * _2277;
                                precise float _2519 = 255.0f * _1017;
                                uint _2520 = uint(_2517);
                                uint _2528 = ((_2520 << 8u) & 1792u) | uint(_2518);
                                uint _2531 = 1500u + _2516;
                                uint _2541 = (0u == (8u & _2520)) ? asuint(_2280) : 0u;
                                bool _2542 = 2047u != _2528;
                                uint _2742;
                                uint _2743;
                                uint _2744;
                                uint _2745;
                                uint _2746;
                                uint _2747;
                                uint _2748;
                                uint _2749;
                                uint _2750;
                                uint _2751;
                                uint _2752;
                                uint _2753;
                                if (_2542)
                                {
                                    uint _2552 = asuint(asfloat(table_lists.Load<uint>((min((((_161 + 480u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                                    uint _2553 = min(_2552, NULL_SLOT);
                                    uint _2562 = asuint(asfloat(view_shifts.Load<uint>((min((min(_2552, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                                    uint _2563 = _2528 * 32u;
                                    uint _2564 = _2563 + _2562;
                                    uint _2568 = min(((_2564 < _2562) ? _2563 : _2564), 2147483584u) >> 2u;
                                    float3 _2578 = asfloat(uint3(heap_ByteAddressBuffer(_2553).Load<uint>(_2568 * 4 + 0), heap_ByteAddressBuffer(_2553).Load<uint>((_2568 + 1u) * 4 + 0), heap_ByteAddressBuffer(_2553).Load<uint>((_2568 + 2u) * 4 + 0)));
                                    float _2579 = _2578.x;
                                    float _2580 = _2578.y;
                                    float _2581 = _2578.z;
                                    uint _2582 = _2563 + 12u;
                                    uint _2583 = _2582 + _2562;
                                    uint _2587 = min(((_2583 < _2562) ? _2582 : _2583), 2147483584u) >> 2u;
                                    float3 _2597 = asfloat(uint3(heap_ByteAddressBuffer(_2553).Load<uint>(_2587 * 4 + 0), heap_ByteAddressBuffer(_2553).Load<uint>((_2587 + 1u) * 4 + 0), heap_ByteAddressBuffer(_2553).Load<uint>((_2587 + 2u) * 4 + 0)));
                                    float _2598 = _2597.x;
                                    uint _2599 = asuint(_2598);
                                    float _2600 = _2597.y;
                                    uint _2601 = asuint(_2600);
                                    float _2602 = _2597.z;
                                    uint _2603 = asuint(_2602);
                                    precise float _2604 = _2580 * _2600;
                                    precise float _2605 = _2579 * _2598;
                                    precise float _2606 = _2605 + _2604;
                                    precise float _2607 = _2581 * _2602;
                                    precise float _2608 = _2607 + _2606;
                                    precise float _2609 = (-0.0f) - _2600;
                                    precise float _2610 = _2609 * _2608;
                                    precise float _2611 = _2610 + _2580;
                                    precise float _2612 = (-0.0f) - _2598;
                                    precise float _2613 = _2612 * _2608;
                                    precise float _2614 = _2613 + _2579;
                                    precise float _2615 = (-0.0f) - _2602;
                                    precise float _2616 = _2615 * _2608;
                                    precise float _2617 = _2616 + _2581;
                                    precise float _2618 = _2611 * _2611;
                                    precise float _2619 = _2614 * _2614;
                                    precise float _2620 = _2619 + _2618;
                                    precise float _2621 = _2617 * _2617;
                                    precise float _2622 = _2621 + _2620;
                                    float _2623 = rsqrt(_2622);
                                    precise float _2624 = _2611 * _2623;
                                    uint _2625 = asuint(_2624);
                                    precise float _2626 = _2617 * _2623;
                                    uint _2627 = asuint(_2626);
                                    precise float _2628 = _2579 * _2602;
                                    precise float _2629 = _2614 * _2623;
                                    uint _2630 = asuint(_2629);
                                    precise float _2631 = _2581 * _2600;
                                    precise float _2632 = (-0.0f) - _2628;
                                    precise float _2633 = _2581 * _2598;
                                    precise float _2634 = _2633 + _2632;
                                    precise float _2635 = (-0.0f) - _2631;
                                    precise float _2636 = _2580 * _2602;
                                    precise float _2637 = _2636 + _2635;
                                    precise float _2638 = _2580 * _2598;
                                    precise float _2639 = _2634 * _2634;
                                    precise float _2640 = (-0.0f) - _2638;
                                    precise float _2641 = _2579 * _2600;
                                    precise float _2642 = _2641 + _2640;
                                    precise float _2643 = _2637 * _2637;
                                    precise float _2644 = _2643 + _2639;
                                    precise float _2645 = _2642 * _2642;
                                    precise float _2646 = _2645 + _2644;
                                    float _2647 = rsqrt(_2646);
                                    precise float _2648 = _2647 * _2637;
                                    uint _2649 = asuint(_2648);
                                    precise float _2650 = _2647 * _2634;
                                    uint _2651 = asuint(_2650);
                                    precise float _2652 = _2647 * _2642;
                                    uint _2653 = asuint(_2652);
                                    uint _36520;
                                    uint _36521;
                                    uint _36522;
                                    uint _36523;
                                    uint _36524;
                                    uint _36525;
                                    uint _36526;
                                    uint _36527;
                                    uint _36528;
                                    uint _36529;
                                    uint _36530;
                                    uint _36531;
                                    if (1.0f > _2280)
                                    {
                                        precise float _2655 = 1.0f - _2280;
                                        uint _2665 = asuint(asfloat(table_lists.Load<uint>((min((((_161 + 2112u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                                        bool _2667 = (_2665 >> 31u) != 0u;
                                        uint _2671 = min((_2667 ? HEAP_VIEW_SLOT : _2665), NULL_SLOT);
                                        uint _2675 = min(((_2667 ? (_2665 << 4u) : 0u) + 48u), 2147483584u) >> 2u;
                                        float4 _2683 = asfloat(uint4(_186, _186, heap_ByteAddressBuffer(_2671).Load<uint>((_2675 + 2u) * 4 + 0), heap_ByteAddressBuffer(_2671).Load<uint>((_2675 + 3u) * 4 + 0)));
                                        float _2684 = _2683.z;
                                        float _2685 = _2683.w;
                                        precise float _2700 = _2685 * asfloat(_2467);
                                        precise float _2702 = _2685 * asfloat(_2468);
                                        float4 _2705 = heap_Texture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((min((((_161 + 704u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0))), NULL_SLOT)).SampleLevel(_63, float2(_2700, _2702), 0.0f);
                                        precise float _2709 = _2705.y * 2.0f;
                                        precise float _2710 = _2709 + (-1.0f);
                                        precise float _2711 = _2705.x * 2.0f;
                                        precise float _2712 = _2711 + (-1.0f);
                                        precise float _2713 = _2684 * _2710;
                                        precise float _2714 = _2684 * _2712;
                                        precise float _2715 = _2650 * _2713;
                                        precise float _2716 = _2648 * _2713;
                                        precise float _2717 = _2652 * _2713;
                                        precise float _2718 = _2624 * _2714;
                                        precise float _2719 = _2718 + _2715;
                                        precise float _2720 = _2629 * _2714;
                                        precise float _2721 = _2720 + _2716;
                                        precise float _2722 = _2626 * _2714;
                                        precise float _2723 = _2722 + _2717;
                                        precise float _2724 = _2655 * _2719;
                                        precise float _2725 = _2724 + _1198;
                                        precise float _2726 = _2655 * _2721;
                                        precise float _2727 = _2726 + _1203;
                                        precise float _2728 = _2655 * _2723;
                                        precise float _2729 = _2728 + _1201;
                                        precise float _2730 = _2725 * _2725;
                                        precise float _2731 = _2727 * _2727;
                                        precise float _2732 = _2731 + _2730;
                                        precise float _2733 = _2729 * _2729;
                                        precise float _2734 = _2733 + _2732;
                                        float _2735 = rsqrt(_2734);
                                        precise float _2736 = _2735 * _2725;
                                        precise float _2738 = _2735 * _2727;
                                        precise float _2740 = _2735 * _2729;
                                        _36520 = _2630;
                                        _36521 = _2627;
                                        _36522 = _2599;
                                        _36523 = _2601;
                                        _36524 = _2603;
                                        _36525 = asuint(_2738);
                                        _36526 = asuint(_2736);
                                        _36527 = asuint(_2740);
                                        _36528 = _2625;
                                        _36529 = _2649;
                                        _36530 = _2653;
                                        _36531 = _2651;
                                    }
                                    else
                                    {
                                        _36520 = _2630;
                                        _36521 = _2627;
                                        _36522 = _2599;
                                        _36523 = _2601;
                                        _36524 = _2603;
                                        _36525 = _1204;
                                        _36526 = _1199;
                                        _36527 = _1202;
                                        _36528 = _2625;
                                        _36529 = _2649;
                                        _36530 = _2653;
                                        _36531 = _2651;
                                    }
                                    _2742 = _36520;
                                    _2743 = _36521;
                                    _2744 = _36522;
                                    _2745 = _36523;
                                    _2746 = _36524;
                                    _2747 = _36525;
                                    _2748 = _36526;
                                    _2749 = _36527;
                                    _2750 = _36528;
                                    _2751 = _36529;
                                    _2752 = _36530;
                                    _2753 = _36531;
                                }
                                else
                                {
                                    _2742 = 1065353216u;
                                    _2743 = 0u;
                                    _2744 = 0u;
                                    _2745 = 0u;
                                    _2746 = 1065353216u;
                                    _2747 = _1204;
                                    _2748 = _1199;
                                    _2749 = _1202;
                                    _2750 = 0u;
                                    _2751 = 0u;
                                    _2752 = 0u;
                                    _2753 = 1065353216u;
                                }
                                float _2754 = asfloat(_2747);
                                precise float _2755 = _2253 - _2754;
                                float _2756 = asfloat(_2748);
                                precise float _2757 = _2250 - _2756;
                                float _2759 = asfloat(_2749);
                                precise float _2760 = asfloat(_2465) - _2759;
                                float _2761 = asfloat(_2541);
                                precise float _2764 = _2183 * _2755;
                                precise float _2765 = _2764 + _2754;
                                precise float _2766 = _2183 * _2757;
                                precise float _2767 = _2766 + _2756;
                                precise float _2768 = _2183 * _2760;
                                precise float _2769 = _2768 + _2759;
                                precise float _2771 = _2767 * _2767;
                                precise float _2772 = _2765 * _2765;
                                precise float _2773 = _2772 + _2771;
                                precise float _2774 = _2769 * _2769;
                                precise float _2775 = _2774 + _2773;
                                float _2776 = rsqrt(_2775);
                                precise float _2777 = _2765 * _2776;
                                precise float _2779 = _2767 * _2776;
                                precise float _2781 = _2769 * _2776;
                                uint _2916;
                                uint _2917;
                                uint _2918;
                                uint _2919;
                                uint _2920;
                                if ((0.01960784383118152618408203125f < _2761) ? (!_2542) : true)
                                {
                                    _2916 = _2541;
                                    _2917 = 1u | _2466;
                                    _2918 = _1204;
                                    _2919 = _1199;
                                    _2920 = _1202;
                                }
                                else
                                {
                                    precise float _2786 = asfloat(_2468) * 2.0f;
                                    precise float _2787 = _2786 + (-1.0f);
                                    precise float _2789 = asfloat(_2467) * 2.0f;
                                    precise float _2790 = _2789 + (-1.0f);
                                    precise float _2792 = _2787 * asfloat(_2753);
                                    precise float _2793 = _2787 * _2787;
                                    precise float _2795 = _2787 * asfloat(_2751);
                                    precise float _2797 = _2787 * asfloat(_2752);
                                    precise float _2799 = _2790 * asfloat(_2750);
                                    precise float _2800 = _2799 + _2792;
                                    precise float _2801 = _2790 * _2790;
                                    precise float _2802 = _2801 + _2793;
                                    precise float _2804 = _2790 * asfloat(_2742);
                                    precise float _2805 = _2804 + _2795;
                                    precise float _2807 = _2790 * asfloat(_2743);
                                    precise float _2808 = _2807 + _2797;
                                    precise float _2809 = _2800 * _2800;
                                    uint _2819 = asuint(asfloat(table_lists.Load<uint>((min((((_161 + 2112u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                                    bool _2821 = (_2819 >> 31u) != 0u;
                                    uint _2825 = min((_2821 ? HEAP_VIEW_SLOT : _2819), NULL_SLOT);
                                    uint _2829 = min(((_2821 ? (_2819 << 4u) : 0u) + 80u), 2147483584u) >> 2u;
                                    float3 _2839 = asfloat(uint3(heap_ByteAddressBuffer(_2825).Load<uint>(_2829 * 4 + 0), heap_ByteAddressBuffer(_2825).Load<uint>((_2829 + 1u) * 4 + 0), heap_ByteAddressBuffer(_2825).Load<uint>((_2829 + 2u) * 4 + 0)));
                                    float _2841 = _2839.y;
                                    precise float _2843 = _2805 * _2805;
                                    precise float _2844 = _2843 + _2809;
                                    precise float _2845 = _2808 * _2808;
                                    precise float _2846 = _2845 + _2844;
                                    precise float _2847 = sqrt(_2802) * _2839.x;
                                    precise float _2851 = (-0.0f) - rsqrt(_2846);
                                    float _2852 = asfloat(_2745);
                                    precise float _2853 = (-0.0f) - _2852;
                                    precise float _2854 = _2800 * _2851;
                                    precise float _2855 = _2854 + _2853;
                                    float _2856 = asfloat(_2744);
                                    precise float _2857 = (-0.0f) - _2856;
                                    precise float _2858 = _2805 * _2851;
                                    precise float _2859 = _2858 + _2857;
                                    float _2860 = asfloat(_2746);
                                    precise float _2861 = (-0.0f) - _2860;
                                    precise float _2862 = _2808 * _2851;
                                    precise float _2863 = _2862 + _2861;
                                    precise float _2864 = _2839.z * log2(clamp(_2847, 0.0f, 1.0f));
                                    precise float _2865 = _2841 * _2855;
                                    precise float _2866 = _2865 + _2852;
                                    precise float _2867 = _2841 * _2859;
                                    precise float _2868 = _2867 + _2856;
                                    precise float _2869 = _2841 * _2863;
                                    precise float _2870 = _2869 + _2860;
                                    float _2871 = exp2(_2864);
                                    precise float _2872 = _2852 - _2866;
                                    precise float _2873 = _2856 - _2868;
                                    precise float _2874 = _2872 * _2871;
                                    precise float _2875 = _2874 + _2866;
                                    precise float _2876 = _2860 - _2870;
                                    precise float _2877 = _2873 * _2871;
                                    precise float _2878 = _2877 + _2868;
                                    precise float _2879 = _2875 * _2875;
                                    precise float _2880 = _2876 * _2871;
                                    precise float _2881 = _2880 + _2870;
                                    precise float _2882 = _2878 * _2878;
                                    precise float _2883 = _2882 + _2879;
                                    precise float _2884 = _2881 * _2881;
                                    precise float _2885 = _2884 + _2883;
                                    float _2886 = rsqrt(_2885);
                                    precise float _2887 = (-0.0f) - _1198;
                                    precise float _2888 = _2875 * _2886;
                                    precise float _2889 = _2888 + _2887;
                                    precise float _2890 = (-0.0f) - _1203;
                                    precise float _2891 = _2878 * _2886;
                                    precise float _2892 = _2891 + _2890;
                                    precise float _2893 = _2881 * _2886;
                                    precise float _2894 = _2893 + _1230;
                                    precise float _2895 = _2761 * _2889;
                                    precise float _2896 = _2895 + _1198;
                                    precise float _2897 = _2761 * _2892;
                                    precise float _2898 = _2897 + _1203;
                                    precise float _2899 = _2761 * _2894;
                                    precise float _2900 = _2899 + _1201;
                                    precise float _2901 = _2896 * _2896;
                                    precise float _2902 = _2898 * _2898;
                                    precise float _2903 = _2902 + _2901;
                                    precise float _2904 = _2900 * _2900;
                                    precise float _2905 = _2904 + _2903;
                                    float _2906 = rsqrt(_2905);
                                    precise float _2910 = _2906 * _2898;
                                    precise float _2912 = _2906 * _2896;
                                    precise float _2914 = _2906 * _2900;
                                    _2916 = asuint(_2906);
                                    _2917 = 2053u | _2466;
                                    _2918 = asuint(_2910);
                                    _2919 = asuint(_2912);
                                    _2920 = asuint(_2914);
                                }
                                _36508 = asuint(_2781);
                                _36509 = _2917;
                                _36511 = _2916;
                                _36512 = (uint(_2519) >> 6u) & 1u;
                                _36513 = _2184;
                                _36514 = asuint(asfloat(heap_ByteAddressBuffer(_2507).Load<uint>((min(((_2531 < _2516) ? 1500u : _2531), 2147483584u) >> 2u) * 4 + 0)));
                                _36515 = asuint(_2777);
                                _36516 = asuint(_2779);
                                _36517 = _2918;
                                _36518 = _2919;
                                _36519 = _2920;
                            }
                            else
                            {
                                _36508 = _2465;
                                _36509 = _2466;
                                _36511 = _1018;
                                _36512 = 0u;
                                _36513 = 0u;
                                _36514 = 0u;
                                _36515 = _2254;
                                _36516 = _2251;
                                _36517 = _1204;
                                _36518 = _1199;
                                _36519 = _1202;
                            }
                            _2932 = _36508;
                            _2933 = _36509;
                            _2934 = 0u;
                            _2935 = _36511;
                            _2936 = _36512;
                            _2937 = _36513;
                            _2938 = _36514;
                            _2939 = _36515;
                            _2940 = _36516;
                            _2941 = _36517;
                            _2942 = _36518;
                            _2943 = _36519;
                        }
                        else
                        {
                            _2932 = _2465;
                            _2933 = _2466;
                            _2934 = _2467;
                            _2935 = _1018;
                            _2936 = _2495;
                            _2937 = _2469;
                            _2938 = _2470;
                            _2939 = _2254;
                            _2940 = _2251;
                            _2941 = _1204;
                            _2942 = _1199;
                            _2943 = _1202;
                        }
                        uint _2993;
                        uint _2994;
                        uint _2995;
                        uint _2996;
                        uint _2997;
                        uint _2998;
                        uint _2999;
                        uint _3000;
                        uint _3001;
                        uint _3002;
                        uint _3003;
                        uint _3004;
                        if (_2498)
                        {
                            _2993 = _2932;
                            _2994 = _2933;
                            _2995 = _2934;
                            _2996 = _2278;
                            _2997 = _2936;
                            _2998 = _2937;
                            _2999 = _2938;
                            _3000 = _2939;
                            _3001 = _2940;
                            _3002 = _2941;
                            _3003 = _2942;
                            _3004 = _2943;
                        }
                        else
                        {
                            precise float _2944 = 255.0f * _2277;
                            uint _2945 = 16u | _2933;
                            uint _2946 = uint(_2944);
                            uint _2948 = 127u & _2946;
                            uint _2950 = (_2946 & 128u) | _2494;
                            bool _2951 = 0u != _2950;
                            precise float _2953 = 255.0f * asfloat(_2935);
                            uint _2961 = _2951 ? (((_2951 ? uint(asfloat(_2951 ? asuint(_2953) : _2950)) : _2950) >> 6u) & 1u) : 0u;
                            uint _36496;
                            uint _36497;
                            uint _36498;
                            uint _36499;
                            uint _36500;
                            uint _36501;
                            uint _36502;
                            uint _36503;
                            uint _36504;
                            uint _36505;
                            uint _36506;
                            uint _36507;
                            if (_2497)
                            {
                                precise float _2963 = asfloat(_2940) - _1198;
                                precise float _2965 = asfloat(_2939) - _1203;
                                precise float _2967 = asfloat(_2932) - _1201;
                                float _2968 = asfloat(_2497 ? _2184 : 0u);
                                precise float _2969 = _2963 * _2968;
                                precise float _2970 = _2969 + _1198;
                                precise float _2971 = _2965 * _2968;
                                precise float _2972 = _2971 + _1203;
                                precise float _2973 = _2967 * _2968;
                                precise float _2974 = _2973 + _1201;
                                precise float _2975 = _2970 * _2970;
                                precise float _2976 = _2972 * _2972;
                                precise float _2977 = _2976 + _2975;
                                precise float _2978 = _2974 * _2974;
                                precise float _2979 = _2978 + _2977;
                                float _2981 = rsqrt(_2979);
                                precise float _2982 = _2972 * _2981;
                                precise float _2984 = _2970 * _2981;
                                precise float _2986 = _2974 * _2981;
                                _36496 = asuint(_2986);
                                _36497 = _2945;
                                _36498 = _2283;
                                _36499 = asuint(_2979);
                                _36500 = _2961;
                                _36501 = _2184;
                                _36502 = _2948;
                                _36503 = asuint(_2982);
                                _36504 = asuint(_2984);
                                _36505 = _1204;
                                _36506 = _1199;
                                _36507 = _1202;
                            }
                            else
                            {
                                _36496 = _2932;
                                _36497 = _2945;
                                _36498 = _2283;
                                _36499 = _2278;
                                _36500 = _2961;
                                _36501 = 0u;
                                _36502 = _2948;
                                _36503 = _2939;
                                _36504 = _2940;
                                _36505 = _1204;
                                _36506 = _1199;
                                _36507 = _1202;
                            }
                            _2993 = _36496;
                            _2994 = _36497;
                            _2995 = _36498;
                            _2996 = _36499;
                            _2997 = _36500;
                            _2998 = _36501;
                            _2999 = _36502;
                            _3000 = _36503;
                            _3001 = _36504;
                            _3002 = _36505;
                            _3003 = _36506;
                            _3004 = _36507;
                        }
                        uint _36482;
                        uint _36484;
                        uint _36486;
                        uint _36488;
                        uint _36490;
                        uint _36492;
                        uint _36494;
                        if ((0u != _2997) ? (!(0u != ((_2994 & 1024u) | _2494))) : true)
                        {
                            _36482 = _2994;
                            _36484 = _2996;
                            _36486 = _2995;
                            _36488 = _2999;
                            _36490 = _3002;
                            _36492 = _3003;
                            _36494 = _3004;
                        }
                        else
                        {
                            float _3013 = asfloat(_3003);
                            precise float _3014 = asfloat(_3001) - _3013;
                            float _3016 = asfloat(_3002);
                            precise float _3017 = asfloat(_3000) - _3016;
                            float _3019 = asfloat(_3004);
                            precise float _3020 = asfloat(_2993) - _3019;
                            float _3021 = asfloat(_2998);
                            precise float _3022 = _3014 * _3021;
                            precise float _3023 = _3022 + _3013;
                            precise float _3024 = _3017 * _3021;
                            precise float _3025 = _3024 + _3016;
                            precise float _3026 = _3020 * _3021;
                            precise float _3027 = _3026 + _3019;
                            precise float _3028 = _3023 * _3023;
                            precise float _3029 = _3025 * _3025;
                            precise float _3030 = _3029 + _3028;
                            precise float _3031 = _3027 * _3027;
                            precise float _3032 = _3031 + _3030;
                            float _3033 = rsqrt(_3032);
                            precise float _3034 = _3025 * _3033;
                            precise float _3036 = _3023 * _3033;
                            precise float _3038 = _3027 * _3033;
                            _36482 = _2994;
                            _36484 = _2996;
                            _36486 = _2995;
                            _36488 = _2999;
                            _36490 = asuint(_3034);
                            _36492 = asuint(_3036);
                            _36494 = asuint(_3038);
                        }
                        _36483 = _36482;
                        _36485 = _36484;
                        _36487 = _36486;
                        _36489 = _36488;
                        _36491 = _36490;
                        _36493 = _36492;
                        _36495 = _36494;
                    }
                    _3047 = _36483;
                    _3048 = _36485;
                    _3049 = _36487;
                    _3050 = _36489;
                    _3051 = _36491;
                    _3052 = _36493;
                    _3053 = _36495;
                }
                else
                {
                    _3047 = _1884;
                    _3048 = asuint(_2212);
                    _3049 = _1734;
                    _3050 = 0u;
                    _3051 = _1204;
                    _3052 = _1199;
                    _3053 = _1202;
                }
                precise float _3054 = _1516.x - _1518;
                precise float _3055 = _1523 * _3054;
                precise float _3056 = _3055 + _1518;
                uint _3089;
                if (_1537)
                {
                    uint _3062 = asuint(asfloat(table_lists.Load<uint>((_166 >> 2u) * 4 + 0)));
                    bool _3064 = (_3062 >> 31u) != 0u;
                    uint _3068 = min((_3064 ? HEAP_VIEW_SLOT : _3062), NULL_SLOT);
                    uint _3072 = min(((_3064 ? (_3062 << 4u) : 0u) + 192u), 2147483584u) >> 2u;
                    float2 _3079 = asfloat(uint2(heap_ByteAddressBuffer(_3068).Load<uint>(_3072 * 4 + 0), heap_ByteAddressBuffer(_3068).Load<uint>((_3072 + 1u) * 4 + 0)));
                    float _3081 = _3079.y;
                    precise float _3082 = _3079.x - _3081;
                    precise float _3083 = _1523 * _3082;
                    precise float _3084 = _3083 + _3081;
                    precise float _3085 = _3084 - _3056;
                    precise float _3086 = _1536 * _3085;
                    precise float _3087 = _3086 + _3056;
                    _3089 = asuint(_3087);
                }
                else
                {
                    _3089 = asuint(_3056);
                }
                precise float _3090 = _1813 * _1198;
                float _3091 = asfloat(_3049);
                precise float _3093 = _1809 * _1203;
                precise float _3094 = _3093 + _3090;
                precise float _3095 = _1820 * _1201;
                precise float _3096 = _3095 + _3094;
                uint _7973;
                uint _7974;
                uint _7975;
                uint _7976;
                uint _7977;
                uint _7978;
                bool _35498;
                bool _36583;
                if (countbits(WaveActiveBallot((0.0f == _3091) ? (!(0.0f >= _3096)) : true).x) != 0u)
                {
                    precise float _3113 = _2252 * asfloat(_3052);
                    bool _3116 = 0.0f < _3091;
                    precise float _3118 = _2257 * asfloat(_3051);
                    precise float _3119 = _3118 + _3113;
                    precise float _3121 = 0.5f * _1101;
                    precise float _3123 = _2258 * asfloat(_3053);
                    precise float _3124 = _3123 + _3119;
                    precise float _3125 = 0.004999999888241291046142578125f * _3121;
                    precise float _3127 = _3125 + 0.0f;
                    precise float _3129 = _3124 * _3124;
                    uint _3133 = asuint(heap_Texture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((_287 >> 2u) * 4 + 0))), NULL_SLOT)).Load(int3(uint2(_405, _406), 0u)).y);
                    precise float _3134 = (-0.0f) - _3129;
                    precise float _3135 = _3134 * _3129;
                    precise float _3136 = _3135 + 1.0f;
                    uint _3142 = asuint(asfloat(table_lists.Load<uint>((_1743 >> 2u) * 4 + 0)));
                    bool _3144 = (_3142 >> 31u) != 0u;
                    uint _3148 = min((_3144 ? HEAP_VIEW_SLOT : _3142), NULL_SLOT);
                    uint _3152 = min(((_3144 ? (_3142 << 4u) : 0u) + 256u), 2147483584u) >> 2u;
                    float2 _3159 = asfloat(uint2(heap_ByteAddressBuffer(_3148).Load<uint>(_3152 * 4 + 0), heap_ByteAddressBuffer(_3148).Load<uint>((_3152 + 1u) * 4 + 0)));
                    float _3160 = _3159.x;
                    uint _3162 = 7u & _3133;
                    bool _3164 = 5u != _3162;
                    bool _3170 = 1u == (3u & _3133);
                    float _3171 = asfloat((_3116 && ((0u == (3104u & _3047)) && _3164)) ? 1000593162u : 981668463u);
                    precise float _3172 = _1628 * _3171;
                    precise float _3173 = _3172 + _3171;
                    uint _3174 = _3170 ? 0u : asuint(_3127);
                    precise float _3175 = clamp(_3136, 0.0f, 1.0f) * _3173;
                    uint _3176 = asuint(_3175);
                    float _3184 = (((_3176 | _3174) & 2147483647u) == 0u) ? asfloat(_3176 & _3174) : max(_3175, asfloat(_3174));
                    precise float _3185 = _1203 * _3184;
                    precise float _3186 = _3185 + _1103;
                    uint _3187 = asuint(_3186);
                    precise float _3188 = _1198 * _3184;
                    precise float _3189 = _3188 + _1190;
                    uint _3190 = asuint(_3189);
                    precise float _3191 = _1201 * _3184;
                    precise float _3192 = _3191 + _1197;
                    uint _3193 = asuint(_3192);
                    uint _3194 = _1537 ? 16u : 32u;
                    uint _3309;
                    if (_3160 <= _1101)
                    {
                        uint _3200 = asuint(asfloat(table_lists.Load<uint>((_934 >> 2u) * 4 + 0)));
                        uint _3201 = min(_3200, NULL_SLOT);
                        uint _3210 = asuint(asfloat(view_shifts.Load<uint>((min((min(_3200, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                        uint _3211 = 1532u + _3210;
                        uint _3221 = 1536u + _3210;
                        uint _3231 = 1520u + _3210;
                        precise float _3245 = 0.3333333432674407958984375f * float(asuint(asfloat(heap_ByteAddressBuffer(_3201).Load<uint>((min(((_3221 < _3210) ? 1536u : _3221), 2147483584u) >> 2u) * 4 + 0))) + _406);
                        precise float _3247 = 0.3333333432674407958984375f * float(asuint(asfloat(heap_ByteAddressBuffer(_3201).Load<uint>((min(((_3211 < _3210) ? 1532u : _3211), 2147483584u) >> 2u) * 4 + 0))) + _405);
                        float _3248 = frac(_3245);
                        float _3250 = (_3248 >= 1.0f) ? 0.999999940395355224609375f : _3248;
                        precise float _3252 = (-0.0f) - _3245;
                        precise float _3254 = (-0.0f) - _3250;
                        float _3256 = frac(_3247);
                        float _3258 = (_3256 >= 1.0f) ? 0.999999940395355224609375f : _3256;
                        precise float _3259 = (-0.0f) - _3247;
                        precise float _3261 = 3.0f * ((_3245 >= _3252) ? _3250 : _3254);
                        precise float _3263 = (-0.0f) - _3258;
                        precise float _3265 = 3.0f * _3261;
                        precise float _3266 = 3.0f * ((_3247 >= _3259) ? _3258 : _3263);
                        precise float _3267 = _3266 + _3265;
                        uint _3269 = asuint(asfloat(heap_ByteAddressBuffer(_3201).Load<uint>((min(((_3231 < _3210) ? 1520u : _3231), 2147483584u) >> 2u) * 4 + 0))) + uint(int(_3267));
                        uint _3275 = uint((954437177ull * uint64_t(_3269)) >> 32ull) >> 1u;
                        uint _3278 = _3269 - ((_3275 << 3u) + _3275);
                        bool _3279 = 0u != _3278;
                        precise float _3296 = 0.100000001490116119384765625f * asfloat(_3279 ? asuint(float((_3279 ? ((407331666u >> ((_3279 ? (28u & (_3279 ? ((_3278 << 2u) + 28u) : 1063675494u)) : 1063675494u) & 31u)) & 15u) : 1063675494u) & 255u)) : 1063675494u);
                        precise float _3300 = _3159.y - _3160;
                        precise float _3301 = _1101 - _3160;
                        precise float _3302 = 1.0f / _3300;
                        precise float _3303 = _3301 * _3302;
                        _3309 = ((asfloat(_3279 ? asuint(_3296) : 1063675494u) > clamp(_3303, 0.0f, 1.0f)) ? 0u : 128u) | _3194;
                    }
                    else
                    {
                        _3309 = _3194;
                    }
                    bool _3310 = 0.0f > _3096;
                    uint _3459;
                    uint _3460;
                    uint _3461;
                    if (_3116 ? (_3164 ? (!_3310) : true) : true)
                    {
                        _3459 = _3187;
                        _3460 = _3190;
                        _3461 = _3193;
                    }
                    else
                    {
                        uint _3384;
                        if (0u == _3162)
                        {
                            uint _3324 = asuint(asfloat(table_lists.Load<uint>((min((((_161 + 608u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                            uint _3325 = min(_3324, NULL_SLOT);
                            uint _3334 = asuint(asfloat(view_shifts.Load<uint>((min((min(_3324, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                            uint _3336 = (((uint(_1702) << 8u) | uint(_1703)) * 48u) + 12u;
                            uint _3337 = _3336 + _3334;
                            uint _3354 = asuint(asfloat(table_lists.Load<uint>((min((((_161 + 96u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                            uint _3355 = min(_3354, NULL_SLOT);
                            uint _3364 = asuint(asfloat(view_shifts.Load<uint>((min((min(_3354, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                            uint _3367 = ((asuint(asfloat(heap_ByteAddressBuffer(_3325).Load<uint>((min(((_3337 < _3334) ? _3336 : _3337), 2147483584u) >> 2u) * 4 + 0))) >> 16u) * 32u) + 24u;
                            uint _3368 = _3367 + _3364;
                            _3384 = (_3116 && (_3164 && (_3310 && (1u == (1u & (asuint(asfloat(heap_ByteAddressBuffer(_3355).Load<uint>((min(((_3368 < _3364) ? _3367 : _3368), 2147483584u) >> 2u) * 4 + 0))) >> 20u)))))) ? 4294967295u : 0u;
                        }
                        else
                        {
                            _3384 = 0u;
                        }
                        uint _36479;
                        uint _36480;
                        uint _36481;
                        if (4294967295u == _3384)
                        {
                            _36479 = _3187;
                            _36480 = _3190;
                            _36481 = _3193;
                        }
                        else
                        {
                            uint _3446;
                            if (0u != _3050)
                            {
                                uint _3399 = asuint(asfloat(table_lists.Load<uint>((min((((_161 + 640u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                                uint _3400 = min(_3399, NULL_SLOT);
                                uint _3409 = asuint(asfloat(view_shifts.Load<uint>((min((min(_3399, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                                precise float _3410 = 1.0f - _3091;
                                uint _3412 = _3050 * 48u;
                                uint _3413 = _3412 + 36u;
                                uint _3414 = _3413 + _3409;
                                uint _3422 = _3412 + 40u;
                                uint _3423 = _3422 + _3409;
                                float _3430 = asfloat(heap_ByteAddressBuffer(_3400).Load<uint>((min(((_3423 < _3409) ? _3422 : _3423), 2147483584u) >> 2u) * 4 + 0));
                                uint _3431 = _3412 + 44u;
                                uint _3432 = _3431 + _3409;
                                precise float _3440 = asfloat(heap_ByteAddressBuffer(_3400).Load<uint>((min(((_3414 < _3409) ? _3413 : _3414), 2147483584u) >> 2u) * 4 + 0)) * log2(_3410);
                                precise float _3441 = asfloat(heap_ByteAddressBuffer(_3400).Load<uint>((min(((_3432 < _3409) ? _3431 : _3432), 2147483584u) >> 2u) * 4 + 0)) - _3430;
                                precise float _3443 = exp2(_3440) * _3441;
                                precise float _3444 = _3443 + _3430;
                                _3446 = asuint(_3444);
                            }
                            else
                            {
                                _3446 = _3170 ? 1022739087u : 1036831949u;
                            }
                            precise float _3447 = (-0.0f) - _1203;
                            float _3448 = asfloat(_3446);
                            precise float _3449 = _3447 * _3448;
                            precise float _3450 = _3449 + _1103;
                            precise float _3452 = (-0.0f) - _1198;
                            precise float _3453 = _3452 * _3448;
                            precise float _3454 = _3453 + _1190;
                            precise float _3456 = _1230 * _3448;
                            precise float _3457 = _3456 + _1197;
                            _36479 = asuint(_3450);
                            _36480 = asuint(_3454);
                            _36481 = asuint(_3457);
                        }
                        _3459 = _36479;
                        _3460 = _36480;
                        _3461 = _36481;
                    }
                    uint _3462 = _267 & 65535u;
                    uint _3470 = uint((uint64_t(_263) | (uint64_t(_3462) << 32ull)) >> 8ull);
                    uint4 _3471 = WaveActiveBallot(true);
                    precise float _3474 = (-140.0f) + _1101;
                    float _3476 = asfloat(_1205 ? asuint(_1267) : 0u);
                    precise float _3477 = _508 + _3476;
                    uint _3478 = asuint(_3477);
                    uint _3479 = WaveReadLaneAt(_3470, firstbitlow(_3471.x));
                    precise float _3480 = 0.01666666753590106964111328125f * _3474;
                    float _3482 = clamp(_3480, 0.0f, 1.0f);
                    float _3483 = abs(_3096);
                    uint _3485 = asuint(_3483);
                    uint _3492 = 516u | _3309;
                    uint64_t _3503 = uint64_t(_3479) << 8ull;
                    precise float _3507 = (-2.0f) * _3482;
                    precise float _3508 = _3507 + 3.0f;
                    uint _3509 = uint(_3503) | 48u;
                    precise float _3510 = 1.0f / ((((1036831949u | _3485) & 2147483647u) == 0u) ? asfloat(1036831949u & _3485) : max(0.100000001490116119384765625f, _3483));
                    uint _3515 = min(((_3509 >> 16u) | ((uint(_3503 >> 32ull) & 255u) << 16u)), 2097151u);
                    uint _3518 = min((_3515 << 3u), 2147483584u) >> 2u;
                    float2 _3525 = asfloat(uint2(0u, 0u));
                    uint _3528 = asuint(_3525.x);
                    uint _3538 = min((_268 + _3528), NULL_SLOT);
                    uint _3548 = 1u;
                    precise float _3549 = _3482 * _3508;
                    precise float _3550 = _3482 * _3549;
                    precise float _3551 = 0.20000000298023223876953125f * _3510;
                    precise float _3553 = _3551 + _3476;
                    precise float _3555 = _3550 * (-5.0f);
                    precise float _3557 = _3555 + 8.5f;
                    precise float _3559 = _3553 + _3557;
                    uint _3565 = countbits((WaveGetLaneIndex() >= 32u) ? 4294967295u : ((1u << (WaveGetLaneIndex() & 31u)) - 1u));
                    bool _3566 = int(_3548) > int(0u);
                    precise float _3567 = ((((981668463u | _3478) & 2147483647u) == 0u) ? asfloat(981668463u & _3478) : max(0.001000000047497451305389404296875f, _3477)) + _3559;
                    uint4 _3568 = WaveActiveBallot(_3566);
                    uint _3569 = _3568.x;
                    uint _7078;
                    uint _7079;
                    uint _7080;
                    uint _7081;
                    uint _7082;
                    uint _7083;
                    bool _35500;
                    bool _36582;
                    if (_3566)
                    {
                        // site 0 (console E 0x1e08, X 0x2d18): the walk is a host ray query of scene0; the root load before
                        // it (header +48) is the constant 1. The header comment says what each value is.
                        {
                            float3 rq_origin = float3(asfloat(_3459), asfloat(_3460), asfloat(_3461));
                            float3 rq_direction = float3(_1809, _1813, _1820);
                            float rq_tmin = max(_3567, 0.0f);
                            float rq_tmax = asfloat(1166016512u);
                            bool rq_hit = false;
                            float rq_t = 0.0f;
                            float2 rq_bary = 0.0f.xx;
                            bool rq_front = false;
                            uint rq_count = 0u;
                            if ((rq_tmin < rq_tmax) && !isnan(_3567) && !any(isnan(rq_origin)) && !any(isnan(rq_direction)))
                            {
                                RayQuery<RAY_FLAG_ACCEPT_FIRST_HIT_AND_END_SEARCH | RAY_FLAG_SKIP_PROCEDURAL_PRIMITIVES> rq;
                                RayDesc rq_ray = { rq_origin, rq_tmin, rq_direction, rq_tmax };
                                rq.TraceRayInline(scene0, _3492, 0xA0u, rq_ray);
                                while (rq.Proceed())
                                {
                                    // the walk's stop (console 0x2c3c): the lane leaves where 65535u > its count of passes fails
                                    if (!(65535u > rq_count))
                                    {
                                        rq.Abort();
                                        break;
                                    }
                                    rq_count = rq_count + 1u;
                                    // a non-opaque candidate: the body decides; its commit ends the walk (accept-first)
                                    if ((rq.CandidateType() == CANDIDATE_NON_OPAQUE_TRIANGLE) && site0_commits(rq.CandidateTriangleRayT(),
                                        rq.CandidateInstanceID(), rq.CandidateInstanceContributionToHitGroupIndex(), rq.CandidateGeometryIndex(), _161, _1813, _3460, _1820, _3461, _1809, _3459, _64))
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
                            _7078 = rq_hit ? asuint(rq_bary.y) : 0u; // v25 BaryJ
                            _7079 = rq_hit ? asuint(rq_bary.x) : 0u; // v26 BaryI
                            _7080 = rq_hit ? asuint(rq_t) : 1166016512u; // v31 CommittedTOrEntry
                            _7081 = rq_hit ? 1u : 0u; // v32 Hit
                            _7082 = rq_hit ? 1u : 0u; // v35 Instance
                            _7083 = rq_count; // v41 count
                            _36582 = false; // as at a walk left normally
                            _35500 = true; // as at a walk left normally
                        }
                    }
                    else
                    {
                        _7078 = 0u;
                        _7079 = 0u;
                        _7080 = 1166016512u;
                        _7081 = 0u;
                        _7082 = 0u;
                        _7083 = 0u;
                        _36582 = false;
                        _35500 = true;
                    }
                    uint _36344;
                    uint _36346;
                    uint _36348;
                    uint _36350;
                    uint _36352;
                    uint _36354;
                    bool _36607;
                    if (_35500)
                    {
                        bool _7087 = 0u != _7081;
                        bool _7089 = 65534u < _7083;
                        bool _7091 = 0u != (_7087 ? ((4u > (4u & _7081)) ? 1u : 2u) : 0u);
                        uint _7361;
                        uint _7363;
                        uint _7364;
                        uint _7365;
                        uint _7366;
                        uint _7367;
                        if (_7089 ? false : (!_7091))
                        {
                            _7361 = 3296329728u;
                            _7363 = 0u;
                            _7364 = 0u;
                            _7365 = 0u;
                            _7366 = 0u;
                            _7367 = 0u;
                        }
                        else
                        {
                            uint64_t _7098 = uint64_t(_7082 >> 3u) << 6ull;
                            uint _7099 = uint(_7098);
                            uint _7102 = _7099 + (_263 & 4294967040u);
                            bool _7103 = _7102 < _7099;
                            bool _7109 = 0u != _7082;
                            uint _7110 = 52u | _7102;
                            uint _7113 = ((((_3462 & 255u) + uint(_7098 >> 32ull)) + uint(_7089 ? _7103 : (_7091 && _7103))) & 255u) << 16u;
                            uint _7115 = min(((_7110 >> 16u) | _7113), 2097151u);
                            uint _7118 = min((_7115 << 3u), 2147483584u) >> 2u;
                            float2 _7125 = asfloat(uint2(0u, 0u));
                            uint _7128 = asuint(_7125.x);
                            uint _7138 = min((_268 + _7128), NULL_SLOT);
                            uint _7145 = rt_contribution;
                            bool _7150 = _7109 ? (!_7087) : true;
                            bool _7152 = _7089 ? _7150 : (_7091 ? _7150 : true);
                            uint _7248;
                            if (_7152)
                            {
                                _7248 = 0u;
                            }
                            else
                            {
                                uint _7153 = 60u | _7102;
                                uint _7157 = min(((_7153 >> 16u) | _7113), 2097151u);
                                uint _7160 = min((_7157 << 3u), 2147483584u) >> 2u;
                                float2 _7167 = asfloat(uint2(0u, 0u));
                                uint _7170 = asuint(_7167.x);
                                uint _7180 = min((_268 + _7170), NULL_SLOT);
                                uint _7187 = 0u;
                                uint64_t _7191 = uint64_t(_7081 >> 3u) << 6ull;
                                uint64_t _7196 = uint64_t(asuint(asfloat(_7187))) << 8ull;
                                uint _7197 = uint(_7196);
                                uint _7200 = _7197 + uint(_7191);
                                bool _7203 = _7109 && (_7087 && (_7200 < _7197));
                                uint _7209 = 48u | _7200;
                                uint _7214 = min(((_7209 >> 16u) | ((((uint(_7196 >> 32ull) + uint(_7191 >> 32ull)) + uint(_7089 ? _7203 : (_7091 && _7203))) & 255u) << 16u)), 2097151u);
                                uint _7217 = min((_7214 << 3u), 2147483584u) >> 2u;
                                float2 _7224 = asfloat(uint2(0u, 0u));
                                uint _7227 = asuint(_7224.x);
                                uint _7237 = min((_268 + _7227), NULL_SLOT);
                                _7248 = asuint(asfloat((rt_geometry << 8u))) >> 8u;
                            }
                            uint _7249 = _7248 + (16383u & asuint(asfloat(_7145)));
                            uint _36357;
                            uint _36358;
                            uint _36359;
                            uint _36360;
                            uint _36362;
                            if (_7152)
                            {
                                _36357 = _7080;
                                _36358 = _7079;
                                _36359 = _7249;
                                _36360 = 4294967295u;
                                _36362 = _7078;
                            }
                            else
                            {
                                uint _7250 = 60u | _7102;
                                uint _7251 = 7u & _7081;
                                uint _7255 = min(((_7250 >> 16u) | _7113), 2097151u);
                                uint _7258 = min((_7255 << 3u), 2147483584u) >> 2u;
                                float2 _7265 = asfloat(uint2(0u, 0u));
                                uint _7268 = asuint(_7265.x);
                                uint _7278 = min((_268 + _7268), NULL_SLOT);
                                uint _7285 = 0u;
                                uint64_t _7292 = uint64_t(_7081 >> 3u) << 6ull;
                                bool _7297 = _7109 && (_7087 && (2u > _7251));
                                uint _7300 = (_7089 ? _7297 : (_7091 && _7297)) ? ((_7251 << 2u) + 52u) : 52u;
                                uint _7301 = _7300 + uint(_7292);
                                bool _7304 = _7109 && (_7087 && (_7301 < _7300));
                                uint64_t _7310 = uint64_t(asuint(asfloat(_7285))) << 8ull;
                                uint _7314 = _7301 + uint(_7310);
                                bool _7317 = _7109 && (_7087 && (_7314 < _7301));
                                uint _7327 = min(((_7314 >> 16u) | (((((uint(_7292 >> 32ull) + uint(_7089 ? _7304 : (_7091 && _7304))) + uint(_7310 >> 32ull)) + uint(_7089 ? _7317 : (_7091 && _7317))) & 255u) << 16u)), 2097151u);
                                uint _7330 = min((_7327 << 3u), 2147483584u) >> 2u;
                                float2 _7337 = asfloat(uint2(0u, 0u));
                                uint _7340 = asuint(_7337.x);
                                uint _7350 = min((_268 + _7340), NULL_SLOT);
                                _36357 = _7080;
                                _36358 = _7079;
                                _36359 = _7249;
                                _36360 = asuint(asfloat(rt_primitive));
                                _36362 = _7078;
                            }
                            _7361 = _36357;
                            _7363 = _36358;
                            _7364 = _36359;
                            _7365 = _36360;
                            _7366 = 4294967295u;
                            _7367 = _36362;
                        }
                        uint _36343;
                        uint _36345;
                        uint _36347;
                        uint _36349;
                        uint _36351;
                        uint _36353;
                        if (4294967295u == _7366)
                        {
                            uint _7372 = min((((_161 + 256u) >> 5u) << 2u), 2147483584u);
                            uint _7377 = asuint(asfloat(table_lists.Load<uint>((_7372 >> 2u) * 4 + 0)));
                            uint _7378 = min(_7377, NULL_SLOT);
                            uint _7387 = asuint(asfloat(view_shifts.Load<uint>((min((min(_7377, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                            uint _7392 = asuint(asfloat(table_lists.Load<uint>((_934 >> 2u) * 4 + 0)));
                            uint _7393 = min(_7392, NULL_SLOT);
                            uint _7402 = asuint(asfloat(view_shifts.Load<uint>((min((min(_7392, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                            uint _7403 = _7364 * 116u;
                            uint _7404 = _7403 + 8u;
                            uint _7405 = _7404 + _7387;
                            uint _7414 = _7403 + _7387;
                            uint _7423 = 1808u + _7402;
                            uint _7965;
                            if (asuint(asfloat(heap_ByteAddressBuffer(_7393).Load<uint>((min(((_7423 < _7402) ? 1808u : _7423), 2147483584u) >> 2u) * 4 + 0))) == asuint(asfloat(heap_ByteAddressBuffer(_7378).Load<uint>((min(((_7405 < _7387) ? _7404 : _7405), 2147483584u) >> 2u) * 4 + 0))))
                            {
                                uint _7438 = asuint(asfloat(table_lists.Load<uint>((_7372 >> 2u) * 4 + 0)));
                                uint _7439 = min(_7438, NULL_SLOT);
                                uint _7448 = asuint(asfloat(view_shifts.Load<uint>((min((min(_7438, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                                uint _7449 = _7403 + 4u;
                                uint _7450 = _7449 + _7448;
                                uint _36356;
                                if (0u == (8u & asuint(asfloat(heap_ByteAddressBuffer(_7439).Load<uint>((min(((_7450 < _7448) ? _7449 : _7450), 2147483584u) >> 2u) * 4 + 0)))))
                                {
                                    uint _7465 = asuint(asfloat(table_lists.Load<uint>((_7372 >> 2u) * 4 + 0)));
                                    uint _7466 = min(_7465, NULL_SLOT);
                                    uint _7475 = asuint(asfloat(view_shifts.Load<uint>((min((min(_7465, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                                    uint _7476 = _7403 + 20u;
                                    uint _7477 = _7476 + _7475;
                                    uint _7485 = asuint(asfloat(heap_ByteAddressBuffer(_7466).Load<uint>((min(((_7477 < _7475) ? _7476 : _7477), 2147483584u) >> 2u) * 4 + 0)));
                                    bool _7486 = 0u == _7485;
                                    uint _7555;
                                    uint _7556;
                                    uint _7557;
                                    uint _7558;
                                    uint _7559;
                                    if (_7486)
                                    {
                                        uint _7491 = asuint(asfloat(table_lists.Load<uint>((_7372 >> 2u) * 4 + 0)));
                                        uint _7492 = min(_7491, NULL_SLOT);
                                        uint _7501 = asuint(asfloat(view_shifts.Load<uint>((min((min(_7491, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                                        uint _7502 = _7403 + 88u;
                                        uint _7504 = _7502 + _7501;
                                        uint _7512 = asuint(asfloat(heap_ByteAddressBuffer(_7492).Load<uint>((min(((_7504 < _7501) ? _7502 : _7504), 2147483584u) >> 2u) * 4 + 0)));
                                        uint _7514 = _7512 >> 9u;
                                        uint _7517 = _7512 >> 18u;
                                        float _7528 = float(510u & _7517);
                                        float _7530 = exp2(float(int((_7512 >> 27u) - 24u)));
                                        precise float _7535 = float(510u & _7514) * _7530;
                                        precise float _7537 = float(510u & _7512) * _7530;
                                        precise float _7538 = _7528 * _7530;
                                        uint _7539 = (1u == (1u & _7517)) ? 3212836864u : 1065353216u;
                                        precise float _7541 = asfloat((1u == (1u & _7514)) ? 3212836864u : 1065353216u) * _7535;
                                        precise float _7543 = asfloat((1u == (1u & _7512)) ? 3212836864u : 1065353216u) * _7537;
                                        precise float _7545 = asfloat(_7539) * _7538;
                                        precise float _7547 = _7541 * _7541;
                                        precise float _7548 = _7543 * _7543;
                                        precise float _7549 = _7548 + _7547;
                                        precise float _7550 = _7545 * _7545;
                                        precise float _7551 = _7550 + _7549;
                                        _7555 = asuint(_7545);
                                        _7556 = asuint(clamp(sqrt(_7551), 0.0f, 1.0f));
                                        _7557 = _7539;
                                        _7558 = asuint(_7535);
                                        _7559 = asuint(_7528);
                                    }
                                    else
                                    {
                                        _7555 = _7363;
                                        _7556 = 1065353216u;
                                        _7557 = _7485;
                                        _7558 = _7364;
                                        _7559 = _7365;
                                    }
                                    uint _36355;
                                    if (_7486)
                                    {
                                        _36355 = _7556;
                                    }
                                    else
                                    {
                                        uint _7564 = asuint(asfloat(table_lists.Load<uint>((_7372 >> 2u) * 4 + 0)));
                                        uint _7565 = min(_7564, NULL_SLOT);
                                        uint _7574 = asuint(asfloat(view_shifts.Load<uint>((min((min(_7564, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                                        float _7575 = asfloat(_7555);
                                        precise float _7576 = 1.0f - _7575;
                                        float _7577 = asfloat(_7367);
                                        precise float _7578 = _7576 - _7577;
                                        uint _7579 = _7558 * 116u;
                                        uint _7580 = _7579 + 12u;
                                        uint _7581 = _7580 + _7574;
                                        uint _7590 = _7579 + 24u;
                                        uint _7591 = _7590 + _7574;
                                        uint _7599 = asuint(asfloat(heap_ByteAddressBuffer(_7565).Load<uint>((min(((_7591 < _7574) ? _7590 : _7591), 2147483584u) >> 2u) * 4 + 0)));
                                        uint _7600 = asuint(asfloat(heap_ByteAddressBuffer(_7565).Load<uint>((min(((_7581 < _7574) ? _7580 : _7581), 2147483584u) >> 2u) * 4 + 0))) << 5u;
                                        bool _7601 = int(0u) > int(_7599);
                                        uint _7755;
                                        uint _7756;
                                        uint _7757;
                                        uint _7758;
                                        uint _7759;
                                        if (_7601)
                                        {
                                            uint _7603 = min((_7600 >> 5u), TITLE_LIMIT);
                                            uint _7604 = min(_7603, NULL_SLOT);
                                            uint _7608 = min((min(_7603, 2097151u) << 2u), 2147483584u);
                                            uint _7615 = min(asuint(asfloat(view_shifts.Load<uint>((_7608 >> 2u) * 4 + 0))), 2147483584u) >> 2u;
                                            float2 _7622 = asfloat(uint2(heap_ByteAddressBuffer(NonUniformResourceIndex(_7604)).Load<uint>(_7615 * 4 + 0), heap_ByteAddressBuffer(NonUniformResourceIndex(_7604)).Load<uint>((_7615 + 1u) * 4 + 0)));
                                            uint _7630 = ((asuint(_7622.x) << 4u) & 2097136u) | 12u;
                                            uint _7632 = (_7559 << 2u) + _7630;
                                            uint _7637 = asuint(asfloat(view_shifts.Load<uint>((_7608 >> 2u) * 4 + 0)));
                                            uint _7638 = _7632 + _7637;
                                            uint _7646 = asuint(asfloat(heap_ByteAddressBuffer(NonUniformResourceIndex(_7604)).Load<uint>((min(((_7638 < _7637) ? _7632 : _7638), 2147483584u) >> 2u) * 4 + 0)));
                                            uint _7654 = asuint(asfloat(view_shifts.Load<uint>((_7608 >> 2u) * 4 + 0)));
                                            uint _7655 = 12u + (32752u & (_7646 >> 17u));
                                            uint _7656 = _7655 + _7654;
                                            uint _7660 = min(((_7656 < _7654) ? _7655 : _7656), 2147483584u) >> 2u;
                                            float2 _7667 = asfloat(uint2(heap_ByteAddressBuffer(NonUniformResourceIndex(_7604)).Load<uint>(_7660 * 4 + 0), heap_ByteAddressBuffer(NonUniformResourceIndex(_7604)).Load<uint>((_7660 + 1u) * 4 + 0)));
                                            uint _7681 = (_7630 + (asuint(_7622.y) << 2u)) + ((((asuint(_7667.x) << 2u) & 65536u) | (65535u & asuint(_7667.y))) << 1u);
                                            uint _7684 = _7681 + (254u & (_7646 << 1u));
                                            uint _7685 = 2147483644u & _7684;
                                            uint _7691 = asuint(asfloat(view_shifts.Load<uint>((_7608 >> 2u) * 4 + 0)));
                                            uint _7692 = _7685 + _7691;
                                            uint _7700 = asuint(asfloat(heap_ByteAddressBuffer(NonUniformResourceIndex(_7604)).Load<uint>((min(((_7692 < _7691) ? _7685 : _7692), 2147483584u) >> 2u) * 4 + 0)));
                                            uint _7707 = _7681 + (254u & (_7646 >> 6u));
                                            uint _7710 = 2147483644u & _7707;
                                            uint _7715 = asuint(asfloat(view_shifts.Load<uint>((_7608 >> 2u) * 4 + 0)));
                                            uint _7716 = _7710 + _7715;
                                            uint _7724 = asuint(asfloat(heap_ByteAddressBuffer(NonUniformResourceIndex(_7604)).Load<uint>((min(((_7716 < _7715) ? _7710 : _7716), 2147483584u) >> 2u) * 4 + 0)));
                                            uint _7731 = _7681 + (254u & (_7646 >> 13u));
                                            uint _7733 = 2147483644u & _7731;
                                            uint _7739 = asuint(asfloat(view_shifts.Load<uint>((_7608 >> 2u) * 4 + 0)));
                                            uint _7740 = _7733 + _7739;
                                            uint _7748 = asuint(asfloat(heap_ByteAddressBuffer(NonUniformResourceIndex(_7604)).Load<uint>((min(((_7740 < _7739) ? _7733 : _7740), 2147483584u) >> 2u) * 4 + 0)));
                                            uint _7750 = _7748 >> 16u;
                                            uint _7752 = 1u & (_7731 >> 1u);
                                            _7755 = _7752;
                                            _7756 = (1u == (1u & (_7684 >> 1u))) ? (_7700 >> 16u) : (65535u & _7700);
                                            _7757 = _7750;
                                            _7758 = (1u == _7752) ? _7750 : (65535u & _7748);
                                            _7759 = (1u == (1u & (_7707 >> 1u))) ? (_7724 >> 16u) : (65535u & _7724);
                                        }
                                        else
                                        {
                                            _7755 = _7600;
                                            _7756 = _7559;
                                            _7757 = _7599;
                                            _7758 = _3460;
                                            _7759 = _3461;
                                        }
                                        uint _7783;
                                        uint _7784;
                                        uint _7785;
                                        if (_7601)
                                        {
                                            _7783 = _7756;
                                            _7784 = _7758;
                                            _7785 = _7759;
                                        }
                                        else
                                        {
                                            uint _7763 = (2147483647u & _7757) + ((_7756 << 1u) + _7756);
                                            uint _7766 = min(min((_7755 >> 5u), TITLE_LIMIT), NULL_SLOT);
                                            _7783 = asuint(heap_Buffer_float4(NonUniformResourceIndex(_7766)).Load(min(_7763, 134217727u)).x);
                                            _7784 = asuint(heap_Buffer_float4(NonUniformResourceIndex(_7766)).Load(min((2u + _7763), 134217727u)).x);
                                            _7785 = asuint(heap_Buffer_float4(NonUniformResourceIndex(_7766)).Load(min((1u + _7763), 134217727u)).x);
                                        }
                                        uint _7790 = asuint(asfloat(table_lists.Load<uint>((_7372 >> 2u) * 4 + 0)));
                                        uint _7791 = min(_7790, NULL_SLOT);
                                        uint _7800 = asuint(asfloat(view_shifts.Load<uint>((min((min(_7790, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                                        uint _7802 = _7579 + 28u;
                                        uint _7803 = _7802 + _7800;
                                        uint _7807 = min(((_7803 < _7800) ? _7802 : _7803), 2147483584u) >> 2u;
                                        float2 _7814 = asfloat(uint2(heap_ByteAddressBuffer(_7791).Load<uint>(_7807 * 4 + 0), heap_ByteAddressBuffer(_7791).Load<uint>((_7807 + 1u) * 4 + 0)));
                                        uint _7816 = asuint(_7814.x);
                                        uint _7818 = asuint(_7814.y);
                                        uint _7824 = min(min(((_7557 << 5u) >> 5u), TITLE_LIMIT), NULL_SLOT);
                                        uint _7830 = asuint(heap_Buffer_float4(NonUniformResourceIndex(_7824)).Load(min((1u + ((_7783 + _7816) * _7818)), 134217727u)).x);
                                        uint _7833 = _7830 >> 9u;
                                        uint _7834 = _7830 >> 18u;
                                        float _7846 = exp2(float(int((_7830 >> 27u) - 24u)));
                                        precise float _7853 = _7846 * float(510u & _7830);
                                        precise float _7854 = _7846 * float(510u & _7833);
                                        precise float _7856 = _7846 * float(510u & _7834);
                                        precise float _7858 = _7853 * asfloat((1u == (1u & _7830)) ? 3212836864u : 1065353216u);
                                        precise float _7860 = asfloat((1u == (1u & _7833)) ? 3212836864u : 1065353216u) * _7854;
                                        precise float _7862 = asfloat((1u == (1u & _7834)) ? 3212836864u : 1065353216u) * _7856;
                                        precise float _7863 = _7578 * _7858;
                                        precise float _7864 = _7863 + 0.0f;
                                        precise float _7865 = _7578 * _7860;
                                        precise float _7866 = _7865 + 0.0f;
                                        precise float _7868 = _7578 * _7862;
                                        precise float _7869 = _7868 + 0.0f;
                                        uint _7873 = asuint(heap_Buffer_float4(NonUniformResourceIndex(_7824)).Load(min((1u + ((_7785 + _7816) * _7818)), 134217727u)).x);
                                        uint _7876 = _7873 >> 18u;
                                        uint _7877 = _7873 >> 9u;
                                        float _7889 = exp2(float(int((_7873 >> 27u) - 24u)));
                                        precise float _7896 = _7889 * float(510u & _7873);
                                        precise float _7897 = _7889 * float(510u & _7877);
                                        precise float _7898 = _7889 * float(510u & _7876);
                                        precise float _7901 = _7896 * asfloat((1u == (1u & _7873)) ? 3212836864u : 1065353216u);
                                        precise float _7903 = asfloat((1u == (1u & _7877)) ? 3212836864u : 1065353216u) * _7897;
                                        precise float _7905 = asfloat((1u == (1u & _7876)) ? 3212836864u : 1065353216u) * _7898;
                                        precise float _7906 = _7575 * _7901;
                                        precise float _7907 = _7906 + _7864;
                                        precise float _7908 = _7575 * _7903;
                                        precise float _7909 = _7908 + _7866;
                                        precise float _7910 = _7575 * _7905;
                                        precise float _7911 = _7910 + _7869;
                                        uint _7916 = asuint(heap_Buffer_float4(NonUniformResourceIndex(_7824)).Load(min((1u + ((_7784 + _7816) * _7818)), 134217727u)).x);
                                        uint _7918 = _7916 >> 9u;
                                        uint _7920 = _7916 >> 18u;
                                        float _7932 = exp2(float(int((_7916 >> 27u) - 24u)));
                                        precise float _7937 = _7932 * float(510u & _7918);
                                        precise float _7938 = _7932 * float(510u & _7916);
                                        precise float _7939 = _7932 * float(510u & _7920);
                                        precise float _7942 = asfloat((1u == (1u & _7918)) ? 3212836864u : 1065353216u) * _7937;
                                        precise float _7944 = _7938 * asfloat((1u == (1u & _7916)) ? 3212836864u : 1065353216u);
                                        precise float _7946 = asfloat((1u == (1u & _7920)) ? 3212836864u : 1065353216u) * _7939;
                                        precise float _7947 = _7577 * _7942;
                                        precise float _7948 = _7947 + _7909;
                                        precise float _7949 = _7577 * _7944;
                                        precise float _7950 = _7949 + _7907;
                                        precise float _7951 = _7577 * _7946;
                                        precise float _7952 = _7951 + _7911;
                                        precise float _7953 = 20.0f * _7948;
                                        precise float _7955 = 20.0f * _7950;
                                        precise float _7956 = 20.0f * _7952;
                                        precise float _7957 = _7953 * _7953;
                                        precise float _7958 = _7955 * _7955;
                                        precise float _7959 = _7958 + _7957;
                                        precise float _7960 = _7956 * _7956;
                                        precise float _7961 = _7960 + _7959;
                                        _36355 = asuint(clamp(sqrt(_7961), 0.0f, 1.0f));
                                    }
                                    _36356 = _36355;
                                }
                                else
                                {
                                    _36356 = 1065353216u;
                                }
                                _7965 = _36356;
                            }
                            else
                            {
                                _7965 = 0u;
                            }
                            bool _7967 = 3u == (23u & asuint(asfloat(heap_ByteAddressBuffer(_7378).Load<uint>((min(((_7414 < _7387) ? _7403 : _7414), 2147483584u) >> 2u) * 4 + 0))));
                            _36343 = _7361;
                            _36345 = _7078;
                            _36347 = _7079;
                            _36349 = 0u;
                            _36351 = _7967 ? 0u : _7965;
                            _36353 = uint(_7967);
                        }
                        else
                        {
                            _36343 = _7361;
                            _36345 = _7078;
                            _36347 = _7079;
                            _36349 = 1065353216u;
                            _36351 = 0u;
                            _36353 = 0u;
                        }
                        _36344 = _36343;
                        _36346 = _36345;
                        _36348 = _36347;
                        _36350 = _36349;
                        _36352 = _36351;
                        _36354 = _36353;
                        _36607 = true;
                    }
                    else
                    {
                        _36344 = _186;
                        _36346 = _186;
                        _36348 = _186;
                        _36350 = _186;
                        _36352 = _186;
                        _36354 = _186;
                        _36607 = false;
                    }
                    _7973 = _36344;
                    _7974 = _36346;
                    _7975 = _36348;
                    _7976 = _36350;
                    _7977 = _36352;
                    _7978 = _36354;
                    _36583 = _36582;
                    _35498 = _36607;
                }
                else
                {
                    _7973 = 0u;
                    _7974 = 0u;
                    _7975 = 0u;
                    _7976 = 0u;
                    _7977 = 0u;
                    _7978 = 0u;
                    _36583 = false;
                    _35498 = true;
                }
                bool _36589;
                bool _36605;
                if (_35498)
                {
                    float _7979 = asfloat(_3089);
                    precise float _7980 = 0.15915493667125701904296875f * _7979;
                    bool _7981 = 0u != _7978;
                    precise float _7983 = (-0.0f) - trunc(_7980);
                    precise float _7984 = _7979 * 0.15915493667125701904296875f;
                    precise float _7985 = _7984 + _7983;
                    uint4 _7986 = WaveActiveBallot(_7981);
                    uint _7990 = uint(countbits(_7986.x) != 0u);
                    bool _7991 = _7990 != 0u;
                    precise float _7993 = _7985 - round(_7985);
                    float _7995 = (_7985 == 0.0f) ? _7985 : _7993;
                    precise float _7996 = _7995 * 6.283185482025146484375f;
                    float _7998 = abs(_7995);
                    precise float _8005 = 1.0f / ((_7998 == 0.25f) ? 0.0f : cos(_7996));
                    precise float _8006 = ((_7998 == 0.5f) ? 0.0f : sin(_7996)) * _8005;
                    float _8007 = asfloat(_7973);
                    precise float _8008 = _8007 * _8006;
                    uint _8009 = asuint(_8008);
                    uint _8048;
                    if (!(asfloat(_7977) > ((((1028443341u | _8009) & 2147483647u) == 0u) ? asfloat(1028443341u & _8009) : max(0.0500000007450580596923828125f, _8008))))
                    {
                        uint _8026 = asuint(asfloat(table_lists.Load<uint>((_166 >> 2u) * 4 + 0)));
                        bool _8028 = (_8026 >> 31u) != 0u;
                        uint _8032 = min((_8028 ? HEAP_VIEW_SLOT : _8026), NULL_SLOT);
                        bool _8044 = asuint(asfloat(uint2(_186, heap_ByteAddressBuffer(_8032).Load<uint>(((min(((_8028 ? (_8026 << 4u) : 0u) + 208u), 2147483584u) >> 2u) + 1u) * 4 + 0))).y) != 0u;
                        _8048 = ((_7990 == 0u) ? ((0u != _890) || _8044) : _8044) ? 4294967295u : 0u;
                    }
                    else
                    {
                        _8048 = 4294967295u;
                    }
                    uint _8051 = (WaveGetLaneIndex() & 3u) << 1u;
                    uint _8055 = WaveGetLaneIndex() & 4294967292u;
                    uint _8057 = WaveReadLaneAt(_499, _8055 | ((177u >> _8051) & 3u));
                    uint4 _8058 = WaveActiveBallot(true);
                    uint _8064 = WaveReadLaneAt(_499, _8055 | ((27u >> _8051) & 3u));
                    uint _8065 = WaveReadLaneAt(_7976, firstbitlow(_8058.x));
                    uint _8070 = WaveReadLaneAt(_499, _8055 | ((78u >> _8051) & 3u));
                    float _8072 = asfloat(_7976);
                    bool _8074 = 4294967295u == _8048;
                    uint4 _8076 = WaveActiveBallot(!(asfloat(_8065) == _8072));
                    uint _8081 = uint(_8074);
                    bool _8082 = ((countbits(_8076.x) != 0u) ? 0u : 1u) != 0u;
                    uint _15316;
                    uint _15317;
                    bool _35511;
                    bool _36588;
                    if (_223 ? (_7991 || _8082) : (_7991 || (_8074 ? _8082 : true)))
                    {
                        _15316 = _8081;
                        _15317 = _7976;
                        _36588 = _36583;
                        _35511 = true;
                    }
                    else
                    {
                        float _8095 = float(_501);
                        float _8097 = float(_500);
                        precise float _8098 = 0.5f + _8095;
                        float4 _8099 = heap_Texture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((_896 >> 2u) * 4 + 0))), NULL_SLOT)).Load(int3(uint2(_500, _501), 0u));
                        uint _8108 = asuint(asfloat(table_lists.Load<uint>((_137 >> 2u) * 4 + 0)));
                        uint _8109 = min(_8108, NULL_SLOT);
                        uint _8118 = asuint(asfloat(view_shifts.Load<uint>((min((min(_8108, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                        uint _8131 = asuint(asfloat(table_lists.Load<uint>((_934 >> 2u) * 4 + 0)));
                        uint _8132 = min(_8131, NULL_SLOT);
                        uint _8141 = asuint(asfloat(view_shifts.Load<uint>((min((min(_8131, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                        uint _8158 = 40u + _8118;
                        float _8165 = asfloat(heap_ByteAddressBuffer(_8109).Load<uint>((min(((_8158 < _8118) ? 40u : _8158), 2147483584u) >> 2u) * 4 + 0));
                        uint _8166 = 44u + _8118;
                        float _8173 = asfloat(heap_ByteAddressBuffer(_8109).Load<uint>((min(((_8166 < _8118) ? 44u : _8166), 2147483584u) >> 2u) * 4 + 0));
                        uint _8174 = 48u + _8118;
                        float _8181 = asfloat(heap_ByteAddressBuffer(_8109).Load<uint>((min(((_8174 < _8118) ? 48u : _8174), 2147483584u) >> 2u) * 4 + 0));
                        uint _8185 = 68u + _8118;
                        float _8192 = asfloat(heap_ByteAddressBuffer(_8109).Load<uint>((min(((_8185 < _8118) ? 68u : _8185), 2147483584u) >> 2u) * 4 + 0));
                        uint _8193 = 72u + _8118;
                        uint _8201 = 76u + _8118;
                        float _8208 = asfloat(heap_ByteAddressBuffer(_8109).Load<uint>((min(((_8201 < _8118) ? 76u : _8201), 2147483584u) >> 2u) * 4 + 0));
                        uint _8209 = 80u + _8118;
                        float _8216 = asfloat(heap_ByteAddressBuffer(_8109).Load<uint>((min(((_8209 < _8118) ? 80u : _8209), 2147483584u) >> 2u) * 4 + 0));
                        uint _8220 = asuint(heap_Texture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((_287 >> 2u) * 4 + 0))), NULL_SLOT)).Load(int3(uint2(_500, _501), 0u)).y);
                        float4 _8221 = heap_Texture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((_954 >> 2u) * 4 + 0))), NULL_SLOT)).Load(int3(uint2(_500, _501), 0u));
                        float _8223 = _8221.x;
                        uint _8224 = asuint(_8223);
                        uint _8227 = 8u + _8118;
                        uint _8235 = 12u + _8118;
                        uint _8243 = 16u + _8118;
                        uint _8251 = 20u + _8118;
                        uint _8259 = 24u + _8118;
                        uint _8267 = 28u + _8118;
                        uint _8275 = 32u + _8118;
                        uint _8283 = 36u + _8118;
                        uint _8291 = 308u + _8141;
                        float _8298 = asfloat(heap_ByteAddressBuffer(_8132).Load<uint>((min(((_8291 < _8141) ? 308u : _8291), 2147483584u) >> 2u) * 4 + 0));
                        precise float _8299 = asfloat(heap_ByteAddressBuffer(_8109).Load<uint>((min(((_8235 < _8118) ? 12u : _8235), 2147483584u) >> 2u) * 4 + 0)) + 1.0f;
                        precise float _8300 = 255.0f * _8099.y;
                        precise float _8301 = 255.0f * _8099.z;
                        precise float _8302 = 255.0f * _8099.w;
                        uint _8306 = (uint(_8301) << 8u) | uint(_8300);
                        precise float _8314 = _8299 - heap_Texture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((_273 >> 2u) * 4 + 0))), NULL_SLOT)).Load(int3(uint2(_500, _501), 0u)).x;
                        uint _8315 = 7u & _8220;
                        precise float _8317 = 0.00024420025874860584735870361328125f * float(4095u & _8306);
                        precise float _8318 = 1.0f / _8314;
                        precise float _8320 = 0.00024420025874860584735870361328125f * float((((uint(_8302) << 16u) | _8306) >> 12u) & 4095u);
                        precise float _8321 = _8317 * 2.0f;
                        precise float _8322 = _8321 + (-1.0f);
                        precise float _8323 = _8320 * 2.0f;
                        precise float _8324 = _8323 + (-1.0f);
                        precise float _8326 = 1.0f - abs(_8322);
                        precise float _8327 = asfloat(heap_ByteAddressBuffer(_8109).Load<uint>((min(((_8227 < _8118) ? 8u : _8227), 2147483584u) >> 2u) * 4 + 0)) * _8318;
                        precise float _8330 = _8326 - abs(_8324);
                        precise float _8331 = (-0.0f) - _8330;
                        float _8337 = clamp(((asuint(_8331) & 2147483647u) == 0u) ? _8331 : max(_8331, _8331), 0.0f, 1.0f);
                        bool _8338 = _8082 ? false : (0.0f <= _8324);
                        precise float _8343 = (-0.0f) - _8337;
                        precise float _8346 = _8324 + ((_223 ? (_7991 ? false : _8338) : (_7991 ? false : (_8074 && _8338))) ? _8343 : _8337);
                        bool _8347 = _8082 ? false : (0.0f <= _8322);
                        precise float _8353 = _8216 * _8098;
                        precise float _8355 = 0.5f + _8097;
                        precise float _8356 = _8322 + ((_223 ? (_7991 ? false : _8347) : (_7991 ? false : (_8074 && _8347))) ? _8343 : _8337);
                        precise float _8357 = _8346 * _8346;
                        precise float _8360 = _8208 * _8355;
                        precise float _8361 = _8353 * (-2.0f);
                        precise float _8362 = _8361 + 1.0f;
                        precise float _8363 = _8356 * _8356;
                        precise float _8364 = _8363 + _8357;
                        bool _8365 = 1u == (3u & _8220);
                        precise float _8367 = _8360 * 2.0f;
                        precise float _8368 = _8367 + (-1.0f);
                        precise float _8369 = asfloat(heap_ByteAddressBuffer(_8109).Load<uint>((min(((_8251 < _8118) ? 20u : _8251), 2147483584u) >> 2u) * 4 + 0)) * _8362;
                        precise float _8370 = asfloat(heap_ByteAddressBuffer(_8109).Load<uint>((min(((_8275 < _8118) ? 32u : _8275), 2147483584u) >> 2u) * 4 + 0)) * _8362;
                        precise float _8371 = _8173 * _8362;
                        precise float _8372 = _8330 * _8330;
                        precise float _8373 = _8372 + _8364;
                        precise float _8374 = asfloat(heap_ByteAddressBuffer(_8109).Load<uint>((min(((_8243 < _8118) ? 16u : _8243), 2147483584u) >> 2u) * 4 + 0)) * _8368;
                        precise float _8375 = _8374 + _8369;
                        precise float _8376 = _8165 * _8368;
                        precise float _8377 = _8376 + _8371;
                        float _8378 = rsqrt(_8373);
                        precise float _8379 = asfloat(heap_ByteAddressBuffer(_8109).Load<uint>((min(((_8267 < _8118) ? 28u : _8267), 2147483584u) >> 2u) * 4 + 0)) * _8368;
                        precise float _8380 = _8379 + _8370;
                        precise float _8382 = _8298 * 0.5f;
                        uint _8383 = asuint(_8382);
                        bool _8386 = _8082 ? false : ((2u == _8315) || (_8365 || (1u == (1u & (_8220 >> 6u)))));
                        precise float _8391 = (-0.0f) - _8327;
                        float _8392 = (_223 ? (_7991 ? false : _8386) : (_7991 ? false : (_8074 && _8386))) ? _8391 : _8327;
                        precise float _8394 = _8223 * 2.0f;
                        precise float _8395 = _8394 + (-1.0f);
                        precise float _8397 = asfloat(heap_ByteAddressBuffer(_8109).Load<uint>((min(((_8259 < _8118) ? 24u : _8259), 2147483584u) >> 2u) * 4 + 0)) + _8375;
                        precise float _8398 = asfloat(heap_ByteAddressBuffer(_8109).Load<uint>((min(((_8283 < _8118) ? 36u : _8283), 2147483584u) >> 2u) * 4 + 0)) + _8380;
                        precise float _8399 = _8181 + _8377;
                        precise float _8400 = 5.75904178619384765625f * _8382;
                        precise float _8403 = abs(_8395) * _8395;
                        float _8404 = abs(_8392);
                        precise float _8405 = _8404 * _462;
                        precise float _8406 = _8404 * _8398;
                        precise float _8407 = _8406 + 0.0f;
                        precise float _8409 = _8403 * _8400;
                        uint _8410 = asuint(_8409);
                        precise float _8411 = _8405 + _8405;
                        precise float _8412 = _8404 * _8399;
                        precise float _8413 = _8412 + 0.0f;
                        precise float _8414 = _8404 * _8397;
                        precise float _8415 = _8414 + 0.0f;
                        precise float _8417 = _8330 * _8378;
                        uint _8418 = asuint(_8417);
                        precise float _8419 = _8346 * _8378;
                        uint _8420 = asuint(_8419);
                        precise float _8421 = _8356 * _8378;
                        uint _8422 = asuint(_8421);
                        bool _8423 = !(0.0f > _8392);
                        bool _8425 = _223 ? _8423 : (_8074 && _8423);
                        precise float _8426 = _8419 * _8398;
                        precise float _8429 = _8298 * (-0.5f);
                        uint _8431 = _8425 ? asuint(_8429) : asuint(_8380);
                        precise float _8432 = (-0.0f) - _8397;
                        precise float _8434 = (-0.0f) - asfloat(_8425 ? asuint(_8426) : 0u);
                        precise float _8435 = _8421 * _8432;
                        precise float _8436 = _8435 + _8434;
                        precise float _8439 = (-0.0f) - _8417;
                        precise float _8441 = _8399 * _8439;
                        precise float _8442 = _8441 + asfloat(_8425 ? asuint(_8436) : 0u);
                        precise float _8446 = _8409 * asfloat(_8425 ? asuint(_8442) : 0u);
                        uint _8448 = _8425 ? asuint(_8446) : 0u;
                        float _8449 = abs(_8409);
                        uint _8452 = asuint(_8449) | _8383;
                        float _8459 = asfloat(_8448);
                        float _8460 = asfloat(_8431);
                        float _8461 = min(_8459, _8460);
                        precise float _8478 = 0.5f * asfloat(_8425 ? asuint(((_8452 & 2147483647u) == 0u) ? asfloat(_8452) : min(_8449, _8382)) : _8410);
                        precise float _8484 = 1.5f * abs(asfloat(_8425 ? asuint(((((_8448 & 2147483647u) > 2139095040u) || ((_8431 & 2147483647u) > 2139095040u)) || ((_8383 & 2147483647u) > 2139095040u)) ? min(_8461, _8382) : max(_8461, min(max(_8459, _8460), _8382))) : _8383));
                        precise float _8485 = _8484 + asfloat(_8425 ? asuint(_8478) : _8410);
                        uint _8492 = asuint(asfloat(table_lists.Load<uint>((_1274 >> 2u) * 4 + 0)));
                        uint _8493 = min(_8492, NULL_SLOT);
                        uint _8502 = asuint(asfloat(view_shifts.Load<uint>((min((min(_8492, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                        uint _8507 = asuint(asfloat(table_lists.Load<uint>((_967 >> 2u) * 4 + 0)));
                        bool _8509 = (_8507 >> 31u) != 0u;
                        uint _8512 = _8509 ? (_8507 << 4u) : 0u;
                        uint _8513 = min((_8509 ? HEAP_VIEW_SLOT : _8507), NULL_SLOT);
                        uint _8517 = min((_8512 + 528u), 2147483584u) >> 2u;
                        float4 _8530 = asfloat(uint4(heap_ByteAddressBuffer(_8513).Load<uint>(_8517 * 4 + 0), heap_ByteAddressBuffer(_8513).Load<uint>((_8517 + 1u) * 4 + 0), heap_ByteAddressBuffer(_8513).Load<uint>((_8517 + 2u) * 4 + 0), heap_ByteAddressBuffer(_8513).Load<uint>((_8517 + 3u) * 4 + 0)));
                        uint _8537 = min((_8512 + 544u), 2147483584u) >> 2u;
                        float4 _8550 = asfloat(uint4(heap_ByteAddressBuffer(_8513).Load<uint>(_8537 * 4 + 0), heap_ByteAddressBuffer(_8513).Load<uint>((_8537 + 1u) * 4 + 0), heap_ByteAddressBuffer(_8513).Load<uint>((_8537 + 2u) * 4 + 0), heap_ByteAddressBuffer(_8513).Load<uint>((_8537 + 3u) * 4 + 0)));
                        precise float _8555 = _1349 * _8415;
                        precise float _8556 = _1350 * _8407;
                        precise float _8557 = _8556 + _8555;
                        precise float _8558 = _1351 * _8413;
                        precise float _8559 = _8558 + _8557;
                        precise float _8560 = _1352 + _8559;
                        uint _8561 = 580u + _8502;
                        uint _8569 = 584u + _8502;
                        precise float _8577 = _8530.x * _8415;
                        precise float _8578 = _8550.x * _8415;
                        precise float _8579 = _8530.y * _8407;
                        precise float _8580 = _8579 + _8577;
                        precise float _8581 = _8550.y * _8407;
                        precise float _8582 = _8581 + _8578;
                        precise float _8583 = _8530.z * _8413;
                        precise float _8584 = _8583 + _8580;
                        precise float _8585 = _8550.z * _8413;
                        precise float _8586 = _8585 + _8582;
                        precise float _8587 = _8530.w + _8584;
                        precise float _8588 = _8550.w + _8586;
                        precise float _8589 = _8587 * 2.0f;
                        precise float _8590 = _8589 + (-1.0f);
                        precise float _8592 = _8588 * 2.0f;
                        precise float _8593 = _8592 + (-1.0f);
                        uint _8599 = 2147483647u & asuint(_8590);
                        uint _8600 = 2147483647u & asuint(_8593);
                        bool _8602 = (!(abs(_8590) > 1.0f)) ? (!(!(abs(_8593) > 1.0f))) : true;
                        uint _8640;
                        uint _8641;
                        uint _8642;
                        uint _8643;
                        if (_223 ? _8602 : (_8074 ? _8602 : true))
                        {
                            _8640 = 1065353216u;
                            _8641 = 0u;
                            _8642 = 0u;
                            _8643 = 0u;
                        }
                        else
                        {
                            float4 _8619 = heap_Texture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((min((((_161 + 1248u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0))), NULL_SLOT)).SampleLevel(_62, float2(_8587, _8588), 1.0f);
                            precise float _8636 = (-0.89999997615814208984375f) + ((((_8599 | _8600) & 2147483647u) == 0u) ? asfloat(_8599 & _8600) : max(asfloat(_8599), asfloat(_8600)));
                            precise float _8637 = 10.0f * _8636;
                            _8640 = asuint(clamp(_8637, 0.0f, 1.0f));
                            _8641 = asuint(_8619.x);
                            _8642 = asuint(_8619.y);
                            _8643 = asuint(_8619.z);
                        }
                        precise float _8654 = (-0.0f) - asfloat(_8641);
                        precise float _8655 = _8560 * asfloat(_8642);
                        precise float _8656 = _8655 + _8654;
                        bool _8658 = _8082 ? false : (1u == (1u & (_8220 >> 3u)));
                        uint _8663 = (_223 ? (_7991 ? false : _8658) : (_7991 ? false : (_8074 && _8658))) ? 1065353216u : 0u;
                        float _8667 = ((asuint(_8656) & 2147483647u) == 0u) ? 0.0f : max(0.0f, _8656);
                        uint _8671 = _8643 | asuint(_8667);
                        precise float _8676 = (-1.44269502162933349609375f) * (((_8671 & 2147483647u) == 0u) ? asfloat(_8671) : min(asfloat(_8643), _8667));
                        float4 _8677 = heap_Texture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((_1450 >> 2u) * 4 + 0))), NULL_SLOT)).Load(int3(uint2(_500, _501), 0u));
                        float _8679 = _8677.x;
                        uint _8680 = asuint(_8679);
                        precise float _8682 = asfloat(heap_ByteAddressBuffer(_8493).Load<uint>((min(((_8569 < _8502) ? 584u : _8569), 2147483584u) >> 2u) * 4 + 0)) + exp2(_8676);
                        float _8683 = clamp(_8682, 0.0f, 1.0f);
                        precise float _8684 = asfloat(heap_ByteAddressBuffer(_8493).Load<uint>((min(((_8561 < _8502) ? 580u : _8561), 2147483584u) >> 2u) * 4 + 0)) - _8683;
                        uint _8689 = asuint(asfloat(table_lists.Load<uint>((_166 >> 2u) * 4 + 0)));
                        bool _8691 = (_8689 >> 31u) != 0u;
                        uint _8695 = min((_8691 ? HEAP_VIEW_SLOT : _8689), NULL_SLOT);
                        uint _8699 = min(((_8691 ? (_8689 << 4u) : 0u) + 176u), 2147483584u) >> 2u;
                        float4 _8707 = asfloat(uint4(_186, _186, heap_ByteAddressBuffer(_8695).Load<uint>((_8699 + 2u) * 4 + 0), heap_ByteAddressBuffer(_8695).Load<uint>((_8699 + 3u) * 4 + 0)));
                        float _8709 = _8707.w;
                        precise float _8711 = asfloat(_8640) * _8684;
                        precise float _8712 = _8711 + _8683;
                        precise float _8713 = _8707.z - _8709;
                        precise float _8714 = _8712 * _8713;
                        precise float _8715 = _8714 + _8709;
                        float _8724 = (((_8663 | _8680) & 2147483647u) == 0u) ? asfloat(_8663 & _8680) : max(asfloat(_8663), _8679);
                        bool _8725 = 0.0f < _8724;
                        bool _8726 = !_8725;
                        uint _8761;
                        if (_223 ? _8726 : (_8074 ? _8726 : true))
                        {
                            _8761 = asuint(_8715);
                        }
                        else
                        {
                            uint _8733 = asuint(asfloat(table_lists.Load<uint>((_166 >> 2u) * 4 + 0)));
                            bool _8735 = (_8733 >> 31u) != 0u;
                            uint _8739 = min((_8735 ? HEAP_VIEW_SLOT : _8733), NULL_SLOT);
                            uint _8743 = min(((_8735 ? (_8733 << 4u) : 0u) + 192u), 2147483584u) >> 2u;
                            float4 _8751 = asfloat(uint4(_186, _186, heap_ByteAddressBuffer(_8739).Load<uint>((_8743 + 2u) * 4 + 0), heap_ByteAddressBuffer(_8739).Load<uint>((_8743 + 3u) * 4 + 0)));
                            float _8753 = _8751.w;
                            precise float _8754 = _8751.z - _8753;
                            precise float _8755 = _8712 * _8754;
                            precise float _8756 = _8755 + _8753;
                            precise float _8757 = _8756 - _8715;
                            precise float _8758 = _8724 * _8757;
                            precise float _8759 = _8758 + _8715;
                            _8761 = asuint(_8759);
                        }
                        float _8772 = asfloat(_8761);
                        precise float _8773 = (-0.0f) - _8772;
                        precise float _8774 = _8773 * _8772;
                        precise float _8775 = _8774 + 1.0f;
                        uint _8782 = asuint(heap_Buffer_float4(min(asuint(asfloat(table_lists.Load<uint>((_1575 >> 2u) * 4 + 0))), NULL_SLOT)).Load(min((((16256u & (_501 << 7u)) | (127u & _500)) | _1594), 134217727u)).x);
                        float _8791 = sqrt(_8775);
                        precise float _8792 = 0.5f + float(_8782 & 255u);
                        precise float _8793 = 0.5f + float((_8782 >> 8u) & 255u);
                        precise float _8794 = 0.00390625f * _8792;
                        precise float _8795 = 0.00390625f * _8793;
                        precise float _8796 = 0.5f + float((_8782 >> 16u) & 255u);
                        uint _8797 = asuint(_8796);
                        precise float _8798 = _8794 * 2.0f;
                        precise float _8799 = _8798 + (-1.0f);
                        uint _8800 = asuint(_8799);
                        precise float _8801 = _8795 * 2.0f;
                        precise float _8802 = _8801 + (-1.0f);
                        precise float _8804 = 0.00390625f * _8796;
                        bool _8807 = abs(_8799) > abs(_8802);
                        bool _8809 = _223 ? _8807 : (_8074 && _8807);
                        precise float _8810 = 1.0f / _8799;
                        precise float _8814 = _8802 * asfloat(_8809 ? asuint(_8810) : _8797);
                        uint _8816 = _8809 ? asuint(_8814) : asuint(_8802);
                        float _8817 = asfloat(_8816);
                        precise float _8818 = 0.785398185253143310546875f * _8817;
                        uint _8820 = _8809 ? asuint(_8818) : _8797;
                        bool _8821 = !_8807;
                        bool _8823 = _223 ? _8821 : (_8074 && _8821);
                        precise float _8824 = 1.0f / _8817;
                        precise float _8828 = _8799 * asfloat(_8823 ? asuint(_8824) : _8820);
                        precise float _8832 = asfloat(_8823 ? asuint(_8828) : _8800) * (-0.785398185253143310546875f);
                        precise float _8833 = _8832 + 1.57079637050628662109375f;
                        float _8861 = asfloat(_8823 ? asuint(_8833) : _8820);
                        precise float _8862 = 0.15915493667125701904296875f * _8861;
                        precise float _8863 = 255.0f * _8221.w;
                        precise float _8864 = 255.0f * _8221.z;
                        precise float _8868 = (-0.0f) - trunc(_8862);
                        precise float _8869 = _8861 * 0.15915493667125701904296875f;
                        precise float _8870 = _8869 + _8868;
                        precise float _8872 = _8870 - round(_8870);
                        float _8874 = (_8870 == 0.0f) ? _8870 : _8872;
                        precise float _8875 = _8874 * 6.283185482025146484375f;
                        float _8877 = abs(_8874);
                        float4 _8887 = heap_Texture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((_1690 >> 2u) * 4 + 0))), NULL_SLOT)).Load(int3(uint2(_500, _501), 0u));
                        float _8893 = _8887.w;
                        uint _8894 = asuint(_8893);
                        uint _8902 = asuint(asfloat(table_lists.Load<uint>((_1743 >> 2u) * 4 + 0)));
                        bool _8904 = (_8902 >> 31u) != 0u;
                        uint _8907 = _8904 ? (_8902 << 4u) : 0u;
                        uint _8908 = min((_8904 ? HEAP_VIEW_SLOT : _8902), NULL_SLOT);
                        uint _8912 = min((_8907 + 208u), 2147483584u) >> 2u;
                        float3 _8922 = asfloat(uint3(heap_ByteAddressBuffer(_8908).Load<uint>(_8912 * 4 + 0), heap_ByteAddressBuffer(_8908).Load<uint>((_8912 + 1u) * 4 + 0), heap_ByteAddressBuffer(_8908).Load<uint>((_8912 + 2u) * 4 + 0)));
                        uint _8928 = min((_8907 + 224u), 2147483584u) >> 2u;
                        float3 _8938 = asfloat(uint3(heap_ByteAddressBuffer(_8908).Load<uint>(_8928 * 4 + 0), heap_ByteAddressBuffer(_8908).Load<uint>((_8928 + 1u) * 4 + 0), heap_ByteAddressBuffer(_8908).Load<uint>((_8928 + 2u) * 4 + 0)));
                        float _8942 = asfloat(_8823 ? _8816 : _8800);
                        precise float _8943 = _8942 * ((_8877 == 0.5f) ? 0.0f : sin(_8875));
                        precise float _8944 = _8942 * ((_8877 == 0.25f) ? 0.0f : cos(_8875));
                        precise float _8945 = _8791 * _8943;
                        precise float _8946 = _8791 * _8944;
                        precise float _8947 = _8945 * _8945;
                        precise float _8948 = _8946 * _8946;
                        precise float _8949 = _8948 + _8947;
                        precise float _8950 = _8938.x * _8945;
                        precise float _8951 = 1.0f - _8949;
                        precise float _8952 = _8922.x * _8946;
                        precise float _8953 = _8952 + _8950;
                        float _8954 = sqrt(_8951);
                        precise float _8955 = _8938.y * _8945;
                        precise float _8956 = _8938.z * _8945;
                        precise float _8957 = _8922.y * _8946;
                        precise float _8958 = _8957 + _8955;
                        precise float _8959 = _8922.z * _8946;
                        precise float _8960 = _8959 + _8956;
                        precise float _8961 = _1807 * _8954;
                        precise float _8962 = _8961 + _8953;
                        uint _8963 = asuint(_8962);
                        precise float _8964 = _8954 * _1811;
                        precise float _8965 = _8964 + _8958;
                        uint _8966 = asuint(_8965);
                        precise float _8967 = 255.0f * heap_Texture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((_1664 >> 2u) * 4 + 0))), NULL_SLOT)).Load(int3(uint2(_500, _501), 0u)).w;
                        precise float _8970 = _1818 * _8954;
                        precise float _8971 = _8970 + _8960;
                        uint _8972 = asuint(_8971);
                        uint _8975 = 31u & uint(_8967);
                        bool _8976 = 0u != _8975;
                        bool _8977 = !_8976;
                        uint _9160;
                        if (_223 ? _8977 : (_8074 ? _8977 : true))
                        {
                            _9160 = 0u;
                        }
                        else
                        {
                            bool _8980 = 1u != _8975;
                            bool _8981 = !_8980;
                            uint _36342;
                            if (_223 ? _8981 : (_8074 ? _8981 : true))
                            {
                                _36342 = 1u;
                            }
                            else
                            {
                                bool _8984 = 2u != _8975;
                                bool _8985 = !_8984;
                                uint _36341;
                                if (_223 ? _8985 : (_8074 ? _8985 : true))
                                {
                                    _36341 = 4u;
                                }
                                else
                                {
                                    bool _8988 = 3u != _8975;
                                    bool _8989 = !_8988;
                                    uint _36340;
                                    if (_223 ? _8989 : (_8074 ? _8989 : true))
                                    {
                                        _36340 = 2u;
                                    }
                                    else
                                    {
                                        bool _8992 = 4u != _8975;
                                        bool _8993 = !_8992;
                                        uint _36339;
                                        if (_223 ? _8993 : (_8074 ? _8993 : true))
                                        {
                                            _36339 = 64u;
                                        }
                                        else
                                        {
                                            bool _8996 = 5u != _8975;
                                            bool _8997 = !_8996;
                                            uint _36338;
                                            if (_223 ? _8997 : (_8074 ? _8997 : true))
                                            {
                                                _36338 = 16u;
                                            }
                                            else
                                            {
                                                bool _9000 = 6u != _8975;
                                                bool _9001 = !_9000;
                                                uint _36337;
                                                if (_223 ? _9001 : (_8074 ? _9001 : true))
                                                {
                                                    _36337 = 128u;
                                                }
                                                else
                                                {
                                                    bool _9004 = 7u != _8975;
                                                    bool _9005 = !_9004;
                                                    uint _36336;
                                                    if (_223 ? _9005 : (_8074 ? _9005 : true))
                                                    {
                                                        _36336 = 8u;
                                                    }
                                                    else
                                                    {
                                                        bool _9008 = 8u != _8975;
                                                        bool _9009 = !_9008;
                                                        uint _36335;
                                                        if (_223 ? _9009 : (_8074 ? _9009 : true))
                                                        {
                                                            _36335 = 4096u;
                                                        }
                                                        else
                                                        {
                                                            bool _9012 = 9u != _8975;
                                                            bool _9013 = !_9012;
                                                            uint _36334;
                                                            if (_223 ? _9013 : (_8074 ? _9013 : true))
                                                            {
                                                                _36334 = 512u;
                                                            }
                                                            else
                                                            {
                                                                bool _9016 = 10u != _8975;
                                                                bool _9017 = !_9016;
                                                                uint _36333;
                                                                if (_223 ? _9017 : (_8074 ? _9017 : true))
                                                                {
                                                                    _36333 = 16384u;
                                                                }
                                                                else
                                                                {
                                                                    bool _9020 = 11u != _8975;
                                                                    bool _9021 = !_9020;
                                                                    uint _36332;
                                                                    if (_223 ? _9021 : (_8074 ? _9021 : true))
                                                                    {
                                                                        _36332 = 32768u;
                                                                    }
                                                                    else
                                                                    {
                                                                        bool _9024 = 12u != _8975;
                                                                        bool _9025 = !_9024;
                                                                        uint _36331;
                                                                        if (_223 ? _9025 : (_8074 ? _9025 : true))
                                                                        {
                                                                            _36331 = 98304u;
                                                                        }
                                                                        else
                                                                        {
                                                                            bool _9028 = 28u != _8975;
                                                                            bool _9029 = !_9028;
                                                                            uint _36330;
                                                                            if (_223 ? _9029 : (_8074 ? _9029 : true))
                                                                            {
                                                                                _36330 = 262144u;
                                                                            }
                                                                            else
                                                                            {
                                                                                bool _9032 = 29u != _8975;
                                                                                bool _9033 = !_9032;
                                                                                uint _36329;
                                                                                if (_223 ? _9033 : (_8074 ? _9033 : true))
                                                                                {
                                                                                    _36329 = 8224u;
                                                                                }
                                                                                else
                                                                                {
                                                                                    bool _9036 = 13u != _8975;
                                                                                    bool _9037 = !_9036;
                                                                                    uint _36328;
                                                                                    if (_223 ? _9037 : (_8074 ? _9037 : true))
                                                                                    {
                                                                                        _36328 = 5u;
                                                                                    }
                                                                                    else
                                                                                    {
                                                                                        bool _9040 = 14u != _8975;
                                                                                        bool _9041 = !_9040;
                                                                                        uint _36327;
                                                                                        if (_223 ? _9041 : (_8074 ? _9041 : true))
                                                                                        {
                                                                                            _36327 = 32769u;
                                                                                        }
                                                                                        else
                                                                                        {
                                                                                            bool _9044 = 15u != _8975;
                                                                                            bool _9045 = !_9044;
                                                                                            uint _36326;
                                                                                            if (_223 ? _9045 : (_8074 ? _9045 : true))
                                                                                            {
                                                                                                _36326 = 98305u;
                                                                                            }
                                                                                            else
                                                                                            {
                                                                                                bool _9048 = 16u != _8975;
                                                                                                bool _9049 = !_9048;
                                                                                                uint _36325;
                                                                                                if (_223 ? _9049 : (_8074 ? _9049 : true))
                                                                                                {
                                                                                                    _36325 = 3u;
                                                                                                }
                                                                                                else
                                                                                                {
                                                                                                    bool _9052 = 17u != _8975;
                                                                                                    bool _9053 = !_9052;
                                                                                                    uint _36324;
                                                                                                    if (_223 ? _9053 : (_8074 ? _9053 : true))
                                                                                                    {
                                                                                                        _36324 = 4097u;
                                                                                                    }
                                                                                                    else
                                                                                                    {
                                                                                                        bool _9056 = 18u != _8975;
                                                                                                        bool _9057 = !_9056;
                                                                                                        uint _36323;
                                                                                                        if (_223 ? _9057 : (_8074 ? _9057 : true))
                                                                                                        {
                                                                                                            _36323 = 12u;
                                                                                                        }
                                                                                                        else
                                                                                                        {
                                                                                                            bool _9060 = 19u != _8975;
                                                                                                            bool _9061 = !_9060;
                                                                                                            uint _36322;
                                                                                                            if (_223 ? _9061 : (_8074 ? _9061 : true))
                                                                                                            {
                                                                                                                _36322 = 44u;
                                                                                                            }
                                                                                                            else
                                                                                                            {
                                                                                                                bool _9064 = 20u != _8975;
                                                                                                                bool _9065 = !_9064;
                                                                                                                uint _36321;
                                                                                                                if (_223 ? _9065 : (_8074 ? _9065 : true))
                                                                                                                {
                                                                                                                    _36321 = 10u;
                                                                                                                }
                                                                                                                else
                                                                                                                {
                                                                                                                    bool _9068 = 21u != _8975;
                                                                                                                    bool _9069 = !_9068;
                                                                                                                    uint _36320;
                                                                                                                    if (_223 ? _9069 : (_8074 ? _9069 : true))
                                                                                                                    {
                                                                                                                        _36320 = 1058u;
                                                                                                                    }
                                                                                                                    else
                                                                                                                    {
                                                                                                                        bool _9072 = 22u != _8975;
                                                                                                                        bool _9073 = !_9072;
                                                                                                                        uint _36319;
                                                                                                                        if (_223 ? _9073 : (_8074 ? _9073 : true))
                                                                                                                        {
                                                                                                                            _36319 = 1570u;
                                                                                                                        }
                                                                                                                        else
                                                                                                                        {
                                                                                                                            bool _9076 = 23u != _8975;
                                                                                                                            bool _9077 = !_9076;
                                                                                                                            uint _36318;
                                                                                                                            if (_223 ? _9077 : (_8074 ? _9077 : true))
                                                                                                                            {
                                                                                                                                _36318 = 576u;
                                                                                                                            }
                                                                                                                            else
                                                                                                                            {
                                                                                                                                bool _9080 = 24u != _8975;
                                                                                                                                uint _9083 = (_223 ? _9080 : (_8074 && _9080)) ? 33280u : 32832u;
                                                                                                                                bool _9084 = 25u != _8975;
                                                                                                                                bool _9086 = _9080 && _9084;
                                                                                                                                bool _9088 = _223 ? _9086 : (_8074 && _9086);
                                                                                                                                bool _9117 = _8082 ? false : (_8976 && (_8980 && (_8984 && (_8988 && (_8992 && (_8996 && (_9000 && (_9004 && (_9008 && (_9012 && (_9016 && (_9020 && (_9024 && (_9028 && (_9032 && (_9036 && (_9040 && (_9044 && (_9048 && (_9052 && (_9056 && (_9060 && (_9064 && (_9068 && (_9072 && (_9076 && (_9080 && (_9084 && (27u == _8975)))))))))))))))))))))))))))));
                                                                                                                                bool _9153 = _8082 ? false : (_8976 && (_8980 && (_8984 && (_8988 && (_8992 && (_8996 && (_9000 && (_9004 && (_9008 && (_9012 && (_9016 && (_9020 && (_9024 && (_9028 && (_9032 && (_9036 && (_9040 && (_9044 && (_9048 && (_9052 && (_9056 && (_9060 && (_9064 && (_9068 && (_9072 && (_9076 && (_9080 && (_9084 && (26u != _8975)))))))))))))))))))))))))))));
                                                                                                                                _36318 = _9088 ? ((_223 ? (_7991 ? false : _9153) : (_7991 ? false : (_8074 && _9153))) ? (_9088 ? ((_223 ? (_7991 ? false : _9117) : (_7991 ? false : (_8074 && _9117))) ? 135184u : 0u) : _9083) : 135168u) : _9083;
                                                                                                                            }
                                                                                                                            _36319 = _36318;
                                                                                                                        }
                                                                                                                        _36320 = _36319;
                                                                                                                    }
                                                                                                                    _36321 = _36320;
                                                                                                                }
                                                                                                                _36322 = _36321;
                                                                                                            }
                                                                                                            _36323 = _36322;
                                                                                                        }
                                                                                                        _36324 = _36323;
                                                                                                    }
                                                                                                    _36325 = _36324;
                                                                                                }
                                                                                                _36326 = _36325;
                                                                                            }
                                                                                            _36327 = _36326;
                                                                                        }
                                                                                        _36328 = _36327;
                                                                                    }
                                                                                    _36329 = _36328;
                                                                                }
                                                                                _36330 = _36329;
                                                                            }
                                                                            _36331 = _36330;
                                                                        }
                                                                        _36332 = _36331;
                                                                    }
                                                                    _36333 = _36332;
                                                                }
                                                                _36334 = _36333;
                                                            }
                                                            _36335 = _36334;
                                                        }
                                                        _36336 = _36335;
                                                    }
                                                    _36337 = _36336;
                                                }
                                                _36338 = _36337;
                                            }
                                            _36339 = _36338;
                                        }
                                        _36340 = _36339;
                                    }
                                    _36341 = _36340;
                                }
                                _36342 = _36341;
                            }
                            _9160 = _36342;
                        }
                        precise float _9161 = _8192 + (-1.0f);
                        float _9162 = float(int(_500));
                        precise float _9163 = asfloat(heap_ByteAddressBuffer(_8109).Load<uint>((min(((_8193 < _8118) ? 72u : _8193), 2147483584u) >> 2u) * 4 + 0)) + (-1.0f);
                        float _9164 = float(int(_501));
                        uint _9170 = min(asuint(asfloat(table_lists.Load<uint>((_1677 >> 2u) * 4 + 0))), NULL_SLOT);
                        uint _9183 = uint(int(_9163));
                        uint _9184 = WaveReadLaneFirst(uint(int(_9161)));
                        bool _9185 = _8082 ? false : (_9162 == _9161);
                        uint _9190 = (_223 ? (_7991 ? false : _9185) : (_7991 ? false : (_8074 && _9185))) ? 4294967295u : 1u;
                        uint _9193 = (int(_501) < int(0u)) ? _501 : 0u;
                        uint _9195 = (int(_501) > int(0u)) ? _501 : 0u;
                        uint _9197 = (int(_9195) < int(_9183)) ? _9195 : _9183;
                        precise float _9201 = _8299 - asfloat(2147483647u & asuint(heap_Texture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((_1677 >> 2u) * 4 + 0))), NULL_SLOT)).Load(int3(uint2(_500, _501), 0u)).x));
                        uint _9203 = (int(_500) < int(0u)) ? _500 : 0u;
                        uint _9205 = (int(_500) > int(0u)) ? _500 : 0u;
                        uint _9207 = (int(_9205) < int(_9184)) ? _9205 : _9184;
                        uint _9210 = _9190 + _500;
                        bool _9211 = _8082 ? false : (_9164 == _9163);
                        uint _9216 = (_223 ? (_7991 ? false : _9211) : (_7991 ? false : (_8074 && _9211))) ? 4294967295u : 1u;
                        precise float _9217 = 0.5f + _9164;
                        precise float _9218 = 0.5f + _9162;
                        precise float _9219 = 1.0f / _9201;
                        uint _9221 = (int(_9210) < int(0u)) ? _9210 : 0u;
                        uint _9223 = (int(_9210) > int(0u)) ? _9210 : 0u;
                        uint _9225 = (int(_9223) < int(_9184)) ? _9223 : _9184;
                        uint _9228 = _9216 + _501;
                        precise float _9229 = _8216 * _9217;
                        float _9230 = float(int(_9216));
                        precise float _9231 = _8208 * _9218;
                        float _9232 = float(int(_9190));
                        uint _9234 = (int(_9228) < int(0u)) ? _9228 : 0u;
                        uint _9236 = (int(_9228) > int(0u)) ? _9228 : 0u;
                        uint _9238 = (int(_9236) < int(_9183)) ? _9236 : _9183;
                        precise float _9244 = _9229 * (-2.0f);
                        precise float _9245 = _9244 + 1.0f;
                        precise float _9246 = _9230 + _9230;
                        precise float _9247 = _9231 * 2.0f;
                        precise float _9248 = _9247 + (-1.0f);
                        float4 _9252 = heap_Texture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((_1960 >> 2u) * 4 + 0))), NULL_SLOT)).Load(int3(uint2(_500, _501), 0u));
                        uint _9262 = asuint(asfloat(table_lists.Load<uint>((_137 >> 2u) * 4 + 0)));
                        uint _9263 = min(_9262, NULL_SLOT);
                        uint _9272 = asuint(asfloat(view_shifts.Load<uint>((min((min(_9262, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                        uint _9273 = 8u + _9272;
                        float _9280 = asfloat(heap_ByteAddressBuffer(_9263).Load<uint>((min(((_9273 < _9272) ? 8u : _9273), 2147483584u) >> 2u) * 4 + 0));
                        uint _9281 = 16u + _9272;
                        float _9288 = asfloat(heap_ByteAddressBuffer(_9263).Load<uint>((min(((_9281 < _9272) ? 16u : _9281), 2147483584u) >> 2u) * 4 + 0));
                        uint _9289 = 20u + _9272;
                        float _9296 = asfloat(heap_ByteAddressBuffer(_9263).Load<uint>((min(((_9289 < _9272) ? 20u : _9289), 2147483584u) >> 2u) * 4 + 0));
                        uint _9297 = 24u + _9272;
                        float _9304 = asfloat(heap_ByteAddressBuffer(_9263).Load<uint>((min(((_9297 < _9272) ? 24u : _9297), 2147483584u) >> 2u) * 4 + 0));
                        uint _9305 = 28u + _9272;
                        float _9312 = asfloat(heap_ByteAddressBuffer(_9263).Load<uint>((min(((_9305 < _9272) ? 28u : _9305), 2147483584u) >> 2u) * 4 + 0));
                        uint _9313 = 32u + _9272;
                        float _9320 = asfloat(heap_ByteAddressBuffer(_9263).Load<uint>((min(((_9313 < _9272) ? 32u : _9313), 2147483584u) >> 2u) * 4 + 0));
                        uint _9321 = 36u + _9272;
                        float _9328 = asfloat(heap_ByteAddressBuffer(_9263).Load<uint>((min(((_9321 < _9272) ? 36u : _9321), 2147483584u) >> 2u) * 4 + 0));
                        precise float _9329 = 0.0f * _8216;
                        precise float _9330 = _9329 + _9245;
                        precise float _9331 = _9232 + _9232;
                        precise float _9332 = (-0.0f) - _9246;
                        precise float _9333 = _8216 * _9332;
                        precise float _9334 = _9333 + _9245;
                        precise float _9335 = _8208 * _9331;
                        precise float _9336 = _9335 + _9248;
                        precise float _9337 = (-0.0f) - _8208;
                        precise float _9338 = 0.0f * _9337;
                        precise float _9339 = _9338 + _9248;
                        precise float _9340 = _9280 * _9219;
                        precise float _9341 = _9296 * _9330;
                        precise float _9342 = _9320 * _9330;
                        precise float _9343 = _8173 * _9330;
                        precise float _9344 = _8397 * _9340;
                        precise float _9345 = _9344 + 0.0f;
                        precise float _9346 = _8398 * _9340;
                        precise float _9347 = _9346 + 0.0f;
                        precise float _9348 = _8399 * _9340;
                        precise float _9349 = _9348 + 0.0f;
                        precise float _9350 = _9296 * _9334;
                        precise float _9351 = _8165 * _9336;
                        precise float _9352 = _9351 + _9343;
                        precise float _9353 = _9288 * _9336;
                        precise float _9354 = _9353 + _9341;
                        precise float _9355 = _9312 * _9336;
                        precise float _9356 = _9355 + _9342;
                        precise float _9357 = _9320 * _9334;
                        precise float _9358 = _8173 * _9334;
                        precise float _9359 = _9288 * _9339;
                        precise float _9360 = _9359 + _9350;
                        precise float _9361 = _8181 + _9352;
                        precise float _9362 = _9304 + _9354;
                        precise float _9363 = _9312 * _9339;
                        precise float _9364 = _9363 + _9357;
                        precise float _9365 = _8165 * _9339;
                        precise float _9366 = _9365 + _9358;
                        precise float _9367 = _9304 + _9360;
                        precise float _9368 = _9328 + _9356;
                        precise float _9369 = _8181 + _9366;
                        precise float _9371 = _8299 - abs(heap_Texture2D_float4(_9170).Load(int3(uint2((int(_9221) > int(_9225)) ? _9221 : _9225, (int(_9193) > int(_9197)) ? _9193 : _9197), 0u)).x);
                        precise float _9373 = _8299 - abs(heap_Texture2D_float4(_9170).Load(int3(uint2((int(_9203) > int(_9207)) ? _9203 : _9207, (int(_9234) > int(_9238)) ? _9234 : _9238), 0u)).x);
                        precise float _9374 = 255.0f * _9252.x;
                        precise float _9375 = 255.0f * _9252.y;
                        precise float _9376 = 1.0f / _9371;
                        precise float _9377 = 255.0f * _9252.z;
                        precise float _9380 = 1.0f / _9373;
                        uint _9383 = (uint(_9375) << 8u) | uint(_9374);
                        precise float _9384 = _9280 * _9376;
                        precise float _9385 = _9328 + _9364;
                        precise float _9388 = _9280 * _9380;
                        precise float _9390 = (-0.0f) - _9349;
                        precise float _9391 = _9384 * _9361;
                        precise float _9392 = _9391 + _9390;
                        precise float _9395 = (-0.0f) - _9345;
                        precise float _9396 = _9388 * _9367;
                        precise float _9397 = _9396 + _9395;
                        precise float _9398 = _9384 * _9362;
                        precise float _9399 = _9398 + _9395;
                        precise float _9401 = (-0.0f) - _9347;
                        precise float _9402 = _9384 * _9368;
                        precise float _9403 = _9402 + _9401;
                        precise float _9404 = _9388 * _9369;
                        precise float _9405 = _9404 + _9390;
                        precise float _9406 = _9392 * _9397;
                        precise float _9407 = _9388 * _9385;
                        precise float _9408 = _9407 + _9401;
                        precise float _9410 = 0.00024420025874860584735870361328125f * float(4095u & _9383);
                        precise float _9411 = _9403 * _9405;
                        precise float _9412 = (-0.0f) - _9406;
                        precise float _9413 = _9399 * _9405;
                        precise float _9414 = _9413 + _9412;
                        precise float _9415 = _9399 * _9408;
                        precise float _9416 = 0.00024420025874860584735870361328125f * float((((uint(_9377) << 16u) | _9383) >> 12u) & 4095u);
                        precise float _9417 = _9410 * 2.0f;
                        precise float _9418 = _9417 + (-1.0f);
                        precise float _9419 = (-0.0f) - _9411;
                        precise float _9420 = _9392 * _9408;
                        precise float _9421 = _9420 + _9419;
                        precise float _9422 = _9414 * _9414;
                        precise float _9423 = (-0.0f) - _9415;
                        precise float _9424 = _9403 * _9397;
                        precise float _9425 = _9424 + _9423;
                        precise float _9426 = _9416 * 2.0f;
                        precise float _9427 = _9426 + (-1.0f);
                        precise float _9429 = 1.0f - abs(_9418);
                        precise float _9430 = _9421 * _9421;
                        precise float _9431 = _9430 + _9422;
                        precise float _9434 = _9429 - abs(_9427);
                        precise float _9436 = _9425 * _9425;
                        precise float _9437 = _9436 + _9431;
                        float _9438 = rsqrt(_9437);
                        precise float _9439 = (-0.0f) - _9434;
                        float _9445 = clamp(((asuint(_9439) & 2147483647u) == 0u) ? _9439 : max(_9439, _9439), 0.0f, 1.0f);
                        bool _9446 = _8082 ? false : (0.0f <= _9427);
                        precise float _9451 = (-0.0f) - _9445;
                        precise float _9454 = _9438 * _9414;
                        precise float _9455 = _9427 + ((_223 ? (_7991 ? false : _9446) : (_7991 ? false : (_8074 && _9446))) ? _9451 : _9445);
                        bool _9456 = _8082 ? false : (_9190 != _9216);
                        precise float _9463 = _9438 * _9421;
                        precise float _9464 = _9438 * _9425;
                        precise float _9465 = 1.0f - _9252.w;
                        uint _9466 = asuint(_9465);
                        float _9467 = asfloat((_223 ? (_7991 ? false : _9456) : (_7991 ? false : (_8074 && _9456))) ? 3212836864u : 1065353216u);
                        precise float _9468 = _9467 * _9454;
                        bool _9469 = _8082 ? false : (0.0f <= _9418);
                        precise float _9475 = _9467 * _9464;
                        precise float _9476 = _9418 + ((_223 ? (_7991 ? false : _9469) : (_7991 ? false : (_8074 && _9469))) ? _9451 : _9445);
                        precise float _9477 = _9455 * _9455;
                        precise float _9478 = _9467 * _9463;
                        precise float _9479 = _9468 * _9468;
                        precise float _9480 = _9476 * _9476;
                        precise float _9481 = _9480 + _9477;
                        precise float _9482 = _9478 * _9478;
                        precise float _9483 = _9482 + _9479;
                        precise float _9484 = _9434 * _9434;
                        precise float _9485 = _9484 + _9481;
                        precise float _9486 = _9475 * _9475;
                        precise float _9487 = _9486 + _9483;
                        float _9488 = rsqrt(_9485);
                        float _9489 = rsqrt(_9487);
                        precise float _9490 = _9476 * _9488;
                        uint _9491 = asuint(_9490);
                        precise float _9492 = _9455 * _9488;
                        uint _9493 = asuint(_9492);
                        precise float _9494 = _9434 * _9488;
                        uint _9495 = asuint(_9494);
                        precise float _9496 = _9489 * _9468;
                        precise float _9497 = _9489 * _9478;
                        precise float _9498 = _9489 * _9475;
                        bool _9500 = 0u == (128u & _9160);
                        bool _9501 = !_9500;
                        uint _10390;
                        uint _10391;
                        uint _10392;
                        uint _10393;
                        uint _10394;
                        uint _10395;
                        if (_223 ? _9501 : (_8074 ? _9501 : true))
                        {
                            _10390 = _9160;
                            _10391 = _8894;
                            _10392 = 0u;
                            _10393 = _8422;
                            _10394 = _8420;
                            _10395 = _8418;
                        }
                        else
                        {
                            uint _9516 = 9216u & _9160;
                            float4 _9517 = heap_Texture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((min((((_161 + 1856u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0))), NULL_SLOT)).Load(int3(uint2(_500, _501), 0u));
                            float _9519 = _9517.x;
                            uint _9520 = asuint(_9519);
                            float _9522 = _9517.z;
                            float _9524 = _9517.w;
                            uint _9525 = asuint(_9524);
                            bool _9526 = 0u == _9516;
                            bool _9527 = !_9526;
                            uint _9775;
                            uint _9776;
                            uint _9777;
                            uint _9778;
                            uint _9779;
                            if (_223 ? _9527 : (_8074 ? _9527 : true))
                            {
                                _9775 = _9160;
                                _9776 = asuint(_8887.y);
                                _9777 = asuint(_8887.z);
                                _9778 = _8224;
                                _9779 = _9516;
                            }
                            else
                            {
                                uint _9530 = 5u & _9160;
                                bool _9531 = 5u != _9530;
                                bool _9532 = !_9531;
                                uint _36298;
                                uint _36300;
                                uint _36302;
                                uint _36304;
                                uint _36306;
                                if (_223 ? _9532 : (_8074 ? _9532 : true))
                                {
                                    _36298 = _9160;
                                    _36300 = 0u;
                                    _36302 = _9530;
                                    _36304 = _8224;
                                    _36306 = 0u;
                                }
                                else
                                {
                                    uint _9536 = 3u & _9160;
                                    uint _9537 = 4097u & _9160;
                                    bool _9538 = 32769u != (32769u & _9160);
                                    bool _9539 = 3u != _9536;
                                    bool _9540 = 4097u != _9537;
                                    bool _9543 = _9538 ? (_9539 ? (!_9540) : true) : true;
                                    uint _36297;
                                    uint _36299;
                                    uint _36301;
                                    uint _36303;
                                    uint _36305;
                                    if (_223 ? _9543 : (_8074 ? _9543 : true))
                                    {
                                        _36297 = _9160;
                                        _36299 = 0u;
                                        _36301 = _9536;
                                        _36303 = _9537;
                                        _36305 = 0u;
                                    }
                                    else
                                    {
                                        bool _9547 = 12u == (12u & _9160);
                                        bool _9548 = !_9547;
                                        uint _9634;
                                        uint _9635;
                                        if (_223 ? _9548 : (_8074 ? _9548 : true))
                                        {
                                            _9634 = _9536;
                                            _9635 = 0u;
                                        }
                                        else
                                        {
                                            bool _9554 = !(1u == (1u & (_9160 >> 5u)));
                                            uint _9618;
                                            if (_223 ? _9554 : (_8074 ? _9554 : true))
                                            {
                                                _9618 = 0u;
                                            }
                                            else
                                            {
                                                precise float _9557 = 255.0f * _9522;
                                                precise float _9558 = 255.0f * _9524;
                                                bool _9563 = 32767u < ((uint(_9558) << 8u) + uint(_9557));
                                                bool _9564 = !_9563;
                                                uint _9591;
                                                if (_223 ? _9564 : (_8074 ? _9564 : true))
                                                {
                                                    _9591 = 0u;
                                                }
                                                else
                                                {
                                                    uint _9571 = asuint(asfloat(table_lists.Load<uint>((_934 >> 2u) * 4 + 0)));
                                                    uint _9572 = min(_9571, NULL_SLOT);
                                                    uint _9581 = asuint(asfloat(view_shifts.Load<uint>((min((min(_9571, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                                                    uint _9582 = 1504u + _9581;
                                                    _9591 = asuint(asfloat(heap_ByteAddressBuffer(_9572).Load<uint>((min(((_9582 < _9581) ? 1504u : _9582), 2147483584u) >> 2u) * 4 + 0)));
                                                }
                                                uint _36317;
                                                if (_223 ? _9563 : (_8074 ? _9563 : true))
                                                {
                                                    _36317 = _9591;
                                                }
                                                else
                                                {
                                                    uint _9598 = asuint(asfloat(table_lists.Load<uint>((_934 >> 2u) * 4 + 0)));
                                                    uint _9599 = min(_9598, NULL_SLOT);
                                                    uint _9608 = asuint(asfloat(view_shifts.Load<uint>((min((min(_9598, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                                                    uint _9609 = 1508u + _9608;
                                                    _36317 = asuint(asfloat(heap_ByteAddressBuffer(_9599).Load<uint>((min(((_9609 < _9608) ? 1508u : _9609), 2147483584u) >> 2u) * 4 + 0)));
                                                }
                                                _9618 = _36317;
                                            }
                                            bool _9628 = _8082 ? false : (_9500 && (_9526 && (_9531 && (_9538 && (_9539 && (_9540 && (_9547 && (0.0f < _8893))))))));
                                            _9634 = (_223 ? (_7991 ? false : _9628) : (_7991 ? false : (_8074 && _9628))) ? (16u | _9160) : _9160;
                                            _9635 = _9618;
                                        }
                                        uint _9766;
                                        uint _9767;
                                        uint _9768;
                                        uint _9769;
                                        if (_223 ? _9547 : (_8074 ? _9547 : true))
                                        {
                                            _9766 = _9634;
                                            _9767 = _9537;
                                            _9768 = _8894;
                                            _9769 = _9635;
                                        }
                                        else
                                        {
                                            uint _9638 = 10u & _9160;
                                            bool _9639 = 10u == _9638;
                                            bool _9641 = _223 ? _9639 : (_8074 && _9639);
                                            uint _9642 = 16u | _9160;
                                            bool _9644 = 0.0f < _8893;
                                            bool _9653 = _8082 ? false : (_9500 && (_9526 && (_9531 && (_9538 && (_9539 && (_9540 && (_9547 ? false : (_9639 && _9644))))))));
                                            uint _36307;
                                            uint _36308;
                                            uint _36309;
                                            if (_223 ? _9639 : (_8074 ? _9639 : true))
                                            {
                                                _36307 = _9641 ? ((_223 ? (_7991 ? false : _9653) : (_7991 ? false : (_8074 && _9653))) ? (_9641 ? _9642 : _9638) : _9160) : _9634;
                                                _36308 = _9537;
                                                _36309 = _8894;
                                            }
                                            else
                                            {
                                                uint _9662 = 32832u & _9160;
                                                bool _9663 = 32832u != _9662;
                                                bool _9664 = !_9663;
                                                uint _9760;
                                                uint _9761;
                                                uint _9762;
                                                if (_223 ? _9664 : (_8074 ? _9664 : true))
                                                {
                                                    _9760 = _9160;
                                                    _9761 = 0u;
                                                    _9762 = _9537;
                                                }
                                                else
                                                {
                                                    uint _9667 = 4096u & _9160;
                                                    bool _9668 = 0u == _9667;
                                                    bool _9669 = !_9668;
                                                    uint _9732;
                                                    uint _9733;
                                                    uint _9734;
                                                    if (_223 ? _9669 : (_8074 ? _9669 : true))
                                                    {
                                                        _9732 = _9667;
                                                        _9733 = _9662;
                                                        _9734 = _9537;
                                                    }
                                                    else
                                                    {
                                                        uint _9672 = 16u & _9160;
                                                        bool _9673 = 0u == _9672;
                                                        bool _9674 = !_9673;
                                                        uint _9705;
                                                        uint _9706;
                                                        uint _9707;
                                                        if (_223 ? _9674 : (_8074 ? _9674 : true))
                                                        {
                                                            _9705 = _9672;
                                                            _9706 = _9662;
                                                            _9707 = _9537;
                                                        }
                                                        else
                                                        {
                                                            uint _9677 = 16897u & _9160;
                                                            bool _9678 = 0u == _9677;
                                                            bool _9681 = _223 ? _9678 : (_8074 && _9678);
                                                            bool _9696 = _8082 ? false : (_9500 && (_9526 && (_9531 && (_9538 && (_9539 && (_9540 && (_9547 ? false : (_9639 ? false : (_9663 && (_9668 && (_9673 && (_9678 && ((0u != _9160) && _9644)))))))))))));
                                                            bool _9700 = _223 ? (_7991 ? false : _9696) : (_7991 ? false : (_8074 && _9696));
                                                            _9705 = _9681 ? (_9700 ? _8894 : 0u) : 0u;
                                                            _9706 = _9681 ? (_9700 ? (_9681 ? _9642 : _9160) : _9160) : _9160;
                                                            _9707 = _9677;
                                                        }
                                                        uint _36314;
                                                        uint _36315;
                                                        uint _36316;
                                                        if (_223 ? _9673 : (_8074 ? _9673 : true))
                                                        {
                                                            _36314 = _9705;
                                                            _36315 = _9706;
                                                            _36316 = _9707;
                                                        }
                                                        else
                                                        {
                                                            bool _9710 = 27u == _8975;
                                                            bool _9712 = _223 ? _9710 : (_8074 && _9710);
                                                            precise float _9713 = 255.0f * _8893;
                                                            precise float _9727 = 0.066666670143604278564453125f * asfloat(_9712 ? asuint(float((_9712 ? (((_9712 ? uint(asfloat(_9712 ? asuint(_9713) : _9705)) : _9705) >> 4u) & 15u) : _9705) & 255u)) : _9705);
                                                            _36314 = _9712 ? asuint(_9727) : _8894;
                                                            _36315 = _9160;
                                                            _36316 = _9707;
                                                        }
                                                        _9732 = _36314;
                                                        _9733 = _36315;
                                                        _9734 = _36316;
                                                    }
                                                    uint _36311;
                                                    uint _36312;
                                                    uint _36313;
                                                    if (_223 ? _9668 : (_8074 ? _9668 : true))
                                                    {
                                                        _36311 = _9733;
                                                        _36312 = _9732;
                                                        _36313 = _9734;
                                                    }
                                                    else
                                                    {
                                                        bool _9738 = 131088u == (131088u & _9160);
                                                        bool _9740 = _223 ? _9738 : (_8074 && _9738);
                                                        precise float _9741 = 255.0f * _8893;
                                                        precise float _9755 = 0.066666670143604278564453125f * asfloat(_9740 ? asuint(float((_9740 ? (((_9740 ? uint(asfloat(_9740 ? asuint(_9741) : 0u)) : 0u) >> 4u) & 15u) : 0u) & 255u)) : 0u);
                                                        _36311 = _9160;
                                                        _36312 = _9740 ? asuint(_9755) : 0u;
                                                        _36313 = _9734;
                                                    }
                                                    _9760 = _36311;
                                                    _9761 = _36312;
                                                    _9762 = _36313;
                                                }
                                                _36307 = _9760;
                                                _36308 = _9762;
                                                _36309 = _9761;
                                            }
                                            _9766 = _36307;
                                            _9767 = _36308;
                                            _9768 = _36309;
                                            _9769 = 0u;
                                        }
                                        _36297 = _9766;
                                        _36299 = _9768;
                                        _36301 = _9766;
                                        _36303 = _9767;
                                        _36305 = _9769;
                                    }
                                    _36298 = _36297;
                                    _36300 = _36299;
                                    _36302 = _36301;
                                    _36304 = _36303;
                                    _36306 = _36305;
                                }
                                _9775 = _36298;
                                _9776 = _36300;
                                _9777 = _36302;
                                _9778 = _36304;
                                _9779 = _36306;
                            }
                            uint _36249;
                            uint _36251;
                            uint _36253;
                            uint _36255;
                            uint _36257;
                            uint _36259;
                            if (_223 ? _9526 : (_8074 ? _9526 : true))
                            {
                                _36249 = _9775;
                                _36251 = _9776;
                                _36253 = _9779;
                                _36255 = _8422;
                                _36257 = _8420;
                                _36259 = _8418;
                            }
                            else
                            {
                                precise float _9794 = _8192 * _8095;
                                precise float _9795 = _9794 + _8097;
                                uint _9796 = uint(_9795);
                                uint _9804 = (1u << (_9796 & 31u)) & asuint(heap_Buffer_float4(min(asuint(asfloat(table_lists.Load<uint>((min((((_161 + 160u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0))), NULL_SLOT)).Load(min((_9796 >> 5u), 134217727u)).x);
                                uint _9805 = 8192u & _9775;
                                bool _9806 = 0u != _9804;
                                bool _9807 = 0u == _9805;
                                bool _9808 = !_9807;
                                uint _10261;
                                uint _10262;
                                uint _10263;
                                uint _10264;
                                uint _10265;
                                uint _10266;
                                uint _10267;
                                uint _10268;
                                uint _10269;
                                uint _10270;
                                uint _10271;
                                uint _10272;
                                uint _10273;
                                uint _10274;
                                if (_223 ? _9808 : (_8074 ? _9808 : true))
                                {
                                    _10261 = _9775;
                                    _10262 = _9776;
                                    _10263 = _9778;
                                    _10264 = _9805;
                                    _10265 = asuint(_8095);
                                    _10266 = _9491;
                                    _10267 = _9493;
                                    _10268 = _9779;
                                    _10269 = _9495;
                                    _10270 = _9520;
                                    _10271 = _9525;
                                    _10272 = _8422;
                                    _10273 = _8420;
                                    _10274 = _8418;
                                }
                                else
                                {
                                    bool _9813 = 1u == (1u & (_9775 >> 10u));
                                    bool _9814 = !_9813;
                                    uint _36271;
                                    uint _36273;
                                    uint _36274;
                                    uint _36275;
                                    uint _36276;
                                    uint _36277;
                                    uint _36278;
                                    uint _36279;
                                    uint _36280;
                                    uint _36281;
                                    uint _36282;
                                    uint _36283;
                                    uint _36284;
                                    if (_223 ? _9814 : (_8074 ? _9814 : true))
                                    {
                                        _36271 = _9775;
                                        _36273 = _9778;
                                        _36274 = 0u;
                                        _36275 = 0u;
                                        _36276 = _9491;
                                        _36277 = _9493;
                                        _36278 = 0u;
                                        _36279 = _9495;
                                        _36280 = _9520;
                                        _36281 = _9525;
                                        _36282 = _8422;
                                        _36283 = _8420;
                                        _36284 = _8418;
                                    }
                                    else
                                    {
                                        uint _9821 = asuint(asfloat(table_lists.Load<uint>((_934 >> 2u) * 4 + 0)));
                                        uint _9822 = min(_9821, NULL_SLOT);
                                        uint _9831 = asuint(asfloat(view_shifts.Load<uint>((min((min(_9821, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                                        precise float _9832 = 255.0f * _9517.y;
                                        precise float _9833 = 255.0f * _9519;
                                        precise float _9835 = 255.0f * asfloat(_9778);
                                        uint _9836 = uint(_9832);
                                        uint _9844 = ((_9836 << 8u) & 1792u) | uint(_9833);
                                        uint _9846 = 1500u + _9831;
                                        bool _9859 = _8082 ? false : (_9500 && (_9526 ? false : (_9807 && (_9813 && (0u == (8u & _9836))))));
                                        uint _9864 = (_223 ? (_7991 ? false : _9859) : (_7991 ? false : (_8074 && _9859))) ? asuint(_9522) : 0u;
                                        bool _9865 = 2047u != _9844;
                                        bool _9866 = !_9865;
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
                                        if (_223 ? _9866 : (_8074 ? _9866 : true))
                                        {
                                            _10068 = 0u;
                                            _10069 = 0u;
                                            _10070 = 1065353216u;
                                            _10071 = 1065353216u;
                                            _10072 = 0u;
                                            _10073 = 0u;
                                            _10074 = _8422;
                                            _10075 = _8420;
                                            _10076 = _8418;
                                            _10077 = 0u;
                                            _10078 = 0u;
                                            _10079 = 1065353216u;
                                        }
                                        else
                                        {
                                            uint _9877 = asuint(asfloat(table_lists.Load<uint>((min((((_161 + 480u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                                            uint _9878 = min(_9877, NULL_SLOT);
                                            uint _9887 = asuint(asfloat(view_shifts.Load<uint>((min((min(_9877, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                                            uint _9888 = _9844 * 32u;
                                            uint _9889 = _9888 + _9887;
                                            uint _9893 = min(((_9889 < _9887) ? _9888 : _9889), 2147483584u) >> 2u;
                                            float3 _9903 = asfloat(uint3(heap_ByteAddressBuffer(_9878).Load<uint>(_9893 * 4 + 0), heap_ByteAddressBuffer(_9878).Load<uint>((_9893 + 1u) * 4 + 0), heap_ByteAddressBuffer(_9878).Load<uint>((_9893 + 2u) * 4 + 0)));
                                            float _9904 = _9903.x;
                                            float _9905 = _9903.y;
                                            float _9906 = _9903.z;
                                            uint _9907 = _9888 + 12u;
                                            uint _9908 = _9907 + _9887;
                                            uint _9912 = min(((_9908 < _9887) ? _9907 : _9908), 2147483584u) >> 2u;
                                            float3 _9922 = asfloat(uint3(heap_ByteAddressBuffer(_9878).Load<uint>(_9912 * 4 + 0), heap_ByteAddressBuffer(_9878).Load<uint>((_9912 + 1u) * 4 + 0), heap_ByteAddressBuffer(_9878).Load<uint>((_9912 + 2u) * 4 + 0)));
                                            float _9923 = _9922.x;
                                            uint _9924 = asuint(_9923);
                                            float _9925 = _9922.y;
                                            uint _9926 = asuint(_9925);
                                            float _9927 = _9922.z;
                                            uint _9928 = asuint(_9927);
                                            precise float _9929 = _9905 * _9925;
                                            precise float _9930 = _9904 * _9923;
                                            precise float _9931 = _9930 + _9929;
                                            precise float _9932 = _9906 * _9927;
                                            precise float _9933 = _9932 + _9931;
                                            precise float _9934 = (-0.0f) - _9925;
                                            precise float _9935 = _9934 * _9933;
                                            precise float _9936 = _9935 + _9905;
                                            precise float _9937 = (-0.0f) - _9923;
                                            precise float _9938 = _9937 * _9933;
                                            precise float _9939 = _9938 + _9904;
                                            precise float _9940 = (-0.0f) - _9927;
                                            precise float _9941 = _9940 * _9933;
                                            precise float _9942 = _9941 + _9906;
                                            precise float _9943 = _9936 * _9936;
                                            precise float _9944 = _9939 * _9939;
                                            precise float _9945 = _9944 + _9943;
                                            precise float _9946 = _9942 * _9942;
                                            precise float _9947 = _9946 + _9945;
                                            float _9948 = rsqrt(_9947);
                                            precise float _9949 = _9936 * _9948;
                                            uint _9950 = asuint(_9949);
                                            precise float _9951 = _9942 * _9948;
                                            uint _9952 = asuint(_9951);
                                            precise float _9953 = _9904 * _9927;
                                            precise float _9954 = _9939 * _9948;
                                            uint _9955 = asuint(_9954);
                                            precise float _9956 = _9906 * _9925;
                                            precise float _9957 = (-0.0f) - _9953;
                                            precise float _9958 = _9906 * _9923;
                                            precise float _9959 = _9958 + _9957;
                                            precise float _9960 = (-0.0f) - _9956;
                                            precise float _9961 = _9905 * _9927;
                                            precise float _9962 = _9961 + _9960;
                                            precise float _9963 = _9905 * _9923;
                                            precise float _9964 = _9959 * _9959;
                                            precise float _9965 = (-0.0f) - _9963;
                                            precise float _9966 = _9904 * _9925;
                                            precise float _9967 = _9966 + _9965;
                                            precise float _9968 = _9962 * _9962;
                                            precise float _9969 = _9968 + _9964;
                                            precise float _9970 = _9967 * _9967;
                                            precise float _9971 = _9970 + _9969;
                                            float _9972 = rsqrt(_9971);
                                            precise float _9973 = _9972 * _9962;
                                            uint _9974 = asuint(_9973);
                                            precise float _9975 = _9972 * _9959;
                                            uint _9976 = asuint(_9975);
                                            precise float _9977 = _9972 * _9967;
                                            uint _9978 = asuint(_9977);
                                            bool _9980 = !(1.0f > _9522);
                                            uint _36285;
                                            uint _36286;
                                            uint _36287;
                                            uint _36288;
                                            uint _36289;
                                            uint _36290;
                                            uint _36291;
                                            uint _36292;
                                            uint _36293;
                                            uint _36294;
                                            uint _36295;
                                            uint _36296;
                                            if (_223 ? _9980 : (_8074 ? _9980 : true))
                                            {
                                                _36285 = _9924;
                                                _36286 = _9926;
                                                _36287 = _9928;
                                                _36288 = _9955;
                                                _36289 = _9952;
                                                _36290 = _9950;
                                                _36291 = _8422;
                                                _36292 = _8420;
                                                _36293 = _8418;
                                                _36294 = _9974;
                                                _36295 = _9978;
                                                _36296 = _9976;
                                            }
                                            else
                                            {
                                                precise float _9983 = 1.0f - _9522;
                                                uint _9992 = asuint(asfloat(table_lists.Load<uint>((min((((_161 + 2112u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                                                bool _9994 = (_9992 >> 31u) != 0u;
                                                uint _9998 = min((_9994 ? HEAP_VIEW_SLOT : _9992), NULL_SLOT);
                                                uint _10002 = min(((_9994 ? (_9992 << 4u) : 0u) + 48u), 2147483584u) >> 2u;
                                                float4 _10010 = asfloat(uint4(_186, _186, heap_ByteAddressBuffer(_9998).Load<uint>((_10002 + 2u) * 4 + 0), heap_ByteAddressBuffer(_9998).Load<uint>((_10002 + 3u) * 4 + 0)));
                                                float _10011 = _10010.z;
                                                float _10012 = _10010.w;
                                                precise float _10026 = _10012 * asfloat(_9776);
                                                precise float _10028 = _10012 * asfloat(_9777);
                                                float4 _10031 = heap_Texture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((min((((_161 + 704u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0))), NULL_SLOT)).SampleLevel(_63, float2(_10026, _10028), 0.0f);
                                                precise float _10035 = _10031.y * 2.0f;
                                                precise float _10036 = _10035 + (-1.0f);
                                                precise float _10037 = _10031.x * 2.0f;
                                                precise float _10038 = _10037 + (-1.0f);
                                                precise float _10039 = _10011 * _10036;
                                                precise float _10040 = _10011 * _10038;
                                                precise float _10041 = _9975 * _10039;
                                                precise float _10042 = _9973 * _10039;
                                                precise float _10043 = _9977 * _10039;
                                                precise float _10044 = _9949 * _10040;
                                                precise float _10045 = _10044 + _10041;
                                                precise float _10046 = _9954 * _10040;
                                                precise float _10047 = _10046 + _10042;
                                                precise float _10048 = _9951 * _10040;
                                                precise float _10049 = _10048 + _10043;
                                                precise float _10050 = _9983 * _10045;
                                                precise float _10051 = _10050 + _8419;
                                                precise float _10052 = _9983 * _10047;
                                                precise float _10053 = _10052 + _8421;
                                                precise float _10054 = _9983 * _10049;
                                                precise float _10055 = _10054 + _8417;
                                                precise float _10056 = _10051 * _10051;
                                                precise float _10057 = _10053 * _10053;
                                                precise float _10058 = _10057 + _10056;
                                                precise float _10059 = _10055 * _10055;
                                                precise float _10060 = _10059 + _10058;
                                                float _10061 = rsqrt(_10060);
                                                precise float _10062 = _10061 * _10051;
                                                precise float _10064 = _10061 * _10053;
                                                precise float _10066 = _10061 * _10055;
                                                _36285 = _9924;
                                                _36286 = _9926;
                                                _36287 = _9928;
                                                _36288 = _9955;
                                                _36289 = _9952;
                                                _36290 = _9950;
                                                _36291 = asuint(_10064);
                                                _36292 = asuint(_10062);
                                                _36293 = asuint(_10066);
                                                _36294 = _9974;
                                                _36295 = _9978;
                                                _36296 = _9976;
                                            }
                                            _10068 = _36285;
                                            _10069 = _36286;
                                            _10070 = _36287;
                                            _10071 = _36288;
                                            _10072 = _36289;
                                            _10073 = _36290;
                                            _10074 = _36291;
                                            _10075 = _36292;
                                            _10076 = _36293;
                                            _10077 = _36294;
                                            _10078 = _36295;
                                            _10079 = _36296;
                                        }
                                        float _10080 = asfloat(_10075);
                                        precise float _10081 = _9492 - _10080;
                                        float _10082 = asfloat(_10074);
                                        precise float _10083 = _9490 - _10082;
                                        float _10084 = asfloat(_10076);
                                        precise float _10085 = _9494 - _10084;
                                        float _10086 = asfloat(_9864);
                                        precise float _10088 = _9465 * _10081;
                                        precise float _10089 = _10088 + _10080;
                                        precise float _10090 = _9465 * _10083;
                                        precise float _10091 = _10090 + _10082;
                                        precise float _10092 = _9465 * _10085;
                                        precise float _10093 = _10092 + _10084;
                                        precise float _10095 = _10089 * _10089;
                                        precise float _10096 = _10091 * _10091;
                                        precise float _10097 = _10096 + _10095;
                                        precise float _10098 = _10093 * _10093;
                                        precise float _10099 = _10098 + _10097;
                                        float _10100 = rsqrt(_10099);
                                        precise float _10101 = _10091 * _10100;
                                        precise float _10103 = _10089 * _10100;
                                        precise float _10105 = _10093 * _10100;
                                        bool _10108 = _9865 ? (!(0.01960784383118152618408203125f < _10086)) : true;
                                        uint _10242;
                                        uint _10243;
                                        uint _10244;
                                        uint _10245;
                                        uint _10246;
                                        uint _10247;
                                        if (_223 ? _10108 : (_8074 ? _10108 : true))
                                        {
                                            _10242 = _9864;
                                            _10243 = 1u | _9775;
                                            _10244 = _10071;
                                            _10245 = _8422;
                                            _10246 = _8420;
                                            _10247 = _8418;
                                        }
                                        else
                                        {
                                            precise float _10112 = asfloat(_9777) * 2.0f;
                                            precise float _10113 = _10112 + (-1.0f);
                                            precise float _10115 = asfloat(_9776) * 2.0f;
                                            precise float _10116 = _10115 + (-1.0f);
                                            precise float _10118 = _10113 * asfloat(_10079);
                                            precise float _10119 = _10113 * _10113;
                                            precise float _10121 = _10113 * asfloat(_10077);
                                            precise float _10123 = _10113 * asfloat(_10078);
                                            precise float _10125 = _10116 * asfloat(_10073);
                                            precise float _10126 = _10125 + _10118;
                                            precise float _10127 = _10116 * _10116;
                                            precise float _10128 = _10127 + _10119;
                                            precise float _10130 = _10116 * asfloat(_10071);
                                            precise float _10131 = _10130 + _10121;
                                            precise float _10133 = _10116 * asfloat(_10072);
                                            precise float _10134 = _10133 + _10123;
                                            precise float _10135 = _10126 * _10126;
                                            uint _10145 = asuint(asfloat(table_lists.Load<uint>((min((((_161 + 2112u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                                            bool _10147 = (_10145 >> 31u) != 0u;
                                            uint _10151 = min((_10147 ? HEAP_VIEW_SLOT : _10145), NULL_SLOT);
                                            uint _10155 = min(((_10147 ? (_10145 << 4u) : 0u) + 80u), 2147483584u) >> 2u;
                                            float3 _10165 = asfloat(uint3(heap_ByteAddressBuffer(_10151).Load<uint>(_10155 * 4 + 0), heap_ByteAddressBuffer(_10151).Load<uint>((_10155 + 1u) * 4 + 0), heap_ByteAddressBuffer(_10151).Load<uint>((_10155 + 2u) * 4 + 0)));
                                            float _10167 = _10165.y;
                                            precise float _10169 = _10131 * _10131;
                                            precise float _10170 = _10169 + _10135;
                                            precise float _10171 = _10134 * _10134;
                                            precise float _10172 = _10171 + _10170;
                                            precise float _10174 = sqrt(_10128) * _10165.x;
                                            precise float _10176 = (-0.0f) - rsqrt(_10172);
                                            float _10177 = asfloat(_10069);
                                            precise float _10178 = (-0.0f) - _10177;
                                            precise float _10179 = _10126 * _10176;
                                            precise float _10180 = _10179 + _10178;
                                            float _10181 = asfloat(_10068);
                                            precise float _10182 = (-0.0f) - _10181;
                                            precise float _10183 = _10131 * _10176;
                                            precise float _10184 = _10183 + _10182;
                                            float _10185 = asfloat(_10070);
                                            precise float _10186 = (-0.0f) - _10185;
                                            precise float _10187 = _10134 * _10176;
                                            precise float _10188 = _10187 + _10186;
                                            precise float _10190 = _10167 * _10180;
                                            precise float _10191 = _10190 + _10177;
                                            precise float _10192 = _10167 * _10184;
                                            precise float _10193 = _10192 + _10181;
                                            precise float _10194 = _10167 * _10188;
                                            precise float _10195 = _10194 + _10185;
                                            precise float _10196 = _10177 - _10191;
                                            precise float _10197 = _10181 - _10193;
                                            precise float _10198 = _10165.z * log2(clamp(_10174, 0.0f, 1.0f));
                                            float _10199 = exp2(_10198);
                                            precise float _10200 = _10196 * _10199;
                                            precise float _10201 = _10200 + _10191;
                                            precise float _10202 = _10185 - _10195;
                                            precise float _10203 = _10197 * _10199;
                                            precise float _10204 = _10203 + _10193;
                                            precise float _10206 = _10201 * _10201;
                                            precise float _10207 = _10202 * _10199;
                                            precise float _10208 = _10207 + _10195;
                                            precise float _10209 = _10204 * _10204;
                                            precise float _10210 = _10209 + _10206;
                                            precise float _10211 = _10208 * _10208;
                                            precise float _10212 = _10211 + _10210;
                                            float _10213 = rsqrt(_10212);
                                            precise float _10214 = (-0.0f) - _8419;
                                            precise float _10215 = _10201 * _10213;
                                            precise float _10216 = _10215 + _10214;
                                            precise float _10217 = (-0.0f) - _8421;
                                            precise float _10218 = _10204 * _10213;
                                            precise float _10219 = _10218 + _10217;
                                            precise float _10220 = _10208 * _10213;
                                            precise float _10221 = _10220 + _8439;
                                            precise float _10222 = _10086 * _10216;
                                            precise float _10223 = _10222 + _8419;
                                            precise float _10224 = _10086 * _10219;
                                            precise float _10225 = _10224 + _8421;
                                            precise float _10226 = _10086 * _10221;
                                            precise float _10227 = _10226 + _8417;
                                            precise float _10228 = _10223 * _10223;
                                            precise float _10229 = _10225 * _10225;
                                            precise float _10230 = _10229 + _10228;
                                            precise float _10231 = _10227 * _10227;
                                            precise float _10232 = _10231 + _10230;
                                            float _10233 = rsqrt(_10232);
                                            precise float _10235 = _10233 * _10223;
                                            precise float _10237 = _10233 * _10225;
                                            precise float _10239 = _10233 * _10227;
                                            _10242 = asuint(_10233);
                                            _10243 = 2053u | _9775;
                                            _10244 = asuint(_10204);
                                            _10245 = asuint(_10237);
                                            _10246 = asuint(_10235);
                                            _10247 = asuint(_10239);
                                        }
                                        _36271 = _10243;
                                        _36273 = _10242;
                                        _36274 = (uint(_9835) >> 6u) & 1u;
                                        _36275 = _9466;
                                        _36276 = asuint(_10101);
                                        _36277 = asuint(_10103);
                                        _36278 = asuint(asfloat(heap_ByteAddressBuffer(_9822).Load<uint>((min(((_9846 < _9831) ? 1500u : _9846), 2147483584u) >> 2u) * 4 + 0)));
                                        _36279 = asuint(_10105);
                                        _36280 = _10244;
                                        _36281 = _10073;
                                        _36282 = _10245;
                                        _36283 = _10246;
                                        _36284 = _10247;
                                    }
                                    _10261 = _36271;
                                    _10262 = 0u;
                                    _10263 = _36273;
                                    _10264 = _36274;
                                    _10265 = _36275;
                                    _10266 = _36276;
                                    _10267 = _36277;
                                    _10268 = _36278;
                                    _10269 = _36279;
                                    _10270 = _36280;
                                    _10271 = _36281;
                                    _10272 = _36282;
                                    _10273 = _36283;
                                    _10274 = _36284;
                                }
                                uint _10337;
                                uint _10338;
                                uint _10339;
                                uint _10340;
                                uint _10341;
                                uint _10342;
                                uint _10343;
                                uint _10344;
                                uint _10345;
                                uint _10346;
                                uint _10347;
                                if (_223 ? _9807 : (_8074 ? _9807 : true))
                                {
                                    _10337 = _10261;
                                    _10338 = _10262;
                                    _10339 = _10264;
                                    _10340 = _10265;
                                    _10341 = _10266;
                                    _10342 = _10267;
                                    _10343 = _10268;
                                    _10344 = _10269;
                                    _10345 = _10272;
                                    _10346 = _10273;
                                    _10347 = _10274;
                                }
                                else
                                {
                                    precise float _10278 = 255.0f * asfloat(_10270);
                                    uint _10279 = 16u | _10261;
                                    uint _10280 = uint(_10278);
                                    bool _10283 = _8082 ? false : (_9500 && (_9526 ? false : _9806));
                                    uint _10289 = 127u & _10280;
                                    uint _10291 = (_10280 & 128u) | _9804;
                                    bool _10292 = 0u != _10291;
                                    bool _10294 = _223 ? _10292 : (_8074 && _10292);
                                    precise float _10296 = 255.0f * asfloat(_10263);
                                    uint _10304 = _10294 ? (((_10294 ? uint(asfloat(_10294 ? asuint(_10296) : _10291)) : _10291) >> 6u) & 1u) : 0u;
                                    bool _10305 = !_9806;
                                    uint _36260;
                                    uint _36261;
                                    uint _36262;
                                    uint _36263;
                                    uint _36264;
                                    uint _36265;
                                    uint _36266;
                                    uint _36267;
                                    uint _36268;
                                    uint _36269;
                                    uint _36270;
                                    if (_223 ? _10305 : (_8074 ? _10305 : true))
                                    {
                                        _36260 = _10279;
                                        _36261 = _10271;
                                        _36262 = _10304;
                                        _36263 = 0u;
                                        _36264 = _10266;
                                        _36265 = _10267;
                                        _36266 = _10289;
                                        _36267 = _10269;
                                        _36268 = _8422;
                                        _36269 = _8420;
                                        _36270 = _8418;
                                    }
                                    else
                                    {
                                        precise float _10309 = asfloat(_10267) - _8419;
                                        precise float _10311 = asfloat(_10266) - _8421;
                                        precise float _10313 = asfloat(_10269) - _8417;
                                        float _10314 = asfloat((_223 ? (_7991 ? false : _10283) : (_7991 ? false : (_8074 && _10283))) ? _9466 : 0u);
                                        precise float _10315 = _10309 * _10314;
                                        precise float _10316 = _10315 + _8419;
                                        precise float _10317 = _10311 * _10314;
                                        precise float _10318 = _10317 + _8421;
                                        precise float _10319 = _10313 * _10314;
                                        precise float _10320 = _10319 + _8417;
                                        precise float _10321 = _10316 * _10316;
                                        precise float _10322 = _10318 * _10318;
                                        precise float _10323 = _10322 + _10321;
                                        precise float _10324 = _10320 * _10320;
                                        precise float _10325 = _10324 + _10323;
                                        float _10326 = rsqrt(_10325);
                                        precise float _10327 = _10318 * _10326;
                                        precise float _10329 = _10316 * _10326;
                                        precise float _10331 = _10320 * _10326;
                                        _36260 = _10279;
                                        _36261 = _10271;
                                        _36262 = _10304;
                                        _36263 = _9466;
                                        _36264 = asuint(_10327);
                                        _36265 = asuint(_10329);
                                        _36266 = _10289;
                                        _36267 = asuint(_10331);
                                        _36268 = _8422;
                                        _36269 = _8420;
                                        _36270 = _8418;
                                    }
                                    _10337 = _36260;
                                    _10338 = _36261;
                                    _10339 = _36262;
                                    _10340 = _36263;
                                    _10341 = _36264;
                                    _10342 = _36265;
                                    _10343 = _36266;
                                    _10344 = _36267;
                                    _10345 = _36268;
                                    _10346 = _36269;
                                    _10347 = _36270;
                                }
                                bool _10353 = (0u != _10339) ? (!(0u != ((_10337 & 1024u) | _9804))) : true;
                                uint _36248;
                                uint _36250;
                                uint _36252;
                                uint _36254;
                                uint _36256;
                                uint _36258;
                                if (_223 ? _10353 : (_8074 ? _10353 : true))
                                {
                                    _36248 = _10337;
                                    _36250 = _10338;
                                    _36252 = _10343;
                                    _36254 = _10345;
                                    _36256 = _10346;
                                    _36258 = _10347;
                                }
                                else
                                {
                                    float _10357 = asfloat(_10346);
                                    precise float _10358 = asfloat(_10342) - _10357;
                                    float _10360 = asfloat(_10345);
                                    precise float _10361 = asfloat(_10341) - _10360;
                                    float _10362 = asfloat(_10340);
                                    precise float _10363 = _10358 * _10362;
                                    precise float _10364 = _10363 + _10357;
                                    float _10366 = asfloat(_10347);
                                    precise float _10367 = asfloat(_10344) - _10366;
                                    precise float _10368 = _10361 * _10362;
                                    precise float _10369 = _10368 + _10360;
                                    precise float _10370 = _10364 * _10364;
                                    precise float _10371 = _10367 * _10362;
                                    precise float _10372 = _10371 + _10366;
                                    precise float _10373 = _10369 * _10369;
                                    precise float _10374 = _10373 + _10370;
                                    precise float _10375 = _10372 * _10372;
                                    precise float _10376 = _10375 + _10374;
                                    float _10377 = rsqrt(_10376);
                                    precise float _10378 = _10369 * _10377;
                                    precise float _10380 = _10364 * _10377;
                                    precise float _10382 = _10372 * _10377;
                                    _36248 = _10337;
                                    _36250 = _10338;
                                    _36252 = _10343;
                                    _36254 = asuint(_10378);
                                    _36256 = asuint(_10380);
                                    _36258 = asuint(_10382);
                                }
                                _36249 = _36248;
                                _36251 = _36250;
                                _36253 = _36252;
                                _36255 = _36254;
                                _36257 = _36256;
                                _36259 = _36258;
                            }
                            _10390 = _36249;
                            _10391 = _36251;
                            _10392 = _36253;
                            _10393 = _36255;
                            _10394 = _36257;
                            _10395 = _36259;
                        }
                        precise float _10396 = _8965 * _8419;
                        float _10397 = asfloat(_10391);
                        precise float _10399 = _8962 * _8421;
                        precise float _10400 = _10399 + _10396;
                        precise float _10401 = _8971 * _8417;
                        precise float _10402 = _10401 + _10400;
                        bool _10406 = _8082 ? false : ((0.0f == _10397) ? (!(0.0f >= _10402)) : true);
                        uint _15280;
                        uint _15281;
                        uint _15282;
                        uint _15283;
                        bool _35513;
                        bool _36587;
                        if (countbits(WaveActiveBallot(_223 ? (_7991 ? false : _10406) : (_7991 ? false : (_8074 && _10406))).x) != 0u)
                        {
                            precise float _10416 = _9496 * asfloat(_10394);
                            bool _10418 = 0.0f < _10397;
                            bool _10419 = 5u != _8315;
                            precise float _10421 = _9497 * asfloat(_10393);
                            precise float _10422 = _10421 + _10416;
                            float _10423 = asfloat(2147483647u & asuint(_8392));
                            precise float _10424 = 0.5f * _10423;
                            precise float _10427 = _9498 * asfloat(_10395);
                            precise float _10428 = _10427 + _10422;
                            precise float _10429 = 0.004999999888241291046142578125f * _10424;
                            precise float _10430 = _10429 + 0.0f;
                            precise float _10432 = _10428 * _10428;
                            bool _10435 = _8082 ? false : (_10418 && (_10419 && (0u == (3104u & _10390))));
                            float _10441 = asfloat((_223 ? (_7991 ? false : _10435) : (_7991 ? false : (_8074 && _10435))) ? 1000593162u : 981668463u);
                            precise float _10442 = _8804 * _10441;
                            precise float _10443 = _10442 + _10441;
                            precise float _10444 = (-0.0f) - _10432;
                            precise float _10445 = _10444 * _10432;
                            precise float _10446 = _10445 + 1.0f;
                            uint _10452 = asuint(asfloat(table_lists.Load<uint>((_1743 >> 2u) * 4 + 0)));
                            bool _10454 = (_10452 >> 31u) != 0u;
                            uint _10458 = min((_10454 ? HEAP_VIEW_SLOT : _10452), NULL_SLOT);
                            uint _10462 = min(((_10454 ? (_10452 << 4u) : 0u) + 256u), 2147483584u) >> 2u;
                            float2 _10469 = asfloat(uint2(heap_ByteAddressBuffer(_10458).Load<uint>(_10462 * 4 + 0), heap_ByteAddressBuffer(_10458).Load<uint>((_10462 + 1u) * 4 + 0)));
                            float _10470 = _10469.x;
                            bool _10472 = _8082 ? false : _8365;
                            bool _10476 = _223 ? (_7991 ? false : _10472) : (_7991 ? false : (_8074 && _10472));
                            uint _10477 = _10476 ? 0u : asuint(_10430);
                            precise float _10478 = clamp(_10446, 0.0f, 1.0f) * _10443;
                            uint _10479 = asuint(_10478);
                            float _10487 = (((_10479 | _10477) & 2147483647u) == 0u) ? asfloat(_10479 & _10477) : max(_10478, asfloat(_10477));
                            precise float _10488 = _8421 * _10487;
                            precise float _10489 = _10488 + _8415;
                            uint _10490 = asuint(_10489);
                            precise float _10491 = _8419 * _10487;
                            precise float _10492 = _10491 + _8407;
                            uint _10493 = asuint(_10492);
                            precise float _10494 = _8417 * _10487;
                            precise float _10495 = _10494 + _8413;
                            uint _10496 = asuint(_10495);
                            bool _10497 = _8082 ? false : _8725;
                            uint _10502 = (_223 ? (_7991 ? false : _10497) : (_7991 ? false : (_8074 && _10497))) ? 16u : 32u;
                            bool _10503 = _10470 <= _10423;
                            bool _10504 = !_10503;
                            uint _10631;
                            uint _10632;
                            if (_223 ? _10504 : (_8074 ? _10504 : true))
                            {
                                _10631 = _10502;
                                _10632 = asuint(_9498);
                            }
                            else
                            {
                                uint _10511 = asuint(asfloat(table_lists.Load<uint>((_934 >> 2u) * 4 + 0)));
                                uint _10512 = min(_10511, NULL_SLOT);
                                uint _10521 = asuint(asfloat(view_shifts.Load<uint>((min((min(_10511, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                                uint _10522 = 1532u + _10521;
                                uint _10531 = 1536u + _10521;
                                uint _10540 = 1520u + _10521;
                                precise float _10553 = 0.3333333432674407958984375f * float(asuint(asfloat(heap_ByteAddressBuffer(_10512).Load<uint>((min(((_10531 < _10521) ? 1536u : _10531), 2147483584u) >> 2u) * 4 + 0))) + _501);
                                precise float _10554 = 0.3333333432674407958984375f * float(asuint(asfloat(heap_ByteAddressBuffer(_10512).Load<uint>((min(((_10522 < _10521) ? 1532u : _10522), 2147483584u) >> 2u) * 4 + 0))) + _500);
                                float _10555 = frac(_10553);
                                float _10557 = (_10555 >= 1.0f) ? 0.999999940395355224609375f : _10555;
                                precise float _10558 = (-0.0f) - _10553;
                                bool _10561 = _8082 ? false : (_10503 && (_10553 >= _10558));
                                precise float _10566 = (-0.0f) - _10557;
                                float _10568 = frac(_10554);
                                float _10570 = (_10568 >= 1.0f) ? 0.999999940395355224609375f : _10568;
                                precise float _10571 = (-0.0f) - _10554;
                                precise float _10573 = 3.0f * ((_223 ? (_7991 ? false : _10561) : (_7991 ? false : (_8074 && _10561))) ? _10557 : _10566);
                                bool _10575 = _8082 ? false : (_10503 && (_10554 >= _10571));
                                precise float _10580 = (-0.0f) - _10570;
                                precise float _10582 = 3.0f * _10573;
                                precise float _10583 = 3.0f * ((_223 ? (_7991 ? false : _10575) : (_7991 ? false : (_8074 && _10575))) ? _10570 : _10580);
                                precise float _10584 = _10583 + _10582;
                                uint _10586 = asuint(asfloat(heap_ByteAddressBuffer(_10512).Load<uint>((min(((_10540 < _10521) ? 1520u : _10540), 2147483584u) >> 2u) * 4 + 0))) + uint(int(_10584));
                                uint _10591 = uint((954437177ull * uint64_t(_10586)) >> 32ull) >> 1u;
                                uint _10594 = _10586 - ((_10591 << 3u) + _10591);
                                bool _10595 = 0u != _10594;
                                bool _10597 = _223 ? _10595 : (_8074 && _10595);
                                precise float _10612 = 0.100000001490116119384765625f * asfloat(_10597 ? asuint(float((_10597 ? ((407331666u >> ((_10597 ? (28u & (_10597 ? ((_10594 << 2u) + 28u) : 1063675494u)) : 1063675494u) & 31u)) & 15u) : 1063675494u) & 255u)) : 1063675494u);
                                precise float _10615 = _10469.y - _10470;
                                precise float _10616 = _10423 - _10470;
                                precise float _10617 = 1.0f / _10615;
                                precise float _10618 = _10616 * _10617;
                                float _10619 = clamp(_10618, 0.0f, 1.0f);
                                bool _10624 = _8082 ? false : (_10503 && (asfloat(_10597 ? asuint(_10612) : 1063675494u) > _10619));
                                _10631 = ((_223 ? (_7991 ? false : _10624) : (_7991 ? false : (_8074 && _10624))) ? 0u : 128u) | _10502;
                                _10632 = asuint(_10619);
                            }
                            bool _10633 = 0.0f > _10402;
                            bool _10636 = _10418 ? (_10419 ? (!_10633) : true) : true;
                            uint _10794;
                            uint _10795;
                            uint _10796;
                            if (_223 ? _10636 : (_8074 ? _10636 : true))
                            {
                                _10794 = _10490;
                                _10795 = _10493;
                                _10796 = _10496;
                            }
                            else
                            {
                                bool _10639 = 0u == _8315;
                                bool _10640 = !_10639;
                                uint _10717;
                                if (_223 ? _10640 : (_8074 ? _10640 : true))
                                {
                                    _10717 = 0u;
                                }
                                else
                                {
                                    uint _10651 = asuint(asfloat(table_lists.Load<uint>((min((((_161 + 608u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                                    uint _10652 = min(_10651, NULL_SLOT);
                                    uint _10661 = asuint(asfloat(view_shifts.Load<uint>((min((min(_10651, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                                    uint _10663 = (((uint(_8863) << 8u) | uint(_8864)) * 48u) + 12u;
                                    uint _10664 = _10663 + _10661;
                                    uint _10681 = asuint(asfloat(table_lists.Load<uint>((min((((_161 + 96u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                                    uint _10682 = min(_10681, NULL_SLOT);
                                    uint _10691 = asuint(asfloat(view_shifts.Load<uint>((min((min(_10681, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                                    uint _10694 = ((asuint(asfloat(heap_ByteAddressBuffer(_10652).Load<uint>((min(((_10664 < _10661) ? _10663 : _10664), 2147483584u) >> 2u) * 4 + 0))) >> 16u) * 32u) + 24u;
                                    uint _10695 = _10694 + _10691;
                                    bool _10711 = _8082 ? false : (_10418 && (_10419 && (_10633 && (_10639 && (1u == (1u & (asuint(asfloat(heap_ByteAddressBuffer(_10682).Load<uint>((min(((_10695 < _10691) ? _10694 : _10695), 2147483584u) >> 2u) * 4 + 0))) >> 20u)))))));
                                    _10717 = (_223 ? (_7991 ? false : _10711) : (_7991 ? false : (_8074 && _10711))) ? 4294967295u : 0u;
                                }
                                bool _10718 = 4294967295u == _10717;
                                uint _36245;
                                uint _36246;
                                uint _36247;
                                if (_223 ? _10718 : (_8074 ? _10718 : true))
                                {
                                    _36245 = _10490;
                                    _36246 = _10493;
                                    _36247 = _10496;
                                }
                                else
                                {
                                    bool _10723 = !(0u != _10392);
                                    uint _10781;
                                    if (_223 ? _10723 : (_8074 ? _10723 : true))
                                    {
                                        _10781 = _10476 ? 1022739087u : 1036831949u;
                                    }
                                    else
                                    {
                                        uint _10734 = asuint(asfloat(table_lists.Load<uint>((min((((_161 + 640u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                                        uint _10735 = min(_10734, NULL_SLOT);
                                        uint _10744 = asuint(asfloat(view_shifts.Load<uint>((min((min(_10734, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                                        precise float _10745 = 1.0f - _10397;
                                        uint _10747 = _10392 * 48u;
                                        uint _10748 = _10747 + 36u;
                                        uint _10749 = _10748 + _10744;
                                        uint _10757 = _10747 + 40u;
                                        uint _10758 = _10757 + _10744;
                                        float _10765 = asfloat(heap_ByteAddressBuffer(_10735).Load<uint>((min(((_10758 < _10744) ? _10757 : _10758), 2147483584u) >> 2u) * 4 + 0));
                                        uint _10766 = _10747 + 44u;
                                        uint _10767 = _10766 + _10744;
                                        precise float _10775 = asfloat(heap_ByteAddressBuffer(_10735).Load<uint>((min(((_10749 < _10744) ? _10748 : _10749), 2147483584u) >> 2u) * 4 + 0)) * log2(_10745);
                                        precise float _10776 = asfloat(heap_ByteAddressBuffer(_10735).Load<uint>((min(((_10767 < _10744) ? _10766 : _10767), 2147483584u) >> 2u) * 4 + 0)) - _10765;
                                        precise float _10778 = exp2(_10775) * _10776;
                                        precise float _10779 = _10778 + _10765;
                                        _10781 = asuint(_10779);
                                    }
                                    precise float _10782 = (-0.0f) - _8421;
                                    float _10783 = asfloat(_10781);
                                    precise float _10784 = _10782 * _10783;
                                    precise float _10785 = _10784 + _8415;
                                    precise float _10787 = (-0.0f) - _8419;
                                    precise float _10788 = _10787 * _10783;
                                    precise float _10789 = _10788 + _8407;
                                    precise float _10791 = _8439 * _10783;
                                    precise float _10792 = _10791 + _8413;
                                    _36245 = asuint(_10785);
                                    _36246 = asuint(_10789);
                                    _36247 = asuint(_10792);
                                }
                                _10794 = _36245;
                                _10795 = _36246;
                                _10796 = _36247;
                            }
                            uint _10797 = _267 & 65535u;
                            uint _10803 = uint((uint64_t(_263) | (uint64_t(_10797) << 32ull)) >> 8ull);
                            bool _10804 = !_8082;
                            uint4 _10809 = WaveActiveBallot(_223 ? (_7991 ? false : _10804) : (_7991 ? false : (_8074 && _10804)));
                            precise float _10812 = (-140.0f) + _10423;
                            float _10813 = asfloat(_8425 ? asuint(_8485) : 0u);
                            precise float _10814 = _8411 + _10813;
                            uint _10815 = asuint(_10814);
                            uint _10816 = WaveReadLaneAt(_10803, firstbitlow(_10809.x));
                            precise float _10817 = 0.01666666753590106964111328125f * _10812;
                            float _10818 = clamp(_10817, 0.0f, 1.0f);
                            float _10819 = abs(_10402);
                            uint _10821 = asuint(_10819);
                            uint64_t _10829 = uint64_t(_10816) << 8ull;
                            precise float _10833 = (-2.0f) * _10818;
                            precise float _10834 = _10833 + 3.0f;
                            uint _10835 = uint(_10829) | 48u;
                            precise float _10836 = 1.0f / ((((1036831949u | _10821) & 2147483647u) == 0u) ? asfloat(1036831949u & _10821) : max(0.100000001490116119384765625f, _10819));
                            uint _10841 = min(((_10835 >> 16u) | ((uint(_10829 >> 32ull) & 255u) << 16u)), 2097151u);
                            uint _10844 = min((_10841 << 3u), 2147483584u) >> 2u;
                            float2 _10851 = asfloat(uint2(0u, 0u));
                            uint _10854 = asuint(_10851.x);
                            uint _10864 = min((_268 + _10854), NULL_SLOT);
                            uint _10873 = 1u;
                            precise float _10874 = _10818 * _10834;
                            precise float _10875 = _10818 * _10874;
                            uint _10876 = 516u | _10631;
                            precise float _10877 = 0.20000000298023223876953125f * _10836;
                            precise float _10878 = _10877 + _10813;
                            uint _10885 = countbits((WaveGetLaneIndex() >= 32u) ? 4294967295u : ((1u << (WaveGetLaneIndex() & 31u)) - 1u));
                            precise float _10886 = _10875 * (-5.0f);
                            precise float _10887 = _10886 + 8.5f;
                            precise float _10895 = _10878 + _10887;
                            bool _10896 = int(_10873) > int(0u);
                            precise float _10897 = ((((981668463u | _10815) & 2147483647u) == 0u) ? asfloat(981668463u & _10815) : max(0.001000000047497451305389404296875f, _10814)) + _10895;
                            bool _10898 = _8082 ? false : _10896;
                            bool _10902 = _223 ? (_7991 ? false : _10898) : (_7991 ? false : (_8074 && _10898));
                            uint4 _10903 = WaveActiveBallot(_10902);
                            uint _10904 = _10903.x;
                            bool _10905 = !_10896;
                            uint _14327;
                            uint _14328;
                            uint _14329;
                            uint _14330;
                            uint _14331;
                            uint _14332;
                            bool _35515;
                            bool _36586;
                            if (_223 ? _10905 : (_8074 ? _10905 : true))
                            {
                                _14327 = _7974;
                                _14328 = _7975;
                                _14329 = 1166016512u;
                                _14330 = 0u;
                                _14331 = 0u;
                                _14332 = 0u;
                                _36586 = _36583;
                                _35515 = true;
                            }
                            else
                            {
                                // site 1 (console E 0x4fa0, X 0x5ea0): the walk is a host ray query of scene0; the root load before
                                // it (header +48) is the constant 1. The header comment says what each value is.
                                {
                                    float3 rq_origin = float3(asfloat(_10794), asfloat(_10795), asfloat(_10796));
                                    float3 rq_direction = float3(_8962, _8965, _8971);
                                    float rq_tmin = max(_10897, 0.0f);
                                    float rq_tmax = asfloat(1166016512u);
                                    bool rq_hit = false;
                                    float rq_t = 0.0f;
                                    float2 rq_bary = 0.0f.xx;
                                    bool rq_front = false;
                                    uint rq_count = 0u;
                                    if ((rq_tmin < rq_tmax) && !isnan(_10897) && !any(isnan(rq_origin)) && !any(isnan(rq_direction)))
                                    {
                                        RayQuery<RAY_FLAG_ACCEPT_FIRST_HIT_AND_END_SEARCH | RAY_FLAG_SKIP_PROCEDURAL_PRIMITIVES> rq;
                                        RayDesc rq_ray = { rq_origin, rq_tmin, rq_direction, rq_tmax };
                                        rq.TraceRayInline(scene0, _10876, 0xA0u, rq_ray);
                                        while (rq.Proceed())
                                        {
                                            // the walk's stop (console 0x5dcc): the lane leaves where 65535u > its count of passes fails
                                            if (!(65535u > rq_count))
                                            {
                                                rq.Abort();
                                                break;
                                            }
                                            rq_count = rq_count + 1u;
                                            // a non-opaque candidate: the body decides; its commit ends the walk (accept-first)
                                            if ((rq.CandidateType() == CANDIDATE_NON_OPAQUE_TRIANGLE) && site1_commits(rq.CandidateTriangleRayT(),
                                                rq.CandidateInstanceID(), rq.CandidateInstanceContributionToHitGroupIndex(), rq.CandidateGeometryIndex(), _161, _8962, _10794, _8971, _10796, _8965, _10795, _64))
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
                                    _14327 = rq_hit ? asuint(rq_bary.y) : _7974; // v25 BaryJ
                                    _14328 = rq_hit ? asuint(rq_bary.x) : _7975; // v26 BaryI
                                    _14329 = rq_hit ? asuint(rq_t) : 1166016512u; // v38 CommittedTOrEntry
                                    _14330 = rq_hit ? 1u : 0u; // v39 Hit
                                    _14331 = rq_count; // v40 count
                                    _14332 = rq_hit ? 1u : 0u; // v42 Instance
                                    _36586 = _36583; // as at a walk left normally
                                    _35515 = true; // as at a walk left normally
                                }
                            }
                            uint _36113;
                            uint _36115;
                            uint _36117;
                            uint _36119;
                            bool _36612;
                            if (_35515)
                            {
                                bool _14336 = 0u != _14330;
                                bool _14338 = 65534u < _14331;
                                bool _14339 = 0u != (_14336 ? ((4u > (4u & _14330)) ? 1u : 2u) : 0u);
                                uint _14611;
                                uint _14612;
                                uint _14613;
                                uint _14614;
                                uint _14615;
                                uint _14616;
                                uint _14617;
                                if (_14338 ? false : (!_14339))
                                {
                                    _14611 = 0u;
                                    _14612 = 0u;
                                    _14613 = 0u;
                                    _14614 = 0u;
                                    _14615 = 0u;
                                    _14616 = _14332;
                                    _14617 = 3296329728u;
                                }
                                else
                                {
                                    uint64_t _14346 = uint64_t(_14332 >> 3u) << 6ull;
                                    uint _14347 = uint(_14346);
                                    uint _14350 = _14347 + (_263 & 4294967040u);
                                    bool _14351 = _14350 < _14347;
                                    bool _14357 = 0u != _14332;
                                    uint _14358 = 52u | _14350;
                                    uint _14361 = ((((_10797 & 255u) + uint(_14346 >> 32ull)) + uint(_14338 ? _14351 : (_14339 && _14351))) & 255u) << 16u;
                                    uint _14363 = min(((_14358 >> 16u) | _14361), 2097151u);
                                    uint _14366 = min((_14363 << 3u), 2147483584u) >> 2u;
                                    float2 _14373 = asfloat(uint2(0u, 0u));
                                    uint _14376 = asuint(_14373.x);
                                    uint _14386 = min((_268 + _14376), NULL_SLOT);
                                    uint _14393 = rt_contribution;
                                    bool _14398 = _14357 ? (!_14336) : true;
                                    bool _14400 = _14338 ? _14398 : (_14339 ? _14398 : true);
                                    uint _14496;
                                    uint _14497;
                                    if (_14400)
                                    {
                                        _14496 = 0u;
                                        _14497 = _14332;
                                    }
                                    else
                                    {
                                        uint _14401 = 60u | _14350;
                                        uint _14405 = min(((_14401 >> 16u) | _14361), 2097151u);
                                        uint _14408 = min((_14405 << 3u), 2147483584u) >> 2u;
                                        float2 _14415 = asfloat(uint2(0u, 0u));
                                        uint _14418 = asuint(_14415.x);
                                        uint _14428 = min((_268 + _14418), NULL_SLOT);
                                        uint _14435 = 0u;
                                        uint64_t _14439 = uint64_t(_14330 >> 3u) << 6ull;
                                        uint64_t _14444 = uint64_t(asuint(asfloat(_14435))) << 8ull;
                                        uint _14445 = uint(_14444);
                                        uint _14448 = _14445 + uint(_14439);
                                        bool _14451 = _14357 && (_14336 && (_14448 < _14445));
                                        uint _14457 = 48u | _14448;
                                        uint _14462 = min(((_14457 >> 16u) | ((((uint(_14444 >> 32ull) + uint(_14439 >> 32ull)) + uint(_14338 ? _14451 : (_14339 && _14451))) & 255u) << 16u)), 2097151u);
                                        uint _14465 = min((_14462 << 3u), 2147483584u) >> 2u;
                                        float2 _14472 = asfloat(uint2(0u, 0u));
                                        uint _14475 = asuint(_14472.x);
                                        uint _14485 = min((_268 + _14475), NULL_SLOT);
                                        _14496 = asuint(asfloat((rt_geometry << 8u))) >> 8u;
                                        _14497 = _14457;
                                    }
                                    uint _14498 = _14496 + (16383u & asuint(asfloat(_14393)));
                                    uint _36122;
                                    uint _36123;
                                    uint _36124;
                                    uint _36125;
                                    uint _36127;
                                    uint _36128;
                                    if (_14400)
                                    {
                                        _36122 = _14327;
                                        _36123 = _14328;
                                        _36124 = _14498;
                                        _36125 = 4294967295u;
                                        _36127 = _14497;
                                        _36128 = _14329;
                                    }
                                    else
                                    {
                                        uint _14499 = 60u | _14350;
                                        uint _14500 = 7u & _14330;
                                        uint _14504 = min(((_14499 >> 16u) | _14361), 2097151u);
                                        uint _14507 = min((_14504 << 3u), 2147483584u) >> 2u;
                                        float2 _14514 = asfloat(uint2(0u, 0u));
                                        uint _14517 = asuint(_14514.x);
                                        uint _14527 = min((_268 + _14517), NULL_SLOT);
                                        uint _14534 = 0u;
                                        uint64_t _14541 = uint64_t(_14330 >> 3u) << 6ull;
                                        uint _14542 = uint(_14541);
                                        bool _14546 = _14357 && (_14336 && (2u > _14500));
                                        uint _14549 = (_14338 ? _14546 : (_14339 && _14546)) ? ((_14500 << 2u) + 52u) : 52u;
                                        uint _14550 = _14549 + _14542;
                                        bool _14553 = _14357 && (_14336 && (_14550 < _14549));
                                        uint64_t _14559 = uint64_t(asuint(asfloat(_14534))) << 8ull;
                                        uint _14563 = _14550 + uint(_14559);
                                        bool _14566 = _14357 && (_14336 && (_14563 < _14550));
                                        uint _14576 = min(((_14563 >> 16u) | (((((uint(_14541 >> 32ull) + uint(_14338 ? _14553 : (_14339 && _14553))) + uint(_14559 >> 32ull)) + uint(_14338 ? _14566 : (_14339 && _14566))) & 255u) << 16u)), 2097151u);
                                        uint _14579 = min((_14576 << 3u), 2147483584u) >> 2u;
                                        float2 _14586 = asfloat(uint2(0u, 0u));
                                        uint _14589 = asuint(_14586.x);
                                        uint _14599 = min((_268 + _14589), NULL_SLOT);
                                        _36122 = _14327;
                                        _36123 = _14328;
                                        _36124 = _14498;
                                        _36125 = asuint(asfloat(rt_primitive));
                                        _36127 = _14542;
                                        _36128 = _14329;
                                    }
                                    _14611 = _36122;
                                    _14612 = _36123;
                                    _14613 = _36124;
                                    _14614 = _36125;
                                    _14615 = 4294967295u;
                                    _14616 = _36127;
                                    _14617 = _36128;
                                }
                                uint _36112;
                                uint _36114;
                                uint _36116;
                                uint _36118;
                                if (4294967295u == _14615)
                                {
                                    uint _14622 = min((((_161 + 256u) >> 5u) << 2u), 2147483584u);
                                    uint _14627 = asuint(asfloat(table_lists.Load<uint>((_14622 >> 2u) * 4 + 0)));
                                    uint _14628 = min(_14627, NULL_SLOT);
                                    uint _14637 = asuint(asfloat(view_shifts.Load<uint>((min((min(_14627, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                                    uint _14642 = asuint(asfloat(table_lists.Load<uint>((_934 >> 2u) * 4 + 0)));
                                    uint _14643 = min(_14642, NULL_SLOT);
                                    uint _14652 = asuint(asfloat(view_shifts.Load<uint>((min((min(_14642, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                                    uint _14653 = _14613 * 116u;
                                    uint _14654 = _14653 + 8u;
                                    uint _14655 = _14654 + _14637;
                                    uint _14664 = _14653 + _14637;
                                    uint _14673 = 1808u + _14652;
                                    uint _15273;
                                    if (asuint(asfloat(heap_ByteAddressBuffer(_14643).Load<uint>((min(((_14673 < _14652) ? 1808u : _14673), 2147483584u) >> 2u) * 4 + 0))) == asuint(asfloat(heap_ByteAddressBuffer(_14628).Load<uint>((min(((_14655 < _14637) ? _14654 : _14655), 2147483584u) >> 2u) * 4 + 0))))
                                    {
                                        uint _14687 = asuint(asfloat(table_lists.Load<uint>((_14622 >> 2u) * 4 + 0)));
                                        uint _14688 = min(_14687, NULL_SLOT);
                                        uint _14697 = asuint(asfloat(view_shifts.Load<uint>((min((min(_14687, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                                        uint _14698 = _14653 + 4u;
                                        uint _14699 = _14698 + _14697;
                                        uint _36121;
                                        if (0u == (8u & asuint(asfloat(heap_ByteAddressBuffer(_14688).Load<uint>((min(((_14699 < _14697) ? _14698 : _14699), 2147483584u) >> 2u) * 4 + 0)))))
                                        {
                                            uint _14714 = asuint(asfloat(table_lists.Load<uint>((_14622 >> 2u) * 4 + 0)));
                                            uint _14715 = min(_14714, NULL_SLOT);
                                            uint _14724 = asuint(asfloat(view_shifts.Load<uint>((min((min(_14714, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                                            uint _14725 = _14653 + 20u;
                                            uint _14726 = _14725 + _14724;
                                            uint _14734 = asuint(asfloat(heap_ByteAddressBuffer(_14715).Load<uint>((min(((_14726 < _14724) ? _14725 : _14726), 2147483584u) >> 2u) * 4 + 0)));
                                            bool _14735 = 0u == _14734;
                                            uint _14824;
                                            uint _14825;
                                            uint _14826;
                                            uint _14827;
                                            uint _14828;
                                            uint _14829;
                                            if (_14735)
                                            {
                                                uint _14740 = asuint(asfloat(table_lists.Load<uint>((_14622 >> 2u) * 4 + 0)));
                                                uint _14741 = min(_14740, NULL_SLOT);
                                                uint _14750 = asuint(asfloat(view_shifts.Load<uint>((min((min(_14740, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                                                uint _14751 = _14653 + 88u;
                                                uint _14752 = _14751 + _14750;
                                                uint _14760 = asuint(asfloat(heap_ByteAddressBuffer(_14741).Load<uint>((min(((_14752 < _14750) ? _14751 : _14752), 2147483584u) >> 2u) * 4 + 0)));
                                                uint _14763 = _14760 >> 9u;
                                                uint _14764 = _14760 >> 18u;
                                                float _14767 = float(510u & _14760);
                                                uint _14772 = 510u & _14764;
                                                float _14774 = float(510u & _14763);
                                                float _14777 = exp2(float(int((_14760 >> 27u) - 24u)));
                                                float _14778 = asfloat((1u == (1u & _14760)) ? 3212836864u : 1065353216u);
                                                precise float _14779 = _14778 * _14767;
                                                float _14783 = ((_14778 == 0.0f) || (_14767 == 0.0f)) ? 0.0f : _14779;
                                                float _14786 = float(_14772);
                                                float _14788 = asfloat((1u == (1u & _14763)) ? 3212836864u : 1065353216u);
                                                precise float _14789 = _14788 * _14774;
                                                float _14793 = ((_14788 == 0.0f) || (_14774 == 0.0f)) ? 0.0f : _14789;
                                                precise float _14794 = _14783 * _14777;
                                                bool _14796 = _14777 == 0.0f;
                                                float _14798 = ((_14783 == 0.0f) || _14796) ? 0.0f : _14794;
                                                uint _14799 = (1u == (1u & _14764)) ? 3212836864u : 1065353216u;
                                                precise float _14800 = _14793 * _14777;
                                                float _14803 = ((_14793 == 0.0f) || _14796) ? 0.0f : _14800;
                                                precise float _14805 = _14798 * _14798;
                                                float _14808 = asfloat(_14799);
                                                precise float _14809 = _14808 * _14786;
                                                float _14813 = ((_14808 == 0.0f) || (_14786 == 0.0f)) ? 0.0f : _14809;
                                                precise float _14815 = _14813 * _14777;
                                                float _14818 = ((_14813 == 0.0f) || _14796) ? 0.0f : _14815;
                                                _14824 = asuint(clamp(sqrt(mad(_14818, _14818, mad(_14803, _14803, (_14798 == 0.0f) ? 0.0f : _14805))), 0.0f, 1.0f));
                                                _14825 = asuint(_14818);
                                                _14826 = asuint(_14803);
                                                _14827 = _14799;
                                                _14828 = asuint(_14786);
                                                _14829 = _14772;
                                            }
                                            else
                                            {
                                                _14824 = 1065353216u;
                                                _14825 = _14611;
                                                _14826 = _14612;
                                                _14827 = _14613;
                                                _14828 = _14734;
                                                _14829 = _14614;
                                            }
                                            uint _36120;
                                            if (_14735)
                                            {
                                                _36120 = _14824;
                                            }
                                            else
                                            {
                                                uint _14834 = asuint(asfloat(table_lists.Load<uint>((_14622 >> 2u) * 4 + 0)));
                                                uint _14835 = min(_14834, NULL_SLOT);
                                                uint _14844 = asuint(asfloat(view_shifts.Load<uint>((min((min(_14834, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                                                float _14845 = asfloat(_14826);
                                                precise float _14846 = 1.0f - _14845;
                                                float _14847 = asfloat(_14825);
                                                precise float _14848 = _14846 - _14847;
                                                uint _14849 = _14827 * 116u;
                                                uint _14850 = _14849 + 12u;
                                                uint _14851 = _14850 + _14844;
                                                uint _14860 = _14849 + 24u;
                                                uint _14861 = _14860 + _14844;
                                                uint _14869 = asuint(asfloat(heap_ByteAddressBuffer(_14835).Load<uint>((min(((_14861 < _14844) ? _14860 : _14861), 2147483584u) >> 2u) * 4 + 0)));
                                                uint _14870 = asuint(asfloat(heap_ByteAddressBuffer(_14835).Load<uint>((min(((_14851 < _14844) ? _14850 : _14851), 2147483584u) >> 2u) * 4 + 0))) << 5u;
                                                bool _14871 = int(0u) > int(_14869);
                                                uint _15020;
                                                uint _15021;
                                                uint _15022;
                                                uint _15023;
                                                if (_14871)
                                                {
                                                    uint _14873 = min((_14870 >> 5u), TITLE_LIMIT);
                                                    uint _14874 = min(_14873, NULL_SLOT);
                                                    uint _14878 = min((min(_14873, 2097151u) << 2u), 2147483584u);
                                                    uint _14885 = min(asuint(asfloat(view_shifts.Load<uint>((_14878 >> 2u) * 4 + 0))), 2147483584u) >> 2u;
                                                    float2 _14892 = asfloat(uint2(heap_ByteAddressBuffer(NonUniformResourceIndex(_14874)).Load<uint>(_14885 * 4 + 0), heap_ByteAddressBuffer(NonUniformResourceIndex(_14874)).Load<uint>((_14885 + 1u) * 4 + 0)));
                                                    uint _14899 = ((asuint(_14892.x) << 4u) & 2097136u) | 12u;
                                                    uint _14901 = (_14829 << 2u) + _14899;
                                                    uint _14906 = asuint(asfloat(view_shifts.Load<uint>((_14878 >> 2u) * 4 + 0)));
                                                    uint _14907 = _14901 + _14906;
                                                    uint _14915 = asuint(asfloat(heap_ByteAddressBuffer(NonUniformResourceIndex(_14874)).Load<uint>((min(((_14907 < _14906) ? _14901 : _14907), 2147483584u) >> 2u) * 4 + 0)));
                                                    uint _14922 = asuint(asfloat(view_shifts.Load<uint>((_14878 >> 2u) * 4 + 0)));
                                                    uint _14923 = 12u + (32752u & (_14915 >> 17u));
                                                    uint _14924 = _14923 + _14922;
                                                    uint _14928 = min(((_14924 < _14922) ? _14923 : _14924), 2147483584u) >> 2u;
                                                    float2 _14935 = asfloat(uint2(heap_ByteAddressBuffer(NonUniformResourceIndex(_14874)).Load<uint>(_14928 * 4 + 0), heap_ByteAddressBuffer(NonUniformResourceIndex(_14874)).Load<uint>((_14928 + 1u) * 4 + 0)));
                                                    uint _14948 = (_14899 + (asuint(_14892.y) << 2u)) + ((((asuint(_14935.x) << 2u) & 65536u) | (65535u & asuint(_14935.y))) << 1u);
                                                    uint _14950 = _14948 + (254u & (_14915 << 1u));
                                                    uint _14951 = 2147483644u & _14950;
                                                    uint _14956 = asuint(asfloat(view_shifts.Load<uint>((_14878 >> 2u) * 4 + 0)));
                                                    uint _14957 = _14951 + _14956;
                                                    uint _14965 = asuint(asfloat(heap_ByteAddressBuffer(NonUniformResourceIndex(_14874)).Load<uint>((min(((_14957 < _14956) ? _14951 : _14957), 2147483584u) >> 2u) * 4 + 0)));
                                                    uint _14972 = _14948 + (254u & (_14915 >> 6u));
                                                    uint _14975 = 2147483644u & _14972;
                                                    uint _14980 = asuint(asfloat(view_shifts.Load<uint>((_14878 >> 2u) * 4 + 0)));
                                                    uint _14981 = _14975 + _14980;
                                                    uint _14989 = asuint(asfloat(heap_ByteAddressBuffer(NonUniformResourceIndex(_14874)).Load<uint>((min(((_14981 < _14980) ? _14975 : _14981), 2147483584u) >> 2u) * 4 + 0)));
                                                    uint _14996 = _14948 + (254u & (_14915 >> 13u));
                                                    uint _14998 = 2147483644u & _14996;
                                                    uint _15004 = asuint(asfloat(view_shifts.Load<uint>((_14878 >> 2u) * 4 + 0)));
                                                    uint _15005 = _14998 + _15004;
                                                    uint _15013 = asuint(asfloat(heap_ByteAddressBuffer(NonUniformResourceIndex(_14874)).Load<uint>((min(((_15005 < _15004) ? _14998 : _15005), 2147483584u) >> 2u) * 4 + 0)));
                                                    uint _15017 = 1u & (_14996 >> 1u);
                                                    _15020 = _15017;
                                                    _15021 = (1u == (1u & (_14950 >> 1u))) ? (_14965 >> 16u) : (65535u & _14965);
                                                    _15022 = (1u == _15017) ? (_15013 >> 16u) : (65535u & _15013);
                                                    _15023 = (1u == (1u & (_14972 >> 1u))) ? (_14989 >> 16u) : (65535u & _14989);
                                                }
                                                else
                                                {
                                                    _15020 = _14870;
                                                    _15021 = _14829;
                                                    _15022 = _14869;
                                                    _15023 = _14616;
                                                }
                                                uint _15047;
                                                uint _15048;
                                                uint _15049;
                                                if (_14871)
                                                {
                                                    _15047 = _15021;
                                                    _15048 = _15022;
                                                    _15049 = _15023;
                                                }
                                                else
                                                {
                                                    uint _15027 = (2147483647u & _15022) + ((_15021 << 1u) + _15021);
                                                    uint _15030 = min(min((_15020 >> 5u), TITLE_LIMIT), NULL_SLOT);
                                                    _15047 = asuint(heap_Buffer_float4(NonUniformResourceIndex(_15030)).Load(min(_15027, 134217727u)).x);
                                                    _15048 = asuint(heap_Buffer_float4(NonUniformResourceIndex(_15030)).Load(min((2u + _15027), 134217727u)).x);
                                                    _15049 = asuint(heap_Buffer_float4(NonUniformResourceIndex(_15030)).Load(min((1u + _15027), 134217727u)).x);
                                                }
                                                uint _15054 = asuint(asfloat(table_lists.Load<uint>((_14622 >> 2u) * 4 + 0)));
                                                uint _15055 = min(_15054, NULL_SLOT);
                                                uint _15064 = asuint(asfloat(view_shifts.Load<uint>((min((min(_15054, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                                                uint _15065 = _14849 + 28u;
                                                uint _15066 = _15065 + _15064;
                                                uint _15070 = min(((_15066 < _15064) ? _15065 : _15066), 2147483584u) >> 2u;
                                                float2 _15077 = asfloat(uint2(heap_ByteAddressBuffer(_15055).Load<uint>(_15070 * 4 + 0), heap_ByteAddressBuffer(_15055).Load<uint>((_15070 + 1u) * 4 + 0)));
                                                uint _15079 = asuint(_15077.x);
                                                uint _15081 = asuint(_15077.y);
                                                uint _15088 = min(min(((_14828 << 5u) >> 5u), TITLE_LIMIT), NULL_SLOT);
                                                uint _15094 = asuint(heap_Buffer_float4(NonUniformResourceIndex(_15088)).Load(min((1u + ((_15047 + _15079) * _15081)), 134217727u)).x);
                                                uint _15097 = _15094 >> 9u;
                                                uint _15098 = _15094 >> 18u;
                                                float _15108 = float(510u & _15094);
                                                float _15110 = exp2(float(int((_15094 >> 27u) - 24u)));
                                                float _15112 = float(510u & _15097);
                                                float _15113 = float(510u & _15098);
                                                precise float _15115 = _15110 * _14848;
                                                float _15119 = ((_15110 == 0.0f) || (_14848 == 0.0f)) ? 0.0f : _15115;
                                                precise float _15122 = _15119 * _15108;
                                                bool _15123 = _15119 == 0.0f;
                                                float _15126 = (_15123 || (_15108 == 0.0f)) ? 0.0f : _15122;
                                                precise float _15127 = _15119 * _15112;
                                                float _15130 = (_15123 || (_15112 == 0.0f)) ? 0.0f : _15127;
                                                precise float _15132 = _15119 * _15113;
                                                float _15135 = (_15123 || (_15113 == 0.0f)) ? 0.0f : _15132;
                                                float _15136 = asfloat((1u == (1u & _15094)) ? 3212836864u : 1065353216u);
                                                precise float _15137 = _15126 * _15136;
                                                float _15142 = asfloat((1u == (1u & _15097)) ? 3212836864u : 1065353216u);
                                                precise float _15143 = _15130 * _15142;
                                                float _15148 = asfloat((1u == (1u & _15098)) ? 3212836864u : 1065353216u);
                                                precise float _15149 = _15135 * _15148;
                                                uint _15158 = asuint(heap_Buffer_float4(NonUniformResourceIndex(_15088)).Load(min((1u + ((_15049 + _15079) * _15081)), 134217727u)).x);
                                                uint _15161 = _15158 >> 18u;
                                                uint _15162 = _15158 >> 9u;
                                                float _15174 = exp2(float(int((_15158 >> 27u) - 24u)));
                                                float _15176 = float(510u & _15158);
                                                float _15177 = float(510u & _15162);
                                                float _15178 = float(510u & _15161);
                                                precise float _15179 = _15174 * _14845;
                                                float _15183 = ((_15174 == 0.0f) || (_14845 == 0.0f)) ? 0.0f : _15179;
                                                precise float _15186 = _15183 * _15176;
                                                bool _15187 = _15183 == 0.0f;
                                                precise float _15191 = _15183 * _15177;
                                                precise float _15196 = _15183 * _15178;
                                                uint _15210 = asuint(heap_Buffer_float4(NonUniformResourceIndex(_15088)).Load(min((1u + ((_15048 + _15079) * _15081)), 134217727u)).x);
                                                uint _15213 = _15210 >> 9u;
                                                uint _15214 = _15210 >> 18u;
                                                float _15217 = float(510u & _15210);
                                                float _15223 = float(510u & _15213);
                                                float _15226 = exp2(float(int((_15210 >> 27u) - 24u)));
                                                precise float _15230 = _15226 * _14847;
                                                float _15234 = ((_15226 == 0.0f) || (_14847 == 0.0f)) ? 0.0f : _15230;
                                                float _15235 = float(510u & _15214);
                                                precise float _15236 = _15234 * _15217;
                                                bool _15237 = _15234 == 0.0f;
                                                precise float _15241 = _15234 * _15223;
                                                precise float _15245 = _15234 * _15235;
                                                float _15250 = mad((_15237 || (_15217 == 0.0f)) ? 0.0f : _15236, asfloat((1u == (1u & _15210)) ? 3212836864u : 1065353216u), mad((_15187 || (_15176 == 0.0f)) ? 0.0f : _15186, asfloat((1u == (1u & _15158)) ? 3212836864u : 1065353216u), ((_15126 == 0.0f) || (_15136 == 0.0f)) ? 0.0f : _15137));
                                                float _15253 = mad((_15237 || (_15223 == 0.0f)) ? 0.0f : _15241, asfloat((1u == (1u & _15213)) ? 3212836864u : 1065353216u), mad((_15187 || (_15177 == 0.0f)) ? 0.0f : _15191, asfloat((1u == (1u & _15162)) ? 3212836864u : 1065353216u), ((_15130 == 0.0f) || (_15142 == 0.0f)) ? 0.0f : _15143));
                                                precise float _15254 = 20.0f * _15250;
                                                float _15256 = (_15250 == 0.0f) ? 0.0f : _15254;
                                                float _15258 = mad((_15237 || (_15235 == 0.0f)) ? 0.0f : _15245, asfloat((1u == (1u & _15214)) ? 3212836864u : 1065353216u), mad((_15187 || (_15178 == 0.0f)) ? 0.0f : _15196, asfloat((1u == (1u & _15161)) ? 3212836864u : 1065353216u), ((_15135 == 0.0f) || (_15148 == 0.0f)) ? 0.0f : _15149));
                                                precise float _15259 = 20.0f * _15253;
                                                float _15261 = (_15253 == 0.0f) ? 0.0f : _15259;
                                                precise float _15262 = _15256 * _15256;
                                                precise float _15265 = 20.0f * _15258;
                                                float _15267 = (_15258 == 0.0f) ? 0.0f : _15265;
                                                _36120 = asuint(clamp(sqrt(mad(_15267, _15267, mad(_15261, _15261, (_15256 == 0.0f) ? 0.0f : _15262))), 0.0f, 1.0f));
                                            }
                                            _36121 = _36120;
                                        }
                                        else
                                        {
                                            _36121 = 1065353216u;
                                        }
                                        _15273 = _36121;
                                    }
                                    else
                                    {
                                        _15273 = 0u;
                                    }
                                    uint _15274 = 23u & asuint(asfloat(heap_ByteAddressBuffer(_14628).Load<uint>((min(((_14664 < _14637) ? _14653 : _14664), 2147483584u) >> 2u) * 4 + 0)));
                                    _36112 = _15274;
                                    _36114 = _14617;
                                    _36116 = 0u;
                                    _36118 = (3u != _15274) ? _15273 : 0u;
                                }
                                else
                                {
                                    _36112 = _14327;
                                    _36114 = _14617;
                                    _36116 = 1065353216u;
                                    _36118 = 0u;
                                }
                                _36113 = _36112;
                                _36115 = _36114;
                                _36117 = _36116;
                                _36119 = _36118;
                                _36612 = true;
                            }
                            else
                            {
                                _36113 = _186;
                                _36115 = _186;
                                _36117 = _186;
                                _36119 = _186;
                                _36612 = false;
                            }
                            _15280 = _36113;
                            _15281 = _36115;
                            _15282 = _36117;
                            _15283 = _36119;
                            _36587 = _36586;
                            _35513 = _36612;
                        }
                        else
                        {
                            _15280 = _7974;
                            _15281 = 0u;
                            _15282 = 0u;
                            _15283 = 0u;
                            _36587 = _36583;
                            _35513 = true;
                        }
                        uint _36110;
                        uint _36111;
                        bool _36610;
                        if (_35513)
                        {
                            bool _15284 = !_8074;
                            float _15285 = asfloat(_15281);
                            precise float _15286 = _8006 * _15285;
                            uint _15292 = _15284 ? asuint(((_8006 == 0.0f) || (_15285 == 0.0f)) ? 0.0f : _15286) : _15280;
                            _36110 = _15284 ? uint(_8074 ? false : (uint(countbits(WaveActiveBallot(_8074 ? false : (asfloat(_15283) > asfloat(_15284 ? asuint((((1028443341u | _15292) & 2147483647u) == 0u) ? asfloat(1028443341u & _15292) : max(0.0500000007450580596923828125f, asfloat(_15292))) : _15280))).x) != 0u) != 0u)) : _8081;
                            _36111 = _15282;
                            _36610 = true;
                        }
                        else
                        {
                            _36110 = _186;
                            _36111 = _186;
                            _36610 = false;
                        }
                        _15316 = _36110;
                        _15317 = _36111;
                        _36588 = _36587;
                        _35511 = _36610;
                    }
                    bool _36604;
                    if (_35511)
                    {
                        float4 _15326 = heap_Texture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((_896 >> 2u) * 4 + 0))), NULL_SLOT)).Load(int3(uint2(_405, _406), 0u));
                        float _15328 = _15326.y;
                        float _15329 = _15326.z;
                        float _15330 = _15326.w;
                        uint _15335 = asuint(asfloat(table_lists.Load<uint>((_137 >> 2u) * 4 + 0)));
                        uint _15336 = min(_15335, NULL_SLOT);
                        uint _15345 = asuint(asfloat(view_shifts.Load<uint>((min((min(_15335, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                        uint _15346 = 28u + _15345;
                        uint _15350 = min(((_15346 < _15345) ? 28u : _15346), 2147483584u) >> 2u;
                        float3 _15360 = asfloat(uint3(heap_ByteAddressBuffer(_15336).Load<uint>(_15350 * 4 + 0), heap_ByteAddressBuffer(_15336).Load<uint>((_15350 + 1u) * 4 + 0), heap_ByteAddressBuffer(_15336).Load<uint>((_15350 + 2u) * 4 + 0)));
                        float _15361 = _15360.x;
                        float _15362 = _15360.y;
                        float _15363 = _15360.z;
                        uint _15364 = 16u + _15345;
                        uint _15368 = min(((_15364 < _15345) ? 16u : _15364), 2147483584u) >> 2u;
                        float3 _15378 = asfloat(uint3(heap_ByteAddressBuffer(_15336).Load<uint>(_15368 * 4 + 0), heap_ByteAddressBuffer(_15336).Load<uint>((_15368 + 1u) * 4 + 0), heap_ByteAddressBuffer(_15336).Load<uint>((_15368 + 2u) * 4 + 0)));
                        float _15379 = _15378.x;
                        float _15380 = _15378.y;
                        float _15381 = _15378.z;
                        uint _15382 = 40u + _15345;
                        uint _15386 = min(((_15382 < _15345) ? 40u : _15382), 2147483584u) >> 2u;
                        float3 _15396 = asfloat(uint3(heap_ByteAddressBuffer(_15336).Load<uint>(_15386 * 4 + 0), heap_ByteAddressBuffer(_15336).Load<uint>((_15386 + 1u) * 4 + 0), heap_ByteAddressBuffer(_15336).Load<uint>((_15386 + 2u) * 4 + 0)));
                        float _15397 = _15396.x;
                        float _15398 = _15396.y;
                        float _15399 = _15396.z;
                        bool _15412 = 0.0f <= _8007;
                        precise float _15413 = 255.0f * _15328;
                        precise float _15416 = 255.0f * _15329;
                        precise float _15419 = 255.0f * _15330;
                        uint _15426 = (uint((_15329 == 0.0f) ? 0.0f : _15416) << 8u) | uint((_15328 == 0.0f) ? 0.0f : _15413);
                        float _15435 = mad(0.0004884005174972116947174072265625f, float(4095u & _15426), -1.0f);
                        float _15438 = mad(0.0004884005174972116947174072265625f, float((((uint((_15330 == 0.0f) ? 0.0f : _15419) << 16u) | _15426) >> 12u) & 4095u), -1.0f);
                        precise float _15440 = 1.0f - abs(_15435);
                        precise float _15443 = _15440 - abs(_15438);
                        precise float _15444 = (-0.0f) - _15443;
                        float _15450 = clamp(((asuint(_15444) & 2147483647u) == 0u) ? _15444 : max(_15444, _15444), 0.0f, 1.0f);
                        precise float _15452 = (-0.0f) - _15450;
                        bool _15455 = 3u == (7u & asuint(heap_Texture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((_287 >> 2u) * 4 + 0))), NULL_SLOT)).Load(int3(uint2(_405, _406), 0u)).y));
                        precise float _15456 = ((0.0f <= _15438) ? _15452 : _15450) + _15438;
                        bool _15460 = 0u != _15316;
                        precise float _15461 = ((0.0f <= _15435) ? _15452 : _15450) + _15435;
                        precise float _15462 = _15456 * _15456;
                        bool _15463 = _15456 == 0.0f;
                        float _15465 = mad(_924, _15361, mad(_922, _15362, _15363));
                        uint _15469 = (WaveGetLaneIndex() & 3u) << 1u;
                        uint _15472 = WaveGetLaneIndex() & 4294967292u;
                        uint _15473 = _15472 | ((27u >> _15469) & 3u);
                        uint _15474 = WaveReadLaneAt(_7976, _15473);
                        float _15477 = rsqrt(mad(_15443, _15443, mad(_15461, _15461, _15463 ? 0.0f : _15462)));
                        precise float _15478 = _15456 * _15477;
                        bool _15479 = _15477 == 0.0f;
                        float _15481 = (_15463 || _15479) ? 0.0f : _15478;
                        precise float _15482 = _15461 * _15477;
                        precise float _15486 = _15477 * _15443;
                        precise float _15490 = 1.0f / _508;
                        uint _15491 = _15460 ? 0u : 1065353216u;
                        precise float _15492 = _15465 * _15481;
                        uint _15499 = _15472 | ((177u >> _15469) & 3u);
                        uint _15500 = WaveReadLaneAt(_7976, _15499);
                        uint _15501 = WaveReadLaneAt(_15491, _15473);
                        precise float _15503 = _8008 * _15490;
                        uint _15511 = _15472 | ((78u >> _15469) & 3u);
                        uint _15512 = WaveReadLaneAt(_7976, _15511);
                        uint _15513 = WaveReadLaneAt(_15491, _15499);
                        precise float _15515 = 1.0f - abs(mad(mad(_924, _15397, mad(_922, _15398, _15399)), (_15479 || (_15443 == 0.0f)) ? 0.0f : _15486, mad(mad(_924, _15379, mad(_922, _15380, _15381)), ((_15461 == 0.0f) || _15479) ? 0.0f : _15482, ((_15465 == 0.0f) || (_15481 == 0.0f)) ? 0.0f : _15492)));
                        precise float _15516 = _15515 * _15515;
                        float _15518 = (_15515 == 0.0f) ? 0.0f : _15516;
                        uint _15526 = WaveReadLaneAt(_15491, _15511);
                        uint _15527 = _15455 ? 1092616192u : asuint(mad(5.0f, _15518, 1.0f));
                        uint4 _15531 = WaveActiveBallot(_15412);
                        uint _15533 = countbits(_15531.x);
                        uint _15550;
                        if (_15533 != 0u)
                        {
                            precise float _15537 = 1.0f / (((_8008 == 0.0f) || (_15490 == 0.0f)) ? 0.0f : _15503);
                            precise float _15539 = 1.0f / float(_15533 & 255u);
                            float _15542 = WaveActiveSum(asfloat(_15412 ? asuint(_15537) : 0u));
                            precise float _15543 = _15542 * _15539;
                            precise float _15548 = 1.0f / (((_15542 == 0.0f) || (_15539 == 0.0f)) ? 0.0f : _15543);
                            _15550 = asuint(_15548);
                        }
                        else
                        {
                            _15550 = 0u;
                        }
                        uint _15554 = min((((_104 + 160u) >> 5u) << 2u), 2147483584u);
                        uint _15556 = (_507 || _7981) ? 1065353216u : 1082130432u;
                        uint _16210;
                        uint _16211;
                        if (_15460)
                        {
                            _16210 = 0u;
                            _16211 = _7976;
                        }
                        else
                        {
                            uint _15577 = asuint(asfloat(table_lists.Load<uint>((min(((_104 >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                            uint _15578 = min(_15577, NULL_SLOT);
                            uint _15587 = asuint(asfloat(view_shifts.Load<uint>((min((min(_15577, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                            uint _15592 = asuint(asfloat(table_lists.Load<uint>((_137 >> 2u) * 4 + 0)));
                            uint _15593 = min(_15592, NULL_SLOT);
                            uint _15602 = asuint(asfloat(view_shifts.Load<uint>((min((min(_15592, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                            float4 _15603 = heap_Texture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((min((((_104 + 256u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0))), NULL_SLOT)).Load(int3(uint2(_405, _406), 0u));
                            uint _15607 = 272u + _15587;
                            uint _15615 = 276u + _15587;
                            uint _15623 = 280u + _15587;
                            uint _15631 = 68u + _15602;
                            float _15638 = asfloat(heap_ByteAddressBuffer(_15593).Load<uint>((min(((_15631 < _15602) ? 68u : _15631), 2147483584u) >> 2u) * 4 + 0));
                            uint _15639 = 72u + _15602;
                            float _15646 = asfloat(heap_ByteAddressBuffer(_15593).Load<uint>((min(((_15639 < _15602) ? 72u : _15639), 2147483584u) >> 2u) * 4 + 0));
                            uint _15647 = 76u + _15602;
                            float _15654 = asfloat(heap_ByteAddressBuffer(_15593).Load<uint>((min(((_15647 < _15602) ? 76u : _15647), 2147483584u) >> 2u) * 4 + 0));
                            uint _15655 = 80u + _15602;
                            float _15662 = asfloat(heap_ByteAddressBuffer(_15593).Load<uint>((min(((_15655 < _15602) ? 80u : _15655), 2147483584u) >> 2u) * 4 + 0));
                            precise float _15663 = 1.0f / _15638;
                            precise float _15664 = 1.0f / _15646;
                            precise float _15665 = _15603.x + _440;
                            precise float _15666 = _15603.y + _439;
                            precise float _15667 = _15654 * _15665;
                            bool _15668 = _15654 == 0.0f;
                            float _15671 = (_15668 || (_15665 == 0.0f)) ? 0.0f : _15667;
                            precise float _15672 = _15662 * _15666;
                            bool _15673 = _15662 == 0.0f;
                            float _15676 = (_15673 || (_15666 == 0.0f)) ? 0.0f : _15672;
                            float _15677 = mad(_15638, _15671, -0.5f);
                            float _15678 = mad(_15646, _15676, -0.5f);
                            float _15679 = mad(_15671, 2.0f, -1.0f);
                            float _15684 = frac(_15678);
                            float _15686 = (_15684 >= 1.0f) ? 0.999999940395355224609375f : _15684;
                            bool _15688 = abs(mad(_15676, 2.0f, -1.0f)) < 1.0f;
                            bool _15690 = abs(_15679) < 1.0f;
                            precise float _15691 = 1.0f + floor(_15677);
                            precise float _15692 = 1.0f + floor(_15678);
                            precise float _15693 = 1.0f - _15686;
                            precise float _15694 = _15691 * _15663;
                            bool _15695 = _15691 == 0.0f;
                            precise float _15699 = _15692 * _15664;
                            bool _15700 = _15692 == 0.0f;
                            bool _15701 = _15664 == 0.0f;
                            float4 _15715 = heap_Texture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((_15554 >> 2u) * 4 + 0))), NULL_SLOT)).GatherRed(_61, float2((_15695 || (_15663 == 0.0f)) ? 0.0f : _15694, (_15700 || _15701) ? 0.0f : _15699));
                            uint _15717 = asuint(_15715.x);
                            uint _15719 = asuint(_15715.y);
                            uint _15721 = asuint(_15715.z);
                            uint _15723 = asuint(_15715.w);
                            float _15724 = frac(_15677);
                            float _15726 = (_15724 >= 1.0f) ? 0.999999940395355224609375f : _15724;
                            precise float _15727 = 1.0f - _15726;
                            precise float _15728 = _15686 * _15726;
                            bool _15729 = _15686 == 0.0f;
                            bool _15730 = _15726 == 0.0f;
                            float _15732 = (_15729 || _15730) ? 0.0f : _15728;
                            precise float _15733 = _15693 * _15726;
                            bool _15734 = _15693 == 0.0f;
                            float _15736 = (_15734 || _15730) ? 0.0f : _15733;
                            precise float _15737 = _15693 * _15727;
                            bool _15738 = _15727 == 0.0f;
                            float _15740 = (_15734 || _15738) ? 0.0f : _15737;
                            precise float _15741 = _15727 * _15686;
                            float _15743 = (_15738 || _15729) ? 0.0f : _15741;
                            float _15745 = float(_15723 & 255u);
                            float _15747 = float(_15719 & 255u);
                            float _15749 = float(_15721 & 255u);
                            float _15751 = float(_15717 & 255u);
                            uint _15753 = (_15723 >> 8u) & 15u;
                            uint _15755 = (_15721 >> 8u) & 15u;
                            precise float _15756 = 0.0039215688593685626983642578125f * _15747;
                            float _15759 = (_15747 == 0.0f) ? 0.0f : _15756;
                            precise float _15760 = 0.0039215688593685626983642578125f * _15749;
                            float _15762 = (_15749 == 0.0f) ? 0.0f : _15760;
                            uint _15764 = (_15719 >> 8u) & 15u;
                            precise float _15765 = 0.0039215688593685626983642578125f * _15745;
                            float _15767 = (_15745 == 0.0f) ? 0.0f : _15765;
                            uint _15769 = (_15717 >> 8u) & 15u;
                            precise float _15770 = 0.0039215688593685626983642578125f * _15751;
                            float _15772 = (_15751 == 0.0f) ? 0.0f : _15770;
                            float _15776 = float(_15755 & 255u);
                            precise float _15777 = _15767 * _15767;
                            precise float _15782 = _15772 * _15772;
                            precise float _15787 = _15762 * _15762;
                            float _15789 = (_15762 == 0.0f) ? 0.0f : _15787;
                            precise float _15790 = _15759 * _15759;
                            uint _36107;
                            uint _36109;
                            if (_15688 ? (!_15690) : true)
                            {
                                _36107 = 1065353216u;
                                _36109 = _7976;
                            }
                            else
                            {
                                precise float _15807 = _439 + _439;
                                precise float _15808 = _440 + _440;
                                precise float _15809 = _15654 * _15691;
                                precise float _15812 = _15662 * _15692;
                                precise float _15816 = (-0.0f) - _15807;
                                float _15817 = mad(_15816, _15662, 1.0f);
                                float _15818 = mad(_15808, _15654, -1.0f);
                                uint _15823 = asuint(asfloat(table_lists.Load<uint>((_137 >> 2u) * 4 + 0)));
                                uint _15824 = min(_15823, NULL_SLOT);
                                uint _15833 = asuint(asfloat(view_shifts.Load<uint>((min((min(_15823, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                                precise float _15834 = 1.0f - mad(_15662, _15666, _15676);
                                float _15838 = mad(_15818, _15361, mad(_15817, _15362, _15363));
                                float _15850 = mad(_15818, _15379, mad(_15817, _15380, _15381));
                                float4 _15853 = heap_Texture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((min((((_104 + 224u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0))), NULL_SLOT)).GatherRed(_61, float2((_15668 || _15695) ? 0.0f : _15809, (_15673 || _15700) ? 0.0f : _15812));
                                float _15858 = mad(_15818, _15397, mad(_15817, _15398, _15399));
                                precise float _15861 = ((((1065353216u | _15527) & 2147483647u) == 0u) ? asfloat(1065353216u & _15527) : max(1.0f, asfloat(_15527))) * asfloat(_507 ? 1077936128u : 1099956224u);
                                uint _15868 = asuint(asfloat(table_lists.Load<uint>((_166 >> 2u) * 4 + 0)));
                                bool _15870 = (_15868 >> 31u) != 0u;
                                uint _15873 = _15870 ? (_15868 << 4u) : 0u;
                                uint _15874 = min((_15870 ? HEAP_VIEW_SLOT : _15868), NULL_SLOT);
                                uint _15877 = min(_15873, 2147483584u) >> 2u;
                                float3 _15887 = asfloat(uint3(heap_ByteAddressBuffer(_15874).Load<uint>(_15877 * 4 + 0), heap_ByteAddressBuffer(_15874).Load<uint>((_15877 + 1u) * 4 + 0), heap_ByteAddressBuffer(_15874).Load<uint>((_15877 + 2u) * 4 + 0)));
                                uint _15893 = min((_15873 + 16u), 2147483584u) >> 2u;
                                float3 _15903 = asfloat(uint3(heap_ByteAddressBuffer(_15874).Load<uint>(_15893 * 4 + 0), heap_ByteAddressBuffer(_15874).Load<uint>((_15893 + 1u) * 4 + 0), heap_ByteAddressBuffer(_15874).Load<uint>((_15893 + 2u) * 4 + 0)));
                                uint _15909 = min((_15873 + 32u), 2147483584u) >> 2u;
                                float3 _15919 = asfloat(uint3(heap_ByteAddressBuffer(_15874).Load<uint>(_15909 * 4 + 0), heap_ByteAddressBuffer(_15874).Load<uint>((_15909 + 1u) * 4 + 0), heap_ByteAddressBuffer(_15874).Load<uint>((_15909 + 2u) * 4 + 0)));
                                uint _15925 = min((_15873 + 48u), 2147483584u) >> 2u;
                                float3 _15935 = asfloat(uint3(heap_ByteAddressBuffer(_15874).Load<uint>(_15925 * 4 + 0), heap_ByteAddressBuffer(_15874).Load<uint>((_15925 + 1u) * 4 + 0), heap_ByteAddressBuffer(_15874).Load<uint>((_15925 + 2u) * 4 + 0)));
                                float _15936 = _15935.x;
                                float _15937 = _15935.y;
                                float _15938 = _15935.z;
                                uint _15939 = 4u + _15833;
                                float _15946 = asfloat(heap_ByteAddressBuffer(_15824).Load<uint>((min(((_15939 < _15833) ? 4u : _15939), 2147483584u) >> 2u) * 4 + 0));
                                precise float _15950 = _1101 * _15946;
                                precise float _15955 = (((_1101 == 0.0f) || (_15946 == 0.0f)) ? 0.0f : _15950) * 2.0f;
                                float _15956 = mad(_15903.x, _15679, mad(_15903.y, _15834, _15903.z));
                                float _15957 = mad(_15887.x, _15679, mad(_15887.y, _15834, _15887.z));
                                float _15958 = mad(_15919.x, _15679, mad(_15919.y, _15834, _15919.z));
                                precise float _15959 = _15955 * _15664;
                                float _15962 = ((_15955 == 0.0f) || _15701) ? 0.0f : _15959;
                                precise float _15963 = _15861 * _15962;
                                float _15967 = ((_15861 == 0.0f) || (_15962 == 0.0f)) ? 0.0f : _15963;
                                float _15968 = abs(_15853.z);
                                precise float _15969 = _15956 * _15968;
                                bool _15970 = _15956 == 0.0f;
                                bool _15971 = _15968 == 0.0f;
                                float _15974 = abs(_15853.w);
                                precise float _15975 = _15956 * _15974;
                                bool _15976 = _15974 == 0.0f;
                                float _15979 = abs(_15853.x);
                                precise float _15980 = _15956 * _15979;
                                bool _15981 = _15979 == 0.0f;
                                float _15984 = abs(_15853.y);
                                precise float _15985 = _15956 * _15984;
                                bool _15986 = _15984 == 0.0f;
                                precise float _15989 = _15957 * _15968;
                                bool _15990 = _15957 == 0.0f;
                                precise float _15993 = (-0.0f) - ((_15970 || _15971) ? 0.0f : _15969);
                                precise float _15995 = _15957 * _15979;
                                precise float _15998 = _15957 * _15974;
                                precise float _16001 = _15957 * _15984;
                                precise float _16004 = (-0.0f) - ((_15970 || _15986) ? 0.0f : _15985);
                                precise float _16006 = _15958 * _15974;
                                bool _16007 = _15958 == 0.0f;
                                precise float _16010 = _15958 * _15968;
                                precise float _16013 = _15958 * _15979;
                                precise float _16016 = _15958 * _15984;
                                precise float _16019 = (-0.0f) - ((_15990 || _15981) ? 0.0f : _15995);
                                precise float _16021 = (-0.0f) - ((_15970 || _15976) ? 0.0f : _15975);
                                precise float _16023 = (-0.0f) - ((_15990 || _15971) ? 0.0f : _15989);
                                precise float _16025 = (-0.0f) - ((_15970 || _15981) ? 0.0f : _15980);
                                precise float _16027 = _15937 + mad(_15838, _1101, _15993);
                                precise float _16028 = (-0.0f) - ((_15990 || _15986) ? 0.0f : _16001);
                                precise float _16030 = _15937 + mad(_15838, _1101, _16004);
                                precise float _16031 = (-0.0f) - ((_15990 || _15976) ? 0.0f : _15998);
                                precise float _16033 = (-0.0f) - ((_16007 || _15976) ? 0.0f : _16006);
                                precise float _16035 = (-0.0f) - ((_16007 || _15971) ? 0.0f : _16010);
                                precise float _16037 = (-0.0f) - ((_16007 || _15981) ? 0.0f : _16013);
                                precise float _16039 = (-0.0f) - ((_16007 || _15986) ? 0.0f : _16016);
                                precise float _16041 = _15937 + mad(_15838, _1101, _16021);
                                precise float _16042 = _15937 + mad(_15838, _1101, _16025);
                                precise float _16043 = _15936 + mad(_15850, _1101, _16023);
                                precise float _16044 = (-0.0f) - asfloat(heap_ByteAddressBuffer(_15578).Load<uint>((min(((_15615 < _15587) ? 276u : _15615), 2147483584u) >> 2u) * 4 + 0));
                                precise float _16045 = _16044 * _16027;
                                bool _16046 = _16044 == 0.0f;
                                bool _16047 = _16027 == 0.0f;
                                precise float _16050 = _16027 * _16027;
                                precise float _16052 = _16044 * _16030;
                                bool _16053 = _16030 == 0.0f;
                                precise float _16056 = _15936 + mad(_15850, _1101, _16028);
                                precise float _16057 = _16030 * _16030;
                                precise float _16059 = _16044 * _16041;
                                bool _16060 = _16041 == 0.0f;
                                precise float _16063 = _15936 + mad(_15850, _1101, _16031);
                                precise float _16064 = _16041 * _16041;
                                precise float _16066 = _15938 + mad(_15858, _1101, _16035);
                                precise float _16067 = (-0.0f) - asfloat(heap_ByteAddressBuffer(_15578).Load<uint>((min(((_15607 < _15587) ? 272u : _15607), 2147483584u) >> 2u) * 4 + 0));
                                precise float _16070 = _16044 * _16042;
                                bool _16071 = _16042 == 0.0f;
                                precise float _16074 = _15936 + mad(_15850, _1101, _16019);
                                precise float _16075 = _16042 * _16042;
                                precise float _16077 = _15938 + mad(_15858, _1101, _16039);
                                precise float _16080 = _15938 + mad(_15858, _1101, _16033);
                                precise float _16083 = (-0.0f) - asfloat(heap_ByteAddressBuffer(_15578).Load<uint>((min(((_15623 < _15587) ? 280u : _15623), 2147483584u) >> 2u) * 4 + 0));
                                float _16084 = mad(_16083, _16066, mad(_16067, _16043, (_16046 || _16047) ? 0.0f : _16045));
                                precise float _16086 = _15938 + mad(_15858, _1101, _16037);
                                float _16089 = mad(_16083, _16077, mad(_16067, _16056, (_16046 || _16053) ? 0.0f : _16052));
                                precise float _16091 = (-0.0f) - _16084;
                                float _16093 = mad(_16083, _16080, mad(_16067, _16063, (_16046 || _16060) ? 0.0f : _16059));
                                float _16095 = mad(_16083, _16086, mad(_16067, _16074, (_16046 || _16071) ? 0.0f : _16070));
                                precise float _16097 = (-0.0f) - _16089;
                                precise float _16100 = (-0.0f) - _16093;
                                precise float _16102 = (-0.0f) - _16095;
                                float _16114 = asfloat((_15688 && (_15690 && ((0u != _15755) && (sqrt(mad(_16091, _16084, mad(_16066, _16066, mad(_16043, _16043, _16047 ? 0.0f : _16050)))) < _15967)))) ? 1065353216u : 0u);
                                precise float _16115 = _15736 * _16114;
                                float _16119 = ((_15736 == 0.0f) || (_16114 == 0.0f)) ? 0.0f : _16115;
                                float _16129 = asfloat((_15688 && (_15690 && ((0u != _15764) && (sqrt(mad(_16097, _16089, mad(_16077, _16077, mad(_16056, _16056, _16053 ? 0.0f : _16057)))) < _15967)))) ? 1065353216u : 0u);
                                precise float _16130 = _15732 * _16129;
                                float _16134 = ((_15732 == 0.0f) || (_16129 == 0.0f)) ? 0.0f : _16130;
                                float _16139 = asfloat((_15688 && (_15690 && ((0u != _15753) && (sqrt(mad(_16100, _16093, mad(_16080, _16080, mad(_16063, _16063, _16060 ? 0.0f : _16064)))) < _15967)))) ? 1065353216u : 0u);
                                precise float _16141 = _15740 * _16139;
                                float _16145 = ((_15740 == 0.0f) || (_16139 == 0.0f)) ? 0.0f : _16141;
                                float _16146 = asfloat((_15688 && (_15690 && ((0u != _15769) && (sqrt(mad(_16102, _16095, mad(_16086, _16086, mad(_16074, _16074, _16071 ? 0.0f : _16075)))) < _15967)))) ? 1065353216u : 0u);
                                precise float _16148 = _15743 * _16146;
                                float _16152 = ((_15743 == 0.0f) || (_16146 == 0.0f)) ? 0.0f : _16148;
                                precise float _16153 = mad(_15740, _16139, _16119) + mad(_15743, _16146, _16134);
                                uint _36106;
                                uint _36108;
                                if (9.9999997473787516355514526367188e-05f < _16153)
                                {
                                    precise float _16156 = 1.0f / _16153;
                                    precise float _16157 = _16156 * _16119;
                                    bool _16158 = _16156 == 0.0f;
                                    float _16161 = (_16158 || (_16119 == 0.0f)) ? 0.0f : _16157;
                                    precise float _16162 = _16156 * _16145;
                                    float _16165 = (_16158 || (_16145 == 0.0f)) ? 0.0f : _16162;
                                    precise float _16166 = _16156 * _16134;
                                    float _16169 = (_16158 || (_16134 == 0.0f)) ? 0.0f : _16166;
                                    precise float _16170 = _16156 * _16152;
                                    float _16173 = (_16158 || (_16152 == 0.0f)) ? 0.0f : _16170;
                                    precise float _16174 = _15776 * _16161;
                                    bool _16176 = _16161 == 0.0f;
                                    precise float _16179 = _15789 * _16161;
                                    float _16188 = mad((_15772 == 0.0f) ? 0.0f : _15782, _16173, mad((_15759 == 0.0f) ? 0.0f : _15790, _16169, mad((_15767 == 0.0f) ? 0.0f : _15777, _16165, ((_15789 == 0.0f) || _16176) ? 0.0f : _16179)));
                                    precise float _16189 = 1.0f + mad(float(_15769 & 255u), _16173, mad(float(_15764 & 255u), _16169, mad(float(_15753 & 255u), _16165, ((_15776 == 0.0f) || _16176) ? 0.0f : _16174)));
                                    precise float _16191 = _8072 - _16188;
                                    uint _16194 = asuint(_16189) | _15556;
                                    float _16198 = ((_16194 & 2147483647u) == 0u) ? asfloat(_16194) : min(_16189, asfloat(_15556));
                                    uint _16199 = asuint(_16198);
                                    precise float _16207 = 1.0f / ((((1065353216u | _16199) & 2147483647u) == 0u) ? asfloat(1065353216u & _16199) : max(1.0f, _16198));
                                    _36106 = _16199;
                                    _36108 = asuint(mad(_16207, _16191, _16188));
                                }
                                else
                                {
                                    _36106 = 1065353216u;
                                    _36108 = _7976;
                                }
                                _36107 = _36106;
                                _36109 = _36108;
                            }
                            _16210 = _36107;
                            _16211 = _36109;
                        }
                        uint _16216 = min((((_104 + 352u) >> 5u) << 2u), 2147483584u);
                        float _16217 = asfloat(_16210);
                        float _16218 = WaveActiveMin(_16217);
                        uint _16219 = asuint(_16218);
                        bool _16227 = 0u == _15316;
                        precise float _16228 = 1.0f / ((((_16219 | 1065353216u) & 2147483647u) == 0u) ? asfloat(_16219 & 1065353216u) : max(_16218, 1.0f));
                        float _16230 = asfloat(_15550);
                        precise float _16231 = _16230 + _16230;
                        uint _16232 = asuint(_16231);
                        precise float _16233 = 0.5f + _16217;
                        uint _16236 = uint(_16233);
                        uint _16237 = _16227 ? ((_7991 && (0u != _890)) ? _16232 : _15550) : _16232;
                        float _16248 = (((1073741824u | _16237) & 2147483647u) == 0u) ? asfloat(1073741824u & _16237) : max(2.0f, asfloat(_16237));
                        precise float _16249 = _16228 * _16248;
                        uint _16255 = WaveReadLaneFirst(asuint(((_16228 == 0.0f) || (_16248 == 0.0f)) ? 0.0f : _16249));
                        bool _16266 = !_8082;
                        bool _16270 = _223 ? (_7991 ? false : _16266) : (_7991 ? false : (_8074 && _16266));
                        uint _16275 = (0.000244140625f <= asfloat(_16211)) ? _16211 : 0u;
                        uint _16276 = WaveReadLaneFirst(_16275);
                        float _16277 = asfloat(_16275);
                        uint4 _16282 = WaveActiveBallot(!(asfloat(_16276) == _16277));
                        bool _16287 = ((countbits(_16282.x) != 0u) ? 0u : 1u) != 0u;
                        heap_RWTexture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((_16216 >> 2u) * 4 + 0))), NULL_SLOT))[uint2(_405, _406)] = asfloat((((15u < _16236) ? 15u : _16236) << 8u) | uint(mad(255.0f, sqrt(_16277), 0.5f))).xxxx;
                        uint _16310 = asuint(asfloat(table_lists.Load<uint>((_137 >> 2u) * 4 + 0)));
                        uint _16311 = min(_16310, NULL_SLOT);
                        uint _16320 = asuint(asfloat(view_shifts.Load<uint>((min((min(_16310, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                        uint _16343 = asuint(heap_Texture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((_287 >> 2u) * 4 + 0))), NULL_SLOT)).Load(int3(uint2(_500, _501), 0u)).y);
                        uint _16344 = 4u + _16320;
                        float _16351 = asfloat(heap_ByteAddressBuffer(_16311).Load<uint>((min(((_16344 < _16320) ? 4u : _16344), 2147483584u) >> 2u) * 4 + 0));
                        uint _16352 = 8u + _16320;
                        float _16359 = asfloat(heap_ByteAddressBuffer(_16311).Load<uint>((min(((_16352 < _16320) ? 8u : _16352), 2147483584u) >> 2u) * 4 + 0));
                        uint _16360 = 12u + _16320;
                        precise float _16368 = asfloat(heap_ByteAddressBuffer(_16311).Load<uint>((min(((_16360 < _16320) ? 12u : _16360), 2147483584u) >> 2u) * 4 + 0)) + 1.0f;
                        precise float _16369 = _16368 - heap_Texture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((_273 >> 2u) * 4 + 0))), NULL_SLOT)).Load(int3(uint2(_500, _501), 0u)).x;
                        uint _16372 = 7u & _16343;
                        precise float _16373 = 1.0f / _16369;
                        uint _16374 = 1u & (_16343 >> 6u);
                        precise float _16378 = _16359 * _16373;
                        float _16382 = ((_16359 == 0.0f) || (_16373 == 0.0f)) ? 0.0f : _16378;
                        precise float _16385 = (-0.0f) - _16382;
                        float _16386 = ((1u == (3u & _16343)) || ((2u == _16372) || (1u == _16374))) ? _16385 : _16382;
                        uint _16448;
                        uint _16449;
                        uint _16450;
                        if (_15460)
                        {
                            uint _36103;
                            uint _36105;
                            if (_16270)
                            {
                                _36103 = _15317;
                                _36105 = 0u;
                            }
                            else
                            {
                                precise float _16388 = 1.0f / abs(_16386);
                                precise float _16389 = (-0.0f) - _1101;
                                float _16390 = mad(_16389, _16388, 1.0f);
                                bool _16393 = 0.0199999995529651641845703125f > abs(_16390);
                                bool _16395 = _8082 && _16393;
                                bool _16399 = _223 ? (_7991 ? _16393 : _16395) : (_7991 ? _16393 : (_8074 ? _16395 : _16393));
                                bool _16403 = _16393 && (0.0f > _16386);
                                bool _16404 = _8082 && _16403;
                                bool _16411 = _16393 && (0.0f < _16386);
                                bool _16412 = _8082 && _16411;
                                bool _16421 = _16393 && (0.0f < _498);
                                bool _16422 = _8082 && _16421;
                                bool _16431 = _16393 && ((_16399 ? ((_16399 ? ((_223 ? (_7991 ? _16403 : _16404) : (_7991 ? _16403 : (_8074 ? _16404 : _16403))) ? 4294967295u : 0u) : 4294967295u) + uint(_223 ? (_7991 ? _16411 : _16412) : (_7991 ? _16411 : (_8074 ? _16412 : _16411)))) : 4294967295u) != (_16399 ? ((_16399 ? (_507 ? 4294967295u : 0u) : asuint(_16390)) + uint(_223 ? (_7991 ? _16421 : _16422) : (_7991 ? _16421 : (_8074 ? _16422 : _16421)))) : _499));
                                bool _16432 = _8082 && _16431;
                                bool _16439 = 4294967295u == (_16399 ? ((_223 ? (_7991 ? _16431 : _16432) : (_7991 ? _16431 : (_8074 ? _16432 : _16431))) ? 4294967295u : 0u) : 4294967295u);
                                bool _16440 = _8082 && _16439;
                                _36103 = _7976;
                                _36105 = uint(_223 ? (_7991 ? _16439 : _16440) : (_7991 ? _16439 : (_8074 ? _16440 : _16439)));
                            }
                            _16448 = _36103;
                            _16449 = 0u;
                            _16450 = _36105;
                        }
                        else
                        {
                            _16448 = _16372;
                            _16449 = _499;
                            _16450 = _16374;
                        }
                        uint _17222;
                        uint _17223;
                        uint _17224;
                        if (_15460)
                        {
                            _17222 = _16448;
                            _17223 = _16449;
                            _17224 = _16450;
                        }
                        else
                        {
                            uint _16471 = asuint(asfloat(table_lists.Load<uint>((min(((_104 >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                            uint _16472 = min(_16471, NULL_SLOT);
                            uint _16481 = asuint(asfloat(view_shifts.Load<uint>((min((min(_16471, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                            uint _16486 = asuint(asfloat(table_lists.Load<uint>((_137 >> 2u) * 4 + 0)));
                            uint _16487 = min(_16486, NULL_SLOT);
                            uint _16496 = asuint(asfloat(view_shifts.Load<uint>((min((min(_16486, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                            precise float _16498 = 0.5f + float(_501);
                            precise float _16499 = 0.5f + float(_500);
                            uint _16500 = _16270 ? _15317 : _7976;
                            float4 _16501 = heap_Texture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((min((((_104 + 256u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0))), NULL_SLOT)).Load(int3(uint2(_500, _501), 0u));
                            uint _16505 = 272u + _16481;
                            uint _16513 = 276u + _16481;
                            uint _16521 = 280u + _16481;
                            uint _16529 = 68u + _16496;
                            float _16536 = asfloat(heap_ByteAddressBuffer(_16487).Load<uint>((min(((_16529 < _16496) ? 68u : _16529), 2147483584u) >> 2u) * 4 + 0));
                            uint _16537 = 72u + _16496;
                            float _16544 = asfloat(heap_ByteAddressBuffer(_16487).Load<uint>((min(((_16537 < _16496) ? 72u : _16537), 2147483584u) >> 2u) * 4 + 0));
                            uint _16545 = 76u + _16496;
                            float _16552 = asfloat(heap_ByteAddressBuffer(_16487).Load<uint>((min(((_16545 < _16496) ? 76u : _16545), 2147483584u) >> 2u) * 4 + 0));
                            uint _16553 = 80u + _16496;
                            float _16560 = asfloat(heap_ByteAddressBuffer(_16487).Load<uint>((min(((_16553 < _16496) ? 80u : _16553), 2147483584u) >> 2u) * 4 + 0));
                            precise float _16561 = 1.0f / _16536;
                            precise float _16562 = 1.0f / _16544;
                            precise float _16563 = _16501.x + _16499;
                            precise float _16564 = _16501.y + _16498;
                            precise float _16565 = _16552 * _16563;
                            bool _16566 = _16552 == 0.0f;
                            float _16569 = (_16566 || (_16563 == 0.0f)) ? 0.0f : _16565;
                            precise float _16570 = _16560 * _16564;
                            bool _16571 = _16560 == 0.0f;
                            float _16574 = (_16571 || (_16564 == 0.0f)) ? 0.0f : _16570;
                            float _16575 = mad(_16536, _16569, -0.5f);
                            float _16576 = mad(_16544, _16574, -0.5f);
                            float _16577 = mad(_16569, 2.0f, -1.0f);
                            float _16582 = frac(_16576);
                            float _16584 = (_16582 >= 1.0f) ? 0.999999940395355224609375f : _16582;
                            bool _16586 = abs(mad(_16574, 2.0f, -1.0f)) < 1.0f;
                            bool _16588 = abs(_16577) < 1.0f;
                            precise float _16589 = 1.0f + floor(_16575);
                            precise float _16590 = 1.0f + floor(_16576);
                            precise float _16591 = 1.0f - _16584;
                            precise float _16592 = _16589 * _16561;
                            bool _16593 = _16589 == 0.0f;
                            precise float _16597 = _16590 * _16562;
                            bool _16598 = _16590 == 0.0f;
                            bool _16599 = _16562 == 0.0f;
                            float4 _16613 = heap_Texture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((_15554 >> 2u) * 4 + 0))), NULL_SLOT)).GatherRed(_61, float2((_16593 || (_16561 == 0.0f)) ? 0.0f : _16592, (_16598 || _16599) ? 0.0f : _16597));
                            uint _16615 = asuint(_16613.x);
                            uint _16617 = asuint(_16613.y);
                            uint _16619 = asuint(_16613.z);
                            uint _16621 = asuint(_16613.w);
                            float _16622 = frac(_16575);
                            float _16624 = (_16622 >= 1.0f) ? 0.999999940395355224609375f : _16622;
                            precise float _16625 = 1.0f - _16624;
                            precise float _16626 = _16584 * _16624;
                            bool _16627 = _16584 == 0.0f;
                            bool _16628 = _16624 == 0.0f;
                            float _16630 = (_16627 || _16628) ? 0.0f : _16626;
                            precise float _16631 = _16591 * _16624;
                            bool _16632 = _16591 == 0.0f;
                            float _16634 = (_16632 || _16628) ? 0.0f : _16631;
                            precise float _16635 = _16591 * _16625;
                            bool _16636 = _16625 == 0.0f;
                            float _16638 = (_16632 || _16636) ? 0.0f : _16635;
                            precise float _16639 = _16625 * _16584;
                            float _16641 = (_16636 || _16627) ? 0.0f : _16639;
                            float _16643 = float(_16621 & 255u);
                            float _16645 = float(_16619 & 255u);
                            float _16647 = float(_16615 & 255u);
                            float _16649 = float(_16617 & 255u);
                            uint _16651 = (_16619 >> 8u) & 15u;
                            precise float _16652 = 0.0039215688593685626983642578125f * _16643;
                            float _16654 = (_16643 == 0.0f) ? 0.0f : _16652;
                            uint _16656 = (_16615 >> 8u) & 15u;
                            uint _16658 = (_16617 >> 8u) & 15u;
                            precise float _16659 = 0.0039215688593685626983642578125f * _16645;
                            float _16661 = (_16645 == 0.0f) ? 0.0f : _16659;
                            uint _16663 = (_16621 >> 8u) & 15u;
                            precise float _16664 = 0.0039215688593685626983642578125f * _16647;
                            float _16666 = (_16647 == 0.0f) ? 0.0f : _16664;
                            precise float _16667 = 0.0039215688593685626983642578125f * _16649;
                            float _16669 = (_16649 == 0.0f) ? 0.0f : _16667;
                            float _16671 = float(_16651 & 255u);
                            precise float _16672 = _16661 * _16661;
                            float _16674 = (_16661 == 0.0f) ? 0.0f : _16672;
                            precise float _16677 = _16666 * _16666;
                            precise float _16684 = _16654 * _16654;
                            precise float _16687 = _16669 * _16669;
                            uint _17190;
                            uint _17191;
                            uint _17192;
                            uint _17193;
                            if (_16586 ? (!_16588) : true)
                            {
                                _17190 = _16500;
                                _17191 = 1065353216u;
                                _17192 = _15556;
                                _17193 = 4294967295u;
                            }
                            else
                            {
                                precise float _16704 = _16552 * _16589;
                                precise float _16707 = _16351 + _16351;
                                precise float _16708 = 1.0f - mad(_16560, _16564, _16574);
                                precise float _16709 = _16560 * _16590;
                                float _16713 = abs(_16386);
                                precise float _16714 = _16713 * _16707;
                                float _16718 = ((_16713 == 0.0f) || (_16707 == 0.0f)) ? 0.0f : _16714;
                                uint _16724 = asuint(asfloat(table_lists.Load<uint>((_137 >> 2u) * 4 + 0)));
                                uint _16725 = min(_16724, NULL_SLOT);
                                uint _16734 = asuint(asfloat(view_shifts.Load<uint>((min((min(_16724, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                                precise float _16739 = _16718 * _16562;
                                float _16742 = ((_16718 == 0.0f) || _16599) ? 0.0f : _16739;
                                precise float _16743 = _16498 + _16498;
                                precise float _16752 = _16499 + _16499;
                                float4 _16757 = heap_Texture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((min((((_104 + 224u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0))), NULL_SLOT)).GatherRed(_61, float2((_16566 || _16593) ? 0.0f : _16704, (_16571 || _16598) ? 0.0f : _16709));
                                precise float _16763 = ((((1065353216u | _15527) & 2147483647u) == 0u) ? asfloat(1065353216u & _15527) : max(1.0f, asfloat(_15527))) * asfloat((_16586 && (_16588 && (0.0f > _16386))) ? 1077936128u : 1099956224u);
                                precise float _16764 = (-0.0f) - _16743;
                                float _16765 = mad(_16764, _16560, 1.0f);
                                float _16766 = mad(_16752, _16552, -1.0f);
                                precise float _16767 = _16763 * _16742;
                                float _16771 = ((_16763 == 0.0f) || (_16742 == 0.0f)) ? 0.0f : _16767;
                                uint _16776 = asuint(asfloat(table_lists.Load<uint>((_166 >> 2u) * 4 + 0)));
                                bool _16778 = (_16776 >> 31u) != 0u;
                                uint _16781 = _16778 ? (_16776 << 4u) : 0u;
                                uint _16782 = min((_16778 ? HEAP_VIEW_SLOT : _16776), NULL_SLOT);
                                uint _16785 = min(_16781, 2147483584u) >> 2u;
                                float3 _16795 = asfloat(uint3(heap_ByteAddressBuffer(_16782).Load<uint>(_16785 * 4 + 0), heap_ByteAddressBuffer(_16782).Load<uint>((_16785 + 1u) * 4 + 0), heap_ByteAddressBuffer(_16782).Load<uint>((_16785 + 2u) * 4 + 0)));
                                uint _16801 = min((_16781 + 16u), 2147483584u) >> 2u;
                                float3 _16811 = asfloat(uint3(heap_ByteAddressBuffer(_16782).Load<uint>(_16801 * 4 + 0), heap_ByteAddressBuffer(_16782).Load<uint>((_16801 + 1u) * 4 + 0), heap_ByteAddressBuffer(_16782).Load<uint>((_16801 + 2u) * 4 + 0)));
                                uint _16817 = min((_16781 + 32u), 2147483584u) >> 2u;
                                float3 _16827 = asfloat(uint3(heap_ByteAddressBuffer(_16782).Load<uint>(_16817 * 4 + 0), heap_ByteAddressBuffer(_16782).Load<uint>((_16817 + 1u) * 4 + 0), heap_ByteAddressBuffer(_16782).Load<uint>((_16817 + 2u) * 4 + 0)));
                                uint _16833 = min((_16781 + 48u), 2147483584u) >> 2u;
                                float3 _16843 = asfloat(uint3(heap_ByteAddressBuffer(_16782).Load<uint>(_16833 * 4 + 0), heap_ByteAddressBuffer(_16782).Load<uint>((_16833 + 1u) * 4 + 0), heap_ByteAddressBuffer(_16782).Load<uint>((_16833 + 2u) * 4 + 0)));
                                float _16844 = _16843.x;
                                float _16845 = _16843.y;
                                float _16846 = _16843.z;
                                uint _16847 = 16u + _16734;
                                uint _16855 = 20u + _16734;
                                uint _16863 = 24u + _16734;
                                uint _16871 = 28u + _16734;
                                uint _16879 = 32u + _16734;
                                uint _16887 = 36u + _16734;
                                uint _16895 = 40u + _16734;
                                uint _16903 = 44u + _16734;
                                uint _16911 = 48u + _16734;
                                float _16924 = mad(_16811.x, _16577, mad(_16811.y, _16708, _16811.z));
                                float _16925 = mad(_16795.x, _16577, mad(_16795.y, _16708, _16795.z));
                                float _16926 = mad(asfloat(heap_ByteAddressBuffer(_16725).Load<uint>((min(((_16871 < _16734) ? 28u : _16871), 2147483584u) >> 2u) * 4 + 0)), _16766, mad(_16765, asfloat(heap_ByteAddressBuffer(_16725).Load<uint>((min(((_16879 < _16734) ? 32u : _16879), 2147483584u) >> 2u) * 4 + 0)), asfloat(heap_ByteAddressBuffer(_16725).Load<uint>((min(((_16887 < _16734) ? 36u : _16887), 2147483584u) >> 2u) * 4 + 0))));
                                float _16927 = mad(_16827.x, _16577, mad(_16827.y, _16708, _16827.z));
                                float _16929 = mad(asfloat(heap_ByteAddressBuffer(_16725).Load<uint>((min(((_16847 < _16734) ? 16u : _16847), 2147483584u) >> 2u) * 4 + 0)), _16766, mad(_16765, asfloat(heap_ByteAddressBuffer(_16725).Load<uint>((min(((_16855 < _16734) ? 20u : _16855), 2147483584u) >> 2u) * 4 + 0)), asfloat(heap_ByteAddressBuffer(_16725).Load<uint>((min(((_16863 < _16734) ? 24u : _16863), 2147483584u) >> 2u) * 4 + 0))));
                                float _16930 = mad(asfloat(heap_ByteAddressBuffer(_16725).Load<uint>((min(((_16895 < _16734) ? 40u : _16895), 2147483584u) >> 2u) * 4 + 0)), _16766, mad(_16765, asfloat(heap_ByteAddressBuffer(_16725).Load<uint>((min(((_16903 < _16734) ? 44u : _16903), 2147483584u) >> 2u) * 4 + 0)), asfloat(heap_ByteAddressBuffer(_16725).Load<uint>((min(((_16911 < _16734) ? 48u : _16911), 2147483584u) >> 2u) * 4 + 0))));
                                float _16931 = abs(_16757.z);
                                precise float _16932 = _16924 * _16931;
                                bool _16933 = _16924 == 0.0f;
                                bool _16934 = _16931 == 0.0f;
                                float _16937 = abs(_16757.y);
                                precise float _16938 = _16924 * _16937;
                                bool _16939 = _16937 == 0.0f;
                                float _16942 = abs(_16757.w);
                                precise float _16943 = _16924 * _16942;
                                bool _16944 = _16942 == 0.0f;
                                precise float _16947 = _16925 * _16931;
                                bool _16948 = _16925 == 0.0f;
                                float _16951 = abs(_16757.x);
                                precise float _16952 = _16924 * _16951;
                                bool _16953 = _16951 == 0.0f;
                                precise float _16956 = (-0.0f) - ((_16933 || _16934) ? 0.0f : _16932);
                                precise float _16958 = (-0.0f) - ((_16933 || _16939) ? 0.0f : _16938);
                                precise float _16960 = _16925 * _16937;
                                precise float _16963 = _16925 * _16942;
                                precise float _16966 = _16927 * _16931;
                                bool _16967 = _16927 == 0.0f;
                                precise float _16970 = (-0.0f) - ((_16933 || _16944) ? 0.0f : _16943);
                                precise float _16972 = (-0.0f) - ((_16948 || _16934) ? 0.0f : _16947);
                                precise float _16974 = _16845 + mad(_16926, _16713, _16956);
                                precise float _16975 = _16925 * _16951;
                                precise float _16978 = (-0.0f) - ((_16933 || _16953) ? 0.0f : _16952);
                                precise float _16980 = (-0.0f) - ((_16948 || _16939) ? 0.0f : _16960);
                                precise float _16982 = _16927 * _16937;
                                precise float _16985 = _16845 + mad(_16926, _16713, _16958);
                                precise float _16986 = _16927 * _16942;
                                precise float _16989 = (-0.0f) - ((_16948 || _16944) ? 0.0f : _16963);
                                precise float _16991 = (-0.0f) - ((_16967 || _16934) ? 0.0f : _16966);
                                precise float _16993 = _16845 + mad(_16926, _16713, _16970);
                                precise float _16994 = (-0.0f) - asfloat(heap_ByteAddressBuffer(_16472).Load<uint>((min(((_16513 < _16481) ? 276u : _16513), 2147483584u) >> 2u) * 4 + 0));
                                precise float _16995 = _16994 * _16974;
                                bool _16996 = _16994 == 0.0f;
                                bool _16997 = _16974 == 0.0f;
                                precise float _17000 = _16844 + mad(_16929, _16713, _16972);
                                precise float _17001 = _16974 * _16974;
                                precise float _17003 = (-0.0f) - ((_16948 || _16953) ? 0.0f : _16975);
                                precise float _17005 = (-0.0f) - ((_16967 || _16939) ? 0.0f : _16982);
                                precise float _17007 = _16927 * _16951;
                                precise float _17010 = _16845 + mad(_16926, _16713, _16978);
                                precise float _17011 = _16844 + mad(_16929, _16713, _16980);
                                precise float _17012 = _16994 * _16985;
                                bool _17013 = _16985 == 0.0f;
                                precise float _17016 = _16985 * _16985;
                                precise float _17018 = (-0.0f) - ((_16967 || _16944) ? 0.0f : _16986);
                                precise float _17020 = _16994 * _16993;
                                bool _17021 = _16993 == 0.0f;
                                precise float _17024 = _16844 + mad(_16929, _16713, _16989);
                                precise float _17025 = _16993 * _16993;
                                precise float _17027 = _16846 + mad(_16930, _16713, _16991);
                                precise float _17028 = (-0.0f) - asfloat(heap_ByteAddressBuffer(_16472).Load<uint>((min(((_16505 < _16481) ? 272u : _16505), 2147483584u) >> 2u) * 4 + 0));
                                precise float _17031 = (-0.0f) - ((_16967 || _16953) ? 0.0f : _17007);
                                precise float _17033 = _16994 * _17010;
                                bool _17034 = _17010 == 0.0f;
                                precise float _17037 = _16844 + mad(_16929, _16713, _17003);
                                precise float _17038 = _17010 * _17010;
                                precise float _17040 = _16846 + mad(_16930, _16713, _17005);
                                precise float _17043 = _16846 + mad(_16930, _16713, _17018);
                                precise float _17046 = (-0.0f) - asfloat(heap_ByteAddressBuffer(_16472).Load<uint>((min(((_16521 < _16481) ? 280u : _16521), 2147483584u) >> 2u) * 4 + 0));
                                float _17047 = mad(_17046, _17027, mad(_17028, _17000, (_16996 || _16997) ? 0.0f : _16995));
                                precise float _17049 = _16846 + mad(_16930, _16713, _17031);
                                float _17052 = mad(_17046, _17040, mad(_17028, _17011, (_16996 || _17013) ? 0.0f : _17012));
                                precise float _17054 = (-0.0f) - _17047;
                                float _17056 = mad(_17046, _17043, mad(_17028, _17024, (_16996 || _17021) ? 0.0f : _17020));
                                float _17058 = mad(_17046, _17049, mad(_17028, _17037, (_16996 || _17034) ? 0.0f : _17033));
                                precise float _17060 = (-0.0f) - _17052;
                                precise float _17063 = (-0.0f) - _17056;
                                precise float _17065 = (-0.0f) - _17058;
                                float _17082 = asfloat((_16586 && (_16588 && ((0u != _16651) && (sqrt(mad(_17054, _17047, mad(_17027, _17027, mad(_17000, _17000, _16997 ? 0.0f : _17001)))) < _16771)))) ? 1065353216u : 0u);
                                precise float _17083 = _16634 * _17082;
                                float _17087 = ((_16634 == 0.0f) || (_17082 == 0.0f)) ? 0.0f : _17083;
                                float _17092 = asfloat((_16586 && (_16588 && ((0u != _16658) && (sqrt(mad(_17060, _17052, mad(_17040, _17040, mad(_17011, _17011, _17013 ? 0.0f : _17016)))) < _16771)))) ? 1065353216u : 0u);
                                precise float _17093 = _16630 * _17092;
                                float _17097 = ((_16630 == 0.0f) || (_17092 == 0.0f)) ? 0.0f : _17093;
                                float _17102 = asfloat((_16586 && (_16588 && ((0u != _16663) && (sqrt(mad(_17063, _17056, mad(_17043, _17043, mad(_17024, _17024, _17021 ? 0.0f : _17025)))) < _16771)))) ? 1065353216u : 0u);
                                precise float _17104 = _16638 * _17102;
                                float _17108 = ((_16638 == 0.0f) || (_17102 == 0.0f)) ? 0.0f : _17104;
                                float _17109 = asfloat((_16586 && (_16588 && ((0u != _16656) && (sqrt(mad(_17065, _17058, mad(_17049, _17049, mad(_17037, _17037, _17034 ? 0.0f : _17038)))) < _16771)))) ? 1065353216u : 0u);
                                precise float _17111 = _16641 * _17109;
                                float _17115 = ((_16641 == 0.0f) || (_17109 == 0.0f)) ? 0.0f : _17111;
                                precise float _17116 = mad(_16638, _17102, _17087) + mad(_16641, _17109, _17097);
                                uint _36099;
                                uint _36100;
                                uint _36101;
                                uint _36102;
                                if (9.9999997473787516355514526367188e-05f < _17116)
                                {
                                    precise float _17118 = 1.0f / _17116;
                                    precise float _17119 = _17118 * _17087;
                                    bool _17120 = _17118 == 0.0f;
                                    float _17123 = (_17120 || (_17087 == 0.0f)) ? 0.0f : _17119;
                                    precise float _17124 = _17118 * _17108;
                                    float _17127 = (_17120 || (_17108 == 0.0f)) ? 0.0f : _17124;
                                    precise float _17128 = _17118 * _17115;
                                    float _17131 = (_17120 || (_17115 == 0.0f)) ? 0.0f : _17128;
                                    precise float _17133 = _16671 * _17123;
                                    bool _17135 = _17123 == 0.0f;
                                    precise float _17138 = _16674 * _17123;
                                    precise float _17142 = _17118 * _17097;
                                    float _17145 = (_17120 || (_17097 == 0.0f)) ? 0.0f : _17142;
                                    float _17150 = mad(float(_16656 & 255u), _17131, mad(float(_16658 & 255u), _17145, mad(float(_16663 & 255u), _17127, ((_16671 == 0.0f) || _17135) ? 0.0f : _17133)));
                                    float _17152 = mad((_16666 == 0.0f) ? 0.0f : _16677, _17131, mad((_16669 == 0.0f) ? 0.0f : _16687, _17145, mad((_16654 == 0.0f) ? 0.0f : _16684, _17127, ((_16674 == 0.0f) || _17135) ? 0.0f : _17138)));
                                    precise float _17154 = 1.0f + _17150;
                                    uint _17156 = _16270 ? asuint(_17154) : asuint(_17131);
                                    precise float _17158 = asfloat(_16500) - _17152;
                                    uint _17164 = _17156 | _15556;
                                    uint _17170 = _16270 ? asuint(((_17164 & 2147483647u) == 0u) ? asfloat(_17164) : min(asfloat(_17156), asfloat(_15556))) : asuint(_17150);
                                    precise float _17182 = 1.0f / asfloat(_16270 ? asuint((((1065353216u | _17170) & 2147483647u) == 0u) ? asfloat(1065353216u & _17170) : max(1.0f, asfloat(_17170))) : _15556);
                                    uint _17184 = _16270 ? asuint(_17182) : _15556;
                                    _36099 = _16270 ? asuint(mad(asfloat(_17184), asfloat(_16270 ? asuint(_17158) : _7976), _17152)) : asuint(_17152);
                                    _36100 = _17170;
                                    _36101 = _17184;
                                    _36102 = 0u;
                                }
                                else
                                {
                                    _36099 = _16500;
                                    _36100 = 1065353216u;
                                    _36101 = _15556;
                                    _36102 = 4294967295u;
                                }
                                _17190 = _36099;
                                _17191 = _36100;
                                _17192 = _36101;
                                _17193 = _36102;
                            }
                            bool _17194 = 4294967295u == _17193;
                            bool _17195 = _8082 && _17194;
                            bool _17199 = _223 ? (_7991 ? _17194 : _17195) : (_7991 ? _17194 : (_8074 ? _17195 : _17194));
                            precise float _17202 = 1.0f / abs(_16386);
                            precise float _17205 = (-0.0f) - _1101;
                            bool _17214 = _17194 && (abs(asfloat(_17199 ? asuint(mad(_17205, asfloat(_17199 ? asuint(_17202) : _17192), 1.0f)) : _17192)) >= asfloat(_15455 ? 1024416809u : asuint(mad(_15518, 0.01500000059604644775390625f, 0.0199999995529651641845703125f))));
                            bool _17215 = _8082 && _17214;
                            _17222 = _17190;
                            _17223 = _17191;
                            _17224 = _17199 ? ((_223 ? (_7991 ? _17214 : _17215) : (_7991 ? _17214 : (_8074 ? _17215 : _17214))) ? uint(_17199) : 0u) : 0u;
                        }
                        uint _17314;
                        uint _17315;
                        if (0u != _17224)
                        {
                            precise float _17228 = 1.0f / abs(asfloat(_8057));
                            float _17229 = asfloat(_15500);
                            precise float _17230 = 0.25f * _17229;
                            bool _17231 = _17229 == 0.0f;
                            precise float _17233 = 1.0f / _1101;
                            precise float _17237 = 1.0f / abs(asfloat(_8070));
                            precise float _17239 = (-0.0f) - abs(_16386);
                            float _17241 = asfloat(_15512);
                            precise float _17245 = 1.0f / abs(asfloat(_8064));
                            bool _17248 = 0.02500000037252902984619140625f > abs(mad(_17239, _17228, 1.0f));
                            float _17250 = asfloat(_15474);
                            bool _17255 = 0.02500000037252902984619140625f > abs(mad(_17239, _17233, 1.0f));
                            bool _17258 = 0.02500000037252902984619140625f > abs(mad(_17239, _17237, 1.0f));
                            bool _17262 = 0.02500000037252902984619140625f > abs(mad(_17239, _17245, 1.0f));
                            uint _36097;
                            uint _36098;
                            if (_17248 ? false : (_17255 ? false : (_17258 ? false : (!_17262))))
                            {
                                _36097 = asuint(mad(0.25f, _17250, mad(0.25f, _17241, mad(0.25f, _8072, _17231 ? 0.0f : _17230))));
                                _36098 = 0u;
                            }
                            else
                            {
                                float _17269 = asfloat(_17255 ? 1065353216u : 0u);
                                float _17270 = asfloat(_17248 ? 1065353216u : 0u);
                                precise float _17271 = _17269 + _17270;
                                float _17272 = asfloat(_17262 ? 1065353216u : 0u);
                                float _17273 = asfloat(_17258 ? 1065353216u : 0u);
                                precise float _17274 = _17272 + _17273;
                                precise float _17275 = _17271 + _17274;
                                precise float _17276 = 1.0f / _17275;
                                precise float _17277 = _17276 * _17270;
                                bool _17278 = _17276 == 0.0f;
                                float _17281 = (_17278 || (_17270 == 0.0f)) ? 0.0f : _17277;
                                precise float _17282 = _17276 * _17269;
                                float _17285 = (_17278 || (_17269 == 0.0f)) ? 0.0f : _17282;
                                precise float _17286 = _17276 * _17273;
                                float _17289 = (_17278 || (_17273 == 0.0f)) ? 0.0f : _17286;
                                precise float _17290 = _17276 * _17272;
                                float _17293 = (_17278 || (_17272 == 0.0f)) ? 0.0f : _17290;
                                precise float _17294 = _17229 * _17281;
                                bool _17295 = _17281 == 0.0f;
                                float _17298 = asfloat(_15513);
                                precise float _17299 = _17298 * _17281;
                                _36097 = asuint(mad(_17250, _17293, mad(_17241, _17289, mad(_8072, _17285, (_17231 || _17295) ? 0.0f : _17294))));
                                _36098 = asuint(mad(asfloat(_15501), _17293, mad(asfloat(_15526), _17289, mad(asfloat(_15491), _17285, ((_17298 == 0.0f) || _17295) ? 0.0f : _17299))));
                            }
                            _17314 = _36097;
                            _17315 = _36098;
                        }
                        else
                        {
                            _17314 = _17222;
                            _17315 = _17223;
                        }
                        uint _17318 = (0.000244140625f <= asfloat(_17314)) ? _17314 : 0u;
                        float _17324 = asfloat(_17318);
                        uint _17339;
                        uint _17340;
                        uint _17341;
                        if (countbits(WaveActiveBallot(!(asfloat(WaveReadLaneAt(_17318, firstbitlow(WaveActiveBallot(true).x))) == _17324)).x) != 0u)
                        {
                            _17339 = 0u;
                            _17340 = 0u;
                            _17341 = 0u;
                        }
                        else
                        {
                            _17339 = _16287 ? 4294967295u : 0u;
                            _17340 = ((0.0f == _17324) && ((0.0f == _16277) && _16287)) ? 128u : 0u;
                            _17341 = ((1.0f == _17324) && (_16287 && (1.0f == _16277))) ? 32u : 0u;
                        }
                        precise float _17344 = 0.5f + asfloat(_17315);
                        uint _17345 = uint(_17344);
                        heap_RWTexture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((_16216 >> 2u) * 4 + 0))), NULL_SLOT))[uint2(_500, _501)] = asfloat((((15u < _17345) ? 15u : _17345) << 8u) | uint(mad(255.0f, sqrt(_17324), 0.5f))).xxxx;
                        uint _17380;
                        if (_16227)
                        {
                            bool _17367 = !(!(0.0f <= _8007));
                            uint _36096;
                            if (countbits(WaveActiveBallot(_17367).x) != 0u)
                            {
                                _36096 = (((countbits(WaveActiveBallot(_7981 ? false : _17367).x) != 0u) ? 0u : 1u) != 0u) ? 16u : 0u;
                            }
                            else
                            {
                                _36096 = 0u;
                            }
                            _17380 = _36096;
                        }
                        else
                        {
                            _17380 = 0u;
                        }
                        bool _17401 = 4294967295u == _17339;
                        float _17402 = asfloat(_16270 ? _16255 : asuint((((1069547520u | _16255) & 2147483647u) == 0u) ? asfloat(1069547520u & _16255) : max(1.5f, asfloat(_16255))));
                        precise float _17403 = 0.02083333395421504974365234375f * _17402;
                        heap_RWTexture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((_114 >> 2u) * 4 + 0))), NULL_SLOT))[uint2(_132, _130)] = asfloat(((_17340 | (_15460 ? 2u : 0u)) | _17341) | _17380).xxxx;
                        float _17414 = asfloat(_17401 ? 0u : asuint((_17402 == 0.0f) ? 0.0f : _17403));
                        heap_RWTexture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((min((((_104 + 288u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0))), NULL_SLOT))[uint2(_132, _130)] = float4(_17414, asfloat(_17401 ? 0u : 1065353216u), _17414, _17414);
                        _36604 = true;
                    }
                    else
                    {
                        _36604 = false;
                    }
                    _36589 = _36588;
                    _36605 = _36604;
                }
                else
                {
                    _36589 = _36583;
                    _36605 = false;
                }
                _36590 = _36589;
                _35496 = _36605;
            }
            bool _36603;
            if (_35496)
            {
                _36603 = true;
            }
            else
            {
                _36603 = false;
            }
            _36591 = _36590;
            _35494 = _36603;
        }
        else
        {
            _36591 = false;
            _35494 = true;
        }
        bool _35492;
        if (_35494)
        {
            bool _36602;
            if (_362)
            {
                _36602 = _36591;
            }
            else
            {
                uint _17420 = ((1u ^ _226) << 3u) + 62088u;
                bool _17422 = 0.0f > _360;
                uint _17424 = (_17420 - 62088u) >> 2u;
                uint _17428 = _71[(_17424 > 45u) ? 45u : _17424];
                uint _17431 = ((_17420 + 4u) - 62088u) >> 2u;
                uint _17435 = _71[(_17431 > 45u) ? 45u : _17431];
                uint _17437 = 2147483647u & _361;
                uint _17442 = asuint(asfloat(table_lists.Load<uint>((_166 >> 2u) * 4 + 0)));
                bool _17444 = (_17442 >> 31u) != 0u;
                uint _17448 = min((_17444 ? HEAP_VIEW_SLOT : _17442), NULL_SLOT);
                float _17455 = asfloat(heap_ByteAddressBuffer(_17448).Load<uint>((min(((_17444 ? (_17442 << 4u) : 0u) + 208u), 2147483584u) >> 2u) * 4 + 0));
                precise float _17458 = abs(_360) * _17455;
                precise float _17459 = _17458 + _17458;
                uint _17460 = _17428 + _128;
                uint _17461 = _17435 + _155;
                uint _17819;
                uint _17820;
                if (_17422)
                {
                    float4 _17474 = heap_Texture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((min((((_104 + 256u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0))), NULL_SLOT)).Load(int3(uint2(_245, _246), 0u));
                    precise float _17478 = _211 * _17474.x;
                    precise float _17479 = _17478 + _252;
                    uint _17480 = asuint(_17479);
                    precise float _17481 = _220 * _17474.y;
                    precise float _17482 = _17481 + _253;
                    uint _17483 = asuint(_17482);
                    precise float _17484 = _17479 * 2.0f;
                    precise float _17485 = _17484 + (-1.0f);
                    precise float _17486 = _17482 * 2.0f;
                    precise float _17487 = _17486 + (-1.0f);
                    bool _17489 = abs(_17485) < 1.0f;
                    bool _17491 = abs(_17487) < 1.0f;
                    precise float _17492 = _17482 + _17482;
                    uint _17811;
                    if (_17489 ? (!_17491) : true)
                    {
                        _17811 = 0u;
                    }
                    else
                    {
                        uint _17499 = asuint(asfloat(table_lists.Load<uint>((_137 >> 2u) * 4 + 0)));
                        uint _17500 = min(_17499, NULL_SLOT);
                        uint _17509 = asuint(asfloat(view_shifts.Load<uint>((min((min(_17499, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                        uint _17529 = asuint(asfloat(table_lists.Load<uint>((min(((_104 >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                        uint _17530 = min(_17529, NULL_SLOT);
                        uint _17539 = asuint(asfloat(view_shifts.Load<uint>((min((min(_17529, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                        precise float _17540 = 1.0f - _17492;
                        precise float _17541 = _253 * (-2.0f);
                        precise float _17542 = _17541 + 1.0f;
                        precise float _17543 = _252 * 2.0f;
                        precise float _17544 = _17543 + (-1.0f);
                        float _17545 = asfloat(_17437);
                        precise float _17546 = _17545 + _17545;
                        uint _17547 = 16u + _17509;
                        uint _17555 = 20u + _17509;
                        uint _17563 = 24u + _17509;
                        uint _17571 = 28u + _17509;
                        uint _17581 = WaveGetLaneIndex() & 4294967292u;
                        float _17590 = asfloat(QuadReadLaneAt(_17480, 0u));
                        float _17591 = asfloat(QuadReadLaneAt(_17483, 0u));
                        precise float _17596 = asfloat(QuadReadLaneAt(_17480, 1u)) - _17590;
                        precise float _17597 = asfloat(QuadReadLaneAt(_17480, 2u)) - _17590;
                        precise float _17598 = asfloat(QuadReadLaneAt(_17483, 1u)) - _17591;
                        precise float _17599 = asfloat(QuadReadLaneAt(_17483, 2u)) - _17591;
                        uint _17606 = 32u + _17509;
                        uint _17614 = 36u + _17509;
                        uint _17622 = 40u + _17509;
                        uint _17634 = asuint(asfloat(table_lists.Load<uint>((_166 >> 2u) * 4 + 0)));
                        bool _17636 = (_17634 >> 31u) != 0u;
                        uint _17639 = _17636 ? (_17634 << 4u) : 0u;
                        uint _17640 = min((_17636 ? HEAP_VIEW_SLOT : _17634), NULL_SLOT);
                        uint _17643 = min(_17639, 2147483584u) >> 2u;
                        float3 _17653 = asfloat(uint3(heap_ByteAddressBuffer(_17640).Load<uint>(_17643 * 4 + 0), heap_ByteAddressBuffer(_17640).Load<uint>((_17643 + 1u) * 4 + 0), heap_ByteAddressBuffer(_17640).Load<uint>((_17643 + 2u) * 4 + 0)));
                        uint _17659 = min((_17639 + 16u), 2147483584u) >> 2u;
                        float3 _17669 = asfloat(uint3(heap_ByteAddressBuffer(_17640).Load<uint>(_17659 * 4 + 0), heap_ByteAddressBuffer(_17640).Load<uint>((_17659 + 1u) * 4 + 0), heap_ByteAddressBuffer(_17640).Load<uint>((_17659 + 2u) * 4 + 0)));
                        uint _17675 = min((_17639 + 32u), 2147483584u) >> 2u;
                        float3 _17685 = asfloat(uint3(heap_ByteAddressBuffer(_17640).Load<uint>(_17675 * 4 + 0), heap_ByteAddressBuffer(_17640).Load<uint>((_17675 + 1u) * 4 + 0), heap_ByteAddressBuffer(_17640).Load<uint>((_17675 + 2u) * 4 + 0)));
                        uint _17691 = min((_17639 + 48u), 2147483584u) >> 2u;
                        float3 _17701 = asfloat(uint3(heap_ByteAddressBuffer(_17640).Load<uint>(_17691 * 4 + 0), heap_ByteAddressBuffer(_17640).Load<uint>((_17691 + 1u) * 4 + 0), heap_ByteAddressBuffer(_17640).Load<uint>((_17691 + 2u) * 4 + 0)));
                        uint _17705 = 44u + _17509;
                        uint _17713 = 48u + _17509;
                        uint _17721 = 272u + _17539;
                        uint _17729 = 276u + _17539;
                        uint _17737 = 280u + _17539;
                        precise float _17745 = asfloat(heap_ByteAddressBuffer(_17500).Load<uint>((min(((_17555 < _17509) ? 20u : _17555), 2147483584u) >> 2u) * 4 + 0)) * _17542;
                        precise float _17746 = asfloat(heap_ByteAddressBuffer(_17500).Load<uint>((min(((_17606 < _17509) ? 32u : _17606), 2147483584u) >> 2u) * 4 + 0)) * _17542;
                        precise float _17747 = asfloat(heap_ByteAddressBuffer(_17500).Load<uint>((min(((_17547 < _17509) ? 16u : _17547), 2147483584u) >> 2u) * 4 + 0)) * _17544;
                        precise float _17748 = _17747 + _17745;
                        precise float _17749 = _17669.y * _17540;
                        precise float _17750 = _17653.y * _17540;
                        precise float _17751 = _17685.y * _17540;
                        precise float _17752 = asfloat(heap_ByteAddressBuffer(_17500).Load<uint>((min(((_17571 < _17509) ? 28u : _17571), 2147483584u) >> 2u) * 4 + 0)) * _17544;
                        precise float _17753 = _17752 + _17746;
                        precise float _17754 = asfloat(heap_ByteAddressBuffer(_17500).Load<uint>((min(((_17705 < _17509) ? 44u : _17705), 2147483584u) >> 2u) * 4 + 0)) * _17542;
                        precise float _17755 = _17669.x * _17485;
                        precise float _17756 = _17755 + _17749;
                        precise float _17757 = _17653.x * _17485;
                        precise float _17758 = _17757 + _17750;
                        precise float _17759 = _17685.x * _17485;
                        precise float _17760 = _17759 + _17751;
                        precise float _17761 = asfloat(heap_ByteAddressBuffer(_17500).Load<uint>((min(((_17614 < _17509) ? 36u : _17614), 2147483584u) >> 2u) * 4 + 0)) + _17753;
                        precise float _17762 = asfloat(heap_ByteAddressBuffer(_17500).Load<uint>((min(((_17622 < _17509) ? 40u : _17622), 2147483584u) >> 2u) * 4 + 0)) * _17544;
                        precise float _17763 = _17762 + _17754;
                        precise float _17764 = _17669.z + _17756;
                        precise float _17765 = _17653.z + _17758;
                        precise float _17766 = asfloat(heap_ByteAddressBuffer(_17500).Load<uint>((min(((_17563 < _17509) ? 24u : _17563), 2147483584u) >> 2u) * 4 + 0)) + _17748;
                        precise float _17767 = _17685.z + _17760;
                        float _17768 = abs(heap_Texture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((min((((_104 + 224u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0))), NULL_SLOT)).SampleGrad(_61, float2(_17479, _17482), float2(_17596, _17598), float2(_17597, _17599)).x);
                        precise float _17769 = _17768 * _17764;
                        precise float _17770 = _17768 * _17765;
                        precise float _17771 = _17768 * _17767;
                        precise float _17772 = asfloat(heap_ByteAddressBuffer(_17500).Load<uint>((min(((_17713 < _17509) ? 48u : _17713), 2147483584u) >> 2u) * 4 + 0)) + _17763;
                        precise float _17773 = (-0.0f) - _17769;
                        precise float _17774 = _17545 * _17761;
                        precise float _17775 = _17774 + _17773;
                        precise float _17776 = (-0.0f) - _17770;
                        precise float _17777 = _17545 * _17766;
                        precise float _17778 = _17777 + _17776;
                        precise float _17779 = (-0.0f) - _17771;
                        precise float _17780 = _17545 * _17772;
                        precise float _17781 = _17780 + _17779;
                        precise float _17782 = 1.0f / _202;
                        precise float _17783 = _17701.y + _17775;
                        precise float _17784 = _17701.x + _17778;
                        precise float _17785 = _17701.z + _17781;
                        precise float _17786 = asfloat(heap_ByteAddressBuffer(_17530).Load<uint>((min(((_17729 < _17539) ? 276u : _17729), 2147483584u) >> 2u) * 4 + 0)) * _17783;
                        precise float _17787 = _17783 * _17783;
                        precise float _17788 = (-0.0f) - asfloat(heap_ByteAddressBuffer(_17530).Load<uint>((min(((_17721 < _17539) ? 272u : _17721), 2147483584u) >> 2u) * 4 + 0));
                        precise float _17789 = (-0.0f) - _17786;
                        precise float _17790 = _17784 * _17788;
                        precise float _17791 = _17790 + _17789;
                        precise float _17792 = _17784 * _17784;
                        precise float _17793 = _17792 + _17787;
                        precise float _17794 = _318 * _17546;
                        precise float _17795 = (-0.0f) - _17785;
                        precise float _17796 = _17795 * asfloat(heap_ByteAddressBuffer(_17530).Load<uint>((min(((_17737 < _17539) ? 280u : _17737), 2147483584u) >> 2u) * 4 + 0));
                        precise float _17797 = _17796 + _17791;
                        precise float _17798 = _17785 * _17785;
                        precise float _17799 = _17798 + _17793;
                        precise float _17800 = _17794 * _17782;
                        precise float _17801 = (-0.0f) - _17797;
                        precise float _17802 = _17797 * _17801;
                        precise float _17803 = _17802 + _17799;
                        precise float _17804 = _17800 + _17800;
                        precise float _17806 = 1.5f * _17804;
                        _17811 = (_17489 && (_17491 && (sqrt(_17803) > _17806))) ? 4294967295u : 0u;
                    }
                    bool _17816 = countbits(WaveActiveBallot(4294967295u == _17811).x) > 16u;
                    _17819 = uint(_17816);
                    _17820 = _17816 ? 1u : 2u;
                }
                else
                {
                    _17819 = 0u;
                    _17820 = 2u;
                }
                uint _17824 = min((((_161 + 1664u) >> 5u) << 2u), 2147483584u);
                uint _17838 = asuint(asfloat(table_lists.Load<uint>((_137 >> 2u) * 4 + 0)));
                uint _17839 = min(_17838, NULL_SLOT);
                uint _17848 = asuint(asfloat(view_shifts.Load<uint>((min((min(_17838, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                precise float _17849 = _253 * (-2.0f);
                precise float _17850 = _17849 + 1.0f;
                precise float _17851 = 1.0f / float(_17820);
                float4 _17852 = heap_Texture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((_17824 >> 2u) * 4 + 0))), NULL_SLOT)).Load(int3(uint2(_245, _246), 0u));
                uint _17860 = min((((_161 + 320u) >> 5u) << 2u), 2147483584u);
                uint _17865 = asuint(asfloat(table_lists.Load<uint>((_17860 >> 2u) * 4 + 0)));
                uint _17866 = min(_17865, NULL_SLOT);
                uint _17875 = asuint(asfloat(view_shifts.Load<uint>((min((min(_17865, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                uint _17879 = min((((_161 + 1376u) >> 5u) << 2u), 2147483584u);
                uint _17891 = min((((_104 + 416u) >> 5u) << 2u), 2147483584u);
                uint _17896 = asuint(asfloat(table_lists.Load<uint>((_17891 >> 2u) * 4 + 0)));
                bool _17898 = (_17896 >> 31u) != 0u;
                uint _17901 = _17898 ? (_17896 << 4u) : 0u;
                uint _17902 = min((_17898 ? HEAP_VIEW_SLOT : _17896), NULL_SLOT);
                uint _17930 = 308u + _17875;
                float _17937 = asfloat(heap_ByteAddressBuffer(_17866).Load<uint>((min(((_17930 < _17875) ? 308u : _17930), 2147483584u) >> 2u) * 4 + 0));
                float4 _17938 = heap_Texture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((_17879 >> 2u) * 4 + 0))), NULL_SLOT)).Load(int3(uint2(_245, _246), 0u));
                float _17940 = _17938.x;
                uint _17941 = asuint(_17940);
                uint _17944 = 40u + _17848;
                float _17951 = asfloat(heap_ByteAddressBuffer(_17839).Load<uint>((min(((_17944 < _17848) ? 40u : _17944), 2147483584u) >> 2u) * 4 + 0));
                uint _17952 = 44u + _17848;
                float _17959 = asfloat(heap_ByteAddressBuffer(_17839).Load<uint>((min(((_17952 < _17848) ? 44u : _17952), 2147483584u) >> 2u) * 4 + 0));
                uint _17960 = 48u + _17848;
                float _17967 = asfloat(heap_ByteAddressBuffer(_17839).Load<uint>((min(((_17960 < _17848) ? 48u : _17960), 2147483584u) >> 2u) * 4 + 0));
                uint _17968 = 16u + _17848;
                uint _17976 = 20u + _17848;
                uint _17984 = 24u + _17848;
                uint _17992 = 28u + _17848;
                uint _18000 = 32u + _17848;
                uint _18008 = 36u + _17848;
                precise float _18016 = _17959 * _17850;
                precise float _18017 = asfloat(heap_ByteAddressBuffer(_17839).Load<uint>((min(((_18000 < _17848) ? 32u : _18000), 2147483584u) >> 2u) * 4 + 0)) * _17850;
                precise float _18018 = 255.0f * _17852.y;
                precise float _18019 = 255.0f * _17852.z;
                precise float _18020 = 255.0f * _17852.w;
                uint _18024 = (uint(_18019) << 8u) | uint(_18018);
                precise float _18026 = 4294966784.0f * _17851;
                uint _18033 = uint((_17851 == 0.0f) ? 0.0f : _18026);
                precise float _18038 = _17940 * 2.0f;
                precise float _18039 = _18038 + (-1.0f);
                precise float _18041 = 0.00024420025874860584735870361328125f * float(4095u & _18024);
                precise float _18043 = abs(_18039) * _18039;
                precise float _18044 = 0.00024420025874860584735870361328125f * float((((uint(_18020) << 16u) | _18024) >> 12u) & 4095u);
                precise float _18045 = _18041 * 2.0f;
                precise float _18046 = _18045 + (-1.0f);
                precise float _18052 = _18044 * 2.0f;
                precise float _18053 = _18052 + (-1.0f);
                precise float _18055 = 1.0f - abs(_18046);
                precise float _18058 = _18055 - abs(_18053);
                uint _18065 = uint((uint64_t(_224) * uint64_t(_18033 + uint((uint64_t(_18033) * uint64_t((-_17820) * _18033)) >> 32ull))) >> 32ull);
                precise float _18066 = (-0.0f) - _18058;
                float _18072 = clamp(((asuint(_18066) & 2147483647u) == 0u) ? _18066 : max(_18066, _18066), 0.0f, 1.0f);
                precise float _18073 = (-0.0f) - _18072;
                precise float _18077 = _18053 + ((0.0f <= _18053) ? _18073 : _18072);
                float _18079 = (0.0f <= _18046) ? _18073 : _18072;
                uint _18080 = asuint(_18079);
                precise float _18081 = asfloat(heap_ByteAddressBuffer(_17839).Load<uint>((min(((_17976 < _17848) ? 20u : _17976), 2147483584u) >> 2u) * 4 + 0)) * _17850;
                precise float _18082 = _18046 + _18079;
                precise float _18083 = _18077 * _18077;
                uint _18084 = _224 - (_18065 * _17820);
                precise float _18085 = _252 * 2.0f;
                precise float _18086 = _18085 + (-1.0f);
                precise float _18087 = _17937 * 0.5f;
                uint _18088 = asuint(_18087);
                precise float _18089 = _18082 * _18082;
                precise float _18090 = _18089 + _18083;
                bool _18091 = _18084 >= _17820;
                precise float _18092 = _17951 * _18086;
                precise float _18093 = _18092 + _18016;
                precise float _18094 = asfloat(heap_ByteAddressBuffer(_17839).Load<uint>((min(((_17968 < _17848) ? 16u : _17968), 2147483584u) >> 2u) * 4 + 0)) * _18086;
                precise float _18095 = _18094 + _18081;
                precise float _18096 = asfloat(heap_ByteAddressBuffer(_17839).Load<uint>((min(((_17992 < _17848) ? 28u : _17992), 2147483584u) >> 2u) * 4 + 0)) * _18086;
                precise float _18097 = _18096 + _18017;
                precise float _18098 = _18058 * _18058;
                precise float _18099 = _18098 + _18090;
                uint _18100 = _18091 ? (1u + _18065) : _18065;
                precise float _18102 = asfloat(heap_ByteAddressBuffer(_17839).Load<uint>((min(((_17984 < _17848) ? 24u : _17984), 2147483584u) >> 2u) * 4 + 0)) + _18095;
                precise float _18103 = asfloat(heap_ByteAddressBuffer(_17839).Load<uint>((min(((_18008 < _17848) ? 36u : _18008), 2147483584u) >> 2u) * 4 + 0)) + _18097;
                float _18104 = rsqrt(_18099);
                precise float _18105 = _17967 + _18093;
                precise float _18107 = 5.75904178619384765625f * _18087;
                float _18109 = asfloat(_17437);
                precise float _18110 = _18109 * _18103;
                precise float _18111 = _18110 + 0.0f;
                precise float _18112 = _18109 * _18102;
                precise float _18113 = _18112 + 0.0f;
                precise float _18115 = _18109 * _18105;
                precise float _18116 = _18115 + 0.0f;
                precise float _18117 = _18058 * _18104;
                uint _18118 = asuint(_18117);
                precise float _18119 = _18077 * _18104;
                uint _18120 = asuint(_18119);
                precise float _18122 = _18043 * _18107;
                precise float _18124 = _18082 * _18104;
                uint _18125 = asuint(_18124);
                bool _18126 = !_17422;
                precise float _18127 = _18119 * _18103;
                precise float _18130 = (-0.0f) - _18102;
                precise float _18132 = (-0.0f) - asfloat(_18126 ? asuint(_18127) : 0u);
                precise float _18133 = _18124 * _18130;
                precise float _18134 = _18133 + _18132;
                precise float _18137 = (-0.0f) - _18117;
                precise float _18139 = _18137 * _18105;
                precise float _18140 = _18139 + asfloat(_18126 ? asuint(_18134) : _18080);
                precise float _18143 = _17937 * (-0.5f);
                uint _18145 = _18126 ? asuint(_18143) : _18080;
                precise float _18147 = _18122 * asfloat(_18126 ? asuint(_18140) : 0u);
                uint _18149 = _18126 ? asuint(_18147) : asuint(_18058);
                float _18150 = abs(_18122);
                uint _18153 = asuint(_18150) | _18088;
                float _18160 = asfloat(_18149);
                float _18161 = asfloat(_18145);
                float _18162 = min(_18160, _18161);
                precise float _18179 = 0.5f * asfloat(_18126 ? asuint(((_18153 & 2147483647u) == 0u) ? asfloat(_18153) : min(_18150, _18087)) : asuint(_18122));
                precise float _18185 = 1.5f * abs(asfloat(_18126 ? asuint(((((_18149 & 2147483647u) > 2139095040u) || ((_18145 & 2147483647u) > 2139095040u)) || ((_18088 & 2147483647u) > 2139095040u)) ? min(_18162, _18087) : max(_18162, min(max(_18160, _18161), _18087))) : _18088));
                precise float _18186 = _18185 + asfloat(_18126 ? asuint(_18179) : _18080);
                uint _18192 = min((((_161 + 288u) >> 5u) << 2u), 2147483584u);
                uint _18197 = asuint(asfloat(table_lists.Load<uint>((_18192 >> 2u) * 4 + 0)));
                uint _18198 = min(_18197, NULL_SLOT);
                uint _18207 = asuint(asfloat(view_shifts.Load<uint>((min((min(_18197, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                uint _18210 = min((_17901 + 528u), 2147483584u) >> 2u;
                float4 _18223 = asfloat(uint4(heap_ByteAddressBuffer(_17902).Load<uint>(_18210 * 4 + 0), heap_ByteAddressBuffer(_17902).Load<uint>((_18210 + 1u) * 4 + 0), heap_ByteAddressBuffer(_17902).Load<uint>((_18210 + 2u) * 4 + 0), heap_ByteAddressBuffer(_17902).Load<uint>((_18210 + 3u) * 4 + 0)));
                uint _18230 = min((_17901 + 544u), 2147483584u) >> 2u;
                float4 _18243 = asfloat(uint4(heap_ByteAddressBuffer(_17902).Load<uint>(_18230 * 4 + 0), heap_ByteAddressBuffer(_17902).Load<uint>((_18230 + 1u) * 4 + 0), heap_ByteAddressBuffer(_17902).Load<uint>((_18230 + 2u) * 4 + 0), heap_ByteAddressBuffer(_17902).Load<uint>((_18230 + 3u) * 4 + 0)));
                uint _18250 = min((_17901 + 560u), 2147483584u) >> 2u;
                float4 _18263 = asfloat(uint4(heap_ByteAddressBuffer(_17902).Load<uint>(_18250 * 4 + 0), heap_ByteAddressBuffer(_17902).Load<uint>((_18250 + 1u) * 4 + 0), heap_ByteAddressBuffer(_17902).Load<uint>((_18250 + 2u) * 4 + 0), heap_ByteAddressBuffer(_17902).Load<uint>((_18250 + 3u) * 4 + 0)));
                float _18264 = _18263.x;
                float _18265 = _18263.y;
                float _18266 = _18263.z;
                float _18267 = _18263.w;
                uint _18268 = 580u + _18207;
                uint _18276 = 584u + _18207;
                precise float _18284 = _18223.x * _18113;
                precise float _18285 = _18243.x * _18113;
                precise float _18286 = _18264 * _18113;
                precise float _18287 = _18223.y * _18111;
                precise float _18288 = _18287 + _18284;
                precise float _18289 = _18243.y * _18111;
                precise float _18290 = _18289 + _18285;
                precise float _18291 = _18265 * _18111;
                precise float _18292 = _18291 + _18286;
                precise float _18293 = _18223.z * _18116;
                precise float _18294 = _18293 + _18288;
                precise float _18295 = _18243.z * _18116;
                precise float _18296 = _18295 + _18290;
                precise float _18297 = _18266 * _18116;
                precise float _18298 = _18297 + _18292;
                precise float _18299 = _18223.w + _18294;
                precise float _18300 = _18243.w + _18296;
                precise float _18301 = _18267 + _18298;
                precise float _18303 = _18299 * 2.0f;
                precise float _18304 = _18303 + (-1.0f);
                precise float _18306 = _18300 * 2.0f;
                precise float _18307 = _18306 + (-1.0f);
                uint _18313 = 2147483647u & asuint(_18304);
                uint _18314 = 2147483647u & asuint(_18307);
                uint _18352;
                uint _18353;
                uint _18354;
                uint _18355;
                if ((!(abs(_18304) > 1.0f)) ? (!(!(abs(_18307) > 1.0f))) : true)
                {
                    _18352 = 1065353216u;
                    _18353 = 0u;
                    _18354 = 0u;
                    _18355 = 0u;
                }
                else
                {
                    precise float _18338 = (-0.89999997615814208984375f) + ((((_18313 | _18314) & 2147483647u) == 0u) ? asfloat(_18313 & _18314) : max(asfloat(_18313), asfloat(_18314)));
                    precise float _18339 = 10.0f * _18338;
                    float4 _18344 = heap_Texture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((min((((_161 + 1248u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0))), NULL_SLOT)).SampleLevel(_62, float2(_18299, _18300), 1.0f);
                    _18352 = asuint(clamp(_18339, 0.0f, 1.0f));
                    _18353 = asuint(_18344.x);
                    _18354 = asuint(_18344.y);
                    _18355 = asuint(_18344.z);
                }
                uint _18359 = min((((_161 + 1888u) >> 5u) << 2u), 2147483584u);
                precise float _18370 = (-0.0f) - asfloat(_18353);
                precise float _18371 = _18301 * asfloat(_18354);
                precise float _18372 = _18371 + _18370;
                uint _18374 = (1u == (1u & (_342 >> 3u))) ? 1065353216u : 0u;
                float _18378 = ((asuint(_18372) & 2147483647u) == 0u) ? 0.0f : max(0.0f, _18372);
                uint _18382 = _18355 | asuint(_18378);
                precise float _18387 = (-1.44269502162933349609375f) * (((_18382 & 2147483647u) == 0u) ? asfloat(_18382) : min(asfloat(_18355), _18378));
                float4 _18388 = heap_Texture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((_18359 >> 2u) * 4 + 0))), NULL_SLOT)).Load(int3(uint2(_245, _246), 0u));
                float _18390 = _18388.x;
                uint _18391 = asuint(_18390);
                precise float _18393 = asfloat(heap_ByteAddressBuffer(_18198).Load<uint>((min(((_18276 < _18207) ? 584u : _18276), 2147483584u) >> 2u) * 4 + 0)) + exp2(_18387);
                float _18394 = clamp(_18393, 0.0f, 1.0f);
                precise float _18395 = asfloat(heap_ByteAddressBuffer(_18198).Load<uint>((min(((_18268 < _18207) ? 580u : _18268), 2147483584u) >> 2u) * 4 + 0)) - _18394;
                uint _18400 = asuint(asfloat(table_lists.Load<uint>((_166 >> 2u) * 4 + 0)));
                bool _18402 = (_18400 >> 31u) != 0u;
                uint _18406 = min((_18402 ? HEAP_VIEW_SLOT : _18400), NULL_SLOT);
                uint _18410 = min(((_18402 ? (_18400 << 4u) : 0u) + 176u), 2147483584u) >> 2u;
                float4 _18423 = asfloat(uint4(heap_ByteAddressBuffer(_18406).Load<uint>(_18410 * 4 + 0), heap_ByteAddressBuffer(_18406).Load<uint>((_18410 + 1u) * 4 + 0), heap_ByteAddressBuffer(_18406).Load<uint>((_18410 + 2u) * 4 + 0), heap_ByteAddressBuffer(_18406).Load<uint>((_18410 + 3u) * 4 + 0)));
                float _18425 = _18423.y;
                float _18427 = _18423.w;
                precise float _18429 = asfloat(_18352) * _18395;
                precise float _18430 = _18429 + _18394;
                precise float _18431 = _18423.z - _18427;
                precise float _18432 = _18430 * _18431;
                precise float _18433 = _18432 + _18427;
                float _18442 = (((_18374 | _18391) & 2147483647u) == 0u) ? asfloat(_18374 & _18391) : max(asfloat(_18374), _18390);
                bool _18443 = 0.0f < _18442;
                uint _18476;
                if (_18443)
                {
                    uint _18448 = asuint(asfloat(table_lists.Load<uint>((_166 >> 2u) * 4 + 0)));
                    bool _18450 = (_18448 >> 31u) != 0u;
                    uint _18454 = min((_18450 ? HEAP_VIEW_SLOT : _18448), NULL_SLOT);
                    uint _18458 = min(((_18450 ? (_18448 << 4u) : 0u) + 192u), 2147483584u) >> 2u;
                    float4 _18466 = asfloat(uint4(_186, _186, heap_ByteAddressBuffer(_18454).Load<uint>((_18458 + 2u) * 4 + 0), heap_ByteAddressBuffer(_18454).Load<uint>((_18458 + 3u) * 4 + 0)));
                    float _18468 = _18466.w;
                    precise float _18469 = _18466.z - _18468;
                    precise float _18470 = _18430 * _18469;
                    precise float _18471 = _18470 + _18468;
                    precise float _18472 = _18471 - _18433;
                    precise float _18473 = _18442 * _18472;
                    precise float _18474 = _18473 + _18433;
                    _18476 = asuint(_18474);
                }
                else
                {
                    _18476 = asuint(_18433);
                }
                uint _18480 = min((((_161 + 576u) >> 5u) << 2u), 2147483584u);
                uint _18491 = 127u & _245;
                float _18492 = asfloat(_18476);
                precise float _18493 = (-0.0f) - _18492;
                precise float _18494 = _18493 * _18492;
                precise float _18495 = _18494 + 1.0f;
                uint _18496 = 114688u & ((((_18091 ? (_18084 - _17820) : _18084) >= _17820) ? (1u + _18100) : _18100) << 14u);
                uint _18503 = asuint(heap_Buffer_float4(min(asuint(asfloat(table_lists.Load<uint>((_18480 >> 2u) * 4 + 0))), NULL_SLOT)).Load(min((((16256u & (_246 << 7u)) | _18491) | _18496), 134217727u)).x);
                float _18512 = sqrt(_18495);
                precise float _18513 = 0.5f + float(_18503 & 255u);
                precise float _18514 = 0.5f + float((_18503 >> 8u) & 255u);
                precise float _18515 = 0.00390625f * _18513;
                precise float _18516 = 0.00390625f * _18514;
                precise float _18517 = 0.5f + float((_18503 >> 16u) & 255u);
                precise float _18519 = _18515 * 2.0f;
                precise float _18520 = _18519 + (-1.0f);
                uint _18521 = asuint(_18520);
                precise float _18522 = _18516 * 2.0f;
                precise float _18523 = _18522 + (-1.0f);
                precise float _18525 = 0.00390625f * _18517;
                bool _18528 = abs(_18520) > abs(_18523);
                precise float _18529 = 1.0f / _18520;
                precise float _18533 = _18523 * asfloat(_18528 ? asuint(_18529) : _18491);
                uint _18535 = _18528 ? asuint(_18533) : asuint(_18523);
                float _18536 = asfloat(_18535);
                precise float _18537 = 0.785398185253143310546875f * _18536;
                bool _18540 = !_18528;
                precise float _18541 = 1.0f / _18536;
                precise float _18545 = _18520 * asfloat(_18540 ? asuint(_18541) : asuint(_18517));
                precise float _18549 = asfloat(_18540 ? asuint(_18545) : _18521) * (-0.785398185253143310546875f);
                precise float _18550 = _18549 + 1.57079637050628662109375f;
                uint _18557 = min((((_161 + 960u) >> 5u) << 2u), 2147483584u);
                uint _18569 = min((((_161 + 1344u) >> 5u) << 2u), 2147483584u);
                uint _18581 = min((((_161 + 1088u) >> 5u) << 2u), 2147483584u);
                float _18590 = asfloat(_18540 ? asuint(_18550) : (_18528 ? asuint(_18537) : asuint(_18301)));
                precise float _18591 = 0.15915493667125701904296875f * _18590;
                precise float _18592 = 255.0f * _17938.w;
                precise float _18593 = 255.0f * _17938.z;
                precise float _18597 = (-0.0f) - trunc(_18591);
                precise float _18598 = _18590 * 0.15915493667125701904296875f;
                precise float _18599 = _18598 + _18597;
                precise float _18601 = _18599 - round(_18599);
                float _18603 = (_18599 == 0.0f) ? _18599 : _18601;
                precise float _18604 = _18603 * 6.283185482025146484375f;
                float _18606 = abs(_18603);
                float4 _18616 = heap_Texture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((_18581 >> 2u) * 4 + 0))), NULL_SLOT)).Load(int3(uint2(_245, _246), 0u));
                uint _18621 = asuint(_18616.z);
                float _18622 = _18616.w;
                uint _18623 = asuint(_18622);
                uint _18630 = min((((_104 + 480u) >> 5u) << 2u), 2147483584u);
                uint _18635 = asuint(asfloat(table_lists.Load<uint>((_18630 >> 2u) * 4 + 0)));
                bool _18637 = (_18635 >> 31u) != 0u;
                uint _18640 = _18637 ? (_18635 << 4u) : 0u;
                uint _18641 = min((_18637 ? HEAP_VIEW_SLOT : _18635), NULL_SLOT);
                uint _18645 = min((_18640 + 208u), 2147483584u) >> 2u;
                float3 _18655 = asfloat(uint3(heap_ByteAddressBuffer(_18641).Load<uint>(_18645 * 4 + 0), heap_ByteAddressBuffer(_18641).Load<uint>((_18645 + 1u) * 4 + 0), heap_ByteAddressBuffer(_18641).Load<uint>((_18645 + 2u) * 4 + 0)));
                uint _18661 = min((_18640 + 224u), 2147483584u) >> 2u;
                float3 _18671 = asfloat(uint3(heap_ByteAddressBuffer(_18641).Load<uint>(_18661 * 4 + 0), heap_ByteAddressBuffer(_18641).Load<uint>((_18661 + 1u) * 4 + 0), heap_ByteAddressBuffer(_18641).Load<uint>((_18661 + 2u) * 4 + 0)));
                float _18675 = asfloat(_18540 ? _18535 : _18521);
                precise float _18676 = _18675 * ((_18606 == 0.5f) ? 0.0f : sin(_18604));
                precise float _18677 = _18675 * ((_18606 == 0.25f) ? 0.0f : cos(_18604));
                precise float _18678 = _18512 * _18676;
                precise float _18679 = _18512 * _18677;
                precise float _18680 = _18678 * _18678;
                precise float _18681 = _18679 * _18679;
                precise float _18682 = _18681 + _18680;
                precise float _18683 = _18671.x * _18678;
                precise float _18684 = 1.0f - _18682;
                precise float _18685 = _18655.x * _18679;
                precise float _18686 = _18685 + _18683;
                float _18687 = sqrt(_18684);
                precise float _18688 = _18671.y * _18678;
                precise float _18689 = _18671.z * _18678;
                precise float _18690 = _18655.y * _18679;
                precise float _18691 = _18690 + _18688;
                precise float _18692 = _18655.z * _18679;
                precise float _18693 = _18692 + _18689;
                precise float _18694 = (-0.0f) - asfloat(uint3(_186, _186, heap_ByteAddressBuffer(_17902).Load<uint>(((min(_17901, 2147483584u) >> 2u) + 2u) * 4 + 0))).z;
                precise float _18695 = _18694 * _18687;
                precise float _18696 = _18695 + _18686;
                uint _18697 = asuint(_18696);
                precise float _18698 = (-0.0f) - asfloat(uint3(_186, _186, heap_ByteAddressBuffer(_17902).Load<uint>(((min((_17901 + 16u), 2147483584u) >> 2u) + 2u) * 4 + 0))).z;
                precise float _18699 = _18687 * _18698;
                precise float _18700 = _18699 + _18691;
                uint _18701 = asuint(_18700);
                precise float _18702 = 255.0f * heap_Texture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((_18557 >> 2u) * 4 + 0))), NULL_SLOT)).Load(int3(uint2(_245, _246), 0u)).w;
                precise float _18705 = (-0.0f) - asfloat(uint3(_186, _186, heap_ByteAddressBuffer(_17902).Load<uint>(((min((_17901 + 32u), 2147483584u) >> 2u) + 2u) * 4 + 0))).z;
                precise float _18706 = _18705 * _18687;
                precise float _18707 = _18706 + _18693;
                uint _18708 = asuint(_18707);
                uint _18711 = 31u & uint(_18702);
                uint _18752;
                if (0u != _18711)
                {
                    uint _36095;
                    if (1u != _18711)
                    {
                        uint _36094;
                        if (2u != _18711)
                        {
                            uint _36093;
                            if (3u != _18711)
                            {
                                uint _36092;
                                if (4u != _18711)
                                {
                                    uint _36091;
                                    if (5u != _18711)
                                    {
                                        uint _36090;
                                        if (6u != _18711)
                                        {
                                            uint _36089;
                                            if (7u != _18711)
                                            {
                                                uint _36088;
                                                if (8u != _18711)
                                                {
                                                    uint _36087;
                                                    if (9u != _18711)
                                                    {
                                                        uint _36086;
                                                        if (10u != _18711)
                                                        {
                                                            uint _36085;
                                                            if (11u != _18711)
                                                            {
                                                                uint _36084;
                                                                if (12u != _18711)
                                                                {
                                                                    uint _36083;
                                                                    if (28u != _18711)
                                                                    {
                                                                        uint _36082;
                                                                        if (29u != _18711)
                                                                        {
                                                                            uint _36081;
                                                                            if (13u != _18711)
                                                                            {
                                                                                uint _36080;
                                                                                if (14u != _18711)
                                                                                {
                                                                                    uint _36079;
                                                                                    if (15u != _18711)
                                                                                    {
                                                                                        uint _36078;
                                                                                        if (16u != _18711)
                                                                                        {
                                                                                            uint _36077;
                                                                                            if (17u != _18711)
                                                                                            {
                                                                                                uint _36076;
                                                                                                if (18u != _18711)
                                                                                                {
                                                                                                    uint _36075;
                                                                                                    if (19u != _18711)
                                                                                                    {
                                                                                                        uint _36074;
                                                                                                        if (20u != _18711)
                                                                                                        {
                                                                                                            uint _36073;
                                                                                                            if (21u != _18711)
                                                                                                            {
                                                                                                                uint _36072;
                                                                                                                if (22u != _18711)
                                                                                                                {
                                                                                                                    uint _36071;
                                                                                                                    if (23u != _18711)
                                                                                                                    {
                                                                                                                        bool _18738 = 24u != _18711;
                                                                                                                        uint _18739 = _18738 ? 33280u : 32832u;
                                                                                                                        bool _18740 = 25u != _18711;
                                                                                                                        bool _18742 = _18738 && _18740;
                                                                                                                        _36071 = _18742 ? ((_18738 && (_18740 && (26u != _18711))) ? (_18742 ? ((_18738 && (_18740 && (27u == _18711))) ? 135184u : 0u) : _18739) : 135168u) : _18739;
                                                                                                                    }
                                                                                                                    else
                                                                                                                    {
                                                                                                                        _36071 = 576u;
                                                                                                                    }
                                                                                                                    _36072 = _36071;
                                                                                                                }
                                                                                                                else
                                                                                                                {
                                                                                                                    _36072 = 1570u;
                                                                                                                }
                                                                                                                _36073 = _36072;
                                                                                                            }
                                                                                                            else
                                                                                                            {
                                                                                                                _36073 = 1058u;
                                                                                                            }
                                                                                                            _36074 = _36073;
                                                                                                        }
                                                                                                        else
                                                                                                        {
                                                                                                            _36074 = 10u;
                                                                                                        }
                                                                                                        _36075 = _36074;
                                                                                                    }
                                                                                                    else
                                                                                                    {
                                                                                                        _36075 = 44u;
                                                                                                    }
                                                                                                    _36076 = _36075;
                                                                                                }
                                                                                                else
                                                                                                {
                                                                                                    _36076 = 12u;
                                                                                                }
                                                                                                _36077 = _36076;
                                                                                            }
                                                                                            else
                                                                                            {
                                                                                                _36077 = 4097u;
                                                                                            }
                                                                                            _36078 = _36077;
                                                                                        }
                                                                                        else
                                                                                        {
                                                                                            _36078 = 3u;
                                                                                        }
                                                                                        _36079 = _36078;
                                                                                    }
                                                                                    else
                                                                                    {
                                                                                        _36079 = 98305u;
                                                                                    }
                                                                                    _36080 = _36079;
                                                                                }
                                                                                else
                                                                                {
                                                                                    _36080 = 32769u;
                                                                                }
                                                                                _36081 = _36080;
                                                                            }
                                                                            else
                                                                            {
                                                                                _36081 = 5u;
                                                                            }
                                                                            _36082 = _36081;
                                                                        }
                                                                        else
                                                                        {
                                                                            _36082 = 8224u;
                                                                        }
                                                                        _36083 = _36082;
                                                                    }
                                                                    else
                                                                    {
                                                                        _36083 = 262144u;
                                                                    }
                                                                    _36084 = _36083;
                                                                }
                                                                else
                                                                {
                                                                    _36084 = 98304u;
                                                                }
                                                                _36085 = _36084;
                                                            }
                                                            else
                                                            {
                                                                _36085 = 32768u;
                                                            }
                                                            _36086 = _36085;
                                                        }
                                                        else
                                                        {
                                                            _36086 = 16384u;
                                                        }
                                                        _36087 = _36086;
                                                    }
                                                    else
                                                    {
                                                        _36087 = 512u;
                                                    }
                                                    _36088 = _36087;
                                                }
                                                else
                                                {
                                                    _36088 = 4096u;
                                                }
                                                _36089 = _36088;
                                            }
                                            else
                                            {
                                                _36089 = 8u;
                                            }
                                            _36090 = _36089;
                                        }
                                        else
                                        {
                                            _36090 = 128u;
                                        }
                                        _36091 = _36090;
                                    }
                                    else
                                    {
                                        _36091 = 16u;
                                    }
                                    _36092 = _36091;
                                }
                                else
                                {
                                    _36092 = 64u;
                                }
                                _36093 = _36092;
                            }
                            else
                            {
                                _36093 = 2u;
                            }
                            _36094 = _36093;
                        }
                        else
                        {
                            _36094 = 4u;
                        }
                        _36095 = _36094;
                    }
                    else
                    {
                        _36095 = 1u;
                    }
                    _18752 = _36095;
                }
                else
                {
                    _18752 = 0u;
                }
                uint _18757 = asuint(asfloat(table_lists.Load<uint>((_137 >> 2u) * 4 + 0)));
                uint _18758 = min(_18757, NULL_SLOT);
                uint _18767 = asuint(asfloat(view_shifts.Load<uint>((min((min(_18757, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                float _18768 = float(int(_245));
                float _18769 = float(int(_246));
                uint _18775 = min(asuint(asfloat(table_lists.Load<uint>((_18569 >> 2u) * 4 + 0))), NULL_SLOT);
                uint _18778 = 68u + _18767;
                float _18785 = asfloat(heap_ByteAddressBuffer(_18758).Load<uint>((min(((_18778 < _18767) ? 68u : _18778), 2147483584u) >> 2u) * 4 + 0));
                uint _18786 = 72u + _18767;
                uint _18794 = 76u + _18767;
                float _18801 = asfloat(heap_ByteAddressBuffer(_18758).Load<uint>((min(((_18794 < _18767) ? 76u : _18794), 2147483584u) >> 2u) * 4 + 0));
                uint _18802 = 80u + _18767;
                float _18809 = asfloat(heap_ByteAddressBuffer(_18758).Load<uint>((min(((_18802 < _18767) ? 80u : _18802), 2147483584u) >> 2u) * 4 + 0));
                uint _18813 = min((((_161 + 1152u) >> 5u) << 2u), 2147483584u);
                precise float _18822 = _18785 + (-1.0f);
                precise float _18823 = asfloat(heap_ByteAddressBuffer(_18758).Load<uint>((min(((_18786 < _18767) ? 72u : _18786), 2147483584u) >> 2u) * 4 + 0)) + (-1.0f);
                uint _18825 = uint(int(_18823));
                uint _18826 = uint(int(_18822));
                precise float _18827 = 0.5f + _18768;
                uint _18828 = (_18768 == _18822) ? 4294967295u : 1u;
                uint _18831 = (int(_246) < int(0u)) ? _246 : 0u;
                uint _18833 = (int(_246) > int(0u)) ? _246 : 0u;
                uint _18835 = (int(_18833) < int(_18825)) ? _18833 : _18825;
                precise float _18838 = 0.5f + _18769;
                precise float _18839 = _18801 * _18827;
                uint _18840 = _18828 + _245;
                uint _18841 = (_18769 == _18823) ? 4294967295u : 1u;
                float _18842 = float(int(_18828));
                precise float _18843 = _18809 * _18838;
                precise float _18844 = _18839 * 2.0f;
                precise float _18845 = _18844 + (-1.0f);
                uint _18847 = (int(_18840) < int(0u)) ? _18840 : 0u;
                uint _18849 = (int(_18840) > int(0u)) ? _18840 : 0u;
                uint _18851 = (int(_18849) < int(_18826)) ? _18849 : _18826;
                uint _18854 = _18841 + _246;
                uint _18856 = (int(_245) < int(0u)) ? _245 : 0u;
                uint _18858 = (int(_245) > int(0u)) ? _245 : 0u;
                uint _18860 = (int(_18858) < int(_18826)) ? _18858 : _18826;
                float _18863 = float(int(_18841));
                precise float _18864 = _18843 * (-2.0f);
                precise float _18865 = _18864 + 1.0f;
                precise float _18866 = _18842 + _18842;
                uint _18868 = (int(_18854) < int(0u)) ? _18854 : 0u;
                uint _18870 = (int(_18854) > int(0u)) ? _18854 : 0u;
                uint _18872 = (int(_18870) < int(_18825)) ? _18870 : _18825;
                precise float _18878 = 0.0f * _18809;
                precise float _18879 = _18878 + _18865;
                precise float _18880 = _18801 * _18866;
                precise float _18881 = _18880 + _18845;
                float4 _18885 = heap_Texture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((_18813 >> 2u) * 4 + 0))), NULL_SLOT)).Load(int3(uint2(_245, _246), 0u));
                uint _18891 = 8u + _18767;
                float _18898 = asfloat(heap_ByteAddressBuffer(_18758).Load<uint>((min(((_18891 < _18767) ? 8u : _18891), 2147483584u) >> 2u) * 4 + 0));
                uint _18899 = 12u + _18767;
                uint _18907 = 16u + _18767;
                float _18914 = asfloat(heap_ByteAddressBuffer(_18758).Load<uint>((min(((_18907 < _18767) ? 16u : _18907), 2147483584u) >> 2u) * 4 + 0));
                uint _18915 = 20u + _18767;
                float _18922 = asfloat(heap_ByteAddressBuffer(_18758).Load<uint>((min(((_18915 < _18767) ? 20u : _18915), 2147483584u) >> 2u) * 4 + 0));
                uint _18923 = 24u + _18767;
                float _18930 = asfloat(heap_ByteAddressBuffer(_18758).Load<uint>((min(((_18923 < _18767) ? 24u : _18923), 2147483584u) >> 2u) * 4 + 0));
                uint _18931 = 28u + _18767;
                float _18938 = asfloat(heap_ByteAddressBuffer(_18758).Load<uint>((min(((_18931 < _18767) ? 28u : _18931), 2147483584u) >> 2u) * 4 + 0));
                uint _18939 = 32u + _18767;
                float _18946 = asfloat(heap_ByteAddressBuffer(_18758).Load<uint>((min(((_18939 < _18767) ? 32u : _18939), 2147483584u) >> 2u) * 4 + 0));
                uint _18947 = 36u + _18767;
                float _18954 = asfloat(heap_ByteAddressBuffer(_18758).Load<uint>((min(((_18947 < _18767) ? 36u : _18947), 2147483584u) >> 2u) * 4 + 0));
                precise float _18955 = (-0.0f) - _18801;
                precise float _18956 = 0.0f * _18955;
                precise float _18957 = _18956 + _18845;
                precise float _18958 = asfloat(heap_ByteAddressBuffer(_18758).Load<uint>((min(((_18899 < _18767) ? 12u : _18899), 2147483584u) >> 2u) * 4 + 0)) + 1.0f;
                precise float _18959 = _18946 * _18879;
                precise float _18961 = _18958 - asfloat(2147483647u & asuint(heap_Texture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((_18569 >> 2u) * 4 + 0))), NULL_SLOT)).Load(int3(uint2(_245, _246), 0u)).x));
                precise float _18962 = _18938 * _18881;
                precise float _18963 = _18962 + _18959;
                precise float _18964 = 1.0f / _18961;
                precise float _18965 = _18954 + _18963;
                precise float _18966 = _18898 * _18964;
                precise float _18967 = _18102 * _18966;
                precise float _18968 = _18967 + 0.0f;
                precise float _18969 = _18103 * _18966;
                precise float _18970 = _18969 + 0.0f;
                precise float _18971 = _18105 * _18966;
                precise float _18972 = _18971 + 0.0f;
                precise float _18973 = _18863 + _18863;
                precise float _18974 = _18922 * _18879;
                precise float _18975 = _17959 * _18879;
                precise float _18976 = (-0.0f) - _18973;
                precise float _18977 = _18976 * _18809;
                precise float _18978 = _18977 + _18865;
                precise float _18979 = _18914 * _18881;
                precise float _18980 = _18979 + _18974;
                precise float _18981 = _17951 * _18881;
                precise float _18982 = _18981 + _18975;
                precise float _18983 = _18922 * _18978;
                precise float _18984 = _18946 * _18978;
                precise float _18985 = _17959 * _18978;
                precise float _18986 = _17967 + _18982;
                precise float _18987 = _18930 + _18980;
                precise float _18988 = _18914 * _18957;
                precise float _18989 = _18988 + _18983;
                precise float _18990 = _18938 * _18957;
                precise float _18991 = _18990 + _18984;
                precise float _18992 = _17951 * _18957;
                precise float _18993 = _18992 + _18985;
                precise float _18994 = _18930 + _18989;
                precise float _18995 = _17967 + _18993;
                precise float _18997 = _18958 - abs(heap_Texture2D_float4(_18775).Load(int3(uint2((int(_18847) > int(_18851)) ? _18847 : _18851, (int(_18831) > int(_18835)) ? _18831 : _18835), 0u)).x);
                precise float _18999 = _18958 - abs(heap_Texture2D_float4(_18775).Load(int3(uint2((int(_18856) > int(_18860)) ? _18856 : _18860, (int(_18868) > int(_18872)) ? _18868 : _18872), 0u)).x);
                precise float _19000 = 255.0f * _18885.x;
                precise float _19001 = 255.0f * _18885.y;
                precise float _19002 = 1.0f / _18997;
                precise float _19003 = 255.0f * _18885.z;
                precise float _19006 = 1.0f / _18999;
                uint _19009 = (uint(_19001) << 8u) | uint(_19000);
                precise float _19010 = _18898 * _19002;
                precise float _19011 = _18954 + _18991;
                precise float _19014 = _18898 * _19006;
                precise float _19016 = (-0.0f) - _18972;
                precise float _19017 = _19010 * _18986;
                precise float _19018 = _19017 + _19016;
                precise float _19021 = (-0.0f) - _18968;
                precise float _19022 = _19014 * _18994;
                precise float _19023 = _19022 + _19021;
                precise float _19024 = _19010 * _18987;
                precise float _19025 = _19024 + _19021;
                precise float _19027 = (-0.0f) - _18970;
                precise float _19028 = _19010 * _18965;
                precise float _19029 = _19028 + _19027;
                precise float _19030 = _19014 * _18995;
                precise float _19031 = _19030 + _19016;
                precise float _19032 = _19018 * _19023;
                precise float _19033 = _19014 * _19011;
                precise float _19034 = _19033 + _19027;
                precise float _19035 = 0.00024420025874860584735870361328125f * float(4095u & _19009);
                precise float _19036 = _19029 * _19031;
                precise float _19037 = (-0.0f) - _19032;
                precise float _19038 = _19025 * _19031;
                precise float _19039 = _19038 + _19037;
                precise float _19041 = _19025 * _19034;
                precise float _19042 = _19035 * 2.0f;
                precise float _19043 = _19042 + (-1.0f);
                precise float _19044 = (-0.0f) - _19036;
                precise float _19045 = _19018 * _19034;
                precise float _19046 = _19045 + _19044;
                precise float _19047 = _19039 * _19039;
                precise float _19048 = 0.00024420025874860584735870361328125f * float((((uint(_19003) << 16u) | _19009) >> 12u) & 4095u);
                precise float _19049 = (-0.0f) - _19041;
                precise float _19050 = _19029 * _19023;
                precise float _19051 = _19050 + _19049;
                precise float _19053 = 1.0f - abs(_19043);
                precise float _19055 = _19046 * _19046;
                precise float _19056 = _19055 + _19047;
                precise float _19057 = _19048 * 2.0f;
                precise float _19058 = _19057 + (-1.0f);
                precise float _19059 = _19051 * _19051;
                precise float _19060 = _19059 + _19056;
                precise float _19062 = _19053 - abs(_19058);
                float _19064 = rsqrt(_19060);
                precise float _19065 = (-0.0f) - _19062;
                float _19071 = clamp(((asuint(_19065) & 2147483647u) == 0u) ? _19065 : max(_19065, _19065), 0.0f, 1.0f);
                precise float _19072 = (-0.0f) - _19071;
                precise float _19075 = _19064 * _19039;
                precise float _19076 = _19058 + ((0.0f <= _19058) ? _19072 : _19071);
                precise float _19079 = _19064 * _19046;
                precise float _19080 = _19064 * _19051;
                float _19081 = asfloat((_18828 != _18841) ? 3212836864u : 1065353216u);
                precise float _19082 = _19081 * _19075;
                precise float _19084 = _19081 * _19079;
                precise float _19085 = _19081 * _19080;
                precise float _19086 = _19082 * _19082;
                precise float _19087 = _19043 + ((0.0f <= _19043) ? _19072 : _19071);
                precise float _19088 = _19076 * _19076;
                precise float _19089 = _19084 * _19084;
                precise float _19090 = _19089 + _19086;
                precise float _19091 = _19087 * _19087;
                precise float _19092 = _19091 + _19088;
                precise float _19093 = _19085 * _19085;
                precise float _19094 = _19093 + _19090;
                precise float _19095 = _19062 * _19062;
                precise float _19096 = _19095 + _19092;
                float _19097 = rsqrt(_19094);
                float _19098 = rsqrt(_19096);
                precise float _19099 = 1.0f - _18885.w;
                uint _19100 = asuint(_19099);
                precise float _19101 = _19076 * _19098;
                uint _19102 = asuint(_19101);
                precise float _19103 = _19097 * _19082;
                precise float _19104 = _19087 * _19098;
                uint _19105 = asuint(_19104);
                precise float _19106 = _19062 * _19098;
                precise float _19108 = _19097 * _19084;
                precise float _19109 = _19097 * _19085;
                uint _19885;
                uint _19886;
                uint _19887;
                uint _19888;
                uint _19889;
                uint _19890;
                uint _19891;
                if (0u == (128u & _18752))
                {
                    uint _19123 = 9216u & _18752;
                    float4 _19124 = heap_Texture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((min((((_161 + 1856u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0))), NULL_SLOT)).Load(int3(uint2(_245, _246), 0u));
                    float _19126 = _19124.x;
                    uint _19127 = asuint(_19126);
                    float _19129 = _19124.z;
                    float _19131 = _19124.w;
                    bool _19133 = 0u == _19123;
                    uint _19308;
                    uint _19309;
                    uint _19310;
                    uint _19311;
                    uint _19312;
                    uint _19313;
                    if (_19133)
                    {
                        uint _19134 = 5u & _18752;
                        uint _36049;
                        uint _36051;
                        uint _36053;
                        uint _36055;
                        uint _36057;
                        uint _36059;
                        if (5u != _19134)
                        {
                            uint _19136 = 32769u & _18752;
                            uint _19138 = 4097u & _18752;
                            bool _19139 = 32769u != _19136;
                            bool _19140 = 3u != (3u & _18752);
                            bool _19141 = 4097u != _19138;
                            uint _36048;
                            uint _36050;
                            uint _36052;
                            uint _36054;
                            uint _36056;
                            uint _36058;
                            if (_19139 ? (_19140 ? (!_19141) : true) : true)
                            {
                                _36048 = _19136;
                                _36050 = _18752;
                                _36052 = 0u;
                                _36054 = _19138;
                                _36056 = 0u;
                                _36058 = _18623;
                            }
                            else
                            {
                                uint _19145 = 12u & _18752;
                                bool _19146 = 12u == _19145;
                                uint _19213;
                                uint _19214;
                                if (_19146)
                                {
                                    uint _19206;
                                    if (1u == (1u & (_18752 >> 5u)))
                                    {
                                        precise float _19150 = 255.0f * _19129;
                                        precise float _19151 = 255.0f * _19131;
                                        bool _19156 = 32767u < ((uint(_19151) << 8u) + uint(_19150));
                                        uint _19181;
                                        if (_19156)
                                        {
                                            uint _19161 = asuint(asfloat(table_lists.Load<uint>((_17860 >> 2u) * 4 + 0)));
                                            uint _19162 = min(_19161, NULL_SLOT);
                                            uint _19171 = asuint(asfloat(view_shifts.Load<uint>((min((min(_19161, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                                            uint _19172 = 1504u + _19171;
                                            _19181 = asuint(asfloat(heap_ByteAddressBuffer(_19162).Load<uint>((min(((_19172 < _19171) ? 1504u : _19172), 2147483584u) >> 2u) * 4 + 0)));
                                        }
                                        else
                                        {
                                            _19181 = 0u;
                                        }
                                        uint _36070;
                                        if (_19156)
                                        {
                                            _36070 = _19181;
                                        }
                                        else
                                        {
                                            uint _19186 = asuint(asfloat(table_lists.Load<uint>((_17860 >> 2u) * 4 + 0)));
                                            uint _19187 = min(_19186, NULL_SLOT);
                                            uint _19196 = asuint(asfloat(view_shifts.Load<uint>((min((min(_19186, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                                            uint _19197 = 1508u + _19196;
                                            _36070 = asuint(asfloat(heap_ByteAddressBuffer(_19187).Load<uint>((min(((_19197 < _19196) ? 1508u : _19197), 2147483584u) >> 2u) * 4 + 0)));
                                        }
                                        _19206 = _36070;
                                    }
                                    else
                                    {
                                        _19206 = 0u;
                                    }
                                    _19213 = (_19139 && (_19140 && (_19141 && (0.0f < _18622)))) ? (16u | _18752) : _18752;
                                    _19214 = _19206;
                                }
                                else
                                {
                                    _19213 = _19145;
                                    _19214 = 0u;
                                }
                                uint _19298;
                                uint _19299;
                                uint _19300;
                                uint _19301;
                                if (_19146)
                                {
                                    _19298 = _19213;
                                    _19299 = _19138;
                                    _19300 = _19214;
                                    _19301 = _18623;
                                }
                                else
                                {
                                    uint _19215 = 10u & _18752;
                                    bool _19216 = 10u == _19215;
                                    uint _19217 = 16u | _18752;
                                    bool _19219 = 0.0f < _18622;
                                    uint _36060;
                                    uint _36061;
                                    uint _36063;
                                    if (_19216)
                                    {
                                        _36060 = _19216 ? ((_19139 && (_19140 && (_19141 && (_19216 && _19219)))) ? (_19216 ? _19217 : _19215) : _18752) : _19215;
                                        _36061 = _19138;
                                        _36063 = _18623;
                                    }
                                    else
                                    {
                                        uint _19226 = 32832u & _18752;
                                        uint _19292;
                                        uint _19293;
                                        uint _19294;
                                        if (32832u != _19226)
                                        {
                                            uint _19228 = 4096u & _18752;
                                            bool _19229 = 0u == _19228;
                                            uint _19268;
                                            uint _19269;
                                            uint _19270;
                                            if (_19229)
                                            {
                                                uint _19230 = 16u & _18752;
                                                bool _19231 = 0u == _19230;
                                                uint _19245;
                                                uint _19246;
                                                uint _19247;
                                                if (_19231)
                                                {
                                                    uint _19232 = 16897u & _18752;
                                                    bool _19233 = 0u == _19232;
                                                    bool _19240 = _19139 && (_19140 && (_19141 && (_19233 && ((0u != _18752) && _19219))));
                                                    _19245 = _19233 ? (_19240 ? _18623 : 0u) : 0u;
                                                    _19246 = _19233 ? (_19240 ? (_19233 ? _19217 : _18752) : _18752) : _18752;
                                                    _19247 = _19232;
                                                }
                                                else
                                                {
                                                    _19245 = _19230;
                                                    _19246 = _19226;
                                                    _19247 = _19138;
                                                }
                                                uint _36067;
                                                uint _36068;
                                                uint _36069;
                                                if (_19231)
                                                {
                                                    _36067 = _19245;
                                                    _36068 = _19246;
                                                    _36069 = _19247;
                                                }
                                                else
                                                {
                                                    bool _19248 = 27u == _18711;
                                                    precise float _19249 = 255.0f * _18622;
                                                    precise float _19263 = 0.066666670143604278564453125f * asfloat(_19248 ? asuint(float((_19248 ? (((_19248 ? uint(asfloat(_19248 ? asuint(_19249) : _19245)) : _19245) >> 4u) & 15u) : _19245) & 255u)) : _19245);
                                                    _36067 = _19248 ? asuint(_19263) : _18623;
                                                    _36068 = _18752;
                                                    _36069 = _19247;
                                                }
                                                _19268 = _36067;
                                                _19269 = _36068;
                                                _19270 = _36069;
                                            }
                                            else
                                            {
                                                _19268 = _19228;
                                                _19269 = _19226;
                                                _19270 = _19138;
                                            }
                                            uint _36064;
                                            uint _36065;
                                            uint _36066;
                                            if (_19229)
                                            {
                                                _36064 = _19268;
                                                _36065 = _19269;
                                                _36066 = _19270;
                                            }
                                            else
                                            {
                                                bool _19272 = 131088u == (131088u & _18752);
                                                precise float _19273 = 255.0f * _18622;
                                                precise float _19287 = 0.066666670143604278564453125f * asfloat(_19272 ? asuint(float((_19272 ? (((_19272 ? uint(asfloat(_19272 ? asuint(_19273) : 0u)) : 0u) >> 4u) & 15u) : 0u) & 255u)) : 0u);
                                                _36064 = _19272 ? asuint(_19287) : 0u;
                                                _36065 = _18752;
                                                _36066 = _19270;
                                            }
                                            _19292 = _36064;
                                            _19293 = _36065;
                                            _19294 = _36066;
                                        }
                                        else
                                        {
                                            _19292 = 0u;
                                            _19293 = _18752;
                                            _19294 = _19138;
                                        }
                                        _36060 = _19293;
                                        _36061 = _19294;
                                        _36063 = _19292;
                                    }
                                    _19298 = _36060;
                                    _19299 = _36061;
                                    _19300 = 0u;
                                    _19301 = _36063;
                                }
                                _36048 = _19298;
                                _36050 = _19298;
                                _36052 = _19301;
                                _36054 = _19299;
                                _36056 = _19300;
                                _36058 = _19301;
                            }
                            _36049 = _36048;
                            _36051 = _36050;
                            _36053 = _36052;
                            _36055 = _36054;
                            _36057 = _36056;
                            _36059 = _36058;
                        }
                        else
                        {
                            _36049 = _19134;
                            _36051 = _18752;
                            _36053 = 0u;
                            _36055 = _18621;
                            _36057 = 0u;
                            _36059 = _18623;
                        }
                        _19308 = _36049;
                        _19309 = _36051;
                        _19310 = _36053;
                        _19311 = _36055;
                        _19312 = _36057;
                        _19313 = _36059;
                    }
                    else
                    {
                        _19308 = asuint(_19106);
                        _19309 = _18752;
                        _19310 = asuint(_18616.y);
                        _19311 = _18621;
                        _19312 = _19123;
                        _19313 = _18623;
                    }
                    uint _35998;
                    uint _36000;
                    uint _36002;
                    uint _36004;
                    uint _36006;
                    uint _36008;
                    uint _36010;
                    if (_19133)
                    {
                        _35998 = _19309;
                        _36000 = _19312;
                        _36002 = _18711;
                        _36004 = _19310;
                        _36006 = _18125;
                        _36008 = _18120;
                        _36010 = _18118;
                    }
                    else
                    {
                        precise float _19326 = _18785 * _248;
                        precise float _19327 = _19326 + _247;
                        uint _19328 = uint(_19327);
                        uint _19336 = (1u << (_19328 & 31u)) & asuint(heap_Buffer_float4(min(asuint(asfloat(table_lists.Load<uint>((min((((_161 + 160u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0))), NULL_SLOT)).Load(min((_19328 >> 5u), 134217727u)).x);
                        uint _19337 = 8192u & _19309;
                        bool _19338 = 0u != _19336;
                        bool _19339 = 0u == _19337;
                        uint _19770;
                        uint _19771;
                        uint _19772;
                        uint _19773;
                        uint _19774;
                        uint _19775;
                        uint _19776;
                        uint _19777;
                        uint _19778;
                        uint _19779;
                        uint _19780;
                        uint _19781;
                        uint _19782;
                        uint _19783;
                        if (_19339)
                        {
                            uint _19341 = 1u & (_19309 >> 10u);
                            uint _36022;
                            uint _36023;
                            uint _36025;
                            uint _36026;
                            uint _36027;
                            uint _36028;
                            uint _36029;
                            uint _36030;
                            uint _36031;
                            uint _36032;
                            uint _36033;
                            uint _36034;
                            uint _36035;
                            if (1u == _19341)
                            {
                                uint _19347 = asuint(asfloat(table_lists.Load<uint>((_17860 >> 2u) * 4 + 0)));
                                uint _19348 = min(_19347, NULL_SLOT);
                                uint _19357 = asuint(asfloat(view_shifts.Load<uint>((min((min(_19347, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                                precise float _19358 = 255.0f * _19124.y;
                                precise float _19359 = 255.0f * _19126;
                                precise float _19360 = 255.0f * _17940;
                                uint _19361 = uint(_19358);
                                uint _19368 = ((_19361 << 8u) & 1792u) | uint(_19359);
                                uint _19371 = 1500u + _19357;
                                uint _19380 = (0u == (8u & _19361)) ? asuint(_19129) : 0u;
                                bool _19381 = 2047u != _19368;
                                uint _19578;
                                uint _19579;
                                uint _19580;
                                uint _19581;
                                uint _19582;
                                uint _19583;
                                uint _19584;
                                uint _19585;
                                uint _19586;
                                uint _19587;
                                uint _19588;
                                uint _19589;
                                if (_19381)
                                {
                                    uint _19390 = asuint(asfloat(table_lists.Load<uint>((min((((_161 + 480u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                                    uint _19391 = min(_19390, NULL_SLOT);
                                    uint _19400 = asuint(asfloat(view_shifts.Load<uint>((min((min(_19390, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                                    uint _19401 = _19368 * 32u;
                                    uint _19402 = _19401 + _19400;
                                    uint _19406 = min(((_19402 < _19400) ? _19401 : _19402), 2147483584u) >> 2u;
                                    float3 _19416 = asfloat(uint3(heap_ByteAddressBuffer(_19391).Load<uint>(_19406 * 4 + 0), heap_ByteAddressBuffer(_19391).Load<uint>((_19406 + 1u) * 4 + 0), heap_ByteAddressBuffer(_19391).Load<uint>((_19406 + 2u) * 4 + 0)));
                                    float _19417 = _19416.x;
                                    float _19418 = _19416.y;
                                    float _19419 = _19416.z;
                                    uint _19420 = _19401 + 12u;
                                    uint _19421 = _19420 + _19400;
                                    uint _19425 = min(((_19421 < _19400) ? _19420 : _19421), 2147483584u) >> 2u;
                                    float3 _19435 = asfloat(uint3(heap_ByteAddressBuffer(_19391).Load<uint>(_19425 * 4 + 0), heap_ByteAddressBuffer(_19391).Load<uint>((_19425 + 1u) * 4 + 0), heap_ByteAddressBuffer(_19391).Load<uint>((_19425 + 2u) * 4 + 0)));
                                    float _19436 = _19435.x;
                                    uint _19437 = asuint(_19436);
                                    float _19438 = _19435.y;
                                    uint _19439 = asuint(_19438);
                                    float _19440 = _19435.z;
                                    uint _19441 = asuint(_19440);
                                    precise float _19442 = _19418 * _19438;
                                    precise float _19443 = _19417 * _19436;
                                    precise float _19444 = _19443 + _19442;
                                    precise float _19445 = _19419 * _19440;
                                    precise float _19446 = _19445 + _19444;
                                    precise float _19447 = (-0.0f) - _19438;
                                    precise float _19448 = _19447 * _19446;
                                    precise float _19449 = _19448 + _19418;
                                    precise float _19450 = (-0.0f) - _19436;
                                    precise float _19451 = _19450 * _19446;
                                    precise float _19452 = _19451 + _19417;
                                    precise float _19453 = (-0.0f) - _19440;
                                    precise float _19454 = _19453 * _19446;
                                    precise float _19455 = _19454 + _19419;
                                    precise float _19456 = _19449 * _19449;
                                    precise float _19457 = _19452 * _19452;
                                    precise float _19458 = _19457 + _19456;
                                    precise float _19459 = _19455 * _19455;
                                    precise float _19460 = _19459 + _19458;
                                    float _19461 = rsqrt(_19460);
                                    precise float _19462 = _19449 * _19461;
                                    uint _19463 = asuint(_19462);
                                    precise float _19464 = _19455 * _19461;
                                    uint _19465 = asuint(_19464);
                                    precise float _19466 = _19417 * _19440;
                                    precise float _19467 = _19452 * _19461;
                                    uint _19468 = asuint(_19467);
                                    precise float _19469 = _19419 * _19438;
                                    precise float _19470 = (-0.0f) - _19466;
                                    precise float _19471 = _19419 * _19436;
                                    precise float _19472 = _19471 + _19470;
                                    precise float _19473 = (-0.0f) - _19469;
                                    precise float _19474 = _19418 * _19440;
                                    precise float _19475 = _19474 + _19473;
                                    precise float _19476 = _19418 * _19436;
                                    precise float _19477 = _19472 * _19472;
                                    precise float _19478 = (-0.0f) - _19476;
                                    precise float _19479 = _19417 * _19438;
                                    precise float _19480 = _19479 + _19478;
                                    precise float _19481 = _19475 * _19475;
                                    precise float _19482 = _19481 + _19477;
                                    precise float _19483 = _19480 * _19480;
                                    precise float _19484 = _19483 + _19482;
                                    float _19485 = rsqrt(_19484);
                                    precise float _19486 = _19485 * _19475;
                                    uint _19487 = asuint(_19486);
                                    precise float _19488 = _19485 * _19472;
                                    uint _19489 = asuint(_19488);
                                    precise float _19490 = _19485 * _19480;
                                    uint _19491 = asuint(_19490);
                                    uint _36036;
                                    uint _36037;
                                    uint _36038;
                                    uint _36039;
                                    uint _36040;
                                    uint _36041;
                                    uint _36042;
                                    uint _36043;
                                    uint _36044;
                                    uint _36045;
                                    uint _36046;
                                    uint _36047;
                                    if (1.0f > _19129)
                                    {
                                        precise float _19493 = 1.0f - _19129;
                                        uint _19502 = asuint(asfloat(table_lists.Load<uint>((min((((_161 + 2112u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                                        bool _19504 = (_19502 >> 31u) != 0u;
                                        uint _19508 = min((_19504 ? HEAP_VIEW_SLOT : _19502), NULL_SLOT);
                                        uint _19512 = min(((_19504 ? (_19502 << 4u) : 0u) + 48u), 2147483584u) >> 2u;
                                        float4 _19520 = asfloat(uint4(_186, _186, heap_ByteAddressBuffer(_19508).Load<uint>((_19512 + 2u) * 4 + 0), heap_ByteAddressBuffer(_19508).Load<uint>((_19512 + 3u) * 4 + 0)));
                                        float _19521 = _19520.z;
                                        float _19522 = _19520.w;
                                        precise float _19536 = _19522 * asfloat(_19310);
                                        precise float _19538 = _19522 * asfloat(_19311);
                                        float4 _19541 = heap_Texture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((min((((_161 + 704u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0))), NULL_SLOT)).SampleLevel(_63, float2(_19536, _19538), 0.0f);
                                        precise float _19545 = _19541.y * 2.0f;
                                        precise float _19546 = _19545 + (-1.0f);
                                        precise float _19547 = _19541.x * 2.0f;
                                        precise float _19548 = _19547 + (-1.0f);
                                        precise float _19549 = _19521 * _19546;
                                        precise float _19550 = _19521 * _19548;
                                        precise float _19551 = _19488 * _19549;
                                        precise float _19552 = _19486 * _19549;
                                        precise float _19553 = _19490 * _19549;
                                        precise float _19554 = _19462 * _19550;
                                        precise float _19555 = _19554 + _19551;
                                        precise float _19556 = _19467 * _19550;
                                        precise float _19557 = _19556 + _19552;
                                        precise float _19558 = _19464 * _19550;
                                        precise float _19559 = _19558 + _19553;
                                        precise float _19560 = _19493 * _19555;
                                        precise float _19561 = _19560 + _18119;
                                        precise float _19562 = _19493 * _19557;
                                        precise float _19563 = _19562 + _18124;
                                        precise float _19564 = _19493 * _19559;
                                        precise float _19565 = _19564 + _18117;
                                        precise float _19566 = _19561 * _19561;
                                        precise float _19567 = _19563 * _19563;
                                        precise float _19568 = _19567 + _19566;
                                        precise float _19569 = _19565 * _19565;
                                        precise float _19570 = _19569 + _19568;
                                        float _19571 = rsqrt(_19570);
                                        precise float _19572 = _19571 * _19561;
                                        precise float _19574 = _19571 * _19563;
                                        precise float _19576 = _19571 * _19565;
                                        _36036 = _19468;
                                        _36037 = _19465;
                                        _36038 = _19463;
                                        _36039 = _19437;
                                        _36040 = _19439;
                                        _36041 = _19441;
                                        _36042 = asuint(_19574);
                                        _36043 = asuint(_19572);
                                        _36044 = asuint(_19576);
                                        _36045 = _19487;
                                        _36046 = _19491;
                                        _36047 = _19489;
                                    }
                                    else
                                    {
                                        _36036 = _19468;
                                        _36037 = _19465;
                                        _36038 = _19463;
                                        _36039 = _19437;
                                        _36040 = _19439;
                                        _36041 = _19441;
                                        _36042 = _18125;
                                        _36043 = _18120;
                                        _36044 = _18118;
                                        _36045 = _19487;
                                        _36046 = _19491;
                                        _36047 = _19489;
                                    }
                                    _19578 = _36036;
                                    _19579 = _36037;
                                    _19580 = _36038;
                                    _19581 = _36039;
                                    _19582 = _36040;
                                    _19583 = _36041;
                                    _19584 = _36042;
                                    _19585 = _36043;
                                    _19586 = _36044;
                                    _19587 = _36045;
                                    _19588 = _36046;
                                    _19589 = _36047;
                                }
                                else
                                {
                                    _19578 = 1065353216u;
                                    _19579 = 0u;
                                    _19580 = 0u;
                                    _19581 = 0u;
                                    _19582 = 0u;
                                    _19583 = 1065353216u;
                                    _19584 = _18125;
                                    _19585 = _18120;
                                    _19586 = _18118;
                                    _19587 = 0u;
                                    _19588 = 0u;
                                    _19589 = 1065353216u;
                                }
                                float _19590 = asfloat(_19585);
                                precise float _19591 = _19101 - _19590;
                                float _19592 = asfloat(_19584);
                                precise float _19593 = _19104 - _19592;
                                float _19595 = asfloat(_19586);
                                precise float _19596 = asfloat(_19308) - _19595;
                                float _19597 = asfloat(_19380);
                                precise float _19599 = _19099 * _19591;
                                precise float _19600 = _19599 + _19590;
                                precise float _19601 = _19099 * _19593;
                                precise float _19602 = _19601 + _19592;
                                precise float _19603 = _19099 * _19596;
                                precise float _19604 = _19603 + _19595;
                                precise float _19606 = _19600 * _19600;
                                precise float _19607 = _19602 * _19602;
                                precise float _19608 = _19607 + _19606;
                                precise float _19609 = _19604 * _19604;
                                precise float _19610 = _19609 + _19608;
                                float _19611 = rsqrt(_19610);
                                precise float _19612 = _19602 * _19611;
                                precise float _19614 = _19600 * _19611;
                                precise float _19616 = _19604 * _19611;
                                uint _19751;
                                uint _19752;
                                uint _19753;
                                uint _19754;
                                uint _19755;
                                uint _19756;
                                if ((0.01960784383118152618408203125f < _19597) ? (!_19381) : true)
                                {
                                    _19751 = _19579;
                                    _19752 = 1u | _19309;
                                    _19753 = _19581;
                                    _19754 = _18125;
                                    _19755 = _18120;
                                    _19756 = _18118;
                                }
                                else
                                {
                                    precise float _19621 = asfloat(_19311) * 2.0f;
                                    precise float _19622 = _19621 + (-1.0f);
                                    precise float _19624 = asfloat(_19310) * 2.0f;
                                    precise float _19625 = _19624 + (-1.0f);
                                    precise float _19627 = _19622 * asfloat(_19589);
                                    precise float _19628 = _19622 * _19622;
                                    precise float _19630 = _19622 * asfloat(_19587);
                                    precise float _19632 = _19622 * asfloat(_19588);
                                    precise float _19634 = _19625 * asfloat(_19580);
                                    precise float _19635 = _19634 + _19627;
                                    precise float _19636 = _19625 * _19625;
                                    precise float _19637 = _19636 + _19628;
                                    precise float _19639 = _19625 * asfloat(_19578);
                                    precise float _19640 = _19639 + _19630;
                                    precise float _19642 = _19625 * asfloat(_19579);
                                    precise float _19643 = _19642 + _19632;
                                    precise float _19644 = _19635 * _19635;
                                    uint _19654 = asuint(asfloat(table_lists.Load<uint>((min((((_161 + 2112u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                                    bool _19656 = (_19654 >> 31u) != 0u;
                                    uint _19660 = min((_19656 ? HEAP_VIEW_SLOT : _19654), NULL_SLOT);
                                    uint _19664 = min(((_19656 ? (_19654 << 4u) : 0u) + 80u), 2147483584u) >> 2u;
                                    float3 _19674 = asfloat(uint3(heap_ByteAddressBuffer(_19660).Load<uint>(_19664 * 4 + 0), heap_ByteAddressBuffer(_19660).Load<uint>((_19664 + 1u) * 4 + 0), heap_ByteAddressBuffer(_19660).Load<uint>((_19664 + 2u) * 4 + 0)));
                                    float _19676 = _19674.y;
                                    precise float _19678 = _19640 * _19640;
                                    precise float _19679 = _19678 + _19644;
                                    precise float _19680 = _19643 * _19643;
                                    precise float _19681 = _19680 + _19679;
                                    precise float _19682 = sqrt(_19637) * _19674.x;
                                    precise float _19686 = (-0.0f) - rsqrt(_19681);
                                    float _19687 = asfloat(_19582);
                                    precise float _19688 = (-0.0f) - _19687;
                                    precise float _19689 = _19635 * _19686;
                                    precise float _19690 = _19689 + _19688;
                                    float _19691 = asfloat(_19581);
                                    precise float _19692 = (-0.0f) - _19691;
                                    precise float _19693 = _19640 * _19686;
                                    precise float _19694 = _19693 + _19692;
                                    float _19695 = asfloat(_19583);
                                    precise float _19696 = (-0.0f) - _19695;
                                    precise float _19697 = _19643 * _19686;
                                    precise float _19698 = _19697 + _19696;
                                    precise float _19699 = _19674.z * log2(clamp(_19682, 0.0f, 1.0f));
                                    precise float _19700 = _19676 * _19690;
                                    precise float _19701 = _19700 + _19687;
                                    precise float _19702 = _19676 * _19694;
                                    precise float _19703 = _19702 + _19691;
                                    precise float _19704 = _19676 * _19698;
                                    precise float _19705 = _19704 + _19695;
                                    float _19706 = exp2(_19699);
                                    precise float _19707 = _19687 - _19701;
                                    precise float _19709 = _19691 - _19703;
                                    precise float _19710 = _19695 - _19705;
                                    precise float _19711 = _19707 * _19706;
                                    precise float _19712 = _19711 + _19701;
                                    precise float _19713 = _19709 * _19706;
                                    precise float _19714 = _19713 + _19703;
                                    precise float _19715 = _19710 * _19706;
                                    precise float _19716 = _19715 + _19705;
                                    precise float _19718 = _19712 * _19712;
                                    precise float _19719 = _19714 * _19714;
                                    precise float _19720 = _19719 + _19718;
                                    precise float _19721 = _19716 * _19716;
                                    precise float _19722 = _19721 + _19720;
                                    float _19723 = rsqrt(_19722);
                                    precise float _19724 = (-0.0f) - _18119;
                                    precise float _19725 = _19712 * _19723;
                                    precise float _19726 = _19725 + _19724;
                                    precise float _19727 = (-0.0f) - _18124;
                                    precise float _19728 = _19714 * _19723;
                                    precise float _19729 = _19728 + _19727;
                                    precise float _19730 = _19716 * _19723;
                                    precise float _19731 = _19730 + _18137;
                                    precise float _19732 = _19597 * _19726;
                                    precise float _19733 = _19732 + _18119;
                                    precise float _19734 = _19597 * _19729;
                                    precise float _19735 = _19734 + _18124;
                                    precise float _19737 = _19597 * _19731;
                                    precise float _19738 = _19737 + _18117;
                                    precise float _19739 = _19733 * _19733;
                                    precise float _19740 = _19735 * _19735;
                                    precise float _19741 = _19740 + _19739;
                                    precise float _19742 = _19738 * _19738;
                                    precise float _19743 = _19742 + _19741;
                                    float _19744 = rsqrt(_19743);
                                    precise float _19745 = _19744 * _19735;
                                    precise float _19747 = _19744 * _19733;
                                    precise float _19749 = _19744 * _19738;
                                    _19751 = asuint(_19707);
                                    _19752 = 2053u | _19309;
                                    _19753 = asuint(_19735);
                                    _19754 = asuint(_19745);
                                    _19755 = asuint(_19747);
                                    _19756 = asuint(_19749);
                                }
                                _36022 = asuint(_19616);
                                _36023 = _19752;
                                _36025 = _19380;
                                _36026 = asuint(asfloat(heap_ByteAddressBuffer(_19348).Load<uint>((min(((_19371 < _19357) ? 1500u : _19371), 2147483584u) >> 2u) * 4 + 0)));
                                _36027 = (uint(_19360) >> 6u) & 1u;
                                _36028 = _19100;
                                _36029 = asuint(_19612);
                                _36030 = asuint(_19614);
                                _36031 = _19751;
                                _36032 = _19753;
                                _36033 = _19754;
                                _36034 = _19755;
                                _36035 = _19756;
                            }
                            else
                            {
                                _36022 = _19308;
                                _36023 = _19309;
                                _36025 = _17941;
                                _36026 = 0u;
                                _36027 = 0u;
                                _36028 = 0u;
                                _36029 = _19105;
                                _36030 = _19102;
                                _36031 = _19127;
                                _36032 = _19341;
                                _36033 = _18125;
                                _36034 = _18120;
                                _36035 = _18118;
                            }
                            _19770 = _36022;
                            _19771 = _36023;
                            _19772 = 0u;
                            _19773 = _36025;
                            _19774 = _36026;
                            _19775 = _36027;
                            _19776 = _36028;
                            _19777 = _36029;
                            _19778 = _36030;
                            _19779 = _36031;
                            _19780 = _36032;
                            _19781 = _36033;
                            _19782 = _36034;
                            _19783 = _36035;
                        }
                        else
                        {
                            _19770 = _19308;
                            _19771 = _19309;
                            _19772 = _19310;
                            _19773 = _17941;
                            _19774 = _19337;
                            _19775 = _18711;
                            _19776 = _19313;
                            _19777 = _19105;
                            _19778 = _19102;
                            _19779 = _19127;
                            _19780 = asuint(_19131);
                            _19781 = _18125;
                            _19782 = _18120;
                            _19783 = _18118;
                        }
                        uint _19832;
                        uint _19833;
                        uint _19834;
                        uint _19835;
                        uint _19836;
                        uint _19837;
                        uint _19838;
                        uint _19839;
                        uint _19840;
                        uint _19841;
                        uint _19842;
                        if (_19339)
                        {
                            _19832 = _19770;
                            _19833 = _19771;
                            _19834 = _19772;
                            _19835 = _19774;
                            _19836 = _19775;
                            _19837 = _19776;
                            _19838 = _19777;
                            _19839 = _19778;
                            _19840 = _19781;
                            _19841 = _19782;
                            _19842 = _19783;
                        }
                        else
                        {
                            precise float _19785 = 255.0f * asfloat(_19779);
                            uint _19786 = 16u | _19771;
                            uint _19787 = uint(_19785);
                            uint _19789 = 127u & _19787;
                            uint _19791 = (_19787 & 128u) | _19336;
                            bool _19792 = 0u != _19791;
                            precise float _19794 = 255.0f * asfloat(_19773);
                            uint _19802 = _19792 ? (((_19792 ? uint(asfloat(_19792 ? asuint(_19794) : _19791)) : _19791) >> 6u) & 1u) : 0u;
                            uint _36011;
                            uint _36012;
                            uint _36013;
                            uint _36014;
                            uint _36015;
                            uint _36016;
                            uint _36017;
                            uint _36018;
                            uint _36019;
                            uint _36020;
                            uint _36021;
                            if (_19338)
                            {
                                precise float _19804 = asfloat(_19778) - _18119;
                                precise float _19806 = asfloat(_19777) - _18124;
                                precise float _19808 = asfloat(_19770) - _18117;
                                float _19809 = asfloat(_19338 ? _19100 : 0u);
                                precise float _19810 = _19804 * _19809;
                                precise float _19811 = _19810 + _18119;
                                precise float _19812 = _19806 * _19809;
                                precise float _19813 = _19812 + _18124;
                                precise float _19814 = _19808 * _19809;
                                precise float _19815 = _19814 + _18117;
                                precise float _19816 = _19811 * _19811;
                                precise float _19817 = _19813 * _19813;
                                precise float _19818 = _19817 + _19816;
                                precise float _19819 = _19815 * _19815;
                                precise float _19820 = _19819 + _19818;
                                float _19821 = rsqrt(_19820);
                                precise float _19822 = _19813 * _19821;
                                precise float _19824 = _19811 * _19821;
                                precise float _19826 = _19815 * _19821;
                                _36011 = asuint(_19826);
                                _36012 = _19786;
                                _36013 = _19780;
                                _36014 = _19789;
                                _36015 = _19802;
                                _36016 = _19100;
                                _36017 = asuint(_19822);
                                _36018 = asuint(_19824);
                                _36019 = _18125;
                                _36020 = _18120;
                                _36021 = _18118;
                            }
                            else
                            {
                                _36011 = _19770;
                                _36012 = _19786;
                                _36013 = _19780;
                                _36014 = _19789;
                                _36015 = _19802;
                                _36016 = 0u;
                                _36017 = _19777;
                                _36018 = _19778;
                                _36019 = _18125;
                                _36020 = _18120;
                                _36021 = _18118;
                            }
                            _19832 = _36011;
                            _19833 = _36012;
                            _19834 = _36013;
                            _19835 = _36014;
                            _19836 = _36015;
                            _19837 = _36016;
                            _19838 = _36017;
                            _19839 = _36018;
                            _19840 = _36019;
                            _19841 = _36020;
                            _19842 = _36021;
                        }
                        uint _35997;
                        uint _35999;
                        uint _36001;
                        uint _36003;
                        uint _36005;
                        uint _36007;
                        uint _36009;
                        if ((0u != _19836) ? (!(0u != ((_19833 & 1024u) | _19336))) : true)
                        {
                            _35997 = _19833;
                            _35999 = _19835;
                            _36001 = _19836;
                            _36003 = _19834;
                            _36005 = _19840;
                            _36007 = _19841;
                            _36009 = _19842;
                        }
                        else
                        {
                            float _19850 = asfloat(_19841);
                            precise float _19851 = asfloat(_19839) - _19850;
                            float _19853 = asfloat(_19840);
                            precise float _19854 = asfloat(_19838) - _19853;
                            float _19856 = asfloat(_19842);
                            precise float _19857 = asfloat(_19832) - _19856;
                            float _19858 = asfloat(_19837);
                            precise float _19859 = _19851 * _19858;
                            precise float _19860 = _19859 + _19850;
                            precise float _19861 = _19854 * _19858;
                            precise float _19862 = _19861 + _19853;
                            precise float _19863 = _19857 * _19858;
                            precise float _19864 = _19863 + _19856;
                            precise float _19865 = _19860 * _19860;
                            precise float _19866 = _19862 * _19862;
                            precise float _19867 = _19866 + _19865;
                            precise float _19868 = _19864 * _19864;
                            precise float _19869 = _19868 + _19867;
                            float _19871 = rsqrt(_19869);
                            precise float _19872 = _19862 * _19871;
                            precise float _19874 = _19860 * _19871;
                            precise float _19876 = _19864 * _19871;
                            _35997 = _19833;
                            _35999 = _19835;
                            _36001 = asuint(_19869);
                            _36003 = _19834;
                            _36005 = asuint(_19872);
                            _36007 = asuint(_19874);
                            _36009 = asuint(_19876);
                        }
                        _35998 = _35997;
                        _36000 = _35999;
                        _36002 = _36001;
                        _36004 = _36003;
                        _36006 = _36005;
                        _36008 = _36007;
                        _36010 = _36009;
                    }
                    _19885 = _35998;
                    _19886 = _36000;
                    _19887 = _36002;
                    _19888 = _36004;
                    _19889 = _36006;
                    _19890 = _36008;
                    _19891 = _36010;
                }
                else
                {
                    _19885 = _18752;
                    _19886 = 0u;
                    _19887 = _18711;
                    _19888 = _18623;
                    _19889 = _18125;
                    _19890 = _18120;
                    _19891 = _18118;
                }
                precise float _19892 = _18423.x - _18425;
                precise float _19893 = _18430 * _19892;
                precise float _19894 = _19893 + _18425;
                uint _19927;
                if (_18443)
                {
                    uint _19900 = asuint(asfloat(table_lists.Load<uint>((_166 >> 2u) * 4 + 0)));
                    bool _19902 = (_19900 >> 31u) != 0u;
                    uint _19906 = min((_19902 ? HEAP_VIEW_SLOT : _19900), NULL_SLOT);
                    uint _19910 = min(((_19902 ? (_19900 << 4u) : 0u) + 192u), 2147483584u) >> 2u;
                    float2 _19917 = asfloat(uint2(heap_ByteAddressBuffer(_19906).Load<uint>(_19910 * 4 + 0), heap_ByteAddressBuffer(_19906).Load<uint>((_19910 + 1u) * 4 + 0)));
                    float _19919 = _19917.y;
                    precise float _19920 = _19917.x - _19919;
                    precise float _19921 = _18430 * _19920;
                    precise float _19922 = _19921 + _19919;
                    precise float _19923 = _19922 - _19894;
                    precise float _19924 = _18442 * _19923;
                    precise float _19925 = _19924 + _19894;
                    _19927 = asuint(_19925);
                }
                else
                {
                    _19927 = asuint(_19894);
                }
                precise float _19928 = _18700 * _18119;
                float _19929 = asfloat(_19888);
                precise float _19931 = _18696 * _18124;
                precise float _19932 = _19931 + _19928;
                precise float _19933 = _18707 * _18117;
                precise float _19934 = _19933 + _19932;
                uint _24736;
                uint _24737;
                uint _24738;
                uint _24739;
                uint _24740;
                uint _24741;
                uint _24742;
                bool _35525;
                bool _36595;
                if (countbits(WaveActiveBallot((0.0f == _19929) ? (!(0.0f >= _19934)) : true).x) != 0u)
                {
                    precise float _19951 = _19103 * asfloat(_19890);
                    bool _19953 = 0.0f < _19929;
                    precise float _19955 = _19108 * asfloat(_19889);
                    precise float _19956 = _19955 + _19951;
                    precise float _19958 = 0.5f * _18109;
                    precise float _19960 = _19109 * asfloat(_19891);
                    precise float _19961 = _19960 + _19956;
                    precise float _19962 = 0.004999999888241291046142578125f * _19958;
                    precise float _19963 = _19962 + 0.0f;
                    precise float _19965 = _19961 * _19961;
                    uint _19969 = asuint(heap_Texture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((_287 >> 2u) * 4 + 0))), NULL_SLOT)).Load(int3(uint2(_245, _246), 0u)).y);
                    precise float _19970 = (-0.0f) - _19965;
                    precise float _19971 = _19970 * _19965;
                    precise float _19972 = _19971 + 1.0f;
                    uint _19978 = asuint(asfloat(table_lists.Load<uint>((_18630 >> 2u) * 4 + 0)));
                    bool _19980 = (_19978 >> 31u) != 0u;
                    uint _19984 = min((_19980 ? HEAP_VIEW_SLOT : _19978), NULL_SLOT);
                    uint _19988 = min(((_19980 ? (_19978 << 4u) : 0u) + 256u), 2147483584u) >> 2u;
                    float2 _19995 = asfloat(uint2(heap_ByteAddressBuffer(_19984).Load<uint>(_19988 * 4 + 0), heap_ByteAddressBuffer(_19984).Load<uint>((_19988 + 1u) * 4 + 0)));
                    float _19996 = _19995.x;
                    uint _19998 = 7u & _19969;
                    bool _20000 = 5u != _19998;
                    bool _20004 = 1u == (3u & _19969);
                    float _20005 = asfloat((_19953 && ((0u == (3104u & _19885)) && _20000)) ? 1000593162u : 981668463u);
                    precise float _20006 = _18525 * _20005;
                    precise float _20007 = _20006 + _20005;
                    uint _20008 = _20004 ? 0u : asuint(_19963);
                    precise float _20009 = clamp(_19972, 0.0f, 1.0f) * _20007;
                    uint _20010 = asuint(_20009);
                    float _20018 = (((_20010 | _20008) & 2147483647u) == 0u) ? asfloat(_20010 & _20008) : max(_20009, asfloat(_20008));
                    precise float _20019 = _18124 * _20018;
                    precise float _20020 = _20019 + _18113;
                    uint _20021 = asuint(_20020);
                    precise float _20022 = _18119 * _20018;
                    precise float _20023 = _20022 + _18111;
                    uint _20024 = asuint(_20023);
                    precise float _20025 = _18117 * _20018;
                    precise float _20026 = _20025 + _18116;
                    uint _20027 = asuint(_20026);
                    uint _20028 = _18443 ? 16u : 32u;
                    uint _20133;
                    if (_19996 <= _18109)
                    {
                        uint _20034 = asuint(asfloat(table_lists.Load<uint>((_17860 >> 2u) * 4 + 0)));
                        uint _20035 = min(_20034, NULL_SLOT);
                        uint _20044 = asuint(asfloat(view_shifts.Load<uint>((min((min(_20034, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                        uint _20045 = 1532u + _20044;
                        uint _20054 = 1536u + _20044;
                        uint _20063 = 1520u + _20044;
                        precise float _20076 = 0.3333333432674407958984375f * float(asuint(asfloat(heap_ByteAddressBuffer(_20035).Load<uint>((min(((_20054 < _20044) ? 1536u : _20054), 2147483584u) >> 2u) * 4 + 0))) + _246);
                        precise float _20077 = 0.3333333432674407958984375f * float(asuint(asfloat(heap_ByteAddressBuffer(_20035).Load<uint>((min(((_20045 < _20044) ? 1532u : _20045), 2147483584u) >> 2u) * 4 + 0))) + _245);
                        float _20078 = frac(_20076);
                        float _20080 = (_20078 >= 1.0f) ? 0.999999940395355224609375f : _20078;
                        precise float _20081 = (-0.0f) - _20076;
                        precise float _20083 = (-0.0f) - _20080;
                        float _20085 = frac(_20077);
                        float _20087 = (_20085 >= 1.0f) ? 0.999999940395355224609375f : _20085;
                        precise float _20088 = (-0.0f) - _20077;
                        precise float _20090 = 3.0f * ((_20076 >= _20081) ? _20080 : _20083);
                        precise float _20091 = (-0.0f) - _20087;
                        precise float _20093 = 3.0f * _20090;
                        precise float _20094 = 3.0f * ((_20077 >= _20088) ? _20087 : _20091);
                        precise float _20095 = _20094 + _20093;
                        uint _20097 = asuint(asfloat(heap_ByteAddressBuffer(_20035).Load<uint>((min(((_20063 < _20044) ? 1520u : _20063), 2147483584u) >> 2u) * 4 + 0))) + uint(int(_20095));
                        uint _20102 = uint((954437177ull * uint64_t(_20097)) >> 32ull) >> 1u;
                        uint _20105 = _20097 - ((_20102 << 3u) + _20102);
                        bool _20106 = 0u != _20105;
                        precise float _20121 = 0.100000001490116119384765625f * asfloat(_20106 ? asuint(float((_20106 ? ((407331666u >> ((_20106 ? (28u & (_20106 ? ((_20105 << 2u) + 28u) : 1063675494u)) : 1063675494u) & 31u)) & 15u) : 1063675494u) & 255u)) : 1063675494u);
                        precise float _20124 = _19995.y - _19996;
                        precise float _20125 = _18109 - _19996;
                        precise float _20126 = 1.0f / _20124;
                        precise float _20127 = _20125 * _20126;
                        _20133 = ((asfloat(_20106 ? asuint(_20121) : 1063675494u) > clamp(_20127, 0.0f, 1.0f)) ? 0u : 128u) | _20028;
                    }
                    else
                    {
                        _20133 = _20028;
                    }
                    bool _20134 = 0.0f > _19934;
                    uint _20279;
                    uint _20280;
                    uint _20281;
                    if (_19953 ? (_20000 ? (!_20134) : true) : true)
                    {
                        _20279 = _20021;
                        _20280 = _20024;
                        _20281 = _20027;
                    }
                    else
                    {
                        uint _20207;
                        if (0u == _19998)
                        {
                            uint _20147 = asuint(asfloat(table_lists.Load<uint>((min((((_161 + 608u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                            uint _20148 = min(_20147, NULL_SLOT);
                            uint _20157 = asuint(asfloat(view_shifts.Load<uint>((min((min(_20147, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                            uint _20159 = (((uint(_18592) << 8u) | uint(_18593)) * 48u) + 12u;
                            uint _20160 = _20159 + _20157;
                            uint _20177 = asuint(asfloat(table_lists.Load<uint>((min((((_161 + 96u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                            uint _20178 = min(_20177, NULL_SLOT);
                            uint _20187 = asuint(asfloat(view_shifts.Load<uint>((min((min(_20177, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                            uint _20190 = ((asuint(asfloat(heap_ByteAddressBuffer(_20148).Load<uint>((min(((_20160 < _20157) ? _20159 : _20160), 2147483584u) >> 2u) * 4 + 0))) >> 16u) * 32u) + 24u;
                            uint _20191 = _20190 + _20187;
                            _20207 = (_19953 && (_20000 && (_20134 && (1u == (1u & (asuint(asfloat(heap_ByteAddressBuffer(_20178).Load<uint>((min(((_20191 < _20187) ? _20190 : _20191), 2147483584u) >> 2u) * 4 + 0))) >> 20u)))))) ? 4294967295u : 0u;
                        }
                        else
                        {
                            _20207 = 0u;
                        }
                        uint _35994;
                        uint _35995;
                        uint _35996;
                        if (4294967295u == _20207)
                        {
                            _35994 = _20021;
                            _35995 = _20024;
                            _35996 = _20027;
                        }
                        else
                        {
                            uint _20266;
                            if (0u != _19886)
                            {
                                uint _20219 = asuint(asfloat(table_lists.Load<uint>((min((((_161 + 640u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                                uint _20220 = min(_20219, NULL_SLOT);
                                uint _20229 = asuint(asfloat(view_shifts.Load<uint>((min((min(_20219, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                                precise float _20230 = 1.0f - _19929;
                                uint _20232 = _19886 * 48u;
                                uint _20233 = _20232 + 36u;
                                uint _20234 = _20233 + _20229;
                                uint _20242 = _20232 + 40u;
                                uint _20243 = _20242 + _20229;
                                float _20250 = asfloat(heap_ByteAddressBuffer(_20220).Load<uint>((min(((_20243 < _20229) ? _20242 : _20243), 2147483584u) >> 2u) * 4 + 0));
                                uint _20251 = _20232 + 44u;
                                uint _20252 = _20251 + _20229;
                                precise float _20260 = asfloat(heap_ByteAddressBuffer(_20220).Load<uint>((min(((_20234 < _20229) ? _20233 : _20234), 2147483584u) >> 2u) * 4 + 0)) * log2(_20230);
                                precise float _20261 = asfloat(heap_ByteAddressBuffer(_20220).Load<uint>((min(((_20252 < _20229) ? _20251 : _20252), 2147483584u) >> 2u) * 4 + 0)) - _20250;
                                precise float _20263 = exp2(_20260) * _20261;
                                precise float _20264 = _20263 + _20250;
                                _20266 = asuint(_20264);
                            }
                            else
                            {
                                _20266 = _20004 ? 1022739087u : 1036831949u;
                            }
                            precise float _20267 = (-0.0f) - _18124;
                            float _20268 = asfloat(_20266);
                            precise float _20269 = _20267 * _20268;
                            precise float _20270 = _20269 + _18113;
                            precise float _20272 = (-0.0f) - _18119;
                            precise float _20273 = _20272 * _20268;
                            precise float _20274 = _20273 + _18111;
                            precise float _20276 = _18137 * _20268;
                            precise float _20277 = _20276 + _18116;
                            _35994 = asuint(_20270);
                            _35995 = asuint(_20274);
                            _35996 = asuint(_20277);
                        }
                        _20279 = _35994;
                        _20280 = _35995;
                        _20281 = _35996;
                    }
                    uint _20282 = _267 & 65535u;
                    uint _20288 = uint((uint64_t(_263) | (uint64_t(_20282) << 32ull)) >> 8ull);
                    uint4 _20289 = WaveActiveBallot(true);
                    precise float _20292 = (-140.0f) + _18109;
                    float _20293 = asfloat(_18126 ? asuint(_18186) : 0u);
                    precise float _20294 = _17459 + _20293;
                    uint _20295 = asuint(_20294);
                    uint _20296 = WaveReadLaneAt(_20288, firstbitlow(_20289.x));
                    precise float _20297 = 0.01666666753590106964111328125f * _20292;
                    float _20298 = clamp(_20297, 0.0f, 1.0f);
                    float _20299 = abs(_19934);
                    uint _20301 = asuint(_20299);
                    uint _20308 = 516u | _20133;
                    uint64_t _20317 = uint64_t(_20296) << 8ull;
                    precise float _20321 = (-2.0f) * _20298;
                    precise float _20322 = _20321 + 3.0f;
                    uint _20323 = uint(_20317) | 48u;
                    precise float _20324 = 1.0f / ((((1036831949u | _20301) & 2147483647u) == 0u) ? asfloat(1036831949u & _20301) : max(0.100000001490116119384765625f, _20299));
                    uint _20329 = min(((_20323 >> 16u) | ((uint(_20317 >> 32ull) & 255u) << 16u)), 2097151u);
                    uint _20332 = min((_20329 << 3u), 2147483584u) >> 2u;
                    float2 _20339 = asfloat(uint2(0u, 0u));
                    uint _20342 = asuint(_20339.x);
                    uint _20352 = min((_268 + _20342), NULL_SLOT);
                    uint _20361 = 1u;
                    precise float _20362 = _20298 * _20322;
                    precise float _20363 = _20298 * _20362;
                    precise float _20364 = 0.20000000298023223876953125f * _20324;
                    precise float _20365 = _20364 + _20293;
                    precise float _20367 = _20363 * (-5.0f);
                    precise float _20368 = _20367 + 8.5f;
                    precise float _20369 = _20365 + _20368;
                    uint _20375 = countbits((WaveGetLaneIndex() >= 32u) ? 4294967295u : ((1u << (WaveGetLaneIndex() & 31u)) - 1u));
                    bool _20376 = int(_20361) > int(0u);
                    precise float _20377 = ((((981668463u | _20295) & 2147483647u) == 0u) ? asfloat(981668463u & _20295) : max(0.001000000047497451305389404296875f, _20294)) + _20369;
                    uint4 _20378 = WaveActiveBallot(_20376);
                    uint _20379 = _20378.x;
                    uint _23852;
                    uint _23853;
                    uint _23854;
                    uint _23855;
                    uint _23856;
                    uint _23857;
                    bool _35527;
                    bool _36594;
                    if (_20376)
                    {
                        // site 2 (console E 0x9598, X 0xa4b8): the walk is a host ray query of scene0; the root load before
                        // it (header +48) is the constant 1. The header comment says what each value is.
                        {
                            float3 rq_origin = float3(asfloat(_20279), asfloat(_20280), asfloat(_20281));
                            float3 rq_direction = float3(_18696, _18700, _18707);
                            float rq_tmin = max(_20377, 0.0f);
                            float rq_tmax = asfloat(1166016512u);
                            bool rq_hit = false;
                            float rq_t = 0.0f;
                            float2 rq_bary = 0.0f.xx;
                            bool rq_front = false;
                            uint rq_count = 0u;
                            if ((rq_tmin < rq_tmax) && !isnan(_20377) && !any(isnan(rq_origin)) && !any(isnan(rq_direction)))
                            {
                                RayQuery<RAY_FLAG_ACCEPT_FIRST_HIT_AND_END_SEARCH | RAY_FLAG_SKIP_PROCEDURAL_PRIMITIVES> rq;
                                RayDesc rq_ray = { rq_origin, rq_tmin, rq_direction, rq_tmax };
                                rq.TraceRayInline(scene0, _20308, 0xA0u, rq_ray);
                                while (rq.Proceed())
                                {
                                    // the walk's stop (console 0xa3dc): the lane leaves where 65535u > its count of passes fails
                                    if (!(65535u > rq_count))
                                    {
                                        rq.Abort();
                                        break;
                                    }
                                    rq_count = rq_count + 1u;
                                    // a non-opaque candidate: the body decides; its commit ends the walk (accept-first)
                                    if ((rq.CandidateType() == CANDIDATE_NON_OPAQUE_TRIANGLE) && site2_commits(rq.CandidateTriangleRayT(),
                                        rq.CandidateInstanceID(), rq.CandidateInstanceContributionToHitGroupIndex(), rq.CandidateGeometryIndex(), _161, _18700, _20280, _18707, _20281, _18696, _20279, _64))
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
                            _23852 = rq_hit ? asuint(rq_bary.y) : 0u; // v15 BaryJ
                            _23853 = rq_hit ? asuint(rq_bary.x) : 0u; // v16 BaryI
                            _23854 = rq_hit ? asuint(rq_t) : 1166016512u; // v21 CommittedTOrEntry
                            _23855 = rq_hit ? 1u : 0u; // v22 Hit
                            _23856 = rq_hit ? 1u : 0u; // v24 Instance
                            _23857 = rq_count; // v31 count
                            _36594 = _36591; // as at a walk left normally
                            _35527 = true; // as at a walk left normally
                        }
                    }
                    else
                    {
                        _23852 = 0u;
                        _23853 = 0u;
                        _23854 = 1166016512u;
                        _23855 = 0u;
                        _23856 = 0u;
                        _23857 = 0u;
                        _36594 = _36591;
                        _35527 = true;
                    }
                    uint _35872;
                    uint _35874;
                    uint _35876;
                    uint _35878;
                    uint _35880;
                    uint _35882;
                    uint _35884;
                    bool _36616;
                    if (_35527)
                    {
                        bool _23861 = 0u != _23855;
                        bool _23863 = 65534u < _23857;
                        bool _23864 = 0u != (_23861 ? ((4u > (4u & _23855)) ? 1u : 2u) : 0u);
                        uint _24134;
                        uint _24135;
                        uint _24136;
                        uint _24137;
                        uint _24138;
                        uint _24139;
                        if (_23863 ? false : (!_23864))
                        {
                            _24134 = 3296329728u;
                            _24135 = 0u;
                            _24136 = 0u;
                            _24137 = 0u;
                            _24138 = 0u;
                            _24139 = 0u;
                        }
                        else
                        {
                            uint64_t _23871 = uint64_t(_23856 >> 3u) << 6ull;
                            uint _23872 = uint(_23871);
                            uint _23875 = _23872 + (_263 & 4294967040u);
                            bool _23876 = _23875 < _23872;
                            bool _23882 = 0u != _23856;
                            uint _23883 = 52u | _23875;
                            uint _23886 = ((((_20282 & 255u) + uint(_23871 >> 32ull)) + uint(_23863 ? _23876 : (_23864 && _23876))) & 255u) << 16u;
                            uint _23888 = min(((_23883 >> 16u) | _23886), 2097151u);
                            uint _23891 = min((_23888 << 3u), 2147483584u) >> 2u;
                            float2 _23898 = asfloat(uint2(0u, 0u));
                            uint _23901 = asuint(_23898.x);
                            uint _23911 = min((_268 + _23901), NULL_SLOT);
                            uint _23918 = rt_contribution;
                            bool _23923 = _23882 ? (!_23861) : true;
                            bool _23925 = _23863 ? _23923 : (_23864 ? _23923 : true);
                            uint _24021;
                            if (_23925)
                            {
                                _24021 = 0u;
                            }
                            else
                            {
                                uint _23926 = 60u | _23875;
                                uint _23930 = min(((_23926 >> 16u) | _23886), 2097151u);
                                uint _23933 = min((_23930 << 3u), 2147483584u) >> 2u;
                                float2 _23940 = asfloat(uint2(0u, 0u));
                                uint _23943 = asuint(_23940.x);
                                uint _23953 = min((_268 + _23943), NULL_SLOT);
                                uint _23960 = 0u;
                                uint64_t _23964 = uint64_t(_23855 >> 3u) << 6ull;
                                uint64_t _23969 = uint64_t(asuint(asfloat(_23960))) << 8ull;
                                uint _23970 = uint(_23969);
                                uint _23973 = _23970 + uint(_23964);
                                bool _23976 = _23882 && (_23861 && (_23973 < _23970));
                                uint _23982 = 48u | _23973;
                                uint _23987 = min(((_23982 >> 16u) | ((((uint(_23969 >> 32ull) + uint(_23964 >> 32ull)) + uint(_23863 ? _23976 : (_23864 && _23976))) & 255u) << 16u)), 2097151u);
                                uint _23990 = min((_23987 << 3u), 2147483584u) >> 2u;
                                float2 _23997 = asfloat(uint2(0u, 0u));
                                uint _24000 = asuint(_23997.x);
                                uint _24010 = min((_268 + _24000), NULL_SLOT);
                                _24021 = asuint(asfloat((rt_geometry << 8u))) >> 8u;
                            }
                            uint _24022 = _24021 + (16383u & asuint(asfloat(_23918)));
                            uint _35887;
                            uint _35888;
                            uint _35889;
                            uint _35890;
                            uint _35892;
                            if (_23925)
                            {
                                _35887 = _23854;
                                _35888 = _23853;
                                _35889 = _24022;
                                _35890 = 4294967295u;
                                _35892 = _23852;
                            }
                            else
                            {
                                uint _24023 = 60u | _23875;
                                uint _24024 = 7u & _23855;
                                uint _24028 = min(((_24023 >> 16u) | _23886), 2097151u);
                                uint _24031 = min((_24028 << 3u), 2147483584u) >> 2u;
                                float2 _24038 = asfloat(uint2(0u, 0u));
                                uint _24041 = asuint(_24038.x);
                                uint _24051 = min((_268 + _24041), NULL_SLOT);
                                uint _24058 = 0u;
                                uint64_t _24065 = uint64_t(_23855 >> 3u) << 6ull;
                                bool _24070 = _23882 && (_23861 && (2u > _24024));
                                uint _24073 = (_23863 ? _24070 : (_23864 && _24070)) ? ((_24024 << 2u) + 52u) : 52u;
                                uint _24074 = _24073 + uint(_24065);
                                bool _24077 = _23882 && (_23861 && (_24074 < _24073));
                                uint64_t _24083 = uint64_t(asuint(asfloat(_24058))) << 8ull;
                                uint _24087 = _24074 + uint(_24083);
                                bool _24090 = _23882 && (_23861 && (_24087 < _24074));
                                uint _24100 = min(((_24087 >> 16u) | (((((uint(_24065 >> 32ull) + uint(_23863 ? _24077 : (_23864 && _24077))) + uint(_24083 >> 32ull)) + uint(_23863 ? _24090 : (_23864 && _24090))) & 255u) << 16u)), 2097151u);
                                uint _24103 = min((_24100 << 3u), 2147483584u) >> 2u;
                                float2 _24110 = asfloat(uint2(0u, 0u));
                                uint _24113 = asuint(_24110.x);
                                uint _24123 = min((_268 + _24113), NULL_SLOT);
                                _35887 = _23854;
                                _35888 = _23853;
                                _35889 = _24022;
                                _35890 = asuint(asfloat(rt_primitive));
                                _35892 = _23852;
                            }
                            _24134 = _35887;
                            _24135 = _35888;
                            _24136 = _35889;
                            _24137 = _35890;
                            _24138 = 4294967295u;
                            _24139 = _35892;
                        }
                        uint _35871;
                        uint _35873;
                        uint _35875;
                        uint _35877;
                        uint _35879;
                        uint _35881;
                        uint _35883;
                        if (4294967295u == _24138)
                        {
                            uint _24144 = min((((_161 + 256u) >> 5u) << 2u), 2147483584u);
                            uint _24149 = asuint(asfloat(table_lists.Load<uint>((_24144 >> 2u) * 4 + 0)));
                            uint _24150 = min(_24149, NULL_SLOT);
                            uint _24159 = asuint(asfloat(view_shifts.Load<uint>((min((min(_24149, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                            uint _24164 = asuint(asfloat(table_lists.Load<uint>((_17860 >> 2u) * 4 + 0)));
                            uint _24165 = min(_24164, NULL_SLOT);
                            uint _24174 = asuint(asfloat(view_shifts.Load<uint>((min((min(_24164, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                            uint _24175 = _24136 * 116u;
                            uint _24176 = _24175 + 8u;
                            uint _24177 = _24176 + _24159;
                            uint _24186 = _24175 + _24159;
                            uint _24195 = 1808u + _24174;
                            uint _24728;
                            if (asuint(asfloat(heap_ByteAddressBuffer(_24165).Load<uint>((min(((_24195 < _24174) ? 1808u : _24195), 2147483584u) >> 2u) * 4 + 0))) == asuint(asfloat(heap_ByteAddressBuffer(_24150).Load<uint>((min(((_24177 < _24159) ? _24176 : _24177), 2147483584u) >> 2u) * 4 + 0))))
                            {
                                uint _24209 = asuint(asfloat(table_lists.Load<uint>((_24144 >> 2u) * 4 + 0)));
                                uint _24210 = min(_24209, NULL_SLOT);
                                uint _24219 = asuint(asfloat(view_shifts.Load<uint>((min((min(_24209, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                                uint _24220 = _24175 + 4u;
                                uint _24221 = _24220 + _24219;
                                uint _35886;
                                if (0u == (8u & asuint(asfloat(heap_ByteAddressBuffer(_24210).Load<uint>((min(((_24221 < _24219) ? _24220 : _24221), 2147483584u) >> 2u) * 4 + 0)))))
                                {
                                    uint _24236 = asuint(asfloat(table_lists.Load<uint>((_24144 >> 2u) * 4 + 0)));
                                    uint _24237 = min(_24236, NULL_SLOT);
                                    uint _24246 = asuint(asfloat(view_shifts.Load<uint>((min((min(_24236, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                                    uint _24247 = _24175 + 20u;
                                    uint _24248 = _24247 + _24246;
                                    uint _24256 = asuint(asfloat(heap_ByteAddressBuffer(_24237).Load<uint>((min(((_24248 < _24246) ? _24247 : _24248), 2147483584u) >> 2u) * 4 + 0)));
                                    bool _24257 = 0u == _24256;
                                    uint _24324;
                                    uint _24325;
                                    uint _24326;
                                    uint _24327;
                                    uint _24328;
                                    if (_24257)
                                    {
                                        uint _24262 = asuint(asfloat(table_lists.Load<uint>((_24144 >> 2u) * 4 + 0)));
                                        uint _24263 = min(_24262, NULL_SLOT);
                                        uint _24272 = asuint(asfloat(view_shifts.Load<uint>((min((min(_24262, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                                        uint _24273 = _24175 + 88u;
                                        uint _24274 = _24273 + _24272;
                                        uint _24282 = asuint(asfloat(heap_ByteAddressBuffer(_24263).Load<uint>((min(((_24274 < _24272) ? _24273 : _24274), 2147483584u) >> 2u) * 4 + 0)));
                                        uint _24284 = _24282 >> 9u;
                                        uint _24286 = _24282 >> 18u;
                                        float _24297 = float(510u & _24286);
                                        float _24299 = exp2(float(int((_24282 >> 27u) - 24u)));
                                        precise float _24304 = float(510u & _24284) * _24299;
                                        precise float _24305 = float(510u & _24282) * _24299;
                                        precise float _24307 = _24297 * _24299;
                                        uint _24308 = (1u == (1u & _24286)) ? 3212836864u : 1065353216u;
                                        precise float _24310 = asfloat((1u == (1u & _24284)) ? 3212836864u : 1065353216u) * _24304;
                                        precise float _24312 = asfloat((1u == (1u & _24282)) ? 3212836864u : 1065353216u) * _24305;
                                        precise float _24314 = asfloat(_24308) * _24307;
                                        precise float _24316 = _24310 * _24310;
                                        precise float _24317 = _24312 * _24312;
                                        precise float _24318 = _24317 + _24316;
                                        precise float _24319 = _24314 * _24314;
                                        precise float _24320 = _24319 + _24318;
                                        _24324 = asuint(_24314);
                                        _24325 = asuint(clamp(sqrt(_24320), 0.0f, 1.0f));
                                        _24326 = _24308;
                                        _24327 = asuint(_24305);
                                        _24328 = asuint(_24297);
                                    }
                                    else
                                    {
                                        _24324 = _24135;
                                        _24325 = 1065353216u;
                                        _24326 = _24256;
                                        _24327 = _24136;
                                        _24328 = _24137;
                                    }
                                    uint _35885;
                                    if (_24257)
                                    {
                                        _35885 = _24325;
                                    }
                                    else
                                    {
                                        uint _24333 = asuint(asfloat(table_lists.Load<uint>((_24144 >> 2u) * 4 + 0)));
                                        uint _24334 = min(_24333, NULL_SLOT);
                                        uint _24343 = asuint(asfloat(view_shifts.Load<uint>((min((min(_24333, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                                        float _24344 = asfloat(_24324);
                                        precise float _24345 = 1.0f - _24344;
                                        float _24346 = asfloat(_24139);
                                        precise float _24347 = _24345 - _24346;
                                        uint _24348 = _24327 * 116u;
                                        uint _24349 = _24348 + 12u;
                                        uint _24350 = _24349 + _24343;
                                        uint _24359 = _24348 + 24u;
                                        uint _24360 = _24359 + _24343;
                                        uint _24368 = asuint(asfloat(heap_ByteAddressBuffer(_24334).Load<uint>((min(((_24360 < _24343) ? _24359 : _24360), 2147483584u) >> 2u) * 4 + 0)));
                                        uint _24369 = asuint(asfloat(heap_ByteAddressBuffer(_24334).Load<uint>((min(((_24350 < _24343) ? _24349 : _24350), 2147483584u) >> 2u) * 4 + 0))) << 5u;
                                        bool _24370 = int(0u) > int(_24368);
                                        uint _24519;
                                        uint _24520;
                                        uint _24521;
                                        uint _24522;
                                        uint _24523;
                                        if (_24370)
                                        {
                                            uint _24372 = min((_24369 >> 5u), TITLE_LIMIT);
                                            uint _24373 = min(_24372, NULL_SLOT);
                                            uint _24377 = min((min(_24372, 2097151u) << 2u), 2147483584u);
                                            uint _24384 = min(asuint(asfloat(view_shifts.Load<uint>((_24377 >> 2u) * 4 + 0))), 2147483584u) >> 2u;
                                            float2 _24391 = asfloat(uint2(heap_ByteAddressBuffer(NonUniformResourceIndex(_24373)).Load<uint>(_24384 * 4 + 0), heap_ByteAddressBuffer(NonUniformResourceIndex(_24373)).Load<uint>((_24384 + 1u) * 4 + 0)));
                                            uint _24398 = ((asuint(_24391.x) << 4u) & 2097136u) | 12u;
                                            uint _24400 = (_24328 << 2u) + _24398;
                                            uint _24405 = asuint(asfloat(view_shifts.Load<uint>((_24377 >> 2u) * 4 + 0)));
                                            uint _24406 = _24400 + _24405;
                                            uint _24414 = asuint(asfloat(heap_ByteAddressBuffer(NonUniformResourceIndex(_24373)).Load<uint>((min(((_24406 < _24405) ? _24400 : _24406), 2147483584u) >> 2u) * 4 + 0)));
                                            uint _24421 = asuint(asfloat(view_shifts.Load<uint>((_24377 >> 2u) * 4 + 0)));
                                            uint _24422 = 12u + (32752u & (_24414 >> 17u));
                                            uint _24423 = _24422 + _24421;
                                            uint _24427 = min(((_24423 < _24421) ? _24422 : _24423), 2147483584u) >> 2u;
                                            float2 _24434 = asfloat(uint2(heap_ByteAddressBuffer(NonUniformResourceIndex(_24373)).Load<uint>(_24427 * 4 + 0), heap_ByteAddressBuffer(NonUniformResourceIndex(_24373)).Load<uint>((_24427 + 1u) * 4 + 0)));
                                            uint _24447 = (_24398 + (asuint(_24391.y) << 2u)) + ((((asuint(_24434.x) << 2u) & 65536u) | (65535u & asuint(_24434.y))) << 1u);
                                            uint _24449 = _24447 + (254u & (_24414 << 1u));
                                            uint _24450 = 2147483644u & _24449;
                                            uint _24455 = asuint(asfloat(view_shifts.Load<uint>((_24377 >> 2u) * 4 + 0)));
                                            uint _24456 = _24450 + _24455;
                                            uint _24464 = asuint(asfloat(heap_ByteAddressBuffer(NonUniformResourceIndex(_24373)).Load<uint>((min(((_24456 < _24455) ? _24450 : _24456), 2147483584u) >> 2u) * 4 + 0)));
                                            uint _24471 = _24447 + (254u & (_24414 >> 6u));
                                            uint _24474 = 2147483644u & _24471;
                                            uint _24479 = asuint(asfloat(view_shifts.Load<uint>((_24377 >> 2u) * 4 + 0)));
                                            uint _24480 = _24474 + _24479;
                                            uint _24488 = asuint(asfloat(heap_ByteAddressBuffer(NonUniformResourceIndex(_24373)).Load<uint>((min(((_24480 < _24479) ? _24474 : _24480), 2147483584u) >> 2u) * 4 + 0)));
                                            uint _24495 = _24447 + (254u & (_24414 >> 13u));
                                            uint _24497 = 2147483644u & _24495;
                                            uint _24503 = asuint(asfloat(view_shifts.Load<uint>((_24377 >> 2u) * 4 + 0)));
                                            uint _24504 = _24497 + _24503;
                                            uint _24512 = asuint(asfloat(heap_ByteAddressBuffer(NonUniformResourceIndex(_24373)).Load<uint>((min(((_24504 < _24503) ? _24497 : _24504), 2147483584u) >> 2u) * 4 + 0)));
                                            uint _24514 = _24512 >> 16u;
                                            uint _24516 = 1u & (_24495 >> 1u);
                                            _24519 = _24516;
                                            _24520 = (1u == (1u & (_24449 >> 1u))) ? (_24464 >> 16u) : (65535u & _24464);
                                            _24521 = _24514;
                                            _24522 = (1u == _24516) ? _24514 : (65535u & _24512);
                                            _24523 = (1u == (1u & (_24471 >> 1u))) ? (_24488 >> 16u) : (65535u & _24488);
                                        }
                                        else
                                        {
                                            _24519 = _24369;
                                            _24520 = _24328;
                                            _24521 = _24368;
                                            _24522 = _20280;
                                            _24523 = _20281;
                                        }
                                        uint _24547;
                                        uint _24548;
                                        uint _24549;
                                        if (_24370)
                                        {
                                            _24547 = _24520;
                                            _24548 = _24522;
                                            _24549 = _24523;
                                        }
                                        else
                                        {
                                            uint _24527 = (2147483647u & _24521) + ((_24520 << 1u) + _24520);
                                            uint _24530 = min(min((_24519 >> 5u), TITLE_LIMIT), NULL_SLOT);
                                            _24547 = asuint(heap_Buffer_float4(NonUniformResourceIndex(_24530)).Load(min(_24527, 134217727u)).x);
                                            _24548 = asuint(heap_Buffer_float4(NonUniformResourceIndex(_24530)).Load(min((2u + _24527), 134217727u)).x);
                                            _24549 = asuint(heap_Buffer_float4(NonUniformResourceIndex(_24530)).Load(min((1u + _24527), 134217727u)).x);
                                        }
                                        uint _24554 = asuint(asfloat(table_lists.Load<uint>((_24144 >> 2u) * 4 + 0)));
                                        uint _24555 = min(_24554, NULL_SLOT);
                                        uint _24564 = asuint(asfloat(view_shifts.Load<uint>((min((min(_24554, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                                        uint _24566 = _24348 + 28u;
                                        uint _24567 = _24566 + _24564;
                                        uint _24571 = min(((_24567 < _24564) ? _24566 : _24567), 2147483584u) >> 2u;
                                        float2 _24578 = asfloat(uint2(heap_ByteAddressBuffer(_24555).Load<uint>(_24571 * 4 + 0), heap_ByteAddressBuffer(_24555).Load<uint>((_24571 + 1u) * 4 + 0)));
                                        uint _24580 = asuint(_24578.x);
                                        uint _24582 = asuint(_24578.y);
                                        uint _24588 = min(min(((_24326 << 5u) >> 5u), TITLE_LIMIT), NULL_SLOT);
                                        uint _24594 = asuint(heap_Buffer_float4(NonUniformResourceIndex(_24588)).Load(min((1u + ((_24547 + _24580) * _24582)), 134217727u)).x);
                                        uint _24597 = _24594 >> 9u;
                                        uint _24598 = _24594 >> 18u;
                                        float _24610 = exp2(float(int((_24594 >> 27u) - 24u)));
                                        precise float _24617 = _24610 * float(510u & _24594);
                                        precise float _24618 = _24610 * float(510u & _24597);
                                        precise float _24620 = _24610 * float(510u & _24598);
                                        precise float _24622 = _24617 * asfloat((1u == (1u & _24594)) ? 3212836864u : 1065353216u);
                                        precise float _24624 = asfloat((1u == (1u & _24597)) ? 3212836864u : 1065353216u) * _24618;
                                        precise float _24626 = asfloat((1u == (1u & _24598)) ? 3212836864u : 1065353216u) * _24620;
                                        precise float _24627 = _24347 * _24622;
                                        precise float _24628 = _24627 + 0.0f;
                                        precise float _24629 = _24347 * _24624;
                                        precise float _24630 = _24629 + 0.0f;
                                        precise float _24632 = _24347 * _24626;
                                        precise float _24633 = _24632 + 0.0f;
                                        uint _24637 = asuint(heap_Buffer_float4(NonUniformResourceIndex(_24588)).Load(min((1u + ((_24549 + _24580) * _24582)), 134217727u)).x);
                                        uint _24640 = _24637 >> 18u;
                                        uint _24641 = _24637 >> 9u;
                                        float _24653 = exp2(float(int((_24637 >> 27u) - 24u)));
                                        precise float _24660 = _24653 * float(510u & _24637);
                                        precise float _24661 = _24653 * float(510u & _24641);
                                        precise float _24662 = _24653 * float(510u & _24640);
                                        precise float _24665 = _24660 * asfloat((1u == (1u & _24637)) ? 3212836864u : 1065353216u);
                                        precise float _24667 = asfloat((1u == (1u & _24641)) ? 3212836864u : 1065353216u) * _24661;
                                        precise float _24669 = asfloat((1u == (1u & _24640)) ? 3212836864u : 1065353216u) * _24662;
                                        precise float _24670 = _24344 * _24665;
                                        precise float _24671 = _24670 + _24628;
                                        precise float _24672 = _24344 * _24667;
                                        precise float _24673 = _24672 + _24630;
                                        precise float _24674 = _24344 * _24669;
                                        precise float _24675 = _24674 + _24633;
                                        uint _24680 = asuint(heap_Buffer_float4(NonUniformResourceIndex(_24588)).Load(min((1u + ((_24548 + _24580) * _24582)), 134217727u)).x);
                                        uint _24682 = _24680 >> 9u;
                                        uint _24684 = _24680 >> 18u;
                                        float _24696 = exp2(float(int((_24680 >> 27u) - 24u)));
                                        precise float _24701 = _24696 * float(510u & _24682);
                                        precise float _24702 = _24696 * float(510u & _24680);
                                        precise float _24703 = _24696 * float(510u & _24684);
                                        precise float _24706 = asfloat((1u == (1u & _24682)) ? 3212836864u : 1065353216u) * _24701;
                                        precise float _24708 = _24702 * asfloat((1u == (1u & _24680)) ? 3212836864u : 1065353216u);
                                        precise float _24710 = asfloat((1u == (1u & _24684)) ? 3212836864u : 1065353216u) * _24703;
                                        precise float _24711 = _24346 * _24706;
                                        precise float _24712 = _24711 + _24673;
                                        precise float _24713 = _24346 * _24708;
                                        precise float _24714 = _24713 + _24671;
                                        precise float _24715 = _24346 * _24710;
                                        precise float _24716 = _24715 + _24675;
                                        precise float _24717 = 20.0f * _24712;
                                        precise float _24718 = 20.0f * _24714;
                                        precise float _24719 = 20.0f * _24716;
                                        precise float _24720 = _24717 * _24717;
                                        precise float _24721 = _24718 * _24718;
                                        precise float _24722 = _24721 + _24720;
                                        precise float _24723 = _24719 * _24719;
                                        precise float _24724 = _24723 + _24722;
                                        _35885 = asuint(clamp(sqrt(_24724), 0.0f, 1.0f));
                                    }
                                    _35886 = _35885;
                                }
                                else
                                {
                                    _35886 = 1065353216u;
                                }
                                _24728 = _35886;
                            }
                            else
                            {
                                _24728 = 0u;
                            }
                            bool _24730 = 3u == (23u & asuint(asfloat(heap_ByteAddressBuffer(_24150).Load<uint>((min(((_24186 < _24159) ? _24175 : _24186), 2147483584u) >> 2u) * 4 + 0))));
                            _35871 = _24134;
                            _35873 = _23852;
                            _35875 = _23853;
                            _35877 = 0u;
                            _35879 = _24730 ? 0u : _24728;
                            _35881 = uint(_24730);
                            _35883 = _24139;
                        }
                        else
                        {
                            _35871 = _24134;
                            _35873 = _23852;
                            _35875 = _23853;
                            _35877 = 1065353216u;
                            _35879 = 0u;
                            _35881 = 0u;
                            _35883 = _24139;
                        }
                        _35872 = _35871;
                        _35874 = _35873;
                        _35876 = _35875;
                        _35878 = _35877;
                        _35880 = _35879;
                        _35882 = _35881;
                        _35884 = _35883;
                        _36616 = true;
                    }
                    else
                    {
                        _35872 = _186;
                        _35874 = _186;
                        _35876 = _186;
                        _35878 = _186;
                        _35880 = _186;
                        _35882 = _186;
                        _35884 = _186;
                        _36616 = false;
                    }
                    _24736 = _35872;
                    _24737 = _35874;
                    _24738 = _35876;
                    _24739 = _35878;
                    _24740 = _35880;
                    _24741 = _35882;
                    _24742 = _35884;
                    _36595 = _36594;
                    _35525 = _36616;
                }
                else
                {
                    _24736 = 0u;
                    _24737 = 0u;
                    _24738 = 0u;
                    _24739 = 0u;
                    _24740 = 0u;
                    _24741 = 0u;
                    _24742 = _19887;
                    _36595 = _36591;
                    _35525 = true;
                }
                bool _36601;
                if (_35525)
                {
                    float _24743 = asfloat(_19927);
                    precise float _24744 = 0.15915493667125701904296875f * _24743;
                    bool _24745 = 0u != _24741;
                    precise float _24747 = (-0.0f) - trunc(_24744);
                    precise float _24748 = _24743 * 0.15915493667125701904296875f;
                    precise float _24749 = _24748 + _24747;
                    uint4 _24750 = WaveActiveBallot(_24745);
                    uint _24754 = uint(countbits(_24750.x) != 0u);
                    bool _24755 = _24754 != 0u;
                    precise float _24757 = _24749 - round(_24749);
                    float _24759 = (_24749 == 0.0f) ? _24749 : _24757;
                    precise float _24760 = _24759 * 6.283185482025146484375f;
                    float _24762 = abs(_24759);
                    precise float _24769 = 1.0f / ((_24762 == 0.25f) ? 0.0f : cos(_24760));
                    precise float _24770 = ((_24762 == 0.5f) ? 0.0f : sin(_24760)) * _24769;
                    float _24771 = asfloat(_24736);
                    precise float _24772 = _24771 * _24770;
                    uint _24773 = asuint(_24772);
                    uint _24810;
                    if (!(asfloat(_24740) > ((((1028443341u | _24773) & 2147483647u) == 0u) ? asfloat(1028443341u & _24773) : max(0.0500000007450580596923828125f, _24772))))
                    {
                        uint _24788 = asuint(asfloat(table_lists.Load<uint>((_166 >> 2u) * 4 + 0)));
                        bool _24790 = (_24788 >> 31u) != 0u;
                        uint _24794 = min((_24790 ? HEAP_VIEW_SLOT : _24788), NULL_SLOT);
                        bool _24806 = asuint(asfloat(uint2(_186, heap_ByteAddressBuffer(_24794).Load<uint>(((min(((_24790 ? (_24788 << 4u) : 0u) + 208u), 2147483584u) >> 2u) + 1u) * 4 + 0))).y) != 0u;
                        _24810 = ((_24754 == 0u) ? ((0u != _17819) || _24806) : _24806) ? 4294967295u : 0u;
                    }
                    else
                    {
                        _24810 = 4294967295u;
                    }
                    uint _24813 = (WaveGetLaneIndex() & 3u) << 1u;
                    uint _24816 = WaveGetLaneIndex() & 4294967292u;
                    uint _24818 = WaveReadLaneAt(_361, _24816 | ((177u >> _24813) & 3u));
                    uint4 _24819 = WaveActiveBallot(true);
                    uint _24825 = WaveReadLaneAt(_361, _24816 | ((27u >> _24813) & 3u));
                    uint _24826 = WaveReadLaneAt(_24739, firstbitlow(_24819.x));
                    uint _24830 = WaveReadLaneAt(_361, _24816 | ((78u >> _24813) & 3u));
                    float _24832 = asfloat(_24739);
                    bool _24834 = 4294967295u == _24810;
                    uint4 _24836 = WaveActiveBallot(!(asfloat(_24826) == _24832));
                    uint _24841 = uint(_24834);
                    bool _24842 = ((countbits(_24836.x) != 0u) ? 0u : 1u) != 0u;
                    uint _32075;
                    uint _32076;
                    bool _35543;
                    bool _36600;
                    if (_223 ? (_24755 || _24842) : (_24755 || (_24834 ? _24842 : true)))
                    {
                        _32075 = _24841;
                        _32076 = _24739;
                        _36600 = _36595;
                        _35543 = true;
                    }
                    else
                    {
                        float _24855 = float(_17461);
                        float _24856 = float(_17460);
                        precise float _24857 = 0.5f + _24855;
                        float4 _24858 = heap_Texture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((_17824 >> 2u) * 4 + 0))), NULL_SLOT)).Load(int3(uint2(_17460, _17461), 0u));
                        uint _24867 = asuint(asfloat(table_lists.Load<uint>((_137 >> 2u) * 4 + 0)));
                        uint _24868 = min(_24867, NULL_SLOT);
                        uint _24877 = asuint(asfloat(view_shifts.Load<uint>((min((min(_24867, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                        uint _24890 = asuint(asfloat(table_lists.Load<uint>((_17860 >> 2u) * 4 + 0)));
                        uint _24891 = min(_24890, NULL_SLOT);
                        uint _24900 = asuint(asfloat(view_shifts.Load<uint>((min((min(_24890, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                        uint _24917 = 40u + _24877;
                        float _24924 = asfloat(heap_ByteAddressBuffer(_24868).Load<uint>((min(((_24917 < _24877) ? 40u : _24917), 2147483584u) >> 2u) * 4 + 0));
                        uint _24925 = 44u + _24877;
                        float _24932 = asfloat(heap_ByteAddressBuffer(_24868).Load<uint>((min(((_24925 < _24877) ? 44u : _24925), 2147483584u) >> 2u) * 4 + 0));
                        uint _24933 = 48u + _24877;
                        float _24940 = asfloat(heap_ByteAddressBuffer(_24868).Load<uint>((min(((_24933 < _24877) ? 48u : _24933), 2147483584u) >> 2u) * 4 + 0));
                        uint _24944 = 68u + _24877;
                        float _24951 = asfloat(heap_ByteAddressBuffer(_24868).Load<uint>((min(((_24944 < _24877) ? 68u : _24944), 2147483584u) >> 2u) * 4 + 0));
                        uint _24952 = 72u + _24877;
                        uint _24960 = 76u + _24877;
                        float _24967 = asfloat(heap_ByteAddressBuffer(_24868).Load<uint>((min(((_24960 < _24877) ? 76u : _24960), 2147483584u) >> 2u) * 4 + 0));
                        uint _24968 = 80u + _24877;
                        float _24975 = asfloat(heap_ByteAddressBuffer(_24868).Load<uint>((min(((_24968 < _24877) ? 80u : _24968), 2147483584u) >> 2u) * 4 + 0));
                        uint _24979 = asuint(heap_Texture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((_287 >> 2u) * 4 + 0))), NULL_SLOT)).Load(int3(uint2(_17460, _17461), 0u)).y);
                        float4 _24980 = heap_Texture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((_17879 >> 2u) * 4 + 0))), NULL_SLOT)).Load(int3(uint2(_17460, _17461), 0u));
                        float _24982 = _24980.x;
                        uint _24983 = asuint(_24982);
                        uint _24986 = 8u + _24877;
                        uint _24994 = 12u + _24877;
                        uint _25002 = 16u + _24877;
                        uint _25010 = 20u + _24877;
                        uint _25018 = 24u + _24877;
                        uint _25026 = 28u + _24877;
                        uint _25034 = 32u + _24877;
                        uint _25042 = 36u + _24877;
                        precise float _25050 = asfloat(heap_ByteAddressBuffer(_24868).Load<uint>((min(((_24994 < _24877) ? 12u : _24994), 2147483584u) >> 2u) * 4 + 0)) + 1.0f;
                        uint _25051 = 308u + _24900;
                        float _25058 = asfloat(heap_ByteAddressBuffer(_24891).Load<uint>((min(((_25051 < _24900) ? 308u : _25051), 2147483584u) >> 2u) * 4 + 0));
                        precise float _25059 = 255.0f * _24858.y;
                        precise float _25060 = 255.0f * _24858.z;
                        precise float _25061 = 255.0f * _24858.w;
                        uint _25065 = (uint(_25060) << 8u) | uint(_25059);
                        precise float _25073 = _25050 - heap_Texture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((_273 >> 2u) * 4 + 0))), NULL_SLOT)).Load(int3(uint2(_17460, _17461), 0u)).x;
                        uint _25074 = 7u & _24979;
                        precise float _25076 = 0.00024420025874860584735870361328125f * float(4095u & _25065);
                        precise float _25077 = 1.0f / _25073;
                        precise float _25079 = 0.00024420025874860584735870361328125f * float((((uint(_25061) << 16u) | _25065) >> 12u) & 4095u);
                        precise float _25080 = _25076 * 2.0f;
                        precise float _25081 = _25080 + (-1.0f);
                        precise float _25082 = _25079 * 2.0f;
                        precise float _25083 = _25082 + (-1.0f);
                        precise float _25085 = 1.0f - abs(_25081);
                        precise float _25086 = 0.5f + _24856;
                        precise float _25087 = asfloat(heap_ByteAddressBuffer(_24868).Load<uint>((min(((_24986 < _24877) ? 8u : _24986), 2147483584u) >> 2u) * 4 + 0)) * _25077;
                        precise float _25090 = _25085 - abs(_25083);
                        precise float _25091 = _24967 * _25086;
                        precise float _25092 = (-0.0f) - _25090;
                        float _25098 = clamp(((asuint(_25092) & 2147483647u) == 0u) ? _25092 : max(_25092, _25092), 0.0f, 1.0f);
                        precise float _25099 = _25091 * 2.0f;
                        precise float _25100 = _25099 + (-1.0f);
                        precise float _25101 = _24982 * 2.0f;
                        precise float _25102 = _25101 + (-1.0f);
                        bool _25103 = _24842 ? false : (0.0f <= _25083);
                        precise float _25108 = (-0.0f) - _25098;
                        precise float _25112 = abs(_25102) * _25102;
                        precise float _25113 = _25083 + ((_223 ? (_24755 ? false : _25103) : (_24755 ? false : (_24834 && _25103))) ? _25108 : _25098);
                        bool _25114 = _24842 ? false : (0.0f <= _25081);
                        precise float _25120 = _24975 * _24857;
                        precise float _25122 = _25081 + ((_223 ? (_24755 ? false : _25114) : (_24755 ? false : (_24834 && _25114))) ? _25108 : _25098);
                        precise float _25123 = _25113 * _25113;
                        precise float _25126 = _25120 * (-2.0f);
                        precise float _25127 = _25126 + 1.0f;
                        precise float _25129 = _25122 * _25122;
                        precise float _25130 = _25129 + _25123;
                        bool _25131 = 1u == (3u & _24979);
                        precise float _25133 = asfloat(heap_ByteAddressBuffer(_24868).Load<uint>((min(((_25010 < _24877) ? 20u : _25010), 2147483584u) >> 2u) * 4 + 0)) * _25127;
                        precise float _25134 = asfloat(heap_ByteAddressBuffer(_24868).Load<uint>((min(((_25034 < _24877) ? 32u : _25034), 2147483584u) >> 2u) * 4 + 0)) * _25127;
                        precise float _25135 = _24932 * _25127;
                        precise float _25136 = _25090 * _25090;
                        precise float _25137 = _25136 + _25130;
                        precise float _25138 = asfloat(heap_ByteAddressBuffer(_24868).Load<uint>((min(((_25002 < _24877) ? 16u : _25002), 2147483584u) >> 2u) * 4 + 0)) * _25100;
                        precise float _25139 = _25138 + _25133;
                        precise float _25140 = _24924 * _25100;
                        precise float _25141 = _25140 + _25135;
                        float _25142 = rsqrt(_25137);
                        precise float _25143 = asfloat(heap_ByteAddressBuffer(_24868).Load<uint>((min(((_25026 < _24877) ? 28u : _25026), 2147483584u) >> 2u) * 4 + 0)) * _25100;
                        precise float _25144 = _25143 + _25134;
                        precise float _25145 = _25058 * 0.5f;
                        uint _25146 = asuint(_25145);
                        bool _25149 = _24842 ? false : ((2u == _25074) || (_25131 || (1u == (1u & (_24979 >> 6u)))));
                        precise float _25154 = (-0.0f) - _25087;
                        float _25155 = (_223 ? (_24755 ? false : _25149) : (_24755 ? false : (_24834 && _25149))) ? _25154 : _25087;
                        precise float _25157 = asfloat(heap_ByteAddressBuffer(_24868).Load<uint>((min(((_25018 < _24877) ? 24u : _25018), 2147483584u) >> 2u) * 4 + 0)) + _25139;
                        precise float _25158 = _24940 + _25141;
                        precise float _25159 = asfloat(heap_ByteAddressBuffer(_24868).Load<uint>((min(((_25042 < _24877) ? 36u : _25042), 2147483584u) >> 2u) * 4 + 0)) + _25144;
                        precise float _25160 = 5.75904178619384765625f * _25145;
                        float _25162 = abs(_25155);
                        precise float _25163 = _25162 * _17455;
                        precise float _25164 = _25162 * _25158;
                        precise float _25165 = _25164 + 0.0f;
                        precise float _25166 = _25112 * _25160;
                        uint _25167 = asuint(_25166);
                        precise float _25169 = _25162 * _25159;
                        precise float _25170 = _25169 + 0.0f;
                        precise float _25171 = _25162 * _25157;
                        precise float _25172 = _25171 + 0.0f;
                        precise float _25173 = _25163 + _25163;
                        precise float _25175 = _25090 * _25142;
                        uint _25176 = asuint(_25175);
                        precise float _25177 = _25113 * _25142;
                        uint _25178 = asuint(_25177);
                        precise float _25179 = _25122 * _25142;
                        uint _25180 = asuint(_25179);
                        bool _25181 = !(0.0f > _25155);
                        bool _25183 = _223 ? _25181 : (_24834 && _25181);
                        precise float _25184 = _25177 * _25159;
                        precise float _25187 = _25058 * (-0.5f);
                        uint _25189 = _25183 ? asuint(_25187) : _24742;
                        precise float _25190 = (-0.0f) - _25157;
                        precise float _25192 = (-0.0f) - asfloat(_25183 ? asuint(_25184) : 0u);
                        precise float _25193 = _25179 * _25190;
                        precise float _25194 = _25193 + _25192;
                        precise float _25197 = (-0.0f) - _25175;
                        precise float _25199 = _25158 * _25197;
                        precise float _25200 = _25199 + asfloat(_25183 ? asuint(_25194) : 0u);
                        precise float _25204 = _25166 * asfloat(_25183 ? asuint(_25200) : 0u);
                        uint _25206 = _25183 ? asuint(_25204) : 0u;
                        float _25207 = abs(_25166);
                        uint _25210 = asuint(_25207) | _25146;
                        float _25217 = asfloat(_25206);
                        float _25218 = asfloat(_25189);
                        float _25219 = min(_25217, _25218);
                        precise float _25236 = 0.5f * asfloat(_25183 ? asuint(((_25210 & 2147483647u) == 0u) ? asfloat(_25210) : min(_25207, _25145)) : _25167);
                        precise float _25242 = 1.5f * abs(asfloat(_25183 ? asuint(((((_25206 & 2147483647u) > 2139095040u) || ((_25189 & 2147483647u) > 2139095040u)) || ((_25146 & 2147483647u) > 2139095040u)) ? min(_25219, _25145) : max(_25219, min(max(_25217, _25218), _25145))) : _25146));
                        precise float _25243 = _25242 + asfloat(_25183 ? asuint(_25236) : _25167);
                        uint _25250 = asuint(asfloat(table_lists.Load<uint>((_18192 >> 2u) * 4 + 0)));
                        uint _25251 = min(_25250, NULL_SLOT);
                        uint _25260 = asuint(asfloat(view_shifts.Load<uint>((min((min(_25250, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                        uint _25265 = asuint(asfloat(table_lists.Load<uint>((_17891 >> 2u) * 4 + 0)));
                        bool _25267 = (_25265 >> 31u) != 0u;
                        uint _25270 = _25267 ? (_25265 << 4u) : 0u;
                        uint _25271 = min((_25267 ? HEAP_VIEW_SLOT : _25265), NULL_SLOT);
                        uint _25275 = min((_25270 + 528u), 2147483584u) >> 2u;
                        float4 _25288 = asfloat(uint4(heap_ByteAddressBuffer(_25271).Load<uint>(_25275 * 4 + 0), heap_ByteAddressBuffer(_25271).Load<uint>((_25275 + 1u) * 4 + 0), heap_ByteAddressBuffer(_25271).Load<uint>((_25275 + 2u) * 4 + 0), heap_ByteAddressBuffer(_25271).Load<uint>((_25275 + 3u) * 4 + 0)));
                        uint _25295 = min((_25270 + 544u), 2147483584u) >> 2u;
                        float4 _25308 = asfloat(uint4(heap_ByteAddressBuffer(_25271).Load<uint>(_25295 * 4 + 0), heap_ByteAddressBuffer(_25271).Load<uint>((_25295 + 1u) * 4 + 0), heap_ByteAddressBuffer(_25271).Load<uint>((_25295 + 2u) * 4 + 0), heap_ByteAddressBuffer(_25271).Load<uint>((_25295 + 3u) * 4 + 0)));
                        precise float _25313 = _18264 * _25172;
                        precise float _25314 = _18265 * _25170;
                        precise float _25315 = _25314 + _25313;
                        precise float _25316 = _18266 * _25165;
                        precise float _25317 = _25316 + _25315;
                        precise float _25318 = _18267 + _25317;
                        uint _25319 = 580u + _25260;
                        uint _25327 = 584u + _25260;
                        precise float _25335 = _25288.x * _25172;
                        precise float _25336 = _25308.x * _25172;
                        precise float _25337 = _25288.y * _25170;
                        precise float _25338 = _25337 + _25335;
                        precise float _25339 = _25308.y * _25170;
                        precise float _25340 = _25339 + _25336;
                        precise float _25341 = _25288.z * _25165;
                        precise float _25342 = _25341 + _25338;
                        precise float _25343 = _25308.z * _25165;
                        precise float _25344 = _25343 + _25340;
                        precise float _25345 = _25288.w + _25342;
                        precise float _25346 = _25308.w + _25344;
                        precise float _25347 = _25345 * 2.0f;
                        precise float _25348 = _25347 + (-1.0f);
                        precise float _25350 = _25346 * 2.0f;
                        precise float _25351 = _25350 + (-1.0f);
                        uint _25357 = 2147483647u & asuint(_25348);
                        uint _25358 = 2147483647u & asuint(_25351);
                        bool _25360 = (!(abs(_25348) > 1.0f)) ? (!(!(abs(_25351) > 1.0f))) : true;
                        uint _25398;
                        uint _25399;
                        uint _25400;
                        uint _25401;
                        if (_223 ? _25360 : (_24834 ? _25360 : true))
                        {
                            _25398 = 1065353216u;
                            _25399 = 0u;
                            _25400 = 0u;
                            _25401 = 0u;
                        }
                        else
                        {
                            float4 _25377 = heap_Texture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((min((((_161 + 1248u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0))), NULL_SLOT)).SampleLevel(_62, float2(_25345, _25346), 1.0f);
                            precise float _25394 = (-0.89999997615814208984375f) + ((((_25357 | _25358) & 2147483647u) == 0u) ? asfloat(_25357 & _25358) : max(asfloat(_25357), asfloat(_25358)));
                            precise float _25395 = 10.0f * _25394;
                            _25398 = asuint(clamp(_25395, 0.0f, 1.0f));
                            _25399 = asuint(_25377.x);
                            _25400 = asuint(_25377.y);
                            _25401 = asuint(_25377.z);
                        }
                        precise float _25412 = (-0.0f) - asfloat(_25399);
                        precise float _25413 = _25318 * asfloat(_25400);
                        precise float _25414 = _25413 + _25412;
                        bool _25416 = _24842 ? false : (1u == (1u & (_24979 >> 3u)));
                        uint _25421 = (_223 ? (_24755 ? false : _25416) : (_24755 ? false : (_24834 && _25416))) ? 1065353216u : 0u;
                        float _25425 = ((asuint(_25414) & 2147483647u) == 0u) ? 0.0f : max(0.0f, _25414);
                        uint _25429 = _25401 | asuint(_25425);
                        precise float _25434 = (-1.44269502162933349609375f) * (((_25429 & 2147483647u) == 0u) ? asfloat(_25429) : min(asfloat(_25401), _25425));
                        float4 _25435 = heap_Texture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((_18359 >> 2u) * 4 + 0))), NULL_SLOT)).Load(int3(uint2(_17460, _17461), 0u));
                        float _25437 = _25435.x;
                        uint _25438 = asuint(_25437);
                        precise float _25440 = asfloat(heap_ByteAddressBuffer(_25251).Load<uint>((min(((_25327 < _25260) ? 584u : _25327), 2147483584u) >> 2u) * 4 + 0)) + exp2(_25434);
                        float _25441 = clamp(_25440, 0.0f, 1.0f);
                        precise float _25442 = asfloat(heap_ByteAddressBuffer(_25251).Load<uint>((min(((_25319 < _25260) ? 580u : _25319), 2147483584u) >> 2u) * 4 + 0)) - _25441;
                        uint _25447 = asuint(asfloat(table_lists.Load<uint>((_166 >> 2u) * 4 + 0)));
                        bool _25449 = (_25447 >> 31u) != 0u;
                        uint _25453 = min((_25449 ? HEAP_VIEW_SLOT : _25447), NULL_SLOT);
                        uint _25457 = min(((_25449 ? (_25447 << 4u) : 0u) + 176u), 2147483584u) >> 2u;
                        float4 _25465 = asfloat(uint4(_186, _186, heap_ByteAddressBuffer(_25453).Load<uint>((_25457 + 2u) * 4 + 0), heap_ByteAddressBuffer(_25453).Load<uint>((_25457 + 3u) * 4 + 0)));
                        float _25467 = _25465.w;
                        precise float _25469 = asfloat(_25398) * _25442;
                        precise float _25470 = _25469 + _25441;
                        float _25478 = (((_25421 | _25438) & 2147483647u) == 0u) ? asfloat(_25421 & _25438) : max(asfloat(_25421), _25437);
                        precise float _25479 = _25465.z - _25467;
                        bool _25480 = 0.0f < _25478;
                        precise float _25481 = _25470 * _25479;
                        precise float _25482 = _25481 + _25467;
                        bool _25484 = !_25480;
                        uint _25519;
                        if (_223 ? _25484 : (_24834 ? _25484 : true))
                        {
                            _25519 = asuint(_25482);
                        }
                        else
                        {
                            uint _25491 = asuint(asfloat(table_lists.Load<uint>((_166 >> 2u) * 4 + 0)));
                            bool _25493 = (_25491 >> 31u) != 0u;
                            uint _25497 = min((_25493 ? HEAP_VIEW_SLOT : _25491), NULL_SLOT);
                            uint _25501 = min(((_25493 ? (_25491 << 4u) : 0u) + 192u), 2147483584u) >> 2u;
                            float4 _25509 = asfloat(uint4(_186, _186, heap_ByteAddressBuffer(_25497).Load<uint>((_25501 + 2u) * 4 + 0), heap_ByteAddressBuffer(_25497).Load<uint>((_25501 + 3u) * 4 + 0)));
                            float _25511 = _25509.w;
                            precise float _25512 = _25509.z - _25511;
                            precise float _25513 = _25470 * _25512;
                            precise float _25514 = _25513 + _25511;
                            precise float _25515 = _25514 - _25482;
                            precise float _25516 = _25478 * _25515;
                            precise float _25517 = _25516 + _25482;
                            _25519 = asuint(_25517);
                        }
                        float _25530 = asfloat(_25519);
                        precise float _25531 = (-0.0f) - _25530;
                        precise float _25532 = _25531 * _25530;
                        precise float _25533 = _25532 + 1.0f;
                        uint _25540 = asuint(heap_Buffer_float4(min(asuint(asfloat(table_lists.Load<uint>((_18480 >> 2u) * 4 + 0))), NULL_SLOT)).Load(min((((16256u & (_17461 << 7u)) | (127u & _17460)) | _18496), 134217727u)).x);
                        float _25549 = sqrt(_25533);
                        precise float _25550 = 0.5f + float(_25540 & 255u);
                        precise float _25551 = 0.5f + float((_25540 >> 8u) & 255u);
                        precise float _25552 = 0.00390625f * _25550;
                        precise float _25553 = 0.00390625f * _25551;
                        precise float _25554 = 0.5f + float((_25540 >> 16u) & 255u);
                        uint _25555 = asuint(_25554);
                        precise float _25556 = _25552 * 2.0f;
                        precise float _25557 = _25556 + (-1.0f);
                        uint _25558 = asuint(_25557);
                        precise float _25559 = _25553 * 2.0f;
                        precise float _25560 = _25559 + (-1.0f);
                        precise float _25562 = 0.00390625f * _25554;
                        bool _25565 = abs(_25557) > abs(_25560);
                        bool _25567 = _223 ? _25565 : (_24834 && _25565);
                        precise float _25568 = 1.0f / _25557;
                        precise float _25572 = _25560 * asfloat(_25567 ? asuint(_25568) : _25555);
                        uint _25574 = _25567 ? asuint(_25572) : asuint(_25560);
                        float _25575 = asfloat(_25574);
                        precise float _25576 = 0.785398185253143310546875f * _25575;
                        bool _25579 = !_25565;
                        bool _25581 = _223 ? _25579 : (_24834 && _25579);
                        precise float _25582 = 1.0f / _25575;
                        precise float _25586 = _25557 * asfloat(_25581 ? asuint(_25582) : _25357);
                        precise float _25590 = asfloat(_25581 ? asuint(_25586) : _25558) * (-0.785398185253143310546875f);
                        precise float _25591 = _25590 + 1.57079637050628662109375f;
                        float _25619 = asfloat(_25581 ? asuint(_25591) : (_25567 ? asuint(_25576) : _25555));
                        precise float _25620 = 0.15915493667125701904296875f * _25619;
                        precise float _25621 = 255.0f * _24980.w;
                        precise float _25622 = 255.0f * _24980.z;
                        precise float _25626 = (-0.0f) - trunc(_25620);
                        precise float _25627 = _25619 * 0.15915493667125701904296875f;
                        precise float _25628 = _25627 + _25626;
                        precise float _25630 = _25628 - round(_25628);
                        float _25632 = (_25628 == 0.0f) ? _25628 : _25630;
                        precise float _25633 = _25632 * 6.283185482025146484375f;
                        float _25635 = abs(_25632);
                        float4 _25645 = heap_Texture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((_18581 >> 2u) * 4 + 0))), NULL_SLOT)).Load(int3(uint2(_17460, _17461), 0u));
                        float _25651 = _25645.w;
                        uint _25652 = asuint(_25651);
                        uint _25660 = asuint(asfloat(table_lists.Load<uint>((_18630 >> 2u) * 4 + 0)));
                        bool _25662 = (_25660 >> 31u) != 0u;
                        uint _25665 = _25662 ? (_25660 << 4u) : 0u;
                        uint _25666 = min((_25662 ? HEAP_VIEW_SLOT : _25660), NULL_SLOT);
                        uint _25670 = min((_25665 + 208u), 2147483584u) >> 2u;
                        float3 _25680 = asfloat(uint3(heap_ByteAddressBuffer(_25666).Load<uint>(_25670 * 4 + 0), heap_ByteAddressBuffer(_25666).Load<uint>((_25670 + 1u) * 4 + 0), heap_ByteAddressBuffer(_25666).Load<uint>((_25670 + 2u) * 4 + 0)));
                        uint _25686 = min((_25665 + 224u), 2147483584u) >> 2u;
                        float3 _25696 = asfloat(uint3(heap_ByteAddressBuffer(_25666).Load<uint>(_25686 * 4 + 0), heap_ByteAddressBuffer(_25666).Load<uint>((_25686 + 1u) * 4 + 0), heap_ByteAddressBuffer(_25666).Load<uint>((_25686 + 2u) * 4 + 0)));
                        float _25700 = asfloat(_25581 ? _25574 : _25558);
                        precise float _25701 = _25700 * ((_25635 == 0.5f) ? 0.0f : sin(_25633));
                        precise float _25702 = _25700 * ((_25635 == 0.25f) ? 0.0f : cos(_25633));
                        precise float _25703 = _25549 * _25701;
                        precise float _25704 = _25549 * _25702;
                        precise float _25705 = _25703 * _25703;
                        precise float _25706 = _25704 * _25704;
                        precise float _25707 = _25706 + _25705;
                        precise float _25708 = _25696.x * _25703;
                        precise float _25709 = 1.0f - _25707;
                        precise float _25710 = _25680.x * _25704;
                        precise float _25711 = _25710 + _25708;
                        float _25712 = sqrt(_25709);
                        precise float _25713 = _25696.y * _25703;
                        precise float _25714 = _25696.z * _25703;
                        precise float _25715 = _25680.y * _25704;
                        precise float _25716 = _25715 + _25713;
                        precise float _25717 = _25680.z * _25704;
                        precise float _25718 = _25717 + _25714;
                        precise float _25719 = _18694 * _25712;
                        precise float _25720 = _25719 + _25711;
                        uint _25721 = asuint(_25720);
                        precise float _25722 = _25712 * _18698;
                        precise float _25723 = _25722 + _25716;
                        uint _25724 = asuint(_25723);
                        precise float _25725 = 255.0f * heap_Texture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((_18557 >> 2u) * 4 + 0))), NULL_SLOT)).Load(int3(uint2(_17460, _17461), 0u)).w;
                        precise float _25728 = _18705 * _25712;
                        precise float _25729 = _25728 + _25718;
                        uint _25730 = asuint(_25729);
                        uint _25733 = 31u & uint(_25725);
                        bool _25734 = 0u != _25733;
                        bool _25735 = !_25734;
                        uint _25918;
                        if (_223 ? _25735 : (_24834 ? _25735 : true))
                        {
                            _25918 = 0u;
                        }
                        else
                        {
                            bool _25738 = 1u != _25733;
                            bool _25739 = !_25738;
                            uint _35870;
                            if (_223 ? _25739 : (_24834 ? _25739 : true))
                            {
                                _35870 = 1u;
                            }
                            else
                            {
                                bool _25742 = 2u != _25733;
                                bool _25743 = !_25742;
                                uint _35869;
                                if (_223 ? _25743 : (_24834 ? _25743 : true))
                                {
                                    _35869 = 4u;
                                }
                                else
                                {
                                    bool _25746 = 3u != _25733;
                                    bool _25747 = !_25746;
                                    uint _35868;
                                    if (_223 ? _25747 : (_24834 ? _25747 : true))
                                    {
                                        _35868 = 2u;
                                    }
                                    else
                                    {
                                        bool _25750 = 4u != _25733;
                                        bool _25751 = !_25750;
                                        uint _35867;
                                        if (_223 ? _25751 : (_24834 ? _25751 : true))
                                        {
                                            _35867 = 64u;
                                        }
                                        else
                                        {
                                            bool _25754 = 5u != _25733;
                                            bool _25755 = !_25754;
                                            uint _35866;
                                            if (_223 ? _25755 : (_24834 ? _25755 : true))
                                            {
                                                _35866 = 16u;
                                            }
                                            else
                                            {
                                                bool _25758 = 6u != _25733;
                                                bool _25759 = !_25758;
                                                uint _35865;
                                                if (_223 ? _25759 : (_24834 ? _25759 : true))
                                                {
                                                    _35865 = 128u;
                                                }
                                                else
                                                {
                                                    bool _25762 = 7u != _25733;
                                                    bool _25763 = !_25762;
                                                    uint _35864;
                                                    if (_223 ? _25763 : (_24834 ? _25763 : true))
                                                    {
                                                        _35864 = 8u;
                                                    }
                                                    else
                                                    {
                                                        bool _25766 = 8u != _25733;
                                                        bool _25767 = !_25766;
                                                        uint _35863;
                                                        if (_223 ? _25767 : (_24834 ? _25767 : true))
                                                        {
                                                            _35863 = 4096u;
                                                        }
                                                        else
                                                        {
                                                            bool _25770 = 9u != _25733;
                                                            bool _25771 = !_25770;
                                                            uint _35862;
                                                            if (_223 ? _25771 : (_24834 ? _25771 : true))
                                                            {
                                                                _35862 = 512u;
                                                            }
                                                            else
                                                            {
                                                                bool _25774 = 10u != _25733;
                                                                bool _25775 = !_25774;
                                                                uint _35861;
                                                                if (_223 ? _25775 : (_24834 ? _25775 : true))
                                                                {
                                                                    _35861 = 16384u;
                                                                }
                                                                else
                                                                {
                                                                    bool _25778 = 11u != _25733;
                                                                    bool _25779 = !_25778;
                                                                    uint _35860;
                                                                    if (_223 ? _25779 : (_24834 ? _25779 : true))
                                                                    {
                                                                        _35860 = 32768u;
                                                                    }
                                                                    else
                                                                    {
                                                                        bool _25782 = 12u != _25733;
                                                                        bool _25783 = !_25782;
                                                                        uint _35859;
                                                                        if (_223 ? _25783 : (_24834 ? _25783 : true))
                                                                        {
                                                                            _35859 = 98304u;
                                                                        }
                                                                        else
                                                                        {
                                                                            bool _25786 = 28u != _25733;
                                                                            bool _25787 = !_25786;
                                                                            uint _35858;
                                                                            if (_223 ? _25787 : (_24834 ? _25787 : true))
                                                                            {
                                                                                _35858 = 262144u;
                                                                            }
                                                                            else
                                                                            {
                                                                                bool _25790 = 29u != _25733;
                                                                                bool _25791 = !_25790;
                                                                                uint _35857;
                                                                                if (_223 ? _25791 : (_24834 ? _25791 : true))
                                                                                {
                                                                                    _35857 = 8224u;
                                                                                }
                                                                                else
                                                                                {
                                                                                    bool _25794 = 13u != _25733;
                                                                                    bool _25795 = !_25794;
                                                                                    uint _35856;
                                                                                    if (_223 ? _25795 : (_24834 ? _25795 : true))
                                                                                    {
                                                                                        _35856 = 5u;
                                                                                    }
                                                                                    else
                                                                                    {
                                                                                        bool _25798 = 14u != _25733;
                                                                                        bool _25799 = !_25798;
                                                                                        uint _35855;
                                                                                        if (_223 ? _25799 : (_24834 ? _25799 : true))
                                                                                        {
                                                                                            _35855 = 32769u;
                                                                                        }
                                                                                        else
                                                                                        {
                                                                                            bool _25802 = 15u != _25733;
                                                                                            bool _25803 = !_25802;
                                                                                            uint _35854;
                                                                                            if (_223 ? _25803 : (_24834 ? _25803 : true))
                                                                                            {
                                                                                                _35854 = 98305u;
                                                                                            }
                                                                                            else
                                                                                            {
                                                                                                bool _25806 = 16u != _25733;
                                                                                                bool _25807 = !_25806;
                                                                                                uint _35853;
                                                                                                if (_223 ? _25807 : (_24834 ? _25807 : true))
                                                                                                {
                                                                                                    _35853 = 3u;
                                                                                                }
                                                                                                else
                                                                                                {
                                                                                                    bool _25810 = 17u != _25733;
                                                                                                    bool _25811 = !_25810;
                                                                                                    uint _35852;
                                                                                                    if (_223 ? _25811 : (_24834 ? _25811 : true))
                                                                                                    {
                                                                                                        _35852 = 4097u;
                                                                                                    }
                                                                                                    else
                                                                                                    {
                                                                                                        bool _25814 = 18u != _25733;
                                                                                                        bool _25815 = !_25814;
                                                                                                        uint _35851;
                                                                                                        if (_223 ? _25815 : (_24834 ? _25815 : true))
                                                                                                        {
                                                                                                            _35851 = 12u;
                                                                                                        }
                                                                                                        else
                                                                                                        {
                                                                                                            bool _25818 = 19u != _25733;
                                                                                                            bool _25819 = !_25818;
                                                                                                            uint _35850;
                                                                                                            if (_223 ? _25819 : (_24834 ? _25819 : true))
                                                                                                            {
                                                                                                                _35850 = 44u;
                                                                                                            }
                                                                                                            else
                                                                                                            {
                                                                                                                bool _25822 = 20u != _25733;
                                                                                                                bool _25823 = !_25822;
                                                                                                                uint _35849;
                                                                                                                if (_223 ? _25823 : (_24834 ? _25823 : true))
                                                                                                                {
                                                                                                                    _35849 = 10u;
                                                                                                                }
                                                                                                                else
                                                                                                                {
                                                                                                                    bool _25826 = 21u != _25733;
                                                                                                                    bool _25827 = !_25826;
                                                                                                                    uint _35848;
                                                                                                                    if (_223 ? _25827 : (_24834 ? _25827 : true))
                                                                                                                    {
                                                                                                                        _35848 = 1058u;
                                                                                                                    }
                                                                                                                    else
                                                                                                                    {
                                                                                                                        bool _25830 = 22u != _25733;
                                                                                                                        bool _25831 = !_25830;
                                                                                                                        uint _35847;
                                                                                                                        if (_223 ? _25831 : (_24834 ? _25831 : true))
                                                                                                                        {
                                                                                                                            _35847 = 1570u;
                                                                                                                        }
                                                                                                                        else
                                                                                                                        {
                                                                                                                            bool _25834 = 23u != _25733;
                                                                                                                            bool _25835 = !_25834;
                                                                                                                            uint _35846;
                                                                                                                            if (_223 ? _25835 : (_24834 ? _25835 : true))
                                                                                                                            {
                                                                                                                                _35846 = 576u;
                                                                                                                            }
                                                                                                                            else
                                                                                                                            {
                                                                                                                                bool _25838 = 24u != _25733;
                                                                                                                                uint _25841 = (_223 ? _25838 : (_24834 && _25838)) ? 33280u : 32832u;
                                                                                                                                bool _25842 = 25u != _25733;
                                                                                                                                bool _25844 = _25838 && _25842;
                                                                                                                                bool _25846 = _223 ? _25844 : (_24834 && _25844);
                                                                                                                                bool _25875 = _24842 ? false : (_25734 && (_25738 && (_25742 && (_25746 && (_25750 && (_25754 && (_25758 && (_25762 && (_25766 && (_25770 && (_25774 && (_25778 && (_25782 && (_25786 && (_25790 && (_25794 && (_25798 && (_25802 && (_25806 && (_25810 && (_25814 && (_25818 && (_25822 && (_25826 && (_25830 && (_25834 && (_25838 && (_25842 && (27u == _25733)))))))))))))))))))))))))))));
                                                                                                                                bool _25911 = _24842 ? false : (_25734 && (_25738 && (_25742 && (_25746 && (_25750 && (_25754 && (_25758 && (_25762 && (_25766 && (_25770 && (_25774 && (_25778 && (_25782 && (_25786 && (_25790 && (_25794 && (_25798 && (_25802 && (_25806 && (_25810 && (_25814 && (_25818 && (_25822 && (_25826 && (_25830 && (_25834 && (_25838 && (_25842 && (26u != _25733)))))))))))))))))))))))))))));
                                                                                                                                _35846 = _25846 ? ((_223 ? (_24755 ? false : _25911) : (_24755 ? false : (_24834 && _25911))) ? (_25846 ? ((_223 ? (_24755 ? false : _25875) : (_24755 ? false : (_24834 && _25875))) ? 135184u : 0u) : _25841) : 135168u) : _25841;
                                                                                                                            }
                                                                                                                            _35847 = _35846;
                                                                                                                        }
                                                                                                                        _35848 = _35847;
                                                                                                                    }
                                                                                                                    _35849 = _35848;
                                                                                                                }
                                                                                                                _35850 = _35849;
                                                                                                            }
                                                                                                            _35851 = _35850;
                                                                                                        }
                                                                                                        _35852 = _35851;
                                                                                                    }
                                                                                                    _35853 = _35852;
                                                                                                }
                                                                                                _35854 = _35853;
                                                                                            }
                                                                                            _35855 = _35854;
                                                                                        }
                                                                                        _35856 = _35855;
                                                                                    }
                                                                                    _35857 = _35856;
                                                                                }
                                                                                _35858 = _35857;
                                                                            }
                                                                            _35859 = _35858;
                                                                        }
                                                                        _35860 = _35859;
                                                                    }
                                                                    _35861 = _35860;
                                                                }
                                                                _35862 = _35861;
                                                            }
                                                            _35863 = _35862;
                                                        }
                                                        _35864 = _35863;
                                                    }
                                                    _35865 = _35864;
                                                }
                                                _35866 = _35865;
                                            }
                                            _35867 = _35866;
                                        }
                                        _35868 = _35867;
                                    }
                                    _35869 = _35868;
                                }
                                _35870 = _35869;
                            }
                            _25918 = _35870;
                        }
                        float _25919 = float(int(_17460));
                        precise float _25920 = _24951 + (-1.0f);
                        precise float _25921 = asfloat(heap_ByteAddressBuffer(_24868).Load<uint>((min(((_24952 < _24877) ? 72u : _24952), 2147483584u) >> 2u) * 4 + 0)) + (-1.0f);
                        float _25922 = float(int(_17461));
                        uint _25928 = min(asuint(asfloat(table_lists.Load<uint>((_18569 >> 2u) * 4 + 0))), NULL_SLOT);
                        uint _25940 = uint(int(_25921));
                        uint _25941 = uint(int(_25920));
                        precise float _25942 = 0.5f + _25919;
                        precise float _25944 = _25050 - asfloat(2147483647u & asuint(heap_Texture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((_18569 >> 2u) * 4 + 0))), NULL_SLOT)).Load(int3(uint2(_17460, _17461), 0u)).x));
                        bool _25945 = _24842 ? false : (_25919 == _25920);
                        uint _25950 = (_223 ? (_24755 ? false : _25945) : (_24755 ? false : (_24834 && _25945))) ? 4294967295u : 1u;
                        uint _25953 = (int(_17461) < int(0u)) ? _17461 : 0u;
                        uint _25955 = (int(_17461) > int(0u)) ? _17461 : 0u;
                        uint _25957 = (int(_25955) < int(_25940)) ? _25955 : _25940;
                        precise float _25960 = 0.5f + _25922;
                        precise float _25961 = _24967 * _25942;
                        uint _25962 = _25950 + _17460;
                        bool _25963 = _24842 ? false : (_25922 == _25921);
                        uint _25968 = (_223 ? (_24755 ? false : _25963) : (_24755 ? false : (_24834 && _25963))) ? 4294967295u : 1u;
                        float _25969 = float(int(_25950));
                        precise float _25970 = _24975 * _25960;
                        precise float _25971 = 1.0f / _25944;
                        uint _25973 = (int(_25962) < int(0u)) ? _25962 : 0u;
                        uint _25975 = (int(_25962) > int(0u)) ? _25962 : 0u;
                        uint _25977 = (int(_25975) < int(_25941)) ? _25975 : _25941;
                        uint _25980 = _25968 + _17461;
                        uint _25982 = (int(_17460) < int(0u)) ? _17460 : 0u;
                        uint _25984 = (int(_17460) > int(0u)) ? _17460 : 0u;
                        uint _25986 = (int(_25984) < int(_25941)) ? _25984 : _25941;
                        float _25989 = float(int(_25968));
                        precise float _25990 = _25970 * (-2.0f);
                        precise float _25991 = _25990 + 1.0f;
                        precise float _25992 = _25961 * 2.0f;
                        precise float _25993 = _25992 + (-1.0f);
                        uint _25995 = (int(_25980) < int(0u)) ? _25980 : 0u;
                        uint _25997 = (int(_25980) > int(0u)) ? _25980 : 0u;
                        uint _25999 = (int(_25997) < int(_25940)) ? _25997 : _25940;
                        precise float _26005 = _25989 + _25989;
                        precise float _26006 = _25969 + _25969;
                        precise float _26007 = 0.0f * _24975;
                        precise float _26008 = _26007 + _25991;
                        float4 _26012 = heap_Texture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((_18813 >> 2u) * 4 + 0))), NULL_SLOT)).Load(int3(uint2(_17460, _17461), 0u));
                        uint _26022 = asuint(asfloat(table_lists.Load<uint>((_137 >> 2u) * 4 + 0)));
                        uint _26023 = min(_26022, NULL_SLOT);
                        uint _26032 = asuint(asfloat(view_shifts.Load<uint>((min((min(_26022, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                        uint _26033 = 8u + _26032;
                        float _26040 = asfloat(heap_ByteAddressBuffer(_26023).Load<uint>((min(((_26033 < _26032) ? 8u : _26033), 2147483584u) >> 2u) * 4 + 0));
                        uint _26041 = 16u + _26032;
                        float _26048 = asfloat(heap_ByteAddressBuffer(_26023).Load<uint>((min(((_26041 < _26032) ? 16u : _26041), 2147483584u) >> 2u) * 4 + 0));
                        uint _26049 = 20u + _26032;
                        float _26056 = asfloat(heap_ByteAddressBuffer(_26023).Load<uint>((min(((_26049 < _26032) ? 20u : _26049), 2147483584u) >> 2u) * 4 + 0));
                        uint _26057 = 24u + _26032;
                        float _26064 = asfloat(heap_ByteAddressBuffer(_26023).Load<uint>((min(((_26057 < _26032) ? 24u : _26057), 2147483584u) >> 2u) * 4 + 0));
                        uint _26065 = 28u + _26032;
                        float _26072 = asfloat(heap_ByteAddressBuffer(_26023).Load<uint>((min(((_26065 < _26032) ? 28u : _26065), 2147483584u) >> 2u) * 4 + 0));
                        uint _26073 = 32u + _26032;
                        float _26080 = asfloat(heap_ByteAddressBuffer(_26023).Load<uint>((min(((_26073 < _26032) ? 32u : _26073), 2147483584u) >> 2u) * 4 + 0));
                        uint _26081 = 36u + _26032;
                        float _26088 = asfloat(heap_ByteAddressBuffer(_26023).Load<uint>((min(((_26081 < _26032) ? 36u : _26081), 2147483584u) >> 2u) * 4 + 0));
                        precise float _26089 = (-0.0f) - _26005;
                        precise float _26090 = _24975 * _26089;
                        precise float _26091 = _26090 + _25991;
                        precise float _26092 = _24967 * _26006;
                        precise float _26093 = _26092 + _25993;
                        precise float _26094 = (-0.0f) - _24967;
                        precise float _26095 = 0.0f * _26094;
                        precise float _26096 = _26095 + _25993;
                        precise float _26097 = _26056 * _26091;
                        precise float _26098 = _26080 * _26091;
                        precise float _26099 = _24932 * _26091;
                        precise float _26100 = _26040 * _25971;
                        precise float _26101 = _26080 * _26008;
                        precise float _26102 = _26048 * _26096;
                        precise float _26103 = _26102 + _26097;
                        precise float _26104 = _26072 * _26096;
                        precise float _26105 = _26104 + _26098;
                        precise float _26106 = _24924 * _26096;
                        precise float _26107 = _26106 + _26099;
                        precise float _26108 = _25157 * _26100;
                        precise float _26109 = _26108 + 0.0f;
                        precise float _26110 = _25159 * _26100;
                        precise float _26111 = _26110 + 0.0f;
                        precise float _26112 = _25158 * _26100;
                        precise float _26113 = _26112 + 0.0f;
                        precise float _26114 = _26056 * _26008;
                        precise float _26115 = _24932 * _26008;
                        precise float _26116 = _26072 * _26093;
                        precise float _26117 = _26116 + _26101;
                        precise float _26118 = _24940 + _26107;
                        precise float _26119 = _26048 * _26093;
                        precise float _26120 = _26119 + _26114;
                        precise float _26121 = _24924 * _26093;
                        precise float _26122 = _26121 + _26115;
                        precise float _26123 = _26064 + _26103;
                        precise float _26124 = _26064 + _26120;
                        precise float _26126 = _25050 - abs(heap_Texture2D_float4(_25928).Load(int3(uint2((int(_25973) > int(_25977)) ? _25973 : _25977, (int(_25953) > int(_25957)) ? _25953 : _25957), 0u)).x);
                        precise float _26127 = _26088 + _26117;
                        precise float _26129 = _25050 - abs(heap_Texture2D_float4(_25928).Load(int3(uint2((int(_25982) > int(_25986)) ? _25982 : _25986, (int(_25995) > int(_25999)) ? _25995 : _25999), 0u)).x);
                        precise float _26130 = 255.0f * _26012.x;
                        precise float _26131 = 255.0f * _26012.y;
                        precise float _26132 = 1.0f / _26126;
                        precise float _26133 = 255.0f * _26012.z;
                        precise float _26134 = _24940 + _26122;
                        precise float _26137 = 1.0f / _26129;
                        uint _26140 = (uint(_26131) << 8u) | uint(_26130);
                        precise float _26141 = _26040 * _26132;
                        precise float _26142 = _26088 + _26105;
                        precise float _26145 = _26040 * _26137;
                        precise float _26147 = (-0.0f) - _26113;
                        precise float _26148 = _26141 * _26134;
                        precise float _26149 = _26148 + _26147;
                        precise float _26152 = (-0.0f) - _26109;
                        precise float _26153 = _26145 * _26123;
                        precise float _26154 = _26153 + _26152;
                        precise float _26155 = _26141 * _26124;
                        precise float _26156 = _26155 + _26152;
                        precise float _26158 = _26145 * _26118;
                        precise float _26159 = _26158 + _26147;
                        precise float _26160 = (-0.0f) - _26111;
                        precise float _26161 = _26141 * _26127;
                        precise float _26162 = _26161 + _26160;
                        precise float _26163 = _26149 * _26154;
                        precise float _26164 = _26145 * _26142;
                        precise float _26165 = _26164 + _26160;
                        precise float _26166 = 0.00024420025874860584735870361328125f * float(4095u & _26140);
                        precise float _26167 = _26162 * _26159;
                        precise float _26168 = (-0.0f) - _26163;
                        precise float _26169 = _26156 * _26159;
                        precise float _26170 = _26169 + _26168;
                        precise float _26172 = _26156 * _26165;
                        precise float _26173 = _26166 * 2.0f;
                        precise float _26174 = _26173 + (-1.0f);
                        precise float _26175 = (-0.0f) - _26167;
                        precise float _26176 = _26149 * _26165;
                        precise float _26177 = _26176 + _26175;
                        precise float _26178 = _26170 * _26170;
                        precise float _26179 = 0.00024420025874860584735870361328125f * float((((uint(_26133) << 16u) | _26140) >> 12u) & 4095u);
                        precise float _26180 = (-0.0f) - _26172;
                        precise float _26181 = _26162 * _26154;
                        precise float _26182 = _26181 + _26180;
                        precise float _26183 = _26177 * _26177;
                        precise float _26184 = _26183 + _26178;
                        precise float _26185 = _26179 * 2.0f;
                        precise float _26186 = _26185 + (-1.0f);
                        precise float _26188 = 1.0f - abs(_26174);
                        precise float _26189 = _26182 * _26182;
                        precise float _26190 = _26189 + _26184;
                        precise float _26193 = _26188 - abs(_26186);
                        float _26194 = rsqrt(_26190);
                        precise float _26195 = (-0.0f) - _26193;
                        float _26201 = clamp(((asuint(_26195) & 2147483647u) == 0u) ? _26195 : max(_26195, _26195), 0.0f, 1.0f);
                        bool _26202 = _24842 ? false : (0.0f <= _26186);
                        precise float _26207 = (-0.0f) - _26201;
                        precise float _26211 = _26194 * _26170;
                        precise float _26212 = _26194 * _26177;
                        precise float _26213 = _26186 + ((_223 ? (_24755 ? false : _26202) : (_24755 ? false : (_24834 && _26202))) ? _26207 : _26201);
                        bool _26214 = _24842 ? false : (_25950 != _25968);
                        precise float _26221 = _26194 * _26182;
                        float _26222 = asfloat((_223 ? (_24755 ? false : _26214) : (_24755 ? false : (_24834 && _26214))) ? 3212836864u : 1065353216u);
                        precise float _26223 = _26222 * _26211;
                        bool _26224 = _24842 ? false : (0.0f <= _26174);
                        precise float _26230 = _26222 * _26212;
                        precise float _26231 = _26222 * _26221;
                        precise float _26232 = _26223 * _26223;
                        precise float _26233 = _26174 + ((_223 ? (_24755 ? false : _26224) : (_24755 ? false : (_24834 && _26224))) ? _26207 : _26201);
                        precise float _26234 = _26213 * _26213;
                        precise float _26235 = _26230 * _26230;
                        precise float _26236 = _26235 + _26232;
                        precise float _26237 = _26233 * _26233;
                        precise float _26238 = _26237 + _26234;
                        precise float _26239 = _26231 * _26231;
                        precise float _26240 = _26239 + _26236;
                        precise float _26241 = _26193 * _26193;
                        precise float _26242 = _26241 + _26238;
                        float _26243 = rsqrt(_26240);
                        float _26244 = rsqrt(_26242);
                        precise float _26245 = 1.0f - _26012.w;
                        uint _26246 = asuint(_26245);
                        precise float _26247 = _26213 * _26244;
                        uint _26248 = asuint(_26247);
                        precise float _26249 = _26233 * _26244;
                        uint _26250 = asuint(_26249);
                        precise float _26251 = _26193 * _26244;
                        uint _26252 = asuint(_26251);
                        precise float _26253 = _26243 * _26230;
                        precise float _26254 = _26243 * _26223;
                        precise float _26255 = _26243 * _26231;
                        bool _26257 = 0u == (128u & _25918);
                        bool _26258 = !_26257;
                        uint _27147;
                        uint _27148;
                        uint _27149;
                        uint _27150;
                        uint _27151;
                        uint _27152;
                        if (_223 ? _26258 : (_24834 ? _26258 : true))
                        {
                            _27147 = _25918;
                            _27148 = 0u;
                            _27149 = _25652;
                            _27150 = _25180;
                            _27151 = _25178;
                            _27152 = _25176;
                        }
                        else
                        {
                            uint _26273 = 9216u & _25918;
                            float4 _26274 = heap_Texture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((min((((_161 + 1856u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0))), NULL_SLOT)).Load(int3(uint2(_17460, _17461), 0u));
                            float _26276 = _26274.x;
                            uint _26277 = asuint(_26276);
                            float _26279 = _26274.z;
                            float _26281 = _26274.w;
                            uint _26282 = asuint(_26281);
                            bool _26283 = 0u == _26273;
                            bool _26284 = !_26283;
                            uint _26532;
                            uint _26533;
                            uint _26534;
                            uint _26535;
                            uint _26536;
                            if (_223 ? _26284 : (_24834 ? _26284 : true))
                            {
                                _26532 = _25918;
                                _26533 = asuint(_25645.y);
                                _26534 = asuint(_25645.z);
                                _26535 = _24983;
                                _26536 = _26273;
                            }
                            else
                            {
                                uint _26287 = 5u & _25918;
                                bool _26288 = 5u != _26287;
                                bool _26289 = !_26288;
                                uint _35826;
                                uint _35828;
                                uint _35830;
                                uint _35832;
                                uint _35834;
                                if (_223 ? _26289 : (_24834 ? _26289 : true))
                                {
                                    _35826 = _25918;
                                    _35828 = 0u;
                                    _35830 = _26287;
                                    _35832 = _24983;
                                    _35834 = 0u;
                                }
                                else
                                {
                                    uint _26293 = 3u & _25918;
                                    uint _26294 = 4097u & _25918;
                                    bool _26295 = 32769u != (32769u & _25918);
                                    bool _26296 = 3u != _26293;
                                    bool _26297 = 4097u != _26294;
                                    bool _26300 = _26295 ? (_26296 ? (!_26297) : true) : true;
                                    uint _35825;
                                    uint _35827;
                                    uint _35829;
                                    uint _35831;
                                    uint _35833;
                                    if (_223 ? _26300 : (_24834 ? _26300 : true))
                                    {
                                        _35825 = _25918;
                                        _35827 = 0u;
                                        _35829 = _26293;
                                        _35831 = _26294;
                                        _35833 = 0u;
                                    }
                                    else
                                    {
                                        bool _26304 = 12u == (12u & _25918);
                                        bool _26305 = !_26304;
                                        uint _26391;
                                        uint _26392;
                                        if (_223 ? _26305 : (_24834 ? _26305 : true))
                                        {
                                            _26391 = _26293;
                                            _26392 = 0u;
                                        }
                                        else
                                        {
                                            bool _26311 = !(1u == (1u & (_25918 >> 5u)));
                                            uint _26375;
                                            if (_223 ? _26311 : (_24834 ? _26311 : true))
                                            {
                                                _26375 = 0u;
                                            }
                                            else
                                            {
                                                precise float _26314 = 255.0f * _26279;
                                                precise float _26315 = 255.0f * _26281;
                                                bool _26320 = 32767u < ((uint(_26315) << 8u) + uint(_26314));
                                                bool _26321 = !_26320;
                                                uint _26348;
                                                if (_223 ? _26321 : (_24834 ? _26321 : true))
                                                {
                                                    _26348 = 0u;
                                                }
                                                else
                                                {
                                                    uint _26328 = asuint(asfloat(table_lists.Load<uint>((_17860 >> 2u) * 4 + 0)));
                                                    uint _26329 = min(_26328, NULL_SLOT);
                                                    uint _26338 = asuint(asfloat(view_shifts.Load<uint>((min((min(_26328, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                                                    uint _26339 = 1504u + _26338;
                                                    _26348 = asuint(asfloat(heap_ByteAddressBuffer(_26329).Load<uint>((min(((_26339 < _26338) ? 1504u : _26339), 2147483584u) >> 2u) * 4 + 0)));
                                                }
                                                uint _35845;
                                                if (_223 ? _26320 : (_24834 ? _26320 : true))
                                                {
                                                    _35845 = _26348;
                                                }
                                                else
                                                {
                                                    uint _26355 = asuint(asfloat(table_lists.Load<uint>((_17860 >> 2u) * 4 + 0)));
                                                    uint _26356 = min(_26355, NULL_SLOT);
                                                    uint _26365 = asuint(asfloat(view_shifts.Load<uint>((min((min(_26355, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                                                    uint _26366 = 1508u + _26365;
                                                    _35845 = asuint(asfloat(heap_ByteAddressBuffer(_26356).Load<uint>((min(((_26366 < _26365) ? 1508u : _26366), 2147483584u) >> 2u) * 4 + 0)));
                                                }
                                                _26375 = _35845;
                                            }
                                            bool _26385 = _24842 ? false : (_26257 && (_26283 && (_26288 && (_26295 && (_26296 && (_26297 && (_26304 && (0.0f < _25651))))))));
                                            _26391 = (_223 ? (_24755 ? false : _26385) : (_24755 ? false : (_24834 && _26385))) ? (16u | _25918) : _25918;
                                            _26392 = _26375;
                                        }
                                        uint _26523;
                                        uint _26524;
                                        uint _26525;
                                        uint _26526;
                                        if (_223 ? _26304 : (_24834 ? _26304 : true))
                                        {
                                            _26523 = _26391;
                                            _26524 = _26294;
                                            _26525 = _26392;
                                            _26526 = _25652;
                                        }
                                        else
                                        {
                                            uint _26395 = 10u & _25918;
                                            bool _26396 = 10u == _26395;
                                            bool _26398 = _223 ? _26396 : (_24834 && _26396);
                                            uint _26399 = 16u | _25918;
                                            bool _26401 = 0.0f < _25651;
                                            bool _26410 = _24842 ? false : (_26257 && (_26283 && (_26288 && (_26295 && (_26296 && (_26297 && (_26304 ? false : (_26396 && _26401))))))));
                                            uint _35835;
                                            uint _35836;
                                            uint _35838;
                                            if (_223 ? _26396 : (_24834 ? _26396 : true))
                                            {
                                                _35835 = _26398 ? ((_223 ? (_24755 ? false : _26410) : (_24755 ? false : (_24834 && _26410))) ? (_26398 ? _26399 : _26395) : _25918) : _26391;
                                                _35836 = _26294;
                                                _35838 = _25652;
                                            }
                                            else
                                            {
                                                uint _26419 = 32832u & _25918;
                                                bool _26420 = 32832u != _26419;
                                                bool _26421 = !_26420;
                                                uint _26517;
                                                uint _26518;
                                                uint _26519;
                                                if (_223 ? _26421 : (_24834 ? _26421 : true))
                                                {
                                                    _26517 = _25918;
                                                    _26518 = 0u;
                                                    _26519 = _26294;
                                                }
                                                else
                                                {
                                                    uint _26424 = 4096u & _25918;
                                                    bool _26425 = 0u == _26424;
                                                    bool _26426 = !_26425;
                                                    uint _26489;
                                                    uint _26490;
                                                    uint _26491;
                                                    if (_223 ? _26426 : (_24834 ? _26426 : true))
                                                    {
                                                        _26489 = _26424;
                                                        _26490 = _26419;
                                                        _26491 = _26294;
                                                    }
                                                    else
                                                    {
                                                        uint _26429 = 16u & _25918;
                                                        bool _26430 = 0u == _26429;
                                                        bool _26431 = !_26430;
                                                        uint _26462;
                                                        uint _26463;
                                                        uint _26464;
                                                        if (_223 ? _26431 : (_24834 ? _26431 : true))
                                                        {
                                                            _26462 = _26429;
                                                            _26463 = _26419;
                                                            _26464 = _26294;
                                                        }
                                                        else
                                                        {
                                                            uint _26434 = 16897u & _25918;
                                                            bool _26435 = 0u == _26434;
                                                            bool _26438 = _223 ? _26435 : (_24834 && _26435);
                                                            bool _26453 = _24842 ? false : (_26257 && (_26283 && (_26288 && (_26295 && (_26296 && (_26297 && (_26304 ? false : (_26396 ? false : (_26420 && (_26425 && (_26430 && (_26435 && ((0u != _25918) && _26401)))))))))))));
                                                            bool _26457 = _223 ? (_24755 ? false : _26453) : (_24755 ? false : (_24834 && _26453));
                                                            _26462 = _26438 ? (_26457 ? _25652 : 0u) : 0u;
                                                            _26463 = _26438 ? (_26457 ? (_26438 ? _26399 : _25918) : _25918) : _25918;
                                                            _26464 = _26434;
                                                        }
                                                        uint _35842;
                                                        uint _35843;
                                                        uint _35844;
                                                        if (_223 ? _26430 : (_24834 ? _26430 : true))
                                                        {
                                                            _35842 = _26462;
                                                            _35843 = _26463;
                                                            _35844 = _26464;
                                                        }
                                                        else
                                                        {
                                                            bool _26467 = 27u == _25733;
                                                            bool _26469 = _223 ? _26467 : (_24834 && _26467);
                                                            precise float _26470 = 255.0f * _25651;
                                                            precise float _26484 = 0.066666670143604278564453125f * asfloat(_26469 ? asuint(float((_26469 ? (((_26469 ? uint(asfloat(_26469 ? asuint(_26470) : _26462)) : _26462) >> 4u) & 15u) : _26462) & 255u)) : _26462);
                                                            _35842 = _26469 ? asuint(_26484) : _25652;
                                                            _35843 = _25918;
                                                            _35844 = _26464;
                                                        }
                                                        _26489 = _35842;
                                                        _26490 = _35843;
                                                        _26491 = _35844;
                                                    }
                                                    uint _35839;
                                                    uint _35840;
                                                    uint _35841;
                                                    if (_223 ? _26425 : (_24834 ? _26425 : true))
                                                    {
                                                        _35839 = _26490;
                                                        _35840 = _26489;
                                                        _35841 = _26491;
                                                    }
                                                    else
                                                    {
                                                        bool _26495 = 131088u == (131088u & _25918);
                                                        bool _26497 = _223 ? _26495 : (_24834 && _26495);
                                                        precise float _26498 = 255.0f * _25651;
                                                        precise float _26512 = 0.066666670143604278564453125f * asfloat(_26497 ? asuint(float((_26497 ? (((_26497 ? uint(asfloat(_26497 ? asuint(_26498) : 0u)) : 0u) >> 4u) & 15u) : 0u) & 255u)) : 0u);
                                                        _35839 = _25918;
                                                        _35840 = _26497 ? asuint(_26512) : 0u;
                                                        _35841 = _26491;
                                                    }
                                                    _26517 = _35839;
                                                    _26518 = _35840;
                                                    _26519 = _35841;
                                                }
                                                _35835 = _26517;
                                                _35836 = _26519;
                                                _35838 = _26518;
                                            }
                                            _26523 = _35835;
                                            _26524 = _35836;
                                            _26525 = 0u;
                                            _26526 = _35838;
                                        }
                                        _35825 = _26523;
                                        _35827 = _26526;
                                        _35829 = _26523;
                                        _35831 = _26524;
                                        _35833 = _26525;
                                    }
                                    _35826 = _35825;
                                    _35828 = _35827;
                                    _35830 = _35829;
                                    _35832 = _35831;
                                    _35834 = _35833;
                                }
                                _26532 = _35826;
                                _26533 = _35828;
                                _26534 = _35830;
                                _26535 = _35832;
                                _26536 = _35834;
                            }
                            uint _35777;
                            uint _35779;
                            uint _35781;
                            uint _35783;
                            uint _35785;
                            uint _35787;
                            if (_223 ? _26283 : (_24834 ? _26283 : true))
                            {
                                _35777 = _26532;
                                _35779 = _26536;
                                _35781 = _26533;
                                _35783 = _25180;
                                _35785 = _25178;
                                _35787 = _25176;
                            }
                            else
                            {
                                precise float _26551 = _24951 * _24855;
                                precise float _26552 = _26551 + _24856;
                                uint _26554 = uint(_26552);
                                uint _26562 = (1u << (_26554 & 31u)) & asuint(heap_Buffer_float4(min(asuint(asfloat(table_lists.Load<uint>((min((((_161 + 160u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0))), NULL_SLOT)).Load(min((_26554 >> 5u), 134217727u)).x);
                                uint _26563 = 8192u & _26532;
                                bool _26564 = 0u != _26562;
                                bool _26565 = 0u == _26563;
                                bool _26566 = !_26565;
                                uint _27018;
                                uint _27019;
                                uint _27020;
                                uint _27021;
                                uint _27022;
                                uint _27023;
                                uint _27024;
                                uint _27025;
                                uint _27026;
                                uint _27027;
                                uint _27028;
                                uint _27029;
                                uint _27030;
                                uint _27031;
                                if (_223 ? _26566 : (_24834 ? _26566 : true))
                                {
                                    _27018 = _26532;
                                    _27019 = _26533;
                                    _27020 = _26535;
                                    _27021 = _26563;
                                    _27022 = asuint(_26552);
                                    _27023 = _26252;
                                    _27024 = _26536;
                                    _27025 = _26250;
                                    _27026 = _26248;
                                    _27027 = _26277;
                                    _27028 = _26282;
                                    _27029 = _25180;
                                    _27030 = _25178;
                                    _27031 = _25176;
                                }
                                else
                                {
                                    bool _26571 = 1u == (1u & (_26532 >> 10u));
                                    bool _26572 = !_26571;
                                    uint _35799;
                                    uint _35801;
                                    uint _35802;
                                    uint _35803;
                                    uint _35804;
                                    uint _35805;
                                    uint _35806;
                                    uint _35807;
                                    uint _35808;
                                    uint _35809;
                                    uint _35810;
                                    uint _35811;
                                    uint _35812;
                                    if (_223 ? _26572 : (_24834 ? _26572 : true))
                                    {
                                        _35799 = _26532;
                                        _35801 = _26535;
                                        _35802 = 0u;
                                        _35803 = 0u;
                                        _35804 = _26252;
                                        _35805 = 0u;
                                        _35806 = _26250;
                                        _35807 = _26248;
                                        _35808 = _26277;
                                        _35809 = _26282;
                                        _35810 = _25180;
                                        _35811 = _25178;
                                        _35812 = _25176;
                                    }
                                    else
                                    {
                                        uint _26579 = asuint(asfloat(table_lists.Load<uint>((_17860 >> 2u) * 4 + 0)));
                                        uint _26580 = min(_26579, NULL_SLOT);
                                        uint _26589 = asuint(asfloat(view_shifts.Load<uint>((min((min(_26579, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                                        precise float _26590 = 255.0f * _26274.y;
                                        precise float _26591 = 255.0f * _26276;
                                        precise float _26593 = 255.0f * asfloat(_26535);
                                        uint _26594 = uint(_26590);
                                        uint _26600 = ((_26594 << 8u) & 1792u) | uint(_26591);
                                        uint _26604 = 1500u + _26589;
                                        bool _26617 = _24842 ? false : (_26257 && (_26283 ? false : (_26565 && (_26571 && (0u == (8u & _26594))))));
                                        uint _26622 = (_223 ? (_24755 ? false : _26617) : (_24755 ? false : (_24834 && _26617))) ? asuint(_26279) : 0u;
                                        bool _26624 = !(2047u != _26600);
                                        uint _26826;
                                        uint _26827;
                                        uint _26828;
                                        uint _26829;
                                        uint _26830;
                                        uint _26831;
                                        uint _26832;
                                        uint _26833;
                                        uint _26834;
                                        uint _26835;
                                        uint _26836;
                                        uint _26837;
                                        if (_223 ? _26624 : (_24834 ? _26624 : true))
                                        {
                                            _26826 = 1065353216u;
                                            _26827 = 0u;
                                            _26828 = 0u;
                                            _26829 = 0u;
                                            _26830 = 0u;
                                            _26831 = 0u;
                                            _26832 = 0u;
                                            _26833 = 1065353216u;
                                            _26834 = _25180;
                                            _26835 = _25178;
                                            _26836 = _25176;
                                            _26837 = 1065353216u;
                                        }
                                        else
                                        {
                                            uint _26635 = asuint(asfloat(table_lists.Load<uint>((min((((_161 + 480u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                                            uint _26636 = min(_26635, NULL_SLOT);
                                            uint _26645 = asuint(asfloat(view_shifts.Load<uint>((min((min(_26635, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                                            uint _26646 = _26600 * 32u;
                                            uint _26647 = _26646 + _26645;
                                            uint _26651 = min(((_26647 < _26645) ? _26646 : _26647), 2147483584u) >> 2u;
                                            float3 _26661 = asfloat(uint3(heap_ByteAddressBuffer(_26636).Load<uint>(_26651 * 4 + 0), heap_ByteAddressBuffer(_26636).Load<uint>((_26651 + 1u) * 4 + 0), heap_ByteAddressBuffer(_26636).Load<uint>((_26651 + 2u) * 4 + 0)));
                                            float _26662 = _26661.x;
                                            float _26663 = _26661.y;
                                            float _26664 = _26661.z;
                                            uint _26665 = _26646 + 12u;
                                            uint _26666 = _26665 + _26645;
                                            uint _26670 = min(((_26666 < _26645) ? _26665 : _26666), 2147483584u) >> 2u;
                                            float3 _26680 = asfloat(uint3(heap_ByteAddressBuffer(_26636).Load<uint>(_26670 * 4 + 0), heap_ByteAddressBuffer(_26636).Load<uint>((_26670 + 1u) * 4 + 0), heap_ByteAddressBuffer(_26636).Load<uint>((_26670 + 2u) * 4 + 0)));
                                            float _26681 = _26680.x;
                                            uint _26682 = asuint(_26681);
                                            float _26683 = _26680.y;
                                            uint _26684 = asuint(_26683);
                                            float _26685 = _26680.z;
                                            uint _26686 = asuint(_26685);
                                            precise float _26687 = _26663 * _26683;
                                            precise float _26688 = _26662 * _26681;
                                            precise float _26689 = _26688 + _26687;
                                            precise float _26690 = _26664 * _26685;
                                            precise float _26691 = _26690 + _26689;
                                            precise float _26692 = (-0.0f) - _26683;
                                            precise float _26693 = _26692 * _26691;
                                            precise float _26694 = _26693 + _26663;
                                            precise float _26695 = (-0.0f) - _26681;
                                            precise float _26696 = _26695 * _26691;
                                            precise float _26697 = _26696 + _26662;
                                            precise float _26698 = (-0.0f) - _26685;
                                            precise float _26699 = _26698 * _26691;
                                            precise float _26700 = _26699 + _26664;
                                            precise float _26701 = _26694 * _26694;
                                            precise float _26702 = _26697 * _26697;
                                            precise float _26703 = _26702 + _26701;
                                            precise float _26704 = _26700 * _26700;
                                            precise float _26705 = _26704 + _26703;
                                            float _26706 = rsqrt(_26705);
                                            precise float _26707 = _26694 * _26706;
                                            uint _26708 = asuint(_26707);
                                            precise float _26709 = _26700 * _26706;
                                            uint _26710 = asuint(_26709);
                                            precise float _26711 = _26662 * _26685;
                                            precise float _26712 = _26697 * _26706;
                                            uint _26713 = asuint(_26712);
                                            precise float _26714 = _26664 * _26683;
                                            precise float _26715 = (-0.0f) - _26711;
                                            precise float _26716 = _26664 * _26681;
                                            precise float _26717 = _26716 + _26715;
                                            precise float _26718 = (-0.0f) - _26714;
                                            precise float _26719 = _26663 * _26685;
                                            precise float _26720 = _26719 + _26718;
                                            precise float _26721 = _26663 * _26681;
                                            precise float _26722 = _26717 * _26717;
                                            precise float _26723 = (-0.0f) - _26721;
                                            precise float _26724 = _26662 * _26683;
                                            precise float _26725 = _26724 + _26723;
                                            precise float _26726 = _26720 * _26720;
                                            precise float _26727 = _26726 + _26722;
                                            precise float _26728 = _26725 * _26725;
                                            precise float _26729 = _26728 + _26727;
                                            float _26730 = rsqrt(_26729);
                                            precise float _26731 = _26730 * _26717;
                                            uint _26732 = asuint(_26731);
                                            precise float _26733 = _26730 * _26720;
                                            uint _26734 = asuint(_26733);
                                            precise float _26735 = _26730 * _26725;
                                            uint _26736 = asuint(_26735);
                                            bool _26738 = !(1.0f > _26279);
                                            uint _35813;
                                            uint _35814;
                                            uint _35815;
                                            uint _35816;
                                            uint _35817;
                                            uint _35818;
                                            uint _35819;
                                            uint _35820;
                                            uint _35821;
                                            uint _35822;
                                            uint _35823;
                                            uint _35824;
                                            if (_223 ? _26738 : (_24834 ? _26738 : true))
                                            {
                                                _35813 = _26713;
                                                _35814 = _26710;
                                                _35815 = _26708;
                                                _35816 = _26734;
                                                _35817 = _26736;
                                                _35818 = _26682;
                                                _35819 = _26684;
                                                _35820 = _26686;
                                                _35821 = _25180;
                                                _35822 = _25178;
                                                _35823 = _25176;
                                                _35824 = _26732;
                                            }
                                            else
                                            {
                                                precise float _26741 = 1.0f - _26279;
                                                uint _26750 = asuint(asfloat(table_lists.Load<uint>((min((((_161 + 2112u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                                                bool _26752 = (_26750 >> 31u) != 0u;
                                                uint _26756 = min((_26752 ? HEAP_VIEW_SLOT : _26750), NULL_SLOT);
                                                uint _26760 = min(((_26752 ? (_26750 << 4u) : 0u) + 48u), 2147483584u) >> 2u;
                                                float4 _26768 = asfloat(uint4(_186, _186, heap_ByteAddressBuffer(_26756).Load<uint>((_26760 + 2u) * 4 + 0), heap_ByteAddressBuffer(_26756).Load<uint>((_26760 + 3u) * 4 + 0)));
                                                float _26769 = _26768.z;
                                                float _26770 = _26768.w;
                                                precise float _26784 = _26770 * asfloat(_26533);
                                                precise float _26786 = _26770 * asfloat(_26534);
                                                float4 _26789 = heap_Texture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((min((((_161 + 704u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0))), NULL_SLOT)).SampleLevel(_63, float2(_26784, _26786), 0.0f);
                                                precise float _26793 = _26789.y * 2.0f;
                                                precise float _26794 = _26793 + (-1.0f);
                                                precise float _26795 = _26789.x * 2.0f;
                                                precise float _26796 = _26795 + (-1.0f);
                                                precise float _26797 = _26769 * _26794;
                                                precise float _26798 = _26769 * _26796;
                                                precise float _26799 = _26731 * _26797;
                                                precise float _26800 = _26733 * _26797;
                                                precise float _26801 = _26735 * _26797;
                                                precise float _26802 = _26707 * _26798;
                                                precise float _26803 = _26802 + _26799;
                                                precise float _26804 = _26712 * _26798;
                                                precise float _26805 = _26804 + _26800;
                                                precise float _26806 = _26709 * _26798;
                                                precise float _26807 = _26806 + _26801;
                                                precise float _26808 = _26741 * _26803;
                                                precise float _26809 = _26808 + _25177;
                                                precise float _26810 = _26741 * _26805;
                                                precise float _26811 = _26810 + _25179;
                                                precise float _26812 = _26741 * _26807;
                                                precise float _26813 = _26812 + _25175;
                                                precise float _26814 = _26809 * _26809;
                                                precise float _26815 = _26811 * _26811;
                                                precise float _26816 = _26815 + _26814;
                                                precise float _26817 = _26813 * _26813;
                                                precise float _26818 = _26817 + _26816;
                                                float _26819 = rsqrt(_26818);
                                                precise float _26820 = _26819 * _26809;
                                                precise float _26822 = _26819 * _26811;
                                                precise float _26824 = _26819 * _26813;
                                                _35813 = _26713;
                                                _35814 = _26710;
                                                _35815 = _26708;
                                                _35816 = _26734;
                                                _35817 = _26736;
                                                _35818 = _26682;
                                                _35819 = _26684;
                                                _35820 = _26686;
                                                _35821 = asuint(_26822);
                                                _35822 = asuint(_26820);
                                                _35823 = asuint(_26824);
                                                _35824 = _26732;
                                            }
                                            _26826 = _35813;
                                            _26827 = _35814;
                                            _26828 = _35815;
                                            _26829 = _35816;
                                            _26830 = _35817;
                                            _26831 = _35818;
                                            _26832 = _35819;
                                            _26833 = _35820;
                                            _26834 = _35821;
                                            _26835 = _35822;
                                            _26836 = _35823;
                                            _26837 = _35824;
                                        }
                                        float _26838 = asfloat(_26835);
                                        precise float _26839 = _26247 - _26838;
                                        float _26840 = asfloat(_26834);
                                        precise float _26841 = _26249 - _26840;
                                        float _26842 = asfloat(_26836);
                                        precise float _26843 = _26251 - _26842;
                                        float _26844 = asfloat(_26622);
                                        precise float _26846 = _26245 * _26839;
                                        precise float _26847 = _26846 + _26838;
                                        precise float _26848 = _26245 * _26841;
                                        precise float _26849 = _26848 + _26840;
                                        precise float _26850 = _26245 * _26843;
                                        precise float _26851 = _26850 + _26842;
                                        precise float _26853 = _26847 * _26847;
                                        precise float _26854 = _26849 * _26849;
                                        precise float _26855 = _26854 + _26853;
                                        precise float _26856 = _26851 * _26851;
                                        precise float _26857 = _26856 + _26855;
                                        float _26858 = rsqrt(_26857);
                                        precise float _26859 = _26849 * _26858;
                                        precise float _26861 = _26847 * _26858;
                                        precise float _26863 = _26851 * _26858;
                                        bool _26865 = (0.01960784383118152618408203125f < _26844) ? _26624 : true;
                                        uint _26999;
                                        uint _27000;
                                        uint _27001;
                                        uint _27002;
                                        uint _27003;
                                        uint _27004;
                                        if (_223 ? _26865 : (_24834 ? _26865 : true))
                                        {
                                            _26999 = _26622;
                                            _27000 = _26829;
                                            _27001 = 1u | _26532;
                                            _27002 = _25180;
                                            _27003 = _25178;
                                            _27004 = _25176;
                                        }
                                        else
                                        {
                                            precise float _26869 = asfloat(_26534) * 2.0f;
                                            precise float _26870 = _26869 + (-1.0f);
                                            precise float _26872 = asfloat(_26533) * 2.0f;
                                            precise float _26873 = _26872 + (-1.0f);
                                            precise float _26875 = _26870 * asfloat(_26837);
                                            precise float _26876 = _26870 * _26870;
                                            precise float _26878 = _26870 * asfloat(_26829);
                                            precise float _26880 = _26870 * asfloat(_26830);
                                            precise float _26882 = _26873 * asfloat(_26828);
                                            precise float _26883 = _26882 + _26875;
                                            precise float _26884 = _26873 * _26873;
                                            precise float _26885 = _26884 + _26876;
                                            precise float _26887 = _26873 * asfloat(_26826);
                                            precise float _26888 = _26887 + _26878;
                                            precise float _26891 = _26873 * asfloat(_26827);
                                            precise float _26892 = _26891 + _26880;
                                            precise float _26893 = _26883 * _26883;
                                            uint _26904 = asuint(asfloat(table_lists.Load<uint>((min((((_161 + 2112u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                                            bool _26906 = (_26904 >> 31u) != 0u;
                                            uint _26910 = min((_26906 ? HEAP_VIEW_SLOT : _26904), NULL_SLOT);
                                            uint _26914 = min(((_26906 ? (_26904 << 4u) : 0u) + 80u), 2147483584u) >> 2u;
                                            float3 _26924 = asfloat(uint3(heap_ByteAddressBuffer(_26910).Load<uint>(_26914 * 4 + 0), heap_ByteAddressBuffer(_26910).Load<uint>((_26914 + 1u) * 4 + 0), heap_ByteAddressBuffer(_26910).Load<uint>((_26914 + 2u) * 4 + 0)));
                                            float _26926 = _26924.y;
                                            precise float _26928 = _26888 * _26888;
                                            precise float _26929 = _26928 + _26893;
                                            precise float _26930 = _26892 * _26892;
                                            precise float _26931 = _26930 + _26929;
                                            precise float _26933 = sqrt(_26885) * _26924.x;
                                            precise float _26935 = (-0.0f) - rsqrt(_26931);
                                            float _26936 = asfloat(_26832);
                                            precise float _26937 = (-0.0f) - _26936;
                                            precise float _26938 = _26883 * _26935;
                                            precise float _26939 = _26938 + _26937;
                                            float _26940 = asfloat(_26831);
                                            precise float _26941 = (-0.0f) - _26940;
                                            precise float _26942 = _26888 * _26935;
                                            precise float _26943 = _26942 + _26941;
                                            float _26944 = asfloat(_26833);
                                            precise float _26945 = (-0.0f) - _26944;
                                            precise float _26946 = _26892 * _26935;
                                            precise float _26947 = _26946 + _26945;
                                            precise float _26949 = _26926 * _26939;
                                            precise float _26950 = _26949 + _26936;
                                            precise float _26951 = _26926 * _26943;
                                            precise float _26952 = _26951 + _26940;
                                            precise float _26953 = _26926 * _26947;
                                            precise float _26954 = _26953 + _26944;
                                            precise float _26955 = _26936 - _26950;
                                            precise float _26956 = _26940 - _26952;
                                            precise float _26957 = _26924.z * log2(clamp(_26933, 0.0f, 1.0f));
                                            float _26958 = exp2(_26957);
                                            precise float _26959 = _26955 * _26958;
                                            precise float _26960 = _26959 + _26950;
                                            precise float _26961 = _26944 - _26954;
                                            precise float _26962 = _26956 * _26958;
                                            precise float _26963 = _26962 + _26952;
                                            precise float _26964 = _26960 * _26960;
                                            precise float _26965 = _26961 * _26958;
                                            precise float _26966 = _26965 + _26954;
                                            precise float _26967 = _26963 * _26963;
                                            precise float _26968 = _26967 + _26964;
                                            precise float _26969 = _26966 * _26966;
                                            precise float _26970 = _26969 + _26968;
                                            float _26971 = rsqrt(_26970);
                                            precise float _26972 = (-0.0f) - _25177;
                                            precise float _26973 = _26960 * _26971;
                                            precise float _26974 = _26973 + _26972;
                                            precise float _26975 = (-0.0f) - _25179;
                                            precise float _26976 = _26963 * _26971;
                                            precise float _26977 = _26976 + _26975;
                                            precise float _26978 = _26966 * _26971;
                                            precise float _26979 = _26978 + _25197;
                                            precise float _26980 = _26844 * _26974;
                                            precise float _26981 = _26980 + _25177;
                                            precise float _26982 = _26844 * _26977;
                                            precise float _26983 = _26982 + _25179;
                                            precise float _26984 = _26844 * _26979;
                                            precise float _26985 = _26984 + _25175;
                                            precise float _26986 = _26981 * _26981;
                                            precise float _26987 = _26983 * _26983;
                                            precise float _26988 = _26987 + _26986;
                                            precise float _26989 = _26985 * _26985;
                                            precise float _26990 = _26989 + _26988;
                                            float _26991 = rsqrt(_26990);
                                            precise float _26993 = _26991 * _26983;
                                            precise float _26995 = _26991 * _26981;
                                            precise float _26997 = _26991 * _26985;
                                            _26999 = asuint(_26991);
                                            _27000 = asuint(_26888);
                                            _27001 = 2053u | _26532;
                                            _27002 = asuint(_26993);
                                            _27003 = asuint(_26995);
                                            _27004 = asuint(_26997);
                                        }
                                        _35799 = _27001;
                                        _35801 = _26999;
                                        _35802 = (uint(_26593) >> 6u) & 1u;
                                        _35803 = _26246;
                                        _35804 = asuint(_26863);
                                        _35805 = asuint(asfloat(heap_ByteAddressBuffer(_26580).Load<uint>((min(((_26604 < _26589) ? 1500u : _26604), 2147483584u) >> 2u) * 4 + 0)));
                                        _35806 = asuint(_26859);
                                        _35807 = asuint(_26861);
                                        _35808 = _27000;
                                        _35809 = _26831;
                                        _35810 = _27002;
                                        _35811 = _27003;
                                        _35812 = _27004;
                                    }
                                    _27018 = _35799;
                                    _27019 = 0u;
                                    _27020 = _35801;
                                    _27021 = _35802;
                                    _27022 = _35803;
                                    _27023 = _35804;
                                    _27024 = _35805;
                                    _27025 = _35806;
                                    _27026 = _35807;
                                    _27027 = _35808;
                                    _27028 = _35809;
                                    _27029 = _35810;
                                    _27030 = _35811;
                                    _27031 = _35812;
                                }
                                uint _27094;
                                uint _27095;
                                uint _27096;
                                uint _27097;
                                uint _27098;
                                uint _27099;
                                uint _27100;
                                uint _27101;
                                uint _27102;
                                uint _27103;
                                uint _27104;
                                if (_223 ? _26565 : (_24834 ? _26565 : true))
                                {
                                    _27094 = _27018;
                                    _27095 = _27019;
                                    _27096 = _27021;
                                    _27097 = _27022;
                                    _27098 = _27023;
                                    _27099 = _27024;
                                    _27100 = _27025;
                                    _27101 = _27026;
                                    _27102 = _27029;
                                    _27103 = _27030;
                                    _27104 = _27031;
                                }
                                else
                                {
                                    precise float _27035 = 255.0f * asfloat(_27027);
                                    uint _27036 = 16u | _27018;
                                    uint _27037 = uint(_27035);
                                    bool _27040 = _24842 ? false : (_26257 && (_26283 ? false : _26564));
                                    uint _27046 = 127u & _27037;
                                    uint _27048 = (_27037 & 128u) | _26562;
                                    bool _27049 = 0u != _27048;
                                    bool _27051 = _223 ? _27049 : (_24834 && _27049);
                                    precise float _27053 = 255.0f * asfloat(_27020);
                                    uint _27061 = _27051 ? (((_27051 ? uint(asfloat(_27051 ? asuint(_27053) : _27048)) : _27048) >> 6u) & 1u) : 0u;
                                    bool _27062 = !_26564;
                                    uint _35788;
                                    uint _35789;
                                    uint _35790;
                                    uint _35791;
                                    uint _35792;
                                    uint _35793;
                                    uint _35794;
                                    uint _35795;
                                    uint _35796;
                                    uint _35797;
                                    uint _35798;
                                    if (_223 ? _27062 : (_24834 ? _27062 : true))
                                    {
                                        _35788 = _27036;
                                        _35789 = _27028;
                                        _35790 = _27061;
                                        _35791 = 0u;
                                        _35792 = _27023;
                                        _35793 = _27046;
                                        _35794 = _27025;
                                        _35795 = _27026;
                                        _35796 = _25180;
                                        _35797 = _25178;
                                        _35798 = _25176;
                                    }
                                    else
                                    {
                                        precise float _27066 = asfloat(_27026) - _25177;
                                        precise float _27068 = asfloat(_27025) - _25179;
                                        precise float _27070 = asfloat(_27023) - _25175;
                                        float _27071 = asfloat((_223 ? (_24755 ? false : _27040) : (_24755 ? false : (_24834 && _27040))) ? _26246 : 0u);
                                        precise float _27072 = _27066 * _27071;
                                        precise float _27073 = _27072 + _25177;
                                        precise float _27074 = _27068 * _27071;
                                        precise float _27075 = _27074 + _25179;
                                        precise float _27076 = _27070 * _27071;
                                        precise float _27077 = _27076 + _25175;
                                        precise float _27078 = _27073 * _27073;
                                        precise float _27079 = _27075 * _27075;
                                        precise float _27080 = _27079 + _27078;
                                        precise float _27081 = _27077 * _27077;
                                        precise float _27082 = _27081 + _27080;
                                        float _27083 = rsqrt(_27082);
                                        precise float _27084 = _27075 * _27083;
                                        precise float _27086 = _27073 * _27083;
                                        precise float _27088 = _27077 * _27083;
                                        _35788 = _27036;
                                        _35789 = _27028;
                                        _35790 = _27061;
                                        _35791 = _26246;
                                        _35792 = asuint(_27088);
                                        _35793 = _27046;
                                        _35794 = asuint(_27084);
                                        _35795 = asuint(_27086);
                                        _35796 = _25180;
                                        _35797 = _25178;
                                        _35798 = _25176;
                                    }
                                    _27094 = _35788;
                                    _27095 = _35789;
                                    _27096 = _35790;
                                    _27097 = _35791;
                                    _27098 = _35792;
                                    _27099 = _35793;
                                    _27100 = _35794;
                                    _27101 = _35795;
                                    _27102 = _35796;
                                    _27103 = _35797;
                                    _27104 = _35798;
                                }
                                bool _27110 = (0u != _27096) ? (!(0u != ((_27094 & 1024u) | _26562))) : true;
                                uint _35776;
                                uint _35778;
                                uint _35780;
                                uint _35782;
                                uint _35784;
                                uint _35786;
                                if (_223 ? _27110 : (_24834 ? _27110 : true))
                                {
                                    _35776 = _27094;
                                    _35778 = _27099;
                                    _35780 = _27095;
                                    _35782 = _27102;
                                    _35784 = _27103;
                                    _35786 = _27104;
                                }
                                else
                                {
                                    float _27114 = asfloat(_27103);
                                    precise float _27115 = asfloat(_27101) - _27114;
                                    float _27117 = asfloat(_27102);
                                    precise float _27118 = asfloat(_27100) - _27117;
                                    float _27119 = asfloat(_27097);
                                    precise float _27120 = _27115 * _27119;
                                    precise float _27121 = _27120 + _27114;
                                    float _27123 = asfloat(_27104);
                                    precise float _27124 = asfloat(_27098) - _27123;
                                    precise float _27125 = _27118 * _27119;
                                    precise float _27126 = _27125 + _27117;
                                    precise float _27127 = _27121 * _27121;
                                    precise float _27128 = _27124 * _27119;
                                    precise float _27129 = _27128 + _27123;
                                    precise float _27130 = _27126 * _27126;
                                    precise float _27131 = _27130 + _27127;
                                    precise float _27132 = _27129 * _27129;
                                    precise float _27133 = _27132 + _27131;
                                    float _27134 = rsqrt(_27133);
                                    precise float _27135 = _27126 * _27134;
                                    precise float _27137 = _27121 * _27134;
                                    precise float _27139 = _27129 * _27134;
                                    _35776 = _27094;
                                    _35778 = _27099;
                                    _35780 = _27095;
                                    _35782 = asuint(_27135);
                                    _35784 = asuint(_27137);
                                    _35786 = asuint(_27139);
                                }
                                _35777 = _35776;
                                _35779 = _35778;
                                _35781 = _35780;
                                _35783 = _35782;
                                _35785 = _35784;
                                _35787 = _35786;
                            }
                            _27147 = _35777;
                            _27148 = _35779;
                            _27149 = _35781;
                            _27150 = _35783;
                            _27151 = _35785;
                            _27152 = _35787;
                        }
                        precise float _27153 = _25723 * _25177;
                        float _27154 = asfloat(_27149);
                        precise float _27156 = _25720 * _25179;
                        precise float _27157 = _27156 + _27153;
                        precise float _27158 = _25729 * _25175;
                        precise float _27159 = _27158 + _27157;
                        bool _27163 = _24842 ? false : ((0.0f == _27154) ? (!(0.0f >= _27159)) : true);
                        uint _32039;
                        uint _32040;
                        uint _32041;
                        uint _32042;
                        bool _35545;
                        bool _36599;
                        if (countbits(WaveActiveBallot(_223 ? (_24755 ? false : _27163) : (_24755 ? false : (_24834 && _27163))).x) != 0u)
                        {
                            precise float _27173 = _26254 * asfloat(_27151);
                            bool _27175 = 0.0f < _27154;
                            bool _27176 = 5u != _25074;
                            precise float _27178 = _26253 * asfloat(_27150);
                            precise float _27179 = _27178 + _27173;
                            float _27180 = asfloat(2147483647u & asuint(_25155));
                            precise float _27181 = 0.5f * _27180;
                            precise float _27184 = _26255 * asfloat(_27152);
                            precise float _27185 = _27184 + _27179;
                            precise float _27186 = 0.004999999888241291046142578125f * _27181;
                            precise float _27187 = _27186 + 0.0f;
                            precise float _27189 = _27185 * _27185;
                            bool _27192 = _24842 ? false : (_27175 && (_27176 && (0u == (3104u & _27147))));
                            float _27198 = asfloat((_223 ? (_24755 ? false : _27192) : (_24755 ? false : (_24834 && _27192))) ? 1000593162u : 981668463u);
                            precise float _27199 = _25562 * _27198;
                            precise float _27200 = _27199 + _27198;
                            precise float _27201 = (-0.0f) - _27189;
                            precise float _27202 = _27201 * _27189;
                            precise float _27203 = _27202 + 1.0f;
                            uint _27209 = asuint(asfloat(table_lists.Load<uint>((_18630 >> 2u) * 4 + 0)));
                            bool _27211 = (_27209 >> 31u) != 0u;
                            uint _27215 = min((_27211 ? HEAP_VIEW_SLOT : _27209), NULL_SLOT);
                            uint _27219 = min(((_27211 ? (_27209 << 4u) : 0u) + 256u), 2147483584u) >> 2u;
                            float2 _27226 = asfloat(uint2(heap_ByteAddressBuffer(_27215).Load<uint>(_27219 * 4 + 0), heap_ByteAddressBuffer(_27215).Load<uint>((_27219 + 1u) * 4 + 0)));
                            float _27227 = _27226.x;
                            bool _27229 = _24842 ? false : _25131;
                            bool _27233 = _223 ? (_24755 ? false : _27229) : (_24755 ? false : (_24834 && _27229));
                            uint _27234 = _27233 ? 0u : asuint(_27187);
                            precise float _27235 = clamp(_27203, 0.0f, 1.0f) * _27200;
                            uint _27236 = asuint(_27235);
                            float _27244 = (((_27236 | _27234) & 2147483647u) == 0u) ? asfloat(_27236 & _27234) : max(_27235, asfloat(_27234));
                            bool _27245 = _24842 ? false : _25480;
                            uint _27250 = (_223 ? (_24755 ? false : _27245) : (_24755 ? false : (_24834 && _27245))) ? 16u : 32u;
                            precise float _27251 = _25179 * _27244;
                            precise float _27252 = _27251 + _25172;
                            uint _27253 = asuint(_27252);
                            precise float _27254 = _25177 * _27244;
                            precise float _27255 = _27254 + _25170;
                            uint _27256 = asuint(_27255);
                            precise float _27257 = _25175 * _27244;
                            precise float _27258 = _27257 + _25165;
                            uint _27259 = asuint(_27258);
                            bool _27260 = _27227 <= _27180;
                            bool _27261 = !_27260;
                            uint _27388;
                            uint _27389;
                            if (_223 ? _27261 : (_24834 ? _27261 : true))
                            {
                                _27388 = _27250;
                                _27389 = asuint(_26255);
                            }
                            else
                            {
                                uint _27268 = asuint(asfloat(table_lists.Load<uint>((_17860 >> 2u) * 4 + 0)));
                                uint _27269 = min(_27268, NULL_SLOT);
                                uint _27278 = asuint(asfloat(view_shifts.Load<uint>((min((min(_27268, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                                uint _27279 = 1532u + _27278;
                                uint _27288 = 1536u + _27278;
                                uint _27297 = 1520u + _27278;
                                precise float _27310 = 0.3333333432674407958984375f * float(asuint(asfloat(heap_ByteAddressBuffer(_27269).Load<uint>((min(((_27288 < _27278) ? 1536u : _27288), 2147483584u) >> 2u) * 4 + 0))) + _17461);
                                precise float _27311 = 0.3333333432674407958984375f * float(asuint(asfloat(heap_ByteAddressBuffer(_27269).Load<uint>((min(((_27279 < _27278) ? 1532u : _27279), 2147483584u) >> 2u) * 4 + 0))) + _17460);
                                float _27312 = frac(_27310);
                                float _27314 = (_27312 >= 1.0f) ? 0.999999940395355224609375f : _27312;
                                precise float _27315 = (-0.0f) - _27310;
                                bool _27318 = _24842 ? false : (_27260 && (_27310 >= _27315));
                                precise float _27323 = (-0.0f) - _27314;
                                float _27325 = frac(_27311);
                                float _27327 = (_27325 >= 1.0f) ? 0.999999940395355224609375f : _27325;
                                precise float _27328 = (-0.0f) - _27311;
                                precise float _27330 = 3.0f * ((_223 ? (_24755 ? false : _27318) : (_24755 ? false : (_24834 && _27318))) ? _27314 : _27323);
                                bool _27332 = _24842 ? false : (_27260 && (_27311 >= _27328));
                                precise float _27337 = (-0.0f) - _27327;
                                precise float _27339 = 3.0f * _27330;
                                precise float _27340 = 3.0f * ((_223 ? (_24755 ? false : _27332) : (_24755 ? false : (_24834 && _27332))) ? _27327 : _27337);
                                precise float _27341 = _27340 + _27339;
                                uint _27343 = asuint(asfloat(heap_ByteAddressBuffer(_27269).Load<uint>((min(((_27297 < _27278) ? 1520u : _27297), 2147483584u) >> 2u) * 4 + 0))) + uint(int(_27341));
                                uint _27348 = uint((954437177ull * uint64_t(_27343)) >> 32ull) >> 1u;
                                uint _27351 = _27343 - ((_27348 << 3u) + _27348);
                                bool _27352 = 0u != _27351;
                                bool _27354 = _223 ? _27352 : (_24834 && _27352);
                                precise float _27369 = 0.100000001490116119384765625f * asfloat(_27354 ? asuint(float((_27354 ? ((407331666u >> ((_27354 ? (28u & (_27354 ? ((_27351 << 2u) + 28u) : 1063675494u)) : 1063675494u) & 31u)) & 15u) : 1063675494u) & 255u)) : 1063675494u);
                                precise float _27372 = _27226.y - _27227;
                                precise float _27373 = _27180 - _27227;
                                precise float _27374 = 1.0f / _27372;
                                precise float _27375 = _27373 * _27374;
                                float _27376 = clamp(_27375, 0.0f, 1.0f);
                                bool _27381 = _24842 ? false : (_27260 && (asfloat(_27354 ? asuint(_27369) : 1063675494u) > _27376));
                                _27388 = ((_223 ? (_24755 ? false : _27381) : (_24755 ? false : (_24834 && _27381))) ? 0u : 128u) | _27250;
                                _27389 = asuint(_27376);
                            }
                            bool _27390 = 0.0f > _27159;
                            bool _27393 = _27175 ? (_27176 ? (!_27390) : true) : true;
                            uint _27551;
                            uint _27552;
                            uint _27553;
                            if (_223 ? _27393 : (_24834 ? _27393 : true))
                            {
                                _27551 = _27253;
                                _27552 = _27256;
                                _27553 = _27259;
                            }
                            else
                            {
                                bool _27396 = 0u == _25074;
                                bool _27397 = !_27396;
                                uint _27474;
                                if (_223 ? _27397 : (_24834 ? _27397 : true))
                                {
                                    _27474 = 0u;
                                }
                                else
                                {
                                    uint _27408 = asuint(asfloat(table_lists.Load<uint>((min((((_161 + 608u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                                    uint _27409 = min(_27408, NULL_SLOT);
                                    uint _27418 = asuint(asfloat(view_shifts.Load<uint>((min((min(_27408, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                                    uint _27420 = (((uint(_25621) << 8u) | uint(_25622)) * 48u) + 12u;
                                    uint _27421 = _27420 + _27418;
                                    uint _27438 = asuint(asfloat(table_lists.Load<uint>((min((((_161 + 96u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                                    uint _27439 = min(_27438, NULL_SLOT);
                                    uint _27448 = asuint(asfloat(view_shifts.Load<uint>((min((min(_27438, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                                    uint _27451 = ((asuint(asfloat(heap_ByteAddressBuffer(_27409).Load<uint>((min(((_27421 < _27418) ? _27420 : _27421), 2147483584u) >> 2u) * 4 + 0))) >> 16u) * 32u) + 24u;
                                    uint _27452 = _27451 + _27448;
                                    bool _27468 = _24842 ? false : (_27175 && (_27176 && (_27390 && (_27396 && (1u == (1u & (asuint(asfloat(heap_ByteAddressBuffer(_27439).Load<uint>((min(((_27452 < _27448) ? _27451 : _27452), 2147483584u) >> 2u) * 4 + 0))) >> 20u)))))));
                                    _27474 = (_223 ? (_24755 ? false : _27468) : (_24755 ? false : (_24834 && _27468))) ? 4294967295u : 0u;
                                }
                                bool _27475 = 4294967295u == _27474;
                                uint _35773;
                                uint _35774;
                                uint _35775;
                                if (_223 ? _27475 : (_24834 ? _27475 : true))
                                {
                                    _35773 = _27253;
                                    _35774 = _27256;
                                    _35775 = _27259;
                                }
                                else
                                {
                                    bool _27480 = !(0u != _27148);
                                    uint _27538;
                                    if (_223 ? _27480 : (_24834 ? _27480 : true))
                                    {
                                        _27538 = _27233 ? 1022739087u : 1036831949u;
                                    }
                                    else
                                    {
                                        uint _27491 = asuint(asfloat(table_lists.Load<uint>((min((((_161 + 640u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                                        uint _27492 = min(_27491, NULL_SLOT);
                                        uint _27501 = asuint(asfloat(view_shifts.Load<uint>((min((min(_27491, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                                        precise float _27502 = 1.0f - _27154;
                                        uint _27504 = _27148 * 48u;
                                        uint _27505 = _27504 + 36u;
                                        uint _27506 = _27505 + _27501;
                                        uint _27514 = _27504 + 40u;
                                        uint _27515 = _27514 + _27501;
                                        float _27522 = asfloat(heap_ByteAddressBuffer(_27492).Load<uint>((min(((_27515 < _27501) ? _27514 : _27515), 2147483584u) >> 2u) * 4 + 0));
                                        uint _27523 = _27504 + 44u;
                                        uint _27524 = _27523 + _27501;
                                        precise float _27532 = asfloat(heap_ByteAddressBuffer(_27492).Load<uint>((min(((_27506 < _27501) ? _27505 : _27506), 2147483584u) >> 2u) * 4 + 0)) * log2(_27502);
                                        precise float _27533 = asfloat(heap_ByteAddressBuffer(_27492).Load<uint>((min(((_27524 < _27501) ? _27523 : _27524), 2147483584u) >> 2u) * 4 + 0)) - _27522;
                                        precise float _27535 = exp2(_27532) * _27533;
                                        precise float _27536 = _27535 + _27522;
                                        _27538 = asuint(_27536);
                                    }
                                    precise float _27539 = (-0.0f) - _25179;
                                    float _27540 = asfloat(_27538);
                                    precise float _27541 = _27539 * _27540;
                                    precise float _27542 = _27541 + _25172;
                                    precise float _27544 = (-0.0f) - _25177;
                                    precise float _27545 = _27544 * _27540;
                                    precise float _27546 = _27545 + _25170;
                                    precise float _27548 = _25197 * _27540;
                                    precise float _27549 = _27548 + _25165;
                                    _35773 = asuint(_27542);
                                    _35774 = asuint(_27546);
                                    _35775 = asuint(_27549);
                                }
                                _27551 = _35773;
                                _27552 = _35774;
                                _27553 = _35775;
                            }
                            uint _27554 = _267 & 65535u;
                            uint _27560 = uint((uint64_t(_263) | (uint64_t(_27554) << 32ull)) >> 8ull);
                            bool _27561 = !_24842;
                            uint4 _27566 = WaveActiveBallot(_223 ? (_24755 ? false : _27561) : (_24755 ? false : (_24834 && _27561)));
                            precise float _27569 = (-140.0f) + _27180;
                            float _27570 = asfloat(_25183 ? asuint(_25243) : 0u);
                            precise float _27571 = _25173 + _27570;
                            uint _27572 = asuint(_27571);
                            uint _27573 = WaveReadLaneAt(_27560, firstbitlow(_27566.x));
                            precise float _27574 = 0.01666666753590106964111328125f * _27569;
                            float _27575 = clamp(_27574, 0.0f, 1.0f);
                            float _27576 = abs(_27159);
                            uint _27578 = asuint(_27576);
                            uint64_t _27586 = uint64_t(_27573) << 8ull;
                            precise float _27590 = (-2.0f) * _27575;
                            precise float _27591 = _27590 + 3.0f;
                            uint _27592 = uint(_27586) | 48u;
                            precise float _27593 = 1.0f / ((((1036831949u | _27578) & 2147483647u) == 0u) ? asfloat(1036831949u & _27578) : max(0.100000001490116119384765625f, _27576));
                            uint _27598 = min(((_27592 >> 16u) | ((uint(_27586 >> 32ull) & 255u) << 16u)), 2097151u);
                            uint _27601 = min((_27598 << 3u), 2147483584u) >> 2u;
                            float2 _27608 = asfloat(uint2(0u, 0u));
                            uint _27611 = asuint(_27608.x);
                            uint _27621 = min((_268 + _27611), NULL_SLOT);
                            uint _27630 = 1u;
                            precise float _27631 = _27575 * _27591;
                            precise float _27632 = _27575 * _27631;
                            uint _27633 = 516u | _27388;
                            precise float _27634 = 0.20000000298023223876953125f * _27593;
                            precise float _27635 = _27634 + _27570;
                            uint _27642 = countbits((WaveGetLaneIndex() >= 32u) ? 4294967295u : ((1u << (WaveGetLaneIndex() & 31u)) - 1u));
                            precise float _27643 = _27632 * (-5.0f);
                            precise float _27644 = _27643 + 8.5f;
                            precise float _27652 = _27635 + _27644;
                            bool _27653 = int(_27630) > int(0u);
                            precise float _27654 = ((((981668463u | _27572) & 2147483647u) == 0u) ? asfloat(981668463u & _27572) : max(0.001000000047497451305389404296875f, _27571)) + _27652;
                            bool _27655 = _24842 ? false : _27653;
                            bool _27659 = _223 ? (_24755 ? false : _27655) : (_24755 ? false : (_24834 && _27655));
                            uint4 _27660 = WaveActiveBallot(_27659);
                            uint _27661 = _27660.x;
                            bool _27662 = !_27653;
                            uint _31088;
                            uint _31089;
                            uint _31090;
                            uint _31091;
                            uint _31092;
                            uint _31093;
                            bool _35547;
                            bool _36598;
                            if (_223 ? _27662 : (_24834 ? _27662 : true))
                            {
                                _31088 = _24737;
                                _31089 = _24738;
                                _31090 = 1166016512u;
                                _31091 = 0u;
                                _31092 = 0u;
                                _31093 = 0u;
                                _36598 = _36595;
                                _35547 = true;
                            }
                            else
                            {
                                // site 3 (console E 0xc740, X 0xd650): the walk is a host ray query of scene0; the root load before
                                // it (header +48) is the constant 1. The header comment says what each value is.
                                {
                                    float3 rq_origin = float3(asfloat(_27551), asfloat(_27552), asfloat(_27553));
                                    float3 rq_direction = float3(_25720, _25723, _25729);
                                    float rq_tmin = max(_27654, 0.0f);
                                    float rq_tmax = asfloat(1166016512u);
                                    bool rq_hit = false;
                                    float rq_t = 0.0f;
                                    float2 rq_bary = 0.0f.xx;
                                    bool rq_front = false;
                                    uint rq_count = 0u;
                                    if ((rq_tmin < rq_tmax) && !isnan(_27654) && !any(isnan(rq_origin)) && !any(isnan(rq_direction)))
                                    {
                                        RayQuery<RAY_FLAG_ACCEPT_FIRST_HIT_AND_END_SEARCH | RAY_FLAG_SKIP_PROCEDURAL_PRIMITIVES> rq;
                                        RayDesc rq_ray = { rq_origin, rq_tmin, rq_direction, rq_tmax };
                                        rq.TraceRayInline(scene0, _27633, 0xA0u, rq_ray);
                                        while (rq.Proceed())
                                        {
                                            // the walk's stop (console 0xd57c): the lane leaves where 65535u > its count of passes fails
                                            if (!(65535u > rq_count))
                                            {
                                                rq.Abort();
                                                break;
                                            }
                                            rq_count = rq_count + 1u;
                                            // a non-opaque candidate: the body decides; its commit ends the walk (accept-first)
                                            if ((rq.CandidateType() == CANDIDATE_NON_OPAQUE_TRIANGLE) && site3_commits(rq.CandidateTriangleRayT(),
                                                rq.CandidateInstanceID(), rq.CandidateInstanceContributionToHitGroupIndex(), rq.CandidateGeometryIndex(), _161, _25723, _27552, _25729, _27553, _25720, _27551, _64))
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
                                    _31088 = rq_hit ? asuint(rq_bary.y) : _24737; // v15 BaryJ
                                    _31089 = rq_hit ? asuint(rq_bary.x) : _24738; // v16 BaryI
                                    _31090 = rq_hit ? asuint(rq_t) : 1166016512u; // v28 CommittedTOrEntry
                                    _31091 = rq_hit ? 1u : 0u; // v29 Hit
                                    _31092 = rq_count; // v30 count
                                    _31093 = rq_hit ? 1u : 0u; // v31 Instance
                                    _36598 = _36595; // as at a walk left normally
                                    _35547 = true; // as at a walk left normally
                                }
                            }
                            uint _35657;
                            uint _35659;
                            uint _35661;
                            uint _35663;
                            bool _36622;
                            if (_35547)
                            {
                                bool _31097 = 0u != _31091;
                                bool _31099 = 65534u < _31092;
                                bool _31100 = 0u != (_31097 ? ((4u > (4u & _31091)) ? 1u : 2u) : 0u);
                                uint _31370;
                                uint _31371;
                                uint _31372;
                                uint _31373;
                                uint _31374;
                                uint _31375;
                                if (_31099 ? false : (!_31100))
                                {
                                    _31370 = 0u;
                                    _31371 = 0u;
                                    _31372 = 0u;
                                    _31373 = 0u;
                                    _31374 = 0u;
                                    _31375 = 3296329728u;
                                }
                                else
                                {
                                    uint64_t _31107 = uint64_t(_31093 >> 3u) << 6ull;
                                    uint _31108 = uint(_31107);
                                    uint _31111 = _31108 + (_263 & 4294967040u);
                                    bool _31112 = _31111 < _31108;
                                    bool _31118 = 0u != _31093;
                                    uint _31119 = 52u | _31111;
                                    uint _31122 = ((((_27554 & 255u) + uint(_31107 >> 32ull)) + uint(_31099 ? _31112 : (_31100 && _31112))) & 255u) << 16u;
                                    uint _31124 = min(((_31119 >> 16u) | _31122), 2097151u);
                                    uint _31127 = min((_31124 << 3u), 2147483584u) >> 2u;
                                    float2 _31134 = asfloat(uint2(0u, 0u));
                                    uint _31137 = asuint(_31134.x);
                                    uint _31147 = min((_268 + _31137), NULL_SLOT);
                                    uint _31154 = rt_contribution;
                                    bool _31159 = _31118 ? (!_31097) : true;
                                    bool _31161 = _31099 ? _31159 : (_31100 ? _31159 : true);
                                    uint _31257;
                                    if (_31161)
                                    {
                                        _31257 = 0u;
                                    }
                                    else
                                    {
                                        uint _31162 = 60u | _31111;
                                        uint _31166 = min(((_31162 >> 16u) | _31122), 2097151u);
                                        uint _31169 = min((_31166 << 3u), 2147483584u) >> 2u;
                                        float2 _31176 = asfloat(uint2(0u, 0u));
                                        uint _31179 = asuint(_31176.x);
                                        uint _31189 = min((_268 + _31179), NULL_SLOT);
                                        uint _31196 = 0u;
                                        uint64_t _31200 = uint64_t(_31091 >> 3u) << 6ull;
                                        uint64_t _31205 = uint64_t(asuint(asfloat(_31196))) << 8ull;
                                        uint _31206 = uint(_31205);
                                        uint _31209 = _31206 + uint(_31200);
                                        bool _31212 = _31118 && (_31097 && (_31209 < _31206));
                                        uint _31218 = 48u | _31209;
                                        uint _31223 = min(((_31218 >> 16u) | ((((uint(_31205 >> 32ull) + uint(_31200 >> 32ull)) + uint(_31099 ? _31212 : (_31100 && _31212))) & 255u) << 16u)), 2097151u);
                                        uint _31226 = min((_31223 << 3u), 2147483584u) >> 2u;
                                        float2 _31233 = asfloat(uint2(0u, 0u));
                                        uint _31236 = asuint(_31233.x);
                                        uint _31246 = min((_268 + _31236), NULL_SLOT);
                                        _31257 = asuint(asfloat((rt_geometry << 8u))) >> 8u;
                                    }
                                    uint _31258 = _31257 + (16383u & asuint(asfloat(_31154)));
                                    uint _35666;
                                    uint _35667;
                                    uint _35668;
                                    uint _35669;
                                    uint _35671;
                                    if (_31161)
                                    {
                                        _35666 = _31088;
                                        _35667 = _31089;
                                        _35668 = _31258;
                                        _35669 = 4294967295u;
                                        _35671 = _31090;
                                    }
                                    else
                                    {
                                        uint _31259 = 60u | _31111;
                                        uint _31260 = 7u & _31091;
                                        uint _31263 = min(((_31259 >> 16u) | _31122), 2097151u);
                                        uint _31266 = min((_31263 << 3u), 2147483584u) >> 2u;
                                        float2 _31273 = asfloat(uint2(0u, 0u));
                                        uint _31276 = asuint(_31273.x);
                                        uint _31286 = min((_268 + _31276), NULL_SLOT);
                                        uint _31293 = 0u;
                                        uint64_t _31301 = uint64_t(_31091 >> 3u) << 6ull;
                                        bool _31306 = _31118 && (_31097 && (2u > _31260));
                                        uint _31309 = (_31099 ? _31306 : (_31100 && _31306)) ? ((_31260 << 2u) + 52u) : 52u;
                                        uint _31310 = _31309 + uint(_31301);
                                        uint64_t _31313 = uint64_t(asuint(asfloat(_31293))) << 8ull;
                                        bool _31318 = _31118 && (_31097 && (_31310 < _31309));
                                        uint _31323 = _31310 + uint(_31313);
                                        bool _31326 = _31118 && (_31097 && (_31323 < _31310));
                                        uint _31336 = min(((_31323 >> 16u) | (((((uint(_31301 >> 32ull) + uint(_31099 ? _31318 : (_31100 && _31318))) + uint(_31313 >> 32ull)) + uint(_31099 ? _31326 : (_31100 && _31326))) & 255u) << 16u)), 2097151u);
                                        uint _31339 = min((_31336 << 3u), 2147483584u) >> 2u;
                                        float2 _31346 = asfloat(uint2(0u, 0u));
                                        uint _31349 = asuint(_31346.x);
                                        uint _31359 = min((_268 + _31349), NULL_SLOT);
                                        _35666 = _31088;
                                        _35667 = _31089;
                                        _35668 = _31258;
                                        _35669 = asuint(asfloat(rt_primitive));
                                        _35671 = _31090;
                                    }
                                    _31370 = _35666;
                                    _31371 = _35667;
                                    _31372 = _35668;
                                    _31373 = _35669;
                                    _31374 = 4294967295u;
                                    _31375 = _35671;
                                }
                                uint _35656;
                                uint _35658;
                                uint _35660;
                                uint _35662;
                                if (4294967295u == _31374)
                                {
                                    uint _31380 = min((((_161 + 256u) >> 5u) << 2u), 2147483584u);
                                    uint _31385 = asuint(asfloat(table_lists.Load<uint>((_31380 >> 2u) * 4 + 0)));
                                    uint _31386 = min(_31385, NULL_SLOT);
                                    uint _31395 = asuint(asfloat(view_shifts.Load<uint>((min((min(_31385, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                                    uint _31400 = asuint(asfloat(table_lists.Load<uint>((_17860 >> 2u) * 4 + 0)));
                                    uint _31401 = min(_31400, NULL_SLOT);
                                    uint _31410 = asuint(asfloat(view_shifts.Load<uint>((min((min(_31400, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                                    uint _31411 = _31372 * 116u;
                                    uint _31412 = _31411 + 8u;
                                    uint _31413 = _31412 + _31395;
                                    uint _31422 = _31411 + _31395;
                                    uint _31431 = 1808u + _31410;
                                    uint _32032;
                                    if (asuint(asfloat(heap_ByteAddressBuffer(_31401).Load<uint>((min(((_31431 < _31410) ? 1808u : _31431), 2147483584u) >> 2u) * 4 + 0))) == asuint(asfloat(heap_ByteAddressBuffer(_31386).Load<uint>((min(((_31413 < _31395) ? _31412 : _31413), 2147483584u) >> 2u) * 4 + 0))))
                                    {
                                        uint _31445 = asuint(asfloat(table_lists.Load<uint>((_31380 >> 2u) * 4 + 0)));
                                        uint _31446 = min(_31445, NULL_SLOT);
                                        uint _31455 = asuint(asfloat(view_shifts.Load<uint>((min((min(_31445, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                                        uint _31456 = _31411 + 4u;
                                        uint _31457 = _31456 + _31455;
                                        uint _35665;
                                        if (0u == (8u & asuint(asfloat(heap_ByteAddressBuffer(_31446).Load<uint>((min(((_31457 < _31455) ? _31456 : _31457), 2147483584u) >> 2u) * 4 + 0)))))
                                        {
                                            uint _31472 = asuint(asfloat(table_lists.Load<uint>((_31380 >> 2u) * 4 + 0)));
                                            uint _31473 = min(_31472, NULL_SLOT);
                                            uint _31482 = asuint(asfloat(view_shifts.Load<uint>((min((min(_31472, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                                            uint _31483 = _31411 + 20u;
                                            uint _31484 = _31483 + _31482;
                                            uint _31492 = asuint(asfloat(heap_ByteAddressBuffer(_31473).Load<uint>((min(((_31484 < _31482) ? _31483 : _31484), 2147483584u) >> 2u) * 4 + 0)));
                                            bool _31493 = 0u == _31492;
                                            uint _31583;
                                            uint _31584;
                                            uint _31585;
                                            uint _31586;
                                            uint _31587;
                                            uint _31588;
                                            if (_31493)
                                            {
                                                uint _31498 = asuint(asfloat(table_lists.Load<uint>((_31380 >> 2u) * 4 + 0)));
                                                uint _31499 = min(_31498, NULL_SLOT);
                                                uint _31508 = asuint(asfloat(view_shifts.Load<uint>((min((min(_31498, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                                                uint _31509 = _31411 + 88u;
                                                uint _31510 = _31509 + _31508;
                                                uint _31518 = asuint(asfloat(heap_ByteAddressBuffer(_31499).Load<uint>((min(((_31510 < _31508) ? _31509 : _31510), 2147483584u) >> 2u) * 4 + 0)));
                                                uint _31521 = _31518 >> 9u;
                                                uint _31522 = _31518 >> 18u;
                                                float _31525 = float(510u & _31518);
                                                float _31532 = float(510u & _31521);
                                                float _31535 = exp2(float(int((_31518 >> 27u) - 24u)));
                                                float _31536 = asfloat((1u == (1u & _31518)) ? 3212836864u : 1065353216u);
                                                precise float _31537 = _31536 * _31525;
                                                float _31541 = ((_31536 == 0.0f) || (_31525 == 0.0f)) ? 0.0f : _31537;
                                                float _31544 = float(510u & _31522);
                                                float _31546 = asfloat((1u == (1u & _31521)) ? 3212836864u : 1065353216u);
                                                precise float _31547 = _31546 * _31532;
                                                float _31551 = ((_31546 == 0.0f) || (_31532 == 0.0f)) ? 0.0f : _31547;
                                                precise float _31552 = _31541 * _31535;
                                                bool _31554 = _31535 == 0.0f;
                                                float _31556 = ((_31541 == 0.0f) || _31554) ? 0.0f : _31552;
                                                uint _31557 = (1u == (1u & _31522)) ? 3212836864u : 1065353216u;
                                                precise float _31558 = _31551 * _31535;
                                                float _31561 = ((_31551 == 0.0f) || _31554) ? 0.0f : _31558;
                                                precise float _31563 = _31556 * _31556;
                                                float _31566 = asfloat(_31557);
                                                precise float _31567 = _31566 * _31544;
                                                float _31571 = ((_31566 == 0.0f) || (_31544 == 0.0f)) ? 0.0f : _31567;
                                                precise float _31574 = _31571 * _31535;
                                                float _31577 = ((_31571 == 0.0f) || _31554) ? 0.0f : _31574;
                                                _31583 = asuint(clamp(sqrt(mad(_31577, _31577, mad(_31561, _31561, (_31556 == 0.0f) ? 0.0f : _31563))), 0.0f, 1.0f));
                                                _31584 = asuint(_31577);
                                                _31585 = asuint(_31561);
                                                _31586 = _31557;
                                                _31587 = asuint(_31544);
                                                _31588 = asuint(_31571);
                                            }
                                            else
                                            {
                                                _31583 = 1065353216u;
                                                _31584 = _31370;
                                                _31585 = _31371;
                                                _31586 = _31372;
                                                _31587 = _31492;
                                                _31588 = _31373;
                                            }
                                            uint _35664;
                                            if (_31493)
                                            {
                                                _35664 = _31583;
                                            }
                                            else
                                            {
                                                uint _31593 = asuint(asfloat(table_lists.Load<uint>((_31380 >> 2u) * 4 + 0)));
                                                uint _31594 = min(_31593, NULL_SLOT);
                                                uint _31603 = asuint(asfloat(view_shifts.Load<uint>((min((min(_31593, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                                                float _31604 = asfloat(_31585);
                                                precise float _31605 = 1.0f - _31604;
                                                float _31606 = asfloat(_31584);
                                                precise float _31607 = _31605 - _31606;
                                                uint _31608 = _31586 * 116u;
                                                uint _31609 = _31608 + 12u;
                                                uint _31610 = _31609 + _31603;
                                                uint _31619 = _31608 + 24u;
                                                uint _31620 = _31619 + _31603;
                                                uint _31628 = asuint(asfloat(heap_ByteAddressBuffer(_31594).Load<uint>((min(((_31620 < _31603) ? _31619 : _31620), 2147483584u) >> 2u) * 4 + 0)));
                                                uint _31629 = asuint(asfloat(heap_ByteAddressBuffer(_31594).Load<uint>((min(((_31610 < _31603) ? _31609 : _31610), 2147483584u) >> 2u) * 4 + 0))) << 5u;
                                                bool _31630 = int(0u) > int(_31628);
                                                uint _31779;
                                                uint _31780;
                                                uint _31781;
                                                uint _31782;
                                                if (_31630)
                                                {
                                                    uint _31632 = min((_31629 >> 5u), TITLE_LIMIT);
                                                    uint _31633 = min(_31632, NULL_SLOT);
                                                    uint _31637 = min((min(_31632, 2097151u) << 2u), 2147483584u);
                                                    uint _31644 = min(asuint(asfloat(view_shifts.Load<uint>((_31637 >> 2u) * 4 + 0))), 2147483584u) >> 2u;
                                                    float2 _31651 = asfloat(uint2(heap_ByteAddressBuffer(NonUniformResourceIndex(_31633)).Load<uint>(_31644 * 4 + 0), heap_ByteAddressBuffer(NonUniformResourceIndex(_31633)).Load<uint>((_31644 + 1u) * 4 + 0)));
                                                    uint _31658 = ((asuint(_31651.x) << 4u) & 2097136u) | 12u;
                                                    uint _31660 = (_31588 << 2u) + _31658;
                                                    uint _31665 = asuint(asfloat(view_shifts.Load<uint>((_31637 >> 2u) * 4 + 0)));
                                                    uint _31666 = _31660 + _31665;
                                                    uint _31674 = asuint(asfloat(heap_ByteAddressBuffer(NonUniformResourceIndex(_31633)).Load<uint>((min(((_31666 < _31665) ? _31660 : _31666), 2147483584u) >> 2u) * 4 + 0)));
                                                    uint _31681 = asuint(asfloat(view_shifts.Load<uint>((_31637 >> 2u) * 4 + 0)));
                                                    uint _31682 = 12u + (32752u & (_31674 >> 17u));
                                                    uint _31683 = _31682 + _31681;
                                                    uint _31687 = min(((_31683 < _31681) ? _31682 : _31683), 2147483584u) >> 2u;
                                                    float2 _31694 = asfloat(uint2(heap_ByteAddressBuffer(NonUniformResourceIndex(_31633)).Load<uint>(_31687 * 4 + 0), heap_ByteAddressBuffer(NonUniformResourceIndex(_31633)).Load<uint>((_31687 + 1u) * 4 + 0)));
                                                    uint _31707 = (_31658 + (asuint(_31651.y) << 2u)) + ((((asuint(_31694.x) << 2u) & 65536u) | (65535u & asuint(_31694.y))) << 1u);
                                                    uint _31709 = _31707 + (254u & (_31674 << 1u));
                                                    uint _31710 = 2147483644u & _31709;
                                                    uint _31715 = asuint(asfloat(view_shifts.Load<uint>((_31637 >> 2u) * 4 + 0)));
                                                    uint _31716 = _31710 + _31715;
                                                    uint _31724 = asuint(asfloat(heap_ByteAddressBuffer(NonUniformResourceIndex(_31633)).Load<uint>((min(((_31716 < _31715) ? _31710 : _31716), 2147483584u) >> 2u) * 4 + 0)));
                                                    uint _31731 = _31707 + (254u & (_31674 >> 6u));
                                                    uint _31734 = 2147483644u & _31731;
                                                    uint _31739 = asuint(asfloat(view_shifts.Load<uint>((_31637 >> 2u) * 4 + 0)));
                                                    uint _31740 = _31734 + _31739;
                                                    uint _31748 = asuint(asfloat(heap_ByteAddressBuffer(NonUniformResourceIndex(_31633)).Load<uint>((min(((_31740 < _31739) ? _31734 : _31740), 2147483584u) >> 2u) * 4 + 0)));
                                                    uint _31755 = _31707 + (254u & (_31674 >> 13u));
                                                    uint _31757 = 2147483644u & _31755;
                                                    uint _31763 = asuint(asfloat(view_shifts.Load<uint>((_31637 >> 2u) * 4 + 0)));
                                                    uint _31764 = _31757 + _31763;
                                                    uint _31772 = asuint(asfloat(heap_ByteAddressBuffer(NonUniformResourceIndex(_31633)).Load<uint>((min(((_31764 < _31763) ? _31757 : _31764), 2147483584u) >> 2u) * 4 + 0)));
                                                    uint _31776 = 1u & (_31755 >> 1u);
                                                    _31779 = _31776;
                                                    _31780 = (1u == (1u & (_31709 >> 1u))) ? (_31724 >> 16u) : (65535u & _31724);
                                                    _31781 = (1u == _31776) ? (_31772 >> 16u) : (65535u & _31772);
                                                    _31782 = (1u == (1u & (_31731 >> 1u))) ? (_31748 >> 16u) : (65535u & _31748);
                                                }
                                                else
                                                {
                                                    _31779 = _31629;
                                                    _31780 = _31588;
                                                    _31781 = _31628;
                                                    _31782 = _31374;
                                                }
                                                uint _31806;
                                                uint _31807;
                                                uint _31808;
                                                if (_31630)
                                                {
                                                    _31806 = _31780;
                                                    _31807 = _31781;
                                                    _31808 = _31782;
                                                }
                                                else
                                                {
                                                    uint _31786 = (2147483647u & _31781) + ((_31780 << 1u) + _31780);
                                                    uint _31789 = min(min((_31779 >> 5u), TITLE_LIMIT), NULL_SLOT);
                                                    _31806 = asuint(heap_Buffer_float4(NonUniformResourceIndex(_31789)).Load(min(_31786, 134217727u)).x);
                                                    _31807 = asuint(heap_Buffer_float4(NonUniformResourceIndex(_31789)).Load(min((2u + _31786), 134217727u)).x);
                                                    _31808 = asuint(heap_Buffer_float4(NonUniformResourceIndex(_31789)).Load(min((1u + _31786), 134217727u)).x);
                                                }
                                                uint _31813 = asuint(asfloat(table_lists.Load<uint>((_31380 >> 2u) * 4 + 0)));
                                                uint _31814 = min(_31813, NULL_SLOT);
                                                uint _31823 = asuint(asfloat(view_shifts.Load<uint>((min((min(_31813, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                                                uint _31824 = _31608 + 28u;
                                                uint _31825 = _31824 + _31823;
                                                uint _31829 = min(((_31825 < _31823) ? _31824 : _31825), 2147483584u) >> 2u;
                                                float2 _31836 = asfloat(uint2(heap_ByteAddressBuffer(_31814).Load<uint>(_31829 * 4 + 0), heap_ByteAddressBuffer(_31814).Load<uint>((_31829 + 1u) * 4 + 0)));
                                                uint _31838 = asuint(_31836.x);
                                                uint _31840 = asuint(_31836.y);
                                                uint _31847 = min(min(((_31587 << 5u) >> 5u), TITLE_LIMIT), NULL_SLOT);
                                                uint _31853 = asuint(heap_Buffer_float4(NonUniformResourceIndex(_31847)).Load(min((1u + ((_31806 + _31838) * _31840)), 134217727u)).x);
                                                uint _31856 = _31853 >> 9u;
                                                uint _31857 = _31853 >> 18u;
                                                float _31867 = float(510u & _31853);
                                                float _31869 = exp2(float(int((_31853 >> 27u) - 24u)));
                                                float _31871 = float(510u & _31856);
                                                float _31872 = float(510u & _31857);
                                                precise float _31876 = _31869 * _31607;
                                                float _31880 = ((_31869 == 0.0f) || (_31607 == 0.0f)) ? 0.0f : _31876;
                                                precise float _31882 = _31880 * _31872;
                                                bool _31883 = _31880 == 0.0f;
                                                float _31886 = (_31883 || (_31872 == 0.0f)) ? 0.0f : _31882;
                                                precise float _31887 = _31880 * _31867;
                                                float _31890 = (_31883 || (_31867 == 0.0f)) ? 0.0f : _31887;
                                                precise float _31891 = _31880 * _31871;
                                                float _31894 = (_31883 || (_31871 == 0.0f)) ? 0.0f : _31891;
                                                float _31895 = asfloat((1u == (1u & _31857)) ? 3212836864u : 1065353216u);
                                                precise float _31896 = _31886 * _31895;
                                                float _31901 = asfloat((1u == (1u & _31853)) ? 3212836864u : 1065353216u);
                                                precise float _31902 = _31890 * _31901;
                                                float _31907 = asfloat((1u == (1u & _31856)) ? 3212836864u : 1065353216u);
                                                precise float _31908 = _31894 * _31907;
                                                uint _31917 = asuint(heap_Buffer_float4(NonUniformResourceIndex(_31847)).Load(min((1u + ((_31808 + _31838) * _31840)), 134217727u)).x);
                                                uint _31920 = _31917 >> 18u;
                                                uint _31921 = _31917 >> 9u;
                                                float _31933 = exp2(float(int((_31917 >> 27u) - 24u)));
                                                float _31935 = float(510u & _31917);
                                                float _31936 = float(510u & _31921);
                                                float _31937 = float(510u & _31920);
                                                precise float _31940 = _31933 * _31604;
                                                float _31944 = ((_31933 == 0.0f) || (_31604 == 0.0f)) ? 0.0f : _31940;
                                                precise float _31946 = _31944 * _31935;
                                                bool _31947 = _31944 == 0.0f;
                                                precise float _31951 = _31944 * _31936;
                                                precise float _31955 = _31944 * _31937;
                                                uint _31969 = asuint(heap_Buffer_float4(NonUniformResourceIndex(_31847)).Load(min((1u + ((_31807 + _31838) * _31840)), 134217727u)).x);
                                                uint _31972 = _31969 >> 9u;
                                                uint _31973 = _31969 >> 18u;
                                                float _31976 = float(510u & _31969);
                                                float _31982 = float(510u & _31972);
                                                float _31985 = exp2(float(int((_31969 >> 27u) - 24u)));
                                                float _31987 = float(510u & _31973);
                                                precise float _31990 = _31985 * _31606;
                                                float _31994 = ((_31985 == 0.0f) || (_31606 == 0.0f)) ? 0.0f : _31990;
                                                precise float _31995 = _31994 * _31976;
                                                bool _31996 = _31994 == 0.0f;
                                                precise float _32000 = _31994 * _31982;
                                                precise float _32004 = _31994 * _31987;
                                                float _32009 = mad((_31996 || (_31976 == 0.0f)) ? 0.0f : _31995, asfloat((1u == (1u & _31969)) ? 3212836864u : 1065353216u), mad((_31947 || (_31935 == 0.0f)) ? 0.0f : _31946, asfloat((1u == (1u & _31917)) ? 3212836864u : 1065353216u), ((_31890 == 0.0f) || (_31901 == 0.0f)) ? 0.0f : _31902));
                                                float _32012 = mad((_31996 || (_31982 == 0.0f)) ? 0.0f : _32000, asfloat((1u == (1u & _31972)) ? 3212836864u : 1065353216u), mad((_31947 || (_31936 == 0.0f)) ? 0.0f : _31951, asfloat((1u == (1u & _31921)) ? 3212836864u : 1065353216u), ((_31894 == 0.0f) || (_31907 == 0.0f)) ? 0.0f : _31908));
                                                precise float _32013 = 20.0f * _32009;
                                                float _32015 = (_32009 == 0.0f) ? 0.0f : _32013;
                                                float _32017 = mad((_31996 || (_31987 == 0.0f)) ? 0.0f : _32004, asfloat((1u == (1u & _31973)) ? 3212836864u : 1065353216u), mad((_31947 || (_31937 == 0.0f)) ? 0.0f : _31955, asfloat((1u == (1u & _31920)) ? 3212836864u : 1065353216u), ((_31886 == 0.0f) || (_31895 == 0.0f)) ? 0.0f : _31896));
                                                precise float _32018 = 20.0f * _32012;
                                                float _32020 = (_32012 == 0.0f) ? 0.0f : _32018;
                                                precise float _32021 = _32015 * _32015;
                                                precise float _32024 = 20.0f * _32017;
                                                float _32026 = (_32017 == 0.0f) ? 0.0f : _32024;
                                                _35664 = asuint(clamp(sqrt(mad(_32026, _32026, mad(_32020, _32020, (_32015 == 0.0f) ? 0.0f : _32021))), 0.0f, 1.0f));
                                            }
                                            _35665 = _35664;
                                        }
                                        else
                                        {
                                            _35665 = 1065353216u;
                                        }
                                        _32032 = _35665;
                                    }
                                    else
                                    {
                                        _32032 = 0u;
                                    }
                                    uint _32033 = 23u & asuint(asfloat(heap_ByteAddressBuffer(_31386).Load<uint>((min(((_31422 < _31395) ? _31411 : _31422), 2147483584u) >> 2u) * 4 + 0)));
                                    _35656 = _32033;
                                    _35658 = _31375;
                                    _35660 = 0u;
                                    _35662 = (3u != _32033) ? _32032 : 0u;
                                }
                                else
                                {
                                    _35656 = _31088;
                                    _35658 = _31375;
                                    _35660 = 1065353216u;
                                    _35662 = 0u;
                                }
                                _35657 = _35656;
                                _35659 = _35658;
                                _35661 = _35660;
                                _35663 = _35662;
                                _36622 = true;
                            }
                            else
                            {
                                _35657 = _186;
                                _35659 = _186;
                                _35661 = _186;
                                _35663 = _186;
                                _36622 = false;
                            }
                            _32039 = _35657;
                            _32040 = _35659;
                            _32041 = _35661;
                            _32042 = _35663;
                            _36599 = _36598;
                            _35545 = _36622;
                        }
                        else
                        {
                            _32039 = _24737;
                            _32040 = 0u;
                            _32041 = 0u;
                            _32042 = 0u;
                            _36599 = _36595;
                            _35545 = true;
                        }
                        uint _35654;
                        uint _35655;
                        bool _36620;
                        if (_35545)
                        {
                            bool _32043 = !_24834;
                            float _32044 = asfloat(_32040);
                            precise float _32045 = _24770 * _32044;
                            uint _32051 = _32043 ? asuint(((_24770 == 0.0f) || (_32044 == 0.0f)) ? 0.0f : _32045) : _32039;
                            _35654 = _32043 ? uint(_24834 ? false : (uint(countbits(WaveActiveBallot(_24834 ? false : (asfloat(_32042) > asfloat(_32043 ? asuint((((1028443341u | _32051) & 2147483647u) == 0u) ? asfloat(1028443341u & _32051) : max(0.0500000007450580596923828125f, asfloat(_32051))) : _32039))).x) != 0u) != 0u)) : _24841;
                            _35655 = _32041;
                            _36620 = true;
                        }
                        else
                        {
                            _35654 = _186;
                            _35655 = _186;
                            _36620 = false;
                        }
                        _32075 = _35654;
                        _32076 = _35655;
                        _36600 = _36599;
                        _35543 = _36620;
                    }
                    if (_35543)
                    {
                        bool _32085 = 0.0f <= _24771;
                        float4 _32086 = heap_Texture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((_17824 >> 2u) * 4 + 0))), NULL_SLOT)).Load(int3(uint2(_245, _246), 0u));
                        float _32088 = _32086.y;
                        float _32089 = _32086.z;
                        float _32090 = _32086.w;
                        uint _32095 = asuint(asfloat(table_lists.Load<uint>((_137 >> 2u) * 4 + 0)));
                        uint _32096 = min(_32095, NULL_SLOT);
                        uint _32105 = asuint(asfloat(view_shifts.Load<uint>((min((min(_32095, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                        uint _32106 = 28u + _32105;
                        uint _32110 = min(((_32106 < _32105) ? 28u : _32106), 2147483584u) >> 2u;
                        float3 _32120 = asfloat(uint3(heap_ByteAddressBuffer(_32096).Load<uint>(_32110 * 4 + 0), heap_ByteAddressBuffer(_32096).Load<uint>((_32110 + 1u) * 4 + 0), heap_ByteAddressBuffer(_32096).Load<uint>((_32110 + 2u) * 4 + 0)));
                        float _32121 = _32120.x;
                        float _32122 = _32120.y;
                        float _32123 = _32120.z;
                        uint _32124 = 16u + _32105;
                        uint _32128 = min(((_32124 < _32105) ? 16u : _32124), 2147483584u) >> 2u;
                        float3 _32138 = asfloat(uint3(heap_ByteAddressBuffer(_32096).Load<uint>(_32128 * 4 + 0), heap_ByteAddressBuffer(_32096).Load<uint>((_32128 + 1u) * 4 + 0), heap_ByteAddressBuffer(_32096).Load<uint>((_32128 + 2u) * 4 + 0)));
                        float _32139 = _32138.x;
                        float _32140 = _32138.y;
                        float _32141 = _32138.z;
                        uint _32142 = 40u + _32105;
                        uint _32146 = min(((_32142 < _32105) ? 40u : _32142), 2147483584u) >> 2u;
                        float3 _32156 = asfloat(uint3(heap_ByteAddressBuffer(_32096).Load<uint>(_32146 * 4 + 0), heap_ByteAddressBuffer(_32096).Load<uint>((_32146 + 1u) * 4 + 0), heap_ByteAddressBuffer(_32096).Load<uint>((_32146 + 2u) * 4 + 0)));
                        float _32157 = _32156.x;
                        float _32158 = _32156.y;
                        float _32159 = _32156.z;
                        precise float _32172 = 255.0f * _32088;
                        precise float _32175 = 255.0f * _32089;
                        precise float _32178 = 255.0f * _32090;
                        uint _32185 = (uint((_32089 == 0.0f) ? 0.0f : _32175) << 8u) | uint((_32088 == 0.0f) ? 0.0f : _32172);
                        float _32195 = mad(0.0004884005174972116947174072265625f, float(4095u & _32185), -1.0f);
                        float _32198 = mad(0.0004884005174972116947174072265625f, float((((uint((_32090 == 0.0f) ? 0.0f : _32178) << 16u) | _32185) >> 12u) & 4095u), -1.0f);
                        precise float _32200 = 1.0f - abs(_32195);
                        precise float _32203 = _32200 - abs(_32198);
                        precise float _32204 = (-0.0f) - _32203;
                        float _32210 = clamp(((asuint(_32204) & 2147483647u) == 0u) ? _32204 : max(_32204, _32204), 0.0f, 1.0f);
                        precise float _32212 = (-0.0f) - _32210;
                        bool _32215 = 3u == (7u & asuint(heap_Texture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((_287 >> 2u) * 4 + 0))), NULL_SLOT)).Load(int3(uint2(_245, _246), 0u)).y));
                        precise float _32216 = ((0.0f <= _32198) ? _32212 : _32210) + _32198;
                        bool _32219 = 0u != _32075;
                        precise float _32220 = ((0.0f <= _32195) ? _32212 : _32210) + _32195;
                        precise float _32221 = _32216 * _32216;
                        bool _32222 = _32216 == 0.0f;
                        float _32224 = mad(_18086, _32121, mad(_17850, _32122, _32123));
                        uint _32227 = (WaveGetLaneIndex() & 3u) << 1u;
                        uint _32230 = WaveGetLaneIndex() & 4294967292u;
                        uint _32231 = _32230 | ((27u >> _32227) & 3u);
                        uint _32232 = WaveReadLaneAt(_24739, _32231);
                        float _32235 = rsqrt(mad(_32203, _32203, mad(_32220, _32220, _32222 ? 0.0f : _32221)));
                        precise float _32236 = _32216 * _32235;
                        bool _32237 = _32235 == 0.0f;
                        float _32239 = (_32222 || _32237) ? 0.0f : _32236;
                        precise float _32240 = _32220 * _32235;
                        precise float _32244 = _32235 * _32203;
                        precise float _32248 = 1.0f / _17459;
                        uint _32249 = _32219 ? 0u : 1065353216u;
                        precise float _32250 = _32224 * _32239;
                        uint _32257 = _32230 | ((177u >> _32227) & 3u);
                        uint _32258 = WaveReadLaneAt(_24739, _32257);
                        uint _32259 = WaveReadLaneAt(_32249, _32231);
                        uint _32263 = _32230 | ((78u >> _32227) & 3u);
                        uint _32264 = WaveReadLaneAt(_24739, _32263);
                        precise float _32265 = _24772 * _32248;
                        uint _32271 = WaveReadLaneAt(_32249, _32257);
                        precise float _32273 = 1.0f - abs(mad(mad(_18086, _32157, mad(_17850, _32158, _32159)), (_32237 || (_32203 == 0.0f)) ? 0.0f : _32244, mad(mad(_18086, _32139, mad(_17850, _32140, _32141)), ((_32220 == 0.0f) || _32237) ? 0.0f : _32240, ((_32224 == 0.0f) || (_32239 == 0.0f)) ? 0.0f : _32250)));
                        precise float _32274 = _32273 * _32273;
                        float _32276 = (_32273 == 0.0f) ? 0.0f : _32274;
                        uint _32281 = WaveReadLaneAt(_32249, _32263);
                        uint _32282 = _32215 ? 1092616192u : asuint(mad(5.0f, _32276, 1.0f));
                        uint4 _32284 = WaveActiveBallot(_32085);
                        uint _32286 = countbits(_32284.x);
                        uint _32303;
                        if (_32286 != 0u)
                        {
                            precise float _32290 = 1.0f / (((_24772 == 0.0f) || (_32248 == 0.0f)) ? 0.0f : _32265);
                            precise float _32292 = 1.0f / float(_32286 & 255u);
                            float _32295 = WaveActiveSum(asfloat(_32085 ? asuint(_32290) : 0u));
                            precise float _32296 = _32295 * _32292;
                            precise float _32301 = 1.0f / (((_32295 == 0.0f) || (_32292 == 0.0f)) ? 0.0f : _32296);
                            _32303 = asuint(_32301);
                        }
                        else
                        {
                            _32303 = 0u;
                        }
                        uint _32307 = min((((_104 + 160u) >> 5u) << 2u), 2147483584u);
                        uint _32309 = (_17422 || _24745) ? 1065353216u : 1082130432u;
                        uint _32958;
                        uint _32959;
                        if (_32219)
                        {
                            _32958 = 0u;
                            _32959 = _24739;
                        }
                        else
                        {
                            uint _32329 = asuint(asfloat(table_lists.Load<uint>((min(((_104 >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                            uint _32330 = min(_32329, NULL_SLOT);
                            uint _32339 = asuint(asfloat(view_shifts.Load<uint>((min((min(_32329, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                            uint _32344 = asuint(asfloat(table_lists.Load<uint>((_137 >> 2u) * 4 + 0)));
                            uint _32345 = min(_32344, NULL_SLOT);
                            uint _32354 = asuint(asfloat(view_shifts.Load<uint>((min((min(_32344, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                            float4 _32355 = heap_Texture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((min((((_104 + 256u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0))), NULL_SLOT)).Load(int3(uint2(_245, _246), 0u));
                            uint _32359 = 272u + _32339;
                            uint _32367 = 276u + _32339;
                            uint _32375 = 280u + _32339;
                            uint _32383 = 68u + _32354;
                            float _32390 = asfloat(heap_ByteAddressBuffer(_32345).Load<uint>((min(((_32383 < _32354) ? 68u : _32383), 2147483584u) >> 2u) * 4 + 0));
                            uint _32391 = 72u + _32354;
                            float _32398 = asfloat(heap_ByteAddressBuffer(_32345).Load<uint>((min(((_32391 < _32354) ? 72u : _32391), 2147483584u) >> 2u) * 4 + 0));
                            uint _32399 = 76u + _32354;
                            float _32406 = asfloat(heap_ByteAddressBuffer(_32345).Load<uint>((min(((_32399 < _32354) ? 76u : _32399), 2147483584u) >> 2u) * 4 + 0));
                            uint _32407 = 80u + _32354;
                            float _32414 = asfloat(heap_ByteAddressBuffer(_32345).Load<uint>((min(((_32407 < _32354) ? 80u : _32407), 2147483584u) >> 2u) * 4 + 0));
                            precise float _32415 = 1.0f / _32390;
                            precise float _32416 = 1.0f / _32398;
                            precise float _32417 = _32355.x + _249;
                            precise float _32418 = _32355.y + _251;
                            precise float _32419 = _32406 * _32417;
                            bool _32420 = _32406 == 0.0f;
                            float _32423 = (_32420 || (_32417 == 0.0f)) ? 0.0f : _32419;
                            precise float _32424 = _32414 * _32418;
                            bool _32425 = _32414 == 0.0f;
                            float _32428 = (_32425 || (_32418 == 0.0f)) ? 0.0f : _32424;
                            float _32429 = mad(_32390, _32423, -0.5f);
                            float _32430 = mad(_32398, _32428, -0.5f);
                            float _32431 = mad(_32423, 2.0f, -1.0f);
                            float _32436 = frac(_32430);
                            float _32438 = (_32436 >= 1.0f) ? 0.999999940395355224609375f : _32436;
                            bool _32440 = abs(mad(_32428, 2.0f, -1.0f)) < 1.0f;
                            bool _32442 = abs(_32431) < 1.0f;
                            precise float _32443 = 1.0f + floor(_32429);
                            precise float _32444 = 1.0f + floor(_32430);
                            precise float _32445 = 1.0f - _32438;
                            precise float _32446 = _32443 * _32415;
                            bool _32447 = _32443 == 0.0f;
                            precise float _32451 = _32444 * _32416;
                            bool _32452 = _32444 == 0.0f;
                            bool _32453 = _32416 == 0.0f;
                            float4 _32467 = heap_Texture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((_32307 >> 2u) * 4 + 0))), NULL_SLOT)).GatherRed(_61, float2((_32447 || (_32415 == 0.0f)) ? 0.0f : _32446, (_32452 || _32453) ? 0.0f : _32451));
                            uint _32469 = asuint(_32467.x);
                            uint _32471 = asuint(_32467.y);
                            uint _32473 = asuint(_32467.z);
                            uint _32475 = asuint(_32467.w);
                            float _32476 = frac(_32429);
                            float _32478 = (_32476 >= 1.0f) ? 0.999999940395355224609375f : _32476;
                            precise float _32479 = 1.0f - _32478;
                            precise float _32480 = _32438 * _32478;
                            bool _32481 = _32438 == 0.0f;
                            bool _32482 = _32478 == 0.0f;
                            float _32484 = (_32481 || _32482) ? 0.0f : _32480;
                            precise float _32485 = _32445 * _32478;
                            bool _32486 = _32445 == 0.0f;
                            float _32488 = (_32486 || _32482) ? 0.0f : _32485;
                            precise float _32489 = _32445 * _32479;
                            bool _32490 = _32479 == 0.0f;
                            float _32492 = (_32486 || _32490) ? 0.0f : _32489;
                            precise float _32493 = _32479 * _32438;
                            float _32495 = (_32490 || _32481) ? 0.0f : _32493;
                            float _32497 = float(_32475 & 255u);
                            float _32499 = float(_32471 & 255u);
                            float _32501 = float(_32473 & 255u);
                            float _32503 = float(_32469 & 255u);
                            uint _32505 = (_32475 >> 8u) & 15u;
                            uint _32507 = (_32473 >> 8u) & 15u;
                            precise float _32508 = 0.0039215688593685626983642578125f * _32499;
                            float _32510 = (_32499 == 0.0f) ? 0.0f : _32508;
                            precise float _32511 = 0.0039215688593685626983642578125f * _32501;
                            float _32513 = (_32501 == 0.0f) ? 0.0f : _32511;
                            uint _32515 = (_32471 >> 8u) & 15u;
                            precise float _32516 = 0.0039215688593685626983642578125f * _32497;
                            float _32518 = (_32497 == 0.0f) ? 0.0f : _32516;
                            uint _32520 = (_32469 >> 8u) & 15u;
                            precise float _32521 = 0.0039215688593685626983642578125f * _32503;
                            float _32523 = (_32503 == 0.0f) ? 0.0f : _32521;
                            float _32527 = float(_32507 & 255u);
                            precise float _32528 = _32518 * _32518;
                            precise float _32533 = _32523 * _32523;
                            precise float _32538 = _32513 * _32513;
                            float _32540 = (_32513 == 0.0f) ? 0.0f : _32538;
                            precise float _32541 = _32510 * _32510;
                            uint _35651;
                            uint _35653;
                            if (_32440 ? (!_32442) : true)
                            {
                                _35651 = 1065353216u;
                                _35653 = _24739;
                            }
                            else
                            {
                                precise float _32558 = _251 + _251;
                                precise float _32559 = _249 + _249;
                                precise float _32560 = _32406 * _32443;
                                precise float _32563 = _32414 * _32444;
                                precise float _32567 = (-0.0f) - _32558;
                                float _32568 = mad(_32567, _32414, 1.0f);
                                float _32569 = mad(_32559, _32406, -1.0f);
                                uint _32574 = asuint(asfloat(table_lists.Load<uint>((_137 >> 2u) * 4 + 0)));
                                uint _32575 = min(_32574, NULL_SLOT);
                                uint _32584 = asuint(asfloat(view_shifts.Load<uint>((min((min(_32574, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                                precise float _32588 = 1.0f - mad(_32414, _32418, _32428);
                                float _32589 = mad(_32569, _32121, mad(_32568, _32122, _32123));
                                float _32598 = mad(_32569, _32139, mad(_32568, _32140, _32141));
                                float _32599 = mad(_32569, _32157, mad(_32568, _32158, _32159));
                                float4 _32602 = heap_Texture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((min((((_104 + 224u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0))), NULL_SLOT)).GatherRed(_61, float2((_32420 || _32447) ? 0.0f : _32560, (_32425 || _32452) ? 0.0f : _32563));
                                precise float _32612 = ((((1065353216u | _32282) & 2147483647u) == 0u) ? asfloat(1065353216u & _32282) : max(1.0f, asfloat(_32282))) * asfloat(_17422 ? 1077936128u : 1099956224u);
                                uint _32617 = asuint(asfloat(table_lists.Load<uint>((_166 >> 2u) * 4 + 0)));
                                bool _32619 = (_32617 >> 31u) != 0u;
                                uint _32622 = _32619 ? (_32617 << 4u) : 0u;
                                uint _32623 = min((_32619 ? HEAP_VIEW_SLOT : _32617), NULL_SLOT);
                                uint _32626 = min(_32622, 2147483584u) >> 2u;
                                float3 _32636 = asfloat(uint3(heap_ByteAddressBuffer(_32623).Load<uint>(_32626 * 4 + 0), heap_ByteAddressBuffer(_32623).Load<uint>((_32626 + 1u) * 4 + 0), heap_ByteAddressBuffer(_32623).Load<uint>((_32626 + 2u) * 4 + 0)));
                                uint _32642 = min((_32622 + 16u), 2147483584u) >> 2u;
                                float3 _32652 = asfloat(uint3(heap_ByteAddressBuffer(_32623).Load<uint>(_32642 * 4 + 0), heap_ByteAddressBuffer(_32623).Load<uint>((_32642 + 1u) * 4 + 0), heap_ByteAddressBuffer(_32623).Load<uint>((_32642 + 2u) * 4 + 0)));
                                uint _32658 = min((_32622 + 32u), 2147483584u) >> 2u;
                                float3 _32668 = asfloat(uint3(heap_ByteAddressBuffer(_32623).Load<uint>(_32658 * 4 + 0), heap_ByteAddressBuffer(_32623).Load<uint>((_32658 + 1u) * 4 + 0), heap_ByteAddressBuffer(_32623).Load<uint>((_32658 + 2u) * 4 + 0)));
                                uint _32674 = min((_32622 + 48u), 2147483584u) >> 2u;
                                float3 _32684 = asfloat(uint3(heap_ByteAddressBuffer(_32623).Load<uint>(_32674 * 4 + 0), heap_ByteAddressBuffer(_32623).Load<uint>((_32674 + 1u) * 4 + 0), heap_ByteAddressBuffer(_32623).Load<uint>((_32674 + 2u) * 4 + 0)));
                                float _32685 = _32684.x;
                                float _32686 = _32684.y;
                                float _32687 = _32684.z;
                                uint _32688 = 4u + _32584;
                                float _32695 = asfloat(heap_ByteAddressBuffer(_32575).Load<uint>((min(((_32688 < _32584) ? 4u : _32688), 2147483584u) >> 2u) * 4 + 0));
                                precise float _32699 = _18109 * _32695;
                                precise float _32704 = (((_18109 == 0.0f) || (_32695 == 0.0f)) ? 0.0f : _32699) * 2.0f;
                                float _32705 = mad(_32652.x, _32431, mad(_32652.y, _32588, _32652.z));
                                float _32706 = mad(_32636.x, _32431, mad(_32636.y, _32588, _32636.z));
                                float _32707 = mad(_32668.x, _32431, mad(_32668.y, _32588, _32668.z));
                                precise float _32708 = _32704 * _32416;
                                float _32711 = ((_32704 == 0.0f) || _32453) ? 0.0f : _32708;
                                precise float _32712 = _32612 * _32711;
                                float _32716 = ((_32612 == 0.0f) || (_32711 == 0.0f)) ? 0.0f : _32712;
                                float _32717 = abs(_32602.z);
                                precise float _32718 = _32705 * _32717;
                                bool _32719 = _32705 == 0.0f;
                                bool _32720 = _32717 == 0.0f;
                                float _32723 = abs(_32602.w);
                                precise float _32724 = _32705 * _32723;
                                bool _32725 = _32723 == 0.0f;
                                float _32728 = abs(_32602.x);
                                precise float _32729 = _32705 * _32728;
                                bool _32730 = _32728 == 0.0f;
                                float _32733 = abs(_32602.y);
                                precise float _32734 = _32705 * _32733;
                                bool _32735 = _32733 == 0.0f;
                                precise float _32738 = _32706 * _32717;
                                bool _32739 = _32706 == 0.0f;
                                precise float _32742 = (-0.0f) - ((_32719 || _32720) ? 0.0f : _32718);
                                precise float _32744 = _32706 * _32728;
                                precise float _32747 = _32706 * _32723;
                                precise float _32750 = _32706 * _32733;
                                precise float _32753 = (-0.0f) - ((_32719 || _32735) ? 0.0f : _32734);
                                precise float _32755 = _32707 * _32723;
                                bool _32756 = _32707 == 0.0f;
                                precise float _32759 = _32707 * _32717;
                                precise float _32762 = _32707 * _32728;
                                precise float _32765 = _32707 * _32733;
                                precise float _32768 = (-0.0f) - ((_32739 || _32730) ? 0.0f : _32744);
                                precise float _32770 = (-0.0f) - ((_32719 || _32725) ? 0.0f : _32724);
                                precise float _32772 = (-0.0f) - ((_32739 || _32720) ? 0.0f : _32738);
                                precise float _32774 = (-0.0f) - ((_32719 || _32730) ? 0.0f : _32729);
                                precise float _32776 = _32686 + mad(_32589, _18109, _32742);
                                precise float _32777 = (-0.0f) - ((_32739 || _32735) ? 0.0f : _32750);
                                precise float _32779 = _32686 + mad(_32589, _18109, _32753);
                                precise float _32780 = (-0.0f) - ((_32739 || _32725) ? 0.0f : _32747);
                                precise float _32782 = (-0.0f) - ((_32756 || _32725) ? 0.0f : _32755);
                                precise float _32784 = (-0.0f) - ((_32756 || _32720) ? 0.0f : _32759);
                                precise float _32786 = (-0.0f) - ((_32756 || _32730) ? 0.0f : _32762);
                                precise float _32788 = (-0.0f) - ((_32756 || _32735) ? 0.0f : _32765);
                                precise float _32790 = _32686 + mad(_32589, _18109, _32770);
                                precise float _32791 = _32686 + mad(_32589, _18109, _32774);
                                precise float _32792 = _32685 + mad(_32598, _18109, _32772);
                                precise float _32793 = (-0.0f) - asfloat(heap_ByteAddressBuffer(_32330).Load<uint>((min(((_32367 < _32339) ? 276u : _32367), 2147483584u) >> 2u) * 4 + 0));
                                precise float _32794 = _32793 * _32776;
                                bool _32795 = _32793 == 0.0f;
                                bool _32796 = _32776 == 0.0f;
                                precise float _32799 = _32776 * _32776;
                                precise float _32801 = _32793 * _32779;
                                bool _32802 = _32779 == 0.0f;
                                precise float _32805 = _32685 + mad(_32598, _18109, _32777);
                                precise float _32806 = _32779 * _32779;
                                precise float _32808 = _32793 * _32790;
                                bool _32809 = _32790 == 0.0f;
                                precise float _32812 = _32685 + mad(_32598, _18109, _32780);
                                precise float _32813 = _32790 * _32790;
                                precise float _32815 = _32687 + mad(_32599, _18109, _32784);
                                precise float _32816 = (-0.0f) - asfloat(heap_ByteAddressBuffer(_32330).Load<uint>((min(((_32359 < _32339) ? 272u : _32359), 2147483584u) >> 2u) * 4 + 0));
                                precise float _32819 = _32793 * _32791;
                                bool _32820 = _32791 == 0.0f;
                                precise float _32823 = _32685 + mad(_32598, _18109, _32768);
                                precise float _32824 = _32791 * _32791;
                                precise float _32826 = _32687 + mad(_32599, _18109, _32788);
                                precise float _32829 = _32687 + mad(_32599, _18109, _32782);
                                precise float _32832 = (-0.0f) - asfloat(heap_ByteAddressBuffer(_32330).Load<uint>((min(((_32375 < _32339) ? 280u : _32375), 2147483584u) >> 2u) * 4 + 0));
                                float _32833 = mad(_32832, _32815, mad(_32816, _32792, (_32795 || _32796) ? 0.0f : _32794));
                                precise float _32835 = _32687 + mad(_32599, _18109, _32786);
                                float _32838 = mad(_32832, _32826, mad(_32816, _32805, (_32795 || _32802) ? 0.0f : _32801));
                                precise float _32840 = (-0.0f) - _32833;
                                float _32842 = mad(_32832, _32829, mad(_32816, _32812, (_32795 || _32809) ? 0.0f : _32808));
                                float _32844 = mad(_32832, _32835, mad(_32816, _32823, (_32795 || _32820) ? 0.0f : _32819));
                                precise float _32846 = (-0.0f) - _32838;
                                precise float _32849 = (-0.0f) - _32842;
                                precise float _32851 = (-0.0f) - _32844;
                                float _32863 = asfloat((_32440 && (_32442 && ((0u != _32507) && (sqrt(mad(_32840, _32833, mad(_32815, _32815, mad(_32792, _32792, _32796 ? 0.0f : _32799)))) < _32716)))) ? 1065353216u : 0u);
                                precise float _32864 = _32488 * _32863;
                                float _32868 = ((_32488 == 0.0f) || (_32863 == 0.0f)) ? 0.0f : _32864;
                                float _32878 = asfloat((_32440 && (_32442 && ((0u != _32515) && (sqrt(mad(_32846, _32838, mad(_32826, _32826, mad(_32805, _32805, _32802 ? 0.0f : _32806)))) < _32716)))) ? 1065353216u : 0u);
                                precise float _32879 = _32484 * _32878;
                                float _32883 = ((_32484 == 0.0f) || (_32878 == 0.0f)) ? 0.0f : _32879;
                                float _32888 = asfloat((_32440 && (_32442 && ((0u != _32505) && (sqrt(mad(_32849, _32842, mad(_32829, _32829, mad(_32812, _32812, _32809 ? 0.0f : _32813)))) < _32716)))) ? 1065353216u : 0u);
                                precise float _32890 = _32492 * _32888;
                                float _32894 = ((_32492 == 0.0f) || (_32888 == 0.0f)) ? 0.0f : _32890;
                                float _32895 = asfloat((_32440 && (_32442 && ((0u != _32520) && (sqrt(mad(_32851, _32844, mad(_32835, _32835, mad(_32823, _32823, _32820 ? 0.0f : _32824)))) < _32716)))) ? 1065353216u : 0u);
                                precise float _32897 = _32495 * _32895;
                                float _32901 = ((_32495 == 0.0f) || (_32895 == 0.0f)) ? 0.0f : _32897;
                                precise float _32902 = mad(_32492, _32888, _32868) + mad(_32495, _32895, _32883);
                                uint _35650;
                                uint _35652;
                                if (9.9999997473787516355514526367188e-05f < _32902)
                                {
                                    precise float _32904 = 1.0f / _32902;
                                    precise float _32905 = _32904 * _32868;
                                    bool _32906 = _32904 == 0.0f;
                                    float _32909 = (_32906 || (_32868 == 0.0f)) ? 0.0f : _32905;
                                    precise float _32910 = _32904 * _32894;
                                    float _32913 = (_32906 || (_32894 == 0.0f)) ? 0.0f : _32910;
                                    precise float _32914 = _32904 * _32883;
                                    float _32917 = (_32906 || (_32883 == 0.0f)) ? 0.0f : _32914;
                                    precise float _32918 = _32904 * _32901;
                                    float _32921 = (_32906 || (_32901 == 0.0f)) ? 0.0f : _32918;
                                    precise float _32922 = _32527 * _32909;
                                    bool _32924 = _32909 == 0.0f;
                                    precise float _32927 = _32540 * _32909;
                                    float _32936 = mad((_32523 == 0.0f) ? 0.0f : _32533, _32921, mad((_32510 == 0.0f) ? 0.0f : _32541, _32917, mad((_32518 == 0.0f) ? 0.0f : _32528, _32913, ((_32540 == 0.0f) || _32924) ? 0.0f : _32927)));
                                    precise float _32937 = 1.0f + mad(float(_32520 & 255u), _32921, mad(float(_32515 & 255u), _32917, mad(float(_32505 & 255u), _32913, ((_32527 == 0.0f) || _32924) ? 0.0f : _32922)));
                                    precise float _32939 = _24832 - _32936;
                                    uint _32942 = asuint(_32937) | _32309;
                                    float _32946 = ((_32942 & 2147483647u) == 0u) ? asfloat(_32942) : min(_32937, asfloat(_32309));
                                    uint _32947 = asuint(_32946);
                                    precise float _32955 = 1.0f / ((((1065353216u | _32947) & 2147483647u) == 0u) ? asfloat(1065353216u & _32947) : max(1.0f, _32946));
                                    _35650 = _32947;
                                    _35652 = asuint(mad(_32955, _32939, _32936));
                                }
                                else
                                {
                                    _35650 = 1065353216u;
                                    _35652 = _24739;
                                }
                                _35651 = _35650;
                                _35653 = _35652;
                            }
                            _32958 = _35651;
                            _32959 = _35653;
                        }
                        uint _32963 = min((((_104 + 352u) >> 5u) << 2u), 2147483584u);
                        float _32964 = asfloat(_32958);
                        float _32965 = WaveActiveMin(_32964);
                        uint _32966 = asuint(_32965);
                        bool _32974 = 0u == _32075;
                        precise float _32975 = 1.0f / ((((_32966 | 1065353216u) & 2147483647u) == 0u) ? asfloat(_32966 & 1065353216u) : max(_32965, 1.0f));
                        float _32977 = asfloat(_32303);
                        precise float _32978 = _32977 + _32977;
                        uint _32979 = asuint(_32978);
                        precise float _32980 = 0.5f + _32964;
                        uint _32983 = uint(_32980);
                        uint _32984 = _32974 ? ((_24755 && (0u != _17819)) ? _32979 : _32303) : _32979;
                        float _32994 = (((1073741824u | _32984) & 2147483647u) == 0u) ? asfloat(1073741824u & _32984) : max(2.0f, asfloat(_32984));
                        precise float _32995 = _32975 * _32994;
                        uint _33001 = WaveReadLaneFirst(asuint(((_32975 == 0.0f) || (_32994 == 0.0f)) ? 0.0f : _32995));
                        bool _33011 = !_24842;
                        bool _33015 = _223 ? (_24755 ? false : _33011) : (_24755 ? false : (_24834 && _33011));
                        uint _33019 = (0.000244140625f <= asfloat(_32959)) ? _32959 : 0u;
                        uint _33020 = WaveReadLaneFirst(_33019);
                        float _33021 = asfloat(_33019);
                        uint4 _33026 = WaveActiveBallot(!(asfloat(_33020) == _33021));
                        bool _33031 = ((countbits(_33026.x) != 0u) ? 0u : 1u) != 0u;
                        heap_RWTexture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((_32963 >> 2u) * 4 + 0))), NULL_SLOT))[uint2(_245, _246)] = asfloat((((15u < _32983) ? 15u : _32983) << 8u) | uint(mad(255.0f, sqrt(_33021), 0.5f))).xxxx;
                        uint _33054 = asuint(asfloat(table_lists.Load<uint>((_137 >> 2u) * 4 + 0)));
                        uint _33055 = min(_33054, NULL_SLOT);
                        uint _33064 = asuint(asfloat(view_shifts.Load<uint>((min((min(_33054, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                        uint _33087 = asuint(heap_Texture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((_287 >> 2u) * 4 + 0))), NULL_SLOT)).Load(int3(uint2(_17460, _17461), 0u)).y);
                        uint _33088 = 4u + _33064;
                        float _33095 = asfloat(heap_ByteAddressBuffer(_33055).Load<uint>((min(((_33088 < _33064) ? 4u : _33088), 2147483584u) >> 2u) * 4 + 0));
                        uint _33096 = 8u + _33064;
                        float _33103 = asfloat(heap_ByteAddressBuffer(_33055).Load<uint>((min(((_33096 < _33064) ? 8u : _33096), 2147483584u) >> 2u) * 4 + 0));
                        uint _33104 = 12u + _33064;
                        precise float _33112 = asfloat(heap_ByteAddressBuffer(_33055).Load<uint>((min(((_33104 < _33064) ? 12u : _33104), 2147483584u) >> 2u) * 4 + 0)) + 1.0f;
                        precise float _33113 = _33112 - heap_Texture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((_273 >> 2u) * 4 + 0))), NULL_SLOT)).Load(int3(uint2(_17460, _17461), 0u)).x;
                        uint _33116 = 7u & _33087;
                        precise float _33117 = 1.0f / _33113;
                        uint _33118 = 1u & (_33087 >> 6u);
                        precise float _33122 = _33103 * _33117;
                        float _33126 = ((_33103 == 0.0f) || (_33117 == 0.0f)) ? 0.0f : _33122;
                        precise float _33129 = (-0.0f) - _33126;
                        float _33130 = ((1u == (3u & _33087)) || ((2u == _33116) || (1u == _33118))) ? _33129 : _33126;
                        uint _33192;
                        uint _33193;
                        uint _33194;
                        if (_32219)
                        {
                            uint _35648;
                            uint _35649;
                            if (_33015)
                            {
                                _35648 = _32076;
                                _35649 = 0u;
                            }
                            else
                            {
                                precise float _33132 = 1.0f / abs(_33130);
                                precise float _33133 = (-0.0f) - _18109;
                                float _33134 = mad(_33133, _33132, 1.0f);
                                bool _33137 = 0.0199999995529651641845703125f > abs(_33134);
                                bool _33139 = _24842 && _33137;
                                bool _33143 = _223 ? (_24755 ? _33137 : _33139) : (_24755 ? _33137 : (_24834 ? _33139 : _33137));
                                bool _33147 = _33137 && (0.0f > _33130);
                                bool _33148 = _24842 && _33147;
                                bool _33155 = _33137 && (0.0f < _33130);
                                bool _33156 = _24842 && _33155;
                                bool _33165 = _33137 && (0.0f < _360);
                                bool _33166 = _24842 && _33165;
                                bool _33175 = _33137 && ((_33143 ? ((_33143 ? ((_223 ? (_24755 ? _33147 : _33148) : (_24755 ? _33147 : (_24834 ? _33148 : _33147))) ? 4294967295u : 0u) : 4294967295u) + uint(_223 ? (_24755 ? _33155 : _33156) : (_24755 ? _33155 : (_24834 ? _33156 : _33155)))) : 4294967295u) != (_33143 ? ((_33143 ? (_17422 ? 4294967295u : 0u) : asuint(_33134)) + uint(_223 ? (_24755 ? _33165 : _33166) : (_24755 ? _33165 : (_24834 ? _33166 : _33165)))) : _361));
                                bool _33176 = _24842 && _33175;
                                bool _33183 = 4294967295u == (_33143 ? ((_223 ? (_24755 ? _33175 : _33176) : (_24755 ? _33175 : (_24834 ? _33176 : _33175))) ? 4294967295u : 0u) : 4294967295u);
                                bool _33184 = _24842 && _33183;
                                _35648 = _24739;
                                _35649 = uint(_223 ? (_24755 ? _33183 : _33184) : (_24755 ? _33183 : (_24834 ? _33184 : _33183)));
                            }
                            _33192 = 0u;
                            _33193 = _35648;
                            _33194 = _35649;
                        }
                        else
                        {
                            _33192 = _361;
                            _33193 = _33116;
                            _33194 = _33118;
                        }
                        uint _33965;
                        uint _33966;
                        uint _33967;
                        if (_32219)
                        {
                            _33965 = _33192;
                            _33966 = _33193;
                            _33967 = _33194;
                        }
                        else
                        {
                            uint _33215 = asuint(asfloat(table_lists.Load<uint>((min(((_104 >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                            uint _33216 = min(_33215, NULL_SLOT);
                            uint _33225 = asuint(asfloat(view_shifts.Load<uint>((min((min(_33215, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                            uint _33230 = asuint(asfloat(table_lists.Load<uint>((_137 >> 2u) * 4 + 0)));
                            uint _33231 = min(_33230, NULL_SLOT);
                            uint _33240 = asuint(asfloat(view_shifts.Load<uint>((min((min(_33230, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                            precise float _33242 = 0.5f + float(_17461);
                            precise float _33243 = 0.5f + float(_17460);
                            uint _33244 = _33015 ? _32076 : _24739;
                            float4 _33245 = heap_Texture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((min((((_104 + 256u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0))), NULL_SLOT)).Load(int3(uint2(_17460, _17461), 0u));
                            uint _33249 = 272u + _33225;
                            uint _33257 = 276u + _33225;
                            uint _33265 = 280u + _33225;
                            uint _33273 = 68u + _33240;
                            float _33280 = asfloat(heap_ByteAddressBuffer(_33231).Load<uint>((min(((_33273 < _33240) ? 68u : _33273), 2147483584u) >> 2u) * 4 + 0));
                            uint _33281 = 72u + _33240;
                            float _33288 = asfloat(heap_ByteAddressBuffer(_33231).Load<uint>((min(((_33281 < _33240) ? 72u : _33281), 2147483584u) >> 2u) * 4 + 0));
                            uint _33289 = 76u + _33240;
                            float _33296 = asfloat(heap_ByteAddressBuffer(_33231).Load<uint>((min(((_33289 < _33240) ? 76u : _33289), 2147483584u) >> 2u) * 4 + 0));
                            uint _33297 = 80u + _33240;
                            float _33304 = asfloat(heap_ByteAddressBuffer(_33231).Load<uint>((min(((_33297 < _33240) ? 80u : _33297), 2147483584u) >> 2u) * 4 + 0));
                            precise float _33305 = 1.0f / _33280;
                            precise float _33306 = 1.0f / _33288;
                            precise float _33307 = _33245.x + _33243;
                            precise float _33308 = _33245.y + _33242;
                            precise float _33309 = _33296 * _33307;
                            bool _33310 = _33296 == 0.0f;
                            float _33313 = (_33310 || (_33307 == 0.0f)) ? 0.0f : _33309;
                            precise float _33314 = _33304 * _33308;
                            bool _33315 = _33304 == 0.0f;
                            float _33318 = (_33315 || (_33308 == 0.0f)) ? 0.0f : _33314;
                            float _33319 = mad(_33280, _33313, -0.5f);
                            float _33320 = mad(_33288, _33318, -0.5f);
                            float _33321 = mad(_33313, 2.0f, -1.0f);
                            float _33326 = frac(_33320);
                            float _33328 = (_33326 >= 1.0f) ? 0.999999940395355224609375f : _33326;
                            bool _33330 = abs(mad(_33318, 2.0f, -1.0f)) < 1.0f;
                            bool _33332 = abs(_33321) < 1.0f;
                            precise float _33333 = 1.0f + floor(_33319);
                            precise float _33334 = 1.0f + floor(_33320);
                            precise float _33335 = 1.0f - _33328;
                            precise float _33336 = _33333 * _33305;
                            bool _33337 = _33333 == 0.0f;
                            precise float _33341 = _33334 * _33306;
                            bool _33342 = _33334 == 0.0f;
                            bool _33343 = _33306 == 0.0f;
                            float4 _33357 = heap_Texture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((_32307 >> 2u) * 4 + 0))), NULL_SLOT)).GatherRed(_61, float2((_33337 || (_33305 == 0.0f)) ? 0.0f : _33336, (_33342 || _33343) ? 0.0f : _33341));
                            uint _33359 = asuint(_33357.x);
                            uint _33361 = asuint(_33357.y);
                            uint _33363 = asuint(_33357.z);
                            uint _33365 = asuint(_33357.w);
                            float _33366 = frac(_33319);
                            float _33368 = (_33366 >= 1.0f) ? 0.999999940395355224609375f : _33366;
                            precise float _33369 = 1.0f - _33368;
                            precise float _33370 = _33328 * _33368;
                            bool _33371 = _33328 == 0.0f;
                            bool _33372 = _33368 == 0.0f;
                            float _33374 = (_33371 || _33372) ? 0.0f : _33370;
                            precise float _33375 = _33335 * _33368;
                            bool _33376 = _33335 == 0.0f;
                            float _33378 = (_33376 || _33372) ? 0.0f : _33375;
                            precise float _33379 = _33335 * _33369;
                            bool _33380 = _33369 == 0.0f;
                            float _33382 = (_33376 || _33380) ? 0.0f : _33379;
                            precise float _33383 = _33369 * _33328;
                            float _33385 = (_33380 || _33371) ? 0.0f : _33383;
                            float _33387 = float(_33365 & 255u);
                            float _33389 = float(_33363 & 255u);
                            float _33391 = float(_33359 & 255u);
                            float _33393 = float(_33361 & 255u);
                            uint _33395 = (_33363 >> 8u) & 15u;
                            precise float _33396 = 0.0039215688593685626983642578125f * _33387;
                            float _33398 = (_33387 == 0.0f) ? 0.0f : _33396;
                            uint _33400 = (_33359 >> 8u) & 15u;
                            uint _33402 = (_33361 >> 8u) & 15u;
                            precise float _33403 = 0.0039215688593685626983642578125f * _33389;
                            float _33405 = (_33389 == 0.0f) ? 0.0f : _33403;
                            uint _33407 = (_33365 >> 8u) & 15u;
                            precise float _33408 = 0.0039215688593685626983642578125f * _33391;
                            float _33410 = (_33391 == 0.0f) ? 0.0f : _33408;
                            precise float _33411 = 0.0039215688593685626983642578125f * _33393;
                            float _33413 = (_33393 == 0.0f) ? 0.0f : _33411;
                            float _33415 = float(_33395 & 255u);
                            precise float _33416 = _33405 * _33405;
                            float _33418 = (_33405 == 0.0f) ? 0.0f : _33416;
                            precise float _33421 = _33410 * _33410;
                            precise float _33428 = _33398 * _33398;
                            precise float _33431 = _33413 * _33413;
                            uint _33933;
                            uint _33934;
                            uint _33935;
                            uint _33936;
                            if (_33330 ? (!_33332) : true)
                            {
                                _33933 = 1065353216u;
                                _33934 = _33244;
                                _33935 = _32309;
                                _33936 = 4294967295u;
                            }
                            else
                            {
                                precise float _33448 = _33296 * _33333;
                                precise float _33451 = _33095 + _33095;
                                precise float _33452 = 1.0f - mad(_33304, _33308, _33318);
                                precise float _33453 = _33304 * _33334;
                                float _33457 = abs(_33130);
                                precise float _33458 = _33457 * _33451;
                                float _33462 = ((_33457 == 0.0f) || (_33451 == 0.0f)) ? 0.0f : _33458;
                                uint _33467 = asuint(asfloat(table_lists.Load<uint>((_137 >> 2u) * 4 + 0)));
                                uint _33468 = min(_33467, NULL_SLOT);
                                uint _33477 = asuint(asfloat(view_shifts.Load<uint>((min((min(_33467, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                                precise float _33483 = _33462 * _33306;
                                float _33486 = ((_33462 == 0.0f) || _33343) ? 0.0f : _33483;
                                precise float _33487 = _33242 + _33242;
                                precise float _33488 = _33243 + _33243;
                                float4 _33500 = heap_Texture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((min((((_104 + 224u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0))), NULL_SLOT)).GatherRed(_61, float2((_33310 || _33337) ? 0.0f : _33448, (_33315 || _33342) ? 0.0f : _33453));
                                precise float _33505 = (-0.0f) - _33487;
                                float _33506 = mad(_33505, _33304, 1.0f);
                                float _33507 = mad(_33488, _33296, -1.0f);
                                precise float _33509 = ((((1065353216u | _32282) & 2147483647u) == 0u) ? asfloat(1065353216u & _32282) : max(1.0f, asfloat(_32282))) * asfloat((_33330 && (_33332 && (0.0f > _33130))) ? 1077936128u : 1099956224u);
                                precise float _33511 = _33509 * _33486;
                                float _33515 = ((_33509 == 0.0f) || (_33486 == 0.0f)) ? 0.0f : _33511;
                                uint _33520 = asuint(asfloat(table_lists.Load<uint>((_166 >> 2u) * 4 + 0)));
                                bool _33522 = (_33520 >> 31u) != 0u;
                                uint _33525 = _33522 ? (_33520 << 4u) : 0u;
                                uint _33526 = min((_33522 ? HEAP_VIEW_SLOT : _33520), NULL_SLOT);
                                uint _33529 = min(_33525, 2147483584u) >> 2u;
                                float3 _33539 = asfloat(uint3(heap_ByteAddressBuffer(_33526).Load<uint>(_33529 * 4 + 0), heap_ByteAddressBuffer(_33526).Load<uint>((_33529 + 1u) * 4 + 0), heap_ByteAddressBuffer(_33526).Load<uint>((_33529 + 2u) * 4 + 0)));
                                uint _33545 = min((_33525 + 16u), 2147483584u) >> 2u;
                                float3 _33555 = asfloat(uint3(heap_ByteAddressBuffer(_33526).Load<uint>(_33545 * 4 + 0), heap_ByteAddressBuffer(_33526).Load<uint>((_33545 + 1u) * 4 + 0), heap_ByteAddressBuffer(_33526).Load<uint>((_33545 + 2u) * 4 + 0)));
                                uint _33561 = min((_33525 + 32u), 2147483584u) >> 2u;
                                float3 _33571 = asfloat(uint3(heap_ByteAddressBuffer(_33526).Load<uint>(_33561 * 4 + 0), heap_ByteAddressBuffer(_33526).Load<uint>((_33561 + 1u) * 4 + 0), heap_ByteAddressBuffer(_33526).Load<uint>((_33561 + 2u) * 4 + 0)));
                                uint _33577 = min((_33525 + 48u), 2147483584u) >> 2u;
                                float3 _33587 = asfloat(uint3(heap_ByteAddressBuffer(_33526).Load<uint>(_33577 * 4 + 0), heap_ByteAddressBuffer(_33526).Load<uint>((_33577 + 1u) * 4 + 0), heap_ByteAddressBuffer(_33526).Load<uint>((_33577 + 2u) * 4 + 0)));
                                float _33588 = _33587.x;
                                float _33589 = _33587.y;
                                float _33590 = _33587.z;
                                uint _33591 = 16u + _33477;
                                uint _33599 = 20u + _33477;
                                uint _33607 = 24u + _33477;
                                uint _33615 = 28u + _33477;
                                uint _33623 = 32u + _33477;
                                uint _33631 = 36u + _33477;
                                uint _33639 = 40u + _33477;
                                uint _33647 = 44u + _33477;
                                uint _33655 = 48u + _33477;
                                float _33668 = mad(_33555.x, _33321, mad(_33555.y, _33452, _33555.z));
                                float _33669 = mad(_33539.x, _33321, mad(_33539.y, _33452, _33539.z));
                                float _33670 = mad(asfloat(heap_ByteAddressBuffer(_33468).Load<uint>((min(((_33615 < _33477) ? 28u : _33615), 2147483584u) >> 2u) * 4 + 0)), _33507, mad(_33506, asfloat(heap_ByteAddressBuffer(_33468).Load<uint>((min(((_33623 < _33477) ? 32u : _33623), 2147483584u) >> 2u) * 4 + 0)), asfloat(heap_ByteAddressBuffer(_33468).Load<uint>((min(((_33631 < _33477) ? 36u : _33631), 2147483584u) >> 2u) * 4 + 0))));
                                float _33671 = mad(_33571.x, _33321, mad(_33571.y, _33452, _33571.z));
                                float _33673 = mad(asfloat(heap_ByteAddressBuffer(_33468).Load<uint>((min(((_33591 < _33477) ? 16u : _33591), 2147483584u) >> 2u) * 4 + 0)), _33507, mad(_33506, asfloat(heap_ByteAddressBuffer(_33468).Load<uint>((min(((_33599 < _33477) ? 20u : _33599), 2147483584u) >> 2u) * 4 + 0)), asfloat(heap_ByteAddressBuffer(_33468).Load<uint>((min(((_33607 < _33477) ? 24u : _33607), 2147483584u) >> 2u) * 4 + 0))));
                                float _33674 = mad(asfloat(heap_ByteAddressBuffer(_33468).Load<uint>((min(((_33639 < _33477) ? 40u : _33639), 2147483584u) >> 2u) * 4 + 0)), _33507, mad(_33506, asfloat(heap_ByteAddressBuffer(_33468).Load<uint>((min(((_33647 < _33477) ? 44u : _33647), 2147483584u) >> 2u) * 4 + 0)), asfloat(heap_ByteAddressBuffer(_33468).Load<uint>((min(((_33655 < _33477) ? 48u : _33655), 2147483584u) >> 2u) * 4 + 0))));
                                float _33675 = abs(_33500.z);
                                precise float _33676 = _33668 * _33675;
                                bool _33677 = _33668 == 0.0f;
                                bool _33678 = _33675 == 0.0f;
                                float _33681 = abs(_33500.y);
                                precise float _33682 = _33668 * _33681;
                                bool _33683 = _33681 == 0.0f;
                                float _33686 = abs(_33500.w);
                                precise float _33687 = _33668 * _33686;
                                bool _33688 = _33686 == 0.0f;
                                precise float _33691 = _33669 * _33675;
                                bool _33692 = _33669 == 0.0f;
                                float _33695 = abs(_33500.x);
                                precise float _33696 = _33668 * _33695;
                                bool _33697 = _33695 == 0.0f;
                                precise float _33700 = (-0.0f) - ((_33677 || _33678) ? 0.0f : _33676);
                                precise float _33702 = (-0.0f) - ((_33677 || _33683) ? 0.0f : _33682);
                                precise float _33704 = _33669 * _33681;
                                precise float _33707 = _33669 * _33686;
                                precise float _33710 = _33671 * _33675;
                                bool _33711 = _33671 == 0.0f;
                                precise float _33714 = (-0.0f) - ((_33677 || _33688) ? 0.0f : _33687);
                                precise float _33716 = (-0.0f) - ((_33692 || _33678) ? 0.0f : _33691);
                                precise float _33718 = _33589 + mad(_33670, _33457, _33700);
                                precise float _33719 = _33669 * _33695;
                                precise float _33722 = (-0.0f) - ((_33677 || _33697) ? 0.0f : _33696);
                                precise float _33724 = (-0.0f) - ((_33692 || _33683) ? 0.0f : _33704);
                                precise float _33726 = _33671 * _33681;
                                precise float _33729 = _33589 + mad(_33670, _33457, _33702);
                                precise float _33730 = _33671 * _33686;
                                precise float _33733 = (-0.0f) - ((_33692 || _33688) ? 0.0f : _33707);
                                precise float _33735 = (-0.0f) - ((_33711 || _33678) ? 0.0f : _33710);
                                precise float _33737 = _33589 + mad(_33670, _33457, _33714);
                                precise float _33738 = (-0.0f) - asfloat(heap_ByteAddressBuffer(_33216).Load<uint>((min(((_33257 < _33225) ? 276u : _33257), 2147483584u) >> 2u) * 4 + 0));
                                precise float _33739 = _33738 * _33718;
                                bool _33740 = _33738 == 0.0f;
                                bool _33741 = _33718 == 0.0f;
                                precise float _33744 = _33588 + mad(_33673, _33457, _33716);
                                precise float _33745 = _33718 * _33718;
                                precise float _33747 = (-0.0f) - ((_33692 || _33697) ? 0.0f : _33719);
                                precise float _33749 = (-0.0f) - ((_33711 || _33683) ? 0.0f : _33726);
                                precise float _33751 = _33671 * _33695;
                                precise float _33754 = _33589 + mad(_33670, _33457, _33722);
                                precise float _33755 = _33588 + mad(_33673, _33457, _33724);
                                precise float _33756 = _33738 * _33729;
                                bool _33757 = _33729 == 0.0f;
                                precise float _33760 = _33729 * _33729;
                                precise float _33762 = (-0.0f) - ((_33711 || _33688) ? 0.0f : _33730);
                                precise float _33764 = _33738 * _33737;
                                bool _33765 = _33737 == 0.0f;
                                precise float _33768 = _33588 + mad(_33673, _33457, _33733);
                                precise float _33769 = _33737 * _33737;
                                precise float _33771 = _33590 + mad(_33674, _33457, _33735);
                                precise float _33772 = (-0.0f) - asfloat(heap_ByteAddressBuffer(_33216).Load<uint>((min(((_33249 < _33225) ? 272u : _33249), 2147483584u) >> 2u) * 4 + 0));
                                precise float _33775 = (-0.0f) - ((_33711 || _33697) ? 0.0f : _33751);
                                precise float _33777 = _33738 * _33754;
                                bool _33778 = _33754 == 0.0f;
                                precise float _33781 = _33588 + mad(_33673, _33457, _33747);
                                precise float _33782 = _33754 * _33754;
                                precise float _33784 = _33590 + mad(_33674, _33457, _33749);
                                precise float _33787 = _33590 + mad(_33674, _33457, _33762);
                                precise float _33790 = (-0.0f) - asfloat(heap_ByteAddressBuffer(_33216).Load<uint>((min(((_33265 < _33225) ? 280u : _33265), 2147483584u) >> 2u) * 4 + 0));
                                float _33791 = mad(_33790, _33771, mad(_33772, _33744, (_33740 || _33741) ? 0.0f : _33739));
                                precise float _33793 = _33590 + mad(_33674, _33457, _33775);
                                float _33796 = mad(_33790, _33784, mad(_33772, _33755, (_33740 || _33757) ? 0.0f : _33756));
                                precise float _33798 = (-0.0f) - _33791;
                                float _33800 = mad(_33790, _33787, mad(_33772, _33768, (_33740 || _33765) ? 0.0f : _33764));
                                float _33802 = mad(_33790, _33793, mad(_33772, _33781, (_33740 || _33778) ? 0.0f : _33777));
                                precise float _33804 = (-0.0f) - _33796;
                                precise float _33807 = (-0.0f) - _33800;
                                precise float _33809 = (-0.0f) - _33802;
                                float _33826 = asfloat((_33330 && (_33332 && ((0u != _33395) && (sqrt(mad(_33798, _33791, mad(_33771, _33771, mad(_33744, _33744, _33741 ? 0.0f : _33745)))) < _33515)))) ? 1065353216u : 0u);
                                precise float _33827 = _33378 * _33826;
                                float _33831 = ((_33378 == 0.0f) || (_33826 == 0.0f)) ? 0.0f : _33827;
                                float _33836 = asfloat((_33330 && (_33332 && ((0u != _33402) && (sqrt(mad(_33804, _33796, mad(_33784, _33784, mad(_33755, _33755, _33757 ? 0.0f : _33760)))) < _33515)))) ? 1065353216u : 0u);
                                precise float _33837 = _33374 * _33836;
                                float _33841 = ((_33374 == 0.0f) || (_33836 == 0.0f)) ? 0.0f : _33837;
                                float _33846 = asfloat((_33330 && (_33332 && ((0u != _33407) && (sqrt(mad(_33807, _33800, mad(_33787, _33787, mad(_33768, _33768, _33765 ? 0.0f : _33769)))) < _33515)))) ? 1065353216u : 0u);
                                precise float _33848 = _33382 * _33846;
                                float _33852 = ((_33382 == 0.0f) || (_33846 == 0.0f)) ? 0.0f : _33848;
                                float _33853 = asfloat((_33330 && (_33332 && ((0u != _33400) && (sqrt(mad(_33809, _33802, mad(_33793, _33793, mad(_33781, _33781, _33778 ? 0.0f : _33782)))) < _33515)))) ? 1065353216u : 0u);
                                precise float _33855 = _33385 * _33853;
                                float _33859 = ((_33385 == 0.0f) || (_33853 == 0.0f)) ? 0.0f : _33855;
                                precise float _33860 = mad(_33382, _33846, _33831) + mad(_33385, _33853, _33841);
                                uint _35643;
                                uint _35644;
                                uint _35645;
                                uint _35646;
                                if (9.9999997473787516355514526367188e-05f < _33860)
                                {
                                    precise float _33862 = 1.0f / _33860;
                                    precise float _33863 = _33862 * _33831;
                                    bool _33864 = _33862 == 0.0f;
                                    float _33867 = (_33864 || (_33831 == 0.0f)) ? 0.0f : _33863;
                                    precise float _33868 = _33862 * _33852;
                                    float _33871 = (_33864 || (_33852 == 0.0f)) ? 0.0f : _33868;
                                    precise float _33872 = _33862 * _33841;
                                    float _33875 = (_33864 || (_33841 == 0.0f)) ? 0.0f : _33872;
                                    precise float _33876 = _33862 * _33859;
                                    float _33879 = (_33864 || (_33859 == 0.0f)) ? 0.0f : _33876;
                                    precise float _33880 = _33415 * _33867;
                                    bool _33882 = _33867 == 0.0f;
                                    precise float _33885 = _33418 * _33867;
                                    float _33893 = mad(float(_33400 & 255u), _33879, mad(float(_33402 & 255u), _33875, mad(float(_33407 & 255u), _33871, ((_33415 == 0.0f) || _33882) ? 0.0f : _33880)));
                                    uint _33894 = asuint(_33893);
                                    float _33895 = mad((_33410 == 0.0f) ? 0.0f : _33421, _33879, mad((_33413 == 0.0f) ? 0.0f : _33431, _33875, mad((_33398 == 0.0f) ? 0.0f : _33428, _33871, ((_33418 == 0.0f) || _33882) ? 0.0f : _33885)));
                                    precise float _33897 = 1.0f + _33893;
                                    uint _33899 = _33015 ? asuint(_33897) : _33894;
                                    precise float _33901 = asfloat(_33244) - _33895;
                                    uint _33907 = _33899 | _32309;
                                    uint _33913 = _33015 ? asuint(((_33907 & 2147483647u) == 0u) ? asfloat(_33907) : min(asfloat(_33899), asfloat(_32309))) : _33894;
                                    precise float _33925 = 1.0f / asfloat(_33015 ? asuint((((1065353216u | _33913) & 2147483647u) == 0u) ? asfloat(1065353216u & _33913) : max(1.0f, asfloat(_33913))) : _32309);
                                    uint _33927 = _33015 ? asuint(_33925) : _32309;
                                    _35643 = _33913;
                                    _35644 = _33015 ? asuint(mad(asfloat(_33927), asfloat(_33015 ? asuint(_33901) : _24739), _33895)) : asuint(_33895);
                                    _35645 = _33927;
                                    _35646 = 0u;
                                }
                                else
                                {
                                    _35643 = 1065353216u;
                                    _35644 = _33244;
                                    _35645 = _32309;
                                    _35646 = 4294967295u;
                                }
                                _33933 = _35643;
                                _33934 = _35644;
                                _33935 = _35645;
                                _33936 = _35646;
                            }
                            bool _33937 = 4294967295u == _33936;
                            bool _33938 = _24842 && _33937;
                            bool _33942 = _223 ? (_24755 ? _33937 : _33938) : (_24755 ? _33937 : (_24834 ? _33938 : _33937));
                            precise float _33945 = 1.0f / abs(_33130);
                            precise float _33948 = (-0.0f) - _18109;
                            bool _33957 = _33937 && (abs(asfloat(_33942 ? asuint(mad(_33948, asfloat(_33942 ? asuint(_33945) : _33935), 1.0f)) : _33935)) >= asfloat(_32215 ? 1024416809u : asuint(mad(_32276, 0.01500000059604644775390625f, 0.0199999995529651641845703125f))));
                            bool _33958 = _24842 && _33957;
                            _33965 = _33933;
                            _33966 = _33934;
                            _33967 = _33942 ? ((_223 ? (_24755 ? _33957 : _33958) : (_24755 ? _33957 : (_24834 ? _33958 : _33957))) ? uint(_33942) : 0u) : 0u;
                        }
                        uint _34056;
                        uint _34057;
                        if (0u != _33967)
                        {
                            precise float _33971 = 1.0f / abs(asfloat(_24818));
                            float _33972 = asfloat(_32258);
                            precise float _33973 = 0.25f * _33972;
                            bool _33974 = _33972 == 0.0f;
                            precise float _33976 = 1.0f / _18109;
                            precise float _33980 = 1.0f / abs(asfloat(_24830));
                            precise float _33982 = (-0.0f) - abs(_33130);
                            float _33984 = asfloat(_32264);
                            precise float _33988 = 1.0f / abs(asfloat(_24825));
                            bool _33991 = 0.02500000037252902984619140625f > abs(mad(_33982, _33971, 1.0f));
                            float _33992 = asfloat(_32232);
                            bool _33997 = 0.02500000037252902984619140625f > abs(mad(_33982, _33976, 1.0f));
                            bool _34000 = 0.02500000037252902984619140625f > abs(mad(_33982, _33980, 1.0f));
                            bool _34004 = 0.02500000037252902984619140625f > abs(mad(_33982, _33988, 1.0f));
                            uint _35641;
                            uint _35642;
                            if (_33991 ? false : (_33997 ? false : (_34000 ? false : (!_34004))))
                            {
                                _35641 = 0u;
                                _35642 = asuint(mad(0.25f, _33992, mad(0.25f, _33984, mad(0.25f, _24832, _33974 ? 0.0f : _33973))));
                            }
                            else
                            {
                                float _34011 = asfloat(_33997 ? 1065353216u : 0u);
                                float _34012 = asfloat(_33991 ? 1065353216u : 0u);
                                precise float _34013 = _34011 + _34012;
                                float _34014 = asfloat(_34004 ? 1065353216u : 0u);
                                float _34015 = asfloat(_34000 ? 1065353216u : 0u);
                                precise float _34016 = _34014 + _34015;
                                precise float _34017 = _34013 + _34016;
                                precise float _34018 = 1.0f / _34017;
                                precise float _34019 = _34018 * _34012;
                                bool _34020 = _34018 == 0.0f;
                                float _34023 = (_34020 || (_34012 == 0.0f)) ? 0.0f : _34019;
                                precise float _34024 = _34018 * _34011;
                                float _34027 = (_34020 || (_34011 == 0.0f)) ? 0.0f : _34024;
                                precise float _34028 = _34018 * _34015;
                                float _34031 = (_34020 || (_34015 == 0.0f)) ? 0.0f : _34028;
                                precise float _34032 = _34018 * _34014;
                                float _34035 = (_34020 || (_34014 == 0.0f)) ? 0.0f : _34032;
                                precise float _34036 = _33972 * _34023;
                                bool _34037 = _34023 == 0.0f;
                                float _34040 = asfloat(_32271);
                                precise float _34041 = _34040 * _34023;
                                _35641 = asuint(mad(asfloat(_32259), _34035, mad(asfloat(_32281), _34031, mad(asfloat(_32249), _34027, ((_34040 == 0.0f) || _34037) ? 0.0f : _34041))));
                                _35642 = asuint(mad(_33992, _34035, mad(_33984, _34031, mad(_24832, _34027, (_33974 || _34037) ? 0.0f : _34036))));
                            }
                            _34056 = _35641;
                            _34057 = _35642;
                        }
                        else
                        {
                            _34056 = _33965;
                            _34057 = _33966;
                        }
                        uint _34060 = (0.000244140625f <= asfloat(_34057)) ? _34057 : 0u;
                        float _34066 = asfloat(_34060);
                        uint _34081;
                        uint _34082;
                        uint _34083;
                        if (countbits(WaveActiveBallot(!(asfloat(WaveReadLaneAt(_34060, firstbitlow(WaveActiveBallot(true).x))) == _34066)).x) != 0u)
                        {
                            _34081 = 0u;
                            _34082 = 0u;
                            _34083 = 0u;
                        }
                        else
                        {
                            _34081 = _33031 ? 4294967295u : 0u;
                            _34082 = ((0.0f == _34066) && ((0.0f == _33021) && _33031)) ? 128u : 0u;
                            _34083 = ((1.0f == _34066) && (_33031 && (1.0f == _33021))) ? 32u : 0u;
                        }
                        precise float _34086 = 0.5f + asfloat(_34056);
                        uint _34087 = uint(_34086);
                        heap_RWTexture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((_32963 >> 2u) * 4 + 0))), NULL_SLOT))[uint2(_17460, _17461)] = asfloat((((15u < _34087) ? 15u : _34087) << 8u) | uint(mad(255.0f, sqrt(_34066), 0.5f))).xxxx;
                        uint _34122;
                        if (_32974)
                        {
                            bool _34109 = !(!(0.0f <= _24771));
                            uint _35640;
                            if (countbits(WaveActiveBallot(_34109).x) != 0u)
                            {
                                _35640 = (((countbits(WaveActiveBallot(_24745 ? false : _34109).x) != 0u) ? 0u : 1u) != 0u) ? 16u : 0u;
                            }
                            else
                            {
                                _35640 = 0u;
                            }
                            _34122 = _35640;
                        }
                        else
                        {
                            _34122 = 0u;
                        }
                        float _34144 = asfloat(_33015 ? _33001 : asuint((((1069547520u | _33001) & 2147483647u) == 0u) ? asfloat(1069547520u & _33001) : max(1.5f, asfloat(_33001))));
                        precise float _34145 = 0.02083333395421504974365234375f * _34144;
                        bool _34149 = 4294967295u == _34081;
                        heap_RWTexture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((_114 >> 2u) * 4 + 0))), NULL_SLOT))[uint2(_132, _130)] = asfloat(((_34082 | (_32219 ? 2u : 0u)) | _34083) | _34122).xxxx;
                        float _34155 = asfloat(_34149 ? 0u : asuint((_34144 == 0.0f) ? 0.0f : _34145));
                        heap_RWTexture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((min((((_104 + 288u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0))), NULL_SLOT))[uint2(_132, _130)] = float4(_34155, asfloat(_34149 ? 0u : 1065353216u), _34155, _34155);
                    }
                    _36601 = _36600;
                }
                else
                {
                    _36601 = _36595;
                }
                _36602 = _36601;
            }
            _35492 = _36602;
        }
        else
        {
            _35492 = _36591;
        }
        if (_35492)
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
