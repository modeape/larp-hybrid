// a10179ab7eda0dc3, compute: CS_TransmissionVolumetrics_VolumePortalsOnly, the in-scatter and transmittance
// of the water's volumes over the half-size image, and the froxel slices they feed. Each group of 8 x 8 threads
// is one console wave of 64 over an 8 x 8 block of pixels (lane = y * 8 + x).
//
// The text: written by hand from the console listing (addresses below are the
// first copy's), with the translation's decompiled HLSL read beside it for the views' types, and
// CS_TransmissionVolumetricsSubmerged 926c46bab3b86bd6 as the model of the march and the lights, each part read
// again here at this program's addresses. Against the translation (dxil-ops) the texture stores, comparison
// samples and gathers are the same in number; samples 68 -> 49, texture loads 12 -> 8 and typed-buffer loads 10
// -> 9 because the per-lane part before the march (setup) is made once here and once per copy there.
//
// What it does.
// - Entry (0x0-0x1b0): the pixel (group * 8 + thread); a lane is live within B+0x2c0 [0x10], [0x14] taken as
//   integers (0x54-0x74). It gathers B+0x160 and B+0x100 at the pixel (0xbc, 0xc4). Lanes where the greatest of
//   the first exceeds the greatest of the second leave (0xec). Of the rest, those with both gathers all zero
//   store 0 to B+0x260 and (1, 1, 1, 0) to B+0x240 (0x198, 0x1a0); those with only the first all zero run the
//   first copy (0x1b4-0x5710), those with the first not all zero the second (0x571c-0xab40).
// - The two copies are taken as one body (run_copy). Shown: as multisets of instructions, with register numbers,
//   moves, spills, waits and branches taken out, the second's are the first's but for 26 and 25 that differ in
//   encoding (image addresses as a list or a range, v_fma or v_fmac, VOP2 or VOP3, vcc_hi as a scratch scalar,
//   s_add or s_addk, the operands' order in v_fma_mix), one reload of B+0x40's descriptor in the first and one
//   more s_setreg in the second. Not shown: that the data flows the same way in each; the first was read
//   instruction by instruction, the second was not.
// - setup() (0x1d8-0x1e1c), the per-lane part of a copy: the least of the four depths and its texel's offset, the
//   near and far distances, the ray and the march's length (far - near, at least 0), the dither, the water mask,
//   the scattering colours, the current, the phases, the detail map's shadow, the sun's colour, the flags. Every
//   lane of a copy marches.
// - Per copy: the LDS least (f16 near distance << 16 | y << 8 | x) and greatest (f16 far distance, y, x) over the
//   copy's lanes name `first` and `chosen`. `first` writes slices 0 to its near distance's of B+0x1e0 and B+0x200
//   (0x488-0x724). The detail shadow is averaged over the quad (0x1a70-0x1ac0). A march of 6 segments
//   (0x1e20-0x4d98): segment i spans 0.2425 (2^(1.6667 i) - 1) to 0.2425 (2^(1.6667 (i + 1)) - 1), the last
//   ending at the lane's length, sampled at a dithered point; a lane leaves when the point is past its length
//   (0x1eb8) or its transmittance is 0 (0x1ed4-0x1ef0). Each sample: the medium, the sun's shadow (cloud map and
//   cascades), the caustics, the sun's in-scatter, the ambient, the cluster's lights (light_one, 0x2fb0-0x47f8),
//   the step (0x48ac-0x4994); the wave's averages go into the segment's slices by the chosen lane
//   (0x4990-0x4d6c). After: the same for the lanes that left, with their last segment (0x4db4-0x51b4); the far
//   in-scatter of B+0x120 added, and the same over the copy's lanes for the slices from the far distance to
//   B+0x180's for the 8 x 8 tile (0x51ec-0x5654); the outputs B+0x260, B+0x240, B+0x1c0, B+0x220 at the pixel
//   (0x565c-0x5708).
//
// Loops, each with the console's exit; the translator's 4096 guards are not written.
// - The march: i from 0, the counter > 5 ends it (0x4d94); or no lane left (0x1ec8, 0x1f00; both to 0x4da0).
// - The light words: w from the least first light's word to the greatest last light's, w == the greatest ends it
//   (0x4810); a lane enters only with least <= greatest and a non-zero cluster word (0x2dd0-0x2e00).
// - The bits of a word: the lowest removed each pass, none left ends it (0x2f88-0x480c).
// - A light's planes: kk < n, n = the record's word >> 24, at most 255 (0x31d8-0x3234).
// - The slices (store_slices): z from lo, z >= top ends it, top at most 67 (0x6b8-0x724, 0x4d18-0x4d6c,
//   0x5158-0x51b4, 0x55f8-0x5654). Run by the storing lane alone (chosen or first), with its own lo and top: on
//   the console the loop runs under that lane's EXEC, never empty there. A run stopped this program at the
//   translation's 4096 guard in the step's slice loop (0x4d18-0x4d6c) and in the second copy's light words
//   (0x82e8-0x9c5c).
//
// The LDS words. On the console thread (0, 0), when it is a lane of the copy, writes LDS dword 0 = 0 and dword 1
// = 0xffffffff (0x1c0-0x1cc; 0x5728-0x5734 in the second copy) before the copy's max and min (0x3f8, 0x400; read
// at 0x40c). When it is not, nothing writes them; the translator's by_hash (larp-shader emit/by_hash/code.rs)
// has every lane of the copy write them. Here thread (0, 0) of the group writes both identities before every copy
// that runs, whichever copy it belongs to, then a barrier, the copy's lanes' atomics, a barrier: a group whose
// thread 0 is dry and other lanes water gets the least and greatest of the copy's own lanes, by_hash's values.
//
// Devices of the translator not written here, and why.
// - Its first-lane reads: every v_readfirstlane of the first copy (0x1ca4-0x1db8, 0x1e98, 0x2320, 0x232c, 0x2c20,
//   0x2ea8, 0x2f90, 0x4cd4, 0x4cd8) reads a value made from scalar registers and constants alone (the setup's
//   words and the sun's colour from a sample at a scalar coordinate, the segment's start, the cascade flags, the
//   division's reciprocal, the word counter, the bits, the slices), so it is the lane's own; but 0x2f68, which
//   reads the OR below.
// - Its count of host waves as the console lane: the console lane is the thread's index in the group (x = index %
//   8, y = index / 8). The waves still take a number each, for their dwords of the meetings.
// - The OR over the wave of the lanes' light words (0x2ee4-0x2f34) and the skip over the wave (0x2e04): the
//   console walks the bits of the OR and a lane takes those in its own word, lowest first; each lane here walks
//   its own word's bits of the same mask, lowest first: the same lights in the same order. Nothing else between
//   the skip and its target passes data between lanes (light_one has no operation across lanes). The light is
//   then the lane's own number where the console's is the wave's, so the views of its shadow, gobo and
//   projection textures are indexed per lane (NonUniformResourceIndex).
// - The two tests over the wave at the march's head (0x1ec8, 0x1f00; both to 0x4da0) branch to the same place:
//   one test after both exits. The skip over the wave of the block of the lanes that left (0x4dbc): with none it
//   stores nothing, so the block runs without it.
// - The sums of 0 and of 1 before the march (0x488-0x4d0, 0x5ac-0x5f8) are 0 and the count, exactly (64 lanes at
//   most): one meeting, the count. The counts are integers here; the console adds 1.0 in f64 after an s_setreg of
//   the f64 rounding mode to nearest (0x4ac8, 0x4ef8, 0x5378), which cannot change a count.
// Meetings kept (data between lanes), each one barrier, the host waves' parts in their own dwords of one of two
// alternating sets: the test that skips a copy with no lane (0x1b0, 0x5718); the count before the march; per pass
// the test that ends the march, the least first and greatest last light (0x2d08-0x2db0), the step's sums and
// count (0x4990-0x4c5c); the sums and count of the lanes that left and of the copy's lanes after the march. The
// LDS max and min keep their two barriers; none after the read: LDS is written again only by the next copy, after
// that copy's first meeting. The detail shadow's exchanges (0x1a70-0x1ac0): QuadReadAcrossDiagonal and
// QuadReadAcrossY over the group's quads of consecutive indices, the console's quad_perm [3,2,1,0] and [2,3,0,1]
// over lanes 4k..4k+3.
//
// Slots and bounds.
// - Each table entry is read from its list once, at the start (views_init), with its view's shift; the handles
//   are made where the console loads the descriptor. The slot's min(word, 999999) stays.
// - The read of a table's list has no bound (below 2^29 by its arithmetic). A heap index from an address word (a
//   light's shadow, gobo and projection maps) keeps one bound, min(x, 606782).
// - Typed-buffer indices the listing bounds have no bound: A+0x2e0 at (x & 0x7f) | ((y << 7) & 0x3f80) | ((z <<
//   14) & 0xc000) (0x159c-0x15e8), A+0xc0 at 1024 (0x2b38) and at min(k, 0x3ff) (0x2bd4). The cluster's words
//   (A+0x2c0) keep theirs.
// - Raw views keep the wrap test and the bound at every offset: a word with bit 31 makes the view a constant view
//   (the translation's test), whose base the listing does not bound.
// Float forms.
// - The console's min and max with a non-zero constant operand (0x1f3c, 0x25cc, 0x26ac, 0x272c, 0x4660, 0x4670,
//   0x48e0-0x48f0) are plain min and max: the select that orders -0 below +0 needs both operands zero. The median
//   at 0x8e0 has ordered constant bounds: clamp.
// - Every other legacy multiply, min, max and median keeps the console's form: that no operand is infinite or
//   NaN, or that the sign of a zero is not read, is not shown.
//
// Not established.
// - The record at A+0x20 (0x9f4, buffer_load idxen) is read at index * 64, the translation's stride; the
//   descriptor's own stride is not read.
// - The detail shadow's quad partners outside the copy: the console reads whatever their v74 holds; here 0, as
//   the translation. A partner's word read as a float can be NaN, and then ds = 1 - ramp, which is the console's
//   own result for a NaN and is kept.
// - The slices' loops: lo is not bounded below by the listing (68 * A+0x180 [0x250] * log2(1 + x * [0x254]), x in
//   [0, 1], made an integer). With the title's values the loop makes top - lo + 1 passes, as on the console. The
//   host's float-to-integer conversion of an out-of-range value or a NaN is the driver's (v_cvt_i32_f32 saturates
//   and gives 0 for a NaN).
// - The gobo and projection cubes (0x3bd0-0x3e24) are sampled here as cubes with the console's direction; the
//   console picks the face with v_cubeid and samples the face with its own coordinates. Where two components tie
//   in magnitude the face may differ.
// - The order of the wave sums: the console adds by DPP rows; here each host wave adds its lanes and then wave
//   0's sum plus the others' (the translation's order).
// - The LDS words where thread (0, 0) is not a lane of a copy: by_hash's values (above), not what the unpatched
//   console code reads.

#include "view_heap_layout.hlsli"

#define P precise

cbuffer UserData : register(b0, space0) { uint4 ud[2]; };

ByteAddressBuffer table_lists : register(t252, space1);
ByteAddressBuffer view_shifts : register(t253, space1);

SamplerState samp_a : register(s0, space0);              // 0x92, 0x00c00000, 0x14000000, 0
SamplerState samp_b : register(s1, space0);              // 0x92, 0x00c00000, 0x14500000, 0
SamplerState samp_e : register(s2, space0);              // 0, 0x00c00000, 0x18500000, 0
SamplerState samp_d : register(s3, space0);              // 0x1b6, 0x00c00000, 0x18500000, 0
SamplerComparisonState samp_f : register(s4, space0);    // 0x3092, 0x00c00000, 0x18500000, 0
SamplerState samp_c : register(s5, space0);              // 0x92, 0x00c00000, 0x18500000, 0

static const uint MAX_BYTE = 2147483584u;
static const uint MAX_ELEMENT = 134217727u;

// ---- views ----
uint entry(uint table, uint b) { return table_lists.Load(((table + b) >> 5u) << 2u); }   // below 2^29: no bound
uint tbl_a(uint b) { return entry(ud[1].x, b); }   // table 0 (user-data dword 4, s[4:5])
uint tbl_b(uint b) { return entry(ud[1].y, b); }   // table 1 (user-data dword 5, s[84:85])

// A constant view (README "Descriptors"): its dwords as raw bytes.
struct Cbv { uint slot; uint base; };
Cbv cbv(uint e)
{
    Cbv c;
    bool placed = (e >> 31u) != 0u;
    c.slot = min(placed ? HEAP_VIEW_SLOT : e, NULL_SLOT);
    c.base = placed ? (e << 4u) : 0u;
    return c;
}
uint cbv_u(Cbv c, uint off)
{
    ByteAddressBuffer b = ResourceDescriptorHeap[c.slot];
    return b.Load((min(c.base + off, MAX_BYTE) >> 2u) << 2u);
}
float cbv_f(Cbv c, uint off) { return asfloat(cbv_u(c, off)); }

// A buffer view read by scalar loads: a constant view where the word is placed (bit 31), else a raw view
// read at the console's byte offset plus the view's shift (t253).
struct Raw { uint slot; uint shift; };
Raw raw(uint e)
{
    Raw r;
    bool placed = (e >> 31u) != 0u;
    r.slot = min(placed ? HEAP_VIEW_SLOT : e, NULL_SLOT);
    r.shift = placed ? (e << 4u) : view_shifts.Load(min(min(e, 2097151u) << 2u, MAX_BYTE));
    return r;
}
uint raw_u(Raw r, uint off)
{
    uint a = off + r.shift;
    ByteAddressBuffer b = ResourceDescriptorHeap[r.slot];
    return b.Load((min(a < r.shift ? off : a, MAX_BYTE) >> 2u) << 2u);
}
float raw_f(Raw r, uint off) { return asfloat(raw_u(r, off)); }

uint heap_index(uint w) { return min((w << 5u) >> 5u, TITLE_LIMIT); }   // s_load_dwordx8 s[6:7] + (w << 5)

// ---- the console's arithmetic ----
float lmul(float a, float b) { P float r = a * b; return (a == 0.0f || b == 0.0f) ? 0.0f : r; }   // v_mul_legacy_f32
float fmin_c(float a, float b) { uint o = asuint(a) | asuint(b); P float r = min(a, b); return (o & 0x7fffffffu) == 0u ? asfloat(o) : r; }
float fmax_c(float a, float b) { uint o = asuint(a) | asuint(b); P float r = max(a, b); return (o & 0x7fffffffu) == 0u ? asfloat(asuint(a) & asuint(b)) : r; }
float med3(float a, float b, float c) { P float lo = min(a, b); P float r = isnan(a) ? min(lo, c) : max(lo, min(max(a, b), c)); return r; }
float fract_c(float x) { P float f = frac(x); return f >= 1.0f ? asfloat(0x3f7fffffu) : f; }
float rcp_c(float x) { P float r = 1.0f / x; return r; }
float sat(float x) { P float r = saturate(x); return r; }
float h_lo(uint w) { return f16tof32(w); }
float h_hi(uint w) { return f16tof32(w >> 16u); }
float ubyte(uint w, uint n) { return float((w >> (8u * n)) & 0xffu); }
uint mad_u24(uint a, uint b, uint c) { return (a & 0xffffffu) * (b & 0xffffffu) + c; }
uint mulhi_u32(uint a, uint b) { return uint((uint64_t(a) * uint64_t(b)) >> 32u); }
// v_sin_f32 / v_cos_f32: the argument in turns.
float sin_c(float x) { P float f = x - round(x); f = x == 0.0f ? x : f; P float r = sin(f * 6.283185482025146484375f); return abs(f) == 0.5f ? 0.0f : r; }
float cos_c(float x) { P float f = x - round(x); f = x == 0.0f ? x : f; P float r = cos(f * 6.283185482025146484375f); return abs(f) == 0.25f ? 0.0f : r; }

// v_cvt_f16_f32 (round to nearest even), the bits. The bits are a min/max key below, so a NaN keeps its sign and
// the top of its payload as the console's does: float16_t() alone gives one NaN, 0x7fff, for every NaN.
uint f16_bits(float f)
{
    uint x = asuint(f);
    if ((x & 0x7fffffffu) > 0x7f800000u) return ((x >> 16u) & 0x8000u) | 0x7e00u | ((x >> 13u) & 0x3ffu);
    return uint(asuint16(float16_t(f)));
}

// The console's unsigned division sequence (0x2c08-0x2ca8: v_rcp_iflag_f32 of the divisor, two corrections).
uint udiv_c(uint n, uint d)
{
    P float r = rcp_c(float(d));
    uint k = uint(lmul(asfloat(0x4f7ffffeu), r));
    k += mulhi_u32(k, (0u - d) * k);
    uint q = mulhi_u32(n, k);
    uint rem = n - q * d;
    if (rem >= d) { rem -= d; q += 1u; }
    if (rem >= d) q += 1u;
    return q;
}

// The views, each read from its table once at the start: the tables' lists do not change within a
// dispatch. A slot keeps its bound min(word, 999999).
static Raw rA_0;
static Raw rA_20;
static Raw rA_80;
static Raw rA_120;
static Raw rA_180;
static Raw rA_1e0;
static Raw rA_200;
static Raw rA_220;
static Raw rA_240;
static Raw rB_0;
static Raw rB_40;
static Cbv cA_980;
static Cbv cA_9a0;
static Cbv cA_9c0;
static Cbv cA_9e0;
static Cbv cB_280;
static Cbv cB_2a0;
static Cbv cB_2c0;
static Cbv cB_2e0;
static uint sA_c0;
static uint sA_2c0;
static uint sA_2e0;
static uint sA_3e0;
static uint sA_440;
static uint sA_4a0;
static uint sA_4e0;
static uint sA_5a0;
static uint sA_660;
static uint sA_680;
static uint sA_700;
static uint sA_780;
static uint sA_800;
static uint sA_880;
static uint sA_8a0;
static uint sA_8c0;
static uint sA_8e0;
static uint sA_900;
static uint sA_920;
static uint sB_60;
static uint sB_80;
static uint sB_a0;
static uint sB_e0;
static uint sB_100;
static uint sB_120;
static uint sB_140;
static uint sB_160;
static uint sB_180;
static uint sB_1c0;
static uint sB_1e0;
static uint sB_200;
static uint sB_220;
static uint sB_240;
static uint sB_260;
void views_init()
{
    rA_0 = raw(tbl_a(0x0u));
    rA_20 = raw(tbl_a(0x20u));
    rA_80 = raw(tbl_a(0x80u));
    rA_120 = raw(tbl_a(0x120u));
    rA_180 = raw(tbl_a(0x180u));
    rA_1e0 = raw(tbl_a(0x1e0u));
    rA_200 = raw(tbl_a(0x200u));
    rA_220 = raw(tbl_a(0x220u));
    rA_240 = raw(tbl_a(0x240u));
    rB_0 = raw(tbl_b(0x0u));
    rB_40 = raw(tbl_b(0x40u));
    cA_980 = cbv(tbl_a(0x980u));
    cA_9a0 = cbv(tbl_a(0x9a0u));
    cA_9c0 = cbv(tbl_a(0x9c0u));
    cA_9e0 = cbv(tbl_a(0x9e0u));
    cB_280 = cbv(tbl_b(0x280u));
    cB_2a0 = cbv(tbl_b(0x2a0u));
    cB_2c0 = cbv(tbl_b(0x2c0u));
    cB_2e0 = cbv(tbl_b(0x2e0u));
    sA_c0 = min(tbl_a(0xc0u), NULL_SLOT);
    sA_2c0 = min(tbl_a(0x2c0u), NULL_SLOT);
    sA_2e0 = min(tbl_a(0x2e0u), NULL_SLOT);
    sA_3e0 = min(tbl_a(0x3e0u), NULL_SLOT);
    sA_440 = min(tbl_a(0x440u), NULL_SLOT);
    sA_4a0 = min(tbl_a(0x4a0u), NULL_SLOT);
    sA_4e0 = min(tbl_a(0x4e0u), NULL_SLOT);
    sA_5a0 = min(tbl_a(0x5a0u), NULL_SLOT);
    sA_660 = min(tbl_a(0x660u), NULL_SLOT);
    sA_680 = min(tbl_a(0x680u), NULL_SLOT);
    sA_700 = min(tbl_a(0x700u), NULL_SLOT);
    sA_780 = min(tbl_a(0x780u), NULL_SLOT);
    sA_800 = min(tbl_a(0x800u), NULL_SLOT);
    sA_880 = min(tbl_a(0x880u), NULL_SLOT);
    sA_8a0 = min(tbl_a(0x8a0u), NULL_SLOT);
    sA_8c0 = min(tbl_a(0x8c0u), NULL_SLOT);
    sA_8e0 = min(tbl_a(0x8e0u), NULL_SLOT);
    sA_900 = min(tbl_a(0x900u), NULL_SLOT);
    sA_920 = min(tbl_a(0x920u), NULL_SLOT);
    sB_60 = min(tbl_b(0x60u), NULL_SLOT);
    sB_80 = min(tbl_b(0x80u), NULL_SLOT);
    sB_a0 = min(tbl_b(0xa0u), NULL_SLOT);
    sB_e0 = min(tbl_b(0xe0u), NULL_SLOT);
    sB_100 = min(tbl_b(0x100u), NULL_SLOT);
    sB_120 = min(tbl_b(0x120u), NULL_SLOT);
    sB_140 = min(tbl_b(0x140u), NULL_SLOT);
    sB_160 = min(tbl_b(0x160u), NULL_SLOT);
    sB_180 = min(tbl_b(0x180u), NULL_SLOT);
    sB_1c0 = min(tbl_b(0x1c0u), NULL_SLOT);
    sB_1e0 = min(tbl_b(0x1e0u), NULL_SLOT);
    sB_200 = min(tbl_b(0x200u), NULL_SLOT);
    sB_220 = min(tbl_b(0x220u), NULL_SLOT);
    sB_240 = min(tbl_b(0x240u), NULL_SLOT);
    sB_260 = min(tbl_b(0x260u), NULL_SLOT);
}

// ---- group memory ----
// g_lds: the console's LDS dwords 0 (the greatest key) and 1 (the least key).
// g_meet: the meetings through which a wave-wide value of the console's wave of 64 is made from the host
// waves' own: each host wave writes its parts into its own dwords, one barrier, every thread reads them all.
// The two sets alternate, so a meeting's dwords are written again only after the next meeting's barrier,
// which every thread passes after its reads: no barrier after the reads. Every meeting is called by every
// thread of the group, in the same order.
groupshared uint g_lds[2];
static const uint MAX_WAVES = 16u;                                // 64 threads, waves of 4 lanes or more
groupshared uint g_meet[2][MAX_WAVES][8];
groupshared uint g_count;
static uint wave_id;          // the host wave's index in the group
static uint wave_n;           // host waves in the group
static uint meet_set;         // the set of g_meet the next meeting uses

void meet_put(uint k, uint v) { if (WaveIsFirstLane()) g_meet[meet_set][wave_id][k] = v; }
uint meet_get(uint w, uint k) { return g_meet[meet_set][w][k]; }

bool group_any(bool b)
{
    meet_put(0u, WaveActiveAnyTrue(b) ? 1u : 0u);
    GroupMemoryBarrierWithGroupSync();
    uint r = 0u;
    for (uint k = 0u; k < wave_n; k++) r |= meet_get(k, 0u);
    meet_set ^= 1u;
    return r != 0u;
}
uint group_count(bool act)
{
    meet_put(0u, WaveActiveCountBits(act));
    GroupMemoryBarrierWithGroupSync();
    uint r = 0u;
    for (uint k = 0u; k < wave_n; k++) r += meet_get(k, 0u);
    meet_set ^= 1u;
    return r;
}
// The least of lo and the greatest of hi over the lanes in act.
uint2 group_min_max(bool act, uint lo, uint hi)
{
    meet_put(0u, WaveActiveMin(act ? lo : 0xffffffffu));
    meet_put(1u, WaveActiveMax(act ? hi : 0u));
    GroupMemoryBarrierWithGroupSync();
    uint2 r = uint2(0xffffffffu, 0u);
    for (uint k = 0u; k < wave_n; k++) r = uint2(min(r.x, meet_get(k, 0u)), max(r.y, meet_get(k, 1u)));
    meet_set ^= 1u;
    return r;
}
// The sums of s and t and the count over the lanes in act: each host wave's sum, then wave 0's plus the others'.
struct Sums { float3 s, t; float n; };
Sums group_sums(bool act, float3 s, float3 t)
{
    meet_put(0u, asuint(WaveActiveSum(act ? s.x : 0.0f)));
    meet_put(1u, asuint(WaveActiveSum(act ? s.y : 0.0f)));
    meet_put(2u, asuint(WaveActiveSum(act ? s.z : 0.0f)));
    meet_put(3u, asuint(WaveActiveSum(act ? t.x : 0.0f)));
    meet_put(4u, asuint(WaveActiveSum(act ? t.y : 0.0f)));
    meet_put(5u, asuint(WaveActiveSum(act ? t.z : 0.0f)));
    meet_put(6u, WaveActiveCountBits(act));
    GroupMemoryBarrierWithGroupSync();
    P float3 rs = float3(asfloat(meet_get(0u, 0u)), asfloat(meet_get(0u, 1u)), asfloat(meet_get(0u, 2u)));
    P float3 rt = float3(asfloat(meet_get(0u, 3u)), asfloat(meet_get(0u, 4u)), asfloat(meet_get(0u, 5u)));
    uint n = meet_get(0u, 6u);
    for (uint k = 1u; k < wave_n; k++) {
        rs = rs + float3(asfloat(meet_get(k, 0u)), asfloat(meet_get(k, 1u)), asfloat(meet_get(k, 2u)));
        rt = rt + float3(asfloat(meet_get(k, 3u)), asfloat(meet_get(k, 4u)), asfloat(meet_get(k, 5u)));
        n += meet_get(k, 6u);
    }
    meet_set ^= 1u;
    Sums r;
    r.s = rs; r.t = rt; r.n = float(n);
    return r;
}

// ---- what every lane of a copy computes before the march, without the other lanes (0x1b4-0x1e1c) ----
struct Setup
{
    uint px, py;                     // v6, v7
    float u, v;                      // v8, v9
    float o19, o20;                  // v19, v20: the two depths the transmittance's output tests (0x567c)
    float z21;                       // v21: the near distance (LDS key 0x3c4)
    float dist;                      // v22: the far distance (LDS key 0x3d4)
    float dlim;                      // v29: the march's length
    float dither;                    // v28
    float3 n;                        // v27, v26, v25: the normalised ray
    float posx, posy, posz;          // v24, v23, v52: z21 * ray
    float3 p0;                       // v30, v31, v32: the near point less B+0x2a0 [0xc0..0xc8]
    float pl2;                       // v78: |pos|^2
    float d37;                       // v37
    float3 view;                     // v35, v34, v36
    float mskv;                      // v33
    float3 sa, ea, sb, eb;           // v38..v40, v45..v47, v42..v44, v49..v51
    float sck;                       // v41
    float bitf, bitn;                // v81, v82
    float g750;                      // v48
    float ph_a, ph_b, ph_c;          // v65, v63, v64
    float ph_da, ph_db, ph_dc;       // v75, v76, v77
    float sun_r, sun_g, sun_b;       // v52, v53, v54 at 0x1c58, 0x1c6c, 0x1c88 (first-lane reads 0x1d8c, 0x1d9c, 0x1db8)
    float s46;                       // v66
    float j67, j68, j69, j70;        // v67..v70
    float wave_k;                    // v79
    float s86;                       // v80
    float lim;                       // v74 (0x1acc-0x1b58)
    bool ds_in;                      // 0x153c
    float ds_t7, ds_p7, ds_ramp;     // v73, v72, v71 at 0x1a64
    uint ds_supply;                  // what the lanes outside 0x153c hold in v74 where the quad is read (0x14c8)
    uint fx, fy;                     // v59, v60
    bool below;                      // 0x1dcc
    // values of the scalar registers
    float s75;                       // 0.5 - B+0x280 [0x158]
    float4 a20, a230;                // B+0x280 0x20..0x2c, 0x230..0x23c
    float3 b170;                     // s76..s78: B+0x2c0 0x170..0x178
    float fog_a, fog_b;              // s33, s34: B+0x2c0 0xc8, 0xcc
    float s72;                       // B+0x2c0 0xd0
    float surf;                      // the water's level the depth is measured from (0x1f2c): B+0x2c0 0xd8
    bool go;                         // the lane marches: every lane of a copy, here
    float amb;                       // s54: B+0x2c0 0x8c
    float s48, s49;                  // A+0x980 0xab8, 0xabc
    float3 sun_dir;                  // s56..s58: A+0x180 0xec..0xf4
    float c760y, c760z, c760w;       // s61..s63: A+0x980 0x764..0x76c
    float s59, s60, s73;             // A+0x980 0x75c, 0x778, 0x794
    bool fog, f3c, fc8, f1c4, f88, casc3, f3c3, f778;
};

Setup setup(uint lx, uint ly, uint3 gid)
{
    Setup k;
    Cbv b2c0 = cB_2c0;
    Raw b40 = rB_40;
    Raw a180 = rA_180;
    Raw a1e0 = rA_1e0;
    Cbv a980 = cA_980;

    k.px = (gid.x << 3u) + lx;                                    // 0x2c
    k.py = (gid.y << 3u) + ly;                                    // 0x3c
    P float fx0 = float(k.px) + 0.5f;                             // 0x8c, 0xa0
    P float fy0 = float(k.py) + 0.5f;
    k.u = fx0 * cbv_f(b2c0, 0x18u);                               // 0xa8 v_mul_f32
    k.v = fy0 * cbv_f(b2c0, 0x1cu);                               // 0xac
    Texture2D<float4> t160 = ResourceDescriptorHeap[sB_160];
    Texture2D<float4> t100 = ResourceDescriptorHeap[sB_100];
    float4 g160 = t160.GatherRed(samp_a, float2(k.u, k.v));      // 0xbc v10..v13
    float4 g100 = t100.GatherRed(samp_a, float2(k.u, k.v));      // 0xc4 v15..v18
    P float m14 = fmax_c(fmax_c(fmax_c(g160.x, g160.y), g160.z), g160.w);   // 0xd0, 0xe4

    // 0x1d8-0x290: the least of the four depths (0 taken as 1) and its texel's offset.
    P float c19 = g100.x != 0.0f ? g100.x : 1.0f;
    P float c20 = g100.y != 0.0f ? g100.y : 1.0f;
    P float c22 = g100.z != 0.0f ? g100.z : 1.0f;
    P float c23 = g100.w != 0.0f ? g100.w : 1.0f;
    P float d21 = fmin_c(fmin_c(fmin_c(c19, c20), c22), c23);     // 0x1f8, 0x204 v21
    bool e16 = c19 == d21, e14 = c20 == d21, evc = c22 == d21, e12 = c23 == d21;
    P float o19 = e16 ? -0.5f : 0.0f;                             // 0x224
    P float o20 = (e14 || e16) ? 0.5f : 0.0f;                     // 0x22c, 0x234
    o19 = (evc || e14) ? 0.5f : o19;                              // 0x230, 0x23c
    P float off30 = (e12 || evc) ? -0.5f : o20;                   // 0x244, 0x248 v30
    P float off31 = e12 ? -0.5f : o19;                            // 0x254 v31
    P float d20 = 0.0f;                                           // 0x250
    if (0.0f != m14) {                                            // 0x260
        P float a = g160.x == 0.0f ? 1.0f : g160.x;
        P float b = g160.y == 0.0f ? 1.0f : g160.y;
        P float c = g160.z == 0.0f ? 1.0f : g160.z;
        P float d = g160.w == 0.0f ? 1.0f : g160.w;
        d20 = fmin_c(fmin_c(fmin_c(a, b), c), d);                 // 0x284, 0x28c
    }

    // 0x294-0x484: the distances, the ray, the dither.
    float4 b28 = float4(raw_f(b40, 0x28u), raw_f(b40, 0x2cu), raw_f(b40, 0x30u), raw_f(b40, 0x34u));   // s28..s31
    float b4c = raw_f(b40, 0x4cu), b50 = raw_f(b40, 0x50u);       // s40, s41
    Texture2D<float4> te0 = ResourceDescriptorHeap[sB_e0];
    Texture2D<float4> t60 = ResourceDescriptorHeap[sB_60];
    Texture2DArray<float4> noise = ResourceDescriptorHeap[sA_780];
    P float ndcx = mad(k.u, 2.0f, -1.0f);                         // 0x2c8 v26
    float s22e = te0.SampleLevel(samp_a, float2(k.u, k.v), 0.0f).y;               // 0x2e8
    P float ou = mad(b4c, off31, k.u);                            // 0x2f4
    P float ov = mad(b50, off30, k.v);                            // 0x2fc
    k.o19 = t60.SampleLevel(samp_a, float2(ou, ov), 0.0f).x;      // 0x304
    float nz = noise.Load(int4(k.px & 63u, k.py & 63u, 1, 0)).x;  // 0x32c
    float b8 = raw_f(b40, 0x8u), bc = raw_f(b40, 0xcu);
    float b10 = raw_f(b40, 0x10u), b14 = raw_f(b40, 0x14u), b18 = raw_f(b40, 0x18u), b1c = raw_f(b40, 0x1cu);
    float b20 = raw_f(b40, 0x20u), b24 = raw_f(b40, 0x24u);
    P float k1 = bc + 1.0f;                                       // 0x348
    d20 = fmax_c(d20, s22e);                                      // 0x354
    k.o20 = d20;
    P float r20 = rcp_c(k1 - d20);                                // 0x358, 0x368
    bool use20 = (d20 <= d21) && (0.0f != d20);                   // 0x35c-0x36c
    uint frame = cbv_u(b2c0, 0x0u) & 63u;                         // 0x370, 0x390
    P float z20 = lmul(b8, r20);                                  // 0x378
    P float r19 = rcp_c(k1 - k.o19);                              // 0x380, 0x388
    P float r21 = rcp_c(k1 - d21);                                // 0x384, 0x394
    P float z19 = lmul(b8, r19);                                  // 0x398
    P float vf = 1.0f - k.v;                                      // 0x39c
    P float dd = fmin_c(z19, z20);                                // 0x3a0
    P float ndcy = mad(vf, 2.0f, -1.0f);                          // 0x3a4 v24
    k.z21 = lmul(b8, r21);                                        // 0x3ac v21
    k.dist = use20 ? dd : z19;                                    // 0x3b0 v22
    P float ry = mad(b20, ndcy, b24);                             // 0x3b4 v27
    P float rx = mad(b14, ndcy, b18);                             // 0x3cc v33
    ry = mad(b1c, ndcx, ry);                                      // 0x3dc
    rx = mad(b10, ndcx, rx);                                      // 0x3e4
    P float rz = mad(ndcy, b28.y, b28.z);                         // 0x3ec v32
    P float l2 = lmul(ry, ry);                                    // 0x3f4
    rz = mad(b28.x, ndcx, rz);                                    // 0x414
    l2 = mad(rx, rx, l2);                                         // 0x418
    P float fr = float(frame & 0xffu);                            // 0x41c
    k.posz = lmul(rz, k.z21);                                     // 0x420 v52
    l2 = mad(rz, rz, l2);                                         // 0x424
    P float dn = mad(asfloat(0x3f1e377au), fr, nz);               // 0x42c
    P float rl = rsqrt(l2);                                       // 0x434
    P float dl = mad(r21, -b8, k.dist);                           // 0x438
    k.dither = fract_c(dn);                                       // 0x440 v28
    k.posy = lmul(ry, k.z21);                                     // 0x468 v23
    P float ny = lmul(rl, ry);                                    // 0x46c v26
    k.posx = lmul(rx, k.z21);                                     // 0x470 v24
    P float nzz = lmul(rl, rz);                                   // 0x474 v25
    P float nx = lmul(rl, rx);                                    // 0x478 v27
    k.n = float3(nx, ny, nzz);
    k.dlim = fmax_c(0.0f, dl);                                    // 0x47c v29

    // 0x72c-0x97c: the near point, the water mask, the view, the sun's colour and phase.
    Cbv b2a0 = cB_2a0;
    Raw a220 = rA_220;
    Raw b0 = rB_0;
    float b44 = raw_f(b40, 0x44u), b48 = raw_f(b40, 0x48u);       // s64, s65 (s66, s67: 0x4c, 0x50)
    Texture2D<float4> t80 = ResourceDescriptorHeap[sB_80];
    P float wu = mad(b4c, off31, k.u);                            // 0x760
    P float wv = mad(b50, off30, k.v);                            // 0x768
    float ws = t80.SampleLevel(samp_a, float2(wu, wv), 0.0f).x;   // 0x770
    float3 c0 = float3(cbv_f(b2a0, 0xc0u), cbv_f(b2a0, 0xc4u), cbv_f(b2a0, 0xc8u));   // s12..s14 (s20..s22)
    P float p0y = k.posy - c0.y;                                  // 0x7a8 v31
    P float p0z = k.posz - c0.z;                                  // 0x7ac v32
    P float p0x = k.posx - c0.x;                                  // 0x7c0 v30
    k.p0 = float3(p0x, p0y, p0z);
    uint m = uint(lmul(asfloat(0x437f0000u), ws));                // 0x7b4, 0x7bc
    int idx49 = -1;                                               // v49
    P float mv = 0.0f;                                            // v33
    if ((m & 64u) == 0u) {                                        // 0x7d4
        mv = sat(lmul(asfloat(0x3c820821u), float((m & 63u) & 0xffu)));   // 0x7d8, 0x7e0
        mv = lmul(mv, mv);                                        // 0x7ec
    } else {
        idx49 = int(m & 63u);                                     // 0x7cc
    }
    k.mskv = mv;
    P float v2 = lmul(ny, ny);                                    // 0x810
    v2 = mad(nx, nx, v2);                                         // 0x820
    v2 = mad(nzz, nzz, v2);                                       // 0x82c
    P float vl = rsqrt(v2);                                       // 0x838
    float4 a0a = float4(cbv_f(b2a0, 0xa0u), cbv_f(b2a0, 0xa4u), cbv_f(b2a0, 0xa8u), 0.0f);   // s28..s30
    k.sun_dir = float3(raw_f(a180, 0xecu), raw_f(a180, 0xf0u), raw_f(a180, 0xf4u));        // s56..s58
    float4 sb0 = float4(raw_f(b0, 0x12cu), raw_f(b0, 0x130u), raw_f(b0, 0x134u), 0.0f);    // s68..s70
    float s55 = cbv_f(b2c0, 0xe8u);
    P float vy = lmul(vl, ny);                                    // 0x8a0 v34
    P float fogt = lmul(asfloat(0xb903126fu), c0.z);              // 0x8b4
    fogt = log2(fogt);                                            // 0x8c0
    uint s53 = cbv_u(a980, 0x73cu);
    float3 c730 = float3(cbv_f(a980, 0x730u), cbv_f(a980, 0x734u), cbv_f(a980, 0x738u));   // s72..s74
    float3 c740 = float3(cbv_f(a980, 0x740u), cbv_f(a980, 0x744u), cbv_f(a980, 0x748u));   // s60..s62
    P float gph = clamp(k.sun_dir.z, asfloat(0x38d1b717u), 1.0f);  // 0x8e0
    float a220_54 = raw_f(a220, 0x54u);                           // s59
    P float d37 = lmul(a0a.y, k.posy);                            // 0x8f4
    P float cs = lmul(k.sun_dir.y, vy);                           // 0x8f8 v58
    P float omg = 1.0f - gph;                                     // 0x8fc
    fogt = lmul(0.25f, fogt);                                     // 0x900
    P float vx = lmul(vl, nx);                                    // 0x908 v35
    d37 = mad(k.posx, -a0a.x, -d37);                              // 0x90c
    P float vz = lmul(vl, nzz);                                   // 0x914 v36
    k.view = float3(vx, vy, vz);
    P float omg2 = lmul(omg, omg);                                // 0x918
    fogt = exp2(fogt);                                            // 0x91c
    cs = mad(k.sun_dir.x, vx, cs);                                // 0x920
    P float g98 = lmul(asfloat(0x3f7ae148u), omg);                // 0x924
    d37 = mad(-k.posz, a0a.z, d37);                               // 0x92c
    k.d37 = d37;
    P float omg4 = lmul(omg2, omg2);                              // 0x934
    cs = mad(k.sun_dir.z, vz, cs) * 2.0f;                         // 0x948 mul:2
    Texture1D<float4> t880 = ResourceDescriptorHeap[sA_880];
    float3 sunc = t880.SampleLevel(samp_b, fogt, 0.0f).xyz;       // 0x950
    P float sunk = mad(-omg4, g98, asfloat(0x3f7ae148u));         // 0x968 v56
    bool bit3_clear = (s53 & 8u) == 0u;                           // 0x940, 0x974
    bool f40 = (s53 & 40u) == 40u;
    bool f16 = (s53 & 16u) != 0u;

    // 0x97c-0xfd0: the scattering colours, per lane: from the record of the mask's index, or from the maps.
    P float3 sa, ea, sb, eb;
    P float sck = 0.0f;
    uint bit2 = 0u;
    if (idx49 > -1) {
        // 0x984-0xbac
        sa = c730; ea = c740; sb = c730; eb = c740;
        if (!bit3_clear) {
            Raw a20 = rA_20;
            uint base = uint(idx49) * 64u;                        // buffer_load idxen: the translation's stride 64
            uint w = raw_u(a20, base + 24u);                      // 0x9f4
            if (w != 0u) {
                float3 pp = float3(raw_f(a20, base), raw_f(a20, base + 4u), raw_f(a20, base + 8u));
                float3 ss = float3(raw_f(a20, base + 12u), raw_f(a20, base + 16u), raw_f(a20, base + 20u));
                float4 rr = float4(raw_f(a20, base + 28u), raw_f(a20, base + 32u), raw_f(a20, base + 36u), raw_f(a20, base + 40u));
                float3 qq = float3(raw_f(a20, base + 44u), raw_f(a20, base + 48u), raw_f(a20, base + 52u));
                bool bit1 = ((w >> 1u) & 1u) == 1u;
                sa = pp; ea = ss;
                sb = bit1 ? rr.yzw : pp;
                eb = bit1 ? qq : ss;
                sck = bit1 ? rr.x : 0.0f;
                bit2 = (w >> 2u) & 1u;
            } else {
                sa = 0.0f; ea = 0.0f; sb = 0.0f; eb = 0.0f; sck = 0.0f; bit2 = 0u;
            }
        }
        if (f40) {
            sa = float3(lmul(c730.x, sa.x), lmul(c730.y, sa.y), lmul(c730.z, sa.z));
            ea = float3(lmul(c740.x, ea.x), lmul(c740.y, ea.y), lmul(c740.z, ea.z));
        }
        if (f16) {
            float4 c700 = float4(cbv_f(a980, 0x700u), cbv_f(a980, 0x704u), cbv_f(a980, 0x708u), cbv_f(a980, 0x70cu));
            float3 c710 = float3(cbv_f(a980, 0x710u), cbv_f(a980, 0x714u), cbv_f(a980, 0x718u));
            sa = float3(mad(c700.w, c700.x - sa.x, sa.x), mad(c700.w, c700.y - sa.y, sa.y), mad(c700.w, c700.z - sa.z, sa.z));
            ea = float3(mad(c700.w, c710.x - ea.x, ea.x), mad(c700.w, c710.y - ea.y, ea.y), mad(c700.w, c710.z - ea.z, ea.z));
        }
        ea = float3(fmax_c(ea.x, sa.x), fmax_c(ea.y, sa.y), fmax_c(ea.z, sa.z));   // 0xb04-0xb0c
        if (f40) {
            sb = float3(lmul(c730.x, sb.x), lmul(c730.y, sb.y), lmul(c730.z, sb.z));
            eb = float3(lmul(c740.x, eb.x), lmul(c740.y, eb.y), lmul(c740.z, eb.z));
        }
        if (f16) {
            float4 c700 = float4(cbv_f(a980, 0x700u), cbv_f(a980, 0x704u), cbv_f(a980, 0x708u), cbv_f(a980, 0x70cu));
            float3 c710 = float3(cbv_f(a980, 0x710u), cbv_f(a980, 0x714u), cbv_f(a980, 0x718u));
            sb = float3(mad(c700.w, c700.x - sb.x, sb.x), mad(c700.w, c700.y - sb.y, sb.y), mad(c700.w, c700.z - sb.z, sb.z));
            eb = float3(mad(c700.w, c710.x - eb.x, eb.x), mad(c700.w, c710.y - eb.y, eb.y), mad(c700.w, c710.z - eb.z, eb.z));
        }
        eb = float3(fmax_c(eb.x, sb.x), fmax_c(eb.y, sb.y), fmax_c(eb.z, sb.z));   // 0xb88-0xb90
    } else {
        // 0xbb8-0xfd0
        sa = c730; sb = c740;
        if (!bit3_clear) {
            Cbv a9c0 = cA_9c0;
            int qxi = int(lmul(b44, k.u)) & 63;                   // 0xbc8-0xbe4
            int qyi = int(lmul(b48, k.v)) & 63;
            float n2 = noise.Load(int4(qxi, qyi, 2, 0)).x;        // 0xbec
            float n1 = noise.Load(int4(qxi, qyi, 1, 0)).x;        // 0xbf8
            P float pl = lmul(k.posy, k.posy);                    // 0xc18
            pl = mad(k.posx, k.posx, pl);
            pl = mad(k.posz, k.posz, pl);
            pl = sqrt(pl);                                        // 0xc24
            float s76 = cbv_f(b2c0, 0x98u), s77 = cbv_f(b2c0, 0x9cu);
            uint s16f = raw_u(a1e0, 0x5f0u) & 63u;                // 0xc34, 0xc50
            float c0_ = cbv_f(a9c0, 0x0u), c4 = cbv_f(a9c0, 0x4u), c8 = cbv_f(a9c0, 0x8u), cc = cbv_f(a9c0, 0xcu);
            float c10 = cbv_f(a9c0, 0x10u), c14 = cbv_f(a9c0, 0x14u), c18 = cbv_f(a9c0, 0x18u), c1c = cbv_f(a9c0, 0x1cu);
            P float jr = rcp_c(s77) * 4.0f;                       // 0xc48
            P float fr2 = float(s16f & 0xffu);                    // 0xc5c
            pl = pl - s77;                                        // 0xc60
            jr = isinf(jr) ? abs(jr) : jr;                        // 0xc84-0xc98
            jr = sat(lmul(jr, pl));                               // 0xc9c
            P float r1c = rcp_c(c1c);                             // 0xca8
            P float hx = lmul(c18, 0.5f);                         // 0xcac
            jr = lmul(s76, jr);                                   // 0xcb4
            P float r18 = rcp_c(c18);                             // 0xcb8
            hx = rcp_c(hx);                                       // 0xcbc
            P float j2 = mad(asfloat(0x3f1e377au), fr2, n2);      // 0xcc4
            P float j1 = mad(asfloat(0x3f1e377au), fr2, n1);      // 0xcd0
            P float rcc = rcp_c(cc);                              // 0xcd8
            j2 = fract_c(j2);                                     // 0xce0
            j1 = fract_c(j1);                                     // 0xce4
            P float r8 = rcp_c(c8);                               // 0xce8
            j2 = mad(j2, 2.0f, -1.0f);                            // 0xcf4
            j1 = mad(j1, 2.0f, -1.0f);                            // 0xcfc
            P float oy = mad(jr, j2, k.p0.y);                     // 0xd04 v50
            P float ox = mad(jr, j1, k.p0.x);                     // 0xd0c v51
            P float ay = mad(-(oy - c4), rcc, 1.0f);              // 0xd14, 0xd2c
            P float ax = lmul(ox - c0_, r8);                      // 0xd18, 0xd34
            P float by = mad(-(oy - c14), r1c, 1.0f);             // 0xd1c, 0xd38
            P float bx = lmul(ox - c10, r18);                     // 0xd20, 0xd40
            P float ey = mad(c1c, -0.5f, oy);                     // 0xd48
            P float ex = mad(c18, -0.5f, ox);                     // 0xd5c
            Texture2D<float4> t440 = ResourceDescriptorHeap[sA_440];
            Texture2D<float4> t660 = ResourceDescriptorHeap[sA_660];
            Texture2D<float4> t3e0 = ResourceDescriptorHeap[sA_3e0];
            Texture2D<float4> t900 = ResourceDescriptorHeap[sA_900];
            float4 x440 = t440.SampleLevel(samp_b, float2(ax, ay), 0.0f);   // 0xd50
            float4 x660 = t660.SampleLevel(samp_b, float2(bx, by), 0.0f);   // 0xd64
            float4 x3e0 = t3e0.SampleLevel(samp_b, float2(ax, ay), 0.0f);   // 0xd70
            float4 x900 = t900.SampleLevel(samp_b, float2(bx, by), 0.0f);   // 0xd7c
            P float hy = lmul(c1c, 0.5f);                         // 0xd88
            ex = ex - c10;                                        // 0xd90
            ey = ey - c14;                                        // 0xd94
            hy = rcp_c(hy);                                       // 0xd98
            P float ux = sat(lmul(abs(ex), hx));                  // 0xd9c
            P float uy = sat(lmul(abs(ey), hy));                  // 0xda4
            P float t = fmax_c(ux, uy);                           // 0xdac
            t = t + asfloat(0xbf4ccccdu);                         // 0xdb0
            t = sat(lmul(asfloat(0x40a00001u), t));               // 0xdb8
            P float t2 = lmul(t, t);                              // 0xdc4
            t = mad(-2.0f, t, 3.0f);                              // 0xdc8
            t = lmul(t2, t);                                      // 0xdd0
            P float4 a = float4(mad(t, x440.x - x660.x, x660.x), mad(t, x440.y - x660.y, x660.y),
                                mad(t, x440.z - x660.z, x660.z), mad(t, x440.w - x660.w, x660.w));   // 0xdd8-0xe14
            P float4 b = float4(mad(t, x3e0.x - x900.x, x900.x), mad(t, x3e0.y - x900.y, x900.y),
                                mad(t, x3e0.z - x900.z, x900.z), mad(t, x3e0.w - x900.w, x900.w));   // 0xdec-0xe34
            sa = float3(lmul(a.x, a.w), lmul(a.y, a.w), lmul(a.z, a.w));    // 0xe3c-0xe44
            sb = float3(lmul(b.x, b.w), lmul(b.y, b.w), lmul(b.z, b.w));    // 0xe48-0xe50
        }
        // 0xe54
        if (f40) {
            sa = float3(lmul(c730.x, sa.x), lmul(c730.y, sa.y), lmul(c730.z, sa.z));
            sb = float3(lmul(c740.x, sb.x), lmul(c740.y, sb.y), lmul(c740.z, sb.z));
        }
        if (f16) {
            float4 c700 = float4(cbv_f(a980, 0x700u), cbv_f(a980, 0x704u), cbv_f(a980, 0x708u), cbv_f(a980, 0x70cu));
            float3 c710 = float3(cbv_f(a980, 0x710u), cbv_f(a980, 0x714u), cbv_f(a980, 0x718u));
            sa = float3(mad(c700.w, c700.x - sa.x, sa.x), mad(c700.w, c700.y - sa.y, sa.y), mad(c700.w, c700.z - sa.z, sa.z));
            sb = float3(mad(c700.w, c710.x - sb.x, sb.x), mad(c700.w, c710.y - sb.y, sb.y), mad(c700.w, c710.z - sb.z, sb.z));
        }
        // 0xecc-0xfd0: here sb is the extinction of the first set.
        Cbv a9a0 = cA_9a0;
        ea = float3(fmax_c(sb.x, sa.x), fmax_c(sb.y, sa.y), fmax_c(sb.z, sa.z));   // 0xee4-0xeec
        P float rz3 = rcp_c(ea.z);                                // 0xef4
        P float dyy = ea.y - sa.y;                                // 0xef8
        P float dxx = ea.x - sa.x;                                // 0xefc
        P float dzz = ea.z - sa.z;                                // 0xf00
        P float ry3 = rcp_c(ea.y);                                // 0xf04
        P float fz = sat(lmul(sa.z, rz3));                        // 0xf08
        float4 c190 = float4(cbv_f(a9a0, 0x190u), cbv_f(a9a0, 0x194u), cbv_f(a9a0, 0x198u), cbv_f(a9a0, 0x19cu));
        float2 c180 = float2(cbv_f(b2c0, 0x180u), cbv_f(b2c0, 0x184u));
        P float fy3 = sat(lmul(sa.y, ry3));                       // 0xf34
        P float tx = sat(mad(k.p0.x, c190.x, c190.z));            // 0xf40
        P float ty = sat(mad(k.p0.y, c190.y, c190.w));            // 0xf48
        P float sk = lmul(asfloat(0x40bf4000u), c180.x);          // 0xf64
        Texture2D<float4> t920 = ResourceDescriptorHeap[sA_920];
        float sz = t920.SampleLevel(samp_a, float2(tx, ty), 0.0f).z;    // 0xf70
        P float rx3 = rcp_c(ea.x);                                // 0xf7c
        P float wt = sat(1.0f - c180.y);                          // 0xf80
        P float fx3 = sat(lmul(sa.x, rx3));                       // 0xf90
        sz = lmul(sk, sz);                                        // 0xf9c
        sb = float3(mad(fx3, sz, sa.x), mad(fy3, sz, sa.y), mad(fz, sz, sa.z));    // 0xfa4-0xfb4
        sck = 1.0f;                                               // 0xfbc
        eb = float3(mad(wt, dxx, sb.x), mad(wt, dyy, sb.y), mad(wt, dzz, sb.z));   // 0xfc0-0xfd0
    }
    k.sa = sa; k.ea = ea; k.sb = sb; k.eb = eb; k.sck = sck;
    float3 c750 = float3(cbv_f(a980, 0x750u), cbv_f(a980, 0x754u), cbv_f(a980, 0x758u));
    k.g750 = c750.x;                                              // v48 (v64, v63: c750.y, c750.z)

    // 0xfd8-0x1118: the current's offset, per lane.
    float4 a344 = float4(raw_f(a1e0, 0x344u), raw_f(a1e0, 0x348u), raw_f(a1e0, 0x34cu), raw_f(a1e0, 0x350u));
    float4 cab8 = float4(cbv_f(a980, 0xab8u), cbv_f(a980, 0xabcu), cbv_f(a980, 0xac0u), cbv_f(a980, 0xac4u));
    k.s48 = cab8.x; k.s49 = cab8.y;
    P float iw = rcp_c(a344.z - a344.x);                          // 0x1034, 0x1044
    P float wy = lmul(k.p0.y - a344.y, iw);                       // 0x1040, 0x1048 v65
    P float wx = lmul(k.p0.x - a344.x, iw);                       // 0x103c, 0x104c v62
    P float cx = lmul(asfloat(0x3dcccccdu), cab8.w);              // 0x1050 v61
    P float sy0 = sat(wy);                                        // 0x105c
    P float sx0 = sat(wx);                                        // 0x1064
    P float cy = lmul(asfloat(0x3dcccccdu), cab8.z);              // 0x107c v60
    P float wk = 0.5f;                                            // 0x1088 v59
    if (wy == sy0 && wx == sx0) {                                 // 0x1070-0x1090
        Texture2D<float4> t700 = ResourceDescriptorHeap[sA_700];
        P float ex2 = mad(wx, 2.0f, -1.0f);                       // 0x10b8
        float3 w3 = t700.SampleLevel(samp_b, float2(wx, wy), 0.0f).xyz;   // 0x10c4
        P float ey2 = mad(wy, 2.0f, -1.0f);                       // 0x10d0
        P float oy2 = -1.0f - cx;                                 // 0x10d8
        P float e = fmax_c(abs(ex2), abs(ey2));                   // 0x10dc
        P float ox2 = -1.0f - cy;                                 // 0x10e4
        e = 1.0f - e;                                             // 0x10e8
        e = sat(lmul(5.0f, e));                                   // 0x10ec
        ox2 = mad(2.0f, w3.x, ox2);                               // 0x10fc
        oy2 = mad(2.0f, w3.y, oy2);                               // 0x1100
        P float oz2 = -0.5f + w3.z;                               // 0x1104
        cy = mad(ox2, e, cy);                                     // 0x1108
        cx = mad(oy2, e, cx);                                     // 0x110c
        wk = mad(oz2, e, 0.5f);                                   // 0x1110
    }

    // 0x111c-0x1538: the phases, the hash of the cell for the caustics' offsets.
    float s29 = raw_f(a1e0, 0x608u);
    float s28 = cbv_f(a980, 0x72cu);
    float4 c760 = float4(cbv_f(a980, 0x760u), cbv_f(a980, 0x764u), cbv_f(a980, 0x768u), cbv_f(a980, 0x76cu));   // s60..s63
    float s34 = cbv_f(a980, 0xa08u);
    k.c760y = c760.y; k.c760z = c760.z; k.c760w = c760.w;
    float g1 = c750.y, g2 = c750.z;                               // v64, v63
    P float h51 = lmul(0.5f, k.g750);                             // 0x1154 v69
    P float q49 = mad(g1, g1, 1.0f);                              // 0x1158 v67
    P float h35 = lmul(0.5f, g1);                                 // 0x1160 v70
    P float h52 = lmul(0.5f, g2);                                 // 0x1164 v71
    P float q50 = mad(g2, g2, 1.0f);                              // 0x1168 v68
    P float q53 = mad(h51, h51, 1.0f);                            // 0x1170 v72
    q49 = mad(-cs, g1, q49);                                      // 0x1178
    P float q53b = mad(h35, h35, 1.0f);                           // 0x1180 v73
    P float q53c = mad(h52, h52, 1.0f);                           // 0x1188 v74
    q50 = mad(-cs, g2, q50);                                      // 0x1190
    q53 = mad(-cs, h51, q53);                                     // 0x1198
    q49 = log2(q49);                                              // 0x11a0
    q53b = mad(-cs, h35, q53b);                                   // 0x11b0
    q53c = mad(-cs, h52, q53c);                                   // 0x11b8
    P float o51 = mad(-h51, h51, 1.0f);                           // 0x11c0 v69
    q53 = log2(q53);                                              // 0x11c8
    P float q48 = mad(k.g750, k.g750, 1.0f);                      // 0x11cc v66
    P float o35 = mad(-h35, h35, 1.0f);                           // 0x11d4 v70
    P float o52 = mad(-h52, h52, 1.0f);                           // 0x11dc v71
    q53b = log2(q53b);                                            // 0x11ec
    q49 = lmul(1.5f, q49);                                        // 0x11f0
    q48 = mad(-cs, k.g750, q48);                                  // 0x11f8
    q53 = lmul(1.5f, q53);                                        // 0x1210
    q53c = log2(q53c);                                            // 0x1218
    q53b = lmul(1.5f, q53b);                                      // 0x1224
    P float ux4 = mad(asfloat(0x3dcbb7e4u), s29, k.p0.x);         // 0x1230 v62
    P float uy4 = mad(asfloat(0x3dcbb7e4u), s29, k.p0.y);         // 0x123c v65
    q53 = exp2(q53);                                              // 0x1248
    ux4 = lmul(asfloat(0x3c5a740eu), ux4);                        // 0x124c
    uy4 = lmul(asfloat(0x3c5a740eu), uy4);                        // 0x1254
    q49 = exp2(q49);                                              // 0x125c
    q53c = lmul(1.5f, q53c);                                      // 0x1260
    Texture2D<float4> t4a0 = ResourceDescriptorHeap[sA_4a0];
    float swy = t4a0.SampleLevel(samp_e, float2(ux4, uy4), 0.0f).y;   // 0x1268 v62
    q53 = rcp_c(q53);                                             // 0x1274
    P float q53d = lmul(0.25f, k.g750);                           // 0x1278 v65
    cy = lmul(c760.y, cy);                                        // 0x1280 v60
    cx = lmul(c760.y, cx);                                        // 0x1284 v61
    q53b = exp2(q53b);                                            // 0x1288
    q53c = exp2(q53c);                                            // 0x128c
    P float p51 = lmul(o51, q53);                                 // 0x1290 v69
    P float q54 = lmul(0.25f, g1);                                // 0x1294 v72
    P float o44 = mad(-g1, g1, 1.0f);                             // 0x129c v64
    q49 = rcp_c(q49);                                             // 0x12a4
    q50 = log2(q50);                                              // 0x12a8
    q53b = rcp_c(q53b);                                           // 0x12ac
    P float p44 = lmul(o44, q49);                                 // 0x12b0 v64
    P float q30 = mad(q54, q54, 1.0f);                            // 0x12b4 v67
    q53c = rcp_c(q53c);                                           // 0x12bc
    q50 = lmul(1.5f, q50);                                        // 0x12c0
    q30 = mad(-cs, q54, q30);                                     // 0x12c8
    P float o54 = mad(-q54, q54, 1.0f);                           // 0x12d0 v72
    q48 = log2(q48);                                              // 0x12d8
    P float p35 = lmul(o35, q53b);                                // 0x12dc v70
    P float q35 = lmul(0.25f, g2);                                // 0x12e0 v73
    P float o45 = mad(-g2, g2, 1.0f);                             // 0x12e8 v63
    q50 = exp2(q50);                                              // 0x12f0
    P float p52 = lmul(o52, q53c);                                // 0x12f4 v71
    P float q49b = mad(q53d, q53d, 1.0f);                         // 0x12f8 v74
    P float q50b = mad(q35, q35, 1.0f);                           // 0x1300 v75
    q30 = log2(q30);                                              // 0x1308
    q48 = lmul(1.5f, q48);                                        // 0x130c
    q49b = mad(-cs, q53d, q49b);                                  // 0x1314
    q50b = mad(-cs, q35, q50b);                                   // 0x131c
    q50 = rcp_c(q50);                                             // 0x1324
    q49b = log2(q49b);                                            // 0x1328 v58
    q30 = lmul(1.5f, q30);                                        // 0x132c
    P float o50 = mad(-q53d, q53d, 1.0f);                         // 0x1334 v74
    q48 = exp2(q48);                                              // 0x133c
    P float p45 = lmul(o45, q50);                                 // 0x1340 v68
    p44 = lmul(asfloat(0x3da2f983u), p44);                        // 0x1344 v63
    q30 = exp2(q30);                                              // 0x134c
    q49b = lmul(1.5f, q49b);                                      // 0x1350
    p45 = lmul(asfloat(0x3da2f983u), p45);                        // 0x1358 v64
    P float o40 = mad(-k.g750, k.g750, 1.0f);                     // 0x1360 v68
    p44 = mad(asfloat(0x3d22f983u), p35, p44);                    // 0x1368
    q48 = rcp_c(q48);                                             // 0x1370
    p45 = mad(asfloat(0x3d22f983u), p52, p45);                    // 0x1374
    q50b = log2(q50b);                                            // 0x137c
    q49b = exp2(q49b);                                            // 0x1380
    P float p48 = lmul(o40, q48);                                 // 0x1384 v65
    P float o35b = mad(-q35, q35, 1.0f);                          // 0x1388 v66
    q30 = rcp_c(q30);                                             // 0x1390
    q50b = lmul(1.5f, q50b);                                      // 0x1394
    p48 = lmul(asfloat(0x3da2f983u), p48);                        // 0x139c
    q49b = rcp_c(q49b);                                           // 0x13a4
    p48 = mad(asfloat(0x3d22f983u), p51, p48);                    // 0x13a8
    q50b = exp2(q50b);                                            // 0x13b0
    P float p29 = lmul(o54, q30);                                 // 0x13b4 v67
    P float p49 = lmul(o50, q49b);                                // 0x13b8 v58
    p44 = mad(asfloat(0x3ca2f983u), p29, p44);                    // 0x13bc
    q50b = rcp_c(q50b);                                           // 0x13c4
    p48 = mad(asfloat(0x3ca2f983u), p49, p48);                    // 0x13c8
    P float p30 = lmul(o35b, q50b);                               // 0x13d0 v66
    p45 = mad(asfloat(0x3ca2f983u), p30, p45);                    // 0x13d4
    k.ph_a = p48; k.ph_b = p44; k.ph_c = p45;
    P float wv5 = mad(swy, 2.0f, -1.0f);                          // 0x13e0
    wv5 = mad(s29, 0.15915494f, wv5);                             // 0x13e8
    uint a0 = uint(wv5);                                          // 0x13f0 v58
    k.s46 = fract_c(wv5);                                         // 0x13f4 v66

    const uint M = 0xc083c5u, C = 0x3c6ef35fu;
    uint h0 = C + (a0 & 0xffffffu) * M;                           // 0x13fc
    uint h1 = C + ((a0 + 1u) & 0xffffffu) * M;                    // 0x1408
    uint h2 = C + (h0 & 0xffffffu) * M;
    uint h3 = C + (h1 & 0xffffffu) * M;
    h0 = h0 + (h2 & 0xffffffu) * M;
    h1 = h1 + (h3 & 0xffffffu) * M;
    h2 = h2 + (h0 & 0xffffffu) * M;
    h3 = h3 + (h1 & 0xffffffu) * M;
    uint x29 = h0 ^ (h0 >> 12u);                                  // 0x146c
    uint x31 = h2 ^ (h2 >> 12u);
    uint x30 = h1 ^ (h1 >> 12u);
    uint x35 = h3 ^ (h3 >> 12u);
    x29 = mad_u24(M, x31, x29);                                   // 0x1480
    x30 = mad_u24(M, x35, x30);                                   // 0x148c
    x31 = mad_u24(M, x29, x31);                                   // 0x1498
    x35 = mad_u24(M, x30, x35);                                   // 0x14b0
    uint y29 = (x29 & 0xffffffu) ^ (x29 >> 12u);                  // 0x14e0
    uint y31 = (x31 & 0xffffffu) ^ (x31 >> 12u);                  // 0x14e4
    uint y52 = (x30 & 0xffffffu) ^ (x30 >> 12u);                  // 0x14e8
    uint y35 = (x35 & 0xffffffu) ^ (x35 >> 12u);                  // 0x14f8
    k.ds_supply = x30 & 0xffffffu;                                // 0x14c8 v74
    P float k58 = lmul(asfloat(0x3e0e9a52u), s28);                // 0x14ec v58
    P float v71 = asfloat(0xc2480000u) + s34;                     // 0x1508
    P float j67 = lmul(asfloat(0x33800000u), float(y29));         // 0x1518
    P float j68 = lmul(asfloat(0x33800000u), float(y31));         // 0x1520
    P float j69 = lmul(asfloat(0x33800000u), float(y52));         // 0x1528
    P float j70 = lmul(asfloat(0x33800000u), float(y35));         // 0x1534

    // 0x153c-0x1ac0: the shadow of the detail map along the sun, for points above A+0x980 [0xa08] - 50.
    k.ds_in = d37 > v71;
    k.ds_t7 = 0.0f; k.ds_p7 = 0.0f; k.ds_ramp = 0.0f;
    if (k.ds_in) {
        Cbv b2e0 = cB_2e0;
        P float dx_ = 0.0f - raw_f(b0, 0x110u);                   // 0x156c v73
        P float dy_ = 0.0f - raw_f(b0, 0x114u);                   // 0x1574 v74
        P float dz_ = 0.0f - raw_f(b0, 0x118u);                   // 0x157c v72
        if (cbv_u(b2e0, 0xa8u) != 0u) {                           // 0x1584
            float sac = cbv_f(b2e0, 0xacu);                       // s25
            uint iy = (uint(int(lmul(b48, k.v))) << 7u) & 0x3f80u;            // 0x159c-0x15b8
            uint ix = uint(int(lmul(b44, k.u))) & 0x7fu;
            uint iz = (raw_u(a1e0, 0x5f0u) << 14u) & 0xc000u;     // 0x15c4-0x15d4
            Buffer<float4> t2e0 = ResourceDescriptorHeap[sA_2e0];
            uint wq = asuint(t2e0.Load(int(ix | iz | iy)).x);   // 0x15e8
            float4 cd0 = float4(cbv_f(b2e0, 0xd0u), cbv_f(b2e0, 0xd4u), cbv_f(b2e0, 0xd8u), 0.0f);   // s12..s14
            float4 ce0 = float4(cbv_f(b2e0, 0xe0u), cbv_f(b2e0, 0xe4u), cbv_f(b2e0, 0xe8u), 0.0f);   // s16..s18
            P float qa = float(wq & 0xffu) + 0.5f;                // 0x1600, 0x1608
            P float qb = float((wq >> 8u) & 0xffu) + 0.5f;        // 0x1604, 0x160c
            qa = mad(asfloat(0x3c000000u), qa, -1.0f);            // 0x1610 v75
            qb = mad(asfloat(0x3c000000u), qb, -1.0f);            // 0x161c v76
            P float ang, rr;
            if (abs(qa) > abs(qb)) {                              // 0x1628
                ang = lmul(asfloat(0x3f490fdbu), lmul(qb, rcp_c(qa)));          // 0x1630-0x1638
                rr = qa;
            } else {
                ang = mad(lmul(qa, rcp_c(qb)), asfloat(0xbf490fdbu), asfloat(0x3fc90fdbu));   // 0x1648-0x165c
                rr = qb;
            }
            P float tr = lmul(0.15915494f, ang);                  // 0x1670
            rr = lmul(sac, rr);                                   // 0x1674
            tr = trunc(tr);                                       // 0x1678
            tr = mad(ang, 0.15915494f, -tr);                      // 0x167c
            P float rs = lmul(rr, sin_c(tr));                     // 0x1684, 0x168c
            P float rc = lmul(rr, cos_c(tr));                     // 0x1688, 0x1690
            P float q = mad(-rs, rs, 1.0f);                       // 0x1694
            P float ox = lmul(cd0.x, rc);                         // 0x16a0
            q = mad(-rc, rc, q);                                  // 0x16a4
            P float oy = lmul(cd0.y, rc);                         // 0x16ac
            P float oz = lmul(cd0.z, rc);                         // 0x16b0
            ox = mad(ce0.x, rs, ox);                              // 0x16b4
            q = sqrt(q);                                          // 0x16b8
            oy = mad(ce0.y, rs, oy);                              // 0x16bc
            oz = mad(ce0.z, rs, oz);                              // 0x16c0
            dx_ = mad(q, dx_, ox);                                // 0x16c4
            dy_ = mad(q, dy_, oy);                                // 0x16c8
            dz_ = mad(q, dz_, oz);                                // 0x16cc
        }
        P float rz_ = rcp_c(abs(dz_));                            // 0x16e4
        dx_ = lmul(asfloat(0x3d800000u), dx_);                    // 0x16f4
        dy_ = lmul(asfloat(0x3d800000u), dy_);                    // 0x16fc
        dz_ = lmul(asfloat(0x3d800000u), dz_);                    // 0x171c
        rz_ = lmul(asfloat(0x437a0000u), rz_);                    // 0x1724
        dx_ = lmul(dx_, rz_);                                     // 0x172c
        dy_ = lmul(dy_, rz_);                                     // 0x1730
        dz_ = lmul(dz_, rz_);                                     // 0x1734
        float4 e6e0 = float4(raw_f(a1e0, 0x6e0u), raw_f(a1e0, 0x6e4u), raw_f(a1e0, 0x6e8u), 0.0f);   // s20..s22
        float4 e6ec = float4(raw_f(a1e0, 0x6ecu), raw_f(a1e0, 0x6f0u), raw_f(a1e0, 0x6f4u), 0.0f);   // s24..s26
        Texture2D<float4> t8c0 = ResourceDescriptorHeap[sA_8c0];
        const float K1 = asfloat(0x3fa0902eu), K2 = asfloat(0x3f8f5c29u), K3 = asfloat(0x3fb3d4aeu), K4 = asfloat(0x3fc96915u);
        const float K5 = asfloat(0x3fe1946au), K6 = asfloat(0x3ffca639u), K7 = asfloat(0x400d7bceu);
        P float sx = lmul(e6e0.x, dx_);                           // 0x1750 v78
        P float sy = lmul(e6e0.y, dy_);                           // 0x1754 v79
        P float bu = mad(e6e0.x, k.p0.x, e6ec.x);                 // 0x1758 v76
        P float bv = mad(e6e0.y, k.p0.y, e6ec.y);                 // 0x1760 v77
        P float bh = mad(e6e0.z, k.p0.z, e6ec.z);                 // 0x1768 v75
        P float s1x = lmul(K1, sx), s1y = lmul(K1, sy);           // 0x1770, 0x1778 v82, v83
        float h0_ = t8c0.SampleLevel(samp_d, float2(mad(sx, k.dither, bu), mad(sy, k.dither, bv)), 0.0f).x;   // 0x17a8
        bu = mad(e6e0.x, dx_, bu);                                // 0x1790
        bv = mad(e6e0.y, dy_, bv);                                // 0x1794
        P float s2x = lmul(K2, sx), s2y = lmul(K2, sy);           // 0x1798, 0x17a0 v73, v74
        P float s3x = lmul(K3, sx), s3y = lmul(K3, sy);           // 0x17b4, 0x17bc v84, v81
        float h1_ = t8c0.SampleLevel(samp_d, float2(mad(s2x, k.dither, bu), mad(s2y, k.dither, bv)), 0.0f).x;  // 0x17f4
        bv = mad(K2, sy, bv);                                     // 0x17d4
        bu = mad(K2, sx, bu);                                     // 0x17dc
        P float s4x = lmul(K4, sx), s4y = lmul(K4, sy);           // 0x17e4, 0x17ec v88, v89
        float h2_ = t8c0.SampleLevel(samp_d, float2(mad(s1x, k.dither, bu), mad(s1y, k.dither, bv)), 0.0f).x;  // 0x1820
        bv = mad(K1, sy, bv);                                     // 0x1810
        bu = mad(K1, sx, bu);                                     // 0x1818
        float h3_ = t8c0.SampleLevel(samp_d, float2(mad(s3x, k.dither, bu), mad(s3y, k.dither, bv)), 0.0f).x;  // 0x185c
        bv = mad(K1, s2y, bv);                                    // 0x183c
        bu = mad(K1, s2x, bu);                                    // 0x1844
        P float s5x = lmul(K5, sx), s5y = lmul(K5, sy);           // 0x184c, 0x1854 v73, v74
        float h4_ = t8c0.SampleLevel(samp_d, float2(mad(s4x, k.dither, bu), mad(s4y, k.dither, bv)), 0.0f).x;  // 0x1898
        bu = mad(K1, s1x, bu);                                    // 0x1878
        bv = mad(K1, s1y, bv);                                    // 0x1880
        P float s6x = lmul(K6, sx), s6y = lmul(K6, sy);           // 0x1888, 0x1890 v82, v83
        float h5_ = t8c0.SampleLevel(samp_d, float2(mad(s5x, k.dither, bu), mad(s5y, k.dither, bv)), 0.0f).x;  // 0x18d4
        bv = mad(K1, s3y, bv);                                    // 0x18b4
        bu = mad(K1, s3x, bu);                                    // 0x18bc
        P float s7x = lmul(K7, sx), s7y = lmul(K7, sy);           // 0x18c4, 0x18cc v78, v79
        float h6_ = t8c0.SampleLevel(samp_d, float2(mad(s6x, k.dither, bu), mad(s6y, k.dither, bv)), 0.0f).x;  // 0x1900
        bu = mad(K1, s4x, bu);                                    // 0x18f0
        bv = mad(K1, s4y, bv);                                    // 0x18f8
        float h7_ = t8c0.SampleLevel(samp_d, float2(mad(s7x, k.dither, bu), mad(s7y, k.dither, bv)), 0.0f).x;  // 0x1914
        P float sz_ = lmul(e6e0.z, dz_);                          // 0x1920 v77
        P float r0 = mad(sz_, k.dither, bh);                      // 0x1924
        bh = mad(e6e0.z, dz_, bh);                                // 0x192c
        P float s2z = lmul(K2, sz_), s1z = lmul(K1, sz_), s3z = lmul(K3, sz_), s4z = lmul(K4, sz_);   // 0x1930-0x1948
        P float r1 = mad(s2z, k.dither, bh);                      // 0x1950
        bh = mad(K2, sz_, bh);                                    // 0x1958
        P float t0 = h0_ > r0 ? 0.0f : 1.0f;                      // 0x1964, 0x1978
        P float r2 = mad(s1z, k.dither, bh);                      // 0x1968
        bh = mad(K1, sz_, bh);                                    // 0x1970
        P float t1 = h1_ > r1 ? 0.0f : 1.0f;                      // 0x1984, 0x1988
        P float r3 = mad(s3z, k.dither, bh);                      // 0x1998
        bh = mad(K1, s2z, bh);                                    // 0x19a0
        P float pp = lmul(t1, t0);                                // 0x19a8
        P float t2 = h2_ > r2 ? 0.0f : 1.0f;                      // 0x1994, 0x19ac
        P float s5z = lmul(K5, sz_);                              // 0x19bc
        pp = lmul(t2, pp);                                        // 0x19c4
        P float r4 = mad(s4z, k.dither, bh);                      // 0x19c8
        P float t3 = h3_ > r3 ? 0.0f : 1.0f;                      // 0x19b8, 0x19d0
        bh = mad(K1, s1z, bh);                                    // 0x19d8
        pp = lmul(t3, pp);                                        // 0x19e8
        P float r5 = mad(s5z, k.dither, bh);                      // 0x19ec
        P float s6z = lmul(K6, sz_);                              // 0x19f4
        bh = mad(K1, s3z, bh);                                    // 0x19fc
        P float t4 = h4_ > r4 ? 0.0f : 1.0f;                      // 0x19e4, 0x1a04
        P float s7z = lmul(K7, sz_);                              // 0x1a0c
        pp = lmul(t4, pp);                                        // 0x1a1c
        P float r6 = mad(s6z, k.dither, bh);                      // 0x1a20
        bh = mad(K1, s4z, bh);                                    // 0x1a28
        P float t5 = h5_ > r5 ? 0.0f : 1.0f;                      // 0x1a18, 0x1a30
        P float r7 = mad(s7z, k.dither, bh);                      // 0x1a40
        pp = lmul(t5, pp);                                        // 0x1a44
        P float t6 = h6_ > r6 ? 0.0f : 1.0f;                      // 0x1a3c, 0x1a48
        P float t7 = h7_ > r7 ? 0.0f : 1.0f;                      // 0x1a54, 0x1a64
        pp = lmul(t6, pp);                                        // 0x1a60
        P float rd = rcp_c(s34 - v71);                            // 0x1a58, 0x1a7c
        rd = isinf(rd) ? abs(rd) : rd;                            // 0x1a8c-0x1aa8
        k.ds_ramp = sat(lmul(rd, d37 - v71));                     // 0x1a5c, 0x1ab4
        k.ds_t7 = t7; k.ds_p7 = pp;
    }

    // 0x1acc-0x1b58: the map of A+0x9e0 [0xe4] bit 0.
    Cbv a9e0 = cA_9e0;
    uint s24 = cbv_u(a9e0, 0xe4u);
    P float lim = 1.0f;                                           // 0x1ad4 v74
    if ((s24 & 1u) == 1u) {
        uint sh = 1u & ~(s24 >> 2u);                              // 0x1b0c, 0x1b10
        uint mx = uint(lmul(b44, k.u)) >> sh;                     // 0x1b24-0x1b34
        uint my = uint(lmul(b48, k.v)) >> sh;
        Texture2D<float4> t8a0 = ResourceDescriptorHeap[sA_8a0];
        P float b = lmul(asfloat(0x3b808081u), ubyte(asuint(t8a0.Load(int3(mx, my, 0)).x), 0u));   // 0x1b3c-0x1b50
        lim = lmul(b, b);                                         // 0x1b58
    }
    k.lim = lim;

    // 0x1b5c-0x1e1c: the sun, the offsets, the flags.
    Cbv b280 = cB_280;
    k.s86 = mad(swy, asfloat(0x3f19999au), asfloat(0xbe99999au));   // 0x1b7c v80
    k.wave_k = sat(lmul(c760.x, wk));                             // 0x1b88 v79
    P float sg = lmul(sb0.y, sunk);                               // 0x1b90
    k.ph_da = k58 - p48;                                          // 0x1b94 v75
    k.ph_db = k58 - p44;                                          // 0x1b98 v76
    k.ph_dc = k58 - p45;                                          // 0x1b9c v77
    P float sr = lmul(sb0.x, sunk);                               // 0x1ba0
    P float sbb = lmul(sb0.z, sunk);                              // 0x1ba4
    sg = lmul(a220_54, sg);                                       // 0x1ba8
    P float pl2 = lmul(k.posy, k.posy);                           // 0x1bac
    sr = lmul(a220_54, sr);                                       // 0x1bb4
    sbb = lmul(a220_54, sbb);                                     // 0x1bb8
    j67 = mad(-k.s46, cy, j67);                                   // 0x1bbc
    pl2 = mad(k.posx, k.posx, pl2);                               // 0x1bc4
    k.bitf = bit2 != 0u ? 1.0f : 0.0f;                            // 0x1bb0, 0x1bc8 v81
    pl2 = mad(k.posz, k.posz, pl2);                               // 0x1c3c
    k.pl2 = pl2;
    P float sunr = lmul(sr, sunc.x);                              // 0x1c40
    P float sung = lmul(sg, sunc.y);                              // 0x1c44
    P float sunb = lmul(sbb, sunc.z);                             // 0x1c48
    j68 = mad(-k.s46, cx, j68);                                   // 0x1c4c
    k.bitn = 1.0f - k.bitf;                                       // 0x1c54 v82
    k.sun_r = lmul(s55, sunr);                                    // 0x1c58
    k.sun_g = lmul(s55, sung);                                    // 0x1c6c
    k.sun_b = lmul(s55, sunb);                                    // 0x1c88
    float4 c4 = float4(cbv_f(b2c0, 0xc4u), cbv_f(b2c0, 0xc8u), cbv_f(b2c0, 0xccu), cbv_f(b2c0, 0xd0u));   // s32..s35
    float s3c = cbv_f(b280, 0x3cu);
    k.amb = cbv_f(b2c0, 0x8cu);
    uint s26 = cbv_u(b280, 0x1c4u), s27 = cbv_u(b280, 0x1c8u);
    uint s24b = cbv_u(b280, 0x88u);
    float s25b = cbv_f(b280, 0x8cu);
    float s29b = cbv_f(b280, 0x158u);
    k.a20 = float4(cbv_f(b280, 0x20u), cbv_f(b280, 0x24u), cbv_f(b280, 0x28u), cbv_f(b280, 0x2cu));
    k.a230 = float4(cbv_f(b280, 0x230u), cbv_f(b280, 0x234u), cbv_f(b280, 0x238u), cbv_f(b280, 0x23cu));
    k.b170 = float3(cbv_f(b2c0, 0x170u), cbv_f(b2c0, 0x174u), cbv_f(b2c0, 0x178u));
    float2 c1d0 = float2(cbv_f(a980, 0x1d0u), cbv_f(a980, 0x1d4u));
    k.s59 = cbv_f(a980, 0x75cu);
    k.s60 = cbv_f(a980, 0x778u);
    k.s73 = cbv_f(a980, 0x794u);
    k.fog_a = c4.y; k.fog_b = c4.z;
    k.s72 = cbv_f(b2c0, 0xd0u);
    k.surf = cbv_f(b2c0, 0xd8u);
    k.fog = asuint(c4.x) != 0u;                                   // 0x1c68
    k.f3c = asuint(s3c) != 0u;                                    // 0x1c74
    int casc = int(s25b);                                         // 0x1c84
    k.s75 = 0.5f - s29b;                                          // 0x1c8c (first lane 0x1ca4: made from scalars)
    k.fc8 = (s27 & 2u) == 0u;                                     // 0x1ce4-0x1cec
    k.f1c4 = s26 != 0u;                                           // 0x1cf0
    k.f88 = s24b != 0u;                                           // 0x1d08
    k.casc3 = casc == 3;                                          // 0x1d18
    k.f3c3 = 3.0f == s3c;                                         // 0x1d24
    P float s46m = -1.0f + k.s46;                                 // 0x1d44
    j69 = mad(-s46m, cy, j69);                                    // 0x1d54
    j70 = mad(-s46m, cx, j70);                                    // 0x1d5c
    k.fy = uint(lmul(c1d0.y, k.v));                               // 0x1d64, 0x1d78 v60
    k.f778 = k.s60 > 0.0f;                                        // 0x1d70
    k.fx = uint(lmul(c1d0.x, k.u));                               // 0x1da0, 0x1dc0 v59
    k.below = k.surf <= k.p0.z;                                   // 0x1dcc
    k.go = true;
    k.j67 = j67; k.j68 = j68; k.j69 = j69; k.j70 = j70;
    return k;
}

// v_cubeid/cubema/cubesc/cubetc on (x, y, z), with the face index shifted by `sh`.
float3 cube_face(float x, float y, float z, uint sh)
{
    float ax = abs(x), ay = abs(y), az = abs(z);
    bool zm = (az >= ax) && (az >= ay);
    bool ym = ay >= ax;
    P float ma = (zm ? z : (ym ? y : x)) * 2.0f;
    P float sc = zm ? (z < 0.0f ? -x : x) : (ym ? x : (x < 0.0f ? z : -z));
    P float tc = zm ? -y : (ym ? (y < 0.0f ? -z : z) : -y);
    float id = zm ? (z < 0.0f ? 5.0f : 4.0f) : (ym ? (y < 0.0f ? 3.0f : 2.0f) : (x < 0.0f ? 1.0f : 0.0f));
    P float r = 1.0f / abs(ma);
    P float u = mad(r, sc, 0.5f);
    P float v = mad(r, tc, 0.5f);
    return float3(u, v, float(uint(id) >> sh));
}

// ---- the lane's state through the march ----
static Setup K;
static float tt;              // v83: the sample's distance
static float dep;             // v90: depth below B+0x2c0 [0xd8]
static float3 rp;             // v113, v112, v111: the sample's position (camera added back, 0x2e8c-0x2e94)
static float phk;             // v92
static float3 accI;           // v105, v103, v102: the lights' in-scatter, without phase
static float3 accP;           // v104, v106, v107: the lights' in-scatter, with the phase
static float3 ek;             // v93, v94, v95 (0x289c-0x28b0): -log2(e) * extinction

// One light of the cluster (0x2fb0-0x47f8).
void light_one(uint L)
{
    Raw a200 = rA_200;
    Raw a1e0 = rA_1e0;
    uint base = L << 9u;                                          // 0x2fc0 s92
    uint b16 = base | 16u;                                        // 0x2fc4 s59
    uint r10 = raw_u(a200, b16), r14 = raw_u(a200, b16 + 4u), r18 = raw_u(a200, b16 + 8u), r1c = raw_u(a200, b16 + 12u);
    uint r20 = raw_u(a200, b16 + 16u), r24 = raw_u(a200, b16 + 20u), r28 = raw_u(a200, b16 + 24u), r2c = raw_u(a200, b16 + 28u);
    float lpx = raw_f(a200, base), lpy = raw_f(a200, base + 4u), lpz = raw_f(a200, base + 8u);   // s36..s38
    P float qb = mad(h_hi(r14), h_hi(r14), 0.0f);                 // 0x2fe0
    P float qa = mad(h_hi(r20), h_hi(r20), 0.0f);                 // 0x2fe8
    P float dy = lpy - rp.y;                                      // 0x2ff0 v123
    P float dx = lpx - rp.x;                                      // 0x2ff4 v122
    P float dz = lpz - rp.z;                                      // 0x2ff8 v121
    qb = mad(h_lo(r14), h_lo(r14), qb);
    qa = mad(h_lo(r20), h_lo(r20), qa);
    P float d2 = lmul(dy, dy);                                    // 0x300c
    qb = mad(h_lo(r18), h_lo(r18), qb);
    qa = mad(h_lo(r24), h_lo(r24), qa);
    d2 = mad(dx, dx, d2);
    float hs_lo = h_lo(r2c);                                      // 0x3034 v147
    float hs_hi = h_hi(r2c);                                      // 0x303c v149
    qb = rsqrt(qb);
    d2 = mad(dz, dz, d2);                                         // 0x3040 v117
    qa = rsqrt(qa);
    // A = normalised (lo r20, hi r20, lo r24), B = normalised (lo r14, hi r14, lo r18), C = A x B (0x3048-0x30a8).
    P float Ax = mad(qa, h_lo(r20), 0.0f);
    P float Ay = mad(qa, h_hi(r20), 0.0f);
    P float By = mad(qb, h_hi(r14), 0.0f);
    P float Az = mad(qa, h_lo(r24), 0.0f);
    P float Bx = mad(qb, h_lo(r14), 0.0f);
    P float Bz = mad(qb, h_lo(r18), 0.0f);
    P float rd = rsqrt(d2);                                       // 0x3058 v118
    P float t96 = lmul(Ax, By);
    P float t85 = lmul(Ay, Bz);
    P float dl = sqrt(d2);                                        // 0x3084 v116
    P float t89 = lmul(Az, Bx);
    P float Cx = mad(Az, By, -t85);
    P float Cz = mad(Ay, Bx, -t96);
    P float Lz = lmul(rd, dz);
    P float Ly = lmul(rd, dy);
    P float Lx = lmul(rd, dx);
    P float Cy = mad(Ax, Bz, -t89);

    // 0x30b0-0x32b8: the light's strength.
    P float inten = 0.0f;                                         // v124
    if ((r18 & 0x20000u) == 0u) {
        P float en = 1.0f;                                        // v120
        if ((raw_u(a1e0, 0x70cu) & 0x200000u) != 0u) {
            uint f = raw_u(a200, b16 + 8u);
            bool b22 = ((f >> 22u) & 1u) == 1u;
            bool n23 = (f & 0x800000u) == 0u;
            en = (n23 && b22) ? 0.0f : 1.0f;                      // 0x3128
        }
        uint f = raw_u(a200, b16 + 8u);
        P float e94 = lmul(en, K.bitf);                           // 0x313c
        e94 = ((f >> 20u) & 1u) == 1u ? e94 : en;                 // 0x3164
        P float e90 = lmul(e94, K.bitn);                          // 0x3174
        e90 = ((f >> 21u) & 1u) == 1u ? e90 : e94;                // 0x3188
        if ((f & 0x1000000u) != 0u) {
            uint w3c = raw_u(a200, base + 60u);                   // 0x31b4
            P float occ = 1.0f;
            if (w3c > 0xffffffu) {
                uint n = w3c >> 24u;
                uint kk = 0u;
                do {                                              // 0x31d8-0x3234: n planes, at most 255
                    uint off = base + ((((kk << 5u) | 16u) + 0x90u));
                    kk++;
                    float4 pl = float4(raw_f(a200, off), raw_f(a200, off + 4u), raw_f(a200, off + 8u), raw_f(a200, off + 12u));
                    P float o = lmul(-dy, pl.y);
                    o = mad(-dx, pl.x, o);
                    o = mad(-dz, pl.z, o);
                    o = sat(o + pl.w);
                    o = lmul(o, o);
                    occ = lmul(o, occ);
                } while (kk < n);
            }
            P float om = 1.0f - occ;
            occ = ((raw_u(a200, b16 + 8u) >> 27u) & 1u) == 1u ? om : occ;
            e90 = lmul(occ, e90);
        }
        inten = mad(h_lo((raw_u(a200, b16) >> 17u) & 0x7fe0u), e90, 0.0f);
    }

    uint type = raw_u(a200, b16 + 8u) >> 30u;
    if (!(inten < 0.0f || inten > 0.0f)) return;                  // v_cmpx_lg 0, v124

    // The light's own shadow.
    uint si = (raw_u(a200, b16) >> 9u) & 0x1ffu;
    P float shd = 1.0f;
    uint off60 = base + 0x60u;
    if (si != 0x1ffu) {
        Raw a0 = rA_0;
        Raw a180 = rA_180;
        uint sb = si * 0x88u;
        uint w0 = raw_u(a0, sb);
        float3 dc = float3(raw_f(a180, 0xdcu), raw_f(a180, 0xe0u), raw_f(a180, 0xe4u));
        float m10 = raw_f(a0, sb + 16u), m14 = raw_f(a0, sb + 20u), m18 = raw_f(a0, sb + 24u), m1c = raw_f(a0, sb + 28u);
        float m20 = raw_f(a0, sb + 32u), m24 = raw_f(a0, sb + 36u), m28 = raw_f(a0, sb + 40u), m2c = raw_f(a0, sb + 44u);
        float m30 = raw_f(a0, sb + 48u), m34 = raw_f(a0, sb + 52u), m38 = raw_f(a0, sb + 56u), m3c = raw_f(a0, sb + 60u);
        uint hw = raw_u(a0, sb + 4u);
        float k5c = raw_f(a0, sb + 0x5cu), k64 = raw_f(a0, sb + 0x64u);
        P float py = m38 + rp.y;
        P float px = m34 + rp.x;
        P float pz = m3c + rp.z;
        py = dc.y + py;
        px = dc.x + px;
        pz = dc.z + pz;
        if ((w0 & 3u) == 3u) {
            // A projected map.
            P float w = lmul(m2c, py);
            P float pp = lmul(py, py);
            P float v = lmul(m20, py);
            w = mad(m28, px, w);
            P float u = lmul(m14, py);
            pp = mad(px, px, pp);
            w = mad(m30, pz, w);
            u = mad(m10, px, u);
            v = mad(m1c, px, v);
            pp = mad(pz, pz, pp);
            P float rw = rcp_c(w);
            u = mad(m18, pz, u);
            v = mad(m24, pz, v);
            P float pl = sqrt(pp);
            u = lmul(u, rw);
            v = lmul(v, rw);
            u = mad(u, -0.5f, 0.5f);
            v = mad(v, 0.5f, 0.5f);
            P float dref = mad(k5c, pl, -k64);
            Texture2D<float4> st = ResourceDescriptorHeap[NonUniformResourceIndex(heap_index(hw))];
            shd = st.SampleCmpLevelZero(samp_f, float2(u, v), dref);
        } else {
            // A cube of faces in a 2D array.
            P float a = lmul(m14, py);
            P float b = lmul(m20, py);
            P float c = lmul(m2c, py);
            a = mad(m10, px, a);
            b = mad(m1c, px, b);
            c = mad(m28, px, c);
            a = mad(m18, pz, a);
            b = mad(m24, pz, b);
            c = mad(m30, pz, c);
            P float l2 = lmul(a, a);
            l2 = mad(b, b, l2);
            l2 = mad(c, c, l2);
            P float rl = rsqrt(l2);
            P float pl = sqrt(l2);
            P float z = lmul(-c, rl);
            P float y = lmul(-b, rl);
            P float x = lmul(-a, rl);
            P float dref = mad(k5c, pl, -k64);
            float3 f = cube_face(x, y, z, (w0 >> 6u) & 1u);
            Texture2DArray<float4> st = ResourceDescriptorHeap[NonUniformResourceIndex(heap_index(hw))];
            shd = st.SampleCmpLevelZero(samp_f, f, dref);
        }
        P float s = shd + -1.0f;
        s = lmul(asfloat(0x3b808081u), s);
        shd = mad(s, ubyte(raw_u(a200, off60), 3u), 1.0f);
    }
    P float s2 = shd + -1.0f;
    s2 = lmul(asfloat(0x3b808081u), s2);
    uint w60 = raw_u(a200, off60);
    shd = mad(s2, ubyte(w60, 3u), 1.0f);
    P float str = lmul(shd, inten);
    if (!(str < 0.0f || str > 0.0f)) return;

    // What every type reads.
    P float dB = lmul(dy, By);
    dB = mad(dx, Bx, dB);
    dB = mad(dz, Bz, dB);
    uint w30 = raw_u(a200, base + 48u), w3c = raw_u(a200, base + 60u);
    uint w4c = raw_u(a200, base + 0x4cu);
    uint w40 = raw_u(a200, base + 64u), w44 = raw_u(a200, base + 68u);
    float w50 = raw_f(a200, base + 0x50u), w54 = raw_f(a200, base + 0x54u), w58 = raw_f(a200, base + 0x58u);
    uint w50u = raw_u(a200, base + 0x50u), w5c = raw_u(a200, base + 0x5cu);
    float w38 = raw_f(a200, base + 0x38u);
    uint w70 = raw_u(a200, base + 0x70u), w74 = raw_u(a200, base + 0x74u), w78 = raw_u(a200, base + 0x78u), w7c = raw_u(a200, base + 0x7cu);
    uint gobo = w30 & 0xffffffu;
    float h3c = h_lo(w3c);
    P float hh = mad(h_lo(r2c), h_lo(r2c), 0.0f);
    uint proj = w4c & 0xffffffu;
    P float lod = float((raw_u(a200, b16) >> 18u) & 15u);
    P float g78x = h_lo(w78);
    P float g78y = h_hi(w78);
    float3 gc = 1.0f;
    P float d2c = d2;
    float3 pc = 1.0f;
    P float att;
    P float3 Ln;
    if (type == 1u) {
        // A spot.
        Raw a80 = rA_80;
        P float b107 = ubyte(w40, 3u);
        P float y93 = mad(By, dB, -dy);
        P float n99 = mad(-dB, 1.0f, -h_hi(w5c));
        P float t106 = lmul(By, Ly);
        P float x92 = mad(Bx, dB, -dx);
        P float k100 = lmul(asfloat(0x3b808081u), b107);
        y93 = lmul(y93, y93);
        P float c102 = fmax_c(0.0f, n99);
        P float z91 = mad(Bz, dB, -dz);
        P float a108 = mad(h_lo(w44), 1.0f, -h_hi(w44));
        P float p101 = mad(k100, By, lpy);
        P float p103 = mad(k100, Bx, lpx);
        y93 = mad(x92, x92, y93);
        P float p105 = mad(k100, Bz, lpz);
        P float c92 = mad(Bx, -Lx, -t106);
        P float p99 = p101 - rp.y;
        P float f101 = mad(h_hi(w7c), d2, 0.0f);
        float a80w = raw_f(a80, L << 3u);
        P float p100 = p103 - rp.x;
        P float q103 = lmul(p99, p99);
        c102 = sat(mad(c102, h_lo(w5c), 0.0f));
        y93 = mad(z91, z91, y93);
        f101 = sat(mad(-f101, f101, 1.0f));
        c92 = sat(mad(-Bz, Lz, c92));
        p105 = p105 - rp.z;
        P float c91 = lmul(c102, c102);
        q103 = mad(p100, p100, q103);
        f101 = lmul(f101, f101);
        y93 = sqrt(y93);
        c102 = mad(c102, -2.0f, 3.0f);
        c91 = lmul(c91, a108);
        q103 = mad(p105, p105, q103);
        P float r104 = sat(mad(d2, h3c, w38));
        bool front = a80w >= -dB;
        c91 = mad(c91, c102, h_hi(w44));
        P float q102 = q103 + hh;
        c92 = sat(mad(c92, h_lo(r1c), h_hi(r1c)));
        P float m97 = mad(asfloat(0xbb808081u), b107, -dB);
        P float on = front ? 1.0f : 0.0f;
        c91 = sat(lmul(c91, y93));
        P float rq = rcp_c(q102);
        P float e108 = mad(-c92, c92, 3.0f);
        P float e102 = mad(c92, -c92, c92);
        P float s98 = lmul(on, str);
        e108 = mad(-c92, c92, e108);
        s98 = lmul(f101, s98);
        P float e101 = lmul(c92, c92);
        P float a90 = lmul(hh, rq);
        s98 = lmul(s98, r104);
        e101 = lmul(e101, e101);
        P float e104 = mad(c91, -2.0f, 3.0f);
        c91 = lmul(c91, c91);
        a90 = lmul(w58, a90);
        P float s92 = lmul(s98, c92);
        e102 = mad(e101, e108, e102);
        P float rn = rsqrt(q103);
        c91 = mad(-c91, e104, 1.0f);
        s92 = lmul(s92, e102);
        P float s104 = lmul(s92, c91);
        Ln.z = lmul(p105, rn);
        Ln.y = lmul(p99, rn);
        Ln.x = lmul(p100, rn);
        att = lmul(a90, s104);
        if (gobo != 0u) {
            P float b106 = mad(Bx, Lx, t106);
            P float g98 = lmul(Ay, Ly);
            P float g89 = lmul(Cy, Ly);
            P float hv = mad(h_hi(w70), 0.5f, 0.0f);
            P float hu = mad(h_lo(w70), 0.5f, 0.0f);
            b106 = mad(Bz, Lz, b106);
            g98 = mad(Ax, Lx, g98);
            g89 = mad(Cx, Lx, g89);
            g98 = mad(Az, Lz, g98);
            g89 = mad(Cz, Lz, g89);
            P float g88 = mad(h_hi(r28), b106, 0.0f);
            g89 = mad(h_lo(r28), g89, 0.0f);
            g98 = mad(g98, h_lo(r28), 0.0f);
            g88 = rcp_c(g88);
            g98 = lmul(g98, g88);
            g88 = lmul(g89, g88);
            P float gv = mad(-hv, g98, 0.5f);
            P float gu = mad(hu, g88, 0.5f);
            Texture2D<float4> gt = ResourceDescriptorHeap[NonUniformResourceIndex(heap_index(gobo))];
            gc = gt.SampleLevel(samp_d, float2(gu, gv), 0.0f).xyz;
        }
        if (proj != 0u) {
            P float p88 = lmul(p99, Cy);
            P float p89 = lmul(Ay, p99);
            P float p98 = 1.0f + m97;
            p88 = mad(-p100, Cx, -p88);
            p89 = mad(-p100, Ax, -p89);
            P float p97 = sat(mad(h_lo(w50u), m97, 0.0f));
            p98 = rcp_c(p98);
            p88 = mad(-p105, Cz, p88);
            p89 = mad(-p105, Az, p89);
            P float pl = lmul(p97, lod);
            p88 = mad(p88, h_lo(w74), 0.0f);
            p89 = mad(p89, h_hi(w74), 0.0f);
            P float pu = mad(p88, p98, g78x);
            P float pv = mad(-p89, p98, g78y);
            Texture2D<float4> pt = ResourceDescriptorHeap[NonUniformResourceIndex(heap_index(proj))];
            pc = pt.SampleLevel(samp_c, float2(pu, pv), pl).xyz;
        }
    } else if (type == 2u) {
        // A line.
        P float hl = lmul(0.5f, hs_hi);
        P float Dy = mad(hs_hi, By, 0.0f);
        P float Dz = mad(hs_hi, Bz, 0.0f);
        P float Sy = mad(By, -hl, lpy);
        P float Sx = mad(Bx, -hl, lpx);
        P float Sz = mad(Bz, -hl, lpz);
        P float Dx = mad(hs_hi, Bx, 0.0f);
        P float qy = rp.y - Sy;
        P float qx = rp.x - Sx;
        P float qz = rp.z - Sz;
        qy = lmul(qy, Dy);
        qy = mad(qx, Dx, qy);
        P float dd = lmul(Dy, Dy);
        qy = mad(qz, Dz, qy);
        dd = mad(Dx, Dx, dd);
        dd = mad(Dz, Dz, dd);
        dd = rcp_c(dd);
        P float s = sat(lmul(qy, dd));
        Sy = mad(s, Dy, Sy);
        Sx = mad(s, Dx, Sx);
        Sz = mad(s, Dz, Sz);
        P float ty = Sy - rp.y;
        P float tx = Sx - rp.x;
        P float tz = Sz - rp.z;
        P float uy = lpy - Sy;
        P float ux = lpx - Sx;
        P float c2 = lmul(ty, ty);
        P float uz = lpz - Sz;
        c2 = mad(tx, tx, c2);
        c2 = mad(tz, tz, c2);
        d2c = c2;
        P float f100 = mad(c2, h_hi(w7c), 0.0f);
        P float r99 = rcp_c(c2);
        P float f101 = sat(mad(h3c, c2, w38));
        f100 = sat(mad(-f100, f100, 1.0f));
        P float rq = rsqrt(c2);
        f100 = lmul(f100, f100);
        P float a90 = lmul(hh, r99);
        P float s98 = lmul(f100, str);
        a90 = lmul(w58, a90);
        Ln.y = lmul(ty, rq);
        Ln.x = lmul(tx, rq);
        Ln.z = lmul(tz, rq);
        s98 = lmul(s98, f101);
        att = lmul(a90, s98);
        P float k = lmul(asfloat(0x3b808081u), ubyte(w30, 3u));
        ty = mad(k, uy, ty);
        tx = mad(k, ux, tx);
        tz = mad(k, uz, tz);
        P float gz = lmul(By, ty);
        P float gx = lmul(Cy, ty);
        P float gy = lmul(Ay, ty);
        gz = mad(Bx, tx, gz);
        gx = mad(Cx, tx, gx);
        gy = mad(Ax, tx, gy);
        gz = mad(Bz, tz, gz);
        gx = mad(Cz, tz, gx);
        gy = mad(-Az, tz, -gy);
        if (gobo != 0u) {
            TextureCube<float4> gt = ResourceDescriptorHeap[NonUniformResourceIndex(heap_index(gobo))];
            gc = gt.SampleLevel(samp_b, float3(gx, gy, gz), 0.0f).xyz;
        }
        if (proj != 0u) {
            TextureCube<float4> pt = ResourceDescriptorHeap[NonUniformResourceIndex(heap_index(proj))];
            pc = pt.SampleLevel(samp_e, float3(gx, gy, gz), mad(40.0f, h_lo(r2c), 0.0f)).xyz;
        }
    } else if (type == 0u) {
        // A point.
        P float f91 = mad(h_hi(w7c), d2, 0.0f);
        P float f92 = sat(mad(d2, h3c, w38));
        P float bl = lmul(By, Ly);
        f91 = sat(mad(-f91, f91, 1.0f));
        bl = mad(Bx, Lx, bl);
        f91 = lmul(f91, f91);
        bl = mad(Bz, Lz, bl);
        f91 = lmul(f91, str);
        f91 = lmul(f91, f92);
        P float r92 = rcp_c(d2);
        P float a90 = lmul(r92, hh);
        P float ay = lmul(Ay, Ly);
        a90 = lmul(w58, a90);
        ay = mad(Ax, Lx, ay);
        att = lmul(a90, f91);
        P float cl = lmul(Cy, Ly);
        ay = mad(-Az, Lz, -ay);
        cl = mad(Cx, Lx, cl);
        cl = mad(Cz, Lz, cl);
        if (gobo != 0u) {
            TextureCube<float4> gt = ResourceDescriptorHeap[NonUniformResourceIndex(heap_index(gobo))];
            gc = gt.SampleLevel(samp_b, float3(cl, ay, bl), 0.0f).xyz;
        }
        if (proj != 0u) {
            TextureCube<float4> pt = ResourceDescriptorHeap[NonUniformResourceIndex(heap_index(proj))];
            pc = pt.SampleLevel(samp_e, float3(cl, ay, bl), mad(40.0f, h_lo(r2c), 0.0f)).xyz;
        }
        Ln = float3(Lx, Ly, Lz);
    } else {
        // A rectangle, for samples in front of it (dB < -0).
        att = 0.0f;
        if (dB < -0.0f) {
            P float a90 = lmul(Ay, dy);
            P float c100 = lmul(dy, Cy);
            P float e103 = mad(Cy, hs_hi, 0.0f);
            P float p106 = mad(hs_lo, -Ax, dx);
            P float p107 = mad(hs_lo, -Ay, dy);
            P float n99 = mad(-dx, Ax, -a90);
            c100 = mad(-dx, Cx, -c100);
            P float p108 = mad(hs_lo, -Az, dz);
            P float p109 = mad(Ax, hs_lo, dx);
            P float p110 = mad(Ay, hs_lo, dy);
            n99 = mad(-dz, Az, n99);
            c100 = mad(-dz, Cz, c100);
            P float p111 = mad(Az, hs_lo, dz);
            P float e90 = mad(Cx, hs_hi, 0.0f);
            P float e105 = mad(Cz, hs_hi, 0.0f);
            bool sa_ = 0.0f <= n99;
            P float q112 = mad(-c100, Cy, -dy);
            P float q114 = mad(-c100, Cx, -dx);
            P float q115 = mad(-c100, Cz, -dz);
            bool sc_ = 0.0f <= c100;
            P float sl = sa_ ? hs_lo : -hs_lo;
            p107 = mad(-Cy, hs_hi, p107);
            p110 = mad(Cy, hs_hi, p110);
            p106 = mad(-Cx, hs_hi, p106);
            p108 = mad(-Cz, hs_hi, p108);
            q112 = mad(-sl, Ay, q112);
            q114 = mad(-sl, Ax, q114);
            q115 = mad(-sl, Az, q115);
            e103 = mad(Ay, hs_lo, -e103);
            p109 = mad(Cx, hs_hi, p109);
            P float l116 = lmul(q112, q112);
            p111 = mad(Cz, hs_hi, p111);
            P float q118 = mad(-n99, Ay, -dy);
            P float sh_ = sc_ ? hs_hi : -hs_hi;
            P float q122 = mad(-n99, Ax, -dx);
            l116 = mad(q114, q114, l116);
            e90 = mad(Ax, hs_lo, -e90);
            e105 = mad(Az, hs_lo, -e105);
            P float p117 = e103 + dy;
            q118 = mad(-sh_, Cy, q118);
            l116 = mad(q115, q115, l116);
            P float l121 = lmul(p107, p107);
            P float l123 = lmul(p110, p110);
            P float q124 = mad(-n99, Az, -dz);
            P float p113 = e90 + dx;
            l116 = rsqrt(l116);
            P float l126 = lmul(p117, p117);
            q122 = mad(-sh_, Cx, q122);
            P float l125 = lmul(q118, q118);
            l121 = mad(p106, p106, l121);
            l123 = mad(p109, p109, l123);
            P float p120 = e105 + dz;
            l126 = mad(p113, p113, l126);
            q124 = mad(-sh_, Cz, q124);
            l125 = mad(q122, q122, l125);
            q112 = lmul(l116, q112);
            q114 = lmul(l116, q114);
            P float p93 = dy - e103;
            l121 = mad(p108, p108, l121);
            l125 = mad(q124, q124, l125);
            q112 = lmul(Ay, q112);
            q115 = lmul(l116, q115);
            l126 = mad(p120, p120, l126);
            l123 = mad(p111, p111, l123);
            P float p90 = dx - e90;
            q112 = mad(Ax, q114, q112);
            P float r114 = rsqrt(l121);
            P float l119 = lmul(p93, p93);
            P float p91 = dz - e105;
            q112 = mad(Az, q115, q112);
            P float r115 = rsqrt(l123);
            l119 = mad(p90, p90, l119);
            P float f101 = mad(h_hi(w7c), d2, 0.0f);
            P float t102 = 3.0f;
            P float c103 = sa_ ? -q112 : q112;
            P float r116 = rsqrt(l125);
            P float n105 = lmul(r114, p106);
            P float n108 = lmul(r114, p108);
            l119 = mad(p91, p91, l119);
            P float n107 = lmul(r114, p107);
            P float r92 = rsqrt(l126);
            P float n111 = lmul(r115, p111);
            P float n109 = lmul(r115, p109);
            P float n110 = lmul(r115, p110);
            f101 = sat(mad(-f101, f101, 1.0f));
            P float m112 = lmul(r116, q118);
            P float r115b = rsqrt(l119);
            P float m106 = lmul(r116, q122);
            P float m116 = lmul(r116, q124);
            P float n118 = lmul(r92, p120);
            P float n117 = lmul(r92, p117);
            P float n92 = lmul(r92, p113);
            m112 = lmul(m112, Cy);
            P float x113 = lmul(n118, n105);
            P float x114 = lmul(n117, n108);
            P float x119 = lmul(n111, n92);
            P float x120 = lmul(n92, n107);
            P float x122 = lmul(n110, n118);
            x113 = mad(n92, n108, -x113);
            x114 = mad(n118, n107, -x114);
            P float x118 = mad(n109, n118, -x119);
            x120 = mad(n117, n105, -x120);
            P float x119b = mad(n111, n117, -x122);
            P float l121b = lmul(x113, x113);
            P float x117 = lmul(n109, n117);
            P float l122 = lmul(x118, x118);
            P float n91 = lmul(r115b, p91);
            m112 = mad(Cx, m106, m112);
            l121b = mad(x114, x114, l121b);
            P float x92 = mad(n110, n92, -x117);
            l122 = mad(x119b, x119b, l122);
            P float n90 = lmul(r115b, p90);
            P float n93 = lmul(r115b, p93);
            P float x115 = lmul(n91, n109);
            m112 = mad(Cz, m116, m112);
            l121b = mad(x120, x120, l121b);
            l122 = mad(x92, x92, l122);
            P float x116 = lmul(n93, n111);
            P float x111 = mad(n90, n111, -x115);
            P float x117b = lmul(n90, n108);
            P float r106 = rsqrt(l121b);
            c103 = sat(mad(c103, h_lo(r1c), h_hi(r1c)));
            x116 = mad(n91, n110, -x116);
            P float l121c = lmul(x111, x111);
            P float x110 = lmul(n90, n110);
            P float r115c = rsqrt(l122);
            P float x122b = lmul(n91, n107);
            P float x91 = mad(n91, n105, -x117b);
            l121c = mad(x116, x116, l121c);
            P float x109 = mad(n93, n109, -x110);
            x113 = lmul(r106, x113);
            P float x108 = mad(n93, n108, -x122b);
            P float x93 = lmul(n93, n105);
            P float l105 = lmul(x91, x91);
            l121c = mad(x109, x109, l121c);
            P float y110 = lmul(r115c, x118);
            x114 = lmul(r106, x114);
            P float x90 = mad(n90, n107, -x93);
            l105 = mad(x108, x108, l105);
            P float r107 = rsqrt(l121c);
            P float y117 = lmul(r115c, x119b);
            P float d93 = lmul(x113, y110);
            P float y106 = lmul(r106, x120);
            l105 = mad(x90, x90, l105);
            P float y92 = lmul(r115c, x92);
            P float t102m = -2.0f * c103;                         // v_mac_f32: unfused
            t102 = t102m + t102;
            d93 = mad(x114, y117, d93);
            P float u101 = f101 * c103;                           // v_mul_f32
            P float r105 = rsqrt(l105);
            P float y111 = lmul(r107, x111);
            P float y116 = lmul(r107, x116);
            d93 = mad(y106, y92, d93);
            P float y107 = lmul(r107, x109);
            P float rr104 = sat(mad(d2, h3c, w38));
            y110 = lmul(y110, y111);
            m112 = sc_ ? -m112 : m112;
            P float pa = mad(asfloat(0xbb8edf71u), abs(d93), asfloat(0x3c9f7a3du));
            P float sa = 1.0f - abs(d93);
            P float y91 = lmul(r105, x91);
            y110 = mad(y117, y116, y110);
            P float y108 = lmul(r105, x108);
            pa = mad(pa, abs(d93), asfloat(0xbd38da84u));
            P float y90 = lmul(r105, x90);
            y111 = lmul(y111, y91);
            y110 = mad(y92, y107, y110);
            y91 = lmul(y91, x113);
            pa = mad(pa, abs(d93), asfloat(0x3db42b3cu));
            P float q92 = sqrt(sa);
            y111 = mad(y116, y108, y111);
            P float pb = mad(asfloat(0xbb8edf71u), abs(y110), asfloat(0x3c9f7a3du));
            y91 = mad(y108, x114, y91);
            pa = mad(pa, abs(d93), asfloat(0xbe5bae85u));
            P float s98 = lmul(rr104, str);
            y111 = mad(y107, y90, y111);
            pb = mad(pb, abs(y110), asfloat(0xbd38da84u));
            y91 = mad(y90, y106, y91);
            pa = mad(pa, abs(d93), asfloat(0x3fc90fdbu));
            bool n93_ = -0.0f > d93;
            P float pc_ = mad(asfloat(0xbb8edf71u), abs(y111), asfloat(0x3c9f7a3du));
            pb = mad(pb, abs(y110), asfloat(0x3db42b3cu));
            P float pd = mad(asfloat(0xbb8edf71u), abs(y91), asfloat(0x3c9f7a3du));
            P float aa = lmul(pa, q92);
            P float ab = mad(-pa, q92, asfloat(0x40490fdbu));
            pc_ = mad(pc_, abs(y111), asfloat(0xbd38da84u));
            P float sb = 1.0f - abs(y110);
            pb = mad(pb, abs(y110), asfloat(0xbe5bae85u));
            P float sc = 1.0f - abs(y111);
            pd = mad(pd, abs(y91), asfloat(0xbd38da84u));
            pc_ = mad(pc_, abs(y111), asfloat(0x3db42b3cu));
            sb = sqrt(sb);
            pb = mad(pb, abs(y110), asfloat(0x3fc90fdbu));
            P float sd = 1.0f - abs(y91);
            pd = mad(pd, abs(y91), asfloat(0x3db42b3cu));
            pc_ = mad(pc_, abs(y111), asfloat(0xbe5bae85u));
            sc = sqrt(sc);
            P float ang0 = n93_ ? aa : ab;
            bool n110_ = -0.0f > y110;
            pd = mad(pd, abs(y91), asfloat(0xbe5bae85u));
            P float pc2 = mad(pc_, abs(y111), asfloat(0x3fc90fdbu));
            P float ba = lmul(pb, sb);
            P float bb = mad(-pb, sb, asfloat(0x40490fdbu));
            sd = sqrt(sd);
            m112 = sat(mad(m112, h_lo(r28), h_hi(r28)));
            pd = mad(pd, abs(y91), asfloat(0x3fc90fdbu));
            P float ca = lmul(pc2, sc);
            P float ang1 = n110_ ? ba : bb;
            ang0 = asfloat(0xc0c90fdbu) + ang0;
            P float cb = mad(-pc2, sc, asfloat(0x40490fdbu));
            bool n111_ = -0.0f > y111;
            P float t115 = mad(m112, -2.0f, 3.0f);
            u101 = u101 * m112;                                   // v_mul_f32
            P float sum = ang0 + ang1;
            P float t92 = lmul(s98, t102);
            P float ang2 = n111_ ? ca : cb;
            P float da = lmul(pd, sd);
            P float db = mad(-pd, sd, asfloat(0x40490fdbu));
            bool n91_ = -0.0f > y91;
            P float u98 = u101 * u101;                            // v_mul_f32
            sum = sum + ang2;
            t92 = lmul(t92, t115);
            P float ang3 = n91_ ? da : db;
            sum = sum + ang3;
            P float t91 = lmul(t92, u98);
            sum = fmax_c(0.0f, sum);
            t91 = lmul(w58, t91);
            att = lmul(t91, sum);                                 // the rectangle's solid angle, scaled
            if (gobo != 0u) {
                P float g91 = 1.0f - dB;
                P float g92 = mad(c100, h_hi(w50u), 0.0f);
                P float g93 = mad(n99, h_lo(w50u), 0.0f);
                g91 = rcp_c(g91) * 0.5f;                          // v_rcp_f32 div:2
                g92 = mad(g92, h_lo(w70), 0.0f);
                g93 = mad(g93, h_hi(w70), 0.0f);
                g92 = mad(g92, g91, 0.5f);
                g91 = mad(-g93, g91, 0.5f);
                Texture2D<float4> gt = ResourceDescriptorHeap[NonUniformResourceIndex(heap_index(gobo))];
                gc = gt.SampleLevel(samp_b, float2(g92, g91), 0.0f).xyz;
            }
            if (proj != 0u) {
                P float g91 = 1.0f - dB;
                P float g93 = lmul(-0.5f, dB);
                P float g92 = mad(h_hi(w50u), 1.0f, h_lo(w50u));
                P float g97 = mad(c100, h_lo(w74), 0.0f);
                g91 = rcp_c(g91);
                P float g98 = mad(n99, h_hi(w74), 0.0f);
                g92 = sat(lmul(g93, g92));
                P float pu = mad(g97, g91, g78x);
                P float pv = mad(-g98, g91, g78y);
                P float pl = lmul(g92, lod);
                Texture2D<float4> pt = ResourceDescriptorHeap[NonUniformResourceIndex(heap_index(proj))];
                pc = pt.SampleLevel(samp_c, float2(pu, pv), pl).xyz;
            }
        }
        Ln = float3(Lx, Ly, Lz);
    }
    // 0x4500-0x47f8: colour, the gobo's and the projection's weights, the transmittance to the light.
    Raw a240 = rA_240;
    uint w34 = raw_u(a200, base + 0x34u);
    uint w54u = raw_u(a200, base + 0x54u);
    uint w64 = raw_u(a200, base + 0x64u);
    P float pxm = -1.0f + pc.x;
    P float pym = -1.0f + pc.y;
    P float pzm = -1.0f + pc.z;
    P float kp = lmul(asfloat(0x3b808081u), float((w54u >> 9u) & 0xffu));
    P float3 pw = float3(mad(kp, pxm, 1.0f), mad(kp, pym, 1.0f), mad(kp, pzm, 1.0f));
    uint ci = (raw_u(a200, b16) & 0x1ffu) << 4u;                  // 0x4564, 0x4568
    float4 c4 = float4(raw_f(a240, ci), raw_f(a240, ci + 4u), raw_f(a240, ci + 8u), raw_f(a240, ci + 12u));
    P float3 col = float3(lmul(c4.x, c4.w), lmul(c4.y, c4.w), lmul(c4.z, c4.w));   // 0x4578-0x4588
    if (gobo != 0u) {
        uint tint = w40 & 0xffffffu;                              // 0x45a0
        if (tint != 0u) {
            P float o = 1.0f - gc.y;                              // 0x45b0
            P float tz = sat(mad(asfloat(0x3b808081u), float((tint >> 16u) & 0xffu), o));
            P float tx = sat(mad(asfloat(0x3b808081u), float(tint & 0xffu), o));
            P float ty = sat(mad(asfloat(0x3b808081u), float((tint >> 8u) & 0xffu), o));
            gc = float3(lmul(tx, gc.x), lmul(ty, gc.x), lmul(tz, gc.x));      // 0x45ec-0x45f4
        }
        P float gt = sat(mad(h_lo(w34), d2c, asfloat(w64)));      // 0x4600
        P float ogx = 1.0f - gc.x;
        P float ogy = 1.0f - gc.y;
        P float ogz = 1.0f - gc.z;
        gc = float3(mad(gt, ogx, gc.x), mad(gt, ogy, gc.y), mad(gt, ogz, gc.z));
        col = float3(lmul(gc.x, col.x), lmul(gc.y, col.y), lmul(gc.z, col.z));
    }
    bool b18 = ((raw_u(a200, b16 + 8u) >> 18u) & 1u) == 1u;       // 0x464c-0x4658
    bool wet = 0.0f < dep;                                        // 0x2e24 s14
    P float pl = dl;                                              // v116
    if (wet) {
        P float q = max(asfloat(0x38d1b717u), Lz);             // 0x4660
        q = rcp_c(q);
        q = lmul(q, dep);
        q = max(asfloat(0x3dcccccdu), q);
        pl = fmin_c(q, pl);                                       // 0x4678
    }
    P float trx = 1.0f, try_ = 1.0f, trz = 1.0f;                  // v117, v128, v129
    if (wet || b18) {
        P float a = lmul(ek.x, pl);
        P float b = lmul(ek.y, pl);
        P float c = lmul(ek.z, pl);
        trx = exp2(a);
        try_ = exp2(b);
        trz = exp2(c);
    }
    if (wet != b18) {
        P float sg = b18 ? -1.0f : 1.0f;                          // 0x46c0
        P float c = lmul(sg, Lz);
        c = fmax_c(0.0f, c);
        if (b18) {
            P float c2 = lmul(c, c);
            c = lmul(c2, c);
        } else {
            c = 1.0f - c;
            P float c2 = lmul(c, c);
            c2 = lmul(c2, c2);
            c = lmul(c2, c);
            c = mad(c, asfloat(0xbf7ae148u), asfloat(0x3f7ae148u));          // 0x4700
        }
        trx = lmul(c, trx);
        try_ = lmul(c, try_);
        trz = lmul(c, trz);
    }
    P float cv = lmul(-K.view.y, Ln.y);                           // 0x4724
    P float tcx = lmul(trx, col.x);
    P float tcy = lmul(try_, col.y);
    P float tcz = lmul(trz, col.z);
    cv = mad(-K.view.x, Ln.x, cv);
    P float kg = float((w34 >> 25u) & 0xffu);                     // 0x4738, 0x4744
    P float tpx = lmul(tcx, pw.x);
    P float tpy = lmul(tcy, pw.y);
    P float tpz = lmul(tcz, pw.z);
    P float cs = mad(-Ln.z, -K.view.z, -cv);                      // 0x4754
    P float k100 = lmul(asfloat(0x3c010204u), kg);
    P float fx = proj != 0u ? tpx : tcx;                          // 0x4764-0x4774
    P float fy = proj != 0u ? tpy : tcy;
    P float fz = proj != 0u ? tpz : tcz;
    if (0.0f < att) {                                             // 0x4788
        P float g = mad(phk, -k100, phk);
        P float m2 = lmul(-2.0f, cs);
        P float hy = lmul(fy, att);
        P float hz = lmul(fz, att);
        P float q = mad(g, g, 1.0f);
        q = mad(m2, g, q);
        P float og = mad(-g, g, 1.0f);
        q = log2(q);
        P float hx = lmul(fx, att);
        q = lmul(1.5f, q);
        q = exp2(q);
        q = rcp_c(q);
        og = lmul(og, q);
        P float ia = lmul(asfloat(0x3da2f983u), att);             // 0x47d4
        og = lmul(asfloat(0x3da2f983u), og);
        accI.x = mad(ia, fx, accI.x);                             // 0x47e4
        accI.y = mad(ia, fy, accI.y);
        accI.z = mad(ia, fz, accI.z);
        accP.x = mad(hx, og, accP.x);                             // 0x47f0
        accP.y = mad(hy, og, accP.y);
        accP.z = mad(hz, og, accP.z);
    }
}

// The froxel volumes' slice of a distance (0x630-0x658, 0x4c88-0x4ccc, 0x50cc-0x5114, 0x5568-0x55b0).
int slice_of(float t)
{
    Raw a180 = rA_180;
    float d240 = raw_f(a180, 0x240u), d250 = raw_f(a180, 0x250u), d254 = raw_f(a180, 0x254u);
    P float r = rcp_c(d240);
    P float k = lmul(asfloat(0x42880000u), d250);
    P float x = sat(lmul(t, r));
    x = mad(x, d254, 1.0f);
    x = log2(x);
    x = lmul(k, x);
    return int(x);
}

// The chosen lane's stores of the averages into slices lo..top of B+0x1e0 and B+0x200 (0x6b8-0x724,
// 0x4d18-0x4d6c, 0x5158-0x51b4, 0x55f8-0x5654): the loop stops at z == top, z >= top.
void store_slices(int lo, int top, float3 sumS, float3 sumT, float count, uint fx, uint fy)
{
    if (lo > top) return;
    P float r = rcp_c(count);
    P float3 aS = float3(lmul(sumS.x, r), lmul(sumS.y, r), lmul(sumS.z, r));
    P float3 aT = float3(lmul(sumT.x, r), lmul(sumT.y, r), lmul(sumT.z, r));
    RWTexture3D<float4> v1e0 = ResourceDescriptorHeap[sB_1e0];
    RWTexture3D<float4> v200 = ResourceDescriptorHeap[sB_200];
    int z = lo;
    for (;;) {
        v1e0[uint3(fx, fy, uint(z))] = float4(aS, 0.0f);
        v200[uint3(fx, fy, uint(z))] = float4(aT, 0.0f);
        if (z >= top) break;
        z++;
    }
}

// One copy of the program (0x1b4-0x570c for the first, 0x571c-0xab40 the second): every thread of the
// group calls it, `inc` says whether the thread is one of the copy's lanes.
void run_copy(bool inc, uint lx, uint ly)
{
    if (!group_any(inc)) return;                                  // s_cbranch_execz before each copy

    // 0x1c0-0x1d4, 0x3f8-0x410: LDS dword 1 keeps the least (f16 near distance, y, x) of the copy's lanes,
    // dword 0 the greatest (f16 far distance, y, x); both start from their identities (by_hash's values).
    if (lx == 0u && ly == 0u) { g_lds[0] = 0u; g_lds[1] = 0xffffffffu; }
    GroupMemoryBarrierWithGroupSync();
    uint key = (ly << 8u) | lx;                                   // 0x3bc
    if (inc) {
        InterlockedMin(g_lds[1], (f16_bits(K.z21) << 16u) | key); // 0x3f8
        InterlockedMax(g_lds[0], (f16_bits(K.dist) << 16u) | key);// 0x400
    }
    GroupMemoryBarrierWithGroupSync();
    uint kmax = g_lds[0], kmin = g_lds[1];                        // 0x40c
    // LDS is written again only by the next copy, after that copy's first meeting.
    bool go = inc && K.go;                                        // the lanes that march
    bool chosen = go && lx == (kmax & 0xffu) && ly == ((kmax >> 8u) & 0xffu);   // 0x448, 0x450, 0x480
    bool first = go && lx == (kmin & 0xffu) && ly == ((kmin >> 8u) & 0xffu);   // 0x458, 0x460, 0x484

    // 0x488-0x724: over the copy's lanes the sums of 0 and of 1 and the count; the least lane writes them
    // into the slices from 0 to its near distance's.
    {
        // The sum of 0 is 0 and the sum of 1 the count, exactly (64 lanes at most): one meeting, the count.
        float cnt = float(group_count(go));                      // 0x4dc-0x5a0 (f64 sum of 1.0)
        P float s0 = 0.0f;                                       // 0x488-0x4d0
        P float s1 = cnt;                                        // 0x5ac-0x5f8
        if (first) store_slices(0, min(slice_of(K.z21) + 1, 67), s0, s1, cnt, K.fx, K.fy);
    }

    // 0x1a70-0x1ac0: the detail shadow's tests, averaged over the quad (quad_perm [3,2,1,0], then [2,3,0,1],
    // fetching the lanes outside the branch too: their own value, here the hash word of a marching lane, 0 for others).
    P float ds = 1.0f;                                            // v73
    {
        uint own = (go && K.ds_in) ? asuint(lmul(K.ds_t7, K.ds_p7)) : (go ? K.ds_supply : 0u);
        uint d1 = QuadReadAcrossDiagonal(own);
        P float a = mad(K.ds_t7, K.ds_p7, asfloat(d1));           // 0x1a78
        uint after = (go && K.ds_in) ? asuint(a) : own;
        uint d2 = QuadReadAcrossY(after);
        P float q = a + asfloat(d2);                              // 0x1a88
        q = lmul(0.25f, q);                                       // 0x1aa0
        q = sat(mad(q, q, 1.0f));                                 // 0x1aac
        P float qm = -1.0f + q;                                   // 0x1abc
        if (go && K.ds_in) ds = mad(K.ds_ramp, qm, 1.0f);        // 0x1ac0
    }

    Cbv b2a0 = cB_2a0;
    Cbv b280 = cB_280;
    Raw a180 = rA_180;
    Raw a1e0 = rA_1e0;
    float3 cam = float3(cbv_f(b2a0, 0xc0u), cbv_f(b2a0, 0xc4u), cbv_f(b2a0, 0xc8u));

    P float3 T = 1.0f;                                            // v52, v56, v58
    P float3 S = 0.0f;                                            // v54, v61, v62
    P float3 F = 0.0f;                                            // v53, v55, v57
    P float D = K.z21;                                            // v21
    bool alive = go;                                             // s94
    bool exited = false;                                          // v95 == -1
    P float a0x = 0.0f, e1x = 0.0f;                               // v72, v71 of the lane's last pass

    for (uint i = 0u; i < 6u; i++) {                              // s64, 0x1e20-0x4d98; s65 > 5 ends it (0x4d94)
        P float a0 = 0.0f, a1 = 0.0f, e0 = 0.0f, seg = 0.0f;
        if (alive) {
            P float x0 = lmul(asfloat(0x3fd55556u), float(int(i)));
            P float x1 = lmul(asfloat(0x3fd55556u), float(int(i + 1u)));
            x0 = exp2(x0);
            x1 = exp2(x1);
            e0 = -1.0f + x0;                                      // 0x1e7c v83
            P float e1 = -1.0f + x1;                              // 0x1e80 v71
            a0 = lmul(asfloat(0x3e7851ebu), e0);                  // 0x1e84 (first lane 0x1e98: the same in every lane)
            a1 = lmul(asfloat(0x3e7851ebu), e1);                  // 0x1e8c v157
            seg = fmin_c(K.dlim, a1);                             // 0x1e94
            seg = i == 5u ? K.dlim : seg;                         // 0x1e9c
            seg = mad(asfloat(0xbe7851ebu), e0, seg);             // 0x1ea8 v84
            tt = mad(seg, K.dither, a0);                          // 0x1eb0 v83
            a0x = a0;
            e1x = e1;
            if (tt > K.dlim) { alive = false; exited = true; }    // 0x1eb8
            if (alive && T.x == 0.0f && T.y == 0.0f && T.z == 0.0f) { alive = false; exited = true; }   // 0x1ed4-0x1ef0
        }
        if (!group_any(alive)) break;                             // 0x1ec8, 0x1f00: both to 0x4da0

        // 0x1f0c-0x2ae0: the medium at the sample, the sun, the ambient.
        P float3 sc = 0.0f, ext = 0.0f;                           // v85..v87, v91, v88, v89
        P float3 sun = 0.0f;                                      // v96, v97, v98
        P float3 amb = 0.0f;                                      // v99, v100, v101
        P float wd = 0.0f;                                        // v108
        P float maxd = 0.0f;                                      // v109
        bool inr = false;
        uint lo = 0u, hi = 0u, c13 = 0u;
        accI = 0.0f; accP = 0.0f;
        if (alive) {
            P float pz = mad(tt, K.n.z, K.p0.z);                  // 0x1f0c v111
            P float px = mad(tt, K.n.x, K.p0.x);                  // 0x1f14 v113
            P float py = mad(tt, K.n.y, K.p0.y);                  // 0x1f1c v112
            rp = float3(px, py, pz);
            P float v93 = K.surf - pz;                            // 0x1f2c
            dep = fmax_c(0.0f, v93);                              // 0x1f30 v90
            P float fog = 1.0f;
            if (K.fog) {
                fog = lmul(K.fog_a, dep);                         // 0x1f38
                fog = min(1.0f, fog);
                fog = mad(fog, K.fog_b, 1.0f);
            }
            P float ox = px - K.b170.x;                           // 0x1f48
            P float oy = py - K.b170.y;                           // 0x1f4c
            P float k65 = lmul(K.s72, fog);                       // 0x1f50 v89
            P float dm = sat(1.0f - dep);                         // 0x1f54 v92
            P float qx = lmul(K.b170.z, ox);                      // 0x1f60 v94
            P float qy = lmul(K.b170.z, oy);                      // 0x1f64 v95
            sc = float3(lmul(k65, K.sa.x), lmul(k65, K.sa.y), lmul(k65, K.sa.z));   // 0x1f68-0x1f70
            P float m88 = mad(qx, 2.0f, -1.0f);
            P float m96 = mad(qy, 2.0f, -1.0f);
            ext.x = lmul(k65, K.ea.x);                            // 0x1f84 v91
            dm = lmul(dm, K.mskv);                                // 0x1f88
            P float e97 = 1.0f - abs(m88);
            P float e98 = 1.0f - abs(m96);
            ext.y = lmul(k65, K.ea.y);                            // 0x1fa0 v88
            ext.z = lmul(k65, K.ea.z);                            // 0x1fa4 v89
            e97 = sat(fmin_c(e97, e98) * 4.0f);                   // 0x1fa8
            P float v96 = 0.0f, v98 = 0.0f;
            if (0.0f < e97) {
                Texture2D<float4> t140 = ResourceDescriptorHeap[sB_140];
                P float k98 = lmul(asfloat(0x404c0000u), e97);    // 0x1fe0
                float2 mm = t140.SampleLevel(samp_d, float2(qx, qy), 0.0f).xy;   // 0x1fec
                v96 = lmul(mm.x, e97);
                v98 = lmul(k98, mm.y);
            }
            P float r94 = rcp_c(v98);                             // 0x200c
            P float d95 = dep - v98;                              // 0x2010
            P float ey_ = K.eb.y - ext.y;                         // 0x2014
            P float ez_ = K.eb.z - ext.z;                         // 0x2018
            r94 = lmul(d95, r94);                                 // 0x2030
            P float by = K.sb.y - sc.y;                           // 0x2034
            r94 = sat(lmul(1.5f, r94));                           // 0x203c
            v96 = mad(-r94, v96, v96);                            // 0x2048
            P float bx = K.sb.x - sc.x;                           // 0x2050
            dm = v96 + dm;                                        // 0x2054
            P float bz = K.sb.z - sc.z;                           // 0x2058
            P float bl = sat(lmul(dm, K.sck));                    // 0x205c v92
            sc.z = mad(bl, bz, sc.z);
            sc.x = mad(bl, bx, sc.x);
            sc.y = mad(bl, by, sc.y);
            P float ex_ = K.eb.x - ext.x;                         // 0x2070
            ext.y = mad(bl, ey_, ext.y);
            ext.z = mad(bl, ez_, ext.z);
            P float mx3 = fmax_c(fmax_c(sc.x, sc.y), sc.z);       // 0x207c v94
            ext.x = mad(bl, ex_, ext.x);
            P float h = sat(lmul(K.s48, mx3));                    // 0x2088
            h = lmul(h, h);
            P float phx = mad(h, K.ph_da, K.ph_a);                // v98
            P float phy = mad(h, K.ph_db, K.ph_b);                // v97
            P float phz = mad(h, K.ph_dc, K.ph_c);                // v96
            phk = mad(K.g750, -h, K.g750);                        // 0x20ac v92

            // 0x20b4-0x26a4: the sun's shadow.
            P float sh = 0.0f;                                    // v99
            if (K.f3c) {
                P float tx = trunc(lmul(asfloat(0x3d000000u), px));
                P float ty = trunc(lmul(asfloat(0x3d000000u), py));
                float4 cd0 = float4(cbv_f(b2a0, 0xd0u), cbv_f(b2a0, 0xd4u), cbv_f(b2a0, 0xd8u), cbv_f(b2a0, 0xdcu));
                uint cdc = asuint(cd0.w);
                P float lox = float(int(cdc << 16u) >> 16);       // 0x210c
                P float loy = float(int(cdc) >> 16);              // 0x211c
                P float sx = px - cd0.x;                          // 0x2114 v99
                P float sy = py - cd0.y;                          // 0x2124 v100
                sx = mad(asfloat(0xc2000000u), tx, sx);
                tx = tx - lox;
                sy = mad(asfloat(0xc2000000u), ty, sy);
                sx = mad(asfloat(0x42000000u), tx, sx);
                ty = ty - loy;
                P float sz = pz - cd0.z;                          // 0x2154 v101
                float4 m210 = float4(cbv_f(b280, 0x210u), cbv_f(b280, 0x214u), cbv_f(b280, 0x218u), cbv_f(b280, 0x21cu));
                float4 m220 = float4(cbv_f(b280, 0x220u), cbv_f(b280, 0x224u), cbv_f(b280, 0x228u), cbv_f(b280, 0x22cu));
                P float cu = lmul(m210.x, sx);
                sy = mad(asfloat(0x42000000u), ty, sy);
                P float cv = lmul(m220.x, sx);
                P float cw = lmul(K.a230.x, sx);
                cu = mad(m210.y, sy, cu);
                cv = mad(m220.y, sy, cv);
                cw = mad(K.a230.y, sy, cw);
                cu = mad(m210.z, sz, cu);
                cv = mad(m220.z, sz, cv);
                cw = mad(K.a230.z, sz, cw);
                cu = m210.w + cu;                                 // 0x21a8 v106
                cv = m220.w + cv;                                 // v95
                cw = K.a230.w + cw;                               // v107
                P float ux = mad(cu, 2.0f, -1.0f);
                P float uy = mad(cv, 2.0f, -1.0f);
                float3 cs3 = 0.0f;                                // v103..v105
                P float cf = 1.0f;                                // v102
                if (abs(ux) <= 1.0f && abs(uy) <= 1.0f) {
                    Texture2D<float4> t680 = ResourceDescriptorHeap[sA_680];
                    cs3 = t680.SampleLevel(samp_b, float2(cu, cv), 1.0f).xyz;    // 0x2220
                    cf = fmax_c(abs(ux), abs(uy));
                    cf = cf + asfloat(0xbf666666u);
                    cf = sat(lmul(10.0f, cf));
                }
                P float cl = mad(cs3.y, cw, -cs3.x);              // 0x2258
                cl = fmax_c(0.0f, cl);
                cl = fmin_c(cs3.z, cl);
                cl = lmul(asfloat(0xbfb8aa3bu), cl);
                cl = exp2(cl);
                float a244 = raw_f(a180, 0x244u), a248 = raw_f(a180, 0x248u);
                cl = sat(cl + a248);                              // 0x22a8
                P float d108 = a244 - cl;
                float4 m00 = float4(cbv_f(b280, 0x0u), cbv_f(b280, 0x4u), cbv_f(b280, 0x8u), 0.0f);
                float4 m10 = float4(cbv_f(b280, 0x10u), cbv_f(b280, 0x14u), cbv_f(b280, 0x18u), 0.0f);
                P float qx3 = lmul(m00.x, sx);
                P float qy3 = lmul(m00.y, sx);
                P float qz3 = lmul(m00.z, sx);
                qx3 = mad(m10.x, sy, qx3);
                qy3 = mad(m10.y, sy, qy3);
                qz3 = mad(m10.z, sy, qz3);
                qx3 = mad(K.a20.x, sz, qx3);
                qy3 = mad(K.a20.y, sz, qy3);
                cl = mad(d108, cf, cl);                           // 0x2310
                qz3 = mad(K.a20.z, sz, qz3);
                bool depthc = K.fc8 && K.f1c4;                    // first lane 0x2320: made from scalars
                bool fade_on = K.fc8 ? K.f88 : true;              // first lane 0x232c
                P float cx[4], cy[4], cz[4], cr[4];
                [unroll] for (uint c = 0u; c < 4u; c++) {
                    uint o = c << 4u;
                    float3 scl = float3(cbv_f(b280, 0x90u + o), cbv_f(b280, 0x94u + o), cbv_f(b280, 0x98u + o));
                    float3 off = float3(cbv_f(b280, 0xd0u + o), cbv_f(b280, 0xd4u + o), cbv_f(b280, 0xd8u + o));
                    cx[c] = mad(scl.x, qx3, off.x);
                    cy[c] = mad(scl.y, qy3, off.y);
                    cz[c] = mad(scl.z, qz3, off.z);
                    cr[c] = fmax_c(abs(cx[c]), abs(cy[c]));
                    if (depthc) {
                        P float e = -0.5f + cz[c];
                        e = abs(e) + asfloat(0xbecccccdu);
                        e = fmax_c(0.0f, e);
                        e = lmul(asfloat(0x40a00001u), e);
                        cr[c] = fmax_c(e, cr[c]);
                    }
                }
                uint bits = 8u;                                   // 0x2378
                if (K.s75 > cr[0]) bits = raw_u(a1e0, 0x52cu) == 0x3f800000u ? 9u : 8u;
                bits = K.s75 > cr[1] ? (bits | 2u) : bits;
                bits = K.s75 > cr[2] ? (bits | 4u) : bits;
                int ci = int(firstbitlow(bits));                  // 0x2518
                bool c1 = ci == 1, c2 = ci == 2, c3 = ci == 3;
                P float yy = c1 ? cy[1] : cy[0];
                P float xx = c1 ? cx[1] : cx[0];
                P float fc = float(ci);
                P float zz = c1 ? cz[1] : cz[0];
                yy = c2 ? cy[2] : yy;
                xx = c2 ? cx[2] : xx;
                P float fc5 = 0.5f + fc;
                zz = c2 ? cz[2] : zz;
                yy = c3 ? cy[3] : yy;
                xx = c3 ? cx[3] : xx;
                zz = c3 ? cz[3] : zz;
                yy = fc5 + yy;
                xx = 0.5f + xx;
                P float vv = lmul(0.25f, yy);
                P float fade = 0.0f;                              // v107
                if (fade_on) {
                    bool sel = !K.fc8 ? K.casc3 : K.f3c3;         // 0x25a8-0x25ec
                    P float m = fmin_c(fmin_c(cr[0], cr[1]), cr[2]);   // 0x25ac v_min3
                    m = min(1.0f, m);
                    P float m3 = fmin_c(m, cr[3]);
                    m = sel ? m : m3;
                    m = sat(mad(m, asfloat(0x41855556u), asfloat(0xc0e00000u)));
                    fade = lmul(m, m);
                }
                P float shv = 1.0f;                               // v99
                if (1.0f > fade) {
                    P float f01 = lmul(asfloat(0x3dcccccdu), fc);
                    P float w93 = fmax_c(0.0f, v93);
                    P float f005 = lmul(asfloat(0x3d4ccccdu), fc);
                    P float bias = w93 < f01 ? f005 : 0.0f;
                    float bw = cbv_f(b280, (((uint(ci) + 9u) * 16u) + 8u) & 0xfffffffcu);   // 0x265c idxen, offset 8
                    zz = mad(-bias, bw, zz);
                    Texture2D<float4> ta0 = ResourceDescriptorHeap[sB_a0];
                    shv = ta0.SampleCmpLevelZero(samp_f, float2(xx, vv), zz);        // 0x2680
                }
                P float om = K.lim - shv;                         // 0x2698
                shv = mad(om, fade, shv);                         // 0x269c
                P float c93 = lmul(cl, ds);                       // 0x26a0
                sh = lmul(c93, shv);                              // 0x26a4
            }

            // 0x26a8-0x2890: the caustics.
            P float plen0 = sqrt(K.pl2);                          // 0x26a8
            P float sz4 = max(asfloat(0x38d1b717u), K.sun_dir.z);
            P float3 cau = 1.0f;                                  // v101, v102, v103
            P float v84c = sat(lmul(K.s49, mx3));                 // 0x26bc v94
            P float dt = plen0 + tt;                              // 0x26cc v95
            sz4 = rcp_c(sz4);
            P float fd = dt + asfloat(0xc1c80000u);
            fd = sat(lmul(asfloat(0x3d23d70au), fd));
            P float plen = lmul(dep, sz4);                        // 0x26e8 v100
            fd = fmax_c(fd, v84c);                                // 0x26ec v93
            if (1.0f > fd) {
                P float ox2 = lmul(K.sun_dir.x, plen);            // v104
                P float oy2 = lmul(K.sun_dir.y, plen);            // v105
                P float kk = lmul(K.c760z, plen);
                if (K.f778) {
                    P float q = lmul(K.s60, plen);
                    q = max(asfloat(0x38d1b717u), q);
                    q = rcp_c(q);
                    kk = q + kk;
                }
                P float km = -1.0f + kk;
                P float c106 = lmul(K.wave_k, km);
                P float c107 = mad(K.wave_k, km, 1.0f);
                if (0.0f < c107) {
                    P float lv = lmul(K.s73, dt);                 // 0x2768
                    P float l2 = mad(asfloat(0x43fa0000u), v84c, 1.0f);
                    P float cy2 = py + K.s86;
                    P float cx2 = px + K.s86;
                    int li = int(lv);
                    l2 = lmul(l2, plen);
                    cy2 = cy2 + oy2;
                    cx2 = cx2 + ox2;
                    li = li + 1;
                    l2 = mad(l2, K.c760w, 1.0f);
                    P float u104 = mad(K.c760y, cy2, K.j68);
                    P float u105 = mad(K.c760y, cx2, K.j67);
                    P float flv = float(li);
                    l2 = log2(l2);
                    P float u102 = mad(K.c760y, cx2, K.j69);
                    P float u101 = mad(K.c760y, cy2, K.j70);
                    flv = log2(flv);
                    flv = fmax_c(flv, l2);
                    Texture2D<float4> t8e0 = ResourceDescriptorHeap[sA_8e0];
                    float3 ca = t8e0.SampleLevel(samp_e, float2(u102, u101), flv).xyz;   // 0x27f0
                    float3 cb = t8e0.SampleLevel(samp_e, float2(u105, u104), flv).xyz;   // 0x27fc
                    P float w104 = sat(mad(K.wave_k, c106, 1.0f));
                    P float dxa = ca.x - cb.x;
                    P float dya = ca.y - cb.y;
                    P float dza = ca.z - cb.z;
                    P float qx2 = mad(dxa, K.s46, cb.x);
                    P float qy2 = mad(dya, K.s46, cb.y);
                    P float qz2 = mad(dza, K.s46, cb.z);
                    P float n82 = mad(-K.s59, qx2, 1.0f);
                    P float m75 = lmul(K.s59, qx2);
                    P float n69 = mad(-K.s59, qy2, 1.0f);
                    P float m78 = lmul(K.s59, qy2);
                    P float n70 = mad(-K.s59, qz2, 1.0f);
                    P float m79 = lmul(K.s59, qz2);
                    m75 = mad(n82, w104, m75);
                    n82 = mad(-n82, w104, n82);
                    m78 = mad(n69, w104, m78);
                    n69 = mad(-n69, w104, n69);
                    m79 = mad(n70, w104, m79);
                    n70 = mad(-n70, w104, n70);
                    m75 = mad(n82, fd, m75);
                    m78 = mad(n69, fd, m78);
                    m79 = mad(n70, fd, m79);
                    cau = float3(m75, m78, m79);
                }
            }

            // 0x2894-0x2944: the sun's in-scatter.
            ek = float3(lmul(asfloat(0xbfb8aa3bu), ext.x), lmul(asfloat(0xbfb8aa3bu), ext.y), lmul(asfloat(0xbfb8aa3bu), ext.z));
            wd = tt + K.d37;                                      // 0x28ac v108
            P float pr = lmul(K.sun_r, phx);
            P float a104 = lmul(ek.x, plen);
            P float a105 = lmul(ek.y, plen);
            P float a100 = lmul(ek.z, plen);
            P float f106 = sat(lmul(asfloat(0x3b800000u), wd));   // 0x28d0
            P float pg = lmul(K.sun_g, phy);
            pr = lmul(pr, sh);
            P float x107 = exp2(a100);
            pg = lmul(pg, sh);
            P float pb = lmul(K.sun_b, phz);
            pr = lmul(pr, cau.x);
            P float x104 = exp2(a104);
            pg = lmul(pg, cau.y);
            pb = lmul(pb, sh);
            P float s99 = sat((f106 + -0.5f) * 2.0f);             // 0x2910 clamp mul:2
            P float x105 = exp2(a105);
            P float pb2 = lmul(pb, cau.z);
            P float s102 = mad(s99, -2.0f, 3.0f);
            s99 = lmul(s99, s99);
            sun.x = lmul(pr, x104);
            sun.z = lmul(pb2, x107);
            P float sm = lmul(s99, s102);                         // 0x293c v99
            sun.y = lmul(pg, x105);

            // 0x2948-0x2ae0: the ambient.
            P float ar = 0.0f, ag = 0.0f, ab = 0.0f;              // v100, v102, v101
            if (1.0f > sm) {
                Raw a120 = rA_120;
                P float om = 1.0f - sm;
                float a400 = raw_f(a180, 0x400u), a404 = raw_f(a180, 0x404u);
                float a120_0 = raw_f(a120, 0x0u);
                P float w = mad(a404, wd, 1.0f);
                w = log2(w);
                w = lmul(a400, w);
                w = fmax_c(0.0f, w);
                Texture3D<float4> t800 = ResourceDescriptorHeap[sA_800];
                float3 s3 = t800.SampleLevel(samp_b, float3(K.u, K.v, w), 0.0f).xyz;  // 0x29b0
                P float r = lmul(asfloat(0x3f62dfcfu), s3.x);
                P float g = lmul(asfloat(0x3f62dfcfu), s3.y);
                P float b = lmul(asfloat(0x3f62dfcfu), s3.z);
                r = fmax_c(0.0f, r);
                g = fmax_c(0.0f, g);
                b = fmax_c(0.0f, b);
                r = lmul(r, om);
                g = lmul(g, om);
                b = lmul(b, om);
                ar = lmul(a120_0, r);
                ag = lmul(a120_0, g);
                ab = lmul(a120_0, b);
            }
            if (K.below && 0.0f < sm) {
                Raw a120 = rA_120;
                P float e = lmul(asfloat(0xbfb8aa3bu), dep);
                P float ws = lmul(asfloat(0x3f62dfcfu), sm);
                P float eb = lmul(e, ext.z);
                P float eg = lmul(e, ext.y);
                P float er = lmul(e, ext.x);
                eb = exp2(eb);
                er = exp2(er);
                float4 a7cc = float4(raw_f(a180, 0x7ccu), raw_f(a180, 0x7d0u), raw_f(a180, 0x7d4u), 0.0f);
                float a120_8 = raw_f(a120, 0x8u);
                eg = exp2(eg);
                P float tu = mad(a7cc.z, K.posx, a7cc.x);         // 0x2a88
                P float tv = mad(a7cc.z, K.posy, a7cc.y);         // 0x2a90
                Texture2DArray<float4> t4e0 = ResourceDescriptorHeap[sA_4e0];
                float3 s3 = t4e0.SampleLevel(samp_b, float3(tu, tv, 0.0f), 0.0f).xyz;   // 0x2aac
                P float sb_ = lmul(ws, s3.z);
                P float sg = lmul(ws, s3.y);
                P float sr = lmul(ws, s3.x);
                sg = lmul(a120_8, sg);
                sr = lmul(a120_8, sr);
                sb_ = lmul(a120_8, sb_);
                ag = mad(sg, eg, ag);
                ar = mad(sr, er, ar);
                ab = mad(sb_, eb, ab);
            }

            // 0x2ae4-0x2d00: the cluster of the sample, for samples within the clusters' range.
            Buffer<float4> tc0 = ResourceDescriptorHeap[sA_c0];
            P float ib = lmul(asfloat(0x3ea2f983u), ab);
            P float ir = lmul(asfloat(0x3ea2f983u), ar);
            P float ig = lmul(asfloat(0x3ea2f983u), ag);
            amb = float3(lmul(K.amb, ir), lmul(K.amb, ig), lmul(K.amb, ib));   // 0x2b18-0x2b58
            maxd = h_lo(asuint(tc0.Load(1024).x) & 0xffffu);   // 0x2b38, 0x2b60
            inr = wd <= maxd;                                     // 0x2b68
            if (inr) {
                Raw b40 = rB_40;
                P float f = rcp_c(maxd);
                f = sat(lmul(wd, f));
                f = lmul(asfloat(0x44800000u), f);
                uint kf = min(uint(f), 0x3ffu);
                float2 lh = tc0.Load(int(kf)).xy;   // 0x2bd4
                lo = asuint(lh.x);
                hi = asuint(lh.y);
                uint d518 = raw_u(a1e0, 0x518u), d514 = raw_u(a1e0, 0x514u), d510 = raw_u(a1e0, 0x510u);
                float b44 = raw_f(b40, 0x44u), b48 = raw_f(b40, 0x48u), b34 = raw_f(b40, 0x34u);
                uint qy = udiv_c(uint(lmul(b48, K.v)), d518);    // 0x2bfc-0x2c60
                uint qx = udiv_c(uint(lmul(b44, K.u)), d518);    // 0x2c64-0x2ca8
                uint y105 = d514 * qy;                            // 0x2c6c
                Texture2D<float4> t5a0 = ResourceDescriptorHeap[sA_5a0];
                float zf = t5a0.Load(int3(qx, qy, 0)).y;          // 0x2cb0
                uint x106 = (d514 * qx) * d510;                   // 0x2cbc, 0x2cc4
                P float zr = med3(zf, b34, maxd);
                zr = rcp_c(zr);
                zr = sat(lmul(wd, zr));
                zr = lmul(float(d514), zr);
                uint zi = min(uint(zr), d514 - 1u);               // 0x2cec
                uint cidx = y105 + zi + x106;                     // 0x2cf0
                c13 = cidx * 13u;                                 // 0x2cf8, 0x2d00
            }
        }

        // 0x2d08-0x2db0: the least first light and the greatest last light of the samples in range.
        uint2 mm = group_min_max(inr, lo, hi);
        uint mn = mm.x, mx = mm.y;
        uint minw = mn >> 5u, maxw = mx >> 5u;                    // 0x2dbc, 0x2dc4
        uint w0 = 0u;
        bool lw = false;
        if (inr) {
            Buffer<float4> t2c0 = ResourceDescriptorHeap[sA_2c0];
            w0 = asuint(t2c0.Load(int(min(c13, MAX_ELEMENT))).x);     // 0x2dec
            lw = minw <= maxw && w0 != 0u;                        // 0x2dd0-0x2e00
        }
        if (lw) rp = rp + cam;                                    // 0x2e8c-0x2e94: the camera added back
        // The console walks the bits of the OR over the wave of the lanes' words (0x2ee4-0x2f34) and a lane
        // takes those in its own word, lowest first; here each lane walks its own word's bits of the same
        // mask, lowest first: the same lights in the same order. The skip over the wave (0x2e04) is then
        // the lane's own test: nothing else between it and its target passes data between lanes.
        if (lw) {
            uint s74 = (1u - mn) + mx;                            // 0x2e30, 0x2e58
            uint w = minw;
            for (;;) {                                            // the words, 0x2ea0-0x4814
                uint my = 0u;
                if ((w0 & (1u << (w & 31u))) != 0u) {
                    Buffer<float4> t2c0 = ResourceDescriptorHeap[sA_2c0];
                    my = asuint(t2c0.Load(int(min(w + c13 + 1u, MAX_ELEMENT))).x);   // 0x2ed8
                }
                uint s79 = w << 5u;
                int lo5 = clamp(int(mn - s79), 0, 31);            // 0x2f48 v_med3_i32
                int n = min(int(s74), 32 - lo5);
                uint mask = n != 32 ? (((1u << (uint(n) & 31u)) - 1u) << (uint(lo5) & 31u)) : 0xffffffffu;   // 0x2f58-0x2f64
                uint bits = mask & my;
                while (bits != 0u) {                              // the bits, 0x2f88-0x480c
                    uint b = firstbitlow(bits);
                    light_one(b + s79);
                    bits ^= 1u << b;
                }
                if (w == maxw) break;                             // 0x4810
                w++;
            }
        }

        // 0x48ac-0x4994: the step.
        P float3 Sn = 0.0f, Tn = 0.0f, Fn = 0.0f;
        P float Dn = 0.0f;
        if (alive) {
            P float k84 = lmul(asfloat(0xbfb8aa3bu), seg);
            P float lx_ = amb.x + sun.x;
            P float ly_ = amb.y + sun.y;
            P float lz_ = amb.z + sun.z;
            P float tw = tt - D;                                  // 0x48c0
            P float x94 = lmul(k84, ext.x);
            P float x95 = lmul(k84, ext.y);
            P float x84 = lmul(k84, ext.z);
            lx_ = lx_ + accP.x;
            ly_ = ly_ + accP.y;
            x94 = exp2(x94);
            lz_ = lz_ + accP.z;
            P float m91 = max(asfloat(0x358637bdu), ext.x);
            P float m88 = max(asfloat(0x358637bdu), ext.y);
            P float m89 = max(asfloat(0x358637bdu), ext.z);
            x84 = exp2(x84);
            ly_ = lmul(sc.y, ly_);
            lz_ = lmul(sc.z, lz_);
            lx_ = lmul(sc.x, lx_);
            x95 = exp2(x95);
            P float o92 = 1.0f - x94;
            Fn.x = i == 0u ? accI.x : F.x;                        // 0x4918
            P float r93 = rcp_c(m91);
            lx_ = lmul(lx_, o92);
            P float o97 = 1.0f - x84;
            Tn.x = lmul(x94, T.x);
            Fn.y = i == 0u ? accI.y : F.y;                        // 0x4930
            P float o96 = 1.0f - x95;
            P float r88 = rcp_c(m88);
            lz_ = lmul(lz_, o97);
            ly_ = lmul(ly_, o96);
            P float r89 = rcp_c(m89);
            lx_ = lmul(lx_, r93);
            P float t2 = lmul(Tn.x, Tn.x);
            Fn.z = i == 0u ? accI.z : F.z;                        // 0x4954
            ly_ = lmul(ly_, r88);
            Tn.z = lmul(x84, T.z);
            lz_ = lmul(lz_, r89);
            Sn.x = mad(lx_, T.x, S.x);
            P float t4 = lmul(t2, t2);
            Sn.y = mad(ly_, T.y, S.y);
            Tn.y = lmul(x95, T.y);
            Sn.z = mad(lz_, T.z, S.z);
            Dn = mad(t4, tw, D);                                  // 0x4988
        }

        // 0x4990-0x4c5c: the sums over the samples that took the step; 0x4c60-0x4d6c: the chosen lane's slices.
        Sums sa = group_sums(alive, Sn, Tn);
        if (alive && chosen) store_slices(slice_of(a0), min(slice_of(a1) + 1, 67), sa.s, sa.t, sa.n, K.fx, K.fy);
        if (alive) { S = Sn; T = Tn; F = Fn; D = Dn; }
    }

    // 0x4db4-0x51b4: the samples that left the march: their sums, and the chosen lane's slices from its last pass.
    // No skip over the wave (0x4dbc): with no lane that left, the block stores nothing.
    {
        Sums se = group_sums(exited, S, T);
        if (exited && chosen) store_slices(slice_of(a0x), min(slice_of(lmul(asfloat(0x3e7851ebu), e1x)) + 1, 67), se.s, se.t, se.n, K.fx, K.fy);
    }

    // 0x51ec-0x5654: what lies past the march, over all the copy's lanes, and the chosen lane's slices from its
    // far distance to the one B+0x180 holds for its 8 x 8 tile.
    Raw a120 = rA_120;
    float a120_0 = raw_f(a120, 0x0u), a120_4 = raw_f(a120, 0x4u);
    if (go) {
        Texture2D<float4> t120 = ResourceDescriptorHeap[sB_120];
        float3 far = t120.SampleLevel(samp_c, float2(K.u, K.v), 0.0f).xyz;    // 0x5210
        S.x = mad(a120_0, far.x, S.x);
        S.y = mad(a120_0, far.y, S.y);
        S.z = mad(a120_0, far.z, S.z);
    }
    {
        Sums sg = group_sums(go, S, T);
        if (chosen) {
            Texture2D<float4> t180 = ResourceDescriptorHeap[sB_180];
            float tile = t180.Load(int3(K.px >> 3u, K.py >> 3u, 0)).x;     // 0x5538
            store_slices(slice_of(K.dist), min(slice_of(tile) + 1, 67), sg.s, sg.t, sg.n, K.fx, K.fy);
        }
    }

    // 0x565c-0x5708: the outputs.
    if (inc) {
        RWTexture2D<float4> o260 = ResourceDescriptorHeap[sB_260];
        RWTexture2D<float4> o240 = ResourceDescriptorHeap[sB_240];
        RWTexture2D<float4> o1c0 = ResourceDescriptorHeap[sB_1c0];
        RWTexture2D<float4> o220 = ResourceDescriptorHeap[sB_220];
        bool none = 0.0f == fmax_c(K.o19, K.o20);                 // 0x567c, 0x5684
        o260[uint2(K.px, K.py)] = float4(lmul(a120_4, S.x), lmul(a120_4, S.y), lmul(a120_4, S.z), 0.0f);   // 0x56a8
        o240[uint2(K.px, K.py)] = float4(none ? 0.0f : T.x, none ? 0.0f : T.y, none ? 0.0f : T.z, 1.0f);   // 0x56c4
        o1c0[uint2(K.px, K.py)] = float4(D, 0.0f, 0.0f, 0.0f);    // 0x56e8
        o220[uint2(K.px, K.py)] = float4(lmul(a120_4, F.x), lmul(a120_4, F.y), lmul(a120_4, F.z), 0.0f);   // 0x5708
    }
}

// [WaveSize(32)]: host waves of 32 lanes on every card, as on NVIDIA, where this was made and tested
// (an AMD card would otherwise be free to run it in waves of 64).
[WaveSize(32)]
[numthreads(64, 1, 1)]
void main(uint3 gid : SV_GroupID, uint idx : SV_GroupIndex)
{
    uint lx = idx & 7u, ly = (idx >> 3u) & 7u;                    // console thread (v0, v1)
    if (idx == 0u) g_count = 0u;
    GroupMemoryBarrierWithGroupSync();
    // Each host wave's own dword of the meetings: its number in the order the waves take one.
    uint first = 0u;
    if (WaveIsFirstLane()) InterlockedAdd(g_count, 1u, first);
    wave_id = WaveReadLaneFirst(first);
    wave_n = (64u + WaveGetLaneCount() - 1u) / WaveGetLaneCount();
    meet_set = 0u;
    views_init();

    // 0x0-0x1b0: the pixel, its depths, and which copy takes it.
    Cbv b2c0 = cB_2c0;
    uint px = (gid.x << 3u) + lx, py = (gid.y << 3u) + ly;
    uint w = uint(cbv_f(b2c0, 0x10u)), h = uint(cbv_f(b2c0, 0x14u));   // 0x54, 0x58
    bool live = !(w <= px || h <= py);                            // 0x5c-0x74
    K = setup(lx, ly, gid);
    bool copy1 = false, copy2 = false;
    if (live) {
        Texture2D<float4> t160 = ResourceDescriptorHeap[sB_160];
        Texture2D<float4> t100 = ResourceDescriptorHeap[sB_100];
        float4 g160 = t160.GatherRed(samp_a, float2(K.u, K.v));   // 0xbc
        float4 g100 = t100.GatherRed(samp_a, float2(K.u, K.v));   // 0xc4
        P float m14 = fmax_c(fmax_c(fmax_c(g160.x, g160.y), g160.z), g160.w);
        P float m19 = fmax_c(fmax_c(fmax_c(g100.x, g100.y), g100.z), g100.w);
        if (!(m14 > m19)) {                                       // 0xec v_cmpx_ngt
            bool dry160 = g160.x == 0.0f && g160.y == 0.0f && g160.z == 0.0f && g160.w == 0.0f;   // 0xf4-0x124
            bool dry100 = g100.x == 0.0f && g100.y == 0.0f && g100.z == 0.0f && g100.w == 0.0f;   // 0x12c-0x154
            if (dry160 && dry100) {
                RWTexture2D<float4> o260 = ResourceDescriptorHeap[sB_260];
                RWTexture2D<float4> o240 = ResourceDescriptorHeap[sB_240];
                o260[uint2(px, py)] = float4(0.0f, 0.0f, 0.0f, 0.0f);   // 0x198
                o240[uint2(px, py)] = float4(1.0f, 1.0f, 1.0f, 0.0f);   // 0x1a0
            }
            copy1 = dry160 && !dry100;
            copy2 = !dry160;
        }
    }
    run_copy(copy1, lx, ly);                                      // 0x1b4-0x570c
    run_copy(copy2, lx, ly);                                      // 0x571c-0xab40
}
