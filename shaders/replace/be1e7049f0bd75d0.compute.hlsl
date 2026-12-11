// be1e7049f0bd75d0, compute: DeferredGather_Shared (wave64, 64-bit node test; one query site, no candidate body).
// Its console code is c44697c4f620d86e's (DeferredGather_Mixed) word for word but for the first six words, the
// program's header; so is its translation: this file is that program's replacement under this name, and
// every offset below is the same in both listings.
// Per pixel of an 8 x 8 tile one ray from the pixel's position, moved 1e-4 along the direction, along a
// direction decoded from the pixel's octahedral word, t max a constant or a cascade lookup (10000 when
// negative); a closest-hit search whose committed instance, geometry, primitive, hit kind, barycentrics and
// t are packed into three words per pixel.
//
// The layer's translation of the console program without a table entry, its walk left in, turned into HLSL
// (dxil-spirv, then SPIRV-Cross) with its bindings restored as
// the translation makes them (README "Bindings"): heap views through ResourceDescriptorHeap typed as the
// translation's handles, with this host's view heap clamps (null slot 999999); user data b0 space0, 12
// dwords; [WaveSize(32)] [numthreads(64, 1, 1)]: the console wave of 64 lanes (the group) runs as two host
// waves of 32, each taking its first console lane from a group-shared counter behind the entry's barrier.
// These changes, each marked where it is:
// - site 1 (console E 0x710, X 0xeb0, node test 0x988):
//   the walk is one host query of structure view 0 at t248 space1 (be1e7049f0bd75d0.compute.views: the
//   view at console table +0x20, loaded at 0x610, root parameter 1 dword 8). Flags FORCE_OPAQUE |
//   CULL_BACK_FACING_TRIANGLES (the cull multiplier at 0xc68 is 1; the opacity bits are the constant 1 at
//   0xc6c and the triangle path commits without an opaque test); mask 0xc0 (instance +48 above 0x3fffffff,
//   0xaf4); t min 0 (a triangle is taken at 0 <= t < t max, 0xd04, 0xd14); a commit does not end the walk:
//   the closest hit. The ray is the one the code holds at E: origin v28-v30, direction v31-v33, t max v17.
//   It is traced under the translator's guard of a substituted site (no NaN, t min <= t max; else a miss).
//   What the code after X reads of what the walk wrote, and what each became:
//   v21 (committed triangle pointer) and v23 (its instance's pointer), 0 at E: 1 on a hit, 0 on a miss; they
//   are read only by the hit tests at 0xec0, 0xef8 and as the bases of the field loads below.
//   v17 (t max, which each commit shortens): CommittedRayT on a hit, else t max at E.
//   v18 (hit kind, 0 at E; 0xFE or 0xFF by the denominator's sign XOR the instance's front-CCW bit, 0xd38-
//   0xd64): CommittedTriangleFrontFace ? 0xFE : 0xFF on a hit, else 0. Read only as "== 0xFE" at 0x1048.
//   v19, v20 (I and J over the denominator, 0xd48, 0xd4c; 0 at E): CommittedTriangleBarycentrics x, y on a
//   hit, else 0.
//   v37 (all ones where the walk stopped at the title's iteration cap): 0, see below.
//   The field loads after X through those pointers: 0xf4c and 0xff0 instance +60 (the bottom level's base):
//   0, gone with their address arithmetic; 0xf7c triangle +48 (GeometryIndex << 8, shifted down 8 at 0xf88):
//   CommittedGeometryIndex; 0xfc4 instance +112: CommittedInstanceIndex (masked to 16 bits at 0xfd4 as
//   before); 0x103c triangle +52 or +56 by the pointer's kind: CommittedPrimitiveIndex.
//   The root load before E (header +48, 0x6b4), the walk's stack bottom (0x6d8) and the walk's group-shared
//   stack go with the walk; so do the two meetings of the host waves around the walk's region (the stack was
//   its only LDS use), and the group-shared array is the host waves' counter alone.
// - the iteration cap. The walk counts its passes per console wave (s42, 0x8cc) against the constant at +0x78
//   of the constant buffer at table +0x100 (s13, loaded at 0x4c0; _887 here, now unread) and, when the count
//   reaches it, ends the walk with v37 all ones in every lane still walking (0x8d0-0x8f0). The code after X
//   takes such a lane as a hit (0xec4, 0xee4) and writes it a record of its own: geometry 0x3ff (0xf14),
//   instance and primitive all ones, t -1.0 (v24 left at -1.0), front-face bit 0, the barycentrics of the
//   last commit, and v22 = 1, so the lane skips the code from 0x1078 that a miss runs. A host query has no
//   cap and runs to the closest hit: no lane gets that record; a ray the title would have cut short gets its
//   hit, or as a miss the code from 0x1078. The cap bounds the console walk's cost per wave; it is not a
//   property of the scene the query could reproduce.
// - title memory by address (t254 memory_pages, u253 memory_faults, the copies through memory_copy_*), which
//   only the walk and the field loads read, is not declared: no read of title memory by address is left.
// The rest is the translation as it came: every name is a number of the decompile; the stores (five typed
// stores, the three per pixel of the record to the view at table +0xc0 among them) are the translation's.
//
// Not established: the value of the title's cap, and so whether any ray of this pass reached it; what the
// program that reads the records does with the cap's geometry 0x3ff.

#include "view_heap_layout.hlsli"

static uint _203;

ByteAddressBuffer table_lists : register(t252, space1);
ByteAddressBuffer view_shifts : register(t253, space1);
cbuffer _44_46 : register(b0, space0)
{
    float4 _46_m0[3] : packoffset(c0);
};


// The views the code takes from the view heap by index, typed as the translation's handles.
ByteAddressBuffer heap_ByteAddressBuffer(uint i) { ByteAddressBuffer r = ResourceDescriptorHeap[i]; return r; }
RWBuffer<float4> heap_RWBuffer_float4(uint i) { RWBuffer<float4> r = ResourceDescriptorHeap[i]; return r; }
Texture2D<float4> heap_Texture2D_float4(uint i) { Texture2D<float4> r = ResourceDescriptorHeap[i]; return r; }

// The host top level of structure view 0 (table at root parameter 1, dword 8: console table +0x20; site 1).
RaytracingAccelerationStructure _scene0 : register(t248, space1);
static RayQuery<RAY_FLAG_FORCE_OPAQUE | RAY_FLAG_CULL_BACK_FACING_TRIANGLES | RAY_FLAG_SKIP_PROCEDURAL_PRIMITIVES> _q1;
// The committed hit's fields the code after site 1 reads (set on a hit only; read only then).
static uint _geometry1;
static uint _instance1;
static uint _primitive1;

// The translator's guard of a substituted site: no NaN among t min, t max, origin and direction, and
// t min <= t max; a lane whose ray fails it misses.
bool ray_valid(RayDesc r)
{
    return !(isnan(r.TMin) || isnan(r.TMax) || any(isnan(r.Origin)) || any(isnan(r.Direction))) && r.TMin <= r.TMax;
}

static uint3 gl_WorkGroupID;
struct SPIRV_Cross_Input
{
    uint3 gl_WorkGroupID : SV_GroupID;
};

// The host waves' counter (two host waves of 32 per console wave take their first console lane from it).
groupshared uint _50[1];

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
    _50[0u] = 0u;
    GroupMemoryBarrierWithGroupSync();
    uint _73;
    InterlockedAdd(_50[0u], (WaveGetLaneIndex() == 0u) ? 32u : 0u, _73);
    uint _74 = WaveReadLaneFirst(_73);
    uint4 _86 = asuint(_46_m0[1u]);
    uint _87 = _86.y;
    uint _89 = (gl_WorkGroupID.x << 3u) + ((_74 + WaveGetLaneIndex()) % 8u);
    uint _91 = (gl_WorkGroupID.y << 3u) + (((_74 + WaveGetLaneIndex()) / 8u) % 8u);
    float _92 = float(_89);
    float _93 = float(_91);
    uint _100 = min((((_87 + 256u) >> 5u) << 2u), 2147483584u);
    uint _107 = asuint(asfloat(table_lists.Load<uint>((_100 >> 2u) * 4 + 0)));
    bool _110 = (_107 >> 31u) != 0u;
    uint _116 = min((_110 ? HEAP_VIEW_SLOT : _107), NULL_SLOT);
    uint _121 = min((_110 ? (_107 << 4u) : 0u), 2147483584u) >> 2u;
    float4 _134 = asfloat(uint4(heap_ByteAddressBuffer(_116).Load<uint>(_121 * 4 + 0), heap_ByteAddressBuffer(_116).Load<uint>((_121 + 1u) * 4 + 0), heap_ByteAddressBuffer(_116).Load<uint>((_121 + 2u) * 4 + 0), heap_ByteAddressBuffer(_116).Load<uint>((_121 + 3u) * 4 + 0)));
    float _135 = _134.x;
    // (the meeting before the walk's region goes with the walk's stack)

    uint _142 = _86.x;
    uint4 _145 = asuint(_46_m0[2u]);
    uint _146 = _145.x;
    uint _147 = _145.y;
    uint _148 = _145.z;
    uint _151 = (_74 + WaveGetLaneIndex()) & 63u;
    if (!((_135 <= _92) || (_134.y <= _93)))
    {
        uint _157 = min((((_87 + 64u) >> 5u) << 2u), 2147483584u);
        uint _162 = asuint(asfloat(table_lists.Load<uint>((_157 >> 2u) * 4 + 0)));
        uint _163 = min(_162, NULL_SLOT);
        uint _173 = asuint(asfloat(view_shifts.Load<uint>((min((min(_162, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
        precise float _179 = 0.5f + _93;
        precise float _181 = 0.5f + _92;
        uint _191 = asuint(asfloat(table_lists.Load<uint>((_100 >> 2u) * 4 + 0)));
        bool _193 = (_191 >> 31u) != 0u;
        uint _197 = min((_193 ? HEAP_VIEW_SLOT : _191), NULL_SLOT);
        precise float _213 = _134.w * _179;
        precise float _214 = _134.z * _181;
        uint _215 = 40u + _173;
        uint _224 = 44u + _173;
        uint _233 = 48u + _173;
        uint _242 = 68u + _173;
        uint _251 = 72u + _173;
        uint _260 = 76u + _173;
        float _268 = asfloat(heap_ByteAddressBuffer(_163).Load<uint>((min(((_260 < _173) ? 76u : _260), 2147483584u) >> 2u) * 4 + 0));
        uint _269 = 80u + _173;
        float _277 = asfloat(heap_ByteAddressBuffer(_163).Load<uint>((min(((_269 < _173) ? 80u : _269), 2147483584u) >> 2u) * 4 + 0));
        uint _278 = 16u + _173;
        uint _287 = 20u + _173;
        uint _296 = 24u + _173;
        uint _305 = 28u + _173;
        uint _314 = 32u + _173;
        uint _322 = 36u + _173;
        precise float _333 = asfloat(heap_ByteAddressBuffer(_163).Load<uint>((min(((_251 < _173) ? 72u : _251), 2147483584u) >> 2u) * 4 + 0)) * _213;
        precise float _334 = asfloat(heap_ByteAddressBuffer(_163).Load<uint>((min(((_242 < _173) ? 68u : _242), 2147483584u) >> 2u) * 4 + 0)) * _214;
        precise float _335 = _268 + _268;
        uint _336 = uint(int(_333));
        uint _337 = uint(int(_334));
        precise float _338 = _277 + _277;
        precise float _341 = 0.5f + float(_336);
        precise float _342 = (-0.0f) - _338;
        float _344 = mad(_342, _341, 1.0f);
        precise float _346 = 0.5f + float(_337);
        float _348 = mad(_335, _346, -1.0f);
        float _352 = mad(asfloat(heap_ByteAddressBuffer(_163).Load<uint>((min(((_305 < _173) ? 28u : _305), 2147483584u) >> 2u) * 4 + 0)), _348, mad(_344, asfloat(heap_ByteAddressBuffer(_163).Load<uint>((min(((_314 < _173) ? 32u : _314), 2147483584u) >> 2u) * 4 + 0)), asfloat(heap_ByteAddressBuffer(_163).Load<uint>((min(((_322 < _173) ? 36u : _322), 2147483584u) >> 2u) * 4 + 0))));
        float _354 = mad(asfloat(heap_ByteAddressBuffer(_163).Load<uint>((min(((_278 < _173) ? 16u : _278), 2147483584u) >> 2u) * 4 + 0)), _348, mad(_344, asfloat(heap_ByteAddressBuffer(_163).Load<uint>((min(((_287 < _173) ? 20u : _287), 2147483584u) >> 2u) * 4 + 0)), asfloat(heap_ByteAddressBuffer(_163).Load<uint>((min(((_296 < _173) ? 24u : _296), 2147483584u) >> 2u) * 4 + 0))));
        float _355 = mad(asfloat(heap_ByteAddressBuffer(_163).Load<uint>((min(((_215 < _173) ? 40u : _215), 2147483584u) >> 2u) * 4 + 0)), _348, mad(_344, asfloat(heap_ByteAddressBuffer(_163).Load<uint>((min(((_224 < _173) ? 44u : _224), 2147483584u) >> 2u) * 4 + 0)), asfloat(heap_ByteAddressBuffer(_163).Load<uint>((min(((_233 < _173) ? 48u : _233), 2147483584u) >> 2u) * 4 + 0))));
        uint _394;
        if ((asuint(asfloat(uint2(_203, heap_ByteAddressBuffer(_197).Load<uint>(((min(((_193 ? (_191 << 4u) : 0u) + 320u), 2147483584u) >> 2u) + 1u) * 4 + 0))).y) & 1u) == 0u)
        {
            _394 = asuint(heap_Texture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((min((((_142 + 2752u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0))), NULL_SLOT)).Load(int3(uint2(_337, _336), 0u)).x);
        }
        else
        {
            _394 = 2147483647u & asuint(heap_Texture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((min((((_142 + 3008u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0))), NULL_SLOT)).Load(int3(uint2(_337, _336), 0u)).x);
        }
        uint _406 = asuint(heap_Texture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((min((((_87 + 96u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0))), NULL_SLOT)).Load(int3(uint2(_89, _91), 0u)).x);
        uint _4433;
        uint _4434;
        uint _4435;
        uint _4436;
        uint _4437;
        uint _4438;
        uint _4439;
        uint _4440;
        uint _4441;
        if (4294967295u != _406)
        {
            uint _413 = asuint(asfloat(table_lists.Load<uint>((_157 >> 2u) * 4 + 0)));
            uint _414 = min(_413, NULL_SLOT);
            uint _423 = asuint(asfloat(view_shifts.Load<uint>((min((min(_413, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
            uint _424 = 8u + _423;
            float _431 = asfloat(heap_ByteAddressBuffer(_414).Load<uint>((min(((_424 < _423) ? 8u : _424), 2147483584u) >> 2u) * 4 + 0));
            uint _432 = 12u + _423;
            float _443 = mad(spvUnpackHalf2x16(_406).x, 2.0f, -1.0f);
            float _449 = mad(spvUnpackHalf2x16(_406 >> 16u).x, 2.0f, -1.0f);
            precise float _452 = 1.0f - abs(_443);
            precise float _454 = asfloat(heap_ByteAddressBuffer(_414).Load<uint>((min(((_432 < _423) ? 12u : _432), 2147483584u) >> 2u) * 4 + 0)) + 1.0f;
            precise float _456 = _454 - asfloat(_394);
            precise float _458 = _452 - abs(_449);
            precise float _460 = 1.0f / _456;
            precise float _462 = 1.0f - abs(_458);
            precise float _463 = _431 * _460;
            float _468 = ((_431 == 0.0f) || (_460 == 0.0f)) ? 0.0f : _463;
            precise float _470 = _468 * _354;
            bool _471 = _468 == 0.0f;
            float _474 = (_471 || (_354 == 0.0f)) ? 0.0f : _470;
            uint _475 = asuint(_474);
            precise float _476 = _468 * _352;
            float _479 = (_471 || (_352 == 0.0f)) ? 0.0f : _476;
            uint _480 = asuint(_479);
            precise float _481 = _468 * _355;
            float _484 = (_471 || (_355 == 0.0f)) ? 0.0f : _481;
            uint _485 = asuint(_484);
            bool _488 = (0.0f < _462) || (0.0f > _462);
            precise float _489 = 1.0f / _462;
            precise float _494 = asfloat(2147483647u & asuint(_449)) - asfloat(2147483647u & asuint(_443));
            float _502 = asfloat(_488 ? asuint(mad(asfloat(_488 ? asuint(_494) : asuint(_355)), asfloat(_488 ? asuint(_489) : asuint(_468)), 1.0f)) : 0u);
            precise float _503 = 0.785398185253143310546875f * _502;
            precise float _522 = (-0.0f) - _462;
            float _523 = mad(_522, _462, 1.0f);
            float4 _526 = heap_Texture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((min((((_87 + 128u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0))), NULL_SLOT)).Load(int3(uint2(_89, _91), 0u));
            float _528 = _526.x;
            float _529 = asfloat(_488 ? asuint((_502 == 0.0f) ? 0.0f : _503) : 0u);
            precise float _530 = 0.15915493667125701904296875f * _529;
            uint _538 = min((((_142 + 896u) >> 5u) << 2u), 2147483584u);
            uint _543 = asuint(asfloat(table_lists.Load<uint>((_538 >> 2u) * 4 + 0)));
            uint _544 = min(_543, NULL_SLOT);
            uint _553 = asuint(asfloat(view_shifts.Load<uint>((min((min(_543, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
            float _556 = sqrt(mad(_522, _462, 2.0f));
            precise float _557 = (-0.0f) - trunc((_529 == 0.0f) ? 0.0f : _530);
            float _558 = mad(_529, 0.15915493667125701904296875f, _557);
            precise float _560 = _558 - round(_558);
            float _562 = (_558 == 0.0f) ? _558 : _560;
            precise float _563 = _562 * 6.283185482025146484375f;
            float _566 = abs(_562);
            float _569 = (_566 == 0.25f) ? 0.0f : cos(_563);
            precise float _571 = _556 * _462;
            float _575 = ((_556 == 0.0f) || (_462 == 0.0f)) ? 0.0f : _571;
            float _578 = (_566 == 0.5f) ? 0.0f : sin(_563);
            uint _580 = 1200u + _553;
            uint _589 = 1204u + _553;
            uint _598 = 1208u + _553;
            uint _607 = 1212u + _553;
            float _615 = asfloat(heap_ByteAddressBuffer(_544).Load<uint>((min(((_607 < _553) ? 1212u : _607), 2147483584u) >> 2u) * 4 + 0));
            uint _616 = 1292u + _553;
            precise float _628 = (-0.0f) - abs(_569);
            float _629 = (0.0f > _443) ? _628 : asfloat(2147483647u & asuint(_569));
            precise float _633 = _629 * _575;
            bool _635 = _575 == 0.0f;
            float _637 = ((_629 == 0.0f) || _635) ? 0.0f : _633;
            uint _638 = asuint(_637);
            precise float _641 = (-0.0f) - abs(_578);
            float _642 = (0.0f > _449) ? _641 : asfloat(2147483647u & asuint(_578));
            precise float _644 = _642 * _575;
            float _647 = ((_642 == 0.0f) || _635) ? 0.0f : _644;
            uint _648 = asuint(_647);
            precise float _651 = (-0.0f) - abs(_523);
            float _652 = (0.0f > _458) ? _651 : asfloat(2147483647u & asuint(_523));
            uint _653 = asuint(_652);
            float _654 = mad(_528, _637, _474);
            uint _655 = asuint(_654);
            float _656 = mad(_528, _652, _484);
            uint _657 = asuint(_656);
            float _658 = mad(_528, _647, _479);
            uint _659 = asuint(_658);
            uint _661 = asuint(mad(_615, _654, asfloat(heap_ByteAddressBuffer(_544).Load<uint>((min(((_580 < _553) ? 1200u : _580), 2147483584u) >> 2u) * 4 + 0))));
            uint _663 = asuint(mad(asfloat(heap_ByteAddressBuffer(_544).Load<uint>((min(((_616 < _553) ? 1292u : _616), 2147483584u) >> 2u) * 4 + 0)), _656, asfloat(heap_ByteAddressBuffer(_544).Load<uint>((min(((_598 < _553) ? 1208u : _598), 2147483584u) >> 2u) * 4 + 0))));
            uint _665 = asuint(mad(_615, _658, asfloat(heap_ByteAddressBuffer(_544).Load<uint>((min(((_589 < _553) ? 1204u : _589), 2147483584u) >> 2u) * 4 + 0))));
            uint _668;
            _668 = 0u;
            bool _4921;
            bool _5157;
            uint _666 = 0u;
            uint _670 = _661;
            uint _672 = _665;
            uint _674 = _663;
            float _676;
            float _679;
            float _682;
            bool _688;
            for (;;)
            {
                _676 = asfloat(_670);
                _679 = asfloat(_672);
                _682 = asfloat(_674);
                _688 = (abs(_676) > 1.0f) ? false : ((abs(_679) > 1.0f) ? false : (!(abs(_682) > 1.0f)));
                uint _717;
                if (_688)
                {
                    _717 = 0u;
                }
                else
                {
                    uint _693 = asuint(asfloat(table_lists.Load<uint>((_538 >> 2u) * 4 + 0)));
                    uint _694 = min(_693, NULL_SLOT);
                    uint _703 = asuint(asfloat(view_shifts.Load<uint>((min((min(_693, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                    uint _704 = 1836u + _703;
                    _717 = ((asuint(asfloat(heap_ByteAddressBuffer(_694).Load<uint>((min(((_704 < _703) ? 1836u : _704), 2147483584u) >> 2u) * 4 + 0))) + 4294967295u) > _668) ? 4294967295u : 0u;
                }
                if (4294967295u == _717)
                {
                    uint _669 = _668 + 1u;
                    uint _4617 = _669 << 4u;
                    uint _4618 = _4617 + 1200u;
                    uint _4619 = _4617 + 1292u;
                    uint _4624 = asuint(asfloat(table_lists.Load<uint>((_538 >> 2u) * 4 + 0)));
                    uint _4625 = min(_4624, NULL_SLOT);
                    uint _4634 = asuint(asfloat(view_shifts.Load<uint>((min((min(_4624, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                    uint _4635 = _4618 + _4634;
                    uint _4643 = _4618 + 4u;
                    uint _4644 = _4643 + _4634;
                    uint _4652 = _4618 + 8u;
                    uint _4653 = _4652 + _4634;
                    uint _4661 = _4618 + 12u;
                    uint _4662 = _4661 + _4634;
                    float _4669 = asfloat(heap_ByteAddressBuffer(_4625).Load<uint>((min(((_4662 < _4634) ? _4661 : _4662), 2147483584u) >> 2u) * 4 + 0));
                    uint _4670 = _4619 + _4634;
                    uint _667 = _666 + 1u;
                    if (_667 < 4096u)
                    {
                        _666 = _667;
                        _668 = _669;
                        _670 = asuint(mad(_4669, _654, asfloat(heap_ByteAddressBuffer(_4625).Load<uint>((min(((_4635 < _4634) ? _4618 : _4635), 2147483584u) >> 2u) * 4 + 0))));
                        _672 = asuint(mad(_4669, _658, asfloat(heap_ByteAddressBuffer(_4625).Load<uint>((min(((_4644 < _4634) ? _4643 : _4644), 2147483584u) >> 2u) * 4 + 0))));
                        _674 = asuint(mad(asfloat(heap_ByteAddressBuffer(_4625).Load<uint>((min(((_4670 < _4634) ? _4619 : _4670), 2147483584u) >> 2u) * 4 + 0)), _656, asfloat(heap_ByteAddressBuffer(_4625).Load<uint>((min(((_4653 < _4634) ? _4652 : _4653), 2147483584u) >> 2u) * 4 + 0))));
                        continue;
                    }
                    else
                    {
                        _5157 = true;
                        _4921 = false;
                        break;
                    }
                }
                else
                {
                    _5157 = false;
                    _4921 = true;
                    break;
                }
            }
            bool _4919;
            uint _4936;
            uint _4941;
            uint _4946;
            uint _4951;
            uint _4956;
            uint _4961;
            uint _4966;
            uint _4971;
            uint _4976;
            if (_4921)
            {
                float _719 = mad(_679, 0.5f, 0.5f);
                float _720 = mad(_676, 0.5f, 0.5f);
                float _721 = mad(_682, 0.5f, 0.5f);
                bool _722 = 1.0f < _719;
                bool _723 = 1.0f < _720;
                bool _724 = 1.0f < _721;
                uint _751;
                if (_722 ? false : (_723 ? false : (!_724)))
                {
                    _751 = 0u;
                }
                else
                {
                    uint _732 = asuint(asfloat(table_lists.Load<uint>((_100 >> 2u) * 4 + 0)));
                    bool _734 = (_732 >> 31u) != 0u;
                    uint _738 = min((_734 ? HEAP_VIEW_SLOT : _732), NULL_SLOT);
                    _751 = asuint(asfloat(uint2(_203, heap_ByteAddressBuffer(_738).Load<uint>(((min(((_734 ? (_732 << 4u) : 0u) + 160u), 2147483584u) >> 2u) + 1u) * 4 + 0))).y);
                }
                uint _858;
                if (_722 || (_723 || _724))
                {
                    _858 = _751;
                }
                else
                {
                    bool _754 = 0.0f > _720;
                    bool _755 = 0.0f > _719;
                    bool _756 = 0.0f > _721;
                    uint _782;
                    if (_754 ? false : (_755 ? false : (!_756)))
                    {
                        _782 = _751;
                    }
                    else
                    {
                        uint _764 = asuint(asfloat(table_lists.Load<uint>((_100 >> 2u) * 4 + 0)));
                        bool _766 = (_764 >> 31u) != 0u;
                        uint _770 = min((_766 ? HEAP_VIEW_SLOT : _764), NULL_SLOT);
                        _782 = asuint(asfloat(uint2(_203, heap_ByteAddressBuffer(_770).Load<uint>(((min(((_766 ? (_764 << 4u) : 0u) + 160u), 2147483584u) >> 2u) + 1u) * 4 + 0))).y);
                    }
                    uint _5156;
                    if (_754 || (_755 || _756))
                    {
                        _5156 = _782;
                    }
                    else
                    {
                        uint _790 = asuint(asfloat(table_lists.Load<uint>((_538 >> 2u) * 4 + 0)));
                        uint _791 = min(_790, NULL_SLOT);
                        uint _800 = asuint(asfloat(view_shifts.Load<uint>((min((min(_790, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                        uint _801 = 1032u + _800;
                        uint _815 = asuint(asfloat(table_lists.Load<uint>((_100 >> 2u) * 4 + 0)));
                        bool _817 = (_815 >> 31u) != 0u;
                        uint _821 = min((_817 ? HEAP_VIEW_SLOT : _815), NULL_SLOT);
                        float _828 = asfloat(heap_ByteAddressBuffer(_821).Load<uint>((min(((_817 ? (_815 << 4u) : 0u) + 160u), 2147483584u) >> 2u) * 4 + 0));
                        uint _831 = 1052u + (uint(int(float(_668))) << 4u);
                        uint _833 = _831 + _800;
                        float _840 = asfloat(heap_ByteAddressBuffer(_791).Load<uint>((min(((_833 < _800) ? _831 : _833), 2147483584u) >> 2u) * 4 + 0));
                        precise float _842 = 3.4641015529632568359375f * _828;
                        float _845 = (_828 == 0.0f) ? 0.0f : _842;
                        precise float _846 = 1.0f / float(asuint(asfloat(heap_ByteAddressBuffer(_791).Load<uint>((min(((_801 < _800) ? 1032u : _801), 2147483584u) >> 2u) * 4 + 0))));
                        precise float _847 = _845 * _840;
                        float _851 = ((_845 == 0.0f) || (_840 == 0.0f)) ? 0.0f : _847;
                        precise float _852 = _851 * _846;
                        _5156 = asuint(((_851 == 0.0f) || (_846 == 0.0f)) ? 0.0f : _852);
                    }
                    _858 = _5156;
                }
                uint _863 = asuint(asfloat(table_lists.Load<uint>((_100 >> 2u) * 4 + 0)));
                bool _865 = (_863 >> 31u) != 0u;
                uint _869 = min((_865 ? HEAP_VIEW_SLOT : _863), NULL_SLOT);
                uint _874 = min(((_865 ? (_863 << 4u) : 0u) + 112u), 2147483584u) >> 2u;
                float3 _883 = asfloat(uint3(_203, heap_ByteAddressBuffer(_869).Load<uint>((_874 + 1u) * 4 + 0), heap_ByteAddressBuffer(_869).Load<uint>((_874 + 2u) * 4 + 0)));
                float _884 = _883.y;
                uint _885 = asuint(_884);
                uint _887 = asuint(_883.z);
                uint _890 = (_659 >> 23u) & 255u;
                bool _896 = _890 == 255u;
                bool _897 = (_659 & 8388607u) == 0u;
                uint _905 = _896 ? 9u : ((_890 == 0u) ? (_897 ? 6u : 7u) : 8u);
                uint _914 = ((!_897) && _896) ? uint((_659 & 4194304u) != 0u) : (((_659 >> 31u) != 0u) ? (11u - _905) : _905);
                uint _919 = (_655 >> 23u) & 255u;
                bool _923 = _919 == 255u;
                bool _924 = (_655 & 8388607u) == 0u;
                uint _929 = _923 ? 9u : ((_919 == 0u) ? (_924 ? 6u : 7u) : 8u);
                uint _936 = ((!_924) && _923) ? uint((_655 & 4194304u) != 0u) : (((_655 >> 31u) != 0u) ? (11u - _929) : _929);
                uint _941 = (_657 >> 23u) & 255u;
                bool _945 = _941 == 255u;
                bool _946 = (_657 & 8388607u) == 0u;
                uint _951 = _945 ? 9u : ((_941 == 0u) ? (_946 ? 6u : 7u) : 8u);
                uint _958 = ((!_946) && _945) ? uint((_657 & 4194304u) != 0u) : (((_657 >> 31u) != 0u) ? (11u - _951) : _951);
                uint _3359;
                uint _3360;
                uint _3361;
                uint _3362;
                uint _3363;
                uint _3364;
                uint _3365;
                uint _3366;
                bool _4923;
                bool _5162;
                if ((((3u >> _914) & 1u) != 0u) || ((((3u >> _936) & 1u) != 0u) || (((3u >> _958) & 1u) != 0u)))
                {
                    _3359 = 4294967295u;
                    _3360 = 4294967295u;
                    _3361 = 0u;
                    _3362 = 4294967295u;
                    _3363 = 0u;
                    _3364 = 0u;
                    _3365 = 0u;
                    _3366 = 3212836864u;
                    _5162 = _5157;
                    _4923 = true;
                }
                else
                {
                    uint _5044;
                    uint _5050;
                    uint _5056;
                    uint _5062;
                    uint _5068;
                    uint _5074;
                    uint _5080;
                    uint _5086;
                    bool _5161;
                    bool _5174;
                    if ((((516u >> _914) & 1u) != 0u) || ((((516u >> _936) & 1u) != 0u) || (((516u >> _958) & 1u) != 0u)))
                    {
                        _5044 = 4294967295u;
                        _5050 = 4294967295u;
                        _5056 = 0u;
                        _5062 = 4294967295u;
                        _5068 = 0u;
                        _5074 = 0u;
                        _5080 = 0u;
                        _5086 = 3212836864u;
                        _5161 = _5157;
                        _5174 = true;
                    }
                    else
                    {
                        uint _977 = (_648 >> 23u) & 255u;
                        bool _981 = _977 == 255u;
                        bool _982 = (_648 & 8388607u) == 0u;
                        uint _987 = _981 ? 9u : ((_977 == 0u) ? (_982 ? 6u : 7u) : 8u);
                        uint _994 = ((!_982) && _981) ? uint((_648 & 4194304u) != 0u) : (((_648 >> 31u) != 0u) ? (11u - _987) : _987);
                        uint _999 = (_638 >> 23u) & 255u;
                        bool _1003 = _999 == 255u;
                        bool _1004 = (_638 & 8388607u) == 0u;
                        uint _1009 = _1003 ? 9u : ((_999 == 0u) ? (_1004 ? 6u : 7u) : 8u);
                        uint _1016 = ((!_1004) && _1003) ? uint((_638 & 4194304u) != 0u) : (((_638 >> 31u) != 0u) ? (11u - _1009) : _1009);
                        uint _1021 = (_653 >> 23u) & 255u;
                        bool _1025 = _1021 == 255u;
                        bool _1026 = (_653 & 8388607u) == 0u;
                        uint _1031 = _1025 ? 9u : ((_1021 == 0u) ? (_1026 ? 6u : 7u) : 8u);
                        uint _1038 = ((!_1026) && _1025) ? uint((_653 & 4194304u) != 0u) : (((_653 >> 31u) != 0u) ? (11u - _1031) : _1031);
                        uint _5043;
                        uint _5049;
                        uint _5055;
                        uint _5061;
                        uint _5067;
                        uint _5073;
                        uint _5079;
                        uint _5085;
                        bool _5160;
                        bool _5173;
                        if ((((3u >> _994) & 1u) != 0u) || ((((3u >> _1016) & 1u) != 0u) || (((3u >> _1038) & 1u) != 0u)))
                        {
                            _5043 = 4294967295u;
                            _5049 = 4294967295u;
                            _5055 = 0u;
                            _5061 = 4294967295u;
                            _5067 = 0u;
                            _5073 = 0u;
                            _5079 = 0u;
                            _5085 = 3212836864u;
                            _5160 = _5157;
                            _5173 = true;
                        }
                        else
                        {
                            uint _5042;
                            uint _5048;
                            uint _5054;
                            uint _5060;
                            uint _5066;
                            uint _5072;
                            uint _5078;
                            uint _5084;
                            bool _5159;
                            bool _5172;
                            if ((((516u >> _994) & 1u) != 0u) || ((((516u >> _1016) & 1u) != 0u) || (((516u >> _1038) & 1u) != 0u)))
                            {
                                _5042 = 4294967295u;
                                _5048 = 4294967295u;
                                _5054 = 0u;
                                _5060 = 4294967295u;
                                _5066 = 0u;
                                _5072 = 0u;
                                _5078 = 0u;
                                _5084 = 3212836864u;
                                _5159 = _5157;
                                _5172 = true;
                            }
                            else
                            {
                                float _1057 = mad(9.9999997473787516355514526367188e-05f, _637, _654);
                                uint _1059 = asuint(_1057);
                                float _1060 = mad(9.9999997473787516355514526367188e-05f, _647, _658);
                                uint _1061 = asuint(_1060);
                                float _1062 = mad(9.9999997473787516355514526367188e-05f, _652, _656);
                                uint _1063 = asuint(_1062);
                                uint _1064 = (0.0f <= asfloat(_858)) ? _858 : 1176256512u;
                                // site 1 (console E 0x710, X 0xeb0): the walk is one host query of structure view 0 (t248, table +0x20),
                                // RAY_FLAG_FORCE_OPAQUE | RAY_FLAG_CULL_BACK_FACING_TRIANGLES, mask 0xc0, t min 0, the ray the code
                                // holds at E (origin _1057 _1060 _1062 = v28-v30, direction _637 _647 _652 = v31-v33, t max _1064 = v17).
                                // Outputs as the walk leaves them: _1158 (v21, triangle) and _1162 (v23, instance) 1 on a hit, 0 on a
                                // miss; _1150 (v17) the committed t, else t max; _1152 (v18) the hit kind 0xFE/0xFF, _1154 (v19) and
                                // _1156 (v20) the barycentrics I, J, else 0 as at E; _1509 (v37, all ones at the title's iteration cap)
                                // 0: a query has no cap; _4925/_5158 the translator's loop guard, as for a walk that ended.
                                RayDesc _ray1 = {float3(_1057, _1060, _1062), 0.0f, float3(_637, _647, _652), asfloat(_1064)};
                                uint _1150 = _1064;
                                uint _1152 = 0u;
                                uint _1154 = 0u;
                                uint _1156 = 0u;
                                uint _1158 = 0u;
                                uint _1162 = 0u;
                                uint _1509 = 0u;
                                bool _4925 = true;
                                bool _5158 = false;
                                if (ray_valid(_ray1))
                                {
                                    _q1.TraceRayInline(_scene0, 17u | RAY_FLAG_SKIP_PROCEDURAL_PRIMITIVES, 192u, _ray1);
                                    while (_q1.Proceed())
                                    {
                                    }
                                    if (_q1.CommittedStatus() == COMMITTED_TRIANGLE_HIT)
                                    {
                                        float2 _bary1 = _q1.CommittedTriangleBarycentrics();
                                        _1150 = asuint(_q1.CommittedRayT());
                                        _1152 = _q1.CommittedTriangleFrontFace() ? 254u : 255u;
                                        _1154 = asuint(_bary1.x);
                                        _1156 = asuint(_bary1.y);
                                        _1158 = 1u;
                                        _1162 = 1u;
                                        _geometry1 = _q1.CommittedGeometryIndex();
                                        _instance1 = _q1.CommittedInstanceIndex();
                                        _primitive1 = _q1.CommittedPrimitiveIndex();
                                    }
                                }
                                uint _5041;
                                uint _5047;
                                uint _5053;
                                uint _5059;
                                uint _5065;
                                uint _5071;
                                uint _5077;
                                uint _5083;
                                bool _5171;
                                if (_4925)
                                {
                                    bool _3066 = 0u != _1158;
                                    bool _3067 = 4294967295u == _1509;
                                    uint _5040;
                                    uint _5046;
                                    uint _5052;
                                    uint _5058;
                                    uint _5064;
                                    uint _5070;
                                    uint _5076;
                                    uint _5082;
                                    if (_3066 ? false : (!_3067))
                                    {
                                        _5040 = 4294967295u;
                                        _5046 = 4294967295u;
                                        _5052 = 0u;
                                        _5058 = 4294967295u;
                                        _5064 = 0u;
                                        _5070 = 0u;
                                        _5076 = 0u;
                                        _5082 = 3212836864u;
                                    }
                                    else
                                    {
                                        bool _3071 = 0u != _1162;
                                        uint _3184;
                                        if (_3066 ? (_3071 ? _3067 : true) : true)
                                        {
                                            _3184 = _3067 ? 1023u : 0u;
                                        }
                                        else
                                        {
                                            // 0xf4c instance +60 (Base, 0) and 0xf7c triangle +48 (GeometryIndex << 8), shifted down 8.
                                            _3184 = _geometry1;
                                        }
                                        uint _5039;
                                        uint _5045;
                                        uint _5051;
                                        uint _5057;
                                        uint _5063;
                                        uint _5069;
                                        uint _5081;
                                        if (_3066 ? _3067 : (_3067 ? _3067 : true))
                                        {
                                            _5039 = _3184;
                                            _5045 = 4294967295u;
                                            _5051 = _1156;
                                            _5057 = 4294967295u;
                                            _5063 = 0u;
                                            _5069 = _1154;
                                            _5081 = 3212836864u;
                                        }
                                        else
                                        {
                                            // 0xfc4 instance +112: InstanceIndex.
                                            uint _3229 = _instance1;
                                            uint _3344;
                                            if (_3066 ? (!_3071) : true)
                                            {
                                                _3344 = 4294967295u;
                                            }
                                            else
                                            {
                                                // 0xff0 instance +60 (Base, 0) and 0x103c triangle +52 or +56 by the pointer's kind: PrimitiveIndex.
                                                _3344 = _primitive1;
                                            }
                                            precise float _3347 = 9.9999997473787516355514526367188e-05f + asfloat(_1150);
                                            bool _3349 = _3067 ? false : (254u == _1152);
                                            _5039 = _3184;
                                            _5045 = 65535u & asuint(asfloat(_3229));
                                            _5051 = _1156;
                                            _5057 = _3344;
                                            _5063 = uint(_3066 ? _3349 : (_3067 && _3349));
                                            _5069 = _1154;
                                            _5081 = asuint(_3347);
                                        }
                                        _5040 = _5039;
                                        _5046 = _5045;
                                        _5052 = _5051;
                                        _5058 = _5057;
                                        _5064 = _5063;
                                        _5070 = _5069;
                                        _5076 = 1u;
                                        _5082 = _5081;
                                    }
                                    _5041 = _5040;
                                    _5047 = _5046;
                                    _5053 = _5052;
                                    _5059 = _5058;
                                    _5065 = _5064;
                                    _5071 = _5070;
                                    _5077 = _5076;
                                    _5083 = _5082;
                                    _5171 = true;
                                }
                                else
                                {
                                    _5041 = _203;
                                    _5047 = _203;
                                    _5053 = _203;
                                    _5059 = _203;
                                    _5065 = _203;
                                    _5071 = _203;
                                    _5077 = _203;
                                    _5083 = _203;
                                    _5171 = false;
                                }
                                _5042 = _5041;
                                _5048 = _5047;
                                _5054 = _5053;
                                _5060 = _5059;
                                _5066 = _5065;
                                _5072 = _5071;
                                _5078 = _5077;
                                _5084 = _5083;
                                _5159 = _5158;
                                _5172 = _5171;
                            }
                            _5043 = _5042;
                            _5049 = _5048;
                            _5055 = _5054;
                            _5061 = _5060;
                            _5067 = _5066;
                            _5073 = _5072;
                            _5079 = _5078;
                            _5085 = _5084;
                            _5160 = _5159;
                            _5173 = _5172;
                        }
                        _5044 = _5043;
                        _5050 = _5049;
                        _5056 = _5055;
                        _5062 = _5061;
                        _5068 = _5067;
                        _5074 = _5073;
                        _5080 = _5079;
                        _5086 = _5085;
                        _5161 = _5160;
                        _5174 = _5173;
                    }
                    _3359 = _5044;
                    _3360 = _5050;
                    _3361 = _5056;
                    _3362 = _5062;
                    _3363 = _5068;
                    _3364 = _5074;
                    _3365 = _5080;
                    _3366 = _5086;
                    _5162 = _5161;
                    _4923 = _5174;
                }
                uint _4935;
                uint _4940;
                uint _4945;
                uint _4950;
                uint _4955;
                uint _4960;
                uint _4965;
                uint _4970;
                uint _4975;
                bool _5168;
                if (_4923)
                {
                    bool _3367 = 0u == _3365;
                    uint _3848;
                    uint _3849;
                    uint _3850;
                    uint _3851;
                    uint _3852;
                    uint _3853;
                    uint _3854;
                    uint _3855;
                    uint _3856;
                    uint _3857;
                    bool _4927;
                    bool _5164;
                    if (_3367)
                    {
                        uint _3372 = asuint(asfloat(table_lists.Load<uint>((_538 >> 2u) * 4 + 0)));
                        uint _3373 = min(_3372, NULL_SLOT);
                        uint _3382 = asuint(asfloat(view_shifts.Load<uint>((min((min(_3372, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                        uint _3383 = 1200u + _3382;
                        uint _3391 = 1204u + _3382;
                        uint _3399 = 1208u + _3382;
                        uint _3407 = 1212u + _3382;
                        float _3414 = asfloat(heap_ByteAddressBuffer(_3373).Load<uint>((min(((_3407 < _3382) ? 1212u : _3407), 2147483584u) >> 2u) * 4 + 0));
                        uint _3415 = 1292u + _3382;
                        uint _3424 = asuint(mad(_3414, _474, asfloat(heap_ByteAddressBuffer(_3373).Load<uint>((min(((_3383 < _3382) ? 1200u : _3383), 2147483584u) >> 2u) * 4 + 0))));
                        uint _3428 = asuint(mad(_3414, _479, asfloat(heap_ByteAddressBuffer(_3373).Load<uint>((min(((_3391 < _3382) ? 1204u : _3391), 2147483584u) >> 2u) * 4 + 0))));
                        uint _3431;
                        uint _3433;
                        _3431 = 0u;
                        _3433 = asuint(mad(asfloat(heap_ByteAddressBuffer(_3373).Load<uint>((min(((_3415 < _3382) ? 1292u : _3415), 2147483584u) >> 2u) * 4 + 0)), _484, asfloat(heap_ByteAddressBuffer(_3373).Load<uint>((min(((_3399 < _3382) ? 1208u : _3399), 2147483584u) >> 2u) * 4 + 0))));
                        bool _4929;
                        bool _5163;
                        uint _3429 = 0u;
                        uint _3435 = _3428;
                        uint _3437 = _3424;
                        float _3439;
                        float _3442;
                        float _3445;
                        uint _3450;
                        bool _3453;
                        for (;;)
                        {
                            _3439 = asfloat(_3437);
                            bool _3441 = abs(_3439) > 1.0f;
                            _3442 = asfloat(_3435);
                            bool _3444 = abs(_3442) > 1.0f;
                            _3445 = asfloat(_3433);
                            bool _3447 = abs(_3445) > 1.0f;
                            _3450 = (_3441 || (_3444 || _3447)) ? 4294967295u : 0u;
                            _3453 = _3441 ? false : (_3444 ? false : (!_3447));
                            uint _3481;
                            if (_3453)
                            {
                                _3481 = 0u;
                            }
                            else
                            {
                                uint _3458 = asuint(asfloat(table_lists.Load<uint>((_538 >> 2u) * 4 + 0)));
                                uint _3459 = min(_3458, NULL_SLOT);
                                uint _3468 = asuint(asfloat(view_shifts.Load<uint>((min((min(_3458, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                                uint _3469 = 1836u + _3468;
                                _3481 = ((asuint(asfloat(heap_ByteAddressBuffer(_3459).Load<uint>((min(((_3469 < _3468) ? 1836u : _3469), 2147483584u) >> 2u) * 4 + 0))) + 4294967295u) > _3431) ? 4294967295u : 0u;
                            }
                            if (4294967295u == _3481)
                            {
                                uint _3432 = _3431 + 1u;
                                uint _4552 = _3432 << 4u;
                                uint _4553 = _4552 + 1200u;
                                uint _4554 = _4552 + 1292u;
                                uint _4559 = asuint(asfloat(table_lists.Load<uint>((_538 >> 2u) * 4 + 0)));
                                uint _4560 = min(_4559, NULL_SLOT);
                                uint _4569 = asuint(asfloat(view_shifts.Load<uint>((min((min(_4559, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                                uint _4570 = _4553 + _4569;
                                uint _4578 = _4553 + 4u;
                                uint _4579 = _4578 + _4569;
                                uint _4587 = _4553 + 8u;
                                uint _4588 = _4587 + _4569;
                                uint _4596 = _4553 + 12u;
                                uint _4597 = _4596 + _4569;
                                float _4604 = asfloat(heap_ByteAddressBuffer(_4560).Load<uint>((min(((_4597 < _4569) ? _4596 : _4597), 2147483584u) >> 2u) * 4 + 0));
                                uint _4605 = _4554 + _4569;
                                uint _3430 = _3429 + 1u;
                                if (_3430 < 4096u)
                                {
                                    _3429 = _3430;
                                    _3431 = _3432;
                                    _3433 = asuint(mad(asfloat(heap_ByteAddressBuffer(_4560).Load<uint>((min(((_4605 < _4569) ? _4554 : _4605), 2147483584u) >> 2u) * 4 + 0)), _484, asfloat(heap_ByteAddressBuffer(_4560).Load<uint>((min(((_4588 < _4569) ? _4587 : _4588), 2147483584u) >> 2u) * 4 + 0))));
                                    _3435 = asuint(mad(_4604, _479, asfloat(heap_ByteAddressBuffer(_4560).Load<uint>((min(((_4579 < _4569) ? _4578 : _4579), 2147483584u) >> 2u) * 4 + 0))));
                                    _3437 = asuint(mad(_4604, _474, asfloat(heap_ByteAddressBuffer(_4560).Load<uint>((min(((_4570 < _4569) ? _4553 : _4570), 2147483584u) >> 2u) * 4 + 0))));
                                    continue;
                                }
                                else
                                {
                                    _5163 = true;
                                    _4929 = false;
                                    break;
                                }
                            }
                            else
                            {
                                _5163 = false;
                                _4929 = true;
                                break;
                            }
                        }
                        uint _4995;
                        uint _4998;
                        uint _5001;
                        uint _5004;
                        uint _5007;
                        uint _5010;
                        uint _5013;
                        uint _5016;
                        uint _5019;
                        uint _5022;
                        bool _5177;
                        if (_4929)
                        {
                            uint _4994;
                            uint _4997;
                            uint _5000;
                            uint _5003;
                            uint _5006;
                            uint _5009;
                            uint _5012;
                            uint _5015;
                            uint _5018;
                            if (4294967295u == _3450)
                            {
                                _4994 = _648;
                                _4997 = _638;
                                _5000 = _653;
                                _5003 = _475;
                                _5006 = _485;
                                _5009 = _480;
                                _5012 = _3431;
                                _5015 = _3450;
                                _5018 = _3433;
                            }
                            else
                            {
                                uint _3488 = asuint(asfloat(table_lists.Load<uint>((_538 >> 2u) * 4 + 0)));
                                uint _3489 = min(_3488, NULL_SLOT);
                                uint _3498 = asuint(asfloat(view_shifts.Load<uint>((min((min(_3488, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                                uint _3499 = 1032u + _3498;
                                uint _3507 = asuint(asfloat(heap_ByteAddressBuffer(_3489).Load<uint>((min(((_3499 < _3498) ? 1032u : _3499), 2147483584u) >> 2u) * 4 + 0)));
                                uint _3508 = 1036u + _3498;
                                uint _3517 = asuint(asfloat(heap_ByteAddressBuffer(_3489).Load<uint>((min(((_3508 < _3498) ? 1036u : _3508), 2147483584u) >> 2u) * 4 + 0)));
                                float _3518 = mad(_3445, 0.5f, 0.5f);
                                float _3519 = mad(_3439, 0.5f, 0.5f);
                                float _3520 = float(_3517);
                                float _3521 = float(_3507);
                                precise float _3524 = _3520 * _3518;
                                float _3528 = ((_3520 == 0.0f) || (_3518 == 0.0f)) ? 0.0f : _3524;
                                float _3529 = mad(_3442, 0.5f, 0.5f);
                                uint _3531 = uint(int(mad(_3520, _3518, -0.5f)));
                                precise float _3533 = _3521 * _3529;
                                bool _3534 = _3521 == 0.0f;
                                float _3537 = (_3534 || (_3529 == 0.0f)) ? 0.0f : _3533;
                                uint _3538 = uint(int(mad(_3521, _3519, -0.5f)));
                                precise float _3539 = _3521 * _3519;
                                float _3542 = (_3534 || (_3519 == 0.0f)) ? 0.0f : _3539;
                                uint _3543 = uint(int(mad(_3521, _3529, -0.5f)));
                                uint _3749;
                                uint _3549;
                                uint _3551;
                                uint _3553;
                                uint _3555;
                                uint _3544 = 0u;
                                uint _3546 = 0u;
                                uint _3548 = 4294967295u;
                                uint _3550 = 4294967295u;
                                uint _3552 = 4294967295u;
                                uint _3554 = 0u;
                                bool _3557;
                                uint _3558;
                                bool _3559;
                                bool _3560;
                                bool _3562;
                                for (;;)
                                {
                                    _3557 = _3507 <= _3543;
                                    _3558 = (_3546 >> 2u) + _3538;
                                    _3559 = _3517 <= _3531;
                                    _3560 = _3507 <= _3558;
                                    _3562 = _3557 || (_3559 || _3560);
                                    uint _3618;
                                    uint _3619;
                                    uint _3620;
                                    uint _3621;
                                    if (_3562)
                                    {
                                        _3618 = _3548;
                                        _3619 = _3550;
                                        _3620 = _3552;
                                        _3621 = _3554;
                                    }
                                    else
                                    {
                                        uint _5035;
                                        uint _5036;
                                        uint _5037;
                                        uint _5038;
                                        if (int(4294967295u) < int((_3531 | _3558) | _3543))
                                        {
                                            precise float _3567 = 0.5f - _3537;
                                            precise float _3569 = 0.5f - _3542;
                                            precise float _3570 = 0.5f - _3528;
                                            precise float _3571 = _3567 + float(int(_3543));
                                            precise float _3573 = _3569 + float(int(_3558));
                                            precise float _3574 = _3571 * _3571;
                                            bool _3575 = _3571 == 0.0f;
                                            precise float _3577 = _3570 + float(int(_3531));
                                            float _3580 = rsqrt(mad(_3577, _3577, mad(_3573, _3573, _3575 ? 0.0f : _3574)));
                                            precise float _3581 = _3580 * _3571;
                                            bool _3582 = _3580 == 0.0f;
                                            float _3584 = (_3582 || _3575) ? 0.0f : _3581;
                                            precise float _3585 = _3580 * _3573;
                                            precise float _3589 = _3580 * _3577;
                                            precise float _3593 = (-0.0f) - _647;
                                            precise float _3594 = _3593 * _3584;
                                            precise float _3599 = (-0.0f) - _637;
                                            precise float _3601 = (-0.0f) - _652;
                                            float _3603 = clamp(mad((_3582 || (_3577 == 0.0f)) ? 0.0f : _3589, _3601, mad(_3599, (_3582 || (_3573 == 0.0f)) ? 0.0f : _3585, ((_3593 == 0.0f) || (_3584 == 0.0f)) ? 0.0f : _3594)), 0.0f, 1.0f);
                                            uint _3604 = asuint(_3603);
                                            float _3605 = asfloat(_3554);
                                            bool _3606 = _3603 > _3605;
                                            _5035 = _3606 ? _3543 : _3548;
                                            _5036 = _3606 ? _3531 : _3550;
                                            _5037 = _3606 ? _3558 : _3552;
                                            _5038 = asuint((((_3604 | _3554) & 2147483647u) == 0u) ? asfloat(_3604 & _3554) : max(_3603, _3605));
                                        }
                                        else
                                        {
                                            _5035 = _3548;
                                            _5036 = _3550;
                                            _5037 = _3552;
                                            _5038 = _3554;
                                        }
                                        _3618 = _5035;
                                        _3619 = _5036;
                                        _3620 = _5037;
                                        _3621 = _5038;
                                    }
                                    uint _3622 = 1u + _3531;
                                    bool _3623 = _3517 <= _3622;
                                    uint _3681;
                                    uint _3682;
                                    uint _3683;
                                    uint _3684;
                                    if (_3557 || (_3560 || _3623))
                                    {
                                        _3681 = _3618;
                                        _3682 = _3619;
                                        _3683 = _3620;
                                        _3684 = _3621;
                                    }
                                    else
                                    {
                                        uint _5031;
                                        uint _5032;
                                        uint _5033;
                                        uint _5034;
                                        if (int(4294967295u) < int((_3622 | _3558) | _3543))
                                        {
                                            precise float _3630 = 0.5f - _3537;
                                            precise float _3632 = 0.5f - _3542;
                                            precise float _3633 = 0.5f - _3528;
                                            precise float _3634 = _3630 + float(int(_3543));
                                            precise float _3636 = _3632 + float(int(_3558));
                                            precise float _3637 = _3634 * _3634;
                                            bool _3638 = _3634 == 0.0f;
                                            precise float _3640 = _3633 + float(int(_3622));
                                            float _3643 = rsqrt(mad(_3640, _3640, mad(_3636, _3636, _3638 ? 0.0f : _3637)));
                                            precise float _3644 = _3643 * _3634;
                                            bool _3645 = _3643 == 0.0f;
                                            float _3647 = (_3645 || _3638) ? 0.0f : _3644;
                                            precise float _3648 = _3643 * _3636;
                                            precise float _3652 = _3643 * _3640;
                                            precise float _3656 = (-0.0f) - _647;
                                            precise float _3657 = _3656 * _3647;
                                            precise float _3662 = (-0.0f) - _637;
                                            precise float _3664 = (-0.0f) - _652;
                                            float _3666 = clamp(mad((_3645 || (_3640 == 0.0f)) ? 0.0f : _3652, _3664, mad(_3662, (_3645 || (_3636 == 0.0f)) ? 0.0f : _3648, ((_3656 == 0.0f) || (_3647 == 0.0f)) ? 0.0f : _3657)), 0.0f, 1.0f);
                                            uint _3667 = asuint(_3666);
                                            float _3668 = asfloat(_3621);
                                            bool _3669 = _3666 > _3668;
                                            _5031 = _3669 ? _3543 : _3618;
                                            _5032 = _3669 ? _3622 : _3619;
                                            _5033 = _3669 ? _3558 : _3620;
                                            _5034 = asuint((((_3667 | _3621) & 2147483647u) == 0u) ? asfloat(_3667 & _3621) : max(_3666, _3668));
                                        }
                                        else
                                        {
                                            _5031 = _3618;
                                            _5032 = _3619;
                                            _5033 = _3620;
                                            _5034 = _3621;
                                        }
                                        _3681 = _5031;
                                        _3682 = _5032;
                                        _3683 = _5033;
                                        _3684 = _5034;
                                    }
                                    uint _3685 = 1u + _3543;
                                    bool _3687 = _3507 <= _3685;
                                    uint _3745;
                                    uint _3746;
                                    uint _3747;
                                    uint _3748;
                                    if (_3559 || (_3560 || _3687))
                                    {
                                        _3745 = _3681;
                                        _3746 = _3682;
                                        _3747 = _3683;
                                        _3748 = _3684;
                                    }
                                    else
                                    {
                                        uint _5027;
                                        uint _5028;
                                        uint _5029;
                                        uint _5030;
                                        if (int(4294967295u) < int((_3531 | _3558) | _3685))
                                        {
                                            precise float _3694 = 0.5f - _3537;
                                            precise float _3696 = 0.5f - _3542;
                                            precise float _3697 = 0.5f - _3528;
                                            precise float _3698 = _3694 + float(int(_3685));
                                            precise float _3700 = _3696 + float(int(_3558));
                                            precise float _3701 = _3698 * _3698;
                                            bool _3702 = _3698 == 0.0f;
                                            precise float _3704 = _3697 + float(int(_3531));
                                            float _3707 = rsqrt(mad(_3704, _3704, mad(_3700, _3700, _3702 ? 0.0f : _3701)));
                                            precise float _3708 = _3707 * _3698;
                                            bool _3709 = _3707 == 0.0f;
                                            float _3711 = (_3709 || _3702) ? 0.0f : _3708;
                                            precise float _3712 = _3707 * _3700;
                                            precise float _3716 = _3707 * _3704;
                                            precise float _3720 = (-0.0f) - _647;
                                            precise float _3721 = _3720 * _3711;
                                            precise float _3726 = (-0.0f) - _637;
                                            precise float _3728 = (-0.0f) - _652;
                                            float _3730 = clamp(mad((_3709 || (_3704 == 0.0f)) ? 0.0f : _3716, _3728, mad(_3726, (_3709 || (_3700 == 0.0f)) ? 0.0f : _3712, ((_3720 == 0.0f) || (_3711 == 0.0f)) ? 0.0f : _3721)), 0.0f, 1.0f);
                                            uint _3731 = asuint(_3730);
                                            float _3732 = asfloat(_3684);
                                            bool _3733 = _3730 > _3732;
                                            _5027 = _3733 ? _3685 : _3681;
                                            _5028 = _3733 ? _3531 : _3682;
                                            _5029 = _3733 ? _3558 : _3683;
                                            _5030 = asuint((((_3731 | _3684) & 2147483647u) == 0u) ? asfloat(_3731 & _3684) : max(_3730, _3732));
                                        }
                                        else
                                        {
                                            _5027 = _3681;
                                            _5028 = _3682;
                                            _5029 = _3683;
                                            _5030 = _3684;
                                        }
                                        _3745 = _5027;
                                        _3746 = _5028;
                                        _3747 = _5029;
                                        _3748 = _5030;
                                    }
                                    _3749 = (_3546 + 1u) + 1u;
                                    if (_3560 || (_3623 || _3687))
                                    {
                                        _3549 = _3745;
                                        _3551 = _3746;
                                        _3553 = _3747;
                                        _3555 = _3748;
                                    }
                                    else
                                    {
                                        uint _5023;
                                        uint _5024;
                                        uint _5025;
                                        uint _5026;
                                        if (int(4294967295u) < int((_3622 | _3558) | _3685))
                                        {
                                            precise float _3756 = 0.5f - _3537;
                                            precise float _3758 = 0.5f - _3542;
                                            precise float _3759 = 0.5f - _3528;
                                            precise float _3760 = _3756 + float(int(_3685));
                                            precise float _3762 = _3758 + float(int(_3558));
                                            precise float _3763 = _3760 * _3760;
                                            bool _3764 = _3760 == 0.0f;
                                            precise float _3766 = _3759 + float(int(_3622));
                                            float _3769 = rsqrt(mad(_3766, _3766, mad(_3762, _3762, _3764 ? 0.0f : _3763)));
                                            precise float _3770 = _3769 * _3760;
                                            bool _3771 = _3769 == 0.0f;
                                            float _3773 = (_3771 || _3764) ? 0.0f : _3770;
                                            precise float _3774 = _3769 * _3762;
                                            precise float _3778 = _3769 * _3766;
                                            precise float _3782 = (-0.0f) - _647;
                                            precise float _3783 = _3782 * _3773;
                                            precise float _3788 = (-0.0f) - _637;
                                            precise float _3790 = (-0.0f) - _652;
                                            float _3792 = clamp(mad((_3771 || (_3766 == 0.0f)) ? 0.0f : _3778, _3790, mad(_3788, (_3771 || (_3762 == 0.0f)) ? 0.0f : _3774, ((_3782 == 0.0f) || (_3773 == 0.0f)) ? 0.0f : _3783)), 0.0f, 1.0f);
                                            uint _3793 = asuint(_3792);
                                            float _3794 = asfloat(_3748);
                                            bool _3795 = _3792 > _3794;
                                            _5023 = _3795 ? _3685 : _3745;
                                            _5024 = _3795 ? _3622 : _3746;
                                            _5025 = _3795 ? _3558 : _3747;
                                            _5026 = asuint((((_3793 | _3748) & 2147483647u) == 0u) ? asfloat(_3793 & _3748) : max(_3792, _3794));
                                        }
                                        else
                                        {
                                            _5023 = _3745;
                                            _5024 = _3746;
                                            _5025 = _3747;
                                            _5026 = _3748;
                                        }
                                        _3549 = _5023;
                                        _3551 = _5024;
                                        _3553 = _5025;
                                        _3555 = _5026;
                                    }
                                    uint _3547 = (_3749 + 1u) + 1u;
                                    uint _3545 = _3544 + 1u;
                                    if ((_3547 == 8u) || (_3545 >= 4096u))
                                    {
                                        break;
                                    }
                                    else
                                    {
                                        _3544 = _3545;
                                        _3546 = _3547;
                                        _3548 = _3549;
                                        _3550 = _3551;
                                        _3552 = _3553;
                                        _3554 = _3555;
                                        continue;
                                    }
                                }
                                uint _4993;
                                uint _4996;
                                uint _4999;
                                uint _5002;
                                uint _5005;
                                uint _5008;
                                uint _5011;
                                uint _5014;
                                uint _5017;
                                if (4294967295u != _3553)
                                {
                                    uint _3836 = ((_3551 + (((_3507 * uint(float(_3431))) * _3507) * _3517)) + (_3517 * _3549)) + ((_3517 * _3553) * _3507);
                                    heap_RWBuffer_float4(min(asuint(asfloat(table_lists.Load<uint>((min((((_142 + 3776u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0))), NULL_SLOT))[min(_3836, 134217727u)] = _884.xxxx;
                                    _4993 = _885;
                                    _4996 = _885;
                                    _4999 = _885;
                                    _5002 = _885;
                                    _5005 = _3836;
                                    _5008 = _3553;
                                    _5011 = _3431;
                                    _5014 = _3555;
                                    _5017 = _3531;
                                }
                                else
                                {
                                    _4993 = _648;
                                    _4996 = _638;
                                    _4999 = _653;
                                    _5002 = _3549;
                                    _5005 = _3551;
                                    _5008 = _3553;
                                    _5011 = _3431;
                                    _5014 = _3555;
                                    _5017 = _3531;
                                }
                                _4994 = _4993;
                                _4997 = _4996;
                                _5000 = _4999;
                                _5003 = _5002;
                                _5006 = _5005;
                                _5009 = _5008;
                                _5012 = _5011;
                                _5015 = _5014;
                                _5018 = _5017;
                            }
                            _4995 = _4994;
                            _4998 = _4997;
                            _5001 = _5000;
                            _5004 = _5003;
                            _5007 = _5006;
                            _5010 = _5009;
                            _5013 = _5012;
                            _5016 = _5015;
                            _5019 = _5018;
                            _5022 = 0u;
                            _5177 = true;
                        }
                        else
                        {
                            _4995 = _203;
                            _4998 = _203;
                            _5001 = _203;
                            _5004 = _203;
                            _5007 = _203;
                            _5010 = _203;
                            _5013 = _203;
                            _5016 = _203;
                            _5019 = _203;
                            _5022 = _203;
                            _5177 = false;
                        }
                        _3848 = _4995;
                        _3849 = _4998;
                        _3850 = _5001;
                        _3851 = _5004;
                        _3852 = _5007;
                        _3853 = _5010;
                        _3854 = _5013;
                        _3855 = _5016;
                        _3856 = _5019;
                        _3857 = _5022;
                        _5164 = _5163;
                        _4927 = _5177;
                    }
                    else
                    {
                        _3848 = _648;
                        _3849 = _638;
                        _3850 = _653;
                        _3851 = _475;
                        _3852 = _485;
                        _3853 = _480;
                        _3854 = _659;
                        _3855 = _655;
                        _3856 = _657;
                        _3857 = _3365;
                        _5164 = _5162;
                        _4927 = true;
                    }
                    uint _4934;
                    uint _4939;
                    uint _4944;
                    uint _4949;
                    uint _4954;
                    uint _4959;
                    uint _4964;
                    uint _4969;
                    uint _4974;
                    bool _5167;
                    if (_4927)
                    {
                        uint _4933;
                        uint _4938;
                        uint _4943;
                        uint _4948;
                        uint _4953;
                        uint _4958;
                        uint _4963;
                        uint _4968;
                        uint _4973;
                        bool _5166;
                        if (_3367)
                        {
                            _4933 = _3852;
                            _4938 = _3359;
                            _4943 = _3360;
                            _4948 = _3361;
                            _4953 = _3362;
                            _4958 = _3363;
                            _4963 = _3364;
                            _4968 = _3857;
                            _4973 = _3366;
                            _5166 = _5164;
                        }
                        else
                        {
                            uint _3862 = asuint(asfloat(table_lists.Load<uint>((_538 >> 2u) * 4 + 0)));
                            uint _3863 = min(_3862, NULL_SLOT);
                            uint _3872 = asuint(asfloat(view_shifts.Load<uint>((min((min(_3862, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                            uint _3873 = 1588u + _3872;
                            uint _3882 = 1592u + _3872;
                            uint _3891 = 1596u + _3872;
                            uint _3900 = 1600u + _3872;
                            float _3908 = asfloat(heap_ByteAddressBuffer(_3863).Load<uint>((min(((_3900 < _3872) ? 1600u : _3900), 2147483584u) >> 2u) * 4 + 0));
                            uint _3909 = 1680u + _3872;
                            float _3918 = asfloat(_3366);
                            float _3919 = asfloat(_3849);
                            float _3921 = mad(_3918, _3919, asfloat(_3855));
                            float _3922 = asfloat(_3848);
                            float _3924 = mad(_3918, _3922, asfloat(_3854));
                            float _3925 = asfloat(_3850);
                            float _3927 = mad(_3918, _3925, asfloat(_3856));
                            float _3928 = mad(-0.25f, _3919, _3921);
                            float _3930 = mad(-0.25f, _3922, _3924);
                            float _3931 = mad(-0.25f, _3925, _3927);
                            uint _3933 = asuint(mad(_3908, _3930, asfloat(heap_ByteAddressBuffer(_3863).Load<uint>((min(((_3882 < _3872) ? 1592u : _3882), 2147483584u) >> 2u) * 4 + 0))));
                            uint _3935 = asuint(mad(asfloat(heap_ByteAddressBuffer(_3863).Load<uint>((min(((_3909 < _3872) ? 1680u : _3909), 2147483584u) >> 2u) * 4 + 0)), _3931, asfloat(heap_ByteAddressBuffer(_3863).Load<uint>((min(((_3891 < _3872) ? 1596u : _3891), 2147483584u) >> 2u) * 4 + 0))));
                            uint _3937 = asuint(mad(_3908, _3928, asfloat(heap_ByteAddressBuffer(_3863).Load<uint>((min(((_3873 < _3872) ? 1588u : _3873), 2147483584u) >> 2u) * 4 + 0))));
                            uint _3940;
                            _3940 = 0u;
                            bool _4931;
                            bool _5165;
                            uint _3938 = 0u;
                            uint _3942 = _3935;
                            uint _3944 = _3933;
                            uint _3946 = _3937;
                            float _3948;
                            float _3951;
                            float _3954;
                            uint _3957;
                            uint _3958;
                            uint _3959;
                            bool _3962;
                            for (;;)
                            {
                                _3948 = asfloat(_3946);
                                _3951 = asfloat(_3944);
                                _3954 = asfloat(_3942);
                                _3957 = 2147483647u & _3946;
                                _3958 = 2147483647u & _3944;
                                _3959 = 2147483647u & _3942;
                                _3962 = (abs(_3948) >= 1.0f) ? false : ((abs(_3951) >= 1.0f) ? false : (!(abs(_3954) >= 1.0f)));
                                uint _3991;
                                if (_3962)
                                {
                                    _3991 = 0u;
                                }
                                else
                                {
                                    uint _3967 = asuint(asfloat(table_lists.Load<uint>((_538 >> 2u) * 4 + 0)));
                                    uint _3968 = min(_3967, NULL_SLOT);
                                    uint _3977 = asuint(asfloat(view_shifts.Load<uint>((min((min(_3967, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                                    uint _3978 = 1840u + _3977;
                                    _3991 = ((asuint(asfloat(heap_ByteAddressBuffer(_3968).Load<uint>((min(((_3978 < _3977) ? 1840u : _3978), 2147483584u) >> 2u) * 4 + 0))) + 4294967295u) > _3940) ? 4294967295u : 0u;
                                }
                                if (4294967295u == _3991)
                                {
                                    uint _3941 = _3940 + 1u;
                                    uint _4368 = _3941 << 4u;
                                    uint _4369 = _4368 + 1588u;
                                    uint _4370 = _4368 + 1680u;
                                    uint _4375 = asuint(asfloat(table_lists.Load<uint>((_538 >> 2u) * 4 + 0)));
                                    uint _4376 = min(_4375, NULL_SLOT);
                                    uint _4385 = asuint(asfloat(view_shifts.Load<uint>((min((min(_4375, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                                    uint _4386 = _4369 + _4385;
                                    uint _4394 = _4369 + 4u;
                                    uint _4395 = _4394 + _4385;
                                    uint _4403 = _4369 + 8u;
                                    uint _4404 = _4403 + _4385;
                                    uint _4412 = _4369 + 12u;
                                    uint _4413 = _4412 + _4385;
                                    float _4420 = asfloat(heap_ByteAddressBuffer(_4376).Load<uint>((min(((_4413 < _4385) ? _4412 : _4413), 2147483584u) >> 2u) * 4 + 0));
                                    uint _4421 = _4370 + _4385;
                                    uint _3939 = _3938 + 1u;
                                    if (_3939 < 4096u)
                                    {
                                        _3938 = _3939;
                                        _3940 = _3941;
                                        _3942 = asuint(mad(asfloat(heap_ByteAddressBuffer(_4376).Load<uint>((min(((_4421 < _4385) ? _4370 : _4421), 2147483584u) >> 2u) * 4 + 0)), _3931, asfloat(heap_ByteAddressBuffer(_4376).Load<uint>((min(((_4404 < _4385) ? _4403 : _4404), 2147483584u) >> 2u) * 4 + 0))));
                                        _3944 = asuint(mad(_4420, _3930, asfloat(heap_ByteAddressBuffer(_4376).Load<uint>((min(((_4395 < _4385) ? _4394 : _4395), 2147483584u) >> 2u) * 4 + 0))));
                                        _3946 = asuint(mad(_4420, _3928, asfloat(heap_ByteAddressBuffer(_4376).Load<uint>((min(((_4386 < _4385) ? _4369 : _4386), 2147483584u) >> 2u) * 4 + 0))));
                                        continue;
                                    }
                                    else
                                    {
                                        _5165 = true;
                                        _4931 = false;
                                        break;
                                    }
                                }
                                else
                                {
                                    _5165 = false;
                                    _4931 = true;
                                    break;
                                }
                            }
                            uint _4932;
                            uint _4937;
                            uint _4942;
                            uint _4947;
                            uint _4952;
                            uint _4957;
                            uint _4962;
                            uint _4967;
                            uint _4972;
                            if (_4931)
                            {
                                if (!((1.0f < asfloat(_3957)) || ((1.0f < asfloat(_3958)) || (1.0f < asfloat(_3959)))))
                                {
                                    uint _4005 = asuint(asfloat(table_lists.Load<uint>((_538 >> 2u) * 4 + 0)));
                                    uint _4006 = min(_4005, NULL_SLOT);
                                    uint _4015 = asuint(asfloat(view_shifts.Load<uint>((min((min(_4005, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                                    uint _4016 = 1420u + _4015;
                                    uint _4025 = asuint(asfloat(heap_ByteAddressBuffer(_4006).Load<uint>((min(((_4016 < _4015) ? 1420u : _4016), 2147483584u) >> 2u) * 4 + 0)));
                                    uint _4026 = 1424u + _4015;
                                    uint _4035 = asuint(asfloat(heap_ByteAddressBuffer(_4006).Load<uint>((min(((_4026 < _4015) ? 1424u : _4026), 2147483584u) >> 2u) * 4 + 0)));
                                    float _4036 = mad(_3954, 0.5f, 0.5f);
                                    float _4037 = mad(_3948, 0.5f, 0.5f);
                                    float _4038 = float(_4035);
                                    float _4039 = float(_4025);
                                    precise float _4041 = _4038 * _4036;
                                    float _4045 = ((_4038 == 0.0f) || (_4036 == 0.0f)) ? 0.0f : _4041;
                                    float _4046 = mad(_3951, 0.5f, 0.5f);
                                    uint _4048 = uint(int(mad(_4038, _4036, -0.5f)));
                                    precise float _4050 = _4039 * _4046;
                                    bool _4051 = _4039 == 0.0f;
                                    float _4054 = (_4051 || (_4046 == 0.0f)) ? 0.0f : _4050;
                                    uint _4055 = uint(int(mad(_4039, _4037, -0.5f)));
                                    precise float _4056 = _4039 * _4037;
                                    float _4059 = (_4051 || (_4037 == 0.0f)) ? 0.0f : _4056;
                                    uint _4060 = uint(int(mad(_4039, _4046, -0.5f)));
                                    uint _4266;
                                    uint _4066;
                                    uint _4068;
                                    uint _4070;
                                    uint _4072;
                                    uint _4061 = 0u;
                                    uint _4063 = 0u;
                                    uint _4065 = 4294967295u;
                                    uint _4067 = 4294967295u;
                                    uint _4069 = 4294967295u;
                                    uint _4071 = 0u;
                                    bool _4074;
                                    uint _4075;
                                    bool _4076;
                                    bool _4077;
                                    bool _4079;
                                    for (;;)
                                    {
                                        _4074 = _4025 <= _4060;
                                        _4075 = (_4063 >> 2u) + _4055;
                                        _4076 = _4035 <= _4048;
                                        _4077 = _4025 <= _4075;
                                        _4079 = _4074 || (_4076 || _4077);
                                        uint _4135;
                                        uint _4136;
                                        uint _4137;
                                        uint _4138;
                                        if (_4079)
                                        {
                                            _4135 = _4065;
                                            _4136 = _4067;
                                            _4137 = _4069;
                                            _4138 = _4071;
                                        }
                                        else
                                        {
                                            uint _4989;
                                            uint _4990;
                                            uint _4991;
                                            uint _4992;
                                            if (int(4294967295u) < int((_4048 | _4075) | _4060))
                                            {
                                                precise float _4084 = 0.5f - _4054;
                                                precise float _4086 = 0.5f - _4059;
                                                precise float _4087 = 0.5f - _4045;
                                                precise float _4088 = _4084 + float(int(_4060));
                                                precise float _4090 = _4086 + float(int(_4075));
                                                precise float _4091 = _4088 * _4088;
                                                bool _4092 = _4088 == 0.0f;
                                                precise float _4094 = _4087 + float(int(_4048));
                                                float _4097 = rsqrt(mad(_4094, _4094, mad(_4090, _4090, _4092 ? 0.0f : _4091)));
                                                precise float _4098 = _4097 * _4088;
                                                bool _4099 = _4097 == 0.0f;
                                                float _4101 = (_4099 || _4092) ? 0.0f : _4098;
                                                precise float _4102 = _4097 * _4090;
                                                precise float _4106 = _4097 * _4094;
                                                precise float _4110 = (-0.0f) - _3922;
                                                precise float _4111 = _4110 * _4101;
                                                precise float _4116 = (-0.0f) - _3919;
                                                precise float _4118 = (-0.0f) - _3925;
                                                float _4120 = clamp(mad((_4099 || (_4094 == 0.0f)) ? 0.0f : _4106, _4118, mad(_4116, (_4099 || (_4090 == 0.0f)) ? 0.0f : _4102, ((_4110 == 0.0f) || (_4101 == 0.0f)) ? 0.0f : _4111)), 0.0f, 1.0f);
                                                uint _4121 = asuint(_4120);
                                                float _4122 = asfloat(_4071);
                                                bool _4123 = _4120 > _4122;
                                                _4989 = _4123 ? _4048 : _4065;
                                                _4990 = _4123 ? _4060 : _4067;
                                                _4991 = _4123 ? _4075 : _4069;
                                                _4992 = asuint((((_4121 | _4071) & 2147483647u) == 0u) ? asfloat(_4121 & _4071) : max(_4120, _4122));
                                            }
                                            else
                                            {
                                                _4989 = _4065;
                                                _4990 = _4067;
                                                _4991 = _4069;
                                                _4992 = _4071;
                                            }
                                            _4135 = _4989;
                                            _4136 = _4990;
                                            _4137 = _4991;
                                            _4138 = _4992;
                                        }
                                        uint _4139 = 1u + _4048;
                                        bool _4140 = _4035 <= _4139;
                                        uint _4198;
                                        uint _4199;
                                        uint _4200;
                                        uint _4201;
                                        if (_4074 || (_4077 || _4140))
                                        {
                                            _4198 = _4135;
                                            _4199 = _4136;
                                            _4200 = _4137;
                                            _4201 = _4138;
                                        }
                                        else
                                        {
                                            uint _4985;
                                            uint _4986;
                                            uint _4987;
                                            uint _4988;
                                            if (int(4294967295u) < int((_4139 | _4075) | _4060))
                                            {
                                                precise float _4147 = 0.5f - _4054;
                                                precise float _4149 = 0.5f - _4059;
                                                precise float _4150 = 0.5f - _4045;
                                                precise float _4151 = _4147 + float(int(_4060));
                                                precise float _4153 = _4149 + float(int(_4075));
                                                precise float _4154 = _4151 * _4151;
                                                bool _4155 = _4151 == 0.0f;
                                                precise float _4157 = _4150 + float(int(_4139));
                                                float _4160 = rsqrt(mad(_4157, _4157, mad(_4153, _4153, _4155 ? 0.0f : _4154)));
                                                precise float _4161 = _4160 * _4151;
                                                bool _4162 = _4160 == 0.0f;
                                                float _4164 = (_4162 || _4155) ? 0.0f : _4161;
                                                precise float _4165 = _4160 * _4153;
                                                precise float _4169 = _4160 * _4157;
                                                precise float _4173 = (-0.0f) - _3922;
                                                precise float _4174 = _4173 * _4164;
                                                precise float _4179 = (-0.0f) - _3919;
                                                precise float _4181 = (-0.0f) - _3925;
                                                float _4183 = clamp(mad((_4162 || (_4157 == 0.0f)) ? 0.0f : _4169, _4181, mad(_4179, (_4162 || (_4153 == 0.0f)) ? 0.0f : _4165, ((_4173 == 0.0f) || (_4164 == 0.0f)) ? 0.0f : _4174)), 0.0f, 1.0f);
                                                uint _4184 = asuint(_4183);
                                                float _4185 = asfloat(_4138);
                                                bool _4186 = _4183 > _4185;
                                                _4985 = _4186 ? _4139 : _4135;
                                                _4986 = _4186 ? _4060 : _4136;
                                                _4987 = _4186 ? _4075 : _4137;
                                                _4988 = asuint((((_4184 | _4138) & 2147483647u) == 0u) ? asfloat(_4184 & _4138) : max(_4183, _4185));
                                            }
                                            else
                                            {
                                                _4985 = _4135;
                                                _4986 = _4136;
                                                _4987 = _4137;
                                                _4988 = _4138;
                                            }
                                            _4198 = _4985;
                                            _4199 = _4986;
                                            _4200 = _4987;
                                            _4201 = _4988;
                                        }
                                        uint _4202 = 1u + _4060;
                                        bool _4204 = _4025 <= _4202;
                                        uint _4262;
                                        uint _4263;
                                        uint _4264;
                                        uint _4265;
                                        if (_4076 || (_4077 || _4204))
                                        {
                                            _4262 = _4198;
                                            _4263 = _4199;
                                            _4264 = _4200;
                                            _4265 = _4201;
                                        }
                                        else
                                        {
                                            uint _4981;
                                            uint _4982;
                                            uint _4983;
                                            uint _4984;
                                            if (int(4294967295u) < int((_4048 | _4075) | _4202))
                                            {
                                                precise float _4211 = 0.5f - _4054;
                                                precise float _4213 = 0.5f - _4059;
                                                precise float _4214 = 0.5f - _4045;
                                                precise float _4215 = _4211 + float(int(_4202));
                                                precise float _4217 = _4213 + float(int(_4075));
                                                precise float _4218 = _4215 * _4215;
                                                bool _4219 = _4215 == 0.0f;
                                                precise float _4221 = _4214 + float(int(_4048));
                                                float _4224 = rsqrt(mad(_4221, _4221, mad(_4217, _4217, _4219 ? 0.0f : _4218)));
                                                precise float _4225 = _4224 * _4215;
                                                bool _4226 = _4224 == 0.0f;
                                                float _4228 = (_4226 || _4219) ? 0.0f : _4225;
                                                precise float _4229 = _4224 * _4217;
                                                precise float _4233 = _4224 * _4221;
                                                precise float _4237 = (-0.0f) - _3922;
                                                precise float _4238 = _4237 * _4228;
                                                precise float _4243 = (-0.0f) - _3919;
                                                precise float _4245 = (-0.0f) - _3925;
                                                float _4247 = clamp(mad((_4226 || (_4221 == 0.0f)) ? 0.0f : _4233, _4245, mad(_4243, (_4226 || (_4217 == 0.0f)) ? 0.0f : _4229, ((_4237 == 0.0f) || (_4228 == 0.0f)) ? 0.0f : _4238)), 0.0f, 1.0f);
                                                uint _4248 = asuint(_4247);
                                                float _4249 = asfloat(_4201);
                                                bool _4250 = _4247 > _4249;
                                                _4981 = _4250 ? _4048 : _4198;
                                                _4982 = _4250 ? _4202 : _4199;
                                                _4983 = _4250 ? _4075 : _4200;
                                                _4984 = asuint((((_4248 | _4201) & 2147483647u) == 0u) ? asfloat(_4248 & _4201) : max(_4247, _4249));
                                            }
                                            else
                                            {
                                                _4981 = _4198;
                                                _4982 = _4199;
                                                _4983 = _4200;
                                                _4984 = _4201;
                                            }
                                            _4262 = _4981;
                                            _4263 = _4982;
                                            _4264 = _4983;
                                            _4265 = _4984;
                                        }
                                        _4266 = (_4063 + 1u) + 1u;
                                        if (_4077 || (_4140 || _4204))
                                        {
                                            _4066 = _4262;
                                            _4068 = _4263;
                                            _4070 = _4264;
                                            _4072 = _4265;
                                        }
                                        else
                                        {
                                            uint _4977;
                                            uint _4978;
                                            uint _4979;
                                            uint _4980;
                                            if (int(4294967295u) < int((_4139 | _4075) | _4202))
                                            {
                                                precise float _4273 = 0.5f - _4054;
                                                precise float _4275 = 0.5f - _4059;
                                                precise float _4276 = 0.5f - _4045;
                                                precise float _4277 = _4273 + float(int(_4202));
                                                precise float _4279 = _4275 + float(int(_4075));
                                                precise float _4280 = _4277 * _4277;
                                                bool _4281 = _4277 == 0.0f;
                                                precise float _4283 = _4276 + float(int(_4139));
                                                float _4286 = rsqrt(mad(_4283, _4283, mad(_4279, _4279, _4281 ? 0.0f : _4280)));
                                                precise float _4287 = _4286 * _4277;
                                                bool _4288 = _4286 == 0.0f;
                                                float _4290 = (_4288 || _4281) ? 0.0f : _4287;
                                                precise float _4291 = _4286 * _4279;
                                                precise float _4295 = _4286 * _4283;
                                                precise float _4299 = (-0.0f) - _3922;
                                                precise float _4300 = _4299 * _4290;
                                                precise float _4305 = (-0.0f) - _3919;
                                                precise float _4307 = (-0.0f) - _3925;
                                                float _4309 = clamp(mad((_4288 || (_4283 == 0.0f)) ? 0.0f : _4295, _4307, mad(_4305, (_4288 || (_4279 == 0.0f)) ? 0.0f : _4291, ((_4299 == 0.0f) || (_4290 == 0.0f)) ? 0.0f : _4300)), 0.0f, 1.0f);
                                                uint _4310 = asuint(_4309);
                                                float _4311 = asfloat(_4265);
                                                bool _4312 = _4309 > _4311;
                                                _4977 = _4312 ? _4139 : _4262;
                                                _4978 = _4312 ? _4202 : _4263;
                                                _4979 = _4312 ? _4075 : _4264;
                                                _4980 = asuint((((_4310 | _4265) & 2147483647u) == 0u) ? asfloat(_4310 & _4265) : max(_4309, _4311));
                                            }
                                            else
                                            {
                                                _4977 = _4262;
                                                _4978 = _4263;
                                                _4979 = _4264;
                                                _4980 = _4265;
                                            }
                                            _4066 = _4977;
                                            _4068 = _4978;
                                            _4070 = _4979;
                                            _4072 = _4980;
                                        }
                                        uint _4064 = (_4266 + 1u) + 1u;
                                        uint _4062 = _4061 + 1u;
                                        if ((_4064 == 8u) || (_4062 >= 4096u))
                                        {
                                            break;
                                        }
                                        else
                                        {
                                            _4061 = _4062;
                                            _4063 = _4064;
                                            _4065 = _4066;
                                            _4067 = _4068;
                                            _4069 = _4070;
                                            _4071 = _4072;
                                            continue;
                                        }
                                    }
                                    if (4294967295u != _4070)
                                    {
                                        heap_RWBuffer_float4(min(asuint(asfloat(table_lists.Load<uint>((min((((_87 + 160u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0))), NULL_SLOT))[min((((_4066 + (((_4025 * uint(float(_3940))) * _4025) * _4035)) + (_4035 * _4068)) + ((_4035 * _4070) * _4025)), 134217727u)] = 8.9683101716788292539118693330555e-44f.xxxx;
                                    }
                                }
                                precise float _4356 = asfloat(_3853) - _3924;
                                precise float _4358 = asfloat(_3851) - _3921;
                                precise float _4360 = asfloat(_3852) - _3927;
                                precise float _4361 = _4356 * _4356;
                                _4932 = _3852;
                                _4937 = _3359;
                                _4942 = _3360;
                                _4947 = _3361;
                                _4952 = _3362;
                                _4957 = _3363;
                                _4962 = _3364;
                                _4967 = _3857;
                                _4972 = asuint(sqrt(mad(_4360, _4360, mad(_4358, _4358, (_4356 == 0.0f) ? 0.0f : _4361))));
                            }
                            else
                            {
                                _4932 = _203;
                                _4937 = _203;
                                _4942 = _203;
                                _4947 = _203;
                                _4952 = _203;
                                _4957 = _203;
                                _4962 = _203;
                                _4967 = _203;
                                _4972 = _203;
                            }
                            _4933 = _4932;
                            _4938 = _4937;
                            _4943 = _4942;
                            _4948 = _4947;
                            _4953 = _4952;
                            _4958 = _4957;
                            _4963 = _4962;
                            _4968 = _4967;
                            _4973 = _4972;
                            _5166 = _5165;
                        }
                        _4934 = _4933;
                        _4939 = _4938;
                        _4944 = _4943;
                        _4949 = _4948;
                        _4954 = _4953;
                        _4959 = _4958;
                        _4964 = _4963;
                        _4969 = _4968;
                        _4974 = _4973;
                        _5167 = _5166;
                    }
                    else
                    {
                        _4934 = _203;
                        _4939 = _203;
                        _4944 = _203;
                        _4949 = _203;
                        _4954 = _203;
                        _4959 = _203;
                        _4964 = _203;
                        _4969 = _203;
                        _4974 = _203;
                        _5167 = _5164;
                    }
                    _4935 = _4934;
                    _4940 = _4939;
                    _4945 = _4944;
                    _4950 = _4949;
                    _4955 = _4954;
                    _4960 = _4959;
                    _4965 = _4964;
                    _4970 = _4969;
                    _4975 = _4974;
                    _5168 = _5167;
                }
                else
                {
                    _4935 = _203;
                    _4940 = _203;
                    _4945 = _203;
                    _4950 = _203;
                    _4955 = _203;
                    _4960 = _203;
                    _4965 = _203;
                    _4970 = _203;
                    _4975 = _203;
                    _5168 = _5162;
                }
                _4936 = _4935;
                _4941 = _4940;
                _4946 = _4945;
                _4951 = _4950;
                _4956 = _4955;
                _4961 = _4960;
                _4966 = _4965;
                _4971 = _4970;
                _4976 = _4975;
                _4919 = _5168;
            }
            else
            {
                _4936 = _203;
                _4941 = _203;
                _4946 = _203;
                _4951 = _203;
                _4956 = _203;
                _4961 = _203;
                _4966 = _203;
                _4971 = _203;
                _4976 = _203;
                _4919 = _5157;
            }
            if (_4919)
            {
                return;
            }
            _4433 = _4936;
            _4434 = _4941;
            _4435 = _4946;
            _4436 = _4951;
            _4437 = _4956;
            _4438 = _4961;
            _4439 = _4966;
            _4440 = _4971;
            _4441 = _4976;
        }
        else
        {
            _4433 = asuint(_352);
            _4434 = 4294967295u;
            _4435 = 4294967295u;
            _4436 = 0u;
            _4437 = 4294967295u;
            _4438 = 0u;
            _4439 = 0u;
            _4440 = 0u;
            _4441 = 3212836864u;
        }
        float _4497 = asfloat(_4439);
        precise float _4498 = 2047.0f * _4497;
        float _4506 = mad(_135, _93, _92);
        float _4507 = asfloat(_4436);
        precise float _4508 = 2047.0f * _4507;
        precise float _4514 = 3.0f * _4506;
        uint _4525 = uint((_4506 == 0.0f) ? 0.0f : _4514);
        uint _4540 = min(asuint(asfloat(table_lists.Load<uint>((min((((_87 + 192u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0))), NULL_SLOT);
        heap_RWBuffer_float4(_4540)[min(_4525, 134217727u)] = asfloat(((uint((_4507 == 0.0f) ? 0.0f : _4508) << 16u) | (32767u & ((_4433 & 4294901760u) | (uint(asuint16(float16_t(asfloat(_4441)))) & 65535u)))) | 4160749568u).xxxx;
        heap_RWBuffer_float4(_4540)[min((1u + _4525), 134217727u)] = asfloat((_4434 & 1023u) | (_4435 << 17u)).xxxx;
        heap_RWBuffer_float4(_4540)[min((2u + _4525), 134217727u)] = asfloat(((((0u != _4440) ? 2147483648u : 0u) | ((0u != _4438) ? 1073741824u : 0u)) | uint((_4497 == 0.0f) ? 0.0f : _4498)) | (268433408u & (_4437 << 11u))).xxxx;
    }
    // (the meeting after the walk's region goes with the walk's stack)
}

[WaveSize(32)]
[numthreads(64, 1, 1)]
void main(SPIRV_Cross_Input stage_input)
{
    gl_WorkGroupID = stage_input.gl_WorkGroupID;
    comp_main();
}
